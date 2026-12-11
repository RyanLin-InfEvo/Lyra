// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math';
import 'package:flutter/widgets.dart' hide RepeatMode;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../../design_system/factory/lyra_design_system_scope.dart';
import '../../../../design_system/tokens/lyra_tokens.dart';
import '../../../../widgets/lyra_local_image.dart';
import '../../../models/track.dart';
import '../../../services/music_service.dart';
import '../../controllers/playback_queue_controller.dart';

/// Large album artwork presentation card with metadata and secondary playback controls.
class SongArtworkCard extends StatelessWidget {
  final Track? track;
  final PlaybackQueueController? playbackController;
  final MusicService? musicService;
  final bool isFavorite;
  final VoidCallback? onToggleFavorite;

  const SongArtworkCard({
    super.key,
    required this.track,
    this.playbackController,
    this.musicService,
    this.isFavorite = false,
    this.onToggleFavorite,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final activeTrack = track;
    final service = musicService;

    final canToggle = playbackController != null && activeTrack != null;

    return RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final perf =
              LyraDesignSystemScope.maybeOf(context)?.performance ??
              const LyraPerformanceConfig.high();
          final cardShadows = perf.shadows(const [
            BoxShadow(
              color: Color(0x33000000),
              blurRadius: 24.0,
              offset: Offset(0, 10.0),
              spreadRadius: -2.0,
            ),
          ]);
          final artSize =
              min(constraints.maxWidth, constraints.maxHeight) * 0.8;

          final card = Container(
            width: artSize,
            height: artSize,
            decoration: BoxDecoration(
              borderRadius: LyraRadius.xlRadius,
              border: Border.all(color: tokens.border, width: 1.0),
              boxShadow: cardShadows.isEmpty ? null : cardShadows,
            ),
            child: ClipRRect(
              borderRadius: LyraRadius.xlRadius,
              child: ColoredBox(
                color: tokens.secondary,
                child: LyraCoverImage(
                  entityKey: activeTrack != null && activeTrack.id.isNotEmpty
                      ? 'track:${activeTrack.id}:${activeTrack.albumTitle ?? ''}'
                      : null,
                  loader:
                      service != null &&
                          activeTrack != null &&
                          activeTrack.id.isNotEmpty
                      ? () => service.getTrackCover(activeTrack.id)
                      : null,
                  revisionListenable: service?.coverRevision,
                  width: artSize,
                  height: artSize,
                  fallback: Center(
                    child: Icon(
                      LucideIcons.disc,
                      size: artSize * 0.35,
                      color: tokens.textMuted,
                    ),
                  ),
                ),
              ),
            ),
          );

          if (!canToggle) {
            return Center(child: card);
          }

          return Center(
            child: ListenableBuilder(
              listenable: playbackController!,
              builder: (context, child) {
                return Semantics(
                  button: true,
                  label: playbackController!.isPlaying ? 'Pause' : 'Play',
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: playbackController!.togglePlay,
                      child: child,
                    ),
                  ),
                );
              },
              child: card,
            ),
          );
        },
      ),
    );
  }
}
