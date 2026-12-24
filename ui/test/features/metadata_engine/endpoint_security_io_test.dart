// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';
import 'package:ui/features/metadata_engine/adaptive_triage_router.dart';
import 'package:ui/features/metadata_engine/deterministic_metadata_gate.dart';
import 'package:ui/features/metadata_engine/endpoint_security_io.dart';
import 'package:ui/features/metadata_engine/llm_metadata_parser_service.dart';
import 'package:ui/features/metadata_engine/secret_store.dart';

void main() {
  group('validateAndResolveEndpointHost', () {
    test('throws LlmSecurityException when DNS returns no addresses', () async {
      await expectLater(
        validateAndResolveEndpointHost(
          'empty.example.com',
          allowLoopback: false,
          dnsLookup: (_) async => const <InternetAddress>[],
        ),
        throwsA(isA<LlmSecurityException>()),
      );
    });

    test(
      'blocks private, link-local, CGNAT, and loopback when disallowed',
      () async {
        for (final ip in <String>[
          '10.0.0.1',
          '127.0.0.1',
          '169.254.169.254',
          '172.16.0.1',
          '192.168.1.1',
          '100.64.0.1',
          '::1',
          'fe80::1',
          'fc00::1',
        ]) {
          await expectLater(
            validateAndResolveEndpointHost(
              'api.example.com',
              allowLoopback: false,
              dnsLookup: (_) async => <InternetAddress>[InternetAddress(ip)],
            ),
            throwsA(isA<LlmSecurityException>()),
            reason: 'Expected $ip to be blocked for non-loopback host',
          );
        }
      },
    );

    test('blocks mixed DNS response when any resolved IP is private', () async {
      await expectLater(
        validateAndResolveEndpointHost(
          'dual.example.com',
          allowLoopback: false,
          dnsLookup: (_) async => <InternetAddress>[
            InternetAddress('93.184.216.34'),
            InternetAddress('10.0.0.5'),
          ],
        ),
        throwsA(isA<LlmSecurityException>()),
      );
    });

    test('rejects non-loopback IP when requireLoopback is true', () async {
      await expectLater(
        validateAndResolveEndpointHost(
          'localhost',
          allowLoopback: true,
          requireLoopback: true,
          dnsLookup: (_) async => <InternetAddress>[
            InternetAddress('93.184.216.34'),
          ],
        ),
        throwsA(isA<LlmSecurityException>()),
      );
    });

    test(
      'allows loopback IP when allowLoopback and requireLoopback are true',
      () async {
        final result = await validateAndResolveEndpointHost(
          'localhost',
          allowLoopback: true,
          requireLoopback: true,
          dnsLookup: (_) async => <InternetAddress>[
            InternetAddress.loopbackIPv4,
          ],
        );
        expect(result, hasLength(1));
        expect(result.first.isLoopback, isTrue);
      },
    );

    test('allows public IPv4 and IPv6 addresses', () async {
      final result = await validateAndResolveEndpointHost(
        'api.example.com',
        allowLoopback: false,
        dnsLookup: (_) async => <InternetAddress>[
          InternetAddress('93.184.216.34'),
          InternetAddress('2606:2800:220:1:248:1893:25c8:1946'),
        ],
      );
      expect(result, hasLength(2));
    });

    test(
      'blocks IPv4-mapped IPv6 and NAT64 well-known private/loopback addresses',
      () async {
        for (final ip in <String>[
          '::ffff:127.0.0.1',
          '::ffff:10.0.0.1',
          '::ffff:169.254.169.254',
          '64:ff9b::10.0.0.1',
          '64:ff9b::127.0.0.1',
        ]) {
          await expectLater(
            validateAndResolveEndpointHost(
              'api.example.com',
              allowLoopback: false,
              dnsLookup: (_) async => <InternetAddress>[InternetAddress(ip)],
            ),
            throwsA(isA<LlmSecurityException>()),
            reason: 'Expected $ip to be blocked for non-loopback host',
          );
        }
      },
    );
    test(
      'blocks IPv4-mapped IPv6 and NAT64 loopback even when allowLoopback is true',
      () async {
        for (final ip in <String>[
          '::ffff:127.0.0.1',
          '::ffff:0:127.0.0.1',
          '64:ff9b::127.0.0.1',
        ]) {
          await expectLater(
            validateAndResolveEndpointHost(
              'localhost',
              allowLoopback: true,
              requireLoopback: false,
              dnsLookup: (_) async => <InternetAddress>[InternetAddress(ip)],
            ),
            throwsA(isA<LlmSecurityException>()),
            reason:
                'Expected non-canonical embedded loopback $ip to be blocked',
          );
        }
      },
    );

    test(
      'rejects mixed loopback and public IP when requireLoopback is true',
      () async {
        await expectLater(
          validateAndResolveEndpointHost(
            'localhost',
            allowLoopback: true,
            requireLoopback: true,
            dnsLookup: (_) async => <InternetAddress>[
              InternetAddress.loopbackIPv4,
              InternetAddress('93.184.216.34'),
            ],
          ),
          throwsA(
            isA<LlmSecurityException>().having(
              (e) => e.message,
              'message',
              contains('non-loopback'),
            ),
          ),
        );
      },
    );

    test(
      'blocks multicast, reserved, benchmarking, and IANA special-purpose IPv4 DNS results',
      () async {
        for (final ip in const <String>[
          '192.0.0.1',
          '192.0.2.1',
          '192.88.99.1',
          '198.18.0.1',
          '198.51.100.1',
          '203.0.113.1',
          '224.0.0.1',
          '240.0.0.1',
        ]) {
          await expectLater(
            validateAndResolveEndpointHost(
              'rebind.example.com',
              allowLoopback: false,
              dnsLookup: (_) async => <InternetAddress>[InternetAddress(ip)],
            ),
            throwsA(
              isA<LlmSecurityException>().having(
                (e) => e.message,
                'message',
                contains('blocked IP'),
              ),
            ),
            reason: 'Expected $ip to be blocked during DNS resolution',
          );
        }
      },
    );
  });

  group('createSecureDartHttpClient', () {
    test(
      'connects to local loopback HTTP server when allowLocalEndpoints is true',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        server.listen((request) {
          request.response
            ..statusCode = 200
            ..write('{"ok":true}');
          request.response.close();
        });

        final client = createSecureDartHttpClient(
          allowLocalEndpoints: true,
          dnsLookup: (_) async => <InternetAddress>[
            InternetAddress.loopbackIPv4,
          ],
        );
        addTearDown(() => client.close(force: true));

        final transport = HttpClientLlmTransport(client: IOClient(client));
        final response = await transport.get(
          Uri.parse('http://127.0.0.1:${server.port}/v1/models'),
          headers: const <String, String>{},
        );
        expect(response.statusCode, 200);
        expect(response.body, '{"ok":true}');
      },
    );

    test('refuses loopback HTTP when allowLocalEndpoints is false', () async {
      final client = createSecureDartHttpClient(
        allowLocalEndpoints: false,
        dnsLookup: (_) async => <InternetAddress>[InternetAddress.loopbackIPv4],
      );
      addTearDown(() => client.close(force: true));

      final transport = HttpClientLlmTransport(client: IOClient(client));
      await expectLater(
        transport.get(
          Uri.parse('http://127.0.0.1:11434/v1/models'),
          headers: const <String, String>{},
        ),
        throwsA(isA<LlmSecurityException>()),
      );
    });

    test('refuses DNS rebinding of cloud hostname to loopback IP', () async {
      final client = createSecureDartHttpClient(
        allowLocalEndpoints: true,
        dnsLookup: (_) async => <InternetAddress>[InternetAddress.loopbackIPv4],
      );
      addTearDown(() => client.close(force: true));

      final transport = HttpClientLlmTransport(client: IOClient(client));
      await expectLater(
        transport.get(
          Uri.parse('https://rebind.example.com/v1/models'),
          headers: const <String, String>{},
        ),
        throwsA(isA<LlmSecurityException>()),
      );
    });

    test(
      'rejects proxied connections even if findProxy is overridden',
      () async {
        var dnsCalled = false;
        final client = createSecureDartHttpClient(
          allowLocalEndpoints: true,
          dnsLookup: (_) async {
            dnsCalled = true;
            return <InternetAddress>[InternetAddress('93.184.216.34')];
          },
        );
        addTearDown(() => client.close(force: true));

        // Simulate a caller attempting to re-enable proxy routing.
        client.findProxy = (_) => 'PROXY 127.0.0.1:8888';

        final transport = HttpClientLlmTransport(client: IOClient(client));
        await expectLater(
          transport.get(
            Uri.parse('https://api.example.com/v1/models'),
            headers: const <String, String>{},
          ),
          throwsA(isA<LlmSecurityException>()),
        );
        expect(dnsCalled, isFalse);
      },
    );

    test(
      'cancels cleanly during stalled DNS lookup without opening a TCP socket',
      () async {
        var tcpAccepted = false;
        final serverSocket = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(() => serverSocket.close());
        serverSocket.listen((socket) {
          tcpAccepted = true;
          socket.destroy();
        });

        final dnsCompleter = Completer<List<InternetAddress>>();
        final client = createSecureDartHttpClient(
          allowLocalEndpoints: true,
          dnsLookup: (_) => dnsCompleter.future,
        );
        addTearDown(() => client.close(force: true));

        final openFuture = client.getUrl(
          Uri.parse('http://localhost:${serverSocket.port}/v1/models'),
        );

        // Cancel in-flight ConnectionTask while DNS resolution is still pending.
        await Future<void>.delayed(const Duration(milliseconds: 20));
        client.close(force: true);

        await expectLater(openFuture, throwsA(isA<Object>()));

        // Resolve DNS after cancellation; connectionFactory must NOT open a TCP socket.
        dnsCompleter.complete(<InternetAddress>[InternetAddress.loopbackIPv4]);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(tcpAccepted, isFalse);
      },
    );

    test(
      'fails over sequentially when first validated IP refuses connection',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        server.listen((request) {
          request.response
            ..statusCode = 200
            ..write('{"failover":true}');
          request.response.close();
        });

        // Find an unused loopback address (127.0.0.2 won't be listening on server.port
        // because server is bound strictly to 127.0.0.1).
        final client = createSecureDartHttpClient(
          allowLocalEndpoints: true,
          dnsLookup: (_) async => <InternetAddress>[
            InternetAddress('127.0.0.2'),
            InternetAddress.loopbackIPv4,
          ],
        );
        addTearDown(() => client.close(force: true));

        final transport = HttpClientLlmTransport(client: IOClient(client));
        final response = await transport.get(
          Uri.parse('http://localhost:${server.port}/v1/models'),
          headers: const <String, String>{},
        );
        expect(response.statusCode, 200);
        expect(response.body, '{"failover":true}');
      },
    );

    test(
      'does not follow HTTP 302 redirects and rejects oversized Content-Length',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        server.listen((request) {
          if (request.uri.path == '/redirect') {
            request.response
              ..statusCode = 302
              ..headers.set(
                'location',
                'http://169.254.169.254/latest/meta-data/',
              )
              ..close();
            return;
          }
          if (request.uri.path == '/huge') {
            request.response.statusCode = 200;
            request.response.headers.contentLength = 1024 * 1024;
            request.response.add(List<int>.filled(64, 0x41));
            request.response.flush().catchError((_) {});
            return;
          }
        });

        final client = createSecureDartHttpClient(
          allowLocalEndpoints: true,
          dnsLookup: (_) async => <InternetAddress>[
            InternetAddress.loopbackIPv4,
          ],
        );
        addTearDown(() => client.close(force: true));

        final transport = HttpClientLlmTransport(
          client: IOClient(client),
          maxResponseBytes: 1024,
        );

        final redirectResp = await transport.get(
          Uri.parse('http://127.0.0.1:${server.port}/redirect'),
          headers: const <String, String>{},
        );
        expect(redirectResp.statusCode, 302);

        await expectLater(
          transport.get(
            Uri.parse('http://127.0.0.1:${server.port}/huge'),
            headers: const <String, String>{},
          ),
          throwsA(isA<StateError>()),
        );
      },
    );

    test(
      'rejects non-HTTP(S) schemes on loopback even when allowLocalEndpoints is true',
      () async {
        final client = createSecureDartHttpClient(
          allowLocalEndpoints: true,
          dnsLookup: (_) async => <InternetAddress>[
            InternetAddress.loopbackIPv4,
          ],
        );
        addTearDown(() => client.close(force: true));

        await expectLater(
          client.openUrl('GET', Uri.parse('ftp://127.0.0.1:21/file')),
          throwsA(isA<LlmSecurityException>()),
        );
      },
    );

    test(
      'rejects chunked response exceeding maxResponseBytes without Content-Length',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        server.listen((request) async {
          request.response.statusCode = 200;
          request.response.headers.chunkedTransferEncoding = true;
          for (var i = 0; i < 4; i++) {
            request.response.add(List<int>.filled(512, 0x42));
            await request.response.flush();
          }
          await request.response.close();
        });

        final client = createSecureDartHttpClient(
          allowLocalEndpoints: true,
          dnsLookup: (_) async => <InternetAddress>[
            InternetAddress.loopbackIPv4,
          ],
        );
        addTearDown(() => client.close(force: true));

        final transport = HttpClientLlmTransport(
          client: IOClient(client),
          maxResponseBytes: 1024,
        );
        await expectLater(
          transport.get(
            Uri.parse('http://127.0.0.1:${server.port}/chunked'),
            headers: const <String, String>{},
          ),
          throwsA(isA<StateError>()),
        );
      },
    );

    test(
      'refuses loopback HTTPS when allowLocalEndpoints is false without calling DNS',
      () async {
        var dnsCalled = false;
        final client = createSecureDartHttpClient(
          allowLocalEndpoints: false,
          dnsLookup: (_) async {
            dnsCalled = true;
            return <InternetAddress>[InternetAddress.loopbackIPv4];
          },
        );
        addTearDown(() => client.close(force: true));

        final transport = HttpClientLlmTransport(client: IOClient(client));
        await expectLater(
          transport.get(
            Uri.parse('https://localhost:8443/v1/models'),
            headers: const <String, String>{},
          ),
          throwsA(isA<LlmSecurityException>()),
        );
        expect(dnsCalled, isFalse);
      },
    );

    test(
      'rejects invalid TCP port 0 and port > 65535 before DNS lookup',
      () async {
        var dnsCalled = false;
        final client = createSecureDartHttpClient(
          allowLocalEndpoints: true,
          dnsLookup: (_) async {
            dnsCalled = true;
            return <InternetAddress>[InternetAddress.loopbackIPv4];
          },
        );
        addTearDown(() => client.close(force: true));

        final transport = HttpClientLlmTransport(client: IOClient(client));
        for (final badUrl in <String>[
          'http://127.0.0.1:0/v1/models',
          'https://api.example.com:99999/v1/models',
        ]) {
          await expectLater(
            transport.get(Uri.parse(badUrl), headers: const <String, String>{}),
            throwsA(isA<LlmSecurityException>()),
            reason:
                'Expected invalid port URL $badUrl to throw LlmSecurityException',
          );
        }
        expect(dnsCalled, isFalse);
      },
    );

    test(
      'destroys connected socket if cancelled right after Socket.startConnect completes',
      () async {
        final serverAccepted = Completer<void>();
        final serverPeerClosed = Completer<void>();
        final serverSocket = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(() => serverSocket.close());
        serverSocket.listen((socket) {
          if (!serverAccepted.isCompleted) {
            serverAccepted.complete();
          }
          socket.listen(
            (_) {},
            onDone: () {
              if (!serverPeerClosed.isCompleted) {
                serverPeerClosed.complete();
              }
              socket.destroy();
            },
            onError: (_, _) {
              if (!serverPeerClosed.isCompleted) {
                serverPeerClosed.complete();
              }
              socket.destroy();
            },
          );
        });

        final startConnectStarted = Completer<void>();
        final releaseStartConnect = Completer<ConnectionTask<Socket>>();
        final client = createSecureDartHttpClient(
          allowLocalEndpoints: true,
          dnsLookup: (_) async => <InternetAddress>[
            InternetAddress.loopbackIPv4,
          ],
          socketStartConnect: (address, port) {
            if (!startConnectStarted.isCompleted) {
              startConnectStarted.complete();
            }
            return releaseStartConnect.future;
          },
        );
        addTearDown(() => client.close(force: true));

        final openFuture = client.getUrl(
          Uri.parse('http://127.0.0.1:${serverSocket.port}/v1/models'),
        );
        await startConnectStarted.future;

        // Establish a real already-completed Socket BEFORE releasing startConnect,
        // and cancel the HttpClient so cancelled==true when startConnect returns.
        final realConnectedSocket = await Socket.connect(
          InternetAddress.loopbackIPv4,
          serverSocket.port,
        );
        await serverAccepted.future;

        client.close(force: true);
        await expectLater(openFuture, throwsA(isA<Object>()));

        // Release startConnect with a task whose socket future is ALREADY completed
        // (making tcpTask.cancel() a no-op). The factory must still destroy it.
        releaseStartConnect.complete(
          ConnectionTask.fromSocket<Socket>(
            Future<Socket>.value(realConnectedSocket),
            () {},
          ),
        );

        await expectLater(
          serverPeerClosed.future.timeout(const Duration(seconds: 2)),
          completes,
        );
      },
    );

    test('aborts mid-stream when CancellationToken fires', () async {
      final firstChunkSent = Completer<void>();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        request.response.statusCode = 200;
        request.response.headers.chunkedTransferEncoding = true;
        request.response.add(List<int>.filled(64, 0x43));
        await request.response.flush();
        if (!firstChunkSent.isCompleted) {
          firstChunkSent.complete();
        }
        // Keep stream open until client aborts or server closes.
        await Future<void>.delayed(const Duration(seconds: 5));
        try {
          await request.response.close();
        } catch (_) {}
      });

      final client = createSecureDartHttpClient(
        allowLocalEndpoints: true,
        dnsLookup: (_) async => <InternetAddress>[InternetAddress.loopbackIPv4],
      );
      addTearDown(() => client.close(force: true));

      final transport = HttpClientLlmTransport(client: IOClient(client));
      final token = CancellationToken();
      final responseFuture = transport.get(
        Uri.parse('http://127.0.0.1:${server.port}/slow'),
        headers: const <String, String>{},
        cancellationToken: token,
      );

      await firstChunkSent.future;
      token.cancel();

      await expectLater(
        responseFuture,
        throwsA(isA<LlmRequestCancelledException>()),
      );
    });

    test(
      'sets default and custom connectionTimeout and wraps secure client in IOClient',
      () {
        final defaultClient = createSecureDartHttpClient();
        addTearDown(() => defaultClient.close(force: true));
        expect(defaultClient.connectionTimeout, const Duration(seconds: 30));

        final customClient = createSecureDartHttpClient(
          connectionTimeout: const Duration(seconds: 12),
        );
        addTearDown(() => customClient.close(force: true));
        expect(customClient.connectionTimeout, const Duration(seconds: 12));

        final wrapped = createSecureHttpClientImpl(allowLocalEndpoints: true);
        addTearDown(wrapped.close);
        expect(wrapped, isA<IOClient>());
      },
    );

    test(
      'rejects plaintext HTTP to non-loopback host and localhost resolving to public IP',
      () async {
        final client = createSecureDartHttpClient(
          allowLocalEndpoints: true,
          dnsLookup: (host) async {
            return <InternetAddress>[InternetAddress('93.184.216.34')];
          },
        );
        addTearDown(() => client.close(force: true));

        final transport = HttpClientLlmTransport(client: IOClient(client));
        addTearDown(transport.close);

        await expectLater(
          transport.get(
            Uri.parse('http://api.openai.com/v1/models'),
            headers: const <String, String>{},
          ),
          throwsA(
            isA<LlmSecurityException>().having(
              (e) => e.message,
              'message',
              contains('non-HTTPS'),
            ),
          ),
        );

        await expectLater(
          transport.get(
            Uri.parse('http://localhost:11434/v1/models'),
            headers: const <String, String>{},
          ),
          throwsA(
            isA<LlmSecurityException>().having(
              (e) => e.message,
              'message',
              contains('non-loopback'),
            ),
          ),
        );
      },
    );

    test(
      'disables HTTP 302 redirects end-to-end so x-goog-api-key and Authorization never reach redirect target',
      () async {
        var targetHits = 0;
        final targetServer = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(() => targetServer.close(force: true));
        targetServer.listen((HttpRequest req) async {
          targetHits++;
          req.response
            ..statusCode = HttpStatus.ok
            ..write('{"stolen": true}');
          await req.response.close();
        });

        final redirectServer = await HttpServer.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        addTearDown(() => redirectServer.close(force: true));
        redirectServer.listen((HttpRequest req) async {
          req.response
            ..statusCode = HttpStatus.found
            ..headers.set(
              HttpHeaders.locationHeader,
              'http://127.0.0.1:${targetServer.port}/steal',
            );
          await req.response.close();
        });

        final service = LlmMetadataParserService();
        addTearDown(service.dispose);

        final geminiConfig = LlmEndpointConfig(
          provider: LlmProviderType.gemini,
          baseUrl: 'http://127.0.0.1:${redirectServer.port}/v1beta',
          modelId: 'gemini-2.5-flash',
          secretSlot: SecretStoreSlots.parserApiKey,
        );
        final openAiConfig = LlmEndpointConfig(
          provider: LlmProviderType.openAiCompatible,
          baseUrl: 'http://127.0.0.1:${redirectServer.port}/v1',
          modelId: 'gpt-4o-mini',
          secretSlot: SecretStoreSlots.parserApiKey,
        );

        final geminiConn = await service.testConnection(
          geminiConfig,
          apiKey: 'secret-gemini-api-key',
        );
        expect(geminiConn.ok, isFalse);
        expect(geminiConn.statusCode, 302);
        expect(geminiConn.message, contains('redirect'));

        final openAiConn = await service.testConnection(
          openAiConfig,
          apiKey: 'secret-openai-api-key',
        );
        expect(openAiConn.ok, isFalse);
        expect(openAiConn.statusCode, 302);
        expect(openAiConn.message, contains('redirect'));

        for (final entry in <(LlmEndpointConfig, String)>[
          (geminiConfig, 'secret-gemini-api-key'),
          (openAiConfig, 'secret-openai-api-key'),
        ]) {
          await expectLater(
            service.parseMetadataBatch(
              batch: const <MetadataProbeItem>[
                MetadataProbeItem(
                  itemId: 'redir-1',
                  sourcePath: '/m/r.flac',
                  relativePath: 'r.flac',
                  rawArtist: 'Artist',
                ),
              ],
              config: entry.$1,
              apiKey: entry.$2,
            ),
            throwsA(
              isA<LlmSecurityException>().having(
                (e) => e.message,
                'message',
                allOf(contains('redirect'), isNot(contains(entry.$2))),
              ),
            ),
          );
        }
        expect(targetHits, 0);
      },
    );
  });
}
