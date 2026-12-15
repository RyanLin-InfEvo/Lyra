// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../../design_system/tokens/lyra_tokens.dart';
import '../services/preferences_service.dart';

class NotificationPlacementGrid extends StatelessWidget {
  final NotificationPosition selectedPosition;
  final ValueChanged<NotificationPosition> onSelect;
  final LyraThemeTokens tokens;

  const NotificationPlacementGrid({
    super.key,
    required this.selectedPosition,
    required this.onSelect,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 140.0,
      height: 90.0,
      padding: const EdgeInsets.all(4.0),
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: BorderRadius.circular(6.0),
        border: Border.all(color: tokens.border, width: 1.0),
      ),
      child: Column(
        children: [
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: _buildQuadrantButton(
                    NotificationPosition.topLeft,
                    'TL',
                    Alignment.topLeft,
                  ),
                ),
                const SizedBox(width: 4.0),
                Expanded(
                  child: _buildQuadrantButton(
                    NotificationPosition.topRight,
                    'TR',
                    Alignment.topRight,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4.0),
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: _buildQuadrantButton(
                    NotificationPosition.bottomLeft,
                    'BL',
                    Alignment.bottomLeft,
                  ),
                ),
                const SizedBox(width: 4.0),
                Expanded(
                  child: _buildQuadrantButton(
                    NotificationPosition.bottomRight,
                    'BR',
                    Alignment.bottomRight,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuadrantButton(
    NotificationPosition pos,
    String label,
    Alignment pillAlign,
  ) {
    final isSelected = selectedPosition == pos;

    return ShadTooltip(
      builder: (context) => Text(pos.label),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          key: Key('placement_quadrant_${pos.name}'),
          behavior: HitTestBehavior.opaque,
          onTap: () => onSelect(pos),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.all(4.0),
            decoration: BoxDecoration(
              color: isSelected
                  ? tokens.primary.withValues(alpha: 0.15)
                  : tokens.secondary.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(4.0),
              border: Border.all(
                color: isSelected
                    ? tokens.primary
                    : tokens.border.withValues(alpha: 0.5),
                width: isSelected ? 1.5 : 1.0,
              ),
            ),
            child: Stack(
              children: [
                Align(
                  alignment: pillAlign,
                  child: Container(
                    width: 14.0,
                    height: 6.0,
                    decoration: BoxDecoration(
                      color: isSelected
                          ? tokens.primary
                          : tokens.textMuted.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(2.0),
                    ),
                  ),
                ),
                Center(
                  child: Text(
                    label,
                    style: LyraTypography.mono(tokens, fontSize: 10.0).copyWith(
                      fontWeight: isSelected
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: isSelected ? tokens.primary : tokens.textMuted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
