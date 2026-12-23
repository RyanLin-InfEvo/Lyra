// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

/// Maximum exact integer representable in IEEE-754 double (2^53 - 1).
const double _kMaxSafeDoubleInt = 9007199254740991.0;

final RegExp _kNaiveSqliteTimestamp = RegExp(
  r'^\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2}(?:\.\d+)?$',
);

int? _parseInt(dynamic value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) {
    final d = value.toDouble();
    if (!d.isFinite ||
        d != d.truncateToDouble() ||
        d.abs() > _kMaxSafeDoubleInt) {
      return null;
    }
    return d.toInt();
  }
  if (value is String) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    final parsedInt = int.tryParse(trimmed);
    if (parsedInt != null) return parsedInt;
    final parsedDouble = double.tryParse(trimmed);
    if (parsedDouble != null &&
        parsedDouble.isFinite &&
        parsedDouble == parsedDouble.truncateToDouble() &&
        parsedDouble.abs() <= _kMaxSafeDoubleInt) {
      return parsedDouble.toInt();
    }
  }
  return null;
}

List<String> _parseStringList(dynamic raw) {
  if (raw is! List) return const <String>[];
  final out = <String>[];
  for (final item in raw) {
    if (item is! String) continue;
    final text = item.trim();
    if (text.isNotEmpty) {
      out.add(text);
    }
  }
  return List<String>.unmodifiable(out);
}

DateTime? _parseUtcDateTime(dynamic val) {
  if (val is DateTime) return val.toUtc();
  if (val is! String) return null;
  final trimmed = val.trim();
  if (trimmed.isEmpty) return null;
  if (_kNaiveSqliteTimestamp.hasMatch(trimmed)) {
    return DateTime.tryParse('${trimmed.replaceFirst(' ', 'T')}Z');
  }
  return DateTime.tryParse(trimmed);
}

String _firstNonBlankString(dynamic primary, [dynamic fallback]) {
  if (primary != null) {
    final s = primary.toString();
    if (s.trim().isNotEmpty) return s;
  }
  if (fallback != null) {
    final s = fallback.toString();
    if (s.trim().isNotEmpty) return s;
  }
  return '';
}

String _nonBlankOrDefault(dynamic value, String fallback) {
  if (value == null) return fallback;
  final s = value.toString();
  return s.trim().isNotEmpty ? s : fallback;
}

/// Canonical artist role constants, priority weights, and display labels.
///
/// Matches Core's role priority hierarchy:
/// `main > featured > remixer > producer > conductor > performer > engineer`.
abstract final class ArtistRoleConstants {
  static const List<String> orderedRoles = [
    'main',
    'featured',
    'remixer',
    'producer',
    'conductor',
    'performer',
    'engineer',
  ];

  static const List<String> allowedAliasSources = [
    'manual',
    'merge',
    'llm_confirmed',
    'import',
  ];

  /// Returns `true` when [role] matches a canonical lowercase Core role.
  static bool isValidRole(String role) => orderedRoles.contains(role);

  /// Lower weight means higher priority (0 = main, 6 = engineer, 7 = unknown).
  /// Mirrors C++ `ArtistRoleMapper::priority`.
  static int weightOf(String role) {
    final idx = orderedRoles.indexOf(role);
    return idx >= 0 ? idx : orderedRoles.length;
  }

  /// Title Case display label for UI dropdowns and chips (Apple HIG).
  static String labelOf(String role) {
    final trimmed = role.trim();
    if (trimmed.isEmpty) return 'Main';
    return switch (trimmed) {
      'main' => 'Main',
      'featured' => 'Featured',
      'remixer' => 'Remixer',
      'producer' => 'Producer',
      'conductor' => 'Conductor',
      'performer' => 'Performer',
      'engineer' => 'Engineer',
      _ => () {
        final runes = trimmed.runes;
        final first = String.fromCharCode(runes.first).toUpperCase();
        final rest = String.fromCharCodes(runes.skip(1));
        return '$first$rest';
      }(),
    };
  }
}

/// Ordered artist credit associated with a Track (`track.get_artists` / `track.set_artists`).
@immutable
class TrackArtistCredit {
  final String artistId;
  final String name;
  final String role;
  final int? position;

  const TrackArtistCredit({
    required this.artistId,
    required this.name,
    this.role = 'main',
    this.position,
  });

  factory TrackArtistCredit.fromJson(Map<String, dynamic> json) {
    return TrackArtistCredit(
      artistId: _firstNonBlankString(json['artist_id'], json['id']),
      name: json['name']?.toString() ?? '',
      role: _nonBlankOrDefault(json['role'], 'main'),
      position: _parseInt(json['position']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'artist_id': artistId,
      'name': name,
      'role': role,
      if (position != null) 'position': position,
    };
  }

  /// Converts this credit to a [TrackArtistInput] suitable for `track.set_artists`.
  TrackArtistInput toInput({
    int? positionOverride,
    bool clearPosition = false,
  }) {
    final effectivePos = clearPosition ? null : (positionOverride ?? position);
    final trimmedId = artistId.trim();
    final trimmedName = name.trim();
    return TrackArtistInput(
      artistId: trimmedId.isNotEmpty ? trimmedId : null,
      name: trimmedId.isEmpty && trimmedName.isNotEmpty ? trimmedName : null,
      role: role,
      position: effectivePos,
    );
  }

  TrackArtistCredit copyWith({
    String? artistId,
    String? name,
    String? role,
    int? position,
    bool clearPosition = false,
  }) {
    return TrackArtistCredit(
      artistId: artistId ?? this.artistId,
      name: name ?? this.name,
      role: role ?? this.role,
      position: clearPosition ? null : (position ?? this.position),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TrackArtistCredit &&
        other.artistId == artistId &&
        other.name == name &&
        other.role == role &&
        other.position == position;
  }

  @override
  int get hashCode => Object.hash(artistId, name, role, position);

  @override
  String toString() =>
      'TrackArtistCredit(artistId: $artistId, name: $name, role: $role, position: $position)';
}

/// Input entry for `track.set_artists`, `ImportTrack.artists_override`, and `artist.split` targets.
@immutable
class TrackArtistInput {
  final String? artistId;
  final String? name;
  final String? role;
  final int? position;

  const TrackArtistInput({this.artistId, this.name, this.role, this.position});

  Map<String, dynamic> toJson() {
    return {
      if (artistId != null) 'artist_id': artistId!.trim(),
      if (name != null) 'name': name!.trim(),
      if (role != null) 'role': role!.trim(),
      if (position != null) 'position': position,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TrackArtistInput &&
        other.artistId == artistId &&
        other.name == name &&
        other.role == role &&
        other.position == position;
  }

  @override
  int get hashCode => Object.hash(artistId, name, role, position);

  @override
  String toString() =>
      'TrackArtistInput(artistId: $artistId, name: $name, role: $role, position: $position)';
}

/// Persisted alias entry in the `Artist_Alias` table (`artist.list_aliases` / `artist.add_alias`).
@immutable
class ArtistAlias {
  final String id;
  final String artistId;
  final String artistName;
  final String aliasName;
  final String aliasNormalized;
  final String source;
  final DateTime? createdAt;

  const ArtistAlias({
    required this.id,
    required this.artistId,
    this.artistName = '',
    required this.aliasName,
    this.aliasNormalized = '',
    this.source = 'manual',
    this.createdAt,
  });

  factory ArtistAlias.fromJson(Map<String, dynamic> json) {
    return ArtistAlias(
      id: json['id']?.toString() ?? '',
      artistId: json['artist_id']?.toString() ?? '',
      artistName: json['artist_name']?.toString() ?? '',
      aliasName: json['alias_name']?.toString() ?? '',
      aliasNormalized: json['alias_normalized']?.toString() ?? '',
      source: _nonBlankOrDefault(json['source'], 'manual'),
      createdAt: _parseUtcDateTime(json['created_at']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'artist_id': artistId,
      'artist_name': artistName,
      'alias_name': aliasName,
      'alias_normalized': aliasNormalized,
      'source': source,
      if (createdAt != null) 'created_at': createdAt!.toIso8601String(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ArtistAlias &&
        other.id == id &&
        other.artistId == artistId &&
        other.artistName == artistName &&
        other.aliasName == aliasName &&
        other.aliasNormalized == aliasNormalized &&
        other.source == source &&
        other.createdAt == createdAt;
  }

  @override
  int get hashCode => Object.hash(
    id,
    artistId,
    artistName,
    aliasName,
    aliasNormalized,
    source,
    createdAt,
  );

  @override
  String toString() =>
      'ArtistAlias(id: $id, artistId: $artistId, aliasName: $aliasName, source: $source)';
}

/// Alias record instruction passed in `ImportTrack.aliases_to_record` or `artist.split` `aliases_to_record`.
@immutable
class AliasRecordInput {
  final String aliasName;
  final String? artistId;
  final String? canonicalArtistName;
  final String? source;

  const AliasRecordInput({
    required this.aliasName,
    this.artistId,
    this.canonicalArtistName,
    this.source,
  });

  Map<String, dynamic> toJson() {
    return {
      'alias_name': aliasName.trim(),
      if (artistId != null) 'artist_id': artistId!.trim(),
      if (canonicalArtistName != null)
        'canonical_artist_name': canonicalArtistName!.trim(),
      if (source != null) 'source': source!.trim(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AliasRecordInput &&
        other.aliasName == aliasName &&
        other.artistId == artistId &&
        other.canonicalArtistName == canonicalArtistName &&
        other.source == source;
  }

  @override
  int get hashCode =>
      Object.hash(aliasName, artistId, canonicalArtistName, source);

  @override
  String toString() =>
      'AliasRecordInput(aliasName: $aliasName, artistId: $artistId, canonicalArtistName: $canonicalArtistName, source: $source)';
}

/// Single candidate match returned inside `artist.resolve_name`'s `matches` array.
@immutable
class ArtistNameMatch {
  final String artistId;
  final String name;
  final String matchedVia;
  final String? aliasName;

  const ArtistNameMatch({
    required this.artistId,
    required this.name,
    required this.matchedVia,
    this.aliasName,
  });

  bool get isCanonical => matchedVia == 'canonical';
  bool get isAlias => matchedVia == 'alias';

  factory ArtistNameMatch.fromJson(Map<String, dynamic> json) {
    return ArtistNameMatch(
      artistId: json['artist_id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      matchedVia: _nonBlankOrDefault(json['matched_via'], 'canonical'),
      aliasName: json['alias_name']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'artist_id': artistId,
      'name': name,
      'matched_via': matchedVia,
      if (aliasName != null) 'alias_name': aliasName,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ArtistNameMatch &&
        other.artistId == artistId &&
        other.name == name &&
        other.matchedVia == matchedVia &&
        other.aliasName == aliasName;
  }

  @override
  int get hashCode => Object.hash(artistId, name, matchedVia, aliasName);

  @override
  String toString() =>
      'ArtistNameMatch(artistId: $artistId, name: $name, matchedVia: $matchedVia, aliasName: $aliasName)';
}

/// Result of `artist.resolve_name` returning normalized lookup key and all candidate matches.
///
/// Callers invoking the `const` constructor directly should pass an unmodifiable [matches] list.
@immutable
class ArtistNameResolution {
  final String normalized;
  final List<ArtistNameMatch> matches;

  const ArtistNameResolution({
    required this.normalized,
    this.matches = const [],
  });

  bool get isUnmatched => matches.isEmpty;
  bool get isUnique => matches.length == 1;
  bool get isAmbiguous => matches.length >= 2;
  ArtistNameMatch? get uniqueMatch => isUnique ? matches.first : null;

  factory ArtistNameResolution.fromJson(Map<String, dynamic> json) {
    final rawMatches = json['matches'];
    final parsed = rawMatches is List
        ? List<ArtistNameMatch>.unmodifiable(
            rawMatches.whereType<Map>().map(
              (m) => ArtistNameMatch.fromJson(Map<String, dynamic>.from(m)),
            ),
          )
        : const <ArtistNameMatch>[];
    return ArtistNameResolution(
      normalized: json['normalized']?.toString() ?? '',
      matches: parsed,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'normalized': normalized,
      'matches': matches.map((m) => m.toJson()).toList(growable: false),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ArtistNameResolution &&
        other.normalized == normalized &&
        listEquals(other.matches, matches);
  }

  @override
  int get hashCode => Object.hash(normalized, Object.hashAll(matches));

  @override
  String toString() =>
      'ArtistNameResolution(normalized: $normalized, matches: ${matches.length})';
}

/// Role conflict detected when merging source artist(s) into a target artist on a shared track.
@immutable
class MergeRoleConflict {
  final String trackId;
  final String targetRole;
  final String sourceArtistId;
  final String sourceRole;
  final String resolvedRole;
  final int? targetPosition;
  final int? sourcePosition;
  final int? resolvedPosition;

  const MergeRoleConflict({
    required this.trackId,
    required this.targetRole,
    required this.sourceArtistId,
    required this.sourceRole,
    required this.resolvedRole,
    this.targetPosition,
    this.sourcePosition,
    this.resolvedPosition,
  });

  factory MergeRoleConflict.fromJson(Map<String, dynamic> json) {
    return MergeRoleConflict(
      trackId: json['track_id']?.toString() ?? '',
      targetRole: json['target_role']?.toString() ?? '',
      sourceArtistId: json['source_artist_id']?.toString() ?? '',
      sourceRole: json['source_role']?.toString() ?? '',
      resolvedRole: json['resolved_role']?.toString() ?? '',
      targetPosition: _parseInt(json['target_position']),
      sourcePosition: _parseInt(json['source_position']),
      resolvedPosition: _parseInt(json['resolved_position']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'track_id': trackId,
      'target_role': targetRole,
      'source_artist_id': sourceArtistId,
      'source_role': sourceRole,
      'resolved_role': resolvedRole,
      if (targetPosition != null) 'target_position': targetPosition,
      if (sourcePosition != null) 'source_position': sourcePosition,
      if (resolvedPosition != null) 'resolved_position': resolvedPosition,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MergeRoleConflict &&
        other.trackId == trackId &&
        other.targetRole == targetRole &&
        other.sourceArtistId == sourceArtistId &&
        other.sourceRole == sourceRole &&
        other.resolvedRole == resolvedRole &&
        other.targetPosition == targetPosition &&
        other.sourcePosition == sourcePosition &&
        other.resolvedPosition == resolvedPosition;
  }

  @override
  int get hashCode => Object.hash(
    trackId,
    targetRole,
    sourceArtistId,
    sourceRole,
    resolvedRole,
    targetPosition,
    sourcePosition,
    resolvedPosition,
  );

  @override
  String toString() =>
      'MergeRoleConflict(trackId: $trackId, targetRole: $targetRole, sourceArtistId: $sourceArtistId, sourceRole: $sourceRole, resolvedRole: $resolvedRole, targetPosition: $targetPosition, sourcePosition: $sourcePosition, resolvedPosition: $resolvedPosition)';
}

/// Read-only impact summary returned by `artist.preview_merge`.
///
/// Callers invoking the `const` constructor directly should pass unmodifiable lists.
@immutable
class MergeArtistPreview {
  final int migratedTrackCount;
  final List<MergeRoleConflict> roleConflicts;
  final int mergedImageCount;
  final int mergedTagCount;
  final int mergedTextCount;
  final List<String> aliasesToAdd;

  const MergeArtistPreview({
    this.migratedTrackCount = 0,
    this.roleConflicts = const [],
    this.mergedImageCount = 0,
    this.mergedTagCount = 0,
    this.mergedTextCount = 0,
    this.aliasesToAdd = const [],
  });

  factory MergeArtistPreview.fromJson(Map<String, dynamic> json) {
    final rawConflicts = json['role_conflicts'];
    final conflicts = rawConflicts is List
        ? List<MergeRoleConflict>.unmodifiable(
            rawConflicts.whereType<Map>().map(
              (c) => MergeRoleConflict.fromJson(Map<String, dynamic>.from(c)),
            ),
          )
        : const <MergeRoleConflict>[];
    return MergeArtistPreview(
      migratedTrackCount: _parseInt(json['migrated_track_count']) ?? 0,
      roleConflicts: conflicts,
      mergedImageCount: _parseInt(json['merged_image_count']) ?? 0,
      mergedTagCount: _parseInt(json['merged_tag_count']) ?? 0,
      mergedTextCount: _parseInt(json['merged_text_count']) ?? 0,
      aliasesToAdd: _parseStringList(json['aliases_to_add']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'migrated_track_count': migratedTrackCount,
      'role_conflicts': roleConflicts
          .map((c) => c.toJson())
          .toList(growable: false),
      'merged_image_count': mergedImageCount,
      'merged_tag_count': mergedTagCount,
      'merged_text_count': mergedTextCount,
      'aliases_to_add': List<String>.from(aliasesToAdd),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MergeArtistPreview &&
        other.migratedTrackCount == migratedTrackCount &&
        listEquals(other.roleConflicts, roleConflicts) &&
        other.mergedImageCount == mergedImageCount &&
        other.mergedTagCount == mergedTagCount &&
        other.mergedTextCount == mergedTextCount &&
        listEquals(other.aliasesToAdd, aliasesToAdd);
  }

  @override
  int get hashCode => Object.hash(
    migratedTrackCount,
    Object.hashAll(roleConflicts),
    mergedImageCount,
    mergedTagCount,
    mergedTextCount,
    Object.hashAll(aliasesToAdd),
  );
}

/// Execution summary returned by `artist.merge`.
///
/// Callers invoking the `const` constructor directly should pass unmodifiable lists.
@immutable
class MergeArtistResult {
  final String targetArtistId;
  final List<String> mergedSourceArtistIds;
  final int migratedTrackCount;
  final int mergedImageCount;
  final int mergedTagCount;
  final int mergedTextCount;
  final List<String> aliasesAdded;

  const MergeArtistResult({
    required this.targetArtistId,
    this.mergedSourceArtistIds = const [],
    this.migratedTrackCount = 0,
    this.mergedImageCount = 0,
    this.mergedTagCount = 0,
    this.mergedTextCount = 0,
    this.aliasesAdded = const [],
  });

  factory MergeArtistResult.fromJson(Map<String, dynamic> json) {
    return MergeArtistResult(
      targetArtistId: json['target_artist_id']?.toString() ?? '',
      mergedSourceArtistIds: _parseStringList(json['merged_source_artist_ids']),
      migratedTrackCount: _parseInt(json['migrated_track_count']) ?? 0,
      mergedImageCount: _parseInt(json['merged_image_count']) ?? 0,
      mergedTagCount: _parseInt(json['merged_tag_count']) ?? 0,
      mergedTextCount: _parseInt(json['merged_text_count']) ?? 0,
      aliasesAdded: _parseStringList(json['aliases_added']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'target_artist_id': targetArtistId,
      'merged_source_artist_ids': List<String>.from(mergedSourceArtistIds),
      'migrated_track_count': migratedTrackCount,
      'merged_image_count': mergedImageCount,
      'merged_tag_count': mergedTagCount,
      'merged_text_count': mergedTextCount,
      'aliases_added': List<String>.from(aliasesAdded),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MergeArtistResult &&
        other.targetArtistId == targetArtistId &&
        listEquals(other.mergedSourceArtistIds, mergedSourceArtistIds) &&
        other.migratedTrackCount == migratedTrackCount &&
        other.mergedImageCount == mergedImageCount &&
        other.mergedTagCount == mergedTagCount &&
        other.mergedTextCount == mergedTextCount &&
        listEquals(other.aliasesAdded, aliasesAdded);
  }

  @override
  int get hashCode => Object.hash(
    targetArtistId,
    Object.hashAll(mergedSourceArtistIds),
    migratedTrackCount,
    mergedImageCount,
    mergedTagCount,
    mergedTextCount,
    Object.hashAll(aliasesAdded),
  );
}

/// Execution summary returned by `artist.split`.
///
/// Callers invoking the `const` constructor directly should pass unmodifiable lists.
@immutable
class SplitArtistResult {
  final String sourceArtistId;
  final bool sourceDeleted;
  final int affectedTrackCount;
  final List<String> targetArtistIds;
  final List<String> aliasesAdded;

  const SplitArtistResult({
    required this.sourceArtistId,
    this.sourceDeleted = false,
    this.affectedTrackCount = 0,
    this.targetArtistIds = const [],
    this.aliasesAdded = const [],
  });

  factory SplitArtistResult.fromJson(Map<String, dynamic> json) {
    return SplitArtistResult(
      sourceArtistId: json['source_artist_id']?.toString() ?? '',
      sourceDeleted: json['source_deleted'] == true,
      affectedTrackCount: _parseInt(json['affected_track_count']) ?? 0,
      targetArtistIds: _parseStringList(json['target_artist_ids']),
      aliasesAdded: _parseStringList(json['aliases_added']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'source_artist_id': sourceArtistId,
      'source_deleted': sourceDeleted,
      'affected_track_count': affectedTrackCount,
      'target_artist_ids': List<String>.from(targetArtistIds),
      'aliases_added': List<String>.from(aliasesAdded),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is SplitArtistResult &&
        other.sourceArtistId == sourceArtistId &&
        other.sourceDeleted == sourceDeleted &&
        other.affectedTrackCount == affectedTrackCount &&
        listEquals(other.targetArtistIds, targetArtistIds) &&
        listEquals(other.aliasesAdded, aliasesAdded);
  }

  @override
  int get hashCode => Object.hash(
    sourceArtistId,
    sourceDeleted,
    affectedTrackCount,
    Object.hashAll(targetArtistIds),
    Object.hashAll(aliasesAdded),
  );
}
