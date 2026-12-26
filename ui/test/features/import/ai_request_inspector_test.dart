// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart' show MaterialApp, ThemeMode;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/features/import/ai_request_inspector_dialog.dart';
import 'package:ui/features/import/metadata_parser_view.dart';
import 'package:ui/features/metadata_engine/adaptive_triage_router.dart';
import 'package:ui/features/metadata_engine/ai_assistant_settings.dart';
import 'package:ui/features/metadata_engine/deterministic_metadata_gate.dart';
import 'package:ui/features/metadata_engine/llm_metadata_parser_service.dart';
import 'package:ui/features/metadata_engine/secret_store.dart';
import 'package:ui/features/settings/widgets/settings_debug_section.dart';

/// Lightweight in-memory stub for [LlmHttpTransport] (no MockLyraBridge).
class _StubLlmTransport implements LlmHttpTransport {
  int postCount = 0;
  Uri? lastUri;
  Map<String, String>? lastHeaders;
  Map<String, dynamic>? lastBody;
  LlmHttpResponse Function(Uri uri, Map<String, dynamic> body) onPost;

  _StubLlmTransport({required this.onPost});

  @override
  Future<LlmHttpResponse> postJson(
    Uri uri, {
    required Map<String, String> headers,
    required Map<String, dynamic> body,
    Duration? timeout,
    CancellationToken? cancellationToken,
  }) async {
    postCount++;
    lastUri = uri;
    lastHeaders = Map<String, String>.from(headers);
    lastBody = Map<String, dynamic>.from(body);
    return onPost(uri, body);
  }

  @override
  Future<LlmHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    Duration? timeout,
    CancellationToken? cancellationToken,
  }) async {
    return const LlmHttpResponse(statusCode: 200, body: '{}');
  }

  @override
  void close() {}
}

/// Lightweight in-memory stub for [SecretStore].
class _StubSecretStore implements SecretStore {
  final Map<String, String> _values = <String, String>{};

  @override
  Future<String?> readApiKey(
    String slot, {
    bool includeEnvFallback = true,
  }) async => _values[slot];

  @override
  Future<void> writeApiKey(String slot, String? key) async {
    if (key == null || key.isEmpty) {
      _values.remove(slot);
    } else {
      _values[slot] = key;
    }
  }

  @override
  Future<void> deleteApiKey(String slot) async {
    _values.remove(slot);
  }
}

Widget _wrapTestApp({
  required Widget child,
  double width = 1280.0,
  double height = 960.0,
  double textScale = 1.0,
  bool isDark = false,
}) {
  final tokens = isDark ? LyraThemeTokens.dark() : LyraThemeTokens.light();
  final shadTheme = ShadThemeData(
    brightness: isDark ? Brightness.dark : Brightness.light,
    colorScheme: isDark
        ? const ShadZincColorScheme.dark()
        : const ShadZincColorScheme.light(),
  );
  return ShadTheme(
    data: shadTheme,
    child: LyraDesignSystemScope(
      factory: const ShadcnFactory(),
      tokens: tokens,
      themeModeNotifier: ValueNotifier<ThemeMode>(
        isDark ? ThemeMode.dark : ThemeMode.light,
      ),
      child: MaterialApp(
        builder: (context, appChild) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            size: Size(width, height),
            textScaler: TextScaler.linear(textScale),
          ),
          child: appChild!,
        ),
        home: Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(width: width, height: height, child: child),
        ),
      ),
    ),
  );
}

void _setViewport(
  WidgetTester tester, {
  double width = 1280.0,
  double height = 960.0,
}) {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  group('AiAssistantSettings — inspectRequestsBeforeSend persistence', () {
    test('defaults to false and round-trips through JSON safely', () {
      const defaults = AiAssistantSettings();
      expect(defaults.inspectRequestsBeforeSend, isFalse);

      final enabled = defaults.copyWith(inspectRequestsBeforeSend: true);
      expect(enabled.inspectRequestsBeforeSend, isTrue);
      expect(enabled, isNot(equals(defaults)));

      final decoded = AiAssistantSettings.fromJson(enabled.toJson());
      expect(decoded.inspectRequestsBeforeSend, isTrue);
      expect(decoded, equals(enabled));

      // Non-boolean corrupt value falls back safely to false.
      final corrupt = AiAssistantSettings.fromJson(<String, dynamic>{
        'inspectRequestsBeforeSend': 'yes',
      });
      expect(corrupt.inspectRequestsBeforeSend, isFalse);
    });
  });

  group('LlmMetadataParserService — pre-send inspection hook & redaction', () {
    test('redacts sensitive auth headers while preserving safe headers', () {
      final redacted =
          LlmOutboundRequestSnapshot.redactHeaders(const <String, String>{
            'Content-Type': 'application/json',
            'Authorization': 'Bearer sk-super-secret-1234',
            'x-goog-api-key': 'AIzaSySecretKey',
            'x-api-key': 'raw-key',
          });
      expect(redacted['Content-Type'], equals('application/json'));
      expect(redacted['Authorization'], equals('Bearer ••••••••'));
      expect(redacted['x-goog-api-key'], equals('••••••••'));
      expect(redacted['x-api-key'], equals('••••••••'));
      expect(redacted.values.join(' '), isNot(contains('sk-super-secret')));
      expect(redacted.values.join(' '), isNot(contains('AIzaSySecretKey')));
    });

    test(
      'parseMetadataBatch aborts with 0 HTTP calls when beforeSend returns false',
      () async {
        final transport = _StubLlmTransport(
          onPost: (_, _) => const LlmHttpResponse(statusCode: 200, body: '{}'),
        );
        final service = LlmMetadataParserService(transport: transport);
        addTearDown(service.dispose);

        LlmOutboundRequestSnapshot? captured;
        await expectLater(
          service.parseMetadataBatch(
            batch: const <MetadataProbeItem>[
              MetadataProbeItem(
                itemId: 'item-1',
                sourcePath: '/music/A/01.flac',
                relativePath: 'A/01.flac',
                rawTitle: 'Song (Official Video)',
                rawArtist: 'Artist A & Artist B',
              ),
            ],
            config: const LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-5.4-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
            apiKey: 'sk-live-secret-token',
            beforeSend: (snapshot) async {
              captured = snapshot;
              return false;
            },
          ),
          throwsA(isA<LlmRequestCancelledException>()),
        );

        expect(transport.postCount, equals(0));
        expect(captured, isNotNull);
        expect(captured!.stageLabel, equals('Tier 2 Parser'));
        expect(captured!.trackCount, equals(1));
        expect(
          captured!.redactedHeaders['Authorization'],
          equals('Bearer ••••••••'),
        );
        expect(captured!.userPrompt, contains('Song (Official Video)'));
        expect(captured!.userPrompt, contains('Artist A & Artist B'));
      },
    );

    test(
      'runTriageBatch invokes beforeSend for Gemini and redacts x-goog-api-key',
      () async {
        final transport = _StubLlmTransport(
          onPost: (_, _) => LlmHttpResponse(
            statusCode: 200,
            body: json.encode(<String, dynamic>{
              'candidates': <Map<String, dynamic>>[
                <String, dynamic>{
                  'content': <String, dynamic>{
                    'parts': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'text': json.encode(<String, dynamic>{
                          'needs_parse': <String>['t0'],
                        }),
                      },
                    ],
                  },
                },
              ],
            }),
          ),
        );
        final service = LlmMetadataParserService(transport: transport);
        addTearDown(service.dispose);

        LlmOutboundRequestSnapshot? captured;
        final dirtyIds = await service.runTriageBatch(
          batch: const <MetadataProbeItem>[
            MetadataProbeItem(
              itemId: 'track-99',
              sourcePath: '/music/Mix/01.flac',
              relativePath: 'Mix/01.flac',
              rawTitle: 'Track feat. Guest',
              rawArtist: 'Main Artist',
            ),
          ],
          config: const LlmEndpointConfig(
            provider: LlmProviderType.gemini,
            baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
            modelId: 'gemini-3-flash',
            secretSlot: SecretStoreSlots.triageApiKey,
          ),
          apiKey: 'AIzaTestSecret999',
          beforeSend: (snapshot) async {
            captured = snapshot;
            return true;
          },
        );

        expect(transport.postCount, equals(1));
        expect(dirtyIds, equals(<String>{'track-99'}));
        expect(captured, isNotNull);
        expect(captured!.stageLabel, equals('Tier 1 Triage'));
        expect(captured!.redactedHeaders['x-goog-api-key'], equals('••••••••'));
        expect(captured!.userPrompt, contains('Track feat. Guest'));
      },
    );

    test(
      'parseMetadataBatch immediately aborts with LlmRequestCancelledException when token cancels while beforeSend is pending',
      () async {
        final transport = _StubLlmTransport(
          onPost: (_, _) => const LlmHttpResponse(statusCode: 200, body: '{}'),
        );
        final service = LlmMetadataParserService(transport: transport);
        addTearDown(service.dispose);

        final token = CancellationToken();
        final pendingDecision = Completer<bool>();
        final future = service.parseMetadataBatch(
          batch: const <MetadataProbeItem>[
            MetadataProbeItem(
              itemId: 'item-cancel',
              sourcePath: '/music/A/01.flac',
              relativePath: 'A/01.flac',
              rawTitle: 'Song (Official MV)',
              rawArtist: 'Artist A & Artist B',
            ),
          ],
          config: const LlmEndpointConfig(
            provider: LlmProviderType.ollama,
            baseUrl: 'http://127.0.0.1:11434/v1',
            modelId: 'qwen3.5:9b',
            secretSlot: SecretStoreSlots.parserApiKey,
          ),
          cancellationToken: token,
          beforeSend: (_) => pendingDecision.future,
        );

        await Future<void>.delayed(Duration.zero);
        token.cancel();

        await expectLater(future, throwsA(isA<LlmRequestCancelledException>()));
        expect(transport.postCount, equals(0));
      },
    );
  });

  group('SettingsDebugSection — AI Request Inspector toggle', () {
    testWidgets('renders and toggles inspectAiRequestsBeforeSend cleanly', (
      tester,
    ) async {
      _setViewport(tester);
      var inspectEnabled = false;
      await tester.pumpWidget(
        _wrapTestApp(
          child: StatefulBuilder(
            builder: (context, setState) => SingleChildScrollView(
              child: SettingsDebugSection(
                tokens: LyraThemeTokens.light(),
                showDestructiveBanner: false,
                showWarningBanner: false,
                showInfoBanner: false,
                onToggleDestructiveBanner: () {},
                onDismissDestructiveBanner: () {},
                onToggleWarningBanner: () {},
                onDismissWarningBanner: () {},
                onToggleInfoBanner: () {},
                onDismissInfoBanner: () {},
                inspectAiRequestsBeforeSend: inspectEnabled,
                onToggleInspectAiRequestsBeforeSend: (v) {
                  setState(() => inspectEnabled = v);
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final toggle = find.byKey(const Key('debug_toggle_ai_request_inspector'));
      expect(toggle, findsOneWidget);
      expect(inspectEnabled, isFalse);

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(inspectEnabled, isTrue);
    });
  });

  group('MetadataParserView — Pre-send AI Request Inspector Dialog', () {
    testWidgets(
      'opens inspector dialog before sending when enabled, supports Cancel (0 calls) and Send Request',
      (tester) async {
        _setViewport(tester, width: 1280.0, height: 1000.0);
        final transport = _StubLlmTransport(
          onPost: (_, _) => LlmHttpResponse(
            statusCode: 200,
            body: json.encode(<String, dynamic>{
              'choices': <Map<String, dynamic>>[
                <String, dynamic>{
                  'message': <String, dynamic>{
                    'content': json.encode(<String, dynamic>{
                      'items': <Map<String, dynamic>>[
                        <String, dynamic>{
                          'item_id': 't0',
                          'cleaned_title': 'Clean Title',
                          'album': 'Album X',
                          'artists': <Map<String, String>>[
                            <String, String>{
                              'name': 'Artist A',
                              'role': 'main',
                            },
                            <String, String>{
                              'name': 'Artist B',
                              'role': 'featured',
                            },
                          ],
                          'confidence': 0.96,
                        },
                      ],
                    }),
                  },
                },
              ],
            }),
          ),
        );
        final parserService = LlmMetadataParserService(transport: transport);
        addTearDown(parserService.dispose);

        final aiController = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            inspectRequestsBeforeSend: true,
          ),
          secretStore: _StubSecretStore(),
          parserService: parserService,
          persistToSharedPreferences: false,
        );
        addTearDown(aiController.dispose);

        const dirtyItem = MetadataProbeItem(
          itemId: 'dirty-1',
          sourcePath: '/music/Mix/01.flac',
          relativePath: 'Mix/01.flac',
          rawTitle: 'Messy Title (Official Music Video)',
          rawArtist: 'Artist A & Artist B',
          rawAlbum: 'Album X',
        );

        await tester.pumpWidget(
          _wrapTestApp(
            height: 1000.0,
            child: MetadataParserView(
              items: const <MetadataProbeItem>[dirtyItem],
              aiSettingsController: aiController,
              parserService: parserService,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Trigger Parse with AI -> inspector dialog opens BEFORE any HTTP POST.
        // While the modal is open, the background Parse button displays an
        // indeterminate LyraSpinner, so pump with a finite duration instead of
        // pumpAndSettle().
        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(
          find.byKey(const Key('ai_request_inspector_dialog')).first,
          findsOneWidget,
        );
        expect(transport.postCount, equals(0));
        expect(
          find.textContaining('Messy Title (Official Music Video)'),
          findsAtLeastNWidgets(1),
        );

        // Switch tabs to verify System Prompt & Full HTTP Request views render cleanly
        // and expose selected-state semantics.
        final semanticsHandle = tester.ensureSemantics();
        try {
          expect(
            tester
                .getSemantics(
                  find.byKey(const Key('ai_inspector_tab_user_payload')),
                )
                .flagsCollection
                .isSelected,
            equals(Tristate.isTrue),
          );
          expect(
            tester
                .getSemantics(
                  find.byKey(const Key('ai_inspector_tab_system_prompt')),
                )
                .flagsCollection
                .isSelected,
            equals(Tristate.isFalse),
          );

          await tester.tap(
            find.byKey(const Key('ai_inspector_tab_system_prompt')).first,
          );
          await tester.pump();
          expect(
            find.textContaining('audiophile music metadata parser'),
            findsOneWidget,
          );
          expect(
            tester
                .getSemantics(
                  find.byKey(const Key('ai_inspector_tab_system_prompt')),
                )
                .flagsCollection
                .isSelected,
            equals(Tristate.isTrue),
          );
        } finally {
          semanticsHandle.dispose();
        }

        await tester.tap(
          find.byKey(const Key('ai_inspector_tab_full_request')).first,
        );
        await tester.pump();
        expect(
          find.textContaining('chat/completions'),
          findsAtLeastNWidgets(1),
        );

        // 2. Click Cancel -> 0 HTTP requests sent and dialog closes cleanly.
        await tester.tap(
          find.byKey(const Key('ai_request_inspector_cancel_btn')).first,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('ai_request_inspector_dialog')),
          findsNothing,
        );
        expect(transport.postCount, equals(0));

        // 3. Trigger again and click Send Request -> HTTP POST fires and proposal applies.
        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          find.byKey(const Key('ai_request_inspector_dialog')).first,
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('ai_request_inspector_send_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('ai_request_inspector_dialog')),
          findsNothing,
        );
        expect(transport.postCount, equals(1));
        expect(find.text('Clean Title'), findsAtLeastNWidgets(1));
      },
    );

    testWidgets(
      'Send & Skip Rest skips subsequent chunk prompts in the same run, and a new run prompts again',
      (tester) async {
        _setViewport(tester, width: 1280.0, height: 1000.0);
        final transport = _StubLlmTransport(
          onPost: (_, body) {
            final messages = body['messages'] as List<dynamic>;
            final userJson =
                json.decode(
                      (messages[1] as Map<String, dynamic>)['content']
                          as String,
                    )
                    as Map<String, dynamic>;
            final tracks = userJson['tracks'] as List<dynamic>;
            final items = <Map<String, dynamic>>[
              for (final t in tracks)
                <String, dynamic>{
                  'item_id': (t as Map<String, dynamic>)['item_id'],
                  'cleaned_title': 'Parsed ${t['item_id']}',
                  'artists': <Map<String, String>>[
                    <String, String>{'name': 'Artist A', 'role': 'main'},
                  ],
                  'confidence': 0.95,
                },
            ];
            return LlmHttpResponse(
              statusCode: 200,
              body: json.encode(<String, dynamic>{
                'choices': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'message': <String, dynamic>{
                      'content': json.encode(<String, dynamic>{'items': items}),
                    },
                  },
                ],
              }),
            );
          },
        );
        final parserService = LlmMetadataParserService(transport: transport);
        addTearDown(parserService.dispose);

        final aiController = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            inspectRequestsBeforeSend: true,
          ),
          secretStore: _StubSecretStore(),
          parserService: parserService,
          persistToSharedPreferences: false,
        );
        addTearDown(aiController.dispose);

        // 16 dirty items -> 2 parser chunks (default parserChunkSize = 15).
        final dirtyItems = List<MetadataProbeItem>.generate(
          16,
          (i) => MetadataProbeItem(
            itemId: 'chunk-item-$i',
            sourcePath: '/music/Mix/$i.flac',
            relativePath: 'Mix/$i.flac',
            rawTitle: 'Messy Track $i (Official Video)',
            rawArtist: 'Artist A & Artist B',
          ),
        );

        await tester.pumpWidget(
          _wrapTestApp(
            height: 1000.0,
            child: MetadataParserView(
              items: dirtyItems,
              aiSettingsController: aiController,
              parserService: parserService,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(
          find.byKey(const Key('ai_request_inspector_dialog')).first,
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('ai_request_inspector_send_all_btn')).first,
          findsOneWidget,
        );

        // Clicking Send & Skip Rest sends chunk 1 AND chunk 2 without re-prompting.
        await tester.tap(
          find.byKey(const Key('ai_request_inspector_send_all_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('ai_request_inspector_dialog')),
          findsNothing,
        );
        expect(transport.postCount, equals(2));

        // Starting a new run with uncached items prompts again (skip state does not leak).
        final newItems = <MetadataProbeItem>[
          const MetadataProbeItem(
            itemId: 'fresh-item-1',
            sourcePath: '/music/Mix/fresh.flac',
            relativePath: 'Mix/fresh.flac',
            rawTitle: 'Fresh Messy Track (Official MV)',
            rawArtist: 'Artist C & Artist D',
          ),
        ];
        await tester.pumpWidget(
          _wrapTestApp(
            height: 1000.0,
            child: MetadataParserView(
              items: newItems,
              aiSettingsController: aiController,
              parserService: parserService,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          find.byKey(const Key('ai_request_inspector_dialog')).first,
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('ai_request_inspector_cancel_btn')).first,
        );
        await tester.pumpAndSettle();
        expect(transport.postCount, equals(2));
      },
    );

    testWidgets(
      'single-row Re-run opens inspector without Send & Skip Rest, supports Cancel and Send',
      (tester) async {
        _setViewport(tester, width: 1280.0, height: 1000.0);
        final transport = _StubLlmTransport(
          onPost: (_, _) => LlmHttpResponse(
            statusCode: 200,
            body: json.encode(<String, dynamic>{
              'choices': <Map<String, dynamic>>[
                <String, dynamic>{
                  'message': <String, dynamic>{
                    'content': json.encode(<String, dynamic>{
                      'items': <Map<String, dynamic>>[
                        <String, dynamic>{
                          'item_id': 't0',
                          'cleaned_title': 'Single Row Parsed',
                          'artists': <Map<String, String>>[
                            <String, String>{'name': 'Solo', 'role': 'main'},
                          ],
                          'confidence': 0.99,
                        },
                      ],
                    }),
                  },
                },
              ],
            }),
          ),
        );
        final parserService = LlmMetadataParserService(transport: transport);
        addTearDown(parserService.dispose);

        final aiController = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            inspectRequestsBeforeSend: true,
          ),
          secretStore: _StubSecretStore(),
          parserService: parserService,
          persistToSharedPreferences: false,
        );
        addTearDown(aiController.dispose);

        const item = MetadataProbeItem(
          itemId: 'single-1',
          sourcePath: '/music/Mix/single.flac',
          relativePath: 'Mix/single.flac',
          rawTitle: 'Single Track (Official Video)',
          rawArtist: 'Solo & Guest',
        );

        await tester.pumpWidget(
          _wrapTestApp(
            height: 1000.0,
            child: MetadataParserView(
              items: const <MetadataProbeItem>[item],
              aiSettingsController: aiController,
              parserService: parserService,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final rerunBtn = find.text('Re-run').first;
        await tester.tap(rerunBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(
          find.byKey(const Key('ai_request_inspector_dialog')).first,
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('ai_request_inspector_send_all_btn')),
          findsNothing,
        );
        expect(transport.postCount, equals(0));

        // Cancel -> 0 HTTP calls.
        await tester.tap(
          find.byKey(const Key('ai_request_inspector_cancel_btn')).first,
        );
        await tester.pumpAndSettle();
        expect(transport.postCount, equals(0));

        // Re-run again and Send -> 1 HTTP call.
        await tester.tap(rerunBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(
          find.byKey(const Key('ai_request_inspector_send_btn')).first,
        );
        await tester.pumpAndSettle();
        expect(transport.postCount, equals(1));
        expect(find.text('Single Row Parsed'), findsAtLeastNWidgets(1));
      },
    );

    testWidgets(
      'unmounting MetadataParserView while inspector dialog is open auto-dismisses the dialog cleanly',
      (tester) async {
        _setViewport(tester, width: 1280.0, height: 1000.0);
        final transport = _StubLlmTransport(
          onPost: (_, _) => const LlmHttpResponse(statusCode: 200, body: '{}'),
        );
        final parserService = LlmMetadataParserService(transport: transport);
        addTearDown(parserService.dispose);

        final aiController = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            inspectRequestsBeforeSend: true,
          ),
          secretStore: _StubSecretStore(),
          parserService: parserService,
          persistToSharedPreferences: false,
        );
        addTearDown(aiController.dispose);

        const item = MetadataProbeItem(
          itemId: 'unmount-1',
          sourcePath: '/music/Mix/unmount.flac',
          relativePath: 'Mix/unmount.flac',
          rawTitle: 'Unmount Track (Official MV)',
          rawArtist: 'Artist A & Artist B',
        );

        final showParser = ValueNotifier<bool>(true);
        addTearDown(showParser.dispose);

        await tester.pumpWidget(
          _wrapTestApp(
            height: 1000.0,
            child: ValueListenableBuilder<bool>(
              valueListenable: showParser,
              builder: (context, visible, _) => visible
                  ? MetadataParserView(
                      items: const <MetadataProbeItem>[item],
                      aiSettingsController: aiController,
                      parserService: parserService,
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          find.byKey(const Key('ai_request_inspector_dialog')).first,
          findsOneWidget,
        );

        // Unmount MetadataParserView -> token cancels -> dialog auto-dismisses.
        showParser.value = false;
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('ai_request_inspector_dialog')),
          findsNothing,
        );
        expect(transport.postCount, equals(0));
      },
    );

    testWidgets(
      'AiRequestInspectorDialog renders without overflow on 360px viewport at 1.5x text scale in Light and Dark themes',
      (tester) async {
        _setViewport(tester, width: 360.0, height: 640.0);
        final snapshot = LlmOutboundRequestSnapshot(
          stageLabel: 'Tier 2 Parser',
          provider: LlmProviderType.openAiCompatible,
          modelId: 'gpt-5.4-mini',
          uri: Uri.parse('https://api.openai.com/v1/chat/completions'),
          redactedHeaders: const <String, String>{
            'Content-Type': 'application/json',
            'Authorization': 'Bearer ••••••••',
          },
          systemPrompt: 'System prompt text.',
          userPrompt: '{"tracks":[{"id":"t0","title":"Sample"}]}',
          requestBody: const <String, dynamic>{'model': 'gpt-5.4-mini'},
          trackCount: 1,
        );

        for (final isDark in const <bool>[false, true]) {
          await tester.pumpWidget(
            _wrapTestApp(
              width: 360.0,
              height: 640.0,
              textScale: 1.5,
              isDark: isDark,
              child: AiRequestInspectorDialog(
                snapshot: snapshot,
                allowSkipRemaining: true,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('ai_request_inspector_dialog')).first,
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        }
      },
    );
  });
}
