// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals, setEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../core/models/waveform_data.dart';
import '../../design_system/contracts/lyra_contracts.dart';
import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_badge.dart';
import '../../design_system/widgets/lyra_button.dart';
import '../../design_system/widgets/lyra_card.dart';
import '../../design_system/widgets/lyra_checkbox.dart';
import '../../design_system/widgets/lyra_settings_layout.dart';
import '../../design_system/widgets/lyra_switch.dart';
import '../../design_system/widgets/lyra_toast.dart';
import '../../widgets/draggable_columns_overlay.dart';
import '../models/track.dart';
import '../player/views/components/up_next_tab.dart' show UpNextTab;
import '../player/views/components/waveform_scrubber.dart';
import '../albums/albums_view.dart' show AlbumColumn;
import '../artists/artists_view.dart' show ArtistColumn;
import '../common/library_view_mode_toggle.dart'
    show ArtistViewModeToggle, LibraryViewModeToggle;
import '../playlists/playlist_detail_view.dart' show PlaylistDetailView;
import '../playlists/playlists_view.dart' show PlaylistColumn;
import '../works/works_view.dart' show WorkColumn;
import '../tracks/tracks_view.dart'
    show
        TrackColumn,
        TrackCoverThumbnail,
        TrackViewModeToggle,
        buildTrackListSubtitleChildren,
        buildTrackListTrailingChildren,
        buildTrackListTrailingHeaderLabels,
        computeTrackListTrailingMetrics,
        normalizeTrackColumnOrder,
        normalizeTrackVisibleColumns;
import 'services/preferences_service.dart';
import 'widgets/library_view_layout_preview.dart';

const double kNowPlayingReferenceWidth = 780.0;
const double kInspectorReferenceWidth = 380.0;

double densityToBarSpacing(int percent) {
  final clamped = percent.clamp(0, 100);
  return 16.0 * math.pow(2.0 / 16.0, clamped / 100.0);
}

int barSpacingToDensityPercent(double spacing) {
  if (spacing.isNaN || !spacing.isFinite) return 0;
  if (spacing >= 15.8) return 0;
  if (spacing <= 2.0) return 100;
  final clamped = spacing.clamp(2.0, 16.0);
  final ratio = 2.0 / 16.0;
  return ((math.log(clamped / 16.0) / math.log(ratio)) * 100.0).round().clamp(
    0,
    100,
  );
}

int pointsToDensityPercent(int pts, WaveformTarget target) {
  final baseWidth = target == WaveformTarget.nowPlaying
      ? kNowPlayingReferenceWidth
      : kInspectorReferenceWidth;
  if (pts <= 0) return 0;
  final spacing = baseWidth / pts;
  return barSpacingToDensityPercent(spacing);
}

int percentToDensityPoints(int pct, WaveformTarget target) {
  final spacing = densityToBarSpacing(pct);
  final baseWidth = target == WaveformTarget.nowPlaying
      ? kNowPlayingReferenceWidth
      : kInspectorReferenceWidth;
  final maxPts = target == WaveformTarget.nowPlaying ? 1200 : 300;
  return (baseWidth / spacing).round().clamp(10, maxPts);
}

/// Available accent colors calibrated for both light and dark themes.
class AccentColorOption {
  final String key;
  final String label;

  const AccentColorOption({required this.key, required this.label});

  /// Returns the calibrated swatch preview color for the active theme brightness.
  Color swatchColor(bool isDark) {
    if (key == 'zinc') {
      return isDark ? LyraColors.zinc400 : LyraColors.zinc700;
    }
    return deriveLyraThemeTokens(key, isDark).primary;
  }
}

const List<AccentColorOption> kAccentColorOptions = [
  AccentColorOption(key: 'zinc', label: 'Zinc'),
  AccentColorOption(key: 'slate', label: 'Slate'),
  AccentColorOption(key: 'blue', label: 'Blue'),
  AccentColorOption(key: 'emerald', label: 'Emerald'),
  AccentColorOption(key: 'violet', label: 'Violet'),
  AccentColorOption(key: 'rose', label: 'Rose'),
  AccentColorOption(key: 'amber', label: 'Amber'),
];

/// Sub-navigation section identifiers.
enum SettingsNavSection {
  appearance,
  performance,
  views,
  waveform,
  interaction,
  shortcuts,
  debug,
}

/// Waveform settings target view.
enum WaveformTarget { nowPlaying, inspector }

/// Settings view providing Master-Detail sub-navigation for Appearance, Waveform, Interaction, and Shortcuts.
class SettingsView extends StatefulWidget {
  final PreferencesService? preferencesService;

  const SettingsView({super.key, this.preferencesService});

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView>
    with TickerProviderStateMixin {
  SettingsNavSection _currentSection = SettingsNavSection.appearance;
  WaveformTarget _selectedTarget = WaveformTarget.nowPlaying;
  ViewSettingsTarget _selectedViewTarget = ViewSettingsTarget.tracks;

  late TrackListViewMode _trackViewMode;
  late TrackListViewMode _playlistViewMode;
  late TrackListViewMode _upNextViewMode;
  late bool _showTrackHeader;
  late bool _showPlaylistHeader;
  late bool _showUpNextHeader;
  late List<TrackColumn> _trackColumnOrder;
  late Set<TrackColumn> _trackVisibleColumns;
  late List<TrackColumn> _trackListColumnOrder;
  late Set<TrackColumn> _trackListVisibleColumns;
  late List<TrackColumn> _playlistColumnOrder;
  late Set<TrackColumn> _playlistVisibleColumns;
  late List<TrackColumn> _upNextColumnOrder;
  late Set<TrackColumn> _upNextVisibleColumns;
  late LibraryViewMode _worksViewMode;
  late LibraryViewMode _playlistsViewMode;
  late LibraryViewMode _albumsViewMode;
  late ArtistViewMode _artistsViewMode;
  late bool _showWorksHeader;
  late bool _showPlaylistsHeader;
  late bool _showAlbumsHeader;
  late bool _showArtistsHeader;
  late bool _showArtistSplitHeader;
  late List<WorkColumn> _workColumnOrder;
  late Set<WorkColumn> _workVisibleColumns;
  late List<PlaylistColumn> _playlistListColumnOrder;
  late Set<PlaylistColumn> _playlistListVisibleColumns;
  late List<AlbumColumn> _albumColumnOrder;
  late Set<AlbumColumn> _albumVisibleColumns;
  late List<ArtistColumn> _artistColumnOrder;
  late Set<ArtistColumn> _artistVisibleColumns;
  late List<ArtistColumn> _artistSplitColumnOrder;
  late Set<ArtistColumn> _artistSplitVisibleColumns;
  late double _artistSplitPaneWidth;

  late bool _showNowPlayingWaveform;
  late bool _showInspectorWaveform;
  late int _nowPlayingWaveformPoints;
  late int _inspectorWaveformPoints;
  late bool _nowPlayingWaveformPulseAnimation;
  late bool _inspectorWaveformPulseAnimation;
  late bool _nowPlayingWaveformHoverTimeGuide;
  late bool _inspectorWaveformHoverTimeGuide;
  late String _accentColor;
  late ThemeMode _themeMode;
  late TrackActivationMode _trackActivationMode;
  late NotificationPosition _notificationPosition;
  late bool _toastAutoDismiss;
  late bool _toastShowProgressBar;
  late int _toastDurationSeconds;
  late ImportCoverPreviewMode _importCoverPreviewMode;
  late UiPerformancePreset _uiPerformancePreset;
  late double _uiAnimationScale;
  late UiShadowQuality _uiShadowQuality;
  late UiBlurQuality _uiBlurQuality;
  late bool _uiEnableTranslucency;
  late bool _uiEnableAmbientEffects;
  late bool _uiHighResCoverCache;
  int _previewCount = 0;
  bool _isDragging = false;
  bool _isDraggingPerformanceSlider = false;
  bool _isDraggingAnimationScaleSlider = false;
  bool _isDraggingSplitWidth = false;
  int _splitWidthDragToken = 0;
  bool _showDebugDestructiveBanner = false;
  bool _showDebugWarningBanner = false;
  bool _showDebugInfoBanner = false;

  int _minPercent(WaveformTarget target) => 0;

  int _pointsToPercent(int pts, WaveformTarget target) =>
      pointsToDensityPercent(pts, target);

  int _percentToPoints(int pct, WaveformTarget target) =>
      percentToDensityPoints(pct, target);

  late final TextEditingController _densityController;
  late final FocusNode _densityFocusNode;
  late final ShadSliderController _sliderController;
  late final ShadSliderController _performanceSliderController;
  late final ShadSliderController _animationScaleSliderController;
  late final ShadSliderController _splitPaneWidthSliderController;
  late final ShadPopoverController _colorPopoverController;
  AnimationController? _sliderAnimController;
  CurvedAnimation? _sliderCurvedAnimation;
  Animation<double>? _sliderAnimation;
  late final AnimationController _perfSliderAnimController;
  late final CurvedAnimation _perfSliderCurvedAnimation;
  Animation<double>? _perfSliderAnimation;

  @override
  void initState() {
    super.initState();
    _densityController = TextEditingController();
    _densityFocusNode = FocusNode();
    _densityFocusNode.addListener(_onDensityFocusChanged);
    _sliderController = ShadSliderController(
      initialValue: _pointsToPercent(140, WaveformTarget.nowPlaying).toDouble(),
    );
    _performanceSliderController = ShadSliderController(
      initialValue:
          (widget.preferencesService?.uiPerformancePreset ??
                  UiPerformancePreset.high)
              .sliderIndex
              .toDouble(),
    );
    _animationScaleSliderController = ShadSliderController(
      initialValue: normalizeAnimationScale(
        widget.preferencesService?.uiAnimationScale ?? 1.0,
      ),
    );
    _splitPaneWidthSliderController = ShadSliderController(
      initialValue: _clampSplitPaneWidth(
        widget.preferencesService?.artistSplitPaneWidth ??
            PreferencesService.defaultArtistSplitPaneWidth,
      ),
    );
    _colorPopoverController = ShadPopoverController();
    _sliderAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 150),
    );
    _sliderCurvedAnimation = CurvedAnimation(
      parent: _sliderAnimController!,
      curve: Curves.easeOutCubic,
    );
    _perfSliderAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    );
    _perfSliderCurvedAnimation = CurvedAnimation(
      parent: _perfSliderAnimController,
      curve: Curves.easeOutCubic,
    );
    _perfSliderAnimController.addListener(_onPerfSliderAnimTick);
    _initPreferences();
    _splitPaneWidthSliderController.value = _artistSplitPaneWidth;
    widget.preferencesService?.addListener(_onPreferencesChanged);
  }

  void _initPreferences() {
    final prefs = widget.preferencesService;
    _showNowPlayingWaveform = prefs?.showNowPlayingWaveform ?? true;
    _showInspectorWaveform = prefs?.showInspectorWaveform ?? true;
    _nowPlayingWaveformPoints = prefs?.nowPlayingWaveformPoints ?? 140;
    _inspectorWaveformPoints = prefs?.inspectorWaveformPoints ?? 100;
    _nowPlayingWaveformPulseAnimation =
        prefs?.nowPlayingWaveformPulseAnimation ?? true;
    _inspectorWaveformPulseAnimation =
        prefs?.inspectorWaveformPulseAnimation ?? true;
    _nowPlayingWaveformHoverTimeGuide =
        prefs?.nowPlayingWaveformHoverTimeGuide ?? true;
    _inspectorWaveformHoverTimeGuide =
        prefs?.inspectorWaveformHoverTimeGuide ?? true;
    _accentColor = prefs?.accentColor ?? 'zinc';
    _themeMode = prefs?.themeMode ?? ThemeMode.dark;
    _trackActivationMode =
        prefs?.trackActivationMode ?? TrackActivationMode.doubleClick;
    _notificationPosition =
        prefs?.notificationPosition ?? NotificationPosition.bottomLeft;
    _toastAutoDismiss = prefs?.toastAutoDismiss ?? true;
    _toastShowProgressBar = prefs?.toastShowProgressBar ?? true;
    _toastDurationSeconds = prefs?.toastDurationSeconds ?? 10;
    _importCoverPreviewMode =
        prefs?.importCoverPreviewMode ?? ImportCoverPreviewMode.text;
    _uiPerformancePreset =
        prefs?.uiPerformancePreset ?? UiPerformancePreset.high;
    _uiAnimationScale = normalizeAnimationScale(prefs?.uiAnimationScale ?? 1.0);
    _uiShadowQuality = prefs?.uiShadowQuality ?? UiShadowQuality.full;
    _uiBlurQuality = prefs?.uiBlurQuality ?? UiBlurQuality.high;
    _uiEnableTranslucency = prefs?.uiEnableTranslucency ?? true;
    _uiEnableAmbientEffects = prefs?.uiEnableAmbientEffects ?? true;
    _uiHighResCoverCache = prefs?.uiHighResCoverCache ?? true;
    if (_performanceSliderController.value !=
        _uiPerformancePreset.sliderIndex.toDouble()) {
      _performanceSliderController.value = _uiPerformancePreset.sliderIndex
          .toDouble();
    }
    if (_animationScaleSliderController.value != _uiAnimationScale) {
      _animationScaleSliderController.value = _uiAnimationScale;
    }

    final colByName = {for (final col in TrackColumn.values) col.name: col};
    List<TrackColumn>? parseOrder(List<String>? names) =>
        names?.map((name) => colByName[name]).whereType<TrackColumn>().toList();
    Set<TrackColumn>? parseVisible(Set<String>? names) =>
        names?.map((name) => colByName[name]).whereType<TrackColumn>().toSet();

    _trackViewMode = prefs?.trackViewMode ?? TrackListViewMode.detail;
    _playlistViewMode = prefs?.playlistViewMode ?? TrackListViewMode.detail;
    _upNextViewMode = prefs?.upNextViewMode ?? TrackListViewMode.list;
    _showTrackHeader = prefs?.showTrackHeader ?? true;
    _showPlaylistHeader = prefs?.showPlaylistHeader ?? true;
    _showUpNextHeader = prefs?.showUpNextHeader ?? true;

    _trackColumnOrder = normalizeTrackColumnOrder(
      parseOrder(prefs?.getTrackColumnOrder()),
    );
    _trackVisibleColumns = normalizeTrackVisibleColumns(
      parseVisible(prefs?.getTrackVisibleColumns()),
      defaults: TrackColumn.defaultVisibleColumns,
    );
    _trackListColumnOrder = normalizeTrackColumnOrder(
      parseOrder(prefs?.getTrackListColumnOrder()),
    );
    _trackListVisibleColumns = normalizeTrackVisibleColumns(
      parseVisible(prefs?.getTrackListVisibleColumns()),
      defaults: TrackColumn.defaultVisibleColumns,
    );
    _playlistColumnOrder = normalizeTrackColumnOrder(
      parseOrder(prefs?.getPlaylistColumnOrder()),
    );
    _playlistVisibleColumns = normalizeTrackVisibleColumns(
      parseVisible(prefs?.getPlaylistVisibleColumns()),
      defaults: PlaylistDetailView.defaultVisibleColumns,
    );
    _upNextColumnOrder = normalizeTrackColumnOrder(
      parseOrder(prefs?.getUpNextColumnOrder()),
    );
    _upNextVisibleColumns = normalizeTrackVisibleColumns(
      parseVisible(prefs?.getUpNextVisibleColumns()),
      defaults: UpNextTab.defaultVisibleColumns,
    );
    _worksViewMode = prefs?.worksViewMode ?? LibraryViewMode.list;
    _playlistsViewMode = prefs?.playlistsViewMode ?? LibraryViewMode.card;
    _albumsViewMode = prefs?.albumsViewMode ?? LibraryViewMode.card;
    _artistsViewMode = prefs?.artistsViewMode ?? ArtistViewMode.card;
    _showWorksHeader = prefs?.showWorksHeader ?? true;
    _showPlaylistsHeader = prefs?.showPlaylistsHeader ?? true;
    _showAlbumsHeader = prefs?.showAlbumsHeader ?? true;
    _showArtistsHeader = prefs?.showArtistsHeader ?? true;
    _showArtistSplitHeader = prefs?.showArtistSplitHeader ?? true;
    _workColumnOrder = _normalizeColumnOrder<WorkColumn>(
      WorkColumn.values,
      prefs?.getWorkColumnOrder(),
      nameOf: (c) => c.name,
    );
    _workVisibleColumns = _normalizeVisibleColumns<WorkColumn>(
      WorkColumn.values,
      prefs?.getWorkVisibleColumns(),
      nameOf: (c) => c.name,
      defaults: WorkColumn.defaultVisibleColumns,
      isMandatory: (c) => c.isMandatory,
    );
    _playlistListColumnOrder = _normalizeColumnOrder<PlaylistColumn>(
      PlaylistColumn.values,
      prefs?.getPlaylistListColumnOrder(),
      nameOf: (c) => c.name,
    );
    _playlistListVisibleColumns = _normalizeVisibleColumns<PlaylistColumn>(
      PlaylistColumn.values,
      prefs?.getPlaylistListVisibleColumns(),
      nameOf: (c) => c.name,
      defaults: PlaylistColumn.defaultVisibleColumns,
      isMandatory: (c) => c.isMandatory,
    );
    _albumColumnOrder = _normalizeColumnOrder<AlbumColumn>(
      AlbumColumn.values,
      prefs?.getAlbumColumnOrder(),
      nameOf: (c) => c.name,
    );
    _albumVisibleColumns = _normalizeVisibleColumns<AlbumColumn>(
      AlbumColumn.values,
      prefs?.getAlbumVisibleColumns(),
      nameOf: (c) => c.name,
      defaults: AlbumColumn.defaultVisibleColumns,
      isMandatory: (c) => c.isMandatory,
    );
    _artistColumnOrder = _normalizeColumnOrder<ArtistColumn>(
      ArtistColumn.values,
      prefs?.getArtistColumnOrder(),
      nameOf: (c) => c.name,
    );
    _artistVisibleColumns = _normalizeVisibleColumns<ArtistColumn>(
      ArtistColumn.values,
      prefs?.getArtistVisibleColumns(),
      nameOf: (c) => c.name,
      defaults: ArtistColumn.defaultVisibleColumns,
      isMandatory: (c) => c.isMandatory,
    );
    _artistSplitColumnOrder = _normalizeColumnOrder<ArtistColumn>(
      ArtistColumn.values,
      prefs?.getArtistSplitColumnOrder(),
      nameOf: (c) => c.name,
    );
    _artistSplitVisibleColumns = _normalizeVisibleColumns<ArtistColumn>(
      ArtistColumn.values,
      prefs?.getArtistSplitVisibleColumns(),
      nameOf: (c) => c.name,
      defaults: ArtistColumn.defaultSplitVisibleColumns,
      isMandatory: (c) => c.isMandatory,
    );
    _isDraggingSplitWidth = false;
    _artistSplitPaneWidth = _clampSplitPaneWidth(
      prefs?.artistSplitPaneWidth ??
          PreferencesService.defaultArtistSplitPaneWidth,
    );

    final currentPts = _selectedTarget == WaveformTarget.nowPlaying
        ? _nowPlayingWaveformPoints
        : _inspectorWaveformPoints;
    final pct = _pointsToPercent(currentPts, _selectedTarget);
    _densityController.text = '$pct';
    _sliderController.value = pct.toDouble();
  }

  void _onPreferencesChanged() {
    if (!mounted) return;
    if (_isDragging) return;
    if (_densityFocusNode.hasFocus) return;

    final prefs = widget.preferencesService;
    if (prefs == null) return;

    final newShowNowPlaying = prefs.showNowPlayingWaveform;
    final newShowInspector = prefs.showInspectorWaveform;
    final newNowPlayingPts = prefs.nowPlayingWaveformPoints;
    final newInspectorPts = prefs.inspectorWaveformPoints;
    final newNowPlayingPulse = prefs.nowPlayingWaveformPulseAnimation;
    final newInspectorPulse = prefs.inspectorWaveformPulseAnimation;
    final newNowPlayingHover = prefs.nowPlayingWaveformHoverTimeGuide;
    final newInspectorHover = prefs.inspectorWaveformHoverTimeGuide;
    final newAccent = prefs.accentColor;
    final newThemeMode = prefs.themeMode;
    final newTrackActivationMode = prefs.trackActivationMode;
    final newNotificationPosition = prefs.notificationPosition;
    final newToastAutoDismiss = prefs.toastAutoDismiss;
    final newToastShowProgressBar = prefs.toastShowProgressBar;
    final newToastDurationSeconds = prefs.toastDurationSeconds;
    final newImportCoverPreviewMode = prefs.importCoverPreviewMode;
    final newUiPerfPreset = prefs.uiPerformancePreset;
    final newUiAnimScale = prefs.uiAnimationScale;
    final newUiShadowQuality = prefs.uiShadowQuality;
    final newUiBlurQuality = prefs.uiBlurQuality;
    final newUiTranslucency = prefs.uiEnableTranslucency;
    final newUiAmbient = prefs.uiEnableAmbientEffects;
    final newUiHighResCover = prefs.uiHighResCoverCache;

    final colByName = {for (final col in TrackColumn.values) col.name: col};
    List<TrackColumn>? parseOrder(List<String>? names) =>
        names?.map((name) => colByName[name]).whereType<TrackColumn>().toList();
    Set<TrackColumn>? parseVisible(Set<String>? names) =>
        names?.map((name) => colByName[name]).whereType<TrackColumn>().toSet();

    final newTrackViewMode = prefs.trackViewMode;
    final newPlaylistViewMode = prefs.playlistViewMode;
    final newUpNextViewMode = prefs.upNextViewMode;
    final newShowTrackHeader = prefs.showTrackHeader;
    final newShowPlaylistHeader = prefs.showPlaylistHeader;
    final newShowUpNextHeader = prefs.showUpNextHeader;
    final newTrackOrder = normalizeTrackColumnOrder(
      parseOrder(prefs.getTrackColumnOrder()),
    );
    final newTrackVisible = normalizeTrackVisibleColumns(
      parseVisible(prefs.getTrackVisibleColumns()),
      defaults: TrackColumn.defaultVisibleColumns,
    );
    final newTrackListOrder = normalizeTrackColumnOrder(
      parseOrder(prefs.getTrackListColumnOrder()),
    );
    final newTrackListVisible = normalizeTrackVisibleColumns(
      parseVisible(prefs.getTrackListVisibleColumns()),
      defaults: TrackColumn.defaultVisibleColumns,
    );
    final newPlaylistOrder = normalizeTrackColumnOrder(
      parseOrder(prefs.getPlaylistColumnOrder()),
    );
    final newPlaylistVisible = normalizeTrackVisibleColumns(
      parseVisible(prefs.getPlaylistVisibleColumns()),
      defaults: PlaylistDetailView.defaultVisibleColumns,
    );
    final newUpNextOrder = normalizeTrackColumnOrder(
      parseOrder(prefs.getUpNextColumnOrder()),
    );
    final newUpNextVisible = normalizeTrackVisibleColumns(
      parseVisible(prefs.getUpNextVisibleColumns()),
      defaults: UpNextTab.defaultVisibleColumns,
    );
    final newWorksViewMode = prefs.worksViewMode;
    final newPlaylistsViewMode = prefs.playlistsViewMode;
    final newAlbumsViewMode = prefs.albumsViewMode;
    final newArtistsViewMode = prefs.artistsViewMode;
    final newShowWorksHeader = prefs.showWorksHeader;
    final newShowPlaylistsHeader = prefs.showPlaylistsHeader;
    final newShowAlbumsHeader = prefs.showAlbumsHeader;
    final newShowArtistsHeader = prefs.showArtistsHeader;
    final newShowArtistSplitHeader = prefs.showArtistSplitHeader;
    final newWorkOrder = _normalizeColumnOrder<WorkColumn>(
      WorkColumn.values,
      prefs.getWorkColumnOrder(),
      nameOf: (c) => c.name,
    );
    final newWorkVisible = _normalizeVisibleColumns<WorkColumn>(
      WorkColumn.values,
      prefs.getWorkVisibleColumns(),
      nameOf: (c) => c.name,
      defaults: WorkColumn.defaultVisibleColumns,
      isMandatory: (c) => c.isMandatory,
    );
    final newPlaylistListOrder = _normalizeColumnOrder<PlaylistColumn>(
      PlaylistColumn.values,
      prefs.getPlaylistListColumnOrder(),
      nameOf: (c) => c.name,
    );
    final newPlaylistListVisible = _normalizeVisibleColumns<PlaylistColumn>(
      PlaylistColumn.values,
      prefs.getPlaylistListVisibleColumns(),
      nameOf: (c) => c.name,
      defaults: PlaylistColumn.defaultVisibleColumns,
      isMandatory: (c) => c.isMandatory,
    );
    final newAlbumOrder = _normalizeColumnOrder<AlbumColumn>(
      AlbumColumn.values,
      prefs.getAlbumColumnOrder(),
      nameOf: (c) => c.name,
    );
    final newAlbumVisible = _normalizeVisibleColumns<AlbumColumn>(
      AlbumColumn.values,
      prefs.getAlbumVisibleColumns(),
      nameOf: (c) => c.name,
      defaults: AlbumColumn.defaultVisibleColumns,
      isMandatory: (c) => c.isMandatory,
    );
    final newArtistOrder = _normalizeColumnOrder<ArtistColumn>(
      ArtistColumn.values,
      prefs.getArtistColumnOrder(),
      nameOf: (c) => c.name,
    );
    final newArtistVisible = _normalizeVisibleColumns<ArtistColumn>(
      ArtistColumn.values,
      prefs.getArtistVisibleColumns(),
      nameOf: (c) => c.name,
      defaults: ArtistColumn.defaultVisibleColumns,
      isMandatory: (c) => c.isMandatory,
    );
    final newArtistSplitOrder = _normalizeColumnOrder<ArtistColumn>(
      ArtistColumn.values,
      prefs.getArtistSplitColumnOrder(),
      nameOf: (c) => c.name,
    );
    final newArtistSplitVisible = _normalizeVisibleColumns<ArtistColumn>(
      ArtistColumn.values,
      prefs.getArtistSplitVisibleColumns(),
      nameOf: (c) => c.name,
      defaults: ArtistColumn.defaultSplitVisibleColumns,
      isMandatory: (c) => c.isMandatory,
    );
    final newArtistSplitPaneWidth = _clampSplitPaneWidth(
      prefs.artistSplitPaneWidth,
    );

    if (_showNowPlayingWaveform != newShowNowPlaying ||
        _showInspectorWaveform != newShowInspector ||
        _nowPlayingWaveformPoints != newNowPlayingPts ||
        _inspectorWaveformPoints != newInspectorPts ||
        _nowPlayingWaveformPulseAnimation != newNowPlayingPulse ||
        _inspectorWaveformPulseAnimation != newInspectorPulse ||
        _nowPlayingWaveformHoverTimeGuide != newNowPlayingHover ||
        _inspectorWaveformHoverTimeGuide != newInspectorHover ||
        _accentColor != newAccent ||
        _themeMode != newThemeMode ||
        _trackActivationMode != newTrackActivationMode ||
        _notificationPosition != newNotificationPosition ||
        _toastAutoDismiss != newToastAutoDismiss ||
        _toastShowProgressBar != newToastShowProgressBar ||
        _toastDurationSeconds != newToastDurationSeconds ||
        _importCoverPreviewMode != newImportCoverPreviewMode ||
        _uiPerformancePreset != newUiPerfPreset ||
        _uiAnimationScale != newUiAnimScale ||
        _uiShadowQuality != newUiShadowQuality ||
        _uiBlurQuality != newUiBlurQuality ||
        _uiEnableTranslucency != newUiTranslucency ||
        _uiEnableAmbientEffects != newUiAmbient ||
        _uiHighResCoverCache != newUiHighResCover ||
        _trackViewMode != newTrackViewMode ||
        _playlistViewMode != newPlaylistViewMode ||
        _upNextViewMode != newUpNextViewMode ||
        _showTrackHeader != newShowTrackHeader ||
        _showPlaylistHeader != newShowPlaylistHeader ||
        _showUpNextHeader != newShowUpNextHeader ||
        !listEquals(_trackColumnOrder, newTrackOrder) ||
        !setEquals(_trackVisibleColumns, newTrackVisible) ||
        !listEquals(_trackListColumnOrder, newTrackListOrder) ||
        !setEquals(_trackListVisibleColumns, newTrackListVisible) ||
        !listEquals(_playlistColumnOrder, newPlaylistOrder) ||
        !setEquals(_playlistVisibleColumns, newPlaylistVisible) ||
        !listEquals(_upNextColumnOrder, newUpNextOrder) ||
        !setEquals(_upNextVisibleColumns, newUpNextVisible) ||
        _worksViewMode != newWorksViewMode ||
        _playlistsViewMode != newPlaylistsViewMode ||
        _albumsViewMode != newAlbumsViewMode ||
        _artistsViewMode != newArtistsViewMode ||
        _showWorksHeader != newShowWorksHeader ||
        _showPlaylistsHeader != newShowPlaylistsHeader ||
        _showAlbumsHeader != newShowAlbumsHeader ||
        _showArtistsHeader != newShowArtistsHeader ||
        _showArtistSplitHeader != newShowArtistSplitHeader ||
        !listEquals(_workColumnOrder, newWorkOrder) ||
        !setEquals(_workVisibleColumns, newWorkVisible) ||
        !listEquals(_playlistListColumnOrder, newPlaylistListOrder) ||
        !setEquals(_playlistListVisibleColumns, newPlaylistListVisible) ||
        !listEquals(_albumColumnOrder, newAlbumOrder) ||
        !setEquals(_albumVisibleColumns, newAlbumVisible) ||
        !listEquals(_artistColumnOrder, newArtistOrder) ||
        !setEquals(_artistVisibleColumns, newArtistVisible) ||
        !listEquals(_artistSplitColumnOrder, newArtistSplitOrder) ||
        !setEquals(_artistSplitVisibleColumns, newArtistSplitVisible) ||
        (!_isDraggingSplitWidth &&
            (_artistSplitPaneWidth - newArtistSplitPaneWidth).abs() > 0.01)) {
      setState(() {
        _showNowPlayingWaveform = newShowNowPlaying;
        _showInspectorWaveform = newShowInspector;
        _nowPlayingWaveformPoints = newNowPlayingPts;
        _inspectorWaveformPoints = newInspectorPts;
        _nowPlayingWaveformPulseAnimation = newNowPlayingPulse;
        _inspectorWaveformPulseAnimation = newInspectorPulse;
        _nowPlayingWaveformHoverTimeGuide = newNowPlayingHover;
        _inspectorWaveformHoverTimeGuide = newInspectorHover;
        _accentColor = newAccent;
        _themeMode = newThemeMode;
        _trackActivationMode = newTrackActivationMode;
        _notificationPosition = newNotificationPosition;
        _toastAutoDismiss = newToastAutoDismiss;
        _toastShowProgressBar = newToastShowProgressBar;
        _toastDurationSeconds = newToastDurationSeconds;
        _importCoverPreviewMode = newImportCoverPreviewMode;
        if (!_isDraggingPerformanceSlider) {
          _uiPerformancePreset = newUiPerfPreset;
          _uiShadowQuality = newUiShadowQuality;
          _uiBlurQuality = newUiBlurQuality;
          _uiEnableTranslucency = newUiTranslucency;
          _uiEnableAmbientEffects = newUiAmbient;
          _uiHighResCoverCache = newUiHighResCover;
          if (_performanceSliderController.value !=
              newUiPerfPreset.sliderIndex.toDouble()) {
            _performanceSliderController.value = newUiPerfPreset.sliderIndex
                .toDouble();
          }
        }
        if (!_isDraggingPerformanceSlider && !_isDraggingAnimationScaleSlider) {
          _uiAnimationScale = newUiAnimScale;
          if (_animationScaleSliderController.value != newUiAnimScale) {
            _animationScaleSliderController.value = newUiAnimScale;
          }
        }
        _trackViewMode = newTrackViewMode;
        _playlistViewMode = newPlaylistViewMode;
        _upNextViewMode = newUpNextViewMode;
        _showTrackHeader = newShowTrackHeader;
        _showPlaylistHeader = newShowPlaylistHeader;
        _showUpNextHeader = newShowUpNextHeader;
        _trackColumnOrder = newTrackOrder;
        _trackVisibleColumns = newTrackVisible;
        _trackListColumnOrder = newTrackListOrder;
        _trackListVisibleColumns = newTrackListVisible;
        _playlistColumnOrder = newPlaylistOrder;
        _playlistVisibleColumns = newPlaylistVisible;
        _upNextColumnOrder = newUpNextOrder;
        _upNextVisibleColumns = newUpNextVisible;
        _worksViewMode = newWorksViewMode;
        _playlistsViewMode = newPlaylistsViewMode;
        _albumsViewMode = newAlbumsViewMode;
        _artistsViewMode = newArtistsViewMode;
        _showWorksHeader = newShowWorksHeader;
        _showPlaylistsHeader = newShowPlaylistsHeader;
        _showAlbumsHeader = newShowAlbumsHeader;
        _showArtistsHeader = newShowArtistsHeader;
        _showArtistSplitHeader = newShowArtistSplitHeader;
        _workColumnOrder = newWorkOrder;
        _workVisibleColumns = newWorkVisible;
        _playlistListColumnOrder = newPlaylistListOrder;
        _playlistListVisibleColumns = newPlaylistListVisible;
        _albumColumnOrder = newAlbumOrder;
        _albumVisibleColumns = newAlbumVisible;
        _artistColumnOrder = newArtistOrder;
        _artistVisibleColumns = newArtistVisible;
        _artistSplitColumnOrder = newArtistSplitOrder;
        _artistSplitVisibleColumns = newArtistSplitVisible;
        if (_artistsViewMode != ArtistViewMode.split) {
          _isDraggingSplitWidth = false;
        }
        if (!_isDraggingSplitWidth) {
          _artistSplitPaneWidth = newArtistSplitPaneWidth;
        }

        final currentPts = _selectedTarget == WaveformTarget.nowPlaying
            ? _nowPlayingWaveformPoints
            : _inspectorWaveformPoints;
        final pct = _pointsToPercent(currentPts, _selectedTarget);
        if (_sliderController.value != pct.toDouble()) {
          _sliderController.value = pct.toDouble();
        }
        if (_densityController.text != '$pct') {
          _densityController.text = '$pct';
        }
      });
      if (!_isDraggingSplitWidth &&
          (_splitPaneWidthSliderController.value - _artistSplitPaneWidth)
                  .abs() >
              0.01) {
        _splitPaneWidthSliderController.value = _artistSplitPaneWidth;
      }
    }
  }

  @override
  void didUpdateWidget(covariant SettingsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.preferencesService != widget.preferencesService) {
      oldWidget.preferencesService?.removeListener(_onPreferencesChanged);
      widget.preferencesService?.addListener(_onPreferencesChanged);
      setState(() {
        _initPreferences();
      });
      _splitPaneWidthSliderController.value = _artistSplitPaneWidth;
    }
  }

  @override
  void dispose() {
    widget.preferencesService?.removeListener(_onPreferencesChanged);
    _densityFocusNode.removeListener(_onDensityFocusChanged);
    _densityFocusNode.dispose();
    _densityController.dispose();
    _sliderController.dispose();
    _performanceSliderController.dispose();
    _animationScaleSliderController.dispose();
    _splitPaneWidthSliderController.dispose();
    _perfSliderAnimController.removeListener(_onPerfSliderAnimTick);
    _perfSliderCurvedAnimation.dispose();
    _perfSliderAnimController.dispose();
    _sliderAnimController?.removeListener(_onSliderAnimTick);
    _sliderCurvedAnimation?.dispose();
    _sliderAnimController?.dispose();
    _colorPopoverController.dispose();
    super.dispose();
  }

  void _onDensityFocusChanged() {
    if (!_densityFocusNode.hasFocus) {
      final currentPts = _selectedTarget == WaveformTarget.nowPlaying
          ? _nowPlayingWaveformPoints
          : _inspectorWaveformPoints;
      final currentPct = _pointsToPercent(currentPts, _selectedTarget);
      final parsed = int.tryParse(_densityController.text.trim());
      final minPct = _minPercent(_selectedTarget);
      if (parsed == null || parsed < minPct || parsed > 100) {
        _densityController.text = '$currentPct';
      }
    }
  }

  void _animateSliderTo(double target) {
    if (_sliderAnimController == null || _sliderCurvedAnimation == null) return;
    _sliderAnimController!.removeListener(_onSliderAnimTick);
    _sliderAnimController!.stop();
    _sliderAnimController!.reset();
    final startVal = _sliderController.value;
    final minPct = _minPercent(_selectedTarget).toDouble();
    final clampedTarget = target.clamp(minPct, 100.0);
    _sliderAnimation = Tween<double>(
      begin: startVal,
      end: clampedTarget,
    ).animate(_sliderCurvedAnimation!);
    _sliderAnimController!.addListener(_onSliderAnimTick);
    _sliderAnimController!.forward();
  }

  void _onSliderAnimTick() {
    if (_sliderAnimation != null && mounted) {
      final current = _sliderAnimation!.value;
      _sliderController.value = current;
      final pct = current.round().clamp(_minPercent(_selectedTarget), 100);
      if (_densityController.text != '$pct') {
        _densityController.text = '$pct';
      }
      final pts = _percentToPoints(pct, _selectedTarget);
      if (_selectedTarget == WaveformTarget.nowPlaying) {
        if (_nowPlayingWaveformPoints != pts) {
          setState(() => _nowPlayingWaveformPoints = pts);
        }
      } else {
        if (_inspectorWaveformPoints != pts) {
          setState(() => _inspectorWaveformPoints = pts);
        }
      }
      if (_sliderAnimController != null && _sliderAnimController!.isCompleted) {
        _sliderAnimController!.removeListener(_onSliderAnimTick);
        _saveDensity(pts);
      }
    }
  }

  void _onTargetChanged(WaveformTarget target) {
    _sliderAnimController?.removeListener(_onSliderAnimTick);
    _sliderAnimController?.stop();
    _isDragging = false;
    setState(() {
      _selectedTarget = target;
      final maxPoints = target == WaveformTarget.nowPlaying ? 1200 : 300;
      var currentPts = target == WaveformTarget.nowPlaying
          ? _nowPlayingWaveformPoints
          : _inspectorWaveformPoints;
      currentPts = currentPts.clamp(10, maxPoints);
      if (target == WaveformTarget.nowPlaying) {
        _nowPlayingWaveformPoints = currentPts;
      } else {
        _inspectorWaveformPoints = currentPts;
      }
      final pct = _pointsToPercent(currentPts, target);
      _densityController.text = '$pct';
      _sliderController.value = pct.toDouble();
    });
  }

  void _onDensitySliderChanged(double val) {
    final pct = val.round().clamp(_minPercent(_selectedTarget), 100);
    final pts = _percentToPoints(pct, _selectedTarget);
    if (_densityController.text != '$pct') {
      _densityController.text = '$pct';
    }
    if (_isDragging) {
      if (_selectedTarget == WaveformTarget.nowPlaying) {
        if (_nowPlayingWaveformPoints != pts) {
          setState(() => _nowPlayingWaveformPoints = pts);
        }
      } else {
        if (_inspectorWaveformPoints != pts) {
          setState(() => _inspectorWaveformPoints = pts);
        }
      }
    } else if (!(_sliderAnimController?.isAnimating ?? false)) {
      _saveDensity(pts);
    }
  }

  void _onDensityInputSubmitted(String val) {
    final parsed = int.tryParse(val.trim());
    final currentPts = _selectedTarget == WaveformTarget.nowPlaying
        ? _nowPlayingWaveformPoints
        : _inspectorWaveformPoints;
    final currentPct = _pointsToPercent(currentPts, _selectedTarget);
    final minPct = _minPercent(_selectedTarget);
    final clampedPct = (parsed ?? currentPct).clamp(minPct, 100);
    final pts = _percentToPoints(clampedPct, _selectedTarget);
    _densityController.text = '$clampedPct';
    _sliderController.value = clampedPct.toDouble();
    _saveDensity(pts);
  }

  void _saveDensity(int pts) {
    final maxPts = _selectedTarget == WaveformTarget.nowPlaying ? 1200 : 300;
    final clamped = pts.clamp(10, maxPts);
    if (_selectedTarget == WaveformTarget.nowPlaying) {
      setState(() => _nowPlayingWaveformPoints = clamped);
      widget.preferencesService?.setNowPlayingWaveformPoints(clamped);
    } else {
      setState(() => _inspectorWaveformPoints = clamped);
      widget.preferencesService?.setInspectorWaveformPoints(clamped);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = LyraDesignSystemScope.of(context);
    final tokens = scope.tokens;

    return LyraSettingsLayout<SettingsNavSection>(
      title: 'Settings',
      sidebarWidth: 250.0,
      contentMaxWidth: 1280.0,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: LyraSpacing.xl,
        vertical: LyraSpacing.lg,
      ),
      selectedSection: _currentSection,
      onSectionChanged: (section) => setState(() => _currentSection = section),
      sections: [
        LyraSettingsSection<SettingsNavSection>(
          id: SettingsNavSection.appearance,
          label: 'Appearance',
          icon: LucideIcons.palette,
          builder: (context) => _buildAppearanceSection(context, tokens, scope),
        ),
        LyraSettingsSection<SettingsNavSection>(
          id: SettingsNavSection.performance,
          label: 'Performance',
          icon: LucideIcons.gauge,
          builder: (context) => _buildPerformanceSection(context, tokens),
        ),
        LyraSettingsSection<SettingsNavSection>(
          id: SettingsNavSection.views,
          label: 'Views & Layout',
          icon: LucideIcons.layoutList,
          builder: (context) => _buildViewsSection(context, tokens),
        ),
        LyraSettingsSection<SettingsNavSection>(
          id: SettingsNavSection.waveform,
          label: 'Waveform Visualization',
          icon: LucideIcons.activity,
          builder: (context) => _buildWaveformSection(context, tokens),
        ),
        LyraSettingsSection<SettingsNavSection>(
          id: SettingsNavSection.interaction,
          label: 'Interaction & Behavior',
          icon: LucideIcons.mousePointerClick,
          builder: (context) => _buildInteractionSection(context, tokens),
        ),
        LyraSettingsSection<SettingsNavSection>(
          id: SettingsNavSection.shortcuts,
          label: 'Keyboard Shortcuts',
          icon: LucideIcons.keyboard,
          builder: (context) => _buildShortcutsSection(context, tokens),
        ),
        LyraSettingsSection<SettingsNavSection>(
          id: SettingsNavSection.debug,
          label: 'Debug & Diagnostics',
          icon: LucideIcons.terminal,
          builder: (context) => _buildDebugSection(context, tokens),
        ),
      ],
    );
  }

  void _onPerfSliderAnimTick() {
    final anim = _perfSliderAnimation;
    if (mounted && anim != null) {
      _performanceSliderController.value = anim.value;
    }
  }

  void _animatePerformanceSliderTo(double targetValue) {
    final currentValue = _performanceSliderController.value;
    if ((currentValue - targetValue).abs() < 0.001) {
      _performanceSliderController.value = targetValue;
      return;
    }
    final perf =
        LyraDesignSystemScope.maybeOf(context)?.performance ??
        const LyraPerformanceConfig.high();
    final systemDisable = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final duration = perf.duration(
      const Duration(milliseconds: 180),
      systemDisableAnimations: systemDisable,
    );
    if (duration == Duration.zero) {
      _perfSliderAnimController.stop();
      _performanceSliderController.value = targetValue;
      return;
    }
    _perfSliderAnimController.duration = duration;
    _perfSliderAnimation = Tween<double>(
      begin: currentValue,
      end: targetValue,
    ).animate(_perfSliderCurvedAnimation);
    _perfSliderAnimController.forward(from: 0.0);
  }

  void _applyPerformancePreset(
    UiPerformancePreset preset, {
    bool persist = true,
    bool animateSlider = true,
  }) {
    setState(() {
      _uiPerformancePreset = preset;
      if (preset != UiPerformancePreset.custom) {
        final cfg = LyraPerformanceConfig.fromPreset(preset);
        _uiAnimationScale = cfg.animationScale;
        _uiShadowQuality = cfg.shadowQuality;
        _uiBlurQuality = cfg.blurQuality;
        _uiEnableTranslucency = cfg.enableTranslucency;
        _uiEnableAmbientEffects = cfg.enableAmbientEffects;
        _uiHighResCoverCache = cfg.highResCoverCache;
        if (_animationScaleSliderController.value != cfg.animationScale) {
          _animationScaleSliderController.value = cfg.animationScale;
        }
      }
    });
    final target = preset.sliderIndex.toDouble();
    if (animateSlider) {
      _animatePerformanceSliderTo(target);
    } else if (_performanceSliderController.value != target) {
      _perfSliderAnimController.stop();
      _performanceSliderController.value = target;
    }
    if (persist) {
      widget.preferencesService?.setUiPerformancePreset(preset);
    }
  }

  void _updateIndividualPerformance({
    double? animationScale,
    UiShadowQuality? shadowQuality,
    UiBlurQuality? blurQuality,
    bool? enableTranslucency,
    bool? enableAmbientEffects,
    bool? highResCoverCache,
    bool persist = true,
  }) {
    final normalizedScale = animationScale != null
        ? normalizeAnimationScale(animationScale)
        : null;
    setState(() {
      if (normalizedScale != null) {
        _uiAnimationScale = normalizedScale;
        if (_animationScaleSliderController.value != normalizedScale) {
          _animationScaleSliderController.value = normalizedScale;
        }
      }
      if (shadowQuality != null) _uiShadowQuality = shadowQuality;
      if (blurQuality != null) _uiBlurQuality = blurQuality;
      if (enableTranslucency != null) {
        _uiEnableTranslucency = enableTranslucency;
      }
      if (enableAmbientEffects != null) {
        _uiEnableAmbientEffects = enableAmbientEffects;
      }
      if (highResCoverCache != null) _uiHighResCoverCache = highResCoverCache;
      _uiPerformancePreset = UiPerformancePreset.custom;
    });
    _animatePerformanceSliderTo(
      UiPerformancePreset.custom.sliderIndex.toDouble(),
    );
    if (!persist) return;
    if (normalizedScale != null) {
      widget.preferencesService?.setUiAnimationScale(normalizedScale);
    }
    if (shadowQuality != null) {
      widget.preferencesService?.setUiShadowQuality(shadowQuality);
    }
    if (blurQuality != null) {
      widget.preferencesService?.setUiBlurQuality(blurQuality);
    }
    if (enableTranslucency != null) {
      widget.preferencesService?.setUiEnableTranslucency(enableTranslucency);
    }
    if (enableAmbientEffects != null) {
      widget.preferencesService?.setUiEnableAmbientEffects(
        enableAmbientEffects,
      );
    }
    if (highResCoverCache != null) {
      widget.preferencesService?.setUiHighResCoverCache(highResCoverCache);
    }
  }

  String _performancePresetSummary(UiPerformancePreset preset) {
    switch (preset) {
      case UiPerformancePreset.low:
        return 'Disables transitions, shadows, translucency, blur, and ambient effects to minimize CPU/GPU usage.';
      case UiPerformancePreset.balanced:
        return 'Uses 0.5x faster transitions with light shadows and subtle blur while disabling ambient effects.';
      case UiPerformancePreset.high:
        return 'Enables standard 1.0x animations, full shadows, frosted backdrop blur, and HiDPI cover decoding.';
      case UiPerformancePreset.custom:
        return 'Custom visual effects profile configured individually below.';
    }
  }

  Widget _buildPerformanceSection(
    BuildContext context,
    LyraThemeTokens tokens,
  ) {
    final systemDisableAnimations = MediaQuery.disableAnimationsOf(context);
    const presets = UiPerformancePreset.values;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Top Prominent Performance Level Slider Card
        LyraCard(
          padding: const EdgeInsets.all(LyraSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(LucideIcons.gauge, size: 20.0, color: tokens.primary),
                  const SizedBox(width: LyraSpacing.sm),
                  Text('Performance', style: LyraTypography.h3(tokens)),
                  const Spacer(),
                  Container(
                    key: const ValueKey('performance_active_preset_label'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: LyraSpacing.sm,
                      vertical: 4.0,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.secondary,
                      borderRadius: BorderRadius.circular(LyraRadius.sm),
                      border: Border.all(color: tokens.border),
                    ),
                    child: Text(
                      _uiPerformancePreset.label,
                      style: LyraTypography.small(tokens).copyWith(
                        fontWeight: FontWeight.w600,
                        color: tokens.text,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: LyraSpacing.md),
              Text(
                _performancePresetSummary(_uiPerformancePreset),
                style: LyraTypography.muted(tokens),
              ),
              const SizedBox(height: LyraSpacing.lg),
              // Horizontal 10px inset aligns the slider thumb's outer edges flush
              // with the text/container left and right boundaries.
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10.0),
                child: SizedBox(
                  width: double.infinity,
                  child: ShadSlider(
                    key: const ValueKey('performance_preset_slider'),
                    controller: _performanceSliderController,
                    min: 0.0,
                    max: (presets.length - 1).toDouble(),
                    onChangeStart: (_) {
                      _isDraggingPerformanceSlider = true;
                      _perfSliderAnimController.stop();
                    },
                    onChanged: (value) {
                      final next = UiPerformancePreset.fromSliderIndex(
                        value.round(),
                      );
                      if (next != _uiPerformancePreset) {
                        _applyPerformancePreset(
                          next,
                          persist: !_isDraggingPerformanceSlider,
                          animateSlider: false,
                        );
                      }
                    },
                    onChangeEnd: (value) {
                      _isDraggingPerformanceSlider = false;
                      final next = UiPerformancePreset.fromSliderIndex(
                        value.round(),
                      );
                      _applyPerformancePreset(
                        next,
                        persist: true,
                        animateSlider: true,
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: LyraSpacing.sm),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (final preset in presets)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _applyPerformancePreset(
                        preset,
                        persist: true,
                        animateSlider: true,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4.0),
                        child: Text(
                          preset.label,
                          key: ValueKey(
                            'performance_preset_step_${preset.name}',
                          ),
                          style: LyraTypography.small(tokens).copyWith(
                            fontWeight: _uiPerformancePreset == preset
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: _uiPerformancePreset == preset
                                ? tokens.text
                                : tokens.textMuted,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: LyraSpacing.lg),

        // Individual Visual & Performance Controls
        LyraCard(
          padding: const EdgeInsets.all(LyraSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Visual Effects & Rendering',
                style: LyraTypography.h4(tokens),
              ),
              const SizedBox(height: LyraSpacing.md),

              // 1. Animation Scale Slider (0.0 Off -> 1.0 Standard -> 2.0 Slower)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Animation Scale',
                              style: LyraTypography.p(
                                tokens,
                              ).copyWith(fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 2.0),
                            Text(
                              systemDisableAnimations
                                  ? 'System Reduce Motion is active; transitions are automatically minimized.'
                                  : '0.0 disables animations, 1.0 is standard speed, 2.0 slows transitions down.',
                              style: LyraTypography.muted(tokens),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: LyraSpacing.md),
                      Container(
                        key: const ValueKey(
                          'performance_animation_scale_value',
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: LyraSpacing.sm,
                          vertical: 4.0,
                        ),
                        decoration: BoxDecoration(
                          color: tokens.secondary,
                          borderRadius: BorderRadius.circular(LyraRadius.sm),
                          border: Border.all(color: tokens.border),
                        ),
                        child: Text(
                          '${_uiAnimationScale.toStringAsFixed(1)}x',
                          style: LyraTypography.small(tokens).copyWith(
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: LyraSpacing.md),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10.0),
                    child: SizedBox(
                      width: double.infinity,
                      child: ShadSlider(
                        key: const ValueKey(
                          'performance_animation_scale_slider',
                        ),
                        controller: _animationScaleSliderController,
                        min: 0.0,
                        max: 2.0,
                        divisions: 20,
                        onChangeStart: (_) {
                          _isDraggingAnimationScaleSlider = true;
                        },
                        onChanged: (value) {
                          final nextScale = normalizeAnimationScale(value);
                          if (nextScale != _uiAnimationScale) {
                            _updateIndividualPerformance(
                              animationScale: nextScale,
                              persist: !_isDraggingAnimationScaleSlider,
                            );
                          }
                        },
                        onChangeEnd: (value) {
                          _isDraggingAnimationScaleSlider = false;
                          final nextScale = normalizeAnimationScale(value);
                          _updateIndividualPerformance(
                            animationScale: nextScale,
                            persist: true,
                          );
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 4.0),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () =>
                            _updateIndividualPerformance(animationScale: 0.0),
                        child: Text(
                          '0.0 Off',
                          key: const ValueKey('performance_animation_scale_0'),
                          style: LyraTypography.small(tokens).copyWith(
                            color: _uiAnimationScale == 0.0
                                ? tokens.text
                                : tokens.textMuted,
                            fontWeight: _uiAnimationScale == 0.0
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ),
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () =>
                            _updateIndividualPerformance(animationScale: 1.0),
                        child: Text(
                          '1.0 Standard',
                          key: const ValueKey('performance_animation_scale_1'),
                          style: LyraTypography.small(tokens).copyWith(
                            color: _uiAnimationScale == 1.0
                                ? tokens.text
                                : tokens.textMuted,
                            fontWeight: _uiAnimationScale == 1.0
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ),
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () =>
                            _updateIndividualPerformance(animationScale: 2.0),
                        child: Text(
                          '2.0 Slow',
                          key: const ValueKey('performance_animation_scale_2'),
                          style: LyraTypography.small(tokens).copyWith(
                            color: _uiAnimationScale == 2.0
                                ? tokens.text
                                : tokens.textMuted,
                            fontWeight: _uiAnimationScale == 2.0
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: LyraSpacing.md),
                child: Container(height: 1.0, color: tokens.border),
              ),

              // 2. Shadows Quality (3-level: Off / Light / Full)
              _buildPerformanceSegmentedRow<UiShadowQuality>(
                tokens: tokens,
                title: 'Shadows',
                description:
                    'Controls elevation shadows on cards, menus, and floating panels (Off, Light, or Full).',
                values: UiShadowQuality.values,
                selected: _uiShadowQuality,
                labelOf: (v) => v.label,
                keyOf: (v) => ValueKey('performance_shadow_quality_${v.name}'),
                onSelected: (v) =>
                    _updateIndividualPerformance(shadowQuality: v),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: LyraSpacing.md),
                child: Container(height: 1.0, color: tokens.border),
              ),

              // 3. Backdrop Blur Quality (3-level: Off / Light / High)
              _buildPerformanceSegmentedRow<UiBlurQuality>(
                tokens: tokens,
                title: 'Backdrop Blur',
                description:
                    'Controls frosted glass background blur behind translucent context menus and overlays.',
                values: UiBlurQuality.values,
                selected: _uiBlurQuality,
                labelOf: (v) => v.label,
                keyOf: (v) => ValueKey('performance_blur_quality_${v.name}'),
                onSelected: (v) => _updateIndividualPerformance(blurQuality: v),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: LyraSpacing.md),
                child: Container(height: 1.0, color: tokens.border),
              ),

              // 4. Translucency
              _buildPerformanceToggleRow(
                tokens: tokens,
                switchKey: const ValueKey('performance_toggle_translucency'),
                title: 'Translucency',
                description:
                    'Use semi-transparent backgrounds for context menus and overlays instead of solid surfaces.',
                value: _uiEnableTranslucency,
                onChanged: (v) =>
                    _updateIndividualPerformance(enableTranslucency: v),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: LyraSpacing.md),
                child: Container(height: 1.0, color: tokens.border),
              ),

              // 5. Ambient & Hover Effects
              _buildPerformanceToggleRow(
                tokens: tokens,
                switchKey: const ValueKey('performance_toggle_ambient'),
                title: 'Ambient & Hover Effects',
                description:
                    'Enable card hover scaling, waveform pulse animations, and About logo entrance motion.',
                value: _uiEnableAmbientEffects,
                onChanged: (v) =>
                    _updateIndividualPerformance(enableAmbientEffects: v),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: LyraSpacing.md),
                child: Container(height: 1.0, color: tokens.border),
              ),

              // 6. High-Resolution Cover Cache
              _buildPerformanceToggleRow(
                tokens: tokens,
                switchKey: const ValueKey('performance_toggle_high_res_cover'),
                title: 'High-Resolution Cover Cache',
                description:
                    'Decode cover thumbnails at HiDPI scale. Disable on lower-memory devices to decode at 1x.',
                value: _uiHighResCoverCache,
                onChanged: (v) =>
                    _updateIndividualPerformance(highResCoverCache: v),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPerformanceSegmentedRow<T>({
    required LyraThemeTokens tokens,
    required String title,
    required String description,
    required List<T> values,
    required T selected,
    required String Function(T) labelOf,
    required Key Function(T) keyOf,
    required ValueChanged<T> onSelected,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final labelBlock = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: LyraTypography.p(
                tokens,
              ).copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 2.0),
            Text(description, style: LyraTypography.muted(tokens)),
          ],
        );
        final segmentedControl = DecoratedBox(
          decoration: BoxDecoration(
            color: tokens.background,
            borderRadius: BorderRadius.circular(LyraRadius.md),
            border: Border.all(color: tokens.border),
          ),
          child: Padding(
            padding: const EdgeInsets.all(3.0),
            child: Wrap(
              spacing: 2.0,
              runSpacing: 2.0,
              children: [
                for (final item in values)
                  LyraButton(
                    key: keyOf(item),
                    size: LyraButtonSize.sm,
                    variant: selected == item
                        ? LyraButtonVariant.secondary
                        : LyraButtonVariant.ghost,
                    onPressed: () => onSelected(item),
                    child: Text(labelOf(item)),
                  ),
              ],
            ),
          ),
        );

        if (constraints.maxWidth < 520.0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              labelBlock,
              const SizedBox(height: LyraSpacing.sm),
              segmentedControl,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: labelBlock),
            const SizedBox(width: LyraSpacing.md),
            segmentedControl,
          ],
        );
      },
    );
  }

  Widget _buildPerformanceToggleRow({
    required LyraThemeTokens tokens,
    required Key switchKey,
    required String title,
    required String description,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: LyraTypography.p(
                  tokens,
                ).copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 2.0),
              Text(description, style: LyraTypography.muted(tokens)),
            ],
          ),
        ),
        const SizedBox(width: LyraSpacing.md),
        LyraSwitch(key: switchKey, value: value, onChanged: onChanged),
      ],
    );
  }

  Widget _buildAppearanceSection(
    BuildContext context,
    LyraThemeTokens tokens,
    LyraDesignSystemScope scope,
  ) {
    final isCustom =
        parseHexColor(_accentColor) != null &&
        !kAccentColorOptions.any((o) => o.key == _accentColor);
    final customColor = parseHexColor(_accentColor) ?? const Color(0xFF3B82F6);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 880.0;

        final controlsCard = LyraCard(
          padding: const EdgeInsets.all(LyraSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(LucideIcons.palette, size: 20.0, color: tokens.primary),
                  const SizedBox(width: LyraSpacing.sm),
                  Text('Appearance', style: LyraTypography.h3(tokens)),
                ],
              ),
              const SizedBox(height: LyraSpacing.lg),

              // Theme Mode Selection
              Text(
                'Theme Mode',
                style: LyraTypography.p(
                  tokens,
                ).copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: LyraSpacing.sm),
              Wrap(
                spacing: LyraSpacing.md,
                runSpacing: LyraSpacing.sm,
                children: [
                  _ThemeOptionCard(
                    label: 'Zinc Dark',
                    mode: ThemeMode.dark,
                    icon: LucideIcons.moon,
                    isSelected: _themeMode == ThemeMode.dark,
                    onTap: () {
                      setState(() => _themeMode = ThemeMode.dark);
                      scope.setThemeMode(ThemeMode.dark);
                      widget.preferencesService?.setThemeMode(ThemeMode.dark);
                    },
                    tokens: tokens,
                  ),
                  _ThemeOptionCard(
                    label: 'Zinc Light',
                    mode: ThemeMode.light,
                    icon: LucideIcons.sun,
                    isSelected: _themeMode == ThemeMode.light,
                    onTap: () {
                      setState(() => _themeMode = ThemeMode.light);
                      scope.setThemeMode(ThemeMode.light);
                      widget.preferencesService?.setThemeMode(ThemeMode.light);
                    },
                    tokens: tokens,
                  ),
                  _ThemeOptionCard(
                    label: 'System',
                    mode: ThemeMode.system,
                    icon: LucideIcons.monitor,
                    isSelected: _themeMode == ThemeMode.system,
                    onTap: () {
                      setState(() => _themeMode = ThemeMode.system);
                      scope.setThemeMode(ThemeMode.system);
                      widget.preferencesService?.setThemeMode(ThemeMode.system);
                    },
                    tokens: tokens,
                  ),
                ],
              ),

              const SizedBox(height: LyraSpacing.lg),
              Container(height: 1.0, color: tokens.border),
              const SizedBox(height: LyraSpacing.lg),

              // Accent Color Selection
              Text(
                'Accent Color',
                style: LyraTypography.p(
                  tokens,
                ).copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: LyraSpacing.md),
              Wrap(
                spacing: LyraSpacing.sm,
                runSpacing: LyraSpacing.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ...kAccentColorOptions.map((opt) {
                    final isSelected = _accentColor == opt.key;
                    return _AccentColorCard(
                      option: opt,
                      isSelected: isSelected,
                      onTap: () {
                        setState(() => _accentColor = opt.key);
                        widget.preferencesService?.setAccentColor(opt.key);
                      },
                      tokens: tokens,
                    );
                  }),
                  ShadPopover(
                    controller: _colorPopoverController,
                    popover: (context) {
                      return _CustomColorPopoverContent(
                        initialColor: customColor,
                        tokens: tokens,
                        onApply: (hexStr) {
                          setState(() => _accentColor = hexStr);
                          widget.preferencesService?.setAccentColor(hexStr);
                          _colorPopoverController.hide();
                        },
                      );
                    },
                    child: Semantics(
                      button: true,
                      selected: isCustom,
                      label: isCustom
                          ? 'Custom accent color selected'
                          : 'Custom accent color picker',
                      child: MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _colorPopoverController.toggle(),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: LyraSpacing.sm,
                              vertical: 6.0,
                            ),
                            decoration: BoxDecoration(
                              color: isCustom
                                  ? tokens.secondary
                                  : Colors.transparent,
                              borderRadius: LyraRadius.mdRadius,
                              border: Border.all(
                                color: isCustom ? tokens.ring : tokens.border,
                                width: isCustom ? 2.0 : 1.0,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 12.0,
                                  height: 12.0,
                                  decoration: BoxDecoration(
                                    color: isCustom
                                        ? customColor
                                        : tokens.textMuted,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6.0),
                                Text(
                                  isCustom
                                      ? '#${_accentColor.replaceAll('#', '').toUpperCase()}'
                                      : 'Custom...',
                                  style: LyraTypography.small(tokens).copyWith(
                                    fontWeight: isCustom
                                        ? FontWeight.w600
                                        : FontWeight.normal,
                                    color: isCustom
                                        ? tokens.text
                                        : tokens.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );

        final previewCard = _AppearancePreviewCard(
          tokens: tokens,
          accentColor: _accentColor,
          themeMode: _themeMode,
        );

        if (isWide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 6, child: controlsCard),
              const SizedBox(width: LyraSpacing.lg),
              Expanded(flex: 5, child: previewCard),
            ],
          );
        } else {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              controlsCard,
              const SizedBox(height: LyraSpacing.lg),
              previewCard,
            ],
          );
        }
      },
    );
  }

  static double _clampSplitPaneWidth(double value) {
    if (!value.isFinite) {
      return PreferencesService.defaultArtistSplitPaneWidth;
    }
    return value.clamp(
      PreferencesService.minArtistSplitPaneWidth,
      PreferencesService.maxArtistSplitPaneWidth,
    );
  }

  static List<T> _normalizeColumnOrder<T>(
    List<T> allValues,
    List<String>? saved, {
    required String Function(T) nameOf,
  }) {
    if (saved == null || saved.isEmpty) {
      return List<T>.from(allValues);
    }
    final byName = {for (final c in allValues) nameOf(c): c};
    final result = <T>[];
    final seen = <T>{};
    for (final name in saved) {
      final col = byName[name];
      if (col != null && seen.add(col)) {
        result.add(col);
      }
    }
    for (final col in allValues) {
      if (seen.add(col)) {
        result.add(col);
      }
    }
    return result;
  }

  static Set<T> _normalizeVisibleColumns<T>(
    List<T> allValues,
    Iterable<String>? saved, {
    required String Function(T) nameOf,
    required Set<T> defaults,
    required bool Function(T) isMandatory,
  }) {
    final byName = {for (final c in allValues) nameOf(c): c};
    final result = saved == null
        ? Set<T>.from(defaults)
        : saved.map((n) => byName[n]).whereType<T>().toSet();
    for (final col in allValues) {
      if (isMandatory(col)) {
        result.add(col);
      }
    }
    if (result.isEmpty) {
      result.addAll(defaults);
    }
    return result;
  }

  bool _isLibraryTarget(ViewSettingsTarget target) =>
      target == ViewSettingsTarget.works ||
      target == ViewSettingsTarget.playlists ||
      target == ViewSettingsTarget.albums ||
      target == ViewSettingsTarget.artists;

  bool get _isArtistsSplitSelected =>
      _selectedViewTarget == ViewSettingsTarget.artists &&
      _artistsViewMode == ArtistViewMode.split;

  LibraryViewMode _libraryViewModeForTarget(ViewSettingsTarget target) {
    switch (target) {
      case ViewSettingsTarget.works:
        return _worksViewMode;
      case ViewSettingsTarget.playlists:
        return _playlistsViewMode;
      case ViewSettingsTarget.albums:
        return _albumsViewMode;
      case ViewSettingsTarget.artists:
      case ViewSettingsTarget.tracks:
      case ViewSettingsTarget.playlist:
      case ViewSettingsTarget.upNext:
        return LibraryViewMode.list;
    }
  }

  void _setLibraryViewModeForTarget(
    ViewSettingsTarget target,
    LibraryViewMode mode,
  ) {
    setState(() {
      switch (target) {
        case ViewSettingsTarget.works:
          _worksViewMode = mode;
          break;
        case ViewSettingsTarget.playlists:
          _playlistsViewMode = mode;
          break;
        case ViewSettingsTarget.albums:
          _albumsViewMode = mode;
          break;
        case ViewSettingsTarget.artists:
        case ViewSettingsTarget.tracks:
        case ViewSettingsTarget.playlist:
        case ViewSettingsTarget.upNext:
          break;
      }
    });
    switch (target) {
      case ViewSettingsTarget.works:
        widget.preferencesService?.setWorksViewMode(mode);
        break;
      case ViewSettingsTarget.playlists:
        widget.preferencesService?.setPlaylistsViewMode(mode);
        break;
      case ViewSettingsTarget.albums:
        widget.preferencesService?.setAlbumsViewMode(mode);
        break;
      case ViewSettingsTarget.artists:
      case ViewSettingsTarget.tracks:
      case ViewSettingsTarget.playlist:
      case ViewSettingsTarget.upNext:
        break;
    }
  }

  void _finishSplitWidthDrag() {
    if (!_isDraggingSplitWidth) return;
    _isDraggingSplitWidth = false;
    final clamped = _clampSplitPaneWidth(_artistSplitPaneWidth).roundToDouble();
    if ((_splitPaneWidthSliderController.value - clamped).abs() > 0.001) {
      _splitPaneWidthSliderController.value = clamped;
    }
    final prefs = widget.preferencesService;
    if (prefs != null && (prefs.artistSplitPaneWidth - clamped).abs() > 0.001) {
      prefs.setArtistSplitPaneWidth(clamped);
    }
  }

  void _setArtistsViewMode(ArtistViewMode mode) {
    if (mode != ArtistViewMode.split) {
      _finishSplitWidthDrag();
    }
    setState(() {
      _artistsViewMode = mode;
    });
    widget.preferencesService?.setArtistsViewMode(mode);
  }

  void _applyArtistSplitPaneWidth(
    double value, {
    required bool persist,
    required bool syncController,
  }) {
    if (!value.isFinite) return;
    final clamped = _clampSplitPaneWidth(value).roundToDouble();
    if ((_artistSplitPaneWidth - clamped).abs() > 0.001) {
      setState(() {
        _artistSplitPaneWidth = clamped;
      });
    }
    if (syncController &&
        (_splitPaneWidthSliderController.value - clamped).abs() > 0.001) {
      _splitPaneWidthSliderController.value = clamped;
    }
    if (persist) {
      final prefs = widget.preferencesService;
      if (prefs != null &&
          (prefs.artistSplitPaneWidth - clamped).abs() > 0.001) {
        prefs.setArtistSplitPaneWidth(clamped);
      }
    }
  }

  TrackListViewMode _viewModeForTarget(ViewSettingsTarget target) {
    switch (target) {
      case ViewSettingsTarget.tracks:
        return _trackViewMode;
      case ViewSettingsTarget.playlist:
        return _playlistViewMode;
      case ViewSettingsTarget.upNext:
        return _upNextViewMode;
      case ViewSettingsTarget.works:
      case ViewSettingsTarget.playlists:
      case ViewSettingsTarget.albums:
      case ViewSettingsTarget.artists:
        throw StateError('Unsupported track view target: $target');
    }
  }

  void _setViewModeForTarget(
    ViewSettingsTarget target,
    TrackListViewMode mode,
  ) {
    setState(() {
      switch (target) {
        case ViewSettingsTarget.tracks:
          _trackViewMode = mode;
          break;
        case ViewSettingsTarget.playlist:
          _playlistViewMode = mode;
          break;
        case ViewSettingsTarget.upNext:
          _upNextViewMode = mode;
          break;
        case ViewSettingsTarget.works:
        case ViewSettingsTarget.playlists:
        case ViewSettingsTarget.albums:
        case ViewSettingsTarget.artists:
          throw StateError('Unsupported track view target: $target');
      }
    });
    switch (target) {
      case ViewSettingsTarget.tracks:
        widget.preferencesService?.setTrackViewMode(mode);
        break;
      case ViewSettingsTarget.playlist:
        widget.preferencesService?.setPlaylistViewMode(mode);
        break;
      case ViewSettingsTarget.upNext:
        widget.preferencesService?.setUpNextViewMode(mode);
        break;
      case ViewSettingsTarget.works:
      case ViewSettingsTarget.playlists:
      case ViewSettingsTarget.albums:
      case ViewSettingsTarget.artists:
        throw StateError('Unsupported track view target: $target');
    }
  }

  bool _showHeaderForTarget(ViewSettingsTarget target) {
    switch (target) {
      case ViewSettingsTarget.tracks:
        return _showTrackHeader;
      case ViewSettingsTarget.playlist:
        return _showPlaylistHeader;
      case ViewSettingsTarget.upNext:
        return _showUpNextHeader;
      case ViewSettingsTarget.works:
        return _showWorksHeader;
      case ViewSettingsTarget.playlists:
        return _showPlaylistsHeader;
      case ViewSettingsTarget.albums:
        return _showAlbumsHeader;
      case ViewSettingsTarget.artists:
        return _artistsViewMode == ArtistViewMode.split
            ? _showArtistSplitHeader
            : _showArtistsHeader;
    }
  }

  Key _showHeaderSwitchKeyForTarget(ViewSettingsTarget target) {
    switch (target) {
      case ViewSettingsTarget.tracks:
        return const Key('tracks_show_header_switch');
      case ViewSettingsTarget.playlist:
        return const Key('playlist_show_header_switch');
      case ViewSettingsTarget.upNext:
        return const Key('up_next_show_header_switch');
      case ViewSettingsTarget.works:
        return const Key('works_show_header_switch');
      case ViewSettingsTarget.playlists:
        return const Key('playlists_show_header_switch');
      case ViewSettingsTarget.albums:
        return const Key('albums_show_header_switch');
      case ViewSettingsTarget.artists:
        return _artistsViewMode == ArtistViewMode.split
            ? const Key('artists_split_show_header_switch')
            : const Key('artists_show_header_switch');
    }
  }

  void _setShowHeaderForTarget(ViewSettingsTarget target, bool show) {
    final isArtistSplit =
        target == ViewSettingsTarget.artists &&
        _artistsViewMode == ArtistViewMode.split;
    setState(() {
      switch (target) {
        case ViewSettingsTarget.tracks:
          _showTrackHeader = show;
          break;
        case ViewSettingsTarget.playlist:
          _showPlaylistHeader = show;
          break;
        case ViewSettingsTarget.upNext:
          _showUpNextHeader = show;
          break;
        case ViewSettingsTarget.works:
          _showWorksHeader = show;
          break;
        case ViewSettingsTarget.playlists:
          _showPlaylistsHeader = show;
          break;
        case ViewSettingsTarget.albums:
          _showAlbumsHeader = show;
          break;
        case ViewSettingsTarget.artists:
          if (isArtistSplit) {
            _showArtistSplitHeader = show;
          } else {
            _showArtistsHeader = show;
          }
          break;
      }
    });
    switch (target) {
      case ViewSettingsTarget.tracks:
        widget.preferencesService?.setShowTrackHeader(show);
        break;
      case ViewSettingsTarget.playlist:
        widget.preferencesService?.setShowPlaylistHeader(show);
        break;
      case ViewSettingsTarget.upNext:
        widget.preferencesService?.setShowUpNextHeader(show);
        break;
      case ViewSettingsTarget.works:
        widget.preferencesService?.setShowWorksHeader(show);
        break;
      case ViewSettingsTarget.playlists:
        widget.preferencesService?.setShowPlaylistsHeader(show);
        break;
      case ViewSettingsTarget.albums:
        widget.preferencesService?.setShowAlbumsHeader(show);
        break;
      case ViewSettingsTarget.artists:
        if (isArtistSplit) {
          widget.preferencesService?.setShowArtistSplitHeader(show);
        } else {
          widget.preferencesService?.setShowArtistsHeader(show);
        }
        break;
    }
  }

  bool _isTracksListMode(ViewSettingsTarget target) =>
      target == ViewSettingsTarget.tracks &&
      _trackViewMode == TrackListViewMode.list;

  List<TrackColumn> _columnOrderForTarget(ViewSettingsTarget target) {
    switch (target) {
      case ViewSettingsTarget.tracks:
        return _isTracksListMode(target)
            ? _trackListColumnOrder
            : _trackColumnOrder;
      case ViewSettingsTarget.playlist:
        return _playlistColumnOrder;
      case ViewSettingsTarget.upNext:
        return _upNextColumnOrder;
      case ViewSettingsTarget.works:
      case ViewSettingsTarget.playlists:
      case ViewSettingsTarget.albums:
      case ViewSettingsTarget.artists:
        throw StateError('Unsupported track view target: $target');
    }
  }

  void _setColumnOrderForTarget(
    ViewSettingsTarget target,
    List<TrackColumn> order,
  ) {
    final isTracksList = _isTracksListMode(target);
    setState(() {
      switch (target) {
        case ViewSettingsTarget.tracks:
          if (isTracksList) {
            _trackListColumnOrder = order;
          } else {
            _trackColumnOrder = order;
          }
          break;
        case ViewSettingsTarget.playlist:
          _playlistColumnOrder = order;
          break;
        case ViewSettingsTarget.upNext:
          _upNextColumnOrder = order;
          break;
        case ViewSettingsTarget.works:
        case ViewSettingsTarget.playlists:
        case ViewSettingsTarget.albums:
        case ViewSettingsTarget.artists:
          throw StateError('Unsupported track view target: $target');
      }
    });
    final names = order.map((c) => c.name).toList();
    switch (target) {
      case ViewSettingsTarget.tracks:
        if (isTracksList) {
          widget.preferencesService?.setTrackListColumnOrder(names);
        } else {
          widget.preferencesService?.setTrackColumnOrder(names);
        }
        break;
      case ViewSettingsTarget.playlist:
        widget.preferencesService?.setPlaylistColumnOrder(names);
        break;
      case ViewSettingsTarget.upNext:
        widget.preferencesService?.setUpNextColumnOrder(names);
        break;
      case ViewSettingsTarget.works:
      case ViewSettingsTarget.playlists:
      case ViewSettingsTarget.albums:
      case ViewSettingsTarget.artists:
        throw StateError('Unsupported track view target: $target');
    }
  }

  Set<TrackColumn> _visibleColumnsForTarget(ViewSettingsTarget target) {
    switch (target) {
      case ViewSettingsTarget.tracks:
        return _isTracksListMode(target)
            ? _trackListVisibleColumns
            : _trackVisibleColumns;
      case ViewSettingsTarget.playlist:
        return _playlistVisibleColumns;
      case ViewSettingsTarget.upNext:
        return _upNextVisibleColumns;
      case ViewSettingsTarget.works:
      case ViewSettingsTarget.playlists:
      case ViewSettingsTarget.albums:
      case ViewSettingsTarget.artists:
        throw StateError('Unsupported track view target: $target');
    }
  }

  Set<TrackColumn> _defaultVisibleForTarget(ViewSettingsTarget target) {
    switch (target) {
      case ViewSettingsTarget.tracks:
        return TrackColumn.defaultVisibleColumns;
      case ViewSettingsTarget.playlist:
        return PlaylistDetailView.defaultVisibleColumns;
      case ViewSettingsTarget.upNext:
        return UpNextTab.defaultVisibleColumns;
      case ViewSettingsTarget.works:
      case ViewSettingsTarget.playlists:
      case ViewSettingsTarget.albums:
      case ViewSettingsTarget.artists:
        throw StateError('Unsupported track view target: $target');
    }
  }

  void _setVisibleColumnsForTarget(
    ViewSettingsTarget target,
    Set<TrackColumn> visible,
  ) {
    final isTracksList = _isTracksListMode(target);
    setState(() {
      switch (target) {
        case ViewSettingsTarget.tracks:
          if (isTracksList) {
            _trackListVisibleColumns = visible;
          } else {
            _trackVisibleColumns = visible;
          }
          break;
        case ViewSettingsTarget.playlist:
          _playlistVisibleColumns = visible;
          break;
        case ViewSettingsTarget.upNext:
          _upNextVisibleColumns = visible;
          break;
        case ViewSettingsTarget.works:
        case ViewSettingsTarget.playlists:
        case ViewSettingsTarget.albums:
        case ViewSettingsTarget.artists:
          throw StateError('Unsupported track view target: $target');
      }
    });
    final names = visible.map((c) => c.name).toSet();
    switch (target) {
      case ViewSettingsTarget.tracks:
        if (isTracksList) {
          widget.preferencesService?.setTrackListVisibleColumns(names);
        } else {
          widget.preferencesService?.setTrackVisibleColumns(names);
        }
        break;
      case ViewSettingsTarget.playlist:
        widget.preferencesService?.setPlaylistVisibleColumns(names);
        break;
      case ViewSettingsTarget.upNext:
        widget.preferencesService?.setUpNextVisibleColumns(names);
        break;
      case ViewSettingsTarget.works:
      case ViewSettingsTarget.playlists:
      case ViewSettingsTarget.albums:
      case ViewSettingsTarget.artists:
        throw StateError('Unsupported track view target: $target');
    }
  }

  void _reorderLibraryColumns(
    ViewSettingsTarget target,
    int oldIndex,
    int newIndex,
  ) {
    if (newIndex > oldIndex) {
      newIndex -= 1;
    }
    if (oldIndex == newIndex) return;
    switch (target) {
      case ViewSettingsTarget.works:
        final next = List<WorkColumn>.from(_workColumnOrder);
        next.insert(newIndex, next.removeAt(oldIndex));
        setState(() => _workColumnOrder = next);
        widget.preferencesService?.setWorkColumnOrder(
          next.map((c) => c.name).toList(),
        );
        break;
      case ViewSettingsTarget.playlists:
        final next = List<PlaylistColumn>.from(_playlistListColumnOrder);
        next.insert(newIndex, next.removeAt(oldIndex));
        setState(() => _playlistListColumnOrder = next);
        widget.preferencesService?.setPlaylistListColumnOrder(
          next.map((c) => c.name).toList(),
        );
        break;
      case ViewSettingsTarget.albums:
        final next = List<AlbumColumn>.from(_albumColumnOrder);
        next.insert(newIndex, next.removeAt(oldIndex));
        setState(() => _albumColumnOrder = next);
        widget.preferencesService?.setAlbumColumnOrder(
          next.map((c) => c.name).toList(),
        );
        break;
      case ViewSettingsTarget.artists:
        if (_artistsViewMode == ArtistViewMode.split) {
          final next = List<ArtistColumn>.from(_artistSplitColumnOrder);
          next.insert(newIndex, next.removeAt(oldIndex));
          setState(() => _artistSplitColumnOrder = next);
          widget.preferencesService?.setArtistSplitColumnOrder(
            next.map((c) => c.name).toList(),
          );
        } else {
          final next = List<ArtistColumn>.from(_artistColumnOrder);
          next.insert(newIndex, next.removeAt(oldIndex));
          setState(() => _artistColumnOrder = next);
          widget.preferencesService?.setArtistColumnOrder(
            next.map((c) => c.name).toList(),
          );
        }
        break;
      case ViewSettingsTarget.tracks:
      case ViewSettingsTarget.playlist:
      case ViewSettingsTarget.upNext:
        break;
    }
  }

  void _toggleLibraryColumn(ViewSettingsTarget target, String columnName) {
    void toggleSet<T>(
      List<T> values,
      Set<T> current,
      String Function(T) nameOf,
      bool Function(T) isMandatory,
      void Function(Set<T>) apply,
    ) {
      T? match;
      for (final v in values) {
        if (nameOf(v) == columnName) {
          match = v;
          break;
        }
      }
      if (match == null || isMandatory(match)) return;
      final isVisible = current.contains(match);
      if (isVisible && current.length <= 1) return;
      final next = Set<T>.from(current);
      if (isVisible) {
        next.remove(match);
      } else {
        next.add(match);
      }
      apply(next);
    }

    switch (target) {
      case ViewSettingsTarget.works:
        toggleSet<WorkColumn>(
          WorkColumn.values,
          _workVisibleColumns,
          (c) => c.name,
          (c) => c.isMandatory,
          (next) {
            setState(() => _workVisibleColumns = next);
            widget.preferencesService?.setWorkVisibleColumns(
              next.map((c) => c.name).toSet(),
            );
          },
        );
        break;
      case ViewSettingsTarget.playlists:
        toggleSet<PlaylistColumn>(
          PlaylistColumn.values,
          _playlistListVisibleColumns,
          (c) => c.name,
          (c) => c.isMandatory,
          (next) {
            setState(() => _playlistListVisibleColumns = next);
            widget.preferencesService?.setPlaylistListVisibleColumns(
              next.map((c) => c.name).toSet(),
            );
          },
        );
        break;
      case ViewSettingsTarget.albums:
        toggleSet<AlbumColumn>(
          AlbumColumn.values,
          _albumVisibleColumns,
          (c) => c.name,
          (c) => c.isMandatory,
          (next) {
            setState(() => _albumVisibleColumns = next);
            widget.preferencesService?.setAlbumVisibleColumns(
              next.map((c) => c.name).toSet(),
            );
          },
        );
        break;
      case ViewSettingsTarget.artists:
        if (_artistsViewMode == ArtistViewMode.split) {
          toggleSet<ArtistColumn>(
            ArtistColumn.values,
            _artistSplitVisibleColumns,
            (c) => c.name,
            (c) => c.isMandatory,
            (next) {
              setState(() => _artistSplitVisibleColumns = next);
              widget.preferencesService?.setArtistSplitVisibleColumns(
                next.map((c) => c.name).toSet(),
              );
            },
          );
        } else {
          toggleSet<ArtistColumn>(
            ArtistColumn.values,
            _artistVisibleColumns,
            (c) => c.name,
            (c) => c.isMandatory,
            (next) {
              setState(() => _artistVisibleColumns = next);
              widget.preferencesService?.setArtistVisibleColumns(
                next.map((c) => c.name).toSet(),
              );
            },
          );
        }
        break;
      case ViewSettingsTarget.tracks:
      case ViewSettingsTarget.playlist:
      case ViewSettingsTarget.upNext:
        break;
    }
  }

  void _resetLibraryTargetColumns(ViewSettingsTarget target) {
    switch (target) {
      case ViewSettingsTarget.works:
        final order = List<WorkColumn>.from(WorkColumn.values);
        final visible = Set<WorkColumn>.from(WorkColumn.defaultVisibleColumns);
        setState(() {
          _workColumnOrder = order;
          _workVisibleColumns = visible;
        });
        widget.preferencesService?.setWorkColumnOrder(
          order.map((c) => c.name).toList(),
        );
        widget.preferencesService?.setWorkVisibleColumns(
          visible.map((c) => c.name).toSet(),
        );
        break;
      case ViewSettingsTarget.playlists:
        final order = List<PlaylistColumn>.from(PlaylistColumn.values);
        final visible = Set<PlaylistColumn>.from(
          PlaylistColumn.defaultVisibleColumns,
        );
        setState(() {
          _playlistListColumnOrder = order;
          _playlistListVisibleColumns = visible;
        });
        widget.preferencesService?.setPlaylistListColumnOrder(
          order.map((c) => c.name).toList(),
        );
        widget.preferencesService?.setPlaylistListVisibleColumns(
          visible.map((c) => c.name).toSet(),
        );
        break;
      case ViewSettingsTarget.albums:
        final order = List<AlbumColumn>.from(AlbumColumn.values);
        final visible = Set<AlbumColumn>.from(
          AlbumColumn.defaultVisibleColumns,
        );
        setState(() {
          _albumColumnOrder = order;
          _albumVisibleColumns = visible;
        });
        widget.preferencesService?.setAlbumColumnOrder(
          order.map((c) => c.name).toList(),
        );
        widget.preferencesService?.setAlbumVisibleColumns(
          visible.map((c) => c.name).toSet(),
        );
        break;
      case ViewSettingsTarget.artists:
        if (_artistsViewMode == ArtistViewMode.split) {
          final order = List<ArtistColumn>.from(ArtistColumn.values);
          final visible = Set<ArtistColumn>.from(
            ArtistColumn.defaultSplitVisibleColumns,
          );
          const defaultWidth = PreferencesService.defaultArtistSplitPaneWidth;
          setState(() {
            _isDraggingSplitWidth = false;
            _artistSplitColumnOrder = order;
            _artistSplitVisibleColumns = visible;
            _artistSplitPaneWidth = defaultWidth;
          });
          _splitPaneWidthSliderController.value = defaultWidth;
          widget.preferencesService?.setArtistSplitColumnOrder(
            order.map((c) => c.name).toList(),
          );
          widget.preferencesService?.setArtistSplitVisibleColumns(
            visible.map((c) => c.name).toSet(),
          );
          widget.preferencesService?.resetArtistSplitPaneWidth();
        } else {
          final order = List<ArtistColumn>.from(ArtistColumn.values);
          final visible = Set<ArtistColumn>.from(
            ArtistColumn.defaultVisibleColumns,
          );
          setState(() {
            _artistColumnOrder = order;
            _artistVisibleColumns = visible;
          });
          widget.preferencesService?.setArtistColumnOrder(
            order.map((c) => c.name).toList(),
          );
          widget.preferencesService?.setArtistVisibleColumns(
            visible.map((c) => c.name).toSet(),
          );
        }
        break;
      case ViewSettingsTarget.tracks:
      case ViewSettingsTarget.playlist:
      case ViewSettingsTarget.upNext:
        break;
    }
  }

  List<({String name, String label, bool isMandatory, bool isVisible})>
  _libraryColumnEntries(ViewSettingsTarget target) {
    switch (target) {
      case ViewSettingsTarget.works:
        return [
          for (final c in _workColumnOrder)
            (
              name: c.name,
              label: c.label,
              isMandatory: c.isMandatory,
              isVisible: _workVisibleColumns.contains(c),
            ),
        ];
      case ViewSettingsTarget.playlists:
        return [
          for (final c in _playlistListColumnOrder)
            (
              name: c.name,
              label: c.label,
              isMandatory: c.isMandatory,
              isVisible: _playlistListVisibleColumns.contains(c),
            ),
        ];
      case ViewSettingsTarget.albums:
        return [
          for (final c in _albumColumnOrder)
            (
              name: c.name,
              label: c.label,
              isMandatory: c.isMandatory,
              isVisible: _albumVisibleColumns.contains(c),
            ),
        ];
      case ViewSettingsTarget.artists:
        final isSplit = _artistsViewMode == ArtistViewMode.split;
        final order = isSplit ? _artistSplitColumnOrder : _artistColumnOrder;
        final visible = isSplit
            ? _artistSplitVisibleColumns
            : _artistVisibleColumns;
        return [
          for (final c in order)
            (
              name: c.name,
              label: c.label,
              isMandatory: c.isMandatory,
              isVisible: visible.contains(c),
            ),
        ];
      case ViewSettingsTarget.tracks:
      case ViewSettingsTarget.playlist:
      case ViewSettingsTarget.upNext:
        return const [];
    }
  }

  Widget _buildLibraryViewsControls(
    LyraThemeTokens tokens,
    ViewSettingsTarget target,
  ) {
    final isArtists = target == ViewSettingsTarget.artists;
    final isCard = isArtists
        ? _artistsViewMode == ArtistViewMode.card
        : _libraryViewModeForTarget(target) == LibraryViewMode.card;
    final isArtistSplit = isArtists && _artistsViewMode == ArtistViewMode.split;
    final showHeader = _showHeaderForTarget(target);
    final entries = _libraryColumnEntries(target);
    final visibleCount = entries.where((e) => e.isVisible).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SettingRow(
          title: 'Display Mode',
          trailing: isArtists
              ? ArtistViewModeToggle(
                  mode: _artistsViewMode,
                  onModeChanged: _setArtistsViewMode,
                  listButtonKey: const Key('settings_view_mode_list'),
                  splitButtonKey: const Key('settings_view_mode_split'),
                  cardButtonKey: const Key('settings_view_mode_card'),
                )
              : LibraryViewModeToggle(
                  mode: _libraryViewModeForTarget(target),
                  onModeChanged: (mode) =>
                      _setLibraryViewModeForTarget(target, mode),
                  listButtonKey: const Key('settings_view_mode_list'),
                  cardButtonKey: const Key('settings_view_mode_card'),
                ),
          tokens: tokens,
        ),
        if (!isCard) ...[
          const SizedBox(height: LyraSpacing.md),
          _SettingRow(
            title: 'Show Header Bar',
            trailing: LyraSwitch(
              key: _showHeaderSwitchKeyForTarget(target),
              value: showHeader,
              onChanged: (val) => _setShowHeaderForTarget(target, val),
            ),
            tokens: tokens,
          ),
          if (isArtistSplit) ...[
            const SizedBox(height: LyraSpacing.md),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Sidebar Width',
                    style: LyraTypography.p(
                      tokens,
                    ).copyWith(fontWeight: FontWeight.w500),
                  ),
                ),
                Text(
                  '${_artistSplitPaneWidth.round()} px',
                  key: const Key('artists_split_pane_width_value'),
                  style: LyraTypography.small(tokens).copyWith(
                    color: tokens.textMuted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(height: LyraSpacing.xs),
            Semantics(
              label: 'Artist list pane width',
              container: true,
              child: Listener(
                onPointerUp: (_) {
                  if (!_isDraggingSplitWidth) return;
                  final token = _splitWidthDragToken;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted && token == _splitWidthDragToken) {
                      _finishSplitWidthDrag();
                    }
                  });
                },
                onPointerCancel: (_) => _finishSplitWidthDrag(),
                child: SizedBox(
                  width: double.infinity,
                  child: ShadSlider(
                    key: const Key('artists_split_pane_width_slider'),
                    controller: _splitPaneWidthSliderController,
                    min: PreferencesService.minArtistSplitPaneWidth,
                    max: PreferencesService.maxArtistSplitPaneWidth,
                    semanticFormatterCallback: (value) =>
                        '${value.round()} pixels',
                    onChangeStart: (_) {
                      _splitWidthDragToken++;
                      _isDraggingSplitWidth = true;
                    },
                    onChanged: (value) {
                      _applyArtistSplitPaneWidth(
                        value,
                        persist: !_isDraggingSplitWidth,
                        syncController: false,
                      );
                    },
                    onChangeEnd: (value) {
                      _isDraggingSplitWidth = false;
                      _applyArtistSplitPaneWidth(
                        value,
                        persist: true,
                        syncController: true,
                      );
                    },
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: LyraSpacing.lg),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isArtistSplit
                          ? 'Displayed Attributes & Order (Split Pane)'
                          : 'Displayed Attributes & Order',
                      style: LyraTypography.p(
                        tokens,
                      ).copyWith(fontWeight: FontWeight.w600),
                    ),
                    if (isArtistSplit) ...[
                      const SizedBox(height: 2.0),
                      Text(
                        'Columns and sidebar width are saved separately from List view.',
                        style: LyraTypography.small(
                          tokens,
                        ).copyWith(color: tokens.textMuted),
                      ),
                    ],
                  ],
                ),
              ),
              KeyedSubtree(
                key: const Key('settings_views_reset_columns_button'),
                child: LyraButton.ghost(
                  size: LyraButtonSize.sm,
                  onPressed: () => _resetLibraryTargetColumns(target),
                  child: Text(
                    isArtistSplit ? 'Reset layout' : 'Reset',
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(color: tokens.textMuted),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: LyraSpacing.sm),
          Container(
            height: 320.0,
            decoration: BoxDecoration(
              color: tokens.isDark ? LyraColors.charcoal900 : LyraColors.zinc50,
              borderRadius: LyraRadius.mdRadius,
              border: Border.all(color: tokens.border, width: 1.0),
            ),
            child: ReorderableListView.builder(
              key: ValueKey(
                'settings_library_columns_${target.name}_${_isArtistsSplitSelected ? 'split' : 'list'}',
              ),
              buildDefaultDragHandles: false,
              padding: const EdgeInsets.all(LyraSpacing.xs),
              itemCount: entries.length,
              onReorder: (oldIndex, newIndex) =>
                  _reorderLibraryColumns(target, oldIndex, newIndex),
              proxyDecorator: (child, index, animation) =>
                  DraggableColumnsOverlay.proxyDecorator(
                    child,
                    index,
                    animation,
                    tokens,
                  ),
              itemBuilder: (context, index) {
                final entry = entries[index];
                final canToggle =
                    !entry.isMandatory &&
                    (!entry.isVisible || visibleCount > 1);
                return _ViewAttributeItem(
                  key: ValueKey('settings_col_item_${entry.name}'),
                  index: index,
                  columnName: entry.name,
                  label: entry.label,
                  isChecked: entry.isVisible,
                  canToggle: canToggle,
                  onToggle: () => _toggleLibraryColumn(target, entry.name),
                  tokens: tokens,
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  void _resetCurrentTargetColumns() {
    final target = _selectedViewTarget;
    final defaultOrder = List<TrackColumn>.from(TrackColumn.values);
    final defaultVisible = Set<TrackColumn>.from(
      _defaultVisibleForTarget(target),
    );
    _setColumnOrderForTarget(target, defaultOrder);
    _setVisibleColumnsForTarget(target, defaultVisible);
    if (target == ViewSettingsTarget.tracks &&
        _trackViewMode == TrackListViewMode.detail) {
      widget.preferencesService?.setTrackColumnWidths(const {});
    }
  }

  Widget _buildTrackViewsControls(
    LyraThemeTokens tokens,
    ViewSettingsTarget target,
  ) {
    final viewMode = _viewModeForTarget(target);
    final columnOrder = _columnOrderForTarget(target);
    final visibleColumns = _visibleColumnsForTarget(target);
    final showHeader = _showHeaderForTarget(target);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SettingRow(
          title: 'Display Mode',
          trailing: TrackViewModeToggle(
            mode: viewMode,
            onModeChanged: (mode) => _setViewModeForTarget(target, mode),
            listButtonKey: const Key('settings_view_mode_list'),
            detailButtonKey: const Key('settings_view_mode_detail'),
            cardButtonKey: target == ViewSettingsTarget.tracks
                ? const Key('settings_view_mode_card')
                : null,
          ),
          tokens: tokens,
        ),

        if (viewMode != TrackListViewMode.card) ...[
          const SizedBox(height: LyraSpacing.md),
          _SettingRow(
            title: 'Show Header Bar',
            trailing: LyraSwitch(
              key: _showHeaderSwitchKeyForTarget(target),
              value: showHeader,
              onChanged: (val) => _setShowHeaderForTarget(target, val),
            ),
            tokens: tokens,
          ),

          const SizedBox(height: LyraSpacing.lg),

          Row(
            children: [
              Expanded(
                child: Text(
                  'Displayed Attributes & Order',
                  style: LyraTypography.p(
                    tokens,
                  ).copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              KeyedSubtree(
                key: const Key('settings_views_reset_columns_button'),
                child: LyraButton.ghost(
                  size: LyraButtonSize.sm,
                  onPressed: _resetCurrentTargetColumns,
                  child: Text(
                    'Reset',
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(color: tokens.textMuted),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: LyraSpacing.sm),

          Container(
            height: 320.0,
            decoration: BoxDecoration(
              color: tokens.isDark ? LyraColors.charcoal900 : LyraColors.zinc50,
              borderRadius: LyraRadius.mdRadius,
              border: Border.all(color: tokens.border, width: 1.0),
            ),
            child: ReorderableListView.builder(
              buildDefaultDragHandles: false,
              padding: const EdgeInsets.all(LyraSpacing.xs),
              itemCount: columnOrder.length,
              onReorder: (oldIndex, newIndex) {
                if (newIndex > oldIndex) {
                  newIndex -= 1;
                }
                final next = List<TrackColumn>.from(columnOrder);
                final moved = next.removeAt(oldIndex);
                next.insert(newIndex, moved);
                _setColumnOrderForTarget(target, next);
              },
              proxyDecorator: (child, index, animation) =>
                  DraggableColumnsOverlay.proxyDecorator(
                    child,
                    index,
                    animation,
                    tokens,
                  ),
              itemBuilder: (context, index) {
                final col = columnOrder[index];
                final isVisible = visibleColumns.contains(col);
                final canToggle = !col.isMandatory;
                return _ViewAttributeItem(
                  key: ValueKey('settings_col_item_${col.name}'),
                  index: index,
                  columnName: col.name,
                  label: col.label,
                  isChecked: isVisible,
                  canToggle: canToggle,
                  onToggle: () {
                    if (!canToggle) return;
                    final next = Set<TrackColumn>.from(visibleColumns);
                    if (next.contains(col)) {
                      next.remove(col);
                    } else {
                      next.add(col);
                    }
                    _setVisibleColumnsForTarget(target, next);
                  },
                  tokens: tokens,
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildViewsSection(BuildContext context, LyraThemeTokens tokens) {
    final target = _selectedViewTarget;
    final isLibrary = _isLibraryTarget(target);
    final controlsContent = isLibrary
        ? _buildLibraryViewsControls(tokens, target)
        : _buildTrackViewsControls(tokens, target);

    final Widget previewPanel;
    if (isLibrary) {
      final isArtistSplit =
          target == ViewSettingsTarget.artists &&
          _artistsViewMode == ArtistViewMode.split;
      final activeArtistCols = isArtistSplit
          ? _artistSplitColumnOrder
                .where(_artistSplitVisibleColumns.contains)
                .toList()
          : _artistColumnOrder.where(_artistVisibleColumns.contains).toList();
      previewPanel = LibraryViewLayoutPreviewCard(
        key: const ValueKey('view_layout_preview_card'),
        target: target,
        libraryViewMode: _libraryViewModeForTarget(target),
        artistViewMode: _artistsViewMode,
        showHeader: _showHeaderForTarget(target),
        artistSplitPaneWidth: _artistSplitPaneWidth,
        workColumns: _workColumnOrder
            .where(_workVisibleColumns.contains)
            .toList(),
        playlistColumns: _playlistListColumnOrder
            .where(_playlistListVisibleColumns.contains)
            .toList(),
        albumColumns: _albumColumnOrder
            .where(_albumVisibleColumns.contains)
            .toList(),
        artistColumns: activeArtistCols,
        tokens: tokens,
      );
    } else {
      final columnOrder = _columnOrderForTarget(target);
      final visibleColumns = _visibleColumnsForTarget(target);
      previewPanel = ViewLayoutPreviewCard(
        key: const ValueKey('view_layout_preview_card'),
        target: target,
        viewMode: _viewModeForTarget(target),
        showHeader: _showHeaderForTarget(target),
        orderedVisibleColumns: columnOrder
            .where(visibleColumns.contains)
            .toList(),
        tokens: tokens,
      );
    }

    return LyraCard(
      padding: const EdgeInsets.all(LyraSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(LucideIcons.layoutList, size: 20.0, color: tokens.primary),
              const SizedBox(width: LyraSpacing.sm),
              Flexible(
                child: Text(
                  'Views & Layout',
                  style: LyraTypography.h3(tokens),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: LyraSpacing.lg),

          SizedBox(
            width: double.infinity,
            child: ShadTabs<ViewSettingsTarget>(
              value: target,
              scrollable: true,
              onChanged: (nextTarget) {
                if (nextTarget != ViewSettingsTarget.artists) {
                  _finishSplitWidthDrag();
                }
                setState(() => _selectedViewTarget = nextTarget);
              },
              gap: 0,
              tabs: [
                for (final t in ViewSettingsTarget.values)
                  ShadTab(
                    key: ValueKey('settings_views_tab_${t.name}'),
                    value: t,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10.0,
                      vertical: 4.0,
                    ),
                    child: Text(t.label, maxLines: 1, softWrap: false),
                  ),
              ],
            ),
          ),
          const SizedBox(height: LyraSpacing.lg),
          Container(height: 1.0, color: tokens.border),
          const SizedBox(height: LyraSpacing.lg),

          LayoutBuilder(
            builder: (context, constraints) {
              final isWide = constraints.maxWidth >= 760.0;

              if (isWide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 4, child: controlsContent),
                    const SizedBox(width: LyraSpacing.xl),
                    Expanded(flex: 6, child: previewPanel),
                  ],
                );
              } else {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    controlsContent,
                    const SizedBox(height: LyraSpacing.xl),
                    Container(height: 1.0, color: tokens.border),
                    const SizedBox(height: LyraSpacing.lg),
                    previewPanel,
                  ],
                );
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _buildWaveformSection(BuildContext context, LyraThemeTokens tokens) {
    final showWaveform = _selectedTarget == WaveformTarget.nowPlaying
        ? _showNowPlayingWaveform
        : _showInspectorWaveform;

    final pulseAnim = _selectedTarget == WaveformTarget.nowPlaying
        ? _nowPlayingWaveformPulseAnimation
        : _inspectorWaveformPulseAnimation;

    final hoverGuide = _selectedTarget == WaveformTarget.nowPlaying
        ? _nowPlayingWaveformHoverTimeGuide
        : _inspectorWaveformHoverTimeGuide;

    final currentPts = _selectedTarget == WaveformTarget.nowPlaying
        ? _nowPlayingWaveformPoints
        : _inspectorWaveformPoints;

    final controlsContent = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Target Configuration',
          style: LyraTypography.p(tokens).copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: LyraSpacing.md),

        // 1. Display Waveform Switch
        _SettingRow(
          title: 'Show Waveform',
          trailing: LyraSwitch(
            value: showWaveform,
            onChanged: (val) {
              if (_selectedTarget == WaveformTarget.nowPlaying) {
                setState(() => _showNowPlayingWaveform = val);
                widget.preferencesService?.setShowNowPlayingWaveform(val);
              } else {
                setState(() => _showInspectorWaveform = val);
                widget.preferencesService?.setShowInspectorWaveform(val);
              }
            },
          ),
          tokens: tokens,
        ),

        const SizedBox(height: LyraSpacing.md),

        // 2. Sampling Density: Slider + Numeric Input
        _SettingRow(
          title: 'Sampling Density',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 140.0,
                height: 24.0,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (details) {
                    final minPct = _minPercent(_selectedTarget).toDouble();
                    final target =
                        minPct +
                        (details.localPosition.dx / 140.0).clamp(0.0, 1.0) *
                            (100.0 - minPct);
                    _animateSliderTo(target);
                  },
                  child: ShadSlider(
                    min: _minPercent(_selectedTarget).toDouble(),
                    max: 100.0,
                    controller: _sliderController,
                    allowedInteraction: ShadSliderInteraction.slideOnly,
                    onChangeStart: (_) {
                      _sliderAnimController?.stop();
                      _isDragging = true;
                    },
                    onChanged: _onDensitySliderChanged,
                    onChangeEnd: (val) {
                      _isDragging = false;
                      final pct = val.round().clamp(
                        _minPercent(_selectedTarget),
                        100,
                      );
                      _saveDensity(_percentToPoints(pct, _selectedTarget));
                    },
                  ),
                ),
              ),
              const SizedBox(width: LyraSpacing.lg),
              SizedBox(
                width: 68.0,
                height: 32.0,
                child: ShadInput(
                  controller: _densityController,
                  focusNode: _densityFocusNode,
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.center,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4.0,
                    vertical: 2.0,
                  ),
                  onSubmitted: _onDensityInputSubmitted,
                  onChanged: (val) {
                    final parsed = int.tryParse(val.trim());
                    final minPct = _minPercent(_selectedTarget);
                    if (parsed != null && parsed >= minPct && parsed <= 100) {
                      _sliderController.value = parsed.toDouble();
                      final pts = _percentToPoints(parsed, _selectedTarget);
                      _saveDensity(pts);
                    }
                  },
                ),
              ),
              const SizedBox(width: 4.0),
              Text('%', style: LyraTypography.small(tokens)),
            ],
          ),
          tokens: tokens,
        ),

        const SizedBox(height: LyraSpacing.md),

        // 3. Pulse Shimmer Animation Switch
        _SettingRow(
          title: 'Pulse Shimmer Animation',
          trailing: LyraSwitch(
            value: pulseAnim,
            onChanged: (val) {
              if (_selectedTarget == WaveformTarget.nowPlaying) {
                setState(() => _nowPlayingWaveformPulseAnimation = val);
                widget.preferencesService?.setNowPlayingWaveformPulseAnimation(
                  val,
                );
              } else {
                setState(() => _inspectorWaveformPulseAnimation = val);
                widget.preferencesService?.setInspectorWaveformPulseAnimation(
                  val,
                );
              }
            },
          ),
          tokens: tokens,
        ),

        const SizedBox(height: LyraSpacing.md),

        // 4. Hover Timecode Guide Switch
        _SettingRow(
          title: 'Hover Timecode Guide',
          trailing: LyraSwitch(
            value: hoverGuide,
            onChanged: (val) {
              if (_selectedTarget == WaveformTarget.nowPlaying) {
                setState(() => _nowPlayingWaveformHoverTimeGuide = val);
                widget.preferencesService?.setNowPlayingWaveformHoverTimeGuide(
                  val,
                );
              } else {
                setState(() => _inspectorWaveformHoverTimeGuide = val);
                widget.preferencesService?.setInspectorWaveformHoverTimeGuide(
                  val,
                );
              }
            },
          ),
          tokens: tokens,
        ),
      ],
    );

    final previewPanel = WaveformPreviewCard(
      key: const ValueKey('waveform_preview_card'),
      target: _selectedTarget,
      showWaveform: showWaveform,
      points: currentPts,
      enablePulseAnimation: pulseAnim,
      enableHoverTimeGuide: hoverGuide,
      tokens: tokens,
    );

    return LyraCard(
      padding: const EdgeInsets.all(LyraSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(LucideIcons.activity, size: 20.0, color: tokens.primary),
              const SizedBox(width: LyraSpacing.sm),
              Text('Waveform Visualization', style: LyraTypography.h3(tokens)),
            ],
          ),
          const SizedBox(height: LyraSpacing.lg),

          // Target Selector
          Text(
            'Visualization Target',
            style: LyraTypography.p(
              tokens,
            ).copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: LyraSpacing.sm),
          SizedBox(
            width: double.infinity,
            child: ShadTabs<WaveformTarget>(
              value: _selectedTarget,
              onChanged: _onTargetChanged,
              gap: 0,
              tabs: const [
                ShadTab(
                  value: WaveformTarget.nowPlaying,
                  padding: EdgeInsets.symmetric(horizontal: 8.0, vertical: 4.0),
                  child: Flexible(
                    child: Text(
                      'Now Playing Bar',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                ShadTab(
                  value: WaveformTarget.inspector,
                  padding: EdgeInsets.symmetric(horizontal: 8.0, vertical: 4.0),
                  child: Flexible(
                    child: Text(
                      'Audio Inspector Drawer',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: LyraSpacing.lg),
          Container(height: 1.0, color: tokens.border),
          const SizedBox(height: LyraSpacing.lg),

          LayoutBuilder(
            builder: (context, constraints) {
              final isWide = constraints.maxWidth >= 760.0;

              if (isWide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 6, child: controlsContent),
                    const SizedBox(width: LyraSpacing.xl),
                    Expanded(flex: 5, child: previewPanel),
                  ],
                );
              } else {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    controlsContent,
                    const SizedBox(height: LyraSpacing.xl),
                    Container(height: 1.0, color: tokens.border),
                    const SizedBox(height: LyraSpacing.lg),
                    previewPanel,
                  ],
                );
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _buildInteractionSection(
    BuildContext context,
    LyraThemeTokens tokens,
  ) {
    return LyraCard(
      padding: const EdgeInsets.all(LyraSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                LucideIcons.mousePointerClick,
                size: 20.0,
                color: tokens.primary,
              ),
              const SizedBox(width: LyraSpacing.sm),
              Text('Interaction & Behavior', style: LyraTypography.h3(tokens)),
            ],
          ),
          const SizedBox(height: LyraSpacing.lg),

          // Grouped Settings Row
          _SettingRow(
            title: 'Track Activation',
            description: _trackActivationMode == TrackActivationMode.doubleClick
                ? 'Single-click focuses and selects track; double-click or Enter begins playback.'
                : 'Single-click immediately plays track; click playing track to toggle pause.',
            trailing: SizedBox(
              width: 280.0,
              child: ShadTabs<TrackActivationMode>(
                value: _trackActivationMode,
                onChanged: (mode) {
                  setState(() => _trackActivationMode = mode);
                  widget.preferencesService?.setTrackActivationMode(mode);
                },
                tabs: const [
                  ShadTab(
                    value: TrackActivationMode.doubleClick,
                    padding: EdgeInsets.symmetric(
                      horizontal: 8.0,
                      vertical: 4.0,
                    ),
                    child: Flexible(
                      child: Text(
                        'Double-Click',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  ShadTab(
                    value: TrackActivationMode.singleClick,
                    padding: EdgeInsets.symmetric(
                      horizontal: 8.0,
                      vertical: 4.0,
                    ),
                    child: Flexible(
                      child: Text(
                        'Single-Click',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            tokens: tokens,
          ),
          const SizedBox(height: LyraSpacing.lg),
          Container(height: 1.0, color: tokens.border),
          const SizedBox(height: LyraSpacing.lg),

          _SettingRow(
            title: 'Import Cover Preview',
            description: _importCoverPreviewMode == ImportCoverPreviewMode.text
                ? 'Show cover art resolution or presence as text during pre-import scanning (faster for large folders).'
                : 'Decode and display embedded cover art thumbnails during pre-import scanning.',
            trailing: SizedBox(
              width: 280.0,
              child: ShadTabs<ImportCoverPreviewMode>(
                key: const Key('import_cover_preview_mode_tabs'),
                value: _importCoverPreviewMode,
                onChanged: (mode) {
                  setState(() => _importCoverPreviewMode = mode);
                  widget.preferencesService?.setImportCoverPreviewMode(mode);
                },
                tabs: const [
                  ShadTab(
                    key: Key('import_cover_preview_text_tab'),
                    value: ImportCoverPreviewMode.text,
                    padding: EdgeInsets.symmetric(
                      horizontal: 8.0,
                      vertical: 4.0,
                    ),
                    child: Flexible(
                      child: Text(
                        'Metadata',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  ShadTab(
                    key: Key('import_cover_preview_thumbnail_tab'),
                    value: ImportCoverPreviewMode.thumbnail,
                    padding: EdgeInsets.symmetric(
                      horizontal: 8.0,
                      vertical: 4.0,
                    ),
                    child: Flexible(
                      child: Text(
                        'Thumbnails',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            tokens: tokens,
          ),
          const SizedBox(height: LyraSpacing.lg),
          Container(height: 1.0, color: tokens.border),
          const SizedBox(height: LyraSpacing.lg),

          _SettingRow(
            title: 'Notification Placement',
            trailing: _buildNotificationPlacementGrid(tokens),
            tokens: tokens,
          ),
          const SizedBox(height: LyraSpacing.lg),
          Container(height: 1.0, color: tokens.border),
          const SizedBox(height: LyraSpacing.lg),

          _SettingRow(
            title: 'Auto-dismiss notifications',
            trailing: LyraSwitch(
              key: const Key('toast_auto_dismiss_switch'),
              value: _toastAutoDismiss,
              onChanged: (val) {
                setState(() => _toastAutoDismiss = val);
                widget.preferencesService?.setToastAutoDismiss(val);
              },
            ),
            tokens: tokens,
          ),
          const SizedBox(height: LyraSpacing.lg),
          Container(height: 1.0, color: tokens.border),
          const SizedBox(height: LyraSpacing.lg),

          _SettingRow(
            title: 'Countdown progress bar',
            trailing: Opacity(
              opacity: _toastAutoDismiss ? 1.0 : 0.4,
              child: IgnorePointer(
                ignoring: !_toastAutoDismiss,
                child: LyraSwitch(
                  key: const Key('toast_progress_bar_switch'),
                  value: _toastShowProgressBar,
                  onChanged: (val) {
                    setState(() => _toastShowProgressBar = val);
                    widget.preferencesService?.setToastShowProgressBar(val);
                    _handleProgressBarToggle(val);
                  },
                ),
              ),
            ),
            tokens: tokens,
          ),
          const SizedBox(height: LyraSpacing.lg),
          Container(height: 1.0, color: tokens.border),
          const SizedBox(height: LyraSpacing.lg),

          _SettingRow(
            title: 'Dismiss timeout',
            trailing: Opacity(
              opacity: _toastAutoDismiss ? 1.0 : 0.4,
              child: IgnorePointer(
                ignoring: !_toastAutoDismiss,
                child: SizedBox(
                  width: 220.0,
                  child: Row(
                    children: [
                      Expanded(
                        child: ShadSlider(
                          key: const Key('toast_duration_slider'),
                          min: 1.0,
                          max: 60.0,
                          initialValue: _toastDurationSeconds.toDouble(),
                          onChanged: (val) {
                            final secs = val.round().clamp(1, 60);
                            setState(() => _toastDurationSeconds = secs);
                            widget.preferencesService?.setToastDurationSeconds(
                              secs,
                            );
                          },
                        ),
                      ),
                      const SizedBox(width: 10.0),
                      Container(
                        width: 36.0,
                        alignment: Alignment.centerRight,
                        child: Text(
                          '${_toastDurationSeconds}s',
                          style: LyraTypography.mono(tokens, fontSize: 12.0)
                              .copyWith(
                                fontWeight: FontWeight.w600,
                                color: tokens.text,
                              ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            tokens: tokens,
          ),
        ],
      ),
    );
  }

  Widget _buildNotificationPlacementGrid(LyraThemeTokens tokens) {
    return Container(
      width: 140.0,
      height: 90.0,
      padding: const EdgeInsets.all(4.0),
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: BorderRadius.circular(6.0),
        border: Border.all(color: tokens.border, width: 1.0),
      ),
      child: Column(
        children: [
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: _buildQuadrantButton(
                    NotificationPosition.topLeft,
                    'TL',
                    Alignment.topLeft,
                    tokens,
                  ),
                ),
                const SizedBox(width: 4.0),
                Expanded(
                  child: _buildQuadrantButton(
                    NotificationPosition.topRight,
                    'TR',
                    Alignment.topRight,
                    tokens,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4.0),
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: _buildQuadrantButton(
                    NotificationPosition.bottomLeft,
                    'BL',
                    Alignment.bottomLeft,
                    tokens,
                  ),
                ),
                const SizedBox(width: 4.0),
                Expanded(
                  child: _buildQuadrantButton(
                    NotificationPosition.bottomRight,
                    'BR',
                    Alignment.bottomRight,
                    tokens,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuadrantButton(
    NotificationPosition pos,
    String label,
    Alignment pillAlign,
    LyraThemeTokens tokens,
  ) {
    final isSelected = _notificationPosition == pos;

    return ShadTooltip(
      builder: (context) => Text(pos.label),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          key: Key('placement_quadrant_${pos.name}'),
          behavior: HitTestBehavior.opaque,
          onTap: () => _handleSelectNotificationPosition(pos),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.all(4.0),
            decoration: BoxDecoration(
              color: isSelected
                  ? tokens.primary.withValues(alpha: 0.15)
                  : tokens.secondary.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(4.0),
              border: Border.all(
                color: isSelected
                    ? tokens.primary
                    : tokens.border.withValues(alpha: 0.5),
                width: isSelected ? 1.5 : 1.0,
              ),
            ),
            child: Stack(
              children: [
                Align(
                  alignment: pillAlign,
                  child: Container(
                    width: 14.0,
                    height: 6.0,
                    decoration: BoxDecoration(
                      color: isSelected
                          ? tokens.primary
                          : tokens.textMuted.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(2.0),
                    ),
                  ),
                ),
                Center(
                  child: Text(
                    label,
                    style: LyraTypography.mono(tokens, fontSize: 10.0).copyWith(
                      fontWeight: isSelected
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: isSelected ? tokens.primary : tokens.textMuted,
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

  void _handleSelectNotificationPosition(NotificationPosition pos) {
    setState(() => _notificationPosition = pos);
    widget.preferencesService?.setNotificationPosition(pos);

    _previewCount++;
    final toaster = LyraToaster.maybeOf(context);
    toaster?.show(
      LyraToast(
        id: 'preview_toast_$_previewCount',
        title: 'Preview: ${pos.label}',
        tag: 'Deck #$_previewCount',
        message: 'Placement set to ${pos.label}. Tap again to test stacking.',
        variant: LyraToastVariant.success,
        autoDismiss: true,
      ),
    );
  }

  void _handleProgressBarToggle(bool enabled) {
    _previewCount++;
    final toaster = LyraToaster.maybeOf(context);
    toaster?.show(
      LyraToast(
        id: 'preview_toast_$_previewCount',
        title: enabled ? 'Progress Bar Enabled' : 'Progress Bar Disabled',
        tag: 'Preview',
        message: enabled
            ? 'Countdown progress bar is now active on notification cards.'
            : 'Countdown progress bar is now hidden.',
        variant: LyraToastVariant.info,
        autoDismiss: true,
      ),
    );
  }

  Widget _buildShortcutsSection(BuildContext context, LyraThemeTokens tokens) {
    return LyraCard(
      padding: const EdgeInsets.all(LyraSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(LucideIcons.keyboard, size: 20.0, color: tokens.primary),
              const SizedBox(width: LyraSpacing.sm),
              Text('Keyboard Shortcuts', style: LyraTypography.h3(tokens)),
            ],
          ),
          const SizedBox(height: LyraSpacing.lg),

          _buildShortcutCategory(
            title: 'Playback & Queue',
            tokens: tokens,
            items: const [
              ('Space', 'Play / Pause playback'),
              ('Enter / Return', 'Play selected track'),
            ],
          ),

          const SizedBox(height: LyraSpacing.lg),

          _buildShortcutCategory(
            title: 'Selection & List',
            tokens: tokens,
            items: const [
              ('Cmd / Ctrl + A', 'Select all tracks in current view'),
              ('Shift + Click', 'Range select contiguous tracks'),
              (
                'Cmd / Ctrl + Click',
                'Add or toggle individual track selection',
              ),
              ('Esc', 'Dismiss open context menu / Clear selection'),
            ],
          ),

          const SizedBox(height: LyraSpacing.lg),

          _buildShortcutCategory(
            title: 'Navigation & Panels',
            tokens: tokens,
            items: const [
              ('Cmd / Ctrl + F', 'Focus search input'),
              ('Cmd / Ctrl + I', 'Toggle Audio Inspector drawer'),
              ('Cmd / Ctrl + ,', 'Open Preferences / Settings'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDebugSection(BuildContext context, LyraThemeTokens tokens) {
    return LyraCard(
      padding: const EdgeInsets.all(LyraSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(LucideIcons.terminal, size: 20.0, color: tokens.primary),
              const SizedBox(width: LyraSpacing.sm),
              Text('Debug & UI Diagnostics', style: LyraTypography.h3(tokens)),
            ],
          ),
          const SizedBox(height: LyraSpacing.lg),

          // 1. Floating SnackBars
          Text(
            'Floating Notification (SnackBar)',
            style: LyraTypography.p(
              tokens,
            ).copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: LyraSpacing.md),
          Wrap(
            spacing: LyraSpacing.md,
            runSpacing: LyraSpacing.sm,
            children: [
              LyraButton.outline(
                key: const Key('debug_trigger_error_snackbar'),
                size: LyraButtonSize.sm,
                onPressed: () {
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    SnackBar(
                      content: Row(
                        children: [
                          Icon(
                            LucideIcons.alertCircle,
                            size: 16.0,
                            color: tokens.destructiveForeground,
                          ),
                          const SizedBox(width: LyraSpacing.sm),
                          Expanded(
                            child: Text(
                              'Sample Error SnackBar: Failed to switch audio endpoint (Connection timeout).',
                              style: LyraTypography.small(
                                tokens,
                              ).copyWith(color: tokens.destructiveForeground),
                            ),
                          ),
                        ],
                      ),
                      backgroundColor: tokens.destructive,
                      behavior: SnackBarBehavior.floating,
                      duration: const Duration(seconds: 4),
                    ),
                  );
                },
                child: const Text('Trigger Error SnackBar'),
              ),
              LyraButton.outline(
                key: const Key('debug_trigger_info_snackbar'),
                size: LyraButtonSize.sm,
                onPressed: () {
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    SnackBar(
                      content: const Text(
                        'Sample Info SnackBar: Metadata successfully updated and committed to CAS pool.',
                      ),
                      behavior: SnackBarBehavior.floating,
                      duration: const Duration(seconds: 3),
                    ),
                  );
                },
                child: const Text('Trigger Info SnackBar'),
              ),
            ],
          ),

          const SizedBox(height: LyraSpacing.lg),
          Container(height: 1.0, color: tokens.border),
          const SizedBox(height: LyraSpacing.lg),

          // 2. TradingView-Style Toast Stack (Non-blocking Overlay)
          Text(
            'Toast Stack Notification (TradingView Style)',
            style: LyraTypography.p(
              tokens,
            ).copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: LyraSpacing.md),
          Wrap(
            spacing: LyraSpacing.md,
            runSpacing: LyraSpacing.sm,
            children: [
              LyraButton.outline(
                key: const Key('debug_trigger_success_toast'),
                size: LyraButtonSize.sm,
                onPressed: () {
                  LyraToaster.maybeOf(context)?.show(
                    LyraToast(
                      title: 'Stop Loss order modified on',
                      tag: 'CRYPTO:BTCUSD',
                      message: 'Sell 0.0001 at 62,250.36',
                      variant: LyraToastVariant.success,
                    ),
                  );
                },
                child: const Text('Trigger Success Toast'),
              ),
              LyraButton.outline(
                key: const Key('debug_trigger_error_toast'),
                size: LyraButtonSize.sm,
                onPressed: () {
                  LyraToaster.maybeOf(context)?.show(
                    LyraToast(
                      title: 'Audio Output Stream Error',
                      tag: 'CoreAudio',
                      message:
                          'Failed to negotiate hardware sample rate with external DAC.',
                      variant: LyraToastVariant.destructive,
                    ),
                  );
                },
                child: const Text('Trigger Error Toast'),
              ),
              LyraButton.outline(
                key: const Key('debug_trigger_warning_toast'),
                size: LyraButtonSize.sm,
                onPressed: () {
                  LyraToaster.maybeOf(context)?.show(
                    LyraToast(
                      title: 'Exclusive Mode Disengaged',
                      tag: 'Shared Buffer',
                      message:
                          'System audio mixer has taken control of the output endpoint.',
                      variant: LyraToastVariant.warning,
                    ),
                  );
                },
                child: const Text('Trigger Warning Toast'),
              ),
              LyraButton.outline(
                key: const Key('debug_trigger_batch_toasts'),
                size: LyraButtonSize.sm,
                onPressed: () {
                  final toaster = LyraToaster.maybeOf(context);
                  toaster?.show(
                    LyraToast(
                      id: 'batch_1_${DateTime.now().millisecondsSinceEpoch}',
                      title: 'Market order executed on',
                      tag: 'CRYPTO:BTCUSD',
                      message: 'Sell 0.0001 at 75,914.40',
                      variant: LyraToastVariant.success,
                    ),
                  );
                  toaster?.show(
                    LyraToast(
                      id: 'batch_2_${DateTime.now().millisecondsSinceEpoch}',
                      title: 'Market order placed on',
                      tag: 'CRYPTO:BTCUSD',
                      message: 'Sell 0.0001',
                      variant: LyraToastVariant.warning,
                    ),
                  );
                  toaster?.show(
                    LyraToast(
                      id: 'batch_3_${DateTime.now().millisecondsSinceEpoch}',
                      title: 'Take Profit order cancelled on',
                      tag: 'CRYPTO:BTCUSD',
                      message: 'Sell 0.0001 at 86,206.05',
                      variant: LyraToastVariant.destructive,
                    ),
                  );
                },
                child: const Text('Trigger 3 Toasts (Deck Stack)'),
              ),
              LyraButton.outline(
                key: const Key('debug_clear_toasts'),
                size: LyraButtonSize.sm,
                onPressed: () {
                  LyraToaster.maybeOf(context)?.dismissAll();
                },
                child: const Text('Clear All Toasts'),
              ),
            ],
          ),

          const SizedBox(height: LyraSpacing.lg),
          Container(height: 1.0, color: tokens.border),
          const SizedBox(height: LyraSpacing.lg),

          // 3. Contextual Inline Banners
          Text(
            'Contextual Inline Banner',
            style: LyraTypography.p(
              tokens,
            ).copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: LyraSpacing.md),
          Wrap(
            spacing: LyraSpacing.md,
            runSpacing: LyraSpacing.sm,
            children: [
              LyraButton.outline(
                key: const Key('debug_toggle_destructive_banner'),
                size: LyraButtonSize.sm,
                onPressed: () {
                  setState(() {
                    _showDebugDestructiveBanner = !_showDebugDestructiveBanner;
                  });
                },
                child: Text(
                  _showDebugDestructiveBanner
                      ? 'Hide Destructive Banner'
                      : 'Show Destructive Banner',
                ),
              ),
              LyraButton.outline(
                key: const Key('debug_toggle_warning_banner'),
                size: LyraButtonSize.sm,
                onPressed: () {
                  setState(() {
                    _showDebugWarningBanner = !_showDebugWarningBanner;
                  });
                },
                child: Text(
                  _showDebugWarningBanner
                      ? 'Hide Warning Banner'
                      : 'Show Warning Banner',
                ),
              ),
              LyraButton.outline(
                key: const Key('debug_toggle_info_banner'),
                size: LyraButtonSize.sm,
                onPressed: () {
                  setState(() {
                    _showDebugInfoBanner = !_showDebugInfoBanner;
                  });
                },
                child: Text(
                  _showDebugInfoBanner
                      ? 'Hide Info Banner'
                      : 'Show Info Banner',
                ),
              ),
            ],
          ),

          if (_showDebugDestructiveBanner) ...[
            const SizedBox(height: LyraSpacing.md),
            Container(
              key: const Key('debug_destructive_banner'),
              padding: const EdgeInsets.symmetric(
                horizontal: LyraSpacing.md,
                vertical: LyraSpacing.sm,
              ),
              decoration: BoxDecoration(
                color: tokens.destructive.withValues(alpha: 0.1),
                borderRadius: LyraRadius.smRadius,
                border: Border.all(
                  color: tokens.destructive.withValues(alpha: 0.3),
                  width: 1.0,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    LucideIcons.alertCircle,
                    size: 16.0,
                    color: tokens.destructive,
                  ),
                  const SizedBox(width: LyraSpacing.sm),
                  Expanded(
                    child: Text(
                      'Sample Destructive Banner: Failed to switch active audio: Connection refused (endpoint unavailable).',
                      style: LyraTypography.small(tokens).copyWith(
                        color: tokens.destructive,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: LyraSpacing.sm),
                  LyraButton.ghost(
                    key: const Key('debug_dismiss_destructive_banner'),
                    size: LyraButtonSize.sm,
                    height: 24.0,
                    padding: const EdgeInsets.symmetric(horizontal: 4.0),
                    onPressed: () {
                      setState(() => _showDebugDestructiveBanner = false);
                    },
                    child: Icon(
                      LucideIcons.x,
                      size: 14.0,
                      color: tokens.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ],

          if (_showDebugWarningBanner) ...[
            const SizedBox(height: LyraSpacing.md),
            Container(
              key: const Key('debug_warning_banner'),
              padding: const EdgeInsets.symmetric(
                horizontal: LyraSpacing.md,
                vertical: LyraSpacing.sm,
              ),
              decoration: BoxDecoration(
                color: tokens.warning.withValues(alpha: 0.1),
                borderRadius: LyraRadius.smRadius,
                border: Border.all(
                  color: tokens.warning.withValues(alpha: 0.3),
                  width: 1.0,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    LucideIcons.triangleAlert,
                    size: 16.0,
                    color: tokens.warning,
                  ),
                  const SizedBox(width: LyraSpacing.sm),
                  Expanded(
                    child: Text(
                      'Sample Warning Banner: Audio engine restart required for exclusive mode changes.',
                      style: LyraTypography.small(tokens).copyWith(
                        color: tokens.warning,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: LyraSpacing.sm),
                  LyraButton.ghost(
                    key: const Key('debug_dismiss_warning_banner'),
                    size: LyraButtonSize.sm,
                    height: 24.0,
                    padding: const EdgeInsets.symmetric(horizontal: 4.0),
                    onPressed: () {
                      setState(() => _showDebugWarningBanner = false);
                    },
                    child: Icon(
                      LucideIcons.x,
                      size: 14.0,
                      color: tokens.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ],

          if (_showDebugInfoBanner) ...[
            const SizedBox(height: LyraSpacing.md),
            Container(
              key: const Key('debug_info_banner'),
              padding: const EdgeInsets.symmetric(
                horizontal: LyraSpacing.md,
                vertical: LyraSpacing.sm,
              ),
              decoration: BoxDecoration(
                color: tokens.primary.withValues(alpha: 0.1),
                borderRadius: LyraRadius.smRadius,
                border: Border.all(
                  color: tokens.primary.withValues(alpha: 0.3),
                  width: 1.0,
                ),
              ),
              child: Row(
                children: [
                  Icon(LucideIcons.info, size: 16.0, color: tokens.primary),
                  const SizedBox(width: LyraSpacing.sm),
                  Expanded(
                    child: Text(
                      'Sample Info Banner: CAS Pool indexing is running in background thread pool.',
                      style: LyraTypography.small(tokens).copyWith(
                        color: tokens.primary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: LyraSpacing.sm),
                  LyraButton.ghost(
                    key: const Key('debug_dismiss_info_banner'),
                    size: LyraButtonSize.sm,
                    height: 24.0,
                    padding: const EdgeInsets.symmetric(horizontal: 4.0),
                    onPressed: () {
                      setState(() => _showDebugInfoBanner = false);
                    },
                    child: Icon(
                      LucideIcons.x,
                      size: 14.0,
                      color: tokens.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildShortcutCategory({
    required String title,
    required List<(String, String)> items,
    required LyraThemeTokens tokens,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title.toUpperCase(),
          style: LyraTypography.small(tokens).copyWith(
            fontWeight: FontWeight.w600,
            letterSpacing: 0.8,
            color: tokens.textMuted,
          ),
        ),
        const SizedBox(height: LyraSpacing.xs),
        Container(
          decoration: BoxDecoration(
            color: tokens.card,
            borderRadius: LyraRadius.mdRadius,
            border: Border.all(color: tokens.border, width: 1.0),
          ),
          child: Column(
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0)
                  Divider(
                    color: tokens.borderSubtle,
                    height: 1.0,
                    thickness: 0.5,
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: LyraSpacing.lg,
                    vertical: LyraSpacing.sm + 2.0,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          items[i].$2,
                          style: LyraTypography.small(
                            tokens,
                          ).copyWith(color: tokens.text),
                        ),
                      ),
                      const SizedBox(width: LyraSpacing.lg),
                      _KbdBadge(keyLabel: items[i].$1, tokens: tokens),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

@visibleForTesting
class WaveformPreviewCard extends StatefulWidget {
  final WaveformTarget target;
  final bool showWaveform;
  final int points;
  final bool enablePulseAnimation;
  final bool enableHoverTimeGuide;
  final LyraThemeTokens tokens;

  const WaveformPreviewCard({
    super.key,
    required this.target,
    required this.showWaveform,
    required this.points,
    required this.enablePulseAnimation,
    required this.enableHoverTimeGuide,
    required this.tokens,
  });

  @override
  State<WaveformPreviewCard> createState() => _WaveformPreviewCardState();
}

class _WaveformPreviewCardState extends State<WaveformPreviewCard> {
  bool _isPlaying = false;
  Timer? _playbackTimer;
  Duration _simulatedPosition = const Duration(seconds: 45);
  final Duration _simulatedDuration = const Duration(minutes: 3, seconds: 45);

  void _togglePlay() {
    setState(() {
      _isPlaying = !_isPlaying;
      if (_isPlaying) {
        _playbackTimer?.cancel();
        _playbackTimer = Timer.periodic(const Duration(milliseconds: 50), (
          timer,
        ) {
          if (!mounted) {
            timer.cancel();
            return;
          }
          setState(() {
            final nextMs = _simulatedPosition.inMilliseconds + 50;
            if (nextMs >= _simulatedDuration.inMilliseconds) {
              _simulatedPosition = Duration.zero;
            } else {
              _simulatedPosition = Duration(milliseconds: nextMs);
            }
          });
        });
      } else {
        _playbackTimer?.cancel();
        _playbackTimer = null;
      }
    });
  }

  @override
  void didUpdateWidget(covariant WaveformPreviewCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.showWaveform && _isPlaying) {
      _playbackTimer?.cancel();
      _playbackTimer = null;
      _isPlaying = false;
    }
  }

  @override
  void dispose() {
    _playbackTimer?.cancel();
    _playbackTimer = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final isNowPlaying = widget.target == WaveformTarget.nowPlaying;

    final containerDeco = BoxDecoration(
      color: tokens.secondary.withValues(alpha: 0.35),
      borderRadius: LyraRadius.lgRadius,
      border: Border.all(color: tokens.border, width: 1.0),
    );

    final densityPercent = pointsToDensityPercent(widget.points, widget.target);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text('Preview', style: LyraTypography.h3(tokens)),
            const SizedBox(width: LyraSpacing.sm),
            Flexible(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8.0,
                  vertical: 3.0,
                ),
                decoration: BoxDecoration(
                  color: tokens.secondary,
                  borderRadius: LyraRadius.smRadius,
                ),
                child: Text(
                  isNowPlaying ? 'Now Playing' : 'Inspector',
                  style: LyraTypography.muted(
                    tokens,
                  ).copyWith(fontSize: 11.0, fontWeight: FontWeight.w500),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: LyraSpacing.md),
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: LyraSpacing.md,
            vertical: LyraSpacing.sm,
          ),
          decoration: containerDeco,
          child: !widget.showWaveform
              ? Container(
                  height: 56.0,
                  alignment: Alignment.center,
                  child: Text(
                    'Waveform hidden for ${isNowPlaying ? 'Now Playing Bar' : 'Audio Inspector'}',
                    style: LyraTypography.muted(
                      tokens,
                    ).copyWith(fontSize: 12.0),
                  ),
                )
              : Row(
                  children: [
                    Semantics(
                      button: true,
                      label: _isPlaying ? 'Pause preview' : 'Play preview',
                      child: Tooltip(
                        message: _isPlaying ? 'Pause preview' : 'Play preview',
                        child: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _togglePlay,
                            child: Container(
                              width: 32.0,
                              height: 32.0,
                              decoration: BoxDecoration(
                                color: tokens.secondary,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: tokens.border,
                                  width: 1.0,
                                ),
                              ),
                              child: Icon(
                                _isPlaying
                                    ? LucideIcons.pause
                                    : LucideIcons.play,
                                size: 14.0,
                                color: tokens.primary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: LyraSpacing.sm),
                    Expanded(
                      child: RepaintBoundary(
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final previewWidth = constraints.maxWidth;
                            final spacing = densityToBarSpacing(densityPercent);
                            final previewPoints = previewWidth >= 10.0
                                ? math.max(10, (previewWidth / spacing).round())
                                : (previewWidth > 0
                                      ? math.max(1, previewWidth.round())
                                      : 10);

                            return WaveformScrubber(
                              waveform: WaveformData.mock(
                                points: previewPoints,
                                pcmHash: 'preview-${widget.target.name}',
                              ),
                              desiredBarSpacing: spacing,
                              position: _simulatedPosition,
                              duration: _simulatedDuration,
                              onSeek: (pos) =>
                                  setState(() => _simulatedPosition = pos),
                              height: 56.0,
                              isPlaying: _isPlaying,
                              enablePulseAnimation: widget.enablePulseAnimation,
                              enableHoverTimeGuide: widget.enableHoverTimeGuide,
                              enableAnimation:
                                  _isPlaying && widget.enablePulseAnimation,
                              isInteractive: true,
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                ),
        ),
        const SizedBox(height: LyraSpacing.sm),
        Text(
          '$densityPercent% density (${widget.points} pts) • ${widget.enablePulseAnimation ? 'Pulse on' : 'Pulse off'} • ${widget.enableHoverTimeGuide ? 'Guide on' : 'Guide off'}',
          style: LyraTypography.muted(tokens).copyWith(fontSize: 11.0),
        ),
      ],
    );
  }
}

class _AppearancePreviewCard extends StatelessWidget {
  final LyraThemeTokens tokens;
  final String accentColor;
  final ThemeMode themeMode;

  const _AppearancePreviewCard({
    required this.tokens,
    required this.accentColor,
    required this.themeMode,
  });

  String _formatThemeMode(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.system:
        return 'System';
      case ThemeMode.light:
        return 'Light';
      case ThemeMode.dark:
        return 'Dark';
    }
  }

  String _formatAccent(String accent) {
    final opt = kAccentColorOptions.where((o) => o.key == accent).firstOrNull;
    if (opt != null) return opt.label;
    if (accent.startsWith('#')) return accent.toUpperCase();
    return accent.isEmpty
        ? accent
        : '${accent[0].toUpperCase()}${accent.substring(1)}';
  }

  @override
  Widget build(BuildContext context) {
    return LyraCard(
      padding: const EdgeInsets.all(LyraSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('Preview', style: LyraTypography.h3(tokens)),
              const SizedBox(width: LyraSpacing.sm),
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8.0,
                    vertical: 3.0,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.secondary,
                    borderRadius: LyraRadius.smRadius,
                  ),
                  child: Text(
                    '${_formatThemeMode(themeMode)} • ${_formatAccent(accentColor)}',
                    style: LyraTypography.muted(
                      tokens,
                    ).copyWith(fontSize: 11.0, fontWeight: FontWeight.w500),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: LyraSpacing.lg),
          Container(
            padding: const EdgeInsets.all(LyraSpacing.md),
            decoration: BoxDecoration(
              color: tokens.card,
              borderRadius: LyraRadius.lgRadius,
              border: Border.all(color: tokens.border, width: 1.0),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40.0,
                      height: 40.0,
                      decoration: BoxDecoration(
                        color: tokens.primary.withValues(alpha: 0.15),
                        borderRadius: LyraRadius.mdRadius,
                      ),
                      child: Icon(
                        LucideIcons.music,
                        size: 20.0,
                        color: tokens.primary,
                      ),
                    ),
                    const SizedBox(width: LyraSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Sample Audiophile Stream',
                            style: LyraTypography.p(tokens).copyWith(
                              fontWeight: FontWeight.w600,
                              fontSize: 13.0,
                            ),
                          ),
                          const SizedBox(height: 2.0),
                          Text(
                            '24-bit / 192kHz FLAC • Lossless',
                            style: LyraTypography.muted(
                              tokens,
                            ).copyWith(fontSize: 11.0),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: LyraSpacing.md),
                Container(
                  height: 4.0,
                  decoration: BoxDecoration(
                    color: tokens.border,
                    borderRadius: LyraRadius.fullRadius,
                  ),
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: 0.65,
                    child: Container(
                      decoration: BoxDecoration(
                        color: tokens.primary,
                        borderRadius: LyraRadius.fullRadius,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingRow extends StatelessWidget {
  final String title;
  final String? description;
  final Widget trailing;
  final LyraThemeTokens tokens;

  const _SettingRow({
    required this.title,
    // ignore: unused_element_parameter
    this.description,
    required this.trailing,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: LyraTypography.p(
                    tokens,
                  ).copyWith(fontWeight: FontWeight.w600),
                ),
                if (description != null && description!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2.0),
                    child: Text(
                      description!,
                      style: LyraTypography.small(
                        tokens,
                      ).copyWith(color: tokens.textMuted),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: LyraSpacing.md),
          trailing,
        ],
      ),
    );
  }
}

class _ThemeOptionCard extends StatefulWidget {
  final String label;
  final ThemeMode mode;
  final IconData icon;
  final bool isSelected;
  final VoidCallback onTap;
  final LyraThemeTokens tokens;

  const _ThemeOptionCard({
    required this.label,
    required this.mode,
    required this.icon,
    required this.isSelected,
    required this.onTap,
    required this.tokens,
  });

  @override
  State<_ThemeOptionCard> createState() => _ThemeOptionCardState();
}

class _ThemeOptionCardState extends State<_ThemeOptionCard> {
  late final FocusNode _focusNode = FocusNode();
  // ignore: unused_field
  bool _isHovered = false;
  bool _isFocused = false;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final isDarkCard =
        widget.mode == ThemeMode.dark ||
        (widget.mode == ThemeMode.system && tokens.isDark);

    return Semantics(
      button: true,
      selected: widget.isSelected,
      label: widget.label,
      child: FocusableActionDetector(
        focusNode: _focusNode,
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (v) => setState(() => _isHovered = v),
        onShowFocusHighlight: (v) => setState(() => _isFocused = v),
        onFocusChange: (v) => setState(() => _isFocused = v),
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) => widget.onTap(),
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
            width: 130.0,
            padding: const EdgeInsets.all(LyraSpacing.md),
            decoration: BoxDecoration(
              color: isDarkCard
                  ? LyraColors.charcoal950
                  : const Color(0xFFFFFFFF),
              borderRadius: LyraRadius.mdRadius,
              border: _isFocused
                  ? tokens.focusedRingBorder(width: 2.0)
                  : Border.all(
                      color: widget.isSelected ? tokens.ring : tokens.border,
                      width: widget.isSelected ? 2.0 : 1.0,
                    ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      widget.icon,
                      size: 16.0,
                      color: isDarkCard
                          ? LyraColors.softWhite
                          : LyraColors.zinc950,
                    ),
                    const Spacer(),
                    if (widget.isSelected)
                      Icon(
                        LucideIcons.check,
                        size: 14.0,
                        color: isDarkCard
                            ? LyraColors.softWhite
                            : LyraColors.zinc950,
                      ),
                  ],
                ),
                const SizedBox(height: LyraSpacing.md),
                Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: 13.0,
                    fontWeight: FontWeight.w600,
                    color: isDarkCard
                        ? LyraColors.softWhite
                        : LyraColors.zinc950,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AccentColorCard extends StatefulWidget {
  final AccentColorOption option;
  final bool isSelected;
  final VoidCallback onTap;
  final LyraThemeTokens tokens;

  const _AccentColorCard({
    required this.option,
    required this.isSelected,
    required this.onTap,
    required this.tokens,
  });

  @override
  State<_AccentColorCard> createState() => _AccentColorCardState();
}

class _AccentColorCardState extends State<_AccentColorCard> {
  late final FocusNode _focusNode = FocusNode();
  bool _isHovered = false;
  bool _isFocused = false;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;

    return Semantics(
      button: true,
      selected: widget.isSelected,
      label: widget.option.label,
      child: FocusableActionDetector(
        focusNode: _focusNode,
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (v) => setState(() => _isHovered = v),
        onShowFocusHighlight: (v) => setState(() => _isFocused = v),
        onFocusChange: (v) => setState(() => _isFocused = v),
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) => widget.onTap(),
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
            padding: const EdgeInsets.symmetric(
              horizontal: LyraSpacing.sm,
              vertical: 6.0,
            ),
            decoration: BoxDecoration(
              color: tokens.itemBackground(
                isSelected: widget.isSelected,
                isHovered: _isHovered,
                isFocused: _isFocused,
              ),
              borderRadius: LyraRadius.mdRadius,
              border: _isFocused
                  ? tokens.focusedRingBorder(width: 2.0)
                  : Border.all(
                      color: widget.isSelected ? tokens.ring : tokens.border,
                      width: widget.isSelected ? 2.0 : 1.0,
                    ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 12.0,
                  height: 12.0,
                  decoration: BoxDecoration(
                    color: widget.option.swatchColor(tokens.isDark),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6.0),
                Text(
                  widget.option.label,
                  style: LyraTypography.small(tokens).copyWith(
                    fontWeight: widget.isSelected
                        ? FontWeight.w600
                        : FontWeight.normal,
                    color: widget.isSelected ? tokens.text : tokens.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CustomColorPopoverContent extends StatefulWidget {
  final Color initialColor;
  final LyraThemeTokens tokens;
  final ValueChanged<String> onApply;

  const _CustomColorPopoverContent({
    required this.initialColor,
    required this.tokens,
    required this.onApply,
  });

  @override
  State<_CustomColorPopoverContent> createState() =>
      _CustomColorPopoverContentState();
}

class _CustomColorPopoverContentState
    extends State<_CustomColorPopoverContent> {
  late double _hue;
  late double _saturation;
  late double _value;
  late Color _previewColor;
  late final TextEditingController _hexController;

  @override
  void initState() {
    super.initState();
    final hsv = HSVColor.fromColor(widget.initialColor);
    _hue = hsv.hue.clamp(0.0, 360.0);
    _saturation = hsv.saturation > 0.05 ? hsv.saturation : 0.85;
    _value = hsv.value > 0.05 ? hsv.value : 0.90;
    _previewColor = widget.initialColor;
    final hex = _previewColor
        .toARGB32()
        .toRadixString(16)
        .padLeft(8, '0')
        .substring(2)
        .toUpperCase();
    _hexController = TextEditingController(text: hex);
  }

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

  void _onHueChanged(double hue) {
    setState(() {
      _hue = hue.clamp(0.0, 360.0);
      _previewColor = HSVColor.fromAHSV(
        1.0,
        _hue,
        _saturation,
        _value,
      ).toColor();
      final hex = _previewColor
          .toARGB32()
          .toRadixString(16)
          .padLeft(8, '0')
          .substring(2)
          .toUpperCase();
      _hexController.text = hex;
    });
  }

  void _onHexChanged(String text) {
    final clean = text.replaceAll('#', '').trim();
    if (clean.length == 6) {
      final parsed = parseHexColor(clean);
      if (parsed != null) {
        setState(() {
          _previewColor = parsed;
          final hsv = HSVColor.fromColor(parsed);
          _hue = hsv.hue.clamp(0.0, 360.0);
          _saturation = hsv.saturation > 0.05 ? hsv.saturation : 0.85;
          _value = hsv.value > 0.05 ? hsv.value : 0.90;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;

    return Container(
      width: 250.0,
      padding: const EdgeInsets.all(LyraSpacing.md),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Custom Color',
                style: LyraTypography.p(
                  tokens,
                ).copyWith(fontWeight: FontWeight.w600),
              ),
              Container(
                width: 28.0,
                height: 28.0,
                decoration: BoxDecoration(
                  color: _previewColor,
                  borderRadius: BorderRadius.circular(4.0),
                  border: Border.all(color: tokens.border, width: 1.0),
                ),
              ),
            ],
          ),
          const SizedBox(height: LyraSpacing.md),
          Text('Hue: ${_hue.round()}°', style: LyraTypography.small(tokens)),
          const SizedBox(height: 4.0),
          ShadSlider(
            min: 0.0,
            max: 360.0,
            initialValue: _hue,
            onChanged: _onHueChanged,
          ),
          const SizedBox(height: LyraSpacing.sm),
          Text('Hex Code', style: LyraTypography.small(tokens)),
          const SizedBox(height: 4.0),
          ShadInput(
            controller: _hexController,
            placeholder: const Text('3B82F6'),
            leading: const Padding(
              padding: EdgeInsets.only(right: 4.0),
              child: Text('#', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
            onChanged: _onHexChanged,
          ),
          const SizedBox(height: LyraSpacing.md),
          Align(
            alignment: Alignment.centerRight,
            child: LyraButton(
              size: LyraButtonSize.sm,
              onPressed: () {
                final clean = _hexController.text.replaceAll('#', '').trim();
                if (clean.length == 6 && parseHexColor(clean) != null) {
                  widget.onApply('#${clean.toUpperCase()}');
                }
              },
              child: const Text('Apply'),
            ),
          ),
        ],
      ),
    );
  }
}

class _KbdBadge extends StatelessWidget {
  final String keyLabel;
  final LyraThemeTokens tokens;

  const _KbdBadge({required this.keyLabel, required this.tokens});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 3.0),
      decoration: BoxDecoration(
        color: tokens.surfaceSecondary,
        borderRadius: LyraRadius.smRadius,
        border: Border.all(color: tokens.border, width: 1.0),
      ),
      child: Text(
        keyLabel,
        style: LyraTypography.mono(
          tokens,
          fontSize: 11.0,
        ).copyWith(fontWeight: FontWeight.w600, color: tokens.text),
      ),
    );
  }
}

class _ViewAttributeItem extends StatefulWidget {
  final int index;
  final String columnName;
  final String label;
  final bool isChecked;
  final bool canToggle;
  final VoidCallback onToggle;
  final LyraThemeTokens tokens;

  const _ViewAttributeItem({
    super.key,
    required this.index,
    required this.columnName,
    required this.label,
    required this.isChecked,
    required this.canToggle,
    required this.onToggle,
    required this.tokens,
  });

  @override
  State<_ViewAttributeItem> createState() => _ViewAttributeItemState();
}

class _ViewAttributeItemState extends State<_ViewAttributeItem> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: Material(
        color: const Color(0x00000000),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: _isHovered
                ? tokens.secondary.withValues(alpha: 0.45)
                : const Color(0x00000000),
            borderRadius: BorderRadius.circular(6.0),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 5.0),
            child: Row(
              children: [
                ReorderableDragStartListener(
                  index: widget.index,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.grab,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4.0,
                        vertical: 2.0,
                      ),
                      child: Icon(
                        LucideIcons.gripVertical,
                        size: 14.0,
                        color: tokens.textMuted,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6.0),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.canToggle ? widget.onToggle : null,
                    child: Row(
                      children: [
                        LyraCheckbox(
                          key: Key(
                            'settings_col_checkbox_${widget.columnName}',
                          ),
                          value: widget.isChecked,
                          enabled: widget.canToggle,
                          onChanged: widget.canToggle
                              ? (_) => widget.onToggle()
                              : null,
                        ),
                        const SizedBox(width: 8.0),
                        Expanded(
                          child: Text(
                            widget.label,
                            style: LyraTypography.small(tokens).copyWith(
                              color: widget.canToggle
                                  ? tokens.text
                                  : tokens.textMuted,
                              fontWeight: widget.isChecked
                                  ? FontWeight.w500
                                  : FontWeight.normal,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (!widget.canToggle) ...[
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
        ),
      ),
    );
  }
}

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
