// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:ui/features/import/metadata_parser_models.dart';
import 'package:ui/features/metadata_engine/deterministic_metadata_gate.dart';
import 'package:ui/features/metadata_engine/llm_metadata_parser_service.dart';

MetadataProbeItem _probe({
  String itemId = 'track-1',
  String sourcePath = '/music/01.flac',
  String relativePath = '01.flac',
  String? rawArtist = 'Raw Artist',
  List<String> rawArtists = const <String>[],
  String? rawTitle = 'Raw Title',
  String? rawAlbum = 'Raw Album',
  String? albumArtist,
  String? composer,
  int? trackNumber = 1,
}) {
  return MetadataProbeItem(
    itemId: itemId,
    sourcePath: sourcePath,
    relativePath: relativePath,
    rawArtist: rawArtist,
    rawArtists: rawArtists,
    rawTitle: rawTitle,
    rawAlbum: rawAlbum,
    albumArtist: albumArtist,
    composer: composer,
    trackNumber: trackNumber,
  );
}

GateEvaluationResult _gate({
  String itemId = 'track-1',
  GateVerdict verdict = GateVerdict.clean,
  DeterministicProposal? proposal,
}) {
  return GateEvaluationResult(
    itemId: itemId,
    verdict: verdict,
    reasons: const <String>[],
    proposal: proposal,
  );
}

void main() {
  group('MetadataParseScope', () {
    test('exposes human-readable labels for all scopes', () {
      expect(MetadataParseScope.all.label, 'All Tracks');
      expect(MetadataParseScope.selectedOnly.label, 'Selected Only');
      expect(
        MetadataParseScope.tier0AmbiguousOnly.label,
        'Tier 0 Ambiguous Only',
      );
    });
  });

  group('AliasApprovalItem', () {
    test('copyWith updates fields and supports clearing note to null', () {
      final item = AliasApprovalItem(
        aliasName: '周杰倫',
        canonicalArtistName: 'Jay Chou',
        source: 'llm_confirmed',
        note: 'Initial note',
        approved: true,
      );

      final updated = item.copyWith(approved: false, note: 'Updated');
      expect(updated.aliasName, '周杰倫');
      expect(updated.canonicalArtistName, 'Jay Chou');
      expect(updated.source, 'llm_confirmed');
      expect(updated.note, 'Updated');
      expect(updated.approved, isFalse);

      final cleared = updated.copyWith(clearNote: true);
      expect(cleared.note, isNull);
    });
  });

  group('MetadataProposalDraft mutability & defensive copying', () {
    test(
      'constructor defensively copies unmodifiable lists and AliasApprovalItem instances',
      () {
        final callerAlias = AliasApprovalItem(
          aliasName: 'A',
          canonicalArtistName: 'Artist A',
          approved: true,
        );
        final draft = MetadataProposalDraft(
          probeItem: _probe(),
          gateResult: _gate(),
          artists: const <ProposedArtistCredit>[
            ProposedArtistCredit(name: 'Artist A'),
          ],
          aliasApprovals: List<AliasApprovalItem>.unmodifiable([callerAlias]),
          warnings: const <String>[],
        );

        callerAlias.approved = false;
        expect(draft.aliasApprovals.single.approved, isTrue);

        expect(
          () => draft.artists.add(const ProposedArtistCredit(name: 'Artist B')),
          returnsNormally,
        );
        expect(
          () => draft.aliasApprovals.add(
            AliasApprovalItem(aliasName: 'B', canonicalArtistName: 'Artist B'),
          ),
          returnsNormally,
        );
        expect(() => draft.warnings.add('warn'), returnsNormally);
      },
    );

    test(
      'fromTier0 and revertToRawTag initialize mutable warnings and restore raw fields',
      () {
        final probe = _probe(
          rawArtist: 'Raw Artist',
          rawTitle: 'Original Title',
          rawAlbum: 'Original Album',
          trackNumber: 4,
        );
        final draft = MetadataProposalDraft.fromTier0(
          probeItem: probe,
          gateResult: _gate(),
        );

        expect(() => draft.warnings.add('tier0 warning'), returnsNormally);
        expect(draft.warnings, ['tier0 warning']);

        draft.applyAiProposal(
          const ParsedMetadataProposal(
            itemId: 'track-1',
            title: 'AI Title',
            album: 'AI Album',
            work: 'AI Work',
            trackNumber: 9,
            artists: <ProposedArtistCredit>[
              ProposedArtistCredit(name: 'Canonical Artist'),
            ],
            confidence: 0.92,
            reasoning: 'Normalized by AI',
            warnings: <String>['ai warning'],
          ),
        );
        draft.isManuallyEdited = true;

        draft.revertToRawTag();
        expect(draft.title, 'Original Title');
        expect(draft.album, 'Original Album');
        expect(draft.work, isNull);
        expect(draft.trackNumber, 4);
        expect(draft.artists, [const ProposedArtistCredit(name: 'Raw Artist')]);
        expect(draft.aliasApprovals, isEmpty);
        expect(draft.isFromAi, isFalse);
        expect(draft.isManuallyEdited, isFalse);
        expect(draft.confidence, isNull);
        expect(draft.aiReasoning, isNull);
        expect(draft.warnings, isEmpty);
        expect(
          () => draft.warnings.add('post-revert warning'),
          returnsNormally,
        );
        expect(draft.warnings, ['post-revert warning']);
      },
    );

    test('snapshot creates a detached deep copy isolated from mutations', () {
      final draft = MetadataProposalDraft(
        probeItem: _probe(),
        gateResult: _gate(),
        title: 'Title',
        artists: [const ProposedArtistCredit(name: 'Jay Chou')],
        aliasApprovals: [
          AliasApprovalItem(
            aliasName: '周杰倫',
            canonicalArtistName: 'Jay Chou',
            approved: true,
          ),
        ],
        warnings: ['w1'],
      );

      final snap = draft.snapshot();
      draft.title = 'Mutated';
      draft.artists.add(const ProposedArtistCredit(name: 'Other'));
      draft.aliasApprovals.first.approved = false;
      draft.warnings.add('w2');

      expect(snap.title, 'Title');
      expect(snap.artists.length, 1);
      expect(snap.aliasApprovals.first.approved, isTrue);
      expect(snap.warnings, ['w1']);
    });
  });

  group('MetadataProposalDraft.fromTier0 & alias detection', () {
    test(
      'skips candidate aliases already resolved by Tier 0 known context',
      () {
        final probe = _probe(rawArtist: '周杰倫', rawTitle: '七里香');
        final gate = _gate(
          verdict: GateVerdict.clean,
          proposal: const DeterministicProposal(
            artists: <ProposedArtistCredit>[
              ProposedArtistCredit(
                name: 'Jay Chou',
                matchedCanonicalName: 'Jay Chou',
              ),
            ],
            resolvedAliases: <String, String>{'周杰倫': 'Jay Chou'},
          ),
        );

        final draft = MetadataProposalDraft.fromTier0(
          probeItem: probe,
          gateResult: gate,
        );

        expect(draft.aliasApprovals, isEmpty);
      },
    );

    test(
      'proposes heuristic import alias when Tier 0 changes raw artist without known alias',
      () {
        final probe = _probe(
          rawArtist: 'Jay Chou (Official)',
          rawTitle: 'Song',
        );
        final gate = _gate(
          verdict: GateVerdict.candidateForAi,
          proposal: const DeterministicProposal(
            artists: <ProposedArtistCredit>[
              ProposedArtistCredit(name: 'Jay Chou'),
            ],
          ),
        );

        final draft = MetadataProposalDraft.fromTier0(
          probeItem: probe,
          gateResult: gate,
        );

        expect(draft.aliasApprovals, hasLength(1));
        expect(draft.aliasApprovals.first.aliasName, 'Jay Chou (Official)');
        expect(draft.aliasApprovals.first.canonicalArtistName, 'Jay Chou');
        expect(draft.aliasApprovals.first.source, 'import');
        expect(draft.aliasApprovals.first.approved, isTrue);
      },
    );

    test(
      'proposes unapproved composer cross-field alias hint when isComposerHint is set',
      () {
        final probe = _probe(
          rawArtist: 'Frederic Chopin',
          composer: 'Chopin, F.',
        );
        final gate = _gate(
          verdict: GateVerdict.candidateForAi,
          proposal: const DeterministicProposal(
            artists: <ProposedArtistCredit>[
              ProposedArtistCredit(
                name: 'Frederic Chopin',
                isComposerHint: true,
              ),
            ],
          ),
        );

        final draft = MetadataProposalDraft.fromTier0(
          probeItem: probe,
          gateResult: gate,
        );

        expect(draft.aliasApprovals, hasLength(1));
        expect(draft.aliasApprovals.first.aliasName, 'Chopin, F.');
        expect(
          draft.aliasApprovals.first.canonicalArtistName,
          'Frederic Chopin',
        );
        expect(draft.aliasApprovals.first.source, 'import');
        expect(draft.aliasApprovals.first.approved, isFalse);
      },
    );

    test(
      'targets hinted artist for composer cross-field alias on multi-artist tracks',
      () {
        final multiArtistGate = _gate(
          verdict: GateVerdict.candidateForAi,
          proposal: const DeterministicProposal(
            artists: <ProposedArtistCredit>[
              ProposedArtistCredit(
                name: 'Martha Argerich',
                isComposerHint: false,
              ),
              ProposedArtistCredit(
                name: 'Frédéric Chopin',
                isComposerHint: true,
              ),
            ],
          ),
        );

        final draftDiffComposer = MetadataProposalDraft.fromTier0(
          probeItem: _probe(
            rawArtists: const <String>['Martha Argerich', 'Frédéric Chopin'],
            composer: 'Chopin, F.',
          ),
          gateResult: multiArtistGate,
        );
        expect(draftDiffComposer.aliasApprovals, hasLength(1));
        expect(draftDiffComposer.aliasApprovals.first.aliasName, 'Chopin, F.');
        expect(
          draftDiffComposer.aliasApprovals.first.canonicalArtistName,
          'Frédéric Chopin',
        );
        expect(draftDiffComposer.aliasApprovals.first.approved, isFalse);

        // When composer already matches the hinted artist, no bogus alias
        // should be emitted against the first (non-hinted) artist.
        final draftSameComposer = MetadataProposalDraft.fromTier0(
          probeItem: _probe(
            rawArtists: const <String>['Martha Argerich', 'Frédéric Chopin'],
            composer: 'Frédéric Chopin',
          ),
          gateResult: multiArtistGate,
        );
        expect(draftSameComposer.aliasApprovals, isEmpty);
      },
    );

    test('normalizes invalid trackNumber <= 0 to null', () {
      final draftZero = MetadataProposalDraft.fromTier0(
        probeItem: _probe(trackNumber: 0),
        gateResult: _gate(),
      );
      final draftNeg = MetadataProposalDraft.fromTier0(
        probeItem: _probe(trackNumber: -3),
        gateResult: _gate(),
      );
      expect(draftZero.trackNumber, isNull);
      expect(draftNeg.trackNumber, isNull);
    });
  });

  group('MetadataProposalDraft.applyAiProposal', () {
    test('keeps Tier 0 resolvedAliases suppressed after applyAiProposal', () {
      final probe = _probe(rawArtist: '周杰倫', rawTitle: '七里香 [Official MV]');
      final gate = _gate(
        verdict: GateVerdict.candidateForAi,
        proposal: const DeterministicProposal(
          artists: <ProposedArtistCredit>[
            ProposedArtistCredit(
              name: 'Jay Chou',
              matchedCanonicalName: 'Jay Chou',
            ),
          ],
          resolvedAliases: <String, String>{'周杰倫': 'Jay Chou'},
        ),
      );

      final draft = MetadataProposalDraft.fromTier0(
        probeItem: probe,
        gateResult: gate,
      );
      expect(draft.aliasApprovals, isEmpty);

      draft.applyAiProposal(
        const ParsedMetadataProposal(
          itemId: 'track-1',
          title: '七里香',
          artists: <ProposedArtistCredit>[
            ProposedArtistCredit(name: 'Jay Chou'),
          ],
        ),
      );

      expect(draft.title, '七里香');
      expect(draft.aliasApprovals, isEmpty);
    });

    test(
      'suppresses Tier 0 resolvedAliases even when echoed in LLM detectedAliases',
      () {
        final probe = _probe(rawArtist: '周杰倫', rawTitle: '七里香 [Official MV]');
        final gate = _gate(
          verdict: GateVerdict.candidateForAi,
          proposal: const DeterministicProposal(
            artists: <ProposedArtistCredit>[
              ProposedArtistCredit(
                name: 'Jay Chou',
                matchedCanonicalName: 'Jay Chou',
              ),
            ],
            resolvedAliases: <String, String>{'周杰倫': 'Jay Chou'},
          ),
        );

        final draft = MetadataProposalDraft.fromTier0(
          probeItem: probe,
          gateResult: gate,
        );

        draft.applyAiProposal(
          const ParsedMetadataProposal(
            itemId: 'track-1',
            title: '七里香',
            artists: <ProposedArtistCredit>[
              ProposedArtistCredit(name: 'Jay Chou'),
            ],
            detectedAliases: <DetectedAliasProposal>[
              DetectedAliasProposal(
                alias: '周杰倫',
                canonicalName: 'Jay Chou',
                note: 'Already known alias',
              ),
            ],
          ),
        );

        expect(draft.aliasApprovals, isEmpty);
      },
    );

    test(
      'ignores blank/NUL/BOM-only fields, strips embedded NULs, and ignores trackNumber <= 0',
      () {
        final draft = MetadataProposalDraft.fromTier0(
          probeItem: _probe(
            rawArtist: 'Existing Artist',
            rawTitle: 'Existing Title',
            rawAlbum: 'Existing Album',
            trackNumber: 3,
          ),
          gateResult: _gate(),
        );

        draft.applyAiProposal(
          const ParsedMetadataProposal(
            itemId: 'track-1',
            title: '\x00\uFEFF',
            album: '\x00',
            work: '\x00   ',
            trackNumber: 0,
            artists: <ProposedArtistCredit>[
              ProposedArtistCredit(name: '   '),
              ProposedArtistCredit(name: '\x00\uFEFF'),
            ],
            reasoning: '\x00\uFEFF',
            confidence: 0.4,
          ),
        );

        expect(draft.title, 'Existing Title');
        expect(draft.album, 'Existing Album');
        expect(draft.work, isNull);
        expect(draft.trackNumber, 3);
        expect(draft.artists, hasLength(1));
        expect(draft.artists.first.name, 'Existing Artist');
        expect(draft.aiReasoning, isNull);

        // Interior embedded NULs are stripped before storing.
        draft.applyAiProposal(
          const ParsedMetadataProposal(
            itemId: 'track-1',
            title: 'Clean\x00Title',
            artists: <ProposedArtistCredit>[
              ProposedArtistCredit(name: 'Jay\x00Chou'),
            ],
            detectedAliases: <DetectedAliasProposal>[
              DetectedAliasProposal(
                alias: '周\x00杰倫',
                canonicalName: 'Jay\x00Chou',
              ),
            ],
          ),
        );
        expect(draft.title, 'CleanTitle');
        expect(draft.artists.single.name, 'JayChou');
        expect(draft.aliasApprovals.first.aliasName, '周杰倫');
        expect(draft.aliasApprovals.first.canonicalArtistName, 'JayChou');
      },
    );

    test(
      'tags LLM detectedAliases as llm_confirmed and heuristic candidates as import',
      () {
        final draft = MetadataProposalDraft.fromTier0(
          probeItem: _probe(rawArtist: '周杰倫 (Official)'),
          gateResult: _gate(),
        );

        draft.applyAiProposal(
          const ParsedMetadataProposal(
            itemId: 'track-1',
            artists: <ProposedArtistCredit>[
              ProposedArtistCredit(name: 'Jay Chou'),
            ],
            detectedAliases: <DetectedAliasProposal>[
              DetectedAliasProposal(
                alias: '周杰倫',
                canonicalName: 'Jay Chou',
                note: 'Chinese stage name',
              ),
            ],
            confidence: 0.95,
            reasoning: 'Matched known artist',
          ),
        );

        expect(draft.isFromAi, isTrue);
        expect(draft.isManuallyEdited, isFalse);
        expect(draft.aiReasoning, 'Matched known artist');
        expect(draft.aliasApprovals, hasLength(2));

        final llmAlias = draft.aliasApprovals.firstWhere(
          (a) => a.aliasName == '周杰倫',
        );
        final heuristicAlias = draft.aliasApprovals.firstWhere(
          (a) => a.aliasName == '周杰倫 (Official)',
        );
        expect(llmAlias.source, 'llm_confirmed');
        expect(llmAlias.note, 'Chinese stage name');
        expect(heuristicAlias.source, 'import');
      },
    );

    test('rejects NUL-only and BOM-only detectedAliases', () {
      final draft = MetadataProposalDraft.fromTier0(
        probeItem: _probe(rawArtist: 'Jay Chou'),
        gateResult: _gate(),
      );

      draft.applyAiProposal(
        const ParsedMetadataProposal(
          itemId: 'track-1',
          artists: <ProposedArtistCredit>[
            ProposedArtistCredit(name: 'Jay Chou'),
          ],
          detectedAliases: <DetectedAliasProposal>[
            DetectedAliasProposal(alias: '\x00', canonicalName: 'Jay Chou'),
            DetectedAliasProposal(alias: '\uFEFF', canonicalName: 'Jay Chou'),
            DetectedAliasProposal(alias: 'Valid Alias', canonicalName: '\x00'),
          ],
        ),
      );

      expect(draft.aliasApprovals, isEmpty);
    });

    test(
      'sanitizes detectedAliases note by stripping NULs and collapsing blank/BOM-only notes to null',
      () {
        final draft = MetadataProposalDraft.fromTier0(
          probeItem: _probe(rawArtist: 'Jay Chou'),
          gateResult: _gate(),
        );

        draft.applyAiProposal(
          const ParsedMetadataProposal(
            itemId: 'track-1',
            artists: <ProposedArtistCredit>[
              ProposedArtistCredit(name: 'Jay Chou'),
            ],
            detectedAliases: <DetectedAliasProposal>[
              DetectedAliasProposal(
                alias: '周杰倫',
                canonicalName: 'Jay Chou',
                note: '\x00\uFEFF   ',
              ),
              DetectedAliasProposal(
                alias: 'Jay',
                canonicalName: 'Jay Chou',
                note: '  Stage\x00Name  ',
              ),
            ],
          ),
        );

        expect(draft.aliasApprovals, hasLength(2));
        expect(
          draft.aliasApprovals.firstWhere((a) => a.aliasName == '周杰倫').note,
          isNull,
        );
        expect(
          draft.aliasApprovals.firstWhere((a) => a.aliasName == 'Jay').note,
          'StageName',
        );
      },
    );
  });

  group('Serialization, deduplication, pruning & override detection', () {
    test(
      'toTrackArtistInputs strips embedded NULs, drops NUL/BOM-only names, and deduplicates (name, role)',
      () {
        final draft = MetadataProposalDraft(
          probeItem: _probe(),
          gateResult: _gate(),
          artists: const <ProposedArtistCredit>[
            ProposedArtistCredit(
              name: '  Jay\x00 Chou  ',
              role: ArtistCreditRole.main,
            ),
            ProposedArtistCredit(name: 'jay chou', role: ArtistCreditRole.main),
            ProposedArtistCredit(
              name: 'Jay Chou',
              role: ArtistCreditRole.producer,
            ),
            ProposedArtistCredit(name: '\x00', role: ArtistCreditRole.featured),
            ProposedArtistCredit(
              name: '\uFEFF',
              role: ArtistCreditRole.remixer,
            ),
          ],
        );

        final inputs = draft.toTrackArtistInputs();
        expect(inputs, hasLength(2));
        expect(inputs[0].name, 'Jay Chou');
        expect(inputs[0].role, 'main');
        expect(inputs[0].position, 0);
        expect(inputs[1].name, 'Jay Chou');
        expect(inputs[1].role, 'producer');
        expect(inputs[1].position, 1);
      },
    );

    test(
      'toApprovedAliasInputs strips embedded NULs, deduplicates, validates source, and normalizes knownNormalizedArtistNames',
      () {
        final draft = MetadataProposalDraft(
          probeItem: _probe(rawArtist: 'Artist A'),
          gateResult: _gate(),
          artists: const <ProposedArtistCredit>[
            ProposedArtistCredit(name: 'Artist A'),
          ],
          aliasApprovals: <AliasApprovalItem>[
            AliasApprovalItem(
              aliasName: 'J\x00ay',
              canonicalArtistName: 'Jay\x00 Chou',
              source: 'custom_invalid_source',
              approved: true,
            ),
            AliasApprovalItem(
              aliasName: 'jay',
              canonicalArtistName: 'JAY CHOU',
              source: 'llm_confirmed',
              approved: true,
            ),
            AliasApprovalItem(
              aliasName: '\x00',
              canonicalArtistName: 'Artist A',
              approved: true,
            ),
            AliasApprovalItem(
              aliasName: 'Unapproved',
              canonicalArtistName: 'Artist A',
              approved: false,
            ),
          ],
        );

        final inputs = draft.toApprovedAliasInputs(
          knownNormalizedArtistNames: const <String>{'Jay Chou'},
        );
        expect(inputs, hasLength(1));
        expect(inputs.first.aliasName, 'Jay');
        expect(inputs.first.canonicalArtistName, 'Jay Chou');
        expect(inputs.first.source, 'import');
      },
    );

    test('pruneStaleAliases normalizes knownNormalizedArtistNames', () {
      final draft = MetadataProposalDraft(
        probeItem: _probe(),
        gateResult: _gate(),
        artists: const <ProposedArtistCredit>[
          ProposedArtistCredit(name: 'Artist A'),
        ],
        aliasApprovals: <AliasApprovalItem>[
          AliasApprovalItem(
            aliasName: 'Alias Known',
            canonicalArtistName: 'Jay Chou',
          ),
          AliasApprovalItem(
            aliasName: 'Alias Stale',
            canonicalArtistName: 'Unknown Artist',
          ),
        ],
      );

      draft.pruneStaleAliases(
        knownNormalizedArtistNames: const <String>{'  Jay Chou  '},
      );

      expect(draft.aliasApprovals, hasLength(1));
      expect(draft.aliasApprovals.first.aliasName, 'Alias Known');
    });

    test(
      'hasExplicitOverridesWith honors knownNormalizedArtistNames and ignores blank/NUL-only artists and work',
      () {
        // Blank-only rawArtists entries should not force hasExplicitOverrides == true.
        final blankRawDraft = MetadataProposalDraft.fromTier0(
          probeItem: _probe(
            rawArtist: null,
            rawArtists: const <String>['   ', '  '],
            rawTitle: 'Track 1',
            rawAlbum: 'Album 1',
            trackNumber: 1,
          ),
          gateResult: _gate(),
        );
        expect(blankRawDraft.hasExplicitOverrides, isFalse);

        // Blank/NUL-only artists and work that produce no overrides must not report true.
        final nulArtifactsDraft = MetadataProposalDraft(
          probeItem: _probe(
            rawArtist: null,
            rawTitle: 'Track 1',
            rawAlbum: 'Album 1',
            trackNumber: 1,
          ),
          gateResult: _gate(),
          title: 'Track 1',
          album: 'Album 1',
          work: '\x00\uFEFF',
          trackNumber: 1,
          artists: const <ProposedArtistCredit>[
            ProposedArtistCredit(name: '   '),
            ProposedArtistCredit(name: '\x00'),
          ],
        );
        expect(nulArtifactsDraft.hasExplicitOverrides, isFalse);

        // Approved alias targeting a known library artist should count as an override
        // when checked via hasExplicitOverridesWith.
        final knownAliasDraft = MetadataProposalDraft(
          probeItem: _probe(
            rawArtist: 'Artist A',
            rawTitle: 'Raw Title',
            rawAlbum: 'Raw Album',
            trackNumber: 1,
          ),
          gateResult: _gate(),
          title: 'Raw Title',
          album: 'Raw Album',
          trackNumber: 1,
          artists: const <ProposedArtistCredit>[
            ProposedArtistCredit(name: 'Artist A'),
          ],
          aliasApprovals: <AliasApprovalItem>[
            AliasApprovalItem(
              aliasName: 'Known Alias',
              canonicalArtistName: 'Jay Chou',
              approved: true,
            ),
          ],
        );

        expect(knownAliasDraft.hasExplicitOverrides, isFalse);
        expect(
          knownAliasDraft.hasExplicitOverridesWith(
            knownNormalizedArtistNames: const <String>{'Jay Chou'},
          ),
          isTrue,
        );
      },
    );
  });
}
