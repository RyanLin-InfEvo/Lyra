// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/bridge/lyra_bridge.dart' show formatBridgeError;
import '../../../design_system/contracts/lyra_contracts.dart';
import '../../../design_system/factory/lyra_design_system_scope.dart';
import '../../../design_system/tokens/lyra_tokens.dart';
import '../../../design_system/widgets/lyra_badge.dart';
import '../../../design_system/widgets/lyra_button.dart';
import '../../../design_system/widgets/lyra_checkbox.dart';
import '../../../design_system/widgets/lyra_dialog.dart';
import '../../../design_system/widgets/lyra_spinner.dart';
import '../../../widgets/lyra_local_image.dart';
import '../controllers/cas_controller.dart';

/// Modal dialog for dry-run inspection and selective pruning of orphaned CAS blobs.
///
/// Runs `cas.prune_orphans({ "dry_run": true })` on open, presents each `DB Orphan`
/// and `Disk Untracked` item with expandable Audio/Image/Text probe details and
/// `Source_Data` provenance records, and executes selective deletion via
/// `cas.prune_orphans({ "dry_run": false, "file_hashes": [...] })`.
class OrphanInspectionDialog extends StatefulWidget {
  final CasController controller;
  final VoidCallback onClose;
  final Future<void> Function(Map<String, dynamic> result)? onPruned;

  /// Optional preloaded orphan list (primarily for deterministic widget tests).
  final List<CasOrphanItem>? initialOrphans;

  const OrphanInspectionDialog({
    super.key,
    required this.controller,
    required this.onClose,
    this.onPruned,
    this.initialOrphans,
  });

  @override
  State<OrphanInspectionDialog> createState() => _OrphanInspectionDialogState();
}

class _OrphanInspectionDialogState extends State<OrphanInspectionDialog> {
  static const double _dialogMaxWidth = 680.0;

  late final ScrollController _scrollController;
  List<CasOrphanItem> _orphans = const [];
  List<CasPruneFailedFile> _failedFiles = const [];
  int _lastDeletedCount = 0;
  final Set<String> _selectedHashes = {};
  final Set<String> _expandedHashes = {};
  bool _isLoading = true;
  bool _isRefreshingPreview = false;
  bool _isDeleting = false;
  bool _pruneUnreferencedAudio = false;
  bool _pruneUnreferencedImages = false;
  bool _pruneUnreferencedTexts = false;
  int _prunedAudioCount = 0;
  int _prunedImageCount = 0;
  int _prunedTextCount = 0;
  int _inspectSeq = 0;
  String? _errorMessage;

  int get _totalEntityGcCount =>
      _prunedAudioCount + _prunedImageCount + _prunedTextCount;

  bool get _canConfirmEntityOnly =>
      _selectedHashes.isEmpty &&
      _totalEntityGcCount > 0 &&
      !_isLoading &&
      !_isRefreshingPreview &&
      !_isDeleting &&
      _errorMessage == null;

  bool get _canConfirmDelete =>
      !_isLoading &&
      !_isRefreshingPreview &&
      !_isDeleting &&
      (_selectedHashes.isNotEmpty || _canConfirmEntityOnly);

  Widget _wrapActions(BuildContext context, List<Widget> actions) {
    const maxInnerWidth = _dialogMaxWidth - 48.0;
    final viewportWidth = MediaQuery.maybeSizeOf(context)?.width;
    final maxRowWidth = viewportWidth != null
        ? (viewportWidth - 48.0).clamp(0.0, maxInnerWidth)
        : maxInnerWidth;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxRowWidth),
      child: Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: LyraSpacing.sm,
        runSpacing: LyraSpacing.xs,
        children: actions,
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
    if (widget.initialOrphans != null) {
      _orphans = List<CasOrphanItem>.from(widget.initialOrphans!);
      _selectedHashes.addAll(_orphans.map((o) => o.fileHash));
      _isLoading = false;
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _runDryRunInspection();
        }
      });
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _runDryRunInspection({bool selectionOnly = false}) async {
    final seq = ++_inspectSeq;
    final List<String>? requestedHashes = selectionOnly
        ? (_selectedHashes.isEmpty
              ? const <String>[]
              : _selectedHashes.toList())
        : null;
    setState(() {
      if (selectionOnly) {
        _isRefreshingPreview = true;
      } else {
        _isLoading = true;
        _isRefreshingPreview = false;
        _failedFiles = const [];
        _lastDeletedCount = 0;
      }
      _errorMessage = null;
    });
    try {
      final result = await widget.controller.inspectOrphans(
        fileHashes: requestedHashes,
        pruneUnreferencedAudio: _pruneUnreferencedAudio,
        pruneUnreferencedImages: _pruneUnreferencedImages,
        pruneUnreferencedTexts: _pruneUnreferencedTexts,
      );
      if (!mounted || seq != _inspectSeq) return;
      final err = widget.controller.lastErrorMessage;
      final hasError = err != null && err.isNotEmpty;
      setState(() {
        if (!selectionOnly) {
          _orphans = result.orphans;
          _selectedHashes
            ..clear()
            ..addAll(result.orphans.map((o) => o.fileHash));
        }
        _prunedAudioCount = hasError ? 0 : result.prunedAudioCount;
        _prunedImageCount = hasError ? 0 : result.prunedImageCount;
        _prunedTextCount = hasError ? 0 : result.prunedTextCount;
        _isLoading = false;
        _isRefreshingPreview = false;
        _errorMessage = err;
      });
    } catch (e) {
      if (!mounted || seq != _inspectSeq) return;
      setState(() {
        _isLoading = false;
        _isRefreshingPreview = false;
        _prunedAudioCount = 0;
        _prunedImageCount = 0;
        _prunedTextCount = 0;
        _errorMessage = formatBridgeError(e);
      });
    }
  }

  int get _selectedBytes {
    int total = 0;
    for (final item in _orphans) {
      if (_selectedHashes.contains(item.fileHash)) {
        total += item.fileSize;
      }
    }
    return total;
  }

  bool get _allSelected =>
      _orphans.isNotEmpty && _selectedHashes.length == _orphans.length;

  void _toggleSelectAll() {
    setState(() {
      if (_allSelected) {
        _selectedHashes.clear();
      } else {
        _selectedHashes
          ..clear()
          ..addAll(_orphans.map((o) => o.fileHash));
      }
    });
    if (widget.initialOrphans == null &&
        (_pruneUnreferencedAudio ||
            _pruneUnreferencedImages ||
            _pruneUnreferencedTexts)) {
      _runDryRunInspection(selectionOnly: true);
    }
  }

  void _toggleSelection(String fileHash) {
    setState(() {
      if (_selectedHashes.contains(fileHash)) {
        _selectedHashes.remove(fileHash);
      } else {
        _selectedHashes.add(fileHash);
      }
    });
    if (widget.initialOrphans == null &&
        (_pruneUnreferencedAudio ||
            _pruneUnreferencedImages ||
            _pruneUnreferencedTexts)) {
      _runDryRunInspection(selectionOnly: true);
    }
  }

  void _toggleExpanded(String fileHash) {
    setState(() {
      if (_expandedHashes.contains(fileHash)) {
        _expandedHashes.remove(fileHash);
      } else {
        _expandedHashes.add(fileHash);
      }
    });
  }

  Future<void> _confirmDelete() async {
    if (!_canConfirmDelete) {
      return;
    }
    setState(() {
      _isDeleting = true;
      _errorMessage = null;
      _failedFiles = const [];
      _lastDeletedCount = 0;
    });
    final selected = _selectedHashes.isEmpty
        ? const <String>[]
        : _selectedHashes.toList();
    final result = await widget.controller.pruneOrphans(
      dryRun: false,
      fileHashes: selected,
      pruneUnreferencedAudio: _pruneUnreferencedAudio,
      pruneUnreferencedImages: _pruneUnreferencedImages,
      pruneUnreferencedTexts: _pruneUnreferencedTexts,
    );
    if (!mounted) return;
    if (result['skipped'] == true) {
      setState(() {
        _isDeleting = false;
      });
      return;
    }
    final err = result['error']?.toString();
    if (err != null && err.isNotEmpty) {
      setState(() {
        _isDeleting = false;
        _errorMessage = err;
      });
      return;
    }
    final parsedResult = CasPruneResult.fromJson(result);
    final failedFiles = parsedResult.failedFiles;
    final prunedEntityCount = parsedResult.totalPrunedEntities;
    final deletedCount = (result['deleted_count'] as int?) ?? 0;
    final hasPostCommitDbUnlinkFailure = failedFiles.any(
      (f) => f.isDbOrphan && f.stage == 'remove',
    );
    if (failedFiles.isNotEmpty) {
      if ((deletedCount > 0 ||
              prunedEntityCount > 0 ||
              hasPostCommitDbUnlinkFailure) &&
          widget.onPruned != null) {
        await widget.onPruned!(result);
        if (!mounted) return;
      }
      if (widget.initialOrphans == null &&
          (selected.isEmpty ||
              _totalEntityGcCount > 0 ||
              prunedEntityCount > 0)) {
        final seq = ++_inspectSeq;
        final refreshed = await widget.controller.inspectOrphans(
          pruneUnreferencedAudio: _pruneUnreferencedAudio,
          pruneUnreferencedImages: _pruneUnreferencedImages,
          pruneUnreferencedTexts: _pruneUnreferencedTexts,
        );
        if (!mounted || seq != _inspectSeq) return;
        final refreshError = widget.controller.lastErrorMessage;
        if (refreshError != null && refreshError.isNotEmpty) {
          setState(() {
            _isDeleting = false;
            _failedFiles = failedFiles;
            _lastDeletedCount = deletedCount;
            _errorMessage = refreshError;
          });
          return;
        }
        final refreshedHashes = refreshed.orphans.map((o) => o.fileHash).toSet();
        setState(() {
          _isDeleting = false;
          _errorMessage = null;
          _failedFiles = failedFiles;
          _lastDeletedCount = deletedCount;
          _orphans = refreshed.orphans;
          _prunedAudioCount = refreshed.prunedAudioCount;
          _prunedImageCount = refreshed.prunedImageCount;
          _prunedTextCount = refreshed.prunedTextCount;
          _expandedHashes.removeWhere((h) => !refreshedHashes.contains(h));
          _selectedHashes
            ..clear()
            ..addAll(refreshedHashes);
        });
        return;
      }
      final failedHashesLower = failedFiles
          .map((f) => f.fileHash.toLowerCase())
          .toSet();
      final selectedSetLower = selected.map((h) => h.toLowerCase()).toSet();
      final remaining = _orphans
          .where(
            (o) =>
                !selectedSetLower.contains(o.fileHash.toLowerCase()) ||
                failedHashesLower.contains(o.fileHash.toLowerCase()),
          )
          .toList();
      final remainingHashes = remaining.map((o) => o.fileHash).toSet();
      setState(() {
        _isDeleting = false;
        _failedFiles = failedFiles;
        _lastDeletedCount = deletedCount;
        _orphans = remaining;
        _expandedHashes.removeWhere((h) => !remainingHashes.contains(h));
        _selectedHashes
          ..clear()
          ..addAll(
            remaining
                .where(
                  (o) => failedHashesLower.contains(o.fileHash.toLowerCase()),
                )
                .map((o) => o.fileHash),
          );
      });
      return;
    }
    if (widget.onPruned != null) {
      await widget.onPruned!(result);
    }
    if (!mounted) return;
    widget.onClose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final selectedCount = _selectedHashes.length;

    return BlockSemantics(
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (!_isDeleting) widget.onClose();
          },
        },
        child: Focus(
          autofocus: true,
          child: Container(
            color: const Color(0x80000000),
            alignment: Alignment.center,
            padding: const EdgeInsets.all(LyraSpacing.xl),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: _dialogMaxWidth,
                maxHeight: 620.0,
              ),
              child: LyraDialog(
                key: const Key('orphan_inspection_dialog'),
                onClose: _isDeleting ? null : widget.onClose,
                title: Text(
                  'Inspect Orphaned Blobs',
                  style: LyraTypography.h3(tokens),
                ),
                description: Text(
                  'Review unreferenced database records and untracked disk files before permanently deleting them.',
                  style: LyraTypography.muted(tokens),
                ),
                actions: [
                  _wrapActions(context, [
                    LyraButton.ghost(
                      key: const Key('orphan_dialog_cancel_button'),
                      size: LyraButtonSize.sm,
                      onPressed: _isDeleting ? null : widget.onClose,
                      child: Text(
                        !_isLoading &&
                                _orphans.isEmpty &&
                                (_failedFiles.isNotEmpty ||
                                    _totalEntityGcCount == 0)
                            ? 'Close'
                            : 'Cancel',
                      ),
                    ),
                    LyraButton.destructive(
                      key: const Key('orphan_dialog_confirm_button'),
                      size: LyraButtonSize.sm,
                      onPressed: _canConfirmDelete ? _confirmDelete : null,
                      child: Text(
                        _isDeleting
                            ? 'Deleting...'
                            : selectedCount > 0
                            ? 'Delete ($selectedCount)'
                            : _canConfirmEntityOnly
                            ? 'Delete Records ($_totalEntityGcCount)'
                            : 'Delete',
                      ),
                    ),
                  ]),
                ],
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.initialOrphans == null) ...[
                      _buildEntityGcOptions(tokens),
                      const SizedBox(height: LyraSpacing.sm),
                    ],
                    _buildBody(tokens),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEntityGcOptions(LyraThemeTokens tokens) {
    final disabled = _isDeleting;
    final parts = <String>[
      if (_prunedAudioCount > 0) '$_prunedAudioCount audio',
      if (_prunedImageCount > 0) '$_prunedImageCount image',
      if (_prunedTextCount > 0) '$_prunedTextCount text',
    ];
    return Container(
      key: const Key('orphan_gc_options_panel'),
      padding: const EdgeInsets.symmetric(
        horizontal: LyraSpacing.md,
        vertical: LyraSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: tokens.secondary.withValues(alpha: 0.3),
        borderRadius: LyraRadius.smRadius,
        border: Border.all(color: tokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Also include unreferenced metadata records (opt-in)',
            style: LyraTypography.small(tokens).copyWith(
              fontWeight: FontWeight.w600,
              color: tokens.textMuted,
              fontSize: 11.5,
            ),
          ),
          const SizedBox(height: LyraSpacing.xs),
          Wrap(
            spacing: LyraSpacing.md,
            runSpacing: LyraSpacing.xs,
            children: [
              LyraCheckbox(
                key: const Key('orphan_gc_audio_checkbox'),
                value: _pruneUnreferencedAudio,
                onChanged: disabled
                    ? null
                    : (v) {
                        setState(() => _pruneUnreferencedAudio = v);
                        _runDryRunInspection();
                      },
                label: Text(
                  'Unreferenced audio',
                  style: LyraTypography.small(tokens),
                ),
              ),
              LyraCheckbox(
                key: const Key('orphan_gc_images_checkbox'),
                value: _pruneUnreferencedImages,
                onChanged: disabled
                    ? null
                    : (v) {
                        setState(() => _pruneUnreferencedImages = v);
                        _runDryRunInspection();
                      },
                label: Text(
                  'Unreferenced images',
                  style: LyraTypography.small(tokens),
                ),
              ),
              LyraCheckbox(
                key: const Key('orphan_gc_texts_checkbox'),
                value: _pruneUnreferencedTexts,
                onChanged: disabled
                    ? null
                    : (v) {
                        setState(() => _pruneUnreferencedTexts = v);
                        _runDryRunInspection();
                      },
                label: Text(
                  'Unreferenced texts',
                  style: LyraTypography.small(tokens),
                ),
              ),
            ],
          ),
          if (parts.isNotEmpty) ...[
            const SizedBox(height: LyraSpacing.xs),
            Text(
              '${_selectedHashes.isEmpty ? 'Will remove' : 'Will also remove'} ${parts.join(', ')} record(s). Parent roots of live versions are preserved.',
              key: const Key('orphan_gc_preview_summary'),
              style: LyraTypography.small(
                tokens,
              ).copyWith(color: tokens.textMuted, fontSize: 11.5),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBody(LyraThemeTokens tokens) {
    if (_isLoading) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: LyraSpacing.xxl),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            LyraSpinner(size: 16.0, color: tokens.textMuted),
            const SizedBox(width: LyraSpacing.sm),
            Flexible(
              child: Text(
                'Scanning CAS pool for orphaned blobs...',
                style: LyraTypography.muted(tokens),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      );
    }

    if (_errorMessage != null && _orphans.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: LyraSpacing.xl),
        child: Text(
          _errorMessage!,
          style: LyraTypography.small(
            tokens,
          ).copyWith(color: tokens.destructive),
        ),
      );
    }

    if (_orphans.isEmpty && _failedFiles.isNotEmpty) {
      return _buildFailedFilesBanner(tokens);
    }

    if (_orphans.isEmpty) {
      final hasQueuedEntities = _totalEntityGcCount > 0;
      final recordNoun = _totalEntityGcCount == 1 ? 'record' : 'records';
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: LyraSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              hasQueuedEntities
                  ? LucideIcons.alertCircle
                  : LucideIcons.circleCheck,
              size: 28.0,
              color: hasQueuedEntities ? tokens.warning : tokens.success,
            ),
            const SizedBox(height: LyraSpacing.sm),
            Text(
              hasQueuedEntities
                  ? 'No orphaned files on disk.'
                  : 'No orphaned blobs found.',
              style: LyraTypography.p(
                tokens,
              ).copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: LyraSpacing.xs),
            Text(
              hasQueuedEntities
                  ? '$_totalEntityGcCount unreferenced library $recordNoun queued for opt-in cleanup.'
                  : 'All physical CAS objects and database records are currently referenced.',
              style: LyraTypography.muted(tokens),
            ),
          ],
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_errorMessage != null) ...[
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: LyraSpacing.md,
              vertical: LyraSpacing.sm,
            ),
            decoration: BoxDecoration(
              color: tokens.destructive.withValues(alpha: 0.12),
              borderRadius: LyraRadius.smRadius,
              border: Border.all(
                color: tokens.destructive.withValues(alpha: 0.5),
              ),
            ),
            child: Text(
              _errorMessage!,
              style: LyraTypography.small(
                tokens,
              ).copyWith(color: tokens.destructive),
            ),
          ),
          const SizedBox(height: LyraSpacing.sm),
        ],
        if (_failedFiles.isNotEmpty) ...[
          _buildFailedFilesBanner(tokens),
          const SizedBox(height: LyraSpacing.sm),
        ],
        // Selection Summary Toolbar
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: LyraSpacing.md,
            vertical: LyraSpacing.sm,
          ),
          decoration: BoxDecoration(
            color: tokens.secondary.withValues(alpha: 0.45),
            borderRadius: LyraRadius.smRadius,
            border: Border.all(color: tokens.border),
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: LyraSpacing.sm,
            runSpacing: LyraSpacing.xs,
            children: [
              LyraCheckbox(
                key: const Key('orphan_select_all_checkbox'),
                value: _allSelected,
                onChanged: _isDeleting ? null : (_) => _toggleSelectAll(),
                label: Text(
                  _allSelected ? 'Deselect All' : 'Select All',
                  style: LyraTypography.small(tokens),
                ),
              ),
              Text(
                '${_selectedHashes.length} of ${_orphans.length} selected · ${CasController.formatBytes(_selectedBytes)}',
                style: LyraTypography.small(tokens).copyWith(
                  color: tokens.textMuted,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        if (_isRefreshingPreview) ...[
          const SizedBox(height: LyraSpacing.xs),
          Text(
            'Updating cleanup preview...',
            key: const Key('orphan_preview_refreshing_hint'),
            style: LyraTypography.small(tokens).copyWith(
              color: tokens.textMuted,
            ),
          ),
        ] else if (_selectedHashes.isEmpty &&
            _errorMessage == null &&
            _totalEntityGcCount == 0) ...[
          const SizedBox(height: LyraSpacing.xs),
          Text(
            'Select at least one file to prune.',
            key: const Key('orphan_select_hint'),
            style: LyraTypography.small(tokens).copyWith(
              color: tokens.textMuted,
            ),
          ),
        ],
        const SizedBox(height: LyraSpacing.sm),

        // Scrollable Orphan Rows
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 340.0),
          child: Container(
            decoration: BoxDecoration(
              color: tokens.card,
              borderRadius: LyraRadius.smRadius,
              border: Border.all(color: tokens.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: ListView.separated(
              controller: _scrollController,
              shrinkWrap: true,
              itemCount: _orphans.length,
              separatorBuilder: (context, index) => Container(
                height: 1.0,
                color: tokens.border.withValues(alpha: 0.5),
              ),
              itemBuilder: (context, index) =>
                  _buildOrphanRow(tokens, _orphans[index]),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFailedFilesBanner(LyraThemeTokens tokens) {
    final failCount = _failedFiles.length;
    final noun = failCount == 1 ? 'file' : 'files';
    final heading = _lastDeletedCount > 0
        ? 'Failed to delete $failCount $noun ($_lastDeletedCount deleted).'
        : 'Failed to delete $failCount $noun.';

    return Container(
      key: const Key('orphan_prune_failed_files_banner'),
      padding: const EdgeInsets.symmetric(
        horizontal: LyraSpacing.md,
        vertical: LyraSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: tokens.destructive.withValues(alpha: 0.12),
        borderRadius: LyraRadius.smRadius,
        border: Border.all(color: tokens.destructive.withValues(alpha: 0.5)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            heading,
            style: LyraTypography.small(
              tokens,
            ).copyWith(color: tokens.destructive, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: LyraSpacing.xs),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 120.0),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: _failedFiles.map((f) {
                  final label = f.shortHash.isNotEmpty
                      ? f.shortHash
                      : f.sourceLabel;
                  final pathSuffix = f.path.isNotEmpty ? ' · ${f.path}' : '';
                  return Padding(
                    padding: const EdgeInsets.only(top: LyraSpacing.xs),
                    child: Text(
                      '$label [${f.stage}]: ${f.reason}$pathSuffix',
                      style: LyraTypography.small(
                        tokens,
                      ).copyWith(color: tokens.destructive),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOrphanRow(LyraThemeTokens tokens, CasOrphanItem item) {
    final isSelected = _selectedHashes.contains(item.fileHash);
    final isExpanded = _expandedHashes.contains(item.fileHash);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: LyraSpacing.md,
            vertical: LyraSpacing.sm,
          ),
          child: Row(
            children: [
              LyraCheckbox(
                key: Key('orphan_checkbox_${item.fileHash}'),
                value: isSelected,
                onChanged: _isDeleting
                    ? null
                    : (_) => _toggleSelection(item.fileHash),
              ),
              const SizedBox(width: LyraSpacing.sm),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _toggleExpanded(item.fileHash),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: LyraSpacing.xs,
                        runSpacing: 4.0,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            item.shortHash,
                            style: LyraTypography.mono(
                              tokens,
                              fontSize: 12.0,
                            ).copyWith(fontWeight: FontWeight.w600),
                          ),
                          item.isDiskUntracked
                              ? LyraBadge.destructive(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6.0,
                                    vertical: 1.0,
                                  ),
                                  child: Text(
                                    item.sourceLabel,
                                    style: const TextStyle(fontSize: 11.0),
                                  ),
                                )
                              : LyraBadge.secondary(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6.0,
                                    vertical: 1.0,
                                  ),
                                  child: Text(
                                    item.sourceLabel,
                                    style: const TextStyle(fontSize: 11.0),
                                  ),
                                ),
                          if (!item.fileExists)
                            LyraBadge.destructive(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6.0,
                                vertical: 1.0,
                              ),
                              child: const Text(
                                'Missing on Disk',
                                style: TextStyle(fontSize: 11.0),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 2.0),
                      Text(
                        '${CasController.formatBytes(item.fileSize)} · '
                        '${item.mimeType.isNotEmpty ? item.mimeType : item.assetType}',
                        style: LyraTypography.small(
                          tokens,
                        ).copyWith(color: tokens.textMuted),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: LyraSpacing.xs),
              LyraButton.ghost(
                key: Key('orphan_expand_${item.fileHash}'),
                size: LyraButtonSize.sm,
                padding: const EdgeInsets.symmetric(horizontal: 6.0),
                onPressed: () => _toggleExpanded(item.fileHash),
                child: Icon(
                  isExpanded ? LucideIcons.chevronUp : LucideIcons.chevronDown,
                  size: 14.0,
                  color: tokens.textMuted,
                ),
              ),
            ],
          ),
        ),
        if (isExpanded) _buildExpandedDetails(tokens, item),
      ],
    );
  }

  Widget _buildExpandedDetails(LyraThemeTokens tokens, CasOrphanItem item) {
    return Container(
      padding: const EdgeInsets.fromLTRB(
        LyraSpacing.xl,
        LyraSpacing.sm,
        LyraSpacing.md,
        LyraSpacing.md,
      ),
      decoration: BoxDecoration(
        color: tokens.secondary.withValues(alpha: 0.3),
        border: Border(
          top: BorderSide(color: tokens.border.withValues(alpha: 0.5)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildInspectionSection(tokens, item),
          const SizedBox(height: LyraSpacing.sm),
          _buildSourceDataSection(tokens, item),
        ],
      ),
    );
  }

  Widget _buildInspectionSection(LyraThemeTokens tokens, CasOrphanItem item) {
    final inspection = item.inspection;
    if (!item.fileExists || inspection == null) {
      return Text(
        !item.fileExists
            ? 'File payload is missing on disk; only the orphaned database entry will be removed.'
            : 'No probe details available for this object.',
        style: LyraTypography.small(tokens).copyWith(color: tokens.textMuted),
      );
    }

    if (inspection.probeError != null && inspection.probeError!.isNotEmpty) {
      return Text(
        'Probe warning: ${inspection.probeError}',
        style: LyraTypography.small(tokens).copyWith(color: tokens.warning),
      );
    }

    switch (inspection.kind) {
      case 'audio':
        final metaParts = <String>[
          if (inspection.format != null && inspection.format!.isNotEmpty)
            inspection.format!.toUpperCase(),
          if (inspection.duration != null)
            _formatDuration(inspection.duration!),
          if (inspection.sampleRate != null)
            '${(inspection.sampleRate! / 1000).toStringAsFixed(1)} kHz',
          if (inspection.channels != null) '${inspection.channels} ch',
          if (inspection.hasCoverArt == true) 'Embedded Cover',
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Audio Probe',
              style: LyraTypography.small(
                tokens,
              ).copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4.0),
            if (metaParts.isNotEmpty)
              Text(
                metaParts.join(' · '),
                style: LyraTypography.small(
                  tokens,
                ).copyWith(color: tokens.textMuted),
              ),
            if (inspection.title != null && inspection.title!.isNotEmpty)
              _buildDetailLine(tokens, 'Title', inspection.title!),
            if (inspection.artist != null && inspection.artist!.isNotEmpty)
              _buildDetailLine(tokens, 'Artist', inspection.artist!),
            if (inspection.album != null && inspection.album!.isNotEmpty)
              _buildDetailLine(tokens, 'Album', inspection.album!),
          ],
        );

      case 'image':
        final dims = (inspection.width != null && inspection.height != null)
            ? '${inspection.width} × ${inspection.height} px'
            : 'Unknown dimensions';
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 64.0,
              height: 64.0,
              decoration: BoxDecoration(
                color: tokens.secondary,
                borderRadius: LyraRadius.smRadius,
                border: Border.all(color: tokens.border),
              ),
              child: LyraLocalImage(
                filePath: item.path,
                width: 64.0,
                height: 64.0,
                borderRadius: LyraRadius.smRadius,
                semanticLabel: 'Orphan image preview',
                fallback: Center(
                  child: Icon(
                    LucideIcons.image,
                    size: 22.0,
                    color: tokens.textMuted,
                  ),
                ),
              ),
            ),
            const SizedBox(width: LyraSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Image Probe',
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4.0),
                  _buildDetailLine(
                    tokens,
                    'Format',
                    (inspection.format ?? item.mimeType).toUpperCase(),
                  ),
                  _buildDetailLine(tokens, 'Dimensions', dims),
                ],
              ),
            ),
          ],
        );

      case 'text':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  'Text Preview',
                  style: LyraTypography.small(
                    tokens,
                  ).copyWith(fontWeight: FontWeight.w600),
                ),
                if (inspection.truncated) ...[
                  const SizedBox(width: LyraSpacing.xs),
                  Text(
                    '(truncated)',
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(color: tokens.textMuted),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 4.0),
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(maxHeight: 110.0),
              padding: const EdgeInsets.all(LyraSpacing.sm),
              decoration: BoxDecoration(
                color: tokens.card,
                borderRadius: LyraRadius.smRadius,
                border: Border.all(color: tokens.border),
              ),
              child: SingleChildScrollView(
                child: Text(
                  inspection.preview ?? '',
                  style: LyraTypography.mono(tokens, fontSize: 11.5),
                ),
              ),
            ),
          ],
        );

      default:
        return Text(
          'Format: ${inspection.format ?? item.mimeType}',
          style: LyraTypography.small(tokens).copyWith(color: tokens.textMuted),
        );
    }
  }

  Widget _buildSourceDataSection(LyraThemeTokens tokens, CasOrphanItem item) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Provenance (Source_Data)',
          style: LyraTypography.small(
            tokens,
          ).copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4.0),
        if (item.sourceData.isEmpty)
          Text(
            'No provenance records associated with this object.',
            style: LyraTypography.small(
              tokens,
            ).copyWith(color: tokens.textMuted),
          )
        else
          for (final sd in item.sourceData)
            Padding(
              padding: const EdgeInsets.only(bottom: 4.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${sd.sourceType}${sd.createdAt != null ? ' · ${sd.createdAt}' : ''}',
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(fontWeight: FontWeight.w500),
                  ),
                  if (sd.originalPath != null && sd.originalPath!.isNotEmpty)
                    Text(
                      sd.originalPath!,
                      style: LyraTypography.mono(
                        tokens,
                        fontSize: 11.0,
                      ).copyWith(color: tokens.textMuted),
                      overflow: TextOverflow.ellipsis,
                    ),
                  if (sd.note != null && sd.note!.isNotEmpty)
                    Text(
                      sd.note!,
                      style: LyraTypography.small(
                        tokens,
                      ).copyWith(color: tokens.textMuted),
                    ),
                ],
              ),
            ),
      ],
    );
  }

  Widget _buildDetailLine(LyraThemeTokens tokens, String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(top: 2.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 76.0,
            child: Text(
              label,
              style: LyraTypography.small(
                tokens,
              ).copyWith(color: tokens.textMuted),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: LyraTypography.small(tokens),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  String _formatDuration(double seconds) {
    final totalSec = seconds.round().clamp(0, 86400 * 10);
    final mins = totalSec ~/ 60;
    final secs = totalSec % 60;
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }
}
