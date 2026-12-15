// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:math' as math;

import '../../../features/cas_pool/models/engine_config.dart';
import '../mock_lyra_seed.dart';

/// Shared in-memory database state, validation envelopes, hydration helpers,
/// and cross-domain contracts for [MockLyraState] domain mixins.
abstract class MockLyraStateBase {
  static const int maxTextContentBytes = 2 * 1024 * 1024;
  static const int maxLanguageBytes = 64;
  static const int maxDomainListLimit = 100;
  static const int maxBrowseLimit = 1000;

  late List<Map<String, dynamic>> works;
  late List<Map<String, dynamic>> artists;
  late List<Map<String, dynamic>> albums;
  late List<Map<String, dynamic>> tracks;
  late List<Map<String, dynamic>> trackArtists;
  late List<Map<String, dynamic>> trackAlbums;
  late List<Map<String, dynamic>> playlists;
  late Map<String, List<String>> playlistTracks;
  late List<Map<String, dynamic>> tags;
  late List<Map<String, String>> entityTags;
  late List<Map<String, dynamic>> assets;
  late List<Map<String, dynamic>> audios;
  late List<Map<String, String>> audioAssets;
  late List<Map<String, dynamic>> images;
  late List<Map<String, dynamic>> entityImages;
  late List<Map<String, dynamic>> texts;
  late List<Map<String, String>> entityTexts;
  late Map<String, String> textContents;
  late List<Map<String, dynamic>> sourceData;
  late Map<String, Map<String, dynamic>> orphanInspections;
  late List<Map<String, dynamic>> diskUntracked;
  late List<Map<String, dynamic>> audioDevices;

  int _idCounter = 100;
  int waveformCacheBytes = 142 * 1024 * 1024;
  int waveformCacheFiles = 11;

  int databaseSizeBytes = 40265318; // ~38.4 MB
  int walSizeBytes = 163840; // 160 KB (40 uncommitted 4KB pages)
  int walUncommittedPages = 40;
  int reclaimableSizeBytes = 2097152; // 2 MB freelist
  String integrityStatus = 'Unknown';
  final int pageSizeBytes = 4096;
  final int schemaVersion = 12;
  final String sqliteVersion = '3.45.1';
  final String journalMode = 'WAL';

  String audioOutputDeviceId = 'default';
  double audioVolume = 1.0;
  String configUpdatedAt = '2026-01-01T00:00:00.000Z';
  Map<String, Map<String, String>> orphanPruneFailures = {};
  EngineConfig engineConfig = EngineConfig.defaults(
    storageRoot: MockLyraSeed.mockStorageRoot,
  );

  /// Registers a simulated disk/DB removal failure for [fileHash] during
  /// non-dry-run `cas.prune_orphans` calls.
  void setOrphanPruneFailure(
    String fileHash, {
    required String reason,
    String stage = 'remove',
    String? path,
  }) {
    orphanPruneFailures[fileHash.toLowerCase()] = {
      'reason': reason,
      'stage': stage,
      'path': ?path,
    };
  }

  /// Synchronizes volume from `audio.set_volume` into persisted engine config.
  void setAudioVolume(double volume) {
    audioVolume = volume.clamp(0.0, 1.0).toDouble();
    configUpdatedAt = DateTime.now().toUtc().toIso8601String();
  }

  /// Restores the entire in-memory database to the clean initial Demo catalog.
  void reset() {
    _idCounter = 100;
    works = cloneListOfMaps(MockLyraSeed.createInitialWorks());
    artists = cloneListOfMaps(MockLyraSeed.createInitialArtists());
    albums = cloneListOfMaps(MockLyraSeed.createInitialAlbums());
    tracks = cloneListOfMaps(MockLyraSeed.createInitialTracks());
    trackArtists = cloneListOfMaps(MockLyraSeed.createInitialTrackArtists());
    trackAlbums = cloneListOfMaps(MockLyraSeed.createInitialTrackAlbums());
    playlists = cloneListOfMaps(MockLyraSeed.createInitialPlaylists());
    playlistTracks = MockLyraSeed.createInitialPlaylistTracks().map(
      (k, v) => MapEntry(k, List<String>.from(v)),
    );
    tags = cloneListOfMaps(MockLyraSeed.createInitialTags());
    entityTags = MockLyraSeed.createInitialEntityTags()
        .map((e) => Map<String, String>.from(e))
        .toList();
    assets = cloneListOfMaps(MockLyraSeed.createInitialAssets());
    audios = cloneListOfMaps(MockLyraSeed.createInitialAudios());
    audioAssets = MockLyraSeed.createInitialAudioAssets()
        .map((e) => Map<String, String>.from(e))
        .toList();
    images = cloneListOfMaps(MockLyraSeed.createInitialImages());
    entityImages = cloneListOfMaps(MockLyraSeed.createInitialEntityImages());
    sourceData = cloneListOfMaps(MockLyraSeed.createInitialSourceData());
    orphanInspections = MockLyraSeed.createInitialOrphanInspections().map(
      (k, v) => MapEntry(k, cloneMap(v)),
    );
    diskUntracked = cloneListOfMaps(
      MockLyraSeed.createInitialDiskUntrackedFiles(),
    );
    orphanPruneFailures = {};
    audioDevices = cloneListOfMaps(MockLyraSeed.createInitialAudioDevices());

    texts = [];
    entityTexts = [];
    textContents = {};
    _seedInitialLyrics();

    waveformCacheBytes = 142 * 1024 * 1024;
    waveformCacheFiles = audios.length;
    databaseSizeBytes = 40265318;
    walSizeBytes = 163840;
    walUncommittedPages = 40;
    reclaimableSizeBytes = 2097152;
    integrityStatus = 'Unknown';
    audioOutputDeviceId = 'default';
    audioVolume = 1.0;
    configUpdatedAt = '2026-01-01T00:00:00.000Z';
    engineConfig = EngineConfig.defaults(
      storageRoot: MockLyraSeed.mockStorageRoot,
    );
  }

  void _seedInitialLyrics() {
    for (final track in tracks) {
      final trackId = track['id'] as String;
      final title = (track['title'] as String?) ?? 'Untitled Track';
      final artist = (track['artist_name'] as String?) ?? 'Unknown Artist';
      final content = MockLyraSeed.sampleLyricsForTrack(title, artist);
      final textHash = MockLyraSeed.deterministicHex64('lrc:$trackId:$content');
      final fileHash = MockLyraSeed.deterministicHex64('file:$textHash');
      final sizeBytes = utf8.encode(content).length;

      assets.add({
        'file_hash': fileHash,
        'mime_type': MockLyraSeed.mimeTypeForTextFormat('lrc'),
        'asset_type': 'text',
        'file_size': sizeBytes,
        'created_at': '2026-01-15T10:35:00.000Z',
        'verified': true,
      });
      texts.add({
        'text_hash': textHash,
        'file_hash': fileHash,
        'language': 'en',
        'encoding': 'utf-8',
        'format': 'lrc',
      });
      textContents[textHash] = content;
      entityTexts.add({
        'entity_id': trackId,
        'text_hash': textHash,
        'role': 'lyrics',
      });
    }
  }

  // ---------------------------------------------------------------------------
  // Envelope & Typed Parameter Extraction Helpers (Zero Unchecked Casts)
  // ---------------------------------------------------------------------------

  static Map<String, dynamic> ok(
    dynamic data, {
    int code = 200,
    String? message,
  }) => {'code': code, 'status': 'success', 'data': data, 'message': ?message};

  static Map<String, dynamic> err(int code, String errorType, String message) =>
      {
        'code': code,
        'status': 'error',
        'error': {'type': errorType, 'message': message},
        'message': message,
      };

  String nextId(String prefix) {
    _idCounter += 1;
    return '$prefix-${_idCounter.toString().padLeft(4, '0')}';
  }

  bool hasControlChars(String value) {
    for (final unit in value.codeUnits) {
      if (unit < 0x20 || unit == 0x7F) {
        return true;
      }
    }
    return false;
  }

  /// Rejects C0 control chars (other than `\t`, `\n`, `\r`) and DEL / C1
  /// controls (`0x7F..0x9F`), matching `TextService` content sanitization.
  bool hasDisallowedMultilineControlChars(String value) {
    for (final rune in value.runes) {
      if ((rune < 0x20 && rune != 0x09 && rune != 0x0A && rune != 0x0D) ||
          (rune >= 0x7F && rune <= 0x9F)) {
        return true;
      }
    }
    return false;
  }

  ({String? value, Map<String, dynamic>? error}) optString(
    Map<String, dynamic> params,
    String key, {
    bool allowEmpty = true,
  }) {
    if (!params.containsKey(key) || params[key] == null) {
      return (value: null, error: null);
    }
    final raw = params[key];
    if (raw is! String) {
      return (
        value: null,
        error: err(400, 'InvalidValue', "Parameter '$key' must be a string"),
      );
    }
    if (!allowEmpty && raw.trim().isEmpty) {
      return (
        value: null,
        error: err(
          400,
          'InvalidValue',
          "Parameter '$key' must be a non-empty string",
        ),
      );
    }
    return (value: raw, error: null);
  }

  ({int? value, Map<String, dynamic>? error}) optInt(
    Map<String, dynamic> params,
    String key,
  ) {
    if (!params.containsKey(key) || params[key] == null) {
      return (value: null, error: null);
    }
    final raw = params[key];
    if (raw is! int) {
      return (
        value: null,
        error: err(400, 'InvalidValue', "Parameter '$key' must be an integer"),
      );
    }
    return (value: raw, error: null);
  }

  ({double? value, Map<String, dynamic>? error}) optDouble(
    Map<String, dynamic> params,
    String key,
  ) {
    if (!params.containsKey(key) || params[key] == null) {
      return (value: null, error: null);
    }
    final raw = params[key];
    if (raw is! num || !raw.isFinite) {
      return (
        value: null,
        error: err(
          400,
          'InvalidValue',
          "Parameter '$key' must be a finite number",
        ),
      );
    }
    return (value: raw.toDouble(), error: null);
  }

  ({bool? value, Map<String, dynamic>? error}) optBool(
    Map<String, dynamic> params,
    String key,
  ) {
    if (!params.containsKey(key) || params[key] == null) {
      return (value: null, error: null);
    }
    final raw = params[key];
    if (raw is! bool) {
      return (
        value: null,
        error: err(400, 'InvalidValue', "Parameter '$key' must be a boolean"),
      );
    }
    return (value: raw, error: null);
  }

  ({String? value, Map<String, dynamic>? error}) reqString(
    Map<String, dynamic> params,
    String key,
  ) {
    if (!params.containsKey(key) || params[key] == null) {
      return (
        value: null,
        error: err(
          400,
          'MissingParameter',
          "Missing required parameter '$key'",
        ),
      );
    }
    final raw = params[key];
    if (raw is! String) {
      return (
        value: null,
        error: err(400, 'InvalidValue', "Parameter '$key' must be a string"),
      );
    }
    if (raw.trim().isEmpty) {
      return (
        value: null,
        error: err(
          400,
          'MissingParameter',
          "Missing required parameter '$key'",
        ),
      );
    }
    return (value: raw.trim(), error: null);
  }

  Map<String, dynamic>? validatePagination(
    Map<String, dynamic> params, {
    int defaultLimit = 20,
    int maxLimit = maxDomainListLimit,
  }) {
    if (params.containsKey('offset')) {
      final raw = params['offset'];
      if (raw == null || raw is! int) {
        return err(
          400,
          'InvalidValue',
          "Parameter 'offset' must be an integer",
        );
      }
      if (raw < 0) {
        return err(400, 'OutOfRange', "Parameter 'offset' must be >= 0");
      }
    }
    if (params.containsKey('limit')) {
      final raw = params['limit'];
      if (raw == null || raw is! int) {
        return err(400, 'InvalidValue', "Parameter 'limit' must be an integer");
      }
      if (raw < 1 || raw > maxLimit) {
        return err(
          400,
          'OutOfRange',
          "Parameter 'limit' must be between 1 and $maxLimit",
        );
      }
    }
    if (params.containsKey('search') && params['search'] != null) {
      final raw = params['search'];
      if (raw is! String || hasControlChars(raw)) {
        return err(
          400,
          'InvalidValue',
          "Parameter 'search' must be a single-line string",
        );
      }
    }
    return null;
  }

  ({int offset, int limit, String? search}) extractPagination(
    Map<String, dynamic> params, {
    int defaultLimit = 20,
  }) {
    final offset = (params['offset'] as int?) ?? 0;
    final limit = (params['limit'] as int?) ?? defaultLimit;
    final rawSearch = params['search'] as String?;
    final trimmed = rawSearch?.trim();
    return (
      offset: offset,
      limit: limit,
      search: (trimmed != null && trimmed.isNotEmpty) ? trimmed : null,
    );
  }

  Map<String, dynamic> paginate(
    List<Map<String, dynamic>> allItems,
    int offset,
    int limit,
  ) {
    final total = allItems.length;
    final start = offset.clamp(0, total);
    final end = math.min(start + limit, total);
    final slice = start < end
        ? allItems.sublist(start, end).map(cloneMap).toList()
        : <Map<String, dynamic>>[];
    return {'items': slice, 'total': total, 'offset': offset, 'limit': limit};
  }

  /// Resolves entity type across all 6 polymorphic `Entity` subtypes.
  String? entityTypeOf(String entityId) {
    if (tracks.any((t) => t['id'] == entityId)) return 'track';
    if (artists.any((a) => a['id'] == entityId)) return 'artist';
    if (albums.any((a) => a['id'] == entityId)) return 'album';
    if (works.any((w) => w['id'] == entityId)) return 'work';
    if (playlists.any((p) => p['id'] == entityId)) return 'playlist';
    if (tags.any((t) => t['id'] == entityId)) return 'tag';
    return null;
  }

  /// Resolves non-tag content entity type (`entity_type != 'tag'`), matching
  /// Core's tag/text attachment rules.
  String? contentEntityTypeOf(String entityId) {
    final t = entityTypeOf(entityId);
    return (t == null || t == 'tag') ? null : t;
  }

  // ---------------------------------------------------------------------------
  // Hydration Helpers
  // ---------------------------------------------------------------------------

  Map<String, dynamic> hydrateTrack(
    Map<String, dynamic> rawTrack, {
    String? anchorAlbumId,
    int? anchorTrackNumber,
    int? anchorDiscNumber,
    bool hasAnchorDisc = false,
  }) {
    final track = cloneMap(rawTrack);
    final trackId = track['id'] as String;
    final pcmHash = (track['pcm_hash'] as String?) ?? '';
    final workId = track['work_id'] as String?;

    String? workTitle;
    if (workId != null && workId.isNotEmpty) {
      final work = findById(works, workId);
      if (work != null) {
        workTitle = work['title'] as String?;
      }
    }

    String? artistName = track['artist_name'] as String?;
    final artistOverridden = track['_artist_overridden'] == true;
    if (!artistOverridden) {
      final artistLinks =
          trackArtists.where((l) => l['track_id'] == trackId).toList()..sort(
            (a, b) => ((a['position'] as int?) ?? 0).compareTo(
              (b['position'] as int?) ?? 0,
            ),
          );
      if (artistLinks.isNotEmpty) {
        final primaryArtist = findById(
          artists,
          artistLinks.first['artist_id'] as String,
        );
        if (primaryArtist != null) {
          if (artistName == null ||
              artistName.isEmpty ||
              !artistName.contains('&')) {
            artistName = primaryArtist['name'] as String?;
          }
        }
      }
    }

    String? albumTitle = track['album_title'] as String?;
    int? trackNumber = track['track_number'] as int?;
    int? discNumber = track['disc_number'] as int?;
    final albumOverridden = track['_album_overridden'] == true;
    if (anchorAlbumId != null) {
      final album = findById(albums, anchorAlbumId);
      if (album != null) {
        albumTitle = album['title'] as String?;
      }
      if (anchorTrackNumber != null) {
        trackNumber = anchorTrackNumber;
      }
      if (hasAnchorDisc) {
        discNumber = anchorDiscNumber;
      } else if (anchorDiscNumber != null) {
        discNumber = anchorDiscNumber;
      }
    } else if (!albumOverridden) {
      final albumLinks =
          trackAlbums.where((l) => l['track_id'] == trackId).toList()
            ..sort(compareTrackAlbumPrimary);
      if (albumLinks.isNotEmpty) {
        final firstLink = albumLinks.first;
        final album = findById(albums, firstLink['album_id'] as String);
        if (album != null) {
          albumTitle = album['title'] as String?;
        }
        trackNumber = (firstLink['position'] as int?) ?? trackNumber;
        if (firstLink.containsKey('disc_number')) {
          discNumber = firstLink['disc_number'] as int?;
        }
      }
    }

    String? format = track['format'] as String?;
    int? sampleRate = track['sample_rate'] as int?;
    int? bitDepth = track['bit_depth'] as int?;
    final audio = findAudio(pcmHash);
    if (audio != null) {
      sampleRate = audio['sample_rate'] as int?;
      bitDepth = audio['bit_depth'] as int?;
      final audioAssetList = assetsForAudio(pcmHash);
      if (audioAssetList.isNotEmpty) {
        final mime = (audioAssetList.first['mime_type'] as String?) ?? '';
        format = MockLyraSeed.formatLabelForMime(mime);
      }
    }

    return {
      'id': track['id'],
      'pcm_hash': pcmHash,
      'work_id': workId,
      'title': track['title'],
      'recording_year': track['recording_year'],
      'recording_month': track['recording_month'],
      'recording_day': track['recording_day'],
      'recording_location': track['recording_location'],
      'duration': track['duration'],
      'isrc': track['isrc'],
      'musicbrainz_id': track['musicbrainz_id'],
      'ytm_id': track['ytm_id'],
      'spotify_id': track['spotify_id'],
      'artist_name': artistName,
      'album_title': albumTitle,
      'work_title': workTitle,
      'format': format,
      'sample_rate': sampleRate,
      'bit_depth': bitDepth,
      'track_number': trackNumber,
      if (track['iswc'] != null) 'iswc': track['iswc'],
      if (track['genre'] != null) 'genre': track['genre'],
      'disc_number': discNumber,
      'verified': track['verified'] ?? true,
    };
  }

  Map<String, dynamic> hydrateAudio(Map<String, dynamic> rawAudio) {
    final audio = cloneMap(rawAudio);
    final pcmHash = audio['pcm_hash'] as String;
    audio['assets'] = assetsForAudio(pcmHash).map(cloneMap).toList();
    return audio;
  }

  Map<String, dynamic> hydratePlaylist(Map<String, dynamic> rawPlaylist) {
    final playlist = cloneMap(rawPlaylist);
    final id = playlist['id'] as String;
    playlist['track_ids'] = List<String>.from(playlistTracks[id] ?? const []);
    return playlist;
  }

  List<Map<String, dynamic>> assetsForAudio(String pcmHash) {
    final hashes = audioAssets
        .where((l) => l['pcm_hash'] == pcmHash)
        .map((l) => l['file_hash']!)
        .toSet();
    return assets.where((a) => hashes.contains(a['file_hash'])).toList();
  }

  Map<String, dynamic>? findById(List<Map<String, dynamic>> list, String id) {
    for (final item in list) {
      if (item['id'] == id) return item;
    }
    return null;
  }

  Map<String, dynamic>? findAudio(String pcmHash) {
    for (final item in audios) {
      if (item['pcm_hash'] == pcmHash) return item;
    }
    return null;
  }

  Map<String, dynamic>? findAsset(String fileHash) {
    for (final item in assets) {
      if (item['file_hash'] == fileHash) return item;
    }
    return null;
  }

  Map<String, dynamic>? findImage(String imageHash) {
    for (final item in images) {
      if (item['image_hash'] == imageHash || item['file_hash'] == imageHash) {
        return item;
      }
    }
    return null;
  }

  String mimeForExtension(String ext) {
    switch (ext) {
      case 'wav':
        return 'audio/wav';
      case 'mp3':
        return 'audio/mpeg';
      case 'm4a':
      case 'aac':
        return 'audio/aac';
      case 'ogg':
        return 'audio/ogg';
      default:
        return 'audio/flac';
    }
  }

  ({String? id, Map<String, dynamic>? error}) extractEntityIdOrAlias(
    Map<String, dynamic> params, {
    required String aliasKey,
    required String entityLabel,
  }) {
    final hasId = params.containsKey('id') && params['id'] != null;
    final hasAlias = params.containsKey(aliasKey) && params[aliasKey] != null;
    if (!hasId && !hasAlias) {
      return (
        id: null,
        error: err(
          400,
          'MissingParameter',
          "Missing required parameter '$aliasKey' or 'id'",
        ),
      );
    }
    final idVal = params['id'];
    final aliasVal = params[aliasKey];
    if ((hasId && (idVal is! String || idVal.trim().isEmpty)) ||
        (hasAlias && (aliasVal is! String || aliasVal.trim().isEmpty))) {
      return (
        id: null,
        error: err(400, 'InvalidValue', 'Invalid $entityLabel identifier'),
      );
    }
    if (hasId &&
        hasAlias &&
        (idVal as String).trim() != (aliasVal as String).trim()) {
      return (
        id: null,
        error: err(
          400,
          'InvalidValue',
          "Conflicting 'id' and '$aliasKey' parameters",
        ),
      );
    }
    final target = ((hasAlias ? aliasVal : idVal) as String).trim();
    return (id: target, error: null);
  }

  int compareTrackAlbumPrimary(Map<String, dynamic> a, Map<String, dynamic> b) {
    final discCmp = ((a['disc_number'] as int?) ?? 1).compareTo(
      (b['disc_number'] as int?) ?? 1,
    );
    if (discCmp != 0) return discCmp;
    final aPos = a['position'] as int?;
    final bPos = b['position'] as int?;
    if (aPos == null && bPos != null) return 1;
    if (aPos != null && bPos == null) return -1;
    if (aPos != null && bPos != null && aPos != bPos) {
      return aPos.compareTo(bPos);
    }
    return ((a['album_id'] as String?) ?? '').compareTo(
      (b['album_id'] as String?) ?? '',
    );
  }

  // ---------------------------------------------------------------------------
  // Cross-Domain Abstract Contracts
  // ---------------------------------------------------------------------------

  Map<String, dynamic> getAudioVersions(Map<String, dynamic> params);

  Map<String, dynamic> saveText(Map<String, dynamic> params);

  String? selectTrackPlaybackPcm(
    String trackPcm, {
    required bool pinVersion,
    String? preferredFormat,
    bool requireAsset = false,
  });

  // ---------------------------------------------------------------------------
  // Deep Clone Helpers
  // ---------------------------------------------------------------------------

  Map<String, dynamic> cloneMap(Map<String, dynamic> source) {
    final result = <String, dynamic>{};
    for (final entry in source.entries) {
      result[entry.key] = cloneValue(entry.value);
    }
    return result;
  }

  List<Map<String, dynamic>> cloneListOfMaps(
    List<Map<String, dynamic>> source,
  ) => source.map(cloneMap).toList();

  dynamic cloneValue(dynamic value) {
    if (value is Map<String, dynamic>) {
      return cloneMap(value);
    }
    if (value is Map) {
      return value.map((k, v) => MapEntry(k.toString(), cloneValue(v)));
    }
    if (value is List) {
      return value.map(cloneValue).toList();
    }
    return value;
  }
}
