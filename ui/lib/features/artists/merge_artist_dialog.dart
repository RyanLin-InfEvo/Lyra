// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../design_system/contracts/lyra_contracts.dart';
import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_button.dart';
import '../../design_system/widgets/lyra_checkbox.dart';
import '../../design_system/widgets/lyra_dialog.dart';
import '../../design_system/widgets/lyra_spinner.dart';
import '../models/artist.dart';
import '../models/artist_governance.dart';
import '../services/music_service.dart';

/// Dialog for merging 2 or more selected [Artist] records into a single
/// canonical target artist.
///
/// Calls `getMergeArtistPreview` before execution to display migrated tracks,
/// role conflicts, merged images/tags/text counts, and aliases to add.
class MergeArtistDialog extends StatefulWidget {
  final List<Artist> selectedArtists;
  final MusicService musicService;
  final ValueChanged<MergeArtistResult>? onCompleted;
  final VoidCallback onClose;

  const MergeArtistDialog({
    super.key,
    required this.selectedArtists,
    required this.musicService,
    this.onCompleted,
    required this.onClose,
  });

  @override
  State<MergeArtistDialog> createState() => _MergeArtistDialogState();
}

class _MergeArtistDialogState extends State<MergeArtistDialog> {
  late String _targetArtistId;
  bool _recordSourceNamesAsAliases = true;
  bool _preferTargetRoleOnConflict = true;

  bool _isLoadingPreview = false;
  bool _isSubmitting = false;
  MergeArtistPreview? _preview;
  String? _errorMessage;
  int _previewRequestSeq = 0;
  int _submitRequestSeq = 0;

  late List<Artist> _uniqueSelectedArtists;
  late MusicService _lastSyncedService;

  static List<Artist> _dedupeArtists(List<Artist> artists) {
    final seen = <String>{};
    final result = <Artist>[];
    for (final artist in artists) {
      if (seen.add(artist.id)) {
        result.add(artist);
      }
    }
    return result;
  }

  static bool _artistIdsEqual(List<Artist> a, List<Artist> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id) return false;
    }
    return true;
  }

  List<String> get _sourceArtistIds => _uniqueSelectedArtists
      .where((a) => a.id != _targetArtistId)
      .map((a) => a.id)
      .toList(growable: false);

  Artist get _targetArtist => _uniqueSelectedArtists.firstWhere(
    (a) => a.id == _targetArtistId,
    orElse: () => _uniqueSelectedArtists.first,
  );

  @override
  void initState() {
    super.initState();
    _uniqueSelectedArtists = _dedupeArtists(widget.selectedArtists);
    _lastSyncedService = widget.musicService;
    _targetArtistId = _uniqueSelectedArtists.isNotEmpty
        ? _uniqueSelectedArtists.first.id
        : '';
    _loadPreview(suppressSetState: true);
  }

  @override
  void didUpdateWidget(covariant MergeArtistDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_isSubmitting) {
      // Keep the active merge submission locked until it settles; any external
      // widget changes will be synced once the submission finishes.
      return;
    }
    _syncFromWidget(suppressSetState: true);
  }

  /// Synchronizes local selection and service state from [widget].
  ///
  /// Returns `true` if either the selected artist IDs or [widget.musicService]
  /// changed and state was reset/reloaded.
  bool _syncFromWidget({required bool suppressSetState}) {
    final nextUnique = _dedupeArtists(widget.selectedArtists);
    final idsChanged = !_artistIdsEqual(_uniqueSelectedArtists, nextUnique);
    final serviceChanged = !identical(_lastSyncedService, widget.musicService);
    if (!idsChanged && !serviceChanged) {
      _uniqueSelectedArtists = nextUnique;
      return false;
    }

    var shouldReloadPreview = false;
    void applyState() {
      _uniqueSelectedArtists = nextUnique;
      _lastSyncedService = widget.musicService;
      if (idsChanged) {
        _submitRequestSeq++;
        if (_uniqueSelectedArtists.isEmpty) {
          _previewRequestSeq++;
          _targetArtistId = '';
          _preview = null;
          _isLoadingPreview = false;
          _errorMessage = null;
          return;
        }
        if (!_uniqueSelectedArtists.any((a) => a.id == _targetArtistId)) {
          _targetArtistId = _uniqueSelectedArtists.first.id;
        }
      }
      if (_uniqueSelectedArtists.length < 2 || _sourceArtistIds.isEmpty) {
        _previewRequestSeq++;
        _preview = null;
        _isLoadingPreview = false;
        _errorMessage = null;
        return;
      }
      shouldReloadPreview = true;
    }

    if (suppressSetState) {
      applyState();
    } else {
      setState(applyState);
    }

    if (shouldReloadPreview) {
      _loadPreview(suppressSetState: suppressSetState);
    }
    return true;
  }

  Future<void> _loadPreview({bool suppressSetState = false}) async {
    if (_uniqueSelectedArtists.length < 2 ||
        _targetArtistId.isEmpty ||
        _sourceArtistIds.isEmpty) {
      _previewRequestSeq++;
      if (suppressSetState) {
        _preview = null;
        _isLoadingPreview = false;
      } else {
        setState(() {
          _preview = null;
          _isLoadingPreview = false;
        });
      }
      return;
    }
    final seq = ++_previewRequestSeq;
    if (suppressSetState) {
      _preview = null;
      _isLoadingPreview = true;
      _errorMessage = null;
    } else {
      setState(() {
        _preview = null;
        _isLoadingPreview = true;
        _errorMessage = null;
      });
    }
    try {
      final preview = await widget.musicService.getMergeArtistPreview(
        targetArtistId: _targetArtistId,
        sourceArtistIds: _sourceArtistIds,
        preferTargetRoleOnConflict: _preferTargetRoleOnConflict,
        recordSourceNamesAsAliases: _recordSourceNamesAsAliases,
      );
      if (!mounted || seq != _previewRequestSeq) return;
      setState(() {
        _preview = preview;
        _isLoadingPreview = false;
      });
    } catch (e) {
      if (!mounted || seq != _previewRequestSeq) return;
      setState(() {
        _preview = null;
        _isLoadingPreview = false;
        _errorMessage = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _handleExecuteMerge() async {
    if (_isSubmitting ||
        _isLoadingPreview ||
        _preview == null ||
        _sourceArtistIds.isEmpty ||
        _uniqueSelectedArtists.length < 2) {
      return;
    }
    final seq = ++_submitRequestSeq;
    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    final MergeArtistResult result;
    try {
      result = await widget.musicService.mergeArtist(
        targetArtistId: _targetArtistId,
        sourceArtistIds: _sourceArtistIds,
        recordSourceNamesAsAliases: _recordSourceNamesAsAliases,
        preferTargetRoleOnConflict: _preferTargetRoleOnConflict,
      );
    } catch (e) {
      if (!mounted || seq != _submitRequestSeq) return;
      final errorText = e.toString().replaceFirst('Exception: ', '');
      setState(() => _isSubmitting = false);
      final syncedNewInputs = _syncFromWidget(suppressSetState: false);
      if (!syncedNewInputs && mounted) {
        setState(() => _errorMessage = errorText);
      }
      return;
    }

    if (!mounted || seq != _submitRequestSeq) return;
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
          context: ErrorDescription('while handling merge artist completion'),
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

  static String _formatRoleConflict(MergeRoleConflict conflict) {
    final sameRole = conflict.targetRole == conflict.sourceRole;
    final hasPositions =
        conflict.targetPosition != null ||
        conflict.sourcePosition != null ||
        conflict.resolvedPosition != null;
    final positionChanged =
        conflict.targetPosition != conflict.resolvedPosition ||
        conflict.targetPosition != conflict.sourcePosition;
    final showPosition = hasPositions && (sameRole || positionChanged);

    String fmt(String role, int? position) {
      final label = ArtistRoleConstants.labelOf(role);
      if (!showPosition || position == null) return label;
      final displayPos = position >= 0 ? position + 1 : position;
      return '$label (#$displayPos)';
    }

    return 'Track ${conflict.trackId}: '
        '${fmt(conflict.targetRole, conflict.targetPosition)} vs '
        '${fmt(conflict.sourceRole, conflict.sourcePosition)} → '
        '${fmt(conflict.resolvedRole, conflict.resolvedPosition)}';
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final hasEnough = _uniqueSelectedArtists.length >= 2;
    final sourceArtists = _uniqueSelectedArtists
        .where((a) => a.id != _targetArtistId)
        .toList();
    final effectiveAliases = _preview?.aliasesToAdd ?? const <String>[];

    return PopScope(
      canPop: !_isSubmitting,
      child: LyraDialog(
        key: const Key('merge_artist_dialog'),
        constraints: const BoxConstraints(maxWidth: 560.0, maxHeight: 680.0),
        title: Text('Merge Artists', style: LyraTypography.h3(tokens)),
        description: Text(
          'Combine duplicate artists into one canonical entry. Source artist records will be removed after migrating their tracks and metadata.',
          style: LyraTypography.muted(tokens),
        ),
        onClose: () {
          if (!_isSubmitting) widget.onClose();
        },
        actions: [
          LyraButton.outline(
            key: const Key('merge_artist_cancel_btn'),
            size: LyraButtonSize.sm,
            onPressed: _isSubmitting ? null : widget.onClose,
            child: const Text('Cancel'),
          ),
          LyraButton.destructive(
            key: const Key('merge_artist_submit_btn'),
            size: LyraButtonSize.sm,
            onPressed:
                (!hasEnough ||
                    _isSubmitting ||
                    _isLoadingPreview ||
                    _preview == null ||
                    _sourceArtistIds.isEmpty)
                ? null
                : _handleExecuteMerge,
            leading: _isSubmitting ? const LyraSpinner(size: 14.0) : null,
            child: Text(_isSubmitting ? 'Merging...' : 'Merge Artists'),
          ),
        ],
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!hasEnough)
                Text(
                  'Select at least 2 artists to merge.',
                  style: LyraTypography.small(
                    tokens,
                  ).copyWith(color: tokens.destructive),
                )
              else ...[
                // Target Canonical Artist picker
                Text(
                  'Target Canonical Artist',
                  style: LyraTypography.small(
                    tokens,
                  ).copyWith(fontWeight: FontWeight.w600, color: tokens.text),
                ),
                const SizedBox(height: LyraSpacing.xs),
                LyraSelect<String>(
                  key: const Key('merge_artist_target_select'),
                  width: double.infinity,
                  value: _targetArtistId,
                  enabled: !_isSubmitting,
                  items: [
                    for (final artist in _uniqueSelectedArtists)
                      LyraSelectItem(
                        value: artist.id,
                        label: artist.displayName,
                      ),
                  ],
                  onChanged: (next) {
                    if (_isSubmitting || next == _targetArtistId) return;
                    setState(() => _targetArtistId = next);
                    _loadPreview();
                  },
                ),
                const SizedBox(height: LyraSpacing.sm),
                Text(
                  'Merging into "${_targetArtist.displayName}": '
                  '${sourceArtists.map((a) => a.displayName).join(', ')}',
                  style: LyraTypography.small(
                    tokens,
                  ).copyWith(color: tokens.textMuted),
                ),
                const SizedBox(height: LyraSpacing.md),

                // Impact Preview Card
                Container(
                  key: const Key('merge_artist_preview_card'),
                  padding: const EdgeInsets.all(LyraSpacing.md),
                  decoration: BoxDecoration(
                    color: tokens.card,
                    borderRadius: LyraRadius.mdRadius,
                    border: Border.all(color: tokens.borderSubtle),
                  ),
                  child: _isLoadingPreview
                      ? const Padding(
                          padding: EdgeInsets.symmetric(
                            vertical: LyraSpacing.md,
                          ),
                          child: Center(child: LyraSpinner(size: 18.0)),
                        )
                      : _preview == null
                      ? Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(
                              child: Text(
                                'Preview unavailable.',
                                style: LyraTypography.small(
                                  tokens,
                                ).copyWith(color: tokens.textMuted),
                              ),
                            ),
                            const SizedBox(width: LyraSpacing.sm),
                            LyraButton.outline(
                              key: const Key('merge_artist_retry_preview_btn'),
                              size: LyraButtonSize.sm,
                              onPressed: _isSubmitting ? null : _loadPreview,
                              child: const Text('Retry'),
                            ),
                          ],
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Merge Impact Preview',
                              style: LyraTypography.small(tokens).copyWith(
                                fontWeight: FontWeight.w600,
                                color: tokens.text,
                              ),
                            ),
                            const SizedBox(height: LyraSpacing.sm),
                            Wrap(
                              spacing: LyraSpacing.lg,
                              runSpacing: LyraSpacing.xs,
                              children: [
                                _ImpactStat(
                                  label: 'Migrated Tracks',
                                  value: '${_preview!.migratedTrackCount}',
                                  tokens: tokens,
                                ),
                                _ImpactStat(
                                  label: 'Merged Images',
                                  value: '${_preview!.mergedImageCount}',
                                  tokens: tokens,
                                ),
                                _ImpactStat(
                                  label: 'Merged Tags',
                                  value: '${_preview!.mergedTagCount}',
                                  tokens: tokens,
                                ),
                                _ImpactStat(
                                  label: 'Merged Texts',
                                  value: '${_preview!.mergedTextCount}',
                                  tokens: tokens,
                                ),
                              ],
                            ),
                            if (effectiveAliases.isNotEmpty) ...[
                              const SizedBox(height: LyraSpacing.sm),
                              Text(
                                _recordSourceNamesAsAliases
                                    ? 'Aliases to add: ${effectiveAliases.join(', ')}'
                                    : 'Aliases to transfer: ${effectiveAliases.join(', ')} (source names skipped)',
                                key: const Key('merge_artist_aliases_preview'),
                                style: LyraTypography.small(
                                  tokens,
                                ).copyWith(color: tokens.textMuted),
                              ),
                            ] else if (!_recordSourceNamesAsAliases &&
                                sourceArtists.isNotEmpty) ...[
                              const SizedBox(height: LyraSpacing.sm),
                              Text(
                                'Source artist names will not be recorded as aliases.',
                                key: const Key('merge_artist_aliases_preview'),
                                style: LyraTypography.small(
                                  tokens,
                                ).copyWith(color: tokens.textMuted),
                              ),
                            ],
                            if (_preview!.roleConflicts.isNotEmpty) ...[
                              const SizedBox(height: LyraSpacing.sm),
                              Row(
                                children: [
                                  Icon(
                                    LucideIcons.triangleAlert,
                                    size: 14.0,
                                    color: tokens.destructive,
                                  ),
                                  const SizedBox(width: LyraSpacing.xs),
                                  Expanded(
                                    child: Text(
                                      'Role Conflicts (${_preview!.roleConflicts.length})',
                                      key: const Key(
                                        'merge_artist_conflicts_header',
                                      ),
                                      style: LyraTypography.small(tokens)
                                          .copyWith(
                                            fontWeight: FontWeight.w600,
                                            color: tokens.destructive,
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: LyraSpacing.xs),
                              for (final conflict in _preview!.roleConflicts)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    bottom: LyraSpacing.xs,
                                  ),
                                  child: Text(
                                    _formatRoleConflict(conflict),
                                    style: LyraTypography.small(tokens),
                                  ),
                                ),
                            ],
                          ],
                        ),
                ),
                const SizedBox(height: LyraSpacing.md),

                // Options
                LyraCheckbox(
                  key: const Key('merge_artist_record_aliases_checkbox'),
                  value: _recordSourceNamesAsAliases,
                  enabled: !_isSubmitting,
                  label: Text(
                    'Record source artist names as aliases',
                    style: LyraTypography.small(tokens),
                  ),
                  onChanged: (val) {
                    if (_isSubmitting || val == _recordSourceNamesAsAliases) {
                      return;
                    }
                    setState(() => _recordSourceNamesAsAliases = val);
                    _loadPreview();
                  },
                ),
                const SizedBox(height: LyraSpacing.xs),
                LyraCheckbox(
                  key: const Key('merge_artist_prefer_target_role_checkbox'),
                  value: _preferTargetRoleOnConflict,
                  enabled: !_isSubmitting,
                  label: Text(
                    'Prefer target role on role conflict',
                    style: LyraTypography.small(tokens),
                  ),
                  onChanged: (val) {
                    if (_isSubmitting || val == _preferTargetRoleOnConflict) {
                      return;
                    }
                    setState(() => _preferTargetRoleOnConflict = val);
                    _loadPreview();
                  },
                ),
              ],

              if (_errorMessage != null) ...[
                const SizedBox(height: LyraSpacing.sm),
                Container(
                  key: const Key('merge_artist_error_banner'),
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
                          key: const Key('merge_artist_error_text'),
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

class _ImpactStat extends StatelessWidget {
  final String label;
  final String value;
  final LyraThemeTokens tokens;

  const _ImpactStat({
    required this.label,
    required this.value,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          '$label: ',
          style: LyraTypography.small(tokens).copyWith(color: tokens.textMuted),
        ),
        Text(
          value,
          style: LyraTypography.small(tokens).copyWith(
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}
