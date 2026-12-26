// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ui/features/metadata_engine/adaptive_triage_router.dart';
import 'package:ui/features/metadata_engine/deterministic_metadata_gate.dart';

class _UnrelatedCanceledException implements Exception {
  @override
  String toString() => '_UnrelatedCanceledException';
}

MetadataProbeItem _track(
  String id, {
  String? sourcePath,
  String relativePath = '',
}) {
  return MetadataProbeItem(
    itemId: id,
    sourcePath: sourcePath ?? '/music/AlbumA/$id.wav',
    relativePath: relativePath,
    rawArtist: 'Artist $id',
    rawTitle: 'Title $id',
  );
}

List<MetadataProbeItem> _tracks(
  int count, {
  String folder = 'AlbumA',
  String prefix = 't',
}) {
  return List<MetadataProbeItem>.generate(
    count,
    (i) => _track(
      '${prefix}_$i',
      sourcePath: '/music/$folder/${prefix}_$i.wav',
      relativePath: '$folder/${prefix}_$i.wav',
    ),
  );
}

void main() {
  group('CancellationToken', () {
    test(
      'invokes listeners once, isolates listener errors, and runs immediately when already cancelled',
      () {
        final token = CancellationToken();
        final calls = <String>[];

        token.addListener(() {
          calls.add('first');
          throw StateError('boom');
        });
        token.addListener(() => calls.add('second'));

        token.cancel();
        token.cancel(); // idempotent

        expect(token.isCancelled, isTrue);
        expect(calls, ['first', 'second']);

        // Immediate invocation on already-cancelled token, with error isolation.
        token.addListener(() {
          calls.add('late');
          throw StateError('late boom');
        });
        expect(calls, ['first', 'second', 'late']);
      },
    );

    test(
      'deduplicates listeners and respects removeListener invoked during cancel()',
      () {
        final token = CancellationToken();
        var aCount = 0;
        var bCount = 0;

        void listenerB() => bCount++;
        void listenerA() {
          aCount++;
          token.removeListener(listenerB);
        }

        token.addListener(listenerA);
        token.addListener(listenerA); // duplicate registration
        token.addListener(listenerB);

        token.cancel();

        expect(aCount, 1);
        expect(bCount, 0);
      },
    );
  });

  group('AdaptiveTriageConfig', () {
    test('clamps and sanitizes numeric configuration values safely', () {
      const cfg = AdaptiveTriageConfig(
        minBatchSizeForTriage: 0,
        sampleSize: 9999,
        triageChunkSize: 10,
        parserChunkSize: 99,
        bypassThreshold: double.nan,
        maxTotalCalls: -5,
        maxEstimatedUsd: -1.0,
        estimatedTriageCostPerTrackUsd: -0.5,
        estimatedParserCostPerTrackUsd: double.nan,
      );

      expect(cfg.effectiveMinBatchSize, 1);
      expect(cfg.effectiveSampleSize, 500);
      expect(cfg.effectiveTriageChunkSize, 50);
      expect(cfg.effectiveParserChunkSize, 20);
      expect(cfg.effectiveBypassThreshold, 0.80);
      expect(cfg.effectiveMaxTotalCalls, 0);
      expect(cfg.effectiveMaxEstimatedUsd, 0.0);
      expect(
        cfg.effectiveTriageCostPerTrackUsd,
        AdaptiveTriageConfig.defaultEstimatedTriageCostPerTrackUsd,
      );
      expect(
        cfg.effectiveParserCostPerTrackUsd,
        AdaptiveTriageConfig.defaultEstimatedParserCostPerTrackUsd,
      );
    });

    test(
      'negative finite bypassThreshold falls back to 0.80 instead of silently disabling triage',
      () {
        const negativeCfg = AdaptiveTriageConfig(bypassThreshold: -0.5);
        const negInfCfg = AdaptiveTriageConfig(
          bypassThreshold: double.negativeInfinity,
        );
        const posInfCfg = AdaptiveTriageConfig(
          bypassThreshold: double.infinity,
        );
        const zeroCfg = AdaptiveTriageConfig(bypassThreshold: 0.0);
        const aboveOneCfg = AdaptiveTriageConfig(bypassThreshold: 1.5);

        expect(negativeCfg.effectiveBypassThreshold, 0.80);
        expect(negInfCfg.effectiveBypassThreshold, 0.80);
        expect(posInfCfg.effectiveBypassThreshold, 0.80);
        expect(zeroCfg.effectiveBypassThreshold, 0.0);
        expect(aboveOneCfg.effectiveBypassThreshold, 1.0);
      },
    );

    test(
      'preserves double.infinity as fail-closed per-track cost sentinel',
      () {
        const cfg = AdaptiveTriageConfig(
          estimatedTriageCostPerTrackUsd: double.infinity,
          estimatedParserCostPerTrackUsd: double.infinity,
          maxEstimatedUsd: double.infinity,
        );
        expect(cfg.effectiveTriageCostPerTrackUsd, double.infinity);
        expect(cfg.effectiveParserCostPerTrackUsd, double.infinity);
        expect(cfg.effectiveMaxEstimatedUsd, 0.0);
      },
    );
  });

  group('AdaptiveTriageRouter.groupCandidates', () {
    final router = AdaptiveTriageRouter(random: math.Random(42));

    test(
      'returns empty map for empty input and single pool when grouping disabled',
      () {
        expect(
          router.groupCandidates(const [], groupByTopLevelFolder: true),
          isEmpty,
        );
        final items = _tracks(3);
        final pooled = router.groupCandidates(
          items,
          groupByTopLevelFolder: false,
        );
        expect(pooled.keys, ['All Tracks']);
        expect(pooled['All Tracks']!.length, 3);
        expect(() => pooled['X'] = const [], throwsUnsupportedError);
        expect(
          () => pooled['All Tracks']!.add(items.first),
          throwsUnsupportedError,
        );
      },
    );

    test(
      'groups POSIX paths, avoids prefix collisions, and handles root files',
      () {
        final items = [
          _track('1', sourcePath: '/music/Rock/01.wav'),
          _track('2', sourcePath: '/music/Jazz/Sub/02.wav'),
          _track('3', sourcePath: '/music/03.wav'),
          _track('4', sourcePath: '/music2/Other/04.wav'),
        ];
        final groups = router.groupCandidates(
          items,
          groupByTopLevelFolder: true,
          commonRoot: '/music',
        );
        expect(groups['Rock']!.map((e) => e.itemId), ['1']);
        expect(groups['Jazz/Sub']!.map((e) => e.itemId), ['2']);
        expect(groups['(Root)']!.map((e) => e.itemId), ['3']);
        expect(groups['music2/Other']!.map((e) => e.itemId), ['4']);
      },
    );

    test(
      'groups nested subfolders up to 3 levels deep and clamps deeper paths',
      () {
        final items = [
          _track('1', sourcePath: '/music/ArtistA/Album1/01.flac'),
          _track('2', sourcePath: '/music/ArtistA/Album2/01.flac'),
          _track('3', sourcePath: '/music/Genre/ArtistB/Album3/01.flac'),
          _track('4', sourcePath: '/music/Genre/ArtistB/Album3/Disc1/01.flac'),
          _track(
            '5',
            sourcePath: '/music/Genre/ArtistB/Album3/Disc2/Bonus/02.flac',
          ),
        ];
        final groups = router.groupCandidates(
          items,
          groupByTopLevelFolder: true,
          commonRoot: '/music',
        );
        expect(groups['ArtistA/Album1']!.map((e) => e.itemId), ['1']);
        expect(groups['ArtistA/Album2']!.map((e) => e.itemId), ['2']);
        expect(groups['Genre/ArtistB/Album3']!.map((e) => e.itemId), [
          '3',
          '4',
          '5',
        ]);
      },
    );

    test(
      'normalizes consecutive slashes, dot segments, parent traversal, and Unicode whitespace',
      () {
        final items = [
          _track('1', sourcePath: '/music//Rock/./01.wav'),
          _track(
            '2',
            relativePath: '\u0085  ',
            sourcePath: '/music/Rock/02.wav',
          ),
          _track('3', relativePath: '../Jazz/03.wav', sourcePath: '/x/03.wav'),
          _track('4', relativePath: '../04.wav', sourcePath: '/x/04.wav'),
          _track('5', sourcePath: '///music/Rock/05.wav'),
        ];
        final groups = router.groupCandidates(
          items,
          groupByTopLevelFolder: true,
          commonRoot: '/music//./',
        );
        expect(groups['Rock']!.map((e) => e.itemId), ['1', '2', '5']);
        expect(groups['Jazz']!.map((e) => e.itemId), ['3']);
        expect(groups['(Root)']!.map((e) => e.itemId), ['4']);
      },
    );

    test(
      'handles Windows drive roots, UNC roots case-insensitively, and merges Windows folder casing',
      () {
        final uncItems = [
          _track('1', sourcePath: r'\\nas\music\Jazz\01.flac'),
          _track('2', sourcePath: r'\\NAS\MUSIC\jazz\02.flac'),
        ];
        final uncGroups = router.groupCandidates(
          uncItems,
          groupByTopLevelFolder: true,
          commonRoot: r'\\NAS\Music',
        );
        expect(uncGroups.keys, ['Jazz']);
        expect(uncGroups['Jazz']!.map((e) => e.itemId), ['1', '2']);

        final winItems = [
          _track('3', sourcePath: r'C:\Music\Rock\a.flac'),
          _track('4', sourcePath: r'c:\music\rock\b.flac'),
        ];
        final winGroups = router.groupCandidates(
          winItems,
          groupByTopLevelFolder: true,
          commonRoot: r'C:\Music',
        );
        expect(winGroups.keys, ['Rock']);
        expect(winGroups['Rock']!.map((e) => e.itemId), ['3', '4']);

        // Unmatched/null commonRoot on Windows should strip drive letter rather than grouping under 'C:'.
        final noRootWin = router.groupCandidates([
          _track('5', sourcePath: r'C:\Music\Rock\a.flac'),
          _track('6', sourcePath: r'C:\root_track.flac'),
        ], groupByTopLevelFolder: true);
        expect(noRootWin['Music/Rock']!.map((e) => e.itemId), ['5']);
        expect(noRootWin['(Root)']!.map((e) => e.itemId), ['6']);
      },
    );
  });

  group('AdaptiveTriageRouter.routeAndParse core routing', () {
    test(
      'routes small groups (< minBatchSizeForTriage) directly to parser and emits grouping phase',
      () async {
        final router = AdaptiveTriageRouter(random: math.Random(1));
        final items = _tracks(12, folder: 'Small');
        final events = <TriageProgressEvent>[];
        var triageCalled = 0;

        final report = await router.routeAndParse<String>(
          candidateItems: items,
          config: const AdaptiveTriageConfig(
            minBatchSizeForTriage: 30,
            parserChunkSize: 10,
          ),
          triageExecutor: (batch, token) async {
            triageCalled++;
            return const <String>{};
          },
          parserExecutor: (batch, token) async =>
              batch.map((e) => 'parsed:${e.itemId}').toList(),
          onProgress: events.add,
        );

        expect(triageCalled, 0);
        expect(report.totalTriageCalls, 0);
        expect(report.totalParserCalls, 2);
        expect(report.parsedResults.length, 12);
        expect(report.triagedCleanItemIds, isEmpty);
        expect(report.wasCancelled, isFalse);
        expect(report.budgetExhausted, isFalse);
        expect(report.groupSummaries['Small']!.bypassedTriage, isTrue);
        expect(report.groupSummaries['Small']!.routedToParserCount, 12);
        expect(events.first.phase, TriagePhase.grouping);
        expect(events.last.phase, TriagePhase.completed);
      },
    );

    test(
      'bypasses remaining triage when sample dirtyRate > bypassThreshold (zero-waste Batch 1)',
      () async {
        final router = AdaptiveTriageRouter(random: math.Random(7));
        final items = _tracks(80, folder: 'Dirty');
        final parsedIds = <String>[];

        final report = await router.routeAndParse<String>(
          candidateItems: items,
          config: const AdaptiveTriageConfig(
            minBatchSizeForTriage: 30,
            sampleSize: 50,
            bypassThreshold: 0.80,
          ),
          triageExecutor: (batch, token) async {
            // 45/50 = 90% dirty (> 80%)
            return batch.take(45).map((e) => e.itemId).toSet();
          },
          parserExecutor: (batch, token) async {
            parsedIds.addAll(batch.map((e) => e.itemId));
            return batch.map((e) => e.itemId).toList();
          },
        );

        expect(report.totalTriageCalls, 1);
        expect(report.triagedCleanItemIds.length, 5);
        // 45 dirty from Batch 1 + 30 remaining = 75 parsed
        expect(parsedIds.length, 75);
        expect(report.parsedResults.length, 75);
        final summary = report.groupSummaries['Dirty']!;
        expect(summary.sampledCount, 50);
        expect(summary.estimatedDirtyRate, closeTo(0.90, 1e-9));
        expect(summary.bypassedTriage, isTrue);
        expect(summary.triagedCleanCount, 5);
        expect(summary.routedToParserCount, 75);
      },
    );

    test(
      'triages remaining items when sample dirtyRate <= bypassThreshold (including exact boundary)',
      () async {
        final router = AdaptiveTriageRouter(random: math.Random(11));
        final items = _tracks(120, folder: 'MostlyClean');
        var callCount = 0;

        final report = await router.routeAndParse<String>(
          candidateItems: items,
          config: const AdaptiveTriageConfig(
            minBatchSizeForTriage: 30,
            sampleSize: 50,
            triageChunkSize: 50,
            bypassThreshold: 0.80,
          ),
          triageExecutor: (batch, token) async {
            callCount++;
            // First call (sample 50): 40 dirty = 0.80 (== threshold -> must NOT bypass).
            // Subsequent calls: 0 dirty.
            if (callCount == 1) {
              return batch.take(40).map((e) => e.itemId).toSet();
            }
            return const <String>{};
          },
          parserExecutor: (batch, token) async =>
              batch.map((e) => e.itemId).toList(),
        );

        // 1 sample call (50) + 2 remaining triage calls (50 + 20)
        expect(report.totalTriageCalls, 3);
        final summary = report.groupSummaries['MostlyClean']!;
        expect(summary.bypassedTriage, isFalse);
        expect(summary.estimatedDirtyRate, closeTo(0.80, 1e-9));
        // 10 clean in sample + 50 clean in chunk 2 + 20 clean in chunk 3 = 80 clean
        expect(report.triagedCleanItemIds.length, 80);
        expect(report.parsedResults.length, 40);
      },
    );
  });

  group(
    'Audit Regressions: Isolation, Immutability, Cancellation, Budget, Multi-Chunk',
    () {
      test(
        'onProgress exceptions on grouping, sampling, parsing, and completed never abort routeAndParse',
        () async {
          final router = AdaptiveTriageRouter(random: math.Random(3));
          final items = _tracks(40, folder: 'ProgressThrow');

          final report = await router.routeAndParse<String>(
            candidateItems: items,
            config: const AdaptiveTriageConfig(
              minBatchSizeForTriage: 30,
              sampleSize: 40,
            ),
            triageExecutor: (batch, token) async =>
                batch.take(10).map((e) => e.itemId).toSet(),
            parserExecutor: (batch, token) async =>
                batch.map((e) => e.itemId).toList(),
            onProgress: (event) {
              throw StateError('UI callback crashed on ${event.phase}');
            },
          );

          expect(report.wasCancelled, isFalse);
          expect(report.triagedCleanItemIds.length, 30);
          expect(report.parsedResults.length, 10);
          expect(report.totalTriageCalls, 1);
          expect(report.totalParserCalls, 1);
        },
      );

      test(
        'TriageRoutingReport collections and executor batch slices are unmodifiable',
        () async {
          final router = AdaptiveTriageRouter(random: math.Random(5));
          final items = _tracks(35, folder: 'Immutable');
          var triageMutationBlocked = false;
          var parserMutationBlocked = false;

          final report = await router.routeAndParse<String>(
            candidateItems: items,
            config: const AdaptiveTriageConfig(
              minBatchSizeForTriage: 30,
              sampleSize: 35,
            ),
            triageExecutor: (batch, token) async {
              try {
                batch.clear();
              } on UnsupportedError {
                triageMutationBlocked = true;
              }
              return batch.take(5).map((e) => e.itemId).toSet();
            },
            parserExecutor: (batch, token) async {
              try {
                batch.clear();
              } on UnsupportedError {
                parserMutationBlocked = true;
              }
              return batch.map((e) => e.itemId).toList();
            },
          );

          expect(triageMutationBlocked, isTrue);
          expect(parserMutationBlocked, isTrue);
          expect(() => report.parsedResults.add('x'), throwsUnsupportedError);
          expect(
            () => report.triagedCleanItemIds.add('x'),
            throwsUnsupportedError,
          );
          expect(() => report.failedItemIds.add('x'), throwsUnsupportedError);
          expect(
            () => report.skippedDueToBudgetItemIds.add('x'),
            throwsUnsupportedError,
          );
          expect(() => report.warnings.add('x'), throwsUnsupportedError);
          expect(() => report.errors.add('x'), throwsUnsupportedError);
          expect(() => report.groupSummaries.clear(), throwsUnsupportedError);
        },
      );

      test(
        'multi-chunk sampling prevents cross-chunk ID poisoning and preserves sampledCount on partial failure',
        () async {
          final router = AdaptiveTriageRouter(random: math.Random(9));
          final items = _tracks(120, folder: 'MultiSample');

          // Case 1: Chunk 1 returns all itemIds in the folder (including chunk 2 items),
          // while chunk 2 says none of its items are dirty.
          var callIndex = 0;
          final report = await router.routeAndParse<String>(
            candidateItems: items,
            config: const AdaptiveTriageConfig(
              minBatchSizeForTriage: 30,
              sampleSize: 100,
              triageChunkSize: 50,
              bypassThreshold: 0.80,
            ),
            triageExecutor: (batch, token) async {
              callIndex++;
              if (callIndex == 1) {
                // Malformed response containing IDs outside chunk 1.
                return items.map((e) => e.itemId).toSet();
              }
              return const <String>{};
            },
            parserExecutor: (batch, token) async =>
                batch.map((e) => e.itemId).toList(),
          );

          // Chunk 1 had 50 dirty, chunk 2 had 0 dirty -> dirtyRate = 50 / 100 = 0.50 (NOT 1.0!).
          expect(
            report.groupSummaries['MultiSample']!.estimatedDirtyRate,
            closeTo(0.50, 1e-9),
          );
          expect(report.groupSummaries['MultiSample']!.bypassedTriage, isFalse);
          expect(report.triagedCleanItemIds.length, 70);
          expect(report.parsedResults.length, 50);

          // Case 2: Chunk 1 succeeds (50 sampled), chunk 2 throws non-cancellation error.
          var failCall = 0;
          final failReport = await router.routeAndParse<String>(
            candidateItems: items,
            config: const AdaptiveTriageConfig(
              minBatchSizeForTriage: 30,
              sampleSize: 100,
              triageChunkSize: 50,
            ),
            triageExecutor: (batch, token) async {
              failCall++;
              if (failCall == 1) return const <String>{};
              throw Exception('upstream 503');
            },
            parserExecutor: (batch, token) async =>
                batch.map((e) => e.itemId).toList(),
          );

          expect(failReport.totalTriageCalls, 2);
          expect(failReport.groupSummaries['MultiSample']!.sampledCount, 50);
          expect(
            failReport.groupSummaries['MultiSample']!.bypassedTriage,
            isTrue,
          );
          expect(failReport.parsedResults.length, 120);
        },
      );

      test(
        'cancellation during sampling stops immediately post-await without mutating sampledCompleted',
        () async {
          final router = AdaptiveTriageRouter(random: math.Random(13));
          final items = _tracks(60, folder: 'CancelSample');
          final token = CancellationToken();
          final events = <TriageProgressEvent>[];

          final report = await router.routeAndParse<String>(
            candidateItems: items,
            config: const AdaptiveTriageConfig(
              minBatchSizeForTriage: 30,
              sampleSize: 50,
            ),
            cancellationToken: token,
            triageExecutor: (batch, t) async {
              t.cancel();
              return batch.map((e) => e.itemId).toSet();
            },
            parserExecutor: (batch, t) async =>
                fail('parserExecutor must not run after cancellation'),
            onProgress: events.add,
          );

          expect(report.wasCancelled, isTrue);
          expect(report.totalTriageCalls, 1);
          expect(report.totalParserCalls, 0);
          expect(report.triagedCleanItemIds, isEmpty);
          expect(events.last.phase, TriagePhase.cancelled);
          expect(events.last.completedItems, 0);
        },
      );

      test(
        'unrelated CanceledException with uncancelled token falls back instead of cancelling pipeline',
        () async {
          final router = AdaptiveTriageRouter(random: math.Random(15));
          final items = _tracks(35, folder: 'UnrelatedCancel');
          final token = CancellationToken();

          final report = await router.routeAndParse<String>(
            candidateItems: items,
            config: const AdaptiveTriageConfig(
              minBatchSizeForTriage: 30,
              sampleSize: 35,
            ),
            cancellationToken: token,
            triageExecutor: (batch, t) async {
              throw _UnrelatedCanceledException();
            },
            parserExecutor: (batch, t) async =>
                batch.map((e) => e.itemId).toList(),
          );

          expect(report.wasCancelled, isFalse);
          expect(report.warnings, isNotEmpty);
          expect(report.parsedResults.length, 35);
        },
      );

      test(
        'budget circuit breaker blocks sub-epsilon positive spend when maxEstimatedUsd is 0.0 and formats overflow cleanly',
        () async {
          final router = AdaptiveTriageRouter(random: math.Random(17));
          final items = _tracks(10, folder: 'ZeroBudget');

          final zeroCapReport = await router.routeAndParse<String>(
            candidateItems: items,
            config: const AdaptiveTriageConfig(
              triageEnabled: false,
              maxEstimatedUsd: 0.0,
              estimatedParserCostPerTrackUsd:
                  1e-14, // 10 * 1e-14 = 1e-13 < 1e-12
            ),
            parserExecutor: (batch, t) async =>
                fail('should not execute under 0.0 USD cap with positive cost'),
          );

          expect(zeroCapReport.budgetExhausted, isTrue);
          expect(zeroCapReport.totalParserCalls, 0);
          expect(zeroCapReport.skippedDueToBudgetItemIds.length, 10);

          final overflowReport = await router.routeAndParse<String>(
            candidateItems: items,
            config: const AdaptiveTriageConfig(
              triageEnabled: false,
              maxEstimatedUsd: 5.0,
              estimatedParserCostPerTrackUsd: double.maxFinite,
            ),
            parserExecutor: (batch, t) async =>
                fail('should not execute on overflowed cost'),
          );

          expect(overflowReport.budgetExhausted, isTrue);
          expect(overflowReport.budgetExhaustedReason, isNotNull);
          expect(
            overflowReport.budgetExhaustedReason!,
            contains('a non-finite amount'),
          );
          expect(
            overflowReport.budgetExhaustedReason!,
            isNot(contains(r'$Infinity')),
          );
          expect(
            overflowReport.budgetExhaustedReason!,
            isNot(contains(r'$NaN')),
          );
        },
      );

      test(
        'budget circuit breaker enforces maxTotalCalls and accounts for partial sampling and remaining groups',
        () async {
          final router = AdaptiveTriageRouter(random: math.Random(19));
          final items = [
            ..._tracks(100, folder: 'FolderA', prefix: 'a'),
            ..._tracks(10, folder: 'FolderB', prefix: 'b'),
          ];

          final report = await router.routeAndParse<String>(
            candidateItems: items,
            config: const AdaptiveTriageConfig(
              minBatchSizeForTriage: 30,
              sampleSize: 100,
              triageChunkSize: 50,
              maxTotalCalls: 1,
            ),
            triageExecutor: (batch, t) async =>
                batch.take(20).map((e) => e.itemId).toSet(),
            parserExecutor: (batch, t) async =>
                batch.map((e) => e.itemId).toList(),
          );

          expect(report.budgetExhausted, isTrue);
          expect(report.totalTriageCalls, 1);
          expect(report.totalParserCalls, 0);
          // 30 clean in sampling chunk 1; 20 dirty + 50 unsampled in FolderA + 10 in FolderB = 80 skipped.
          expect(report.triagedCleanItemIds.length, 30);
          expect(report.skippedDueToBudgetItemIds.length, 80);
          for (var i = 0; i < 10; i++) {
            expect(report.skippedDueToBudgetItemIds, contains('b_$i'));
          }
          expect(report.groupSummaries['FolderA']!.sampledCount, 50);
          expect(report.groupSummaries['FolderA']!.triagedCleanCount, 30);
          expect(
            report.groupSummaries['FolderA']!.estimatedDirtyRate,
            closeTo(0.40, 1e-9),
          );
          expect(report.groupSummaries['FolderA']!.routedToParserCount, 0);
          expect(report.budgetExhaustedReason, contains('maxTotalCalls'));
          expect(report.warnings, isNotEmpty);
          expect(
            report.estimatedSpentUsd,
            closeTo(
              50 * AdaptiveTriageConfig.defaultEstimatedTriageCostPerTrackUsd,
              1e-12,
            ),
          );
        },
      );
    },
  );

  group('Stage 2 Regressions & Full Path Coverage', () {
    test(
      'UNC parent traversal clamps at share root and mixed POSIX/Windows paths fold casing',
      () {
        final router = AdaptiveTriageRouter(random: math.Random(21));

        final uncTraversal = router.groupCandidates(
          [
            _track('1', sourcePath: r'\\server\share\..\Album\track1.flac'),
            _track('2', sourcePath: r'\\server\share\..\..\other\track2.flac'),
          ],
          groupByTopLevelFolder: true,
          commonRoot: r'\\server\share',
        );
        expect(uncTraversal['Album']!.map((e) => e.itemId), ['1']);
        expect(uncTraversal['other']!.map((e) => e.itemId), ['2']);

        final mixedPaths = router.groupCandidates([
          _track(
            '3',
            relativePath: 'Rock/01.flac',
            sourcePath: '/m/Rock/01.flac',
          ),
          _track(
            '4',
            relativePath: r'rock\02.flac',
            sourcePath: r'C:\m\rock\02.flac',
          ),
        ], groupByTopLevelFolder: true);
        expect(mixedPaths.keys, ['Rock']);
        expect(mixedPaths['Rock']!.map((e) => e.itemId), ['3', '4']);
      },
    );

    test(
      'checkBudgetBeforeCall uses relative tolerance for tiny non-zero maxEstimatedUsd caps',
      () async {
        final router = AdaptiveTriageRouter(random: math.Random(23));
        final items = _tracks(10, folder: 'TinyCap');

        final report = await router.routeAndParse<String>(
          candidateItems: items,
          config: const AdaptiveTriageConfig(
            triageEnabled: false,
            maxEstimatedUsd: 1e-13,
            estimatedParserCostPerTrackUsd:
                1e-13, // 10 * 1e-13 = 1e-12 (10x over cap)
          ),
          parserExecutor: (batch, t) async =>
              fail('must not run when 10x over tiny non-zero cap'),
        );

        expect(report.budgetExhausted, isTrue);
        expect(report.totalParserCalls, 0);
        expect(report.skippedDueToBudgetItemIds.length, 10);
      },
    );

    test(
      'parserExecutor chunk failure records failedItemIds, errors, billing, and continues subsequent chunks',
      () async {
        final router = AdaptiveTriageRouter(random: math.Random(25));
        final items = _tracks(25, folder: 'ParseFail');
        var callNum = 0;

        final report = await router.routeAndParse<String>(
          candidateItems: items,
          config: const AdaptiveTriageConfig(
            triageEnabled: false,
            parserChunkSize: 10,
            estimatedParserCostPerTrackUsd: 0.001,
          ),
          parserExecutor: (batch, t) async {
            callNum++;
            if (callNum == 1) {
              throw StateError('parser timeout');
            }
            return batch.map((e) => e.itemId).toList();
          },
        );

        expect(report.wasCancelled, isFalse);
        expect(report.budgetExhausted, isFalse);
        expect(report.totalParserCalls, 3);
        expect(report.failedItemIds.length, 10);
        expect(report.parsedResults.length, 15);
        expect(report.errors.length, 1);
        expect(report.errors.first, contains('parser timeout'));
        expect(report.groupSummaries['ParseFail']!.routedToParserCount, 25);
        expect(report.estimatedSpentUsd, closeTo(25 * 0.001, 1e-12));
      },
    );

    test(
      'remaining-triage chunk failure falls back to parser with warning and billing',
      () async {
        final router = AdaptiveTriageRouter(random: math.Random(27));
        final items = _tracks(120, folder: 'TriageFail');
        var triageCall = 0;

        final report = await router.routeAndParse<String>(
          candidateItems: items,
          config: const AdaptiveTriageConfig(
            minBatchSizeForTriage: 30,
            sampleSize: 50,
            triageChunkSize: 50,
            bypassThreshold: 0.80,
            estimatedTriageCostPerTrackUsd: 0.0001,
            estimatedParserCostPerTrackUsd: 0.001,
          ),
          triageExecutor: (batch, t) async {
            triageCall++;
            if (triageCall == 1) {
              // 10/50 = 20% dirty -> proceed to triagingRemaining
              return batch.take(10).map((e) => e.itemId).toSet();
            }
            if (triageCall == 2) {
              throw StateError('triage 502');
            }
            return const <String>{};
          },
          parserExecutor: (batch, t) async =>
              batch.map((e) => e.itemId).toList(),
        );

        // 40 clean (sample) + 20 clean (chunk 3) = 60 clean; 10 dirty (sample) + 50 failed (chunk 2) = 60 parsed.
        expect(report.totalTriageCalls, 3);
        expect(report.triagedCleanItemIds.length, 60);
        expect(report.parsedResults.length, 60);
        expect(report.warnings.length, 1);
        expect(report.warnings.first, contains('triage 502'));
        expect(
          report.estimatedSpentUsd,
          closeTo(120 * 0.0001 + 60 * 0.001, 1e-12),
        );
      },
    );

    test(
      'cancellation: pre-cancelled token, unbilled CancelledException, remaining triage summary parity, and parser cancel',
      () async {
        final router = AdaptiveTriageRouter(random: math.Random(29));
        final items = _tracks(120, folder: 'CancelPaths');

        // 1. Pre-cancelled token on non-empty input
        final preCancelled = CancellationToken()..cancel();
        final preEvents = <TriageProgressEvent>[];
        final preReport = await router.routeAndParse<String>(
          candidateItems: items,
          config: const AdaptiveTriageConfig(),
          cancellationToken: preCancelled,
          triageExecutor: (b, t) async => fail('must not run'),
          parserExecutor: (b, t) async => fail('must not run'),
          onProgress: preEvents.add,
        );
        expect(preReport.wasCancelled, isTrue);
        expect(preReport.totalTriageCalls, 0);
        expect(preReport.totalParserCalls, 0);
        expect(preEvents.single.phase, TriagePhase.cancelled);

        // 2. Thrown CancelledException during sampling is unbilled
        final throwReport = await router.routeAndParse<String>(
          candidateItems: items,
          config: const AdaptiveTriageConfig(),
          triageExecutor: (b, t) async =>
              throw const CancelledException('aborted'),
          parserExecutor: (b, t) async => fail('must not run'),
        );
        expect(throwReport.wasCancelled, isTrue);
        expect(throwReport.totalTriageCalls, 0);
        expect(throwReport.estimatedSpentUsd, 0.0);

        // 3. Cancellation during triagingRemaining records groupSummary matching cleanIds
        final remToken = CancellationToken();
        var remCall = 0;
        final remReport = await router.routeAndParse<String>(
          candidateItems: items,
          config: const AdaptiveTriageConfig(
            sampleSize: 50,
            triageChunkSize: 50,
          ),
          cancellationToken: remToken,
          triageExecutor: (batch, t) async {
            remCall++;
            if (remCall == 1) {
              return batch.take(10).map((e) => e.itemId).toSet();
            }
            t.cancel();
            return const <String>{};
          },
          parserExecutor: (b, t) async => fail('must not run'),
        );
        expect(remReport.wasCancelled, isTrue);
        expect(remReport.triagedCleanItemIds.length, 40);
        expect(remReport.groupSummaries['CancelPaths']!.triagedCleanCount, 40);
        expect(remReport.groupSummaries['CancelPaths']!.sampledCount, 50);

        // 4. Cancellation during parsing via CancelledException is unbilled and preserves prior chunk results
        var parseCall = 0;
        final parseCancelReport = await router.routeAndParse<String>(
          candidateItems: _tracks(25, folder: 'ParseCancel'),
          config: const AdaptiveTriageConfig(
            triageEnabled: false,
            parserChunkSize: 10,
            estimatedParserCostPerTrackUsd: 0.001,
          ),
          parserExecutor: (batch, t) async {
            parseCall++;
            if (parseCall == 1) return batch.map((e) => e.itemId).toList();
            throw const CancelledException('stop');
          },
        );
        expect(parseCancelReport.wasCancelled, isTrue);
        expect(parseCancelReport.totalParserCalls, 1);
        expect(parseCancelReport.parsedResults.length, 10);
        expect(parseCancelReport.estimatedSpentUsd, closeTo(10 * 0.001, 1e-12));
      },
    );

    test(
      'budget exhaustion during remaining triage and mid-parsing accounts for all items',
      () async {
        final router = AdaptiveTriageRouter(random: math.Random(31));

        // A. Exhaust budget during remaining triage (maxTotalCalls: 1 -> sample succeeds, remaining triage blocked)
        final triageBudgetItems = [
          ..._tracks(100, folder: 'Group1', prefix: 'g1'),
          ..._tracks(5, folder: 'Group2', prefix: 'g2'),
        ];
        final remBudgetReport = await router.routeAndParse<String>(
          candidateItems: triageBudgetItems,
          config: const AdaptiveTriageConfig(
            sampleSize: 50,
            triageChunkSize: 50,
            maxTotalCalls: 1,
          ),
          triageExecutor: (batch, t) async =>
              batch.take(10).map((e) => e.itemId).toSet(),
          parserExecutor: (b, t) async => fail('must not run'),
        );
        expect(remBudgetReport.budgetExhausted, isTrue);
        expect(remBudgetReport.triagedCleanItemIds.length, 40);
        // 10 dirty from sample + 50 remaining in Group1 + 5 in Group2 = 65 skipped
        expect(remBudgetReport.skippedDueToBudgetItemIds.length, 65);
        expect(
          remBudgetReport.groupSummaries['Group1']!.routedToParserCount,
          0,
        );

        // B. Exhaust budget mid-parsing (chunk 1 succeeds, chunk 2 blocked)
        final parseBudgetReport = await router.routeAndParse<String>(
          candidateItems: _tracks(25, folder: 'MidParse'),
          config: const AdaptiveTriageConfig(
            triageEnabled: false,
            parserChunkSize: 10,
            maxTotalCalls: 1,
            estimatedParserCostPerTrackUsd: 0.002,
          ),
          parserExecutor: (batch, t) async =>
              batch.map((e) => e.itemId).toList(),
        );
        expect(parseBudgetReport.budgetExhausted, isTrue);
        expect(parseBudgetReport.totalParserCalls, 1);
        expect(parseBudgetReport.parsedResults.length, 10);
        expect(parseBudgetReport.skippedDueToBudgetItemIds.length, 15);
        expect(parseBudgetReport.estimatedSpentUsd, closeTo(10 * 0.002, 1e-12));
      },
    );

    test(
      'fast-paths: empty input, triageEnabled: false, triageExecutor: null, and bypassThreshold: 0.0',
      () async {
        final router = AdaptiveTriageRouter(random: math.Random(33));

        // Empty input (uncancelled & pre-cancelled)
        final emptyReport = await router.routeAndParse<String>(
          candidateItems: const [],
          config: const AdaptiveTriageConfig(maxTotalCalls: 0),
          parserExecutor: (b, t) async => fail('must not run'),
        );
        expect(emptyReport.wasCancelled, isFalse);
        expect(emptyReport.budgetExhausted, isFalse);

        final emptyCancelled = await router.routeAndParse<String>(
          candidateItems: const [],
          config: const AdaptiveTriageConfig(),
          cancellationToken: CancellationToken()..cancel(),
          parserExecutor: (b, t) async => fail('must not run'),
        );
        expect(emptyCancelled.wasCancelled, isTrue);

        final largeItems = _tracks(40, folder: 'Large');
        for (final (cfg, exec) in [
          (
            const AdaptiveTriageConfig(triageEnabled: false),
            (List<MetadataProbeItem> b, CancellationToken t) async =>
                fail('triage disabled'),
          ),
          (const AdaptiveTriageConfig(triageEnabled: true), null),
          (
            const AdaptiveTriageConfig(bypassThreshold: 0.0),
            (List<MetadataProbeItem> b, CancellationToken t) async =>
                fail('threshold 0 disables triage'),
          ),
        ]) {
          final r = await router.routeAndParse<String>(
            candidateItems: largeItems,
            config: cfg,
            triageExecutor: exec,
            parserExecutor: (b, t) async => b.map((e) => e.itemId).toList(),
          );
          expect(r.totalTriageCalls, 0);
          expect(r.parsedResults.length, 40);
          expect(r.groupSummaries['Large']!.bypassedTriage, isTrue);
        }
      },
    );
  });
}
