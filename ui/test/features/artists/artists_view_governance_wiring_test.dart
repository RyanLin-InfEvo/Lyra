// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/features/artists/artist_cleanup_workbench.dart';
import 'package:ui/features/artists/artist_split_pane.dart';
import 'package:ui/features/artists/artists_view.dart';
import 'package:ui/design_system/widgets/lyra_button.dart';
import 'package:ui/design_system/widgets/lyra_tooltip.dart';
import 'package:ui/features/artists/merge_artist_dialog.dart';
import 'package:ui/features/artists/split_artist_dialog.dart';
import 'package:ui/features/models/artist.dart';
import 'package:ui/features/models/artist_governance.dart';
import 'package:ui/features/models/image_asset.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/services/music_service.dart';
import 'package:ui/features/settings/services/preferences_service.dart';

class _FakeArtistsViewMusicService
    implements MusicService, ArtistGovernanceService {
  Future<List<Track>> Function(String artistId)? onGetArtistTracks;
  Future<MergeArtistPreview> Function({
    required String targetArtistId,
    required List<String> sourceArtistIds,
    required bool recordSourceNamesAsAliases,
    required bool preferTargetRoleOnConflict,
  })?
  onPreviewMerge;
  Future<MergeArtistResult> Function({
    required String targetArtistId,
    required List<String> sourceArtistIds,
    required bool recordSourceNamesAsAliases,
    required bool preferTargetRoleOnConflict,
  })?
  onMergeArtist;
  Future<SplitArtistResult> Function({
    required String sourceArtistId,
    required List<TrackArtistInput> targets,
    List<AliasRecordInput>? aliasesToRecord,
    required bool deleteSourceIfEmpty,
    List<String>? trackIds,
  })?
  onSplitArtist;

  final ValueNotifier<int> _coverRevision = ValueNotifier<int>(0);

  void dispose() {
    _coverRevision.dispose();
  }

  @override
  ValueListenable<int> get coverRevision => _coverRevision;

  @override
  Future<ImageAsset?> getArtistCover(String artistId) async => null;

  @override
  Future<List<Track>> getArtistTracks(String artistId) {
    if (onGetArtistTracks != null) return onGetArtistTracks!(artistId);
    return Future<List<Track>>.value(const <Track>[]);
  }

  @override
  Future<MergeArtistPreview> getMergeArtistPreview({
    required String targetArtistId,
    required List<String> sourceArtistIds,
    bool recordSourceNamesAsAliases = true,
    bool preferTargetRoleOnConflict = true,
  }) {
    if (onPreviewMerge != null) {
      return onPreviewMerge!(
        targetArtistId: targetArtistId,
        sourceArtistIds: sourceArtistIds,
        recordSourceNamesAsAliases: recordSourceNamesAsAliases,
        preferTargetRoleOnConflict: preferTargetRoleOnConflict,
      );
    }
    return Future<MergeArtistPreview>.value(
      const MergeArtistPreview(
        migratedTrackCount: 1,
        mergedImageCount: 0,
        mergedTagCount: 0,
        mergedTextCount: 0,
        aliasesToAdd: <String>[],
      ),
    );
  }

  @override
  Future<MergeArtistResult> mergeArtist({
    required String targetArtistId,
    required List<String> sourceArtistIds,
    bool recordSourceNamesAsAliases = true,
    bool preferTargetRoleOnConflict = true,
  }) {
    if (onMergeArtist != null) {
      return onMergeArtist!(
        targetArtistId: targetArtistId,
        sourceArtistIds: sourceArtistIds,
        recordSourceNamesAsAliases: recordSourceNamesAsAliases,
        preferTargetRoleOnConflict: preferTargetRoleOnConflict,
      );
    }
    return Future<MergeArtistResult>.value(
      MergeArtistResult(
        targetArtistId: targetArtistId,
        mergedSourceArtistIds: sourceArtistIds,
        migratedTrackCount: 1,
      ),
    );
  }

  @override
  Future<SplitArtistResult> splitArtist({
    required String sourceArtistId,
    required List<TrackArtistInput> targets,
    List<AliasRecordInput>? aliasesToRecord,
    bool deleteSourceIfEmpty = true,
    List<String>? trackIds,
  }) {
    if (onSplitArtist != null) {
      return onSplitArtist!(
        sourceArtistId: sourceArtistId,
        targets: targets,
        aliasesToRecord: aliasesToRecord,
        deleteSourceIfEmpty: deleteSourceIfEmpty,
        trackIds: trackIds,
      );
    }
    return Future<SplitArtistResult>.value(
      SplitArtistResult(
        sourceArtistId: sourceArtistId,
        sourceDeleted: deleteSourceIfEmpty,
        affectedTrackCount: 1,
      ),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PlainNonGovernanceMusicService implements MusicService {
  final ValueNotifier<int> _coverRevision = ValueNotifier<int>(0);

  void dispose() {
    _coverRevision.dispose();
  }

  @override
  ValueListenable<int> get coverRevision => _coverRevision;

  @override
  Future<ImageAsset?> getArtistCover(String artistId) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _wrapArtistsView(
  Widget child, {
  ThemeMode themeMode = ThemeMode.dark,
  double textScaleFactor = 1.0,
  ValueNotifier<ThemeMode>? themeModeNotifier,
  LyraPerformanceConfig performance = const LyraPerformanceConfig.high(),
}) {
  final isDark = themeMode == ThemeMode.dark;
  final effectiveNotifier =
      themeModeNotifier ?? ValueNotifier<ThemeMode>(themeMode);
  if (themeModeNotifier == null) {
    addTearDown(effectiveNotifier.dispose);
  }
  final tokens = isDark ? LyraThemeTokens.dark() : LyraThemeTokens.light();
  final shadTheme = ShadThemeData(
    brightness: isDark ? Brightness.dark : Brightness.light,
    colorScheme: isDark
        ? const ShadSlateColorScheme.dark()
        : const ShadSlateColorScheme.light(),
  );

  return ShadApp(
    themeMode: themeMode,
    theme: shadTheme,
    darkTheme: shadTheme,
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScaleFactor)),
        child: LyraDesignSystemScope(
          factory: const ShadcnFactory(),
          tokens: tokens,
          themeModeNotifier: effectiveNotifier,
          performance: performance,
          child: Scaffold(body: child),
        ),
      ),
    ),
  );
}

void main() {
  const sampleArtists = <Artist>[
    Artist(id: 'a1', name: 'Alice; Bob'),
    Artist(id: 'a2', name: 'Radiohead'),
    Artist(id: 'a3', name: 'Radio Head'),
  ];

  group('ArtistsView governance wiring', () {
    testWidgets(
      'hides built-in governance controls when musicService is provided without onLibraryMutated',
      (tester) async {
        final service = _FakeArtistsViewMusicService();
        addTearDown(service.dispose);
        final prefs = InMemoryPreferencesService();

        await tester.pumpWidget(
          _wrapArtistsView(
            ArtistsView(
              artists: sampleArtists,
              viewMode: ArtistViewMode.list,
              musicService: service,
              preferencesService: prefs,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('artists_cleanup_button')), findsNothing);

        // Right-clicking an artist row should not expose built-in Split without onLibraryMutated.
        final rowFinder = find.text('Alice; Bob');
        await tester.tap(rowFinder, buttons: kSecondaryMouseButton);
        await tester.pumpAndSettle();
        expect(find.text('Split / Normalize Artist...'), findsNothing);
      },
    );

    testWidgets(
      'shows built-in governance controls when musicService and onLibraryMutated are provided and guards double-tap',
      (tester) async {
        final service = _FakeArtistsViewMusicService();
        addTearDown(service.dispose);
        final prefs = InMemoryPreferencesService();

        await tester.pumpWidget(
          _wrapArtistsView(
            ArtistsView(
              artists: sampleArtists,
              viewMode: ArtistViewMode.list,
              musicService: service,
              preferencesService: prefs,
              onLibraryMutated: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        final cleanupBtn = find
            .byKey(const Key('artists_cleanup_button'))
            .first;
        expect(cleanupBtn, findsOneWidget);

        // Rapid double-tap before settling must only open one workbench dialog.
        await tester.tap(cleanupBtn);
        await tester.tap(cleanupBtn, warnIfMissed: false);
        await tester.pumpAndSettle();

        expect(find.byType(ArtistCleanupWorkbench), findsOneWidget);

        // Closing once should dismiss the only dialog route cleanly.
        await tester.tap(
          find.byKey(const Key('artist_cleanup_close_btn')).first,
        );
        await tester.pumpAndSettle();
        expect(find.byType(ArtistCleanupWorkbench), findsNothing);
      },
    );

    testWidgets(
      'batch Merge Artists button is disabled for 1 artist, enabled for 2+, clears selection, and catches async onLibraryMutated errors',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final service = _FakeArtistsViewMusicService();
        addTearDown(service.dispose);
        final prefs = InMemoryPreferencesService();

        final reportedErrors = <FlutterErrorDetails>[];
        var mutatedCalls = 0;
        await tester.pumpWidget(
          _wrapArtistsView(
            ArtistsView(
              artists: sampleArtists,
              viewMode: ArtistViewMode.list,
              musicService: service,
              preferencesService: prefs,
              onLibraryMutated: () async {
                mutatedCalls++;
                throw StateError('async parent reload failed');
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Ctrl+click 1 artist -> batch toolbar appears with Merge disabled.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.tap(find.text('Radiohead'));
        await tester.pumpAndSettle();

        final mergeBtn = find
            .byKey(const Key('batch_merge_artists_button'))
            .first;
        expect(mergeBtn, findsOneWidget);
        final mergeButtonWidget = tester.widget<LyraButton>(mergeBtn);
        expect(mergeButtonWidget.onPressed, isNull);
        final tooltipWidget = tester.widget<LyraTooltip>(
          find.ancestor(of: mergeBtn, matching: find.byType(LyraTooltip)).first,
        );
        expect(tooltipWidget.message, 'Select at least 2 artists to merge');
        await tester.tap(mergeBtn, warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(find.byType(MergeArtistDialog), findsNothing);

        // Ctrl+click 2nd artist -> Merge enabled.
        await tester.tap(find.text('Radio Head'));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        final enabledTooltipWidget = tester.widget<LyraTooltip>(
          find.ancestor(of: mergeBtn, matching: find.byType(LyraTooltip)).first,
        );
        expect(
          enabledTooltipWidget.message,
          'Merge selected artists into one canonical artist',
        );

        await tester.tap(mergeBtn);
        await tester.pumpAndSettle();
        expect(find.byType(MergeArtistDialog), findsOneWidget);

        // Confirm merge -> clears selection, invokes onLibraryMutated, reports async error safely.
        final previousOnError = FlutterError.onError;
        FlutterError.onError = reportedErrors.add;
        try {
          await tester.tap(
            find.byKey(const Key('merge_artist_submit_btn')).first,
          );
          await tester.pumpAndSettle();
        } finally {
          FlutterError.onError = previousOnError;
        }

        expect(mutatedCalls, 1);
        expect(reportedErrors, hasLength(1));
        expect(find.byKey(const Key('batch_action_toolbar')), findsNothing);
      },
    );

    testWidgets(
      'header with Clean Up Artists renders without overflow across 360px, 560px, 620px, and 800px viewports at 2.0x text scale',
      (tester) async {
        final prefs = InMemoryPreferencesService();
        addTearDown(tester.view.reset);

        for (final width in <double>[360, 560, 620, 800]) {
          tester.view.physicalSize = Size(width, 800);
          tester.view.devicePixelRatio = 1.0;

          await tester.pumpWidget(
            _wrapArtistsView(
              ArtistsView(
                artists: sampleArtists,
                viewMode: ArtistViewMode.list,
                preferencesService: prefs,
                onOpenCleanupWorkbench: () {},
              ),
              textScaleFactor: 2.0,
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const Key('artists_cleanup_button')).first,
            findsOneWidget,
          );
        }
      },
    );

    testWidgets(
      'Split / Normalize Artist context menu item wires cleanly in List, Card, and Split views',
      (tester) async {
        final prefs = InMemoryPreferencesService();
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final splitInvocations = <String>[];

        for (final mode in <ArtistViewMode>[
          ArtistViewMode.list,
          ArtistViewMode.card,
          ArtistViewMode.split,
        ]) {
          splitInvocations.clear();
          await prefs.setArtistsViewMode(mode);
          await tester.pumpWidget(
            _wrapArtistsView(
              ArtistsView(
                key: ValueKey<ArtistViewMode>(mode),
                artists: sampleArtists,
                viewMode: mode,
                preferencesService: prefs,
                artistSplitDataBuilder: (_) =>
                    const ArtistSplitData(albums: [], tracks: []),
                onSplitArtist: (artist) => splitInvocations.add(artist.id),
              ),
            ),
          );
          await tester.pumpAndSettle();

          if (mode == ArtistViewMode.list) {
            final rowFinder = find.text('Alice; Bob').first;
            await tester.tap(rowFinder, buttons: kSecondaryMouseButton);
          } else if (mode == ArtistViewMode.card) {
            final cardFinder = find.text('Alice; Bob').first;
            await tester.tap(cardFinder, buttons: kSecondaryMouseButton);
          } else {
            final splitMoreFinder = find.byKey(
              const Key('artist_split_more_button'),
            );
            await tester.tap(splitMoreFinder.first);
          }
          await tester.pumpAndSettle();

          expect(find.text('Split / Normalize Artist...'), findsOneWidget);
          await tester.tap(find.text('Split / Normalize Artist...'));
          await tester.pumpAndSettle();

          expect(splitInvocations, <String>['a1']);
        }
      },
    );

    testWidgets(
      'batch Merge Artists toolbar renders without overflow at 2.0x text scale across 360px, 560px, and 1200px viewports',
      (tester) async {
        final service = _FakeArtistsViewMusicService();
        addTearDown(service.dispose);
        final prefs = InMemoryPreferencesService();
        addTearDown(tester.view.reset);

        for (final width in <double>[360, 560, 1200]) {
          tester.view.physicalSize = Size(width, 800);
          tester.view.devicePixelRatio = 1.0;

          await tester.pumpWidget(
            _wrapArtistsView(
              ArtistsView(
                key: ValueKey<double>(width),
                artists: sampleArtists,
                viewMode: ArtistViewMode.list,
                musicService: service,
                preferencesService: prefs,
                onLibraryMutated: () {},
              ),
              textScaleFactor: 2.0,
            ),
          );
          await tester.pumpAndSettle();

          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          await tester.tap(find.text('Radiohead').first);
          await tester.tap(find.text('Radio Head').first);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const Key('batch_merge_artists_button')).first,
            findsOneWidget,
          );
        }
      },
    );

    testWidgets(
      'built-in SplitArtistDialog propagates allCatalogArtists/aliasesByAlias, catches sync onLibraryMutated error, and allows re-opening',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final service = _FakeArtistsViewMusicService();
        addTearDown(service.dispose);
        final prefs = InMemoryPreferencesService();
        const filteredArtists = <Artist>[Artist(id: 'a1', name: 'Alice; Bob')];
        const fullCatalog = <Artist>[
          Artist(id: 'a1', name: 'Alice; Bob'),
          Artist(id: 'a2', name: 'Alice'),
          Artist(id: 'a3', name: 'Bob'),
        ];
        const aliases = <String, List<String>>{
          'ally': <String>['Alice'],
        };

        final reportedErrors = <FlutterErrorDetails>[];
        var mutatedCount = 0;

        await tester.pumpWidget(
          _wrapArtistsView(
            ArtistsView(
              artists: filteredArtists,
              allCatalogArtists: fullCatalog,
              aliasesByAlias: aliases,
              viewMode: ArtistViewMode.list,
              musicService: service,
              preferencesService: prefs,
              onLibraryMutated: () {
                mutatedCount++;
                throw StateError('sync parent reload failed');
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open built-in SplitArtistDialog via context menu.
        await tester.tap(
          find.text('Alice; Bob').first,
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Split / Normalize Artist...'));
        await tester.pumpAndSettle();

        final dialog = tester.widget<SplitArtistDialog>(
          find.byType(SplitArtistDialog),
        );
        expect(dialog.allArtists, fullCatalog);
        expect(dialog.aliasesByAlias, aliases);

        final previousOnError = FlutterError.onError;
        FlutterError.onError = reportedErrors.add;
        try {
          await tester.tap(
            find.byKey(const Key('split_artist_submit_btn')).first,
          );
          await tester.pumpAndSettle();
        } finally {
          FlutterError.onError = previousOnError;
        }

        expect(mutatedCount, 1);
        expect(reportedErrors, hasLength(1));
        expect(find.byType(SplitArtistDialog), findsNothing);

        // Verify _isGovernanceDialogOpen reset cleanly and dialog can re-open.
        await tester.tap(find.byKey(const Key('artists_cleanup_button')).first);
        await tester.pumpAndSettle();
        expect(find.byType(ArtistCleanupWorkbench), findsOneWidget);
        final workbench = tester.widget<ArtistCleanupWorkbench>(
          find.byType(ArtistCleanupWorkbench),
        );
        expect(workbench.artists, fullCatalog);
        expect(workbench.aliasesByAlias, aliases);
      },
    );

    testWidgets(
      'explicit governance callbacks take precedence over built-in dialogs and barrier tap does not dismiss MergeArtistDialog mid-submit',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final service = _FakeArtistsViewMusicService();
        addTearDown(service.dispose);
        final prefs = InMemoryPreferencesService();
        var cleanupOverrideCalled = false;
        List<Artist>? mergeOverrideArtists;
        Artist? splitOverrideArtist;

        await tester.pumpWidget(
          _wrapArtistsView(
            ArtistsView(
              artists: sampleArtists,
              viewMode: ArtistViewMode.list,
              musicService: service,
              preferencesService: prefs,
              onLibraryMutated: () {},
              onOpenCleanupWorkbench: () => cleanupOverrideCalled = true,
              onBatchMergeArtists: (list) => mergeOverrideArtists = list,
              onSplitArtist: (artist) => splitOverrideArtist = artist,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('artists_cleanup_button')).first);
        await tester.pumpAndSettle();
        expect(cleanupOverrideCalled, isTrue);
        expect(find.byType(ArtistCleanupWorkbench), findsNothing);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.tap(find.text('Radiohead').first);
        await tester.tap(find.text('Radio Head').first);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('batch_merge_artists_button')).first,
        );
        await tester.pumpAndSettle();
        expect(mergeOverrideArtists, hasLength(2));
        expect(find.byType(MergeArtistDialog), findsNothing);

        await tester.tap(
          find.text('Alice; Bob').first,
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Split / Normalize Artist...'));
        await tester.pumpAndSettle();
        expect(splitOverrideArtist?.id, 'a1');
        expect(find.byType(SplitArtistDialog), findsNothing);

        // Now verify built-in MergeArtistDialog is not dismissed by barrier tap mid-submit.
        final mergeCompleter = Completer<MergeArtistResult>();
        service.onMergeArtist =
            ({
              required targetArtistId,
              required sourceArtistIds,
              required recordSourceNamesAsAliases,
              required preferTargetRoleOnConflict,
            }) => mergeCompleter.future;

        var mutatedCount = 0;
        await tester.pumpWidget(
          _wrapArtistsView(
            ArtistsView(
              key: const ValueKey<String>('builtin_merge'),
              artists: sampleArtists,
              viewMode: ArtistViewMode.list,
              musicService: service,
              preferencesService: prefs,
              onLibraryMutated: () => mutatedCount++,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.tap(find.text('Radiohead').first);
        await tester.tap(find.text('Radio Head').first);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('batch_merge_artists_button')).first,
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('merge_artist_submit_btn')).first,
        );
        await tester.pump();
        await tester.tapAt(const Offset(4, 4));
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(MergeArtistDialog), findsOneWidget);

        mergeCompleter.complete(
          const MergeArtistResult(
            targetArtistId: 'a2',
            mergedSourceArtistIds: <String>['a3'],
            migratedTrackCount: 1,
          ),
        );
        await tester.pumpAndSettle();
        expect(mutatedCount, 1);
      },
    );

    testWidgets(
      'expands header Clean Up Artists and batch Merge Artists button heights above 36px at 2.0x text scale',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final service = _FakeArtistsViewMusicService();
        addTearDown(service.dispose);
        final prefs = InMemoryPreferencesService();

        await tester.pumpWidget(
          _wrapArtistsView(
            ArtistsView(
              artists: sampleArtists,
              viewMode: ArtistViewMode.list,
              musicService: service,
              preferencesService: prefs,
              onLibraryMutated: () {},
            ),
            textScaleFactor: 2.0,
          ),
        );
        await tester.pumpAndSettle();

        final cleanupHeight = tester
            .getSize(find.byKey(const Key('artists_cleanup_button')).first)
            .height;
        expect(cleanupHeight, greaterThan(36.0));

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.tap(find.text('Radiohead').first);
        await tester.tap(find.text('Radio Head').first);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        final mergeHeight = tester
            .getSize(find.byKey(const Key('batch_merge_artists_button')).first)
            .height;
        expect(mergeHeight, greaterThan(36.0));
      },
    );

    testWidgets(
      'updates open governance dialog theme tokens when themeModeNotifier toggles',
      (tester) async {
        final service = _FakeArtistsViewMusicService();
        addTearDown(service.dispose);
        final prefs = InMemoryPreferencesService();
        final themeModeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
        addTearDown(themeModeNotifier.dispose);

        await tester.pumpWidget(
          _wrapArtistsView(
            ArtistsView(
              artists: sampleArtists,
              viewMode: ArtistViewMode.list,
              musicService: service,
              preferencesService: prefs,
              onLibraryMutated: () {},
            ),
            themeMode: ThemeMode.dark,
            themeModeNotifier: themeModeNotifier,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('artists_cleanup_button')).first);
        await tester.pumpAndSettle();

        final workbenchElement = tester.element(
          find.byType(ArtistCleanupWorkbench),
        );
        expect(
          LyraDesignSystemScope.of(workbenchElement).tokens.isDark,
          isTrue,
        );

        themeModeNotifier.value = ThemeMode.light;
        await tester.pumpAndSettle();

        expect(
          LyraDesignSystemScope.of(workbenchElement).tokens.isDark,
          isFalse,
        );
      },
    );

    testWidgets(
      'hides built-in governance controls when musicService does not implement ArtistGovernanceService',
      (tester) async {
        final service = _PlainNonGovernanceMusicService();
        addTearDown(service.dispose);
        final prefs = InMemoryPreferencesService();

        await tester.pumpWidget(
          _wrapArtistsView(
            ArtistsView(
              artists: sampleArtists,
              viewMode: ArtistViewMode.list,
              musicService: service,
              preferencesService: prefs,
              onLibraryMutated: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('artists_cleanup_button')), findsNothing);
        await tester.tap(
          find.text('Alice; Bob').first,
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        expect(find.text('Split / Normalize Artist...'), findsNothing);
      },
    );

    testWidgets(
      'renders cleanup button and batch Merge toolbar in light theme and resets dialog guard after workbench barrier dismiss',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final service = _FakeArtistsViewMusicService();
        addTearDown(service.dispose);
        final prefs = InMemoryPreferencesService();

        await tester.pumpWidget(
          _wrapArtistsView(
            ArtistsView(
              artists: sampleArtists,
              viewMode: ArtistViewMode.list,
              musicService: service,
              preferencesService: prefs,
              onLibraryMutated: () {},
            ),
            themeMode: ThemeMode.light,
          ),
        );
        await tester.pumpAndSettle();

        // Open workbench, dismiss via barrier tap, then re-open cleanly.
        await tester.tap(find.byKey(const Key('artists_cleanup_button')).first);
        await tester.pumpAndSettle();
        expect(find.byType(ArtistCleanupWorkbench), findsOneWidget);

        await tester.tapAt(const Offset(4, 4));
        await tester.pumpAndSettle();
        expect(find.byType(ArtistCleanupWorkbench), findsNothing);

        await tester.tap(find.byKey(const Key('artists_cleanup_button')).first);
        await tester.pumpAndSettle();
        expect(find.byType(ArtistCleanupWorkbench), findsOneWidget);
        await tester.tap(
          find.byKey(const Key('artist_cleanup_close_btn')).first,
        );
        await tester.pumpAndSettle();

        // Select 2 artists in light theme and verify batch Merge toolbar renders cleanly.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.tap(find.text('Radiohead').first);
        await tester.tap(find.text('Radio Head').first);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('batch_merge_artists_button')).first,
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'catches async rejection from non-void Future<bool> onLibraryMutated callback via FlutterError.reportError',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final service = _FakeArtistsViewMusicService();
        addTearDown(service.dispose);
        final prefs = InMemoryPreferencesService();

        Future<bool> typedAsyncReload() async {
          await Future<void>.delayed(Duration.zero);
          throw StateError('typed Future<bool> reload failed');
        }

        final reportedErrors = <FlutterErrorDetails>[];

        await tester.pumpWidget(
          _wrapArtistsView(
            ArtistsView(
              artists: sampleArtists,
              viewMode: ArtistViewMode.list,
              musicService: service,
              preferencesService: prefs,
              onLibraryMutated: typedAsyncReload,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.text('Alice; Bob').first,
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Split / Normalize Artist...'));
        await tester.pumpAndSettle();

        final previousOnError = FlutterError.onError;
        FlutterError.onError = reportedErrors.add;
        try {
          await tester.tap(
            find.byKey(const Key('split_artist_submit_btn')).first,
          );
          await tester.pumpAndSettle();
        } finally {
          FlutterError.onError = previousOnError;
        }

        expect(
          reportedErrors.any(
            (e) => e.exceptionAsString().contains(
              'typed Future<bool> reload failed',
            ),
          ),
          isTrue,
        );
      },
    );

    testWidgets(
      'launches built-in SplitArtistDialog from Card view without explicit onSplitArtist and handles unmount with open dialog cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final service = _FakeArtistsViewMusicService();
        addTearDown(service.dispose);
        final prefs = InMemoryPreferencesService();

        await tester.pumpWidget(
          _wrapArtistsView(
            ArtistsView(
              artists: sampleArtists,
              viewMode: ArtistViewMode.card,
              musicService: service,
              preferencesService: prefs,
              onLibraryMutated: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.text('Alice; Bob').first,
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Split / Normalize Artist...'));
        await tester.pumpAndSettle();

        expect(find.byType(SplitArtistDialog), findsOneWidget);

        // Unmount host tree while governance dialog is open; must not throw.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'propagates live ArtistsView allCatalogArtists and aliasesByAlias updates into an open ArtistCleanupWorkbench',
      (tester) async {
        final service = _FakeArtistsViewMusicService();
        addTearDown(service.dispose);
        final prefs = InMemoryPreferencesService();
        final catalogNotifier = ValueNotifier<List<Artist>>(const <Artist>[
          Artist(id: 'a1', name: 'Alice; Bob'),
        ]);
        final aliasesNotifier = ValueNotifier<Map<String, List<String>>>(
          const <String, List<String>>{},
        );
        addTearDown(catalogNotifier.dispose);
        addTearDown(aliasesNotifier.dispose);

        await tester.pumpWidget(
          _wrapArtistsView(
            ValueListenableBuilder<List<Artist>>(
              valueListenable: catalogNotifier,
              builder: (_, catalog, _) =>
                  ValueListenableBuilder<Map<String, List<String>>>(
                    valueListenable: aliasesNotifier,
                    builder: (_, aliases, _) => ArtistsView(
                      artists: catalog,
                      allCatalogArtists: catalog,
                      aliasesByAlias: aliases,
                      viewMode: ArtistViewMode.list,
                      musicService: service,
                      preferencesService: prefs,
                      onLibraryMutated: () {},
                    ),
                  ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('artists_cleanup_button')).first);
        await tester.pumpAndSettle();
        expect(find.text('Alice; Bob'), findsWidgets);

        // Update catalog and aliases on parent ArtistsView while workbench stays open.
        catalogNotifier.value = const <Artist>[
          Artist(id: 'a2', name: 'Clean Performer'),
        ];
        aliasesNotifier.value = const <String, List<String>>{
          'ally': <String>['Alice'],
        };
        await tester.pumpAndSettle();

        final workbench = tester.widget<ArtistCleanupWorkbench>(
          find.byType(ArtistCleanupWorkbench),
        );
        expect(workbench.aliasesByAlias['ally'], <String>['Alice']);
        expect(
          find.text('No compound artists or near-duplicates detected.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'shows ArtistSplitDetailPane more button with empty artist.id when only onSplitArtist is provided and inserts divider before Delete',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final tokens = LyraThemeTokens.dark();

        // Verify ArtistSplitDetailPane exposes the more button when artist.id
        // is empty and ONLY onSplitArtist is supplied.
        var splitTapped = false;
        await tester.pumpWidget(
          _wrapArtistsView(
            ArtistSplitDetailPane(
              artist: const Artist(id: '', name: 'Unindexed; Artist'),
              data: const ArtistSplitData(albums: [], tracks: []),
              tokens: tokens,
              onSplitArtist: () => splitTapped = true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Verify buildArtistContextMenuItems inserts a divider between
        // onSplitArtist and onDelete when no other items are present.
        final menuItems = buildArtistContextMenuItems(
          context: tester.element(find.byType(ArtistSplitDetailPane)),
          artist: const Artist(id: '', name: 'Unindexed; Artist'),
          tokens: tokens,
          onSplitArtist: () {},
          onDelete: () {},
        );
        expect(menuItems, hasLength(3));

        final moreBtn = find.byKey(const Key('artist_split_more_button'));
        expect(moreBtn, findsOneWidget);
        await tester.tap(moreBtn);
        await tester.pumpAndSettle();

        expect(find.text('Split / Normalize Artist...'), findsOneWidget);
        await tester.tap(find.text('Split / Normalize Artist...'));
        await tester.pumpAndSettle();
        expect(splitTapped, isTrue);
      },
    );

    testWidgets(
      'renders header without overflow at 620px width and 1.25x text scale',
      (tester) async {
        tester.view.physicalSize = const Size(620, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final prefs = InMemoryPreferencesService();
        await tester.pumpWidget(
          _wrapArtistsView(
            ArtistsView(
              artists: sampleArtists,
              viewMode: ArtistViewMode.list,
              preferencesService: prefs,
              onOpenCleanupWorkbench: () {},
            ),
            textScaleFactor: 1.25,
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('artists_cleanup_button')).first,
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'disables batch Merge button when selected artists collapse to fewer than 2 unique non-empty IDs',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final service = _FakeArtistsViewMusicService();
        addTearDown(service.dispose);
        final prefs = InMemoryPreferencesService();
        const duplicateIdArtists = <Artist>[
          Artist(id: 'same_id', name: 'Alpha One'),
          Artist(id: ' same_id ', name: 'Alpha Two'),
          Artist(id: '   ', name: 'Whitespace Only'),
        ];

        await tester.pumpWidget(
          _wrapArtistsView(
            ArtistsView(
              artists: duplicateIdArtists,
              viewMode: ArtistViewMode.list,
              musicService: service,
              preferencesService: prefs,
              onLibraryMutated: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.tap(find.text('Alpha One').first);
        await tester.tap(find.text('Alpha Two').first);
        await tester.tap(find.text('Whitespace Only').first);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        final mergeBtnFinder = find
            .byKey(const Key('batch_merge_artists_button'))
            .first;
        expect(mergeBtnFinder, findsOneWidget);
        expect(tester.widget<LyraButton>(mergeBtnFinder).onPressed, isNull);
        await tester.tap(mergeBtnFinder, warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(find.byType(MergeArtistDialog), findsNothing);
      },
    );

    testWidgets(
      'does not throw disposed-ValueNotifier error when ArtistsView unmounts under a live root Navigator while ArtistCleanupWorkbench is open',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final service = _FakeArtistsViewMusicService();
        addTearDown(service.dispose);
        final prefs = InMemoryPreferencesService();
        final showArtistsView = ValueNotifier<bool>(true);
        addTearDown(showArtistsView.dispose);

        await tester.pumpWidget(
          _wrapArtistsView(
            ValueListenableBuilder<bool>(
              valueListenable: showArtistsView,
              builder: (_, visible, _) => visible
                  ? ArtistsView(
                      artists: sampleArtists,
                      viewMode: ArtistViewMode.list,
                      musicService: service,
                      preferencesService: prefs,
                      onLibraryMutated: () {},
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('artists_cleanup_button')).first);
        await tester.pumpAndSettle();
        expect(find.byType(ArtistCleanupWorkbench), findsOneWidget);

        // Unmount ArtistsView while keeping the root Navigator and open workbench alive.
        showArtistsView.value = false;
        await tester.pumpAndSettle();
        expect(find.byType(ArtistsView), findsNothing);
        expect(find.byType(ArtistCleanupWorkbench), findsOneWidget);

        // Close the open workbench; ValueListenableBuilder must detach cleanly without throwing.
        await tester.tap(
          find.byKey(const Key('artist_cleanup_close_btn')).first,
        );
        await tester.pumpAndSettle();
        expect(find.byType(ArtistCleanupWorkbench), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'hides built-in Split / Normalize Artist for empty or whitespace-only artist IDs while preserving custom onSplitArtist',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final service = _FakeArtistsViewMusicService();
        addTearDown(service.dispose);
        final prefs = InMemoryPreferencesService();
        const invalidIdArtists = <Artist>[
          Artist(id: '', name: 'Empty Id; Artist'),
          Artist(id: '  \u3000 ', name: 'Whitespace Id; Artist'),
        ];

        for (final mode in <ArtistViewMode>[
          ArtistViewMode.list,
          ArtistViewMode.card,
          ArtistViewMode.split,
        ]) {
          await prefs.setArtistsViewMode(mode);
          await tester.pumpWidget(
            _wrapArtistsView(
              ArtistsView(
                artists: invalidIdArtists,
                viewMode: mode,
                musicService: service,
                preferencesService: prefs,
                onLibraryMutated: () {},
                onRenameArtist: (_) {},
              ),
            ),
          );
          await tester.pumpAndSettle();

          if (mode == ArtistViewMode.list) {
            await tester.tap(
              find.text('Empty Id; Artist').first,
              buttons: kSecondaryMouseButton,
            );
            await tester.pumpAndSettle();
            expect(find.text('Rename...'), findsOneWidget);
            expect(find.text('Split / Normalize Artist...'), findsNothing);

            await tester.tap(
              find.text('Whitespace Id; Artist').first,
              buttons: kSecondaryMouseButton,
            );
            await tester.pumpAndSettle();
            expect(find.text('Split / Normalize Artist...'), findsNothing);
          } else if (mode == ArtistViewMode.card) {
            await tester.tap(
              find.text('Whitespace Id; Artist').first,
              buttons: kSecondaryMouseButton,
            );
            await tester.pumpAndSettle();
            expect(find.text('Rename...'), findsOneWidget);
            expect(find.text('Split / Normalize Artist...'), findsNothing);
          } else {
            await tester.tap(
              find.byKey(const Key('artist_split_more_button')).first,
            );
            await tester.pumpAndSettle();
            expect(find.text('Rename...'), findsOneWidget);
            expect(find.text('Split / Normalize Artist...'), findsNothing);
          }
        }

        // Explicit caller-provided onSplitArtist override remains wired.
        final customSplitNames = <String>[];
        await tester.pumpWidget(
          _wrapArtistsView(
            ArtistsView(
              artists: invalidIdArtists,
              viewMode: ArtistViewMode.list,
              preferencesService: prefs,
              onSplitArtist: (artist) => customSplitNames.add(artist.name),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.text('Empty Id; Artist').first,
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        expect(find.text('Split / Normalize Artist...'), findsOneWidget);
        await tester.tap(find.text('Split / Normalize Artist...'));
        await tester.pumpAndSettle();
        expect(customSplitNames, <String>['Empty Id; Artist']);
      },
    );

    testWidgets(
      'batch Merge Artists toolbar container respects UiShadowQuality.off',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const artists = <Artist>[
          Artist(id: 'a1', name: 'Artist One', role: 'Artist'),
          Artist(id: 'a2', name: 'Artist Two', role: 'Artist'),
        ];
        final service = _FakeArtistsViewMusicService();
        addTearDown(service.dispose);

        BoxDecoration findMergeToolbarDecoration() {
          final mergeBtn = find
              .byKey(const Key('batch_merge_artists_button'))
              .first;
          expect(mergeBtn, findsOneWidget);
          final mergeContainer = find
              .ancestor(of: mergeBtn, matching: find.byType(Container))
              .evaluate()
              .map((el) => el.widget as Container)
              .firstWhere(
                (c) =>
                    c.decoration is BoxDecoration &&
                    (c.decoration! as BoxDecoration).border != null,
              );
          return mergeContainer.decoration! as BoxDecoration;
        }

        await tester.pumpWidget(
          _wrapArtistsView(
            ArtistsView(
              artists: artists,
              musicService: service,
              onArtistSelected: (_) {},
              onBatchMergeArtists: (_) {},
            ),
            themeMode: ThemeMode.light,
            performance: const LyraPerformanceConfig.high(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        try {
          await tester.tap(find.text('Artist One').first);
        } finally {
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        }
        await tester.pumpAndSettle();

        expect(findMergeToolbarDecoration().boxShadow, isNotEmpty);

        await tester.pumpWidget(
          _wrapArtistsView(
            ArtistsView(
              artists: artists,
              musicService: service,
              onArtistSelected: (_) {},
              onBatchMergeArtists: (_) {},
            ),
            themeMode: ThemeMode.light,
            performance: const LyraPerformanceConfig(
              shadowQuality: UiShadowQuality.off,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(findMergeToolbarDecoration().boxShadow, isEmpty);
      },
    );
  });
}
