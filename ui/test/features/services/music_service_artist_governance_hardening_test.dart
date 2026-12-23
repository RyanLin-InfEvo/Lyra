// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ui/core/bridge/lyra_bridge.dart';
import 'package:ui/features/models/artist_governance.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/services/core_music_service.dart';
import 'package:ui/features/services/music_service.dart';

/// Minimal stub implementing [MusicService] WITHOUT [ArtistGovernanceService]
/// to verify [MusicServiceArtistGovernanceExtension] fallback behavior.
class _LegacyMusicServiceStub implements MusicService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

typedef _CommandHandler =
    FutureOr<Map<String, dynamic>> Function(Map<String, dynamic> params);

/// Lightweight configurable [LyraBridge] stub decoupled from `MockLyraBridge`
/// for testing [CoreMusicService] governance defaults, malformed JSON defense,
/// and cover/collage cache invalidation.
class _RecordingStubBridge implements LyraBridge {
  final bool mockMode;
  final List<Map<String, dynamic>> calls = [];
  Track storedTrack;
  List<TrackArtistCredit> storedArtists;
  final Map<String, String> albumsById;
  final Map<String, _CommandHandler> commandHandlers;
  final Map<String, int> trackCoverFetchesById = {};
  final Map<String, int> artistCoverFetchesById = {};
  final Map<String, int> albumCoverFetchesById = {};
  final Map<String, int> tileFetchesById = {};

  _RecordingStubBridge({
    this.mockMode = false,
    required this.storedTrack,
    this.storedArtists = const [],
    Map<String, String>? albumsById,
    Map<String, _CommandHandler>? commandHandlers,
  }) : albumsById = Map<String, String>.from(albumsById ?? const {}),
       commandHandlers = Map<String, _CommandHandler>.from(
         commandHandlers ?? const {},
       );

  @override
  bool get isMockMode => mockMode;

  @override
  bool get isInitialized => true;

  @override
  Stream<Map<String, dynamic>> get events => const Stream.empty();

  @override
  Future<void> initialize({
    String? storageRoot,
    String? dynamicLibraryPath,
    bool enableMockFallback = true,
    bool forceMock = false,
  }) async {}

  @override
  Future<void> dispose() async {}

  @override
  Future<Map<String, dynamic>> rawDispatch(
    Map<dynamic, dynamic> requestPayload,
  ) async => {'code': 200, 'data': {}};

  @override
  Future<Map<String, dynamic>> listAudioDevices() async => {
    'code': 200,
    'data': {'devices': []},
  };

  @override
  Future<Map<String, dynamic>> setAudioOutputDevice(String deviceId) async => {
    'code': 200,
    'data': {},
  };

  @override
  Future<Map<String, dynamic>> executeCommand(
    String command, [
    Map<String, dynamic>? params,
  ]) async {
    final p = Map<String, dynamic>.from(params ?? const {});
    calls.add({'command': command, 'params': p});

    final override = commandHandlers[command];
    if (override != null) {
      return await override(p);
    }

    switch (command) {
      case 'GetTrack':
        return {'code': 200, 'status': 'success', 'data': storedTrack.toJson()};
      case 'UpdateTrack':
        final title = p['title'] as String?;
        storedTrack = storedTrack.copyWith(title: title ?? storedTrack.title);
        return {
          'code': 200,
          'status': 'success',
          'data': {'id': storedTrack.id},
        };
      case 'ImportTrack':
        return {
          'code': 200,
          'status': 'success',
          'data': {
            'track_id': storedTrack.id,
            'pcm_hash': storedTrack.pcmHash,
            'title': p['title_override'] ?? p['title'] ?? storedTrack.title,
            'imported_texts': const <dynamic>[],
          },
        };
      case 'track.get_artists':
        return {
          'code': 200,
          'status': 'success',
          'data': {
            'track_id': p['track_id'],
            'artists': storedArtists.map((a) => a.toJson()).toList(),
          },
        };
      case 'track.set_artists':
        final rawList = (p['artists'] as List?) ?? const [];
        storedArtists = rawList.asMap().entries.map((entry) {
          final map = Map<String, dynamic>.from(entry.value as Map);
          final name = (map['name'] as String?) ?? 'Artist ${entry.key}';
          final id =
              (map['artist_id'] as String?) ??
              'art-${name.toLowerCase().replaceAll(' ', '-')}';
          return TrackArtistCredit(
            artistId: id,
            name: name,
            role: (map['role'] as String?) ?? 'main',
            position: map['position'] as int?,
          );
        }).toList();
        return {
          'code': 200,
          'status': 'success',
          'data': {
            'track_id': p['track_id'],
            'artists': storedArtists.map((a) => a.toJson()).toList(),
          },
        };
      case 'GetAlbumsByTitle':
        final title = ((p['title'] as String?) ?? '').trim().toLowerCase();
        final matches = albumsById.entries
            .where((e) => e.value.trim().toLowerCase() == title)
            .map((e) => {'id': e.key, 'title': e.value})
            .toList();
        return {'code': 200, 'status': 'success', 'data': matches};
      case 'GetAlbum':
        final id = (p['id'] as String?) ?? '';
        final title = albumsById[id];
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
          'data': {'id': id, 'title': title},
        };
      case 'CreateAlbum':
        final title = (p['title'] as String?) ?? '';
        final id = 'alb-${title.toLowerCase().replaceAll(' ', '-')}';
        albumsById[id] = title;
        return {
          'code': 201,
          'status': 'success',
          'data': {'id': id, 'title': title},
        };
      case 'RemoveTrackAlbum':
        storedTrack = Track(
          id: storedTrack.id,
          pcmHash: storedTrack.pcmHash,
          title: storedTrack.title,
          artistName: storedTrack.artistName,
        );
        return {'code': 200, 'status': 'success', 'data': {}};
      case 'AddTrackAlbum':
      case 'UpdateTrackAlbum':
        final albumId = (p['album_id'] as String?) ?? '';
        final nextAlbumTitle = albumsById[albumId];
        if (nextAlbumTitle != null) {
          storedTrack = storedTrack.copyWith(albumTitle: nextAlbumTitle);
        }
        return {'code': 200, 'status': 'success', 'data': {}};
      case 'GetTrackCover':
        final tid = (p['track_id'] as String?) ?? '';
        trackCoverFetchesById[tid] = (trackCoverFetchesById[tid] ?? 0) + 1;
        return {
          'code': 200,
          'status': 'success',
          'data': {
            'image_hash': 'trk-hash-$tid-${trackCoverFetchesById[tid]}',
            'file_hash': 'trk-file-$tid-${trackCoverFetchesById[tid]}',
            'mime_type': 'image/jpeg',
            'width': 500,
            'height': 500,
          },
        };
      case 'GetArtistCover':
        final aid = (p['artist_id'] as String?) ?? '';
        artistCoverFetchesById[aid] = (artistCoverFetchesById[aid] ?? 0) + 1;
        return {
          'code': 200,
          'status': 'success',
          'data': {
            'image_hash': 'art-hash-$aid-${artistCoverFetchesById[aid]}',
            'file_hash': 'art-file-$aid-${artistCoverFetchesById[aid]}',
            'mime_type': 'image/jpeg',
            'width': 500,
            'height': 500,
          },
        };
      case 'GetAlbumCover':
        final albId = (p['album_id'] as String?) ?? '';
        albumCoverFetchesById[albId] = (albumCoverFetchesById[albId] ?? 0) + 1;
        return {
          'code': 200,
          'status': 'success',
          'data': {
            'image_hash': 'alb-hash-$albId-${albumCoverFetchesById[albId]}',
            'file_hash': 'alb-file-$albId-${albumCoverFetchesById[albId]}',
            'mime_type': 'image/jpeg',
            'width': 500,
            'height': 500,
          },
        };
      case 'GetCollectionCoverTiles':
        final eid = (p['entity_id'] as String?) ?? '';
        tileFetchesById[eid] = (tileFetchesById[eid] ?? 0) + 1;
        return {
          'code': 200,
          'status': 'success',
          'data': {
            'entity_id': eid,
            'entity_type': 'artist',
            'mode': 'mosaic',
            'tiles': [
              {
                'image_hash': 'tile-$eid-${tileFetchesById[eid]}',
                'file_hash': 'tilefile-$eid-${tileFetchesById[eid]}',
                'mime_type': 'image/jpeg',
              },
            ],
          },
        };
      case 'artist.list_aliases':
        return {
          'code': 200,
          'status': 'success',
          'data': {'aliases': const <dynamic>[]},
        };
      case 'artist.add_alias':
        return {
          'code': 201,
          'status': 'success',
          'data': {
            'id': 'alias-1',
            'artist_id': p['artist_id'],
            'alias_name': p['alias_name'],
            'alias_normalized': (p['alias_name'] as String).toLowerCase(),
            'source': p['source'],
          },
        };
      case 'artist.remove_alias':
        return {
          'code': 200,
          'status': 'success',
          'data': {'alias_id': p['alias_id']},
        };
      case 'artist.resolve_name':
        return {
          'code': 200,
          'status': 'success',
          'data': {
            'normalized': ((p['name'] as String?) ?? '').trim().toLowerCase(),
            'matches': const <dynamic>[],
          },
        };
      case 'artist.preview_merge':
        return {
          'code': 200,
          'status': 'success',
          'data': {
            'migrated_track_count': 2,
            'merged_image_count': 1,
            'merged_tag_count': 0,
            'merged_text_count': 0,
            'role_conflicts': const <dynamic>[],
            'aliases_to_add': const <String>[],
          },
        };
      case 'artist.merge':
        return {
          'code': 200,
          'status': 'success',
          'data': {
            'target_artist_id': p['target_artist_id'],
            'merged_source_artist_ids': p['source_artist_ids'],
            'migrated_track_count': 1,
            'merged_image_count': 0,
            'merged_tag_count': 0,
            'merged_text_count': 0,
            'aliases_added': const <String>[],
          },
        };
      case 'artist.split':
        return {
          'code': 200,
          'status': 'success',
          'data': {
            'source_artist_id': p['source_artist_id'],
            'target_artist_ids': const ['art-split-a'],
            'affected_track_count': 1,
            'source_deleted': p['delete_source_if_empty'] == true,
            'aliases_added': const <String>[],
          },
        };
      default:
        return {'code': 200, 'status': 'success', 'data': <String, dynamic>{}};
    }
  }
}

void main() {
  group('MusicServiceArtistGovernanceExtension fallback & dispatch safety', () {
    late MusicService legacyService;

    setUp(() {
      legacyService = _LegacyMusicServiceStub();
    });

    test(
      'all 5 write methods throw UnsupportedError when ArtistGovernanceService is unimplemented',
      () async {
        await expectLater(
          legacyService.setTrackArtists('trk-1', const [
            TrackArtistInput(name: 'A', role: 'main'),
          ]),
          throwsA(
            isA<UnsupportedError>().having(
              (e) => e.message,
              'message',
              contains('setTrackArtists'),
            ),
          ),
        );
        await expectLater(
          legacyService.addArtistAlias(artistId: 'art-1', aliasName: 'Alias'),
          throwsA(
            isA<UnsupportedError>().having(
              (e) => e.message,
              'message',
              contains('addArtistAlias'),
            ),
          ),
        );
        await expectLater(
          legacyService.removeArtistAlias('alias-1'),
          throwsA(
            isA<UnsupportedError>().having(
              (e) => e.message,
              'message',
              contains('removeArtistAlias'),
            ),
          ),
        );
        await expectLater(
          legacyService.mergeArtist(
            targetArtistId: 'art-1',
            sourceArtistIds: const ['art-2'],
          ),
          throwsA(
            isA<UnsupportedError>().having(
              (e) => e.message,
              'message',
              contains('mergeArtist'),
            ),
          ),
        );
        await expectLater(
          legacyService.splitArtist(
            sourceArtistId: 'art-1',
            targets: const [TrackArtistInput(name: 'Solo')],
          ),
          throwsA(
            isA<UnsupportedError>().having(
              (e) => e.message,
              'message',
              contains('splitArtist'),
            ),
          ),
        );
      },
    );

    test(
      'all 4 read fallback methods remain safe when ArtistGovernanceService is unimplemented',
      () async {
        expect(await legacyService.getTrackArtists('trk-1'), isEmpty);
        expect(
          await legacyService.listArtistAliases(artistId: 'art-1'),
          isEmpty,
        );
        final resolution = await legacyService.resolveArtistName(
          '  Bill\u3000Evans ',
        );
        expect(resolution.normalized, 'bill evans');
        expect(resolution.matches, isEmpty);
        final preview = await legacyService.getMergeArtistPreview(
          targetArtistId: 'art-1',
          sourceArtistIds: const ['art-2'],
          recordSourceNamesAsAliases: false,
          preferTargetRoleOnConflict: false,
        );
        expect(preview.migratedTrackCount, 0);
        expect(preview.aliasesToAdd, isEmpty);
      },
    );

    test(
      'extension dispatches governance calls and explicit flags through MusicService reference',
      () async {
        final bridge = _RecordingStubBridge(
          storedTrack: const Track(id: 'trk-1', pcmHash: 'pcm-1', title: 'T'),
        );
        final MusicService asInterface = CoreMusicService(bridge: bridge);

        await asInterface.getTrackArtists('trk-1');
        await asInterface.setTrackArtists('trk-1', const [
          TrackArtistInput(name: 'Artist A', role: 'main', position: 0),
        ]);
        await asInterface.listArtistAliases(artistId: 'art-1');
        await asInterface.addArtistAlias(
          artistId: 'art-1',
          aliasName: 'A1',
          source: 'import',
        );
        await asInterface.removeArtistAlias('alias-1');
        await asInterface.resolveArtistName('Artist A');
        await asInterface.getMergeArtistPreview(
          targetArtistId: 'art-1',
          sourceArtistIds: const ['art-2'],
          recordSourceNamesAsAliases: false,
          preferTargetRoleOnConflict: false,
        );
        await asInterface.mergeArtist(
          targetArtistId: 'art-1',
          sourceArtistIds: const ['art-2'],
          recordSourceNamesAsAliases: false,
          preferTargetRoleOnConflict: false,
        );
        await asInterface.splitArtist(
          sourceArtistId: 'art-1',
          targets: const [TrackArtistInput(name: 'Solo')],
          aliasesToRecord: const [
            AliasRecordInput(
              aliasName: 'Old',
              canonicalArtistName: 'Solo',
              source: 'manual',
            ),
          ],
          deleteSourceIfEmpty: false,
          trackIds: const ['trk-1'],
        );

        final previewCall = bridge.calls.singleWhere(
          (c) => c['command'] == 'artist.preview_merge',
        );
        expect(previewCall['params'], {
          'target_artist_id': 'art-1',
          'source_artist_ids': ['art-2'],
          'record_source_names_as_aliases': false,
          'prefer_target_role_on_conflict': false,
        });

        final mergeCall = bridge.calls.singleWhere(
          (c) => c['command'] == 'artist.merge',
        );
        expect(mergeCall['params'], {
          'target_artist_id': 'art-1',
          'source_artist_ids': ['art-2'],
          'record_source_names_as_aliases': false,
          'prefer_target_role_on_conflict': false,
        });

        final splitCall = bridge.calls.singleWhere(
          (c) => c['command'] == 'artist.split',
        );
        expect(splitCall['params']['delete_source_if_empty'], isFalse);
        expect(splitCall['params']['track_ids'], ['trk-1']);
        expect(splitCall['params']['aliases_to_record'], [
          {
            'alias_name': 'Old',
            'canonical_artist_name': 'Solo',
            'source': 'manual',
          },
        ]);
      },
    );
  });

  group('CoreMusicService governance defaults & import overrides', () {
    test(
      'mergeArtist, getMergeArtistPreview, splitArtist, and addArtistAlias apply Core-parity defaults',
      () async {
        final bridge = _RecordingStubBridge(
          storedTrack: const Track(id: 'trk-1', pcmHash: 'pcm-1', title: 'T'),
        );
        final service = CoreMusicService(bridge: bridge);

        await service.getMergeArtistPreview(
          targetArtistId: 'art-target',
          sourceArtistIds: const ['art-src'],
        );
        await service.mergeArtist(
          targetArtistId: 'art-target',
          sourceArtistIds: const ['art-src'],
        );
        await service.splitArtist(
          sourceArtistId: 'art-src',
          targets: const [TrackArtistInput(name: 'Split Solo')],
        );
        await service.addArtistAlias(
          artistId: 'art-target',
          aliasName: 'Default Source Alias',
        );

        final previewParams =
            bridge.calls.singleWhere(
                  (c) => c['command'] == 'artist.preview_merge',
                )['params']
                as Map<String, dynamic>;
        expect(previewParams['record_source_names_as_aliases'], isTrue);
        expect(previewParams['prefer_target_role_on_conflict'], isTrue);

        final mergeParams =
            bridge.calls.singleWhere(
                  (c) => c['command'] == 'artist.merge',
                )['params']
                as Map<String, dynamic>;
        expect(mergeParams['record_source_names_as_aliases'], isTrue);
        expect(mergeParams['prefer_target_role_on_conflict'], isTrue);

        final splitParams =
            bridge.calls.singleWhere(
                  (c) => c['command'] == 'artist.split',
                )['params']
                as Map<String, dynamic>;
        expect(splitParams['delete_source_if_empty'], isTrue);
        expect(splitParams.containsKey('aliases_to_record'), isFalse);
        expect(splitParams.containsKey('track_ids'), isFalse);

        final aliasParams =
            bridge.calls.singleWhere(
                  (c) => c['command'] == 'artist.add_alias',
                )['params']
                as Map<String, dynamic>;
        expect(aliasParams['source'], 'manual');
      },
    );

    test(
      'importTrack forwards Phase 2 override params in both native and mock modes and clears cover cache',
      () async {
        for (final mockMode in const [false, true]) {
          final bridge = _RecordingStubBridge(
            mockMode: mockMode,
            storedTrack: const Track(
              id: 'trk-imp-1',
              pcmHash: 'pcm-imp-1',
              title: 'Imported',
            ),
          );
          final service = CoreMusicService(bridge: bridge);

          await service.getArtistCover('art-cached');
          expect(bridge.artistCoverFetchesById['art-cached'], 1);

          await service.importTrack(
            sourcePath: '/music/override.flac',
            importEmbeddedTrackNumber: false,
            titleOverride: 'Custom Title',
            albumOverride: 'Custom Album',
            workOverride: 'Custom Work',
            trackNumberOverride: 7,
            artistsOverride: const [
              TrackArtistInput(name: 'Artist One', role: 'main', position: 0),
            ],
            aliasesToRecord: const [
              AliasRecordInput(
                aliasName: 'A1',
                canonicalArtistName: 'Artist One',
                source: 'import',
              ),
            ],
          );

          final importCall = bridge.calls.singleWhere(
            (c) => c['command'] == 'ImportTrack',
          );
          final params = importCall['params'] as Map<String, dynamic>;
          expect(params['source_path'], '/music/override.flac');
          expect(params['import_embedded_track_number'], isFalse);
          expect(params['title_override'], 'Custom Title');
          expect(params['album_override'], 'Custom Album');
          expect(params['work_override'], 'Custom Work');
          expect(params['track_number_override'], 7);
          expect(params['artists_override'], [
            {'name': 'Artist One', 'role': 'main', 'position': 0},
          ]);
          expect(params['aliases_to_record'], [
            {
              'alias_name': 'A1',
              'canonical_artist_name': 'Artist One',
              'source': 'import',
            },
          ]);

          await service.getArtistCover('art-cached');
          expect(bridge.artistCoverFetchesById['art-cached'], 2);
        }
      },
    );
  });

  group('CoreMusicService malformed JSON & error envelope defense', () {
    test(
      'handles malformed bridge payloads safely without TypeError and throws LyraBridgeException on error envelopes',
      () async {
        final bridge = _RecordingStubBridge(
          storedTrack: const Track(id: 'trk-1', pcmHash: 'pcm-1', title: 'T'),
          commandHandlers: {
            'artist.preview_merge': (_) => {
              'code': 200,
              'status': 'success',
              'data': 'not-a-json-object',
            },
            'artist.resolve_name': (_) => {
              'code': 200,
              'status': 'success',
              'data': {'normalized': 123, 'matches': 'not-a-list'},
            },
            'track.get_artists': (_) => {
              'code': 200,
              'status': 'success',
              'data': {'track_id': 'trk-1', 'artists': 'not-a-list'},
            },
            'artist.list_aliases': (_) => {
              'code': 200,
              'status': 'success',
              'data': {'aliases': 42},
            },
            'artist.split': (_) => {
              'code': 200,
              'status': 'success',
              'data': ['unexpected-list'],
            },
            'artist.merge': (_) => {
              'code': 500,
              'status': 'error',
              'error': {'type': 'InvalidJson', 'message': 'Malformed JSON'},
            },
          },
        );
        final service = CoreMusicService(bridge: bridge);

        // Non-map data degrades safely to empty preview without throwing TypeError
        final malformedPreview = await service.getMergeArtistPreview(
          targetArtistId: 'art-1',
          sourceArtistIds: const ['art-2'],
        );
        expect(malformedPreview.migratedTrackCount, 0);
        expect(malformedPreview.roleConflicts, isEmpty);
        expect(malformedPreview.aliasesToAdd, isEmpty);

        // Malformed field types inside data degrade safely without throwing TypeError
        final malformedResolution = await service.resolveArtistName('test');
        expect(malformedResolution.normalized, '123');
        expect(malformedResolution.matches, isEmpty);

        // Malformed list fields degrade safely to empty lists
        expect(await service.getTrackArtists('trk-1'), isEmpty);
        expect(await service.listArtistAliases(artistId: 'art-1'), isEmpty);

        // Non-map data on split degrades safely without throwing TypeError
        final malformedSplit = await service.splitArtist(
          sourceArtistId: 'art-1',
          targets: const [TrackArtistInput(name: 'Split A')],
        );
        expect(malformedSplit.affectedTrackCount, 0);
        expect(malformedSplit.targetArtistIds, isEmpty);

        // Error envelope throws LyraBridgeException with exact code, message, and error.type
        await expectLater(
          service.mergeArtist(
            targetArtistId: 'art-1',
            sourceArtistIds: const ['art-2'],
          ),
          throwsA(
            isA<LyraBridgeException>()
                .having((e) => e.code, 'code', 500)
                .having((e) => e.message, 'message', 'Malformed JSON')
                .having(
                  (e) => (e.details?['error'] as Map?)?['type'],
                  'error.type',
                  'InvalidJson',
                ),
          ),
        );
      },
    );
  });

  group('CoreMusicService cover & collage cache invalidation', () {
    test(
      'setTrackArtists invalidates track, old artist, and new artist cover and collage caches while preserving unrelated artists',
      () async {
        final bridge = _RecordingStubBridge(
          storedTrack: const Track(
            id: 'trk-cache-1',
            pcmHash: 'pcm-cache-1',
            title: 'Cache Track',
            artistName: 'Old Artist',
          ),
          storedArtists: const [
            TrackArtistCredit(
              artistId: 'art-old',
              name: 'Old Artist',
              role: 'main',
              position: 0,
            ),
          ],
        );
        final service = CoreMusicService(bridge: bridge);

        // Warm track, artist cover, and collage caches
        await service.getTrackCover('trk-cache-1');
        await service.getArtistCover('art-old');
        await service.getArtistCover('art-new');
        await service.getArtistCover('art-unrelated');
        await service.getCollectionCoverTiles('art-old', maxTiles: 4);
        await service.getCollectionCoverTiles('art-new', maxTiles: 4);
        await service.getCollectionCoverTiles('art-unrelated', maxTiles: 4);

        final revBefore = service.coverRevision.value;

        // Reassign track from art-old -> art-new
        await service.setTrackArtists('trk-cache-1', const [
          TrackArtistInput(artistId: 'art-new', role: 'main', position: 0),
        ]);

        expect(service.coverRevision.value, greaterThan(revBefore));

        // Track, old, and new artists must re-fetch; unrelated artist remains cached
        await service.getTrackCover('trk-cache-1');
        await service.getArtistCover('art-old');
        await service.getArtistCover('art-new');
        await service.getArtistCover('art-unrelated');
        await service.getCollectionCoverTiles('art-old', maxTiles: 4);
        await service.getCollectionCoverTiles('art-new', maxTiles: 4);
        await service.getCollectionCoverTiles('art-unrelated', maxTiles: 4);

        expect(bridge.trackCoverFetchesById['trk-cache-1'], 2);
        expect(bridge.artistCoverFetchesById['art-old'], 2);
        expect(bridge.artistCoverFetchesById['art-new'], 2);
        expect(bridge.artistCoverFetchesById['art-unrelated'], 1);
        expect(bridge.tileFetchesById['art-old'], 2);
        expect(bridge.tileFetchesById['art-new'], 2);
        expect(bridge.tileFetchesById['art-unrelated'], 1);
      },
    );

    test(
      'setTrackArtists falls back to full cover cache clear when pre-fetch getTrackArtists fails so removed artists do not stay stale',
      () async {
        final bridge = _RecordingStubBridge(
          storedTrack: const Track(
            id: 'trk-prefetch-fail',
            pcmHash: 'pcm-1',
            title: 'Prefetch Fail',
          ),
          commandHandlers: {
            'track.get_artists': (_) => {
              'code': 500,
              'status': 'error',
              'error': {
                'type': 'DatabaseError',
                'message': 'Transient read error',
              },
            },
          },
        );
        final service = CoreMusicService(bridge: bridge);

        // Warm caches for track, previously linked artist (art-old), and new artist (art-new)
        await service.getTrackCover('trk-prefetch-fail');
        await service.getArtistCover('art-old');
        await service.getArtistCover('art-new');
        await service.getCollectionCoverTiles('art-old', maxTiles: 4);
        await service.getCollectionCoverTiles('art-new', maxTiles: 4);

        final saved = await service.setTrackArtists('trk-prefetch-fail', const [
          TrackArtistInput(artistId: 'art-new', role: 'main', position: 0),
        ]);
        expect(saved.single.artistId, 'art-new');

        await service.getTrackCover('trk-prefetch-fail');
        await service.getArtistCover('art-old');
        await service.getArtistCover('art-new');
        await service.getCollectionCoverTiles('art-old', maxTiles: 4);
        await service.getCollectionCoverTiles('art-new', maxTiles: 4);

        expect(bridge.trackCoverFetchesById['trk-prefetch-fail'], 2);
        expect(bridge.artistCoverFetchesById['art-old'], 2);
        expect(bridge.artistCoverFetchesById['art-new'], 2);
        expect(bridge.tileFetchesById['art-old'], 2);
        expect(bridge.tileFetchesById['art-new'], 2);
      },
    );

    test(
      'updateTrack invalidates cover and collage caches for both old and new artists',
      () async {
        final bridge = _RecordingStubBridge(
          storedTrack: const Track(
            id: 'trk-cache-2',
            pcmHash: 'pcm-cache-2',
            title: 'Update Cache Track',
            artistName: 'Prev Artist',
          ),
          storedArtists: const [
            TrackArtistCredit(
              artistId: 'art-prev',
              name: 'Prev Artist',
              role: 'main',
              position: 0,
            ),
          ],
        );
        final service = CoreMusicService(bridge: bridge);

        // Warm caches for art-prev, expected new artist ('art-next-artist'), and untouched artist
        await service.getTrackCover('trk-cache-2');
        await service.getArtistCover('art-prev');
        await service.getArtistCover('art-next-artist');
        await service.getArtistCover('art-untouched');
        await service.getCollectionCoverTiles('art-prev', maxTiles: 4);
        await service.getCollectionCoverTiles('art-next-artist', maxTiles: 4);
        await service.getCollectionCoverTiles('art-untouched', maxTiles: 4);

        await service.updateTrack(
          const Track(
            id: 'trk-cache-2',
            pcmHash: 'pcm-cache-2',
            title: 'Update Cache Track',
            artistName: 'Next Artist',
          ),
        );

        await service.getTrackCover('trk-cache-2');
        await service.getArtistCover('art-prev');
        await service.getArtistCover('art-next-artist');
        await service.getArtistCover('art-untouched');
        await service.getCollectionCoverTiles('art-prev', maxTiles: 4);
        await service.getCollectionCoverTiles('art-next-artist', maxTiles: 4);
        await service.getCollectionCoverTiles('art-untouched', maxTiles: 4);

        expect(bridge.trackCoverFetchesById['trk-cache-2'], 2);
        expect(bridge.artistCoverFetchesById['art-prev'], 2);
        expect(bridge.artistCoverFetchesById['art-next-artist'], 2);
        expect(bridge.artistCoverFetchesById['art-untouched'], 1);
        expect(bridge.tileFetchesById['art-prev'], 2);
        expect(bridge.tileFetchesById['art-next-artist'], 2);
        expect(bridge.tileFetchesById['art-untouched'], 1);
      },
    );

    test(
      'updateTrack invalidates track, artist, and album cover/collage caches in both native and mock stub modes',
      () async {
        for (final mockMode in const [false, true]) {
          final bridge = _RecordingStubBridge(
            mockMode: mockMode,
            storedTrack: const Track(
              id: 'trk-cache-3',
              pcmHash: 'pcm-cache-3',
              title: 'Combined Cache Track',
              artistName: 'Prev Artist',
              albumTitle: 'Prev Album',
            ),
            storedArtists: const [
              TrackArtistCredit(
                artistId: 'art-prev',
                name: 'Prev Artist',
                role: 'main',
                position: 0,
              ),
            ],
            albumsById: const {
              'alb-prev': 'Prev Album',
              'alb-next': 'Next Album',
              'alb-untouched': 'Untouched Album',
            },
          );
          final service = CoreMusicService(bridge: bridge);

          // Warm caches for track, artists, and albums
          await service.getTrackCover('trk-cache-3');
          await service.getArtistCover('art-prev');
          await service.getArtistCover('art-next-artist');
          await service.getArtistCover('art-untouched');
          await service.getAlbumCover('alb-prev');
          await service.getAlbumCover('alb-next');
          await service.getAlbumCover('alb-untouched');
          await service.getCollectionCoverTiles('art-prev', maxTiles: 4);
          await service.getCollectionCoverTiles('art-next-artist', maxTiles: 4);
          await service.getCollectionCoverTiles('art-untouched', maxTiles: 4);
          await service.getCollectionCoverTiles('alb-prev', maxTiles: 4);
          await service.getCollectionCoverTiles('alb-next', maxTiles: 4);
          await service.getCollectionCoverTiles('alb-untouched', maxTiles: 4);

          await service.updateTrack(
            const Track(
              id: 'trk-cache-3',
              pcmHash: 'pcm-cache-3',
              title: 'Combined Cache Track',
              artistName: 'Next Artist',
              albumTitle: 'Next Album',
            ),
            targetAlbumId: 'alb-next',
          );

          // Re-query caches: track, old/new artists, and old/new albums must re-fetch;
          // untouched entities must remain cached.
          await service.getTrackCover('trk-cache-3');
          await service.getArtistCover('art-prev');
          await service.getArtistCover('art-next-artist');
          await service.getArtistCover('art-untouched');
          await service.getAlbumCover('alb-prev');
          await service.getAlbumCover('alb-next');
          await service.getAlbumCover('alb-untouched');
          await service.getCollectionCoverTiles('art-prev', maxTiles: 4);
          await service.getCollectionCoverTiles('art-next-artist', maxTiles: 4);
          await service.getCollectionCoverTiles('art-untouched', maxTiles: 4);
          await service.getCollectionCoverTiles('alb-prev', maxTiles: 4);
          await service.getCollectionCoverTiles('alb-next', maxTiles: 4);
          await service.getCollectionCoverTiles('alb-untouched', maxTiles: 4);

          expect(bridge.trackCoverFetchesById['trk-cache-3'], 2);
          expect(bridge.artistCoverFetchesById['art-prev'], 2);
          expect(bridge.artistCoverFetchesById['art-next-artist'], 2);
          expect(bridge.artistCoverFetchesById['art-untouched'], 1);
          expect(bridge.albumCoverFetchesById['alb-prev'], 2);
          expect(bridge.albumCoverFetchesById['alb-next'], 2);
          expect(bridge.albumCoverFetchesById['alb-untouched'], 1);
          expect(bridge.tileFetchesById['art-prev'], 2);
          expect(bridge.tileFetchesById['art-next-artist'], 2);
          expect(bridge.tileFetchesById['art-untouched'], 1);
          expect(bridge.tileFetchesById['alb-prev'], 2);
          expect(bridge.tileFetchesById['alb-next'], 2);
          expect(bridge.tileFetchesById['alb-untouched'], 1);
        }
      },
    );

    test(
      'mergeArtist and splitArtist clear cover and collage caches and bump coverRevision',
      () async {
        final bridge = _RecordingStubBridge(
          storedTrack: const Track(id: 'trk-1', pcmHash: 'pcm-1', title: 'T'),
        );
        final service = CoreMusicService(bridge: bridge);

        await service.getArtistCover('art-target');
        await service.getCollectionCoverTiles('art-target', maxTiles: 4);
        final revAfterWarm = service.coverRevision.value;

        await service.mergeArtist(
          targetArtistId: 'art-target',
          sourceArtistIds: const ['art-src'],
        );
        expect(service.coverRevision.value, greaterThan(revAfterWarm));

        await service.getArtistCover('art-target');
        await service.getCollectionCoverTiles('art-target', maxTiles: 4);
        expect(bridge.artistCoverFetchesById['art-target'], 2);
        expect(bridge.tileFetchesById['art-target'], 2);

        final revBeforeSplit = service.coverRevision.value;
        await service.splitArtist(
          sourceArtistId: 'art-target',
          targets: const [TrackArtistInput(name: 'Split Member')],
        );
        expect(service.coverRevision.value, greaterThan(revBeforeSplit));

        await service.getArtistCover('art-target');
        await service.getCollectionCoverTiles('art-target', maxTiles: 4);
        expect(bridge.artistCoverFetchesById['art-target'], 3);
        expect(bridge.tileFetchesById['art-target'], 3);
      },
    );
  });

  group('CoreMusicService updateTrack audit hardening (stub)', () {
    test(
      'skips track.set_artists when track.get_artists returns 404 to prevent flattening unknown multi-artist rows',
      () async {
        final bridge = _RecordingStubBridge(
          storedTrack: const Track(
            id: 'trk-404-artists',
            pcmHash: 'pcm-404',
            title: 'Original Title',
          ),
          commandHandlers: {
            'GetTrack': (_) => {
              'code': 200,
              'status': 'success',
              // Native Core GetTrack omits artist_name
              'data': {
                'id': 'trk-404-artists',
                'pcm_hash': 'pcm-404',
                'title': 'Renamed Title',
              },
            },
            'track.get_artists': (_) => {
              'code': 404,
              'status': 'error',
              'error': {
                'type': 'TrackNotFound',
                'message': 'Track not found or unsupported',
              },
            },
          },
        );
        final service = CoreMusicService(bridge: bridge);

        final updated = await service.updateTrack(
          const Track(
            id: 'trk-404-artists',
            pcmHash: 'pcm-404',
            title: 'Renamed Title',
            artistName: 'Queen, David Bowie',
          ),
        );

        expect(updated.title, 'Renamed Title');
        expect(
          bridge.calls.where((c) => c['command'] == 'track.set_artists'),
          isEmpty,
        );
      },
    );

    test(
      'hydrateArtistName prefers main/featured roles and excludes non-performer roles like producer',
      () async {
        final bridge = _RecordingStubBridge(
          storedTrack: const Track(
            id: 'trk-roles',
            pcmHash: 'pcm-roles',
            title: 'Bohemian Rhapsody',
          ),
          storedArtists: const [
            TrackArtistCredit(
              artistId: 'art-queen',
              name: 'Queen',
              role: 'main',
              position: 0,
            ),
            TrackArtistCredit(
              artistId: 'art-baker',
              name: 'Roy Thomas Baker',
              role: 'producer',
              position: 1,
            ),
          ],
          commandHandlers: {
            'GetTrack': (_) => {
              'code': 200,
              'status': 'success',
              'data': {
                'id': 'trk-roles',
                'pcm_hash': 'pcm-roles',
                'title': 'Bohemian Rhapsody (Remaster)',
              },
            },
          },
        );
        final service = CoreMusicService(bridge: bridge);

        final updated = await service.updateTrack(
          const Track(
            id: 'trk-roles',
            pcmHash: 'pcm-roles',
            title: 'Bohemian Rhapsody (Remaster)',
            artistName: 'Queen',
          ),
        );

        expect(updated.title, 'Bohemian Rhapsody (Remaster)');
        expect(updated.artistName, 'Queen');
        expect(
          bridge.calls.where((c) => c['command'] == 'track.set_artists'),
          isEmpty,
        );
      },
    );

    test(
      'post-commit GetTrack refetch failure returns locally reconciled Track instead of throwing PartialTrackUpdateException',
      () async {
        var getTrackCalls = 0;
        final bridge = _RecordingStubBridge(
          storedTrack: const Track(
            id: 'trk-refetch-fail',
            pcmHash: 'pcm-refetch',
            title: 'Old Title',
            artistName: 'Old Artist',
            albumTitle: 'Old Album',
            trackNumber: 1,
            discNumber: 1,
          ),
          storedArtists: const [
            TrackArtistCredit(
              artistId: 'art-old',
              name: 'Old Artist',
              role: 'main',
              position: 0,
            ),
          ],
          albumsById: const {'alb-old': 'Old Album', 'alb-new': 'New Album'},
          commandHandlers: {
            'GetTrack': (_) {
              getTrackCalls++;
              if (getTrackCalls == 1) {
                // First GetTrack hydrates UpdateTrack scalar write
                return {
                  'code': 200,
                  'status': 'success',
                  'data': {
                    'id': 'trk-refetch-fail',
                    'pcm_hash': 'pcm-refetch',
                    'title': 'New Title',
                    'album_title': 'Old Album',
                    'track_number': 1,
                    'disc_number': 1,
                  },
                };
              }
              // Trailing post-commit refresh transiently fails
              return {
                'code': 500,
                'status': 'error',
                'error': {
                  'type': 'DatabaseError',
                  'message': 'Transient refresh failure',
                },
              };
            },
          },
        );
        final service = CoreMusicService(bridge: bridge);

        final updated = await service.updateTrack(
          const Track(
            id: 'trk-refetch-fail',
            pcmHash: 'pcm-refetch',
            title: 'New Title',
            artistName: 'New Artist',
            albumTitle: 'New Album',
            trackNumber: 5,
            discNumber: 2,
          ),
        );

        expect(updated.title, 'New Title');
        expect(updated.artistName, 'New Artist');
        expect(updated.albumTitle, 'New Album');
        expect(updated.trackNumber, 5);
        expect(updated.discNumber, 2);
      },
    );

    test(
      'failed AddTrackAlbum after RemoveTrackAlbum without rollback clears stale album fields on persistedTrack',
      () async {
        final bridge = _RecordingStubBridge(
          storedTrack: const Track(
            id: 'trk-unrolled',
            pcmHash: 'pcm-unrolled',
            title: 'Original Title',
            artistName: 'Old Artist',
            albumTitle: 'Old Album',
            trackNumber: 3,
            discNumber: 1,
          ),
          storedArtists: const [
            TrackArtistCredit(
              artistId: 'art-old',
              name: 'Old Artist',
              role: 'main',
              position: 0,
            ),
          ],
          commandHandlers: {
            'GetAlbumsByTitle': (_) => {
              'code': 200,
              'status': 'success',
              'data': const <dynamic>[],
            },
            'AddTrackAlbum': (_) => {
              'code': 500,
              'status': 'error',
              'error': {
                'type': 'DatabaseError',
                'message': 'Simulated AddTrackAlbum failure',
              },
            },
          },
        );
        final service = CoreMusicService(bridge: bridge);

        PartialTrackUpdateBridgeException? caught;
        try {
          await service.updateTrack(
            const Track(
              id: 'trk-unrolled',
              pcmHash: 'pcm-unrolled',
              title: 'Updated Title',
              artistName: 'New Artist',
              albumTitle: 'New Album',
              trackNumber: 9,
              discNumber: 2,
            ),
          );
        } on PartialTrackUpdateBridgeException catch (e) {
          caught = e;
        }

        expect(caught, isNotNull);
        expect(caught!.code, 500);
        expect(caught.message, 'Simulated AddTrackAlbum failure');
        expect((caught.details?['error'] as Map?)?['type'], 'DatabaseError');
        expect(caught.artistsSynced, isTrue);
        expect(caught.persistedTrack.title, 'Updated Title');
        expect(caught.persistedTrack.artistName, 'New Artist');
        expect(caught.persistedTrack.albumTitle, isNull);
        expect(caught.persistedTrack.trackNumber, isNull);
        expect(caught.persistedTrack.discNumber, isNull);
      },
    );

    test(
      'wraps non-LyraBridgeException errors in PartialTrackUpdateException (not bridge subclass) while preserving stack trace',
      () async {
        Never throwStateError(Map<String, dynamic> _) {
          throw StateError('unexpected non-bridge failure');
        }

        final bridge = _RecordingStubBridge(
          storedTrack: const Track(
            id: 'trk-non-bridge',
            pcmHash: 'pcm-non-bridge',
            title: 'Original',
            artistName: 'Old Artist',
          ),
          storedArtists: const [
            TrackArtistCredit(
              artistId: 'art-old',
              name: 'Old Artist',
              role: 'main',
              position: 0,
            ),
          ],
          commandHandlers: {'track.set_artists': throwStateError},
        );
        final service = CoreMusicService(bridge: bridge);

        PartialTrackUpdateException? caught;
        StackTrace? caughtStack;
        try {
          await service.updateTrack(
            const Track(
              id: 'trk-non-bridge',
              pcmHash: 'pcm-non-bridge',
              title: 'Updated Title',
              artistName: 'New Artist',
            ),
          );
        } on PartialTrackUpdateException catch (e, st) {
          caught = e;
          caughtStack = st;
        }

        expect(caught, isNotNull);
        expect(caught, isNot(isA<LyraBridgeException>()));
        expect(caught!.persistedTrack.title, 'Updated Title');
        expect(caught.artistsSynced, isFalse);
        expect(
          caught.cause,
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'unexpected non-bridge failure',
          ),
        );
        expect(caughtStack.toString(), contains('throwStateError'));
      },
    );

    test(
      'targeted-album updateTrack reconciles trackNumber/discNumber when post-commit GetTrack fails',
      () async {
        // Case A: non-null trackNumber update + post-commit GetTrack failure
        var getTrackCallsA = 0;
        final bridgeA = _RecordingStubBridge(
          storedTrack: const Track(
            id: 'trk-target-refetch-a',
            pcmHash: 'pcm-target-a',
            title: 'Song A',
            albumTitle: 'Target Album',
            trackNumber: 1,
            discNumber: 1,
          ),
          storedArtists: const [
            TrackArtistCredit(
              artistId: 'art-1',
              name: 'Artist 1',
              role: 'main',
              position: 0,
            ),
          ],
          albumsById: const {'alb-target': 'Target Album'},
          commandHandlers: {
            'GetTrack': (_) {
              getTrackCallsA++;
              if (getTrackCallsA == 1) {
                return {
                  'code': 200,
                  'status': 'success',
                  'data': {
                    'id': 'trk-target-refetch-a',
                    'pcm_hash': 'pcm-target-a',
                    'title': 'Song A',
                    'album_title': 'Target Album',
                    'track_number': 1,
                    'disc_number': 1,
                  },
                };
              }
              return {
                'code': 500,
                'status': 'error',
                'error': {
                  'type': 'DatabaseError',
                  'message': 'Transient refresh failure',
                },
              };
            },
          },
        );
        final serviceA = CoreMusicService(bridge: bridgeA);

        final updatedA = await serviceA.updateTrack(
          const Track(
            id: 'trk-target-refetch-a',
            pcmHash: 'pcm-target-a',
            title: 'Song A',
            artistName: 'Artist 1',
            albumTitle: 'Target Album',
            trackNumber: 9,
            discNumber: 2,
          ),
          targetAlbumId: 'alb-target',
        );
        expect(updatedA.albumTitle, 'Target Album');
        expect(updatedA.trackNumber, 9);
        expect(updatedA.discNumber, 2);
        expect(getTrackCallsA, 2);
        expect(
          bridgeA.calls.where((c) => c['command'] == 'GetAlbumsByTitle'),
          isEmpty,
        );
        final updateAlbCallA = bridgeA.calls.singleWhere(
          (c) => c['command'] == 'UpdateTrackAlbum',
        );
        expect(updateAlbCallA['params'], {
          'track_id': 'trk-target-refetch-a',
          'album_id': 'alb-target',
          'position': 9,
          'disc_number': 2,
        });

        // Case A2: UpdateTrackAlbum succeeds (insertedNewLink == false) with discNumber: null -> preserves rollbackDiscNumber (1)
        var getTrackCallsA2 = 0;
        final bridgeA2 = _RecordingStubBridge(
          storedTrack: const Track(
            id: 'trk-target-refetch-a2',
            pcmHash: 'pcm-target-a2',
            title: 'Song A2',
            albumTitle: 'Target Album',
            trackNumber: 1,
            discNumber: 1,
          ),
          storedArtists: const [
            TrackArtistCredit(
              artistId: 'art-1',
              name: 'Artist 1',
              role: 'main',
              position: 0,
            ),
          ],
          albumsById: const {'alb-target': 'Target Album'},
          commandHandlers: {
            'GetTrack': (_) {
              getTrackCallsA2++;
              if (getTrackCallsA2 == 1) {
                return {
                  'code': 200,
                  'status': 'success',
                  'data': {
                    'id': 'trk-target-refetch-a2',
                    'pcm_hash': 'pcm-target-a2',
                    'title': 'Song A2',
                    'album_title': 'Target Album',
                    'track_number': 1,
                    'disc_number': 1,
                  },
                };
              }
              return {
                'code': 500,
                'status': 'error',
                'error': {
                  'type': 'DatabaseError',
                  'message': 'Transient refresh failure',
                },
              };
            },
          },
        );
        final serviceA2 = CoreMusicService(bridge: bridgeA2);

        final updatedA2 = await serviceA2.updateTrack(
          const Track(
            id: 'trk-target-refetch-a2',
            pcmHash: 'pcm-target-a2',
            title: 'Song A2',
            artistName: 'Artist 1',
            albumTitle: 'Target Album',
            trackNumber: 9,
            discNumber: null,
          ),
          targetAlbumId: 'alb-target',
        );
        expect(getTrackCallsA2, 2);
        expect(updatedA2.albumTitle, 'Target Album');
        expect(updatedA2.trackNumber, 9);
        expect(updatedA2.discNumber, 1);

        // Case B: clear trackNumber (null) + post-commit GetTrack failure
        var getTrackCallsB = 0;
        final bridgeB = _RecordingStubBridge(
          storedTrack: const Track(
            id: 'trk-target-refetch-b',
            pcmHash: 'pcm-target-b',
            title: 'Song B',
            albumTitle: 'Target Album',
            trackNumber: 4,
            discNumber: 1,
          ),
          storedArtists: const [
            TrackArtistCredit(
              artistId: 'art-1',
              name: 'Artist 1',
              role: 'main',
              position: 0,
            ),
          ],
          albumsById: const {'alb-target': 'Target Album'},
          commandHandlers: {
            'GetTrack': (_) {
              getTrackCallsB++;
              if (getTrackCallsB == 1) {
                return {
                  'code': 200,
                  'status': 'success',
                  'data': {
                    'id': 'trk-target-refetch-b',
                    'pcm_hash': 'pcm-target-b',
                    'title': 'Song B',
                    'album_title': 'Target Album',
                    'track_number': 4,
                    'disc_number': 1,
                  },
                };
              }
              return {
                'code': 500,
                'status': 'error',
                'error': {
                  'type': 'DatabaseError',
                  'message': 'Transient refresh failure',
                },
              };
            },
          },
        );
        final serviceB = CoreMusicService(bridge: bridgeB);

        final updatedB = await serviceB.updateTrack(
          const Track(
            id: 'trk-target-refetch-b',
            pcmHash: 'pcm-target-b',
            title: 'Song B',
            artistName: 'Artist 1',
            albumTitle: 'Target Album',
            trackNumber: null,
            discNumber: 2,
          ),
          targetAlbumId: 'alb-target',
          previousTrackNumber: 4,
          previousDiscNumber: 1,
        );
        expect(updatedB.albumTitle, 'Target Album');
        expect(updatedB.trackNumber, isNull);
        expect(updatedB.discNumber, 2);
        expect(getTrackCallsB, 2);
        expect(
          bridgeB.calls.where((c) => c['command'] == 'GetAlbumsByTitle'),
          isEmpty,
        );
        final removeAlbCallB = bridgeB.calls.singleWhere(
          (c) => c['command'] == 'RemoveTrackAlbum',
        );
        expect(removeAlbCallB['params'], {
          'track_id': 'trk-target-refetch-b',
          'album_id': 'alb-target',
        });
        final addAlbCallB = bridgeB.calls.singleWhere(
          (c) => c['command'] == 'AddTrackAlbum',
        );
        expect(addAlbCallB['params'], {
          'track_id': 'trk-target-refetch-b',
          'album_id': 'alb-target',
          'disc_number': 2,
        });
      },
    );

    test(
      'targeted-album clear-position rollback preserves null previousDiscNumber instead of writing failed new discNumber',
      () async {
        var addAttempts = 0;
        final bridge = _RecordingStubBridge(
          storedTrack: const Track(
            id: 'trk-null-disc-rb',
            pcmHash: 'pcm-rb',
            title: 'Single Disc Track',
            albumTitle: 'Single Disc Album',
            trackNumber: 4,
            discNumber: null,
          ),
          storedArtists: const [
            TrackArtistCredit(
              artistId: 'art-1',
              name: 'Artist 1',
              role: 'main',
              position: 0,
            ),
          ],
          albumsById: const {'alb-single': 'Single Disc Album'},
          commandHandlers: {
            'AddTrackAlbum': (params) {
              addAttempts++;
              if (addAttempts == 1) {
                return {
                  'code': 500,
                  'status': 'error',
                  'error': {
                    'type': 'DatabaseError',
                    'message': 'First AddTrackAlbum failed',
                  },
                };
              }
              return {'code': 201, 'status': 'success', 'data': {}};
            },
          },
        );
        final service = CoreMusicService(bridge: bridge);

        PartialTrackUpdateBridgeException? caught;
        try {
          await service.updateTrack(
            const Track(
              id: 'trk-null-disc-rb',
              pcmHash: 'pcm-rb',
              title: 'Single Disc Track',
              artistName: 'Artist 1',
              albumTitle: 'Single Disc Album',
              trackNumber: null,
              discNumber: 2,
            ),
            targetAlbumId: 'alb-single',
            previousTrackNumber: 4,
            previousDiscNumber: null,
          );
        } on PartialTrackUpdateBridgeException catch (e) {
          caught = e;
        }

        expect(caught, isNotNull);
        expect(caught!.code, 500);
        expect(caught.message, 'First AddTrackAlbum failed');
        expect((caught.details?['error'] as Map?)?['type'], 'DatabaseError');
        expect(caught.artistsSynced, isFalse);
        expect(caught.persistedTrack.artistName, 'Artist 1');
        expect(caught.persistedTrack.albumTitle, 'Single Disc Album');
        expect(caught.persistedTrack.trackNumber, 4);
        expect(caught.persistedTrack.discNumber, isNull);

        final addCalls = bridge.calls
            .where((c) => c['command'] == 'AddTrackAlbum')
            .toList();
        expect(addCalls, hasLength(2));
        expect(addCalls[0]['params'], {
          'track_id': 'trk-null-disc-rb',
          'album_id': 'alb-single',
          'disc_number': 2,
        });
        expect(addCalls[1]['params'], {
          'track_id': 'trk-null-disc-rb',
          'album_id': 'alb-single',
          'position': 4,
        });
        expect(
          (addCalls[1]['params'] as Map).containsKey('disc_number'),
          isFalse,
        );
      },
    );

    test(
      'targeted-album 404 UpdateTrackAlbum fallback to AddTrackAlbum(discNumber: null) reconciles discNumber: null when post-commit GetTrack fails',
      () async {
        var getTrackCalls = 0;
        final bridge = _RecordingStubBridge(
          storedTrack: const Track(
            id: 'trk-404-insert',
            pcmHash: 'pcm-404-ins',
            title: 'Insert Fallback',
            albumTitle: 'Target Album',
            trackNumber: 1,
            discNumber: 1,
          ),
          storedArtists: const [
            TrackArtistCredit(
              artistId: 'art-1',
              name: 'Artist 1',
              role: 'main',
              position: 0,
            ),
          ],
          albumsById: const {'alb-target': 'Target Album'},
          commandHandlers: {
            'GetTrack': (_) {
              getTrackCalls++;
              if (getTrackCalls == 1) {
                return {
                  'code': 200,
                  'status': 'success',
                  'data': {
                    'id': 'trk-404-insert',
                    'pcm_hash': 'pcm-404-ins',
                    'title': 'Insert Fallback',
                    'album_title': 'Target Album',
                    'track_number': 1,
                    'disc_number': 1,
                  },
                };
              }
              return {
                'code': 500,
                'status': 'error',
                'error': {
                  'type': 'DatabaseError',
                  'message': 'Post-commit GetTrack failed',
                },
              };
            },
            'UpdateTrackAlbum': (_) => {
              'code': 404,
              'status': 'error',
              'error': {'type': 'RelationNotFound', 'message': 'Link missing'},
            },
          },
        );
        final service = CoreMusicService(bridge: bridge);

        final updated = await service.updateTrack(
          const Track(
            id: 'trk-404-insert',
            pcmHash: 'pcm-404-ins',
            title: 'Insert Fallback',
            artistName: 'Artist 1',
            albumTitle: 'Target Album',
            trackNumber: 9,
            discNumber: null,
          ),
          targetAlbumId: 'alb-target',
        );

        expect(getTrackCalls, 2);
        expect(updated.albumTitle, 'Target Album');
        expect(updated.trackNumber, 9);
        expect(updated.discNumber, isNull);
        final addCall = bridge.calls.singleWhere(
          (c) => c['command'] == 'AddTrackAlbum',
        );
        expect(addCall['params'], {
          'track_id': 'trk-404-insert',
          'album_id': 'alb-target',
          'position': 9,
        });
      },
    );

    test(
      'multi-album secondary target preserves primary album projection on post-commit GetTrack failure and failed rollback',
      () async {
        // Case A: Secondary target update succeeds, post-commit GetTrack fails -> primary (1, 1) preserved
        var getTrackCallsA = 0;
        final bridgeA = _RecordingStubBridge(
          storedTrack: const Track(
            id: 'trk-multi-a',
            pcmHash: 'pcm-multi-a',
            title: 'Multi Album Track',
            albumTitle: 'Primary Album',
            trackNumber: 1,
            discNumber: 1,
          ),
          storedArtists: const [
            TrackArtistCredit(
              artistId: 'art-1',
              name: 'Artist 1',
              role: 'main',
              position: 0,
            ),
          ],
          albumsById: const {
            'alb-primary': 'Primary Album',
            'alb-secondary': 'Secondary Box',
          },
          commandHandlers: {
            'GetTrack': (_) {
              getTrackCallsA++;
              if (getTrackCallsA == 1) {
                return {
                  'code': 200,
                  'status': 'success',
                  'data': {
                    'id': 'trk-multi-a',
                    'pcm_hash': 'pcm-multi-a',
                    'title': 'Multi Album Track',
                    'album_title': 'Primary Album',
                    'track_number': 1,
                    'disc_number': 1,
                  },
                };
              }
              return {
                'code': 500,
                'status': 'error',
                'error': {
                  'type': 'DatabaseError',
                  'message': 'Post-commit GetTrack failed',
                },
              };
            },
          },
        );
        final serviceA = CoreMusicService(bridge: bridgeA);

        final updatedA = await serviceA.updateTrack(
          const Track(
            id: 'trk-multi-a',
            pcmHash: 'pcm-multi-a',
            title: 'Multi Album Track',
            artistName: 'Artist 1',
            albumTitle: 'Primary Album',
            trackNumber: 9,
            discNumber: 2,
          ),
          targetAlbumId: 'alb-secondary',
          previousTrackNumber: 7,
          previousDiscNumber: 2,
        );
        expect(getTrackCallsA, 2);
        expect(updatedA.albumTitle, 'Primary Album');
        expect(updatedA.trackNumber, 1);
        expect(updatedA.discNumber, 1);

        // Case B: Secondary clear-position AddTrackAlbum + rollback both fail, GetTrack succeeds -> preserves primary
        var getTrackCallsB = 0;
        final bridgeB = _RecordingStubBridge(
          storedTrack: const Track(
            id: 'trk-multi-b',
            pcmHash: 'pcm-multi-b',
            title: 'Multi Album Track B',
            albumTitle: 'Primary Album',
            trackNumber: 1,
            discNumber: 1,
          ),
          storedArtists: const [
            TrackArtistCredit(
              artistId: 'art-1',
              name: 'Artist 1',
              role: 'main',
              position: 0,
            ),
          ],
          albumsById: const {
            'alb-primary': 'Primary Album',
            'alb-secondary': 'Secondary Box',
          },
          commandHandlers: {
            'GetTrack': (_) {
              getTrackCallsB++;
              return {
                'code': 200,
                'status': 'success',
                'data': {
                  'id': 'trk-multi-b',
                  'pcm_hash': 'pcm-multi-b',
                  'title': 'Multi Album Track B',
                  'album_title': 'Primary Album',
                  'track_number': 1,
                  'disc_number': 1,
                },
              };
            },
            'AddTrackAlbum': (_) => {
              'code': 500,
              'status': 'error',
              'error': {
                'type': 'DatabaseError',
                'message': 'Secondary AddTrackAlbum failed',
              },
            },
          },
        );
        final serviceB = CoreMusicService(bridge: bridgeB);

        PartialTrackUpdateBridgeException? caughtB;
        try {
          await serviceB.updateTrack(
            const Track(
              id: 'trk-multi-b',
              pcmHash: 'pcm-multi-b',
              title: 'Multi Album Track B',
              artistName: 'Artist 1',
              albumTitle: 'Primary Album',
              trackNumber: null,
              discNumber: 2,
            ),
            targetAlbumId: 'alb-secondary',
            previousTrackNumber: 7,
            previousDiscNumber: 2,
          );
        } on PartialTrackUpdateBridgeException catch (e) {
          caughtB = e;
        }
        expect(caughtB, isNotNull);
        expect(getTrackCallsB, 2);
        expect(caughtB!.code, 500);
        expect(caughtB.message, 'Secondary AddTrackAlbum failed');
        expect((caughtB.details?['error'] as Map?)?['type'], 'DatabaseError');
        expect(caughtB.artistsSynced, isFalse);
        expect(caughtB.persistedTrack.albumTitle, 'Primary Album');
        expect(caughtB.persistedTrack.trackNumber, 1);
        expect(caughtB.persistedTrack.discNumber, 1);
        expect(caughtB.persistedTrack.artistName, 'Artist 1');

        // Case C: Secondary clear-position AddTrackAlbum + rollback + GetTrack all fail -> still preserves primary (does NOT wipe)
        var getTrackCallsC = 0;
        final bridgeC = _RecordingStubBridge(
          storedTrack: const Track(
            id: 'trk-multi-c',
            pcmHash: 'pcm-multi-c',
            title: 'Multi Album Track C',
            albumTitle: 'Primary Album',
            trackNumber: 1,
            discNumber: 1,
          ),
          storedArtists: const [
            TrackArtistCredit(
              artistId: 'art-1',
              name: 'Artist 1',
              role: 'main',
              position: 0,
            ),
          ],
          albumsById: const {
            'alb-primary': 'Primary Album',
            'alb-secondary': 'Secondary Box',
          },
          commandHandlers: {
            'GetTrack': (_) {
              getTrackCallsC++;
              if (getTrackCallsC == 1) {
                return {
                  'code': 200,
                  'status': 'success',
                  'data': {
                    'id': 'trk-multi-c',
                    'pcm_hash': 'pcm-multi-c',
                    'title': 'Multi Album Track C',
                    'album_title': 'Primary Album',
                    'track_number': 1,
                    'disc_number': 1,
                  },
                };
              }
              return {
                'code': 500,
                'status': 'error',
                'error': {
                  'type': 'DatabaseError',
                  'message': 'GetTrack unavailable',
                },
              };
            },
            'AddTrackAlbum': (_) => {
              'code': 500,
              'status': 'error',
              'error': {
                'type': 'DatabaseError',
                'message': 'Secondary AddTrackAlbum failed',
              },
            },
          },
        );
        final serviceC = CoreMusicService(bridge: bridgeC);

        PartialTrackUpdateBridgeException? caughtC;
        try {
          await serviceC.updateTrack(
            const Track(
              id: 'trk-multi-c',
              pcmHash: 'pcm-multi-c',
              title: 'Multi Album Track C',
              artistName: 'Artist 1',
              albumTitle: 'Primary Album',
              trackNumber: null,
              discNumber: 2,
            ),
            targetAlbumId: 'alb-secondary',
            previousTrackNumber: 1,
            previousDiscNumber: 1,
          );
        } on PartialTrackUpdateBridgeException catch (e) {
          caughtC = e;
        }
        expect(caughtC, isNotNull);
        expect(getTrackCallsC, 2);
        expect(caughtC!.code, 500);
        expect(caughtC.message, 'Secondary AddTrackAlbum failed');
        expect((caughtC.details?['error'] as Map?)?['type'], 'DatabaseError');
        expect(caughtC.artistsSynced, isFalse);
        expect(caughtC.persistedTrack.albumTitle, 'Primary Album');
        expect(caughtC.persistedTrack.trackNumber, 1);
        expect(caughtC.persistedTrack.discNumber, 1);
        final getAlbumCallC = bridgeC.calls.singleWhere(
          (c) => c['command'] == 'GetAlbum',
        );
        expect(getAlbumCallC['params'], {'id': 'alb-secondary'});
      },
    );

    test(
      'targeted-album clear-position failure with failed rollback clears stale album fields on persistedTrack',
      () async {
        var getTrackCalls = 0;
        final bridge = _RecordingStubBridge(
          storedTrack: const Track(
            id: 'trk-target-fail',
            pcmHash: 'pcm-target-fail',
            title: 'Song Fail',
            albumTitle: 'Target Album',
            trackNumber: 4,
            discNumber: 1,
          ),
          storedArtists: const [
            TrackArtistCredit(
              artistId: 'art-1',
              name: 'Artist 1',
              role: 'main',
              position: 0,
            ),
          ],
          albumsById: const {'alb-target': 'Target Album'},
          commandHandlers: {
            'GetTrack': (_) {
              getTrackCalls++;
              if (getTrackCalls == 1) {
                return {
                  'code': 200,
                  'status': 'success',
                  'data': {
                    'id': 'trk-target-fail',
                    'pcm_hash': 'pcm-target-fail',
                    'title': 'Song Fail',
                    'album_title': 'Target Album',
                    'track_number': 4,
                    'disc_number': 1,
                  },
                };
              }
              // Post-removal GetTrack reflects unlinked album (or fails)
              return {
                'code': 500,
                'status': 'error',
                'error': {
                  'type': 'DatabaseError',
                  'message': 'DB unavailable after rollback failure',
                },
              };
            },
            'AddTrackAlbum': (_) => {
              'code': 500,
              'status': 'error',
              'error': {
                'type': 'DatabaseError',
                'message': 'Simulated AddTrackAlbum & rollback failure',
              },
            },
          },
        );
        final service = CoreMusicService(bridge: bridge);

        PartialTrackUpdateBridgeException? caught;
        try {
          await service.updateTrack(
            const Track(
              id: 'trk-target-fail',
              pcmHash: 'pcm-target-fail',
              title: 'Song Fail',
              artistName: 'Artist 1',
              albumTitle: 'Target Album',
              trackNumber: null,
              discNumber: 2,
            ),
            targetAlbumId: 'alb-target',
            previousTrackNumber: 4,
            previousDiscNumber: 1,
          );
        } on PartialTrackUpdateBridgeException catch (e) {
          caught = e;
        }

        expect(caught, isNotNull);
        expect(getTrackCalls, 2);
        expect(caught!.code, 500);
        expect(caught.message, 'Simulated AddTrackAlbum & rollback failure');
        expect((caught.details?['error'] as Map?)?['type'], 'DatabaseError');
        expect(caught.artistsSynced, isFalse);
        expect(caught.persistedTrack.artistName, 'Artist 1');
        expect(caught.persistedTrack.albumTitle, isNull);
        expect(caught.persistedTrack.trackNumber, isNull);
        expect(caught.persistedTrack.discNumber, isNull);

        expect(
          bridge.calls.where((c) => c['command'] == 'GetAlbumsByTitle'),
          isEmpty,
        );
        final removeCall = bridge.calls.singleWhere(
          (c) => c['command'] == 'RemoveTrackAlbum',
        );
        expect(removeCall['params'], {
          'track_id': 'trk-target-fail',
          'album_id': 'alb-target',
        });
        final addCalls = bridge.calls
            .where((c) => c['command'] == 'AddTrackAlbum')
            .toList();
        expect(addCalls, hasLength(2));
        expect(addCalls[0]['params'], {
          'track_id': 'trk-target-fail',
          'album_id': 'alb-target',
          'disc_number': 2,
        });
        expect(addCalls[1]['params'], {
          'track_id': 'trk-target-fail',
          'album_id': 'alb-target',
          'position': 4,
          'disc_number': 1,
        });
      },
    );

    test(
      'targeted-album single-album clear-position failure reconciles via GetTrack when post-failure GetTrack succeeds',
      () async {
        var getTrackCalls = 0;
        final bridge = _RecordingStubBridge(
          storedTrack: const Track(
            id: 'trk-single-refetch',
            pcmHash: 'pcm-single-rf',
            title: 'Single Album Fail',
            albumTitle: 'Target Album',
            trackNumber: 4,
            discNumber: 1,
          ),
          storedArtists: const [
            TrackArtistCredit(
              artistId: 'art-1',
              name: 'Artist 1',
              role: 'main',
              position: 0,
            ),
          ],
          albumsById: const {'alb-target': 'Target Album'},
          commandHandlers: {
            'GetTrack': (_) {
              getTrackCalls++;
              if (getTrackCalls == 1) {
                return {
                  'code': 200,
                  'status': 'success',
                  'data': {
                    'id': 'trk-single-refetch',
                    'pcm_hash': 'pcm-single-rf',
                    'title': 'Single Album Fail',
                    'album_title': 'Target Album',
                    'track_number': 4,
                    'disc_number': 1,
                  },
                };
              }
              return {
                'code': 200,
                'status': 'success',
                'data': {
                  'id': 'trk-single-refetch',
                  'pcm_hash': 'pcm-single-rf',
                  'title': 'Single Album Fail',
                },
              };
            },
            'AddTrackAlbum': (_) => {
              'code': 500,
              'status': 'error',
              'error': {
                'type': 'DatabaseError',
                'message': 'Simulated AddTrackAlbum & rollback failure',
              },
            },
          },
        );
        final service = CoreMusicService(bridge: bridge);

        PartialTrackUpdateBridgeException? caught;
        try {
          await service.updateTrack(
            const Track(
              id: 'trk-single-refetch',
              pcmHash: 'pcm-single-rf',
              title: 'Single Album Fail',
              artistName: 'Artist 1',
              albumTitle: 'Target Album',
              trackNumber: null,
              discNumber: 2,
            ),
            targetAlbumId: 'alb-target',
            previousTrackNumber: 4,
            previousDiscNumber: 1,
          );
        } on PartialTrackUpdateBridgeException catch (e) {
          caught = e;
        }

        expect(caught, isNotNull);
        expect(getTrackCalls, 2);
        expect(caught!.code, 500);
        expect(caught.message, 'Simulated AddTrackAlbum & rollback failure');
        expect((caught.details?['error'] as Map?)?['type'], 'DatabaseError');
        expect(caught.artistsSynced, isFalse);
        expect(caught.persistedTrack.artistName, 'Artist 1');
        expect(caught.persistedTrack.albumTitle, isNull);
        expect(caught.persistedTrack.trackNumber, isNull);
        expect(caught.persistedTrack.discNumber, isNull);
      },
    );
  });
}
