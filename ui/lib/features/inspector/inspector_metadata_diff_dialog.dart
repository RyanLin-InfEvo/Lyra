// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../design_system/contracts/lyra_contracts.dart';
import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_button.dart';
import '../../design_system/widgets/lyra_dialog.dart';
import '../../design_system/widgets/lyra_spinner.dart';

Widget wrapInspectorDialogActions(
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

class InspectorFieldDiff {
  final String label;
  final String? oldValue;
  final String? newValue;

  const InspectorFieldDiff({
    required this.label,
    required this.oldValue,
    required this.newValue,
  });

  bool get isChanged {
    final oldNorm = (oldValue?.trim().isEmpty ?? true)
        ? null
        : oldValue!.trim();
    final newNorm = (newValue?.trim().isEmpty ?? true)
        ? null
        : newValue!.trim();
    return oldNorm != newNorm;
  }
}

class InspectorMetadataDiffDialog extends StatefulWidget {
  final List<InspectorFieldDiff> diffs;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;
  final String title;
  final String? description;
  final String confirmLabel;
  final String? warningBanner;

  const InspectorMetadataDiffDialog({
    super.key,
    required this.diffs,
    required this.onConfirm,
    required this.onCancel,
    this.title = 'Confirm Metadata Changes',
    this.description,
    this.confirmLabel = 'Confirm & Save',
    this.warningBanner,
  });

  @override
  State<InspectorMetadataDiffDialog> createState() =>
      _InspectorMetadataDiffDialogState();
}

class _InspectorMetadataDiffDialogState
    extends State<InspectorMetadataDiffDialog> {
  bool _popped = false;

  void _handleConfirm() {
    if (_popped) return;
    setState(() {
      _popped = true;
    });
    widget.onConfirm();
  }

  void _handleCancel() {
    if (_popped) return;
    setState(() {
      _popped = true;
    });
    widget.onCancel();
  }

  @override
  Widget build(BuildContext context) {
    const dialogMaxWidth = 540.0;
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final warningText = widget.warningBanner?.trim();

    return Center(
      key: const Key('metadata_diff_dialog'),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: dialogMaxWidth),
        child: LyraDialog(
          constraints: const BoxConstraints(maxWidth: dialogMaxWidth),
          onClose: _handleCancel,
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(LyraSpacing.xs),
                decoration: BoxDecoration(
                  color: tokens.secondary,
                  borderRadius: LyraRadius.smRadius,
                ),
                child: Icon(
                  LucideIcons.gitCompare,
                  size: 18.0,
                  color: tokens.primary,
                ),
              ),
              const SizedBox(width: LyraSpacing.sm),
              Expanded(
                child: Text(widget.title, style: LyraTypography.h3(tokens)),
              ),
            ],
          ),
          description: Text(
            widget.description ??
                (widget.diffs.isEmpty
                    ? 'No fields have been modified.'
                    : 'Review the ${widget.diffs.length} modified ${widget.diffs.length == 1 ? "field" : "fields"} before applying changes to the database.'),
            style: LyraTypography.muted(tokens),
          ),
          actions: [
            wrapInspectorDialogActions(context, [
              LyraButton.outline(
                key: const Key('diff_dialog_cancel_button'),
                size: LyraButtonSize.sm,
                onPressed: _popped ? null : _handleCancel,
                child: const Text('Cancel'),
              ),
              LyraButton.primary(
                key: const Key('diff_dialog_confirm_button'),
                size: LyraButtonSize.sm,
                onPressed: _popped ? null : _handleConfirm,
                leading: _popped ? LyraSpinner(size: 14.0) : null,
                child: Text(widget.confirmLabel),
              ),
            ], dialogMaxWidth: dialogMaxWidth),
          ],
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (warningText != null && warningText.isNotEmpty) ...[
                Container(
                  key: const Key('diff_dialog_warning_banner'),
                  padding: const EdgeInsets.all(LyraSpacing.sm),
                  decoration: BoxDecoration(
                    color: tokens.warning.withValues(alpha: 0.12),
                    borderRadius: LyraRadius.smRadius,
                    border: Border.all(
                      color: tokens.warning.withValues(alpha: 0.45),
                      width: 1.0,
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1.0),
                        child: Icon(
                          LucideIcons.alertCircle,
                          size: 15.0,
                          color: tokens.warning,
                        ),
                      ),
                      const SizedBox(width: LyraSpacing.xs),
                      Expanded(
                        child: Text(
                          warningText,
                          style: LyraTypography.small(tokens).copyWith(
                            color: tokens.text,
                            fontSize: 12.0,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: LyraSpacing.sm),
              ],
              if (widget.diffs.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: LyraSpacing.lg),
                  child: Center(
                    child: Text(
                      'No changes detected.',
                      style: LyraTypography.muted(tokens),
                    ),
                  ),
                )
              else ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: LyraSpacing.sm,
                    vertical: LyraSpacing.xs,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.secondary.withValues(alpha: 0.5),
                    borderRadius: LyraRadius.smRadius,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'ORIGINAL (BEFORE)',
                          style: LyraTypography.small(tokens).copyWith(
                            fontWeight: FontWeight.bold,
                            color: tokens.textMuted,
                            fontSize: 11.0,
                          ),
                        ),
                      ),
                      const SizedBox(width: LyraSpacing.md),
                      Expanded(
                        child: Text(
                          'MODIFIED (AFTER)',
                          style: LyraTypography.small(tokens).copyWith(
                            fontWeight: FontWeight.bold,
                            color: tokens.textMuted,
                            fontSize: 11.0,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: LyraSpacing.sm),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 280.0),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: widget.diffs.map((diff) {
                        return Padding(
                          padding: const EdgeInsets.only(
                            bottom: LyraSpacing.sm,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                diff.label.toUpperCase(),
                                style: LyraTypography.small(tokens).copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: tokens.textMuted,
                                  fontSize: 10.0,
                                ),
                              ),
                              const SizedBox(height: 3.0),
                              Row(
                                children: [
                                  Expanded(
                                    child: _buildBeforeCell(diff, tokens),
                                  ),
                                  const SizedBox(width: LyraSpacing.md),
                                  Expanded(
                                    child: _buildAfterCell(diff, tokens),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBeforeCell(InspectorFieldDiff diff, LyraThemeTokens tokens) {
    final oldText = diff.oldValue?.trim();
    final isEmpty = oldText == null || oldText.isEmpty;

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: LyraSpacing.sm,
        vertical: LyraSpacing.xs + 2.0,
      ),
      decoration: BoxDecoration(
        color: tokens.destructive.withValues(alpha: 0.08),
        borderRadius: LyraRadius.smRadius,
        border: Border.all(
          color: tokens.destructive.withValues(alpha: 0.25),
          width: 1.0,
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 4.0, vertical: 1.0),
            decoration: BoxDecoration(
              color: tokens.destructive.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(3.0),
            ),
            child: Text(
              '-',
              style: TextStyle(
                color: tokens.destructive,
                fontWeight: FontWeight.bold,
                fontSize: 12.0,
              ),
            ),
          ),
          const SizedBox(width: LyraSpacing.xs),
          Expanded(
            child: Text(
              isEmpty ? 'None' : oldText,
              style: LyraTypography.small(tokens).copyWith(
                color: isEmpty ? tokens.textMuted : tokens.destructive,
                fontStyle: isEmpty ? FontStyle.italic : FontStyle.normal,
                decoration: isEmpty ? null : TextDecoration.lineThrough,
                decorationColor: tokens.destructive.withValues(alpha: 0.6),
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAfterCell(InspectorFieldDiff diff, LyraThemeTokens tokens) {
    final newText = diff.newValue?.trim();
    final isCleared = newText == null || newText.isEmpty;
    final emeraldColor = tokens.success;

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: LyraSpacing.sm,
        vertical: LyraSpacing.xs + 2.0,
      ),
      decoration: BoxDecoration(
        color: isCleared
            ? tokens.destructive.withValues(alpha: 0.08)
            : emeraldColor.withValues(alpha: 0.08),
        borderRadius: LyraRadius.smRadius,
        border: Border.all(
          color: isCleared
              ? tokens.destructive.withValues(alpha: 0.25)
              : emeraldColor.withValues(alpha: 0.35),
          width: 1.0,
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 4.0, vertical: 1.0),
            decoration: BoxDecoration(
              color: isCleared
                  ? tokens.destructive.withValues(alpha: 0.15)
                  : emeraldColor.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(3.0),
            ),
            child: Text(
              isCleared ? '×' : '+',
              style: TextStyle(
                color: isCleared ? tokens.destructive : emeraldColor,
                fontWeight: FontWeight.bold,
                fontSize: 12.0,
              ),
            ),
          ),
          const SizedBox(width: LyraSpacing.xs),
          Expanded(
            child: Text(
              isCleared ? 'Cleared' : newText,
              style: LyraTypography.small(tokens).copyWith(
                color: isCleared ? tokens.destructive : emeraldColor,
                fontStyle: isCleared ? FontStyle.italic : FontStyle.normal,
                fontWeight: isCleared ? FontWeight.normal : FontWeight.w600,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}
