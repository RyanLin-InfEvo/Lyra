// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_input.dart';
import '../inspector/audio_asset_list_section.dart' show kLyraSourceTypePresets;

/// Collapsed-by-default progressive disclosure panel inside [ImportAudioModal]
/// for attaching optional `source_type` and provenance `note` metadata on import.
class ImportSourceSection extends StatefulWidget {
  final TextEditingController sourceTypeController;
  final TextEditingController noteController;
  final bool enabled;

  const ImportSourceSection({
    super.key,
    required this.sourceTypeController,
    required this.noteController,
    this.enabled = true,
  });

  @override
  State<ImportSourceSection> createState() => _ImportSourceSectionState();
}

class _ImportSourceSectionState extends State<ImportSourceSection> {
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    widget.sourceTypeController.addListener(_handleControllerChanged);
    widget.noteController.addListener(_handleControllerChanged);
  }

  @override
  void didUpdateWidget(covariant ImportSourceSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sourceTypeController != widget.sourceTypeController) {
      oldWidget.sourceTypeController.removeListener(_handleControllerChanged);
      widget.sourceTypeController.addListener(_handleControllerChanged);
    }
    if (oldWidget.noteController != widget.noteController) {
      oldWidget.noteController.removeListener(_handleControllerChanged);
      widget.noteController.addListener(_handleControllerChanged);
    }
  }

  @override
  void dispose() {
    widget.sourceTypeController.removeListener(_handleControllerChanged);
    widget.noteController.removeListener(_handleControllerChanged);
    super.dispose();
  }

  void _handleControllerChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final hasValue =
        widget.sourceTypeController.text.trim().isNotEmpty ||
        widget.noteController.text.trim().isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            key: const Key('import_source_disclosure_toggle'),
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4.0),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _expanded
                        ? LucideIcons.chevronDown
                        : LucideIcons.chevronRight,
                    size: 13.0,
                    color: tokens.textMuted,
                  ),
                  const SizedBox(width: 4.0),
                  Flexible(
                    child: Text(
                      hasValue
                          ? 'Source Provenance (set)'
                          : 'Source Provenance (optional)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: LyraTypography.small(tokens).copyWith(
                        color: hasValue ? tokens.text : tokens.textMuted,
                        fontWeight: FontWeight.w500,
                        fontSize: 12.0,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_expanded)
          Container(
            margin: const EdgeInsets.only(top: LyraSpacing.xs),
            padding: const EdgeInsets.all(LyraSpacing.sm),
            decoration: BoxDecoration(
              color: tokens.secondary.withValues(alpha: 0.35),
              borderRadius: LyraRadius.smRadius,
              border: Border.all(color: tokens.border, width: 1.0),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 4.0,
                  runSpacing: 4.0,
                  children: [
                    for (final preset in kLyraSourceTypePresets)
                      _PresetChip(
                        key: Key('import_source_preset_${preset.value}'),
                        label: preset.label,
                        selected:
                            widget.sourceTypeController.text.trim() ==
                            preset.value,
                        enabled: widget.enabled,
                        tokens: tokens,
                        onTap: () {
                          widget.sourceTypeController.text =
                              widget.sourceTypeController.text.trim() ==
                                  preset.value
                              ? ''
                              : preset.value;
                        },
                      ),
                  ],
                ),
                const SizedBox(height: LyraSpacing.xs),
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: LyraInput(
                        key: const Key('import_source_type_input'),
                        controller: widget.sourceTypeController,
                        placeholder: 'Source type (e.g. cd_rip)',
                        enabled: widget.enabled,
                      ),
                    ),
                    const SizedBox(width: LyraSpacing.xs),
                    Expanded(
                      flex: 3,
                      child: LyraInput(
                        key: const Key('import_source_note_input'),
                        controller: widget.noteController,
                        placeholder: 'Provenance note (drive, log, edition)',
                        enabled: widget.enabled,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: LyraSpacing.xs),
                Text(
                  'Applies to all newly imported files in this batch; skipped for files already in the CAS pool.',
                  key: const Key('import_source_batch_helper_note'),
                  style: LyraTypography.small(tokens).copyWith(
                    color: tokens.textMuted,
                    fontSize: 11.0,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _PresetChip extends StatelessWidget {
  final String label;
  final bool selected;
  final bool enabled;
  final LyraThemeTokens tokens;
  final VoidCallback onTap;

  const _PresetChip({
    super.key,
    required this.label,
    required this.selected,
    required this.enabled,
    required this.tokens,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: GestureDetector(
        onTap: enabled ? onTap : null,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 2.0),
          decoration: BoxDecoration(
            color: selected
                ? tokens.primary.withValues(alpha: 0.2)
                : tokens.card,
            borderRadius: LyraRadius.smRadius,
            border: Border.all(
              color: selected ? tokens.primary : tokens.border,
            ),
          ),
          child: Text(
            label,
            style: LyraTypography.small(tokens).copyWith(
              fontSize: 10.5,
              color: selected ? tokens.primary : tokens.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}
