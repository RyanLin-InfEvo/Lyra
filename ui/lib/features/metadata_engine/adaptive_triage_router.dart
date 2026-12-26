// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:ui/core/utils/unicode_normalizer.dart';

import 'deterministic_metadata_gate.dart';

/// Base exception indicating cooperative cancellation of a triage or parser
/// pipeline operation.
class CancelledException implements Exception {
  final String message;

  const CancelledException([this.message = 'Operation was cancelled.']);

  @override
  String toString() => 'CancelledException: $message';
}

/// Cooperative cancellation token for long-running triage/parsing pipelines.
class CancellationToken {
  bool _isCancelled = false;
  final Set<void Function()> _listeners = <void Function()>{};

  bool get isCancelled => _isCancelled;

  void cancel() {
    if (_isCancelled) return;
    _isCancelled = true;
    final snapshot = List<void Function()>.of(_listeners);
    try {
      for (final listener in snapshot) {
        if (!_listeners.remove(listener)) {
          continue;
        }
        try {
          listener();
        } catch (_) {
          // Isolate listener failures so remaining listeners still run.
        }
      }
    } finally {
      _listeners.clear();
    }
  }

  void addListener(void Function() listener) {
    if (_isCancelled) {
      try {
        listener();
      } catch (_) {
        // Isolate listener failures when invoked immediately on cancelled token.
      }
      return;
    }
    _listeners.add(listener);
  }

  void removeListener(void Function() listener) {
    _listeners.remove(listener);
  }
}

/// Phase of an [AdaptiveTriageRouter] execution.
enum TriagePhase {
  grouping,
  sampling,
  bypassingToParser,
  triagingRemaining,
  parsing,
  completed,
  cancelled,
  budgetExhausted,
}

enum _ParserChunkOutcome { completed, cancelled, budgetExhausted }

class _ParserChunkResult {
  final _ParserChunkOutcome outcome;
  final int dispatchedCount;

  const _ParserChunkResult({
    required this.outcome,
    required this.dispatchedCount,
  });
}

/// Human-readable progress event emitted by [AdaptiveTriageRouter].
///
/// During [TriagePhase.grouping] and [TriagePhase.completed], [totalItems]
/// reflects the full candidate count. During [TriagePhase.sampling],
/// [TriagePhase.bypassingToParser], and [TriagePhase.triagingRemaining],
/// [totalItems] reflects the current group size. During [TriagePhase.parsing],
/// [totalItems] reflects the number of items routed to the parser for the
/// current group.
class TriageProgressEvent {
  final String groupName;
  final TriagePhase phase;
  final int completedItems;
  final int totalItems;
  final double? estimatedDirtyRate;
  final double? bypassThreshold;
  final String message;

  const TriageProgressEvent({
    required this.groupName,
    required this.phase,
    required this.completedItems,
    required this.totalItems,
    required this.message,
    this.estimatedDirtyRate,
    this.bypassThreshold,
  });
}

/// Callback executing a single Tier 1 triage batch and returning the set of
/// `itemId`s that require Tier 2 parsing (`needs_parse`).
///
/// Throwing [CancelledException] signals cancellation prior to billed
/// completion (not counted toward `totalTriageCalls` or `estimatedSpentUsd`);
/// returning normally or throwing any other error counts as a billed call.
typedef TriageBatchExecutor =
    Future<Set<String>> Function(
      List<MetadataProbeItem> batch,
      CancellationToken token,
    );

/// Callback executing a single Tier 2 parser batch and returning parsed
/// results.
///
/// Throwing [CancelledException] signals cancellation prior to billed
/// completion (not counted toward `totalParserCalls` or `estimatedSpentUsd`);
/// returning normally or throwing any other error counts as a billed call.
typedef ParserBatchExecutor<T> =
    Future<List<T>> Function(
      List<MetadataProbeItem> batch,
      CancellationToken token,
    );

/// Configuration for Tier 1 [AdaptiveTriageRouter].
class AdaptiveTriageConfig {
  static const int defaultMaxTotalCalls = 200;
  static const double defaultMaxEstimatedUsd = 5.0;
  static const double defaultEstimatedTriageCostPerTrackUsd = 0.00005;
  static const double defaultEstimatedParserCostPerTrackUsd = 0.0005;

  final bool groupByTopLevelFolder;
  final bool triageEnabled;
  final int minBatchSizeForTriage;
  final int sampleSize;
  final int triageChunkSize;
  final int parserChunkSize;

  /// Dirty-rate threshold above which remaining tracks bypass Tier 1 triage
  /// and route directly to Tier 2 parser.
  ///
  /// Explicitly setting `0.0` disables triage; setting `1.0` never bypasses
  /// remaining triage. Non-finite or negative values fall back to `0.80`.
  final double bypassThreshold;

  /// Hard circuit-breaker cap on total LLM calls (Tier 1 triage + Tier 2 parser)
  /// across a single [AdaptiveTriageRouter.routeAndParse] run.
  final int maxTotalCalls;

  /// Hard circuit-breaker cap on estimated USD spend across a single run.
  /// Non-finite (including `double.infinity`) or negative values fail closed
  /// to `0.0`.
  final double maxEstimatedUsd;

  /// Estimated USD cost per track sent to Tier 1 Triage (used for budget cap).
  /// `double.infinity` is preserved as a fail-closed sentinel; `NaN`,
  /// `-infinity`, or negative values fall back to
  /// [defaultEstimatedTriageCostPerTrackUsd].
  final double estimatedTriageCostPerTrackUsd;

  /// Estimated USD cost per track sent to Tier 2 Parser (used for budget cap).
  /// `double.infinity` is preserved as a fail-closed sentinel; `NaN`,
  /// `-infinity`, or negative values fall back to
  /// [defaultEstimatedParserCostPerTrackUsd].
  final double estimatedParserCostPerTrackUsd;

  const AdaptiveTriageConfig({
    this.groupByTopLevelFolder = true,
    this.triageEnabled = true,
    this.minBatchSizeForTriage = 30,
    this.sampleSize = 50,
    this.triageChunkSize = 75,
    this.parserChunkSize = 15,
    this.bypassThreshold = 0.80,
    this.maxTotalCalls = defaultMaxTotalCalls,
    this.maxEstimatedUsd = defaultMaxEstimatedUsd,
    this.estimatedTriageCostPerTrackUsd = defaultEstimatedTriageCostPerTrackUsd,
    this.estimatedParserCostPerTrackUsd = defaultEstimatedParserCostPerTrackUsd,
  });

  int get effectiveMinBatchSize => math.max(1, minBatchSizeForTriage);
  int get effectiveSampleSize => sampleSize.clamp(1, 500);
  int get effectiveTriageChunkSize => triageChunkSize.clamp(50, 100);
  int get effectiveParserChunkSize => parserChunkSize.clamp(10, 20);
  double get effectiveBypassThreshold =>
      (bypassThreshold.isNaN ||
          bypassThreshold.isInfinite ||
          bypassThreshold < 0.0)
      ? 0.80
      : bypassThreshold.clamp(0.0, 1.0);
  int get effectiveMaxTotalCalls => math.max(0, maxTotalCalls);
  double get effectiveMaxEstimatedUsd =>
      (!maxEstimatedUsd.isFinite || maxEstimatedUsd < 0)
      ? 0.0
      : maxEstimatedUsd;
  double get effectiveTriageCostPerTrackUsd {
    if (estimatedTriageCostPerTrackUsd == double.infinity) {
      return double.infinity;
    }
    if (!estimatedTriageCostPerTrackUsd.isFinite ||
        estimatedTriageCostPerTrackUsd < 0) {
      return defaultEstimatedTriageCostPerTrackUsd;
    }
    return estimatedTriageCostPerTrackUsd;
  }

  double get effectiveParserCostPerTrackUsd {
    if (estimatedParserCostPerTrackUsd == double.infinity) {
      return double.infinity;
    }
    if (!estimatedParserCostPerTrackUsd.isFinite ||
        estimatedParserCostPerTrackUsd < 0) {
      return defaultEstimatedParserCostPerTrackUsd;
    }
    return estimatedParserCostPerTrackUsd;
  }
}

/// Per-folder/group summary recorded by [AdaptiveTriageRouter].
///
/// [routedToParserCount] tracks the number of items dispatched to the parser
/// (including items in failed parser chunks).
class GroupRoutingSummary {
  final String groupName;
  final int totalItems;
  final int sampledCount;
  final double? estimatedDirtyRate;
  final bool bypassedTriage;
  final int triagedCleanCount;
  final int routedToParserCount;

  const GroupRoutingSummary({
    required this.groupName,
    required this.totalItems,
    required this.sampledCount,
    required this.estimatedDirtyRate,
    required this.bypassedTriage,
    required this.triagedCleanCount,
    required this.routedToParserCount,
  });
}

/// Full outcome of running [AdaptiveTriageRouter.routeAndParse].
class TriageRoutingReport<T> {
  final List<T> parsedResults;
  final List<String> triagedCleanItemIds;
  final List<String> failedItemIds;
  final List<String> skippedDueToBudgetItemIds;
  final List<String> warnings;
  final List<String> errors;
  final Map<String, GroupRoutingSummary> groupSummaries;
  final int totalTriageCalls;
  final int totalParserCalls;
  final bool wasCancelled;
  final bool budgetExhausted;
  final double estimatedSpentUsd;
  final String? budgetExhaustedReason;

  const TriageRoutingReport({
    required this.parsedResults,
    required this.triagedCleanItemIds,
    required this.groupSummaries,
    required this.totalTriageCalls,
    required this.totalParserCalls,
    required this.wasCancelled,
    this.failedItemIds = const <String>[],
    this.skippedDueToBudgetItemIds = const <String>[],
    this.warnings = const <String>[],
    this.errors = const <String>[],
    this.budgetExhausted = false,
    this.estimatedSpentUsd = 0.0,
    this.budgetExhaustedReason,
  });
}

/// Tier 1 Adaptive Triage Router.
///
/// Groups post-Tier-0 candidate items (optionally by top-level import folder),
/// routes small groups (default `< 30` items) or disabled-triage runs directly
/// to the Tier 2 Parser, and for large groups (default `>= 30`) uses zero-waste
/// random sampling (default `n = 50`) to decide whether to bypass Triage for
/// the remaining `N - n` items or triage them in configurable batches (50–100).
class AdaptiveTriageRouter {
  final math.Random _random;

  AdaptiveTriageRouter({math.Random? random})
    : _random = random ?? math.Random();

  static bool _isCancellationError(Object error, CancellationToken token) {
    if (error is CancelledException) {
      return true;
    }
    if (!token.isCancelled) {
      return false;
    }
    final typeName = error.runtimeType.toString();
    return typeName.contains('CancelledException') ||
        typeName.contains('CanceledException');
  }

  /// Default maximum number of subfolder segments kept when grouping tracks
  /// by folder path (e.g. `Genre/Artist/Album` = 3 levels).
  static const int defaultMaxFolderGroupDepth = 3;

  /// Groups [items] by their folder path under the common import root (up to
  /// [maxFolderDepth] levels, defaulting to [defaultMaxFolderGroupDepth] = 3)
  /// when [groupByTopLevelFolder] is `true`; otherwise returns a single pool.
  ///
  /// The returned map and all inner lists are unmodifiable.
  Map<String, List<MetadataProbeItem>> groupCandidates(
    List<MetadataProbeItem> items, {
    required bool groupByTopLevelFolder,
    String? commonRoot,
    int maxFolderDepth = defaultMaxFolderGroupDepth,
  }) {
    if (items.isEmpty) {
      return const <String, List<MetadataProbeItem>>{};
    }
    if (!groupByTopLevelFolder) {
      return Map<String, List<MetadataProbeItem>>.unmodifiable(
        <String, List<MetadataProbeItem>>{
          'All Tracks': List<MetadataProbeItem>.unmodifiable(items),
        },
      );
    }

    final effectiveDepth = math.max(1, maxFolderDepth);
    final normalizedRoot = _normalizeRoot(commonRoot);
    final rootIsWindows = _isWindowsPath(normalizedRoot);
    final groups = <String, List<MetadataProbeItem>>{};
    final canonicalKeyByLower = <String, String>{};
    for (final item in items) {
      final rawKey = _extractFolderGroupKey(
        item,
        normalizedRoot,
        maxFolderDepth: effectiveDepth,
      );
      final lowerKey = rawKey.toLowerCase();
      final isCaseInsensitive = rootIsWindows || _itemUsesWindowsPath(item);
      final String groupKey;
      if (isCaseInsensitive) {
        groupKey = canonicalKeyByLower.putIfAbsent(lowerKey, () => rawKey);
      } else {
        canonicalKeyByLower.putIfAbsent(lowerKey, () => rawKey);
        groupKey = rawKey;
      }
      groups.putIfAbsent(groupKey, () => <MetadataProbeItem>[]).add(item);
    }
    return Map<String, List<MetadataProbeItem>>.unmodifiable(
      <String, List<MetadataProbeItem>>{
        for (final entry in groups.entries)
          entry.key: List<MetadataProbeItem>.unmodifiable(entry.value),
      },
    );
  }

  /// Executes adaptive triage + Tier 2 parsing across [candidateItems].
  Future<TriageRoutingReport<T>> routeAndParse<T>({
    required List<MetadataProbeItem> candidateItems,
    required AdaptiveTriageConfig config,
    required ParserBatchExecutor<T> parserExecutor,
    TriageBatchExecutor? triageExecutor,
    String? commonRoot,
    CancellationToken? cancellationToken,
    void Function(TriageProgressEvent event)? onProgress,
  }) async {
    final token = cancellationToken ?? CancellationToken();
    final parsedResults = <T>[];
    final cleanIds = <String>[];
    final failedItemIds = <String>[];
    final skippedDueToBudgetIds = <String>[];
    final warnings = <String>[];
    final errors = <String>[];
    final summaries = <String, GroupRoutingSummary>{};
    var triageCalls = 0;
    var parserCalls = 0;
    var estimatedSpentUsd = 0.0;
    var budgetExhausted = false;
    String? budgetExhaustedReason;

    final effectiveBypassThreshold = config.effectiveBypassThreshold;
    final maxTotalCalls = config.effectiveMaxTotalCalls;
    final maxEstimatedUsd = config.effectiveMaxEstimatedUsd;
    final triageCostPerTrack = config.effectiveTriageCostPerTrackUsd;
    final parserCostPerTrack = config.effectiveParserCostPerTrackUsd;

    void emitProgress(TriageProgressEvent event) {
      if (onProgress == null) return;
      try {
        onProgress(event);
      } catch (_) {
        // Isolate progress callback failures so pipeline state and billing
        // accounting are never lost.
      }
    }

    TriageRoutingReport<T> buildReport({required bool wasCancelled}) {
      return TriageRoutingReport<T>(
        parsedResults: List<T>.unmodifiable(parsedResults),
        triagedCleanItemIds: List<String>.unmodifiable(cleanIds),
        failedItemIds: List<String>.unmodifiable(failedItemIds),
        skippedDueToBudgetItemIds: List<String>.unmodifiable(
          skippedDueToBudgetIds,
        ),
        warnings: List<String>.unmodifiable(warnings),
        errors: List<String>.unmodifiable(errors),
        groupSummaries: Map<String, GroupRoutingSummary>.unmodifiable(
          summaries,
        ),
        totalTriageCalls: triageCalls,
        totalParserCalls: parserCalls,
        wasCancelled: wasCancelled,
        budgetExhausted: budgetExhausted,
        estimatedSpentUsd: estimatedSpentUsd,
        budgetExhaustedReason: budgetExhaustedReason,
      );
    }

    bool checkBudgetBeforeCall({
      required String groupName,
      required double estimatedCallUsd,
      required String stageLabel,
      required int completedItems,
      required int totalItems,
    }) {
      if (budgetExhausted) return false;
      final totalCalls = triageCalls + parserCalls;
      if (totalCalls >= maxTotalCalls) {
        budgetExhausted = true;
        budgetExhaustedReason =
            'Budget circuit breaker reached maxTotalCalls ($maxTotalCalls) before $stageLabel.';
        warnings.add(budgetExhaustedReason!);
        emitProgress(
          TriageProgressEvent(
            groupName: groupName,
            phase: TriagePhase.budgetExhausted,
            completedItems: completedItems,
            totalItems: totalItems,
            bypassThreshold: effectiveBypassThreshold,
            message: budgetExhaustedReason!,
          ),
        );
        return false;
      }
      final projectedUsd = estimatedSpentUsd + estimatedCallUsd;
      final exceedsUsdCap = maxEstimatedUsd == 0.0
          ? estimatedCallUsd > 0.0
          : (estimatedCallUsd > 0.0 &&
                projectedUsd > maxEstimatedUsd * (1.0 + 1e-12));
      if (estimatedCallUsd.isInfinite ||
          estimatedCallUsd.isNaN ||
          !projectedUsd.isFinite ||
          exceedsUsdCap) {
        budgetExhausted = true;
        final projectedLabel = projectedUsd.isFinite
            ? '\$${projectedUsd.toStringAsFixed(4)}'
            : 'a non-finite amount';
        budgetExhaustedReason =
            'Budget circuit breaker reached maxEstimatedUsd '
            '(\$${maxEstimatedUsd.toStringAsFixed(4)}; next call would bring '
            'estimated spend to $projectedLabel) '
            'before $stageLabel.';
        warnings.add(budgetExhaustedReason!);
        emitProgress(
          TriageProgressEvent(
            groupName: groupName,
            phase: TriagePhase.budgetExhausted,
            completedItems: completedItems,
            totalItems: totalItems,
            bypassThreshold: effectiveBypassThreshold,
            message: budgetExhaustedReason!,
          ),
        );
        return false;
      }
      return true;
    }

    if (candidateItems.isEmpty) {
      return buildReport(wasCancelled: token.isCancelled);
    }

    if (token.isCancelled) {
      emitProgress(
        TriageProgressEvent(
          groupName: 'All',
          phase: TriagePhase.cancelled,
          completedItems: 0,
          totalItems: candidateItems.length,
          message:
              'Cancelled before grouping ${candidateItems.length} candidate tracks.',
        ),
      );
      return buildReport(wasCancelled: true);
    }

    emitProgress(
      TriageProgressEvent(
        groupName: 'All',
        phase: TriagePhase.grouping,
        completedItems: 0,
        totalItems: candidateItems.length,
        bypassThreshold: effectiveBypassThreshold,
        message: 'Grouping ${candidateItems.length} candidate tracks...',
      ),
    );

    final groups = groupCandidates(
      candidateItems,
      groupByTopLevelFolder: config.groupByTopLevelFolder,
      commonRoot: commonRoot,
    );
    final groupEntries = groups.entries.toList(growable: false);

    void recordRemainingGroupsSkipped(int startIndex) {
      for (var g = startIndex; g < groupEntries.length; g++) {
        skippedDueToBudgetIds.addAll(
          groupEntries[g].value.map((item) => item.itemId),
        );
      }
    }

    final useTriage =
        config.triageEnabled &&
        triageExecutor != null &&
        effectiveBypassThreshold > 0.0;
    final minBatchSize = config.effectiveMinBatchSize;
    final clampedSampleSize = config.effectiveSampleSize;
    final triageChunk = config.effectiveTriageChunkSize;
    final parserChunk = config.effectiveParserChunkSize;

    for (var groupIndex = 0; groupIndex < groupEntries.length; groupIndex++) {
      final entry = groupEntries[groupIndex];
      if (token.isCancelled) {
        emitProgress(
          TriageProgressEvent(
            groupName: entry.key,
            phase: TriagePhase.cancelled,
            completedItems: 0,
            totalItems: entry.value.length,
            message: "Cancelled before processing '${entry.key}'.",
          ),
        );
        return buildReport(wasCancelled: true);
      }

      if (budgetExhausted) {
        recordRemainingGroupsSkipped(groupIndex);
        return buildReport(wasCancelled: false);
      }

      final groupName = entry.key;
      final groupItems = entry.value;

      // Small batch (< effectiveMinBatchSize) or Triage disabled -> route directly to Tier 2 Parser.
      if (!useTriage || groupItems.length < minBatchSize) {
        emitProgress(
          TriageProgressEvent(
            groupName: groupName,
            phase: TriagePhase.bypassingToParser,
            completedItems: 0,
            totalItems: groupItems.length,
            bypassThreshold: effectiveBypassThreshold,
            message:
                "Folder '$groupName': ${groupItems.length} tracks — routing directly to Parser.",
          ),
        );

        final chunkResult = await _runParserChunks<T>(
          groupName: groupName,
          items: groupItems,
          chunkSize: parserChunk,
          parserExecutor: parserExecutor,
          token: token,
          parsedResults: parsedResults,
          failedItemIds: failedItemIds,
          skippedDueToBudgetIds: skippedDueToBudgetIds,
          errors: errors,
          canExecuteChunk: (chunk, completedSoFar) => checkBudgetBeforeCall(
            groupName: groupName,
            estimatedCallUsd: chunk.length * parserCostPerTrack,
            stageLabel: "parser chunk in '$groupName'",
            completedItems: completedSoFar,
            totalItems: groupItems.length,
          ),
          onBatchExecuted: (chunk) {
            parserCalls++;
            estimatedSpentUsd += chunk.length * parserCostPerTrack;
          },
          emitProgress: emitProgress,
        );

        summaries[groupName] = GroupRoutingSummary(
          groupName: groupName,
          totalItems: groupItems.length,
          sampledCount: 0,
          estimatedDirtyRate: null,
          bypassedTriage: true,
          triagedCleanCount: 0,
          routedToParserCount: chunkResult.dispatchedCount,
        );

        if (chunkResult.outcome == _ParserChunkOutcome.cancelled) {
          return buildReport(wasCancelled: true);
        }
        if (chunkResult.outcome == _ParserChunkOutcome.budgetExhausted) {
          recordRemainingGroupsSkipped(groupIndex + 1);
          return buildReport(wasCancelled: false);
        }
        continue;
      }

      // Large batch (>= effectiveMinBatchSize): Shuffle and sample first n = min(sampleSize, N) as Batch 1.
      final shuffled = List<MetadataProbeItem>.of(groupItems)..shuffle(_random);
      final sampleCount = math.min(clampedSampleSize, shuffled.length);
      final batch1 = shuffled.sublist(0, sampleCount);
      final remaining = shuffled.sublist(sampleCount);

      final batch1IsDirty = List<bool>.filled(batch1.length, false);
      var samplingFailed = false;
      var sampledCompleted = 0;

      for (var i = 0; i < batch1.length; i += triageChunk) {
        if (token.isCancelled) {
          emitProgress(
            TriageProgressEvent(
              groupName: groupName,
              phase: TriagePhase.cancelled,
              completedItems: sampledCompleted,
              totalItems: groupItems.length,
              message: "Folder '$groupName': Cancelled during sampling.",
            ),
          );
          return buildReport(wasCancelled: true);
        }

        final end = math.min(i + triageChunk, batch1.length);
        final sampleChunk = List<MetadataProbeItem>.unmodifiable(
          batch1.sublist(i, end),
        );

        if (!checkBudgetBeforeCall(
          groupName: groupName,
          estimatedCallUsd: sampleChunk.length * triageCostPerTrack,
          stageLabel: "triage sampling in '$groupName'",
          completedItems: sampledCompleted,
          totalItems: groupItems.length,
        )) {
          var partialCleanCount = 0;
          for (var j = 0; j < i; j++) {
            final item = batch1[j];
            if (batch1IsDirty[j]) {
              skippedDueToBudgetIds.add(item.itemId);
            } else {
              cleanIds.add(item.itemId);
              partialCleanCount++;
            }
          }
          skippedDueToBudgetIds.addAll(
            batch1.sublist(i).map((item) => item.itemId),
          );
          skippedDueToBudgetIds.addAll(remaining.map((item) => item.itemId));
          summaries[groupName] = GroupRoutingSummary(
            groupName: groupName,
            totalItems: groupItems.length,
            sampledCount: sampledCompleted,
            estimatedDirtyRate: sampledCompleted > 0
                ? (sampledCompleted - partialCleanCount) / sampledCompleted
                : null,
            bypassedTriage: false,
            triagedCleanCount: partialCleanCount,
            routedToParserCount: 0,
          );
          recordRemainingGroupsSkipped(groupIndex + 1);
          return buildReport(wasCancelled: false);
        }

        emitProgress(
          TriageProgressEvent(
            groupName: groupName,
            phase: TriagePhase.sampling,
            completedItems: sampledCompleted,
            totalItems: groupItems.length,
            bypassThreshold: effectiveBypassThreshold,
            message: "Folder '$groupName': Sampling $sampleCount tracks...",
          ),
        );

        try {
          final chunkDirtyIds = await triageExecutor(sampleChunk, token);
          triageCalls++;
          estimatedSpentUsd += sampleChunk.length * triageCostPerTrack;

          // Re-check cancellation immediately after await BEFORE mutating
          // batch1IsDirty or sampledCompleted.
          if (token.isCancelled) {
            emitProgress(
              TriageProgressEvent(
                groupName: groupName,
                phase: TriagePhase.cancelled,
                completedItems: sampledCompleted,
                totalItems: groupItems.length,
                message: "Folder '$groupName': Cancelled during sampling.",
              ),
            );
            return buildReport(wasCancelled: true);
          }

          for (var j = i; j < end; j++) {
            batch1IsDirty[j] = chunkDirtyIds.contains(batch1[j].itemId);
          }
          sampledCompleted = end;
        } catch (error) {
          if (_isCancellationError(error, token)) {
            emitProgress(
              TriageProgressEvent(
                groupName: groupName,
                phase: TriagePhase.cancelled,
                completedItems: sampledCompleted,
                totalItems: groupItems.length,
                message: "Folder '$groupName': Cancelled during sampling.",
              ),
            );
            return buildReport(wasCancelled: true);
          }
          triageCalls++;
          estimatedSpentUsd += sampleChunk.length * triageCostPerTrack;
          samplingFailed = true;
          final msg =
              "Folder '$groupName': Triage sampling failed ($error) — routing all ${groupItems.length} tracks directly to Parser.";
          warnings.add(msg);
          emitProgress(
            TriageProgressEvent(
              groupName: groupName,
              phase: TriagePhase.bypassingToParser,
              completedItems: sampledCompleted,
              totalItems: groupItems.length,
              bypassThreshold: effectiveBypassThreshold,
              message: msg,
            ),
          );
          break;
        }
      }

      if (samplingFailed) {
        final chunkResult = await _runParserChunks<T>(
          groupName: groupName,
          items: groupItems,
          chunkSize: parserChunk,
          parserExecutor: parserExecutor,
          token: token,
          parsedResults: parsedResults,
          failedItemIds: failedItemIds,
          skippedDueToBudgetIds: skippedDueToBudgetIds,
          errors: errors,
          canExecuteChunk: (chunk, completedSoFar) => checkBudgetBeforeCall(
            groupName: groupName,
            estimatedCallUsd: chunk.length * parserCostPerTrack,
            stageLabel: "fallback parser chunk in '$groupName'",
            completedItems: completedSoFar,
            totalItems: groupItems.length,
          ),
          onBatchExecuted: (chunk) {
            parserCalls++;
            estimatedSpentUsd += chunk.length * parserCostPerTrack;
          },
          emitProgress: emitProgress,
        );

        summaries[groupName] = GroupRoutingSummary(
          groupName: groupName,
          totalItems: groupItems.length,
          sampledCount: sampledCompleted,
          estimatedDirtyRate: null,
          bypassedTriage: true,
          triagedCleanCount: 0,
          routedToParserCount: chunkResult.dispatchedCount,
        );

        if (chunkResult.outcome == _ParserChunkOutcome.cancelled) {
          return buildReport(wasCancelled: true);
        }
        if (chunkResult.outcome == _ParserChunkOutcome.budgetExhausted) {
          recordRemainingGroupsSkipped(groupIndex + 1);
          return buildReport(wasCancelled: false);
        }
        continue;
      }

      if (token.isCancelled) {
        emitProgress(
          TriageProgressEvent(
            groupName: groupName,
            phase: TriagePhase.cancelled,
            completedItems: sampleCount,
            totalItems: groupItems.length,
            message: "Folder '$groupName': Cancelled during sampling.",
          ),
        );
        return buildReport(wasCancelled: true);
      }

      // Zero-waste retention of Batch 1 results.
      final itemsForParser = <MetadataProbeItem>[];
      var groupCleanCount = 0;
      for (var j = 0; j < batch1.length; j++) {
        final item = batch1[j];
        if (batch1IsDirty[j]) {
          itemsForParser.add(item);
        } else {
          cleanIds.add(item.itemId);
          groupCleanCount++;
        }
      }

      final dirtyRate = itemsForParser.length / sampleCount;
      final dirtyPct = (dirtyRate * 100).round();
      final thresholdPct = (effectiveBypassThreshold * 100).round();
      var bypassedRemaining = false;

      if (remaining.isNotEmpty) {
        if (dirtyRate > effectiveBypassThreshold) {
          bypassedRemaining = true;
          emitProgress(
            TriageProgressEvent(
              groupName: groupName,
              phase: TriagePhase.bypassingToParser,
              completedItems: sampleCount,
              totalItems: groupItems.length,
              estimatedDirtyRate: dirtyRate,
              bypassThreshold: effectiveBypassThreshold,
              message:
                  "Folder '$groupName': Sampling $sampleCount tracks... "
                  '$dirtyPct% need parsing (> $thresholdPct% threshold) '
                  '→ routing remaining ${remaining.length} tracks directly to Parser',
            ),
          );
          itemsForParser.addAll(remaining);
        } else {
          emitProgress(
            TriageProgressEvent(
              groupName: groupName,
              phase: TriagePhase.triagingRemaining,
              completedItems: sampleCount,
              totalItems: groupItems.length,
              estimatedDirtyRate: dirtyRate,
              bypassThreshold: effectiveBypassThreshold,
              message:
                  "Folder '$groupName': Sampling $sampleCount tracks... "
                  '$dirtyPct% need parsing (<= $thresholdPct% threshold) '
                  '→ triaging remaining ${remaining.length} tracks in batches of $triageChunk',
            ),
          );

          void recordCancelledRemainingTriageSummary() {
            summaries[groupName] = GroupRoutingSummary(
              groupName: groupName,
              totalItems: groupItems.length,
              sampledCount: sampleCount,
              estimatedDirtyRate: dirtyRate,
              bypassedTriage: false,
              triagedCleanCount: groupCleanCount,
              routedToParserCount: 0,
            );
          }

          var triagedSoFar = sampleCount;
          for (var i = 0; i < remaining.length; i += triageChunk) {
            if (token.isCancelled) {
              recordCancelledRemainingTriageSummary();
              emitProgress(
                TriageProgressEvent(
                  groupName: groupName,
                  phase: TriagePhase.cancelled,
                  completedItems: triagedSoFar,
                  totalItems: groupItems.length,
                  message: "Folder '$groupName': Cancelled during triage.",
                ),
              );
              return buildReport(wasCancelled: true);
            }
            final end = math.min(i + triageChunk, remaining.length);
            final chunk = List<MetadataProbeItem>.unmodifiable(
              remaining.sublist(i, end),
            );

            if (!checkBudgetBeforeCall(
              groupName: groupName,
              estimatedCallUsd: chunk.length * triageCostPerTrack,
              stageLabel: "triage chunk in '$groupName'",
              completedItems: triagedSoFar,
              totalItems: groupItems.length,
            )) {
              skippedDueToBudgetIds.addAll(
                itemsForParser.map((item) => item.itemId),
              );
              skippedDueToBudgetIds.addAll(
                remaining.sublist(i).map((item) => item.itemId),
              );
              summaries[groupName] = GroupRoutingSummary(
                groupName: groupName,
                totalItems: groupItems.length,
                sampledCount: sampleCount,
                estimatedDirtyRate: dirtyRate,
                bypassedTriage: false,
                triagedCleanCount: groupCleanCount,
                routedToParserCount: 0,
              );
              recordRemainingGroupsSkipped(groupIndex + 1);
              return buildReport(wasCancelled: false);
            }

            try {
              final dirtyChunkIds = await triageExecutor(chunk, token);
              triageCalls++;
              estimatedSpentUsd += chunk.length * triageCostPerTrack;

              // Re-check cancellation immediately after await BEFORE mutating
              // cleanIds or itemsForParser.
              if (token.isCancelled) {
                recordCancelledRemainingTriageSummary();
                emitProgress(
                  TriageProgressEvent(
                    groupName: groupName,
                    phase: TriagePhase.cancelled,
                    completedItems: triagedSoFar,
                    totalItems: groupItems.length,
                    message: "Folder '$groupName': Cancelled during triage.",
                  ),
                );
                return buildReport(wasCancelled: true);
              }

              for (final item in chunk) {
                if (dirtyChunkIds.contains(item.itemId)) {
                  itemsForParser.add(item);
                } else {
                  cleanIds.add(item.itemId);
                  groupCleanCount++;
                }
              }
            } catch (error) {
              if (_isCancellationError(error, token)) {
                recordCancelledRemainingTriageSummary();
                emitProgress(
                  TriageProgressEvent(
                    groupName: groupName,
                    phase: TriagePhase.cancelled,
                    completedItems: triagedSoFar,
                    totalItems: groupItems.length,
                    message: "Folder '$groupName': Cancelled during triage.",
                  ),
                );
                return buildReport(wasCancelled: true);
              }
              triageCalls++;
              estimatedSpentUsd += chunk.length * triageCostPerTrack;
              final msg =
                  "Folder '$groupName': Triage chunk failed ($error) — routing ${chunk.length} tracks directly to Parser.";
              warnings.add(msg);
              itemsForParser.addAll(chunk);
            }
            triagedSoFar += chunk.length;
          }
        }
      }

      final chunkResult = await _runParserChunks<T>(
        groupName: groupName,
        items: itemsForParser,
        chunkSize: parserChunk,
        parserExecutor: parserExecutor,
        token: token,
        parsedResults: parsedResults,
        failedItemIds: failedItemIds,
        skippedDueToBudgetIds: skippedDueToBudgetIds,
        errors: errors,
        canExecuteChunk: (chunk, completedSoFar) => checkBudgetBeforeCall(
          groupName: groupName,
          estimatedCallUsd: chunk.length * parserCostPerTrack,
          stageLabel: "parser chunk in '$groupName'",
          completedItems: completedSoFar,
          totalItems: itemsForParser.length,
        ),
        onBatchExecuted: (chunk) {
          parserCalls++;
          estimatedSpentUsd += chunk.length * parserCostPerTrack;
        },
        emitProgress: emitProgress,
      );

      summaries[groupName] = GroupRoutingSummary(
        groupName: groupName,
        totalItems: groupItems.length,
        sampledCount: sampleCount,
        estimatedDirtyRate: dirtyRate,
        bypassedTriage: bypassedRemaining,
        triagedCleanCount: groupCleanCount,
        routedToParserCount: chunkResult.dispatchedCount,
      );

      if (chunkResult.outcome == _ParserChunkOutcome.cancelled) {
        return buildReport(wasCancelled: true);
      }
      if (chunkResult.outcome == _ParserChunkOutcome.budgetExhausted) {
        recordRemainingGroupsSkipped(groupIndex + 1);
        return buildReport(wasCancelled: false);
      }
    }

    emitProgress(
      TriageProgressEvent(
        groupName: 'All',
        phase: TriagePhase.completed,
        completedItems: candidateItems.length,
        totalItems: candidateItems.length,
        message: 'Completed routing ${candidateItems.length} candidate tracks.',
      ),
    );

    return buildReport(wasCancelled: false);
  }

  Future<_ParserChunkResult> _runParserChunks<T>({
    required String groupName,
    required List<MetadataProbeItem> items,
    required int chunkSize,
    required ParserBatchExecutor<T> parserExecutor,
    required CancellationToken token,
    required List<T> parsedResults,
    required List<String> failedItemIds,
    required List<String> skippedDueToBudgetIds,
    required List<String> errors,
    required bool Function(List<MetadataProbeItem> chunk, int completedSoFar)
    canExecuteChunk,
    required void Function(List<MetadataProbeItem> chunk) onBatchExecuted,
    required void Function(TriageProgressEvent event) emitProgress,
  }) async {
    var parsedSoFar = 0;
    for (var i = 0; i < items.length; i += chunkSize) {
      if (token.isCancelled) {
        emitProgress(
          TriageProgressEvent(
            groupName: groupName,
            phase: TriagePhase.cancelled,
            completedItems: parsedSoFar,
            totalItems: items.length,
            message: "Folder '$groupName': Cancelled during parsing.",
          ),
        );
        return _ParserChunkResult(
          outcome: _ParserChunkOutcome.cancelled,
          dispatchedCount: parsedSoFar,
        );
      }
      final end = math.min(i + chunkSize, items.length);
      final chunk = List<MetadataProbeItem>.unmodifiable(items.sublist(i, end));

      if (!canExecuteChunk(chunk, parsedSoFar)) {
        skippedDueToBudgetIds.addAll(
          items.sublist(i).map((item) => item.itemId),
        );
        return _ParserChunkResult(
          outcome: _ParserChunkOutcome.budgetExhausted,
          dispatchedCount: parsedSoFar,
        );
      }

      emitProgress(
        TriageProgressEvent(
          groupName: groupName,
          phase: TriagePhase.parsing,
          completedItems: parsedSoFar,
          totalItems: items.length,
          message:
              "Folder '$groupName': Parsing tracks ${i + 1}–$end of ${items.length}...",
        ),
      );
      try {
        final batchResults = await parserExecutor(chunk, token);
        onBatchExecuted(chunk);
        if (token.isCancelled) {
          emitProgress(
            TriageProgressEvent(
              groupName: groupName,
              phase: TriagePhase.cancelled,
              completedItems: parsedSoFar,
              totalItems: items.length,
              message: "Folder '$groupName': Cancelled during parsing.",
            ),
          );
          return _ParserChunkResult(
            outcome: _ParserChunkOutcome.cancelled,
            dispatchedCount: parsedSoFar,
          );
        }
        parsedResults.addAll(batchResults);
      } catch (error) {
        if (_isCancellationError(error, token)) {
          emitProgress(
            TriageProgressEvent(
              groupName: groupName,
              phase: TriagePhase.cancelled,
              completedItems: parsedSoFar,
              totalItems: items.length,
              message: "Folder '$groupName': Cancelled during parsing.",
            ),
          );
          return _ParserChunkResult(
            outcome: _ParserChunkOutcome.cancelled,
            dispatchedCount: parsedSoFar,
          );
        }
        onBatchExecuted(chunk);
        final msg =
            "Folder '$groupName': Parser chunk ${i + 1}–$end failed ($error).";
        errors.add(msg);
        failedItemIds.addAll(chunk.map((item) => item.itemId));
      }
      parsedSoFar += chunk.length;

      if (token.isCancelled) {
        emitProgress(
          TriageProgressEvent(
            groupName: groupName,
            phase: TriagePhase.cancelled,
            completedItems: parsedSoFar,
            totalItems: items.length,
            message: "Folder '$groupName': Cancelled during parsing.",
          ),
        );
        return _ParserChunkResult(
          outcome: _ParserChunkOutcome.cancelled,
          dispatchedCount: parsedSoFar,
        );
      }
    }
    return _ParserChunkResult(
      outcome: _ParserChunkOutcome.completed,
      dispatchedCount: parsedSoFar,
    );
  }

  static final RegExp _windowsDriveRootPattern = RegExp(r'^[A-Za-z]:/');
  static final RegExp _uncRootPattern = RegExp(r'^//[^/]+/[^/]+(?:/|$)');

  static bool _isWindowsPath(String normalizedPath) {
    return _windowsDriveRootPattern.hasMatch(normalizedPath) ||
        _uncRootPattern.hasMatch(normalizedPath);
  }

  static bool _itemUsesWindowsPath(MetadataProbeItem item) {
    final raw = trimUnicodeWhitespace(item.relativePath).isNotEmpty
        ? item.relativePath
        : item.sourcePath;
    if (raw.contains('\\')) return true;
    final trimmed = trimUnicodeWhitespace(raw);
    return _windowsDriveRootPattern.hasMatch(trimmed) ||
        _uncRootPattern.hasMatch(trimmed);
  }

  /// Normalizes slashes, collapses redundant `//`, and resolves `.` and
  /// interior `..` segments while preserving leading `//` (UNC), `[A-Za-z]:/`
  /// (Windows drive), or `/` (POSIX root).
  String _normalizePath(String raw) {
    final trimmed = trimUnicodeWhitespace(raw).replaceAll('\\', '/');
    if (trimmed.isEmpty) return '';

    String prefix = '';
    String rest = trimmed;
    if (rest.startsWith('//') && !rest.startsWith('///')) {
      final uncMatch = _uncRootPattern.firstMatch(rest);
      if (uncMatch != null) {
        final matched = rest.substring(0, uncMatch.end);
        prefix = matched.endsWith('/') ? matched : '$matched/';
        rest = rest.substring(uncMatch.end);
      } else {
        prefix = '//';
        rest = rest.substring(2);
      }
    } else if (_windowsDriveRootPattern.hasMatch(rest)) {
      prefix = rest.substring(0, 3); // e.g. 'C:/'
      rest = rest.substring(3);
    } else if (rest.startsWith('/')) {
      prefix = '/';
      rest = rest.substring(1);
    }

    final resolved = <String>[];
    for (final segment in rest.split('/')) {
      if (segment.isEmpty || segment == '.') {
        continue;
      }
      if (segment == '..') {
        if (resolved.isNotEmpty && resolved.last != '..') {
          resolved.removeLast();
        } else if (prefix.isEmpty) {
          resolved.add('..');
        }
        continue;
      }
      resolved.add(segment);
    }

    if (prefix.isEmpty) {
      return resolved.join('/');
    }
    return '$prefix${resolved.join('/')}';
  }

  String _normalizeRoot(String? root) {
    if (root == null) return '';
    final normalized = _normalizePath(root);
    if (normalized.isEmpty) return '';
    return normalized.endsWith('/') ? normalized : '$normalized/';
  }

  String _extractFolderGroupKey(
    MetadataProbeItem item,
    String normalizedRoot, {
    required int maxFolderDepth,
  }) {
    final useRelative = trimUnicodeWhitespace(item.relativePath).isNotEmpty;
    var path = _normalizePath(
      useRelative ? item.relativePath : item.sourcePath,
    );

    var strippedRoot = false;
    if (normalizedRoot.isNotEmpty) {
      final matchesRoot = _isWindowsPath(normalizedRoot)
          ? path.toLowerCase().startsWith(normalizedRoot.toLowerCase())
          : path.startsWith(normalizedRoot);
      if (matchesRoot) {
        path = path.substring(normalizedRoot.length);
        strippedRoot = true;
      }
    }

    if (!strippedRoot) {
      if (_windowsDriveRootPattern.hasMatch(path)) {
        path = path.substring(3);
      } else if (_uncRootPattern.hasMatch(path)) {
        final match = _uncRootPattern.firstMatch(path)!;
        path = path.substring(match.end);
      }
    }

    while (path.startsWith('/')) {
      path = path.substring(1);
    }

    final segments = path
        .split('/')
        .where((s) => s.isNotEmpty && s != '.' && s != '..')
        .toList();
    if (segments.length <= 1) {
      return '(Root)';
    }
    final dirSegments = segments.sublist(0, segments.length - 1);
    final depth = math.min(dirSegments.length, maxFolderDepth);
    return dirSegments.sublist(0, depth).join('/');
  }
}
