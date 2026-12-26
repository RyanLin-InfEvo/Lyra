// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ui/core/bridge/lyra_bridge.dart';
import 'package:ui/core/repositories/image_repository.dart';
import 'package:ui/features/models/cover_tile_set.dart';
import 'package:ui/features/models/image_asset.dart';
import 'package:ui/features/services/core_music_service.dart';

import 'helpers/native_test_bridge.dart';
import 'helpers/stub_lyra_bridge.dart';

String _hexHash(int seed) => seed.toRadixString(16).padLeft(64, '0');

Future<String> _createImage(
  Directory dir,
  String filename, {
  String color = 'red',
  String size = '64x64',
}) async {
  final path = '${dir.path}/$filename';
  final res = await Process.run('ffmpeg', [
    '-y',
    '-v',
    'error',
    '-f',
    'lavfi',
    '-i',
    'color=c=$color:s=$size',
    '-vframes',
    '1',
    path,
  ]);
  if (res.exitCode != 0) {
    throw StateError('ffmpeg failed to create $filename: ${res.stderr}');
  }
  return path;
}

Future<Map<String, dynamic>> _dispatchAllowError(
  LyraBridge bridge,
  String command, [
  Map<String, dynamic>? params,
]) async {
  try {
    return await bridge.executeCommand(command, params);
  } on LyraBridgeException catch (e) {
    final details = e.details;
    if (details != null) return details;
    rethrow;
  }
}

Future<String> _createAudioTrack(
  LyraBridge bridge, {
  required String title,
  required int pcmSeed,
  String? workId,
}) async {
  final pcmHash = _hexHash(pcmSeed);
  final audioRes = await bridge.executeCommand('CreateAudio', {
    'pcm_hash': pcmHash,
  });
  expect(audioRes['code'], 201);
  final trackRes = await bridge.executeCommand('CreateTrack', {
    'pcm_hash': pcmHash,
    'title': title,
    'work_id': ?workId,
  });
  expect(trackRes['code'], 201);
  return trackRes['data']['id'] as String;
}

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

  group(
    'NativeTestBridge Cover Art & Image Management RPCs',
    skip: !NativeTestBridge.isAvailable
        ? 'Native liblyra_core library unavailable'
        : null,
    () {
      late NativeTestBridge native;
      late LyraBridge bridge;

      setUp(() async {
        native = await NativeTestBridge.create();
        bridge = native.bridge;
      });

      tearDown(() async {
        await native.dispose();
      });

      test(
        'IngestImage ingests valid images, deduplicates, and rejects non-images',
        () async {
          final pngPath = await _createImage(
            native.tempDir,
            'cover_art.png',
            color: 'red',
            size: '120x100',
          );
          final res1 = await bridge.executeCommand('IngestImage', {
            'source_path': pngPath,
            'source_type': 'local_import',
            'note': 'front sleeve scan',
          });
          expect(res1['code'], 200);
          final data1 = res1['data'] as Map<String, dynamic>;
          expect(data1['image_hash'], isA<String>());
          expect((data1['image_hash'] as String).length, 64);
          expect(data1['mime_type'], 'image/png');
          expect(data1['width'], 120);
          expect(data1['height'], 100);
          expect(data1.containsKey('dominant_color'), isTrue);
          expect(data1['dominant_color'], isA<String>());

          // Re-ingesting the same path deduplicates to the same image_hash.
          final res2 = await bridge.executeCommand('IngestImage', {
            'source_path': pngPath,
          });
          expect(res2['code'], 200);
          expect(res2['data']['image_hash'], data1['image_hash']);

          // Non-image file fails fast with 400 InvalidValue.
          final badFile = File('${native.tempDir.path}/not_an_image.txt')
            ..writeAsStringSync('not an image');
          final badFormat = await _dispatchAllowError(bridge, 'IngestImage', {
            'source_path': badFile.path,
          });
          expect(badFormat['code'], 400);
          expect(badFormat['error']['type'], 'InvalidValue');

          // Missing source_path fails with 400 MissingParameter.
          final missingPath = await _dispatchAllowError(
            bridge,
            'IngestImage',
            {},
          );
          expect(missingPath['code'], 400);
          expect(missingPath['error']['type'], 'MissingParameter');
        },
      );

      test(
        'SetEntityImage & UnlinkEntityImage enforce roles, replace semantics, and errors',
        () async {
          final plRes = await bridge.executeCommand('CreatePlaylist', {
            'title': 'Cover Ops Playlist',
          });
          final playlistId = plRes['data']['id'] as String;

          final ing1 = await bridge.executeCommand('IngestImage', {
            'source_path': await _createImage(
              native.tempDir,
              'pl_cover_a.jpg',
              color: 'blue',
            ),
          });
          final ing2 = await bridge.executeCommand('IngestImage', {
            'source_path': await _createImage(
              native.tempDir,
              'pl_cover_b.png',
              color: 'green',
            ),
          });
          final hash1 = ing1['data']['image_hash'] as String;
          final hash2 = ing2['data']['image_hash'] as String;

          // Set single-slot role `front` (replace_role defaults to true).
          final set1 = await bridge.executeCommand('SetEntityImage', {
            'entity_id': playlistId,
            'image_hash': hash1,
            'role': 'front',
          });
          expect(set1['code'], 200);
          expect(set1['data']['role'], 'front');
          expect(set1['data']['image_hash'], hash1);

          // Replacing `front` with hash2 leaves only 1 `front` link.
          final set2 = await bridge.executeCommand('SetEntityImage', {
            'entity_id': playlistId,
            'image_hash': hash2,
            'role': 'front',
          });
          expect(set2['code'], 200);
          final frontImgs = await bridge.executeCommand('GetEntityImages', {
            'entity_id': playlistId,
            'role': 'front',
          });
          expect((frontImgs['data'] as List).length, 1);
          expect(frontImgs['data'][0]['image_hash'], hash2);

          // Multi-slot role `leaflet` defaults replace_role=false -> accumulates both.
          await bridge.executeCommand('SetEntityImage', {
            'entity_id': playlistId,
            'image_hash': hash1,
            'role': 'leaflet',
          });
          await bridge.executeCommand('SetEntityImage', {
            'entity_id': playlistId,
            'image_hash': hash2,
            'role': 'leaflet',
          });
          final leaflets = await bridge.executeCommand('GetEntityImages', {
            'entity_id': playlistId,
            'role': 'leaflet',
          });
          expect((leaflets['data'] as List).length, 2);

          // Unlink by role removes both leaflets.
          final unlinkLeaflets = await bridge.executeCommand(
            'UnlinkEntityImage',
            {'entity_id': playlistId, 'role': 'leaflet'},
          );
          expect(unlinkLeaflets['code'], 200);
          expect(unlinkLeaflets['data']['removed_count'], 2);

          // Unlinking again returns 404 RelationNotFound.
          final unlinkAgain = await _dispatchAllowError(
            bridge,
            'UnlinkEntityImage',
            {'entity_id': playlistId, 'role': 'leaflet'},
          );
          expect(unlinkAgain['code'], 404);
          expect(unlinkAgain['error']['type'], 'RelationNotFound');

          // Error matrix checks.
          final badRole = await _dispatchAllowError(bridge, 'SetEntityImage', {
            'entity_id': playlistId,
            'image_hash': hash1,
            'role': 'not_a_real_role',
          });
          expect(badRole['code'], 400);
          expect(badRole['error']['type'], 'InvalidValue');

          final missingEntity =
              await _dispatchAllowError(bridge, 'SetEntityImage', {
                'entity_id': '00000000-0000-4000-8000-000000000001',
                'image_hash': hash1,
                'role': 'front',
              });
          expect(missingEntity['code'], 404);
          expect(missingEntity['error']['type'], 'EntityNotFound');

          final missingImage = await _dispatchAllowError(
            bridge,
            'SetEntityImage',
            {
              'entity_id': playlistId,
              'image_hash': _hexHash(0),
              'role': 'front',
            },
          );
          expect(missingImage['code'], 404);
          expect(missingImage['error']['type'], 'NotFound');

          final missingUnlinkFilter = await _dispatchAllowError(
            bridge,
            'UnlinkEntityImage',
            {'entity_id': playlistId},
          );
          expect(missingUnlinkFilter['code'], 400);
          expect(missingUnlinkFilter['error']['type'], 'MissingParameter');
        },
      );

      test(
        'ListImages paginates all images and supports entity_id candidate scoping',
        () async {
          const colors = ['red', 'green', 'blue', 'yellow', 'cyan', 'magenta'];
          final hashes = <String>[];
          for (var i = 0; i < colors.length; i++) {
            final ing = await bridge.executeCommand('IngestImage', {
              'source_path': await _createImage(
                native.tempDir,
                'img_$i.png',
                color: colors[i],
              ),
            });
            hashes.add(ing['data']['image_hash'] as String);
          }

          final playlistId =
              (await bridge.executeCommand('CreatePlaylist', {
                    'title': 'Candidates Playlist',
                  }))['data']['id']
                  as String;
          final trackId = await _createAudioTrack(
            bridge,
            title: 'Candidate Track',
            pcmSeed: 101,
          );
          await bridge.executeCommand('AddPlaylistTrack', {
            'playlist_id': playlistId,
            'track_id': trackId,
            'position': 1,
          });
          await bridge.executeCommand('SetEntityImage', {
            'entity_id': trackId,
            'image_hash': hashes.first,
            'role': 'front',
          });

          final allRes = await bridge.executeCommand('ListImages', {
            'offset': 0,
            'limit': 3,
          });
          expect(allRes['code'], 200);
          final allData = allRes['data'] as Map<String, dynamic>;
          expect((allData['items'] as List).length, 3);
          expect(allData['total'], greaterThanOrEqualTo(6));
          expect(allData['items'][0]['reference_count'], isA<int>());

          final plCandidates = await bridge.executeCommand('ListImages', {
            'entity_id': playlistId,
          });
          expect(plCandidates['code'], 200);
          expect((plCandidates['data']['items'] as List), isNotEmpty);

          final missingRes = await _dispatchAllowError(bridge, 'ListImages', {
            'entity_id': '00000000-0000-4000-8000-000000000002',
          });
          expect(missingRes['code'], 404);
          expect(missingRes['error']['type'], 'EntityNotFound');
        },
      );

      test(
        'GetTagCover resolves custom cover vs fallback and returns TagNotFound',
        () async {
          final missingTag = await _dispatchAllowError(bridge, 'GetTagCover', {
            'tag_id': '00000000-0000-4000-8000-000000000003',
          });
          expect(missingTag['code'], 404);
          expect(missingTag['error']['type'], 'TagNotFound');

          final tagId =
              (await bridge.executeCommand('tag.create', {
                    'name': 'Jazz',
                    'category': 'genre',
                  }))['data']['id']
                  as String;
          final trackId = await _createAudioTrack(
            bridge,
            title: 'Tagged Track',
            pcmSeed: 201,
          );
          final fallbackImg =
              (await bridge.executeCommand('IngestImage', {
                    'source_path': await _createImage(
                      native.tempDir,
                      'tag_fallback.png',
                      color: 'orange',
                    ),
                  }))['data']['image_hash']
                  as String;
          await bridge.executeCommand('SetEntityImage', {
            'entity_id': trackId,
            'image_hash': fallbackImg,
            'role': 'front',
          });
          await bridge.executeCommand('tag.assign', {
            'entity_id': trackId,
            'tag_id': tagId,
            'entity_type': 'track',
          });

          // Tagged entity fallback cover -> is_custom: false.
          final fallbackRes = await bridge.executeCommand('GetTagCover', {
            'tag_id': tagId,
          });
          expect(fallbackRes['code'], 200);
          expect(fallbackRes['data']['is_custom'], isFalse);
          expect(fallbackRes['data']['dominant_color'], isA<String>());

          // Attach a custom cover to tag -> is_custom: true.
          final customHash =
              (await bridge.executeCommand('IngestImage', {
                    'source_path': await _createImage(
                      native.tempDir,
                      'tag_custom.png',
                      color: 'purple',
                    ),
                  }))['data']['image_hash']
                  as String;
          await bridge.executeCommand('SetEntityImage', {
            'entity_id': tagId,
            'image_hash': customHash,
            'role': 'front',
          });

          final customRes = await bridge.executeCommand('GetTagCover', {
            'tag_id': tagId,
          });
          expect(customRes['code'], 200);
          expect(customRes['data']['image_hash'], customHash);
          expect(customRes['data']['is_custom'], isTrue);
        },
      );

      test(
        'GetCollectionCoverTiles supports mosaic, custom, empty, and validation',
        () async {
          final playlistId =
              (await bridge.executeCommand('CreatePlaylist', {
                    'title': 'Mosaic Playlist',
                  }))['data']['id']
                  as String;
          final t1 = await _createAudioTrack(
            bridge,
            title: 'Tile One',
            pcmSeed: 301,
          );
          final t2 = await _createAudioTrack(
            bridge,
            title: 'Tile Two',
            pcmSeed: 302,
          );
          final img1 =
              (await bridge.executeCommand('IngestImage', {
                    'source_path': await _createImage(
                      native.tempDir,
                      'tile_1.png',
                      color: 'red',
                    ),
                  }))['data']['image_hash']
                  as String;
          final img2 =
              (await bridge.executeCommand('IngestImage', {
                    'source_path': await _createImage(
                      native.tempDir,
                      'tile_2.png',
                      color: 'blue',
                    ),
                  }))['data']['image_hash']
                  as String;
          await bridge.executeCommand('SetEntityImage', {
            'entity_id': t1,
            'image_hash': img1,
            'role': 'front',
          });
          await bridge.executeCommand('SetEntityImage', {
            'entity_id': t2,
            'image_hash': img2,
            'role': 'front',
          });
          await bridge.executeCommand('AddPlaylistTrack', {
            'playlist_id': playlistId,
            'track_id': t1,
            'position': 1,
          });
          await bridge.executeCommand('AddPlaylistTrack', {
            'playlist_id': playlistId,
            'track_id': t2,
            'position': 2,
          });

          // Playlist without custom cover -> mosaic mode with distinct tiles.
          final mosaicRes = await bridge.executeCommand(
            'GetCollectionCoverTiles',
            {'entity_id': playlistId, 'max_tiles': 4},
          );
          expect(mosaicRes['code'], 200);
          final mosaicData = mosaicRes['data'] as Map<String, dynamic>;
          expect(mosaicData['entity_id'], playlistId);
          expect(mosaicData['entity_type'], 'playlist');
          expect(mosaicData['mode'], 'mosaic');
          expect(mosaicData['primary'], isNotNull);
          final tiles = mosaicData['tiles'] as List;
          expect(tiles, hasLength(2));
          expect(tiles.map((t) => t['image_hash']).toSet().length, 2);

          // Setting a custom cover switches mode to `custom` with 1 tile.
          final customHash =
              (await bridge.executeCommand('IngestImage', {
                    'source_path': await _createImage(
                      native.tempDir,
                      'pl_custom_tile.jpg',
                      color: 'green',
                    ),
                  }))['data']['image_hash']
                  as String;
          await bridge.executeCommand('SetEntityImage', {
            'entity_id': playlistId,
            'image_hash': customHash,
            'role': 'front',
          });
          final customRes = await bridge.executeCommand(
            'GetCollectionCoverTiles',
            {'entity_id': playlistId},
          );
          expect(customRes['code'], 200);
          expect(customRes['data']['mode'], 'custom');
          expect(customRes['data']['primary']['image_hash'], customHash);
          expect((customRes['data']['tiles'] as List).length, 1);

          // Empty playlist returns mode `empty`.
          final emptyPlId =
              (await bridge.executeCommand('CreatePlaylist', {
                    'title': 'Empty Collection',
                  }))['data']['id']
                  as String;
          final emptyRes = await bridge.executeCommand(
            'GetCollectionCoverTiles',
            {'entity_id': emptyPlId},
          );
          expect(emptyRes['code'], 200);
          expect(emptyRes['data']['mode'], 'empty');
          expect(emptyRes['data']['primary'], isNull);
          expect(emptyRes['data']['tiles'], isEmpty);

          // Unsupported entity type (`track`) returns 400 InvalidValue.
          final trackRes = await _dispatchAllowError(
            bridge,
            'GetCollectionCoverTiles',
            {'entity_id': t1},
          );
          expect(trackRes['code'], 400);
          expect(trackRes['error']['type'], 'InvalidValue');

          // Missing entity returns 404 EntityNotFound.
          final missingRes = await _dispatchAllowError(
            bridge,
            'GetCollectionCoverTiles',
            {'entity_id': '00000000-0000-4000-8000-000000000004'},
          );
          expect(missingRes['code'], 404);
          expect(missingRes['error']['type'], 'EntityNotFound');
        },
      );

      test(
        'Existing cover RPCs include dominant_color, role, and is_custom',
        () async {
          final albumId =
              (await bridge.executeCommand('CreateAlbum', {
                    'title': 'Direct Cover Album',
                  }))['data']['id']
                  as String;
          final artistId =
              (await bridge.executeCommand('CreateArtist', {
                    'name': 'Direct Cover Artist',
                  }))['data']['id']
                  as String;
          final playlistId =
              (await bridge.executeCommand('CreatePlaylist', {
                    'title': 'Fallback Playlist',
                  }))['data']['id']
                  as String;
          final trackId = await _createAudioTrack(
            bridge,
            title: 'Fallback Track',
            pcmSeed: 401,
          );
          await bridge.executeCommand('AddTrackAlbum', {
            'track_id': trackId,
            'album_id': albumId,
            'position': 1,
          });
          await bridge.executeCommand('AddPlaylistTrack', {
            'playlist_id': playlistId,
            'track_id': trackId,
            'position': 1,
          });

          final albumImg =
              (await bridge.executeCommand('IngestImage', {
                    'source_path': await _createImage(
                      native.tempDir,
                      'alb_direct.png',
                      color: 'navy',
                    ),
                  }))['data']['image_hash']
                  as String;
          final artistImg =
              (await bridge.executeCommand('IngestImage', {
                    'source_path': await _createImage(
                      native.tempDir,
                      'art_avatar.png',
                      color: 'teal',
                    ),
                  }))['data']['image_hash']
                  as String;
          await bridge.executeCommand('SetEntityImage', {
            'entity_id': albumId,
            'image_hash': albumImg,
            'role': 'front',
          });
          await bridge.executeCommand('SetEntityImage', {
            'entity_id': artistId,
            'image_hash': artistImg,
            'role': 'artist_avatar',
          });

          final albumCover = await bridge.executeCommand('GetAlbumCover', {
            'album_id': albumId,
          });
          expect(albumCover['code'], 200);
          expect(
            (albumCover['data'] as Map).containsKey('dominant_color'),
            isTrue,
          );
          expect(albumCover['data']['dominant_color'], isA<String>());
          expect(albumCover['data']['role'], 'front');
          expect(albumCover['data']['is_custom'], isTrue);

          final trackCover = await bridge.executeCommand('GetTrackCover', {
            'track_id': trackId,
          });
          expect(trackCover['code'], 200);
          expect(
            (trackCover['data'] as Map).containsKey('dominant_color'),
            isTrue,
          );
          expect(trackCover['data']['dominant_color'], isA<String>());
          expect(trackCover['data']['is_custom'], isFalse);

          final artistCover = await bridge.executeCommand('GetArtistCover', {
            'artist_id': artistId,
          });
          expect(artistCover['code'], 200);
          expect(artistCover['data']['role'], 'artist_avatar');
          expect(artistCover['data']['is_custom'], isTrue);

          final playlistCover = await bridge.executeCommand(
            'GetPlaylistCover',
            {'playlist_id': playlistId},
          );
          expect(playlistCover['code'], 200);
          expect(playlistCover['data']['is_custom'], isFalse);
        },
      );
    },
  );

  group('ImageRepository & CoreMusicService Cover Unit Tests', () {
    late StubLyraBridge bridge;
    late ImageRepository repo;
    late CoreMusicService service;

    setUp(() async {
      bridge = StubLyraBridge();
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
        bridge.onCommand('GetCollectionCoverTiles', (params) {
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
      'Playlist, tag, and entity mutations increment coverRevision',
      () async {
        bridge.onCommands({
          'tag.create': (_) => {
            'code': 201,
            'status': 'success',
            'data': {'id': 'tag-1', 'name': 'Late Night', 'category': 'mood'},
          },
          'tag.assign': (_) => {'code': 201, 'status': 'success', 'data': {}},
          'GetTagCover': (_) => {
            'code': 200,
            'status': 'success',
            'data': {
              'image_hash': 'img-tag',
              'file_hash': 'file-tag',
              'dominant_color': '#112233',
              'role': 'front',
              'is_custom': false,
            },
          },
          'tag.remove': (_) => {'code': 200, 'status': 'success', 'data': {}},
          'tag.delete': (_) => {'code': 200, 'status': 'success', 'data': {}},
          'AddPlaylistTrack': (_) => {
            'code': 201,
            'status': 'success',
            'data': {},
          },
          'ReorderPlaylistTracks': (_) => {
            'code': 200,
            'status': 'success',
            'data': {},
          },
          'RemovePlaylistTrack': (_) => {
            'code': 200,
            'status': 'success',
            'data': {},
          },
        });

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
        bridge.onCommand('GetCollectionCoverTiles', (params) {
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

    test('getImageAsset enriches asset from ListImages', () async {
      bridge.onCommands({
        'GetAsset': (_) => {
          'code': 200,
          'status': 'success',
          'data': {
            'file_hash': 'img-hash-001',
            'mime_type': 'image/png',
            'asset_type': 'image',
            'file_size': 409600,
            'reference_count': 2,
          },
        },
        'GetResourcePath': (_) => {
          'code': 200,
          'status': 'success',
          'data': {'path': '/cas/objects/im/g/img-hash-001.png'},
        },
        'ListImages': (_) => {
          'code': 200,
          'status': 'success',
          'data': {
            'items': [
              {
                'image_hash': 'img-meta-001',
                'file_hash': 'img-hash-001',
                'width': 3000,
                'height': 3000,
                'dominant_color': '#1E3A8A',
                'role': 'front',
                'reference_count': 2,
              },
            ],
            'total': 1,
            'offset': 0,
            'limit': 200,
          },
        },
      });

      final img = await service.getImageAsset('img-hash-001');
      expect(img, isNotNull);
      expect(img!.imageHash, 'img-meta-001');
      expect(img.width, 3000);
      expect(img.height, 3000);
      expect(img.dominantColor, '#1E3A8A');
      expect(img.referenceCount, greaterThanOrEqualTo(1));
    });

    test(
      'ImageRepository propagates LyraBridgeException on non-404 errors',
      () async {
        bridge.onCommand('GetTagCover', (_) {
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
        bridge.onCommand('GetTrackCover', (_) {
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
        bridge.onCommand('GetCollectionCoverTiles', (params) {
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
        bridge.onCommand('IngestImage', (_) {
          return {
            'code': 200,
            'status': 'success',
            'data': {
              'image_hash': 'ingested-hash',
              'file_hash': 'ingested-file',
              'dominant_color': '#445566',
            },
          };
        });
        bridge.onCommand('SetEntityImage', (params) {
          return {
            'code': 200,
            'status': 'success',
            'data': {
              'image_hash': params['image_hash'],
              'file_hash': 'ingested-file',
              'role': params['role'],
              'is_custom': true,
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
  });

  group(
    'ImageRepository & CoreMusicService Core Parity Tests',
    skip: !NativeTestBridge.isAvailable
        ? 'Native liblyra_core library unavailable'
        : null,
    () {
      late NativeTestBridge native;
      late LyraBridge bridge;
      late ImageRepository repo;
      late CoreMusicService service;

      setUp(() async {
        native = await NativeTestBridge.create();
        bridge = native.bridge;
        repo = ImageRepository(bridge);
        service = CoreMusicService(bridge: bridge, imageRepository: repo);
      });

      tearDown(() async {
        service.dispose();
        await native.dispose();
      });

      test(
        'CoreMusicService caches CoverTileSet and invalidates + bumps coverRevision on mutations',
        () async {
          final playlistId =
              (await bridge.executeCommand('CreatePlaylist', {
                    'title': 'Cache Test Playlist',
                  }))['data']['id']
                  as String;
          final trackId = await _createAudioTrack(
            bridge,
            title: 'Cache Track',
            pcmSeed: 501,
          );
          final trackImg =
              (await bridge.executeCommand('IngestImage', {
                    'source_path': await _createImage(
                      native.tempDir,
                      'cache_track.png',
                      color: 'red',
                    ),
                  }))['data']['image_hash']
                  as String;
          await bridge.executeCommand('SetEntityImage', {
            'entity_id': trackId,
            'image_hash': trackImg,
            'role': 'front',
          });
          await bridge.executeCommand('AddPlaylistTrack', {
            'playlist_id': playlistId,
            'track_id': trackId,
            'position': 1,
          });

          int revisionEvents = 0;
          service.coverRevision.addListener(() => revisionEvents += 1);
          final initialRev = service.coverRevision.value;

          // Fetch mosaic tiles (cached).
          final mosaic = await service.getCollectionCoverTiles(playlistId);
          expect(mosaic.isMosaic, isTrue);
          expect(mosaic.tiles, isNotEmpty);

          // Ingest & attach custom cover -> bumps coverRevision & invalidates cache.
          final customPath = await _createImage(
            native.tempDir,
            'service_cover.png',
            color: 'green',
          );
          final ingested = await service.ingestImage(customPath);
          final linked = await service.setEntityImage(
            entityId: playlistId,
            imageHash: ingested.imageHash,
            role: 'front',
          );
          expect(linked.imageHash, ingested.imageHash);
          expect(service.coverRevision.value, initialRev + 1);
          expect(revisionEvents, 1);

          // Next fetch sees the new `custom` cover (not stale cached mosaic).
          final customTiles = await service.getCollectionCoverTiles(playlistId);
          expect(customTiles.isCustom, isTrue);
          expect(customTiles.primary?.imageHash, ingested.imageHash);

          // Unlinking cover bumps coverRevision & reverts to mosaic.
          final removed = await service.unlinkEntityImage(
            entityId: playlistId,
            role: 'front',
          );
          expect(removed, 1);
          expect(service.coverRevision.value, initialRev + 2);

          final revertedTiles = await service.getCollectionCoverTiles(
            playlistId,
          );
          expect(revertedTiles.isMosaic, isTrue);
        },
      );

      test(
        'HIGH #4b/c/d/e: Core parity for GetArtistCover, SetEntityImage PK, max_tiles null, GetTagCover fallback',
        () async {
          // #4b: GetArtistCover checks ONLY role == 'artist_avatar' for direct artist cover.
          final createdArtist = await bridge.executeCommand('CreateArtist', {
            'name': 'Banner Only Artist',
          });
          final artistId = createdArtist['data']['id'] as String;
          final bannerImg = await bridge.executeCommand('IngestImage', {
            'source_path': await _createImage(
              native.tempDir,
              'artist_banner_only.jpg',
              color: 'blue',
            ),
          });
          final bannerHash = bannerImg['data']['image_hash'] as String;
          await bridge.executeCommand('SetEntityImage', {
            'entity_id': artistId,
            'image_hash': bannerHash,
            'role': 'artist_banner',
          });
          final artistCoverRes = await _dispatchAllowError(
            bridge,
            'GetArtistCover',
            {'artist_id': artistId},
          );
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
          final playlistId =
              (await bridge.executeCommand('CreatePlaylist', {
                    'title': 'Null Max Tiles Playlist',
                  }))['data']['id']
                  as String;
          final trackId = await _createAudioTrack(
            bridge,
            title: 'Null Max Tile Track',
            pcmSeed: 601,
          );
          await bridge.executeCommand('SetEntityImage', {
            'entity_id': trackId,
            'image_hash': bannerHash,
            'role': 'front',
          });
          await bridge.executeCommand('AddPlaylistTrack', {
            'playlist_id': playlistId,
            'track_id': trackId,
            'position': 1,
          });
          final nullMaxTiles = await bridge.executeCommand(
            'GetCollectionCoverTiles',
            {'entity_id': playlistId, 'max_tiles': null},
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
          final tagCoverRes = await _dispatchAllowError(bridge, 'GetTagCover', {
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
          final missingWork = await _dispatchAllowError(
            bridge,
            'GetWorkCover',
            {'work_id': '00000000-0000-4000-8000-000000000005'},
          );
          expect(missingWork['code'], 404);
          expect(missingWork['error']['type'], 'WorkNotFound');

          final workId =
              (await bridge.executeCommand('CreateWork', {
                    'title': 'Hotel California',
                  }))['data']['id']
                  as String;
          final wt1 = await _createAudioTrack(
            bridge,
            title: 'Movement I',
            pcmSeed: 701,
            workId: workId,
          );
          final trackCoverHash =
              (await bridge.executeCommand('IngestImage', {
                    'source_path': await _createImage(
                      native.tempDir,
                      'work_track.png',
                      color: 'cyan',
                    ),
                  }))['data']['image_hash']
                  as String;
          await bridge.executeCommand('SetEntityImage', {
            'entity_id': wt1,
            'image_hash': trackCoverHash,
            'role': 'front',
          });

          // Work has tracks with covers -> fallback cover with is_custom: false.
          final workFallback = await bridge.executeCommand('GetWorkCover', {
            'work_id': workId,
          });
          expect(workFallback['code'], 200);
          expect(workFallback['data']['is_custom'], isFalse);

          // Work collection cover tiles -> mosaic mode.
          final workTiles = await bridge.executeCommand(
            'GetCollectionCoverTiles',
            {'entity_id': workId},
          );
          expect(workTiles['code'], 200);
          expect(workTiles['data']['entity_type'], 'work');
          expect(workTiles['data']['mode'], 'mosaic');
          expect((workTiles['data']['tiles'] as List), isNotEmpty);

          // Custom cover on work -> custom mode & is_custom: true.
          final workCoverHash =
              (await bridge.executeCommand('IngestImage', {
                    'source_path': await _createImage(
                      native.tempDir,
                      'work_custom.png',
                      color: 'magenta',
                    ),
                  }))['data']['image_hash']
                  as String;
          await bridge.executeCommand('SetEntityImage', {
            'entity_id': workId,
            'image_hash': workCoverHash,
            'role': 'front',
          });
          final workCustom = await bridge.executeCommand('GetWorkCover', {
            'work_id': workId,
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
          final badRoleImgs = await _dispatchAllowError(
            bridge,
            'GetEntityImages',
            {'entity_id': workId, 'role': 'bogus_role'},
          );
          expect(badRoleImgs['code'], 400);
          expect(badRoleImgs['error']['type'], 'InvalidValue');

          // 4. Primary-role filtering on GetAlbumCover / GetPlaylistCover.
          final createdAlbum = await bridge.executeCommand('CreateAlbum', {
            'title': 'Leaflet Only Album',
          });
          final leafletAlbId = createdAlbum['data']['id'] as String;
          await bridge.executeCommand('SetEntityImage', {
            'entity_id': leafletAlbId,
            'image_hash': workCoverHash,
            'role': 'leaflet',
          });
          final leafletAlbCover = await _dispatchAllowError(
            bridge,
            'GetAlbumCover',
            {'album_id': leafletAlbId},
          );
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
          final backPlCover = await _dispatchAllowError(
            bridge,
            'GetPlaylistCover',
            {'playlist_id': backPlId},
          );
          expect(backPlCover['code'], 404);
          expect(backPlCover['error']['type'], 'NotFound');

          // 5. Dart API checks: ImageAsset.sourceLabel, listImages(search: ...), getWorkCover, updateWork coverRevision.
          final page = await service.listImages(search: 'Hotel California');
          expect(page.items, isNotEmpty);
          expect(page.items.first.sourceLabel, isNotNull);
          expect(page.items.first.sourceLabel!.isNotEmpty, isTrue);

          final workCover = await service.getWorkCover(workId);
          expect(workCover, isNotNull);
          expect(workCover!.imageHash, workCoverHash);
          expect(
            await service.getWorkCover('00000000-0000-4000-8000-000000000005'),
            isNull,
          );

          final revBeforeUpdate = service.coverRevision.value;
          final works = await service.getWorks();
          await service.updateWork(
            works.first.copyWith(title: '${works.first.title} (Rev)'),
          );
          expect(service.coverRevision.value, revBeforeUpdate + 1);
        },
      );
    },
  );
}
