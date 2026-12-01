// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'asset.dart';

export 'asset.dart';

/// Backward-compatible wrapper/subclass for [Asset] representing a low-level CAS blob.
class CasObject extends Asset {
  /// Number of catalog references (tracks, albums, playlists) referencing this CAS blob.
  final int references;

  const CasObject({
    required String hash,
    required int sizeBytes,
    required super.mimeType,
    required super.createdAt,
    super.verified = true,
    super.assetType = 'audio',
    this.references = 1,
  }) : super(fileHash: hash, fileSize: sizeBytes, referenceCount: references);

  /// Factory constructor to create a [CasObject] from an [Asset].
  factory CasObject.fromAsset(Asset asset, {int? references}) {
    return CasObject(
      hash: asset.fileHash,
      sizeBytes: asset.fileSize,
      mimeType: asset.mimeType,
      createdAt: asset.createdAt,
      verified: asset.verified,
      assetType: asset.assetType,
      references: references ?? asset.referenceCount,
    );
  }

  /// Creates a [CasObject] instance from a JSON map with safe fallbacks.
  factory CasObject.fromJson(Map<String, dynamic> json) {
    final asset = Asset.fromJson(json);
    final hasExplicitRefs =
        json['references'] != null ||
        json['reference_count'] != null ||
        json['referenceCount'] != null ||
        json['referencesCount'] != null;
    final refs = hasExplicitRefs ? asset.referenceCount : 1;
    return CasObject(
      hash: asset.fileHash,
      sizeBytes: asset.fileSize,
      mimeType: asset.mimeType,
      createdAt: asset.createdAt,
      verified: asset.verified,
      assetType: asset.assetType,
      references: refs,
    );
  }
}
