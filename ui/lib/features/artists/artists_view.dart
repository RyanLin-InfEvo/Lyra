// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async' show FutureOr, unawaited;
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals, setEquals;
import 'package:flutter/material.dart' show ReorderableListView;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/utils/unicode_normalizer.dart';
import '../../design_system/contracts/lyra_contracts.dart';
import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_button.dart';
import '../../design_system/widgets/lyra_splitter.dart';
import '../../design_system/widgets/lyra_tooltip.dart';
import '../../widgets/draggable_columns_overlay.dart';
import '../common/batch_action_toolbar.dart';
import '../common/context_menu_coordinator.dart';
import '../common/library_view_mode_toggle.dart';
import '../models/album.dart';
import '../metadata_engine/ai_assistant_settings.dart';
import '../metadata_engine/llm_metadata_parser_service.dart';
import '../models/artist.dart';
import '../models/track.dart';
import '../services/music_service.dart';
import '../settings/services/preferences_service.dart';
import 'artist_card.dart';
import 'artist_cleanup_workbench.dart';
import 'artist_column.dart';
import 'artist_list_row.dart';
import 'artist_split_pane.dart';
import 'merge_artist_dialog.dart';
import 'split_artist_dialog.dart';

export 'artist_column.dart';
export 'artist_split_pane.dart'
    show
        ArtistAlbumRelease,
        ArtistReleaseItem,
        ArtistSingleRelease,
        ArtistSplitData,
        resolveArtistSplitReleases;

/// Responsive view of musical artists and ensembles supporting Card, List, and
/// Apple Music–inspired Split layouts with independent column preferences and
/// desktop multi-selection.
class ArtistsView extends StatefulWidget {
  final List<Artist> artists;
  final List<Artist>? allCatalogArtists;
  final Map<String, List<String>> aliasesByAlias;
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
  final ValueChanged<Artist>? onSplitArtist;
  final ValueChanged<List<Artist>>? onBatchMergeArtists;
  final VoidCallback? onOpenCleanupWorkbench;
  final AiAssistantSettingsController? aiSettingsController;
  final LlmMetadataParserService? llmParserService;
  final FutureOr<void> Function()? onLibraryMutated;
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
    this.allCatalogArtists,
    this.aliasesByAlias = const {},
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
    this.onSplitArtist,
    this.onBatchMergeArtists,
    this.onOpenCleanupWorkbench,
    this.aiSettingsController,
    this.llmParserService,
    this.onLibraryMutated,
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
  final _DeferredDisposeValueNotifier<int> _governancePropsVersion =
      _DeferredDisposeValueNotifier<int>(0);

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

  static List<ArtistColumn> _normalizeColumnOrder(List<String>? saved) =>
      ArtistColumn.normalizeOrder(saved);

  static Set<ArtistColumn> _normalizeVisibleColumns(
    Set<String>? saved, {
    required Set<ArtistColumn> defaults,
  }) => ArtistColumn.normalizeVisible(saved, defaults: defaults);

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
    final previousSplitActiveId = _splitActiveArtistId;
    var restoredFromParent = false;
    if (widget.initialSplitArtistId != null &&
        (widget.initialSplitArtistId != oldWidget.initialSplitArtistId ||
            widget.splitArtistRestoreRevision !=
                oldWidget.splitArtistRestoreRevision)) {
      _splitActiveArtistId = widget.initialSplitArtistId;
      restoredFromParent = true;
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
    final beforeEnsureId = _splitActiveArtistId;
    _ensureSplitActiveArtist();

    final activeChanged = _splitActiveArtistId != previousSplitActiveId;
    final fellBackFromMissing = _splitActiveArtistId != beforeEnsureId;
    if (activeChanged || fellBackFromMissing) {
      if (activeChanged && _detailPaneFocusNode.hasFocus) {
        _detailPaneFocusNode.unfocus();
      }
      final resolvedId = _splitActiveArtistId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (activeChanged) {
          LyraContextMenuCoordinator.hideActive();
        }
        if (_effectiveViewMode == ArtistViewMode.split &&
            (!restoredFromParent || fellBackFromMissing) &&
            _splitActiveArtistId == resolvedId) {
          widget.onSplitArtistChanged?.call(_resolveActiveSplitArtist());
        }
      });
    }

    if (_isGovernanceDialogOpen &&
        (!listEquals(oldWidget.artists, widget.artists) ||
            !listEquals(
              oldWidget.allCatalogArtists,
              widget.allCatalogArtists,
            ) ||
            !identical(oldWidget.aliasesByAlias, widget.aliasesByAlias) ||
            !identical(oldWidget.musicService, widget.musicService) ||
            !identical(
              oldWidget.aiSettingsController,
              widget.aiSettingsController,
            ) ||
            !identical(oldWidget.llmParserService, widget.llmParserService) ||
            oldWidget.onLibraryMutated != widget.onLibraryMutated)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _governancePropsVersion.value++;
        }
      });
    }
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
    _governancePropsVersion.disposeWhenUnused();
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
                        return ArtistListRow(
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
                          onSplitArtist: _canSplitArtist(artist)
                              ? () => _handleSplitArtist(artist)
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
                  onSplitArtist: _canSplitArtist(activeArtist)
                      ? () => _handleSplitArtist(activeArtist)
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
              return ArtistCard(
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
                onSplitArtist: _canSplitArtist(artist)
                    ? () => _handleSplitArtist(artist)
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

  bool _isGovernanceDialogOpen = false;

  bool get _canRunBuiltInGovernance =>
      widget.musicService is ArtistGovernanceService &&
      widget.onLibraryMutated != null;

  bool _canSplitArtist(Artist artist) =>
      widget.onSplitArtist != null ||
      (_canRunBuiltInGovernance && trimUnicodeWhitespace(artist.id).isNotEmpty);

  void _notifyLibraryMutated() {
    final callback = widget.onLibraryMutated;
    if (callback == null) return;
    try {
      final result = callback();
      if (result is Future<Object?>) {
        unawaited(
          result.then<void>(
            (_) {},
            onError: (Object error, StackTrace stackTrace) {
              FlutterError.reportError(
                FlutterErrorDetails(
                  exception: error,
                  stack: stackTrace,
                  library: 'lyra_artists',
                  context: ErrorDescription(
                    'while executing onLibraryMutated from ArtistsView',
                  ),
                ),
              );
            },
          ),
        );
      }
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'lyra_artists',
          context: ErrorDescription(
            'while executing onLibraryMutated from ArtistsView',
          ),
        ),
      );
    }
  }

  void _showGovernanceDialog({
    required String barrierLabel,
    required bool barrierDismissible,
    required Widget Function(BuildContext dialogCtx, VoidCallback closeDialog)
    builder,
  }) {
    if (!_canRunBuiltInGovernance || _isGovernanceDialogOpen) return;
    _isGovernanceDialogOpen = true;
    try {
      unawaited(
        showArtistGovernanceDialog(
          context: context,
          barrierLabel: barrierLabel,
          barrierDismissible: barrierDismissible,
          builder: builder,
        ).whenComplete(() {
          _isGovernanceDialogOpen = false;
        }),
      );
    } catch (_) {
      _isGovernanceDialogOpen = false;
      rethrow;
    }
  }

  void _handleSplitArtist(Artist artist) {
    if (widget.onSplitArtist != null) {
      widget.onSplitArtist!(artist);
      return;
    }
    if (!_canRunBuiltInGovernance || trimUnicodeWhitespace(artist.id).isEmpty) {
      return;
    }
    final service = widget.musicService!;
    _showGovernanceDialog(
      barrierLabel: 'Split Artist',
      barrierDismissible: false,
      builder: (_, closeDialog) => SplitArtistDialog(
        sourceArtist: artist,
        allArtists: widget.allCatalogArtists ?? widget.artists,
        aliasesByAlias: widget.aliasesByAlias,
        musicService: service,
        aiSettingsController: widget.aiSettingsController,
        parserService: widget.llmParserService,
        onCompleted: (_) => _notifyLibraryMutated(),
        onClose: closeDialog,
      ),
    );
  }

  static List<Artist> _dedupeArtistsById(List<Artist> artists) {
    final seenIds = <String>{};
    final unique = <Artist>[];
    for (final artist in artists) {
      final trimmedId = trimUnicodeWhitespace(artist.id);
      if (trimmedId.isEmpty || !seenIds.add(trimmedId)) continue;
      unique.add(artist);
    }
    return unique;
  }

  void _handleBatchMergeArtists(List<Artist> selectedArtists) {
    final uniqueArtists = _dedupeArtistsById(selectedArtists);
    if (uniqueArtists.length < 2) return;
    if (widget.onBatchMergeArtists != null) {
      widget.onBatchMergeArtists!(uniqueArtists);
      return;
    }
    if (!_canRunBuiltInGovernance) return;
    final service = widget.musicService!;
    _showGovernanceDialog(
      barrierLabel: 'Merge Artists',
      barrierDismissible: false,
      builder: (_, closeDialog) => MergeArtistDialog(
        selectedArtists: uniqueArtists,
        musicService: service,
        onCompleted: (_) {
          if (mounted) {
            setState(_clearSelection);
          }
          _notifyLibraryMutated();
        },
        onClose: closeDialog,
      ),
    );
  }

  void _handleOpenCleanupWorkbench() {
    if (widget.onOpenCleanupWorkbench != null) {
      widget.onOpenCleanupWorkbench!();
      return;
    }
    if (!_canRunBuiltInGovernance) return;
    final fallbackService = widget.musicService!;
    _showGovernanceDialog(
      barrierLabel: 'Clean Up Artists',
      barrierDismissible: true,
      builder: (_, closeDialog) => ValueListenableBuilder<int>(
        valueListenable: _governancePropsVersion,
        builder: (_, _, _) {
          final liveService = widget.musicService is ArtistGovernanceService
              ? widget.musicService!
              : fallbackService;
          return ArtistCleanupWorkbench(
            artists: widget.allCatalogArtists ?? widget.artists,
            aliasesByAlias: widget.aliasesByAlias,
            musicService: liveService,
            aiSettingsController: widget.aiSettingsController,
            parserService: widget.llmParserService,
            onLibraryMutated: widget.onLibraryMutated,
            onClose: closeDialog,
          );
        },
      ),
    );
  }

  Widget _buildBatchActionToolbar(
    List<Artist> selectedArtists,
    LyraThemeTokens tokens,
  ) {
    final showMergeAction =
        widget.onBatchMergeArtists != null || _canRunBuiltInGovernance;
    final uniqueMergeArtists = _dedupeArtistsById(selectedArtists);
    final canMerge = uniqueMergeArtists.length >= 2 && showMergeAction;
    return Wrap(
      spacing: LyraSpacing.sm,
      runSpacing: LyraSpacing.xs,
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: BatchActionToolbar(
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
          ),
        ),
        if (showMergeAction)
          LayoutBuilder(
            builder: (context, constraints) {
              final scaledFontSize = MediaQuery.textScalerOf(
                context,
              ).scale(14.0);
              final buttonHeight = scaledFontSize > 14.0
                  ? math.max(36.0, scaledFontSize * 1.5 + 14.0)
                  : 36.0;
              final maxLabelWidth = constraints.hasBoundedWidth
                  ? math.max(48.0, constraints.maxWidth - 88.0)
                  : double.infinity;
              return Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: LyraSpacing.md,
                  vertical: LyraSpacing.sm,
                ),
                decoration: BoxDecoration(
                  color: tokens.card,
                  borderRadius: LyraRadius.xlRadius,
                  border: Border.all(color: tokens.border, width: 1.0),
                  boxShadow:
                      (LyraDesignSystemScope.maybeOf(context)?.performance ??
                              const LyraPerformanceConfig.high())
                          .shadows([
                            BoxShadow(
                              color: tokens.isDark
                                  ? LyraColors.charcoal950.withValues(
                                      alpha: 0.4,
                                    )
                                  : LyraColors.zinc950.withValues(alpha: 0.14),
                              blurRadius: 16.0,
                              offset: const Offset(0, 6),
                            ),
                          ]),
                ),
                child: LyraTooltip(
                  message: canMerge
                      ? 'Merge selected artists into one canonical artist'
                      : 'Select at least 2 artists to merge',
                  child: LyraButton.outline(
                    key: const Key('batch_merge_artists_button'),
                    size: LyraButtonSize.sm,
                    height: buttonHeight,
                    onPressed: canMerge
                        ? () => _handleBatchMergeArtists(selectedArtists)
                        : null,
                    leading: const Icon(LucideIcons.gitMerge, size: 15.0),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: maxLabelWidth),
                      child: const Text(
                        'Merge Artists...',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
      ],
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
              child: LayoutBuilder(
                builder: (context, headerConstraints) {
                  final scaledHeaderFontSize = MediaQuery.textScalerOf(
                    context,
                  ).scale(14.0);
                  final isLargeText = scaledHeaderFontSize > 16.0;
                  final cleanupButtonHeight = scaledHeaderFontSize > 14.0
                      ? math.max(36.0, scaledHeaderFontSize * 1.5 + 14.0)
                      : 36.0;
                  final isCompactHeader =
                      headerConstraints.maxWidth < 620.0 ||
                      (isLargeText && headerConstraints.maxWidth < 820.0);
                  final horizontalPad = headerConstraints.maxWidth < 460.0
                      ? LyraSpacing.md
                      : LyraSpacing.xl;
                  final showCleanupButton =
                      widget.onOpenCleanupWorkbench != null ||
                      _canRunBuiltInGovernance;
                  final titleColumn = Column(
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
                  );
                  final maxCleanupLabelWidth = math.max(
                    48.0,
                    isCompactHeader
                        ? headerConstraints.maxWidth - horizontalPad * 2 - 64.0
                        : headerConstraints.maxWidth -
                              horizontalPad * 2 -
                              300.0,
                  );
                  final cleanupButton = showCleanupButton
                      ? LyraButton.outline(
                          key: const Key('artists_cleanup_button'),
                          size: LyraButtonSize.sm,
                          height: cleanupButtonHeight,
                          onPressed: _handleOpenCleanupWorkbench,
                          leading: const Icon(
                            LucideIcons.listChecks,
                            size: 15.0,
                          ),
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: maxCleanupLabelWidth,
                            ),
                            child: const Text(
                              'Clean Up Artists',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                      : null;
                  final modeToggle = ArtistViewModeToggle(
                    key: const Key('artists_view_mode_toggle'),
                    mode: _effectiveViewMode,
                    onModeChanged: _handleViewModeChanged,
                    listButtonKey: const Key('artists_view_mode_list'),
                    splitButtonKey: const Key('artists_view_mode_split'),
                    cardButtonKey: const Key('artists_view_mode_card'),
                  );

                  return Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: horizontalPad,
                      vertical: LyraSpacing.lg,
                    ),
                    child: isCompactHeader
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              titleColumn,
                              const SizedBox(height: LyraSpacing.sm),
                              Wrap(
                                spacing: LyraSpacing.sm,
                                runSpacing: LyraSpacing.xs,
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [?cleanupButton, modeToggle],
                              ),
                            ],
                          )
                        : Row(
                            children: [
                              Expanded(child: titleColumn),
                              const SizedBox(width: LyraSpacing.md),
                              if (cleanupButton != null) ...[
                                cleanupButton,
                                const SizedBox(width: LyraSpacing.sm),
                              ],
                              modeToggle,
                            ],
                          ),
                  );
                },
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

/// [ValueNotifier] whose disposal is deferred until all active listeners have
/// detached (for example, when a root-navigator governance dialog outlives the
/// [ArtistsView] state that opened it).
class _DeferredDisposeValueNotifier<T> extends ValueNotifier<T> {
  _DeferredDisposeValueNotifier(super.value);

  bool _disposeRequested = false;
  bool _isDisposed = false;

  void disposeWhenUnused() {
    _disposeRequested = true;
    if (!_isDisposed && !hasListeners) {
      _isDisposed = true;
      super.dispose();
    }
  }

  @override
  void removeListener(VoidCallback listener) {
    if (_isDisposed) return;
    super.removeListener(listener);
    if (_disposeRequested && !hasListeners) {
      _isDisposed = true;
      super.dispose();
    }
  }
}
