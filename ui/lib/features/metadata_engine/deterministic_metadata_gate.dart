// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:ui/core/utils/unicode_normalizer.dart';

/// Probe metadata for a single audio track entering the hybrid recognition
/// pipeline.
class MetadataProbeItem {
  final String itemId;
  final String sourcePath;
  final String relativePath;
  final String? rawArtist;
  final List<String> rawArtists;
  final String? rawTitle;
  final String? rawAlbum;
  final String? albumArtist;
  final String? composer;
  final int? trackNumber;

  const MetadataProbeItem({
    required this.itemId,
    required this.sourcePath,
    required this.relativePath,
    this.rawArtist,
    this.rawArtists = const <String>[],
    this.rawTitle,
    this.rawAlbum,
    this.albumArtist,
    this.composer,
    this.trackNumber,
  });

  /// Returns non-empty trimmed raw artist entries from [rawArtists] (if present)
  /// or [rawArtist] as a fallback single-element list.
  List<String> get effectiveRawArtists {
    if (rawArtists.isNotEmpty) {
      final cleaned = rawArtists
          .map(trimUnicodeWhitespace)
          .where((e) => e.isNotEmpty && normalizeArtistName(e).isNotEmpty)
          .toList(growable: false);
      if (cleaned.isNotEmpty) {
        return cleaned;
      }
    }
    final single = rawArtist == null ? null : trimUnicodeWhitespace(rawArtist!);
    if (single != null &&
        single.isNotEmpty &&
        normalizeArtistName(single).isNotEmpty) {
      return <String>[single];
    }
    return const <String>[];
  }
}

/// Snapshot of known library entities used by Tier 0 deterministic gating and
/// Tier 2 Top-K grounding.
class KnownLibraryContext {
  final Map<String, String> _normalizedArtistNames;
  final Map<String, List<String>> _normalizedAliases;
  final Map<String, String> _aliasDisplayNames;
  final List<({String aliasName, String canonicalName})> _aliasEntries;
  final List<String> albums;
  final List<String> works;

  const KnownLibraryContext._({
    required Map<String, String> normalizedArtistNames,
    required Map<String, List<String>> normalizedAliases,
    Map<String, String> aliasDisplayNames = const <String, String>{},
    List<({String aliasName, String canonicalName})> aliasEntries =
        const <({String aliasName, String canonicalName})>[],
    required this.albums,
    required this.works,
  }) : _normalizedArtistNames = normalizedArtistNames,
       _normalizedAliases = normalizedAliases,
       _aliasDisplayNames = aliasDisplayNames,
       _aliasEntries = aliasEntries;

  /// Builds a [KnownLibraryContext] from canonical artist names, alias-to-artist
  /// mappings (note: multiple artists may share the same alias), albums, and
  /// works.
  factory KnownLibraryContext({
    Iterable<String> artistNames = const <String>[],
    Map<String, List<String>> aliasesByAlias = const <String, List<String>>{},
    Iterable<String> albums = const <String>[],
    Iterable<String> works = const <String>[],
  }) {
    final normalizedArtists = <String, String>{};
    for (final raw in artistNames) {
      final trimmed = trimUnicodeWhitespace(raw);
      if (trimmed.isEmpty) continue;
      final key = _normalizeKey(trimmed);
      if (key.isEmpty) continue;
      normalizedArtists.putIfAbsent(key, () => trimmed);
    }

    final mutableAliases = <String, List<String>>{};
    final aliasDisplayNames = <String, String>{};
    final seenTargetsByKey = <String, Set<String>>{};
    for (final entry in aliasesByAlias.entries) {
      final trimmedAlias = trimUnicodeWhitespace(entry.key);
      final key = _normalizeKey(trimmedAlias);
      if (key.isEmpty) continue;
      aliasDisplayNames.putIfAbsent(key, () => trimmedAlias);
      final targets = mutableAliases.putIfAbsent(key, () => <String>[]);
      final seen = seenTargetsByKey.putIfAbsent(key, () => <String>{});
      for (final target in entry.value) {
        final trimmedTarget = trimUnicodeWhitespace(target);
        if (trimmedTarget.isEmpty) continue;
        final normTarget = _normalizeKey(trimmedTarget);
        if (normTarget.isEmpty) continue;
        if (seen.add(normTarget)) {
          targets.add(trimmedTarget);
        }
      }
    }
    final normalizedAliases = <String, List<String>>{
      for (final entry in mutableAliases.entries)
        if (entry.value.isNotEmpty)
          entry.key: List<String>.unmodifiable(entry.value),
    };
    final keptDisplayNames = <String, String>{
      for (final key in normalizedAliases.keys)
        if (aliasDisplayNames.containsKey(key)) key: aliasDisplayNames[key]!,
    };
    final cachedAliasEntries = <({String aliasName, String canonicalName})>[];
    for (final entry in normalizedAliases.entries) {
      final displayAlias = keptDisplayNames[entry.key] ?? entry.key;
      for (final canonical in entry.value) {
        cachedAliasEntries.add((
          aliasName: displayAlias,
          canonicalName: canonical,
        ));
      }
    }

    return KnownLibraryContext._(
      normalizedArtistNames: Map<String, String>.unmodifiable(
        normalizedArtists,
      ),
      normalizedAliases: Map<String, List<String>>.unmodifiable(
        normalizedAliases,
      ),
      aliasDisplayNames: Map<String, String>.unmodifiable(keptDisplayNames),
      aliasEntries:
          List<({String aliasName, String canonicalName})>.unmodifiable(
            cachedAliasEntries,
          ),
      albums: List<String>.unmodifiable(
        albums.map(trimUnicodeWhitespace).where((e) => e.isNotEmpty),
      ),
      works: List<String>.unmodifiable(
        works.map(trimUnicodeWhitespace).where((e) => e.isNotEmpty),
      ),
    );
  }

  static const KnownLibraryContext empty = KnownLibraryContext._(
    normalizedArtistNames: <String, String>{},
    normalizedAliases: <String, List<String>>{},
    albums: <String>[],
    works: <String>[],
  );

  /// All canonical artist names.
  Iterable<String> get artistNames => _normalizedArtistNames.values;

  /// All raw alias entries mapped to their list of matching canonical artists.
  Map<String, List<String>> get normalizedAliases => _normalizedAliases;

  /// Original-case display alias names keyed by normalized alias key.
  Map<String, String> get aliasDisplayNames => _aliasDisplayNames;

  /// Flattened display-friendly `(aliasName, canonicalName)` pairs for UI autocomplete.
  List<({String aliasName, String canonicalName})> get aliasEntries =>
      _aliasEntries;

  /// Returns the canonical artist name if [raw] matches an existing
  /// `Artist.name` under [normalizeArtistName] (NFC/NFD, Unicode case-folding,
  /// whitespace collapse, NUL/BOM stripping), or `null`.
  String? matchArtistName(String raw) {
    final key = _normalizeKey(raw);
    if (key.isEmpty) return null;
    return _normalizedArtistNames[key];
  }

  /// Returns all canonical artist names matching [raw] as an `Artist_Alias`.
  /// Multiple artists may share the same alias, so callers must check
  /// `matches.length == 1` for unambiguous resolution.
  List<String> matchAlias(String raw) {
    final key = _normalizeKey(raw);
    if (key.isEmpty) return const <String>[];
    return _normalizedAliases[key] ?? const <String>[];
  }

  static String _normalizeKey(String input) {
    return normalizeArtistName(input);
  }
}

/// Verdict produced by Tier 0 [DeterministicMetadataGate].
enum GateVerdict {
  /// Clean / deterministic match — safe to skip LLM triage and parsing.
  clean,

  /// Ambiguous, unverified, or noisy — route to AI pipeline.
  candidateForAi,
}

/// Allowed artist credit roles in the metadata recognition pipeline.
enum ArtistCreditRole {
  main,
  featured,
  remixer,
  producer,
  conductor,
  performer,
  engineer;

  static ArtistCreditRole? tryParse(String raw) {
    final normalized = raw.trim().toLowerCase();
    for (final role in ArtistCreditRole.values) {
      if (role.name == normalized) {
        return role;
      }
    }
    return null;
  }
}

/// A proposed artist credit emitted by Tier 0 or Tier 2.
class ProposedArtistCredit {
  final String name;
  final ArtistCreditRole role;
  final bool isComposerHint;
  final String? matchedCanonicalName;

  const ProposedArtistCredit({
    required this.name,
    this.role = ArtistCreditRole.main,
    this.isComposerHint = false,
    this.matchedCanonicalName,
  });

  @override
  bool operator ==(Object other) {
    return other is ProposedArtistCredit &&
        other.name == name &&
        other.role == role &&
        other.isComposerHint == isComposerHint &&
        other.matchedCanonicalName == matchedCanonicalName;
  }

  @override
  int get hashCode =>
      Object.hash(name, role, isComposerHint, matchedCanonicalName);

  @override
  String toString() =>
      'ProposedArtistCredit(name: $name, role: ${role.name}, '
      'isComposerHint: $isComposerHint, matchedCanonicalName: $matchedCanonicalName)';
}

/// Safe deterministic proposal generated at Tier 0 without network calls.
class DeterministicProposal {
  final List<ProposedArtistCredit> artists;
  final String? cleanedTitle;
  final List<String> detectedNoisePhrases;
  final List<String> composerHints;
  final bool preservedNativeMultiValue;
  final Map<String, String> resolvedAliases;

  const DeterministicProposal({
    required this.artists,
    this.cleanedTitle,
    this.detectedNoisePhrases = const <String>[],
    this.composerHints = const <String>[],
    this.preservedNativeMultiValue = false,
    this.resolvedAliases = const <String, String>{},
  });
}

/// Result of evaluating a single [MetadataProbeItem] through Tier 0.
class GateEvaluationResult {
  final String itemId;
  final GateVerdict verdict;
  final List<String> reasons;
  final DeterministicProposal? proposal;

  const GateEvaluationResult({
    required this.itemId,
    required this.verdict,
    required this.reasons,
    this.proposal,
  });

  bool get isClean => verdict == GateVerdict.clean;
}

/// Tier 0 deterministic metadata gate (pure Dart, 0ms, zero network).
///
/// Uses zero hardcoded band whitelists. Enforces:
/// 1. Native multi-value tag priority (`rawArtists.length >= 2`, case-insensitive
///    dedup preserving first-seen casing), validating each element for dirty
///    delimiters, duplicate tokens, bracket noise, and resolving unique aliases.
/// 2. Clean DB / unique `Artist_Alias` fast-path (no `is_verified` column),
///    escalating canonical-vs-alias conflicts and ambiguous aliases to AI.
/// 3. Safe deterministic proposals (adjacent duplicate folding, explicit `;`
///    splitting, title `feat.`/`ft.`/`featuring` extraction, composer cross-field
///    alias hints, and full-phrase YouTube noise detection without touching
///    standalone hyphens).
/// 4. Conservative preservation for `,`, `&`, `/`, `x`, CJK/full-width
///    collaboration delimiters (`、`, `，`, `；`, `／`, `×`), and missing tags.
class DeterministicMetadataGate {
  const DeterministicMetadataGate();

  /// Explicit full-phrase YouTube / streaming noise patterns.
  ///
  /// Standalone `-` is NEVER treated as noise (protecting `Yo-Yo Ma`,
  /// `Jay-Z`, `A-Lin`).
  static final RegExp _multiWhitespacePattern = RegExp(r'\s{2,}');

  static final List<RegExp> _artistOnlyYoutubeNoisePatterns = <RegExp>[
    RegExp(
      r'(?<!\s)\s+[-–—－]\s*topic(?=\s*[\(\[（【]|\s*$)',
      caseSensitive: false,
    ),
  ];

  static final List<RegExp> _youtubeNoisePatterns = <RegExp>[
    RegExp(
      r'[\(\[（【]\s*official\s+music\s+video\s*[\)\]）】]',
      caseSensitive: false,
    ),
    RegExp(
      r'[\(\[（【]\s*official\s+lyric\s+video\s*[\)\]）】]',
      caseSensitive: false,
    ),
    RegExp(r'[\(\[（【]\s*official\s+video\s*[\)\]）】]', caseSensitive: false),
    RegExp(r'[\(\[（【]\s*official\s+audio\s*[\)\]）】]', caseSensitive: false),
    RegExp(r'[\(\[（【]\s*official\s+mv\s*[\)\]）】]', caseSensitive: false),
    RegExp(r'[\(\[（【]\s*lyrics\s*[\)\]）】]', caseSensitive: false),
    RegExp(r'[\(\[（【]\s*mv\s*[\)\]）】]', caseSensitive: false),
    RegExp(r'\bofficial\s+music\s+video\b', caseSensitive: false),
    RegExp(r'\bofficial\s+lyric\s+video\b', caseSensitive: false),
    RegExp(r'\bofficial\s+video\b', caseSensitive: false),
    RegExp(r'\bofficial\s+audio\b', caseSensitive: false),
  ];

  static final RegExp _trailingNumericFtPayloadPattern = RegExp(
    r'^\d+(?:\.\d+)?(?:\s+[-–—/]\s.*)?$',
  );

  static final RegExp _parentheticalFeatPrefixPattern = RegExp(
    r'\s*(?:(?:feat\.|ft\.)\s*|(?:feat|ft)\s+(?!(?:of|to|for|in|on|at|is|was|that|which|from|by|as)\b)|featuring\s+)',
    caseSensitive: false,
  );

  static final RegExp _titleFeatMarkerPattern = RegExp(
    r'(?:(?:^|[\s\(\[（【]|(?<=[^\x00-\x7F]))(?:feat\.|featuring(?:\s+\S|(?=[^\x00-\x7F])))|(?:^|[\(\[（【]|(?<!\d)\s|(?<=[^\x00-\x7F]))ft\.(?!\s*\d+(?:\.\d+)?(?:\s*[\(\[（【\)\]）】]|\s+[-–—/]\s|\s*$))|(?:^|[\(\[（【]|\s|(?<=[^\x00-\x7F]))feat(?:\s+(?!(?:of|to|for|in|on|at|is|was|that|which|from|by|as)\b)\S|(?=[^\x00-\x7F]))|(?:^|[\(\[（【]|(?<!\d)\s)ft\s+(?!(?:of|to|for|in|on|at|is|was|that|which|from|by|as)\b)(?!\d+(?:\.\d+)?(?:\s*[\(\[（【\)\]）】]|\s+[-–—/]\s|\s*$))\S)',
    caseSensitive: false,
  );

  static final RegExp _trailingFeatPattern = RegExp(
    r'((?:(?<!\s)\s+|(?<=[^\x00-\x7F]))(?:feat\.\s*|featuring\s+)|(?<=[^\x00-\x7F])featuring(?=[^\x00-\x7F])|(?<!\d)(?:(?<!\s)\s+|(?<=[^\x00-\x7F]))ft\.\s*|(?<!\s)\s+feat\s+(?!(?:of|to|for|in|on|at|is|was|that|which|from|by|as)\b)|(?<=[^\x00-\x7F])feat(?=[^\x00-\x7F])|(?<!\d)(?<!\s)\s+ft\s+(?!(?:of|to|for|in|on|at|is|was|that|which|from|by|as)\b))(\S.*?)(?=\s+[\(\[（【]|[（【]|$)',
    caseSensitive: false,
  );

  static final RegExp _artistFeatPattern = RegExp(
    r'(?:(?<![A-Za-z0-9])feat\.|(?<![A-Za-z0-9])(?<!\d\s)ft\.|(?<![A-Za-z0-9])featuring(?![A-Za-z0-9])|(?<![A-Za-z0-9])feat(?:\s+(?!(?:of|to|for|in|on|at|is|was|that|which|from|by|as)\b)\S|(?=[^\x00-\x7F]))|(?<![A-Za-z0-9])(?<!\d\s)ft\s+(?!(?:of|to|for|in|on|at|is|was|that|which|from|by|as)\b)\S)',
    caseSensitive: false,
  );

  static final RegExp _conservativeDelimiterPattern = RegExp(
    r'(?:,|&|＆|/|、|，|；|／|×|(?<=\s)[xX](?=\s))',
  );

  static final RegExp _artistBracketNoisePattern = RegExp(r'[\(\)\[\]（）【】]');

  static final RegExp _artistCvPattern = RegExp(
    r'(?:^|[\s\(\[（【])c\.?v\.?\s*[:：.]',
    caseSensitive: false,
  );

  /// Evaluates a single [item] against [context].
  GateEvaluationResult evaluate(
    MetadataProbeItem item, {
    KnownLibraryContext context = KnownLibraryContext.empty,
  }) {
    final reasons = <String>[];
    final noisePhrases = <String>[];
    final composerTokens = _extractComposerTokens(item.composer, context);

    // Inspect title for feat. extraction and YouTube noise.
    final rawTitleCandidate = item.rawTitle == null
        ? ''
        : trimUnicodeWhitespace(item.rawTitle!);
    final missingTitle =
        rawTitleCandidate.isEmpty ||
        _normalizeArtistKey(rawTitleCandidate).isEmpty;
    final rawTitle = missingTitle ? '' : rawTitleCandidate;
    if (missingTitle) {
      reasons.add('missing_title_tag');
    }
    final titleAnalysis = _analyzeTitle(rawTitle);
    _addUniqueNoise(noisePhrases, titleAnalysis.noisePhrases);

    // Scan ALL effective raw artist fields (and rawArtist if distinct) for
    // YouTube noise BEFORE computing hasNoise or branching on Rule 1/2.
    for (final candidateArtist in item.effectiveRawArtists) {
      _addUniqueNoise(
        noisePhrases,
        _detectYouTubeNoise(candidateArtist, includeArtistTopic: true),
      );
    }
    final rawSingleCandidate = item.rawArtist == null
        ? ''
        : trimUnicodeWhitespace(item.rawArtist!);
    final rawSingle = _normalizeArtistKey(rawSingleCandidate).isEmpty
        ? ''
        : rawSingleCandidate;
    if (rawSingle.isNotEmpty && item.rawArtists.isNotEmpty) {
      _addUniqueNoise(
        noisePhrases,
        _detectYouTubeNoise(rawSingle, includeArtistTopic: true),
      );
    }

    final titleHasFeat = titleAnalysis.hasFeatMarker;
    final hasNoise = noisePhrases.isNotEmpty;
    if (titleHasFeat) {
      reasons.add('title_has_feat');
    }
    if (hasNoise) {
      reasons.add('youtube_noise');
    }

    // Rule 1: Native multi-value tag priority (case-insensitive dedup,
    // preserving first-seen casing). Inspect each element for dirty delimiters,
    // duplicate tokens, bracket noise, alias ambiguity/conflict, and resolve
    // unique aliases consistently with Rule 2a.
    final distinctNative = _dedupCaseInsensitive(
      item.rawArtists
          .map(trimUnicodeWhitespace)
          .where((e) => e.isNotEmpty && _normalizeArtistKey(e).isNotEmpty),
    );
    if (distinctNative.length >= 2) {
      reasons.add('native_multi_value');

      final credits = <ProposedArtistCredit>[];
      final seenCreditKeys = <String>{};
      final creditIndexByKey = <String, int>{};
      final composerHints = <String>[];
      final resolvedAliases = <String, String>{};
      var hasDirtyNativeEntry = false;
      var hasAliasConflict = false;
      var hasAmbiguousAlias = false;
      var hasUniqueAliasMatch = false;

      for (final entry in distinctNative) {
        final canonicalArtist = context.matchArtistName(entry);
        final aliasMatches = context.matchAlias(entry);
        final entryHasConflict = _hasCanonicalAliasConflict(
          canonicalArtist,
          aliasMatches,
        );
        final entryHasAmbiguousAlias = aliasMatches.length >= 2;

        if (entryHasConflict) {
          hasAliasConflict = true;
          _addUniqueReason(reasons, 'canonical_alias_conflict');
        }
        if (entryHasAmbiguousAlias) {
          hasAmbiguousAlias = true;
          _addUniqueReason(reasons, 'ambiguous_alias');
        }

        final isUnambiguousUniqueAlias =
            !entryHasConflict && aliasMatches.length == 1;
        final isKnownCleanReference =
            !entryHasConflict &&
            !entryHasAmbiguousAlias &&
            (canonicalArtist != null || isUnambiguousUniqueAlias);

        final folded = _foldAdjacentDuplicates(entry);
        final hasDuplicateTokens = folded != entry;
        final collapsedEntry = _collapseWhitespace(entry);
        final hasSemicolon = collapsedEntry.contains(';');
        final hasConservativeDelim = _conservativeDelimiterPattern.hasMatch(
          collapsedEntry,
        );
        final hasArtistFeat = _artistFeatPattern.hasMatch(collapsedEntry);
        final hasBracketNoise =
            _artistBracketNoisePattern.hasMatch(collapsedEntry) ||
            _artistCvPattern.hasMatch(collapsedEntry);

        final hasUnverifiedConservativeDelim =
            !isKnownCleanReference && hasConservativeDelim;
        if (hasDuplicateTokens ||
            hasSemicolon ||
            hasUnverifiedConservativeDelim ||
            hasArtistFeat ||
            hasBracketNoise) {
          hasDirtyNativeEntry = true;
          _addUniqueReason(reasons, 'dirty_native_multi_value_entry');
          if (hasDuplicateTokens) {
            _addUniqueReason(reasons, 'duplicate_tokens_folded');
          }
          if (hasSemicolon) {
            _addUniqueReason(reasons, 'explicit_semicolon_split');
          }
          if (hasUnverifiedConservativeDelim) {
            _addUniqueReason(reasons, 'conservative_delimiter');
          }
          if (hasArtistFeat) {
            _addUniqueReason(reasons, 'artist_has_feat');
          }
          if (hasBracketNoise) {
            _addUniqueReason(reasons, 'artist_bracket_noise');
          }
        }

        final String proposedName;
        final String? matchedCanonical;
        if (isUnambiguousUniqueAlias) {
          proposedName = aliasMatches.first;
          matchedCanonical = aliasMatches.first;
          hasUniqueAliasMatch = true;
          resolvedAliases[entry] = aliasMatches.first;
        } else if (!entryHasConflict && canonicalArtist != null) {
          proposedName = canonicalArtist;
          matchedCanonical = canonicalArtist;
        } else {
          proposedName = entry;
          matchedCanonical = null;
        }

        final isComposer =
            _matchesComposer(entry, composerTokens) ||
            _matchesComposer(proposedName, composerTokens);
        if (isComposer && !composerHints.contains(proposedName)) {
          composerHints.add(proposedName);
        }

        final creditKey = _normalizeArtistKey(proposedName);
        final entryKey = _normalizeArtistKey(entry);
        final existingIndex = creditIndexByKey[creditKey];
        if (existingIndex == null) {
          final newIndex = credits.length;
          credits.add(
            ProposedArtistCredit(
              name: proposedName,
              role: ArtistCreditRole.main,
              isComposerHint: isComposer,
              matchedCanonicalName: matchedCanonical,
            ),
          );
          creditIndexByKey[creditKey] = newIndex;
          creditIndexByKey[entryKey] = newIndex;
          seenCreditKeys.add(creditKey);
          seenCreditKeys.add(entryKey);
        } else {
          creditIndexByKey[entryKey] = existingIndex;
          seenCreditKeys.add(entryKey);
          if (isComposer && !credits[existingIndex].isComposerHint) {
            final existing = credits[existingIndex];
            credits[existingIndex] = ProposedArtistCredit(
              name: existing.name,
              role: existing.role,
              isComposerHint: true,
              matchedCanonicalName: existing.matchedCanonicalName,
            );
          }
        }
      }

      if (hasUniqueAliasMatch) {
        _addUniqueReason(reasons, 'unique_alias_match');
      }

      _appendFeaturedCredits(
        featuredArtists: titleAnalysis.featuredArtists,
        credits: credits,
        seenCreditKeys: seenCreditKeys,
        composerHints: composerHints,
        composerTokens: composerTokens,
        context: context,
      );
      if (composerHints.isNotEmpty) {
        _addUniqueReason(reasons, 'composer_alias_hint');
      }

      final proposal = DeterministicProposal(
        artists: List<ProposedArtistCredit>.unmodifiable(credits),
        cleanedTitle: titleAnalysis.cleanedTitle,
        detectedNoisePhrases: List<String>.unmodifiable(noisePhrases),
        composerHints: List<String>.unmodifiable(composerHints),
        preservedNativeMultiValue: true,
        resolvedAliases: Map<String, String>.unmodifiable(resolvedAliases),
      );

      final isClean =
          !missingTitle &&
          !titleHasFeat &&
          !hasNoise &&
          !hasDirtyNativeEntry &&
          !hasAliasConflict &&
          !hasAmbiguousAlias &&
          composerHints.isEmpty;
      return GateEvaluationResult(
        itemId: item.itemId,
        verdict: isClean ? GateVerdict.clean : GateVerdict.candidateForAi,
        reasons: List<String>.unmodifiable(reasons),
        proposal: proposal,
      );
    }

    // Single artist tag (from rawArtists[0] if present, else rawArtist).
    final singleArtist = distinctNative.isNotEmpty
        ? distinctNative.first
        : rawSingle;

    if (singleArtist.isEmpty) {
      reasons.add('missing_artist_tag');
      final featuredCredits = <ProposedArtistCredit>[];
      final seenCreditKeys = <String>{};
      final composerHints = <String>[];
      _appendFeaturedCredits(
        featuredArtists: titleAnalysis.featuredArtists,
        credits: featuredCredits,
        seenCreditKeys: seenCreditKeys,
        composerHints: composerHints,
        composerTokens: composerTokens,
        context: context,
      );
      if (composerHints.isNotEmpty) {
        _addUniqueReason(reasons, 'composer_alias_hint');
      }
      return GateEvaluationResult(
        itemId: item.itemId,
        verdict: GateVerdict.candidateForAi,
        reasons: List<String>.unmodifiable(reasons),
        proposal:
            (featuredCredits.isNotEmpty ||
                titleAnalysis.cleanedTitle != null ||
                noisePhrases.isNotEmpty)
            ? DeterministicProposal(
                artists: List<ProposedArtistCredit>.unmodifiable(
                  featuredCredits,
                ),
                cleanedTitle: titleAnalysis.cleanedTitle,
                detectedNoisePhrases: List<String>.unmodifiable(noisePhrases),
                composerHints: List<String>.unmodifiable(composerHints),
              )
            : null,
      );
    }

    // Rule 2a: Unique Artist_Alias fast-path (blocked when canonical artist
    // name conflicts with alias target).
    final aliasMatches = context.matchAlias(singleArtist);
    final canonicalArtist = context.matchArtistName(singleArtist);
    final hasCanonicalAliasConflict = _hasCanonicalAliasConflict(
      canonicalArtist,
      aliasMatches,
    );
    if (hasCanonicalAliasConflict) {
      reasons.add('canonical_alias_conflict');
    }

    if (!hasCanonicalAliasConflict &&
        aliasMatches.length == 1 &&
        !titleHasFeat &&
        !hasNoise) {
      reasons.add('unique_alias_match');
      final canonical = aliasMatches.first;
      final isComposer =
          _matchesComposer(singleArtist, composerTokens) ||
          _matchesComposer(canonical, composerTokens);
      if (isComposer) reasons.add('composer_alias_hint');
      final isClean = !missingTitle && !isComposer;
      return GateEvaluationResult(
        itemId: item.itemId,
        verdict: isClean ? GateVerdict.clean : GateVerdict.candidateForAi,
        reasons: List<String>.unmodifiable(reasons),
        proposal: DeterministicProposal(
          artists:
              List<ProposedArtistCredit>.unmodifiable(<ProposedArtistCredit>[
                ProposedArtistCredit(
                  name: canonical,
                  role: ArtistCreditRole.main,
                  isComposerHint: isComposer,
                  matchedCanonicalName: canonical,
                ),
              ]),
          composerHints: isComposer
              ? List<String>.unmodifiable(<String>[canonical])
              : const <String>[],
          resolvedAliases: Map<String, String>.unmodifiable(<String, String>{
            singleArtist: canonical,
          }),
        ),
      );
    }
    if (aliasMatches.length >= 2) {
      reasons.add('ambiguous_alias');
    }

    // Rule 2b: Clean existing Artist.name fast-path (no suspicious delimiters or
    // duplicate tokens, no feat./YouTube noise, no canonical-vs-alias conflict).
    final hasSuspiciousDelimiters = _hasSuspiciousArtistDelimiters(
      singleArtist,
    );
    final duplicateFolded = _foldAdjacentDuplicates(singleArtist);
    final hadDuplicateTokens = duplicateFolded != singleArtist;

    if (canonicalArtist != null &&
        !hasCanonicalAliasConflict &&
        aliasMatches.length < 2 &&
        !hasSuspiciousDelimiters &&
        !hadDuplicateTokens &&
        !titleHasFeat &&
        !hasNoise) {
      reasons.add('clean_known_artist');
      final isComposer = _matchesComposer(singleArtist, composerTokens);
      if (isComposer) reasons.add('composer_alias_hint');
      final isClean = !missingTitle && !isComposer;
      return GateEvaluationResult(
        itemId: item.itemId,
        verdict: isClean ? GateVerdict.clean : GateVerdict.candidateForAi,
        reasons: List<String>.unmodifiable(reasons),
        proposal: DeterministicProposal(
          artists:
              List<ProposedArtistCredit>.unmodifiable(<ProposedArtistCredit>[
                ProposedArtistCredit(
                  name: canonicalArtist,
                  role: ArtistCreditRole.main,
                  isComposerHint: isComposer,
                  matchedCanonicalName: canonicalArtist,
                ),
              ]),
          composerHints: isComposer
              ? List<String>.unmodifiable(<String>[canonicalArtist])
              : const <String>[],
        ),
      );
    }

    if (canonicalArtist != null &&
        (hasSuspiciousDelimiters || hadDuplicateTokens)) {
      reasons.add('dirty_known_artist_delimiters');
    }

    // Rule 3 & Rule 4: Build safe deterministic proposals while conservatively
    // preserving `,`, `&`, `/`, `x`, and CJK/full-width delimiters for AI.
    String workingArtist = singleArtist;
    if (hadDuplicateTokens) {
      workingArtist = duplicateFolded;
      reasons.add('duplicate_tokens_folded');
    }

    final List<String> proposedMainNames;
    if (workingArtist.contains(';')) {
      reasons.add('explicit_semicolon_split');
      var hadPerPartDuplicateFold = false;
      final splitParts = <String>[];
      for (final rawPart in workingArtist.split(';')) {
        final trimmedPart = rawPart.trim();
        if (trimmedPart.isEmpty) continue;
        final foldedPart = _foldAdjacentDuplicates(trimmedPart);
        if (foldedPart != trimmedPart) {
          hadPerPartDuplicateFold = true;
        }
        splitParts.add(foldedPart);
      }
      if (hadPerPartDuplicateFold) {
        _addUniqueReason(reasons, 'duplicate_tokens_folded');
      }
      proposedMainNames = _dedupCaseInsensitive(splitParts);
      if (proposedMainNames.isEmpty) {
        _addUniqueReason(reasons, 'missing_artist_tag');
      }
    } else {
      proposedMainNames = <String>[workingArtist];
    }

    for (final part in proposedMainNames) {
      final collapsedPart = _collapseWhitespace(part);
      if (_conservativeDelimiterPattern.hasMatch(collapsedPart)) {
        _addUniqueReason(reasons, 'conservative_delimiter');
      }
      if (_artistFeatPattern.hasMatch(collapsedPart)) {
        _addUniqueReason(reasons, 'artist_has_feat');
      }
      if (_artistBracketNoisePattern.hasMatch(collapsedPart) ||
          _artistCvPattern.hasMatch(collapsedPart)) {
        _addUniqueReason(reasons, 'artist_bracket_noise');
      }
    }

    final credits = <ProposedArtistCredit>[];
    final seenCreditKeys = <String>{};
    final creditIndexByKey = <String, int>{};
    final composerHints = <String>[];
    final resolvedAliases = <String, String>{};
    var hasUniqueAliasMatch = false;

    for (final name in proposedMainNames) {
      final partCanonical = context.matchArtistName(name);
      final partAliases = context.matchAlias(name);
      final partHasConflict = _hasCanonicalAliasConflict(
        partCanonical,
        partAliases,
      );
      if (partHasConflict) {
        _addUniqueReason(reasons, 'canonical_alias_conflict');
      }
      if (partAliases.length >= 2) {
        _addUniqueReason(reasons, 'ambiguous_alias');
      }

      final String proposedName;
      final String? matchedCanonical;
      if (!partHasConflict && partAliases.length == 1) {
        proposedName = partAliases.first;
        matchedCanonical = partAliases.first;
        hasUniqueAliasMatch = true;
        resolvedAliases[name] = partAliases.first;
      } else if (!partHasConflict && partCanonical != null) {
        proposedName = name;
        matchedCanonical = partCanonical;
      } else {
        proposedName = name;
        matchedCanonical = null;
      }

      final isComposer =
          _matchesComposer(name, composerTokens) ||
          _matchesComposer(proposedName, composerTokens);
      if (isComposer && !composerHints.contains(proposedName)) {
        composerHints.add(proposedName);
      }
      final creditKey = _normalizeArtistKey(proposedName);
      final nameKey = _normalizeArtistKey(name);
      final canonicalKey = matchedCanonical == null
          ? null
          : _normalizeArtistKey(matchedCanonical);
      final existingIndex =
          creditIndexByKey[creditKey] ??
          (canonicalKey == null ? null : creditIndexByKey[canonicalKey]);
      if (existingIndex == null) {
        final newIndex = credits.length;
        credits.add(
          ProposedArtistCredit(
            name: proposedName,
            role: ArtistCreditRole.main,
            isComposerHint: isComposer,
            matchedCanonicalName: matchedCanonical,
          ),
        );
        creditIndexByKey[creditKey] = newIndex;
        creditIndexByKey[nameKey] = newIndex;
        seenCreditKeys.add(creditKey);
        seenCreditKeys.add(nameKey);
        if (canonicalKey != null) {
          creditIndexByKey[canonicalKey] = newIndex;
          seenCreditKeys.add(canonicalKey);
        }
      } else {
        creditIndexByKey[nameKey] = existingIndex;
        seenCreditKeys.add(nameKey);
        if (canonicalKey != null) {
          creditIndexByKey[canonicalKey] = existingIndex;
          seenCreditKeys.add(canonicalKey);
        }
        if (isComposer && !credits[existingIndex].isComposerHint) {
          final existing = credits[existingIndex];
          credits[existingIndex] = ProposedArtistCredit(
            name: existing.name,
            role: existing.role,
            isComposerHint: true,
            matchedCanonicalName: existing.matchedCanonicalName,
          );
        }
      }
    }

    if (hasUniqueAliasMatch) {
      _addUniqueReason(reasons, 'unique_alias_match');
    }

    _appendFeaturedCredits(
      featuredArtists: titleAnalysis.featuredArtists,
      credits: credits,
      seenCreditKeys: seenCreditKeys,
      composerHints: composerHints,
      composerTokens: composerTokens,
      context: context,
    );

    if (composerHints.isNotEmpty) {
      _addUniqueReason(reasons, 'composer_alias_hint');
    }

    if (reasons.isEmpty) {
      reasons.add('unknown_artist');
    }

    return GateEvaluationResult(
      itemId: item.itemId,
      verdict: GateVerdict.candidateForAi,
      reasons: List<String>.unmodifiable(reasons),
      proposal: DeterministicProposal(
        artists: List<ProposedArtistCredit>.unmodifiable(credits),
        cleanedTitle: titleAnalysis.cleanedTitle,
        detectedNoisePhrases: List<String>.unmodifiable(noisePhrases),
        composerHints: List<String>.unmodifiable(composerHints),
        resolvedAliases: Map<String, String>.unmodifiable(resolvedAliases),
      ),
    );
  }

  /// Evaluates a batch of items in order.
  List<GateEvaluationResult> evaluateBatch(
    Iterable<MetadataProbeItem> items, {
    KnownLibraryContext context = KnownLibraryContext.empty,
  }) {
    return items
        .map((item) => evaluate(item, context: context))
        .toList(growable: false);
  }

  void _addUniqueReason(List<String> target, String reason) {
    if (!target.contains(reason)) {
      target.add(reason);
    }
  }

  void _addUniqueNoise(List<String> target, List<String> additions) {
    for (final phrase in additions) {
      if (!target.any((m) => m.toLowerCase() == phrase.toLowerCase())) {
        target.add(phrase);
      }
    }
  }

  bool _hasCanonicalAliasConflict(
    String? canonicalArtist,
    List<String> aliasMatches,
  ) {
    if (canonicalArtist == null || aliasMatches.isEmpty) {
      return false;
    }
    final canonicalKey = _normalizeArtistKey(canonicalArtist);
    return aliasMatches.any(
      (target) => _normalizeArtistKey(target) != canonicalKey,
    );
  }

  void _appendFeaturedCredits({
    required List<String> featuredArtists,
    required List<ProposedArtistCredit> credits,
    required Set<String> seenCreditKeys,
    required List<String> composerHints,
    required Set<String> composerTokens,
    required KnownLibraryContext context,
  }) {
    for (final feat in featuredArtists) {
      final matchedCanonical = context.matchArtistName(feat);
      final featKey = _normalizeArtistKey(feat);
      final canonicalKey = matchedCanonical == null
          ? null
          : _normalizeArtistKey(matchedCanonical);
      if (seenCreditKeys.contains(featKey) ||
          (canonicalKey != null && seenCreditKeys.contains(canonicalKey))) {
        continue;
      }
      seenCreditKeys.add(featKey);
      if (canonicalKey != null) {
        seenCreditKeys.add(canonicalKey);
      }
      final isComposer =
          _matchesComposer(feat, composerTokens) ||
          (matchedCanonical != null &&
              _matchesComposer(matchedCanonical, composerTokens));
      if (isComposer && !composerHints.contains(feat)) {
        composerHints.add(feat);
      }
      credits.add(
        ProposedArtistCredit(
          name: feat,
          role: ArtistCreditRole.featured,
          isComposerHint: isComposer,
          matchedCanonicalName: matchedCanonical,
        ),
      );
    }
  }

  String _normalizeArtistKey(String input) {
    return normalizeArtistName(input);
  }

  static String _collapseWhitespace(String input) {
    if (input.length < 2) return input;
    return input.replaceAll(_multiWhitespacePattern, ' ');
  }

  bool _hasSuspiciousArtistDelimiters(String artist) {
    final normalized = _collapseWhitespace(artist);
    return normalized.contains(';') ||
        _conservativeDelimiterPattern.hasMatch(normalized) ||
        _artistFeatPattern.hasMatch(normalized) ||
        _artistBracketNoisePattern.hasMatch(normalized) ||
        _artistCvPattern.hasMatch(normalized);
  }

  /// Folds adjacent duplicate tokens separated by `,`, `;`, `/`, or CJK/full-width
  /// equivalents `、`, `，`, `；`, `／` (e.g. `LeGrand, LeGrand` -> `LeGrand`).
  String _foldAdjacentDuplicates(String input) {
    var current = trimUnicodeWhitespace(input);
    if (current.isEmpty) return current;

    for (final sep in const <String>[';', '；', ',', '，', '、', '/', '／']) {
      if (!current.contains(sep)) continue;
      final parts = current.split(sep).map(trimUnicodeWhitespace).toList();
      if (parts.length < 2) continue;

      final folded = <String>[];
      var changed = false;
      for (final part in parts) {
        final partKey = _normalizeArtistKey(part);
        if (part.isEmpty || partKey.isEmpty) continue;
        if (folded.isNotEmpty && _normalizeArtistKey(folded.last) == partKey) {
          changed = true;
          continue;
        }
        folded.add(part);
      }
      if (changed && folded.isNotEmpty) {
        final joiner = (sep == '、' || sep == '，' || sep == '；' || sep == '／')
            ? sep
            : '$sep ';
        current = folded.join(joiner);
      }
    }
    return current;
  }

  _TitleAnalysis _analyzeTitle(String rawTitle) {
    if (rawTitle.isEmpty) {
      return const _TitleAnalysis(
        cleanedTitle: null,
        featuredArtists: <String>[],
        noisePhrases: <String>[],
        hasFeatMarker: false,
      );
    }

    final collapsedRawTitle = _collapseWhitespace(rawTitle);
    final noisePhrases = _detectYouTubeNoise(collapsedRawTitle);
    final featured = <String>[];
    var working = rawTitle;

    // 1. Parenthetical feat./ft./featuring (ASCII and full-width brackets),
    // balancing nested parentheses/brackets inside the featured artist name
    // (e.g. `Song (feat. Artist (JP))`).
    working = _extractParentheticalFeat(working, featured);

    // 2. Trailing feat./ft./featuring — allow bracket-prefixed artist names
    // like `(G)I-DLE` or `[Alexandros]` while stopping before trailing
    // parenthetical version/edition suffixes like ` (Acoustic Ver.)`.
    // Collapse consecutive whitespace on the scan copy to guarantee linear-time
    // matching without backtracking on large whitespace runs.
    final trailingScan = identical(working, rawTitle)
        ? collapsedRawTitle
        : _collapseWhitespace(working);
    for (final trailingMatch in _trailingFeatPattern.allMatches(trailingScan)) {
      final rawMarker = trailingMatch.group(1)?.trim().toLowerCase() ?? '';
      final rawFeatured = trailingMatch.group(2)?.trim() ?? '';
      final isNumericFt =
          (rawMarker == 'ft.' || rawMarker == 'ft') &&
          _trailingNumericFtPayloadPattern.hasMatch(rawFeatured);
      if (isNumericFt) {
        continue;
      }
      if (rawFeatured.isNotEmpty) {
        featured.add(rawFeatured);
      }
      final before = _stripTrailingDanglingSeparators(
        trailingScan.substring(0, trailingMatch.start),
      ).trim();
      final after = trailingScan.substring(trailingMatch.end).trim();
      if (after.isEmpty) {
        working = before;
      } else if (before.isEmpty) {
        working = after;
      } else if (after.startsWith('（') || after.startsWith('【')) {
        working = '$before$after';
      } else {
        working = '$before $after';
      }
      break;
    }

    final cleaned = (working.isEmpty || working == rawTitle) ? null : working;
    final dedupedFeatured = _dedupCaseInsensitive(featured);
    final hasFeatMarker =
        dedupedFeatured.isNotEmpty ||
        _titleFeatMarkerPattern.hasMatch(collapsedRawTitle);
    return _TitleAnalysis(
      cleanedTitle: cleaned,
      featuredArtists: dedupedFeatured,
      noisePhrases: noisePhrases,
      hasFeatMarker: hasFeatMarker,
    );
  }

  String _extractParentheticalFeat(String input, List<String> featured) {
    if (input.isEmpty) return input;

    // Single O(N) unified LIFO code-unit stack pass to precompute matching
    // close index across all four bracket families while rejecting interleaved
    // cross-family brackets such as `(feat. A [B)]`.
    List<int>? matchClose;
    List<int>? openStack;

    for (var i = 0; i < input.length; i++) {
      final cu = input.codeUnitAt(i);
      if (cu == 0x28 || cu == 0x5B || cu == 0xFF08 || cu == 0x3010) {
        (openStack ??= <int>[]).add(i);
      } else if (cu == 0x29 || cu == 0x5D || cu == 0xFF09 || cu == 0x3011) {
        if (openStack != null && openStack.isNotEmpty) {
          final openCu = input.codeUnitAt(openStack.last);
          final matches =
              (cu == 0x29 && openCu == 0x28) ||
              (cu == 0x5D && openCu == 0x5B) ||
              (cu == 0xFF09 && openCu == 0xFF08) ||
              (cu == 0x3011 && openCu == 0x3010);
          if (matches) {
            (matchClose ??= List<int>.filled(
              input.length,
              -1,
            ))[openStack.removeLast()] = i;
          }
        }
      }
    }

    if (matchClose == null) return input;

    final segments = <String>[];
    var segmentStart = 0;
    var cursor = 0;
    var modified = false;

    while (cursor < input.length) {
      final closeIdx = matchClose[cursor];
      if (closeIdx == -1) {
        cursor++;
        continue;
      }

      final prefixMatch = _parentheticalFeatPrefixPattern.matchAsPrefix(
        input,
        cursor + 1,
      );
      if (prefixMatch == null) {
        cursor++;
        continue;
      }

      final contentStart = prefixMatch.end;
      if (contentStart > closeIdx) {
        cursor++;
        continue;
      }
      final rawFeatured = input.substring(contentStart, closeIdx).trim();
      if (rawFeatured.isEmpty) {
        cursor++;
        continue;
      }
      final prefixToken = input
          .substring(cursor + 1, prefixMatch.end)
          .trim()
          .toLowerCase();
      if ((prefixToken == 'ft.' || prefixToken == 'ft') &&
          _trailingNumericFtPayloadPattern.hasMatch(rawFeatured)) {
        cursor++;
        continue;
      }

      featured.add(rawFeatured);

      final nextCu = (closeIdx + 1 < input.length)
          ? input.codeUnitAt(closeIdx + 1)
          : -1;
      final suppressSpaceBeforeNext =
          nextCu == -1 ||
          isUnicodeWhitespace(nextCu) ||
          _isNoLeadingSpaceChar(nextCu);

      if (cursor > segmentStart) {
        var seg = input.substring(segmentStart, cursor);
        if (suppressSpaceBeforeNext) {
          seg = seg.trimRight();
        }
        segments.add(seg);
      } else if (suppressSpaceBeforeNext && segments.isNotEmpty) {
        segments[segments.length - 1] = segments.last.trimRight();
      }

      if (!suppressSpaceBeforeNext &&
          segments.isNotEmpty &&
          segments.last.isNotEmpty &&
          !isUnicodeWhitespace(
            segments.last.codeUnitAt(segments.last.length - 1),
          )) {
        segments.add(' ');
      }
      modified = true;
      cursor = closeIdx + 1;
      segmentStart = cursor;
    }

    if (!modified) return input;
    if (segmentStart < input.length) {
      segments.add(input.substring(segmentStart));
    }
    return segments.join().replaceAll(_multiWhitespacePattern, ' ').trim();
  }

  static String _stripTrailingDanglingSeparators(String input) {
    var end = input.length;
    while (end > 0) {
      final cu = input.codeUnitAt(end - 1);
      if (isUnicodeWhitespace(cu) ||
          cu == 0x2D || // -
          cu == 0x2013 || // –
          cu == 0x2014 || // —
          cu == 0x2F || // /
          cu == 0x2C) {
        end--;
      } else {
        break;
      }
    }
    return end == input.length ? input : input.substring(0, end);
  }

  static bool _isNoLeadingSpaceChar(int cu) {
    return cu == 0x2C || // ,
        cu == 0x2E || // .
        cu == 0x3B || // ;
        cu == 0x3A || // :
        cu == 0x21 || // !
        cu == 0x3F || // ?
        cu == 0x29 || // )
        cu == 0x5D || // ]
        cu == 0x3001 || // 、
        cu == 0xFF0C || // ，
        cu == 0x3002 || // 。
        cu == 0xFF08 || // （
        cu == 0xFF09 || // ）
        cu == 0x3010 || // 【
        cu == 0x3011; // 】
  }

  List<String> _detectYouTubeNoise(
    String text, {
    bool includeArtistTopic = false,
  }) {
    final normalized = _collapseWhitespace(text).trim();
    if (normalized.isEmpty) return const <String>[];
    final matches = <String>[];
    final seenLower = <String>{};
    List<int>? covered;
    final patterns = includeArtistTopic
        ? <RegExp>[..._artistOnlyYoutubeNoisePatterns, ..._youtubeNoisePatterns]
        : _youtubeNoisePatterns;
    for (final pattern in patterns) {
      for (final match in pattern.allMatches(normalized)) {
        if (covered != null &&
            match.start < match.end &&
            covered[match.start] != 0 &&
            covered[match.end - 1] != 0) {
          continue;
        }
        final value = match.group(0)?.trim();
        if (value != null && value.isNotEmpty) {
          final firstCu = value.codeUnitAt(0);
          if (firstCu == 0x28 ||
              firstCu == 0x5B ||
              firstCu == 0xFF08 ||
              firstCu == 0x3010) {
            final mask = covered ??= List<int>.filled(normalized.length, 0);
            for (var i = match.start; i < match.end; i++) {
              mask[i] = 1;
            }
          }
          if (seenLower.add(value.toLowerCase())) {
            matches.add(value);
          }
        }
      }
    }
    return matches;
  }

  Set<String> _extractComposerTokens(
    String? composer,
    KnownLibraryContext context,
  ) {
    final trimmed = composer == null ? '' : trimUnicodeWhitespace(composer);
    if (trimmed.isEmpty) return const <String>{};
    final fullKey = _normalizeArtistKey(trimmed);
    if (fullKey.isEmpty) return const <String>{};
    final tokens = <String>{fullKey};
    if (context.matchArtistName(trimmed) != null) {
      return tokens;
    }
    for (final part in trimmed.split(RegExp(r'[,;/、，；／]'))) {
      final clean = _normalizeArtistKey(part);
      if (clean.isNotEmpty) {
        tokens.add(clean);
      }
    }
    return tokens;
  }

  bool _matchesComposer(String candidate, Set<String> composerTokens) {
    if (composerTokens.isEmpty) return false;
    final normalized = _normalizeArtistKey(candidate);
    if (normalized.isEmpty) return false;
    return composerTokens.contains(normalized);
  }

  List<String> _dedupCaseInsensitive(Iterable<String> items) {
    final result = <String>[];
    final seen = <String>{};
    for (final item in items) {
      final key = _normalizeArtistKey(item);
      if (key.isEmpty) continue;
      if (seen.add(key)) {
        result.add(item);
      }
    }
    return result;
  }
}

class _TitleAnalysis {
  final String? cleanedTitle;
  final List<String> featuredArtists;
  final List<String> noisePhrases;
  final bool hasFeatMarker;

  const _TitleAnalysis({
    required this.cleanedTitle,
    required this.featuredArtists,
    required this.noisePhrases,
    required this.hasFeatMarker,
  });
}
