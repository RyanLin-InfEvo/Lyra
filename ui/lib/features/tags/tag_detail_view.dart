// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../design_system/contracts/lyra_contracts.dart';
import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_button.dart';
import '../../widgets/lyra_cover_mosaic.dart';
import '../common/collection_detail_view.dart';
import '../models/album.dart';
import '../models/artist.dart';
import '../models/playlist.dart';
import '../models/tag.dart';
import '../models/track.dart';
import '../models/work.dart';
import '../player/controllers/playback_queue_controller.dart';
import '../services/music_service.dart';
import '../settings/services/preferences_service.dart';
import '../tracks/tracks_view.dart';

/// Detailed view for a single tag, displaying category, creation date,
/// cross-entity tagged items (Albums, Artists, Playlists, Tracks) resolved via
/// `tag.get_entities`, and optional jump action to filter in the Tracks view.
class TagDetailView extends StatefulWidget {
  final Tag tag;
  final List<Track> tracks;
  final List<Album> allAlbums;
  final List<Artist> allArtists;
  final List<Playlist> allPlaylists;
  final List<Work> allWorks;
  final List<Track> allTracks;
  final MusicService? musicService;
  final VoidCallback onBack;
  final VoidCallback? onFilterInTracks;
  final ValueChanged<Album>? onAlbumSelected;
  final ValueChanged<Artist>? onArtistSelected;
  final ValueChanged<Playlist>? onPlaylistSelected;
  final ValueChanged<Work>? onWorkSelected;
  final VoidCallback? onManageArtwork;
  final VoidCallback? onEditTag;
  final VoidCallback? onDeleteTag;
  final int entityTagsRevision;
  final PlaybackQueueController? playbackController;
  final VoidCallback? onPlayAll;
  final VoidCallback? onShuffleAll;
  final ValueChanged<Track>? onTrackSelected;
  final ValueChanged<Track>? onPlayNext;
  final ValueChanged<Track>? onAddToQueue;
  final ValueChanged<Track>? onInspectAudio;
  final ValueChanged<Track>? onManageTrackTags;
  final ValueChanged<Track>? onAssignTrackWork;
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

  const TagDetailView({
    super.key,
    required this.tag,
    required this.tracks,
    this.allAlbums = const [],
    this.allArtists = const [],
    this.allPlaylists = const [],
    this.allWorks = const [],
    this.allTracks = const [],
    this.musicService,
    required this.onBack,
    this.onFilterInTracks,
    this.onAlbumSelected,
    this.onArtistSelected,
    this.onPlaylistSelected,
    this.onWorkSelected,
    this.onManageArtwork,
    this.onEditTag,
    this.onDeleteTag,
    this.entityTagsRevision = 0,
    this.playbackController,
    this.onPlayAll,
    this.onShuffleAll,
    this.onTrackSelected,
    this.onPlayNext,
    this.onAddToQueue,
    this.onInspectAudio,
    this.onManageTrackTags,
    this.onAssignTrackWork,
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
  State<TagDetailView> createState() => _TagDetailViewState();
}

class _TagDetailViewState extends State<TagDetailView> {
  List<TagEntityRef> _tagEntities = const [];
  int _requestSeq = 0;

  @override
  void initState() {
    super.initState();
    _loadTagEntities();
  }

  @override
  void didUpdateWidget(covariant TagDetailView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tag.id != widget.tag.id ||
        oldWidget.musicService != widget.musicService ||
        oldWidget.entityTagsRevision != widget.entityTagsRevision) {
      _loadTagEntities();
    }
  }

  Future<void> _loadTagEntities() async {
    final service = widget.musicService;
    if (service == null || widget.tag.id.isEmpty) {
      if (_tagEntities.isNotEmpty) {
        setState(() => _tagEntities = const []);
      }
      return;
    }
    final seq = ++_requestSeq;
    try {
      final entities = await service.getTagEntities(widget.tag.id);
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _tagEntities = entities;
      });
    } catch (_) {
      // Keep graceful fallback when tag.get_entities fails or tag is mock-only.
    }
  }

  List<Track> _resolvedTracks() {
    final byId = <String, Track>{for (final t in widget.tracks) t.id: t};
    final catalogMap = {
      for (final t in widget.allTracks) t.id: t,
      for (final t in widget.tracks) t.id: t,
    };
    for (final ref in _tagEntities) {
      if (ref.entityType == 'track' && !byId.containsKey(ref.entityId)) {
        final track = catalogMap[ref.entityId];
        if (track != null) {
          byId[track.id] = track;
        }
      }
    }
    return byId.values.toList();
  }

  List<Album> _resolvedAlbums() {
    final ids = _tagEntities
        .where((e) => e.entityType == 'album')
        .map((e) => e.entityId)
        .toSet();
    if (ids.isEmpty) return const [];
    return widget.allAlbums.where((a) => ids.contains(a.id)).toList();
  }

  List<Artist> _resolvedArtists() {
    final ids = _tagEntities
        .where((e) => e.entityType == 'artist')
        .map((e) => e.entityId)
        .toSet();
    if (ids.isEmpty) return const [];
    return widget.allArtists.where((a) => ids.contains(a.id)).toList();
  }

  List<Playlist> _resolvedPlaylists() {
    final ids = _tagEntities
        .where((e) => e.entityType == 'playlist')
        .map((e) => e.entityId)
        .toSet();
    if (ids.isEmpty) return const [];
    return widget.allPlaylists.where((p) => ids.contains(p.id)).toList();
  }

  List<Work> _resolvedWorks() {
    final ids = _tagEntities
        .where((e) => e.entityType == 'work')
        .map((e) => e.entityId)
        .toSet();
    if (ids.isEmpty) return const [];
    return widget.allWorks.where((w) => ids.contains(w.id)).toList();
  }

  Widget? _buildCrossEntitySection(
    BuildContext context, {
    required List<Album> albums,
    required List<Artist> artists,
    required List<Playlist> playlists,
    required List<Work> works,
  }) {
    if (albums.isEmpty &&
        artists.isEmpty &&
        playlists.isEmpty &&
        works.isEmpty) {
      return null;
    }
    final tokens = LyraDesignSystemScope.of(context).tokens;

    return Container(
      key: const Key('tag_detail_cross_entities_section'),
      padding: const EdgeInsets.only(
        left: LyraSpacing.xl,
        right: LyraSpacing.xl,
        bottom: LyraSpacing.md,
      ),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: tokens.borderSubtle)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (albums.isNotEmpty) ...[
            _buildEntityGroup(
              tokens: tokens,
              sectionKey: const Key('tag_detail_albums_group'),
              label: 'Albums',
              icon: LucideIcons.disc,
              items: [
                for (final album in albums)
                  _TagLinkedEntityChip(
                    key: Key('tag_entity_album_${album.id}'),
                    label: album.displayTitle,
                    icon: LucideIcons.disc,
                    tokens: tokens,
                    onTap: widget.onAlbumSelected != null
                        ? () => widget.onAlbumSelected!(album)
                        : null,
                  ),
              ],
            ),
            if (artists.isNotEmpty || playlists.isNotEmpty || works.isNotEmpty)
              const SizedBox(height: LyraSpacing.sm),
          ],
          if (artists.isNotEmpty) ...[
            _buildEntityGroup(
              tokens: tokens,
              sectionKey: const Key('tag_detail_artists_group'),
              label: 'Artists',
              icon: LucideIcons.mic2,
              items: [
                for (final artist in artists)
                  _TagLinkedEntityChip(
                    key: Key('tag_entity_artist_${artist.id}'),
                    label: artist.displayName,
                    icon: LucideIcons.mic2,
                    tokens: tokens,
                    onTap: widget.onArtistSelected != null
                        ? () => widget.onArtistSelected!(artist)
                        : null,
                  ),
              ],
            ),
            if (playlists.isNotEmpty || works.isNotEmpty)
              const SizedBox(height: LyraSpacing.sm),
          ],
          if (playlists.isNotEmpty) ...[
            _buildEntityGroup(
              tokens: tokens,
              sectionKey: const Key('tag_detail_playlists_group'),
              label: 'Playlists',
              icon: LucideIcons.listMusic,
              items: [
                for (final playlist in playlists)
                  _TagLinkedEntityChip(
                    key: Key('tag_entity_playlist_${playlist.id}'),
                    label: playlist.displayTitle,
                    icon: LucideIcons.listMusic,
                    tokens: tokens,
                    onTap: widget.onPlaylistSelected != null
                        ? () => widget.onPlaylistSelected!(playlist)
                        : null,
                  ),
              ],
            ),
            if (works.isNotEmpty) const SizedBox(height: LyraSpacing.sm),
          ],
          if (works.isNotEmpty)
            _buildEntityGroup(
              tokens: tokens,
              sectionKey: const Key('tag_detail_works_group'),
              label: 'Works',
              icon: LucideIcons.bookOpen,
              items: [
                for (final work in works)
                  _TagLinkedEntityChip(
                    key: Key('tag_entity_work_${work.id}'),
                    label: work.title,
                    icon: LucideIcons.bookOpen,
                    tokens: tokens,
                    onTap: widget.onWorkSelected != null
                        ? () => widget.onWorkSelected!(work)
                        : null,
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildEntityGroup({
    required LyraThemeTokens tokens,
    required Key sectionKey,
    required String label,
    required IconData icon,
    required List<Widget> items,
  }) {
    return Column(
      key: sectionKey,
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: LyraTypography.small(tokens).copyWith(
            fontWeight: FontWeight.w600,
            color: tokens.textMuted,
            letterSpacing: 0.3,
          ),
        ),
        const SizedBox(height: LyraSpacing.xs),
        Wrap(
          spacing: LyraSpacing.xs,
          runSpacing: LyraSpacing.xs,
          children: items,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final resolvedTracks = _resolvedTracks();
    final taggedAlbums = _resolvedAlbums();
    final taggedArtists = _resolvedArtists();
    final taggedPlaylists = _resolvedPlaylists();
    final taggedWorks = _resolvedWorks();

    final metadataItems = <String>[
      'Category: ${widget.tag.groupName}',
      '${resolvedTracks.length} ${resolvedTracks.length == 1 ? 'track' : 'tracks'}',
      if (taggedAlbums.isNotEmpty)
        '${taggedAlbums.length} ${taggedAlbums.length == 1 ? 'album' : 'albums'}',
      if (taggedArtists.isNotEmpty)
        '${taggedArtists.length} ${taggedArtists.length == 1 ? 'artist' : 'artists'}',
      if (taggedPlaylists.isNotEmpty)
        '${taggedPlaylists.length} ${taggedPlaylists.length == 1 ? 'playlist' : 'playlists'}',
      if (taggedWorks.isNotEmpty)
        '${taggedWorks.length} ${taggedWorks.length == 1 ? 'work' : 'works'}',
      formatCollectionDuration(resolvedTracks),
      if (widget.tag.createdAt != null)
        'Created ${formatMetadataDate(widget.tag.createdAt!)}',
    ];

    return CollectionDetailView(
      entityId: widget.tag.id,
      keyPrefix: 'tag',
      musicService: widget.musicService,
      backLabel: 'Tags',
      eyebrowLabel: 'TAG',
      title: widget.tag.displayName,
      metadataItems: metadataItems,
      artworkIcon: LucideIcons.tag,
      onManageArtwork: widget.onManageArtwork,
      artworkBuilder: widget.musicService != null && widget.tag.id.isNotEmpty
          ? (context) {
              final tokens = LyraDesignSystemScope.of(context).tokens;
              return LyraCoverMosaic(
                entityKey: 'tag:${widget.tag.id}',
                loader: () =>
                    widget.musicService!.getCollectionCoverTiles(widget.tag.id),
                revisionListenable: widget.musicService!.coverRevision,
                fallback: Center(
                  child: Icon(
                    LucideIcons.tag,
                    size: 52.0,
                    color: tokens.primary,
                  ),
                ),
              );
            }
          : null,
      onEditEntity: widget.onEditTag,
      onDeleteEntity: widget.onDeleteTag,
      extraHeaderActions: [
        if (widget.onFilterInTracks != null)
          LyraButton.outline(
            key: const Key('tag_filter_in_tracks_button'),
            size: LyraButtonSize.sm,
            onPressed: widget.onFilterInTracks,
            leading: const Icon(LucideIcons.listFilter, size: 15.0),
            child: const Text('Filter in Tracks'),
          ),
      ],
      middleSection: _buildCrossEntitySection(
        context,
        albums: taggedAlbums,
        artists: taggedArtists,
        playlists: taggedPlaylists,
        works: taggedWorks,
      ),
      emptyIcon: LucideIcons.tag,
      emptyTitle: 'No tracks with this tag',
      emptySubtitle: 'Assign this tag to tracks from your library.',
      allowReorder: false,
      defaultVisibleColumns: TagDetailView.defaultVisibleColumns,
      tracks: resolvedTracks,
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

class _TagLinkedEntityChip extends StatefulWidget {
  final String label;
  final IconData icon;
  final LyraThemeTokens tokens;
  final VoidCallback? onTap;

  const _TagLinkedEntityChip({
    super.key,
    required this.label,
    required this.icon,
    required this.tokens,
    this.onTap,
  });

  @override
  State<_TagLinkedEntityChip> createState() => _TagLinkedEntityChipState();
}

class _TagLinkedEntityChipState extends State<_TagLinkedEntityChip> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    return MouseRegion(
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: LyraSpacing.sm,
            vertical: LyraSpacing.xs,
          ),
          decoration: BoxDecoration(
            color: _isHovered ? tokens.surfaceElevated : tokens.card,
            borderRadius: LyraRadius.smRadius,
            border: Border.all(
              color: _isHovered
                  ? tokens.primary.withValues(alpha: 0.5)
                  : tokens.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(widget.icon, size: 13.0, color: tokens.textMuted),
              const SizedBox(width: 6.0),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 200.0),
                child: Text(
                  widget.label,
                  style: LyraTypography.small(tokens),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
