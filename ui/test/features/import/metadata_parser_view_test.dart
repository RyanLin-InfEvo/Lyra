// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/widgets/lyra_tooltip.dart';
import 'package:ui/features/import/metadata_parser_view.dart';
import 'package:ui/features/metadata_engine/adaptive_triage_router.dart';
import 'package:ui/features/metadata_engine/ai_assistant_settings.dart';
import 'package:ui/features/metadata_engine/deterministic_metadata_gate.dart';
import 'package:ui/features/metadata_engine/llm_metadata_parser_service.dart';
import 'package:ui/features/metadata_engine/model_cost_registry.dart';
import 'package:ui/features/metadata_engine/secret_store.dart';

class _TestAppHost extends StatefulWidget {
  final Widget child;
  final double width;
  final double height;
  final double textScale;
  final ThemeMode themeMode;
  final bool disableAnimations;

  const _TestAppHost({
    required this.child,
    required this.width,
    required this.height,
    required this.textScale,
    required this.themeMode,
    required this.disableAnimations,
  });

  @override
  State<_TestAppHost> createState() => _TestAppHostState();
}

class _TestAppHostState extends State<_TestAppHost> {
  late final ValueNotifier<ThemeMode> _themeModeNotifier;

  @override
  void initState() {
    super.initState();
    _themeModeNotifier = ValueNotifier<ThemeMode>(widget.themeMode);
  }

  @override
  void didUpdateWidget(covariant _TestAppHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.themeMode != widget.themeMode) {
      _themeModeNotifier.value = widget.themeMode;
    }
  }

  @override
  void dispose() {
    _themeModeNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.themeMode == ThemeMode.light
        ? LyraThemeTokens.light()
        : LyraThemeTokens.dark();
    final shadTheme = ShadThemeData(
      brightness: widget.themeMode == ThemeMode.light
          ? Brightness.light
          : Brightness.dark,
      colorScheme: widget.themeMode == ThemeMode.light
          ? const ShadZincColorScheme.light()
          : const ShadZincColorScheme.dark(),
    );

    return ShadApp(
      debugShowCheckedModeBanner: false,
      home: MediaQuery(
        data: MediaQueryData(
          size: Size(widget.width, widget.height),
          textScaler: TextScaler.linear(widget.textScale),
          disableAnimations: widget.disableAnimations,
        ),
        child: ShadTheme(
          data: shadTheme,
          child: LyraDesignSystemScope(
            factory: const ShadcnFactory(),
            tokens: tokens,
            themeModeNotifier: _themeModeNotifier,
            child: Scaffold(
              body: SizedBox(
                width: widget.width,
                height: widget.height,
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Widget _wrapTestApp({
  required Widget child,
  double width = 800.0,
  double height = 600.0,
  double textScale = 1.0,
  ThemeMode themeMode = ThemeMode.dark,
  bool disableAnimations = false,
}) {
  return _TestAppHost(
    width: width,
    height: height,
    textScale: textScale,
    themeMode: themeMode,
    disableAnimations: disableAnimations,
    child: child,
  );
}

MetadataProbeItem _makeItem(
  String id, {
  String? rawTitle,
  String? rawArtist,
  String? rawAlbum,
  String? relativePath,
  int? trackNumber,
}) {
  return MetadataProbeItem(
    itemId: id,
    sourcePath: '/music/${relativePath ?? '$id.flac'}',
    relativePath: relativePath ?? 'Album/$id.flac',
    rawTitle: rawTitle ?? 'Raw Title $id',
    rawArtist: rawArtist ?? 'Artist A feat. Artist B',
    rawAlbum: rawAlbum ?? 'Raw Album',
    trackNumber: trackNumber,
  );
}

class _DelayedSecretStore implements SecretStore {
  final Map<String, String> values;
  final Future<String?> Function(String slot)? onRead;
  final List<String> readSlots = <String>[];

  _DelayedSecretStore({Map<String, String>? values, this.onRead})
    : values = Map<String, String>.from(values ?? const <String, String>{});

  @override
  Future<String?> readApiKey(
    String slot, {
    bool includeEnvFallback = true,
  }) async {
    readSlots.add(slot);
    if (onRead != null) return onRead!(slot);
    return values[slot];
  }

  @override
  Future<void> writeApiKey(String slot, String? key) async {
    if (key == null) {
      values.remove(slot);
    } else {
      values[slot] = key;
    }
  }

  @override
  Future<void> deleteApiKey(String slot) async {
    values.remove(slot);
  }
}

class _StubLlmMetadataParserService extends LlmMetadataParserService {
  final Future<Set<String>> Function(
    List<MetadataProbeItem> batch,
    LlmEndpointConfig config,
    String? apiKey,
    CancellationToken? ct,
  )?
  onTriage;
  final Future<List<ParsedMetadataProposal>> Function(
    List<MetadataProbeItem> batch,
    LlmEndpointConfig config,
    String? apiKey,
    CancellationToken? ct,
  )?
  onParse;

  int triageCallCount = 0;
  int parseCallCount = 0;
  final List<LlmEndpointConfig> seenTriageConfigs = <LlmEndpointConfig>[];
  final List<LlmEndpointConfig> seenParserConfigs = <LlmEndpointConfig>[];
  final List<String?> seenTriageCommonRoots = <String?>[];
  final List<String?> seenParserCommonRoots = <String?>[];
  final List<KnownLibraryContext> seenParserLibraryContexts =
      <KnownLibraryContext>[];

  _StubLlmMetadataParserService({this.onTriage, this.onParse});

  @override
  Future<Set<String>> runTriageBatch({
    required List<MetadataProbeItem> batch,
    required LlmEndpointConfig config,
    String? apiKey,
    PathContextMode pathContextMode = PathContextMode.relative,
    String? commonRoot,
    CancellationToken? cancellationToken,
  }) async {
    triageCallCount++;
    seenTriageConfigs.add(config);
    seenTriageCommonRoots.add(commonRoot);
    if (onTriage != null) {
      return onTriage!(batch, config, apiKey, cancellationToken);
    }
    return const <String>{};
  }

  @override
  Future<List<ParsedMetadataProposal>> parseMetadataBatch({
    required List<MetadataProbeItem> batch,
    required LlmEndpointConfig config,
    KnownLibraryContext libraryContext = KnownLibraryContext.empty,
    String? apiKey,
    PathContextMode pathContextMode = PathContextMode.relative,
    String? commonRoot,
    CancellationToken? cancellationToken,
  }) async {
    parseCallCount++;
    seenParserConfigs.add(config);
    seenParserCommonRoots.add(commonRoot);
    seenParserLibraryContexts.add(libraryContext);
    if (onParse != null) {
      return onParse!(batch, config, apiKey, cancellationToken);
    }
    return const <ParsedMetadataProposal>[];
  }
}

class _SpyAdaptiveTriageRouter extends AdaptiveTriageRouter {
  TriageRoutingReport<Object>? lastReport;

  @override
  Future<TriageRoutingReport<T>> routeAndParse<T>({
    required List<MetadataProbeItem> candidateItems,
    required AdaptiveTriageConfig config,
    TriageBatchExecutor? triageExecutor,
    required ParserBatchExecutor<T> parserExecutor,
    String? commonRoot,
    CancellationToken? cancellationToken,
    void Function(TriageProgressEvent event)? onProgress,
  }) async {
    final report = await super.routeAndParse<T>(
      candidateItems: candidateItems,
      config: config,
      triageExecutor: triageExecutor,
      parserExecutor: parserExecutor,
      commonRoot: commonRoot,
      cancellationToken: cancellationToken,
      onProgress: onProgress,
    );
    lastReport = report as TriageRoutingReport<Object>;
    return report;
  }
}

class _FixedReportRouter extends AdaptiveTriageRouter {
  final Future<TriageRoutingReport<ParsedMetadataProposal>> reportFuture;

  _FixedReportRouter(this.reportFuture);

  @override
  Future<TriageRoutingReport<T>> routeAndParse<T>({
    required List<MetadataProbeItem> candidateItems,
    required AdaptiveTriageConfig config,
    TriageBatchExecutor? triageExecutor,
    required ParserBatchExecutor<T> parserExecutor,
    String? commonRoot,
    CancellationToken? cancellationToken,
    void Function(TriageProgressEvent event)? onProgress,
  }) async {
    return (await reportFuture) as TriageRoutingReport<T>;
  }
}

void main() {
  group('MetadataParserView — State, Lifecycle & Draft Invariants', () {
    testWidgets(
      'H1: initialDrafts and onDraftsChanged are isolated from in-place mutation',
      (tester) async {
        final item = _makeItem('t1', rawTitle: 'Original');
        final callerDraft = MetadataProposalDraft(
          probeItem: item,
          gateResult: const DeterministicMetadataGate().evaluate(item),
          title: 'Initial Title',
          artists: <ProposedArtistCredit>[
            const ProposedArtistCredit(
              name: 'Artist One',
              role: ArtistCreditRole.main,
            ),
          ],
          aliasApprovals: <AliasApprovalItem>[
            AliasApprovalItem(
              aliasName: 'A1',
              canonicalArtistName: 'Artist One',
              approved: false,
            ),
          ],
        );

        final emitted = <List<MetadataProposalDraft>>[];

        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              initialDrafts: <String, MetadataProposalDraft>{'t1': callerDraft},
              onDraftsChanged: emitted.add,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Edit title inside the view.
        await tester.enterText(
          find.byKey(const Key('metadata_title_input_t1')),
          'Edited Title',
        );
        await tester.pump();

        // Caller's original draft must remain untouched.
        expect(callerDraft.title, 'Initial Title');
        expect(callerDraft.isManuallyEdited, isFalse);

        // Mutating an emitted draft must not mutate internal view state.
        expect(emitted, isNotEmpty);
        emitted.last.first.title = 'Externally Corrupted';

        await tester.tap(find.byKey(const Key('metadata_approve_checkbox_t1')));
        await tester.pump();

        expect(emitted.last.first.title, 'Edited Title');
      },
    );

    testWidgets(
      'H2: duplicate itemIds in widget.items deduplicate without duplicate-key crash or oscillation',
      (tester) async {
        final items = <MetadataProbeItem>[
          _makeItem('dup-1', rawTitle: 'First Copy'),
          _makeItem('dup-1', rawTitle: 'Second Copy'),
        ];
        final emissions = <List<MetadataProposalDraft>>[];

        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: items,
              onDraftsChanged: emissions.add,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('metadata_diff_row_dup-1')),
          findsOneWidget,
        );
        expect(emissions.last.length, 1);

        final countBeforeRebuild = emissions.length;
        // Rebuild with a new list containing the same duplicate items.
        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: List<MetadataProbeItem>.of(items),
              onDraftsChanged: emissions.add,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(emissions.length, countBeforeRebuild);
      },
    );

    testWidgets(
      'M1: lockedItemIds change cancels in-flight single-row parse without setting run error',
      (tester) async {
        final item = _makeItem('t1', rawTitle: 'Song 1');
        final singleCompleter = Completer<List<ParsedMetadataProposal>>();
        CancellationToken? capturedToken;

        Widget buildView(Set<String> locked) => _wrapTestApp(
          child: MetadataParserView(
            items: <MetadataProbeItem>[item],
            lockedItemIds: locked,
            customParserExecutor: (batch, ct) {
              capturedToken = ct;
              return singleCompleter.future;
            },
          ),
        );

        await tester.pumpWidget(buildView(const <String>{}));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('metadata_rerun_row_t1')).first);
        await tester.pump();
        expect(capturedToken, isNotNull);
        expect(capturedToken!.isCancelled, isFalse);

        // Lock item while single-row parse is in flight.
        await tester.pumpWidget(buildView(const <String>{'t1'}));
        await tester.pump();
        expect(capturedToken!.isCancelled, isTrue);

        // Completing with empty list must not set _runError.
        singleCompleter.complete(const <ParsedMetadataProposal>[]);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('metadata_parser_error_banner')),
          findsNothing,
        );
      },
    );

    testWidgets('M2: Run Tier 0 clears pending cancelled proposals banner', (
      tester,
    ) async {
      // Simulate cancelled batch with partial proposal by running on 2 groups.
      final twoFolderItems = <MetadataProbeItem>[
        _makeItem('t1', relativePath: 'FolderA/t1.flac'),
        _makeItem('t2', relativePath: 'FolderB/t2.flac'),
      ];
      var batchCalls = 0;
      final c2 = Completer<List<ParsedMetadataProposal>>();

      await tester.pumpWidget(
        _wrapTestApp(
          child: MetadataParserView(
            items: twoFolderItems,
            groupByTopLevelFolder: true,
            customParserExecutor: (batch, ct) async {
              batchCalls++;
              if (batchCalls == 1) {
                return <ParsedMetadataProposal>[
                  ParsedMetadataProposal(
                    itemId: batch.first.itemId,
                    title: 'AI Partial',
                    artists: const <ProposedArtistCredit>[],
                  ),
                ];
              }
              return c2.future;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('metadata_parser_run_ai_button')).first,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(
        find.byKey(const Key('metadata_parser_cancel_button')).first,
      );
      c2.completeError(const LlmRequestCancelledException());
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('metadata_parser_apply_partial_button')).first,
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const Key('metadata_parser_rerun_tier0_button')).first,
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('metadata_parser_progress_banner')),
        findsNothing,
      );
    });

    testWidgets(
      'M3: removing and re-adding same itemId cancels stale single-row parse',
      (tester) async {
        final itemOld = _makeItem('x', rawTitle: 'Old Track');
        final itemNew = _makeItem('x', rawTitle: 'Brand New Track');
        final completer = Completer<List<ParsedMetadataProposal>>();
        final latestDrafts = <MetadataProposalDraft>[];

        Widget buildView(List<MetadataProbeItem> items) => _wrapTestApp(
          child: MetadataParserView(
            items: items,
            onDraftsChanged: (d) {
              latestDrafts
                ..clear()
                ..addAll(d);
            },
            customParserExecutor: (batch, ct) => completer.future,
          ),
        );

        await tester.pumpWidget(buildView(<MetadataProbeItem>[itemOld]));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('metadata_rerun_row_x')).first);
        await tester.pump();

        // Remove item 'x' then re-add new item with same id 'x'.
        await tester.pumpWidget(buildView(const <MetadataProbeItem>[]));
        await tester.pump();
        await tester.pumpWidget(buildView(<MetadataProbeItem>[itemNew]));
        await tester.pump();

        // Old request resolves with stale proposal.
        completer.complete(<ParsedMetadataProposal>[
          const ParsedMetadataProposal(
            itemId: 'x',
            title: 'Stale AI Title',
            artists: <ProposedArtistCredit>[],
          ),
        ]);
        await tester.pumpAndSettle();

        expect(latestDrafts.single.title, 'Brand New Track');
        expect(latestDrafts.single.isFromAi, isFalse);
      },
    );

    testWidgets(
      'M4: applyAiProposal preserves aliases targeting KnownLibraryContext artists',
      (tester) async {
        final item = _makeItem('t1', rawTitle: 'Track');
        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              libraryContext: KnownLibraryContext(
                artistNames: <String>['Canonical Artist'],
              ),
              customParserExecutor: (batch, ct) async =>
                  <ParsedMetadataProposal>[
                    const ParsedMetadataProposal(
                      itemId: 't1',
                      title: 'Track',
                      artists: <ProposedArtistCredit>[
                        ProposedArtistCredit(
                          name: 'Other Artist',
                          role: ArtistCreditRole.main,
                        ),
                      ],
                      detectedAliases: <DetectedAliasProposal>[
                        DetectedAliasProposal(
                          alias: 'Alt Name',
                          canonicalName: 'Canonical Artist',
                        ),
                      ],
                    ),
                  ],
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('metadata_rerun_row_t1')).first);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('metadata_alias_checkbox_t1_0')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'M5: _rerunSingleRow ignores proposals returned for other itemIds',
      (tester) async {
        final itemA = _makeItem('a', rawTitle: 'Title A');
        final itemB = _makeItem('b', rawTitle: 'Title B');
        final latest = <MetadataProposalDraft>[];

        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: <MetadataProbeItem>[itemA, itemB],
              onDraftsChanged: (d) {
                latest
                  ..clear()
                  ..addAll(d);
              },
              customParserExecutor: (batch, ct) async =>
                  <ParsedMetadataProposal>[
                    const ParsedMetadataProposal(
                      itemId: 'a',
                      title: 'AI A',
                      artists: <ProposedArtistCredit>[],
                    ),
                    const ParsedMetadataProposal(
                      itemId: 'b',
                      title: 'Hijacked B',
                      artists: <ProposedArtistCredit>[],
                    ),
                  ],
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('metadata_rerun_row_a')).first);
        await tester.pumpAndSettle();

        final draftA = latest.firstWhere((d) => d.probeItem.itemId == 'a');
        final draftB = latest.firstWhere((d) => d.probeItem.itemId == 'b');
        expect(draftA.title, 'AI A');
        expect(draftB.title, 'Title B');
        expect(draftB.isFromAi, isFalse);
      },
    );

    testWidgets(
      'L5: Track # input rejects zero so UI and draft never diverge',
      (tester) async {
        final item = _makeItem('t1', rawTitle: 'Track');
        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(items: <MetadataProbeItem>[item]),
          ),
        );
        await tester.pumpAndSettle();

        final trackField = find.byKey(const Key('metadata_track_num_input_t1'));
        await tester.enterText(trackField, '0');
        await tester.pump();

        final editable = tester.widget<EditableText>(
          find.descendant(of: trackField, matching: find.byType(EditableText)),
        );
        expect(editable.controller.text, isEmpty);
      },
    );
  });

  group('MetadataParserView — Async LLM/Triage Concurrency & Security', () {
    testWidgets(
      'H3: LlmRequestCancelledException propagates to AdaptiveTriageRouter without billing cancelled call',
      (tester) async {
        final item = _makeItem('t1');
        final spyRouter = _SpyAdaptiveTriageRouter();
        final secretStore = InMemorySecretStore();
        await secretStore.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-test');
        final settingsCtrl = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4o-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: secretStore,
        );
        addTearDown(settingsCtrl.dispose);
        final stubService = _StubLlmMetadataParserService(
          onParse: (batch, config, apiKey, ct) async {
            ct?.cancel();
            throw const LlmRequestCancelledException();
          },
        );
        addTearDown(stubService.dispose);

        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              aiSettingsController: settingsCtrl,
              parserService: stubService,
              triageRouter: spyRouter,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pumpAndSettle();

        expect(spyRouter.lastReport, isNotNull);
        expect(spyRouter.lastReport!.wasCancelled, isTrue);
        expect(spyRouter.lastReport!.totalParserCalls, 0);
        expect(spyRouter.lastReport!.estimatedSpentUsd, 0.0);
      },
    );

    testWidgets(
      'H4: swapping aiSettingsController mid-flight cancels active run without reading from new controller',
      (tester) async {
        final item = _makeItem('t1');
        final keyCompleter = Completer<String?>();
        final storeA = _DelayedSecretStore(onRead: (_) => keyCompleter.future);
        final storeB = _DelayedSecretStore(
          values: const <String, String>{
            SecretStoreSlots.parserApiKey: 'sk-b',
            SecretStoreSlots.triageApiKey: 'sk-b-triage',
          },
        );
        final ctrlA = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4o-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
            triageEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4o-mini',
              secretSlot: SecretStoreSlots.triageApiKey,
            ),
          ),
          secretStore: storeA,
        );
        addTearDown(ctrlA.dispose);
        final ctrlB = AiAssistantSettingsController(
          initialSettings: ctrlA.settings,
          secretStore: storeB,
        );
        addTearDown(ctrlB.dispose);
        final stubService = _StubLlmMetadataParserService();
        addTearDown(stubService.dispose);

        Widget buildView(AiAssistantSettingsController c) => _wrapTestApp(
          child: MetadataParserView(
            items: <MetadataProbeItem>[item],
            aiSettingsController: c,
            parserService: stubService,
          ),
        );

        await tester.pumpWidget(buildView(ctrlA));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();
        expect(storeA.readSlots, isNotEmpty);

        // Swap controller while awaiting controller A's API key.
        await tester.pumpWidget(buildView(ctrlB));
        await tester.pump();

        keyCompleter.complete('sk-a');
        await tester.pumpAndSettle();

        expect(storeB.readSlots, isEmpty);
        expect(stubService.parseCallCount, 0);
        expect(stubService.triageCallCount, 0);
      },
    );

    testWidgets(
      'M6: cancelled batch run suppresses non-cancellation socket error thrown after cancel',
      (tester) async {
        final item = _makeItem('t1');
        final c = Completer<List<ParsedMetadataProposal>>();

        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              customParserExecutor: (batch, ct) => c.future,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        await tester.tap(
          find.byKey(const Key('metadata_parser_cancel_button')).first,
        );
        c.completeError(StateError('Connection closed before full header'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('metadata_parser_error_banner')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'M7: applying pending cancelled proposals skips rows manually edited after cancel',
      (tester) async {
        final items = <MetadataProbeItem>[
          _makeItem('t1', relativePath: 'FolderA/t1.flac', rawTitle: 'Raw 1'),
          _makeItem('t2', relativePath: 'FolderB/t2.flac', rawTitle: 'Raw 2'),
        ];
        var callIndex = 0;
        final c2 = Completer<List<ParsedMetadataProposal>>();
        final latest = <MetadataProposalDraft>[];

        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: items,
              groupByTopLevelFolder: true,
              onDraftsChanged: (d) {
                latest
                  ..clear()
                  ..addAll(d);
              },
              customParserExecutor: (batch, ct) async {
                callIndex++;
                if (callIndex == 1) {
                  return <ParsedMetadataProposal>[
                    ParsedMetadataProposal(
                      itemId: batch.first.itemId,
                      title: 'AI Partial Title',
                      artists: const <ProposedArtistCredit>[],
                    ),
                  ];
                }
                return c2.future;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(
          find.byKey(const Key('metadata_parser_cancel_button')).first,
        );
        c2.completeError(const LlmRequestCancelledException());
        await tester.pumpAndSettle();

        // Manually edit t1 after cancel.
        await tester.enterText(
          find.byKey(const Key('metadata_title_input_t1')),
          'My Manual Title',
        );
        await tester.pump();

        await tester.tap(
          find.byKey(const Key('metadata_parser_apply_partial_button')).first,
        );
        await tester.pumpAndSettle();

        final draft1 = latest.firstWhere((d) => d.probeItem.itemId == 't1');
        expect(draft1.title, 'My Manual Title');
        expect(draft1.isManuallyEdited, isTrue);
      },
    );

    testWidgets(
      'L3 & L4: single-row re-run can be cancelled and error banner scrubs secret tokens',
      (tester) async {
        final item = _makeItem('t1');
        final completer = Completer<List<ParsedMetadataProposal>>();
        CancellationToken? token;

        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              customParserExecutor: (batch, ct) {
                token = ct;
                return completer.future;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final rerunBtn = find.byKey(const Key('metadata_rerun_row_t1')).first;
        await tester.tap(rerunBtn);
        await tester.pump();

        // Tap again while running to cancel single-row run.
        await tester.tap(rerunBtn);
        await tester.pump();
        expect(token!.isCancelled, isTrue);
        completer.completeError(const LlmRequestCancelledException());
        await tester.pumpAndSettle();

        // Verify secret scrubbing in _runError for Bearer, bare sk-, bare AIza, and query params.
        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              customParserExecutor: (batch, ct) async {
                throw StateError(
                  'Failed: Bearer tok_abc123; bare sk-secret1234567890abcdef; '
                  'gemini AIzaSyDummyKey1234567890abcdef; '
                  'url https://api.example/v1?api_key=my_query_secret',
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('metadata_rerun_row_t1')).first);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('metadata_parser_error_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('tok_abc123'), findsNothing);
        expect(find.textContaining('sk-secret1234567890abcdef'), findsNothing);
        expect(
          find.textContaining('AIzaSyDummyKey1234567890abcdef'),
          findsNothing,
        );
        expect(find.textContaining('my_query_secret'), findsNothing);
        expect(find.textContaining(r'$1[REDACTED]'), findsNothing);
        expect(find.textContaining('?api_key=[REDACTED]'), findsOneWidget);
      },
    );

    testWidgets(
      'M8: _endpointForProfile preserves gateway baseUrl/secretSlot when triageEnabled was false',
      (tester) async {
        final items = List<MetadataProbeItem>.generate(
          35,
          (i) => _makeItem('t$i', relativePath: 'Album/t$i.flac'),
        );
        final secretStore = InMemorySecretStore();
        await secretStore.writeApiKey(SecretStoreSlots.parserApiKey, 'k-parse');
        await secretStore.writeApiKey(
          SecretStoreSlots.triageApiKey,
          'k-triage',
        );
        final settingsCtrl = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://gateway.example/v1',
              modelId: 'gpt-4o-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
            triageEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://gateway.example/v1',
              modelId: 'gemini-3.1-flash-lite',
              secretSlot: SecretStoreSlots.triageApiKey,
              pricingProviderId: 'gemini',
            ),
          ),
          secretStore: secretStore,
        );
        addTearDown(settingsCtrl.dispose);
        final stubService = _StubLlmMetadataParserService(
          onTriage: (batch, config, apiKey, ct) async =>
              batch.map((e) => e.itemId).toSet(),
          onParse: (batch, config, apiKey, ct) async =>
              const <ParsedMetadataProposal>[],
        );
        addTearDown(stubService.dispose);

        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: items,
              aiSettingsController: settingsCtrl,
              parserService: stubService,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Enable triage in UI by selecting the configured gateway model.
        await tester.tap(
          find.byKey(const Key('metadata_parser_triage_select')).first,
        );
        await tester.pumpAndSettle();
        final option = find.text('Google Gemini — 3.1 Flash-Lite').last;
        await tester.ensureVisible(option);
        await tester.pumpAndSettle();
        await tester.tap(option);
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('metadata_parser_error_banner')),
          findsNothing,
        );
        expect(stubService.seenTriageConfigs, isNotEmpty);
        expect(
          stubService.seenTriageConfigs.first.baseUrl,
          'https://gateway.example/v1',
        );
        expect(
          stubService.seenTriageConfigs.first.secretSlot,
          SecretStoreSlots.triageApiKey,
        );
      },
    );
  });

  group('MetadataParserView — Apple HIG, Accessibility & Narrow Viewport', () {
    testWidgets(
      'H5: zero RenderFlex overflow at 280px and 320px with TextScaler.linear(2.0)',
      (tester) async {
        final item = _makeItem(
          'narrow-1',
          rawTitle: 'Very Long Symphony Movement Title That Might Overflow',
          rawArtist: 'Super Long Artist Name feat. Another Very Long Artist',
          rawAlbum: 'Complete Orchestral Works Disc 1 of 12',
          relativePath:
              'Classical/VeryLongFolderName/01_Very_Long_Track_Filename.flac',
        );
        final settingsCtrl = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(enabled: true),
          secretStore: InMemorySecretStore(),
        );
        addTearDown(settingsCtrl.dispose);

        addTearDown(tester.view.reset);
        for (final width in <double>[280.0, 320.0]) {
          tester.view.devicePixelRatio = 1.0;
          tester.view.physicalSize = Size(width, 1400.0);
          await tester.pumpWidget(
            _wrapTestApp(
              width: width,
              height: 1400.0,
              textScale: 2.0,
              child: MetadataParserView(
                items: <MetadataProbeItem>[item],
                aiSettingsController: settingsCtrl,
                onOpenAiSettings: () {},
                onRemoveItem: (_) {},
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'Expected zero overflow at width=$width, textScale=2.0',
          );
        }
      },
    );

    testWidgets(
      'H6: _ArtistRoleChip remove action meets >= 28x28 hit target size',
      (tester) async {
        final item = _makeItem('chip-1', rawArtist: 'Daft Punk');
        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(items: <MetadataProbeItem>[item]),
          ),
        );
        await tester.pumpAndSettle();

        final removeFinder = find.bySemanticsLabel('Remove Daft Punk');
        expect(removeFinder, findsOneWidget);
        final size = tester.getSize(removeFinder);
        expect(size.width, greaterThanOrEqualTo(28.0));
        expect(size.height, greaterThanOrEqualTo(28.0));
      },
    );

    testWidgets(
      'H7: Detected Aliases text wraps instead of truncating canonical artist on a single line',
      (tester) async {
        final item = _makeItem('alias-1');
        final draft = MetadataProposalDraft(
          probeItem: item,
          gateResult: const DeterministicMetadataGate().evaluate(item),
          title: 'Track',
          artists: const <ProposedArtistCredit>[
            ProposedArtistCredit(
              name: 'Very Long Canonical Orchestra Name',
              role: ArtistCreditRole.main,
            ),
          ],
          aliasApprovals: <AliasApprovalItem>[
            AliasApprovalItem(
              aliasName: 'Abbreviated Long Alias Name',
              canonicalArtistName: 'Very Long Canonical Orchestra Name',
              note: 'localized transliteration',
              approved: true,
            ),
          ],
        );

        await tester.pumpWidget(
          _wrapTestApp(
            width: 320.0,
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              initialDrafts: <String, MetadataProposalDraft>{'alias-1': draft},
            ),
          ),
        );
        await tester.pumpAndSettle();

        final aliasTextFinder = find.textContaining(
          'Record "Abbreviated Long Alias Name"',
        );
        expect(aliasTextFinder, findsOneWidget);
        final textWidget = tester.widget<Text>(aliasTextFinder);
        expect(textWidget.maxLines, isNot(1));
      },
    );

    testWidgets(
      'M9 & M10: switches/checkboxes expose semantic labels and AI rows show quiet attribution when reasoning is empty',
      (tester) async {
        final item = _makeItem('sem-1', rawTitle: 'Nocturne');
        final aiDraft = MetadataProposalDraft(
          probeItem: item,
          gateResult: const DeterministicMetadataGate().evaluate(item),
          title: 'Nocturne',
          artists: const <ProposedArtistCredit>[],
          isFromAi: true,
          aiReasoning: null,
        );

        final semanticsHandle = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            _wrapTestApp(
              child: MetadataParserView(
                items: <MetadataProbeItem>[item],
                initialDrafts: <String, MetadataProposalDraft>{
                  'sem-1': aiDraft,
                },
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(
            find.bySemanticsLabel(RegExp('Group by Top-Level Folder')),
            findsAtLeastNWidgets(1),
          );
          expect(
            find.bySemanticsLabel(RegExp('Approve.*Nocturne')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('metadata_ai_attribution_sem-1')),
            findsOneWidget,
          );
        } finally {
          semanticsHandle.dispose();
        }
      },
    );

    testWidgets(
      'Stage 2: banner buttons do not overflow at 280px with TextScaler.linear(2.0)',
      (tester) async {
        addTearDown(tester.view.reset);
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(280.0, 2000.0);

        final twoFolderItems = <MetadataProbeItem>[
          _makeItem('b1', relativePath: 'FolderA/b1.flac'),
          _makeItem('b2', relativePath: 'FolderB/b2.flac'),
        ];
        var callCount = 0;
        final c2 = Completer<List<ParsedMetadataProposal>>();

        await tester.pumpWidget(
          _wrapTestApp(
            width: 280.0,
            height: 2000.0,
            textScale: 2.0,
            child: MetadataParserView(
              items: twoFolderItems,
              onOpenAiSettings: () {},
              customParserExecutor: (batch, ct) async {
                callCount++;
                if (callCount == 1) {
                  return <ParsedMetadataProposal>[
                    ParsedMetadataProposal(
                      itemId: batch.first.itemId,
                      title: 'AI Partial',
                      artists: const <ProposedArtistCredit>[],
                    ),
                  ];
                }
                return c2.future;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Trigger running banner -> cancel -> partial results banner at 280px 2.0x.
        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);

        await tester.tap(
          find.byKey(const Key('metadata_parser_cancel_button')).first,
        );
        c2.completeError(const LlmRequestCancelledException());
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('metadata_parser_apply_partial_button')).first,
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        // Now trigger error banner with Open AI Settings + Dismiss at 280px 2.0x.
        await tester.pumpWidget(
          _wrapTestApp(
            width: 280.0,
            height: 2000.0,
            textScale: 2.0,
            child: MetadataParserView(
              items: <MetadataProbeItem>[twoFolderItems.first],
              onOpenAiSettings: () {},
              customParserExecutor: (batch, ct) async {
                throw Exception('Network timeout reaching metadata service');
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('metadata_rerun_row_b1')).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('metadata_rerun_row_b1')).first);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('metadata_parser_error_banner')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Stage 2: probeItem metadata change re-evaluates unedited Tier 0 draft and text edit clears AI attribution',
      (tester) async {
        final itemV1 = _makeItem('m1', rawTitle: 'Old Raw Title');
        final itemV2 = _makeItem('m1', rawTitle: 'Updated Raw Title');
        final latest = <MetadataProposalDraft>[];

        Widget buildView(
          MetadataProbeItem item, {
          Map<String, MetadataProposalDraft>? initial,
        }) => _wrapTestApp(
          child: MetadataParserView(
            items: <MetadataProbeItem>[item],
            initialDrafts: initial,
            onDraftsChanged: (d) {
              latest
                ..clear()
                ..addAll(d);
            },
          ),
        );

        await tester.pumpWidget(buildView(itemV1));
        await tester.pumpAndSettle();
        expect(latest.single.title, 'Old Raw Title');

        // Updating probeItem metadata for the same itemId re-evaluates unedited Tier 0 draft.
        await tester.pumpWidget(buildView(itemV2));
        await tester.pumpAndSettle();
        expect(latest.single.title, 'Updated Raw Title');

        // Also verify Track # rejects >64-bit integer overflow.
        final trackField = find.byKey(const Key('metadata_track_num_input_m1'));
        await tester.enterText(trackField, '99999999999999999999999');
        await tester.pump();
        final editable = tester.widget<EditableText>(
          find.descendant(of: trackField, matching: find.byType(EditableText)),
        );
        expect(editable.controller.text, isEmpty);

        // Verify editing title on an AI-suggested row immediately hides AI attribution.
        final aiItem = _makeItem('ai-edit', rawTitle: 'AI Track');
        final aiDraft = MetadataProposalDraft(
          probeItem: aiItem,
          gateResult: const DeterministicMetadataGate().evaluate(aiItem),
          title: 'AI Track',
          artists: const <ProposedArtistCredit>[],
          isFromAi: true,
        );
        await tester.pumpWidget(
          buildView(
            aiItem,
            initial: <String, MetadataProposalDraft>{'ai-edit': aiDraft},
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('metadata_ai_attribution_ai-edit')),
          findsOneWidget,
        );
        await tester.enterText(
          find.byKey(const Key('metadata_title_input_ai-edit')),
          'User Edited Track',
        );
        await tester.pump();
        expect(
          find.byKey(const Key('metadata_ai_attribution_ai-edit')),
          findsNothing,
        );
      },
    );
  });

  group('MetadataParserView — Round 1 Audit Regressions', () {
    testWidgets(
      'R1-H1: rebuilding with equal KnownLibraryContext does not re-emit onDraftsChanged',
      (tester) async {
        final item = _makeItem('ctx-1', rawArtist: 'Known Band');
        var emitCount = 0;

        Widget buildWithFreshContext() => _wrapTestApp(
          child: MetadataParserView(
            items: <MetadataProbeItem>[item],
            libraryContext: KnownLibraryContext(
              artistNames: const <String>['Known Band'],
              aliasesByAlias: const <String, List<String>>{
                'KB': <String>['Known Band'],
              },
              albums: const <String>['Album One'],
              works: const <String>['Work One'],
            ),
            onDraftsChanged: (_) => emitCount++,
          ),
        );

        await tester.pumpWidget(buildWithFreshContext());
        await tester.pumpAndSettle();
        final afterFirstMount = emitCount;
        expect(afterFirstMount, greaterThan(0));

        // Rebuild with a new KnownLibraryContext instance carrying identical values.
        await tester.pumpWidget(buildWithFreshContext());
        await tester.pumpAndSettle();
        expect(emitCount, afterFirstMount);
      },
    );

    testWidgets(
      'R1-H2: progress bar aligns fill to leading edge and exposes progress semantics',
      (tester) async {
        final items = <MetadataProbeItem>[
          _makeItem('p1', relativePath: 'FolderA/p1.flac'),
          _makeItem('p2', relativePath: 'FolderB/p2.flac'),
        ];
        var callCount = 0;
        final c2 = Completer<List<ParsedMetadataProposal>>();

        final semanticsHandle = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            _wrapTestApp(
              child: MetadataParserView(
                items: items,
                groupByTopLevelFolder: true,
                customParserExecutor: (batch, ct) async {
                  callCount++;
                  if (callCount == 1) {
                    return <ParsedMetadataProposal>[
                      ParsedMetadataProposal(
                        itemId: batch.first.itemId,
                        title: 'Done 1',
                        artists: const <ProposedArtistCredit>[],
                      ),
                    ];
                  }
                  return c2.future;
                },
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(
            find.byKey(const Key('metadata_parser_run_ai_button')).first,
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));

          final boxFinder = find.descendant(
            of: find.byKey(const Key('metadata_parser_progress_banner')),
            matching: find.byType(FractionallySizedBox),
          );
          expect(boxFinder, findsOneWidget);
          final box = tester.widget<FractionallySizedBox>(boxFinder);
          expect(
            box.alignment == Alignment.centerLeft ||
                box.alignment == AlignmentDirectional.centerStart,
            isTrue,
            reason: 'Progress fill must anchor to the leading edge, not center',
          );
          expect(
            find.bySemanticsLabel(RegExp('Parsing progress')),
            findsOneWidget,
          );

          c2.completeError(const LlmRequestCancelledException());
          await tester.pumpAndSettle();
        } finally {
          semanticsHandle.dispose();
        }
      },
    );

    testWidgets(
      'R1-H3: error banner and pending cancelled proposals banner render simultaneously',
      (tester) async {
        final items = <MetadataProbeItem>[
          _makeItem('e1', relativePath: 'FolderA/e1.flac'),
          _makeItem('e2', relativePath: 'FolderB/e2.flac'),
        ];
        final reportCompleter =
            Completer<TriageRoutingReport<ParsedMetadataProposal>>();
        final customRouter = _FixedReportRouter(reportCompleter.future);

        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: items,
              triageRouter: customRouter,
              customParserExecutor: (batch, ct) async =>
                  const <ParsedMetadataProposal>[],
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();

        // Cancel batch with a staged partial proposal.
        reportCompleter.complete(
          const TriageRoutingReport<ParsedMetadataProposal>(
            parsedResults: <ParsedMetadataProposal>[
              ParsedMetadataProposal(
                itemId: 'e1',
                title: 'Queued Title',
                artists: <ProposedArtistCredit>[],
              ),
            ],
            triagedCleanItemIds: <String>[],
            groupSummaries: <String, GroupRoutingSummary>{},
            totalTriageCalls: 0,
            totalParserCalls: 2,
            wasCancelled: true,
            estimatedSpentUsd: 0.01,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('metadata_parser_progress_banner')),
          findsOneWidget,
        );

        // Trigger a single-row error while pending cancelled proposals remain staged.
        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: items,
              triageRouter: customRouter,
              customParserExecutor: (batch, ct) async {
                throw StateError('Single-row error while pending exists');
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final rerunE1 = find.byKey(const Key('metadata_rerun_row_e1')).first;
        await tester.ensureVisible(rerunE1);
        await tester.pumpAndSettle();
        await tester.tap(rerunE1);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('metadata_parser_error_banner')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('metadata_parser_progress_banner')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'R1-H4: custom OpenAI-compatible gateway without pricingProviderId does not leak key to built-in OpenAI model',
      (tester) async {
        addTearDown(tester.view.reset);
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1200.0, 800.0);
        final item = _makeItem('gw-1');
        final secretStore = InMemorySecretStore();
        await secretStore.writeApiKey(
          SecretStoreSlots.parserApiKey,
          'sk-private-gateway-key',
        );
        final settingsCtrl = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://my-private-gateway.example/v1',
              modelId: 'my-custom-model',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: secretStore,
        );
        addTearDown(settingsCtrl.dispose);
        final stubService = _StubLlmMetadataParserService();
        addTearDown(stubService.dispose);

        await tester.pumpWidget(
          _wrapTestApp(
            width: 1200.0,
            height: 800.0,
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              aiSettingsController: settingsCtrl,
              parserService: stubService,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch parser dropdown to built-in OpenAI model.
        await tester.tap(
          find.byKey(const Key('metadata_parser_model_select')).first,
        );
        await tester.pumpAndSettle();
        final openAiOption = find.text('OpenAI — GPT-5 nano').last;
        await tester.ensureVisible(openAiOption);
        await tester.pumpAndSettle();
        await tester.tap(openAiOption);
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pumpAndSettle();

        expect(stubService.parseCallCount, 0);
        expect(
          find.byKey(const Key('metadata_parser_error_banner')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'R1-M1: initialDrafts with changed probeItem refreshes gateResult for scope filtering',
      (tester) async {
        final cleanItem = _makeItem(
          'init-1',
          rawTitle: 'Clean Song',
          rawArtist: 'Known Artist',
        );
        final ctx = KnownLibraryContext(
          artistNames: const <String>['Known Artist'],
        );
        final cleanGate = const DeterministicMetadataGate().evaluate(
          cleanItem,
          context: ctx,
        );
        expect(cleanGate.isClean, isTrue);

        final initialDraft = MetadataProposalDraft.fromTier0(
          probeItem: cleanItem,
          gateResult: cleanGate,
        );
        final ambiguousUpdatedItem = _makeItem(
          'init-1',
          rawTitle: 'Clean Song',
          rawArtist: 'Known Artist feat. Unknown Guest',
        );

        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: <MetadataProbeItem>[ambiguousUpdatedItem],
              libraryContext: ctx,
              initialDrafts: <String, MetadataProposalDraft>{
                'init-1': initialDraft,
              },
              customParserExecutor: (batch, ct) async =>
                  const <ParsedMetadataProposal>[],
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Parse with AI (1)'), findsOneWidget);
      },
    );

    testWidgets(
      'R1-M2: manual edit hides stale aiReasoning along with AI suggested label',
      (tester) async {
        final item = _makeItem('ai-r1', rawTitle: 'Song');
        final aiDraft = MetadataProposalDraft(
          probeItem: item,
          gateResult: const DeterministicMetadataGate().evaluate(item),
          title: 'AI Song',
          artists: const <ProposedArtistCredit>[],
          isFromAi: true,
          aiReasoning: 'Extracted feat. artist from title',
        );

        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              initialDrafts: <String, MetadataProposalDraft>{'ai-r1': aiDraft},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('metadata_ai_reasoning_ai-r1')),
          findsOneWidget,
        );

        await tester.enterText(
          find.byKey(const Key('metadata_title_input_ai-r1')),
          'Manual Override',
        );
        await tester.pump();

        expect(
          find.byKey(const Key('metadata_ai_reasoning_ai-r1')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'R1-M3: error banner scrubs x-api-key, non-Bearer Authorization, JSON api_key, and URL userinfo',
      (tester) async {
        final item = _makeItem('sec-1');
        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              customParserExecutor: (batch, ct) async {
                throw StateError(
                  'x-api-key: anthropic_secret_99; Authorization: Basic dXNlcjpwYXNz; '
                  '{"api_key":"json_secret_88"}; https://alice:superpass@proxy.example/v1',
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_rerun_row_sec-1')).first,
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('anthropic_secret_99'), findsNothing);
        expect(find.textContaining('dXNlcjpwYXNz'), findsNothing);
        expect(find.textContaining('json_secret_88'), findsNothing);
        expect(find.textContaining('superpass'), findsNothing);
        expect(find.textContaining('[REDACTED]'), findsOneWidget);
      },
    );

    testWidgets(
      'R1-M6 & R1-M7: locked _ArtistRoleChip dims visually and AnimatedSize respects disableAnimations',
      (tester) async {
        final item = _makeItem('lock-1', rawArtist: 'Daft Punk');
        await tester.pumpWidget(
          _wrapTestApp(
            disableAnimations: true,
            themeMode: ThemeMode.light,
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              lockedItemIds: const <String>{'lock-1'},
            ),
          ),
        );
        await tester.pumpAndSettle();

        final animatedSize = tester.widget<AnimatedSize>(
          find.byType(AnimatedSize),
        );
        expect(animatedSize.duration, Duration.zero);

        final chipFinder = find.byKey(
          const Key('metadata_artist_chip_lock-1_daft punk'),
        );
        expect(chipFinder, findsOneWidget);
        final opacityFinder = find.descendant(
          of: chipFinder,
          matching: find.byType(Opacity),
        );
        expect(opacityFinder, findsOneWidget);
        expect(tester.widget<Opacity>(opacityFinder).opacity, lessThan(1.0));
      },
    );

    testWidgets(
      'R1-L1 & R1-L3: manual inputs strip NUL bytes, whitespace-only artist clears input, and no-op Apply Completed skips onDraftsChanged',
      (tester) async {
        final item = _makeItem('nul-1', rawTitle: 'Original');
        final latest = <MetadataProposalDraft>[];

        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              onDraftsChanged: (d) {
                latest
                  ..clear()
                  ..addAll(d);
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('metadata_title_input_nul-1')),
          'Clean\x00Title',
        );
        await tester.pump();
        expect(latest.single.title, 'CleanTitle');

        final addInput = find.byKey(
          const Key('metadata_add_artist_input_nul-1'),
        );
        await tester.enterText(addInput, '   ');
        await tester.tap(
          find.byKey(const Key('metadata_add_artist_btn_nul-1')).first,
        );
        await tester.pump();
        final addEditable = tester.widget<EditableText>(
          find.descendant(of: addInput, matching: find.byType(EditableText)),
        );
        expect(addEditable.controller.text, isEmpty);

        await tester.enterText(addInput, 'Bad\x00Artist');
        await tester.tap(
          find.byKey(const Key('metadata_add_artist_btn_nul-1')).first,
        );
        await tester.pump();
        expect(latest.single.artists.any((a) => a.name == 'BadArtist'), isTrue);
        expect(
          latest.single.artists.any((a) => a.name.contains('\x00')),
          isFalse,
        );
      },
    );

    testWidgets(
      'R1-M4: swapping onParsingStateChanged mid-run does not emit duplicate true across back-to-back runs',
      (tester) async {
        final item = _makeItem('ep-1');
        var run1 = Completer<List<ParsedMetadataProposal>>();
        var run2 = Completer<List<ParsedMetadataProposal>>();
        var runIndex = 0;
        final cb1Events = <bool>[];
        final cb2Events = <bool>[];

        Widget buildView(ValueChanged<bool> cb) => _wrapTestApp(
          child: MetadataParserView(
            items: <MetadataProbeItem>[item],
            onParsingStateChanged: cb,
            customParserExecutor: (batch, ct) {
              runIndex++;
              return runIndex == 1 ? run1.future : run2.future;
            },
          ),
        );

        await tester.pumpWidget(buildView(cb1Events.add));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();
        expect(cb1Events, <bool>[true]);

        // Swap callback while Run 1 is active, then immediately finish Run 1
        // and start Run 2.
        await tester.pumpWidget(buildView(cb2Events.add));
        run1.complete(<ParsedMetadataProposal>[
          const ParsedMetadataProposal(
            itemId: 'ep-1',
            title: 'Done 1',
            artists: <ProposedArtistCredit>[],
          ),
        ]);
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();

        // cb2 must observe transitions and never see consecutive duplicate `true` values.
        expect(cb2Events, isNotEmpty);
        expect(cb2Events, contains(true));
        for (var i = 1; i < cb2Events.length; i++) {
          expect(
            cb2Events[i] == true && cb2Events[i - 1] == true,
            isFalse,
            reason: 'cb2Events had duplicate true: $cb2Events',
          );
        }

        run2.complete(const <ParsedMetadataProposal>[]);
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'R1-L3 & R1-L4: Apply Completed when all rows manually edited skips onDraftsChanged, and swapping triageRouter cancels active run',
      (tester) async {
        final items = <MetadataProbeItem>[
          _makeItem('noop-1', relativePath: 'FolderA/noop-1.flac'),
          _makeItem('noop-2', relativePath: 'FolderB/noop-2.flac'),
        ];
        var callCount = 0;
        final c2 = Completer<List<ParsedMetadataProposal>>();
        var draftEmitCount = 0;

        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: items,
              groupByTopLevelFolder: true,
              onDraftsChanged: (_) => draftEmitCount++,
              customParserExecutor: (batch, ct) async {
                callCount++;
                if (callCount == 1) {
                  return <ParsedMetadataProposal>[
                    ParsedMetadataProposal(
                      itemId: batch.first.itemId,
                      title: 'Partial Title',
                      artists: const <ProposedArtistCredit>[],
                    ),
                  ];
                }
                return c2.future;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(
          find.byKey(const Key('metadata_parser_cancel_button')).first,
        );
        c2.completeError(const LlmRequestCancelledException());
        await tester.pumpAndSettle();

        // Manually edit noop-1, then click Apply Completed — nothing actually changes.
        await tester.enterText(
          find.byKey(const Key('metadata_title_input_noop-1')),
          'Edited Manually',
        );
        await tester.pump();
        final countBeforeApply = draftEmitCount;

        await tester.tap(
          find.byKey(const Key('metadata_parser_apply_partial_button')).first,
        );
        await tester.pumpAndSettle();
        expect(draftEmitCount, countBeforeApply);

        // Verify swapping triageRouter cancels active run.
        final routerA = AdaptiveTriageRouter();
        final routerB = AdaptiveTriageRouter();
        CancellationToken? capturedToken;
        final stuck = Completer<List<ParsedMetadataProposal>>();
        Widget buildWithRouter(AdaptiveTriageRouter r) => _wrapTestApp(
          child: MetadataParserView(
            items: <MetadataProbeItem>[items.first],
            triageRouter: r,
            customParserExecutor: (batch, ct) {
              capturedToken = ct;
              return stuck.future;
            },
          ),
        );

        await tester.pumpWidget(buildWithRouter(routerA));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();
        expect(capturedToken!.isCancelled, isFalse);

        await tester.pumpWidget(buildWithRouter(routerB));
        await tester.pump();
        expect(capturedToken!.isCancelled, isTrue);
        stuck.completeError(const LlmRequestCancelledException());
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'R1-L2 & R1-M8: Track # formatter preserves cursor offset on filtered edit and error banner exposes liveRegion semantics',
      (tester) async {
        final item = _makeItem('cur-1', rawTitle: 'Song', trackNumber: 12);
        final semanticsHandle = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            _wrapTestApp(
              child: MetadataParserView(
                items: <MetadataProbeItem>[item],
                customParserExecutor: (batch, ct) async {
                  throw StateError('Simulated live-region error');
                },
              ),
            ),
          );
          await tester.pumpAndSettle();

          final trackField = find.byKey(
            const Key('metadata_track_num_input_cur-1'),
          );
          final editable = tester.widget<EditableText>(
            find.descendant(
              of: trackField,
              matching: find.byType(EditableText),
            ),
          );
          expect(editable.controller.text, '12');

          // Simulate inserting an invalid char 'a' at offset 1 ("1a2" with cursor at 2).
          var formatted = const TextEditingValue(
            text: '1a2',
            selection: TextSelection.collapsed(offset: 2),
          );
          for (final formatter in editable.inputFormatters!) {
            formatted = formatter.formatEditUpdate(
              const TextEditingValue(
                text: '12',
                selection: TextSelection.collapsed(offset: 1),
              ),
              formatted,
            );
          }
          expect(formatted.text, '12');
          expect(formatted.selection.baseOffset, 1);

          // Trigger error banner and verify liveRegion semantics flag.
          await tester.tap(
            find.byKey(const Key('metadata_rerun_row_cur-1')).first,
          );
          await tester.pumpAndSettle();

          final bannerNode = tester.getSemantics(
            find.byKey(const Key('metadata_parser_error_message')),
          );
          expect(bannerNode.flagsCollection.isLiveRegion, isTrue);
        } finally {
          semanticsHandle.dispose();
        }
      },
    );
  });

  group('MetadataParserView — Stage 2 Audit Regressions', () {
    testWidgets(
      'S2-M1: back-to-back didUpdateWidget metadata changes sync all updated row controllers',
      (tester) async {
        final itemA1 = _makeItem('a', rawTitle: 'A v1');
        final itemB1 = _makeItem('b', rawTitle: 'B v1');
        final itemA2 = _makeItem('a', rawTitle: 'A v2');
        final itemB2 = _makeItem('b', rawTitle: 'B v2');

        Widget buildView(List<MetadataProbeItem> items) => _wrapTestApp(
          height: 900.0,
          child: MetadataParserView(items: items),
        );

        await tester.pumpWidget(buildView(<MetadataProbeItem>[itemA1, itemB1]));
        await tester.pumpAndSettle();

        // Update A, then immediately update B in a back-to-back rebuild before
        // settling microtasks.
        await tester.pumpWidget(buildView(<MetadataProbeItem>[itemA2, itemB1]));
        await tester.pumpWidget(buildView(<MetadataProbeItem>[itemA2, itemB2]));
        await tester.pumpAndSettle();

        final editableA = tester.widget<EditableText>(
          find.descendant(
            of: find.byKey(const Key('metadata_title_input_a')),
            matching: find.byType(EditableText),
          ),
        );
        final editableB = tester.widget<EditableText>(
          find.descendant(
            of: find.byKey(const Key('metadata_title_input_b')),
            matching: find.byType(EditableText),
          ),
        );
        expect(editableA.controller.text, 'A v2');
        expect(editableB.controller.text, 'B v2');
      },
    );

    testWidgets(
      'S2-M2: single-row re-run preserves staged cancelled proposals for other items',
      (tester) async {
        addTearDown(tester.view.reset);
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1000.0, 1400.0);
        final items = <MetadataProbeItem>[
          _makeItem('s1', relativePath: 'FolderA/s1.flac', rawTitle: 'Raw 1'),
          _makeItem('s2', relativePath: 'FolderB/s2.flac', rawTitle: 'Raw 2'),
        ];
        var callCount = 0;
        final c2 = Completer<List<ParsedMetadataProposal>>();

        await tester.pumpWidget(
          _wrapTestApp(
            width: 1000.0,
            height: 1400.0,
            child: MetadataParserView(
              items: items,
              groupByTopLevelFolder: true,
              customParserExecutor: (batch, ct) async {
                callCount++;
                if (callCount == 1) {
                  return <ParsedMetadataProposal>[
                    ParsedMetadataProposal(
                      itemId: batch.first.itemId,
                      title: 'Staged 1',
                      artists: const <ProposedArtistCredit>[],
                    ),
                  ];
                }
                if (callCount == 2) {
                  return c2.future;
                }
                return <ParsedMetadataProposal>[
                  ParsedMetadataProposal(
                    itemId: batch.first.itemId,
                    title: 'Single Rerun 2',
                    artists: const <ProposedArtistCredit>[],
                  ),
                ];
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(
          find.byKey(const Key('metadata_parser_cancel_button')).first,
        );
        c2.completeError(const LlmRequestCancelledException());
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('metadata_parser_apply_partial_button')).first,
          findsOneWidget,
        );

        // Re-run s2 individually: staged proposal for s1 must remain intact.
        final rerunS2 = find.byKey(const Key('metadata_rerun_row_s2')).first;
        await tester.ensureVisible(rerunS2);
        await tester.pumpAndSettle();
        await tester.tap(rerunS2);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('metadata_parser_apply_partial_button')).first,
          findsOneWidget,
        );
        expect(find.textContaining('Apply Completed (1)'), findsOneWidget);
      },
    );

    testWidgets(
      'S2-M3: error sanitizer scrubs gsk_ tokens, JSON x-api-key, Bearer: header, and truncates safely around UTF-16 surrogates',
      (tester) async {
        final item = _makeItem('s3');
        final emojiPrefix = '🎵' * 158;
        final longEmojiError = '$emojiPrefix🎵 tail';

        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              customParserExecutor: (batch, ct) async {
                throw StateError(
                  'gsk_groqSecretKey12345; {"x-api-key":"json_x_secret"}; '
                  '{"x-goog-api-key":"json_g_secret"}; Authorization: Bearer: colon_tok_99',
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('metadata_rerun_row_s3')).first);
        await tester.pumpAndSettle();

        expect(find.textContaining('gsk_groqSecretKey12345'), findsNothing);
        expect(find.textContaining('json_x_secret'), findsNothing);
        expect(find.textContaining('json_g_secret'), findsNothing);
        expect(find.textContaining('colon_tok_99'), findsNothing);
        expect(find.textContaining('[REDACTED]'), findsOneWidget);

        // Verify UTF-16 surrogate-safe truncation produces no unpaired high surrogate.
        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              customParserExecutor: (batch, ct) async {
                throw StateError(longEmojiError);
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('metadata_rerun_row_s3')).first);
        await tester.pumpAndSettle();

        final errText = tester
            .widget<Text>(
              find.byKey(const Key('metadata_parser_error_message')),
            )
            .data!;
        expect(errText.endsWith('...'), isTrue);
        final prefixBeforeDots = errText.substring(0, errText.length - 3);
        final lastUnit = prefixBeforeDots.codeUnitAt(
          prefixBeforeDots.length - 1,
        );
        expect(lastUnit >= 0xD800 && lastUnit <= 0xDBFF, isFalse);
      },
    );
  });

  group('MetadataParserView — Round 3 Audit Regressions', () {
    testWidgets(
      'R3-H1: swapping customParserExecutor mid-flight cancels active run and does not invoke new executor',
      (tester) async {
        final item = _makeItem('swap-exec-1');
        final keyCompleter = Completer<String?>();
        final store = _DelayedSecretStore(onRead: (_) => keyCompleter.future);
        final settingsCtrl = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4o-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: store,
        );
        addTearDown(settingsCtrl.dispose);
        var swappedExecCalls = 0;

        Widget buildView(ParserBatchExecutor<ParsedMetadataProposal>? exec) =>
            _wrapTestApp(
              child: MetadataParserView(
                items: <MetadataProbeItem>[item],
                aiSettingsController: settingsCtrl,
                customParserExecutor: exec,
              ),
            );

        await tester.pumpWidget(buildView(null));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();
        expect(store.readSlots, isNotEmpty);

        // Swap in a customParserExecutor while readApiKey is pending.
        await tester.pumpWidget(
          buildView((batch, ct) async {
            swappedExecCalls++;
            return const <ParsedMetadataProposal>[];
          }),
        );
        await tester.pump();

        keyCompleter.complete('sk-old-key');
        await tester.pumpAndSettle();

        expect(swappedExecCalls, 0);
      },
    );

    testWidgets(
      'R3-H2: error banner at 450px with TextScaler.linear(2.0) and Open AI Settings stacks cleanly with zero overflow',
      (tester) async {
        addTearDown(tester.view.reset);
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(450.0, 2000.0);

        final item = _makeItem('err-450');
        await tester.pumpWidget(
          _wrapTestApp(
            width: 450.0,
            height: 2000.0,
            textScale: 2.0,
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              onOpenAiSettings: () {},
              customParserExecutor: (batch, ct) async {
                throw StateError(
                  'Upstream metadata service returned HTTP 503 Service Unavailable',
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final rerunErrBtn = find
            .byKey(const Key('metadata_rerun_row_err-450'))
            .first;
        await tester.ensureVisible(rerunErrBtn);
        await tester.pumpAndSettle();
        await tester.tap(rerunErrBtn);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('metadata_parser_error_banner')),
          findsOneWidget,
        );
        final msgSize = tester.getSize(
          find.byKey(const Key('metadata_parser_error_message')),
        );
        expect(
          msgSize.width,
          greaterThan(250.0),
          reason:
              'Error banner should switch to stacked layout at 450px@2.0x so message is not crushed',
        );
      },
    );

    testWidgets(
      'R3-M1: deferred controller sync still updates display controller when item becomes locked before microtask',
      (tester) async {
        final itemV1 = _makeItem('lock-sync', rawTitle: 'Old Title');
        final itemV2 = _makeItem('lock-sync', rawTitle: 'Updated Title');

        Widget buildView(MetadataProbeItem item, Set<String> locked) =>
            _wrapTestApp(
              child: MetadataParserView(
                items: <MetadataProbeItem>[item],
                lockedItemIds: locked,
              ),
            );

        await tester.pumpWidget(buildView(itemV1, const <String>{}));
        await tester.pumpAndSettle();

        // Update metadata while unlocked, then immediately lock before microtask runs.
        await tester.pumpWidget(buildView(itemV2, const <String>{}));
        await tester.pumpWidget(buildView(itemV2, const <String>{'lock-sync'}));
        await tester.pumpAndSettle();

        final editable = tester.widget<EditableText>(
          find.descendant(
            of: find.byKey(const Key('metadata_title_input_lock-sync')),
            matching: find.byType(EditableText),
          ),
        );
        expect(editable.controller.text, 'Updated Title');
      },
    );

    testWidgets(
      'R3-M2: error sanitizer scrubs ya29 OAuth, bare JWT, Cookie headers, apikey/client_secret/password query params, JSON secret/token, and Bearer: without space',
      (tester) async {
        final item = _makeItem('sec-r3');
        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              customParserExecutor: (batch, ct) async {
                throw StateError(
                  'ya29.a0AfH6SMBx1234567890; '
                  'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjMifQ.sigSecret99; '
                  'Cookie: session=cookieSecret99; '
                  'https://api.example/v1?apikey=qApi99&client_secret=qClient99&password=qPass99; '
                  '{"secret":"jsonSec99","token":"jsonTok99"}; '
                  'Bearer:nospaceTok99',
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_rerun_row_sec-r3')).first,
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('a0AfH6SMBx1234567890'), findsNothing);
        expect(find.textContaining('sigSecret99'), findsNothing);
        expect(find.textContaining('cookieSecret99'), findsNothing);
        expect(find.textContaining('qApi99'), findsNothing);
        expect(find.textContaining('qClient99'), findsNothing);
        expect(find.textContaining('qPass99'), findsNothing);
        expect(find.textContaining('jsonSec99'), findsNothing);
        expect(find.textContaining('jsonTok99'), findsNothing);
        expect(find.textContaining('nospaceTok99'), findsNothing);
        expect(find.textContaining('[REDACTED]'), findsOneWidget);
      },
    );

    testWidgets(
      'R3-M3: updating probeItem metadata prunes stale pending cancelled proposals for that itemId',
      (tester) async {
        final item1V1 = _makeItem(
          'p1',
          relativePath: 'FolderA/p1.flac',
          rawTitle: 'Old Track 1',
        );
        final item1V2 = _makeItem(
          'p1',
          relativePath: 'FolderA/p1.flac',
          rawTitle: 'Replaced Track 1',
        );
        final item2 = _makeItem(
          'p2',
          relativePath: 'FolderB/p2.flac',
          rawTitle: 'Track 2',
        );
        var callCount = 0;
        final c2 = Completer<List<ParsedMetadataProposal>>();

        Widget buildView(List<MetadataProbeItem> items) => _wrapTestApp(
          child: MetadataParserView(
            items: items,
            groupByTopLevelFolder: true,
            customParserExecutor: (batch, ct) async {
              callCount++;
              if (callCount == 1) {
                return <ParsedMetadataProposal>[
                  ParsedMetadataProposal(
                    itemId: batch.first.itemId,
                    title: 'Stale AI Title',
                    artists: const <ProposedArtistCredit>[],
                  ),
                ];
              }
              return c2.future;
            },
          ),
        );

        await tester.pumpWidget(buildView(<MetadataProbeItem>[item1V1, item2]));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(
          find.byKey(const Key('metadata_parser_cancel_button')).first,
        );
        c2.completeError(const LlmRequestCancelledException());
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('metadata_parser_apply_partial_button')).first,
          findsOneWidget,
        );

        // Replace probeItem metadata for p1 -> stale pending proposal must be pruned.
        await tester.pumpWidget(buildView(<MetadataProbeItem>[item1V2, item2]));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('metadata_parser_apply_partial_button')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'R3-M4: selecting a custom providerId=local profile preserves local fallback endpoint without key error',
      (tester) async {
        addTearDown(tester.view.reset);
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1200.0, 800.0);

        final item = _makeItem('loc-1');
        final registry = ModelCostRegistry(
          customProfiles: const <ModelCostProfile>[
            ModelCostProfile(
              providerId: 'local',
              modelId: 'my-local-gguf',
              displayName: 'Local — My GGUF',
              isLocal: true,
              isCustom: true,
            ),
          ],
        );
        final settingsCtrl = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.ollama,
              baseUrl: 'http://localhost:11434/v1',
              modelId: 'qwen2.5:7b',
              secretSlot: '',
            ),
          ),
          costRegistry: registry,
          secretStore: InMemorySecretStore(),
        );
        addTearDown(settingsCtrl.dispose);
        final stubService = _StubLlmMetadataParserService(
          onParse: (batch, config, apiKey, ct) async =>
              const <ParsedMetadataProposal>[],
        );
        addTearDown(stubService.dispose);

        await tester.pumpWidget(
          _wrapTestApp(
            width: 1200.0,
            height: 800.0,
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              aiSettingsController: settingsCtrl,
              parserService: stubService,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          registry.allProfiles.any((p) => p.displayName == 'Local — My GGUF'),
          isTrue,
        );
        await tester.tap(
          find.byKey(const Key('metadata_parser_model_select')).first,
        );
        await tester.pumpAndSettle();
        final localOption = find.text('Local — My GGUF');
        final dropdownList = find.byWidgetPredicate(
          (w) =>
              w is ListView && w.key != const Key('metadata_parser_diff_list'),
        );
        final dropdownScrollable = find
            .descendant(of: dropdownList, matching: find.byType(Scrollable))
            .first;
        await tester.scrollUntilVisible(
          localOption,
          150.0,
          scrollable: dropdownScrollable,
        );
        await tester.pumpAndSettle();
        await tester.tap(localOption.last);
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('metadata_parser_error_banner')),
          findsNothing,
        );
        expect(stubService.seenParserConfigs, isNotEmpty);
        expect(
          stubService.seenParserConfigs.first.provider,
          LlmProviderType.ollama,
        );
        expect(
          stubService.seenParserConfigs.first.baseUrl,
          'http://localhost:11434/v1',
        );
        expect(stubService.seenParserConfigs.first.modelId, 'my-local-gguf');
      },
    );

    testWidgets(
      'R3-M5: removing an earlier row preserves keyboard focus on subsequent row',
      (tester) async {
        final itemA = _makeItem('row-a', rawTitle: 'Track A');
        final itemB = _makeItem('row-b', rawTitle: 'Track B');

        Widget buildView(List<MetadataProbeItem> items) => _wrapTestApp(
          height: 1000.0,
          child: MetadataParserView(items: items, groupByTopLevelFolder: false),
        );

        await tester.pumpWidget(buildView(<MetadataProbeItem>[itemA, itemB]));
        await tester.pumpAndSettle();

        final titleB = find.byKey(const Key('metadata_title_input_row-b'));
        await tester.tap(titleB.first);
        await tester.pump();

        final editableBBefore = tester.widget<EditableText>(
          find.descendant(of: titleB, matching: find.byType(EditableText)),
        );
        expect(editableBBefore.focusNode.hasFocus, isTrue);

        // Remove row-a; row-b shifts from index 1 to index 0 and must keep focus.
        await tester.pumpWidget(buildView(<MetadataProbeItem>[itemB]));
        await tester.pumpAndSettle();

        final editableBAfter = tester.widget<EditableText>(
          find.descendant(of: titleB, matching: find.byType(EditableText)),
        );
        expect(editableBAfter.focusNode.hasFocus, isTrue);
      },
    );

    testWidgets(
      'R3-M6 & R3-L3 & R3-L5: alias text toggles checkbox, Add artist has semantics label, and Group by Top-Level Folder label toggles switch',
      (tester) async {
        final item = _makeItem('ui-ux-1');
        final draft = MetadataProposalDraft(
          probeItem: item,
          gateResult: const DeterministicMetadataGate().evaluate(item),
          title: 'Track',
          artists: const <ProposedArtistCredit>[
            ProposedArtistCredit(
              name: 'Canonical Name',
              role: ArtistCreditRole.main,
            ),
          ],
          aliasApprovals: <AliasApprovalItem>[
            AliasApprovalItem(
              aliasName: 'Alias Short',
              canonicalArtistName: 'Canonical Name',
              note: 'romanized',
              approved: false,
            ),
          ],
        );
        final latest = <MetadataProposalDraft>[];
        bool? latestGrouped;

        final semanticsHandle = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            _wrapTestApp(
              height: 1000.0,
              child: MetadataParserView(
                items: <MetadataProbeItem>[item],
                initialDrafts: <String, MetadataProposalDraft>{
                  'ui-ux-1': draft,
                },
                onDraftsChanged: (d) {
                  latest
                    ..clear()
                    ..addAll(d);
                },
                onGroupByTopLevelFolderChanged: (v) => latestGrouped = v,
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Tapping alias label text toggles approval.
          final aliasText = find.textContaining('Record "Alias Short"');
          await tester.tap(aliasText);
          await tester.pump();
          expect(latest.single.aliasApprovals.single.approved, isTrue);

          // Add artist input retains persistent semantics label even when non-empty.
          final addInput = find.byKey(
            const Key('metadata_add_artist_input_ui-ux-1'),
          );
          await tester.enterText(addInput, 'Some Artist');
          await tester.pump();
          expect(find.bySemanticsLabel(RegExp('Add artist')), findsOneWidget);

          // Tapping 'Group by Top-Level Folder' text toggles switch.
          await tester.tap(find.text('Group by Top-Level Folder'));
          await tester.pump();
          expect(latestGrouped, isFalse);
        } finally {
          semanticsHandle.dispose();
        }
      },
    );

    testWidgets(
      'R3-L1: libraryContext update refreshes gateResult on manually-edited rows without overwriting user edits',
      (tester) async {
        final item = _makeItem(
          'gate-1',
          rawTitle: 'Raw Song',
          rawArtist: 'Band X',
        );
        final latest = <MetadataProposalDraft>[];

        Widget buildView(KnownLibraryContext ctx) => _wrapTestApp(
          child: MetadataParserView(
            items: <MetadataProbeItem>[item],
            libraryContext: ctx,
            onDraftsChanged: (d) {
              latest
                ..clear()
                ..addAll(d);
            },
            customParserExecutor: (batch, ct) async =>
                const <ParsedMetadataProposal>[],
          ),
        );

        await tester.pumpWidget(buildView(KnownLibraryContext.empty));
        await tester.pumpAndSettle();
        expect(find.text('Parse with AI (1)'), findsOneWidget);

        // Manually edit title.
        await tester.enterText(
          find.byKey(const Key('metadata_title_input_gate-1')),
          'Custom Manual Title',
        );
        await tester.pump();

        // Now add 'Band X' to libraryContext; gateResult should become clean.
        await tester.pumpWidget(
          buildView(KnownLibraryContext(artistNames: const <String>['Band X'])),
        );
        await tester.pumpAndSettle();

        expect(find.text('Parse with AI (0)'), findsOneWidget);
        expect(latest.single.title, 'Custom Manual Title');
        expect(latest.single.isManuallyEdited, isTrue);
      },
    );

    testWidgets(
      'S2-R3-M1: long itemStatusLabels in _buildRawPane do not overflow at 280px with TextScaler.linear(2.0)',
      (tester) async {
        addTearDown(tester.view.reset);
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(280.0, 1400.0);

        final item = _makeItem('status-overflow', rawTitle: 'Track');
        await tester.pumpWidget(
          _wrapTestApp(
            width: 280.0,
            height: 1400.0,
            textScale: 2.0,
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              itemStatusLabels: const <String, String>{
                'status-overflow': 'Needs Manual Verification Before Import',
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.text('Needs Manual Verification Before Import'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'S3-M1: URL userinfo redaction avoids quadratic backtracking and still scrubs valid userinfo',
      (tester) async {
        final item = _makeItem('redos-1', rawArtist: 'Artist A feat. Artist B');
        final pathological = "https://${'a:' * 4000}no-at-sign";
        var callCount = 0;

        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              customParserExecutor: (batch, ct) async {
                callCount++;
                if (callCount == 1) {
                  throw Exception(pathological);
                }
                throw Exception(
                  'Failed at https://alice:s3cr3t@api.example.com/v1',
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final sw = Stopwatch()..start();
        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pumpAndSettle();
        sw.stop();

        expect(sw.elapsedMilliseconds, lessThan(500));
        expect(
          find.byKey(const Key('metadata_parser_error_message')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pumpAndSettle();
        final errText = tester
            .widget<Text>(
              find.byKey(const Key('metadata_parser_error_message')),
            )
            .data!;
        expect(errText, contains('https://[REDACTED]@api.example.com/v1'));
        expect(errText, isNot(contains('s3cr3t')));
      },
    );

    testWidgets(
      'S3-L1: _runAiPipeline captures commonRoot pre-await so mid-flight updates stay consistent',
      (tester) async {
        final keyCompleter = Completer<String?>();
        final secretStore = _DelayedSecretStore(
          onRead: (_) => keyCompleter.future,
        );
        final settingsCtrl = AiAssistantSettingsController(
          secretStore: secretStore,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4o-mini',
              secretSlot: 'parser_api_key',
              pricingProviderId: 'openai',
            ),
            triageEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.ollama,
              baseUrl: 'http://localhost:11434',
              modelId: 'qwen2.5:7b',
              secretSlot: '',
            ),
            triageEnabled: false,
          ),
        );
        addTearDown(settingsCtrl.dispose);

        final stubService = _StubLlmMetadataParserService(
          onParse: (batch, config, apiKey, ct) async =>
              <ParsedMetadataProposal>[
                ParsedMetadataProposal(
                  itemId: batch.single.itemId,
                  title: 'Parsed',
                  artists: const <ProposedArtistCredit>[
                    ProposedArtistCredit(name: 'Artist A'),
                  ],
                  album: 'Album',
                  confidence: 0.95,
                ),
              ],
        );
        addTearDown(stubService.dispose);

        final item = _makeItem('root-1', rawArtist: 'Artist A feat. Artist B');

        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              commonRoot: '/root-a',
              aiSettingsController: settingsCtrl,
              parserService: stubService,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();

        // Update commonRoot while readApiKey is still pending.
        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              commonRoot: '/root-b',
              aiSettingsController: settingsCtrl,
              parserService: stubService,
            ),
          ),
        );
        await tester.pump();

        keyCompleter.complete('sk-test-key');
        await tester.pumpAndSettle();

        expect(stubService.seenParserCommonRoots, <String?>['/root-a']);
      },
    );

    testWidgets(
      'S3-M2 & S3-L3: clickable labels exclude competing tap semantics and dim when disabled',
      (tester) async {
        final item = _makeItem('sem-1', rawArtist: 'Artist A');
        final initialDraft = MetadataProposalDraft(
          probeItem: item,
          gateResult: const DeterministicMetadataGate().evaluate(item),
          title: 'Track 1',
          artists: const <ProposedArtistCredit>[
            ProposedArtistCredit(name: 'Artist A'),
          ],
          album: 'Album',
          aliasApprovals: <AliasApprovalItem>[
            AliasApprovalItem(
              aliasName: 'A1',
              canonicalArtistName: 'Artist A',
              approved: false,
            ),
          ],
        );

        await tester.pumpWidget(
          _wrapTestApp(
            themeMode: ThemeMode.dark,
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              initialDrafts: <String, MetadataProposalDraft>{
                item.itemId: initialDraft,
              },
              isImporting: true,
              lockedItemIds: const <String>{'sem-1'},
            ),
          ),
        );
        await tester.pumpAndSettle();

        final tokens = LyraThemeTokens.dark();

        // Group by Top-Level Folder label GestureDetector excludes semantics and dims text.
        final groupTextFinder = find.text('Group by Top-Level Folder');
        final groupGesture = tester.widget<GestureDetector>(
          find
              .ancestor(
                of: groupTextFinder,
                matching: find.byType(GestureDetector),
              )
              .first,
        );
        expect(groupGesture.excludeFromSemantics, isTrue);
        expect(
          tester.widget<Text>(groupTextFinder).style?.color,
          tokens.textMuted,
        );

        // Detected Aliases label GestureDetector excludes semantics and dims text when locked.
        final aliasTextFinder = find.text('Record "A1" → "Artist A"');
        final aliasGesture = tester.widget<GestureDetector>(
          find
              .ancestor(
                of: aliasTextFinder,
                matching: find.byType(GestureDetector),
              )
              .first,
        );
        expect(aliasGesture.excludeFromSemantics, isTrue);
        expect(
          tester.widget<Text>(aliasTextFinder).style?.color,
          tokens.textMuted,
        );
      },
    );

    testWidgets(
      'S3-L4: _ArtistRoleChip uses stable normalized-name keys across removals',
      (tester) async {
        final item = _makeItem(
          'chip-key',
          rawArtist: 'Artist A feat. Artist B',
        );
        final initialDraft = MetadataProposalDraft(
          probeItem: item,
          gateResult: const DeterministicMetadataGate().evaluate(item),
          title: 'Track 1',
          artists: const <ProposedArtistCredit>[
            ProposedArtistCredit(name: 'Artist A', role: ArtistCreditRole.main),
            ProposedArtistCredit(
              name: 'Artist B',
              role: ArtistCreditRole.featured,
            ),
          ],
          album: 'Album',
        );

        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              initialDrafts: <String, MetadataProposalDraft>{
                item.itemId: initialDraft,
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final chipAFinder = find.byKey(
          const Key('metadata_artist_chip_chip-key_artist a'),
        );
        final chipBFinder = find.byKey(
          const Key('metadata_artist_chip_chip-key_artist b'),
        );
        expect(chipAFinder, findsOneWidget);
        expect(chipBFinder, findsOneWidget);

        // Remove Artist A via its close button and ensure Artist B keeps its stable key.
        final removeABtn = find.descendant(
          of: chipAFinder,
          matching: find.bySemanticsLabel('Remove Artist A'),
        );
        await tester.tap(removeABtn);
        await tester.pumpAndSettle();

        expect(chipAFinder, findsNothing);
        expect(chipBFinder, findsOneWidget);
      },
    );

    testWidgets(
      'S4-M1 & S4-L1: sanitizer scrubs token-only URL userinfo and JSON secrets with escaped quotes',
      (tester) async {
        final item = _makeItem('sec-s4', rawArtist: 'Artist A feat. Artist B');
        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              customParserExecutor: (batch, ct) async {
                throw Exception(
                  r'Proxy https://ghp_secretToken99@proxy.internal/v1 body {"api_key":"part1\"part2"}',
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pumpAndSettle();

        final errText = tester
            .widget<Text>(
              find.byKey(const Key('metadata_parser_error_message')),
            )
            .data!;
        expect(errText, contains('https://[REDACTED]@proxy.internal/v1'));
        expect(errText, isNot(contains('ghp_secretToken99')));
        expect(errText, contains('"api_key":"[REDACTED]"'));
        expect(errText, isNot(contains('part2')));
      },
    );

    testWidgets(
      'S4-L2: _runAiPipeline captures libraryContext pre-await across mid-flight updates',
      (tester) async {
        final keyCompleter = Completer<String?>();
        final secretStore = _DelayedSecretStore(
          onRead: (_) => keyCompleter.future,
        );
        final settingsCtrl = AiAssistantSettingsController(
          secretStore: secretStore,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4o-mini',
              secretSlot: 'parser_api_key',
              pricingProviderId: 'openai',
            ),
            triageEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.ollama,
              baseUrl: 'http://localhost:11434',
              modelId: 'qwen2.5:7b',
              secretSlot: '',
            ),
            triageEnabled: false,
          ),
        );
        addTearDown(settingsCtrl.dispose);

        final stubService = _StubLlmMetadataParserService(
          onParse: (batch, config, apiKey, ct) async =>
              <ParsedMetadataProposal>[
                ParsedMetadataProposal(
                  itemId: batch.single.itemId,
                  title: 'Parsed',
                  artists: const <ProposedArtistCredit>[
                    ProposedArtistCredit(name: 'Artist A'),
                  ],
                  album: 'Album',
                  confidence: 0.95,
                ),
              ],
        );
        addTearDown(stubService.dispose);

        final item = _makeItem('ctx-1', rawArtist: 'Artist A feat. Artist B');
        final ctxA = KnownLibraryContext(
          artistNames: const <String>['Artist A'],
        );
        final ctxB = KnownLibraryContext(
          artistNames: const <String>['Artist B'],
        );

        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              libraryContext: ctxA,
              aiSettingsController: settingsCtrl,
              parserService: stubService,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();

        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              libraryContext: ctxB,
              aiSettingsController: settingsCtrl,
              parserService: stubService,
            ),
          ),
        );
        await tester.pump();

        keyCompleter.complete('sk-test-key');
        await tester.pumpAndSettle();

        expect(stubService.seenParserLibraryContexts.single, same(ctxA));
      },
    );

    testWidgets(
      'S4-M2 & S4-M3 & S4-M4 & S4-L3 & S4-L4: banner overflow at 640px@2.0x, WCAG AA text colors, tooltip semantics, and group header count ellipsis',
      (tester) async {
        addTearDown(tester.view.reset);
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(640.0, 1400.0);

        final item = _makeItem(
          'ui-s4',
          rawArtist: 'Artist A feat. Artist B',
          relativePath: 'VeryLongTopLevelFolderNameForOverflowCheck/track.flac',
        );

        await tester.pumpWidget(
          _wrapTestApp(
            width: 640.0,
            height: 1400.0,
            textScale: 2.0,
            themeMode: ThemeMode.light,
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              groupByTopLevelFolder: true,
              onOpenAiSettings: () {},
              onRemoveItem: (_) {},
              customParserExecutor: (batch, ct) async {
                throw Exception('Server returned an unexpected error');
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);

        final lightTokens = LyraThemeTokens.light();
        // Error banner message uses high-contrast tokens.text in light mode.
        final errWidget = tester.widget<Text>(
          find.byKey(const Key('metadata_parser_error_message')),
        );
        expect(errWidget.style?.color, lightTokens.text);

        // Row action tooltips set excludeFromSemantics: true.
        for (final key in const <Key>[
          Key('metadata_rerun_row_ui-s4'),
          Key('metadata_revert_row_ui-s4'),
          Key('metadata_remove_row_ui-s4'),
        ]) {
          final tt = tester.widget<LyraTooltip>(
            find
                .ancestor(
                  of: find.byKey(key).first,
                  matching: find.byType(LyraTooltip),
                )
                .first,
          );
          expect(tt.excludeFromSemantics, isTrue);
        }
      },
    );

    testWidgets(
      'S5-H1 & S5-M1 & S5-L1: preview strip meets WCAG AA contrast, 450px error banner has zero overflow, and double-escaped JSON secrets are scrubbed',
      (tester) async {
        addTearDown(tester.view.reset);
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(450.0, 1400.0);

        final item = _makeItem('s5-1', rawArtist: 'Artist A feat. Artist B');
        await tester.pumpWidget(
          _wrapTestApp(
            width: 450.0,
            height: 1400.0,
            themeMode: ThemeMode.dark,
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              onOpenAiSettings: () {},
              customParserExecutor: (batch, ct) async {
                throw Exception(
                  r'RPC wrapped {\"password\":\"part1\\\"hunter2\",\"x-api-key\":\"a\\\\custom_secret_val\"}',
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final errText = tester
            .widget<Text>(
              find.byKey(const Key('metadata_parser_error_message')),
            )
            .data!;
        expect(errText, isNot(contains('hunter2')));
        expect(errText, isNot(contains('custom_secret_val')));
        expect(errText, contains('[REDACTED]'));

        // Preview strip label span uses tokens.secondaryForeground on surfaceElevated.
        final darkTokens = LyraThemeTokens.dark();
        final richTexts = tester.widgetList<Text>(find.byType(Text));
        final parserMetric = richTexts.firstWhere(
          (t) =>
              t.textSpan is TextSpan &&
              (t.textSpan! as TextSpan).toPlainText().startsWith('Parser: '),
        );
        final labelSpan =
            ((parserMetric.textSpan! as TextSpan).children!.first) as TextSpan;
        expect(labelSpan.style?.color, darkTokens.secondaryForeground);
      },
    );
  });

  group('MetadataParserView — Round 6 Audit Regressions', () {
    testWidgets(
      'R6-M1: in-place probeItem metadata replacement cancels single-row run and fences stale batch proposals',
      (tester) async {
        final itemOld = _makeItem('x', rawTitle: 'Old Track');
        final itemNew = _makeItem('x', rawTitle: 'Updated Track');
        final singleCompleter = Completer<List<ParsedMetadataProposal>>();
        CancellationToken? singleToken;
        final latest = <MetadataProposalDraft>[];

        Widget buildView(
          MetadataProbeItem item,
          ParserBatchExecutor<ParsedMetadataProposal> exec,
        ) => _wrapTestApp(
          child: MetadataParserView(
            items: <MetadataProbeItem>[item],
            onDraftsChanged: (d) {
              latest
                ..clear()
                ..addAll(d);
            },
            customParserExecutor: exec,
          ),
        );

        Future<List<ParsedMetadataProposal>> singleExec(
          List<MetadataProbeItem> batch,
          CancellationToken ct,
        ) {
          singleToken = ct;
          return singleCompleter.future;
        }

        await tester.pumpWidget(buildView(itemOld, singleExec));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('metadata_rerun_row_x')).first);
        await tester.pump();
        expect(singleToken!.isCancelled, isFalse);

        // Replace probeItem in-place (same itemId, same executor instance).
        await tester.pumpWidget(buildView(itemNew, singleExec));
        await tester.pump();
        expect(singleToken!.isCancelled, isTrue);

        singleCompleter.complete(<ParsedMetadataProposal>[
          const ParsedMetadataProposal(
            itemId: 'x',
            title: 'Stale Single AI Title',
            artists: <ProposedArtistCredit>[],
          ),
        ]);
        await tester.pumpAndSettle();
        expect(latest.single.title, 'Updated Track');
        expect(latest.single.isFromAi, isFalse);

        // Now verify batch run fences in-place metadata replacement too.
        final batchCompleter = Completer<List<ParsedMetadataProposal>>();
        Future<List<ParsedMetadataProposal>> batchExec(
          List<MetadataProbeItem> batch,
          CancellationToken ct,
        ) => batchCompleter.future;
        final itemV1 = _makeItem('b1', rawTitle: 'Batch Old');
        final itemV2 = _makeItem('b1', rawTitle: 'Batch Updated');
        await tester.pumpWidget(buildView(itemV1, batchExec));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();

        // Replace probeItem in-place while batch is still in flight (same executor).
        await tester.pumpWidget(buildView(itemV2, batchExec));
        await tester.pump();

        batchCompleter.complete(<ParsedMetadataProposal>[
          const ParsedMetadataProposal(
            itemId: 'b1',
            title: 'Stale Batch AI Title',
            artists: <ProposedArtistCredit>[],
          ),
        ]);
        await tester.pumpAndSettle();
        expect(latest.single.title, 'Batch Updated');
        expect(latest.single.isFromAi, isFalse);
      },
    );

    testWidgets(
      'R6-M2: error sanitizer scrubs hyphenated query params, Digest auth, single-quoted/unquoted map secrets, and underscore-prefixed keys',
      (tester) async {
        final item = _makeItem('sec-r6');
        final cases = <List<String>>[
          <String>[
            'GET https://api.example/v1?api-key=leak_hyphen_123&refresh_token=leak_rt_456',
            'leak_hyphen_123',
            'leak_rt_456',
          ],
          <String>[
            'Authorization: Digest username="alice", response="deadbeef_leak"',
            'deadbeef_leak',
          ],
          <String>[
            '{api_key: leak_map_789, token: leak_tok_012}',
            'leak_map_789',
            'leak_tok_012',
          ],
          <String>["{'api_key': 'leak_sq_345'}", 'leak_sq_345'],
          <String>['env_sk-leak1234567890abcdef', 'leak1234567890abcdef'],
        ];

        for (final entry in cases) {
          final rawError = entry.first;
          final leaks = entry.sublist(1);
          await tester.pumpWidget(
            _wrapTestApp(
              child: MetadataParserView(
                items: <MetadataProbeItem>[item],
                customParserExecutor: (batch, ct) async {
                  throw StateError(rawError);
                },
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(
            find.byKey(const Key('metadata_rerun_row_sec-r6')).first,
          );
          await tester.pumpAndSettle();

          final errText = tester
              .widget<Text>(
                find.byKey(const Key('metadata_parser_error_message')),
              )
              .data!;
          expect(errText, contains('[REDACTED]'), reason: 'Input: $rawError');
          for (final leak in leaks) {
            expect(errText, isNot(contains(leak)), reason: 'Input: $rawError');
          }
        }
      },
    );

    testWidgets(
      'R6-M3: per-row input semantic labels include track context across multi-row queues',
      (tester) async {
        final itemA = _makeItem('sem-a', rawTitle: 'Track Alpha');
        final itemB = _makeItem('sem-b', rawTitle: 'Track Beta');
        final semanticsHandle = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            _wrapTestApp(
              height: 1400.0,
              child: MetadataParserView(
                items: <MetadataProbeItem>[itemA, itemB],
                groupByTopLevelFolder: false,
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(
            find.bySemanticsLabel(RegExp('Title for Track Alpha')),
            findsOneWidget,
          );
          expect(
            find.bySemanticsLabel(RegExp('Add artist for Track Beta')),
            findsOneWidget,
          );
        } finally {
          semanticsHandle.dispose();
        }
      },
    );

    testWidgets(
      'R6-L1: rapid onParsingStateChanged swap cb1 -> cb2 -> cb1 before microtask flush does not emit spurious false to cb2',
      (tester) async {
        final item = _makeItem('swap-cb');
        final completer = Completer<List<ParsedMetadataProposal>>();
        final cb1Events = <bool>[];
        final cb2Events = <bool>[];
        final cbNotifier = ValueNotifier<ValueChanged<bool>>(cb1Events.add);
        addTearDown(cbNotifier.dispose);

        await tester.pumpWidget(
          _wrapTestApp(
            child: ValueListenableBuilder<ValueChanged<bool>>(
              valueListenable: cbNotifier,
              builder: (context, cb, _) => MetadataParserView(
                items: <MetadataProbeItem>[item],
                onParsingStateChanged: cb,
                customParserExecutor: (batch, ct) => completer.future,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();
        expect(cb1Events, <bool>[true]);

        // Trigger two synchronous didUpdateWidget rebuilds (cb1 -> cb2 -> cb1)
        // before microtasks flush.
        cbNotifier.value = cb2Events.add;
        tester.binding.buildOwner!.buildScope(tester.binding.rootElement!);
        cbNotifier.value = cb1Events.add;
        tester.binding.buildOwner!.buildScope(tester.binding.rootElement!);
        await tester.pump();

        expect(cb2Events, isEmpty);

        completer.complete(const <ParsedMetadataProposal>[]);
        await tester.pumpAndSettle();
        expect(cb2Events, isEmpty);
        expect(cb1Events.last, isFalse);
      },
    );

    testWidgets(
      'R6-L2 & R6-L3: NUL-byte paste strips NUL from controller text and initialDrafts trackNumber <= 0 renders empty',
      (tester) async {
        final item = _makeItem('norm-1', rawTitle: 'Original');
        final badDraft = MetadataProposalDraft(
          probeItem: item,
          gateResult: const DeterministicMetadataGate().evaluate(item),
          title: 'Original',
          trackNumber: 0,
          artists: const <ProposedArtistCredit>[],
        );
        final latest = <MetadataProposalDraft>[];

        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              initialDrafts: <String, MetadataProposalDraft>{
                'norm-1': badDraft,
              },
              onDraftsChanged: (d) {
                latest
                  ..clear()
                  ..addAll(d);
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final trackEditable = tester.widget<EditableText>(
          find.descendant(
            of: find.byKey(const Key('metadata_track_num_input_norm-1')),
            matching: find.byType(EditableText),
          ),
        );
        expect(trackEditable.controller.text, isEmpty);

        final titleField = find.byKey(const Key('metadata_title_input_norm-1'));
        await tester.enterText(titleField, 'Clean\x00Title');
        await tester.pump();

        final titleEditable = tester.widget<EditableText>(
          find.descendant(of: titleField, matching: find.byType(EditableText)),
        );
        expect(latest.single.title, 'CleanTitle');
        expect(titleEditable.controller.text, 'CleanTitle');
      },
    );

    testWidgets(
      'R6-L4: rebuilding with permuted KnownLibraryContext albums/works/aliases does not re-emit onDraftsChanged',
      (tester) async {
        final item = _makeItem('perm-1', rawArtist: 'Band A');
        var emitCount = 0;

        Widget buildView(KnownLibraryContext ctx) => _wrapTestApp(
          child: MetadataParserView(
            items: <MetadataProbeItem>[item],
            libraryContext: ctx,
            onDraftsChanged: (_) => emitCount++,
          ),
        );

        await tester.pumpWidget(
          buildView(
            KnownLibraryContext(
              artistNames: const <String>['Band A', 'Band B'],
              albums: const <String>['Album 1', 'Album 2'],
              works: const <String>['Work 1', 'Work 2'],
              aliasesByAlias: const <String, List<String>>{
                'BA': <String>['Band A', 'Band B'],
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        final afterMount = emitCount;

        await tester.pumpWidget(
          buildView(
            KnownLibraryContext(
              artistNames: const <String>['Band B', 'Band A'],
              albums: const <String>['Album 2', 'Album 1'],
              works: const <String>['Work 2', 'Work 1'],
              aliasesByAlias: const <String, List<String>>{
                'BA': <String>['Band B', 'Band A'],
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(emitCount, afterMount);
      },
    );

    testWidgets(
      'R6-L5 & R6-L6: custom local profile against cloud fallback reports Local runtime and budgetExhausted renders banner reason',
      (tester) async {
        addTearDown(tester.view.reset);
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1200.0, 800.0);

        final item = _makeItem('loc-cloud');
        final registry = ModelCostRegistry(
          customProfiles: const <ModelCostProfile>[
            ModelCostProfile(
              providerId: 'local',
              modelId: 'my-local-gguf',
              displayName: 'Local — My GGUF',
              isLocal: true,
              isCustom: true,
            ),
          ],
        );
        final secretStore = InMemorySecretStore();
        await secretStore.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-test');
        final settingsCtrl = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4o-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          costRegistry: registry,
          secretStore: secretStore,
        );
        addTearDown(settingsCtrl.dispose);
        final stubService = _StubLlmMetadataParserService();
        addTearDown(stubService.dispose);

        await tester.pumpWidget(
          _wrapTestApp(
            width: 1200.0,
            height: 800.0,
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              aiSettingsController: settingsCtrl,
              parserService: stubService,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_model_select')).first,
        );
        await tester.pumpAndSettle();
        final localOption = find.text('Local — My GGUF');
        final dropdownList = find.byWidgetPredicate(
          (w) =>
              w is ListView && w.key != const Key('metadata_parser_diff_list'),
        );
        final dropdownScrollable = find
            .descendant(of: dropdownList, matching: find.byType(Scrollable))
            .first;
        await tester.scrollUntilVisible(
          localOption,
          150.0,
          scrollable: dropdownScrollable,
        );
        await tester.pumpAndSettle();
        await tester.tap(localOption.last);
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pumpAndSettle();

        expect(stubService.parseCallCount, 0);
        final errText = tester
            .widget<Text>(
              find.byKey(const Key('metadata_parser_error_message')),
            )
            .data!;
        expect(errText, contains('Local runtime'));
        expect(errText, isNot(contains('OpenAI-Compatible API (local)')));

        // Verify budgetExhausted UI banner formatting.
        final budgetRouter = _FixedReportRouter(
          Future<TriageRoutingReport<ParsedMetadataProposal>>.value(
            const TriageRoutingReport<ParsedMetadataProposal>(
              parsedResults: <ParsedMetadataProposal>[],
              triagedCleanItemIds: <String>[],
              groupSummaries: <String, GroupRoutingSummary>{},
              totalTriageCalls: 0,
              totalParserCalls: 1,
              wasCancelled: false,
              estimatedSpentUsd: 0.50,
              budgetExhausted: true,
              budgetExhaustedReason: 'Cap reached',
              skippedDueToBudgetItemIds: <String>['loc-cloud'],
            ),
          ),
        );
        await tester.pumpWidget(
          _wrapTestApp(
            width: 1200.0,
            height: 800.0,
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              triageRouter: budgetRouter,
              customParserExecutor: (batch, ct) async =>
                  const <ParsedMetadataProposal>[],
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pumpAndSettle();

        final budgetMsg = tester
            .widget<Text>(
              find.byKey(const Key('metadata_parser_error_message')),
            )
            .data!;
        expect(
          budgetMsg,
          contains('Cap reached (1 track skipped due to budget limit)'),
        );
      },
    );

    testWidgets(
      'R6-S2-L1: swapping onParsingStateChanged from null to cbB then disposing before microtask flush does not emit unmatched false',
      (tester) async {
        final item = _makeItem('null-cb');
        final completer = Completer<List<ParsedMetadataProposal>>();
        final cbBEvents = <bool>[];
        final cbNotifier = ValueNotifier<ValueChanged<bool>?>(null);
        final mountedNotifier = ValueNotifier<bool>(true);
        addTearDown(cbNotifier.dispose);
        addTearDown(mountedNotifier.dispose);

        await tester.pumpWidget(
          _wrapTestApp(
            child: ValueListenableBuilder<bool>(
              valueListenable: mountedNotifier,
              builder: (context, isMounted, _) {
                if (!isMounted) return const SizedBox.shrink();
                return ValueListenableBuilder<ValueChanged<bool>?>(
                  valueListenable: cbNotifier,
                  builder: (context, cb, _) => MetadataParserView(
                    items: <MetadataProbeItem>[item],
                    onParsingStateChanged: cb,
                    customParserExecutor: (batch, ct) => completer.future,
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();

        // Synchronously swap null -> cbB, then synchronously dispose before microtask flushes.
        cbNotifier.value = cbBEvents.add;
        tester.binding.buildOwner!.buildScope(tester.binding.rootElement!);
        mountedNotifier.value = false;
        tester.binding.buildOwner!.buildScope(tester.binding.rootElement!);
        tester.binding.buildOwner!.finalizeTree();
        await tester.pumpAndSettle();

        expect(cbBEvents, isEmpty);
        completer.complete(const <ParsedMetadataProposal>[]);
      },
    );

    testWidgets(
      'R6-S2-M1 & R6-S2-L3: sanitizer scrubs escaped JSON with single-backslash escapes, trailing escaped backslash, backslash storm without ReDoS, and URL passwords containing @',
      (tester) async {
        final item = _makeItem('sec-s2');
        final backslashStorm = '${r'{\"api_key\":\"'}${'\\' * 120}!';
        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              customParserExecutor: (batch, ct) async {
                throw StateError(
                  r'RPC {\"api_key\":\"sec\tret_12345\",\"secret\":\"abc\u002fdef\",\"token\":\"tailval\\\\\"} '
                  'at https://user:p@ssword@api.example.com/v1 '
                  '$backslashStorm',
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final sw = Stopwatch()..start();
        await tester.tap(
          find.byKey(const Key('metadata_rerun_row_sec-s2')).first,
        );
        await tester.pumpAndSettle();
        sw.stop();

        final errText = tester
            .widget<Text>(
              find.byKey(const Key('metadata_parser_error_message')),
            )
            .data!;
        expect(sw.elapsedMilliseconds, lessThan(2000));
        expect(errText, contains('[REDACTED]'));
        expect(errText, isNot(contains('ret_12345')));
        expect(errText, isNot(contains('u002fdef')));
        expect(errText, isNot(contains('tailval')));
        expect(errText, isNot(contains('ssword')));
        expect(errText, contains('https://[REDACTED]@api.example.com/v1'));
      },
    );

    testWidgets(
      'R6-S2-L2: batch error summary counts only freshParsedResults after stale in-flight items are filtered',
      (tester) async {
        final item1V1 = _makeItem('st-1', rawTitle: 'Old 1');
        final item1V2 = _makeItem('st-1', rawTitle: 'New 1');
        final item2 = _makeItem('st-2', rawTitle: 'Track 2');
        final reportCompleter =
            Completer<TriageRoutingReport<ParsedMetadataProposal>>();
        final fixedRouter = _FixedReportRouter(reportCompleter.future);
        Future<List<ParsedMetadataProposal>> noopExec(
          List<MetadataProbeItem> batch,
          CancellationToken ct,
        ) async => const <ParsedMetadataProposal>[];

        Widget buildView(List<MetadataProbeItem> items) => _wrapTestApp(
          child: MetadataParserView(
            items: items,
            triageRouter: fixedRouter,
            customParserExecutor: noopExec,
          ),
        );

        await tester.pumpWidget(buildView(<MetadataProbeItem>[item1V1, item2]));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();

        // Replace item1 metadata in-place so st-1 becomes stale mid-flight.
        await tester.pumpWidget(buildView(<MetadataProbeItem>[item1V2, item2]));
        await tester.pump();

        reportCompleter.complete(
          const TriageRoutingReport<ParsedMetadataProposal>(
            parsedResults: <ParsedMetadataProposal>[
              ParsedMetadataProposal(
                itemId: 'st-1',
                title: 'Stale Title',
                artists: <ProposedArtistCredit>[],
              ),
            ],
            triagedCleanItemIds: <String>[],
            groupSummaries: <String, GroupRoutingSummary>{},
            totalTriageCalls: 0,
            totalParserCalls: 1,
            wasCancelled: false,
            estimatedSpentUsd: 0.01,
            failedItemIds: <String>['st-2'],
            errors: <String>['Timeout'],
          ),
        );
        await tester.pumpAndSettle();

        final errText = tester
            .widget<Text>(
              find.byKey(const Key('metadata_parser_error_message')),
            )
            .data!;
        expect(errText, isNot(contains('Parsed 1 track(s)')));
        expect(errText, contains('Timeout'));
      },
    );

    testWidgets(
      'inline onParsingStateChanged closure with setState parent does not flap or trigger infinite rebuild loop',
      (tester) async {
        final item = _makeItem('inline-cb');
        final completer = Completer<List<ParsedMetadataProposal>>();
        final events = <bool>[];
        var buildCount = 0;

        await tester.pumpWidget(
          _wrapTestApp(
            child: StatefulBuilder(
              builder: (context, setState) {
                buildCount++;
                return MetadataParserView(
                  items: <MetadataProbeItem>[item],
                  onParsingStateChanged: (parsing) {
                    events.add(parsing);
                    setState(() {});
                  },
                  customParserExecutor: (batch, ct) => completer.future,
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        final buildsBeforeRun = buildCount;

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }

        expect(events, <bool>[true]);
        expect(buildCount - buildsBeforeRun, lessThanOrEqualTo(2));

        completer.complete(const <ParsedMetadataProposal>[]);
        await tester.pumpAndSettle();
        expect(events, <bool>[true, false]);
      },
    );

    testWidgets(
      'detaching onParsingStateChanged to null mid-run notifies previous listener false exactly once',
      (tester) async {
        final item = _makeItem('detach-cb');
        final completer = Completer<List<ParsedMetadataProposal>>();
        final cbEvents = <bool>[];
        final cbNotifier = ValueNotifier<ValueChanged<bool>?>(cbEvents.add);
        addTearDown(cbNotifier.dispose);

        await tester.pumpWidget(
          _wrapTestApp(
            child: ValueListenableBuilder<ValueChanged<bool>?>(
              valueListenable: cbNotifier,
              builder: (context, cb, _) => MetadataParserView(
                items: <MetadataProbeItem>[item],
                onParsingStateChanged: cb,
                customParserExecutor: (batch, ct) => completer.future,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();
        expect(cbEvents, <bool>[true]);

        cbNotifier.value = null;
        await tester.pump();
        expect(cbEvents, <bool>[true, false]);

        completer.complete(const <ParsedMetadataProposal>[]);
        await tester.pumpAndSettle();
        expect(cbEvents, <bool>[true, false]);
      },
    );

    testWidgets(
      'artist chip action targets show pointer hover decoration when enabled and suppress it when locked',
      (tester) async {
        final item = _makeItem('hover-1', rawArtist: 'Solo Artist');
        final tokens = LyraThemeTokens.dark();

        Widget buildView({bool isImporting = false}) => _wrapTestApp(
          themeMode: ThemeMode.dark,
          child: MetadataParserView(
            items: <MetadataProbeItem>[item],
            isImporting: isImporting,
          ),
        );

        await tester.pumpWidget(buildView());
        await tester.pumpAndSettle();

        final chipFinder = find.byKey(
          const Key('metadata_artist_chip_hover-1_solo artist'),
        );
        final roleTextFinder = find.descendant(
          of: chipFinder,
          matching: find.text('Solo Artist'),
        );
        final removeIconFinder = find.descendant(
          of: chipFinder,
          matching: find.byIcon(LucideIcons.x),
        );

        int hoverCount() {
          final boxes = tester.widgetList<DecoratedBox>(
            find.descendant(
              of: chipFinder,
              matching: find.byType(DecoratedBox),
            ),
          );
          return boxes.where((box) {
            final dec = box.decoration;
            return dec is BoxDecoration &&
                dec.color == tokens.surfaceElevatedHover;
          }).length;
        }

        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await gesture.addPointer(location: Offset.zero);
        addTearDown(gesture.removePointer);
        await tester.pump();
        expect(hoverCount(), 0);

        await gesture.moveTo(tester.getCenter(roleTextFinder));
        await tester.pump();
        expect(hoverCount(), 1);

        // Moving to remove icon clears hover on role target (onExit) and
        // activates hover on remove target (onEnter) -> still exactly 1 target.
        await gesture.moveTo(tester.getCenter(removeIconFinder));
        await tester.pump();
        expect(hoverCount(), 1);

        // Exiting the chip while enabled clears hover decoration.
        await gesture.moveTo(Offset.zero);
        await tester.pump();
        expect(hoverCount(), 0);

        // Re-hover then lock via isImporting -> suppresses hover decoration.
        await gesture.moveTo(tester.getCenter(roleTextFinder));
        await tester.pump();
        expect(hoverCount(), 1);
        await tester.pumpWidget(buildView(isImporting: true));
        await tester.pump();
        expect(hoverCount(), 0);

        await gesture.moveTo(Offset.zero);
        await tester.pump();
      },
    );

    testWidgets(
      'per-row action buttons expose track-qualified semantic labels and Track # uses numeric keyboardType',
      (tester) async {
        final itemA = _makeItem('a11y-a', rawTitle: 'Track Alpha');
        final itemB = _makeItem('a11y-b', rawTitle: 'Track Beta');
        final completer = Completer<List<ParsedMetadataProposal>>();
        final semanticsHandle = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            _wrapTestApp(
              height: 1400.0,
              child: MetadataParserView(
                items: <MetadataProbeItem>[itemA, itemB],
                groupByTopLevelFolder: false,
                onRemoveItem: (_) {},
                customParserExecutor: (batch, ct) => completer.future,
              ),
            ),
          );
          await tester.pumpAndSettle();

          final trackEditable = tester.widget<EditableText>(
            find.descendant(
              of: find.byKey(const Key('metadata_track_num_input_a11y-a')),
              matching: find.byType(EditableText),
            ),
          );
          expect(trackEditable.keyboardType, TextInputType.number);

          expect(
            find.bySemanticsLabel(RegExp('Re-run AI parser for Track Alpha')),
            findsOneWidget,
          );
          expect(
            find.bySemanticsLabel(RegExp('Revert Track Alpha to raw tag')),
            findsOneWidget,
          );
          expect(
            find.bySemanticsLabel(
              RegExp('Remove Track Alpha from import queue'),
            ),
            findsOneWidget,
          );
          expect(
            find.bySemanticsLabel(RegExp('Add new artist to Track Beta')),
            findsOneWidget,
          );

          await tester.tap(
            find.byKey(const Key('metadata_rerun_row_a11y-a')).first,
          );
          await tester.pump();
          expect(
            find.bySemanticsLabel(RegExp('Cancel AI parser for Track Alpha')),
            findsOneWidget,
          );

          completer.complete(const <ParsedMetadataProposal>[]);
          await tester.pumpAndSettle();
        } finally {
          semanticsHandle.dispose();
        }
      },
    );

    testWidgets(
      'Revert to Raw Tag stays enabled on unrelated rows while another row runs single-row AI parse',
      (tester) async {
        final itemA = _makeItem('lock-a', rawTitle: 'Raw A');
        final itemB = _makeItem('lock-b', rawTitle: 'Raw B');
        final completer = Completer<List<ParsedMetadataProposal>>();
        final latest = <MetadataProposalDraft>[];

        await tester.pumpWidget(
          _wrapTestApp(
            height: 1400.0,
            child: MetadataParserView(
              items: <MetadataProbeItem>[itemA, itemB],
              groupByTopLevelFolder: false,
              customParserExecutor: (batch, ct) => completer.future,
              onDraftsChanged: (drafts) {
                latest
                  ..clear()
                  ..addAll(drafts);
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('metadata_title_input_lock-a')),
          'Edited A',
        );
        await tester.pump();
        expect(
          latest.firstWhere((d) => d.probeItem.itemId == 'lock-a').title,
          'Edited A',
        );

        await tester.enterText(
          find.byKey(const Key('metadata_title_input_lock-b')),
          'Edited B',
        );
        await tester.pump();
        expect(
          latest.firstWhere((d) => d.probeItem.itemId == 'lock-b').title,
          'Edited B',
        );

        // Start single-row AI run on row A.
        final rerunA = find.byKey(const Key('metadata_rerun_row_lock-a')).first;
        await tester.ensureVisible(rerunA);
        await tester.pumpAndSettle();
        await tester.tap(rerunA);
        await tester.pump();

        // Row A's Revert to Raw Tag must be disabled while Row A is running.
        final revertA = find
            .byKey(const Key('metadata_revert_row_lock-a'))
            .first;
        await tester.ensureVisible(revertA);
        await tester.pump();
        await tester.tap(revertA, warnIfMissed: false);
        await tester.pump();
        expect(
          latest.firstWhere((d) => d.probeItem.itemId == 'lock-a').title,
          'Edited A',
        );

        // Row B's Revert to Raw Tag must remain enabled and revert Row B.
        final revertB = find
            .byKey(const Key('metadata_revert_row_lock-b'))
            .first;
        await tester.ensureVisible(revertB);
        await tester.pump();
        await tester.tap(revertB);
        await tester.pump();
        expect(
          latest.firstWhere((d) => d.probeItem.itemId == 'lock-b').title,
          'Raw B',
        );

        completer.complete(const <ParsedMetadataProposal>[]);
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'disabling AI in AiAssistantSettingsController mid-run cancels active single-row and batch runs and unlocks row',
      (tester) async {
        final item = _makeItem('disable-ai-1', rawTitle: 'Track 1');
        var completer = Completer<List<ParsedMetadataProposal>>();
        CancellationToken? observedToken;
        final stubService = _StubLlmMetadataParserService(
          onParse: (batch, config, apiKey, ct) {
            observedToken = ct;
            return completer.future;
          },
        );
        addTearDown(stubService.dispose);
        final settingsController = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(enabled: true),
          secretStore: _DelayedSecretStore(),
          parserService: stubService,
          persistToSharedPreferences: false,
        );
        addTearDown(settingsController.dispose);

        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              aiSettingsController: settingsController,
              parserService: stubService,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Single-row parse cancellation when AI is disabled mid-flight.
        await tester.tap(
          find.byKey(const Key('metadata_rerun_row_disable-ai-1')).first,
        );
        await tester.pump();
        expect(observedToken, isNotNull);
        expect(observedToken!.isCancelled, isFalse);

        await settingsController.updateSettings(
          settingsController.settings.copyWith(enabled: false),
        );
        await tester.pump();
        expect(observedToken!.isCancelled, isTrue);

        // While the cancelled single-row request is still draining, Cancel stays
        // visible and the row remains locked.
        final rerunRowBtn = find.byKey(
          const Key('metadata_rerun_row_disable-ai-1'),
        );
        expect(rerunRowBtn, findsAtLeastNWidgets(1));
        expect(
          find.descendant(of: rerunRowBtn.first, matching: find.text('Cancel')),
          findsOneWidget,
        );
        final titleInput = find.byKey(
          const Key('metadata_title_input_disable-ai-1'),
        );
        expect(tester.widget<ShadInput>(titleInput.last).enabled, isFalse);

        completer.completeError(const CancelledException());
        await tester.pumpAndSettle();

        // After draining completes, AI button hides, no error banner appears,
        // and the row unlocks for manual editing.
        expect(rerunRowBtn, findsNothing);
        expect(
          find.byKey(const Key('metadata_parser_error_banner')),
          findsNothing,
        );
        expect(tester.widget<ShadInput>(titleInput.last).enabled, isTrue);
        await tester.enterText(titleInput.first, 'Unlocked Title');
        await tester.pump();
        expect(
          tester
              .widget<EditableText>(
                find.descendant(
                  of: titleInput.first,
                  matching: find.byType(EditableText),
                ),
              )
              .controller
              .text,
          'Unlocked Title',
        );

        // 2. Batch pipeline cancellation when AI is disabled mid-flight.
        completer = Completer<List<ParsedMetadataProposal>>();
        observedToken = null;
        await settingsController.updateSettings(
          settingsController.settings.copyWith(enabled: true),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();
        expect(observedToken, isNotNull);
        expect(observedToken!.isCancelled, isFalse);

        await settingsController.updateSettings(
          settingsController.settings.copyWith(enabled: false),
        );
        await tester.pump();
        expect(observedToken!.isCancelled, isTrue);

        completer.completeError(const CancelledException());
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('metadata_parser_error_banner')),
          findsNothing,
        );
      },
    );
  });
}
