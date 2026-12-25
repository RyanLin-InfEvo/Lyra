// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_badge.dart';
import '../../widgets/lyra_local_image.dart';
import '../common/entity_context_menu.dart';
import '../models/artist.dart';
import '../services/music_service.dart';
import 'artist_column.dart';
import 'artist_split_pane.dart' show buildArtistContextMenuItems;

/// Interactive row in the Artists list and split-pane tables.
class ArtistListRow extends StatefulWidget {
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
  final VoidCallback? onSplitArtist;
  final VoidCallback? onDelete;
  final LyraThemeTokens tokens;

  const ArtistListRow({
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
    this.onSplitArtist,
    this.onDelete,
    required this.tokens,
  });

  @override
  State<ArtistListRow> createState() => _ArtistListRowState();
}

class _ArtistListRowState extends State<ArtistListRow> {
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
          onSplitArtist: widget.onSplitArtist,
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
