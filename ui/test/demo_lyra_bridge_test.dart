// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:ui/core/bridge/bridge.dart';

void main() {
  group('DemoLyraBridge', () {
    const samplePcmHash =
        '7f83b1657ff1fc53b92dc18148a1d65dfc2d4b1fa3d677284addd200126d9069';

    const allMutatingCommands = <String>[
      'CreateWork',
      'UpdateWork',
      'DeleteWork',
      'CreateTrack',
      'UpdateTrack',
      'track.delete',
      'ProbeTrackMetadata',
      'ImportTrack',
      'AddTrackAlbum',
      'RemoveTrackAlbum',
      'UpdateTrackAlbum',
      'track.set_artists',
      'AddTrackArtist',
      'UpdateTrackArtist',
      'RemoveTrackArtist',
      'CreateArtist',
      'UpdateArtist',
      'DeleteArtist',
      'artist.add_alias',
      'artist.remove_alias',
      'artist.preview_merge',
      'artist.merge',
      'artist.split',
      'CreateAlbum',
      'UpdateAlbum',
      'DeleteAlbum',
      'CreatePlaylist',
      'UpdatePlaylist',
      'DeletePlaylist',
      'AddPlaylistTrack',
      'RemovePlaylistTrack',
      'ReorderPlaylistTracks',
      'CreateAsset',
      'UpdateAsset',
      'IngestAsset',
      'asset.delete',
      'CreateAudio',
      'UpdateAudio',
      'audio.delete',
      'audio.set_family_root',
      'audio.play',
      'audio.pause',
      'audio.resume',
      'audio.seek',
      'audio.stop',
      'audio.set_volume',
      'audio.preload_next',
      'audio.queue_next',
      'audio.set_output_device',
      'IngestImage',
      'SetEntityImage',
      'UnlinkEntityImage',
      'tag.create',
      'tag.update',
      'tag.delete',
      'tag.assign',
      'tag.remove',
      'source_data.create',
      'text.save',
      'text.unlink',
      'cas.verify_all',
      'cas.prune_orphans',
      'cas.clear_waveforms',
      'db.checkpoint',
      'db.vacuum',
      'db.integrity_check',
      'system.set_config',
    ];

    late DemoLyraBridge demo;

    setUp(() async {
      demo = DemoLyraBridge();
      await demo.initialize();
    });

    tearDown(() async {
      await demo.dispose();
    });

    test('supports auto-init and action alias via rawDispatch', () async {
      final fresh = DemoLyraBridge();
      addTearDown(fresh.dispose);

      expect(fresh.isInitialized, isFalse);
      final res = await fresh.rawDispatch({
        'action': 'GetWork',
        'params': {'id': 'wrk-001'},
      });
      expect(fresh.isInitialized, isTrue);
      expect(fresh.isMockMode, isTrue);
      expect(res['code'], equals(200));
      expect((res['data'] as Map)['title'], equals('So What'));
    });

    test('returns defensive copies so caller mutations do not leak', () async {
      final first = await demo.executeCommand('GetTrack', {'id': 'trk-001'});
      (first['data'] as Map<String, dynamic>)['title'] = 'Tampered';

      final second = await demo.executeCommand('GetTrack', {'id': 'trk-001'});
      expect(
        (second['data'] as Map)['title'],
        equals('Hotel California (Live on MTV 1994)'),
      );
    });

    test(
      'serves read lookups, relational queries, and 404 envelopes',
      () async {
        expect(
          (await demo.executeCommand('GetWork', {
            'id': 'wrk-002',
          }))['data']['title'],
          'Hotel California',
        );
        expect(
          (await demo.executeCommand('GetWork', {'id': 'missing'}))['code'],
          404,
        );
        expect(
          (await demo.executeCommand('GetWorksByTitle', {
            'title': 'moroder',
          }))['data'],
          hasLength(1),
        );

        expect(
          (await demo.executeCommand('GetTrack', {
            'id': 'trk-003',
          }))['data']['title'],
          'Giorgio by Moroder',
        );
        expect(
          (await demo.executeCommand('GetTrack', {'id': 'missing'}))['code'],
          404,
        );
        expect(
          (await demo.executeCommand('GetTracksByTitle', {
            'title': 'time',
          }))['data'],
          hasLength(1),
        );

        expect(
          (await demo.executeCommand('GetArtist', {
            'id': 'art-001',
          }))['data']['name'],
          'Miles Davis',
        );
        expect(
          (await demo.executeCommand('GetArtist', {'id': 'missing'}))['code'],
          404,
        );
        expect(
          (await demo.executeCommand('GetArtistsByName', {
            'name': 'pink',
          }))['data'],
          hasLength(1),
        );
        expect(
          ((await demo.executeCommand('GetArtistTracks', {
                    'artist_id': 'art-001',
                  }))['data']
                  as List)
              .single['id'],
          'trk-002',
        );
        expect(
          ((await demo.executeCommand('GetArtistAlbums', {
                    'artist_id': 'art-001',
                  }))['data']
                  as List)
              .single['id'],
          'alb-001',
        );

        final trackArtists = await demo.executeCommand('track.get_artists', {
          'track_id': 'trk-002',
        });
        expect(
          ((trackArtists['data'] as Map)['artists'] as List)
              .single['artist_id'],
          'art-001',
        );
        final missingTrackArtists = await demo.executeCommand(
          'track.get_artists',
          {'track_id': 'missing'},
        );
        expect((missingTrackArtists['data'] as Map)['artists'], isEmpty);

        expect(
          ((await demo.executeCommand('artist.list_aliases', {
                'artist_id': 'art-001',
              }))['data']
              as Map)['aliases'],
          isEmpty,
        );
        final resolved = await demo.executeCommand('artist.resolve_name', {
          'name': '  miles davis  ',
        });
        expect(
          ((resolved['data'] as Map)['matches'] as List).single['artist_id'],
          'art-001',
        );

        expect(
          (await demo.executeCommand('GetAlbum', {
            'id': 'alb-004',
          }))['data']['title'],
          'The Dark Side of the Moon',
        );
        expect(
          (await demo.executeCommand('GetAlbum', {'id': 'missing'}))['code'],
          404,
        );
        expect(
          (await demo.executeCommand('GetAlbumsByTitle', {
            'title': 'blue',
          }))['data'],
          hasLength(1),
        );
        expect(
          ((await demo.executeCommand('GetAlbumTracks', {
                    'album_id': 'alb-002',
                  }))['data']
                  as List)
              .single['id'],
          'trk-001',
        );

        expect(
          (await demo.executeCommand('GetPlaylist', {
            'id': 'pl-001',
          }))['data']['title'],
          'Audiophile Reference',
        );
        expect(
          (await demo.executeCommand('GetPlaylist', {'id': 'missing'}))['code'],
          404,
        );
        expect(
          (await demo.executeCommand('GetPlaylistsByTitle', {
            'title': 'late',
          }))['data'],
          hasLength(1),
        );
        expect(
          (await demo.executeCommand('GetPlaylistTracks', {
            'playlist_id': 'pl-002',
          }))['data'],
          equals(['trk-002', 'trk-004']),
        );
        expect(
          (await demo.executeCommand('GetPlaylistTracks', {
            'playlist_id': 'missing',
          }))['data'],
          isEmpty,
        );

        expect(
          (await demo.executeCommand('ListAssets'))['data']['items'],
          hasLength(2),
        );
        expect(
          (await demo.executeCommand('GetAsset', {
            'file_hash': samplePcmHash,
          }))['code'],
          200,
        );
        expect(
          (await demo.executeCommand('GetAsset', {
            'file_hash': 'missing',
          }))['code'],
          404,
        );
        expect(
          (await demo.executeCommand('ListAudio'))['data']['items'],
          hasLength(2),
        );
        expect(
          (await demo.executeCommand('GetAudio', {
            'pcm_hash': samplePcmHash,
          }))['code'],
          200,
        );
        expect(
          (await demo.executeCommand('GetAudio', {
            'pcm_hash': 'missing',
          }))['code'],
          404,
        );
        expect(
          ((await demo.executeCommand('GetAudioVersions', {
                    'pcm_hash': samplePcmHash,
                  }))['data']
                  as List)
              .single['pcm_hash'],
          samplePcmHash,
        );
        expect(
          (await demo.executeCommand('GetAudioVersions', {
            'track_id': 'missing',
          }))['data'],
          isEmpty,
        );

        expect(
          (await demo.executeCommand('ListImages'))['data']['items'],
          isEmpty,
        );
        expect(
          (await demo.executeCommand('GetCollectionCoverTiles', {
            'entity_id': 'alb-001',
          }))['data']['mode'],
          'empty',
        );
        for (final emptyListCmd in [
          'GetEntityImages',
          'text.get_entity_texts',
          'tag.get_entity_tags',
          'tag.get_entities',
        ]) {
          expect(
            (await demo.executeCommand(emptyListCmd))['data'],
            isEmpty,
            reason: emptyListCmd,
          );
        }

        for (final missingResourceCmd in [
          'GetResourcePath',
          'GetAlbumCover',
          'GetTrackCover',
          'GetArtistCover',
          'GetPlaylistCover',
          'GetTagCover',
          'GetWorkCover',
          'source_data.get_by_asset',
          'text.get',
        ]) {
          final res = await demo.executeCommand(missingResourceCmd, {
            'id': 'trk-001',
          });
          expect(res['code'], 404, reason: missingResourceCmd);
          expect(res['status'], 'error', reason: missingResourceCmd);
        }
      },
    );

    test(
      'supports search, pagination, track filter combinations, db browsing, and waveforms',
      () async {
        final searched = await demo.executeCommand('ListTracks', {
          'search': 'pink floyd',
        });
        expect(
          ((searched['data'] as Map)['items'] as List).single['id'],
          'trk-004',
        );

        final paged = await demo.executeCommand('ListTracks', {
          'offset': 1,
          'limit': 2,
        });
        expect((paged['data'] as Map)['total_count'], 4);
        expect((paged['data'] as Map)['offset'], 1);
        expect((paged['data'] as Map)['limit'], 2);
        expect(
          ((paged['data'] as Map)['items'] as List)
              .map((e) => (e as Map)['id'])
              .toList(),
          equals(['trk-002', 'trk-003']),
        );

        final combinedMatch = await demo
            .executeCommand('library.query_tracks', {
              'artist_id': 'art-004',
              'album_id': 'alb-004',
              'work_id': 'wrk-004',
              'playlist_id': 'pl-002',
            });
        expect(
          ((combinedMatch['data'] as Map)['items'] as List).single['id'],
          'trk-004',
        );

        final combinedMismatch = await demo.executeCommand(
          'library.query_tracks',
          {'artist_id': 'art-001', 'playlist_id': 'missing-playlist'},
        );
        expect((combinedMismatch['data'] as Map)['items'], isEmpty);

        final byTag = await demo.executeCommand('library.query_tracks', {
          'tag_id': 'tag-001',
        });
        expect((byTag['data'] as Map)['items'], isEmpty);

        final browseTrack = await demo.executeCommand('db.browse_table', {
          'table': 'Track',
          'limit': 2,
        });
        final browseData = browseTrack['data'] as Map;
        expect(browseData['table'], 'Track');
        expect(browseData['columns'], contains('pcm_hash'));
        expect(browseData['rows'], hasLength(2));
        expect(browseData['total'], 4);
        expect(browseData['table_total'], 4);
        expect(browseData['offset'], 0);
        expect(browseData['limit'], 2);

        final browseFiltered = await demo.executeCommand('db.browse_table', {
          'table': 'Track',
          'search': 'pink floyd',
        });
        final filteredData = browseFiltered['data'] as Map;
        expect(filteredData['rows'], hasLength(1));
        expect(filteredData['total'], 1);
        expect(filteredData['table_total'], 4);

        final browseUnknown = await demo.executeCommand('db.browse_table', {
          'table': 'NoSuchTable',
        });
        final unknownData = browseUnknown['data'] as Map;
        expect(unknownData['columns'], isEmpty);
        expect(unknownData['rows'], isEmpty);
        expect(unknownData['total'], 0);
        expect(unknownData['table_total'], 0);

        final defaultWave = await demo.executeCommand('audio.get_waveform', {
          'pcm_hash': samplePcmHash,
        });
        expect((defaultWave['data'] as Map)['points'], 60);
        expect((defaultWave['data'] as Map)['peaks'], hasLength(60));
        expect((defaultWave['data'] as Map)['rms'], hasLength(60));

        final lowWave = await demo.executeCommand('audio.get_waveform', {
          'points': 5,
        });
        expect((lowWave['data'] as Map)['points'], 30);

        final highWave = await demo.executeCommand('audio.get_waveform', {
          'points': 9999,
        });
        expect((highWave['data'] as Map)['points'], 1200);
      },
    );

    test('rejects every mutating command with 403 read-only error', () async {
      for (final cmd in allMutatingCommands) {
        await expectLater(
          demo.executeCommand(cmd, const {}),
          throwsA(
            isA<LyraBridgeException>()
                .having((e) => e.code, 'code', equals(403))
                .having((e) => e.message, 'message', 'Demo mode is read-only'),
          ),
          reason: '$cmd must fail fast with 403',
        );
      }

      await expectLater(
        demo.setAudioOutputDevice('demo-dac'),
        throwsA(
          isA<LyraBridgeException>()
              .having((e) => e.code, 'code', equals(403))
              .having((e) => e.message, 'message', 'Demo mode is read-only'),
        ),
      );
    });

    test(
      'rejects unknown commands with 404 and enforces idempotent dispose guards',
      () async {
        await expectLater(
          demo.executeCommand('nonexistent.command'),
          throwsA(
            isA<LyraBridgeException>().having((e) => e.code, 'code', 404),
          ),
        );

        final done = expectLater(demo.events, emitsDone);
        await demo.dispose();
        await demo.dispose();
        await done;

        expect(demo.isDisposed, isTrue);
        expect(demo.isInitialized, isFalse);
        await expectLater(
          demo.executeCommand('ListTracks'),
          throwsA(isA<LyraBridgeException>()),
        );
        await expectLater(
          demo.initialize(),
          throwsA(isA<LyraBridgeException>()),
        );
      },
    );
  });
}
