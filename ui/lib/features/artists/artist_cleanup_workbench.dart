// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async' show FutureOr, unawaited;
import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show
        FlutterError,
        FlutterErrorDetails,
        ValueListenable,
        compute,
        listEquals;
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/utils/unicode_normalizer.dart';
import '../../design_system/contracts/lyra_contracts.dart';
import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_button.dart';
import '../../design_system/widgets/lyra_dialog.dart';
import '../../design_system/widgets/lyra_spinner.dart';
import '../metadata_engine/ai_assistant_settings.dart';
import '../metadata_engine/deterministic_metadata_gate.dart';
import '../metadata_engine/llm_metadata_parser_service.dart';
import '../models/artist.dart';
import '../models/artist_governance.dart';
import '../services/music_service.dart';
import 'merge_artist_dialog.dart';
import 'split_artist_dialog.dart';

/// Category of an artist cleanup review queue entry.
enum ArtistCleanupIssueKind { compoundArtist, nearDuplicate }

/// A single human-in-the-loop cleanup candidate surfaced by
/// [ArtistCleanupScanner].
class ArtistCleanupCandidate {
  final String id;
  final ArtistCleanupIssueKind kind;
  final List<Artist> artists;
  final String reasonSummary;
  final double? similarityScore;

  const ArtistCleanupCandidate({
    required this.id,
    required this.kind,
    required this.artists,
    required this.reasonSummary,
    this.similarityScore,
  });
}

class _PlatformBrightnessObserver with WidgetsBindingObserver {
  final VoidCallback onChanged;

  _PlatformBrightnessObserver(this.onChanged);

  @override
  void didChangePlatformBrightness() => onChanged();
}

class _ArtistGovernanceDialogRoute<T> extends RawDialogRoute<T> {
  final ValueListenable<Enum> _themeModeNotifier;
  late final _PlatformBrightnessObserver _brightnessObserver =
      _PlatformBrightnessObserver(_handlePlatformBrightnessChanged);

  _ArtistGovernanceDialogRoute({
    required super.pageBuilder,
    required super.barrierDismissible,
    required super.barrierLabel,
    required ValueListenable<Enum> themeModeNotifier,
  }) : _themeModeNotifier = themeModeNotifier;

  bool get _isDarkBarrier => switch (_themeModeNotifier.value.name) {
    'dark' => true,
    'light' => false,
    _ =>
      WidgetsBinding.instance.platformDispatcher.platformBrightness ==
          Brightness.dark,
  };

  @override
  Color get barrierColor => _isDarkBarrier
      ? LyraColors.charcoal950.withValues(alpha: 0.65)
      : LyraColors.zinc950.withValues(alpha: 0.45);

  @override
  void install() {
    super.install();
    _themeModeNotifier.addListener(_handleThemeModeChanged);
    WidgetsBinding.instance.addObserver(_brightnessObserver);
  }

  void _handleThemeModeChanged() {
    changedExternalState();
  }

  void _handlePlatformBrightnessChanged() {
    if (_themeModeNotifier.value.name == 'system') {
      changedExternalState();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(_brightnessObserver);
    _themeModeNotifier.removeListener(_handleThemeModeChanged);
    super.dispose();
  }
}

/// Hosts an artist governance modal dialog with reactive [LyraDesignSystemScope]
/// theme-mode propagation, reactive barrier color, and safe `mounted` /
/// `route.isCurrent` dismissal.
Future<void> showArtistGovernanceDialog({
  required BuildContext context,
  required String barrierLabel,
  required bool barrierDismissible,
  required Widget Function(BuildContext dialogCtx, VoidCallback closeDialog)
  builder,
}) {
  final scope = LyraDesignSystemScope.of(context);
  return Navigator.of(context, rootNavigator: true).push<void>(
    _ArtistGovernanceDialogRoute<void>(
      barrierDismissible: barrierDismissible,
      barrierLabel: barrierLabel,
      themeModeNotifier: scope.themeModeNotifier,
      pageBuilder: (dialogCtx, _, _) {
        void closeDialog() {
          if (!dialogCtx.mounted) return;
          final route = ModalRoute.of(dialogCtx);
          if (route != null && route.isCurrent) {
            Navigator.of(dialogCtx).pop();
          }
        }

        if (LyraDesignSystemScope.maybeOf(dialogCtx) != null) {
          return Center(child: builder(dialogCtx, closeDialog));
        }
        return ValueListenableBuilder(
          valueListenable: scope.themeModeNotifier,
          builder: (listenCtx, themeMode, _) {
            final isDark = switch (themeMode.name) {
              'dark' => true,
              'light' => false,
              _ =>
                MediaQuery.platformBrightnessOf(listenCtx) == Brightness.dark,
            };
            final resolvedTokens = isDark == scope.tokens.isDark
                ? scope.tokens
                : (isDark ? LyraThemeTokens.dark() : LyraThemeTokens.light());
            return Center(
              child: LyraDesignSystemScope(
                factory: scope.factory,
                tokens: resolvedTokens,
                themeModeNotifier: scope.themeModeNotifier,
                performance: scope.performance,
                child: Builder(
                  builder: (scopedCtx) => builder(scopedCtx, closeDialog),
                ),
              ),
            );
          },
        );
      },
    ),
  );
}

class _CleanupScanRequest {
  final List<Artist> artists;
  final double duplicateSimilarityThreshold;
  final int maxNearDuplicateCandidates;

  const _CleanupScanRequest({
    required this.artists,
    required this.duplicateSimilarityThreshold,
    required this.maxNearDuplicateCandidates,
  });
}

List<ArtistCleanupCandidate> _runCleanupScan(_CleanupScanRequest request) {
  return ArtistCleanupScanner.scan(
    request.artists,
    duplicateSimilarityThreshold: request.duplicateSimilarityThreshold,
    maxNearDuplicateCandidates: request.maxNearDuplicateCandidates,
  );
}

/// Pure Dart scanner combining Tier 0 [DeterministicMetadataGate] compound/noise
/// detection with normalized Levenshtein near-duplicate pair detection.
abstract final class ArtistCleanupScanner {
  /// Catalog size above which [ArtistCleanupWorkbench] offloads scanning to a
  /// background isolate via [compute] to keep the UI isolate responsive.
  static const int asyncScanThreshold = 150;

  static const DeterministicMetadataGate _gate = DeterministicMetadataGate();

  static const Set<String> _compoundReasonCodes = <String>{
    'dirty_known_artist_delimiters',
    'explicit_semicolon_split',
    'conservative_delimiter',
    'artist_has_feat',
    'artist_bracket_noise',
    'duplicate_tokens_folded',
    'youtube_noise',
  };

  static const Set<String> _specificCompoundReasonCodes = <String>{
    'explicit_semicolon_split',
    'conservative_delimiter',
    'artist_has_feat',
    'artist_bracket_noise',
    'duplicate_tokens_folded',
    'youtube_noise',
  };

  /// Default upper bound on near-duplicate pair candidates emitted by [scan]
  /// to prevent quadratic memory or isolate IPC blowup on degenerate catalogs.
  static const int defaultMaxNearDuplicateCandidates = 500;

  static final RegExp _punctuationPattern = RegExp(
    r'[\s\-_.,;:&/\\－–—、，．；／＆・：]+',
  );

  /// Scans [artists] and returns deterministic compound-artist and
  /// near-duplicate pair candidates. Never mutates library state.
  ///
  /// Existing artist aliases are intentionally excluded from scanning so a
  /// self-alias on a compound artist (e.g. "A; B") cannot mask delimiters,
  /// featured credits, duplicate tokens, or bracket/CV noise.
  static List<ArtistCleanupCandidate> scan(
    List<Artist> artists, {
    double duplicateSimilarityThreshold = 0.85,
    int maxNearDuplicateCandidates = defaultMaxNearDuplicateCandidates,
  }) {
    if (duplicateSimilarityThreshold.isNaN ||
        duplicateSimilarityThreshold < 0.0 ||
        duplicateSimilarityThreshold > 1.0) {
      throw ArgumentError.value(
        duplicateSimilarityThreshold,
        'duplicateSimilarityThreshold',
        'Must be a finite value between 0.0 and 1.0.',
      );
    }
    if (maxNearDuplicateCandidates < 0) {
      throw ArgumentError.value(
        maxNearDuplicateCandidates,
        'maxNearDuplicateCandidates',
        'Must be non-negative.',
      );
    }

    // Deduplicate input artists by non-empty trimmed ID and skip rows with
    // empty/whitespace-only IDs so candidate keys never collide and every
    // surfaced artist can be governed by ID.
    final uniqueArtists = <Artist>[];
    final trimmedIds = <String>[];
    final seenIds = <String>{};
    for (final artist in artists) {
      final trimmedId = trimUnicodeWhitespace(artist.id);
      if (trimmedId.isEmpty || !seenIds.add(trimmedId)) {
        continue;
      }
      uniqueArtists.add(artist);
      trimmedIds.add(trimmedId);
    }

    final trimmedNames = <String>[
      for (final a in uniqueArtists) trimUnicodeWhitespace(a.name),
    ];

    final candidates = <ArtistCleanupCandidate>[];
    // Evaluate existing catalog artist names without alias short-circuiting so
    // a self-alias on a compound artist (e.g. "A; B") cannot mask delimiters,
    // featured credits, duplicate tokens, or bracket/CV noise.
    final context = KnownLibraryContext(
      artistNames: trimmedNames.where((n) => n.isNotEmpty),
    );

    // 1. Suspicious compound / noisy artists via DeterministicMetadataGate.
    for (var i = 0; i < uniqueArtists.length; i++) {
      final artist = uniqueArtists[i];
      final name = trimmedNames[i];
      if (name.isEmpty) continue;
      final eval = _gate.evaluate(
        MetadataProbeItem(
          itemId: trimmedIds[i],
          // Catalog-name probe with no backing audio file path.
          sourcePath: '',
          relativePath: '',
          rawArtist: name,
        ),
        context: context,
      );
      final matchedReasons = eval.reasons
          .where(_compoundReasonCodes.contains)
          .toList();
      if (matchedReasons.isNotEmpty) {
        candidates.add(
          ArtistCleanupCandidate(
            id: 'compound:${trimmedIds[i]}',
            kind: ArtistCleanupIssueKind.compoundArtist,
            artists: <Artist>[artist],
            reasonSummary: _describeReasons(matchedReasons),
          ),
        );
      }
    }

    // 2. High-similarity near-duplicate pairs (computed on Unicode runes).
    // Normalize each non-empty artist name once and reuse for both rune
    // Levenshtein and punctuation-stripped exact matching.
    final normalizedNames = <String>[
      for (final name in trimmedNames)
        if (name.isEmpty) '' else normalizeArtistName(name),
    ];
    final normalizedRunes = <List<int>>[
      for (final norm in normalizedNames)
        if (norm.isEmpty) const <int>[] else norm.runes.toList(growable: false),
    ];
    final stripped = <String>[
      for (final norm in normalizedNames)
        if (norm.isEmpty) '' else norm.replaceAll(_punctuationPattern, ''),
    ];
    final strippedRuneLengths = <int>[for (final s in stripped) s.runes.length];

    if (maxNearDuplicateCandidates == 0) {
      return candidates;
    }

    var nearDuplicateCount = 0;
    bool addNearDuplicate(int idxA, int idxB, double similarity) {
      if (nearDuplicateCount >= maxNearDuplicateCandidates) {
        return false;
      }
      final pct = (similarity * 100).round();
      final idA = trimmedIds[idxA];
      final idB = trimmedIds[idxB];
      final orderedArtists = idA.compareTo(idB) <= 0
          ? <Artist>[uniqueArtists[idxA], uniqueArtists[idxB]]
          : <Artist>[uniqueArtists[idxB], uniqueArtists[idxA]];
      candidates.add(
        ArtistCleanupCandidate(
          id: _canonicalPairId(idA, idB),
          kind: ArtistCleanupIssueKind.nearDuplicate,
          artists: orderedArtists,
          reasonSummary: '$pct% name similarity',
          similarityScore: similarity,
        ),
      );
      nearDuplicateCount++;
      return nearDuplicateCount < maxNearDuplicateCandidates;
    }

    // 2a. Exact punctuation-stripped matches (similarity = 1.0), bucketed in
    // O(N). Pair each duplicate against the lexicographically smallest ID in
    // its bucket (star topology) so a K-way collision emits K - 1 pairs instead
    // of K*(K - 1)/2.
    final strippedBuckets = <String, List<int>>{};
    for (var i = 0; i < uniqueArtists.length; i++) {
      if (strippedRuneLengths[i] >= 3) {
        strippedBuckets.putIfAbsent(stripped[i], () => <int>[]).add(i);
      }
    }
    final sortedStrippedKeys = strippedBuckets.keys.toList()..sort();
    outerStripped:
    for (final key in sortedStrippedKeys) {
      final bucket = strippedBuckets[key]!;
      if (bucket.length < 2) continue;
      bucket.sort((a, b) => trimmedIds[a].compareTo(trimmedIds[b]));
      final anchor = bucket.first;
      for (var b = 1; b < bucket.length; b++) {
        if (!addNearDuplicate(anchor, bucket[b], 1.0)) {
          break outerStripped;
        }
      }
    }

    if (nearDuplicateCount >= maxNearDuplicateCandidates) {
      return candidates;
    }

    // 2b. Length-sorted bounded Levenshtein scan for remaining >= 3 rune names.
    // Sorting by rune length lets the inner loop break as soon as the length
    // ratio alone falls strictly below duplicateSimilarityThreshold.
    final eligibleIndices =
        <int>[
          for (var i = 0; i < uniqueArtists.length; i++)
            if (normalizedRunes[i].length >= 3) i,
        ]..sort((a, b) {
          final byLen = normalizedRunes[a].length.compareTo(
            normalizedRunes[b].length,
          );
          return byLen != 0 ? byLen : trimmedIds[a].compareTo(trimmedIds[b]);
        });

    var prevBuf = <int>[];
    var currBuf = <int>[];

    outerLevenshtein:
    for (var posA = 0; posA < eligibleIndices.length; posA++) {
      final idxA = eligibleIndices[posA];
      final runesA = normalizedRunes[idxA];
      final lenA = runesA.length;
      final needed = lenA + 1;
      if (prevBuf.length < needed) {
        prevBuf = List<int>.filled(needed, 0);
        currBuf = List<int>.filled(needed, 0);
      }
      for (var posB = posA + 1; posB < eligibleIndices.length; posB++) {
        final idxB = eligibleIndices[posB];
        final runesB = normalizedRunes[idxB];
        final lenB = runesB.length;
        // Since lenA <= lenB and (1.0 - (lenB - lenA) / lenB) is monotonically
        // non-increasing in lenB, all subsequent indices also fail threshold.
        if (1.0 - ((lenB - lenA) / lenB) < duplicateSimilarityThreshold) {
          break;
        }
        // Skip pairs already covered in the exact stripped-punctuation pass.
        if (strippedRuneLengths[idxA] >= 3 &&
            stripped[idxA] == stripped[idxB]) {
          continue;
        }
        // Pass the shorter sequence (runesA) as `b` so DP row buffers stay
        // bounded by min(|a|, |b|) + 1.
        final dist = _levenshteinBounded(
          runesB,
          runesA,
          maxLen: lenB,
          threshold: duplicateSimilarityThreshold,
          prevBuf: prevBuf,
          currBuf: currBuf,
        );
        if (dist < 0) continue;
        final similarity = 1.0 - (dist / lenB);
        if (similarity >= duplicateSimilarityThreshold) {
          if (!addNearDuplicate(idxA, idxB, similarity)) {
            break outerLevenshtein;
          }
        }
      }
    }

    return candidates;
  }

  static String _canonicalPairId(String idA, String idB) {
    final first = idA.compareTo(idB) <= 0 ? idA : idB;
    final second = idA.compareTo(idB) <= 0 ? idB : idA;
    return 'dup:${first.length}:$first:${second.length}:$second';
  }

  static String _describeReasons(List<String> reasons) {
    final hasSpecific = reasons.any(_specificCompoundReasonCodes.contains);
    final labels = <String>[];
    for (final r in reasons) {
      switch (r) {
        case 'explicit_semicolon_split':
          labels.add('Contains ";" separator');
        case 'conservative_delimiter':
          labels.add('Possible compound delimiters (e.g. , & / ； 、)');
        case 'dirty_known_artist_delimiters':
          if (!hasSpecific) {
            labels.add('Possible compound delimiters (e.g. , & / ; 、)');
          }
        case 'artist_has_feat':
          labels.add('Contains featured credit (feat./ft.)');
        case 'artist_bracket_noise':
          labels.add('Contains bracketed/CV noise');
        case 'duplicate_tokens_folded':
          labels.add('Duplicate repeated artist token');
        case 'youtube_noise':
          labels.add('Streaming/YouTube suffix noise');
      }
    }
    return labels.toSet().join(' · ');
  }

  /// Computes Levenshtein distance using reusable scratch buffers, returning
  /// `-1` early if every entry in a DP row already falls strictly below
  /// [threshold] under the exact same IEEE-754 expression used for matching.
  static int _levenshteinBounded(
    List<int> a,
    List<int> b, {
    required int maxLen,
    required double threshold,
    required List<int> prevBuf,
    required List<int> currBuf,
  }) {
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;

    var prev = prevBuf;
    var curr = currBuf;
    final bLen = b.length;
    for (var j = 0; j <= bLen; j++) {
      prev[j] = j;
    }

    for (var i = 1; i <= a.length; i++) {
      curr[0] = i;
      var rowMin = i;
      final ca = a[i - 1];
      for (var j = 1; j <= bLen; j++) {
        final cost = ca == b[j - 1] ? 0 : 1;
        final val = math.min(
          math.min(curr[j - 1] + 1, prev[j] + 1),
          prev[j - 1] + cost,
        );
        curr[j] = val;
        if (val < rowMin) rowMin = val;
      }
      if (1.0 - (rowMin / maxLen) < threshold) {
        return -1;
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }
    return prev[bLen];
  }
}

enum _CleanupFilter { all, compound, duplicates }

/// Human-in-the-loop Artist Cleanup Workbench surfacing compound artists and
/// near-duplicate pairs so users can explicitly review and trigger
/// [SplitArtistDialog] or [MergeArtistDialog].
class ArtistCleanupWorkbench extends StatefulWidget {
  final List<Artist> artists;
  final Map<String, List<String>> aliasesByAlias;
  final MusicService musicService;
  final AiAssistantSettingsController? aiSettingsController;
  final LlmMetadataParserService? parserService;
  final FutureOr<void> Function()? onLibraryMutated;
  final VoidCallback onClose;

  /// Optional overrides for delegating split/merge launches (useful in tests or
  /// shell-level orchestration). Callers supplying these overrides own
  /// completion handling and refreshing [artists] / [aliasesByAlias].
  final ValueChanged<Artist>? onRequestSplit;
  final ValueChanged<List<Artist>>? onRequestMerge;

  const ArtistCleanupWorkbench({
    super.key,
    required this.artists,
    this.aliasesByAlias = const <String, List<String>>{},
    required this.musicService,
    this.aiSettingsController,
    this.parserService,
    this.onLibraryMutated,
    required this.onClose,
    this.onRequestSplit,
    this.onRequestMerge,
  });

  @override
  State<ArtistCleanupWorkbench> createState() => _ArtistCleanupWorkbenchState();
}

class _ArtistCleanupWorkbenchState extends State<ArtistCleanupWorkbench> {
  late List<Artist> _artists;
  late Map<String, List<String>> _aliasesByAlias;
  List<ArtistCleanupCandidate> _candidates = const <ArtistCleanupCandidate>[];
  bool _isScanning = false;
  bool _isRefreshing = false;
  bool _isActionDialogOpen = false;
  String? _refreshError;
  String? _aliasWarning;
  int _scanRequestSeq = 0;
  int _refreshRequestSeq = 0;
  final Set<String> _dismissedKeys = <String>{};
  final ScrollController _scrollController = ScrollController();

  static String _dismissKey(ArtistCleanupCandidate candidate) {
    final buf = StringBuffer(candidate.id);
    for (final artist in candidate.artists) {
      final norm = normalizeArtistName(artist.name);
      buf
        ..write('|')
        ..write(norm.length)
        ..write(':')
        ..write(norm);
    }
    return buf.toString();
  }

  _CleanupFilter _filter = _CleanupFilter.all;

  static String _normalizeAliasKey(String raw) {
    return normalizeArtistName(raw);
  }

  static Map<String, List<String>> _buildAliasesByAliasMap(
    List<ArtistAlias> aliases,
    List<Artist> artists,
  ) {
    if (aliases.isEmpty) return const <String, List<String>>{};
    final artistNameById = <String, String>{
      for (final artist in artists)
        if (trimUnicodeWhitespace(artist.id).isNotEmpty &&
            trimUnicodeWhitespace(artist.name).isNotEmpty)
          trimUnicodeWhitespace(artist.id): trimUnicodeWhitespace(artist.name),
    };
    final grouped = <String, List<String>>{};
    final seenNormalizedByKey = <String, Set<String>>{};
    for (final alias in aliases) {
      final fromNormalized = _normalizeAliasKey(alias.aliasNormalized);
      final normalizedKey = fromNormalized.isNotEmpty
          ? fromNormalized
          : _normalizeAliasKey(alias.aliasName);
      if (normalizedKey.isEmpty) continue;
      final canonicalName = trimUnicodeWhitespace(
        artistNameById[trimUnicodeWhitespace(alias.artistId)] ??
            alias.artistName,
      );
      if (canonicalName.isEmpty) continue;
      final normalizedCanonical = _normalizeAliasKey(canonicalName);
      if (normalizedCanonical.isEmpty) continue;
      final seen = seenNormalizedByKey.putIfAbsent(
        normalizedKey,
        () => <String>{},
      );
      if (seen.add(normalizedCanonical)) {
        grouped.putIfAbsent(normalizedKey, () => <String>[]).add(canonicalName);
      }
    }
    if (grouped.isEmpty) return const <String, List<String>>{};
    return Map<String, List<String>>.unmodifiable({
      for (final entry in grouped.entries)
        entry.key: List<String>.unmodifiable(entry.value),
    });
  }

  @override
  void initState() {
    super.initState();
    _artists = List<Artist>.from(widget.artists);
    _aliasesByAlias = widget.aliasesByAlias;
    _startScan(_artists, inInitState: true);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToTop() {
    if (_scrollController.hasClients && _scrollController.offset > 0.0) {
      _scrollController.jumpTo(0.0);
    }
  }

  static bool _aliasesStructurallyEqual(
    Map<String, List<String>> a,
    Map<String, List<String>> b,
  ) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      final otherList = b[entry.key];
      if (otherList == null || !listEquals(entry.value, otherList)) {
        return false;
      }
    }
    return true;
  }

  @override
  void didUpdateWidget(covariant ArtistCleanupWorkbench oldWidget) {
    super.didUpdateWidget(oldWidget);
    final serviceChanged = !identical(
      oldWidget.musicService,
      widget.musicService,
    );
    final artistsChanged = !listEquals(oldWidget.artists, widget.artists);
    final aliasesChanged = !_aliasesStructurallyEqual(
      oldWidget.aliasesByAlias,
      widget.aliasesByAlias,
    );

    if (serviceChanged) {
      _refreshRequestSeq++;
      _isRefreshing = false;
      _dismissedKeys.clear();
      _filter = _CleanupFilter.all;
      _artists = List<Artist>.from(widget.artists);
      _aliasesByAlias = widget.aliasesByAlias;
      _refreshError = null;
      _aliasWarning = null;
      _startScan(_artists, inInitState: true);
      return;
    }

    // Keep an authoritative post-mutation reload in flight rather than letting
    // an intermediate parent rebuild clobber it with stale snapshots.
    if (_isRefreshing) {
      return;
    }

    if (aliasesChanged) {
      _aliasesByAlias = widget.aliasesByAlias;
      _aliasWarning = null;
    }
    if (artistsChanged) {
      _refreshRequestSeq++;
      _artists = List<Artist>.from(widget.artists);
      _refreshError = null;
      _startScan(_artists, inInitState: true);
    }
  }

  void _startScan(List<Artist> artists, {bool inInitState = false}) {
    final seq = ++_scanRequestSeq;
    if (artists.length <= ArtistCleanupScanner.asyncScanThreshold) {
      try {
        final results = ArtistCleanupScanner.scan(artists);
        if (inInitState) {
          _candidates = results;
          _isScanning = false;
        } else if (mounted) {
          setState(() {
            _candidates = results;
            _isScanning = false;
          });
        }
      } catch (error, stackTrace) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'lyra_artists',
            context: ErrorDescription(
              'while scanning artist catalog in ArtistCleanupWorkbench',
            ),
          ),
        );
        const scanError =
            'Failed to scan artist catalog. Retry to reload and scan again.';
        if (inInitState) {
          _candidates = const <ArtistCleanupCandidate>[];
          _isScanning = false;
          _refreshError = scanError;
        } else if (mounted) {
          setState(() {
            _candidates = const <ArtistCleanupCandidate>[];
            _isScanning = false;
            _refreshError = scanError;
          });
        }
      }
      return;
    }

    if (inInitState) {
      _candidates = const <ArtistCleanupCandidate>[];
      _isScanning = true;
    } else if (mounted) {
      setState(() {
        _candidates = const <ArtistCleanupCandidate>[];
        _isScanning = true;
      });
    }

    final request = _CleanupScanRequest(
      artists: List<Artist>.unmodifiable(artists),
      duplicateSimilarityThreshold: 0.85,
      maxNearDuplicateCandidates:
          ArtistCleanupScanner.defaultMaxNearDuplicateCandidates,
    );

    unawaited(
      compute(_runCleanupScan, request)
          .then((results) {
            if (!mounted || seq != _scanRequestSeq) return;
            setState(() {
              _candidates = results;
              _isScanning = false;
            });
          })
          .catchError((Object error, StackTrace stackTrace) {
            if (!mounted || seq != _scanRequestSeq) return;
            FlutterError.reportError(
              FlutterErrorDetails(
                exception: error,
                stack: stackTrace,
                library: 'lyra_artists',
                context: ErrorDescription(
                  'while scanning artist catalog in ArtistCleanupWorkbench',
                ),
              ),
            );
            setState(() {
              _candidates = const <ArtistCleanupCandidate>[];
              _isScanning = false;
              _refreshError =
                  'Failed to scan artist catalog. Retry to reload and scan again.';
            });
          }),
    );
  }

  Future<void> _handleMutationCompleted() async {
    final seq = ++_refreshRequestSeq;
    _scanRequestSeq++;
    _isRefreshing = true;
    if (mounted) {
      setState(() {
        _isScanning = true;
        _refreshError = null;
        _aliasWarning = null;
      });
    }
    try {
      await widget.onLibraryMutated?.call();
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'lyra_artists',
          context: ErrorDescription(
            'while notifying parent onLibraryMutated from ArtistCleanupWorkbench',
          ),
        ),
      );
    }
    if (!mounted || seq != _refreshRequestSeq) return;
    await _reloadWorkbenchData(existingSeq: seq);
  }

  Future<void> _reloadWorkbenchData({int? existingSeq}) async {
    final seq = existingSeq ?? ++_refreshRequestSeq;
    if (existingSeq == null) {
      _scanRequestSeq++;
      _isRefreshing = true;
      if (mounted) {
        setState(() {
          _isScanning = true;
          _refreshError = null;
          _aliasWarning = null;
        });
      }
    }
    List<Artist> freshArtists;
    try {
      freshArtists = await widget.musicService.getArtists();
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'lyra_artists',
          context: ErrorDescription(
            'while reloading artists in ArtistCleanupWorkbench',
          ),
        ),
      );
      if (!mounted || seq != _refreshRequestSeq) return;
      _isRefreshing = false;
      setState(() {
        _candidates = const <ArtistCleanupCandidate>[];
        _isScanning = false;
        _refreshError =
            'Failed to refresh artist list after changes. Retry to reload before making further edits.';
      });
      _scrollToTop();
      return;
    }
    if (!mounted || seq != _refreshRequestSeq) return;
    List<ArtistAlias>? freshAliases;
    String? aliasWarning;
    try {
      freshAliases = await widget.musicService.listArtistAliases();
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'lyra_artists',
          context: ErrorDescription(
            'while reloading artist aliases in ArtistCleanupWorkbench',
          ),
        ),
      );
      aliasWarning =
          'Artist aliases could not be refreshed; alias hints may be outdated.';
    }
    if (!mounted || seq != _refreshRequestSeq) return;
    _isRefreshing = false;
    _artists = List<Artist>.from(freshArtists);
    if (freshAliases != null) {
      _aliasesByAlias = _buildAliasesByAliasMap(freshAliases, _artists);
    }
    _refreshError = null;
    _aliasWarning = aliasWarning;
    if (aliasWarning != null) {
      _scrollToTop();
    }
    _startScan(_artists);
  }

  void _showActionDialog({
    required String barrierLabel,
    required Widget Function(BuildContext dialogCtx, VoidCallback closeDialog)
    builder,
  }) {
    if (_isActionDialogOpen) return;
    _isActionDialogOpen = true;
    try {
      unawaited(
        showArtistGovernanceDialog(
          context: context,
          barrierLabel: barrierLabel,
          barrierDismissible: false,
          builder: builder,
        ).whenComplete(() {
          _isActionDialogOpen = false;
        }),
      );
    } catch (_) {
      _isActionDialogOpen = false;
      rethrow;
    }
  }

  void _openSplitDialog(ArtistCleanupCandidate candidate) {
    if (candidate.artists.isEmpty) return;
    final artist = candidate.artists.first;
    if (widget.onRequestSplit != null) {
      widget.onRequestSplit!(artist);
      return;
    }
    final openedService = widget.musicService;
    _showActionDialog(
      barrierLabel: 'Split Artist',
      builder: (_, closeDialog) => SplitArtistDialog(
        sourceArtist: artist,
        allArtists: _artists,
        aliasesByAlias: _aliasesByAlias,
        musicService: openedService,
        aiSettingsController: widget.aiSettingsController,
        parserService: widget.parserService,
        onCompleted: (SplitArtistResult _) {
          if (!mounted || !identical(widget.musicService, openedService)) {
            return;
          }
          unawaited(_handleMutationCompleted());
        },
        onClose: closeDialog,
      ),
    );
  }

  void _openMergeDialog(ArtistCleanupCandidate candidate) {
    if (candidate.artists.length < 2) return;
    if (widget.onRequestMerge != null) {
      widget.onRequestMerge!(candidate.artists);
      return;
    }
    final openedService = widget.musicService;
    _showActionDialog(
      barrierLabel: 'Merge Artists',
      builder: (_, closeDialog) => MergeArtistDialog(
        selectedArtists: candidate.artists,
        musicService: openedService,
        onCompleted: (MergeArtistResult _) {
          if (!mounted || !identical(widget.musicService, openedService)) {
            return;
          }
          unawaited(_handleMutationCompleted());
        },
        onClose: closeDialog,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final scaledFontSize = MediaQuery.textScalerOf(context).scale(14.0);
    final buttonHeight = scaledFontSize > 14.0
        ? math.max(36.0, scaledFontSize * 1.5 + 14.0)
        : 36.0;
    final showCounts = !_isScanning && _refreshError == null;
    final active = _candidates
        .where((c) => !_dismissedKeys.contains(_dismissKey(c)))
        .toList();
    final compoundCount = active
        .where((c) => c.kind == ArtistCleanupIssueKind.compoundArtist)
        .length;
    final duplicateCount = active
        .where((c) => c.kind == ArtistCleanupIssueKind.nearDuplicate)
        .length;

    final visible = active.where((c) {
      switch (_filter) {
        case _CleanupFilter.all:
          return true;
        case _CleanupFilter.compound:
          return c.kind == ArtistCleanupIssueKind.compoundArtist;
        case _CleanupFilter.duplicates:
          return c.kind == ArtistCleanupIssueKind.nearDuplicate;
      }
    }).toList();

    return LyraDialog(
      key: const Key('artist_cleanup_workbench'),
      constraints: const BoxConstraints(maxWidth: 680.0, maxHeight: 680.0),
      title: Text('Clean Up Artists', style: LyraTypography.h3(tokens)),
      description: Text(
        'Review compound credits and near-duplicate artist names. No changes are applied until you confirm each split or merge.',
        style: LyraTypography.muted(tokens),
      ),
      onClose: widget.onClose,
      actions: [
        LyraButton.outline(
          key: const Key('artist_cleanup_close_btn'),
          size: LyraButtonSize.sm,
          height: buttonHeight,
          onPressed: widget.onClose,
          child: const Text('Done'),
        ),
      ],
      child: LayoutBuilder(
        builder: (context, bodyConstraints) {
          final hasCandidates =
              _refreshError == null && !_isScanning && visible.isNotEmpty;
          final useVirtualization = hasCandidates && visible.length > 12;
          final maxBodyHeight = bodyConstraints.hasBoundedHeight
              ? bodyConstraints.maxHeight
              : (MediaQuery.sizeOf(context).height - 260.0).clamp(160.0, 440.0);
          final maxChipLabelWidth = (bodyConstraints.maxWidth - 36.0).clamp(
            48.0,
            double.infinity,
          );

          final scrollView = CustomScrollView(
            key: const Key('artist_cleanup_list'),
            controller: _scrollController,
            shrinkWrap: !useVirtualization,
            slivers: [
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Filter bar
                    Wrap(
                      spacing: LyraSpacing.xs,
                      runSpacing: LyraSpacing.xs,
                      children: [
                        _FilterChipButton(
                          key: const Key('cleanup_filter_all'),
                          label: showCounts ? 'All (${active.length})' : 'All',
                          selected: _filter == _CleanupFilter.all,
                          maxLabelWidth: maxChipLabelWidth,
                          height: buttonHeight,
                          onPressed: () {
                            setState(() => _filter = _CleanupFilter.all);
                            _scrollToTop();
                          },
                        ),
                        _FilterChipButton(
                          key: const Key('cleanup_filter_compound'),
                          label: showCounts
                              ? 'Compound ($compoundCount)'
                              : 'Compound',
                          selected: _filter == _CleanupFilter.compound,
                          maxLabelWidth: maxChipLabelWidth,
                          height: buttonHeight,
                          onPressed: () {
                            setState(() => _filter = _CleanupFilter.compound);
                            _scrollToTop();
                          },
                        ),
                        _FilterChipButton(
                          key: const Key('cleanup_filter_duplicates'),
                          label: showCounts
                              ? 'Near Duplicates ($duplicateCount)'
                              : 'Near Duplicates',
                          selected: _filter == _CleanupFilter.duplicates,
                          maxLabelWidth: maxChipLabelWidth,
                          height: buttonHeight,
                          onPressed: () {
                            setState(() => _filter = _CleanupFilter.duplicates);
                            _scrollToTop();
                          },
                        ),
                      ],
                    ),
                    if (_aliasWarning != null && _refreshError == null) ...[
                      const SizedBox(height: LyraSpacing.sm),
                      Semantics(
                        liveRegion: true,
                        child: Container(
                          key: const Key('artist_cleanup_alias_warning'),
                          padding: const EdgeInsets.all(LyraSpacing.sm),
                          decoration: BoxDecoration(
                            color: tokens.card,
                            borderRadius: LyraRadius.mdRadius,
                            border: Border.all(
                              color: tokens.warning.withValues(alpha: 0.5),
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                LucideIcons.triangleAlert,
                                size: 14.0,
                                color: tokens.warning,
                              ),
                              const SizedBox(width: LyraSpacing.sm),
                              Expanded(
                                child: Text(
                                  _aliasWarning!,
                                  style: LyraTypography.small(tokens),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: LyraSpacing.md),
                  ],
                ),
              ),
              if (_refreshError != null)
                SliverToBoxAdapter(
                  child: Semantics(
                    liveRegion: true,
                    child: Container(
                      key: const Key('artist_cleanup_refresh_error'),
                      padding: const EdgeInsets.all(LyraSpacing.md),
                      decoration: BoxDecoration(
                        color: tokens.card,
                        borderRadius: LyraRadius.mdRadius,
                        border: Border.all(color: tokens.destructive),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                LucideIcons.triangleAlert,
                                size: 16.0,
                                color: tokens.destructive,
                              ),
                              const SizedBox(width: LyraSpacing.sm),
                              Expanded(
                                child: Text(
                                  _refreshError!,
                                  style: LyraTypography.small(tokens),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: LyraSpacing.sm),
                          LyraButton.outline(
                            key: const Key('artist_cleanup_retry_btn'),
                            size: LyraButtonSize.sm,
                            height: buttonHeight,
                            onPressed: () => unawaited(_reloadWorkbenchData()),
                            leading: const Icon(
                              LucideIcons.refreshCw,
                              size: 14.0,
                            ),
                            child: const Text('Retry'),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else if (_isScanning)
                SliverToBoxAdapter(
                  child: Padding(
                    key: const Key('artist_cleanup_scanning_indicator'),
                    padding: const EdgeInsets.symmetric(
                      vertical: LyraSpacing.xl,
                    ),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const LyraSpinner(size: 20.0),
                          const SizedBox(height: LyraSpacing.sm),
                          Text(
                            'Scanning ${_artists.length} artists...',
                            style: LyraTypography.muted(tokens),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else if (visible.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: LyraSpacing.xl,
                    ),
                    child: Center(
                      child: Text(
                        active.isEmpty
                            ? 'No compound artists or near-duplicates detected.'
                            : 'No candidates in this filter.',
                        key: const Key('artist_cleanup_empty_text'),
                        style: LyraTypography.muted(tokens),
                      ),
                    ),
                  ),
                )
              else
                SliverList.separated(
                  itemCount: visible.length,
                  separatorBuilder: (_, _) =>
                      const SizedBox(height: LyraSpacing.sm),
                  itemBuilder: (context, index) {
                    final candidate = visible[index];
                    final isCompound =
                        candidate.kind == ArtistCleanupIssueKind.compoundArtist;
                    final title = isCompound
                        ? (candidate.artists.isNotEmpty
                              ? candidate.artists.first.displayName
                              : '')
                        : candidate.artists
                              .map((a) => a.displayName)
                              .join('  ↔  ');

                    return Container(
                      key: Key('cleanup_candidate_${candidate.id}'),
                      padding: const EdgeInsets.all(LyraSpacing.md),
                      decoration: BoxDecoration(
                        color: tokens.card,
                        borderRadius: LyraRadius.mdRadius,
                        border: Border.all(color: tokens.borderSubtle),
                      ),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final maxActionLabelWidth =
                              (constraints.maxWidth - 72.0).clamp(
                                40.0,
                                double.infinity,
                              );
                          return Wrap(
                            spacing: LyraSpacing.md,
                            runSpacing: LyraSpacing.sm,
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: math.min(
                                    360.0,
                                    constraints.maxWidth,
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: LyraTypography.small(
                                        tokens,
                                      ).copyWith(fontWeight: FontWeight.w600),
                                    ),
                                    const SizedBox(height: LyraSpacing.xs),
                                    Text(
                                      candidate.reasonSummary,
                                      style: LyraTypography.small(
                                        tokens,
                                      ).copyWith(color: tokens.textMuted),
                                    ),
                                  ],
                                ),
                              ),
                              Wrap(
                                spacing: LyraSpacing.xs,
                                runSpacing: LyraSpacing.xs,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  LyraButton.ghost(
                                    key: Key('cleanup_dismiss_${candidate.id}'),
                                    size: LyraButtonSize.sm,
                                    height: buttonHeight,
                                    onPressed: () {
                                      setState(
                                        () => _dismissedKeys.add(
                                          _dismissKey(candidate),
                                        ),
                                      );
                                    },
                                    child: ConstrainedBox(
                                      constraints: BoxConstraints(
                                        maxWidth: maxActionLabelWidth,
                                      ),
                                      child: const Text(
                                        'Dismiss',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ),
                                  LyraButton.outline(
                                    key: Key('cleanup_action_${candidate.id}'),
                                    size: LyraButtonSize.sm,
                                    height: buttonHeight,
                                    onPressed: isCompound
                                        ? () => _openSplitDialog(candidate)
                                        : () => _openMergeDialog(candidate),
                                    leading: Icon(
                                      isCompound
                                          ? LucideIcons.gitFork
                                          : LucideIcons.gitMerge,
                                      size: 14.0,
                                    ),
                                    child: ConstrainedBox(
                                      constraints: BoxConstraints(
                                        maxWidth: maxActionLabelWidth,
                                      ),
                                      child: Text(
                                        isCompound
                                            ? 'Split / Normalize...'
                                            : 'Merge...',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          );
                        },
                      ),
                    );
                  },
                ),
            ],
          );

          if (useVirtualization) {
            return SizedBox(
              height: math.min(maxBodyHeight, 440.0),
              child: scrollView,
            );
          }
          return ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxBodyHeight),
            child: scrollView,
          );
        },
      ),
    );
  }
}

class _FilterChipButton extends StatelessWidget {
  final String label;
  final bool selected;
  final double maxLabelWidth;
  final double height;
  final VoidCallback onPressed;

  const _FilterChipButton({
    super.key,
    required this.label,
    required this.selected,
    required this.maxLabelWidth,
    required this.height,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final labelWidget = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxLabelWidth),
      child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
    return Semantics(
      selected: selected,
      button: true,
      child: selected
          ? LyraButton.secondary(
              size: LyraButtonSize.sm,
              height: height,
              onPressed: onPressed,
              child: labelWidget,
            )
          : LyraButton.ghost(
              size: LyraButtonSize.sm,
              height: height,
              onPressed: onPressed,
              child: labelWidget,
            ),
    );
  }
}
