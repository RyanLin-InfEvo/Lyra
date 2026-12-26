// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import '../../features/cas_pool/models/engine_config.dart';
import 'lyra_bridge.dart';

/// Read-only pure Dart [LyraBridge] serving curated static sample data for
/// Flutter Web (Cloudflare preview) and `--dart-define=LYRA_MOCK=true`.
///
/// Every mutating command fails fast with
/// `LyraBridgeException('Demo mode is read-only', code: 403)`. No state
/// mutations, transactions, or deduplication are simulated.
class DemoLyraBridge implements LyraBridge {
  static const String _storageRoot = '/demo/lyra';
  static const LyraBridgeException _readOnlyError = LyraBridgeException(
    'Demo mode is read-only',
    code: 403,
  );

  static const Set<String> _mutatingCommands = {
    'CreateWork', 'UpdateWork', 'DeleteWork',
    'CreateTrack', 'UpdateTrack', 'track.delete',
    'ProbeTrackMetadata', 'ImportTrack',
    'AddTrackAlbum', 'RemoveTrackAlbum', 'UpdateTrackAlbum',
    'track.set_artists', 'AddTrackArtist', 'UpdateTrackArtist', 'RemoveTrackArtist',
    'CreateArtist', 'UpdateArtist', 'DeleteArtist',
    'artist.add_alias', 'artist.remove_alias', 'artist.preview_merge',
    'artist.merge', 'artist.split',
    'CreateAlbum', 'UpdateAlbum', 'DeleteAlbum',
    'CreatePlaylist', 'UpdatePlaylist', 'DeletePlaylist',
    'AddPlaylistTrack', 'RemovePlaylistTrack', 'ReorderPlaylistTracks',
    'CreateAsset', 'UpdateAsset', 'IngestAsset', 'asset.delete',
    'CreateAudio', 'UpdateAudio', 'audio.delete', 'audio.set_family_root',
    'audio.play', 'audio.pause', 'audio.resume', 'audio.seek', 'audio.stop',
    'audio.set_volume', 'audio.preload_next', 'audio.queue_next',
    'audio.set_output_device',
    'IngestImage', 'SetEntityImage', 'UnlinkEntityImage',
    'tag.create', 'tag.update', 'tag.delete', 'tag.assign', 'tag.remove',
    'source_data.create', 'text.save', 'text.unlink',
    'cas.verify_all', 'cas.prune_orphans', 'cas.clear_waveforms',
    'db.checkpoint', 'db.vacuum', 'db.integrity_check', 'system.set_config',
  };

  static const List<Map<String, dynamic>> _works = [
    {'id': 'wrk-001', 'title': 'So What', 'composer': 'Miles Davis', 'composition_start_year': 1959, 'composition_end_year': 1959, 'composition_date_text': '1959', 'iswc': 'T-070.123.456-7'},
    {'id': 'wrk-002', 'title': 'Hotel California', 'composer': 'Don Felder, Don Henley, Glenn Frey', 'lyricist': 'Don Henley, Glenn Frey', 'composition_start_year': 1976, 'composition_end_year': 1976, 'composition_date_text': '1976', 'iswc': 'T-070.789.012-3'},
    {'id': 'wrk-003', 'title': 'Giorgio by Moroder', 'composer': 'Thomas Bangalter, Guy-Manuel de Homem-Christo, Giorgio Moroder', 'composition_start_year': 2013, 'composition_end_year': 2013, 'composition_date_text': '2013', 'iswc': 'T-070.345.678-9'},
    {'id': 'wrk-004', 'title': 'Time', 'composer': 'David Gilmour, Nick Mason, Roger Waters, Richard Wright', 'lyricist': 'Roger Waters', 'composition_start_year': 1973, 'composition_end_year': 1973, 'composition_date_text': '1973', 'iswc': 'T-070.901.234-5'},
  ];

  static const List<Map<String, dynamic>> _artists = [
    {'id': 'art-001', 'name': 'Miles Davis', 'role': 'Composer / Trumpet'},
    {'id': 'art-002', 'name': 'Eagles', 'role': 'Rock Band'},
    {'id': 'art-003', 'name': 'Daft Punk', 'role': 'Electronic Duo'},
    {'id': 'art-004', 'name': 'Pink Floyd', 'role': 'Progressive Rock'},
  ];

  static const List<Map<String, dynamic>> _albums = [
    {'id': 'alb-001', 'title': 'Kind of Blue', 'artist_name': 'Miles Davis', 'release_year': 1959, 'total_tracks': 5, 'cover_color': '#1E3A8A', 'format': 'FLAC 24/192'},
    {'id': 'alb-002', 'title': 'Hell Freezes Over', 'artist_name': 'Eagles', 'release_year': 1994, 'total_tracks': 15, 'cover_color': '#78350F', 'format': 'FLAC 24/96'},
    {'id': 'alb-003', 'title': 'Random Access Memories', 'artist_name': 'Daft Punk', 'release_year': 2013, 'total_tracks': 13, 'cover_color': '#475569', 'format': 'FLAC 24/88.2'},
    {'id': 'alb-004', 'title': 'The Dark Side of the Moon', 'artist_name': 'Pink Floyd', 'release_year': 1973, 'total_tracks': 10, 'cover_color': '#0F172A', 'format': 'WAV 24/96'},
  ];

  static const List<Map<String, dynamic>> _tracks = [
    {'id': 'trk-001', 'pcm_hash': '7f83b1657ff1fc53b92dc18148a1d65dfc2d4b1fa3d677284addd200126d9069', 'work_id': 'wrk-002', 'album_id': 'alb-002', 'title': 'Hotel California (Live on MTV 1994)', 'recording_year': 1994, 'duration': 432000, 'track_number': 6, 'disc_number': 1, 'genre': 'Classic Rock', 'artist_name': 'Eagles', 'album_title': 'Hell Freezes Over', 'bit_depth': 24, 'sample_rate': 96000, 'channels': 2, 'format': 'FLAC'},
    {'id': 'trk-002', 'pcm_hash': 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855', 'work_id': 'wrk-001', 'album_id': 'alb-001', 'title': 'So What', 'recording_year': 1959, 'duration': 562000, 'track_number': 1, 'disc_number': 1, 'genre': 'Modal Jazz', 'artist_name': 'Miles Davis', 'album_title': 'Kind of Blue', 'bit_depth': 24, 'sample_rate': 192000, 'channels': 2, 'format': 'FLAC'},
    {'id': 'trk-003', 'pcm_hash': 'a591a6d40bf420404a011733cfb7b190d62c65bf0bcda32b57b277d9ad9f146e', 'work_id': 'wrk-003', 'album_id': 'alb-003', 'title': 'Giorgio by Moroder', 'recording_year': 2013, 'duration': 544000, 'track_number': 3, 'disc_number': 1, 'genre': 'Electronic / Disco', 'artist_name': 'Daft Punk', 'album_title': 'Random Access Memories', 'bit_depth': 24, 'sample_rate': 88200, 'channels': 2, 'format': 'FLAC'},
    {'id': 'trk-004', 'pcm_hash': '2c26b46b68ffc68ff99b453c1d30413413422d706483bfa0f98a5e886266e7ae', 'work_id': 'wrk-004', 'album_id': 'alb-004', 'title': 'Time', 'recording_year': 1973, 'duration': 413000, 'track_number': 4, 'disc_number': 1, 'genre': 'Progressive Rock', 'artist_name': 'Pink Floyd', 'album_title': 'The Dark Side of the Moon', 'bit_depth': 24, 'sample_rate': 96000, 'channels': 2, 'format': 'WAV'},
  ];

  static const Map<String, String> _trackArtistIds = {
    'trk-001': 'art-002', 'trk-002': 'art-001',
    'trk-003': 'art-003', 'trk-004': 'art-004',
  };
  static const Map<String, String> _trackAlbumIds = {
    'trk-001': 'alb-002', 'trk-002': 'alb-001',
    'trk-003': 'alb-003', 'trk-004': 'alb-004',
  };
  static const List<Map<String, dynamic>> _playlists = [
    {'id': 'pl-001', 'title': 'Audiophile Reference', 'description': 'High-resolution studio reference samples'},
    {'id': 'pl-002', 'title': 'Late Night Listening', 'description': 'Curated read-only demo rotation'},
  ];
  static const Map<String, List<String>> _playlistTracks = {
    'pl-001': ['trk-001', 'trk-002', 'trk-003'],
    'pl-002': ['trk-002', 'trk-004'],
  };
  static const List<Map<String, dynamic>> _tags = [
    {'id': 'tag-001', 'name': 'Audiophile', 'category': 'quality'},
    {'id': 'tag-002', 'name': 'Hi-Res', 'category': 'quality'},
    {'id': 'tag-003', 'name': 'Reference', 'category': 'collection'},
  ];
  static const List<Map<String, dynamic>> _assets = [
    {'file_hash': '7f83b1657ff1fc53b92dc18148a1d65dfc2d4b1fa3d677284addd200126d9069', 'mime_type': 'audio/flac', 'asset_type': 'audio', 'file_size': 156824912, 'reference_count': 1},
    {'file_hash': 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855', 'mime_type': 'audio/flac', 'asset_type': 'audio', 'file_size': 382910400, 'reference_count': 1},
  ];
  static const List<Map<String, dynamic>> _audios = [
    {'pcm_hash': '7f83b1657ff1fc53b92dc18148a1d65dfc2d4b1fa3d677284addd200126d9069', 'parent_hash': '', 'quality_score': 99, 'bit_depth': 24, 'sample_rate': 96000, 'channels': 2, 'duration': 432.0},
    {'pcm_hash': 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855', 'parent_hash': '', 'quality_score': 98, 'bit_depth': 24, 'sample_rate': 192000, 'channels': 2, 'duration': 562.0},
  ];
  static const List<Map<String, dynamic>> _audioDevices = [
    {'id': 'default', 'name': 'Demo Output (Read-Only)', 'is_default': true, 'min_channels': 2, 'max_channels': 2, 'min_sample_rate': 44100, 'max_sample_rate': 48000},
    {'id': 'demo-dac', 'name': 'Reference USB DAC (Demo)', 'is_default': false, 'min_channels': 2, 'max_channels': 2, 'min_sample_rate': 44100, 'max_sample_rate': 192000},
  ];
  static const List<Map<String, dynamic>> _dbTables = [
    {'table_name': 'Track', 'role': 'Playback Track Records', 'is_junction': false},
    {'table_name': 'Album', 'role': 'Release Collections', 'is_junction': false},
    {'table_name': 'Artist', 'role': 'Creator Entities', 'is_junction': false},
    {'table_name': 'Work', 'role': 'Musical Compositions', 'is_junction': false},
    {'table_name': 'Playlist', 'role': 'User Collections', 'is_junction': false},
    {'table_name': 'Tag', 'role': 'Classification Tags', 'is_junction': false},
    {'table_name': 'Asset', 'role': 'Physical CAS Blobs', 'is_junction': false},
    {'table_name': 'Audio', 'role': 'Decoded Audio Entities', 'is_junction': false},
  ];

  bool _initialized = false;
  bool _disposed = false;
  final StreamController<Map<String, dynamic>> _eventController =
      StreamController<Map<String, dynamic>>.broadcast();

  @override
  bool get isMockMode => true;

  @override
  bool get isInitialized => _initialized && !_disposed;

  /// Whether this bridge instance has been disposed.
  bool get isDisposed => _disposed;

  @override
  Stream<Map<String, dynamic>> get events => _eventController.stream;

  @override
  Future<void> initialize({
    String? storageRoot,
    String? dynamicLibraryPath,
  }) async {
    if (_disposed) {
      throw const LyraBridgeException('Cannot initialize a disposed bridge.');
    }
    _initialized = true;
  }

  @override
  Future<Map<String, dynamic>> executeCommand(
    String action, [
    Map<String, dynamic>? params,
  ]) => rawDispatch({'command': action, 'params': params ?? <String, dynamic>{}});

  @override
  Future<Map<String, dynamic>> listAudioDevices() =>
      executeCommand('audio.list_devices');

  @override
  Future<Map<String, dynamic>> setAudioOutputDevice(String deviceId) =>
      executeCommand('audio.set_output_device', {'device_id': deviceId});

  @override
  Future<Map<String, dynamic>> rawDispatch(
    Map<dynamic, dynamic> requestPayload,
  ) async {
    if (_disposed) {
      throw const LyraBridgeException('Bridge has been disposed.');
    }
    if (!_initialized) {
      await initialize();
    }

    final command =
        requestPayload['command']?.toString() ??
        requestPayload['action']?.toString() ??
        '';
    final rawParams = requestPayload['params'];
    final params = rawParams is Map
        ? rawParams.map((k, v) => MapEntry(k.toString(), v))
        : <String, dynamic>{};

    await Future<void>.microtask(() {});
    if (_disposed) {
      throw const LyraBridgeException(
        'Bridge disposed while request was pending.',
      );
    }

    if (_mutatingCommands.contains(command)) {
      throw _readOnlyError;
    }

    return _handleReadCommand(command, params);
  }

  Map<String, dynamic> _handleReadCommand(
    String command,
    Map<String, dynamic> params,
  ) {
    final id = (params['id'] ?? params['track_id'] ?? params['album_id'] ??
            params['artist_id'] ?? params['playlist_id'] ?? '')
        .toString();

    switch (command) {
      case 'ListWorks':
        return _ok(_page(_works, params, const ['title', 'composer', 'iswc']));
      case 'GetWork':
        return _findByKey(_works, 'id', id, 'Work');
      case 'GetWorksByTitle':
        return _ok(_filterContains(_works, 'title', params['title']));
      case 'ListTracks':
        return _ok(_page(_tracks, params, const ['title', 'artist_name', 'album_title']));
      case 'library.query_tracks':
        final filtered = _filterLibraryTracks(params);
        return _ok(_page(filtered, params, const ['title', 'artist_name', 'album_title']));
      case 'GetTrack':
        return _findByKey(_tracks, 'id', id, 'Track');
      case 'GetTracksByTitle':
        return _ok(_filterContains(_tracks, 'title', params['title']));
      case 'track.get_by_pcm_hash':
        final pcm = (params['pcm_hash'] ?? '').toString();
        return _ok({'tracks': _tracks.where((t) => t['pcm_hash'] == pcm).map(_copy).toList()});
      case 'ListArtists':
        return _ok(_page(_artists, params, const ['name', 'role']));
      case 'GetArtist':
        return _findByKey(_artists, 'id', id, 'Artist');
      case 'GetArtistsByName':
        return _ok(_filterContains(_artists, 'name', params['name']));
      case 'GetArtistTracks':
        return _ok(_tracks.where((t) => _trackArtistIds[t['id']] == id).map(_copy).toList());
      case 'GetArtistAlbums':
        final albumIds = _tracks
            .where((t) => _trackArtistIds[t['id']] == id)
            .map((t) => _trackAlbumIds[t['id']])
            .toSet();
        return _ok(_albums.where((a) => albumIds.contains(a['id'])).map(_copy).toList());
      case 'track.get_artists':
        final artistId = _trackArtistIds[id];
        final artist = _artists.where((a) => a['id'] == artistId).firstOrNull;
        return _ok({
          'track_id': id,
          'artists': artist == null
              ? const <Map<String, dynamic>>[]
              : [{'artist_id': artist['id'], 'name': artist['name'], 'role': 'main', 'position': 0}],
        });
      case 'artist.list_aliases':
        return _ok({'aliases': const <Map<String, dynamic>>[]});
      case 'artist.resolve_name':
        final q = (params['name'] ?? '').toString().trim().toLowerCase();
        final matches = _artists
            .where((a) => (a['name'] as String).toLowerCase() == q)
            .map((a) => {'artist_id': a['id'], 'name': a['name'], 'matched_via': 'canonical'})
            .toList();
        return _ok({'matches': matches});
      case 'ListAlbums':
        return _ok(_page(_albums, params, const ['title', 'artist_name']));
      case 'GetAlbum':
        return _findByKey(_albums, 'id', id, 'Album');
      case 'GetAlbumsByTitle':
        return _ok(_filterContains(_albums, 'title', params['title']));
      case 'GetAlbumTracks':
        return _ok(_tracks.where((t) => _trackAlbumIds[t['id']] == id).map(_copy).toList());
      case 'ListPlaylists':
        return _ok(_page(_playlists, params, const ['title', 'description']));
      case 'GetPlaylist':
        return _findByKey(_playlists, 'id', id, 'Playlist');
      case 'GetPlaylistsByTitle':
        return _ok(_filterContains(_playlists, 'title', params['title']));
      case 'GetPlaylistTracks':
        return _ok(List<String>.from(_playlistTracks[id] ?? const <String>[]));
      case 'ListAssets':
        return _ok(_page(_assets, params, const ['file_hash', 'asset_type']));
      case 'GetAsset':
        return _findByKey(_assets, 'file_hash', (params['file_hash'] ?? '').toString(), 'Asset');
      case 'GetResourcePath':
      case 'GetAlbumCover':
      case 'GetTrackCover':
      case 'GetArtistCover':
      case 'GetPlaylistCover':
      case 'GetTagCover':
      case 'GetWorkCover':
      case 'source_data.get_by_asset':
      case 'text.get':
        return _err(404, 'NotFound', 'Resource not available in demo mode');
      case 'ListAudio':
        return _ok(_page(_audios, params, const ['pcm_hash']));
      case 'GetAudio':
        return _findByKey(_audios, 'pcm_hash', (params['pcm_hash'] ?? '').toString(), 'Audio');
      case 'GetAudioVersions':
        final trackId = (params['track_id'] ?? '').toString();
        final pcm = (params['pcm_hash'] ??
                _tracks.where((t) => t['id'] == trackId).firstOrNull?['pcm_hash'] ??
                '')
            .toString();
        return _ok(_audios.where((a) => pcm.isNotEmpty && a['pcm_hash'] == pcm).map(_copy).toList());
      case 'ListImages':
        return _ok(_page(const [], params, const []));
      case 'GetCollectionCoverTiles':
        return _ok({
          'entity_id': (params['entity_id'] ?? '').toString(),
          'entity_type': '',
          'mode': 'empty',
          'primary': null,
          'tiles': const <Map<String, dynamic>>[],
        });
      case 'GetEntityImages':
      case 'text.get_entity_texts':
      case 'tag.get_entity_tags':
      case 'tag.get_entities':
        return _ok(const <Map<String, dynamic>>[]);
      case 'tag.list':
        return _ok(_page(_tags, params, const ['name', 'category']));
      case 'cas.stats':
        return _ok({
          'total_objects': _assets.length,
          'total_bytes': 539735312,
          'audio_bytes': 539735312,
          'image_bytes': 0,
          'text_bytes': 0,
          'other_bytes': 0,
          'disk_objects': _assets.length,
          'disk_bytes': 539735312,
          'has_disk_mismatch': false,
          'waveform_cache_bytes': 0,
          'database_bytes': 409600,
          'orphaned_count': 0,
          'orphaned_bytes': 0,
        });
      case 'db.stats':
        return _ok({
          'database_path': '$_storageRoot/lyra.db',
          'database_size_bytes': 409600,
          'wal_size_bytes': 0,
          'wal_uncommitted_pages': 0,
          'reclaimable_size_bytes': 0,
          'integrity_status': 'Demo (Read-Only)',
          'page_size_bytes': 4096,
          'page_count': 100,
          'schema_version': 3,
          'sqlite_version': 'demo',
          'journal_mode': 'WAL',
          'table_stats': _dbTables
              .map((t) => {...t, 'record_count': _rowsForTable(t['table_name'] as String).length, 'details': null})
              .toList(),
        });
      case 'db.browse_table':
        final table = (params['table'] ?? '').toString();
        final rows = _rowsForTable(table);
        final columns = rows.isEmpty ? const <String>[] : rows.first.keys.toList();
        final paged = _page(rows, params, columns);
        return _ok({
          'table': table,
          'columns': columns,
          'rows': paged['items'],
          'total': paged['total_count'],
          'table_total': rows.length,
          'offset': paged['offset'],
          'limit': paged['limit'],
        });
      case 'audio.get_state':
        return _ok({
          'state': 'STOPPED',
          'file_path': '',
          'next_file_path': '',
          'device_id': 'default',
          'position': 0.0,
          'duration': 0.0,
          'volume': 1.0,
          'buffer_size_frames': 512,
          'exclusive_mode': false,
          'exclusive_mode_active': false,
        });
      case 'audio.list_devices':
        return _ok({'devices': _audioDevices.map(_copy).toList(), 'current_device_id': 'default'});
      case 'audio.get_waveform':
        final rawPts = params['points'];
        final count = rawPts is int ? rawPts.clamp(30, 1200) : 60;
        final peaks = List<List<double>>.generate(count, (i) {
          final v = 0.25 + 0.55 * (0.5 + 0.5 * math.sin(i * 0.35));
          return [-v, v];
        });
        final rms = List<double>.generate(count, (i) => peaks[i][1] * 0.65);
        return _ok({'pcm_hash': (params['pcm_hash'] ?? '').toString(), 'points': count, 'peaks': peaks, 'rms': rms});
      case 'system.get_config':
        return _ok(EngineConfig.defaults(storageRoot: _storageRoot).toJson());
      default:
        throw LyraBridgeException('Command not available in demo mode: $command', code: 404);
    }
  }

  List<Map<String, dynamic>> _filterLibraryTracks(Map<String, dynamic> params) {
    final tagId = (params['tag_id'] ?? '').toString();
    if (tagId.isNotEmpty) return const [];
    final artistId = (params['artist_id'] ?? '').toString();
    final albumId = (params['album_id'] ?? '').toString();
    final workId = (params['work_id'] ?? '').toString();
    final playlistId = (params['playlist_id'] ?? '').toString();
    final playlistIds = playlistId.isEmpty ? null : (_playlistTracks[playlistId] ?? const []).toSet();
    return _tracks.where((t) {
      if (artistId.isNotEmpty && _trackArtistIds[t['id']] != artistId) return false;
      if (albumId.isNotEmpty && t['album_id'] != albumId) return false;
      if (workId.isNotEmpty && t['work_id'] != workId) return false;
      if (playlistIds != null && !playlistIds.contains(t['id'])) return false;
      return true;
    }).toList();
  }

  List<Map<String, dynamic>> _rowsForTable(String table) => switch (table) {
    'Track' => _tracks, 'Album' => _albums, 'Artist' => _artists,
    'Work' => _works, 'Playlist' => _playlists, 'Tag' => _tags,
    'Asset' => _assets, 'Audio' => _audios, _ => const [],
  };

  Map<String, dynamic> _ok(Object? data) => {'code': 200, 'status': 'success', 'data': data};
  Map<String, dynamic> _err(int code, String type, String message) =>
      {'code': code, 'status': 'error', 'error': {'type': type, 'message': message}};
  Map<String, dynamic> _copy(Map<String, dynamic> m) => Map<String, dynamic>.from(m);

  Map<String, dynamic> _findByKey(List<Map<String, dynamic>> list, String key, String value, String label) {
    final hit = list.where((e) => e[key] == value).firstOrNull;
    return hit == null ? _err(404, '${label}NotFound', '$label not found: $value') : _ok(_copy(hit));
  }

  List<Map<String, dynamic>> _filterContains(List<Map<String, dynamic>> list, String key, Object? rawQuery) {
    final q = (rawQuery ?? '').toString().toLowerCase();
    return list.where((e) => (e[key]?.toString() ?? '').toLowerCase().contains(q)).map(_copy).toList();
  }

  Map<String, dynamic> _page(List<Map<String, dynamic>> list, Map<String, dynamic> params, List<String> searchKeys) {
    final search = (params['search'] ?? '').toString().trim().toLowerCase();
    final filtered = search.isEmpty
        ? list
        : list.where((row) => searchKeys.any((k) => (row[k]?.toString() ?? '').toLowerCase().contains(search))).toList();
    final offset = ((params['offset'] as num?)?.toInt() ?? 0).clamp(0, filtered.length);
    final limit = ((params['limit'] as num?)?.toInt() ?? 50).clamp(1, 1000);
    final end = math.min(offset + limit, filtered.length);
    return {'items': filtered.sublist(offset, end).map(_copy).toList(), 'total_count': filtered.length, 'offset': offset, 'limit': limit};
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _initialized = false;
    if (!_eventController.isClosed) {
      await _eventController.close();
    }
  }
}
