// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/features/artists/artist_cleanup_workbench.dart';
import 'package:ui/features/artists/merge_artist_dialog.dart';
import 'package:ui/features/artists/split_artist_dialog.dart';
import 'package:ui/features/models/artist.dart';
import 'package:ui/features/models/artist_governance.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/services/music_service.dart';

class _FakeCleanupMusicService
    implements MusicService, ArtistGovernanceService {
  Future<List<Artist>> Function()? onGetArtists;
  Future<List<ArtistAlias>> Function()? onListArtistAliases;
  Future<List<Track>> Function(String artistId)? onGetArtistTracks;
  Future<SplitArtistResult> Function({
    required String sourceArtistId,
    required List<TrackArtistInput> targets,
    List<AliasRecordInput>? aliasesToRecord,
    required bool deleteSourceIfEmpty,
    List<String>? trackIds,
  })?
  onSplitArtist;
  Future<MergeArtistPreview> Function({
    required String targetArtistId,
    required List<String> sourceArtistIds,
    required bool recordSourceNamesAsAliases,
    required bool preferTargetRoleOnConflict,
  })?
  onPreviewMerge;
  Future<MergeArtistResult> Function({
    required String targetArtistId,
    required List<String> sourceArtistIds,
    required bool recordSourceNamesAsAliases,
    required bool preferTargetRoleOnConflict,
  })?
  onMergeArtist;

  int getArtistsCallCount = 0;
  int listAliasesCallCount = 0;

  @override
  Future<List<Artist>> getArtists({String? query}) {
    getArtistsCallCount++;
    if (onGetArtists != null) return onGetArtists!();
    return Future<List<Artist>>.value(const <Artist>[]);
  }

  @override
  Future<List<ArtistAlias>> listArtistAliases({String? artistId}) {
    listAliasesCallCount++;
    if (onListArtistAliases != null) return onListArtistAliases!();
    return Future<List<ArtistAlias>>.value(const <ArtistAlias>[]);
  }

  @override
  Future<List<Track>> getArtistTracks(String artistId) {
    if (onGetArtistTracks != null) return onGetArtistTracks!(artistId);
    return Future<List<Track>>.value(const <Track>[]);
  }

  @override
  Future<SplitArtistResult> splitArtist({
    required String sourceArtistId,
    required List<TrackArtistInput> targets,
    List<AliasRecordInput>? aliasesToRecord,
    bool deleteSourceIfEmpty = true,
    List<String>? trackIds,
  }) {
    if (onSplitArtist != null) {
      return onSplitArtist!(
        sourceArtistId: sourceArtistId,
        targets: targets,
        aliasesToRecord: aliasesToRecord,
        deleteSourceIfEmpty: deleteSourceIfEmpty,
        trackIds: trackIds,
      );
    }
    return Future<SplitArtistResult>.value(
      SplitArtistResult(
        sourceArtistId: sourceArtistId,
        sourceDeleted: deleteSourceIfEmpty,
        affectedTrackCount: 1,
      ),
    );
  }

  @override
  Future<MergeArtistPreview> getMergeArtistPreview({
    required String targetArtistId,
    required List<String> sourceArtistIds,
    bool recordSourceNamesAsAliases = true,
    bool preferTargetRoleOnConflict = true,
  }) {
    if (onPreviewMerge != null) {
      return onPreviewMerge!(
        targetArtistId: targetArtistId,
        sourceArtistIds: sourceArtistIds,
        recordSourceNamesAsAliases: recordSourceNamesAsAliases,
        preferTargetRoleOnConflict: preferTargetRoleOnConflict,
      );
    }
    return Future<MergeArtistPreview>.value(
      const MergeArtistPreview(
        migratedTrackCount: 2,
        mergedImageCount: 0,
        mergedTagCount: 0,
        mergedTextCount: 0,
        aliasesToAdd: <String>[],
      ),
    );
  }

  @override
  Future<MergeArtistResult> mergeArtist({
    required String targetArtistId,
    required List<String> sourceArtistIds,
    bool recordSourceNamesAsAliases = true,
    bool preferTargetRoleOnConflict = true,
  }) {
    if (onMergeArtist != null) {
      return onMergeArtist!(
        targetArtistId: targetArtistId,
        sourceArtistIds: sourceArtistIds,
        recordSourceNamesAsAliases: recordSourceNamesAsAliases,
        preferTargetRoleOnConflict: preferTargetRoleOnConflict,
      );
    }
    return Future<MergeArtistResult>.value(
      MergeArtistResult(
        targetArtistId: targetArtistId,
        mergedSourceArtistIds: sourceArtistIds,
        migratedTrackCount: 2,
      ),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _wrapWorkbench(
  Widget child, {
  ThemeMode themeMode = ThemeMode.dark,
  double textScaleFactor = 1.0,
  ValueNotifier<ThemeMode>? themeModeNotifier,
}) {
  final isDark = themeMode == ThemeMode.dark;
  final effectiveNotifier =
      themeModeNotifier ?? ValueNotifier<ThemeMode>(themeMode);
  if (themeModeNotifier == null) {
    addTearDown(effectiveNotifier.dispose);
  }
  final tokens = isDark ? LyraThemeTokens.dark() : LyraThemeTokens.light();
  final shadTheme = ShadThemeData(
    brightness: isDark ? Brightness.dark : Brightness.light,
    colorScheme: isDark
        ? const ShadSlateColorScheme.dark()
        : const ShadSlateColorScheme.light(),
  );

  return ShadApp(
    themeMode: themeMode,
    theme: shadTheme,
    darkTheme: shadTheme,
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScaleFactor)),
        child: LyraDesignSystemScope(
          factory: const ShadcnFactory(),
          tokens: tokens,
          themeModeNotifier: effectiveNotifier,
          child: Scaffold(body: Center(child: child)),
        ),
      ),
    ),
  );
}

void main() {
  group('ArtistCleanupScanner', () {
    test('detects compound artist without alias short-circuiting', () {
      const artists = <Artist>[
        Artist(id: 'a1', name: 'Alice; Bob'),
        Artist(id: 'a2', name: 'Alice'),
      ];

      final candidates = ArtistCleanupScanner.scan(artists);

      final compound = candidates
          .where((c) => c.kind == ArtistCleanupIssueKind.compoundArtist)
          .toList();
      expect(compound, hasLength(1));
      expect(compound.first.artists.first.id, 'a1');
      expect(compound.first.reasonSummary, 'Contains ";" separator');
    });

    test(
      'surfaces artist_bracket_noise accurately without mislabeling delimiters',
      () {
        const artists = <Artist>[
          Artist(id: 'a1', name: 'Ayane (CV: Sakura Ayane)'),
        ];

        final candidates = ArtistCleanupScanner.scan(artists);
        final compound = candidates
            .where((c) => c.kind == ArtistCleanupIssueKind.compoundArtist)
            .toList();
        expect(compound, hasLength(1));
        expect(compound.first.reasonSummary, contains('bracketed'));
        expect(compound.first.reasonSummary, isNot(contains('delimiters')));
      },
    );

    test(
      'skips blank and Unicode-whitespace-only Artist.name without Unknown Artist collision',
      () {
        const artists = <Artist>[
          Artist(id: 'empty1', name: ''),
          Artist(id: 'empty2', name: ''),
          Artist(id: 'empty3', name: '\u3000\uFEFF '),
          Artist(id: 'valid', name: 'Valid Artist'),
        ];

        final candidates = ArtistCleanupScanner.scan(artists);
        expect(candidates, isEmpty);
      },
    );

    test(
      'evaluates Levenshtein and length guard on Unicode runes, not UTF-16 code units',
      () {
        const artists = <Artist>[
          // Two 2-rune emoji names (4 UTF-16 code units each) must be skipped by < 3 rune guard.
          Artist(id: 'e1', name: '\u{1F3B5}\u{1F3B6}'),
          Artist(id: 'e2', name: '\u{1F3B5}\u{1F3B7}'),
          // Two 4-rune CJK Extension B names sharing high surrogates, differing by 1 rune:
          // True rune similarity = 1 - 1/4 = 0.75 < 0.85 (UTF-16 code-unit similarity was 0.875).
          Artist(id: 'c1', name: '\u{20000}\u{20001}\u{20002}\u{20003}'),
          Artist(id: 'c2', name: '\u{20000}\u{20001}\u{20002}\u{20004}'),
        ];

        final candidates = ArtistCleanupScanner.scan(
          artists,
          duplicateSimilarityThreshold: 0.85,
        );
        expect(candidates, isEmpty);
      },
    );

    test(
      'does not falsely prune IEEE-754 boundary pairs at threshold 0.8 and 0.9',
      () {
        final pairsAt08 = ArtistCleanupScanner.scan(const <Artist>[
          Artist(id: 'a1', name: 'abcd'),
          Artist(id: 'a2', name: 'abcde'),
        ], duplicateSimilarityThreshold: 0.8);
        expect(
          pairsAt08.where(
            (c) => c.kind == ArtistCleanupIssueKind.nearDuplicate,
          ),
          hasLength(1),
        );

        final pairsAt09 = ArtistCleanupScanner.scan(const <Artist>[
          Artist(id: 'b1', name: 'abcdefghi'),
          Artist(id: 'b2', name: 'abcdefghij'),
        ], duplicateSimilarityThreshold: 0.9);
        expect(
          pairsAt09.where(
            (c) => c.kind == ArtistCleanupIssueKind.nearDuplicate,
          ),
          hasLength(1),
        );
      },
    );

    test('validates duplicateSimilarityThreshold bounds and NaN', () {
      const artists = <Artist>[
        Artist(id: 'a1', name: 'Alpha'),
        Artist(id: 'a2', name: 'Alpha2'),
      ];

      expect(
        () => ArtistCleanupScanner.scan(
          artists,
          duplicateSimilarityThreshold: double.nan,
        ),
        throwsArgumentError,
      );
      expect(
        () => ArtistCleanupScanner.scan(
          artists,
          duplicateSimilarityThreshold: -0.1,
        ),
        throwsArgumentError,
      );
      expect(
        () => ArtistCleanupScanner.scan(
          artists,
          duplicateSimilarityThreshold: 1.1,
        ),
        throwsArgumentError,
      );
      expect(
        () => ArtistCleanupScanner.scan(
          artists,
          duplicateSimilarityThreshold: double.infinity,
        ),
        throwsArgumentError,
      );
      expect(
        () => ArtistCleanupScanner.scan(
          artists,
          duplicateSimilarityThreshold: double.negativeInfinity,
        ),
        throwsArgumentError,
      );
    });

    test(
      'does not falsely match < 3 rune punctuation-stripped variants as near-duplicates',
      () {
        final candidates = ArtistCleanupScanner.scan(const <Artist>[
          Artist(id: 's1', name: 'A.'),
          Artist(id: 's2', name: 'A'),
          Artist(id: 's3', name: 'X-Y'),
          Artist(id: 's4', name: 'X/Y'),
        ]);
        expect(
          candidates.where(
            (c) => c.kind == ArtistCleanupIssueKind.nearDuplicate,
          ),
          isEmpty,
        );
      },
    );

    test(
      'matches fullwidth/CJK punctuation variants as 100% near-duplicates',
      () {
        final candidates = ArtistCleanupScanner.scan(const <Artist>[
          Artist(id: 'a1', name: 'A\uFF0DLin'),
          Artist(id: 'a2', name: 'A-Lin'),
        ]);

        final dups = candidates
            .where((c) => c.kind == ArtistCleanupIssueKind.nearDuplicate)
            .toList();
        expect(dups, hasLength(1));
        expect(dups.first.similarityScore, 1.0);
      },
    );

    test(
      'produces canonical order-independent collision-free pair IDs and skips duplicate IDs',
      () {
        final forward = ArtistCleanupScanner.scan(const <Artist>[
          Artist(id: 'b', name: 'Radiohead'),
          Artist(id: 'a', name: 'Radio Head'),
          Artist(id: 'a', name: 'Radio Head'),
        ]);
        final reversed = ArtistCleanupScanner.scan(const <Artist>[
          Artist(id: 'a', name: 'Radio Head'),
          Artist(id: 'b', name: 'Radiohead'),
        ]);

        final forwardDup = forward
            .where((c) => c.kind == ArtistCleanupIssueKind.nearDuplicate)
            .toList();
        final reversedDup = reversed
            .where((c) => c.kind == ArtistCleanupIssueKind.nearDuplicate)
            .toList();
        expect(forwardDup, hasLength(1));
        expect(reversedDup, hasLength(1));
        expect(forwardDup.first.id, reversedDup.first.id);

        // Colon-bearing IDs must not collide.
        final pair1 = ArtistCleanupScanner.scan(const <Artist>[
          Artist(id: 'a:b', name: 'Radiohead'),
          Artist(id: 'c', name: 'Radio Head'),
        ]).single;
        final pair2 = ArtistCleanupScanner.scan(const <Artist>[
          Artist(id: 'a', name: 'Radiohead'),
          Artist(id: 'b:c', name: 'Radio Head'),
        ]).single;
        expect(pair1.id, isNot(pair2.id));
        expect(
          forwardDup.first.artists.map((a) => a.id).toList(),
          reversedDup.first.artists.map((a) => a.id).toList(),
        );
      },
    );

    test(
      'skips empty/whitespace-only artist IDs and canonicalizes padded IDs',
      () {
        const artists = <Artist>[
          Artist(id: '', name: 'Alice; Bob'),
          Artist(id: '   ', name: 'Alice; Bob'),
          Artist(id: '  a1  ', name: 'Radiohead'),
          Artist(id: 'a2', name: 'Radio Head'),
        ];
        final results = ArtistCleanupScanner.scan(artists);
        expect(
          results.where((c) => c.kind == ArtistCleanupIssueKind.compoundArtist),
          isEmpty,
        );
        final dups = results
            .where((c) => c.kind == ArtistCleanupIssueKind.nearDuplicate)
            .toList();
        expect(dups, hasLength(1));
        expect(dups.single.id, 'dup:2:a1:2:a2');
      },
    );

    test(
      'describes feat, conservative delimiter, duplicate token, and youtube noise reasons',
      () {
        final candidates = ArtistCleanupScanner.scan(const <Artist>[
          Artist(id: 'f1', name: 'Alice feat. Bob'),
          Artist(id: 'd1', name: 'Alice & Bob'),
          Artist(id: 'r1', name: 'Alice; Alice'),
          Artist(id: 'y1', name: 'Alice - Topic'),
        ]);
        final byId = <String, ArtistCleanupCandidate>{
          for (final c in candidates) c.id: c,
        };
        expect(byId['compound:f1']?.reasonSummary, contains('featured credit'));
        expect(
          byId['compound:d1']?.reasonSummary,
          contains('compound delimiters'),
        );
        expect(
          byId['compound:r1']?.reasonSummary,
          contains('Duplicate repeated artist token'),
        );
        expect(
          byId['compound:y1']?.reasonSummary,
          contains('Streaming/YouTube suffix noise'),
        );
      },
    );

    test(
      'bounded Levenshtein early-exit matches exact threshold and rejects just-below pairs',
      () {
        // Length 10, distance 1 -> 0.90 >= 0.90 (match); distance 2 -> 0.80 < 0.90 (early-exit reject).
        final candidates = ArtistCleanupScanner.scan(const <Artist>[
          Artist(id: 'a1', name: 'abcdefghij'),
          Artist(id: 'a2', name: 'abcdefghix'),
          Artist(id: 'a3', name: 'abcdefghxy'),
        ], duplicateSimilarityThreshold: 0.9);
        final dupIds = candidates
            .where((c) => c.kind == ArtistCleanupIssueKind.nearDuplicate)
            .map((c) => c.id)
            .toList();
        expect(dupIds, contains('dup:2:a1:2:a2'));
        expect(dupIds, isNot(contains('dup:2:a1:2:a3')));
      },
    );

    test(
      'describes CJK and fullwidth conservative delimiters accurately without ASCII-only hint',
      () {
        final candidates = ArtistCleanupScanner.scan(const <Artist>[
          Artist(id: 'fw1', name: 'Alice；Bob'),
          Artist(id: 'cjk1', name: 'Alice、Bob'),
        ]);
        final byId = <String, ArtistCleanupCandidate>{
          for (final c in candidates) c.id: c,
        };
        expect(
          byId['compound:fw1']?.reasonSummary,
          contains('compound delimiters'),
        );
        expect(byId['compound:fw1']?.reasonSummary, contains('、'));
        expect(
          byId['compound:cjk1']?.reasonSummary,
          contains('compound delimiters'),
        );
        expect(byId['compound:cjk1']?.reasonSummary, contains('、'));
      },
    );

    test(
      'handles duplicateSimilarityThreshold boundaries 0.0 and 1.0 and preserves stripped-punctuation matches across wide length gaps',
      () {
        // Stripped match "abc" (3 runes) even though raw rune lengths are 9 vs 5.
        final defaultScan = ArtistCleanupScanner.scan(const <Artist>[
          Artist(id: 'p1', name: 'A - B - C'),
          Artist(id: 'p2', name: 'A-B-C'),
          Artist(id: 'p3', name: 'Completely Different Performer'),
        ]);
        final defaultDups = defaultScan
            .where((c) => c.kind == ArtistCleanupIssueKind.nearDuplicate)
            .toList();
        expect(defaultDups, hasLength(1));
        expect(defaultDups.single.id, 'dup:2:p1:2:p2');
        expect(defaultDups.single.similarityScore, 1.0);

        // Threshold 1.0 only matches 100% identical/stripped pairs.
        final exactScan = ArtistCleanupScanner.scan(const <Artist>[
          Artist(id: 'e1', name: 'Radiohead'),
          Artist(id: 'e2', name: 'Radio Head'),
          Artist(id: 'e3', name: 'Radiohed'),
        ], duplicateSimilarityThreshold: 1.0);
        final exactDupIds = exactScan
            .where((c) => c.kind == ArtistCleanupIssueKind.nearDuplicate)
            .map((c) => c.id)
            .toList();
        expect(exactDupIds, <String>['dup:2:e1:2:e2']);

        // Threshold 0.0 matches every >= 3 rune pair without throwing or pruning.
        final zeroScan = ArtistCleanupScanner.scan(const <Artist>[
          Artist(id: 'z1', name: 'Alpha'),
          Artist(id: 'z2', name: 'Omega'),
        ], duplicateSimilarityThreshold: 0.0);
        expect(
          zeroScan.where((c) => c.kind == ArtistCleanupIssueKind.nearDuplicate),
          hasLength(1),
        );
      },
    );

    test(
      'matches ASCII semicolon and colon variants with fullwidth counterparts as 100% near-duplicates',
      () {
        final colonPair = ArtistCleanupScanner.scan(const <Artist>[
          Artist(id: 'c1', name: 'AB：CD'),
          Artist(id: 'c2', name: 'AB:CD'),
        ]);
        final colonDups = colonPair
            .where((c) => c.kind == ArtistCleanupIssueKind.nearDuplicate)
            .toList();
        expect(colonDups, hasLength(1));
        expect(colonDups.single.similarityScore, 1.0);

        final multiColonPair = ArtistCleanupScanner.scan(const <Artist>[
          Artist(id: 'm1', name: 'A:B:C'),
          Artist(id: 'm2', name: 'A：B：C'),
        ]);
        final multiColonDups = multiColonPair
            .where((c) => c.kind == ArtistCleanupIssueKind.nearDuplicate)
            .toList();
        expect(multiColonDups, hasLength(1));
        expect(multiColonDups.single.similarityScore, 1.0);

        final semiPair = ArtistCleanupScanner.scan(const <Artist>[
          Artist(id: 's1', name: 'Alice；Bob'),
          Artist(id: 's2', name: 'Alice;Bob'),
        ]);
        final semiDups = semiPair
            .where((c) => c.kind == ArtistCleanupIssueKind.nearDuplicate)
            .toList();
        expect(semiDups, hasLength(1));
        expect(semiDups.single.similarityScore, 1.0);
      },
    );

    test(
      'avoids quadratic blowup in strippedBuckets via star-topology pairing and enforces maxNearDuplicateCandidates',
      () {
        final manySame = <Artist>[
          for (var i = 0; i < 60; i++)
            Artist(
              id: 'dup_${i.toString().padLeft(3, '0')}',
              name: 'Radio Head',
            ),
        ];
        final results = ArtistCleanupScanner.scan(manySame);
        final dups = results
            .where((c) => c.kind == ArtistCleanupIssueKind.nearDuplicate)
            .toList();
        // Star topology against canonical anchor emits N - 1 = 59 pairs, not N*(N-1)/2 = 1770.
        expect(dups, hasLength(59));
        expect(dups.every((c) => c.artists.first.id == 'dup_000'), isTrue);

        final capped = ArtistCleanupScanner.scan(
          manySame,
          maxNearDuplicateCandidates: 10,
        );
        expect(
          capped.where((c) => c.kind == ArtistCleanupIssueKind.nearDuplicate),
          hasLength(10),
        );

        expect(
          () => ArtistCleanupScanner.scan(
            manySame,
            maxNearDuplicateCandidates: -1,
          ),
          throwsArgumentError,
        );
      },
    );

    test(
      'handles NUL/BOM-only names, padded duplicate IDs first-seen-wins, combined reasons, and empty/single catalogs',
      () {
        expect(ArtistCleanupScanner.scan(const <Artist>[]), isEmpty);
        expect(
          ArtistCleanupScanner.scan(const <Artist>[
            Artist(id: 'solo', name: 'Radiohead'),
          ]),
          isEmpty,
        );
        expect(
          ArtistCleanupScanner.scan(const <Artist>[
            Artist(id: 'n1', name: '\u0000'),
            Artist(id: 'n2', name: '\uFEFF\u0000'),
          ]),
          isEmpty,
        );

        final paddedDupId = ArtistCleanupScanner.scan(const <Artist>[
          Artist(id: ' a1 ', name: 'Alice; Bob'),
          Artist(id: 'a1', name: 'Clean Name'),
        ]);
        expect(paddedDupId, hasLength(1));
        expect(paddedDupId.single.id, 'compound:a1');
        expect(paddedDupId.single.artists.single.name, 'Alice; Bob');

        final combined = ArtistCleanupScanner.scan(const <Artist>[
          Artist(id: 'x1', name: 'Alice; Bob feat. Carol (CV: Dave) - Topic'),
        ]);
        final comp = combined
            .where((c) => c.kind == ArtistCleanupIssueKind.compoundArtist)
            .single;
        expect(comp.reasonSummary, contains(' · '));
        expect(comp.reasonSummary, contains('separator'));
        expect(comp.reasonSummary, contains('featured credit'));
        expect(comp.reasonSummary, contains('bracketed'));
        expect(comp.reasonSummary, contains('YouTube'));
      },
    );

    test(
      'supports maxNearDuplicateCandidates == 0 and produces deterministic order-independent truncation across pass 2a and pass 2b',
      () {
        // maxNearDuplicateCandidates: 0 still returns compound candidates and 0 near-duplicates.
        final zeroCap = ArtistCleanupScanner.scan(const <Artist>[
          Artist(id: 'c1', name: 'Alice; Bob'),
          Artist(id: 'd1', name: 'Radiohead'),
          Artist(id: 'd2', name: 'Radio Head'),
        ], maxNearDuplicateCandidates: 0);
        expect(
          zeroCap.where((c) => c.kind == ArtistCleanupIssueKind.compoundArtist),
          hasLength(1),
        );
        expect(
          zeroCap.where((c) => c.kind == ArtistCleanupIssueKind.nearDuplicate),
          isEmpty,
        );

        // Pass 2a (strippedBuckets) truncation must be independent of input order.
        const multiBucketForward = <Artist>[
          Artist(id: 'z1', name: 'Zebra-Band'),
          Artist(id: 'z2', name: 'Zebra Band'),
          Artist(id: 'a1', name: 'Alpha-Band'),
          Artist(id: 'a2', name: 'Alpha Band'),
        ];
        final multiBucketReversed = multiBucketForward.reversed.toList();
        final cap2aFwd = ArtistCleanupScanner.scan(
          multiBucketForward,
          maxNearDuplicateCandidates: 1,
        );
        final cap2aRev = ArtistCleanupScanner.scan(
          multiBucketReversed,
          maxNearDuplicateCandidates: 1,
        );
        expect(cap2aFwd.map((c) => c.id).toList(), <String>['dup:2:a1:2:a2']);
        expect(
          cap2aRev.map((c) => c.id).toList(),
          cap2aFwd.map((c) => c.id).toList(),
        );

        // Pass 2b (equal-length Levenshtein pairs) truncation must be independent of input order.
        const equalLenForward = <Artist>[
          Artist(id: 'm1', name: 'Melodies'),
          Artist(id: 'm2', name: 'Melodiez'),
          Artist(id: 'b1', name: 'Balladry'),
          Artist(id: 'b2', name: 'Balladri'),
        ];
        final equalLenReversed = equalLenForward.reversed.toList();
        final cap2bFwd = ArtistCleanupScanner.scan(
          equalLenForward,
          maxNearDuplicateCandidates: 1,
        );
        final cap2bRev = ArtistCleanupScanner.scan(
          equalLenReversed,
          maxNearDuplicateCandidates: 1,
        );
        expect(cap2bFwd.map((c) => c.id).toList(), <String>['dup:2:b1:2:b2']);
        expect(
          cap2bRev.map((c) => c.id).toList(),
          cap2bFwd.map((c) => c.id).toList(),
        );
      },
    );
  });

  group('ArtistCleanupWorkbench', () {
    testWidgets('supports filter chips with selected Semantics and dismiss', (
      tester,
    ) async {
      final service = _FakeCleanupMusicService();
      const artists = <Artist>[
        Artist(id: 'c1', name: 'Alice; Bob'),
        Artist(id: 'd1', name: 'Radiohead'),
        Artist(id: 'd2', name: 'Radio Head'),
      ];

      await tester.pumpWidget(
        _wrapWorkbench(
          ArtistCleanupWorkbench(
            artists: artists,
            musicService: service,
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('All (2)'), findsOneWidget);
      expect(find.text('Compound (1)'), findsOneWidget);
      expect(find.text('Near Duplicates (1)'), findsOneWidget);

      // Verify selected semantics on active filter chip.
      final allSemantics = tester.getSemantics(
        find.byKey(const Key('cleanup_filter_all')),
      );
      expect(allSemantics.flagsCollection.isSelected, Tristate.isTrue);

      // Switch to Compound filter.
      await tester.tap(find.byKey(const Key('cleanup_filter_compound')).first);
      await tester.pumpAndSettle();
      expect(find.text('Alice; Bob'), findsOneWidget);
      expect(find.textContaining('Radiohead'), findsNothing);

      // Dismiss compound candidate -> filtered empty message.
      await tester.tap(
        find.byKey(const Key('cleanup_dismiss_compound:c1')).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('No candidates in this filter.'), findsOneWidget);
      expect(find.text('All (1)'), findsOneWidget);
      expect(find.text('Compound (0)'), findsOneWidget);
    });

    testWidgets(
      'Retry after getArtists failure does not re-invoke onLibraryMutated and hides (0) counts on error',
      (tester) async {
        final service = _FakeCleanupMusicService();
        var mutatedCount = 0;
        var failGetArtists = true;
        service.onGetArtists = () async {
          if (failGetArtists) {
            throw StateError('db locked');
          }
          return const <Artist>[Artist(id: 'clean', name: 'Alice')];
        };
        service.onGetArtistTracks = (_) async => const <Track>[];

        await tester.pumpWidget(
          _wrapWorkbench(
            ArtistCleanupWorkbench(
              artists: const <Artist>[Artist(id: 'c1', name: 'Alice; Bob')],
              musicService: service,
              onLibraryMutated: () {
                mutatedCount++;
              },
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open Split dialog and submit.
        await tester.tap(
          find.byKey(const Key('cleanup_action_compound:c1')).first,
        );
        await tester.pumpAndSettle();
        final reportedErrors = <FlutterErrorDetails>[];
        final previousOnError = FlutterError.onError;
        FlutterError.onError = reportedErrors.add;
        try {
          await tester.tap(
            find.byKey(const Key('split_artist_submit_btn')).first,
          );
          await tester.pumpAndSettle();
        } finally {
          FlutterError.onError = previousOnError;
        }

        expect(mutatedCount, 1);
        expect(
          reportedErrors.any(
            (e) => e.exceptionAsString().contains('db locked'),
          ),
          isTrue,
        );
        final errorBannerFinder = find.byKey(
          const Key('artist_cleanup_refresh_error'),
        );
        expect(errorBannerFinder, findsOneWidget);
        expect(
          tester.getSemantics(errorBannerFinder).flagsCollection.isLiveRegion,
          isTrue,
        );
        // Filter chips must not falsely display (0) while in error state.
        expect(find.text('All (0)'), findsNothing);
        expect(find.text('All'), findsOneWidget);

        // Retry reload: should succeed without re-calling onLibraryMutated.
        failGetArtists = false;
        await tester.tap(
          find.byKey(const Key('artist_cleanup_retry_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(mutatedCount, 1);
        expect(
          find.byKey(const Key('artist_cleanup_refresh_error')),
          findsNothing,
        );
        expect(
          find.text('No compound artists or near-duplicates detected.'),
          findsOneWidget,
        );
      },
    );

    testWidgets('didUpdateWidget does not cancel in-flight post-mutation reload', (
      tester,
    ) async {
      final service = _FakeCleanupMusicService();
      final getArtistsCompleter = Completer<List<Artist>>();
      service.onGetArtists = () => getArtistsCompleter.future;
      service.onGetArtistTracks = (_) async => const <Track>[];

      final artistsNotifier = ValueNotifier<List<Artist>>(const <Artist>[
        Artist(id: 'c1', name: 'Alice; Bob'),
      ]);
      addTearDown(artistsNotifier.dispose);

      await tester.pumpWidget(
        _wrapWorkbench(
          ValueListenableBuilder<List<Artist>>(
            valueListenable: artistsNotifier,
            builder: (context, artists, _) => ArtistCleanupWorkbench(
              artists: artists,
              musicService: service,
              onLibraryMutated: () {
                // Simulate parent rebuilding with an intermediate/stale artist list
                // while the workbench's authoritative getArtists() reload is pending.
                artistsNotifier.value = const <Artist>[
                  Artist(id: 'c1', name: 'Alice; Bob'),
                  Artist(id: 'stale', name: 'Stale; Entry'),
                ];
              },
              onClose: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Split dialog and submit.
      await tester.tap(
        find.byKey(const Key('cleanup_action_compound:c1')).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('split_artist_submit_btn')).first);
      await tester.pump();
      await tester.pump();

      // Complete authoritative getArtists() reload with clean catalog.
      getArtistsCompleter.complete(const <Artist>[
        Artist(id: 'a1', name: 'Alice'),
        Artist(id: 'a2', name: 'Bob'),
      ]);
      await tester.pumpAndSettle();

      // Authoritative reload must win over the stale intermediate parent rebuild.
      expect(find.text('Stale; Entry'), findsNothing);
      expect(
        find.text('No compound artists or near-duplicates detected.'),
        findsOneWidget,
      );
    });

    testWidgets(
      'reports onLibraryMutated and listArtistAliases failures via FlutterError.reportError',
      (tester) async {
        final service = _FakeCleanupMusicService();
        service.onGetArtists = () async => const <Artist>[
          Artist(id: 'a1', name: 'Alice'),
        ];
        service.onListArtistAliases = () async =>
            throw StateError('alias db error');
        service.onGetArtistTracks = (_) async => const <Track>[];

        final reportedErrors = <FlutterErrorDetails>[];

        await tester.pumpWidget(
          _wrapWorkbench(
            ArtistCleanupWorkbench(
              artists: const <Artist>[Artist(id: 'c1', name: 'Alice; Bob')],
              musicService: service,
              onLibraryMutated: () async =>
                  throw StateError('parent reload error'),
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('cleanup_action_compound:c1')).first,
        );
        await tester.pumpAndSettle();
        final previousOnError = FlutterError.onError;
        FlutterError.onError = reportedErrors.add;
        try {
          await tester.tap(
            find.byKey(const Key('split_artist_submit_btn')).first,
          );
          await tester.pumpAndSettle();
        } finally {
          FlutterError.onError = previousOnError;
        }

        expect(reportedErrors.length, greaterThanOrEqualTo(2));
        expect(
          find.byKey(const Key('artist_cleanup_alias_warning')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'does not permanently hide compound artist when split keeps source artist',
      (tester) async {
        final service = _FakeCleanupMusicService();
        service.onGetArtistTracks = (_) async => const <Track>[];
        service.onSplitArtist =
            ({
              required sourceArtistId,
              required targets,
              aliasesToRecord,
              required deleteSourceIfEmpty,
              trackIds,
            }) async {
              return SplitArtistResult(
                sourceArtistId: sourceArtistId,
                sourceDeleted: false,
                affectedTrackCount: 0,
              );
            };
        // Backend still returns the compound artist because source was not deleted.
        service.onGetArtists = () async => const <Artist>[
          Artist(id: 'c1', name: 'Alice; Bob'),
        ];

        await tester.pumpWidget(
          _wrapWorkbench(
            ArtistCleanupWorkbench(
              artists: const <Artist>[Artist(id: 'c1', name: 'Alice; Bob')],
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('cleanup_action_compound:c1')).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        // Since the source artist still exists as a compound name, it remains visible.
        expect(
          find.byKey(const Key('cleanup_candidate_compound:c1')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'renders without overflow on 320px viewport at 2.0x text scale in light theme',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final service = _FakeCleanupMusicService();
        await tester.pumpWidget(
          _wrapWorkbench(
            ArtistCleanupWorkbench(
              artists: const <Artist>[
                Artist(
                  id: 'c1',
                  name: 'Very Long Compound Artist Name; Another Artist Name',
                ),
                Artist(id: 'd1', name: 'Radiohead'),
                Artist(id: 'd2', name: 'Radio Head'),
              ],
              musicService: service,
              onClose: () {},
            ),
            themeMode: ThemeMode.light,
            textScaleFactor: 2.0,
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(ArtistCleanupWorkbench), findsOneWidget);
        expect(
          tester
              .getSize(find.byKey(const Key('artist_cleanup_close_btn')).first)
              .height,
          greaterThan(36.0),
        );
        expect(
          tester
              .getSize(find.byKey(const Key('cleanup_filter_all')).first)
              .height,
          greaterThan(36.0),
        );
        expect(
          tester
              .getSize(
                find.byKey(const Key('cleanup_action_compound:c1')).first,
              )
              .height,
          greaterThan(36.0),
        );
      },
    );

    testWidgets(
      'clears dismissed candidate IDs when musicService instance changes',
      (tester) async {
        final serviceA = _FakeCleanupMusicService();
        final serviceB = _FakeCleanupMusicService();
        const artists = <Artist>[Artist(id: 'c1', name: 'Alice; Bob')];

        await tester.pumpWidget(
          _wrapWorkbench(
            ArtistCleanupWorkbench(
              artists: artists,
              musicService: serviceA,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('cleanup_candidate_compound:c1')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('cleanup_dismiss_compound:c1')).first,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('cleanup_candidate_compound:c1')),
          findsNothing,
        );

        // Swap to a new MusicService instance with the same artist ID.
        await tester.pumpWidget(
          _wrapWorkbench(
            ArtistCleanupWorkbench(
              artists: artists,
              musicService: serviceB,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('cleanup_candidate_compound:c1')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'barrier tap cannot dismiss SplitArtistDialog mid-submit and drop onLibraryMutated',
      (tester) async {
        final service = _FakeCleanupMusicService();
        final splitCompleter = Completer<SplitArtistResult>();
        service.onGetArtistTracks = (_) async => const <Track>[];
        service.onSplitArtist =
            ({
              required sourceArtistId,
              required targets,
              aliasesToRecord,
              required deleteSourceIfEmpty,
              trackIds,
            }) => splitCompleter.future;
        service.onGetArtists = () async => const <Artist>[
          Artist(id: 'a1', name: 'Alice'),
        ];

        var mutatedCount = 0;
        await tester.pumpWidget(
          _wrapWorkbench(
            ArtistCleanupWorkbench(
              artists: const <Artist>[Artist(id: 'c1', name: 'Alice; Bob')],
              musicService: service,
              onLibraryMutated: () => mutatedCount++,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('cleanup_action_compound:c1')).first,
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pump();

        // Tap outside the dialog barrier while split is in flight and pump
        // past any route transition duration.
        await tester.tapAt(const Offset(4, 4));
        await tester.pump(const Duration(milliseconds: 400));

        splitCompleter.complete(
          const SplitArtistResult(
            sourceArtistId: 'c1',
            sourceDeleted: true,
            affectedTrackCount: 1,
          ),
        );
        await tester.pumpAndSettle();

        expect(mutatedCount, 1);
      },
    );

    testWidgets(
      'launches MergeArtistDialog, reloads catalog and aliases after merge, and honors override callbacks',
      (tester) async {
        final service = _FakeCleanupMusicService();
        service.onGetArtists = () async => const <Artist>[
          Artist(id: 'd1', name: 'Radiohead Canonical'),
        ];
        service.onListArtistAliases = () async => const <ArtistAlias>[
          ArtistAlias(
            id: 'al1',
            artistId: 'd1',
            artistName: 'Old Name',
            aliasName: 'Radio Head',
            aliasNormalized: 'radio head',
          ),
        ];

        var mutatedCount = 0;
        await tester.pumpWidget(
          _wrapWorkbench(
            ArtistCleanupWorkbench(
              artists: const <Artist>[
                Artist(id: 'd1', name: 'Radiohead'),
                Artist(id: 'd2', name: 'Radio Head'),
              ],
              musicService: service,
              onLibraryMutated: () => mutatedCount++,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        final mergeActionBtn = find
            .byKey(const Key('cleanup_action_dup:2:d1:2:d2'))
            .first;
        // Rapid double-tap must only open one MergeArtistDialog.
        await tester.tap(mergeActionBtn);
        await tester.tap(mergeActionBtn, warnIfMissed: false);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('merge_artist_submit_btn')).first,
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('merge_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(mutatedCount, 1);
        expect(service.getArtistsCallCount, 1);
        expect(service.listAliasesCallCount, 1);
        expect(
          find.text('No compound artists or near-duplicates detected.'),
          findsOneWidget,
        );

        // Verify override callbacks bypass built-in dialogs.
        Artist? splitTarget;
        List<Artist>? mergeTargets;
        await tester.pumpWidget(
          _wrapWorkbench(
            ArtistCleanupWorkbench(
              artists: const <Artist>[
                Artist(id: 'c1', name: 'Alice; Bob'),
                Artist(id: 'd1', name: 'Radiohead'),
                Artist(id: 'd2', name: 'Radio Head'),
              ],
              musicService: service,
              onRequestSplit: (artist) => splitTarget = artist,
              onRequestMerge: (pair) => mergeTargets = pair,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('cleanup_action_compound:c1')).first,
        );
        await tester.tap(
          find.byKey(const Key('cleanup_action_dup:2:d1:2:d2')).first,
        );
        await tester.pumpAndSettle();

        expect(splitTarget?.id, 'c1');
        expect(mergeTargets?.map((a) => a.id).toList(), <String>['d1', 'd2']);
        expect(find.byType(SplitArtistDialog), findsNothing);
        expect(find.byType(MergeArtistDialog), findsNothing);
      },
    );

    testWidgets(
      'offloads >150 artist catalog to compute isolate and renders results cleanly',
      (tester) async {
        final service = _FakeCleanupMusicService();
        final largeCatalog = <Artist>[
          const Artist(id: 'compound_1', name: 'Alice; Bob'),
          for (var i = 0; i < ArtistCleanupScanner.asyncScanThreshold + 5; i++)
            Artist(id: 'artist_$i', name: 'Unique Performer Number $i'),
        ];

        await tester.pumpWidget(
          _wrapWorkbench(
            ArtistCleanupWorkbench(
              artists: largeCatalog,
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        // Immediately shows scanning indicator while compute() runs.
        expect(
          find.byKey(const Key('artist_cleanup_scanning_indicator')),
          findsOneWidget,
        );
        // Allow real background isolate spawned by compute() to complete.
        for (var i = 0; i < 40; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump();
          if (find
              .byKey(const Key('artist_cleanup_scanning_indicator'))
              .evaluate()
              .isEmpty) {
            break;
          }
        }
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('artist_cleanup_scanning_indicator')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('cleanup_candidate_compound:compound_1')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'renders >50 cleanup candidates cleanly with virtualized ListView (shrinkWrap: false)',
      (tester) async {
        final service = _FakeCleanupMusicService();
        final manyCompounds = <Artist>[
          for (var i = 0; i < 60; i++)
            Artist(id: 'comp_$i', name: 'ArtistA$i; ArtistB$i'),
        ];

        await tester.pumpWidget(
          _wrapWorkbench(
            ArtistCleanupWorkbench(
              artists: manyCompounds,
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Compound (60)'), findsOneWidget);
        final listFinder = find.byKey(const Key('artist_cleanup_list'));
        expect(listFinder, findsOneWidget);
        expect(tester.widget<ScrollView>(listFinder).shrinkWrap, isFalse);
      },
    );

    testWidgets(
      'rebuilds aliasesByAlias with NUL-only aliasNormalized fallback and propagates canonical names to subsequent SplitArtistDialog',
      (tester) async {
        final service = _FakeCleanupMusicService();
        service.onGetArtistTracks = (_) async => const <Track>[];
        service.onGetArtists = () async => const <Artist>[
          Artist(id: 'd1', name: 'Radiohead Canonical'),
          Artist(id: 'c1', name: 'Alice; Bob'),
        ];
        service.onListArtistAliases = () async => const <ArtistAlias>[
          ArtistAlias(
            id: 'al1',
            artistId: 'd1',
            artistName: 'Stale Name',
            aliasName: 'Radio Head',
            aliasNormalized: '\u0000',
          ),
        ];

        await tester.pumpWidget(
          _wrapWorkbench(
            ArtistCleanupWorkbench(
              artists: const <Artist>[
                Artist(id: 'd1', name: 'Radiohead'),
                Artist(id: 'd2', name: 'Radio Head'),
                Artist(id: 'c1', name: 'Alice; Bob'),
              ],
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Merge d1 + d2 so workbench reloads artists and aliases.
        await tester.tap(
          find.byKey(const Key('cleanup_action_dup:2:d1:2:d2')).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('merge_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        // Open SplitArtistDialog for remaining compound artist and verify
        // refreshed aliasesByAlias fell back from NUL aliasNormalized to aliasName
        // and resolved canonical artistNameById.
        await tester.tap(
          find.byKey(const Key('cleanup_action_compound:c1')).first,
        );
        await tester.pumpAndSettle();

        final splitDialog = tester.widget<SplitArtistDialog>(
          find.byType(SplitArtistDialog),
        );
        expect(splitDialog.aliasesByAlias['radio head'], <String>[
          'Radiohead Canonical',
        ]);
      },
    );

    testWidgets(
      'updates open SplitArtistDialog theme tokens when themeModeNotifier toggles',
      (tester) async {
        final service = _FakeCleanupMusicService();
        service.onGetArtistTracks = (_) async => const <Track>[];
        final themeModeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
        addTearDown(themeModeNotifier.dispose);

        await tester.pumpWidget(
          _wrapWorkbench(
            ArtistCleanupWorkbench(
              artists: const <Artist>[Artist(id: 'c1', name: 'Alice; Bob')],
              musicService: service,
              onClose: () {},
            ),
            themeMode: ThemeMode.dark,
            themeModeNotifier: themeModeNotifier,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('cleanup_action_compound:c1')).first,
        );
        await tester.pumpAndSettle();

        final dialogElement = tester.element(find.byType(SplitArtistDialog));
        expect(LyraDesignSystemScope.of(dialogElement).tokens.isDark, isTrue);

        themeModeNotifier.value = ThemeMode.light;
        await tester.pumpAndSettle();

        expect(LyraDesignSystemScope.of(dialogElement).tokens.isDark, isFalse);
      },
    );

    testWidgets(
      'exposes liveRegion semantics on alias-warning banner and clears aliasWarning when aliasesByAlias updates',
      (tester) async {
        final service = _FakeCleanupMusicService();
        service.onGetArtistTracks = (_) async => const <Track>[];
        service.onGetArtists = () async => const <Artist>[
          Artist(id: 'a1', name: 'Alice'),
        ];
        service.onListArtistAliases = () async =>
            throw StateError('alias fail');

        final aliasesNotifier = ValueNotifier<Map<String, List<String>>>(
          const <String, List<String>>{},
        );
        addTearDown(aliasesNotifier.dispose);

        await tester.pumpWidget(
          _wrapWorkbench(
            ValueListenableBuilder<Map<String, List<String>>>(
              valueListenable: aliasesNotifier,
              builder: (context, aliases, _) => ArtistCleanupWorkbench(
                artists: const <Artist>[Artist(id: 'c1', name: 'Alice; Bob')],
                aliasesByAlias: aliases,
                musicService: service,
                onClose: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('cleanup_action_compound:c1')).first,
        );
        await tester.pumpAndSettle();
        final previousOnError = FlutterError.onError;
        FlutterError.onError = (_) {};
        try {
          await tester.tap(
            find.byKey(const Key('split_artist_submit_btn')).first,
          );
          await tester.pumpAndSettle();
        } finally {
          FlutterError.onError = previousOnError;
        }

        final warningFinder = find.byKey(
          const Key('artist_cleanup_alias_warning'),
        );
        expect(warningFinder, findsOneWidget);
        expect(
          tester.getSemantics(warningFinder).flagsCollection.isLiveRegion,
          isTrue,
        );

        // Updating aliasesByAlias from parent clears stale aliasWarning.
        aliasesNotifier.value = const <String, List<String>>{
          'ally': <String>['Alice'],
        };
        await tester.pumpAndSettle();
        expect(warningFinder, findsNothing);
      },
    );

    testWidgets(
      'deduplicates same canonical target and preserves multiple distinct canonical targets in rebuilt aliasesByAlias',
      (tester) async {
        final service = _FakeCleanupMusicService();
        service.onGetArtistTracks = (_) async => const <Track>[];
        service.onGetArtists = () async => const <Artist>[
          Artist(id: 'a1', name: 'Alice'),
          Artist(id: 'a2', name: 'Alicia'),
          Artist(id: 'c1', name: 'Alice; Bob'),
        ];
        service.onListArtistAliases = () async => const <ArtistAlias>[
          ArtistAlias(
            id: 'al1',
            artistId: 'a1',
            artistName: 'Alice',
            aliasName: 'Ally',
            aliasNormalized: 'ally',
          ),
          // Duplicate canonical name (case variant) for same alias key -> deduped.
          ArtistAlias(
            id: 'al2',
            artistId: 'a1',
            artistName: 'ALICE',
            aliasName: 'ALLY',
            aliasNormalized: 'ally',
          ),
          // Second distinct canonical artist sharing same alias key -> preserved.
          ArtistAlias(
            id: 'al3',
            artistId: 'a2',
            artistName: 'Alicia',
            aliasName: 'Ally',
            aliasNormalized: 'ally',
          ),
        ];

        await tester.pumpWidget(
          _wrapWorkbench(
            ArtistCleanupWorkbench(
              artists: const <Artist>[
                Artist(id: 'd1', name: 'Radiohead'),
                Artist(id: 'd2', name: 'Radio Head'),
                Artist(id: 'c1', name: 'Alice; Bob'),
              ],
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('cleanup_action_dup:2:d1:2:d2')).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('merge_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('cleanup_action_compound:c1')).first,
        );
        await tester.pumpAndSettle();

        final splitDialog = tester.widget<SplitArtistDialog>(
          find.byType(SplitArtistDialog),
        );
        expect(splitDialog.aliasesByAlias['ally'], <String>['Alice', 'Alicia']);
      },
    );

    testWidgets(
      'discards stale async compute scan results when artists update mid-scan',
      (tester) async {
        final service = _FakeCleanupMusicService();
        final largeCatalog = <Artist>[
          const Artist(id: 'stale_comp', name: 'Stale; Artist'),
          for (var i = 0; i < ArtistCleanupScanner.asyncScanThreshold + 10; i++)
            Artist(id: 'artist_$i', name: 'Unique Performer Number $i'),
        ];
        final artistsNotifier = ValueNotifier<List<Artist>>(largeCatalog);
        addTearDown(artistsNotifier.dispose);

        await tester.pumpWidget(
          _wrapWorkbench(
            ValueListenableBuilder<List<Artist>>(
              valueListenable: artistsNotifier,
              builder: (context, artists, _) => ArtistCleanupWorkbench(
                artists: artists,
                musicService: service,
                onClose: () {},
              ),
            ),
          ),
        );
        expect(
          find.byKey(const Key('artist_cleanup_scanning_indicator')),
          findsOneWidget,
        );

        // Replace with a small clean catalog while the isolate scan is in flight.
        artistsNotifier.value = const <Artist>[
          Artist(id: 'fresh_1', name: 'Clean Performer'),
        ];
        await tester.pump();
        // Let the stale isolate finish and verify it never overwrites the fresh result.
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 250)),
        );
        await tester.pumpAndSettle();

        expect(find.text('Stale; Artist'), findsNothing);
        expect(
          find.text('No compound artists or near-duplicates detected.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'showArtistGovernanceDialog passes scoped dialogCtx to builder, updates barrierColor reactively, and guards closeDialog after unmount',
      (tester) async {
        final themeModeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
        addTearDown(themeModeNotifier.dispose);
        final seenIsDark = <bool>[];
        VoidCallback? capturedClose;

        await tester.pumpWidget(
          _wrapWorkbench(
            Builder(
              builder: (context) => ElevatedButton(
                key: const Key('open_gov_dialog_btn'),
                onPressed: () {
                  unawaited(
                    showArtistGovernanceDialog(
                      context: context,
                      barrierLabel: 'Test Dialog',
                      barrierDismissible: true,
                      builder: (dialogCtx, closeDialog) {
                        capturedClose = closeDialog;
                        // Calling LyraDesignSystemScope.of(dialogCtx) directly inside
                        // builder must succeed and reflect live theme changes.
                        seenIsDark.add(
                          LyraDesignSystemScope.of(dialogCtx).tokens.isDark,
                        );
                        return const SizedBox(
                          key: Key('gov_dialog_body'),
                          width: 100,
                          height: 100,
                        );
                      },
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
            themeMode: ThemeMode.dark,
            themeModeNotifier: themeModeNotifier,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('open_gov_dialog_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('gov_dialog_body')), findsOneWidget);
        expect(seenIsDark.last, isTrue);

        final darkBarrierColor = tester
            .widget<ModalBarrier>(find.byType(ModalBarrier).last)
            .color;
        expect(
          darkBarrierColor,
          LyraColors.charcoal950.withValues(alpha: 0.65),
        );

        themeModeNotifier.value = ThemeMode.light;
        await tester.pumpAndSettle();
        expect(seenIsDark.last, isFalse);

        final lightBarrierColor = tester
            .widget<ModalBarrier>(find.byType(ModalBarrier).last)
            .color;
        expect(lightBarrierColor, LyraColors.zinc950.withValues(alpha: 0.45));

        // Switch to ThemeMode.system and toggle platformBrightness to verify
        // barrierColor reacts via WidgetsBindingObserver.
        tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        themeModeNotifier.value = ThemeMode.system;
        await tester.pumpAndSettle();
        expect(
          tester.widget<ModalBarrier>(find.byType(ModalBarrier).last).color,
          LyraColors.charcoal950.withValues(alpha: 0.65),
        );
        tester.platformDispatcher.platformBrightnessTestValue =
            Brightness.light;
        await tester.pumpAndSettle();
        expect(
          tester.widget<ModalBarrier>(find.byType(ModalBarrier).last).color,
          LyraColors.zinc950.withValues(alpha: 0.45),
        );

        // Unmount host while dialog is open, then invoke captured closeDialog:
        // must not throw on deactivated BuildContext.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(() => capturedClose?.call(), returnsNormally);
      },
    );

    testWidgets(
      're-surfaces dismissed compound artist when its name changes to a new compound value',
      (tester) async {
        final service = _FakeCleanupMusicService();
        final artistsNotifier = ValueNotifier<List<Artist>>(const <Artist>[
          Artist(id: 'c1', name: 'Alice; Bob'),
        ]);
        addTearDown(artistsNotifier.dispose);

        await tester.pumpWidget(
          _wrapWorkbench(
            ValueListenableBuilder<List<Artist>>(
              valueListenable: artistsNotifier,
              builder: (_, artists, _) => ArtistCleanupWorkbench(
                artists: artists,
                musicService: service,
                onClose: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('cleanup_dismiss_compound:c1')).first,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('cleanup_candidate_compound:c1')),
          findsNothing,
        );

        // Rename the same artist ID to a different compound name -> must reappear.
        artistsNotifier.value = const <Artist>[
          Artist(id: 'c1', name: 'Alice & Charlie'),
        ];
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('cleanup_candidate_compound:c1')),
          findsOneWidget,
        );
        expect(find.text('Alice & Charlie'), findsOneWidget);
      },
    );

    testWidgets(
      'ignores stale SplitArtistDialog completion if musicService swapped while dialog was open',
      (tester) async {
        final serviceA = _FakeCleanupMusicService();
        final serviceB = _FakeCleanupMusicService();
        final splitCompleter = Completer<SplitArtistResult>();
        serviceA.onGetArtistTracks = (_) async => const <Track>[];
        serviceA.onSplitArtist =
            ({
              required sourceArtistId,
              required targets,
              aliasesToRecord,
              required deleteSourceIfEmpty,
              trackIds,
            }) => splitCompleter.future;

        final serviceNotifier = ValueNotifier<MusicService>(serviceA);
        addTearDown(serviceNotifier.dispose);

        await tester.pumpWidget(
          _wrapWorkbench(
            ValueListenableBuilder<MusicService>(
              valueListenable: serviceNotifier,
              builder: (_, svc, _) => ArtistCleanupWorkbench(
                artists: const <Artist>[Artist(id: 'c1', name: 'Alice; Bob')],
                musicService: svc,
                onClose: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('cleanup_action_compound:c1')).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pump();

        // Swap musicService before split on serviceA completes.
        serviceNotifier.value = serviceB;
        await tester.pump();

        splitCompleter.complete(
          const SplitArtistResult(
            sourceArtistId: 'c1',
            sourceDeleted: true,
            affectedTrackCount: 1,
          ),
        );
        await tester.pumpAndSettle();

        // New serviceB must not be reloaded by stale serviceA completion.
        expect(serviceB.getArtistsCallCount, 0);
      },
    );

    testWidgets(
      'renders without vertical overflow and scrolls candidates cleanly on tight heights and 2.0x text scale with alias warning',
      (tester) async {
        for (final viewport in const <Size>[
          Size(320, 568),
          Size(640, 480),
          Size(320, 640),
        ]) {
          tester.view.physicalSize = viewport;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final manyCompounds = <Artist>[
            for (var i = 0; i < 20; i++)
              Artist(id: 'comp_$i', name: 'ArtistA$i; ArtistB$i'),
          ];
          final service = _FakeCleanupMusicService();
          service.onGetArtistTracks = (_) async => const <Track>[];
          service.onGetArtists = () async => manyCompounds;
          service.onListArtistAliases = () async =>
              throw StateError('alias rpc failed');

          await tester.pumpWidget(
            _wrapWorkbench(
              ArtistCleanupWorkbench(
                key: ValueKey<Size>(viewport),
                artists: manyCompounds,
                musicService: service,
                onClose: () {},
              ),
              themeMode: ThemeMode.light,
              textScaleFactor: 2.0,
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          // Ensure the first candidate's action button is scrolled into view,
          // then trigger split completion to surface _aliasWarning alongside >12 candidates.
          final firstActionFinder = find
              .byKey(const Key('cleanup_action_compound:comp_0'))
              .first;
          await tester.ensureVisible(firstActionFinder);
          await tester.pumpAndSettle();
          await tester.tap(firstActionFinder);
          await tester.pumpAndSettle();

          final previousOnError = FlutterError.onError;
          final reportedErrors = <FlutterErrorDetails>[];
          FlutterError.onError = (details) {
            if (details.exception is StateError) return;
            reportedErrors.add(details);
            previousOnError?.call(details);
          };
          try {
            final submitFinder = find
                .byKey(const Key('split_artist_submit_btn'))
                .first;
            await tester.ensureVisible(submitFinder);
            await tester.pumpAndSettle();
            await tester.tap(submitFinder);
            await tester.pumpAndSettle();
          } finally {
            FlutterError.onError = previousOnError;
          }

          expect(
            find.byType(SplitArtistDialog),
            findsNothing,
            reason: 'viewport=$viewport SplitArtistDialog should close',
          );
          expect(
            service.listAliasesCallCount,
            1,
            reason: 'viewport=$viewport listArtistAliases should run',
          );
          expect(reportedErrors, isEmpty, reason: 'viewport=$viewport');
          expect(tester.takeException(), isNull, reason: 'viewport=$viewport');
          expect(
            find.byKey(const Key('artist_cleanup_alias_warning')),
            findsOneWidget,
            reason: 'viewport=$viewport alias warning should appear',
          );

          final listFinder = find.byKey(const Key('artist_cleanup_list'));
          expect(listFinder, findsOneWidget);
          expect(
            tester.getSize(listFinder).height,
            greaterThanOrEqualTo(160.0),
          );

          // Scrollable queue remains usable and can reveal later candidates.
          await tester.scrollUntilVisible(
            find.byKey(const Key('cleanup_candidate_compound:comp_19')),
            160.0,
            scrollable: find.descendant(
              of: listFinder,
              matching: find.byType(Scrollable),
            ),
          );
          expect(
            find.byKey(const Key('cleanup_candidate_compound:comp_19')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'awaits onLibraryMutated before getArtists() after merge and shows scanning indicator during Retry without empty-state flash',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const dupA = Artist(id: 'art_1', name: 'Daft Punk', role: 'Artist');
        const dupB = Artist(id: 'art_2', name: 'Daft-Punk', role: 'Artist');
        const compound = Artist(
          id: 'art_3',
          name: 'Queen; David Bowie',
          role: 'Artist',
        );

        final reportedErrors = <FlutterErrorDetails>[];

        final events = <String>[];
        var failGetArtists = true;
        Completer<List<Artist>>? retryGetArtistsCompleter;
        final mutatedCompleter = Completer<void>();

        final service = _FakeCleanupMusicService()
          ..onMergeArtist =
              ({
                required targetArtistId,
                required sourceArtistIds,
                required recordSourceNamesAsAliases,
                required preferTargetRoleOnConflict,
              }) async {
                events.add('mergeArtist');
                return MergeArtistResult(
                  targetArtistId: targetArtistId,
                  mergedSourceArtistIds: sourceArtistIds,
                  migratedTrackCount: 2,
                );
              }
          ..onGetArtists = () {
            events.add('getArtists');
            if (failGetArtists) {
              return Future<List<Artist>>.error(
                Exception('Backend unavailable'),
              );
            }
            if (retryGetArtistsCompleter != null) {
              return retryGetArtistsCompleter.future;
            }
            return Future<List<Artist>>.value(const <Artist>[dupA, compound]);
          };

        await tester.pumpWidget(
          _wrapWorkbench(
            ArtistCleanupWorkbench(
              artists: const <Artist>[dupA, dupB, compound],
              musicService: service,
              onLibraryMutated: () async {
                events.add('onLibraryMutated:start');
                await mutatedCompleter.future;
                events.add('onLibraryMutated:end');
              },
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        const dupActionKey = Key('cleanup_action_dup:5:art_1:5:art_2');
        const compoundActionKey = Key('cleanup_action_compound:art_3');
        expect(find.byKey(dupActionKey).first, findsOneWidget);
        expect(find.byKey(compoundActionKey).first, findsOneWidget);

        await tester.tap(find.byKey(dupActionKey).first);
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('merge_artist_submit_btn')).first,
        );
        await tester.pump(const Duration(milliseconds: 300));

        // onLibraryMutated must be awaited before getArtists() is invoked.
        expect(events, contains('onLibraryMutated:start'));
        expect(events, isNot(contains('getArtists')));

        final prevOnError = FlutterError.onError;
        FlutterError.onError = reportedErrors.add;
        try {
          mutatedCompleter.complete();
          await tester.pumpAndSettle();
        } finally {
          FlutterError.onError = prevOnError;
        }

        expect(
          events.indexOf('onLibraryMutated:end'),
          lessThan(events.indexOf('getArtists')),
        );
        expect(
          find.byKey(const Key('artist_cleanup_refresh_error')),
          findsOneWidget,
        );
        expect(
          reportedErrors.any(
            (d) => d.exception.toString().contains('Backend unavailable'),
          ),
          isTrue,
        );
        expect(
          find.byKey(const Key('artist_cleanup_retry_btn')).first,
          findsOneWidget,
        );
        expect(find.byKey(compoundActionKey), findsNothing);
        expect(find.byKey(dupActionKey), findsNothing);

        // Retry reloads catalog directly; while getArtists() is pending,
        // scanning indicator must show without flashing the empty state.
        failGetArtists = false;
        retryGetArtistsCompleter = Completer<List<Artist>>();
        await tester.tap(
          find.byKey(const Key('artist_cleanup_retry_btn')).first,
        );
        await tester.pump();
        expect(
          find.byKey(const Key('artist_cleanup_scanning_indicator')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('artist_cleanup_empty_text')),
          findsNothing,
        );

        retryGetArtistsCompleter.complete(const <Artist>[dupA, compound]);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('artist_cleanup_refresh_error')),
          findsNothing,
        );
        expect(find.byKey(compoundActionKey).first, findsOneWidget);
        expect(find.byKey(dupActionKey), findsNothing);
      },
    );

    testWidgets(
      'double-tapping SplitArtistDialog close within 50ms in stacked showArtistGovernanceDialog route keeps ArtistCleanupWorkbench mounted',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const compoundArtist = Artist(
          id: 'art_m10_compound',
          name: 'Yorushika; Suis',
          role: 'Artist',
        );
        final service = _FakeCleanupMusicService();

        await tester.pumpWidget(
          _wrapWorkbench(
            Builder(
              builder: (ctx) => Center(
                child: GestureDetector(
                  key: const Key('m10_open_workbench_btn'),
                  onTap: () {
                    unawaited(
                      showArtistGovernanceDialog(
                        context: ctx,
                        barrierDismissible: false,
                        barrierLabel: 'Clean Up Artists',
                        builder: (dialogCtx, closeDialog) =>
                            ArtistCleanupWorkbench(
                              artists: const <Artist>[compoundArtist],
                              musicService: service,
                              onClose: closeDialog,
                            ),
                      ),
                    );
                  },
                  child: const Text('Open Workbench'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('m10_open_workbench_btn')));
        await tester.pumpAndSettle();
        expect(find.byType(ArtistCleanupWorkbench), findsOneWidget);

        await tester.tap(
          find
              .byKey(const Key('cleanup_action_compound:art_m10_compound'))
              .first,
        );
        await tester.pumpAndSettle();
        expect(find.byType(SplitArtistDialog), findsOneWidget);

        final closeBtn = find.byKey(const Key('split_artist_cancel_btn')).first;
        await tester.tap(closeBtn);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(closeBtn, warnIfMissed: false);
        final exitingDialog = tester.widget<SplitArtistDialog>(
          find.byType(SplitArtistDialog),
        );
        exitingDialog.onClose();
        await tester.pumpAndSettle();

        expect(find.byType(SplitArtistDialog), findsNothing);
        expect(find.byType(ArtistCleanupWorkbench), findsOneWidget);
      },
    );

    testWidgets(
      'omits Flexible inside LyraButton.outline cleanup action buttons on narrow viewport',
      (tester) async {
        tester.view.physicalSize = const Size(360, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final service = _FakeCleanupMusicService();

        await tester.pumpWidget(
          _wrapWorkbench(
            ArtistCleanupWorkbench(
              artists: const <Artist>[
                Artist(id: 'c1', name: 'Yorushika feat. Suis', role: 'Artist'),
                Artist(id: 'c2', name: 'Yorushika', role: 'Artist'),
              ],
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final actionBtn = find
            .byKey(const Key('cleanup_action_compound:c1'))
            .first;
        expect(actionBtn, findsOneWidget);
        expect(
          find.descendant(of: actionBtn, matching: find.byType(Flexible)),
          findsNothing,
        );
      },
    );
  });
}
