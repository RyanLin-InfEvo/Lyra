// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';

import '../../design_system/contracts/lyra_contracts.dart';
import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_button.dart';
import '../../design_system/widgets/lyra_input.dart';

/// Simulated import form displayed by `ImportAudioModal` when running in mock mode.
class ImportMockForm extends StatelessWidget {
  final TextEditingController titleController;
  final TextEditingController artistController;
  final TextEditingController albumController;
  final String format;
  final int sampleRate;
  final int bitDepth;
  final ValueChanged<String> onFormatChanged;
  final void Function(int sampleRate, int bitDepth) onResolutionChanged;

  const ImportMockForm({
    super.key,
    required this.titleController,
    required this.artistController,
    required this.albumController,
    required this.format,
    required this.sampleRate,
    required this.bitDepth,
    required this.onFormatChanged,
    required this.onResolutionChanged,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Title input
        Text(
          'Track Title',
          style: LyraTypography.small(
            tokens,
          ).copyWith(fontWeight: FontWeight.bold, color: tokens.textMuted),
        ),
        const SizedBox(height: LyraSpacing.xs),
        LyraInput(
          controller: titleController,
          placeholder: 'e.g. Hotel California',
        ),

        const SizedBox(height: LyraSpacing.md),

        // Artist and Album Row
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Artist',
                    style: LyraTypography.small(tokens).copyWith(
                      fontWeight: FontWeight.bold,
                      color: tokens.textMuted,
                    ),
                  ),
                  const SizedBox(height: LyraSpacing.xs),
                  LyraInput(
                    controller: artistController,
                    placeholder: 'e.g. Eagles',
                  ),
                ],
              ),
            ),
            const SizedBox(width: LyraSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Album',
                    style: LyraTypography.small(tokens).copyWith(
                      fontWeight: FontWeight.bold,
                      color: tokens.textMuted,
                    ),
                  ),
                  const SizedBox(height: LyraSpacing.xs),
                  LyraInput(
                    controller: albumController,
                    placeholder: 'e.g. Hell Freezes Over',
                  ),
                ],
              ),
            ),
          ],
        ),

        const SizedBox(height: LyraSpacing.md),

        // Format & Resolution
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Format',
                    style: LyraTypography.small(tokens).copyWith(
                      fontWeight: FontWeight.bold,
                      color: tokens.textMuted,
                    ),
                  ),
                  const SizedBox(height: LyraSpacing.xs),
                  Wrap(
                    spacing: LyraSpacing.xs,
                    runSpacing: LyraSpacing.xs,
                    children: ['FLAC', 'WAV', 'AAC'].map((fmt) {
                      final isSel = format == fmt;
                      return LyraButton(
                        variant: isSel
                            ? LyraButtonVariant.primary
                            : LyraButtonVariant.outline,
                        size: LyraButtonSize.sm,
                        onPressed: () => onFormatChanged(fmt),
                        child: Text(fmt),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
            const SizedBox(width: LyraSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Resolution',
                    style: LyraTypography.small(tokens).copyWith(
                      fontWeight: FontWeight.bold,
                      color: tokens.textMuted,
                    ),
                  ),
                  const SizedBox(height: LyraSpacing.xs),
                  Wrap(
                    spacing: LyraSpacing.xs,
                    runSpacing: LyraSpacing.xs,
                    children:
                        [
                          (sr: 96000, bd: 24, label: '24/96'),
                          (sr: 192000, bd: 24, label: '24/192'),
                          (sr: 44100, bd: 16, label: '16/44.1'),
                        ].map((res) {
                          final isSel =
                              sampleRate == res.sr && bitDepth == res.bd;
                          return LyraButton(
                            variant: isSel
                                ? LyraButtonVariant.primary
                                : LyraButtonVariant.outline,
                            size: LyraButtonSize.sm,
                            onPressed: () =>
                                onResolutionChanged(res.sr, res.bd),
                            child: Text(res.label),
                          );
                        }).toList(),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}
