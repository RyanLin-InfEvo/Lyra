// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../design_system/factory/lyra_design_system_scope.dart';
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

/// Reusable right-click context menu wrapper backed by [ShadContextMenu]
/// and synchronized with [LyraContextMenuCoordinator].
///
/// Lazily mounts [ShadContextMenu] and allocates [ShadContextMenuController]
/// only on the first secondary-click interaction so large lists and grids do
/// not build dozens of hidden overlay portals and menu items during initial
/// page transitions.
class LyraEntityContextMenu extends StatefulWidget {
  final List<Widget>? items;
  final List<Widget> Function(BuildContext context)? itemsBuilder;
  final Widget child;
  final ValueChanged<bool>? onOpenChanged;
  final BoxConstraints constraints;

  const LyraEntityContextMenu({
    super.key,
    this.items,
    this.itemsBuilder,
    required this.child,
    this.onOpenChanged,
    this.constraints = const BoxConstraints(minWidth: 200.0),
  }) : assert(
         items != null || itemsBuilder != null,
         'Either items or itemsBuilder must be provided.',
       );

  @override
  State<LyraEntityContextMenu> createState() => _LyraEntityContextMenuState();
}

class _LyraEntityContextMenuState extends State<LyraEntityContextMenu> {
  final GlobalKey _childKey = GlobalKey();
  ShadContextMenuController? _controller;
  Offset? _anchorOffset;
  bool _isMenuMounted = false;
  List<Widget>? _activeItems;
  Timer? _unmountTimer;

  Duration _resolveReverseDuration(BuildContext context) {
    final perf =
        LyraDesignSystemScope.maybeOf(context)?.performance ??
        const LyraPerformanceConfig.high();
    final systemDisable = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return perf.duration(
      const Duration(milliseconds: 30),
      systemDisableAnimations: systemDisable,
    );
  }

  void _scheduleUnmountAfterClose() {
    _unmountTimer?.cancel();
    final reverseDuration = mounted
        ? _resolveReverseDuration(context)
        : Duration.zero;
    if (reverseDuration == Duration.zero) {
      if (mounted && _isMenuMounted && !(_controller?.isOpen ?? false)) {
        setState(() {
          _isMenuMounted = false;
          _activeItems = null;
        });
      }
      return;
    }
    _unmountTimer = Timer(reverseDuration, () {
      if (mounted && _isMenuMounted && !(_controller?.isOpen ?? false)) {
        setState(() {
          _isMenuMounted = false;
          _activeItems = null;
        });
      }
    });
  }

  void _handleStateChange() {
    final controller = _controller;
    if (controller == null) return;
    if (controller.isOpen) {
      _unmountTimer?.cancel();
      LyraContextMenuCoordinator.setActive(controller);
    } else {
      if (LyraContextMenuCoordinator.isActive(controller)) {
        LyraContextMenuCoordinator.hideActive();
      }
      _scheduleUnmountAfterClose();
    }
    widget.onOpenChanged?.call(controller.isOpen);
  }

  void _openAt(Offset globalPosition) {
    final resolvedItems = widget.itemsBuilder?.call(context) ?? widget.items;
    if (resolvedItems == null || resolvedItems.isEmpty) {
      return;
    }

    _unmountTimer?.cancel();

    final wasMounted = _isMenuMounted && _controller != null;
    final controller =
        _controller ??
        (ShadContextMenuController()..addListener(_handleStateChange));
    _controller = controller;

    setState(() {
      _anchorOffset = globalPosition;
      _activeItems = resolvedItems;
      _isMenuMounted = true;
    });

    if (wasMounted) {
      controller.show();
    } else {
      // Defer show() until after ShadPopover + Animate have built once so
      // Animate applies theme.contextMenuTheme.effects duration before forward().
      // Starting with isOpen: true causes ShadPopover.initState() to run
      // forward(from: 0) using Animate.defaultDuration (300ms), ignoring scale.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _isMenuMounted && _controller == controller) {
          controller.show();
        }
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tickerEnabled = TickerMode.valuesOf(context).enabled;
    if (_isMenuMounted && !tickerEnabled) {
      _unmountTimer?.cancel();
      _isMenuMounted = false;
      _activeItems = null;
      final controller = _controller;
      if (controller != null && controller.isOpen) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && controller.isOpen) {
            controller.hide();
          }
        });
      }
    }
  }

  @override
  void dispose() {
    _unmountTimer?.cancel();
    final controller = _controller;
    if (controller != null) {
      controller.removeListener(_handleStateChange);
      LyraContextMenuCoordinator.onDisposed(controller);
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.itemsBuilder == null && (widget.items?.isEmpty ?? true)) {
      return widget.child;
    }

    final isWindows = defaultTargetPlatform == TargetPlatform.windows;
    final gestureChild = GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTapDown: _isMenuMounted
          ? (_) {
              if (_controller?.isOpen ?? false) {
                _controller!.hide();
              }
            }
          : null,
      onSecondaryTapDown: !isWindows
          ? (details) => _openAt(details.globalPosition)
          : null,
      onSecondaryTapUp: isWindows
          ? (details) => _openAt(details.globalPosition)
          : null,
      child: KeyedSubtree(key: _childKey, child: widget.child),
    );

    if (!_isMenuMounted || _controller == null) {
      return gestureChild;
    }

    final resolvedItems = _activeItems ?? widget.items ?? const <Widget>[];
    if (resolvedItems.isEmpty) {
      return gestureChild;
    }

    return ShadContextMenu(
      controller: _controller,
      anchor: _anchorOffset == null ? null : ShadGlobalAnchor(_anchorOffset!),
      constraints: widget.constraints,
      popoverReverseDuration: _resolveReverseDuration(context),
      items: resolvedItems,
      child: gestureChild,
    );
  }
}
