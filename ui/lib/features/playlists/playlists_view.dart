// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/material.dart' show ReorderableListView;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../design_system/contracts/lyra_contracts.dart';
import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_badge.dart';
import '../../design_system/widgets/lyra_button.dart';
import '../../design_system/widgets/lyra_card.dart';
import '../../widgets/draggable_columns_overlay.dart';
import '../../widgets/lyra_cover_mosaic.dart';
import '../common/batch_action_toolbar.dart';
import '../common/context_menu_coordinator.dart';
import '../common/entity_context_menu.dart';
import '../common/library_view_mode_toggle.dart';
import '../models/playlist.dart';
import '../services/music_service.dart';
import '../settings/services/preferences_service.dart';

/// Columns available in the Playlists list view.
class PlaylistColumn {
  final String name;
  final String headerLabel;
  final String label;
  final double? width;
  final int? flex;
  final bool isMandatory;
  final bool defaultVisible;
  final bool alignRight;

  const PlaylistColumn._({
    required this.name,
    required this.headerLabel,
    required this.label,
    this.width,
    this.flex,
    this.isMandatory = false,
    this.defaultVisible = true,
    this.alignRight = false,
  });

  static const PlaylistColumn icon = PlaylistColumn._(
    name: 'icon',
    headerLabel: '',
    label: 'Icon',
    width: 52.0,
  );

  static const PlaylistColumn title = PlaylistColumn._(
    name: 'title',
    headerLabel: 'Playlist',
    label: 'Playlist Title',
    flex: 5,
    isMandatory: true,
  );

  static const PlaylistColumn description = PlaylistColumn._(
    name: 'description',
    headerLabel: 'Description',
    label: 'Description',
    flex: 4,
  );

  static const PlaylistColumn tracks = PlaylistColumn._(
    name: 'tracks',
    headerLabel: 'Tracks',
    label: 'Tracks',
    width: 72.0,
    alignRight: true,
  );

  static const PlaylistColumn updatedAt = PlaylistColumn._(
    name: 'updatedAt',
    headerLabel: 'Updated',
    label: 'Last Updated',
    width: 108.0,
    defaultVisible: false,
    alignRight: true,
  );

  static const PlaylistColumn createdAt = PlaylistColumn._(
    name: 'createdAt',
    headerLabel: 'Created',
    label: 'Date Created',
    width: 108.0,
    defaultVisible: false,
    alignRight: true,
  );

  static const List<PlaylistColumn> values = [
    icon,
    title,
    description,
    tracks,
    updatedAt,
    createdAt,
  ];

  static final Set<PlaylistColumn> defaultVisibleColumns = {
    icon,
    title,
    description,
    tracks,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PlaylistColumn &&
          runtimeType == other.runtimeType &&
          name == other.name;

  @override
  int get hashCode => name.hashCode;

  @override
  String toString() => 'PlaylistColumn.$name';
}

/// Responsive grid view of curated and user playlists with multi-selection support.
class PlaylistsView extends StatefulWidget {
  final List<Playlist> playlists;
  final MusicService? musicService;
  final ValueChanged<Playlist>? onPlaylistSelected;
  final VoidCallback? onNewPlaylist;
  final ValueChanged<List<Playlist>>? onBatchPlayNext;
  final ValueChanged<List<Playlist>>? onBatchAddToQueue;
  final ValueChanged<List<Playlist>>? onBatchDelete;
  final ValueChanged<List<Playlist>>? onBatchAddTag;
  final ValueChanged<Playlist>? onPlayNextPlaylist;
  final ValueChanged<Playlist>? onAddToQueuePlaylist;
  final ValueChanged<Playlist>? onManageTags;
  final ValueChanged<Playlist>? onManageArtwork;
  final ValueChanged<Playlist>? onEditPlaylist;
  final ValueChanged<Playlist>? onDeletePlaylist;
  final LibraryViewMode? viewMode;
  final ValueChanged<LibraryViewMode>? onViewModeChanged;
  final bool? showHeader;
  final PreferencesService? preferencesService;

  const PlaylistsView({
    super.key,
    required this.playlists,
    this.musicService,
    this.onPlaylistSelected,
    this.onNewPlaylist,
    this.onBatchPlayNext,
    this.onBatchAddToQueue,
    this.onBatchDelete,
    this.onBatchAddTag,
    this.onPlayNextPlaylist,
    this.onAddToQueuePlaylist,
    this.onManageTags,
    this.onManageArtwork,
    this.onEditPlaylist,
    this.onDeletePlaylist,
    this.viewMode,
    this.onViewModeChanged,
    this.showHeader,
    this.preferencesService,
  });

  @override
  State<PlaylistsView> createState() => _PlaylistsViewState();
}

class _PlaylistsViewState extends State<PlaylistsView> {
  final Set<String> _selectedPlaylistIds = {};
  String? _selectionAnchorId;
  bool _isModifierSelectionActive = false;
  late LibraryViewMode _localViewMode;
  late bool _localShowHeader;
  late List<PlaylistColumn> _columnOrder;
  late Set<PlaylistColumn> _visibleColumns;
  late final OverlayPortalController _columnsOverlayController;
  late final ValueNotifier<Offset> _columnsPositionNotifier;

  LibraryViewMode get _effectiveViewMode => widget.viewMode ?? _localViewMode;
  bool get _effectiveShowHeader => widget.showHeader ?? _localShowHeader;

  bool get _hasSelection => _selectedPlaylistIds.isNotEmpty;

  void _clearSelection() {
    _selectedPlaylistIds.clear();
    _selectionAnchorId = null;
    _isModifierSelectionActive = false;
  }

  static List<PlaylistColumn> _normalizeColumnOrder(List<String>? saved) {
    if (saved == null || saved.isEmpty) {
      return List<PlaylistColumn>.from(PlaylistColumn.values);
    }
    final byName = {for (final c in PlaylistColumn.values) c.name: c};
    final result = <PlaylistColumn>[];
    for (final name in saved) {
      final col = byName[name];
      if (col != null && !result.contains(col)) {
        result.add(col);
      }
    }
    for (final col in PlaylistColumn.values) {
      if (!result.contains(col)) {
        result.add(col);
      }
    }
    return result;
  }

  static Set<PlaylistColumn> _normalizeVisibleColumns(Set<String>? saved) {
    if (saved == null || saved.isEmpty) {
      return Set<PlaylistColumn>.from(PlaylistColumn.defaultVisibleColumns);
    }
    final byName = {for (final c in PlaylistColumn.values) c.name: c};
    final result = <PlaylistColumn>{
      for (final name in saved)
        if (byName[name] != null) byName[name]!,
    };
    if (result.isEmpty) {
      result.addAll(PlaylistColumn.defaultVisibleColumns);
    }
    for (final col in PlaylistColumn.values) {
      if (col.isMandatory) {
        result.add(col);
      }
    }
    return result;
  }

  void _syncColumnsFromPreferences() {
    final prefs = widget.preferencesService;
    if (prefs == null) return;
    _columnOrder = _normalizeColumnOrder(prefs.getPlaylistListColumnOrder());
    _visibleColumns = _normalizeVisibleColumns(
      prefs.getPlaylistListVisibleColumns(),
    );
  }

  void _toggleColumn(PlaylistColumn column) {
    if (column.isMandatory) return;
    final next = Set<PlaylistColumn>.from(_visibleColumns);
    if (next.contains(column)) {
      if (next.length > 1) {
        next.remove(column);
      } else {
        return;
      }
    } else {
      next.add(column);
    }
    setState(() {
      _visibleColumns = next;
    });
    widget.preferencesService?.setPlaylistListVisibleColumns(
      next.map((c) => c.name).toSet(),
    );
  }

  void _onReorderColumn(int oldIndex, int newIndex) {
    if (newIndex > oldIndex) {
      newIndex -= 1;
    }
    final next = List<PlaylistColumn>.from(_columnOrder);
    final moved = next.removeAt(oldIndex);
    next.insert(newIndex, moved);
    setState(() {
      _columnOrder = next;
    });
    widget.preferencesService?.setPlaylistListColumnOrder(
      next.map((c) => c.name).toList(),
    );
  }

  void _resetColumns() {
    final defaultOrder = List<PlaylistColumn>.from(PlaylistColumn.values);
    final defaultVisible = Set<PlaylistColumn>.from(
      PlaylistColumn.defaultVisibleColumns,
    );
    setState(() {
      _columnOrder = defaultOrder;
      _visibleColumns = defaultVisible;
    });
    widget.preferencesService?.setPlaylistListColumnOrder(
      defaultOrder.map((c) => c.name).toList(),
    );
    widget.preferencesService?.setPlaylistListVisibleColumns(
      defaultVisible.map((c) => c.name).toSet(),
    );
  }

  void _onPreferencesChanged() {
    if (!mounted) return;
    setState(() {
      if (widget.viewMode == null && widget.preferencesService != null) {
        _localViewMode = widget.preferencesService!.playlistsViewMode;
      }
      if (widget.showHeader == null && widget.preferencesService != null) {
        _localShowHeader = widget.preferencesService!.showPlaylistsHeader;
      }
      _syncColumnsFromPreferences();
    });
    if ((_effectiveViewMode == LibraryViewMode.card ||
            widget.playlists.isEmpty) &&
        _columnsOverlayController.isShowing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            (_effectiveViewMode == LibraryViewMode.card ||
                widget.playlists.isEmpty) &&
            _columnsOverlayController.isShowing) {
          _columnsOverlayController.hide();
        }
      });
    }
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
      widget.preferencesService?.setPlaylistsViewMode(mode);
    }
  }

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
    widget.preferencesService?.addListener(_onPreferencesChanged);
    _columnsOverlayController = OverlayPortalController();
    _columnsPositionNotifier = ValueNotifier<Offset>(Offset.zero);
    _localViewMode =
        widget.viewMode ??
        widget.preferencesService?.playlistsViewMode ??
        LibraryViewMode.card;
    _localShowHeader =
        widget.showHeader ??
        widget.preferencesService?.showPlaylistsHeader ??
        true;
    _columnOrder = _normalizeColumnOrder(
      widget.preferencesService?.getPlaylistListColumnOrder(),
    );
    _visibleColumns = _normalizeVisibleColumns(
      widget.preferencesService?.getPlaylistListVisibleColumns(),
    );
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
  void didUpdateWidget(covariant PlaylistsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.preferencesService != oldWidget.preferencesService) {
      oldWidget.preferencesService?.removeListener(_onPreferencesChanged);
      widget.preferencesService?.addListener(_onPreferencesChanged);
      if (widget.viewMode == null && widget.preferencesService != null) {
        _localViewMode = widget.preferencesService!.playlistsViewMode;
      }
      if (widget.showHeader == null) {
        _localShowHeader =
            widget.preferencesService?.showPlaylistsHeader ?? true;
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
      _localShowHeader = widget.preferencesService?.showPlaylistsHeader ?? true;
    }
    if ((_effectiveViewMode == LibraryViewMode.card ||
            widget.playlists.isEmpty) &&
        _columnsOverlayController.isShowing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            (_effectiveViewMode == LibraryViewMode.card ||
                widget.playlists.isEmpty) &&
            _columnsOverlayController.isShowing) {
          _columnsOverlayController.hide();
        }
      });
    }
    _selectedPlaylistIds.removeWhere(
      (id) => !widget.playlists.any((p) => p.id == id),
    );
    if (_selectionAnchorId != null &&
        !widget.playlists.any((p) => p.id == _selectionAnchorId)) {
      _selectionAnchorId = null;
    }
    if (_selectedPlaylistIds.isEmpty) {
      _isModifierSelectionActive = false;
    }
  }

  @override
  void dispose() {
    widget.preferencesService?.removeListener(_onPreferencesChanged);
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    _columnsPositionNotifier.dispose();
    super.dispose();
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent) {
      return false;
    }
    if (!mounted ||
        !TickerMode.valuesOf(context).enabled ||
        ModalRoute.of(context)?.isCurrent != true) {
      return false;
    }

    final isEditingText =
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<EditableText>() !=
        null;
    if (isEditingText) {
      return false;
    }

    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (_columnsOverlayController.isShowing) {
        _columnsOverlayController.hide();
        return true;
      }
      if (LyraContextMenuCoordinator.hideActive()) {
        return true;
      }
      if (_hasSelection) {
        setState(() {
          _clearSelection();
        });
        return true;
      }
      return false;
    }

    final isControl =
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isLogicalKeyPressed(
          LogicalKeyboardKey.control,
        ) ||
        HardwareKeyboard.instance.isLogicalKeyPressed(
          LogicalKeyboardKey.controlLeft,
        ) ||
        HardwareKeyboard.instance.isLogicalKeyPressed(
          LogicalKeyboardKey.controlRight,
        );

    final isMeta =
        HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isLogicalKeyPressed(
          LogicalKeyboardKey.meta,
        ) ||
        HardwareKeyboard.instance.isLogicalKeyPressed(
          LogicalKeyboardKey.metaLeft,
        ) ||
        HardwareKeyboard.instance.isLogicalKeyPressed(
          LogicalKeyboardKey.metaRight,
        );

    final isControlOrMeta = isControl || isMeta;

    if (isControlOrMeta && event.logicalKey == LogicalKeyboardKey.keyA) {
      if (widget.playlists.isNotEmpty) {
        setState(() {
          _selectedPlaylistIds.clear();
          _selectedPlaylistIds.addAll(widget.playlists.map((p) => p.id));
          _selectionAnchorId ??= widget.playlists.first.id;
          _isModifierSelectionActive = true;
        });
        return true;
      }
    }

    return false;
  }

  void _handlePlaylistTap(Playlist playlist) {
    final isShift =
        HardwareKeyboard.instance.isShiftPressed ||
        HardwareKeyboard.instance.isLogicalKeyPressed(
          LogicalKeyboardKey.shift,
        ) ||
        HardwareKeyboard.instance.isLogicalKeyPressed(
          LogicalKeyboardKey.shiftLeft,
        ) ||
        HardwareKeyboard.instance.isLogicalKeyPressed(
          LogicalKeyboardKey.shiftRight,
        );

    final isControl =
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isLogicalKeyPressed(
          LogicalKeyboardKey.control,
        ) ||
        HardwareKeyboard.instance.isLogicalKeyPressed(
          LogicalKeyboardKey.controlLeft,
        ) ||
        HardwareKeyboard.instance.isLogicalKeyPressed(
          LogicalKeyboardKey.controlRight,
        );

    final isMeta =
        HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isLogicalKeyPressed(
          LogicalKeyboardKey.meta,
        ) ||
        HardwareKeyboard.instance.isLogicalKeyPressed(
          LogicalKeyboardKey.metaLeft,
        ) ||
        HardwareKeyboard.instance.isLogicalKeyPressed(
          LogicalKeyboardKey.metaRight,
        );

    final isControlOrMeta = isControl || isMeta;

    if (isShift) {
      final clickedIndex = widget.playlists.indexWhere(
        (p) => p.id == playlist.id,
      );
      if (clickedIndex != -1) {
        int anchorIndex = -1;
        if (_selectionAnchorId != null) {
          anchorIndex = widget.playlists.indexWhere(
            (p) => p.id == _selectionAnchorId,
          );
        }
        if (anchorIndex == -1) {
          anchorIndex = 0;
          _selectionAnchorId = widget.playlists.isNotEmpty
              ? widget.playlists[0].id
              : playlist.id;
        }
        final start = math.min(anchorIndex, clickedIndex);
        final end = math.max(anchorIndex, clickedIndex);
        setState(() {
          _selectedPlaylistIds.clear();
          for (int i = start; i <= end; i++) {
            _selectedPlaylistIds.add(widget.playlists[i].id);
          }
          _isModifierSelectionActive = true;
        });
      }
      return;
    }

    if (isControlOrMeta) {
      setState(() {
        if (_selectedPlaylistIds.contains(playlist.id)) {
          _selectedPlaylistIds.remove(playlist.id);
        } else {
          _selectedPlaylistIds.add(playlist.id);
        }
        _selectionAnchorId = playlist.id;
        _isModifierSelectionActive = true;
      });
      return;
    }

    // Normal Click: Single select and invoke widget.onPlaylistSelected
    setState(() {
      _selectedPlaylistIds.clear();
      _selectedPlaylistIds.add(playlist.id);
      _selectionAnchorId = playlist.id;
      _isModifierSelectionActive = false;
    });

    widget.onPlaylistSelected?.call(playlist);
  }

  double _requiredPlaylistTableWidth(
    List<PlaylistColumn> orderedVisible,
    double textScale,
  ) {
    var width =
        LyraSpacing.xl * 2 +
        (orderedVisible.length > 1 ? (orderedVisible.length - 1) * 12.0 : 0.0);
    for (final col in orderedVisible) {
      if (col.width != null) {
        width += col == PlaylistColumn.icon
            ? col.width!
            : col.width! * textScale;
      } else {
        width += (col.flex ?? 1) * 32.0 * textScale;
      }
    }
    return width;
  }

  Widget _buildPlaylistHeaderCell(
    PlaylistColumn col,
    TextStyle headerStyle,
    double textScale,
  ) {
    final Widget content = col == PlaylistColumn.icon
        ? const SizedBox.shrink()
        : Align(
            alignment: col.alignRight
                ? Alignment.centerRight
                : Alignment.centerLeft,
            child: Text(
              col.headerLabel,
              style: headerStyle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          );
    if (col.width != null) {
      final w = col == PlaylistColumn.icon
          ? col.width!
          : col.width! * textScale;
      return SizedBox(width: w, child: content);
    }
    return Expanded(flex: col.flex ?? 1, child: content);
  }

  Widget _buildPlaylistListView(LyraThemeTokens tokens) {
    final textScale = MediaQuery.textScalerOf(
      context,
    ).scale(1.0).clamp(1.0, 1.5);
    final headerStyle = LyraTypography.small(
      tokens,
    ).copyWith(color: tokens.textMuted, fontWeight: FontWeight.bold);
    final orderedVisible = [
      for (final col in _columnOrder)
        if (_visibleColumns.contains(col)) col,
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final requiredWidth = _requiredPlaylistTableWidth(
          orderedVisible,
          textScale,
        );
        final effectiveWidth = math.max(constraints.maxWidth, requiredWidth);
        final needsHorizontalScroll = requiredWidth > constraints.maxWidth;

        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: needsHorizontalScroll
              ? const ClampingScrollPhysics()
              : const NeverScrollableScrollPhysics(),
          child: SizedBox(
            width: effectiveWidth,
            height: constraints.maxHeight,
            child: Column(
              children: [
                DraggableColumnsOverlay(
                  key: const Key('playlists_table_header_context_menu'),
                  controller: _columnsOverlayController,
                  positionNotifier: _columnsPositionNotifier,
                  estimatedCardHeight: 60.0 + _columnOrder.length * 36.0,
                  onReset: _resetColumns,
                  cardKey: const Key('playlists_columns_window'),
                  headerKey: const Key('playlists_columns_window_header'),
                  resetKey: const Key('playlists_columns_reset_button'),
                  closeKey: const Key('playlists_columns_close_button'),
                  tokens: tokens,
                  content: ReorderableListView.builder(
                    shrinkWrap: true,
                    physics: const ClampingScrollPhysics(),
                    buildDefaultDragHandles: false,
                    proxyDecorator: (child, index, animation) =>
                        DraggableColumnsOverlay.proxyDecorator(
                          child,
                          index,
                          animation,
                          tokens,
                        ),
                    itemCount: _columnOrder.length,
                    onReorder: _onReorderColumn,
                    itemBuilder: (context, index) {
                      final col = _columnOrder[index];
                      final isVisible = _visibleColumns.contains(col);
                      final canToggle =
                          !col.isMandatory &&
                          (!isVisible || _visibleColumns.length > 1);
                      return DraggableColumnMenuItem(
                        key: Key('playlist_col_menu_${col.name}'),
                        checkboxKey: Key('playlist_col_checkbox_${col.name}'),
                        index: index,
                        label: col.label,
                        isVisible: isVisible,
                        canToggle: canToggle,
                        isMandatory: col.isMandatory,
                        tokens: tokens,
                        onToggle: () => _toggleColumn(col),
                      );
                    },
                  ),
                  child: _effectiveShowHeader
                      ? Container(
                          key: const Key('playlists_table_header'),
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
                              for (
                                int i = 0;
                                i < orderedVisible.length;
                                i++
                              ) ...[
                                if (i > 0) const SizedBox(width: 12.0),
                                _buildPlaylistHeaderCell(
                                  orderedVisible[i],
                                  headerStyle,
                                  textScale,
                                ),
                              ],
                            ],
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                Expanded(
                  child: NotificationListener<ScrollStartNotification>(
                    onNotification: (_) {
                      LyraContextMenuCoordinator.hideActive();
                      return false;
                    },
                    child: ListView.builder(
                      key: const Key('playlists_list_view'),
                      padding: const EdgeInsets.symmetric(
                        vertical: LyraSpacing.xs,
                      ),
                      itemCount: widget.playlists.length,
                      itemExtent: 64.0 * textScale,
                      itemBuilder: (context, index) {
                        final playlist = widget.playlists[index];
                        final isSelected = _selectedPlaylistIds.contains(
                          playlist.id,
                        );
                        return _PlaylistListRow(
                          key: ValueKey('playlist_row_${playlist.id}'),
                          playlist: playlist,
                          musicService: widget.musicService,
                          isSelected: isSelected,
                          orderedVisibleColumns: orderedVisible,
                          textScale: textScale,
                          onTap: () => _handlePlaylistTap(playlist),
                          onPlayNext: widget.onPlayNextPlaylist != null
                              ? () => widget.onPlayNextPlaylist!(playlist)
                              : null,
                          onAddToQueue: widget.onAddToQueuePlaylist != null
                              ? () => widget.onAddToQueuePlaylist!(playlist)
                              : null,
                          onManageTags: widget.onManageTags != null
                              ? () => widget.onManageTags!(playlist)
                              : null,
                          onManageArtwork: widget.onManageArtwork != null
                              ? () => widget.onManageArtwork!(playlist)
                              : null,
                          onEdit: widget.onEditPlaylist != null
                              ? () => widget.onEditPlaylist!(playlist)
                              : null,
                          onDelete: widget.onDeletePlaylist != null
                              ? () => widget.onDeletePlaylist!(playlist)
                              : null,
                          tokens: tokens,
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildBatchActionToolbar(
    List<Playlist> selectedPlaylists,
    LyraThemeTokens tokens,
  ) {
    return BatchActionToolbar(
      selectedCount: selectedPlaylists.length,
      onClearSelection: () {
        setState(() {
          _clearSelection();
        });
      },
      onPlayNext: widget.onBatchPlayNext != null
          ? () => widget.onBatchPlayNext!(selectedPlaylists)
          : null,
      onAddToQueue: widget.onBatchAddToQueue != null
          ? () => widget.onBatchAddToQueue!(selectedPlaylists)
          : null,
      showAddToPlaylist: false,
      onDelete: widget.onBatchDelete != null
          ? () => widget.onBatchDelete!(selectedPlaylists)
          : null,
      onAddTag: widget.onBatchAddTag != null
          ? () => widget.onBatchAddTag!(selectedPlaylists)
          : null,
      tokens: tokens,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;

    if (widget.playlists.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(LucideIcons.listPlus, size: 48.0, color: tokens.textMuted),
            const SizedBox(height: LyraSpacing.md),
            Text('No playlists created yet', style: LyraTypography.h3(tokens)),
            const SizedBox(height: LyraSpacing.xs),
            Text(
              'Create a playlist to organize your favorite master tracks.',
              style: LyraTypography.muted(tokens),
            ),
            const SizedBox(height: LyraSpacing.lg),
            if (widget.onNewPlaylist != null)
              LyraButton(
                onPressed: widget.onNewPlaylist,
                leading: const Icon(LucideIcons.plus, size: 16.0),
                child: const Text('Create Playlist'),
              ),
          ],
        ),
      );
    }

    final showBatchToolbar =
        _selectedPlaylistIds.isNotEmpty &&
        (_isModifierSelectionActive || _selectedPlaylistIds.length > 1);

    final selectedPlaylists = widget.playlists
        .where((p) => _selectedPlaylistIds.contains(p.id))
        .toList();

    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            GestureDetector(
              key: const Key('playlists_view_header'),
              behavior: HitTestBehavior.opaque,
              onSecondaryTapDown:
                  _effectiveViewMode == LibraryViewMode.list &&
                      widget.playlists.isNotEmpty
                  ? (details) => DraggableColumnsOverlay.showAt(
                      controller: _columnsOverlayController,
                      positionNotifier: _columnsPositionNotifier,
                      globalPosition: details.globalPosition,
                      context: context,
                      estimatedCardHeight: 60.0 + _columnOrder.length * 36.0,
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
                            'Playlists',
                            style: LyraTypography.h2(tokens),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: LyraSpacing.xs),
                          Text(
                            '${widget.playlists.length} curated collections',
                            style: LyraTypography.muted(tokens),
                          ),
                        ],
                      ),
                    ),
                    if (widget.onNewPlaylist != null) ...[
                      const SizedBox(width: LyraSpacing.md),
                      LyraButton(
                        size: LyraButtonSize.sm,
                        onPressed: widget.onNewPlaylist,
                        leading: const Icon(LucideIcons.plus, size: 16.0),
                        child: const Text('New Playlist'),
                      ),
                    ],
                    const SizedBox(width: LyraSpacing.sm),
                    LibraryViewModeToggle(
                      key: const Key('playlists_view_mode_toggle'),
                      mode: _effectiveViewMode,
                      onModeChanged: _handleViewModeChanged,
                      listButtonKey: const Key('playlists_view_mode_list'),
                      cardButtonKey: const Key('playlists_view_mode_card'),
                    ),
                  ],
                ),
              ),
            ),

            // Content (List or Grid)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () {
                  if (_hasSelection) {
                    setState(() {
                      _clearSelection();
                    });
                  }
                },
                child: _effectiveViewMode == LibraryViewMode.list
                    ? _buildPlaylistListView(tokens)
                    : LayoutBuilder(
                        builder: (context, constraints) {
                          final double width = constraints.maxWidth;
                          int crossAxisCount = 2;
                          if (width > 1200) {
                            crossAxisCount = 4;
                          } else if (width > 900) {
                            crossAxisCount = 3;
                          } else if (width > 600) {
                            crossAxisCount = 2;
                          }

                          return GridView.builder(
                            key: const Key('playlists_card_grid'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: LyraSpacing.xl,
                              vertical: LyraSpacing.sm,
                            ),
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: crossAxisCount,
                                  crossAxisSpacing: LyraSpacing.lg,
                                  mainAxisSpacing: LyraSpacing.lg,
                                  childAspectRatio: 1.1,
                                ),
                            itemCount: widget.playlists.length,
                            itemBuilder: (context, index) {
                              final playlist = widget.playlists[index];
                              final isSelected = _selectedPlaylistIds.contains(
                                playlist.id,
                              );
                              return _PlaylistCard(
                                playlist: playlist,
                                musicService: widget.musicService,
                                isSelected: isSelected,
                                onTap: () => _handlePlaylistTap(playlist),
                                onPlayNext: widget.onPlayNextPlaylist != null
                                    ? () => widget.onPlayNextPlaylist!(playlist)
                                    : null,
                                onAddToQueue:
                                    widget.onAddToQueuePlaylist != null
                                    ? () =>
                                          widget.onAddToQueuePlaylist!(playlist)
                                    : null,
                                onManageTags: widget.onManageTags != null
                                    ? () => widget.onManageTags!(playlist)
                                    : null,
                                onManageArtwork: widget.onManageArtwork != null
                                    ? () => widget.onManageArtwork!(playlist)
                                    : null,
                                onEdit: widget.onEditPlaylist != null
                                    ? () => widget.onEditPlaylist!(playlist)
                                    : null,
                                onDelete: widget.onDeletePlaylist != null
                                    ? () => widget.onDeletePlaylist!(playlist)
                                    : null,
                                tokens: tokens,
                              );
                            },
                          );
                        },
                      ),
              ),
            ),
          ],
        ),

        // Floating Batch Action Toolbar
        Positioned(
          left: 0,
          right: 0,
          bottom: 24.0,
          child: Align(
            alignment: Alignment.bottomCenter,
            child: IgnorePointer(
              ignoring: !showBatchToolbar,
              child: AnimatedSlide(
                offset: showBatchToolbar ? Offset.zero : const Offset(0.0, 1.5),
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                child: AnimatedOpacity(
                  opacity: showBatchToolbar ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 150),
                  curve: Curves.easeOut,
                  child: showBatchToolbar
                      ? _buildBatchActionToolbar(selectedPlaylists, tokens)
                      : const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _PlaylistCard extends StatefulWidget {
  final Playlist playlist;
  final MusicService? musicService;
  final VoidCallback onTap;
  final VoidCallback? onPlayNext;
  final VoidCallback? onAddToQueue;
  final VoidCallback? onManageTags;
  final VoidCallback? onManageArtwork;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final LyraThemeTokens tokens;
  final bool isSelected;

  const _PlaylistCard({
    required this.playlist,
    this.musicService,
    required this.onTap,
    this.onPlayNext,
    this.onAddToQueue,
    this.onManageTags,
    this.onManageArtwork,
    this.onEdit,
    this.onDelete,
    required this.tokens,
    this.isSelected = false,
  });

  @override
  State<_PlaylistCard> createState() => _PlaylistCardState();
}

class _PlaylistCardState extends State<_PlaylistCard> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final playlist = widget.playlist;
    final isSelected = widget.isSelected;

    return RepaintBoundary(
      child: LyraEntityContextMenu(
        items: [
          if (widget.onPlayNext != null)
            ShadContextMenuItem(
              leading: const Icon(LucideIcons.listStart, size: 16.0),
              onPressed: widget.onPlayNext,
              child: const Text('Play Next'),
            ),
          if (widget.onAddToQueue != null)
            ShadContextMenuItem(
              leading: const Icon(LucideIcons.listEnd, size: 16.0),
              onPressed: widget.onAddToQueue,
              child: const Text('Add to Queue'),
            ),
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
          if (playlist.id.isNotEmpty)
            ShadContextMenuItem(
              leading: const Icon(LucideIcons.copy, size: 16.0),
              onPressed: () => copyEntityHashToClipboard(
                context,
                value: playlist.id,
                label: 'Playlist Hash',
              ),
              child: Text('Copy Hash (${shortEntityHash(playlist.id)})'),
            ),
          if (widget.onEdit != null)
            ShadContextMenuItem(
              leading: const Icon(LucideIcons.pencil, size: 16.0),
              onPressed: widget.onEdit,
              child: const Text('Edit...'),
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
            child: Builder(
              builder: (context) {
                final perf =
                    LyraDesignSystemScope.maybeOf(context)?.performance ??
                    const LyraPerformanceConfig.high();
                final systemDisable =
                    MediaQuery.maybeDisableAnimationsOf(context) ?? false;
                final enableHoverScale =
                    perf.hoverAnimationsEnabled && !systemDisable;
                return AnimatedScale(
                  scale: enableHoverScale && _isHovered ? 1.02 : 1.0,
                  duration: perf.duration(
                    const Duration(milliseconds: 150),
                    systemDisableAnimations: systemDisable,
                  ),
                  child: LyraCard(
                    padding: const EdgeInsets.all(LyraSpacing.lg),
                    border: isSelected
                        ? Border.all(color: tokens.primary, width: 2.0)
                        : null,
                    backgroundColor: isSelected
                        ? tokens.primary.withValues(alpha: 0.12)
                        : null,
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
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                LyraCoverMosaic(
                                  entityKey: playlist.id.isNotEmpty
                                      ? 'playlist:${playlist.id}'
                                      : null,
                                  loader:
                                      widget.musicService != null &&
                                          playlist.id.isNotEmpty
                                      ? () => widget.musicService!
                                            .getCollectionCoverTiles(
                                              playlist.id,
                                            )
                                      : null,
                                  revisionListenable:
                                      widget.musicService?.coverRevision,
                                  fallback: Center(
                                    child: Icon(
                                      LucideIcons.listMusic,
                                      size: 32.0,
                                      color: tokens.primary,
                                    ),
                                  ),
                                ),
                                if (isSelected)
                                  Positioned(
                                    top: LyraSpacing.sm,
                                    right: LyraSpacing.sm,
                                    child: Container(
                                      padding: const EdgeInsets.all(3.0),
                                      decoration: BoxDecoration(
                                        color: tokens.primary,
                                        shape: BoxShape.circle,
                                      ),
                                      child: Icon(
                                        LucideIcons.check,
                                        size: 12.0,
                                        color: tokens.primaryForeground,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: LyraSpacing.md),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                playlist.displayTitle,
                                style: LyraTypography.h4(tokens),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: LyraSpacing.xs),
                            LyraBadge.secondary(
                              child: Text('${playlist.trackCount} tracks'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2.0),
                        Text(
                          playlist.description ?? 'Curated Playlist',
                          style: LyraTypography.small(
                            tokens,
                          ).copyWith(color: tokens.textMuted),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _PlaylistListRow extends StatefulWidget {
  final Playlist playlist;
  final MusicService? musicService;
  final bool isSelected;
  final List<PlaylistColumn> orderedVisibleColumns;
  final double textScale;
  final VoidCallback onTap;
  final VoidCallback? onPlayNext;
  final VoidCallback? onAddToQueue;
  final VoidCallback? onManageTags;
  final VoidCallback? onManageArtwork;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final LyraThemeTokens tokens;

  const _PlaylistListRow({
    super.key,
    required this.playlist,
    this.musicService,
    required this.isSelected,
    required this.orderedVisibleColumns,
    required this.textScale,
    required this.onTap,
    this.onPlayNext,
    this.onAddToQueue,
    this.onManageTags,
    this.onManageArtwork,
    this.onEdit,
    this.onDelete,
    required this.tokens,
  });

  @override
  State<_PlaylistListRow> createState() => _PlaylistListRowState();
}

class _PlaylistListRowState extends State<_PlaylistListRow> {
  bool _isHovered = false;

  String _formatDate(DateTime? dt) {
    if (dt == null) return '-';
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  Widget _buildCell(PlaylistColumn col, LyraThemeTokens tokens) {
    final playlist = widget.playlist;
    switch (col.name) {
      case 'icon':
        return SizedBox(
          width: col.width ?? 52.0,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Container(
              width: 40.0,
              height: 40.0,
              decoration: BoxDecoration(
                color: tokens.secondary,
                borderRadius: LyraRadius.smRadius,
              ),
              clipBehavior: Clip.antiAlias,
              child: LyraCoverMosaic(
                entityKey: playlist.id.isNotEmpty
                    ? 'playlist:${playlist.id}'
                    : null,
                loader: widget.musicService != null && playlist.id.isNotEmpty
                    ? () => widget.musicService!.getCollectionCoverTiles(
                        playlist.id,
                      )
                    : null,
                revisionListenable: widget.musicService?.coverRevision,
                width: 40.0,
                height: 40.0,
                minTileExtent: 18.0,
                borderRadius: LyraRadius.smRadius,
                fallback: Center(
                  child: Icon(
                    LucideIcons.listMusic,
                    size: 18.0,
                    color: tokens.primary,
                  ),
                ),
              ),
            ),
          ),
        );
      case 'title':
        return Expanded(
          flex: col.flex ?? 5,
          child: Text(
            playlist.displayTitle,
            style: LyraTypography.p(
              tokens,
            ).copyWith(fontWeight: FontWeight.w500),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        );
      case 'description':
        return Expanded(
          flex: col.flex ?? 4,
          child: Text(
            playlist.description != null &&
                    playlist.description!.trim().isNotEmpty
                ? playlist.description!
                : '-',
            style: LyraTypography.small(
              tokens,
            ).copyWith(color: tokens.textMuted),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        );
      case 'tracks':
        return SizedBox(
          width: (col.width ?? 72.0) * widget.textScale,
          child: Align(
            alignment: Alignment.centerRight,
            child: Text(
              '${playlist.trackCount}',
              style: LyraTypography.small(tokens).copyWith(
                color: tokens.textMuted,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        );
      case 'updatedAt':
        return SizedBox(
          width: (col.width ?? 108.0) * widget.textScale,
          child: Align(
            alignment: Alignment.centerRight,
            child: Text(
              _formatDate(playlist.updatedAt),
              style: LyraTypography.small(tokens).copyWith(
                color: tokens.textMuted,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        );
      case 'createdAt':
        return SizedBox(
          width: (col.width ?? 108.0) * widget.textScale,
          child: Align(
            alignment: Alignment.centerRight,
            child: Text(
              _formatDate(playlist.createdAt),
              style: LyraTypography.small(tokens).copyWith(
                color: tokens.textMuted,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        );
      default:
        return const SizedBox.shrink();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final playlist = widget.playlist;
    final isSelected = widget.isSelected;
    final rowBg = isSelected
        ? (_isHovered ? tokens.surfaceElevatedHover : tokens.surfaceElevated)
        : (_isHovered ? tokens.secondary.withValues(alpha: 0.5) : null);

    return RepaintBoundary(
      child: LyraEntityContextMenu(
        items: [
          if (widget.onPlayNext != null)
            ShadContextMenuItem(
              leading: const Icon(LucideIcons.listStart, size: 16.0),
              onPressed: widget.onPlayNext,
              child: const Text('Play Next'),
            ),
          if (widget.onAddToQueue != null)
            ShadContextMenuItem(
              leading: const Icon(LucideIcons.listEnd, size: 16.0),
              onPressed: widget.onAddToQueue,
              child: const Text('Add to Queue'),
            ),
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
          if (playlist.id.isNotEmpty)
            ShadContextMenuItem(
              leading: const Icon(LucideIcons.copy, size: 16.0),
              onPressed: () => copyEntityHashToClipboard(
                context,
                value: playlist.id,
                label: 'Playlist Hash',
              ),
              child: Text('Copy Hash (${shortEntityHash(playlist.id)})'),
            ),
          if (widget.onEdit != null)
            ShadContextMenuItem(
              leading: const Icon(LucideIcons.pencil, size: 16.0),
              onPressed: widget.onEdit,
              child: const Text('Edit...'),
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
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: LyraSpacing.xl,
                vertical: LyraSpacing.sm,
              ),
              decoration: BoxDecoration(
                color: rowBg,
                border: Border(
                  bottom: BorderSide(
                    color: isSelected
                        ? tokens.primary.withValues(alpha: 0.3)
                        : tokens.border.withValues(alpha: 0.4),
                    width: 1.0,
                  ),
                ),
              ),
              child: Row(
                children: [
                  for (
                    int i = 0;
                    i < widget.orderedVisibleColumns.length;
                    i++
                  ) ...[
                    if (i > 0) const SizedBox(width: 12.0),
                    _buildCell(widget.orderedVisibleColumns[i], tokens),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
