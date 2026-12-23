// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ui/core/ffi/lyra_native_bridge.dart';
import 'package:ui/core/utils/unicode_normalizer.dart';
import 'package:ui/features/models/artist_governance.dart';

/// Resolves a repository-relative path whether tests run from `ui/` or repo root.
File _resolveRepoFile(String repoRelativePath) {
  final fromUi = File('../$repoRelativePath');
  if (fromUi.existsSync()) return fromUi;
  final fromRoot = File(repoRelativePath);
  if (fromRoot.existsSync()) return fromRoot;
  return fromUi;
}

/// Native C++ Core JSON fixture contract tests.
///
/// Every JSON payload below mirrors the exact wire schema emitted by:
/// - `core/src/services/artist_governance_service.cpp` (`ArtistGovernanceService::to_json`)
/// - `core/src/handlers/artist_handlers.cpp`
/// - `core/src/handlers/track_handlers.cpp` (`track_artists_to_json`)
void main() {
  group('Native C++ Core Artist Governance JSON Contract', () {
    test(
      'ArtistAlias.fromJson parses exact C++ Core artist.add_alias / list_aliases fixture as UTC',
      () {
        const rawJson = '''
      {
        "id": "a7f9c2b1-1111-4222-8333-444455556666",
        "artist_id": "11111111-2222-4333-8444-555566667777",
        "artist_name": "YOASOBI",
        "alias_name": "ヨアソビ",
        "alias_normalized": "ヨアソビ",
        "source": "manual",
        "created_at": "2026-04-01 12:34:56"
      }
      ''';
        final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
        final alias = ArtistAlias.fromJson(decoded);

        expect(alias.id, 'a7f9c2b1-1111-4222-8333-444455556666');
        expect(alias.artistId, '11111111-2222-4333-8444-555566667777');
        expect(alias.artistName, 'YOASOBI');
        expect(alias.aliasName, 'ヨアソビ');
        expect(alias.aliasNormalized, 'ヨアソビ');
        expect(alias.source, 'manual');
        expect(alias.createdAt, DateTime.utc(2026, 4, 1, 12, 34, 56));
        expect(alias.createdAt!.isUtc, isTrue);
      },
    );

    test(
      'ArtistAlias.fromJson tolerates empty and malformed created_at and preserves explicit offsets',
      () {
        final emptyTs = ArtistAlias.fromJson(const {
          'id': 'alias-1',
          'artist_id': 'art-1',
          'artist_name': 'Kenshi Yonezu',
          'alias_name': 'Hachi',
          'alias_normalized': 'hachi',
          'source': 'llm_confirmed',
          'created_at': '',
        });
        expect(emptyTs.createdAt, isNull);
        expect(emptyTs.source, 'llm_confirmed');

        final malformedTs = ArtistAlias.fromJson(const {
          'id': 'alias-2',
          'artist_id': 'art-1',
          'alias_name': 'Hachi',
          'created_at': 'not-a-timestamp',
        });
        expect(malformedTs.createdAt, isNull);

        final offsetTs = ArtistAlias.fromJson(const {
          'id': 'alias-3',
          'artist_id': 'art-1',
          'alias_name': 'Hachi',
          'created_at': '2026-04-01T20:34:56+08:00',
        });
        expect(offsetTs.createdAt, DateTime.utc(2026, 4, 1, 12, 34, 56));
        expect(offsetTs.createdAt!.isUtc, isTrue);
      },
    );

    test(
      'ArtistNameResolution.fromJson parses exact C++ Core artist.resolve_name fixture',
      () {
        const rawJson = '''
      {
        "normalized": "yoasobi",
        "matches": [
          {
            "artist_id": "11111111-2222-4333-8444-555566667777",
            "name": "YOASOBI",
            "matched_via": "canonical"
          },
          {
            "artist_id": "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee",
            "name": "Ayase & ikura",
            "matched_via": "alias",
            "alias_name": "YOASOBI"
          }
        ]
      }
      ''';
        final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
        final resolution = ArtistNameResolution.fromJson(decoded);

        expect(resolution.normalized, 'yoasobi');
        expect(resolution.isAmbiguous, isTrue);
        expect(resolution.isUnique, isFalse);
        expect(resolution.isUnmatched, isFalse);
        expect(resolution.uniqueMatch, isNull);
        expect(resolution.matches.length, 2);

        final canonical = resolution.matches[0];
        expect(canonical.artistId, '11111111-2222-4333-8444-555566667777');
        expect(canonical.name, 'YOASOBI');
        expect(canonical.matchedVia, 'canonical');
        expect(canonical.isCanonical, isTrue);
        expect(canonical.isAlias, isFalse);
        expect(canonical.aliasName, isNull);

        final aliasMatch = resolution.matches[1];
        expect(aliasMatch.artistId, 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee');
        expect(aliasMatch.name, 'Ayase & ikura');
        expect(aliasMatch.matchedVia, 'alias');
        expect(aliasMatch.isAlias, isTrue);
        expect(aliasMatch.aliasName, 'YOASOBI');
      },
    );

    test(
      'MergeArtistPreview.fromJson parses exact C++ Core artist.preview_merge fixture including optional positions',
      () {
        const rawJson = '''
      {
        "migrated_track_count": 3,
        "role_conflicts": [
          {
            "track_id": "99999999-8888-4777-8666-555555555555",
            "target_role": "featured",
            "source_artist_id": "22222222-3333-4444-8555-666666666666",
            "source_role": "main",
            "resolved_role": "main",
            "target_position": 2,
            "source_position": 0,
            "resolved_position": 0
          },
          {
            "track_id": "88888888-7777-4666-8555-444444444444",
            "target_role": "producer",
            "source_artist_id": "33333333-4444-4555-8666-777777777777",
            "source_role": "engineer",
            "resolved_role": "producer"
          }
        ],
        "merged_image_count": 2,
        "merged_tag_count": 4,
        "merged_text_count": 1,
        "aliases_to_add": ["Source Artist A", "Legacy Stage Name"]
      }
      ''';
        final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
        final preview = MergeArtistPreview.fromJson(decoded);

        expect(preview.migratedTrackCount, 3);
        expect(preview.mergedImageCount, 2);
        expect(preview.mergedTagCount, 4);
        expect(preview.mergedTextCount, 1);
        expect(preview.aliasesToAdd, ['Source Artist A', 'Legacy Stage Name']);
        expect(preview.roleConflicts.length, 2);

        final withPos = preview.roleConflicts[0];
        expect(withPos.trackId, '99999999-8888-4777-8666-555555555555');
        expect(withPos.targetRole, 'featured');
        expect(withPos.sourceArtistId, '22222222-3333-4444-8555-666666666666');
        expect(withPos.sourceRole, 'main');
        expect(withPos.resolvedRole, 'main');
        expect(withPos.targetPosition, 2);
        expect(withPos.sourcePosition, 0);
        expect(withPos.resolvedPosition, 0);
        expect(withPos.toJson(), {
          'track_id': '99999999-8888-4777-8666-555555555555',
          'target_role': 'featured',
          'source_artist_id': '22222222-3333-4444-8555-666666666666',
          'source_role': 'main',
          'resolved_role': 'main',
          'target_position': 2,
          'source_position': 0,
          'resolved_position': 0,
        });

        final withoutPos = preview.roleConflicts[1];
        expect(withoutPos.targetPosition, isNull);
        expect(withoutPos.sourcePosition, isNull);
        expect(withoutPos.resolvedPosition, isNull);
        expect(withoutPos.toJson().containsKey('target_position'), isFalse);
        expect(withoutPos.toJson().containsKey('source_position'), isFalse);
        expect(withoutPos.toJson().containsKey('resolved_position'), isFalse);
      },
    );

    test(
      'MergeArtistResult.fromJson parses exact C++ Core artist.merge fixture with List<String> aliases_added',
      () {
        const rawJson = '''
      {
        "target_artist_id": "11111111-2222-4333-8444-555566667777",
        "merged_source_artist_ids": [
          "22222222-3333-4444-8555-666666666666",
          "33333333-4444-4555-8666-777777777777"
        ],
        "migrated_track_count": 5,
        "merged_image_count": 1,
        "merged_tag_count": 2,
        "merged_text_count": 0,
        "aliases_added": ["Old Name", "Transferred Alias"]
      }
      ''';
        final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
        final result = MergeArtistResult.fromJson(decoded);

        expect(result.targetArtistId, '11111111-2222-4333-8444-555566667777');
        expect(result.mergedSourceArtistIds, [
          '22222222-3333-4444-8555-666666666666',
          '33333333-4444-4555-8666-777777777777',
        ]);
        expect(result.migratedTrackCount, 5);
        expect(result.mergedImageCount, 1);
        expect(result.mergedTagCount, 2);
        expect(result.mergedTextCount, 0);
        expect(result.aliasesAdded, isA<List<String>>());
        expect(result.aliasesAdded, ['Old Name', 'Transferred Alias']);
      },
    );

    test(
      'SplitArtistResult.fromJson parses exact C++ Core artist.split fixture with List<String> aliases_added',
      () {
        const rawJson = '''
      {
        "source_artist_id": "44444444-5555-4666-8777-888888888888",
        "source_deleted": true,
        "affected_track_count": 4,
        "target_artist_ids": [
          "55555555-6666-4777-8888-999999999999",
          "66666666-7777-4888-8999-aaaaaaaaaaaa"
        ],
        "aliases_added": ["Alice Solo", "Bob Alias"]
      }
      ''';
        final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
        final result = SplitArtistResult.fromJson(decoded);

        expect(result.sourceArtistId, '44444444-5555-4666-8777-888888888888');
        expect(result.sourceDeleted, isTrue);
        expect(result.affectedTrackCount, 4);
        expect(result.targetArtistIds, [
          '55555555-6666-4777-8888-999999999999',
          '66666666-7777-4888-8999-aaaaaaaaaaaa',
        ]);
        expect(result.aliasesAdded, isA<List<String>>());
        expect(result.aliasesAdded, ['Alice Solo', 'Bob Alias']);
      },
    );

    test(
      'TrackArtistCredit.fromJson parses exact C++ Core track.get_artists / track.set_artists fixture',
      () {
        const rawJson = '''
      {
        "track_id": "77777777-8888-4999-8aaa-bbbbbbbbbbbb",
        "artists": [
          {
            "artist_id": "11111111-2222-4333-8444-555566667777",
            "name": "Lead Artist",
            "role": "main",
            "position": 0
          },
          {
            "artist_id": "22222222-3333-4444-8555-666666666666",
            "name": "Guest Artist",
            "role": "featured",
            "position": null
          }
        ]
      }
      ''';
        final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
        final credits = (decoded['artists'] as List)
            .map(
              (e) => TrackArtistCredit.fromJson(
                Map<String, dynamic>.from(e as Map),
              ),
            )
            .toList();

        expect(credits.length, 2);
        expect(credits[0].artistId, '11111111-2222-4333-8444-555566667777');
        expect(credits[0].name, 'Lead Artist');
        expect(credits[0].role, 'main');
        expect(credits[0].position, 0);

        expect(credits[1].artistId, '22222222-3333-4444-8555-666666666666');
        expect(credits[1].name, 'Guest Artist');
        expect(credits[1].role, 'featured');
        expect(credits[1].position, isNull);
      },
    );

    test(
      'TrackArtistInput and AliasRecordInput serialize keys expected by C++ Core handlers',
      () {
        const targetByName = TrackArtistInput(
          name: '  New Artist  ',
          role: 'producer',
        );
        expect(targetByName.toJson(), {
          'name': 'New Artist',
          'role': 'producer',
        });

        const targetById = TrackArtistInput(
          artistId: 'art-1',
          role: 'featured',
          position: 2,
        );
        expect(targetById.toJson(), {
          'artist_id': 'art-1',
          'role': 'featured',
          'position': 2,
        });

        const aliasInput = AliasRecordInput(
          aliasName: '  Alias One  ',
          canonicalArtistName: '  Canonical Artist ',
          source: 'import',
        );
        expect(aliasInput.toJson(), {
          'alias_name': 'Alias One',
          'canonical_artist_name': 'Canonical Artist',
          'source': 'import',
        });
      },
    );
  });

  group('Shared Cross-Language Golden Normalization Vectors', () {
    test(
      'normalizeArtistName matches every vector in artist_governance_golden_vectors.json',
      () {
        final goldenFile = _resolveRepoFile(
          'core/tests/fixtures/artist_governance_golden_vectors.json',
        );
        expect(
          goldenFile.existsSync(),
          isTrue,
          reason: 'Shared golden contract vectors JSON must exist',
        );
        final decoded =
            jsonDecode(goldenFile.readAsStringSync()) as Map<String, dynamic>;
        final vectors = (decoded['normalize_artist_name'] as List)
            .cast<Map<String, dynamic>>();
        expect(vectors, isNotEmpty);

        for (final vector in vectors) {
          final label = vector['label'] as String;
          final input = vector['input'] as String;
          final expected = vector['expected'] as String;
          expect(
            normalizeArtistName(input),
            expected,
            reason: 'Golden vector "$label" failed',
          );
        }
      },
    );
  });

  group('Optional Native C++ Core FFI Smoke Test', () {
    final nativeLibFile = _resolveRepoFile('core/build/liblyra_core.so');
    final canRunNative = Platform.isLinux && nativeLibFile.existsSync();

    test(
      'LyraNativeBridge executes artist.add_alias, list_aliases, and resolve_name against liblyra_core.so',
      () async {
        final tempDir = Directory.systemTemp.createTempSync('lyra_ffi_smoke_');
        final bridge = LyraNativeBridge();
        try {
          await bridge.initialize(
            storageRoot: tempDir.path,
            dynamicLibraryPath: nativeLibFile.absolute.path,
            enableMockFallback: false,
          );
          expect(bridge.isMockMode, isFalse);

          final createRes = await bridge.executeCommand('CreateArtist', {
            'name': '米津玄師',
          });
          expect(createRes['code'], 201);
          final artistId = (createRes['data'] as Map)['id'] as String;
          expect(artistId, isNotEmpty);

          final addAliasRes = await bridge.executeCommand('artist.add_alias', {
            'artist_id': artistId,
            'alias_name': 'Kenshi Yonezu',
            'source': 'manual',
          });
          expect(addAliasRes['code'], 201);

          final listRes = await bridge.executeCommand('artist.list_aliases', {
            'artist_id': artistId,
          });
          expect(listRes['code'], 200);
          final aliases = ((listRes['data'] as Map)['aliases'] as List);
          expect(aliases.length, 1);
          expect((aliases.first as Map)['alias_normalized'], 'kenshi yonezu');

          final resolveRes = await bridge.executeCommand(
            'artist.resolve_name',
            {'name': '  KENSHI　YONEZU  '},
          );
          expect(resolveRes['code'], 200);
          final matches = ((resolveRes['data'] as Map)['matches'] as List);
          expect(matches.length, 1);
          expect((matches.first as Map)['artist_id'], artistId);
          expect((matches.first as Map)['matched_via'], 'alias');
        } finally {
          await bridge.dispose();
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        }
      },
      skip: canRunNative
          ? false
          : 'Native C++ library core/build/liblyra_core.so not built on this host',
    );

    test(
      'LyraNativeBridge multi-artist hydration returns single top-priority artist in Track.artistName',
      () async {
        final tempDir = Directory.systemTemp.createTempSync(
          'lyra_ffi_multi_artist_',
        );
        final bridge = LyraNativeBridge();
        try {
          await bridge.initialize(
            storageRoot: tempDir.path,
            dynamicLibraryPath: nativeLibFile.absolute.path,
            enableMockFallback: false,
          );
          expect(bridge.isMockMode, isFalse);

          final pcmHash = 'a' * 64;
          final audioRes = await bridge.executeCommand('CreateAudio', {
            'pcm_hash': pcmHash,
            'sample_rate': 44100,
            'bit_depth': 16,
          });
          expect([200, 201], contains(audioRes['code']));

          final trackRes = await bridge.executeCommand('CreateTrack', {
            'pcm_hash': pcmHash,
            'title': 'Parity Collab',
            'duration': 180000,
          });
          expect(trackRes['code'], 201);
          final trackId = (trackRes['data'] as Map)['id'] as String;

          final leadRes = await bridge.executeCommand('CreateArtist', {
            'name': 'Lead Vocal',
          });
          final guestRes = await bridge.executeCommand('CreateArtist', {
            'name': 'Guest Star',
          });
          final mixerRes = await bridge.executeCommand('CreateArtist', {
            'name': 'Mix Master',
          });
          expect(leadRes['code'], 201);
          expect(guestRes['code'], 201);
          expect(mixerRes['code'], 201);

          final setRes = await bridge.executeCommand('track.set_artists', {
            'track_id': trackId,
            'artists': [
              {
                'artist_id': (mixerRes['data'] as Map)['id'],
                'role': 'remixer',
                'position': 0,
              },
              {
                'artist_id': (guestRes['data'] as Map)['id'],
                'role': 'featured',
                'position': 1,
              },
              {
                'artist_id': (leadRes['data'] as Map)['id'],
                'role': 'main',
                'position': 2,
              },
            ],
          });
          expect(setRes['code'], 200);

          final listRes = await bridge.executeCommand('ListTracks', {
            'limit': 50,
          });
          expect(listRes['code'], 200);
          final listedItems = ((listRes['data'] as Map)['items'] as List)
              .cast<Map<String, dynamic>>();
          final listedTrack = listedItems.firstWhere((t) => t['id'] == trackId);
          expect(listedTrack['artist_name'], 'Lead Vocal');

          // library.query_tracks uses SQLite >= 3.44 aggregate ORDER BY syntax.
          final dbStats = await bridge.executeCommand('db.stats', const {});
          expect(dbStats['code'], 200);
          final sqliteVer =
              ((dbStats['data'] as Map?)?['sqlite_version'] as String?) ?? '';
          expect(sqliteVer, isNotEmpty);
          final verParts = sqliteVer
              .split('.')
              .map((s) => int.tryParse(s) ?? 0)
              .toList();
          final supportsAggOrderBy =
              verParts.length >= 2 &&
              (verParts[0] > 3 || (verParts[0] == 3 && verParts[1] >= 44));
          if (supportsAggOrderBy) {
            final queryRes = await bridge.executeCommand(
              'library.query_tracks',
              {'limit': 50},
            );
            expect(queryRes['code'], 200);
            final queryItems = ((queryRes['data'] as Map)['items'] as List)
                .cast<Map<String, dynamic>>();
            final queryItem = queryItems.firstWhere((i) => i['id'] == trackId);
            expect(queryItem['artist_name'], 'Lead Vocal');
            final queryArtists = (queryItem['artists'] as List)
                .cast<Map<String, dynamic>>();
            expect(queryArtists.map((a) => a['name']).toList(), [
              'Lead Vocal',
              'Guest Star',
              'Mix Master',
            ]);
          }

          final creditsRes = await bridge.executeCommand('track.get_artists', {
            'track_id': trackId,
          });
          expect(creditsRes['code'], 200);
          final credits = ((creditsRes['data'] as Map)['artists'] as List)
              .cast<Map<String, dynamic>>();
          expect(credits.map((a) => a['name']).toList(), [
            'Lead Vocal',
            'Guest Star',
            'Mix Master',
          ]);
        } finally {
          await bridge.dispose();
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        }
      },
      skip: canRunNative
          ? false
          : 'Native C++ library core/build/liblyra_core.so not built on this host',
    );
  });
}
