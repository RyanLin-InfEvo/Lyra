// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

/// Tag entity for categorizing and labeling entities across the music library.
///
/// Corresponds to the C++ [Tag] entity in `core/src/models/tag.h`.
@immutable
class Tag {
  /// Unique identifier (UUID) of the tag entity.
  final String id;

  /// Human-readable tag label (e.g., "Audiophile Remaster", "Post-Bop", "Live Recording").
  final String name;

  /// Logical grouping category (e.g., 'genre', 'mood', 'era', 'style', 'general').
  final String category;

  /// Optional timestamp when this tag was created.
  final DateTime? createdAt;

  const Tag({
    required this.id,
    required this.name,
    this.category = 'general',
    this.createdAt,
  });

  /// Safe display label with fallback.
  String get displayName =>
      name.trim().isNotEmpty ? name.trim() : 'Untitled Tag';

  /// Safe display category with fallback.
  String get displayCategory =>
      category.trim().isNotEmpty ? category.trim() : 'general';

  /// Whether this tag uses hierarchical slash notation (e.g., "artist/kpop", "audio/low_quality").
  bool get isHierarchical {
    final slashIndex = name.indexOf('/');
    if (slashIndex <= 0 || slashIndex >= name.length - 1) return false;
    final prefix = name.substring(0, slashIndex).trim();
    final suffix = name.substring(slashIndex + 1).trim();
    return prefix.isNotEmpty && suffix.isNotEmpty;
  }

  /// The first-level group structure name for Obsidian-style 2-tier grouping.
  ///
  /// - If [isHierarchical] is true, the trimmed prefix before the first `/` is used.
  /// - Otherwise, if [category] is non-empty and != `'general'`, trimmed [category] is used.
  /// - Otherwise, defaults to `'general'`.
  String get groupName {
    if (isHierarchical) {
      final slashIndex = name.indexOf('/');
      return name.substring(0, slashIndex).trim();
    }
    final trimmedCategory = category.trim();
    if (trimmedCategory.isNotEmpty && trimmedCategory != 'general') {
      return trimmedCategory;
    }
    return 'general';
  }

  /// The second-level capsule label for display.
  ///
  /// - If [isHierarchical] is true, the trimmed suffix after the first `/` is used.
  /// - Otherwise, falls back to [displayName].
  String get subTagName {
    if (isHierarchical) {
      final slashIndex = name.indexOf('/');
      return name.substring(slashIndex + 1).trim();
    }
    return displayName;
  }

  /// Creates a [Tag] instance from a JSON map.
  factory Tag.fromJson(Map<String, dynamic> json) {
    DateTime? parseDate(dynamic val) {
      if (val is DateTime) return val;
      if (val is String) return DateTime.tryParse(val);
      return null;
    }

    return Tag(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      category: json['category']?.toString() ?? 'general',
      createdAt: parseDate(json['created_at'] ?? json['createdAt']),
    );
  }

  /// Converts this [Tag] to a JSON map compatible with the core engine.
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'category': category,
      if (createdAt != null) 'created_at': createdAt!.toIso8601String(),
    };
  }

  /// Creates a copy of this [Tag] with updated fields.
  Tag copyWith({
    String? id,
    String? name,
    String? category,
    DateTime? createdAt,
  }) {
    return Tag(
      id: id ?? this.id,
      name: name ?? this.name,
      category: category ?? this.category,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is Tag &&
        other.id == id &&
        other.name == name &&
        other.category == category &&
        other.createdAt == createdAt;
  }

  @override
  int get hashCode => Object.hash(id, name, category, createdAt);

  @override
  String toString() {
    return 'Tag('
        'id: $id, '
        'name: $name, '
        'category: $category, '
        'createdAt: $createdAt'
        ')';
  }
}

/// Lightweight reference returned by `tag.get_entities` mapping a tag to a tagged entity.
@immutable
class TagEntityRef {
  /// Unique identifier (UUID) of the tagged entity.
  final String entityId;

  /// Domain entity type (`'track'`, `'album'`, `'artist'`, `'playlist'`, `'work'`).
  final String entityType;

  const TagEntityRef({required this.entityId, required this.entityType});

  factory TagEntityRef.fromJson(Map<String, dynamic> json) {
    return TagEntityRef(
      entityId: (json['entity_id'] ?? json['entityId'])?.toString() ?? '',
      entityType: (json['entity_type'] ?? json['entityType'])?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
    'entity_id': entityId,
    'entity_type': entityType,
  };

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TagEntityRef &&
        other.entityId == entityId &&
        other.entityType == entityType;
  }

  @override
  int get hashCode => Object.hash(entityId, entityType);

  @override
  String toString() =>
      'TagEntityRef(entityId: $entityId, entityType: $entityType)';
}
