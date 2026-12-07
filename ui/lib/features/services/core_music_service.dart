// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../../core/bridge/lyra_bridge.dart';
import '../../core/models/waveform_data.dart';
import '../../core/repositories/repositories.dart';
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
import 'music_service.dart';

/// Unified [MusicService] implementation backed by [LyraBridge] and domain repositories.
///
/// Transparently routes all catalog, CAS, cover art, waveform, and lyrics operations
/// through [LyraBridge] — targeting the native C++ Core on desktop or [MockLyraBridge]
/// on Flutter Web / `--dart-define=LYRA_MOCK=true`.
class CoreMusicService implements MusicService {
  static const int _pageSize = 100;
  static const int _maxCoverCacheEntries = 512;

  final LyraBridge _bridge;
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

  final Map<String, ImageAsset?> _coverCache = {};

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
           textRepository ?? TextRepository(bridge ?? LyraBridge.instance);

  /// The underlying bridge powering this service.
  LyraBridge get bridge => _bridge;

  /// Clears cached cover resolution entries (e.g., after catalog import or refresh).
  void clearCoverCache() {
    _coverCache.clear();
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
  ) async {
    if (_coverCache.containsKey(cacheKey)) {
      return _coverCache[cacheKey];
    }
    try {
      final result = await loader();
      if (_coverCache.length >= _maxCoverCacheEntries) {
        _coverCache.remove(_coverCache.keys.first);
      }
      _coverCache[cacheKey] = result;
      return result;
    } catch (_) {
      // Do not cache transient errors (e.g. HTTP 500) as permanent null misses.
      return null;
    }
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
  Future<void> deleteTag(String tagId) {
    return tagRepository.deleteTag(tagId);
  }

  @override
  Future<void> assignTag({
    required String entityId,
    required String tagId,
    String? entityType,
  }) {
    return tagRepository.assignTag(
      entityId: entityId,
      tagId: tagId,
      entityType: entityType,
    );
  }

  @override
  Future<void> removeTag({
    required String entityId,
    required String tagId,
    String? entityType,
  }) {
    return tagRepository.removeTag(
      entityId: entityId,
      tagId: tagId,
      entityType: entityType,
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

    for (final trackId in trackIds) {
      await playlistRepository.addPlaylistTrack(created.id, trackId);
    }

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
    _coverCache.remove('playlist:$playlistId');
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
    _coverCache.remove('album:$albumId');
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
    _coverCache.remove('artist:$artistId');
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
  Future<Work> updateWork(Work work) {
    return workRepository.updateWork(work);
  }

  @override
  Future<void> deleteWork(String workId) {
    return workRepository.deleteWork(workId);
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
    String? title,
    String? artist,
    String? album,
    String? format,
    int? sampleRate,
    int? bitDepth,
    String? simulatedHash,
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
  Future<SourceData?> getSourceData(String fileHash) async {
    if (fileHash.trim().isEmpty) return null;
    return sourceDataRepository.getSourceDataByAssetHash(fileHash);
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

    // Enrich with dimensions, dominant color, and role from the Image table when available.
    try {
      final response = await _bridge.executeCommand('db.browse_table', {
        'table': 'Image',
        'offset': 0,
        'limit': 50,
        'search': fileHash,
      });
      final data = response['data'];
      final rows = data is Map ? data['rows'] : null;
      if (rows is List) {
        for (final row in rows.whereType<Map>()) {
          final map = Map<String, dynamic>.from(row);
          if (map['file_hash']?.toString() == fileHash) {
            var role = map['role']?.toString();
            final imageHash = map['image_hash']?.toString() ?? '';
            if ((role == null || role.isEmpty) && imageHash.isNotEmpty) {
              try {
                final linkResp = await _bridge.executeCommand(
                  'db.browse_table',
                  {
                    'table': 'Entity_Images',
                    'offset': 0,
                    'limit': 50,
                    'search': imageHash,
                  },
                );
                final linkData = linkResp['data'];
                final linkRows = linkData is Map ? linkData['rows'] : null;
                if (linkRows is List) {
                  for (final link in linkRows.whereType<Map>()) {
                    if (link['image_hash']?.toString() == imageHash &&
                        link['role'] != null) {
                      role = link['role'].toString();
                      break;
                    }
                  }
                }
              } catch (_) {}
            }
            return ImageAsset.fromJson({
              ...map,
              'role': ?role,
              'mime_type': map['mime_type'] ?? asset.mimeType,
              'file_size': map['file_size'] ?? asset.fileSize,
              'path': ?resolvedPath,
            });
          }
        }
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
  Future<void> addTrackToPlaylist(String playlistId, String trackId) async {
    await playlistRepository.addPlaylistTrack(playlistId, trackId);
    _coverCache.remove('playlist:$playlistId');
  }

  @override
  Future<void> removeTrackFromPlaylist(
    String playlistId,
    String trackId, {
    int? atIndex,
  }) async {
    await playlistRepository.removePlaylistTrack(playlistId, trackId);
    _coverCache.remove('playlist:$playlistId');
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
    _coverCache.remove('playlist:$playlistId');
  }

  @override
  Future<Track> updateTrack(Track track, {bool clearWork = false}) async {
    if (_bridge.isMockMode) {
      return trackRepository.updateTrack(
        track,
        includeExplicitNulls: true,
        clearWork: clearWork,
      );
    }

    final saved = await trackRepository.updateTrack(
      track,
      includeExplicitNulls: false,
      clearWork: clearWork,
    );

    final desiredAlbum = track.albumTitle?.trim() ?? '';
    final currentAlbum = saved.albumTitle?.trim() ?? '';
    final albumChanged = desiredAlbum != currentAlbum;
    final trackNumberChanged = track.trackNumber != saved.trackNumber;

    if (albumChanged || (desiredAlbum.isNotEmpty && trackNumberChanged)) {
      if (desiredAlbum.isEmpty) {
        await trackRepository.removeTrackAlbum(track.id);
      } else {
        final existingAlbums = await albumRepository.getAlbumsByTitle(
          desiredAlbum,
        );
        Album? targetAlbum = existingAlbums
            .where(
              (a) => a.title.trim().toLowerCase() == desiredAlbum.toLowerCase(),
            )
            .firstOrNull;
        targetAlbum ??= await albumRepository.createAlbum(
          Album(id: '', title: desiredAlbum),
        );
        if (currentAlbum.isNotEmpty) {
          await trackRepository.removeTrackAlbum(track.id);
        }
        await trackRepository.addTrackAlbum(
          track.id,
          targetAlbum.id,
          position: track.trackNumber,
        );
      }
      _coverCache.remove('track:${track.id}');
      return trackRepository.getTrack(track.id);
    }

    return saved;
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

      final parsed = LyricsData.fromLrc(content);
      return parsed.lines.isEmpty ? null : parsed;
    } on LyraBridgeException catch (e) {
      if (e.code == 404) return null;
      rethrow;
    }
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
}
