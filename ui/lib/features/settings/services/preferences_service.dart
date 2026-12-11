// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../design_system/tokens/lyra_performance.dart';

export '../../../design_system/tokens/lyra_performance.dart'
    show
        LyraPerformanceConfig,
        UiBlurQuality,
        UiPerformancePreset,
        UiShadowQuality,
        normalizeAnimationScale;

/// Mode for activating audio playback from track lists and tables.
enum TrackActivationMode {
  /// Double-clicking a track row or pressing Enter initiates playback. Single-clicking selects/focuses the row.
  doubleClick,

  /// Single-clicking a track row immediately initiates playback.
  singleClick;

  static TrackActivationMode fromString(String? value) {
    if (value == null) return TrackActivationMode.doubleClick;
    final trimmed = value.trim();
    if (trimmed.isEmpty) return TrackActivationMode.doubleClick;
    for (final mode in TrackActivationMode.values) {
      if (mode.name == trimmed) return mode;
    }
    final normalized = trimmed.toLowerCase().replaceAll(RegExp(r'[-_\s]'), '');
    for (final mode in TrackActivationMode.values) {
      if (mode.name.toLowerCase() == normalized) return mode;
    }
    return TrackActivationMode.doubleClick;
  }
}

/// Display layout mode for track lists (Tracks Library, Playlist Detail, Up Next Queue).
enum TrackListViewMode {
  /// Compact vertical list item (cover art on left, stacked title & metadata in middle, trailing duration/badges on right).
  list,

  /// Multi-column file-manager-style table row.
  detail,

  /// Responsive visual card grid layout.
  card;

  /// Parses a [TrackListViewMode] from a raw string, defaulting to [fallback].
  static TrackListViewMode fromString(
    String? value, {
    TrackListViewMode fallback = TrackListViewMode.detail,
  }) {
    if (value == null || value.isEmpty) {
      return fallback;
    }
    final normalized = value
        .trim()
        .toLowerCase()
        .replaceAll('_', '')
        .replaceAll('-', '');
    if (normalized == 'list') {
      return TrackListViewMode.list;
    }
    if (normalized == 'detail' ||
        normalized == 'details' ||
        normalized == 'table') {
      return TrackListViewMode.detail;
    }
    if (normalized == 'card' || normalized == 'cards' || normalized == 'grid') {
      return TrackListViewMode.card;
    }
    for (final mode in TrackListViewMode.values) {
      if (mode.name.toLowerCase() == normalized) {
        return mode;
      }
    }
    return fallback;
  }
}

/// Display layout mode for library views that switch between List and Card layouts
/// (Works, Albums, Playlists).
enum LibraryViewMode {
  /// Row/table-based vertical list layout.
  list,

  /// Responsive card grid layout.
  card;

  /// Parses a [LibraryViewMode] from a raw string, defaulting to [fallback].
  static LibraryViewMode fromString(
    String? value, {
    LibraryViewMode fallback = LibraryViewMode.card,
  }) {
    if (value == null || value.isEmpty) {
      return fallback;
    }
    final normalized = value
        .trim()
        .toLowerCase()
        .replaceAll('_', '')
        .replaceAll('-', '');
    if (normalized == 'list' ||
        normalized == 'table' ||
        normalized == 'detail' ||
        normalized == 'details') {
      return LibraryViewMode.list;
    }
    if (normalized == 'card' || normalized == 'cards' || normalized == 'grid') {
      return LibraryViewMode.card;
    }
    for (final mode in LibraryViewMode.values) {
      if (mode.name.toLowerCase() == normalized) {
        return mode;
      }
    }
    return fallback;
  }
}

/// View layout mode for the Artists library view (List, Split, or Card).
enum ArtistViewMode {
  /// Full-width row/table-based vertical list layout.
  list,

  /// Two-pane master-detail split layout with an independent artist list pane.
  split,

  /// Responsive circular-portrait card grid layout.
  card;

  /// Parses an [ArtistViewMode] from a raw string, defaulting to [fallback].
  static ArtistViewMode fromString(
    String? value, {
    ArtistViewMode fallback = ArtistViewMode.card,
  }) {
    if (value == null || value.isEmpty) {
      return fallback;
    }
    final normalized = value
        .trim()
        .toLowerCase()
        .replaceAll('_', '')
        .replaceAll('-', '');
    if (normalized == 'list' ||
        normalized == 'table' ||
        normalized == 'detail' ||
        normalized == 'details') {
      return ArtistViewMode.list;
    }
    if (normalized == 'split' ||
        normalized == 'masterdetail' ||
        normalized == 'column' ||
        normalized == 'columns') {
      return ArtistViewMode.split;
    }
    if (normalized == 'card' || normalized == 'cards' || normalized == 'grid') {
      return ArtistViewMode.card;
    }
    for (final mode in ArtistViewMode.values) {
      if (mode.name.toLowerCase() == normalized) {
        return mode;
      }
    }
    return fallback;
  }
}

/// Target view selector for the Views & Layout settings section.
enum ViewSettingsTarget {
  tracks('Tracks Library'),
  playlist('Playlist Detail'),
  upNext('Up Next Queue'),
  works('Works'),
  playlists('Playlists'),
  albums('Albums'),
  artists('Artists');

  final String label;
  const ViewSettingsTarget(this.label);
}

/// Screen placement options for floating toast notifications.
enum NotificationPosition {
  bottomLeft,
  bottomRight,
  topLeft,
  topRight;

  String get label {
    switch (this) {
      case NotificationPosition.bottomLeft:
        return 'Bottom Left';
      case NotificationPosition.bottomRight:
        return 'Bottom Right';
      case NotificationPosition.topLeft:
        return 'Top Left';
      case NotificationPosition.topRight:
        return 'Top Right';
    }
  }

  static NotificationPosition fromString(String? value) {
    if (value == null) return NotificationPosition.bottomLeft;
    final trimmed = value.trim();
    if (trimmed.isEmpty) return NotificationPosition.bottomLeft;
    for (final pos in NotificationPosition.values) {
      if (pos.name == trimmed) return pos;
    }
    final normalized = trimmed.toLowerCase().replaceAll(RegExp(r'[-_\s]'), '');
    for (final pos in NotificationPosition.values) {
      if (pos.name.toLowerCase() == normalized) return pos;
    }
    return NotificationPosition.bottomLeft;
  }
}

/// Preview display mode for embedded cover art inside the pre-import modal.
enum ImportCoverPreviewMode {
  /// Lightweight metadata text summary (e.g. resolution or "Embedded").
  text,

  /// Decode and display embedded cover art thumbnails during probing.
  thumbnail;

  static ImportCoverPreviewMode fromString(String? value) {
    if (value == null) return ImportCoverPreviewMode.text;
    final normalized = value.trim().toLowerCase().replaceAll(
      RegExp(r'[-_\s]'),
      '',
    );
    if (normalized == 'thumbnail' ||
        normalized == 'thumbnails' ||
        normalized == 'image') {
      return ImportCoverPreviewMode.thumbnail;
    }
    return ImportCoverPreviewMode.text;
  }
}

/// Abstract service defining persistence operations for application preferences and table states.
abstract class PreferencesService extends ChangeNotifier {
  /// Default leading list-pane width for Artists split view.
  static const double defaultArtistSplitPaneWidth = 260.0;

  /// Minimum clamped leading list-pane width for Artists split view.
  static const double minArtistSplitPaneWidth = 180.0;

  /// Maximum clamped leading list-pane width for Artists split view.
  static const double maxArtistSplitPaneWidth = 480.0;

  /// Normalizes a candidate Artists split-pane width into the allowed range.
  static double clampArtistSplitPaneWidth(double width) {
    if (width.isNaN || width.isInfinite) {
      return defaultArtistSplitPaneWidth;
    }
    return width.clamp(minArtistSplitPaneWidth, maxArtistSplitPaneWidth);
  }

  // Theme mode & Accent
  ThemeMode get themeMode;
  Future<void> setThemeMode(ThemeMode mode);

  String get accentColor;
  Future<void> setAccentColor(String color);

  // Sidebar collapsed & width
  bool get isSidebarCollapsed;
  Future<void> setSidebarCollapsed(bool collapsed);
  double get sidebarWidth;
  Future<void> setSidebarWidth(double width);
  Future<void> resetSidebarWidth();

  // Artists split-pane width
  double get artistSplitPaneWidth;
  Future<void> setArtistSplitPaneWidth(double width);
  Future<void> resetArtistSplitPaneWidth();

  // Inspector width
  double get inspectorWidth;
  Future<void> setInspectorWidth(double width);

  // Player volume
  double get volume;
  Future<void> setVolume(double volume);

  // Table columns & ordering
  List<String>? getTrackColumnOrder();
  Future<void> setTrackColumnOrder(List<String> columns);

  Set<String>? getTrackVisibleColumns();
  Future<void> setTrackVisibleColumns(Set<String> columns);

  List<String>? getTrackListColumnOrder();
  Future<void> setTrackListColumnOrder(List<String> columns);

  Set<String>? getTrackListVisibleColumns();
  Future<void> setTrackListVisibleColumns(Set<String> columns);

  Map<String, double> get trackColumnWidths;
  Future<void> setTrackColumnWidths(Map<String, double> widths);

  List<String>? getWorkColumnOrder();
  Future<void> setWorkColumnOrder(List<String> columns);

  Set<String>? getWorkVisibleColumns();
  Future<void> setWorkVisibleColumns(Set<String> columns);

  List<String>? getAlbumColumnOrder();
  Future<void> setAlbumColumnOrder(List<String> columns);

  Set<String>? getAlbumVisibleColumns();
  Future<void> setAlbumVisibleColumns(Set<String> columns);

  List<String>? getArtistColumnOrder();
  Future<void> setArtistColumnOrder(List<String> columns);

  Set<String>? getArtistVisibleColumns();
  Future<void> setArtistVisibleColumns(Set<String> columns);

  List<String>? getArtistSplitColumnOrder();
  Future<void> setArtistSplitColumnOrder(List<String> columns);

  Set<String>? getArtistSplitVisibleColumns();
  Future<void> setArtistSplitVisibleColumns(Set<String> columns);

  List<String>? getPlaylistListColumnOrder();
  Future<void> setPlaylistListColumnOrder(List<String> columns);

  Set<String>? getPlaylistListVisibleColumns();
  Future<void> setPlaylistListVisibleColumns(Set<String> columns);

  List<String>? getPlaylistColumnOrder();
  Future<void> setPlaylistColumnOrder(List<String> columns);

  Set<String>? getPlaylistVisibleColumns();
  Future<void> setPlaylistVisibleColumns(Set<String> columns);

  List<String>? getUpNextColumnOrder();
  Future<void> setUpNextColumnOrder(List<String> columns);

  Set<String>? getUpNextVisibleColumns();
  Future<void> setUpNextVisibleColumns(Set<String> columns);

  TrackListViewMode get trackViewMode;
  Future<void> setTrackViewMode(TrackListViewMode mode);

  TrackListViewMode get playlistViewMode;
  Future<void> setPlaylistViewMode(TrackListViewMode mode);

  TrackListViewMode get upNextViewMode;
  Future<void> setUpNextViewMode(TrackListViewMode mode);

  LibraryViewMode get worksViewMode;
  Future<void> setWorksViewMode(LibraryViewMode mode);

  LibraryViewMode get albumsViewMode;
  Future<void> setAlbumsViewMode(LibraryViewMode mode);

  LibraryViewMode get playlistsViewMode;
  Future<void> setPlaylistsViewMode(LibraryViewMode mode);

  ArtistViewMode get artistsViewMode;
  Future<void> setArtistsViewMode(ArtistViewMode mode);

  bool get showTrackHeader;
  Future<void> setShowTrackHeader(bool show);

  bool get showPlaylistHeader;
  Future<void> setShowPlaylistHeader(bool show);

  bool get showUpNextHeader;
  Future<void> setShowUpNextHeader(bool show);

  bool get showWorksHeader;
  Future<void> setShowWorksHeader(bool show);

  bool get showPlaylistsHeader;
  Future<void> setShowPlaylistsHeader(bool show);

  bool get showAlbumsHeader;
  Future<void> setShowAlbumsHeader(bool show);

  bool get showArtistsHeader;
  Future<void> setShowArtistsHeader(bool show);

  bool get showArtistSplitHeader;
  Future<void> setShowArtistSplitHeader(bool show);

  Future<void> resetTableColumns();

  // Waveform visualization preferences
  bool get showNowPlayingWaveform;
  Future<void> setShowNowPlayingWaveform(bool show);

  bool get showInspectorWaveform;
  Future<void> setShowInspectorWaveform(bool show);

  int get nowPlayingWaveformPoints;
  Future<void> setNowPlayingWaveformPoints(int points);

  int get inspectorWaveformPoints;
  Future<void> setInspectorWaveformPoints(int points);

  bool get nowPlayingWaveformPulseAnimation;
  Future<void> setNowPlayingWaveformPulseAnimation(bool enabled);

  bool get inspectorWaveformPulseAnimation;
  Future<void> setInspectorWaveformPulseAnimation(bool enabled);

  bool get nowPlayingWaveformHoverTimeGuide;
  Future<void> setNowPlayingWaveformHoverTimeGuide(bool enabled);

  bool get inspectorWaveformHoverTimeGuide;
  Future<void> setInspectorWaveformHoverTimeGuide(bool enabled);

  // Fallbacks for backward compatibility
  bool get waveformPulseAnimation;
  Future<void> setWaveformPulseAnimation(bool enabled);

  bool get waveformHoverTimeGuide;
  Future<void> setWaveformHoverTimeGuide(bool enabled);

  // Legacy Audio & CAS settings (for backward compatibility)
  bool get audioExclusiveMode;
  Future<void> setAudioExclusiveMode(bool enabled);

  int get audioBufferSize;
  Future<void> setAudioBufferSize(int size);

  bool get audioDopEnabled;
  Future<void> setAudioDopEnabled(bool enabled);

  bool get casAutoVerify;
  Future<void> setCasAutoVerify(bool enabled);

  // Track activation mode
  TrackActivationMode get trackActivationMode;
  Future<void> setTrackActivationMode(TrackActivationMode mode);

  // Notification placement & auto-dismiss
  NotificationPosition get notificationPosition;
  Future<void> setNotificationPosition(NotificationPosition position);

  bool get toastAutoDismiss;
  Future<void> setToastAutoDismiss(bool autoDismiss);

  bool get toastShowProgressBar;
  Future<void> setToastShowProgressBar(bool show);

  int get toastDurationSeconds;
  Future<void> setToastDurationSeconds(int seconds);

  // Import modal cover preview mode
  ImportCoverPreviewMode get importCoverPreviewMode;
  Future<void> setImportCoverPreviewMode(ImportCoverPreviewMode mode);

  // UI Performance & Visual Effects tuning
  UiPerformancePreset get uiPerformancePreset;
  Future<void> setUiPerformancePreset(UiPerformancePreset preset);

  double get uiAnimationScale;
  Future<void> setUiAnimationScale(double scale);

  UiShadowQuality get uiShadowQuality;
  Future<void> setUiShadowQuality(UiShadowQuality quality);

  UiBlurQuality get uiBlurQuality;
  Future<void> setUiBlurQuality(UiBlurQuality quality);

  bool get uiEnableTranslucency;
  Future<void> setUiEnableTranslucency(bool enabled);

  bool get uiEnableAmbientEffects;
  Future<void> setUiEnableAmbientEffects(bool enabled);

  bool get uiHighResCoverCache;
  Future<void> setUiHighResCoverCache(bool enabled);

  LyraPerformanceConfig get uiPerformanceConfig => LyraPerformanceConfig(
    preset: uiPerformancePreset,
    animationScale: uiAnimationScale,
    shadowQuality: uiShadowQuality,
    blurQuality: uiBlurQuality,
    enableTranslucency: uiEnableTranslucency,
    enableAmbientEffects: uiEnableAmbientEffects,
    highResCoverCache: uiHighResCoverCache,
  );
}

/// SharedPreferences implementation of [PreferencesService] for persistent desktop storage.
class SharedPreferencesService extends PreferencesService {
  static const String keyThemeMode = 'lyra_theme_mode';
  static const String keyAccentColor = 'lyra_accent_color';
  static const String keySidebarCollapsed = 'lyra_sidebar_collapsed';
  static const String keySidebarWidth = 'lyra_sidebar_width';
  static const String keyInspectorWidth = 'lyra_inspector_width';
  static const String keyVolume = 'lyra_volume';
  static const String keyTrackColumnOrder = 'lyra_track_column_order';
  static const String keyTrackVisibleColumns = 'lyra_track_visible_columns';
  static const String keyTrackListColumnOrder = 'lyra_track_list_column_order';
  static const String keyTrackListVisibleColumns =
      'lyra_track_list_visible_columns';
  static const String keyTrackColumnWidths = 'lyra_track_column_widths';
  static const String keyWorkColumnOrder = 'lyra_work_column_order';
  static const String keyWorkVisibleColumns = 'lyra_work_visible_columns';
  static const String keyAlbumColumnOrder = 'lyra_album_column_order';
  static const String keyAlbumVisibleColumns = 'lyra_album_visible_columns';
  static const String keyArtistColumnOrder = 'lyra_artist_column_order';
  static const String keyArtistVisibleColumns = 'lyra_artist_visible_columns';
  static const String keyArtistSplitColumnOrder =
      'lyra_artist_split_column_order';
  static const String keyArtistSplitVisibleColumns =
      'lyra_artist_split_visible_columns';
  static const String keyArtistSplitPaneWidth = 'lyra_artist_split_pane_width';
  static const String keyPlaylistListColumnOrder =
      'lyra_playlist_list_column_order';
  static const String keyPlaylistListVisibleColumns =
      'lyra_playlist_list_visible_columns';
  static const String keyPlaylistColumnOrder = 'lyra_playlist_column_order';
  static const String keyPlaylistVisibleColumns =
      'lyra_playlist_visible_columns';
  static const String keyUpNextColumnOrder = 'lyra_up_next_column_order';
  static const String keyUpNextVisibleColumns = 'lyra_up_next_visible_columns';
  static const String keyTrackViewMode = 'lyra_track_view_mode';
  static const String keyPlaylistViewMode = 'lyra_playlist_view_mode';
  static const String keyUpNextViewMode = 'lyra_up_next_view_mode';
  static const String keyWorksViewMode = 'lyra_works_view_mode';
  static const String keyAlbumsViewMode = 'lyra_albums_view_mode';
  static const String keyPlaylistsViewMode = 'lyra_playlists_view_mode';
  static const String keyArtistsViewMode = 'lyra_artists_view_mode';
  static const String keyShowTrackHeader = 'lyra_show_track_header';
  static const String keyShowPlaylistHeader = 'lyra_show_playlist_header';
  static const String keyShowUpNextHeader = 'lyra_show_up_next_header';
  static const String keyShowWorksHeader = 'lyra_show_works_header';
  static const String keyShowPlaylistsHeader = 'lyra_show_playlists_header';
  static const String keyShowAlbumsHeader = 'lyra_show_albums_header';
  static const String keyShowArtistsHeader = 'lyra_show_artists_header';
  static const String keyShowArtistSplitHeader =
      'lyra_show_artist_split_header';
  static const String keyShowNowPlayingWaveform =
      'lyra_show_now_playing_waveform';
  static const String keyShowInspectorWaveform = 'lyra_show_inspector_waveform';
  static const String keyNowPlayingWaveformPoints =
      'lyra_now_playing_waveform_points';
  static const String keyInspectorWaveformPoints =
      'lyra_inspector_waveform_points';
  static const String keyNowPlayingWaveformPulseAnimation =
      'lyra_now_playing_waveform_pulse_animation';
  static const String keyInspectorWaveformPulseAnimation =
      'lyra_inspector_waveform_pulse_animation';
  static const String keyNowPlayingWaveformHoverTimeGuide =
      'lyra_now_playing_waveform_hover_time_guide';
  static const String keyInspectorWaveformHoverTimeGuide =
      'lyra_inspector_waveform_hover_time_guide';
  static const String keyWaveformPulseAnimation =
      'lyra_waveform_pulse_animation';
  static const String keyWaveformHoverTimeGuide =
      'lyra_waveform_hover_time_guide';
  static const String keyAudioExclusiveMode = 'lyra_audio_exclusive_mode';
  static const String keyAudioBufferSize = 'lyra_audio_buffer_size';
  static const String keyAudioDopEnabled = 'lyra_audio_dop_enabled';
  static const String keyCasAutoVerify = 'lyra_cas_auto_verify';
  static const String keyTrackActivationMode = 'lyra_track_activation_mode';
  static const String keyNotificationPosition = 'lyra_notification_position';
  static const String keyToastAutoDismiss = 'lyra_toast_auto_dismiss';
  static const String keyToastShowProgressBar = 'lyra_toast_show_progress_bar';
  static const String keyToastDurationSeconds = 'lyra_toast_duration_seconds';
  static const String keyImportCoverPreviewMode =
      'lyra_import_cover_preview_mode';
  static const String keyUiPerformancePreset = 'lyra_ui_performance_preset';
  static const String keyUiAnimationScale = 'lyra_ui_animation_scale';
  static const String keyUiShadowQuality = 'lyra_ui_shadow_quality';
  static const String keyUiBlurQuality = 'lyra_ui_blur_quality';
  static const String keyUiEnableTranslucency = 'lyra_ui_enable_translucency';
  static const String keyUiEnableAmbientEffects =
      'lyra_ui_enable_ambient_effects';
  static const String keyUiHighResCoverCache = 'lyra_ui_high_res_cover_cache';

  final SharedPreferences _prefs;

  SharedPreferencesService(this._prefs);

  @override
  ThemeMode get themeMode {
    try {
      final val = _prefs.get(keyThemeMode);
      if (val is String) {
        return ThemeMode.values.firstWhere(
          (mode) => mode.name == val,
          orElse: () => ThemeMode.dark,
        );
      }
      return ThemeMode.dark;
    } catch (_) {
      return ThemeMode.dark;
    }
  }

  @override
  Future<void> setThemeMode(ThemeMode mode) async {
    try {
      await _prefs.setString(keyThemeMode, mode.name);
    } catch (_) {}
    notifyListeners();
  }

  @override
  String get accentColor {
    try {
      final val = _prefs.getString(keyAccentColor);
      return val ?? 'zinc';
    } catch (_) {
      return 'zinc';
    }
  }

  @override
  Future<void> setAccentColor(String color) async {
    try {
      await _prefs.setString(keyAccentColor, color);
    } catch (_) {}
    notifyListeners();
  }

  @override
  bool get isSidebarCollapsed {
    try {
      final val = _prefs.get(keySidebarCollapsed);
      if (val is bool) return val;
      if (val is String) return val.toLowerCase() == 'true';
      return false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> setSidebarCollapsed(bool collapsed) async {
    try {
      await _prefs.setBool(keySidebarCollapsed, collapsed);
    } catch (_) {}
    notifyListeners();
  }

  @override
  double get sidebarWidth {
    try {
      final val = _prefs.get(keySidebarWidth);
      if (val is num) {
        final d = val.toDouble();
        if (d.isNaN || d.isInfinite) return 210.0;
        return d.clamp(160.0, 420.0);
      }
      if (val is String) {
        final parsed = double.tryParse(val);
        if (parsed != null && !parsed.isNaN && !parsed.isInfinite) {
          return parsed.clamp(160.0, 420.0);
        }
        return 210.0;
      }
      return 210.0;
    } catch (_) {
      return 210.0;
    }
  }

  @override
  Future<void> setSidebarWidth(double width) async {
    try {
      await _prefs.setDouble(keySidebarWidth, width);
    } catch (_) {}
    notifyListeners();
  }

  @override
  Future<void> resetSidebarWidth() async {
    await setSidebarWidth(210.0);
  }

  @override
  double get artistSplitPaneWidth {
    try {
      final val = _prefs.get(keyArtistSplitPaneWidth);
      if (val is num) {
        return PreferencesService.clampArtistSplitPaneWidth(val.toDouble());
      }
      if (val is String) {
        final parsed = double.tryParse(val);
        if (parsed != null) {
          return PreferencesService.clampArtistSplitPaneWidth(parsed);
        }
      }
      return PreferencesService.defaultArtistSplitPaneWidth;
    } catch (_) {
      return PreferencesService.defaultArtistSplitPaneWidth;
    }
  }

  @override
  Future<void> setArtistSplitPaneWidth(double width) async {
    final normalized = PreferencesService.clampArtistSplitPaneWidth(width);
    try {
      await _prefs.setDouble(keyArtistSplitPaneWidth, normalized);
    } catch (_) {}
    notifyListeners();
  }

  @override
  Future<void> resetArtistSplitPaneWidth() async {
    await setArtistSplitPaneWidth(
      PreferencesService.defaultArtistSplitPaneWidth,
    );
  }

  @override
  double get inspectorWidth {
    try {
      final val = _prefs.get(keyInspectorWidth);
      if (val is num) {
        final d = val.toDouble();
        if (d.isNaN || d.isInfinite) return 420.0;
        return d.clamp(300.0, 1000.0);
      }
      if (val is String) {
        final parsed = double.tryParse(val);
        if (parsed != null && !parsed.isNaN && !parsed.isInfinite) {
          return parsed.clamp(300.0, 1000.0);
        }
        return 420.0;
      }
      return 420.0;
    } catch (_) {
      return 420.0;
    }
  }

  @override
  Future<void> setInspectorWidth(double width) async {
    try {
      await _prefs.setDouble(keyInspectorWidth, width);
    } catch (_) {}
    notifyListeners();
  }

  @override
  double get volume {
    try {
      final val = _prefs.get(keyVolume);
      if (val is num) {
        final d = val.toDouble();
        if (d.isNaN || d.isInfinite) return 0.85;
        return d.clamp(0.0, 1.0);
      }
      if (val is String) {
        final parsed = double.tryParse(val);
        if (parsed != null && !parsed.isNaN && !parsed.isInfinite) {
          return parsed.clamp(0.0, 1.0);
        }
        return 0.85;
      }
      return 0.85;
    } catch (_) {
      return 0.85;
    }
  }

  @override
  Future<void> setVolume(double volume) async {
    try {
      await _prefs.setDouble(keyVolume, volume);
    } catch (_) {}
    notifyListeners();
  }

  List<String>? _getStringListSafe(String key) {
    try {
      final val = _prefs.get(key);
      if (val is List) {
        if (val.isEmpty || val.any((e) => e is! String)) {
          return null;
        }
        return val.cast<String>().toList();
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  List<String>? getTrackColumnOrder() =>
      _getStringListSafe(keyTrackColumnOrder);

  @override
  Future<void> setTrackColumnOrder(List<String> columns) async {
    try {
      await _prefs.setStringList(keyTrackColumnOrder, columns);
    } catch (_) {}
    notifyListeners();
  }

  @override
  Set<String>? getTrackVisibleColumns() =>
      _getStringListSafe(keyTrackVisibleColumns)?.toSet();

  @override
  Future<void> setTrackVisibleColumns(Set<String> columns) async {
    try {
      await _prefs.setStringList(keyTrackVisibleColumns, columns.toList());
    } catch (_) {}
    notifyListeners();
  }

  @override
  List<String>? getTrackListColumnOrder() =>
      _getStringListSafe(keyTrackListColumnOrder);

  @override
  Future<void> setTrackListColumnOrder(List<String> columns) async {
    try {
      await _prefs.setStringList(keyTrackListColumnOrder, columns);
    } catch (_) {}
    notifyListeners();
  }

  @override
  Set<String>? getTrackListVisibleColumns() =>
      _getStringListSafe(keyTrackListVisibleColumns)?.toSet();

  @override
  Future<void> setTrackListVisibleColumns(Set<String> columns) async {
    try {
      await _prefs.setStringList(keyTrackListVisibleColumns, columns.toList());
    } catch (_) {}
    notifyListeners();
  }

  @override
  Map<String, double> get trackColumnWidths {
    try {
      final val = _prefs.getString(keyTrackColumnWidths);
      if (val == null) return {};
      final decoded = jsonDecode(val);
      if (decoded is Map) {
        final Map<String, double> result = {};
        for (final entry in decoded.entries) {
          if (entry.key is String && entry.value is num) {
            final d = (entry.value as num).toDouble();
            if (!d.isNaN && !d.isInfinite && d > 0) {
              result[entry.key as String] = d;
            }
          }
        }
        return result;
      }
      return {};
    } catch (_) {
      return {};
    }
  }

  @override
  Future<void> setTrackColumnWidths(Map<String, double> widths) async {
    if (mapEquals(trackColumnWidths, widths)) return;
    try {
      await _prefs.setString(keyTrackColumnWidths, jsonEncode(widths));
    } catch (_) {}
    notifyListeners();
  }

  @override
  List<String>? getWorkColumnOrder() => _getStringListSafe(keyWorkColumnOrder);

  @override
  Future<void> setWorkColumnOrder(List<String> columns) async {
    try {
      await _prefs.setStringList(keyWorkColumnOrder, columns);
    } catch (_) {}
    notifyListeners();
  }

  @override
  Set<String>? getWorkVisibleColumns() =>
      _getStringListSafe(keyWorkVisibleColumns)?.toSet();

  @override
  Future<void> setWorkVisibleColumns(Set<String> columns) async {
    try {
      await _prefs.setStringList(keyWorkVisibleColumns, columns.toList());
    } catch (_) {}
    notifyListeners();
  }

  @override
  List<String>? getAlbumColumnOrder() =>
      _getStringListSafe(keyAlbumColumnOrder);

  @override
  Future<void> setAlbumColumnOrder(List<String> columns) async {
    try {
      await _prefs.setStringList(keyAlbumColumnOrder, columns);
    } catch (_) {}
    notifyListeners();
  }

  @override
  Set<String>? getAlbumVisibleColumns() =>
      _getStringListSafe(keyAlbumVisibleColumns)?.toSet();

  @override
  Future<void> setAlbumVisibleColumns(Set<String> columns) async {
    try {
      await _prefs.setStringList(keyAlbumVisibleColumns, columns.toList());
    } catch (_) {}
    notifyListeners();
  }

  @override
  List<String>? getArtistColumnOrder() =>
      _getStringListSafe(keyArtistColumnOrder);

  @override
  Future<void> setArtistColumnOrder(List<String> columns) async {
    try {
      await _prefs.setStringList(keyArtistColumnOrder, columns);
    } catch (_) {}
    notifyListeners();
  }

  @override
  Set<String>? getArtistVisibleColumns() =>
      _getStringListSafe(keyArtistVisibleColumns)?.toSet();

  @override
  Future<void> setArtistVisibleColumns(Set<String> columns) async {
    try {
      await _prefs.setStringList(keyArtistVisibleColumns, columns.toList());
    } catch (_) {}
    notifyListeners();
  }

  @override
  List<String>? getArtistSplitColumnOrder() =>
      _getStringListSafe(keyArtistSplitColumnOrder);

  @override
  Future<void> setArtistSplitColumnOrder(List<String> columns) async {
    try {
      await _prefs.setStringList(keyArtistSplitColumnOrder, columns);
    } catch (_) {}
    notifyListeners();
  }

  @override
  Set<String>? getArtistSplitVisibleColumns() =>
      _getStringListSafe(keyArtistSplitVisibleColumns)?.toSet();

  @override
  Future<void> setArtistSplitVisibleColumns(Set<String> columns) async {
    try {
      await _prefs.setStringList(
        keyArtistSplitVisibleColumns,
        columns.toList(),
      );
    } catch (_) {}
    notifyListeners();
  }

  @override
  List<String>? getPlaylistListColumnOrder() =>
      _getStringListSafe(keyPlaylistListColumnOrder);

  @override
  Future<void> setPlaylistListColumnOrder(List<String> columns) async {
    try {
      await _prefs.setStringList(keyPlaylistListColumnOrder, columns);
    } catch (_) {}
    notifyListeners();
  }

  @override
  Set<String>? getPlaylistListVisibleColumns() =>
      _getStringListSafe(keyPlaylistListVisibleColumns)?.toSet();

  @override
  Future<void> setPlaylistListVisibleColumns(Set<String> columns) async {
    try {
      await _prefs.setStringList(
        keyPlaylistListVisibleColumns,
        columns.toList(),
      );
    } catch (_) {}
    notifyListeners();
  }

  @override
  List<String>? getPlaylistColumnOrder() =>
      _getStringListSafe(keyPlaylistColumnOrder);

  @override
  Future<void> setPlaylistColumnOrder(List<String> columns) async {
    try {
      await _prefs.setStringList(keyPlaylistColumnOrder, columns);
    } catch (_) {}
    notifyListeners();
  }

  @override
  Set<String>? getPlaylistVisibleColumns() =>
      _getStringListSafe(keyPlaylistVisibleColumns)?.toSet();

  @override
  Future<void> setPlaylistVisibleColumns(Set<String> columns) async {
    try {
      await _prefs.setStringList(keyPlaylistVisibleColumns, columns.toList());
    } catch (_) {}
    notifyListeners();
  }

  @override
  List<String>? getUpNextColumnOrder() =>
      _getStringListSafe(keyUpNextColumnOrder);

  @override
  Future<void> setUpNextColumnOrder(List<String> columns) async {
    try {
      await _prefs.setStringList(keyUpNextColumnOrder, columns);
    } catch (_) {}
    notifyListeners();
  }

  @override
  Set<String>? getUpNextVisibleColumns() =>
      _getStringListSafe(keyUpNextVisibleColumns)?.toSet();

  @override
  Future<void> setUpNextVisibleColumns(Set<String> columns) async {
    try {
      await _prefs.setStringList(keyUpNextVisibleColumns, columns.toList());
    } catch (_) {}
    notifyListeners();
  }

  TrackListViewMode _getViewModeSafe(
    String key, {
    TrackListViewMode fallback = TrackListViewMode.detail,
  }) {
    try {
      final val = _prefs.get(key);
      if (val is String) {
        return TrackListViewMode.fromString(val, fallback: fallback);
      }
      return fallback;
    } catch (_) {
      return fallback;
    }
  }

  @override
  TrackListViewMode get trackViewMode =>
      _getViewModeSafe(keyTrackViewMode, fallback: TrackListViewMode.detail);

  @override
  Future<void> setTrackViewMode(TrackListViewMode mode) async {
    try {
      await _prefs.setString(keyTrackViewMode, mode.name);
    } catch (_) {}
    notifyListeners();
  }

  static TrackListViewMode _normalizeTableOnlyViewMode(
    TrackListViewMode mode, {
    required TrackListViewMode fallback,
  }) => mode == TrackListViewMode.card ? fallback : mode;

  @override
  TrackListViewMode get playlistViewMode => _normalizeTableOnlyViewMode(
    _getViewModeSafe(keyPlaylistViewMode, fallback: TrackListViewMode.detail),
    fallback: TrackListViewMode.detail,
  );

  @override
  Future<void> setPlaylistViewMode(TrackListViewMode mode) async {
    final effective = _normalizeTableOnlyViewMode(
      mode,
      fallback: TrackListViewMode.detail,
    );
    try {
      await _prefs.setString(keyPlaylistViewMode, effective.name);
    } catch (_) {}
    notifyListeners();
  }

  @override
  TrackListViewMode get upNextViewMode => _normalizeTableOnlyViewMode(
    _getViewModeSafe(keyUpNextViewMode, fallback: TrackListViewMode.list),
    fallback: TrackListViewMode.list,
  );

  @override
  Future<void> setUpNextViewMode(TrackListViewMode mode) async {
    final effective = _normalizeTableOnlyViewMode(
      mode,
      fallback: TrackListViewMode.list,
    );
    try {
      await _prefs.setString(keyUpNextViewMode, effective.name);
    } catch (_) {}
    notifyListeners();
  }

  LibraryViewMode _getLibraryViewModeSafe(
    String key, {
    LibraryViewMode fallback = LibraryViewMode.card,
  }) {
    try {
      final val = _prefs.get(key);
      if (val is String) {
        return LibraryViewMode.fromString(val, fallback: fallback);
      }
      return fallback;
    } catch (_) {
      return fallback;
    }
  }

  @override
  LibraryViewMode get worksViewMode =>
      _getLibraryViewModeSafe(keyWorksViewMode, fallback: LibraryViewMode.list);

  @override
  Future<void> setWorksViewMode(LibraryViewMode mode) async {
    try {
      await _prefs.setString(keyWorksViewMode, mode.name);
    } catch (_) {}
    notifyListeners();
  }

  @override
  LibraryViewMode get albumsViewMode => _getLibraryViewModeSafe(
    keyAlbumsViewMode,
    fallback: LibraryViewMode.card,
  );

  @override
  Future<void> setAlbumsViewMode(LibraryViewMode mode) async {
    try {
      await _prefs.setString(keyAlbumsViewMode, mode.name);
    } catch (_) {}
    notifyListeners();
  }

  @override
  LibraryViewMode get playlistsViewMode => _getLibraryViewModeSafe(
    keyPlaylistsViewMode,
    fallback: LibraryViewMode.card,
  );

  @override
  Future<void> setPlaylistsViewMode(LibraryViewMode mode) async {
    try {
      await _prefs.setString(keyPlaylistsViewMode, mode.name);
    } catch (_) {}
    notifyListeners();
  }

  ArtistViewMode _getArtistViewModeSafe(
    String key, {
    ArtistViewMode fallback = ArtistViewMode.card,
  }) {
    try {
      final val = _prefs.get(key);
      if (val is String) {
        return ArtistViewMode.fromString(val, fallback: fallback);
      }
      return fallback;
    } catch (_) {
      return fallback;
    }
  }

  @override
  ArtistViewMode get artistsViewMode =>
      _getArtistViewModeSafe(keyArtistsViewMode, fallback: ArtistViewMode.card);

  @override
  Future<void> setArtistsViewMode(ArtistViewMode mode) async {
    try {
      await _prefs.setString(keyArtistsViewMode, mode.name);
    } catch (_) {}
    notifyListeners();
  }

  @override
  bool get showTrackHeader {
    try {
      final val = _prefs.get(keyShowTrackHeader);
      if (val is bool) return val;
      if (val is String) return val.toLowerCase() == 'true';
      return true;
    } catch (_) {
      return true;
    }
  }

  @override
  Future<void> setShowTrackHeader(bool show) async {
    try {
      await _prefs.setBool(keyShowTrackHeader, show);
    } catch (_) {}
    notifyListeners();
  }

  @override
  bool get showPlaylistHeader {
    try {
      final val = _prefs.get(keyShowPlaylistHeader);
      if (val is bool) return val;
      if (val is String) return val.toLowerCase() == 'true';
      return true;
    } catch (_) {
      return true;
    }
  }

  @override
  Future<void> setShowPlaylistHeader(bool show) async {
    try {
      await _prefs.setBool(keyShowPlaylistHeader, show);
    } catch (_) {}
    notifyListeners();
  }

  @override
  bool get showUpNextHeader {
    try {
      final val = _prefs.get(keyShowUpNextHeader);
      if (val is bool) return val;
      if (val is String) return val.toLowerCase() == 'true';
      return true;
    } catch (_) {
      return true;
    }
  }

  @override
  Future<void> setShowUpNextHeader(bool show) async {
    try {
      await _prefs.setBool(keyShowUpNextHeader, show);
    } catch (_) {}
    notifyListeners();
  }

  bool _getShowHeaderSafe(String key) {
    try {
      final val = _prefs.get(key);
      if (val is bool) return val;
      if (val is String) {
        final normalized = val.trim().toLowerCase();
        if (normalized == 'false') return false;
        if (normalized == 'true') return true;
      }
      return true;
    } catch (_) {
      return true;
    }
  }

  Future<void> _setShowHeaderSafe(String key, bool show) async {
    try {
      await _prefs.setBool(key, show);
    } catch (_) {}
    notifyListeners();
  }

  @override
  bool get showWorksHeader => _getShowHeaderSafe(keyShowWorksHeader);

  @override
  Future<void> setShowWorksHeader(bool show) =>
      _setShowHeaderSafe(keyShowWorksHeader, show);

  @override
  bool get showPlaylistsHeader => _getShowHeaderSafe(keyShowPlaylistsHeader);

  @override
  Future<void> setShowPlaylistsHeader(bool show) =>
      _setShowHeaderSafe(keyShowPlaylistsHeader, show);

  @override
  bool get showAlbumsHeader => _getShowHeaderSafe(keyShowAlbumsHeader);

  @override
  Future<void> setShowAlbumsHeader(bool show) =>
      _setShowHeaderSafe(keyShowAlbumsHeader, show);

  @override
  bool get showArtistsHeader => _getShowHeaderSafe(keyShowArtistsHeader);

  @override
  Future<void> setShowArtistsHeader(bool show) =>
      _setShowHeaderSafe(keyShowArtistsHeader, show);

  @override
  bool get showArtistSplitHeader =>
      _getShowHeaderSafe(keyShowArtistSplitHeader);

  @override
  Future<void> setShowArtistSplitHeader(bool show) =>
      _setShowHeaderSafe(keyShowArtistSplitHeader, show);

  @override
  Future<void> resetTableColumns() async {
    try {
      await _prefs.remove(keyTrackColumnOrder);
      await _prefs.remove(keyTrackVisibleColumns);
      await _prefs.remove(keyTrackListColumnOrder);
      await _prefs.remove(keyTrackListVisibleColumns);
      await _prefs.remove(keyTrackColumnWidths);
      await _prefs.remove(keyWorkColumnOrder);
      await _prefs.remove(keyWorkVisibleColumns);
      await _prefs.remove(keyAlbumColumnOrder);
      await _prefs.remove(keyAlbumVisibleColumns);
      await _prefs.remove(keyArtistColumnOrder);
      await _prefs.remove(keyArtistVisibleColumns);
      await _prefs.remove(keyArtistSplitColumnOrder);
      await _prefs.remove(keyArtistSplitVisibleColumns);
      await _prefs.remove(keyPlaylistListColumnOrder);
      await _prefs.remove(keyPlaylistListVisibleColumns);
      await _prefs.remove(keyPlaylistColumnOrder);
      await _prefs.remove(keyPlaylistVisibleColumns);
      await _prefs.remove(keyUpNextColumnOrder);
      await _prefs.remove(keyUpNextVisibleColumns);
    } catch (_) {}
    notifyListeners();
  }

  @override
  bool get showNowPlayingWaveform {
    try {
      final val = _prefs.get(keyShowNowPlayingWaveform);
      if (val is bool) return val;
      if (val is String) return val.toLowerCase() == 'true';
      return true;
    } catch (_) {
      return true;
    }
  }

  @override
  Future<void> setShowNowPlayingWaveform(bool show) async {
    try {
      await _prefs.setBool(keyShowNowPlayingWaveform, show);
    } catch (_) {}
    notifyListeners();
  }

  @override
  bool get showInspectorWaveform {
    try {
      final val = _prefs.get(keyShowInspectorWaveform);
      if (val is bool) return val;
      if (val is String) return val.toLowerCase() == 'true';
      return true;
    } catch (_) {
      return true;
    }
  }

  @override
  Future<void> setShowInspectorWaveform(bool show) async {
    try {
      await _prefs.setBool(keyShowInspectorWaveform, show);
    } catch (_) {}
    notifyListeners();
  }

  @override
  int get nowPlayingWaveformPoints {
    try {
      final val = _prefs.get(keyNowPlayingWaveformPoints);
      if (val is num) return val.toInt().clamp(10, 1200);
      if (val is String) {
        final parsed = int.tryParse(val);
        if (parsed != null) return parsed.clamp(10, 1200);
      }
      return 140;
    } catch (_) {
      return 140;
    }
  }

  @override
  Future<void> setNowPlayingWaveformPoints(int points) async {
    final clamped = points.clamp(10, 1200);
    try {
      await _prefs.setInt(keyNowPlayingWaveformPoints, clamped);
    } catch (_) {}
    notifyListeners();
  }

  @override
  int get inspectorWaveformPoints {
    try {
      final val = _prefs.get(keyInspectorWaveformPoints);
      if (val is num) return val.toInt().clamp(10, 300);
      if (val is String) {
        final parsed = int.tryParse(val);
        if (parsed != null) return parsed.clamp(10, 300);
      }
      return 100;
    } catch (_) {
      return 100;
    }
  }

  @override
  Future<void> setInspectorWaveformPoints(int points) async {
    final clamped = points.clamp(10, 300);
    try {
      await _prefs.setInt(keyInspectorWaveformPoints, clamped);
    } catch (_) {}
    notifyListeners();
  }

  @override
  bool get nowPlayingWaveformPulseAnimation {
    try {
      final val = _prefs.get(keyNowPlayingWaveformPulseAnimation);
      if (val is bool) return val;
      if (val is String) return val.toLowerCase() == 'true';
      return waveformPulseAnimation;
    } catch (_) {
      return true;
    }
  }

  @override
  Future<void> setNowPlayingWaveformPulseAnimation(bool enabled) async {
    try {
      await _prefs.setBool(keyNowPlayingWaveformPulseAnimation, enabled);
    } catch (_) {}
    notifyListeners();
  }

  @override
  bool get inspectorWaveformPulseAnimation {
    try {
      final val = _prefs.get(keyInspectorWaveformPulseAnimation);
      if (val is bool) return val;
      if (val is String) return val.toLowerCase() == 'true';
      return waveformPulseAnimation;
    } catch (_) {
      return true;
    }
  }

  @override
  Future<void> setInspectorWaveformPulseAnimation(bool enabled) async {
    try {
      await _prefs.setBool(keyInspectorWaveformPulseAnimation, enabled);
    } catch (_) {}
    notifyListeners();
  }

  @override
  bool get nowPlayingWaveformHoverTimeGuide {
    try {
      final val = _prefs.get(keyNowPlayingWaveformHoverTimeGuide);
      if (val is bool) return val;
      if (val is String) return val.toLowerCase() == 'true';
      return waveformHoverTimeGuide;
    } catch (_) {
      return true;
    }
  }

  @override
  Future<void> setNowPlayingWaveformHoverTimeGuide(bool enabled) async {
    try {
      await _prefs.setBool(keyNowPlayingWaveformHoverTimeGuide, enabled);
    } catch (_) {}
    notifyListeners();
  }

  @override
  bool get inspectorWaveformHoverTimeGuide {
    try {
      final val = _prefs.get(keyInspectorWaveformHoverTimeGuide);
      if (val is bool) return val;
      if (val is String) return val.toLowerCase() == 'true';
      return waveformHoverTimeGuide;
    } catch (_) {
      return true;
    }
  }

  @override
  Future<void> setInspectorWaveformHoverTimeGuide(bool enabled) async {
    try {
      await _prefs.setBool(keyInspectorWaveformHoverTimeGuide, enabled);
    } catch (_) {}
    notifyListeners();
  }

  @override
  bool get waveformPulseAnimation {
    try {
      final val = _prefs.get(keyWaveformPulseAnimation);
      if (val is bool) return val;
      if (val is String) return val.toLowerCase() == 'true';
      return true;
    } catch (_) {
      return true;
    }
  }

  @override
  Future<void> setWaveformPulseAnimation(bool enabled) async {
    try {
      await _prefs.setBool(keyWaveformPulseAnimation, enabled);
      await _prefs.setBool(keyNowPlayingWaveformPulseAnimation, enabled);
      await _prefs.setBool(keyInspectorWaveformPulseAnimation, enabled);
    } catch (_) {}
    notifyListeners();
  }

  @override
  bool get waveformHoverTimeGuide {
    try {
      final val = _prefs.get(keyWaveformHoverTimeGuide);
      if (val is bool) return val;
      if (val is String) return val.toLowerCase() == 'true';
      return true;
    } catch (_) {
      return true;
    }
  }

  @override
  Future<void> setWaveformHoverTimeGuide(bool enabled) async {
    try {
      await _prefs.setBool(keyWaveformHoverTimeGuide, enabled);
      await _prefs.setBool(keyNowPlayingWaveformHoverTimeGuide, enabled);
      await _prefs.setBool(keyInspectorWaveformHoverTimeGuide, enabled);
    } catch (_) {}
    notifyListeners();
  }

  @override
  bool get audioExclusiveMode {
    try {
      final val = _prefs.get(keyAudioExclusiveMode);
      if (val is bool) return val;
      if (val is String) return val.toLowerCase() == 'true';
      return false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> setAudioExclusiveMode(bool enabled) async {
    try {
      await _prefs.setBool(keyAudioExclusiveMode, enabled);
    } catch (_) {}
    notifyListeners();
  }

  @override
  int get audioBufferSize {
    try {
      final val = _prefs.get(keyAudioBufferSize);
      if (val is num) return val.toInt();
      if (val is String) return int.tryParse(val) ?? 256;
      return 256;
    } catch (_) {
      return 256;
    }
  }

  @override
  Future<void> setAudioBufferSize(int size) async {
    try {
      await _prefs.setInt(keyAudioBufferSize, size);
    } catch (_) {}
    notifyListeners();
  }

  @override
  bool get audioDopEnabled {
    try {
      final val = _prefs.get(keyAudioDopEnabled);
      if (val is bool) return val;
      if (val is String) return val.toLowerCase() == 'true';
      return false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> setAudioDopEnabled(bool enabled) async {
    try {
      await _prefs.setBool(keyAudioDopEnabled, enabled);
    } catch (_) {}
    notifyListeners();
  }

  @override
  bool get casAutoVerify {
    try {
      final val = _prefs.get(keyCasAutoVerify);
      if (val is bool) return val;
      if (val is String) return val.toLowerCase() == 'true';
      return true;
    } catch (_) {
      return true;
    }
  }

  @override
  Future<void> setCasAutoVerify(bool enabled) async {
    try {
      await _prefs.setBool(keyCasAutoVerify, enabled);
    } catch (_) {}
    notifyListeners();
  }

  @override
  TrackActivationMode get trackActivationMode {
    try {
      final val = _prefs.get(keyTrackActivationMode);
      if (val is String) {
        return TrackActivationMode.fromString(val);
      }
      if (val is int && val >= 0 && val < TrackActivationMode.values.length) {
        return TrackActivationMode.values[val];
      }
      return TrackActivationMode.doubleClick;
    } catch (_) {
      return TrackActivationMode.doubleClick;
    }
  }

  @override
  Future<void> setTrackActivationMode(TrackActivationMode mode) async {
    try {
      await _prefs.setString(keyTrackActivationMode, mode.name);
    } catch (_) {}
    notifyListeners();
  }

  @override
  NotificationPosition get notificationPosition {
    try {
      final val = _prefs.get(keyNotificationPosition);
      if (val is String) {
        return NotificationPosition.fromString(val);
      }
      if (val is int && val >= 0 && val < NotificationPosition.values.length) {
        return NotificationPosition.values[val];
      }
      return NotificationPosition.bottomLeft;
    } catch (_) {
      return NotificationPosition.bottomLeft;
    }
  }

  @override
  Future<void> setNotificationPosition(NotificationPosition position) async {
    try {
      await _prefs.setString(keyNotificationPosition, position.name);
    } catch (_) {}
    notifyListeners();
  }

  @override
  bool get toastAutoDismiss {
    try {
      final val = _prefs.get(keyToastAutoDismiss);
      if (val is bool) return val;
      return true;
    } catch (_) {
      return true;
    }
  }

  @override
  Future<void> setToastAutoDismiss(bool autoDismiss) async {
    try {
      await _prefs.setBool(keyToastAutoDismiss, autoDismiss);
    } catch (_) {}
    notifyListeners();
  }

  @override
  bool get toastShowProgressBar {
    try {
      return _prefs.getBool(keyToastShowProgressBar) ?? true;
    } catch (_) {
      return true;
    }
  }

  @override
  Future<void> setToastShowProgressBar(bool show) async {
    try {
      await _prefs.setBool(keyToastShowProgressBar, show);
    } catch (_) {}
    notifyListeners();
  }

  @override
  int get toastDurationSeconds {
    try {
      final val = _prefs.get(keyToastDurationSeconds);
      if (val is int) return val.clamp(1, 60);
      return 10;
    } catch (_) {
      return 10;
    }
  }

  @override
  Future<void> setToastDurationSeconds(int seconds) async {
    try {
      await _prefs.setInt(keyToastDurationSeconds, seconds.clamp(1, 60));
    } catch (_) {}
    notifyListeners();
  }

  @override
  ImportCoverPreviewMode get importCoverPreviewMode {
    try {
      final val = _prefs.get(keyImportCoverPreviewMode);
      if (val is String) {
        return ImportCoverPreviewMode.fromString(val);
      }
      if (val is int &&
          val >= 0 &&
          val < ImportCoverPreviewMode.values.length) {
        return ImportCoverPreviewMode.values[val];
      }
      return ImportCoverPreviewMode.text;
    } catch (_) {
      return ImportCoverPreviewMode.text;
    }
  }

  @override
  Future<void> setImportCoverPreviewMode(ImportCoverPreviewMode mode) async {
    try {
      await _prefs.setString(keyImportCoverPreviewMode, mode.name);
    } catch (_) {}
    notifyListeners();
  }

  @override
  UiPerformancePreset get uiPerformancePreset {
    try {
      final val = _prefs.get(keyUiPerformancePreset);
      if (val is String) return UiPerformancePreset.fromString(val);
      if (val is int && val >= 0 && val < UiPerformancePreset.values.length) {
        return UiPerformancePreset.values[val];
      }
      return UiPerformancePreset.high;
    } catch (_) {
      return UiPerformancePreset.high;
    }
  }

  Future<void> _persistPerformanceConfig(LyraPerformanceConfig cfg) async {
    await _prefs.setString(keyUiPerformancePreset, cfg.preset.name);
    await _prefs.setDouble(keyUiAnimationScale, cfg.animationScale);
    await _prefs.setString(keyUiShadowQuality, cfg.shadowQuality.name);
    await _prefs.setString(keyUiBlurQuality, cfg.blurQuality.name);
    await _prefs.setBool(keyUiEnableTranslucency, cfg.enableTranslucency);
    await _prefs.setBool(keyUiEnableAmbientEffects, cfg.enableAmbientEffects);
    await _prefs.setBool(keyUiHighResCoverCache, cfg.highResCoverCache);
  }

  @override
  Future<void> setUiPerformancePreset(UiPerformancePreset preset) async {
    try {
      final cfg = preset == UiPerformancePreset.custom
          ? uiPerformanceConfig.copyWith(preset: UiPerformancePreset.custom)
          : LyraPerformanceConfig.fromPreset(preset);
      await _persistPerformanceConfig(cfg);
    } catch (_) {}
    notifyListeners();
  }

  @override
  double get uiAnimationScale {
    final presetDefault = LyraPerformanceConfig.fromPreset(
      uiPerformancePreset,
    ).animationScale;
    try {
      final val = _prefs.get(keyUiAnimationScale);
      if (val is num) return normalizeAnimationScale(val.toDouble());
      return presetDefault;
    } catch (_) {
      return presetDefault;
    }
  }

  @override
  Future<void> setUiAnimationScale(double scale) async {
    try {
      await _persistPerformanceConfig(
        uiPerformanceConfig.copyWith(
          preset: UiPerformancePreset.custom,
          animationScale: normalizeAnimationScale(scale),
        ),
      );
    } catch (_) {}
    notifyListeners();
  }

  @override
  UiShadowQuality get uiShadowQuality {
    final presetDefault = LyraPerformanceConfig.fromPreset(
      uiPerformancePreset,
    ).shadowQuality;
    try {
      final val = _prefs.get(keyUiShadowQuality);
      if (val is String) return UiShadowQuality.fromString(val);
      if (val is int && val >= 0 && val < UiShadowQuality.values.length) {
        return UiShadowQuality.values[val];
      }
      return presetDefault;
    } catch (_) {
      return presetDefault;
    }
  }

  @override
  Future<void> setUiShadowQuality(UiShadowQuality quality) async {
    try {
      await _persistPerformanceConfig(
        uiPerformanceConfig.copyWith(
          preset: UiPerformancePreset.custom,
          shadowQuality: quality,
        ),
      );
    } catch (_) {}
    notifyListeners();
  }

  @override
  UiBlurQuality get uiBlurQuality {
    final presetDefault = LyraPerformanceConfig.fromPreset(
      uiPerformancePreset,
    ).blurQuality;
    try {
      final val = _prefs.get(keyUiBlurQuality);
      if (val is String) return UiBlurQuality.fromString(val);
      if (val is int && val >= 0 && val < UiBlurQuality.values.length) {
        return UiBlurQuality.values[val];
      }
      return presetDefault;
    } catch (_) {
      return presetDefault;
    }
  }

  @override
  Future<void> setUiBlurQuality(UiBlurQuality quality) async {
    try {
      await _persistPerformanceConfig(
        uiPerformanceConfig.copyWith(
          preset: UiPerformancePreset.custom,
          blurQuality: quality,
        ),
      );
    } catch (_) {}
    notifyListeners();
  }

  @override
  bool get uiEnableTranslucency {
    final presetDefault = LyraPerformanceConfig.fromPreset(
      uiPerformancePreset,
    ).enableTranslucency;
    try {
      final val = _prefs.get(keyUiEnableTranslucency);
      return val is bool ? val : presetDefault;
    } catch (_) {
      return presetDefault;
    }
  }

  @override
  Future<void> setUiEnableTranslucency(bool enabled) async {
    try {
      await _persistPerformanceConfig(
        uiPerformanceConfig.copyWith(
          preset: UiPerformancePreset.custom,
          enableTranslucency: enabled,
        ),
      );
    } catch (_) {}
    notifyListeners();
  }

  @override
  bool get uiEnableAmbientEffects {
    final presetDefault = LyraPerformanceConfig.fromPreset(
      uiPerformancePreset,
    ).enableAmbientEffects;
    try {
      final val = _prefs.get(keyUiEnableAmbientEffects);
      return val is bool ? val : presetDefault;
    } catch (_) {
      return presetDefault;
    }
  }

  @override
  Future<void> setUiEnableAmbientEffects(bool enabled) async {
    try {
      await _persistPerformanceConfig(
        uiPerformanceConfig.copyWith(
          preset: UiPerformancePreset.custom,
          enableAmbientEffects: enabled,
        ),
      );
    } catch (_) {}
    notifyListeners();
  }

  @override
  bool get uiHighResCoverCache {
    final presetDefault = LyraPerformanceConfig.fromPreset(
      uiPerformancePreset,
    ).highResCoverCache;
    try {
      final val = _prefs.get(keyUiHighResCoverCache);
      return val is bool ? val : presetDefault;
    } catch (_) {
      return presetDefault;
    }
  }

  @override
  Future<void> setUiHighResCoverCache(bool enabled) async {
    try {
      await _persistPerformanceConfig(
        uiPerformanceConfig.copyWith(
          preset: UiPerformancePreset.custom,
          highResCoverCache: enabled,
        ),
      );
    } catch (_) {}
    notifyListeners();
  }
}

/// In-memory implementation of [PreferencesService] for testing and transient state fallbacks.
class InMemoryPreferencesService extends PreferencesService {
  ThemeMode _themeMode;
  String _accentColor;
  bool _isSidebarCollapsed;
  double _sidebarWidth;
  double _artistSplitPaneWidth;
  double _inspectorWidth;
  double _volume;
  List<String>? _trackColumnOrder;
  Set<String>? _trackVisibleColumns;
  List<String>? _trackListColumnOrder;
  Set<String>? _trackListVisibleColumns;
  Map<String, double> _trackColumnWidths;
  List<String>? _workColumnOrder;
  Set<String>? _workVisibleColumns;
  List<String>? _albumColumnOrder;
  Set<String>? _albumVisibleColumns;
  List<String>? _artistColumnOrder;
  Set<String>? _artistVisibleColumns;
  List<String>? _artistSplitColumnOrder;
  Set<String>? _artistSplitVisibleColumns;
  List<String>? _playlistListColumnOrder;
  Set<String>? _playlistListVisibleColumns;
  List<String>? _playlistColumnOrder;
  Set<String>? _playlistVisibleColumns;
  List<String>? _upNextColumnOrder;
  Set<String>? _upNextVisibleColumns;
  TrackListViewMode _trackViewMode;
  TrackListViewMode _playlistViewMode;
  TrackListViewMode _upNextViewMode;
  LibraryViewMode _worksViewMode;
  LibraryViewMode _albumsViewMode;
  LibraryViewMode _playlistsViewMode;
  ArtistViewMode _artistsViewMode;
  bool _showTrackHeader;
  bool _showPlaylistHeader;
  bool _showUpNextHeader;
  bool _showWorksHeader;
  bool _showPlaylistsHeader;
  bool _showAlbumsHeader;
  bool _showArtistsHeader;
  bool _showArtistSplitHeader;
  bool _showNowPlayingWaveform;
  bool _showInspectorWaveform;
  int _nowPlayingWaveformPoints;
  int _inspectorWaveformPoints;
  bool _nowPlayingWaveformPulseAnimation;
  bool _inspectorWaveformPulseAnimation;
  bool _nowPlayingWaveformHoverTimeGuide;
  bool _inspectorWaveformHoverTimeGuide;
  bool _audioExclusiveMode;
  int _audioBufferSize;
  bool _audioDopEnabled;
  bool _casAutoVerify;
  TrackActivationMode _trackActivationMode;
  NotificationPosition _notificationPosition;
  bool _toastAutoDismiss;
  bool _toastShowProgressBar;
  int _toastDurationSeconds;
  ImportCoverPreviewMode _importCoverPreviewMode;
  UiPerformancePreset _uiPerformancePreset;
  double _uiAnimationScale;
  UiShadowQuality _uiShadowQuality;
  UiBlurQuality _uiBlurQuality;
  bool _uiEnableTranslucency;
  bool _uiEnableAmbientEffects;
  bool _uiHighResCoverCache;

  InMemoryPreferencesService({
    ThemeMode themeMode = ThemeMode.dark,
    String accentColor = 'zinc',
    bool isSidebarCollapsed = false,
    double sidebarWidth = 210.0,
    double artistSplitPaneWidth =
        PreferencesService.defaultArtistSplitPaneWidth,
    double inspectorWidth = 420.0,
    double volume = 0.85,
    List<String>? trackColumnOrder,
    Set<String>? trackVisibleColumns,
    List<String>? trackListColumnOrder,
    Set<String>? trackListVisibleColumns,
    Map<String, double>? trackColumnWidths,
    List<String>? workColumnOrder,
    Set<String>? workVisibleColumns,
    List<String>? albumColumnOrder,
    Set<String>? albumVisibleColumns,
    List<String>? artistColumnOrder,
    Set<String>? artistVisibleColumns,
    List<String>? artistSplitColumnOrder,
    Set<String>? artistSplitVisibleColumns,
    List<String>? playlistListColumnOrder,
    Set<String>? playlistListVisibleColumns,
    List<String>? playlistColumnOrder,
    Set<String>? playlistVisibleColumns,
    List<String>? upNextColumnOrder,
    Set<String>? upNextVisibleColumns,
    TrackListViewMode trackViewMode = TrackListViewMode.detail,
    TrackListViewMode playlistViewMode = TrackListViewMode.detail,
    TrackListViewMode upNextViewMode = TrackListViewMode.list,
    LibraryViewMode worksViewMode = LibraryViewMode.list,
    LibraryViewMode albumsViewMode = LibraryViewMode.card,
    LibraryViewMode playlistsViewMode = LibraryViewMode.card,
    ArtistViewMode artistsViewMode = ArtistViewMode.card,
    bool showTrackHeader = true,
    bool showPlaylistHeader = true,
    bool showUpNextHeader = true,
    bool showWorksHeader = true,
    bool showPlaylistsHeader = true,
    bool showAlbumsHeader = true,
    bool showArtistsHeader = true,
    bool showArtistSplitHeader = true,
    bool showNowPlayingWaveform = true,
    bool showInspectorWaveform = true,
    int nowPlayingWaveformPoints = 140,
    int inspectorWaveformPoints = 100,
    bool? nowPlayingWaveformPulseAnimation,
    bool? inspectorWaveformPulseAnimation,
    bool? nowPlayingWaveformHoverTimeGuide,
    bool? inspectorWaveformHoverTimeGuide,
    bool waveformPulseAnimation = true,
    bool waveformHoverTimeGuide = true,
    bool audioExclusiveMode = false,
    int audioBufferSize = 256,
    bool audioDopEnabled = false,
    bool casAutoVerify = true,
    TrackActivationMode trackActivationMode = TrackActivationMode.doubleClick,
    NotificationPosition notificationPosition = NotificationPosition.bottomLeft,
    bool toastAutoDismiss = true,
    bool toastShowProgressBar = true,
    int toastDurationSeconds = 10,
    ImportCoverPreviewMode importCoverPreviewMode = ImportCoverPreviewMode.text,
    UiPerformancePreset uiPerformancePreset = UiPerformancePreset.high,
    double? uiAnimationScale,
    UiShadowQuality? uiShadowQuality,
    UiBlurQuality? uiBlurQuality,
    bool? uiEnableTranslucency,
    bool? uiEnableAmbientEffects,
    bool? uiHighResCoverCache,
  }) : _themeMode = themeMode,
       _accentColor = accentColor,
       _isSidebarCollapsed = isSidebarCollapsed,
       _sidebarWidth = sidebarWidth,
       _artistSplitPaneWidth = PreferencesService.clampArtistSplitPaneWidth(
         artistSplitPaneWidth,
       ),
       _inspectorWidth = inspectorWidth,
       _volume = volume,
       _trackColumnOrder = trackColumnOrder != null
           ? List<String>.from(trackColumnOrder)
           : null,
       _trackVisibleColumns = trackVisibleColumns != null
           ? Set<String>.from(trackVisibleColumns)
           : null,
       _trackListColumnOrder = trackListColumnOrder != null
           ? List<String>.from(trackListColumnOrder)
           : null,
       _trackListVisibleColumns = trackListVisibleColumns != null
           ? Set<String>.from(trackListVisibleColumns)
           : null,
       _trackColumnWidths = trackColumnWidths != null
           ? Map<String, double>.from(trackColumnWidths)
           : {},
       _workColumnOrder = workColumnOrder != null
           ? List<String>.from(workColumnOrder)
           : null,
       _workVisibleColumns = workVisibleColumns != null
           ? Set<String>.from(workVisibleColumns)
           : null,
       _albumColumnOrder = albumColumnOrder != null
           ? List<String>.from(albumColumnOrder)
           : null,
       _albumVisibleColumns = albumVisibleColumns != null
           ? Set<String>.from(albumVisibleColumns)
           : null,
       _artistColumnOrder = artistColumnOrder != null
           ? List<String>.from(artistColumnOrder)
           : null,
       _artistVisibleColumns = artistVisibleColumns != null
           ? Set<String>.from(artistVisibleColumns)
           : null,
       _artistSplitColumnOrder = artistSplitColumnOrder != null
           ? List<String>.from(artistSplitColumnOrder)
           : null,
       _artistSplitVisibleColumns = artistSplitVisibleColumns != null
           ? Set<String>.from(artistSplitVisibleColumns)
           : null,
       _playlistListColumnOrder = playlistListColumnOrder != null
           ? List<String>.from(playlistListColumnOrder)
           : null,
       _playlistListVisibleColumns = playlistListVisibleColumns != null
           ? Set<String>.from(playlistListVisibleColumns)
           : null,
       _playlistColumnOrder = playlistColumnOrder != null
           ? List<String>.from(playlistColumnOrder)
           : null,
       _playlistVisibleColumns = playlistVisibleColumns != null
           ? Set<String>.from(playlistVisibleColumns)
           : null,
       _upNextColumnOrder = upNextColumnOrder != null
           ? List<String>.from(upNextColumnOrder)
           : null,
       _upNextVisibleColumns = upNextVisibleColumns != null
           ? Set<String>.from(upNextVisibleColumns)
           : null,
       _trackViewMode = trackViewMode,
       _playlistViewMode = playlistViewMode == TrackListViewMode.card
           ? TrackListViewMode.detail
           : playlistViewMode,
       _upNextViewMode = upNextViewMode == TrackListViewMode.card
           ? TrackListViewMode.list
           : upNextViewMode,
       _worksViewMode = worksViewMode,
       _albumsViewMode = albumsViewMode,
       _playlistsViewMode = playlistsViewMode,
       _artistsViewMode = artistsViewMode,
       _showTrackHeader = showTrackHeader,
       _showPlaylistHeader = showPlaylistHeader,
       _showUpNextHeader = showUpNextHeader,
       _showWorksHeader = showWorksHeader,
       _showPlaylistsHeader = showPlaylistsHeader,
       _showAlbumsHeader = showAlbumsHeader,
       _showArtistsHeader = showArtistsHeader,
       _showArtistSplitHeader = showArtistSplitHeader,
       _showNowPlayingWaveform = showNowPlayingWaveform,
       _showInspectorWaveform = showInspectorWaveform,
       _nowPlayingWaveformPoints = nowPlayingWaveformPoints.clamp(10, 1200),
       _inspectorWaveformPoints = inspectorWaveformPoints.clamp(10, 300),
       _nowPlayingWaveformPulseAnimation =
           nowPlayingWaveformPulseAnimation ?? waveformPulseAnimation,
       _inspectorWaveformPulseAnimation =
           inspectorWaveformPulseAnimation ?? waveformPulseAnimation,
       _nowPlayingWaveformHoverTimeGuide =
           nowPlayingWaveformHoverTimeGuide ?? waveformHoverTimeGuide,
       _inspectorWaveformHoverTimeGuide =
           inspectorWaveformHoverTimeGuide ?? waveformHoverTimeGuide,
       _audioExclusiveMode = audioExclusiveMode,
       _audioBufferSize = audioBufferSize,
       _audioDopEnabled = audioDopEnabled,
       _casAutoVerify = casAutoVerify,
       _trackActivationMode = trackActivationMode,
       _notificationPosition = notificationPosition,
       _toastAutoDismiss = toastAutoDismiss,
       _toastShowProgressBar = toastShowProgressBar,
       _toastDurationSeconds = toastDurationSeconds,
       _importCoverPreviewMode = importCoverPreviewMode,
       _uiPerformancePreset = uiPerformancePreset,
       _uiAnimationScale = normalizeAnimationScale(
         uiAnimationScale ??
             LyraPerformanceConfig.fromPreset(
               uiPerformancePreset,
             ).animationScale,
       ),
       _uiShadowQuality =
           uiShadowQuality ??
           LyraPerformanceConfig.fromPreset(uiPerformancePreset).shadowQuality,
       _uiBlurQuality =
           uiBlurQuality ??
           LyraPerformanceConfig.fromPreset(uiPerformancePreset).blurQuality,
       _uiEnableTranslucency =
           uiEnableTranslucency ??
           LyraPerformanceConfig.fromPreset(
             uiPerformancePreset,
           ).enableTranslucency,
       _uiEnableAmbientEffects =
           uiEnableAmbientEffects ??
           LyraPerformanceConfig.fromPreset(
             uiPerformancePreset,
           ).enableAmbientEffects,
       _uiHighResCoverCache =
           uiHighResCoverCache ??
           LyraPerformanceConfig.fromPreset(
             uiPerformancePreset,
           ).highResCoverCache;

  @override
  ThemeMode get themeMode => _themeMode;

  @override
  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
    notifyListeners();
  }

  @override
  String get accentColor => _accentColor;

  @override
  Future<void> setAccentColor(String color) async {
    _accentColor = color;
    notifyListeners();
  }

  @override
  bool get isSidebarCollapsed => _isSidebarCollapsed;

  @override
  Future<void> setSidebarCollapsed(bool collapsed) async {
    _isSidebarCollapsed = collapsed;
    notifyListeners();
  }

  @override
  double get sidebarWidth => _sidebarWidth;

  @override
  Future<void> setSidebarWidth(double width) async {
    _sidebarWidth = width;
    notifyListeners();
  }

  @override
  Future<void> resetSidebarWidth() async {
    await setSidebarWidth(210.0);
  }

  @override
  double get artistSplitPaneWidth => _artistSplitPaneWidth;

  @override
  Future<void> setArtistSplitPaneWidth(double width) async {
    _artistSplitPaneWidth = PreferencesService.clampArtistSplitPaneWidth(width);
    notifyListeners();
  }

  @override
  Future<void> resetArtistSplitPaneWidth() async {
    await setArtistSplitPaneWidth(
      PreferencesService.defaultArtistSplitPaneWidth,
    );
  }

  @override
  double get inspectorWidth => _inspectorWidth;

  @override
  Future<void> setInspectorWidth(double width) async {
    _inspectorWidth = width;
    notifyListeners();
  }

  @override
  double get volume => _volume;

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume;
    notifyListeners();
  }

  @override
  List<String>? getTrackColumnOrder() =>
      _trackColumnOrder != null ? List<String>.from(_trackColumnOrder!) : null;

  @override
  Future<void> setTrackColumnOrder(List<String> columns) async {
    _trackColumnOrder = List<String>.from(columns);
    notifyListeners();
  }

  @override
  Set<String>? getTrackVisibleColumns() => _trackVisibleColumns != null
      ? Set<String>.from(_trackVisibleColumns!)
      : null;

  @override
  Future<void> setTrackVisibleColumns(Set<String> columns) async {
    _trackVisibleColumns = Set<String>.from(columns);
    notifyListeners();
  }

  @override
  List<String>? getTrackListColumnOrder() => _trackListColumnOrder != null
      ? List<String>.from(_trackListColumnOrder!)
      : null;

  @override
  Future<void> setTrackListColumnOrder(List<String> columns) async {
    _trackListColumnOrder = List<String>.from(columns);
    notifyListeners();
  }

  @override
  Set<String>? getTrackListVisibleColumns() => _trackListVisibleColumns != null
      ? Set<String>.from(_trackListVisibleColumns!)
      : null;

  @override
  Future<void> setTrackListVisibleColumns(Set<String> columns) async {
    _trackListVisibleColumns = Set<String>.from(columns);
    notifyListeners();
  }

  @override
  Map<String, double> get trackColumnWidths =>
      Map<String, double>.from(_trackColumnWidths);

  @override
  Future<void> setTrackColumnWidths(Map<String, double> widths) async {
    if (mapEquals(_trackColumnWidths, widths)) return;
    _trackColumnWidths = Map<String, double>.from(widths);
    notifyListeners();
  }

  @override
  List<String>? getWorkColumnOrder() =>
      _workColumnOrder != null ? List<String>.from(_workColumnOrder!) : null;

  @override
  Future<void> setWorkColumnOrder(List<String> columns) async {
    _workColumnOrder = List<String>.from(columns);
    notifyListeners();
  }

  @override
  Set<String>? getWorkVisibleColumns() => _workVisibleColumns != null
      ? Set<String>.from(_workVisibleColumns!)
      : null;

  @override
  Future<void> setWorkVisibleColumns(Set<String> columns) async {
    _workVisibleColumns = Set<String>.from(columns);
    notifyListeners();
  }

  @override
  List<String>? getAlbumColumnOrder() =>
      _albumColumnOrder != null ? List<String>.from(_albumColumnOrder!) : null;

  @override
  Future<void> setAlbumColumnOrder(List<String> columns) async {
    _albumColumnOrder = List<String>.from(columns);
    notifyListeners();
  }

  @override
  Set<String>? getAlbumVisibleColumns() => _albumVisibleColumns != null
      ? Set<String>.from(_albumVisibleColumns!)
      : null;

  @override
  Future<void> setAlbumVisibleColumns(Set<String> columns) async {
    _albumVisibleColumns = Set<String>.from(columns);
    notifyListeners();
  }

  @override
  List<String>? getArtistColumnOrder() => _artistColumnOrder != null
      ? List<String>.from(_artistColumnOrder!)
      : null;

  @override
  Future<void> setArtistColumnOrder(List<String> columns) async {
    _artistColumnOrder = List<String>.from(columns);
    notifyListeners();
  }

  @override
  Set<String>? getArtistVisibleColumns() => _artistVisibleColumns != null
      ? Set<String>.from(_artistVisibleColumns!)
      : null;

  @override
  Future<void> setArtistVisibleColumns(Set<String> columns) async {
    _artistVisibleColumns = Set<String>.from(columns);
    notifyListeners();
  }

  @override
  List<String>? getArtistSplitColumnOrder() => _artistSplitColumnOrder != null
      ? List<String>.from(_artistSplitColumnOrder!)
      : null;

  @override
  Future<void> setArtistSplitColumnOrder(List<String> columns) async {
    _artistSplitColumnOrder = List<String>.from(columns);
    notifyListeners();
  }

  @override
  Set<String>? getArtistSplitVisibleColumns() =>
      _artistSplitVisibleColumns != null
      ? Set<String>.from(_artistSplitVisibleColumns!)
      : null;

  @override
  Future<void> setArtistSplitVisibleColumns(Set<String> columns) async {
    _artistSplitVisibleColumns = Set<String>.from(columns);
    notifyListeners();
  }

  @override
  List<String>? getPlaylistListColumnOrder() => _playlistListColumnOrder != null
      ? List<String>.from(_playlistListColumnOrder!)
      : null;

  @override
  Future<void> setPlaylistListColumnOrder(List<String> columns) async {
    _playlistListColumnOrder = List<String>.from(columns);
    notifyListeners();
  }

  @override
  Set<String>? getPlaylistListVisibleColumns() =>
      _playlistListVisibleColumns != null
      ? Set<String>.from(_playlistListVisibleColumns!)
      : null;

  @override
  Future<void> setPlaylistListVisibleColumns(Set<String> columns) async {
    _playlistListVisibleColumns = Set<String>.from(columns);
    notifyListeners();
  }

  @override
  List<String>? getPlaylistColumnOrder() => _playlistColumnOrder != null
      ? List<String>.from(_playlistColumnOrder!)
      : null;

  @override
  Future<void> setPlaylistColumnOrder(List<String> columns) async {
    _playlistColumnOrder = List<String>.from(columns);
    notifyListeners();
  }

  @override
  Set<String>? getPlaylistVisibleColumns() => _playlistVisibleColumns != null
      ? Set<String>.from(_playlistVisibleColumns!)
      : null;

  @override
  Future<void> setPlaylistVisibleColumns(Set<String> columns) async {
    _playlistVisibleColumns = Set<String>.from(columns);
    notifyListeners();
  }

  @override
  List<String>? getUpNextColumnOrder() => _upNextColumnOrder != null
      ? List<String>.from(_upNextColumnOrder!)
      : null;

  @override
  Future<void> setUpNextColumnOrder(List<String> columns) async {
    _upNextColumnOrder = List<String>.from(columns);
    notifyListeners();
  }

  @override
  Set<String>? getUpNextVisibleColumns() => _upNextVisibleColumns != null
      ? Set<String>.from(_upNextVisibleColumns!)
      : null;

  @override
  Future<void> setUpNextVisibleColumns(Set<String> columns) async {
    _upNextVisibleColumns = Set<String>.from(columns);
    notifyListeners();
  }

  @override
  TrackListViewMode get trackViewMode => _trackViewMode;

  @override
  Future<void> setTrackViewMode(TrackListViewMode mode) async {
    _trackViewMode = mode;
    notifyListeners();
  }

  @override
  TrackListViewMode get playlistViewMode => _playlistViewMode;

  @override
  Future<void> setPlaylistViewMode(TrackListViewMode mode) async {
    _playlistViewMode = mode == TrackListViewMode.card
        ? TrackListViewMode.detail
        : mode;
    notifyListeners();
  }

  @override
  TrackListViewMode get upNextViewMode => _upNextViewMode;

  @override
  Future<void> setUpNextViewMode(TrackListViewMode mode) async {
    _upNextViewMode = mode == TrackListViewMode.card
        ? TrackListViewMode.list
        : mode;
    notifyListeners();
  }

  @override
  LibraryViewMode get worksViewMode => _worksViewMode;

  @override
  Future<void> setWorksViewMode(LibraryViewMode mode) async {
    _worksViewMode = mode;
    notifyListeners();
  }

  @override
  LibraryViewMode get albumsViewMode => _albumsViewMode;

  @override
  Future<void> setAlbumsViewMode(LibraryViewMode mode) async {
    _albumsViewMode = mode;
    notifyListeners();
  }

  @override
  LibraryViewMode get playlistsViewMode => _playlistsViewMode;

  @override
  Future<void> setPlaylistsViewMode(LibraryViewMode mode) async {
    _playlistsViewMode = mode;
    notifyListeners();
  }

  @override
  ArtistViewMode get artistsViewMode => _artistsViewMode;

  @override
  Future<void> setArtistsViewMode(ArtistViewMode mode) async {
    _artistsViewMode = mode;
    notifyListeners();
  }

  @override
  bool get showTrackHeader => _showTrackHeader;

  @override
  Future<void> setShowTrackHeader(bool show) async {
    _showTrackHeader = show;
    notifyListeners();
  }

  @override
  bool get showPlaylistHeader => _showPlaylistHeader;

  @override
  Future<void> setShowPlaylistHeader(bool show) async {
    _showPlaylistHeader = show;
    notifyListeners();
  }

  @override
  bool get showUpNextHeader => _showUpNextHeader;

  @override
  Future<void> setShowUpNextHeader(bool show) async {
    _showUpNextHeader = show;
    notifyListeners();
  }

  @override
  bool get showWorksHeader => _showWorksHeader;

  @override
  Future<void> setShowWorksHeader(bool show) async {
    _showWorksHeader = show;
    notifyListeners();
  }

  @override
  bool get showPlaylistsHeader => _showPlaylistsHeader;

  @override
  Future<void> setShowPlaylistsHeader(bool show) async {
    _showPlaylistsHeader = show;
    notifyListeners();
  }

  @override
  bool get showAlbumsHeader => _showAlbumsHeader;

  @override
  Future<void> setShowAlbumsHeader(bool show) async {
    _showAlbumsHeader = show;
    notifyListeners();
  }

  @override
  bool get showArtistsHeader => _showArtistsHeader;

  @override
  Future<void> setShowArtistsHeader(bool show) async {
    _showArtistsHeader = show;
    notifyListeners();
  }

  @override
  bool get showArtistSplitHeader => _showArtistSplitHeader;

  @override
  Future<void> setShowArtistSplitHeader(bool show) async {
    _showArtistSplitHeader = show;
    notifyListeners();
  }

  @override
  Future<void> resetTableColumns() async {
    _trackColumnOrder = null;
    _trackVisibleColumns = null;
    _trackListColumnOrder = null;
    _trackListVisibleColumns = null;
    _trackColumnWidths = {};
    _workColumnOrder = null;
    _workVisibleColumns = null;
    _albumColumnOrder = null;
    _albumVisibleColumns = null;
    _artistColumnOrder = null;
    _artistVisibleColumns = null;
    _artistSplitColumnOrder = null;
    _artistSplitVisibleColumns = null;
    _playlistListColumnOrder = null;
    _playlistListVisibleColumns = null;
    _playlistColumnOrder = null;
    _playlistVisibleColumns = null;
    _upNextColumnOrder = null;
    _upNextVisibleColumns = null;
    notifyListeners();
  }

  @override
  bool get showNowPlayingWaveform => _showNowPlayingWaveform;

  @override
  Future<void> setShowNowPlayingWaveform(bool show) async {
    _showNowPlayingWaveform = show;
    notifyListeners();
  }

  @override
  bool get showInspectorWaveform => _showInspectorWaveform;

  @override
  Future<void> setShowInspectorWaveform(bool show) async {
    _showInspectorWaveform = show;
    notifyListeners();
  }

  @override
  int get nowPlayingWaveformPoints => _nowPlayingWaveformPoints;

  @override
  Future<void> setNowPlayingWaveformPoints(int points) async {
    _nowPlayingWaveformPoints = points.clamp(10, 1200);
    notifyListeners();
  }

  @override
  int get inspectorWaveformPoints => _inspectorWaveformPoints;

  @override
  Future<void> setInspectorWaveformPoints(int points) async {
    _inspectorWaveformPoints = points.clamp(10, 300);
    notifyListeners();
  }

  @override
  bool get nowPlayingWaveformPulseAnimation =>
      _nowPlayingWaveformPulseAnimation;

  @override
  Future<void> setNowPlayingWaveformPulseAnimation(bool enabled) async {
    _nowPlayingWaveformPulseAnimation = enabled;
    notifyListeners();
  }

  @override
  bool get inspectorWaveformPulseAnimation => _inspectorWaveformPulseAnimation;

  @override
  Future<void> setInspectorWaveformPulseAnimation(bool enabled) async {
    _inspectorWaveformPulseAnimation = enabled;
    notifyListeners();
  }

  @override
  bool get nowPlayingWaveformHoverTimeGuide =>
      _nowPlayingWaveformHoverTimeGuide;

  @override
  Future<void> setNowPlayingWaveformHoverTimeGuide(bool enabled) async {
    _nowPlayingWaveformHoverTimeGuide = enabled;
    notifyListeners();
  }

  @override
  bool get inspectorWaveformHoverTimeGuide => _inspectorWaveformHoverTimeGuide;

  @override
  Future<void> setInspectorWaveformHoverTimeGuide(bool enabled) async {
    _inspectorWaveformHoverTimeGuide = enabled;
    notifyListeners();
  }

  @override
  bool get waveformPulseAnimation => _nowPlayingWaveformPulseAnimation;

  @override
  Future<void> setWaveformPulseAnimation(bool enabled) async {
    _nowPlayingWaveformPulseAnimation = enabled;
    _inspectorWaveformPulseAnimation = enabled;
    notifyListeners();
  }

  @override
  bool get waveformHoverTimeGuide => _nowPlayingWaveformHoverTimeGuide;

  @override
  Future<void> setWaveformHoverTimeGuide(bool enabled) async {
    _nowPlayingWaveformHoverTimeGuide = enabled;
    _inspectorWaveformHoverTimeGuide = enabled;
    notifyListeners();
  }

  @override
  bool get audioExclusiveMode => _audioExclusiveMode;

  @override
  Future<void> setAudioExclusiveMode(bool enabled) async {
    _audioExclusiveMode = enabled;
    notifyListeners();
  }

  @override
  int get audioBufferSize => _audioBufferSize;

  @override
  Future<void> setAudioBufferSize(int size) async {
    _audioBufferSize = size;
    notifyListeners();
  }

  @override
  bool get audioDopEnabled => _audioDopEnabled;

  @override
  Future<void> setAudioDopEnabled(bool enabled) async {
    _audioDopEnabled = enabled;
    notifyListeners();
  }

  @override
  bool get casAutoVerify => _casAutoVerify;

  @override
  Future<void> setCasAutoVerify(bool enabled) async {
    _casAutoVerify = enabled;
    notifyListeners();
  }

  @override
  TrackActivationMode get trackActivationMode => _trackActivationMode;

  @override
  Future<void> setTrackActivationMode(TrackActivationMode mode) async {
    _trackActivationMode = mode;
    notifyListeners();
  }

  @override
  NotificationPosition get notificationPosition => _notificationPosition;

  @override
  Future<void> setNotificationPosition(NotificationPosition position) async {
    _notificationPosition = position;
    notifyListeners();
  }

  @override
  bool get toastAutoDismiss => _toastAutoDismiss;

  @override
  Future<void> setToastAutoDismiss(bool autoDismiss) async {
    _toastAutoDismiss = autoDismiss;
    notifyListeners();
  }

  @override
  bool get toastShowProgressBar => _toastShowProgressBar;

  @override
  Future<void> setToastShowProgressBar(bool show) async {
    _toastShowProgressBar = show;
    notifyListeners();
  }

  @override
  int get toastDurationSeconds => _toastDurationSeconds;

  @override
  Future<void> setToastDurationSeconds(int seconds) async {
    _toastDurationSeconds = seconds.clamp(1, 60);
    notifyListeners();
  }

  @override
  ImportCoverPreviewMode get importCoverPreviewMode => _importCoverPreviewMode;

  @override
  Future<void> setImportCoverPreviewMode(ImportCoverPreviewMode mode) async {
    _importCoverPreviewMode = mode;
    notifyListeners();
  }

  @override
  UiPerformancePreset get uiPerformancePreset => _uiPerformancePreset;

  @override
  Future<void> setUiPerformancePreset(UiPerformancePreset preset) async {
    _uiPerformancePreset = preset;
    if (preset != UiPerformancePreset.custom) {
      final cfg = LyraPerformanceConfig.fromPreset(preset);
      _uiAnimationScale = cfg.animationScale;
      _uiShadowQuality = cfg.shadowQuality;
      _uiBlurQuality = cfg.blurQuality;
      _uiEnableTranslucency = cfg.enableTranslucency;
      _uiEnableAmbientEffects = cfg.enableAmbientEffects;
      _uiHighResCoverCache = cfg.highResCoverCache;
    }
    notifyListeners();
  }

  @override
  double get uiAnimationScale => _uiAnimationScale;

  @override
  Future<void> setUiAnimationScale(double scale) async {
    _uiAnimationScale = normalizeAnimationScale(scale);
    _uiPerformancePreset = UiPerformancePreset.custom;
    notifyListeners();
  }

  @override
  UiShadowQuality get uiShadowQuality => _uiShadowQuality;

  @override
  Future<void> setUiShadowQuality(UiShadowQuality quality) async {
    _uiShadowQuality = quality;
    _uiPerformancePreset = UiPerformancePreset.custom;
    notifyListeners();
  }

  @override
  UiBlurQuality get uiBlurQuality => _uiBlurQuality;

  @override
  Future<void> setUiBlurQuality(UiBlurQuality quality) async {
    _uiBlurQuality = quality;
    _uiPerformancePreset = UiPerformancePreset.custom;
    notifyListeners();
  }

  @override
  bool get uiEnableTranslucency => _uiEnableTranslucency;

  @override
  Future<void> setUiEnableTranslucency(bool enabled) async {
    _uiEnableTranslucency = enabled;
    _uiPerformancePreset = UiPerformancePreset.custom;
    notifyListeners();
  }

  @override
  bool get uiEnableAmbientEffects => _uiEnableAmbientEffects;

  @override
  Future<void> setUiEnableAmbientEffects(bool enabled) async {
    _uiEnableAmbientEffects = enabled;
    _uiPerformancePreset = UiPerformancePreset.custom;
    notifyListeners();
  }

  @override
  bool get uiHighResCoverCache => _uiHighResCoverCache;

  @override
  Future<void> setUiHighResCoverCache(bool enabled) async {
    _uiHighResCoverCache = enabled;
    _uiPerformancePreset = UiPerformancePreset.custom;
    notifyListeners();
  }
}
