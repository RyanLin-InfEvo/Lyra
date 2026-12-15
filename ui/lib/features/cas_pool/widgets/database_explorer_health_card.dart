// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart' show Tooltip;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../design_system/contracts/lyra_contracts.dart';
import '../../../design_system/tokens/lyra_tokens.dart';
import '../../../design_system/widgets/lyra_badge.dart';
import '../../../design_system/widgets/lyra_button.dart';
import '../../../design_system/widgets/lyra_card.dart';
import '../../../design_system/widgets/lyra_dialog.dart';
import '../../../design_system/widgets/lyra_spinner.dart';
import '../controllers/database_explorer_controller.dart';
import '../models/database_stats.dart';
import 'database_explorer_data_widgets.dart';

/// Compact SQLite database health status panel showing path bar, key metrics
/// with maintenance actions, and an in-place operation status banner.
class DatabaseHealthCard extends StatelessWidget {
  final LyraThemeTokens tokens;
  final DatabaseStats stats;
  final DatabaseExplorerController controller;
  final VoidCallback onRequestVacuum;

  const DatabaseHealthCard({
    super.key,
    required this.tokens,
    required this.stats,
    required this.controller,
    required this.onRequestVacuum,
  });

  @override
  Widget build(BuildContext context) {
    final isBusy = controller.isBusy;

    return LyraCard(
      padding: const EdgeInsets.all(LyraSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(LucideIcons.activity, size: 18.0, color: tokens.textMuted),
              const SizedBox(width: LyraSpacing.sm),
              Flexible(
                child: Text(
                  'Database Health Status',
                  style: LyraTypography.h4(
                    tokens,
                  ).copyWith(fontWeight: FontWeight.w600),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: LyraSpacing.md),

          // Monospace Database Path Bar with Copy Button
          DatabasePathBar(path: stats.databasePath, tokens: tokens),
          const SizedBox(height: LyraSpacing.lg),

          // 4-Tile Metrics Grid with Inline Action Buttons
          LayoutBuilder(
            builder: (context, constraints) {
              const minTileWidth = 260.0;
              final colCount = (constraints.maxWidth / minTileWidth)
                  .floor()
                  .clamp(1, 4);
              final itemWidth =
                  (constraints.maxWidth - (colCount - 1) * LyraSpacing.md) /
                  colCount;

              return Wrap(
                spacing: LyraSpacing.md,
                runSpacing: LyraSpacing.md,
                children: [
                  // 1. Database Size
                  SizedBox(
                    width: itemWidth,
                    child: _buildMetricTileWithAction(
                      tokens: tokens,
                      label: 'Database Size',
                      value: stats.formattedDatabaseSize,
                    ),
                  ),

                  // 2. WAL Journal
                  SizedBox(
                    width: itemWidth,
                    child: _buildMetricTileWithAction(
                      tokens: tokens,
                      label: 'WAL Journal',
                      value:
                          '${stats.formattedWalSize} (${stats.formattedWalPages})',
                      action: LyraButton.outline(
                        key: const Key('checkpoint_wal_button'),
                        size: LyraButtonSize.sm,
                        padding: const EdgeInsets.symmetric(horizontal: 8.0),
                        onPressed: isBusy
                            ? null
                            : () => controller.checkpointWal(),
                        child: const Text(
                          'Checkpoint WAL',
                          style: TextStyle(fontSize: 12.0),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),

                  // 3. Reclaimable Space
                  SizedBox(
                    width: itemWidth,
                    child: _buildMetricTileWithAction(
                      tokens: tokens,
                      label: 'Reclaimable Space',
                      value: '${stats.formattedReclaimableSize} (Freelist)',
                      action: LyraButton.outline(
                        key: const Key('vacuum_database_button'),
                        size: LyraButtonSize.sm,
                        padding: const EdgeInsets.symmetric(horizontal: 8.0),
                        onPressed: isBusy ? null : onRequestVacuum,
                        child: const Text(
                          'Vacuum Database',
                          style: TextStyle(fontSize: 12.0),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),

                  // 4. Integrity Status
                  SizedBox(
                    width: itemWidth,
                    child: _buildMetricTileWithAction(
                      tokens: tokens,
                      label: 'Integrity Status',
                      value: stats.integrityStatus == 'OK'
                          ? 'Healthy (OK)'
                          : stats.integrityStatus,
                      action: LyraButton.outline(
                        key: const Key('verify_integrity_button'),
                        size: LyraButtonSize.sm,
                        padding: const EdgeInsets.symmetric(horizontal: 8.0),
                        onPressed: isBusy
                            ? null
                            : () => controller.verifyIntegrity(),
                        child: const Text(
                          'Verify Integrity',
                          style: TextStyle(fontSize: 12.0),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: LyraSpacing.md),

          // In-place result display for operations without layout shift
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeInOutCubic,
            constraints: const BoxConstraints(minHeight: 28.0),
            alignment: Alignment.centerLeft,
            child: _buildOperationStatus(tokens, controller),
          ),
        ],
      ),
    );
  }

  Widget _buildMetricTileWithAction({
    required LyraThemeTokens tokens,
    required String label,
    required String value,
    Widget? action,
  }) {
    return Container(
      constraints: const BoxConstraints(minHeight: 56.0),
      padding: const EdgeInsets.symmetric(
        horizontal: LyraSpacing.md,
        vertical: LyraSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: tokens.secondary.withValues(alpha: 0.35),
        borderRadius: LyraRadius.smRadius,
        border: Border.all(
          color: tokens.border.withValues(alpha: 0.5),
          width: 1.0,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: LyraTypography.small(
                    tokens,
                  ).copyWith(color: tokens.textMuted, fontSize: 12.0),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2.0),
                Tooltip(
                  message: value,
                  waitDuration: const Duration(milliseconds: 500),
                  child: Text(
                    value,
                    style: LyraTypography.p(
                      tokens,
                    ).copyWith(fontWeight: FontWeight.w600, color: tokens.text),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          if (action != null) ...[
            const SizedBox(width: LyraSpacing.sm),
            action,
          ],
        ],
      ),
    );
  }

  Widget _buildOperationStatus(
    LyraThemeTokens tokens,
    DatabaseExplorerController controller,
  ) {
    if (controller.isCheckpointing) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          LyraSpinner(size: 14.0, color: tokens.textMuted),
          const SizedBox(width: LyraSpacing.sm),
          Text(
            'Checkpointing WAL frames...',
            style: LyraTypography.muted(tokens),
          ),
        ],
      );
    }

    if (controller.isVacuuming) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          LyraSpinner(size: 14.0, color: tokens.textMuted),
          const SizedBox(width: LyraSpacing.sm),
          Text(
            'Vacuuming database and defragmenting pages...',
            style: LyraTypography.muted(tokens),
          ),
        ],
      );
    }

    if (controller.isVerifyingIntegrity) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          LyraSpinner(size: 14.0, color: tokens.textMuted),
          const SizedBox(width: LyraSpacing.sm),
          Text(
            'Verifying database integrity...',
            style: LyraTypography.muted(tokens),
          ),
        ],
      );
    }

    if (controller.lastActionMessage != null) {
      final isError = controller.lastActionIsError;

      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (controller.lastIntegrityStatus != null && isError) ...[
            Flexible(
              child: LyraBadge.destructive(
                child: const Text(
                  'Check Failed',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            const SizedBox(width: LyraSpacing.sm),
          ],
          Flexible(
            child: Text(
              controller.lastActionMessage!,
              overflow: TextOverflow.ellipsis,
              maxLines: 2,
              style: isError
                  ? LyraTypography.small(
                      tokens,
                    ).copyWith(color: tokens.destructive)
                  : LyraTypography.muted(tokens),
            ),
          ),
        ],
      );
    }

    return const SizedBox.shrink();
  }
}

/// Modal confirmation dialog shown before running SQLite VACUUM.
class DatabaseVacuumDialog extends StatelessWidget {
  final LyraThemeTokens tokens;
  final DatabaseExplorerController controller;
  final VoidCallback onDismiss;

  const DatabaseVacuumDialog({
    super.key,
    required this.tokens,
    required this.controller,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    return BlockSemantics(
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): onDismiss},
        child: Focus(
          autofocus: true,
          child: Container(
            color: const Color(0x80000000),
            alignment: Alignment.center,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440.0),
              child: LyraDialog(
                onClose: onDismiss,
                title: Text(
                  'Vacuum Database',
                  style: LyraTypography.h3(tokens),
                ),
                description: Text(
                  'Are you sure you want to vacuum the database? '
                  'This rebuilds the database file, defragmenting allocated pages '
                  'and reclaiming unused disk space. This operation may take several seconds.',
                  style: LyraTypography.muted(tokens),
                ),
                actions: [
                  LyraButton.ghost(
                    size: LyraButtonSize.sm,
                    onPressed: onDismiss,
                    child: const Text('Cancel'),
                  ),
                  LyraButton.destructive(
                    size: LyraButtonSize.sm,
                    onPressed: () async {
                      onDismiss();
                      await controller.vacuumDatabase();
                    },
                    child: const Text('Confirm Vacuum'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
