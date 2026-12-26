// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ui/core/bridge/lyra_bridge.dart';
import 'package:ui/core/repositories/artist_repository.dart';
import 'package:ui/core/repositories/track_repository.dart';
import 'package:ui/features/models/artist.dart';
import 'package:ui/features/models/artist_governance.dart';
import 'package:ui/features/models/track.dart';

typedef _StubHandler =
    FutureOr<Map<String, dynamic>> Function(Map<String, dynamic>? params);

class _RecordedCall {
  final String action;
  final Map<String, dynamic>? params;

  const _RecordedCall(this.action, this.params);
}

/// Lightweight in-memory [LyraBridge] stub decoupled from `MockLyraBridge`.
class _StubLyraBridge implements LyraBridge {
  final Map<String, _StubHandler> _handlers = {};
  final List<_RecordedCall> calls = [];

  void on(String action, _StubHandler handler) {
    _handlers[action] = handler;
  }

  _RecordedCall get lastCall => calls.last;

  @override
  bool get isMockMode => true;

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
  Future<Map<String, dynamic>> executeCommand(
    String action, [
    Map<String, dynamic>? params,
  ]) async {
    calls.add(
      _RecordedCall(
        action,
        params == null ? null : Map<String, dynamic>.from(params),
      ),
    );
    final handler = _handlers[action];
    if (handler == null) {
      throw StateError('No stub registered for action "$action"');
    }
    return await handler(params);
  }

  @override
  Future<Map<String, dynamic>> rawDispatch(
    Map<dynamic, dynamic> requestPayload,
  ) {
    throw UnimplementedError();
  }

  @override
  Future<Map<String, dynamic>> listAudioDevices() {
    throw UnimplementedError();
  }

  @override
  Future<Map<String, dynamic>> setAudioOutputDevice(String deviceId) {
    throw UnimplementedError();
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  late _StubLyraBridge stub;
  late ArtistRepository artistRepo;
  late TrackRepository trackRepo;

  setUp(() {
    stub = _StubLyraBridge();
    artistRepo = ArtistRepository(stub);
    trackRepo = TrackRepository(stub);
  });

  group('ArtistRepository governance RPCs (stub)', () {
    test(
      'listAliases omits artist_id when null and deserializes aliases list',
      () async {
        stub.on(
          'artist.list_aliases',
          (_) => {
            'code': 200,
            'data': {
              'aliases': [
                {
                  'id': 'alias-1',
                  'artist_id': 'art-1',
                  'artist_name': 'Miles Davis',
                  'alias_name': 'Miles Dewey Davis',
                  'alias_normalized': 'miles dewey davis',
                  'source': 'manual',
                  'created_at': '2026-01-15T10:20:30Z',
                },
              ],
            },
          },
        );

        final all = await artistRepo.listAliases();
        expect(stub.lastCall.action, 'artist.list_aliases');
        expect(stub.lastCall.params, isEmpty);
        expect(all, hasLength(1));
        expect(all.single.id, 'alias-1');
        expect(all.single.artistId, 'art-1');
        expect(all.single.artistName, 'Miles Davis');
        expect(all.single.aliasName, 'Miles Dewey Davis');
        expect(all.single.aliasNormalized, 'miles dewey davis');
        expect(all.single.source, 'manual');
        expect(all.single.createdAt, DateTime.utc(2026, 1, 15, 10, 20, 30));

        await artistRepo.listAliases(artistId: 'art-1');
        expect(stub.lastCall.params, {'artist_id': 'art-1'});
      },
    );

    test(
      'listAliases returns empty list when aliases field is missing',
      () async {
        stub.on('artist.list_aliases', (_) => {'code': 200, 'data': {}});
        expect(await artistRepo.listAliases(), isEmpty);
      },
    );

    test(
      'addAlias sends required fields, defaults source, and parses response',
      () async {
        stub.on(
          'artist.add_alias',
          (params) => {
            'code': 201,
            'data': {
              'id': 'alias-2',
              'artist_id': params?['artist_id'],
              'artist_name': 'Eagles',
              'alias_name': params?['alias_name'],
              'alias_normalized': 'the eagles',
              'source': params?['source'],
              'created_at': '2026-02-01 08:00:00',
            },
          },
        );

        final created = await artistRepo.addAlias(
          artistId: 'art-2',
          aliasName: 'The Eagles',
        );
        expect(stub.lastCall.action, 'artist.add_alias');
        expect(stub.lastCall.params, {
          'artist_id': 'art-2',
          'alias_name': 'The Eagles',
          'source': 'manual',
        });
        expect(created.id, 'alias-2');
        expect(created.artistId, 'art-2');
        expect(created.aliasName, 'The Eagles');
        expect(created.source, 'manual');
        expect(created.createdAt, DateTime.utc(2026, 2, 1, 8, 0, 0));

        await artistRepo.addAlias(
          artistId: 'art-2',
          aliasName: 'Eagles Band',
          source: 'import',
        );
        expect(stub.lastCall.params?['source'], 'import');
      },
    );

    test('removeAlias sends alias_id and propagates bridge errors', () async {
      stub.on(
        'artist.remove_alias',
        (_) => {
          'code': 200,
          'data': {'alias_id': 'alias-1'},
        },
      );
      await artistRepo.removeAlias('alias-1');
      expect(stub.lastCall.action, 'artist.remove_alias');
      expect(stub.lastCall.params, {'alias_id': 'alias-1'});

      stub.on(
        'artist.remove_alias',
        (_) => {
          'code': 404,
          'status': 'error',
          'error': {'type': 'AliasNotFound', 'message': 'Alias not found'},
        },
      );
      await expectLater(
        () => artistRepo.removeAlias('missing-alias'),
        throwsA(isA<LyraBridgeException>().having((e) => e.code, 'code', 404)),
      );
    });

    test(
      'resolveName sends name and deserializes canonical and alias matches',
      () async {
        stub.on(
          'artist.resolve_name',
          (_) => {
            'code': 200,
            'data': {
              'normalized': 'yoasobi',
              'matches': [
                {
                  'artist_id': 'art-10',
                  'name': 'YOASOBI',
                  'matched_via': 'canonical',
                },
                {
                  'artist_id': 'art-11',
                  'name': '夜遊び',
                  'matched_via': 'alias',
                  'alias_name': 'YOASOBI',
                },
              ],
            },
          },
        );

        final res = await artistRepo.resolveName('YOASOBI');
        expect(stub.lastCall.action, 'artist.resolve_name');
        expect(stub.lastCall.params, {'name': 'YOASOBI'});
        expect(res.normalized, 'yoasobi');
        expect(res.isAmbiguous, isTrue);
        expect(res.matches, hasLength(2));
        expect(res.matches[0].artistId, 'art-10');
        expect(res.matches[0].isCanonical, isTrue);
        expect(res.matches[0].aliasName, isNull);
        expect(res.matches[1].artistId, 'art-11');
        expect(res.matches[1].isAlias, isTrue);
        expect(res.matches[1].aliasName, 'YOASOBI');
      },
    );

    test(
      'getMergeArtistPreview sends defaults/overrides and deserializes preview',
      () async {
        stub.on(
          'artist.preview_merge',
          (_) => {
            'code': 200,
            'data': {
              'migrated_track_count': 4,
              'role_conflicts': [
                {
                  'track_id': 'trk-1',
                  'target_role': 'featured',
                  'source_artist_id': 'art-src',
                  'source_role': 'main',
                  'resolved_role': 'main',
                  'target_position': 1,
                  'source_position': 0,
                  'resolved_position': 0,
                },
              ],
              'merged_image_count': 2,
              'merged_tag_count': 3,
              'merged_text_count': 1,
              'aliases_to_add': ['Source Alias'],
            },
          },
        );

        final preview = await artistRepo.getMergeArtistPreview(
          targetArtistId: 'art-tgt',
          sourceArtistIds: const ['art-src'],
        );
        expect(stub.lastCall.action, 'artist.preview_merge');
        expect(stub.lastCall.params, {
          'target_artist_id': 'art-tgt',
          'source_artist_ids': ['art-src'],
          'record_source_names_as_aliases': true,
          'prefer_target_role_on_conflict': true,
        });
        expect(preview.migratedTrackCount, 4);
        expect(preview.mergedImageCount, 2);
        expect(preview.mergedTagCount, 3);
        expect(preview.mergedTextCount, 1);
        expect(preview.aliasesToAdd, ['Source Alias']);
        expect(preview.roleConflicts, hasLength(1));
        expect(preview.roleConflicts.single.trackId, 'trk-1');
        expect(preview.roleConflicts.single.targetRole, 'featured');
        expect(preview.roleConflicts.single.sourceArtistId, 'art-src');
        expect(preview.roleConflicts.single.sourceRole, 'main');
        expect(preview.roleConflicts.single.resolvedRole, 'main');
        expect(preview.roleConflicts.single.targetPosition, 1);
        expect(preview.roleConflicts.single.sourcePosition, 0);
        expect(preview.roleConflicts.single.resolvedPosition, 0);

        await artistRepo.getMergeArtistPreview(
          targetArtistId: 'art-tgt',
          sourceArtistIds: const ['art-src'],
          recordSourceNamesAsAliases: false,
          preferTargetRoleOnConflict: false,
        );
        expect(
          stub.lastCall.params?['record_source_names_as_aliases'],
          isFalse,
        );
        expect(
          stub.lastCall.params?['prefer_target_role_on_conflict'],
          isFalse,
        );
      },
    );

    test(
      'mergeArtist sends request fields and deserializes MergeArtistResult',
      () async {
        stub.on(
          'artist.merge',
          (_) => {
            'code': 200,
            'data': {
              'target_artist_id': 'art-tgt',
              'merged_source_artist_ids': ['art-src-1', 'art-src-2'],
              'migrated_track_count': 5,
              'merged_image_count': 1,
              'merged_tag_count': 2,
              'merged_text_count': 0,
              'aliases_added': ['Src One'],
            },
          },
        );

        final result = await artistRepo.mergeArtist(
          targetArtistId: 'art-tgt',
          sourceArtistIds: const ['art-src-1', 'art-src-2'],
          recordSourceNamesAsAliases: true,
          preferTargetRoleOnConflict: false,
        );
        expect(stub.lastCall.action, 'artist.merge');
        expect(stub.lastCall.params, {
          'target_artist_id': 'art-tgt',
          'source_artist_ids': ['art-src-1', 'art-src-2'],
          'record_source_names_as_aliases': true,
          'prefer_target_role_on_conflict': false,
        });
        expect(result.targetArtistId, 'art-tgt');
        expect(result.mergedSourceArtistIds, ['art-src-1', 'art-src-2']);
        expect(result.migratedTrackCount, 5);
        expect(result.mergedImageCount, 1);
        expect(result.mergedTagCount, 2);
        expect(result.mergedTextCount, 0);
        expect(result.aliasesAdded, ['Src One']);
      },
    );

    test(
      'splitArtist serializes optional fields accurately and deserializes result',
      () async {
        stub.on(
          'artist.split',
          (_) => {
            'code': 200,
            'data': {
              'source_artist_id': 'art-duo',
              'source_deleted': true,
              'affected_track_count': 2,
              'target_artist_ids': ['art-a', 'art-b'],
              'aliases_added': ['Alice Solo'],
            },
          },
        );

        // Omit optional aliasesToRecord & trackIds
        final result = await artistRepo.splitArtist(
          sourceArtistId: 'art-duo',
          targets: const [
            TrackArtistInput(artistId: 'art-a', role: 'main', position: 0),
            TrackArtistInput(name: 'Bob', role: 'featured'),
          ],
        );
        expect(stub.lastCall.action, 'artist.split');
        expect(stub.lastCall.params, {
          'source_artist_id': 'art-duo',
          'targets': [
            {'artist_id': 'art-a', 'role': 'main', 'position': 0},
            {'name': 'Bob', 'role': 'featured'},
          ],
          'delete_source_if_empty': true,
        });
        expect(stub.lastCall.params!.containsKey('aliases_to_record'), isFalse);
        expect(stub.lastCall.params!.containsKey('track_ids'), isFalse);
        expect(result.sourceArtistId, 'art-duo');
        expect(result.sourceDeleted, isTrue);
        expect(result.affectedTrackCount, 2);
        expect(result.targetArtistIds, ['art-a', 'art-b']);
        expect(result.aliasesAdded, ['Alice Solo']);

        // Explicit empty trackIds is forwarded so Core can fail-fast reject it;
        // empty aliasesToRecord is omitted.
        await artistRepo.splitArtist(
          sourceArtistId: 'art-duo',
          targets: const [TrackArtistInput(artistId: 'art-a')],
          aliasesToRecord: const [],
          deleteSourceIfEmpty: false,
          trackIds: const [],
        );
        expect(stub.lastCall.params!.containsKey('aliases_to_record'), isFalse);
        expect(stub.lastCall.params?['delete_source_if_empty'], isFalse);
        expect(stub.lastCall.params?['track_ids'], isEmpty);

        // Non-empty aliasesToRecord and trackIds are serialized.
        await artistRepo.splitArtist(
          sourceArtistId: 'art-duo',
          targets: const [TrackArtistInput(artistId: 'art-a')],
          aliasesToRecord: const [
            AliasRecordInput(
              aliasName: 'Alice Solo',
              artistId: 'art-a',
              source: 'manual',
            ),
          ],
          trackIds: const ['trk-1', 'trk-2'],
        );
        expect(stub.lastCall.params?['aliases_to_record'], [
          {
            'alias_name': 'Alice Solo',
            'artist_id': 'art-a',
            'source': 'manual',
          },
        ]);
        expect(stub.lastCall.params?['track_ids'], ['trk-1', 'trk-2']);
      },
    );

    test(
      'createArtist hydrates minimal response via GetArtist and falls back on error',
      () async {
        stub.on(
          'CreateArtist',
          (_) => {
            'code': 201,
            'data': {'id': 'art-new', 'name': 'Bill Evans'},
          },
        );
        stub.on(
          'GetArtist',
          (_) => {
            'code': 200,
            'data': {
              'id': 'art-new',
              'name': 'Bill Evans',
              'musicbrainz_id': 'mb-123',
              'created_at': '2026-03-01T00:00:00Z',
            },
          },
        );

        final hydrated = await artistRepo.createArtist(
          const Artist(id: '', name: 'Bill Evans'),
        );
        expect(stub.calls.map((c) => c.action).toList(), [
          'CreateArtist',
          'GetArtist',
        ]);
        expect(hydrated.id, 'art-new');
        expect(hydrated.musicbrainzId, 'mb-123');

        // Fallback when GetArtist fails
        stub.on(
          'GetArtist',
          (_) => {
            'code': 500,
            'status': 'error',
            'error': {'message': 'Transient read error'},
          },
        );
        final fallback = await artistRepo.createArtist(
          const Artist(id: '', name: '  Bill Evans  ', spotifyId: 'sp-9'),
        );
        expect(fallback.id, 'art-new');
        expect(fallback.name, 'Bill Evans');
        expect(fallback.spotifyId, 'sp-9');
      },
    );
  });

  group('TrackRepository governance RPCs (stub)', () {
    test('getTrackArtists sends track_id and deserializes credits', () async {
      stub.on(
        'track.get_artists',
        (_) => {
          'code': 200,
          'data': {
            'track_id': 'trk-1',
            'artists': [
              {
                'artist_id': 'art-1',
                'name': 'Lead',
                'role': 'main',
                'position': 0,
              },
              {
                'artist_id': 'art-2',
                'name': 'Guest',
                'role': 'featured',
                'position': null,
              },
            ],
          },
        },
      );

      final credits = await trackRepo.getTrackArtists('trk-1');
      expect(stub.lastCall.action, 'track.get_artists');
      expect(stub.lastCall.params, {'track_id': 'trk-1'});
      expect(credits, hasLength(2));
      expect(credits[0].artistId, 'art-1');
      expect(credits[0].name, 'Lead');
      expect(credits[0].role, 'main');
      expect(credits[0].position, 0);
      expect(credits[1].artistId, 'art-2');
      expect(credits[1].role, 'featured');
      expect(credits[1].position, isNull);
    });

    test(
      'setTrackArtists defaults omitted role to main and parses response',
      () async {
        stub.on(
          'track.set_artists',
          (_) => {
            'code': 200,
            'data': {
              'track_id': 'trk-1',
              'artists': [
                {
                  'artist_id': 'art-1',
                  'name': 'Lead',
                  'role': 'main',
                  'position': 0,
                },
                {
                  'artist_id': 'art-new',
                  'name': 'Guest',
                  'role': 'featured',
                  'position': 1,
                },
              ],
            },
          },
        );

        final updated = await trackRepo.setTrackArtists('trk-1', const [
          TrackArtistInput(artistId: 'art-1', position: 0),
          TrackArtistInput(name: 'Guest', role: 'featured', position: 1),
        ]);
        expect(stub.lastCall.action, 'track.set_artists');
        expect(stub.lastCall.params, {
          'track_id': 'trk-1',
          'artists': [
            {'artist_id': 'art-1', 'position': 0, 'role': 'main'},
            {'name': 'Guest', 'role': 'featured', 'position': 1},
          ],
        });
        expect(updated, hasLength(2));
        expect(updated[0].role, 'main');
        expect(updated[1].role, 'featured');
      },
    );

    test(
      'importTrack forwards Phase 2 overrides and hydrates minimal response',
      () async {
        stub.on(
          'ImportTrack',
          (_) => {
            'code': 200,
            'data': {
              'track_id': 'trk-imp-1',
              'pcm_hash': 'a' * 64,
              'title': 'Override Title',
            },
          },
        );
        stub.on(
          'GetTrack',
          (_) => {
            'code': 200,
            'data': {
              'id': 'trk-imp-1',
              'pcm_hash': 'a' * 64,
              'title': 'Override Title',
              'artist_name': 'Lead Singer',
              'album_title': 'Override Album',
              'track_number': 7,
            },
          },
        );

        final track = await trackRepo.importTrack(
          '/music/test.flac',
          importEmbeddedTrackNumber: false,
          titleOverride: 'Override Title',
          albumOverride: 'Override Album',
          workOverride: 'Override Work',
          trackNumberOverride: 7,
          artistsOverride: const [
            TrackArtistInput(name: 'Lead Singer', role: 'main', position: 0),
          ],
          aliasesToRecord: const [
            AliasRecordInput(
              aliasName: 'Lead Stage',
              canonicalArtistName: 'Lead Singer',
              source: 'import',
            ),
          ],
        );

        final importCall = stub.calls.firstWhere(
          (c) => c.action == 'ImportTrack',
        );
        expect(importCall.params, {
          'source_path': '/music/test.flac',
          'import_embedded_track_number': false,
          'title_override': 'Override Title',
          'album_override': 'Override Album',
          'work_override': 'Override Work',
          'track_number_override': 7,
          'artists_override': [
            {'name': 'Lead Singer', 'role': 'main', 'position': 0},
          ],
          'aliases_to_record': [
            {
              'alias_name': 'Lead Stage',
              'canonical_artist_name': 'Lead Singer',
              'source': 'import',
            },
          ],
        });
        expect(stub.calls.map((c) => c.action).toList(), [
          'ImportTrack',
          'GetTrack',
        ]);
        expect(track.id, 'trk-imp-1');
        expect(track.artistName, 'Lead Singer');
        expect(track.trackNumber, 7);

        // Explicit empty artistsOverride is forwarded; empty aliasesToRecord is omitted.
        stub.calls.clear();
        await trackRepo.importTrack(
          '/music/empty_artists.flac',
          artistsOverride: const [],
          aliasesToRecord: const [],
        );
        final secondImport = stub.calls.firstWhere(
          (c) => c.action == 'ImportTrack',
        );
        expect(secondImport.params?['artists_override'], isEmpty);
        expect(secondImport.params!.containsKey('aliases_to_record'), isFalse);
        expect(
          secondImport.params!.containsKey('import_embedded_track_number'),
          isFalse,
        );
      },
    );

    test(
      'createTrack hydrates minimal response via GetTrack and falls back on error',
      () async {
        stub.on(
          'CreateTrack',
          (_) => {
            'code': 201,
            'data': {
              'id': 'trk-new',
              'pcm_hash': 'b' * 64,
              'title': 'Take Five',
            },
          },
        );
        stub.on(
          'GetTrack',
          (_) => {
            'code': 200,
            'data': {
              'id': 'trk-new',
              'pcm_hash': 'b' * 64,
              'title': 'Take Five',
              'artist_name': 'Dave Brubeck',
              'duration': 324000,
            },
          },
        );

        final hydrated = await trackRepo.createTrack(
          Track(id: '', pcmHash: 'b' * 64, title: 'Take Five'),
        );
        expect(stub.calls.map((c) => c.action).toList(), [
          'CreateTrack',
          'GetTrack',
        ]);
        expect(hydrated.id, 'trk-new');
        expect(hydrated.artistName, 'Dave Brubeck');
        expect(hydrated.durationMs, 324000);

        stub.on(
          'GetTrack',
          (_) => {
            'code': 500,
            'status': 'error',
            'error': {'message': 'Transient read error'},
          },
        );
        final fallback = await trackRepo.createTrack(
          Track(
            id: '',
            pcmHash: 'b' * 64,
            title: 'Take Five',
            durationMs: 324000,
          ),
        );
        expect(fallback.id, 'trk-new');
        expect(fallback.title, 'Take Five');
        expect(fallback.durationMs, 324000);
      },
    );

    test(
      'LibraryTrackItem.fromJson derives artistName from credits only when blank',
      () {
        final performerDerived = LibraryTrackItem.fromJson({
          'id': 'trk-1',
          'pcm_hash': 'c' * 64,
          'title': 'Track A',
          'artists': [
            {'artist_id': 'a1', 'name': 'Main Singer', 'role': 'main'},
            {'artist_id': 'a2', 'name': 'Guest', 'role': 'featured'},
            {'artist_id': 'a3', 'name': 'Mixer', 'role': 'producer'},
          ],
        });
        expect(performerDerived.track.artistName, 'Main Singer, Guest');

        final nonPerformerFallback = LibraryTrackItem.fromJson({
          'id': 'trk-2',
          'pcm_hash': 'c' * 64,
          'title': 'Track B',
          'artist_name': '   ',
          'artists': [
            {'artist_id': 'a3', 'name': 'Mixer', 'role': 'producer'},
          ],
        });
        expect(nonPerformerFallback.track.artistName, 'Mixer');

        final explicitPreserved = LibraryTrackItem.fromJson({
          'id': 'trk-3',
          'pcm_hash': 'c' * 64,
          'title': 'Track C',
          'artist_name': 'Explicit Summary',
          'artists': [
            {'artist_id': 'a1', 'name': 'Main Singer', 'role': 'main'},
          ],
        });
        expect(explicitPreserved.track.artistName, 'Explicit Summary');

        final nullRoleTreatedAsMain = LibraryTrackItem.fromJson({
          'id': 'trk-4',
          'pcm_hash': 'c' * 64,
          'title': 'Track D',
          'artists': [
            {'artist_id': 'a1', 'name': 'Alice', 'role': null},
            {'artist_id': 'a2', 'name': 'Bob', 'role': 'featured'},
            {'artist_id': 'a3', 'name': 'Carol', 'role': 'producer'},
          ],
        });
        expect(nullRoleTreatedAsMain.track.artistName, 'Alice, Bob');
      },
    );
  });
}
