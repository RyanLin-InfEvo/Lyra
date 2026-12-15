// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../../design_system/tokens/lyra_tokens.dart';
import '../../../design_system/widgets/lyra_card.dart';
import 'settings_common_widgets.dart';

class SettingsShortcutsSection extends StatelessWidget {
  final LyraThemeTokens tokens;

  const SettingsShortcutsSection({super.key, required this.tokens});

  @override
  Widget build(BuildContext context) {
    return LyraCard(
      padding: const EdgeInsets.all(LyraSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(LucideIcons.keyboard, size: 20.0, color: tokens.primary),
              const SizedBox(width: LyraSpacing.sm),
              Text('Keyboard Shortcuts', style: LyraTypography.h3(tokens)),
            ],
          ),
          const SizedBox(height: LyraSpacing.lg),

          _buildShortcutCategory(
            title: 'Playback & Queue',
            tokens: tokens,
            items: const [
              ('Space', 'Play / Pause playback'),
              ('Enter / Return', 'Play selected track'),
            ],
          ),

          const SizedBox(height: LyraSpacing.lg),

          _buildShortcutCategory(
            title: 'Selection & List',
            tokens: tokens,
            items: const [
              ('Cmd / Ctrl + A', 'Select all tracks in current view'),
              ('Shift + Click', 'Range select contiguous tracks'),
              (
                'Cmd / Ctrl + Click',
                'Add or toggle individual track selection',
              ),
              ('Esc', 'Dismiss open context menu / Clear selection'),
            ],
          ),

          const SizedBox(height: LyraSpacing.lg),

          _buildShortcutCategory(
            title: 'Navigation & Panels',
            tokens: tokens,
            items: const [
              ('Cmd / Ctrl + F', 'Focus search input'),
              ('Cmd / Ctrl + I', 'Toggle Audio Inspector drawer'),
              ('Cmd / Ctrl + ,', 'Open Preferences / Settings'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildShortcutCategory({
    required String title,
    required List<(String, String)> items,
    required LyraThemeTokens tokens,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title.toUpperCase(),
          style: LyraTypography.small(tokens).copyWith(
            fontWeight: FontWeight.w600,
            letterSpacing: 0.8,
            color: tokens.textMuted,
          ),
        ),
        const SizedBox(height: LyraSpacing.xs),
        Container(
          decoration: BoxDecoration(
            color: tokens.card,
            borderRadius: LyraRadius.mdRadius,
            border: Border.all(color: tokens.border, width: 1.0),
          ),
          child: Column(
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0)
                  Divider(
                    color: tokens.borderSubtle,
                    height: 1.0,
                    thickness: 0.5,
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: LyraSpacing.lg,
                    vertical: LyraSpacing.sm + 2.0,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          items[i].$2,
                          style: LyraTypography.small(
                            tokens,
                          ).copyWith(color: tokens.text),
                        ),
                      ),
                      const SizedBox(width: LyraSpacing.lg),
                      SettingsKbdBadge(keyLabel: items[i].$1, tokens: tokens),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
