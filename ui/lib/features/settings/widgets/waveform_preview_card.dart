// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../../core/models/waveform_data.dart';
import '../../../design_system/tokens/lyra_tokens.dart';
import '../../player/views/components/waveform_scrubber.dart';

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

/// Waveform settings target view.
enum WaveformTarget { nowPlaying, inspector }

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
