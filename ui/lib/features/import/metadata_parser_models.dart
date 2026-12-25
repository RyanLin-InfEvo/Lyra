// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../../core/utils/unicode_normalizer.dart';
import '../metadata_engine/deterministic_metadata_gate.dart';
import '../metadata_engine/llm_metadata_parser_service.dart';
import '../models/artist_governance.dart';

/// Filter scope controlling which tracks in [MetadataParserView] are sent to
/// the AI triage/parser pipeline.
enum MetadataParseScope {
  all,
  selectedOnly,
  tier0AmbiguousOnly;

  String get label {
    switch (this) {
      case MetadataParseScope.all:
        return 'All Tracks';
      case MetadataParseScope.selectedOnly:
        return 'Selected Only';
      case MetadataParseScope.tier0AmbiguousOnly:
        return 'Tier 0 Ambiguous Only';
    }
  }
}

/// Candidate `Artist_Alias` mapping discovered during metadata parsing that
/// requires explicit human approval before recording.
class AliasApprovalItem {
  final String aliasName;
  final String canonicalArtistName;
  final String source;
  final String? note;
  bool approved;

  AliasApprovalItem({
    required this.aliasName,
    required this.canonicalArtistName,
    this.source = 'llm_confirmed',
    this.note,
    this.approved = true,
  });

  AliasApprovalItem copyWith({
    String? aliasName,
    String? canonicalArtistName,
    String? source,
    String? note,
    bool clearNote = false,
    bool? approved,
  }) {
    return AliasApprovalItem(
      aliasName: aliasName ?? this.aliasName,
      canonicalArtistName: canonicalArtistName ?? this.canonicalArtistName,
      source: source ?? this.source,
      note: clearNote ? null : (note ?? this.note),
      approved: approved ?? this.approved,
    );
  }
}

/// Editable per-track metadata proposal combining Tier 0 deterministic output,
/// optional Tier 2 LLM parsing, and manual user refinements.
class MetadataProposalDraft {
  final MetadataProbeItem probeItem;
  final GateEvaluationResult gateResult;

  String? title;
  String? album;
  String? work;
  int? trackNumber;
  List<ProposedArtistCredit> artists;
  List<AliasApprovalItem> aliasApprovals;
  bool approved;
  bool selected;
  bool isFromAi;
  bool isManuallyEdited;
  double? confidence;
  String? aiReasoning;
  List<String> warnings;

  MetadataProposalDraft({
    required this.probeItem,
    required this.gateResult,
    this.title,
    this.album,
    this.work,
    this.trackNumber,
    required List<ProposedArtistCredit> artists,
    List<AliasApprovalItem>? aliasApprovals,
    this.approved = true,
    this.selected = true,
    this.isFromAi = false,
    this.isManuallyEdited = false,
    this.confidence,
    this.aiReasoning,
    List<String>? warnings,
  }) : artists = List<ProposedArtistCredit>.of(artists),
       aliasApprovals = aliasApprovals != null
           ? [for (final a in aliasApprovals) a.copyWith()]
           : <AliasApprovalItem>[],
       warnings = warnings != null ? List<String>.of(warnings) : <String>[];

  static int? _validTrackNumber(int? raw) =>
      (raw != null && raw >= 1) ? raw : null;

  /// Strips embedded NUL bytes (rejected by Core `validate_utf8_no_nul`) and
  /// trims leading/trailing Unicode whitespace.
  static String _sanitizeText(String raw) =>
      trimUnicodeWhitespace(raw.replaceAll('\x00', ''));

  static String? _sanitizeNonEmptyText(String? raw) {
    if (raw == null) return null;
    final cleaned = _sanitizeText(raw);
    if (cleaned.isEmpty || normalizeArtistName(cleaned).isEmpty) return null;
    return cleaned;
  }

  static Set<String> _normalizeKnownNames(Set<String>? names) {
    if (names == null || names.isEmpty) return const <String>{};
    return names.map(normalizeArtistName).where((n) => n.isNotEmpty).toSet();
  }

  static Set<String> _resolvedAliasKeys(DeterministicProposal? proposal) {
    if (proposal == null || proposal.resolvedAliases.isEmpty) {
      return const <String>{};
    }
    final keys = <String>{};
    for (final entry in proposal.resolvedAliases.entries) {
      final normAlias = normalizeArtistName(entry.key);
      final normCanonical = normalizeArtistName(entry.value);
      if (normAlias.isNotEmpty && normCanonical.isNotEmpty) {
        keys.add('$normAlias=>$normCanonical');
      }
    }
    return keys;
  }

  /// Creates an initial draft seeded from Tier 0 [DeterministicMetadataGate].
  factory MetadataProposalDraft.fromTier0({
    required MetadataProbeItem probeItem,
    required GateEvaluationResult gateResult,
  }) {
    final deterministic = gateResult.proposal;
    final proposedArtists =
        (deterministic != null && deterministic.artists.isNotEmpty)
        ? List<ProposedArtistCredit>.of(deterministic.artists)
        : probeItem.effectiveRawArtists
              .map(
                (name) => ProposedArtistCredit(
                  name: name,
                  role: ArtistCreditRole.main,
                ),
              )
              .toList();

    final aliases = _detectCandidateAliases(
      probeItem: probeItem,
      proposedArtists: proposedArtists,
      source: 'import',
      excludedAliasKeys: _resolvedAliasKeys(deterministic),
    );

    return MetadataProposalDraft(
      probeItem: probeItem,
      gateResult: gateResult,
      title: deterministic?.cleanedTitle ?? probeItem.rawTitle,
      album: probeItem.rawAlbum,
      work: null,
      trackNumber: _validTrackNumber(probeItem.trackNumber),
      artists: proposedArtists,
      aliasApprovals: aliases,
      approved: true,
      selected: true,
      isFromAi: false,
      aiReasoning: null,
      warnings: <String>[],
    );
  }

  /// Applies a Tier 2 [ParsedMetadataProposal] onto this draft while
  /// converting Spec §4.4 `detectedAliases`, `trackNumber`, and `reasoning`
  /// and merging heuristic candidate alias approvals when raw artist text
  /// differs from the proposed canonical artist.
  void applyAiProposal(
    ParsedMetadataProposal proposal, {
    Set<String>? knownNormalizedArtistNames,
  }) {
    final cleanTitle = _sanitizeNonEmptyText(proposal.title);
    if (cleanTitle != null) {
      title = cleanTitle;
    }
    final cleanAlbum = _sanitizeNonEmptyText(proposal.album);
    if (cleanAlbum != null) {
      album = cleanAlbum;
    }
    final cleanWork = _sanitizeNonEmptyText(proposal.work);
    if (cleanWork != null) {
      work = cleanWork;
    }
    if (proposal.trackNumber != null && proposal.trackNumber! >= 1) {
      trackNumber = proposal.trackNumber;
    }
    final validProposedArtists = <ProposedArtistCredit>[];
    for (final credit in proposal.artists) {
      final cleanName = _sanitizeNonEmptyText(credit.name);
      if (cleanName == null) continue;
      validProposedArtists.add(
        cleanName == credit.name
            ? credit
            : ProposedArtistCredit(
                name: cleanName,
                role: credit.role,
                isComposerHint: credit.isComposerHint,
                matchedCanonicalName: credit.matchedCanonicalName,
              ),
      );
    }
    if (validProposedArtists.isNotEmpty) {
      artists = validProposedArtists;
    }

    final mergedAliases = <AliasApprovalItem>[];
    final seenAliasKeys = <String>{};
    final excludedAliasKeys = _resolvedAliasKeys(gateResult.proposal);

    for (final detected in proposal.detectedAliases) {
      final alias = _sanitizeText(detected.alias);
      final canonical = _sanitizeText(detected.canonicalName);
      if (alias.isEmpty || canonical.isEmpty) continue;
      final normAlias = normalizeArtistName(alias);
      final normCanonical = normalizeArtistName(canonical);
      if (normAlias.isEmpty ||
          normCanonical.isEmpty ||
          normAlias == normCanonical) {
        continue;
      }
      final key = '$normAlias=>$normCanonical';
      if (!excludedAliasKeys.contains(key) && seenAliasKeys.add(key)) {
        mergedAliases.add(
          AliasApprovalItem(
            aliasName: alias,
            canonicalArtistName: canonical,
            source: 'llm_confirmed',
            note: _sanitizeNonEmptyText(detected.note),
            approved: true,
          ),
        );
      }
    }

    for (final candidate in _detectCandidateAliases(
      probeItem: probeItem,
      proposedArtists: artists,
      source: 'import',
      excludedAliasKeys: excludedAliasKeys,
    )) {
      final alias = _sanitizeText(candidate.aliasName);
      final canonical = _sanitizeText(candidate.canonicalArtistName);
      if (alias.isEmpty || canonical.isEmpty) continue;
      final normAlias = normalizeArtistName(alias);
      final normCanonical = normalizeArtistName(canonical);
      if (normAlias.isEmpty ||
          normCanonical.isEmpty ||
          normAlias == normCanonical) {
        continue;
      }
      final key = '$normAlias=>$normCanonical';
      if (seenAliasKeys.add(key)) {
        mergedAliases.add(candidate);
      }
    }

    aliasApprovals = mergedAliases;
    pruneStaleAliases(knownNormalizedArtistNames: knownNormalizedArtistNames);
    isFromAi = true;
    isManuallyEdited = false;
    confidence = proposal.confidence;
    aiReasoning = _sanitizeNonEmptyText(proposal.reasoning);
    warnings = List<String>.of(proposal.warnings);
  }

  /// Resets all proposed fields back to the raw container tags from [probeItem].
  void revertToRawTag() {
    title = probeItem.rawTitle;
    album = probeItem.rawAlbum;
    work = null;
    trackNumber = _validTrackNumber(probeItem.trackNumber);
    artists = probeItem.effectiveRawArtists
        .map(
          (name) =>
              ProposedArtistCredit(name: name, role: ArtistCreditRole.main),
        )
        .toList();
    aliasApprovals = <AliasApprovalItem>[];
    isFromAi = false;
    isManuallyEdited = false;
    confidence = null;
    aiReasoning = null;
    warnings = <String>[];
  }

  /// Removes any [aliasApprovals] whose `canonicalArtistName` is no longer
  /// present in [artists] (or in [knownNormalizedArtistNames]).
  void pruneStaleAliases({Set<String>? knownNormalizedArtistNames}) {
    final activeCanonical = artists
        .map((a) => normalizeArtistName(a.name))
        .where((n) => n.isNotEmpty)
        .toSet();
    activeCanonical.addAll(_normalizeKnownNames(knownNormalizedArtistNames));
    aliasApprovals.removeWhere(
      (alias) => !activeCanonical.contains(
        normalizeArtistName(alias.canonicalArtistName),
      ),
    );
  }

  /// Converts the proposed artist credits into ordered 0-based
  /// [TrackArtistInput] entries for `ImportTrack.artists_override`.
  List<TrackArtistInput> toTrackArtistInputs() {
    final cleaned = <TrackArtistInput>[];
    final seenCredits = <String>{};
    var pos = 0;
    for (final credit in artists) {
      final name = _sanitizeText(credit.name);
      if (name.isEmpty) continue;
      final normName = normalizeArtistName(name);
      if (normName.isEmpty) continue;
      final key = '$normName|${credit.role.name}';
      if (!seenCredits.add(key)) continue;
      cleaned.add(
        TrackArtistInput(name: name, role: credit.role.name, position: pos++),
      );
    }
    return cleaned;
  }

  /// Converts approved alias mappings into [AliasRecordInput] entries for
  /// `ImportTrack.aliases_to_record`.
  List<AliasRecordInput> toApprovedAliasInputs({
    Set<String>? knownNormalizedArtistNames,
  }) {
    final allowedCanonical = artists
        .map((a) => normalizeArtistName(a.name))
        .where((n) => n.isNotEmpty)
        .toSet();
    allowedCanonical.addAll(_normalizeKnownNames(knownNormalizedArtistNames));
    final out = <AliasRecordInput>[];
    final seenAliasKeys = <String>{};
    for (final item in aliasApprovals) {
      if (!item.approved) continue;
      final alias = _sanitizeText(item.aliasName);
      final canonical = _sanitizeText(item.canonicalArtistName);
      if (alias.isEmpty || canonical.isEmpty) continue;
      final normAlias = normalizeArtistName(alias);
      final normCanonical = normalizeArtistName(canonical);
      if (normAlias.isEmpty ||
          normCanonical.isEmpty ||
          normAlias == normCanonical) {
        continue;
      }
      if (!allowedCanonical.contains(normCanonical)) {
        continue;
      }
      final key = '$normAlias=>$normCanonical';
      if (!seenAliasKeys.add(key)) {
        continue;
      }
      final validatedSource =
          ArtistRoleConstants.allowedAliasSources.contains(item.source)
          ? item.source
          : 'import';
      out.add(
        AliasRecordInput(
          aliasName: alias,
          canonicalArtistName: canonical,
          source: validatedSource,
        ),
      );
    }
    return out;
  }

  /// Creates a detached deep copy of this draft so async import loops are
  /// isolated from concurrent UI or AI mutations.
  MetadataProposalDraft snapshot() {
    return MetadataProposalDraft(
      probeItem: probeItem,
      gateResult: gateResult,
      title: title,
      album: album,
      work: work,
      trackNumber: trackNumber,
      artists: List<ProposedArtistCredit>.of(artists),
      aliasApprovals: [for (final a in aliasApprovals) a.copyWith()],
      approved: approved,
      selected: selected,
      isFromAi: isFromAi,
      isManuallyEdited: isManuallyEdited,
      confidence: confidence,
      aiReasoning: aiReasoning,
      warnings: List<String>.of(warnings),
    );
  }

  /// Whether any proposed field differs from raw tags or specifies explicit
  /// multi-artist / work / alias overrides.
  bool get hasExplicitOverrides => hasExplicitOverridesWith();

  /// Like [hasExplicitOverrides], while also considering approved aliases
  /// targeting artists in [knownNormalizedArtistNames].
  bool hasExplicitOverridesWith({Set<String>? knownNormalizedArtistNames}) {
    final rawTitle = _sanitizeText(probeItem.rawTitle ?? '');
    final curTitle = _sanitizeText(title ?? '');
    if (curTitle != rawTitle) return true;

    final rawAlbum = _sanitizeText(probeItem.rawAlbum ?? '');
    final curAlbum = _sanitizeText(album ?? '');
    if (curAlbum != rawAlbum) return true;

    if (_sanitizeNonEmptyText(work) != null) return true;
    final validTrackNumber = _validTrackNumber(trackNumber);
    final rawTrackNumber = _validTrackNumber(probeItem.trackNumber);
    if (validTrackNumber != rawTrackNumber) {
      return true;
    }

    final rawArtists = probeItem.effectiveRawArtists
        .map(_sanitizeText)
        .where(
          (name) => name.isNotEmpty && normalizeArtistName(name).isNotEmpty,
        )
        .toList();
    final effectiveArtists = <({String name, ArtistCreditRole role})>[];
    for (final credit in artists) {
      final clean = _sanitizeText(credit.name);
      if (clean.isEmpty || normalizeArtistName(clean).isEmpty) continue;
      effectiveArtists.add((name: clean, role: credit.role));
    }

    if (effectiveArtists.length > 1 || rawArtists.length > 1) return true;
    if (rawArtists.isNotEmpty && effectiveArtists.isEmpty) return true;
    if (effectiveArtists.length != rawArtists.length) return true;
    for (var i = 0; i < effectiveArtists.length; i++) {
      if (effectiveArtists[i].name != rawArtists[i] ||
          effectiveArtists[i].role != ArtistCreditRole.main) {
        return true;
      }
    }

    return toApprovedAliasInputs(
      knownNormalizedArtistNames: knownNormalizedArtistNames,
    ).isNotEmpty;
  }

  static List<AliasApprovalItem> _detectCandidateAliases({
    required MetadataProbeItem probeItem,
    required List<ProposedArtistCredit> proposedArtists,
    required String source,
    Set<String> excludedAliasKeys = const <String>{},
  }) {
    final out = <AliasApprovalItem>[];
    final seen = <String>{};

    // Single raw artist normalized to a single different canonical artist.
    final rawArtists = probeItem.effectiveRawArtists;
    if (rawArtists.length == 1 && proposedArtists.length == 1) {
      final raw = _sanitizeText(rawArtists.first);
      final canonical = _sanitizeText(proposedArtists.first.name);
      final normRaw = normalizeArtistName(raw);
      final normCanonical = normalizeArtistName(canonical);
      if (raw.isNotEmpty &&
          canonical.isNotEmpty &&
          normRaw.isNotEmpty &&
          normCanonical.isNotEmpty &&
          normRaw != normCanonical) {
        final key = '$normRaw=>$normCanonical';
        if (!excludedAliasKeys.contains(key) && seen.add(key)) {
          out.add(
            AliasApprovalItem(
              aliasName: raw,
              canonicalArtistName: canonical,
              source: source,
              approved: true,
            ),
          );
        }
      }
    }

    // Composer cross-field alias hint when composer differs from a hinted
    // artist's canonical name.
    final composer = _sanitizeText(probeItem.composer ?? '');
    final normComposer = normalizeArtistName(composer);
    if (composer.isNotEmpty && normComposer.isNotEmpty) {
      for (final credit in proposedArtists) {
        if (!credit.isComposerHint) continue;
        final target = _sanitizeText(credit.name);
        final normTarget = normalizeArtistName(target);
        if (target.isEmpty ||
            normTarget.isEmpty ||
            normComposer == normTarget) {
          continue;
        }
        final key = '$normComposer=>$normTarget';
        if (!excludedAliasKeys.contains(key) && seen.add(key)) {
          out.add(
            AliasApprovalItem(
              aliasName: composer,
              canonicalArtistName: target,
              source: source,
              approved: false,
            ),
          );
        }
      }
    }

    return out;
  }
}
