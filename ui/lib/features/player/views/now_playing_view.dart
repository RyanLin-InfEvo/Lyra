// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:ui/design_system/widgets/lyra_toast.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/bridge/lyra_bridge.dart' show formatBridgeError;
import '../../../core/models/waveform_data.dart';
import '../../../design_system/contracts/lyra_contracts.dart';
import '../../../design_system/factory/lyra_design_system_scope.dart';
import '../../../design_system/tokens/lyra_tokens.dart';
import '../../../design_system/widgets/lyra_button.dart';
import '../../inspector/audio_inspector_drawer.dart';
import '../../../core/repositories/text_repository.dart' show TextAssetRecord;
import '../../models/audio.dart';
import '../../models/track.dart';
import '../../models/work.dart';
import '../../services/music_service.dart';
import '../../settings/services/preferences_service.dart';
import '../../settings/settings_view.dart';
import '../controllers/playback_queue_controller.dart';
import '../models/lyrics.dart';
import 'components/lyrics_tab.dart';
import 'components/media_viewport.dart';
import 'components/up_next_tab.dart';
import 'components/waveform_scrubber.dart';

/// YouTube Music-style full Now Playing view with split-view layout:
/// - Left: Media viewport (Song artwork vs Video theater surface).
/// - Right: Tabbed container (Up Next queue, Lyrics tab, and Audio Inspector tab).
class NowPlayingView extends StatefulWidget {
  final Track? track;
  final PlaybackQueueController playbackController;
  final VoidCallback onCollapse;
  final String? queueSource;
  final double? videoAspectRatio;
  final Widget? customVideoPlayer;
  final String? videoTag;
  final LyricsData? lyrics;
  final bool isExpanded;
  final MusicService? musicService;
  final PreferencesService? preferencesService;
  final ValueNotifier<int>? selectedTabNotifier;
  final int initialTabIndex;
  final ValueChanged<int>? onTabSelected;
  final void Function(Track track)? onAddToPlaylist;
  final void Function(Track track)? onInspectAudio;
  final String? albumId;
  final void Function(Track updatedTrack)? onTrackUpdated;
  final void Function(Track updatedTrack, String? albumId)?
  onTrackUpdatedForAlbum;
  final VoidCallback? onTrackArtistsUpdated;
  final ValueChanged<Set<String>>? onTrackArtistsUpdatedWithIds;
  final void Function(String newPcmHash)? onActiveAudioChanged;
  final void Function(Audio selectedAudio)? onActiveAudioSelected;
  final VoidCallback? onTagsChanged;
  final VoidCallback? onManageArtwork;
  final VoidCallback? onManageTexts;
  final VoidCallback? onAudioFamilyChanged;
  final ValueChanged<Set<String>>? onAudioFamilyPcmsChanged;
  final ValueChanged<String>? onAssetDeleted;
  final VoidCallback? onDeleteTrack;
  final void Function(Track track)? onManageTrackTags;
  final void Function(Track track)? onAssignTrackWork;
  final ValueChanged<String>? onGoToAlbum;
  final ValueChanged<String>? onGoToArtist;
  final ValueChanged<String>? onOpenWork;
  final ValueChanged<Work>? onWorkCreated;
  final int lyricsRevision;
  final int catalogRevision;

  const NowPlayingView({
    super.key,
    required this.track,
    required this.playbackController,
    required this.onCollapse,
    this.queueSource,
    this.videoAspectRatio,
    this.customVideoPlayer,
    this.videoTag,
    this.lyrics,
    this.isExpanded = true,
    this.musicService,
    this.preferencesService,
    this.selectedTabNotifier,
    this.initialTabIndex = 0,
    this.onTabSelected,
    this.onAddToPlaylist,
    this.onInspectAudio,
    this.albumId,
    this.onTrackUpdated,
    this.onTrackUpdatedForAlbum,
    this.onTrackArtistsUpdated,
    this.onTrackArtistsUpdatedWithIds,
    this.onActiveAudioChanged,
    this.onActiveAudioSelected,
    this.onTagsChanged,
    this.onManageArtwork,
    this.onManageTexts,
    this.onAudioFamilyChanged,
    this.onAudioFamilyPcmsChanged,
    this.onAssetDeleted,
    this.onDeleteTrack,
    this.onManageTrackTags,
    this.onAssignTrackWork,
    this.onGoToAlbum,
    this.onGoToArtist,
    this.onOpenWork,
    this.onWorkCreated,
    this.lyricsRevision = 0,
    this.catalogRevision = 0,
  });

  @override
  State<NowPlayingView> createState() => _NowPlayingViewState();
}

class _NowPlayingViewState extends State<NowPlayingView> {
  late final FocusNode _focusNode;
  late int _selectedTabIndex;
  bool _isFavorite = false;

  WaveformData? _waveform;
  String? _lastLoadedTrackKey;
  int? _lastLoadedPoints;
  String? _inFlightKey;
  int? _inFlightPoints;
  int _waveformCallId = 0;

  LyricsData? _loadedLyrics;
  List<TextAssetRecord> _lyricVariants = const [];
  String? _selectedLyricHash;
  String? _lastLoadedLyricsTrackId;
  String? _inFlightLyricsTrackId;
  int _lyricsCallId = 0;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode();
    _selectedTabIndex =
        widget.selectedTabNotifier?.value ?? widget.initialTabIndex;
    widget.playbackController.addListener(_onPlaybackChanged);
    widget.selectedTabNotifier?.addListener(_onTabNotifierChanged);
    widget.preferencesService?.addListener(_onPreferencesChanged);
    _loadWaveformIfNeeded();
    _loadLyricsIfNeeded();
    if (widget.isExpanded) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _focusNode.requestFocus();
        }
      });
    }
  }

  void _onPreferencesChanged() {
    if (mounted) {
      _loadWaveformIfNeeded();
      setState(() {});
    }
  }

  void _onPlaybackChanged() {
    if (mounted) {
      _loadWaveformIfNeeded();
      _loadLyricsIfNeeded();
      setState(() {});
    }
  }

  void _loadLyricsIfNeeded({bool force = false}) {
    if (widget.lyrics != null) {
      ++_lyricsCallId;
      _inFlightLyricsTrackId = null;
      return;
    }

    final track = widget.track ?? widget.playbackController.currentTrack;
    if (track == null || track.id.isEmpty) {
      ++_lyricsCallId;
      _lastLoadedLyricsTrackId = null;
      _inFlightLyricsTrackId = null;
      if (_loadedLyrics != null || _lyricVariants.isNotEmpty) {
        setState(() {
          _loadedLyrics = null;
          _lyricVariants = const [];
          _selectedLyricHash = null;
        });
      }
      return;
    }

    final trackId = track.id;
    if (!force && trackId == _lastLoadedLyricsTrackId) {
      return;
    }
    if (!force && trackId == _inFlightLyricsTrackId) {
      return;
    }

    if (trackId != _lastLoadedLyricsTrackId) {
      _loadedLyrics = null;
      _lyricVariants = const [];
      _selectedLyricHash = null;
    }

    final service = widget.musicService;
    if (service == null) {
      ++_lyricsCallId;
      _lastLoadedLyricsTrackId = trackId;
      _inFlightLyricsTrackId = null;
      if (_loadedLyrics != null) {
        setState(() {
          _loadedLyrics = null;
        });
      }
      return;
    }

    _lastLoadedLyricsTrackId = trackId;
    _inFlightLyricsTrackId = trackId;
    final callId = ++_lyricsCallId;

    _fetchLyricsAndVariants(service, trackId, callId);
  }

  static const Set<String> _lyricRoles = {
    'lyrics',
    'lyrics_translation',
    'lyrics_transliteration',
  };

  Future<void> _fetchLyricsAndVariants(
    MusicService service,
    String trackId,
    int callId,
  ) async {
    late final List<TextAssetRecord> allTexts;
    try {
      allTexts = await service.getEntityTexts(trackId);
    } catch (_) {
      if (!mounted || callId != _lyricsCallId) return;
      try {
        final lyrics = await service.getTrackLyrics(trackId);
        if (!mounted || callId != _lyricsCallId) return;
        _inFlightLyricsTrackId = null;
        setState(() {
          _lyricVariants = const [];
          _selectedLyricHash = null;
          _loadedLyrics = lyrics;
        });
      } catch (_) {
        if (!mounted || callId != _lyricsCallId) return;
        _inFlightLyricsTrackId = null;
        setState(() {
          _lyricVariants = const [];
          _selectedLyricHash = null;
          _loadedLyrics = null;
        });
      }
      return;
    }

    if (!mounted || callId != _lyricsCallId) return;
    final variants = allTexts
        .where((r) => _lyricRoles.contains(r.role ?? ''))
        .toList();
    if (variants.isEmpty) {
      _inFlightLyricsTrackId = null;
      setState(() {
        _lyricVariants = const [];
        _selectedLyricHash = null;
        _loadedLyrics = null;
      });
      return;
    }

    final chosen =
        variants.where((r) => r.textHash == _selectedLyricHash).firstOrNull ??
        variants
            .where((r) => r.role == 'lyrics' && r.format.toLowerCase() == 'lrc')
            .firstOrNull ??
        variants.where((r) => r.role == 'lyrics').firstOrNull ??
        variants.first;

    try {
      final full = await service.getText(textHash: chosen.textHash);
      if (!mounted || callId != _lyricsCallId) return;
      final raw = full.content ?? '';
      final format = chosen.format.trim().isNotEmpty
          ? chosen.format
          : full.format;
      final parsed = raw.trim().isEmpty
          ? null
          : LyricsData.parse(raw, format: format);
      _inFlightLyricsTrackId = null;
      setState(() {
        _lyricVariants = variants;
        _selectedLyricHash = chosen.textHash;
        _loadedLyrics = (parsed != null && parsed.lines.isNotEmpty)
            ? parsed
            : null;
      });
    } catch (e) {
      if (!mounted || callId != _lyricsCallId) return;
      _inFlightLyricsTrackId = null;
      setState(() {
        _lyricVariants = variants;
        _selectedLyricHash = chosen.textHash;
        _loadedLyrics = null;
      });
      LyraToaster.maybeOf(context)?.show(
        LyraToast(
          title: 'Could not load lyrics',
          message: formatBridgeError(e),
          variant: LyraToastVariant.destructive,
        ),
      );
    }
  }

  Future<void> _selectLyricVariant(TextAssetRecord variant) async {
    final service = widget.musicService;
    if (service == null || variant.textHash == _selectedLyricHash) return;
    final previousHash = _selectedLyricHash;
    final callId = ++_lyricsCallId;
    _inFlightLyricsTrackId = null;
    setState(() => _selectedLyricHash = variant.textHash);
    try {
      final full = await service.getText(textHash: variant.textHash);
      if (!mounted || callId != _lyricsCallId) return;
      final raw = full.content ?? '';
      final format = variant.format.trim().isNotEmpty
          ? variant.format
          : full.format;
      final parsed = raw.trim().isEmpty
          ? null
          : LyricsData.parse(raw, format: format);
      setState(() {
        _loadedLyrics = (parsed != null && parsed.lines.isNotEmpty)
            ? parsed
            : null;
      });
    } catch (e) {
      if (!mounted || callId != _lyricsCallId) return;
      setState(() => _selectedLyricHash = previousHash);
      LyraToaster.maybeOf(context)?.show(
        LyraToast(
          title: 'Could not load lyrics variant',
          message: formatBridgeError(e),
          variant: LyraToastVariant.destructive,
        ),
      );
    }
  }

  void _loadWaveformIfNeeded() {
    final showWaveform =
        widget.preferencesService?.showNowPlayingWaveform ?? true;
    if (!showWaveform) {
      ++_waveformCallId;
      _lastLoadedTrackKey = null;
      _lastLoadedPoints = null;
      _inFlightKey = null;
      _inFlightPoints = null;
      if (_waveform != null) {
        setState(() {
          _waveform = null;
        });
      }
      return;
    }

    final track = widget.track ?? widget.playbackController.currentTrack;
    if (track == null) {
      ++_waveformCallId;
      _lastLoadedTrackKey = null;
      _lastLoadedPoints = null;
      _inFlightKey = null;
      _inFlightPoints = null;
      if (_waveform != null) {
        setState(() {
          _waveform = null;
        });
      }
      return;
    }

    final key = track.pcmHash.isNotEmpty ? track.pcmHash : track.id;
    if (key.isEmpty) {
      ++_waveformCallId;
      _lastLoadedTrackKey = null;
      _lastLoadedPoints = null;
      _inFlightKey = null;
      _inFlightPoints = null;
      if (_waveform != null) {
        setState(() {
          _waveform = null;
        });
      }
      return;
    }

    final points = widget.preferencesService?.nowPlayingWaveformPoints ?? 140;
    if (key == _lastLoadedTrackKey &&
        _lastLoadedPoints == points &&
        _waveform != null) {
      return;
    }

    if (key == _inFlightKey && _inFlightPoints == points) {
      return;
    }

    if (key != _lastLoadedTrackKey) {
      _waveform = null;
    }

    _lastLoadedTrackKey = key;
    _lastLoadedPoints = points;
    _inFlightKey = key;
    _inFlightPoints = points;

    final service = widget.musicService;
    if (service == null) {
      _inFlightKey = null;
      _inFlightPoints = null;
      setState(() {
        _waveform = null;
        _lastLoadedPoints = null;
      });
      return;
    }

    final callId = ++_waveformCallId;
    service
        .getWaveform(key, points: points)
        .then((wf) {
          if (!mounted || callId != _waveformCallId) return;
          _inFlightKey = null;
          _inFlightPoints = null;
          setState(() {
            _waveform = wf;
          });
        })
        .catchError((_) {
          if (!mounted || callId != _waveformCallId) return;
          _inFlightKey = null;
          _inFlightPoints = null;
          setState(() {
            _waveform = null;
            _lastLoadedPoints = null;
          });
        });
  }

  void _onTabNotifierChanged() {
    if (mounted && widget.selectedTabNotifier != null) {
      if (_selectedTabIndex != widget.selectedTabNotifier!.value) {
        setState(() {
          _selectedTabIndex = widget.selectedTabNotifier!.value;
        });
      }
    }
  }

  void _setTabIndex(int index) {
    if (_selectedTabIndex != index) {
      setState(() => _selectedTabIndex = index);
      if (widget.selectedTabNotifier != null &&
          widget.selectedTabNotifier!.value != index) {
        widget.selectedTabNotifier!.value = index;
      }
      widget.onTabSelected?.call(index);
    }
  }

  @override
  void didUpdateWidget(covariant NowPlayingView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playbackController != widget.playbackController) {
      oldWidget.playbackController.removeListener(_onPlaybackChanged);
      widget.playbackController.addListener(_onPlaybackChanged);
    }
    if (oldWidget.preferencesService != widget.preferencesService) {
      oldWidget.preferencesService?.removeListener(_onPreferencesChanged);
      widget.preferencesService?.addListener(_onPreferencesChanged);
      _loadWaveformIfNeeded();
    }
    if (oldWidget.track != widget.track ||
        oldWidget.playbackController != widget.playbackController ||
        oldWidget.musicService != widget.musicService ||
        oldWidget.lyrics != widget.lyrics ||
        oldWidget.lyricsRevision != widget.lyricsRevision) {
      if (oldWidget.lyricsRevision == widget.lyricsRevision ||
          oldWidget.track != widget.track ||
          oldWidget.musicService != widget.musicService) {
        _loadWaveformIfNeeded();
      }
      _loadLyricsIfNeeded(
        force:
            oldWidget.musicService != widget.musicService ||
            oldWidget.lyricsRevision != widget.lyricsRevision ||
            (oldWidget.lyrics != null && widget.lyrics == null),
      );
    }
    if (oldWidget.selectedTabNotifier != widget.selectedTabNotifier) {
      oldWidget.selectedTabNotifier?.removeListener(_onTabNotifierChanged);
      widget.selectedTabNotifier?.addListener(_onTabNotifierChanged);
      if (widget.selectedTabNotifier != null) {
        _selectedTabIndex = widget.selectedTabNotifier!.value;
      }
    }
    if (!oldWidget.isExpanded && widget.isExpanded) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _focusNode.requestFocus();
        }
      });
    } else if (oldWidget.isExpanded && !widget.isExpanded) {
      _focusNode.unfocus();
    }
  }

  @override
  void dispose() {
    widget.preferencesService?.removeListener(_onPreferencesChanged);
    widget.selectedTabNotifier?.removeListener(_onTabNotifierChanged);
    widget.playbackController.removeListener(_onPlaybackChanged);
    _focusNode.dispose();
    super.dispose();
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      widget.onCollapse();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;

    return RepaintBoundary(
      child: Focus(
        focusNode: _focusNode,
        canRequestFocus: widget.isExpanded,
        onKeyEvent: _handleKeyEvent,
        child: Container(
          color: tokens.background,
          child: SafeArea(
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Split-View Body (Left: Media Viewport, Right: Up Next & Lyrics)
                Positioned.fill(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final isStacked = constraints.maxWidth < 780;

                      if (isStacked) {
                        // Narrow screen vertical stacked fallback
                        return Column(
                          key: const ValueKey('now_playing_split_column'),
                          children: [
                            Expanded(
                              flex: 2,
                              child: _buildLeftMediaPane(tokens),
                            ),
                            Container(height: 1.0, color: tokens.border),
                            Expanded(
                              flex: 1,
                              child: _buildRightTabContainer(tokens),
                            ),
                          ],
                        );
                      }

                      // Wide screen desktop split-view
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Left Pane: Media Viewport & Waveform Scrubber
                          Expanded(flex: 2, child: _buildLeftMediaPane(tokens)),

                          // Vertical Divider
                          Container(width: 1.0, color: tokens.border),

                          // Right Pane: Tabbed Container (Up Next / Lyrics)
                          Expanded(
                            flex: 1,
                            child: _buildRightTabContainer(tokens),
                          ),
                        ],
                      );
                    },
                  ),
                ),

                // Floating Collapse Button (Top-Left)
                Positioned(
                  top: LyraSpacing.md,
                  left: LyraSpacing.md,
                  child: LyraButton.ghost(
                    size: LyraButtonSize.sm,
                    onPressed: widget.onCollapse,
                    leading: Icon(
                      LucideIcons.chevronDown,
                      size: 20.0,
                      color: tokens.text,
                    ),
                    child: Text(
                      'Collapse',
                      style: LyraTypography.small(
                        tokens,
                      ).copyWith(fontWeight: FontWeight.w500),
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

  Widget _buildLeftMediaPane(LyraThemeTokens tokens) {
    final showWaveform =
        widget.preferencesService?.showNowPlayingWaveform ?? true;

    return Column(
      children: [
        Expanded(
          child: MediaViewport(
            track: widget.track,
            playbackController: widget.playbackController,
            musicService: widget.musicService,
            isFavorite: _isFavorite,
            onToggleFavorite: () {
              setState(() => _isFavorite = !_isFavorite);
            },
            videoAspectRatio: widget.videoAspectRatio,
            customVideoPlayer: widget.customVideoPlayer,
            videoTag: widget.videoTag,
          ),
        ),
        if (showWaveform)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              LyraSpacing.lg,
              0,
              LyraSpacing.lg,
              LyraSpacing.md,
            ),
            child: _buildWaveformScrubber(tokens),
          ),
      ],
    );
  }

  Widget _buildWaveformScrubber(LyraThemeTokens tokens) {
    final pts = widget.preferencesService?.nowPlayingWaveformPoints ?? 140;
    final pct = pointsToDensityPercent(pts, WaveformTarget.nowPlaying);
    final desiredSpacing = densityToBarSpacing(pct);

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: LyraSpacing.md,
        vertical: LyraSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: LyraRadius.lgRadius,
        border: Border.all(color: tokens.border, width: 1.0),
      ),
      child: WaveformScrubber(
        waveform: _waveform,
        desiredBarSpacing: desiredSpacing,
        playbackController: widget.playbackController,
        height: 56.0,
        enablePulseAnimation:
            widget.preferencesService?.nowPlayingWaveformPulseAnimation ?? true,
        enableHoverTimeGuide:
            widget.preferencesService?.nowPlayingWaveformHoverTimeGuide ?? true,
      ),
    );
  }

  Widget _buildRightTabContainer(LyraThemeTokens tokens) {
    final effectiveLyrics = widget.lyrics ?? _loadedLyrics;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Tabs Header (Up Next vs Lyrics vs Inspector)
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: LyraSpacing.md,
            vertical: LyraSpacing.sm,
          ),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: tokens.border, width: 1.0),
            ),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _buildTabHeaderButton(
                  index: 0,
                  label: 'Up Next',
                  icon: LucideIcons.listMusic,
                  tokens: tokens,
                ),
                const SizedBox(width: LyraSpacing.sm),
                _buildTabHeaderButton(
                  index: 1,
                  label: 'Lyrics',
                  icon: LucideIcons.quote,
                  tokens: tokens,
                ),
                const SizedBox(width: LyraSpacing.sm),
                _buildTabHeaderButton(
                  index: 2,
                  label: 'Details',
                  icon: LucideIcons.fileSearch,
                  tokens: tokens,
                ),
              ],
            ),
          ),
        ),

        // Tab Content
        Expanded(
          child: AnimatedSwitcher(
            duration:
                (LyraDesignSystemScope.maybeOf(context)?.performance ??
                        const LyraPerformanceConfig.high())
                    .duration(
                      const Duration(milliseconds: 200),
                      systemDisableAnimations:
                          MediaQuery.maybeDisableAnimationsOf(context) ?? false,
                    ),
            layoutBuilder: (currentChild, previousChildren) => Stack(
              fit: StackFit.expand,
              alignment: Alignment.topCenter,
              children: [...previousChildren, ?currentChild],
            ),
            transitionBuilder: (child, animation) => FadeTransition(
              key: ValueKey<Key?>(child.key),
              opacity: animation,
              child: child,
            ),
            child: _selectedTabIndex == 0
                ? SizedBox.expand(
                    key: const ValueKey('up_next_tab'),
                    child: UpNextTab(
                      playbackController: widget.playbackController,
                      musicService: widget.musicService,
                      preferencesService: widget.preferencesService,
                      queueSource: widget.queueSource,
                      onAddToPlaylist: widget.onAddToPlaylist,
                      onInspectAudio: widget.onInspectAudio,
                      onManageTrackTags: widget.onManageTrackTags,
                      onAssignTrackWork: widget.onAssignTrackWork,
                      onGoToAlbum: widget.onGoToAlbum,
                      onGoToArtist: widget.onGoToArtist,
                    ),
                  )
                : _selectedTabIndex == 1
                ? SizedBox.expand(
                    key: const ValueKey('lyrics_tab'),
                    child: LyricsTab(
                      lyrics: effectiveLyrics,
                      playbackController: widget.playbackController,
                      variants: widget.lyrics == null
                          ? _lyricVariants
                          : const [],
                      selectedTextHash: _selectedLyricHash,
                      onSelectVariant: _selectLyricVariant,
                      onReloadLyrics: widget.lyrics == null
                          ? () => _loadLyricsIfNeeded(force: true)
                          : null,
                    ),
                  )
                : SizedBox.expand(
                    key: const ValueKey('inspector_tab'),
                    child: AudioInspectorContent(
                      track: widget.track,
                      albumId: widget.albumId,
                      musicService: widget.musicService,
                      playbackController: widget.playbackController,
                      preferencesService: widget.preferencesService,
                      onTrackUpdated: widget.onTrackUpdatedForAlbum != null
                          ? null
                          : widget.onTrackUpdated,
                      onTrackUpdatedForAlbum: widget.onTrackUpdatedForAlbum,
                      onTrackArtistsUpdated: widget.onTrackArtistsUpdated,
                      onTrackArtistsUpdatedWithIds:
                          widget.onTrackArtistsUpdatedWithIds,
                      onOpenWork: widget.onOpenWork,
                      onWorkCreated: widget.onWorkCreated,
                      onActiveAudioChanged: widget.onActiveAudioChanged,
                      onActiveAudioSelected: widget.onActiveAudioSelected,
                      onTagsChanged: widget.onTagsChanged,
                      onManageArtwork: widget.onManageArtwork,
                      onManageTexts: widget.onManageTexts,
                      onAudioFamilyChanged: widget.onAudioFamilyChanged,
                      onAudioFamilyPcmsChanged: widget.onAudioFamilyPcmsChanged,
                      onAssetDeleted: widget.onAssetDeleted,
                      onDeleteTrack: widget.onDeleteTrack,
                      catalogRevision: widget.catalogRevision,
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildTabHeaderButton({
    required int index,
    required String label,
    required IconData icon,
    required LyraThemeTokens tokens,
  }) {
    final isSelected = _selectedTabIndex == index;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _setTabIndex(index),
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: LyraSpacing.sm,
            vertical: 6.0,
          ),
          decoration: BoxDecoration(
            color: tokens.itemBackground(isSelected: isSelected),
            borderRadius: LyraRadius.mdRadius,
            border: isSelected
                ? Border.all(color: tokens.border, width: 1.0)
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 15.0,
                color: isSelected ? tokens.text : tokens.textMuted,
              ),
              const SizedBox(width: 6.0),
              Text(
                label,
                style: LyraTypography.small(tokens).copyWith(
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                  color: isSelected ? tokens.text : tokens.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
