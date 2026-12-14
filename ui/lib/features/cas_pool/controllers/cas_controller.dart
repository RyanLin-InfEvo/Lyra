// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'package:flutter/foundation.dart';

import '../../../core/bridge/lyra_bridge.dart';
import '../../models/cas_object.dart';
import '../models/cas_models.dart';

export '../models/cas_models.dart';

/// Available tabs in the Content Addressable Storage & Database Explorer view.
enum CasTab {
  /// Tab 1: Storage capacity metrics, integrity validation, and content-addressed blobs browser.
  storageOverview,

  /// Tab 2: SQLite database file health, WAL page checkpoints, and table records count.
  databaseExplorer,

  /// Tab 3: Miniaudio hardware buffers, exclusive mode, database tuning, and ingestion pipeline.
  backendSettings,
}

/// State controller managing CAS storage metrics, tabs, search filtering, and maintenance actions.
class CasController extends ChangeNotifier {
  final LyraBridge? _bridge;

  CasTab _activeTab;
  List<CasObject> _casObjects;
  String _searchQuery = '';

  CasStats? _stats;
  CasVerifyResult? _lastVerifyResult;
  List<CasOrphanItem> _lastInspectedOrphans = const [];
  List<CasPruneFailedFile> _lastPruneFailedFiles = const [];
  String? _lastErrorMessage;

  // Fallback metrics when running without a bridge (e.g. isolated widget/unit tests)
  int _waveformCacheBytes;
  int _databaseBytes;
  int _orphanedCount;
  int _orphanedBytes;

  // Async operation states
  bool _isLoadingStats = false;
  bool _isVerifying = false;
  double _verificationProgress = 0.0;
  bool _isInspectingOrphans = false;
  bool _isPruning = false;
  bool _isClearingWaveforms = false;

  bool _disposed = false;

  /// Creates a new [CasController] instance with optional [bridge] and initial state.
  CasController({
    LyraBridge? bridge,
    bool autoLoad = false,
    CasTab initialTab = CasTab.storageOverview,
    List<CasObject>? initialObjects,
    CasStats? initialStats,
    int? initialWaveformCacheBytes,
    int? initialDatabaseBytes,
    int initialOrphanedCount = 0,
    int initialOrphanedBytes = 0,
  }) : _bridge = bridge,
       _activeTab = initialTab,
       _casObjects = initialObjects != null
           ? List<CasObject>.from(initialObjects)
           : <CasObject>[],
       _stats = initialStats,
       _waveformCacheBytes =
           initialWaveformCacheBytes ?? initialStats?.waveformCacheBytes ?? 0,
       _databaseBytes =
           initialDatabaseBytes ?? initialStats?.databaseBytes ?? 0,
       _orphanedCount = initialStats?.orphanedCount ?? initialOrphanedCount,
       _orphanedBytes = initialStats?.orphanedBytes ?? initialOrphanedBytes {
    if (autoLoad && _bridge != null) {
      loadStats();
    }
  }

  /// Whether this controller has been disposed.
  bool get isDisposed => _disposed;

  /// Whether this controller is connected to a [LyraBridge].
  bool get hasBridge => _bridge != null;

  /// Authoritative `cas.stats` payload when loaded from the backend.
  CasStats? get stats => _stats;

  /// Most recent `cas.verify_all` result, if any.
  CasVerifyResult? get lastVerifyResult => _lastVerifyResult;

  /// Most recent dry-run orphan inspection items.
  List<CasOrphanItem> get lastInspectedOrphans =>
      List.unmodifiable(_lastInspectedOrphans);

  /// Per-file failures reported by the most recent non-dry-run `cas.prune_orphans`.
  List<CasPruneFailedFile> get lastPruneFailedFiles =>
      List.unmodifiable(_lastPruneFailedFiles);

  /// Error message from the most recent failed CAS RPC, if any.
  String? get lastErrorMessage => _lastErrorMessage;

  /// Whether `cas.stats` is currently loading.
  bool get isLoadingStats => _isLoadingStats;

  /// Whether `cas.prune_orphans(dry_run: true)` is currently inspecting orphans.
  bool get isInspectingOrphans => _isInspectingOrphans;

  // ---------------------------------------------------------------------------
  // Tab Management
  // ---------------------------------------------------------------------------

  /// Currently active tab in the CAS Explorer.
  CasTab get activeTab => _activeTab;

  /// Switches the active tab.
  void setTab(CasTab tab) {
    if (_disposed || _activeTab == tab) return;
    _activeTab = tab;
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // CAS Objects & Search Filtering
  // ---------------------------------------------------------------------------

  /// Unmodifiable view of all CAS objects currently loaded.
  List<CasObject> get casObjects => List.unmodifiable(_casObjects);

  /// Updates the list of CAS objects.
  void setCasObjects(List<CasObject> objects) {
    if (_disposed) return;
    _casObjects = List<CasObject>.from(objects);
    notifyListeners();
  }

  /// Current search keyword filtering the CAS blobs list.
  String get searchQuery => _searchQuery;

  /// Updates the search filter query.
  void setSearchQuery(String query) {
    if (_disposed || _searchQuery == query) return;
    _searchQuery = query;
    notifyListeners();
  }

  /// Filtered list of CAS objects matching the current [searchQuery].
  ///
  /// Matches case-insensitively against file SHA-256 hash substring or MIME type.
  List<CasObject> get filteredCasObjects {
    final query = _searchQuery.trim().toLowerCase();
    if (query.isEmpty) {
      return List.unmodifiable(_casObjects);
    }
    return _casObjects.where((obj) {
      final matchesHash = obj.hash.toLowerCase().contains(query);
      final matchesMime = obj.mimeType.toLowerCase().contains(query);
      return matchesHash || matchesMime;
    }).toList();
  }

  // ---------------------------------------------------------------------------
  // Storage Metrics (Authoritative from `cas.stats` when available)
  // ---------------------------------------------------------------------------

  /// Total number of content-addressed physical blobs tracked in DB.
  int get totalBlobs => _stats?.totalObjects ?? _casObjects.length;

  /// Alias for [totalBlobs] matching `cas.stats.total_objects`.
  int get totalObjects => totalBlobs;

  /// Total physical size in bytes across all DB-tracked CAS objects.
  int get totalBytes =>
      _stats?.totalBytes ??
      _casObjects.fold<int>(0, (sum, obj) => sum + obj.sizeBytes);

  /// Cumulative size of audio asset blobs in bytes.
  int get audioBytes =>
      _stats?.audioBytes ??
      _casObjects
          .where(
            (obj) =>
                obj.assetType.toLowerCase() == 'audio' ||
                obj.mimeType.toLowerCase().startsWith('audio/'),
          )
          .fold<int>(0, (sum, obj) => sum + obj.sizeBytes);

  /// Cumulative size of image/cover asset blobs in bytes.
  int get imageBytes =>
      _stats?.imageBytes ??
      _casObjects
          .where(
            (obj) =>
                obj.assetType.toLowerCase().contains('cover') ||
                obj.assetType.toLowerCase().contains('image') ||
                obj.mimeType.toLowerCase().startsWith('image/'),
          )
          .fold<int>(0, (sum, obj) => sum + obj.sizeBytes);

  /// Alias for [imageBytes] preserving backward compatibility.
  int get coverBytes => imageBytes;

  /// Cumulative size of text/lyrics asset blobs in bytes.
  int get textBytes =>
      _stats?.textBytes ??
      _casObjects
          .where(
            (obj) =>
                obj.assetType.toLowerCase().contains('text') ||
                obj.assetType.toLowerCase().contains('lyric') ||
                obj.mimeType.toLowerCase().startsWith('text/'),
          )
          .fold<int>(0, (sum, obj) => sum + obj.sizeBytes);

  /// Cumulative size of other/miscellaneous asset blobs in bytes.
  int get otherBytes {
    if (_stats != null) return _stats!.otherBytes;
    final categorized = audioBytes + imageBytes + textBytes;
    final rem = totalBytes - categorized;
    return rem > 0 ? rem : 0;
  }

  /// Number of physical blob files currently found on disk.
  int get diskObjects => _stats?.diskObjects ?? totalBlobs;

  /// Total physical bytes currently found on disk under `objects/`.
  int get diskBytes => _stats?.diskBytes ?? totalBytes;

  /// Whether DB `Asset` records diverge from physical files on disk.
  bool get hasDiskMismatch => _stats?.hasDiskMismatch ?? false;

  /// Size of precomputed waveform cache files in bytes.
  int get waveformCacheBytes =>
      _stats?.waveformCacheBytes ?? _waveformCacheBytes;

  /// Sets the waveform cache byte size directly (e.g. in isolated tests).
  void setWaveformCacheBytes(int bytes) {
    if (_disposed || waveformCacheBytes == bytes) return;
    _waveformCacheBytes = bytes;
    if (_stats != null) {
      _stats = _stats!.copyWith(waveformCacheBytes: bytes);
    }
    notifyListeners();
  }

  /// Size of SQLite database and index overhead in bytes.
  int get databaseBytes => _stats?.databaseBytes ?? _databaseBytes;

  /// Sets the database overhead byte size directly (e.g. in isolated tests).
  void setDatabaseBytes(int bytes) {
    if (_disposed || databaseBytes == bytes) return;
    _databaseBytes = bytes;
    if (_stats != null) {
      _stats = _stats!.copyWith(databaseBytes: bytes);
    }
    notifyListeners();
  }

  /// Total combined storage pool bytes across all 6 capacity segments.
  int get totalPoolBytes =>
      audioBytes +
      imageBytes +
      textBytes +
      otherBytes +
      waveformCacheBytes +
      databaseBytes;

  /// Formatted string representing the cryptographic immutability status.
  String get immutabilityStatus {
    if (_casObjects.isEmpty && totalBlobs == 0) {
      return 'No Blobs';
    }
    if ((_lastVerifyResult?.hasIssues ?? false) ||
        _casObjects.any((obj) => !obj.verified)) {
      return 'Integrity Warning';
    }
    return 'Verified';
  }

  // ---------------------------------------------------------------------------
  // Backend Stats Loading (`cas.stats`)
  // ---------------------------------------------------------------------------

  Map<String, dynamic>? _extractDataMap(Map<String, dynamic> response) {
    final code = response['code'];
    final status = response['status']?.toString();
    if (status == 'error' || (code is int && (code < 200 || code >= 300))) {
      final err = response['error'];
      final msg =
          (err is Map ? err['message']?.toString() : null) ??
          response['message']?.toString() ??
          'CAS request failed';
      _lastErrorMessage = msg;
      return null;
    }
    final data = response['data'];
    if (data is Map) {
      return Map<String, dynamic>.from(data);
    }
    return null;
  }

  /// Loads authoritative storage metrics via `cas.stats`.
  Future<CasStats?> loadStats({bool clearError = true}) async {
    if (_disposed) return _stats;
    final bridge = _bridge;
    if (bridge == null) return _stats;
    if (_isLoadingStats) return _stats;

    _isLoadingStats = true;
    if (clearError) {
      _lastErrorMessage = null;
    }
    notifyListeners();

    try {
      final response = await bridge.executeCommand(
        'cas.stats',
        const <String, dynamic>{},
      );
      if (_disposed) return null;
      final data = _extractDataMap(response);
      if (data != null) {
        final parsed = CasStats.fromJson(data);
        _stats = parsed;
        _waveformCacheBytes = parsed.waveformCacheBytes;
        _databaseBytes = parsed.databaseBytes;
        _orphanedCount = parsed.orphanedCount;
        _orphanedBytes = parsed.orphanedBytes;
      }
      return _stats;
    } catch (e) {
      if (!_disposed) {
        _lastErrorMessage = formatBridgeError(e);
      }
      return null;
    } finally {
      _isLoadingStats = false;
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Integrity Verification (`cas.verify_all`)
  // ---------------------------------------------------------------------------

  /// Whether a background SHA-256 cryptographic verification is in progress.
  bool get isVerifying => _isVerifying;

  /// Verification progress from 0.0 (started) to 1.0 (completed).
  double get verificationProgress => _verificationProgress;

  /// Initiates a SHA-256 integrity verification pass across all CAS blobs via `cas.verify_all`.
  Future<CasVerifyResult?> verifyIntegrity() async {
    if (_disposed || _isVerifying) return _lastVerifyResult;

    _isVerifying = true;
    _verificationProgress = 0.0;
    _lastErrorMessage = null;
    notifyListeners();

    final bridge = _bridge;
    if (bridge == null) {
      _isVerifying = false;
      _verificationProgress = 1.0;
      if (!_disposed) {
        notifyListeners();
      }
      return _lastVerifyResult;
    }

    try {
      final response = await bridge.executeCommand(
        'cas.verify_all',
        const <String, dynamic>{},
      );
      if (_disposed) return null;
      final data = _extractDataMap(response);
      if (data != null) {
        final result = CasVerifyResult.fromJson(data);
        _lastVerifyResult = result;
        final badHashes = result.mismatches
            .where((m) => m.reason != 'untracked')
            .map((m) => m.fileHash)
            .toSet();
        if (_casObjects.isNotEmpty) {
          _casObjects = _casObjects
              .map(
                (obj) => CasObject(
                  hash: obj.hash,
                  sizeBytes: obj.sizeBytes,
                  mimeType: obj.mimeType,
                  createdAt: obj.createdAt,
                  verified: !badHashes.contains(obj.hash),
                  assetType: obj.assetType,
                  references: obj.references,
                ),
              )
              .toList();
        }
      }
      _verificationProgress = 1.0;
    } catch (e) {
      if (!_disposed) {
        _lastErrorMessage = formatBridgeError(e);
      }
    } finally {
      _isVerifying = false;
      if (!_disposed) {
        notifyListeners();
      }
    }

    if (!_disposed) {
      await loadStats(clearError: false);
    }
    return _lastVerifyResult;
  }

  // ---------------------------------------------------------------------------
  // Orphan Inspection & Pruning (`cas.prune_orphans`)
  // ---------------------------------------------------------------------------

  /// Whether an orphaned blob garbage collection is currently running.
  bool get isPruning => _isPruning;

  /// Number of orphaned unreferenced blobs pending cleanup.
  int get orphanedCount => _stats?.orphanedCount ?? _orphanedCount;

  /// Size in bytes of unreferenced orphaned blobs pending cleanup.
  int get orphanedBytes => _stats?.orphanedBytes ?? _orphanedBytes;

  /// Updates orphaned blob metrics (typically populated from backend query or tests).
  void setOrphanedMetrics({required int count, required int bytes}) {
    if (_disposed) return;
    _orphanedCount = count;
    _orphanedBytes = bytes;
    if (_stats != null) {
      _stats = _stats!.copyWith(orphanedCount: count, orphanedBytes: bytes);
    }
    notifyListeners();
  }

  /// Runs a dry-run orphan inspection (`cas.prune_orphans({ "dry_run": true })`).
  Future<CasPruneResult> inspectOrphans({
    List<String>? fileHashes,
    bool pruneUnreferencedAudio = false,
    bool pruneUnreferencedImages = false,
    bool pruneUnreferencedTexts = false,
  }) async {
    if (_disposed) {
      return const CasPruneResult(dryRun: true);
    }
    final bridge = _bridge;
    if (bridge == null) {
      return CasPruneResult(
        dryRun: true,
        deletedCount: orphanedCount,
        freedBytes: orphanedBytes,
        orphans: _lastInspectedOrphans,
      );
    }

    _isInspectingOrphans = true;
    _lastErrorMessage = null;
    _lastPruneFailedFiles = const [];
    notifyListeners();

    try {
      final params = <String, dynamic>{
        'dry_run': true,
        'file_hashes': ?fileHashes,
        if (pruneUnreferencedAudio) 'prune_unreferenced_audio': true,
        if (pruneUnreferencedImages) 'prune_unreferenced_images': true,
        if (pruneUnreferencedTexts) 'prune_unreferenced_texts': true,
      };
      final response = await bridge.executeCommand('cas.prune_orphans', params);
      if (_disposed) return const CasPruneResult(dryRun: true);
      final data = _extractDataMap(response);
      if (data != null) {
        final result = CasPruneResult.fromJson(data);
        if (fileHashes == null) {
          _lastInspectedOrphans = result.orphans;
        }
        return result;
      }
      return const CasPruneResult(dryRun: true);
    } catch (e) {
      if (!_disposed) {
        _lastErrorMessage = formatBridgeError(e);
      }
      return const CasPruneResult(dryRun: true);
    } finally {
      _isInspectingOrphans = false;
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  /// Prunes unreferenced orphaned blobs from CAS storage via `cas.prune_orphans`.
  ///
  /// When [dryRun] is true, inspects orphans without deleting them.
  /// When [fileHashes] is supplied, restricts deletion to the selected hashes.
  Future<Map<String, dynamic>> pruneOrphans({
    bool dryRun = false,
    List<String>? fileHashes,
    bool pruneUnreferencedAudio = false,
    bool pruneUnreferencedImages = false,
    bool pruneUnreferencedTexts = false,
  }) async {
    if (_disposed || _isPruning) {
      return {
        'orphanedCount': 0,
        'orphanedBytes': 0,
        'deleted_count': 0,
        'freed_bytes': 0,
        'dry_run': dryRun,
        'skipped': true,
        'failed_files': const <Map<String, dynamic>>[],
      };
    }

    final bridge = _bridge;
    if (bridge == null) {
      if (dryRun) {
        return {
          'orphanedCount': orphanedCount,
          'orphanedBytes': orphanedBytes,
          'deleted_count': orphanedCount,
          'freed_bytes': orphanedBytes,
          'dry_run': true,
          'failed_files': const <Map<String, dynamic>>[],
        };
      }
      final freedCount = orphanedCount;
      final freedBytes = orphanedBytes;
      _orphanedCount = 0;
      _orphanedBytes = 0;
      _lastPruneFailedFiles = const [];
      if (_stats != null) {
        _stats = _stats!.copyWith(orphanedCount: 0, orphanedBytes: 0);
      }
      notifyListeners();
      return {
        'orphanedCount': freedCount,
        'orphanedBytes': freedBytes,
        'deleted_count': freedCount,
        'freed_bytes': freedBytes,
        'dry_run': false,
        'failed_files': const <Map<String, dynamic>>[],
      };
    }

    if (dryRun) {
      final result = await inspectOrphans(
        fileHashes: fileHashes,
        pruneUnreferencedAudio: pruneUnreferencedAudio,
        pruneUnreferencedImages: pruneUnreferencedImages,
        pruneUnreferencedTexts: pruneUnreferencedTexts,
      );
      return {
        'orphanedCount': result.deletedCount,
        'orphanedBytes': result.freedBytes,
        'deleted_count': result.deletedCount,
        'freed_bytes': result.freedBytes,
        'pruned_audio_count': result.prunedAudioCount,
        'pruned_image_count': result.prunedImageCount,
        'pruned_text_count': result.prunedTextCount,
        'dry_run': true,
        'orphans': result.orphans,
        'failed_files': result.failedFiles.map((f) => f.toJson()).toList(),
      };
    }

    _isPruning = true;
    _lastErrorMessage = null;
    _lastPruneFailedFiles = const [];
    notifyListeners();

    int deletedCount = 0;
    int freedBytes = 0;
    int prunedAudioCount = 0;
    int prunedImageCount = 0;
    int prunedTextCount = 0;
    List<CasPruneFailedFile> failedFiles = const [];
    String? pruneError;
    try {
      final params = <String, dynamic>{
        'dry_run': false,
        'file_hashes': ?fileHashes,
        if (pruneUnreferencedAudio) 'prune_unreferenced_audio': true,
        if (pruneUnreferencedImages) 'prune_unreferenced_images': true,
        if (pruneUnreferencedTexts) 'prune_unreferenced_texts': true,
      };
      final response = await bridge.executeCommand('cas.prune_orphans', params);
      if (_disposed) {
        return {
          'orphanedCount': 0,
          'orphanedBytes': 0,
          'deleted_count': 0,
          'freed_bytes': 0,
          'dry_run': false,
          'failed_files': const <Map<String, dynamic>>[],
        };
      }
      final data = _extractDataMap(response);
      if (data != null) {
        final result = CasPruneResult.fromJson(data);
        deletedCount = result.deletedCount;
        freedBytes = result.freedBytes;
        prunedAudioCount = result.prunedAudioCount;
        prunedImageCount = result.prunedImageCount;
        prunedTextCount = result.prunedTextCount;
        failedFiles = result.failedFiles;
        _lastPruneFailedFiles = failedFiles;
        final failedHashesLower = failedFiles
            .map((f) => f.fileHash.toLowerCase())
            .toSet();
        final removedHashesLower = result.orphans
            .map((o) => o.fileHash.toLowerCase())
            .where((h) => !failedHashesLower.contains(h))
            .toSet();
        if (removedHashesLower.isNotEmpty) {
          _casObjects = _casObjects
              .where(
                (obj) => !removedHashesLower.contains(obj.hash.toLowerCase()),
              )
              .toList();
          _lastInspectedOrphans = _lastInspectedOrphans
              .where(
                (o) => !removedHashesLower.contains(o.fileHash.toLowerCase()),
              )
              .toList();
        }
      } else {
        pruneError = _lastErrorMessage ?? 'Failed to prune orphaned objects';
      }
    } catch (e) {
      pruneError = formatBridgeError(e);
      if (!_disposed) {
        _lastErrorMessage = pruneError;
      }
    } finally {
      _isPruning = false;
      if (!_disposed) {
        notifyListeners();
      }
    }

    if (!_disposed) {
      await loadStats(clearError: false);
    }

    return {
      'orphanedCount': deletedCount,
      'orphanedBytes': freedBytes,
      'deleted_count': deletedCount,
      'freed_bytes': freedBytes,
      'pruned_audio_count': prunedAudioCount,
      'pruned_image_count': prunedImageCount,
      'pruned_text_count': prunedTextCount,
      'dry_run': false,
      'failed_files': failedFiles.map((f) => f.toJson()).toList(),
      'error': ?pruneError,
    };
  }

  // ---------------------------------------------------------------------------
  // Waveform Cache Clearing (`cas.clear_waveforms`)
  // ---------------------------------------------------------------------------

  /// Whether waveform cache clearing is currently in progress.
  bool get isClearingWaveforms => _isClearingWaveforms;

  /// Clears the waveform cache via `cas.clear_waveforms` and refreshes `cas.stats`.
  Future<void> clearWaveforms() async {
    if (_disposed || _isClearingWaveforms) return;

    _isClearingWaveforms = true;
    _lastErrorMessage = null;
    notifyListeners();

    final bridge = _bridge;
    if (bridge == null) {
      _waveformCacheBytes = 0;
      if (_stats != null) {
        _stats = _stats!.copyWith(waveformCacheBytes: 0);
      }
      _isClearingWaveforms = false;
      if (!_disposed) {
        notifyListeners();
      }
      return;
    }

    try {
      final response = await bridge.executeCommand(
        'cas.clear_waveforms',
        const <String, dynamic>{},
      );
      if (_disposed) return;
      if (_extractDataMap(response) != null) {
        _waveformCacheBytes = 0;
        if (_stats != null) {
          _stats = _stats!.copyWith(waveformCacheBytes: 0);
        }
      }
    } catch (e) {
      if (!_disposed) {
        _lastErrorMessage = formatBridgeError(e);
      }
    } finally {
      _isClearingWaveforms = false;
      if (!_disposed) {
        notifyListeners();
      }
    }

    if (!_disposed) {
      await loadStats(clearError: false);
    }
  }

  // ---------------------------------------------------------------------------
  // Byte Formatting Utilities
  // ---------------------------------------------------------------------------

  /// Formats raw byte count into human-readable representation.
  static String formatBytes(int bytes) {
    if (bytes < 1024) {
      return '$bytes B';
    } else if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    } else if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    } else {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    }
  }

  /// Formatted total storage size (DB-tracked blobs).
  String get formattedTotalBytes => formatBytes(totalBytes);

  /// Formatted physical disk storage size under `objects/`.
  String get formattedDiskBytes => formatBytes(diskBytes);

  /// Formatted audio assets storage size.
  String get formattedAudioBytes => formatBytes(audioBytes);

  /// Formatted cover assets storage size.
  String get formattedCoverBytes => formatBytes(coverBytes);

  /// Formatted image assets storage size (alias to [formattedCoverBytes]).
  String get formattedImageBytes => formattedCoverBytes;

  /// Formatted text/lyrics assets storage size.
  String get formattedTextBytes => formatBytes(textBytes);

  /// Formatted other assets storage size.
  String get formattedOtherBytes => formatBytes(otherBytes);

  /// Formatted waveform cache size.
  String get formattedWaveformCacheBytes => formatBytes(waveformCacheBytes);

  /// Formatted orphaned blobs size.
  String get formattedOrphanedBytes => formatBytes(orphanedBytes);

  /// Formatted database overhead size.
  String get formattedDatabaseBytes => formatBytes(databaseBytes);

  /// Formatted total combined pool storage size.
  String get formattedTotalPoolBytes => formatBytes(totalPoolBytes);

  // ---------------------------------------------------------------------------
  // Lifecycle Management
  // ---------------------------------------------------------------------------

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
