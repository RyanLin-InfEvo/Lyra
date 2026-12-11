// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals, setEquals;
import 'package:flutter/material.dart' show ReorderableListView;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_badge.dart';
import '../../design_system/widgets/lyra_splitter.dart';
import '../../design_system/widgets/lyra_tooltip.dart';
import '../../widgets/draggable_columns_overlay.dart';
import '../../widgets/lyra_local_image.dart';
import '../common/batch_action_toolbar.dart';
import '../common/context_menu_coordinator.dart';
import '../common/entity_context_menu.dart';
import '../common/library_view_mode_toggle.dart';
import '../models/album.dart';
import '../models/artist.dart';
import '../models/track.dart';
import '../services/music_service.dart';
import '../settings/services/preferences_service.dart';
import 'artist_split_pane.dart';

export 'artist_split_pane.dart'
    show
        ArtistAlbumRelease,
        ArtistReleaseItem,
        ArtistSingleRelease,
        ArtistSplitData,
        resolveArtistSplitReleases;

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

/// Responsive view of musical artists and ensembles supporting Card, List, and
/// Apple Music–inspired Split layouts with independent column preferences and
/// desktop multi-selection.
class ArtistsView extends StatefulWidget {
  final List<Artist> artists;
  final MusicService? musicService;
  final ValueChanged<Artist>? onArtistSelected;
  final ValueChanged<Artist>? onPlayArtist;
  final ValueChanged<Artist>? onShuffleArtist;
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
  final ArtistViewMode? viewMode;
  final ValueChanged<ArtistViewMode>? onViewModeChanged;
  final bool? showHeader;
  final bool? showSplitHeader;
  final PreferencesService? preferencesService;

  /// Optional artist ID initially focused inside Split View's detail pane.
  final String? initialSplitArtistId;

  /// Monotonically incremented token forcing re-sync to [initialSplitArtistId]
  /// (for example, returning from an album detail page after transient filters).
  final int splitArtistRestoreRevision;

  /// Whether the full-screen Now Playing overlay is currently expanded.
  final bool isNowPlayingExpanded;

  /// Notified whenever the user picks a different active artist in Split View.
  final ValueChanged<Artist?>? onSplitArtistChanged;

  /// Supplies resolved albums and tracks for the active artist in Split View.
  final ArtistSplitData Function(Artist artist)? artistSplitDataBuilder;

  final void Function(Artist artist, Album album)? onSplitAlbumSelected;
  final void Function(Album album, List<Track> tracks)? onPlayAlbum;
  final ValueChanged<Album>? onPlayNextAlbum;
  final ValueChanged<Album>? onAddToQueueAlbum;
  final ValueChanged<Album>? onManageAlbumTags;
  final ValueChanged<Album>? onManageAlbumArtwork;
  final ValueChanged<Album>? onEditAlbum;
  final ValueChanged<Album>? onDeleteAlbum;
  final void Function(Track track, List<Track> contextTracks)? onPlayTrack;
  final ValueChanged<Track>? onPlayNextTrack;
  final ValueChanged<Track>? onAddToQueueTrack;
  final ValueChanged<Track>? onInspectAudio;
  final ValueChanged<Track>? onManageTrackTags;
  final ValueChanged<Track>? onAssignTrackWork;
  final Track? currentTrack;
  final bool isPlaying;
  final VoidCallback? onTogglePlay;

  /// Minimum viewport width required to present both panes side-by-side.
  static const double minSplitLayoutWidth = 680.0;
  static const double _minDetailPaneWidth = 360.0;
  static const double _splitterHitWidth = 8.0;

  const ArtistsView({
    super.key,
    required this.artists,
    this.musicService,
    this.onArtistSelected,
    this.onPlayArtist,
    this.onShuffleArtist,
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
    this.showHeader,
    this.showSplitHeader,
    this.preferencesService,
    this.initialSplitArtistId,
    this.splitArtistRestoreRevision = 0,
    this.isNowPlayingExpanded = false,
    this.onSplitArtistChanged,
    this.artistSplitDataBuilder,
    this.onSplitAlbumSelected,
    this.onPlayAlbum,
    this.onPlayNextAlbum,
    this.onAddToQueueAlbum,
    this.onManageAlbumTags,
    this.onManageAlbumArtwork,
    this.onEditAlbum,
    this.onDeleteAlbum,
    this.onPlayTrack,
    this.onPlayNextTrack,
    this.onAddToQueueTrack,
    this.onInspectAudio,
    this.onManageTrackTags,
    this.onAssignTrackWork,
    this.currentTrack,
    this.isPlaying = false,
    this.onTogglePlay,
  });

  @override
  State<ArtistsView> createState() => _ArtistsViewState();
}

class _ArtistsViewState extends State<ArtistsView> {
  final Set<String> _selectedArtistIds = {};
  String? _selectionAnchorId;
  String? _splitActiveArtistId;
  bool _isModifierSelectionActive = false;
  bool _isWideSplitLayout = false;
  bool _isDraggingSplitPane = false;
  late ArtistViewMode _localViewMode;
  late bool _localShowHeader;
  late bool _localShowSplitHeader;
  late List<ArtistColumn> _columnOrder;
  late Set<ArtistColumn> _visibleColumns;
  late List<ArtistColumn> _splitColumnOrder;
  late Set<ArtistColumn> _splitVisibleColumns;
  late final OverlayPortalController _columnsOverlayController;
  late final ValueNotifier<Offset> _columnsPositionNotifier;
  late final OverlayPortalController _splitWideColumnsOverlayController;
  late final OverlayPortalController _splitNarrowColumnsOverlayController;
  late final ValueNotifier<Offset> _splitColumnsPositionNotifier;
  late final ValueNotifier<double> _splitPaneWidthNotifier;
  late final ScrollController _splitListScrollController;
  late final FocusScopeNode _detailPaneFocusNode;

  bool get _isAnySplitColumnsOverlayShowing =>
      _splitWideColumnsOverlayController.isShowing ||
      _splitNarrowColumnsOverlayController.isShowing;

  void _hideAllSplitColumnsOverlays() {
    if (_splitWideColumnsOverlayController.isShowing) {
      _splitWideColumnsOverlayController.hide();
    }
    if (_splitNarrowColumnsOverlayController.isShowing) {
      _splitNarrowColumnsOverlayController.hide();
    }
  }

  ArtistViewMode get _effectiveViewMode => widget.viewMode ?? _localViewMode;
  bool get _effectiveShowHeader => widget.showHeader ?? _localShowHeader;
  bool get _effectiveShowSplitHeader =>
      widget.showSplitHeader ?? _localShowSplitHeader;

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

  static Set<ArtistColumn> _normalizeVisibleColumns(
    Set<String>? saved, {
    required Set<ArtistColumn> defaults,
  }) {
    if (saved == null || saved.isEmpty) {
      return Set<ArtistColumn>.from(defaults);
    }
    final byName = {for (final c in ArtistColumn.values) c.name: c};
    final result = <ArtistColumn>{
      for (final name in saved)
        if (byName[name] != null) byName[name]!,
    };
    if (result.isEmpty) {
      result.addAll(defaults);
    }
    for (final col in ArtistColumn.values) {
      if (col.isMandatory) {
        result.add(col);
      }
    }
    return result;
  }

  bool _syncColumnsFromPreferences() {
    final prefs = widget.preferencesService;
    if (prefs == null) return false;
    final nextOrder = _normalizeColumnOrder(prefs.getArtistColumnOrder());
    final nextVisible = _normalizeVisibleColumns(
      prefs.getArtistVisibleColumns(),
      defaults: ArtistColumn.defaultVisibleColumns,
    );
    final nextSplitOrder = _normalizeColumnOrder(
      prefs.getArtistSplitColumnOrder(),
    );
    final nextSplitVisible = _normalizeVisibleColumns(
      prefs.getArtistSplitVisibleColumns(),
      defaults: ArtistColumn.defaultSplitVisibleColumns,
    );
    final changed =
        !listEquals(_columnOrder, nextOrder) ||
        !setEquals(_visibleColumns, nextVisible) ||
        !listEquals(_splitColumnOrder, nextSplitOrder) ||
        !setEquals(_splitVisibleColumns, nextSplitVisible);
    if (changed) {
      _columnOrder = nextOrder;
      _visibleColumns = nextVisible;
      _splitColumnOrder = nextSplitOrder;
      _splitVisibleColumns = nextSplitVisible;
    }
    if (!_isDraggingSplitPane &&
        _splitPaneWidthNotifier.value != prefs.artistSplitPaneWidth) {
      _splitPaneWidthNotifier.value = prefs.artistSplitPaneWidth;
    }
    return changed;
  }

  void _toggleColumn(ArtistColumn column, {required bool isSplitPane}) {
    if (column.isMandatory) return;
    final current = isSplitPane ? _splitVisibleColumns : _visibleColumns;
    final next = Set<ArtistColumn>.from(current);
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
      if (isSplitPane) {
        _splitVisibleColumns = next;
      } else {
        _visibleColumns = next;
      }
    });
    final serialized = next.map((c) => c.name).toSet();
    if (isSplitPane) {
      widget.preferencesService?.setArtistSplitVisibleColumns(serialized);
    } else {
      widget.preferencesService?.setArtistVisibleColumns(serialized);
    }
  }

  void _onReorderColumn(
    int oldIndex,
    int newIndex, {
    required bool isSplitPane,
  }) {
    if (newIndex > oldIndex) {
      newIndex -= 1;
    }
    final current = isSplitPane ? _splitColumnOrder : _columnOrder;
    final next = List<ArtistColumn>.from(current);
    final moved = next.removeAt(oldIndex);
    next.insert(newIndex, moved);
    setState(() {
      if (isSplitPane) {
        _splitColumnOrder = next;
      } else {
        _columnOrder = next;
      }
    });
    final serialized = next.map((c) => c.name).toList();
    if (isSplitPane) {
      widget.preferencesService?.setArtistSplitColumnOrder(serialized);
    } else {
      widget.preferencesService?.setArtistColumnOrder(serialized);
    }
  }

  void _resetColumns({required bool isSplitPane}) {
    final defaultOrder = List<ArtistColumn>.from(ArtistColumn.values);
    final defaultVisible = Set<ArtistColumn>.from(
      isSplitPane
          ? ArtistColumn.defaultSplitVisibleColumns
          : ArtistColumn.defaultVisibleColumns,
    );
    setState(() {
      if (isSplitPane) {
        _splitColumnOrder = defaultOrder;
        _splitVisibleColumns = defaultVisible;
      } else {
        _columnOrder = defaultOrder;
        _visibleColumns = defaultVisible;
      }
    });
    final serializedOrder = defaultOrder.map((c) => c.name).toList();
    final serializedVisible = defaultVisible.map((c) => c.name).toSet();
    if (isSplitPane) {
      widget.preferencesService?.setArtistSplitColumnOrder(serializedOrder);
      widget.preferencesService?.setArtistSplitVisibleColumns(
        serializedVisible,
      );
    } else {
      widget.preferencesService?.setArtistColumnOrder(serializedOrder);
      widget.preferencesService?.setArtistVisibleColumns(serializedVisible);
    }
  }

  void _hideInactiveOverlaysPostFrame() {
    final shouldHideList =
        (_effectiveViewMode != ArtistViewMode.list || widget.artists.isEmpty) &&
        _columnsOverlayController.isShowing;
    final shouldHideSplit =
        (_effectiveViewMode != ArtistViewMode.split ||
            widget.artists.isEmpty) &&
        _isAnySplitColumnsOverlayShowing;
    if (!shouldHideList && !shouldHideSplit) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if ((_effectiveViewMode != ArtistViewMode.list ||
              widget.artists.isEmpty) &&
          _columnsOverlayController.isShowing) {
        _columnsOverlayController.hide();
      }
      if ((_effectiveViewMode != ArtistViewMode.split ||
              widget.artists.isEmpty) &&
          _isAnySplitColumnsOverlayShowing) {
        _hideAllSplitColumnsOverlays();
      }
    });
  }

  void _onPreferencesChanged() {
    if (!mounted) return;
    final nextMode =
        widget.viewMode == null && widget.preferencesService != null
        ? widget.preferencesService!.artistsViewMode
        : _localViewMode;
    final nextShowHeader =
        widget.showHeader == null && widget.preferencesService != null
        ? widget.preferencesService!.showArtistsHeader
        : _localShowHeader;
    final nextShowSplitHeader =
        widget.showSplitHeader == null && widget.preferencesService != null
        ? widget.preferencesService!.showArtistSplitHeader
        : _localShowSplitHeader;
    final modeChanged = nextMode != _localViewMode;
    final headerChanged =
        nextShowHeader != _localShowHeader ||
        nextShowSplitHeader != _localShowSplitHeader;
    final columnsChanged = _syncColumnsFromPreferences();
    if (modeChanged || columnsChanged || headerChanged) {
      setState(() {
        _localViewMode = nextMode;
        _localShowHeader = nextShowHeader;
        _localShowSplitHeader = nextShowSplitHeader;
        if (_localViewMode != ArtistViewMode.split) {
          _isWideSplitLayout = false;
        }
      });
    }
    _hideInactiveOverlaysPostFrame();
  }

  void _handleViewModeChanged(ArtistViewMode mode) {
    if (_effectiveViewMode == mode) return;
    if (_columnsOverlayController.isShowing) {
      _columnsOverlayController.hide();
    }
    _hideAllSplitColumnsOverlays();
    LyraContextMenuCoordinator.hideActive();
    setState(() {
      if (widget.viewMode == null) {
        _localViewMode = mode;
      }
      if (mode != ArtistViewMode.split) {
        _isWideSplitLayout = false;
      } else {
        _ensureSplitActiveArtist();
      }
    });
    if (widget.onViewModeChanged != null) {
      widget.onViewModeChanged!(mode);
    } else {
      widget.preferencesService?.setArtistsViewMode(mode);
    }
  }

  void _ensureSplitActiveArtist() {
    if (widget.artists.isEmpty) {
      _splitActiveArtistId = null;
      return;
    }
    if (_splitActiveArtistId != null &&
        widget.artists.any((a) => a.id == _splitActiveArtistId)) {
      return;
    }
    _splitActiveArtistId = widget.artists.first.id;
  }

  Artist? _resolveActiveSplitArtist() {
    if (widget.artists.isEmpty) return null;
    if (_splitActiveArtistId != null) {
      for (final artist in widget.artists) {
        if (artist.id == _splitActiveArtistId) {
          return artist;
        }
      }
    }
    return widget.artists.first;
  }

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
    widget.preferencesService?.addListener(_onPreferencesChanged);
    _columnsOverlayController = OverlayPortalController();
    _columnsPositionNotifier = ValueNotifier<Offset>(Offset.zero);
    _splitWideColumnsOverlayController = OverlayPortalController();
    _splitNarrowColumnsOverlayController = OverlayPortalController();
    _splitColumnsPositionNotifier = ValueNotifier<Offset>(Offset.zero);
    _splitPaneWidthNotifier = ValueNotifier<double>(
      widget.preferencesService?.artistSplitPaneWidth ??
          PreferencesService.defaultArtistSplitPaneWidth,
    );
    _splitListScrollController = ScrollController();
    _detailPaneFocusNode = FocusScopeNode(
      debugLabel: 'artists_split_detail_scope',
    );
    _localViewMode =
        widget.viewMode ??
        widget.preferencesService?.artistsViewMode ??
        ArtistViewMode.card;
    _localShowHeader =
        widget.showHeader ??
        widget.preferencesService?.showArtistsHeader ??
        true;
    _localShowSplitHeader =
        widget.showSplitHeader ??
        widget.preferencesService?.showArtistSplitHeader ??
        true;
    _columnOrder = _normalizeColumnOrder(
      widget.preferencesService?.getArtistColumnOrder(),
    );
    _visibleColumns = _normalizeVisibleColumns(
      widget.preferencesService?.getArtistVisibleColumns(),
      defaults: ArtistColumn.defaultVisibleColumns,
    );
    _splitColumnOrder = _normalizeColumnOrder(
      widget.preferencesService?.getArtistSplitColumnOrder(),
    );
    _splitVisibleColumns = _normalizeVisibleColumns(
      widget.preferencesService?.getArtistSplitVisibleColumns(),
      defaults: ArtistColumn.defaultSplitVisibleColumns,
    );
    _splitActiveArtistId = widget.initialSplitArtistId;
    _ensureSplitActiveArtist();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!TickerMode.valuesOf(context).enabled &&
        (_columnsOverlayController.isShowing ||
            _isAnySplitColumnsOverlayShowing)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || TickerMode.valuesOf(context).enabled) return;
        if (_columnsOverlayController.isShowing) {
          _columnsOverlayController.hide();
        }
        _hideAllSplitColumnsOverlays();
      });
    }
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
      if (widget.showHeader == null) {
        _localShowHeader = widget.preferencesService?.showArtistsHeader ?? true;
      }
      if (widget.showSplitHeader == null) {
        _localShowSplitHeader =
            widget.preferencesService?.showArtistSplitHeader ?? true;
      }
      _syncColumnsFromPreferences();
    }
    if (widget.showHeader != null) {
      if (widget.showHeader != oldWidget.showHeader) {
        _localShowHeader = widget.showHeader!;
      }
    } else if (oldWidget.showHeader != null) {
      _localShowHeader = widget.preferencesService?.showArtistsHeader ?? true;
    }
    if (widget.showSplitHeader != null) {
      if (widget.showSplitHeader != oldWidget.showSplitHeader) {
        _localShowSplitHeader = widget.showSplitHeader!;
      }
    } else if (oldWidget.showSplitHeader != null) {
      _localShowSplitHeader =
          widget.preferencesService?.showArtistSplitHeader ?? true;
    }
    if (widget.viewMode != null && widget.viewMode != oldWidget.viewMode) {
      _localViewMode = widget.viewMode!;
      if (_localViewMode != ArtistViewMode.split) {
        _isWideSplitLayout = false;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) LyraContextMenuCoordinator.hideActive();
      });
    }
    if (widget.initialSplitArtistId != null &&
        (widget.initialSplitArtistId != oldWidget.initialSplitArtistId ||
            widget.splitArtistRestoreRevision !=
                oldWidget.splitArtistRestoreRevision)) {
      _splitActiveArtistId = widget.initialSplitArtistId;
    }
    _hideInactiveOverlaysPostFrame();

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
    _ensureSplitActiveArtist();
  }

  @override
  void dispose() {
    widget.preferencesService?.removeListener(_onPreferencesChanged);
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    _columnsPositionNotifier.dispose();
    _splitColumnsPositionNotifier.dispose();
    _splitPaneWidthNotifier.dispose();
    _splitListScrollController.dispose();
    _detailPaneFocusNode.dispose();
    super.dispose();
  }

  bool get _hasSelection => _selectedArtistIds.isNotEmpty;

  void _clearSelection() {
    _selectedArtistIds.clear();
    _selectionAnchorId = null;
    _isModifierSelectionActive = false;
  }

  bool _isShiftHeld() =>
      HardwareKeyboard.instance.isShiftPressed ||
      HardwareKeyboard.instance.isLogicalKeyPressed(LogicalKeyboardKey.shift) ||
      HardwareKeyboard.instance.isLogicalKeyPressed(
        LogicalKeyboardKey.shiftLeft,
      ) ||
      HardwareKeyboard.instance.isLogicalKeyPressed(
        LogicalKeyboardKey.shiftRight,
      );

  bool _isControlOrMetaHeld() {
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
    return isControl || isMeta;
  }

  bool _isAltHeld() =>
      HardwareKeyboard.instance.isAltPressed ||
      HardwareKeyboard.instance.isLogicalKeyPressed(LogicalKeyboardKey.alt) ||
      HardwareKeyboard.instance.isLogicalKeyPressed(
        LogicalKeyboardKey.altLeft,
      ) ||
      HardwareKeyboard.instance.isLogicalKeyPressed(
        LogicalKeyboardKey.altRight,
      );

  void _ensureSplitRowVisible(int index) {
    if (!_splitListScrollController.hasClients) return;
    final textScale = MediaQuery.textScalerOf(
      context,
    ).scale(1.0).clamp(1.0, 1.5);
    final rowExtent = 48.0 * textScale;
    final rowTop = index == 0 ? 0.0 : LyraSpacing.xs + index * rowExtent;
    final rowBottom = rowTop + rowExtent;
    final position = _splitListScrollController.position;
    if (rowTop < position.pixels) {
      _splitListScrollController.jumpTo(
        rowTop.clamp(position.minScrollExtent, position.maxScrollExtent),
      );
    } else if (rowBottom > position.pixels + position.viewportDimension) {
      final target = rowBottom - position.viewportDimension;
      _splitListScrollController.jumpTo(
        target.clamp(position.minScrollExtent, position.maxScrollExtent),
      );
    }
  }

  bool _handleKeyEvent(KeyEvent event) {
    final isArrowKey =
        event.logicalKey == LogicalKeyboardKey.arrowDown ||
        event.logicalKey == LogicalKeyboardKey.arrowUp;
    if (event is! KeyDownEvent && !(isArrowKey && event is KeyRepeatEvent)) {
      return false;
    }
    if (!mounted ||
        widget.isNowPlayingExpanded ||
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
      if (_isAnySplitColumnsOverlayShowing) {
        _hideAllSplitColumnsOverlays();
        return true;
      }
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

    final isControlOrMeta = _isControlOrMetaHeld();
    final isShift = _isShiftHeld();
    final isAlt = _isAltHeld();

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

    if (_effectiveViewMode == ArtistViewMode.split &&
        _isWideSplitLayout &&
        !isControlOrMeta &&
        !isShift &&
        !isAlt &&
        !_isAnySplitColumnsOverlayShowing &&
        !_columnsOverlayController.isShowing &&
        !LyraContextMenuCoordinator.hasActive &&
        !_detailPaneFocusNode.hasFocus &&
        widget.artists.isNotEmpty &&
        isArrowKey) {
      final active = _resolveActiveSplitArtist();
      final currentIndex = active == null
          ? 0
          : widget.artists.indexWhere((a) => a.id == active.id);
      final delta = event.logicalKey == LogicalKeyboardKey.arrowDown ? 1 : -1;
      final baseIndex = currentIndex < 0 ? 0 : currentIndex;
      final nextIndex = (baseIndex + delta).clamp(0, widget.artists.length - 1);
      if (nextIndex == currentIndex) {
        return false;
      }
      final nextArtist = widget.artists[nextIndex];
      setState(() {
        _splitActiveArtistId = nextArtist.id;
        _selectedArtistIds
          ..clear()
          ..add(nextArtist.id);
        _selectionAnchorId = nextArtist.id;
        _isModifierSelectionActive = false;
      });
      _ensureSplitRowVisible(nextIndex);
      widget.onSplitArtistChanged?.call(nextArtist);
      return true;
    }

    return false;
  }

  void _handleArtistTap(Artist artist, {bool stayInSplitPane = false}) {
    final isShift = _isShiftHeld();
    final isControlOrMeta = _isControlOrMetaHeld();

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

    if (stayInSplitPane) {
      final changed = _splitActiveArtistId != artist.id;
      setState(() {
        _splitActiveArtistId = artist.id;
        _selectedArtistIds
          ..clear()
          ..add(artist.id);
        _selectionAnchorId = artist.id;
        _isModifierSelectionActive = false;
      });
      if (changed) {
        widget.onSplitArtistChanged?.call(artist);
      }
      return;
    }

    // Normal click: navigates via widget.onArtistSelected and single-selects.
    setState(() {
      if (_effectiveViewMode == ArtistViewMode.split) {
        _splitActiveArtistId = artist.id;
      }
      _selectedArtistIds
        ..clear()
        ..add(artist.id);
      _selectionAnchorId = artist.id;
      _isModifierSelectionActive = false;
    });
    if (_effectiveViewMode == ArtistViewMode.split) {
      widget.onSplitArtistChanged?.call(artist);
    }

    widget.onArtistSelected?.call(artist);
  }

  double _requiredArtistTableWidth(
    List<ArtistColumn> orderedVisible,
    double textScale, {
    required bool isSplitPane,
  }) {
    final horizontalPadding = isSplitPane ? LyraSpacing.md : LyraSpacing.xl;
    final colGap = isSplitPane ? 8.0 : 12.0;
    final avatarColWidth = isSplitPane ? 40.0 : 52.0;
    final flexMinUnit = isSplitPane ? 24.0 : 32.0;

    var width =
        horizontalPadding * 2 +
        (orderedVisible.length > 1
            ? (orderedVisible.length - 1) * colGap
            : 0.0);
    for (final col in orderedVisible) {
      if (col == ArtistColumn.avatar) {
        width += avatarColWidth;
      } else if (col.width != null) {
        width += col.width! * textScale;
      } else {
        width += (col.flex ?? 1) * flexMinUnit * textScale;
      }
    }
    return width;
  }

  Widget _buildArtistHeaderCell(
    ArtistColumn col,
    TextStyle headerStyle,
    double textScale, {
    required bool isSplitPane,
  }) {
    final avatarColWidth = isSplitPane ? 40.0 : 52.0;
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
    if (col == ArtistColumn.avatar) {
      return SizedBox(width: avatarColWidth, child: content);
    }
    if (col.width != null) {
      return SizedBox(width: col.width! * textScale, child: content);
    }
    return Expanded(flex: col.flex ?? 1, child: content);
  }

  Widget _buildArtistListTable(
    LyraThemeTokens tokens, {
    required bool isSplitPane,
    required bool isWideSplitLayout,
    String? activeSplitArtistId,
  }) {
    final textScale = MediaQuery.textScalerOf(
      context,
    ).scale(1.0).clamp(1.0, 1.5);
    final headerStyle = LyraTypography.small(
      tokens,
    ).copyWith(color: tokens.textMuted, fontWeight: FontWeight.bold);
    final columnOrder = isSplitPane ? _splitColumnOrder : _columnOrder;
    final visibleColumns = isSplitPane ? _splitVisibleColumns : _visibleColumns;
    final showHeader = isSplitPane
        ? _effectiveShowSplitHeader
        : _effectiveShowHeader;
    final overlayController = isSplitPane
        ? (isWideSplitLayout
              ? _splitWideColumnsOverlayController
              : _splitNarrowColumnsOverlayController)
        : _columnsOverlayController;
    final positionNotifier = isSplitPane
        ? _splitColumnsPositionNotifier
        : _columnsPositionNotifier;
    final keyPrefix = isSplitPane ? 'artists_split' : 'artists';
    final colKeyPrefix = isSplitPane ? 'artist_split_col' : 'artist_col';
    final horizontalPadding = isSplitPane ? LyraSpacing.md : LyraSpacing.xl;
    final colGap = isSplitPane ? 8.0 : 12.0;
    final rowExtent = (isSplitPane ? 48.0 : 60.0) * textScale;

    final orderedVisible = [
      for (final col in columnOrder)
        if (visibleColumns.contains(col)) col,
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final requiredWidth = _requiredArtistTableWidth(
          orderedVisible,
          textScale,
          isSplitPane: isSplitPane,
        );
        final effectiveWidth = math.max(constraints.maxWidth, requiredWidth);
        final needsHorizontalScroll = requiredWidth > constraints.maxWidth;

        return SingleChildScrollView(
          key: ValueKey('${keyPrefix}_hscroll'),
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
                  key: Key('${keyPrefix}_table_header_context_menu'),
                  controller: overlayController,
                  positionNotifier: positionNotifier,
                  estimatedCardHeight: 60.0 + columnOrder.length * 36.0,
                  onReset: () => _resetColumns(isSplitPane: isSplitPane),
                  cardKey: Key('${keyPrefix}_columns_window'),
                  headerKey: Key('${keyPrefix}_columns_window_header'),
                  resetKey: Key('${keyPrefix}_columns_reset_button'),
                  closeKey: Key('${keyPrefix}_columns_close_button'),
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
                    itemCount: columnOrder.length,
                    onReorder: (oldIndex, newIndex) => _onReorderColumn(
                      oldIndex,
                      newIndex,
                      isSplitPane: isSplitPane,
                    ),
                    itemBuilder: (context, index) {
                      final col = columnOrder[index];
                      final isVisible = visibleColumns.contains(col);
                      final canToggle =
                          !col.isMandatory &&
                          (!isVisible || visibleColumns.length > 1);
                      return DraggableColumnMenuItem(
                        key: Key('${colKeyPrefix}_menu_${col.name}'),
                        checkboxKey: Key(
                          '${colKeyPrefix}_checkbox_${col.name}',
                        ),
                        index: index,
                        label: col.label,
                        isVisible: isVisible,
                        canToggle: canToggle,
                        isMandatory: col.isMandatory,
                        tokens: tokens,
                        onToggle: () =>
                            _toggleColumn(col, isSplitPane: isSplitPane),
                      );
                    },
                  ),
                  child: showHeader
                      ? Container(
                          key: Key('${keyPrefix}_table_header'),
                          padding: EdgeInsets.symmetric(
                            horizontal: horizontalPadding,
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
                                if (i > 0) SizedBox(width: colGap),
                                _buildArtistHeaderCell(
                                  orderedVisible[i],
                                  headerStyle,
                                  textScale,
                                  isSplitPane: isSplitPane,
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
                      key: Key('${keyPrefix}_list_view'),
                      controller: isSplitPane
                          ? _splitListScrollController
                          : null,
                      padding: const EdgeInsets.symmetric(
                        vertical: LyraSpacing.xs,
                      ),
                      itemCount: widget.artists.length,
                      itemExtent: rowExtent,
                      itemBuilder: (context, index) {
                        final artist = widget.artists[index];
                        final isActiveSplit =
                            isWideSplitLayout &&
                            activeSplitArtistId == artist.id;
                        final isMultiSelected =
                            _selectedArtistIds.contains(artist.id) &&
                            _isModifierSelectionActive;
                        final isSelected = isWideSplitLayout
                            ? (isMultiSelected || isActiveSplit)
                            : _selectedArtistIds.contains(artist.id);
                        final rowKeySuffix = artist.id.isNotEmpty
                            ? artist.id
                            : 'idx_$index';
                        return _ArtistListRow(
                          key: ValueKey(
                            isSplitPane
                                ? 'artist_split_row_$rowKeySuffix'
                                : 'artist_row_$rowKeySuffix',
                          ),
                          artist: artist,
                          musicService: widget.musicService,
                          isSelected: isSelected,
                          showLeadingAccent: isActiveSplit && !isMultiSelected,
                          isCompact: isSplitPane,
                          orderedVisibleColumns: orderedVisible,
                          textScale: textScale,
                          onTap: () => _handleArtistTap(
                            artist,
                            stayInSplitPane: isWideSplitLayout,
                          ),
                          onActivate:
                              isWideSplitLayout &&
                                  isActiveSplit &&
                                  !isMultiSelected &&
                                  widget.onArtistSelected != null
                              ? () => widget.onArtistSelected!(artist)
                              : null,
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

  Widget _buildArtistSplitView(LyraThemeTokens tokens) {
    final activeArtist = _resolveActiveSplitArtist();

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide =
            constraints.maxWidth >= ArtistsView.minSplitLayoutWidth &&
            activeArtist != null;
        if (isWide != _isWideSplitLayout) {
          final staleController = isWide
              ? _splitNarrowColumnsOverlayController
              : _splitWideColumnsOverlayController;
          if (staleController.isShowing) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && staleController.isShowing) {
                staleController.hide();
              }
            });
          }
        }
        _isWideSplitLayout = isWide;

        if (!isWide) {
          return _buildArtistListTable(
            tokens,
            isSplitPane: true,
            isWideSplitLayout: false,
          );
        }

        final maxPaneWidth = math.max(
          PreferencesService.minArtistSplitPaneWidth,
          math.min(
            PreferencesService.maxArtistSplitPaneWidth,
            constraints.maxWidth -
                ArtistsView._minDetailPaneWidth -
                ArtistsView._splitterHitWidth,
          ),
        );
        final splitData =
            widget.artistSplitDataBuilder?.call(activeArtist) ??
            ArtistSplitData.empty;

        return Row(
          key: const Key('artists_split_view'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ValueListenableBuilder<double>(
              valueListenable: _splitPaneWidthNotifier,
              builder: (context, rawWidth, child) {
                final clampedWidth = rawWidth.clamp(
                  PreferencesService.minArtistSplitPaneWidth,
                  maxPaneWidth,
                );
                return SizedBox(width: clampedWidth, child: child);
              },
              child: _buildArtistListTable(
                tokens,
                isSplitPane: true,
                isWideSplitLayout: true,
                activeSplitArtistId: activeArtist.id,
              ),
            ),
            LyraSplitter(
              key: const Key('artists_split_divider'),
              hitWidth: ArtistsView._splitterHitWidth,
              onDragStart: () => _isDraggingSplitPane = true,
              onDelta: (delta) {
                _isDraggingSplitPane = true;
                final current = _splitPaneWidthNotifier.value.clamp(
                  PreferencesService.minArtistSplitPaneWidth,
                  maxPaneWidth,
                );
                _splitPaneWidthNotifier.value = (current + delta).clamp(
                  PreferencesService.minArtistSplitPaneWidth,
                  maxPaneWidth,
                );
              },
              onDragEnd: () {
                _isDraggingSplitPane = false;
                widget.preferencesService?.setArtistSplitPaneWidth(
                  _splitPaneWidthNotifier.value,
                );
              },
              onDoubleTap: () {
                _isDraggingSplitPane = false;
                _splitPaneWidthNotifier.value =
                    PreferencesService.defaultArtistSplitPaneWidth;
                widget.preferencesService?.resetArtistSplitPaneWidth();
              },
            ),
            Expanded(
              child: FocusScope(
                node: _detailPaneFocusNode,
                child: ArtistSplitDetailPane(
                  artist: activeArtist,
                  data: splitData,
                  musicService: widget.musicService,
                  tokens: tokens,
                  onOpenArtistDetail: widget.onArtistSelected != null
                      ? () => widget.onArtistSelected!(activeArtist)
                      : null,
                  onPlayAll: widget.onPlayArtist != null
                      ? () => widget.onPlayArtist!(activeArtist)
                      : null,
                  onShuffleAll: widget.onShuffleArtist != null
                      ? () => widget.onShuffleArtist!(activeArtist)
                      : null,
                  onPlayNextArtist: widget.onPlayNextArtist != null
                      ? () => widget.onPlayNextArtist!(activeArtist)
                      : null,
                  onAddToQueueArtist: widget.onAddToQueueArtist != null
                      ? () => widget.onAddToQueueArtist!(activeArtist)
                      : null,
                  onManageArtistTags: widget.onManageTags != null
                      ? () => widget.onManageTags!(activeArtist)
                      : null,
                  onManageArtistArtwork: widget.onManageArtwork != null
                      ? () => widget.onManageArtwork!(activeArtist)
                      : null,
                  onRenameArtist: widget.onRenameArtist != null
                      ? () => widget.onRenameArtist!(activeArtist)
                      : null,
                  onDeleteArtist: widget.onDeleteArtist != null
                      ? () => widget.onDeleteArtist!(activeArtist)
                      : null,
                  onAlbumSelected: widget.onSplitAlbumSelected != null
                      ? (album) =>
                            widget.onSplitAlbumSelected!(activeArtist, album)
                      : null,
                  onPlayAlbum: widget.onPlayAlbum,
                  onPlayNextAlbum: widget.onPlayNextAlbum,
                  onAddToQueueAlbum: widget.onAddToQueueAlbum,
                  onManageAlbumTags: widget.onManageAlbumTags,
                  onManageAlbumArtwork: widget.onManageAlbumArtwork,
                  onEditAlbum: widget.onEditAlbum,
                  onDeleteAlbum: widget.onDeleteAlbum,
                  onPlayTrack: widget.onPlayTrack,
                  onPlayNextTrack: widget.onPlayNextTrack,
                  onAddToQueueTrack: widget.onAddToQueueTrack,
                  onInspectAudio: widget.onInspectAudio,
                  onManageTrackTags: widget.onManageTrackTags,
                  onAssignTrackWork: widget.onAssignTrackWork,
                  currentTrack: widget.currentTrack,
                  isPlaying: widget.isPlaying,
                  onTogglePlay: widget.onTogglePlay,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildArtistCardGrid(LyraThemeTokens tokens) {
    return NotificationListener<ScrollStartNotification>(
      onNotification: (_) {
        LyraContextMenuCoordinator.hideActive();
        return false;
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final textScaler = MediaQuery.textScalerOf(context);
          const horizontalPadding = LyraSpacing.lg;
          const spacing = LyraSpacing.sm;
          const cardPadding = LyraSpacing.md;
          const cardBorderWidth = 1.5;
          const maxCardWidth = 208.0;
          final availableWidth = math.max(
            120.0,
            constraints.maxWidth - horizontalPadding * 2,
          );
          final crossAxisCount =
              ((availableWidth + spacing) / (maxCardWidth + spacing))
                  .ceil()
                  .clamp(2, 8);
          final tileWidth =
              (availableWidth - spacing * (crossAxisCount - 1)) /
              crossAxisCount;
          final avatarDiameter = math.max(
            48.0,
            tileWidth - (cardPadding + cardBorderWidth) * 2,
          );
          final titleHeight = (textScaler.scale(15.0) * 1.3).ceilToDouble();
          final subtitleHeight = (textScaler.scale(12.0) * 1.35).ceilToDouble();
          final textBlockHeight =
              LyraSpacing.md + titleHeight + 2.0 + subtitleHeight + 6.0;
          final mainAxisExtent =
              (cardPadding + cardBorderWidth) * 2 +
              avatarDiameter +
              textBlockHeight;

          return GridView.builder(
            key: const Key('artists_card_grid'),
            padding: const EdgeInsets.fromLTRB(
              horizontalPadding,
              LyraSpacing.xs,
              horizontalPadding,
              LyraSpacing.xl,
            ),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              crossAxisSpacing: spacing,
              mainAxisSpacing: LyraSpacing.md,
              mainAxisExtent: mainAxisExtent,
            ),
            itemCount: widget.artists.length,
            itemBuilder: (context, index) {
              final artist = widget.artists[index];
              final isSelected = _selectedArtistIds.contains(artist.id);
              return _ArtistCard(
                key: ValueKey(
                  artist.id.isNotEmpty
                      ? 'artist_card_item_${artist.id}'
                      : 'artist_card_item_idx_$index',
                ),
                artist: artist,
                musicService: widget.musicService,
                isSelected: isSelected,
                onTap: () => _handleArtistTap(artist),
                onPlay: widget.onPlayArtist != null
                    ? () => widget.onPlayArtist!(artist)
                    : null,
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

    final Widget content = switch (_effectiveViewMode) {
      ArtistViewMode.list => _buildArtistListTable(
        tokens,
        isSplitPane: false,
        isWideSplitLayout: false,
      ),
      ArtistViewMode.split => _buildArtistSplitView(tokens),
      ArtistViewMode.card => _buildArtistCardGrid(tokens),
    };

    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            GestureDetector(
              key: const Key('artists_view_header'),
              behavior: HitTestBehavior.opaque,
              onSecondaryTapDown:
                  _effectiveViewMode != ArtistViewMode.card &&
                      widget.artists.isNotEmpty
                  ? (details) {
                      final isSplit =
                          _effectiveViewMode == ArtistViewMode.split;
                      final controller = isSplit
                          ? (_isWideSplitLayout
                                ? _splitWideColumnsOverlayController
                                : _splitNarrowColumnsOverlayController)
                          : _columnsOverlayController;
                      final positionNotifier = isSplit
                          ? _splitColumnsPositionNotifier
                          : _columnsPositionNotifier;
                      final count = isSplit
                          ? _splitColumnOrder.length
                          : _columnOrder.length;
                      DraggableColumnsOverlay.showAt(
                        controller: controller,
                        positionNotifier: positionNotifier,
                        globalPosition: details.globalPosition,
                        context: context,
                        estimatedCardHeight: 60.0 + count * 36.0,
                      );
                    }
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
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: LyraSpacing.md),
                    ArtistViewModeToggle(
                      key: const Key('artists_view_mode_toggle'),
                      mode: _effectiveViewMode,
                      onModeChanged: _handleViewModeChanged,
                      listButtonKey: const Key('artists_view_mode_list'),
                      splitButtonKey: const Key('artists_view_mode_split'),
                      cardButtonKey: const Key('artists_view_mode_card'),
                    ),
                  ],
                ),
              ),
            ),

            // Content (List, Split, or Card Grid)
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
                child: content,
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

/// Spotify-inspired frameless circular portrait card calibrated to Lyra's
/// semantic theme tokens and Apple HIG quiet defaults.
class _ArtistCard extends StatefulWidget {
  final Artist artist;
  final MusicService? musicService;
  final VoidCallback onTap;
  final VoidCallback? onPlay;
  final VoidCallback? onPlayNext;
  final VoidCallback? onAddToQueue;
  final VoidCallback? onManageTags;
  final VoidCallback? onManageArtwork;
  final VoidCallback? onRename;
  final VoidCallback? onDelete;
  final LyraThemeTokens tokens;
  final bool isSelected;

  const _ArtistCard({
    super.key,
    required this.artist,
    this.musicService,
    required this.onTap,
    this.onPlay,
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
  final FocusNode _cardFocusNode = FocusNode(debugLabel: 'artist_card');
  final FocusNode _playFocusNode = FocusNode(debugLabel: 'artist_card_play');
  bool _isHovered = false;
  bool _isFocused = false;
  bool _isPlayHovered = false;
  bool _isPlayFocused = false;

  @override
  void dispose() {
    _cardFocusNode.dispose();
    _playFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final artist = widget.artist;
    final isSelected = widget.isSelected;
    final trimmedRole = artist.role?.trim() ?? '';
    final subtitleLabel = trimmedRole.isNotEmpty ? trimmedRole : 'Artist';

    final perf =
        LyraDesignSystemScope.maybeOf(context)?.performance ??
        const LyraPerformanceConfig.high();
    final systemDisable = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final enableHoverMotion = perf.hoverAnimationsEnabled && !systemDisable;
    final transitionDuration = perf.duration(
      LyraAnimation.fast,
      systemDisableAnimations: systemDisable,
    );

    final hoverSurface = tokens.isDark ? tokens.card : tokens.secondary;
    final Color backgroundColor;
    if (isSelected) {
      backgroundColor = tokens.primary.withValues(alpha: 0.12);
    } else if (_isHovered || _isFocused || _isPlayHovered || _isPlayFocused) {
      backgroundColor = hoverSurface;
    } else {
      backgroundColor = hoverSurface.withValues(alpha: 0.0);
    }

    final Color borderColor;
    if (_isFocused) {
      borderColor = tokens.ring;
    } else if (isSelected) {
      borderColor = tokens.primary;
    } else {
      borderColor = tokens.primary.withValues(alpha: 0.0);
    }

    final avatarShadows = perf.shadows(const [
      BoxShadow(
        color: Color(0x33000000),
        blurRadius: 12.0,
        offset: Offset(0, 6),
      ),
    ]);
    final playShadows = perf.shadows(const [
      BoxShadow(
        color: Color(0x40000000),
        blurRadius: 10.0,
        offset: Offset(0, 4),
      ),
    ]);
    final showPlayButton =
        _isHovered || _isFocused || _isPlayHovered || _isPlayFocused;

    return RepaintBoundary(
      child: LyraEntityContextMenu(
        itemsBuilder: (menuContext) => buildArtistContextMenuItems(
          context: menuContext,
          artist: artist,
          tokens: tokens,
          onPlayNext: widget.onPlayNext,
          onAddToQueue: widget.onAddToQueue,
          onManageTags: widget.onManageTags,
          onManageArtwork: widget.onManageArtwork,
          onRename: widget.onRename,
          onDelete: widget.onDelete,
        ),
        child: Semantics(
          button: true,
          selected: isSelected,
          label: '${artist.displayName}, $subtitleLabel',
          onTap: widget.onTap,
          child: MouseRegion(
            opaque: false,
            onEnter: (_) {
              if (_isHovered != true) setState(() => _isHovered = true);
            },
            onExit: (_) {
              if (_isHovered != false) setState(() => _isHovered = false);
            },
            child: FocusableActionDetector(
              focusNode: _cardFocusNode,
              mouseCursor: SystemMouseCursors.click,
              onShowFocusHighlight: (focused) {
                if (_isFocused != focused) setState(() => _isFocused = focused);
              },
              shortcuts: const <ShortcutActivator, Intent>{
                SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
                SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
              },
              actions: <Type, Action<Intent>>{
                ActivateIntent: CallbackAction<ActivateIntent>(
                  onInvoke: (_) {
                    if (!_cardFocusNode.hasPrimaryFocus) return null;
                    widget.onTap();
                    return null;
                  },
                ),
              },
              child: GestureDetector(
                key: Key('artist_card_${artist.id}'),
                behavior: HitTestBehavior.opaque,
                onTap: widget.onTap,
                child: AnimatedContainer(
                  key: Key('artist_card_surface_${artist.id}'),
                  duration: transitionDuration,
                  curve: LyraAnimation.defaultCurve,
                  padding: const EdgeInsets.all(LyraSpacing.md),
                  decoration: BoxDecoration(
                    color: backgroundColor,
                    borderRadius: LyraRadius.xlRadius,
                    border: Border.all(color: borderColor, width: 1.5),
                  ),
                  child: Stack(
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          AspectRatio(
                            aspectRatio: 1.0,
                            child: Stack(
                              key: Key('artist_card_avatar_${artist.id}'),
                              fit: StackFit.expand,
                              children: [
                                DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: tokens.secondary,
                                    shape: BoxShape.circle,
                                    boxShadow: avatarShadows.isEmpty
                                        ? null
                                        : avatarShadows,
                                  ),
                                  child: ClipOval(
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
                                      fallback: LayoutBuilder(
                                        builder: (context, constraints) {
                                          final iconSize =
                                              (constraints.maxWidth * 0.34)
                                                  .clamp(24.0, 56.0);
                                          return Center(
                                            child: Icon(
                                              LucideIcons.mic,
                                              size: iconSize,
                                              color: tokens.primary,
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                  ),
                                ),
                                IgnorePointer(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: tokens.borderSubtle,
                                        width: 1.0,
                                      ),
                                    ),
                                  ),
                                ),
                                if (widget.onPlay != null)
                                  Positioned(
                                    right: LyraSpacing.sm,
                                    bottom: LyraSpacing.sm,
                                    child: IgnorePointer(
                                      ignoring: !showPlayButton,
                                      child: AnimatedSlide(
                                        offset:
                                            showPlayButton || !enableHoverMotion
                                            ? Offset.zero
                                            : const Offset(0.0, 0.16),
                                        duration: transitionDuration,
                                        curve: LyraAnimation.defaultCurve,
                                        child: AnimatedOpacity(
                                          opacity: showPlayButton ? 1.0 : 0.0,
                                          duration: transitionDuration,
                                          curve: LyraAnimation.defaultCurve,
                                          child: Semantics(
                                            button: true,
                                            label: 'Play ${artist.displayName}',
                                            onTap: widget.onPlay,
                                            child: LyraTooltip(
                                              message:
                                                  'Play ${artist.displayName}',
                                              child: MouseRegion(
                                                opaque: false,
                                                onEnter: (_) {
                                                  if (_isPlayHovered != true) {
                                                    setState(
                                                      () =>
                                                          _isPlayHovered = true,
                                                    );
                                                  }
                                                },
                                                onExit: (_) {
                                                  if (_isPlayHovered != false) {
                                                    setState(
                                                      () => _isPlayHovered =
                                                          false,
                                                    );
                                                  }
                                                },
                                                child: FocusableActionDetector(
                                                  focusNode: _playFocusNode,
                                                  mouseCursor:
                                                      SystemMouseCursors.click,
                                                  onShowFocusHighlight:
                                                      (focused) {
                                                        if (_isPlayFocused !=
                                                            focused) {
                                                          setState(
                                                            () =>
                                                                _isPlayFocused =
                                                                    focused,
                                                          );
                                                        }
                                                      },
                                                  shortcuts:
                                                      const <
                                                        ShortcutActivator,
                                                        Intent
                                                      >{
                                                        SingleActivator(
                                                          LogicalKeyboardKey
                                                              .enter,
                                                        ): ActivateIntent(),
                                                        SingleActivator(
                                                          LogicalKeyboardKey
                                                              .space,
                                                        ): ActivateIntent(),
                                                      },
                                                  actions: <Type, Action<Intent>>{
                                                    ActivateIntent:
                                                        CallbackAction<
                                                          ActivateIntent
                                                        >(
                                                          onInvoke: (_) {
                                                            if (!_playFocusNode
                                                                .hasPrimaryFocus) {
                                                              return null;
                                                            }
                                                            widget.onPlay!();
                                                            return null;
                                                          },
                                                        ),
                                                  },
                                                  child: GestureDetector(
                                                    key: Key(
                                                      'artist_card_play_${artist.id}',
                                                    ),
                                                    behavior:
                                                        HitTestBehavior.opaque,
                                                    onTap: widget.onPlay,
                                                    child: Container(
                                                      width: 40.0,
                                                      height: 40.0,
                                                      decoration: BoxDecoration(
                                                        color: _isPlayHovered
                                                            ? tokens.primary
                                                                  .withValues(
                                                                    alpha: 0.9,
                                                                  )
                                                            : tokens.primary,
                                                        shape: BoxShape.circle,
                                                        border: _isPlayFocused
                                                            ? tokens
                                                                  .focusedRingBorder(
                                                                    width: 1.5,
                                                                  )
                                                            : null,
                                                        boxShadow:
                                                            playShadows.isEmpty
                                                            ? null
                                                            : playShadows,
                                                      ),
                                                      child: Center(
                                                        child: Transform.translate(
                                                          offset: const Offset(
                                                            1.5,
                                                            0.0,
                                                          ),
                                                          child: Icon(
                                                            LucideIcons.play,
                                                            size: 18.0,
                                                            color: tokens
                                                                .primaryForeground,
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: LyraSpacing.md),
                          Text(
                            artist.displayName,
                            style: LyraTypography.h4(
                              tokens,
                            ).copyWith(height: 1.3),
                            textAlign: TextAlign.left,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2.0),
                          Text(
                            subtitleLabel,
                            style: LyraTypography.small(tokens).copyWith(
                              color:
                                  (isSelected ||
                                      _isHovered ||
                                      _isFocused ||
                                      _isPlayHovered ||
                                      _isPlayFocused)
                                  ? Color.lerp(
                                      tokens.textMuted,
                                      tokens.text,
                                      0.35,
                                    )
                                  : tokens.textMuted,
                              height: 1.35,
                            ),
                            textAlign: TextAlign.left,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                      if (isSelected)
                        Positioned(
                          top: 0,
                          right: 0,
                          child: IgnorePointer(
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
                        ),
                    ],
                  ),
                ),
              ),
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
  final bool showLeadingAccent;
  final bool isCompact;
  final List<ArtistColumn> orderedVisibleColumns;
  final double textScale;
  final VoidCallback onTap;
  final VoidCallback? onActivate;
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
    this.showLeadingAccent = false,
    this.isCompact = false,
    required this.orderedVisibleColumns,
    required this.textScale,
    required this.onTap,
    this.onActivate,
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
  final FocusNode _focusNode = FocusNode(debugLabel: 'artist_list_row');
  bool _isHovered = false;
  bool _isFocused = false;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  String _formatDate(DateTime? dt) {
    if (dt == null) return '-';
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  Widget _buildCell(ArtistColumn col, LyraThemeTokens tokens) {
    final artist = widget.artist;
    final mutedInk = (widget.isSelected || _isHovered || _isFocused)
        ? Color.lerp(tokens.textMuted, tokens.text, 0.35)!
        : tokens.textMuted;
    final avatarColWidth = widget.isCompact ? 40.0 : (col.width ?? 52.0);
    final avatarSize = widget.isCompact ? 32.0 : 40.0;
    final avatarIconSize = widget.isCompact ? 15.0 : 18.0;

    switch (col.name) {
      case 'avatar':
        return SizedBox(
          width: avatarColWidth,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Container(
              width: avatarSize,
              height: avatarSize,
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
                width: avatarSize,
                height: avatarSize,
                borderRadius: BorderRadius.circular(avatarSize / 2),
                fallback: Center(
                  child: Icon(
                    LucideIcons.mic,
                    size: avatarIconSize,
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
            style: LyraTypography.p(tokens).copyWith(
              fontWeight: widget.showLeadingAccent
                  ? FontWeight.w600
                  : FontWeight.w500,
              fontSize: widget.isCompact ? 13.0 : 14.0,
            ),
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
                      artist.role!.trim(),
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
                    ).copyWith(color: mutedInk),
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
            ).copyWith(color: mutedInk),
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
            ).copyWith(color: mutedInk),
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
            ).copyWith(color: mutedInk),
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
                color: mutedInk,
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
    final horizontalPadding = widget.isCompact
        ? LyraSpacing.md
        : LyraSpacing.xl;
    final verticalPadding = widget.isCompact ? LyraSpacing.xs : LyraSpacing.sm;
    final colGap = widget.isCompact ? 8.0 : 12.0;
    final rowBg = isSelected
        ? (_isHovered ? tokens.surfaceElevatedHover : tokens.surfaceElevated)
        : (_isHovered ? tokens.secondary.withValues(alpha: 0.5) : null);

    return RepaintBoundary(
      child: LyraEntityContextMenu(
        itemsBuilder: (menuContext) => buildArtistContextMenuItems(
          context: menuContext,
          artist: artist,
          tokens: tokens,
          onPlayNext: widget.onPlayNext,
          onAddToQueue: widget.onAddToQueue,
          onManageTags: widget.onManageTags,
          onManageArtwork: widget.onManageArtwork,
          onRename: widget.onRename,
          onDelete: widget.onDelete,
        ),
        child: Semantics(
          button: true,
          selected: isSelected,
          label: artist.displayName,
          onTap: widget.onTap,
          child: MouseRegion(
            opaque: false,
            onEnter: (_) {
              if (!_isHovered) setState(() => _isHovered = true);
            },
            onExit: (_) {
              if (_isHovered) setState(() => _isHovered = false);
            },
            child: FocusableActionDetector(
              focusNode: _focusNode,
              mouseCursor: SystemMouseCursors.click,
              onShowFocusHighlight: (focused) {
                if (_isFocused != focused) setState(() => _isFocused = focused);
              },
              shortcuts: const <ShortcutActivator, Intent>{
                SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
                SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
              },
              actions: <Type, Action<Intent>>{
                ActivateIntent: CallbackAction<ActivateIntent>(
                  onInvoke: (_) {
                    if (!_focusNode.hasPrimaryFocus) return null;
                    (widget.onActivate ?? widget.onTap)();
                    return null;
                  },
                ),
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  _focusNode.requestFocus();
                  widget.onTap();
                },
                child: Stack(
                  children: [
                    Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: horizontalPadding,
                        vertical: verticalPadding,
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
                            if (i > 0) SizedBox(width: colGap),
                            _buildCell(widget.orderedVisibleColumns[i], tokens),
                          ],
                        ],
                      ),
                    ),
                    if (widget.showLeadingAccent)
                      Positioned(
                        left: 2.0,
                        top: 0,
                        bottom: 0,
                        child: IgnorePointer(
                          child: Center(
                            child: Container(
                              width: 2.5,
                              height: 22.0,
                              decoration: BoxDecoration(
                                color: tokens.primary,
                                borderRadius: LyraRadius.fullRadius,
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (_isFocused)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              border: tokens.focusedRingBorder(width: 1.5),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
