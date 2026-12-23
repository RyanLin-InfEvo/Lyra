// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:ui/core/bridge/lyra_bridge.dart';
import 'package:ui/core/bridge/mock_lyra_bridge.dart';
import 'package:ui/core/repositories/image_repository.dart';
import 'package:ui/features/models/cover_tile_set.dart';
import 'package:ui/features/models/image_asset.dart';
import 'package:ui/features/services/core_music_service.dart';

void main() {
  group('Models: ImageAsset, CoverTileSet, ImagePage', () {
    test('ImageAsset parses and serializes isCustom and referenceCount', () {
      final asset = ImageAsset.fromJson({
        'image_hash': 'hash-img-1',
        'file_hash': 'hash-file-1',
        'width': 1200,
        'height': 1200,
        'dominant_color': '#1E3A8A',
        'role': 'front',
        'mime_type': 'image/png',
        'file_size': 204800,
        'path': '/cas/objects/ha/sh/hash-file-1.png',
        'is_custom': true,
        'reference_count': 3,
      });

      expect(asset.imageHash, 'hash-img-1');
      expect(asset.isCustom, isTrue);
      expect(asset.referenceCount, 3);
      expect(asset.role, 'front');
      expect(asset.dominantColor, '#1E3A8A');

      final json = asset.toJson();
      expect(json['is_custom'], isTrue);
      expect(json['reference_count'], 3);
      expect(ImageAsset.fromJson(json), equals(asset));
    });

    test('CoverTileSet parses custom, mosaic, and empty payloads', () {
      final custom = CoverTileSet.fromJson({
        'entity_id': 'pl-001',
        'entity_type': 'playlist',
        'mode': 'custom',
        'primary': {
          'image_hash': 'img-1',
          'file_hash': 'file-1',
          'dominant_color': '#112233',
          'role': 'front',
          'is_custom': true,
        },
        'tiles': [
          {
            'image_hash': 'img-1',
            'file_hash': 'file-1',
            'dominant_color': '#112233',
            'role': 'front',
            'is_custom': true,
          },
        ],
      });
      expect(custom.isCustom, isTrue);
      expect(custom.isMosaic, isFalse);
      expect(custom.isEmpty, isFalse);
      expect(custom.primary?.imageHash, 'img-1');
      expect(custom.tiles, hasLength(1));
      expect(CoverTileSet.fromJson(custom.toJson()), equals(custom));

      final empty = CoverTileSet.fromJson({
        'entity_id': 'pl-empty',
        'entity_type': 'playlist',
        'mode': 'empty',
        'primary': null,
        'tiles': <dynamic>[],
      });
      expect(empty.isEmpty, isTrue);
      expect(empty.primary, isNull);
      expect(empty.tiles, isEmpty);
    });

    test('ImagePage parses pagination metadata and hasMore', () {
      final page = ImagePage.fromJson({
        'items': [
          {'image_hash': 'a', 'file_hash': 'fa', 'reference_count': 2},
          {'image_hash': 'b', 'file_hash': 'fb', 'reference_count': 0},
        ],
        'total': 5,
        'offset': 0,
        'limit': 2,
      });
      expect(page.items, hasLength(2));
      expect(page.total, 5);
      expect(page.offset, 0);
      expect(page.limit, 2);
      expect(page.hasMore, isTrue);
      expect(ImagePage.fromJson(page.toJson()), equals(page));
    });
  });

  group('MockLyraBridge Cover Art & Image Management RPCs', () {
    late MockLyraBridge bridge;

    setUp(() async {
      bridge = MockLyraBridge();
      await bridge.initialize();
    });

    tearDown(() async {
      await bridge.dispose();
    });

    test(
      'IngestImage ingests valid images, deduplicates, and rejects non-images',
      () async {
        final res1 = await bridge.executeCommand('IngestImage', {
          'source_path': '/tmp/cover_art.png',
          'source_type': 'local_import',
          'note': 'front sleeve scan',
        });
        expect(res1['code'], 200);
        final data1 = res1['data'] as Map<String, dynamic>;
        expect(data1['image_hash'], isA<String>());
        expect((data1['image_hash'] as String).length, 64);
        expect(data1['mime_type'], 'image/png');
        expect(data1['width'], greaterThan(0));
        expect(data1['height'], greaterThan(0));
        expect(data1['dominant_color'], startsWith('#'));

        // Re-ingesting the same path deduplicates to the same image_hash.
        final res2 = await bridge.executeCommand('IngestImage', {
          'source_path': '/tmp/cover_art.png',
        });
        expect(res2['code'], 200);
        expect(res2['data']['image_hash'], data1['image_hash']);

        // Non-image file fails fast with 400 InvalidValue.
        final badFormat = await bridge.executeCommand('IngestImage', {
          'source_path': '/tmp/not_an_image.txt',
        });
        expect(badFormat['code'], 400);
        expect(badFormat['error']['type'], 'InvalidValue');

        // Missing source_path fails with 400 MissingParameter.
        final missingPath = await bridge.executeCommand('IngestImage', {});
        expect(missingPath['code'], 400);
        expect(missingPath['error']['type'], 'MissingParameter');
      },
    );

    test(
      'SetEntityImage & UnlinkEntityImage enforce roles, replace semantics, and errors',
      () async {
        final ing1 = await bridge.executeCommand('IngestImage', {
          'source_path': '/tmp/pl_cover_a.jpg',
        });
        final ing2 = await bridge.executeCommand('IngestImage', {
          'source_path': '/tmp/pl_cover_b.webp',
        });
        final hash1 = ing1['data']['image_hash'] as String;
        final hash2 = ing2['data']['image_hash'] as String;

        // Set single-slot role `front` on playlist pl-001 (replace_role defaults to true).
        final set1 = await bridge.executeCommand('SetEntityImage', {
          'entity_id': 'pl-001',
          'image_hash': hash1,
          'role': 'front',
        });
        expect(set1['code'], 200);
        expect(set1['data']['role'], 'front');
        expect(set1['data']['image_hash'], hash1);

        // Replacing `front` with hash2 leaves only 1 `front` link.
        final set2 = await bridge.executeCommand('SetEntityImage', {
          'entity_id': 'pl-001',
          'image_hash': hash2,
          'role': 'front',
        });
        expect(set2['code'], 200);
        final frontImgs = await bridge.executeCommand('GetEntityImages', {
          'entity_id': 'pl-001',
          'role': 'front',
        });
        expect((frontImgs['data'] as List).length, 1);
        expect(frontImgs['data'][0]['image_hash'], hash2);

        // Multi-slot role `leaflet` defaults replace_role=false -> accumulates both.
        await bridge.executeCommand('SetEntityImage', {
          'entity_id': 'pl-001',
          'image_hash': hash1,
          'role': 'leaflet',
        });
        await bridge.executeCommand('SetEntityImage', {
          'entity_id': 'pl-001',
          'image_hash': hash2,
          'role': 'leaflet',
        });
        final leaflets = await bridge.executeCommand('GetEntityImages', {
          'entity_id': 'pl-001',
          'role': 'leaflet',
        });
        expect((leaflets['data'] as List).length, 2);

        // Unlink by role removes both leaflets.
        final unlinkLeaflets = await bridge.executeCommand(
          'UnlinkEntityImage',
          {'entity_id': 'pl-001', 'role': 'leaflet'},
        );
        expect(unlinkLeaflets['code'], 200);
        expect(unlinkLeaflets['data']['removed_count'], 2);

        // Unlinking again returns 404 RelationNotFound.
        final unlinkAgain = await bridge.executeCommand('UnlinkEntityImage', {
          'entity_id': 'pl-001',
          'role': 'leaflet',
        });
        expect(unlinkAgain['code'], 404);
        expect(unlinkAgain['error']['type'], 'RelationNotFound');

        // Error matrix checks.
        final badRole = await bridge.executeCommand('SetEntityImage', {
          'entity_id': 'pl-001',
          'image_hash': hash1,
          'role': 'not_a_real_role',
        });
        expect(badRole['code'], 400);
        expect(badRole['error']['type'], 'InvalidValue');

        final missingEntity = await bridge.executeCommand('SetEntityImage', {
          'entity_id': 'missing-entity',
          'image_hash': hash1,
          'role': 'front',
        });
        expect(missingEntity['code'], 404);
        expect(missingEntity['error']['type'], 'EntityNotFound');

        final missingImage = await bridge.executeCommand('SetEntityImage', {
          'entity_id': 'pl-001',
          'image_hash': 'nonexistent-image-hash',
          'role': 'front',
        });
        expect(missingImage['code'], 404);
        expect(missingImage['error']['type'], 'NotFound');

        final missingUnlinkFilter = await bridge.executeCommand(
          'UnlinkEntityImage',
          {'entity_id': 'pl-001'},
        );
        expect(missingUnlinkFilter['code'], 400);
        expect(missingUnlinkFilter['error']['type'], 'MissingParameter');
      },
    );

    test(
      'ListImages paginates all images and supports entity_id candidate scoping',
      () async {
        final allRes = await bridge.executeCommand('ListImages', {
          'offset': 0,
          'limit': 3,
        });
        expect(allRes['code'], 200);
        final allData = allRes['data'] as Map<String, dynamic>;
        expect((allData['items'] as List).length, 3);
        expect(allData['total'], greaterThanOrEqualTo(6));
        expect(allData['items'][0]['reference_count'], isA<int>());

        // Scoped to playlist pl-001 returns candidate images from its tracks' albums.
        final plCandidates = await bridge.executeCommand('ListImages', {
          'entity_id': 'pl-001',
        });
        expect(plCandidates['code'], 200);
        expect((plCandidates['data']['items'] as List), isNotEmpty);

        // Missing entity returns 404 EntityNotFound.
        final missingRes = await bridge.executeCommand('ListImages', {
          'entity_id': 'no-such-entity',
        });
        expect(missingRes['code'], 404);
        expect(missingRes['error']['type'], 'EntityNotFound');
      },
    );

    test(
      'GetTagCover resolves custom cover vs fallback and returns TagNotFound',
      () async {
        final missingTag = await bridge.executeCommand('GetTagCover', {
          'tag_id': 'tag-missing',
        });
        expect(missingTag['code'], 404);
        expect(missingTag['error']['type'], 'TagNotFound');

        // Seeded tag-001 has tagged entities -> fallback cover with is_custom: false.
        final fallbackRes = await bridge.executeCommand('GetTagCover', {
          'tag_id': 'tag-001',
        });
        expect(fallbackRes['code'], 200);
        expect(fallbackRes['data']['is_custom'], isFalse);
        expect(fallbackRes['data']['dominant_color'], isA<String>());

        // Attach a custom cover to tag-001 -> is_custom: true.
        final ing = await bridge.executeCommand('IngestImage', {
          'source_path': '/tmp/tag_custom.png',
        });
        final hash = ing['data']['image_hash'] as String;
        await bridge.executeCommand('SetEntityImage', {
          'entity_id': 'tag-001',
          'image_hash': hash,
          'role': 'front',
        });

        final customRes = await bridge.executeCommand('GetTagCover', {
          'tag_id': 'tag-001',
        });
        expect(customRes['code'], 200);
        expect(customRes['data']['image_hash'], hash);
        expect(customRes['data']['is_custom'], isTrue);
      },
    );

    test(
      'GetCollectionCoverTiles supports mosaic, custom, empty, and validation',
      () async {
        // Seeded playlist pl-001 has no custom cover -> mosaic mode with distinct tiles.
        final mosaicRes = await bridge.executeCommand(
          'GetCollectionCoverTiles',
          {'entity_id': 'pl-001', 'max_tiles': 4},
        );
        expect(mosaicRes['code'], 200);
        final mosaicData = mosaicRes['data'] as Map<String, dynamic>;
        expect(mosaicData['entity_id'], 'pl-001');
        expect(mosaicData['entity_type'], 'playlist');
        expect(mosaicData['mode'], 'mosaic');
        expect(mosaicData['primary'], isNotNull);
        final tiles = mosaicData['tiles'] as List;
        expect(tiles, isNotEmpty);
        expect(tiles.length, lessThanOrEqualTo(4));
        final hashes = tiles.map((t) => t['image_hash']).toSet();
        expect(hashes.length, tiles.length);

        // Setting a custom cover switches mode to `custom` with 1 tile.
        final ing = await bridge.executeCommand('IngestImage', {
          'source_path': '/tmp/pl_custom_tile.jpg',
        });
        final customHash = ing['data']['image_hash'] as String;
        await bridge.executeCommand('SetEntityImage', {
          'entity_id': 'pl-001',
          'image_hash': customHash,
          'role': 'front',
        });
        final customRes = await bridge.executeCommand(
          'GetCollectionCoverTiles',
          {'entity_id': 'pl-001'},
        );
        expect(customRes['code'], 200);
        expect(customRes['data']['mode'], 'custom');
        expect(customRes['data']['primary']['image_hash'], customHash);
        expect((customRes['data']['tiles'] as List).length, 1);

        // Newly created empty playlist returns mode `empty`.
        final createdPl = await bridge.executeCommand('CreatePlaylist', {
          'title': 'Empty Collection',
        });
        final emptyPlId = createdPl['data']['id'] as String;
        final emptyRes = await bridge.executeCommand(
          'GetCollectionCoverTiles',
          {'entity_id': emptyPlId},
        );
        expect(emptyRes['code'], 200);
        expect(emptyRes['data']['mode'], 'empty');
        expect(emptyRes['data']['primary'], isNull);
        expect(emptyRes['data']['tiles'], isEmpty);

        // Unsupported entity type (`track`) returns 400 InvalidValue.
        final trackRes = await bridge.executeCommand(
          'GetCollectionCoverTiles',
          {'entity_id': 'trk-001'},
        );
        expect(trackRes['code'], 400);
        expect(trackRes['error']['type'], 'InvalidValue');

        // Missing entity returns 404 EntityNotFound.
        final missingRes = await bridge.executeCommand(
          'GetCollectionCoverTiles',
          {'entity_id': 'nonexistent-id'},
        );
        expect(missingRes['code'], 404);
        expect(missingRes['error']['type'], 'EntityNotFound');
      },
    );

    test(
      'Existing cover RPCs include dominant_color, role, and is_custom',
      () async {
        final albumCover = await bridge.executeCommand('GetAlbumCover', {
          'album_id': 'alb-001',
        });
        expect(albumCover['code'], 200);
        expect(albumCover['data']['dominant_color'], isNotEmpty);
        expect(albumCover['data']['role'], 'front');
        expect(albumCover['data']['is_custom'], isTrue);

        final trackCover = await bridge.executeCommand('GetTrackCover', {
          'track_id': 'trk-001',
        });
        expect(trackCover['code'], 200);
        expect(trackCover['data']['dominant_color'], isNotEmpty);
        expect(trackCover['data']['is_custom'], isFalse);

        final artistCover = await bridge.executeCommand('GetArtistCover', {
          'artist_id': 'art-001',
        });
        expect(artistCover['code'], 200);
        expect(artistCover['data']['role'], 'artist_avatar');
        expect(artistCover['data']['is_custom'], isTrue);

        final playlistCover = await bridge.executeCommand('GetPlaylistCover', {
          'playlist_id': 'pl-001',
        });
        expect(playlistCover['code'], 200);
        expect(playlistCover['data']['is_custom'], isFalse);
      },
    );
  });

  group('ImageRepository & CoreMusicService Cover State / Caching', () {
    late MockLyraBridge bridge;
    late ImageRepository repo;
    late CoreMusicService service;

    setUp(() async {
      bridge = MockLyraBridge();
      await bridge.initialize();
      repo = ImageRepository(bridge);
      service = CoreMusicService(bridge: bridge, imageRepository: repo);
    });

    tearDown(() async {
      service.dispose();
      await bridge.dispose();
    });

    test(
      'ImageRepository.getCollectionCoverTiles does NOT send entity_type',
      () async {
        Map<String, dynamic>? capturedParams;
        bridge.registerMockHandler('GetCollectionCoverTiles', (params) {
          capturedParams = Map<String, dynamic>.from(params);
          return {
            'code': 200,
            'status': 'success',
            'data': {
              'entity_id': params['entity_id'],
              'entity_type': 'playlist',
              'mode': 'empty',
              'primary': null,
              'tiles': <dynamic>[],
            },
          };
        });

        final tiles = await repo.getCollectionCoverTiles('pl-001', maxTiles: 6);
        expect(tiles.isEmpty, isTrue);
        expect(capturedParams, isNotNull);
        expect(capturedParams!['entity_id'], 'pl-001');
        expect(capturedParams!['max_tiles'], 6);
        expect(capturedParams!.containsKey('entity_type'), isFalse);
      },
    );

    test(
      'CoreMusicService caches CoverTileSet and invalidates + bumps coverRevision on mutations',
      () async {
        int revisionEvents = 0;
        service.coverRevision.addListener(() => revisionEvents += 1);
        final initialRev = service.coverRevision.value;

        // Fetch mosaic tiles for pl-001 (cached).
        final mosaic = await service.getCollectionCoverTiles('pl-001');
        expect(mosaic.isMosaic, isTrue);
        expect(mosaic.tiles, isNotEmpty);

        // Ingest & attach custom cover -> bumps coverRevision & invalidates cache.
        final ingested = await service.ingestImage('/tmp/service_cover.png');
        final linked = await service.setEntityImage(
          entityId: 'pl-001',
          imageHash: ingested.imageHash,
          role: 'front',
        );
        expect(linked.imageHash, ingested.imageHash);
        expect(service.coverRevision.value, initialRev + 1);
        expect(revisionEvents, 1);

        // Next fetch sees the new `custom` cover (not stale cached mosaic).
        final customTiles = await service.getCollectionCoverTiles('pl-001');
        expect(customTiles.isCustom, isTrue);
        expect(customTiles.primary?.imageHash, ingested.imageHash);

        // Unlinking cover bumps coverRevision & reverts to mosaic.
        final removed = await service.unlinkEntityImage(
          entityId: 'pl-001',
          role: 'front',
        );
        expect(removed, 1);
        expect(service.coverRevision.value, initialRev + 2);

        final revertedTiles = await service.getCollectionCoverTiles('pl-001');
        expect(revertedTiles.isMosaic, isTrue);
      },
    );

    test(
      'Playlist, tag, and entity mutations increment coverRevision',
      () async {
        int rev = service.coverRevision.value;

        final tag = await service.createTag(name: 'Late Night');
        await service.assignTag(
          entityId: 'trk-001',
          tagId: tag.id,
          entityType: 'track',
        );
        expect(service.coverRevision.value, ++rev);

        final tagCover = await service.getTagCover(tag.id);
        expect(tagCover, isNotNull);

        await service.removeTag(
          entityId: 'trk-001',
          tagId: tag.id,
          entityType: 'track',
        );
        expect(service.coverRevision.value, ++rev);

        await service.deleteTag(tag.id);
        expect(service.coverRevision.value, ++rev);

        await service.addTrackToPlaylist('pl-001', 'trk-005');
        expect(service.coverRevision.value, ++rev);

        await service.reorderPlaylistTracks('pl-001', 0, 2);
        expect(service.coverRevision.value, ++rev);

        await service.removeTrackFromPlaylist('pl-001', 'trk-005');
        expect(service.coverRevision.value, ++rev);
      },
    );

    test(
      'Transient 500 error in getCollectionCoverTiles is not cached',
      () async {
        int calls = 0;
        bridge.registerMockHandler('GetCollectionCoverTiles', (params) {
          calls += 1;
          if (calls == 1) {
            return {
              'code': 500,
              'status': 'error',
              'error': {'type': 'InternalError', 'message': 'transient'},
            };
          }
          return {
            'code': 200,
            'status': 'success',
            'data': {
              'entity_id': params['entity_id'],
              'entity_type': 'playlist',
              'mode': 'custom',
              'primary': {
                'image_hash': 'img-recovered',
                'file_hash': 'file-recovered',
                'dominant_color': '#112233',
                'role': 'front',
                'is_custom': true,
              },
              'tiles': [
                {
                  'image_hash': 'img-recovered',
                  'file_hash': 'file-recovered',
                  'dominant_color': '#112233',
                  'role': 'front',
                  'is_custom': true,
                },
              ],
            },
          };
        });

        final first = await service.getCollectionCoverTiles('pl-001');
        expect(first.isEmpty, isTrue);
        final second = await service.getCollectionCoverTiles('pl-001');
        expect(second.isCustom, isTrue);
        expect(second.primary?.imageHash, 'img-recovered');
        expect(calls, 2);
      },
    );

    test(
      'getImageAsset works with default MockLyraBridge ListImages',
      () async {
        final img = await service.getImageAsset('img-hash-001');
        expect(img, isNotNull);
        expect(img!.imageHash, 'img-meta-001');
        expect(img.width, 3000);
        expect(img.height, 3000);
        expect(img.dominantColor, '#1E3A8A');
        expect(img.referenceCount, greaterThanOrEqualTo(1));
      },
    );

    test(
      'ImageRepository propagates LyraBridgeException on non-404 errors',
      () async {
        bridge.registerMockHandler('GetTagCover', (_) {
          return {
            'code': 500,
            'status': 'error',
            'error': {'type': 'InternalError', 'message': 'boom'},
          };
        });

        expect(
          () => repo.getTagCover('tag-001'),
          throwsA(isA<LyraBridgeException>()),
        );
      },
    );

    test(
      'HIGH #1: overlapping mutation prevents stale cache write in _cachedCover and getCollectionCoverTiles',
      () async {
        final firstCoverCompleter = Completer<Map<String, dynamic>>();
        int coverCalls = 0;
        bridge.registerMockHandler('GetTrackCover', (_) {
          coverCalls += 1;
          if (coverCalls == 1) {
            return firstCoverCompleter.future;
          }
          return {
            'code': 200,
            'status': 'success',
            'data': {
              'image_hash': 'fresh-track-cover',
              'file_hash': 'fresh-track-file',
              'dominant_color': '#22CC88',
              'role': 'front',
              'is_custom': true,
            },
          };
        });

        final firstTilesCompleter = Completer<Map<String, dynamic>>();
        int tilesCalls = 0;
        bridge.registerMockHandler('GetCollectionCoverTiles', (params) {
          tilesCalls += 1;
          if (tilesCalls == 1) {
            return firstTilesCompleter.future;
          }
          return {
            'code': 200,
            'status': 'success',
            'data': {
              'entity_id': params['entity_id'],
              'entity_type': 'playlist',
              'mode': 'custom',
              'primary': {
                'image_hash': 'fresh-tile-cover',
                'file_hash': 'fresh-tile-file',
                'dominant_color': '#33AAFF',
                'role': 'front',
                'is_custom': true,
              },
              'tiles': [
                {
                  'image_hash': 'fresh-tile-cover',
                  'file_hash': 'fresh-tile-file',
                  'dominant_color': '#33AAFF',
                  'role': 'front',
                  'is_custom': true,
                },
              ],
            },
          };
        });

        // Start both slow in-flight reads before mutation.
        final inflightCover = service.getTrackCover('trk-001');
        final inflightTiles = service.getCollectionCoverTiles('pl-001');

        // Overlapping mutation bumps coverRevision while reads are in-flight.
        final ing = await service.ingestImage('/tmp/overlap_race.png');
        await service.setEntityImage(
          entityId: 'pl-001',
          imageHash: ing.imageHash,
          role: 'front',
        );

        // Now complete the stale in-flight reads.
        firstCoverCompleter.complete({
          'code': 200,
          'status': 'success',
          'data': {
            'image_hash': 'stale-track-cover',
            'file_hash': 'stale-track-file',
            'dominant_color': '#000000',
            'role': 'front',
            'is_custom': true,
          },
        });
        firstTilesCompleter.complete({
          'code': 200,
          'status': 'success',
          'data': {
            'entity_id': 'pl-001',
            'entity_type': 'playlist',
            'mode': 'mosaic',
            'primary': {
              'image_hash': 'stale-tile-cover',
              'file_hash': 'stale-tile-file',
              'dominant_color': '#000000',
              'role': 'front',
              'is_custom': false,
            },
            'tiles': [
              {
                'image_hash': 'stale-tile-cover',
                'file_hash': 'stale-tile-file',
                'dominant_color': '#000000',
                'role': 'front',
                'is_custom': false,
              },
            ],
          },
        });

        await inflightCover;
        await inflightTiles;

        // Subsequent reads MUST NOT get the stale cached values; they must refetch fresh data.
        final freshCover = await service.getTrackCover('trk-001');
        expect(freshCover?.imageHash, 'fresh-track-cover');
        expect(coverCalls, 2);

        final freshTiles = await service.getCollectionCoverTiles('pl-001');
        expect(freshTiles.isCustom, isTrue);
        expect(freshTiles.primary?.imageHash, 'fresh-tile-cover');
        expect(tilesCalls, 2);
      },
    );

    test(
      'HIGH #4b/c/d/e: MockLyraState Core parity for GetArtistCover, SetEntityImage PK, max_tiles null, GetTagCover fallback',
      () async {
        // #4b: GetArtistCover checks ONLY role == 'artist_avatar' for direct artist cover.
        final createdArtist = await bridge.executeCommand('CreateArtist', {
          'name': 'Banner Only Artist',
        });
        final artistId = createdArtist['data']['id'] as String;
        final bannerImg = await bridge.executeCommand('IngestImage', {
          'source_path': '/tmp/artist_banner_only.jpg',
        });
        final bannerHash = bannerImg['data']['image_hash'] as String;
        await bridge.executeCommand('SetEntityImage', {
          'entity_id': artistId,
          'image_hash': bannerHash,
          'role': 'artist_banner',
        });
        final artistCoverRes = await bridge.executeCommand('GetArtistCover', {
          'artist_id': artistId,
        });
        expect(artistCoverRes['code'], 404);
        expect(artistCoverRes['error']['type'], 'NotFound');

        // #4c: SetEntityImage enforces (entity_id, image_hash) PK uniqueness (replaces prior role for same image).
        await bridge.executeCommand('SetEntityImage', {
          'entity_id': artistId,
          'image_hash': bannerHash,
          'role': 'artist_avatar',
        });
        final artistImgs = await bridge.executeCommand('GetEntityImages', {
          'entity_id': artistId,
        });
        final imgList = artistImgs['data'] as List;
        expect(imgList.length, 1);
        expect(imgList.first['image_hash'], bannerHash);
        expect(imgList.first['role'], 'artist_avatar');

        // #4d: GetCollectionCoverTiles treats max_tiles: null as omitted (default 9).
        final nullMaxTiles = await bridge.executeCommand(
          'GetCollectionCoverTiles',
          {'entity_id': 'pl-001', 'max_tiles': null},
        );
        expect(nullMaxTiles['code'], 200);
        expect(nullMaxTiles['data']['mode'], 'mosaic');

        // #4e: GetTagCover restricts tagged fallback to track and album entities (ignores tagged artist).
        final artistOnlyTag = await bridge.executeCommand('tag.create', {
          'name': 'Artist Only Tag',
        });
        final tagId = artistOnlyTag['data']['id'] as String;
        await bridge.executeCommand('tag.assign', {
          'entity_id': artistId,
          'tag_id': tagId,
          'entity_type': 'artist',
        });
        final tagCoverRes = await bridge.executeCommand('GetTagCover', {
          'tag_id': tagId,
        });
        expect(tagCoverRes['code'], 404);
        expect(tagCoverRes['error']['type'], 'NotFound');
      },
    );

    test(
      'Follow-up #25: GetWorkCover, work tiles, ListImages search/source_label, GetEntityImages role validation, primary-role direct cover filtering',
      () async {
        // 1. GetWorkCover: missing work -> 404 WorkNotFound.
        final missingWork = await bridge.executeCommand('GetWorkCover', {
          'work_id': 'wrk-missing',
        });
        expect(missingWork['code'], 404);
        expect(missingWork['error']['type'], 'WorkNotFound');

        // Seeded work wrk-001 has tracks with covers -> fallback cover with is_custom: false.
        final workFallback = await bridge.executeCommand('GetWorkCover', {
          'work_id': 'wrk-001',
        });
        expect(workFallback['code'], 200);
        expect(workFallback['data']['is_custom'], isFalse);

        // Work collection cover tiles -> mosaic mode.
        final workTiles = await bridge.executeCommand(
          'GetCollectionCoverTiles',
          {'entity_id': 'wrk-001'},
        );
        expect(workTiles['code'], 200);
        expect(workTiles['data']['entity_type'], 'work');
        expect(workTiles['data']['mode'], 'mosaic');
        expect((workTiles['data']['tiles'] as List), isNotEmpty);

        // Custom cover on work -> custom mode & is_custom: true.
        final ing = await bridge.executeCommand('IngestImage', {
          'source_path': '/tmp/work_custom.png',
        });
        final workCoverHash = ing['data']['image_hash'] as String;
        await bridge.executeCommand('SetEntityImage', {
          'entity_id': 'wrk-001',
          'image_hash': workCoverHash,
          'role': 'front',
        });
        final workCustom = await bridge.executeCommand('GetWorkCover', {
          'work_id': 'wrk-001',
        });
        expect(workCustom['code'], 200);
        expect(workCustom['data']['image_hash'], workCoverHash);
        expect(workCustom['data']['is_custom'], isTrue);

        // 2. ListImages search + source_label.
        final allImages = await bridge.executeCommand('ListImages', {});
        expect(allImages['code'], 200);
        final firstItem = (allImages['data']['items'] as List).first as Map;
        expect(firstItem['source_label'], isA<String>());
        expect((firstItem['source_label'] as String).isNotEmpty, isTrue);

        final searchByHash = await bridge.executeCommand('ListImages', {
          'search': workCoverHash.substring(0, 12),
        });
        expect(searchByHash['code'], 200);
        expect((searchByHash['data']['items'] as List).length, 1);
        expect(searchByHash['data']['items'][0]['image_hash'], workCoverHash);

        final searchNoMatch = await bridge.executeCommand('ListImages', {
          'search': 'zzz-definitely-no-match-9999',
        });
        expect(searchNoMatch['code'], 200);
        expect((searchNoMatch['data']['items'] as List), isEmpty);

        // 3. GetEntityImages validates optional role -> 400 InvalidValue.
        final badRoleImgs = await bridge.executeCommand('GetEntityImages', {
          'entity_id': 'alb-001',
          'role': 'bogus_role',
        });
        expect(badRoleImgs['code'], 400);
        expect(badRoleImgs['error']['type'], 'InvalidValue');

        // 4. Primary-role filtering on GetAlbumCover / GetPlaylistCover / GetTagCover:
        // alb-006 only has a 'leaflet' seeded image -> GetAlbumCover must NOT treat leaflet as primary cover.
        final createdAlbum = await bridge.executeCommand('CreateAlbum', {
          'title': 'Leaflet Only Album',
        });
        final leafletAlbId = createdAlbum['data']['id'] as String;
        await bridge.executeCommand('SetEntityImage', {
          'entity_id': leafletAlbId,
          'image_hash': workCoverHash,
          'role': 'leaflet',
        });
        final leafletAlbCover = await bridge.executeCommand('GetAlbumCover', {
          'album_id': leafletAlbId,
        });
        expect(leafletAlbCover['code'], 404);
        expect(leafletAlbCover['error']['type'], 'NotFound');

        final createdPl = await bridge.executeCommand('CreatePlaylist', {
          'title': 'Back Only Playlist',
        });
        final backPlId = createdPl['data']['id'] as String;
        await bridge.executeCommand('SetEntityImage', {
          'entity_id': backPlId,
          'image_hash': workCoverHash,
          'role': 'back',
        });
        final backPlCover = await bridge.executeCommand('GetPlaylistCover', {
          'playlist_id': backPlId,
        });
        expect(backPlCover['code'], 404);
        expect(backPlCover['error']['type'], 'NotFound');

        // 5. Dart API checks: ImageAsset.sourceLabel, listImages(search: ...), getWorkCover, updateWork coverRevision.
        final page = await service.listImages(search: 'Hotel California');
        expect(page.items, isNotEmpty);
        expect(page.items.first.sourceLabel, isNotNull);
        expect(page.items.first.sourceLabel!.isNotEmpty, isTrue);

        final workCover = await service.getWorkCover('wrk-001');
        expect(workCover, isNotNull);
        expect(workCover!.imageHash, workCoverHash);
        expect(await service.getWorkCover('wrk-missing'), isNull);

        final revBeforeUpdate = service.coverRevision.value;
        final works = await service.getWorks();
        await service.updateWork(
          works.first.copyWith(title: '${works.first.title} (Rev)'),
        );
        expect(service.coverRevision.value, revBeforeUpdate + 1);
      },
    );
  });
}
