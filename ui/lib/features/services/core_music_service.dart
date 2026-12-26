// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

import '../../core/bridge/lyra_bridge.dart';
import '../../core/models/audio_version_comparison.dart';
import '../../core/models/waveform_data.dart';
import '../../core/repositories/image_repository.dart';
import '../../core/repositories/repositories.dart';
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
import 'music_service.dart';

/// [PartialTrackUpdateException] specialization preserving [LyraBridgeException]
/// compatibility (code, message, details) for callers catching bridge errors.
class PartialTrackUpdateBridgeException extends LyraBridgeException
    implements PartialTrackUpdateException {
  @override
  final Track persistedTrack;
  @override
  final bool artistsSynced;
  @override
  final LyraBridgeException cause;

  PartialTrackUpdateBridgeException({
    required this.persistedTrack,
    required this.artistsSynced,
    required this.cause,
  }) : super(cause.message, code: cause.code, details: cause.details);

  @override
  String toString() => cause.toString();
}

PartialTrackUpdateException _wrapPartialTrackUpdateError({
  required Track persistedTrack,
  required bool artistsSynced,
  required Object cause,
}) {
  if (cause is LyraBridgeException) {
    return PartialTrackUpdateBridgeException(
      persistedTrack: persistedTrack,
      artistsSynced: artistsSynced,
      cause: cause,
    );
  }
  return PartialTrackUpdateException(
    persistedTrack: persistedTrack,
    artistsSynced: artistsSynced,
    cause: cause,
  );
}

Track _withAlbumProjection(
  Track t, {
  required String? albumTitle,
  required int? trackNumber,
  required int? discNumber,
}) {
  return Track(
    id: t.id,
    pcmHash: t.pcmHash,
    workId: t.workId,
    workTitle: t.workTitle,
    title: t.title,
    recordingYear: t.recordingYear,
    recordingMonth: t.recordingMonth,
    recordingDay: t.recordingDay,
    recordingLocation: t.recordingLocation,
    durationMs: t.durationMs,
    isrc: t.isrc,
    iswc: t.iswc,
    musicbrainzId: t.musicbrainzId,
    spotifyId: t.spotifyId,
    ytmId: t.ytmId,
    artistName: t.artistName,
    albumTitle: albumTitle,
    format: t.format,
    sampleRate: t.sampleRate,
    bitDepth: t.bitDepth,
    verified: t.verified,
    genre: t.genre,
    trackNumber: trackNumber,
    discNumber: discNumber,
  );
}

/// Unified [MusicService] implementation backed by [LyraBridge] and domain repositories.
///
/// Transparently routes all catalog, CAS, cover art, waveform, and lyrics operations
/// through [LyraBridge] — targeting the native C++ Core on desktop or [DemoLyraBridge]
/// on Flutter Web / `--dart-define=LYRA_MOCK=true`.
class CoreMusicService implements MusicService, ArtistGovernanceService {
  static const int _pageSize = 100;
  static const int _maxCoverCacheEntries = 512;

  final LyraBridge _bridge;

  /// Whether [queryAllLibraryTracks] is backed by this service's catalog.
  bool get supportsLibraryTrackProjection => true;
  final TrackRepository trackRepository;
  final WorkRepository workRepository;
  final AlbumRepository albumRepository;
  final ArtistRepository artistRepository;
  final PlaylistRepository playlistRepository;
  final TagRepository tagRepository;
  final AssetRepository assetRepository;
  final IAudioRepository audioRepository;
  final SourceDataRepository sourceDataRepository;
  final TextRepository textRepository;
  final ImageRepository imageRepository;

  final Map<String, ImageAsset?> _coverCache = {};
  final Map<String, Future<ImageAsset?>> _inFlightCovers = {};
  final Map<String, CoverTileSet> _coverTileCache = {};
  final Map<String, Future<CoverTileSet>> _inFlightCoverTiles = {};
  final ValueNotifier<int> _coverRevision = ValueNotifier<int>(0);

  CoreMusicService({
    LyraBridge? bridge,
    TrackRepository? trackRepository,
    WorkRepository? workRepository,
    AlbumRepository? albumRepository,
    ArtistRepository? artistRepository,
    PlaylistRepository? playlistRepository,
    TagRepository? tagRepository,
    AssetRepository? assetRepository,
    IAudioRepository? audioRepository,
    SourceDataRepository? sourceDataRepository,
    TextRepository? textRepository,
    ImageRepository? imageRepository,
  }) : _bridge = bridge ?? LyraBridge.instance,
       trackRepository =
           trackRepository ?? TrackRepository(bridge ?? LyraBridge.instance),
       workRepository =
           workRepository ?? WorkRepository(bridge ?? LyraBridge.instance),
       albumRepository =
           albumRepository ?? AlbumRepository(bridge ?? LyraBridge.instance),
       artistRepository =
           artistRepository ?? ArtistRepository(bridge ?? LyraBridge.instance),
       playlistRepository =
           playlistRepository ??
           PlaylistRepository(bridge ?? LyraBridge.instance),
       tagRepository =
           tagRepository ?? TagRepository(bridge ?? LyraBridge.instance),
       assetRepository =
           assetRepository ?? AssetRepository(bridge ?? LyraBridge.instance),
       audioRepository =
           audioRepository ?? AudioRepository(bridge ?? LyraBridge.instance),
       sourceDataRepository =
           sourceDataRepository ??
           SourceDataRepository(bridge ?? LyraBridge.instance),
       textRepository =
           textRepository ?? TextRepository(bridge ?? LyraBridge.instance),
       imageRepository =
           imageRepository ?? ImageRepository(bridge ?? LyraBridge.instance);

  /// The underlying bridge powering this service.
  LyraBridge get bridge => _bridge;

  @override
  ValueListenable<int> get coverRevision => _coverRevision;

  void _invalidateCoverCaches({bool bumpRevision = true}) {
    _coverCache.clear();
    _inFlightCovers.clear();
    _coverTileCache.clear();
    _inFlightCoverTiles.clear();
    if (bumpRevision) {
      _coverRevision.value += 1;
    }
  }

  /// Scoped invalidation for single-entity and tag/playlist membership updates
  /// without flushing unrelated cover entries across the entire library.
  void _invalidateCoverKeys({
    Iterable<String> coverKeys = const [],
    Iterable<String> tileEntityIds = const [],
    bool bumpRevision = true,
  }) {
    for (final key in coverKeys) {
      if (key.isEmpty) continue;
      _coverCache.remove(key);
      _inFlightCovers.remove(key);
    }
    for (final entityId in tileEntityIds) {
      if (entityId.isEmpty) continue;
      final prefix = '$entityId:';
      _coverTileCache.removeWhere((k, _) => k.startsWith(prefix));
      _inFlightCoverTiles.removeWhere((k, _) => k.startsWith(prefix));
    }
    if (bumpRevision) {
      _coverRevision.value += 1;
    }
  }

  /// Clears cached cover resolution entries (e.g., after catalog import or refresh).
  void clearCoverCache() {
    _invalidateCoverCaches();
  }

  /// Releases internal notifiers owned by this service.
  void dispose() {
    _coverRevision.dispose();
  }

  /// Paginates through a Core `List*` endpoint until all items are fetched.
  Future<List<T>> _fetchAllPages<T>(
    Future<List<T>> Function(int offset, int limit) fetchPage,
  ) async {
    final results = <T>[];
    int offset = 0;
    while (true) {
      final page = await fetchPage(offset, _pageSize);
      results.addAll(page);
      if (page.length < _pageSize) {
        break;
      }
      offset += page.length;
    }
    return results;
  }

  String? _normalizeQuery(String? query) {
    final trimmed = query?.trim();
    return (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
  }

  Future<ImageAsset?> _cachedCover(
    String cacheKey,
    Future<ImageAsset?> Function() loader,
  ) {
    if (_coverCache.containsKey(cacheKey)) {
      final cached = _coverCache.remove(cacheKey);
      _coverCache[cacheKey] = cached;
      return Future<ImageAsset?>.value(cached);
    }
    final inFlight = _inFlightCovers[cacheKey];
    if (inFlight != null) {
      return inFlight;
    }
    final startRev = _coverRevision.value;
    late final Future<ImageAsset?> future;
    future = (() async {
      try {
        final result = await loader();
        if (_coverRevision.value == startRev) {
          _coverCache.remove(cacheKey);
          while (_coverCache.length >= _maxCoverCacheEntries) {
            _coverCache.remove(_coverCache.keys.first);
          }
          _coverCache[cacheKey] = result;
        }
        return result;
      } catch (_) {
        // Do not cache transient errors (e.g. HTTP 500) as permanent null misses.
        return null;
      } finally {
        if (identical(_inFlightCovers[cacheKey], future)) {
          _inFlightCovers.remove(cacheKey);
        }
      }
    })();
    _inFlightCovers[cacheKey] = future;
    return future;
  }

  /// Queries a single page of pre-hydrated library tracks via `library.query_tracks`.
  Future<LibraryTracksPage> queryLibraryTracks({
    String? search,
    String? sortBy,
    String? sortDir,
    String? artistId,
    String? albumId,
    String? workId,
    String? tagId,
    String? playlistId,
    int limit = 200,
    int offset = 0,
  }) {
    return trackRepository.queryLibraryTracks(
      search: _normalizeQuery(search),
      sortBy: sortBy,
      sortDir: sortDir,
      artistId: artistId,
      albumId: albumId,
      workId: workId,
      tagId: tagId,
      playlistId: playlistId,
      limit: limit,
      offset: offset,
    );
  }

  /// Fetches all pages of pre-hydrated library tracks via `library.query_tracks`.
  Future<List<LibraryTrackItem>> queryAllLibraryTracks({
    String? search,
    String? sortBy,
    String? sortDir,
    String? artistId,
    String? albumId,
    String? workId,
    String? tagId,
    String? playlistId,
    int pageSize = 500,
  }) async {
    final normalizedSearch = _normalizeQuery(search);
    final results = <LibraryTrackItem>[];
    int offset = 0;
    while (true) {
      final page = await trackRepository.queryLibraryTracks(
        search: normalizedSearch,
        sortBy: sortBy,
        sortDir: sortDir,
        artistId: artistId,
        albumId: albumId,
        workId: workId,
        tagId: tagId,
        playlistId: playlistId,
        limit: pageSize,
        offset: offset,
      );
      results.addAll(page.items);
      if (!page.hasMore || page.items.isEmpty) {
        break;
      }
      offset += page.items.length;
    }
    return results;
  }

  @override
  Future<List<Track>> getTracks({String? query}) {
    final search = _normalizeQuery(query);
    return _fetchAllPages(
      (offset, limit) => trackRepository.listTracks(
        offset: offset,
        limit: limit,
        search: search,
      ),
    );
  }

  @override
  Future<List<Work>> getWorks({String? query}) {
    final search = _normalizeQuery(query);
    return _fetchAllPages(
      (offset, limit) => workRepository.listWorks(
        offset: offset,
        limit: limit,
        search: search,
      ),
    );
  }

  @override
  Future<List<Album>> getAlbums({String? query}) {
    final search = _normalizeQuery(query);
    return _fetchAllPages(
      (offset, limit) => albumRepository.listAlbums(
        offset: offset,
        limit: limit,
        search: search,
      ),
    );
  }

  @override
  Future<List<Artist>> getArtists({String? query}) {
    final search = _normalizeQuery(query);
    return _fetchAllPages(
      (offset, limit) => artistRepository.listArtists(
        offset: offset,
        limit: limit,
        search: search,
      ),
    );
  }

  @override
  Future<List<Playlist>> getPlaylists({String? query}) async {
    final search = _normalizeQuery(query);
    final playlists = await _fetchAllPages(
      (offset, limit) => playlistRepository.listPlaylists(
        offset: offset,
        limit: limit,
        search: search,
      ),
    );

    // Core `ListPlaylists` may omit track_ids; hydrate when empty.
    return Future.wait(
      playlists.map((playlist) async {
        if (playlist.trackIds.isNotEmpty) return playlist;
        try {
          final trackIds = await playlistRepository.getPlaylistTracks(
            playlist.id,
          );
          if (trackIds.isEmpty) return playlist;
          return playlist.copyWith(trackIds: trackIds);
        } catch (_) {
          return playlist;
        }
      }),
    );
  }

  @override
  Future<List<Tag>> getTags() {
    return _fetchAllPages(
      (offset, limit) => tagRepository.listTags(offset: offset, limit: limit),
    );
  }

  @override
  Future<Tag> createTag({required String name, String category = 'general'}) {
    return tagRepository.createTag(
      Tag(id: '', name: name, category: category, createdAt: DateTime.now()),
    );
  }

  @override
  Future<Tag> updateTag({required String id, String? name, String? category}) {
    return tagRepository.updateTag(id: id, name: name, category: category);
  }

  @override
  Future<void> deleteTag(String tagId) async {
    await tagRepository.deleteTag(tagId);
    _invalidateCoverKeys(coverKeys: ['tag:$tagId'], tileEntityIds: [tagId]);
  }

  @override
  Future<void> assignTag({
    required String entityId,
    required String tagId,
    String? entityType,
  }) async {
    await tagRepository.assignTag(
      entityId: entityId,
      tagId: tagId,
      entityType: entityType,
    );
    _invalidateCoverKeys(
      coverKeys: [
        'tag:$tagId',
        if (entityType != null && entityType.isNotEmpty)
          '$entityType:$entityId',
      ],
      tileEntityIds: [tagId, entityId],
    );
  }

  @override
  Future<void> removeTag({
    required String entityId,
    required String tagId,
    String? entityType,
  }) async {
    await tagRepository.removeTag(
      entityId: entityId,
      tagId: tagId,
      entityType: entityType,
    );
    _invalidateCoverKeys(
      coverKeys: [
        'tag:$tagId',
        if (entityType != null && entityType.isNotEmpty)
          '$entityType:$entityId',
      ],
      tileEntityIds: [tagId, entityId],
    );
  }

  @override
  Future<List<Tag>> getEntityTags(String entityId, {String? entityType}) {
    return tagRepository.getEntityTags(entityId, entityType: entityType);
  }

  @override
  Future<List<TagEntityRef>> getTagEntities(
    String tagId, {
    String? entityType,
  }) {
    return tagRepository.getTagEntities(tagId, entityType: entityType);
  }

  @override
  Future<Playlist> createPlaylist({
    required String title,
    String? description,
    List<String> trackIds = const [],
  }) async {
    final created = await playlistRepository.createPlaylist(
      Playlist(
        id: '',
        title: title,
        description: description,
        trackIds: const [],
        createdAt: DateTime.now(),
      ),
    );

    if (trackIds.isEmpty) {
      return created;
    }

    for (var i = 0; i < trackIds.length; i++) {
      await playlistRepository.addPlaylistTrack(
        created.id,
        trackIds[i],
        position: i,
      );
    }
    _invalidateCoverKeys(
      coverKeys: ['playlist:${created.id}'],
      tileEntityIds: [created.id],
    );

    try {
      final hydratedIds = await playlistRepository.getPlaylistTracks(
        created.id,
      );
      return created.copyWith(
        trackIds: hydratedIds.isNotEmpty ? hydratedIds : trackIds,
      );
    } catch (_) {
      return created.copyWith(trackIds: List<String>.from(trackIds));
    }
  }

  @override
  Future<Playlist> updatePlaylist(Playlist playlist) {
    return playlistRepository.updatePlaylist(playlist);
  }

  @override
  Future<void> deletePlaylist(String playlistId) async {
    await playlistRepository.deletePlaylist(playlistId);
    _invalidateCoverKeys(
      coverKeys: ['playlist:$playlistId'],
      tileEntityIds: [playlistId],
    );
  }

  @override
  Future<Album> createAlbum({
    required String title,
    int? releaseYear,
    int? releaseMonth,
    int? releaseDay,
  }) {
    return albumRepository.createAlbum(
      Album(
        id: '',
        title: title,
        releaseYear: releaseYear,
        releaseMonth: releaseMonth,
        releaseDay: releaseDay,
      ),
    );
  }

  @override
  Future<Album> updateAlbum(Album album) {
    return albumRepository.updateAlbum(album);
  }

  @override
  Future<void> deleteAlbum(String albumId) async {
    await albumRepository.deleteAlbum(albumId);
    _invalidateCoverKeys(
      coverKeys: ['album:$albumId'],
      tileEntityIds: [albumId],
    );
  }

  @override
  Future<Artist> createArtist({required String name}) {
    return artistRepository.createArtist(Artist(id: '', name: name));
  }

  @override
  Future<Artist> updateArtist(Artist artist) {
    return artistRepository.updateArtist(artist);
  }

  @override
  Future<void> deleteArtist(String artistId) async {
    await artistRepository.deleteArtist(artistId);
    _invalidateCoverKeys(
      coverKeys: ['artist:$artistId'],
      tileEntityIds: [artistId],
    );
  }

  @override
  Future<Work> createWork({
    required String title,
    int? compositionStartYear,
    int? compositionEndYear,
    String? compositionDateText,
    String? iswc,
    String? composer,
  }) {
    return workRepository.createWork(
      Work(
        id: '',
        title: title,
        compositionStartYear: compositionStartYear,
        compositionEndYear: compositionEndYear,
        compositionDateText: compositionDateText,
        iswc: iswc,
        composer: composer,
      ),
    );
  }

  @override
  Future<Work> updateWork(Work work) async {
    final updated = await workRepository.updateWork(work);
    _invalidateCoverKeys(
      coverKeys: ['work:${work.id}'],
      tileEntityIds: [work.id],
    );
    return updated;
  }

  @override
  Future<void> deleteWork(String workId) async {
    await workRepository.deleteWork(workId);
    _invalidateCoverKeys(coverKeys: ['work:$workId'], tileEntityIds: [workId]);
  }

  @override
  Future<List<CasObject>> getCasObjects() async {
    final assets = await _fetchAllPages(
      (offset, limit) =>
          assetRepository.listAssets(offset: offset, limit: limit),
    );
    return assets.map(CasObject.fromAsset).toList();
  }

  @override
  Future<TrackProbeMetadata> probeTrackMetadata(
    String sourcePath, {
    bool includeCoverThumbnail = false,
    int? coverThumbnailMaxDim,
  }) async {
    final trimmedPath = sourcePath.trim();
    if (trimmedPath.isEmpty) {
      throw ArgumentError('sourcePath is required for ProbeTrackMetadata.');
    }
    return trackRepository.probeTrackMetadata(
      trimmedPath,
      includeCoverThumbnail: includeCoverThumbnail,
      coverThumbnailMaxDim: coverThumbnailMaxDim,
    );
  }

  @override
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
  }) async {
    final trimmedPath = sourcePath?.trim() ?? '';

    if (!_bridge.isMockMode) {
      if (trimmedPath.isEmpty) {
        throw ArgumentError('sourcePath is required when importing via Core.');
      }
      final track = await trackRepository.importTrack(
        trimmedPath,
        sourceType: sourceType,
        note: note,
        importEmbeddedTitle: importEmbeddedTitle,
        importEmbeddedArtist: importEmbeddedArtist,
        importEmbeddedAlbum: importEmbeddedAlbum,
        importEmbeddedDate: importEmbeddedDate,
        importEmbeddedCover: importEmbeddedCover,
        importEmbeddedLyrics: importEmbeddedLyrics,
        importEmbeddedTrackNumber: importEmbeddedTrackNumber,
        titleOverride: titleOverride,
        albumOverride: albumOverride,
        workOverride: workOverride,
        trackNumberOverride: trackNumberOverride,
        artistsOverride: artistsOverride,
        aliasesToRecord: aliasesToRecord,
      );
      clearCoverCache();
      return track;
    }

    final ext = (format != null && format.trim().isNotEmpty)
        ? format.trim().toLowerCase()
        : 'flac';
    final safeTitle = (title != null && title.trim().isNotEmpty)
        ? title.trim().replaceAll(RegExp(r'[^a-zA-Z0-9._-]+'), '_')
        : 'track';
    final effectivePath = trimmedPath.isNotEmpty
        ? trimmedPath
        : '/mock/imports/$safeTitle.$ext';

    final extraParams = <String, dynamic>{
      if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
      if (artist != null && artist.trim().isNotEmpty) 'artist': artist.trim(),
      if (album != null && album.trim().isNotEmpty) 'album': album.trim(),
      if (format != null && format.trim().isNotEmpty) 'format': format.trim(),
      'sample_rate': ?sampleRate,
      'bit_depth': ?bitDepth,
      if (simulatedHash != null && simulatedHash.trim().isNotEmpty)
        'pcm_hash': simulatedHash.trim(),
    };

    final track = await trackRepository.importTrack(
      effectivePath,
      sourceType: sourceType,
      note: note,
      importEmbeddedTitle: importEmbeddedTitle,
      importEmbeddedArtist: importEmbeddedArtist,
      importEmbeddedAlbum: importEmbeddedAlbum,
      importEmbeddedDate: importEmbeddedDate,
      importEmbeddedCover: importEmbeddedCover,
      importEmbeddedLyrics: importEmbeddedLyrics,
      importEmbeddedTrackNumber: importEmbeddedTrackNumber,
      titleOverride: titleOverride,
      albumOverride: albumOverride,
      workOverride: workOverride,
      trackNumberOverride: trackNumberOverride,
      artistsOverride: artistsOverride,
      aliasesToRecord: aliasesToRecord,
      extraParams: extraParams,
    );
    clearCoverCache();
    return track;
  }

  @override
  Future<Audio?> getAudioDetails(String pcmHash) async {
    if (pcmHash.trim().isEmpty) return null;
    try {
      return await audioRepository.getAudio(pcmHash);
    } on LyraBridgeException catch (e) {
      if (e.code == 404) return null;
      rethrow;
    }
  }

  @override
  Future<List<Track>> getTracksByPcmHash(String pcmHash) async {
    final trimmed = pcmHash.trim();
    if (trimmed.isEmpty) return const [];
    return trackRepository.getTracksByPcmHash(trimmed);
  }

  @override
  Future<SourceData?> getSourceData(String fileHash) async {
    if (fileHash.trim().isEmpty) return null;
    return sourceDataRepository.getSourceDataByAssetHash(fileHash);
  }

  @override
  Future<SourceData> createSourceData(SourceData sourceData) async {
    return sourceDataRepository.createSourceData(sourceData);
  }

  @override
  Future<Asset?> getAsset(String fileHash) async {
    if (fileHash.trim().isEmpty) return null;
    try {
      return await assetRepository.getAsset(fileHash);
    } on LyraBridgeException catch (e) {
      if (e.code == 404) return null;
      rethrow;
    }
  }

  @override
  Future<ImageAsset?> getImageAsset(String fileHash) async {
    if (fileHash.trim().isEmpty) return null;
    final asset = await getAsset(fileHash);
    if (asset == null) return null;

    String? resolvedPath;
    try {
      final path = await assetRepository.getResourcePath('file', fileHash);
      if (path.isNotEmpty) {
        resolvedPath = path;
      }
    } catch (_) {}

    // Enrich with dimensions, dominant color, and reference count from ListImages.
    try {
      int offset = 0;
      const int limit = 200;
      while (true) {
        final page = await imageRepository.listImages(
          offset: offset,
          limit: limit,
        );
        for (final item in page.items) {
          if (item.fileHash == fileHash || item.imageHash == fileHash) {
            var role = item.role;
            if ((role == null || role.isEmpty) && item.imageHash.isNotEmpty) {
              try {
                final linkResp = await _bridge
                    .executeCommand('db.browse_table', {
                      'table': 'Entity_Images',
                      'offset': 0,
                      'limit': 50,
                      'search': item.imageHash,
                    });
                final linkData = linkResp['data'];
                final linkRows = linkData is Map ? linkData['rows'] : null;
                if (linkRows is List) {
                  for (final link in linkRows.whereType<Map>()) {
                    if (link['image_hash']?.toString() == item.imageHash &&
                        link['role'] != null) {
                      role = link['role'].toString();
                      break;
                    }
                  }
                }
              } catch (_) {}
            }
            return item.copyWith(
              role: role,
              mimeType: item.mimeType ?? asset.mimeType,
              fileSize: item.fileSize ?? asset.fileSize,
              filePath: (item.filePath != null && item.filePath!.isNotEmpty)
                  ? item.filePath
                  : resolvedPath,
            );
          }
        }
        if (page.items.length < limit || !page.hasMore) {
          break;
        }
        offset += page.items.length;
      }
    } catch (_) {}

    return ImageAsset(
      imageHash: asset.fileHash,
      fileHash: asset.fileHash,
      mimeType: asset.mimeType,
      fileSize: asset.fileSize,
      filePath: resolvedPath,
    );
  }

  @override
  Future<List<Audio>> getAudioVersions(String pcmHash) async {
    if (pcmHash.trim().isEmpty) return const [];
    try {
      return await audioRepository.getAudioVersions(pcmHash: pcmHash);
    } on LyraBridgeException catch (e) {
      if (e.code == 404) return const [];
      rethrow;
    }
  }

  @override
  Future<void> switchTrackAudio(String trackId, String newPcmHash) async {
    await trackRepository.switchTrackAudio(trackId, newPcmHash);
  }

  @override
  Future<void> updateAudioParent(String pcmHash, String? parentHash) async {
    await audioRepository.updateAudioParent(pcmHash, parentHash);
  }

  @override
  Future<List<Audio>> setFamilyRoot(String pcmHash) async {
    return audioRepository.setFamilyRoot(pcmHash);
  }

  @override
  Future<AudioVersionComparison> compareAudioVersions({
    String? trackId,
    List<String>? pcmHashes,
    String? preferredFormat,
  }) async {
    return audioRepository.compareVersions(
      trackId: trackId,
      pcmHashes: pcmHashes,
      preferredFormat: preferredFormat,
    );
  }

  @override
  Future<IngestAssetResult> ingestAsset(
    String sourcePath, {
    String? sourceType,
    String? note,
  }) async {
    return assetRepository.ingestAsset(
      sourcePath,
      sourceType: sourceType,
      note: note,
    );
  }

  @override
  Future<void> addTrackToPlaylist(String playlistId, String trackId) async {
    await playlistRepository.addPlaylistTrack(playlistId, trackId);
    _invalidateCoverKeys(
      coverKeys: ['playlist:$playlistId'],
      tileEntityIds: [playlistId],
    );
  }

  @override
  Future<void> removeTrackFromPlaylist(
    String playlistId,
    String trackId, {
    int? atIndex,
  }) async {
    await playlistRepository.removePlaylistTrack(playlistId, trackId);
    _invalidateCoverKeys(
      coverKeys: ['playlist:$playlistId'],
      tileEntityIds: [playlistId],
    );
  }

  @override
  Future<void> reorderPlaylistTracks(
    String playlistId,
    int oldIndex,
    int newIndex,
  ) async {
    if (oldIndex < 0 || newIndex < 0) return;
    var targetIndex = newIndex;
    if (oldIndex < targetIndex) {
      targetIndex -= 1;
    }
    if (oldIndex == targetIndex) return;
    await playlistRepository.reorderPlaylistTracks(
      playlistId,
      oldIndex,
      targetIndex,
    );
    _invalidateCoverKeys(
      coverKeys: ['playlist:$playlistId'],
      tileEntityIds: [playlistId],
    );
  }

  @override
  Future<Track> updateTrack(
    Track track, {
    bool clearWork = false,
    bool syncAlbumRelation = true,
    bool syncArtistRelation = true,
    String? targetAlbumId,
    int? previousTrackNumber,
    int? previousDiscNumber,
  }) async {
    final saved = await trackRepository.updateTrack(
      track,
      includeExplicitNulls: false,
      clearWork: clearWork,
    );

    var currentPersistedTrack = saved;
    List<TrackArtistCredit> persistedArtists = const [];
    var hasLoadedArtists = false;
    final affectedArtistIds = <String>{};
    var artistSynced = false;
    String? previousAlbumId;
    String? resolvedTargetAlbumId;
    var coverInvalidated = false;
    var failedAfterPersist = false;

    String joinArtists(List<TrackArtistCredit> credits) {
      final performerNames = credits
          .where((c) {
            final role = c.role.trim().toLowerCase();
            return role.isEmpty || role == 'main' || role == 'featured';
          })
          .map((c) => c.name.trim())
          .where((n) => n.isNotEmpty)
          .join(', ');
      if (performerNames.isNotEmpty) return performerNames;
      return credits
          .map((c) => c.name.trim())
          .where((n) => n.isNotEmpty)
          .join(', ');
    }

    Track hydrateArtistName(Track t) {
      if (!hasLoadedArtists) return t;
      final joined = joinArtists(persistedArtists);
      return t.copyWith(
        artistName: joined.isEmpty ? null : joined,
        clearArtistName: joined.isEmpty,
      );
    }

    try {
      try {
        persistedArtists = await trackRepository.getTrackArtists(track.id);
        hasLoadedArtists = true;
        for (final credit in persistedArtists) {
          final id = credit.artistId.trim();
          if (id.isNotEmpty) affectedArtistIds.add(id);
        }
        currentPersistedTrack = hydrateArtistName(saved);
      } on LyraBridgeException catch (e) {
        if (e.code != 404) rethrow;
      }

      // Never flatten multi-artist tracks via updateTrack; Track_Artist rows for
      // multi-artist tracks must only be modified via explicit setTrackArtists.
      // Also require hasLoadedArtists so a 404 from getTrackArtists cannot bypass
      // the multi-artist guard.
      if (syncArtistRelation &&
          hasLoadedArtists &&
          persistedArtists.length <= 1) {
        final desiredArtist = track.artistName?.trim() ?? '';
        final currentArtist = joinArtists(persistedArtists);
        if (desiredArtist != currentArtist) {
          if (desiredArtist.isEmpty) {
            persistedArtists = await trackRepository.setTrackArtists(
              track.id,
              const [],
            );
          } else {
            persistedArtists = await trackRepository.setTrackArtists(track.id, [
              TrackArtistInput(
                name: desiredArtist,
                role: persistedArtists.length == 1
                    ? persistedArtists.first.role
                    : 'main',
                position: persistedArtists.length == 1
                    ? persistedArtists.first.position
                    : 0,
              ),
            ]);
          }
          for (final credit in persistedArtists) {
            final id = credit.artistId.trim();
            if (id.isNotEmpty) affectedArtistIds.add(id);
          }
          hasLoadedArtists = true;
          artistSynced = true;
          currentPersistedTrack = hydrateArtistName(currentPersistedTrack);
        }
      }

      final desiredAlbum = track.albumTitle?.trim() ?? '';
      final currentAlbum = saved.albumTitle?.trim() ?? '';
      final albumChanged = desiredAlbum != currentAlbum;
      final trackNumberChanged = track.trackNumber != saved.trackNumber;
      final trimmedTargetAlbumId = targetAlbumId?.trim();
      final normalizedTargetAlbumId =
          trimmedTargetAlbumId != null &&
              trimmedTargetAlbumId.isNotEmpty &&
              !trimmedTargetAlbumId.startsWith('virtual-album:')
          ? trimmedTargetAlbumId
          : null;

      if (syncAlbumRelation &&
          ((!albumChanged && normalizedTargetAlbumId != null) ||
              albumChanged ||
              (desiredAlbum.isNotEmpty && trackNumberChanged))) {
        final rollbackTrackNumber = saved.trackNumber;
        final rollbackDiscNumber = saved.discNumber;
        Future<void> Function()? reconcileTargetedFallback;

        Future<bool> isPrimaryTargetAlbum(String albumId) async {
          if ((previousTrackNumber != null &&
                  previousTrackNumber != saved.trackNumber) ||
              (previousDiscNumber != null &&
                  previousDiscNumber != saved.discNumber)) {
            return false;
          }
          if (currentAlbum.isNotEmpty) {
            try {
              final target = await albumRepository.getAlbum(albumId);
              if (target.title.trim().toLowerCase() !=
                  currentAlbum.toLowerCase()) {
                return false;
              }
            } catch (_) {
              // If album lookup is unavailable and previous metadata matched,
              // conservatively treat as primary.
            }
          }
          return true;
        }

        if (!albumChanged && normalizedTargetAlbumId != null) {
          resolvedTargetAlbumId = normalizedTargetAlbumId;
          previousAlbumId = normalizedTargetAlbumId;
          if (track.trackNumber != null) {
            var insertedNewLink = false;
            try {
              await trackRepository.updateTrackAlbum(
                track.id,
                normalizedTargetAlbumId,
                position: track.trackNumber,
                discNumber: track.discNumber,
              );
            } on LyraBridgeException catch (e) {
              if (e.code != 404) rethrow;
              await trackRepository.addTrackAlbum(
                track.id,
                normalizedTargetAlbumId,
                position: track.trackNumber,
                discNumber: track.discNumber,
              );
              insertedNewLink = true;
            }
            reconcileTargetedFallback = () async {
              if (await isPrimaryTargetAlbum(normalizedTargetAlbumId)) {
                currentPersistedTrack = _withAlbumProjection(
                  currentPersistedTrack,
                  albumTitle: currentPersistedTrack.albumTitle,
                  trackNumber: track.trackNumber,
                  discNumber: insertedNewLink
                      ? track.discNumber
                      : (track.discNumber ?? rollbackDiscNumber),
                );
              }
            };
          } else {
            // UpdateTrackAlbum has no clearPosition flag; remove and re-add the
            // targeted album link unconditionally without reading saved primary
            // trackNumber/discNumber projections.
            await trackRepository.removeTrackAlbum(
              track.id,
              albumId: normalizedTargetAlbumId,
            );
            try {
              await trackRepository.addTrackAlbum(
                track.id,
                normalizedTargetAlbumId,
                position: null,
                discNumber: track.discNumber,
              );
              reconcileTargetedFallback = () async {
                if (await isPrimaryTargetAlbum(normalizedTargetAlbumId)) {
                  currentPersistedTrack = _withAlbumProjection(
                    currentPersistedTrack,
                    albumTitle: currentPersistedTrack.albumTitle,
                    trackNumber: null,
                    discNumber: track.discNumber,
                  );
                }
              };
            } catch (_) {
              var rolledBack = false;
              try {
                await trackRepository.addTrackAlbum(
                  track.id,
                  normalizedTargetAlbumId,
                  position: previousTrackNumber,
                  discNumber: previousDiscNumber,
                );
                rolledBack = true;
              } catch (_) {
                // Best-effort rollback; preserve and rethrow original error.
              }
              if (!rolledBack) {
                try {
                  final refetched = await trackRepository.getTrack(track.id);
                  currentPersistedTrack = hydrateArtistName(refetched);
                } catch (_) {
                  if (await isPrimaryTargetAlbum(normalizedTargetAlbumId)) {
                    currentPersistedTrack = _withAlbumProjection(
                      currentPersistedTrack,
                      albumTitle: null,
                      trackNumber: null,
                      discNumber: null,
                    );
                  }
                }
              }
              rethrow;
            }
          }
        } else if (desiredAlbum.isEmpty) {
          if (currentAlbum.isNotEmpty) {
            try {
              final prevAlbums = await albumRepository.getAlbumsByTitle(
                currentAlbum,
              );
              previousAlbumId = prevAlbums
                  .where(
                    (a) =>
                        a.title.trim().toLowerCase() ==
                        currentAlbum.toLowerCase(),
                  )
                  .firstOrNull
                  ?.id;
            } catch (_) {}
          }
          await trackRepository.removeTrackAlbum(track.id);
          currentPersistedTrack = _withAlbumProjection(
            currentPersistedTrack,
            albumTitle: null,
            trackNumber: null,
            discNumber: null,
          );
        } else {
          final existingAlbums = await albumRepository.getAlbumsByTitle(
            desiredAlbum,
          );
          Album? targetAlbum = existingAlbums
              .where(
                (a) =>
                    a.title.trim().toLowerCase() == desiredAlbum.toLowerCase(),
              )
              .firstOrNull;
          targetAlbum ??= await albumRepository.createAlbum(
            Album(id: '', title: desiredAlbum),
          );
          resolvedTargetAlbumId = targetAlbum.id;

          if (!albumChanged) {
            previousAlbumId = targetAlbum.id;
            if (track.trackNumber != null) {
              var insertedNewLink = false;
              try {
                await trackRepository.updateTrackAlbum(
                  track.id,
                  targetAlbum.id,
                  position: track.trackNumber,
                  discNumber: track.discNumber,
                );
              } on LyraBridgeException catch (e) {
                if (e.code != 404) rethrow;
                await trackRepository.addTrackAlbum(
                  track.id,
                  targetAlbum.id,
                  position: track.trackNumber,
                  discNumber: track.discNumber,
                );
                insertedNewLink = true;
              }
              currentPersistedTrack = _withAlbumProjection(
                currentPersistedTrack,
                albumTitle: targetAlbum.title,
                trackNumber: track.trackNumber,
                discNumber: insertedNewLink
                    ? track.discNumber
                    : (track.discNumber ?? rollbackDiscNumber),
              );
            } else {
              // UpdateTrackAlbum has no clearPosition flag; scope removal to
              // targetAlbum so sibling album links stay intact, then re-add.
              await trackRepository.removeTrackAlbum(
                track.id,
                albumId: targetAlbum.id,
              );
              try {
                await trackRepository.addTrackAlbum(
                  track.id,
                  targetAlbum.id,
                  position: null,
                  discNumber: track.discNumber ?? rollbackDiscNumber,
                );
                currentPersistedTrack = _withAlbumProjection(
                  currentPersistedTrack,
                  albumTitle: targetAlbum.title,
                  trackNumber: null,
                  discNumber: track.discNumber ?? rollbackDiscNumber,
                );
              } catch (_) {
                var rolledBack = false;
                try {
                  await trackRepository.addTrackAlbum(
                    track.id,
                    targetAlbum.id,
                    position: rollbackTrackNumber,
                    discNumber: rollbackDiscNumber,
                  );
                  rolledBack = true;
                } catch (_) {
                  // Best-effort rollback; preserve and rethrow original error.
                }
                if (!rolledBack) {
                  currentPersistedTrack = _withAlbumProjection(
                    currentPersistedTrack,
                    albumTitle: null,
                    trackNumber: null,
                    discNumber: null,
                  );
                }
                rethrow;
              }
            }
          } else {
            if (currentAlbum.isNotEmpty) {
              if (currentAlbum.toLowerCase() == desiredAlbum.toLowerCase()) {
                previousAlbumId = targetAlbum.id;
              } else {
                try {
                  final prevAlbums = await albumRepository.getAlbumsByTitle(
                    currentAlbum,
                  );
                  previousAlbumId = prevAlbums
                      .where(
                        (a) =>
                            a.title.trim().toLowerCase() ==
                            currentAlbum.toLowerCase(),
                      )
                      .firstOrNull
                      ?.id;
                } catch (_) {}
              }
              await trackRepository.removeTrackAlbum(track.id);
            }

            try {
              await trackRepository.addTrackAlbum(
                track.id,
                targetAlbum.id,
                position: track.trackNumber,
                discNumber: track.discNumber,
              );
              currentPersistedTrack = _withAlbumProjection(
                currentPersistedTrack,
                albumTitle: targetAlbum.title,
                trackNumber: track.trackNumber,
                discNumber: track.discNumber,
              );
            } catch (_) {
              var rolledBack = false;
              if (currentAlbum.isNotEmpty &&
                  previousAlbumId != null &&
                  previousAlbumId.isNotEmpty) {
                try {
                  await trackRepository.addTrackAlbum(
                    track.id,
                    previousAlbumId,
                    position: rollbackTrackNumber,
                    discNumber: rollbackDiscNumber,
                  );
                  rolledBack = true;
                } catch (_) {
                  // Best-effort rollback; preserve and rethrow original error.
                }
              }
              if (currentAlbum.isNotEmpty && !rolledBack) {
                currentPersistedTrack = _withAlbumProjection(
                  currentPersistedTrack,
                  albumTitle: null,
                  trackNumber: null,
                  discNumber: null,
                );
              }
              rethrow;
            }
          }
        }
        _invalidateCoverKeys(
          coverKeys: [
            'track:${track.id}',
            if (resolvedTargetAlbumId != null &&
                resolvedTargetAlbumId.isNotEmpty)
              'album:$resolvedTargetAlbumId',
            if (previousAlbumId != null && previousAlbumId.isNotEmpty)
              'album:$previousAlbumId',
            for (final artistId in affectedArtistIds) 'artist:$artistId',
          ],
          tileEntityIds: [
            if (resolvedTargetAlbumId != null &&
                resolvedTargetAlbumId.isNotEmpty)
              resolvedTargetAlbumId,
            if (previousAlbumId != null && previousAlbumId.isNotEmpty)
              previousAlbumId,
            ...affectedArtistIds,
          ],
        );
        coverInvalidated = true;
        try {
          final refetched = await trackRepository.getTrack(track.id);
          currentPersistedTrack = hydrateArtistName(refetched);
        } catch (_) {
          // Best-effort post-commit refresh; committed writes already succeeded.
          await reconcileTargetedFallback?.call();
        }
        return currentPersistedTrack;
      }

      if (artistSynced) {
        _invalidateCoverKeys(
          coverKeys: [
            'track:${track.id}',
            for (final artistId in affectedArtistIds) 'artist:$artistId',
          ],
          tileEntityIds: affectedArtistIds,
        );
        coverInvalidated = true;
        try {
          final refetched = await trackRepository.getTrack(track.id);
          currentPersistedTrack = hydrateArtistName(refetched);
        } catch (_) {
          // Best-effort post-commit refresh; committed writes already succeeded.
        }
        return currentPersistedTrack;
      }

      return hydrateArtistName(saved);
    } catch (e, st) {
      failedAfterPersist = true;
      Error.throwWithStackTrace(
        _wrapPartialTrackUpdateError(
          persistedTrack: currentPersistedTrack,
          artistsSynced: artistSynced,
          cause: e,
        ),
        st,
      );
    } finally {
      if (!coverInvalidated &&
          (failedAfterPersist ||
              artistSynced ||
              previousAlbumId != null ||
              resolvedTargetAlbumId != null)) {
        _invalidateCoverKeys(
          coverKeys: [
            'track:${track.id}',
            if (resolvedTargetAlbumId != null &&
                resolvedTargetAlbumId.isNotEmpty)
              'album:$resolvedTargetAlbumId',
            if (previousAlbumId != null && previousAlbumId.isNotEmpty)
              'album:$previousAlbumId',
            for (final artistId in affectedArtistIds) 'artist:$artistId',
          ],
          tileEntityIds: [
            if (resolvedTargetAlbumId != null &&
                resolvedTargetAlbumId.isNotEmpty)
              resolvedTargetAlbumId,
            if (previousAlbumId != null && previousAlbumId.isNotEmpty)
              previousAlbumId,
            ...affectedArtistIds,
          ],
        );
      }
    }
  }

  @override
  Future<Track> updateTrackWork(String trackId, String? workId) {
    return trackRepository.updateTrackWork(trackId, workId);
  }

  @override
  Future<WaveformData> getWaveform(
    String trackIdOrPcmHash, {
    int points = 120,
  }) {
    return audioRepository.getWaveform(trackIdOrPcmHash, points: points);
  }

  @override
  Future<LyricsData?> getTrackLyrics(String trackId, {String? language}) async {
    if (trackId.trim().isEmpty) return null;
    try {
      final records = await textRepository.getEntityTexts(
        trackId,
        role: 'lyrics',
        language: language,
      );
      if (records.isEmpty) return null;

      // Prefer synced LRC format when multiple lyrics records exist.
      final selected =
          records.where((r) => r.format.toLowerCase() == 'lrc').firstOrNull ??
          records.first;

      if (selected.textHash.isEmpty) return null;
      final fullRecord = await textRepository.getText(
        textHash: selected.textHash,
      );
      final content = fullRecord.content;
      if (content == null || content.trim().isEmpty) {
        return null;
      }

      final format = selected.format.trim().isNotEmpty
          ? selected.format
          : fullRecord.format;
      final parsed = LyricsData.parse(content, format: format);
      return parsed.lines.isEmpty ? null : parsed;
    } on LyraBridgeException catch (e) {
      if (e.code == 404) return null;
      rethrow;
    }
  }

  @override
  Future<List<TextAssetRecord>> getEntityTexts(
    String entityId, {
    String? role,
    String? language,
  }) async {
    if (entityId.trim().isEmpty) return const [];
    return textRepository.getEntityTexts(
      entityId.trim(),
      role: role,
      language: language,
    );
  }

  @override
  Future<TextAssetRecord> getText({
    String? textHash,
    String? entityId,
    String? role,
    String? language,
  }) {
    return textRepository.getText(
      textHash: textHash,
      entityId: entityId,
      role: role,
      language: language,
    );
  }

  @override
  Future<TextAssetRecord> saveText({
    required String entityId,
    required String role,
    String? content,
    String? format,
    String? language,
    String? textHash,
  }) {
    return textRepository.saveText(
      entityId: entityId,
      role: role,
      content: content,
      format: format,
      language: language,
      textHash: textHash,
    );
  }

  @override
  Future<void> unlinkText({
    required String entityId,
    required String textHash,
  }) {
    return textRepository.unlinkText(entityId: entityId, textHash: textHash);
  }

  @override
  Future<ImageAsset?> getTrackCover(String trackId) {
    if (trackId.trim().isEmpty) return Future.value(null);
    return _cachedCover(
      'track:$trackId',
      () => trackRepository.getTrackCover(trackId),
    );
  }

  @override
  Future<ImageAsset?> getAlbumCover(String albumId) {
    if (albumId.trim().isEmpty) return Future.value(null);
    return _cachedCover(
      'album:$albumId',
      () => albumRepository.getAlbumCover(albumId),
    );
  }

  @override
  Future<ImageAsset?> getArtistCover(String artistId) {
    if (artistId.trim().isEmpty) return Future.value(null);
    return _cachedCover(
      'artist:$artistId',
      () => artistRepository.getArtistCover(artistId),
    );
  }

  @override
  Future<ImageAsset?> getPlaylistCover(String playlistId) {
    if (playlistId.trim().isEmpty) return Future.value(null);
    return _cachedCover(
      'playlist:$playlistId',
      () => playlistRepository.getPlaylistCover(playlistId),
    );
  }

  @override
  Future<ImageAsset?> getTagCover(String tagId) {
    if (tagId.trim().isEmpty) return Future.value(null);
    return _cachedCover('tag:$tagId', () => imageRepository.getTagCover(tagId));
  }

  @override
  Future<ImageAsset?> getWorkCover(String workId) {
    if (workId.trim().isEmpty) return Future.value(null);
    return _cachedCover(
      'work:$workId',
      () => imageRepository.getWorkCover(workId),
    );
  }

  @override
  Future<CoverTileSet> getCollectionCoverTiles(
    String entityId, {
    int maxTiles = 9,
  }) {
    if (entityId.trim().isEmpty) {
      return Future<CoverTileSet>.value(CoverTileSet.empty(entityId: entityId));
    }
    final cacheKey = '$entityId:$maxTiles';
    if (_coverTileCache.containsKey(cacheKey)) {
      final cached = _coverTileCache.remove(cacheKey)!;
      _coverTileCache[cacheKey] = cached;
      return Future<CoverTileSet>.value(cached);
    }
    final inFlight = _inFlightCoverTiles[cacheKey];
    if (inFlight != null) {
      return inFlight;
    }
    final startRev = _coverRevision.value;
    late final Future<CoverTileSet> future;
    future = (() async {
      try {
        final result = await imageRepository.getCollectionCoverTiles(
          entityId,
          maxTiles: maxTiles,
        );
        if (_coverRevision.value == startRev) {
          _coverTileCache.remove(cacheKey);
          while (_coverTileCache.length >= _maxCoverCacheEntries) {
            _coverTileCache.remove(_coverTileCache.keys.first);
          }
          _coverTileCache[cacheKey] = result;
        }
        return result;
      } catch (_) {
        // Do not cache transient errors (e.g. HTTP 500) as permanent empty misses.
        return CoverTileSet.empty(entityId: entityId);
      } finally {
        if (identical(_inFlightCoverTiles[cacheKey], future)) {
          _inFlightCoverTiles.remove(cacheKey);
        }
      }
    })();
    _inFlightCoverTiles[cacheKey] = future;
    return future;
  }

  @override
  Future<List<ImageAsset>> getEntityImages(String entityId, {String? role}) {
    if (entityId.trim().isEmpty) return Future.value(const []);
    return imageRepository.getEntityImages(entityId, role: role);
  }

  @override
  Future<ImageAsset> ingestImage(
    String sourcePath, {
    String sourceType = 'local_import',
    String? note,
  }) {
    return imageRepository.ingestImage(
      sourcePath,
      sourceType: sourceType,
      note: note,
    );
  }

  @override
  Future<ImageAsset> setEntityImage({
    required String entityId,
    required String imageHash,
    required String role,
    bool? replaceRole,
  }) async {
    final result = await imageRepository.setEntityImage(
      entityId: entityId,
      imageHash: imageHash,
      role: role,
      replaceRole: replaceRole,
    );
    _invalidateCoverCaches();
    return result;
  }

  @override
  Future<int> unlinkEntityImage({
    required String entityId,
    String? imageHash,
    String? role,
  }) async {
    final removedCount = await imageRepository.unlinkEntityImage(
      entityId: entityId,
      imageHash: imageHash,
      role: role,
    );
    _invalidateCoverCaches();
    return removedCount;
  }

  @override
  Future<ImagePage> listImages({
    int offset = 0,
    int limit = 50,
    String? entityId,
    String? search,
  }) {
    return imageRepository.listImages(
      offset: offset,
      limit: limit,
      entityId: entityId,
      search: search,
    );
  }

  @override
  Future<void> deleteTrack(String trackId) async {
    await trackRepository.deleteTrack(trackId);
    _invalidateCoverKeys(coverKeys: ['track:$trackId']);
  }

  @override
  Future<void> deleteAudio(String pcmHash) {
    return audioRepository.deleteAudio(pcmHash);
  }

  @override
  Future<void> deleteAsset(String fileHash) {
    return assetRepository.deleteAsset(fileHash);
  }

  @override
  Future<void> updateTrackAlbum(
    String trackId,
    String albumId, {
    int? position,
    int? discNumber,
    bool clearDiscNumber = false,
  }) {
    return trackRepository.updateTrackAlbum(
      trackId,
      albumId,
      position: position,
      discNumber: discNumber,
      clearDiscNumber: clearDiscNumber,
    );
  }

  @override
  Future<List<Track>> getAlbumTracks(String albumId) {
    return albumRepository.getAlbumTracks(albumId);
  }

  @override
  Future<List<Track>> getArtistTracks(String artistId) {
    return artistRepository.getArtistTracks(artistId);
  }

  @override
  Future<List<Album>> getArtistAlbums(String artistId) {
    return artistRepository.getArtistAlbums(artistId);
  }

  @override
  Future<List<TrackArtistCredit>> getTrackArtists(String trackId) {
    return trackRepository.getTrackArtists(trackId);
  }

  @override
  Future<List<TrackArtistCredit>> setTrackArtists(
    String trackId,
    List<TrackArtistInput> artists,
  ) async {
    final affectedArtistIds = <String>{};
    var preFetchSucceeded = false;
    try {
      final previous = await trackRepository.getTrackArtists(trackId);
      preFetchSucceeded = true;
      for (final credit in previous) {
        final id = credit.artistId.trim();
        if (id.isNotEmpty) affectedArtistIds.add(id);
      }
    } catch (_) {
      // Best-effort pre-fetch so cache invalidation never blocks writes.
    }
    for (final input in artists) {
      final id = input.artistId?.trim();
      if (id != null && id.isNotEmpty) affectedArtistIds.add(id);
    }
    final result = await trackRepository.setTrackArtists(trackId, artists);
    for (final credit in result) {
      final id = credit.artistId.trim();
      if (id.isNotEmpty) affectedArtistIds.add(id);
    }
    if (!preFetchSucceeded) {
      // Previous artist IDs are unknown; clear all cover/collage caches so
      // removed artists cannot remain permanently stale.
      clearCoverCache();
    } else {
      _invalidateCoverKeys(
        coverKeys: [
          'track:$trackId',
          for (final artistId in affectedArtistIds) 'artist:$artistId',
        ],
        tileEntityIds: affectedArtistIds,
      );
    }
    return result;
  }

  @override
  Future<List<ArtistAlias>> listArtistAliases({String? artistId}) {
    return artistRepository.listAliases(artistId: artistId);
  }

  @override
  Future<ArtistAlias> addArtistAlias({
    required String artistId,
    required String aliasName,
    String source = 'manual',
  }) {
    return artistRepository.addAlias(
      artistId: artistId,
      aliasName: aliasName,
      source: source,
    );
  }

  @override
  Future<void> removeArtistAlias(String aliasId) {
    return artistRepository.removeAlias(aliasId);
  }

  @override
  Future<ArtistNameResolution> resolveArtistName(String name) {
    return artistRepository.resolveName(name);
  }

  @override
  Future<MergeArtistPreview> getMergeArtistPreview({
    required String targetArtistId,
    required List<String> sourceArtistIds,
    bool recordSourceNamesAsAliases = true,
    bool preferTargetRoleOnConflict = true,
  }) {
    return artistRepository.getMergeArtistPreview(
      targetArtistId: targetArtistId,
      sourceArtistIds: sourceArtistIds,
      recordSourceNamesAsAliases: recordSourceNamesAsAliases,
      preferTargetRoleOnConflict: preferTargetRoleOnConflict,
    );
  }

  @override
  Future<MergeArtistResult> mergeArtist({
    required String targetArtistId,
    required List<String> sourceArtistIds,
    bool recordSourceNamesAsAliases = true,
    bool preferTargetRoleOnConflict = true,
  }) async {
    final result = await artistRepository.mergeArtist(
      targetArtistId: targetArtistId,
      sourceArtistIds: sourceArtistIds,
      recordSourceNamesAsAliases: recordSourceNamesAsAliases,
      preferTargetRoleOnConflict: preferTargetRoleOnConflict,
    );
    clearCoverCache();
    return result;
  }

  @override
  Future<SplitArtistResult> splitArtist({
    required String sourceArtistId,
    required List<TrackArtistInput> targets,
    List<AliasRecordInput>? aliasesToRecord,
    bool deleteSourceIfEmpty = true,
    List<String>? trackIds,
  }) async {
    final result = await artistRepository.splitArtist(
      sourceArtistId: sourceArtistId,
      targets: targets,
      aliasesToRecord: aliasesToRecord,
      deleteSourceIfEmpty: deleteSourceIfEmpty,
      trackIds: trackIds,
    );
    clearCoverCache();
    return result;
  }
}
