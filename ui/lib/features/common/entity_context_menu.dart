// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_toast.dart';
import 'context_menu_coordinator.dart';

/// Returns a concise prefix of an entity UUID or CAS hash for context menu labels.
String shortEntityHash(String value) {
  final trimmed = value.trim();
  if (trimmed.length <= 8) return trimmed;
  return '${trimmed.substring(0, 8)}...';
}

/// Copies [value] to the system clipboard and displays a confirmation toast.
Future<void> copyEntityHashToClipboard(
  BuildContext context, {
  required String value,
  String label = 'Hash',
}) async {
  await Clipboard.setData(ClipboardData(text: value));
  if (!context.mounted) return;
  LyraToaster.show(
    context,
    title: '$label copied',
    message: shortEntityHash(value),
    icon: LucideIcons.copy,
    duration: const Duration(seconds: 3),
  );
}

/// Subtle horizontal divider separating destructive context menu items per Apple HIG.
Widget buildContextMenuDivider(LyraThemeTokens tokens) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 4.0),
    child: Container(height: 1.0, color: tokens.border),
  );
}

/// Reusable right-click context menu wrapper backed by [ShadContextMenuRegion]
/// and synchronized with [LyraContextMenuCoordinator].
///
/// Uses `tapEnabled: false` so secondary-click opens the menu without triggering
/// primary-click navigation on [child].
class LyraEntityContextMenu extends StatefulWidget {
  final List<Widget> items;
  final Widget child;
  final ValueChanged<bool>? onOpenChanged;
  final BoxConstraints constraints;

  const LyraEntityContextMenu({
    super.key,
    required this.items,
    required this.child,
    this.onOpenChanged,
    this.constraints = const BoxConstraints(minWidth: 200.0),
  });

  @override
  State<LyraEntityContextMenu> createState() => _LyraEntityContextMenuState();
}

class _LyraEntityContextMenuState extends State<LyraEntityContextMenu> {
  late final ShadContextMenuController _controller;

  @override
  void initState() {
    super.initState();
    _controller = ShadContextMenuController()..addListener(_handleStateChange);
  }

  void _handleStateChange() {
    if (_controller.isOpen) {
      LyraContextMenuCoordinator.setActive(_controller);
    }
    widget.onOpenChanged?.call(_controller.isOpen);
  }

  @override
  void dispose() {
    _controller.removeListener(_handleStateChange);
    LyraContextMenuCoordinator.onDisposed(_controller);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) {
      return widget.child;
    }

    return ShadContextMenuRegion(
      controller: _controller,
      tapEnabled: false,
      constraints: widget.constraints,
      popoverReverseDuration: const Duration(milliseconds: 50),
      items: widget.items,
      child: widget.child,
    );
  }
}
