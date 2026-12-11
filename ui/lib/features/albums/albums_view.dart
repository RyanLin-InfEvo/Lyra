// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/material.dart' show ReorderableListView;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_card.dart';
import '../../widgets/draggable_columns_overlay.dart';
import '../../widgets/lyra_local_image.dart';
import '../common/batch_action_toolbar.dart';
import '../common/context_menu_coordinator.dart';
import '../common/entity_context_menu.dart';
import '../common/library_view_mode_toggle.dart';
import '../models/album.dart';
import '../services/music_service.dart';
import '../settings/services/preferences_service.dart';

/// Columns available in the Albums list view.
class AlbumColumn {
  final String name;
  final String headerLabel;
  final String label;
  final double? width;
  final int? flex;
  final bool isMandatory;
  final bool defaultVisible;
  final bool alignRight;

  const AlbumColumn._({
    required this.name,
    required this.headerLabel,
    required this.label,
    this.width,
    this.flex,
    this.isMandatory = false,
    this.defaultVisible = true,
    this.alignRight = false,
  });

  static const AlbumColumn cover = AlbumColumn._(
    name: 'cover',
    headerLabel: '',
    label: 'Cover Art',
    width: 56.0,
  );

  static const AlbumColumn title = AlbumColumn._(
    name: 'title',
    headerLabel: 'Album',
    label: 'Album Title',
    flex: 5,
    isMandatory: true,
  );

  static const AlbumColumn artist = AlbumColumn._(
    name: 'artist',
    headerLabel: 'Artist',
    label: 'Artist',
    flex: 4,
  );

  static const AlbumColumn year = AlbumColumn._(
    name: 'year',
    headerLabel: 'Year',
    label: 'Release Year',
    width: 84.0,
    alignRight: true,
  );

  static const AlbumColumn tracks = AlbumColumn._(
    name: 'tracks',
    headerLabel: 'Tracks',
    label: 'Tracks',
    width: 72.0,
    alignRight: true,
  );

  static const AlbumColumn discs = AlbumColumn._(
    name: 'discs',
    headerLabel: 'Discs',
    label: 'Discs',
    width: 68.0,
    defaultVisible: false,
    alignRight: true,
  );

  static const AlbumColumn createdAt = AlbumColumn._(
    name: 'createdAt',
    headerLabel: 'Added',
    label: 'Date Added',
    width: 108.0,
    defaultVisible: false,
    alignRight: true,
  );

  static const List<AlbumColumn> values = [
    cover,
    title,
    artist,
    year,
    tracks,
    discs,
    createdAt,
  ];

  static final Set<AlbumColumn> defaultVisibleColumns = {
    cover,
    title,
    artist,
    year,
    tracks,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AlbumColumn &&
          runtimeType == other.runtimeType &&
          name == other.name;

  @override
  int get hashCode => name.hashCode;

  @override
  String toString() => 'AlbumColumn.$name';
}

/// Responsive grid view of audiophile albums with desktop multi-selection.
class AlbumsView extends StatefulWidget {
  final List<Album> albums;
  final MusicService? musicService;
  final ValueChanged<Album>? onAlbumSelected;
  final ValueChanged<List<Album>>? onBatchPlayNext;
  final ValueChanged<List<Album>>? onBatchAddToQueue;
  final ValueChanged<List<Album>>? onBatchAddToPlaylist;
  final ValueChanged<List<Album>>? onBatchAddTag;
  final ValueChanged<Album>? onPlayNextAlbum;
  final ValueChanged<Album>? onAddToQueueAlbum;
  final ValueChanged<Album>? onManageTags;
  final ValueChanged<Album>? onManageArtwork;
  final ValueChanged<Album>? onEditAlbum;
  final ValueChanged<Album>? onDeleteAlbum;
  final LibraryViewMode? viewMode;
  final ValueChanged<LibraryViewMode>? onViewModeChanged;
  final bool? showHeader;
  final PreferencesService? preferencesService;

  const AlbumsView({
    super.key,
    required this.albums,
    this.musicService,
    this.onAlbumSelected,
    this.onBatchPlayNext,
    this.onBatchAddToQueue,
    this.onBatchAddToPlaylist,
    this.onBatchAddTag,
    this.onPlayNextAlbum,
    this.onAddToQueueAlbum,
    this.onManageTags,
    this.onManageArtwork,
    this.onEditAlbum,
    this.onDeleteAlbum,
    this.viewMode,
    this.onViewModeChanged,
    this.showHeader,
    this.preferencesService,
  });

  @override
  State<AlbumsView> createState() => _AlbumsViewState();
}

class _AlbumsViewState extends State<AlbumsView> {
  final Set<String> _selectedAlbumIds = {};
  String? _selectionAnchorId;
  bool _isModifierSelectionActive = false;
  late LibraryViewMode _localViewMode;
  late bool _localShowHeader;
  late List<AlbumColumn> _columnOrder;
  late Set<AlbumColumn> _visibleColumns;
  late final OverlayPortalController _columnsOverlayController;
  late final ValueNotifier<Offset> _columnsPositionNotifier;

  LibraryViewMode get _effectiveViewMode => widget.viewMode ?? _localViewMode;
  bool get _effectiveShowHeader => widget.showHeader ?? _localShowHeader;

  static List<AlbumColumn> _normalizeColumnOrder(List<String>? saved) {
    if (saved == null || saved.isEmpty) {
      return List<AlbumColumn>.from(AlbumColumn.values);
    }
    final byName = {for (final c in AlbumColumn.values) c.name: c};
    final result = <AlbumColumn>[];
    for (final name in saved) {
      final col = byName[name];
      if (col != null && !result.contains(col)) {
        result.add(col);
      }
    }
    for (final col in AlbumColumn.values) {
      if (!result.contains(col)) {
        result.add(col);
      }
    }
    return result;
  }

  static Set<AlbumColumn> _normalizeVisibleColumns(Set<String>? saved) {
    if (saved == null || saved.isEmpty) {
      return Set<AlbumColumn>.from(AlbumColumn.defaultVisibleColumns);
    }
    final byName = {for (final c in AlbumColumn.values) c.name: c};
    final result = <AlbumColumn>{
      for (final name in saved)
        if (byName[name] != null) byName[name]!,
    };
    if (result.isEmpty) {
      result.addAll(AlbumColumn.defaultVisibleColumns);
    }
    for (final col in AlbumColumn.values) {
      if (col.isMandatory) {
        result.add(col);
      }
    }
    return result;
  }

  void _syncColumnsFromPreferences() {
    final prefs = widget.preferencesService;
    if (prefs == null) return;
    _columnOrder = _normalizeColumnOrder(prefs.getAlbumColumnOrder());
    _visibleColumns = _normalizeVisibleColumns(prefs.getAlbumVisibleColumns());
  }

  void _toggleColumn(AlbumColumn column) {
    if (column.isMandatory) return;
    final next = Set<AlbumColumn>.from(_visibleColumns);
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
    widget.preferencesService?.setAlbumVisibleColumns(
      next.map((c) => c.name).toSet(),
    );
  }

  void _onReorderColumn(int oldIndex, int newIndex) {
    if (newIndex > oldIndex) {
      newIndex -= 1;
    }
    final next = List<AlbumColumn>.from(_columnOrder);
    final moved = next.removeAt(oldIndex);
    next.insert(newIndex, moved);
    setState(() {
      _columnOrder = next;
    });
    widget.preferencesService?.setAlbumColumnOrder(
      next.map((c) => c.name).toList(),
    );
  }

  void _resetColumns() {
    final defaultOrder = List<AlbumColumn>.from(AlbumColumn.values);
    final defaultVisible = Set<AlbumColumn>.from(
      AlbumColumn.defaultVisibleColumns,
    );
    setState(() {
      _columnOrder = defaultOrder;
      _visibleColumns = defaultVisible;
    });
    widget.preferencesService?.setAlbumColumnOrder(
      defaultOrder.map((c) => c.name).toList(),
    );
    widget.preferencesService?.setAlbumVisibleColumns(
      defaultVisible.map((c) => c.name).toSet(),
    );
  }

  void _onPreferencesChanged() {
    if (!mounted) return;
    setState(() {
      if (widget.viewMode == null && widget.preferencesService != null) {
        _localViewMode = widget.preferencesService!.albumsViewMode;
      }
      if (widget.showHeader == null && widget.preferencesService != null) {
        _localShowHeader = widget.preferencesService!.showAlbumsHeader;
      }
      _syncColumnsFromPreferences();
    });
    if ((_effectiveViewMode == LibraryViewMode.card || widget.albums.isEmpty) &&
        _columnsOverlayController.isShowing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            (_effectiveViewMode == LibraryViewMode.card ||
                widget.albums.isEmpty) &&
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
      widget.preferencesService?.setAlbumsViewMode(mode);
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
        widget.preferencesService?.albumsViewMode ??
        LibraryViewMode.card;
    _localShowHeader =
        widget.showHeader ??
        widget.preferencesService?.showAlbumsHeader ??
        true;
    _columnOrder = _normalizeColumnOrder(
      widget.preferencesService?.getAlbumColumnOrder(),
    );
    _visibleColumns = _normalizeVisibleColumns(
      widget.preferencesService?.getAlbumVisibleColumns(),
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
  void didUpdateWidget(covariant AlbumsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.preferencesService != oldWidget.preferencesService) {
      oldWidget.preferencesService?.removeListener(_onPreferencesChanged);
      widget.preferencesService?.addListener(_onPreferencesChanged);
      if (widget.viewMode == null && widget.preferencesService != null) {
        _localViewMode = widget.preferencesService!.albumsViewMode;
      }
      if (widget.showHeader == null) {
        _localShowHeader = widget.preferencesService?.showAlbumsHeader ?? true;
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
      _localShowHeader = widget.preferencesService?.showAlbumsHeader ?? true;
    }
    if ((_effectiveViewMode == LibraryViewMode.card || widget.albums.isEmpty) &&
        _columnsOverlayController.isShowing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            (_effectiveViewMode == LibraryViewMode.card ||
                widget.albums.isEmpty) &&
            _columnsOverlayController.isShowing) {
          _columnsOverlayController.hide();
        }
      });
    }
    _selectedAlbumIds.removeWhere(
      (id) => !widget.albums.any((a) => a.id == id),
    );
    if (_selectionAnchorId != null &&
        !widget.albums.any((a) => a.id == _selectionAnchorId)) {
      _selectionAnchorId = null;
    }
    if (_selectedAlbumIds.isEmpty) {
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

  bool get _hasSelection => _selectedAlbumIds.isNotEmpty;

  void _clearSelection() {
    _selectedAlbumIds.clear();
    _selectionAnchorId = null;
    _isModifierSelectionActive = false;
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
      if (widget.albums.isNotEmpty) {
        setState(() {
          _selectedAlbumIds.clear();
          _selectedAlbumIds.addAll(widget.albums.map((a) => a.id));
          _selectionAnchorId ??= widget.albums.first.id;
          _isModifierSelectionActive = true;
        });
        return true;
      }
    }

    return false;
  }

  void _handleAlbumTap(Album album) {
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
      final clickedIndex = widget.albums.indexWhere((a) => a.id == album.id);
      if (clickedIndex != -1) {
        int anchorIndex = -1;
        if (_selectionAnchorId != null) {
          anchorIndex = widget.albums.indexWhere(
            (a) => a.id == _selectionAnchorId,
          );
        }
        if (anchorIndex == -1) {
          anchorIndex = 0;
          _selectionAnchorId = widget.albums.isNotEmpty
              ? widget.albums[0].id
              : album.id;
        }
        final start = math.min(anchorIndex, clickedIndex);
        final end = math.max(anchorIndex, clickedIndex);
        setState(() {
          _selectedAlbumIds.clear();
          for (int i = start; i <= end; i++) {
            _selectedAlbumIds.add(widget.albums[i].id);
          }
          _isModifierSelectionActive = true;
        });
      }
      return;
    }

    if (isControlOrMeta) {
      setState(() {
        if (_selectedAlbumIds.contains(album.id)) {
          _selectedAlbumIds.remove(album.id);
        } else {
          _selectedAlbumIds.add(album.id);
        }
        _selectionAnchorId = album.id;
        _isModifierSelectionActive = true;
      });
      return;
    }

    // Normal Click: calls widget.onAlbumSelected and single-selects (does not show toolbar).
    setState(() {
      _selectedAlbumIds.clear();
      _selectedAlbumIds.add(album.id);
      _selectionAnchorId = album.id;
      _isModifierSelectionActive = false;
    });

    widget.onAlbumSelected?.call(album);
  }

  double _requiredAlbumTableWidth(
    List<AlbumColumn> orderedVisible,
    double textScale,
  ) {
    var width =
        LyraSpacing.xl * 2 +
        (orderedVisible.length > 1 ? (orderedVisible.length - 1) * 12.0 : 0.0);
    for (final col in orderedVisible) {
      if (col.width != null) {
        width += col == AlbumColumn.cover ? col.width! : col.width! * textScale;
      } else {
        width += (col.flex ?? 1) * 32.0 * textScale;
      }
    }
    return width;
  }

  Widget _buildAlbumHeaderCell(
    AlbumColumn col,
    TextStyle headerStyle,
    double textScale,
  ) {
    final Widget content = col == AlbumColumn.cover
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
      final w = col == AlbumColumn.cover ? col.width! : col.width! * textScale;
      return SizedBox(width: w, child: content);
    }
    return Expanded(flex: col.flex ?? 1, child: content);
  }

  Widget _buildAlbumListView(LyraThemeTokens tokens) {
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
        final requiredWidth = _requiredAlbumTableWidth(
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
                  key: const Key('albums_table_header_context_menu'),
                  controller: _columnsOverlayController,
                  positionNotifier: _columnsPositionNotifier,
                  estimatedCardHeight: 60.0 + _columnOrder.length * 36.0,
                  onReset: _resetColumns,
                  cardKey: const Key('albums_columns_window'),
                  headerKey: const Key('albums_columns_window_header'),
                  resetKey: const Key('albums_columns_reset_button'),
                  closeKey: const Key('albums_columns_close_button'),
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
                        key: Key('album_col_menu_${col.name}'),
                        checkboxKey: Key('album_col_checkbox_${col.name}'),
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
                          key: const Key('albums_table_header'),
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
                                _buildAlbumHeaderCell(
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
                      key: const Key('albums_list_view'),
                      padding: const EdgeInsets.symmetric(
                        vertical: LyraSpacing.xs,
                      ),
                      itemCount: widget.albums.length,
                      itemExtent: 64.0 * textScale,
                      itemBuilder: (context, index) {
                        final album = widget.albums[index];
                        final isSelected = _selectedAlbumIds.contains(album.id);
                        return _AlbumListRow(
                          key: ValueKey('album_row_${album.id}'),
                          album: album,
                          musicService: widget.musicService,
                          isSelected: isSelected,
                          orderedVisibleColumns: orderedVisible,
                          textScale: textScale,
                          onTap: () => _handleAlbumTap(album),
                          onPlayNext: widget.onPlayNextAlbum != null
                              ? () => widget.onPlayNextAlbum!(album)
                              : null,
                          onAddToQueue: widget.onAddToQueueAlbum != null
                              ? () => widget.onAddToQueueAlbum!(album)
                              : null,
                          onManageTags: widget.onManageTags != null
                              ? () => widget.onManageTags!(album)
                              : null,
                          onManageArtwork: widget.onManageArtwork != null
                              ? () => widget.onManageArtwork!(album)
                              : null,
                          onEdit: widget.onEditAlbum != null
                              ? () => widget.onEditAlbum!(album)
                              : null,
                          onDelete: widget.onDeleteAlbum != null
                              ? () => widget.onDeleteAlbum!(album)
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
    List<Album> selectedAlbums,
    LyraThemeTokens tokens,
  ) {
    return BatchActionToolbar(
      selectedCount: selectedAlbums.length,
      onClearSelection: () {
        setState(() {
          _clearSelection();
        });
      },
      onPlayNext: widget.onBatchPlayNext != null
          ? () => widget.onBatchPlayNext!(selectedAlbums)
          : null,
      onAddToQueue: widget.onBatchAddToQueue != null
          ? () => widget.onBatchAddToQueue!(selectedAlbums)
          : null,
      onAddToPlaylist: widget.onBatchAddToPlaylist != null
          ? () => widget.onBatchAddToPlaylist!(selectedAlbums)
          : null,
      onAddTag: widget.onBatchAddTag != null
          ? () => widget.onBatchAddTag!(selectedAlbums)
          : null,
      tokens: tokens,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;

    if (widget.albums.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(LucideIcons.disc, size: 48.0, color: tokens.textMuted),
            const SizedBox(height: LyraSpacing.md),
            Text('No albums found', style: LyraTypography.h3(tokens)),
            const SizedBox(height: LyraSpacing.xs),
            Text(
              'Import audio tracks to populate your album library.',
              style: LyraTypography.muted(tokens),
            ),
          ],
        ),
      );
    }

    final selectedAlbums = widget.albums
        .where((a) => _selectedAlbumIds.contains(a.id))
        .toList();
    final bool showBatchToolbar =
        _selectedAlbumIds.isNotEmpty &&
        (_isModifierSelectionActive || _selectedAlbumIds.length > 1);

    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            GestureDetector(
              key: const Key('albums_view_header'),
              behavior: HitTestBehavior.opaque,
              onSecondaryTapDown:
                  _effectiveViewMode == LibraryViewMode.list &&
                      widget.albums.isNotEmpty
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
                            'Albums',
                            style: LyraTypography.h2(tokens),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: LyraSpacing.xs),
                          Text(
                            '${widget.albums.length} releases',
                            style: LyraTypography.muted(tokens),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: LyraSpacing.md),
                    LibraryViewModeToggle(
                      key: const Key('albums_view_mode_toggle'),
                      mode: _effectiveViewMode,
                      onModeChanged: _handleViewModeChanged,
                      listButtonKey: const Key('albums_view_mode_list'),
                      cardButtonKey: const Key('albums_view_mode_card'),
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
                    ? _buildAlbumListView(tokens)
                    : LayoutBuilder(
                        builder: (context, constraints) {
                          final double width = constraints.maxWidth;
                          int crossAxisCount = 2;
                          if (width > 1200) {
                            crossAxisCount = 5;
                          } else if (width > 900) {
                            crossAxisCount = 4;
                          } else if (width > 600) {
                            crossAxisCount = 3;
                          }

                          return GridView.builder(
                            key: const Key('albums_card_grid'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: LyraSpacing.xl,
                              vertical: LyraSpacing.sm,
                            ),
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: crossAxisCount,
                                  crossAxisSpacing: LyraSpacing.lg,
                                  mainAxisSpacing: LyraSpacing.lg,
                                  childAspectRatio: 0.78,
                                ),
                            itemCount: widget.albums.length,
                            itemBuilder: (context, index) {
                              final album = widget.albums[index];
                              final isSelected = _selectedAlbumIds.contains(
                                album.id,
                              );
                              return _AlbumCard(
                                album: album,
                                musicService: widget.musicService,
                                isSelected: isSelected,
                                onTap: () => _handleAlbumTap(album),
                                onPlayNext: widget.onPlayNextAlbum != null
                                    ? () => widget.onPlayNextAlbum!(album)
                                    : null,
                                onAddToQueue: widget.onAddToQueueAlbum != null
                                    ? () => widget.onAddToQueueAlbum!(album)
                                    : null,
                                onManageTags: widget.onManageTags != null
                                    ? () => widget.onManageTags!(album)
                                    : null,
                                onManageArtwork: widget.onManageArtwork != null
                                    ? () => widget.onManageArtwork!(album)
                                    : null,
                                onEdit: widget.onEditAlbum != null
                                    ? () => widget.onEditAlbum!(album)
                                    : null,
                                onDelete: widget.onDeleteAlbum != null
                                    ? () => widget.onDeleteAlbum!(album)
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
                      ? _buildBatchActionToolbar(selectedAlbums, tokens)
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

/// Single album card item.
class _AlbumCard extends StatefulWidget {
  final Album album;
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

  const _AlbumCard({
    required this.album,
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
  State<_AlbumCard> createState() => _AlbumCardState();
}

class _AlbumCardState extends State<_AlbumCard> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final album = widget.album;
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
          if (album.id.isNotEmpty)
            ShadContextMenuItem(
              leading: const Icon(LucideIcons.copy, size: 16.0),
              onPressed: () => copyEntityHashToClipboard(
                context,
                value: album.id,
                label: 'Album Hash',
              ),
              child: Text('Copy Hash (${shortEntityHash(album.id)})'),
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
                final systemDisableAnimations =
                    MediaQuery.maybeDisableAnimationsOf(context) ?? false;
                final enableHoverScale =
                    perf.hoverAnimationsEnabled && !systemDisableAnimations;
                final coverShadows = perf.shadows(const [
                  BoxShadow(
                    color: Color(0x33000000),
                    blurRadius: 8.0,
                    offset: Offset(0, 4),
                  ),
                ]);

                final card = LyraCard(
                  padding: const EdgeInsets.all(LyraSpacing.md),
                  border: isSelected
                      ? Border.all(color: tokens.primary, width: 2.0)
                      : null,
                  backgroundColor: isSelected
                      ? tokens.primary.withValues(alpha: 0.12)
                      : null,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Album Art Placeholder
                      Expanded(
                        child: Container(
                          width: double.infinity,
                          decoration: BoxDecoration(
                            color: album.coverColor,
                            borderRadius: LyraRadius.mdRadius,
                            boxShadow: coverShadows.isEmpty
                                ? null
                                : coverShadows,
                          ),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              LyraCoverImage(
                                entityKey: album.id.isNotEmpty
                                    ? 'album:${album.id}'
                                    : null,
                                loader:
                                    widget.musicService != null &&
                                        album.id.isNotEmpty
                                    ? () => widget.musicService!.getAlbumCover(
                                        album.id,
                                      )
                                    : null,
                                revisionListenable:
                                    widget.musicService?.coverRevision,
                                borderRadius: LyraRadius.mdRadius,
                                fallback: const Center(
                                  child: Icon(
                                    LucideIcons.disc,
                                    size: 48.0,
                                    color: Color(0x66FFFFFF),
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

                      // Title
                      Text(
                        album.title,
                        style: LyraTypography.h4(tokens),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),

                      const SizedBox(height: 2.0),

                      // Artist & Year
                      Text(
                        '${album.artist} • ${album.year}',
                        style: LyraTypography.small(
                          tokens,
                        ).copyWith(color: tokens.textMuted),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),

                      const SizedBox(height: LyraSpacing.xs),

                      // Track Count
                      Text(
                        '${album.trackCount} tracks',
                        style: LyraTypography.small(
                          tokens,
                        ).copyWith(color: tokens.textMuted, fontSize: 11.0),
                      ),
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
                    systemDisableAnimations: systemDisableAnimations,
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

class _AlbumListRow extends StatefulWidget {
  final Album album;
  final MusicService? musicService;
  final bool isSelected;
  final List<AlbumColumn> orderedVisibleColumns;
  final double textScale;
  final VoidCallback onTap;
  final VoidCallback? onPlayNext;
  final VoidCallback? onAddToQueue;
  final VoidCallback? onManageTags;
  final VoidCallback? onManageArtwork;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final LyraThemeTokens tokens;

  const _AlbumListRow({
    super.key,
    required this.album,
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
  State<_AlbumListRow> createState() => _AlbumListRowState();
}

class _AlbumListRowState extends State<_AlbumListRow> {
  bool _isHovered = false;

  String _formatDate(DateTime? dt) {
    if (dt == null) return '-';
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  Widget _buildCell(AlbumColumn col, LyraThemeTokens tokens) {
    final album = widget.album;
    switch (col.name) {
      case 'cover':
        return SizedBox(
          width: col.width ?? 56.0,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Container(
              width: 44.0,
              height: 44.0,
              decoration: BoxDecoration(
                color: album.coverColor,
                borderRadius: LyraRadius.smRadius,
              ),
              child: LyraCoverImage(
                entityKey: album.id.isNotEmpty ? 'album:${album.id}' : null,
                loader: widget.musicService != null && album.id.isNotEmpty
                    ? () => widget.musicService!.getAlbumCover(album.id)
                    : null,
                revisionListenable: widget.musicService?.coverRevision,
                width: 44.0,
                height: 44.0,
                borderRadius: LyraRadius.smRadius,
                fallback: const Center(
                  child: Icon(
                    LucideIcons.disc,
                    size: 20.0,
                    color: Color(0x88FFFFFF),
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
            album.displayTitle,
            style: LyraTypography.p(
              tokens,
            ).copyWith(fontWeight: FontWeight.w500),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        );
      case 'artist':
        return Expanded(
          flex: col.flex ?? 4,
          child: Text(
            album.displayArtist,
            style: LyraTypography.small(
              tokens,
            ).copyWith(color: tokens.textMuted),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        );
      case 'year':
        final dateStr = album.formattedReleaseDate.isNotEmpty
            ? album.formattedReleaseDate
            : (album.year > 0 ? '${album.year}' : '-');
        return SizedBox(
          width: (col.width ?? 84.0) * widget.textScale,
          child: Align(
            alignment: Alignment.centerRight,
            child: Text(
              dateStr,
              style: LyraTypography.small(tokens).copyWith(
                color: tokens.textMuted,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        );
      case 'tracks':
        return SizedBox(
          width: (col.width ?? 72.0) * widget.textScale,
          child: Align(
            alignment: Alignment.centerRight,
            child: Text(
              '${album.trackCount}',
              style: LyraTypography.small(tokens).copyWith(
                color: tokens.textMuted,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        );
      case 'discs':
        return SizedBox(
          width: (col.width ?? 68.0) * widget.textScale,
          child: Align(
            alignment: Alignment.centerRight,
            child: Text(
              album.totalDiscs != null && album.totalDiscs! > 0
                  ? '${album.totalDiscs}'
                  : '-',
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
              _formatDate(album.createdAt),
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
    final album = widget.album;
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
          if (album.id.isNotEmpty)
            ShadContextMenuItem(
              leading: const Icon(LucideIcons.copy, size: 16.0),
              onPressed: () => copyEntityHashToClipboard(
                context,
                value: album.id,
                label: 'Album Hash',
              ),
              child: Text('Copy Hash (${shortEntityHash(album.id)})'),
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
