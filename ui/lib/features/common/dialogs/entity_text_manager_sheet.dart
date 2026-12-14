// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart' show SelectionArea, showDialog;
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shadcn_ui/shadcn_ui.dart'
    show ShadBorder, ShadDecoration, ShadTextarea, ShadTheme;

import '../../../core/bridge/lyra_bridge.dart';
import '../../../core/repositories/text_repository.dart';
import '../../../design_system/contracts/lyra_contracts.dart';
import '../../../design_system/factory/lyra_design_system_scope.dart';
import '../../../design_system/tokens/lyra_tokens.dart';
import '../../../design_system/widgets/lyra_button.dart';
import '../../../design_system/widgets/lyra_checkbox.dart';
import '../../../design_system/widgets/lyra_copy_button.dart';
import '../../../design_system/widgets/lyra_dialog.dart';
import '../../../design_system/widgets/lyra_input.dart';
import '../../../design_system/widgets/lyra_spinner.dart';
import '../../../design_system/widgets/lyra_tooltip.dart';
import '../../services/music_service.dart';

/// All 10 semantic roles defined by Core's `Entity_Text.role` contract.
const List<({String value, String label})> kEntityTextRoles = [
  (value: 'lyrics', label: 'Lyrics'),
  (value: 'lyrics_translation', label: 'Translation'),
  (value: 'lyrics_transliteration', label: 'Transliteration'),
  (value: 'description', label: 'Description'),
  (value: 'biography', label: 'Biography'),
  (value: 'liner_notes', label: 'Liner Notes'),
  (value: 'credits', label: 'Credits'),
  (value: 'review', label: 'Review'),
  (value: 'trivia', label: 'Trivia'),
  (value: 'other', label: 'Other'),
];

/// All 4 text formats accepted by Core's `Text.format` CHECK constraint.
const List<String> kEntityTextFormats = ['lrc', 'txt', 'srt', 'ttml'];

/// Returns true when Unicode scalar value [rune] is a C0/C1 control char
/// (including DEL `U+007F`) prohibited by Core `text.save` (allowing `\t`, `\n`, `\r`).
bool isDisallowedTextControlRune(int rune) {
  if (rune == 0x09 || rune == 0x0A || rune == 0x0D) return false;
  return (rune >= 0x00 && rune <= 0x1F) || (rune >= 0x7F && rune <= 0x9F);
}

/// Lists distinct disallowed C0/C1 control-character code points found in [input].
List<int> findDisallowedControlChars(String input) {
  final found = <int>[];
  for (final rune in input.runes) {
    if (isDisallowedTextControlRune(rune) && !found.contains(rune)) {
      found.add(rune);
    }
  }
  return found;
}

/// Removes disallowed C0/C1 control characters from [input]. Must only be invoked
/// after explicit user confirmation — never silently on save.
String stripDisallowedControlChars(String input) {
  final buffer = StringBuffer();
  for (final rune in input.runes) {
    if (!isDisallowedTextControlRune(rune)) {
      buffer.writeCharCode(rune);
    }
  }
  return buffer.toString();
}

/// Human-readable label for an `Entity_Text.role` value.
String labelForEntityTextRole(String? role) {
  final normalized = role?.trim() ?? '';
  for (final item in kEntityTextRoles) {
    if (item.value == normalized) return item.label;
  }
  return normalized.isEmpty ? 'Text' : normalized;
}

/// Formats a concise variant chip label from role, language, and format.
String formatTextVariantLabel(TextAssetRecord record) {
  final parts = <String>[];
  final role = record.role?.trim() ?? '';
  if (role == 'lyrics_translation') {
    parts.add('Trans.');
  } else if (role == 'lyrics_transliteration') {
    parts.add('Romaji/Translit.');
  } else if (role.isNotEmpty && role != 'lyrics') {
    parts.add(labelForEntityTextRole(role));
  }
  final lang = record.language.trim();
  if (lang.isNotEmpty) {
    parts.add(lang.toUpperCase());
  }
  final fmt = record.format.trim();
  if (fmt.isNotEmpty) {
    parts.add(fmt.toUpperCase());
  }
  if (parts.isEmpty) {
    return record.textHash.length > 8
        ? record.textHash.substring(0, 8)
        : record.textHash;
  }
  return parts.join(' • ');
}

/// Result of calling `text.get` in `entity_id` lookup mode with HTTP 409 fallback.
class EntityTextLookupOutcome {
  final TextAssetRecord? resolved;
  final List<TextAssetRecord> ambiguousVariants;

  const EntityTextLookupOutcome({
    this.resolved,
    this.ambiguousVariants = const [],
  });

  bool get isAmbiguous => resolved == null && ambiguousVariants.isNotEmpty;
}

/// Calls `text.get` scoped to [entityId] (plus optional [role]/[language]).
/// If Core responds with HTTP 409 `Conflict`, falls back to `text.get_entity_texts`
/// so the user can choose an explicit variant by `text_hash`.
Future<EntityTextLookupOutcome> resolveEntityTextWithFallback(
  MusicService service, {
  required String entityId,
  String? role,
  String? language,
}) async {
  try {
    final record = await service.getText(
      entityId: entityId,
      role: role,
      language: language,
    );
    return EntityTextLookupOutcome(resolved: record);
  } on LyraBridgeException catch (e) {
    if (e.code == 409) {
      final variants = await service.getEntityTexts(
        entityId,
        role: role,
        language: language,
      );
      return EntityTextLookupOutcome(ambiguousVariants: variants);
    }
    rethrow;
  }
}

Widget _wrapDialogActions(
  BuildContext context,
  List<Widget> actions, {
  required double dialogMaxWidth,
}) {
  final maxInnerWidth = (dialogMaxWidth - 48.0).clamp(0.0, double.infinity);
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

Color _mutedMetaColor(LyraThemeTokens tokens) =>
    tokens.text.withValues(alpha: 0.78);

enum _TextComposeMode { content, attachHash }

/// Modal dialog managing all 10 `Entity_Text` semantic roles for any Lyra entity
/// (`track`, `work`, `album`, `artist`).
class EntityTextManagerSheet extends StatefulWidget {
  final String entityId;
  final String entityType;
  final String entityName;
  final MusicService musicService;
  final String initialRole;
  final VoidCallback? onChanged;

  const EntityTextManagerSheet({
    super.key,
    required this.entityId,
    required this.entityType,
    required this.entityName,
    required this.musicService,
    this.initialRole = 'lyrics',
    this.onChanged,
  });

  @override
  State<EntityTextManagerSheet> createState() => _EntityTextManagerSheetState();
}

class _EntityTextManagerSheetState extends State<EntityTextManagerSheet> {
  List<TextAssetRecord> _records = const [];
  bool _hasLoadedRecords = false;
  String? _roleFilter;
  TextAssetRecord? _selectedRecord;
  String? _selectedContent;
  bool _isLoadingList = true;
  bool _isLoadingContent = false;
  String? _listError;
  String? _contentError;
  List<TextAssetRecord> _ambiguousVariants = const [];

  // Composer state
  bool _showComposer = false;
  _TextComposeMode _composeMode = _TextComposeMode.content;
  late String _composeRole;
  String _composeFormat = 'txt';
  late final TextEditingController _languageController;
  late final TextEditingController _contentController;
  late final TextEditingController _textHashController;
  List<int> _detectedControlChars = const [];
  bool _isSaving = false;
  String? _saveError;
  String? _crossRoleWarning;

  // Post-save additive slot cleanup and row unlink guards
  List<TextAssetRecord> _duplicateSlotCandidates = const [];
  final Set<String> _selectedUnlinkHashes = <String>{};
  final Set<String> _unlinkingHashes = <String>{};
  bool _isConfirmingUnlink = false;
  bool _isUnlinkingDuplicates = false;

  int _listCallId = 0;
  int _contentCallId = 0;

  @override
  void initState() {
    super.initState();
    _composeRole = kEntityTextRoles.any((r) => r.value == widget.initialRole)
        ? widget.initialRole
        : 'description';
    _composeFormat = _composeRole == 'lyrics' ? 'lrc' : 'txt';
    _languageController = TextEditingController();
    _contentController = TextEditingController();
    _textHashController = TextEditingController();
    _loadRecords();
  }

  @override
  void dispose() {
    _listCallId++;
    _contentCallId++;
    _languageController.dispose();
    _contentController.dispose();
    _textHashController.dispose();
    super.dispose();
  }

  void _openComposer() {
    if (_isSaving) return;
    setState(() {
      _showComposer = true;
      _saveError = null;
      _detectedControlChars = const [];
      _crossRoleWarning = null;
    });
  }

  void _closeComposer() {
    if (_isSaving) return;
    setState(() {
      _showComposer = false;
      _saveError = null;
      _detectedControlChars = const [];
    });
  }

  TextAssetRecord? _findCrossRoleMatch(
    List<TextAssetRecord> source,
    String hash,
    String targetRole,
  ) {
    final trimmed = hash.trim();
    if (trimmed.isEmpty) return null;
    for (final record in source) {
      final existingRole = record.role?.trim() ?? '';
      if (record.textHash == trimmed &&
          existingRole.isNotEmpty &&
          existingRole != targetRole) {
        return record;
      }
    }
    return null;
  }

  Future<void> _loadRecords({String? selectHash}) async {
    final callId = ++_listCallId;
    setState(() {
      _isLoadingList = true;
      _listError = null;
    });
    try {
      final records = await widget.musicService.getEntityTexts(widget.entityId);
      if (!mounted || callId != _listCallId) return;
      final visible = _roleFilter == null
          ? records
          : records.where((r) => r.role == _roleFilter).toList();
      TextAssetRecord? nextSelected;
      if (selectHash != null && selectHash.isNotEmpty) {
        nextSelected = visible
            .where((r) => r.textHash == selectHash)
            .firstOrNull;
      } else if (_selectedRecord != null) {
        nextSelected = visible
            .where((r) => r.textHash == _selectedRecord!.textHash)
            .firstOrNull;
      }
      nextSelected ??= visible.firstOrNull;

      if (nextSelected == null) {
        ++_contentCallId;
      }
      setState(() {
        _records = records;
        _hasLoadedRecords = true;
        _isLoadingList = false;
        _selectedRecord = nextSelected;
        if (nextSelected == null) {
          _selectedContent = null;
          _isLoadingContent = false;
          _contentError = null;
          _ambiguousVariants = const [];
        }
      });
      if (nextSelected != null) {
        _loadContentByHash(nextSelected);
      }
    } catch (e) {
      if (!mounted || callId != _listCallId) return;
      setState(() {
        _listError = formatBridgeError(e);
        _isLoadingList = false;
      });
    }
  }

  Future<void> _loadContentByHash(TextAssetRecord record) async {
    final callId = ++_contentCallId;
    setState(() {
      _selectedRecord = record;
      _isLoadingContent = true;
      _contentError = null;
      _ambiguousVariants = const [];
    });
    try {
      final full = await widget.musicService.getText(textHash: record.textHash);
      if (!mounted || callId != _contentCallId) return;
      setState(() {
        _selectedContent = full.content ?? '';
        _isLoadingContent = false;
      });
    } catch (e) {
      if (!mounted || callId != _contentCallId) return;
      setState(() {
        _contentError = formatBridgeError(e);
        _isLoadingContent = false;
      });
    }
  }

  /// Resolves the active role filter using loaded in-memory records when
  /// available to avoid guaranteed HTTP 404 or redundant HTTP 409 RPCs,
  /// falling back to [resolveEntityTextWithFallback] before records load.
  Future<void> _lookupFilteredRole(String role) async {
    if (_hasLoadedRecords) {
      final matches = _records.where((r) => r.role == role).toList();
      if (matches.isEmpty) {
        ++_contentCallId;
        setState(() {
          _selectedRecord = null;
          _selectedContent = null;
          _ambiguousVariants = const [];
          _contentError = null;
          _isLoadingContent = false;
        });
        return;
      }
      if (matches.length == 1) {
        final match = matches.first;
        if (_selectedRecord?.textHash == match.textHash &&
            _selectedContent != null &&
            _contentError == null &&
            !_isLoadingContent) {
          setState(() => _ambiguousVariants = const []);
          return;
        }
        await _loadContentByHash(match);
        return;
      }
      ++_contentCallId;
      setState(() {
        _selectedRecord = null;
        _selectedContent = null;
        _ambiguousVariants = matches;
        _contentError = null;
        _isLoadingContent = false;
      });
      return;
    }

    final callId = ++_contentCallId;
    setState(() {
      _isLoadingContent = true;
      _contentError = null;
      _ambiguousVariants = const [];
    });
    try {
      final outcome = await resolveEntityTextWithFallback(
        widget.musicService,
        entityId: widget.entityId,
        role: role,
      );
      if (!mounted || callId != _contentCallId) return;
      if (outcome.isAmbiguous) {
        setState(() {
          _selectedRecord = null;
          _selectedContent = null;
          _ambiguousVariants = outcome.ambiguousVariants;
          _isLoadingContent = false;
        });
      } else if (outcome.resolved != null) {
        setState(() {
          _selectedRecord = outcome.resolved;
          _selectedContent = outcome.resolved!.content ?? '';
          _isLoadingContent = false;
        });
      } else {
        setState(() {
          _isLoadingContent = false;
        });
      }
    } on LyraBridgeException catch (e) {
      if (!mounted || callId != _contentCallId) return;
      setState(() {
        _contentError = e.code == 404 ? null : formatBridgeError(e);
        _selectedRecord = null;
        _selectedContent = null;
        _isLoadingContent = false;
      });
    } catch (e) {
      if (!mounted || callId != _contentCallId) return;
      setState(() {
        _contentError = formatBridgeError(e);
        _isLoadingContent = false;
      });
    }
  }

  Future<void> _handleSave() async {
    if (_isSaving) return;
    setState(() {
      _saveError = null;
    });

    final priorRecords = List<TextAssetRecord>.from(_records);
    TextAssetRecord saved;
    if (_composeMode == _TextComposeMode.content) {
      final raw = _contentController.text;
      if (raw.trim().isEmpty) {
        setState(() => _saveError = 'Enter text content before saving.');
        return;
      }
      final disallowed = findDisallowedControlChars(raw);
      if (disallowed.isNotEmpty) {
        setState(() {
          _detectedControlChars = disallowed;
          _saveError =
              'Disallowed control characters detected (${disallowed.map((r) => 'U+${r.toRadixString(16).toUpperCase().padLeft(4, '0')}').join(', ')}). Clean or edit them explicitly before saving.';
        });
        return;
      }
      setState(() {
        _isSaving = true;
        _detectedControlChars = const [];
      });
      final lang = _languageController.text.trim();
      try {
        saved = await widget.musicService.saveText(
          entityId: widget.entityId,
          role: _composeRole,
          content: raw,
          format: _composeFormat,
          language: lang.isEmpty ? null : lang,
        );
      } catch (e) {
        if (mounted) {
          setState(() {
            _saveError = formatBridgeError(e);
            _isSaving = false;
          });
        }
        return;
      }
    } else {
      final hash = _textHashController.text.trim();
      if (hash.isEmpty) {
        setState(() => _saveError = 'Enter an existing text_hash to attach.');
        return;
      }
      setState(() => _isSaving = true);
      try {
        // Attach mode strictly omits format and language per Core XOR contract.
        saved = await widget.musicService.saveText(
          entityId: widget.entityId,
          role: _composeRole,
          textHash: hash,
        );
      } catch (e) {
        if (mounted) {
          setState(() {
            _saveError = formatBridgeError(e);
            _isSaving = false;
          });
        }
        return;
      }
    }

    if (!mounted) return;
    widget.onChanged?.call();

    final callId = ++_listCallId;
    List<TextAssetRecord> refreshed;
    String? reloadError;
    try {
      refreshed = await widget.musicService.getEntityTexts(widget.entityId);
    } catch (e) {
      refreshed = _records;
      reloadError = formatBridgeError(e);
    }
    if (!mounted) return;
    if (callId != _listCallId) {
      setState(() {
        _isSaving = false;
        _showComposer = false;
        _languageController.clear();
        _contentController.clear();
        _textHashController.clear();
        _saveError = null;
        _detectedControlChars = const [];
      });
      return;
    }

    final savedRole = saved.role ?? _composeRole;
    final savedLang = saved.language.trim();
    final sameSlotCount = saved.existingSameSlotCount ?? 0;
    final duplicates = sameSlotCount > 0
        ? refreshed
              .where(
                (r) =>
                    r.textHash != saved.textHash &&
                    (r.role ?? '') == savedRole &&
                    r.language.trim() == savedLang,
              )
              .toList()
        : const <TextAssetRecord>[];

    final priorCrossRole = _findCrossRoleMatch(
      priorRecords,
      saved.textHash,
      savedRole,
    );
    final crossRoleWarning = priorCrossRole != null
        ? 'Text ${_shortHash(saved.textHash)} was already linked as ${labelForEntityTextRole(priorCrossRole.role)} and is now assigned to ${labelForEntityTextRole(savedRole)}.'
        : null;
    final nextRoleFilter = _roleFilter != null && _roleFilter != savedRole
        ? savedRole
        : _roleFilter;

    setState(() {
      _records = refreshed;
      if (reloadError == null) {
        _hasLoadedRecords = true;
        _listError = null;
      } else {
        _listError = reloadError;
        _selectedRecord = saved;
      }
      _roleFilter = nextRoleFilter;
      _isSaving = false;
      _showComposer = false;
      _languageController.clear();
      _contentController.clear();
      _textHashController.clear();
      _saveError = null;
      _detectedControlChars = const [];
      _crossRoleWarning = crossRoleWarning;
      _duplicateSlotCandidates = duplicates;
      _selectedUnlinkHashes.clear();
    });
    if (reloadError == null) {
      _loadContentByHash(saved);
    }
  }

  Future<void> _handleUnlink(TextAssetRecord record) async {
    if (_isSaving ||
        _isConfirmingUnlink ||
        _unlinkingHashes.contains(record.textHash)) {
      return;
    }

    final scope = LyraDesignSystemScope.of(context);
    final shadTheme = ShadTheme.of(context);
    final tokens = scope.tokens;
    final confirmMaxWidth = (MediaQuery.sizeOf(context).width - 24.0).clamp(
      240.0,
      460.0,
    );

    _isConfirmingUnlink = true;
    bool? confirmed;
    try {
      confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: true,
        builder: (ctx) => ShadTheme(
          data: shadTheme,
          child: LyraDesignSystemScope(
            factory: scope.factory,
            tokens: scope.tokens,
            performance: scope.performance,
            themeModeNotifier: scope.themeModeNotifier,
            child: LyraDialog(
              key: const Key('entity_text_unlink_confirm_dialog'),
              constraints: BoxConstraints(maxWidth: confirmMaxWidth),
              title: Padding(
                padding: const EdgeInsets.only(right: 24.0),
                child: Text(
                  'Unlink Text Entry?',
                  style: LyraTypography.h4(tokens),
                ),
              ),
              description: Text(
                'Remove ${labelForEntityTextRole(record.role)} (${formatTextVariantLabel(record)}, ${_shortHash(record.textHash)}) from ${widget.entityName}?',
                style: LyraTypography.small(
                  tokens,
                ).copyWith(color: _mutedMetaColor(tokens)),
              ),
              actions: [
                _wrapDialogActions(ctx, [
                  LyraButton.outline(
                    key: const Key('entity_text_unlink_cancel_button'),
                    size: LyraButtonSize.sm,
                    onPressed: () => Navigator.of(ctx).pop(false),
                    child: const Text('Cancel'),
                  ),
                  LyraButton.destructive(
                    key: const Key('entity_text_unlink_confirm_button'),
                    size: LyraButtonSize.sm,
                    onPressed: () => Navigator.of(ctx).pop(true),
                    child: const Text('Unlink'),
                  ),
                ], dialogMaxWidth: confirmMaxWidth),
              ],
            ),
          ),
        ),
      );
    } finally {
      _isConfirmingUnlink = false;
    }

    if (confirmed != true || !mounted) return;
    if (_unlinkingHashes.contains(record.textHash)) return;

    setState(() => _unlinkingHashes.add(record.textHash));
    try {
      await widget.musicService.unlinkText(
        entityId: widget.entityId,
        textHash: record.textHash,
      );
      if (!mounted) return;
      widget.onChanged?.call();
      _duplicateSlotCandidates = _duplicateSlotCandidates
          .where((r) => r.textHash != record.textHash)
          .toList();
      _selectedUnlinkHashes.remove(record.textHash);
      _crossRoleWarning = null;
      await _loadRecords();
    } catch (e) {
      if (mounted) {
        setState(() {
          _contentError = formatBridgeError(e);
        });
      }
    } finally {
      if (mounted) {
        setState(() => _unlinkingHashes.remove(record.textHash));
      }
    }
  }

  Future<void> _handleUnlinkSelectedDuplicates() async {
    if (_isUnlinkingDuplicates || _selectedUnlinkHashes.isEmpty) return;
    final targets = List<String>.from(_selectedUnlinkHashes);
    final succeeded = <String>{};
    setState(() => _isUnlinkingDuplicates = true);
    try {
      for (final hash in targets) {
        await widget.musicService.unlinkText(
          entityId: widget.entityId,
          textHash: hash,
        );
        succeeded.add(hash);
      }
      if (!mounted) return;
      widget.onChanged?.call();
      setState(() {
        _duplicateSlotCandidates = _duplicateSlotCandidates
            .where((r) => !succeeded.contains(r.textHash))
            .toList();
        _selectedUnlinkHashes.removeAll(succeeded);
        _isUnlinkingDuplicates = false;
      });
      await _loadRecords(selectHash: _selectedRecord?.textHash);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (succeeded.isNotEmpty) {
          _duplicateSlotCandidates = _duplicateSlotCandidates
              .where((r) => !succeeded.contains(r.textHash))
              .toList();
          _selectedUnlinkHashes.removeAll(succeeded);
        }
        _contentError = formatBridgeError(e);
        _isUnlinkingDuplicates = false;
      });
      if (succeeded.isNotEmpty) {
        widget.onChanged?.call();
        await _loadRecords(selectHash: _selectedRecord?.textHash);
      }
    }
  }

  String _shortHash(String hash) {
    if (hash.length <= 14) return hash;
    return '${hash.substring(0, 8)}...${hash.substring(hash.length - 4)}';
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final visibleRecords = _roleFilter == null
        ? _records
        : _records.where((r) => r.role == _roleFilter).toList();

    return LayoutBuilder(
      builder: (context, outerConstraints) {
        final screen = MediaQuery.sizeOf(context);
        final availableW = outerConstraints.hasBoundedWidth
            ? outerConstraints.maxWidth
            : screen.width;
        final availableH = outerConstraints.hasBoundedHeight
            ? outerConstraints.maxHeight
            : screen.height;
        final maxW = (availableW - 24.0).clamp(240.0, 820.0);
        final maxH = (availableH - 24.0).clamp(240.0, 680.0);
        final bodyHeight = (maxH - 180.0).clamp(200.0, 480.0);

        return PopScope(
          canPop: !_isSaving,
          child: LyraDialog(
            key: const Key('entity_text_manager_sheet'),
            constraints: BoxConstraints(maxWidth: maxW, maxHeight: maxH),
            onClose: _isSaving ? () {} : null,
            title: Padding(
              padding: const EdgeInsets.only(right: 24.0),
              child: Row(
                children: [
                  Icon(LucideIcons.fileText, size: 18.0, color: tokens.primary),
                  const SizedBox(width: LyraSpacing.sm),
                  Expanded(
                    child: Text(
                      'Texts — ${widget.entityName}',
                      style: LyraTypography.h4(tokens),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            description: Text(
              '${widget.entityType.toUpperCase()} • ${_records.length} linked',
              style: LyraTypography.small(
                tokens,
              ).copyWith(color: _mutedMetaColor(tokens), fontSize: 11.0),
              overflow: TextOverflow.ellipsis,
            ),
            actions: [
              _wrapDialogActions(
                context,
                _showComposer
                    ? [
                        LyraButton.ghost(
                          key: const Key('entity_text_toggle_compose_button'),
                          size: LyraButtonSize.sm,
                          onPressed: _isSaving ? null : _closeComposer,
                          child: const Text('Cancel'),
                        ),
                        LyraButton.primary(
                          key: const Key('entity_text_save_button'),
                          size: LyraButtonSize.sm,
                          onPressed: _isSaving ? null : _handleSave,
                          child: Text(_isSaving ? 'Saving...' : 'Save Text'),
                        ),
                      ]
                    : [
                        LyraButton.outline(
                          key: const Key('entity_text_toggle_compose_button'),
                          size: LyraButtonSize.sm,
                          onPressed: _isSaving ? null : _openComposer,
                          child: const Text('Add Text'),
                        ),
                        LyraButton.outline(
                          size: LyraButtonSize.sm,
                          onPressed: _isSaving
                              ? null
                              : () => Navigator.of(context).pop(),
                          child: const Text('Close'),
                        ),
                      ],
                dialogMaxWidth: maxW,
              ),
            ],
            child: SizedBox(
              width: double.infinity,
              height: bodyHeight,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!_showComposer && _crossRoleWarning != null)
                    _buildCrossRoleWarningBanner(
                      tokens,
                      _crossRoleWarning!,
                      onDismiss: () => setState(() => _crossRoleWarning = null),
                    ),
                  if (_duplicateSlotCandidates.isNotEmpty)
                    _buildDuplicateSlotBanner(tokens),
                  if (_showComposer)
                    Expanded(child: _buildComposer(tokens))
                  else ...[
                    _buildRoleFilterStrip(tokens),
                    const SizedBox(height: LyraSpacing.sm),
                    Expanded(child: _buildSplitBrowser(tokens, visibleRecords)),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildCrossRoleWarningBanner(
    LyraThemeTokens tokens,
    String message, {
    VoidCallback? onDismiss,
  }) {
    return Container(
      key: const Key('entity_text_cross_role_warning'),
      margin: const EdgeInsets.only(bottom: LyraSpacing.sm),
      padding: const EdgeInsets.all(LyraSpacing.sm),
      decoration: BoxDecoration(
        color: tokens.warning.withValues(alpha: 0.14),
        borderRadius: LyraRadius.smRadius,
        border: Border.all(color: tokens.warning.withValues(alpha: 0.65)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1.0),
            child: Icon(
              LucideIcons.triangleAlert,
              size: 14.0,
              color: tokens.warning,
            ),
          ),
          const SizedBox(width: LyraSpacing.xs),
          Expanded(
            child: Text(
              message,
              style: LyraTypography.small(
                tokens,
              ).copyWith(color: tokens.text, fontSize: 11.5),
            ),
          ),
          if (onDismiss != null) ...[
            const SizedBox(width: LyraSpacing.xs),
            LyraButton.ghost(
              size: LyraButtonSize.sm,
              onPressed: onDismiss,
              child: const Text('Dismiss'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDuplicateSlotBanner(LyraThemeTokens tokens) {
    return Container(
      key: const Key('entity_text_duplicate_slot_banner'),
      margin: const EdgeInsets.only(bottom: LyraSpacing.sm),
      padding: const EdgeInsets.all(LyraSpacing.sm),
      decoration: BoxDecoration(
        color: tokens.secondary.withValues(alpha: 0.7),
        borderRadius: LyraRadius.smRadius,
        border: Border.all(color: tokens.primary.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Other text entries already exist for the same role and language. Select any older entries to unlink:',
            style: LyraTypography.small(
              tokens,
            ).copyWith(color: tokens.text, fontWeight: FontWeight.w500),
          ),
          const SizedBox(height: LyraSpacing.xs),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 110.0),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final item in _duplicateSlotCandidates)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2.0),
                      child: Row(
                        children: [
                          LyraCheckbox(
                            key: Key('duplicate_unlink_check_${item.textHash}'),
                            value: _selectedUnlinkHashes.contains(
                              item.textHash,
                            ),
                            onChanged: _isUnlinkingDuplicates
                                ? null
                                : (checked) => setState(() {
                                    if (checked == true) {
                                      _selectedUnlinkHashes.add(item.textHash);
                                    } else {
                                      _selectedUnlinkHashes.remove(
                                        item.textHash,
                                      );
                                    }
                                  }),
                          ),
                          const SizedBox(width: LyraSpacing.xs),
                          Expanded(
                            child: Text(
                              '${formatTextVariantLabel(item)} (${_shortHash(item.textHash)})',
                              style: LyraTypography.mono(
                                tokens,
                                fontSize: 11.0,
                              ).copyWith(color: _mutedMetaColor(tokens)),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: LyraSpacing.xs),
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: LyraSpacing.xs,
              runSpacing: LyraSpacing.xs,
              children: [
                LyraButton.ghost(
                  size: LyraButtonSize.sm,
                  onPressed: _isUnlinkingDuplicates
                      ? null
                      : () => setState(() {
                          _duplicateSlotCandidates = const [];
                          _selectedUnlinkHashes.clear();
                        }),
                  child: const Text('Keep All'),
                ),
                LyraButton.destructive(
                  key: const Key('entity_text_unlink_duplicates_button'),
                  size: LyraButtonSize.sm,
                  onPressed:
                      _isUnlinkingDuplicates || _selectedUnlinkHashes.isEmpty
                      ? null
                      : _handleUnlinkSelectedDuplicates,
                  child: Text(
                    _isUnlinkingDuplicates
                        ? 'Unlinking...'
                        : 'Unlink Selected (${_selectedUnlinkHashes.length})',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRoleFilterStrip(LyraThemeTokens tokens) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          _buildChip(
            key: const Key('entity_text_filter_all'),
            label: 'All (${_records.length})',
            selected: _roleFilter == null,
            tokens: tokens,
            onTap: _isSaving
                ? null
                : () {
                    ++_contentCallId;
                    setState(() {
                      _roleFilter = null;
                      _ambiguousVariants = const [];
                      _isLoadingContent = false;
                      _contentError = null;
                    });
                  },
          ),
          for (final role in kEntityTextRoles) ...[
            const SizedBox(width: 6.0),
            _buildChip(
              key: Key('entity_text_filter_${role.value}'),
              label: () {
                final count = _records
                    .where((r) => r.role == role.value)
                    .length;
                return count > 0 ? '${role.label} ($count)' : role.label;
              }(),
              selected: _roleFilter == role.value,
              tokens: tokens,
              onTap: _isSaving
                  ? null
                  : () {
                      setState(() => _roleFilter = role.value);
                      _lookupFilteredRole(role.value);
                    },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPreviewHeader(LyraThemeTokens tokens, TextAssetRecord record) {
    final metaParts = <String>[
      labelForEntityTextRole(record.role),
      if (record.format.trim().isNotEmpty) record.format.trim().toUpperCase(),
      if (record.language.trim().isNotEmpty) record.language.trim(),
    ];
    return Container(
      key: const Key('entity_text_preview_header'),
      padding: const EdgeInsets.only(bottom: LyraSpacing.xs),
      margin: const EdgeInsets.only(bottom: LyraSpacing.sm),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: tokens.border)),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: LyraSpacing.sm,
        runSpacing: LyraSpacing.xs,
        children: [
          Text(
            metaParts.join(' • '),
            style: LyraTypography.small(
              tokens,
            ).copyWith(color: tokens.text, fontWeight: FontWeight.w600),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  _shortHash(record.textHash),
                  style: LyraTypography.mono(
                    tokens,
                    fontSize: 11.0,
                  ).copyWith(color: _mutedMetaColor(tokens)),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 4.0),
              LyraCopyButton(
                key: const Key('entity_text_copy_hash_button'),
                text: record.textHash,
                tooltip: 'Copy text_hash',
                copiedTooltip: 'Copied text_hash',
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSplitBrowser(
    LyraThemeTokens tokens,
    List<TextAssetRecord> visibleRecords,
  ) {
    if (_isLoadingList) {
      return Center(child: LyraSpinner(size: 20.0, color: tokens.primary));
    }
    if (_listError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(LyraSpacing.sm),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _listError!,
                style: LyraTypography.small(
                  tokens,
                ).copyWith(color: tokens.destructive),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: LyraSpacing.sm),
              LyraButton.outline(
                size: LyraButtonSize.sm,
                onPressed: _loadRecords,
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }
    if (visibleRecords.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(LyraSpacing.sm),
          child: Text(
            _roleFilter == null
                ? 'No text entries attached yet.'
                : 'No ${labelForEntityTextRole(_roleFilter).toLowerCase()} entries attached.',
            style: LyraTypography.muted(
              tokens,
            ).copyWith(color: _mutedMetaColor(tokens)),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    final listPane = Container(
      decoration: BoxDecoration(
        color: tokens.secondary.withValues(alpha: 0.25),
        borderRadius: LyraRadius.mdRadius,
        border: Border.all(color: tokens.border),
      ),
      child: ListView.separated(
        padding: const EdgeInsets.all(LyraSpacing.xs),
        itemCount: visibleRecords.length,
        separatorBuilder: (_, _) => const SizedBox(height: 4.0),
        itemBuilder: (context, index) {
          final item = visibleRecords[index];
          final isSelected = _selectedRecord?.textHash == item.textHash;
          final isUnlinking = _unlinkingHashes.contains(item.textHash);
          return Container(
            decoration: BoxDecoration(
              color: isSelected ? tokens.secondary : null,
              borderRadius: LyraRadius.smRadius,
              border: isSelected
                  ? Border.all(color: tokens.primary.withValues(alpha: 0.5))
                  : null,
            ),
            child: Row(
              children: [
                Expanded(
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      key: Key('entity_text_item_${item.textHash}'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _loadContentByHash(item),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: LyraSpacing.xs,
                          vertical: 6.0,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              labelForEntityTextRole(item.role),
                              style: LyraTypography.small(tokens).copyWith(
                                color: tokens.text,
                                fontWeight: isSelected
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              '${item.format.toUpperCase()}${item.language.isNotEmpty ? ' • ${item.language}' : ''} • ${_shortHash(item.textHash)}',
                              style: LyraTypography.mono(
                                tokens,
                                fontSize: 10.5,
                              ).copyWith(color: _mutedMetaColor(tokens)),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                LyraTooltip(
                  message: isUnlinking ? 'Unlinking...' : 'Unlink text entry',
                  child: LyraButton.ghost(
                    key: Key('entity_text_unlink_${item.textHash}'),
                    size: LyraButtonSize.sm,
                    width: 26.0,
                    height: 26.0,
                    padding: EdgeInsets.zero,
                    onPressed: isUnlinking || _isSaving || _isUnlinkingDuplicates
                        ? null
                        : () => _handleUnlink(item),
                    child: Icon(
                      LucideIcons.unlink,
                      size: 12.5,
                      color: isUnlinking
                          ? tokens.text.withValues(alpha: 0.38)
                          : _mutedMetaColor(tokens),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );

    final selectedRecord = _selectedRecord;
    final previewBody = _isLoadingContent
        ? Center(child: LyraSpinner(size: 18.0, color: tokens.primary))
        : _ambiguousVariants.isNotEmpty
        ? SingleChildScrollView(
            child: Column(
              key: const Key('entity_text_ambiguous_picker'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Multiple variants match this role. Choose one to view:',
                  style: LyraTypography.small(
                    tokens,
                  ).copyWith(color: tokens.text, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: LyraSpacing.sm),
                for (final variant in _ambiguousVariants)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4.0),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: LyraButton.outline(
                        key: Key('ambiguous_variant_${variant.textHash}'),
                        size: LyraButtonSize.sm,
                        onPressed: () => _loadContentByHash(variant),
                        child: Text(
                          '${formatTextVariantLabel(variant)} — ${_shortHash(variant.textHash)}',
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          )
        : _contentError != null
        ? SingleChildScrollView(
            child: Text(
              _contentError!,
              style: LyraTypography.small(
                tokens,
              ).copyWith(color: tokens.destructive),
            ),
          )
        : SingleChildScrollView(
            child: SelectionArea(
              child: Text(
                _selectedContent ?? 'Select a text entry to inspect.',
                style: LyraTypography.mono(
                  tokens,
                  fontSize: 12.0,
                ).copyWith(color: tokens.text, height: 1.5),
              ),
            ),
          );

    final previewPane = Container(
      padding: const EdgeInsets.all(LyraSpacing.md),
      decoration: BoxDecoration(
        color: tokens.background,
        borderRadius: LyraRadius.mdRadius,
        border: Border.all(color: tokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (selectedRecord != null && _ambiguousVariants.isEmpty)
            _buildPreviewHeader(tokens, selectedRecord),
          Expanded(child: previewBody),
        ],
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 460.0) {
          return Column(
            key: const Key('entity_text_browser_stacked'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(flex: 2, child: listPane),
              const SizedBox(height: LyraSpacing.sm),
              Expanded(flex: 3, child: previewPane),
            ],
          );
        }
        return Row(
          key: const Key('entity_text_browser_split'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: 230.0, child: listPane),
            const SizedBox(width: LyraSpacing.sm),
            Expanded(child: previewPane),
          ],
        );
      },
    );
  }

  Widget _buildComposer(LyraThemeTokens tokens) {
    final pendingCrossRole = _composeMode == _TextComposeMode.attachHash
        ? _findCrossRoleMatch(_records, _textHashController.text, _composeRole)
        : null;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6.0,
            runSpacing: 6.0,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _buildChip(
                key: const Key('entity_text_mode_content'),
                label: 'Write Content',
                selected: _composeMode == _TextComposeMode.content,
                tokens: tokens,
                onTap: _isSaving
                    ? null
                    : () => setState(() {
                        _composeMode = _TextComposeMode.content;
                        _saveError = null;
                      }),
              ),
              _buildChip(
                key: const Key('entity_text_mode_hash'),
                label: 'Attach Existing text_hash',
                selected: _composeMode == _TextComposeMode.attachHash,
                tokens: tokens,
                onTap: _isSaving
                    ? null
                    : () => setState(() {
                        _composeMode = _TextComposeMode.attachHash;
                        _saveError = null;
                        _detectedControlChars = const [];
                      }),
              ),
            ],
          ),
          const SizedBox(height: LyraSpacing.sm),
          Text(
            'Role',
            style: LyraTypography.small(
              tokens,
            ).copyWith(color: _mutedMetaColor(tokens), fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4.0),
          Wrap(
            spacing: 6.0,
            runSpacing: 6.0,
            children: [
              for (final role in kEntityTextRoles)
                _buildChip(
                  key: Key('entity_text_role_${role.value}'),
                  label: role.label,
                  selected: _composeRole == role.value,
                  tokens: tokens,
                  onTap: _isSaving
                      ? null
                      : () => setState(() => _composeRole = role.value),
                ),
            ],
          ),
          const SizedBox(height: LyraSpacing.sm),
          if (_composeMode == _TextComposeMode.content) ...[
            Wrap(
              spacing: 6.0,
              runSpacing: 6.0,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 2.0),
                  child: Text(
                    'Format',
                    style: LyraTypography.small(tokens).copyWith(
                      color: _mutedMetaColor(tokens),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                for (final fmt in kEntityTextFormats)
                  _buildChip(
                    key: Key('entity_text_format_$fmt'),
                    label: fmt.toUpperCase(),
                    selected: _composeFormat == fmt,
                    tokens: tokens,
                    onTap: _isSaving
                        ? null
                        : () => setState(() => _composeFormat = fmt),
                  ),
                SizedBox(
                  width: 160.0,
                  child: LyraInput(
                    key: const Key('entity_text_language_input'),
                    controller: _languageController,
                    placeholder: 'Language (e.g. en, ja)',
                    enabled: !_isSaving,
                  ),
                ),
              ],
            ),
            const SizedBox(height: LyraSpacing.sm),
            ShadTextarea(
              key: const Key('entity_text_content_input'),
              controller: _contentController,
              enabled: !_isSaving,
              minHeight: 160.0,
              maxHeight: 280.0,
              resizable: false,
              placeholder: Text(
                'Paste lyrics, liner notes, credits, or commentary...',
                style: LyraTypography.small(
                  tokens,
                ).copyWith(color: _mutedMetaColor(tokens)),
              ),
              style: LyraTypography.mono(
                tokens,
                fontSize: 12.0,
              ).copyWith(color: tokens.text, height: 1.5),
              decoration: ShadDecoration(
                color: tokens.background,
                border: ShadBorder.all(
                  color: tokens.controlBorder,
                  width: 1.0,
                  radius: LyraRadius.smRadius,
                ),
                focusedBorder: ShadBorder.all(
                  color: tokens.primary,
                  width: 1.0,
                  radius: LyraRadius.smRadius,
                ),
              ),
              onChanged: (value) {
                if (_detectedControlChars.isNotEmpty) {
                  setState(() {
                    _detectedControlChars = findDisallowedControlChars(value);
                    if (_detectedControlChars.isEmpty) _saveError = null;
                  });
                }
              },
            ),
          ] else ...[
            Text(
              'Existing Text Hash',
              style: LyraTypography.small(tokens).copyWith(
                color: _mutedMetaColor(tokens),
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4.0),
            LyraInput(
              key: const Key('entity_text_hash_input'),
              controller: _textHashController,
              placeholder: 'SHA-256 text_hash (format and language inherited)',
              enabled: !_isSaving,
              onChanged: (_) => setState(() {}),
            ),
            if (pendingCrossRole != null) ...[
              const SizedBox(height: LyraSpacing.sm),
              _buildCrossRoleWarningBanner(
                tokens,
                'This text_hash is already linked to this entity as ${labelForEntityTextRole(pendingCrossRole.role)}. Saving will reassign its role to ${labelForEntityTextRole(_composeRole)}.',
              ),
            ],
          ],
          if (_saveError != null) ...[
            const SizedBox(height: LyraSpacing.sm),
            Text(
              _saveError!,
              style: LyraTypography.small(
                tokens,
              ).copyWith(color: tokens.destructive, fontSize: 11.5),
            ),
          ],
          if (_detectedControlChars.isNotEmpty) ...[
            const SizedBox(height: LyraSpacing.xs),
            LyraButton.outline(
              key: const Key('entity_text_clean_ctrl_button'),
              size: LyraButtonSize.sm,
              onPressed: _isSaving
                  ? null
                  : () {
                      _contentController.text = stripDisallowedControlChars(
                        _contentController.text,
                      );
                      setState(() {
                        _detectedControlChars = const [];
                        _saveError = null;
                      });
                    },
              child: const Text('Remove Control Characters'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildChip({
    Key? key,
    required String label,
    required bool selected,
    required LyraThemeTokens tokens,
    required VoidCallback? onTap,
  }) {
    final enabled = onTap != null;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: GestureDetector(
        key: key,
        onTap: onTap,
        child: Opacity(
          opacity: enabled ? 1.0 : 0.5,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 4.0),
            decoration: BoxDecoration(
              color: selected
                  ? tokens.primary
                  : tokens.secondary.withValues(alpha: 0.5),
              borderRadius: LyraRadius.smRadius,
              border: Border.all(
                color: selected ? tokens.primary : tokens.border,
              ),
            ),
            child: Text(
              label,
              style: LyraTypography.small(tokens).copyWith(
                fontSize: 11.5,
                color: selected ? tokens.primaryForeground : tokens.text,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
