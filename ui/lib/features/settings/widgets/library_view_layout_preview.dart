// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../design_system/tokens/lyra_tokens.dart';
import '../../albums/albums_view.dart' show AlbumColumn;
import '../../artists/artists_view.dart' show ArtistColumn;
import '../../playlists/playlists_view.dart' show PlaylistColumn;
import '../../works/works_view.dart' show WorkColumn;
import '../services/preferences_service.dart';

/// Column definition projection shared across library view previews.
class _PreviewColumn {
  final String key;
  final String headerLabel;
  final double width;
  final bool alignRight;
  final bool isMedia;

  const _PreviewColumn({
    required this.key,
    required this.headerLabel,
    required this.width,
    this.alignRight = false,
    this.isMedia = false,
  });
}

/// Live preview card inside Settings -> Views & Layout for the top-level
/// library views (Works, Playlists, Albums, and Artists including Split mode).
class LibraryViewLayoutPreviewCard extends StatelessWidget {
  final ViewSettingsTarget target;
  final LibraryViewMode libraryViewMode;
  final ArtistViewMode artistViewMode;
  final bool showHeader;
  final double artistSplitPaneWidth;
  final List<WorkColumn> workColumns;
  final List<PlaylistColumn> playlistColumns;
  final List<AlbumColumn> albumColumns;
  final List<ArtistColumn> artistColumns;
  final LyraThemeTokens tokens;

  const LibraryViewLayoutPreviewCard({
    super.key,
    required this.target,
    required this.libraryViewMode,
    required this.artistViewMode,
    required this.showHeader,
    required this.artistSplitPaneWidth,
    required this.workColumns,
    required this.playlistColumns,
    required this.albumColumns,
    required this.artistColumns,
    required this.tokens,
  });

  bool get _isCard => target == ViewSettingsTarget.artists
      ? artistViewMode == ArtistViewMode.card
      : libraryViewMode == LibraryViewMode.card;

  bool get _isArtistSplit =>
      target == ViewSettingsTarget.artists &&
      artistViewMode == ArtistViewMode.split;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Preview', style: LyraTypography.h3(tokens)),
          const SizedBox(height: LyraSpacing.md),
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: tokens.secondary.withValues(alpha: 0.25),
              borderRadius: LyraRadius.lgRadius,
              border: Border.all(color: tokens.border, width: 1.0),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final maxWidth = constraints.maxWidth;
                if (maxWidth <= 0) {
                  return const SizedBox.shrink();
                }
                const minPreviewWidth = 220.0;
                final boundedWidth = maxWidth.isFinite ? maxWidth : 360.0;
                final availableWidth = math.max(minPreviewWidth, boundedWidth);
                final Widget content;
                if (_isCard) {
                  content = _buildCardPreview(availableWidth);
                } else if (_isArtistSplit) {
                  content = _buildArtistSplitPreview(availableWidth);
                } else {
                  content = _buildTablePreview(availableWidth, compact: false);
                }
                if (boundedWidth < minPreviewWidth) {
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(width: availableWidth, child: content),
                  );
                }
                return content;
              },
            ),
          ),
        ],
      ),
    );
  }

  List<_PreviewColumn> _resolveColumns({required bool compact}) {
    final mediaWidth = compact ? 30.0 : 38.0;
    switch (target) {
      case ViewSettingsTarget.works:
        return [
          for (final col in workColumns)
            _PreviewColumn(
              key: col.name,
              headerLabel: col.headerLabel,
              width: switch (col.name) {
                'index' => 28.0,
                'title' => 148.0,
                'composer' => 112.0,
                'lyricist' => 96.0,
                'movement' => 96.0,
                'date' => 84.0,
                'iswc' => 96.0,
                _ => 104.0,
              },
              alignRight: col.name == 'musicbrainzId',
            ),
        ];
      case ViewSettingsTarget.playlists:
        return [
          for (final col in playlistColumns)
            _PreviewColumn(
              key: col.name,
              headerLabel: col.headerLabel,
              width: switch (col.name) {
                'icon' => mediaWidth,
                'title' => 136.0,
                'description' => 144.0,
                'tracks' => 56.0,
                _ => 84.0,
              },
              alignRight: col.alignRight,
              isMedia: col.name == 'icon',
            ),
        ];
      case ViewSettingsTarget.albums:
        return [
          for (final col in albumColumns)
            _PreviewColumn(
              key: col.name,
              headerLabel: col.headerLabel,
              width: switch (col.name) {
                'cover' => mediaWidth,
                'title' => 136.0,
                'artist' => 112.0,
                'year' => 56.0,
                'tracks' => 56.0,
                'discs' => 50.0,
                _ => 84.0,
              },
              alignRight: col.alignRight,
              isMedia: col.name == 'cover',
            ),
        ];
      case ViewSettingsTarget.artists:
        return [
          for (final col in artistColumns)
            _PreviewColumn(
              key: col.name,
              headerLabel: col.headerLabel,
              width: switch (col.name) {
                'avatar' => mediaWidth,
                'name' => compact ? 104.0 : 140.0,
                'role' => 82.0,
                'musicbrainzId' => 108.0,
                'spotifyId' => 92.0,
                'ytmId' => 92.0,
                _ => 84.0,
              },
              alignRight: col.alignRight,
              isMedia: col.name == 'avatar',
            ),
        ];
      case ViewSettingsTarget.tracks:
      case ViewSettingsTarget.playlist:
      case ViewSettingsTarget.upNext:
        return const [];
    }
  }

  List<Map<String, String>> _sampleRows() {
    switch (target) {
      case ViewSettingsTarget.works:
        return const [
          {
            'index': '1',
            'title': 'Nocturne in E-flat',
            'composer': 'F. Chopin',
            'lyricist': '-',
            'movement': 'Op. 9 No. 2',
            'date': '1832',
            'iswc': 'T-001.204.819-0',
            'musicbrainzId': '9a4f...10c2',
          },
          {
            'index': '2',
            'title': 'Clair de Lune',
            'composer': 'C. Debussy',
            'lyricist': '-',
            'movement': 'III. Andante',
            'date': '1905',
            'iswc': 'T-003.412.090-1',
            'musicbrainzId': '4d12...88b1',
          },
          {
            'index': '3',
            'title': 'Gymnopédie No. 1',
            'composer': 'E. Satie',
            'lyricist': '-',
            'movement': 'Lent et douloureux',
            'date': '1888',
            'iswc': 'T-005.118.442-6',
            'musicbrainzId': '7e89...3f0a',
          },
        ];
      case ViewSettingsTarget.playlists:
        return const [
          {
            'title': 'Late Night Jazz',
            'description': 'Warm acoustic recordings',
            'tracks': '24',
            'updatedAt': '2026-11-18',
            'createdAt': '2026-03-04',
          },
          {
            'title': 'Focus Piano',
            'description': 'Solo piano essentials',
            'tracks': '18',
            'updatedAt': '2026-10-29',
            'createdAt': '2026-01-15',
          },
          {
            'title': 'Reference Hi-Res',
            'description': 'Lossless mastering checks',
            'tracks': '12',
            'updatedAt': '2026-12-01',
            'createdAt': '2025-09-22',
          },
        ];
      case ViewSettingsTarget.albums:
        return const [
          {
            'title': 'Kind of Blue',
            'artist': 'Miles Davis',
            'year': '1959',
            'tracks': '5',
            'discs': '1',
            'createdAt': '2026-02-11',
          },
          {
            'title': 'Fantasy',
            'artist': 'Jay Chou',
            'year': '2001',
            'tracks': '10',
            'discs': '1',
            'createdAt': '2026-04-06',
          },
          {
            'title': 'Random Access',
            'artist': 'Daft Punk',
            'year': '2013',
            'tracks': '13',
            'discs': '2',
            'createdAt': '2026-06-19',
          },
        ];
      case ViewSettingsTarget.artists:
        return const [
          {
            'name': 'Jay Chou',
            'role': 'Artist',
            'musicbrainzId': '0f7a...91d4',
            'spotifyId': '2elBjNSd',
            'ytmId': 'UC8CU5n',
            'createdAt': '2026-01-08',
          },
          {
            'name': 'Stefanie Sun',
            'role': 'Vocalist',
            'musicbrainzId': '3b1c...42e0',
            'spotifyId': '0SIXNbBX',
            'ytmId': 'UCw2pQm',
            'createdAt': '2026-02-14',
          },
          {
            'name': 'Miles Davis',
            'role': 'Trumpeter',
            'musicbrainzId': '561d...7c3b',
            'spotifyId': '0kbYTNQb',
            'ytmId': 'UCk2o4R',
            'createdAt': '2026-03-27',
          },
        ];
      case ViewSettingsTarget.tracks:
      case ViewSettingsTarget.playlist:
      case ViewSettingsTarget.upNext:
        return const [];
    }
  }

  Widget _buildMediaPlaceholder({
    required bool circular,
    required double size,
  }) {
    final icon = switch (target) {
      ViewSettingsTarget.artists => LucideIcons.user,
      ViewSettingsTarget.albums => LucideIcons.disc,
      ViewSettingsTarget.playlists => LucideIcons.listMusic,
      _ => LucideIcons.music,
    };
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: tokens.secondary,
        shape: circular ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: circular ? null : LyraRadius.smRadius,
      ),
      child: Center(
        child: Icon(icon, size: size * 0.48, color: tokens.textMuted),
      ),
    );
  }

  Widget _buildTablePreview(double availableWidth, {required bool compact}) {
    final columns = _resolveColumns(compact: compact);
    final rows = _sampleRows();
    final hPad = compact ? LyraSpacing.sm : LyraSpacing.md;
    final colGap = compact ? 6.0 : 10.0;
    final rawWidth =
        hPad * 2 +
        columns.fold<double>(0.0, (sum, c) => sum + c.width) +
        math.max(0, columns.length - 1) * colGap;
    final tableWidth = math.max(availableWidth, rawWidth);
    final headerStyle = LyraTypography.small(tokens).copyWith(
      fontSize: 11.0,
      fontWeight: FontWeight.w600,
      color: tokens.textMuted,
    );
    final circularMedia = target == ViewSettingsTarget.artists;

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: rawWidth > availableWidth
          ? const ClampingScrollPhysics()
          : const NeverScrollableScrollPhysics(),
      child: SizedBox(
        width: tableWidth,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showHeader)
              Container(
                key: const Key('library_preview_header_bar'),
                padding: EdgeInsets.symmetric(
                  horizontal: hPad,
                  vertical: LyraSpacing.xs + 2.0,
                ),
                decoration: BoxDecoration(
                  color: tokens.background,
                  border: Border(
                    bottom: BorderSide(color: tokens.border, width: 1.0),
                  ),
                ),
                child: Row(
                  children: [
                    for (int i = 0; i < columns.length; i++) ...[
                      if (i > 0) SizedBox(width: colGap),
                      SizedBox(
                        width: columns[i].width,
                        child: Text(
                          columns[i].headerLabel,
                          style: headerStyle,
                          textAlign: columns[i].alignRight
                              ? TextAlign.right
                              : TextAlign.left,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            for (int rowIndex = 0; rowIndex < rows.length; rowIndex++)
              Container(
                padding: EdgeInsets.symmetric(
                  horizontal: hPad,
                  vertical: compact ? 7.0 : 9.0,
                ),
                decoration: BoxDecoration(
                  color: compact && rowIndex == 0
                      ? tokens.primary.withValues(alpha: 0.12)
                      : null,
                  border: rowIndex < rows.length - 1
                      ? Border(
                          bottom: BorderSide(
                            color: tokens.border.withValues(alpha: 0.5),
                            width: 1.0,
                          ),
                        )
                      : null,
                ),
                child: Row(
                  children: [
                    for (int i = 0; i < columns.length; i++) ...[
                      if (i > 0) SizedBox(width: colGap),
                      SizedBox(
                        width: columns[i].width,
                        child: columns[i].isMedia
                            ? Align(
                                alignment: Alignment.centerLeft,
                                child: _buildMediaPlaceholder(
                                  circular: circularMedia,
                                  size: compact ? 22.0 : 26.0,
                                ),
                              )
                            : Text(
                                rows[rowIndex][columns[i].key] ?? '-',
                                style: LyraTypography.small(tokens).copyWith(
                                  fontSize: 12.0,
                                  fontWeight:
                                      columns[i].key == 'title' ||
                                          columns[i].key == 'name'
                                      ? FontWeight.w500
                                      : FontWeight.normal,
                                  color:
                                      columns[i].key == 'title' ||
                                          columns[i].key == 'name'
                                      ? tokens.text
                                      : tokens.textMuted,
                                ),
                                textAlign: columns[i].alignRight
                                    ? TextAlign.right
                                    : TextAlign.left,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildArtistSplitPreview(double availableWidth) {
    final normalizedRatio =
        (PreferencesService.clampArtistSplitPaneWidth(artistSplitPaneWidth) -
            PreferencesService.minArtistSplitPaneWidth) /
        (PreferencesService.maxArtistSplitPaneWidth -
            PreferencesService.minArtistSplitPaneWidth);
    final fraction = 0.28 + normalizedRatio * 0.20;
    final maxLeft = math.max(0.0, availableWidth * 0.52);
    final minLeft = math.min(96.0, maxLeft);
    final leftWidth = (availableWidth * fraction).clamp(minLeft, maxLeft);

    const releases = [
      ('Fantasy', '2001 • 10 tracks'),
      ('Nocturne', '2005 • Single'),
    ];

    return IntrinsicHeight(
      key: const Key('library_preview_artist_split'),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: leftWidth,
            child: _buildTablePreview(leftWidth, compact: true),
          ),
          Container(width: 1.0, color: tokens.border),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(LyraSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Jay Chou',
                    style: LyraTypography.p(
                      tokens,
                    ).copyWith(fontWeight: FontWeight.w600, fontSize: 13.0),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: LyraSpacing.sm),
                  Row(
                    children: [
                      for (int i = 0; i < releases.length; i++) ...[
                        if (i > 0) const SizedBox(width: LyraSpacing.sm),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              AspectRatio(
                                aspectRatio: 1.0,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: tokens.secondary,
                                    borderRadius: LyraRadius.smRadius,
                                  ),
                                  child: Center(
                                    child: Icon(
                                      i == 0
                                          ? LucideIcons.disc
                                          : LucideIcons.music,
                                      size: 20.0,
                                      color: tokens.textMuted,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 4.0),
                              Text(
                                releases[i].$1,
                                style: LyraTypography.small(tokens).copyWith(
                                  fontSize: 11.0,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.text,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                releases[i].$2,
                                style: LyraTypography.small(tokens).copyWith(
                                  fontSize: 10.0,
                                  color: tokens.textMuted,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCardPreview(double availableWidth) {
    final rows = _sampleRows();
    final isArtists = target == ViewSettingsTarget.artists;
    final cardWidth = math.min(
      148.0,
      math.max(92.0, (availableWidth - LyraSpacing.md * 4) / 3),
    );
    final icon = switch (target) {
      ViewSettingsTarget.artists => LucideIcons.user,
      ViewSettingsTarget.albums => LucideIcons.disc,
      ViewSettingsTarget.playlists => LucideIcons.listMusic,
      _ => LucideIcons.music,
    };

    return Padding(
      key: const Key('library_preview_card_grid'),
      padding: const EdgeInsets.all(LyraSpacing.md),
      child: Wrap(
        spacing: LyraSpacing.md,
        runSpacing: LyraSpacing.md,
        children: [
          for (final row in rows)
            SizedBox(
              width: cardWidth,
              child: Container(
                padding: const EdgeInsets.all(LyraSpacing.sm),
                decoration: isArtists
                    ? null
                    : BoxDecoration(
                        color: tokens.card,
                        borderRadius: LyraRadius.mdRadius,
                        border: Border.all(color: tokens.border, width: 1.0),
                      ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AspectRatio(
                      aspectRatio: 1.0,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: tokens.secondary,
                          shape: isArtists
                              ? BoxShape.circle
                              : BoxShape.rectangle,
                          borderRadius: isArtists ? null : LyraRadius.smRadius,
                        ),
                        child: Center(
                          child: Icon(
                            icon,
                            size: 24.0,
                            color: tokens.textMuted,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: LyraSpacing.xs + 2.0),
                    Text(
                      row['title'] ?? row['name'] ?? '',
                      style: LyraTypography.small(tokens).copyWith(
                        fontWeight: FontWeight.w600,
                        color: tokens.text,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      row['composer'] ??
                          row['artist'] ??
                          row['role'] ??
                          '${row['tracks'] ?? '0'} tracks',
                      style: LyraTypography.small(
                        tokens,
                      ).copyWith(fontSize: 11.0, color: tokens.textMuted),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
