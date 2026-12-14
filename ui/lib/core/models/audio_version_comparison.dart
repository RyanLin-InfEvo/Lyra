// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Ranked candidate entry returned by Core `audio.compare_versions`.
class AudioVersionCandidate {
  final String pcmHash;
  final String format;
  final int qualityScore;
  final bool isLossless;
  final int fileSize;
  final bool isMaster;

  const AudioVersionCandidate({
    required this.pcmHash,
    required this.format,
    required this.qualityScore,
    required this.isLossless,
    required this.fileSize,
    required this.isMaster,
  });

  factory AudioVersionCandidate.fromJson(Map<String, dynamic> json) {
    return AudioVersionCandidate(
      pcmHash: (json['pcm_hash'] as String?) ?? '',
      format: (json['format'] as String?) ?? '',
      qualityScore: (json['quality_score'] as num?)?.toInt() ?? 0,
      isLossless: json['is_lossless'] == true,
      fileSize: (json['file_size'] as num?)?.toInt() ?? 0,
      isMaster: json['is_master'] == true,
    );
  }
}

/// Comparison result returned by Core `audio.compare_versions`.
class AudioVersionComparison {
  final String recommendedMaster;
  final List<AudioVersionCandidate> versions;

  const AudioVersionComparison({
    required this.recommendedMaster,
    required this.versions,
  });

  factory AudioVersionComparison.fromJson(Map<String, dynamic> json) {
    final rawVersions = json['versions'];
    final versions = rawVersions is List
        ? rawVersions
              .whereType<Map>()
              .map(
                (item) => AudioVersionCandidate.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .toList()
        : const <AudioVersionCandidate>[];
    return AudioVersionComparison(
      recommendedMaster: (json['recommended_master'] as String?) ?? '',
      versions: versions,
    );
  }
}

/// Result returned by Core `IngestAsset`.
class IngestAssetResult {
  final String fileHash;
  final String assetType;
  final String mimeType;
  final int fileSize;
  final String pcmHash;
  final bool alreadyExisted;
  final Map<String, dynamic> raw;

  const IngestAssetResult({
    required this.fileHash,
    required this.assetType,
    required this.mimeType,
    required this.fileSize,
    required this.pcmHash,
    this.alreadyExisted = false,
    required this.raw,
  });

  factory IngestAssetResult.fromJson(Map<String, dynamic> json) {
    final assetMap = json['asset'] is Map
        ? Map<String, dynamic>.from(json['asset'] as Map)
        : const <String, dynamic>{};
    final audioMap = json['audio'] is Map
        ? Map<String, dynamic>.from(json['audio'] as Map)
        : const <String, dynamic>{};
    return IngestAssetResult(
      fileHash: (assetMap['file_hash'] as String?) ?? '',
      assetType: (assetMap['asset_type'] as String?) ?? '',
      mimeType: (assetMap['mime_type'] as String?) ?? '',
      fileSize: (assetMap['file_size'] as num?)?.toInt() ?? 0,
      pcmHash: (audioMap['pcm_hash'] as String?) ?? '',
      alreadyExisted: json['already_existed'] == true,
      raw: json,
    );
  }
}
