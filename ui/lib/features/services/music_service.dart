// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

import '../models/album.dart';
import '../models/artist.dart';
import '../models/artist_governance.dart';
import '../models/audio.dart';
import '../models/cas_object.dart';
import '../models/cover_tile_set.dart';
import '../models/image_asset.dart';
import '../models/playlist.dart';
import '../models/source_data.dart';
import '../models/tag.dart';
import '../models/track.dart';
import '../models/track_probe.dart';
import '../models/work.dart';
import '../player/models/lyrics.dart';
import '../../core/models/audio_version_comparison.dart';
import '../../core/models/waveform_data.dart';
import '../../core/repositories/text_repository.dart' show TextAssetRecord;
import '../../core/utils/unicode_normalizer.dart';

/// Exception thrown when [MusicService.updateTrack] persists scalar track
/// fields (and possibly artist relations) before a subsequent relation sync
/// step fails, allowing callers to reconcile partial state cleanly.
class PartialTrackUpdateException implements Exception {
  final Track persistedTrack;
  final bool artistsSynced;
  final Object cause;
  const PartialTrackUpdateException({
    required this.persistedTrack,
    required this.artistsSynced,
    required this.cause,
  });
  @override
  String toString() => cause.toString();
}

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
    bool? importEmbeddedTrackNumber,
    String? title,
    String? artist,
    String? album,
    String? format,
    int? sampleRate,
    int? bitDepth,
    String? simulatedHash,
    String? titleOverride,
    String? albumOverride,
    String? workOverride,
    int? trackNumberOverride,
    List<TrackArtistInput>? artistsOverride,
    List<AliasRecordInput>? aliasesToRecord,
  });

  /// Fetch acoustic specifications (Tier 3) for a given decoded PCM hash.
  Future<Audio?> getAudioDetails(String pcmHash);

  /// Fetch source provenance and notarization record for a given physical file hash.
  Future<SourceData?> getSourceData(String fileHash);

  /// Append a source provenance record for an existing CAS file asset.
  Future<SourceData> createSourceData(SourceData sourceData);

  /// Fetch physical file asset (Tier 4) for a given file hash.
  Future<Asset?> getAsset(String fileHash);

  /// Fetch image asset metadata for a given physical file hash.
  Future<ImageAsset?> getImageAsset(String fileHash);

  /// Fetch all Audio versions associated with a given PCM stream hash (Single-Level Star Topology).
  Future<List<Audio>> getAudioVersions(String pcmHash);

  /// Fetch all Track records currently referencing [pcmHash].
  Future<List<Track>> getTracksByPcmHash(String pcmHash);

  /// Switch the active Audio version for a given track in the catalog.
  Future<void> switchTrackAudio(String trackId, String newPcmHash);

  /// Link [pcmHash] as a derived child of [parentHash], or detach it when [parentHash] is null/empty.
  Future<void> updateAudioParent(String pcmHash, String? parentHash);

  /// Atomically promote [pcmHash] to be the root master of its Star Topology version family.
  Future<List<Audio>> setFamilyRoot(String pcmHash);

  /// Compare candidate audio versions via Core `audio.compare_versions`.
  Future<AudioVersionComparison> compareAudioVersions({
    String? trackId,
    List<String>? pcmHashes,
    String? preferredFormat,
  });

  /// Ingest a physical file into CAS storage without creating a Track record.
  Future<IngestAssetResult> ingestAsset(
    String sourcePath, {
    String? sourceType,
    String? note,
  });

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
  /// When [syncAlbumRelation] is `false`, callers handle `Track_Album` updates
  /// directly (for example when editing a specific album membership).
  /// When [targetAlbumId] is supplied on a same-album update (non-empty and not
  /// a `virtual-album:` placeholder), relation sync and clear-position rollback
  /// target that album directly using [previousTrackNumber] and
  /// [previousDiscNumber] instead of resolving the primary album by title.
  Future<Track> updateTrack(
    Track track, {
    bool clearWork = false,
    bool syncAlbumRelation = true,
    bool syncArtistRelation = true,
    String? targetAlbumId,
    int? previousTrackNumber,
    int? previousDiscNumber,
  });

  /// Link [trackId] to [workId], or unlink its Work when [workId] is `null`.
  Future<Track> updateTrackWork(String trackId, String? workId);

  /// Fetch precomputed or dynamic waveform visualization points for a track or PCM stream.
  Future<WaveformData> getWaveform(String trackIdOrPcmHash, {int points = 120});

  /// Fetch parsed lyrics for the specified [trackId], or null if none exist.
  Future<LyricsData?> getTrackLyrics(String trackId, {String? language});

  /// List text asset metadata linked to [entityId], optionally filtered by [role] and/or [language].
  Future<List<TextAssetRecord>> getEntityTexts(
    String entityId, {
    String? role,
    String? language,
  });

  /// Retrieve a single text asset including UTF-8 content by [textHash] or by [entityId].
  Future<TextAssetRecord> getText({
    String? textHash,
    String? entityId,
    String? role,
    String? language,
  });

  /// Save text content or attach an existing [textHash] to [entityId] under [role].
  Future<TextAssetRecord> saveText({
    required String entityId,
    required String role,
    String? content,
    String? format,
    String? language,
    String? textHash,
  });

  /// Unlink a text asset identified by [textHash] from [entityId].
  Future<void> unlinkText({required String entityId, required String textHash});

  /// Resolve cover art image asset (including local file path) for [trackId].
  Future<ImageAsset?> getTrackCover(String trackId);

  /// Resolve cover art image asset (including local file path) for [albumId].
  Future<ImageAsset?> getAlbumCover(String albumId);

  /// Resolve cover art / avatar image asset (including local file path) for [artistId].
  Future<ImageAsset?> getArtistCover(String artistId);

  /// Resolve cover art image asset (including local file path) for [playlistId].
  Future<ImageAsset?> getPlaylistCover(String playlistId);

  /// Monotonically increasing revision counter that increments whenever cover art
  /// or collection membership changes, allowing UI views to invalidate cached covers.
  ValueListenable<int> get coverRevision => const _ZeroCoverRevision();

  /// Resolve cover art image asset (including local file path) for [tagId].
  Future<ImageAsset?> getTagCover(String tagId);

  /// Resolve cover art image asset (including local file path) for [workId].
  Future<ImageAsset?> getWorkCover(String workId);

  /// Resolve a collection's cover tile set (`custom`, `mosaic`, or `empty`).
  Future<CoverTileSet> getCollectionCoverTiles(
    String entityId, {
    int maxTiles = 9,
  });

  /// Fetch all images linked directly to [entityId], optionally filtered by [role].
  Future<List<ImageAsset>> getEntityImages(String entityId, {String? role});

  /// Ingest an image file at [sourcePath] into CAS storage.
  Future<ImageAsset> ingestImage(
    String sourcePath, {
    String sourceType = 'local_import',
    String? note,
  });

  /// Link an ingested [imageHash] to [entityId] with the specified semantic [role].
  Future<ImageAsset> setEntityImage({
    required String entityId,
    required String imageHash,
    required String role,
    bool? replaceRole,
  });

  /// Unlink image association(s) from [entityId] filtered by [imageHash] and/or [role].
  Future<int> unlinkEntityImage({
    required String entityId,
    String? imageHash,
    String? role,
  });

  /// List CAS images with pagination, optionally scoped to candidates for [entityId]
  /// or filtered by [search].
  Future<ImagePage> listImages({
    int offset = 0,
    int limit = 50,
    String? entityId,
    String? search,
  });

  /// Delete a track record (and its association rows) without deleting underlying Audio or Asset records.
  Future<void> deleteTrack(String trackId);

  /// Delete an unreferenced audio stream record via `audio.delete`.
  Future<void> deleteAudio(String pcmHash);

  /// Delete a redundant physical asset record via `asset.delete`.
  Future<void> deleteAsset(String fileHash);

  /// Fetch all tracks belonging to [albumId].
  Future<List<Track>> getAlbumTracks(String albumId);

  /// Update track [position] and/or [discNumber] on an existing album relation.
  Future<void> updateTrackAlbum(
    String trackId,
    String albumId, {
    int? position,
    int? discNumber,
    bool clearDiscNumber = false,
  });

  /// Fetch all tracks associated with [artistId].
  Future<List<Track>> getArtistTracks(String artistId);

  /// Fetch all albums associated with [artistId].
  Future<List<Album>> getArtistAlbums(String artistId);
}

class _ZeroCoverRevision implements ValueListenable<int> {
  const _ZeroCoverRevision();

  @override
  int get value => 0;

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

/// Optional Phase 2 artist-governance & multi-artist contract implemented by [CoreMusicService].
abstract interface class ArtistGovernanceService {
  Future<List<TrackArtistCredit>> getTrackArtists(String trackId);

  Future<List<TrackArtistCredit>> setTrackArtists(
    String trackId,
    List<TrackArtistInput> artists,
  );

  Future<List<ArtistAlias>> listArtistAliases({String? artistId});

  Future<ArtistAlias> addArtistAlias({
    required String artistId,
    required String aliasName,
    String source = 'manual',
  });

  Future<void> removeArtistAlias(String aliasId);

  Future<ArtistNameResolution> resolveArtistName(String name);

  Future<MergeArtistPreview> getMergeArtistPreview({
    required String targetArtistId,
    required List<String> sourceArtistIds,
    bool recordSourceNamesAsAliases = true,
    bool preferTargetRoleOnConflict = true,
  });

  Future<MergeArtistResult> mergeArtist({
    required String targetArtistId,
    required List<String> sourceArtistIds,
    bool recordSourceNamesAsAliases = true,
    bool preferTargetRoleOnConflict = true,
  });

  Future<SplitArtistResult> splitArtist({
    required String sourceArtistId,
    required List<TrackArtistInput> targets,
    List<AliasRecordInput>? aliasesToRecord,
    bool deleteSourceIfEmpty = true,
    List<String>? trackIds,
  });
}

/// Safe dispatch helpers allowing any [MusicService] holder to invoke Phase 2
/// multi-artist and artist-governance APIs without breaking legacy test stubs.
extension MusicServiceArtistGovernanceExtension on MusicService {
  Future<List<TrackArtistCredit>> getTrackArtists(String trackId) async {
    final Object self = this;
    if (self is ArtistGovernanceService) {
      return self.getTrackArtists(trackId);
    }
    return const [];
  }

  Future<List<TrackArtistCredit>> setTrackArtists(
    String trackId,
    List<TrackArtistInput> artists,
  ) async {
    final Object self = this;
    if (self is ArtistGovernanceService) {
      return self.setTrackArtists(trackId, artists);
    }
    throw UnsupportedError(
      'setTrackArtists is not supported by $runtimeType (does not implement ArtistGovernanceService).',
    );
  }

  Future<List<ArtistAlias>> listArtistAliases({String? artistId}) async {
    final Object self = this;
    if (self is ArtistGovernanceService) {
      return self.listArtistAliases(artistId: artistId);
    }
    return const [];
  }

  Future<ArtistAlias> addArtistAlias({
    required String artistId,
    required String aliasName,
    String source = 'manual',
  }) async {
    final Object self = this;
    if (self is ArtistGovernanceService) {
      return self.addArtistAlias(
        artistId: artistId,
        aliasName: aliasName,
        source: source,
      );
    }
    throw UnsupportedError(
      'addArtistAlias is not supported by $runtimeType (does not implement ArtistGovernanceService).',
    );
  }

  Future<void> removeArtistAlias(String aliasId) async {
    final Object self = this;
    if (self is ArtistGovernanceService) {
      return self.removeArtistAlias(aliasId);
    }
    throw UnsupportedError(
      'removeArtistAlias is not supported by $runtimeType (does not implement ArtistGovernanceService).',
    );
  }

  Future<ArtistNameResolution> resolveArtistName(String name) async {
    final Object self = this;
    if (self is ArtistGovernanceService) {
      return self.resolveArtistName(name);
    }
    return ArtistNameResolution(normalized: normalizeArtistName(name));
  }

  Future<MergeArtistPreview> getMergeArtistPreview({
    required String targetArtistId,
    required List<String> sourceArtistIds,
    bool recordSourceNamesAsAliases = true,
    bool preferTargetRoleOnConflict = true,
  }) async {
    final Object self = this;
    if (self is ArtistGovernanceService) {
      return self.getMergeArtistPreview(
        targetArtistId: targetArtistId,
        sourceArtistIds: sourceArtistIds,
        recordSourceNamesAsAliases: recordSourceNamesAsAliases,
        preferTargetRoleOnConflict: preferTargetRoleOnConflict,
      );
    }
    return const MergeArtistPreview();
  }

  Future<MergeArtistResult> mergeArtist({
    required String targetArtistId,
    required List<String> sourceArtistIds,
    bool recordSourceNamesAsAliases = true,
    bool preferTargetRoleOnConflict = true,
  }) async {
    final Object self = this;
    if (self is ArtistGovernanceService) {
      return self.mergeArtist(
        targetArtistId: targetArtistId,
        sourceArtistIds: sourceArtistIds,
        recordSourceNamesAsAliases: recordSourceNamesAsAliases,
        preferTargetRoleOnConflict: preferTargetRoleOnConflict,
      );
    }
    throw UnsupportedError(
      'mergeArtist is not supported by $runtimeType (does not implement ArtistGovernanceService).',
    );
  }

  Future<SplitArtistResult> splitArtist({
    required String sourceArtistId,
    required List<TrackArtistInput> targets,
    List<AliasRecordInput>? aliasesToRecord,
    bool deleteSourceIfEmpty = true,
    List<String>? trackIds,
  }) async {
    final Object self = this;
    if (self is ArtistGovernanceService) {
      return self.splitArtist(
        sourceArtistId: sourceArtistId,
        targets: targets,
        aliasesToRecord: aliasesToRecord,
        deleteSourceIfEmpty: deleteSourceIfEmpty,
        trackIds: trackIds,
      );
    }
    throw UnsupportedError(
      'splitArtist is not supported by $runtimeType (does not implement ArtistGovernanceService).',
    );
  }
}
