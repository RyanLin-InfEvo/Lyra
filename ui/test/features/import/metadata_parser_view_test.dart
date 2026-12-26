// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/widgets/lyra_button.dart';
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
    LlmBeforeSendInspector? beforeSend,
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
    LlmBeforeSendInspector? beforeSend,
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

class _ResponsiveTestApp extends StatefulWidget {
  final Widget child;
  final bool isDark;

  const _ResponsiveTestApp({required this.child, required this.isDark});

  @override
  State<_ResponsiveTestApp> createState() => _ResponsiveTestAppState();
}

class _ResponsiveTestAppState extends State<_ResponsiveTestApp> {
  late final ValueNotifier<ThemeMode> _themeModeNotifier;

  @override
  void initState() {
    super.initState();
    _themeModeNotifier = ValueNotifier<ThemeMode>(
      widget.isDark ? ThemeMode.dark : ThemeMode.light,
    );
  }

  @override
  void didUpdateWidget(covariant _ResponsiveTestApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isDark != widget.isDark) {
      _themeModeNotifier.value = widget.isDark
          ? ThemeMode.dark
          : ThemeMode.light;
    }
  }

  @override
  void dispose() {
    _themeModeNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.isDark
        ? LyraThemeTokens.dark()
        : LyraThemeTokens.light();
    return LyraDesignSystemScope(
      factory: const ShadcnFactory(),
      tokens: tokens,
      themeModeNotifier: _themeModeNotifier,
      child: ShadApp(
        theme: ShadThemeData(
          brightness: widget.isDark ? Brightness.dark : Brightness.light,
          colorScheme: widget.isDark
              ? const ShadSlateColorScheme.dark()
              : const ShadSlateColorScheme.light(),
        ),
        home: Container(color: tokens.background, child: widget.child),
      ),
    );
  }
}

Widget _wrapResponsiveApp(Widget child, {bool isDark = true}) {
  return _ResponsiveTestApp(isDark: isDark, child: child);
}

List<MetadataProbeItem> _sampleProbeItems() {
  return const [
    MetadataProbeItem(
      itemId: 'track_1',
      sourcePath: '/music/yt_dlp_dump/01 - Night Journey (feat. Suis).flac',
      relativePath: 'yt_dlp_dump/01 - Night Journey (feat. Suis).flac',
      rawTitle: 'Night Journey',
      rawArtists: ['Yorushika; Suis'],
      rawAlbum: 'Plagiarism',
      trackNumber: 1,
    ),
    MetadataProbeItem(
      itemId: 'track_2',
      sourcePath: '/music/yt_dlp_dump/02 - Clean Track.flac',
      relativePath: 'yt_dlp_dump/02 - Clean Track.flac',
      rawTitle: 'Clean Track',
      rawArtists: ['Yorushika'],
      rawAlbum: 'Plagiarism',
      trackNumber: 2,
    ),
  ];
}

class _SpyParserService extends LlmMetadataParserService {
  int triageBatchCalls = 0;
  int parseBatchCalls = 0;
  int disposeCalls = 0;
  CancellationToken? lastTriageToken;
  LlmEndpointConfig? lastTriageConfig;
  String? lastTriageApiKey;
  CancellationToken? lastParseToken;
  LlmEndpointConfig? lastParseConfig;
  String? lastParseApiKey;
  Completer<void>? parseGate;
  bool returnEmptyProposals = false;
  bool markAllDirtyInTriage = false;

  @override
  Future<Set<String>> runTriageBatch({
    required List<MetadataProbeItem> batch,
    required LlmEndpointConfig config,
    String? apiKey,
    PathContextMode pathContextMode = PathContextMode.relative,
    String? commonRoot,
    CancellationToken? cancellationToken,
    LlmBeforeSendInspector? beforeSend,
  }) async {
    triageBatchCalls++;
    lastTriageToken = cancellationToken;
    lastTriageConfig = config;
    lastTriageApiKey = apiKey;
    if (markAllDirtyInTriage) {
      return {for (final item in batch) item.itemId};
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
    LlmBeforeSendInspector? beforeSend,
  }) async {
    parseBatchCalls++;
    lastParseToken = cancellationToken;
    lastParseConfig = config;
    lastParseApiKey = apiKey;
    if (parseGate != null) {
      await parseGate!.future;
      if (cancellationToken?.isCancelled ?? false) {
        throw const LlmRequestCancelledException();
      }
    }
    if (returnEmptyProposals) {
      return const <ParsedMetadataProposal>[];
    }
    return [
      for (final item in batch)
        ParsedMetadataProposal(
          itemId: item.itemId,
          title: item.rawTitle ?? 'Parsed Title',
          artists: const [
            ProposedArtistCredit(
              name: 'Parsed Artist',
              role: ArtistCreditRole.main,
            ),
          ],
          confidence: 0.9,
        ),
    ];
  }

  @override
  void dispose() {
    disposeCalls++;
    super.dispose();
  }
}

class _CapturingTriageRouter extends AdaptiveTriageRouter {
  final List<AdaptiveTriageConfig> capturedConfigs = <AdaptiveTriageConfig>[];
  TriageRoutingReport<ParsedMetadataProposal>? cannedReport;
  int? overrideMinBatchSizeForTriage;

  @override
  Future<TriageRoutingReport<T>> routeAndParse<T>({
    required List<MetadataProbeItem> candidateItems,
    required ParserBatchExecutor<T> parserExecutor,
    TriageBatchExecutor? triageExecutor,
    AdaptiveTriageConfig config = const AdaptiveTriageConfig(),
    String? commonRoot,
    CancellationToken? cancellationToken,
    void Function(TriageProgressEvent event)? onProgress,
  }) async {
    capturedConfigs.add(config);
    if (cannedReport != null) {
      return cannedReport! as TriageRoutingReport<T>;
    }
    final effectiveConfig = overrideMinBatchSizeForTriage == null
        ? config
        : AdaptiveTriageConfig(
            groupByTopLevelFolder: config.groupByTopLevelFolder,
            triageEnabled: config.triageEnabled,
            minBatchSizeForTriage: overrideMinBatchSizeForTriage!,
            sampleSize: config.sampleSize,
            triageChunkSize: config.triageChunkSize,
            parserChunkSize: config.parserChunkSize,
            bypassThreshold: config.bypassThreshold,
            maxTotalCalls: config.maxTotalCalls,
            maxEstimatedUsd: config.maxEstimatedUsd,
            estimatedTriageCostPerTrackUsd:
                config.estimatedTriageCostPerTrackUsd,
            estimatedParserCostPerTrackUsd:
                config.estimatedParserCostPerTrackUsd,
          );
    return super.routeAndParse<T>(
      candidateItems: candidateItems,
      parserExecutor: parserExecutor,
      triageExecutor: triageExecutor,
      config: effectiveConfig,
      commonRoot: commonRoot,
      cancellationToken: cancellationToken,
      onProgress: onProgress,
    );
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
            find.bySemanticsLabel(RegExp('Group by Folders')),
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
        await tester.ensureVisible(titleB.first);
        await tester.pumpAndSettle();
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

          // Tapping 'Group by Folders' text toggles switch.
          await tester.tap(find.text('Group by Folders'));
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

        // Group by Folders label GestureDetector excludes semantics and dims text.
        final groupTextFinder = find.text('Group by Folders');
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
              height: 1600.0,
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
        final roleSelectFinder = find.byKey(
          const Key('metadata_artist_role_select_hover-1_solo artist'),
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

        await gesture.moveTo(tester.getCenter(roleSelectFinder));
        await tester.pump();
        expect(hoverCount(), 1);

        // Moving to remove icon clears hover on role dropdown (onExit) and
        // activates hover on remove target (onEnter) -> still exactly 1 target.
        await gesture.moveTo(tester.getCenter(removeIconFinder));
        await tester.pump();
        expect(hoverCount(), 1);

        // Exiting the chip while enabled clears hover decoration.
        await gesture.moveTo(Offset.zero);
        await tester.pump();
        expect(hoverCount(), 0);

        // Re-hover then lock via isImporting -> suppresses hover decoration.
        await gesture.moveTo(tester.getCenter(roleSelectFinder));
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
              height: 1600.0,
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
          await tester.drag(
            find.byType(CustomScrollView).first,
            const Offset(0, -400),
          );
          await tester.pumpAndSettle();
          expect(
            find.bySemanticsLabel(RegExp('Add new artist to Track Beta')),
            findsOneWidget,
          );
          await tester.drag(
            find.byType(CustomScrollView).first,
            const Offset(0, 400),
          );
          await tester.pumpAndSettle();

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

  group('MetadataParserView — Core Workflows & Patch 07c Coverage', () {
    testWidgets(
      'offline Tier 0 mode runs deterministic proposals, supports inline editing, role toggle, and Revert to Raw Tag',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(enabled: false),
        );
        addTearDown(settingsCtrl.dispose);

        List<MetadataProposalDraft> latestDrafts = const [];

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              libraryContext: KnownLibraryContext(
                artistNames: const ['Yorushika', 'Suis'],
              ),
              aiSettingsController: settingsCtrl,
              onDraftsChanged: (drafts) => latestDrafts = drafts,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Offline notice shown; AI model selectors and Run AI button hidden
        expect(
          find.byKey(const Key('metadata_parser_offline_notice')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('metadata_parser_run_ai_button')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('metadata_parser_triage_select')),
          findsNothing,
        );

        // Tier 0 deterministic split should have split "Yorushika feat. Suis" into 2 artist chips
        expect(
          find.byKey(const Key('metadata_artist_chip_track_1_yorushika')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('metadata_artist_chip_track_1_suis')),
          findsOneWidget,
        );

        // Edit Title inline
        final titleInput = find
            .byKey(const Key('metadata_title_input_track_1'))
            .first;
        expect(titleInput, findsOneWidget);
        await tester.enterText(titleInput, 'Edited Night Journey');
        await tester.pumpAndSettle();
        expect(
          latestDrafts.firstWhere((d) => d.probeItem.itemId == 'track_1').title,
          'Edited Night Journey',
        );

        // Open artist role dropdown and select Featured
        final initialRole = latestDrafts
            .firstWhere((d) => d.probeItem.itemId == 'track_1')
            .artists
            .first
            .role;
        await tester.tap(
          find.byKey(
            const Key('metadata_artist_role_select_track_1_yorushika'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Featured').last);
        await tester.pumpAndSettle();
        final selectedRole = latestDrafts
            .firstWhere((d) => d.probeItem.itemId == 'track_1')
            .artists
            .first
            .role;
        expect(selectedRole, isNot(initialRole));
        expect(selectedRole, ArtistCreditRole.featured);

        // One-click Revert to Raw Tag restores raw title and raw single artist
        await tester.tap(
          find.byKey(const Key('metadata_revert_row_track_1')).first,
        );
        await tester.pumpAndSettle();
        final reverted = latestDrafts.firstWhere(
          (d) => d.probeItem.itemId == 'track_1',
        );
        expect(reverted.title, 'Night Journey');
        expect(reverted.artists.length, 1);
        expect(reverted.artists.first.name, 'Yorushika; Suis');
        expect(reverted.artists.first.role, ArtistCreditRole.main);
      },
    );

    testWidgets(
      'AI enabled mode displays live unit prices, cost ratio r, bypass threshold p_bypass, and estimated batch cost range',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final secretStore = InMemorySecretStore();
        await secretStore.writeApiKey(
          SecretStoreSlots.parserApiKey,
          'sk-test-key',
        );
        await secretStore.writeApiKey(
          SecretStoreSlots.triageApiKey,
          'sk-test-key',
        );

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: secretStore,
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: true,
            triageEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-5.4-nano',
              secretSlot: SecretStoreSlots.triageApiKey,
            ),
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-5.4-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
        );
        addTearDown(settingsCtrl.dispose);

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: settingsCtrl,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('metadata_parser_offline_notice')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('metadata_parser_triage_select')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('metadata_parser_model_select')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('metadata_parser_cost_preview')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
          findsOneWidget,
        );

        final costPreviewFinder = find.byKey(
          const Key('metadata_parser_cost_preview'),
        );
        expect(
          find.descendant(
            of: costPreviewFinder,
            matching: find.textContaining('Cost Ratio r'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: costPreviewFinder,
            matching: find.textContaining('Bypass Threshold'),
          ),
          findsOneWidget,
        );
        final expectedMetrics = settingsCtrl.currentRoutingMetrics;
        expect(
          find.descendant(
            of: costPreviewFinder,
            matching: find.textContaining(
              expectedMetrics.costRatio.toStringAsFixed(2),
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: costPreviewFinder,
            matching: find.textContaining(
              '${(expectedMetrics.bypassThreshold * 100).round()}%',
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: costPreviewFinder,
            matching: find.textContaining('–'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: costPreviewFinder,
            matching: find.textContaining('Est. Batch Cost ('),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'cancelable AI run streams progress phase text, cancels via CancellationToken, and applies completed partial proposals',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final secretStore = InMemorySecretStore();
        await secretStore.writeApiKey(
          SecretStoreSlots.parserApiKey,
          'sk-test-key',
        );

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: secretStore,
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-5.4-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
        );
        addTearDown(settingsCtrl.dispose);

        final parserGate = Completer<void>();
        addTearDown(() {
          if (!parserGate.isCompleted) parserGate.complete();
        });
        var parserCalls = 0;
        var cancelObserved = false;
        final parsingStates = <bool>[];
        List<MetadataProposalDraft> latestDrafts = const [];

        // Two distinct folders so AdaptiveTriageRouter dispatches 2 parser batches
        final items = const <MetadataProbeItem>[
          MetadataProbeItem(
            itemId: 'item_1',
            sourcePath: '/music/folder_a/track_1.flac',
            relativePath: 'folder_a/track_1.flac',
            rawTitle: 'Raw Title 1',
            rawArtists: ['Raw Artist 1'],
          ),
          MetadataProbeItem(
            itemId: 'item_2',
            sourcePath: '/music/folder_b/track_2.flac',
            relativePath: 'folder_b/track_2.flac',
            rawTitle: 'Raw Title 2',
            rawArtists: ['Raw Artist 2'],
          ),
        ];

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: items,
              aiSettingsController: settingsCtrl,
              triageRouter: AdaptiveTriageRouter(),
              onDraftsChanged: (drafts) => latestDrafts = drafts,
              onParsingStateChanged: parsingStates.add,
              customParserExecutor: (batch, cancelToken) async {
                parserCalls++;
                if (parserCalls == 1) {
                  return [
                    ParsedMetadataProposal(
                      itemId: batch.first.itemId,
                      title: 'AI Parsed Title 1',
                      album: 'AI Album',
                      artists: const [
                        ProposedArtistCredit(
                          name: 'AI Artist 1',
                          role: ArtistCreditRole.main,
                        ),
                      ],
                    ),
                  ];
                }
                await parserGate.future;
                if (cancelToken.isCancelled) {
                  cancelObserved = true;
                  return const <ParsedMetadataProposal>[];
                }
                return const <ParsedMetadataProposal>[];
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Trigger AI parse run
        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // Progress banner, phase text, and Cancel button should be visible
        final progressBanner = find.byKey(
          const Key('metadata_parser_progress_banner'),
        );
        expect(progressBanner, findsOneWidget);
        expect(
          find.descendant(
            of: progressBanner,
            matching: find.textContaining('Parsing'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('metadata_parser_cancel_button')).first,
          findsOneWidget,
        );

        // Tap Cancel while second batch is in-flight
        await tester.tap(
          find.byKey(const Key('metadata_parser_cancel_button')).first,
        );
        parserGate.complete();
        await tester.pumpAndSettle();

        expect(cancelObserved, isTrue);
        expect(parsingStates, [true, false]);
        expect(
          find.byKey(const Key('metadata_parser_cancel_button')),
          findsNothing,
        );
        final runAiBtn = tester.widget<ShadButton>(
          find.descendant(
            of: find.byKey(const Key('metadata_parser_run_ai_button')).first,
            matching: find.byType(ShadButton),
          ),
        );
        expect(runAiBtn.enabled, isTrue);

        // Apply partial completed proposals button should appear
        final applyPartialBtn = find
            .byKey(const Key('metadata_parser_apply_partial_button'))
            .first;
        expect(applyPartialBtn, findsOneWidget);
        await tester.tap(applyPartialBtn);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('metadata_parser_progress_banner')),
          findsNothing,
        );

        // Item 1 should now have the AI-parsed title applied
        expect(
          latestDrafts.firstWhere((d) => d.probeItem.itemId == 'item_1').title,
          'AI Parsed Title 1',
        );
      },
    );

    testWidgets(
      'renders without overflow across compact (380px), tablet (768px), and desktop (1280px) viewports and disposes cleanly',
      (tester) async {
        addTearDown(tester.view.reset);
        final settingsCtrl = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(enabled: true),
        );
        addTearDown(settingsCtrl.dispose);

        for (final size in const [
          Size(380, 760),
          Size(768, 900),
          Size(1280, 900),
        ]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;

          await tester.pumpWidget(
            _wrapResponsiveApp(
              MetadataParserView(
                items: _sampleProbeItems(),
                aiSettingsController: settingsCtrl,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }

        // Unmount to verify controller disposal produces no errors
        await tester.pumpWidget(_wrapResponsiveApp(const SizedBox.shrink()));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Finding 1: unchecking a row and switching scope to selectedOnly excludes unchecked item from cost preview and AI pipeline',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
          ),
        );
        addTearDown(settingsCtrl.dispose);

        final parsedItemIds = <String>[];

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: settingsCtrl,
              customParserExecutor: (batch, ct) async {
                parsedItemIds.addAll(batch.map((e) => e.itemId));
                return const <ParsedMetadataProposal>[];
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Uncheck track_2
        await tester.tap(
          find.byKey(const Key('metadata_approve_checkbox_track_2')).first,
        );
        await tester.pumpAndSettle();

        // Switch scope to Selected Only
        await tester.tap(
          find.byKey(const Key('metadata_parser_scope_select')).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Selected Only').last);
        await tester.pumpAndSettle();

        // Candidate count in cost preview & Run AI button should reflect 1 track, not 2
        final costPreview = find.byKey(
          const Key('metadata_parser_cost_preview'),
        );
        expect(
          find.descendant(
            of: costPreview,
            matching: find.textContaining('Est. Batch Cost (1)'),
          ),
          findsOneWidget,
        );
        expect(find.text('Parse with AI (1)'), findsOneWidget);

        // Run AI and assert only track_1 is sent to parser
        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pumpAndSettle();

        expect(parsedItemIds, equals(['track_1']));
      },
    );

    testWidgets(
      'Finding 6a: cancelling during slow readApiKey does not invoke parser or throw',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final readCompleter = Completer<String?>();
        addTearDown(() {
          if (!readCompleter.isCompleted) readCompleter.complete(null);
        });
        final delayedSecrets = _DelayedSecretStore(
          onRead: (_) => readCompleter.future,
        );
        final spyParser = _SpyParserService();
        addTearDown(spyParser.dispose);

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: delayedSecrets,
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-5.4-nano',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
        );
        addTearDown(settingsCtrl.dispose);

        final parsingStates = <bool>[];
        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: settingsCtrl,
              parserService: spyParser,
              onParsingStateChanged: parsingStates.add,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Start batch AI run (blocks on delayedSecrets.readApiKey)
        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();
        expect(delayedSecrets.readSlots, hasLength(1));

        // Wait for AnimatedSize banner to expand, then cancel while readApiKey is pending
        await tester.pump(const Duration(milliseconds: 300));
        final cancelBtn = find
            .byKey(const Key('metadata_parser_cancel_button'))
            .first;
        await tester.ensureVisible(cancelBtn);
        await tester.tap(cancelBtn);
        await tester.pump();

        // Complete readApiKey after cancellation
        readCompleter.complete('sk-late');
        await tester.pumpAndSettle();

        expect(spyParser.parseBatchCalls, 0);
        expect(parsingStates, equals([true, false]));
        expect(
          find.byKey(const Key('metadata_parser_progress_banner')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('metadata_parser_cancel_button')),
          findsNothing,
        );
        final runAiBtn = tester.widget<ShadButton>(
          find.descendant(
            of: find.byKey(const Key('metadata_parser_run_ai_button')).first,
            matching: find.byType(ShadButton),
          ),
        );
        expect(runAiBtn.enabled, isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Finding 6b: in-flight single-row AI run blocks batch Run AI and cancels on dispose',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
          ),
        );
        addTearDown(settingsCtrl.dispose);

        final singleGate = Completer<void>();
        addTearDown(() {
          if (!singleGate.isCompleted) singleGate.complete();
        });
        CancellationToken? singleRowToken;
        var batchStartedDuringSingle = false;

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: settingsCtrl,
              customParserExecutor: (batch, ct) async {
                if (batch.length == 1 && batch.first.itemId == 'track_1') {
                  singleRowToken = ct;
                  await singleGate.future;
                  return const <ParsedMetadataProposal>[];
                }
                batchStartedDuringSingle = true;
                return const <ParsedMetadataProposal>[];
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Trigger single-row Re-run on track_1
        await tester.tap(
          find.byKey(const Key('metadata_rerun_row_track_1')).first,
        );
        await tester.pump();

        // Attempt to tap batch Run AI while single-row is in-flight -> must be disabled and blocked
        final runAiBtn = tester.widget<LyraButton>(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        expect(runAiBtn.onPressed, isNull);
        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
          warnIfMissed: false,
        );
        await tester.pump();
        expect(batchStartedDuringSingle, isFalse);

        // Unmount while single-row run is in-flight -> token must be cancelled
        await tester.pumpWidget(_wrapResponsiveApp(const SizedBox.shrink()));
        await tester.pump();
        expect(singleRowToken?.isCancelled, isTrue);

        singleGate.complete();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Finding 7: removing artist prunes stale aliases and updating libraryContext re-evaluates unedited Tier 0 drafts',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(enabled: false),
        );
        addTearDown(settingsCtrl.dispose);

        const singleItem = <MetadataProbeItem>[
          MetadataProbeItem(
            itemId: 't_ctx',
            sourcePath: '/music/test/01.flac',
            relativePath: 'test/01.flac',
            rawTitle: 'Song',
            rawArtists: ['ヨルシカ'],
          ),
        ];

        List<MetadataProposalDraft> latestDrafts = const [];

        // Initial render with empty libraryContext -> alias unresolved
        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: singleItem,
              libraryContext: KnownLibraryContext.empty,
              aiSettingsController: settingsCtrl,
              onDraftsChanged: (d) => latestDrafts = d,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(latestDrafts.single.artists.single.name, 'ヨルシカ');

        // Update libraryContext with unique alias -> unedited Tier 0 draft re-evaluates to canonical artist
        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: singleItem,
              libraryContext: KnownLibraryContext(
                artistNames: const ['Yorushika'],
                aliasesByAlias: const {
                  'ヨルシカ': ['Yorushika'],
                },
              ),
              aiSettingsController: settingsCtrl,
              onDraftsChanged: (d) => latestDrafts = d,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(latestDrafts.single.artists.single.name, 'Yorushika');
        expect(latestDrafts.single.gateResult.isClean, isTrue);
        // Aliases already present in KnownLibraryContext.aliasesByAlias are
        // excluded from candidate approvals since they are already recorded.
        expect(latestDrafts.single.aliasApprovals, isEmpty);

        // Seed a draft with an unapproved candidate alias and verify removing
        // the canonical artist chip prunes its dependent alias approval.
        final seededDraft = MetadataProposalDraft(
          probeItem: singleItem.single,
          gateResult: latestDrafts.single.gateResult,
          title: 'Song',
          artists: const [
            ProposedArtistCredit(
              name: 'Yorushika',
              role: ArtistCreditRole.main,
            ),
          ],
          aliasApprovals: [
            AliasApprovalItem(
              aliasName: 'ヨルシカ',
              canonicalArtistName: 'Yorushika',
              source: 'llm_confirmed',
              approved: true,
            ),
          ],
        );
        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              key: const ValueKey('finding_7_prune_alias'),
              items: singleItem,
              initialDrafts: {'t_ctx': seededDraft},
              aiSettingsController: settingsCtrl,
              onDraftsChanged: (d) => latestDrafts = d,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(latestDrafts.single.aliasApprovals, hasLength(1));

        final chipFinder = find.byKey(
          const Key('metadata_artist_chip_t_ctx_yorushika'),
        );
        final removeIcon = find.descendant(
          of: chipFinder,
          matching: find.byIcon(LucideIcons.x),
        );
        await tester.tap(removeIcon);
        await tester.pumpAndSettle();

        expect(latestDrafts.single.artists, isEmpty);
        expect(latestDrafts.single.aliasApprovals, isEmpty);
      },
    );

    testWidgets(
      'Finding 10: very long artist name in _ArtistRoleChip does not overflow on compact 380px viewport',
      (tester) async {
        tester.view.physicalSize = const Size(380, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(enabled: false),
        );
        addTearDown(settingsCtrl.dispose);

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: const [
                MetadataProbeItem(
                  itemId: 'long_artist',
                  sourcePath: '/music/long.flac',
                  relativePath: 'long.flac',
                  rawTitle: 'Long Artist Track',
                  rawArtists: [
                    'An Extremely Long Classical Symphony Orchestra And Philharmonic Choir Ensemble Name That Would Otherwise Overflow A Compact Viewport',
                  ],
                ),
              ],
              aiSettingsController: settingsCtrl,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(
            const Key(
              'metadata_artist_chip_long_artist_an extremely long classical symphony orchestra and philharmonic choir ensemble name that would otherwise overflow a compact viewport',
            ),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Finding 11: _onAiSettingsChanged preserves user-selected model overrides when still valid',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-5.4-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
        );
        addTearDown(settingsCtrl.dispose);

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: settingsCtrl,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Pick a different parser model manually in MetadataParserView
        await tester.tap(
          find.byKey(const Key('metadata_parser_model_select')).first,
        );
        await tester.pumpAndSettle();
        final altProfile = ModelCostRegistry.builtInProfiles.firstWhere(
          (p) => p.modelId != 'gpt-5.4-mini',
        );
        await tester.tap(find.text(altProfile.displayName).last);
        await tester.pumpAndSettle();
        final parserSelectFinder = find.byKey(
          const Key('metadata_parser_model_select'),
        );
        expect(
          find.descendant(
            of: parserSelectFinder,
            matching: find.text(altProfile.displayName),
          ),
          findsOneWidget,
        );

        // Trigger an unrelated settings update (e.g., safetyMargin)
        await settingsCtrl.updateSettings(
          settingsCtrl.settings.copyWith(safetyMargin: 0.12),
        );
        await tester.pumpAndSettle();

        // User's selected parser model in MetadataParserView should still be preserved
        expect(
          find.descendant(
            of: parserSelectFinder,
            matching: find.text(altProfile.displayName),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Spec §4.4: AI detected_aliases, track_number, and reasoning flow into draft with self-alias filtering and deduplication',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
          ),
        );
        addTearDown(settingsCtrl.dispose);

        List<MetadataProposalDraft> latestDrafts = const [];
        const items = <MetadataProbeItem>[
          MetadataProbeItem(
            itemId: 'ai_44',
            sourcePath: '/music/jp/03_song.flac',
            relativePath: 'jp/03_song.flac',
            rawTitle: '03 - Song (feat. Suis)',
            rawArtists: ['ヨルシカ'],
            rawAlbum: 'Plagiarism',
          ),
        ];

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: items,
              aiSettingsController: settingsCtrl,
              onDraftsChanged: (d) => latestDrafts = d,
              customParserExecutor: (batch, ct) async => [
                const ParsedMetadataProposal(
                  itemId: 'ai_44',
                  title: 'Song',
                  album: 'Plagiarism',
                  trackNumber: 3,
                  artists: [
                    ProposedArtistCredit(
                      name: 'Yorushika',
                      role: ArtistCreditRole.main,
                    ),
                    ProposedArtistCredit(
                      name: 'Suis',
                      role: ArtistCreditRole.featured,
                    ),
                  ],
                  detectedAliases: [
                    DetectedAliasProposal(
                      alias: 'ヨルシカ',
                      canonicalName: 'Yorushika',
                      note: 'Japanese name',
                    ),
                    // Self-alias must be skipped
                    DetectedAliasProposal(
                      alias: 'Yorushika',
                      canonicalName: 'yorushika',
                    ),
                    // Duplicate must be deduplicated
                    DetectedAliasProposal(
                      alias: 'ヨルシカ',
                      canonicalName: 'Yorushika',
                    ),
                  ],
                  confidence: 0.96,
                  reasoning:
                      'Normalized Japanese script artist and track # from filename.',
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pumpAndSettle();

        final draft = latestDrafts.single;
        expect(draft.trackNumber, 3);
        expect(
          draft.aiReasoning,
          'Normalized Japanese script artist and track # from filename.',
        );
        expect(draft.aliasApprovals.length, 1);
        expect(draft.aliasApprovals.single.aliasName, 'ヨルシカ');
        expect(draft.aliasApprovals.single.canonicalArtistName, 'Yorushika');
        expect(draft.aliasApprovals.single.approved, isTrue);

        final approvedAliases = draft.toApprovedAliasInputs();
        expect(approvedAliases.length, 1);
        expect(approvedAliases.single.aliasName, 'ヨルシカ');
        expect(approvedAliases.single.canonicalArtistName, 'Yorushika');
        expect(approvedAliases.single.source, 'llm_confirmed');

        expect(
          find.byKey(const Key('metadata_ai_reasoning_ai_44')),
          findsOneWidget,
        );
        expect(
          find.textContaining('Normalized Japanese script artist'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'passes CancellationToken to LlmMetadataParserService.parseMetadataBatch and handles in-flight cancel cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final spyParser = _SpyParserService()..parseGate = Completer<void>();
        addTearDown(() {
          if (!spyParser.parseGate!.isCompleted) {
            spyParser.parseGate!.complete();
          }
          spyParser.dispose();
        });

        final secretStore = InMemorySecretStore();
        await secretStore.writeApiKey(
          SecretStoreSlots.parserApiKey,
          'sk-test-key',
        );

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: secretStore,
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
          ),
        );
        addTearDown(settingsCtrl.dispose);

        final parsingStates = <bool>[];
        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: settingsCtrl,
              parserService: spyParser,
              onParsingStateChanged: parsingStates.add,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(spyParser.parseBatchCalls, 1);
        expect(spyParser.lastParseToken, isNotNull);
        expect(spyParser.lastParseToken!.isCancelled, isFalse);

        await tester.tap(
          find.byKey(const Key('metadata_parser_cancel_button')).first,
        );
        expect(spyParser.lastParseToken!.isCancelled, isTrue);

        spyParser.parseGate!.complete();
        await tester.pumpAndSettle();

        expect(parsingStates, equals([true, false]));
        expect(
          find.byKey(const Key('metadata_parser_progress_banner')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('metadata_parser_cancel_button')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('metadata_parser_error_banner')),
          findsNothing,
        );
        final runAiBtn = tester.widget<ShadButton>(
          find.descendant(
            of: find.byKey(const Key('metadata_parser_run_ai_button')).first,
            matching: find.byType(ShadButton),
          ),
        );
        expect(runAiBtn.enabled, isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'unchecking an alias checkbox sets isManuallyEdited = true and survives KnownLibraryContext updates',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(enabled: false),
        );
        addTearDown(settingsCtrl.dispose);

        const singleItem = <MetadataProbeItem>[
          MetadataProbeItem(
            itemId: 'alias_edit',
            sourcePath: '/music/test/01.flac',
            relativePath: 'test/01.flac',
            rawTitle: 'Song',
            rawArtists: ['ヨルシカ'],
          ),
        ];

        List<MetadataProposalDraft> latestDrafts = const [];
        final initialAliasDraft = MetadataProposalDraft(
          probeItem: singleItem.single,
          gateResult: const GateEvaluationResult(
            itemId: 'alias_edit',
            verdict: GateVerdict.clean,
            reasons: <String>[],
          ),
          title: 'Song',
          artists: const [
            ProposedArtistCredit(
              name: 'Yorushika',
              role: ArtistCreditRole.main,
            ),
          ],
          aliasApprovals: [
            AliasApprovalItem(
              aliasName: 'ヨルシカ',
              canonicalArtistName: 'Yorushika',
              source: 'llm_confirmed',
              approved: true,
            ),
          ],
          isManuallyEdited: false,
        );

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: singleItem,
              initialDrafts: {'alias_edit': initialAliasDraft},
              libraryContext: KnownLibraryContext(
                artistNames: const ['Yorushika'],
              ),
              aiSettingsController: settingsCtrl,
              onDraftsChanged: (d) => latestDrafts = d,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(latestDrafts.single.aliasApprovals.single.approved, isTrue);
        expect(latestDrafts.single.isManuallyEdited, isFalse);

        // Uncheck the alias checkbox
        await tester.tap(
          find.byKey(const Key('metadata_alias_checkbox_alias_edit_0')).first,
        );
        await tester.pumpAndSettle();

        expect(latestDrafts.single.aliasApprovals.single.approved, isFalse);
        expect(latestDrafts.single.isManuallyEdited, isTrue);

        // Update KnownLibraryContext; manual edit must be preserved
        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: singleItem,
              libraryContext: KnownLibraryContext(
                artistNames: const ['Yorushika', 'Another Artist'],
                aliasesByAlias: const {
                  'ヨルシカ': ['Yorushika'],
                },
              ),
              aiSettingsController: settingsCtrl,
              onDraftsChanged: (d) => latestDrafts = d,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(latestDrafts.single.aliasApprovals.single.approved, isFalse);
        expect(latestDrafts.single.isManuallyEdited, isTrue);
      },
    );

    testWidgets('Track # 0 is rejected as null in draft parsing', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final settingsCtrl = AiAssistantSettingsController(
        secretStore: InMemorySecretStore(),
        persistToSharedPreferences: false,
        initialSettings: const AiAssistantSettings(enabled: false),
      );
      addTearDown(settingsCtrl.dispose);

      List<MetadataProposalDraft> latestDrafts = const [];

      await tester.pumpWidget(
        _wrapResponsiveApp(
          MetadataParserView(
            items: _sampleProbeItems(),
            aiSettingsController: settingsCtrl,
            onDraftsChanged: (d) => latestDrafts = d,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final trackNumInput = find
          .byKey(const Key('metadata_track_num_input_track_1'))
          .first;
      await tester.enterText(trackNumInput, '0');
      await tester.pumpAndSettle();

      expect(
        latestDrafts
            .firstWhere((d) => d.probeItem.itemId == 'track_1')
            .trackNumber,
        isNull,
      );

      await tester.enterText(trackNumInput, '5');
      await tester.pumpAndSettle();

      expect(
        latestDrafts
            .firstWhere((d) => d.probeItem.itemId == 'track_1')
            .trackNumber,
        5,
      );
    });

    testWidgets(
      'isImporting == true disables all editing controls, artist actions, alias checkboxes, and Run Tier 0 / AI Parse buttons',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
          ),
        );
        addTearDown(settingsCtrl.dispose);

        const singleItem = <MetadataProbeItem>[
          MetadataProbeItem(
            itemId: 'lock_1',
            sourcePath: '/music/test/01.flac',
            relativePath: 'test/01.flac',
            rawTitle: 'Original Title',
            rawAlbum: 'Original Album',
            rawArtists: ['ヨルシカ'],
            trackNumber: 2,
          ),
        ];

        List<MetadataProposalDraft> latestDrafts = const [];
        var aiCalls = 0;

        final lockedSeedDraft = MetadataProposalDraft(
          probeItem: singleItem.single,
          gateResult: const GateEvaluationResult(
            itemId: 'lock_1',
            verdict: GateVerdict.candidateForAi,
            reasons: <String>['ambiguous_artist'],
          ),
          title: 'Original Title',
          album: 'Original Album',
          trackNumber: 2,
          artists: const [
            ProposedArtistCredit(
              name: 'Yorushika',
              role: ArtistCreditRole.main,
            ),
          ],
          aliasApprovals: [
            AliasApprovalItem(
              aliasName: 'ヨルシカ',
              canonicalArtistName: 'Yorushika',
              source: 'llm_confirmed',
              approved: true,
            ),
          ],
        );

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: singleItem,
              initialDrafts: {'lock_1': lockedSeedDraft},
              libraryContext: KnownLibraryContext(
                artistNames: const ['Yorushika'],
              ),
              aiSettingsController: settingsCtrl,
              isImporting: true,
              onDraftsChanged: (d) => latestDrafts = d,
              customParserExecutor: (batch, ct) async {
                aiCalls++;
                return const <ParsedMetadataProposal>[];
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final initialDraft = latestDrafts.single;
        expect(initialDraft.title, 'Original Title');
        expect(initialDraft.artists.single.role, ArtistCreditRole.main);
        expect(initialDraft.aliasApprovals.single.approved, isTrue);

        // Attempt to tap artist chip to cycle role -> must not change
        await tester.tap(
          find.byKey(const Key('metadata_artist_chip_lock_1_yorushika')),
          warnIfMissed: false,
        );
        await tester.pumpAndSettle();
        expect(latestDrafts.single.artists.single.role, ArtistCreditRole.main);

        // Attempt to remove artist chip -> must not remove
        final removeIcon = find.descendant(
          of: find.byKey(const Key('metadata_artist_chip_lock_1_yorushika')),
          matching: find.byIcon(LucideIcons.x),
        );
        await tester.tap(removeIcon, warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(latestDrafts.single.artists.length, 1);

        // Attempt to toggle alias checkbox -> must remain true
        await tester.tap(
          find.byKey(const Key('metadata_alias_checkbox_lock_1_0')).first,
          warnIfMissed: false,
        );
        await tester.pumpAndSettle();
        expect(latestDrafts.single.aliasApprovals.single.approved, isTrue);

        // Verify toolbar and row controls are explicitly disabled while importing
        expect(
          tester
              .widget<LyraButton>(
                find
                    .byKey(const Key('metadata_parser_rerun_tier0_button'))
                    .first,
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<LyraButton>(
                find.byKey(const Key('metadata_parser_run_ai_button')).first,
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<ShadCheckbox>(
                find.byKey(const Key('metadata_approve_checkbox_lock_1')).first,
              )
              .enabled,
          isFalse,
        );
        expect(
          tester
              .widget<LyraButton>(
                find.byKey(const Key('metadata_revert_row_lock_1')).first,
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<LyraButton>(
                find.byKey(const Key('metadata_rerun_row_lock_1')).first,
              )
              .onPressed,
          isNull,
        );

        // Attempt to tap Run Tier 0 and Run AI -> must remain disabled and not mutate draft
        await tester.tap(
          find.byKey(const Key('metadata_parser_rerun_tier0_button')).first,
          warnIfMissed: false,
        );
        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
          warnIfMissed: false,
        );
        await tester.pumpAndSettle();
        expect(aiCalls, 0);
        expect(latestDrafts.single.artists.single.name, 'Yorushika');
        expect(latestDrafts.single.aliasApprovals.single.approved, isTrue);

        // Attempt to enter text into disabled inputs -> must not mutate draft
        await tester.enterText(
          find.byKey(const Key('metadata_title_input_lock_1')).first,
          'Mutated Title',
        );
        await tester.pumpAndSettle();
        expect(latestDrafts.single.title, 'Original Title');
      },
    );

    testWidgets(
      'narrow viewport (380px) cancel banner renders with zero RenderFlex overflow',
      (tester) async {
        tester.view.physicalSize = const Size(380, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
          ),
        );
        addTearDown(settingsCtrl.dispose);

        final gate = Completer<void>();
        addTearDown(() {
          if (!gate.isCompleted) gate.complete();
        });
        var calls = 0;
        const items = <MetadataProbeItem>[
          MetadataProbeItem(
            itemId: 'narrow_1',
            sourcePath: '/music/folder_a/track_1.flac',
            relativePath: 'folder_a/track_1.flac',
            rawTitle: 'Raw 1',
            rawArtists: ['Artist 1'],
          ),
          MetadataProbeItem(
            itemId: 'narrow_2',
            sourcePath: '/music/folder_b/track_2.flac',
            relativePath: 'folder_b/track_2.flac',
            rawTitle: 'Raw 2',
            rawArtists: ['Artist 2'],
          ),
        ];

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: items,
              aiSettingsController: settingsCtrl,
              customParserExecutor: (batch, ct) async {
                calls++;
                if (calls == 1) {
                  return [
                    ParsedMetadataProposal(
                      itemId: batch.first.itemId,
                      title: 'Parsed 1',
                      artists: const [
                        ProposedArtistCredit(
                          name: 'Artist 1',
                          role: ArtistCreditRole.main,
                        ),
                      ],
                    ),
                  ];
                }
                await gate.future;
                return const <ParsedMetadataProposal>[];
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
        expect(tester.takeException(), isNull);

        await tester.tap(
          find.byKey(const Key('metadata_parser_cancel_button')).first,
        );
        gate.complete();
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('metadata_parser_apply_partial_button')).first,
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('metadata_parser_discard_partial_button')).first,
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('renders cleanly in Light Mode without exceptions', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final settingsCtrl = AiAssistantSettingsController(
        secretStore: InMemorySecretStore(),
        persistToSharedPreferences: false,
        initialSettings: const AiAssistantSettings(enabled: true),
      );
      addTearDown(settingsCtrl.dispose);

      await tester.pumpWidget(
        _wrapResponsiveApp(
          MetadataParserView(
            items: _sampleProbeItems(),
            libraryContext: KnownLibraryContext(
              artistNames: const ['Yorushika', 'Suis'],
            ),
            aiSettingsController: settingsCtrl,
          ),
          isDark: false,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('metadata_parser_view')), findsOneWidget);
      expect(
        find.byKey(const Key('metadata_parser_cost_preview')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'High #12a: emits onParsingStateChanged, locks row inputs while parsing, and cancels in-flight AI parse when isImporting becomes true',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
          ),
        );
        addTearDown(settingsCtrl.dispose);

        final parsingEvents = <bool>[];
        final parseGate = Completer<void>();
        addTearDown(() {
          if (!parseGate.isCompleted) parseGate.complete();
        });
        CancellationToken? observedToken;
        List<MetadataProposalDraft> latestDrafts = const [];

        Future<List<ParsedMetadataProposal>> parserExecutor(
          List<MetadataProbeItem> batch,
          CancellationToken ct,
        ) async {
          observedToken = ct;
          await parseGate.future;
          return [
            ParsedMetadataProposal(
              itemId: batch.first.itemId,
              title: 'Late AI Title',
              artists: const [
                ProposedArtistCredit(
                  name: 'Late AI Artist',
                  role: ArtistCreditRole.main,
                ),
              ],
            ),
          ];
        }

        Widget buildView({required bool isImporting}) {
          return _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: settingsCtrl,
              isImporting: isImporting,
              onParsingStateChanged: parsingEvents.add,
              onDraftsChanged: (drafts) => latestDrafts = drafts,
              customParserExecutor: parserExecutor,
            ),
          );
        }

        await tester.pumpWidget(buildView(isImporting: false));
        await tester.pumpAndSettle();

        // Start AI parse
        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();
        expect(parsingEvents, equals([true]));

        // Row approve checkbox must be disabled during active AI parse
        final beforeApproved = latestDrafts
            .firstWhere((d) => d.probeItem.itemId == 'track_1')
            .approved;
        expect(
          tester
              .widget<ShadCheckbox>(
                find
                    .byKey(const Key('metadata_approve_checkbox_track_1'))
                    .first,
              )
              .enabled,
          isFalse,
        );
        await tester.tap(
          find.byKey(const Key('metadata_approve_checkbox_track_1')).first,
          warnIfMissed: false,
        );
        await tester.pump();
        expect(
          latestDrafts
              .firstWhere((d) => d.probeItem.itemId == 'track_1')
              .approved,
          beforeApproved,
        );

        // Parent transitions isImporting: false -> true while AI parse is in-flight
        await tester.pumpWidget(buildView(isImporting: true));
        await tester.pump();

        expect(observedToken?.isCancelled, isTrue);

        // Complete the late AI future -> must NOT mutate drafts while importing
        parseGate.complete();
        await tester.pumpAndSettle();

        expect(parsingEvents, equals([true, false]));
        expect(
          latestDrafts.firstWhere((d) => d.probeItem.itemId == 'track_1').title,
          isNot('Late AI Title'),
        );
      },
    );

    testWidgets(
      'HIGH #8a: passes metrics per-track triage and parser USD costs to AdaptiveTriageConfig for cloud vs local models',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final router = _CapturingTriageRouter();
        final cloudCtrl = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: true,
            triageEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-5.4-nano',
              secretSlot: SecretStoreSlots.triageApiKey,
            ),
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-5.4-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
        );
        final localCtrl = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: true,
          ),
        );
        addTearDown(() {
          cloudCtrl.dispose();
          localCtrl.dispose();
        });

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: cloudCtrl,
              triageRouter: router,
              customTriageExecutor: (batch, ct) async =>
                  batch.map((e) => e.itemId).toSet(),
              customParserExecutor: (batch, ct) async => const [],
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pumpAndSettle();

        final expectedCloud = cloudCtrl.currentRoutingMetrics;
        expect(router.capturedConfigs, hasLength(1));
        expect(
          router.capturedConfigs.last.estimatedTriageCostPerTrackUsd,
          closeTo(expectedCloud.triageCostPerTrackUsd, 1e-12),
        );
        expect(
          router.capturedConfigs.last.estimatedParserCostPerTrackUsd,
          closeTo(expectedCloud.parserCostPerTrackUsd, 1e-12),
        );
        expect(
          router.capturedConfigs.last.estimatedParserCostPerTrackUsd,
          greaterThan(0.0),
        );

        // Switch to local Ollama ($0) controller and run again
        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: localCtrl,
              triageRouter: router,
              customTriageExecutor: (batch, ct) async =>
                  batch.map((e) => e.itemId).toSet(),
              customParserExecutor: (batch, ct) async => const [],
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pumpAndSettle();

        expect(router.capturedConfigs, hasLength(2));
        expect(
          router.capturedConfigs.last.estimatedTriageCostPerTrackUsd,
          equals(0.0),
        );
        expect(
          router.capturedConfigs.last.estimatedParserCostPerTrackUsd,
          equals(0.0),
        );
      },
    );

    testWidgets(
      'HIGH #8b: surfaces budgetExhaustedReason and skipped track count in banner after completion',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final router = _CapturingTriageRouter()
          ..cannedReport = const TriageRoutingReport<ParsedMetadataProposal>(
            parsedResults: <ParsedMetadataProposal>[],
            triagedCleanItemIds: <String>[],
            groupSummaries: <String, GroupRoutingSummary>{},
            totalTriageCalls: 1,
            totalParserCalls: 1,
            wasCancelled: false,
            failedItemIds: <String>['track_2'],
            skippedDueToBudgetItemIds: <String>['track_3', 'track_4'],
            errors: <String>['Exception: Upstream timeout'],
            budgetExhausted: true,
            estimatedSpentUsd: 5.0,
            budgetExhaustedReason:
                'Budget circuit breaker reached maxEstimatedUsd (\$5.0000).',
          );
        final settingsCtrl = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(enabled: true),
        );
        addTearDown(settingsCtrl.dispose);

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: settingsCtrl,
              triageRouter: router,
              customParserExecutor: (batch, ct) async => const [],
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pumpAndSettle();

        final errorBanner = find.byKey(
          const Key('metadata_parser_error_banner'),
        );
        expect(errorBanner, findsOneWidget);
        expect(
          find.descendant(
            of: errorBanner,
            matching: find.textContaining('Budget circuit breaker reached'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: errorBanner,
            matching: find.textContaining(
              '2 tracks skipped due to budget limit',
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: errorBanner,
            matching: find.textContaining('Upstream timeout'),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'LOW #7: _ArtistRoleChip handles TextScaler.linear(2.0) without overflow and didUpdateWidget swaps triageRouter & parserService',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
          ),
        );
        addTearDown(settingsCtrl.dispose);

        final router1 = _CapturingTriageRouter();
        final router2 = _CapturingTriageRouter();
        final parser1 = _SpyParserService();
        final parser2 = _SpyParserService();
        addTearDown(() {
          parser1.dispose();
          parser2.dispose();
        });

        await tester.pumpWidget(
          _wrapTestApp(
            width: 1280,
            height: 900,
            textScale: 1.0,
            child: MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: settingsCtrl,
              triageRouter: router1,
              parserService: parser1,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final chipSize1x = tester.getSize(
          find.byKey(const Key('metadata_artist_chip_track_1_yorushika')),
        );

        await tester.pumpWidget(
          _wrapTestApp(
            width: 1280,
            height: 900,
            textScale: 2.0,
            child: MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: settingsCtrl,
              triageRouter: router1,
              parserService: parser1,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final chipSize2x = tester.getSize(
          find.byKey(const Key('metadata_artist_chip_track_1_yorushika')),
        );
        expect(chipSize2x.height, greaterThan(chipSize1x.height));

        // Run once with router1 + parser1
        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pumpAndSettle();
        expect(router1.capturedConfigs, hasLength(1));
        expect(parser1.parseBatchCalls, equals(1));

        // Swap to router2 + parser2 via didUpdateWidget
        await tester.pumpWidget(
          _wrapTestApp(
            width: 1280,
            height: 900,
            textScale: 2.0,
            child: MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: settingsCtrl,
              triageRouter: router2,
              parserService: parser2,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pumpAndSettle();

        expect(router1.capturedConfigs, hasLength(1));
        expect(router2.capturedConfigs, hasLength(1));
        expect(parser1.parseBatchCalls, equals(1));
        expect(parser2.parseBatchCalls, equals(1));
        expect(parser1.disposeCalls, equals(0));
      },
    );

    testWidgets(
      'Base CancelledException from customParserExecutor clears running state without showing error banner',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
          ),
        );
        addTearDown(settingsCtrl.dispose);

        final parsingStates = <bool>[];
        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: settingsCtrl,
              onParsingStateChanged: parsingStates.add,
              customParserExecutor: (batch, token) async {
                throw const CancelledException('Cancelled by caller');
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pumpAndSettle();

        expect(parsingStates, equals([true, false]));
        expect(
          find.byKey(const Key('metadata_parser_progress_banner')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('metadata_parser_cancel_button')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('metadata_parser_error_banner')),
          findsNothing,
        );
        final runAiBtn = tester.widget<ShadButton>(
          find.descendant(
            of: find.byKey(const Key('metadata_parser_run_ai_button')).first,
            matching: find.byType(ShadButton),
          ),
        );
        expect(runAiBtn.enabled, isTrue);
      },
    );

    testWidgets(
      'II-D #2: removing an item defers TextEditingController disposal cleanly without throwing',
      (tester) async {
        final items = _sampleProbeItems();
        await tester.pumpWidget(
          _wrapResponsiveApp(MetadataParserView(items: items)),
        );
        await tester.pumpAndSettle();

        // Focus a field in the first item, then remove that item from widget.items.
        final firstField = find.byType(EditableText).first;
        await tester.tap(firstField);
        await tester.pump();

        await tester.pumpWidget(
          _wrapResponsiveApp(MetadataParserView(items: items.sublist(1))),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('metadata_artist_chip_track_1_yorushika')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('metadata_artist_chip_track_2_yorushika')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'P0-1a: updating Parser and Triage provider/model in Settings while mounted propagates to MetadataParserView and targets new provider/model',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final secretStore = InMemorySecretStore();
        await secretStore.writeApiKey(
          SecretStoreSlots.parserApiKey,
          'AIza-gemini-parser-key',
        );
        await secretStore.writeApiKey(
          SecretStoreSlots.triageApiKey,
          'AIza-gemini-triage-key',
        );

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: secretStore,
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.ollama,
              baseUrl: 'http://127.0.0.1:11434/v1',
              modelId: 'qwen3.5:9b',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
        );
        final spyParser = _SpyParserService();
        final router = _CapturingTriageRouter();
        addTearDown(() {
          settingsCtrl.dispose();
          spyParser.dispose();
        });

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: settingsCtrl,
              parserService: spyParser,
              triageRouter: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byKey(const Key('metadata_parser_model_select')),
            matching: find.text('Ollama — Qwen 3.5 9B (Local)'),
          ),
          findsOneWidget,
        );

        // Update Settings while MetadataParserView stays mounted (like IndexedStack).
        await settingsCtrl.updateSettings(
          settingsCtrl.settings.copyWith(
            triageEnabled: true,
            parserEndpoint: const LlmEndpointConfig(
              provider: LlmProviderType.gemini,
              baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
              modelId: 'gemini-3-flash',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
            triageEndpoint: const LlmEndpointConfig(
              provider: LlmProviderType.gemini,
              baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
              modelId: 'gemini-3.1-flash-lite',
              secretSlot: SecretStoreSlots.triageApiKey,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byKey(const Key('metadata_parser_model_select')),
            matching: find.text('Google Gemini — 3 Flash'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('metadata_parser_triage_select')),
            matching: find.text('Google Gemini — 3.1 Flash-Lite'),
          ),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pumpAndSettle();

        expect(spyParser.parseBatchCalls, 1);
        expect(spyParser.lastParseConfig?.provider, LlmProviderType.gemini);
        expect(spyParser.lastParseConfig?.modelId, 'gemini-3-flash');
        expect(spyParser.lastParseApiKey, 'AIza-gemini-parser-key');
        expect(router.capturedConfigs.last.triageEnabled, isTrue);
      },
    );

    testWidgets(
      'P0-1b: switching in-view dropdown to a different cloud provider than Settings never reads or sends configured API key and surfaces clear error',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final secretStore = _DelayedSecretStore();
        await secretStore.writeApiKey(
          SecretStoreSlots.parserApiKey,
          'AIza-gemini-secret-must-not-leak',
        );
        await secretStore.writeApiKey(
          SecretStoreSlots.triageApiKey,
          'AIza-gemini-triage-secret-must-not-leak',
        );

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: secretStore,
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.gemini,
              baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
              modelId: 'gemini-3-flash',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
        );
        final spyParser = _SpyParserService();
        addTearDown(() {
          settingsCtrl.dispose();
          spyParser.dispose();
        });

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: settingsCtrl,
              parserService: spyParser,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch in-view Parser dropdown from Gemini to OpenAI GPT-5.4 mini.
        await tester.tap(
          find.byKey(const Key('metadata_parser_model_select')).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('OpenAI — GPT-5.4 mini').last);
        await tester.pumpAndSettle();

        // Batch run must fail fast without reading or sending Gemini's API key.
        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pumpAndSettle();

        expect(secretStore.readSlots, isEmpty);
        expect(spyParser.parseBatchCalls, 0);
        expect(spyParser.lastParseApiKey, isNull);
        final errorBanner = find.byKey(
          const Key('metadata_parser_error_banner'),
        );
        expect(errorBanner, findsOneWidget);
        expect(
          find.descendant(
            of: errorBanner,
            matching: find.textContaining('Settings → AI Assistant'),
          ),
          findsOneWidget,
        );

        // Single-row rerun must also fail fast without reading or sending Gemini's API key.
        await tester.tap(
          find.byKey(const Key('metadata_rerun_row_track_1')).first,
        );
        await tester.pumpAndSettle();

        expect(secretStore.readSlots, isEmpty);
        expect(spyParser.parseBatchCalls, 0);
        expect(spyParser.lastParseApiKey, isNull);
        expect(errorBanner, findsOneWidget);
      },
    );
    testWidgets(
      'Audit MEDIUM #6a: disposing MetadataParserView mid-parse notifies onParsingStateChanged(false)',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
          ),
        );
        addTearDown(settingsCtrl.dispose);

        final parseCompleter = Completer<List<ParsedMetadataProposal>>();
        addTearDown(() {
          if (!parseCompleter.isCompleted) {
            parseCompleter.complete(const []);
          }
        });
        final parsingStates = <bool>[];

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: settingsCtrl,
              onParsingStateChanged: parsingStates.add,
              customParserExecutor: (batch, token) => parseCompleter.future,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();

        expect(parsingStates, [true]);

        // Unmount mid-parse
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        expect(parsingStates, [true, false]);

        parseCompleter.complete(const []);
        await tester.pump();
      },
    );

    test(
      'Audit MEDIUM #6b: MetadataProposalDraft.hasExplicitOverrides detects cleared Track #',
      () {
        const probe = MetadataProbeItem(
          itemId: 'track-clear-num',
          sourcePath: '/music/03.flac',
          relativePath: '03.flac',
          rawTitle: 'Song Title',
          rawArtist: 'Artist Name',
          rawAlbum: 'Album Title',
          trackNumber: 3,
        );
        final gateResult = const DeterministicMetadataGate().evaluate(probe);
        final draft = MetadataProposalDraft(
          probeItem: probe,
          gateResult: gateResult,
          title: 'Song Title',
          album: 'Album Title',
          trackNumber: 3,
          artists: const [ProposedArtistCredit(name: 'Artist Name')],
        );
        expect(draft.hasExplicitOverrides, isFalse);

        draft.trackNumber = null;
        expect(draft.hasExplicitOverrides, isTrue);
      },
    );

    testWidgets(
      'H2 Direction A: OpenAI-compatible gateway serving gemini-3-flash preserves configured endpoint and skips readApiKey for local providers',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final secretStore = _DelayedSecretStore();
        await secretStore.writeApiKey(
          SecretStoreSlots.parserApiKey,
          'sk-gateway-parser-key',
        );
        await secretStore.writeApiKey(
          SecretStoreSlots.triageApiKey,
          'sk-gateway-triage-key',
        );

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: secretStore,
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://gateway.example.com/v1',
              modelId: 'gemini-3-flash',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
            triageEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://gateway.example.com/v1',
              modelId: 'gemini-3.1-flash-lite',
              secretSlot: SecretStoreSlots.triageApiKey,
            ),
          ),
        );
        final spyParser = _SpyParserService()..markAllDirtyInTriage = true;
        final triageRouter = _CapturingTriageRouter()
          ..overrideMinBatchSizeForTriage = 1;
        addTearDown(() {
          settingsCtrl.dispose();
          spyParser.dispose();
        });

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: settingsCtrl,
              parserService: spyParser,
              triageRouter: triageRouter,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Batch run must preserve the OpenAI-compatible gateway endpoint verbatim
        // for both triage and parser stages.
        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('metadata_parser_error_banner')),
          findsNothing,
        );
        expect(spyParser.triageBatchCalls, 1);
        expect(
          spyParser.lastTriageConfig?.provider,
          LlmProviderType.openAiCompatible,
        );
        expect(
          spyParser.lastTriageConfig?.baseUrl,
          'https://gateway.example.com/v1',
        );
        expect(spyParser.lastTriageConfig?.modelId, 'gemini-3.1-flash-lite');
        expect(spyParser.lastTriageApiKey, 'sk-gateway-triage-key');
        expect(spyParser.parseBatchCalls, 1);
        expect(
          spyParser.lastParseConfig?.provider,
          LlmProviderType.openAiCompatible,
        );
        expect(
          spyParser.lastParseConfig?.baseUrl,
          'https://gateway.example.com/v1',
        );
        expect(spyParser.lastParseConfig?.modelId, 'gemini-3-flash');
        expect(spyParser.lastParseApiKey, 'sk-gateway-parser-key');

        // Single-row rerun must also preserve the gateway endpoint verbatim
        await tester.tap(
          find.byKey(const Key('metadata_rerun_row_track_1')).first,
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('metadata_parser_error_banner')),
          findsNothing,
        );
        expect(spyParser.parseBatchCalls, 2);
        expect(
          spyParser.lastParseConfig?.provider,
          LlmProviderType.openAiCompatible,
        );
        expect(
          spyParser.lastParseConfig?.baseUrl,
          'https://gateway.example.com/v1',
        );
        expect(spyParser.lastParseApiKey, 'sk-gateway-parser-key');

        // Local Ollama provider must skip readApiKey altogether
        final localSecrets = _DelayedSecretStore();
        await localSecrets.writeApiKey(
          SecretStoreSlots.parserApiKey,
          'unused-local-key',
        );
        final localCtrl = AiAssistantSettingsController(
          secretStore: localSecrets,
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.ollama,
              baseUrl: 'http://127.0.0.1:11434/v1',
              modelId: 'qwen3.5:9b',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
        );
        final localSpy = _SpyParserService();
        addTearDown(() {
          localCtrl.dispose();
          localSpy.dispose();
        });

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: localCtrl,
              parserService: localSpy,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('metadata_rerun_row_track_1')).first,
        );
        await tester.pumpAndSettle();

        expect(localSecrets.readSlots, isEmpty);
        expect(localSpy.parseBatchCalls, 2);
        expect(localSpy.lastParseApiKey, isNull);
      },
    );

    testWidgets(
      'H2 Direction B: switching OpenAI-compatible dropdown to a different vendor (DeepSeek) blocks execution without reading OpenAI API key',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final secretStore = _DelayedSecretStore();
        await secretStore.writeApiKey(
          SecretStoreSlots.parserApiKey,
          'sk-openai-secret-must-not-leak',
        );

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: secretStore,
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-5.4-nano',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
        );
        final spyParser = _SpyParserService();
        addTearDown(() {
          settingsCtrl.dispose();
          spyParser.dispose();
        });

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: settingsCtrl,
              parserService: spyParser,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch Parser dropdown from OpenAI to DeepSeek (also OpenAI-compatible)
        await tester.tap(
          find.byKey(const Key('metadata_parser_model_select')).first,
        );
        await tester.pumpAndSettle();
        final deepSeekOption = find.text('DeepSeek — DeepSeek Flash');
        final dropdownList = find.byWidgetPredicate(
          (w) =>
              w is ListView && w.key != const Key('metadata_parser_diff_list'),
        );
        final dropdownScrollable = find
            .descendant(of: dropdownList, matching: find.byType(Scrollable))
            .first;
        await tester.scrollUntilVisible(
          deepSeekOption,
          200,
          scrollable: dropdownScrollable,
        );
        await tester.pumpAndSettle();
        await tester.tap(deepSeekOption.last);
        await tester.pumpAndSettle();

        // Batch run must block and never read the OpenAI key
        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pumpAndSettle();

        expect(secretStore.readSlots, isEmpty);
        expect(spyParser.parseBatchCalls, 0);
        final errorBanner = find.byKey(
          const Key('metadata_parser_error_banner'),
        );
        expect(errorBanner, findsOneWidget);
        expect(
          find.descendant(
            of: errorBanner,
            matching: find.textContaining('Settings → AI Assistant'),
          ),
          findsOneWidget,
        );

        // Single-row rerun must also block without reading the OpenAI key
        await tester.tap(
          find.byKey(const Key('metadata_rerun_row_track_1')).first,
        );
        await tester.pumpAndSettle();

        expect(secretStore.readSlots, isEmpty);
        expect(spyParser.parseBatchCalls, 0);
        expect(errorBanner, findsOneWidget);
      },
    );

    testWidgets(
      'H3: custom parser and triage model IDs configured in Settings display in toolbar dropdowns instead of falling back',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.ollama,
              baseUrl: 'http://127.0.0.1:11434/v1',
              modelId: 'my-custom-qwen:14b',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
            triageEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini-custom',
              secretSlot: SecretStoreSlots.triageApiKey,
            ),
          ),
        );
        addTearDown(settingsCtrl.dispose);

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: settingsCtrl,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final parserSelect = find.byKey(
          const Key('metadata_parser_model_select'),
        );
        expect(
          find.descendant(
            of: parserSelect,
            matching: find.textContaining('my-custom-qwen:14b'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: parserSelect,
            matching: find.text('Ollama — Qwen 3.5 9B (Local)'),
          ),
          findsNothing,
        );

        final triageSelect = find.byKey(
          const Key('metadata_parser_triage_select'),
        );
        expect(
          find.descendant(
            of: triageSelect,
            matching: find.textContaining('gpt-4.1-mini-custom'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: triageSelect,
            matching: find.text('Off (Direct to Parser)'),
          ),
          findsNothing,
        );
      },
    );

    testWidgets(
      'M7: widening commonRoot refreshes draft.probeItem.relativePath while preserving manual edits and approval state',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var latestDrafts = <MetadataProposalDraft>[];
        const initialItem = MetadataProbeItem(
          itemId: '/music/album_a/01.flac',
          sourcePath: '/music/album_a/01.flac',
          relativePath: '01.flac',
          rawTitle: 'Original Title',
          rawArtist: 'Artist A',
          rawAlbum: 'Album A',
        );

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: const [initialItem],
              commonRoot: '/music/album_a',
              onDraftsChanged: (drafts) => latestDrafts = drafts,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Manually edit title and uncheck approval
        final titleInput = find
            .byKey(const Key('metadata_title_input_/music/album_a/01.flac'))
            .first;
        await tester.enterText(titleInput, 'User Edited Title');
        await tester.tap(
          find
              .byKey(
                const Key('metadata_approve_checkbox_/music/album_a/01.flac'),
              )
              .first,
        );
        await tester.pumpAndSettle();

        expect(latestDrafts.single.title, 'User Edited Title');
        expect(latestDrafts.single.approved, isFalse);
        expect(latestDrafts.single.probeItem.relativePath, '01.flac');

        // Simulate commonRoot widening to /music when another folder is enqueued
        const widenedItem = MetadataProbeItem(
          itemId: '/music/album_a/01.flac',
          sourcePath: '/music/album_a/01.flac',
          relativePath: 'album_a/01.flac',
          rawTitle: 'Original Title',
          rawArtist: 'Artist A',
          rawAlbum: 'Album A',
        );

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: const [widenedItem],
              commonRoot: '/music',
              onDraftsChanged: (drafts) => latestDrafts = drafts,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(latestDrafts.single.probeItem.relativePath, 'album_a/01.flac');
        expect(latestDrafts.single.title, 'User Edited Title');
        expect(latestDrafts.single.approved, isFalse);
        expect(latestDrafts.single.isManuallyEdited, isTrue);
      },
    );

    testWidgets(
      'M8: didUpdateWidget cancels active batch and single-row tokens when owned parserService is replaced',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
          ),
        );
        final replacementService = _SpyParserService();
        addTearDown(() {
          settingsCtrl.dispose();
          replacementService.dispose();
        });

        // 1) Batch token cancellation when owned parserService is replaced
        CancellationToken? batchToken;
        final batchCompleter = Completer<List<ParsedMetadataProposal>>();
        addTearDown(() {
          if (!batchCompleter.isCompleted) {
            batchCompleter.complete(const []);
          }
        });
        Future<List<ParsedMetadataProposal>> batchExecutor(
          List<MetadataProbeItem> batch,
          CancellationToken token,
        ) {
          batchToken = token;
          return batchCompleter.future;
        }

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: settingsCtrl,
              customParserExecutor: batchExecutor,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();
        expect(batchToken, isNotNull);
        expect(batchToken!.isCancelled, isFalse);

        // Swap parserService from null (owned) to replacementService while
        // keeping the exact same customParserExecutor reference.
        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: settingsCtrl,
              parserService: replacementService,
              customParserExecutor: batchExecutor,
            ),
          ),
        );
        await tester.pump();
        expect(batchToken!.isCancelled, isTrue);

        batchCompleter.complete(const []);
        await tester.pumpAndSettle();

        // 2) Single-row token cancellation when owned parserService is replaced
        CancellationToken? singleToken;
        final singleCompleter = Completer<List<ParsedMetadataProposal>>();
        addTearDown(() {
          if (!singleCompleter.isCompleted) {
            singleCompleter.complete(const []);
          }
        });
        Future<List<ParsedMetadataProposal>> singleExecutor(
          List<MetadataProbeItem> batch,
          CancellationToken token,
        ) {
          singleToken = token;
          return singleCompleter.future;
        }

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: settingsCtrl,
              parserService: null,
              customParserExecutor: singleExecutor,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_rerun_row_track_1')).first,
        );
        await tester.pump();
        expect(singleToken, isNotNull);
        expect(singleToken!.isCancelled, isFalse);

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: settingsCtrl,
              parserService: replacementService,
              customParserExecutor: singleExecutor,
            ),
          ),
        );
        await tester.pump();
        expect(singleToken!.isCancelled, isTrue);

        singleCompleter.complete(const []);
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'Wave 2A #1: large queue is truly virtualized in a single ListView.builder',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final manyItems = <MetadataProbeItem>[
          for (var i = 0; i < 60; i++)
            MetadataProbeItem(
              itemId: 'item_$i',
              sourcePath: '/music/album/track_$i.flac',
              relativePath: 'album/track_$i.flac',
              rawTitle: 'Track $i',
              rawArtist: 'Artist $i',
              rawAlbum: 'Album',
            ),
        ];

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(items: manyItems, groupByTopLevelFolder: true),
          ),
        );
        await tester.pumpAndSettle();

        // First item is rendered, but item 59 far below the viewport must NOT be built yet
        expect(
          find.byKey(const Key('metadata_diff_row_item_0')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('metadata_diff_row_item_59')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'Wave 2A #4: passes maxTotalCalls and maxEstimatedUsd from AiAssistantSettings to AdaptiveTriageConfig',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: _DelayedSecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            maxTotalCalls: 42,
            maxEstimatedUsd: 1.75,
          ),
        );
        addTearDown(settingsCtrl.dispose);

        final router = _CapturingTriageRouter();
        final spyParser = _SpyParserService();
        addTearDown(spyParser.dispose);

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: settingsCtrl,
              triageRouter: router,
              parserService: spyParser,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pumpAndSettle();

        expect(router.capturedConfigs, isNotEmpty);
        expect(router.capturedConfigs.last.maxTotalCalls, 42);
        expect(
          router.capturedConfigs.last.maxEstimatedUsd,
          closeTo(1.75, 1e-9),
        );
      },
    );

    testWidgets(
      'Wave 2A #7: parserService swap cancels external tokens, empty single-row parse shows error, and onOpenAiSettings is wired',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var openSettingsCalls = 0;

        // 1. Offline notice shows AI Settings button when onOpenAiSettings is provided
        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              onOpenAiSettings: () => openSettingsCalls++,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_parser_open_ai_settings_btn')).first,
        );
        await tester.pump();
        expect(openSettingsCalls, 1);

        // 2. External parserService swap cancels active token unconditionally
        final settingsCtrl = AiAssistantSettingsController(
          secretStore: _DelayedSecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(enabled: true),
        );
        addTearDown(settingsCtrl.dispose);

        final spyA = _SpyParserService()..parseGate = Completer<void>();
        final spyB = _SpyParserService()..returnEmptyProposals = true;
        addTearDown(() {
          if (!spyA.parseGate!.isCompleted) spyA.parseGate!.complete();
          spyA.dispose();
          spyB.dispose();
        });

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: settingsCtrl,
              parserService: spyA,
              onOpenAiSettings: () => openSettingsCalls++,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('metadata_rerun_row_track_1')).first,
        );
        await tester.pump();
        final firstToken = spyA.lastParseToken;
        expect(firstToken, isNotNull);
        expect(firstToken!.isCancelled, isFalse);

        // Swap external parserService A -> B
        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: settingsCtrl,
              parserService: spyB,
              onOpenAiSettings: () => openSettingsCalls++,
            ),
          ),
        );
        await tester.pump();
        expect(firstToken.isCancelled, isTrue);

        // Complete spyA so single-row run finishes cleanly
        spyA.parseGate!.complete();
        await tester.pumpAndSettle();

        // 3. Single-row parse returning empty result shows user-visible error + Open AI Settings button
        await tester.tap(
          find.byKey(const Key('metadata_rerun_row_track_1')).first,
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('metadata_parser_error_banner')),
          findsOneWidget,
        );
        expect(
          find.textContaining('returned no metadata proposal'),
          findsOneWidget,
        );
        await tester.tap(
          find
              .byKey(const Key('metadata_parser_error_open_ai_settings_btn'))
              .first,
        );
        await tester.pump();
        expect(openSettingsCalls, 2);
      },
    );

    testWidgets(
      'Lifecycle #3: updating libraryContext on unedited Tier 0 item with changed cleanedTitle defers controller text mutation without build-phase FlutterError',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const item = MetadataProbeItem(
          itemId: 'tier0_clean_title',
          sourcePath: '/music/01.flac',
          relativePath: '01.flac',
          rawTitle: 'Sunset (feat. Guest Artist)',
          rawArtist: 'Main Artist',
          rawAlbum: 'Evening',
        );

        // Seed an unedited Tier 0 draft whose title differs from the cleanedTitle
        // produced when Tier 0 re-evaluates ("Sunset").
        final initialDraft = MetadataProposalDraft(
          probeItem: item,
          gateResult: const GateEvaluationResult(
            itemId: 'tier0_clean_title',
            verdict: GateVerdict.candidateForAi,
            reasons: <String>['title_feat'],
          ),
          title: 'Sunset (feat. Guest Artist)',
          album: 'Evening',
          artists: const [
            ProposedArtistCredit(
              name: 'Main Artist',
              role: ArtistCreditRole.main,
            ),
          ],
          isFromAi: false,
          isManuallyEdited: false,
        );

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: const [item],
              initialDrafts: {'tier0_clean_title': initialDraft},
              libraryContext: KnownLibraryContext.empty,
            ),
          ),
        );
        await tester.pumpAndSettle();

        EditableText titleEditable() => tester.widget<EditableText>(
          find.descendant(
            of: find
                .byKey(const Key('metadata_title_input_tier0_clean_title'))
                .first,
            matching: find.byType(EditableText),
          ),
        );
        expect(titleEditable().controller.text, 'Sunset (feat. Guest Artist)');

        // Updating libraryContext triggers reevaluateUneditedTier0 -> cleanedTitle becomes "Sunset".
        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: const [item],
              initialDrafts: {'tier0_clean_title': initialDraft},
              libraryContext: KnownLibraryContext(
                artistNames: ['Main Artist', 'Guest Artist'],
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);

        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(titleEditable().controller.text, 'Sunset');
      },
    );

    testWidgets(
      'Wave 1D #5: _buildProgressOrErrorBanner stacks responsively on 360px narrow viewport without RenderFlex overflow',
      (tester) async {
        tester.view.physicalSize = const Size(360, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: _DelayedSecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(enabled: true),
        );
        addTearDown(settingsCtrl.dispose);

        var openedSettings = 0;
        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: _sampleProbeItems(),
              aiSettingsController: settingsCtrl,
              onOpenAiSettings: () => openedSettings++,
              customParserExecutor: (batch, token) async {
                throw Exception(
                  'Authentication failed: invalid API key for configured cloud endpoint',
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
        expect(
          find.byKey(const Key('metadata_parser_error_banner')),
          findsOneWidget,
        );
        expect(
          find
              .byKey(const Key('metadata_parser_error_open_ai_settings_btn'))
              .first,
          findsOneWidget,
        );

        await tester.tap(
          find
              .byKey(const Key('metadata_parser_error_open_ai_settings_btn'))
              .first,
        );
        await tester.pump();
        expect(openedSettings, 1);

        await tester.tap(find.text('Dismiss').first);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('metadata_parser_error_banner')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'artist role chips expose button Semantics labels and support keyboard activation',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final items = <MetadataProbeItem>[
          const MetadataProbeItem(
            itemId: 'chip-a11y-1',
            sourcePath: '/music/test.flac',
            relativePath: 'test.flac',
            rawTitle: 'Test Track',
            rawArtist: 'Miles Davis',
            rawArtists: <String>['Miles Davis'],
          ),
        ];

        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: items,
              libraryContext: KnownLibraryContext(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final semanticsHandle = tester.ensureSemantics();
        try {
          final roleFinder = find.bySemanticsLabel('Role for Miles Davis');
          final removeFinder = find.bySemanticsLabel('Remove Miles Davis');
          expect(roleFinder, findsOneWidget);
          expect(removeFinder, findsOneWidget);

          // Verify button semantics flags, tap action, and active role value are exposed on chip targets.
          final roleSemantics = tester.getSemantics(roleFinder);
          expect(roleSemantics.flagsCollection.isButton, isTrue);
          expect(
            roleSemantics.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
          );
          expect(roleSemantics.value, 'Main');
          expect(
            tester.getSemantics(removeFinder).flagsCollection.isButton,
            isTrue,
          );

          // Focus role dropdown trigger and open via Enter key, then choose Featured.
          await tester.ensureVisible(roleFinder);
          await tester.pumpAndSettle();
          final roleSelectNode = Focus.of(
            tester.element(
              find
                  .descendant(
                    of: roleFinder,
                    matching: find.byType(GestureDetector),
                  )
                  .first,
            ),
          );
          roleSelectNode.requestFocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          final featuredOption = find.text('Featured').last;
          expect(featuredOption, findsOneWidget);
          await tester.tap(featuredOption, warnIfMissed: false);
          await tester.pumpAndSettle();
          expect(
            find.descendant(
              of: find.byKey(
                const Key('metadata_artist_chip_chip-a11y-1_miles davis'),
              ),
              matching: find.text('Featured'),
            ),
            findsOneWidget,
          );
          expect(tester.getSemantics(roleFinder).value, 'Featured');

          // Focus remove target and activate via Space key.
          final removeNode = Focus.of(
            tester.element(
              find
                  .descendant(
                    of: removeFinder,
                    matching: find.byType(GestureDetector),
                  )
                  .first,
            ),
          );
          removeNode.requestFocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.space);
          await tester.pumpAndSettle();
          expect(find.bySemanticsLabel('Remove Miles Davis'), findsNothing);
        } finally {
          semanticsHandle.dispose();
        }
      },
    );

    test(
      'H3: applyAiProposal prunes stale detectedAliases and toApprovedAliasInputs excludes unmatched canonical artists',
      () {
        final draft = MetadataProposalDraft(
          probeItem: const MetadataProbeItem(
            itemId: 'h3-1',
            sourcePath: '/m/track.flac',
            relativePath: 'track.flac',
            rawArtist: 'ヨルシカ',
            rawTitle: 'Track',
          ),
          gateResult: const GateEvaluationResult(
            itemId: 'h3-1',
            verdict: GateVerdict.candidateForAi,
            reasons: <String>['test'],
          ),
          title: 'Track',
          artists: <ProposedArtistCredit>[
            const ProposedArtistCredit(
              name: 'Yorushika',
              role: ArtistCreditRole.main,
            ),
          ],
        );
        draft.applyAiProposal(
          const ParsedMetadataProposal(
            itemId: 'h3-1',
            title: 'Track',
            artists: <ProposedArtistCredit>[
              ProposedArtistCredit(
                name: 'Yorushika',
                role: ArtistCreditRole.main,
              ),
            ],
            detectedAliases: <DetectedAliasProposal>[
              DetectedAliasProposal(alias: 'ヨルシカ', canonicalName: 'Yorushika'),
              DetectedAliasProposal(
                alias: 'Ghost Alias',
                canonicalName: 'Hallucinated Artist',
              ),
            ],
          ),
        );
        expect(draft.aliasApprovals, hasLength(1));
        expect(draft.aliasApprovals.single.canonicalArtistName, 'Yorushika');

        // Manually inject a stale alias and verify toApprovedAliasInputs excludes it.
        draft.aliasApprovals.add(
          AliasApprovalItem(
            aliasName: 'Old Alias',
            canonicalArtistName: 'Removed Artist',
            source: 'llm_confirmed',
            approved: true,
          ),
        );
        final withoutLibrary = draft.toApprovedAliasInputs();
        expect(withoutLibrary, hasLength(1));
        expect(withoutLibrary.single.canonicalArtistName, 'Yorushika');

        final withLibrary = draft.toApprovedAliasInputs(
          knownNormalizedArtistNames: const <String>{'removed artist'},
        );
        expect(withLibrary, hasLength(2));
      },
    );

    testWidgets(
      'M13: _addArtistCredit deduplicates by normalized artist name and clears input',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var latestDrafts = <MetadataProposalDraft>[];
        await tester.pumpWidget(
          _wrapResponsiveApp(
            MetadataParserView(
              items: const <MetadataProbeItem>[
                MetadataProbeItem(
                  itemId: 'm13-1',
                  sourcePath: '/m/blue.flac',
                  relativePath: 'blue.flac',
                  rawArtist: 'Miles Davis',
                  rawTitle: 'Blue in Green',
                ),
              ],
              onDraftsChanged: (drafts) => latestDrafts = drafts,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final inputFinder = find.byKey(
          const Key('metadata_add_artist_input_m13-1'),
        );
        final addBtnFinder = find
            .byKey(const Key('metadata_add_artist_btn_m13-1'))
            .first;
        await tester.enterText(inputFinder, '  miles   davis  ');
        await tester.pump();
        await tester.tap(addBtnFinder);
        await tester.pumpAndSettle();

        expect(latestDrafts.single.artists, hasLength(1));
        final editable = tester.widget<EditableText>(
          find.descendant(of: inputFinder, matching: find.byType(EditableText)),
        );
        expect(editable.controller.text, isEmpty);
      },
    );
  });
}
