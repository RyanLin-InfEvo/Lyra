// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'llm_metadata_parser_service.dart';

/// Function signature for resolving a hostname to [InternetAddress] records.
typedef DnsLookupFunction = Future<List<InternetAddress>> Function(String host);

/// Function signature for initiating a cancelable TCP connection to a validated
/// [InternetAddress] and [port].
typedef SocketStartConnectFunction =
    Future<ConnectionTask<Socket>> Function(InternetAddress address, int port);

/// Creates an [http.Client] backed by a hardened [HttpClient] whose
/// `connectionFactory` resolves DNS once, validates ALL resolved IP addresses
/// against the SSRF blocklist, and pins TCP/TLS connections to the validated
/// [InternetAddress] while preserving original-hostname TLS SNI and certificate
/// verification (preventing DNS rebinding).
http.Client createSecureHttpClientImpl({bool allowLocalEndpoints = true}) {
  return IOClient(
    createSecureDartHttpClient(allowLocalEndpoints: allowLocalEndpoints),
  );
}

/// Resolves [host] via [dnsLookup] and verifies that EVERY returned
/// [InternetAddress] is permitted under the SSRF IPv4/IPv6 blocklist.
///
/// Throws [LlmSecurityException] if resolution returns no addresses, if
/// [requireLoopback] is `true` and any resolved address is not loopback, or if
/// any resolved address falls within a blocked range (including loopback when
/// [allowLoopback] is `false`).
Future<List<InternetAddress>> validateAndResolveEndpointHost(
  String host, {
  required bool allowLoopback,
  bool requireLoopback = false,
  DnsLookupFunction? dnsLookup,
}) async {
  final lookup = dnsLookup ?? InternetAddress.lookup;
  final addresses = await lookup(host);
  if (addresses.isEmpty) {
    throw const LlmSecurityException(
      'DNS resolution returned no IP addresses for LLM endpoint host.',
    );
  }
  for (final addr in addresses) {
    if (requireLoopback && !addr.isLoopback) {
      throw const LlmSecurityException(
        'Refusing connection: loopback or plaintext HTTP host resolved to a non-loopback IP address.',
      );
    }
    if (LlmMetadataParserService.isBlockedIpAddress(
      addr.address,
      blockLoopback: !allowLoopback,
    )) {
      throw const LlmSecurityException(
        'Refusing connection: LLM endpoint host resolved to a blocked IP address.',
      );
    }
  }
  return addresses;
}

/// Creates a hardened [HttpClient] with DNS validation and IP pinning via
/// `connectionFactory`. Exposed for IO tests with a custom [dnsLookup] and
/// [socketStartConnect].
HttpClient createSecureDartHttpClient({
  bool allowLocalEndpoints = true,
  DnsLookupFunction? dnsLookup,
  SocketStartConnectFunction? socketStartConnect,
  Duration? connectionTimeout = const Duration(seconds: 30),
}) {
  final lookup = dnsLookup ?? InternetAddress.lookup;
  final startConnect = socketStartConnect ?? Socket.startConnect;
  final client = HttpClient()..connectionTimeout = connectionTimeout;
  // Disable ambient HTTP_PROXY/HTTPS_PROXY resolution so environment proxies
  // cannot silently bypass SSRF validation and IP pinning.
  client.findProxy = (_) => 'DIRECT';
  client
      .connectionFactory = (Uri uri, String? proxyHost, int? proxyPort) async {
    final host = uri.host;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'https' && scheme != 'http') {
      throw const LlmSecurityException(
        'Unsupported endpoint URL scheme. Only https:// and loopback http:// are allowed.',
      );
    }
    if (uri.hasPort && (uri.port < 1 || uri.port > 65535)) {
      throw const LlmSecurityException(
        'Invalid endpoint URL port. Port must be between 1 and 65535.',
      );
    }
    final isHttps = scheme == 'https';
    final port = uri.hasPort ? uri.port : (isHttps ? 443 : 80);
    final isLoopback = LlmMetadataParserService.isLoopbackHost(host);
    if (!allowLocalEndpoints && isLoopback) {
      throw const LlmSecurityException(
        'Refusing connection to loopback host because local endpoints are disabled.',
      );
    }
    final allowLoopback = allowLocalEndpoints && isLoopback;

    if (!isHttps && !allowLoopback) {
      throw const LlmSecurityException(
        'Refusing non-HTTPS connection to a non-loopback LLM endpoint.',
      );
    }

    if (proxyHost != null || proxyPort != null) {
      throw const LlmSecurityException(
        'Refusing proxied connection to LLM endpoint: proxies are disabled to enforce SSRF IP pinning.',
      );
    }

    var cancelled = false;
    ConnectionTask<Socket>? activeTcpTask;
    Socket? activeRawSocket;

    Future<Socket> connectSequentially() async {
      if (cancelled) {
        throw const SocketException('Connection attempt cancelled');
      }

      final addresses = await validateAndResolveEndpointHost(
        host,
        allowLoopback: allowLoopback,
        requireLoopback: isLoopback || !isHttps,
        dnsLookup: lookup,
      );

      if (cancelled) {
        throw const SocketException('Connection attempt cancelled');
      }

      for (var i = 0; i < addresses.length; i++) {
        if (cancelled) {
          throw const SocketException('Connection attempt cancelled');
        }
        final targetAddress = addresses[i];
        Socket? rawSocket;
        try {
          final tcpTask = await startConnect(targetAddress, port);
          if (cancelled) {
            unawaited(
              tcpTask.socket.then((s) => s.destroy(), onError: (_, _) {}),
            );
            tcpTask.cancel();
            throw const SocketException('Connection attempt cancelled');
          }
          activeTcpTask = tcpTask;
          rawSocket = await tcpTask.socket;
          activeTcpTask = null;
          activeRawSocket = rawSocket;

          if (cancelled) {
            rawSocket.destroy();
            activeRawSocket = null;
            throw const SocketException('Connection attempt cancelled');
          }

          if (!isHttps) {
            activeRawSocket = null;
            return rawSocket;
          }

          // Note: dart:io's SecureSocket.secure detaches the underlying
          // RawSocket and exposes no public cancelable handshake or
          // RawSecureSocket -> Socket constructor. activeRawSocket?.destroy()
          // aborts prior to detach, and the post-await cancelled check below
          // destroys the SecureSocket immediately if cancellation fires during
          // TLS negotiation.
          final secureSocket = await SecureSocket.secure(rawSocket, host: host);
          activeRawSocket = null;
          if (cancelled) {
            secureSocket.destroy();
            throw const SocketException('Connection attempt cancelled');
          }
          return secureSocket;
        } catch (error, stackTrace) {
          activeTcpTask = null;
          if (rawSocket != null) {
            rawSocket.destroy();
            if (identical(activeRawSocket, rawSocket)) {
              activeRawSocket = null;
            }
          }
          if (cancelled || i == addresses.length - 1) {
            Error.throwWithStackTrace(error, stackTrace);
          }
        }
      }

      throw const SocketException(
        'Unable to connect to any validated IP address.',
      );
    }

    final socketCompleter = Completer<Socket>();
    // Prevent an unhandled async zone error if DNS validation rejects or
    // cancellation fires before HttpClient attaches a listener.
    socketCompleter.future.ignore();

    unawaited(
      connectSequentially().then(
        (socket) {
          if (cancelled || socketCompleter.isCompleted) {
            socket.destroy();
            return;
          }
          socketCompleter.complete(socket);
        },
        onError: (Object error, StackTrace stackTrace) {
          if (!socketCompleter.isCompleted) {
            socketCompleter.completeError(error, stackTrace);
          }
        },
      ),
    );

    return ConnectionTask.fromSocket<Socket>(socketCompleter.future, () {
      cancelled = true;
      final task = activeTcpTask;
      activeTcpTask = null;
      if (task != null) {
        unawaited(task.socket.then((s) => s.destroy(), onError: (_, _) {}));
        task.cancel();
      }
      activeRawSocket?.destroy();
      activeRawSocket = null;
      if (!socketCompleter.isCompleted) {
        socketCompleter.completeError(
          const SocketException('Connection attempt cancelled'),
        );
      }
    });
  };
  return client;
}
