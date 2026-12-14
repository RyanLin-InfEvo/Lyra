// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../../design_system/factory/lyra_design_system_scope.dart';
import '../../../../design_system/tokens/lyra_tokens.dart';
import '../../../../design_system/widgets/lyra_badge.dart';
import '../../../../design_system/widgets/lyra_tooltip.dart';
import '../../../models/track.dart';
import '../../controllers/playback_queue_controller.dart';

/// Adaptive theater presentation card for music video playback, YouTube Music preview,
/// and custom video streams across various aspect ratios (e.g., 16:9, 4:3, 21:9, 9:16).
class VideoSurfaceCard extends StatelessWidget {
  static const double _defaultAspectRatio = 16 / 9;

  final Track? track;
  final PlaybackQueueController playbackController;
  final Widget? customVideoPlayer;

  /// Target aspect ratio of the video surface (e.g., 16/9, 4/3, 21/9, 9/16).
  ///
  /// Only finite values greater than zero are applied; null, zero, negative,
  /// NaN, or infinite values fall back to `16 / 9`.
  final double? aspectRatio;

  /// Optional explicit quality or source badge tag supplied by the video player.
  ///
  /// Trimmed before display. On the null-player fallback surface, falls back to
  /// `'YouTube Music'` when the track carries a non-empty `ytmId`, or
  /// `'Video unavailable'` otherwise.
  final String? videoTag;

  const VideoSurfaceCard({
    super.key,
    required this.track,
    required this.playbackController,
    this.customVideoPlayer,
    this.aspectRatio,
    this.videoTag,
  });

  double get _effectiveAspectRatio {
    final ratio = aspectRatio;
    if (ratio == null || !ratio.isFinite || ratio <= 0) {
      return _defaultAspectRatio;
    }
    return ratio;
  }

  String? get _trimmedVideoTag {
    final trimmed = videoTag?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }
    return trimmed;
  }

  String? get _trimmedYtmId {
    final trimmed = track?.ytmId?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }
    return trimmed;
  }

  String? _resolveTag({required String? explicitTag, required bool hasYtm}) {
    if (customVideoPlayer != null) {
      return explicitTag;
    }
    return explicitTag ?? (hasYtm ? 'YouTube Music' : 'Video unavailable');
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final perf =
        LyraDesignSystemScope.maybeOf(context)?.performance ??
        const LyraPerformanceConfig.high();
    final activeTrack = track;
    final player = customVideoPlayer;
    final ytmId = _trimmedYtmId;
    final hasYtm = ytmId != null;
    final resolvedTag = _resolveTag(
      explicitTag: _trimmedVideoTag,
      hasYtm: hasYtm,
    );
    final canTogglePlayback = activeTrack != null;

    return RepaintBoundary(
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: LyraSpacing.lg,
            vertical: LyraSpacing.md,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Flexible Theater Viewport Container with responsive max constraints
              ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 620.0,
                  maxHeight: 460.0,
                ),
                child: AspectRatio(
                  aspectRatio: _effectiveAspectRatio,
                  child: Container(
                    decoration: BoxDecoration(
                      color: tokens.isDark
                          ? LyraColors.zinc950
                          : const Color(0xFF0F0F12),
                      borderRadius: LyraRadius.xlRadius,
                      border: Border.all(color: tokens.border, width: 1.0),
                      boxShadow: perf.shadows(const [
                        BoxShadow(
                          color: Color(0x40000000),
                          blurRadius: 24.0,
                          offset: Offset(0, 10.0),
                          spreadRadius: -2.0,
                        ),
                      ]),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: player != null
                        ? SizedBox.expand(child: player)
                        : Stack(
                            fit: StackFit.expand,
                            children: [
                              // Backdrop Ambient Gradient
                              Container(
                                decoration: const BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: [
                                      Color(0xFF23232A),
                                      Color(0xFF141418),
                                      Color(0xFF09090B),
                                    ],
                                  ),
                                ),
                              ),

                              // Video Surface Decorative Watermark
                              Center(
                                child: Icon(
                                  LucideIcons.video,
                                  size: 72.0,
                                  color: tokens.textMuted.withValues(
                                    alpha: 0.15,
                                  ),
                                ),
                              ),

                              // Center Play / Pause Interactive Transport Overlay
                              Center(
                                child: ListenableBuilder(
                                  listenable: playbackController,
                                  builder: (context, _) {
                                    final isPlaying =
                                        canTogglePlayback &&
                                        playbackController.isPlaying;
                                    final actionLabel = canTogglePlayback
                                        ? (isPlaying ? 'Pause' : 'Play')
                                        : 'No track selected';
                                    final onTap = canTogglePlayback
                                        ? playbackController.togglePlay
                                        : null;

                                    return Semantics(
                                      button: true,
                                      enabled: canTogglePlayback,
                                      label: actionLabel,
                                      onTap: onTap,
                                      child: LyraTooltip(
                                        message: actionLabel,
                                        child: MouseRegion(
                                          cursor: canTogglePlayback
                                              ? SystemMouseCursors.click
                                              : SystemMouseCursors.basic,
                                          child: GestureDetector(
                                            behavior: HitTestBehavior.opaque,
                                            onTap: onTap,
                                            child: Opacity(
                                              opacity: canTogglePlayback
                                                  ? 1.0
                                                  : 0.45,
                                              child: Container(
                                                width: 56.0,
                                                height: 56.0,
                                                decoration: BoxDecoration(
                                                  shape: BoxShape.circle,
                                                  color: LyraColors.softWhite,
                                                  boxShadow: perf.shadows(
                                                    const [
                                                      BoxShadow(
                                                        color: Color(
                                                          0x4D000000,
                                                        ),
                                                        blurRadius: 16.0,
                                                        offset: Offset(0, 4.0),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                child: Center(
                                                  child: Icon(
                                                    isPlaying
                                                        ? LucideIcons.pause
                                                        : LucideIcons.play,
                                                    size: 24.0,
                                                    color:
                                                        LyraColors.charcoal950,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),

                              // Bottom Gradient Scrim Overlay with Video Metadata
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 0,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: LyraSpacing.lg,
                                    vertical: LyraSpacing.md,
                                  ),
                                  decoration: const BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.bottomCenter,
                                      end: Alignment.topCenter,
                                      colors: [
                                        Color(0xE609090B),
                                        Color(0x9909090B),
                                        Color(0x0009090B),
                                      ],
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Expanded(
                                        flex: 3,
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              activeTrack?.displayTitle ??
                                                  'No track selected',
                                              style: const TextStyle(
                                                fontSize: 14.0,
                                                fontWeight: FontWeight.w600,
                                                color: Color(0xFFFAFAFA),
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            const SizedBox(height: 2.0),
                                            Text(
                                              activeTrack != null &&
                                                      activeTrack
                                                          .artist
                                                          .isNotEmpty
                                                  ? activeTrack.artist
                                                  : 'Unknown Artist',
                                              style: const TextStyle(
                                                fontSize: 12.0,
                                                color: Color(0xFFA1A1AA),
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: LyraSpacing.sm),
                                      Flexible(
                                        flex: 2,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6.0,
                                            vertical: 2.0,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color(0x33FFFFFF),
                                            borderRadius: LyraRadius.smRadius,
                                          ),
                                          child: Text(
                                            resolvedTag ?? 'Video unavailable',
                                            style: const TextStyle(
                                              fontSize: 10.0,
                                              fontWeight: FontWeight.bold,
                                              color: Color(0xFFFAFAFA),
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            softWrap: false,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
              ),

              if (player == null) ...[
                const SizedBox(height: LyraSpacing.lg),

                // Sub-Theater Source & Extensibility Information
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620.0),
                  child: Container(
                    padding: const EdgeInsets.all(LyraSpacing.md),
                    decoration: BoxDecoration(
                      color: tokens.secondary.withValues(alpha: 0.5),
                      borderRadius: LyraRadius.mdRadius,
                      border: Border.all(color: tokens.border, width: 1.0),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          hasYtm ? LucideIcons.tv : LucideIcons.info,
                          size: 18.0,
                          color: tokens.textMuted,
                        ),
                        const SizedBox(width: LyraSpacing.sm),
                        Expanded(
                          child: Text(
                            ytmId != null
                                ? 'Video playback unavailable. YouTube Music ID: $ytmId'
                                : 'No video player is configured for this track.',
                            style: LyraTypography.small(
                              tokens,
                            ).copyWith(color: tokens.textMuted),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ] else if (resolvedTag != null || ytmId != null) ...[
                const SizedBox(height: LyraSpacing.md),

                // Sub-Theater Active Stream Metadata Row
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620.0),
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: LyraSpacing.sm,
                    runSpacing: LyraSpacing.xs,
                    children: [
                      if (resolvedTag != null)
                        LyraBadge.secondary(
                          padding: const EdgeInsets.symmetric(
                            horizontal: LyraSpacing.sm,
                            vertical: 2.0,
                          ),
                          child: Text(
                            resolvedTag,
                            style: LyraTypography.small(tokens).copyWith(
                              fontSize: 11.0,
                              fontWeight: FontWeight.w600,
                              color: tokens.secondaryForeground,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            softWrap: false,
                          ),
                        ),
                      if (ytmId != null)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: LyraSpacing.sm,
                            vertical: 2.0,
                          ),
                          decoration: BoxDecoration(
                            color: tokens.secondary.withValues(alpha: 0.5),
                            borderRadius: LyraRadius.fullRadius,
                            border: Border.all(
                              color: tokens.border,
                              width: 1.0,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                LucideIcons.tv,
                                size: 12.0,
                                color: tokens.textMuted,
                              ),
                              const SizedBox(width: LyraSpacing.xs),
                              Flexible(
                                child: Text(
                                  'YouTube Music: $ytmId',
                                  style: LyraTypography.small(tokens).copyWith(
                                    fontSize: 11.0,
                                    color: tokens.textMuted,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  softWrap: false,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
