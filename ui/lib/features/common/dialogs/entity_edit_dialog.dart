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

/// Supported domain entity types for [EntityEditDialog].
enum EntityEditKind { playlist, album, artist, tag, work }

/// Validated form output returned by [EntityEditDialog] on submit.
@immutable
class EntityEditResult {
  /// Primary title or name (always non-empty, trimmed).
  final String name;

  /// Optional description (used for [EntityEditKind.playlist]).
  final String? description;

  /// Optional release year (used for [EntityEditKind.album]).
  final int? releaseYear;

  /// Optional category (used for [EntityEditKind.tag], defaults to `'general'`).
  final String? category;

  const EntityEditResult({
    required this.name,
    this.description,
    this.releaseYear,
    this.category,
  });

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is EntityEditResult &&
        other.name == name &&
        other.description == description &&
        other.releaseYear == releaseYear &&
        other.category == category;
  }

  @override
  int get hashCode => Object.hash(name, description, releaseYear, category);

  @override
  String toString() =>
      'EntityEditResult(name: $name, description: $description, '
      'releaseYear: $releaseYear, category: $category)';
}

/// Reusable modal dialog for creating or editing a Playlist, Album, Artist, Tag, or Work.
///
/// Validates required non-empty names inline, supports Enter to submit and Esc
/// to cancel, and disposes all owned [TextEditingController] instances cleanly.
class EntityEditDialog extends StatefulWidget {
  final EntityEditKind kind;
  final bool isCreate;
  final String? initialName;
  final String? initialDescription;
  final int? initialReleaseYear;
  final String? initialCategory;
  final ValueChanged<EntityEditResult>? onSubmit;
  final VoidCallback? onCancel;

  /// Optional callback to open cover/artwork management for this entity.
  final VoidCallback? onManageArtwork;

  const EntityEditDialog({
    super.key,
    required this.kind,
    this.isCreate = false,
    this.initialName,
    this.initialDescription,
    this.initialReleaseYear,
    this.initialCategory,
    this.onSubmit,
    this.onCancel,
    this.onManageArtwork,
  });

  @override
  State<EntityEditDialog> createState() => _EntityEditDialogState();
}

class _EntityEditDialogState extends State<EntityEditDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _secondaryController;
  String? _nameError;
  String? _secondaryError;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.initialName ?? '');
    _secondaryController = TextEditingController(text: _initialSecondaryText());
  }

  String _initialSecondaryText() {
    switch (widget.kind) {
      case EntityEditKind.playlist:
        return widget.initialDescription ?? '';
      case EntityEditKind.album:
        return widget.initialReleaseYear?.toString() ?? '';
      case EntityEditKind.tag:
        return widget.initialCategory ?? 'general';
      case EntityEditKind.artist:
      case EntityEditKind.work:
        return '';
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _secondaryController.dispose();
    super.dispose();
  }

  String get _entityLabel {
    switch (widget.kind) {
      case EntityEditKind.playlist:
        return 'Playlist';
      case EntityEditKind.album:
        return 'Album';
      case EntityEditKind.artist:
        return 'Artist';
      case EntityEditKind.tag:
        return 'Tag';
      case EntityEditKind.work:
        return 'Work';
    }
  }

  String get _primaryFieldLabel {
    switch (widget.kind) {
      case EntityEditKind.playlist:
      case EntityEditKind.album:
      case EntityEditKind.work:
        return 'Title';
      case EntityEditKind.artist:
      case EntityEditKind.tag:
        return 'Name';
    }
  }

  String get _primaryPlaceholder {
    switch (widget.kind) {
      case EntityEditKind.playlist:
        return 'Enter playlist title';
      case EntityEditKind.album:
        return 'Enter album title';
      case EntityEditKind.artist:
        return 'Enter artist name';
      case EntityEditKind.tag:
        return 'Enter tag name';
      case EntityEditKind.work:
        return 'Enter work title';
    }
  }

  bool get _hasSecondaryField =>
      widget.kind == EntityEditKind.playlist ||
      widget.kind == EntityEditKind.album ||
      widget.kind == EntityEditKind.tag;

  String get _dialogTitle =>
      widget.isCreate ? 'New $_entityLabel' : 'Edit $_entityLabel';

  String get _submitLabel =>
      widget.isCreate ? 'Create $_entityLabel' : 'Save Changes';

  void _handleCancel() {
    if (widget.onCancel != null) {
      widget.onCancel!();
    } else {
      Navigator.maybeOf(context)?.pop();
    }
  }

  void _handleSubmit() {
    final trimmedName = _nameController.text.trim();
    String? nameErr;
    String? secondaryErr;
    int? parsedYear;

    if (trimmedName.isEmpty) {
      nameErr = '$_primaryFieldLabel is required.';
    }

    if (widget.kind == EntityEditKind.album) {
      final rawYear = _secondaryController.text.trim();
      if (rawYear.isNotEmpty) {
        final year = int.tryParse(rawYear);
        if (year == null || year < 1 || year > 3000) {
          secondaryErr = 'Release year must be between 1 and 3000.';
        } else {
          parsedYear = year;
        }
      }
    }

    if (nameErr != null || secondaryErr != null) {
      setState(() {
        _nameError = nameErr;
        _secondaryError = secondaryErr;
      });
      return;
    }

    final secondaryTrimmed = _secondaryController.text.trim();
    final result = EntityEditResult(
      name: trimmedName,
      description: widget.kind == EntityEditKind.playlist
          ? (secondaryTrimmed.isEmpty ? null : secondaryTrimmed)
          : null,
      releaseYear: widget.kind == EntityEditKind.album ? parsedYear : null,
      category: widget.kind == EntityEditKind.tag
          ? (secondaryTrimmed.isEmpty ? 'general' : secondaryTrimmed)
          : null,
    );

    if (widget.onSubmit != null) {
      widget.onSubmit!(result);
    } else {
      Navigator.maybeOf(context)?.pop(result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final maxBodyHeight = (screenHeight - 220.0).clamp(120.0, 420.0);

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): _handleCancel,
      },
      child: Center(
        key: const Key('entity_edit_dialog'),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440.0),
          child: LyraDialog(
            onClose: _handleCancel,
            title: Text(
              _dialogTitle,
              style: LyraTypography.h3(tokens),
              overflow: TextOverflow.ellipsis,
            ),
            actions: [
              LyraButton.outline(
                key: const Key('entity_edit_cancel_button'),
                size: LyraButtonSize.sm,
                onPressed: _handleCancel,
                child: const Text('Cancel'),
              ),
              LyraButton.primary(
                key: const Key('entity_edit_submit_button'),
                size: LyraButtonSize.sm,
                onPressed: _handleSubmit,
                child: Text(_submitLabel),
              ),
            ],
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxBodyHeight),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      _primaryFieldLabel,
                      style: LyraTypography.small(tokens),
                    ),
                    const SizedBox(height: LyraSpacing.xs),
                    LyraInput(
                      key: const Key('entity_edit_name_input'),
                      controller: _nameController,
                      placeholder: _primaryPlaceholder,
                      autofocus: true,
                      onChanged: (_) {
                        if (_nameError != null) {
                          setState(() => _nameError = null);
                        }
                      },
                      onSubmitted: (_) => _handleSubmit(),
                    ),
                    if (_nameError != null) ...[
                      const SizedBox(height: LyraSpacing.xs),
                      Text(
                        _nameError!,
                        key: const Key('entity_edit_name_error'),
                        style: LyraTypography.small(
                          tokens,
                        ).copyWith(color: tokens.destructive),
                      ),
                    ],
                    if (_hasSecondaryField) ...[
                      const SizedBox(height: LyraSpacing.md),
                      _buildSecondaryField(tokens),
                    ],
                    if (widget.onManageArtwork != null) ...[
                      const SizedBox(height: LyraSpacing.md),
                      Container(height: 1.0, color: tokens.border),
                      const SizedBox(height: LyraSpacing.md),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: LyraButton.outline(
                          key: const Key('entity_edit_manage_artwork_button'),
                          size: LyraButtonSize.sm,
                          leading: const Icon(LucideIcons.image, size: 14.0),
                          onPressed: widget.onManageArtwork,
                          child: Text(
                            widget.kind == EntityEditKind.artist
                                ? 'Edit Images...'
                                : 'Edit Cover...',
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSecondaryField(LyraThemeTokens tokens) {
    final String label;
    final String placeholder;
    TextInputType? keyboardType;
    List<TextInputFormatter>? inputFormatters;

    switch (widget.kind) {
      case EntityEditKind.playlist:
        label = 'Description';
        placeholder = 'Optional notes or description';
      case EntityEditKind.album:
        label = 'Release Year';
        placeholder = 'e.g. 1959';
        keyboardType = TextInputType.number;
        inputFormatters = [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(4),
        ];
      case EntityEditKind.tag:
        label = 'Category';
        placeholder = 'e.g. genre, mood, general';
      case EntityEditKind.artist:
      case EntityEditKind.work:
        return const SizedBox.shrink();
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: LyraTypography.small(tokens)),
        const SizedBox(height: LyraSpacing.xs),
        LyraInput(
          key: const Key('entity_edit_secondary_input'),
          controller: _secondaryController,
          placeholder: placeholder,
          keyboardType: keyboardType,
          inputFormatters: inputFormatters,
          onChanged: (_) {
            if (_secondaryError != null) {
              setState(() => _secondaryError = null);
            }
          },
          onSubmitted: (_) => _handleSubmit(),
        ),
        if (_secondaryError != null) ...[
          const SizedBox(height: LyraSpacing.xs),
          Text(
            _secondaryError!,
            key: const Key('entity_edit_secondary_error'),
            style: LyraTypography.small(
              tokens,
            ).copyWith(color: tokens.destructive),
          ),
        ],
      ],
    );
  }
}
