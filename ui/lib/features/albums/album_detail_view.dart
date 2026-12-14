// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../design_system/contracts/lyra_contracts.dart';
import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/widgets/lyra_button.dart';
import '../../widgets/lyra_local_image.dart';
import '../common/collection_detail_view.dart';
import '../models/album.dart';
import '../models/track.dart';
import '../player/controllers/playback_queue_controller.dart';
import '../services/music_service.dart';
import '../settings/services/preferences_service.dart';
import '../tracks/tracks_view.dart';

/// Detailed view for a single album, showing cover art, release metadata,
/// clickable artist link, and tracks ordered by disc and track number.
class AlbumDetailView extends StatelessWidget {
  final Album album;
  final List<Track> tracks;
  final MusicService? musicService;
  final VoidCallback onBack;
  final String backLabel;
  final VoidCallback? onArtistTap;
  final PlaybackQueueController? playbackController;
  final VoidCallback? onPlayAll;
  final VoidCallback? onShuffleAll;
  final ValueChanged<Track>? onTrackSelected;
  final ValueChanged<Track>? onPlayNext;
  final ValueChanged<Track>? onAddToQueue;
  final void Function(List<Track> orderedTracks, int oldIndex, int newIndex)?
  onReorderTracks;
  final void Function(
    List<Track> orderedTracks,
    int oldIndex,
    int newIndex,
    int? targetDisc,
  )?
  onDiscAwareReorderTracks;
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
    TrackColumn.trackNumber,
    TrackColumn.title,
    TrackColumn.resolution,
    TrackColumn.duration,
  };

  const AlbumDetailView({
    super.key,
    required this.album,
    required this.tracks,
    this.musicService,
    required this.onBack,
    this.backLabel = 'Albums',
    this.onArtistTap,
    this.playbackController,
    this.onPlayAll,
    this.onShuffleAll,
    this.onTrackSelected,
    this.onPlayNext,
    this.onAddToQueue,
    this.onReorderTracks,
    this.onDiscAwareReorderTracks,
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

  static List<Track> sortTracksCanonical(List<Track> tracks) {
    final sorted = List<Track>.from(tracks);
    sorted.sort((a, b) {
      final discCompare = (a.discNumber ?? 1).compareTo(b.discNumber ?? 1);
      if (discCompare != 0) return discCompare;
      final aPos = a.trackNumber;
      final bPos = b.trackNumber;
      if (aPos == null && bPos != null) return 1;
      if (aPos != null && bPos == null) return -1;
      if (aPos != null && bPos != null && aPos != bPos) {
        return aPos.compareTo(bPos);
      }
      final titleCompare = (a.title ?? '').compareTo(b.title ?? '');
      if (titleCompare != 0) return titleCompare;
      return a.id.compareTo(b.id);
    });
    return sorted;
  }

  List<Track> _sortedTracks() => sortTracksCanonical(tracks);

  @override
  Widget build(BuildContext context) {
    final orderedTracks = _sortedTracks();
    final distinctDiscCount = orderedTracks
        .map(
          (t) =>
              (t.discNumber != null && t.discNumber! >= 1) ? t.discNumber! : 1,
        )
        .toSet()
        .length;
    final declaredDiscs = album.totalDiscs ?? 0;
    final discCount = orderedTracks.isEmpty
        ? declaredDiscs
        : (distinctDiscCount > declaredDiscs
              ? distinctDiscCount
              : declaredDiscs);
    final releaseDate = album.formattedReleaseDate;
    final metadataItems = <String>[
      if (releaseDate.isNotEmpty) releaseDate,
      if (discCount > 1) '$discCount discs',
      '${orderedTracks.length} ${orderedTracks.length == 1 ? 'track' : 'tracks'}',
      formatCollectionDuration(orderedTracks),
      if (album.format != null && album.format!.trim().isNotEmpty)
        album.format!.trim(),
      if (album.createdAt != null)
        'Added ${formatMetadataDate(album.createdAt!)}',
    ];

    return CollectionDetailView(
      entityId: album.id,
      entityType: 'album',
      onManageEntityTags: onManageEntityTags,
      onManageArtwork: onManageArtwork,
      extraHeaderActions: [
        if (onManageTexts != null)
          LyraButton.outline(
            key: const Key('album_detail_texts_button'),
            size: LyraButtonSize.sm,
            onPressed: onManageTexts,
            leading: const Icon(LucideIcons.fileText, size: 14.0),
            child: const Text('Texts'),
          ),
      ],
      onEditEntity: onEditEntity,
      onDeleteEntity: onDeleteEntity,
      entityTagsRevision: entityTagsRevision,
      keyPrefix: 'album',
      musicService: musicService,
      backLabel: backLabel,
      eyebrowLabel: 'ALBUM',
      title: album.displayTitle,
      subtitle: album.displayArtist,
      onSubtitleTap: album.artist.trim().isNotEmpty ? onArtistTap : null,
      metadataItems: metadataItems,
      artworkIcon: LucideIcons.disc,
      artworkBuilder: (context) {
        final tokens = LyraDesignSystemScope.of(context).tokens;
        return Container(
          decoration: BoxDecoration(
            color: album.coverColor.withValues(alpha: 0.22),
          ),
          child: LyraCoverImage(
            entityKey: album.id.isNotEmpty ? 'album:${album.id}' : null,
            loader: musicService != null && album.id.isNotEmpty
                ? () => musicService!.getAlbumCover(album.id)
                : null,
            revisionListenable: musicService?.coverRevision,
            fallback: Center(
              child: Icon(LucideIcons.disc, size: 52.0, color: tokens.primary),
            ),
          ),
        );
      },
      emptyIcon: LucideIcons.disc,
      emptyTitle: 'No tracks in this album',
      emptySubtitle: 'Tracks belonging to this album will appear here.',
      allowReorder:
          onDiscAwareReorderTracks != null || onReorderTracks != null,
      groupByDisc: true,
      totalDiscs: album.totalDiscs,
      onReorderTracks: onReorderTracks != null
          ? (oldIndex, newIndex) =>
                onReorderTracks!(orderedTracks, oldIndex, newIndex)
          : null,
      onDiscAwareReorder: onDiscAwareReorderTracks != null
          ? (oldIndex, newIndex, targetDisc) => onDiscAwareReorderTracks!(
              orderedTracks,
              oldIndex,
              newIndex,
              targetDisc,
            )
          : null,
      defaultVisibleColumns: defaultVisibleColumns,
      tracks: orderedTracks,
      onBack: onBack,
      playbackController: playbackController,
      onPlayAll: onPlayAll,
      onShuffleAll: onShuffleAll,
      onTrackSelected: onTrackSelected,
      onPlayNext: onPlayNext,
      onAddToQueue: onAddToQueue,
      onInspectAudio: onInspectAudio,
      onManageTrackTags: onManageTrackTags,
      onAssignTrackWork: onAssignTrackWork,
      onTrackFocus: onTrackFocus,
      onGoToAlbum: onGoToAlbum,
      onGoToArtist: onGoToArtist,
      currentTrack: currentTrack,
      isPlaying: isPlaying,
      visibleColumns: visibleColumns,
      onVisibleColumnsChanged: onVisibleColumnsChanged,
      columnOrder: columnOrder,
      onColumnOrderChanged: onColumnOrderChanged,
      preferencesService: preferencesService,
      trackActivationMode: trackActivationMode,
      onTogglePlay: onTogglePlay,
      isNowPlayingExpanded: isNowPlayingExpanded,
      viewMode: viewMode,
      showHeader: showHeader,
    );
  }
}
