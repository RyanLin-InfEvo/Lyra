// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ui/core/bridge/lyra_bridge.dart';
import 'package:ui/core/repositories/repositories.dart';
import 'package:ui/features/models/asset.dart';
import 'package:ui/features/models/artist_governance.dart';
import 'package:ui/features/models/audio.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/services/core_music_service.dart';

import 'helpers/native_test_bridge.dart';
import 'helpers/stub_lyra_bridge.dart';

String _hex64(String char) => List.filled(64, char).join();

File _writeTinyPng(Directory dir, String filename) {
  final file = File('${dir.path}/$filename');
  final ihdr = Uint8List.fromList([..._u32be(1), ..._u32be(1), 8, 2, 0, 0, 0]);
  final idat = Uint8List.fromList(zlib.encode([0, 0x1e, 0x3a, 0x8a]));
  final bytes = BytesBuilder()
    ..add([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
    ..add(_pngChunk('IHDR', ihdr))
    ..add(_pngChunk('IDAT', idat))
    ..add(_pngChunk('IEND', Uint8List(0)));
  file.writeAsBytesSync(bytes.toBytes());
  return file;
}

Uint8List _u32be(int v) =>
    (ByteData(4)..setUint32(0, v, Endian.big)).buffer.asUint8List();

Uint8List _pngChunk(String type, Uint8List data) {
  final typeAndData = Uint8List.fromList([...type.codeUnits, ...data]);
  return Uint8List.fromList([
    ..._u32be(data.length),
    ...typeAndData,
    ..._u32be(_crc32(typeAndData)),
  ]);
}

int _crc32(List<int> bytes) {
  var crc = 0xffffffff;
  for (final b in bytes) {
    crc ^= b;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xedb88320 : (crc >> 1);
    }
  }
  return (crc ^ 0xffffffff) & 0xffffffff;
}

Future<void> _attachCover(
  NativeTestBridge native, {
  required String entityType,
  required String entityId,
  required String role,
  required String filename,
}) async {
  final png = _writeTinyPng(native.tempDir, filename);
  final ingestResp = await native.executeCommand('IngestImage', {
    'source_path': png.path,
  });
  final imageHash = (ingestResp['data'] as Map)['image_hash'] as String;
  await native.executeCommand('SetEntityImage', {
    'entity_type': entityType,
    'entity_id': entityId,
    'image_hash': imageHash,
    'role': role,
  });
}

Future<Track> _seedTrack(
  CoreMusicService service, {
  required String title,
  required String pcmHash,
  String? parentHash,
}) async {
  await service.audioRepository.createAudio(
    Audio(
      pcmHash: pcmHash,
      parentHash: parentHash ?? '',
      bitDepth: 24,
      sampleRate: 96000,
      channels: 2,
      qualityScore: 98,
    ),
  );
  return service.trackRepository.createTrack(
    Track(id: '', title: title, pcmHash: pcmHash, durationMs: 320000),
  );
}

void main() {
  group(
    'CoreMusicService with NativeTestBridge',
    () {
      late NativeTestBridge native;
      late CoreMusicService service;

      setUp(() async {
        native = await NativeTestBridge.create();
        service = CoreMusicService(bridge: native.bridge);
      });

      tearDown(() async {
        service.dispose();
        await native.dispose();
      });

      test(
        'lists tracks, works, albums, artists, playlists, tags, and CAS objects',
        () async {
          await service.assetRepository.createAsset(
            Asset(
              fileHash: _hex64('a'),
              mimeType: 'audio/flac',
              assetType: 'audio',
              fileSize: 123456,
              createdAt: DateTime.utc(2026, 1, 1),
            ),
          );
          final t1 = await _seedTrack(
            service,
            title: 'So What',
            pcmHash: _hex64('1'),
          );
          await _seedTrack(
            service,
            title: 'Hotel California',
            pcmHash: _hex64('2'),
          );
          await service.createWork(title: 'Kind of Blue Suite');
          await service.createAlbum(title: 'Kind of Blue');
          await service.createArtist(name: 'Miles Davis');
          final pl = await service.createPlaylist(
            title: 'Jazz Favorites',
            trackIds: [t1.id],
          );
          await service.createTag(name: 'Audiophile', category: 'quality');

          final tracks = await service.getTracks();
          final works = await service.getWorks();
          final albums = await service.getAlbums();
          final artists = await service.getArtists();
          final playlists = await service.getPlaylists();
          final tags = await service.getTags();
          final casObjects = await service.getCasObjects();

          expect(tracks, isNotEmpty);
          expect(works, isNotEmpty);
          expect(albums, isNotEmpty);
          expect(artists, isNotEmpty);
          expect(playlists, isNotEmpty);
          expect(
            playlists.firstWhere((p) => p.id == pl.id).trackIds,
            isNotEmpty,
          );
          expect(tags, isNotEmpty);
          expect(casObjects, isNotEmpty);

          // Search filtering
          final jazzTracks = await service.getTracks(query: 'So What');
          expect(jazzTracks.length, 1);
          expect(jazzTracks.first.title, 'So What');
        },
      );

      test(
        'creates and deletes tags and playlists, and manages playlist tracks',
        () async {
          final t1 = await _seedTrack(
            service,
            title: 'T1',
            pcmHash: _hex64('1'),
          );
          final t2 = await _seedTrack(
            service,
            title: 'T2',
            pcmHash: _hex64('2'),
          );
          final t3 = await _seedTrack(
            service,
            title: 'T3',
            pcmHash: _hex64('3'),
          );
          final t4 = await _seedTrack(
            service,
            title: 'T4',
            pcmHash: _hex64('4'),
          );

          final tag = await service.createTag(
            name: 'TestTag',
            category: 'custom',
          );
          expect(tag.id, isNotEmpty);
          expect(tag.name, 'TestTag');

          await service.deleteTag(tag.id);
          final tagsAfterDelete = await service.getTags();
          expect(tagsAfterDelete.any((t) => t.id == tag.id), isFalse);

          // Pass track IDs in reverse lexicographical UUID order so SQLite's
          // track_id ASC fallback cannot mask missing position persistence.
          final expectedOrder = [t1.id, t2.id, t3.id]
            ..sort((a, b) => b.compareTo(a));

          final playlist = await service.createPlaylist(
            title: 'Unit Test Playlist',
            description: 'Created by CoreMusicService test',
            trackIds: expectedOrder,
          );
          expect(playlist.id, isNotEmpty);
          expect(playlist.trackIds, equals(expectedOrder));
          final initialOrder = List<String>.from(playlist.trackIds);

          // Reorder using Flutter ReorderableListView pre-removal index semantics:
          // dragging index 0 to the end passes newIndex == trackCount (3).
          await service.reorderPlaylistTracks(playlist.id, 0, 3);
          var updated = (await service.getPlaylists()).firstWhere(
            (p) => p.id == playlist.id,
          );
          expect(updated.trackIds, [
            initialOrder[1],
            initialOrder[2],
            initialOrder[0],
          ]);

          // Add & remove track
          await service.addTrackToPlaylist(playlist.id, t4.id);
          updated = (await service.getPlaylists()).firstWhere(
            (p) => p.id == playlist.id,
          );
          expect(updated.trackIds.contains(t4.id), isTrue);

          await service.removeTrackFromPlaylist(playlist.id, t4.id);
          updated = (await service.getPlaylists()).firstWhere(
            (p) => p.id == playlist.id,
          );
          expect(updated.trackIds.contains(t4.id), isFalse);

          await service.deletePlaylist(playlist.id);
          final playlistsAfterDelete = await service.getPlaylists();
          expect(playlistsAfterDelete.any((p) => p.id == playlist.id), isFalse);
        },
      );

      test(
        'fetches audio versions and switches track active audio via UpdateTrack',
        () async {
          final rootHash = _hex64('a');
          final altHash = _hex64('b');
          final track = await _seedTrack(
            service,
            title: 'Versioned Track',
            pcmHash: rootHash,
          );
          await service.audioRepository.createAudio(
            Audio(
              pcmHash: altHash,
              parentHash: rootHash,
              bitDepth: 16,
              sampleRate: 44100,
              channels: 2,
              qualityScore: 80,
            ),
          );

          final versions = await service.getAudioVersions(track.pcmHash);
          expect(versions.length, greaterThanOrEqualTo(2));

          final alternate = versions.firstWhere(
            (a) => a.pcmHash != track.pcmHash,
          );
          await service.switchTrackAudio(track.id, alternate.pcmHash);

          final refreshed = (await service.getTracks()).firstWhere(
            (t) => t.id == track.id,
          );
          expect(refreshed.pcmHash, alternate.pcmHash);
        },
      );

      test(
        'fetches lyrics via TextRepository and parses LRC via LyricsData.fromLrc',
        () async {
          final track = await _seedTrack(
            service,
            title: 'Lyric Track',
            pcmHash: _hex64('c'),
          );
          await service.textRepository.saveText(
            entityId: track.id,
            role: 'lyrics',
            content: '[00:01.00]First line\n[00:05.50]Second line',
            format: 'lrc',
            language: 'en',
          );

          final lyrics = await service.getTrackLyrics(track.id);
          expect(lyrics, isNotNull);
          expect(lyrics!.isSynced, isTrue);
          expect(lyrics.lines, isNotEmpty);

          // Missing track / missing lyrics returns null without throwing
          final missing = await service.getTrackLyrics(
            '00000000-0000-4000-8000-000000000099',
          );
          expect(missing, isNull);
        },
      );

      test('resolves track, album, artist, and playlist cover paths', () async {
        final track = await _seedTrack(
          service,
          title: 'Covered Track',
          pcmHash: _hex64('d'),
        );
        final album = await service.createAlbum(title: 'Covered Album');
        final artist = await service.createArtist(name: 'Covered Artist');
        final playlist = await service.createPlaylist(
          title: 'Covered Playlist',
        );

        await _attachCover(
          native,
          entityType: 'album',
          entityId: album.id,
          role: 'front',
          filename: 'alb.png',
        );
        await _attachCover(
          native,
          entityType: 'track',
          entityId: track.id,
          role: 'front',
          filename: 'trk.png',
        );
        await _attachCover(
          native,
          entityType: 'artist',
          entityId: artist.id,
          role: 'artist_avatar',
          filename: 'art.png',
        );
        await _attachCover(
          native,
          entityType: 'playlist',
          entityId: playlist.id,
          role: 'front',
          filename: 'pl.png',
        );

        final albumCover = await service.getAlbumCover(album.id);
        expect(albumCover, isNotNull);
        expect(albumCover!.filePath, isNotNull);
        expect(albumCover.filePath, isNotEmpty);

        final trackCover = await service.getTrackCover(track.id);
        expect(trackCover, isNotNull);
        expect(trackCover!.filePath, isNotEmpty);

        final artistCover = await service.getArtistCover(artist.id);
        expect(artistCover, isNotNull);
        expect(artistCover!.filePath, isNotEmpty);

        final playlistCover = await service.getPlaylistCover(playlist.id);
        expect(playlistCover, isNotNull);
        expect(playlistCover!.filePath, isNotEmpty);
      });

      test(
        'resolves relational album/artist tracks and artist albums',
        () async {
          final track = await _seedTrack(
            service,
            title: 'Relational Track',
            pcmHash: _hex64('e'),
          );
          final album = await service.createAlbum(title: 'Relational Album');
          final artist = await service.createArtist(name: 'Relational Artist');
          await service.trackRepository.addTrackAlbum(track.id, album.id);
          await service.setTrackArtists(track.id, [
            TrackArtistInput(artistId: artist.id, role: 'main', position: 0),
          ]);

          final albumTracks = await service.getAlbumTracks(album.id);
          expect(albumTracks, isNotEmpty);

          final artistTracks = await service.getArtistTracks(artist.id);
          expect(artistTracks, isNotEmpty);

          final artistAlbums = await service.getArtistAlbums(artist.id);
          expect(artistAlbums, isNotEmpty);
        },
      );

      test(
        'TextRepository save/get/getEntityTexts/unlink round-trip',
        () async {
          final track = await _seedTrack(
            service,
            title: 'Notes Track',
            pcmHash: _hex64('f'),
          );
          final textRepo = TextRepository(native.bridge);
          final saved = await textRepo.saveText(
            entityId: track.id,
            role: 'liner_notes',
            content: 'Recorded at AIR Studios Montserrat.',
            format: 'txt',
            language: 'en',
          );
          expect(saved.textHash, isNotEmpty);
          expect(saved.role, 'liner_notes');

          final fetched = await textRepo.getText(textHash: saved.textHash);
          expect(fetched.content, 'Recorded at AIR Studios Montserrat.');

          final list = await textRepo.getEntityTexts(
            track.id,
            role: 'liner_notes',
          );
          expect(list.any((t) => t.textHash == saved.textHash), isTrue);

          await textRepo.unlinkText(
            entityId: track.id,
            textHash: saved.textHash,
          );
          final afterUnlink = await textRepo.getEntityTexts(
            track.id,
            role: 'liner_notes',
          );
          expect(afterUnlink.any((t) => t.textHash == saved.textHash), isFalse);
        },
      );

      test(
        'S2-CatalogStorm: queryLibraryTracks returns pre-hydrated projections',
        () async {
          final track = await _seedTrack(
            service,
            title: 'Projected Track',
            pcmHash: _hex64('7'),
          );
          final artist = await service.createArtist(name: 'Projected Artist');
          await service.setTrackArtists(track.id, [
            TrackArtistInput(artistId: artist.id, role: 'main', position: 0),
          ]);

          final page = await service.queryLibraryTracks(limit: 5, offset: 0);
          expect(page.items, isNotEmpty);
          expect(page.totalCount, greaterThanOrEqualTo(page.items.length));
          expect(page.items.first.versionCount, greaterThanOrEqualTo(1));
          expect(page.items.first.artists, isNotEmpty);
        },
      );
    },
    skip: !NativeTestBridge.isAvailable
        ? 'Native liblyra_core library unavailable'
        : false,
  );

  group('CoreMusicService mock-mode payload adaptation (StubLyraBridge)', () {
    late StubLyraBridge bridge;
    late CoreMusicService service;

    setUp(() async {
      bridge = StubLyraBridge(isMockMode: true);
      await bridge.initialize();
      service = CoreMusicService(bridge: bridge);
    });

    tearDown(() async {
      service.dispose();
      await bridge.dispose();
    });

    test(
      'imports track in mock mode through ImportTrack with synthesized path and extraParams',
      () async {
        Map<String, dynamic>? capturedParams;
        final createdTrack = {
          'id': 'trk-imported-1',
          'pcm_hash':
              '111122223333444455556666777788889999aaaabbbbccccddddeeeeffff0000',
          'title': 'Clair de Lune',
          'artist_name': 'Claude Debussy',
          'album_title': 'Suite Bergamasque',
          'format': 'FLAC',
          'sample_rate': 96000,
          'bit_depth': 24,
        };
        bridge.onCommand('ImportTrack', (params) {
          capturedParams = Map<String, dynamic>.from(params);
          return {'code': 200, 'status': 'success', 'data': createdTrack};
        });
        bridge.onCommand(
          'ListTracks',
          (_) => {
            'code': 200,
            'status': 'success',
            'data': {
              'items': [createdTrack],
              'total': 1,
              'offset': 0,
              'limit': 100,
            },
          },
        );

        final imported = await service.importTrack(
          title: 'Clair de Lune',
          artist: 'Claude Debussy',
          album: 'Suite Bergamasque',
          format: 'FLAC',
          sampleRate: 96000,
          bitDepth: 24,
          simulatedHash:
              '111122223333444455556666777788889999aaaabbbbccccddddeeeeffff0000',
        );

        expect(
          capturedParams?['source_path'],
          '/mock/imports/Clair_de_Lune.flac',
        );
        expect(capturedParams?['title'], 'Clair de Lune');
        expect(capturedParams?['artist'], 'Claude Debussy');
        expect(capturedParams?['album'], 'Suite Bergamasque');
        expect(capturedParams?['format'], 'FLAC');
        expect(capturedParams?['sample_rate'], 96000);
        expect(capturedParams?['bit_depth'], 24);
        expect(
          capturedParams?['pcm_hash'],
          '111122223333444455556666777788889999aaaabbbbccccddddeeeeffff0000',
        );

        expect(imported.id, 'trk-imported-1');
        expect(imported.title, 'Clair de Lune');
        expect(imported.artistName, 'Claude Debussy');
        expect(imported.albumTitle, 'Suite Bergamasque');

        final allTracks = await service.getTracks();
        expect(allTracks.any((t) => t.id == imported.id), isTrue);
      },
    );

    test(
      'updateTrack in mock mode strips empty string fields and syncs artist and album unlink under normalized Core contract',
      () async {
        Map<String, dynamic>? capturedUpdate;
        bridge.onCommand('UpdateTrack', (params) {
          capturedUpdate = Map<String, dynamic>.from(params);
          return {
            'code': 200,
            'status': 'success',
            'data': {
              'id': 'trk-001',
              'pcm_hash': 'pcm-existing',
              'title': params['title'],
              'album_title': 'Old Album',
            },
          };
        });
        bridge.onCommand(
          'track.get_artists',
          (_) => {
            'code': 200,
            'status': 'success',
            'data': {
              'track_id': 'trk-001',
              'artists': [
                {
                  'artist_id': 'art-1',
                  'name': 'Eagles',
                  'role': 'main',
                  'position': 0,
                },
              ],
            },
          },
        );
        bridge.onCommand(
          'track.set_artists',
          (_) => {
            'code': 200,
            'status': 'success',
            'data': {'track_id': 'trk-001', 'artists': <dynamic>[]},
          },
        );
        bridge.onCommand(
          'GetAlbumsByTitle',
          (_) => {'code': 200, 'status': 'success', 'data': <dynamic>[]},
        );
        bridge.onCommand(
          'RemoveTrackAlbum',
          (_) => {
            'code': 200,
            'status': 'success',
            'data': <String, dynamic>{},
          },
        );

        const track = Track(
          id: 'trk-001',
          pcmHash: '',
          title: 'Mock Clean Title',
          artistName: null,
          albumTitle: null,
          workId: '',
          isrc: '',
        );

        final updated = await service.updateTrack(track);
        expect(capturedUpdate?.containsKey('pcm_hash'), isFalse);
        expect(capturedUpdate?.containsKey('work_id'), isFalse);
        expect(capturedUpdate?.containsKey('isrc'), isFalse);
        expect(bridge.callsFor('track.set_artists'), hasLength(1));
        expect(bridge.callsFor('RemoveTrackAlbum'), hasLength(1));

        expect(updated.id, 'trk-001');
        expect(updated.title, 'Mock Clean Title');
        expect(updated.pcmHash, isNotEmpty);
        expect(updated.artistName, isNull);
        expect(updated.albumTitle, isNull);
      },
    );
  });

  group('CoreMusicService real-Core contract adaptation', () {
    late StubLyraBridge bridge;
    late CoreMusicService service;

    setUp(() async {
      bridge = StubLyraBridge(isMockMode: false);
      await bridge.initialize();
      service = CoreMusicService(bridge: bridge);
    });

    tearDown(() async {
      service.dispose();
      await bridge.dispose();
    });

    test(
      'importTrack in non-mock mode requires sourcePath and hydrates track_id',
      () async {
        expect(
          () => service.importTrack(title: 'Missing Path'),
          throwsArgumentError,
        );

        Map<String, dynamic>? capturedParams;
        bridge.onCommand('ImportTrack', (params) {
          capturedParams = params;
          return {
            'code': 200,
            'status': 'success',
            'data': {
              'track_id': 'trk-001',
              'pcm_hash':
                  '7f83b1657ff1fc53b92dc18148a1d65dfc2d4b1fa3d677284addd200126d9069',
              'title': 'Hotel California (Live on MTV 1994)',
              'imported_texts': <dynamic>[],
            },
          };
        });
        bridge.onCommand(
          'GetTrack',
          (_) => {
            'code': 200,
            'status': 'success',
            'data': {
              'id': 'trk-001',
              'pcm_hash':
                  '7f83b1657ff1fc53b92dc18148a1d65dfc2d4b1fa3d677284addd200126d9069',
              'title': 'Hotel California (Live on MTV 1994)',
              'artist_name': 'Eagles',
            },
          },
        );

        final imported = await service.importTrack(
          sourcePath: '/music/hotel_california.flac',
          importEmbeddedLyrics: false,
        );
        expect(capturedParams, {
          'source_path': '/music/hotel_california.flac',
          'import_embedded_lyrics': false,
        });
        expect(imported.id, 'trk-001');
        expect(imported.artistName, 'Eagles');
      },
    );

    test(
      'updateTrack hydrates full Track when Core returns only {id}',
      () async {
        const track = Track(
          id: 'trk-001',
          pcmHash:
              '7f83b1657ff1fc53b92dc18148a1d65dfc2d4b1fa3d677284addd200126d9069',
          title: 'Original Title',
        );
        bridge.onCommand(
          'UpdateTrack',
          (params) => {
            'code': 200,
            'status': 'success',
            'data': {'id': params['id']},
            'message': 'Update Track success.',
          },
        );
        bridge.onCommand(
          'GetTrack',
          (_) => {
            'code': 200,
            'status': 'success',
            'data': {
              'id': track.id,
              'pcm_hash': track.pcmHash,
              'title': 'Updated Title',
            },
          },
        );
        bridge.onCommand(
          'track.get_artists',
          (_) => {
            'code': 200,
            'status': 'success',
            'data': {'track_id': track.id, 'artists': <dynamic>[]},
          },
        );

        final updated = await service.updateTrack(
          track.copyWith(title: 'Updated Title'),
        );
        expect(updated.id, track.id);
        expect(updated.pcmHash, track.pcmHash);
      },
    );

    test('getTracks paginates beyond single 100-item page', () async {
      int calls = 0;
      bridge.onCommand('ListTracks', (params) {
        calls++;
        final offset = params['offset'] as int;
        final limit = params['limit'] as int;
        final count = offset == 0 ? limit : 15;
        final items = List.generate(
          count,
          (i) => {
            'id': 'trk-${offset + i}',
            'pcm_hash': 'hash-${offset + i}',
            'title': 'Track ${offset + i}',
          },
        );
        return {
          'code': 200,
          'status': 'success',
          'data': {
            'items': items,
            'total': 115,
            'offset': offset,
            'limit': limit,
          },
        };
      });

      final tracks = await service.getTracks();
      expect(calls, 2);
      expect(tracks.length, 115);
    });

    test(
      'getTrackLyrics returns null when track has no linked lyrics (Core empty state)',
      () async {
        bridge.onCommand('text.get_entity_texts', (_) {
          return {'code': 200, 'status': 'success', 'data': <dynamic>[]};
        });

        final lyrics = await service.getTrackLyrics('trk-001');
        expect(lyrics, isNull);
      },
    );

    test(
      'propagates bridge errors with exact code and error type on failed RPCs',
      () async {
        bridge.onCommand('DeletePlaylist', (_) {
          return {
            'code': 404,
            'status': 'error',
            'error': {
              'type': 'PlaylistNotFound',
              'message': 'Playlist not found',
            },
          };
        });

        await expectLater(
          () => service.deletePlaylist('missing-pl'),
          throwsA(
            isA<LyraBridgeException>()
                .having((e) => e.code, 'code', equals(404))
                .having(
                  (e) => (e.details?['error'] as Map?)?['type'],
                  'errorType',
                  equals('PlaylistNotFound'),
                ),
          ),
        );
      },
    );

    test(
      'updateTrack omits empty pcm_hash and empty optional string fields for real Core',
      () async {
        Map<String, dynamic>? capturedParams;
        bridge.onCommand('UpdateTrack', (params) {
          capturedParams = Map<String, dynamic>.from(params);
          return {
            'code': 200,
            'status': 'success',
            'data': {'id': params['id']},
            'message': 'Update Track success.',
          };
        });
        bridge.onCommand(
          'GetTrack',
          (_) => {
            'code': 200,
            'status': 'success',
            'data': {
              'id': 'trk-001',
              'pcm_hash': 'pcm-existing',
              'title': 'Clean Title',
            },
          },
        );
        bridge.onCommand(
          'track.get_artists',
          (_) => {
            'code': 200,
            'status': 'success',
            'data': {'track_id': 'trk-001', 'artists': <dynamic>[]},
          },
        );

        const track = Track(
          id: 'trk-001',
          pcmHash: '',
          title: 'Clean Title',
          workId: '',
          recordingLocation: '',
          isrc: '',
          musicbrainzId: '',
          spotifyId: '',
          ytmId: '',
        );

        await service.updateTrack(track);
        expect(capturedParams, isNotNull);
        expect(capturedParams!['id'], 'trk-001');
        expect(capturedParams!['title'], 'Clean Title');
        expect(capturedParams!.containsKey('pcm_hash'), isFalse);
        expect(capturedParams!.containsKey('work_id'), isFalse);
        expect(capturedParams!.containsKey('recording_location'), isFalse);
        expect(capturedParams!.containsKey('isrc'), isFalse);
        expect(capturedParams!.containsKey('musicbrainz_id'), isFalse);
        expect(capturedParams!.containsKey('spotify_id'), isFalse);
        expect(capturedParams!.containsKey('ytm_id'), isFalse);
      },
    );

    test(
      'getImageAsset enriches image metadata via ListImages without db.browse_table',
      () async {
        final listImagesCalls = <Map<String, dynamic>>[];
        bridge.onCommand('GetAsset', (params) {
          return {
            'code': 200,
            'status': 'success',
            'data': {
              'file_hash': params['file_hash'],
              'mime_type': 'image/jpeg',
              'asset_type': 'image',
              'file_size': 102400,
              'created_at': '2026-01-15T00:00:00.000Z',
              'verified': true,
            },
          };
        });
        bridge.onCommand('GetResourcePath', (_) {
          return {
            'code': 200,
            'status': 'success',
            'data': {'path': '/cas/img-hash-999.jpg'},
          };
        });
        bridge.onCommand('ListImages', (params) {
          listImagesCalls.add(Map<String, dynamic>.from(params));
          return {
            'code': 200,
            'status': 'success',
            'data': {
              'items': [
                {
                  'image_hash': 'img-meta-999',
                  'file_hash': 'img-hash-999',
                  'path': '/cas/img-hash-999.jpg',
                  'mime_type': 'image/jpeg',
                  'width': 4000,
                  'height': 4000,
                  'file_size': 102400,
                  'dominant_color': '#223344',
                  'reference_count': 2,
                },
              ],
              'total': 1,
              'offset': 0,
              'limit': 200,
            },
          };
        });
        bridge.onCommand(
          'db.browse_table',
          (_) => {
            'code': 200,
            'status': 'success',
            'data': {'rows': <dynamic>[]},
          },
        );

        final img = await service.getImageAsset('img-hash-999');
        expect(img, isNotNull);
        expect(img!.imageHash, 'img-meta-999');
        expect(img.width, 4000);
        expect(img.height, 4000);
        expect(img.dominantColor, '#223344');
        expect(img.referenceCount, 2);
        expect(img.filePath, '/cas/img-hash-999.jpg');
        expect(listImagesCalls, isNotEmpty);
      },
    );

    test(
      'transient 500 error in getTrackCover does not poison cover cache with null',
      () async {
        int attempts = 0;
        bridge.onCommand('GetTrackCover', (_) {
          attempts++;
          if (attempts == 1) {
            return {
              'code': 500,
              'status': 'error',
              'error': {'type': 'DatabaseError', 'message': 'Database busy'},
            };
          }
          return {
            'code': 200,
            'status': 'success',
            'data': {
              'image_hash': 'img-meta-retry',
              'file_hash': 'img-hash-retry',
              'path': '/cas/retry.jpg',
              'mime_type': 'image/jpeg',
              'width': 1000,
              'height': 1000,
            },
          };
        });

        final first = await service.getTrackCover('trk-001');
        expect(first, isNull);

        final second = await service.getTrackCover('trk-001');
        expect(attempts, 2);
        expect(second, isNotNull);
        expect(second!.filePath, '/cas/retry.jpg');
      },
    );

    test(
      'updateTrack in non-mock mode unlinks album when albumTitle is cleared',
      () async {
        final nonMockBridge = _NonMockTrackAlbumBridge(
          currentAlbumTitle: 'Original Album',
        );
        final nonMockService = CoreMusicService(bridge: nonMockBridge);

        // Prime _coverCache and verify cache hit before updateTrack
        await nonMockService.getTrackCover('trk-core-1');
        await nonMockService.getTrackCover('trk-core-1');
        expect(
          nonMockBridge.commands.where((c) => c == 'GetTrackCover').length,
          1,
        );

        final updated = await nonMockService.updateTrack(
          const Track(
            id: 'trk-core-1',
            pcmHash: 'pcm-core-1',
            title: 'Song A',
            albumTitle: null,
          ),
        );

        expect(nonMockBridge.commands, contains('RemoveTrackAlbum'));
        expect(updated.albumTitle, isNull);
        expect(updated.album, isEmpty);

        // Verify cover cache is evicted on album clear (subsequent getTrackCover hits bridge again)
        await nonMockService.getTrackCover('trk-core-1');
        expect(
          nonMockBridge.commands.where((c) => c == 'GetTrackCover').length,
          2,
        );
      },
    );

    test(
      'updateTrack in non-mock mode re-links album when albumTitle changes',
      () async {
        final nonMockBridge = _NonMockTrackAlbumBridge(
          currentAlbumTitle: 'Original Album',
        );
        final nonMockService = CoreMusicService(bridge: nonMockBridge);

        final updated = await nonMockService.updateTrack(
          const Track(
            id: 'trk-core-1',
            pcmHash: 'pcm-core-1',
            title: 'Song A',
            albumTitle: 'Brand New Album',
            trackNumber: 4,
          ),
        );

        expect(nonMockBridge.commands, contains('CreateAlbum'));
        expect(nonMockBridge.commands, contains('RemoveTrackAlbum'));
        expect(nonMockBridge.commands, contains('AddTrackAlbum'));
        expect(updated.albumTitle, 'Brand New Album');
        expect(updated.trackNumber, 4);
      },
    );

    test(
      'updateTrack in non-mock mode updates Track_Album in place on same-album trackNumber update',
      () async {
        final nonMockBridge =
            _NonMockTrackAlbumBridge(currentAlbumTitle: 'Original Album')
              ..currentTrackNumber = 1
              ..currentDiscNumber = 2
              ..albumsById['alb-orig-1'] = 'Original Album';
        final nonMockService = CoreMusicService(bridge: nonMockBridge);

        final updated = await nonMockService.updateTrack(
          const Track(
            id: 'trk-core-1',
            pcmHash: 'pcm-core-1',
            title: 'Song A',
            albumTitle: 'Original Album',
            trackNumber: 9,
            discNumber: 2,
          ),
        );

        expect(nonMockBridge.commands, contains('UpdateTrackAlbum'));
        expect(nonMockBridge.commands, isNot(contains('RemoveTrackAlbum')));
        expect(nonMockBridge.lastUpdateAlbumParams?['album_id'], 'alb-orig-1');
        expect(nonMockBridge.lastUpdateAlbumParams?['position'], 9);
        expect(nonMockBridge.lastUpdateAlbumParams?['disc_number'], 2);
        expect(updated.albumTitle, 'Original Album');
        expect(updated.trackNumber, 9);
        expect(updated.discNumber, 2);

        // Falls back to AddTrackAlbum when UpdateTrackAlbum reports 404.
        final missingLinkBridge =
            _NonMockTrackAlbumBridge(
                currentAlbumTitle: 'Original Album',
                failUpdateTrackAlbumNotFound: true,
              )
              ..currentTrackNumber = 1
              ..albumsById['alb-orig-1'] = 'Original Album';
        final missingLinkService = CoreMusicService(bridge: missingLinkBridge);
        final linked = await missingLinkService.updateTrack(
          const Track(
            id: 'trk-core-1',
            pcmHash: 'pcm-core-1',
            title: 'Song A',
            albumTitle: 'Original Album',
            trackNumber: 5,
            discNumber: 3,
          ),
        );
        expect(missingLinkBridge.commands, contains('UpdateTrackAlbum'));
        expect(missingLinkBridge.commands, contains('AddTrackAlbum'));
        expect(missingLinkBridge.commands, isNot(contains('RemoveTrackAlbum')));
        expect(linked.trackNumber, 5);
        expect(linked.discNumber, 3);
      },
    );

    test(
      'updateTrack in non-mock mode forwards discNumber on album change and scopes clear-position removal',
      () async {
        final moveBridge = _NonMockTrackAlbumBridge(
          currentAlbumTitle: 'Original Album',
        );
        final moveService = CoreMusicService(bridge: moveBridge);
        final moved = await moveService.updateTrack(
          const Track(
            id: 'trk-core-1',
            pcmHash: 'pcm-core-1',
            title: 'Song A',
            albumTitle: 'Brand New Album',
            trackNumber: 4,
            discNumber: 2,
          ),
        );
        expect(moveBridge.lastAddAlbumParams?['disc_number'], 2);
        expect(moved.discNumber, 2);

        final clearPosBridge =
            _NonMockTrackAlbumBridge(currentAlbumTitle: 'Original Album')
              ..currentTrackNumber = 5
              ..currentDiscNumber = 2
              ..albumsById['alb-orig-1'] = 'Original Album';
        final clearPosService = CoreMusicService(bridge: clearPosBridge);
        final cleared = await clearPosService.updateTrack(
          const Track(
            id: 'trk-core-1',
            pcmHash: 'pcm-core-1',
            title: 'Song A',
            albumTitle: 'Original Album',
            trackNumber: null,
          ),
        );
        expect(clearPosBridge.lastRemoveAlbumParams?['album_id'], 'alb-orig-1');
        expect(clearPosBridge.lastAddAlbumParams?['album_id'], 'alb-orig-1');
        expect(clearPosBridge.lastAddAlbumParams?['disc_number'], 2);
        expect(cleared.trackNumber, isNull);
        expect(cleared.discNumber, 2);

        final skippedBridge =
            _NonMockTrackAlbumBridge(currentAlbumTitle: 'Original Album')
              ..currentTrackNumber = 1
              ..albumsById['alb-orig-1'] = 'Original Album';
        final skippedService = CoreMusicService(bridge: skippedBridge);
        await skippedService.updateTrack(
          const Track(
            id: 'trk-core-1',
            pcmHash: 'pcm-core-1',
            title: 'Song A',
            albumTitle: 'Original Album',
            trackNumber: 8,
            discNumber: 2,
          ),
          syncAlbumRelation: false,
        );
        expect(skippedBridge.commands, isNot(contains('UpdateTrackAlbum')));
        expect(skippedBridge.commands, isNot(contains('RemoveTrackAlbum')));
        expect(skippedBridge.commands, isNot(contains('AddTrackAlbum')));
      },
    );

    test(
      'updateTrack in non-mock mode clears trackNumber on targeted secondary album without touching primary',
      () async {
        // 1. Primary has (1, 1); targeted secondary clear uses alb-secondary only.
        final bridgeWithPrimaryPos =
            _NonMockTrackAlbumBridge(
                currentAlbumTitle: 'Primary Album',
                primaryAlbumId: 'alb-primary',
              )
              ..currentTrackNumber = 1
              ..currentDiscNumber = 1
              ..albumsById['alb-primary'] = 'Primary Album'
              ..albumsById['alb-secondary'] = 'Secondary Box';
        final service1 = CoreMusicService(bridge: bridgeWithPrimaryPos);
        await service1.updateTrack(
          const Track(
            id: 'trk-1',
            pcmHash: 'pcm-core-1',
            title: 'Song A',
            albumTitle: 'Primary Album',
            trackNumber: null,
            discNumber: 2,
          ),
          targetAlbumId: 'alb-secondary',
          previousTrackNumber: 7,
          previousDiscNumber: 2,
        );
        expect(
          bridgeWithPrimaryPos.commands,
          isNot(contains('GetAlbumsByTitle')),
        );
        expect(bridgeWithPrimaryPos.lastRemoveAlbumParams, {
          'track_id': 'trk-1',
          'album_id': 'alb-secondary',
        });
        expect(bridgeWithPrimaryPos.lastAddAlbumParams, {
          'track_id': 'trk-1',
          'album_id': 'alb-secondary',
          'disc_number': 2,
        });
        expect(bridgeWithPrimaryPos.currentTrackNumber, 1);
        expect(bridgeWithPrimaryPos.currentDiscNumber, 1);

        // 2. Primary already has (null, 1); targeted secondary clear still runs with discNumber 2.
        final bridgeWithNullPrimaryPos =
            _NonMockTrackAlbumBridge(
                currentAlbumTitle: 'Primary Album',
                primaryAlbumId: 'alb-primary',
              )
              ..currentTrackNumber = null
              ..currentDiscNumber = 1
              ..albumsById['alb-primary'] = 'Primary Album'
              ..albumsById['alb-secondary'] = 'Secondary Box';
        final service2 = CoreMusicService(bridge: bridgeWithNullPrimaryPos);
        await service2.updateTrack(
          const Track(
            id: 'trk-1',
            pcmHash: 'pcm-core-1',
            title: 'Song A',
            albumTitle: 'Primary Album',
            trackNumber: null,
            discNumber: 2,
          ),
          targetAlbumId: 'alb-secondary',
          previousTrackNumber: 7,
          previousDiscNumber: 2,
        );
        expect(
          bridgeWithNullPrimaryPos.commands,
          isNot(contains('GetAlbumsByTitle')),
        );
        expect(bridgeWithNullPrimaryPos.lastRemoveAlbumParams, {
          'track_id': 'trk-1',
          'album_id': 'alb-secondary',
        });
        expect(bridgeWithNullPrimaryPos.lastAddAlbumParams, {
          'track_id': 'trk-1',
          'album_id': 'alb-secondary',
          'disc_number': 2,
        });
        expect(bridgeWithNullPrimaryPos.currentTrackNumber, isNull);
        expect(bridgeWithNullPrimaryPos.currentDiscNumber, 1);

        // 3. Simultaneous clear (trackNumber: null, discNumber: null) does not inherit saved.discNumber.
        final bridgeClearBoth =
            _NonMockTrackAlbumBridge(
                currentAlbumTitle: 'Primary Album',
                primaryAlbumId: 'alb-primary',
              )
              ..currentTrackNumber = 1
              ..currentDiscNumber = 1
              ..albumsById['alb-primary'] = 'Primary Album'
              ..albumsById['alb-secondary'] = 'Secondary Box';
        final service3 = CoreMusicService(bridge: bridgeClearBoth);
        await service3.updateTrack(
          const Track(
            id: 'trk-1',
            pcmHash: 'pcm-core-1',
            title: 'Song A',
            albumTitle: 'Primary Album',
            trackNumber: null,
            discNumber: null,
          ),
          targetAlbumId: 'alb-secondary',
          previousTrackNumber: 7,
          previousDiscNumber: 2,
        );
        expect(bridgeClearBoth.lastRemoveAlbumParams, {
          'track_id': 'trk-1',
          'album_id': 'alb-secondary',
        });
        expect(
          bridgeClearBoth.lastAddAlbumParams?['album_id'],
          'alb-secondary',
        );
        expect(bridgeClearBoth.lastAddAlbumParams?['position'], isNull);
        expect(bridgeClearBoth.lastAddAlbumParams?['disc_number'], isNull);

        // 4. Failed AddTrackAlbum rolls back to secondary (7, 2), never primary (1, 1).
        final bridgeRollback =
            _NonMockTrackAlbumBridge(
                currentAlbumTitle: 'Primary Album',
                primaryAlbumId: 'alb-primary',
                failFirstAddTrackAlbum: true,
              )
              ..currentTrackNumber = 1
              ..currentDiscNumber = 1
              ..albumsById['alb-primary'] = 'Primary Album'
              ..albumsById['alb-secondary'] = 'Secondary Box';
        final service4 = CoreMusicService(bridge: bridgeRollback);
        await expectLater(
          () => service4.updateTrack(
            const Track(
              id: 'trk-1',
              pcmHash: 'pcm-core-1',
              title: 'Song A',
              albumTitle: 'Primary Album',
              trackNumber: null,
              discNumber: 2,
            ),
            targetAlbumId: 'alb-secondary',
            previousTrackNumber: 7,
            previousDiscNumber: 2,
          ),
          throwsA(
            isA<LyraBridgeException>().having((e) => e.code, 'code', 404),
          ),
        );
        expect(bridgeRollback.commands, isNot(contains('GetAlbumsByTitle')));
        expect(
          bridgeRollback.commands.where((c) => c == 'AddTrackAlbum').length,
          2,
        );
        expect(bridgeRollback.lastAddAlbumParams, {
          'track_id': 'trk-1',
          'album_id': 'alb-secondary',
          'position': 7,
          'disc_number': 2,
        });
        expect(bridgeRollback.currentTrackNumber, 1);
        expect(bridgeRollback.currentDiscNumber, 1);
      },
    );

    test(
      'updateTrack in non-mock mode throws LyraBridgeException when RemoveTrackAlbum or AddTrackAlbum fails',
      () async {
        final failingRemoveBridge = _NonMockTrackAlbumBridge(
          currentAlbumTitle: 'Original Album',
          failRemoveTrackAlbum: true,
        );
        final removeService = CoreMusicService(bridge: failingRemoveBridge);
        await expectLater(
          () => removeService.updateTrack(
            const Track(
              id: 'trk-core-1',
              pcmHash: 'pcm-core-1',
              title: 'Song A',
              albumTitle: null,
            ),
          ),
          throwsA(
            isA<LyraBridgeException>().having((e) => e.code, 'code', 500),
          ),
        );

        final failingAddBridge = _NonMockTrackAlbumBridge(
          currentAlbumTitle: null,
          failAddTrackAlbum: true,
        );
        final addService = CoreMusicService(bridge: failingAddBridge);
        await expectLater(
          () => addService.updateTrack(
            const Track(
              id: 'trk-core-1',
              pcmHash: 'pcm-core-1',
              title: 'Song A',
              albumTitle: 'New Album',
            ),
          ),
          throwsA(
            isA<LyraBridgeException>().having((e) => e.code, 'code', 404),
          ),
        );
      },
    );

    test(
      'P2-4: updateTrack rolls back previous album link when AddTrackAlbum fails after RemoveTrackAlbum',
      () async {
        final rollbackBridge =
            _NonMockTrackAlbumBridge(
                currentAlbumTitle: 'Original Album',
                failFirstAddTrackAlbum: true,
              )
              ..currentTrackNumber = 3
              ..currentDiscNumber = 2
              ..albumsById['alb-orig-1'] = 'Original Album';
        final rollbackService = CoreMusicService(bridge: rollbackBridge);

        await expectLater(
          () => rollbackService.updateTrack(
            const Track(
              id: 'trk-core-1',
              pcmHash: 'pcm-core-1',
              title: 'Song A',
              albumTitle: 'Broken Target Album',
              trackNumber: 7,
              discNumber: 4,
            ),
          ),
          throwsA(
            isA<LyraBridgeException>().having((e) => e.code, 'code', 404),
          ),
        );

        // Verify rollback restored the original album link, track number, and disc number
        expect(
          rollbackBridge.commands.where((c) => c == 'AddTrackAlbum').length,
          equals(2),
        );
        expect(rollbackBridge.currentAlbumTitle, equals('Original Album'));
        expect(rollbackBridge.currentTrackNumber, equals(3));
        expect(rollbackBridge.currentDiscNumber, equals(2));
      },
    );

    test(
      'S2-CatalogStorm: cover cache deduplicates in-flight RPCs, evicts LRU, and supports scoped invalidation',
      () async {
        int trackCoverCalls = 0;
        int tileCalls = 0;
        bridge.onCommand('GetTrackCover', (params) async {
          trackCoverCalls++;
          await Future<void>.delayed(const Duration(milliseconds: 10));
          final tid = params['track_id'];
          return {
            'code': 200,
            'status': 'success',
            'data': {
              'image_hash': 'img-$tid',
              'file_hash': 'file-$tid',
              'path': '/cas/$tid.jpg',
              'mime_type': 'image/jpeg',
            },
          };
        });
        bridge.onCommand('GetCollectionCoverTiles', (params) async {
          tileCalls++;
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return {
            'code': 200,
            'status': 'success',
            'data': {
              'entity_id': params['entity_id'],
              'mode': 'mosaic',
              'tiles': <dynamic>[],
            },
          };
        });
        bridge.onCommand(
          'AddPlaylistTrack',
          (_) => {
            'code': 200,
            'status': 'success',
            'data': <String, dynamic>{},
          },
        );

        // 1. Concurrent requests for the same key share 1 RPC (in-flight dedup)
        final results = await Future.wait([
          service.getTrackCover('trk-001'),
          service.getTrackCover('trk-001'),
          service.getTrackCover('trk-001'),
        ]);
        expect(trackCoverCalls, equals(1));
        expect(results.every((r) => r?.filePath == '/cas/trk-001.jpg'), isTrue);

        final tileResults = await Future.wait([
          service.getCollectionCoverTiles('pl-001'),
          service.getCollectionCoverTiles('pl-001'),
        ]);
        expect(tileCalls, equals(1));
        expect(tileResults.length, equals(2));

        // 2. Scoped invalidation: mutating pl-001 evicts pl-001 tiles, NOT trk-001 cover
        await service.addTrackToPlaylist('pl-001', 'trk-002');
        await service.getTrackCover('trk-001');
        expect(trackCoverCalls, equals(1)); // Still cached!
        await service.getCollectionCoverTiles('pl-001');
        expect(tileCalls, equals(2)); // Re-fetched!

        // 3. LRU eviction: fill cache to capacity (512), touch k-0, insert 1 more ->
        // k-0 survives while the least-recently-used key (k-1) is evicted.
        final lruBridge = StubLyraBridge(isMockMode: false);
        await lruBridge.initialize();
        addTearDown(lruBridge.dispose);
        final fetchedIds = <String>[];
        lruBridge.onCommand('GetTrackCover', (params) {
          final id = params['track_id'] as String;
          fetchedIds.add(id);
          return {
            'code': 200,
            'status': 'success',
            'data': {
              'image_hash': 'img-$id',
              'file_hash': 'file-$id',
              'path': '/cas/$id.jpg',
              'mime_type': 'image/jpeg',
            },
          };
        });
        final lruService = CoreMusicService(bridge: lruBridge);
        addTearDown(lruService.dispose);
        for (int i = 0; i < 512; i++) {
          await lruService.getTrackCover('k-$i');
        }
        fetchedIds.clear();
        // Touch k-0 so it becomes MRU; k-1 is now LRU
        await lruService.getTrackCover('k-0');
        expect(fetchedIds, isEmpty);
        // Insert 513th entry -> evicts k-1, keeps k-0
        await lruService.getTrackCover('k-512');
        fetchedIds.clear();
        await lruService.getTrackCover('k-0');
        expect(fetchedIds, isEmpty); // k-0 survived!
        await lruService.getTrackCover('k-1');
        expect(fetchedIds, equals(['k-1'])); // k-1 was evicted!
      },
    );
  });
}

class _NonMockTrackAlbumBridge extends StubLyraBridge {
  final List<String> commands = [];
  String? currentAlbumTitle;
  int? currentTrackNumber;
  int? currentDiscNumber;
  final bool failRemoveTrackAlbum;
  final bool failAddTrackAlbum;
  final bool failFirstAddTrackAlbum;
  final String? primaryAlbumId;
  final bool failUpdateTrackAlbumNotFound;
  int _addTrackAlbumAttempts = 0;
  final Map<String, String> albumsById = {};
  Map<String, dynamic>? lastAddAlbumParams;
  Map<String, dynamic>? lastUpdateAlbumParams;
  Map<String, dynamic>? lastRemoveAlbumParams;

  _NonMockTrackAlbumBridge({
    this.currentAlbumTitle,
    this.primaryAlbumId,
    this.failRemoveTrackAlbum = false,
    this.failAddTrackAlbum = false,
    this.failFirstAddTrackAlbum = false,
    this.failUpdateTrackAlbumNotFound = false,
  }) : super(isMockMode: false);

  @override
  Future<Map<String, dynamic>> executeCommand(
    String command, [
    Map<String, dynamic>? params,
  ]) async {
    commands.add(command);
    switch (command) {
      case 'UpdateTrack':
        return {
          'code': 200,
          'status': 'success',
          'data': {'id': params?['id'] ?? 'trk-core-1'},
        };
      case 'GetTrack':
        return {
          'code': 200,
          'status': 'success',
          'data': {
            'id': params?['id'] ?? 'trk-core-1',
            'pcm_hash': 'pcm-core-1',
            'title': 'Song A',
            'album_title': currentAlbumTitle,
            'track_number': currentTrackNumber,
            'disc_number': currentDiscNumber,
          },
        };
      case 'track.get_artists':
        return {
          'code': 200,
          'status': 'success',
          'data': {
            'track_id': params?['track_id'] ?? 'trk-core-1',
            'artists': <dynamic>[],
          },
        };
      case 'RemoveTrackAlbum':
        lastRemoveAlbumParams = params == null
            ? null
            : Map<String, dynamic>.from(params);
        if (failRemoveTrackAlbum) {
          return {
            'code': 500,
            'status': 'error',
            'error': {'type': 'DatabaseError', 'message': 'DB locked'},
          };
        }
        final removedAlbumId = params?['album_id'] as String?;
        if (primaryAlbumId == null ||
            removedAlbumId == null ||
            removedAlbumId == primaryAlbumId) {
          currentAlbumTitle = null;
          currentTrackNumber = null;
          currentDiscNumber = null;
        }
        return {'code': 200, 'status': 'success', 'data': {}};
      case 'UpdateTrackAlbum':
        lastUpdateAlbumParams = params == null
            ? null
            : Map<String, dynamic>.from(params);
        if (failUpdateTrackAlbumNotFound) {
          return {
            'code': 404,
            'status': 'error',
            'error': {'type': 'RelationNotFound', 'message': 'Link missing'},
          };
        }
        final updatedAlbumId = params?['album_id'] as String? ?? '';
        currentAlbumTitle = albumsById[updatedAlbumId] ?? currentAlbumTitle;
        if (params != null && params.containsKey('position')) {
          currentTrackNumber = params['position'] as int?;
        }
        if (params != null && params.containsKey('disc_number')) {
          currentDiscNumber = params['disc_number'] as int?;
        }
        return {'code': 200, 'status': 'success', 'data': {}};
      case 'GetAlbum':
        final albumId = params?['id'] as String? ?? '';
        final title = albumsById[albumId];
        if (title == null) {
          return {
            'code': 404,
            'status': 'error',
            'error': {'type': 'AlbumNotFound', 'message': 'Album not found'},
          };
        }
        return {
          'code': 200,
          'status': 'success',
          'data': {'id': albumId, 'title': title},
        };
      case 'GetAlbumsByTitle':
        final title = (params?['title'] as String? ?? '').toLowerCase();
        final matches = albumsById.entries
            .where((e) => e.value.toLowerCase() == title)
            .map((e) => {'id': e.key, 'title': e.value})
            .toList();
        return {'code': 200, 'status': 'success', 'data': matches};
      case 'CreateAlbum':
        final title = params?['title'] as String? ?? '';
        const newId = 'alb-new-1';
        albumsById[newId] = title;
        return {
          'code': 201,
          'status': 'success',
          'data': {'id': newId, 'title': title},
        };
      case 'AddTrackAlbum':
        _addTrackAlbumAttempts++;
        if (failAddTrackAlbum ||
            (failFirstAddTrackAlbum && _addTrackAlbumAttempts == 1)) {
          return {
            'code': 404,
            'status': 'error',
            'error': {'type': 'AlbumNotFound', 'message': 'Album missing'},
          };
        }
        lastAddAlbumParams = params == null
            ? null
            : Map<String, dynamic>.from(params);
        final albumId = params?['album_id'] as String? ?? '';
        if (primaryAlbumId == null || albumId == primaryAlbumId) {
          currentAlbumTitle = albumsById[albumId];
          currentTrackNumber = params?['position'] as int?;
          currentDiscNumber = params?['disc_number'] as int?;
        }
        return {'code': 201, 'status': 'success', 'data': {}};
      case 'GetTrackCover':
        return {
          'code': 200,
          'status': 'success',
          'data': {
            'image_hash': 'img-core-1',
            'file_hash': 'file-core-1',
            'path': '/cas/cover.jpg',
            'mime_type': 'image/jpeg',
            'width': 500,
            'height': 500,
          },
        };
      default:
        return super.executeCommand(command, params);
    }
  }
}
