// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../../design_system/contracts/lyra_contracts.dart';
import '../../../design_system/tokens/lyra_tokens.dart';
import '../../../design_system/widgets/lyra_button.dart';
import '../../../design_system/widgets/lyra_card.dart';
import '../../../design_system/widgets/lyra_switch.dart';
import '../../../design_system/widgets/lyra_toast.dart';

class SettingsDebugSection extends StatelessWidget {
  final LyraThemeTokens tokens;
  final bool showDestructiveBanner;
  final bool showWarningBanner;
  final bool showInfoBanner;
  final VoidCallback onToggleDestructiveBanner;
  final VoidCallback onDismissDestructiveBanner;
  final VoidCallback onToggleWarningBanner;
  final VoidCallback onDismissWarningBanner;
  final VoidCallback onToggleInfoBanner;
  final VoidCallback onDismissInfoBanner;
  final bool inspectAiRequestsBeforeSend;
  final ValueChanged<bool>? onToggleInspectAiRequestsBeforeSend;

  const SettingsDebugSection({
    super.key,
    required this.tokens,
    required this.showDestructiveBanner,
    required this.showWarningBanner,
    required this.showInfoBanner,
    required this.onToggleDestructiveBanner,
    required this.onDismissDestructiveBanner,
    required this.onToggleWarningBanner,
    required this.onDismissWarningBanner,
    required this.onToggleInfoBanner,
    required this.onDismissInfoBanner,
    this.inspectAiRequestsBeforeSend = false,
    this.onToggleInspectAiRequestsBeforeSend,
  });

  @override
  Widget build(BuildContext context) {
    return LyraCard(
      padding: const EdgeInsets.all(LyraSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(LucideIcons.terminal, size: 20.0, color: tokens.primary),
              const SizedBox(width: LyraSpacing.sm),
              Text('Debug & UI Diagnostics', style: LyraTypography.h3(tokens)),
            ],
          ),
          const SizedBox(height: LyraSpacing.lg),

          // 0. AI Request Payload Inspector (Pre-send Debug Gate)
          Text(
            'AI API Request Diagnostics',
            style: LyraTypography.p(
              tokens,
            ).copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: LyraSpacing.sm),
          Container(
            padding: const EdgeInsets.all(LyraSpacing.md),
            decoration: BoxDecoration(
              color: tokens.surfaceElevated,
              borderRadius: LyraRadius.mdRadius,
              border: Border.all(color: tokens.borderSubtle),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Inspect AI Requests Before Sending',
                        style: LyraTypography.small(tokens).copyWith(
                          fontWeight: FontWeight.w600,
                          color: tokens.text,
                        ),
                      ),
                      const SizedBox(height: 2.0),
                      Text(
                        'Pause before each Tier 1 / Tier 2 AI API call and display a confirmation modal with the exact outbound JSON payload and prompts (API keys are always redacted).',
                        style: LyraTypography.small(
                          tokens,
                        ).copyWith(color: tokens.textMuted, height: 1.4),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: LyraSpacing.md),
                LyraSwitch(
                  key: const Key('debug_toggle_ai_request_inspector'),
                  value: inspectAiRequestsBeforeSend,
                  onChanged: onToggleInspectAiRequestsBeforeSend,
                ),
              ],
            ),
          ),

          const SizedBox(height: LyraSpacing.lg),
          Container(height: 1.0, color: tokens.border),
          const SizedBox(height: LyraSpacing.lg),

          // 1. Floating SnackBars
          Text(
            'Floating Notification (SnackBar)',
            style: LyraTypography.p(
              tokens,
            ).copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: LyraSpacing.md),
          Wrap(
            spacing: LyraSpacing.md,
            runSpacing: LyraSpacing.sm,
            children: [
              LyraButton.outline(
                key: const Key('debug_trigger_error_snackbar'),
                size: LyraButtonSize.sm,
                onPressed: () {
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    SnackBar(
                      content: Row(
                        children: [
                          Icon(
                            LucideIcons.alertCircle,
                            size: 16.0,
                            color: tokens.destructiveForeground,
                          ),
                          const SizedBox(width: LyraSpacing.sm),
                          Expanded(
                            child: Text(
                              'Sample Error SnackBar: Failed to switch audio endpoint (Connection timeout).',
                              style: LyraTypography.small(
                                tokens,
                              ).copyWith(color: tokens.destructiveForeground),
                            ),
                          ),
                        ],
                      ),
                      backgroundColor: tokens.destructive,
                      behavior: SnackBarBehavior.floating,
                      duration: const Duration(seconds: 4),
                    ),
                  );
                },
                child: const Text('Trigger Error SnackBar'),
              ),
              LyraButton.outline(
                key: const Key('debug_trigger_info_snackbar'),
                size: LyraButtonSize.sm,
                onPressed: () {
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    SnackBar(
                      content: const Text(
                        'Sample Info SnackBar: Metadata successfully updated and committed to CAS pool.',
                      ),
                      behavior: SnackBarBehavior.floating,
                      duration: const Duration(seconds: 3),
                    ),
                  );
                },
                child: const Text('Trigger Info SnackBar'),
              ),
            ],
          ),

          const SizedBox(height: LyraSpacing.lg),
          Container(height: 1.0, color: tokens.border),
          const SizedBox(height: LyraSpacing.lg),

          // 2. TradingView-Style Toast Stack (Non-blocking Overlay)
          Text(
            'Toast Stack Notification (TradingView Style)',
            style: LyraTypography.p(
              tokens,
            ).copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: LyraSpacing.md),
          Wrap(
            spacing: LyraSpacing.md,
            runSpacing: LyraSpacing.sm,
            children: [
              LyraButton.outline(
                key: const Key('debug_trigger_success_toast'),
                size: LyraButtonSize.sm,
                onPressed: () {
                  LyraToaster.maybeOf(context)?.show(
                    LyraToast(
                      title: 'Stop Loss order modified on',
                      tag: 'CRYPTO:BTCUSD',
                      message: 'Sell 0.0001 at 62,250.36',
                      variant: LyraToastVariant.success,
                    ),
                  );
                },
                child: const Text('Trigger Success Toast'),
              ),
              LyraButton.outline(
                key: const Key('debug_trigger_error_toast'),
                size: LyraButtonSize.sm,
                onPressed: () {
                  LyraToaster.maybeOf(context)?.show(
                    LyraToast(
                      title: 'Audio Output Stream Error',
                      tag: 'CoreAudio',
                      message:
                          'Failed to negotiate hardware sample rate with external DAC.',
                      variant: LyraToastVariant.destructive,
                    ),
                  );
                },
                child: const Text('Trigger Error Toast'),
              ),
              LyraButton.outline(
                key: const Key('debug_trigger_warning_toast'),
                size: LyraButtonSize.sm,
                onPressed: () {
                  LyraToaster.maybeOf(context)?.show(
                    LyraToast(
                      title: 'Exclusive Mode Disengaged',
                      tag: 'Shared Buffer',
                      message:
                          'System audio mixer has taken control of the output endpoint.',
                      variant: LyraToastVariant.warning,
                    ),
                  );
                },
                child: const Text('Trigger Warning Toast'),
              ),
              LyraButton.outline(
                key: const Key('debug_trigger_batch_toasts'),
                size: LyraButtonSize.sm,
                onPressed: () {
                  final toaster = LyraToaster.maybeOf(context);
                  toaster?.show(
                    LyraToast(
                      id: 'batch_1_${DateTime.now().millisecondsSinceEpoch}',
                      title: 'Market order executed on',
                      tag: 'CRYPTO:BTCUSD',
                      message: 'Sell 0.0001 at 75,914.40',
                      variant: LyraToastVariant.success,
                    ),
                  );
                  toaster?.show(
                    LyraToast(
                      id: 'batch_2_${DateTime.now().millisecondsSinceEpoch}',
                      title: 'Market order placed on',
                      tag: 'CRYPTO:BTCUSD',
                      message: 'Sell 0.0001',
                      variant: LyraToastVariant.warning,
                    ),
                  );
                  toaster?.show(
                    LyraToast(
                      id: 'batch_3_${DateTime.now().millisecondsSinceEpoch}',
                      title: 'Take Profit order cancelled on',
                      tag: 'CRYPTO:BTCUSD',
                      message: 'Sell 0.0001 at 86,206.05',
                      variant: LyraToastVariant.destructive,
                    ),
                  );
                },
                child: const Text('Trigger 3 Toasts (Deck Stack)'),
              ),
              LyraButton.outline(
                key: const Key('debug_clear_toasts'),
                size: LyraButtonSize.sm,
                onPressed: () {
                  LyraToaster.maybeOf(context)?.dismissAll();
                },
                child: const Text('Clear All Toasts'),
              ),
            ],
          ),

          const SizedBox(height: LyraSpacing.lg),
          Container(height: 1.0, color: tokens.border),
          const SizedBox(height: LyraSpacing.lg),

          // 3. Contextual Inline Banners
          Text(
            'Contextual Inline Banner',
            style: LyraTypography.p(
              tokens,
            ).copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: LyraSpacing.md),
          Wrap(
            spacing: LyraSpacing.md,
            runSpacing: LyraSpacing.sm,
            children: [
              LyraButton.outline(
                key: const Key('debug_toggle_destructive_banner'),
                size: LyraButtonSize.sm,
                onPressed: onToggleDestructiveBanner,
                child: Text(
                  showDestructiveBanner
                      ? 'Hide Destructive Banner'
                      : 'Show Destructive Banner',
                ),
              ),
              LyraButton.outline(
                key: const Key('debug_toggle_warning_banner'),
                size: LyraButtonSize.sm,
                onPressed: onToggleWarningBanner,
                child: Text(
                  showWarningBanner
                      ? 'Hide Warning Banner'
                      : 'Show Warning Banner',
                ),
              ),
              LyraButton.outline(
                key: const Key('debug_toggle_info_banner'),
                size: LyraButtonSize.sm,
                onPressed: onToggleInfoBanner,
                child: Text(
                  showInfoBanner ? 'Hide Info Banner' : 'Show Info Banner',
                ),
              ),
            ],
          ),

          if (showDestructiveBanner) ...[
            const SizedBox(height: LyraSpacing.md),
            Container(
              key: const Key('debug_destructive_banner'),
              padding: const EdgeInsets.symmetric(
                horizontal: LyraSpacing.md,
                vertical: LyraSpacing.sm,
              ),
              decoration: BoxDecoration(
                color: tokens.destructive.withValues(alpha: 0.1),
                borderRadius: LyraRadius.smRadius,
                border: Border.all(
                  color: tokens.destructive.withValues(alpha: 0.3),
                  width: 1.0,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    LucideIcons.alertCircle,
                    size: 16.0,
                    color: tokens.destructive,
                  ),
                  const SizedBox(width: LyraSpacing.sm),
                  Expanded(
                    child: Text(
                      'Sample Destructive Banner: Failed to switch active audio: Connection refused (endpoint unavailable).',
                      style: LyraTypography.small(tokens).copyWith(
                        color: tokens.destructive,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: LyraSpacing.sm),
                  LyraButton.ghost(
                    key: const Key('debug_dismiss_destructive_banner'),
                    size: LyraButtonSize.sm,
                    height: 24.0,
                    padding: const EdgeInsets.symmetric(horizontal: 4.0),
                    onPressed: onDismissDestructiveBanner,
                    child: Icon(
                      LucideIcons.x,
                      size: 14.0,
                      color: tokens.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ],

          if (showWarningBanner) ...[
            const SizedBox(height: LyraSpacing.md),
            Container(
              key: const Key('debug_warning_banner'),
              padding: const EdgeInsets.symmetric(
                horizontal: LyraSpacing.md,
                vertical: LyraSpacing.sm,
              ),
              decoration: BoxDecoration(
                color: tokens.warning.withValues(alpha: 0.1),
                borderRadius: LyraRadius.smRadius,
                border: Border.all(
                  color: tokens.warning.withValues(alpha: 0.3),
                  width: 1.0,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    LucideIcons.triangleAlert,
                    size: 16.0,
                    color: tokens.warning,
                  ),
                  const SizedBox(width: LyraSpacing.sm),
                  Expanded(
                    child: Text(
                      'Sample Warning Banner: Audio engine restart required for exclusive mode changes.',
                      style: LyraTypography.small(tokens).copyWith(
                        color: tokens.warning,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: LyraSpacing.sm),
                  LyraButton.ghost(
                    key: const Key('debug_dismiss_warning_banner'),
                    size: LyraButtonSize.sm,
                    height: 24.0,
                    padding: const EdgeInsets.symmetric(horizontal: 4.0),
                    onPressed: onDismissWarningBanner,
                    child: Icon(
                      LucideIcons.x,
                      size: 14.0,
                      color: tokens.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ],

          if (showInfoBanner) ...[
            const SizedBox(height: LyraSpacing.md),
            Container(
              key: const Key('debug_info_banner'),
              padding: const EdgeInsets.symmetric(
                horizontal: LyraSpacing.md,
                vertical: LyraSpacing.sm,
              ),
              decoration: BoxDecoration(
                color: tokens.primary.withValues(alpha: 0.1),
                borderRadius: LyraRadius.smRadius,
                border: Border.all(
                  color: tokens.primary.withValues(alpha: 0.3),
                  width: 1.0,
                ),
              ),
              child: Row(
                children: [
                  Icon(LucideIcons.info, size: 16.0, color: tokens.primary),
                  const SizedBox(width: LyraSpacing.sm),
                  Expanded(
                    child: Text(
                      'Sample Info Banner: CAS Pool indexing is running in background thread pool.',
                      style: LyraTypography.small(tokens).copyWith(
                        color: tokens.primary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: LyraSpacing.sm),
                  LyraButton.ghost(
                    key: const Key('debug_dismiss_info_banner'),
                    size: LyraButtonSize.sm,
                    height: 24.0,
                    padding: const EdgeInsets.symmetric(horizontal: 4.0),
                    onPressed: onDismissInfoBanner,
                    child: Icon(
                      LucideIcons.x,
                      size: 14.0,
                      color: tokens.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
