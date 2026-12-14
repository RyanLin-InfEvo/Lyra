// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart' show Scrollbar;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../design_system/contracts/lyra_contracts.dart';
import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/widgets/lyra_button.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../widgets/lyra_local_image.dart';
import '../common/collection_detail_view.dart';
import '../common/context_menu_coordinator.dart';
import '../common/entity_context_menu.dart';
import '../models/album.dart';
import '../models/artist.dart';
import '../models/image_asset.dart';
import '../models/track.dart';
import '../player/controllers/playback_queue_controller.dart';
import '../services/music_service.dart';
import '../settings/services/preferences_service.dart';
import '../tracks/tracks_view.dart';

/// Detailed view for a single artist, showing metadata, a horizontal album
/// shelf, and all tracks performed by the artist.
class ArtistDetailView extends StatefulWidget {
  final Artist artist;
  final List<Album> albums;
  final List<Track> tracks;
  final MusicService? musicService;
  final VoidCallback onBack;
  final ValueChanged<Album>? onAlbumSelected;
  final ValueChanged<Album>? onPlayNextAlbum;
  final ValueChanged<Album>? onAddToQueueAlbum;
  final ValueChanged<Album>? onManageAlbumTags;
  final ValueChanged<Album>? onManageAlbumArtwork;
  final ValueChanged<Album>? onEditAlbum;
  final ValueChanged<Album>? onDeleteAlbum;
  final PlaybackQueueController? playbackController;
  final VoidCallback? onPlayAll;
  final VoidCallback? onShuffleAll;
  final ValueChanged<Track>? onTrackSelected;
  final ValueChanged<Track>? onPlayNext;
  final ValueChanged<Track>? onAddToQueue;
  final ValueChanged<Track>? onInspectAudio;
  final ValueChanged<Track>? onManageTrackTags;
  final ValueChanged<Track>? onAssignTrackWork;
  final VoidCallback? onManageEntityTags;
  final VoidCallback? onManageArtwork;
  final VoidCallback? onManageTexts;
  final VoidCallback? onEditEntity;
  final VoidCallback? onDeleteEntity;
  final int entityTagsRevision;
  final ValueChanged<Track>? onTrackFocus;
  final ValueChanged<String>? onGoToAlbum;
  final ValueChanged<String>? onGoToArtist;
  final Track? currentTrack;
  final bool isPlaying;
  final Set<TrackColumn>? visibleColumns;
  final ValueChanged<Set<TrackColumn>>? onVisibleColumnsChanged;
  final List<TrackColumn>? columnOrder;
  final ValueChanged<List<TrackColumn>>? onColumnOrderChanged;
  final PreferencesService? preferencesService;
  final TrackActivationMode? trackActivationMode;
  final VoidCallback? onTogglePlay;
  final bool isNowPlayingExpanded;
  final TrackListViewMode? viewMode;
  final bool? showHeader;

  static final Set<TrackColumn> defaultVisibleColumns = {
    TrackColumn.index,
    TrackColumn.cover,
    TrackColumn.title,
    TrackColumn.album,
    TrackColumn.duration,
  };

  const ArtistDetailView({
    super.key,
    required this.artist,
    required this.albums,
    required this.tracks,
    this.musicService,
    required this.onBack,
    this.onAlbumSelected,
    this.onPlayNextAlbum,
    this.onAddToQueueAlbum,
    this.onManageAlbumTags,
    this.onManageAlbumArtwork,
    this.onEditAlbum,
    this.onDeleteAlbum,
    this.playbackController,
    this.onPlayAll,
    this.onShuffleAll,
    this.onTrackSelected,
    this.onPlayNext,
    this.onAddToQueue,
    this.onInspectAudio,
    this.onManageTrackTags,
    this.onAssignTrackWork,
    this.onManageEntityTags,
    this.onManageArtwork,
    this.onManageTexts,
    this.onEditEntity,
    this.onDeleteEntity,
    this.entityTagsRevision = 0,
    this.onTrackFocus,
    this.onGoToAlbum,
    this.onGoToArtist,
    this.currentTrack,
    this.isPlaying = false,
    this.visibleColumns,
    this.onVisibleColumnsChanged,
    this.columnOrder,
    this.onColumnOrderChanged,
    this.preferencesService,
    this.trackActivationMode,
    this.onTogglePlay,
    this.isNowPlayingExpanded = false,
    this.viewMode,
    this.showHeader,
  });

  @override
  State<ArtistDetailView> createState() => _ArtistDetailViewState();
}

class _ArtistDetailViewState extends State<ArtistDetailView> {
  ImageAsset? _bannerImage;
  int _bannerCallId = 0;

  @override
  void initState() {
    super.initState();
    widget.musicService?.coverRevision.addListener(_onCoverRevisionChanged);
    _loadBanner();
  }

  void _onCoverRevisionChanged() {
    if (!mounted) return;
    _loadBanner();
  }

  @override
  void didUpdateWidget(covariant ArtistDetailView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.musicService != widget.musicService) {
      oldWidget.musicService?.coverRevision.removeListener(
        _onCoverRevisionChanged,
      );
      widget.musicService?.coverRevision.addListener(_onCoverRevisionChanged);
    }
    if (oldWidget.artist.id != widget.artist.id ||
        oldWidget.musicService != widget.musicService) {
      _bannerImage = null;
      _loadBanner();
    }
  }

  @override
  void dispose() {
    widget.musicService?.coverRevision.removeListener(_onCoverRevisionChanged);
    super.dispose();
  }

  Future<void> _loadBanner() async {
    final service = widget.musicService;
    if (service == null || widget.artist.id.isEmpty) {
      ++_bannerCallId;
      if (_bannerImage != null && mounted) {
        setState(() => _bannerImage = null);
      }
      return;
    }
    final callId = ++_bannerCallId;
    try {
      final images = await service.getEntityImages(
        widget.artist.id,
        role: 'artist_banner',
      );
      if (!mounted || callId != _bannerCallId) return;
      final next = images.isNotEmpty ? images.first : null;
      if (next != _bannerImage) {
        setState(() => _bannerImage = next);
      }
    } catch (_) {
      if (!mounted || callId != _bannerCallId) return;
      if (_bannerImage != null) {
        setState(() => _bannerImage = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final artist = widget.artist;
    final albums = widget.albums;
    final tracks = widget.tracks;
    final musicService = widget.musicService;

    final metadataItems = <String>[
      '${albums.length} ${albums.length == 1 ? 'album' : 'albums'}',
      '${tracks.length} ${tracks.length == 1 ? 'track' : 'tracks'}',
      formatCollectionDuration(tracks),
      if (artist.role != null && artist.role!.trim().isNotEmpty)
        artist.role!.trim(),
      if (artist.createdAt != null)
        'Added ${formatMetadataDate(artist.createdAt!)}',
    ];

    return CollectionDetailView(
      entityId: artist.id,
      entityType: 'artist',
      onManageEntityTags: widget.onManageEntityTags,
      onManageArtwork: widget.onManageArtwork,
      extraHeaderActions: [
        if (widget.onManageTexts != null)
          LyraButton.outline(
            key: const Key('artist_detail_texts_button'),
            size: LyraButtonSize.sm,
            onPressed: widget.onManageTexts,
            leading: const Icon(LucideIcons.fileText, size: 14.0),
            child: const Text('Texts'),
          ),
      ],
      heroBannerImage: _bannerImage,
      onEditEntity: widget.onEditEntity,
      onDeleteEntity: widget.onDeleteEntity,
      entityTagsRevision: widget.entityTagsRevision,
      keyPrefix: 'artist',
      musicService: musicService,
      backLabel: 'Artists',
      eyebrowLabel: 'ARTIST',
      title: artist.displayName,
      metadataItems: metadataItems,
      artworkIcon: LucideIcons.mic2,
      artworkBuilder: musicService != null && artist.id.isNotEmpty
          ? (context) {
              final tokens = LyraDesignSystemScope.of(context).tokens;
              return LyraCoverImage(
                entityKey: 'artist:${artist.id}',
                loader: () => musicService.getArtistCover(artist.id),
                revisionListenable: musicService.coverRevision,
                fallback: Center(
                  child: Icon(
                    LucideIcons.mic2,
                    size: 52.0,
                    color: tokens.primary,
                  ),
                ),
              );
            }
          : null,
      middleSection: albums.isEmpty
          ? null
          : _ArtistAlbumsShelf(
              albums: albums,
              musicService: musicService,
              onAlbumSelected: widget.onAlbumSelected,
              onPlayNextAlbum: widget.onPlayNextAlbum,
              onAddToQueueAlbum: widget.onAddToQueueAlbum,
              onManageAlbumTags: widget.onManageAlbumTags,
              onManageAlbumArtwork: widget.onManageAlbumArtwork,
              onEditAlbum: widget.onEditAlbum,
              onDeleteAlbum: widget.onDeleteAlbum,
            ),
      emptyIcon: LucideIcons.mic2,
      emptyTitle: 'No tracks for this artist',
      emptySubtitle: 'Tracks by this artist will appear here.',
      allowReorder: false,
      defaultVisibleColumns: ArtistDetailView.defaultVisibleColumns,
      tracks: tracks,
      onBack: widget.onBack,
      playbackController: widget.playbackController,
      onPlayAll: widget.onPlayAll,
      onShuffleAll: widget.onShuffleAll,
      onTrackSelected: widget.onTrackSelected,
      onPlayNext: widget.onPlayNext,
      onAddToQueue: widget.onAddToQueue,
      onInspectAudio: widget.onInspectAudio,
      onManageTrackTags: widget.onManageTrackTags,
      onAssignTrackWork: widget.onAssignTrackWork,
      onTrackFocus: widget.onTrackFocus,
      onGoToAlbum: widget.onGoToAlbum,
      onGoToArtist: widget.onGoToArtist,
      currentTrack: widget.currentTrack,
      isPlaying: widget.isPlaying,
      visibleColumns: widget.visibleColumns,
      onVisibleColumnsChanged: widget.onVisibleColumnsChanged,
      columnOrder: widget.columnOrder,
      onColumnOrderChanged: widget.onColumnOrderChanged,
      preferencesService: widget.preferencesService,
      trackActivationMode: widget.trackActivationMode,
      onTogglePlay: widget.onTogglePlay,
      isNowPlayingExpanded: widget.isNowPlayingExpanded,
      viewMode: widget.viewMode,
      showHeader: widget.showHeader,
    );
  }
}

class _ArtistAlbumsShelf extends StatefulWidget {
  final List<Album> albums;
  final MusicService? musicService;
  final ValueChanged<Album>? onAlbumSelected;
  final ValueChanged<Album>? onPlayNextAlbum;
  final ValueChanged<Album>? onAddToQueueAlbum;
  final ValueChanged<Album>? onManageAlbumTags;
  final ValueChanged<Album>? onManageAlbumArtwork;
  final ValueChanged<Album>? onEditAlbum;
  final ValueChanged<Album>? onDeleteAlbum;

  const _ArtistAlbumsShelf({
    required this.albums,
    this.musicService,
    this.onAlbumSelected,
    this.onPlayNextAlbum,
    this.onAddToQueueAlbum,
    this.onManageAlbumTags,
    this.onManageAlbumArtwork,
    this.onEditAlbum,
    this.onDeleteAlbum,
  });

  @override
  State<_ArtistAlbumsShelf> createState() => _ArtistAlbumsShelfState();
}

class _ArtistAlbumsShelfState extends State<_ArtistAlbumsShelf> {
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;

    return Container(
      key: const Key('artist_albums_shelf'),
      padding: const EdgeInsets.only(bottom: LyraSpacing.md),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: tokens.borderSubtle)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: LyraSpacing.xl),
            child: Text(
              'Albums',
              style: LyraTypography.small(tokens).copyWith(
                fontWeight: FontWeight.w600,
                color: tokens.textMuted,
                letterSpacing: 0.4,
              ),
            ),
          ),
          const SizedBox(height: LyraSpacing.sm),
          Scrollbar(
            controller: _scrollController,
            thumbVisibility: widget.albums.length > 4,
            child: SingleChildScrollView(
              controller: _scrollController,
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(
                horizontal: LyraSpacing.xl,
                vertical: 2.0,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < widget.albums.length; i++) ...[
                    if (i > 0) const SizedBox(width: LyraSpacing.md),
                    _ArtistAlbumCard(
                      album: widget.albums[i],
                      musicService: widget.musicService,
                      onTap: widget.onAlbumSelected != null
                          ? () => widget.onAlbumSelected!(widget.albums[i])
                          : null,
                      onPlayNext: widget.onPlayNextAlbum != null
                          ? () => widget.onPlayNextAlbum!(widget.albums[i])
                          : null,
                      onAddToQueue: widget.onAddToQueueAlbum != null
                          ? () => widget.onAddToQueueAlbum!(widget.albums[i])
                          : null,
                      onManageTags: widget.onManageAlbumTags != null
                          ? () => widget.onManageAlbumTags!(widget.albums[i])
                          : null,
                      onManageArtwork: widget.onManageAlbumArtwork != null
                          ? () => widget.onManageAlbumArtwork!(widget.albums[i])
                          : null,
                      onEdit: widget.onEditAlbum != null
                          ? () => widget.onEditAlbum!(widget.albums[i])
                          : null,
                      onDelete: widget.onDeleteAlbum != null
                          ? () => widget.onDeleteAlbum!(widget.albums[i])
                          : null,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ArtistAlbumCard extends StatefulWidget {
  final Album album;
  final MusicService? musicService;
  final VoidCallback? onTap;
  final VoidCallback? onPlayNext;
  final VoidCallback? onAddToQueue;
  final VoidCallback? onManageTags;
  final VoidCallback? onManageArtwork;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  const _ArtistAlbumCard({
    required this.album,
    this.musicService,
    this.onTap,
    this.onPlayNext,
    this.onAddToQueue,
    this.onManageTags,
    this.onManageArtwork,
    this.onEdit,
    this.onDelete,
  });

  @override
  State<_ArtistAlbumCard> createState() => _ArtistAlbumCardState();
}

class _ArtistAlbumCardState extends State<_ArtistAlbumCard> {
  bool _isHovered = false;
  bool _isFocused = false;
  final FocusNode _focusNode = FocusNode();

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final album = widget.album;
    final releaseDate = album.formattedReleaseDate;
    final subtitleText = releaseDate.isNotEmpty
        ? releaseDate
        : (album.format ?? '');
    final isHighlighted = _isHovered || _isFocused;

    return LyraEntityContextMenu(
      items: [
        if (widget.onPlayNext != null)
          ShadContextMenuItem(
            leading: const Icon(LucideIcons.listStart, size: 16.0),
            onPressed: widget.onPlayNext,
            child: const Text('Play Next'),
          ),
        if (widget.onAddToQueue != null)
          ShadContextMenuItem(
            leading: const Icon(LucideIcons.listEnd, size: 16.0),
            onPressed: widget.onAddToQueue,
            child: const Text('Add to Queue'),
          ),
        if (widget.onManageTags != null)
          ShadContextMenuItem(
            leading: const Icon(LucideIcons.tag, size: 16.0),
            onPressed: widget.onManageTags,
            child: const Text('Manage Tags...'),
          ),
        if (widget.onManageArtwork != null)
          ShadContextMenuItem(
            leading: const Icon(LucideIcons.image, size: 16.0),
            onPressed: widget.onManageArtwork,
            child: const Text('Edit Cover...'),
          ),
        if (album.id.isNotEmpty)
          ShadContextMenuItem(
            leading: const Icon(LucideIcons.copy, size: 16.0),
            onPressed: () => copyEntityHashToClipboard(
              context,
              value: album.id,
              label: 'Album Hash',
            ),
            child: Text('Copy Hash (${shortEntityHash(album.id)})'),
          ),
        if (widget.onEdit != null)
          ShadContextMenuItem(
            leading: const Icon(LucideIcons.pencil, size: 16.0),
            onPressed: widget.onEdit,
            child: const Text('Edit...'),
          ),
        if (widget.onDelete != null) ...[
          buildContextMenuDivider(tokens),
          ShadContextMenuItem(
            leading: Icon(
              LucideIcons.trash2,
              size: 16.0,
              color: tokens.destructive,
            ),
            onPressed: widget.onDelete,
            child: Text(
              'Delete...',
              style: TextStyle(color: tokens.destructive),
            ),
          ),
        ],
      ],
      child: Semantics(
        button: widget.onTap != null,
        label: album.displayTitle,
        child: Focus(
          focusNode: _focusNode,
          canRequestFocus: widget.onTap != null,
          onFocusChange: (focused) {
            if (mounted) setState(() => _isFocused = focused);
          },
          onKeyEvent: (_, event) {
            if (widget.onTap != null &&
                event is KeyDownEvent &&
                (event.logicalKey == LogicalKeyboardKey.enter ||
                    event.logicalKey == LogicalKeyboardKey.space)) {
              widget.onTap!();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: MouseRegion(
            cursor: widget.onTap != null
                ? SystemMouseCursors.click
                : SystemMouseCursors.basic,
            onEnter: (_) => setState(() => _isHovered = true),
            onExit: (_) => setState(() => _isHovered = false),
            child: GestureDetector(
              key: Key('artist_album_card_${album.id}'),
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (widget.onTap != null) {
                  _focusNode.requestFocus();
                  widget.onTap!();
                }
              },
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minWidth: 164.0,
                  maxWidth: 220.0,
                ),
                child: Container(
                  padding: const EdgeInsets.all(LyraSpacing.sm),
                  decoration: BoxDecoration(
                    color: isHighlighted ? tokens.surfaceElevated : tokens.card,
                    borderRadius: LyraRadius.mdRadius,
                    border: Border.all(
                      color: isHighlighted
                          ? tokens.primary.withValues(alpha: 0.6)
                          : tokens.border,
                      width: 1.0,
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 44.0,
                        height: 44.0,
                        decoration: BoxDecoration(
                          color: album.coverColor.withValues(alpha: 0.2),
                          borderRadius: LyraRadius.smRadius,
                          border: Border.all(color: tokens.borderSubtle),
                        ),
                        child: LyraCoverImage(
                          entityKey: album.id.isNotEmpty
                              ? 'album:${album.id}'
                              : null,
                          loader:
                              widget.musicService != null && album.id.isNotEmpty
                              ? () =>
                                    widget.musicService!.getAlbumCover(album.id)
                              : null,
                          revisionListenable:
                              widget.musicService?.coverRevision,
                          width: 44.0,
                          height: 44.0,
                          borderRadius: LyraRadius.smRadius,
                          fallback: Icon(
                            LucideIcons.disc,
                            size: 20.0,
                            color: tokens.primary,
                          ),
                        ),
                      ),
                      const SizedBox(width: LyraSpacing.sm),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              album.displayTitle,
                              style: LyraTypography.small(tokens).copyWith(
                                fontWeight: FontWeight.w600,
                                color: tokens.text,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (subtitleText.isNotEmpty) ...[
                              const SizedBox(height: 2.0),
                              Text(
                                subtitleText,
                                style: LyraTypography.small(tokens).copyWith(
                                  fontSize: 11.0,
                                  color: tokens.textMuted,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ],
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
