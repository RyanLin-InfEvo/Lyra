// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart' show SelectableText, showDialog;
import 'package:flutter/scheduler.dart' show SchedulerPhase;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../design_system/contracts/lyra_contracts.dart';
import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_button.dart';
import '../../design_system/widgets/lyra_dialog.dart';
import '../metadata_engine/adaptive_triage_router.dart';
import '../metadata_engine/llm_metadata_parser_service.dart';

/// User decision returned by [showAiRequestInspectorDialog].
enum AiRequestInspectDecision {
  /// Approve and transmit this single API request.
  send,

  /// Approve this request and skip remaining pre-send prompts for the current run.
  sendAndSkipRun,

  /// Cancel the request (and stop the current AI run without billing).
  cancel,
}

/// Opens a pre-send confirmation modal displaying the exact outbound AI API
/// request payload (with authentication headers redacted).
Future<AiRequestInspectDecision> showAiRequestInspectorDialog(
  BuildContext context, {
  required LlmOutboundRequestSnapshot snapshot,
  bool allowSkipRemaining = false,
  CancellationToken? cancellationToken,
}) async {
  if (cancellationToken?.isCancelled ?? false) {
    return AiRequestInspectDecision.cancel;
  }
  final scope = LyraDesignSystemScope.of(context);
  final result = await showDialog<AiRequestInspectDecision>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => LyraDesignSystemScope(
      factory: scope.factory,
      tokens: scope.tokens,
      performance: scope.performance,
      themeModeNotifier: scope.themeModeNotifier,
      child: AiRequestInspectorDialog(
        snapshot: snapshot,
        allowSkipRemaining: allowSkipRemaining,
        cancellationToken: cancellationToken,
      ),
    ),
  );
  return result ?? AiRequestInspectDecision.cancel;
}

enum _InspectorTab { userPayload, systemPrompt, fullRequest }

/// Debug modal showing the exact outbound payload about to be sent to an AI
/// provider before transmission.
class AiRequestInspectorDialog extends StatefulWidget {
  final LlmOutboundRequestSnapshot snapshot;
  final bool allowSkipRemaining;
  final CancellationToken? cancellationToken;

  const AiRequestInspectorDialog({
    super.key,
    required this.snapshot,
    this.allowSkipRemaining = false,
    this.cancellationToken,
  });

  @override
  State<AiRequestInspectorDialog> createState() =>
      _AiRequestInspectorDialogState();
}

class _AiRequestInspectorDialogState extends State<AiRequestInspectorDialog> {
  static const JsonEncoder _prettyEncoder = JsonEncoder.withIndent('  ');

  _InspectorTab _activeTab = _InspectorTab.userPayload;
  bool _copied = false;
  bool _autoDismissed = false;
  Timer? _copiedResetTimer;
  late final String _prettyUserPayload;
  late final String _prettyFullRequest;

  @override
  void initState() {
    super.initState();
    _prettyUserPayload = _formatJsonOrRaw(widget.snapshot.userPrompt);
    _prettyFullRequest = _prettyEncoder.convert(<String, dynamic>{
      'method': 'POST',
      'url': widget.snapshot.uri.toString(),
      'headers': widget.snapshot.redactedHeaders,
      'body': widget.snapshot.requestBody,
    });
    widget.cancellationToken?.addListener(_onCancellation);
  }

  @override
  void didUpdateWidget(covariant AiRequestInspectorDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cancellationToken != widget.cancellationToken) {
      oldWidget.cancellationToken?.removeListener(_onCancellation);
      widget.cancellationToken?.addListener(_onCancellation);
    }
  }

  void _onCancellation() {
    if (_autoDismissed || !mounted) return;
    _autoDismissed = true;
    void popIfCurrent() {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route != null && route.isCurrent) {
        Navigator.of(context).pop(AiRequestInspectDecision.cancel);
      }
    }

    if (WidgetsBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => popIfCurrent());
    } else {
      popIfCurrent();
    }
  }

  @override
  void dispose() {
    widget.cancellationToken?.removeListener(_onCancellation);
    _copiedResetTimer?.cancel();
    super.dispose();
  }

  static String _formatJsonOrRaw(String raw) {
    try {
      final decoded = json.decode(raw);
      return _prettyEncoder.convert(decoded);
    } catch (_) {
      return raw;
    }
  }

  String get _activeContent {
    switch (_activeTab) {
      case _InspectorTab.userPayload:
        return _prettyUserPayload;
      case _InspectorTab.systemPrompt:
        return widget.snapshot.systemPrompt;
      case _InspectorTab.fullRequest:
        return _prettyFullRequest;
    }
  }

  Future<void> _copyActiveContent() async {
    await Clipboard.setData(ClipboardData(text: _activeContent));
    if (!mounted) return;
    _copiedResetTimer?.cancel();
    setState(() => _copied = true);
    _copiedResetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() => _copied = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final viewport = MediaQuery.sizeOf(context);
    final maxDialogHeight = (viewport.height * 0.86).clamp(340.0, 760.0);
    final codeBoxHeight = (maxDialogHeight * 0.44).clamp(160.0, 360.0);
    final snap = widget.snapshot;

    Widget buttonLabel(String text) => Flexible(
      child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
    );

    return LyraDialog(
      key: const Key('ai_request_inspector_dialog'),
      title: Text('Inspect Outbound AI Request — ${snap.stageLabel}'),
      description: const Text(
        'Review the exact metadata and prompts about to be sent. Authentication headers are redacted.',
      ),
      onClose: () => Navigator.of(context).pop(AiRequestInspectDecision.cancel),
      constraints: BoxConstraints(maxWidth: 820.0, maxHeight: maxDialogHeight),
      actions: [
        LyraButton.ghost(
          key: const Key('ai_request_inspector_cancel_btn'),
          size: LyraButtonSize.sm,
          onPressed: () =>
              Navigator.of(context).pop(AiRequestInspectDecision.cancel),
          child: buttonLabel('Cancel'),
        ),
        if (widget.allowSkipRemaining)
          LyraButton.outline(
            key: const Key('ai_request_inspector_send_all_btn'),
            size: LyraButtonSize.sm,
            onPressed: () => Navigator.of(
              context,
            ).pop(AiRequestInspectDecision.sendAndSkipRun),
            child: buttonLabel('Send & Skip Rest'),
          ),
        LyraButton(
          key: const Key('ai_request_inspector_send_btn'),
          size: LyraButtonSize.sm,
          onPressed: () =>
              Navigator.of(context).pop(AiRequestInspectDecision.send),
          child: buttonLabel('Send Request'),
        ),
      ],
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Request summary metadata strip
            Container(
              padding: const EdgeInsets.all(LyraSpacing.sm),
              decoration: BoxDecoration(
                color: tokens.surfaceElevated,
                borderRadius: LyraRadius.mdRadius,
                border: Border.all(color: tokens.borderSubtle),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: LyraSpacing.sm,
                    runSpacing: LyraSpacing.xs,
                    children: [
                      _MetaPill(
                        label: 'Stage',
                        value: snap.stageLabel,
                        tokens: tokens,
                      ),
                      _MetaPill(
                        label: 'Provider',
                        value: snap.provider.displayName,
                        tokens: tokens,
                      ),
                      _MetaPill(
                        label: 'Model',
                        value: snap.modelId,
                        tokens: tokens,
                      ),
                      _MetaPill(
                        label: 'Tracks',
                        value: '${snap.trackCount}',
                        tokens: tokens,
                      ),
                    ],
                  ),
                  const SizedBox(height: LyraSpacing.xs),
                  Text(
                    'POST ${snap.uri}',
                    style: LyraTypography.small(tokens).copyWith(
                      fontFamily: 'monospace',
                      fontSize: 11.5,
                      color: tokens.textMuted,
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: LyraSpacing.md),

            // View switcher + Copy button
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: LyraSpacing.xs,
              runSpacing: LyraSpacing.xs,
              children: [
                Wrap(
                  spacing: LyraSpacing.xs,
                  runSpacing: LyraSpacing.xs,
                  children: [
                    _TabButton(
                      key: const Key('ai_inspector_tab_user_payload'),
                      label: 'User Payload (JSON)',
                      selected: _activeTab == _InspectorTab.userPayload,
                      tokens: tokens,
                      onTap: () => setState(
                        () => _activeTab = _InspectorTab.userPayload,
                      ),
                    ),
                    _TabButton(
                      key: const Key('ai_inspector_tab_system_prompt'),
                      label: 'System Prompt',
                      selected: _activeTab == _InspectorTab.systemPrompt,
                      tokens: tokens,
                      onTap: () => setState(
                        () => _activeTab = _InspectorTab.systemPrompt,
                      ),
                    ),
                    _TabButton(
                      key: const Key('ai_inspector_tab_full_request'),
                      label: 'Full HTTP Request',
                      selected: _activeTab == _InspectorTab.fullRequest,
                      tokens: tokens,
                      onTap: () => setState(
                        () => _activeTab = _InspectorTab.fullRequest,
                      ),
                    ),
                  ],
                ),
                LyraButton.ghost(
                  key: const Key('ai_inspector_copy_btn'),
                  size: LyraButtonSize.sm,
                  height: 28.0,
                  onPressed: _copyActiveContent,
                  leading: Icon(
                    _copied ? LucideIcons.check : LucideIcons.copy,
                    size: 13.0,
                  ),
                  child: buttonLabel(_copied ? 'Copied' : 'Copy'),
                ),
              ],
            ),

            const SizedBox(height: LyraSpacing.sm),

            // Scrollable payload viewer
            Container(
              key: const Key('ai_request_inspector_payload_box'),
              height: codeBoxHeight,
              padding: const EdgeInsets.all(LyraSpacing.sm),
              decoration: BoxDecoration(
                color: tokens.surfaceElevated,
                borderRadius: LyraRadius.mdRadius,
                border: Border.all(color: tokens.border),
              ),
              child: SingleChildScrollView(
                child: SelectableText(
                  _activeContent,
                  style: LyraTypography.small(tokens).copyWith(
                    fontFamily: 'monospace',
                    fontSize: 12.0,
                    height: 1.45,
                    color: tokens.text,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MetaPill extends StatelessWidget {
  final String label;
  final String value;
  final LyraThemeTokens tokens;

  const _MetaPill({
    required this.label,
    required this.value,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: LyraSpacing.xs + 2.0,
        vertical: 3.0,
      ),
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: LyraRadius.smRadius,
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$label: ',
            style: LyraTypography.small(tokens).copyWith(
              fontSize: 11.0,
              color: tokens.textMuted,
              fontWeight: FontWeight.w500,
            ),
          ),
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: LyraTypography.small(tokens).copyWith(
                fontSize: 11.0,
                color: tokens.text,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TabButton extends StatelessWidget {
  final String label;
  final bool selected;
  final LyraThemeTokens tokens;
  final VoidCallback onTap;

  const _TabButton({
    super.key,
    required this.label,
    required this.selected,
    required this.tokens,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final child = Flexible(
      child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
    final button = selected
        ? LyraButton(
            size: LyraButtonSize.sm,
            height: 28.0,
            onPressed: onTap,
            child: child,
          )
        : LyraButton.outline(
            size: LyraButtonSize.sm,
            height: 28.0,
            onPressed: onTap,
            child: child,
          );
    return Semantics(selected: selected, child: button);
  }
}
