// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../../design_system/factory/lyra_design_system_scope.dart';
import '../../../../design_system/tokens/lyra_tokens.dart';
import '../../../models/track.dart';
import '../../../services/music_service.dart';
import '../../controllers/playback_queue_controller.dart';
import 'song_artwork_card.dart';
import 'video_surface_card.dart';

/// Available display viewport presentation modes.
enum MediaViewportMode {
  /// Standard high-resolution audio cover art view.
  song,

  /// Theater MV video or visualizer surface view across adaptive aspect ratios.
  video,
}

/// Responsive media viewport with top segmented capsule toggle between Song and Video modes.
class MediaViewport extends StatefulWidget {
  final Track? track;
  final PlaybackQueueController playbackController;
  final MusicService? musicService;
  final MediaViewportMode initialMode;
  final bool isFavorite;
  final VoidCallback? onToggleFavorite;
  final ValueChanged<MediaViewportMode>? onModeChanged;
  final double? videoAspectRatio;
  final Widget? customVideoPlayer;
  final String? videoTag;

  const MediaViewport({
    super.key,
    required this.track,
    required this.playbackController,
    this.musicService,
    this.initialMode = MediaViewportMode.song,
    this.isFavorite = false,
    this.onToggleFavorite,
    this.onModeChanged,
    this.videoAspectRatio,
    this.customVideoPlayer,
    this.videoTag,
  });

  @override
  State<MediaViewport> createState() => _MediaViewportState();
}

class _MediaViewportState extends State<MediaViewport> {
  late MediaViewportMode _currentMode;
  bool _pendingSongRevocationCallback = false;

  bool get _hasVideoPlayer => widget.customVideoPlayer != null;

  MediaViewportMode get _effectiveMode =>
      _hasVideoPlayer ? _currentMode : MediaViewportMode.song;

  @override
  void initState() {
    super.initState();
    _currentMode = _hasVideoPlayer ? widget.initialMode : MediaViewportMode.song;
  }

  void _scheduleSongRevocationCallback() {
    if (_pendingSongRevocationCallback) return;
    _pendingSongRevocationCallback = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_pendingSongRevocationCallback) return;
      _pendingSongRevocationCallback = false;
      if (!mounted) return;
      if (_effectiveMode != MediaViewportMode.song) return;
      widget.onModeChanged?.call(MediaViewportMode.song);
    });
  }

  @override
  void didUpdateWidget(covariant MediaViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_hasVideoPlayer && _currentMode != MediaViewportMode.song) {
      _currentMode = MediaViewportMode.song;
      _scheduleSongRevocationCallback();
    }
  }

  void _switchMode(MediaViewportMode mode) {
    if (!_hasVideoPlayer && mode == MediaViewportMode.video) return;
    if (_currentMode == mode) return;
    if (mode == MediaViewportMode.song) {
      _pendingSongRevocationCallback = false;
    }
    setState(() {
      _currentMode = mode;
    });
    widget.onModeChanged?.call(mode);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final hasVideoPlayer = _hasVideoPlayer;
    final effectiveMode = _effectiveMode;

    return Column(
      children: [
        const SizedBox(height: LyraSpacing.sm),

        // Top Pill/Capsule Segmented Toggle (shown only when a video player is supplied)
        if (hasVideoPlayer)
          DecoratedBox(
            decoration: BoxDecoration(
              color: tokens.isDark
                  ? LyraColors.charcoal950
                  : LyraColors.zinc100,
              borderRadius: LyraRadius.fullRadius,
              border: Border.all(color: tokens.border, width: 1.0),
            ),
            child: Padding(
              padding: const EdgeInsets.all(2.0),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _ViewportModeSegment(
                    label: 'Song',
                    icon: LucideIcons.music,
                    isSelected: effectiveMode == MediaViewportMode.song,
                    tokens: tokens,
                    onTap: () => _switchMode(MediaViewportMode.song),
                  ),
                  const SizedBox(width: 2.0),
                  _ViewportModeSegment(
                    label: 'Video',
                    icon: LucideIcons.video,
                    isSelected: effectiveMode == MediaViewportMode.video,
                    tokens: tokens,
                    onTap: () => _switchMode(MediaViewportMode.video),
                  ),
                ],
              ),
            ),
          ),

        const SizedBox(height: LyraSpacing.sm),

        // Switchable Viewport Body
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 240),
            layoutBuilder: (currentChild, previousChildren) => Stack(
              alignment: Alignment.center,
              children: [...previousChildren, ?currentChild],
            ),
            transitionBuilder: (child, animation) => FadeTransition(
              key: ValueKey<Key?>(child.key),
              opacity: animation,
              child: child,
            ),
            child: effectiveMode == MediaViewportMode.song
                ? SongArtworkCard(
                    key: const ValueKey('song_artwork_mode'),
                    track: widget.track,
                    playbackController: widget.playbackController,
                    musicService: widget.musicService,
                    isFavorite: widget.isFavorite,
                    onToggleFavorite: widget.onToggleFavorite,
                  )
                : VideoSurfaceCard(
                    key: const ValueKey('video_surface_mode'),
                    track: widget.track,
                    playbackController: widget.playbackController,
                    customVideoPlayer: widget.customVideoPlayer,
                    aspectRatio: widget.videoAspectRatio,
                    videoTag: widget.videoTag,
                  ),
          ),
        ),
      ],
    );
  }
}

class _ViewportModeSegment extends StatefulWidget {
  final String label;
  final IconData icon;
  final bool isSelected;
  final LyraThemeTokens tokens;
  final VoidCallback onTap;

  const _ViewportModeSegment({
    required this.label,
    required this.icon,
    required this.isSelected,
    required this.tokens,
    required this.onTap,
  });

  @override
  State<_ViewportModeSegment> createState() => _ViewportModeSegmentState();
}

class _ViewportModeSegmentState extends State<_ViewportModeSegment> {
  late final FocusNode _focusNode;
  bool _isHovered = false;
  bool _isFocused = false;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode(debugLabel: widget.label);
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final bgColor = widget.isSelected
        ? (tokens.isDark ? LyraColors.charcoal750 : const Color(0xFFFFFFFF))
        : (_isHovered
              ? (tokens.isDark
                    ? LyraColors.charcoal850
                    : LyraColors.zinc200.withValues(alpha: 0.6))
              : (tokens.isDark
                    ? LyraColors.charcoal950.withValues(alpha: 0.0)
                    : const Color(0x00FFFFFF)));
    final borderColor = _isFocused
        ? tokens.ring
        : (widget.isSelected
              ? (tokens.isDark ? LyraColors.charcoal700 : tokens.border)
              : const Color(0x00000000));
    final fgColor = widget.isSelected || _isHovered || _isFocused
        ? tokens.text
        : tokens.textMuted;

    return Semantics(
      button: true,
      selected: widget.isSelected,
      label: widget.label,
      onTap: widget.onTap,
      child: FocusableActionDetector(
        focusNode: _focusNode,
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (hovered) {
          if (_isHovered != hovered) {
            setState(() => _isHovered = hovered);
          }
        },
        onShowFocusHighlight: (focused) {
          if (_isFocused != focused) {
            setState(() => _isFocused = focused);
          }
        },
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onTap();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            padding: const EdgeInsets.symmetric(
              horizontal: LyraSpacing.md,
              vertical: 6.0,
            ),
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: LyraRadius.fullRadius,
              border: Border.all(
                color: borderColor,
                width: _isFocused ? 1.5 : 1.0,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(widget.icon, size: 14.0, color: fgColor),
                const SizedBox(width: 6.0),
                Text(
                  widget.label,
                  style: LyraTypography.small(tokens).copyWith(
                    fontWeight: widget.isSelected
                        ? FontWeight.w600
                        : FontWeight.normal,
                    color: fgColor,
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
