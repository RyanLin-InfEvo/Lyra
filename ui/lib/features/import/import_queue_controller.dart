// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

import '../models/track_probe.dart';
import 'import_staged_item.dart';
import 'metadata_parser_models.dart';

/// Shared queue state controller for [ImportWorkspace] and [LyraSidebar].
///
/// Tracks staged audio files across tab switches so pending items remain intact
/// when navigating the library and [LyraSidebar] can display a quiet pending
/// count badge (hidden when 0).
class ImportQueueController extends ChangeNotifier {
  final List<StagedImportItem> _items = <StagedImportItem>[];
  final Map<String, int> _indexByPath = <String, int>{};
  final Map<String, MetadataProposalDraft> _draftsByPath =
      <String, MetadataProposalDraft>{};
  final Map<String, int> _inFlightProbeTokens = <String, int>{};
  int _nextProbeToken = 0;
  int _nextImportRunToken = 0;
  int? _activeImportRunToken;
  String? _commonRoot;
  bool _isImporting = false;
  bool _isParsing = false;
  bool _cancelImportRequested = false;
  int _importCompleted = 0;
  int _importTotal = 0;
  bool _isDisposed = false;

  static String _normalizeKey(String sourcePath) => sourcePath.trim();

  List<StagedImportItem> get items =>
      List<StagedImportItem>.unmodifiable(_items);

  Map<String, MetadataProposalDraft> get draftsByPath =>
      Map<String, MetadataProposalDraft>.unmodifiable(_draftsByPath);

  String? get commonRoot => _commonRoot;

  /// Whether a batch import run is currently active.
  bool get isImporting => _isImporting;

  /// Whether an AI metadata parsing run is currently active.
  bool get isParsing => _isParsing;

  /// Whether cancellation has been requested for the active import run.
  bool get cancelImportRequested => _cancelImportRequested;

  /// Number of items processed so far in the active import run.
  int get importCompleted => _importCompleted;

  /// Total number of items scheduled in the active import run.
  int get importTotal => _importTotal;

  /// Whether any import, AI parse, or metadata probe is currently in flight.
  bool get hasActiveWork =>
      _isImporting || _isParsing || _inFlightProbeTokens.isNotEmpty;

  /// Starts a new batch import run and returns a monotonic run token.
  ///
  /// Passing the returned token to [endImportRun] ensures a superseded or
  /// disposed import loop cannot clear [isImporting] while a newer run is
  /// active.
  int beginImportRun({int total = 0}) {
    final token = ++_nextImportRunToken;
    if (_isDisposed) return token;
    _activeImportRunToken = token;
    _isImporting = true;
    _cancelImportRequested = false;
    _importCompleted = 0;
    _importTotal = total < 0 ? 0 : total;
    _safeNotify();
    return token;
  }

  /// Updates progress counters for the active batch import run identified by
  /// [token]. Ignores stale updates from superseded runs and clamps
  /// [completed] to `[0, total]` whenever `total > 0`.
  void updateImportProgress(int token, {required int completed, int? total}) {
    if (_isDisposed || _activeImportRunToken != token) return;
    final nextTotal = total != null ? (total < 0 ? 0 : total) : _importTotal;
    var nextCompleted = completed < 0 ? 0 : completed;
    if (nextTotal > 0 && nextCompleted > nextTotal) {
      nextCompleted = nextTotal;
    }
    if (_importCompleted == nextCompleted && _importTotal == nextTotal) return;
    _importCompleted = nextCompleted;
    _importTotal = nextTotal;
    _safeNotify();
  }

  /// Requests cancellation of the currently active batch import run.
  void requestCancelImport() {
    if (_isDisposed || !_isImporting || _cancelImportRequested) return;
    _cancelImportRequested = true;
    _safeNotify();
  }

  /// Returns `true` if the import run identified by [token] has been cancelled,
  /// superseded by a newer run, or this controller has been disposed.
  bool isImportRunCancelled(int token) =>
      _isDisposed || _activeImportRunToken != token || _cancelImportRequested;

  /// Ends the batch import run identified by [token].
  ///
  /// Ignores stale completions if a newer run has superseded [token].
  void endImportRun(int token) {
    if (_isDisposed || _activeImportRunToken != token) return;
    _activeImportRunToken = null;
    _cancelImportRequested = false;
    _importCompleted = 0;
    _importTotal = 0;
    if (!_isImporting) return;
    _isImporting = false;
    _safeNotify();
  }

  /// Marks whether a batch import run is currently active.
  ///
  /// No-op if [isImporting] is already equal to [value], so calling
  /// `setImporting(true)` during a token-managed run does not clobber the
  /// active run token or pending cancellation state.
  void setImporting(bool value) {
    if (_isDisposed || _isImporting == value) return;
    if (value) {
      _activeImportRunToken = ++_nextImportRunToken;
      _cancelImportRequested = false;
      _importCompleted = 0;
      _importTotal = 0;
    } else {
      _activeImportRunToken = null;
      _cancelImportRequested = false;
      _importCompleted = 0;
      _importTotal = 0;
    }
    _isImporting = value;
    _safeNotify();
  }

  /// Marks whether an AI metadata parsing run is currently active.
  void setParsing(bool value) {
    if (_isDisposed || _isParsing == value) return;
    _isParsing = value;
    _safeNotify();
  }

  /// Records that a metadata probe request is currently in flight for [sourcePath]
  /// and returns a monotonic token identifying this probe attempt.
  ///
  /// Ignores paths that are not currently queued so [_inFlightProbeTokens]
  /// cannot leak entries for removed or unknown paths.
  int markProbeStarted(String sourcePath) {
    final token = ++_nextProbeToken;
    if (_isDisposed) return token;
    final key = _normalizeKey(sourcePath);
    if (key.isEmpty || !_indexByPath.containsKey(key)) return token;
    final hadEntry = _inFlightProbeTokens.containsKey(key);
    _inFlightProbeTokens[key] = token;
    if (!hadEntry) {
      _safeNotify();
    }
    return token;
  }

  /// Returns `true` if a metadata probe request is currently in flight for [sourcePath].
  bool isProbeInFlight(String sourcePath) =>
      _inFlightProbeTokens.containsKey(_normalizeKey(sourcePath));

  /// Clears the in-flight probe marker for [sourcePath] if [probeToken] matches
  /// the active probe attempt (or unconditionally when [probeToken] is omitted).
  void clearProbeInFlight(String sourcePath, {int? probeToken}) {
    if (_isDisposed) return;
    final key = _normalizeKey(sourcePath);
    if (probeToken != null && _inFlightProbeTokens[key] != probeToken) {
      return;
    }
    final removed = _inFlightProbeTokens.remove(key);
    if (removed != null) {
      _safeNotify();
    }
  }

  /// Number of staged items not yet imported (pending, probing, failed, or
  /// canceled). Drives the quiet sidebar badge (hidden when 0).
  int get pendingCount =>
      _items.where((item) => item.status != ImportItemStatus.imported).length;

  /// Number of staged items that are not currently probing, have no probe
  /// error, and are not yet imported (matching [StagedImportItem.canImport]
  /// eligibility independent of row selection).
  int get readyCount => _items
      .where(
        (item) =>
            !item.isProbing &&
            item.probeError == null &&
            item.status != ImportItemStatus.imported,
      )
      .length;

  /// Number of items already imported in this session.
  int get importedCount =>
      _items.where((item) => item.status == ImportItemStatus.imported).length;

  void _safeNotify() {
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  void _rebuildIndex({int fromIndex = 0}) {
    for (var i = fromIndex; i < _items.length; i++) {
      _indexByPath[_items[i].sourcePath] = i;
    }
  }

  /// Enqueues local file [paths] (deduplicating against already-queued paths).
  /// Returns the newly added [StagedImportItem]s.
  List<StagedImportItem> enqueuePaths(
    Iterable<String> paths, {
    String? commonRoot,
    bool startProbing = true,
  }) {
    if (_isDisposed) return const <StagedImportItem>[];
    final wasEmpty = _items.isEmpty;
    final previousPaths = (!wasEmpty && (_commonRoot?.trim().isEmpty ?? true))
        ? _items.map((e) => e.sourcePath).toList()
        : const <String>[];
    final added = <StagedImportItem>[];
    for (final raw in paths) {
      final trimmed = _normalizeKey(raw);
      if (trimmed.isEmpty || _indexByPath.containsKey(trimmed)) continue;
      final item = StagedImportItem(
        sourcePath: trimmed,
        isProbing: startProbing,
      );
      _indexByPath[trimmed] = _items.length;
      _items.add(item);
      added.add(item);
    }
    if (added.isNotEmpty) {
      _updateCommonRootOnEnqueue(
        wasEmpty: wasEmpty,
        previousPaths: previousPaths,
        addedPaths: added.map((e) => e.sourcePath).toList(),
        incomingCommonRoot: commonRoot,
      );
      _safeNotify();
    }
    return added;
  }

  /// Adds pre-probed items directly (useful for testing or external handoffs).
  ///
  /// Each [StagedImportItem.sourcePath] is stored as the canonical trimmed key.
  void enqueueProbedItems(
    Iterable<TrackProbeMetadata> probes, {
    String? commonRoot,
  }) {
    if (_isDisposed) return;
    final wasEmpty = _items.isEmpty;
    final previousPaths = (!wasEmpty && (_commonRoot?.trim().isEmpty ?? true))
        ? _items.map((e) => e.sourcePath).toList()
        : const <String>[];
    final addedPaths = <String>[];
    for (final probe in probes) {
      final path = _normalizeKey(probe.sourcePath);
      if (path.isEmpty || _indexByPath.containsKey(path)) continue;
      final item = StagedImportItem(sourcePath: path, isProbing: false)
        ..probe = probe;
      _indexByPath[path] = _items.length;
      _items.add(item);
      addedPaths.add(path);
    }
    if (addedPaths.isNotEmpty) {
      _updateCommonRootOnEnqueue(
        wasEmpty: wasEmpty,
        previousPaths: previousPaths,
        addedPaths: addedPaths,
        incomingCommonRoot: commonRoot,
      );
      _safeNotify();
    }
  }

  /// Updates probe result for [sourcePath].
  ///
  /// Ignores stale completions when [probeToken] does not match the active
  /// in-flight probe attempt for [sourcePath]. Omitting [probeToken]
  /// unconditionally applies the result and clears any active probe marker.
  void setProbeResult(
    String sourcePath,
    TrackProbeMetadata probe, {
    int? probeToken,
  }) {
    if (_isDisposed) return;
    final key = _normalizeKey(sourcePath);
    if (probeToken != null && _inFlightProbeTokens[key] != probeToken) {
      return;
    }
    _inFlightProbeTokens.remove(key);
    final idx = _indexByPath[key];
    if (idx == null) return;
    _items[idx]
      ..probe = probe
      ..isProbing = false
      ..probeError = null;
    _safeNotify();
  }

  /// Records a probe error for [sourcePath].
  ///
  /// Ignores stale completions when [probeToken] does not match the active
  /// in-flight probe attempt for [sourcePath]. Omitting [probeToken]
  /// unconditionally records the error and clears any active probe marker.
  void setProbeError(
    String sourcePath,
    String errorMessage, {
    int? probeToken,
  }) {
    if (_isDisposed) return;
    final key = _normalizeKey(sourcePath);
    if (probeToken != null && _inFlightProbeTokens[key] != probeToken) {
      return;
    }
    _inFlightProbeTokens.remove(key);
    final idx = _indexByPath[key];
    if (idx == null) return;
    _items[idx]
      ..isProbing = false
      ..probeError = errorMessage;
    _safeNotify();
  }

  /// Resets a probe-failed item back to probing state so the probe loop can
  /// re-attempt metadata extraction, clearing any stale cached draft.
  void retryProbe(String sourcePath) {
    if (_isDisposed) return;
    final key = _normalizeKey(sourcePath);
    final idx = _indexByPath[key];
    if (idx == null) return;
    final item = _items[idx];
    if (item.probeError == null) return;
    _inFlightProbeTokens.remove(key);
    _draftsByPath.remove(key);
    item
      ..probe = null
      ..probeError = null
      ..isProbing = true;
    _safeNotify();
  }

  /// Updates the cached [MetadataProposalDraft] map from [MetadataParserView].
  ///
  /// Ignores drafts whose `sourcePath` is not currently queued. When [notify]
  /// is `false`, updates cached drafts silently without triggering listener
  /// rebuilds (e.g. sidebar badge listeners whose [pendingCount] is unaffected
  /// by draft edits).
  void updateDrafts(
    Iterable<MetadataProposalDraft> drafts, {
    bool notify = true,
  }) {
    if (_isDisposed) return;
    var updated = false;
    for (final draft in drafts) {
      final key = _normalizeKey(draft.probeItem.sourcePath);
      if (key.isEmpty || !_indexByPath.containsKey(key)) continue;
      _draftsByPath[key] = draft;
      updated = true;
    }
    if (notify && updated) {
      _safeNotify();
    }
  }

  /// Updates the lifecycle status of a single queued item.
  void setItemStatus(
    String sourcePath,
    ImportItemStatus status, {
    String? importError,
  }) {
    if (_isDisposed) return;
    final key = _normalizeKey(sourcePath);
    final idx = _indexByPath[key];
    if (idx == null) return;
    _items[idx]
      ..status = status
      ..importError = importError;
    _safeNotify();
  }

  /// Removes a single item from the queue.
  void removeItem(String sourcePath) {
    if (_isDisposed) return;
    final key = _normalizeKey(sourcePath);
    final removedProbe = _inFlightProbeTokens.remove(key);
    final idx = _indexByPath.remove(key);
    _draftsByPath.remove(key);
    if (idx != null) {
      _items.removeAt(idx);
      _rebuildIndex(fromIndex: idx);
      _recomputeCommonRootAfterRemoval();
      _safeNotify();
    } else if (removedProbe != null) {
      _safeNotify();
    }
  }

  /// Clears all items that have already been imported.
  void clearCompleted() {
    if (_isDisposed) return;
    final removedPaths = _items
        .where((e) => e.status == ImportItemStatus.imported)
        .map((e) => e.sourcePath)
        .toSet();
    if (removedPaths.isEmpty) return;
    _items.removeWhere((e) => removedPaths.contains(e.sourcePath));
    for (final path in removedPaths) {
      _indexByPath.remove(path);
      _draftsByPath.remove(path);
      _inFlightProbeTokens.remove(path);
    }
    _rebuildIndex();
    _recomputeCommonRootAfterRemoval();
    _safeNotify();
  }

  /// Clears the entire queue and requests cancellation if a batch import run
  /// is currently active.
  void clearAll() {
    if (_isDisposed) return;
    final needsCancel = _isImporting && !_cancelImportRequested;
    if (_items.isEmpty &&
        _draftsByPath.isEmpty &&
        _inFlightProbeTokens.isEmpty &&
        !needsCancel) {
      return;
    }
    _items.clear();
    _indexByPath.clear();
    _draftsByPath.clear();
    _inFlightProbeTokens.clear();
    _commonRoot = null;
    if (needsCancel) {
      _cancelImportRequested = true;
    }
    _safeNotify();
  }

  void notifyQueueMutated() => _safeNotify();

  void _recomputeCommonRootAfterRemoval() {
    if (_items.isEmpty) {
      _commonRoot = null;
      return;
    }
    if (_items.length >= 2) {
      _commonRoot = _longestCommonDirectoryPrefix(
        _items.map((e) => _parentDirectory(e.sourcePath)).toList(),
      );
      return;
    }
    final currentRoot = _commonRoot;
    if (currentRoot == null) return;
    final parent = _parentDirectory(_items.first.sourcePath);
    if (parent != currentRoot && !parent.startsWith('$currentRoot/')) {
      _commonRoot = null;
    }
  }

  void _updateCommonRootOnEnqueue({
    required bool wasEmpty,
    required List<String> previousPaths,
    required List<String> addedPaths,
    String? incomingCommonRoot,
  }) {
    final normalizedIncoming = incomingCommonRoot == null
        ? ''
        : _normalizeDirectoryPath(incomingCommonRoot);
    final hasIncoming = _isValidDirectoryRoot(normalizedIncoming);

    if (wasEmpty) {
      if (hasIncoming) {
        _commonRoot = normalizedIncoming;
      } else if (addedPaths.length >= 2) {
        _commonRoot = _longestCommonDirectoryPrefix(
          addedPaths.map(_parentDirectory).toList(),
        );
      }
      return;
    }

    final previousRoot = _commonRoot?.trim();
    final previousDirs = (previousRoot != null && previousRoot.isNotEmpty)
        ? <String>[previousRoot]
        : previousPaths.map(_parentDirectory).toList();
    final newDirs = hasIncoming
        ? <String>[normalizedIncoming]
        : addedPaths.map(_parentDirectory).toList();

    _commonRoot = _longestCommonDirectoryPrefix(<String>[
      ...previousDirs,
      ...newDirs,
    ]);
  }

  static bool _isValidDirectoryRoot(String normalized) {
    if (normalized.isEmpty || normalized == '/') return false;
    final parts = normalized.split('/');
    if (parts.first.isEmpty) {
      if (parts.length >= 2 && parts[1].isEmpty) {
        return parts.length >= 4 && parts[2].isNotEmpty && parts[3].isNotEmpty;
      }
      return parts.length >= 2 && parts.any((s) => s.isNotEmpty);
    }
    if (_isWindowsDriveSegment(parts.first)) {
      return parts.length >= 2 && parts[1].isNotEmpty;
    }
    return true;
  }

  static String _normalizeDirectoryPath(String path) {
    var normalized = path.trim().replaceAll('\\', '/');
    while (normalized.length > 1 && normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }

  static String _parentDirectory(String filePath) {
    final normalized = _normalizeDirectoryPath(filePath);
    final idx = normalized.lastIndexOf('/');
    if (idx < 0) return '';
    if (idx == 0) return '/';
    return normalized.substring(0, idx);
  }

  static bool _isWindowsDriveSegment(String seg) {
    if (seg.length != 2 || seg[1] != ':') return false;
    final c = seg.codeUnitAt(0);
    return (c >= 65 && c <= 90) || (c >= 97 && c <= 122);
  }

  static String? _longestCommonDirectoryPrefix(List<String> directories) {
    if (directories.isEmpty) return null;
    final splitDirs = <List<String>>[];
    for (final dir in directories) {
      final normalized = _normalizeDirectoryPath(dir);
      if (normalized.isEmpty || normalized == '/') {
        return null;
      }
      splitDirs.add(normalized.split('/'));
    }

    final minLen = splitDirs
        .map((s) => s.length)
        .reduce((a, b) => a < b ? a : b);
    final common = <String>[];
    for (var i = 0; i < minLen; i++) {
      final seg = splitDirs.first[i];
      if (splitDirs.every((s) => s[i] == seg)) {
        common.add(seg);
      } else {
        break;
      }
    }

    if (common.isEmpty) return null;
    if (common.first.isEmpty) {
      // UNC path (`//server/share/...` splits to `['', '', 'server', 'share', ...]`)
      // requires at least server and share segments.
      if (common.length >= 2 && common[1].isEmpty) {
        if (common.length < 4 || common[2].isEmpty || common[3].isEmpty) {
          return null;
        }
      } else if (common.length < 2 || !common.any((s) => s.isNotEmpty)) {
        return null;
      }
    } else if (_isWindowsDriveSegment(common.first)) {
      if (common.length < 2) {
        return null;
      }
    }
    return common.join('/');
  }

  @override
  void dispose() {
    _isDisposed = true;
    _activeImportRunToken = null;
    _cancelImportRequested = true;
    _isImporting = false;
    _isParsing = false;
    _importCompleted = 0;
    _importTotal = 0;
    _inFlightProbeTokens.clear();
    super.dispose();
  }
}
