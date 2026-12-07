// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../design_system/contracts/lyra_contracts.dart';
import '../../../design_system/factory/lyra_design_system_scope.dart';
import '../../../design_system/tokens/lyra_tokens.dart';
import '../../../design_system/widgets/lyra_badge.dart';
import '../../../design_system/widgets/lyra_button.dart';
import '../../../design_system/widgets/lyra_checkbox.dart';
import '../../../design_system/widgets/lyra_dialog.dart';
import '../../../design_system/widgets/lyra_input.dart';
import '../../../design_system/widgets/lyra_spinner.dart';
import '../../models/tag.dart';
import '../../services/music_service.dart';

/// Reusable modal dialog for assigning or removing tags on any domain entity
/// (`track`, `album`, `artist`, `playlist`, `work`), with live search and
/// inline tag creation + auto-assignment.
class ManageEntityTagsDialog extends StatefulWidget {
  final MusicService musicService;
  final String entityId;

  /// One of `'track'`, `'album'`, `'artist'`, `'playlist'`, `'work'`.
  final String entityType;
  final String entityName;
  final VoidCallback? onChanged;
  final VoidCallback? onClose;

  const ManageEntityTagsDialog({
    super.key,
    required this.musicService,
    required this.entityId,
    required this.entityType,
    required this.entityName,
    this.onChanged,
    this.onClose,
  });

  @override
  State<ManageEntityTagsDialog> createState() => _ManageEntityTagsDialogState();
}

class _ManageEntityTagsDialogState extends State<ManageEntityTagsDialog> {
  late final TextEditingController _searchController;

  List<Tag> _allTags = const [];
  Set<String> _assignedTagIds = {};
  final Set<String> _pendingTagIds = {};
  bool _isLoading = true;
  bool _isCreating = false;
  String? _errorMessage;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController();
    _loadTags();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadTags() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      final results = await Future.wait([
        widget.musicService.getTags(),
        widget.musicService.getEntityTags(
          widget.entityId,
          entityType: widget.entityType,
        ),
      ]);
      if (!mounted) return;
      final allTags = results[0];
      final assignedTags = results[1];
      setState(() {
        _allTags = allTags;
        _assignedTagIds = assignedTags.map((t) => t.id).toSet();
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Failed to load tags: $e';
        _isLoading = false;
      });
    }
  }

  List<Tag> get _filteredTags {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return _allTags;
    return _allTags.where((t) {
      return t.name.toLowerCase().contains(q) ||
          t.category.toLowerCase().contains(q);
    }).toList();
  }

  bool get _canCreateInline {
    final trimmed = _query.trim();
    if (trimmed.isEmpty) return false;
    final lower = trimmed.toLowerCase();
    return !_allTags.any((t) => t.name.trim().toLowerCase() == lower);
  }

  Future<void> _toggleTag(Tag tag) async {
    if (_pendingTagIds.contains(tag.id)) return;
    final currentlyAssigned = _assignedTagIds.contains(tag.id);
    setState(() {
      _pendingTagIds.add(tag.id);
      _errorMessage = null;
    });
    try {
      if (currentlyAssigned) {
        await widget.musicService.removeTag(
          entityId: widget.entityId,
          tagId: tag.id,
          entityType: widget.entityType,
        );
      } else {
        await widget.musicService.assignTag(
          entityId: widget.entityId,
          tagId: tag.id,
          entityType: widget.entityType,
        );
      }
      if (!mounted) return;
      setState(() {
        if (currentlyAssigned) {
          _assignedTagIds.remove(tag.id);
        } else {
          _assignedTagIds.add(tag.id);
        }
        _pendingTagIds.remove(tag.id);
      });
      widget.onChanged?.call();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _pendingTagIds.remove(tag.id);
        _errorMessage = 'Failed to update tag "${tag.name}": $e';
      });
    }
  }

  Future<void> _createAndAssignTag() async {
    final trimmed = _query.trim();
    if (trimmed.isEmpty || _isCreating) return;
    setState(() {
      _isCreating = true;
      _errorMessage = null;
    });
    try {
      final created = await widget.musicService.createTag(name: trimmed);
      if (!mounted) return;
      setState(() {
        if (!_allTags.any((t) => t.id == created.id)) {
          _allTags = [..._allTags, created];
        }
      });
      await widget.musicService.assignTag(
        entityId: widget.entityId,
        tagId: created.id,
        entityType: widget.entityType,
      );
      if (!mounted) return;
      setState(() {
        _assignedTagIds.add(created.id);
        _isCreating = false;
        _query = '';
        _searchController.clear();
      });
      widget.onChanged?.call();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isCreating = false;
        _errorMessage = 'Failed to create or assign tag "$trimmed": $e';
      });
    }
  }

  void _handleClose() {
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
    final maxListHeight = (screenHeight - 300.0).clamp(120.0, 320.0);
    final filtered = _filteredTags;

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): _handleClose,
      },
      child: Center(
        key: const Key('manage_entity_tags_dialog'),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460.0),
          child: LyraDialog(
            onClose: _handleClose,
            title: Text(
              'Manage Tags',
              style: LyraTypography.h3(tokens),
              overflow: TextOverflow.ellipsis,
            ),
            description: Text(
              widget.entityName,
              style: LyraTypography.muted(tokens),
              overflow: TextOverflow.ellipsis,
            ),
            actions: [
              LyraButton.primary(
                key: const Key('manage_tags_done_button'),
                size: LyraButtonSize.sm,
                onPressed: _handleClose,
                child: const Text('Done'),
              ),
            ],
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LyraInput(
                  key: const Key('manage_tags_search_input'),
                  controller: _searchController,
                  placeholder: 'Search or create tag',
                  leading: Icon(
                    LucideIcons.search,
                    size: 14.0,
                    color: tokens.textMuted,
                  ),
                  onChanged: (value) => setState(() => _query = value),
                  onSubmitted: (_) {
                    if (_canCreateInline) {
                      _createAndAssignTag();
                    }
                  },
                ),
                if (_errorMessage != null) ...[
                  const SizedBox(height: LyraSpacing.sm),
                  Text(
                    _errorMessage!,
                    key: const Key('manage_tags_error_text'),
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(color: tokens.destructive),
                  ),
                ],
                if (_canCreateInline) ...[
                  const SizedBox(height: LyraSpacing.sm),
                  LyraButton.outline(
                    key: const Key('manage_tags_create_inline_button'),
                    size: LyraButtonSize.sm,
                    onPressed: _isCreating ? null : _createAndAssignTag,
                    leading: const Icon(LucideIcons.plus, size: 14.0),
                    child: Flexible(
                      child: Text(
                        'Create "${_query.trim()}"',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: LyraSpacing.sm),
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: maxListHeight),
                  child: _buildTagList(tokens, filtered),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTagList(LyraThemeTokens tokens, List<Tag> filtered) {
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
                ? 'No tags in library yet.'
                : 'No matching tags.',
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
        final tag = filtered[index];
        final isAssigned = _assignedTagIds.contains(tag.id);
        final isPending = _pendingTagIds.contains(tag.id);

        return GestureDetector(
          key: Key('manage_tags_row_${tag.id}'),
          behavior: HitTestBehavior.opaque,
          onTap: isPending ? null : () => _toggleTag(tag),
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: LyraSpacing.sm,
              vertical: LyraSpacing.xs + 2.0,
            ),
            decoration: BoxDecoration(
              color: isAssigned
                  ? tokens.secondary.withValues(alpha: 0.45)
                  : tokens.itemHoverTransparent,
              borderRadius: LyraRadius.smRadius,
            ),
            child: Row(
              children: [
                LyraCheckbox(
                  key: Key('manage_tags_checkbox_${tag.id}'),
                  value: isAssigned,
                  enabled: !isPending,
                  onChanged: isPending ? null : (_) => _toggleTag(tag),
                ),
                const SizedBox(width: LyraSpacing.sm),
                Expanded(
                  child: Text(
                    tag.displayName,
                    style: LyraTypography.p(tokens),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: LyraSpacing.sm),
                LyraBadge.outline(
                  child: Text(
                    tag.displayCategory,
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(color: tokens.textMuted),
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
