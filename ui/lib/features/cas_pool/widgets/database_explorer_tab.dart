// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;
import 'package:flutter/material.dart' show Scrollbar, Tooltip;
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../design_system/contracts/lyra_contracts.dart';
import '../../../design_system/factory/lyra_design_system_scope.dart';
import '../../../design_system/tokens/lyra_tokens.dart';
import '../../../design_system/widgets/lyra_button.dart';
import '../../../design_system/widgets/lyra_card.dart';
import '../../../design_system/widgets/lyra_input.dart';
import '../controllers/database_explorer_controller.dart';
import 'database_explorer_data_widgets.dart';
import 'database_explorer_health_card.dart';

/// SQLite Database Health Status & full-featured SQLite Data Browser tab.
class DatabaseExplorerTab extends StatefulWidget {
  final DatabaseExplorerController controller;

  const DatabaseExplorerTab({super.key, required this.controller});

  /// Returns the semantic icon for a SQLite table in the Data Browser selector.
  ///
  /// Junction tables (`isJunction == true`) use [LucideIcons.link2]; each of
  /// the 14 primary domain tables receives a distinct semantic icon.
  static IconData iconForTable(String table, {required bool isJunction}) {
    if (isJunction) {
      return LucideIcons.link2;
    }
    return switch (table) {
      'Entity' => LucideIcons.boxes,
      'Track' => LucideIcons.music,
      'Artist' => LucideIcons.user,
      'Artist_Alias' => LucideIcons.atSign,
      'Album' => LucideIcons.disc3,
      'Work' => LucideIcons.bookOpen,
      'Playlist' => LucideIcons.listMusic,
      'Tag' => LucideIcons.tag,
      'Asset' => LucideIcons.hardDrive,
      'Audio' => LucideIcons.audioLines,
      'Image' => LucideIcons.image,
      'Text' => LucideIcons.fileText,
      'Source_Data' => LucideIcons.fileSearch,
      'System_Config' => LucideIcons.settings,
      _ => LucideIcons.table,
    };
  }

  @override
  State<DatabaseExplorerTab> createState() => _DatabaseExplorerTabState();
}

class _DatabaseExplorerTabState extends State<DatabaseExplorerTab> {
  /// Converts snake_case SQLite column names to Title Case with acronym preservation (Apple HIG).
  static String formatColumnHeader(String col) {
    switch (col) {
      case 'id':
        return 'ID';
      case 'pcm_hash':
        return 'PCM Hash';
      case 'file_hash':
        return 'File Hash';
      case 'work_id':
        return 'Work ID';
      case 'artist_id':
        return 'Artist ID';
      case 'isrc':
        return 'ISRC';
      case 'iswc':
        return 'ISWC';
      case 'musicbrainz_id':
        return 'MusicBrainz ID';
      case 'spotify_id':
        return 'Spotify ID';
      case 'ytm_id':
        return 'YTM ID';
    }

    return col
        .split('_')
        .map((word) {
          if (word.isEmpty) return word;
          final lower = word.toLowerCase();
          if (lower == 'id') return 'ID';
          if (lower == 'pcm') return 'PCM';
          if (lower == 'url') return 'URL';
          if (lower == 'uri') return 'URI';
          if (lower == 'cas') return 'CAS';
          return '${word[0].toUpperCase()}${word.substring(1)}';
        })
        .join(' ');
  }

  bool _showVacuumDialog = false;
  late final TextEditingController _searchController;
  late final ScrollController _horizontalScrollController;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController(
      text: widget.controller.searchQuery,
    );
    _horizontalScrollController = ScrollController();
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(covariant DatabaseExplorerTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      if (_searchController.text != widget.controller.searchQuery) {
        _searchController.text = widget.controller.searchQuery;
      }
    }
  }

  void _onControllerChanged() {
    if (!mounted) return;
    if (_searchController.text != widget.controller.searchQuery) {
      _searchController.text = widget.controller.searchQuery;
    }
    setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _searchController.dispose();
    _horizontalScrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final controller = widget.controller;
    final stats = controller.stats;

    return Stack(
      children: [
        SingleChildScrollView(
          padding: const EdgeInsets.symmetric(
            horizontal: LyraSpacing.xl,
            vertical: LyraSpacing.xs,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Section 1: Compact Database Health Status
              RepaintBoundary(
                child: DatabaseHealthCard(
                  tokens: tokens,
                  stats: stats,
                  controller: controller,
                  onRequestVacuum: () =>
                      setState(() => _showVacuumDialog = true),
                ),
              ),
              const SizedBox(height: LyraSpacing.lg),

              // Section 2: SQLite Data Browser
              RepaintBoundary(child: _buildDataBrowserCard(tokens, controller)),
              const SizedBox(height: LyraSpacing.xl),
            ],
          ),
        ),

        // Vacuum Confirmation Dialog Modal
        if (_showVacuumDialog)
          DatabaseVacuumDialog(
            tokens: tokens,
            controller: controller,
            onDismiss: () => setState(() => _showVacuumDialog = false),
          ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Section 2: Full SQLite Data Browser
  // ---------------------------------------------------------------------------

  Widget _buildDataBrowserCard(
    LyraThemeTokens tokens,
    DatabaseExplorerController controller,
  ) {
    return LyraCard(
      padding: const EdgeInsets.all(LyraSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header
          Row(
            children: [
              Icon(
                LucideIcons.tableProperties,
                size: 18.0,
                color: tokens.textMuted,
              ),
              const SizedBox(width: LyraSpacing.sm),
              Flexible(
                child: Text(
                  'SQLite Data Browser',
                  style: LyraTypography.h4(
                    tokens,
                  ).copyWith(fontWeight: FontWeight.w600),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: LyraSpacing.md),

          // Toolbar: Table Dropdown + Search Filter + Record Counter
          _buildBrowserToolbar(tokens, controller),
          const SizedBox(height: LyraSpacing.md),

          // Data Grid
          _buildDataGrid(tokens, controller),
          const SizedBox(height: LyraSpacing.md),

          // Pagination Bar
          _buildPaginationBar(tokens, controller),
        ],
      ),
    );
  }

  Widget _buildBrowserToolbar(
    LyraThemeTokens tokens,
    DatabaseExplorerController controller,
  ) {
    final startRecord = controller.filteredRowCount == 0
        ? 0
        : (controller.currentPage - 1) * controller.pageSize + 1;
    final endRecord =
        (controller.currentPage - 1) * controller.pageSize +
        controller.pagedRows.length;

    final pageSizes = {
      25,
      50,
      100,
      250,
      500,
      1000,
      controller.pageSize,
    }.toList()..sort();
    final pageSizeItems = pageSizes
        .map((size) => LyraSelectItem<int>(value: size, label: '$size / page'))
        .toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        return Wrap(
          spacing: LyraSpacing.md,
          runSpacing: LyraSpacing.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            // Left side: Table Selector & Search Input wrapped
            Wrap(
              spacing: LyraSpacing.md,
              runSpacing: LyraSpacing.sm,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Table:',
                      style: LyraTypography.small(tokens).copyWith(
                        fontWeight: FontWeight.w600,
                        color: tokens.textMuted,
                      ),
                    ),
                    const SizedBox(width: LyraSpacing.sm),

                    // Table Dropdown Selector (all 21 tables with semantic / junction icons)
                    LyraSelect<String>(
                      key: const Key('table_selector_dropdown'),
                      tooltip: 'Select database table',
                      value: controller.selectedTable,
                      popoverWidth: 220.0,
                      items: controller.availableTables.map((table) {
                        final isJunction = controller.isJunctionTable(table);
                        return LyraSelectItem<String>(
                          value: table,
                          label: table,
                          leading: Icon(
                            DatabaseExplorerTab.iconForTable(
                              table,
                              isJunction: isJunction,
                            ),
                            size: 14.0,
                            color: table == controller.selectedTable
                                ? tokens.primary
                                : tokens.textMuted,
                          ),
                        );
                      }).toList(),
                      onChanged: (table) {
                        controller.selectTable(table);
                        _searchController.text = '';
                      },
                    ),
                  ],
                ),

                // Search Filter Input
                SizedBox(
                  width: constraints.maxWidth < 280.0
                      ? constraints.maxWidth
                      : 280.0,
                  child: LyraInput(
                    key: const Key('database_browser_search_input'),
                    controller: _searchController,
                    placeholder: 'Filter in any column...',
                    leading: Icon(
                      LucideIcons.search,
                      size: 14.0,
                      color: tokens.textMuted,
                    ),
                    trailing: _searchController.text.isNotEmpty
                        ? GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              _searchController.clear();
                              controller.setSearchQuery('');
                            },
                            child: Icon(
                              LucideIcons.x,
                              size: 14.0,
                              color: tokens.textMuted,
                            ),
                          )
                        : null,
                    onChanged: (val) => controller.setSearchQuery(val),
                  ),
                ),
              ],
            ),

            // Right side: Page size selector & Record counter
            Wrap(
              spacing: LyraSpacing.md,
              runSpacing: LyraSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                LyraSelect<int>(
                  key: const Key('page_size_selector_dropdown'),
                  tooltip: 'Rows per page',
                  value: controller.pageSize,
                  popoverWidth: 120.0,
                  items: pageSizeItems,
                  onChanged: (size) => controller.setPageSize(size),
                ),
                Text(
                  controller.filteredRowCount == 0
                      ? 'Showing 0 records'
                      : 'Showing $startRecord–$endRecord of ${controller.filteredRowCount} records',
                  style: LyraTypography.small(
                    tokens,
                  ).copyWith(color: tokens.textMuted),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _buildDataGrid(
    LyraThemeTokens tokens,
    DatabaseExplorerController controller,
  ) {
    final columns = controller.currentColumns;
    final rows = controller.pagedRows;

    final totalColumnsWidth = columns.fold<double>(
      48.0,
      (sum, col) => sum + _getColumnWidth(col),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final gridWidth = math.max(constraints.maxWidth, totalColumnsWidth);
        final textScale = MediaQuery.textScalerOf(
          context,
        ).scale(1.0).clamp(1.0, 1.5);
        const headerHeight = 38.0;
        final itemExtent = 44.0 * textScale;

        if (rows.isEmpty) {
          return Container(
            decoration: BoxDecoration(
              color: tokens.card,
              borderRadius: LyraRadius.smRadius,
              border: Border.all(
                color: tokens.border.withValues(alpha: 0.5),
                width: 1.0,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Scrollbar(
              controller: _horizontalScrollController,
              child: SingleChildScrollView(
                controller: _horizontalScrollController,
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: gridWidth,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildHeaderRow(tokens, columns),
                      SizedBox(
                        width: constraints.maxWidth,
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 36.0),
                          alignment: Alignment.center,
                          child: Center(
                            child: Text(
                              'No matching records found',
                              style: LyraTypography.muted(tokens),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        final gridHeight =
            math.min(rows.length * itemExtent, 528.0) + headerHeight;

        return Container(
          decoration: BoxDecoration(
            color: tokens.card,
            borderRadius: LyraRadius.smRadius,
            border: Border.all(
              color: tokens.border.withValues(alpha: 0.5),
              width: 1.0,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Scrollbar(
            controller: _horizontalScrollController,
            child: SingleChildScrollView(
              controller: _horizontalScrollController,
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: gridWidth,
                height: gridHeight,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildHeaderRow(tokens, columns),
                    Expanded(
                      child: ListView.builder(
                        primary: false,
                        itemExtent: itemExtent,
                        itemCount: rows.length,
                        itemBuilder: (context, rowIndex) {
                          final row = rows[rowIndex];
                          final rowNumber =
                              (controller.currentPage - 1) *
                                  controller.pageSize +
                              rowIndex +
                              1;
                          final isLast = rowIndex == rows.length - 1;
                          final isOdd = rowIndex.isOdd;

                          return DatabaseDataRowWidget(
                            key: ValueKey<String>(
                              '${controller.selectedTable}_${controller.currentPage}_$rowIndex',
                            ),
                            rowIndex: rowIndex,
                            row: row,
                            columns: columns,
                            getColumnWidth: _getColumnWidth,
                            tokens: tokens,
                            controller: controller,
                            rowNumber: rowNumber,
                            isLast: isLast,
                            isOdd: isOdd,
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeaderRow(LyraThemeTokens tokens, List<String> columns) {
    return Container(
      height: 38.0,
      decoration: BoxDecoration(
        color: tokens.secondary.withValues(alpha: 0.45),
        border: Border(
          bottom: BorderSide(
            color: tokens.border.withValues(alpha: 0.5),
            width: 1.0,
          ),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Row Number Gutter Header
          Container(
            width: 48.0,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              border: Border(
                right: BorderSide(
                  color: tokens.border.withValues(alpha: 0.4),
                  width: 1.0,
                ),
              ),
            ),
            child: Text(
              '#',
              style: LyraTypography.small(
                tokens,
              ).copyWith(fontWeight: FontWeight.w600, color: tokens.textMuted),
            ),
          ),

          // Column Headers
          ...columns.map((col) {
            final width = _getColumnWidth(col);
            return Container(
              width: width,
              padding: const EdgeInsets.symmetric(horizontal: LyraSpacing.md),
              alignment: Alignment.centerLeft,
              child: Tooltip(
                message: 'Column: $col',
                waitDuration: const Duration(milliseconds: 500),
                child: Text(
                  formatColumnHeader(col),
                  style: LyraTypography.small(tokens).copyWith(
                    fontWeight: FontWeight.w600,
                    color: tokens.textMuted,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  double _getColumnWidth(String column) {
    switch (column) {
      case 'id':
      case 'pcm_hash':
      case 'file_hash':
      case 'image_hash':
      case 'work_id':
      case 'artist_id':
        return 280.0;
      case 'title':
      case 'name':
      case 'alias_name':
      case 'alias_normalized':
      case 'description':
        return 220.0;
      case 'created_at':
      case 'updated_at':
      case 'composition_date_text':
        return 170.0;
      case 'musicbrainz_id':
      case 'spotify_id':
      case 'ytm_id':
      case 'isrc':
      case 'iswc':
        return 190.0;
      case 'entity_type':
      case 'category':
      case 'format':
      case 'mime_type':
      case 'dominant_color':
        return 130.0;
      case 'duration':
      case 'recording_year':
      case 'release_year':
      case 'release_month':
      case 'release_day':
      case 'sample_rate':
      case 'channels':
      case 'bit_depth':
      case 'size_bytes':
      case 'width':
      case 'height':
        return 110.0;
      default:
        return 150.0;
    }
  }

  Widget _buildPaginationBar(
    LyraThemeTokens tokens,
    DatabaseExplorerController controller,
  ) {
    final showPrev = controller.currentPage > 1;
    final showNext = controller.currentPage < controller.totalPages;

    return Align(
      alignment: Alignment.centerRight,
      child: AnimatedSize(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOutCubic,
        child: Wrap(
          spacing: LyraSpacing.sm,
          runSpacing: LyraSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (showPrev)
              LyraButton.outline(
                key: const Key('prev_page_button'),
                size: LyraButtonSize.sm,
                padding: const EdgeInsets.symmetric(
                  horizontal: 8.0,
                  vertical: 6.0,
                ),
                onPressed: () => controller.previousPage(),
                child: const Icon(LucideIcons.chevronLeft, size: 16.0),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: LyraSpacing.xs),
              child: Text(
                'Page ${controller.currentPage} of ${controller.totalPages}',
                style: LyraTypography.small(
                  tokens,
                ).copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            if (showNext)
              LyraButton.outline(
                key: const Key('next_page_button'),
                size: LyraButtonSize.sm,
                padding: const EdgeInsets.symmetric(
                  horizontal: 8.0,
                  vertical: 6.0,
                ),
                onPressed: () => controller.nextPage(),
                child: const Icon(LucideIcons.chevronRight, size: 16.0),
              ),
          ],
        ),
      ),
    );
  }
}
