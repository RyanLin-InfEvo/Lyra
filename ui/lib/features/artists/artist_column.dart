// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Columns available in the Artists list and split-pane tables.
class ArtistColumn {
  final String name;
  final String headerLabel;
  final String label;
  final double? width;
  final int? flex;
  final bool isMandatory;
  final bool defaultVisible;
  final bool alignRight;

  const ArtistColumn._({
    required this.name,
    required this.headerLabel,
    required this.label,
    this.width,
    this.flex,
    this.isMandatory = false,
    this.defaultVisible = true,
    this.alignRight = false,
  });

  static const ArtistColumn avatar = ArtistColumn._(
    name: 'avatar',
    headerLabel: '',
    label: 'Avatar',
    width: 52.0,
  );

  static const ArtistColumn nameCol = ArtistColumn._(
    name: 'name',
    headerLabel: 'Artist',
    label: 'Artist Name',
    flex: 5,
    isMandatory: true,
  );

  static const ArtistColumn role = ArtistColumn._(
    name: 'role',
    headerLabel: 'Role',
    label: 'Role',
    width: 120.0,
    alignRight: true,
  );

  static const ArtistColumn musicbrainzId = ArtistColumn._(
    name: 'musicbrainzId',
    headerLabel: 'MusicBrainz ID',
    label: 'MusicBrainz ID',
    flex: 4,
    defaultVisible: false,
  );

  static const ArtistColumn spotifyId = ArtistColumn._(
    name: 'spotifyId',
    headerLabel: 'Spotify ID',
    label: 'Spotify ID',
    flex: 3,
    defaultVisible: false,
  );

  static const ArtistColumn ytmId = ArtistColumn._(
    name: 'ytmId',
    headerLabel: 'YouTube Music ID',
    label: 'YouTube Music ID',
    flex: 3,
    defaultVisible: false,
  );

  static const ArtistColumn createdAt = ArtistColumn._(
    name: 'createdAt',
    headerLabel: 'Added',
    label: 'Date Added',
    width: 108.0,
    defaultVisible: false,
    alignRight: true,
  );

  static const List<ArtistColumn> values = [
    avatar,
    nameCol,
    role,
    musicbrainzId,
    spotifyId,
    ytmId,
    createdAt,
  ];

  static final Set<ArtistColumn> defaultVisibleColumns = {
    avatar,
    nameCol,
    role,
  };

  /// Compact default visible columns for the narrower leading pane in Split View.
  static final Set<ArtistColumn> defaultSplitVisibleColumns = {avatar, nameCol};

  static List<ArtistColumn> normalizeOrder(List<String>? saved) {
    if (saved == null || saved.isEmpty) {
      return List<ArtistColumn>.from(values);
    }
    final byName = {for (final c in values) c.name: c};
    final result = <ArtistColumn>[];
    for (final name in saved) {
      final col = byName[name];
      if (col != null && !result.contains(col)) {
        result.add(col);
      }
    }
    for (final col in values) {
      if (!result.contains(col)) {
        result.add(col);
      }
    }
    return result;
  }

  static Set<ArtistColumn> normalizeVisible(
    Set<String>? saved, {
    required Set<ArtistColumn> defaults,
  }) {
    if (saved == null || saved.isEmpty) {
      return Set<ArtistColumn>.from(defaults);
    }
    final byName = {for (final c in values) c.name: c};
    final result = <ArtistColumn>{
      for (final name in saved)
        if (byName[name] != null) byName[name]!,
    };
    if (result.isEmpty) {
      result.addAll(defaults);
    }
    for (final col in values) {
      if (col.isMandatory) {
        result.add(col);
      }
    }
    return result;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ArtistColumn &&
          runtimeType == other.runtimeType &&
          name == other.name;

  @override
  int get hashCode => name.hashCode;

  @override
  String toString() => 'ArtistColumn.$name';
}
