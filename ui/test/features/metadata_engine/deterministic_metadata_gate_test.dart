// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:ui/features/metadata_engine/deterministic_metadata_gate.dart';
import 'package:ui/features/models/artist_governance.dart';

void main() {
  const gate = DeterministicMetadataGate();

  group('DeterministicMetadataGate (Tier 0)', () {
    test(
      'Rule 1: preserves native multi-value tags (>= 2 distinct entries) with trim and exact dedup',
      () {
        const item = MetadataProbeItem(
          itemId: 'mv-1',
          sourcePath: '/music/collab.flac',
          relativePath: 'Album/collab.flac',
          rawArtists: <String>[
            '  Daft Punk ',
            'Pharrell Williams',
            'Daft Punk',
            '   ',
          ],
          rawTitle: 'Get Lucky',
        );

        final result = gate.evaluate(item);
        expect(result.verdict, GateVerdict.clean);
        expect(result.reasons, contains('native_multi_value'));
        expect(result.proposal, isNotNull);
        expect(result.proposal!.preservedNativeMultiValue, isTrue);
        expect(
          result.proposal!.artists.map((a) => a.name).toList(),
          equals(<String>['Daft Punk', 'Pharrell Williams']),
        );
      },
    );

    test(
      'Rule 1: routes dirty multi-value rawArtists (delimiters, feat., duplicates, bracket noise) to CANDIDATE_FOR_AI unless known',
      () {
        final duplicateEntry = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'mv-dirty-dup',
            sourcePath: '/music/t1.flac',
            relativePath: 't1.flac',
            rawArtists: <String>['LeGrand, LeGrand', 'Jake Daniels'],
            rawTitle: 'Clean Title',
          ),
        );
        expect(duplicateEntry.verdict, GateVerdict.candidateForAi);
        expect(
          duplicateEntry.reasons,
          containsAll(<String>[
            'native_multi_value',
            'dirty_native_multi_value_entry',
            'duplicate_tokens_folded',
          ]),
        );

        final featEntry = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'mv-dirty-feat',
            sourcePath: '/music/t2.flac',
            relativePath: 't2.flac',
            rawArtists: <String>['A feat. B', 'C'],
            rawTitle: 'Clean Title',
          ),
        );
        expect(featEntry.verdict, GateVerdict.candidateForAi);
        expect(
          featEntry.reasons,
          containsAll(<String>[
            'dirty_native_multi_value_entry',
            'artist_has_feat',
          ]),
        );

        final slashEntry = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'mv-dirty-slash',
            sourcePath: '/music/t3.flac',
            relativePath: 't3.flac',
            rawArtists: <String>['A / B', 'C'],
            rawTitle: 'Clean Title',
          ),
        );
        expect(slashEntry.verdict, GateVerdict.candidateForAi);
        expect(
          slashEntry.reasons,
          containsAll(<String>[
            'dirty_native_multi_value_entry',
            'conservative_delimiter',
          ]),
        );

        final cjkDelimEntry = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'mv-dirty-cjk',
            sourcePath: '/music/t4.flac',
            relativePath: 't4.flac',
            rawArtists: <String>['米津玄師、宇多田ヒカル', 'Other Artist'],
            rawTitle: 'Clean Title',
          ),
        );
        expect(cjkDelimEntry.verdict, GateVerdict.candidateForAi);
        expect(
          cjkDelimEntry.reasons,
          containsAll(<String>[
            'dirty_native_multi_value_entry',
            'conservative_delimiter',
          ]),
        );

        final bracketEntry = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'mv-dirty-bracket',
            sourcePath: '/music/t5.flac',
            relativePath: 't5.flac',
            rawArtists: <String>['Artist A (CV: Voice)', 'Artist B'],
            rawTitle: 'Clean Title',
          ),
        );
        expect(bracketEntry.verdict, GateVerdict.candidateForAi);
        expect(
          bracketEntry.reasons,
          containsAll(<String>[
            'dirty_native_multi_value_entry',
            'artist_bracket_noise',
          ]),
        );

        // Known canonical artist containing delimiters is allowed in Rule 1.
        final knownContext = KnownLibraryContext(
          artistNames: const <String>[
            'Earth, Wind & Fire',
            'Pharrell Williams',
          ],
        );
        final knownMulti = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'mv-known-delim',
            sourcePath: '/music/t6.flac',
            relativePath: 't6.flac',
            rawArtists: <String>['Earth, Wind & Fire', 'Pharrell Williams'],
            rawTitle: 'Collab',
          ),
          context: knownContext,
        );
        expect(knownMulti.verdict, GateVerdict.clean);
        expect(
          knownMulti.reasons,
          isNot(contains('dirty_native_multi_value_entry')),
        );
      },
    );

    test(
      'Rule 1: resolves unique aliases in multi-value rawArtists and escalates ambiguous or conflicting aliases',
      () {
        final context = KnownLibraryContext(
          artistNames: const <String>['周杰倫', 'A-Lin', 'Artist A', 'Artist B'],
          aliasesByAlias: const <String, List<String>>{
            'Jay Chou': <String>['周杰倫'],
            'K.K.': <String>['Artist A', 'Artist B'],
            'Artist A': <String>['Artist B'],
          },
        );

        final aliasResolved = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'mv-alias-1',
            sourcePath: '/music/duet.flac',
            relativePath: 'duet.flac',
            rawArtists: <String>['Jay Chou', 'A-Lin'],
            rawTitle: 'Duet',
          ),
          context: context,
        );
        expect(aliasResolved.verdict, GateVerdict.clean);
        expect(
          aliasResolved.reasons,
          containsAll(<String>['native_multi_value', 'unique_alias_match']),
        );
        expect(
          aliasResolved.proposal!.artists.map((a) => a.name).toList(),
          equals(<String>['周杰倫', 'A-Lin']),
        );
        expect(
          aliasResolved.proposal!.artists.first.matchedCanonicalName,
          equals('周杰倫'),
        );
        expect(
          aliasResolved.proposal!.resolvedAliases,
          equals(const <String, String>{'Jay Chou': '周杰倫'}),
        );

        // Alias collapsing into same canonical artist deduplicates credits.
        final collapsedAlias = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'mv-alias-collapse',
            sourcePath: '/music/jay2.flac',
            relativePath: 'jay2.flac',
            rawArtists: <String>['Jay Chou', '周杰倫'],
            rawTitle: 'Solo',
          ),
          context: context,
        );
        expect(collapsedAlias.verdict, GateVerdict.clean);
        expect(
          collapsedAlias.proposal!.artists.map((a) => a.name).toList(),
          equals(<String>['周杰倫']),
        );
        expect(
          collapsedAlias.proposal!.resolvedAliases,
          equals(const <String, String>{'Jay Chou': '周杰倫'}),
        );

        // Ambiguous alias inside multi-value list must route to AI.
        final ambiguousMulti = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'mv-alias-ambig',
            sourcePath: '/music/kk2.flac',
            relativePath: 'kk2.flac',
            rawArtists: <String>['K.K.', 'A-Lin'],
            rawTitle: 'Track',
          ),
          context: context,
        );
        expect(ambiguousMulti.verdict, GateVerdict.candidateForAi);
        expect(ambiguousMulti.reasons, contains('ambiguous_alias'));

        // Canonical-vs-alias conflict inside multi-value list must route to AI.
        final conflictMulti = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'mv-alias-conflict',
            sourcePath: '/music/conflict.flac',
            relativePath: 'conflict.flac',
            rawArtists: <String>['Artist A', 'A-Lin'],
            rawTitle: 'Track',
          ),
          context: context,
        );
        expect(conflictMulti.verdict, GateVerdict.candidateForAi);
        expect(conflictMulti.reasons, contains('canonical_alias_conflict'));
      },
    );

    test(
      'Rule 2: clean known Artist.name marks CLEAN, while known Artist.name with delimiters marks CANDIDATE_FOR_AI',
      () {
        final context = KnownLibraryContext(
          artistNames: const <String>[
            'Yo-Yo Ma',
            'Jay-Z',
            'A-Lin',
            'Earth, Wind & Fire',
          ],
        );

        // Clean known artist with hyphens (NOT YouTube noise!)
        for (final artist in const <String>['Yo-Yo Ma', 'Jay-Z', 'A-Lin']) {
          final res = gate.evaluate(
            MetadataProbeItem(
              itemId: 'clean-$artist',
              sourcePath: '/music/$artist.flac',
              relativePath: '$artist/track.flac',
              rawArtist: artist,
              rawTitle: 'Prelude in G Major',
            ),
            context: context,
          );
          expect(res.verdict, GateVerdict.clean, reason: 'Failed for $artist');
          expect(res.reasons, contains('clean_known_artist'));
          expect(res.reasons, isNot(contains('youtube_noise')));
        }

        // Known artist containing comma delimiter must still be flagged as
        // CANDIDATE_FOR_AI because no is_verified column exists.
        final dirtyKnown = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'dirty-known',
            sourcePath: '/music/ewf.flac',
            relativePath: 'ewf.flac',
            rawArtist: 'Earth, Wind & Fire',
            rawTitle: 'September',
          ),
          context: context,
        );
        expect(dirtyKnown.verdict, GateVerdict.candidateForAi);
        expect(dirtyKnown.reasons, contains('dirty_known_artist_delimiters'));
      },
    );

    test(
      'Rule 2: unique Artist_Alias marks CLEAN; ambiguous alias (>= 2 artists) marks CANDIDATE_FOR_AI',
      () {
        final context = KnownLibraryContext(
          artistNames: const <String>['周杰倫', 'Artist A', 'Artist B'],
          aliasesByAlias: const <String, List<String>>{
            'Jay Chou': <String>['周杰倫'],
            'K.K.': <String>['Artist A', 'Artist B'],
          },
        );

        final uniqueRes = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'alias-unique',
            sourcePath: '/music/jay.flac',
            relativePath: 'jay.flac',
            rawArtist: 'Jay Chou',
            rawTitle: '七里香',
          ),
          context: context,
        );
        expect(uniqueRes.verdict, GateVerdict.clean);
        expect(uniqueRes.reasons, contains('unique_alias_match'));
        expect(uniqueRes.proposal!.artists.single.name, equals('周杰倫'));
        expect(
          uniqueRes.proposal!.resolvedAliases,
          equals(const <String, String>{'Jay Chou': '周杰倫'}),
        );

        final ambiguousRes = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'alias-ambiguous',
            sourcePath: '/music/kk.flac',
            relativePath: 'kk.flac',
            rawArtist: 'K.K.',
            rawTitle: 'Track 1',
          ),
          context: context,
        );
        expect(ambiguousRes.verdict, GateVerdict.candidateForAi);
        expect(ambiguousRes.reasons, contains('ambiguous_alias'));
      },
    );

    test(
      'Rule 2: escalates canonical-vs-alias conflict to CANDIDATE_FOR_AI while allowing self-alias',
      () {
        final context = KnownLibraryContext(
          artistNames: const <String>['Artist A', 'Artist B', 'Self Artist'],
          aliasesByAlias: const <String, List<String>>{
            'Artist A': <String>['Artist B'],
            'Self Artist': <String>['Self Artist'],
          },
        );

        final conflictRes = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'conflict-single',
            sourcePath: '/music/conflict.flac',
            relativePath: 'conflict.flac',
            rawArtist: 'Artist A',
            rawTitle: 'Track',
          ),
          context: context,
        );
        expect(conflictRes.verdict, GateVerdict.candidateForAi);
        expect(conflictRes.reasons, contains('canonical_alias_conflict'));
        expect(conflictRes.reasons, isNot(contains('unique_alias_match')));
        expect(conflictRes.reasons, isNot(contains('clean_known_artist')));

        final selfAliasRes = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'self-alias',
            sourcePath: '/music/self.flac',
            relativePath: 'self.flac',
            rawArtist: 'Self Artist',
            rawTitle: 'Track',
          ),
          context: context,
        );
        expect(selfAliasRes.verdict, GateVerdict.clean);
        expect(
          selfAliasRes.reasons,
          isNot(contains('canonical_alias_conflict')),
        );
      },
    );

    test(
      'Rule 3: folds adjacent duplicate tokens (LeGrand, LeGrand -> LeGrand)',
      () {
        final result = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'dup-1',
            sourcePath: '/music/legrand.flac',
            relativePath: 'legrand.flac',
            rawArtist: 'LeGrand, LeGrand',
            rawTitle: 'Les Parapluies de Cherbourg',
          ),
        );
        expect(result.verdict, GateVerdict.candidateForAi);
        expect(result.reasons, contains('duplicate_tokens_folded'));
        expect(
          result.proposal!.artists.map((a) => a.name).toList(),
          equals(<String>['LeGrand']),
        );
      },
    );

    test(
      'Rule 3: splits explicit semicolons and extracts parenthetical/trailing feat. from rawTitle',
      () {
        final parenRes = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'feat-paren',
            sourcePath: '/music/track1.flac',
            relativePath: 'track1.flac',
            rawArtist: 'Artist One; Artist Two',
            rawTitle: 'Midnight City (feat. Guest Singer)',
          ),
        );
        expect(parenRes.verdict, GateVerdict.candidateForAi);
        expect(parenRes.reasons, contains('explicit_semicolon_split'));
        expect(parenRes.reasons, contains('title_has_feat'));
        expect(parenRes.proposal!.cleanedTitle, equals('Midnight City'));
        expect(
          parenRes.proposal!.artists,
          equals(const <ProposedArtistCredit>[
            ProposedArtistCredit(
              name: 'Artist One',
              role: ArtistCreditRole.main,
            ),
            ProposedArtistCredit(
              name: 'Artist Two',
              role: ArtistCreditRole.main,
            ),
            ProposedArtistCredit(
              name: 'Guest Singer',
              role: ArtistCreditRole.featured,
            ),
          ]),
        );

        final trailingRes = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'feat-trailing',
            sourcePath: '/music/track2.flac',
            relativePath: 'track2.flac',
            rawArtist: 'Main Artist',
            rawTitle: 'Skyline ft. Featured Star',
          ),
        );
        expect(trailingRes.proposal!.cleanedTitle, equals('Skyline'));
        expect(
          trailingRes.proposal!.artists.last,
          equals(
            const ProposedArtistCredit(
              name: 'Featured Star',
              role: ArtistCreditRole.featured,
            ),
          ),
        );
      },
    );

    test(
      'Rule 3: flags cross-field composer hint when artist segment appears in composer',
      () {
        final result = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'composer-1',
            sourcePath: '/music/ost.flac',
            relativePath: 'ost.flac',
            rawArtist: 'Yoko Kanno; Seatbelts',
            rawTitle: 'Tank!',
            composer: 'Yoko Kanno',
          ),
        );
        expect(result.reasons, contains('composer_alias_hint'));
        expect(result.proposal!.composerHints, contains('Yoko Kanno'));
        expect(result.proposal!.artists.first.isComposerHint, isTrue);
        expect(result.proposal!.artists.last.isComposerHint, isFalse);
      },
    );

    test(
      'Rule 3: detects explicit full-phrase YouTube noise without flagging standalone hyphens',
      () {
        final noisy = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'yt-1',
            sourcePath: '/yt/song.opus',
            relativePath: 'yt_dump/song.opus',
            rawArtist: 'Some Band - Topic',
            rawTitle: 'Great Song (Official Video) [Lyrics] [MV]',
          ),
        );
        expect(noisy.verdict, GateVerdict.candidateForAi);
        expect(noisy.reasons, contains('youtube_noise'));
        expect(
          noisy.proposal!.detectedNoisePhrases,
          equals(const <String>[
            '(Official Video)',
            '[Lyrics]',
            '[MV]',
            '- Topic',
          ]),
        );

        final cleanHyphen = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'hyphen-safe',
            sourcePath: '/music/yo-yo-ma.flac',
            relativePath: 'yo-yo-ma.flac',
            rawArtist: 'Yo-Yo Ma',
            rawTitle: 'Suite No. 1 - Prelude',
          ),
          context: KnownLibraryContext(artistNames: const <String>['Yo-Yo Ma']),
        );
        expect(cleanHyphen.verdict, GateVerdict.clean);
        expect(cleanHyphen.reasons, isNot(contains('youtube_noise')));
      },
    );

    test(
      'Rule 4: conservatively preserves comma, ampersand, slash, x, CJK/full-width delimiters, and missing tags for AI',
      () {
        for (final raw in const <String>[
          'Simon & Garfunkel',
          'AC/DC',
          'Artist A x Artist B',
          'Tyler, The Creator',
          '米津玄師、宇多田ヒカル',
          '歌手甲，歌手乙',
          '歌手甲；歌手乙',
          'A／B',
          '米津玄師×宇多田ヒカル',
        ]) {
          final res = gate.evaluate(
            MetadataProbeItem(
              itemId: 'cons-$raw',
              sourcePath: '/music/file.flac',
              relativePath: 'file.flac',
              rawArtist: raw,
              rawTitle: 'Song',
            ),
          );
          expect(res.verdict, GateVerdict.candidateForAi, reason: raw);
          expect(res.reasons, contains('conservative_delimiter'), reason: raw);
          // Must NOT force-split into multiple artists.
          expect(res.proposal!.artists.length, equals(1), reason: raw);
          expect(res.proposal!.artists.single.name, equals(raw), reason: raw);
        }

        // CJK duplicate tokens fold cleanly.
        final cjkDup = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'cjk-dup',
            sourcePath: '/music/cjk_dup.flac',
            relativePath: 'cjk_dup.flac',
            rawArtist: '米津玄師、米津玄師',
            rawTitle: 'Lemon',
          ),
        );
        expect(cjkDup.verdict, GateVerdict.candidateForAi);
        expect(cjkDup.reasons, contains('duplicate_tokens_folded'));
        expect(
          cjkDup.proposal!.artists.map((a) => a.name).toList(),
          equals(<String>['米津玄師']),
        );

        // Known unique alias containing CJK delimiter resolves as CLEAN.
        final cjkAliasContext = KnownLibraryContext(
          artistNames: const <String>['Special Unit'],
          aliasesByAlias: const <String, List<String>>{
            'A／B': <String>['Special Unit'],
          },
        );
        final cjkAliasRes = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'cjk-alias',
            sourcePath: '/music/ab.flac',
            relativePath: 'ab.flac',
            rawArtist: 'A／B',
            rawTitle: 'Track',
          ),
          context: cjkAliasContext,
        );
        expect(cjkAliasRes.verdict, GateVerdict.clean);
        expect(cjkAliasRes.reasons, contains('unique_alias_match'));
        expect(
          cjkAliasRes.proposal!.artists.single.name,
          equals('Special Unit'),
        );

        // Untagged WAV relying on filename
        final untagged = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'wav-1',
            sourcePath: '/rips/01 - Artist - Track.wav',
            relativePath: 'rips/01 - Artist - Track.wav',
          ),
        );
        expect(untagged.verdict, GateVerdict.candidateForAi);
        expect(untagged.reasons, contains('missing_artist_tag'));
      },
    );

    test(
      'Regression #4: detects YouTube noise in single-element and multi-element rawArtists when rawArtist is null',
      () {
        final context = KnownLibraryContext(
          artistNames: const <String>['Band - Topic'],
        );

        final singleRawArtists = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'yt-raw-single',
            sourcePath: '/yt/topic.opus',
            relativePath: 'yt/topic.opus',
            rawArtists: <String>['Band - Topic'],
            rawTitle: 'Clean Title',
          ),
          context: context,
        );
        expect(singleRawArtists.verdict, GateVerdict.candidateForAi);
        expect(singleRawArtists.reasons, contains('youtube_noise'));
        expect(
          singleRawArtists.proposal!.detectedNoisePhrases,
          equals(const <String>['- Topic']),
        );

        final multiRawArtists = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'yt-raw-multi',
            sourcePath: '/yt/topic2.opus',
            relativePath: 'yt/topic2.opus',
            rawArtists: <String>['Band - Topic', 'Guest'],
            rawTitle: 'Clean Title',
          ),
        );
        expect(multiRawArtists.verdict, GateVerdict.candidateForAi);
        expect(multiRawArtists.reasons, contains('youtube_noise'));
        expect(
          multiRawArtists.proposal!.detectedNoisePhrases,
          equals(const <String>['- Topic']),
        );
      },
    );

    test(
      'Regression #10: deduplicates rawArtists case-insensitively and flags known artists with &, /, x delimiters',
      () {
        final context = KnownLibraryContext(
          artistNames: const <String>[
            'Daft Punk',
            'Artist A & Artist B',
            'Artist C / Artist D',
            'Artist E x Artist F',
          ],
        );

        // Case-insensitive dedup collapses ['Daft Punk', 'daft punk'] to single entry
        final caseDup = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'case-dup',
            sourcePath: '/music/daft.flac',
            relativePath: 'daft.flac',
            rawArtists: <String>['Daft Punk', 'daft punk'],
            rawTitle: 'Around the World',
          ),
          context: context,
        );
        expect(caseDup.reasons, isNot(contains('native_multi_value')));
        expect(
          caseDup.proposal!.artists.map((a) => a.name).toList(),
          equals(<String>['Daft Punk']),
        );

        // Known artists with &, /, x delimiters must be flagged as CANDIDATE_FOR_AI
        for (final known in const <String>[
          'Artist A & Artist B',
          'Artist C / Artist D',
          'Artist E x Artist F',
        ]) {
          final res = gate.evaluate(
            MetadataProbeItem(
              itemId: 'delim-$known',
              sourcePath: '/music/delim.flac',
              relativePath: 'delim.flac',
              rawArtist: known,
              rawTitle: 'Track',
            ),
            context: context,
          );
          expect(
            res.verdict,
            GateVerdict.candidateForAi,
            reason: 'Expected CANDIDATE_FOR_AI for known artist "$known"',
          );
          expect(res.reasons, contains('dirty_known_artist_delimiters'));
        }
      },
    );

    test(
      'Issue #9: supports full-width ＆ separator, full-width parens feat./CV/YouTube noise, single-artist CV noise, preserves trailing (Acoustic Ver.), and ignores - Topic in track titles',
      () {
        // 1. Full-width ＆ separator must NOT be classified as clean single artist
        final fullWidthAmpContext = KnownLibraryContext(
          artistNames: const <String>[
            '米津玄師＆宇多田ヒカル',
            '星野アイ',
            '星野アイ (CV: 高橋李依)',
            'Yo-Yo Ma',
          ],
        );
        final fullWidthAmp = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'fw-amp-1',
            sourcePath: '/music/collab.flac',
            relativePath: 'collab.flac',
            rawArtist: '米津玄師＆宇多田ヒカル',
            rawTitle: 'JANE DOE',
          ),
          context: fullWidthAmpContext,
        );
        expect(fullWidthAmp.verdict, GateVerdict.candidateForAi);
        expect(fullWidthAmp.reasons, contains('conservative_delimiter'));
        expect(fullWidthAmp.reasons, contains('dirty_known_artist_delimiters'));

        // Also when unknown:
        final fullWidthAmpUnknown = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'fw-amp-2',
            sourcePath: '/music/collab2.flac',
            relativePath: 'collab2.flac',
            rawArtist: '米津玄師＆宇多田ヒカル',
            rawTitle: 'JANE DOE',
          ),
        );
        expect(fullWidthAmpUnknown.verdict, GateVerdict.candidateForAi);
        expect(fullWidthAmpUnknown.reasons, contains('conservative_delimiter'));

        // 2. Full-width parentheses for feat. and YouTube noise
        final fullWidthFeat = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'fw-feat',
            sourcePath: '/music/yoru.flac',
            relativePath: 'yoru.flac',
            rawArtist: 'YOASOBI',
            rawTitle: '夜に駆ける（feat. 初音ミク）',
          ),
        );
        expect(fullWidthFeat.verdict, GateVerdict.candidateForAi);
        expect(fullWidthFeat.reasons, contains('title_has_feat'));
        expect(fullWidthFeat.proposal!.cleanedTitle, equals('夜に駆ける'));
        expect(
          fullWidthFeat.proposal!.artists.last,
          equals(
            const ProposedArtistCredit(
              name: '初音ミク',
              role: ArtistCreditRole.featured,
            ),
          ),
        );

        final fullWidthYtNoise = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'fw-yt',
            sourcePath: '/music/yoru_mv.flac',
            relativePath: 'yoru_mv.flac',
            rawArtist: 'YOASOBI',
            rawTitle: '夜に駆ける（Official Video）【MV】',
          ),
        );
        expect(fullWidthYtNoise.verdict, GateVerdict.candidateForAi);
        expect(fullWidthYtNoise.reasons, contains('youtube_noise'));
        expect(
          fullWidthYtNoise.proposal!.detectedNoisePhrases,
          equals(const <String>['（Official Video）', '【MV】']),
        );

        // 3. Single-artist parenthetical / CV: noise must NOT be clean even when known artist matches
        final cvWithBaseKnown = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'cv-1',
            sourcePath: '/music/ai.flac',
            relativePath: 'ai.flac',
            rawArtist: '星野アイ (CV: 高橋李依)',
            rawTitle: 'サインはB',
          ),
          context: KnownLibraryContext(artistNames: const <String>['星野アイ']),
        );
        expect(cvWithBaseKnown.verdict, GateVerdict.candidateForAi);
        expect(cvWithBaseKnown.reasons, contains('artist_bracket_noise'));

        final cvWithExactKnown = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'cv-2',
            sourcePath: '/music/ai2.flac',
            relativePath: 'ai2.flac',
            rawArtist: '星野アイ (CV: 高橋李依)',
            rawTitle: 'サインはB',
          ),
          context: fullWidthAmpContext,
        );
        expect(cvWithExactKnown.verdict, GateVerdict.candidateForAi);
        expect(
          cvWithExactKnown.reasons,
          contains('dirty_known_artist_delimiters'),
        );
        expect(cvWithExactKnown.reasons, contains('artist_bracket_noise'));

        final cvFullWidth = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'cv-3',
            sourcePath: '/music/ai3.flac',
            relativePath: 'ai3.flac',
            rawArtist: '星野アイ（CV：高橋李依）',
            rawTitle: 'サインはB',
          ),
        );
        expect(cvFullWidth.verdict, GateVerdict.candidateForAi);
        expect(cvFullWidth.reasons, contains('artist_bracket_noise'));

        // 4. Trailing feat. must NOT swallow trailing parenthetical version/edition suffix
        final acousticFeat = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'acoustic-feat',
            sourcePath: '/music/midnight.flac',
            relativePath: 'midnight.flac',
            rawArtist: 'M83',
            rawTitle: 'Midnight City feat. Aimer (Acoustic Ver.)',
          ),
        );
        expect(acousticFeat.verdict, GateVerdict.candidateForAi);
        expect(acousticFeat.reasons, contains('title_has_feat'));
        expect(
          acousticFeat.proposal!.cleanedTitle,
          equals('Midnight City (Acoustic Ver.)'),
        );
        expect(
          acousticFeat.proposal!.artists.last,
          equals(
            const ProposedArtistCredit(
              name: 'Aimer',
              role: ArtistCreditRole.featured,
            ),
          ),
        );

        // 5. Track titled 'Off - Topic' must NOT be falsely flagged as YouTube Topic noise
        final offTopicTitle = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'off-topic',
            sourcePath: '/music/off_topic.flac',
            relativePath: 'off_topic.flac',
            rawArtist: 'Yo-Yo Ma',
            rawTitle: 'Off - Topic',
          ),
          context: fullWidthAmpContext,
        );
        expect(offTopicTitle.verdict, GateVerdict.clean);
        expect(offTopicTitle.reasons, isNot(contains('youtube_noise')));
        expect(offTopicTitle.proposal!.detectedNoisePhrases, isEmpty);

        // Artist '- Topic' is still caught as YouTube noise
        final topicArtist = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'topic-artist',
            sourcePath: '/music/topic.flac',
            relativePath: 'topic.flac',
            rawArtist: 'Some Band - Topic',
            rawTitle: 'Off - Topic',
          ),
        );
        expect(topicArtist.verdict, GateVerdict.candidateForAi);
        expect(topicArtist.reasons, contains('youtube_noise'));
      },
    );

    test(
      'Audit #5: allows legitimate hyphenated artist Off-Topic while still flagging Some Band - Topic as youtube_noise',
      () {
        final context = KnownLibraryContext(
          artistNames: const <String>['Off-Topic', 'Some Band - Topic'],
        );

        final offTopicArtist = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'artist-off-topic',
            sourcePath: '/music/off_topic.flac',
            relativePath: 'off_topic.flac',
            rawArtist: 'Off-Topic',
            rawTitle: 'Clean Song',
          ),
          context: context,
        );
        expect(offTopicArtist.verdict, GateVerdict.clean);
        expect(offTopicArtist.reasons, contains('clean_known_artist'));
        expect(offTopicArtist.reasons, isNot(contains('youtube_noise')));

        final youtubeTopic = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'artist-yt-topic',
            sourcePath: '/music/yt_topic.flac',
            relativePath: 'yt_topic.flac',
            rawArtist: 'Some Band - Topic',
            rawTitle: 'Clean Song',
          ),
          context: context,
        );
        expect(youtubeTopic.verdict, GateVerdict.candidateForAi);
        expect(youtubeTopic.reasons, contains('youtube_noise'));
      },
    );

    test(
      'Audit #6: extracts bracket-prefixed featured artists, balances nested parentheses, and flags unextractable feat. titles',
      () {
        // 1. Bracket-prefixed artist name: (G)I-DLE
        final gidle = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'feat-gidle',
            sourcePath: '/music/gidle.flac',
            relativePath: 'gidle.flac',
            rawArtist: 'M83',
            rawTitle: 'Midnight City feat. (G)I-DLE',
          ),
        );
        expect(gidle.verdict, GateVerdict.candidateForAi);
        expect(gidle.reasons, contains('title_has_feat'));
        expect(gidle.proposal!.cleanedTitle, equals('Midnight City'));
        expect(
          gidle.proposal!.artists.last,
          equals(
            const ProposedArtistCredit(
              name: '(G)I-DLE',
              role: ArtistCreditRole.featured,
            ),
          ),
        );

        // 2. Square-bracket-prefixed artist name: [Alexandros]
        final alexandros = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'feat-alexandros',
            sourcePath: '/music/alexandros.flac',
            relativePath: 'alexandros.flac',
            rawArtist: 'Main Artist',
            rawTitle: 'Skyline feat. [Alexandros]',
          ),
        );
        expect(alexandros.verdict, GateVerdict.candidateForAi);
        expect(alexandros.reasons, contains('title_has_feat'));
        expect(alexandros.proposal!.cleanedTitle, equals('Skyline'));
        expect(
          alexandros.proposal!.artists.last,
          equals(
            const ProposedArtistCredit(
              name: '[Alexandros]',
              role: ArtistCreditRole.featured,
            ),
          ),
        );

        // 3. Nested parentheses in parenthetical feat.: Song (feat. Artist (JP))
        final nestedParen = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'feat-nested-paren',
            sourcePath: '/music/nested.flac',
            relativePath: 'nested.flac',
            rawArtist: 'Main Artist',
            rawTitle: 'Song (feat. Artist (JP))',
          ),
        );
        expect(nestedParen.verdict, GateVerdict.candidateForAi);
        expect(nestedParen.reasons, contains('title_has_feat'));
        expect(nestedParen.proposal!.cleanedTitle, equals('Song'));
        expect(
          nestedParen.proposal!.artists.last,
          equals(
            const ProposedArtistCredit(
              name: 'Artist (JP)',
              role: ArtistCreditRole.featured,
            ),
          ),
        );

        // 4. Unextractable feat. marker with known artist still escalates to AI
        final unextractable = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'feat-unextractable',
            sourcePath: '/music/unextractable.flac',
            relativePath: 'unextractable.flac',
            rawArtist: 'Yo-Yo Ma',
            rawTitle: 'Song (feat. Unclosed Artist',
          ),
          context: KnownLibraryContext(artistNames: const <String>['Yo-Yo Ma']),
        );
        expect(unextractable.verdict, GateVerdict.candidateForAi);
        expect(unextractable.reasons, contains('title_has_feat'));
      },
    );

    test(
      'M9: pure-Dart NFC normalization matches NFD Japanese dakuten/handakuten and Latin combining diacritics',
      () {
        final context = KnownLibraryContext(
          artistNames: <String>['ずっと真夜中でいいのに。', 'Björk'],
        );

        // NFD dakuten U+3099 in す+゛ and て+゛
        const nfdZutomayo = 'す\u3099っと真夜中て\u3099いいのに。';
        final r1 = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'm9-1',
            sourcePath: '/m/1.flac',
            relativePath: '1.flac',
            rawArtist: nfdZutomayo,
            rawTitle: '秒針を噛む',
          ),
          context: context,
        );
        expect(r1.verdict, equals(GateVerdict.clean));
        expect(r1.proposal!.artists.single.name, equals('ずっと真夜中でいいのに。'));

        // NFD Latin combining diaeresis o + U+0308
        const nfdBjork = 'Bjo\u0308rk';
        final r2 = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'm9-2',
            sourcePath: '/m/2.flac',
            relativePath: '2.flac',
            rawArtist: '$nfdBjork, Björk',
            rawTitle: 'Hyperballad',
          ),
          context: context,
        );
        expect(r2.reasons, contains('duplicate_tokens_folded'));
        expect(r2.proposal!.artists.length, equals(1));

        // Rule 1 dedup across NFC/NFD
        final r3 = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'm9-3',
            sourcePath: '/m/3.flac',
            relativePath: '3.flac',
            rawArtists: <String>[nfdBjork, 'Björk'],
            rawTitle: 'Jóga',
          ),
          context: context,
        );
        expect(r3.verdict, equals(GateVerdict.clean));
        expect(r3.proposal!.artists.length, equals(1));
      },
    );

    test(
      'M10: avoids false feat. splits on measurements/nouns, handles empty semicolon split, and unifies featured credit dedup/canonical matching',
      () {
        final context = KnownLibraryContext(
          artistNames: <String>['Main Artist', 'Guest Star'],
        );

        // "500 ft. Under" and "A Great Feat of Strength" must NOT be split as feat.
        final rFeet = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'm10-1',
            sourcePath: '/m/1.flac',
            relativePath: '1.flac',
            rawArtist: 'Main Artist',
            rawTitle: '500 ft. Under',
          ),
          context: context,
        );
        expect(rFeet.verdict, equals(GateVerdict.clean));
        expect(rFeet.reasons, isNot(contains('title_has_feat')));

        final rFeatNoun = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'm10-2',
            sourcePath: '/m/2.flac',
            relativePath: '2.flac',
            rawArtist: 'Main Artist',
            rawTitle: 'A Great Feat of Strength',
          ),
          context: context,
        );
        expect(rFeatNoun.verdict, equals(GateVerdict.clean));
        expect(rFeatNoun.reasons, isNot(contains('title_has_feat')));

        // Semicolon-only artist falls back to missing_artist_tag.
        final rEmptySemi = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'm10-3',
            sourcePath: '/m/3.flac',
            relativePath: '3.flac',
            rawArtist: ' ; ; ',
            rawTitle: 'Untitled',
          ),
          context: context,
        );
        expect(rEmptySemi.verdict, equals(GateVerdict.candidateForAi));
        expect(rEmptySemi.reasons, contains('missing_artist_tag'));

        // Rule 1 unified featured credit: skips featured artist already in rawArtists,
        // and applies canonical matching + composerHints to remaining featured artist.
        final rRule1 = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'm10-4',
            sourcePath: '/m/4.flac',
            relativePath: '4.flac',
            rawArtists: <String>['Main Artist', 'Second Artist'],
            rawTitle: 'Collab (feat. Main Artist) (feat. guest star)',
            composer: 'Guest Star',
          ),
          context: context,
        );
        final featured = rRule1.proposal!.artists
            .where((a) => a.role == ArtistCreditRole.featured)
            .toList();
        expect(featured.length, equals(1));
        expect(featured.single.name, equals('guest star'));
        expect(featured.single.matchedCanonicalName, equals('Guest Star'));
        expect(featured.single.isComposerHint, isTrue);
        expect(rRule1.proposal!.composerHints, contains('guest star'));
      },
    );

    test(
      'Audit: Hangul Jamo NFD matching and colliding raw alias keys preserve all distinct targets',
      () {
        // 1. Hangul Jamo NFD ('아이유' decomposed) matches NFC canonical artist.
        final hangulContext = KnownLibraryContext(
          artistNames: const <String>['아이유'],
        );
        const nfdIu = '아이유';
        final rHangul = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'hangul-nfd-1',
            sourcePath: '/m/iu.flac',
            relativePath: 'iu.flac',
            rawArtist: nfdIu,
            rawTitle: 'Blueming',
          ),
          context: hangulContext,
        );
        expect(rHangul.verdict, equals(GateVerdict.clean));
        expect(rHangul.reasons, contains('clean_known_artist'));
        expect(rHangul.proposal!.artists.single.name, equals('아이유'));

        // 2. Colliding raw alias keys (case/diacritic variants) merge and
        // deduplicate targets instead of overwriting, preserving ambiguity.
        final aliasContext = KnownLibraryContext(
          artistNames: const <String>['Artist Alpha', 'Artist Beta'],
          aliasesByAlias: const <String, List<String>>{
            'Café': <String>['Artist Alpha'],
            'Café': <String>['Artist Beta', 'artist alpha'],
            'CAFE': <String>['Artist Alpha'],
          },
        );
        final matches = aliasContext.matchAlias('café');
        expect(matches, equals(<String>['Artist Alpha', 'Artist Beta']));

        final rAmbiguous = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'alias-collide-1',
            sourcePath: '/m/cafe.flac',
            relativePath: 'cafe.flac',
            rawArtist: 'Café',
            rawTitle: 'Track 1',
          ),
          context: aliasContext,
        );
        expect(rAmbiguous.verdict, equals(GateVerdict.candidateForAi));
        expect(rAmbiguous.reasons, contains('ambiguous_alias'));
      },
    );

    test(
      'Wave 1D: missing title and classical composer-in-artist are never CLEAN; CJK feat. without space works without English noun false positives',
      () {
        final context = KnownLibraryContext(
          artistNames: const <String>[
            'Ludwig van Beethoven',
            'Yo-Yo Ma',
            'The Feat of Strength',
            'A Great Feat',
          ],
          aliasesByAlias: const <String, List<String>>{
            'Beethoven': <String>['Ludwig van Beethoven'],
            'Jay Chou': <String>['周杰倫'],
          },
        );

        // 1. Missing title in Rule 1, Rule 2a, and Rule 2b must NOT be CLEAN.
        final missingTitleRule1 = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'w1d-mt-1',
            sourcePath: '/m/1.flac',
            relativePath: '1.flac',
            rawArtists: <String>['Yo-Yo Ma', 'Ludwig van Beethoven'],
            rawTitle: '   ',
          ),
          context: context,
        );
        expect(missingTitleRule1.verdict, GateVerdict.candidateForAi);
        expect(missingTitleRule1.reasons, contains('missing_title_tag'));

        final missingTitleRule2a = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'w1d-mt-2a',
            sourcePath: '/m/2.flac',
            relativePath: '2.flac',
            rawArtist: 'Jay Chou',
          ),
          context: context,
        );
        expect(missingTitleRule2a.verdict, GateVerdict.candidateForAi);
        expect(missingTitleRule2a.reasons, contains('missing_title_tag'));

        final missingTitleRule2b = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'w1d-mt-2b',
            sourcePath: '/m/3.flac',
            relativePath: '3.flac',
            rawArtist: 'Yo-Yo Ma',
            rawTitle: '',
          ),
          context: context,
        );
        expect(missingTitleRule2b.verdict, GateVerdict.candidateForAi);
        expect(missingTitleRule2b.reasons, contains('missing_title_tag'));

        // 2. Classical composer-in-artist in Rule 1, Rule 2a, and Rule 2b must NOT be CLEAN.
        final composerRule2b = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'w1d-comp-2b',
            sourcePath: '/m/sym5.flac',
            relativePath: 'sym5.flac',
            rawArtist: 'Ludwig van Beethoven',
            rawTitle: 'Symphony No. 5',
            composer: 'Ludwig van Beethoven',
          ),
          context: context,
        );
        expect(composerRule2b.verdict, GateVerdict.candidateForAi);
        expect(composerRule2b.reasons, contains('composer_alias_hint'));

        final composerRule2a = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'w1d-comp-2a',
            sourcePath: '/m/sym9.flac',
            relativePath: 'sym9.flac',
            rawArtist: 'Beethoven',
            rawTitle: 'Symphony No. 9',
            composer: 'Beethoven',
          ),
          context: context,
        );
        expect(composerRule2a.verdict, GateVerdict.candidateForAi);
        expect(composerRule2a.reasons, contains('composer_alias_hint'));

        final composerRule1 = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'w1d-comp-1',
            sourcePath: '/m/cello.flac',
            relativePath: 'cello.flac',
            rawArtists: <String>['Ludwig van Beethoven', 'Yo-Yo Ma'],
            rawTitle: 'Cello Sonata No. 3',
            composer: 'Ludwig van Beethoven',
          ),
          context: context,
        );
        expect(composerRule1.verdict, GateVerdict.candidateForAi);
        expect(composerRule1.reasons, contains('composer_alias_hint'));

        // 3. CJK feat. / ft. without intervening space in artist and title.
        final cjkArtistFeat = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'w1d-cjk-artist-feat',
            sourcePath: '/m/faraway.flac',
            relativePath: 'faraway.flac',
            rawArtist: '周杰倫feat.費玉清',
            rawTitle: '千里之外',
          ),
        );
        expect(cjkArtistFeat.verdict, GateVerdict.candidateForAi);
        expect(cjkArtistFeat.reasons, contains('artist_has_feat'));

        final cjkTitleFeat = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'w1d-cjk-title-feat',
            sourcePath: '/m/yoru.flac',
            relativePath: 'yoru.flac',
            rawArtist: 'YOASOBI',
            rawTitle: '夜に駆けるfeat.初音ミク',
          ),
        );
        expect(cjkTitleFeat.verdict, GateVerdict.candidateForAi);
        expect(cjkTitleFeat.reasons, contains('title_has_feat'));
        expect(cjkTitleFeat.proposal!.cleanedTitle, equals('夜に駆ける'));
        expect(
          cjkTitleFeat.proposal!.artists.last,
          equals(
            const ProposedArtistCredit(
              name: '初音ミク',
              role: ArtistCreditRole.featured,
            ),
          ),
        );

        // 4. English noun "The Feat of..." must NOT trigger artist_has_feat or title_has_feat.
        final englishNounArtist = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'w1d-feat-noun-artist',
            sourcePath: '/m/noun1.flac',
            relativePath: 'noun1.flac',
            rawArtist: 'The Feat of Strength',
            rawTitle: 'The Feat of Champions',
          ),
          context: context,
        );
        expect(englishNounArtist.verdict, GateVerdict.clean);
        expect(englishNounArtist.reasons, isNot(contains('artist_has_feat')));
        expect(englishNounArtist.reasons, isNot(contains('title_has_feat')));

        final englishNounSolo = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'w1d-feat-noun-solo',
            sourcePath: '/m/noun2.flac',
            relativePath: 'noun2.flac',
            rawArtist: 'A Great Feat',
            rawTitle: 'Track 1',
          ),
          context: context,
        );
        expect(englishNounSolo.verdict, GateVerdict.clean);
        expect(englishNounSolo.reasons, isNot(contains('artist_has_feat')));
      },
    );

    test(
      'Wave 1C: eliminates O(N^2) ReDoS on large whitespace runs and quadratic substring allocations on repeated brackets',
      () {
        // Warm up JIT with representative whitespace and bracket inputs before measuring.
        final warmupSpaces = 'a${' ' * 2000}b';
        gate.evaluate(
          MetadataProbeItem(
            itemId: 'warmup',
            sourcePath: '/m/w.flac',
            relativePath: 'w.flac',
            rawArtist: warmupSpaces,
            rawTitle: 'Song (feat. Guest) $warmupSpaces',
          ),
        );

        final hugeSpaces = 'a${' ' * 50000}b';
        final swSpaces = Stopwatch()..start();
        final spaceResult = gate.evaluate(
          MetadataProbeItem(
            itemId: 'redos-spaces',
            sourcePath: '/m/spaces.flac',
            relativePath: 'spaces.flac',
            rawArtist: hugeSpaces,
            rawTitle: hugeSpaces,
          ),
        );
        swSpaces.stop();
        expect(spaceResult.verdict, GateVerdict.candidateForAi);
        expect(
          swSpaces.elapsedMilliseconds,
          lessThan(250),
          reason:
              'Whitespace ReDoS took ${swSpaces.elapsedMilliseconds}ms (expected < 250ms)',
        );

        final repeatedParens = '(' * 20000;
        final swParens = Stopwatch()..start();
        final parensResult = gate.evaluate(
          MetadataProbeItem(
            itemId: 'dos-parens',
            sourcePath: '/m/parens.flac',
            relativePath: 'parens.flac',
            rawArtist: 'Aimer',
            rawTitle: repeatedParens,
          ),
        );
        swParens.stop();
        expect(parensResult.verdict, GateVerdict.candidateForAi);
        expect(
          swParens.elapsedMilliseconds,
          lessThan(50),
          reason:
              'Repeated parens took ${swParens.elapsedMilliseconds}ms (expected < 50ms)',
        );

        final unbalancedFeatParens = '(feat. ' * 5000;
        final swUnbalanced = Stopwatch()..start();
        final unbalancedResult = gate.evaluate(
          MetadataProbeItem(
            itemId: 'dos-unbalanced-feat',
            sourcePath: '/m/unbalanced.flac',
            relativePath: 'unbalanced.flac',
            rawArtist: 'Aimer',
            rawTitle: unbalancedFeatParens,
          ),
        );
        swUnbalanced.stop();
        expect(unbalancedResult.reasons, contains('title_has_feat'));
        expect(
          swUnbalanced.elapsedMilliseconds,
          lessThan(100),
          reason:
              'Unbalanced feat parens took ${swUnbalanced.elapsedMilliseconds}ms',
        );

        // Unbalanced "(feat. " * N + ")" with a trailing closer must also stay O(N).
        final unbalancedTrailingClose = '${'(feat. ' * 8000})';
        final swTrailingClose = Stopwatch()..start();
        final trailingCloseResult = gate.evaluate(
          MetadataProbeItem(
            itemId: 'dos-unbalanced-trailing-close',
            sourcePath: '/m/unbalanced_close.flac',
            relativePath: 'unbalanced_close.flac',
            rawArtist: 'Aimer',
            rawTitle: unbalancedTrailingClose,
          ),
        );
        swTrailingClose.stop();
        expect(trailingCloseResult.reasons, contains('title_has_feat'));
        expect(
          swTrailingClose.elapsedMilliseconds,
          lessThan(150),
          reason:
              'Unbalanced feat parens with trailing ) took ${swTrailingClose.elapsedMilliseconds}ms',
        );

        // Multi-space valid feat. extraction and - Topic detection still work.
        final validMultiSpace = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'valid-multi-space',
            sourcePath: '/m/valid.flac',
            relativePath: 'valid.flac',
            rawArtist: 'Some Band   -   Topic',
            rawTitle: 'Track Name   (  feat.   Guest A  )',
          ),
        );
        expect(validMultiSpace.reasons, contains('youtube_noise'));
        expect(validMultiSpace.reasons, contains('title_has_feat'));
        expect(validMultiSpace.proposal!.cleanedTitle, equals('Track Name'));
        expect(
          validMultiSpace.proposal!.artists
              .where((a) => a.role == ArtistCreditRole.featured)
              .map((a) => a.name)
              .toList(),
          equals(<String>['Guest A']),
        );
      },
    );

    test('Rule 2a checks resolved canonical artist against composerTokens', () {
      const gate = DeterministicMetadataGate();
      final result = gate.evaluate(
        const MetadataProbeItem(
          itemId: 'rule2a-canonical-composer',
          sourcePath: '/m/symphony5.flac',
          relativePath: 'symphony5.flac',
          rawArtist: 'Beethoven',
          rawTitle: 'Symphony No. 5',
          composer: 'Ludwig van Beethoven',
        ),
        context: KnownLibraryContext(
          artistNames: const <String>['Ludwig van Beethoven'],
          aliasesByAlias: const <String, List<String>>{
            'Beethoven': <String>['Ludwig van Beethoven'],
          },
        ),
      );
      expect(result.verdict, equals(GateVerdict.candidateForAi));
      expect(result.reasons, contains('unique_alias_match'));
      expect(result.reasons, contains('composer_alias_hint'));
    });

    test(
      'M6: effectiveRawArtists falls back to rawArtist when rawArtists only contains whitespace',
      () {
        const item = MetadataProbeItem(
          itemId: 'm6-whitespace-artists',
          sourcePath: '/m/kind_of_blue.flac',
          relativePath: 'kind_of_blue.flac',
          rawArtist: 'Miles Davis',
          rawArtists: <String>['   ', ''],
          rawTitle: 'So What',
        );
        expect(item.effectiveRawArtists, equals(const <String>['Miles Davis']));
      },
    );

    test(
      'Review H1: KnownLibraryContext ignores NUL/BOM-only strings that normalize to empty',
      () {
        final context = KnownLibraryContext(
          artistNames: const <String>[
            '\u0000',
            '\uFEFF',
            '  \u0000  ',
            'Yo-Yo Ma',
          ],
          aliasesByAlias: const <String, List<String>>{
            'Jay': <String>['\u0000'],
            'Bob': <String>['\u0000', 'Bob Dylan'],
            '\u0000': <String>['Yo-Yo Ma'],
          },
        );
        expect(
          context.artistNames.toList(),
          equals(const <String>['Yo-Yo Ma']),
        );
        expect(context.matchAlias('Jay'), isEmpty);
        expect(context.matchAlias('Bob'), equals(const <String>['Bob Dylan']));
        expect(context.matchArtistName('\u0000'), isNull);

        final res = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'h1-bob',
            sourcePath: '/m/bob.flac',
            relativePath: 'bob.flac',
            rawArtist: 'Bob',
            rawTitle: 'Blowin in the Wind',
          ),
          context: context,
        );
        expect(res.verdict, equals(GateVerdict.clean));
        expect(res.reasons, contains('unique_alias_match'));
        expect(res.proposal!.artists.single.name, equals('Bob Dylan'));
      },
    );

    test(
      'Review H2: missing-artist branch populates composerHints, composer_alias_hint, matchedCanonicalName, and returns unmodifiable artists',
      () {
        final context = KnownLibraryContext(
          artistNames: const <String>['Ludwig van Beethoven'],
        );
        final res = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'h2-missing-artist',
            sourcePath: '/m/sym.flac',
            relativePath: 'sym.flac',
            rawTitle: 'Symphony (feat. Ludwig van Beethoven)',
            composer: 'Ludwig van Beethoven',
          ),
          context: context,
        );
        expect(res.verdict, equals(GateVerdict.candidateForAi));
        expect(
          res.reasons,
          containsAll(const <String>[
            'missing_artist_tag',
            'title_has_feat',
            'composer_alias_hint',
          ]),
        );
        expect(res.proposal, isNotNull);
        expect(
          res.proposal!.composerHints,
          equals(const <String>['Ludwig van Beethoven']),
        );
        expect(
          res.proposal!.artists.single.matchedCanonicalName,
          equals('Ludwig van Beethoven'),
        );
        expect(res.proposal!.artists.single.isComposerHint, isTrue);
        expect(
          () => res.proposal!.artists[0] = const ProposedArtistCredit(
            name: 'Mutated',
          ),
          throwsUnsupportedError,
        );
      },
    );

    test(
      'Review H3: preserves unique_alias_match with title feat./noise and resolves per-segment aliases/conflicts after semicolon split',
      () {
        final context = KnownLibraryContext(
          artistNames: const <String>['周杰倫', 'A-Lin', 'Artist A', 'Artist B'],
          aliasesByAlias: const <String, List<String>>{
            'Jay Chou': <String>['周杰倫'],
            'K.K.': <String>['Artist A', 'Artist B'],
            'Artist A': <String>['Artist B'],
          },
        );

        // Single alias with title feat. still resolves alias and checks canonical composer
        final aliasWithFeat = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'h3-alias-feat',
            sourcePath: '/m/jay_feat.flac',
            relativePath: 'jay_feat.flac',
            rawArtist: 'Jay Chou',
            rawTitle: 'Track (feat. Aimer)',
            composer: '周杰倫',
          ),
          context: context,
        );
        expect(aliasWithFeat.verdict, equals(GateVerdict.candidateForAi));
        expect(
          aliasWithFeat.reasons,
          containsAll(const <String>[
            'unique_alias_match',
            'title_has_feat',
            'composer_alias_hint',
          ]),
        );
        expect(aliasWithFeat.proposal!.artists.first.name, equals('周杰倫'));
        expect(
          aliasWithFeat.proposal!.artists.first.matchedCanonicalName,
          equals('周杰倫'),
        );
        expect(
          aliasWithFeat.proposal!.resolvedAliases,
          equals(const <String, String>{'Jay Chou': '周杰倫'}),
        );

        // Semicolon split resolves unique alias segment
        final semiUnique = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'h3-semi-unique',
            sourcePath: '/m/semi1.flac',
            relativePath: 'semi1.flac',
            rawArtist: 'Jay Chou; A-Lin',
            rawTitle: 'Duet',
          ),
          context: context,
        );
        expect(semiUnique.verdict, equals(GateVerdict.candidateForAi));
        expect(
          semiUnique.reasons,
          containsAll(const <String>[
            'explicit_semicolon_split',
            'unique_alias_match',
          ]),
        );
        expect(
          semiUnique.proposal!.artists.map((a) => a.name).toList(),
          equals(const <String>['周杰倫', 'A-Lin']),
        );
        expect(
          semiUnique.proposal!.resolvedAliases,
          equals(const <String, String>{'Jay Chou': '周杰倫'}),
        );

        // Semicolon split flags ambiguous alias segment
        final semiAmbiguous = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'h3-semi-ambig',
            sourcePath: '/m/semi2.flac',
            relativePath: 'semi2.flac',
            rawArtist: 'K.K.; A-Lin',
            rawTitle: 'Track',
          ),
          context: context,
        );
        expect(semiAmbiguous.verdict, equals(GateVerdict.candidateForAi));
        expect(
          semiAmbiguous.reasons,
          containsAll(const <String>[
            'explicit_semicolon_split',
            'ambiguous_alias',
          ]),
        );

        // Semicolon split flags canonical-vs-alias conflict segment
        final semiConflict = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'h3-semi-conflict',
            sourcePath: '/m/semi3.flac',
            relativePath: 'semi3.flac',
            rawArtist: 'Artist A; A-Lin',
            rawTitle: 'Track',
          ),
          context: context,
        );
        expect(semiConflict.verdict, equals(GateVerdict.candidateForAi));
        expect(
          semiConflict.reasons,
          containsAll(const <String>[
            'explicit_semicolon_split',
            'canonical_alias_conflict',
          ]),
        );
        expect(
          semiConflict.proposal!.artists.first.matchedCanonicalName,
          isNull,
        );
      },
    );

    test(
      'Review H4: avoids parenthetical feat/ft false positives on English phrases, numeric measurements, and empty (feat. )',
      () {
        final context = KnownLibraryContext(
          artistNames: const <String>['Main Artist'],
        );

        final featOfStrength = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'h4-feat-of',
            sourcePath: '/m/1.flac',
            relativePath: '1.flac',
            rawArtist: 'Main Artist',
            rawTitle: 'Song (Feat of Strength)',
          ),
          context: context,
        );
        expect(featOfStrength.verdict, equals(GateVerdict.clean));
        expect(featOfStrength.reasons, isNot(contains('title_has_feat')));
        expect(featOfStrength.proposal!.cleanedTitle, isNull);

        final ft500 = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'h4-ft-500',
            sourcePath: '/m/2.flac',
            relativePath: '2.flac',
            rawArtist: 'Main Artist',
            rawTitle: 'Song (ft. 500)',
          ),
          context: context,
        );
        expect(ft500.verdict, equals(GateVerdict.clean));
        expect(ft500.reasons, isNot(contains('title_has_feat')));
        expect(ft500.proposal!.cleanedTitle, isNull);

        final emptyFeat = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'h4-empty-feat',
            sourcePath: '/m/3.flac',
            relativePath: '3.flac',
            rawArtist: 'Main Artist',
            rawTitle: 'Song (feat. )',
          ),
          context: context,
        );
        expect(emptyFeat.verdict, equals(GateVerdict.candidateForAi));
        expect(emptyFeat.reasons, contains('title_has_feat'));
        expect(emptyFeat.proposal!.cleanedTitle, isNull);
        expect(
          emptyFeat.proposal!.artists.where(
            (a) => a.role == ArtistCreditRole.featured,
          ),
          isEmpty,
        );

        // Digit-prefixed real artist names like 2Pac / 50 Cent still extract
        final ft2pac = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'h4-ft-2pac',
            sourcePath: '/m/4.flac',
            relativePath: '4.flac',
            rawArtist: 'Main Artist',
            rawTitle: 'Song (ft. 2Pac)',
          ),
          context: context,
        );
        expect(ft2pac.verdict, equals(GateVerdict.candidateForAi));
        expect(ft2pac.reasons, contains('title_has_feat'));
        expect(ft2pac.proposal!.cleanedTitle, equals('Song'));
        expect(ft2pac.proposal!.artists.last.name, equals('2Pac'));
      },
    );

    test(
      'Review H5: extracts unspaced CJK featuring, avoids bare featuring and numeric ft. 2 false positives, and strips dangling separator before trailing feat.',
      () {
        final context = KnownLibraryContext(
          artistNames: const <String>['Main Artist'],
        );

        final cjkFeaturing = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'h5-cjk-featuring',
            sourcePath: '/m/1.flac',
            relativePath: '1.flac',
            rawArtist: 'YOASOBI',
            rawTitle: '夜に駆けるfeaturing初音ミク',
          ),
        );
        expect(cjkFeaturing.verdict, equals(GateVerdict.candidateForAi));
        expect(cjkFeaturing.reasons, contains('title_has_feat'));
        expect(cjkFeaturing.proposal!.cleanedTitle, equals('夜に駆ける'));
        expect(
          cjkFeaturing.proposal!.artists.last,
          equals(
            const ProposedArtistCredit(
              name: '初音ミク',
              role: ArtistCreditRole.featured,
            ),
          ),
        );

        final bareFeaturing = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'h5-bare-featuring',
            sourcePath: '/m/2.flac',
            relativePath: '2.flac',
            rawArtist: 'Main Artist',
            rawTitle: 'Song featuring',
          ),
          context: context,
        );
        expect(bareFeaturing.verdict, equals(GateVerdict.clean));
        expect(bareFeaturing.reasons, isNot(contains('title_has_feat')));

        final numericFt = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'h5-numeric-ft',
            sourcePath: '/m/3.flac',
            relativePath: '3.flac',
            rawArtist: 'Main Artist',
            rawTitle: 'Song ft. 2',
          ),
          context: context,
        );
        expect(numericFt.verdict, equals(GateVerdict.clean));
        expect(numericFt.reasons, isNot(contains('title_has_feat')));

        for (final rawTitle in const <String>[
          'Song - feat. Artist',
          'Song / feat. Artist',
          'Song, feat. Artist',
        ]) {
          final sepRes = gate.evaluate(
            MetadataProbeItem(
              itemId: 'h5-sep-$rawTitle',
              sourcePath: '/m/sep.flac',
              relativePath: 'sep.flac',
              rawArtist: 'Main Artist',
              rawTitle: rawTitle,
            ),
          );
          expect(
            sepRes.proposal!.cleanedTitle,
            equals('Song'),
            reason: rawTitle,
          );
          expect(
            sepRes.proposal!.artists.last.name,
            equals('Artist'),
            reason: rawTitle,
          );
        }
      },
    );

    test(
      'Review M1-M6 & L1-L3: noise span dedup, interleaved brackets, composerHints consistency, Rule 1 dirty known guard, semicolon duplicate folding, known band composer, punctuation spacing, en-dash Topic, and C.V.',
      () {
        // M1: Parenthesized Official Music Video is reported once, not twice
        final ytSingle = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'm1-yt-dedup',
            sourcePath: '/m/yt.flac',
            relativePath: 'yt.flac',
            rawArtist: 'Artist',
            rawTitle: 'Song (Official Music Video)',
          ),
        );
        expect(
          ytSingle.proposal!.detectedNoisePhrases,
          equals(const <String>['(Official Music Video)']),
        );

        // M2: Interleaved brackets do not corrupt cleanedTitle or artist name
        final interleaved = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'm2-interleaved',
            sourcePath: '/m/int.flac',
            relativePath: 'int.flac',
            rawArtist: 'Main Artist',
            rawTitle: 'Song (feat. A [B)]',
          ),
        );
        expect(interleaved.verdict, equals(GateVerdict.candidateForAi));
        expect(interleaved.reasons, contains('title_has_feat'));
        expect(interleaved.proposal!.cleanedTitle, isNull);

        // Valid nested cross-family brackets still work
        final nestedCross = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'm2-nested-cross',
            sourcePath: '/m/nc.flac',
            relativePath: 'nc.flac',
            rawArtist: 'Main Artist',
            rawTitle: 'Song [Remix (feat. A)]',
          ),
        );
        expect(nestedCross.proposal!.cleanedTitle, equals('Song [Remix]'));
        expect(nestedCross.proposal!.artists.last.name, equals('A'));

        // M3: composerHints consistently stores credit name across Rule 1 and Rule 2a
        final compCtx = KnownLibraryContext(
          artistNames: const <String>['Ludwig van Beethoven', 'Yo-Yo Ma'],
          aliasesByAlias: const <String, List<String>>{
            'Beethoven': <String>['Ludwig van Beethoven'],
          },
        );
        final compRule1 = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'm3-comp-r1',
            sourcePath: '/m/c1.flac',
            relativePath: 'c1.flac',
            rawArtists: <String>['Beethoven', 'Yo-Yo Ma'],
            rawTitle: 'Sonata',
            composer: 'Beethoven',
          ),
          context: compCtx,
        );
        final compRule2a = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'm3-comp-r2a',
            sourcePath: '/m/c2.flac',
            relativePath: 'c2.flac',
            rawArtist: 'Beethoven',
            rawTitle: 'Sonata',
            composer: 'Beethoven',
          ),
          context: compCtx,
        );
        expect(
          compRule1.proposal!.composerHints,
          equals(const <String>['Ludwig van Beethoven']),
        );
        expect(
          compRule2a.proposal!.composerHints,
          equals(const <String>['Ludwig van Beethoven']),
        );

        // M4: Rule 1 still escalates known artists containing ;, feat., duplicates, or CV:
        final dirtyKnownCtx = KnownLibraryContext(
          artistNames: const <String>[
            'A; B',
            'A feat. B',
            '星野アイ (CV: 高橋李依)',
            'Clean Artist',
          ],
        );
        for (final badEntry in const <String>[
          'A; B',
          'A feat. B',
          '星野アイ (CV: 高橋李依)',
        ]) {
          final r = gate.evaluate(
            MetadataProbeItem(
              itemId: 'm4-$badEntry',
              sourcePath: '/m/dirty.flac',
              relativePath: 'dirty.flac',
              rawArtists: <String>[badEntry, 'Clean Artist'],
              rawTitle: 'Song',
            ),
            context: dirtyKnownCtx,
          );
          expect(
            r.verdict,
            equals(GateVerdict.candidateForAi),
            reason: badEntry,
          );
          expect(
            r.reasons,
            contains('dirty_native_multi_value_entry'),
            reason: badEntry,
          );
        }

        // M5: Semicolon split per-part duplicate folding records duplicate_tokens_folded
        // without spurious conservative_delimiter
        final semiFold = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'm5-semi-fold',
            sourcePath: '/m/sf.flac',
            relativePath: 'sf.flac',
            rawArtist: 'Artist A, Artist A; Artist B',
            rawTitle: 'Song',
          ),
        );
        expect(
          semiFold.proposal!.artists.map((a) => a.name).toList(),
          equals(const <String>['Artist A', 'Artist B']),
        );
        expect(semiFold.reasons, contains('duplicate_tokens_folded'));
        expect(semiFold.reasons, isNot(contains('conservative_delimiter')));

        // M6: Known band name in composer is not split on comma
        final bandCtx = KnownLibraryContext(
          artistNames: const <String>['Earth', 'Earth, Wind & Fire'],
        );
        final bandComp = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'm6-band-comp',
            sourcePath: '/m/earth.flac',
            relativePath: 'earth.flac',
            rawArtist: 'Earth',
            rawTitle: 'Solo Track',
            composer: 'Earth, Wind & Fire',
          ),
          context: bandCtx,
        );
        expect(bandComp.verdict, equals(GateVerdict.clean));
        expect(bandComp.reasons, isNot(contains('composer_alias_hint')));

        // L1: Parenthetical removal avoids spurious spaces before punctuation / full-width brackets
        final cjkSpacing = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'l1-cjk-spacing',
            sourcePath: '/m/cjk.flac',
            relativePath: 'cjk.flac',
            rawArtist: 'Artist',
            rawTitle: '曲名（feat. 歌手）（Live）',
          ),
        );
        expect(cjkSpacing.proposal!.cleanedTitle, equals('曲名（Live）'));

        final commaSpacing = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'l1-comma-spacing',
            sourcePath: '/m/comma.flac',
            relativePath: 'comma.flac',
            rawArtist: 'Artist',
            rawTitle: 'Song (feat. A), Vol. 2',
          ),
        );
        expect(commaSpacing.proposal!.cleanedTitle, equals('Song, Vol. 2'));

        // L2: En-dash Topic and Topic with trailing bracket noise
        final enDashTopic = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'l2-endash-topic',
            sourcePath: '/m/t1.flac',
            relativePath: 't1.flac',
            rawArtist: 'Artist – Topic',
            rawTitle: 'Song',
          ),
        );
        expect(enDashTopic.reasons, contains('youtube_noise'));

        final topicWithBracket = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'l2-topic-bracket',
            sourcePath: '/m/t2.flac',
            relativePath: 't2.flac',
            rawArtist: 'Artist - Topic (Official Audio)',
            rawTitle: 'Song',
          ),
        );
        expect(
          topicWithBracket.proposal!.detectedNoisePhrases,
          containsAll(const <String>['- Topic', '(Official Audio)']),
        );

        // L3: C.V. dotted variant
        final dottedCv = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'l3-dotted-cv',
            sourcePath: '/m/cv.flac',
            relativePath: 'cv.flac',
            rawArtist: '星野アイ C.V. 高橋李依',
            rawTitle: 'サインはB',
          ),
        );
        expect(dottedCv.reasons, contains('artist_bracket_noise'));
      },
    );

    test(
      'Review L4: public API coverage and ArtistCreditRole contract parity with ArtistRoleConstants',
      () {
        // 1:1 parity with ArtistRoleConstants.orderedRoles
        expect(
          ArtistCreditRole.values.map((r) => r.name).toList(),
          equals(ArtistRoleConstants.orderedRoles),
        );

        // ArtistCreditRole.tryParse
        expect(
          ArtistCreditRole.tryParse('main'),
          equals(ArtistCreditRole.main),
        );
        expect(
          ArtistCreditRole.tryParse('  FEATURED  '),
          equals(ArtistCreditRole.featured),
        );
        expect(
          ArtistCreditRole.tryParse('engineer'),
          equals(ArtistCreditRole.engineer),
        );
        expect(ArtistCreditRole.tryParse('unknown'), isNull);
        expect(ArtistCreditRole.tryParse(''), isNull);

        // ProposedArtistCredit ==, hashCode, toString
        const c1 = ProposedArtistCredit(
          name: 'Aimer',
          role: ArtistCreditRole.featured,
          isComposerHint: true,
          matchedCanonicalName: 'Aimer',
        );
        const c2 = ProposedArtistCredit(
          name: 'Aimer',
          role: ArtistCreditRole.featured,
          isComposerHint: true,
          matchedCanonicalName: 'Aimer',
        );
        const c3 = ProposedArtistCredit(name: 'Aimer');
        expect(c1, equals(c2));
        expect(c1.hashCode, equals(c2.hashCode));
        expect(c1, isNot(equals(c3)));
        expect(c1.toString(), contains('Aimer'));
        expect(c1.toString(), contains('featured'));

        // KnownLibraryContext.empty and getters
        expect(KnownLibraryContext.empty.artistNames, isEmpty);
        expect(KnownLibraryContext.empty.normalizedAliases, isEmpty);
        expect(KnownLibraryContext.empty.albums, isEmpty);
        expect(KnownLibraryContext.empty.works, isEmpty);

        final ctx = KnownLibraryContext(
          artistNames: const <String>['Yo-Yo Ma'],
          aliasesByAlias: const <String, List<String>>{
            'Jay Chou': <String>['周杰倫'],
          },
          albums: const <String>['  Album A  ', ''],
          works: const <String>['\u3000Work 1\u3000'],
        );
        expect(ctx.albums, equals(const <String>['Album A']));
        expect(ctx.works, equals(const <String>['Work 1']));
        expect(ctx.normalizedAliases.keys, contains('jay chou'));

        // evaluateBatch and GateEvaluationResult.isClean
        final batch = gate.evaluateBatch(const <MetadataProbeItem>[
          MetadataProbeItem(
            itemId: 'b1',
            sourcePath: '/m/1.flac',
            relativePath: '1.flac',
            rawArtist: 'Yo-Yo Ma',
            rawTitle: 'Suite',
          ),
          MetadataProbeItem(
            itemId: 'b2',
            sourcePath: '/m/2.flac',
            relativePath: '2.flac',
            rawArtist: 'Unknown Artist',
            rawTitle: 'Track',
          ),
        ], context: ctx);
        expect(batch.length, equals(2));
        expect(batch[0].isClean, isTrue);
        expect(batch[1].isClean, isFalse);
      },
    );

    test(
      'Stage 2 H1: NUL-only strings are ignored in effectiveRawArtists, rawArtists, rawArtist, and rawTitle',
      () {
        final context = KnownLibraryContext(
          artistNames: const <String>['Jay Chou'],
        );

        const nulFallbackItem = MetadataProbeItem(
          itemId: 's2-nul-fallback',
          sourcePath: '/m/1.flac',
          relativePath: '1.flac',
          rawArtist: 'Jay Chou',
          rawArtists: <String>['\u0000', '   '],
          rawTitle: 'Song',
        );
        expect(
          nulFallbackItem.effectiveRawArtists,
          equals(const <String>['Jay Chou']),
        );

        // NUL entry alongside valid artist in rawArtists must not trigger native_multi_value
        final nulInMulti = gate.evaluate(
          const MetadataProbeItem(
            itemId: 's2-nul-multi',
            sourcePath: '/m/2.flac',
            relativePath: '2.flac',
            rawArtists: <String>['\u0000', 'Jay Chou'],
            rawTitle: 'Song',
          ),
          context: context,
        );
        expect(nulInMulti.itemId, equals('s2-nul-multi'));
        expect(nulInMulti.reasons, isNot(contains('native_multi_value')));
        expect(
          nulInMulti.proposal!.artists.map((a) => a.name).toList(),
          equals(const <String>['Jay Chou']),
        );

        // NUL-only title must emit missing_title_tag and never be CLEAN
        final nulTitle = gate.evaluate(
          const MetadataProbeItem(
            itemId: 's2-nul-title',
            sourcePath: '/m/3.flac',
            relativePath: '3.flac',
            rawArtist: 'Jay Chou',
            rawTitle: '\u0000',
          ),
          context: context,
        );
        expect(nulTitle.verdict, equals(GateVerdict.candidateForAi));
        expect(nulTitle.reasons, contains('missing_title_tag'));

        // NUL-only artist must emit missing_artist_tag
        final nulArtist = gate.evaluate(
          const MetadataProbeItem(
            itemId: 's2-nul-artist',
            sourcePath: '/m/4.flac',
            relativePath: '4.flac',
            rawArtist: '\u0000',
            rawTitle: 'Song',
          ),
          context: context,
        );
        expect(nulArtist.verdict, equals(GateVerdict.candidateForAi));
        expect(nulArtist.reasons, contains('missing_artist_tag'));
      },
    );

    test(
      'Stage 2 M1-M3 & L1-L2: nested duplicate folding, numeric ft. suffix parity, repeated dangling separators, marker-only title, alias with youtube_noise, itemId propagation, and O(N) noise dedup',
      () {
        final context = KnownLibraryContext(
          artistNames: const <String>['Jay Chou', '周杰倫'],
          aliasesByAlias: const <String, List<String>>{
            'Jay': <String>['周杰倫'],
          },
        );

        // M1: Nested duplicate folding A, A; A, A -> A
        final nestedDup = gate.evaluate(
          const MetadataProbeItem(
            itemId: 's2-m1-nested',
            sourcePath: '/m/1.flac',
            relativePath: '1.flac',
            rawArtist: 'A, A; A, A',
            rawTitle: 'Song',
          ),
        );
        expect(nestedDup.reasons, contains('duplicate_tokens_folded'));
        expect(nestedDup.reasons, isNot(contains('conservative_delimiter')));
        expect(
          nestedDup.proposal!.artists.map((a) => a.name).toList(),
          equals(const <String>['A']),
        );

        // M2: Numeric ft. followed by (Remix) or - Remix must not false-positive
        final ftRemixParen = gate.evaluate(
          const MetadataProbeItem(
            itemId: 's2-m2-paren',
            sourcePath: '/m/2.flac',
            relativePath: '2.flac',
            rawArtist: 'Jay Chou',
            rawTitle: 'Song ft. 2.0 (Remix)',
          ),
          context: context,
        );
        expect(ftRemixParen.verdict, equals(GateVerdict.clean));
        expect(ftRemixParen.reasons, isNot(contains('title_has_feat')));

        final ftRemixDash = gate.evaluate(
          const MetadataProbeItem(
            itemId: 's2-m2-dash',
            sourcePath: '/m/3.flac',
            relativePath: '3.flac',
            rawArtist: 'Jay Chou',
            rawTitle: 'Song ft 500 - Remix',
          ),
          context: context,
        );
        expect(ftRemixDash.verdict, equals(GateVerdict.clean));
        expect(ftRemixDash.reasons, isNot(contains('title_has_feat')));

        // M3: Repeated dangling separators and marker-only title -> null cleanedTitle
        final multiDash = gate.evaluate(
          const MetadataProbeItem(
            itemId: 's2-m3-dash',
            sourcePath: '/m/4.flac',
            relativePath: '4.flac',
            rawArtist: 'Jay Chou',
            rawTitle: 'Song - - feat. Artist',
          ),
        );
        expect(multiDash.proposal!.cleanedTitle, equals('Song'));
        expect(multiDash.proposal!.artists.last.name, equals('Artist'));

        final markerOnlyParen = gate.evaluate(
          const MetadataProbeItem(
            itemId: 's2-m3-empty-paren',
            sourcePath: '/m/5.flac',
            relativePath: '5.flac',
            rawArtist: 'Jay Chou',
            rawTitle: '(feat. Artist)',
          ),
        );
        expect(markerOnlyParen.proposal!.cleanedTitle, isNull);
        expect(markerOnlyParen.proposal!.artists.last.name, equals('Artist'));

        // L2: Unique alias blocked solely by youtube_noise
        final aliasNoise = gate.evaluate(
          const MetadataProbeItem(
            itemId: 's2-l2-alias-noise',
            sourcePath: '/m/6.flac',
            relativePath: '6.flac',
            rawArtist: 'Jay',
            rawTitle: 'Song (Official Video)',
          ),
          context: context,
        );
        expect(aliasNoise.itemId, equals('s2-l2-alias-noise'));
        expect(aliasNoise.verdict, equals(GateVerdict.candidateForAi));
        expect(
          aliasNoise.reasons,
          containsAll(const <String>['youtube_noise', 'unique_alias_match']),
        );
        expect(aliasNoise.proposal!.artists.single.name, equals('周杰倫'));

        // L1: O(N) noise dedup on thousands of repeated noise tags
        final manyMv = List<String>.filled(4000, '(MV)').join(' ');
        final sw = Stopwatch()..start();
        final manyMvRes = gate.evaluate(
          MetadataProbeItem(
            itemId: 's2-l1-mv',
            sourcePath: '/m/7.flac',
            relativePath: '7.flac',
            rawArtist: 'Jay Chou',
            rawTitle: manyMv,
          ),
          context: context,
        );
        sw.stop();
        expect(
          manyMvRes.proposal!.detectedNoisePhrases,
          equals(const <String>['(MV)']),
        );
        expect(sw.elapsedMilliseconds, lessThan(150));
      },
    );

    test(
      'Audit remediation: linear-time dangling separator stripping, collapsed alias composer hint, immutable Rule 2 lists, and numeric ft. parity',
      () {
        // Finding 1 (HIGH): No catastrophic backtracking on trailing separator runs
        final redosTitle = '${'-' * 40}x feat. Artist';
        final sw = Stopwatch()..start();
        final redosRes = gate.evaluate(
          MetadataProbeItem(
            itemId: 'audit-f1-redos',
            sourcePath: '/m/redos.flac',
            relativePath: 'redos.flac',
            rawArtist: 'Some Artist',
            rawTitle: redosTitle,
          ),
        );
        sw.stop();
        expect(sw.elapsedMilliseconds, lessThan(50));
        expect(redosRes.proposal!.cleanedTitle, equals('${'-' * 40}x'));
        expect(redosRes.proposal!.artists.last.name, equals('Artist'));

        final hugeRedosTitle = '${'-' * 20000}x feat. Artist';
        final swHuge = Stopwatch()..start();
        final hugeRedosRes = gate.evaluate(
          MetadataProbeItem(
            itemId: 'audit-f1-redos-huge',
            sourcePath: '/m/redos_huge.flac',
            relativePath: 'redos_huge.flac',
            rawArtist: 'Some Artist',
            rawTitle: hugeRedosTitle,
          ),
        );
        swHuge.stop();
        expect(swHuge.elapsedMilliseconds, lessThan(50));
        expect(hugeRedosRes.proposal!.cleanedTitle, equals('${'-' * 20000}x'));

        // Finding 2 (MEDIUM): Collapsed alias upgrades existing canonical credit isComposerHint
        final composerCtx = KnownLibraryContext(
          artistNames: const <String>['周杰倫', 'Yo-Yo Ma'],
          aliasesByAlias: const <String, List<String>>{
            'Jay Chou': <String>['周杰倫'],
          },
        );
        final rule1Collapsed = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'audit-f2-r1',
            sourcePath: '/m/r1.flac',
            relativePath: 'r1.flac',
            rawArtists: <String>['周杰倫', 'Jay Chou'],
            rawTitle: '晴天',
            composer: 'Jay Chou',
          ),
          context: composerCtx,
        );
        expect(rule1Collapsed.verdict, equals(GateVerdict.candidateForAi));
        expect(rule1Collapsed.reasons, contains('composer_alias_hint'));
        expect(rule1Collapsed.proposal!.composerHints, equals(<String>['周杰倫']));
        expect(rule1Collapsed.proposal!.artists.single.name, equals('周杰倫'));
        expect(rule1Collapsed.proposal!.artists.single.isComposerHint, isTrue);

        final rule3Collapsed = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'audit-f2-r3',
            sourcePath: '/m/r3.flac',
            relativePath: 'r3.flac',
            rawArtist: '周杰倫; Jay Chou',
            rawTitle: '晴天',
            composer: 'Jay Chou',
          ),
          context: composerCtx,
        );
        expect(rule3Collapsed.verdict, equals(GateVerdict.candidateForAi));
        expect(rule3Collapsed.reasons, contains('composer_alias_hint'));
        expect(rule3Collapsed.proposal!.composerHints, equals(<String>['周杰倫']));
        expect(rule3Collapsed.proposal!.artists.single.name, equals('周杰倫'));
        expect(rule3Collapsed.proposal!.artists.single.isComposerHint, isTrue);

        // Finding 3 (LOW): Rule 2a and Rule 2b return unmodifiable lists
        final r2aRes = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'audit-f3-r2a',
            sourcePath: '/m/r2a.flac',
            relativePath: 'r2a.flac',
            rawArtist: 'Jay Chou',
            rawTitle: '晴天',
            composer: 'Jay Chou',
          ),
          context: composerCtx,
        );
        expect(
          () => r2aRes.proposal!.artists.add(
            const ProposedArtistCredit(name: 'Injected'),
          ),
          throwsUnsupportedError,
        );
        expect(
          () => r2aRes.proposal!.composerHints.add('Injected'),
          throwsUnsupportedError,
        );

        final r2bRes = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'audit-f3-r2b',
            sourcePath: '/m/r2b.flac',
            relativePath: 'r2b.flac',
            rawArtist: 'Yo-Yo Ma',
            rawTitle: 'Suite',
            composer: 'Yo-Yo Ma',
          ),
          context: composerCtx,
        );
        expect(
          () => r2bRes.proposal!.artists.add(
            const ProposedArtistCredit(name: 'Injected'),
          ),
          throwsUnsupportedError,
        );
        expect(
          () => r2bRes.proposal!.composerHints.add('Injected'),
          throwsUnsupportedError,
        );

        // Finding 4 (LOW): Parenthetical numeric ft. parity & trailing ft. after numeric ft.
        final parenNumFt = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'audit-f4-paren',
            sourcePath: '/m/f4p.flac',
            relativePath: 'f4p.flac',
            rawArtist: 'Yo-Yo Ma',
            rawTitle: 'Song (ft. 500 - Remix)',
          ),
          context: composerCtx,
        );
        expect(parenNumFt.verdict, equals(GateVerdict.clean));
        expect(parenNumFt.reasons, isNot(contains('title_has_feat')));

        final trailingAfterNumFt = gate.evaluate(
          const MetadataProbeItem(
            itemId: 'audit-f4-trailing',
            sourcePath: '/m/f4t.flac',
            relativePath: 'f4t.flac',
            rawArtist: 'Yo-Yo Ma',
            rawTitle: 'Song ft. 2 (Remix) feat. Aimer',
          ),
          context: composerCtx,
        );
        expect(trailingAfterNumFt.verdict, equals(GateVerdict.candidateForAi));
        expect(trailingAfterNumFt.reasons, contains('title_has_feat'));
        expect(
          trailingAfterNumFt.proposal!.cleanedTitle,
          equals('Song ft. 2 (Remix)'),
        );
        expect(
          trailingAfterNumFt.proposal!.artists
              .where((a) => a.role == ArtistCreditRole.featured)
              .map((a) => a.name)
              .toList(),
          equals(<String>['Aimer']),
        );
      },
    );
  });
}
