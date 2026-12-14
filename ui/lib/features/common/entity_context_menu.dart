// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_toast.dart';
import '../../design_system/widgets/lyra_tooltip.dart';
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

/// Standard `"Edit Cover..."` (or `"Edit Images..."` for artists) context menu
/// item for entities that support cover art.
ShadContextMenuItem buildManageArtworkContextMenuItem({
  required VoidCallback onManageArtwork,
  String label = 'Edit Cover...',
}) {
  return ShadContextMenuItem(
    key: const Key('context_menu_manage_artwork_item'),
    leading: const Icon(LucideIcons.image, size: 16.0),
    onPressed: onManageArtwork,
    child: Text(label),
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
  final VoidCallback? onManageArtwork;
  final String manageArtworkLabel;
  final Widget child;
  final ValueChanged<bool>? onOpenChanged;
  final BoxConstraints constraints;

  const LyraEntityContextMenu({
    super.key,
    this.items,
    this.itemsBuilder,
    this.onManageArtwork,
    this.manageArtworkLabel = 'Edit Cover...',
    required this.child,
    this.onOpenChanged,
    this.constraints = const BoxConstraints(minWidth: 200.0),
  }) : assert(
         items != null || itemsBuilder != null || onManageArtwork != null,
         'Either items, itemsBuilder, or onManageArtwork must be provided.',
       );

  @override
  State<LyraEntityContextMenu> createState() => _LyraEntityContextMenuState();
}

class _LyraEntityContextMenuState extends State<LyraEntityContextMenu> {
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
    void unmountNow() {
      if (mounted && _isMenuMounted && !(_controller?.isOpen ?? false)) {
        setState(() {
          _isMenuMounted = false;
          _activeItems = null;
        });
      }
    }

    if (reverseDuration == Duration.zero) {
      if (SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        WidgetsBinding.instance.addPostFrameCallback((_) => unmountNow());
      } else {
        unmountNow();
      }
      return;
    }
    _unmountTimer = Timer(reverseDuration, unmountNow);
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

  List<Widget> _resolveMenuItems(BuildContext context) {
    final base = widget.itemsBuilder?.call(context) ?? widget.items;
    final items = base == null ? <Widget>[] : List<Widget>.from(base);
    final onManageArtwork = widget.onManageArtwork;
    if (onManageArtwork != null) {
      final artworkItem = buildManageArtworkContextMenuItem(
        onManageArtwork: onManageArtwork,
        label: widget.manageArtworkLabel,
      );
      final dividerIndex = items.indexWhere((w) => w is Padding);
      if (dividerIndex >= 0) {
        items.insert(dividerIndex, artworkItem);
      } else {
        items.add(artworkItem);
      }
    }
    return items;
  }

  void _openAt(Offset globalPosition) {
    final resolvedItems = _resolveMenuItems(context);
    if (resolvedItems.isEmpty) {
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
    if (widget.itemsBuilder == null &&
        (widget.items?.isEmpty ?? true) &&
        widget.onManageArtwork == null) {
      return widget.child;
    }

    final isWindows = defaultTargetPlatform == TargetPlatform.windows;
    final resolvedItems = _isMenuMounted
        ? (_activeItems ?? widget.items ?? const <Widget>[])
        : const <Widget>[];
    final shouldMountMenu =
        _isMenuMounted &&
        _controller != null &&
        _anchorOffset != null &&
        resolvedItems.isNotEmpty;

    final gestureChild = TapRegion(
      enabled: shouldMountMenu,
      groupId: shouldMountMenu ? kContextMenuGroupId : null,
      child: GestureDetector(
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
        child: widget.child,
      ),
    );

    // Mount ShadContextMenu as a positioned sibling instead of wrapping the
    // child to prevent GlobalKey deactivation/reparenting of descendant
    // Tooltip/OverlayPortal subtrees during layout callbacks.
    return Stack(
      alignment: Alignment.topLeft,
      fit: StackFit.passthrough,
      clipBehavior: Clip.none,
      children: [
        gestureChild,
        if (shouldMountMenu)
          Positioned(
            left: 0,
            top: 0,
            width: 0,
            height: 0,
            child: ShadContextMenu(
              controller: _controller,
              anchor: ShadGlobalAnchor(_anchorOffset!),
              constraints: widget.constraints,
              popoverReverseDuration: _resolveReverseDuration(context),
              items: resolvedItems,
              child: const SizedBox.shrink(),
            ),
          ),
      ],
    );
  }
}

/// Reusable primary-click popup menu button backed by [ShadContextMenu] and
/// synchronized with [LyraContextMenuCoordinator].
///
/// Lazily mounts [ShadContextMenu] and allocates [ShadContextMenuController]
/// only on trigger tap, then unmounts cleanly after its reverse animation.
class LyraPopupMenuButton extends StatefulWidget {
  final List<Widget> Function(BuildContext context) itemsBuilder;
  final bool enabled;
  final String? tooltip;
  final BoxConstraints constraints;
  final ValueChanged<bool>? onOpenChanged;
  final Widget child;

  const LyraPopupMenuButton({
    super.key,
    required this.itemsBuilder,
    this.enabled = true,
    this.tooltip,
    this.constraints = const BoxConstraints(minWidth: 180.0),
    this.onOpenChanged,
    required this.child,
  });

  @override
  State<LyraPopupMenuButton> createState() => _LyraPopupMenuButtonState();
}

class _LyraPopupMenuButtonState extends State<LyraPopupMenuButton> {
  final GlobalKey _anchorKey = GlobalKey();
  ShadContextMenuController? _controller;
  Offset? _anchorOffset;
  bool _isMenuMounted = false;
  bool _wasOpenOnPointerDown = false;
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
    void unmountNow() {
      if (mounted && _isMenuMounted && !(_controller?.isOpen ?? false)) {
        setState(() {
          _isMenuMounted = false;
          _activeItems = null;
        });
      }
    }

    if (reverseDuration == Duration.zero) {
      if (SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        WidgetsBinding.instance.addPostFrameCallback((_) => unmountNow());
      } else {
        unmountNow();
      }
      return;
    }
    _unmountTimer = Timer(reverseDuration, unmountNow);
  }

  void _handleStateChange() {
    final controller = _controller;
    if (controller == null) return;
    final isOpen = controller.isOpen;
    if (isOpen) {
      _unmountTimer?.cancel();
      LyraContextMenuCoordinator.setActive(controller);
    } else {
      if (LyraContextMenuCoordinator.isActive(controller)) {
        LyraContextMenuCoordinator.hideActive();
      }
      _scheduleUnmountAfterClose();
    }
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onOpenChanged?.call(isOpen);
      });
    } else {
      widget.onOpenChanged?.call(isOpen);
    }
  }

  void _toggleMenu() {
    if (!widget.enabled) return;
    final wasOpenOnDown = _wasOpenOnPointerDown;
    _wasOpenOnPointerDown = false;
    final existing = _controller;
    if (existing != null && existing.isOpen) {
      existing.hide();
      return;
    }
    if (wasOpenOnDown) {
      return;
    }

    final resolved = widget.itemsBuilder(context);
    if (resolved.isEmpty) return;

    final box = _anchorKey.currentContext?.findRenderObject() as RenderBox?;
    var globalOffset = box != null
        ? box.localToGlobal(Offset(box.size.width, box.size.height + 4.0))
        : Offset.zero;
    final viewport = MediaQuery.maybeSizeOf(context);
    if (viewport != null && viewport.width > 0 && viewport.height > 0) {
      globalOffset = Offset(
        globalOffset.dx.clamp(0.0, viewport.width),
        globalOffset.dy.clamp(0.0, viewport.height),
      );
    }

    _unmountTimer?.cancel();
    final wasMounted = _isMenuMounted && _controller != null;
    final controller =
        _controller ??
        (ShadContextMenuController()..addListener(_handleStateChange));
    _controller = controller;

    setState(() {
      _anchorOffset = globalOffset;
      _activeItems = resolved;
      _isMenuMounted = true;
    });

    if (wasMounted) {
      controller.show();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _isMenuMounted && _controller == controller) {
          controller.show();
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant LyraPopupMenuButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled && (_controller?.isOpen ?? false)) {
      _controller!.hide();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_isMenuMounted && !TickerMode.valuesOf(context).enabled) {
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
    Widget trigger = MouseRegion(
      cursor: widget.enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? _toggleMenu : null,
        child: widget.child,
      ),
    );
    final tooltip = widget.tooltip;
    if (tooltip != null && tooltip.isNotEmpty) {
      trigger = LyraTooltip(message: tooltip, child: trigger);
    }

    final wrappedTrigger = Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) {
        _wasOpenOnPointerDown = _controller?.isOpen ?? false;
      },
      onPointerCancel: (_) {
        _wasOpenOnPointerDown = false;
      },
      onPointerUp: (_) {
        if (_wasOpenOnPointerDown) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _wasOpenOnPointerDown = false;
          });
        }
      },
      child: KeyedSubtree(key: _anchorKey, child: trigger),
    );

    final resolvedItems = _isMenuMounted
        ? (_activeItems ?? const <Widget>[])
        : const <Widget>[];
    final shouldMountMenu =
        _isMenuMounted &&
        _controller != null &&
        _anchorOffset != null &&
        resolvedItems.isNotEmpty;

    // Mount ShadContextMenu as a positioned sibling instead of wrapping the
    // trigger to prevent GlobalKey deactivation/reparenting of descendant
    // Tooltip/OverlayPortal subtrees during layout callbacks.
    return Stack(
      alignment: Alignment.topLeft,
      fit: StackFit.passthrough,
      clipBehavior: Clip.none,
      children: [
        TapRegion(
          enabled: shouldMountMenu,
          groupId: shouldMountMenu ? kContextMenuGroupId : null,
          child: wrappedTrigger,
        ),
        if (shouldMountMenu)
          Positioned(
            left: 0,
            top: 0,
            width: 0,
            height: 0,
            child: ShadContextMenu(
              controller: _controller,
              anchor: ShadGlobalAnchor(_anchorOffset!),
              constraints: widget.constraints,
              popoverReverseDuration: _resolveReverseDuration(context),
              items: resolvedItems,
              child: const SizedBox.shrink(),
            ),
          ),
      ],
    );
  }
}
