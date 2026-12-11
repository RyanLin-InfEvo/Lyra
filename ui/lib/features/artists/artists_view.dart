// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/material.dart' show ReorderableListView;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_badge.dart';
import '../../design_system/widgets/lyra_card.dart';
import '../../widgets/draggable_columns_overlay.dart';
import '../../widgets/lyra_local_image.dart';
import '../common/batch_action_toolbar.dart';
import '../common/context_menu_coordinator.dart';
import '../common/entity_context_menu.dart';
import '../common/library_view_mode_toggle.dart';
import '../models/artist.dart';
import '../services/music_service.dart';
import '../settings/services/preferences_service.dart';

/// Columns available in the Artists list view.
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

/// Responsive grid view of musical artists and ensembles with desktop multi-selection.
class ArtistsView extends StatefulWidget {
  final List<Artist> artists;
  final MusicService? musicService;
  final ValueChanged<Artist>? onArtistSelected;
  final ValueChanged<List<Artist>>? onBatchPlayNext;
  final ValueChanged<List<Artist>>? onBatchAddToQueue;
  final ValueChanged<List<Artist>>? onBatchAddToPlaylist;
  final ValueChanged<List<Artist>>? onBatchAddTag;
  final ValueChanged<Artist>? onPlayNextArtist;
  final ValueChanged<Artist>? onAddToQueueArtist;
  final ValueChanged<Artist>? onManageTags;
  final ValueChanged<Artist>? onManageArtwork;
  final ValueChanged<Artist>? onRenameArtist;
  final ValueChanged<Artist>? onDeleteArtist;
  final LibraryViewMode? viewMode;
  final ValueChanged<LibraryViewMode>? onViewModeChanged;
  final PreferencesService? preferencesService;

  const ArtistsView({
    super.key,
    required this.artists,
    this.musicService,
    this.onArtistSelected,
    this.onBatchPlayNext,
    this.onBatchAddToQueue,
    this.onBatchAddToPlaylist,
    this.onBatchAddTag,
    this.onPlayNextArtist,
    this.onAddToQueueArtist,
    this.onManageTags,
    this.onManageArtwork,
    this.onRenameArtist,
    this.onDeleteArtist,
    this.viewMode,
    this.onViewModeChanged,
    this.preferencesService,
  });

  @override
  State<ArtistsView> createState() => _ArtistsViewState();
}

class _ArtistsViewState extends State<ArtistsView> {
  final Set<String> _selectedArtistIds = {};
  String? _selectionAnchorId;
  bool _isModifierSelectionActive = false;
  late LibraryViewMode _localViewMode;
  late List<ArtistColumn> _columnOrder;
  late Set<ArtistColumn> _visibleColumns;
  late final OverlayPortalController _columnsOverlayController;
  late final ValueNotifier<Offset> _columnsPositionNotifier;

  LibraryViewMode get _effectiveViewMode => widget.viewMode ?? _localViewMode;

  static List<ArtistColumn> _normalizeColumnOrder(List<String>? saved) {
    if (saved == null || saved.isEmpty) {
      return List<ArtistColumn>.from(ArtistColumn.values);
    }
    final byName = {for (final c in ArtistColumn.values) c.name: c};
    final result = <ArtistColumn>[];
    for (final name in saved) {
      final col = byName[name];
      if (col != null && !result.contains(col)) {
        result.add(col);
      }
    }
    for (final col in ArtistColumn.values) {
      if (!result.contains(col)) {
        result.add(col);
      }
    }
    return result;
  }

  static Set<ArtistColumn> _normalizeVisibleColumns(Set<String>? saved) {
    if (saved == null || saved.isEmpty) {
      return Set<ArtistColumn>.from(ArtistColumn.defaultVisibleColumns);
    }
    final byName = {for (final c in ArtistColumn.values) c.name: c};
    final result = <ArtistColumn>{
      for (final name in saved)
        if (byName[name] != null) byName[name]!,
    };
    if (result.isEmpty) {
      result.addAll(ArtistColumn.defaultVisibleColumns);
    }
    for (final col in ArtistColumn.values) {
      if (col.isMandatory) {
        result.add(col);
      }
    }
    return result;
  }

  void _syncColumnsFromPreferences() {
    final prefs = widget.preferencesService;
    if (prefs == null) return;
    _columnOrder = _normalizeColumnOrder(prefs.getArtistColumnOrder());
    _visibleColumns = _normalizeVisibleColumns(prefs.getArtistVisibleColumns());
  }

  void _toggleColumn(ArtistColumn column) {
    if (column.isMandatory) return;
    final next = Set<ArtistColumn>.from(_visibleColumns);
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
    widget.preferencesService?.setArtistVisibleColumns(
      next.map((c) => c.name).toSet(),
    );
  }

  void _onReorderColumn(int oldIndex, int newIndex) {
    if (newIndex > oldIndex) {
      newIndex -= 1;
    }
    final next = List<ArtistColumn>.from(_columnOrder);
    final moved = next.removeAt(oldIndex);
    next.insert(newIndex, moved);
    setState(() {
      _columnOrder = next;
    });
    widget.preferencesService?.setArtistColumnOrder(
      next.map((c) => c.name).toList(),
    );
  }

  void _resetColumns() {
    final defaultOrder = List<ArtistColumn>.from(ArtistColumn.values);
    final defaultVisible = Set<ArtistColumn>.from(
      ArtistColumn.defaultVisibleColumns,
    );
    setState(() {
      _columnOrder = defaultOrder;
      _visibleColumns = defaultVisible;
    });
    widget.preferencesService?.setArtistColumnOrder(
      defaultOrder.map((c) => c.name).toList(),
    );
    widget.preferencesService?.setArtistVisibleColumns(
      defaultVisible.map((c) => c.name).toSet(),
    );
  }

  void _onPreferencesChanged() {
    if (!mounted) return;
    setState(() {
      if (widget.viewMode == null && widget.preferencesService != null) {
        _localViewMode = widget.preferencesService!.artistsViewMode;
      }
      _syncColumnsFromPreferences();
    });
    if ((_effectiveViewMode == LibraryViewMode.card ||
            widget.artists.isEmpty) &&
        _columnsOverlayController.isShowing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            (_effectiveViewMode == LibraryViewMode.card ||
                widget.artists.isEmpty) &&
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
      widget.preferencesService?.setArtistsViewMode(mode);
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
        widget.preferencesService?.artistsViewMode ??
        LibraryViewMode.card;
    _columnOrder = _normalizeColumnOrder(
      widget.preferencesService?.getArtistColumnOrder(),
    );
    _visibleColumns = _normalizeVisibleColumns(
      widget.preferencesService?.getArtistVisibleColumns(),
    );
  }

  @override
  void didUpdateWidget(covariant ArtistsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.preferencesService != oldWidget.preferencesService) {
      oldWidget.preferencesService?.removeListener(_onPreferencesChanged);
      widget.preferencesService?.addListener(_onPreferencesChanged);
      if (widget.viewMode == null && widget.preferencesService != null) {
        _localViewMode = widget.preferencesService!.artistsViewMode;
      }
      _syncColumnsFromPreferences();
    }
    if (widget.viewMode != null && widget.viewMode != oldWidget.viewMode) {
      _localViewMode = widget.viewMode!;
    }
    if ((_effectiveViewMode == LibraryViewMode.card ||
            widget.artists.isEmpty) &&
        _columnsOverlayController.isShowing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            (_effectiveViewMode == LibraryViewMode.card ||
                widget.artists.isEmpty) &&
            _columnsOverlayController.isShowing) {
          _columnsOverlayController.hide();
        }
      });
    }
    _selectedArtistIds.removeWhere(
      (id) => !widget.artists.any((a) => a.id == id),
    );
    if (_selectionAnchorId != null &&
        !widget.artists.any((a) => a.id == _selectionAnchorId)) {
      _selectionAnchorId = null;
    }
    if (_selectedArtistIds.isEmpty) {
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

  bool get _hasSelection => _selectedArtistIds.isNotEmpty;

  void _clearSelection() {
    _selectedArtistIds.clear();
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
      if (widget.artists.isNotEmpty) {
        setState(() {
          _selectedArtistIds.clear();
          _selectedArtistIds.addAll(widget.artists.map((a) => a.id));
          _selectionAnchorId ??= widget.artists.first.id;
          _isModifierSelectionActive = true;
        });
        return true;
      }
    }

    return false;
  }

  void _handleArtistTap(Artist artist) {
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
      final clickedIndex = widget.artists.indexWhere((a) => a.id == artist.id);
      if (clickedIndex != -1) {
        int anchorIndex = -1;
        if (_selectionAnchorId != null) {
          anchorIndex = widget.artists.indexWhere(
            (a) => a.id == _selectionAnchorId,
          );
        }
        if (anchorIndex == -1) {
          anchorIndex = 0;
          _selectionAnchorId = widget.artists.isNotEmpty
              ? widget.artists[0].id
              : artist.id;
        }
        final start = math.min(anchorIndex, clickedIndex);
        final end = math.max(anchorIndex, clickedIndex);
        setState(() {
          _selectedArtistIds.clear();
          for (int i = start; i <= end; i++) {
            _selectedArtistIds.add(widget.artists[i].id);
          }
          _isModifierSelectionActive = true;
        });
      }
      return;
    }

    if (isControlOrMeta) {
      setState(() {
        if (_selectedArtistIds.contains(artist.id)) {
          _selectedArtistIds.remove(artist.id);
        } else {
          _selectedArtistIds.add(artist.id);
        }
        _selectionAnchorId = artist.id;
        _isModifierSelectionActive = true;
      });
      return;
    }

    // Normal Click: calls widget.onArtistSelected and single-selects (does not show toolbar).
    setState(() {
      _selectedArtistIds.clear();
      _selectedArtistIds.add(artist.id);
      _selectionAnchorId = artist.id;
      _isModifierSelectionActive = false;
    });

    widget.onArtistSelected?.call(artist);
  }

  double _requiredArtistTableWidth(
    List<ArtistColumn> orderedVisible,
    double textScale,
  ) {
    var width =
        LyraSpacing.xl * 2 +
        (orderedVisible.length > 1 ? (orderedVisible.length - 1) * 12.0 : 0.0);
    for (final col in orderedVisible) {
      if (col.width != null) {
        width += col == ArtistColumn.avatar
            ? col.width!
            : col.width! * textScale;
      } else {
        width += (col.flex ?? 1) * 32.0 * textScale;
      }
    }
    return width;
  }

  Widget _buildArtistHeaderCell(
    ArtistColumn col,
    TextStyle headerStyle,
    double textScale,
  ) {
    final Widget content = col == ArtistColumn.avatar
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
      final w = col == ArtistColumn.avatar
          ? col.width!
          : col.width! * textScale;
      return SizedBox(width: w, child: content);
    }
    return Expanded(flex: col.flex ?? 1, child: content);
  }

  Widget _buildArtistListView(LyraThemeTokens tokens) {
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
        final requiredWidth = _requiredArtistTableWidth(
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
                  key: const Key('artists_table_header_context_menu'),
                  controller: _columnsOverlayController,
                  positionNotifier: _columnsPositionNotifier,
                  estimatedCardHeight: 60.0 + _columnOrder.length * 36.0,
                  onReset: _resetColumns,
                  cardKey: const Key('artists_columns_window'),
                  headerKey: const Key('artists_columns_window_header'),
                  resetKey: const Key('artists_columns_reset_button'),
                  closeKey: const Key('artists_columns_close_button'),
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
                        key: Key('artist_col_menu_${col.name}'),
                        checkboxKey: Key('artist_col_checkbox_${col.name}'),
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
                  child: Container(
                    key: const Key('artists_table_header'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: LyraSpacing.xl,
                      vertical: LyraSpacing.sm,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.background,
                      border: Border(
                        bottom: BorderSide(color: tokens.border, width: 1.0),
                      ),
                    ),
                    child: Row(
                      children: [
                        for (int i = 0; i < orderedVisible.length; i++) ...[
                          if (i > 0) const SizedBox(width: 12.0),
                          _buildArtistHeaderCell(
                            orderedVisible[i],
                            headerStyle,
                            textScale,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: NotificationListener<ScrollStartNotification>(
                    onNotification: (_) {
                      LyraContextMenuCoordinator.hideActive();
                      return false;
                    },
                    child: ListView.builder(
                      key: const Key('artists_list_view'),
                      padding: const EdgeInsets.symmetric(
                        vertical: LyraSpacing.xs,
                      ),
                      itemCount: widget.artists.length,
                      itemExtent: 60.0 * textScale,
                      itemBuilder: (context, index) {
                        final artist = widget.artists[index];
                        final isSelected = _selectedArtistIds.contains(
                          artist.id,
                        );
                        return _ArtistListRow(
                          key: ValueKey('artist_row_${artist.id}'),
                          artist: artist,
                          musicService: widget.musicService,
                          isSelected: isSelected,
                          orderedVisibleColumns: orderedVisible,
                          textScale: textScale,
                          onTap: () => _handleArtistTap(artist),
                          onPlayNext: widget.onPlayNextArtist != null
                              ? () => widget.onPlayNextArtist!(artist)
                              : null,
                          onAddToQueue: widget.onAddToQueueArtist != null
                              ? () => widget.onAddToQueueArtist!(artist)
                              : null,
                          onManageTags: widget.onManageTags != null
                              ? () => widget.onManageTags!(artist)
                              : null,
                          onManageArtwork: widget.onManageArtwork != null
                              ? () => widget.onManageArtwork!(artist)
                              : null,
                          onRename: widget.onRenameArtist != null
                              ? () => widget.onRenameArtist!(artist)
                              : null,
                          onDelete: widget.onDeleteArtist != null
                              ? () => widget.onDeleteArtist!(artist)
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
    List<Artist> selectedArtists,
    LyraThemeTokens tokens,
  ) {
    return BatchActionToolbar(
      selectedCount: selectedArtists.length,
      onClearSelection: () {
        setState(() {
          _clearSelection();
        });
      },
      onPlayNext: widget.onBatchPlayNext != null
          ? () => widget.onBatchPlayNext!(selectedArtists)
          : null,
      onAddToQueue: widget.onBatchAddToQueue != null
          ? () => widget.onBatchAddToQueue!(selectedArtists)
          : null,
      onAddToPlaylist: widget.onBatchAddToPlaylist != null
          ? () => widget.onBatchAddToPlaylist!(selectedArtists)
          : null,
      onAddTag: widget.onBatchAddTag != null
          ? () => widget.onBatchAddTag!(selectedArtists)
          : null,
      tokens: tokens,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;

    if (widget.artists.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(LucideIcons.mic, size: 48.0, color: tokens.textMuted),
            const SizedBox(height: LyraSpacing.md),
            Text('No artists found', style: LyraTypography.h3(tokens)),
            const SizedBox(height: LyraSpacing.xs),
            Text(
              'Import audio tracks to populate your artist directory.',
              style: LyraTypography.muted(tokens),
            ),
          ],
        ),
      );
    }

    final selectedArtists = widget.artists
        .where((a) => _selectedArtistIds.contains(a.id))
        .toList();
    final bool showBatchToolbar =
        _selectedArtistIds.isNotEmpty &&
        (_isModifierSelectionActive || _selectedArtistIds.length > 1);

    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            GestureDetector(
              key: const Key('artists_view_header'),
              behavior: HitTestBehavior.opaque,
              onSecondaryTapDown: _effectiveViewMode == LibraryViewMode.list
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
                            'Artists',
                            style: LyraTypography.h2(tokens),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: LyraSpacing.xs),
                          Text(
                            '${widget.artists.length} performers, composers, and ensembles',
                            style: LyraTypography.muted(tokens),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: LyraSpacing.md),
                    LibraryViewModeToggle(
                      key: const Key('artists_view_mode_toggle'),
                      mode: _effectiveViewMode,
                      onModeChanged: _handleViewModeChanged,
                      listButtonKey: const Key('artists_view_mode_list'),
                      cardButtonKey: const Key('artists_view_mode_card'),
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
                    ? _buildArtistListView(tokens)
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
                            key: const Key('artists_card_grid'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: LyraSpacing.xl,
                              vertical: LyraSpacing.sm,
                            ),
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: crossAxisCount,
                                  crossAxisSpacing: LyraSpacing.lg,
                                  mainAxisSpacing: LyraSpacing.lg,
                                  childAspectRatio: 0.85,
                                ),
                            itemCount: widget.artists.length,
                            itemBuilder: (context, index) {
                              final artist = widget.artists[index];
                              final isSelected = _selectedArtistIds.contains(
                                artist.id,
                              );
                              return _ArtistCard(
                                artist: artist,
                                musicService: widget.musicService,
                                isSelected: isSelected,
                                onTap: () => _handleArtistTap(artist),
                                onPlayNext: widget.onPlayNextArtist != null
                                    ? () => widget.onPlayNextArtist!(artist)
                                    : null,
                                onAddToQueue: widget.onAddToQueueArtist != null
                                    ? () => widget.onAddToQueueArtist!(artist)
                                    : null,
                                onManageTags: widget.onManageTags != null
                                    ? () => widget.onManageTags!(artist)
                                    : null,
                                onManageArtwork: widget.onManageArtwork != null
                                    ? () => widget.onManageArtwork!(artist)
                                    : null,
                                onRename: widget.onRenameArtist != null
                                    ? () => widget.onRenameArtist!(artist)
                                    : null,
                                onDelete: widget.onDeleteArtist != null
                                    ? () => widget.onDeleteArtist!(artist)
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
                      ? _buildBatchActionToolbar(selectedArtists, tokens)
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

class _ArtistCard extends StatefulWidget {
  final Artist artist;
  final MusicService? musicService;
  final VoidCallback onTap;
  final VoidCallback? onPlayNext;
  final VoidCallback? onAddToQueue;
  final VoidCallback? onManageTags;
  final VoidCallback? onManageArtwork;
  final VoidCallback? onRename;
  final VoidCallback? onDelete;
  final LyraThemeTokens tokens;
  final bool isSelected;

  const _ArtistCard({
    required this.artist,
    this.musicService,
    required this.onTap,
    this.onPlayNext,
    this.onAddToQueue,
    this.onManageTags,
    this.onManageArtwork,
    this.onRename,
    this.onDelete,
    required this.tokens,
    this.isSelected = false,
  });

  @override
  State<_ArtistCard> createState() => _ArtistCardState();
}

class _ArtistCardState extends State<_ArtistCard> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final artist = widget.artist;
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
              child: const Text('Edit Images...'),
            ),
          if (artist.id.isNotEmpty)
            ShadContextMenuItem(
              leading: const Icon(LucideIcons.copy, size: 16.0),
              onPressed: () => copyEntityHashToClipboard(
                context,
                value: artist.id,
                label: 'Artist Hash',
              ),
              child: Text('Copy Hash (${shortEntityHash(artist.id)})'),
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
                    padding: const EdgeInsets.all(LyraSpacing.md),
                    border: isSelected
                        ? Border.all(color: tokens.primary, width: 2.0)
                        : null,
                    backgroundColor: isSelected
                        ? tokens.primary.withValues(alpha: 0.12)
                        : null,
                    child: Stack(
                      children: [
                        if (isSelected)
                          Positioned(
                            top: 0,
                            right: 0,
                            child: Container(
                              padding: const EdgeInsets.all(3.0),
                              decoration: BoxDecoration(
                                color: tokens.primary,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                LucideIcons.check,
                                size: 12.0,
                                color: Color(0xFFFFFFFF),
                              ),
                            ),
                          ),
                        Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Container(
                                width: 72.0,
                                height: 72.0,
                                decoration: BoxDecoration(
                                  color: tokens.secondary,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: tokens.border,
                                    width: 1.0,
                                  ),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: LyraCoverImage(
                                  entityKey: artist.id.isNotEmpty
                                      ? 'artist:${artist.id}'
                                      : null,
                                  loader:
                                      widget.musicService != null &&
                                          artist.id.isNotEmpty
                                      ? () => widget.musicService!
                                            .getArtistCover(artist.id)
                                      : null,
                                  revisionListenable:
                                      widget.musicService?.coverRevision,
                                  width: 72.0,
                                  height: 72.0,
                                  borderRadius: BorderRadius.circular(36.0),
                                  fallback: Center(
                                    child: Icon(
                                      LucideIcons.mic,
                                      size: 32.0,
                                      color: tokens.primary,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: LyraSpacing.md),
                              Text(
                                artist.displayName,
                                style: LyraTypography.h4(tokens),
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: LyraSpacing.xs),
                              if (artist.role != null)
                                LyraBadge.secondary(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6.0,
                                    vertical: 2.0,
                                  ),
                                  child: Text(
                                    artist.role!,
                                    style: LyraTypography.small(tokens)
                                        .copyWith(
                                          fontSize: 10.0,
                                          fontWeight: FontWeight.w500,
                                        ),
                                  ),
                                )
                              else
                                Text(
                                  'Artist',
                                  style: LyraTypography.small(
                                    tokens,
                                  ).copyWith(color: tokens.textMuted),
                                ),
                            ],
                          ),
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

class _ArtistListRow extends StatefulWidget {
  final Artist artist;
  final MusicService? musicService;
  final bool isSelected;
  final List<ArtistColumn> orderedVisibleColumns;
  final double textScale;
  final VoidCallback onTap;
  final VoidCallback? onPlayNext;
  final VoidCallback? onAddToQueue;
  final VoidCallback? onManageTags;
  final VoidCallback? onManageArtwork;
  final VoidCallback? onRename;
  final VoidCallback? onDelete;
  final LyraThemeTokens tokens;

  const _ArtistListRow({
    super.key,
    required this.artist,
    this.musicService,
    required this.isSelected,
    required this.orderedVisibleColumns,
    required this.textScale,
    required this.onTap,
    this.onPlayNext,
    this.onAddToQueue,
    this.onManageTags,
    this.onManageArtwork,
    this.onRename,
    this.onDelete,
    required this.tokens,
  });

  @override
  State<_ArtistListRow> createState() => _ArtistListRowState();
}

class _ArtistListRowState extends State<_ArtistListRow> {
  bool _isHovered = false;

  String _formatDate(DateTime? dt) {
    if (dt == null) return '-';
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  Widget _buildCell(ArtistColumn col, LyraThemeTokens tokens) {
    final artist = widget.artist;
    switch (col.name) {
      case 'avatar':
        return SizedBox(
          width: col.width ?? 52.0,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Container(
              width: 40.0,
              height: 40.0,
              decoration: BoxDecoration(
                color: tokens.secondary,
                shape: BoxShape.circle,
                border: Border.all(color: tokens.border, width: 1.0),
              ),
              clipBehavior: Clip.antiAlias,
              child: LyraCoverImage(
                entityKey: artist.id.isNotEmpty ? 'artist:${artist.id}' : null,
                loader: widget.musicService != null && artist.id.isNotEmpty
                    ? () => widget.musicService!.getArtistCover(artist.id)
                    : null,
                revisionListenable: widget.musicService?.coverRevision,
                width: 40.0,
                height: 40.0,
                borderRadius: BorderRadius.circular(20.0),
                fallback: Center(
                  child: Icon(
                    LucideIcons.mic,
                    size: 18.0,
                    color: tokens.primary,
                  ),
                ),
              ),
            ),
          ),
        );
      case 'name':
        return Expanded(
          flex: col.flex ?? 5,
          child: Text(
            artist.displayName,
            style: LyraTypography.p(
              tokens,
            ).copyWith(fontWeight: FontWeight.w500),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        );
      case 'role':
        return SizedBox(
          width: (col.width ?? 120.0) * widget.textScale,
          child: Align(
            alignment: Alignment.centerRight,
            child: artist.role != null && artist.role!.trim().isNotEmpty
                ? LyraBadge.secondary(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6.0,
                      vertical: 2.0,
                    ),
                    child: Text(
                      artist.role!,
                      style: LyraTypography.small(
                        tokens,
                      ).copyWith(fontSize: 10.5, fontWeight: FontWeight.w500),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  )
                : Text(
                    'Artist',
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(color: tokens.textMuted),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
          ),
        );
      case 'musicbrainzId':
        return Expanded(
          flex: col.flex ?? 4,
          child: Text(
            artist.musicbrainzId != null &&
                    artist.musicbrainzId!.trim().isNotEmpty
                ? artist.musicbrainzId!
                : '-',
            style: LyraTypography.mono(
              tokens,
              fontSize: 11.0,
            ).copyWith(color: tokens.textMuted),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        );
      case 'spotifyId':
        return Expanded(
          flex: col.flex ?? 3,
          child: Text(
            artist.spotifyId != null && artist.spotifyId!.trim().isNotEmpty
                ? artist.spotifyId!
                : '-',
            style: LyraTypography.mono(
              tokens,
              fontSize: 11.0,
            ).copyWith(color: tokens.textMuted),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        );
      case 'ytmId':
        return Expanded(
          flex: col.flex ?? 3,
          child: Text(
            artist.ytmId != null && artist.ytmId!.trim().isNotEmpty
                ? artist.ytmId!
                : '-',
            style: LyraTypography.mono(
              tokens,
              fontSize: 11.0,
            ).copyWith(color: tokens.textMuted),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        );
      case 'createdAt':
        return SizedBox(
          width: (col.width ?? 108.0) * widget.textScale,
          child: Align(
            alignment: Alignment.centerRight,
            child: Text(
              _formatDate(artist.createdAt),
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
    final artist = widget.artist;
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
              child: const Text('Edit Images...'),
            ),
          if (artist.id.isNotEmpty)
            ShadContextMenuItem(
              leading: const Icon(LucideIcons.copy, size: 16.0),
              onPressed: () => copyEntityHashToClipboard(
                context,
                value: artist.id,
                label: 'Artist Hash',
              ),
              child: Text('Copy Hash (${shortEntityHash(artist.id)})'),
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
