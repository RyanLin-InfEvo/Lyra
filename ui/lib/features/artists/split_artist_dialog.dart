// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/utils/unicode_normalizer.dart';
import '../../design_system/contracts/lyra_contracts.dart';
import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_button.dart';
import '../../design_system/widgets/lyra_checkbox.dart';
import '../../design_system/widgets/lyra_dialog.dart';
import '../../design_system/widgets/lyra_input.dart';
import '../../design_system/widgets/lyra_spinner.dart';
import '../../design_system/widgets/lyra_tooltip.dart';
import '../metadata_engine/adaptive_triage_router.dart';
import '../metadata_engine/ai_assistant_settings.dart';
import '../metadata_engine/deterministic_metadata_gate.dart';
import '../metadata_engine/llm_metadata_parser_service.dart';
import '../models/artist.dart';
import '../models/artist_governance.dart';
import '../models/track.dart';
import '../services/music_service.dart';

/// Optional AI suggestion hook for [SplitArtistDialog] (overridable in tests).
typedef SplitArtistAiSuggester =
    Future<List<ProposedArtistCredit>> Function(
      Artist sourceArtist,
      List<Track> affectedTracks,
    );

class _SplitTargetRow {
  final TextEditingController nameController;
  String role;
  bool recordSourceAsAlias;

  _SplitTargetRow({
    required String name,
    this.role = 'main',
    this.recordSourceAsAlias = false,
  }) : nameController = TextEditingController(text: name);

  void dispose() {
    nameController.dispose();
  }
}

/// Dialog for splitting or normalizing a single compound/noisy [Artist] into
/// one or more canonical artists with explicit roles and optional alias
/// recording (`splitArtist`).
class SplitArtistDialog extends StatefulWidget {
  final Artist sourceArtist;
  final List<Artist> allArtists;
  final Map<String, List<String>> aliasesByAlias;
  final MusicService musicService;
  final AiAssistantSettingsController? aiSettingsController;
  final LlmMetadataParserService? parserService;
  final SplitArtistAiSuggester? customAiSuggester;
  final ValueChanged<SplitArtistResult>? onCompleted;
  final VoidCallback onClose;

  const SplitArtistDialog({
    super.key,
    required this.sourceArtist,
    this.allArtists = const <Artist>[],
    this.aliasesByAlias = const <String, List<String>>{},
    required this.musicService,
    this.aiSettingsController,
    this.parserService,
    this.customAiSuggester,
    this.onCompleted,
    required this.onClose,
  });

  @override
  State<SplitArtistDialog> createState() => _SplitArtistDialogState();
}

class _SplitArtistDialogState extends State<SplitArtistDialog> {
  static const DeterministicMetadataGate _gate = DeterministicMetadataGate();
  static const Set<String> _llmFallbackFailureWarnings = <String>{
    'malformed_llm_json',
    'missing_llm_item',
    'empty_artists_rejected',
  };

  final List<_SplitTargetRow> _targets = <_SplitTargetRow>[];
  List<Track> _affectedTracks = const <Track>[];
  bool _isLoadingTracks = true;
  bool _tracksLoadFailed = false;
  bool _isSuggestingAi = false;
  bool _isSubmitting = false;
  bool _deleteSourceIfEmpty = true;
  String? _errorMessage;
  CancellationToken? _aiSuggestToken;
  int _tracksLoadSeq = 0;
  int _submitRequestSeq = 0;

  late String _activeSourceArtistId;
  late MusicService _lastSyncedService;

  bool get _isAiAvailable =>
      widget.customAiSuggester != null ||
      (widget.aiSettingsController?.settings.enabled ?? false);

  @override
  void initState() {
    super.initState();
    _activeSourceArtistId = widget.sourceArtist.id;
    _lastSyncedService = widget.musicService;
    widget.aiSettingsController?.addListener(_handleAiSettingsChanged);
    _seedInitialTargets();
    _loadAffectedTracks();
  }

  void _cancelAiSuggestIfUnavailable() {
    if (!_isAiAvailable && (_isSuggestingAi || _aiSuggestToken != null)) {
      _aiSuggestToken?.cancel();
      _aiSuggestToken = null;
      _isSuggestingAi = false;
    }
  }

  void _handleAiSettingsChanged() {
    if (!mounted) return;
    setState(() {
      _cancelAiSuggestIfUnavailable();
    });
  }

  @override
  void didUpdateWidget(covariant SplitArtistDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(
      oldWidget.aiSettingsController,
      widget.aiSettingsController,
    )) {
      oldWidget.aiSettingsController?.removeListener(_handleAiSettingsChanged);
      widget.aiSettingsController?.addListener(_handleAiSettingsChanged);
    }
    _cancelAiSuggestIfUnavailable();
    if (_isSubmitting) {
      // Keep active split submission locked until it settles; external changes
      // are synced once submission finishes.
      return;
    }
    _syncFromWidget(suppressSetState: true);
  }

  /// Synchronizes local state when [widget.sourceArtist] or
  /// [widget.musicService] changed. Returns `true` if either input changed.
  bool _syncFromWidget({required bool suppressSetState}) {
    final sourceChanged = _activeSourceArtistId != widget.sourceArtist.id;
    final serviceChanged = !identical(_lastSyncedService, widget.musicService);
    if (!sourceChanged && !serviceChanged) return false;

    List<_SplitTargetRow> removedRows = const <_SplitTargetRow>[];
    void applyState() {
      _lastSyncedService = widget.musicService;
      if (sourceChanged) {
        _activeSourceArtistId = widget.sourceArtist.id;
        _aiSuggestToken?.cancel();
        _aiSuggestToken = null;
        _submitRequestSeq++;
        _isSuggestingAi = false;
        _deleteSourceIfEmpty = true;
        _errorMessage = null;
        _affectedTracks = const <Track>[];
        _isLoadingTracks = true;
        _tracksLoadFailed = false;
        removedRows = List<_SplitTargetRow>.from(_targets);
        _targets.clear();
        _seedInitialTargets();
      } else {
        _affectedTracks = const <Track>[];
        _isLoadingTracks = true;
        _tracksLoadFailed = false;
        _errorMessage = null;
      }
    }

    if (suppressSetState) {
      applyState();
    } else {
      setState(applyState);
    }

    _disposeRowsAfterFrame(removedRows);
    _loadAffectedTracks();
    return true;
  }

  void _disposeRowsAfterFrame(List<_SplitTargetRow> rows) {
    if (rows.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final row in rows) {
        row.dispose();
      }
    });
  }

  @override
  void dispose() {
    widget.aiSettingsController?.removeListener(_handleAiSettingsChanged);
    _aiSuggestToken?.cancel();
    _aiSuggestToken = null;
    for (final row in _targets) {
      row.dispose();
    }
    _targets.clear();
    super.dispose();
  }

  KnownLibraryContext _buildLibraryContext() {
    return KnownLibraryContext(
      artistNames: widget.allArtists
          .where((a) => a.id != widget.sourceArtist.id)
          .map((a) => a.name),
      aliasesByAlias: widget.aliasesByAlias,
    );
  }

  void _seedInitialTargets() {
    final rawSourceName = widget.sourceArtist.name;
    final sourceNorm = normalizeArtistName(rawSourceName);
    final probe = MetadataProbeItem(
      itemId: widget.sourceArtist.id,
      sourcePath: rawSourceName,
      relativePath: rawSourceName,
      rawArtist: rawSourceName,
    );
    final result = _gate.evaluate(probe, context: _buildLibraryContext());
    final proposed = result.proposal?.artists ?? const <ProposedArtistCredit>[];
    if (proposed.isNotEmpty) {
      for (final credit in proposed) {
        final isNormalizedSingle =
            proposed.length == 1 &&
            sourceNorm.isNotEmpty &&
            normalizeArtistName(credit.name) != sourceNorm;
        _targets.add(
          _SplitTargetRow(
            name: credit.name,
            role: credit.role.name,
            recordSourceAsAlias: isNormalizedSingle,
          ),
        );
      }
    } else {
      _targets.add(
        _SplitTargetRow(
          name: trimUnicodeWhitespace(rawSourceName),
          role: 'main',
        ),
      );
    }
  }

  Future<void> _loadAffectedTracks({bool resetState = false}) async {
    final seq = ++_tracksLoadSeq;
    if (resetState) {
      setState(() {
        _isLoadingTracks = true;
        _tracksLoadFailed = false;
        _errorMessage = null;
      });
    } else {
      _tracksLoadFailed = false;
    }
    try {
      final tracks = await widget.musicService.getArtistTracks(
        widget.sourceArtist.id,
      );
      if (!mounted || seq != _tracksLoadSeq) return;
      setState(() {
        _affectedTracks = tracks;
        _isLoadingTracks = false;
        _tracksLoadFailed = false;
      });
    } catch (e) {
      if (!mounted || seq != _tracksLoadSeq) return;
      setState(() {
        _isLoadingTracks = false;
        _tracksLoadFailed = true;
        _errorMessage = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  void _retryLoadAffectedTracks() {
    if (_isSubmitting || _isSuggestingAi || _isLoadingTracks) return;
    _loadAffectedTracks(resetState: true);
  }

  List<({String name, String role})> _sanitizeAiSuggestions(
    List<ProposedArtistCredit> suggestions,
  ) {
    final byNorm = <String, ({String name, String role})>{};
    final orderedNorms = <String>[];
    for (final credit in suggestions) {
      final trimmed = trimUnicodeWhitespace(credit.name);
      final norm = normalizeArtistName(trimmed);
      if (trimmed.isEmpty || norm.isEmpty) continue;
      final roleName = ArtistRoleConstants.isValidRole(credit.role.name)
          ? credit.role.name
          : 'main';
      final existing = byNorm[norm];
      if (existing == null) {
        orderedNorms.add(norm);
        byNorm[norm] = (name: trimmed, role: roleName);
      } else if (ArtistRoleConstants.weightOf(roleName) <
          ArtistRoleConstants.weightOf(existing.role)) {
        byNorm[norm] = (name: existing.name, role: roleName);
      }
    }
    return <({String name, String role})>[
      for (final norm in orderedNorms) byNorm[norm]!,
    ];
  }

  Future<void> _handleSuggestWithAi() async {
    if (_isLoadingTracks ||
        _isSuggestingAi ||
        _isSubmitting ||
        !_isAiAvailable) {
      return;
    }
    setState(() {
      _isSuggestingAi = true;
      _errorMessage = null;
    });

    _aiSuggestToken?.cancel();
    final token = CancellationToken();
    _aiSuggestToken = token;
    LlmMetadataParserService? ownedParser;
    try {
      final List<ProposedArtistCredit> suggestions;
      if (widget.customAiSuggester != null) {
        suggestions = await widget.customAiSuggester!(
          widget.sourceArtist,
          _affectedTracks,
        );
      } else {
        final settingsCtrl = widget.aiSettingsController!;
        final endpoint = settingsCtrl.settings.parserEndpoint;
        final apiKey = endpoint.provider.isLocal
            ? null
            : await settingsCtrl.readApiKey(endpoint.secretSlot);
        if (!mounted ||
            token.isCancelled ||
            !identical(_aiSuggestToken, token)) {
          return;
        }
        if (!endpoint.provider.isLocal &&
            (apiKey == null || apiKey.trim().isEmpty)) {
          setState(() {
            _errorMessage =
                'API key is not configured for the selected AI parser endpoint.';
          });
          return;
        }
        final parser =
            widget.parserService ?? (ownedParser = LlmMetadataParserService());
        final sampleTitle = _affectedTracks.isNotEmpty
            ? (_affectedTracks.first.title?.trim() ?? '')
            : '';
        final sampleAlbum = _affectedTracks.isNotEmpty
            ? _affectedTracks.first.album.trim()
            : '';
        final rawSourceName = widget.sourceArtist.name;
        final proposals = await parser.parseMetadataBatch(
          batch: <MetadataProbeItem>[
            MetadataProbeItem(
              itemId: widget.sourceArtist.id,
              sourcePath: rawSourceName,
              relativePath: rawSourceName,
              rawArtist: rawSourceName,
              rawTitle: sampleTitle,
              rawAlbum: sampleAlbum,
            ),
          ],
          config: endpoint,
          libraryContext: _buildLibraryContext(),
          apiKey: apiKey,
          cancellationToken: token,
        );
        if (!mounted ||
            token.isCancelled ||
            !identical(_aiSuggestToken, token)) {
          return;
        }
        final firstProposal = proposals.isNotEmpty ? proposals.first : null;
        if (firstProposal != null &&
            firstProposal.warnings.any(_llmFallbackFailureWarnings.contains)) {
          setState(() {
            _errorMessage =
                'AI parser could not generate valid artist suggestions.';
          });
          return;
        }
        suggestions = firstProposal?.artists ?? const <ProposedArtistCredit>[];
      }

      if (!mounted || token.isCancelled || !identical(_aiSuggestToken, token)) {
        return;
      }
      final sanitized = _sanitizeAiSuggestions(suggestions);
      if (sanitized.isEmpty) {
        setState(() {
          _errorMessage = 'AI parser returned no artist suggestions.';
        });
        return;
      }

      final sourceNorm = normalizeArtistName(widget.sourceArtist.name);
      final removedRows = List<_SplitTargetRow>.from(_targets);
      setState(() {
        _targets.clear();
        for (final credit in sanitized) {
          final isRenameAlias =
              sanitized.length == 1 &&
              sourceNorm.isNotEmpty &&
              normalizeArtistName(credit.name) != sourceNorm;
          _targets.add(
            _SplitTargetRow(
              name: credit.name,
              role: credit.role,
              recordSourceAsAlias: isRenameAlias,
            ),
          );
        }
      });
      _disposeRowsAfterFrame(removedRows);
    } on LlmRequestCancelledException {
      return;
    } catch (e) {
      if (!mounted || token.isCancelled || !identical(_aiSuggestToken, token)) {
        return;
      }
      setState(() {
        _errorMessage = e.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      final isCurrentRequest = identical(_aiSuggestToken, token);
      if (isCurrentRequest) {
        _aiSuggestToken = null;
      }
      ownedParser?.dispose();
      if (mounted && isCurrentRequest) {
        setState(() => _isSuggestingAi = false);
      }
    }
  }

  void _addTargetRow() {
    if (_isSubmitting || _isSuggestingAi) return;
    setState(() {
      _targets.add(_SplitTargetRow(name: '', role: 'main'));
    });
  }

  void _removeTargetRow(int index) {
    if (_isSubmitting || _isSuggestingAi) return;
    if (_targets.length <= 1 || index < 0 || index >= _targets.length) return;
    late final _SplitTargetRow removed;
    setState(() {
      removed = _targets.removeAt(index);
    });
    _disposeRowsAfterFrame([removed]);
  }

  Future<void> _handleSubmit() async {
    if (_isSubmitting || _isSuggestingAi || _isLoadingTracks) return;
    final nonEmptyRows = <({_SplitTargetRow row, String name})>[];
    for (final row in _targets) {
      final trimmedName = trimUnicodeWhitespace(row.nameController.text);
      if (trimmedName.isEmpty || normalizeArtistName(trimmedName).isEmpty) {
        continue;
      }
      nonEmptyRows.add((row: row, name: trimmedName));
    }

    if (nonEmptyRows.isEmpty) {
      setState(() {
        _errorMessage = 'Enter at least one target artist name.';
      });
      return;
    }

    final sourceNorm = normalizeArtistName(widget.sourceArtist.name);
    if (sourceNorm.isNotEmpty &&
        nonEmptyRows.any(
          (entry) => normalizeArtistName(entry.name) == sourceNorm,
        )) {
      setState(() {
        _errorMessage =
            'Target artist cannot be the same as source artist "${widget.sourceArtist.displayName}".';
      });
      return;
    }

    final seenTargetNorms = <String>{};
    for (final entry in nonEmptyRows) {
      final norm = normalizeArtistName(entry.name);
      if (!seenTargetNorms.add(norm)) {
        setState(() {
          _errorMessage =
              'Duplicate target artist "${entry.name}". Each target must be unique.';
        });
        return;
      }
    }

    final aliasTargetCount = nonEmptyRows
        .where((entry) => entry.row.recordSourceAsAlias)
        .length;
    if (aliasTargetCount > 1) {
      setState(() {
        _errorMessage =
            'Only one target artist can record "${widget.sourceArtist.displayName}" as an alias.';
      });
      return;
    }

    final inputs = <TrackArtistInput>[];
    final aliases = <AliasRecordInput>[];
    final existingByNorm = <String, Map<String, Artist>>{};
    for (final a in widget.allArtists) {
      final norm = normalizeArtistName(a.name);
      if (norm.isEmpty) continue;
      existingByNorm.putIfAbsent(norm, () => <String, Artist>{})[a.id] = a;
    }
    final normalizedAliasesByAlias = <String, List<String>>{};
    for (final entry in widget.aliasesByAlias.entries) {
      final key = normalizeArtistName(entry.key);
      if (key.isEmpty) continue;
      normalizedAliasesByAlias
          .putIfAbsent(key, () => <String>[])
          .addAll(entry.value);
    }

    final seenResolvedIds = <String>{};
    final existingById = <String, Artist>{
      for (final a in widget.allArtists) a.id: a,
    };
    final trimmedSourceAlias = trimUnicodeWhitespace(widget.sourceArtist.name);
    var pos = 0;
    for (final entry in nonEmptyRows) {
      final row = entry.row;
      final trimmedName = entry.name;
      final norm = normalizeArtistName(trimmedName);
      final matchesMap = existingByNorm[norm];
      final matches = matchesMap == null
          ? const <Artist>[]
          : matchesMap.values.toList(growable: false);
      String? resolvedArtistId;
      if (matches.length >= 2) {
        setState(() {
          _errorMessage =
              'Ambiguous target artist "$trimmedName": multiple existing artists share this name.';
        });
        return;
      } else if (matches.length == 1) {
        if (matches.first.id == widget.sourceArtist.id) {
          setState(() {
            _errorMessage =
                'Target artist cannot be the same as source artist "${widget.sourceArtist.displayName}".';
          });
          return;
        }
        resolvedArtistId = matches.first.id;
      } else {
        final aliasCanonicalNames =
            normalizedAliasesByAlias[norm] ?? const <String>[];
        final resolvedCanonicalArtists = <String, Artist>{};
        final unresolvedCanonicalNorms = <String>{};
        for (final canonicalName in aliasCanonicalNames) {
          final canonicalNorm = normalizeArtistName(canonicalName);
          if (canonicalNorm.isEmpty) continue;
          var matchedKnown = false;
          final canonicalMatches = existingByNorm[canonicalNorm]?.values;
          if (canonicalMatches != null && canonicalMatches.isNotEmpty) {
            for (final artist in canonicalMatches) {
              resolvedCanonicalArtists[artist.id] = artist;
            }
            matchedKnown = true;
          }
          if (sourceNorm.isNotEmpty && canonicalNorm == sourceNorm) {
            resolvedCanonicalArtists[widget.sourceArtist.id] =
                widget.sourceArtist;
            matchedKnown = true;
          }
          if (!matchedKnown) {
            unresolvedCanonicalNorms.add(canonicalNorm);
          }
        }
        if (resolvedCanonicalArtists.length + unresolvedCanonicalNorms.length >=
            2) {
          setState(() {
            _errorMessage =
                'Ambiguous artist alias "$trimmedName": multiple artists share this alias.';
          });
          return;
        }
        if (resolvedCanonicalArtists.length == 1) {
          final resolved = resolvedCanonicalArtists.values.first;
          if (resolved.id == widget.sourceArtist.id) {
            setState(() {
              _errorMessage =
                  'Target artist "$trimmedName" is an alias of source artist "${widget.sourceArtist.displayName}" and cannot be used as a split target.';
            });
            return;
          }
          resolvedArtistId = resolved.id;
        }
      }
      if (resolvedArtistId != null && !seenResolvedIds.add(resolvedArtistId)) {
        final canonicalName =
            existingById[resolvedArtistId]?.displayName ?? trimmedName;
        setState(() {
          _errorMessage =
              'Duplicate target artist: "$trimmedName" resolves to "$canonicalName", which is already selected.';
        });
        return;
      }
      if (row.recordSourceAsAlias &&
          (trimmedSourceAlias.isEmpty ||
              normalizeArtistName(trimmedSourceAlias).isEmpty)) {
        setState(() {
          _errorMessage =
              'Cannot record an empty source artist name as an alias.';
        });
        return;
      }
      if (row.recordSourceAsAlias &&
          resolvedArtistId == null &&
          !_isLoadingTracks &&
          !_tracksLoadFailed &&
          _affectedTracks.isEmpty) {
        setState(() {
          _errorMessage =
              'Cannot record alias for new artist "$trimmedName" when "${widget.sourceArtist.displayName}" has no linked tracks.';
        });
        return;
      }
      inputs.add(
        TrackArtistInput(
          artistId: resolvedArtistId,
          name: resolvedArtistId != null ? null : trimmedName,
          role: row.role,
          position: pos++,
        ),
      );
      if (row.recordSourceAsAlias) {
        aliases.add(
          AliasRecordInput(
            aliasName: trimmedSourceAlias,
            artistId: resolvedArtistId,
            canonicalArtistName: resolvedArtistId != null ? null : trimmedName,
            source: 'manual',
          ),
        );
      }
    }

    final seq = ++_submitRequestSeq;
    final submittingSourceId = _activeSourceArtistId;
    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    final SplitArtistResult result;
    try {
      result = await widget.musicService.splitArtist(
        sourceArtistId: submittingSourceId,
        targets: inputs,
        aliasesToRecord: aliases.isNotEmpty ? aliases : null,
        deleteSourceIfEmpty: _deleteSourceIfEmpty,
      );
    } catch (e) {
      if (!mounted || seq != _submitRequestSeq) {
        return;
      }
      final errorText = e.toString().replaceFirst('Exception: ', '');
      setState(() => _isSubmitting = false);
      final syncedNewInputs = _syncFromWidget(suppressSetState: false);
      if (!syncedNewInputs && mounted) {
        setState(() => _errorMessage = errorText);
      }
      return;
    }

    if (!mounted || seq != _submitRequestSeq) {
      return;
    }
    final onCompleted = widget.onCompleted;
    final onClose = widget.onClose;
    setState(() => _isSubmitting = false);
    try {
      onCompleted?.call(result);
    } catch (e, st) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: e,
          stack: st,
          library: 'lyra',
          context: ErrorDescription('while handling split artist completion'),
        ),
      );
    } finally {
      if (mounted) {
        onClose();
      }
      if (mounted && (ModalRoute.of(context)?.isCurrent ?? true)) {
        _syncFromWidget(suppressSetState: false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    return PopScope(
      canPop: !_isSubmitting,
      child: LyraDialog(
        key: const Key('split_artist_dialog'),
        constraints: const BoxConstraints(maxWidth: 580.0, maxHeight: 680.0),
        title: Text(
          'Split / Normalize Artist',
          style: LyraTypography.h3(tokens),
        ),
        description: Text(
          'Reassign tracks from "${widget.sourceArtist.displayName}" to canonical artists.',
          style: LyraTypography.muted(tokens),
        ),
        onClose: () {
          if (!_isSubmitting) widget.onClose();
        },
        actions: [
          LyraButton.outline(
            key: const Key('split_artist_cancel_btn'),
            size: LyraButtonSize.sm,
            onPressed: _isSubmitting ? null : widget.onClose,
            child: const Text('Cancel'),
          ),
          LyraButton(
            key: const Key('split_artist_submit_btn'),
            size: LyraButtonSize.sm,
            onPressed: (_isSubmitting || _isSuggestingAi || _isLoadingTracks)
                ? null
                : _handleSubmit,
            leading: _isSubmitting ? const LyraSpinner(size: 14.0) : null,
            child: Text(_isSubmitting ? 'Splitting...' : 'Split Artist'),
          ),
        ],
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Optional AI Suggest row
              if (_isAiAvailable) ...[
                Wrap(
                  spacing: LyraSpacing.sm,
                  runSpacing: LyraSpacing.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    LyraButton.outline(
                      key: const Key('split_artist_ai_suggest_btn'),
                      size: LyraButtonSize.sm,
                      onPressed:
                          _isLoadingTracks || _isSuggestingAi || _isSubmitting
                          ? null
                          : _handleSuggestWithAi,
                      leading: _isSuggestingAi
                          ? const LyraSpinner(size: 14.0)
                          : const Icon(LucideIcons.sparkles, size: 14.0),
                      child: Text(
                        _isSuggestingAi ? 'Suggesting...' : 'Suggest with AI',
                      ),
                    ),
                    Text(
                      'Uses your configured Parser model to split compound credits.',
                      style: LyraTypography.small(
                        tokens,
                      ).copyWith(color: tokens.textMuted),
                    ),
                  ],
                ),
                const SizedBox(height: LyraSpacing.md),
              ],

              // Target Artists editor
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: LyraSpacing.sm,
                runSpacing: LyraSpacing.xs,
                children: [
                  Text(
                    'Target Artists',
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(fontWeight: FontWeight.w600, color: tokens.text),
                  ),
                  LyraButton.ghost(
                    key: const Key('split_artist_add_target_btn'),
                    size: LyraButtonSize.sm,
                    onPressed: _isSubmitting || _isSuggestingAi
                        ? null
                        : _addTargetRow,
                    leading: const Icon(LucideIcons.plus, size: 14.0),
                    child: const Text('Add Target'),
                  ),
                ],
              ),
              const SizedBox(height: LyraSpacing.xs),

              for (var i = 0; i < _targets.length; i++) ...[
                KeyedSubtree(
                  key: ObjectKey(_targets[i]),
                  child: Container(
                    key: Key('split_artist_target_row_$i'),
                    margin: const EdgeInsets.only(bottom: LyraSpacing.sm),
                    padding: const EdgeInsets.all(LyraSpacing.sm),
                    decoration: BoxDecoration(
                      color: tokens.card,
                      borderRadius: LyraRadius.mdRadius,
                      border: Border.all(color: tokens.borderSubtle),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        LayoutBuilder(
                          builder: (context, rowConstraints) {
                            final isCompactRow =
                                rowConstraints.maxWidth < 340.0;
                            final controlsLocked =
                                _isSubmitting || _isSuggestingAi;
                            final nameInput = LyraInput(
                              key: Key('split_artist_target_name_$i'),
                              controller: _targets[i].nameController,
                              enabled: !controlsLocked,
                              placeholder: 'Canonical artist name',
                            );
                            final roleSelect = LyraSelect<String>(
                              key: Key('split_artist_target_role_$i'),
                              width: isCompactRow ? double.infinity : 126.0,
                              value: _targets[i].role,
                              enabled: !controlsLocked,
                              items: [
                                for (final role
                                    in ArtistRoleConstants.orderedRoles)
                                  LyraSelectItem(
                                    value: role,
                                    label: ArtistRoleConstants.labelOf(role),
                                  ),
                              ],
                              onChanged: controlsLocked
                                  ? null
                                  : (next) {
                                      setState(() => _targets[i].role = next);
                                    },
                            );
                            final removeBtn = _targets.length > 1
                                ? Semantics(
                                    button: true,
                                    label: 'Remove target artist',
                                    child: LyraTooltip(
                                      message: 'Remove target artist',
                                      excludeFromSemantics: true,
                                      child: LyraButton.ghost(
                                        key: Key(
                                          'split_artist_remove_target_$i',
                                        ),
                                        size: LyraButtonSize.sm,
                                        width: 30.0,
                                        height: 30.0,
                                        padding: EdgeInsets.zero,
                                        onPressed: controlsLocked
                                            ? null
                                            : () => _removeTargetRow(i),
                                        child: Icon(
                                          LucideIcons.x,
                                          size: 14.0,
                                          color: tokens.textMuted,
                                        ),
                                      ),
                                    ),
                                  )
                                : null;
                            if (isCompactRow) {
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  nameInput,
                                  const SizedBox(height: LyraSpacing.xs),
                                  Row(
                                    children: [
                                      Expanded(child: roleSelect),
                                      if (removeBtn != null) ...[
                                        const SizedBox(width: LyraSpacing.xs),
                                        removeBtn,
                                      ],
                                    ],
                                  ),
                                ],
                              );
                            }
                            return Row(
                              children: [
                                Expanded(child: nameInput),
                                const SizedBox(width: LyraSpacing.sm),
                                roleSelect,
                                if (removeBtn != null) ...[
                                  const SizedBox(width: LyraSpacing.xs),
                                  removeBtn,
                                ],
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: LyraSpacing.xs),
                        LyraCheckbox(
                          key: Key('split_artist_alias_checkbox_$i'),
                          value: _targets[i].recordSourceAsAlias,
                          enabled: !(_isSubmitting || _isSuggestingAi),
                          label: Text(
                            'Record "${widget.sourceArtist.displayName}" as alias for this target',
                            style: LyraTypography.small(
                              tokens,
                            ).copyWith(color: tokens.textMuted),
                          ),
                          onChanged: _isSubmitting || _isSuggestingAi
                              ? null
                              : (val) {
                                  setState(() {
                                    if (val) {
                                      for (final target in _targets) {
                                        target.recordSourceAsAlias = false;
                                      }
                                    }
                                    _targets[i].recordSourceAsAlias = val;
                                  });
                                },
                        ),
                      ],
                    ),
                  ),
                ),
              ],

              // Delete source option
              Padding(
                padding: const EdgeInsets.only(bottom: LyraSpacing.md),
                child: LyraCheckbox(
                  key: const Key('split_artist_delete_source_checkbox'),
                  value: _deleteSourceIfEmpty,
                  enabled: !(_isSubmitting || _isSuggestingAi),
                  label: Text(
                    'Delete "${widget.sourceArtist.displayName}" if no tracks remain',
                    style: LyraTypography.small(tokens),
                  ),
                  onChanged: _isSubmitting || _isSuggestingAi
                      ? null
                      : (val) => setState(() => _deleteSourceIfEmpty = val),
                ),
              ),

              // Affected Tracks preview
              Text(
                _isLoadingTracks || _tracksLoadFailed
                    ? 'Affected Tracks'
                    : 'Affected Tracks (${_affectedTracks.length})',
                key: const Key('split_artist_affected_tracks_header'),
                style: LyraTypography.small(
                  tokens,
                ).copyWith(fontWeight: FontWeight.w600, color: tokens.text),
              ),
              const SizedBox(height: LyraSpacing.xs),
              Container(
                constraints: const BoxConstraints(maxHeight: 140.0),
                padding: const EdgeInsets.all(LyraSpacing.sm),
                decoration: BoxDecoration(
                  color: tokens.card,
                  borderRadius: LyraRadius.mdRadius,
                  border: Border.all(color: tokens.borderSubtle),
                ),
                child: _isLoadingTracks
                    ? const Center(child: LyraSpinner(size: 16.0))
                    : _tracksLoadFailed
                    ? Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: Text(
                              'Unable to load affected tracks.',
                              style: LyraTypography.small(
                                tokens,
                              ).copyWith(color: tokens.textMuted),
                            ),
                          ),
                          const SizedBox(width: LyraSpacing.sm),
                          LyraButton.outline(
                            key: const Key('split_artist_retry_tracks_btn'),
                            size: LyraButtonSize.sm,
                            onPressed: (_isSubmitting || _isSuggestingAi)
                                ? null
                                : _retryLoadAffectedTracks,
                            child: const Text('Retry'),
                          ),
                        ],
                      )
                    : _affectedTracks.isEmpty
                    ? Text(
                        'No tracks currently linked to this artist.',
                        style: LyraTypography.small(
                          tokens,
                        ).copyWith(color: tokens.textMuted),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        itemCount: _affectedTracks.length,
                        itemBuilder: (context, idx) {
                          final t = _affectedTracks[idx];
                          return Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: LyraSpacing.xs,
                            ),
                            child: Text(
                              t.album.trim().isNotEmpty
                                  ? '${t.displayTitle} — ${t.album}'
                                  : t.displayTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: LyraTypography.small(tokens),
                            ),
                          );
                        },
                      ),
              ),

              if (_errorMessage != null) ...[
                const SizedBox(height: LyraSpacing.sm),
                Container(
                  key: const Key('split_artist_error_banner'),
                  padding: const EdgeInsets.all(LyraSpacing.sm),
                  decoration: BoxDecoration(
                    color: tokens.card,
                    borderRadius: LyraRadius.smRadius,
                    border: Border.all(
                      color: tokens.destructive.withValues(alpha: 0.6),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        LucideIcons.circleAlert,
                        size: 14.0,
                        color: tokens.destructive,
                      ),
                      const SizedBox(width: LyraSpacing.xs),
                      Expanded(
                        child: Text(
                          _errorMessage!,
                          key: const Key('split_artist_error_text'),
                          style: LyraTypography.small(
                            tokens,
                          ).copyWith(color: tokens.destructive),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
