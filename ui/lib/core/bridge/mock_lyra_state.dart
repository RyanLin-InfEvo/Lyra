// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:math' as math;

import '../../features/cas_pool/models/engine_config.dart';
import 'mock_audio_player.dart';
import 'mock_lyra_seed.dart';

/// Stateful in-memory database and domain engine backing [MockLyraBridge].
///
/// Mirrors the Core C++ SQLite schema (all 20 tables), hydration joins,
/// Single-Level Star Topology audio versioning, CAS maintenance, and
/// Database Explorer contracts in pure Dart.
class MockLyraState {
  static const int maxTextContentBytes = 2 * 1024 * 1024;
  static const int maxLanguageBytes = 64;
  static const int maxDomainListLimit = 100;
  static const int maxBrowseLimit = 1000;

  late List<Map<String, dynamic>> _works;
  late List<Map<String, dynamic>> _artists;
  late List<Map<String, dynamic>> _albums;
  late List<Map<String, dynamic>> _tracks;
  late List<Map<String, dynamic>> _trackArtists;
  late List<Map<String, dynamic>> _trackAlbums;
  late List<Map<String, dynamic>> _playlists;
  late Map<String, List<String>> _playlistTracks;
  late List<Map<String, dynamic>> _tags;
  late List<Map<String, String>> _entityTags;
  late List<Map<String, dynamic>> _assets;
  late List<Map<String, dynamic>> _audios;
  late List<Map<String, String>> _audioAssets;
  late List<Map<String, dynamic>> _images;
  late List<Map<String, dynamic>> _entityImages;
  late List<Map<String, dynamic>> _texts;
  late List<Map<String, String>> _entityTexts;
  late Map<String, String> _textContents;
  late List<Map<String, dynamic>> _sourceData;
  late Map<String, Map<String, dynamic>> _orphanInspections;
  late List<Map<String, dynamic>> _diskUntracked;
  late List<Map<String, dynamic>> _audioDevices;

  int _idCounter = 100;
  int _waveformCacheBytes = 142 * 1024 * 1024;
  int _waveformCacheFiles = 11;

  int _databaseSizeBytes = 40265318; // ~38.4 MB
  int _walSizeBytes = 163840; // 160 KB (40 uncommitted 4KB pages)
  int _walUncommittedPages = 40;
  int _reclaimableSizeBytes = 2097152; // 2 MB freelist
  String _integrityStatus = 'Unknown';
  final int _pageSizeBytes = 4096;
  final int _schemaVersion = 12;
  final String _sqliteVersion = '3.45.1';
  final String _journalMode = 'WAL';

  String _audioOutputDeviceId = 'default';
  double _audioVolume = 1.0;
  String _configUpdatedAt = '2026-01-01T00:00:00.000Z';
  Map<String, Map<String, String>> _orphanPruneFailures = {};
  EngineConfig _engineConfig = EngineConfig.defaults(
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
    _orphanPruneFailures[fileHash.toLowerCase()] = {
      'reason': reason,
      'stage': stage,
      'path': ?path,
    };
  }

  MockLyraState() {
    reset();
  }

  EngineConfig get engineConfig => _engineConfig;
  String get audioOutputDeviceId => _audioOutputDeviceId;
  double get audioVolume => _audioVolume;

  /// Synchronizes volume from `audio.set_volume` into persisted engine config.
  void setAudioVolume(double volume) {
    _audioVolume = volume.clamp(0.0, 1.0).toDouble();
    _configUpdatedAt = DateTime.now().toUtc().toIso8601String();
  }

  /// Restores the entire in-memory database to the clean initial Demo catalog.
  void reset() {
    _idCounter = 100;
    _works = _cloneListOfMaps(MockLyraSeed.createInitialWorks());
    _artists = _cloneListOfMaps(MockLyraSeed.createInitialArtists());
    _albums = _cloneListOfMaps(MockLyraSeed.createInitialAlbums());
    _tracks = _cloneListOfMaps(MockLyraSeed.createInitialTracks());
    _trackArtists = _cloneListOfMaps(MockLyraSeed.createInitialTrackArtists());
    _trackAlbums = _cloneListOfMaps(MockLyraSeed.createInitialTrackAlbums());
    _playlists = _cloneListOfMaps(MockLyraSeed.createInitialPlaylists());
    _playlistTracks = MockLyraSeed.createInitialPlaylistTracks().map(
      (k, v) => MapEntry(k, List<String>.from(v)),
    );
    _tags = _cloneListOfMaps(MockLyraSeed.createInitialTags());
    _entityTags = MockLyraSeed.createInitialEntityTags()
        .map((e) => Map<String, String>.from(e))
        .toList();
    _assets = _cloneListOfMaps(MockLyraSeed.createInitialAssets());
    _audios = _cloneListOfMaps(MockLyraSeed.createInitialAudios());
    _audioAssets = MockLyraSeed.createInitialAudioAssets()
        .map((e) => Map<String, String>.from(e))
        .toList();
    _images = _cloneListOfMaps(MockLyraSeed.createInitialImages());
    _entityImages = _cloneListOfMaps(MockLyraSeed.createInitialEntityImages());
    _sourceData = _cloneListOfMaps(MockLyraSeed.createInitialSourceData());
    _orphanInspections = MockLyraSeed.createInitialOrphanInspections().map(
      (k, v) => MapEntry(k, _cloneMap(v)),
    );
    _diskUntracked = _cloneListOfMaps(
      MockLyraSeed.createInitialDiskUntrackedFiles(),
    );
    _orphanPruneFailures = {};
    _audioDevices = _cloneListOfMaps(MockLyraSeed.createInitialAudioDevices());

    _texts = [];
    _entityTexts = [];
    _textContents = {};
    _seedInitialLyrics();

    _waveformCacheBytes = 142 * 1024 * 1024;
    _waveformCacheFiles = _audios.length;
    _databaseSizeBytes = 40265318;
    _walSizeBytes = 163840;
    _walUncommittedPages = 40;
    _reclaimableSizeBytes = 2097152;
    _integrityStatus = 'Unknown';
    _audioOutputDeviceId = 'default';
    _audioVolume = 1.0;
    _configUpdatedAt = '2026-01-01T00:00:00.000Z';
    _engineConfig = EngineConfig.defaults(
      storageRoot: MockLyraSeed.mockStorageRoot,
    );
  }

  void _seedInitialLyrics() {
    for (final track in _tracks) {
      final trackId = track['id'] as String;
      final title = (track['title'] as String?) ?? 'Untitled Track';
      final artist = (track['artist_name'] as String?) ?? 'Unknown Artist';
      final content = MockLyraSeed.sampleLyricsForTrack(title, artist);
      final textHash = MockLyraSeed.deterministicHex64('lrc:$trackId:$content');
      final fileHash = MockLyraSeed.deterministicHex64('file:$textHash');
      final sizeBytes = utf8.encode(content).length;

      _assets.add({
        'file_hash': fileHash,
        'mime_type': MockLyraSeed.mimeTypeForTextFormat('lrc'),
        'asset_type': 'text',
        'file_size': sizeBytes,
        'created_at': '2026-01-15T10:35:00.000Z',
        'verified': true,
      });
      _texts.add({
        'text_hash': textHash,
        'file_hash': fileHash,
        'language': 'en',
        'encoding': 'utf-8',
        'format': 'lrc',
      });
      _textContents[textHash] = content;
      _entityTexts.add({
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

  String _nextId(String prefix) {
    _idCounter += 1;
    return '$prefix-${_idCounter.toString().padLeft(4, '0')}';
  }

  static bool _hasControlChars(String value) {
    for (final unit in value.codeUnits) {
      if (unit < 0x20 || unit == 0x7F) {
        return true;
      }
    }
    return false;
  }

  /// Rejects C0 control chars (other than `\t`, `\n`, `\r`) and DEL / C1
  /// controls (`0x7F..0x9F`), matching `TextService` content sanitization.
  static bool _hasDisallowedMultilineControlChars(String value) {
    for (final rune in value.runes) {
      if ((rune < 0x20 && rune != 0x09 && rune != 0x0A && rune != 0x0D) ||
          (rune >= 0x7F && rune <= 0x9F)) {
        return true;
      }
    }
    return false;
  }

  static ({String? value, Map<String, dynamic>? error}) _optString(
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

  static ({int? value, Map<String, dynamic>? error}) _optInt(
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

  static ({double? value, Map<String, dynamic>? error}) _optDouble(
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

  static ({bool? value, Map<String, dynamic>? error}) _optBool(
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

  static ({String? value, Map<String, dynamic>? error}) _reqString(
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

  static Map<String, dynamic>? _validatePagination(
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
      if (raw is! String || _hasControlChars(raw)) {
        return err(
          400,
          'InvalidValue',
          "Parameter 'search' must be a single-line string",
        );
      }
    }
    return null;
  }

  static ({int offset, int limit, String? search}) _extractPagination(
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

  static Map<String, dynamic> _paginate(
    List<Map<String, dynamic>> allItems,
    int offset,
    int limit,
  ) {
    final total = allItems.length;
    final start = offset.clamp(0, total);
    final end = math.min(start + limit, total);
    final slice = start < end
        ? allItems.sublist(start, end).map(_cloneMap).toList()
        : <Map<String, dynamic>>[];
    return {'items': slice, 'total': total, 'offset': offset, 'limit': limit};
  }

  /// Resolves entity type across all 6 polymorphic `Entity` subtypes.
  String? _entityTypeOf(String entityId) {
    if (_tracks.any((t) => t['id'] == entityId)) return 'track';
    if (_artists.any((a) => a['id'] == entityId)) return 'artist';
    if (_albums.any((a) => a['id'] == entityId)) return 'album';
    if (_works.any((w) => w['id'] == entityId)) return 'work';
    if (_playlists.any((p) => p['id'] == entityId)) return 'playlist';
    if (_tags.any((t) => t['id'] == entityId)) return 'tag';
    return null;
  }

  /// Resolves non-tag content entity type (`entity_type != 'tag'`), matching
  /// Core's tag/text attachment rules.
  String? _contentEntityTypeOf(String entityId) {
    final t = _entityTypeOf(entityId);
    return (t == null || t == 'tag') ? null : t;
  }

  // ---------------------------------------------------------------------------
  // Hydration Helpers
  // ---------------------------------------------------------------------------

  Map<String, dynamic> _hydrateTrack(
    Map<String, dynamic> rawTrack, {
    String? anchorAlbumId,
    int? anchorTrackNumber,
    int? anchorDiscNumber,
    bool hasAnchorDisc = false,
  }) {
    final track = _cloneMap(rawTrack);
    final trackId = track['id'] as String;
    final pcmHash = (track['pcm_hash'] as String?) ?? '';
    final workId = track['work_id'] as String?;

    String? workTitle;
    if (workId != null && workId.isNotEmpty) {
      final work = _findById(_works, workId);
      if (work != null) {
        workTitle = work['title'] as String?;
      }
    }

    String? artistName = track['artist_name'] as String?;
    final artistOverridden = track['_artist_overridden'] == true;
    if (!artistOverridden) {
      final artistLinks =
          _trackArtists.where((l) => l['track_id'] == trackId).toList()..sort(
            (a, b) => ((a['position'] as int?) ?? 0).compareTo(
              (b['position'] as int?) ?? 0,
            ),
          );
      if (artistLinks.isNotEmpty) {
        final primaryArtist = _findById(
          _artists,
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
      final album = _findById(_albums, anchorAlbumId);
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
          _trackAlbums.where((l) => l['track_id'] == trackId).toList()
            ..sort(_compareTrackAlbumPrimary);
      if (albumLinks.isNotEmpty) {
        final firstLink = albumLinks.first;
        final album = _findById(_albums, firstLink['album_id'] as String);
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
    final audio = _findAudio(pcmHash);
    if (audio != null) {
      sampleRate = audio['sample_rate'] as int?;
      bitDepth = audio['bit_depth'] as int?;
      final audioAssetList = _assetsForAudio(pcmHash);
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

  Map<String, dynamic> _hydrateAudio(Map<String, dynamic> rawAudio) {
    final audio = _cloneMap(rawAudio);
    final pcmHash = audio['pcm_hash'] as String;
    audio['assets'] = _assetsForAudio(pcmHash).map(_cloneMap).toList();
    return audio;
  }

  Map<String, dynamic> _hydratePlaylist(Map<String, dynamic> rawPlaylist) {
    final playlist = _cloneMap(rawPlaylist);
    final id = playlist['id'] as String;
    playlist['track_ids'] = List<String>.from(_playlistTracks[id] ?? const []);
    return playlist;
  }

  List<Map<String, dynamic>> _assetsForAudio(String pcmHash) {
    final hashes = _audioAssets
        .where((l) => l['pcm_hash'] == pcmHash)
        .map((l) => l['file_hash']!)
        .toSet();
    return _assets.where((a) => hashes.contains(a['file_hash'])).toList();
  }

  Map<String, dynamic>? _findById(List<Map<String, dynamic>> list, String id) {
    for (final item in list) {
      if (item['id'] == id) return item;
    }
    return null;
  }

  Map<String, dynamic>? _findAudio(String pcmHash) {
    for (final item in _audios) {
      if (item['pcm_hash'] == pcmHash) return item;
    }
    return null;
  }

  Map<String, dynamic>? _findAsset(String fileHash) {
    for (final item in _assets) {
      if (item['file_hash'] == fileHash) return item;
    }
    return null;
  }

  Map<String, dynamic>? _findImage(String imageHash) {
    for (final item in _images) {
      if (item['image_hash'] == imageHash || item['file_hash'] == imageHash) {
        return item;
      }
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Domain: Works
  // ---------------------------------------------------------------------------

  Map<String, dynamic> listWorks(Map<String, dynamic> params) {
    final errRes = _validatePagination(params);
    if (errRes != null) return errRes;
    final p = _extractPagination(params);

    var filtered = _works;
    if (p.search != null) {
      final q = p.search!.toLowerCase();
      filtered = _works.where((w) {
        return ((w['title'] as String?) ?? '').toLowerCase().contains(q) ||
            ((w['iswc'] as String?) ?? '').toLowerCase().contains(q) ||
            ((w['composer'] as String?) ?? '').toLowerCase().contains(q) ||
            ((w['musicbrainz_id'] as String?) ?? '').toLowerCase().contains(q);
      }).toList();
    }
    return ok(_paginate(filtered, p.offset, p.limit));
  }

  Map<String, dynamic> getWork(Map<String, dynamic> params) {
    final idRes = _reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final work = _findById(_works, idRes.value!);
    if (work == null) {
      return err(404, 'WorkNotFound', 'Work not found: ${idRes.value}');
    }
    return ok(_cloneMap(work));
  }

  Map<String, dynamic> getWorksByTitle(Map<String, dynamic> params) {
    final titleRes = _reqString(params, 'title');
    if (titleRes.error != null) return titleRes.error!;
    final q = titleRes.value!.toLowerCase();
    final matches = _works
        .where((w) => ((w['title'] as String?) ?? '').toLowerCase().contains(q))
        .map(_cloneMap)
        .toList();
    return ok(matches);
  }

  Map<String, dynamic>? _validateWorkYears(int? startYear, int? endYear) {
    if (startYear != null && (startYear < 1 || startYear > 3000)) {
      return err(400, 'OutOfRange', 'composition_start_year must be 1..3000');
    }
    if (endYear != null && (endYear < 1 || endYear > 3000)) {
      return err(400, 'OutOfRange', 'composition_end_year must be 1..3000');
    }
    if (startYear != null && endYear != null && startYear > endYear) {
      return err(
        400,
        'OutOfRange',
        'composition_start_year cannot exceed composition_end_year',
      );
    }
    return null;
  }

  Map<String, dynamic> createWork(Map<String, dynamic> params) {
    final titleRes = _reqString(params, 'title');
    if (titleRes.error != null) return titleRes.error!;
    final idOpt = _optString(params, 'id');
    if (idOpt.error != null) return idOpt.error!;
    final startOpt = _optInt(params, 'composition_start_year');
    if (startOpt.error != null) return startOpt.error!;
    final endOpt = _optInt(params, 'composition_end_year');
    if (endOpt.error != null) return endOpt.error!;
    final dateTextOpt = _optString(params, 'composition_date_text');
    if (dateTextOpt.error != null) return dateTextOpt.error!;
    final iswcOpt = _optString(params, 'iswc');
    if (iswcOpt.error != null) return iswcOpt.error!;
    final mbOpt = _optString(params, 'musicbrainz_id');
    if (mbOpt.error != null) return mbOpt.error!;
    final composerOpt = _optString(params, 'composer');
    if (composerOpt.error != null) return composerOpt.error!;
    final lyricistOpt = _optString(params, 'lyricist');
    if (lyricistOpt.error != null) return lyricistOpt.error!;
    final movementOpt = _optString(params, 'movement');
    if (movementOpt.error != null) return movementOpt.error!;

    final yearErr = _validateWorkYears(startOpt.value, endOpt.value);
    if (yearErr != null) return yearErr;

    final iswc = iswcOpt.value;
    if (iswc != null &&
        iswc.isNotEmpty &&
        _works.any((w) => w['iswc'] == iswc)) {
      return err(409, 'Conflict', 'Duplicate ISWC: $iswc');
    }

    final id = (idOpt.value != null && idOpt.value!.isNotEmpty)
        ? idOpt.value!
        : _nextId('wrk');
    final record = <String, dynamic>{
      'id': id,
      'title': titleRes.value!,
      'composition_start_year': startOpt.value,
      'composition_end_year': endOpt.value,
      'composition_date_text': dateTextOpt.value,
      'iswc': iswc,
      'musicbrainz_id': mbOpt.value,
      if (composerOpt.value != null) 'composer': composerOpt.value,
      if (lyricistOpt.value != null) 'lyricist': lyricistOpt.value,
      if (movementOpt.value != null) 'movement': movementOpt.value,
    };
    _works.add(record);
    return ok(_cloneMap(record), code: 201, message: 'Create Work success.');
  }

  Map<String, dynamic> updateWork(Map<String, dynamic> params) {
    final idRes = _reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final work = _findById(_works, idRes.value!);
    if (work == null) {
      return err(404, 'WorkNotFound', 'Work not found: ${idRes.value}');
    }

    final titleOpt = _optString(params, 'title', allowEmpty: false);
    if (titleOpt.error != null) return titleOpt.error!;
    final startOpt = _optInt(params, 'composition_start_year');
    if (startOpt.error != null) return startOpt.error!;
    final endOpt = _optInt(params, 'composition_end_year');
    if (endOpt.error != null) return endOpt.error!;
    final dateTextOpt = _optString(params, 'composition_date_text');
    if (dateTextOpt.error != null) return dateTextOpt.error!;
    final iswcOpt = _optString(params, 'iswc');
    if (iswcOpt.error != null) return iswcOpt.error!;
    final mbOpt = _optString(params, 'musicbrainz_id');
    if (mbOpt.error != null) return mbOpt.error!;
    final composerOpt = _optString(params, 'composer');
    if (composerOpt.error != null) return composerOpt.error!;
    final lyricistOpt = _optString(params, 'lyricist');
    if (lyricistOpt.error != null) return lyricistOpt.error!;
    final movementOpt = _optString(params, 'movement');
    if (movementOpt.error != null) return movementOpt.error!;

    final effectiveStart =
        (params.containsKey('composition_start_year') &&
            params['composition_start_year'] != null)
        ? startOpt.value
        : work['composition_start_year'] as int?;
    final effectiveEnd =
        (params.containsKey('composition_end_year') &&
            params['composition_end_year'] != null)
        ? endOpt.value
        : work['composition_end_year'] as int?;
    final yearErr = _validateWorkYears(effectiveStart, effectiveEnd);
    if (yearErr != null) return yearErr;

    if (params.containsKey('iswc') &&
        iswcOpt.value != null &&
        iswcOpt.value!.isNotEmpty) {
      final dup = _works.any(
        (w) => w['id'] != work['id'] && w['iswc'] == iswcOpt.value,
      );
      if (dup) {
        return err(409, 'Conflict', 'Duplicate ISWC: ${iswcOpt.value}');
      }
    }

    const editableKeys = [
      'title',
      'composition_start_year',
      'composition_end_year',
      'composition_date_text',
      'iswc',
      'musicbrainz_id',
      'composer',
      'lyricist',
      'movement',
    ];
    bool updated = false;
    for (final k in editableKeys) {
      if (params.containsKey(k) && params[k] != null) {
        work[k] = params[k];
        updated = true;
      }
    }
    if (!updated) {
      return err(400, 'InvalidValue', 'No update fields provided');
    }
    return ok(_cloneMap(work), message: 'Update Work success.');
  }

  Map<String, dynamic> deleteWork(Map<String, dynamic> params) {
    final targetRes = _extractEntityIdOrAlias(
      params,
      aliasKey: 'work_id',
      entityLabel: 'work',
    );
    if (targetRes.error != null) return targetRes.error!;
    final targetId = targetRes.id!;
    final idx = _works.indexWhere((w) => w['id'] == targetId);
    if (idx < 0) {
      return err(404, 'WorkNotFound', 'Work not found: $targetId');
    }
    _works.removeAt(idx);
    for (final track in _tracks) {
      if (track['work_id'] == targetId) {
        track['work_id'] = null;
      }
    }
    _entityTags.removeWhere((e) => e['entity_id'] == targetId);
    _entityImages.removeWhere((e) => e['entity_id'] == targetId);
    _entityTexts.removeWhere((e) => e['entity_id'] == targetId);
    return ok({'id': targetId}, message: 'Delete Work success.');
  }

  // ---------------------------------------------------------------------------
  // Domain: Tracks
  // ---------------------------------------------------------------------------

  Map<String, dynamic> listTracks(Map<String, dynamic> params) {
    final errRes = _validatePagination(params);
    if (errRes != null) return errRes;
    final p = _extractPagination(params);

    var hydrated = _tracks.map(_hydrateTrack).toList();
    if (p.search != null) {
      final q = p.search!.toLowerCase();
      hydrated = hydrated.where((t) {
        return ((t['title'] as String?) ?? '').toLowerCase().contains(q) ||
            ((t['artist_name'] as String?) ?? '').toLowerCase().contains(q) ||
            ((t['album_title'] as String?) ?? '').toLowerCase().contains(q) ||
            ((t['format'] as String?) ?? '').toLowerCase().contains(q) ||
            ((t['pcm_hash'] as String?) ?? '').toLowerCase().contains(q);
      }).toList();
    }
    return ok(_paginate(hydrated, p.offset, p.limit));
  }

  Map<String, dynamic> getTrack(Map<String, dynamic> params) {
    final idRes = _reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final track = _findById(_tracks, idRes.value!);
    if (track == null) {
      return err(404, 'TrackNotFound', 'Track not found: ${idRes.value}');
    }
    return ok(_hydrateTrack(track));
  }

  Map<String, dynamic> getTracksByTitle(Map<String, dynamic> params) {
    final titleRes = _reqString(params, 'title');
    if (titleRes.error != null) return titleRes.error!;
    final q = titleRes.value!.toLowerCase();
    final matches = _tracks
        .where((t) => ((t['title'] as String?) ?? '').toLowerCase().contains(q))
        .map(_hydrateTrack)
        .toList();
    return ok(matches);
  }

  Map<String, dynamic> getTracksByPcmHash(Map<String, dynamic> params) {
    final hashRes = _reqString(params, 'pcm_hash');
    if (hashRes.error != null) return hashRes.error!;
    final target = hashRes.value!.trim();
    if (target.isEmpty) {
      return err(
        400,
        'InvalidValue',
        "Value of key 'pcm_hash' should not be blank.",
      );
    }
    final matches =
        _tracks
            .where((t) => ((t['pcm_hash'] as String?) ?? '').trim() == target)
            .map(_hydrateTrack)
            .toList()
          ..sort(
            (a, b) => ((a['id'] as String?) ?? '').compareTo(
              (b['id'] as String?) ?? '',
            ),
          );
    return ok({'tracks': matches});
  }

  Map<String, dynamic>? _validateTrackFields(Map<String, dynamic> params) {
    for (final key in [
      'id',
      'work_id',
      'title',
      'recording_location',
      'isrc',
      'iswc',
      'musicbrainz_id',
      'ytm_id',
      'spotify_id',
      'artist_name',
      'album_title',
      'format',
      'genre',
    ]) {
      final r = _optString(params, key);
      if (r.error != null) return r.error;
    }
    for (final key in [
      'recording_year',
      'recording_month',
      'recording_day',
      'duration',
      'duration_ms',
      'sample_rate',
      'bit_depth',
      'track_number',
      'disc_number',
    ]) {
      final r = _optInt(params, key);
      if (r.error != null) return r.error;
    }
    final ver = _optBool(params, 'verified');
    if (ver.error != null) return ver.error;

    final year = params['recording_year'] as int?;
    if (year != null && (year < 1 || year > 3000)) {
      return err(400, 'OutOfRange', 'recording_year must be 1..3000');
    }
    final month = params['recording_month'] as int?;
    if (month != null && (month < 1 || month > 12)) {
      return err(400, 'OutOfRange', 'recording_month must be 1..12');
    }
    final day = params['recording_day'] as int?;
    if (day != null && (day < 1 || day > 31)) {
      return err(400, 'OutOfRange', 'recording_day must be 1..31');
    }
    return null;
  }

  Map<String, dynamic> createTrack(Map<String, dynamic> params) {
    final pcmRes = _reqString(params, 'pcm_hash');
    if (pcmRes.error != null) return pcmRes.error!;
    final fieldErr = _validateTrackFields(params);
    if (fieldErr != null) return fieldErr;

    final rawWorkId = params['work_id'];
    if (rawWorkId != null) {
      final workId = (rawWorkId as String).trim();
      if (workId.isEmpty) {
        return err(
          400,
          'InvalidValue',
          "Parameter 'work_id' must be a non-empty string",
        );
      }
      if (_findById(_works, workId) == null) {
        return err(404, 'WorkNotFound', 'Work not found: $workId');
      }
    }

    final idOpt = params['id'] as String?;
    final id = (idOpt != null && idOpt.isNotEmpty) ? idOpt : _nextId('trk');
    final record = <String, dynamic>{
      'id': id,
      'pcm_hash': pcmRes.value!,
      'work_id': rawWorkId is String ? rawWorkId.trim() : null,
      'title': params['title'] ?? 'Untitled Track',
      'recording_year': params['recording_year'],
      'recording_month': params['recording_month'],
      'recording_day': params['recording_day'],
      'recording_location': params['recording_location'],
      'duration': params['duration'] ?? params['duration_ms'],
      'isrc': params['isrc'],
      'iswc': params['iswc'],
      'musicbrainz_id': params['musicbrainz_id'],
      'ytm_id': params['ytm_id'],
      'spotify_id': params['spotify_id'],
      'artist_name': params['artist_name'],
      'album_title': params['album_title'],
      'format': params['format'],
      'sample_rate': params['sample_rate'],
      'bit_depth': params['bit_depth'],
      'track_number': params['track_number'],
      'disc_number': params['disc_number'],
      'genre': params['genre'],
      'verified': params['verified'] ?? true,
    };
    _tracks.add(record);
    return ok(
      _hydrateTrack(record),
      code: 201,
      message: 'Create Track success.',
    );
  }

  Map<String, dynamic> updateTrack(Map<String, dynamic> params) {
    final idRes = _reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    if (params.containsKey('pcm_hash')) {
      final pcmOpt = _optString(params, 'pcm_hash', allowEmpty: false);
      if (pcmOpt.error != null) return pcmOpt.error!;
    }
    final fieldErr = _validateTrackFields(params);
    if (fieldErr != null) return fieldErr;

    if (params.containsKey('work_id') && params['work_id'] != null) {
      final workId = (params['work_id'] as String).trim();
      if (workId.isEmpty) {
        return err(
          400,
          'InvalidValue',
          "Parameter 'work_id' must be a non-empty string or null",
        );
      }
      if (_findById(_works, workId) == null) {
        return err(404, 'WorkNotFound', 'Work not found: $workId');
      }
    }

    final track = _findById(_tracks, idRes.value!);
    if (track == null) {
      return err(404, 'TrackNotFound', 'Track not found: ${idRes.value}');
    }
    final previousPcmHash = (track['pcm_hash'] as String?) ?? '';
    final hasExplicitDuration =
        (params.containsKey('duration') && params['duration'] != null) ||
        (params.containsKey('duration_ms') && params['duration_ms'] != null);
    const editableKeys = [
      'pcm_hash',
      'work_id',
      'title',
      'recording_year',
      'recording_month',
      'recording_day',
      'recording_location',
      'duration',
      'isrc',
      'iswc',
      'musicbrainz_id',
      'ytm_id',
      'spotify_id',
      'artist_name',
      'album_title',
      'format',
      'sample_rate',
      'bit_depth',
      'track_number',
      'disc_number',
      'genre',
      'verified',
    ];
    bool updated = false;
    for (final k in editableKeys) {
      if (params.containsKey(k)) {
        if (params[k] != null) {
          track[k] = k == 'work_id' ? (params[k] as String).trim() : params[k];
          updated = true;
          if (k == 'artist_name') track['_artist_overridden'] = true;
          if (k == 'album_title' || k == 'track_number') {
            track['_album_overridden'] = true;
          }
        } else if (k == 'artist_name' || k == 'album_title' || k == 'work_id') {
          track[k] = null;
          updated = true;
          if (k == 'artist_name') track['_artist_overridden'] = true;
          if (k == 'album_title') track['_album_overridden'] = true;
        }
      }
    }
    if (params.containsKey('duration_ms') &&
        params['duration_ms'] != null &&
        (!params.containsKey('duration') || params['duration'] == null)) {
      track['duration'] = params['duration_ms'];
      updated = true;
    }
    if (!updated) {
      return err(400, 'InvalidValue', 'No update fields provided');
    }
    if (params.containsKey('pcm_hash') && params['pcm_hash'] != null) {
      final newPcmHash = (track['pcm_hash'] as String?) ?? '';
      final audio = _findAudio(newPcmHash);
      if (audio != null) {
        track.remove('format');
        track.remove('sample_rate');
        track.remove('bit_depth');
        if (newPcmHash != previousPcmHash && !hasExplicitDuration) {
          final rawDuration = audio['duration'];
          if (rawDuration is num && rawDuration.isFinite && rawDuration >= 0) {
            track['duration'] = (rawDuration.toDouble() * 1000.0)
                .round()
                .clamp(0, 0xFFFFFFFF);
          } else {
            track['duration'] = null;
          }
        }
      }
    }
    return ok(_hydrateTrack(track), message: 'Update Track success.');
  }

  static const String _mockThumbnailBase64 =
      '/9j/4AAQSkZJRgABAQEASABIAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRof'
      'Hh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/wAALCAABAAEBAREA/8QAFAAB'
      'AAAAAAAAAAAAAAAAAAAACf/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AVN//2Q==';

  Map<String, dynamic> probeTrackMetadata(Map<String, dynamic> params) {
    final rawPath = params['source_path'];
    if (rawPath is String && _hasControlChars(rawPath)) {
      return err(
        400,
        'InvalidValue',
        "Value of key 'source_path' must not contain control characters.",
      );
    }
    final pathRes = _reqString(params, 'source_path');
    if (pathRes.error != null) return pathRes.error!;
    final trimmedPath = pathRes.value!;

    if (params.containsKey('include_cover_thumbnail') &&
        params['include_cover_thumbnail'] == null) {
      return err(
        400,
        'InvalidValue',
        "Value of key 'include_cover_thumbnail' must be a boolean, not null.",
      );
    }
    final includeThumbOpt = _optBool(params, 'include_cover_thumbnail');
    if (includeThumbOpt.error != null) return includeThumbOpt.error!;

    if (params.containsKey('cover_thumbnail_max_dim') &&
        params['cover_thumbnail_max_dim'] == null) {
      return err(
        400,
        'InvalidValue',
        "Value of key 'cover_thumbnail_max_dim' must be an integer, not null.",
      );
    }
    final maxDimOpt = _optInt(params, 'cover_thumbnail_max_dim');
    if (maxDimOpt.error != null) return maxDimOpt.error!;
    if (maxDimOpt.value != null &&
        (maxDimOpt.value! < 32 || maxDimOpt.value! > 512)) {
      return err(
        400,
        'OutOfRange',
        "Value of key 'cover_thumbnail_max_dim' must be between 32 and 512.",
      );
    }

    final includeThumb = includeThumbOpt.value ?? false;
    final fileName = trimmedPath.split(RegExp(r'[/\\]')).last;
    final extMatch = RegExp(r'\.([a-zA-Z0-9]+)$').firstMatch(fileName);
    final ext = (extMatch?.group(1) ?? 'flac').toLowerCase();
    final stem = fileName.replaceAll(RegExp(r'\.[a-zA-Z0-9]+$'), '');
    final fileHash = MockLyraSeed.deterministicHex64('file:$trimmedPath');
    final alreadyInCas =
        _findAsset(fileHash) != null ||
        _sourceData.any((s) => s['original_path'] == trimmedPath);
    final year = DateTime.now().year;

    return ok({
      'source_path': trimmedPath,
      'file_name': fileName,
      'fallback_title': stem,
      'file_size': 64250000,
      'file_hash': fileHash,
      'already_in_cas': alreadyInCas,
      'duration': 258.0,
      'sample_rate': 44100,
      'channels': 2,
      'format': ext.toUpperCase(),
      'title': stem.isEmpty ? 'Untitled Track' : stem,
      'artist': 'Imported Artist',
      'album': 'Imported Releases',
      'date': '$year-01-01',
      'recording_year': year,
      'recording_month': 1,
      'recording_day': 1,
      'track_number': '1/1',
      'parsed_track_position': 1,
      'has_cover_art': true,
      'cover_width': 600,
      'cover_height': 600,
      'cover_codec': 'mjpeg',
      'cover_thumbnail_base64': includeThumb ? _mockThumbnailBase64 : null,
      'cover_thumbnail_mime': includeThumb ? 'image/jpeg' : null,
      'embedded_lyrics': [
        {
          'language': 'en',
          'format': 'lrc',
          'line_count': 4,
          'preview': '[00:00.00] $stem',
        },
      ],
    });
  }

  Map<String, dynamic> importTrack(Map<String, dynamic> params) {
    final rawPath = params['source_path'];
    if (rawPath is String && _hasControlChars(rawPath)) {
      return err(
        400,
        'InvalidValue',
        "Value of key 'source_path' must not contain control characters.",
      );
    }
    final pathRes = _reqString(params, 'source_path');
    if (pathRes.error != null) return pathRes.error!;

    const boolFlagKeys = <String>[
      'import_embedded_title',
      'import_embedded_artist',
      'import_embedded_album',
      'import_embedded_date',
      'import_embedded_cover',
      'import_embedded_lyrics',
    ];
    final flagValues = <String, bool>{};
    for (final key in boolFlagKeys) {
      if (params.containsKey(key) && params[key] == null) {
        return err(400, 'InvalidValue', "Parameter '$key' must be a boolean");
      }
      final opt = _optBool(params, key);
      if (opt.error != null) return opt.error!;
      flagValues[key] = opt.value ?? true;
    }

    final titleOpt = _optString(params, 'title');
    if (titleOpt.error != null) return titleOpt.error!;
    final artistOpt = _optString(params, 'artist');
    if (artistOpt.error != null) return artistOpt.error!;
    final albumOpt = _optString(params, 'album');
    if (albumOpt.error != null) return albumOpt.error!;
    final formatOpt = _optString(params, 'format');
    if (formatOpt.error != null) return formatOpt.error!;
    final pcmOpt = _optString(params, 'pcm_hash');
    if (pcmOpt.error != null) return pcmOpt.error!;
    final sourceTypeOpt = _optString(params, 'source_type');
    if (sourceTypeOpt.error != null) return sourceTypeOpt.error!;
    final noteOpt = _optString(params, 'note');
    if (noteOpt.error != null) return noteOpt.error!;
    final sampleRateOpt = _optInt(params, 'sample_rate');
    if (sampleRateOpt.error != null) return sampleRateOpt.error!;
    final bitDepthOpt = _optInt(params, 'bit_depth');
    if (bitDepthOpt.error != null) return bitDepthOpt.error!;

    final importTitle = flagValues['import_embedded_title']!;
    final importArtist = flagValues['import_embedded_artist']!;
    final importAlbum = flagValues['import_embedded_album']!;
    final importDate = flagValues['import_embedded_date']!;
    final importLyrics = flagValues['import_embedded_lyrics']!;

    final trimmedPath = pathRes.value!;
    if (sourceTypeOpt.value != null && _hasControlChars(sourceTypeOpt.value!)) {
      return err(
        400,
        'InvalidValue',
        "Value of key 'source_type' must not contain control characters.",
      );
    }
    if (noteOpt.value != null &&
        _hasDisallowedMultilineControlChars(noteOpt.value!)) {
      return err(
        400,
        'InvalidValue',
        "Value of key 'note' must not contain disallowed control characters.",
      );
    }
    final fileName = trimmedPath.split(RegExp(r'[/\\]')).last;
    final extMatch = RegExp(r'\.([a-zA-Z0-9]+)$').firstMatch(fileName);
    final ext = (extMatch?.group(1) ?? 'flac').toLowerCase();
    final stem = fileName.replaceAll(RegExp(r'\.[a-zA-Z0-9]+$'), '');
    final title =
        (importTitle &&
            titleOpt.value != null &&
            titleOpt.value!.trim().isNotEmpty)
        ? titleOpt.value!.trim()
        : stem;
    final artistName = importArtist
        ? ((artistOpt.value != null && artistOpt.value!.trim().isNotEmpty)
              ? artistOpt.value!.trim()
              : 'Imported Artist')
        : null;
    final albumTitle = importAlbum
        ? ((albumOpt.value != null && albumOpt.value!.trim().isNotEmpty)
              ? albumOpt.value!.trim()
              : 'Imported Releases')
        : null;
    final sampleRate = sampleRateOpt.value ?? 44100;
    final bitDepth = bitDepthOpt.value ?? 16;
    final format =
        (formatOpt.value != null && formatOpt.value!.trim().isNotEmpty)
        ? formatOpt.value!.trim().toUpperCase()
        : ext.toUpperCase();
    final mimeType = _mimeForExtension(ext);

    final trackId = _nextId('trk-imported');
    final pcmHash = (pcmOpt.value != null && pcmOpt.value!.trim().isNotEmpty)
        ? pcmOpt.value!.trim()
        : MockLyraSeed.deterministicHex64('pcm:$trackId:$trimmedPath');
    final fileHash = MockLyraSeed.deterministicHex64('file:$trimmedPath');
    final nowIso = DateTime.now().toUtc().toIso8601String();

    Map<String, dynamic>? artist;
    if (artistName != null) {
      artist = _artists
          .where(
            (a) =>
                (a['name'] as String).toLowerCase() == artistName.toLowerCase(),
          )
          .firstOrNull;
      if (artist == null) {
        artist = {
          'id': _nextId('art'),
          'name': artistName,
          'role': 'main',
          'musicbrainz_id': null,
          'spotify_id': null,
          'ytm_id': null,
          'created_at': nowIso,
        };
        _artists.add(artist);
      }
    }

    Map<String, dynamic>? album;
    if (albumTitle != null) {
      album = _albums
          .where(
            (a) =>
                (a['title'] as String).toLowerCase() ==
                albumTitle.toLowerCase(),
          )
          .firstOrNull;
      if (album == null) {
        album = {
          'id': _nextId('alb'),
          'title': albumTitle,
          'artist_name': artistName ?? 'Unknown Artist',
          'release_year': importDate ? DateTime.now().year : null,
          'release_month': importDate ? 1 : null,
          'release_day': importDate ? 1 : null,
          'total_tracks': 1,
          'cover_art_hash': null,
          'cover_color': '#334155',
          'format': format,
          'created_at': nowIso,
        };
        _albums.add(album);
      }
    }

    if (_findAsset(fileHash) == null) {
      _assets.add({
        'file_hash': fileHash,
        'mime_type': mimeType,
        'asset_type': 'audio',
        'file_size': 64250000,
        'created_at': nowIso,
        'verified': true,
      });
    }
    if (_findAudio(pcmHash) == null) {
      _audios.add({
        'pcm_hash': pcmHash,
        'parent_hash': '',
        'quality_score': bitDepth >= 24 ? 96 : 88,
        'bit_depth': bitDepth,
        'sample_rate': sampleRate,
        'channels': 2,
        'duration': 258.0,
        'integrated_loudness': -14.0,
        'true_peak': -0.5,
      });
    }
    if (!_audioAssets.any(
      (l) => l['pcm_hash'] == pcmHash && l['file_hash'] == fileHash,
    )) {
      _audioAssets.add({'pcm_hash': pcmHash, 'file_hash': fileHash});
    }
    _sourceData.add({
      'id': _nextId('src'),
      'file_hash': fileHash,
      'source_type': sourceTypeOpt.value ?? 'local_import',
      'original_path': trimmedPath,
      'created_at': nowIso,
      'note': noteOpt.value ?? '',
    });

    final trackRecord = <String, dynamic>{
      'id': trackId,
      'pcm_hash': pcmHash,
      'work_id': null,
      'title': title,
      'recording_year': importDate ? DateTime.now().year : null,
      'recording_month': importDate ? 1 : null,
      'recording_day': importDate ? 1 : null,
      'recording_location': null,
      'duration': 258000,
      'isrc': null,
      'musicbrainz_id': null,
      'ytm_id': null,
      'spotify_id': null,
      'artist_name': artistName,
      'album_title': albumTitle,
      'track_number': album != null ? 1 : null,
      'disc_number': 1,
      'verified': true,
    };
    _tracks.insert(0, trackRecord);
    if (artist != null) {
      _trackArtists.add({
        'track_id': trackId,
        'artist_id': artist['id'],
        'role': 'main',
        'position': 0,
      });
    }
    if (album != null) {
      _trackAlbums.add({
        'track_id': trackId,
        'album_id': album['id'],
        'position': 1,
      });
    }

    // Mock state does not synthesize binary embedded cover image assets into CAS;
    // `import_embedded_cover` is validated above for RPC parity.
    final importedTexts = <Map<String, dynamic>>[];
    if (importLyrics) {
      final lyricsContent = MockLyraSeed.sampleLyricsForTrack(
        title,
        artistName ?? 'Unknown Artist',
      );
      final saveRes = saveText({
        'entity_id': trackId,
        'role': 'lyrics',
        'format': 'lrc',
        'language': 'en',
        'content': lyricsContent,
      });
      if (saveRes['code'] == 201 && saveRes['data'] is Map<String, dynamic>) {
        final saved = _cloneMap(saveRes['data'] as Map<String, dynamic>)
          ..remove('existing_same_slot_count');
        importedTexts.add(saved);
      }
    }

    final hydrated = _hydrateTrack(trackRecord);
    return ok({
      ...hydrated,
      'track_id': trackId,
      if (artist != null) 'artist_id': artist['id'],
      if (album != null) 'album_id': album['id'],
      'imported_texts': importedTexts,
    });
  }

  static String _mimeForExtension(String ext) {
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

  // ---------------------------------------------------------------------------
  // Domain: Artists & Albums & Relations
  // ---------------------------------------------------------------------------

  Map<String, dynamic> listArtists(Map<String, dynamic> params) {
    final errRes = _validatePagination(params);
    if (errRes != null) return errRes;
    final p = _extractPagination(params);

    var filtered = _artists;
    if (p.search != null) {
      final q = p.search!.toLowerCase();
      filtered = _artists.where((a) {
        return ((a['name'] as String?) ?? '').toLowerCase().contains(q) ||
            ((a['role'] as String?) ?? '').toLowerCase().contains(q);
      }).toList();
    }
    return ok(_paginate(filtered, p.offset, p.limit));
  }

  Map<String, dynamic> getArtist(Map<String, dynamic> params) {
    final idRes = _reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final artist = _findById(_artists, idRes.value!);
    if (artist == null) {
      return err(404, 'ArtistNotFound', 'Artist not found: ${idRes.value}');
    }
    return ok(_cloneMap(artist));
  }

  Map<String, dynamic> getArtistsByName(Map<String, dynamic> params) {
    final nameRes = _reqString(params, 'name');
    if (nameRes.error != null) return nameRes.error!;
    final q = nameRes.value!.toLowerCase();
    final matches = _artists
        .where((a) => ((a['name'] as String?) ?? '').toLowerCase().contains(q))
        .map(_cloneMap)
        .toList();
    return ok(matches);
  }

  Map<String, dynamic> createArtist(Map<String, dynamic> params) {
    final nameRes = _reqString(params, 'name');
    if (nameRes.error != null) return nameRes.error!;
    for (final k in ['id', 'role', 'musicbrainz_id', 'spotify_id', 'ytm_id']) {
      final r = _optString(params, k);
      if (r.error != null) return r.error!;
    }
    final idOpt = params['id'] as String?;
    final id = (idOpt != null && idOpt.isNotEmpty) ? idOpt : _nextId('art');
    final record = <String, dynamic>{
      'id': id,
      'name': nameRes.value!,
      'role': params['role'] ?? 'main',
      'musicbrainz_id': params['musicbrainz_id'],
      'spotify_id': params['spotify_id'],
      'ytm_id': params['ytm_id'],
      'created_at': DateTime.now().toUtc().toIso8601String(),
    };
    _artists.add(record);
    return ok(_cloneMap(record), code: 201, message: 'Create Artist success.');
  }

  Map<String, dynamic> updateArtist(Map<String, dynamic> params) {
    final idRes = _reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final nameOpt = _optString(params, 'name', allowEmpty: false);
    if (nameOpt.error != null) return nameOpt.error!;
    for (final k in ['role', 'musicbrainz_id', 'spotify_id', 'ytm_id']) {
      final r = _optString(params, k);
      if (r.error != null) return r.error!;
    }
    final artist = _findById(_artists, idRes.value!);
    if (artist == null) {
      return err(404, 'ArtistNotFound', 'Artist not found: ${idRes.value}');
    }
    const editableKeys = [
      'name',
      'role',
      'musicbrainz_id',
      'spotify_id',
      'ytm_id',
    ];
    bool updated = false;
    for (final k in editableKeys) {
      if (params.containsKey(k) && params[k] != null) {
        artist[k] = params[k];
        updated = true;
      }
    }
    if (!updated) {
      return err(400, 'InvalidValue', 'No update fields provided');
    }
    return ok(_cloneMap(artist), message: 'Update Artist success.');
  }

  Map<String, dynamic> deleteArtist(Map<String, dynamic> params) {
    final targetRes = _extractEntityIdOrAlias(
      params,
      aliasKey: 'artist_id',
      entityLabel: 'artist',
    );
    if (targetRes.error != null) return targetRes.error!;
    final targetId = targetRes.id!;
    final idx = _artists.indexWhere((a) => a['id'] == targetId);
    if (idx < 0) {
      return err(404, 'ArtistNotFound', 'Artist not found: $targetId');
    }
    _artists.removeAt(idx);
    _trackArtists.removeWhere((l) => l['artist_id'] == targetId);
    _entityTags.removeWhere((e) => e['entity_id'] == targetId);
    _entityImages.removeWhere((e) => e['entity_id'] == targetId);
    _entityTexts.removeWhere((e) => e['entity_id'] == targetId);
    return ok({'id': targetId}, message: 'Delete Artist success.');
  }

  Map<String, dynamic> getArtistTracks(Map<String, dynamic> params) {
    final idRes = _reqString(params, 'artist_id');
    if (idRes.error != null) return idRes.error!;
    final artistId = idRes.value!;
    if (_findById(_artists, artistId) == null) {
      return err(404, 'ArtistNotFound', 'Artist not found: $artistId');
    }
    final trackIds = _trackArtists
        .where((l) => l['artist_id'] == artistId)
        .map((l) => l['track_id'] as String)
        .toSet();
    final tracks = _tracks
        .where((t) => trackIds.contains(t['id']))
        .map(_hydrateTrack)
        .toList();
    return ok(tracks);
  }

  Map<String, dynamic> getArtistAlbums(Map<String, dynamic> params) {
    final idRes = _reqString(params, 'artist_id');
    if (idRes.error != null) return idRes.error!;
    final artistId = idRes.value!;
    if (_findById(_artists, artistId) == null) {
      return err(404, 'ArtistNotFound', 'Artist not found: $artistId');
    }
    final trackIds = _trackArtists
        .where((l) => l['artist_id'] == artistId)
        .map((l) => l['track_id'] as String)
        .toSet();
    final albumIds = _trackAlbums
        .where((l) => trackIds.contains(l['track_id']))
        .map((l) => l['album_id'] as String)
        .toSet();
    final albums = _albums
        .where((a) => albumIds.contains(a['id']))
        .map(_cloneMap)
        .toList();
    return ok(albums);
  }

  Map<String, dynamic> listAlbums(Map<String, dynamic> params) {
    final errRes = _validatePagination(params);
    if (errRes != null) return errRes;
    final p = _extractPagination(params);

    var filtered = _albums;
    if (p.search != null) {
      final q = p.search!.toLowerCase();
      filtered = _albums.where((a) {
        return ((a['title'] as String?) ?? '').toLowerCase().contains(q) ||
            ((a['artist_name'] as String?) ?? '').toLowerCase().contains(q);
      }).toList();
    }
    return ok(_paginate(filtered, p.offset, p.limit));
  }

  Map<String, dynamic> getAlbum(Map<String, dynamic> params) {
    final idRes = _reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final album = _findById(_albums, idRes.value!);
    if (album == null) {
      return err(404, 'AlbumNotFound', 'Album not found: ${idRes.value}');
    }
    return ok(_cloneMap(album));
  }

  Map<String, dynamic> getAlbumsByTitle(Map<String, dynamic> params) {
    final titleRes = _reqString(params, 'title');
    if (titleRes.error != null) return titleRes.error!;
    final q = titleRes.value!.toLowerCase();
    final matches = _albums
        .where((a) => ((a['title'] as String?) ?? '').toLowerCase().contains(q))
        .map(_cloneMap)
        .toList();
    return ok(matches);
  }

  Map<String, dynamic> createAlbum(Map<String, dynamic> params) {
    final titleRes = _reqString(params, 'title');
    if (titleRes.error != null) return titleRes.error!;
    for (final k in [
      'id',
      'artist_name',
      'artist',
      'cover_art_hash',
      'cover_color',
      'format',
    ]) {
      final r = _optString(params, k);
      if (r.error != null) return r.error!;
    }
    for (final k in [
      'release_year',
      'release_month',
      'release_day',
      'total_tracks',
    ]) {
      final r = _optInt(params, k);
      if (r.error != null) return r.error!;
    }
    final idOpt = params['id'] as String?;
    final id = (idOpt != null && idOpt.isNotEmpty) ? idOpt : _nextId('alb');
    final record = <String, dynamic>{
      'id': id,
      'title': titleRes.value!,
      'artist_name': params['artist_name'] ?? params['artist'],
      'release_year': params['release_year'],
      'release_month': params['release_month'],
      'release_day': params['release_day'],
      'total_tracks': params['total_tracks'] ?? 0,
      'cover_art_hash': params['cover_art_hash'],
      'cover_color': params['cover_color'] ?? '#1E293B',
      'format': params['format'] ?? 'FLAC',
      'created_at': DateTime.now().toUtc().toIso8601String(),
    };
    _albums.add(record);
    return ok(_cloneMap(record), code: 201, message: 'Create Album success.');
  }

  Map<String, dynamic> updateAlbum(Map<String, dynamic> params) {
    final idRes = _reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final titleOpt = _optString(params, 'title', allowEmpty: false);
    if (titleOpt.error != null) return titleOpt.error!;
    for (final k in [
      'artist_name',
      'cover_art_hash',
      'cover_color',
      'format',
    ]) {
      final r = _optString(params, k);
      if (r.error != null) return r.error!;
    }
    for (final k in [
      'release_year',
      'release_month',
      'release_day',
      'total_tracks',
    ]) {
      final r = _optInt(params, k);
      if (r.error != null) return r.error!;
    }
    final album = _findById(_albums, idRes.value!);
    if (album == null) {
      return err(404, 'AlbumNotFound', 'Album not found: ${idRes.value}');
    }
    const editableKeys = [
      'title',
      'artist_name',
      'release_year',
      'release_month',
      'release_day',
      'total_tracks',
      'cover_art_hash',
      'cover_color',
      'format',
    ];
    bool updated = false;
    for (final k in editableKeys) {
      if (params.containsKey(k) && params[k] != null) {
        album[k] = params[k];
        updated = true;
      }
    }
    if (!updated) {
      return err(400, 'InvalidValue', 'No update fields provided');
    }
    return ok(_cloneMap(album), message: 'Update Album success.');
  }

  Map<String, dynamic> deleteAlbum(Map<String, dynamic> params) {
    final targetRes = _extractEntityIdOrAlias(
      params,
      aliasKey: 'album_id',
      entityLabel: 'album',
    );
    if (targetRes.error != null) return targetRes.error!;
    final targetId = targetRes.id!;
    final idx = _albums.indexWhere((a) => a['id'] == targetId);
    if (idx < 0) {
      return err(404, 'AlbumNotFound', 'Album not found: $targetId');
    }
    _albums.removeAt(idx);
    _trackAlbums.removeWhere((l) => l['album_id'] == targetId);
    _entityTags.removeWhere((e) => e['entity_id'] == targetId);
    _entityImages.removeWhere((e) => e['entity_id'] == targetId);
    _entityTexts.removeWhere((e) => e['entity_id'] == targetId);
    return ok({'id': targetId}, message: 'Delete Album success.');
  }

  Map<String, dynamic> getAlbumTracks(Map<String, dynamic> params) {
    final idRes = _reqString(params, 'album_id');
    if (idRes.error != null) return idRes.error!;
    final albumId = idRes.value!;
    if (_findById(_albums, albumId) == null) {
      return err(404, 'AlbumNotFound', 'Album not found: $albumId');
    }
    final links = _trackAlbums.where((l) => l['album_id'] == albumId).toList()
      ..sort((a, b) {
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
        final aTitle =
            (_findById(_tracks, a['track_id'] as String)?['title'] as String?) ??
            '';
        final bTitle =
            (_findById(_tracks, b['track_id'] as String)?['title'] as String?) ??
            '';
        final titleCmp = aTitle.compareTo(bTitle);
        if (titleCmp != 0) return titleCmp;
        return (a['track_id'] as String).compareTo(b['track_id'] as String);
      });

    final result = <Map<String, dynamic>>[];
    for (final link in links) {
      final track = _findById(_tracks, link['track_id'] as String);
      if (track != null) {
        result.add(
          _hydrateTrack(
            track,
            anchorAlbumId: albumId,
            anchorTrackNumber: link['position'] as int?,
            anchorDiscNumber: link['disc_number'] as int?,
            hasAnchorDisc: true,
          ),
        );
      }
    }
    return ok(result);
  }

  // Track-Artist relations
  Map<String, dynamic> addTrackArtist(Map<String, dynamic> params) {
    final trackRes = _reqString(params, 'track_id');
    if (trackRes.error != null) return trackRes.error!;
    final artistRes = _reqString(params, 'artist_id');
    if (artistRes.error != null) return artistRes.error!;
    final roleRes = _reqString(params, 'role');
    if (roleRes.error != null) return roleRes.error!;
    final role = roleRes.value!;
    if (!MockLyraSeed.allowedArtistRoles.contains(role)) {
      return err(
        400,
        'InvalidValue',
        "Invalid 'role' '$role'. Must be one of ${MockLyraSeed.allowedArtistRoles.join(', ')}",
      );
    }
    final posOpt = _optInt(params, 'position');
    if (posOpt.error != null) return posOpt.error!;
    final position = posOpt.value ?? 0;
    if (position < 0) {
      return err(400, 'OutOfRange', "Parameter 'position' must be >= 0");
    }

    final trackId = trackRes.value!;
    final artistId = artistRes.value!;
    if (_findById(_tracks, trackId) == null) {
      return err(404, 'TrackNotFound', 'Track not found: $trackId');
    }
    if (_findById(_artists, artistId) == null) {
      return err(404, 'ArtistNotFound', 'Artist not found: $artistId');
    }
    final exists = _trackArtists.any(
      (l) => l['track_id'] == trackId && l['artist_id'] == artistId,
    );
    if (!exists) {
      _trackArtists.add({
        'track_id': trackId,
        'artist_id': artistId,
        'role': role,
        'position': position,
      });
    }
    return ok(
      {
        'track_id': trackId,
        'artist_id': artistId,
        'role': role,
        'position': position,
      },
      code: 201,
      message: 'Add TrackArtist success.',
    );
  }

  Map<String, dynamic> updateTrackArtist(Map<String, dynamic> params) {
    final trackRes = _reqString(params, 'track_id');
    if (trackRes.error != null) return trackRes.error!;
    final artistRes = _reqString(params, 'artist_id');
    if (artistRes.error != null) return artistRes.error!;

    final hasRole = params.containsKey('role');
    final hasPosition = params.containsKey('position');
    if (!hasRole && !hasPosition) {
      return err(400, 'InvalidValue', 'No update fields provided');
    }
    if (hasRole) {
      final roleOpt = _optString(params, 'role', allowEmpty: false);
      if (roleOpt.error != null) return roleOpt.error!;
      if (roleOpt.value == null ||
          !MockLyraSeed.allowedArtistRoles.contains(roleOpt.value)) {
        return err(
          400,
          'InvalidValue',
          "Invalid 'role'. Must be one of ${MockLyraSeed.allowedArtistRoles.join(', ')}",
        );
      }
    }
    if (hasPosition) {
      final posOpt = _optInt(params, 'position');
      if (posOpt.error != null || posOpt.value == null) {
        return err(
          400,
          'InvalidValue',
          "Parameter 'position' must be an integer",
        );
      }
      if (posOpt.value! < 0) {
        return err(400, 'OutOfRange', "Parameter 'position' must be >= 0");
      }
    }

    final link = _trackArtists
        .where(
          (l) =>
              l['track_id'] == trackRes.value &&
              l['artist_id'] == artistRes.value,
        )
        .firstOrNull;
    if (link == null) {
      return err(404, 'RelationNotFound', 'Track-Artist relation not found');
    }
    if (hasRole) link['role'] = params['role'];
    if (hasPosition) link['position'] = params['position'];
    return ok(_cloneMap(link), message: 'Update TrackArtist success.');
  }

  Map<String, dynamic> removeTrackArtist(Map<String, dynamic> params) {
    final trackRes = _reqString(params, 'track_id');
    if (trackRes.error != null) return trackRes.error!;
    final artistRes = _reqString(params, 'artist_id');
    if (artistRes.error != null) return artistRes.error!;
    final before = _trackArtists.length;
    _trackArtists.removeWhere(
      (l) =>
          l['track_id'] == trackRes.value && l['artist_id'] == artistRes.value,
    );
    if (_trackArtists.length == before) {
      return err(404, 'RelationNotFound', 'Track-Artist relation not found');
    }
    return ok({
      'track_id': trackRes.value,
      'artist_id': artistRes.value,
    }, message: 'Remove TrackArtist success.');
  }

  // Track-Album relations
  Map<String, dynamic> addTrackAlbum(Map<String, dynamic> params) {
    final trackRes = _reqString(params, 'track_id');
    if (trackRes.error != null) return trackRes.error!;
    final albumRes = _reqString(params, 'album_id');
    if (albumRes.error != null) return albumRes.error!;
    final posOpt = _optInt(params, 'position');
    if (posOpt.error != null) return posOpt.error!;
    final discOpt = _optInt(params, 'disc_number');
    if (discOpt.error != null) return discOpt.error!;
    if (discOpt.value != null && discOpt.value! < 1) {
      return err(
        400,
        'InvalidValue',
        "Parameter 'disc_number' must be >= 1",
      );
    }

    final trackId = trackRes.value!;
    final albumId = albumRes.value!;
    final track = _findById(_tracks, trackId);
    if (track == null) {
      return err(404, 'TrackNotFound', 'Track not found: $trackId');
    }
    if (_findById(_albums, albumId) == null) {
      return err(404, 'AlbumNotFound', 'Album not found: $albumId');
    }

    final existing = _trackAlbums
        .where((l) => l['track_id'] == trackId && l['album_id'] == albumId)
        .firstOrNull;
    if (existing != null) {
      existing['position'] = posOpt.value;
      existing['disc_number'] = discOpt.value;
    } else {
      _trackAlbums.add({
        'track_id': trackId,
        'album_id': albumId,
        if (posOpt.value != null) 'position': posOpt.value,
        'disc_number': discOpt.value,
      });
    }
    track['_album_overridden'] = false;

    return ok(
      {
        'track_id': trackId,
        'album_id': albumId,
        if (posOpt.value != null) 'position': posOpt.value,
        if (discOpt.value != null) 'disc_number': discOpt.value,
      },
      code: 201,
      message: 'Add Track_Album success.',
    );
  }

  Map<String, dynamic> updateTrackAlbum(Map<String, dynamic> params) {
    final trackRes = _reqString(params, 'track_id');
    if (trackRes.error != null) return trackRes.error!;
    final albumRes = _reqString(params, 'album_id');
    if (albumRes.error != null) return albumRes.error!;
    final hasPosition = params.containsKey('position');
    final hasDisc = params.containsKey('disc_number');
    if (!hasPosition && !hasDisc) {
      return err(
        400,
        'MissingParameter',
        "At least one of 'position' or 'disc_number' must be provided",
      );
    }
    int? nextPosition;
    if (hasPosition) {
      if (params['position'] == null) {
        return err(
          400,
          'InvalidValue',
          "Parameter 'position' cannot be null",
        );
      }
      final posOpt = _optInt(params, 'position');
      if (posOpt.error != null || posOpt.value == null) {
        return err(
          400,
          'InvalidValue',
          "Parameter 'position' must be an integer",
        );
      }
      nextPosition = posOpt.value;
    }
    bool clearDisc = false;
    int? nextDisc;
    if (hasDisc) {
      if (params['disc_number'] == null) {
        clearDisc = true;
      } else {
        final discOpt = _optInt(params, 'disc_number');
        if (discOpt.error != null || discOpt.value == null) {
          return err(
            400,
            'InvalidValue',
            "Parameter 'disc_number' must be an integer",
          );
        }
        if (discOpt.value! < 1) {
          return err(
            400,
            'InvalidValue',
            "Parameter 'disc_number' must be >= 1",
          );
        }
        nextDisc = discOpt.value;
      }
    }

    final link = _trackAlbums
        .where(
          (l) =>
              l['track_id'] == trackRes.value &&
              l['album_id'] == albumRes.value,
        )
        .firstOrNull;
    if (link == null) {
      return err(
        404,
        'RelationNotFound',
        'Relation between Track and Album not found.',
      );
    }
    if (nextPosition != null) {
      link['position'] = nextPosition;
    }
    if (clearDisc) {
      link['disc_number'] = null;
    } else if (nextDisc != null) {
      link['disc_number'] = nextDisc;
    }
    return ok({
      'track_id': trackRes.value,
      'album_id': albumRes.value,
      'position': ?nextPosition,
      if (clearDisc) 'disc_number': null else 'disc_number': ?nextDisc,
    }, message: 'Update Track_Album success.');
  }

  Map<String, dynamic> removeTrackAlbum(Map<String, dynamic> params) {
    final trackRes = _reqString(params, 'track_id');
    if (trackRes.error != null) return trackRes.error!;
    final trackId = trackRes.value!;

    String? albumId;
    if (params.containsKey('album_id')) {
      final rawAlbumId = params['album_id'];
      if (rawAlbumId == null ||
          rawAlbumId is! String ||
          rawAlbumId.trim().isEmpty) {
        return err(
          400,
          'InvalidValue',
          "Parameter 'album_id' must be a non-empty string",
        );
      }
      albumId = rawAlbumId.trim();
    }

    final track = _findById(_tracks, trackId);
    if (track == null) {
      return err(404, 'TrackNotFound', 'Track not found: $trackId');
    }

    if (albumId != null) {
      final before = _trackAlbums.length;
      _trackAlbums.removeWhere(
        (l) => l['track_id'] == trackId && l['album_id'] == albumId,
      );
      if (_trackAlbums.length == before) {
        return err(
          404,
          'RelationNotFound',
          'Relation between Track and Album not found.',
        );
      }
    } else {
      _trackAlbums.removeWhere((l) => l['track_id'] == trackId);
      track['album_title'] = null;
      track['track_number'] = null;
      track['_album_overridden'] = false;
    }

    return ok(<String, dynamic>{}, message: 'Remove Track_Album success.');
  }

  // ---------------------------------------------------------------------------
  // Domain: Library Query Projection (`library.query_tracks`)
  // ---------------------------------------------------------------------------

  static const Set<String> _allowedLibraryQueryKeys = {
    'search',
    'sort_by',
    'sort_dir',
    'artist_id',
    'album_id',
    'work_id',
    'tag_id',
    'playlist_id',
    'limit',
    'offset',
  };

  static const Set<String> _allowedLibrarySortBy = {
    'title',
    'artist',
    'album',
    'duration',
    'year',
    'created_at',
    'updated_at',
    'position',
    'sample_rate',
    'bit_depth',
  };

  int _audioVersionCountForPcmHash(String pcmHash) {
    if (pcmHash.isEmpty) return 0;
    final audio = _findAudio(pcmHash);
    if (audio == null) return 0;
    final parentHash = (audio['parent_hash'] as String?) ?? '';
    final hasValidParent =
        parentHash.isNotEmpty &&
        parentHash != pcmHash &&
        _findAudio(parentHash) != null;
    final masterHash = hasValidParent ? parentHash : pcmHash;
    int count = _findAudio(masterHash) != null ? 1 : 0;
    for (final a in _audios) {
      if (a['pcm_hash'] != masterHash && a['parent_hash'] == masterHash) {
        count++;
      }
    }
    return count;
  }

  Map<String, dynamic> queryLibraryTracks(Map<String, dynamic> params) {
    for (final entry in params.entries) {
      if (!_allowedLibraryQueryKeys.contains(entry.key)) {
        return err(400, 'InvalidValue', "Unknown parameter: '${entry.key}'.");
      }
      if (entry.value == null) {
        return err(
          400,
          'InvalidValue',
          "Value of key '${entry.key}' cannot be null.",
        );
      }
    }

    int limit = 200;
    if (params.containsKey('limit')) {
      final raw = params['limit'];
      if (raw is! int) {
        return err(400, 'InvalidValue', "Parameter 'limit' must be an integer");
      }
      if (raw < 1 || raw > 2000) {
        return err(
          400,
          'OutOfRange',
          "Parameter 'limit' must be between 1 and 2000",
        );
      }
      limit = raw;
    }

    int offset = 0;
    if (params.containsKey('offset')) {
      final raw = params['offset'];
      if (raw is! int) {
        return err(
          400,
          'InvalidValue',
          "Parameter 'offset' must be an integer",
        );
      }
      if (raw < 0) {
        return err(400, 'OutOfRange', "Parameter 'offset' must be >= 0");
      }
      offset = raw;
    }

    String sortBy = 'title';
    if (params.containsKey('sort_by')) {
      final raw = params['sort_by'];
      if (raw is! String || !_allowedLibrarySortBy.contains(raw)) {
        return err(400, 'InvalidValue', "Invalid sort_by value: '$raw'.");
      }
      sortBy = raw;
    }

    String sortDir = 'asc';
    if (params.containsKey('sort_dir')) {
      final raw = params['sort_dir'];
      if (raw is! String || (raw != 'asc' && raw != 'desc')) {
        return err(
          400,
          'InvalidValue',
          "Invalid sort_dir value: '$raw'. Must be 'asc' or 'desc'.",
        );
      }
      sortDir = raw;
    }

    String? search;
    if (params.containsKey('search')) {
      final raw = params['search'];
      if (raw is! String || _hasControlChars(raw)) {
        return err(
          400,
          'InvalidValue',
          "Parameter 'search' must be a single-line string",
        );
      }
      final trimmed = raw.trim();
      if (trimmed.isNotEmpty) {
        search = trimmed.toLowerCase();
      }
    }

    String? extractIdFilter(String key) {
      if (!params.containsKey(key)) return null;
      final raw = params[key];
      if (raw is! String || raw.trim().isEmpty) {
        return null;
      }
      return raw.trim();
    }

    for (final idKey in const [
      'artist_id',
      'album_id',
      'work_id',
      'tag_id',
      'playlist_id',
    ]) {
      if (params.containsKey(idKey)) {
        final raw = params[idKey];
        if (raw is! String || raw.trim().isEmpty) {
          return err(
            400,
            'InvalidValue',
            "Parameter '$idKey' must be a non-empty string",
          );
        }
      }
    }

    final filterArtistId = extractIdFilter('artist_id');
    final filterAlbumId = extractIdFilter('album_id');
    final filterWorkId = extractIdFilter('work_id');
    final filterTagId = extractIdFilter('tag_id');
    final filterPlaylistId = extractIdFilter('playlist_id');

    final playlistOrder = filterPlaylistId != null
        ? (_playlistTracks[filterPlaylistId] ?? const <String>[])
        : null;
    final playlistIndexByTrackId = <String, int>{};
    if (playlistOrder != null) {
      for (int i = 0; i < playlistOrder.length; i++) {
        playlistIndexByTrackId.putIfAbsent(playlistOrder[i], () => i);
      }
    }

    final projections =
        <
          ({
            Map<String, dynamic> json,
            int? playlistPos,
            int? albumDisc,
            int? albumPos,
          })
        >[];

    for (final rawTrack in _tracks) {
      final trackId = rawTrack['id'] as String;

      if (filterWorkId != null && rawTrack['work_id'] != filterWorkId) {
        continue;
      }
      if (filterPlaylistId != null &&
          !playlistIndexByTrackId.containsKey(trackId)) {
        continue;
      }

      final artistLinks =
          _trackArtists.where((l) => l['track_id'] == trackId).toList()
            ..sort((a, b) {
              final posCmp = ((a['position'] as int?) ?? 0).compareTo(
                (b['position'] as int?) ?? 0,
              );
              if (posCmp != 0) return posCmp;
              return ((a['artist_id'] as String?) ?? '').compareTo(
                (b['artist_id'] as String?) ?? '',
              );
            });

      if (filterArtistId != null &&
          !artistLinks.any((l) => l['artist_id'] == filterArtistId)) {
        continue;
      }

      final albumLinks =
          _trackAlbums.where((l) => l['track_id'] == trackId).toList()
            ..sort(_compareTrackAlbumPrimary);

      Map<String, dynamic>? matchedAlbumLink;
      if (filterAlbumId != null) {
        matchedAlbumLink = albumLinks
            .where((l) => l['album_id'] == filterAlbumId)
            .firstOrNull;
        if (matchedAlbumLink == null) continue;
      } else if (rawTrack['_album_overridden'] != true &&
          albumLinks.isNotEmpty) {
        matchedAlbumLink = albumLinks.first;
      }

      final tagIds =
          _entityTags
              .where((e) => e['entity_id'] == trackId)
              .map((e) => e['tag_id'] ?? '')
              .where((id) => id.isNotEmpty)
              .toSet()
              .toList()
            ..sort();

      if (filterTagId != null && !tagIds.contains(filterTagId)) {
        continue;
      }

      final anchorAlbumId = matchedAlbumLink?['album_id'] as String?;
      final anchorTrackNumber = matchedAlbumLink?['position'] as int?;
      final anchorDiscNumber = matchedAlbumLink?['disc_number'] as int?;
      final hydrated = _hydrateTrack(
        rawTrack,
        anchorAlbumId: anchorAlbumId,
        anchorTrackNumber: anchorTrackNumber,
        anchorDiscNumber: anchorDiscNumber,
        hasAnchorDisc: matchedAlbumLink != null,
      );

      final artistsArr = <Map<String, dynamic>>[];
      for (final link in artistLinks) {
        final aid = (link['artist_id'] as String?) ?? '';
        final artist = _findById(_artists, aid);
        if (artist == null) continue;
        artistsArr.add({
          'artist_id': aid,
          'name': artist['name'] as String? ?? '',
          'role': link['role'],
          'position': link['position'],
        });
      }

      if (search != null) {
        final matchesTitle = ((hydrated['title'] as String?) ?? '')
            .toLowerCase()
            .contains(search);
        final matchesWork = ((hydrated['work_title'] as String?) ?? '')
            .toLowerCase()
            .contains(search);
        final matchesArtist =
            ((hydrated['artist_name'] as String?) ?? '').toLowerCase().contains(
              search,
            ) ||
            artistsArr.any(
              (a) => ((a['name'] as String?) ?? '').toLowerCase().contains(
                search!,
              ),
            );
        final matchesAlbum = ((hydrated['album_title'] as String?) ?? '')
            .toLowerCase()
            .contains(search);
        final matchesIsrc = ((hydrated['isrc'] as String?) ?? '')
            .toLowerCase()
            .contains(search);
        if (!matchesTitle &&
            !matchesWork &&
            !matchesArtist &&
            !matchesAlbum &&
            !matchesIsrc) {
          continue;
        }
      }

      final pcmHash = (hydrated['pcm_hash'] as String?) ?? '';
      final itemJson = <String, dynamic>{
        ...hydrated,
        'album_id': anchorAlbumId,
        'created_at': rawTrack['created_at'],
        'updated_at': rawTrack['updated_at'],
        'version_count': _audioVersionCountForPcmHash(pcmHash),
        'artists': artistsArr,
        'tag_ids': tagIds,
      };

      projections.add((
        json: itemJson,
        playlistPos: playlistIndexByTrackId[trackId],
        albumDisc: matchedAlbumLink != null ? (anchorDiscNumber ?? 1) : null,
        albumPos: matchedAlbumLink != null ? anchorTrackNumber : null,
      ));
    }

    int compareNullable<T extends Comparable<Object>>(
      T? a,
      T? b, {
      required bool desc,
    }) {
      if (a == null && b == null) return 0;
      if (a == null) return 1; // NULLs always sort LAST
      if (b == null) return -1;
      final cmp = a.compareTo(b);
      return desc ? -cmp : cmp;
    }

    final isDesc = sortDir == 'desc';
    projections.sort((a, b) {
      int cmp = 0;
      switch (sortBy) {
        case 'title':
          cmp = compareNullable(
            (a.json['title'] as String?)?.toLowerCase(),
            (b.json['title'] as String?)?.toLowerCase(),
            desc: isDesc,
          );
          break;
        case 'artist':
          cmp = compareNullable(
            (a.json['artist_name'] as String?)?.toLowerCase(),
            (b.json['artist_name'] as String?)?.toLowerCase(),
            desc: isDesc,
          );
          break;
        case 'album':
          cmp = compareNullable(
            (a.json['album_title'] as String?)?.toLowerCase(),
            (b.json['album_title'] as String?)?.toLowerCase(),
            desc: isDesc,
          );
          break;
        case 'duration':
          cmp = compareNullable(
            a.json['duration'] as int?,
            b.json['duration'] as int?,
            desc: isDesc,
          );
          break;
        case 'year':
          cmp = compareNullable(
            a.json['recording_year'] as int?,
            b.json['recording_year'] as int?,
            desc: isDesc,
          );
          break;
        case 'created_at':
          cmp = compareNullable(
            a.json['created_at'] as String?,
            b.json['created_at'] as String?,
            desc: isDesc,
          );
          break;
        case 'updated_at':
          cmp = compareNullable(
            a.json['updated_at'] as String?,
            b.json['updated_at'] as String?,
            desc: isDesc,
          );
          break;
        case 'position':
          if (filterPlaylistId != null) {
            cmp = compareNullable(a.playlistPos, b.playlistPos, desc: isDesc);
          } else {
            cmp = compareNullable(a.albumDisc, b.albumDisc, desc: isDesc);
            if (cmp == 0) {
              cmp = compareNullable(a.albumPos, b.albumPos, desc: isDesc);
            }
          }
          break;
        case 'sample_rate':
          cmp = compareNullable(
            a.json['sample_rate'] as int?,
            b.json['sample_rate'] as int?,
            desc: isDesc,
          );
          break;
        case 'bit_depth':
          cmp = compareNullable(
            a.json['bit_depth'] as int?,
            b.json['bit_depth'] as int?,
            desc: isDesc,
          );
          break;
      }
      if (cmp != 0) return cmp;
      return ((a.json['id'] as String?) ?? '').compareTo(
        (b.json['id'] as String?) ?? '',
      );
    });

    final totalCount = projections.length;
    final start = offset.clamp(0, totalCount);
    final end = math.min(start + limit, totalCount);
    final slice = start < end
        ? projections.sublist(start, end).map((e) => _cloneMap(e.json)).toList()
        : <Map<String, dynamic>>[];

    return ok({
      'items': slice,
      'total_count': totalCount,
      'offset': offset,
      'limit': limit,
    });
  }

  // ---------------------------------------------------------------------------
  // Domain: Playlists & Playlist_Track
  // ---------------------------------------------------------------------------

  Map<String, dynamic> listPlaylists(Map<String, dynamic> params) {
    final errRes = _validatePagination(params);
    if (errRes != null) return errRes;
    final p = _extractPagination(params);

    var hydrated = _playlists.map(_hydratePlaylist).toList();
    if (p.search != null) {
      final q = p.search!.toLowerCase();
      hydrated = hydrated.where((pl) {
        return ((pl['title'] as String?) ?? '').toLowerCase().contains(q) ||
            ((pl['description'] as String?) ?? '').toLowerCase().contains(q);
      }).toList();
    }
    return ok(_paginate(hydrated, p.offset, p.limit));
  }

  Map<String, dynamic> getPlaylist(Map<String, dynamic> params) {
    final idRes = _reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final pl = _findById(_playlists, idRes.value!);
    if (pl == null) {
      return err(404, 'PlaylistNotFound', 'Playlist not found: ${idRes.value}');
    }
    return ok(_hydratePlaylist(pl));
  }

  Map<String, dynamic> getPlaylistsByTitle(Map<String, dynamic> params) {
    final titleRes = _reqString(params, 'title');
    if (titleRes.error != null) return titleRes.error!;
    final q = titleRes.value!.toLowerCase();
    final matches = _playlists
        .where((p) => ((p['title'] as String?) ?? '').toLowerCase().contains(q))
        .map(_hydratePlaylist)
        .toList();
    return ok(matches);
  }

  Map<String, dynamic> createPlaylist(Map<String, dynamic> params) {
    final titleRes = _reqString(params, 'title');
    if (titleRes.error != null) return titleRes.error!;
    final idOpt = _optString(params, 'id');
    if (idOpt.error != null) return idOpt.error!;
    final descOpt = _optString(params, 'description');
    if (descOpt.error != null) return descOpt.error!;

    final trackIds = <String>[];
    if (params.containsKey('track_ids') && params['track_ids'] != null) {
      final rawTrackIds = params['track_ids'];
      if (rawTrackIds is! List) {
        return err(
          400,
          'InvalidValue',
          "Parameter 'track_ids' must be an array of strings",
        );
      }
      for (final item in rawTrackIds) {
        if (item is! String || item.trim().isEmpty) {
          return err(
            400,
            'InvalidValue',
            "All entries in 'track_ids' must be non-empty strings",
          );
        }
        trackIds.add(item.trim());
      }
    }

    final id = (idOpt.value != null && idOpt.value!.isNotEmpty)
        ? idOpt.value!
        : _nextId('pl');
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final record = <String, dynamic>{
      'id': id,
      'title': titleRes.value!,
      'description': descOpt.value,
      'created_at': nowIso,
      'updated_at': nowIso,
    };
    _playlists.insert(0, record);
    _playlistTracks[id] = trackIds;
    return ok(
      _hydratePlaylist(record),
      code: 201,
      message: 'Create Playlist success.',
    );
  }

  Map<String, dynamic> updatePlaylist(Map<String, dynamic> params) {
    final idRes = _reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final titleOpt = _optString(params, 'title', allowEmpty: false);
    if (titleOpt.error != null) return titleOpt.error!;
    final descOpt = _optString(params, 'description');
    if (descOpt.error != null) return descOpt.error!;

    final pl = _findById(_playlists, idRes.value!);
    if (pl == null) {
      return err(404, 'PlaylistNotFound', 'Playlist not found: ${idRes.value}');
    }
    bool updated = false;
    if (params.containsKey('title') && params['title'] != null) {
      pl['title'] = titleOpt.value;
      updated = true;
    }
    if (params.containsKey('description') && params['description'] != null) {
      pl['description'] = descOpt.value;
      updated = true;
    }
    if (!updated) {
      return err(400, 'InvalidValue', 'No update fields provided');
    }
    pl['updated_at'] = DateTime.now().toUtc().toIso8601String();
    return ok(_hydratePlaylist(pl), message: 'Update Playlist success.');
  }

  ({String? id, Map<String, dynamic>? error}) _extractEntityIdOrAlias(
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

  ({String? id, Map<String, dynamic>? error}) _extractPlaylistIdOrAlias(
    Map<String, dynamic> params,
  ) => _extractEntityIdOrAlias(
    params,
    aliasKey: 'playlist_id',
    entityLabel: 'playlist',
  );

  Map<String, dynamic> deletePlaylist(Map<String, dynamic> params) {
    final targetRes = _extractPlaylistIdOrAlias(params);
    if (targetRes.error != null) return targetRes.error!;
    final targetId = targetRes.id!;
    final idx = _playlists.indexWhere((p) => p['id'] == targetId);
    if (idx < 0) {
      return err(404, 'PlaylistNotFound', 'Playlist not found: $targetId');
    }
    _playlists.removeAt(idx);
    _playlistTracks.remove(targetId);
    _entityTags.removeWhere((e) => e['entity_id'] == targetId);
    _entityImages.removeWhere((e) => e['entity_id'] == targetId);
    _entityTexts.removeWhere((e) => e['entity_id'] == targetId);
    return ok({'id': targetId}, message: 'Delete Playlist success.');
  }

  Map<String, dynamic> addPlaylistTrack(Map<String, dynamic> params) {
    final plRes = _reqString(params, 'playlist_id');
    if (plRes.error != null) return plRes.error!;
    final trackRes = _reqString(params, 'track_id');
    if (trackRes.error != null) return trackRes.error!;
    final posOpt = _optInt(params, 'position');
    if (posOpt.error != null) return posOpt.error!;

    final playlistId = plRes.value!;
    final trackId = trackRes.value!;
    final pl = _findById(_playlists, playlistId);
    if (pl == null) {
      return err(404, 'PlaylistNotFound', 'Playlist not found: $playlistId');
    }
    if (_findById(_tracks, trackId) == null) {
      return err(404, 'TrackNotFound', 'Track not found: $trackId');
    }
    final list = _playlistTracks.putIfAbsent(playlistId, () => <String>[]);
    if (!list.contains(trackId)) {
      final pos = posOpt.value;
      if (pos != null && pos >= 0 && pos <= list.length) {
        list.insert(pos, trackId);
      } else {
        list.add(trackId);
      }
      pl['updated_at'] = DateTime.now().toUtc().toIso8601String();
    }
    return ok(
      {'playlist_id': playlistId, 'track_id': trackId},
      code: 201,
      message: 'Add PlaylistTrack success.',
    );
  }

  Map<String, dynamic> removePlaylistTrack(Map<String, dynamic> params) {
    final plRes = _reqString(params, 'playlist_id');
    if (plRes.error != null) return plRes.error!;
    final trackRes = _reqString(params, 'track_id');
    if (trackRes.error != null) return trackRes.error!;

    final playlistId = plRes.value!;
    final trackId = trackRes.value!;
    final pl = _findById(_playlists, playlistId);
    if (pl == null) {
      return err(404, 'PlaylistNotFound', 'Playlist not found: $playlistId');
    }
    final list = _playlistTracks[playlistId] ?? <String>[];
    final removed = list.remove(trackId);
    if (!removed) {
      return err(
        404,
        'RelationNotFound',
        'Track $trackId not in playlist $playlistId',
      );
    }
    pl['updated_at'] = DateTime.now().toUtc().toIso8601String();
    return ok({
      'playlist_id': playlistId,
      'track_id': trackId,
    }, message: 'Remove PlaylistTrack success.');
  }

  Map<String, dynamic> getPlaylistTracks(Map<String, dynamic> params) {
    final targetRes = _extractPlaylistIdOrAlias(params);
    if (targetRes.error != null) return targetRes.error!;
    return ok(
      List<String>.from(_playlistTracks[targetRes.id!] ?? const <String>[]),
    );
  }

  Map<String, dynamic> reorderPlaylistTracks(Map<String, dynamic> params) {
    final plRes = _reqString(params, 'playlist_id');
    if (plRes.error != null) return plRes.error!;
    if (!params.containsKey('old_index') || !params.containsKey('new_index')) {
      return err(
        400,
        'MissingParameter',
        "Missing required parameters 'old_index' and 'new_index'",
      );
    }
    final oldIndex = params['old_index'];
    final newIndex = params['new_index'];
    if (oldIndex is! int || newIndex is! int) {
      return err(
        400,
        'InvalidValue',
        "'old_index' and 'new_index' must be integers",
      );
    }
    final playlistId = plRes.value!;
    final pl = _findById(_playlists, playlistId);
    if (pl == null) {
      return err(404, 'PlaylistNotFound', 'Playlist not found: $playlistId');
    }
    final list = _playlistTracks[playlistId] ?? <String>[];
    if (list.isEmpty ||
        oldIndex < 0 ||
        newIndex < 0 ||
        oldIndex >= list.length ||
        newIndex >= list.length) {
      return err(400, 'OutOfRange', 'Index out of range.');
    }
    if (oldIndex != newIndex) {
      final moved = list.removeAt(oldIndex);
      list.insert(newIndex, moved);
      pl['updated_at'] = DateTime.now().toUtc().toIso8601String();
    }
    return ok({
      'playlist_id': playlistId,
      'track_ids': List<String>.from(list),
    }, message: 'Reorder PlaylistTracks success.');
  }

  // ---------------------------------------------------------------------------
  // Domain: Assets & Audio
  // ---------------------------------------------------------------------------

  int _countAssetReferences(String fileHash) {
    int count = 0;
    for (final link in _audioAssets) {
      if (link['file_hash'] == fileHash) count++;
    }
    for (final img in _images) {
      if (img['file_hash'] == fileHash) count++;
    }
    for (final txt in _texts) {
      if (txt['file_hash'] == fileHash) count++;
    }
    return count;
  }

  Map<String, dynamic> _hydrateAsset(Map<String, dynamic> asset) {
    final copy = _cloneMap(asset);
    final hash = (copy['file_hash'] as String?) ?? '';
    copy['reference_count'] = _countAssetReferences(hash);
    return copy;
  }

  Map<String, dynamic> listAssets(Map<String, dynamic> params) {
    final errRes = _validatePagination(params);
    if (errRes != null) return errRes;
    final p = _extractPagination(params);

    var filtered = _assets;
    if (p.search != null) {
      final q = p.search!.toLowerCase();
      filtered = _assets.where((a) {
        return ((a['file_hash'] as String?) ?? '').toLowerCase().contains(q) ||
            ((a['mime_type'] as String?) ?? '').toLowerCase().contains(q) ||
            ((a['asset_type'] as String?) ?? '').toLowerCase().contains(q);
      }).toList();
    }
    final hydrated = filtered.map(_hydrateAsset).toList();
    return ok(_paginate(hydrated, p.offset, p.limit));
  }

  Map<String, dynamic> getAsset(Map<String, dynamic> params) {
    final hashRes = _reqString(params, 'file_hash');
    if (hashRes.error != null) return hashRes.error!;
    final asset = _findAsset(hashRes.value!);
    if (asset == null) {
      return err(404, 'AssetNotFound', 'Asset not found: ${hashRes.value}');
    }
    return ok(_hydrateAsset(asset));
  }

  Map<String, dynamic> createAsset(Map<String, dynamic> params) {
    final hashRes = _reqString(params, 'file_hash');
    if (hashRes.error != null) return hashRes.error!;
    final mimeOpt = _optString(params, 'mime_type');
    if (mimeOpt.error != null) return mimeOpt.error!;
    final typeOpt = _optString(params, 'asset_type');
    if (typeOpt.error != null) return typeOpt.error!;
    final createdOpt = _optString(params, 'created_at');
    if (createdOpt.error != null) return createdOpt.error!;
    final pcmOpt = _optString(params, 'pcm_hash', allowEmpty: false);
    if (pcmOpt.error != null) return pcmOpt.error!;
    final sizeOpt = _optInt(params, 'file_size');
    if (sizeOpt.error != null) return sizeOpt.error!;
    final verOpt = _optBool(params, 'verified');
    if (verOpt.error != null) return verOpt.error!;

    final trimmed = hashRes.value!;
    var asset = _findAsset(trimmed);
    if (asset == null) {
      asset = <String, dynamic>{
        'file_hash': trimmed,
        'mime_type': mimeOpt.value ?? 'application/octet-stream',
        'asset_type': typeOpt.value ?? 'other',
        'file_size': sizeOpt.value ?? 0,
        'created_at':
            createdOpt.value ?? DateTime.now().toUtc().toIso8601String(),
        'verified': verOpt.value ?? true,
      };
      _assets.add(asset);
    }

    // Core CreateAsset atomically links Audio_Asset (creating Audio if absent)
    // when pcm_hash is supplied.
    if (pcmOpt.value != null) {
      final pcmHash = pcmOpt.value!.trim();
      if (_findAudio(pcmHash) == null) {
        _audios.add({
          'pcm_hash': pcmHash,
          'parent_hash': '',
          'quality_score': 0,
          'bit_depth': 16,
          'sample_rate': 44100,
          'channels': 2,
          'duration': 0.0,
          'integrated_loudness': 0.0,
          'true_peak': 0.0,
        });
      }
      if (!_audioAssets.any(
        (l) => l['pcm_hash'] == pcmHash && l['file_hash'] == trimmed,
      )) {
        _audioAssets.add({'pcm_hash': pcmHash, 'file_hash': trimmed});
      }
    }

    return ok(_cloneMap(asset), code: 201, message: 'Create Asset success.');
  }

  Map<String, dynamic> updateAsset(Map<String, dynamic> params) {
    final hashRes = _reqString(params, 'file_hash');
    if (hashRes.error != null) return hashRes.error!;
    final mimeOpt = _optString(params, 'mime_type');
    if (mimeOpt.error != null) return mimeOpt.error!;
    final typeOpt = _optString(params, 'asset_type');
    if (typeOpt.error != null) return typeOpt.error!;
    final sizeOpt = _optInt(params, 'file_size');
    if (sizeOpt.error != null) return sizeOpt.error!;
    final verOpt = _optBool(params, 'verified');
    if (verOpt.error != null) return verOpt.error!;

    final asset = _findAsset(hashRes.value!);
    if (asset == null) {
      return err(404, 'AssetNotFound', 'Asset not found: ${hashRes.value}');
    }
    bool updated = false;
    for (final k in ['mime_type', 'asset_type', 'file_size', 'verified']) {
      if (params.containsKey(k) && params[k] != null) {
        asset[k] = params[k];
        updated = true;
      }
    }
    if (!updated) {
      return err(400, 'InvalidValue', 'No update fields provided');
    }
    return ok(_cloneMap(asset), message: 'Update Asset success.');
  }

  Map<String, dynamic> ingestAsset(Map<String, dynamic> params) {
    final pathRes = _reqString(params, 'source_path');
    if (pathRes.error != null) return pathRes.error!;
    final sourceTypeOpt = _optString(params, 'source_type');
    if (sourceTypeOpt.error != null) return sourceTypeOpt.error!;
    final noteOpt = _optString(params, 'note');
    if (noteOpt.error != null) return noteOpt.error!;

    final trimmed = pathRes.value!;
    final extMatch = RegExp(r'\.([a-zA-Z0-9]+)$').firstMatch(trimmed);
    final ext = (extMatch?.group(1) ?? 'flac').toLowerCase();
    final mimeType = _mimeForExtension(ext);
    final fileHash = MockLyraSeed.deterministicHex64('ingest:$trimmed');
    final pcmHash = MockLyraSeed.deterministicHex64('ingest-pcm:$trimmed');
    final nowIso = DateTime.now().toUtc().toIso8601String();

    var asset = _findAsset(fileHash);
    final alreadyExisted = asset != null;
    if (asset == null) {
      asset = {
        'file_hash': fileHash,
        'mime_type': mimeType,
        'asset_type': 'audio',
        'file_size': 32000000,
        'created_at': nowIso,
        'verified': true,
      };
      _assets.add(asset);
      _sourceData.add({
        'id': _nextId('src'),
        'file_hash': fileHash,
        'source_type': sourceTypeOpt.value ?? 'local_import',
        'original_path': trimmed,
        'created_at': nowIso,
        'note': noteOpt.value ?? '',
      });
    }

    var audio = _findAudio(pcmHash);
    if (audio == null) {
      audio = {
        'pcm_hash': pcmHash,
        'parent_hash': '',
        'quality_score': 92,
        'bit_depth': 24,
        'sample_rate': 96000,
        'channels': 2,
        'duration': 240.0,
        'integrated_loudness': -14.0,
        'true_peak': -0.5,
      };
      _audios.add(audio);
    }
    if (!_audioAssets.any(
      (l) => l['pcm_hash'] == pcmHash && l['file_hash'] == fileHash,
    )) {
      _audioAssets.add({'pcm_hash': pcmHash, 'file_hash': fileHash});
    }

    // Matches Core asset_handlers.cpp -> HTTP 200 with {asset, <asset_type>, already_existed}
    return ok({
      'asset': _cloneMap(asset),
      'audio': _hydrateAudio(audio),
      'already_existed': alreadyExisted,
    });
  }

  Map<String, dynamic> getResourcePath(Map<String, dynamic> params) {
    final fileOpt = _optString(params, 'file_hash', allowEmpty: false);
    if (fileOpt.error != null) return fileOpt.error!;
    final trackOpt = _optString(params, 'track_id', allowEmpty: false);
    if (trackOpt.error != null) return trackOpt.error!;
    final pcmOpt = _optString(params, 'pcm_hash', allowEmpty: false);
    if (pcmOpt.error != null) return pcmOpt.error!;
    final pinOpt = _optBool(params, 'pin_version');
    if (pinOpt.error != null) return pinOpt.error!;
    final prefFmtOpt = _optString(params, 'preferred_format');
    if (prefFmtOpt.error != null) return prefFmtOpt.error!;
    final fmtOpt = _optString(params, 'format');
    if (fmtOpt.error != null) return fmtOpt.error!;
    final preferredFormat = (prefFmtOpt.value ?? fmtOpt.value)?.trim();

    final fileHash = fileOpt.value?.trim();
    final trackId = trackOpt.value?.trim();
    final pcmHash = pcmOpt.value?.trim();

    // Core priority: file_hash -> track_id -> pcm_hash (router.cpp:978-986)
    String? resolvedFileHash;
    if (fileHash != null && fileHash.isNotEmpty) {
      resolvedFileHash = fileHash;
    } else if (trackId != null && trackId.isNotEmpty) {
      final track = _findById(_tracks, trackId);
      if (track == null) {
        return err(404, 'TrackNotFound', 'Track not found: $trackId');
      }
      final trackPcm = (track['pcm_hash'] as String?) ?? '';
      if (_findAudio(trackPcm) == null) {
        return err(404, 'AudioNotFound', 'Audio not found: $trackPcm');
      }
      final selectedPcm = _selectTrackPlaybackPcm(
        trackPcm,
        pinVersion: pinOpt.value == true,
        preferredFormat: preferredFormat,
        requireAsset: true,
      );
      if (selectedPcm != null) {
        final list = _assetsForAudio(selectedPcm);
        if (list.isNotEmpty) {
          resolvedFileHash = list.first['file_hash'] as String;
        }
      }
    } else if (pcmHash != null && pcmHash.isNotEmpty) {
      if (_findAudio(pcmHash) == null) {
        return err(404, 'AudioNotFound', 'Audio not found: $pcmHash');
      }
      final list = _assetsForAudio(pcmHash);
      if (list.isNotEmpty) {
        resolvedFileHash = list.first['file_hash'] as String;
      }
    } else {
      return err(
        400,
        'MissingParameter',
        "Provide one of 'file_hash', 'track_id', or 'pcm_hash'",
      );
    }

    if (resolvedFileHash == null) {
      return err(404, 'AssetNotFound', 'Resource asset not found');
    }
    final asset = _findAsset(resolvedFileHash);
    if (asset == null) {
      return err(404, 'AssetNotFound', 'Asset not found: $resolvedFileHash');
    }
    final mime = (asset['mime_type'] as String?) ?? 'audio/flac';
    return ok({
      'path': MockLyraSeed.buildCasObjectPath(resolvedFileHash, mime),
      'mime_type': mime,
      'file_hash': resolvedFileHash,
    });
  }

  Map<String, dynamic> listAudio(Map<String, dynamic> params) {
    final errRes = _validatePagination(params);
    if (errRes != null) return errRes;
    final p = _extractPagination(params);

    var hydrated = _audios.map(_hydrateAudio).toList();
    if (p.search != null) {
      final q = p.search!.toLowerCase();
      hydrated = hydrated
          .where((a) => (a['pcm_hash'] as String).toLowerCase().contains(q))
          .toList();
    }
    return ok(_paginate(hydrated, p.offset, p.limit));
  }

  Map<String, dynamic> getAudio(Map<String, dynamic> params) {
    final hashRes = _reqString(params, 'pcm_hash');
    if (hashRes.error != null) return hashRes.error!;
    final audio = _findAudio(hashRes.value!);
    if (audio == null) {
      return err(404, 'AudioNotFound', 'Audio not found: ${hashRes.value}');
    }
    return ok(_hydrateAudio(audio));
  }

  Map<String, dynamic> createAudio(Map<String, dynamic> params) {
    final hashRes = _reqString(params, 'pcm_hash');
    if (hashRes.error != null) return hashRes.error!;
    final parentOpt = _optString(params, 'parent_hash');
    if (parentOpt.error != null) return parentOpt.error!;
    final qualityOpt = _optInt(params, 'quality_score');
    if (qualityOpt.error != null) return qualityOpt.error!;
    final bitDepthOpt = _optInt(params, 'bit_depth');
    if (bitDepthOpt.error != null) return bitDepthOpt.error!;
    final sampleRateOpt = _optInt(params, 'sample_rate');
    if (sampleRateOpt.error != null) return sampleRateOpt.error!;
    final channelsOpt = _optInt(params, 'channels');
    if (channelsOpt.error != null) return channelsOpt.error!;
    final durOpt = _optDouble(params, 'duration');
    if (durOpt.error != null) return durOpt.error!;
    final durMsOpt = _optDouble(params, 'duration_ms');
    if (durMsOpt.error != null) return durMsOpt.error!;
    final lufsOpt = _optDouble(params, 'integrated_loudness');
    if (lufsOpt.error != null) return lufsOpt.error!;
    final peakOpt = _optDouble(params, 'true_peak');
    if (peakOpt.error != null) return peakOpt.error!;

    final trimmed = hashRes.value!;
    final existing = _findAudio(trimmed);
    if (existing != null) {
      return err(409, 'Conflict', 'UNIQUE constraint failed: Audio.pcm_hash');
    }
    final parentHash = (parentOpt.value ?? '').trim();
    if (parentHash.isNotEmpty) {
      final starErr = _validateStarTopology(trimmed, parentHash);
      if (starErr != null) return starErr;
    }

    double durationSec = 0.0;
    if (durOpt.value != null) {
      durationSec = durOpt.value! > 10000
          ? durOpt.value! / 1000.0
          : durOpt.value!;
    } else if (durMsOpt.value != null) {
      durationSec = durMsOpt.value! / 1000.0;
    }

    final record = <String, dynamic>{
      'pcm_hash': trimmed,
      'parent_hash': parentOpt.value ?? '',
      'quality_score': qualityOpt.value ?? 0,
      'bit_depth': bitDepthOpt.value ?? 16,
      'sample_rate': sampleRateOpt.value ?? 44100,
      'channels': channelsOpt.value ?? 2,
      'duration': durationSec,
      'integrated_loudness': lufsOpt.value ?? 0.0,
      'true_peak': peakOpt.value ?? 0.0,
    };
    _audios.add(record);
    return ok(
      _hydrateAudio(record),
      code: 201,
      message: 'Create Audio success.',
    );
  }

  Map<String, dynamic> updateAudio(Map<String, dynamic> params) {
    final hashRes = _reqString(params, 'pcm_hash');
    if (hashRes.error != null) return hashRes.error!;
    final parentOpt = _optString(params, 'parent_hash');
    if (parentOpt.error != null) return parentOpt.error!;
    final qualityOpt = _optInt(params, 'quality_score');
    if (qualityOpt.error != null) return qualityOpt.error!;
    final bitDepthOpt = _optInt(params, 'bit_depth');
    if (bitDepthOpt.error != null) return bitDepthOpt.error!;
    final sampleRateOpt = _optInt(params, 'sample_rate');
    if (sampleRateOpt.error != null) return sampleRateOpt.error!;
    final channelsOpt = _optInt(params, 'channels');
    if (channelsOpt.error != null) return channelsOpt.error!;
    final durOpt = _optDouble(params, 'duration');
    if (durOpt.error != null) return durOpt.error!;
    final durMsOpt = _optDouble(params, 'duration_ms');
    if (durMsOpt.error != null) return durMsOpt.error!;
    final lufsOpt = _optDouble(params, 'integrated_loudness');
    if (lufsOpt.error != null) return lufsOpt.error!;
    final peakOpt = _optDouble(params, 'true_peak');
    if (peakOpt.error != null) return peakOpt.error!;

    final pcmHash = hashRes.value!.trim();
    if (pcmHash.isEmpty) {
      return err(
        400,
        'InvalidValue',
        "Value of key 'pcm_hash' should not be blank.",
      );
    }
    final audio = _findAudio(pcmHash);
    if (audio == null) {
      return err(404, 'AudioNotFound', 'Audio not found: $pcmHash');
    }
    final currentParent = ((audio['parent_hash'] as String?) ?? '').trim();
    if (params.containsKey('parent_hash') && params['parent_hash'] != null) {
      final newParent = parentOpt.value!.trim();
      if (newParent.isNotEmpty) {
        final starErr = _validateStarTopology(pcmHash, newParent);
        if (starErr != null) return starErr;
        if (newParent != currentParent) {
          if (currentParent.isNotEmpty) {
            return err(
              409,
              'Conflict',
              'Audio conflict: Audio stream already belongs to another family. Detach it first.',
            );
          }
          final referencedByTrack = _tracks.any(
            (t) => ((t['pcm_hash'] as String?) ?? '').trim() == pcmHash,
          );
          if (referencedByTrack) {
            return err(
              409,
              'Conflict',
              'Audio conflict: Audio stream is currently referenced by another track and cannot be linked as a derived version.',
            );
          }
        }
      }
    }
    bool updated = false;
    for (final k in [
      'parent_hash',
      'quality_score',
      'bit_depth',
      'sample_rate',
      'channels',
      'duration',
      'integrated_loudness',
      'true_peak',
    ]) {
      if (params.containsKey(k) && params[k] != null) {
        audio[k] = k == 'parent_hash' ? parentOpt.value!.trim() : params[k];
        updated = true;
      }
    }
    if (params.containsKey('duration_ms') &&
        params['duration_ms'] != null &&
        (!params.containsKey('duration') || params['duration'] == null)) {
      audio['duration'] = durMsOpt.value! / 1000.0;
      updated = true;
    }
    if (!updated) {
      return err(400, 'InvalidValue', 'No update fields provided');
    }
    return ok(_hydrateAudio(audio), message: 'Update Audio success.');
  }

  Map<String, dynamic> getAudioVersions(Map<String, dynamic> params) {
    final hasTrackId =
        params.containsKey('track_id') && params['track_id'] != null;
    final hasPcmHash =
        params.containsKey('pcm_hash') && params['pcm_hash'] != null;
    if (!hasTrackId && !hasPcmHash) {
      return err(
        400,
        'MissingParameter',
        "Provide either 'track_id' or 'pcm_hash'",
      );
    }
    if (hasTrackId && hasPcmHash) {
      return err(
        400,
        'InvalidValue',
        "Provide only one of 'track_id' or 'pcm_hash', not both",
      );
    }

    String targetPcmHash;
    if (hasTrackId) {
      final tid = params['track_id'];
      if (tid is! String || tid.trim().isEmpty) {
        return err(400, 'InvalidValue', "Invalid 'track_id'");
      }
      final track = _findById(_tracks, tid.trim());
      if (track == null) {
        return err(404, 'TrackNotFound', 'Track not found: $tid');
      }
      targetPcmHash = (track['pcm_hash'] as String?) ?? '';
    } else {
      final hash = params['pcm_hash'];
      if (hash is! String || hash.trim().isEmpty) {
        return err(400, 'InvalidValue', "Invalid 'pcm_hash'");
      }
      targetPcmHash = hash.trim();
    }

    final audio = _findAudio(targetPcmHash);
    if (audio == null) {
      return err(404, 'AudioNotFound', 'Audio not found: $targetPcmHash');
    }

    // Single-Level Star Topology with Core dangling-parent auto-heal
    // (`sqlite_audio_repository.cpp:209-222`).
    var parentHash = (audio['parent_hash'] as String?) ?? '';
    if (parentHash.isNotEmpty &&
        parentHash != targetPcmHash &&
        _findAudio(parentHash) == null) {
      audio['parent_hash'] = '';
      parentHash = '';
    }

    final masterHash = (parentHash.isEmpty || parentHash == targetPcmHash)
        ? targetPcmHash
        : parentHash;

    final master = _findAudio(masterHash);
    final derived =
        _audios
            .where(
              (a) =>
                  a['pcm_hash'] != masterHash && a['parent_hash'] == masterHash,
            )
            .toList()
          ..sort((a, b) {
            final qCmp = ((b['quality_score'] as int?) ?? 0).compareTo(
              (a['quality_score'] as int?) ?? 0,
            );
            if (qCmp != 0) return qCmp;
            return (a['pcm_hash'] as String).compareTo(b['pcm_hash'] as String);
          });

    final versions = <Map<String, dynamic>>[
      if (master != null) _hydrateAudio(master),
      ...derived.map(_hydrateAudio),
    ];
    return ok(versions);
  }

  // ---------------------------------------------------------------------------
  Map<String, dynamic>? _validateStarTopology(
    String pcmHash,
    String parentHash,
  ) {
    if (parentHash.isEmpty) return null;
    if (parentHash == pcmHash) {
      return err(
        409,
        'Conflict',
        'Star topology violation: Audio cannot be its own parent.',
      );
    }
    final parent = _findAudio(parentHash);
    if (parent == null) {
      return err(404, 'AudioNotFound', 'Parent Audio not found: $parentHash');
    }
    final grandParent = ((parent['parent_hash'] as String?) ?? '').trim();
    if (grandParent.isNotEmpty) {
      return err(
        409,
        'Conflict',
        'Star topology violation: parent Audio is already a derived version.',
      );
    }
    final hasChildren = _audios.any(
      (a) => a['pcm_hash'] != pcmHash && a['parent_hash'] == pcmHash,
    );
    if (hasChildren) {
      return err(
        409,
        'Conflict',
        'Star topology violation: Audio with existing children cannot become a child.',
      );
    }
    return null;
  }

  Map<String, dynamic> setFamilyRoot(Map<String, dynamic> params) {
    final hashRes = _reqString(params, 'pcm_hash');
    if (hashRes.error != null) return hashRes.error!;
    final newRootHash = hashRes.value!;
    final target = _findAudio(newRootHash);
    if (target == null) {
      return err(404, 'AudioNotFound', 'Audio not found: $newRootHash');
    }
    final oldRootHash = ((target['parent_hash'] as String?) ?? '').trim();
    var previousRoot = '';
    if (oldRootHash.isNotEmpty && oldRootHash != newRootHash) {
      final oldRoot = _findAudio(oldRootHash);
      if (oldRoot != null) {
        previousRoot = oldRootHash;
        final siblings = _audios
            .where(
              (a) =>
                  a['parent_hash'] == oldRootHash &&
                  a['pcm_hash'] != newRootHash,
            )
            .toList();
        target['parent_hash'] = '';
        for (final sibling in siblings) {
          sibling['parent_hash'] = newRootHash;
        }
        oldRoot['parent_hash'] = newRootHash;
      } else {
        target['parent_hash'] = '';
      }
    } else if (oldRootHash == newRootHash) {
      target['parent_hash'] = '';
    }
    final versionsRes = getAudioVersions({'pcm_hash': newRootHash});
    if (versionsRes['code'] != 200) return versionsRes;
    return ok({
      'root_pcm_hash': newRootHash,
      'previous_root_pcm_hash': previousRoot,
      'versions': versionsRes['data'],
    });
  }

  // Domain: Cover Art
  // ---------------------------------------------------------------------------

  static const Set<String> _allowedImageRoles = {
    'front',
    'back',
    'leaflet',
    'medium',
    'matrix',
    'spine',
    'tray',
    'sleeve',
    'artist_avatar',
    'artist_banner',
    'artist_logo',
    'live',
    'studio',
    'series_logo',
    'thumbnail',
    'other',
  };

  static const Set<String> _singleSlotImageRoles = {
    'front',
    'artist_avatar',
    'artist_banner',
    'artist_logo',
    'back',
    'thumbnail',
  };

  static const List<String> _imageRolePriority = [
    'front',
    'artist_avatar',
    'thumbnail',
    'artist_logo',
    'artist_banner',
    'back',
  ];

  static const Set<String> _primaryCoverRoles = {
    'front',
    'thumbnail',
    'artist_avatar',
  };

  static const Set<String> _collectionTileEntityTypes = {
    'playlist',
    'tag',
    'album',
    'artist',
    'work',
  };

  static const Map<String, String> _imageExtToMime = {
    'png': 'image/png',
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'webp': 'image/webp',
    'gif': 'image/gif',
    'bmp': 'image/bmp',
    'tif': 'image/tiff',
    'tiff': 'image/tiff',
    'avif': 'image/avif',
    'heic': 'image/heic',
    'heif': 'image/heic',
  };

  static int _rolePriority(String? role) {
    if (role == null) return _imageRolePriority.length;
    final idx = _imageRolePriority.indexOf(role);
    return idx >= 0 ? idx : _imageRolePriority.length;
  }

  Map<String, dynamic>? _findImageByImageHash(String imageHash) {
    for (final item in _images) {
      if (item['image_hash'] == imageHash) {
        return item;
      }
    }
    return null;
  }

  List<Map<String, dynamic>> _sortedEntityImageLinks(
    String entityId, {
    String? roleFilter,
  }) {
    final links = _entityImages.where((l) {
      if (l['entity_id'] != entityId) return false;
      if (roleFilter != null && l['role'] != roleFilter) return false;
      return true;
    }).toList();
    links.sort((a, b) {
      final pa = _rolePriority(a['role'] as String?);
      final pb = _rolePriority(b['role'] as String?);
      if (pa != pb) return pa.compareTo(pb);
      final ha = (a['image_hash'] as String?) ?? '';
      final hb = (b['image_hash'] as String?) ?? '';
      return ha.compareTo(hb);
    });
    return links;
  }

  Map<String, dynamic> ingestImage(Map<String, dynamic> params) {
    final pathRes = _reqString(params, 'source_path');
    if (pathRes.error != null) return pathRes.error!;
    final sourcePath = pathRes.value!;

    final sourceTypeOpt = _optString(params, 'source_type', allowEmpty: false);
    if (sourceTypeOpt.error != null) return sourceTypeOpt.error!;
    final sourceType = sourceTypeOpt.value?.trim() ?? 'local_import';

    final noteOpt = _optString(params, 'note');
    if (noteOpt.error != null) return noteOpt.error!;
    final note = noteOpt.value;

    final fileName = sourcePath.split('/').last.split('\\').last;
    final dotIdx = fileName.lastIndexOf('.');
    final ext = (dotIdx > 0 && dotIdx < fileName.length - 1)
        ? fileName.substring(dotIdx + 1).toLowerCase()
        : '';
    final mimeType = _imageExtToMime[ext];
    if (mimeType == null) {
      return err(
        400,
        'InvalidValue',
        "Unsupported or non-image file format for '$sourcePath'",
      );
    }

    final fileHash = MockLyraSeed.deterministicHex64('image:$sourcePath');
    final imageHash = fileHash;
    final existing = _findImageByImageHash(imageHash);
    if (existing != null) {
      final existingMime = (existing['mime_type'] as String?) ?? mimeType;
      return ok({
        'image_hash': existing['image_hash'],
        'file_hash': existing['file_hash'],
        'path': MockLyraSeed.buildCasObjectPath(
          existing['file_hash'] as String,
          existingMime,
        ),
        'mime_type': existingMime,
        'width': existing['width'] ?? 1600,
        'height': existing['height'] ?? 1600,
        'file_size': existing['file_size'] ?? 1024000,
        'dominant_color': existing['dominant_color'] ?? '#1E3A8A',
      });
    }

    final now = DateTime.now().toUtc().toIso8601String();
    final dominantColor = '#${fileHash.substring(0, 6).toUpperCase()}';
    const width = 1600;
    const height = 1600;
    const fileSize = 1024000;

    if (_findAsset(fileHash) == null) {
      _assets.add({
        'file_hash': fileHash,
        'mime_type': mimeType,
        'asset_type': 'image',
        'file_size': fileSize,
        'created_at': now,
        'verified': true,
      });
    }
    _images.add({
      'image_hash': imageHash,
      'file_hash': fileHash,
      'width': width,
      'height': height,
      'dominant_color': dominantColor,
      'mime_type': mimeType,
      'file_size': fileSize,
      'color_format': (mimeType == 'image/png' || mimeType == 'image/webp')
          ? '32-bit RGBA'
          : '24-bit RGB',
    });
    _sourceData.add({
      'id': _nextId('src'),
      'file_hash': fileHash,
      'source_type': sourceType,
      'original_path': sourcePath,
      'created_at': now,
      'note': note ?? '',
    });

    return ok({
      'image_hash': imageHash,
      'file_hash': fileHash,
      'path': MockLyraSeed.buildCasObjectPath(fileHash, mimeType),
      'mime_type': mimeType,
      'width': width,
      'height': height,
      'file_size': fileSize,
      'dominant_color': dominantColor,
    });
  }

  Map<String, dynamic> setEntityImage(Map<String, dynamic> params) {
    final entityRes = _reqString(params, 'entity_id');
    if (entityRes.error != null) return entityRes.error!;
    final hashRes = _reqString(params, 'image_hash');
    if (hashRes.error != null) return hashRes.error!;
    final roleRes = _reqString(params, 'role');
    if (roleRes.error != null) return roleRes.error!;
    final replaceOpt = _optBool(params, 'replace_role');
    if (replaceOpt.error != null) return replaceOpt.error!;

    final entityId = entityRes.value!;
    final imageHash = hashRes.value!;
    final role = roleRes.value!;

    if (!_allowedImageRoles.contains(role)) {
      return err(400, 'InvalidValue', "Invalid image role: '$role'");
    }
    if (_entityTypeOf(entityId) == null) {
      return err(404, 'EntityNotFound', 'Entity not found: $entityId');
    }
    final img = _findImageByImageHash(imageHash);
    if (img == null) {
      return err(404, 'NotFound', 'Image not found: $imageHash');
    }

    final replaceRole =
        replaceOpt.value ?? _singleSlotImageRoles.contains(role);
    if (replaceRole) {
      _entityImages.removeWhere(
        (l) => l['entity_id'] == entityId && l['role'] == role,
      );
    }
    // Enforce SQLite Entity_Images PRIMARY KEY (entity_id, image_hash)
    // matching Core's `INSERT OR REPLACE INTO Entity_Images`.
    _entityImages.removeWhere(
      (l) => l['entity_id'] == entityId && l['image_hash'] == imageHash,
    );
    _entityImages.add({
      'entity_id': entityId,
      'image_hash': imageHash,
      'role': role,
    });

    final fileHash = img['file_hash'] as String;
    final mime = (img['mime_type'] as String?) ?? 'image/jpeg';
    return ok({
      'entity_id': entityId,
      'image_hash': img['image_hash'],
      'file_hash': fileHash,
      'path': MockLyraSeed.buildCasObjectPath(fileHash, mime),
      'mime_type': mime,
      'width': img['width'] ?? 0,
      'height': img['height'] ?? 0,
      'dominant_color': img['dominant_color'] ?? '',
      'role': role,
      if (img['file_size'] != null) 'file_size': img['file_size'],
    });
  }

  Map<String, dynamic> unlinkEntityImage(Map<String, dynamic> params) {
    final entityRes = _reqString(params, 'entity_id');
    if (entityRes.error != null) return entityRes.error!;
    final hashOpt = _optString(params, 'image_hash', allowEmpty: false);
    if (hashOpt.error != null) return hashOpt.error!;
    final roleOpt = _optString(params, 'role', allowEmpty: false);
    if (roleOpt.error != null) return roleOpt.error!;

    final entityId = entityRes.value!;
    final imageHash = hashOpt.value?.trim();
    final role = roleOpt.value?.trim();

    if (role != null && !_allowedImageRoles.contains(role)) {
      return err(400, 'InvalidValue', "Invalid image role: '$role'");
    }
    if (imageHash == null && role == null) {
      return err(
        400,
        'MissingParameter',
        "At least one of 'image_hash' or 'role' must be provided",
      );
    }
    if (_entityTypeOf(entityId) == null) {
      return err(404, 'EntityNotFound', 'Entity not found: $entityId');
    }

    final before = _entityImages.length;
    _entityImages.removeWhere((l) {
      if (l['entity_id'] != entityId) return false;
      if (imageHash != null && l['image_hash'] != imageHash) return false;
      if (role != null && l['role'] != role) return false;
      return true;
    });
    final removedCount = before - _entityImages.length;
    if (removedCount == 0) {
      return err(
        404,
        'RelationNotFound',
        'No matching image link found for entity: $entityId',
      );
    }

    return ok({'entity_id': entityId, 'removed_count': removedCount});
  }

  Map<String, dynamic> listImages(Map<String, dynamic> params) {
    final pageErr = _validatePagination(
      params,
      defaultLimit: 50,
      maxLimit: 200,
    );
    if (pageErr != null) return pageErr;
    final p = _extractPagination(params, defaultLimit: 50);

    final entityOpt = _optString(params, 'entity_id', allowEmpty: false);
    if (entityOpt.error != null) return entityOpt.error!;
    final entityId = entityOpt.value?.trim();

    List<Map<String, dynamic>> candidates;
    if (entityId == null) {
      candidates = _images.map(_formatListImageItem).toList();
    } else {
      final entityType = _entityTypeOf(entityId);
      if (entityType == null) {
        return err(404, 'EntityNotFound', 'Entity not found: $entityId');
      }
      final seenHashes = <String>{};
      final collected = <Map<String, dynamic>>[];

      void addEntityDirectImages(String targetId) {
        for (final link in _sortedEntityImageLinks(targetId)) {
          final hash = link['image_hash'] as String;
          if (seenHashes.add(hash)) {
            final img = _findImageByImageHash(hash);
            if (img != null) {
              collected.add(_formatListImageItem(img));
            }
          }
        }
      }

      void addTrackAndAlbumImages(String trackId) {
        addEntityDirectImages(trackId);
        for (final link in _trackAlbums) {
          if (link['track_id'] == trackId) {
            addEntityDirectImages(link['album_id'] as String);
          }
        }
      }

      switch (entityType) {
        case 'playlist':
          addEntityDirectImages(entityId);
          for (final trackId in _playlistTracks[entityId] ?? const <String>[]) {
            addTrackAndAlbumImages(trackId);
          }
          break;
        case 'tag':
          addEntityDirectImages(entityId);
          for (final link in _entityTags) {
            if (link['tag_id'] != entityId) continue;
            final targetId = link['entity_id']!;
            final targetType = _entityTypeOf(targetId);
            if (targetType == 'track') {
              addTrackAndAlbumImages(targetId);
            } else {
              addEntityDirectImages(targetId);
            }
          }
          break;
        case 'album':
          addEntityDirectImages(entityId);
          final albumTracks =
              _trackAlbums.where((l) => l['album_id'] == entityId).toList()
                ..sort(
                  (a, b) => ((a['position'] as int?) ?? 0).compareTo(
                    (b['position'] as int?) ?? 0,
                  ),
                );
          for (final link in albumTracks) {
            addEntityDirectImages(link['track_id'] as String);
          }
          break;
        case 'artist':
          addEntityDirectImages(entityId);
          final trackIds = _trackArtists
              .where((l) => l['artist_id'] == entityId)
              .map((l) => l['track_id'] as String)
              .toList();
          for (final link in _trackAlbums) {
            if (trackIds.contains(link['track_id'])) {
              addEntityDirectImages(link['album_id'] as String);
            }
          }
          for (final trackId in trackIds) {
            addEntityDirectImages(trackId);
          }
          break;
        case 'track':
          addTrackAndAlbumImages(entityId);
          break;
        case 'work':
          addEntityDirectImages(entityId);
          for (final track in _tracks) {
            if (track['work_id'] == entityId) {
              addTrackAndAlbumImages(track['id'] as String);
            }
          }
          break;
      }
      candidates = collected;
    }

    if (p.search != null) {
      final q = p.search!.toLowerCase();
      candidates = candidates.where((item) {
        final imageHash = (item['image_hash'] as String?) ?? '';
        final fileHash = (item['file_hash'] as String?) ?? '';
        final sourceLabel = (item['source_label'] as String?) ?? '';
        if (imageHash.toLowerCase().contains(q) ||
            fileHash.toLowerCase().contains(q) ||
            sourceLabel.toLowerCase().contains(q)) {
          return true;
        }
        return _imageMatchesSearchQuery(imageHash, q);
      }).toList();
    }

    return ok(_paginate(candidates, p.offset, p.limit));
  }

  String _entityDisplayName(String entityId) {
    final album = _findById(_albums, entityId);
    if (album != null) return (album['title'] as String?) ?? '';
    final track = _findById(_tracks, entityId);
    if (track != null) return (track['title'] as String?) ?? '';
    final artist = _findById(_artists, entityId);
    if (artist != null) return (artist['name'] as String?) ?? '';
    final playlist = _findById(_playlists, entityId);
    if (playlist != null) return (playlist['title'] as String?) ?? '';
    final work = _findById(_works, entityId);
    if (work != null) return (work['title'] as String?) ?? '';
    final tag = _findById(_tags, entityId);
    if (tag != null) return (tag['name'] as String?) ?? '';
    return '';
  }

  String _sourceLabelForImage(String imageHash, String fileHash) {
    const typePriority = [
      'album',
      'track',
      'artist',
      'playlist',
      'work',
      'tag',
    ];
    String bestLabel = '';
    int bestRank = typePriority.length + 1;
    for (final link in _entityImages) {
      if (link['image_hash'] != imageHash) continue;
      final eid = link['entity_id'] as String?;
      if (eid == null) continue;
      final eType = _entityTypeOf(eid);
      final name = _entityDisplayName(eid);
      if (name.isEmpty) continue;
      final rank = eType != null ? typePriority.indexOf(eType) : -1;
      final effectiveRank = rank >= 0 ? rank : typePriority.length;
      if (effectiveRank < bestRank) {
        bestRank = effectiveRank;
        bestLabel = name;
      }
    }
    if (bestLabel.isNotEmpty) return bestLabel;
    for (final src in _sourceData) {
      if (src['file_hash'] == fileHash) {
        final orig = (src['original_path'] as String?) ?? '';
        if (orig.isNotEmpty) {
          return orig.split('/').last.split('\\').last;
        }
      }
    }
    return imageHash.length > 12 ? imageHash.substring(0, 12) : imageHash;
  }

  bool _imageMatchesSearchQuery(String imageHash, String lowerQuery) {
    for (final link in _entityImages) {
      if (link['image_hash'] != imageHash) continue;
      final eid = link['entity_id'] as String?;
      if (eid == null) continue;
      if (_entityDisplayName(eid).toLowerCase().contains(lowerQuery)) {
        return true;
      }
      // Also match tracks/artists belonging to a linked album.
      if (_findById(_albums, eid) != null) {
        for (final ta in _trackAlbums) {
          if (ta['album_id'] != eid) continue;
          final tid = ta['track_id'] as String;
          if (_entityDisplayName(tid).toLowerCase().contains(lowerQuery)) {
            return true;
          }
          for (final trArt in _trackArtists) {
            if (trArt['track_id'] == tid &&
                _entityDisplayName(
                  trArt['artist_id'] as String,
                ).toLowerCase().contains(lowerQuery)) {
              return true;
            }
          }
        }
      }
    }
    return false;
  }

  Map<String, dynamic> getTagCover(Map<String, dynamic> params) {
    final idRes = _reqString(params, 'tag_id');
    if (idRes.error != null) return idRes.error!;
    final tagId = idRes.value!;
    if (_findById(_tags, tagId) == null) {
      return err(404, 'TagNotFound', 'Tag not found: $tagId');
    }
    var cover = _resolveDirectImage(
      tagId,
      rolesFilter: _primaryCoverRoles,
      isCustom: true,
    );
    if (cover == null) {
      for (final link in _entityTags) {
        if (link['tag_id'] != tagId) continue;
        final targetId = link['entity_id']!;
        final targetType = _entityTypeOf(targetId);
        if (targetType == 'track') {
          cover = _resolveTrackCoverRaw(targetId, markCustom: false);
        } else if (targetType == 'album') {
          cover = _resolveAlbumCoverRaw(targetId, markCustom: false);
        }
        if (cover != null) break;
      }
    }
    if (cover == null) {
      return err(404, 'NotFound', 'No cover art found for tag: $tagId');
    }
    return ok(cover);
  }

  Map<String, dynamic> getWorkCover(Map<String, dynamic> params) {
    final idRes = _reqString(params, 'work_id');
    if (idRes.error != null) return idRes.error!;
    final workId = idRes.value!;
    if (_findById(_works, workId) == null) {
      return err(404, 'WorkNotFound', 'Work not found: $workId');
    }
    var cover = _resolveDirectImage(
      workId,
      rolesFilter: _primaryCoverRoles,
      isCustom: true,
    );
    if (cover == null) {
      for (final track in _tracks) {
        if (track['work_id'] != workId) continue;
        cover = _resolveTrackCoverRaw(track['id'] as String, markCustom: false);
        if (cover != null) break;
      }
    }
    if (cover == null) {
      return err(404, 'NotFound', 'No cover art found for work: $workId');
    }
    return ok(cover);
  }

  Map<String, dynamic> getCollectionCoverTiles(Map<String, dynamic> params) {
    final idRes = _reqString(params, 'entity_id');
    if (idRes.error != null) return idRes.error!;
    final entityId = idRes.value!;

    int maxTiles = 9;
    if (params.containsKey('max_tiles') && params['max_tiles'] != null) {
      final rawMax = params['max_tiles'];
      if (rawMax is! int) {
        return err(
          400,
          'InvalidValue',
          "Parameter 'max_tiles' must be an integer",
        );
      }
      if (rawMax < 1 || rawMax > 16) {
        return err(
          400,
          'OutOfRange',
          "Parameter 'max_tiles' must be between 1 and 16",
        );
      }
      maxTiles = rawMax;
    }

    final entityType = _entityTypeOf(entityId);
    if (entityType == null) {
      return err(404, 'EntityNotFound', 'Entity not found: $entityId');
    }
    if (!_collectionTileEntityTypes.contains(entityType)) {
      return err(
        400,
        'InvalidValue',
        "Entity type '$entityType' does not support collection cover tiles",
      );
    }

    // Custom mode: entity has a direct primary cover (`front`, `thumbnail`, `artist_avatar`).
    final primaryLinks = _sortedEntityImageLinks(
      entityId,
    ).where((l) => _primaryCoverRoles.contains(l['role'])).toList();
    if (primaryLinks.isNotEmpty) {
      final best = primaryLinks.first;
      final img = _findImageByImageHash(best['image_hash'] as String);
      if (img != null) {
        final primary = _formatCoverResult(
          img,
          roleOverride: best['role'] as String?,
          isCustom: true,
        );
        return ok({
          'entity_id': entityId,
          'entity_type': entityType,
          'mode': 'custom',
          'primary': primary,
          'tiles': [primary],
        });
      }
    }

    // Mosaic mode: collect up to maxTiles distinct-by-image_hash covers.
    final seenHashes = <String>{};
    final tiles = <Map<String, dynamic>>[];

    void tryAddCover(Map<String, dynamic>? candidate) {
      if (candidate == null || tiles.length >= maxTiles) return;
      final hash = candidate['image_hash'] as String?;
      if (hash == null || hash.isEmpty || !seenHashes.add(hash)) return;
      tiles.add({...candidate, 'is_custom': false});
    }

    switch (entityType) {
      case 'playlist':
        for (final trackId in _playlistTracks[entityId] ?? const <String>[]) {
          if (tiles.length >= maxTiles) break;
          tryAddCover(_resolveTrackCoverRaw(trackId, markCustom: false));
        }
        break;
      case 'tag':
        for (final link in _entityTags) {
          if (tiles.length >= maxTiles) break;
          if (link['tag_id'] != entityId) continue;
          final targetId = link['entity_id']!;
          final targetType = _entityTypeOf(targetId);
          if (targetType == 'track') {
            tryAddCover(_resolveTrackCoverRaw(targetId, markCustom: false));
          } else if (targetType == 'album') {
            tryAddCover(_resolveAlbumCoverRaw(targetId, markCustom: false));
          }
        }
        break;
      case 'album':
        final albumTracks =
            _trackAlbums.where((l) => l['album_id'] == entityId).toList()..sort(
              (a, b) => ((a['position'] as int?) ?? 0).compareTo(
                (b['position'] as int?) ?? 0,
              ),
            );
        for (final link in albumTracks) {
          if (tiles.length >= maxTiles) break;
          tryAddCover(
            _resolveDirectImage(link['track_id'] as String, isCustom: false),
          );
        }
        break;
      case 'artist':
        final trackIds = _trackArtists
            .where((l) => l['artist_id'] == entityId)
            .map((l) => l['track_id'] as String)
            .toList();
        final albumIds = <String>{};
        for (final link in _trackAlbums) {
          if (trackIds.contains(link['track_id'])) {
            albumIds.add(link['album_id'] as String);
          }
        }
        for (final albumId in albumIds) {
          if (tiles.length >= maxTiles) break;
          tryAddCover(_resolveAlbumCoverRaw(albumId, markCustom: false));
        }
        for (final trackId in trackIds) {
          if (tiles.length >= maxTiles) break;
          tryAddCover(_resolveDirectImage(trackId, isCustom: false));
        }
        break;
      case 'work':
        for (final track in _tracks) {
          if (tiles.length >= maxTiles) break;
          if (track['work_id'] != entityId) continue;
          tryAddCover(
            _resolveTrackCoverRaw(track['id'] as String, markCustom: false),
          );
        }
        break;
    }

    if (tiles.isEmpty) {
      return ok({
        'entity_id': entityId,
        'entity_type': entityType,
        'mode': 'empty',
        'primary': null,
        'tiles': <Map<String, dynamic>>[],
      });
    }

    return ok({
      'entity_id': entityId,
      'entity_type': entityType,
      'mode': 'mosaic',
      'primary': tiles.first,
      'tiles': tiles,
    });
  }

  Map<String, dynamic>? _resolveAlbumCoverRaw(
    String albumId, {
    bool markCustom = true,
  }) {
    final direct = _resolveDirectImage(
      albumId,
      rolesFilter: _primaryCoverRoles,
      isCustom: markCustom,
    );
    if (direct != null) return direct;
    final albumTracks =
        _trackAlbums.where((l) => l['album_id'] == albumId).toList()..sort(
          (a, b) => ((a['position'] as int?) ?? 0).compareTo(
            (b['position'] as int?) ?? 0,
          ),
        );
    for (final link in albumTracks) {
      final trackCover = _resolveDirectImage(
        link['track_id'] as String,
        isCustom: false,
      );
      if (trackCover != null) return trackCover;
    }
    return null;
  }

  static int _compareTrackAlbumPrimary(
    Map<String, dynamic> a,
    Map<String, dynamic> b,
  ) {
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

  Map<String, dynamic>? _resolveTrackCoverRaw(
    String trackId, {
    bool markCustom = true,
  }) {
    final direct = _resolveDirectImage(trackId, isCustom: markCustom);
    if (direct != null) return direct;
    final albumLinks =
        _trackAlbums.where((l) => l['track_id'] == trackId).toList()
          ..sort(_compareTrackAlbumPrimary);
    final albumLink = albumLinks.firstOrNull;
    if (albumLink != null) {
      return _resolveDirectImage(
        albumLink['album_id'] as String,
        isCustom: false,
      );
    }
    return null;
  }

  Map<String, dynamic> getAlbumCover(Map<String, dynamic> params) {
    final idRes = _reqString(params, 'album_id');
    if (idRes.error != null) return idRes.error!;
    final albumId = idRes.value!;
    if (_findById(_albums, albumId) == null) {
      return err(404, 'AlbumNotFound', 'Album not found: $albumId');
    }
    final cover = _resolveAlbumCoverRaw(albumId);
    if (cover == null) {
      return err(404, 'NotFound', 'No cover art found for album: $albumId');
    }
    return ok(cover);
  }

  Map<String, dynamic> getTrackCover(Map<String, dynamic> params) {
    final idRes = _reqString(params, 'track_id');
    if (idRes.error != null) return idRes.error!;
    final trackId = idRes.value!;
    if (_findById(_tracks, trackId) == null) {
      return err(404, 'TrackNotFound', 'Track not found: $trackId');
    }
    final cover = _resolveTrackCoverRaw(trackId);
    if (cover == null) {
      return err(404, 'NotFound', 'No cover art found for track: $trackId');
    }
    return ok(cover);
  }

  Map<String, dynamic> getArtistCover(Map<String, dynamic> params) {
    final idRes = _reqString(params, 'artist_id');
    if (idRes.error != null) return idRes.error!;
    final artistId = idRes.value!;
    if (_findById(_artists, artistId) == null) {
      return err(404, 'ArtistNotFound', 'Artist not found: $artistId');
    }
    var cover = _resolveDirectImage(
      artistId,
      roleFilter: 'artist_avatar',
      isCustom: true,
    );
    if (cover == null) {
      final trackIds = _trackArtists
          .where((l) => l['artist_id'] == artistId)
          .map((l) => l['track_id'] as String)
          .toList();
      for (final link in _trackAlbums) {
        if (trackIds.contains(link['track_id'])) {
          cover = _resolveDirectImage(
            link['album_id'] as String,
            isCustom: false,
          );
          if (cover != null) break;
        }
      }
      if (cover == null) {
        for (final trackId in trackIds) {
          cover = _resolveDirectImage(trackId, isCustom: false);
          if (cover != null) break;
        }
      }
    }
    if (cover == null) {
      return err(404, 'NotFound', 'No cover art found for artist: $artistId');
    }
    return ok(cover);
  }

  Map<String, dynamic> getPlaylistCover(Map<String, dynamic> params) {
    final idRes = _reqString(params, 'playlist_id');
    if (idRes.error != null) return idRes.error!;
    final playlistId = idRes.value!;
    if (_findById(_playlists, playlistId) == null) {
      return err(404, 'PlaylistNotFound', 'Playlist not found: $playlistId');
    }
    var cover = _resolveDirectImage(
      playlistId,
      rolesFilter: _primaryCoverRoles,
      isCustom: true,
    );
    if (cover == null) {
      for (final trackId in _playlistTracks[playlistId] ?? const <String>[]) {
        cover = _resolveTrackCoverRaw(trackId, markCustom: false);
        if (cover != null) break;
      }
    }
    if (cover == null) {
      return err(
        404,
        'NotFound',
        'No cover art found for playlist: $playlistId',
      );
    }
    return ok(cover);
  }

  Map<String, dynamic> getEntityImages(Map<String, dynamic> params) {
    final idRes = _reqString(params, 'entity_id');
    if (idRes.error != null) return idRes.error!;
    final roleOpt = _optString(params, 'role', allowEmpty: false);
    if (roleOpt.error != null) return roleOpt.error!;

    final entityId = idRes.value!;
    if (_entityTypeOf(entityId) == null) {
      return err(404, 'NotFound', 'Entity not found: $entityId');
    }
    final roleFilter = roleOpt.value?.trim();
    if (roleFilter != null && !_allowedImageRoles.contains(roleFilter)) {
      return err(400, 'InvalidValue', "Invalid image role: '$roleFilter'");
    }
    final links = _sortedEntityImageLinks(entityId, roleFilter: roleFilter);
    final results = <Map<String, dynamic>>[];
    for (final link in links) {
      final img = _findImage(link['image_hash'] as String);
      if (img != null) {
        results.add(
          _formatCoverResult(
            img,
            roleOverride: link['role'] as String?,
            isCustom: true,
          ),
        );
      }
    }
    return ok(results);
  }

  Map<String, dynamic>? _resolveDirectImage(
    String entityId, {
    String? roleFilter,
    Set<String>? rolesFilter,
    bool isCustom = true,
  }) {
    var links = _sortedEntityImageLinks(entityId, roleFilter: roleFilter);
    if (rolesFilter != null) {
      links = links.where((l) => rolesFilter.contains(l['role'])).toList();
    }
    if (links.isEmpty) return null;
    final preferred = links.first;
    final img = _findImage(preferred['image_hash'] as String);
    if (img == null) return null;
    return _formatCoverResult(
      img,
      roleOverride: preferred['role'] as String?,
      isCustom: isCustom,
    );
  }

  Map<String, dynamic> _formatListImageItem(Map<String, dynamic> img) {
    final imageHash = img['image_hash'] as String;
    final fileHash = img['file_hash'] as String;
    final mime = (img['mime_type'] as String?) ?? 'image/jpeg';
    final refCount = _entityImages
        .where((l) => l['image_hash'] == imageHash)
        .length;
    final sourceLabel = _sourceLabelForImage(imageHash, fileHash);
    return {
      'image_hash': imageHash,
      'file_hash': fileHash,
      'path': MockLyraSeed.buildCasObjectPath(fileHash, mime),
      'mime_type': mime,
      'width': img['width'] ?? 0,
      'height': img['height'] ?? 0,
      'file_size': img['file_size'] ?? 0,
      'dominant_color': img['dominant_color'] ?? '',
      'reference_count': refCount,
      if (sourceLabel.isNotEmpty) 'source_label': sourceLabel,
    };
  }

  Map<String, dynamic> _formatCoverResult(
    Map<String, dynamic> img, {
    String? roleOverride,
    bool? isCustom,
  }) {
    final fileHash = img['file_hash'] as String;
    final mime = (img['mime_type'] as String?) ?? 'image/jpeg';
    return {
      'image_hash': img['image_hash'],
      'file_hash': fileHash,
      'path': MockLyraSeed.buildCasObjectPath(fileHash, mime),
      'mime_type': mime,
      'width': img['width'] ?? 0,
      'height': img['height'] ?? 0,
      'dominant_color': img['dominant_color'] ?? '',
      'role': roleOverride ?? img['role'] ?? '',
      'is_custom': ?isCustom,
      if (img['file_size'] != null) 'file_size': img['file_size'],
      if (img['color_format'] != null) 'color_format': img['color_format'],
    };
  }

  // ---------------------------------------------------------------------------
  // Domain: Tags & Entity_Tag
  // ---------------------------------------------------------------------------

  Map<String, dynamic> listTags(Map<String, dynamic> params) {
    final errRes = _validatePagination(params);
    if (errRes != null) return errRes;
    final p = _extractPagination(params);

    String? categoryFilter;
    if (params.containsKey('category') && params['category'] != null) {
      final rawCat = params['category'];
      if (rawCat is! String || rawCat.trim().isEmpty) {
        return err(
          400,
          'InvalidValue',
          "Parameter 'category' must be a non-empty string",
        );
      }
      categoryFilter = rawCat.trim().toLowerCase();
    }

    var filtered = _tags;
    if (categoryFilter != null) {
      filtered = filtered
          .where(
            (t) =>
                ((t['category'] as String?) ?? '').toLowerCase() ==
                categoryFilter,
          )
          .toList();
    }
    if (p.search != null) {
      final q = p.search!.toLowerCase();
      filtered = filtered
          .where(
            (t) => ((t['name'] as String?) ?? '').toLowerCase().contains(q),
          )
          .toList();
    }
    return ok(_paginate(filtered, p.offset, p.limit));
  }

  Map<String, dynamic> createTag(Map<String, dynamic> params) {
    final nameRes = _reqString(params, 'name');
    if (nameRes.error != null) return nameRes.error!;
    final idOpt = _optString(params, 'id');
    if (idOpt.error != null) return idOpt.error!;

    String category = 'general';
    if (params.containsKey('category') && params['category'] != null) {
      final rawCat = params['category'];
      if (rawCat is! String || rawCat.trim().isEmpty) {
        return err(
          400,
          'InvalidValue',
          "Parameter 'category' must be a non-empty string",
        );
      }
      category = rawCat.trim();
    }
    final trimmedName = nameRes.value!;
    final duplicate = _tags.any(
      (t) => (t['name'] as String).toLowerCase() == trimmedName.toLowerCase(),
    );
    if (duplicate) {
      return err(409, 'Conflict', 'Tag already exists: $trimmedName');
    }

    final id = (idOpt.value != null && idOpt.value!.isNotEmpty)
        ? idOpt.value!
        : _nextId('tag');
    final record = <String, dynamic>{
      'id': id,
      'name': trimmedName,
      'category': category,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    };
    _tags.add(record);
    return ok(_cloneMap(record), code: 201, message: 'Create Tag success.');
  }

  Map<String, dynamic> updateTag(Map<String, dynamic> params) {
    final idRes = _reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final id = idRes.value!;

    final hasName = params.containsKey('name');
    final hasCategory = params.containsKey('category');
    if (!hasName && !hasCategory) {
      return err(
        400,
        'InvalidValue',
        'At least one of name or category must be provided',
      );
    }

    String? newName;
    if (hasName) {
      final rawName = params['name'];
      if (rawName is! String ||
          rawName.trim().isEmpty ||
          _hasControlChars(rawName)) {
        return err(
          400,
          'InvalidValue',
          "Parameter 'name' must be a non-empty single-line string",
        );
      }
      newName = rawName.trim();
    }

    String? newCategory;
    if (hasCategory) {
      final rawCat = params['category'];
      if (rawCat is! String ||
          rawCat.trim().isEmpty ||
          _hasControlChars(rawCat)) {
        return err(
          400,
          'InvalidValue',
          "Parameter 'category' must be a non-empty single-line string",
        );
      }
      newCategory = rawCat.trim();
    }

    final tag = _findById(_tags, id);
    if (tag == null) {
      return err(404, 'TagNotFound', 'Tag not found: $id');
    }

    if (newName != null) {
      final duplicate = _tags.any(
        (t) =>
            t['id'] != id &&
            (t['name'] as String).toLowerCase() == newName!.toLowerCase(),
      );
      if (duplicate) {
        return err(409, 'Conflict', 'Tag already exists: $newName');
      }
      tag['name'] = newName;
    }
    if (newCategory != null) {
      tag['category'] = newCategory;
    }

    return ok(_cloneMap(tag), message: 'Update Tag success.');
  }

  Map<String, dynamic> deleteTag(Map<String, dynamic> params) {
    final idRes = _reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final id = idRes.value!;
    final idx = _tags.indexWhere((t) => t['id'] == id);
    if (idx < 0) {
      return err(404, 'TagNotFound', 'Tag not found: $id');
    }
    _tags.removeAt(idx);
    _entityTags.removeWhere((e) => e['tag_id'] == id);
    return ok({'id': id}, message: 'Delete Tag success.');
  }

  Map<String, dynamic> assignTag(Map<String, dynamic> params) {
    final entityRes = _reqString(params, 'entity_id');
    if (entityRes.error != null) return entityRes.error!;
    final tagRes = _reqString(params, 'tag_id');
    if (tagRes.error != null) return tagRes.error!;
    final entityTypeErr = _validateOptionalTagEntityType(params['entity_type']);
    if (entityTypeErr != null) return entityTypeErr;

    final entityId = entityRes.value!;
    final tagId = tagRes.value!;
    final expectedType = params['entity_type'] as String?;
    final actualType = _contentEntityTypeOf(entityId);
    if (actualType == null ||
        (expectedType != null && actualType != expectedType)) {
      return err(404, 'NotFound', 'Entity not found: $entityId');
    }
    if (_findById(_tags, tagId) == null) {
      return err(404, 'TagNotFound', 'Tag not found: $tagId');
    }
    final exists = _entityTags.any(
      (e) => e['entity_id'] == entityId && e['tag_id'] == tagId,
    );
    if (!exists) {
      _entityTags.add({'entity_id': entityId, 'tag_id': tagId});
    }
    return ok(
      {'entity_id': entityId, 'tag_id': tagId},
      code: 201,
      message: 'Assign Tag success.',
    );
  }

  Map<String, dynamic> removeTag(Map<String, dynamic> params) {
    final entityRes = _reqString(params, 'entity_id');
    if (entityRes.error != null) return entityRes.error!;
    final tagRes = _reqString(params, 'tag_id');
    if (tagRes.error != null) return tagRes.error!;
    final entityTypeErr = _validateOptionalTagEntityType(params['entity_type']);
    if (entityTypeErr != null) return entityTypeErr;

    final entityId = entityRes.value!;
    final tagId = tagRes.value!;
    final expectedType = params['entity_type'] as String?;
    final actualType = _contentEntityTypeOf(entityId);
    if (actualType == null ||
        (expectedType != null && actualType != expectedType)) {
      return err(404, 'NotFound', 'Entity not found: $entityId');
    }

    final before = _entityTags.length;
    _entityTags.removeWhere(
      (e) => e['entity_id'] == entityId && e['tag_id'] == tagId,
    );
    if (_entityTags.length == before) {
      return err(
        404,
        'RelationNotFound',
        'Tag $tagId is not assigned to $entityId',
      );
    }
    return ok({
      'entity_id': entityId,
      'tag_id': tagId,
    }, message: 'Remove Tag success.');
  }

  Map<String, dynamic> getEntityTags(Map<String, dynamic> params) {
    final entityRes = _reqString(params, 'entity_id');
    if (entityRes.error != null) return entityRes.error!;
    final entityTypeErr = _validateOptionalTagEntityType(params['entity_type']);
    if (entityTypeErr != null) return entityTypeErr;

    final entityId = entityRes.value!;
    final expectedType = params['entity_type'] as String?;
    final actualType = _contentEntityTypeOf(entityId);
    if (actualType == null ||
        (expectedType != null && actualType != expectedType)) {
      return err(404, 'NotFound', 'Entity not found: $entityId');
    }
    final tagIds = _entityTags
        .where((e) => e['entity_id'] == entityId)
        .map((e) => e['tag_id']!)
        .toSet();
    final tags = _tags
        .where((t) => tagIds.contains(t['id']))
        .map(_cloneMap)
        .toList();
    return ok(tags);
  }

  Map<String, dynamic> getTagEntities(Map<String, dynamic> params) {
    final tagRes = _reqString(params, 'tag_id');
    if (tagRes.error != null) return tagRes.error!;
    final entityTypeErr = _validateOptionalTagEntityType(params['entity_type']);
    if (entityTypeErr != null) return entityTypeErr;

    final tagId = tagRes.value!;
    final filterType = params['entity_type'] as String?;
    if (_findById(_tags, tagId) == null) {
      return err(404, 'TagNotFound', 'Tag not found: $tagId');
    }

    final results = <Map<String, String>>[];
    for (final link in _entityTags) {
      if (link['tag_id'] != tagId) continue;
      final entityId = link['entity_id']!;
      final actualType = _contentEntityTypeOf(entityId);
      if (actualType == null) continue;
      if (filterType != null && actualType != filterType) continue;
      results.add({'entity_id': entityId, 'entity_type': actualType});
    }
    results.sort((a, b) {
      final typeCmp = a['entity_type']!.compareTo(b['entity_type']!);
      if (typeCmp != 0) return typeCmp;
      return a['entity_id']!.compareTo(b['entity_id']!);
    });
    return ok(results);
  }

  Map<String, dynamic>? _validateOptionalTagEntityType(dynamic raw) {
    if (raw == null) return null;
    if (raw is! String || !MockLyraSeed.allowedTagEntityTypes.contains(raw)) {
      return err(
        400,
        'InvalidValue',
        "Parameter 'entity_type' must be one of ${MockLyraSeed.allowedTagEntityTypes.join(', ')}",
      );
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Domain: Source_Data
  // ---------------------------------------------------------------------------

  Map<String, dynamic> getSourceDataByAsset(Map<String, dynamic> params) {
    final rawHash =
        params['file_hash'] ??
        params['fileHash'] ??
        params['asset_hash'] ??
        params['hash'];
    if (rawHash == null) {
      return err(
        400,
        'MissingParameter',
        "Missing required parameter 'file_hash'",
      );
    }
    if (rawHash is! String) {
      return err(400, 'InvalidValue', "Parameter 'file_hash' must be a string");
    }
    if (rawHash.trim().isEmpty) {
      return err(
        400,
        'MissingParameter',
        "Missing required parameter 'file_hash'",
      );
    }
    final hash = rawHash.trim();
    if (_findAsset(hash) == null) {
      return err(404, 'AssetNotFound', 'Asset not found: $hash');
    }
    final record = _sourceData.where((s) => s['file_hash'] == hash).lastOrNull;
    if (record == null) {
      return err(404, 'NotFound', 'No Source_Data found for asset: $hash');
    }
    return ok(_cloneMap(record));
  }

  Map<String, dynamic> createSourceData(Map<String, dynamic> params) {
    final hashRes = _reqString(params, 'file_hash');
    if (hashRes.error != null) return hashRes.error!;
    final idOpt = _optString(params, 'id');
    if (idOpt.error != null) return idOpt.error!;
    final typeOpt = _optString(params, 'source_type');
    if (typeOpt.error != null) return typeOpt.error!;
    final pathOpt = _optString(params, 'original_path');
    if (pathOpt.error != null) return pathOpt.error!;
    final noteOpt = _optString(params, 'note');
    if (noteOpt.error != null) return noteOpt.error!;

    final trimmedHash = hashRes.value!;
    if (_findAsset(trimmedHash) == null) {
      return err(404, 'AssetNotFound', 'Asset not found: $trimmedHash');
    }
    final id = (idOpt.value != null && idOpt.value!.isNotEmpty)
        ? idOpt.value!
        : _nextId('src');
    final record = <String, dynamic>{
      'id': id,
      'file_hash': trimmedHash,
      'source_type': typeOpt.value ?? '',
      'original_path': pathOpt.value ?? '',
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'note': noteOpt.value ?? '',
    };
    _sourceData.add(record);
    return ok(
      _cloneMap(record),
      code: 201,
      message: 'Create SourceData success.',
    );
  }

  // ---------------------------------------------------------------------------
  // Domain: Text & Entity_Text (Lyrics)
  // ---------------------------------------------------------------------------

  static ({String? value, Map<String, dynamic>? error})
  _validateOptionalTextLanguage(dynamic rawLang) {
    if (rawLang == null) {
      return (value: null, error: null);
    }
    if (rawLang is! String || _hasControlChars(rawLang)) {
      return (
        value: null,
        error: err(
          400,
          'InvalidValue',
          "Parameter 'language' must be a valid single-line string",
        ),
      );
    }
    if (utf8.encode(rawLang).length > maxLanguageBytes) {
      return (
        value: null,
        error: err(
          400,
          'InvalidValue',
          "Parameter 'language' exceeds $maxLanguageBytes bytes",
        ),
      );
    }
    if (rawLang.isNotEmpty && rawLang.trim().isEmpty) {
      return (
        value: null,
        error: err(
          400,
          'InvalidValue',
          "Parameter 'language' cannot be whitespace-only",
        ),
      );
    }
    return (value: rawLang.trim(), error: null);
  }

  Map<String, dynamic> saveText(Map<String, dynamic> params) {
    final entityRes = _reqString(params, 'entity_id');
    if (entityRes.error != null) return entityRes.error!;
    final roleRes = _reqString(params, 'role');
    if (roleRes.error != null) return roleRes.error!;
    final entityId = entityRes.value!;
    final role = roleRes.value!;

    if (!MockLyraSeed.allowedTextRoles.contains(role)) {
      return err(400, 'InvalidValue', "Unsupported text role '$role'");
    }

    final hasContent =
        params.containsKey('content') && params['content'] != null;
    final hasTextHash =
        params.containsKey('text_hash') && params['text_hash'] != null;
    if (!hasContent && !hasTextHash) {
      return err(
        400,
        'MissingParameter',
        "Provide either 'content' or 'text_hash'",
      );
    }
    if (hasContent && hasTextHash) {
      return err(
        400,
        'InvalidValue',
        "Provide only one of 'content' or 'text_hash', not both",
      );
    }

    // Validate all request parameters before entity existence lookup
    String? validatedTextHash;
    String? validatedNormalizedContent;
    String? validatedFormat;
    String validatedLanguage = '';
    int validatedContentBytes = 0;

    if (hasTextHash) {
      if (params.containsKey('format') || params.containsKey('language')) {
        return err(
          400,
          'InvalidValue',
          "'format' and 'language' cannot be provided when attaching by 'text_hash'",
        );
      }
      final rawHash = params['text_hash'];
      if (rawHash is! String || rawHash.trim().isEmpty) {
        return err(400, 'InvalidValue', "Invalid 'text_hash'");
      }
      validatedTextHash = rawHash.trim();
    } else {
      final rawContent = params['content'];
      final rawFormat = params['format'];
      if (rawContent is! String) {
        return err(400, 'InvalidValue', "Parameter 'content' must be a string");
      }
      if (rawContent.trim().isEmpty ||
          _hasDisallowedMultilineControlChars(rawContent)) {
        return err(
          400,
          'InvalidValue',
          "Parameter 'content' must be non-blank valid text without control characters",
        );
      }
      if (rawFormat == null) {
        return err(
          400,
          'MissingParameter',
          "Missing required parameter 'format'",
        );
      }
      if (rawFormat is! String || rawFormat.trim().isEmpty) {
        return err(400, 'InvalidValue', "Invalid 'format'");
      }
      if (!MockLyraSeed.allowedTextFormats.contains(rawFormat)) {
        return err(400, 'InvalidValue', "Unsupported text format '$rawFormat'");
      }
      final langRes = _validateOptionalTextLanguage(params['language']);
      if (langRes.error != null) return langRes.error!;
      validatedLanguage = langRes.value ?? '';
      validatedFormat = rawFormat;
      validatedNormalizedContent = rawContent
          .replaceAll('\r\n', '\n')
          .replaceAll('\r', '\n');
      validatedContentBytes = utf8.encode(validatedNormalizedContent).length;
      if (validatedContentBytes > maxTextContentBytes) {
        return err(
          400,
          'OutOfRange',
          'Text content exceeds 2 MiB maximum limit',
        );
      }
    }

    if (_contentEntityTypeOf(entityId) == null) {
      return err(404, 'NotFound', 'Entity not found: $entityId');
    }

    late Map<String, dynamic> textMeta;
    late String language;

    if (hasTextHash) {
      final existing = _texts
          .where((t) => t['text_hash'] == validatedTextHash)
          .firstOrNull;
      if (existing == null) {
        return err(404, 'NotFound', 'Text not found: $validatedTextHash');
      }
      textMeta = existing;
      language = (existing['language'] as String?) ?? '';
    } else {
      language = validatedLanguage;
      final textHash = MockLyraSeed.deterministicHex64(
        'text:$validatedFormat:$language:$validatedNormalizedContent',
      );
      final existing = _texts
          .where((t) => t['text_hash'] == textHash)
          .firstOrNull;
      if (existing != null) {
        textMeta = existing;
      } else {
        final fileHash = MockLyraSeed.deterministicHex64('file:$textHash');
        if (_findAsset(fileHash) == null) {
          _assets.add({
            'file_hash': fileHash,
            'mime_type': MockLyraSeed.mimeTypeForTextFormat(validatedFormat!),
            'asset_type': 'text',
            'file_size': validatedContentBytes,
            'created_at': DateTime.now().toUtc().toIso8601String(),
            'verified': true,
          });
        }
        textMeta = {
          'text_hash': textHash,
          'file_hash': fileHash,
          'language': language,
          'encoding': 'utf-8',
          'format': validatedFormat,
        };
        _texts.add(textMeta);
        _textContents[textHash] = validatedNormalizedContent!;
      }
    }

    final textHash = textMeta['text_hash'] as String;
    final sameSlotCount = _entityTexts.where((l) {
      if (l['entity_id'] != entityId ||
          l['role'] != role ||
          l['text_hash'] == textHash) {
        return false;
      }
      final linkedText = _texts
          .where((t) => t['text_hash'] == l['text_hash'])
          .firstOrNull;
      return ((linkedText?['language'] as String?) ?? '') == language;
    }).length;

    // ON CONFLICT(entity_id, text_hash) DO UPDATE SET role = excluded.role
    final existingLink = _entityTexts
        .where((l) => l['entity_id'] == entityId && l['text_hash'] == textHash)
        .firstOrNull;
    if (existingLink != null) {
      existingLink['role'] = role;
    } else {
      _entityTexts.add({
        'entity_id': entityId,
        'text_hash': textHash,
        'role': role,
      });
    }

    return ok(
      {
        'text_hash': textMeta['text_hash'],
        'file_hash': textMeta['file_hash'],
        'language': textMeta['language'],
        'encoding': textMeta['encoding'],
        'format': textMeta['format'],
        'role': role,
        'existing_same_slot_count': sameSlotCount,
      },
      code: 201,
      message: 'Save Text success.',
    );
  }

  Map<String, dynamic> getText(Map<String, dynamic> params) {
    final hasTextHash =
        params.containsKey('text_hash') && params['text_hash'] != null;
    final hasEntityId =
        params.containsKey('entity_id') && params['entity_id'] != null;
    if (!hasTextHash && !hasEntityId) {
      return err(
        400,
        'MissingParameter',
        "Provide either 'text_hash' or 'entity_id'",
      );
    }
    if (hasTextHash && hasEntityId) {
      return err(
        400,
        'InvalidValue',
        "Provide only one of 'text_hash' or 'entity_id', not both",
      );
    }

    if (hasTextHash) {
      if (params.containsKey('role') || params.containsKey('language')) {
        return err(
          400,
          'InvalidValue',
          "'role' and 'language' cannot be used with 'text_hash'",
        );
      }
      final rawHash = params['text_hash'];
      if (rawHash is! String || rawHash.trim().isEmpty) {
        return err(400, 'InvalidValue', "Invalid 'text_hash'");
      }
      final text = _texts
          .where((t) => t['text_hash'] == rawHash.trim())
          .firstOrNull;
      if (text == null) {
        return err(404, 'NotFound', 'Text not found: $rawHash');
      }
      return ok({
        'text_hash': text['text_hash'],
        'file_hash': text['file_hash'],
        'language': text['language'],
        'encoding': text['encoding'],
        'format': text['format'],
        'role': null,
        'content': _textContents[text['text_hash']] ?? '',
      });
    }

    final entityId = params['entity_id'];
    if (entityId is! String || entityId.trim().isEmpty) {
      return err(400, 'InvalidValue', "Invalid 'entity_id'");
    }
    final role = params['role'];
    if (role != null &&
        (role is! String || !MockLyraSeed.allowedTextRoles.contains(role))) {
      return err(400, 'InvalidValue', "Invalid 'role'");
    }
    final langRes = _validateOptionalTextLanguage(params['language']);
    if (langRes.error != null) return langRes.error!;
    final language = langRes.value;

    if (_contentEntityTypeOf(entityId.trim()) == null) {
      return err(404, 'NotFound', 'Entity not found: $entityId');
    }

    final matches = _entityTexts.where((l) {
      if (l['entity_id'] != entityId.trim()) return false;
      if (role != null && l['role'] != role) return false;
      if (language != null) {
        final text = _texts
            .where((t) => t['text_hash'] == l['text_hash'])
            .firstOrNull;
        if (((text?['language'] as String?) ?? '') != language) {
          return false;
        }
      }
      return true;
    }).toList();

    if (matches.isEmpty) {
      return err(
        404,
        'NotFound',
        'No matching text found for entity $entityId',
      );
    }
    if (matches.length > 1) {
      return err(
        409,
        'Conflict',
        'Multiple texts match query for entity $entityId; specify role/language or text_hash',
      );
    }

    final link = matches.first;
    final text = _texts
        .where((t) => t['text_hash'] == link['text_hash'])
        .firstOrNull;
    if (text == null) {
      return err(404, 'NotFound', 'Text record missing');
    }
    return ok({
      'text_hash': text['text_hash'],
      'file_hash': text['file_hash'],
      'language': text['language'],
      'encoding': text['encoding'],
      'format': text['format'],
      'role': link['role'],
      'content': _textContents[text['text_hash']] ?? '',
    });
  }

  Map<String, dynamic> getEntityTexts(Map<String, dynamic> params) {
    final entityRes = _reqString(params, 'entity_id');
    if (entityRes.error != null) return entityRes.error!;
    final role = params['role'];
    if (role != null &&
        (role is! String || !MockLyraSeed.allowedTextRoles.contains(role))) {
      return err(400, 'InvalidValue', "Invalid 'role'");
    }
    final langRes = _validateOptionalTextLanguage(params['language']);
    if (langRes.error != null) return langRes.error!;
    final language = langRes.value;

    final entityId = entityRes.value!;
    if (_contentEntityTypeOf(entityId) == null) {
      return err(404, 'NotFound', 'Entity not found: $entityId');
    }

    final results = <Map<String, dynamic>>[];
    for (final link in _entityTexts) {
      if (link['entity_id'] != entityId) continue;
      if (role != null && link['role'] != role) continue;
      final text = _texts
          .where((t) => t['text_hash'] == link['text_hash'])
          .firstOrNull;
      if (text == null) continue;
      if (language != null &&
          ((text['language'] as String?) ?? '') != language) {
        continue;
      }
      results.add({
        'text_hash': text['text_hash'],
        'file_hash': text['file_hash'],
        'language': text['language'],
        'encoding': text['encoding'],
        'format': text['format'],
        'role': link['role'],
      });
    }
    return ok(results);
  }

  Map<String, dynamic> unlinkText(Map<String, dynamic> params) {
    final entityRes = _reqString(params, 'entity_id');
    if (entityRes.error != null) return entityRes.error!;
    final hashRes = _reqString(params, 'text_hash');
    if (hashRes.error != null) return hashRes.error!;

    final entityId = entityRes.value!;
    final textHash = hashRes.value!;
    if (_contentEntityTypeOf(entityId) == null) {
      return err(404, 'NotFound', 'Entity not found: $entityId');
    }
    final before = _entityTexts.length;
    _entityTexts.removeWhere(
      (l) => l['entity_id'] == entityId && l['text_hash'] == textHash,
    );
    if (_entityTexts.length == before) {
      return err(
        404,
        'RelationNotFound',
        'Text $textHash is not linked to entity $entityId',
      );
    }
    return ok({
      'entity_id': entityId,
      'text_hash': textHash,
    }, message: 'Unlink Text success.');
  }

  // ---------------------------------------------------------------------------
  // Domain: CAS Maintenance (`cas.*`)
  // ---------------------------------------------------------------------------

  Set<String> _referencedAssetHashes() {
    final referenced = <String>{};
    for (final link in _audioAssets) {
      referenced.add(link['file_hash']!);
    }
    for (final img in _images) {
      referenced.add(img['file_hash'] as String);
    }
    for (final txt in _texts) {
      referenced.add(txt['file_hash'] as String);
    }
    return referenced;
  }

  List<Map<String, dynamic>> _collectCurrentOrphans() {
    final referenced = _referencedAssetHashes();
    final orphans = <Map<String, dynamic>>[];

    for (final asset in _assets) {
      final hash = asset['file_hash'] as String;
      if (referenced.contains(hash)) continue;
      final mime =
          (asset['mime_type'] as String?) ?? 'application/octet-stream';
      final assetType = (asset['asset_type'] as String?) ?? 'other';
      final sdList = _sourceData
          .where((s) => s['file_hash'] == hash)
          .map(
            (s) => {
              'id': s['id'],
              'source_type': s['source_type'],
              'original_path': s['original_path'],
              'created_at': s['created_at'],
              'note': s['note'],
            },
          )
          .toList();
      final inspection = _orphanInspections[hash] != null
          ? _cloneMap(_orphanInspections[hash]!)
          : _defaultInspectionFor(assetType, mime);

      orphans.add({
        'file_hash': hash,
        'source': 'db_orphan',
        'path': MockLyraSeed.buildCasObjectPath(hash, mime),
        'file_exists': true,
        'file_size': (asset['file_size'] as int?) ?? 0,
        'mime_type': mime,
        'asset_type': assetType,
        'created_at': asset['created_at'],
        'source_data': sdList,
        'inspection': inspection,
      });
    }

    for (final untracked in _diskUntracked) {
      orphans.add({
        'file_hash': untracked['file_hash'],
        'source': 'disk_untracked',
        'path': untracked['path'],
        'file_exists': untracked['file_exists'] ?? true,
        'file_size': (untracked['file_size'] as int?) ?? 0,
        'mime_type': untracked['mime_type'] ?? 'application/octet-stream',
        'asset_type': untracked['asset_type'] ?? 'other',
        'created_at': null,
        'source_data': <Map<String, dynamic>>[],
        'inspection': untracked['inspection'] != null
            ? _cloneMap(untracked['inspection'] as Map<String, dynamic>)
            : null,
      });
    }

    return orphans;
  }

  Map<String, dynamic> _defaultInspectionFor(String assetType, String mime) {
    final extUpper = MockLyraSeed.extensionForMime(mime).toUpperCase();
    switch (assetType) {
      case 'audio':
        return {
          'kind': 'audio',
          'format': extUpper,
          'duration': 180.0,
          'sample_rate': 44100,
          'channels': 2,
          'has_cover_art': false,
          'title': null,
          'artist': null,
          'album': null,
        };
      case 'image':
        return {
          'kind': 'image',
          'format': extUpper,
          'width': 1000,
          'height': 1000,
        };
      case 'text':
        return {
          'kind': 'text',
          'format': extUpper,
          'preview': '',
          'truncated': false,
        };
      default:
        return {'kind': 'other', 'format': extUpper};
    }
  }

  Map<String, dynamic> getCasStats() {
    int totalBytes = 0;
    int audioBytes = 0;
    int imageBytes = 0;
    int textBytes = 0;
    int otherBytes = 0;

    for (final asset in _assets) {
      final size = (asset['file_size'] as int?) ?? 0;
      final type = ((asset['asset_type'] as String?) ?? 'other').toLowerCase();
      totalBytes += size;
      switch (type) {
        case 'audio':
          audioBytes += size;
          break;
        case 'image':
          imageBytes += size;
          break;
        case 'text':
          textBytes += size;
          break;
        default:
          otherBytes += size;
          break;
      }
    }

    int diskUntrackedBytes = 0;
    for (final u in _diskUntracked) {
      diskUntrackedBytes += (u['file_size'] as int?) ?? 0;
    }

    final totalObjects = _assets.length;
    final diskObjects = totalObjects + _diskUntracked.length;
    final diskBytes = totalBytes + diskUntrackedBytes;
    final hasDiskMismatch =
        diskObjects != totalObjects || diskBytes != totalBytes;

    final orphans = _collectCurrentOrphans();
    int orphanedBytes = 0;
    for (final o in orphans) {
      orphanedBytes += (o['file_size'] as int?) ?? 0;
    }

    return ok({
      'total_objects': totalObjects,
      'total_bytes': totalBytes,
      'audio_bytes': audioBytes,
      'image_bytes': imageBytes,
      'text_bytes': textBytes,
      'other_bytes': otherBytes,
      'disk_objects': diskObjects,
      'disk_bytes': diskBytes,
      'has_disk_mismatch': hasDiskMismatch,
      'waveform_cache_bytes': _waveformCacheBytes,
      'database_bytes': _databaseSizeBytes + _walSizeBytes,
      'orphaned_count': orphans.length,
      'orphaned_bytes': orphanedBytes,
    });
  }

  Map<String, dynamic> verifyCasAll() {
    final mismatches = <Map<String, dynamic>>[];
    int valid = 0;
    int missing = 0;
    int corrupted = 0;

    for (final asset in _assets) {
      final hash = asset['file_hash'] as String;
      final verified = (asset['verified'] as bool?) ?? true;
      if (verified) {
        valid += 1;
      } else {
        corrupted += 1;
        final mime =
            (asset['mime_type'] as String?) ?? 'application/octet-stream';
        mismatches.add({
          'file_hash': hash,
          'reason': 'hash_mismatch',
          'expected_hash': hash,
          'actual_hash': MockLyraSeed.deterministicHex64('corrupted:$hash'),
          'path': MockLyraSeed.buildCasObjectPath(hash, mime),
        });
      }
    }

    for (final untracked in _diskUntracked) {
      final hash = untracked['file_hash'] as String;
      mismatches.add({
        'file_hash': hash,
        'reason': 'untracked',
        'expected_hash': null,
        'actual_hash': hash,
        'path': untracked['path'],
      });
    }

    return ok({
      'checked': _assets.length,
      'valid': valid,
      'missing': missing,
      'corrupted': corrupted,
      'untracked': _diskUntracked.length,
      'mismatches': mismatches,
    });
  }

  Map<String, dynamic> deleteTrack(Map<String, dynamic> params) {
    final idRes = _reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final targetId = idRes.value!;
    final idx = _tracks.indexWhere((t) => t['id'] == targetId);
    if (idx == -1) {
      return err(404, 'TrackNotFound', 'Track not found.');
    }
    _tracks.removeAt(idx);
    _trackArtists.removeWhere((l) => l['track_id'] == targetId);
    _trackAlbums.removeWhere((l) => l['track_id'] == targetId);
    for (final list in _playlistTracks.values) {
      list.removeWhere((id) => id == targetId);
    }
    _entityTags.removeWhere((e) => e['entity_id'] == targetId);
    _entityImages.removeWhere((e) => e['entity_id'] == targetId);
    _entityTexts.removeWhere((e) => e['entity_id'] == targetId);
    return ok({'id': targetId}, message: 'Delete Track success.');
  }

  Map<String, dynamic> deleteAudio(Map<String, dynamic> params) {
    final hashRes = _reqString(params, 'pcm_hash');
    if (hashRes.error != null) return hashRes.error!;
    final pcmHash = hashRes.value!.trim();
    if (pcmHash.isEmpty) {
      return err(400, 'InvalidValue', "Parameter 'pcm_hash' cannot be empty.");
    }
    final idx = _audios.indexWhere((a) => a['pcm_hash'] == pcmHash);
    if (idx == -1) {
      return err(404, 'AudioNotFound', 'Audio not found.');
    }
    final trackCount = _tracks.where((t) => t['pcm_hash'] == pcmHash).length;
    if (trackCount > 0) {
      return err(
        409,
        'Conflict',
        'Audio conflict: audio stream is still referenced by $trackCount track(s).',
      );
    }
    final childCount = _audios.where((a) => a['parent_hash'] == pcmHash).length;
    if (childCount > 0) {
      return err(
        409,
        'Conflict',
        'Audio conflict: audio stream is the parent root of $childCount child version(s). Promote another root or detach children first.',
      );
    }
    _audios.removeAt(idx);
    _audioAssets.removeWhere((l) => l['pcm_hash'] == pcmHash);
    return ok({'pcm_hash': pcmHash}, message: 'Delete Audio success.');
  }

  Map<String, dynamic> deleteAsset(Map<String, dynamic> params) {
    final hashRes = _reqString(params, 'file_hash');
    if (hashRes.error != null) return hashRes.error!;
    final fileHash = hashRes.value!.trim();
    if (fileHash.isEmpty) {
      return err(400, 'InvalidValue', "Parameter 'file_hash' cannot be empty.");
    }
    final idx = _assets.indexWhere((a) => a['file_hash'] == fileHash);
    if (idx == -1) {
      return err(404, 'AssetNotFound', 'Asset not found.');
    }
    if (_images.any((i) => i['file_hash'] == fileHash)) {
      return err(
        409,
        'Conflict',
        'Asset conflict: asset is referenced by an image record.',
      );
    }
    if (_texts.any((t) => t['file_hash'] == fileHash)) {
      return err(
        409,
        'Conflict',
        'Asset conflict: asset is referenced by a text record.',
      );
    }
    final linkedPcms = _audioAssets
        .where((l) => l['file_hash'] == fileHash)
        .map((l) => l['pcm_hash']!)
        .toSet();
    for (final pcm in linkedPcms) {
      final count = _audioAssets.where((l) => l['pcm_hash'] == pcm).length;
      if (count <= 1) {
        return err(
          409,
          'Conflict',
          "Asset conflict: asset is the sole remaining physical container backing audio stream '$pcm'.",
        );
      }
    }
    _assets.removeAt(idx);
    _audioAssets.removeWhere((l) => l['file_hash'] == fileHash);
    _sourceData.removeWhere((s) => s['file_hash'] == fileHash);
    return ok({'file_hash': fileHash}, message: 'Delete Asset success.');
  }

  Map<String, dynamic> pruneCasOrphans(Map<String, dynamic> params) {
    for (final key in const [
      'dry_run',
      'prune_unreferenced_audio',
      'prune_unreferenced_images',
      'prune_unreferenced_texts',
    ]) {
      if (params.containsKey(key) && params[key] is! bool) {
        return err(400, 'InvalidValue', "Parameter '$key' must be a boolean");
      }
    }
    final pruneAudio = (params['prune_unreferenced_audio'] as bool?) ?? false;
    final pruneImages = (params['prune_unreferenced_images'] as bool?) ?? false;
    final pruneTexts = (params['prune_unreferenced_texts'] as bool?) ?? false;
    Set<String>? filterHashes;
    if (params.containsKey('file_hashes')) {
      final rawHashes = params['file_hashes'];
      if (rawHashes is! List) {
        return err(
          400,
          'InvalidValue',
          "Parameter 'file_hashes' must be an array of strings",
        );
      }
      filterHashes = <String>{};
      for (final item in rawHashes) {
        if (item is! String || item.isEmpty || _hasControlChars(item)) {
          return err(
            400,
            'InvalidValue',
            "Every item in 'file_hashes' must be a non-empty valid string",
          );
        }
        filterHashes.add(item);
      }
    }

    final dryRun = (params['dry_run'] as bool?) ?? false;
    final filterLower = filterHashes?.map((h) => h.toLowerCase()).toSet();
    void expandAudioParents(
      Map<String, String> parents,
      Set<String> keptSet,
    ) {
      var expanded = true;
      while (expanded) {
        expanded = false;
        for (final pcm in keptSet.toList()) {
          final parent = parents[pcm] ?? '';
          if (parent.isNotEmpty &&
              parents.containsKey(parent) &&
              keptSet.add(parent)) {
            expanded = true;
          }
        }
      }
    }

    final parentByAudio = <String, String>{};
    final uncondKeptAudio = <String>{};
    if (pruneAudio) {
      for (final a in _audios) {
        final pcm = a['pcm_hash'] as String;
        parentByAudio[pcm] = ((a['parent_hash'] as String?) ?? '');
      }
      for (final t in _tracks) {
        final pcm = t['pcm_hash'] as String?;
        if (pcm != null && pcm.isNotEmpty) {
          uncondKeptAudio.add(pcm);
        }
      }
      expandAudioParents(parentByAudio, uncondKeptAudio);
    }

    final linkedImages = pruneImages
        ? _entityImages
              .map((e) => e['image_hash'] as String?)
              .whereType<String>()
              .toSet()
        : null;
    final linkedTexts = pruneTexts
        ? _entityTexts
              .map((e) => e['text_hash'] ?? '')
              .where((h) => h.isNotEmpty)
              .toSet()
        : null;

    final assetHashes = filterHashes == null
        ? null
        : _assets.map((a) => a['file_hash'] as String).toSet();
    final pinnedAssets = filterHashes == null ? null : <String>{};
    if (pinnedAssets != null) {
      for (final link in _audioAssets) {
        final pcm = link['pcm_hash'];
        final fh = link['file_hash'];
        if (fh == null || fh.isEmpty) continue;
        if (!pruneAudio || (pcm != null && uncondKeptAudio.contains(pcm))) {
          pinnedAssets.add(fh);
        }
      }
      for (final img in _images) {
        final ih = img['image_hash'] as String;
        final fh = img['file_hash'] as String?;
        if (fh == null || fh.isEmpty) continue;
        if (!pruneImages || linkedImages!.contains(ih)) {
          pinnedAssets.add(fh);
        }
      }
      for (final txt in _texts) {
        final th = txt['text_hash'] as String;
        final fh = txt['file_hash'] as String?;
        if (fh == null || fh.isEmpty) continue;
        if (!pruneTexts || linkedTexts!.contains(th)) {
          pinnedAssets.add(fh);
        }
      }
    }

    bool matchesFilter(String hash) =>
        filterHashes == null ||
        filterHashes.contains(hash) ||
        filterLower!.contains(hash.toLowerCase());
    bool requiresUnselectedBlob(String? hash) =>
        filterHashes != null &&
        hash != null &&
        hash.isNotEmpty &&
        assetHashes!.contains(hash) &&
        !pinnedAssets!.contains(hash) &&
        !matchesFilter(hash);

    final candidateAudioSet = <String>{};
    if (pruneAudio) {
      final kept = Set<String>.from(uncondKeptAudio);
      if (filterHashes != null) {
        for (final pcm in parentByAudio.keys) {
          if (kept.contains(pcm)) continue;
          final linked = _audioAssets
              .where((l) => l['pcm_hash'] == pcm)
              .map((l) => l['file_hash']!)
              .toList();
          if (linked.any(requiresUnselectedBlob)) {
            kept.add(pcm);
          }
        }
        expandAudioParents(parentByAudio, kept);
      }
      for (final pcm in parentByAudio.keys) {
        if (!kept.contains(pcm)) {
          candidateAudioSet.add(pcm);
        }
      }
    }

    final candidateImageSet = <String>{};
    if (pruneImages) {
      for (final img in _images) {
        final ih = img['image_hash'] as String;
        final fh = img['file_hash'] as String?;
        if (!linkedImages!.contains(ih) && !requiresUnselectedBlob(fh)) {
          candidateImageSet.add(ih);
        }
      }
    }

    final candidateTextSet = <String>{};
    if (pruneTexts) {
      for (final txt in _texts) {
        final th = txt['text_hash'] as String;
        final fh = txt['file_hash'] as String?;
        if (!linkedTexts!.contains(th) && !requiresUnselectedBlob(fh)) {
          candidateTextSet.add(th);
        }
      }
    }

    final prunedAudioHashes = candidateAudioSet.toList()..sort();
    final prunedImageHashes = candidateImageSet.toList()..sort();
    final prunedTextHashes = candidateTextSet.toList()..sort();

    final survivingReferenced = <String>{
      for (final link in _audioAssets)
        if (!candidateAudioSet.contains(link['pcm_hash'])) link['file_hash']!,
      for (final img in _images)
        if (!candidateImageSet.contains(img['image_hash']) &&
            img['file_hash'] is String)
          img['file_hash'] as String,
      for (final txt in _texts)
        if (!candidateTextSet.contains(txt['text_hash']) &&
            txt['file_hash'] is String)
          txt['file_hash'] as String,
    };

    final allOrphans = <Map<String, dynamic>>[];
    if (candidateAudioSet.isEmpty &&
        candidateImageSet.isEmpty &&
        candidateTextSet.isEmpty) {
      allOrphans.addAll(_collectCurrentOrphans());
    } else {
      for (final asset in _assets) {
        final hash = asset['file_hash'] as String;
        if (survivingReferenced.contains(hash)) continue;
        final mime =
            (asset['mime_type'] as String?) ?? 'application/octet-stream';
        final assetType = (asset['asset_type'] as String?) ?? 'other';
        final sdList = _sourceData
            .where((s) => s['file_hash'] == hash)
            .map(
              (s) => {
                'id': s['id'],
                'source_type': s['source_type'],
                'original_path': s['original_path'],
                'created_at': s['created_at'],
                'note': s['note'],
              },
            )
            .toList();
        final inspection = _orphanInspections[hash] != null
            ? _cloneMap(_orphanInspections[hash]!)
            : _defaultInspectionFor(assetType, mime);
        allOrphans.add({
          'file_hash': hash,
          'source': 'db_orphan',
          'path': MockLyraSeed.buildCasObjectPath(hash, mime),
          'file_exists': true,
          'file_size': (asset['file_size'] as int?) ?? 0,
          'mime_type': mime,
          'asset_type': assetType,
          'created_at': asset['created_at'],
          'source_data': sdList,
          'inspection': inspection,
        });
      }
      for (final o in _collectCurrentOrphans()) {
        if (o['source'] != 'db_orphan') {
          allOrphans.add(o);
        }
      }
    }
    final matched = filterHashes == null
        ? allOrphans
        : allOrphans.where((o) => matchesFilter(o['file_hash'] as String)).toList();

    if (dryRun) {
      int dryRunBytes = 0;
      for (final o in matched) {
        dryRunBytes += (o['file_size'] as int?) ?? 0;
      }
      return ok({
        'dry_run': true,
        'deleted_count': matched.length,
        'freed_bytes': dryRunBytes,
        'pruned_audio_count': prunedAudioHashes.length,
        'pruned_image_count': prunedImageHashes.length,
        'pruned_text_count': prunedTextHashes.length,
        'pruned_audio_hashes': prunedAudioHashes,
        'pruned_image_hashes': prunedImageHashes,
        'pruned_text_hashes': prunedTextHashes,
        'orphans': matched,
        'failed_files': <Map<String, dynamic>>[],
      });
    }

    if (candidateTextSet.isNotEmpty) {
      _texts.removeWhere((t) => candidateTextSet.contains(t['text_hash']));
    }
    if (candidateImageSet.isNotEmpty) {
      _images.removeWhere((i) => candidateImageSet.contains(i['image_hash']));
    }
    if (candidateAudioSet.isNotEmpty) {
      _audios.removeWhere((a) => candidateAudioSet.contains(a['pcm_hash']));
      _audioAssets.removeWhere(
        (l) => candidateAudioSet.contains(l['pcm_hash']),
      );
    }

    final deleted = <Map<String, dynamic>>[];
    final failedFiles = <Map<String, dynamic>>[];
    int freedBytes = 0;
    for (final o in matched) {
      final hash = o['file_hash'] as String;
      final failure = _orphanPruneFailures[hash.toLowerCase()];
      if (failure != null) {
        failedFiles.add({
          'file_hash': hash,
          'source': o['source']?.toString() ?? 'db_orphan',
          'path': failure['path'] ?? o['path']?.toString() ?? '',
          'stage': failure['stage'] ?? 'remove',
          'reason': failure['reason'] ?? 'Failed to remove file',
        });
      } else {
        deleted.add(o);
        freedBytes += (o['file_size'] as int?) ?? 0;
      }
    }

    final dbHashesToDelete = deleted
        .where((o) => o['source'] == 'db_orphan')
        .map((o) => o['file_hash'] as String)
        .toSet();
    final diskHashesToDelete = deleted
        .where((o) => o['source'] == 'disk_untracked')
        .map((o) => o['file_hash'] as String)
        .toSet();

    _assets.removeWhere((a) => dbHashesToDelete.contains(a['file_hash']));
    _sourceData.removeWhere((s) => dbHashesToDelete.contains(s['file_hash']));
    for (final h in dbHashesToDelete) {
      _orphanInspections.remove(h);
    }
    _diskUntracked.removeWhere(
      (u) => diskHashesToDelete.contains(u['file_hash']),
    );

    return ok({
      'dry_run': false,
      'deleted_count': deleted.length,
      'freed_bytes': freedBytes,
      'pruned_audio_count': prunedAudioHashes.length,
      'pruned_image_count': prunedImageHashes.length,
      'pruned_text_count': prunedTextHashes.length,
      'pruned_audio_hashes': prunedAudioHashes,
      'pruned_image_hashes': prunedImageHashes,
      'pruned_text_hashes': prunedTextHashes,
      'orphans': deleted,
      'failed_files': failedFiles,
    });
  }

  Map<String, dynamic> clearCasWaveforms() {
    final clearedFiles = _waveformCacheFiles;
    final freedBytes = _waveformCacheBytes;
    _waveformCacheFiles = 0;
    _waveformCacheBytes = 0;
    return ok({'cleared_files': clearedFiles, 'freed_bytes': freedBytes});
  }

  // ---------------------------------------------------------------------------
  // Domain: Database Maintenance & 20-Table Explorer (`db.*`)
  // Exact 1:1 column alignment with `core/src/services/database_context.cpp`
  // ---------------------------------------------------------------------------

  ({List<String> columns, List<Map<String, dynamic>> rows}) _projectTable(
    String tableName,
  ) {
    switch (tableName) {
      case 'Entity':
        final rows = <Map<String, dynamic>>[
          ..._tracks.map(
            (t) => {
              'id': t['id'],
              'entity_type': 'track',
              'created_at': '2026-01-15T10:30:00.000Z',
              'updated_at': '2026-01-15T10:30:00.000Z',
            },
          ),
          ..._artists.map(
            (a) => {
              'id': a['id'],
              'entity_type': 'artist',
              'created_at': a['created_at'],
              'updated_at': a['created_at'],
            },
          ),
          ..._albums.map(
            (a) => {
              'id': a['id'],
              'entity_type': 'album',
              'created_at': a['created_at'],
              'updated_at': a['created_at'],
            },
          ),
          ..._works.map(
            (w) => {
              'id': w['id'],
              'entity_type': 'work',
              'created_at': '2026-01-01T00:00:00.000Z',
              'updated_at': '2026-01-01T00:00:00.000Z',
            },
          ),
          ..._playlists.map(
            (p) => {
              'id': p['id'],
              'entity_type': 'playlist',
              'created_at': p['created_at'],
              'updated_at': p['updated_at'] ?? p['created_at'],
            },
          ),
          ..._tags.map(
            (t) => {
              'id': t['id'],
              'entity_type': 'tag',
              'created_at': t['created_at'],
              'updated_at': t['created_at'],
            },
          ),
        ];
        return (
          columns: ['id', 'entity_type', 'created_at', 'updated_at'],
          rows: rows,
        );
      case 'Track':
        return (
          columns: [
            'id',
            'work_id',
            'pcm_hash',
            'title',
            'recording_year',
            'recording_month',
            'recording_day',
            'recording_location',
            'duration',
            'isrc',
            'musicbrainz_id',
            'ytm_id',
            'spotify_id',
          ],
          rows: _tracks
              .map(
                (t) => {
                  'id': t['id'],
                  'work_id': t['work_id'],
                  'pcm_hash': t['pcm_hash'],
                  'title': t['title'],
                  'recording_year': t['recording_year'],
                  'recording_month': t['recording_month'],
                  'recording_day': t['recording_day'],
                  'recording_location': t['recording_location'],
                  'duration': t['duration'],
                  'isrc': t['isrc'],
                  'musicbrainz_id': t['musicbrainz_id'],
                  'ytm_id': t['ytm_id'],
                  'spotify_id': t['spotify_id'],
                },
              )
              .toList(),
        );
      case 'Artist':
        return (
          columns: ['id', 'name', 'musicbrainz_id', 'spotify_id', 'ytm_id'],
          rows: _artists
              .map(
                (a) => {
                  'id': a['id'],
                  'name': a['name'],
                  'musicbrainz_id': a['musicbrainz_id'],
                  'spotify_id': a['spotify_id'],
                  'ytm_id': a['ytm_id'],
                },
              )
              .toList(),
        );
      case 'Album':
        return (
          columns: [
            'id',
            'title',
            'release_year',
            'release_month',
            'release_day',
          ],
          rows: _albums
              .map(
                (a) => {
                  'id': a['id'],
                  'title': a['title'],
                  'release_year': a['release_year'],
                  'release_month': a['release_month'],
                  'release_day': a['release_day'],
                },
              )
              .toList(),
        );
      case 'Work':
        return (
          columns: [
            'id',
            'title',
            'composition_start_year',
            'composition_end_year',
            'composition_date_text',
            'iswc',
            'musicbrainz_id',
          ],
          rows: _works
              .map(
                (w) => {
                  'id': w['id'],
                  'title': w['title'],
                  'composition_start_year': w['composition_start_year'],
                  'composition_end_year': w['composition_end_year'],
                  'composition_date_text': w['composition_date_text'],
                  'iswc': w['iswc'],
                  'musicbrainz_id': w['musicbrainz_id'],
                },
              )
              .toList(),
        );
      case 'Playlist':
        return (
          columns: ['id', 'title', 'description'],
          rows: _playlists
              .map(
                (p) => {
                  'id': p['id'],
                  'title': p['title'],
                  'description': p['description'],
                },
              )
              .toList(),
        );
      case 'Tag':
        return (
          columns: ['id', 'name', 'category', 'created_at'],
          rows: _tags.map(_cloneMap).toList(),
        );
      case 'Asset':
        return (
          columns: [
            'file_hash',
            'mime_type',
            'asset_type',
            'file_size',
            'created_at',
          ],
          rows: _assets
              .map(
                (a) => {
                  'file_hash': a['file_hash'],
                  'mime_type': a['mime_type'],
                  'asset_type': a['asset_type'],
                  'file_size': a['file_size'],
                  'created_at': a['created_at'],
                },
              )
              .toList(),
        );
      case 'Audio':
        return (
          columns: [
            'pcm_hash',
            'parent_hash',
            'quality_score',
            'bit_depth',
            'sample_rate',
            'channels',
            'duration',
            'integrated_loudness',
            'true_peak',
          ],
          rows: _audios.map(_cloneMap).toList(),
        );
      case 'Image':
        return (
          columns: [
            'image_hash',
            'file_hash',
            'width',
            'height',
            'dominant_color',
          ],
          rows: _images
              .map(
                (i) => {
                  'image_hash': i['image_hash'],
                  'file_hash': i['file_hash'],
                  'width': i['width'],
                  'height': i['height'],
                  'dominant_color': i['dominant_color'],
                },
              )
              .toList(),
        );
      case 'Text':
        return (
          columns: ['text_hash', 'file_hash', 'language', 'encoding', 'format'],
          rows: _texts.map(_cloneMap).toList(),
        );
      case 'Source_Data':
        return (
          columns: [
            'id',
            'file_hash',
            'source_type',
            'original_path',
            'created_at',
            'note',
          ],
          rows: _sourceData.map(_cloneMap).toList(),
        );
      case 'System_Config':
        // Core only persists writable settings (never storage.* or detected_cpu_cores).
        final cfgJson = _buildConfigJson();
        final rows = <Map<String, dynamic>>[];
        for (final sectionName in ['database', 'audio', 'ingestion']) {
          final section = cfgJson[sectionName] as Map<String, dynamic>;
          for (final kv in section.entries) {
            if (sectionName == 'ingestion' && kv.key == 'detected_cpu_cores') {
              continue;
            }
            rows.add({
              'key': '$sectionName.${kv.key}',
              'value': kv.value?.toString() ?? '',
              'updated_at': _configUpdatedAt,
            });
          }
        }
        return (columns: ['key', 'value', 'updated_at'], rows: rows);
      case 'Audio_Asset':
        return (
          columns: ['pcm_hash', 'file_hash'],
          rows: _audioAssets.map((l) => Map<String, dynamic>.from(l)).toList(),
        );
      case 'Track_Artist':
        return (
          columns: ['track_id', 'artist_id', 'role', 'position'],
          rows: _trackArtists.map(_cloneMap).toList(),
        );
      case 'Track_Album':
        return (
          columns: ['track_id', 'album_id', 'position'],
          rows: _trackAlbums
              .map(
                (l) => {
                  'track_id': l['track_id'],
                  'album_id': l['album_id'],
                  'position': l['position'],
                },
              )
              .toList(),
        );
      case 'Playlist_Track':
        final rows = <Map<String, dynamic>>[];
        for (final entry in _playlistTracks.entries) {
          for (int i = 0; i < entry.value.length; i++) {
            rows.add({
              'playlist_id': entry.key,
              'track_id': entry.value[i],
              'position': i,
            });
          }
        }
        return (columns: ['playlist_id', 'track_id', 'position'], rows: rows);
      case 'Entity_Images':
        return (
          columns: ['entity_id', 'image_hash', 'role'],
          rows: _entityImages.map(_cloneMap).toList(),
        );
      case 'Entity_Tag':
        return (
          columns: ['entity_id', 'tag_id'],
          rows: _entityTags.map((l) => Map<String, dynamic>.from(l)).toList(),
        );
      case 'Entity_Text':
        return (
          columns: ['entity_id', 'text_hash', 'role'],
          rows: _entityTexts
              .map(
                (l) => {
                  'entity_id': l['entity_id'],
                  'text_hash': l['text_hash'],
                  'role': l['role'],
                },
              )
              .toList(),
        );
      default:
        return (columns: const [], rows: const []);
    }
  }

  Map<String, dynamic> getDbStats() {
    final tableStats = MockLyraSeed.allowedTables.map((spec) {
      final name = spec['table_name'] as String;
      final projected = _projectTable(name);
      return {
        'table_name': name,
        'record_count': projected.rows.length,
        'role': spec['role'],
        'is_junction': spec['is_junction'],
        'details': null,
      };
    }).toList();

    final pageCount = (_databaseSizeBytes / _pageSizeBytes).ceil();
    return ok({
      'database_path': MockLyraSeed.mockDatabasePath,
      'database_size_bytes': _databaseSizeBytes,
      'wal_size_bytes': _walSizeBytes,
      'wal_uncommitted_pages': _walUncommittedPages,
      'reclaimable_size_bytes': _reclaimableSizeBytes,
      'integrity_status': _integrityStatus,
      'page_size_bytes': _pageSizeBytes,
      'page_count': pageCount,
      'schema_version': _schemaVersion,
      'sqlite_version': _sqliteVersion,
      'journal_mode': _journalMode,
      'table_stats': tableStats,
    });
  }

  Map<String, dynamic> browseDbTable(Map<String, dynamic> params) {
    final table = params['table'];
    if (table == null) {
      return err(400, 'MissingParameter', "Missing required parameter 'table'");
    }
    if (table is! String || table.isEmpty || _hasControlChars(table)) {
      return err(400, 'InvalidValue', "Invalid 'table' parameter");
    }
    final allowed = MockLyraSeed.allowedTables.any(
      (spec) => spec['table_name'] == table,
    );
    if (!allowed) {
      return err(
        400,
        'InvalidValue',
        "Table '$table' is not in the allowed schema whitelist",
      );
    }

    final pageErr = _validatePagination(
      params,
      defaultLimit: 50,
      maxLimit: maxBrowseLimit,
    );
    if (pageErr != null) return pageErr;
    final p = _extractPagination(params, defaultLimit: 50);

    final projected = _projectTable(table);
    final tableTotal = projected.rows.length;
    var filtered = projected.rows;
    if (p.search != null) {
      final q = p.search!.toLowerCase();
      filtered = projected.rows.where((row) {
        return row.values.any(
          (v) => v != null && v.toString().toLowerCase().contains(q),
        );
      }).toList();
    }

    final total = filtered.length;
    final start = p.offset.clamp(0, total);
    final end = math.min(start + p.limit, total);
    final pageRows = start < end
        ? filtered.sublist(start, end).map(_cloneMap).toList()
        : <Map<String, dynamic>>[];

    return ok({
      'table': table,
      'columns': projected.columns,
      'rows': pageRows,
      'total': total,
      'table_total': tableTotal,
      'offset': p.offset,
      'limit': p.limit,
    });
  }

  Map<String, dynamic> checkpointDb() {
    final frames = _walUncommittedPages;
    _walUncommittedPages = 0;
    _walSizeBytes = 0;
    return ok({
      'busy': false,
      'log_frames': frames,
      'checkpointed_frames': frames,
      'remaining_frames': 0,
      'wal_size_bytes': _walSizeBytes,
    });
  }

  Map<String, dynamic> vacuumDb() {
    final before = _databaseSizeBytes + _walSizeBytes;
    final reclaimed = math.min(_reclaimableSizeBytes, _databaseSizeBytes);
    _databaseSizeBytes = math.max(
      _pageSizeBytes,
      _databaseSizeBytes - reclaimed,
    );
    _reclaimableSizeBytes = 0;
    _walSizeBytes = 0;
    _walUncommittedPages = 0;
    final after = _databaseSizeBytes;
    return ok({
      'size_before_bytes': before,
      'size_after_bytes': after,
      'reclaimed_bytes': math.max(0, before - after),
      'checkpoint_busy': false,
    });
  }

  Map<String, dynamic> integrityCheckDb() {
    _integrityStatus = 'OK';
    return ok({'ok': true, 'status': 'OK', 'errors': <String>[]});
  }

  // ---------------------------------------------------------------------------
  // Domain: Audio Resolution, Comparison, Devices, & System Config
  // ---------------------------------------------------------------------------

  ({MockResolvedAudioTarget? target, Map<String, dynamic>? error})
  resolveAudioTargetChecked(Map<String, dynamic> params) {
    const targetKeys = [
      'file_path',
      'file_hash',
      'asset_id',
      'track_id',
      'id',
      'pcm_hash',
      'audio_id',
    ];
    for (final key in targetKeys) {
      final check = _optString(params, key);
      if (check.error != null) {
        return (target: null, error: check.error);
      }
      // Match Core `reject_empty_string_keys` (`router.cpp:1658-1666`).
      if (check.value != null && check.value!.trim().isEmpty) {
        return (
          target: null,
          error: err(
            400,
            'MissingParameter',
            "Parameter '$key' must not be empty",
          ),
        );
      }
    }

    final pinOpt = _optBool(params, 'pin_version');
    if (pinOpt.error != null) {
      return (target: null, error: pinOpt.error);
    }
    final prefFmtOpt = _optString(params, 'preferred_format');
    if (prefFmtOpt.error != null) {
      return (target: null, error: prefFmtOpt.error);
    }
    final fmtOpt = _optString(params, 'format');
    if (fmtOpt.error != null) {
      return (target: null, error: fmtOpt.error);
    }
    final pinVersion = pinOpt.value == true;
    final preferredFormat = (prefFmtOpt.value ?? fmtOpt.value)?.trim();

    final filePath = (params['file_path'] as String?)?.trim();
    final fileHash = ((params['file_hash'] ?? params['asset_id']) as String?)
        ?.trim();
    final trackId = ((params['track_id'] ?? params['id']) as String?)?.trim();
    final pcmHash = ((params['pcm_hash'] ?? params['audio_id']) as String?)
        ?.trim();

    if ((filePath == null || filePath.isEmpty) &&
        (fileHash == null || fileHash.isEmpty) &&
        (trackId == null || trackId.isEmpty) &&
        (pcmHash == null || pcmHash.isEmpty)) {
      return (
        target: null,
        error: err(
          400,
          'MissingParameter',
          "Provide one of 'file_path', 'file_hash', 'track_id', or 'pcm_hash'",
        ),
      );
    }

    // Core precedence (`router.cpp:1676-1688`):
    // file_path -> file_hash/asset_id -> track_id/id -> pcm_hash/audio_id
    if (filePath != null && filePath.isNotEmpty) {
      for (final link in _audioAssets) {
        if (filePath.contains(link['file_hash']!)) {
          final audio = _findAudio(link['pcm_hash']!);
          if (audio != null) {
            return (
              target: MockResolvedAudioTarget(
                filePath: filePath,
                durationSeconds: ((audio['duration'] as num?) ?? 180.0)
                    .toDouble(),
                pcmHash: audio['pcm_hash'] as String,
              ),
              error: null,
            );
          }
        }
      }
      return (
        target: MockResolvedAudioTarget(
          filePath: filePath,
          durationSeconds: 180.0,
        ),
        error: null,
      );
    }

    if (fileHash != null && fileHash.isNotEmpty) {
      final asset = _findAsset(fileHash);
      if (asset == null) {
        return (
          target: null,
          error: err(404, 'AssetNotFound', 'Asset not found: $fileHash'),
        );
      }
      final link = _audioAssets
          .where((l) => l['file_hash'] == fileHash)
          .firstOrNull;
      final audio = link != null ? _findAudio(link['pcm_hash']!) : null;
      final mime = (asset['mime_type'] as String?) ?? 'audio/flac';
      return (
        target: MockResolvedAudioTarget(
          filePath: MockLyraSeed.buildCasObjectPath(fileHash, mime),
          durationSeconds: ((audio?['duration'] as num?) ?? 180.0).toDouble(),
          pcmHash: audio?['pcm_hash'] as String?,
        ),
        error: null,
      );
    }

    if (trackId != null && trackId.isNotEmpty) {
      final track = _findById(_tracks, trackId);
      if (track == null) {
        return (
          target: null,
          error: err(404, 'TrackNotFound', 'Track not found: $trackId'),
        );
      }
      final trackPcm = (track['pcm_hash'] as String?) ?? '';
      if (_findAudio(trackPcm) == null) {
        return (
          target: null,
          error: err(404, 'AudioNotFound', 'Audio not found: $trackPcm'),
        );
      }
      final selectedPcm =
          _selectTrackPlaybackPcm(
            trackPcm,
            pinVersion: pinVersion,
            preferredFormat: preferredFormat,
          ) ??
          trackPcm;
      final resolved = _resolveTargetByPcmHash(
        selectedPcm,
        fallbackDurationSec:
            ((track['duration'] as num?)?.toDouble() ?? 180000.0) / 1000.0,
      );
      if (resolved == null) {
        return (
          target: null,
          error: err(404, 'AudioNotFound', 'Audio not found: $selectedPcm'),
        );
      }
      return (target: resolved, error: null);
    }

    final resolved = _resolveTargetByPcmHash(pcmHash!);
    if (resolved == null) {
      return (
        target: null,
        error: err(404, 'AudioNotFound', 'Audio not found: $pcmHash'),
      );
    }
    return (target: resolved, error: null);
  }

  static ({String format, bool isLossless, int rank}) _mockContainerInfo(
    String mime,
  ) {
    final lower = mime.toLowerCase();
    if (lower.contains('wav') || lower.contains('wave')) {
      return (format: 'wav', isLossless: true, rank: 60);
    }
    if (lower.contains('aiff') || lower.contains('aif')) {
      return (format: 'aiff', isLossless: true, rank: 50);
    }
    if (lower.contains('flac')) {
      return (format: 'flac', isLossless: true, rank: 40);
    }
    if (lower.contains('alac')) {
      return (format: 'alac', isLossless: true, rank: 35);
    }
    if (lower.contains('dff') || lower.contains('dsdiff')) {
      return (format: 'dff', isLossless: true, rank: 30);
    }
    if (lower.contains('dsf')) {
      return (format: 'dsf', isLossless: true, rank: 30);
    }
    if (lower.contains('dsd')) {
      return (format: 'dsd', isLossless: true, rank: 30);
    }
    if (lower.contains('opus')) {
      return (format: 'opus', isLossless: false, rank: 20);
    }
    if (lower.contains('aac') ||
        lower.contains('m4a') ||
        lower.contains('mp4')) {
      return (format: 'm4a', isLossless: false, rank: 15);
    }
    if (lower.contains('ogg') || lower.contains('vorbis')) {
      return (format: 'ogg', isLossless: false, rank: 12);
    }
    if (lower.contains('mpeg') || lower.contains('mp3')) {
      return (format: 'mp3', isLossless: false, rank: 10);
    }
    return (format: '', isLossless: false, rank: 0);
  }

  Map<String, dynamic>? _selectPreferredAssetMap(
    List<Map<String, dynamic>> assets,
  ) {
    if (assets.isEmpty) return null;
    final sorted = List<Map<String, dynamic>>.from(assets)
      ..sort((a, b) {
        final aInfo = _mockContainerInfo((a['mime_type'] as String?) ?? '');
        final bInfo = _mockContainerInfo((b['mime_type'] as String?) ?? '');
        final rankCmp = bInfo.rank.compareTo(aInfo.rank);
        if (rankCmp != 0) return rankCmp;
        final aSize = (a['file_size'] as num?)?.toInt() ?? 0;
        final bSize = (b['file_size'] as num?)?.toInt() ?? 0;
        final sizeCmp = bSize.compareTo(aSize);
        if (sizeCmp != 0) return sizeCmp;
        return ((a['file_hash'] as String?) ?? '').compareTo(
          (b['file_hash'] as String?) ?? '',
        );
      });
    return sorted.first;
  }

  /// Mirrors Core `PlaybackService::resolve_track`: returns exact [trackPcm]
  /// only when [pinVersion] is `true`; otherwise arbitrates the audio family
  /// using AudioScorer precedence (`score DESC -> isLossless DESC -> fileSize DESC -> pcmHash ASC`).
  String? _selectTrackPlaybackPcm(
    String trackPcm, {
    required bool pinVersion,
    String? preferredFormat,
    bool requireAsset = false,
  }) {
    final anchor = _findAudio(trackPcm);
    if (anchor == null) return null;
    if (pinVersion) {
      if (requireAsset && _assetsForAudio(trackPcm).isEmpty) return null;
      return trackPcm;
    }

    var parentHash = (anchor['parent_hash'] as String?) ?? '';
    if (parentHash.isNotEmpty &&
        parentHash != trackPcm &&
        _findAudio(parentHash) == null) {
      parentHash = '';
    }
    final masterHash = (parentHash.isEmpty || parentHash == trackPcm)
        ? trackPcm
        : parentHash;
    final master = _findAudio(masterHash);
    final family = <Map<String, dynamic>>[
      ?master,
      ..._audios.where(
        (a) => a['pcm_hash'] != masterHash && a['parent_hash'] == masterHash,
      ),
    ];
    if (family.isEmpty) return trackPcm;

    final playable = family
        .where(
          (a) => _assetsForAudio((a['pcm_hash'] as String?) ?? '').isNotEmpty,
        )
        .toList();
    if (playable.isEmpty) {
      return requireAsset ? null : trackPcm;
    }

    final prefNorm = (preferredFormat ?? '').trim().toLowerCase();
    final ranked = playable
        .map((audio) {
          final pcm = (audio['pcm_hash'] as String?) ?? '';
          final bestAsset = _selectPreferredAssetMap(_assetsForAudio(pcm));
          final info = _mockContainerInfo(
            (bestAsset?['mime_type'] as String?) ?? '',
          );
          var score = (audio['quality_score'] as num?)?.toInt() ?? 0;
          if (info.isLossless) score += 500;
          if (prefNorm.isNotEmpty && info.format == prefNorm) score += 1000;
          return (
            pcm: pcm,
            score: score,
            isLossless: info.isLossless ? 1 : 0,
            fileSize: (bestAsset?['file_size'] as num?)?.toInt() ?? 0,
          );
        })
        .toList()
      ..sort((a, b) {
        final sCmp = b.score.compareTo(a.score);
        if (sCmp != 0) return sCmp;
        final lCmp = b.isLossless.compareTo(a.isLossless);
        if (lCmp != 0) return lCmp;
        final fCmp = b.fileSize.compareTo(a.fileSize);
        if (fCmp != 0) return fCmp;
        return a.pcm.compareTo(b.pcm);
      });
    return ranked.first.pcm;
  }

  MockResolvedAudioTarget? _resolveTargetByPcmHash(
    String pcmHash, {
    double fallbackDurationSec = 180.0,
  }) {
    final audio = _findAudio(pcmHash);
    if (audio == null) return null;
    final assets = _assetsForAudio(pcmHash);
    final fileHash = assets.isNotEmpty
        ? assets.first['file_hash'] as String
        : pcmHash;
    final mime = assets.isNotEmpty
        ? ((assets.first['mime_type'] as String?) ?? 'audio/flac')
        : 'audio/flac';
    return MockResolvedAudioTarget(
      filePath: MockLyraSeed.buildCasObjectPath(fileHash, mime),
      durationSeconds:
          ((audio['duration'] as num?)?.toDouble() ?? fallbackDurationSec),
      pcmHash: pcmHash,
    );
  }

  /// Resolves waveform target matching Core `router.cpp:1894-1920` (`track_id`
  /// checked first, rejecting empty target strings fail-fast, and verifying
  /// entity existence in `_tracks` and `_audios`).
  ({String? pcmHash, Map<String, dynamic>? error}) resolveWaveformPcmHash(
    Map<String, dynamic> params,
  ) {
    final trackOpt = _optString(params, 'track_id');
    if (trackOpt.error != null) return (pcmHash: null, error: trackOpt.error);
    final pcmOpt = _optString(params, 'pcm_hash');
    if (pcmOpt.error != null) return (pcmHash: null, error: pcmOpt.error);

    if (trackOpt.value != null && trackOpt.value!.trim().isEmpty) {
      return (
        pcmHash: null,
        error: err(
          400,
          'MissingParameter',
          "Parameter 'track_id' must not be empty",
        ),
      );
    }
    if (pcmOpt.value != null && pcmOpt.value!.trim().isEmpty) {
      return (
        pcmHash: null,
        error: err(
          400,
          'MissingParameter',
          "Parameter 'pcm_hash' must not be empty",
        ),
      );
    }

    final trackId = trackOpt.value?.trim();
    final pcmHash = pcmOpt.value?.trim();
    if (trackId == null && pcmHash == null) {
      return (
        pcmHash: null,
        error: err(
          400,
          'MissingParameter',
          "Provide either 'track_id' or 'pcm_hash'",
        ),
      );
    }

    if (trackId != null) {
      final track = _findById(_tracks, trackId);
      if (track == null) {
        return (
          pcmHash: null,
          error: err(404, 'TrackNotFound', 'Track not found: $trackId'),
        );
      }
      final trackPcm = (track['pcm_hash'] as String?) ?? '';
      if (_findAudio(trackPcm) == null) {
        return (
          pcmHash: null,
          error: err(404, 'AudioNotFound', 'Audio not found: $trackPcm'),
        );
      }
      return (pcmHash: trackPcm, error: null);
    }

    if (_findAudio(pcmHash!) == null) {
      return (
        pcmHash: null,
        error: err(404, 'AudioNotFound', 'Audio not found: $pcmHash'),
      );
    }
    return (pcmHash: pcmHash, error: null);
  }

  Map<String, dynamic> compareAudioVersions(Map<String, dynamic> params) {
    final candidates = <Map<String, dynamic>>[];

    final trackOpt = _optString(params, 'track_id');
    if (trackOpt.error != null) return trackOpt.error!;
    final trackId = trackOpt.value?.trim();
    final pcmHashes = params['pcm_hashes'];

    if (trackId != null && trackId.isNotEmpty) {
      final versionsRes = getAudioVersions({'track_id': trackId});
      if (versionsRes['code'] != 200) return versionsRes;
      candidates.addAll(
        (versionsRes['data'] as List).cast<Map<String, dynamic>>(),
      );
    } else if (pcmHashes != null) {
      if (pcmHashes is! List || pcmHashes.isEmpty) {
        return err(
          400,
          'InvalidValue',
          "Parameter 'pcm_hashes' must be a non-empty array of strings",
        );
      }
      for (final h in pcmHashes) {
        if (h is! String || h.trim().isEmpty) {
          return err(
            400,
            'InvalidValue',
            "All entries in 'pcm_hashes' must be non-empty strings",
          );
        }
        final audio = _findAudio(h.trim());
        if (audio == null) {
          return err(404, 'AudioNotFound', 'Audio not found: $h');
        }
        candidates.add(_hydrateAudio(audio));
      }
    } else {
      return err(
        400,
        'MissingParameter',
        "Provide either 'track_id' or non-empty 'pcm_hashes'",
      );
    }

    final versions = candidates.map((a) {
      final assets =
          (a['assets'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
      final mime = assets.isNotEmpty
          ? ((assets.first['mime_type'] as String?) ?? 'audio/flac')
          : 'audio/flac';
      final format = MockLyraSeed.formatLabelForMime(mime);
      final isLossless = format == 'FLAC' || format == 'WAV' || format == 'DSD';
      final fileSize = assets.isNotEmpty
          ? (assets.first['file_size'] as int? ?? 0)
          : 0;
      return {
        'pcm_hash': a['pcm_hash'],
        'format': format,
        'quality_score': a['quality_score'],
        'is_lossless': isLossless,
        'file_size': fileSize,
        'is_master': ((a['parent_hash'] as String?) ?? '').isEmpty,
      };
    }).toList();

    versions.sort((a, b) {
      final losslessCmp =
          ((b['is_lossless'] as bool) ? 1 : 0) -
          ((a['is_lossless'] as bool) ? 1 : 0);
      if (losslessCmp != 0) return losslessCmp;
      return ((b['quality_score'] as int?) ?? 0).compareTo(
        (a['quality_score'] as int?) ?? 0,
      );
    });

    return ok({
      'recommended_master': versions.isNotEmpty
          ? versions.first['pcm_hash']
          : '',
      'versions': versions,
    });
  }

  bool _isKnownAudioDevice(String deviceId) =>
      _audioDevices.any((d) => d['id'] == deviceId);

  Map<String, dynamic> listAudioDevices() => ok({
    'devices': _cloneListOfMaps(_audioDevices),
    'current_device_id': _audioOutputDeviceId,
  });

  Map<String, dynamic> setAudioOutputDevice(Map<String, dynamic> params) {
    if (!params.containsKey('device_id') || params['device_id'] == null) {
      return err(
        400,
        'MissingParameter',
        "Missing required parameter 'device_id'",
      );
    }
    final raw = params['device_id'];
    if (raw is! String || raw.isEmpty || !_isKnownAudioDevice(raw)) {
      return err(400, 'InvalidValue', "Unknown audio device '$raw'");
    }
    _audioOutputDeviceId = raw;
    _engineConfig = _engineConfig.copyWith(
      audio: _engineConfig.audio.copyWith(outputDeviceId: _audioOutputDeviceId),
    );
    _configUpdatedAt = DateTime.now().toUtc().toIso8601String();
    return ok({
      'device_id': _audioOutputDeviceId,
      'success': true,
    }, message: 'Output device updated successfully.');
  }

  Map<String, dynamic> _buildConfigJson() {
    final json = _engineConfig.toJson();
    final audio = Map<String, dynamic>.from(
      json['audio'] as Map<String, dynamic>,
    );
    audio['volume'] = _audioVolume;
    json['audio'] = audio;
    return json;
  }

  Map<String, dynamic> getSystemConfig() => ok(_buildConfigJson());

  Map<String, dynamic> setSystemConfig(Map<String, dynamic> params) {
    if (params.isEmpty) {
      return err(400, 'InvalidValue', 'No settings provided to update');
    }

    const allowedSections = {'storage', 'database', 'audio', 'ingestion'};
    const readOnlyStorageKeys = {
      'storage_root',
      'database_path',
      'cas_objects_dir',
    };
    const allowedDatabaseKeys = {
      'cache_size_kb',
      'mmap_size_bytes',
      'busy_timeout_ms',
      'wal_autocheckpoint',
    };
    const allowedAudioKeys = {
      'output_device_id',
      'volume',
      'buffer_size_frames',
      'exclusive_mode',
      'volume_mode',
      'resampler_quality',
      'dsd_mode',
    };
    const allowedIngestionKeys = {
      'parallel_threads',
      'detected_cpu_cores',
      'mode',
    };

    int settingCount = 0;
    for (final entry in params.entries) {
      final section = entry.key;
      final value = entry.value;
      if (!allowedSections.contains(section)) {
        return err(400, 'InvalidValue', "Unknown config section '$section'");
      }
      if (value is! Map) {
        return err(
          400,
          'InvalidValue',
          "Config section '$section' must be a JSON object",
        );
      }
      if (value.isEmpty) {
        return err(
          400,
          'InvalidValue',
          "Config section '$section' must not be empty",
        );
      }
      for (final kv in value.entries) {
        final key = kv.key.toString();
        final v = kv.value;
        settingCount += 1;
        if (v == null) {
          return err(
            400,
            'InvalidValue',
            "Config key '$section.$key' cannot be null",
          );
        }
        if (section == 'storage') {
          if (readOnlyStorageKeys.contains(key)) {
            return err(
              400,
              'InvalidValue',
              "Config key 'storage.$key' is read-only",
            );
          }
          return err(400, 'InvalidValue', "Unknown config key 'storage.$key'");
        }
        if (section == 'database') {
          if (!allowedDatabaseKeys.contains(key)) {
            return err(
              400,
              'InvalidValue',
              "Unknown config key 'database.$key'",
            );
          }
          if (v is! int) {
            return err(
              400,
              'InvalidValue',
              "Config key 'database.$key' must be an integer",
            );
          }
          if (key == 'cache_size_kb' && (v < 1024 || v > 4194304)) {
            return err(
              400,
              'OutOfRange',
              'database.cache_size_kb must be 1024..4194304',
            );
          }
          if (key == 'mmap_size_bytes' && (v < 0 || v > 107374182400)) {
            return err(
              400,
              'OutOfRange',
              'database.mmap_size_bytes must be 0..107374182400',
            );
          }
          if (key == 'busy_timeout_ms' && v < 1000) {
            return err(
              400,
              'OutOfRange',
              'database.busy_timeout_ms must be >= 1000',
            );
          }
          if (key == 'wal_autocheckpoint' && v < 10) {
            return err(
              400,
              'OutOfRange',
              'database.wal_autocheckpoint must be >= 10',
            );
          }
        }
        if (section == 'audio') {
          if (!allowedAudioKeys.contains(key)) {
            return err(400, 'InvalidValue', "Unknown config key 'audio.$key'");
          }
          if (key == 'output_device_id') {
            if (v is! String || v.isEmpty || !_isKnownAudioDevice(v)) {
              return err(
                400,
                'InvalidValue',
                "Unknown audio.output_device_id '$v'",
              );
            }
          }
          if (key == 'volume') {
            if (v is! num || !v.isFinite) {
              return err(
                400,
                'InvalidValue',
                'audio.volume must be a finite number',
              );
            }
            if (v < 0.0 || v > 1.0) {
              return err(400, 'OutOfRange', 'audio.volume must be 0.0..1.0');
            }
          }
          if (key == 'exclusive_mode' && v is! bool) {
            return err(
              400,
              'InvalidValue',
              'audio.exclusive_mode must be a boolean',
            );
          }
          if (key == 'volume_mode' &&
              (v is! String || !{'linear', 'log', 'fixed'}.contains(v))) {
            return err(400, 'InvalidValue', "Invalid audio.volume_mode '$v'");
          }
          if (key == 'resampler_quality' &&
              (v is! String ||
                  !{'native', 'sinc_medium', 'soxr_hq'}.contains(v))) {
            return err(
              400,
              'InvalidValue',
              "Invalid audio.resampler_quality '$v'",
            );
          }
          if (key == 'dsd_mode' &&
              (v is! String || !{'dop', 'pcm_transcode'}.contains(v))) {
            return err(400, 'InvalidValue', "Invalid audio.dsd_mode '$v'");
          }
          if (key == 'buffer_size_frames') {
            if (v is! int) {
              return err(
                400,
                'InvalidValue',
                'audio.buffer_size_frames must be an integer',
              );
            }
            if (v < 32 || v > 8192) {
              return err(
                400,
                'OutOfRange',
                'audio.buffer_size_frames must be 32..8192',
              );
            }
          }
        }
        if (section == 'ingestion') {
          if (!allowedIngestionKeys.contains(key)) {
            return err(
              400,
              'InvalidValue',
              "Unknown config key 'ingestion.$key'",
            );
          }
          if (key == 'detected_cpu_cores') {
            return err(
              400,
              'InvalidValue',
              "Config key 'ingestion.detected_cpu_cores' is read-only",
            );
          }
          if (key == 'mode' &&
              (v is! String || !{'fast', 'full'}.contains(v))) {
            return err(400, 'InvalidValue', "Invalid ingestion.mode '$v'");
          }
          if (key == 'parallel_threads') {
            if (v is! int) {
              return err(
                400,
                'InvalidValue',
                'ingestion.parallel_threads must be an integer',
              );
            }
            if (v < 0 || v > 1024) {
              return err(
                400,
                'OutOfRange',
                'ingestion.parallel_threads must be 0..1024',
              );
            }
          }
        }
      }
    }
    if (settingCount == 0) {
      return err(400, 'InvalidValue', 'No settings provided to update');
    }

    final currentJson = _buildConfigJson();
    for (final entry in params.entries) {
      final section = entry.key;
      final patch = entry.value as Map;
      if (currentJson[section] is Map) {
        (currentJson[section] as Map<String, dynamic>).addAll(
          patch.map((k, v) => MapEntry(k.toString(), v)),
        );
      }
    }
    final updatedAudio = currentJson['audio'] as Map<String, dynamic>;
    if (updatedAudio['volume'] is num) {
      _audioVolume = (updatedAudio['volume'] as num).toDouble();
    }
    _engineConfig = EngineConfig.fromJson(currentJson);
    if (_engineConfig.audio.outputDeviceId.isNotEmpty) {
      _audioOutputDeviceId = _engineConfig.audio.outputDeviceId;
    }
    _configUpdatedAt = DateTime.now().toUtc().toIso8601String();

    return ok({
      ..._buildConfigJson(),
      'success': true,
    }, message: 'Engine configuration updated successfully.');
  }

  // ---------------------------------------------------------------------------
  // Deep Clone Helpers
  // ---------------------------------------------------------------------------

  static Map<String, dynamic> _cloneMap(Map<String, dynamic> source) {
    final result = <String, dynamic>{};
    for (final entry in source.entries) {
      result[entry.key] = _cloneValue(entry.value);
    }
    return result;
  }

  static List<Map<String, dynamic>> _cloneListOfMaps(
    List<Map<String, dynamic>> source,
  ) => source.map(_cloneMap).toList();

  static dynamic _cloneValue(dynamic value) {
    if (value is Map<String, dynamic>) {
      return _cloneMap(value);
    }
    if (value is Map) {
      return value.map((k, v) => MapEntry(k.toString(), _cloneValue(v)));
    }
    if (value is List) {
      return value.map(_cloneValue).toList();
    }
    return value;
  }
}
