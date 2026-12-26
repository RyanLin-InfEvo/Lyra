// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart' show Tooltip;
import 'package:flutter/services.dart' show TextInputFormatter;
import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../contracts/lyra_contracts.dart';
import '../tokens/lyra_tokens.dart';
import 'lyra_design_system_factory.dart';
import 'lyra_design_system_scope.dart';

/// Shadcn implementation of the LyraDesignSystemFactory.
class ShadcnFactory extends LyraDesignSystemFactory {
  const ShadcnFactory();

  @override
  Widget createButton({
    Key? key,
    Widget? child,
    VoidCallback? onPressed,
    LyraButtonVariant variant = LyraButtonVariant.primary,
    LyraButtonSize size = LyraButtonSize.md,
    Widget? leading,
    Widget? trailing,
    MainAxisAlignment? mainAxisAlignment,
    CrossAxisAlignment? crossAxisAlignment,
    bool autofocus = false,
    FocusNode? focusNode,
    double? width,
    double? height,
    EdgeInsetsGeometry? padding,
  }) {
    final shadSize = switch (size) {
      LyraButtonSize.sm => ShadButtonSize.sm,
      LyraButtonSize.md => ShadButtonSize.regular,
      LyraButtonSize.lg => ShadButtonSize.lg,
    };

    switch (variant) {
      case LyraButtonVariant.primary:
        return ShadButton(
          key: key,
          onPressed: onPressed,
          size: shadSize,
          leading: leading,
          trailing: trailing,
          mainAxisAlignment: mainAxisAlignment,
          crossAxisAlignment: crossAxisAlignment,
          autofocus: autofocus,
          focusNode: focusNode,
          width: width,
          height: height,
          padding: padding,
          child: child,
        );
      case LyraButtonVariant.secondary:
        return ShadButton.secondary(
          key: key,
          onPressed: onPressed,
          size: shadSize,
          leading: leading,
          trailing: trailing,
          mainAxisAlignment: mainAxisAlignment,
          crossAxisAlignment: crossAxisAlignment,
          autofocus: autofocus,
          focusNode: focusNode,
          width: width,
          height: height,
          padding: padding,
          child: child,
        );
      case LyraButtonVariant.outline:
        // Compensate for the 1px inside border (top: 1px, bottom: 1px, left: 1px, right: 1px)
        // so that outline buttons have identical outer layout dimensions and inner alignment
        // as unbordered variants (secondary, primary, etc.) without painting outside bounds.
        final defaultOutlineHeight = switch (size) {
          LyraButtonSize.sm => 36.0,
          LyraButtonSize.md => 40.0,
          LyraButtonSize.lg => 44.0,
        };
        final defaultOutlinePadding = switch (size) {
          LyraButtonSize.sm => const EdgeInsets.symmetric(horizontal: 11.0),
          LyraButtonSize.md => const EdgeInsets.symmetric(
            horizontal: 15.0,
            vertical: 7.0,
          ),
          LyraButtonSize.lg => const EdgeInsets.symmetric(
            horizontal: 31.0,
            vertical: 7.0,
          ),
        };

        return ShadButton.outline(
          key: key,
          onPressed: onPressed,
          size: shadSize,
          leading: leading,
          trailing: trailing,
          mainAxisAlignment: mainAxisAlignment,
          crossAxisAlignment: crossAxisAlignment,
          autofocus: autofocus,
          focusNode: focusNode,
          width: width != null ? width - 2.0 : null,
          height: (height ?? defaultOutlineHeight) - 2.0,
          padding: padding != null
              ? _deflatePadding(padding, 1.0)
              : defaultOutlinePadding,
          child: child,
        );
      case LyraButtonVariant.ghost:
        return ShadButton.ghost(
          key: key,
          onPressed: onPressed,
          size: shadSize,
          leading: leading,
          trailing: trailing,
          mainAxisAlignment: mainAxisAlignment,
          crossAxisAlignment: crossAxisAlignment,
          autofocus: autofocus,
          focusNode: focusNode,
          width: width,
          height: height,
          padding: padding,
          child: child,
        );
      case LyraButtonVariant.destructive:
        return ShadButton.destructive(
          key: key,
          onPressed: onPressed,
          size: shadSize,
          leading: leading,
          trailing: trailing,
          mainAxisAlignment: mainAxisAlignment,
          crossAxisAlignment: crossAxisAlignment,
          autofocus: autofocus,
          focusNode: focusNode,
          width: width,
          height: height,
          padding: padding,
          child: child,
        );
      case LyraButtonVariant.link:
        return ShadButton.link(
          key: key,
          onPressed: onPressed,
          size: shadSize,
          leading: leading,
          trailing: trailing,
          mainAxisAlignment: mainAxisAlignment,
          crossAxisAlignment: crossAxisAlignment,
          autofocus: autofocus,
          focusNode: focusNode,
          width: width,
          height: height,
          padding: padding,
          child: child,
        );
    }
  }

  @override
  Widget createCard({
    Key? key,
    Widget? title,
    Widget? description,
    Widget? child,
    Widget? footer,
    Widget? leading,
    Widget? trailing,
    EdgeInsetsGeometry? padding,
    LyraCardVariant variant = LyraCardVariant.defaultVariant,
    double? width,
    double? height,
    Color? backgroundColor,
    Border? border,
  }) {
    if (variant == LyraCardVariant.elevated) {
      return Builder(
        key: key,
        builder: (context) {
          final scope = LyraDesignSystemScope.maybeOf(context);
          final tokens = scope?.tokens ?? LyraThemeTokens.dark();
          final perf = scope?.performance ?? const LyraPerformanceConfig.high();
          final cardShadows = perf.shadows([
            BoxShadow(
              color: tokens.text.withValues(alpha: 0.08),
              blurRadius: 16,
              offset: const Offset(0, 4),
            ),
          ]);
          return ShadCard(
            title: title,
            description: description,
            footer: footer,
            leading: leading,
            trailing: trailing,
            padding: padding,
            width: width,
            height: height,
            backgroundColor: backgroundColor,
            border: border != null
                ? ShadBorder.all(
                    color: border.top.color,
                    width: border.top.width,
                  )
                : null,
            shadows: cardShadows.isEmpty ? null : cardShadows,
            child: child,
          );
        },
      );
    }
    return ShadCard(
      key: key,
      title: title,
      description: description,
      footer: footer,
      leading: leading,
      trailing: trailing,
      padding: padding,
      width: width,
      height: height,
      backgroundColor: backgroundColor,
      border: border != null
          ? ShadBorder.all(color: border.top.color, width: border.top.width)
          : null,
      shadows: null,
      child: child,
    );
  }

  @override
  Widget createInput({
    Key? key,
    String? initialValue,
    String? placeholder,
    TextEditingController? controller,
    FocusNode? focusNode,
    ValueChanged<String>? onChanged,
    ValueChanged<String>? onSubmitted,
    Widget? leading,
    Widget? trailing,
    bool obscureText = false,
    bool enabled = true,
    bool autofocus = false,
    TextStyle? style,
    EdgeInsetsGeometry? padding,
    List<TextInputFormatter>? inputFormatters,
    TextInputType? keyboardType,
    Object? groupId,
  }) {
    return ShadInput(
      key: key,
      initialValue: initialValue,
      placeholder: placeholder != null ? Text(placeholder) : null,
      controller: controller,
      focusNode: focusNode,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      leading: leading,
      trailing: trailing,
      obscureText: obscureText,
      enabled: enabled,
      autofocus: autofocus,
      style: style,
      padding: padding,
      inputFormatters: inputFormatters,
      keyboardType: keyboardType,
      groupId: groupId,
    );
  }

  @override
  Widget createBadge({
    Key? key,
    required Widget child,
    LyraBadgeVariant variant = LyraBadgeVariant.defaultVariant,
    VoidCallback? onPressed,
    EdgeInsetsGeometry? padding,
  }) {
    switch (variant) {
      case LyraBadgeVariant.defaultVariant:
        return ShadBadge(
          key: key,
          onPressed: onPressed,
          padding: padding,
          child: child,
        );
      case LyraBadgeVariant.secondary:
        return ShadBadge.secondary(
          key: key,
          onPressed: onPressed,
          padding: padding,
          child: child,
        );
      case LyraBadgeVariant.outline:
        return ShadBadge.outline(
          key: key,
          onPressed: onPressed,
          padding: padding,
          child: child,
        );
      case LyraBadgeVariant.destructive:
        return ShadBadge.destructive(
          key: key,
          onPressed: onPressed,
          padding: padding,
          child: child,
        );
      case LyraBadgeVariant.success:
        return Builder(
          key: key,
          builder: (context) {
            final tokens =
                LyraDesignSystemScope.maybeOf(context)?.tokens ??
                LyraThemeTokens.dark();
            return ShadBadge(
              onPressed: onPressed,
              padding: padding,
              backgroundColor: tokens.success,
              foregroundColor: tokens.successForeground,
              child: child,
            );
          },
        );
    }
  }

  @override
  Widget createTable({
    Key? key,
    required List<Widget> headers,
    required List<List<Widget>> rows,
    List<double>? columnWidths,
    ValueChanged<int>? onRowTap,
    EdgeInsetsGeometry? padding,
  }) {
    return ShadTable.list(
      key: key,
      header: headers
          .map(
            (h) => ShadTableCell.header(
              alignment: AlignmentDirectional.centerStart,
              child: h,
            ),
          )
          .toList(),
      onRowTap: onRowTap,
      children: rows
          .map(
            (row) => row
                .map(
                  (cell) => ShadTableCell(
                    alignment: AlignmentDirectional.centerStart,
                    child: cell,
                  ),
                )
                .toList(),
          )
          .toList(),
    );
  }

  @override
  Widget createDialog({
    Key? key,
    Widget? title,
    Widget? description,
    Widget? child,
    List<Widget>? actions,
    VoidCallback? onClose,
    BoxConstraints? constraints,
  }) {
    return ShadDialog(
      key: key,
      title: title,
      description: description,
      constraints: constraints,
      actions: actions ?? const [],
      closeIcon: Builder(
        builder: (dialogContext) => ShadIconButton.ghost(
          icon: const Icon(LucideIcons.x, size: 16),
          width: 20,
          height: 20,
          padding: EdgeInsets.zero,
          onPressed:
              onClose ??
              () {
                final route = ModalRoute.of(dialogContext);
                if (route is PopupRoute && route.isCurrent) {
                  Navigator.maybeOf(dialogContext)?.maybePop();
                }
              },
        ),
      ),
      child: child,
    );
  }

  @override
  Widget createSwitch({
    Key? key,
    required bool value,
    ValueChanged<bool>? onChanged,
    bool enabled = true,
    FocusNode? focusNode,
    bool autofocus = false,
  }) {
    if (autofocus) {
      if (focusNode != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          focusNode.requestFocus();
        });
      } else {
        return _AutofocusSwitchWrapper(
          key: key,
          value: value,
          onChanged: onChanged,
          enabled: enabled,
        );
      }
    }
    return SmoothShadSwitch(
      key: key,
      value: value,
      onChanged: onChanged,
      enabled: enabled,
      focusNode: focusNode,
    );
  }

  @override
  Widget createCheckbox({
    Key? key,
    required bool value,
    bool indeterminate = false,
    ValueChanged<bool>? onChanged,
    bool enabled = true,
    FocusNode? focusNode,
    Widget? label,
    Widget? sublabel,
    EdgeInsetsGeometry? padding,
  }) {
    return Builder(
      builder: (context) {
        final tokens =
            LyraDesignSystemScope.maybeOf(context)?.tokens ??
            LyraThemeTokens.dark();
        final isVisualActive = value || indeterminate;
        final uncheckedBg = tokens.isDark
            ? LyraColors.charcoal700
            : LyraColors.zinc100;
        final borderColor = isVisualActive
            ? tokens.primary
            : (tokens.isDark ? LyraColors.zinc600 : LyraColors.zinc300);

        return ShadCheckbox(
          key: key,
          value: isVisualActive,
          onChanged: onChanged == null
              ? null
              : (nextVal) {
                  // Clicking an indeterminate checkbox transitions to checked (true).
                  onChanged(indeterminate ? true : nextVal);
                },
          enabled: enabled,
          focusNode: focusNode,
          label: label,
          sublabel: sublabel,
          padding: padding,
          color: tokens.primary,
          uncheckedColor: uncheckedBg,
          icon: Icon(
            indeterminate ? LucideIcons.minus : LucideIcons.check,
            size: 12.0,
            color: tokens.primaryForeground,
          ),
          decoration: ShadDecoration(
            border: ShadBorder.all(
              color: borderColor,
              width: 1.0,
              radius: BorderRadius.circular(4.0),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget createTooltip({
    Key? key,
    required Widget child,
    required String message,
    FocusNode? focusNode,
    Duration? waitDuration,
    Duration? showDuration,
    bool excludeFromSemantics = false,
  }) {
    return Tooltip(
      key: key,
      message: message,
      waitDuration: waitDuration,
      showDuration: showDuration,
      excludeFromSemantics: excludeFromSemantics,
      child: child,
    );
  }

  @override
  Widget createSkeleton({
    Key? key,
    double? width,
    double? height,
    BorderRadiusGeometry? borderRadius,
  }) {
    return _ShadSkeleton(
      skeletonKey: key,
      width: width,
      height: height,
      borderRadius: borderRadius,
    );
  }

  @override
  Widget createVirtualTable({
    Key? key,
    required Widget header,
    required int itemCount,
    required IndexedWidgetBuilder itemBuilder,
    double? itemExtent,
    EdgeInsetsGeometry? padding,
    ScrollPhysics? physics,
    ScrollController? scrollController,
  }) {
    return Column(
      key: key,
      children: [
        header,
        Expanded(
          child: ListView.builder(
            controller: scrollController,
            physics: physics,
            padding:
                padding ?? const EdgeInsets.symmetric(vertical: LyraSpacing.xs),
            itemCount: itemCount,
            itemExtent: itemExtent,
            itemBuilder: itemBuilder,
          ),
        ),
      ],
    );
  }
}

class _ShadSkeleton extends StatefulWidget {
  final Key? skeletonKey;
  final double? width;
  final double? height;
  final BorderRadiusGeometry? borderRadius;

  const _ShadSkeleton({
    this.skeletonKey,
    this.width,
    this.height,
    this.borderRadius,
  });

  @override
  State<_ShadSkeleton> createState() => _ShadSkeletonState();
}

class _ShadSkeletonState extends State<_ShadSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    )..repeat(reverse: true);
    _animation = Tween<double>(
      begin: 0.35,
      end: 0.85,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens =
        LyraDesignSystemScope.maybeOf(context)?.tokens ??
        LyraThemeTokens.dark();
    return AnimatedBuilder(
      animation: _animation,
      builder: (context, child) {
        return Container(
          key: widget.skeletonKey,
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            color: tokens.muted.withValues(alpha: _animation.value),
            borderRadius: widget.borderRadius ?? BorderRadius.circular(4.0),
          ),
        );
      },
    );
  }
}

class _AutofocusSwitchWrapper extends StatefulWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool enabled;

  const _AutofocusSwitchWrapper({
    super.key,
    required this.value,
    this.onChanged,
    this.enabled = true,
  });

  @override
  State<_AutofocusSwitchWrapper> createState() =>
      _AutofocusSwitchWrapperState();
}

class _AutofocusSwitchWrapperState extends State<_AutofocusSwitchWrapper> {
  final FocusNode _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _focusNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SmoothShadSwitch(
      value: widget.value,
      onChanged: widget.onChanged,
      enabled: widget.enabled,
      focusNode: _focusNode,
    );
  }
}

class SmoothShadSwitch extends StatefulWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool enabled;
  final FocusNode? focusNode;

  const SmoothShadSwitch({
    super.key,
    required this.value,
    this.onChanged,
    this.enabled = true,
    this.focusNode,
  });

  @override
  State<SmoothShadSwitch> createState() => SmoothShadSwitchState();
}

class SmoothShadSwitchState extends State<SmoothShadSwitch>
    with SingleTickerProviderStateMixin {
  static const Duration _animationDuration = Duration(milliseconds: 200);

  late final AnimationController _controller;
  late final Animation<double> _animation;
  FocusNode? _internalFocusNode;
  bool _disableAnimations = false;

  FocusNode get _effectiveFocusNode =>
      widget.focusNode ?? (_internalFocusNode ??= FocusNode());

  double get animationValue => _animation.value;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: _animationDuration,
      value: widget.value ? 1.0 : 0.0,
    );
    _animation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeInOut,
      reverseCurve: Curves.easeInOut,
    );
    _effectiveFocusNode.addListener(_handleFocusChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (_disableAnimations != disableAnimations) {
      _disableAnimations = disableAnimations;
      _controller.duration = _disableAnimations
          ? Duration.zero
          : _animationDuration;
      if (_disableAnimations) {
        _controller.value = widget.value ? 1.0 : 0.0;
      }
    }
  }

  void _handleFocusChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _animateTo(bool targetValue) {
    if (_disableAnimations) {
      _controller.value = targetValue ? 1.0 : 0.0;
    } else if (targetValue) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  void _handleTap() {
    if (!widget.enabled || widget.onChanged == null) return;
    final nextVal = !widget.value;
    _animateTo(nextVal);
    widget.onChanged!(nextVal);
  }

  @override
  void didUpdateWidget(covariant SmoothShadSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      (oldWidget.focusNode ?? _internalFocusNode)?.removeListener(
        _handleFocusChanged,
      );
      _effectiveFocusNode.addListener(_handleFocusChanged);
    }
    if (_disableAnimations) {
      _controller.value = widget.value ? 1.0 : 0.0;
      return;
    }
    if (oldWidget.value != widget.value) {
      if (widget.value) {
        if (_controller.status != AnimationStatus.forward &&
            _controller.value != 1.0) {
          _controller.forward();
        }
      } else {
        if (_controller.status != AnimationStatus.reverse &&
            _controller.value != 0.0) {
          _controller.reverse();
        }
      }
    } else {
      if (widget.value &&
          (_controller.value != 1.0 ||
              _controller.status == AnimationStatus.reverse)) {
        _controller.forward();
      } else if (!widget.value &&
          (_controller.value != 0.0 ||
              _controller.status == AnimationStatus.forward)) {
        _controller.reverse();
      }
    }
  }

  @override
  void dispose() {
    _effectiveFocusNode.removeListener(_handleFocusChanged);
    _internalFocusNode?.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final checkedColor = theme.colorScheme.primary;
    final uncheckedColor = theme.colorScheme.input;
    final thumbColor = isDark
        ? theme.colorScheme.background
        : const Color(0xFFFFFFFF);

    final tokens =
        LyraDesignSystemScope.maybeOf(context)?.tokens ??
        (isDark ? LyraThemeTokens.dark() : LyraThemeTokens.light());
    final hasFocus = _effectiveFocusNode.hasFocus;

    return Semantics(
      toggled: widget.value,
      enabled: widget.enabled,
      onTap: widget.enabled && widget.onChanged != null ? _handleTap : null,
      child: AnimatedBuilder(
        animation: _animation,
        builder: (context, child) {
          final animValue = _animation.value;
          final baseColor = Color.lerp(
            uncheckedColor,
            checkedColor,
            animValue,
          )!;
          final trackColor = widget.enabled
              ? baseColor
              : baseColor.withValues(alpha: 0.5);

          // Alignment runs from -1.0 (left/off) to 1.0 (right/on)
          final thumbAlignment = Alignment(-1.0 + 2.0 * animValue, 0.0);

          return SizedBox(
            width: 44.0,
            height: 28.0,
            child: Stack(
              alignment: Alignment.center,
              children: [
                // Custom smooth track and gliding thumb with 28px desktop hit target
                GestureDetector(
                  excludeFromSemantics: true,
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.enabled && widget.onChanged != null
                      ? _handleTap
                      : null,
                  child: SizedBox(
                    width: 44.0,
                    height: 28.0,
                    child: Center(
                      child: Container(
                        width: 44.0,
                        height: 24.0,
                        padding: const EdgeInsets.all(2.0),
                        decoration: BoxDecoration(
                          color: trackColor,
                          borderRadius: BorderRadius.circular(12.0),
                          border: hasFocus
                              ? tokens.focusedRingBorder(width: 2.0)
                              : tokens.unfocusedRingBorder(width: 2.0),
                        ),
                        child: Align(
                          alignment: thumbAlignment,
                          child: Container(
                            width: 20.0,
                            height: 20.0,
                            decoration: BoxDecoration(
                              color: thumbColor,
                              shape: BoxShape.circle,
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x1A000000),
                                  blurRadius: 2.0,
                                  offset: Offset(0, 1),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                // Underlying ShadSwitch for focus, shortcuts and test accessibility
                Opacity(
                  opacity: 0.0,
                  alwaysIncludeSemantics: false,
                  child: child,
                ),
              ],
            ),
          );
        },
        child: ShadSwitch(
          value: widget.value,
          onChanged: widget.enabled && widget.onChanged != null
              ? (_) => _handleTap()
              : null,
          enabled: widget.enabled,
          focusNode: _effectiveFocusNode,
          checkedTrackColor: const Color(0x00000000),
          uncheckedTrackColor: const Color(0x00000000),
          thumbColor: const Color(0x00000000),
        ),
      ),
    );
  }
}

EdgeInsetsGeometry _deflatePadding(EdgeInsetsGeometry p, double amount) {
  if (p is EdgeInsets) {
    return EdgeInsets.fromLTRB(
      (p.left - amount).clamp(0.0, double.infinity),
      (p.top - amount).clamp(0.0, double.infinity),
      (p.right - amount).clamp(0.0, double.infinity),
      (p.bottom - amount).clamp(0.0, double.infinity),
    );
  } else if (p is EdgeInsetsDirectional) {
    return EdgeInsetsDirectional.fromSTEB(
      (p.start - amount).clamp(0.0, double.infinity),
      (p.top - amount).clamp(0.0, double.infinity),
      (p.end - amount).clamp(0.0, double.infinity),
      (p.bottom - amount).clamp(0.0, double.infinity),
    );
  }
  return p;
}
