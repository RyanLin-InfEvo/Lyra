// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

import 'image_asset.dart';

/// Rendering mode returned by Core's `GetCollectionCoverTiles` RPC.
enum CoverTileMode {
  /// The collection has an explicitly attached custom cover.
  custom,

  /// The collection has no custom cover; render a mosaic from member covers.
  mosaic,

  /// Neither a custom cover nor any member covers exist.
  empty;

  /// Parses a wire string (`"custom"`, `"mosaic"`, `"empty"`) into a [CoverTileMode].
  static CoverTileMode fromString(String? value) {
    switch (value?.trim().toLowerCase()) {
      case 'custom':
        return CoverTileMode.custom;
      case 'mosaic':
        return CoverTileMode.mosaic;
      case 'empty':
      default:
        return CoverTileMode.empty;
    }
  }
}

/// Resolved cover tile set for a collection entity (`playlist`, `tag`, `album`, `artist`).
///
/// Mirrors Core's `GetCollectionCoverTiles` response:
/// `{ entity_id, entity_type, mode, primary, tiles }`.
@immutable
class CoverTileSet {
  final String entityId;
  final String entityType;
  final CoverTileMode mode;
  final ImageAsset? primary;
  final List<ImageAsset> tiles;

  const CoverTileSet({
    required this.entityId,
    required this.entityType,
    required this.mode,
    this.primary,
    this.tiles = const [],
  });

  /// Constructs an empty tile set for [entityId].
  const CoverTileSet.empty({required this.entityId, this.entityType = ''})
    : mode = CoverTileMode.empty,
      primary = null,
      tiles = const [];

  bool get isEmpty => mode == CoverTileMode.empty;
  bool get isCustom => mode == CoverTileMode.custom;
  bool get isMosaic => mode == CoverTileMode.mosaic;

  factory CoverTileSet.fromJson(Map<String, dynamic> json) {
    final rawPrimary = json['primary'];
    final ImageAsset? primary = rawPrimary is Map
        ? ImageAsset.fromJson(Map<String, dynamic>.from(rawPrimary))
        : null;

    final rawTiles = json['tiles'];
    final List<ImageAsset> tiles = rawTiles is List
        ? rawTiles
              .whereType<Map>()
              .map(
                (item) => ImageAsset.fromJson(Map<String, dynamic>.from(item)),
              )
              .toList(growable: false)
        : const [];

    return CoverTileSet(
      entityId: (json['entity_id'] ?? json['entityId'])?.toString() ?? '',
      entityType: (json['entity_type'] ?? json['entityType'])?.toString() ?? '',
      mode: CoverTileMode.fromString(json['mode']?.toString()),
      primary: primary,
      tiles: tiles,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'entity_id': entityId,
      'entity_type': entityType,
      'mode': mode.name,
      'primary': primary?.toJson(),
      'tiles': tiles.map((tile) => tile.toJson()).toList(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CoverTileSet &&
        other.entityId == entityId &&
        other.entityType == entityType &&
        other.mode == mode &&
        other.primary == primary &&
        listEquals(other.tiles, tiles);
  }

  @override
  int get hashCode =>
      Object.hash(entityId, entityType, mode, primary, Object.hashAll(tiles));

  @override
  String toString() {
    return 'CoverTileSet('
        'entityId: $entityId, '
        'entityType: $entityType, '
        'mode: ${mode.name}, '
        'primary: $primary, '
        'tiles: ${tiles.length}'
        ')';
  }
}

/// Paginated response wrapper returned by Core's `ListImages` RPC.
@immutable
class ImagePage {
  final List<ImageAsset> items;
  final int total;
  final int offset;
  final int limit;

  const ImagePage({
    this.items = const [],
    this.total = 0,
    this.offset = 0,
    this.limit = 50,
  });

  bool get hasMore => offset + items.length < total;

  factory ImagePage.fromJson(Map<String, dynamic> json) {
    int parseInt(dynamic val, {int defaultValue = 0}) {
      if (val is int) return val;
      if (val is num) return val.toInt();
      if (val is String) return int.tryParse(val) ?? defaultValue;
      return defaultValue;
    }

    final rawItems = json['items'];
    final List<ImageAsset> items = rawItems is List
        ? rawItems
              .whereType<Map>()
              .map(
                (item) => ImageAsset.fromJson(Map<String, dynamic>.from(item)),
              )
              .toList(growable: false)
        : const [];

    return ImagePage(
      items: items,
      total: parseInt(json['total'], defaultValue: items.length),
      offset: parseInt(json['offset'], defaultValue: 0),
      limit: parseInt(json['limit'], defaultValue: 50),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'items': items.map((item) => item.toJson()).toList(),
      'total': total,
      'offset': offset,
      'limit': limit,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ImagePage &&
        listEquals(other.items, items) &&
        other.total == total &&
        other.offset == offset &&
        other.limit == limit;
  }

  @override
  int get hashCode => Object.hash(Object.hashAll(items), total, offset, limit);

  @override
  String toString() {
    return 'ImagePage('
        'items: ${items.length}, '
        'total: $total, '
        'offset: $offset, '
        'limit: $limit'
        ')';
  }
}
