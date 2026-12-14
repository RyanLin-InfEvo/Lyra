// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

int _parseInt(dynamic val, {int defaultValue = 0}) {
  if (val is int) return val;
  if (val is num) return val.toInt();
  if (val is String) return int.tryParse(val) ?? defaultValue;
  return defaultValue;
}

double? _parseDoubleOrNull(dynamic val) {
  if (val is num) return val.toDouble();
  if (val is String) return double.tryParse(val);
  return null;
}

bool _parseBool(dynamic val, {bool defaultValue = false}) {
  if (val is bool) return val;
  if (val is num) return val != 0;
  if (val is String) {
    final lower = val.toLowerCase();
    if (lower == 'true' || lower == '1') return true;
    if (lower == 'false' || lower == '0') return false;
  }
  return defaultValue;
}

/// Authoritative storage metrics returned by `cas.stats`.
@immutable
class CasStats {
  final int totalObjects;
  final int totalBytes;
  final int audioBytes;
  final int imageBytes;
  final int textBytes;
  final int otherBytes;
  final int diskObjects;
  final int diskBytes;
  final bool hasDiskMismatch;
  final int waveformCacheBytes;
  final int databaseBytes;
  final int orphanedCount;
  final int orphanedBytes;

  const CasStats({
    this.totalObjects = 0,
    this.totalBytes = 0,
    this.audioBytes = 0,
    this.imageBytes = 0,
    this.textBytes = 0,
    this.otherBytes = 0,
    this.diskObjects = 0,
    this.diskBytes = 0,
    this.hasDiskMismatch = false,
    this.waveformCacheBytes = 0,
    this.databaseBytes = 0,
    this.orphanedCount = 0,
    this.orphanedBytes = 0,
  });

  factory CasStats.fromJson(Map<String, dynamic> json) {
    return CasStats(
      totalObjects: _parseInt(json['total_objects']),
      totalBytes: _parseInt(json['total_bytes']),
      audioBytes: _parseInt(json['audio_bytes']),
      imageBytes: _parseInt(json['image_bytes']),
      textBytes: _parseInt(json['text_bytes']),
      otherBytes: _parseInt(json['other_bytes']),
      diskObjects: _parseInt(json['disk_objects']),
      diskBytes: _parseInt(json['disk_bytes']),
      hasDiskMismatch: _parseBool(json['has_disk_mismatch']),
      waveformCacheBytes: _parseInt(json['waveform_cache_bytes']),
      databaseBytes: _parseInt(json['database_bytes']),
      orphanedCount: _parseInt(json['orphaned_count']),
      orphanedBytes: _parseInt(json['orphaned_bytes']),
    );
  }

  CasStats copyWith({
    int? totalObjects,
    int? totalBytes,
    int? audioBytes,
    int? imageBytes,
    int? textBytes,
    int? otherBytes,
    int? diskObjects,
    int? diskBytes,
    bool? hasDiskMismatch,
    int? waveformCacheBytes,
    int? databaseBytes,
    int? orphanedCount,
    int? orphanedBytes,
  }) {
    return CasStats(
      totalObjects: totalObjects ?? this.totalObjects,
      totalBytes: totalBytes ?? this.totalBytes,
      audioBytes: audioBytes ?? this.audioBytes,
      imageBytes: imageBytes ?? this.imageBytes,
      textBytes: textBytes ?? this.textBytes,
      otherBytes: otherBytes ?? this.otherBytes,
      diskObjects: diskObjects ?? this.diskObjects,
      diskBytes: diskBytes ?? this.diskBytes,
      hasDiskMismatch: hasDiskMismatch ?? this.hasDiskMismatch,
      waveformCacheBytes: waveformCacheBytes ?? this.waveformCacheBytes,
      databaseBytes: databaseBytes ?? this.databaseBytes,
      orphanedCount: orphanedCount ?? this.orphanedCount,
      orphanedBytes: orphanedBytes ?? this.orphanedBytes,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CasStats &&
          runtimeType == other.runtimeType &&
          totalObjects == other.totalObjects &&
          totalBytes == other.totalBytes &&
          audioBytes == other.audioBytes &&
          imageBytes == other.imageBytes &&
          textBytes == other.textBytes &&
          otherBytes == other.otherBytes &&
          diskObjects == other.diskObjects &&
          diskBytes == other.diskBytes &&
          hasDiskMismatch == other.hasDiskMismatch &&
          waveformCacheBytes == other.waveformCacheBytes &&
          databaseBytes == other.databaseBytes &&
          orphanedCount == other.orphanedCount &&
          orphanedBytes == other.orphanedBytes;

  @override
  int get hashCode => Object.hash(
    totalObjects,
    totalBytes,
    audioBytes,
    imageBytes,
    textBytes,
    otherBytes,
    diskObjects,
    diskBytes,
    hasDiskMismatch,
    waveformCacheBytes,
    databaseBytes,
    orphanedCount,
    orphanedBytes,
  );
}

/// Individual mismatch reported by `cas.verify_all`.
@immutable
class CasVerifyMismatch {
  final String fileHash;
  final String reason;
  final String? expectedHash;
  final String? actualHash;
  final String? path;

  const CasVerifyMismatch({
    required this.fileHash,
    required this.reason,
    this.expectedHash,
    this.actualHash,
    this.path,
  });

  factory CasVerifyMismatch.fromJson(Map<String, dynamic> json) {
    return CasVerifyMismatch(
      fileHash: json['file_hash']?.toString() ?? '',
      reason: json['reason']?.toString() ?? 'unknown',
      expectedHash: json['expected_hash']?.toString(),
      actualHash: json['actual_hash']?.toString(),
      path: json['path']?.toString(),
    );
  }
}

/// Result summary returned by `cas.verify_all`.
@immutable
class CasVerifyResult {
  final int checked;
  final int valid;
  final int missing;
  final int corrupted;
  final int untracked;
  final List<CasVerifyMismatch> mismatches;

  const CasVerifyResult({
    this.checked = 0,
    this.valid = 0,
    this.missing = 0,
    this.corrupted = 0,
    this.untracked = 0,
    this.mismatches = const [],
  });

  bool get hasIssues =>
      missing > 0 || corrupted > 0 || untracked > 0 || mismatches.isNotEmpty;

  factory CasVerifyResult.fromJson(Map<String, dynamic> json) {
    final rawMismatches = json['mismatches'];
    final mismatches = rawMismatches is List
        ? rawMismatches
              .whereType<Map>()
              .map(
                (m) => CasVerifyMismatch.fromJson(Map<String, dynamic>.from(m)),
              )
              .toList()
        : const <CasVerifyMismatch>[];

    return CasVerifyResult(
      checked: _parseInt(json['checked']),
      valid: _parseInt(json['valid']),
      missing: _parseInt(json['missing']),
      corrupted: _parseInt(json['corrupted']),
      untracked: _parseInt(json['untracked']),
      mismatches: mismatches,
    );
  }
}

/// Provenance record from `Source_Data` attached to an orphaned CAS blob.
@immutable
class CasOrphanSourceData {
  final String id;
  final String sourceType;
  final String? originalPath;
  final String? createdAt;
  final String? note;

  const CasOrphanSourceData({
    required this.id,
    required this.sourceType,
    this.originalPath,
    this.createdAt,
    this.note,
  });

  factory CasOrphanSourceData.fromJson(Map<String, dynamic> json) {
    return CasOrphanSourceData(
      id: json['id']?.toString() ?? '',
      sourceType: json['source_type']?.toString() ?? 'unknown',
      originalPath: json['original_path']?.toString(),
      createdAt: json['created_at']?.toString(),
      note: json['note']?.toString(),
    );
  }
}

/// On-demand probe metadata for an orphaned CAS blob (`audio`, `image`, `text`, `other`).
@immutable
class CasOrphanInspection {
  final String kind;
  final String? format;
  final double? duration;
  final int? sampleRate;
  final int? channels;
  final bool? hasCoverArt;
  final String? title;
  final String? artist;
  final String? album;
  final int? width;
  final int? height;
  final String? preview;
  final bool truncated;
  final String? probeError;

  const CasOrphanInspection({
    required this.kind,
    this.format,
    this.duration,
    this.sampleRate,
    this.channels,
    this.hasCoverArt,
    this.title,
    this.artist,
    this.album,
    this.width,
    this.height,
    this.preview,
    this.truncated = false,
    this.probeError,
  });

  factory CasOrphanInspection.fromJson(Map<String, dynamic> json) {
    return CasOrphanInspection(
      kind: json['kind']?.toString() ?? 'other',
      format: json['format']?.toString(),
      duration: _parseDoubleOrNull(json['duration']),
      sampleRate: json['sample_rate'] != null
          ? _parseInt(json['sample_rate'])
          : null,
      channels: json['channels'] != null ? _parseInt(json['channels']) : null,
      hasCoverArt: json['has_cover_art'] is bool
          ? json['has_cover_art'] as bool
          : null,
      title: json['title']?.toString(),
      artist: json['artist']?.toString(),
      album: json['album']?.toString(),
      width: json['width'] != null ? _parseInt(json['width']) : null,
      height: json['height'] != null ? _parseInt(json['height']) : null,
      preview: json['preview']?.toString(),
      truncated: _parseBool(json['truncated']),
      probeError: json['probe_error']?.toString(),
    );
  }
}

/// Individual orphaned blob entry returned by `cas.prune_orphans`.
@immutable
class CasOrphanItem {
  final String fileHash;
  final String source;
  final String? path;
  final bool fileExists;
  final int fileSize;
  final String mimeType;
  final String assetType;
  final String? createdAt;
  final List<CasOrphanSourceData> sourceData;
  final CasOrphanInspection? inspection;

  const CasOrphanItem({
    required this.fileHash,
    required this.source,
    this.path,
    this.fileExists = true,
    this.fileSize = 0,
    this.mimeType = '',
    this.assetType = 'other',
    this.createdAt,
    this.sourceData = const [],
    this.inspection,
  });

  bool get isDbOrphan => source == 'db_orphan';
  bool get isDiskUntracked => source == 'disk_untracked';

  String get sourceLabel => isDiskUntracked ? 'Disk Untracked' : 'DB Orphan';

  String get shortHash {
    if (fileHash.length <= 16) return fileHash;
    return '${fileHash.substring(0, 8)}...${fileHash.substring(fileHash.length - 6)}';
  }

  factory CasOrphanItem.fromJson(Map<String, dynamic> json) {
    final rawSourceData = json['source_data'];
    final sourceDataList = rawSourceData is List
        ? rawSourceData
              .whereType<Map>()
              .map(
                (s) =>
                    CasOrphanSourceData.fromJson(Map<String, dynamic>.from(s)),
              )
              .toList()
        : const <CasOrphanSourceData>[];

    final rawInspection = json['inspection'];
    final inspection = rawInspection is Map
        ? CasOrphanInspection.fromJson(Map<String, dynamic>.from(rawInspection))
        : null;

    return CasOrphanItem(
      fileHash: json['file_hash']?.toString() ?? '',
      source: json['source']?.toString() ?? 'db_orphan',
      path: json['path']?.toString(),
      fileExists: _parseBool(json['file_exists'], defaultValue: true),
      fileSize: _parseInt(json['file_size']),
      mimeType: json['mime_type']?.toString() ?? '',
      assetType: json['asset_type']?.toString() ?? 'other',
      createdAt: json['created_at']?.toString(),
      sourceData: sourceDataList,
      inspection: inspection,
    );
  }
}

/// Per-file failure entry reported in `cas.prune_orphans` `failed_files`.
@immutable
class CasPruneFailedFile {
  final String fileHash;
  final String source;
  final String path;
  final String stage;
  final String reason;

  const CasPruneFailedFile({
    required this.fileHash,
    this.source = 'db_orphan',
    this.path = '',
    this.stage = 'remove',
    required this.reason,
  });

  bool get isDiskUntracked => source == 'disk_untracked';
  bool get isDbOrphan => source == 'db_orphan';
  bool get isPruneStaging => source == 'prune_staging';
  String get sourceLabel => switch (source) {
    'disk_untracked' => 'Disk Untracked',
    'db_orphan' => 'DB Orphan',
    'prune_staging' => 'Prune Staging',
    _ => source,
  };

  String get shortHash =>
      fileHash.length > 12 ? fileHash.substring(0, 12) : fileHash;

  factory CasPruneFailedFile.fromJson(Map<String, dynamic> json) {
    return CasPruneFailedFile(
      fileHash: json['file_hash']?.toString() ?? '',
      source: json['source']?.toString() ?? 'db_orphan',
      path: json['path']?.toString() ?? '',
      stage: json['stage']?.toString() ?? 'remove',
      reason: json['reason']?.toString() ?? 'Unknown error',
    );
  }

  Map<String, dynamic> toJson() => {
    'file_hash': fileHash,
    'source': source,
    'path': path,
    'stage': stage,
    'reason': reason,
  };
}

/// Result payload returned by `cas.prune_orphans`.
@immutable
class CasPruneResult {
  final bool dryRun;
  final int deletedCount;
  final int freedBytes;
  final int prunedAudioCount;
  final int prunedImageCount;
  final int prunedTextCount;
  final List<String> prunedAudioHashes;
  final List<String> prunedImageHashes;
  final List<String> prunedTextHashes;
  final List<CasOrphanItem> orphans;
  final List<CasPruneFailedFile> failedFiles;

  const CasPruneResult({
    required this.dryRun,
    this.deletedCount = 0,
    this.freedBytes = 0,
    this.prunedAudioCount = 0,
    this.prunedImageCount = 0,
    this.prunedTextCount = 0,
    this.prunedAudioHashes = const [],
    this.prunedImageHashes = const [],
    this.prunedTextHashes = const [],
    this.orphans = const [],
    this.failedFiles = const [],
  });

  int get totalPrunedEntities =>
      prunedAudioCount + prunedImageCount + prunedTextCount;

  bool get hasFailures => failedFiles.isNotEmpty;

  factory CasPruneResult.fromJson(Map<String, dynamic> json) {
    final rawOrphans = json['orphans'];
    final orphans = rawOrphans is List
        ? rawOrphans
              .whereType<Map>()
              .map((o) => CasOrphanItem.fromJson(Map<String, dynamic>.from(o)))
              .toList()
        : const <CasOrphanItem>[];

    final rawFailed = json['failed_files'];
    final failedFiles = rawFailed is List
        ? rawFailed
              .whereType<Map>()
              .map(
                (f) =>
                    CasPruneFailedFile.fromJson(Map<String, dynamic>.from(f)),
              )
              .toList()
        : const <CasPruneFailedFile>[];

    List<String> parseHashList(dynamic raw) {
      if (raw is! List) return const <String>[];
      return raw.whereType<String>().toList();
    }

    final audioHashes = parseHashList(json['pruned_audio_hashes']);
    final imageHashes = parseHashList(json['pruned_image_hashes']);
    final textHashes = parseHashList(json['pruned_text_hashes']);
    return CasPruneResult(
      dryRun: _parseBool(json['dry_run']),
      deletedCount: _parseInt(json['deleted_count']),
      freedBytes: _parseInt(json['freed_bytes']),
      prunedAudioCount: _parseInt(
        json['pruned_audio_count'],
        defaultValue: audioHashes.length,
      ),
      prunedImageCount: _parseInt(
        json['pruned_image_count'],
        defaultValue: imageHashes.length,
      ),
      prunedTextCount: _parseInt(
        json['pruned_text_count'],
        defaultValue: textHashes.length,
      ),
      prunedAudioHashes: audioHashes,
      prunedImageHashes: imageHashes,
      prunedTextHashes: textHashes,
      orphans: orphans,
      failedFiles: failedFiles,
    );
  }
}
