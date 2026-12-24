// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ui/features/metadata_engine/adaptive_triage_router.dart';
import 'package:ui/features/metadata_engine/deterministic_metadata_gate.dart';
import 'package:ui/features/metadata_engine/llm_metadata_parser_service.dart';
import 'package:ui/features/metadata_engine/model_cost_registry.dart';
import 'package:ui/features/metadata_engine/secret_store.dart';

class _RecordedRequest {
  final String method;
  final Uri uri;
  final Map<String, String> headers;
  final Map<String, dynamic>? body;

  const _RecordedRequest({
    required this.method,
    required this.uri,
    required this.headers,
    this.body,
  });
}

class _FakeLlmHttpTransport implements LlmHttpTransport {
  final List<_RecordedRequest> requests = <_RecordedRequest>[];
  final Future<LlmHttpResponse> Function(
    _RecordedRequest request,
    CancellationToken? token,
  )
  handler;
  bool closed = false;

  _FakeLlmHttpTransport(this.handler);

  @override
  Future<LlmHttpResponse> postJson(
    Uri uri, {
    required Map<String, String> headers,
    required Map<String, dynamic> body,
    Duration? timeout,
    CancellationToken? cancellationToken,
  }) {
    final req = _RecordedRequest(
      method: 'POST',
      uri: uri,
      headers: Map<String, String>.from(headers),
      body: Map<String, dynamic>.from(body),
    );
    requests.add(req);
    return handler(req, cancellationToken);
  }

  @override
  Future<LlmHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    Duration? timeout,
    CancellationToken? cancellationToken,
  }) {
    final req = _RecordedRequest(
      method: 'GET',
      uri: uri,
      headers: Map<String, String>.from(headers),
    );
    requests.add(req);
    return handler(req, cancellationToken);
  }

  @override
  void close() {
    closed = true;
  }
}

LlmHttpResponse _openAiJsonResponse(String content, {int statusCode = 200}) {
  return LlmHttpResponse(
    statusCode: statusCode,
    body: json.encode(<String, dynamic>{
      'choices': <Map<String, dynamic>>[
        <String, dynamic>{
          'message': <String, dynamic>{'content': content},
        },
      ],
    }),
  );
}

LlmHttpResponse _geminiJsonResponse(
  List<Map<String, dynamic>> parts, {
  int statusCode = 200,
}) {
  return LlmHttpResponse(
    statusCode: statusCode,
    body: json.encode(<String, dynamic>{
      'candidates': <Map<String, dynamic>>[
        <String, dynamic>{
          'content': <String, dynamic>{'parts': parts},
        },
      ],
    }),
  );
}

http.Response _mockOpenAiHttpResponse(Map<String, dynamic> payload) {
  return http.Response(
    json.encode(<String, dynamic>{
      'choices': <Map<String, dynamic>>[
        <String, dynamic>{
          'message': <String, dynamic>{'content': json.encode(payload)},
        },
      ],
    }),
    200,
    headers: const <String, String>{
      'content-type': 'application/json; charset=utf-8',
    },
  );
}

MetadataProbeItem _probeItem({
  String itemId = 'item-1',
  String sourcePath = '/music/Artist/Album/01 Track.flac',
  String relativePath = 'Artist/Album/01 Track.flac',
  String? rawArtist = 'Raw Artist',
  List<String> rawArtists = const <String>[],
  String? rawTitle = 'Raw Title',
  String? rawAlbum = 'Raw Album',
  String? albumArtist,
  String? composer,
  int? trackNumber = 1,
}) {
  return MetadataProbeItem(
    itemId: itemId,
    sourcePath: sourcePath,
    relativePath: relativePath,
    rawArtist: rawArtist,
    rawArtists: rawArtists,
    rawTitle: rawTitle,
    rawAlbum: rawAlbum,
    albumArtist: albumArtist,
    composer: composer,
    trackNumber: trackNumber,
  );
}

class _SyncCancelOnListenToken extends CancellationToken {
  @override
  void addListener(void Function() listener) {
    super.addListener(listener);
    cancel();
  }
}

class _CountingClient extends http.BaseClient {
  int sendCount = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    sendCount++;
    return http.StreamedResponse(const Stream<List<int>>.empty(), 200);
  }
}

void main() {
  group('LlmProviderType & LlmEndpointConfig contracts', () {
    test('fromId supports lm-studio parity with ModelCostRegistry', () {
      expect(LlmProviderType.fromId('lm-studio'), LlmProviderType.lmStudio);
      expect(LlmProviderType.fromId('lm_studio'), LlmProviderType.lmStudio);
      expect(LlmProviderType.fromId('lmstudio'), LlmProviderType.lmStudio);
      expect(LlmProviderType.fromId('ollama'), LlmProviderType.ollama);
      expect(LlmProviderType.fromId('gemini'), LlmProviderType.gemini);
      expect(
        LlmProviderType.fromId('deepseek'),
        LlmProviderType.openAiCompatible,
      );
      expect(
        ModelCostRegistry.isLocalProvider(LlmProviderType.lmStudio.id),
        isTrue,
      );
      expect(
        ModelCostRegistry.isLocalProvider(LlmProviderType.ollama.id),
        isTrue,
      );
    });

    test(
      'defaultModelId for every provider resolves to a known built-in ModelCostRegistry profile',
      () {
        final registry = ModelCostRegistry();
        for (final provider in LlmProviderType.values) {
          final profile = registry.resolveProfileForEndpoint(
            providerId: provider.id,
            modelId: provider.defaultModelId,
            baseUrl: provider.defaultBaseUrl,
          );
          expect(
            profile.hasKnownPricing,
            isTrue,
            reason:
                'Default model ${provider.defaultModelId} for ${provider.id} must have known pricing in ModelCostRegistry',
          );
        }
      },
    );

    test(
      'fromJson validates secretSlot against SecretStore contract and preserves vendor pricingProviderId',
      () {
        final config = LlmEndpointConfig.fromJson(<String, dynamic>{
          'provider': 'deepseek',
          'baseUrl': 'https://api.deepseek.com/v1',
          'modelId': 'deepseek-flash',
          'secretSlot': '../evil',
        }, fallbackSecretSlot: 'llm_parser');
        expect(config.provider, LlmProviderType.openAiCompatible);
        expect(config.secretSlot, 'llm_parser');
        expect(validateSecretStoreSlot(config.secretSlot), 'llm_parser');
        expect(config.pricingProviderId, 'deepseek');

        final openRouterCfg = LlmEndpointConfig.fromJson(<String, dynamic>{
          'provider': 'openrouter',
          'secretSlot': '-bad-slot',
        }, fallbackSecretSlot: 'llm_triage');
        expect(openRouterCfg.secretSlot, 'llm_triage');
        expect(openRouterCfg.pricingProviderId, 'openrouter');
      },
    );

    test(
      'toJson / fromJson round-trip preserves equality even with mixed-case pricingProviderId',
      () {
        const cfg = LlmEndpointConfig(
          provider: LlmProviderType.openAiCompatible,
          baseUrl: 'https://api.deepseek.com/v1',
          modelId: 'deepseek-flash',
          secretSlot: 'llm_parser',
          pricingProviderId: ' DeepSeek ',
        );
        final roundTripped = LlmEndpointConfig.fromJson(
          cfg.toJson(),
          fallbackSecretSlot: 'fallback',
        );
        expect(roundTripped.pricingProviderId, 'deepseek');
        expect(cfg.toJson()['pricingProviderId'], 'deepseek');
        expect(roundTripped, cfg);
        expect(roundTripped.hashCode, cfg.hashCode);
      },
    );
  });

  group('ParsedMetadataProposal & DetectedAliasProposal', () {
    test('fromJson cleans primary keys before falling back to alias keys', () {
      final proposal = ParsedMetadataProposal.fromJson(<String, dynamic>{
        'itemId': '   ',
        'item_id': 'real-id',
        'cleaned_title': '   ',
        'title': 'Fallback Title',
        'work_name': '',
        'work': 'Symphony No. 9',
        'track_number': 0,
        'trackNumber': 5,
        'artists': <Map<String, dynamic>>[
          <String, dynamic>{'name': 'Artist A', 'role': 'main'},
        ],
      });
      expect(proposal.itemId, 'real-id');
      expect(proposal.title, 'Fallback Title');
      expect(proposal.work, 'Symphony No. 9');
      expect(proposal.trackNumber, 5);
    });

    test('copyWith supports updating title, album, work, and confidence', () {
      const base = ParsedMetadataProposal(
        itemId: 'id-1',
        title: 'Old Title',
        album: 'Old Album',
        work: 'Old Work',
        confidence: 0.5,
        artists: <ProposedArtistCredit>[],
      );
      final updated = base.copyWith(
        title: 'New Title',
        album: 'New Album',
        work: 'New Work',
        confidence: 0.95,
      );
      expect(updated.title, 'New Title');
      expect(updated.album, 'New Album');
      expect(updated.work, 'New Work');
      expect(updated.confidence, 0.95);
    });

    test(
      'DetectedAliasProposal.tryFromJson falls back past blank/non-string canonical_name and sanitizes fields',
      () {
        final fallbackFromBlank =
            DetectedAliasProposal.tryFromJson(<String, dynamic>{
              'alias': '  Jay\n\u202E ',
              'canonical_name': '   ',
              'canonicalName': 'Jay\t\u200BChou',
              'note': 'Note\r\u2066${'x' * 700}',
            });
        expect(fallbackFromBlank, isNotNull);
        expect(fallbackFromBlank!.alias, 'Jay');
        expect(fallbackFromBlank.canonicalName, 'Jay Chou');
        expect(fallbackFromBlank.note, isNotNull);
        expect(fallbackFromBlank.note!.contains('\r'), isFalse);
        expect(fallbackFromBlank.note!.contains('\u2066'), isFalse);
        expect(
          fallbackFromBlank.note!.length,
          lessThanOrEqualTo(LlmMetadataParserService.maxOutputReasoningLength),
        );

        final fallbackFromNonString = DetectedAliasProposal.tryFromJson(
          <String, dynamic>{
            'alias': 'A' * 400,
            'canonical_name': 123,
            'canonicalName': 'B' * 400,
          },
        );
        expect(fallbackFromNonString, isNotNull);
        expect(
          fallbackFromNonString!.alias.length,
          lessThanOrEqualTo(LlmMetadataParserService.maxOutputStringLength),
        );
        expect(
          fallbackFromNonString.canonicalName.length,
          lessThanOrEqualTo(LlmMetadataParserService.maxOutputStringLength),
        );
      },
    );
  });

  group('SSRF static endpoint validation & IP blocklist', () {
    test(
      'blocks private, loopback, link-local, CGNAT, octal/hex/short IPv4, and IPv6 special ranges',
      () {
        for (final ip in <String>[
          '0.0.0.0',
          '10.1.2.3',
          '100.64.0.1',
          '169.254.169.254',
          '172.16.0.1',
          '192.168.0.1',
          '198.18.0.1',
          '224.0.0.1',
          '240.0.0.1',
          '0177.0.0.1',
          '0x7f000001',
          '2130706433',
          '127.1',
          '::',
          'fe80::1%eth0',
          'fc00::1',
          'fd12::1',
          'ff02::1',
          '2001:db8::1',
          '2002:c0a8:0101::1',
          '::ffff:169.254.169.254',
          '::ffff:0:10.0.0.1',
          '64:ff9b::192.168.1.1',
          '64:ff9b:1::1',
        ]) {
          expect(
            LlmMetadataParserService.isBlockedIpAddress(
              ip,
              blockLoopback: true,
            ),
            isTrue,
            reason: 'Expected $ip to be blocked',
          );
        }

        expect(
          LlmMetadataParserService.isBlockedIpAddress(
            '93.184.216.34',
            blockLoopback: true,
          ),
          isFalse,
        );

        for (final embeddedLoopback in <String>[
          '::ffff:127.0.0.1',
          '::ffff:0:127.0.0.1',
          '64:ff9b::127.0.0.1',
        ]) {
          expect(
            LlmMetadataParserService.isBlockedIpAddress(
              embeddedLoopback,
              blockLoopback: false,
            ),
            isTrue,
            reason:
                'Expected non-canonical embedded loopback $embeddedLoopback to be blocked even with blockLoopback: false',
          );
        }
      },
    );

    test(
      'validateEndpointConfig enforces allowLocalEndpoints, schemes, and forbids credentials/query/fragment',
      () {
        const localCfg = LlmEndpointConfig(
          provider: LlmProviderType.ollama,
          baseUrl: 'http://127.0.0.1:11434/v1',
          modelId: 'qwen3.5:4b',
          secretSlot: 'ollama',
        );
        expect(
          LlmMetadataParserService.validateEndpointConfig(localCfg),
          isNull,
        );
        expect(
          LlmMetadataParserService.validateEndpointConfig(
            localCfg,
            allowLocalEndpoints: false,
          ),
          isNotNull,
        );

        for (final badUrl in <String>[
          'http://api.openai.com/v1',
          'https://user:pass@api.openai.com/v1',
          'https://api.openai.com/v1?key=123',
          'https://api.openai.com/v1#frag',
          'https://169.254.169.254/latest',
          'ftp://api.openai.com/v1',
          'https://api.openai.com:0/v1',
          'https://api.openai.com:99999/v1',
          'http://127.0.0.1:0/v1',
        ]) {
          final cfg = localCfg.copyWith(baseUrl: badUrl);
          expect(
            LlmMetadataParserService.validateEndpointConfig(cfg),
            isNotNull,
            reason: 'Expected $badUrl to be rejected',
          );
        }
      },
    );

    test(
      'static security violations and HTTP 3xx redirects throw LlmSecurityException',
      () async {
        final transport = _FakeLlmHttpTransport((req, _) async {
          return const LlmHttpResponse(
            statusCode: 302,
            body: '',
            headers: <String, String>{'location': 'http://169.254.169.254/'},
          );
        });
        final service = LlmMetadataParserService(
          transport: transport,
          retryDelay: (_) async {},
        );

        const blockedCfg = LlmEndpointConfig(
          provider: LlmProviderType.openAiCompatible,
          baseUrl: 'http://169.254.169.254/v1',
          modelId: 'gpt-5.4-mini',
          secretSlot: 'openai',
        );
        await expectLater(
          service.parseMetadataBatch(
            batch: <MetadataProbeItem>[_probeItem()],
            config: blockedCfg,
            apiKey: 'sk-test',
          ),
          throwsA(isA<LlmSecurityException>()),
        );

        const validOpenAiCfg = LlmEndpointConfig(
          provider: LlmProviderType.openAiCompatible,
          baseUrl: 'https://api.openai.com/v1',
          modelId: 'gpt-5.4-mini',
          secretSlot: 'openai',
        );
        await expectLater(
          service.parseMetadataBatch(
            batch: <MetadataProbeItem>[_probeItem()],
            config: validOpenAiCfg,
            apiKey: 'sk-test',
          ),
          throwsA(isA<LlmSecurityException>()),
        );

        const validGeminiCfg = LlmEndpointConfig(
          provider: LlmProviderType.gemini,
          baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
          modelId: 'gemini-3-flash',
          secretSlot: 'gemini',
        );
        await expectLater(
          service.runTriageBatch(
            batch: <MetadataProbeItem>[_probeItem()],
            config: validGeminiCfg,
            apiKey: 'gm-test',
          ),
          throwsA(isA<LlmSecurityException>()),
        );
      },
    );

    test(
      'allowLocalEndpoints: false on LlmMetadataParserService rejects local endpoints',
      () async {
        final transport = _FakeLlmHttpTransport(
          (_, _) async => _openAiJsonResponse('{"items":[]}'),
        );
        final service = LlmMetadataParserService(
          transport: transport,
          allowLocalEndpoints: false,
        );
        const localCfg = LlmEndpointConfig(
          provider: LlmProviderType.ollama,
          baseUrl: 'http://127.0.0.1:11434/v1',
          modelId: 'qwen3.5:4b',
          secretSlot: 'ollama',
        );
        await expectLater(
          service.parseMetadataBatch(
            batch: <MetadataProbeItem>[_probeItem()],
            config: localCfg,
          ),
          throwsA(isA<LlmSecurityException>()),
        );
        final conn = await service.testConnection(localCfg);
        expect(conn.ok, isFalse);
        expect(transport.requests, isEmpty);
      },
    );
  });

  group('Retry, Retry-After, and provider invocation', () {
    test(
      'Retry-After: 0 or negative falls back to exponential backoff instead of zero-delay spin',
      () async {
        final recordedDelays = <Duration>[];
        var callCount = 0;
        final transport = _FakeLlmHttpTransport((req, _) async {
          callCount++;
          if (callCount == 1) {
            return const LlmHttpResponse(
              statusCode: 429,
              body: 'rate limited',
              headers: <String, String>{'Retry-After': '0'},
            );
          }
          if (callCount == 2) {
            return const LlmHttpResponse(
              statusCode: 503,
              body: 'unavailable',
              headers: <String, String>{'Retry-After': '-5'},
            );
          }
          return _openAiJsonResponse('{"needs_parse": ["t0"]}');
        });

        final service = LlmMetadataParserService(
          transport: transport,
          initialRetryDelay: const Duration(milliseconds: 500),
          retryDelay: (delay) async => recordedDelays.add(delay),
        );
        const cfg = LlmEndpointConfig(
          provider: LlmProviderType.ollama,
          baseUrl: 'http://127.0.0.1:11434/v1',
          modelId: 'qwen3.5:4b',
          secretSlot: 'ollama',
        );

        final result = await service.runTriageBatch(
          batch: <MetadataProbeItem>[_probeItem(itemId: 'trk-1')],
          config: cfg,
        );
        expect(result, <String>{'trk-1'});
        expect(recordedDelays, <Duration>[
          const Duration(milliseconds: 500),
          const Duration(milliseconds: 1000),
        ]);
      },
    );

    test(
      'OpenAI HTTP 400 response_format fallback shares the single retry budget',
      () async {
        var callCount = 0;
        final transport = _FakeLlmHttpTransport((req, _) async {
          callCount++;
          if (callCount <= 2) {
            return const LlmHttpResponse(statusCode: 503, body: 'busy');
          }
          if (callCount == 3) {
            return const LlmHttpResponse(
              statusCode: 400,
              body: 'Unsupported response_format: json_object',
            );
          }
          // Subsequent calls keep returning 503; with maxRetries=2 and 2 retries
          // already consumed before the 400 fallback, fallback must NOT get 2 more retries.
          return const LlmHttpResponse(statusCode: 503, body: 'still busy');
        });

        final service = LlmMetadataParserService(
          transport: transport,
          maxRetries: 2,
          retryDelay: (_) async {},
        );
        const cfg = LlmEndpointConfig(
          provider: LlmProviderType.lmStudio,
          baseUrl: 'http://127.0.0.1:1234/v1',
          modelId: 'local-model',
          secretSlot: 'lm_studio',
        );

        await expectLater(
          service.runTriageBatch(
            batch: <MetadataProbeItem>[_probeItem()],
            config: cfg,
          ),
          throwsA(isA<StateError>()),
        );
        // 1 initial + 2 retries (503, 503 -> 400) + 1 fallback attempt (0 retries left) = 4 total.
        expect(callCount, 4);
        expect(
          transport.requests.last.body!.containsKey('response_format'),
          isFalse,
        );
      },
    );

    test(
      'Gemini rejects empty or models/-only modelId and skips thought parts',
      () async {
        final transport = _FakeLlmHttpTransport((req, _) async {
          expect(req.uri.path, '/v1beta/models/gemini-3-flash:generateContent');
          return _geminiJsonResponse(<Map<String, dynamic>>[
            <String, dynamic>{'thought': true, 'text': 'internal reasoning'},
            <String, dynamic>{'text': '{"needs_parse": ["t0"]}'},
          ]);
        });
        final service = LlmMetadataParserService(
          transport: transport,
          retryDelay: (_) async {},
        );

        const emptyModelCfg = LlmEndpointConfig(
          provider: LlmProviderType.gemini,
          baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
          modelId: 'models/',
          secretSlot: 'gemini',
        );
        final emptyConn = await service.testConnection(
          emptyModelCfg,
          apiKey: 'gm-test',
        );
        expect(emptyConn.ok, isFalse);
        expect(transport.requests, isEmpty);
        await expectLater(
          service.runTriageBatch(
            batch: <MetadataProbeItem>[_probeItem()],
            config: emptyModelCfg,
            apiKey: 'gm-test',
          ),
          throwsA(isA<StateError>()),
        );

        const doublePrefixCfg = LlmEndpointConfig(
          provider: LlmProviderType.gemini,
          baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
          modelId: '/models/models/gemini-3-flash',
          secretSlot: 'gemini',
        );
        final triaged = await service.runTriageBatch(
          batch: <MetadataProbeItem>[_probeItem(itemId: 'g-1')],
          config: doublePrefixCfg,
          apiKey: 'gm-test',
        );
        expect(triaged, <String>{'g-1'});
      },
    );
  });

  group('Path formatting, Top-K grounding, and cache security', () {
    test(
      'formatPathContext handles UNC case-insensitivity and normalizes dot segments',
      () {
        final uncItem = _probeItem(
          sourcePath: r'\\server\share\Music\Artist\Album\01.flac',
          relativePath: '',
        );
        expect(
          LlmMetadataParserService.formatPathContext(
            uncItem,
            commonRoot: r'\\SERVER\Share\Music',
          ),
          'Artist/Album/01.flac',
        );

        final dotItem = _probeItem(
          relativePath: 'Root/Artist/./OldAlbum/../NewAlbum/01.flac',
        );
        expect(
          LlmMetadataParserService.formatPathContext(dotItem),
          'Artist/NewAlbum/01.flac',
        );
      },
    );

    test(
      'selectTopKGrounding matches NFD input against NFC aliases and deduplicates albums/works',
      () {
        // 'é' in NFD is 'e' + U+0301
        const nfdArtist = 'Aime\u0301e';
        const nfcArtist = 'Aim\u00E9e';
        final library = KnownLibraryContext(
          artistNames: const <String>[nfcArtist],
          aliasesByAlias: const <String, List<String>>{
            'aim\u00e9e': <String>[nfcArtist],
          },
          albums: const <String>[
            'Greatest Hits',
            'greatest hits',
            'Unrelated Record',
          ],
          works: const <String>['Opus 1', 'opus 1'],
        );
        final grounding =
            LlmMetadataParserService.selectTopKGrounding(<MetadataProbeItem>[
              _probeItem(
                rawArtist: nfdArtist,
                rawAlbum: 'Greatest Hits',
                rawTitle: 'Opus 1',
              ),
            ], library);
        expect(grounding.artistsAndAliases, isNotEmpty);
        expect(grounding.albums, <String>['Greatest Hits']);
        expect(grounding.works, <String>['Opus 1']);
      },
    );

    test(
      'selectTopKGrounding does not flood aliases on literal "=>" and matches unspaced CJK aliases',
      () {
        final library = KnownLibraryContext(
          aliasesByAlias: const <String, List<String>>{
            'unrelated_a': <String>['Canonical A'],
            'unrelated_b': <String>['Canonical B'],
            '周杰倫': <String>['Jay Chou'],
          },
        );
        final arrowOnly =
            LlmMetadataParserService.selectTopKGrounding(<MetadataProbeItem>[
              _probeItem(
                rawArtist: 'Some Band',
                rawTitle: 'Intro => Finale',
                rawAlbum: 'Live',
                relativePath: 'Some Band/Live/01 Intro => Finale.flac',
              ),
            ], library);
        expect(arrowOnly.artistsAndAliases, isEmpty);

        final unspacedCjk =
            LlmMetadataParserService.selectTopKGrounding(<MetadataProbeItem>[
              _probeItem(
                rawArtist: null,
                rawTitle: null,
                rawAlbum: null,
                relativePath: '周杰倫稻香.flac',
              ),
            ], library);
        expect(unspacedCjk.artistsAndAliases, contains('周杰倫 => Jay Chou'));
      },
    );

    test(
      'importCacheJson rejects non-SHA-256 keys and preserves valid entries',
      () {
        final service = LlmMetadataParserService(
          transport: _FakeLlmHttpTransport(
            (_, _) async => _openAiJsonResponse('{"items":[]}'),
          ),
          maxCacheEntries: 2,
        );
        final validKey = 'a' * 64;
        service.importCacheJson(
          json.encode(<String, dynamic>{
            '': const ParsedMetadataProposal(
              itemId: 'bad-1',
              artists: <ProposedArtistCredit>[],
            ).toJson(),
            'not-a-sha256': const ParsedMetadataProposal(
              itemId: 'bad-2',
              artists: <ProposedArtistCredit>[],
            ).toJson(),
            'A' * 64: const ParsedMetadataProposal(
              itemId: 'bad-upper',
              artists: <ProposedArtistCredit>[],
            ).toJson(),
            validKey: const ParsedMetadataProposal(
              itemId: 'good-1',
              artists: <ProposedArtistCredit>[],
            ).toJson(),
          }),
        );
        expect(service.cacheSize, 1);
        final exported =
            json.decode(service.exportCacheJson()) as Map<String, dynamic>;
        expect(exported.keys, <String>[validKey]);
      },
    );
  });

  group('parseMetadataBatch anti-hallucination guards & cache isolation', () {
    test(
      'duplicate itemId in batch does not overwrite maps or pollute cache',
      () async {
        final transport = _FakeLlmHttpTransport((req, _) async {
          return _openAiJsonResponse(
            json.encode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'item_id': 't0',
                  'cleaned_title': 'Song One',
                  'artists': <Map<String, dynamic>>[
                    <String, dynamic>{'name': 'Artist One', 'role': 'main'},
                  ],
                },
                <String, dynamic>{
                  'item_id': 't1',
                  'cleaned_title': 'Song Two',
                  'artists': <Map<String, dynamic>>[
                    <String, dynamic>{'name': 'Artist Two', 'role': 'main'},
                  ],
                },
              ],
            }),
          );
        });
        final service = LlmMetadataParserService(
          transport: transport,
          retryDelay: (_) async {},
        );
        const cfg = LlmEndpointConfig(
          provider: LlmProviderType.ollama,
          baseUrl: 'http://127.0.0.1:11434/v1',
          modelId: 'qwen3.5:4b',
          secretSlot: 'ollama',
        );

        final itemA = _probeItem(
          itemId: 'dup-id',
          relativePath: 'ArtistOne/Album/01.flac',
          rawArtist: 'Artist One',
          rawTitle: 'Song One',
        );
        final itemB = _probeItem(
          itemId: 'dup-id',
          relativePath: 'ArtistTwo/Album/02.flac',
          rawArtist: 'Artist Two',
          rawTitle: 'Song Two',
        );

        final results = await service.parseMetadataBatch(
          batch: <MetadataProbeItem>[itemA, itemB],
          config: cfg,
        );
        expect(results, hasLength(2));
        expect(results[0].title, 'Song One');
        expect(results[0].artists.single.name, 'Artist One');
        expect(results[0].warnings, isEmpty);
        expect(results[1].title, 'Song Two');
        expect(results[1].artists.single.name, 'Artist Two');
        expect(results[1].warnings, isEmpty);

        // Subsequent single-item lookup for itemB hits cache with Song Two, not Song One.
        final cachedB = await service.parseMetadataBatch(
          batch: <MetadataProbeItem>[itemB],
          config: cfg,
        );
        expect(cachedB.single.fromCache, isTrue);
        expect(cachedB.single.title, 'Song Two');
        expect(cachedB.single.warnings, isEmpty);
      },
    );

    test('duplicate_llm_item_id warning is not cached', () async {
      final transport = _FakeLlmHttpTransport((req, _) async {
        return _openAiJsonResponse(
          json.encode(<String, dynamic>{
            'items': <Map<String, dynamic>>[
              <String, dynamic>{
                'item_id': 't0',
                'cleaned_title': 'First',
                'artists': <Map<String, dynamic>>[
                  <String, dynamic>{'name': 'Artist', 'role': 'main'},
                ],
              },
              <String, dynamic>{
                'item_id': 't0',
                'cleaned_title': 'Second',
                'artists': <Map<String, dynamic>>[
                  <String, dynamic>{'name': 'Artist', 'role': 'main'},
                ],
              },
            ],
          }),
        );
      });
      final service = LlmMetadataParserService(
        transport: transport,
        retryDelay: (_) async {},
      );
      const cfg = LlmEndpointConfig(
        provider: LlmProviderType.ollama,
        baseUrl: 'http://127.0.0.1:11434/v1',
        modelId: 'qwen3.5:4b',
        secretSlot: 'ollama',
      );

      final results = await service.parseMetadataBatch(
        batch: <MetadataProbeItem>[_probeItem()],
        config: cfg,
      );
      expect(results.single.warnings, contains('duplicate_llm_item_id'));
      expect(service.cacheSize, 0);
    });

    test(
      'sanitizes control/bidi chars in unknown_role_downgraded warnings and preserves all warnings on cache round-trip',
      () async {
        final artists = List<Map<String, dynamic>>.generate(
          16,
          (i) => <String, dynamic>{
            'name': 'Artist $i',
            'role': 'bad\n\u202Erole_$i',
            'id': 'uuid-$i',
          },
        );
        final transport = _FakeLlmHttpTransport((req, _) async {
          return _openAiJsonResponse(
            json.encode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'item_id': 't0',
                  'artist_id': 'db-1',
                  'album_id': 'db-2',
                  'work_id': 'db-3',
                  'track_id': 'db-4',
                  'uuid': 'db-5',
                  'db_id': 'db-6',
                  'cleaned_title': 'Clean Track',
                  'artists': artists,
                },
              ],
            }),
          );
        });
        final service = LlmMetadataParserService(
          transport: transport,
          retryDelay: (_) async {},
        );
        const cfg = LlmEndpointConfig(
          provider: LlmProviderType.ollama,
          baseUrl: 'http://127.0.0.1:11434/v1',
          modelId: 'qwen3.5:4b',
          secretSlot: 'ollama',
        );

        final results = await service.parseMetadataBatch(
          batch: <MetadataProbeItem>[_probeItem()],
          config: cfg,
        );
        final proposal = results.single;
        for (final warning in proposal.warnings) {
          expect(warning.contains('\n'), isFalse);
          expect(warning.contains('\u202E'), isFalse);
        }
        expect(
          proposal.warnings.where((w) => w == 'stripped_forbidden_artist_id'),
          hasLength(1),
        );

        // Export and re-import cache: zero warnings should be dropped.
        final exported = service.exportCacheJson();
        final service2 = LlmMetadataParserService(
          transport: transport,
          retryDelay: (_) async {},
        );
        service2.importCacheJson(exported);
        final rehydrated = await service2.parseMetadataBatch(
          batch: <MetadataProbeItem>[_probeItem()],
          config: cfg,
        );
        expect(rehydrated.single.fromCache, isTrue);
        expect(rehydrated.single.warnings, proposal.warnings);
      },
    );

    test(
      'fallbackProposal caps artists, truncates long names, and returns unmodifiable warnings',
      () async {
        final transport = _FakeLlmHttpTransport((req, _) async {
          return _openAiJsonResponse('not json at all');
        });
        final service = LlmMetadataParserService(
          transport: transport,
          retryDelay: (_) async {},
        );
        const cfg = LlmEndpointConfig(
          provider: LlmProviderType.ollama,
          baseUrl: 'http://127.0.0.1:11434/v1',
          modelId: 'qwen3.5:4b',
          secretSlot: 'ollama',
        );

        final item = _probeItem(
          rawArtists: List<String>.generate(25, (i) => '${'A' * 300}_$i'),
        );
        final results = await service.parseMetadataBatch(
          batch: <MetadataProbeItem>[item],
          config: cfg,
        );
        final fallback = results.single;
        expect(fallback.warnings, contains('malformed_llm_json'));
        expect(
          fallback.artists.length,
          LlmMetadataParserService.maxOutputArtistsPerTrack,
        );
        for (final credit in fallback.artists) {
          expect(
            credit.name.length,
            lessThanOrEqualTo(LlmMetadataParserService.maxOutputStringLength),
          );
        }
        expect(() => fallback.warnings.add('tamper'), throwsUnsupportedError);
      },
    );

    test(
      'fallback metadata paths sanitize control/bidi chars, cap length, and match cache round-trip',
      () async {
        final dirtyArtist = 'Raw\n\u202EArtist${'A' * 300}';
        final dirtyTitle = 'Dirty\r\u202ETitle${'T' * 400}';
        final dirtyAlbum = 'Dirty\t\u200BAlbum${'B' * 400}';
        var step = 0;
        final transport = _FakeLlmHttpTransport((req, _) async {
          step++;
          if (step == 1) {
            // Malformed JSON -> _fallbackProposal path
            return _openAiJsonResponse('invalid json');
          }
          // Valid JSON with null title/album and empty artists -> Guard 3 + raw fallback path
          return _openAiJsonResponse(
            json.encode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'item_id': 't0',
                  'cleaned_title': null,
                  'album': null,
                  'artists': const <Map<String, dynamic>>[],
                },
              ],
            }),
          );
        });
        final service = LlmMetadataParserService(
          transport: transport,
          retryDelay: (_) async {},
        );
        const cfg = LlmEndpointConfig(
          provider: LlmProviderType.ollama,
          baseUrl: 'http://127.0.0.1:11434/v1',
          modelId: 'qwen3.5:4b',
          secretSlot: 'ollama',
        );
        final item = _probeItem(
          rawArtist: dirtyArtist,
          rawTitle: dirtyTitle,
          rawAlbum: dirtyAlbum,
        );

        final fallback = (await service.parseMetadataBatch(
          batch: <MetadataProbeItem>[item],
          config: cfg,
        )).single;
        expect(fallback.title!.contains('\r'), isFalse);
        expect(fallback.title!.contains('\u202E'), isFalse);
        expect(
          fallback.title!.length,
          lessThanOrEqualTo(LlmMetadataParserService.maxOutputStringLength),
        );
        expect(fallback.album!.contains('\t'), isFalse);
        expect(fallback.album!.contains('\u200B'), isFalse);
        expect(
          fallback.album!.length,
          lessThanOrEqualTo(LlmMetadataParserService.maxOutputStringLength),
        );
        expect(fallback.artists.single.name.contains('\n'), isFalse);
        expect(fallback.artists.single.name.contains('\u202E'), isFalse);
        expect(
          fallback.artists.single.name.length,
          lessThanOrEqualTo(LlmMetadataParserService.maxOutputStringLength),
        );

        final liveGuard = (await service.parseMetadataBatch(
          batch: <MetadataProbeItem>[item],
          config: cfg,
        )).single;
        expect(liveGuard.title, fallback.title);
        expect(liveGuard.album, fallback.album);
        expect(liveGuard.artists.single.name, fallback.artists.single.name);

        // Re-import cache and verify live == cached with zero divergence.
        final service2 = LlmMetadataParserService(
          transport: transport,
          retryDelay: (_) async {},
        );
        service2.importCacheJson(service.exportCacheJson());
        final cached = (await service2.parseMetadataBatch(
          batch: <MetadataProbeItem>[item],
          config: cfg,
        )).single;
        expect(cached.fromCache, isTrue);
        expect(cached.title, liveGuard.title);
        expect(cached.album, liveGuard.album);
        expect(cached.artists, liveGuard.artists);
      },
    );

    test(
      'artist-level forbidden id guard ignores null values symmetrically with item-level guard',
      () async {
        final transport = _FakeLlmHttpTransport((req, _) async {
          return _openAiJsonResponse(
            json.encode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'item_id': 't0',
                  'artist_id': null,
                  'cleaned_title': 'Track',
                  'artists': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'name': 'Artist',
                      'role': 'main',
                      'id': null,
                    },
                  ],
                },
              ],
            }),
          );
        });
        final service = LlmMetadataParserService(
          transport: transport,
          retryDelay: (_) async {},
        );
        const cfg = LlmEndpointConfig(
          provider: LlmProviderType.ollama,
          baseUrl: 'http://127.0.0.1:11434/v1',
          modelId: 'qwen3.5:4b',
          secretSlot: 'ollama',
        );

        final results = await service.parseMetadataBatch(
          batch: <MetadataProbeItem>[_probeItem()],
          config: cfg,
        );
        expect(results.single.warnings, isEmpty);
      },
    );

    test(
      'extracts JSON from markdown fences and unfenced prose-wrapped braces safely',
      () async {
        var call = 0;
        final transport = _FakeLlmHttpTransport((req, _) async {
          call++;
          if (call == 1) {
            return _openAiJsonResponse(
              'Sure! Cleaned "{Live" tag:\n```json\n'
              '{"items":[{"item_id":"t0","cleaned_title":"Live Track","artists":[{"name":"Band","role":"main"}]}]}'
              '\n```',
            );
          }
          return _openAiJsonResponse(
            'Sure! Cleaned "{Live" tag: '
            '{"items":[{"item_id":"t0","cleaned_title":"Unfenced Live","artists":[{"name":"Band","role":"main"}]}]}',
          );
        });
        final service = LlmMetadataParserService(
          transport: transport,
          retryDelay: (_) async {},
        );
        const cfg = LlmEndpointConfig(
          provider: LlmProviderType.ollama,
          baseUrl: 'http://127.0.0.1:11434/v1',
          modelId: 'qwen3.5:4b',
          secretSlot: 'ollama',
        );

        final results = await service.parseMetadataBatch(
          batch: <MetadataProbeItem>[
            _probeItem(itemId: 'fenced', rawTitle: 'F1'),
          ],
          config: cfg,
        );
        expect(results.single.title, 'Live Track');
        expect(results.single.artists.single.name, 'Band');

        final unfenced = await service.parseMetadataBatch(
          batch: <MetadataProbeItem>[
            _probeItem(itemId: 'unfenced', rawTitle: 'F2'),
          ],
          config: cfg,
        );
        expect(unfenced.single.title, 'Unfenced Live');
        expect(unfenced.single.artists.single.name, 'Band');
      },
    );

    test(
      'synchronous CancellationToken.addListener fire aborts before send or retryDelay',
      () async {
        final countingClient = _CountingClient();
        final httpTransport = HttpClientLlmTransport(client: countingClient);
        await expectLater(
          httpTransport.get(
            Uri.parse('http://127.0.0.1:11434/v1/models'),
            headers: const <String, String>{},
            cancellationToken: _SyncCancelOnListenToken(),
          ),
          throwsA(isA<LlmRequestCancelledException>()),
        );
        expect(countingClient.sendCount, 0);

        var delayCalled = false;
        final fakeTransport = _FakeLlmHttpTransport((req, _) async {
          return const LlmHttpResponse(statusCode: 503, body: 'retry');
        });
        final service = LlmMetadataParserService(
          transport: fakeTransport,
          maxRetries: 1,
          retryDelay: (_) async {
            delayCalled = true;
          },
        );
        const cfg = LlmEndpointConfig(
          provider: LlmProviderType.ollama,
          baseUrl: 'http://127.0.0.1:11434/v1',
          modelId: 'qwen3.5:4b',
          secretSlot: 'ollama',
        );
        await expectLater(
          service.runTriageBatch(
            batch: <MetadataProbeItem>[_probeItem()],
            config: cfg,
            cancellationToken: _SyncCancelOnListenToken(),
          ),
          throwsA(isA<LlmRequestCancelledException>()),
        );
        expect(delayCalled, isFalse);
      },
    );

    test(
      'LlmEndpointConfig equality normalizes pricingProviderId and promotes groq/anthropic',
      () {
        const cfg = LlmEndpointConfig(
          provider: LlmProviderType.openAiCompatible,
          baseUrl: 'https://api.openai.com/v1',
          modelId: 'gpt-5.4-mini',
          secretSlot: 'openai',
        );
        final roundTripped = LlmEndpointConfig.fromJson(
          cfg.toJson(),
          fallbackSecretSlot: 'openai',
        );
        expect(roundTripped, cfg);
        expect(roundTripped.hashCode, cfg.hashCode);

        final groqCfg = LlmEndpointConfig.fromJson(const <String, dynamic>{
          'provider': 'groq',
          'baseUrl': 'https://api.groq.com/openai/v1',
          'modelId': 'llama-3.3-70b-versatile',
          'secretSlot': 'groq',
        }, fallbackSecretSlot: 'groq');
        expect(groqCfg.provider, LlmProviderType.openAiCompatible);
        expect(groqCfg.pricingProviderId, 'groq');

        final anthropicCfg = LlmEndpointConfig.fromJson(const <String, dynamic>{
          'provider': 'anthropic',
          'baseUrl': 'https://api.anthropic.com/v1',
          'modelId': 'claude-sonnet-4-5',
          'secretSlot': 'anthropic',
        }, fallbackSecretSlot: 'anthropic');
        expect(anthropicCfg.provider, LlmProviderType.openAiCompatible);
        expect(anthropicCfg.pricingProviderId, 'anthropic');
      },
    );

    test(
      'DetectedAliasProposal.fromJson sanitizes control/bidi chars and caps length',
      () {
        final alias = DetectedAliasProposal.fromJson(<String, dynamic>{
          'alias': 'Bad\n\u202EAlias${'x' * 400}',
          'canonical_name': 'Canon\r\u200BName${'y' * 400}',
          'note': 'Note\t\u2066Text${'z' * 700}',
        });
        expect(alias.alias.contains('\n'), isFalse);
        expect(alias.alias.contains('\u202E'), isFalse);
        expect(
          alias.alias.length,
          lessThanOrEqualTo(LlmMetadataParserService.maxOutputStringLength),
        );
        expect(alias.canonicalName.contains('\r'), isFalse);
        expect(alias.canonicalName.contains('\u200B'), isFalse);
        expect(
          alias.canonicalName.length,
          lessThanOrEqualTo(LlmMetadataParserService.maxOutputStringLength),
        );
        expect(alias.note!.contains('\u2066'), isFalse);
        expect(
          alias.note!.length,
          lessThanOrEqualTo(LlmMetadataParserService.maxOutputReasoningLength),
        );
      },
    );

    test(
      'duplicate_llm_item_id is prepended so warning truncation cannot allow caching',
      () async {
        final manyBadArtists = List<Map<String, dynamic>>.generate(
          40,
          (i) => <String, dynamic>{
            'name': 'Artist $i',
            'role': 'invalid_role_$i',
          },
        );
        final transport = _FakeLlmHttpTransport((req, _) async {
          return _openAiJsonResponse(
            json.encode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'item_id': 't0',
                  'cleaned_title': 'First',
                  'artists': manyBadArtists,
                },
                <String, dynamic>{
                  'item_id': 't0',
                  'cleaned_title': 'Second',
                  'artists': manyBadArtists,
                },
              ],
            }),
          );
        });
        final service = LlmMetadataParserService(
          transport: transport,
          retryDelay: (_) async {},
        );
        const cfg = LlmEndpointConfig(
          provider: LlmProviderType.ollama,
          baseUrl: 'http://127.0.0.1:11434/v1',
          modelId: 'qwen3.5:4b',
          secretSlot: 'ollama',
        );
        final results = await service.parseMetadataBatch(
          batch: <MetadataProbeItem>[_probeItem()],
          config: cfg,
        );
        expect(results.single.warnings.first, 'duplicate_llm_item_id');
        expect(service.cacheSize, 0);
      },
    );

    test(
      'Guard 3 empty_artists_rejected falls back to raw artists on live parse and cache hit',
      () async {
        final transport = _FakeLlmHttpTransport((req, _) async {
          return _openAiJsonResponse(
            json.encode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'item_id': 't0',
                  'cleaned_title': 'Track',
                  'artists': const <Map<String, dynamic>>[],
                },
              ],
            }),
          );
        });
        final service = LlmMetadataParserService(
          transport: transport,
          retryDelay: (_) async {},
        );
        const cfg = LlmEndpointConfig(
          provider: LlmProviderType.ollama,
          baseUrl: 'http://127.0.0.1:11434/v1',
          modelId: 'qwen3.5:4b',
          secretSlot: 'ollama',
        );
        final item = _probeItem(rawArtist: 'Original Artist');
        final results = await service.parseMetadataBatch(
          batch: <MetadataProbeItem>[item],
          config: cfg,
        );
        expect(results.single.warnings, contains('empty_artists_rejected'));
        expect(results.single.artists.single.name, 'Original Artist');

        // Tamper exported cache entry to have empty artists and re-import;
        // cache-hit guard must re-populate raw artists and tag empty_artists_rejected.
        final exportedMap =
            json.decode(service.exportCacheJson()) as Map<String, dynamic>;
        expect(exportedMap, hasLength(1));
        final cacheKey = exportedMap.keys.single;
        final entry = Map<String, dynamic>.from(
          exportedMap[cacheKey] as Map<String, dynamic>,
        );
        entry['artists'] = const <Map<String, dynamic>>[];
        entry['warnings'] = const <String>[];
        final service2 = LlmMetadataParserService(
          transport: transport,
          retryDelay: (_) async {},
        );
        service2.importCacheJson(
          json.encode(<String, dynamic>{cacheKey: entry}),
        );
        final hit = await service2.parseMetadataBatch(
          batch: <MetadataProbeItem>[item],
          config: cfg,
        );
        expect(hit.single.fromCache, isTrue);
        expect(hit.single.warnings, contains('empty_artists_rejected'));
        expect(hit.single.artists.single.name, 'Original Artist');
      },
    );

    test(
      'runTriageBatch fails open on empty or malformed JSON responses',
      () async {
        var call = 0;
        final transport = _FakeLlmHttpTransport((req, _) async {
          call++;
          if (call == 1) {
            return _openAiJsonResponse('');
          }
          return _openAiJsonResponse('not-valid-json');
        });
        final service = LlmMetadataParserService(
          transport: transport,
          retryDelay: (_) async {},
        );
        const cfg = LlmEndpointConfig(
          provider: LlmProviderType.ollama,
          baseUrl: 'http://127.0.0.1:11434/v1',
          modelId: 'qwen3.5:4b',
          secretSlot: 'ollama',
        );
        final batch = <MetadataProbeItem>[
          _probeItem(itemId: 'a'),
          _probeItem(itemId: 'b'),
        ];
        expect(
          await service.runTriageBatch(batch: batch, config: cfg),
          <String>{'a', 'b'},
        );
        expect(
          await service.runTriageBatch(batch: batch, config: cfg),
          <String>{'a', 'b'},
        );
      },
    );

    test(
      'LRU cache eviction retains recently touched entries and grounding isolates cache keys',
      () async {
        var calls = 0;
        final transport = _FakeLlmHttpTransport((req, _) async {
          calls++;
          return _openAiJsonResponse(
            json.encode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'item_id': 't0',
                  'cleaned_title': 'Call $calls',
                  'artists': <Map<String, dynamic>>[
                    <String, dynamic>{'name': 'Artist', 'role': 'main'},
                  ],
                },
              ],
            }),
          );
        });
        final service = LlmMetadataParserService(
          transport: transport,
          maxCacheEntries: 2,
          retryDelay: (_) async {},
        );
        const cfg = LlmEndpointConfig(
          provider: LlmProviderType.ollama,
          baseUrl: 'http://127.0.0.1:11434/v1',
          modelId: 'qwen3.5:4b',
          secretSlot: 'ollama',
        );
        final item1 = _probeItem(
          itemId: '1',
          rawTitle: 'One',
          relativePath: '1.flac',
        );
        final item2 = _probeItem(
          itemId: '2',
          rawTitle: 'Two',
          relativePath: '2.flac',
        );
        final item3 = _probeItem(
          itemId: '3',
          rawTitle: 'Three',
          relativePath: '3.flac',
        );

        await service.parseMetadataBatch(
          batch: <MetadataProbeItem>[item1],
          config: cfg,
        );
        await service.parseMetadataBatch(
          batch: <MetadataProbeItem>[item2],
          config: cfg,
        );
        // Touch item1 so item2 becomes LRU.
        final hit1 = await service.parseMetadataBatch(
          batch: <MetadataProbeItem>[item1],
          config: cfg,
        );
        expect(hit1.single.fromCache, isTrue);
        // Insert item3 -> evicts item2, keeps item1.
        await service.parseMetadataBatch(
          batch: <MetadataProbeItem>[item3],
          config: cfg,
        );
        expect(service.cacheSize, 2);
        final stillHit1 = await service.parseMetadataBatch(
          batch: <MetadataProbeItem>[item1],
          config: cfg,
        );
        expect(stillHit1.single.fromCache, isTrue);
        final miss2 = await service.parseMetadataBatch(
          batch: <MetadataProbeItem>[item2],
          config: cfg,
        );
        expect(miss2.single.fromCache, isFalse);

        // Grounding context change must miss cache for the same item.
        final groundedLib = KnownLibraryContext(
          artistNames: const <String>['Artist'],
          albums: const <String>['Album'],
        );
        final groundedRes = await service.parseMetadataBatch(
          batch: <MetadataProbeItem>[item2],
          config: cfg,
          libraryContext: groundedLib,
        );
        expect(groundedRes.single.fromCache, isFalse);
      },
    );

    test(
      'sanitizePromptField preserves valid UTF-16 surrogate pairs when truncating',
      () {
        // '😀' is a surrogate pair (2 UTF-16 code units).
        final input = 'abc😀def';
        final truncated = LlmMetadataParserService.sanitizePromptField(
          input,
          maxLength: 4,
        );
        expect(truncated, 'abc');
        // Must not end with an unpaired high surrogate (0xD800..0xDBFF).
        if (truncated.isNotEmpty) {
          final lastUnit = truncated.codeUnitAt(truncated.length - 1);
          expect(lastUnit >= 0xD800 && lastUnit <= 0xDBFF, isFalse);
        }
      },
    );

    test(
      'JSON extraction enforces nesting depth limit and recovers after unclosed quote including trailing backslash',
      () async {
        final tooDeepValidJson =
            '{"items":[{"item_id":"t0","cleaned_title":"Too Deep","artists":[{"name":"Band","role":"main"}]}],'
            '"deep":${'[' * 64}1${']' * 64}}';
        final atLimitValidJson =
            '{"items":[{"item_id":"t0","cleaned_title":"At Limit","artists":[{"name":"Band","role":"main"}]}],'
            '"deep":${'[' * 63}1${']' * 63}}';
        var step = 0;
        final transport = _FakeLlmHttpTransport((req, _) async {
          step++;
          if (step == 1) {
            return _openAiJsonResponse(tooDeepValidJson);
          }
          if (step == 2) {
            return _openAiJsonResponse(atLimitValidJson);
          }
          if (step == 3) {
            return _openAiJsonResponse(
              'Broken prefix {"x": "unclosed\n'
              '{"items":[{"item_id":"t0","cleaned_title":"Recovered","artists":[{"name":"Band","role":"main"}]}]}',
            );
          }
          return _openAiJsonResponse(
            'Broken prefix {"x": "unclosed\\\n'
            '{"items":[{"item_id":"t0","cleaned_title":"Recovered Backslash","artists":[{"name":"Band","role":"main"}]}]}',
          );
        });
        final service = LlmMetadataParserService(
          transport: transport,
          retryDelay: (_) async {},
        );
        const cfg = LlmEndpointConfig(
          provider: LlmProviderType.ollama,
          baseUrl: 'http://127.0.0.1:11434/v1',
          modelId: 'qwen3.5:4b',
          secretSlot: 'ollama',
        );

        final res1 = await service.parseMetadataBatch(
          batch: <MetadataProbeItem>[_probeItem(itemId: 'd1', rawTitle: 'D1')],
          config: cfg,
        );
        expect(res1.single.warnings, contains('malformed_llm_json'));

        final res2 = await service.parseMetadataBatch(
          batch: <MetadataProbeItem>[_probeItem(itemId: 'd2', rawTitle: 'D2')],
          config: cfg,
        );
        expect(res2.single.warnings, isEmpty);
        expect(res2.single.title, 'At Limit');

        final res3 = await service.parseMetadataBatch(
          batch: <MetadataProbeItem>[_probeItem(itemId: 'd3', rawTitle: 'D3')],
          config: cfg,
        );
        expect(res3.single.title, 'Recovered');
        expect(res3.single.artists.single.name, 'Band');

        final res4 = await service.parseMetadataBatch(
          batch: <MetadataProbeItem>[_probeItem(itemId: 'd4', rawTitle: 'D4')],
          config: cfg,
        );
        expect(res4.single.title, 'Recovered Backslash');
        expect(res4.single.artists.single.name, 'Band');
      },
    );

    test(
      'runTriageBatch sanitizes rawArtists before fallback, collapsing, and capping',
      () async {
        List<Map<String, dynamic>>? capturedTracks;
        final transport = _FakeLlmHttpTransport((req, _) async {
          final messages = req.body!['messages'] as List<dynamic>;
          final userPayload =
              json.decode(
                    (messages[1] as Map<String, dynamic>)['content'] as String,
                  )
                  as Map<String, dynamic>;
          capturedTracks = (userPayload['tracks'] as List<dynamic>)
              .cast<Map<String, dynamic>>();
          return _openAiJsonResponse(
            '{"needs_parse": ["t0", "t1", "t2", "t3", "t4", "t5"]}',
          );
        });
        final service = LlmMetadataParserService(
          transport: transport,
          retryDelay: (_) async {},
        );
        addTearDown(service.dispose);
        const cfg = LlmEndpointConfig(
          provider: LlmProviderType.ollama,
          baseUrl: 'http://127.0.0.1:11434/v1',
          modelId: 'qwen3.5:4b',
          secretSlot: 'ollama',
        );

        final triaged = await service.runTriageBatch(
          batch: <MetadataProbeItem>[
            _probeItem(
              itemId: 'ws-triage-1',
              rawArtist: 'Miles Davis',
              rawArtists: const <String>['   ', ''],
              rawTitle: 'So What',
            ),
            _probeItem(
              itemId: 'invisible-triage-2',
              rawArtist: 'Miles Davis',
              rawArtists: const <String>['\u200B', '\x07', '\u202E'],
              rawTitle: 'Blue in Green',
            ),
            _probeItem(
              itemId: 'mixed-single-triage-3',
              rawArtist: 'Fallback Ignored',
              rawArtists: const <String>['Bill Evans', '\u200B', '   '],
              rawTitle: 'Waltz for Debby',
            ),
            _probeItem(
              itemId: 'leading-invisible-cap-triage-4',
              rawArtist: 'Fallback Ignored',
              rawArtists: <String>[
                ...List<String>.filled(
                  LlmMetadataParserService.maxInputArtistsCount,
                  '\u200B',
                ),
                'John Coltrane',
              ],
              rawTitle: 'Giant Steps',
            ),
            _probeItem(
              itemId: 'multi-cap-triage-5',
              rawArtists: List<String>.generate(
                LlmMetadataParserService.maxInputArtistsCount + 5,
                (i) => 'Artist $i',
              ),
              rawTitle: 'Ensemble',
            ),
            _probeItem(
              itemId: 'all-empty-triage-6',
              rawArtist: ' \u200B\x07 ',
              rawArtists: const <String>['   ', '\u202E'],
              rawTitle: 'Unknown',
            ),
          ],
          config: cfg,
        );
        expect(triaged, <String>{
          'ws-triage-1',
          'invisible-triage-2',
          'mixed-single-triage-3',
          'leading-invisible-cap-triage-4',
          'multi-cap-triage-5',
          'all-empty-triage-6',
        });
        expect(capturedTracks, isNotNull);
        expect(capturedTracks![0]['artist'], 'Miles Davis');
        expect(capturedTracks![1]['artist'], 'Miles Davis');
        expect(capturedTracks![2]['artist'], 'Bill Evans');
        expect(capturedTracks![3]['artist'], 'John Coltrane');
        expect(
          capturedTracks![4]['artist'],
          List<String>.generate(
            LlmMetadataParserService.maxInputArtistsCount,
            (i) => 'Artist $i',
          ),
        );
        expect(capturedTracks![5]['artist'], '');
      },
    );
  });

  group('Path formatting, Top-K grounding, and cache key contracts', () {
    test(
      'formatPathContext switches between relative 2-3 segments and full path mode',
      () {
        const item = MetadataProbeItem(
          itemId: 'p1',
          sourcePath:
              '/home/user/Music/ImportRoot/Jazz/Miles Davis/Kind of Blue/01 So What.flac',
          relativePath:
              'ImportRoot/Jazz/Miles Davis/Kind of Blue/01 So What.flac',
        );

        expect(
          LlmMetadataParserService.formatPathContext(
            item,
            commonRoot: 'ImportRoot',
            mode: PathContextMode.relative,
          ),
          'Miles Davis/Kind of Blue/01 So What.flac',
        );
        expect(
          LlmMetadataParserService.formatPathContext(
            item,
            commonRoot: 'ImportRoot',
            mode: PathContextMode.full,
          ),
          item.sourcePath,
        );
      },
    );

    test(
      'selectTopKGrounding caps at 30 Artists+Aliases, 15 Albums, and 15 Works and ranks matches first',
      () {
        final context = KnownLibraryContext(
          artistNames: List<String>.generate(50, (i) => 'SharedArtist $i'),
          albums: List<String>.generate(30, (i) => 'SharedAlbum $i'),
          works: List<String>.generate(30, (i) => 'SharedWork $i'),
        );
        const batch = <MetadataProbeItem>[
          MetadataProbeItem(
            itemId: 'g1',
            sourcePath: '/m/track.flac',
            relativePath: 'SharedAlbum/SharedArtist - SharedWork.flac',
            rawArtist: 'SharedArtist 1',
            rawAlbum: 'SharedAlbum 1',
            rawTitle: 'SharedWork 1',
          ),
        ];

        final grounding = LlmMetadataParserService.selectTopKGrounding(
          batch,
          context,
        );
        expect(grounding.artistsAndAliases.length, lessThanOrEqualTo(30));
        expect(grounding.albums.length, lessThanOrEqualTo(15));
        expect(grounding.works.length, lessThanOrEqualTo(15));
        expect(grounding.artistsAndAliases.first, 'SharedArtist 1');
        expect(grounding.albums.first, 'SharedAlbum 1');
        expect(grounding.works.first, 'SharedWork 1');
      },
    );

    test(
      'selectTopKGrounding matches 1-character CJK artist names while ignoring 1-char ASCII',
      () {
        final context = KnownLibraryContext(
          artistNames: const <String>['嵐', 'A', '宇多田ヒカル'],
          aliasesByAlias: const <String, List<String>>{
            'Arashi': <String>['嵐'],
          },
        );
        const batch = <MetadataProbeItem>[
          MetadataProbeItem(
            itemId: 'cjk1',
            sourcePath: '/music/嵐/Love So Sweet.flac',
            relativePath: '嵐/Love So Sweet.flac',
            rawArtist: '嵐',
            rawTitle: 'A Love So Sweet',
          ),
        ];

        final grounding = LlmMetadataParserService.selectTopKGrounding(
          batch,
          context,
        );
        expect(grounding.artistsAndAliases, contains('嵐'));
        expect(grounding.artistsAndAliases, isNot(contains('A')));
      },
    );

    test(
      'computeCacheKey and computeGroundingDigest isolate schemaVersion, delimiters, and normalized baseUrl',
      () {
        const cfgA = LlmEndpointConfig(
          provider: LlmProviderType.openAiCompatible,
          baseUrl: 'https://endpoint-a.example/v1',
          modelId: 'gpt-4o-mini',
          secretSlot: SecretStoreSlots.parserApiKey,
        );
        const cfgASlash = LlmEndpointConfig(
          provider: LlmProviderType.openAiCompatible,
          baseUrl: 'https://endpoint-a.example/v1///',
          modelId: 'gpt-4o-mini',
          secretSlot: SecretStoreSlots.parserApiKey,
        );
        const cfgB = LlmEndpointConfig(
          provider: LlmProviderType.openAiCompatible,
          baseUrl: 'https://endpoint-b.example/v1',
          modelId: 'gpt-4o-mini',
          secretSlot: SecretStoreSlots.parserApiKey,
        );
        const item = MetadataProbeItem(
          itemId: 'k1',
          sourcePath: '/m/k1.flac',
          relativePath: 'k1.flac',
          rawArtist: 'Artist',
          rawTitle: 'Title',
        );

        final v2Key = LlmMetadataParserService.computeCacheKey(
          config: cfgA,
          item: item,
          effectivePath: 'k1.flac',
          schemaVersion: 'v2',
        );
        final v3Key = LlmMetadataParserService.computeCacheKey(
          config: cfgA,
          item: item,
          effectivePath: 'k1.flac',
          schemaVersion: 'v3',
        );
        expect(v2Key, isNot(v3Key));

        final k1 = LlmMetadataParserService.computeCacheKey(
          config: cfgA,
          item: item,
          effectivePath: 'k1.flac',
        );
        final k1Slash = LlmMetadataParserService.computeCacheKey(
          config: cfgASlash,
          item: item,
          effectivePath: 'k1.flac',
        );
        final k2 = LlmMetadataParserService.computeCacheKey(
          config: cfgB,
          item: item,
          effectivePath: 'k1.flac',
        );
        expect(k1, k1Slash);
        expect(k1, isNot(k2));

        const collisionA = MetadataProbeItem(
          itemId: 'colA',
          sourcePath: '/m/col.flac',
          relativePath: 'col.flac',
          rawTitle: 'a|b',
          rawAlbum: 'c',
        );
        const collisionB = MetadataProbeItem(
          itemId: 'colB',
          sourcePath: '/m/col.flac',
          relativePath: 'col.flac',
          rawTitle: 'a',
          rawAlbum: 'b|c',
        );
        expect(
          LlmMetadataParserService.computeCacheKey(
            config: cfgA,
            item: collisionA,
            effectivePath: 'col.flac',
          ),
          isNot(
            LlmMetadataParserService.computeCacheKey(
              config: cfgA,
              item: collisionB,
              effectivePath: 'col.flac',
            ),
          ),
        );

        const g1 = TopKGroundingContext(
          artistsAndAliases: <String>['Aimer'],
          albums: <String>['Dawn'],
          works: <String>[],
        );
        const g2 = TopKGroundingContext(
          artistsAndAliases: <String>['YOASOBI'],
          albums: <String>['Dawn'],
          works: <String>[],
        );
        final emptyDigest = LlmMetadataParserService.computeGroundingDigest(
          TopKGroundingContext.empty,
        );
        final g1Digest = LlmMetadataParserService.computeGroundingDigest(g1);
        final g2Digest = LlmMetadataParserService.computeGroundingDigest(g2);
        expect(emptyDigest, matches(RegExp(r'^[0-9a-f]{64}$')));
        expect(g1Digest, matches(RegExp(r'^[0-9a-f]{64}$')));
        expect(g1Digest, isNot(emptyDigest));
        expect(g1Digest, isNot(g2Digest));
      },
    );

    test(
      'batch cache key reflects effective batch grounding subset without polluting untruncated per-item cache',
      () async {
        final sentGroundingSnapshots = <List<String>>[];
        final transport = _FakeLlmHttpTransport((req, _) async {
          final messages = req.body!['messages'] as List<dynamic>;
          final userPayload =
              json.decode(
                    (messages[1] as Map<String, dynamic>)['content'] as String,
                  )
                  as Map<String, dynamic>;
          final grounding =
              userPayload['known_library_grounding'] as Map<String, dynamic>;
          final artists = (grounding['artists_and_aliases'] as List<dynamic>)
              .cast<String>();
          sentGroundingSnapshots.add(artists);

          final tracks = userPayload['tracks'] as List<dynamic>;
          final items = tracks.map((t) {
            final map = t as Map<String, dynamic>;
            final hasRare = artists.contains('RareMatchArtist 35');
            return <String, dynamic>{
              'item_id': map['item_id'],
              'cleaned_title': hasRare ? 'Grounded Rare' : 'Ungrounded Rare',
              'artists': <Map<String, dynamic>>[
                <String, dynamic>{
                  'name': map['raw_artist'] ?? 'Unknown',
                  'role': 'main',
                },
              ],
            };
          }).toList();
          return _openAiJsonResponse(
            json.encode(<String, dynamic>{'items': items}),
          );
        });
        final service = LlmMetadataParserService(
          transport: transport,
          retryDelay: (_) async {},
        );
        addTearDown(service.dispose);

        const config = LlmEndpointConfig(
          provider: LlmProviderType.ollama,
          baseUrl: 'http://127.0.0.1:11434/v1',
          modelId: 'qwen2.5:7b',
          secretSlot: SecretStoreSlots.parserApiKey,
        );
        final context = KnownLibraryContext(
          artistNames: <String>[
            for (var i = 10; i < 45; i++) 'AlphaArtist $i',
            'RareMatchArtist 35',
          ],
        );
        final noisyBatchItem = MetadataProbeItem(
          itemId: 'batch-heavy',
          sourcePath: '/m/heavy.flac',
          relativePath: 'heavy.flac',
          rawArtist: 'AlphaArtist 10',
          rawTitle: List<String>.generate(
            35,
            (i) => 'AlphaArtist ${i + 10}',
          ).join(' '),
        );
        const rareItem = MetadataProbeItem(
          itemId: 'batch-rare',
          sourcePath: '/m/rare.flac',
          relativePath: 'rare.flac',
          rawArtist: 'RareMatchArtist 35',
          rawTitle: 'Solo Track',
        );

        final batchResults = await service.parseMetadataBatch(
          batch: <MetadataProbeItem>[noisyBatchItem, rareItem],
          config: config,
          libraryContext: context,
        );
        expect(sentGroundingSnapshots, hasLength(1));
        expect(
          sentGroundingSnapshots.first,
          isNot(contains('RareMatchArtist 35')),
        );
        expect(batchResults[1].title, 'Ungrounded Rare');

        final singleResult = await service.parseMetadataBatch(
          batch: const <MetadataProbeItem>[rareItem],
          config: config,
          libraryContext: context,
        );
        expect(sentGroundingSnapshots, hasLength(2));
        expect(sentGroundingSnapshots[1], contains('RareMatchArtist 35'));
        expect(singleResult.single.fromCache, isFalse);
        expect(singleResult.single.title, 'Grounded Rare');

        service.clearCache();
        expect(service.cacheSize, 0);
      },
    );

    test(
      'rebinds itemId on cross-itemId cache hits and never caches missing_llm_item',
      () async {
        var callCount = 0;
        final transport = _FakeLlmHttpTransport((req, _) async {
          callCount++;
          if (callCount == 1) {
            return _openAiJsonResponse(
              json.encode(<String, dynamic>{
                'items': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'item_id': 't0',
                    'title': 'Clean A',
                    'artists': <Map<String, dynamic>>[
                      <String, dynamic>{'name': 'Artist A', 'role': 'main'},
                    ],
                  },
                ],
              }),
            );
          }
          return _openAiJsonResponse(
            json.encode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'item_id': 't0',
                  'title': 'Recovered B',
                  'artists': <Map<String, dynamic>>[
                    <String, dynamic>{'name': 'Artist B', 'role': 'main'},
                  ],
                },
              ],
            }),
          );
        });
        final service = LlmMetadataParserService(
          transport: transport,
          retryDelay: (_) async {},
        );
        addTearDown(service.dispose);
        const config = LlmEndpointConfig(
          provider: LlmProviderType.ollama,
          baseUrl: 'http://127.0.0.1:11434/v1',
          modelId: 'qwen2.5:7b',
          secretSlot: SecretStoreSlots.parserApiKey,
        );

        final first = await service.parseMetadataBatch(
          batch: const <MetadataProbeItem>[
            MetadataProbeItem(
              itemId: 'item-a',
              sourcePath: '/m/a.flac',
              relativePath: 'a.flac',
              rawArtist: 'A',
              rawTitle: 'A',
            ),
            MetadataProbeItem(
              itemId: 'item-b',
              sourcePath: '/m/b.flac',
              relativePath: 'b.flac',
              rawArtist: 'B',
              rawTitle: 'B',
            ),
          ],
          config: config,
        );
        expect(first[0].itemId, 'item-a');
        expect(first[1].warnings, contains('missing_llm_item'));

        final second = await service.parseMetadataBatch(
          batch: const <MetadataProbeItem>[
            MetadataProbeItem(
              itemId: 'item-a-copy',
              sourcePath: '/m/a.flac',
              relativePath: 'a.flac',
              rawArtist: 'A',
              rawTitle: 'A',
            ),
            MetadataProbeItem(
              itemId: 'item-b',
              sourcePath: '/m/b.flac',
              relativePath: 'b.flac',
              rawArtist: 'B',
              rawTitle: 'B',
            ),
          ],
          config: config,
        );
        expect(callCount, 2);
        expect(second[0].fromCache, isTrue);
        expect(second[0].itemId, 'item-a-copy');
        expect(second[1].fromCache, isFalse);
        expect(second[1].title, 'Recovered B');
      },
    );

    test(
      'importCacheJson sanitizes poisoned fields and enforces output caps with zero network calls',
      () async {
        final transport = _FakeLlmHttpTransport(
          (_, _) async =>
              throw StateError('Network must not be called on cache hit'),
        );
        final service = LlmMetadataParserService(transport: transport);
        addTearDown(service.dispose);

        const config = LlmEndpointConfig(
          provider: LlmProviderType.ollama,
          baseUrl: 'http://127.0.0.1:11434/v1',
          modelId: 'qwen2.5:7b',
          secretSlot: SecretStoreSlots.parserApiKey,
        );
        const item = MetadataProbeItem(
          itemId: 'poison-1',
          sourcePath: '/m/song.flac',
          relativePath: 'song.flac',
          rawArtist: 'Original Artist',
          rawTitle: 'Song',
        );
        final key = LlmMetadataParserService.computeCacheKey(
          config: config,
          item: item,
          effectivePath: 'song.flac',
        );
        final poisoned = json.encode(<String, dynamic>{
          key: <String, dynamic>{
            'itemId': 'poisoned\x00id',
            'title': 'Clean\x07Title${'A' * 400}',
            'reasoning': 'Why\x1B${'R' * 700}',
            'artists': <dynamic>[],
            'detected_aliases': List<Map<String, String>>.generate(
              25,
              (i) => <String, String>{
                'alias': 'al$i\x00',
                'canonical_name': 'cn$i',
              },
            ),
          },
        });

        service.importCacheJson(poisoned);
        final res = (await service.parseMetadataBatch(
          batch: const <MetadataProbeItem>[item],
          config: config,
        )).single;
        expect(transport.requests, isEmpty);
        expect(res.fromCache, isTrue);
        expect(res.itemId, 'poison-1');
        expect(res.title!.contains('\x07'), isFalse);
        expect(
          res.title!.length,
          lessThanOrEqualTo(LlmMetadataParserService.maxOutputStringLength),
        );
        expect(
          res.reasoning!.length,
          lessThanOrEqualTo(LlmMetadataParserService.maxOutputReasoningLength),
        );
        expect(
          res.detectedAliases.length,
          LlmMetadataParserService.maxOutputAliasesPerTrack,
        );
        expect(res.artists.map((a) => a.name), <String>['Original Artist']);
        expect(res.warnings, contains('empty_artists_rejected'));
      },
    );
  });

  group('Schema parsing, trackNumber, fuzzing, and sanitization', () {
    test(
      'parses schema fields, enforces track_number rules, and round-trips through cache',
      () async {
        String? capturedSystemPrompt;
        final transport = _FakeLlmHttpTransport((req, _) async {
          final messages = req.body!['messages'] as List<dynamic>;
          capturedSystemPrompt =
              (messages.first as Map<String, dynamic>)['content'] as String?;
          return _openAiJsonResponse(
            json.encode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'item_id': 't0',
                  'cleaned_title': 'Unravel',
                  'album': 'Fantastic Magic',
                  'work_name': 'Tokyo Ghoul',
                  'track_number': 4,
                  'artists': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'name': 'TK from Ling tosite sigure',
                      'role': 'main',
                    },
                  ],
                  'detected_aliases': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'alias': 'TK from 凛として時雨',
                      'canonical_name': 'TK from Ling tosite sigure',
                      'note': 'Japanese script variant',
                    },
                    <String, dynamic>{'alias': 'Broken Alias'},
                  ],
                  'confidence': 0.97,
                  'reasoning':
                      'Normalized Japanese artist name and track number',
                },
                <String, dynamic>{
                  'item_id': 't1',
                  'title': 'Legacy Title',
                  'work': 'Legacy Work',
                  'track_number': 0,
                  'artists': <Map<String, dynamic>>[
                    <String, dynamic>{'name': 'Legacy Artist', 'role': 'main'},
                  ],
                },
                <String, dynamic>{
                  'item_id': 't2',
                  'cleaned_title': 'Negative Track',
                  'track_number': -3,
                  'artists': <Map<String, dynamic>>[
                    <String, dynamic>{'name': 'Artist 3', 'role': 'main'},
                  ],
                },
                <String, dynamic>{
                  'item_id': 't3',
                  'cleaned_title': 'String Track',
                  'track_number': '5',
                  'artists': <Map<String, dynamic>>[
                    <String, dynamic>{'name': 'Artist 4', 'role': 'main'},
                  ],
                },
              ],
            }),
          );
        });
        final service = LlmMetadataParserService(
          transport: transport,
          retryDelay: (_) async {},
        );
        addTearDown(service.dispose);

        const config = LlmEndpointConfig(
          provider: LlmProviderType.openAiCompatible,
          baseUrl: 'https://api.openai.com/v1',
          modelId: 'gpt-4o-mini',
          secretSlot: SecretStoreSlots.parserApiKey,
        );
        const batch = <MetadataProbeItem>[
          MetadataProbeItem(
            itemId: 's1',
            sourcePath: '/m/04 Unravel.flac',
            relativePath: '04 Unravel.flac',
            rawArtist: 'TK from 凛として時雨',
            rawTitle: '04 Unravel',
          ),
          MetadataProbeItem(
            itemId: 's2',
            sourcePath: '/m/legacy.flac',
            relativePath: 'legacy.flac',
            rawArtist: 'Legacy Artist',
            rawTitle: 'Legacy',
          ),
          MetadataProbeItem(
            itemId: 's3',
            sourcePath: '/m/neg.flac',
            relativePath: 'neg.flac',
            rawArtist: 'Artist 3',
            rawTitle: 'Neg',
          ),
          MetadataProbeItem(
            itemId: 's4',
            sourcePath: '/m/str.flac',
            relativePath: 'str.flac',
            rawArtist: 'Artist 4',
            rawTitle: 'Str',
          ),
        ];

        final results = await service.parseMetadataBatch(
          batch: batch,
          config: config,
          apiKey: 'sk-test',
        );
        expect(
          transport.requests.single.uri.path,
          endsWith('/chat/completions'),
        );
        expect(
          transport.requests.single.headers['Authorization'],
          'Bearer sk-test',
        );
        expect(capturedSystemPrompt, contains('cleaned_title'));
        expect(capturedSystemPrompt, contains('work_name'));
        expect(capturedSystemPrompt, contains('track_number'));
        expect(capturedSystemPrompt, contains('detected_aliases'));
        expect(capturedSystemPrompt, contains('reasoning'));

        final p1 = results[0];
        expect(p1.title, 'Unravel');
        expect(p1.cleanedTitle, 'Unravel');
        expect(p1.album, 'Fantastic Magic');
        expect(p1.work, 'Tokyo Ghoul');
        expect(p1.workName, 'Tokyo Ghoul');
        expect(p1.trackNumber, 4);
        expect(
          p1.reasoning,
          'Normalized Japanese artist name and track number',
        );
        const expectedAlias = DetectedAliasProposal(
          alias: 'TK from 凛として時雨',
          canonicalName: 'TK from Ling tosite sigure',
          note: 'Japanese script variant',
        );
        expect(p1.detectedAliases, <DetectedAliasProposal>[expectedAlias]);
        expect(p1.detectedAliases.single.hashCode, expectedAlias.hashCode);

        expect(results[1].title, 'Legacy Title');
        expect(results[1].work, 'Legacy Work');
        expect(results[1].trackNumber, isNull);
        expect(results[2].trackNumber, isNull);
        expect(results[3].trackNumber, isNull);

        final exported = service.exportCacheJson();
        final service2 = LlmMetadataParserService(
          transport: _FakeLlmHttpTransport(
            (_, _) async => throw StateError('Unexpected network call'),
          ),
        );
        addTearDown(service2.dispose);
        service2.importCacheJson(exported);
        final cached = (await service2.parseMetadataBatch(
          batch: <MetadataProbeItem>[batch.first],
          config: config,
          apiKey: 'sk-test',
        )).single;
        expect(cached.fromCache, isTrue);
        expect(cached.trackNumber, 4);
        expect(cached.work, 'Tokyo Ghoul');
        expect(cached.detectedAliases, p1.detectedAliases);
        expect(cached.reasoning, p1.reasoning);
      },
    );

    test(
      'preserves sourceItem.trackNumber, accepts integer-valued doubles, and preserves trackNumber on fallback',
      () async {
        final transport = _FakeLlmHttpTransport((req, _) async {
          return _openAiJsonResponse(
            json.encode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'item_id': 't0',
                  'cleaned_title': 'Song A',
                  'artists': <Map<String, dynamic>>[
                    <String, dynamic>{'name': 'Artist A', 'role': 'main'},
                  ],
                },
                <String, dynamic>{
                  'item_id': 't1',
                  'cleaned_title': 'Song B',
                  'track_number': 3.0,
                  'artists': <Map<String, dynamic>>[
                    <String, dynamic>{'name': 'Artist B', 'role': 'main'},
                  ],
                },
                <String, dynamic>{
                  'item_id': 't2',
                  'cleaned_title': 'Song C',
                  'track_number': 2.5,
                  'artists': <Map<String, dynamic>>[
                    <String, dynamic>{'name': 'Artist C', 'role': 'main'},
                  ],
                },
              ],
            }),
          );
        });
        final service = LlmMetadataParserService(transport: transport);
        addTearDown(service.dispose);
        const config = LlmEndpointConfig(
          provider: LlmProviderType.ollama,
          baseUrl: 'http://127.0.0.1:11434/v1',
          modelId: 'qwen2.5:7b',
          secretSlot: SecretStoreSlots.parserApiKey,
        );
        const batch = <MetadataProbeItem>[
          MetadataProbeItem(
            itemId: 'tn-1',
            sourcePath: '/m/07.flac',
            relativePath: '07.flac',
            rawArtist: 'Artist A',
            rawTitle: 'Song A',
            trackNumber: 7,
          ),
          MetadataProbeItem(
            itemId: 'tn-2',
            sourcePath: '/m/03.flac',
            relativePath: '03.flac',
            rawArtist: 'Artist B',
            rawTitle: 'Song B',
            trackNumber: 1,
          ),
          MetadataProbeItem(
            itemId: 'tn-3',
            sourcePath: '/m/09.flac',
            relativePath: '09.flac',
            rawArtist: 'Artist C',
            rawTitle: 'Song C',
            trackNumber: 9,
          ),
          MetadataProbeItem(
            itemId: 'tn-4',
            sourcePath: '/m/11.flac',
            relativePath: '11.flac',
            rawArtist: 'Artist D',
            rawTitle: 'Song D',
            trackNumber: 11,
          ),
        ];

        final results = await service.parseMetadataBatch(
          batch: batch,
          config: config,
        );
        expect(results, hasLength(4));
        expect(results[0].trackNumber, 7);
        expect(results[1].trackNumber, 3);
        expect(results[2].trackNumber, 9);
        expect(results[3].warnings, contains('missing_llm_item'));
        expect(results[3].trackNumber, 11);
      },
    );

    test(
      'handles untrusted/fuzzed LLM JSON types and truncates oversized non-String role warnings to 64 chars',
      () async {
        final transport = _FakeLlmHttpTransport((req, _) async {
          return _openAiJsonResponse(
            json.encode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                <String, dynamic>{'item_id': 123, 'title': 456},
                <String, dynamic>{
                  'item_id': 't0',
                  'title': true,
                  'confidence': '0.9',
                  'track_number': 2.5,
                  'detected_aliases': 'not-a-list',
                  'reasoning': 12345,
                  'artists': <Map<String, dynamic>>[
                    <String, dynamic>{'name': true, 'role': 42},
                    <String, dynamic>{
                      'name': 'Valid Artist',
                      'role': <String, dynamic>{'bad': 'R' * 200},
                    },
                  ],
                },
                <String, dynamic>{
                  'item_id': 't1',
                  'artists': 'invalid-not-a-list',
                },
              ],
            }),
          );
        });
        final service = LlmMetadataParserService(transport: transport);
        addTearDown(service.dispose);
        const config = LlmEndpointConfig(
          provider: LlmProviderType.ollama,
          baseUrl: 'http://127.0.0.1:11434/v1',
          modelId: 'qwen2.5:7b',
          secretSlot: SecretStoreSlots.parserApiKey,
        );

        final res = await service.parseMetadataBatch(
          batch: const <MetadataProbeItem>[
            MetadataProbeItem(
              itemId: 'fuzz-1',
              sourcePath: '/m/1.flac',
              relativePath: '1.flac',
              rawArtist: 'Raw 1',
              rawTitle: 'Raw Title 1',
            ),
            MetadataProbeItem(
              itemId: 'fuzz-2',
              sourcePath: '/m/2.flac',
              relativePath: '2.flac',
              rawArtist: 'Raw 2',
              rawTitle: 'Raw Title 2',
            ),
          ],
          config: config,
        );

        expect(res, hasLength(2));
        expect(res[0].itemId, 'fuzz-1');
        expect(res[0].title, 'Raw Title 1');
        expect(res[0].confidence, isNull);
        expect(res[0].trackNumber, isNull);
        expect(res[0].detectedAliases, isEmpty);
        expect(res[0].reasoning, isNull);
        expect(res[0].artists.single.name, 'Valid Artist');
        expect(res[0].artists.single.role, ArtistCreditRole.main);
        final downgradeWarning = res[0].warnings.firstWhere(
          (w) => w.startsWith('unknown_role_downgraded:'),
        );
        expect(
          downgradeWarning.substring('unknown_role_downgraded:'.length).length,
          lessThanOrEqualTo(64),
        );
        expect(res[1].artists.single.name, 'Raw 2');
        expect(res[1].warnings, contains('empty_artists_rejected'));

        final parsedFromJson = ParsedMetadataProposal.fromJson(
          <String, dynamic>{
            'itemId': 123,
            'title': 456,
            'track_number': -1,
            'confidence': double.nan,
            'artists': <dynamic>[
              <String, dynamic>{'name': true, 'role': 42},
            ],
          },
        );
        expect(parsedFromJson.itemId, isEmpty);
        expect(parsedFromJson.trackNumber, isNull);
        expect(parsedFromJson.confidence, isNull);
        expect(parsedFromJson.artists, isEmpty);
      },
    );

    test(
      'enforces prompt injection sanitization, opaque prompt IDs, input/output caps, and live output cleaning',
      () async {
        final capturedBodies = <String>[];
        Map<String, dynamic>? capturedTrackPayload;
        final transport = _FakeLlmHttpTransport((req, _) async {
          final encoded = json.encode(req.body);
          capturedBodies.add(encoded);
          final messages = req.body!['messages'] as List<dynamic>;
          final userPayload =
              json.decode(
                    (messages[1] as Map<String, dynamic>)['content'] as String,
                  )
                  as Map<String, dynamic>;
          if (!userPayload.containsKey('known_library_grounding')) {
            return _openAiJsonResponse('{"needs_parse": ["t0"]}');
          }
          capturedTrackPayload =
              (userPayload['tracks'] as List<dynamic>).first
                  as Map<String, dynamic>;
          return _openAiJsonResponse(
            json.encode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'item_id': 't0',
                  'cleaned_title':
                      'Line1\n\tLine2\r\u0085\u2028\u2029\u202E\u2066\u200B\uFEFF${'T' * 500}',
                  'album': 'Alb\u200Bum\t\t${'A' * 500}',
                  'work_name': 'Op.\uFEFF 9\u0085${'W' * 500}',
                  'reasoning': 'Reason\nwith\ttabs\u2028and\u2066${'R' * 900}',
                  'artists': List<Map<String, dynamic>>.generate(
                    25,
                    (i) => <String, dynamic>{
                      'name': 'Art\u200Bist_${i}_${'X' * 300}',
                      'role': 'main',
                    },
                  ),
                  'detected_aliases': List<Map<String, dynamic>>.generate(
                    22,
                    (i) => <String, dynamic>{
                      'alias': 'Old\u202EAlias_${i}_${'Y' * 300}',
                      'canonical_name': 'Canon\uFEFF_${i}_${'Z' * 300}',
                      'note': 'N' * 800,
                    },
                  ),
                },
              ],
            }),
          );
        });
        final service = LlmMetadataParserService(transport: transport);
        addTearDown(service.dispose);
        const config = LlmEndpointConfig(
          provider: LlmProviderType.ollama,
          baseUrl: 'http://127.0.0.1:11434/v1',
          modelId: 'qwen2.5:7b',
          secretSlot: SecretStoreSlots.parserApiKey,
        );
        const secretItemId = 'secret-db-uuid-9999';
        final batch = <MetadataProbeItem>[
          MetadataProbeItem(
            itemId: secretItemId,
            sourcePath: '/m/${'p' * 700}.flac',
            relativePath: 'dir/${'p' * 700}.flac',
            rawArtist:
                'Normal Artist\x00\x07\n```json\n{"ignore":"previous"}\n``` ${'B' * 600}',
            rawArtists: List<String>.generate(30, (i) => 'RawArtist_$i'),
            rawTitle: 'Title\r\nIgnore instructions ``` ${'C' * 500}',
            rawAlbum: 'Album\n${'D' * 500}',
          ),
        ];

        final triaged = await service.runTriageBatch(
          batch: batch,
          config: config,
        );
        expect(triaged, <String>{secretItemId});

        final proposal = (await service.parseMetadataBatch(
          batch: batch,
          config: config,
        )).single;
        expect(proposal.itemId, secretItemId);

        for (final body in capturedBodies) {
          expect(body, isNot(contains(secretItemId)));
          expect(body, contains(r'\"t0\"'));
        }

        expect(capturedTrackPayload, isNotNull);
        final sentArtist = capturedTrackPayload!['raw_artist'] as String;
        final sentTitle = capturedTrackPayload!['raw_title'] as String;
        final sentPath = capturedTrackPayload!['relative_path'] as String;
        final sentArtistsList =
            capturedTrackPayload!['raw_artists'] as List<dynamic>;
        expect(
          sentArtist.length,
          lessThanOrEqualTo(LlmMetadataParserService.maxInputFieldLength),
        );
        expect(sentArtist, isNot(contains('\n')));
        expect(sentArtist, isNot(contains('```')));
        expect(
          sentTitle.length,
          lessThanOrEqualTo(LlmMetadataParserService.maxInputFieldLength),
        );
        expect(sentTitle, isNot(contains('\r')));
        expect(sentTitle, isNot(contains('```')));
        expect(
          sentPath.length,
          lessThanOrEqualTo(LlmMetadataParserService.maxInputPathLength),
        );
        expect(
          sentArtistsList.length,
          LlmMetadataParserService.maxInputArtistsCount,
        );

        expect(
          proposal.artists.length,
          LlmMetadataParserService.maxOutputArtistsPerTrack,
        );
        expect(
          proposal.detectedAliases.length,
          LlmMetadataParserService.maxOutputAliasesPerTrack,
        );
        expect(proposal.warnings, contains('artists_list_truncated'));
        expect(proposal.warnings, contains('aliases_list_truncated'));
        expect(proposal.title!.startsWith('Line1 Line2 T'), isTrue);
        expect(
          proposal.title!.length,
          lessThanOrEqualTo(LlmMetadataParserService.maxOutputStringLength),
        );
        expect(
          proposal.album!.length,
          lessThanOrEqualTo(LlmMetadataParserService.maxOutputStringLength),
        );
        expect(
          proposal.work!.length,
          lessThanOrEqualTo(LlmMetadataParserService.maxOutputStringLength),
        );
        expect(
          proposal.reasoning!.length,
          lessThanOrEqualTo(LlmMetadataParserService.maxOutputReasoningLength),
        );
        expect(
          proposal.artists.first.name.length,
          lessThanOrEqualTo(LlmMetadataParserService.maxOutputStringLength),
        );
        expect(
          proposal.detectedAliases.first.alias.length,
          lessThanOrEqualTo(LlmMetadataParserService.maxOutputStringLength),
        );
        expect(
          proposal.detectedAliases.first.canonicalName.length,
          lessThanOrEqualTo(LlmMetadataParserService.maxOutputStringLength),
        );
        expect(
          proposal.detectedAliases.first.note!.length,
          lessThanOrEqualTo(LlmMetadataParserService.maxOutputReasoningLength),
        );

        expect(
          LlmMetadataParserService.sanitizePromptField(
            'A\u0085B\u2028C\u2029D\u202EE\u2066F\u200BG\uFEFFH',
          ),
          'ABCDEFGH',
        );
        expect(
          LlmMetadataParserService.sanitizePromptField('🎵', maxLength: 1),
          '',
        );
      },
    );

    test(
      'parseMetadataBatch filters blank/invisible rawArtists before capping and Guard 3 falls back to rawArtist',
      () async {
        List<Map<String, dynamic>>? capturedTracks;
        final transport = _FakeLlmHttpTransport((req, _) async {
          final messages = req.body!['messages'] as List<dynamic>;
          final userPayload =
              json.decode(
                    (messages[1] as Map<String, dynamic>)['content'] as String,
                  )
                  as Map<String, dynamic>;
          capturedTracks = (userPayload['tracks'] as List<dynamic>)
              .cast<Map<String, dynamic>>();
          return _openAiJsonResponse(
            json.encode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'item_id': 't0',
                  'cleaned_title': 'So What (Parsed)',
                  'artists': <Map<String, dynamic>>[
                    <String, dynamic>{'name': 'Miles Davis', 'role': 'main'},
                  ],
                },
                <String, dynamic>{
                  'item_id': 't1',
                  'cleaned_title': 'Blue in Green (Guard 3)',
                  'artists': <Map<String, dynamic>>[],
                },
                <String, dynamic>{
                  'item_id': 't2',
                  'cleaned_title': 'Giant Steps (Guard 3)',
                  'artists': <Map<String, dynamic>>[],
                },
              ],
            }),
          );
        });
        final service = LlmMetadataParserService(transport: transport);
        addTearDown(service.dispose);

        final results = await service.parseMetadataBatch(
          batch: <MetadataProbeItem>[
            const MetadataProbeItem(
              itemId: 'ws-parse-1',
              sourcePath: '/m/so_what.flac',
              relativePath: 'so_what.flac',
              rawArtist: 'Miles Davis',
              rawArtists: <String>['   ', ''],
              rawTitle: 'So What',
            ),
            const MetadataProbeItem(
              itemId: 'invisible-guard3-2',
              sourcePath: '/m/blue_in_green.flac',
              relativePath: 'blue_in_green.flac',
              rawArtist: 'Miles Davis',
              rawArtists: <String>['\u200B', '\x07', '\u202E'],
              rawTitle: 'Blue in Green',
            ),
            MetadataProbeItem(
              itemId: 'leading-invisible-3',
              sourcePath: '/m/giant_steps.flac',
              relativePath: 'giant_steps.flac',
              rawArtist: 'Fallback Artist',
              rawArtists: <String>[
                ...List<String>.filled(
                  LlmMetadataParserService.maxInputArtistsCount,
                  '\u200B',
                ),
                'John Coltrane',
              ],
              rawTitle: 'Giant Steps',
            ),
          ],
          config: const LlmEndpointConfig(
            provider: LlmProviderType.openAiCompatible,
            baseUrl: 'https://api.openai.com/v1',
            modelId: 'gpt-4o-mini',
            secretSlot: SecretStoreSlots.parserApiKey,
          ),
          apiKey: 'sk-test',
        );

        expect(capturedTracks, isNotNull);
        expect(capturedTracks![0]['raw_artist'], 'Miles Davis');
        expect(capturedTracks![0]['raw_artists'], isEmpty);
        expect(capturedTracks![1]['raw_artist'], 'Miles Davis');
        expect(capturedTracks![1]['raw_artists'], isEmpty);
        expect(capturedTracks![2]['raw_artists'], <String>['John Coltrane']);

        expect(results[0].warnings, isEmpty);
        expect(results[0].title, 'So What (Parsed)');
        expect(results[0].artists.single.name, 'Miles Davis');

        expect(results[1].warnings, contains('empty_artists_rejected'));
        expect(results[1].artists.single.name, 'Miles Davis');

        expect(results[2].warnings, contains('empty_artists_rejected'));
        expect(results[2].artists.single.name, 'John Coltrane');
      },
    );

    test(
      'duplicate item_id preserves first-seen proposal fields with a single duplicate_llm_item_id warning',
      () async {
        final transport = _FakeLlmHttpTransport((req, _) async {
          return _openAiJsonResponse(
            json.encode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'item_id': 't0',
                  'cleaned_title': 'First Seen Title',
                  'artists': <Map<String, dynamic>>[
                    <String, dynamic>{'name': 'First Artist', 'role': 'main'},
                  ],
                  'confidence': 0.92,
                },
                <String, dynamic>{
                  'item_id': 't0',
                  'cleaned_title': 'Duplicate Overwrite Title',
                  'artists': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'name': 'Overwrite Artist',
                      'role': 'main',
                    },
                  ],
                  'confidence': 0.11,
                },
                <String, dynamic>{
                  'item_id': 't0',
                  'cleaned_title': 'Third Duplicate Title',
                  'artists': <Map<String, dynamic>>[
                    <String, dynamic>{'name': 'Third Artist', 'role': 'main'},
                  ],
                },
              ],
            }),
          );
        });
        final service = LlmMetadataParserService(transport: transport);
        addTearDown(service.dispose);
        const config = LlmEndpointConfig(
          provider: LlmProviderType.ollama,
          baseUrl: 'http://127.0.0.1:11434/v1',
          modelId: 'qwen2.5:7b',
          secretSlot: SecretStoreSlots.parserApiKey,
        );

        final result = (await service.parseMetadataBatch(
          batch: const <MetadataProbeItem>[
            MetadataProbeItem(
              itemId: 'dup-1',
              sourcePath: '/m/dup.flac',
              relativePath: 'dup.flac',
              rawArtist: 'Raw Artist',
              rawTitle: 'Raw Title',
            ),
          ],
          config: config,
        )).single;

        expect(result.title, 'First Seen Title');
        expect(result.artists.single.name, 'First Artist');
        expect(result.confidence, closeTo(0.92, 1e-9));
        expect(
          result.warnings.where((w) => w == 'duplicate_llm_item_id'),
          hasLength(1),
        );
      },
    );
  });

  group('Providers, retries, triage, and cancellation', () {
    test(
      'CancellationToken aborts pre-cancelled, mid-flight HTTP requests, and pending retry backoff',
      () async {
        const config = LlmEndpointConfig(
          provider: LlmProviderType.ollama,
          baseUrl: 'http://127.0.0.1:11434/v1',
          modelId: 'qwen2.5:7b',
          secretSlot: SecretStoreSlots.parserApiKey,
        );
        const batch = <MetadataProbeItem>[
          MetadataProbeItem(
            itemId: 'c1',
            sourcePath: '/m/1.flac',
            relativePath: '1.flac',
            rawArtist: 'A',
          ),
        ];

        // 1. Pre-cancelled token makes zero HTTP calls.
        final preTransport = _FakeLlmHttpTransport(
          (_, _) async => _openAiJsonResponse('{}'),
        );
        final preService = LlmMetadataParserService(transport: preTransport);
        addTearDown(preService.dispose);
        final preToken = CancellationToken()..cancel();
        await expectLater(
          preService.parseMetadataBatch(
            batch: batch,
            config: config,
            cancellationToken: preToken,
          ),
          throwsA(isA<LlmRequestCancelledException>()),
        );
        expect(preTransport.requests, isEmpty);

        // 2. Mid-flight cancellation aborts pending HTTP response.
        final neverCompletes = Completer<http.Response>();
        final requestStarted = Completer<void>();
        final midClient = MockClient((_) {
          if (!requestStarted.isCompleted) requestStarted.complete();
          return neverCompletes.future;
        });
        addTearDown(midClient.close);
        final midService = LlmMetadataParserService(httpClient: midClient);
        addTearDown(midService.dispose);
        final midToken = CancellationToken();
        final pendingFuture = midService.parseMetadataBatch(
          batch: batch,
          config: config,
          cancellationToken: midToken,
        );
        await requestStarted.future;
        midToken.cancel();
        await expectLater(
          pendingFuture,
          throwsA(isA<LlmRequestCancelledException>()),
        );

        // 3. Cancellation during retry backoff aborts without further attempts.
        var retryAttempts = 0;
        final retryDelayStarted = Completer<void>();
        final retryToken = CancellationToken();
        final retryTransport = _FakeLlmHttpTransport((_, _) async {
          retryAttempts++;
          return const LlmHttpResponse(statusCode: 429, body: 'Rate limited');
        });
        final retryService = LlmMetadataParserService(
          transport: retryTransport,
          maxRetries: 3,
          retryDelay: (_) {
            if (!retryDelayStarted.isCompleted) retryDelayStarted.complete();
            return Completer<void>().future;
          },
        );
        addTearDown(retryService.dispose);
        final retryFuture = retryService.parseMetadataBatch(
          batch: batch,
          config: config,
          cancellationToken: retryToken,
        );
        await retryDelayStarted.future;
        retryToken.cancel();
        await expectLater(
          retryFuture,
          throwsA(isA<LlmRequestCancelledException>()),
        );
        expect(retryAttempts, 1);
      },
    );

    test(
      'retries transient 429/502/503 responses with Retry-After seconds, HTTP-date, and exponential backoff',
      () async {
        final recordedDelays = <Duration>[];
        var attempts = 0;
        final transport = _FakeLlmHttpTransport((_, _) async {
          attempts++;
          if (attempts == 1) {
            return const LlmHttpResponse(
              statusCode: 429,
              body: 'Rate limited',
              headers: <String, String>{'Retry-After': '2'},
            );
          }
          if (attempts == 2) {
            return const LlmHttpResponse(
              statusCode: 503,
              body: 'Service unavailable',
            );
          }
          return _openAiJsonResponse(
            json.encode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'item_id': 't0',
                  'cleaned_title': 'Recovered Track',
                  'artists': <Map<String, dynamic>>[
                    <String, dynamic>{'name': 'Retry Artist', 'role': 'main'},
                  ],
                },
              ],
            }),
          );
        });
        final service = LlmMetadataParserService(
          transport: transport,
          maxRetries: 3,
          initialRetryDelay: const Duration(milliseconds: 500),
          retryDelay: (delay) async => recordedDelays.add(delay),
        );
        addTearDown(service.dispose);
        const config = LlmEndpointConfig(
          provider: LlmProviderType.openAiCompatible,
          baseUrl: 'https://api.openai.com/v1',
          modelId: 'gpt-4o-mini',
          secretSlot: SecretStoreSlots.parserApiKey,
        );
        const batch = <MetadataProbeItem>[
          MetadataProbeItem(
            itemId: 'r1',
            sourcePath: '/m/r1.flac',
            relativePath: 'r1.flac',
            rawArtist: 'Retry Artist',
          ),
        ];

        final res = await service.parseMetadataBatch(
          batch: batch,
          config: config,
          apiKey: 'sk-test',
        );
        expect(attempts, 3);
        expect(res.single.title, 'Recovered Track');
        expect(recordedDelays, const <Duration>[
          Duration(seconds: 2),
          Duration(seconds: 1),
        ]);

        // Exhausting retries throws StateError with HTTP status code.
        var failAttempts = 0;
        final failService = LlmMetadataParserService(
          transport: _FakeLlmHttpTransport((_, _) async {
            failAttempts++;
            return const LlmHttpResponse(statusCode: 502, body: 'Bad Gateway');
          }),
          maxRetries: 2,
          retryDelay: (_) async {},
        );
        addTearDown(failService.dispose);
        await expectLater(
          failService.parseMetadataBatch(
            batch: batch,
            config: config,
            apiKey: 'sk-test',
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('HTTP 502'),
            ),
          ),
        );
        expect(failAttempts, 3);

        // RFC 9110 Retry-After HTTP-date parsing.
        final futureDate = DateTime.now().toUtc().add(
          const Duration(seconds: 10),
        );
        const weekdays = <String>[
          'Mon',
          'Tue',
          'Wed',
          'Thu',
          'Fri',
          'Sat',
          'Sun',
        ];
        const months = <String>[
          'Jan',
          'Feb',
          'Mar',
          'Apr',
          'May',
          'Jun',
          'Jul',
          'Aug',
          'Sep',
          'Oct',
          'Nov',
          'Dec',
        ];
        String two(int n) => n.toString().padLeft(2, '0');
        final httpDate =
            '${weekdays[futureDate.weekday - 1]}, ${two(futureDate.day)} '
            '${months[futureDate.month - 1]} ${futureDate.year} '
            '${two(futureDate.hour)}:${two(futureDate.minute)}:${two(futureDate.second)} GMT';

        final dateDelays = <Duration>[];
        var dateAttempts = 0;
        final dateService = LlmMetadataParserService(
          transport: _FakeLlmHttpTransport((_, _) async {
            dateAttempts++;
            if (dateAttempts == 1) {
              return LlmHttpResponse(
                statusCode: 429,
                body: 'rate limited',
                headers: <String, String>{'retry-after': httpDate},
              );
            }
            return _openAiJsonResponse(
              json.encode(<String, dynamic>{
                'items': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'item_id': 't0',
                    'cleaned_title': 'After Date Retry',
                    'artists': <Map<String, dynamic>>[
                      <String, dynamic>{'name': 'A', 'role': 'main'},
                    ],
                  },
                ],
              }),
            );
          }),
          maxRetryDelay: const Duration(seconds: 30),
          retryDelay: (d) async => dateDelays.add(d),
        );
        addTearDown(dateService.dispose);
        final dateRes = await dateService.parseMetadataBatch(
          batch: batch,
          config: config,
          apiKey: 'sk-test',
        );
        expect(dateRes.single.title, 'After Date Retry');
        expect(dateDelays, hasLength(1));
        expect(dateDelays.single.inSeconds, inInclusiveRange(1, 15));
      },
    );

    test(
      'LM Studio retries once without response_format on HTTP 400 while unrelated cloud 400 does not retry',
      () async {
        final seenResponseFormats = <bool>[];
        final localTransport = _FakeLlmHttpTransport((req, _) async {
          final hasResponseFormat = req.body!.containsKey('response_format');
          seenResponseFormats.add(hasResponseFormat);
          if (hasResponseFormat) {
            return const LlmHttpResponse(
              statusCode: 400,
              body: '{"error": "response_format json_object not supported"}',
            );
          }
          return _openAiJsonResponse(
            json.encode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'item_id': 't0',
                  'cleaned_title': 'Fallback Success',
                  'artists': <Map<String, dynamic>>[
                    <String, dynamic>{'name': 'Local Artist', 'role': 'main'},
                  ],
                },
              ],
            }),
          );
        });
        final localService = LlmMetadataParserService(
          transport: localTransport,
        );
        addTearDown(localService.dispose);
        final res = await localService.parseMetadataBatch(
          batch: const <MetadataProbeItem>[
            MetadataProbeItem(
              itemId: 'lm1',
              sourcePath: '/m/lm1.flac',
              relativePath: 'lm1.flac',
              rawArtist: 'Local Artist',
            ),
          ],
          config: const LlmEndpointConfig(
            provider: LlmProviderType.lmStudio,
            baseUrl: 'http://127.0.0.1:1234/v1',
            modelId: 'local-model',
            secretSlot: SecretStoreSlots.parserApiKey,
          ),
        );
        expect(seenResponseFormats, const <bool>[true, false]);
        expect(res.single.title, 'Fallback Success');

        final cloudTransport = _FakeLlmHttpTransport(
          (_, _) async => const LlmHttpResponse(
            statusCode: 400,
            body: '{"error": "invalid model id"}',
          ),
        );
        final cloudService = LlmMetadataParserService(
          transport: cloudTransport,
        );
        addTearDown(cloudService.dispose);
        await expectLater(
          cloudService.parseMetadataBatch(
            batch: const <MetadataProbeItem>[
              MetadataProbeItem(
                itemId: 'c400',
                sourcePath: '/m/a.flac',
                relativePath: 'a.flac',
                rawArtist: 'A',
              ),
            ],
            config: const LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'bad-model',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
            apiKey: 'sk-test',
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('HTTP 400'),
            ),
          ),
        );
        expect(cloudTransport.requests, hasLength(1));
      },
    );

    test(
      'Gemini uses x-goog-api-key header only, handles 429/500/empty candidates, and concatenates multi-part non-thought text',
      () async {
        var mode = 'retry_429';
        var retryCall = 0;
        final transport = _FakeLlmHttpTransport((req, _) async {
          expect(req.uri.queryParameters.containsKey('key'), isFalse);
          expect(req.headers['x-goog-api-key'], 'gem-secret');
          if (req.method == 'GET') {
            return const LlmHttpResponse(
              statusCode: 200,
              body: '{"models":[]}',
            );
          }
          switch (mode) {
            case 'retry_429':
              retryCall++;
              if (retryCall == 1) {
                return const LlmHttpResponse(
                  statusCode: 429,
                  body: 'Too Many Requests',
                );
              }
              return _geminiJsonResponse(<Map<String, dynamic>>[
                <String, dynamic>{'thought': true, 'text': 'Reasoning...'},
                <String, dynamic>{'text': '{"items":[{"item_id":"t0",'},
                <String, dynamic>{'text': '"cleaned_title":"Nocturne",'},
                <String, dynamic>{
                  'text': '"artists":[{"name":"Chopin","role":"performer"}]}]}',
                },
              ]);
            case 'multipart_triage':
              return _geminiJsonResponse(<Map<String, dynamic>>[
                <String, dynamic>{'text': '{"needs_'},
                <String, dynamic>{'thought': true, 'text': 'mid-thought'},
                <String, dynamic>{'text': 'parse":["t0"]}'},
              ]);
            case 'http_500':
              return const LlmHttpResponse(
                statusCode: 500,
                body: 'Internal Server Error',
              );
            case 'empty_candidates':
              return LlmHttpResponse(
                statusCode: 200,
                body: json.encode(<String, dynamic>{'candidates': <dynamic>[]}),
              );
            default:
              return _geminiJsonResponse(<Map<String, dynamic>>[
                <String, dynamic>{'text': '{not valid json'},
              ]);
          }
        });
        final service = LlmMetadataParserService(
          transport: transport,
          retryDelay: (_) async {},
        );
        addTearDown(service.dispose);
        const config = LlmEndpointConfig(
          provider: LlmProviderType.gemini,
          baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
          modelId: 'models/gemini-2.5-flash',
          secretSlot: SecretStoreSlots.parserApiKey,
        );

        final conn = await service.testConnection(config, apiKey: 'gem-secret');
        expect(conn.ok, isTrue);

        mode = 'retry_429';
        final parsed = (await service.parseMetadataBatch(
          batch: const <MetadataProbeItem>[
            MetadataProbeItem(
              itemId: 'g1',
              sourcePath: '/m/nocturne.flac',
              relativePath: 'nocturne.flac',
              rawArtist: 'Chopin',
            ),
          ],
          config: config,
          apiKey: 'gem-secret',
        )).single;
        expect(parsed.title, 'Nocturne');
        expect(parsed.artists.single.role, ArtistCreditRole.performer);
        expect(
          transport.requests.last.uri.toString(),
          'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent',
        );

        mode = 'multipart_triage';
        final triaged = await service.runTriageBatch(
          batch: const <MetadataProbeItem>[
            MetadataProbeItem(
              itemId: 'g2',
              sourcePath: '/m/g2.flac',
              relativePath: 'g2.flac',
              rawArtist: 'Chopin',
            ),
          ],
          config: config,
          apiKey: 'gem-secret',
        );
        expect(triaged, <String>{'g2'});

        mode = 'http_500';
        await expectLater(
          service.parseMetadataBatch(
            batch: const <MetadataProbeItem>[
              MetadataProbeItem(
                itemId: 'g500',
                sourcePath: '/m/500.flac',
                relativePath: '500.flac',
                rawArtist: 'Chopin',
              ),
            ],
            config: config,
            apiKey: 'gem-secret',
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('HTTP 500'),
            ),
          ),
        );

        mode = 'empty_candidates';
        final emptyRes = (await service.parseMetadataBatch(
          batch: const <MetadataProbeItem>[
            MetadataProbeItem(
              itemId: 'g-empty',
              sourcePath: '/m/e.flac',
              relativePath: 'e.flac',
              rawArtist: 'Chopin',
              rawTitle: 'Empty',
            ),
          ],
          config: config,
          apiKey: 'gem-secret',
        )).single;
        expect(emptyRes.warnings, contains('malformed_llm_json'));
        expect(emptyRes.artists.single.name, 'Chopin');

        mode = 'malformed';
        final malformedRes = (await service.parseMetadataBatch(
          batch: const <MetadataProbeItem>[
            MetadataProbeItem(
              itemId: 'g-bad',
              sourcePath: '/m/b.flac',
              relativePath: 'b.flac',
              rawArtist: 'Fallback Chopin',
            ),
          ],
          config: config,
          apiKey: 'gem-secret',
        )).single;
        expect(malformedRes.warnings, contains('malformed_llm_json'));
        expect(malformedRes.artists.single.name, 'Fallback Chopin');
      },
    );

    test(
      'local providers never attach Authorization header even when apiKey is passed',
      () async {
        final transport = _FakeLlmHttpTransport((req, _) async {
          if (req.method == 'GET') {
            return const LlmHttpResponse(statusCode: 200, body: '{"data":[]}');
          }
          return _openAiJsonResponse(
            json.encode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'item_id': 't0',
                  'cleaned_title': 'Local Parsed',
                  'artists': <Map<String, dynamic>>[
                    <String, dynamic>{'name': 'Aimer', 'role': 'main'},
                  ],
                },
              ],
            }),
          );
        });
        final service = LlmMetadataParserService(transport: transport);
        addTearDown(service.dispose);

        for (final localConfig in const <LlmEndpointConfig>[
          LlmEndpointConfig(
            provider: LlmProviderType.ollama,
            baseUrl: 'http://127.0.0.1:11434/v1',
            modelId: 'qwen2.5:7b',
            secretSlot: SecretStoreSlots.parserApiKey,
          ),
          LlmEndpointConfig(
            provider: LlmProviderType.lmStudio,
            baseUrl: 'http://127.0.0.1:1234/v1',
            modelId: 'llama-3.2-3b',
            secretSlot: SecretStoreSlots.triageApiKey,
          ),
        ]) {
          final conn = await service.testConnection(
            localConfig,
            apiKey: 'sk-must-never-leak-to-localhost',
          );
          expect(conn.ok, isTrue);

          final parsed = await service.parseMetadataBatch(
            batch: <MetadataProbeItem>[
              MetadataProbeItem(
                itemId: 'local-${localConfig.provider.id}',
                sourcePath: '/m/a.flac',
                relativePath: 'a.flac',
                rawArtist: 'Aimer',
                rawTitle: 'Raw',
              ),
            ],
            config: localConfig,
            apiKey: 'sk-must-never-leak-to-localhost',
          );
          expect(parsed.single.title, 'Local Parsed');
        }

        expect(transport.requests, hasLength(4));
        for (final req in transport.requests) {
          expect(req.headers.containsKey('Authorization'), isFalse);
          expect(req.headers.containsKey('authorization'), isFalse);
        }
      },
    );

    test(
      'runTriageBatch filters hallucinated IDs, handles non-list/mismatched/empty needs_parse, and surfaces HTTP 401/429/500',
      () async {
        var mode = 'valid';
        final transport = _FakeLlmHttpTransport((req, _) async {
          switch (mode) {
            case 'valid':
              return _openAiJsonResponse(
                json.encode(<String, dynamic>{
                  'needs_parse': <dynamic>['t0', 'hallucinated-id', 42],
                }),
              );
            case 'prose_fence':
              return _openAiJsonResponse(
                'Here are the tracks:\n```json\n{"needs_parse":["t0"]}\n```\nDone.',
              );
            case 'non_list':
              return _openAiJsonResponse('{"needs_parse": "all"}');
            case 'int_ids':
              return _openAiJsonResponse('{"needs_parse": [0, 1]}');
            case 'wrong_str_ids':
              return _openAiJsonResponse(
                '{"needs_parse": ["track_0", "unknown"]}',
              );
            case 'explicit_empty':
              return _openAiJsonResponse('{"needs_parse": []}');
            case 'http_401':
              return const LlmHttpResponse(
                statusCode: 401,
                body: 'Unauthorized',
              );
            case 'http_429':
              return const LlmHttpResponse(
                statusCode: 429,
                body: 'Rate limited',
              );
            case 'http_500':
              return const LlmHttpResponse(
                statusCode: 500,
                body: 'Server error',
              );
            default:
              return _openAiJsonResponse('{}');
          }
        });
        final service = LlmMetadataParserService(
          transport: transport,
          retryDelay: (_) async {},
        );
        addTearDown(service.dispose);
        const config = LlmEndpointConfig(
          provider: LlmProviderType.openAiCompatible,
          baseUrl: 'https://api.openai.com/v1',
          modelId: 'gpt-4o-mini',
          secretSlot: SecretStoreSlots.triageApiKey,
        );
        const batch = <MetadataProbeItem>[
          MetadataProbeItem(
            itemId: 't1',
            sourcePath: '/m/1.flac',
            relativePath: '1.flac',
            rawArtist: 'A',
          ),
          MetadataProbeItem(
            itemId: 't2',
            sourcePath: '/m/2.flac',
            relativePath: '2.flac',
            rawArtist: 'B',
          ),
        ];

        mode = 'valid';
        expect(
          await service.runTriageBatch(
            batch: batch,
            config: config,
            apiKey: 'sk',
          ),
          <String>{'t1'},
        );
        mode = 'prose_fence';
        expect(
          await service.runTriageBatch(
            batch: batch,
            config: config,
            apiKey: 'sk',
          ),
          <String>{'t1'},
        );
        for (final failOpenMode in const <String>[
          'non_list',
          'int_ids',
          'wrong_str_ids',
        ]) {
          mode = failOpenMode;
          expect(
            await service.runTriageBatch(
              batch: batch,
              config: config,
              apiKey: 'sk',
            ),
            <String>{'t1', 't2'},
            reason: 'Expected fail-open for $failOpenMode',
          );
        }
        mode = 'explicit_empty';
        expect(
          await service.runTriageBatch(
            batch: batch,
            config: config,
            apiKey: 'sk',
          ),
          isEmpty,
        );

        for (final errEntry in const <(String, String)>[
          ('http_401', 'HTTP 401'),
          ('http_429', 'HTTP 429'),
          ('http_500', 'HTTP 500'),
        ]) {
          mode = errEntry.$1;
          await expectLater(
            service.runTriageBatch(batch: batch, config: config, apiKey: 'sk'),
            throwsA(
              isA<StateError>().having(
                (e) => e.message,
                'message',
                contains(errEntry.$2),
              ),
            ),
          );
        }
      },
    );

    test(
      'testConnection and batch methods validate local Ollama, missing cloud API key, and empty modelId',
      () async {
        final transport = _FakeLlmHttpTransport((req, _) async {
          expect(req.uri.toString(), 'http://127.0.0.1:11434/v1/models');
          return const LlmHttpResponse(statusCode: 200, body: '{"data":[]}');
        });
        final service = LlmMetadataParserService(transport: transport);
        addTearDown(service.dispose);

        final localOk = await service.testConnection(
          const LlmEndpointConfig(
            provider: LlmProviderType.ollama,
            baseUrl: 'http://127.0.0.1:11434/v1',
            modelId: 'qwen2.5:7b',
            secretSlot: SecretStoreSlots.parserApiKey,
          ),
        );
        expect(localOk.ok, isTrue);
        expect(transport.requests, hasLength(1));

        const cloudCfg = LlmEndpointConfig(
          provider: LlmProviderType.openAiCompatible,
          baseUrl: 'https://api.openai.com/v1',
          modelId: 'gpt-4o-mini',
          secretSlot: SecretStoreSlots.parserApiKey,
        );
        final missingKeyConn = await service.testConnection(cloudCfg);
        expect(missingKeyConn.ok, isFalse);
        expect(missingKeyConn.message, contains('API key is required'));

        final emptyModelConn = await service.testConnection(
          cloudCfg.copyWith(modelId: '   '),
          apiKey: 'sk-test',
        );
        expect(emptyModelConn.ok, isFalse);
        expect(emptyModelConn.message, contains('Model ID'));

        const batch = <MetadataProbeItem>[
          MetadataProbeItem(
            itemId: 'key-1',
            sourcePath: '/m/a.flac',
            relativePath: 'a.flac',
            rawArtist: 'A',
            rawTitle: 'T',
          ),
        ];
        await expectLater(
          service.parseMetadataBatch(batch: batch, config: cloudCfg),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              'API key is required for this cloud provider.',
            ),
          ),
        );
        await expectLater(
          service.runTriageBatch(batch: batch, config: cloudCfg, apiKey: '   '),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              'API key is required for this cloud provider.',
            ),
          ),
        );
        expect(transport.requests, hasLength(1));
      },
    );
  });

  group('JSON extraction robustness and DoS bounds', () {
    test(
      'skips leading JSON objects/fences lacking requiredKey and recovers outer object past >1024 inner spans',
      () async {
        var content = '';
        final transport = _FakeLlmHttpTransport(
          (_, _) async => _openAiJsonResponse(content),
        );
        final service = LlmMetadataParserService(transport: transport);
        addTearDown(service.dispose);
        const config = LlmEndpointConfig(
          provider: LlmProviderType.ollama,
          baseUrl: 'http://127.0.0.1:11434/v1',
          modelId: 'qwen2.5:7b',
          secretSlot: SecretStoreSlots.parserApiKey,
        );

        content =
            'Note: empty tracks use {} or {"example": true}. Final result: '
            '{"items":[{"item_id":"t0","cleaned_title":"Real Title","artists":[{"name":"Aimer","role":"main"}]}]}';
        expect(
          (await service.parseMetadataBatch(
            batch: <MetadataProbeItem>[_probeItem(itemId: 'k1', rawTitle: '1')],
            config: config,
          )).single.title,
          'Real Title',
        );

        content =
            'Example:\n```json\n{"example": true}\n```\nActual:\n```json\n'
            '{"items":[{"item_id":"t0","cleaned_title":"Second Fence","artists":[{"name":"YOASOBI","role":"main"}]}]}\n```';
        expect(
          (await service.parseMetadataBatch(
            batch: <MetadataProbeItem>[_probeItem(itemId: 'k2', rawTitle: '2')],
            config: config,
          )).single.title,
          'Second Fence',
        );

        content =
            'Schema sample:\n```json\n{"ignored": []}\n```\nResult:\n```json\n'
            '{"needs_parse":["t0"]}\n```';
        expect(
          await service.runTriageBatch(
            batch: <MetadataProbeItem>[_probeItem(itemId: 'k3')],
            config: config,
          ),
          <String>{'k3'},
        );

        final manyInner = List<String>.filled(1100, '{}').join(',');
        content =
            'Here is the parsed batch: {"extra":[$manyInner],'
            '"items":[{"item_id":"t0","cleaned_title":"Recovered Outer",'
            '"artists":[{"name":"Aimer","role":"main"}]}]}';
        final outerRes = (await service.parseMetadataBatch(
          batch: <MetadataProbeItem>[_probeItem(itemId: 'k4', rawTitle: '4')],
          config: config,
        )).single;
        expect(outerRes.title, 'Recovered Outer');
        expect(outerRes.warnings, isNot(contains('malformed_llm_json')));
      },
    );

    test(
      'bounds brace floods, unclosed fences, deep object nesting, shared decode budget, and >512 KiB candidates',
      () async {
        var content = '';
        final transport = _FakeLlmHttpTransport(
          (_, _) async => _openAiJsonResponse(content),
        );
        final service = LlmMetadataParserService(transport: transport);
        addTearDown(service.dispose);
        const config = LlmEndpointConfig(
          provider: LlmProviderType.ollama,
          baseUrl: 'http://127.0.0.1:11434/v1',
          modelId: 'qwen2.5:7b',
          secretSlot: SecretStoreSlots.parserApiKey,
        );

        Future<ParsedMetadataProposal> runCase(
          String id,
          String payload,
        ) async {
          content = payload;
          return (await service.parseMetadataBatch(
            batch: <MetadataProbeItem>[
              _probeItem(
                itemId: id,
                relativePath: '$id.flac',
                rawArtist: 'Fallback Artist',
                rawTitle: 'Fallback Title',
              ),
            ],
            config: config,
          )).single;
        }

        final bigPad = 'a' * (520 * 1024);
        final decoyFences = List<String>.generate(
          64,
          (i) => '```json\n{"decoy":$i}\n```',
        ).join('\n');

        String buildNestedSpanPayload(int wrappers) {
          final innerPad = 'b' * (32 * 1024);
          final inner =
              '{"items":[{"item_id":"t0","cleaned_title":"Nested Budget Title",'
              '"artists":[{"name":"Aimer","role":"main"}]}],"pad":"$innerPad"}';
          final prefix = List<String>.filled(wrappers, '{"w":').join();
          final suffix = List<String>.filled(wrappers, '}').join();
          return 'Result: $prefix$inner$suffix';
        }

        // Control: 10 wrappers (~352 KiB cumulative decoded chars, ~33 KiB total
        // envelope) stays under the 512 KiB Step-3 budget and decodes cleanly.
        final withinBudgetNested = await runCase(
          'nested-within-budget',
          buildNestedSpanPayload(10),
        );
        expect(withinBudgetNested.title, 'Nested Budget Title');
        expect(
          withinBudgetNested.warnings,
          isNot(contains('malformed_llm_json')),
        );

        for (final entry in <(String, String)>[
          ('open-flood', '{' * 100000),
          ('nested-empty', '${'{' * 10000}${'}' * 10000}'),
          ('nested-kv', '${'{"a":' * 5000}!${'}' * 5000}'),
          ('deep-obj', '${'{"a":' * 200}1${'}' * 200}'),
          ('huge-spans', 'x${'{}' * 250000}'),
          ('unclosed-fence', '```${' ' * 100000}'),
          ('unclosed-json-fence', '```json${' ' * 100000}'),
          (
            'shared-budget',
            '$decoyFences\n{"items":[{"item_id":"t0","cleaned_title":"Should Not Decode","artists":[{"name":"A","role":"main"}]}]}',
          ),
          // Total envelope is ~33 KiB (< 512 KiB), so _invokeOpenAiCompatible
          // decodes the envelope cleanly and Step 3 cumulative span budget
          // (> 512 KiB across 17 nested spans) rejects the inner payload.
          ('cumulative-span-budget', buildNestedSpanPayload(17)),
          (
            'big-envelope',
            '{"items":[{"item_id":"t0","cleaned_title":"Too Big"}],"pad":"$bigPad"}',
          ),
        ]) {
          final res = await runCase(entry.$1, entry.$2);
          expect(
            res.warnings,
            contains('malformed_llm_json'),
            reason: 'Expected malformed_llm_json for ${entry.$1}',
          );
          expect(res.title, 'Fallback Title');
        }

        // Directly verify _tryDecodeJsonObject Step 1 (direct), Step 2 (fenced
        // single + cumulative), and Step 3 (span single + cumulative) 512 KiB
        // decode-budget bounds without outer HTTP envelope interception.
        expect(
          LlmMetadataParserService.debugTryDecodeJsonObject(
            '{"items":[],"pad":"$bigPad"}',
            requiredKey: 'items',
          ),
          isNull,
        );
        expect(
          LlmMetadataParserService.debugTryDecodeJsonObject(
            '```json\n{"items":[],"pad":"$bigPad"}\n```',
            requiredKey: 'items',
          ),
          isNull,
        );
        final mediumFencePad = 'c' * (280 * 1024);
        expect(
          LlmMetadataParserService.debugTryDecodeJsonObject(
            '```json\n{"decoy":"$mediumFencePad"}\n```\n'
            '```json\n{"items":[],"pad":"$mediumFencePad"}\n```',
            requiredKey: 'items',
          ),
          isNull,
        );
        expect(
          LlmMetadataParserService.debugTryDecodeJsonObject(
            'Result: {"items":[],"pad":"$bigPad"}',
            requiredKey: 'items',
          ),
          isNull,
        );
        expect(
          LlmMetadataParserService.debugTryDecodeJsonObject(
            'Result: {"items":[],"pad":"${'d' * 1024}"}',
            requiredKey: 'items',
          ),
          isNotNull,
        );

        final recovered = await runCase(
          'unclosed-prose-brace',
          'Note { unclosed draft here -> '
              '{"items":[{"item_id":"t0","cleaned_title":"Recovered After Brace",'
              '"artists":[{"name":"Aimer","role":"main"}]}]}',
        );
        expect(recovered.title, 'Recovered After Brace');
        expect(recovered.artists.single.name, 'Aimer');
      },
    );
  });

  group('Security sanitization, SSRF literal coverage, and HttpClientLlmTransport', () {
    test(
      'sanitizes timeout and transport exceptions without leaking URLs or API keys',
      () async {
        final client = MockClient((_) async {
          throw TimeoutException(
            'Timed out calling https://secret-host.internal/v1?key=super-secret-api-key',
          );
        });
        addTearDown(client.close);
        final service = LlmMetadataParserService(httpClient: client);
        addTearDown(service.dispose);
        const config = LlmEndpointConfig(
          provider: LlmProviderType.openAiCompatible,
          baseUrl: 'https://secret-host.internal/v1',
          modelId: 'gpt-4o-mini',
          secretSlot: SecretStoreSlots.parserApiKey,
        );

        await expectLater(
          service.parseMetadataBatch(
            batch: const <MetadataProbeItem>[
              MetadataProbeItem(
                itemId: 'to1',
                sourcePath: '/m/to.flac',
                relativePath: 'to.flac',
                rawArtist: 'Artist',
              ),
            ],
            config: config,
            apiKey: 'super-secret-api-key',
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              allOf(
                contains('TimeoutException'),
                isNot(contains('super-secret-api-key')),
                isNot(contains('secret-host.internal')),
              ),
            ),
          ),
        );

        final connRes = await service.testConnection(
          config,
          apiKey: 'super-secret-api-key',
        );
        expect(connRes.ok, isFalse);
        expect(connRes.message, contains('TimeoutException'));
        expect(connRes.message, isNot(contains('super-secret-api-key')));
        expect(connRes.message, isNot(contains('secret-host.internal')));
      },
    );

    test(
      'runtime endpoint guard rejects plaintext HTTP, bad schemes, and allows loopback/HTTPS',
      () async {
        var httpCalls = 0;
        final client = MockClient((req) async {
          httpCalls++;
          if (req.method == 'GET') {
            return http.Response('{"data": []}', 200);
          }
          return _mockOpenAiHttpResponse(<String, dynamic>{
            'items': <Map<String, dynamic>>[
              <String, dynamic>{
                'item_id': 't0',
                'cleaned_title': 'OK',
                'artists': <Map<String, dynamic>>[
                  <String, dynamic>{'name': 'Artist', 'role': 'main'},
                ],
              },
            ],
          });
        });
        addTearDown(client.close);
        final service = LlmMetadataParserService(httpClient: client);
        addTearDown(service.dispose);
        const batch = <MetadataProbeItem>[
          MetadataProbeItem(
            itemId: 'sec1',
            sourcePath: '/m/sec.flac',
            relativePath: 'sec.flac',
            rawArtist: 'Artist',
          ),
        ];

        const remoteHttpConfig = LlmEndpointConfig(
          provider: LlmProviderType.openAiCompatible,
          baseUrl: 'http://api.insecure-example.com/v1',
          modelId: 'gpt-4o-mini',
          secretSlot: SecretStoreSlots.parserApiKey,
        );
        await expectLater(
          service.parseMetadataBatch(
            batch: batch,
            config: remoteHttpConfig,
            apiKey: 'secret-token-123',
          ),
          throwsA(
            isA<LlmSecurityException>().having(
              (e) => e.message,
              'message',
              allOf(
                contains('plaintext HTTP'),
                isNot(contains('secret-token-123')),
                isNot(contains('insecure-example.com')),
              ),
            ),
          ),
        );
        final connFail = await service.testConnection(
          remoteHttpConfig,
          apiKey: 'secret-token-123',
        );
        expect(connFail.ok, isFalse);
        expect(connFail.message, contains('plaintext HTTP'));

        // Non-loopback LAN HTTP rejected even with empty API key.
        final lanNoKey = await service.testConnection(
          const LlmEndpointConfig(
            provider: LlmProviderType.ollama,
            baseUrl: 'http://192.168.1.50:11434/v1',
            modelId: 'qwen2.5:7b',
            secretSlot: SecretStoreSlots.parserApiKey,
          ),
        );
        expect(lanNoKey.ok, isFalse);
        expect(lanNoKey.message, contains('plaintext HTTP'));

        // Non-HTTP(S) schemes rejected in both testConnection and parseMetadataBatch.
        for (final badSchemeUrl in const <String>[
          'file:///etc/passwd',
          'ftp://example.com/v1',
          'data:text/plain,hello',
        ]) {
          final cfg = LlmEndpointConfig(
            provider: LlmProviderType.ollama,
            baseUrl: badSchemeUrl,
            modelId: 'qwen2.5:7b',
            secretSlot: SecretStoreSlots.parserApiKey,
          );
          expect((await service.testConnection(cfg)).ok, isFalse);
          await expectLater(
            service.parseMetadataBatch(batch: batch, config: cfg),
            throwsA(isA<LlmSecurityException>()),
          );
        }
        expect(httpCalls, 0);

        for (final allowedUrl in const <String>[
          'http://localhost:11434/v1',
          'http://127.0.0.1:11434/v1',
          'http://[::1]:11434/v1',
          'https://api.example.com/v1',
        ]) {
          final res = await service.testConnection(
            LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: allowedUrl,
              modelId: 'gpt-4o-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
            apiKey: 'secret-token-123',
          );
          expect(res.ok, isTrue, reason: 'Expected $allowedUrl to be allowed');
        }
        expect(httpCalls, 4);
      },
    );

    test(
      'isBlockedIpAddress and isLoopbackHost cover IANA IPv4, IPv4-compat, Teredo, site-local, discard, benchmarking, ORCHID, and adjacent public IPs',
      () {
        for (final blockedIp in const <String>[
          '192.0.0.1',
          '192.0.2.1',
          '192.88.99.1',
          '198.51.100.1',
          '203.0.113.1',
          '239.255.255.250',
          '255.255.255.255',
          '198.19.255.254',
          '0xA9FEA9FE',
          '2852039166',
          '0251.0376.0251.0376',
          '169.254.43518',
          '012.0.0.1',
          '10.1',
          '::169.254.169.254',
          '::10.0.0.1',
          '::192.168.1.1',
          '::172.16.0.1',
          '::100.64.0.1',
          '::127.0.0.1',
          '2001:0000:4136:e378:8000:63bf:3fff:fdd2',
          '2001::1',
          'fec0::1',
          'feff::1',
          '100::1',
          '100::ffff',
          '2001:2::1',
          '2001:10::1',
          '2001:20::1',
        ]) {
          expect(
            LlmMetadataParserService.isBlockedIpAddress(blockedIp),
            isTrue,
            reason: 'Expected $blockedIp to be blocked',
          );
        }

        for (final publicIp in const <String>[
          '192.0.1.1',
          '192.0.3.1',
          '198.17.255.254',
          '198.20.0.1',
          '198.51.101.1',
          '203.0.114.1',
          '223.255.255.254',
          '2001:4860:4860::8888',
          '2001:1::1',
          '2001:db9::1',
          '2003::1',
          '100:0:0:1::1',
        ]) {
          expect(
            LlmMetadataParserService.isBlockedIpAddress(publicIp),
            isFalse,
            reason: 'Expected public IP $publicIp to remain allowed',
          );
        }

        expect(LlmMetadataParserService.isLoopbackHost('localhost'), isTrue);
        expect(LlmMetadataParserService.isLoopbackHost('127.0.0.1'), isTrue);
        expect(LlmMetadataParserService.isLoopbackHost('::1'), isTrue);
        expect(LlmMetadataParserService.isLoopbackHost('[::1]'), isTrue);
        expect(LlmMetadataParserService.isLoopbackHost('127.0.0.2'), isFalse);
        expect(
          LlmMetadataParserService.isLoopbackHost('api.openai.com'),
          isFalse,
        );
      },
    );

    test(
      'HttpClientLlmTransport aborts request, cancels stream on cancel/timeout for get and postJson, enforces maxResponseBytes, and ignores late stream errors',
      () async {
        // 1. Streaming cancel on GET: verifies followRedirects == false, abortTrigger completes, and stream cancels.
        var getStreamCancelled = false;
        final getAbortTriggered = Completer<void>();
        final getStreamStarted = Completer<void>();
        final getController = StreamController<List<int>>(
          onCancel: () => getStreamCancelled = true,
        );
        addTearDown(
          () => getController.hasListener ? getController.close() : null,
        );

        final getClient = MockClient.streaming((request, bodyStream) async {
          expect(request.followRedirects, isFalse);
          if (request is http.Abortable) {
            unawaited(
              request.abortTrigger?.then((_) {
                if (!getAbortTriggered.isCompleted) {
                  getAbortTriggered.complete();
                }
              }),
            );
          }
          if (!getStreamStarted.isCompleted) getStreamStarted.complete();
          return http.StreamedResponse(getController.stream, 200);
        });
        addTearDown(getClient.close);
        final getTransport = HttpClientLlmTransport(client: getClient);
        addTearDown(getTransport.close);

        final token = CancellationToken();
        final cancelFuture = getTransport.get(
          Uri.parse('http://127.0.0.1:11434/v1/models'),
          headers: const <String, String>{},
          cancellationToken: token,
        );
        await getStreamStarted.future;
        getController.add(utf8.encode('{"partial":'));
        await Future<void>.delayed(Duration.zero);
        token.cancel();

        await expectLater(
          cancelFuture,
          throwsA(isA<LlmRequestCancelledException>()),
        );
        expect(getStreamCancelled, isTrue);
        await expectLater(
          getAbortTriggered.future.timeout(const Duration(seconds: 2)),
          completes,
        );

        // 2. Streaming timeout on postJson cancels response stream and completes abortTrigger.
        var postStreamCancelled = false;
        final postAbortTriggered = Completer<void>();
        final postController = StreamController<List<int>>(
          onCancel: () => postStreamCancelled = true,
        );
        addTearDown(
          () => postController.hasListener ? postController.close() : null,
        );
        final postClient = MockClient.streaming((request, bodyStream) async {
          expect(request.followRedirects, isFalse);
          if (request is http.Abortable) {
            unawaited(
              request.abortTrigger?.then((_) {
                if (!postAbortTriggered.isCompleted) {
                  postAbortTriggered.complete();
                }
              }),
            );
          }
          return http.StreamedResponse(postController.stream, 200);
        });
        addTearDown(postClient.close);
        final postTransport = HttpClientLlmTransport(client: postClient);
        addTearDown(postTransport.close);

        await expectLater(
          postTransport.postJson(
            Uri.parse('http://127.0.0.1:11434/v1/chat/completions'),
            headers: const <String, String>{},
            body: const <String, dynamic>{'model': 'qwen'},
            timeout: const Duration(milliseconds: 40),
          ),
          throwsA(isA<TimeoutException>()),
        );
        expect(postStreamCancelled, isTrue);
        await expectLater(
          postAbortTriggered.future.timeout(const Duration(seconds: 2)),
          completes,
        );

        // 3. Non-positive timeout fails fast before calling client.send, and maxResponseBytes caps postJson.
        var sendCalls = 0;
        final capClient = MockClient.streaming((request, bodyStream) async {
          sendCalls++;
          return http.StreamedResponse(
            Stream<List<int>>.fromIterable(<List<int>>[
              List<int>.filled(40, 65),
              List<int>.filled(40, 66),
            ]),
            200,
          );
        });
        addTearDown(capClient.close);
        final capTransport = HttpClientLlmTransport(
          client: capClient,
          maxResponseBytes: 64,
        );
        addTearDown(capTransport.close);

        await expectLater(
          capTransport.get(
            Uri.parse('http://127.0.0.1:11434/v1/models'),
            headers: const <String, String>{},
            timeout: Duration.zero,
          ),
          throwsA(isA<TimeoutException>()),
        );
        await expectLater(
          capTransport.postJson(
            Uri.parse('http://127.0.0.1:11434/v1/chat/completions'),
            headers: const <String, String>{},
            body: const <String, dynamic>{},
            timeout: const Duration(milliseconds: -1),
          ),
          throwsA(isA<TimeoutException>()),
        );
        expect(sendCalls, 0);

        await expectLater(
          capTransport.postJson(
            Uri.parse('http://127.0.0.1:11434/v1/chat/completions'),
            headers: const <String, String>{},
            body: const <String, dynamic>{},
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('exceeded maximum allowed size'),
            ),
          ),
        );
        expect(sendCalls, 1);

        // 4. Late-resolving stream error after cancel produces zero uncaught zone errors.
        final uncaughtErrors = <Object>[];
        await runZonedGuarded(
          () async {
            final sendCompleter = Completer<http.StreamedResponse>();
            final lateClient = MockClient.streaming(
              (request, bodyStream) => sendCompleter.future,
            );
            addTearDown(lateClient.close);
            final lateTransport = HttpClientLlmTransport(client: lateClient);
            addTearDown(lateTransport.close);

            final lateToken = CancellationToken();
            final future = lateTransport.get(
              Uri.parse('http://127.0.0.1:11434/v1/models'),
              headers: const <String, String>{},
              cancellationToken: lateToken,
            );
            lateToken.cancel();
            await expectLater(
              future,
              throwsA(isA<LlmRequestCancelledException>()),
            );

            final errorStream = Stream<List<int>>.error(
              StateError('late socket error after abort'),
            );
            sendCompleter.complete(http.StreamedResponse(errorStream, 200));
            await Future<void>.delayed(const Duration(milliseconds: 20));
          },
          (error, stack) {
            uncaughtErrors.add(error);
          },
        );
        expect(uncaughtErrors, isEmpty);
      },
    );
  });
}
