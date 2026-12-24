// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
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
  });
}
