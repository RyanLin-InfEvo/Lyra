// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../../design_system/tokens/lyra_tokens.dart';
import '../../../design_system/widgets/lyra_badge.dart';
import '../../models/track.dart';
import '../../tracks/tracks_view.dart'
    show
        TrackColumn,
        TrackCoverThumbnail,
        buildTrackListSubtitleChildren,
        buildTrackListTrailingChildren,
        buildTrackListTrailingHeaderLabels,
        computeTrackListTrailingMetrics;
import '../services/preferences_service.dart';

@visibleForTesting
class ViewLayoutPreviewCard extends StatelessWidget {
  final ViewSettingsTarget target;
  final TrackListViewMode viewMode;
  final bool showHeader;
  final List<TrackColumn> orderedVisibleColumns;
  final LyraThemeTokens tokens;

  const ViewLayoutPreviewCard({
    super.key,
    required this.target,
    required this.viewMode,
    required this.showHeader,
    required this.orderedVisibleColumns,
    required this.tokens,
  });

  static const List<Track> _sampleTracks = [
    Track(
      id: 'preview-1',
      title: 'Hotel California',
      artistName: 'Eagles',
      albumTitle: 'Hell Freezes Over',
      workTitle: 'Hotel California (Acoustic)',
      recordingYear: 1994,
      durationMs: 432000,
      format: 'FLAC',
      sampleRate: 96000,
      bitDepth: 24,
      genre: 'Acoustic Rock',
      trackNumber: 6,
      isrc: 'USEE10001994',
      iswc: 'T-070.854.123-4',
      musicbrainzId: 'a1b2c3d4-0001',
    ),
    Track(
      id: 'preview-2',
      title: 'So What',
      artistName: 'Miles Davis',
      albumTitle: 'Kind of Blue',
      workTitle: 'So What',
      recordingYear: 1959,
      durationMs: 562000,
      format: 'FLAC',
      sampleRate: 192000,
      bitDepth: 24,
      genre: 'Modal Jazz',
      trackNumber: 1,
      isrc: 'USSM15900101',
      iswc: 'T-070.112.900-1',
      musicbrainzId: 'b2c3d4e5-0002',
    ),
    Track(
      id: 'preview-3',
      title: 'Clair de Lune',
      artistName: 'Claude Debussy',
      albumTitle: 'Suite bergamasque',
      workTitle: 'Suite bergamasque, L. 75: III',
      recordingYear: 1905,
      durationMs: 304000,
      format: 'ALAC',
      sampleRate: 44100,
      bitDepth: 16,
      genre: 'Classical',
      trackNumber: 3,
      isrc: 'FRZ010500033',
      iswc: 'T-003.400.812-2',
      musicbrainzId: 'c3d4e5f6-0003',
    ),
  ];

  static double _detailColWidth(TrackColumn col) {
    switch (col.name) {
      case 'index':
        return 40.0;
      case 'cover':
        return 52.0;
      case 'year':
        return 56.0;
      case 'trackNumber':
        return 48.0;
      case 'duration':
        return 64.0;
      case 'iswc':
      case 'isrc':
        return 120.0;
      case 'musicbrainzId':
        return 160.0;
      case 'title':
        return 160.0;
      case 'album':
      case 'work':
        return 128.0;
      case 'resolution':
        return 96.0;
      case 'genre':
        return 64.0;
      default:
        return col.width ?? 90.0;
    }
  }

  double _requiredDetailWidth(
    List<TrackColumn> cols, {
    double textScale = 1.0,
  }) {
    if (cols.isEmpty) return 0.0;
    final effectiveScale = math.max(1.0, textScale);
    var w = target == ViewSettingsTarget.upNext ? 40.0 : 32.0;
    for (var i = 0; i < cols.length; i++) {
      final base = _detailColWidth(cols[i]);
      w += cols[i] == TrackColumn.cover ? base : base * effectiveScale;
      if (i > 0) w += 8.0;
    }
    return w;
  }

  Widget _buildHeader(List<TrackColumn> cols, double textScale) {
    final horizontalPad = target == ViewSettingsTarget.upNext ? 20.0 : 16.0;
    final headerStyle = LyraTypography.small(tokens).copyWith(
      color: tokens.textMuted,
      fontWeight: FontWeight.w600,
      fontSize: 12.0,
    );

    if (viewMode == TrackListViewMode.list) {
      final showIndex = cols.contains(TrackColumn.index);
      final showCover = cols.contains(TrackColumn.cover);
      final hasResolution = cols.contains(TrackColumn.resolution);
      final hasDuration = cols.contains(TrackColumn.duration);
      final hasTrailing = hasResolution || hasDuration;

      return Container(
        key: const Key('preview_table_header'),
        padding: EdgeInsets.symmetric(horizontal: horizontalPad, vertical: 8.0),
        decoration: BoxDecoration(
          color: tokens.surfaceSecondary.withValues(alpha: 0.45),
          border: Border(bottom: BorderSide(color: tokens.border, width: 1.0)),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final indexWidth = showIndex
                ? math.min(40.0 * textScale, constraints.maxWidth * 0.2)
                : 0.0;
            final leftFixedWidth =
                indexWidth +
                (showCover ? 52.0 : 0.0) +
                (hasTrailing ? 12.0 : 0.0);
            final metrics = computeTrackListTrailingMetrics(
              availableRowWidth: constraints.maxWidth,
              leftFixedWidth: leftFixedWidth,
              hasResolution: hasResolution,
              hasDuration: hasDuration,
              textScale: textScale,
            );
            final trailingLabels = buildTrackListTrailingHeaderLabels(
              orderedVisibleColumns: cols,
              metrics: metrics,
              style: headerStyle,
            );

            return Row(
              children: [
                if (showIndex)
                  SizedBox(
                    width: indexWidth,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '#',
                        style: headerStyle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                if (showCover)
                  SizedBox(
                    width: 52.0,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 12.0),
                      child: Text(
                        'Cover',
                        style: headerStyle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                Expanded(
                  child: Text(
                    'Title & Details',
                    style: headerStyle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (trailingLabels.isNotEmpty) ...[
                  const SizedBox(width: 12.0),
                  ...trailingLabels,
                ],
              ],
            );
          },
        ),
      );
    }

    return Container(
      key: const Key('preview_table_header'),
      padding: EdgeInsets.symmetric(horizontal: horizontalPad, vertical: 8.0),
      decoration: BoxDecoration(
        color: tokens.surfaceSecondary.withValues(alpha: 0.45),
        border: Border(bottom: BorderSide(color: tokens.border, width: 1.0)),
      ),
      child: Row(
        children: [
          for (var i = 0; i < cols.length; i++) ...[
            if (i > 0) const SizedBox(width: 8.0),
            _buildDetailHeaderCell(cols[i], headerStyle, textScale),
          ],
        ],
      ),
    );
  }

  Widget _buildDetailHeaderCell(
    TrackColumn col,
    TextStyle style,
    double textScale,
  ) {
    final alignRight =
        col == TrackColumn.duration ||
        col == TrackColumn.year ||
        col == TrackColumn.trackNumber;
    final alignCenter = col == TrackColumn.index || col == TrackColumn.cover;
    final label = Text(
      col.headerLabel,
      style: style,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: alignRight
          ? TextAlign.right
          : (alignCenter ? TextAlign.center : TextAlign.left),
    );
    if (col.flex != null) {
      return Expanded(flex: col.flex!, child: label);
    }
    return SizedBox(
      width: col == TrackColumn.cover
          ? _detailColWidth(col)
          : _detailColWidth(col) * textScale,
      child: alignCenter ? Center(child: label) : label,
    );
  }

  Widget _buildPreviewRow(Track track, int index, double textScale) {
    final isCurrent = index == 0;
    final isUpNext = target == ViewSettingsTarget.upNext;
    final rowMargin = isUpNext
        ? const EdgeInsets.symmetric(horizontal: 8.0, vertical: 2.0)
        : EdgeInsets.zero;
    final rowDecoration = isUpNext
        ? BoxDecoration(
            color: isCurrent
                ? tokens.secondary.withValues(alpha: 0.35)
                : const Color(0x00000000),
            borderRadius: LyraRadius.mdRadius,
            border: isCurrent
                ? Border.all(color: tokens.border, width: 1.0)
                : null,
          )
        : BoxDecoration(
            color: isCurrent
                ? tokens.secondary.withValues(alpha: 0.3)
                : const Color(0x00000000),
            border: Border(
              bottom: BorderSide(
                color: tokens.border.withValues(alpha: 0.5),
                width: 0.5,
              ),
            ),
          );

    if (viewMode == TrackListViewMode.list) {
      final showIndex = orderedVisibleColumns.contains(TrackColumn.index);
      final showCover = orderedVisibleColumns.contains(TrackColumn.cover);
      final hasResolution = orderedVisibleColumns.contains(
        TrackColumn.resolution,
      );
      final hasDuration = orderedVisibleColumns.contains(TrackColumn.duration);
      final hasTrailing = hasResolution || hasDuration;
      final subtitleStyle = LyraTypography.small(
        tokens,
      ).copyWith(color: tokens.textMuted, fontSize: 12.0);
      final subtitleChildren = buildTrackListSubtitleChildren(
        track,
        orderedVisibleColumns,
        subtitleStyle,
      );

      return Container(
        constraints: const BoxConstraints(minHeight: 64.0),
        margin: rowMargin,
        padding: EdgeInsets.symmetric(
          horizontal: isUpNext ? 12.0 : 16.0,
          vertical: 10.0,
        ),
        decoration: rowDecoration,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final indexWidth = showIndex
                ? math.min(40.0 * textScale, constraints.maxWidth * 0.2)
                : 0.0;
            final leftFixedWidth =
                indexWidth +
                (showCover ? 52.0 : 0.0) +
                (hasTrailing ? 12.0 : 0.0);
            final metrics = computeTrackListTrailingMetrics(
              availableRowWidth: constraints.maxWidth,
              leftFixedWidth: leftFixedWidth,
              hasResolution: hasResolution,
              hasDuration: hasDuration,
              textScale: textScale,
            );
            final trailingChildren = buildTrackListTrailingChildren(
              track: track,
              orderedVisibleColumns: orderedVisibleColumns,
              tokens: tokens,
              maxBadgeWidth: metrics.maxBadgeWidth,
              durationWidth: metrics.durationWidth,
            );

            return Row(
              children: [
                if (showIndex)
                  SizedBox(
                    width: indexWidth,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: isCurrent
                          ? Icon(
                              LucideIcons.volume2,
                              size: 16.0,
                              color: tokens.primary,
                            )
                          : Text(
                              '${index + 1}',
                              style: LyraTypography.small(tokens).copyWith(
                                color: tokens.textMuted,
                                fontSize: 12.0,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                    ),
                  ),
                if (showCover)
                  Padding(
                    padding: const EdgeInsets.only(right: 12.0),
                    child: TrackCoverThumbnail(
                      track: track,
                      isActive: isCurrent,
                      size: 40.0,
                    ),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (orderedVisibleColumns.contains(TrackColumn.title))
                        Text(
                          track.displayTitle,
                          style: LyraTypography.p(tokens).copyWith(
                            fontSize: 14.0,
                            fontWeight: isCurrent
                                ? FontWeight.w600
                                : FontWeight.normal,
                            color: isCurrent ? tokens.primary : tokens.text,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      if (subtitleChildren.isNotEmpty) ...[
                        const SizedBox(height: 2.0),
                        Row(children: subtitleChildren),
                      ],
                    ],
                  ),
                ),
                if (trailingChildren.isNotEmpty) ...[
                  const SizedBox(width: 12.0),
                  ...trailingChildren,
                ],
              ],
            );
          },
        ),
      );
    }

    return Container(
      constraints: const BoxConstraints(minHeight: 56.0),
      margin: rowMargin,
      padding: EdgeInsets.symmetric(
        horizontal: isUpNext ? 12.0 : 16.0,
        vertical: 8.0,
      ),
      decoration: rowDecoration,
      child: Row(
        children: [
          for (var i = 0; i < orderedVisibleColumns.length; i++) ...[
            if (i > 0) const SizedBox(width: 8.0),
            _buildDetailCell(
              orderedVisibleColumns[i],
              track,
              index,
              isCurrent,
              textScale,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDetailCell(
    TrackColumn col,
    Track track,
    int index,
    bool isCurrent,
    double textScale,
  ) {
    final mutedStyle = LyraTypography.small(
      tokens,
    ).copyWith(color: tokens.textMuted, fontSize: 12.0);
    Widget cell;
    switch (col.name) {
      case 'index':
        cell = Center(
          child: isCurrent
              ? Icon(LucideIcons.volume2, size: 16.0, color: tokens.primary)
              : Text(
                  '${index + 1}',
                  style: mutedStyle.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
        );
        break;
      case 'cover':
        cell = Center(
          child: TrackCoverThumbnail(
            track: track,
            isActive: isCurrent,
            size: 36.0,
            borderRadius: 4.0,
          ),
        );
        break;
      case 'title':
        cell = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              track.displayTitle,
              style: LyraTypography.p(tokens).copyWith(
                fontSize: 14.0,
                fontWeight: isCurrent ? FontWeight.w600 : FontWeight.normal,
                color: isCurrent ? tokens.primary : tokens.text,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              track.artist,
              style: mutedStyle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        );
        break;
      case 'album':
        cell = Text(
          track.album,
          style: mutedStyle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
        break;
      case 'resolution':
        cell = Align(
          alignment: Alignment.centerLeft,
          child: LyraBadge.outline(
            padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 2.0),
            child: Text(
              track.formattedQuality,
              style: LyraTypography.small(
                tokens,
              ).copyWith(fontSize: 10.0, fontWeight: FontWeight.w600),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        );
        break;
      case 'work':
        cell = Text(
          track.workTitle ?? '-',
          style: mutedStyle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
        break;
      case 'year':
        cell = Text(
          track.year != null ? '${track.year}' : '-',
          style: mutedStyle,
          textAlign: TextAlign.right,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
        break;
      case 'genre':
        cell = Text(
          track.genre ?? '-',
          style: mutedStyle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
        break;
      case 'trackNumber':
        cell = Text(
          track.trackNumber != null ? '${track.trackNumber}' : '-',
          style: mutedStyle,
          textAlign: TextAlign.right,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
        break;
      case 'iswc':
        cell = Text(
          track.iswc ?? '-',
          style: LyraTypography.mono(
            tokens,
            fontSize: 11.0,
          ).copyWith(color: tokens.textMuted),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
        break;
      case 'isrc':
        cell = Text(
          track.isrc ?? '-',
          style: LyraTypography.mono(
            tokens,
            fontSize: 11.0,
          ).copyWith(color: tokens.textMuted),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
        break;
      case 'musicbrainzId':
        cell = Text(
          track.musicBrainzId ?? '-',
          style: LyraTypography.mono(
            tokens,
            fontSize: 11.0,
          ).copyWith(color: tokens.textMuted),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
        break;
      case 'duration':
      default:
        cell = Text(
          track.formattedDuration,
          style: mutedStyle.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
          textAlign: TextAlign.right,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
        break;
    }

    if (col.flex != null) {
      return Expanded(flex: col.flex!, child: cell);
    }
    return SizedBox(
      width: col == TrackColumn.cover
          ? _detailColWidth(col)
          : _detailColWidth(col) * textScale,
      child: cell,
    );
  }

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
                if (viewMode == TrackListViewMode.card) {
                  return Padding(
                    padding: const EdgeInsets.all(LyraSpacing.md),
                    child: Wrap(
                      spacing: LyraSpacing.md,
                      runSpacing: LyraSpacing.md,
                      children: [
                        for (final sample in _sampleTracks.take(3))
                          SizedBox(
                            width: math.min(
                              160.0,
                              math.max(
                                120.0,
                                (constraints.maxWidth - 48.0) / 3,
                              ),
                            ),
                            child: Container(
                              padding: const EdgeInsets.all(LyraSpacing.sm),
                              decoration: BoxDecoration(
                                color: tokens.card,
                                borderRadius: LyraRadius.mdRadius,
                                border: Border.all(
                                  color: tokens.border,
                                  width: 1.0,
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  AspectRatio(
                                    aspectRatio: 1.0,
                                    child: Container(
                                      decoration: BoxDecoration(
                                        color: tokens.secondary,
                                        borderRadius: LyraRadius.smRadius,
                                      ),
                                      child: Center(
                                        child: Icon(
                                          LucideIcons.music,
                                          size: 24.0,
                                          color: tokens.textMuted,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: LyraSpacing.xs),
                                  Text(
                                    sample.displayTitle,
                                    style: LyraTypography.small(tokens)
                                        .copyWith(
                                          fontWeight: FontWeight.w600,
                                          color: tokens.text,
                                        ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  Text(
                                    sample.artist,
                                    style: LyraTypography.small(tokens)
                                        .copyWith(
                                          color: tokens.textMuted,
                                          fontSize: 11.0,
                                        ),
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
                final isDetail = viewMode == TrackListViewMode.detail;
                final textScale = math.max(
                  1.0,
                  MediaQuery.textScalerOf(context).scale(1.0),
                );
                final requiredWidth = isDetail
                    ? _requiredDetailWidth(
                        orderedVisibleColumns,
                        textScale: textScale,
                      )
                    : 0.0;
                final effectiveWidth = isDetail
                    ? math.max(constraints.maxWidth, requiredWidth)
                    : constraints.maxWidth;
                final needsHScroll =
                    isDetail && requiredWidth > constraints.maxWidth;

                final inner = SizedBox(
                  width: effectiveWidth,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (showHeader)
                        _buildHeader(orderedVisibleColumns, textScale),
                      for (var i = 0; i < _sampleTracks.length; i++)
                        _buildPreviewRow(_sampleTracks[i], i, textScale),
                    ],
                  ),
                );

                if (needsHScroll) {
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: inner,
                  );
                }
                return inner;
              },
            ),
          ),
        ],
      ),
    );
  }
}
