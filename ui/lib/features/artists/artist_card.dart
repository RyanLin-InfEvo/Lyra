// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_tooltip.dart';
import '../../widgets/lyra_local_image.dart';
import '../common/entity_context_menu.dart';
import '../models/artist.dart';
import '../services/music_service.dart';
import 'artist_split_pane.dart' show buildArtistContextMenuItems;

/// Spotify-inspired frameless circular portrait card calibrated to Lyra's
/// semantic theme tokens and Apple HIG quiet defaults.
class ArtistCard extends StatefulWidget {
  final Artist artist;
  final MusicService? musicService;
  final VoidCallback onTap;
  final VoidCallback? onPlay;
  final VoidCallback? onPlayNext;
  final VoidCallback? onAddToQueue;
  final VoidCallback? onManageTags;
  final VoidCallback? onManageArtwork;
  final VoidCallback? onRename;
  final VoidCallback? onSplitArtist;
  final VoidCallback? onDelete;
  final LyraThemeTokens tokens;
  final bool isSelected;

  const ArtistCard({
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
    this.onSplitArtist,
    this.onDelete,
    required this.tokens,
    this.isSelected = false,
  });

  @override
  State<ArtistCard> createState() => _ArtistCardState();
}

class _ArtistCardState extends State<ArtistCard> {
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
          onSplitArtist: widget.onSplitArtist,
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
