// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:ui/core/bridge/mock_lyra_bridge.dart';
import 'package:ui/core/bridge/mock_lyra_seed.dart';

void main() {
  group('MockLyraBridge Stateful Demo Catalog & Hydration', () {
    late MockLyraBridge bridge;

    setUp(() async {
      bridge = MockLyraBridge(playbackTickInterval: Duration.zero);
      await bridge.initialize();
    });

    tearDown(() async {
      await bridge.dispose();
    });

    test('seeds complete migrated demo catalog with hydrated tracks', () async {
      final tracksRes = await bridge.executeCommand('ListTracks', {
        'offset': 0,
        'limit': 50,
      });
      expect(tracksRes['code'], equals(200));
      final trackData = tracksRes['data'] as Map<String, dynamic>;
      final tracks = (trackData['items'] as List).cast<Map<String, dynamic>>();
      expect(trackData['total'], equals(8));
      expect(tracks.length, equals(8));

      final first = tracks.first;
      expect(first['id'], equals('trk-001'));
      expect(first['artist_name'], equals('Eagles'));
      expect(first['album_title'], equals('Hell Freezes Over'));
      expect(first['work_title'], equals('Hotel California'));
      expect(first['format'], equals('FLAC'));
      expect(first['sample_rate'], equals(96000));
      expect(first['bit_depth'], equals(24));
      expect(first['track_number'], equals(6));

      final worksRes = await bridge.executeCommand('ListWorks', {'limit': 50});
      expect(worksRes['data']['total'], equals(6));

      final artistsRes = await bridge.executeCommand('ListArtists', {
        'limit': 50,
      });
      expect(artistsRes['data']['total'], equals(7));

      final albumsRes = await bridge.executeCommand('ListAlbums', {
        'limit': 50,
      });
      expect(albumsRes['data']['total'], equals(6));

      final playlistsRes = await bridge.executeCommand('ListPlaylists', {
        'limit': 50,
      });
      expect(playlistsRes['data']['total'], equals(3));

      final tagsRes = await bridge.executeCommand('tag.list', {'limit': 50});
      expect(tagsRes['data']['total'], equals(6));
    });

    test(
      'GetAlbumTracks, GetArtistTracks, and GetArtistAlbums return linked data',
      () async {
        final albumTracksRes = await bridge.executeCommand('GetAlbumTracks', {
          'album_id': 'alb-001',
        });
        expect(albumTracksRes['code'], equals(200));
        final albumTracks = (albumTracksRes['data'] as List)
            .cast<Map<String, dynamic>>();
        expect(albumTracks.map((t) => t['id']), equals(['trk-002', 'trk-008']));
        expect(albumTracks.first['album_title'], equals('Kind of Blue'));
        expect(albumTracks.first['track_number'], equals(1));
        expect(albumTracks.last['track_number'], equals(3));

        final artistTracksRes = await bridge.executeCommand('GetArtistTracks', {
          'artist_id': 'art-001',
        });
        expect(artistTracksRes['code'], equals(200));
        final artistTracks = (artistTracksRes['data'] as List)
            .cast<Map<String, dynamic>>();
        expect(
          artistTracks.map((t) => t['id']),
          containsAll(['trk-002', 'trk-008']),
        );

        final artistAlbumsRes = await bridge.executeCommand('GetArtistAlbums', {
          'artist_id': 'art-001',
        });
        expect(artistAlbumsRes['code'], equals(200));
        final artistAlbums = (artistAlbumsRes['data'] as List)
            .cast<Map<String, dynamic>>();
        expect(artistAlbums.map((a) => a['id']), equals(['alb-001']));

        final missingAlbum = await bridge.executeCommand('GetAlbumTracks', {
          'album_id': 'alb-missing',
        });
        expect(missingAlbum['code'], equals(404));
        expect(missingAlbum['error']['type'], equals('AlbumNotFound'));
      },
    );

    test(
      'GetAudioVersions returns Single-Level Star Topology & UpdateTrack switches hydrated specs',
      () async {
        final versionsRes = await bridge.executeCommand('GetAudioVersions', {
          'track_id': 'trk-001',
        });
        expect(versionsRes['code'], equals(200));
        final versions = (versionsRes['data'] as List)
            .cast<Map<String, dynamic>>();
        expect(versions.length, equals(4));
        // Master first
        expect(versions.first['parent_hash'], equals(''));
        expect(
          versions.first['pcm_hash'],
          equals(
            '7f83b1657ff1fc53b92dc18148a1d65dfc2d4b1fa3d677284addd200126d9069',
          ),
        );
        expect((versions.first['assets'] as List).length, equals(1));

        // Querying by derived pcm_hash resolves the same star family
        const derivedWavHash =
            '7f83b16500000000000000000000000000000000000000000000000000004416';
        final fromDerived = await bridge.executeCommand('GetAudioVersions', {
          'pcm_hash': derivedWavHash,
        });
        expect((fromDerived['data'] as List).length, equals(4));

        // XOR guard rejects passing both track_id and pcm_hash
        final invalidXor = await bridge.executeCommand('GetAudioVersions', {
          'track_id': 'trk-001',
          'pcm_hash': derivedWavHash,
        });
        expect(invalidXor['code'], equals(400));
        expect(invalidXor['error']['type'], equals('InvalidValue'));

        // Switching trk-001 audio version updates hydrated format/sample_rate/bit_depth
        final updateRes = await bridge.executeCommand('UpdateTrack', {
          'id': 'trk-001',
          'pcm_hash': derivedWavHash,
        });
        expect(updateRes['code'], equals(200));
        expect(updateRes['data'], equals({'id': 'trk-001'}));

        final refetched = await bridge.executeCommand('GetTrack', {
          'id': 'trk-001',
        });
        expect(refetched['data']['format'], equals('WAV'));
        expect(refetched['data']['sample_rate'], equals(44100));
        expect(refetched['data']['bit_depth'], equals(16));
      },
    );

    test(
      'Playlist CRUD, ReorderPlaylistTracks, and DeletePlaylist mutate state cleanly',
      () async {
        final created = await bridge.executeCommand('CreatePlaylist', {
          'title': 'Studio Comparisons',
          'description': 'A/B testing queue',
          'track_ids': ['trk-001', 'trk-002', 'trk-003'],
        });
        expect(created['code'], equals(201));
        final plId = created['data']['id'] as String;

        final reordered = await bridge.executeCommand('ReorderPlaylistTracks', {
          'playlist_id': plId,
          'old_index': 2,
          'new_index': 0,
        });
        expect(reordered['code'], equals(200));
        expect(
          reordered['data']['track_ids'],
          equals(['trk-003', 'trk-001', 'trk-002']),
        );

        // Out of range guard
        final badReorder = await bridge.executeCommand(
          'ReorderPlaylistTracks',
          {'playlist_id': plId, 'old_index': 0, 'new_index': 5},
        );
        expect(badReorder['code'], equals(400));
        expect(badReorder['error']['type'], equals('OutOfRange'));

        // Delete playlist
        final delRes = await bridge.executeCommand('DeletePlaylist', {
          'id': plId,
        });
        expect(delRes['code'], equals(200));
        expect(delRes['data']['id'], equals(plId));

        final afterDelete = await bridge.executeCommand('GetPlaylist', {
          'id': plId,
        });
        expect(afterDelete['code'], equals(404));
        expect(afterDelete['error']['type'], equals('PlaylistNotFound'));
      },
    );

    test(
      'Tag CRUD, category filter, delete cascade, and ImportTrack state mutations',
      () async {
        final createdTag = await bridge.executeCommand('tag.create', {
          'name': 'Analog Tape',
          'category': 'source',
        });
        expect(createdTag['code'], equals(201));
        final tagId = createdTag['data']['id'] as String;

        final assignRes = await bridge.executeCommand('tag.assign', {
          'entity_id': 'trk-002',
          'tag_id': tagId,
          'entity_type': 'track',
        });
        expect(assignRes['code'], equals(201));

        final entityTags = await bridge.executeCommand('tag.get_entity_tags', {
          'entity_id': 'trk-002',
        });
        expect(
          (entityTags['data'] as List).any((t) => t['id'] == tagId),
          isTrue,
        );

        final delTag = await bridge.executeCommand('tag.delete', {'id': tagId});
        expect(delTag['code'], equals(200));

        final afterDelTags = await bridge.executeCommand(
          'tag.get_entity_tags',
          {'entity_id': 'trk-002'},
        );
        expect(
          (afterDelTags['data'] as List).any((t) => t['id'] == tagId),
          isFalse,
        );

        // ImportTrack creates Track, Asset, Source_Data, and embedded lyrics
        final importRes = await bridge.executeCommand('ImportTrack', {
          'source_path': '/music/HiRes/Moonlight_Sonata.flac',
          'source_type': 'digital_download',
          'note': 'Qobuz 24/96',
        });
        expect(importRes['code'], equals(200));
        final importedId = importRes['data']['track_id'] as String;
        expect((importRes['data']['imported_texts'] as List).length, equals(1));

        final listAfter = await bridge.executeCommand('ListTracks', {
          'limit': 50,
        });
        expect(listAfter['data']['total'], equals(9));

        final lyricsAfter = await bridge.executeCommand('text.get', {
          'entity_id': importedId,
          'role': 'lyrics',
        });
        expect(lyricsAfter['code'], equals(200));
        expect(lyricsAfter['data']['content'], contains('Moonlight_Sonata'));
      },
    );
  });

  group('MockLyraBridge Text & Lyrics (`text.*`)', () {
    late MockLyraBridge bridge;

    setUp(() async {
      bridge = MockLyraBridge(playbackTickInterval: Duration.zero);
      await bridge.initialize();
    });

    tearDown(() async {
      await bridge.dispose();
    });

    test(
      'retrieves seeded LRC lyrics, saves translations, detects 409 ambiguity, and unlinks',
      () async {
        final initial = await bridge.executeCommand('text.get', {
          'entity_id': 'trk-001',
          'role': 'lyrics',
        });
        expect(initial['code'], equals(200));
        expect(initial['data']['format'], equals('lrc'));
        expect(
          initial['data']['content'],
          contains('[00:00.00]Hotel California'),
        );

        // Save Japanese translation on same track
        final saved = await bridge.executeCommand('text.save', {
          'entity_id': 'trk-001',
          'role': 'lyrics',
          'format': 'lrc',
          'language': 'jpn',
          'content': '[00:00.00]ホテル・カリフォルニア',
        });
        expect(saved['code'], equals(201));
        final jpHash = saved['data']['text_hash'] as String;

        // Now querying by entity_id + role without language hits 409 Conflict
        final ambiguous = await bridge.executeCommand('text.get', {
          'entity_id': 'trk-001',
          'role': 'lyrics',
        });
        expect(ambiguous['code'], equals(409));
        expect(ambiguous['error']['type'], equals('Conflict'));

        // Querying by language or text_hash resolves cleanly
        final byLang = await bridge.executeCommand('text.get', {
          'entity_id': 'trk-001',
          'role': 'lyrics',
          'language': 'jpn',
        });
        expect(byLang['code'], equals(200));
        expect(byLang['data']['content'], equals('[00:00.00]ホテル・カリフォルニア'));

        final byHash = await bridge.executeCommand('text.get', {
          'text_hash': jpHash,
        });
        expect(byHash['code'], equals(200));
        expect(byHash['data']['role'], isNull);

        final entityTexts = await bridge.executeCommand(
          'text.get_entity_texts',
          {'entity_id': 'trk-001'},
        );
        expect((entityTexts['data'] as List).length, equals(2));

        // Unlink removes the translation
        final unlinked = await bridge.executeCommand('text.unlink', {
          'entity_id': 'trk-001',
          'text_hash': jpHash,
        });
        expect(unlinked['code'], equals(200));

        final afterUnlink = await bridge.executeCommand('text.get', {
          'entity_id': 'trk-001',
          'role': 'lyrics',
        });
        expect(afterUnlink['code'], equals(200));
        expect(afterUnlink['data']['language'], equals('en'));
      },
    );

    test(
      'rejects invalid text format and role with 400 InvalidValue',
      () async {
        final badFormat = await bridge.executeCommand('text.save', {
          'entity_id': 'trk-001',
          'role': 'lyrics',
          'format': 'docx',
          'content': 'hello',
        });
        expect(badFormat['code'], equals(400));
        expect(badFormat['error']['type'], equals('InvalidValue'));

        final badRole = await bridge.executeCommand('text.save', {
          'entity_id': 'trk-001',
          'role': 'invalid_role',
          'format': 'txt',
          'content': 'hello',
        });
        expect(badRole['code'], equals(400));
        expect(badRole['error']['type'], equals('InvalidValue'));
      },
    );
  });

  group('MockLyraBridge CAS Maintenance (`cas.*`) & C6 Alignment', () {
    late MockLyraBridge bridge;

    setUp(() async {
      bridge = MockLyraBridge(playbackTickInterval: Duration.zero);
      await bridge.initialize();
    });

    tearDown(() async {
      await bridge.dispose();
    });

    test(
      'cas.stats exposes all 13 Core fields including DB vs Disk mismatch',
      () async {
        final res = await bridge.executeCommand('cas.stats');
        expect(res['code'], equals(200));
        final data = res['data'] as Map<String, dynamic>;

        expect(data['total_objects'], greaterThan(0));
        expect(
          data['total_bytes'],
          equals(
            (data['audio_bytes'] as int) +
                (data['image_bytes'] as int) +
                (data['text_bytes'] as int) +
                (data['other_bytes'] as int),
          ),
        );
        expect(
          data['disk_objects'],
          equals((data['total_objects'] as int) + 1),
        );
        expect(data['disk_bytes'], greaterThan(data['total_bytes'] as int));
        expect(data['has_disk_mismatch'], isTrue);
        expect(data['waveform_cache_bytes'], greaterThan(0));
        expect(data['database_bytes'], greaterThan(0));
        expect(data['orphaned_count'], equals(3));
        expect(data['orphaned_bytes'], greaterThan(0));
      },
    );

    test(
      'cas.prune_orphans supports dry_run inspection, selective file_hashes, CASCADE source_data, and mismatch resolution',
      () async {
        // Dry-run returns all 3 orphans with inspection + source_data without mutating
        final dryRes = await bridge.executeCommand('cas.prune_orphans', {
          'dry_run': true,
        });
        expect(dryRes['code'], equals(200));
        expect(dryRes['data']['dry_run'], isTrue);
        expect(dryRes['data']['deleted_count'], equals(3));
        final orphans = (dryRes['data']['orphans'] as List)
            .cast<Map<String, dynamic>>();
        expect(orphans.length, equals(3));

        final dbAudioOrphan = orphans.firstWhere(
          (o) => o['file_hash'] == MockLyraSeed.orphanDbAudioHash,
        );
        expect(dbAudioOrphan['source'], equals('db_orphan'));
        expect(dbAudioOrphan['inspection']['kind'], equals('audio'));
        expect((dbAudioOrphan['source_data'] as List).length, equals(1));

        final diskOrphan = orphans.firstWhere(
          (o) => o['file_hash'] == MockLyraSeed.orphanDiskAudioHash,
        );
        expect(diskOrphan['source'], equals('disk_untracked'));
        expect(diskOrphan['created_at'], isNull);

        // Selective delete ONLY the disk_untracked file -> resolves has_disk_mismatch
        final pruneDisk = await bridge.executeCommand('cas.prune_orphans', {
          'dry_run': false,
          'file_hashes': [MockLyraSeed.orphanDiskAudioHash],
        });
        expect(pruneDisk['code'], equals(200));
        expect(pruneDisk['data']['deleted_count'], equals(1));

        final statsAfterDisk = await bridge.executeCommand('cas.stats');
        expect(statsAfterDisk['data']['has_disk_mismatch'], isFalse);
        expect(statsAfterDisk['data']['orphaned_count'], equals(2));

        final verifyAfterDisk = await bridge.executeCommand('cas.verify_all');
        expect(verifyAfterDisk['data']['untracked'], equals(0));
        expect(verifyAfterDisk['data']['mismatches'], isEmpty);

        // Selective delete of DB orphan CASCADE deletes its Source_Data
        final pruneDbAudio = await bridge.executeCommand('cas.prune_orphans', {
          'dry_run': false,
          'file_hashes': [MockLyraSeed.orphanDbAudioHash],
        });
        expect(pruneDbAudio['code'], equals(200));
        expect(pruneDbAudio['data']['deleted_count'], equals(1));

        final orphanSourceAfter = await bridge.executeCommand(
          'source_data.get_by_asset',
          {'file_hash': MockLyraSeed.orphanDbAudioHash},
        );
        expect(orphanSourceAfter['code'], equals(404));
        expect(orphanSourceAfter['error']['type'], equals('AssetNotFound'));

        // Explicit null parameters rejected with 400 InvalidValue
        final nullDryRun = await bridge.executeCommand('cas.prune_orphans', {
          'dry_run': null,
        });
        expect(nullDryRun['code'], equals(400));
        expect(nullDryRun['error']['type'], equals('InvalidValue'));

        final nullHashes = await bridge.executeCommand('cas.prune_orphans', {
          'file_hashes': null,
        });
        expect(nullHashes['code'], equals(400));
        expect(nullHashes['error']['type'], equals('InvalidValue'));
      },
    );

    test('cas.clear_waveforms zeros waveform cache bytes', () async {
      final cleared = await bridge.executeCommand('cas.clear_waveforms');
      expect(cleared['code'], equals(200));
      expect(cleared['data']['cleared_files'], greaterThan(0));
      expect(cleared['data']['freed_bytes'], greaterThan(0));

      final stats = await bridge.executeCommand('cas.stats');
      expect(stats['data']['waveform_cache_bytes'], equals(0));
    });
  });

  group('MockLyraBridge Database Explorer & Maintenance (`db.*`)', () {
    late MockLyraBridge bridge;

    setUp(() async {
      bridge = MockLyraBridge(playbackTickInterval: Duration.zero);
      await bridge.initialize();
    });

    tearDown(() async {
      await bridge.dispose();
    });

    test(
      'db.stats returns all 21 schema tables with live counts and is_junction flags',
      () async {
        final res = await bridge.executeCommand('db.stats');
        expect(res['code'], equals(200));
        final data = res['data'] as Map<String, dynamic>;
        expect(data['integrity_status'], equals('Unknown'));

        final tableStats = (data['table_stats'] as List)
            .cast<Map<String, dynamic>>();
        expect(tableStats.length, equals(21));

        final primaryCount = tableStats
            .where((t) => t['is_junction'] == false)
            .length;
        final junctionCount = tableStats
            .where((t) => t['is_junction'] == true)
            .length;
        expect(primaryCount, equals(14));
        expect(junctionCount, equals(7));

        final trackStat = tableStats.firstWhere(
          (t) => t['table_name'] == 'Track',
        );
        expect(trackStat['record_count'], equals(8));
      },
    );

    test(
      'db.browse_table enforces 21-table whitelist, pagination limit 1000, and search',
      () async {
        // SQL Injection attempt rejected with 400 InvalidValue
        final sqli = await bridge.executeCommand('db.browse_table', {
          'table': 'Track; DROP TABLE Asset; --',
        });
        expect(sqli['code'], equals(400));
        expect(sqli['error']['type'], equals('InvalidValue'));

        // Limit > 1000 rejected with 400 OutOfRange
        final overLimit = await bridge.executeCommand('db.browse_table', {
          'table': 'Track',
          'limit': 1001,
        });
        expect(overLimit['code'], equals(400));
        expect(overLimit['error']['type'], equals('OutOfRange'));

        // Valid browse with search
        final browse = await bridge.executeCommand('db.browse_table', {
          'table': 'Track',
          'offset': 0,
          'limit': 50,
          'search': 'Miles',
        });
        expect(browse['code'], equals(200));
        expect(browse['data']['table'], equals('Track'));
        expect(browse['data']['table_total'], equals(8));
        expect(browse['data']['columns'], contains('title'));

        // Browse junction table
        final junction = await bridge.executeCommand('db.browse_table', {
          'table': 'Playlist_Track',
          'limit': 1000,
        });
        expect(junction['code'], equals(200));
        expect((junction['data']['rows'] as List).length, equals(9));
      },
    );

    test(
      'db.checkpoint, db.vacuum, and db.integrity_check update db.stats',
      () async {
        final cp = await bridge.executeCommand('db.checkpoint');
        expect(cp['code'], equals(200));
        expect(cp['data']['wal_size_bytes'], equals(0));
        expect(cp['data']['remaining_frames'], equals(0));

        final vac = await bridge.executeCommand('db.vacuum');
        expect(vac['code'], equals(200));
        expect(vac['data']['reclaimed_bytes'], greaterThan(0));
        expect(
          vac['data']['size_after_bytes'],
          lessThan(vac['data']['size_before_bytes'] as int),
        );

        final check = await bridge.executeCommand('db.integrity_check');
        expect(check['code'], equals(200));
        expect(check['data']['ok'], isTrue);
        expect(check['data']['status'], equals('OK'));

        final statsAfter = await bridge.executeCommand('db.stats');
        expect(statsAfter['data']['integrity_status'], equals('OK'));
        expect(statsAfter['data']['wal_uncommitted_pages'], equals(0));
        expect(statsAfter['data']['reclaimable_size_bytes'], equals(0));
      },
    );
  });

  group('MockLyraBridge Audio Transport & Event Stream (`audio.*`)', () {
    late MockLyraBridge bridge;

    setUp(() async {
      bridge = MockLyraBridge(
        playbackTickInterval: const Duration(milliseconds: 50),
      );
      await bridge.initialize();
    });

    tearDown(() async {
      await bridge.dispose();
    });

    test(
      'play, pause, resume, seek, set_volume, queue_next, and events follow Core contract',
      () async {
        final events = <Map<String, dynamic>>[];
        final sub = bridge.events.listen(events.add);
        addTearDown(sub.cancel);

        // Pause while stopped -> 400 InvalidValue
        final badPause = await bridge.executeCommand('audio.pause');
        expect(badPause['code'], equals(400));
        expect(badPause['error']['type'], equals('InvalidValue'));

        // Play trk-001
        final playRes = await bridge.executeCommand('audio.play', {
          'track_id': 'trk-001',
        });
        expect(playRes['code'], equals(200));
        expect(playRes['data']['state'], equals('PLAYING'));
        expect(playRes['data']['duration'], equals(432.0));
        expect(playRes['data']['file_path'], contains('/mock/lyra/objects/'));
        expect(bridge.hasActivePlaybackTimer, isTrue);

        // Seek absolute and relative
        final seekRes = await bridge.executeCommand('audio.seek', {
          'position': 430.0,
        });
        expect(seekRes['code'], equals(200));
        expect(seekRes['data']['position'], equals(430.0));

        // Pause & resume
        final pauseRes = await bridge.executeCommand('audio.pause');
        expect(pauseRes['code'], equals(200));
        expect(pauseRes['data']['state'], equals('PAUSED'));
        expect(bridge.hasActivePlaybackTimer, isFalse);

        final resumeRes = await bridge.executeCommand('audio.resume');
        expect(resumeRes['code'], equals(200));
        expect(resumeRes['data']['state'], equals('PLAYING'));

        // Volume change
        final volRes = await bridge.executeCommand('audio.set_volume', {
          'volume': 0.75,
        });
        expect(volRes['code'], equals(200));
        expect(volRes['data']['volume'], equals(0.75));

        // Queue next track and advance past end -> emits audio_track_changed
        final queueRes = await bridge.executeCommand('audio.queue_next', {
          'track_id': 'trk-002',
        });
        expect(queueRes['code'], equals(200));
        expect(queueRes['data']['queued'], isTrue);

        bridge.advancePlayback(const Duration(seconds: 5));
        await Future<void>.delayed(Duration.zero);

        final stateAfterTransition = await bridge.executeCommand(
          'audio.get_state',
        );
        expect(stateAfterTransition['data']['state'], equals('PLAYING'));
        expect(stateAfterTransition['data']['duration'], equals(562.0));
        expect(stateAfterTransition['data']['next_file_path'], equals(''));

        // Advance past second track with no next queued -> emits audio_ended
        await bridge.executeCommand('audio.seek', {'position': 560.0});
        bridge.advancePlayback(const Duration(seconds: 5));
        await Future<void>.delayed(Duration.zero);

        final endedState = await bridge.executeCommand('audio.get_state');
        expect(endedState['data']['state'], equals('STOPPED'));
        expect(bridge.hasActivePlaybackTimer, isFalse);

        final eventNames = events.map((e) => e['event']).toList();
        expect(
          eventNames,
          containsAll([
            'audio_state_changed',
            'audio_seek',
            'audio_volume_changed',
            'audio_track_changed',
            'audio_ended',
          ]),
        );
      },
    );

    test('dispose cancels active playback timer cleanly', () async {
      await bridge.executeCommand('audio.play', {'track_id': 'trk-001'});
      expect(bridge.hasActivePlaybackTimer, isTrue);

      await bridge.dispose();
      expect(bridge.hasActivePlaybackTimer, isFalse);
      expect(bridge.isDisposed, isTrue);
    });

    test(
      'audio.get_waveform validates points range 30..1200 and returns deterministic peaks/rms',
      () async {
        final outOfRange = await bridge.executeCommand('audio.get_waveform', {
          'track_id': 'trk-001',
          'points': 10,
        });
        expect(outOfRange['code'], equals(400));
        expect(outOfRange['error']['type'], equals('OutOfRange'));

        final wf1 = await bridge.executeCommand('audio.get_waveform', {
          'track_id': 'trk-001',
          'points': 120,
        });
        final wf2 = await bridge.executeCommand('audio.get_waveform', {
          'track_id': 'trk-001',
          'points': 120,
        });
        expect(wf1['code'], equals(200));
        expect((wf1['data']['peaks'] as List).length, equals(120));
        expect((wf1['data']['rms'] as List).length, equals(120));
        expect(wf1['data']['peaks'], equals(wf2['data']['peaks']));
      },
    );
  });

  group('Audit Remediation Regression Tests (CRITICAL/HIGH/MEDIUM/LOW)', () {
    late MockLyraBridge bridge;

    setUp(() async {
      bridge = MockLyraBridge(playbackTickInterval: Duration.zero);
      await bridge.initialize();
    });

    tearDown(() async {
      await bridge.dispose();
    });

    test(
      'CRITICAL-1: non-string/non-int untrusted params return 400 InvalidValue instead of TypeError',
      () async {
        final badPlay = await bridge.executeCommand('audio.play', {
          'track_id': 123,
        });
        expect(badPlay['code'], equals(400));
        expect(badPlay['error']['type'], equals('InvalidValue'));

        final badQueue = await bridge.executeCommand('audio.queue_next', {
          'pcm_hash': true,
        });
        expect(badQueue['code'], equals(400));
        expect(badQueue['error']['type'], equals('InvalidValue'));

        final badPath = await bridge.executeCommand('GetResourcePath', {
          'track_id': 42,
        });
        expect(badPath['code'], equals(400));
        expect(badPath['error']['type'], equals('InvalidValue'));

        final badWork = await bridge.executeCommand('CreateWork', {
          'title': 'Bad Work',
          'iswc': 123,
        });
        expect(badWork['code'], equals(400));
        expect(badWork['error']['type'], equals('InvalidValue'));

        final badAudio = await bridge.executeCommand('CreateAudio', {
          'pcm_hash': 'abc123',
          'sample_rate': '96000',
        });
        expect(badAudio['code'], equals(400));
        expect(badAudio['error']['type'], equals('InvalidValue'));

        final badTrackArtist = await bridge.executeCommand('AddTrackArtist', {
          'track_id': 'trk-001',
          'artist_id': 'art-001',
          'role': 'main',
          'position': '0',
        });
        expect(badTrackArtist['code'], equals(400));
        expect(badTrackArtist['error']['type'], equals('InvalidValue'));
      },
    );

    test(
      'CRITICAL-2: audio.get_waveform rejects missing/non-existent targets accurately',
      () async {
        final missingTrack = await bridge.executeCommand('audio.get_waveform', {
          'track_id': 'trk-nonexistent',
        });
        expect(missingTrack['code'], equals(404));
        expect(missingTrack['error']['type'], equals('TrackNotFound'));

        final missingAudio = await bridge.executeCommand('audio.get_waveform', {
          'pcm_hash':
              '0000000000000000000000000000000000000000000000000000000000000000',
        });
        expect(missingAudio['code'], equals(404));
        expect(missingAudio['error']['type'], equals('AudioNotFound'));

        final emptyTrackId = await bridge.executeCommand('audio.get_waveform', {
          'track_id': '',
        });
        expect(emptyTrackId['code'], equals(400));
        expect(emptyTrackId['error']['type'], equals('MissingParameter'));
      },
    );

    test(
      'HIGH-1: db.checkpoint busy and db.vacuum checkpoint_busy are JSON booleans',
      () async {
        final cp = await bridge.executeCommand('db.checkpoint');
        expect(cp['code'], equals(200));
        expect(cp['data']['busy'], isA<bool>());
        expect(cp['data']['busy'], isFalse);

        final vac = await bridge.executeCommand('db.vacuum');
        expect(vac['code'], equals(200));
        expect(vac['data']['checkpoint_busy'], isA<bool>());
        expect(vac['data']['checkpoint_busy'], isFalse);
      },
    );

    test(
      'HIGH-2: db.browse_table columns align 1:1 with all 20 Core SQLite tables',
      () async {
        const expectedColumns = <String, List<String>>{
          'Entity': ['id', 'entity_type', 'created_at', 'updated_at'],
          'Track': [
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
          'Artist': ['id', 'name', 'musicbrainz_id', 'spotify_id', 'ytm_id'],
          'Album': [
            'id',
            'title',
            'release_year',
            'release_month',
            'release_day',
          ],
          'Work': [
            'id',
            'title',
            'composition_start_year',
            'composition_end_year',
            'composition_date_text',
            'iswc',
            'musicbrainz_id',
          ],
          'Playlist': ['id', 'title', 'description'],
          'Tag': ['id', 'name', 'category', 'created_at'],
          'Asset': [
            'file_hash',
            'mime_type',
            'asset_type',
            'file_size',
            'created_at',
          ],
          'Audio': [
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
          'Image': [
            'image_hash',
            'file_hash',
            'width',
            'height',
            'dominant_color',
          ],
          'Text': ['text_hash', 'file_hash', 'language', 'encoding', 'format'],
          'Source_Data': [
            'id',
            'file_hash',
            'source_type',
            'original_path',
            'created_at',
            'note',
          ],
          'System_Config': ['key', 'value', 'updated_at'],
          'Audio_Asset': ['pcm_hash', 'file_hash'],
          'Track_Artist': ['track_id', 'artist_id', 'role', 'position'],
          'Track_Album': ['track_id', 'album_id', 'position', 'disc_number'],
          'Playlist_Track': ['playlist_id', 'track_id', 'position'],
          'Entity_Images': ['entity_id', 'image_hash', 'role'],
          'Entity_Tag': ['entity_id', 'tag_id'],
          'Entity_Text': ['entity_id', 'text_hash', 'role'],
        };

        for (final entry in expectedColumns.entries) {
          final res = await bridge.executeCommand('db.browse_table', {
            'table': entry.key,
            'limit': 50,
          });
          expect(res['code'], equals(200), reason: 'table ${entry.key}');
          expect(
            res['data']['columns'],
            equals(entry.value),
            reason: 'columns mismatch for table ${entry.key}',
          );
          if (entry.key == 'Track_Album') {
            final rows = (res['data']['rows'] as List)
                .cast<Map<String, dynamic>>();
            expect(rows, isNotEmpty);
            for (final row in rows) {
              expect(row.containsKey('disc_number'), isTrue);
            }
          }
        }

        final searchTrack = await bridge.executeCommand('db.browse_table', {
          'table': 'Track',
          'search': 'Hotel California',
        });
        expect(searchTrack['code'], equals(200));
        expect(searchTrack['data']['total'], equals(1));
        expect((searchTrack['data']['rows'] as List).length, equals(1));

        final sysCfg = await bridge.executeCommand('db.browse_table', {
          'table': 'System_Config',
        });
        final keys = (sysCfg['data']['rows'] as List)
            .map((r) => r['key'] as String)
            .toList();
        expect(keys.any((k) => k.startsWith('storage.')), isFalse);
        expect(keys, isNot(contains('ingestion.detected_cpu_cores')));
      },
    );

    test(
      'HIGH-3: system.get_config & system.set_config match Core ConfigurationService contract',
      () async {
        final cfgRes = await bridge.executeCommand('system.get_config');
        expect(cfgRes['code'], equals(200));
        expect(
          cfgRes['data']['storage']['storage_root'],
          equals(MockLyraSeed.mockStorageRoot),
        );
        expect(
          cfgRes['data']['storage']['database_path'],
          equals(MockLyraSeed.mockDatabasePath),
        );
        expect(
          cfgRes['data']['storage']['cas_objects_dir'],
          equals(MockLyraSeed.mockCasObjectsDir),
        );
        expect(cfgRes['data']['audio']['volume'], equals(1.0));

        await bridge.executeCommand('audio.set_volume', {'volume': 0.42});
        final cfgAfterVol = await bridge.executeCommand('system.get_config');
        expect(cfgAfterVol['data']['audio']['volume'], equals(0.42));

        final emptyPatch = await bridge.executeCommand('system.set_config', {});
        expect(emptyPatch['code'], equals(400));
        expect(emptyPatch['error']['type'], equals('InvalidValue'));

        final emptySection = await bridge.executeCommand('system.set_config', {
          'audio': <String, dynamic>{},
        });
        expect(emptySection['code'], equals(400));
        expect(emptySection['error']['type'], equals('InvalidValue'));

        final badBufType = await bridge.executeCommand('system.set_config', {
          'audio': {'buffer_size_frames': '256'},
        });
        expect(badBufType['code'], equals(400));
        expect(badBufType['error']['type'], equals('InvalidValue'));

        final badThreadsType = await bridge.executeCommand(
          'system.set_config',
          {
            'ingestion': {'parallel_threads': '4'},
          },
        );
        expect(badThreadsType['code'], equals(400));
        expect(badThreadsType['error']['type'], equals('InvalidValue'));

        final badDevice = await bridge.executeCommand(
          'audio.set_output_device',
          {'device_id': 'bogus-device'},
        );
        expect(badDevice['code'], equals(400));
        expect(badDevice['error']['type'], equals('InvalidValue'));

        final badCfgDevice = await bridge.executeCommand('system.set_config', {
          'audio': {'output_device_id': 'bogus-device'},
        });
        expect(badCfgDevice['code'], equals(400));
        expect(badCfgDevice['error']['type'], equals('InvalidValue'));
      },
    );

    test(
      'HIGH-4: IngestAsset returns HTTP 200 with {asset, audio} and does not create orphans',
      () async {
        final beforeStats = await bridge.executeCommand('cas.stats');
        final beforeOrphans = beforeStats['data']['orphaned_count'] as int;

        final res = await bridge.executeCommand('IngestAsset', {
          'source_path': '/music/new_master.flac',
        });
        expect(res['code'], equals(200));
        expect(res['data']['asset'], isA<Map<String, dynamic>>());
        expect(res['data']['audio'], isA<Map<String, dynamic>>());

        final afterStats = await bridge.executeCommand('cas.stats');
        expect(afterStats['data']['orphaned_count'], equals(beforeOrphans));
      },
    );

    test(
      'HIGH-5: text.* matches Core error codes, validation, tag exclusion, and role upsert',
      () async {
        final saveMissing = await bridge.executeCommand('text.save', {
          'entity_id': 'trk-001',
          'role': 'lyrics',
        });
        expect(saveMissing['code'], equals(400));
        expect(saveMissing['error']['type'], equals('MissingParameter'));

        final getMissing = await bridge.executeCommand('text.get', {});
        expect(getMissing['code'], equals(400));
        expect(getMissing['error']['type'], equals('MissingParameter'));

        final blankContent = await bridge.executeCommand('text.save', {
          'entity_id': 'trk-001',
          'role': 'lyrics',
          'format': 'txt',
          'content': '   \n\t  ',
        });
        expect(blankContent['code'], equals(400));
        expect(blankContent['error']['type'], equals('InvalidValue'));

        final controlChar = await bridge.executeCommand('text.save', {
          'entity_id': 'trk-001',
          'role': 'lyrics',
          'format': 'txt',
          'content': 'hello\x00world',
        });
        expect(controlChar['code'], equals(400));
        expect(controlChar['error']['type'], equals('InvalidValue'));

        final blankLang = await bridge.executeCommand('text.save', {
          'entity_id': 'trk-001',
          'role': 'lyrics',
          'format': 'txt',
          'language': '   ',
          'content': 'Valid text',
        });
        expect(blankLang['code'], equals(400));
        expect(blankLang['error']['type'], equals('InvalidValue'));

        final onTag = await bridge.executeCommand('text.save', {
          'entity_id': 'tag-001',
          'role': 'description',
          'format': 'txt',
          'content': 'Tag description',
        });
        expect(onTag['code'], equals(404));
        expect(onTag['error']['type'], equals('NotFound'));

        final noMatch = await bridge.executeCommand('text.get', {
          'entity_id': 'alb-001',
          'role': 'liner_notes',
        });
        expect(noMatch['code'], equals(404));
        expect(noMatch['error']['type'], equals('NotFound'));

        final saved1 = await bridge.executeCommand('text.save', {
          'entity_id': 'alb-001',
          'role': 'description',
          'format': 'txt',
          'content': 'Original liner text',
        });
        expect(saved1['code'], equals(201));
        final hash = saved1['data']['text_hash'] as String;

        final saved2 = await bridge.executeCommand('text.save', {
          'entity_id': 'alb-001',
          'role': 'liner_notes',
          'text_hash': hash,
        });
        expect(saved2['code'], equals(201));
        final fetched = await bridge.executeCommand('text.get', {
          'entity_id': 'alb-001',
          'role': 'liner_notes',
        });
        expect(fetched['code'], equals(200));
        expect(fetched['data']['role'], equals('liner_notes'));

        final unlinkMissingEntity = await bridge.executeCommand('text.unlink', {
          'entity_id': 'nonexistent-entity',
          'text_hash': hash,
        });
        expect(unlinkMissingEntity['code'], equals(404));
        expect(unlinkMissingEntity['error']['type'], equals('NotFound'));
      },
    );

    test(
      'MEDIUM-1: audio.play clears stale queued next track and validates empty/null seek & play params',
      () async {
        await bridge.executeCommand('audio.play', {'track_id': 'trk-001'});
        await bridge.executeCommand('audio.queue_next', {
          'track_id': 'trk-002',
        });
        final playC = await bridge.executeCommand('audio.play', {
          'track_id': 'trk-003',
        });
        expect(playC['data']['next_file_path'], equals(''));

        final emptyPlay = await bridge.executeCommand('audio.play', {
          'track_id': '',
        });
        expect(emptyPlay['code'], equals(400));
        expect(emptyPlay['error']['type'], equals('MissingParameter'));

        final nullSeek = await bridge.executeCommand('audio.seek', {
          'position': null,
        });
        expect(nullSeek['code'], equals(400));
        expect(nullSeek['error']['type'], equals('MissingParameter'));

        final fallbackSeek = await bridge.executeCommand('audio.seek', {
          'position': null,
          'position_seconds': 15.0,
        });
        expect(fallbackSeek['code'], equals(200));
        expect(fallbackSeek['data']['position'], equals(15.0));
      },
    );

    test(
      'MEDIUM-2: tag.* excludes tag entities, returns 404 NotFound for missing entities, and checks entity in remove',
      () async {
        final tagOnTag = await bridge.executeCommand('tag.assign', {
          'entity_id': 'tag-001',
          'tag_id': 'tag-002',
        });
        expect(tagOnTag['code'], equals(404));
        expect(tagOnTag['error']['type'], equals('NotFound'));

        final missingAssign = await bridge.executeCommand('tag.assign', {
          'entity_id': 'trk-missing',
          'tag_id': 'tag-001',
          'entity_type': 'track',
        });
        expect(missingAssign['code'], equals(404));
        expect(missingAssign['error']['type'], equals('NotFound'));

        final missingRemove = await bridge.executeCommand('tag.remove', {
          'entity_id': 'trk-missing',
          'tag_id': 'tag-001',
        });
        expect(missingRemove['code'], equals(404));
        expect(missingRemove['error']['type'], equals('NotFound'));
      },
    );

    test(
      'MEDIUM-3: domain RPC contract parity across CreateAsset, GetEntityImages, GetPlaylistTracks, GetResourcePath, UpdateWork, TrackArtist, UpdateAsset/Audio, and GetAudioVersions',
      () async {
        const newFileHash =
            '111122223333444455556666777788889999aaaabbbbccccddddeeeeffff0000';
        const newPcmHash =
            '0000ffffeeeeddddccccbbbbaaaa999988887777666655554444333322221111';
        final createAssetRes = await bridge.executeCommand('CreateAsset', {
          'file_hash': newFileHash,
          'pcm_hash': newPcmHash,
          'mime_type': 'audio/flac',
          'asset_type': 'audio',
          'file_size': 123456,
        });
        expect(createAssetRes['code'], equals(201));
        final linkedAudio = await bridge.executeCommand('GetAudio', {
          'pcm_hash': newPcmHash,
        });
        expect(linkedAudio['code'], equals(200));
        expect((linkedAudio['data']['assets'] as List).length, equals(1));

        final filteredImgs = await bridge.executeCommand('GetEntityImages', {
          'entity_id': 'alb-001',
          'role': 'back',
        });
        expect(filteredImgs['code'], equals(200));
        expect(filteredImgs['data'], isEmpty);

        final plTracksById = await bridge.executeCommand('GetPlaylistTracks', {
          'id': 'pl-001',
        });
        expect(plTracksById['code'], equals(200));
        expect((plTracksById['data'] as List).length, equals(4));

        final missingAudioPath = await bridge.executeCommand(
          'GetResourcePath',
          {'pcm_hash': 'missing-pcm-hash'},
        );
        expect(missingAudioPath['code'], equals(404));
        expect(missingAudioPath['error']['type'], equals('AudioNotFound'));

        final badWorkYear = await bridge.executeCommand('UpdateWork', {
          'id': 'wrk-001',
          'composition_start_year': 2025,
          'composition_end_year': 2020,
        });
        expect(badWorkYear['code'], equals(400));
        expect(badWorkYear['error']['type'], equals('OutOfRange'));

        final dupIswc = await bridge.executeCommand('UpdateWork', {
          'id': 'wrk-001',
          'iswc': 'T-070.123.456-7',
        });
        expect(dupIswc['code'], equals(409));
        expect(dupIswc['error']['type'], equals('Conflict'));

        final badArtistRole = await bridge.executeCommand('AddTrackArtist', {
          'track_id': 'trk-001',
          'artist_id': 'art-003',
          'role': 'invalid_role',
        });
        expect(badArtistRole['code'], equals(400));
        expect(badArtistRole['error']['type'], equals('InvalidValue'));

        final emptyTrackArtistUpdate = await bridge.executeCommand(
          'UpdateTrackArtist',
          {'track_id': 'trk-001', 'artist_id': 'art-002'},
        );
        expect(emptyTrackArtistUpdate['code'], equals(400));
        expect(emptyTrackArtistUpdate['error']['type'], equals('InvalidValue'));

        final emptyAssetUpdate = await bridge.executeCommand('UpdateAsset', {
          'file_hash': newFileHash,
        });
        expect(emptyAssetUpdate['code'], equals(400));
        expect(emptyAssetUpdate['error']['type'], equals('InvalidValue'));

        final emptyAudioUpdate = await bridge.executeCommand('UpdateAudio', {
          'pcm_hash': newPcmHash,
        });
        expect(emptyAudioUpdate['code'], equals(400));
        expect(emptyAudioUpdate['error']['type'], equals('InvalidValue'));

        final missingParentRes = await bridge.executeCommand('CreateAudio', {
          'pcm_hash':
              'abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789',
          'parent_hash': 'dangling-nonexistent-master-hash',
        });
        expect(missingParentRes['code'], equals(404));
        expect(missingParentRes['error']['type'], equals('AudioNotFound'));
      },
    );

    test(
      'LOW-1: seed hashes are 64-char hex, inspection formats are uppercase, and text MIME matches format',
      () async {
        final assetsRes = await bridge.executeCommand('ListAssets', {
          'limit': 100,
        });
        final audioAssets = (assetsRes['data']['items'] as List)
            .cast<Map<String, dynamic>>()
            .where((a) => a['asset_type'] == 'audio');
        for (final a in audioAssets) {
          expect(
            (a['file_hash'] as String).length,
            equals(64),
            reason: 'Audio asset hash ${a['file_hash']} must be 64 hex chars',
          );
        }

        final dryPrune = await bridge.executeCommand('cas.prune_orphans', {
          'dry_run': true,
        });
        for (final orphan in (dryPrune['data']['orphans'] as List)) {
          final fmt = orphan['inspection']['format'] as String;
          expect(fmt, equals(fmt.toUpperCase()));
        }

        final textAssets = (assetsRes['data']['items'] as List)
            .cast<Map<String, dynamic>>()
            .where(
              (a) =>
                  a['asset_type'] == 'text' &&
                  a['file_hash'] != MockLyraSeed.orphanDbTextHash,
            );
        expect(textAssets, isNotEmpty);
        expect(textAssets.every((a) => a['mime_type'] == 'text/x-lrc'), isTrue);
      },
    );

    test(
      'HIGH-R1: Update* ignores explicit null fields, rejects null-only updates & empty required strings, and preserves ImportTrack safety',
      () async {
        final nullArtist = await bridge.executeCommand('UpdateArtist', {
          'id': 'art-001',
          'name': null,
        });
        expect(nullArtist['code'], equals(400));
        expect(nullArtist['error']['type'], equals('InvalidValue'));

        final nullAlbum = await bridge.executeCommand('UpdateAlbum', {
          'id': 'alb-001',
          'title': null,
        });
        expect(nullAlbum['code'], equals(400));
        expect(nullAlbum['error']['type'], equals('InvalidValue'));

        // ImportTrack must not crash after rejected null updates
        final imported = await bridge.executeCommand('ImportTrack', {
          'source_path': '/music/post_null_update.flac',
        });
        expect(imported['code'], equals(200));

        // UpdateWork with explicit null end year must NOT bypass start <= existingEnd
        final badWorkNullEnd = await bridge.executeCommand('UpdateWork', {
          'id': 'wrk-001',
          'composition_start_year': 2025,
          'composition_end_year': null,
        });
        expect(badWorkNullEnd['code'], equals(400));
        expect(badWorkNullEnd['error']['type'], equals('OutOfRange'));

        // Null-only UpdateAudio must NOT zero duration or return 200
        const masterHash =
            '7f83b1657ff1fc53b92dc18148a1d65dfc2d4b1fa3d677284addd200126d9069';
        final nullAudio = await bridge.executeCommand('UpdateAudio', {
          'pcm_hash': masterHash,
          'duration_ms': null,
        });
        expect(nullAudio['code'], equals(400));
        expect(nullAudio['error']['type'], equals('InvalidValue'));
        final audioAfter = await bridge.executeCommand('GetAudio', {
          'pcm_hash': masterHash,
        });
        expect(audioAfter['data']['duration'], equals(432.0));

        // Empty Artist.name and Album.title rejected
        final emptyArtistName = await bridge.executeCommand('UpdateArtist', {
          'id': 'art-001',
          'name': '',
        });
        expect(emptyArtistName['code'], equals(400));
        expect(emptyArtistName['error']['type'], equals('InvalidValue'));

        final emptyAlbumTitle = await bridge.executeCommand('UpdateAlbum', {
          'id': 'alb-001',
          'title': '',
        });
        expect(emptyAlbumTitle['code'], equals(400));
        expect(emptyAlbumTitle['error']['type'], equals('InvalidValue'));
      },
    );

    test(
      'MEDIUM-R1: text.* validates params before entity lookup and enforces language rules across save/get/list',
      () async {
        // Validation before entity lookup
        final saveMissingOnMissingEntity = await bridge.executeCommand(
          'text.save',
          {'entity_id': 'nonexistent-id', 'role': 'lyrics'},
        );
        expect(saveMissingOnMissingEntity['code'], equals(400));
        expect(
          saveMissingOnMissingEntity['error']['type'],
          equals('MissingParameter'),
        );

        final getBadRoleOnMissingEntity = await bridge.executeCommand(
          'text.get',
          {'entity_id': 'nonexistent-id', 'role': 'not_a_role'},
        );
        expect(getBadRoleOnMissingEntity['code'], equals(400));
        expect(
          getBadRoleOnMissingEntity['error']['type'],
          equals('InvalidValue'),
        );

        final listBadRoleOnMissingEntity = await bridge.executeCommand(
          'text.get_entity_texts',
          {'entity_id': 'nonexistent-id', 'role': 'not_a_role'},
        );
        expect(listBadRoleOnMissingEntity['code'], equals(400));
        expect(
          listBadRoleOnMissingEntity['error']['type'],
          equals('InvalidValue'),
        );

        // > 64 byte language (including padded raw length) -> 400 InvalidValue (not OutOfRange)
        final longLang = await bridge.executeCommand('text.save', {
          'entity_id': 'trk-001',
          'role': 'description',
          'format': 'txt',
          'language': 'a' * 65,
          'content': 'hello',
        });
        expect(longLang['code'], equals(400));
        expect(longLang['error']['type'], equals('InvalidValue'));

        final paddedLongLang = await bridge.executeCommand('text.save', {
          'entity_id': 'trk-001',
          'role': 'description',
          'format': 'txt',
          'language': '   ${'a' * 64}   ',
          'content': 'hello',
        });
        expect(paddedLongLang['code'], equals(400));
        expect(paddedLongLang['error']['type'], equals('InvalidValue'));

        // Invalid language filter on text.get and text.get_entity_texts
        final blankLangGet = await bridge.executeCommand('text.get', {
          'entity_id': 'trk-001',
          'language': '   ',
        });
        expect(blankLangGet['code'], equals(400));
        expect(blankLangGet['error']['type'], equals('InvalidValue'));

        final ctrlLangList = await bridge.executeCommand(
          'text.get_entity_texts',
          {'entity_id': 'trk-001', 'language': 'en\n'},
        );
        expect(ctrlLangList['code'], equals(400));
        expect(ctrlLangList['error']['type'], equals('InvalidValue'));
      },
    );

    test(
      'MEDIUM-R2: tag.remove returns 404 RelationNotFound for nonexistent tag_id on existing entity',
      () async {
        final res = await bridge.executeCommand('tag.remove', {
          'entity_id': 'trk-001',
          'tag_id': 'tag-nonexistent',
        });
        expect(res['code'], equals(404));
        expect(res['error']['type'], equals('RelationNotFound'));
      },
    );

    test(
      'MEDIUM-R3: empty target keys fail fast even when paired with valid keys, and audio.play prioritizes file_hash over track_id',
      () async {
        const masterHash =
            '7f83b1657ff1fc53b92dc18148a1d65dfc2d4b1fa3d677284addd200126d9069';
        const wavFileHash =
            'cda1b2c3d4e5f60718293a4b5c6d7e8f0123456789abcdef0123456789abcdef';

        final mixedWaveform = await bridge.executeCommand(
          'audio.get_waveform',
          {'track_id': '', 'pcm_hash': masterHash},
        );
        expect(mixedWaveform['code'], equals(400));
        expect(mixedWaveform['error']['type'], equals('MissingParameter'));

        final mixedPlay = await bridge.executeCommand('audio.play', {
          'track_id': '',
          'pcm_hash': masterHash,
        });
        expect(mixedPlay['code'], equals(400));
        expect(mixedPlay['error']['type'], equals('MissingParameter'));

        final mixedPath = await bridge.executeCommand('GetResourcePath', {
          'file_hash': '',
          'track_id': 'trk-001',
        });
        expect(mixedPath['code'], equals(400));
        expect(mixedPath['error']['type'], equals('InvalidValue'));

        // file_hash takes precedence over track_id in audio.play
        final precedencePlay = await bridge.executeCommand('audio.play', {
          'file_hash': wavFileHash,
          'track_id': 'trk-001',
        });
        expect(precedencePlay['code'], equals(200));
        expect(
          precedencePlay['data']['file_path'],
          contains('$wavFileHash.wav'),
        );
      },
    );

    test(
      'LOW-R1 & isolated vacuum: extensionForMime maps text formats, untrimmed device_id is rejected, and vacuum truncates WAL alone',
      () async {
        expect(MockLyraSeed.extensionForMime('text/plain'), equals('txt'));
        expect(MockLyraSeed.extensionForMime('text/x-lrc'), equals('lrc'));
        expect(
          MockLyraSeed.extensionForMime('application/x-subrip'),
          equals('srt'),
        );
        expect(
          MockLyraSeed.extensionForMime('application/ttml+xml'),
          equals('ttml'),
        );

        final untrimmedDevice = await bridge.executeCommand(
          'system.set_config',
          {
            'audio': {'output_device_id': ' default '},
          },
        );
        expect(untrimmedDevice['code'], equals(400));
        expect(untrimmedDevice['error']['type'], equals('InvalidValue'));

        // Isolated db.vacuum (without prior checkpoint) truncates WAL
        final statsBefore = await bridge.executeCommand('db.stats');
        expect(statsBefore['data']['wal_size_bytes'], greaterThan(0));
        final vac = await bridge.executeCommand('db.vacuum');
        expect(vac['code'], equals(200));
        expect(vac['data']['checkpoint_busy'], isFalse);
        final statsAfter = await bridge.executeCommand('db.stats');
        expect(statsAfter['data']['wal_size_bytes'], equals(0));
        expect(statsAfter['data']['wal_uncommitted_pages'], equals(0));
      },
    );

    test(
      'S2-Query: library.query_tracks supports projection hydration, filters, sorting, and strict validation',
      () async {
        final fullRes = await bridge.executeCommand('library.query_tracks', {
          'limit': 50,
          'offset': 0,
        });
        expect(fullRes['code'], equals(200));
        final data = fullRes['data'] as Map<String, dynamic>;
        final items = (data['items'] as List).cast<Map<String, dynamic>>();
        expect(items, isNotEmpty);
        expect(data['total_count'], equals(items.length));
        expect(items.first.containsKey('version_count'), isTrue);
        expect(items.first.containsKey('artists'), isTrue);
        expect(items.first.containsKey('tag_ids'), isTrue);
        expect(items.first.containsKey('album_id'), isTrue);

        // Search filter
        final searchRes = await bridge.executeCommand('library.query_tracks', {
          'search': 'So What',
        });
        expect(searchRes['code'], equals(200));
        final matched = (searchRes['data']['items'] as List)
            .cast<Map<String, dynamic>>();
        expect(matched, isNotEmpty);
        expect(
          matched.any((m) => (m['title'] as String?) == 'So What'),
          isTrue,
        );

        // Strict fail-fast validation: unknown key, explicit null, bad sort_by, out-of-range limit
        final badKey = await bridge.executeCommand('library.query_tracks', {
          'unknown_param': 1,
        });
        expect(badKey['code'], equals(400));
        expect(badKey['error']['type'], equals('InvalidValue'));

        final nullVal = await bridge.executeCommand('library.query_tracks', {
          'search': null,
        });
        expect(nullVal['code'], equals(400));
        expect(nullVal['error']['type'], equals('InvalidValue'));

        final badSort = await bridge.executeCommand('library.query_tracks', {
          'sort_by': 'invalid_col',
        });
        expect(badSort['code'], equals(400));
        expect(badSort['error']['type'], equals('InvalidValue'));

        final badLimit = await bridge.executeCommand('library.query_tracks', {
          'limit': 5000,
        });
        expect(badLimit['code'], equals(400));
        expect(badLimit['error']['type'], equals('OutOfRange'));
      },
    );

    test(
      'P2-4: AddTrackAlbum, UpdateTrackAlbum, and RemoveTrackAlbum mutate relations and validate errors',
      () async {
        // Add relation
        final addRes = await bridge.executeCommand('AddTrackAlbum', {
          'track_id': 'trk-001',
          'album_id': 'alb-002',
          'position': 5,
        });
        expect(addRes['code'], equals(201));
        expect(addRes['data']['position'], equals(5));

        // Update relation position
        final updRes = await bridge.executeCommand('UpdateTrackAlbum', {
          'track_id': 'trk-001',
          'album_id': 'alb-002',
          'position': 9,
        });
        expect(updRes['code'], equals(200));
        expect(updRes['data']['position'], equals(9));

        // Remove specific relation
        final remRes = await bridge.executeCommand('RemoveTrackAlbum', {
          'track_id': 'trk-001',
          'album_id': 'alb-002',
        });
        expect(remRes['code'], equals(200));

        // Removing again -> 404 RelationNotFound
        final remAgain = await bridge.executeCommand('RemoveTrackAlbum', {
          'track_id': 'trk-001',
          'album_id': 'alb-002',
        });
        expect(remAgain['code'], equals(404));
        expect(remAgain['error']['type'], equals('RelationNotFound'));

        // Explicit null album_id -> 400 InvalidValue
        final nullAlbum = await bridge.executeCommand('RemoveTrackAlbum', {
          'track_id': 'trk-001',
          'album_id': null,
        });
        expect(nullAlbum['code'], equals(400));
        expect(nullAlbum['error']['type'], equals('InvalidValue'));

        // Nonexistent track -> 404 TrackNotFound
        final missingTrack = await bridge.executeCommand('AddTrackAlbum', {
          'track_id': 'trk-nonexistent',
          'album_id': 'alb-001',
        });
        expect(missingTrack['code'], equals(404));
        expect(missingTrack['error']['type'], equals('TrackNotFound'));
      },
    );

    test(
      'returns 404 UnknownCommand for unregistered RPC actions',
      () async {
        final res = await bridge.executeCommand('TotallyUnknownRpc', {
          'foo': 'bar',
        });
        expect(res['code'], equals(404));
        expect(res['status'], equals('error'));
        final err = res['error'] as Map<String, dynamic>;
        expect(err['type'], equals('UnknownCommand'));
        expect(err['message'], contains('Unknown command: TotallyUnknownRpc'));

        for (final legacyCmd in const [
          'ListTags',
          'CreateTag',
          'UpdateTag',
          'DeleteTag',
          'AssignTag',
          'RemoveTag',
          'GetEntityTags',
          'GetTagEntities',
          'GetSourceDataByAssetHash',
          'GetSourceDataByAsset',
          'CreateSourceData',
        ]) {
          final legacyRes = await bridge.executeCommand(legacyCmd, const {});
          expect(legacyRes['code'], equals(404), reason: legacyCmd);
          expect(
            (legacyRes['error'] as Map)['type'],
            equals('UnknownCommand'),
            reason: legacyCmd,
          );
        }
      },
    );

    test(
      'cas.prune_orphans reports configured failed_files only on non-dry-run and keeps failed blobs',
      () async {
        final inspectRes = await bridge.executeCommand('cas.prune_orphans', {
          'dry_run': true,
        });
        expect(inspectRes['code'], equals(200));
        final inspectData = inspectRes['data'] as Map<String, dynamic>;
        final orphans = (inspectData['orphans'] as List)
            .cast<Map<String, dynamic>>();
        expect(orphans, isNotEmpty);

        final failTarget = orphans.first;
        final failHash = failTarget['file_hash'] as String;
        final expectedSucceeded = orphans.length - 1;
        final expectedFreed = orphans
            .skip(1)
            .fold<int>(0, (sum, o) => sum + (o['file_size'] as int));

        bridge.setOrphanPruneFailure(
          failHash,
          reason: 'Permission denied',
          stage: 'remove',
          path: '/cas/objects/${failHash.substring(0, 2)}/$failHash.flac',
        );

        // dry_run must still return empty failed_files
        final dryRes = await bridge.executeCommand('cas.prune_orphans', {
          'dry_run': true,
        });
        expect(dryRes['code'], equals(200));
        expect(dryRes['data']['failed_files'], isEmpty);

        final pruneRes = await bridge.executeCommand('cas.prune_orphans', {
          'dry_run': false,
        });
        expect(pruneRes['code'], equals(200));
        final pruneData = pruneRes['data'] as Map<String, dynamic>;
        expect(pruneData['deleted_count'], equals(expectedSucceeded));
        expect(pruneData['freed_bytes'], equals(expectedFreed));

        final deletedOrphans = (pruneData['orphans'] as List)
            .cast<Map<String, dynamic>>();
        expect(deletedOrphans.any((o) => o['file_hash'] == failHash), isFalse);

        final failedFiles = (pruneData['failed_files'] as List)
            .cast<Map<String, dynamic>>();
        expect(failedFiles, hasLength(1));
        expect(failedFiles.first['file_hash'], equals(failHash));
        expect(failedFiles.first['source'], equals(failTarget['source']));
        expect(failedFiles.first['stage'], equals('remove'));
        expect(failedFiles.first['reason'], equals('Permission denied'));
        expect(failedFiles.first['path'], contains(failHash));

        // Failed orphan remains on follow-up inspection
        final afterRes = await bridge.executeCommand('cas.prune_orphans', {
          'dry_run': true,
        });
        final remaining = (afterRes['data']['orphans'] as List)
            .cast<Map<String, dynamic>>();
        expect(remaining.any((o) => o['file_hash'] == failHash), isTrue);
      },
    );
  });

  group('Stage 03c Review Remediation Regression Tests', () {
    test('splitArtist zero-match early return records validated aliases_to_record', () async {
      final bridge = MockLyraBridge();
      await bridge.initialize();
      addTearDown(bridge.dispose);

      final src = await bridge.executeCommand('CreateArtist', {
        'name': 'Orphan Source Artist',
      });
      final srcId = src['data']['id'] as String;
      final tgt = await bridge.executeCommand('CreateArtist', {
        'name': 'Alias Target Artist',
      });
      final tgtId = tgt['data']['id'] as String;

      final res = await bridge.executeCommand('artist.split', {
        'source_artist_id': srcId,
        'targets': [
          {'artist_id': tgtId},
        ],
        'aliases_to_record': [
          {'artist_id': tgtId, 'alias_name': 'ATA Legacy'},
        ],
      });
      expect(res['code'], equals(200));
      expect(res['data']['affected_track_count'], equals(0));
      expect(res['data']['source_deleted'], isFalse);
      expect(res['data']['aliases_added'], equals(['ATA Legacy']));

      final aliases = await bridge.executeCommand('artist.list_aliases', {
        'artist_id': tgtId,
      });
      final list = (aliases['data']['aliases'] as List).cast<Map<String, dynamic>>();
      expect(list.any((a) => a['alias_name'] == 'ATA Legacy'), isTrue);
    });

    test('splitArtist rejects self-aliases with 400 InvalidValue', () async {
      final bridge = MockLyraBridge();
      await bridge.initialize();
      addTearDown(bridge.dispose);

      final tgt = await bridge.executeCommand('CreateArtist', {
        'name': 'Canonical Artist',
      });
      final tgtId = tgt['data']['id'] as String;

      final res = await bridge.executeCommand('artist.split', {
        'source_artist_id': 'art-001',
        'targets': [
          {'artist_id': tgtId},
        ],
        'aliases_to_record': [
          {'artist_id': tgtId, 'alias_name': 'canonical artist'},
        ],
      });
      expect(res['code'], equals(400));
      expect((res['error'] as Map)['type'], equals('InvalidValue'));
    });

    test('splitArtist preserves source artist when non-track alias reference exists', () async {
      final bridge = MockLyraBridge();
      await bridge.initialize();
      addTearDown(bridge.dispose);

      final src = await bridge.executeCommand('CreateArtist', {
        'name': 'Solo With Alias',
      });
      final srcId = src['data']['id'] as String;
      await bridge.executeCommand('artist.add_alias', {
        'artist_id': srcId,
        'alias_name': 'SWA Alt',
      });
      final tgt = await bridge.executeCommand('CreateArtist', {
        'name': 'New Solo Artist',
      });
      final tgtId = tgt['data']['id'] as String;
      await bridge.executeCommand('AddTrackArtist', {
        'track_id': 'trk-001',
        'artist_id': srcId,
        'role': 'featured',
      });

      final res = await bridge.executeCommand('artist.split', {
        'source_artist_id': srcId,
        'targets': [
          {'artist_id': tgtId},
        ],
        'track_ids': ['trk-001'],
        'delete_source_if_empty': true,
      });
      expect(res['code'], equals(200));
      expect(res['data']['affected_track_count'], equals(1));
      expect(res['data']['source_deleted'], isFalse);

      final stillThere = await bridge.executeCommand('GetArtist', {'id': srcId});
      expect(stillThere['code'], equals(200));
    });

    test('artist.preview_merge reports position-tie-break conflicts when prefer_target_role_on_conflict is false', () async {
      final bridge = MockLyraBridge();
      await bridge.initialize();
      addTearDown(bridge.dispose);

      final src = await bridge.executeCommand('CreateArtist', {
        'name': 'Better Pos Source',
      });
      final srcId = src['data']['id'] as String;
      await bridge.executeCommand('track.set_artists', {
        'track_id': 'trk-001',
        'artists': [
          {'artist_id': 'art-002', 'role': 'main', 'position': 2},
          {'artist_id': srcId, 'role': 'main', 'position': 0},
        ],
      });

      final res = await bridge.executeCommand('artist.preview_merge', {
        'target_artist_id': 'art-002',
        'source_artist_ids': [srcId],
        'prefer_target_role_on_conflict': false,
      });
      expect(res['code'], equals(200));
      final conflicts = (res['data']['role_conflicts'] as List)
          .cast<Map<String, dynamic>>();
      expect(conflicts, hasLength(1));
      expect(conflicts.first['track_id'], equals('trk-001'));
      expect(conflicts.first['target_position'], equals(2));
      expect(conflicts.first['source_position'], equals(0));
      expect(conflicts.first['resolved_position'], equals(0));
    });

    test('CreateArtist and UpdateArtist trim Unicode whitespace and reject whitespace-only external IDs', () async {
      final bridge = MockLyraBridge();
      await bridge.initialize();
      addTearDown(bridge.dispose);

      final badCreate = await bridge.executeCommand('CreateArtist', {
        'name': 'Valid Name',
        'spotify_id': '  \u3000  ',
      });
      expect(badCreate['code'], equals(400));
      expect((badCreate['error'] as Map)['type'], equals('InvalidValue'));

      final created = await bridge.executeCommand('CreateArtist', {
        'name': 'Trimmed Artist',
        'spotify_id': '  sp-123  ',
      });
      expect(created['code'], equals(201));
      final fetched = await bridge.executeCommand('GetArtist', {
        'id': created['data']['id'],
      });
      expect(fetched['data']['spotify_id'], equals('sp-123'));

      final emptyUpdate = await bridge.executeCommand('UpdateArtist', {
        'id': created['data']['id'],
      });
      expect(emptyUpdate['code'], equals(400));
      expect((emptyUpdate['error'] as Map)['type'], equals('InvalidValue'));
      expect(
        (emptyUpdate['error'] as Map)['message'],
        equals('No fields provided to update.'),
      );
    });

    test('GetArtistsByName rejects names that normalize to empty', () async {
      final bridge = MockLyraBridge();
      await bridge.initialize();
      addTearDown(bridge.dispose);

      final res = await bridge.executeCommand('GetArtistsByName', {
        'name': '\uFEFF',
      });
      expect(res['code'], equals(400));
      expect((res['error'] as Map)['type'], equals('InvalidValue'));
    });

    test('CreateTrack rejects out-of-range duration_ms with 400 OutOfRange', () async {
      final bridge = MockLyraBridge();
      await bridge.initialize();
      addTearDown(bridge.dispose);

      final res = await bridge.executeCommand('CreateTrack', {
        'pcm_hash': 'a' * 64,
        'title': 'Bad Duration',
        'duration_ms': -1,
      });
      expect(res['code'], equals(400));
      expect((res['error'] as Map)['type'], equals('OutOfRange'));
    });

    test('GetAlbumTracks rejects malformed album_id when strictUuidValidation is enabled', () async {
      final bridge = MockLyraBridge(strictUuidValidation: true);
      await bridge.initialize();
      addTearDown(bridge.dispose);

      final res = await bridge.executeCommand('GetAlbumTracks', {
        'album_id': 'not-a-uuid',
      });
      expect(res['code'], equals(400));
      expect((res['error'] as Map)['type'], equals('InvalidValue'));
    });
  });
}
