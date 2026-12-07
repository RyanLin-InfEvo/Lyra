// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../models/album.dart';
import '../models/artist.dart';
import '../models/audio.dart';
import '../models/cas_object.dart';
import '../models/image_asset.dart';
import '../models/playlist.dart';
import '../models/source_data.dart';
import '../models/tag.dart';
import '../models/track.dart';
import '../models/track_probe.dart';
import '../models/work.dart';
import '../player/models/lyrics.dart';
import '../../core/models/waveform_data.dart';

/// Abstract service interface for music catalog, CAS storage, and playback metadata.
abstract class MusicService {
  /// Fetch all tracks, optionally filtered by search query.
  Future<List<Track>> getTracks({String? query});

  /// Fetch all musical composition works (Tier 1), optionally filtered.
  Future<List<Work>> getWorks({String? query});

  /// Fetch all albums, optionally filtered by search query.
  Future<List<Album>> getAlbums({String? query});

  /// Fetch all artists, optionally filtered by search query.
  Future<List<Artist>> getArtists({String? query});

  /// Fetch all playlists, optionally filtered by search query.
  Future<List<Playlist>> getPlaylists({String? query});

  /// Fetch catalog tags for quick library filtering.
  Future<List<Tag>> getTags();

  /// Create a new tag entity.
  Future<Tag> createTag({required String name, String category = 'general'});

  /// Update an existing tag entity's [name] and/or [category].
  Future<Tag> updateTag({required String id, String? name, String? category});

  /// Delete a tag entity by ID.
  Future<void> deleteTag(String tagId);

  /// Assign a tag to an entity (`track`, `album`, `artist`, `playlist`, `work`).
  Future<void> assignTag({
    required String entityId,
    required String tagId,
    String? entityType,
  });

  /// Remove a tag association from an entity.
  Future<void> removeTag({
    required String entityId,
    required String tagId,
    String? entityType,
  });

  /// Fetch all tags assigned to [entityId].
  Future<List<Tag>> getEntityTags(String entityId, {String? entityType});

  /// Fetch all entities tagged with [tagId], optionally filtered by [entityType].
  Future<List<TagEntityRef>> getTagEntities(String tagId, {String? entityType});

  /// Create a new user or smart playlist.
  Future<Playlist> createPlaylist({
    required String title,
    String? description,
    List<String> trackIds = const [],
  });

  /// Update an existing playlist's metadata.
  Future<Playlist> updatePlaylist(Playlist playlist);

  /// Delete a playlist by ID.
  Future<void> deletePlaylist(String playlistId);

  /// Create a new album entity.
  Future<Album> createAlbum({
    required String title,
    int? releaseYear,
    int? releaseMonth,
    int? releaseDay,
  });

  /// Update an existing album entity.
  Future<Album> updateAlbum(Album album);

  /// Delete an album by ID (preserves underlying tracks and audio).
  Future<void> deleteAlbum(String albumId);

  /// Create a new artist entity.
  Future<Artist> createArtist({required String name});

  /// Update an existing artist entity.
  Future<Artist> updateArtist(Artist artist);

  /// Delete an artist by ID (preserves underlying tracks and audio).
  Future<void> deleteArtist(String artistId);

  /// Create a new musical composition work entity.
  Future<Work> createWork({
    required String title,
    int? compositionStartYear,
    int? compositionEndYear,
    String? compositionDateText,
    String? iswc,
    String? composer,
  });

  /// Update an existing musical composition work entity.
  Future<Work> updateWork(Work work);

  /// Delete a musical composition work by ID (unlinks tracks, preserves audio).
  Future<void> deleteWork(String workId);

  /// Fetch low-level CAS storage objects.
  Future<List<CasObject>> getCasObjects();

  /// Read-only probe of embedded metadata, acoustic specs, and CAS dedup state for [sourcePath].
  Future<TrackProbeMetadata> probeTrackMetadata(
    String sourcePath, {
    bool includeCoverThumbnail = false,
    int? coverThumbnailMaxDim,
  });

  /// Ingest and import a new track into CAS storage.
  ///
  /// In real Core desktop mode, pass [sourcePath] (with optional [sourceType],
  /// [note], and `importEmbedded*` flags). In mock mode, simulated metadata
  /// parameters ([title], [artist], [album], [format], [sampleRate],
  /// [bitDepth], [simulatedHash]) may be provided.
  Future<Track> importTrack({
    String? sourcePath,
    String? sourceType,
    String? note,
    bool? importEmbeddedTitle,
    bool? importEmbeddedArtist,
    bool? importEmbeddedAlbum,
    bool? importEmbeddedDate,
    bool? importEmbeddedCover,
    bool? importEmbeddedLyrics,
    String? title,
    String? artist,
    String? album,
    String? format,
    int? sampleRate,
    int? bitDepth,
    String? simulatedHash,
  });

  /// Fetch acoustic specifications (Tier 3) for a given decoded PCM hash.
  Future<Audio?> getAudioDetails(String pcmHash);

  /// Fetch source provenance and notarization record for a given physical file hash.
  Future<SourceData?> getSourceData(String fileHash);

  /// Fetch physical file asset (Tier 4) for a given file hash.
  Future<Asset?> getAsset(String fileHash);

  /// Fetch image asset metadata for a given physical file hash.
  Future<ImageAsset?> getImageAsset(String fileHash);

  /// Fetch all Audio versions associated with a given PCM stream hash (Single-Level Star Topology).
  Future<List<Audio>> getAudioVersions(String pcmHash);

  /// Switch the active Audio version for a given track in the catalog.
  Future<void> switchTrackAudio(String trackId, String newPcmHash);

  /// Add a track to the specified playlist if not already present.
  Future<void> addTrackToPlaylist(String playlistId, String trackId);

  /// Remove a track from the specified playlist.
  /// If [atIndex] is provided, removes the track instance at that specific index.
  Future<void> removeTrackFromPlaylist(
    String playlistId,
    String trackId, {
    int? atIndex,
  });

  /// Reorder tracks within the specified playlist.
  ///
  /// Note: This interface follows Flutter `ReorderableListView.onReorder`
  /// pre-removal index semantics (as used by `AppShell`), where dragging down
  /// may pass `newIndex == trackCount`.
  ///
  /// Core RPC `ReorderPlaylistTracks` expects 0-based destination indices in
  /// `[0, trackCount - 1]` (inclusive). Implementations MUST normalize
  /// `if (oldIndex < newIndex) newIndex -= 1;` inside their RPC adapter
  /// (avoid double-decrementing at the `AppShell` call site), otherwise
  /// `newIndex == trackCount` will be rejected with `OutOfRange`.
  Future<void> reorderPlaylistTracks(
    String playlistId,
    int oldIndex,
    int newIndex,
  );

  /// Update metadata for an existing track recording in the catalog.
  ///
  /// When [clearWork] is `true`, explicitly unlinks the track's Work (`work_id: null`).
  Future<Track> updateTrack(Track track, {bool clearWork = false});

  /// Link [trackId] to [workId], or unlink its Work when [workId] is `null`.
  Future<Track> updateTrackWork(String trackId, String? workId);

  /// Fetch precomputed or dynamic waveform visualization points for a track or PCM stream.
  Future<WaveformData> getWaveform(String trackIdOrPcmHash, {int points = 120});

  /// Fetch parsed lyrics for the specified [trackId], or null if none exist.
  Future<LyricsData?> getTrackLyrics(String trackId, {String? language});

  /// Resolve cover art image asset (including local file path) for [trackId].
  Future<ImageAsset?> getTrackCover(String trackId);

  /// Resolve cover art image asset (including local file path) for [albumId].
  Future<ImageAsset?> getAlbumCover(String albumId);

  /// Resolve cover art / avatar image asset (including local file path) for [artistId].
  Future<ImageAsset?> getArtistCover(String artistId);

  /// Resolve cover art image asset (including local file path) for [playlistId].
  Future<ImageAsset?> getPlaylistCover(String playlistId);

  /// Fetch all tracks belonging to [albumId].
  Future<List<Track>> getAlbumTracks(String albumId);

  /// Fetch all tracks associated with [artistId].
  Future<List<Track>> getArtistTracks(String artistId);

  /// Fetch all albums associated with [artistId].
  Future<List<Album>> getArtistAlbums(String artistId);
}
