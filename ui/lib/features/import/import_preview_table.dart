// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_checkbox.dart';
import '../../design_system/widgets/lyra_spinner.dart';
import '../../design_system/widgets/lyra_tooltip.dart';
import '../settings/services/preferences_service.dart';

import 'import_staged_item.dart';

/// Preview table displaying staged audio files, their probed embedded tags,
/// per-column and per-cell inclusion toggles, and cover art preview mode.
class ImportPreviewTable extends StatelessWidget {
  final List<StagedImportItem> items;
  final bool isIngesting;
  final ImportCoverPreviewMode coverPreviewMode;
  final ScrollController verticalScrollController;
  final ScrollController horizontalScrollController;
  final ValueChanged<bool> onToggleAllRows;
  final void Function(ImportMetadataField field, bool nextValue)
  onToggleFieldColumn;
  final ValueChanged<ImportCoverPreviewMode> onCoverPreviewModeChanged;
  final void Function(StagedImportItem item, bool selected)
  onRowSelectedChanged;
  final void Function(
    StagedImportItem item,
    ImportMetadataField field,
    bool enabled,
  )
  onCellFieldToggled;

  const ImportPreviewTable({
    super.key,
    required this.items,
    required this.isIngesting,
    required this.coverPreviewMode,
    required this.verticalScrollController,
    required this.horizontalScrollController,
    required this.onToggleAllRows,
    required this.onToggleFieldColumn,
    required this.onCoverPreviewModeChanged,
    required this.onRowSelectedChanged,
    required this.onCellFieldToggled,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final screenH = MediaQuery.sizeOf(context).height;
    final listMaxHeight = (screenH * 0.36).clamp(140.0, 300.0);

    return Container(
      key: const Key('import_preview_table'),
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: LyraRadius.mdRadius,
        border: Border.all(color: tokens.border, width: 1.0),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final tableWidth =
              constraints.maxWidth > ImportTableMetrics.tableMinWidth
              ? constraints.maxWidth
              : ImportTableMetrics.tableMinWidth;
          final extraW = (tableWidth - ImportTableMetrics.tableMinWidth).clamp(
            0.0,
            240.0,
          );
          final titleW = ImportTableMetrics.colTitleW + extraW * 0.45;
          final artistW = ImportTableMetrics.colArtistW + extraW * 0.25;
          final albumW = ImportTableMetrics.colAlbumW + extraW * 0.30;

          final useVirtualizedViewport = items.length > 5;
          final listView = ListView.separated(
            controller: verticalScrollController,
            shrinkWrap: !useVirtualizedViewport,
            itemCount: items.length,
            separatorBuilder: (_, _) => Container(
              height: 1.0,
              color: tokens.border.withValues(alpha: 0.5),
            ),
            itemBuilder: (context, index) => _buildTableRow(
              tokens,
              items[index],
              index: index,
              titleW: titleW,
              artistW: artistW,
              albumW: albumW,
            ),
          );

          return RawScrollbar(
            controller: horizontalScrollController,
            thumbVisibility: tableWidth > constraints.maxWidth,
            thumbColor: tokens.textMuted.withValues(alpha: 0.4),
            radius: const Radius.circular(3.0),
            thickness: 6.0,
            child: SingleChildScrollView(
              controller: horizontalScrollController,
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: tableWidth,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildTableHeader(
                      tokens,
                      titleW: titleW,
                      artistW: artistW,
                      albumW: albumW,
                    ),
                    Container(height: 1.0, color: tokens.border),
                    if (useVirtualizedViewport)
                      SizedBox(height: listMaxHeight, child: listView)
                    else
                      ConstrainedBox(
                        constraints: BoxConstraints(maxHeight: listMaxHeight),
                        child: listView,
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildTableHeader(
    LyraThemeTokens tokens, {
    required double titleW,
    required double artistW,
    required double albumW,
  }) {
    final rowSel = computeImportRowSelectAllState(items);

    Widget buildFieldHeader(
      String label,
      ImportMetadataField field,
      double width,
      Key checkboxKey, {
      Widget? trailing,
    }) {
      final state = computeImportFieldHeaderState(items, field);
      return SizedBox(
        width: width,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 8.0),
          child: Row(
            children: [
              LyraCheckbox(
                key: checkboxKey,
                value: state.value,
                indeterminate: state.indeterminate,
                enabled: !isIngesting && state.enabled,
                onChanged: (next) => onToggleFieldColumn(field, next),
              ),
              const SizedBox(width: 6.0),
              Expanded(
                child: Text(
                  label,
                  style: LyraTypography.small(tokens).copyWith(
                    fontWeight: FontWeight.w600,
                    color: tokens.textMuted,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 4.0), trailing],
            ],
          ),
        ),
      );
    }

    final isThumbnailMode =
        coverPreviewMode == ImportCoverPreviewMode.thumbnail;
    final coverModeToggle = LyraTooltip(
      message: isThumbnailMode
          ? 'Cover preview: Thumbnails (click for Metadata)'
          : 'Cover preview: Metadata (click for Thumbnails)',
      child: MouseRegion(
        cursor: isIngesting
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        child: GestureDetector(
          key: const Key('import_cover_mode_toggle_btn'),
          behavior: HitTestBehavior.opaque,
          onTap: isIngesting
              ? null
              : () => onCoverPreviewModeChanged(
                  isThumbnailMode
                      ? ImportCoverPreviewMode.text
                      : ImportCoverPreviewMode.thumbnail,
                ),
          child: Container(
            width: 22.0,
            height: 22.0,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: isThumbnailMode
                  ? tokens.primary.withValues(alpha: 0.14)
                  : const Color(0x00000000),
              borderRadius: LyraRadius.smRadius,
            ),
            child: Icon(
              LucideIcons.image,
              size: 13.0,
              color: isThumbnailMode ? tokens.primary : tokens.textMuted,
            ),
          ),
        ),
      ),
    );

    return Container(
      color: tokens.secondary.withValues(alpha: 0.6),
      child: Row(
        children: [
          SizedBox(
            width: ImportTableMetrics.colCheckW,
            child: Center(
              child: LyraCheckbox(
                key: const Key('import_header_select_all'),
                value: rowSel.value,
                indeterminate: rowSel.indeterminate,
                enabled: !isIngesting && rowSel.enabled,
                onChanged: onToggleAllRows,
              ),
            ),
          ),
          buildFieldHeader(
            'Title',
            ImportMetadataField.title,
            titleW,
            const Key('import_header_title_checkbox'),
          ),
          buildFieldHeader(
            'Artist',
            ImportMetadataField.artist,
            artistW,
            const Key('import_header_artist_checkbox'),
          ),
          buildFieldHeader(
            'Album',
            ImportMetadataField.album,
            albumW,
            const Key('import_header_album_checkbox'),
          ),
          buildFieldHeader(
            'Date',
            ImportMetadataField.date,
            ImportTableMetrics.colDateW,
            const Key('import_header_date_checkbox'),
          ),
          buildFieldHeader(
            'Cover',
            ImportMetadataField.cover,
            ImportTableMetrics.colCoverW,
            const Key('import_header_cover_checkbox'),
            trailing: coverModeToggle,
          ),
          buildFieldHeader(
            'Lyrics',
            ImportMetadataField.lyrics,
            ImportTableMetrics.colLyricsW,
            const Key('import_header_lyrics_checkbox'),
          ),
        ],
      ),
    );
  }

  Widget _buildTableRow(
    LyraThemeTokens tokens,
    StagedImportItem item, {
    required int index,
    required double titleW,
    required double artistW,
    required double albumW,
  }) {
    final rowDisabled = !item.selected || isIngesting;
    final rowBg = index.isOdd
        ? tokens.secondary.withValues(alpha: 0.18)
        : const Color(0x00000000);

    Widget buildToggleCell({
      required Key cellKey,
      required double width,
      required ImportMetadataField field,
      required String? text,
      String? fallbackText,
      String? tooltip,
      Widget? trailingIcon,
    }) {
      final hasTag = item.hasField(field);
      final enabled = item.isFieldEnabled(field);
      final canTap =
          hasTag &&
          !rowDisabled &&
          !item.isProbing &&
          item.probeError == null &&
          item.status != ImportItemStatus.imported;

      Widget content;
      if (item.isProbing) {
        content = Text(
          '...',
          style: LyraTypography.muted(tokens).copyWith(fontSize: 12.0),
        );
      } else if (!hasTag) {
        content = Text(
          fallbackText ?? '—',
          style: LyraTypography.muted(tokens).copyWith(
            fontSize: 12.0,
            fontStyle: fallbackText != null
                ? FontStyle.italic
                : FontStyle.normal,
          ),
          overflow: TextOverflow.ellipsis,
        );
      } else {
        content = Row(
          children: [
            Expanded(
              child: Text(
                text ?? '—',
                style: LyraTypography.small(tokens).copyWith(
                  color: (enabled && item.selected)
                      ? tokens.text
                      : tokens.textMuted.withValues(alpha: 0.65),
                  decoration: enabled
                      ? TextDecoration.none
                      : TextDecoration.lineThrough,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (trailingIcon != null) ...[
              const SizedBox(width: 4.0),
              trailingIcon,
            ],
          ],
        );
      }

      Widget cell = SizedBox(
        width: width,
        child: MouseRegion(
          cursor: canTap ? SystemMouseCursors.click : SystemMouseCursors.basic,
          child: GestureDetector(
            key: cellKey,
            behavior: HitTestBehavior.opaque,
            onTap: canTap
                ? () => onCellFieldToggled(item, field, !enabled)
                : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 6.0,
                vertical: 8.0,
              ),
              child: content,
            ),
          ),
        ),
      );

      if (tooltip != null && tooltip.isNotEmpty) {
        cell = LyraTooltip(message: tooltip, child: cell);
      }
      return cell;
    }

    Widget buildCoverCell() {
      final probe = item.probe;
      final hasCover = probe != null && probe.hasCoverArt;
      final enabled = item.isFieldEnabled(ImportMetadataField.cover);
      final canTap =
          hasCover &&
          !rowDisabled &&
          !item.isProbing &&
          item.probeError == null &&
          item.status != ImportItemStatus.imported;

      Widget inner;
      if (item.isProbing) {
        inner = Text(
          '...',
          style: LyraTypography.muted(tokens).copyWith(fontSize: 12.0),
        );
      } else if (!hasCover) {
        inner = Text(
          '—',
          style: LyraTypography.muted(tokens).copyWith(fontSize: 12.0),
        );
      } else if (coverPreviewMode == ImportCoverPreviewMode.thumbnail) {
        final thumbBytes = probe.coverThumbnailBytes;
        inner = Opacity(
          opacity: (enabled && item.selected) ? 1.0 : 0.35,
          child: Row(
            children: [
              RepaintBoundary(
                child: ClipRRect(
                  borderRadius: LyraRadius.smRadius,
                  child: Container(
                    width: 36.0,
                    height: 36.0,
                    color: tokens.secondary,
                    child: thumbBytes != null
                        ? Image.memory(
                            thumbBytes,
                            width: 36.0,
                            height: 36.0,
                            cacheWidth: 72,
                            cacheHeight: 72,
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                            errorBuilder: (_, _, _) => Icon(
                              LucideIcons.image,
                              size: 18.0,
                              color: tokens.textMuted,
                            ),
                          )
                        : Icon(
                            LucideIcons.image,
                            size: 18.0,
                            color: tokens.textMuted,
                          ),
                  ),
                ),
              ),
              if (!enabled) ...[
                const SizedBox(width: 4.0),
                Icon(LucideIcons.ban, size: 12.0, color: tokens.textMuted),
              ],
            ],
          ),
        );
      } else {
        inner = Text(
          probe.coverSummaryText,
          style: LyraTypography.small(tokens).copyWith(
            color: (enabled && item.selected)
                ? tokens.text
                : tokens.textMuted.withValues(alpha: 0.65),
            decoration: enabled
                ? TextDecoration.none
                : TextDecoration.lineThrough,
          ),
          overflow: TextOverflow.ellipsis,
        );
      }

      return SizedBox(
        width: ImportTableMetrics.colCoverW,
        child: MouseRegion(
          cursor: canTap ? SystemMouseCursors.click : SystemMouseCursors.basic,
          child: GestureDetector(
            key: Key('import_cell_cover_$index'),
            behavior: HitTestBehavior.opaque,
            onTap: canTap
                ? () => onCellFieldToggled(
                    item,
                    ImportMetadataField.cover,
                    !enabled,
                  )
                : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 6.0,
                vertical: 2.0,
              ),
              child: inner,
            ),
          ),
        ),
      );
    }

    Widget leadingStatus;
    if (item.isProbing || item.status == ImportItemStatus.importing) {
      leadingStatus = LyraSpinner(size: 13.0, color: tokens.primary);
    } else if (item.status == ImportItemStatus.imported) {
      leadingStatus = Icon(
        LucideIcons.check,
        size: 15.0,
        color: tokens.success,
      );
    } else if (item.status == ImportItemStatus.failed ||
        item.probeError != null) {
      leadingStatus = LyraTooltip(
        message: item.importError ?? item.probeError ?? 'Failed',
        child: Icon(
          LucideIcons.circleAlert,
          size: 15.0,
          color: tokens.destructive,
        ),
      );
    } else {
      leadingStatus = LyraCheckbox(
        key: Key('import_row_checkbox_$index'),
        value: item.selected,
        enabled: !isIngesting,
        onChanged: (v) => onRowSelectedChanged(item, v),
      );
    }

    final probe = item.probe;
    final titleTooltip =
        item.probeError ??
        (probe != null && !item.isFieldEnabled(ImportMetadataField.title)
            ? 'Will use filename: ${item.displayFallbackTitle}'
            : (probe?.alreadyInCas == true
                  ? 'Already in CAS library (unchecked by default)'
                  : null));

    final albumTrailing =
        (probe != null &&
            probe.isAlbumDuplicateOfTitle &&
            item.isFieldEnabled(ImportMetadataField.album))
        ? Icon(LucideIcons.copy, size: 12.0, color: tokens.textMuted)
        : null;

    final albumTooltip = (probe != null && probe.isAlbumDuplicateOfTitle)
        ? 'Album matches track title — click to skip creating an album'
        : null;

    final lyricsTooltip = (probe != null && probe.embeddedLyrics.isNotEmpty)
        ? '${probe.embeddedLyrics.first.shortLabel} · ${probe.embeddedLyrics.first.lineCount} lines'
              '${probe.embeddedLyrics.first.preview.isNotEmpty ? '\n${probe.embeddedLyrics.first.preview}' : ''}'
        : null;

    return Container(
      key: Key('import_row_$index'),
      color: rowBg,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: ImportTableMetrics.colCheckW,
            child: Center(child: leadingStatus),
          ),
          SizedBox(
            width: titleW,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                buildToggleCell(
                  cellKey: Key('import_cell_title_$index'),
                  width: titleW,
                  field: ImportMetadataField.title,
                  text: probe?.title,
                  fallbackText: item.displayFallbackTitle,
                  tooltip: titleTooltip,
                ),
                if (probe?.alreadyInCas == true || item.probeError != null)
                  Padding(
                    padding: const EdgeInsets.only(
                      left: 6.0,
                      right: 6.0,
                      bottom: 4.0,
                    ),
                    child: Text(
                      item.probeError != null
                          ? item.probeError!
                          : 'Already in CAS library',
                      style: LyraTypography.muted(tokens).copyWith(
                        fontSize: 10.5,
                        color: item.probeError != null
                            ? tokens.destructive
                            : tokens.textMuted,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
            ),
          ),
          buildToggleCell(
            cellKey: Key('import_cell_artist_$index'),
            width: artistW,
            field: ImportMetadataField.artist,
            text: probe?.artist,
          ),
          buildToggleCell(
            cellKey: Key('import_cell_album_$index'),
            width: albumW,
            field: ImportMetadataField.album,
            text: probe?.album,
            tooltip: albumTooltip,
            trailingIcon: albumTrailing,
          ),
          buildToggleCell(
            cellKey: Key('import_cell_date_$index'),
            width: ImportTableMetrics.colDateW,
            field: ImportMetadataField.date,
            text: probe?.formattedDate,
          ),
          buildCoverCell(),
          buildToggleCell(
            cellKey: Key('import_cell_lyrics_$index'),
            width: ImportTableMetrics.colLyricsW,
            field: ImportMetadataField.lyrics,
            text: probe?.lyricsSummaryText,
            tooltip: lyricsTooltip,
          ),
        ],
      ),
    );
  }
}
