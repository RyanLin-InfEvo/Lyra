// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../design_system/contracts/lyra_contracts.dart';
import '../../../design_system/factory/lyra_design_system_scope.dart';
import '../../../design_system/tokens/lyra_tokens.dart';
import '../../../design_system/widgets/lyra_button.dart';
import '../../../design_system/widgets/lyra_dialog.dart';
import '../../../design_system/widgets/lyra_input.dart';
import '../../../design_system/widgets/lyra_spinner.dart';
import '../../models/track.dart';
import '../../models/work.dart';
import '../../services/music_service.dart';

/// Reusable modal dialog for linking a [Track] to an existing musical [Work],
/// unlinking its current Work (`work_id: null`), or creating a new Work inline
/// and assigning it immediately.
class AssignWorkDialog extends StatefulWidget {
  final MusicService musicService;
  final Track track;
  final ValueChanged<Track>? onWorkChanged;
  final ValueChanged<Work>? onWorkCreated;
  final VoidCallback? onClose;

  const AssignWorkDialog({
    super.key,
    required this.musicService,
    required this.track,
    this.onWorkChanged,
    this.onWorkCreated,
    this.onClose,
  });

  @override
  State<AssignWorkDialog> createState() => _AssignWorkDialogState();
}

class _AssignWorkDialogState extends State<AssignWorkDialog> {
  late final TextEditingController _searchController;

  List<Work> _works = const [];
  String? _selectedWorkId;
  bool _isLoading = true;
  bool _isSaving = false;
  String? _errorMessage;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController();
    _selectedWorkId =
        (widget.track.workId != null && widget.track.workId!.isNotEmpty)
        ? widget.track.workId
        : null;
    _loadWorks();
  }

  @override
  void didUpdateWidget(covariant AssignWorkDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.track.id != widget.track.id ||
        oldWidget.track.workId != widget.track.workId) {
      _selectedWorkId =
          (widget.track.workId != null && widget.track.workId!.isNotEmpty)
          ? widget.track.workId
          : null;
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadWorks() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      final works = await widget.musicService.getWorks();
      if (!mounted) return;
      setState(() {
        _works = works;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Failed to load works: $e';
        _isLoading = false;
      });
    }
  }

  List<Work> get _filteredWorks {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return _works;
    return _works.where((w) {
      return w.title.toLowerCase().contains(q) ||
          (w.composer?.toLowerCase().contains(q) ?? false) ||
          (w.iswc?.toLowerCase().contains(q) ?? false);
    }).toList();
  }

  bool get _canCreateInline {
    final trimmed = _query.trim();
    if (trimmed.isEmpty) return false;
    final lower = trimmed.toLowerCase();
    return !_works.any((w) => w.title.trim().toLowerCase() == lower);
  }

  bool get _hasLinkedWork =>
      widget.track.workId != null && widget.track.workId!.isNotEmpty;

  Future<void> _assignWork(String workId) async {
    if (_isSaving) return;
    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });
    try {
      final updated = await widget.musicService.updateTrackWork(
        widget.track.id,
        workId,
      );
      if (!mounted) return;
      setState(() => _isSaving = false);
      widget.onWorkChanged?.call(updated);
      if (widget.onClose != null) {
        widget.onClose!();
      } else {
        Navigator.maybeOf(context)?.pop(updated);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _errorMessage = 'Failed to assign work: $e';
      });
    }
  }

  Future<void> _unlinkWork() async {
    if (_isSaving) return;
    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });
    try {
      final updated = await widget.musicService.updateTrackWork(
        widget.track.id,
        null,
      );
      if (!mounted) return;
      setState(() => _isSaving = false);
      widget.onWorkChanged?.call(updated);
      if (widget.onClose != null) {
        widget.onClose!();
      } else {
        Navigator.maybeOf(context)?.pop(updated);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _errorMessage = 'Failed to unlink work: $e';
      });
    }
  }

  Future<void> _createAndAssignWork() async {
    final trimmed = _query.trim();
    if (trimmed.isEmpty || _isSaving) return;
    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });
    try {
      final created = await widget.musicService.createWork(title: trimmed);
      widget.onWorkCreated?.call(created);
      if (!mounted) return;
      setState(() {
        if (!_works.any((w) => w.id == created.id)) {
          _works = [..._works, created];
        }
        _selectedWorkId = created.id;
      });
      final updated = await widget.musicService.updateTrackWork(
        widget.track.id,
        created.id,
      );
      if (!mounted) return;
      setState(() => _isSaving = false);
      widget.onWorkChanged?.call(updated);
      if (widget.onClose != null) {
        widget.onClose!();
      } else {
        Navigator.maybeOf(context)?.pop(updated);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _errorMessage = 'Failed to create or assign work "$trimmed": $e';
      });
    }
  }

  void _handleCancel() {
    if (_isSaving) return;
    if (widget.onClose != null) {
      widget.onClose!();
    } else {
      Navigator.maybeOf(context)?.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final maxListHeight = (screenHeight - 320.0).clamp(120.0, 300.0);
    final filtered = _filteredWorks;

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): _handleCancel,
      },
      child: Center(
        key: const Key('assign_work_dialog'),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460.0),
          child: LyraDialog(
            onClose: _handleCancel,
            title: Text(
              'Assign Work',
              style: LyraTypography.h3(tokens),
              overflow: TextOverflow.ellipsis,
            ),
            description: Text(
              widget.track.displayTitle,
              style: LyraTypography.muted(tokens),
              overflow: TextOverflow.ellipsis,
            ),
            actions: [
              LyraButton.outline(
                key: const Key('assign_work_cancel_button'),
                size: LyraButtonSize.sm,
                onPressed: _isSaving ? null : _handleCancel,
                child: const Text('Cancel'),
              ),
              LyraButton.primary(
                key: const Key('assign_work_confirm_button'),
                size: LyraButtonSize.sm,
                onPressed: (_isSaving || _selectedWorkId == null)
                    ? null
                    : () => _assignWork(_selectedWorkId!),
                child: const Text('Assign Work'),
              ),
            ],
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_hasLinkedWork) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: LyraSpacing.sm,
                      vertical: LyraSpacing.xs + 2.0,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.secondary.withValues(alpha: 0.45),
                      borderRadius: LyraRadius.smRadius,
                      border: Border.all(color: tokens.border),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          LucideIcons.link,
                          size: 14.0,
                          color: tokens.textMuted,
                        ),
                        const SizedBox(width: LyraSpacing.sm),
                        Expanded(
                          child: Text(
                            widget.track.workTitle?.trim().isNotEmpty == true
                                ? widget.track.workTitle!
                                : widget.track.workId!,
                            style: LyraTypography.small(tokens),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: LyraSpacing.sm),
                        LyraButton.outline(
                          key: const Key('assign_work_unlink_button'),
                          size: LyraButtonSize.sm,
                          onPressed: _isSaving ? null : _unlinkWork,
                          child: const Text('Unlink'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: LyraSpacing.sm),
                ],
                LyraInput(
                  key: const Key('assign_work_search_input'),
                  controller: _searchController,
                  placeholder: 'Search or create work',
                  leading: Icon(
                    LucideIcons.search,
                    size: 14.0,
                    color: tokens.textMuted,
                  ),
                  onChanged: (value) => setState(() => _query = value),
                  onSubmitted: (_) {
                    if (_canCreateInline) {
                      _createAndAssignWork();
                    }
                  },
                ),
                if (_errorMessage != null) ...[
                  const SizedBox(height: LyraSpacing.sm),
                  Text(
                    _errorMessage!,
                    key: const Key('assign_work_error_text'),
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(color: tokens.destructive),
                  ),
                ],
                if (_canCreateInline) ...[
                  const SizedBox(height: LyraSpacing.sm),
                  LyraButton.outline(
                    key: const Key('assign_work_create_inline_button'),
                    size: LyraButtonSize.sm,
                    onPressed: _isSaving ? null : _createAndAssignWork,
                    leading: const Icon(LucideIcons.plus, size: 14.0),
                    child: Flexible(
                      child: Text(
                        'Create "${_query.trim()}" & Assign',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: LyraSpacing.sm),
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: maxListHeight),
                  child: _buildWorkList(tokens, filtered),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWorkList(LyraThemeTokens tokens, List<Work> filtered) {
    if (_isLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: LyraSpacing.xl),
        child: Center(child: LyraSpinner()),
      );
    }

    if (filtered.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: LyraSpacing.lg),
        child: Center(
          child: Text(
            _query.trim().isEmpty
                ? 'No works in library yet.'
                : 'No matching works.',
            style: LyraTypography.muted(tokens),
          ),
        ),
      );
    }

    return ListView.separated(
      shrinkWrap: true,
      itemCount: filtered.length,
      separatorBuilder: (_, _) => const SizedBox(height: LyraSpacing.xs),
      itemBuilder: (context, index) {
        final work = filtered[index];
        final isSelected = _selectedWorkId == work.id;
        final subtitleParts = <String>[
          if (work.composer != null && work.composer!.trim().isNotEmpty)
            work.composer!.trim(),
          if (work.displayDate != '-') work.displayDate,
        ];

        return GestureDetector(
          key: Key('assign_work_row_${work.id}'),
          behavior: HitTestBehavior.opaque,
          onTap: _isSaving
              ? null
              : () => setState(() => _selectedWorkId = work.id),
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: LyraSpacing.sm,
              vertical: LyraSpacing.xs + 2.0,
            ),
            decoration: BoxDecoration(
              color: isSelected
                  ? tokens.secondary
                  : tokens.itemHoverTransparent,
              borderRadius: LyraRadius.smRadius,
            ),
            child: Row(
              children: [
                Icon(
                  isSelected ? LucideIcons.check : LucideIcons.music,
                  size: 14.0,
                  color: isSelected ? tokens.primary : tokens.textMuted,
                ),
                const SizedBox(width: LyraSpacing.sm),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        work.title,
                        style: LyraTypography.p(tokens).copyWith(
                          fontWeight: isSelected
                              ? FontWeight.w600
                              : FontWeight.normal,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (subtitleParts.isNotEmpty)
                        Text(
                          subtitleParts.join(' · '),
                          style: LyraTypography.small(
                            tokens,
                          ).copyWith(color: tokens.textMuted),
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
