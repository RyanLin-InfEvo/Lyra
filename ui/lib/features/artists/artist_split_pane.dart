// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart' show Scrollbar;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_tooltip.dart';
import '../../widgets/lyra_local_image.dart';
import '../common/context_menu_coordinator.dart';
import '../common/entity_context_menu.dart';
import '../models/album.dart';
import '../models/artist.dart';
import '../models/image_asset.dart';
import '../models/track.dart';
import '../services/music_service.dart';

/// Resolved albums and tracks belonging to a single artist in split view.
@immutable
class ArtistSplitData {
  /// Albums associated with the artist.
  final List<Album> albums;

  /// All tracks associated with the artist.
  final List<Track> tracks;

  /// Optional explicit mapping of non-empty [Album.id] to the tracks linked to
  /// that album (authoritative relational lookup from Core when available).
  final Map<String, List<Track>> tracksByAlbumId;

  const ArtistSplitData({
    this.albums = const [],
    this.tracks = const [],
    this.tracksByAlbumId = const {},
  });

  /// Empty discography payload used when no data builder is supplied.
  static const ArtistSplitData empty = ArtistSplitData();
}

/// Discography card entry shown inside [ArtistSplitDetailPane].
sealed class ArtistReleaseItem {
  const ArtistReleaseItem();
}

/// An album release entry grouping all tracks linked to [album].
final class ArtistAlbumRelease extends ArtistReleaseItem {
  final Album album;
  final List<Track> tracks;

  /// Whether [tracks] came from an explicit authoritative `tracksByAlbumId` entry.
  final bool hasAuthoritativeTracks;

  const ArtistAlbumRelease({
    required this.album,
    required this.tracks,
    this.hasAuthoritativeTracks = false,
  });
}

/// A standalone track (not linked to any album) presented as a single.
final class ArtistSingleRelease extends ArtistReleaseItem {
  final Track track;

  const ArtistSingleRelease({required this.track});
}

/// Groups an artist's albums and tracks into album entries plus standalone
/// single entries for tracks that do not belong to any album.
///
/// When [ArtistSplitData.tracksByAlbumId] contains an entry for an album's ID,
/// that explicit list is treated as authoritative membership for that album so
/// tracks unlinked in Core are surfaced as singles rather than silently dropped.
/// Albums omitted from [ArtistSplitData.tracksByAlbumId] fall back to normalized
/// title matching against [Track.album]. Releases are sorted newest date first
/// with undated items placed last while preserving original catalog order on ties.
typedef _EmptyTrackSignature = (String, String, String, String, int?);

_EmptyTrackSignature _emptyTrackSignature(Track track) => (
  track.displayTitle.trim().toLowerCase(),
  track.artist.trim().toLowerCase(),
  track.album.trim().toLowerCase(),
  track.pcmHash.trim(),
  track.durationMs,
);

bool _artistNamesMatch(String candidateRaw, String targetRaw) {
  final candidate = candidateRaw.trim().toLowerCase();
  final target = targetRaw.trim().toLowerCase();
  if (candidate.isEmpty || target.isEmpty) return true;
  if (candidate == target) return true;
  final pattern = RegExp(
    '(^|[^\\p{L}\\p{M}\\p{N}])${RegExp.escape(target)}([^\\p{L}\\p{M}\\p{N}]|\$)',
    unicode: true,
  );
  return pattern.hasMatch(candidate);
}

bool _artistsCompatible(String albumArtist, String trackArtist) =>
    _artistNamesMatch(albumArtist, trackArtist) ||
    _artistNamesMatch(trackArtist, albumArtist);

int? _selectFallbackAlbumIndex(
  Track track,
  List<int> candidates,
  List<_MutableAlbumEntry> albumEntries,
) {
  final compatible = [
    for (final index in candidates)
      if (_artistsCompatible(albumEntries[index].album.artist, track.artist))
        index,
  ];
  if (compatible.isEmpty) return null;
  if (compatible.length == 1) return compatible.first;

  var narrowed = compatible;
  final normTrackArtist = track.artist.trim().toLowerCase();
  if (normTrackArtist.isNotEmpty) {
    final exactArtist = [
      for (final index in narrowed)
        if (albumEntries[index].album.artist.trim().toLowerCase() ==
            normTrackArtist)
          index,
    ];
    if (exactArtist.isNotEmpty) {
      narrowed = exactArtist;
      if (narrowed.length == 1) return narrowed.first;
    }
  }

  final trackYear = track.recordingYear;
  if (trackYear != null && trackYear > 0) {
    final sameYear = [
      for (final index in narrowed)
        if (albumEntries[index].album.releaseYear == trackYear) index,
    ];
    if (sameYear.isNotEmpty) {
      return sameYear.first;
    }
  }

  return narrowed.first;
}

List<ArtistReleaseItem> resolveArtistSplitReleases(ArtistSplitData data) {
  final normalizedTracksByAlbumId = <String, List<Track>>{};
  for (final entry in data.tracksByAlbumId.entries) {
    final normalizedKey = entry.key.trim();
    if (normalizedKey.isEmpty) continue;
    normalizedTracksByAlbumId.putIfAbsent(normalizedKey, () => entry.value);
  }

  final albumEntries = <_MutableAlbumEntry>[];
  final seenAlbumIds = <String>{};
  final fallbackTitleToIndices = <String, List<int>>{};
  final assignedTrackIds = <String>{};
  final assignedTrackInstances = Set<Track>.identity();
  final assignedEmptySignatureCounts = <_EmptyTrackSignature, int>{};

  for (final album in data.albums) {
    final trimmedId = album.id.trim();
    if (trimmedId.isNotEmpty && !seenAlbumIds.add(trimmedId)) {
      continue;
    }

    final hasExplicitList =
        trimmedId.isNotEmpty &&
        normalizedTracksByAlbumId.containsKey(trimmedId);
    final albumTracks = <Track>[];

    if (hasExplicitList) {
      final rawTracks = normalizedTracksByAlbumId[trimmedId] ?? const <Track>[];
      final localSeenIds = <String>{};
      final localSeenInstances = Set<Track>.identity();
      for (final track in rawTracks) {
        final trackId = track.id.trim();
        if (trackId.isNotEmpty) {
          if (!localSeenIds.add(trackId)) continue;
          assignedTrackIds.add(trackId);
        } else {
          if (!localSeenInstances.add(track)) continue;
          if (assignedTrackInstances.add(track)) {
            final sig = _emptyTrackSignature(track);
            assignedEmptySignatureCounts[sig] =
                (assignedEmptySignatureCounts[sig] ?? 0) + 1;
          }
        }
        albumTracks.add(track);
      }
    } else {
      final normalizedTitle = album.title.trim().toLowerCase();
      if (normalizedTitle.isNotEmpty) {
        fallbackTitleToIndices
            .putIfAbsent(normalizedTitle, () => <int>[])
            .add(albumEntries.length);
      }
    }

    albumEntries.add(
      _MutableAlbumEntry(
        album: album,
        tracks: albumTracks,
        hasAuthoritativeTracks: hasExplicitList,
      ),
    );
  }

  final singles = <Track>[];
  final seenTrackIds = <String>{};
  final seenTrackInstances = Set<Track>.identity();

  for (final track in data.tracks) {
    final trackId = track.id.trim();
    if (trackId.isNotEmpty) {
      if (!seenTrackIds.add(trackId)) continue;
      if (assignedTrackIds.contains(trackId)) continue;
    } else {
      if (!seenTrackInstances.add(track)) continue;
      final sig = _emptyTrackSignature(track);
      final remaining = assignedEmptySignatureCounts[sig] ?? 0;
      if (assignedTrackInstances.contains(track) || remaining > 0) {
        if (remaining > 1) {
          assignedEmptySignatureCounts[sig] = remaining - 1;
        } else {
          assignedEmptySignatureCounts.remove(sig);
        }
        continue;
      }
    }

    final normalizedAlbum = track.album.trim().toLowerCase();
    final candidates = normalizedAlbum.isNotEmpty
        ? fallbackTitleToIndices[normalizedAlbum]
        : null;
    final fallbackIndex = candidates != null
        ? _selectFallbackAlbumIndex(track, candidates, albumEntries)
        : null;
    if (fallbackIndex != null) {
      albumEntries[fallbackIndex].tracks.add(track);
      if (trackId.isNotEmpty) {
        assignedTrackIds.add(trackId);
      } else {
        assignedTrackInstances.add(track);
      }
      continue;
    }

    singles.add(track);
  }

  final indexed = <({int index, ArtistReleaseItem item})>[];
  for (final entry in albumEntries) {
    indexed.add((
      index: indexed.length,
      item: ArtistAlbumRelease(
        album: entry.album,
        tracks: List<Track>.unmodifiable(entry.tracks),
        hasAuthoritativeTracks: entry.hasAuthoritativeTracks,
      ),
    ));
  }
  for (final single in singles) {
    indexed.add((
      index: indexed.length,
      item: ArtistSingleRelease(track: single),
    ));
  }

  indexed.sort((a, b) {
    final dateA = _releaseSortKey(a.item);
    final dateB = _releaseSortKey(b.item);
    final hasDateA = dateA.year > 0;
    final hasDateB = dateB.year > 0;
    if (hasDateA != hasDateB) {
      return hasDateA ? -1 : 1;
    }
    final yearCmp = dateB.year.compareTo(dateA.year);
    if (yearCmp != 0) return yearCmp;
    final monthCmp = dateB.month.compareTo(dateA.month);
    if (monthCmp != 0) return monthCmp;
    final dayCmp = dateB.day.compareTo(dateA.day);
    if (dayCmp != 0) return dayCmp;
    return a.index.compareTo(b.index);
  });

  return [for (final entry in indexed) entry.item];
}

class _MutableAlbumEntry {
  final Album album;
  final List<Track> tracks;
  final bool hasAuthoritativeTracks;

  _MutableAlbumEntry({
    required this.album,
    required this.tracks,
    required this.hasAuthoritativeTracks,
  });
}

({int year, int month, int day}) _releaseSortKey(ArtistReleaseItem item) {
  return switch (item) {
    ArtistAlbumRelease(:final album) => (
      year: album.releaseYear ?? 0,
      month: album.releaseMonth ?? 0,
      day: album.releaseDay ?? 0,
    ),
    ArtistSingleRelease(:final track) => (
      year: track.recordingYear ?? 0,
      month: track.recordingMonth ?? 0,
      day: track.recordingDay ?? 0,
    ),
  };
}

/// Builds the canonical context menu items for an [Artist] across card, list,
/// and split detail surfaces.
List<Widget> buildArtistContextMenuItems({
  required BuildContext context,
  required Artist artist,
  required LyraThemeTokens tokens,
  VoidCallback? onPlayNext,
  VoidCallback? onAddToQueue,
  VoidCallback? onManageTags,
  VoidCallback? onManageArtwork,
  VoidCallback? onRename,
  VoidCallback? onSplitArtist,
  VoidCallback? onDelete,
}) {
  final items = <Widget>[
    if (onPlayNext != null)
      ShadContextMenuItem(
        leading: const Icon(LucideIcons.listStart, size: 16.0),
        onPressed: onPlayNext,
        child: const Text('Play Next'),
      ),
    if (onAddToQueue != null)
      ShadContextMenuItem(
        leading: const Icon(LucideIcons.listEnd, size: 16.0),
        onPressed: onAddToQueue,
        child: const Text('Add to Queue'),
      ),
    if (onManageTags != null)
      ShadContextMenuItem(
        leading: const Icon(LucideIcons.tag, size: 16.0),
        onPressed: onManageTags,
        child: const Text('Manage Tags...'),
      ),
    if (onManageArtwork != null)
      buildManageArtworkContextMenuItem(
        onManageArtwork: onManageArtwork,
        label: 'Edit Images...',
      ),
    if (artist.id.isNotEmpty)
      ShadContextMenuItem(
        leading: const Icon(LucideIcons.copy, size: 16.0),
        onPressed: () => copyEntityHashToClipboard(
          context,
          value: artist.id,
          label: 'Artist Hash',
        ),
        child: Text('Copy Hash (${shortEntityHash(artist.id)})'),
      ),
    if (onRename != null)
      ShadContextMenuItem(
        leading: const Icon(LucideIcons.pencil, size: 16.0),
        onPressed: onRename,
        child: const Text('Rename...'),
      ),
    if (onSplitArtist != null)
      ShadContextMenuItem(
        leading: const Icon(LucideIcons.gitFork, size: 16.0),
        onPressed: onSplitArtist,
        child: const Text('Split / Normalize Artist...'),
      ),
  ];
  if (onDelete != null) {
    if (items.isNotEmpty) {
      items.add(buildContextMenuDivider(tokens));
    }
    items.add(
      ShadContextMenuItem(
        leading: Icon(
          LucideIcons.trash2,
          size: 16.0,
          color: tokens.destructive,
        ),
        onPressed: onDelete,
        child: Text('Delete...', style: TextStyle(color: tokens.destructive)),
      ),
    );
  }
  return items;
}

List<Widget> _buildAlbumContextMenuItems({
  required BuildContext context,
  required Album album,
  required LyraThemeTokens tokens,
  VoidCallback? onPlayNext,
  VoidCallback? onAddToQueue,
  VoidCallback? onManageTags,
  VoidCallback? onManageArtwork,
  VoidCallback? onEdit,
  VoidCallback? onDelete,
}) {
  final items = <Widget>[
    if (onPlayNext != null)
      ShadContextMenuItem(
        leading: const Icon(LucideIcons.listStart, size: 16.0),
        onPressed: onPlayNext,
        child: const Text('Play Next'),
      ),
    if (onAddToQueue != null)
      ShadContextMenuItem(
        leading: const Icon(LucideIcons.listEnd, size: 16.0),
        onPressed: onAddToQueue,
        child: const Text('Add to Queue'),
      ),
    if (onManageTags != null)
      ShadContextMenuItem(
        leading: const Icon(LucideIcons.tag, size: 16.0),
        onPressed: onManageTags,
        child: const Text('Manage Tags...'),
      ),
    if (onManageArtwork != null)
      buildManageArtworkContextMenuItem(onManageArtwork: onManageArtwork),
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
    if (onEdit != null)
      ShadContextMenuItem(
        leading: const Icon(LucideIcons.pencil, size: 16.0),
        onPressed: onEdit,
        child: const Text('Edit...'),
      ),
  ];
  if (onDelete != null) {
    if (items.isNotEmpty) {
      items.add(buildContextMenuDivider(tokens));
    }
    items.add(
      ShadContextMenuItem(
        leading: Icon(
          LucideIcons.trash2,
          size: 16.0,
          color: tokens.destructive,
        ),
        onPressed: onDelete,
        child: Text('Delete...', style: TextStyle(color: tokens.destructive)),
      ),
    );
  }
  return items;
}

List<Widget> _buildSingleTrackContextMenuItems({
  required BuildContext context,
  required Track track,
  VoidCallback? onPlayNext,
  VoidCallback? onAddToQueue,
  VoidCallback? onInspectAudio,
  VoidCallback? onManageTags,
  VoidCallback? onAssignWork,
}) {
  return [
    if (onPlayNext != null)
      ShadContextMenuItem(
        leading: const Icon(LucideIcons.listStart, size: 16.0),
        onPressed: onPlayNext,
        child: const Text('Play Next'),
      ),
    if (onAddToQueue != null)
      ShadContextMenuItem(
        leading: const Icon(LucideIcons.listEnd, size: 16.0),
        onPressed: onAddToQueue,
        child: const Text('Add to Queue'),
      ),
    if (onInspectAudio != null)
      ShadContextMenuItem(
        leading: const Icon(LucideIcons.info, size: 16.0),
        onPressed: onInspectAudio,
        child: const Text('Inspect Audio...'),
      ),
    if (onManageTags != null)
      ShadContextMenuItem(
        leading: const Icon(LucideIcons.tag, size: 16.0),
        onPressed: onManageTags,
        child: const Text('Manage Tags...'),
      ),
    if (onAssignWork != null)
      ShadContextMenuItem(
        leading: const Icon(LucideIcons.bookOpen, size: 16.0),
        onPressed: onAssignWork,
        child: const Text('Assign Work...'),
      ),
    if (track.id.isNotEmpty)
      ShadContextMenuItem(
        leading: const Icon(LucideIcons.copy, size: 16.0),
        onPressed: () => copyEntityHashToClipboard(
          context,
          value: track.id,
          label: 'Track Hash',
        ),
        child: Text('Copy Hash (${shortEntityHash(track.id)})'),
      ),
  ];
}

String _formatAlbumSubtitle(
  Album album,
  List<Track> tracks, {
  bool hasAuthoritativeTracks = false,
}) {
  final date = (album.releaseYear ?? 0) > 0 ? album.formattedReleaseDate : '';
  final count = hasAuthoritativeTracks
      ? tracks.length
      : (tracks.isNotEmpty ? tracks.length : album.trackCount);
  final countLabel = count > 0
      ? '$count ${count == 1 ? 'track' : 'tracks'}'
      : '';
  if (date.isNotEmpty && countLabel.isNotEmpty) {
    return '$date • $countLabel';
  }
  if (date.isNotEmpty) return date;
  if (countLabel.isNotEmpty) return countLabel;
  return 'Album';
}

final RegExp _trailingSingleTagPattern = RegExp(
  r'(?:^|[\s\-–—(\[])single[)\]]?$',
  caseSensitive: false,
);

String _formatSingleSubtitle(Track track) {
  final alreadyLabeledSingle = _trailingSingleTagPattern.hasMatch(
    track.displayTitle.trim(),
  );
  if (track.recordingYear != null && track.recordingYear! > 0) {
    return alreadyLabeledSingle
        ? '${track.recordingYear}'
        : '${track.recordingYear} • Single';
  }
  if (track.durationMs != null && track.durationMs! > 0) {
    return alreadyLabeledSingle
        ? track.formattedDuration
        : 'Single • ${track.formattedDuration}';
  }
  return 'Single';
}

/// Secondary pane displayed beside the artist table in Split View, presenting
/// an Apple Music–inspired square cover gallery of albums and standalone singles.
class ArtistSplitDetailPane extends StatefulWidget {
  final Artist artist;
  final ArtistSplitData data;
  final MusicService? musicService;
  final LyraThemeTokens tokens;
  final VoidCallback? onOpenArtistDetail;
  final VoidCallback? onPlayAll;
  final VoidCallback? onShuffleAll;
  final VoidCallback? onPlayNextArtist;
  final VoidCallback? onAddToQueueArtist;
  final VoidCallback? onManageArtistTags;
  final VoidCallback? onManageArtistArtwork;
  final VoidCallback? onRenameArtist;
  final VoidCallback? onSplitArtist;
  final VoidCallback? onDeleteArtist;
  final ValueChanged<Album>? onAlbumSelected;
  final void Function(Album album, List<Track> tracks)? onPlayAlbum;
  final ValueChanged<Album>? onPlayNextAlbum;
  final ValueChanged<Album>? onAddToQueueAlbum;
  final ValueChanged<Album>? onManageAlbumTags;
  final ValueChanged<Album>? onManageAlbumArtwork;
  final ValueChanged<Album>? onEditAlbum;
  final ValueChanged<Album>? onDeleteAlbum;
  final void Function(Track track, List<Track> contextTracks)? onPlayTrack;
  final ValueChanged<Track>? onPlayNextTrack;
  final ValueChanged<Track>? onAddToQueueTrack;
  final ValueChanged<Track>? onInspectAudio;
  final ValueChanged<Track>? onManageTrackTags;
  final ValueChanged<Track>? onAssignTrackWork;
  final Track? currentTrack;
  final bool isPlaying;
  final VoidCallback? onTogglePlay;

  const ArtistSplitDetailPane({
    super.key,
    required this.artist,
    required this.data,
    this.musicService,
    required this.tokens,
    this.onOpenArtistDetail,
    this.onPlayAll,
    this.onShuffleAll,
    this.onPlayNextArtist,
    this.onAddToQueueArtist,
    this.onManageArtistTags,
    this.onManageArtistArtwork,
    this.onRenameArtist,
    this.onSplitArtist,
    this.onDeleteArtist,
    this.onAlbumSelected,
    this.onPlayAlbum,
    this.onPlayNextAlbum,
    this.onAddToQueueAlbum,
    this.onManageAlbumTags,
    this.onManageAlbumArtwork,
    this.onEditAlbum,
    this.onDeleteAlbum,
    this.onPlayTrack,
    this.onPlayNextTrack,
    this.onAddToQueueTrack,
    this.onInspectAudio,
    this.onManageTrackTags,
    this.onAssignTrackWork,
    this.currentTrack,
    this.isPlaying = false,
    this.onTogglePlay,
  });

  @override
  State<ArtistSplitDetailPane> createState() => _ArtistSplitDetailPaneState();
}

class _ArtistSplitDetailPaneState extends State<ArtistSplitDetailPane> {
  final ScrollController _scrollController = ScrollController();
  late List<ArtistReleaseItem> _releases;
  int _albumCount = 0;
  int _singleCount = 0;

  @override
  void initState() {
    super.initState();
    _syncReleases();
  }

  void _syncReleases() {
    _releases = resolveArtistSplitReleases(widget.data);
    var albums = 0;
    var singles = 0;
    for (final item in _releases) {
      if (item is ArtistAlbumRelease) {
        albums++;
      } else {
        singles++;
      }
    }
    _albumCount = albums;
    _singleCount = singles;
  }

  @override
  void didUpdateWidget(covariant ArtistSplitDetailPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.data, widget.data)) {
      _syncReleases();
    }
    if (oldWidget.artist.id != widget.artist.id) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          LyraContextMenuCoordinator.hideActive();
        }
      });
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0.0);
      }
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final artist = widget.artist;
    final data = widget.data;
    final releases = _releases;
    final albumCount = _albumCount;
    final singleCount = _singleCount;
    final summaryParts = <String>[
      if (albumCount > 0) '$albumCount ${albumCount == 1 ? 'album' : 'albums'}',
      if (singleCount > 0)
        '$singleCount ${singleCount == 1 ? 'single' : 'singles'}',
    ];
    final hasArtistMenu =
        widget.onPlayNextArtist != null ||
        widget.onAddToQueueArtist != null ||
        widget.onManageArtistTags != null ||
        widget.onManageArtistArtwork != null ||
        widget.onRenameArtist != null ||
        widget.onSplitArtist != null ||
        widget.onDeleteArtist != null ||
        artist.id.isNotEmpty;

    return Column(
      key: const Key('artists_split_detail_pane'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Header bar mirroring Apple Music desktop artist pane
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: LyraSpacing.xl,
            vertical: LyraSpacing.md,
          ),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: tokens.borderSubtle, width: 1.0),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _ArtistTitleLink(
                      key: const Key('artist_split_open_detail_button'),
                      title: artist.displayName,
                      tokens: tokens,
                      onTap: widget.onOpenArtistDetail,
                    ),
                    if (summaryParts.isNotEmpty) ...[
                      const SizedBox(height: 2.0),
                      Text(
                        summaryParts.join(' • '),
                        style: LyraTypography.small(
                          tokens,
                        ).copyWith(color: tokens.textMuted),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: LyraSpacing.md),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _SplitHeaderIconButton(
                    key: const Key('artist_split_play_all_button'),
                    icon: LucideIcons.play,
                    iconOffset: const Offset(1.0, 0.0),
                    tooltip: 'Play All',
                    tokens: tokens,
                    onTap: data.tracks.isNotEmpty ? widget.onPlayAll : null,
                  ),
                  const SizedBox(width: LyraSpacing.xs),
                  _SplitHeaderIconButton(
                    key: const Key('artist_split_shuffle_all_button'),
                    icon: LucideIcons.shuffle,
                    tooltip: 'Shuffle All',
                    tokens: tokens,
                    onTap: data.tracks.isNotEmpty ? widget.onShuffleAll : null,
                  ),
                  if (hasArtistMenu) ...[
                    const SizedBox(width: LyraSpacing.xs),
                    _SplitPopupMenuButton(
                      buttonKey: const Key('artist_split_more_button'),
                      tooltip: 'More Actions',
                      tokens: tokens,
                      isOverlayStyle: false,
                      itemsBuilder: (menuContext) =>
                          buildArtistContextMenuItems(
                            context: menuContext,
                            artist: artist,
                            tokens: tokens,
                            onPlayNext: widget.onPlayNextArtist,
                            onAddToQueue: widget.onAddToQueueArtist,
                            onManageTags: widget.onManageArtistTags,
                            onManageArtwork: widget.onManageArtistArtwork,
                            onRename: widget.onRenameArtist,
                            onSplitArtist: widget.onSplitArtist,
                            onDelete: widget.onDeleteArtist,
                          ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),

        // Releases gallery (albums + standalone singles)
        Expanded(
          child: releases.isEmpty
              ? Center(
                  key: const Key('artist_split_empty_state'),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(LyraSpacing.xl),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          LucideIcons.disc,
                          size: 40.0,
                          color: tokens.textMuted,
                        ),
                        const SizedBox(height: LyraSpacing.md),
                        Text(
                          'No albums or singles',
                          style: LyraTypography.h4(tokens),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: LyraSpacing.xs),
                        Text(
                          'Tracks and albums by this artist will appear here.',
                          style: LyraTypography.muted(tokens),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                )
              : NotificationListener<ScrollStartNotification>(
                  onNotification: (_) {
                    LyraContextMenuCoordinator.hideActive();
                    return false;
                  },
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final textScaler = MediaQuery.textScalerOf(context);
                      const horizontalPadding = LyraSpacing.xl;
                      const spacing = LyraSpacing.lg;
                      const maxTileWidth = 220.0;
                      final availableWidth = math.max(
                        120.0,
                        constraints.maxWidth - horizontalPadding * 2,
                      );
                      final crossAxisCount =
                          ((availableWidth + spacing) /
                                  (maxTileWidth + spacing))
                              .ceil()
                              .clamp(1, 6);
                      final tileWidth =
                          (availableWidth - spacing * (crossAxisCount - 1)) /
                          crossAxisCount;
                      final titleHeight = (textScaler.scale(13.0) * 1.35)
                          .ceilToDouble();
                      final subtitleHeight = (textScaler.scale(12.0) * 1.35)
                          .ceilToDouble();
                      final labelBlockHeight =
                          LyraSpacing.sm +
                          titleHeight +
                          2.0 +
                          subtitleHeight +
                          6.0;
                      final mainAxisExtent = tileWidth + labelBlockHeight;

                      return Scrollbar(
                        controller: _scrollController,
                        child: GridView.builder(
                          key: const Key('artist_split_releases_grid'),
                          controller: _scrollController,
                          padding: const EdgeInsets.fromLTRB(
                            horizontalPadding,
                            LyraSpacing.lg,
                            horizontalPadding,
                            LyraSpacing.xl,
                          ),
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: crossAxisCount,
                                crossAxisSpacing: spacing,
                                mainAxisSpacing: LyraSpacing.xl,
                                mainAxisExtent: mainAxisExtent,
                              ),
                          itemCount: releases.length,
                          itemBuilder: (context, index) {
                            final release = releases[index];
                            return switch (release) {
                              ArtistAlbumRelease(
                                :final album,
                                :final tracks,
                                :final hasAuthoritativeTracks,
                              ) =>
                                _ArtistReleaseTile(
                                  key: ValueKey(
                                    album.id.isNotEmpty
                                        ? 'artist_split_album_item_${album.id}'
                                        : 'artist_split_album_idx_$index',
                                  ),
                                  tileKey: Key(
                                    album.id.isNotEmpty
                                        ? 'artist_split_album_${album.id}'
                                        : 'artist_split_album_idx_$index',
                                  ),
                                  playButtonKey: Key(
                                    album.id.isNotEmpty
                                        ? 'artist_split_play_album_${album.id}'
                                        : 'artist_split_play_album_idx_$index',
                                  ),
                                  menuButtonKey: Key(
                                    album.id.isNotEmpty
                                        ? 'artist_split_menu_album_${album.id}'
                                        : 'artist_split_menu_album_idx_$index',
                                  ),
                                  showMenuButton:
                                      album.id.isNotEmpty ||
                                      widget.onPlayNextAlbum != null ||
                                      widget.onAddToQueueAlbum != null ||
                                      widget.onManageAlbumTags != null ||
                                      widget.onManageAlbumArtwork != null ||
                                      widget.onEditAlbum != null ||
                                      widget.onDeleteAlbum != null,
                                  title: album.displayTitle,
                                  subtitle: _formatAlbumSubtitle(
                                    album,
                                    tracks,
                                    hasAuthoritativeTracks:
                                        hasAuthoritativeTracks,
                                  ),
                                  playTooltip: 'Play ${album.displayTitle}',
                                  coverEntityKey: album.id.isNotEmpty
                                      ? 'album:${album.id}'
                                      : null,
                                  coverLoader:
                                      widget.musicService != null &&
                                          album.id.isNotEmpty
                                      ? () => widget.musicService!
                                            .getAlbumCover(album.id)
                                      : null,
                                  revisionListenable:
                                      widget.musicService?.coverRevision,
                                  placeholderColor: album.coverColor,
                                  placeholderIcon: LucideIcons.disc,
                                  placeholderIconColor:
                                      (album.coverColor.computeLuminance() > 0.5
                                              ? (tokens.isDark
                                                    ? tokens.background
                                                    : tokens.text)
                                              : (tokens.isDark
                                                    ? tokens.text
                                                    : tokens.background))
                                          .withValues(alpha: 0.45),
                                  isActivePlaying: false,
                                  isCurrentItem: false,
                                  tokens: tokens,
                                  onTap: widget.onAlbumSelected != null
                                      ? () => widget.onAlbumSelected!(album)
                                      : null,
                                  onPlay:
                                      widget.onPlayAlbum != null &&
                                          tracks.isNotEmpty
                                      ? () => widget.onPlayAlbum!(album, tracks)
                                      : null,
                                  menuItemsBuilder: (menuContext) =>
                                      _buildAlbumContextMenuItems(
                                        context: menuContext,
                                        album: album,
                                        tokens: tokens,
                                        onPlayNext:
                                            widget.onPlayNextAlbum != null
                                            ? () =>
                                                  widget.onPlayNextAlbum!(album)
                                            : null,
                                        onAddToQueue:
                                            widget.onAddToQueueAlbum != null
                                            ? () => widget.onAddToQueueAlbum!(
                                                album,
                                              )
                                            : null,
                                        onManageTags:
                                            widget.onManageAlbumTags != null
                                            ? () => widget.onManageAlbumTags!(
                                                album,
                                              )
                                            : null,
                                        onManageArtwork:
                                            widget.onManageAlbumArtwork != null
                                            ? () =>
                                                  widget.onManageAlbumArtwork!(
                                                    album,
                                                  )
                                            : null,
                                        onEdit: widget.onEditAlbum != null
                                            ? () => widget.onEditAlbum!(album)
                                            : null,
                                        onDelete: widget.onDeleteAlbum != null
                                            ? () => widget.onDeleteAlbum!(album)
                                            : null,
                                      ),
                                ),
                              ArtistSingleRelease(:final track) => () {
                                final isCurrent =
                                    track.id.isNotEmpty &&
                                    widget.currentTrack?.id == track.id;
                                final isActivePlaying =
                                    isCurrent && widget.isPlaying;
                                final VoidCallback? onPlaySingle =
                                    isCurrent && widget.onTogglePlay != null
                                    ? widget.onTogglePlay
                                    : (widget.onPlayTrack != null
                                          ? () => widget.onPlayTrack!(
                                              track,
                                              data.tracks,
                                            )
                                          : null);
                                return _ArtistReleaseTile(
                                  key: ValueKey(
                                    track.id.isNotEmpty
                                        ? 'artist_split_single_item_${track.id}'
                                        : 'artist_split_single_idx_$index',
                                  ),
                                  tileKey: Key(
                                    track.id.isNotEmpty
                                        ? 'artist_split_single_${track.id}'
                                        : 'artist_split_single_idx_$index',
                                  ),
                                  playButtonKey: Key(
                                    track.id.isNotEmpty
                                        ? 'artist_split_play_single_${track.id}'
                                        : 'artist_split_play_single_idx_$index',
                                  ),
                                  menuButtonKey: Key(
                                    track.id.isNotEmpty
                                        ? 'artist_split_menu_single_${track.id}'
                                        : 'artist_split_menu_single_idx_$index',
                                  ),
                                  showMenuButton:
                                      track.id.isNotEmpty ||
                                      widget.onPlayNextTrack != null ||
                                      widget.onAddToQueueTrack != null ||
                                      widget.onInspectAudio != null ||
                                      widget.onManageTrackTags != null ||
                                      widget.onAssignTrackWork != null,
                                  title: track.displayTitle,
                                  subtitle: _formatSingleSubtitle(track),
                                  playTooltip: isActivePlaying
                                      ? 'Pause ${track.displayTitle}'
                                      : 'Play ${track.displayTitle}',
                                  coverEntityKey: track.id.isNotEmpty
                                      ? 'track:${track.id}'
                                      : null,
                                  coverLoader:
                                      widget.musicService != null &&
                                          track.id.isNotEmpty
                                      ? () => widget.musicService!
                                            .getTrackCover(track.id)
                                      : null,
                                  revisionListenable:
                                      widget.musicService?.coverRevision,
                                  placeholderColor: tokens.secondary,
                                  placeholderIcon: LucideIcons.music,
                                  placeholderIconColor: tokens.textMuted,
                                  isActivePlaying: isActivePlaying,
                                  isCurrentItem: isCurrent,
                                  tokens: tokens,
                                  onTap: onPlaySingle,
                                  onPlay: onPlaySingle,
                                  menuItemsBuilder: (menuContext) =>
                                      _buildSingleTrackContextMenuItems(
                                        context: menuContext,
                                        track: track,
                                        onPlayNext:
                                            widget.onPlayNextTrack != null
                                            ? () =>
                                                  widget.onPlayNextTrack!(track)
                                            : null,
                                        onAddToQueue:
                                            widget.onAddToQueueTrack != null
                                            ? () => widget.onAddToQueueTrack!(
                                                track,
                                              )
                                            : null,
                                        onInspectAudio:
                                            widget.onInspectAudio != null
                                            ? () =>
                                                  widget.onInspectAudio!(track)
                                            : null,
                                        onManageTags:
                                            widget.onManageTrackTags != null
                                            ? () => widget.onManageTrackTags!(
                                                track,
                                              )
                                            : null,
                                        onAssignWork:
                                            widget.onAssignTrackWork != null
                                            ? () => widget.onAssignTrackWork!(
                                                track,
                                              )
                                            : null,
                                      ),
                                );
                              }(),
                            };
                          },
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}

class _ArtistTitleLink extends StatefulWidget {
  final String title;
  final LyraThemeTokens tokens;
  final VoidCallback? onTap;

  const _ArtistTitleLink({
    super.key,
    required this.title,
    required this.tokens,
    this.onTap,
  });

  @override
  State<_ArtistTitleLink> createState() => _ArtistTitleLinkState();
}

class _ArtistTitleLinkState extends State<_ArtistTitleLink> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'artist_split_title_link');
  bool _isHovered = false;
  bool _isFocused = false;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final interactive = widget.onTap != null;
    final highlighted = _isHovered || _isFocused;

    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            widget.title,
            style: LyraTypography.h3(tokens).copyWith(fontSize: 20.0),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (interactive) ...[
          const SizedBox(width: 2.0),
          Icon(
            LucideIcons.chevronRight,
            size: 18.0,
            color: highlighted ? tokens.text : tokens.textMuted,
          ),
        ],
      ],
    );

    if (!interactive) {
      return content;
    }

    return Semantics(
      button: true,
      label: 'Open ${widget.title}',
      onTap: widget.onTap,
      child: LyraTooltip(
        message: 'Open artist page',
        child: MouseRegion(
          opaque: false,
          onEnter: (_) {
            if (_isHovered != true) setState(() => _isHovered = true);
          },
          onExit: (_) {
            if (_isHovered != false) setState(() => _isHovered = false);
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
                  widget.onTap!();
                  return null;
                },
              ),
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 4.0,
                  vertical: 1.0,
                ),
                decoration: BoxDecoration(
                  color: highlighted
                      ? tokens.itemHoverBackground
                      : tokens.itemHoverTransparent,
                  borderRadius: LyraRadius.smRadius,
                  border: _isFocused
                      ? tokens.focusedRingBorder(width: 1.5)
                      : tokens.unfocusedRingBorder(width: 1.5),
                ),
                child: content,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SplitHeaderIconButton extends StatefulWidget {
  final IconData icon;
  final Offset iconOffset;
  final String tooltip;
  final LyraThemeTokens tokens;
  final VoidCallback? onTap;

  const _SplitHeaderIconButton({
    super.key,
    required this.icon,
    this.iconOffset = Offset.zero,
    required this.tooltip,
    required this.tokens,
    this.onTap,
  });

  @override
  State<_SplitHeaderIconButton> createState() => _SplitHeaderIconButtonState();
}

class _SplitHeaderIconButtonState extends State<_SplitHeaderIconButton> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'split_header_icon_btn');
  bool _isHovered = false;
  bool _isFocused = false;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final enabled = widget.onTap != null;
    final highlighted = enabled && (_isHovered || _isFocused);

    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.tooltip,
      onTap: widget.onTap,
      child: LyraTooltip(
        message: widget.tooltip,
        child: MouseRegion(
          opaque: false,
          onEnter: (_) {
            if (_isHovered != true) setState(() => _isHovered = true);
          },
          onExit: (_) {
            if (_isHovered != false) setState(() => _isHovered = false);
          },
          child: FocusableActionDetector(
            focusNode: _focusNode,
            enabled: enabled,
            mouseCursor: enabled
                ? SystemMouseCursors.click
                : SystemMouseCursors.basic,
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
                  if (!enabled || !_focusNode.hasPrimaryFocus) return null;
                  widget.onTap!();
                  return null;
                },
              ),
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: enabled ? widget.onTap : null,
              child: Container(
                width: 28.0,
                height: 28.0,
                decoration: BoxDecoration(
                  color: highlighted
                      ? tokens.itemHoverBackground
                      : tokens.itemHoverTransparent,
                  shape: BoxShape.circle,
                  border: _isFocused && enabled
                      ? tokens.focusedRingBorder(width: 1.5)
                      : Border.all(
                          color: tokens.border.withValues(
                            alpha: highlighted ? 0.7 : 0.0,
                          ),
                          width: 1.5,
                        ),
                ),
                child: Center(
                  child: Transform.translate(
                    offset: widget.iconOffset,
                    child: Icon(
                      widget.icon,
                      size: 14.0,
                      color: enabled
                          ? (highlighted ? tokens.text : tokens.textMuted)
                          : tokens.textMuted.withValues(alpha: 0.4),
                    ),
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

class _SplitOverlayIconButton extends StatefulWidget {
  final IconData icon;
  final Offset iconOffset;
  final String tooltip;
  final LyraThemeTokens tokens;
  final bool emphasizeAccent;
  final VoidCallback onTap;
  final ValueChanged<bool>? onInteractionChanged;

  const _SplitOverlayIconButton({
    super.key,
    required this.icon,
    this.iconOffset = Offset.zero,
    required this.tooltip,
    required this.tokens,
    this.emphasizeAccent = false,
    required this.onTap,
    this.onInteractionChanged,
  });

  @override
  State<_SplitOverlayIconButton> createState() =>
      _SplitOverlayIconButtonState();
}

class _SplitOverlayIconButtonState extends State<_SplitOverlayIconButton> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'split_overlay_icon_btn');
  bool _isHovered = false;
  bool _isFocused = false;

  void _notifyInteraction() {
    widget.onInteractionChanged?.call(_isHovered || _isFocused);
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final highlighted = _isHovered || _isFocused;
    final scrimBase = tokens.isDark ? tokens.background : tokens.text;
    final scrimInk = tokens.isDark ? tokens.text : tokens.background;
    final bgColor = widget.emphasizeAccent
        ? tokens.primary
        : scrimBase.withValues(alpha: highlighted ? 0.92 : 0.80);
    final fgColor = widget.emphasizeAccent
        ? tokens.primaryForeground
        : scrimInk;

    return Semantics(
      button: true,
      label: widget.tooltip,
      onTap: widget.onTap,
      child: LyraTooltip(
        message: widget.tooltip,
        child: MouseRegion(
          opaque: false,
          onEnter: (_) {
            if (_isHovered != true) {
              setState(() => _isHovered = true);
              _notifyInteraction();
            }
          },
          onExit: (_) {
            if (_isHovered != false) {
              setState(() => _isHovered = false);
              _notifyInteraction();
            }
          },
          child: FocusableActionDetector(
            focusNode: _focusNode,
            mouseCursor: SystemMouseCursors.click,
            onShowFocusHighlight: (focused) {
              if (_isFocused != focused) {
                setState(() => _isFocused = focused);
                _notifyInteraction();
              }
            },
            shortcuts: const <ShortcutActivator, Intent>{
              SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
              SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
            },
            actions: <Type, Action<Intent>>{
              ActivateIntent: CallbackAction<ActivateIntent>(
                onInvoke: (_) {
                  if (!_focusNode.hasPrimaryFocus) return null;
                  widget.onTap();
                  return null;
                },
              ),
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              child: Container(
                width: 32.0,
                height: 32.0,
                decoration: BoxDecoration(
                  color: bgColor,
                  shape: BoxShape.circle,
                  border: _isFocused
                      ? tokens.focusedRingBorder(width: 1.5)
                      : Border.all(
                          color: scrimInk.withValues(alpha: 0.24),
                          width: 1.0,
                        ),
                ),
                child: Center(
                  child: Transform.translate(
                    offset: widget.iconOffset,
                    child: Icon(widget.icon, size: 14.0, color: fgColor),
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

/// Primary-click menu trigger synchronized with [LyraContextMenuCoordinator].
class _SplitPopupMenuButton extends StatefulWidget {
  final Key? buttonKey;
  final String tooltip;
  final LyraThemeTokens tokens;
  final bool isOverlayStyle;
  final List<Widget> Function(BuildContext context) itemsBuilder;
  final ValueChanged<bool>? onInteractionChanged;

  const _SplitPopupMenuButton({
    this.buttonKey,
    required this.tooltip,
    required this.tokens,
    required this.isOverlayStyle,
    required this.itemsBuilder,
    this.onInteractionChanged,
  });

  @override
  State<_SplitPopupMenuButton> createState() => _SplitPopupMenuButtonState();
}

class _SplitPopupMenuButtonState extends State<_SplitPopupMenuButton> {
  final GlobalKey _anchorKey = GlobalKey();
  ShadContextMenuController? _controller;
  Offset? _anchorOffset;
  bool _isMenuMounted = false;
  bool _isMenuOpen = false;
  bool _isButtonInteracting = false;
  bool _wasOpenOnPointerDown = false;
  List<Widget>? _activeItems;
  Timer? _unmountTimer;

  void _notifyInteraction() {
    final active = _isMenuOpen || _isButtonInteracting;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          widget.onInteractionChanged?.call(
            _isMenuOpen || _isButtonInteracting,
          );
        }
      });
      return;
    }
    widget.onInteractionChanged?.call(active);
  }

  Duration _resolveReverseDuration(BuildContext context) {
    final perf =
        LyraDesignSystemScope.maybeOf(context)?.performance ??
        const LyraPerformanceConfig.high();
    final systemDisable = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return perf.duration(
      const Duration(milliseconds: 30),
      systemDisableAnimations: systemDisable,
    );
  }

  void _scheduleUnmountAfterClose() {
    _unmountTimer?.cancel();
    final reverseDuration = mounted
        ? _resolveReverseDuration(context)
        : Duration.zero;
    if (reverseDuration == Duration.zero) {
      void unmountNow() {
        if (mounted && _isMenuMounted && !(_controller?.isOpen ?? false)) {
          setState(() {
            _isMenuMounted = false;
            _activeItems = null;
          });
        }
      }

      if (SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        WidgetsBinding.instance.addPostFrameCallback((_) => unmountNow());
      } else {
        unmountNow();
      }
      return;
    }
    _unmountTimer = Timer(reverseDuration, () {
      if (mounted && _isMenuMounted && !(_controller?.isOpen ?? false)) {
        setState(() {
          _isMenuMounted = false;
          _activeItems = null;
        });
      }
    });
  }

  void _handleStateChange() {
    final controller = _controller;
    if (controller == null) return;
    _isMenuOpen = controller.isOpen;
    if (controller.isOpen) {
      _unmountTimer?.cancel();
      LyraContextMenuCoordinator.setActive(controller);
    } else {
      if (LyraContextMenuCoordinator.isActive(controller)) {
        LyraContextMenuCoordinator.hideActive();
      }
      _scheduleUnmountAfterClose();
    }
    _notifyInteraction();
  }

  void _toggleMenu() {
    final wasOpenOnDown = _wasOpenOnPointerDown;
    _wasOpenOnPointerDown = false;
    final existing = _controller;
    if (existing != null && existing.isOpen) {
      existing.hide();
      return;
    }
    if (wasOpenOnDown) {
      return;
    }

    final resolved = widget.itemsBuilder(context);
    if (resolved.isEmpty) return;

    final box = _anchorKey.currentContext?.findRenderObject() as RenderBox?;
    final globalOffset = box != null
        ? box.localToGlobal(Offset(box.size.width, box.size.height + 4.0))
        : Offset.zero;

    _unmountTimer?.cancel();
    final wasMounted = _isMenuMounted && _controller != null;
    final controller =
        _controller ??
        (ShadContextMenuController()..addListener(_handleStateChange));
    _controller = controller;

    setState(() {
      _anchorOffset = globalOffset;
      _activeItems = resolved;
      _isMenuMounted = true;
    });

    if (wasMounted) {
      controller.show();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _isMenuMounted && _controller == controller) {
          controller.show();
        }
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_isMenuMounted && !TickerMode.valuesOf(context).enabled) {
      _unmountTimer?.cancel();
      _isMenuMounted = false;
      _isMenuOpen = false;
      _activeItems = null;
      final controller = _controller;
      if (controller != null && controller.isOpen) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && controller.isOpen) {
            controller.hide();
          }
        });
      }
    }
  }

  @override
  void dispose() {
    _unmountTimer?.cancel();
    final controller = _controller;
    if (controller != null) {
      controller.removeListener(_handleStateChange);
      LyraContextMenuCoordinator.onDisposed(controller);
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final button = Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) {
        _wasOpenOnPointerDown = _controller?.isOpen ?? false;
      },
      onPointerCancel: (_) {
        _wasOpenOnPointerDown = false;
      },
      onPointerUp: (_) {
        if (_wasOpenOnPointerDown) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _wasOpenOnPointerDown = false;
          });
        }
      },
      child: KeyedSubtree(
        key: _anchorKey,
        child: widget.isOverlayStyle
            ? _SplitOverlayIconButton(
                key: widget.buttonKey,
                icon: LucideIcons.ellipsis,
                tooltip: widget.tooltip,
                tokens: widget.tokens,
                onTap: _toggleMenu,
                onInteractionChanged: (active) {
                  if (_isButtonInteracting != active) {
                    _isButtonInteracting = active;
                    _notifyInteraction();
                  }
                },
              )
            : _SplitHeaderIconButton(
                key: widget.buttonKey,
                icon: LucideIcons.ellipsis,
                tooltip: widget.tooltip,
                tokens: widget.tokens,
                onTap: _toggleMenu,
              ),
      ),
    );

    final resolvedItems = _isMenuMounted
        ? (_activeItems ?? const <Widget>[])
        : const <Widget>[];
    final shouldMountMenu =
        _isMenuMounted &&
        _controller != null &&
        _anchorOffset != null &&
        resolvedItems.isNotEmpty;

    // Mount ShadContextMenu as a positioned sibling instead of wrapping the
    // trigger to prevent GlobalKey deactivation/reparenting of descendant
    // Tooltip/OverlayPortal subtrees during layout callbacks.
    return Stack(
      alignment: Alignment.topLeft,
      fit: StackFit.passthrough,
      clipBehavior: Clip.none,
      children: [
        TapRegion(
          enabled: shouldMountMenu,
          groupId: shouldMountMenu ? kContextMenuGroupId : null,
          child: button,
        ),
        if (shouldMountMenu)
          Positioned(
            left: 0,
            top: 0,
            width: 0,
            height: 0,
            child: ShadContextMenu(
              controller: _controller,
              anchor: ShadGlobalAnchor(_anchorOffset!),
              constraints: const BoxConstraints(minWidth: 200.0),
              popoverReverseDuration: _resolveReverseDuration(context),
              items: resolvedItems,
              child: const SizedBox.shrink(),
            ),
          ),
      ],
    );
  }
}

class _ArtistReleaseTile extends StatefulWidget {
  final Key tileKey;
  final Key playButtonKey;
  final Key menuButtonKey;
  final bool showMenuButton;
  final String title;
  final String subtitle;
  final String playTooltip;
  final String? coverEntityKey;
  final Future<ImageAsset?> Function()? coverLoader;
  final Listenable? revisionListenable;
  final Color placeholderColor;
  final IconData placeholderIcon;
  final Color placeholderIconColor;
  final bool isActivePlaying;
  final bool isCurrentItem;
  final LyraThemeTokens tokens;
  final VoidCallback? onTap;
  final VoidCallback? onPlay;
  final List<Widget> Function(BuildContext context) menuItemsBuilder;

  const _ArtistReleaseTile({
    super.key,
    required this.tileKey,
    required this.playButtonKey,
    required this.menuButtonKey,
    this.showMenuButton = true,
    required this.title,
    required this.subtitle,
    required this.playTooltip,
    required this.coverEntityKey,
    required this.coverLoader,
    required this.revisionListenable,
    required this.placeholderColor,
    required this.placeholderIcon,
    required this.placeholderIconColor,
    required this.isActivePlaying,
    required this.isCurrentItem,
    required this.tokens,
    this.onTap,
    this.onPlay,
    required this.menuItemsBuilder,
  });

  @override
  State<_ArtistReleaseTile> createState() => _ArtistReleaseTileState();
}

class _ArtistReleaseTileState extends State<_ArtistReleaseTile> {
  late final FocusNode _tileFocusNode;
  bool _isHovered = false;
  bool _isFocused = false;
  bool _isPlayInteracting = false;
  bool _isMenuInteracting = false;

  @override
  void initState() {
    super.initState();
    _tileFocusNode = FocusNode(
      debugLabel: 'artist_release_tile',
      canRequestFocus: widget.onTap != null,
    );
  }

  @override
  void didUpdateWidget(covariant _ArtistReleaseTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    _tileFocusNode.canRequestFocus = widget.onTap != null;
  }

  @override
  void dispose() {
    _tileFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final perf =
        LyraDesignSystemScope.maybeOf(context)?.performance ??
        const LyraPerformanceConfig.high();
    final systemDisable = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final fadeDuration = perf.duration(
      LyraAnimation.fast,
      systemDisableAnimations: systemDisable,
    );
    final coverShadows = perf.shadows(const [
      BoxShadow(
        color: Color(0x33000000),
        blurRadius: 10.0,
        offset: Offset(0, 4),
      ),
    ]);
    final showOverlay =
        _isHovered || _isFocused || _isPlayInteracting || _isMenuInteracting;
    final showPlay = showOverlay || widget.isCurrentItem;

    final Border coverBorder = _isFocused
        ? tokens.focusedRingBorder(width: 1.5)
        : (widget.isCurrentItem
              ? Border.all(color: tokens.primary, width: 1.5)
              : Border.all(color: tokens.borderSubtle, width: 1.0));

    return RepaintBoundary(
      child: LyraEntityContextMenu(
        itemsBuilder: widget.menuItemsBuilder,
        child: Semantics(
          button: widget.onTap != null,
          label: '${widget.title}, ${widget.subtitle}',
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
              focusNode: _tileFocusNode,
              mouseCursor: widget.onTap != null
                  ? SystemMouseCursors.click
                  : SystemMouseCursors.basic,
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
                    if (widget.onTap == null ||
                        !_tileFocusNode.hasPrimaryFocus) {
                      return null;
                    }
                    widget.onTap!();
                    return null;
                  },
                ),
              },
              child: GestureDetector(
                key: widget.tileKey,
                behavior: HitTestBehavior.opaque,
                onTap: widget.onTap,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AspectRatio(
                      aspectRatio: 1.0,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: widget.placeholderColor,
                          borderRadius: LyraRadius.lgRadius,
                          boxShadow: coverShadows.isEmpty ? null : coverShadows,
                        ),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            LyraCoverImage(
                              entityKey: widget.coverEntityKey,
                              loader: widget.coverLoader,
                              revisionListenable: widget.revisionListenable,
                              borderRadius: LyraRadius.lgRadius,
                              fallback: LayoutBuilder(
                                builder: (context, constraints) {
                                  final iconSize = (constraints.maxWidth * 0.28)
                                      .clamp(24.0, 52.0);
                                  return Center(
                                    child: Icon(
                                      widget.placeholderIcon,
                                      size: iconSize,
                                      color: widget.placeholderIconColor,
                                    ),
                                  );
                                },
                              ),
                            ),
                            IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  borderRadius: LyraRadius.lgRadius,
                                  border: coverBorder,
                                ),
                              ),
                            ),
                            if (widget.onPlay != null)
                              Positioned(
                                left: LyraSpacing.sm,
                                bottom: LyraSpacing.sm,
                                child: IgnorePointer(
                                  ignoring: !showPlay,
                                  child: AnimatedOpacity(
                                    opacity: showPlay ? 1.0 : 0.0,
                                    duration: fadeDuration,
                                    curve: LyraAnimation.defaultCurve,
                                    child: _SplitOverlayIconButton(
                                      key: widget.playButtonKey,
                                      icon: widget.isActivePlaying
                                          ? LucideIcons.pause
                                          : LucideIcons.play,
                                      iconOffset: widget.isActivePlaying
                                          ? Offset.zero
                                          : const Offset(1.0, 0.0),
                                      tooltip: widget.playTooltip,
                                      tokens: tokens,
                                      emphasizeAccent: widget.isCurrentItem,
                                      onTap: widget.onPlay!,
                                      onInteractionChanged: (active) {
                                        if (_isPlayInteracting != active) {
                                          setState(
                                            () => _isPlayInteracting = active,
                                          );
                                        }
                                      },
                                    ),
                                  ),
                                ),
                              ),
                            if (widget.showMenuButton)
                              Positioned(
                                right: LyraSpacing.sm,
                                bottom: LyraSpacing.sm,
                                child: IgnorePointer(
                                  ignoring: !showOverlay,
                                  child: AnimatedOpacity(
                                    opacity: showOverlay ? 1.0 : 0.0,
                                    duration: fadeDuration,
                                    curve: LyraAnimation.defaultCurve,
                                    child: _SplitPopupMenuButton(
                                      buttonKey: widget.menuButtonKey,
                                      tooltip: 'More Actions',
                                      tokens: tokens,
                                      isOverlayStyle: true,
                                      itemsBuilder: widget.menuItemsBuilder,
                                      onInteractionChanged: (active) {
                                        if (_isMenuInteracting != active) {
                                          setState(
                                            () => _isMenuInteracting = active,
                                          );
                                        }
                                      },
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: LyraSpacing.sm),
                    Text(
                      widget.title,
                      style: LyraTypography.small(tokens).copyWith(
                        fontSize: 13.0,
                        fontWeight: widget.isCurrentItem
                            ? FontWeight.w700
                            : FontWeight.w600,
                        height: 1.35,
                        color: widget.isCurrentItem
                            ? tokens.primary
                            : tokens.text,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2.0),
                    Text(
                      widget.subtitle,
                      style: LyraTypography.small(
                        tokens,
                      ).copyWith(color: tokens.textMuted, height: 1.35),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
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
