// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:ui/core/bridge/lyra_bridge.dart';
import 'package:ui/core/bridge/mock_lyra_bridge.dart';
import 'package:ui/core/repositories/repositories.dart';
import 'package:ui/features/models/tag.dart';
import 'package:ui/features/services/core_music_service.dart';

void main() {
  group('Entity CRUD, Tag & Work linking (Bridge + Repositories + Service)', () {
    late MockLyraBridge bridge;
    late CoreMusicService service;

    setUp(() async {
      bridge = MockLyraBridge();
      await bridge.initialize(forceMock: true);
      service = CoreMusicService(bridge: bridge);
    });

    tearDown(() async {
      await bridge.dispose();
    });

    test('Playlist update persists title and description', () async {
      final created = await service.createPlaylist(
        title: 'Original Playlist',
        description: 'Old notes',
      );
      final updated = await service.updatePlaylist(
        created.copyWith(title: 'Renamed Playlist', description: 'New notes'),
      );
      expect(updated.id, created.id);
      expect(updated.title, 'Renamed Playlist');
      expect(updated.description, 'New notes');

      final reloaded = (await service.getPlaylists()).firstWhere(
        (p) => p.id == created.id,
      );
      expect(reloaded.title, 'Renamed Playlist');
      expect(reloaded.description, 'New notes');
    });

    test(
      'Album create, update, delete preserves tracks & audio and returns 404 on missing',
      () async {
        final tracksBefore = await service.getTracks();
        final album = await service.createAlbum(
          title: 'Kind of Blue (Remaster)',
          releaseYear: 1959,
        );
        expect(album.id, isNotEmpty);
        expect(album.title, 'Kind of Blue (Remaster)');
        expect(album.releaseYear, 1959);

        final updated = await service.updateAlbum(
          album.copyWith(title: 'Kind of Blue (Mono)', releaseYear: 1960),
        );
        expect(updated.title, 'Kind of Blue (Mono)');
        expect(updated.releaseYear, 1960);

        // Assign a tag to the album, then delete the album and confirm tag link cleanup.
        final tags = await service.getTags();
        final tag = tags.first;
        await service.assignTag(
          entityId: album.id,
          tagId: tag.id,
          entityType: 'album',
        );
        expect(
          (await service.getTagEntities(
            tag.id,
            entityType: 'album',
          )).any((e) => e.entityId == album.id),
          isTrue,
        );

        await service.deleteAlbum(album.id);
        expect(
          (await service.getAlbums()).any((a) => a.id == album.id),
          isFalse,
        );
        expect(
          (await service.getTagEntities(
            tag.id,
            entityType: 'album',
          )).any((e) => e.entityId == album.id),
          isFalse,
        );
        // Tracks & audio must remain preserved.
        final tracksAfter = await service.getTracks();
        expect(tracksAfter.length, tracksBefore.length);

        // Deleting a non-existent album returns HTTP 404 AlbumNotFound.
        await expectLater(
          () => service.deleteAlbum('alb-does-not-exist'),
          throwsA(
            isA<LyraBridgeException>()
                .having((e) => e.code, 'code', 404)
                .having(
                  (e) => (e.details?['error'] as Map?)?['type'],
                  'error.type',
                  'AlbumNotFound',
                ),
          ),
        );
      },
    );

    test(
      'Artist create, update, delete preserves tracks & albums and returns 404 on missing',
      () async {
        final tracksBefore = await service.getTracks();
        final albumsBefore = await service.getAlbums();

        final artist = await service.createArtist(name: 'Bill Evans');
        expect(artist.id, isNotEmpty);
        expect(artist.name, 'Bill Evans');

        final updated = await service.updateArtist(
          artist.copyWith(name: 'Bill Evans Trio'),
        );
        expect(updated.name, 'Bill Evans Trio');

        await service.deleteArtist(artist.id);
        expect(
          (await service.getArtists()).any((a) => a.id == artist.id),
          isFalse,
        );
        expect((await service.getTracks()).length, tracksBefore.length);
        expect((await service.getAlbums()).length, albumsBefore.length);

        // Delete a seeded artist and ensure tracks are preserved.
        final seededArtist = (await service.getArtists()).first;
        await service.deleteArtist(seededArtist.id);
        expect((await service.getTracks()).length, tracksBefore.length);

        await expectLater(
          () => service.deleteArtist('art-does-not-exist'),
          throwsA(
            isA<LyraBridgeException>()
                .having((e) => e.code, 'code', 404)
                .having(
                  (e) => (e.details?['error'] as Map?)?['type'],
                  'error.type',
                  'ArtistNotFound',
                ),
          ),
        );
      },
    );

    test(
      'Work create, update, delete unlinks tracks without deleting tracks and returns 404 on missing',
      () async {
        final tracksBefore = await service.getTracks();
        final targetTrack = tracksBefore.first;

        final work = await service.createWork(
          title: 'Waltz for Debby',
          compositionStartYear: 1956,
          composer: 'Bill Evans',
        );
        expect(work.id, isNotEmpty);
        expect(work.title, 'Waltz for Debby');

        final updatedWork = await service.updateWork(
          work.copyWith(title: 'Waltz for Debby (Revised)'),
        );
        expect(updatedWork.title, 'Waltz for Debby (Revised)');

        // Link track to this work, then delete the work -> track remains with workId == null.
        final linked = await service.updateTrackWork(targetTrack.id, work.id);
        expect(linked.workId, work.id);
        expect(linked.workTitle, 'Waltz for Debby (Revised)');

        await service.deleteWork(work.id);
        expect((await service.getWorks()).any((w) => w.id == work.id), isFalse);

        final tracksAfter = await service.getTracks();
        expect(tracksAfter.length, tracksBefore.length);
        final unlinkedTrack = tracksAfter.firstWhere(
          (t) => t.id == targetTrack.id,
        );
        expect(unlinkedTrack.workId, isNull);
        expect(unlinkedTrack.workTitle, isNull);

        await expectLater(
          () => service.deleteWork('wrk-does-not-exist'),
          throwsA(
            isA<LyraBridgeException>()
                .having((e) => e.code, 'code', 404)
                .having(
                  (e) => (e.details?['error'] as Map?)?['type'],
                  'error.type',
                  'WorkNotFound',
                ),
          ),
        );
      },
    );

    test(
      'tag.update validates inputs, updates name/category, and handles errors',
      () async {
        final tag = await service.createTag(
          name: 'Late Night',
          category: 'mood',
        );

        final renamed = await service.updateTag(
          id: tag.id,
          name: 'Midnight Jazz',
        );
        expect(renamed.id, tag.id);
        expect(renamed.name, 'Midnight Jazz');
        expect(renamed.category, 'mood');

        final recategorized = await service.updateTag(
          id: tag.id,
          category: 'atmosphere',
        );
        expect(recategorized.name, 'Midnight Jazz');
        expect(recategorized.category, 'atmosphere');

        // Missing both name and category -> 400 InvalidValue.
        final noFieldsResp = await bridge.executeCommand('tag.update', {
          'id': tag.id,
        });
        expect(noFieldsResp['code'], 400);
        expect((noFieldsResp['error'] as Map)['type'], 'InvalidValue');

        // Null or empty name -> 400 InvalidValue.
        final nullNameResp = await bridge.executeCommand('tag.update', {
          'id': tag.id,
          'name': null,
        });
        expect(nullNameResp['code'], 400);
        expect((nullNameResp['error'] as Map)['type'], 'InvalidValue');

        final emptyNameResp = await bridge.executeCommand('tag.update', {
          'id': tag.id,
          'name': '   ',
        });
        expect(emptyNameResp['code'], 400);
        expect((emptyNameResp['error'] as Map)['type'], 'InvalidValue');

        // Non-existent tag -> 404 TagNotFound.
        await expectLater(
          () => service.updateTag(id: 'tag-missing', name: 'Nope'),
          throwsA(
            isA<LyraBridgeException>()
                .having((e) => e.code, 'code', 404)
                .having(
                  (e) => (e.details?['error'] as Map?)?['type'],
                  'error.type',
                  'TagNotFound',
                ),
          ),
        );
      },
    );

    test(
      'tag.assign, tag.remove, tag.get_entity_tags, and tag.get_entities',
      () async {
        final tag = await service.createTag(
          name: 'Reference',
          category: 'audio',
        );
        final track = (await service.getTracks()).first;
        final album = (await service.getAlbums()).first;
        final artist = (await service.getArtists()).first;
        final playlist = (await service.getPlaylists()).first;
        final work = (await service.getWorks()).first;

        await service.assignTag(
          entityId: track.id,
          tagId: tag.id,
          entityType: 'track',
        );
        await service.assignTag(
          entityId: album.id,
          tagId: tag.id,
          entityType: 'album',
        );
        await service.assignTag(
          entityId: artist.id,
          tagId: tag.id,
          entityType: 'artist',
        );
        await service.assignTag(
          entityId: playlist.id,
          tagId: tag.id,
          entityType: 'playlist',
        );
        await service.assignTag(
          entityId: work.id,
          tagId: tag.id,
          entityType: 'work',
        );

        final trackTags = await service.getEntityTags(
          track.id,
          entityType: 'track',
        );
        expect(trackTags.any((t) => t.id == tag.id), isTrue);

        final allTagged = await service.getTagEntities(tag.id);
        expect(allTagged.length, 5);
        expect(allTagged.map((e) => e.entityType).toList(), [
          'album',
          'artist',
          'playlist',
          'track',
          'work',
        ]);

        final onlyAlbums = await service.getTagEntities(
          tag.id,
          entityType: 'album',
        );
        expect(onlyAlbums, [
          TagEntityRef(entityId: album.id, entityType: 'album'),
        ]);

        await service.removeTag(
          entityId: track.id,
          tagId: tag.id,
          entityType: 'track',
        );
        final afterRemove = await service.getTagEntities(
          tag.id,
          entityType: 'track',
        );
        expect(afterRemove, isEmpty);

        // Unknown tag_id -> 404 TagNotFound.
        await expectLater(
          () => service.getTagEntities('tag-unknown'),
          throwsA(
            isA<LyraBridgeException>().having((e) => e.code, 'code', 404),
          ),
        );

        // Invalid entity_type -> 400 InvalidValue.
        final invalidTypeResp = await bridge.executeCommand(
          'tag.get_entities',
          {'tag_id': tag.id, 'entity_type': 'invalid_type'},
        );
        expect(invalidTypeResp['code'], 400);
        expect((invalidTypeResp['error'] as Map)['type'], 'InvalidValue');
      },
    );

    test(
      'Track Work link/unlink via updateTrack(clearWork: true) and updateTrackWork',
      () async {
        final track = (await service.getTracks()).first;
        final work = (await service.getWorks()).first;

        // Link via updateTrackWork
        final linked = await service.updateTrackWork(track.id, work.id);
        expect(linked.workId, work.id);
        expect(linked.workTitle, work.title);

        // Unlink via updateTrack(clearWork: true)
        final unlinkedViaFlag = await service.updateTrack(
          linked,
          clearWork: true,
        );
        expect(unlinkedViaFlag.workId, isNull);
        expect(unlinkedViaFlag.workTitle, isNull);

        // Re-link and unlink via updateTrackWork(trackId, null)
        await service.updateTrackWork(track.id, work.id);
        final unlinkedDirect = await service.updateTrackWork(track.id, null);
        expect(unlinkedDirect.workId, isNull);
        expect(unlinkedDirect.workTitle, isNull);

        // Non-existent work_id -> 404 WorkNotFound.
        await expectLater(
          () => service.updateTrackWork(track.id, 'wrk-missing'),
          throwsA(
            isA<LyraBridgeException>().having((e) => e.code, 'code', 404),
          ),
        );

        // Empty string work_id -> 400 InvalidValue (not null).
        final emptyWorkResp = await bridge.executeCommand('UpdateTrack', {
          'id': track.id,
          'work_id': '',
        });
        expect(emptyWorkResp['code'], 400);
        expect((emptyWorkResp['error'] as Map)['type'], 'InvalidValue');
      },
    );

    test(
      'TrackRepository.updateTrack sends explicit work_id: null only when clearWork is true',
      () async {
        Map<String, dynamic>? captured;
        final trackRepo = TrackRepository(bridge);
        final original = (await trackRepo.listTracks()).first;

        bridge.registerMockHandler('UpdateTrack', (params) {
          captured = Map<String, dynamic>.from(params);
          return {
            'code': 200,
            'status': 'success',
            'data': {
              'id': original.id,
              'title': original.title,
              'pcm_hash': original.pcmHash,
            },
          };
        });

        await trackRepo.updateTrack(original, clearWork: true);
        expect(captured, isNotNull);
        expect(captured!.containsKey('work_id'), isTrue);
        expect(captured!['work_id'], isNull);
      },
    );
  });
}
