// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/material.dart'
    show
        ClampingScrollPhysics,
        Colors,
        Material,
        ReorderableDragStartListener,
        ReorderableListView;
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_badge.dart';
import '../../design_system/widgets/lyra_card.dart';
import '../../design_system/widgets/lyra_checkbox.dart';
import '../../design_system/widgets/lyra_table.dart';
import '../../widgets/draggable_columns_overlay.dart';
import '../../widgets/lyra_cover_mosaic.dart';
import '../common/context_menu_coordinator.dart';
import '../common/entity_context_menu.dart';
import '../common/library_view_mode_toggle.dart';
import '../models/work.dart';
import '../services/music_service.dart';
import '../settings/services/preferences_service.dart';

/// Columns available in the Musical Works table.
class WorkColumn {
  final String name;
  final String headerLabel;
  final String label;
  final double? width;
  final int? flex;
  final bool isMandatory;
  final bool defaultVisible;

  const WorkColumn._({
    required this.name,
    required this.headerLabel,
    required this.label,
    this.width,
    this.flex,
    this.isMandatory = false,
    this.defaultVisible = true,
  });

  static const WorkColumn index = WorkColumn._(
    name: 'index',
    headerLabel: '#',
    label: 'Track Number / Index',
    width: 40.0,
  );

  static const WorkColumn title = WorkColumn._(
    name: 'title',
    headerLabel: 'Composition Title',
    label: 'Title',
    flex: 5,
    isMandatory: true,
  );

  static const WorkColumn composer = WorkColumn._(
    name: 'composer',
    headerLabel: 'Composer',
    label: 'Composer',
    flex: 4,
  );

  static const WorkColumn lyricist = WorkColumn._(
    name: 'lyricist',
    headerLabel: 'Lyricist',
    label: 'Lyricist',
    flex: 3,
    defaultVisible: false,
  );

  static const WorkColumn movement = WorkColumn._(
    name: 'movement',
    headerLabel: 'Movement',
    label: 'Movement',
    flex: 3,
    defaultVisible: false,
  );

  static const WorkColumn date = WorkColumn._(
    name: 'date',
    headerLabel: 'Composition Year / Date',
    label: 'Year / Date',
    flex: 3,
  );

  static const WorkColumn iswc = WorkColumn._(
    name: 'iswc',
    headerLabel: 'ISWC',
    label: 'ISWC',
    flex: 3,
  );

  static const WorkColumn musicbrainzId = WorkColumn._(
    name: 'musicbrainzId',
    headerLabel: 'MusicBrainz ID',
    label: 'MusicBrainz ID',
    flex: 3,
  );

  static const List<WorkColumn> values = [
    index,
    title,
    composer,
    lyricist,
    movement,
    date,
    iswc,
    musicbrainzId,
  ];

  static final Set<WorkColumn> defaultVisibleColumns = {
    index,
    title,
    composer,
    date,
    iswc,
    musicbrainzId,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WorkColumn &&
          runtimeType == other.runtimeType &&
          name == other.name;

  @override
  int get hashCode => name.hashCode;

  @override
  String toString() => 'WorkColumn.$name';
}

/// High-density table view of musical composition works.
class WorksView extends StatefulWidget {
  final List<Work> works;
  final MusicService? musicService;
  final ValueChanged<Work>? onWorkSelected;
  final ValueChanged<Work>? onManageTags;
  final ValueChanged<Work>? onManageArtwork;
  final ValueChanged<Work>? onRenameWork;
  final ValueChanged<Work>? onDeleteWork;
  final Set<WorkColumn>? visibleColumns;
  final ValueChanged<Set<WorkColumn>>? onVisibleColumnsChanged;
  final List<WorkColumn>? columnOrder;
  final ValueChanged<List<WorkColumn>>? onColumnOrderChanged;
  final LibraryViewMode? viewMode;
  final ValueChanged<LibraryViewMode>? onViewModeChanged;
  final bool? showHeader;
  final PreferencesService? preferencesService;

  const WorksView({
    super.key,
    required this.works,
    this.musicService,
    this.onWorkSelected,
    this.onManageTags,
    this.onManageArtwork,
    this.onRenameWork,
    this.onDeleteWork,
    this.visibleColumns,
    this.onVisibleColumnsChanged,
    this.columnOrder,
    this.onColumnOrderChanged,
    this.viewMode,
    this.onViewModeChanged,
    this.showHeader,
    this.preferencesService,
  });

  @override
  State<WorksView> createState() => _WorksViewState();
}

class _WorksViewState extends State<WorksView> {
  late List<WorkColumn> _internalColumnOrder;
  late Set<WorkColumn> _internalVisibleColumns;
  late LibraryViewMode _localViewMode;
  late bool _localShowHeader;
  late final OverlayPortalController _columnsOverlayController;
  late final ValueNotifier<Offset> _columnsPositionNotifier;

  LibraryViewMode get _effectiveViewMode => widget.viewMode ?? _localViewMode;
  bool get _effectiveShowHeader => widget.showHeader ?? _localShowHeader;

  void _syncColumnsFromPreferences() {
    final prefs = widget.preferencesService;
    if (prefs == null) return;
    final colMap = {for (final c in WorkColumn.values) c.name: c};
    if (widget.columnOrder == null) {
      final savedOrder = prefs.getWorkColumnOrder();
      _internalColumnOrder = savedOrder != null
          ? _normalizeColumnOrder(
              savedOrder.map((n) => colMap[n]).whereType<WorkColumn>().toList(),
            )
          : List<WorkColumn>.from(WorkColumn.values);
    }
    if (widget.visibleColumns == null) {
      final savedVisible = prefs.getWorkVisibleColumns();
      _internalVisibleColumns = savedVisible != null
          ? _normalizeVisibleColumns(
              savedVisible
                  .map((n) => colMap[n])
                  .whereType<WorkColumn>()
                  .toSet(),
            )
          : Set<WorkColumn>.from(WorkColumn.defaultVisibleColumns);
    }
  }

  void _scheduleHideColumnsOverlayIfNeeded() {
    if ((_effectiveViewMode == LibraryViewMode.card || widget.works.isEmpty) &&
        _columnsOverlayController.isShowing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            (_effectiveViewMode == LibraryViewMode.card ||
                widget.works.isEmpty) &&
            _columnsOverlayController.isShowing) {
          _columnsOverlayController.hide();
        }
      });
    }
  }

  void _onPreferencesChanged() {
    if (!mounted) return;
    setState(() {
      if (widget.viewMode == null && widget.preferencesService != null) {
        _localViewMode = widget.preferencesService!.worksViewMode;
      }
      if (widget.showHeader == null && widget.preferencesService != null) {
        _localShowHeader = widget.preferencesService!.showWorksHeader;
      }
      _syncColumnsFromPreferences();
    });
    _scheduleHideColumnsOverlayIfNeeded();
  }

  void _handleViewModeChanged(LibraryViewMode mode) {
    if (_effectiveViewMode == mode) return;
    if (_columnsOverlayController.isShowing) {
      _columnsOverlayController.hide();
    }
    setState(() {
      _localViewMode = mode;
    });
    if (widget.onViewModeChanged != null) {
      widget.onViewModeChanged!(mode);
    } else {
      widget.preferencesService?.setWorksViewMode(mode);
    }
  }

  @override
  void initState() {
    super.initState();
    widget.preferencesService?.addListener(_onPreferencesChanged);
    _localViewMode =
        widget.viewMode ??
        widget.preferencesService?.worksViewMode ??
        LibraryViewMode.list;
    _localShowHeader =
        widget.showHeader ?? widget.preferencesService?.showWorksHeader ?? true;
    _columnsOverlayController = OverlayPortalController();
    _columnsPositionNotifier = ValueNotifier<Offset>(Offset.zero);
    _internalColumnOrder = _normalizeColumnOrder(widget.columnOrder);
    _internalVisibleColumns = _normalizeVisibleColumns(widget.visibleColumns);
    _syncColumnsFromPreferences();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!TickerMode.valuesOf(context).enabled &&
        _columnsOverlayController.isShowing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            !TickerMode.valuesOf(context).enabled &&
            _columnsOverlayController.isShowing) {
          _columnsOverlayController.hide();
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant WorksView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.preferencesService != oldWidget.preferencesService) {
      oldWidget.preferencesService?.removeListener(_onPreferencesChanged);
      widget.preferencesService?.addListener(_onPreferencesChanged);
      if (widget.viewMode == null && widget.preferencesService != null) {
        _localViewMode = widget.preferencesService!.worksViewMode;
      }
      if (widget.showHeader == null) {
        _localShowHeader = widget.preferencesService?.showWorksHeader ?? true;
      }
      _syncColumnsFromPreferences();
    }
    if (widget.viewMode != null && widget.viewMode != oldWidget.viewMode) {
      _localViewMode = widget.viewMode!;
    }
    if (widget.showHeader != null) {
      if (widget.showHeader != oldWidget.showHeader) {
        _localShowHeader = widget.showHeader!;
      }
    } else if (oldWidget.showHeader != null) {
      _localShowHeader = widget.preferencesService?.showWorksHeader ?? true;
    }
    _scheduleHideColumnsOverlayIfNeeded();
    if (widget.columnOrder != null &&
        widget.columnOrder != oldWidget.columnOrder) {
      _internalColumnOrder = _normalizeColumnOrder(widget.columnOrder);
    }
    if (widget.visibleColumns != null &&
        widget.visibleColumns != oldWidget.visibleColumns) {
      _internalVisibleColumns = _normalizeVisibleColumns(widget.visibleColumns);
    }
  }

  @override
  void dispose() {
    widget.preferencesService?.removeListener(_onPreferencesChanged);
    _columnsPositionNotifier.dispose();
    super.dispose();
  }

  static List<WorkColumn> _normalizeColumnOrder(List<WorkColumn>? order) {
    if (order == null || order.isEmpty) {
      return List<WorkColumn>.from(WorkColumn.values);
    }
    final normalized = <WorkColumn>[];
    for (final col in order) {
      if (WorkColumn.values.contains(col) && !normalized.contains(col)) {
        normalized.add(col);
      }
    }
    for (final col in WorkColumn.values) {
      if (!normalized.contains(col)) {
        normalized.add(col);
      }
    }
    return normalized;
  }

  static Set<WorkColumn> _normalizeVisibleColumns(Set<WorkColumn>? visible) {
    if (visible == null || visible.isEmpty) {
      return Set<WorkColumn>.from(WorkColumn.defaultVisibleColumns);
    }
    final normalized = Set<WorkColumn>.from(visible);
    for (final col in WorkColumn.values) {
      if (col.isMandatory) {
        normalized.add(col);
      }
    }
    return normalized;
  }

  List<WorkColumn> get _effectiveColumnOrder => _internalColumnOrder;
  Set<WorkColumn> get _effectiveVisibleColumns => _internalVisibleColumns;

  void _toggleColumn(WorkColumn column) {
    if (column.isMandatory) return;
    final current = Set<WorkColumn>.from(_internalVisibleColumns);
    if (current.contains(column)) {
      if (current.length > 1) {
        current.remove(column);
      } else {
        return;
      }
    } else {
      current.add(column);
    }
    widget.onVisibleColumnsChanged?.call(current);
    if (widget.onVisibleColumnsChanged == null) {
      widget.preferencesService?.setWorkVisibleColumns(
        current.map((c) => c.name).toSet(),
      );
    }
    setState(() {
      _internalVisibleColumns = current;
    });
  }

  void _onReorder(int oldIndex, int newIndex) {
    if (newIndex > oldIndex) {
      newIndex -= 1;
    }
    final newOrder = List<WorkColumn>.from(_internalColumnOrder);
    final item = newOrder.removeAt(oldIndex);
    newOrder.insert(newIndex, item);
    widget.onColumnOrderChanged?.call(newOrder);
    if (widget.onColumnOrderChanged == null) {
      widget.preferencesService?.setWorkColumnOrder(
        newOrder.map((c) => c.name).toList(),
      );
    }
    setState(() {
      _internalColumnOrder = newOrder;
    });
  }

  void _resetColumns() {
    final defaultOrder = List<WorkColumn>.from(WorkColumn.values);
    final defaultVisible = Set<WorkColumn>.from(
      WorkColumn.defaultVisibleColumns,
    );
    widget.onColumnOrderChanged?.call(defaultOrder);
    widget.onVisibleColumnsChanged?.call(defaultVisible);
    if (widget.onColumnOrderChanged == null) {
      widget.preferencesService?.setWorkColumnOrder(
        defaultOrder.map((c) => c.name).toList(),
      );
    }
    if (widget.onVisibleColumnsChanged == null) {
      widget.preferencesService?.setWorkVisibleColumns(
        defaultVisible.map((c) => c.name).toSet(),
      );
    }
    setState(() {
      _internalColumnOrder = defaultOrder;
      _internalVisibleColumns = defaultVisible;
    });
  }

  Widget _buildHeaderCell(WorkColumn col, LyraThemeTokens tokens) {
    Widget child;
    if (col == WorkColumn.musicbrainzId) {
      child = Align(
        alignment: Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.only(right: 16.0),
          child: Text(
            col.headerLabel,
            style: LyraTypography.small(
              tokens,
            ).copyWith(color: tokens.textMuted, fontWeight: FontWeight.bold),
          ),
        ),
      );
    } else if (col == WorkColumn.index) {
      child = Align(
        alignment: Alignment.centerLeft,
        child: Text(
          col.headerLabel,
          style: LyraTypography.small(
            tokens,
          ).copyWith(color: tokens.textMuted, fontWeight: FontWeight.bold),
        ),
      );
    } else {
      child = Padding(
        padding: const EdgeInsets.only(right: 16.0),
        child: Text(
          col.headerLabel,
          style: LyraTypography.small(
            tokens,
          ).copyWith(color: tokens.textMuted, fontWeight: FontWeight.bold),
          overflow: TextOverflow.ellipsis,
        ),
      );
    }

    if (col.width != null) {
      return SizedBox(width: col.width, child: child);
    } else {
      return Expanded(flex: col.flex ?? 1, child: child);
    }
  }

  Widget _proxyDecorator(
    Widget child,
    int index,
    Animation<double> animation,
    LyraThemeTokens tokens,
  ) {
    return AnimatedBuilder(
      animation: animation,
      builder: (BuildContext context, Widget? _) {
        return Material(
          color: Colors.transparent,
          child: Container(
            decoration: BoxDecoration(
              color: tokens.card,
              borderRadius: BorderRadius.circular(6.0),
              border: Border.all(color: tokens.border, width: 1.0),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x33000000),
                  blurRadius: 12.0,
                  offset: Offset(0, 4),
                ),
              ],
            ),
            child: child,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;

    if (widget.works.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(LucideIcons.layers, size: 48.0, color: tokens.textMuted),
            const SizedBox(height: LyraSpacing.md),
            Text('No musical works found', style: LyraTypography.h3(tokens)),
            const SizedBox(height: LyraSpacing.xs),
            Text(
              'Import audio tracks to automatically resolve musical composition works.',
              style: LyraTypography.muted(tokens),
            ),
          ],
        ),
      );
    }

    final textScale = MediaQuery.textScalerOf(
      context,
    ).scale(1.0).clamp(1.0, 1.5);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Header
        GestureDetector(
          key: const Key('works_view_header'),
          behavior: HitTestBehavior.opaque,
          onSecondaryTapDown:
              _effectiveViewMode == LibraryViewMode.list &&
                  widget.works.isNotEmpty
              ? (details) => DraggableColumnsOverlay.showAt(
                  controller: _columnsOverlayController,
                  positionNotifier: _columnsPositionNotifier,
                  globalPosition: details.globalPosition,
                  context: context,
                  estimatedCardHeight:
                      60.0 + _effectiveColumnOrder.length * 36.0,
                )
              : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: LyraSpacing.xl,
              vertical: LyraSpacing.lg,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Musical Works',
                        style: LyraTypography.h2(tokens),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: LyraSpacing.xs),
                      Text(
                        '${widget.works.length} compositions',
                        style: LyraTypography.muted(tokens),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: LyraSpacing.md),
                LibraryViewModeToggle(
                  key: const Key('works_view_mode_toggle'),
                  mode: _effectiveViewMode,
                  onModeChanged: _handleViewModeChanged,
                  listButtonKey: const Key('works_view_mode_list'),
                  cardButtonKey: const Key('works_view_mode_card'),
                ),
              ],
            ),
          ),
        ),

        if (_effectiveViewMode == LibraryViewMode.card)
          Expanded(
            child: NotificationListener<ScrollStartNotification>(
              onNotification: (_) {
                LyraContextMenuCoordinator.hideActive();
                return false;
              },
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final double width = constraints.maxWidth;
                  int crossAxisCount = 1;
                  if (width > 1200) {
                    crossAxisCount = 4;
                  } else if (width > 900) {
                    crossAxisCount = 3;
                  } else if (width > 560) {
                    crossAxisCount = 2;
                  }

                  final cardHeight = math.max(216.0, 216.0 * textScale);

                  return GridView.builder(
                    key: const Key('works_card_grid'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: LyraSpacing.xl,
                      vertical: LyraSpacing.sm,
                    ),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: crossAxisCount,
                      crossAxisSpacing: LyraSpacing.lg,
                      mainAxisSpacing: LyraSpacing.lg,
                      mainAxisExtent: cardHeight,
                    ),
                    itemCount: widget.works.length,
                    itemBuilder: (context, index) {
                      final work = widget.works[index];
                      return _WorkCard(
                        key: ValueKey('work_card_${work.id}'),
                        work: work,
                        musicService: widget.musicService,
                        onTap: () => widget.onWorkSelected?.call(work),
                        onManageTags: widget.onManageTags != null
                            ? () => widget.onManageTags!(work)
                            : null,
                        onManageArtwork: widget.onManageArtwork != null
                            ? () => widget.onManageArtwork!(work)
                            : null,
                        onRename: widget.onRenameWork != null
                            ? () => widget.onRenameWork!(work)
                            : null,
                        onDelete: widget.onDeleteWork != null
                            ? () => widget.onDeleteWork!(work)
                            : null,
                        tokens: tokens,
                      );
                    },
                  );
                },
              ),
            ),
          )
        else
          // Table Header and Virtual Rows rendered via LyraTable.builder
          Expanded(
            child: LyraTable.builder(
              header: DraggableColumnsOverlay(
                key: const Key('works_table_header_context_menu'),
                controller: _columnsOverlayController,
                positionNotifier: _columnsPositionNotifier,
                estimatedCardHeight: 60.0 + _effectiveColumnOrder.length * 36.0,
                onReset: _resetColumns,
                cardKey: const Key('works_columns_window'),
                headerKey: const Key('works_columns_window_header'),
                resetKey: const Key('works_columns_reset_button'),
                closeKey: const Key('works_columns_close_button'),
                tokens: tokens,
                content: ReorderableListView.builder(
                  shrinkWrap: true,
                  physics: const ClampingScrollPhysics(),
                  buildDefaultDragHandles: false,
                  proxyDecorator: (child, index, animation) =>
                      _proxyDecorator(child, index, animation, tokens),
                  itemCount: _effectiveColumnOrder.length,
                  onReorder: _onReorder,
                  itemBuilder: (context, index) {
                    final col = _effectiveColumnOrder[index];
                    final isVisible = _effectiveVisibleColumns.contains(col);
                    final canToggle =
                        !col.isMandatory &&
                        (!isVisible || _effectiveVisibleColumns.length > 1);
                    return _WorkColumnMenuItem(
                      key: Key('work_col_menu_${col.name}'),
                      index: index,
                      col: col,
                      isVisible: isVisible,
                      canToggle: canToggle,
                      tokens: tokens,
                      onToggle: () => _toggleColumn(col),
                    );
                  },
                ),
                child: _effectiveShowHeader
                    ? Container(
                        key: const Key('works_table_header'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: LyraSpacing.xl,
                          vertical: LyraSpacing.sm,
                        ),
                        decoration: BoxDecoration(
                          color: tokens.background,
                          border: Border(
                            bottom: BorderSide(
                              color: tokens.border,
                              width: 1.0,
                            ),
                          ),
                        ),
                        child: Row(
                          children: [
                            for (final col in _effectiveColumnOrder)
                              if (_effectiveVisibleColumns.contains(col))
                                _buildHeaderCell(col, tokens),
                          ],
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              itemCount: widget.works.length,
              itemExtent: 60.0 * textScale,
              itemBuilder: (context, index) {
                final work = widget.works[index];
                return _WorkRow(
                  index: index + 1,
                  work: work,
                  musicService: widget.musicService,
                  columnOrder: _effectiveColumnOrder,
                  visibleColumns: _effectiveVisibleColumns,
                  onTap: () => widget.onWorkSelected?.call(work),
                  onManageTags: widget.onManageTags != null
                      ? () => widget.onManageTags!(work)
                      : null,
                  onManageArtwork: widget.onManageArtwork != null
                      ? () => widget.onManageArtwork!(work)
                      : null,
                  onRename: widget.onRenameWork != null
                      ? () => widget.onRenameWork!(work)
                      : null,
                  onDelete: widget.onDeleteWork != null
                      ? () => widget.onDeleteWork!(work)
                      : null,
                  tokens: tokens,
                );
              },
            ),
          ),
      ],
    );
  }
}

class _WorkColumnMenuItem extends StatefulWidget {
  final int index;
  final WorkColumn col;
  final bool isVisible;
  final bool canToggle;
  final LyraThemeTokens tokens;
  final VoidCallback onToggle;

  const _WorkColumnMenuItem({
    super.key,
    required this.index,
    required this.col,
    required this.isVisible,
    this.canToggle = true,
    required this.tokens,
    required this.onToggle,
  });

  @override
  State<_WorkColumnMenuItem> createState() => _WorkColumnMenuItemState();
}

class _WorkColumnMenuItemState extends State<_WorkColumnMenuItem> {
  bool _isHovered = false;
  late bool _isChecked;

  @override
  void initState() {
    super.initState();
    _isChecked = widget.isVisible;
  }

  @override
  void didUpdateWidget(covariant _WorkColumnMenuItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_isChecked != widget.isVisible) {
      _isChecked = widget.isVisible;
    }
  }

  void _handleToggle() {
    if (!widget.canToggle) return;
    setState(() {
      _isChecked = !_isChecked;
    });
    widget.onToggle();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final col = widget.col;

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      cursor: widget.canToggle
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      child: Container(
        height: 36.0,
        padding: const EdgeInsets.symmetric(horizontal: 4.0),
        decoration: BoxDecoration(
          color: _isHovered ? tokens.secondary.withValues(alpha: 0.5) : null,
          borderRadius: BorderRadius.circular(6.0),
        ),
        child: Row(
          children: [
            ReorderableDragStartListener(
              index: widget.index,
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4.0,
                    vertical: 8.0,
                  ),
                  child: Icon(
                    LucideIcons.gripVertical,
                    size: 14.0,
                    color: tokens.textMuted,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4.0),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.canToggle ? _handleToggle : null,
                child: Row(
                  children: [
                    IgnorePointer(
                      child: LyraCheckbox(
                        key: Key('work_col_checkbox_${col.name}'),
                        value: _isChecked,
                        enabled: widget.canToggle,
                      ),
                    ),
                    const SizedBox(width: 8.0),
                    Expanded(
                      child: Text(
                        col.label,
                        style: LyraTypography.small(tokens).copyWith(
                          color: col.isMandatory
                              ? tokens.textMuted
                              : tokens.text,
                          fontWeight: FontWeight.w500,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (col.isMandatory) ...[
                      const SizedBox(width: 4.0),
                      Icon(
                        LucideIcons.lock,
                        size: 12.0,
                        color: tokens.textMuted,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WorkRow extends StatefulWidget {
  final int index;
  final Work work;
  final MusicService? musicService;
  final VoidCallback onTap;
  final VoidCallback? onManageTags;
  final VoidCallback? onManageArtwork;
  final VoidCallback? onRename;
  final VoidCallback? onDelete;
  final LyraThemeTokens tokens;
  final List<WorkColumn> columnOrder;
  final Set<WorkColumn> visibleColumns;

  const _WorkRow({
    required this.index,
    required this.work,
    this.musicService,
    required this.onTap,
    this.onManageTags,
    this.onManageArtwork,
    this.onRename,
    this.onDelete,
    required this.tokens,
    required this.columnOrder,
    required this.visibleColumns,
  });

  @override
  State<_WorkRow> createState() => _WorkRowState();
}

class _WorkRowState extends State<_WorkRow> {
  bool _isHovered = false;

  Widget _buildRowCell(
    WorkColumn col,
    LyraThemeTokens tokens,
    String dateText,
  ) {
    switch (col.name) {
      case 'index':
        return SizedBox(
          width: col.width ?? 40.0,
          child: Text(
            '${widget.index}',
            style: LyraTypography.small(
              tokens,
            ).copyWith(color: tokens.textMuted),
          ),
        );
      case 'title':
        return Expanded(
          flex: col.flex ?? 5,
          child: Padding(
            padding: const EdgeInsets.only(right: 16.0),
            child: Row(
              children: [
                Container(
                  width: 32.0,
                  height: 32.0,
                  decoration: BoxDecoration(
                    color: tokens.secondary,
                    borderRadius: LyraRadius.smRadius,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: LyraCoverMosaic(
                    entityKey: widget.work.id.isNotEmpty
                        ? 'work:${widget.work.id}'
                        : null,
                    loader:
                        widget.musicService != null && widget.work.id.isNotEmpty
                        ? () => widget.musicService!.getCollectionCoverTiles(
                            widget.work.id,
                          )
                        : null,
                    revisionListenable: widget.musicService?.coverRevision,
                    width: 32.0,
                    height: 32.0,
                    minTileExtent: 14.0,
                    borderRadius: LyraRadius.smRadius,
                    fallback: Center(
                      child: Icon(
                        LucideIcons.layers,
                        size: 16.0,
                        color: tokens.primary,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: LyraSpacing.sm),
                Expanded(
                  child: Text(
                    widget.work.title,
                    style: LyraTypography.p(
                      tokens,
                    ).copyWith(fontWeight: FontWeight.w500),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        );
      case 'composer':
        return Expanded(
          flex: col.flex ?? 4,
          child: Padding(
            padding: const EdgeInsets.only(right: 16.0),
            child: Text(
              widget.work.composer ?? '-',
              style: LyraTypography.small(
                tokens,
              ).copyWith(color: tokens.textMuted),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        );
      case 'lyricist':
        return Expanded(
          flex: col.flex ?? 3,
          child: Padding(
            padding: const EdgeInsets.only(right: 16.0),
            child: Text(
              widget.work.lyricist ?? '-',
              style: LyraTypography.small(
                tokens,
              ).copyWith(color: tokens.textMuted),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        );
      case 'movement':
        return Expanded(
          flex: col.flex ?? 3,
          child: Padding(
            padding: const EdgeInsets.only(right: 16.0),
            child: Text(
              widget.work.movement ?? '-',
              style: LyraTypography.small(
                tokens,
              ).copyWith(color: tokens.textMuted),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        );
      case 'date':
        return Expanded(
          flex: col.flex ?? 3,
          child: Padding(
            padding: const EdgeInsets.only(right: 16.0),
            child: Text(
              dateText,
              style: LyraTypography.small(
                tokens,
              ).copyWith(color: tokens.textMuted),
            ),
          ),
        );
      case 'iswc':
        return Expanded(
          flex: col.flex ?? 3,
          child: Padding(
            padding: const EdgeInsets.only(right: 16.0),
            child: widget.work.iswc != null
                ? Align(
                    alignment: Alignment.centerLeft,
                    child: LyraBadge.outline(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6.0,
                        vertical: 2.0,
                      ),
                      child: Text(
                        widget.work.iswc!,
                        style: LyraTypography.mono(tokens, fontSize: 10.0),
                      ),
                    ),
                  )
                : Text(
                    '-',
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(color: tokens.textMuted),
                  ),
          ),
        );
      case 'musicbrainzId':
        return Expanded(
          flex: col.flex ?? 3,
          child: Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(right: 16.0),
              child: Text(
                widget.work.musicbrainzId ?? '-',
                style: LyraTypography.mono(
                  tokens,
                  fontSize: 10.0,
                ).copyWith(color: tokens.textMuted),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        );
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _buildCell(WorkColumn col, LyraThemeTokens tokens, String dateText) =>
      _buildRowCell(col, tokens, dateText);

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final work = widget.work;
    final dateText = work.displayDate;

    return RepaintBoundary(
      child: LyraEntityContextMenu(
        items: [
          if (widget.onManageTags != null)
            ShadContextMenuItem(
              leading: const Icon(LucideIcons.tag, size: 16.0),
              onPressed: widget.onManageTags,
              child: const Text('Manage Tags...'),
            ),
          if (widget.onManageArtwork != null)
            ShadContextMenuItem(
              leading: const Icon(LucideIcons.image, size: 16.0),
              onPressed: widget.onManageArtwork,
              child: const Text('Edit Cover...'),
            ),
          if (work.id.isNotEmpty)
            ShadContextMenuItem(
              leading: const Icon(LucideIcons.copy, size: 16.0),
              onPressed: () => copyEntityHashToClipboard(
                context,
                value: work.id,
                label: 'Work Hash',
              ),
              child: Text('Copy Hash (${shortEntityHash(work.id)})'),
            ),
          if (widget.onRename != null)
            ShadContextMenuItem(
              leading: const Icon(LucideIcons.pencil, size: 16.0),
              onPressed: widget.onRename,
              child: const Text('Rename...'),
            ),
          if (widget.onDelete != null) ...[
            buildContextMenuDivider(tokens),
            ShadContextMenuItem(
              leading: Icon(
                LucideIcons.trash2,
                size: 16.0,
                color: tokens.destructive,
              ),
              onPressed: widget.onDelete,
              child: Text(
                'Delete...',
                style: TextStyle(color: tokens.destructive),
              ),
            ),
          ],
        ],
        child: MouseRegion(
          onEnter: (_) => setState(() => _isHovered = true),
          onExit: (_) => setState(() => _isHovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: LyraSpacing.xl,
                vertical: LyraSpacing.md,
              ),
              decoration: BoxDecoration(
                color: _isHovered
                    ? tokens.secondary.withValues(alpha: 0.5)
                    : null,
                border: Border(
                  bottom: BorderSide(
                    color: tokens.border.withValues(alpha: 0.4),
                    width: 1.0,
                  ),
                ),
              ),
              child: Row(
                children: [
                  for (final col in widget.columnOrder)
                    if (widget.visibleColumns.contains(col))
                      _buildCell(col, tokens, dateText),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WorkCard extends StatefulWidget {
  final Work work;
  final MusicService? musicService;
  final VoidCallback onTap;
  final VoidCallback? onManageTags;
  final VoidCallback? onManageArtwork;
  final VoidCallback? onRename;
  final VoidCallback? onDelete;
  final LyraThemeTokens tokens;

  const _WorkCard({
    super.key,
    required this.work,
    this.musicService,
    required this.onTap,
    this.onManageTags,
    this.onManageArtwork,
    this.onRename,
    this.onDelete,
    required this.tokens,
  });

  @override
  State<_WorkCard> createState() => _WorkCardState();
}

class _WorkCardState extends State<_WorkCard> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final work = widget.work;
    final dateText = work.displayDate;
    final subtitleParts = <String>[
      if (work.composer != null && work.composer!.trim().isNotEmpty)
        work.composer!
      else if (work.lyricist != null && work.lyricist!.trim().isNotEmpty)
        work.lyricist!,
      if (work.movement != null && work.movement!.trim().isNotEmpty)
        work.movement!,
    ];

    return RepaintBoundary(
      child: LyraEntityContextMenu(
        items: [
          if (widget.onManageTags != null)
            ShadContextMenuItem(
              leading: const Icon(LucideIcons.tag, size: 16.0),
              onPressed: widget.onManageTags,
              child: const Text('Manage Tags...'),
            ),
          if (widget.onManageArtwork != null)
            ShadContextMenuItem(
              leading: const Icon(LucideIcons.image, size: 16.0),
              onPressed: widget.onManageArtwork,
              child: const Text('Edit Cover...'),
            ),
          if (work.id.isNotEmpty)
            ShadContextMenuItem(
              leading: const Icon(LucideIcons.copy, size: 16.0),
              onPressed: () => copyEntityHashToClipboard(
                context,
                value: work.id,
                label: 'Work Hash',
              ),
              child: Text('Copy Hash (${shortEntityHash(work.id)})'),
            ),
          if (widget.onRename != null)
            ShadContextMenuItem(
              leading: const Icon(LucideIcons.pencil, size: 16.0),
              onPressed: widget.onRename,
              child: const Text('Rename...'),
            ),
          if (widget.onDelete != null) ...[
            buildContextMenuDivider(tokens),
            ShadContextMenuItem(
              leading: Icon(
                LucideIcons.trash2,
                size: 16.0,
                color: tokens.destructive,
              ),
              onPressed: widget.onDelete,
              child: Text(
                'Delete...',
                style: TextStyle(color: tokens.destructive),
              ),
            ),
          ],
        ],
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _isHovered = true),
          onExit: (_) => setState(() => _isHovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: Builder(
              builder: (context) {
                final perf =
                    LyraDesignSystemScope.maybeOf(context)?.performance ??
                    const LyraPerformanceConfig.high();
                final systemDisable =
                    MediaQuery.maybeDisableAnimationsOf(context) ?? false;
                final enableHoverScale =
                    perf.hoverAnimationsEnabled && !systemDisable;

                final card = LyraCard(
                  padding: const EdgeInsets.all(LyraSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Container(
                          width: double.infinity,
                          decoration: BoxDecoration(
                            color: tokens.secondary,
                            borderRadius: LyraRadius.mdRadius,
                            border: Border.all(
                              color: tokens.borderSubtle,
                              width: 1.0,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: LyraCoverMosaic(
                            entityKey: work.id.isNotEmpty
                                ? 'work:${work.id}'
                                : null,
                            loader:
                                widget.musicService != null &&
                                    work.id.isNotEmpty
                                ? () => widget.musicService!
                                      .getCollectionCoverTiles(work.id)
                                : null,
                            revisionListenable:
                                widget.musicService?.coverRevision,
                            fallback: Center(
                              child: Icon(
                                LucideIcons.layers,
                                size: 32.0,
                                color: tokens.primary,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: LyraSpacing.sm),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              work.title,
                              style: LyraTypography.h4(tokens),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (work.iswc != null &&
                              work.iswc!.trim().isNotEmpty) ...[
                            const SizedBox(width: LyraSpacing.xs),
                            LyraBadge.outline(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6.0,
                                vertical: 2.0,
                              ),
                              child: Text(
                                work.iswc!,
                                style: LyraTypography.mono(
                                  tokens,
                                  fontSize: 10.0,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ] else if (dateText != '-') ...[
                            const SizedBox(width: LyraSpacing.xs),
                            Text(
                              dateText,
                              style: LyraTypography.small(tokens).copyWith(
                                color: tokens.textMuted,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2.0),
                      Text(
                        subtitleParts.isNotEmpty
                            ? subtitleParts.join(' · ')
                            : 'Musical Composition',
                        style: LyraTypography.small(
                          tokens,
                        ).copyWith(color: tokens.textMuted),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (work.iswc != null &&
                          work.iswc!.trim().isNotEmpty &&
                          dateText != '-') ...[
                        const SizedBox(height: 2.0),
                        Text(
                          dateText,
                          style: LyraTypography.small(tokens).copyWith(
                            color: tokens.textMuted,
                            fontSize: 11.0,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ),
                );

                if (!enableHoverScale) {
                  return card;
                }
                return AnimatedScale(
                  scale: _isHovered ? 1.02 : 1.0,
                  duration: perf.duration(
                    const Duration(milliseconds: 150),
                    systemDisableAnimations: systemDisable,
                  ),
                  child: card,
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
