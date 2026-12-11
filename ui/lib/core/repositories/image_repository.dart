// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../../features/models/cover_tile_set.dart';
import '../../features/models/image_asset.dart';
import '../bridge/lyra_bridge.dart';
import 'base_repository.dart';

/// Domain repository for CAS image ingestion, entity image linking, and cover tile queries.
class ImageRepository extends BaseRepository {
  ImageRepository([super.bridge]);

  /// Ingests an image file at [sourcePath] into CAS storage and registers its metadata.
  Future<ImageAsset> ingestImage(
    String sourcePath, {
    String sourceType = 'local_import',
    String? note,
  }) async {
    final response = await bridge.executeCommand('IngestImage', {
      'source_path': sourcePath,
      'source_type': sourceType,
      if (note != null && note.isNotEmpty) 'note': note,
    });
    final data = unpackMap(response);
    return ImageAsset.fromJson(data);
  }

  /// Links [imageHash] to [entityId] with the specified semantic [role].
  Future<ImageAsset> setEntityImage({
    required String entityId,
    required String imageHash,
    required String role,
    bool? replaceRole,
  }) async {
    final response = await bridge.executeCommand('SetEntityImage', {
      'entity_id': entityId,
      'image_hash': imageHash,
      'role': role,
      'replace_role': ?replaceRole,
    });
    final data = unpackMap(response);
    return ImageAsset.fromJson(data);
  }

  /// Unlinks image association(s) from [entityId] filtered by [imageHash] and/or [role].
  ///
  /// Returns the number of removed links (`removed_count`).
  Future<int> unlinkEntityImage({
    required String entityId,
    String? imageHash,
    String? role,
  }) async {
    final response = await bridge.executeCommand('UnlinkEntityImage', {
      'entity_id': entityId,
      if (imageHash != null && imageHash.isNotEmpty) 'image_hash': imageHash,
      if (role != null && role.isNotEmpty) 'role': role,
    });
    final data = unpackMap(response);
    final rawCount = data['removed_count'];
    if (rawCount is int) return rawCount;
    if (rawCount is num) return rawCount.toInt();
    if (rawCount is String) return int.tryParse(rawCount) ?? 0;
    return 0;
  }

  /// Lists CAS images with pagination, optionally scoped to candidate images for [entityId]
  /// or filtered by [search].
  Future<ImagePage> listImages({
    int offset = 0,
    int limit = 50,
    String? entityId,
    String? search,
  }) async {
    final trimmedSearch = search?.trim();
    final response = await bridge.executeCommand('ListImages', {
      'offset': offset,
      'limit': limit,
      if (entityId != null && entityId.isNotEmpty) 'entity_id': entityId,
      if (trimmedSearch != null && trimmedSearch.isNotEmpty)
        'search': trimmedSearch,
    });
    final data = unpackMap(response);
    return ImagePage.fromJson(data);
  }

  /// Fetches all images linked directly to [entityId], optionally filtered by [role].
  Future<List<ImageAsset>> getEntityImages(
    String entityId, {
    String? role,
  }) async {
    final response = await bridge.executeCommand('GetEntityImages', {
      'entity_id': entityId,
      if (role != null && role.isNotEmpty) 'role': role,
    });
    final items = unpackList(response);
    return items
        .whereType<Map>()
        .map((item) => ImageAsset.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  /// Resolves the cover art image asset for [tagId], or null when none exists.
  Future<ImageAsset?> getTagCover(String tagId) async {
    try {
      final response = await bridge.executeCommand('GetTagCover', {
        'tag_id': tagId,
      });
      final data = unpackMap(response);
      if (data.isEmpty) return null;
      return ImageAsset.fromJson(data);
    } on LyraBridgeException catch (e) {
      if (e.code == 404) return null;
      rethrow;
    }
  }

  /// Resolves the cover art image asset for [workId], or null when none exists.
  Future<ImageAsset?> getWorkCover(String workId) async {
    try {
      final response = await bridge.executeCommand('GetWorkCover', {
        'work_id': workId,
      });
      final data = unpackMap(response);
      if (data.isEmpty) return null;
      return ImageAsset.fromJson(data);
    } on LyraBridgeException catch (e) {
      if (e.code == 404) return null;
      rethrow;
    }
  }

  /// Fetches the resolved cover tile set (`custom`, `mosaic`, or `empty`) for a collection entity.
  ///
  /// Core determines the authoritative `entity_type` from the database; do not pass `entity_type`.
  Future<CoverTileSet> getCollectionCoverTiles(
    String entityId, {
    int maxTiles = 9,
  }) async {
    final response = await bridge.executeCommand('GetCollectionCoverTiles', {
      'entity_id': entityId,
      'max_tiles': maxTiles,
    });
    final data = unpackMap(response);
    return CoverTileSet.fromJson(data);
  }
}
