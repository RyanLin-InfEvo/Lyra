// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../features/settings/services/preferences_service.dart';
import '../factory/lyra_design_system_scope.dart';
import '../tokens/lyra_tokens.dart';

/// Semantic variants for floating toast notifications.
enum LyraToastVariant { info, success, warning, destructive }

/// A notification item displayed within the [LyraToastStack].
class LyraToast {
  final String id;
  final String title;
  final String? message;
  final String? tag;
  final LyraToastVariant variant;
  final IconData? icon;
  final Duration? duration;
  final bool autoDismiss;
  final DateTime createdAt;
  final VoidCallback? onDismiss;
  bool isDismissing;

  LyraToast({
    String? id,
    required this.title,
    this.message,
    this.tag,
    this.variant = LyraToastVariant.info,
    this.icon,
    this.duration,
    this.autoDismiss = true,
    DateTime? createdAt,
    this.onDismiss,
    this.isDismissing = false,
  }) : id = id ?? DateTime.now().microsecondsSinceEpoch.toString(),
       createdAt = createdAt ?? DateTime.now();
}

/// State controller that manages the queue, auto-dismiss timers, and expanded/collapsed
/// state of TradingView-styled toast notifications.
class LyraToastController extends ChangeNotifier {
  final PreferencesService? preferencesService;
  final List<LyraToast> _toasts = [];
  final Map<String, Timer> _timers = {};
  final Map<String, Duration> _totalDurations = {};
  final Map<String, Duration> _remainingDurations = {};
  final Map<String, DateTime> _timerStartedAt = {};
  final Set<String> _pausedToastIds = {};
  Timer? _dismissAllTimer;
  bool _autoDismiss;
  Duration _defaultDuration;
  bool _showProgressBar;
  bool _isExpanded = false;

  LyraToastController({
    this.preferencesService,
    bool? autoDismiss,
    Duration? defaultDuration,
    bool? showProgressBar,
  }) : _autoDismiss =
           autoDismiss ?? preferencesService?.toastAutoDismiss ?? true,
       _defaultDuration =
           defaultDuration ??
           Duration(seconds: preferencesService?.toastDurationSeconds ?? 10),
       _showProgressBar =
           showProgressBar ?? preferencesService?.toastShowProgressBar ?? true {
    preferencesService?.addListener(_onPreferencesChanged);
  }

  List<LyraToast> get toasts => List.unmodifiable(_toasts);
  bool get isExpanded => _isExpanded;
  bool get isPaused => _pausedToastIds.isNotEmpty;
  bool get autoDismiss => _autoDismiss;
  Duration get defaultDuration => _defaultDuration;
  bool get showProgressBar => _showProgressBar;

  void setShowProgressBar(bool value) {
    if (_showProgressBar == value) return;
    _showProgressBar = value;
    notifyListeners();
  }

  void _onPreferencesChanged() {
    final prefs = preferencesService;
    if (prefs == null) return;

    final newAutoDismiss = prefs.toastAutoDismiss;
    final newDuration = Duration(seconds: prefs.toastDurationSeconds);
    final newShowProgressBar = prefs.toastShowProgressBar;

    if (_autoDismiss != newAutoDismiss ||
        _defaultDuration != newDuration ||
        _showProgressBar != newShowProgressBar) {
      _autoDismiss = newAutoDismiss;
      _defaultDuration = newDuration;
      _showProgressBar = newShowProgressBar;

      if (!_autoDismiss) {
        _cancelAllTimers();
      } else {
        // Restart countdown on active toasts that allow autoDismiss
        for (final toast in _toasts) {
          if (!toast.isDismissing && toast.autoDismiss) {
            final dur =
                _remainingDurations[toast.id] ??
                toast.duration ??
                _defaultDuration;
            _startTimer(toast.id, dur);
          }
        }
      }
      notifyListeners();
    }
  }

  /// Display a new toast notification. Prepend to queue (newest on top).
  void show(LyraToast toast) {
    _toasts.removeWhere((t) => t.id == toast.id);
    _cancelTimer(toast.id);
    _pausedToastIds.remove(toast.id);

    _toasts.insert(0, toast);

    final dur = toast.duration ?? _defaultDuration;
    _totalDurations[toast.id] = dur;
    _remainingDurations[toast.id] = dur;

    if (_autoDismiss && toast.autoDismiss) {
      _startTimer(toast.id, dur);
    }

    notifyListeners();
  }

  /// Convenience method to create and show a toast.
  void showMessage({
    required String title,
    String? message,
    String? tag,
    LyraToastVariant variant = LyraToastVariant.info,
    IconData? icon,
    Duration? duration,
    bool autoDismiss = true,
    VoidCallback? onDismiss,
  }) {
    show(
      LyraToast(
        title: title,
        message: message,
        tag: tag,
        variant: variant,
        icon: icon,
        duration: duration,
        autoDismiss: autoDismiss,
        onDismiss: onDismiss,
      ),
    );
  }

  /// Get total duration for a toast item.
  Duration getTotalDuration(String id) {
    return _totalDurations[id] ?? _defaultDuration;
  }

  /// Get current remaining countdown duration for a toast item.
  Duration getRemainingDuration(String id) {
    if (_pausedToastIds.contains(id)) {
      return _remainingDurations[id] ?? _defaultDuration;
    }
    final started = _timerStartedAt[id];
    final remaining = _remainingDurations[id];
    if (started != null && remaining != null) {
      final elapsed = DateTime.now().difference(started);
      final current = remaining - elapsed;
      return current.isNegative ? Duration.zero : current;
    }
    return _remainingDurations[id] ?? _defaultDuration;
  }

  /// Check whether an individual toast is paused on hover.
  bool isToastPaused(String id) => _pausedToastIds.contains(id);

  /// Pause an individual toast's countdown while hovered.
  void pauseToast(String id) {
    if (_pausedToastIds.contains(id)) return;
    _pausedToastIds.add(id);

    final started = _timerStartedAt[id];
    final remaining = _remainingDurations[id];
    if (started != null && remaining != null) {
      final elapsed = DateTime.now().difference(started);
      final current = remaining - elapsed;
      _remainingDurations[id] = current.isNegative ? Duration.zero : current;
    }
    _cancelTimer(id);
    notifyListeners();
  }

  /// Resume an individual toast's countdown when hover exits.
  void resumeToast(String id) {
    if (!_pausedToastIds.remove(id)) return;
    if (!_autoDismiss) return;

    final remaining = _remainingDurations[id] ?? _defaultDuration;
    if (remaining > const Duration(milliseconds: 50)) {
      _startTimer(id, remaining);
    } else {
      dismiss(id);
    }
    notifyListeners();
  }

  /// Pause all active timers.
  void pauseTimers() {
    for (final toast in _toasts) {
      pauseToast(toast.id);
    }
  }

  /// Resume all active timers with each toast's remaining duration.
  void resumeTimers() {
    for (final toast in _toasts) {
      resumeToast(toast.id);
    }
  }

  /// Dismiss an individual toast by ID.
  /// If [immediate] is true, deletes synchronously from queue without exit animation.
  void dismiss(String id, {bool immediate = false}) {
    _cancelTimer(id);
    _totalDurations.remove(id);
    _remainingDurations.remove(id);
    _timerStartedAt.remove(id);
    _pausedToastIds.remove(id);

    final idx = _toasts.indexWhere((t) => t.id == id);
    if (idx == -1) return;

    if (immediate || !hasListeners) {
      final toast = _toasts.removeAt(idx);
      toast.onDismiss?.call();
      if (_toasts.length <= 1) {
        _isExpanded = false;
      }
      notifyListeners();
      return;
    }

    final toast = _toasts[idx];
    if (toast.isDismissing) return;
    toast.isDismissing = true;
    notifyListeners();

    // Fallback timer in case the widget unmounted before finishing reverse animation
    _timers['exit_$id'] = Timer(const Duration(milliseconds: 250), () {
      _timers.remove('exit_$id');
      final removeIdx = _toasts.indexWhere((t) => t.id == id);
      if (removeIdx != -1) {
        final removed = _toasts.removeAt(removeIdx);
        removed.onDismiss?.call();
      }
      if (_toasts.length <= 1) {
        _isExpanded = false;
      }
      notifyListeners();
    });
  }

  /// Dismiss all active notifications at once.
  void dismissAll({bool immediate = false}) {
    _cancelAllTimers();
    _totalDurations.clear();
    _remainingDurations.clear();
    _timerStartedAt.clear();
    _pausedToastIds.clear();

    if (_toasts.isEmpty) return;

    if (immediate || !hasListeners) {
      for (final toast in _toasts) {
        toast.onDismiss?.call();
      }
      _toasts.clear();
      _isExpanded = false;
      notifyListeners();
      return;
    }

    for (final toast in _toasts) {
      toast.isDismissing = true;
    }
    notifyListeners();

    _dismissAllTimer = Timer(const Duration(milliseconds: 250), () {
      _dismissAllTimer = null;
      for (final toast in _toasts) {
        toast.onDismiss?.call();
      }
      _toasts.clear();
      _isExpanded = false;
      notifyListeners();
    });
  }

  /// Toggle between collapsed stacked-deck and expanded list views.
  void toggleExpanded() {
    _isExpanded = !_isExpanded;
    notifyListeners();
  }

  /// Explicitly set the expanded state.
  void setExpanded(bool expanded) {
    if (_isExpanded != expanded) {
      _isExpanded = expanded;
      notifyListeners();
    }
  }

  void _startTimer(String id, Duration duration) {
    _cancelTimer(id);
    _timerStartedAt[id] = DateTime.now();
    _remainingDurations[id] = duration;

    _timers[id] = Timer(duration, () {
      dismiss(id);
    });
  }

  void _cancelTimer(String id) {
    _timers.remove(id)?.cancel();
  }

  void _cancelAllTimers() {
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    _dismissAllTimer?.cancel();
    _dismissAllTimer = null;
  }

  @override
  void dispose() {
    preferencesService?.removeListener(_onPreferencesChanged);
    _cancelAllTimers();
    super.dispose();
  }
}

/// Scope inherited widget exposing [LyraToastController] to ancestor widgets.
class LyraToastScope extends InheritedNotifier<LyraToastController> {
  const LyraToastScope({
    super.key,
    required LyraToastController controller,
    required super.child,
  }) : super(notifier: controller);

  static LyraToastController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<LyraToastScope>();
    assert(scope != null, 'No LyraToastScope found in context');
    return scope!.notifier!;
  }

  static LyraToastController? maybeOf(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<LyraToastScope>();
    return scope?.notifier;
  }
}

/// Convenience facade for triggering Lyra toast notifications.
class LyraToaster {
  const LyraToaster._();

  static LyraToastController of(BuildContext context) =>
      LyraToastScope.of(context);

  static LyraToastController? maybeOf(BuildContext context) =>
      LyraToastScope.maybeOf(context);

  static void show(
    BuildContext context, {
    required String title,
    String? message,
    String? tag,
    LyraToastVariant variant = LyraToastVariant.info,
    IconData? icon,
    Duration? duration,
    bool autoDismiss = true,
    VoidCallback? onDismiss,
  }) {
    final controller = maybeOf(context);
    controller?.showMessage(
      title: title,
      message: message,
      tag: tag,
      variant: variant,
      icon: icon,
      duration: duration,
      autoDismiss: autoDismiss,
      onDismiss: onDismiss,
    );
  }
}

List<BoxShadow> _resolveToastShadows(
  LyraThemeTokens tokens, {
  bool isDeckLayer = false,
  LyraPerformanceConfig performance = const LyraPerformanceConfig.high(),
}) {
  if (!performance.enableShadows) {
    return const <BoxShadow>[];
  }
  final List<BoxShadow> resolved;
  if (!tokens.isDark) {
    if (isDeckLayer) {
      resolved = [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.04),
          blurRadius: 6.0,
          offset: const Offset(0, 2),
        ),
      ];
    } else {
      resolved = [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.06),
          blurRadius: 10.0,
          offset: const Offset(0, 3),
        ),
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.03),
          blurRadius: 3.0,
          offset: const Offset(0, 1),
        ),
      ];
    }
  } else if (isDeckLayer) {
    resolved = [
      BoxShadow(
        color: Colors.black.withValues(alpha: 0.22),
        blurRadius: 6.0,
        offset: const Offset(0, 2),
      ),
    ];
  } else {
    resolved = [
      BoxShadow(
        color: Colors.black.withValues(alpha: 0.32),
        blurRadius: 10.0,
        offset: const Offset(0, 3),
      ),
    ];
  }
  return performance.shadows(resolved);
}

/// TradingView-style stacked / expandable toast notification overlay.
class LyraToastStack extends StatelessWidget {
  static const double _shadowHorizontalInset = 16.0;
  static const double _shadowTopInset = 14.0;
  static const double _shadowBottomInset = 20.0;
  static const double _collapsedBottomInset = 20.0;
  static const double _expandedCardSpacing = 12.0;

  @visibleForTesting
  static ({List<Color> colors, List<double> stops}) buildScrollFadeGradient({
    required bool fadeTop,
    required bool fadeBottom,
    required double height,
    double fadeEdgeHeight = 16.0,
  }) {
    if (!fadeTop && !fadeBottom) {
      return (
        colors: const [Colors.white, Colors.white],
        stops: const [0.0, 1.0],
      );
    }
    final fadeFraction = height > 0
        ? (fadeEdgeHeight / height).clamp(0.0, 0.45)
        : 0.0;
    return (
      colors: [
        if (fadeTop) Colors.transparent else Colors.white,
        if (fadeTop) Colors.white,
        if (fadeBottom) Colors.white,
        if (fadeBottom) Colors.transparent else Colors.white,
      ],
      stops: [
        0.0,
        if (fadeTop) fadeFraction,
        if (fadeBottom) 1.0 - fadeFraction,
        1.0,
      ],
    );
  }

  /// Maximum logical width for the toast stack on wide viewports.
  final double maxWidth;

  const LyraToastStack({super.key, this.maxWidth = 420.0});

  @override
  Widget build(BuildContext context) {
    final controller = LyraToastScope.maybeOf(context);
    if (controller == null) return const SizedBox.shrink();

    final toasts = controller.toasts;
    if (toasts.isEmpty) return const SizedBox.shrink();

    final tokens = LyraDesignSystemScope.of(context).tokens;
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final effectiveWidth = math.max(
      180.0,
      math.min(maxWidth, viewportWidth - 40.0),
    );

    return SizedBox(
      width: effectiveWidth,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header Bar (Show more/less & Dismiss All) if multiple toasts exist
          if (toasts.length > 1)
            _buildHeaderBar(context, controller, tokens, toasts.length),

          // Content: Either collapsed deck of cards or expanded vertical list
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment.bottomCenter,
            child: controller.isExpanded
                ? _buildExpandedList(context, controller, tokens, toasts)
                : _buildCollapsedDeck(context, controller, tokens, toasts),
          ),
        ],
      ),
    );
  }

  Widget _buildHeaderBar(
    BuildContext context,
    LyraToastController controller,
    LyraThemeTokens tokens,
    int count,
  ) {
    final isExpanded = controller.isExpanded;
    final label = isExpanded ? 'Show less' : 'Show more';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: _shadowHorizontalInset),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          // Expand / Collapse toggle button with badge
          GestureDetector(
            key: const Key('toast_stack_toggle_button'),
            onTap: controller.toggleExpanded,
            behavior: HitTestBehavior.opaque,
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 8.0,
                vertical: 3.0,
              ),
              decoration: BoxDecoration(
                color: tokens.card,
                borderRadius: BorderRadius.circular(12.0),
                border: Border.all(color: tokens.border, width: 1.0),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: LyraTypography.small(tokens).copyWith(
                      fontSize: 12.0,
                      fontWeight: FontWeight.w500,
                      color: tokens.text,
                    ),
                  ),
                  const SizedBox(width: 6.0),
                  Container(
                    width: 16.0,
                    height: 16.0,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(9.0),
                      color: tokens.primary.withValues(alpha: 0.15),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      // number of toasts
                      '$count',
                      style: LyraTypography.small(tokens).copyWith(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: tokens.primary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6.0),
          // Dismiss All button
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              key: const Key('toast_stack_dismiss_all_button'),
              behavior: HitTestBehavior.opaque,
              onTap: () => controller.dismissAll(),
              child: Container(
                width: 24.0,
                height: 24.0,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(4.0),
                  color: Colors.transparent,
                ),
                child: Icon(LucideIcons.x, size: 13.0, color: tokens.textMuted),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCollapsedDeck(
    BuildContext context,
    LyraToastController controller,
    LyraThemeTokens tokens,
    List<LyraToast> toasts,
  ) {
    final frontToast = toasts.first;
    final hasSecond = toasts.length > 1;
    final hasThird = toasts.length > 2;

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        _shadowHorizontalInset,
        _shadowTopInset,
        _shadowHorizontalInset,
        _collapsedBottomInset,
      ),
      child: Stack(
        alignment: Alignment.bottomCenter,
        clipBehavior: Clip.none,
        children: [
          // Layer 3 (deepest deck card)
          if (hasThird)
            Positioned(
              left: 12.0,
              right: 12.0,
              bottom: -8.0,
              child: _buildDummyDeckCard(tokens),
            ),

          // Layer 2 (middle deck card)
          if (hasSecond)
            Positioned(
              left: 6.0,
              right: 6.0,
              bottom: -4.0,
              child: _buildDummyDeckCard(tokens),
            ),

          // Layer 1 (frontmost card with entrance/exit animation & dismissible)
          _AnimatedToastCard(
            key: ValueKey('deck_${frontToast.id}'),
            toast: frontToast,
            controller: controller,
            onDismiss: ({bool immediate = false}) =>
                controller.dismiss(frontToast.id, immediate: immediate),
          ),
        ],
      ),
    );
  }

  Widget _buildDummyDeckCard(LyraThemeTokens tokens) {
    return Builder(
      builder: (context) {
        final perf =
            LyraDesignSystemScope.maybeOf(context)?.performance ??
            const LyraPerformanceConfig.high();
        return Container(
          height: 48.0,
          decoration: BoxDecoration(
            color: perf.surfaceColor(
              tokens.card,
              translucentAlpha: tokens.isDark ? 0.85 : 0.96,
            ),
            borderRadius: BorderRadius.circular(8.0),
            border: Border.all(color: tokens.border, width: 1.0),
            boxShadow: _resolveToastShadows(
              tokens,
              isDeckLayer: true,
              performance: perf,
            ),
          ),
        );
      },
    );
  }

  Widget _buildExpandedList(
    BuildContext context,
    LyraToastController controller,
    LyraThemeTokens tokens,
    List<LyraToast> toasts,
  ) {
    return _ExpandedToastScrollView(
      padding: const EdgeInsets.fromLTRB(
        _shadowHorizontalInset,
        _shadowTopInset,
        _shadowHorizontalInset,
        _shadowBottomInset,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (int i = toasts.length - 1; i >= 0; i--) ...[
            _AnimatedToastCard(
              key: ValueKey('list_${toasts[i].id}'),
              toast: toasts[i],
              controller: controller,
              onDismiss: ({bool immediate = false}) =>
                  controller.dismiss(toasts[i].id, immediate: immediate),
            ),
            if (i > 0) const SizedBox(height: _expandedCardSpacing),
          ],
        ],
      ),
    );
  }
}

class _ExpandedToastScrollView extends StatefulWidget {
  final EdgeInsetsGeometry padding;
  final Widget child;

  const _ExpandedToastScrollView({required this.padding, required this.child});

  @override
  State<_ExpandedToastScrollView> createState() =>
      _ExpandedToastScrollViewState();
}

class _ExpandedToastScrollViewState extends State<_ExpandedToastScrollView> {
  static const double _maxHeight = 400.0;
  static const double _fadeEdgeHeight = 16.0;

  late final ScrollController _scrollController;
  bool _fadeTop = false;
  bool _fadeBottom = false;
  bool _pendingFadeSync = false;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController()..addListener(_handleScrollChanged);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_handleScrollChanged);
    _scrollController.dispose();
    super.dispose();
  }

  void _handleScrollChanged() {
    if (!_scrollController.hasClients ||
        !_scrollController.position.hasContentDimensions) {
      return;
    }
    _syncFadeFromMetrics(_scrollController.position);
  }

  bool _handleScrollMetricsNotification(
    ScrollMetricsNotification notification,
  ) {
    if (notification.depth != 0) return false;
    _syncFadeFromMetrics(notification.metrics);
    return false;
  }

  void _syncFadeFromMetrics(ScrollMetrics metrics) {
    // With reverse: true, extentAfter overflows above the top edge and
    // extentBefore overflows below the bottom edge.
    final nextFadeTop = metrics.extentAfter > 0.5;
    final nextFadeBottom = metrics.extentBefore > 0.5;
    if (nextFadeTop == _fadeTop && nextFadeBottom == _fadeBottom) return;

    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_pendingFadeSync) return;
      _pendingFadeSync = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _pendingFadeSync = false;
        if (!mounted) return;
        if (_scrollController.hasClients &&
            _scrollController.position.hasContentDimensions) {
          final current = _scrollController.position;
          final resolvedTop = current.extentAfter > 0.5;
          final resolvedBottom = current.extentBefore > 0.5;
          if (resolvedTop != _fadeTop || resolvedBottom != _fadeBottom) {
            setState(() {
              _fadeTop = resolvedTop;
              _fadeBottom = resolvedBottom;
            });
          }
        }
      });
      return;
    }

    setState(() {
      _fadeTop = nextFadeTop;
      _fadeBottom = nextFadeBottom;
    });
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight = math.min(
      _maxHeight,
      math.max(120.0, MediaQuery.sizeOf(context).height - 140.0),
    );
    final hasOverflowFade = _fadeTop || _fadeBottom;

    final scrollView = ShaderMask(
      blendMode: hasOverflowFade ? BlendMode.dstIn : BlendMode.dst,
      shaderCallback: (Rect bounds) {
        final gradient = LyraToastStack.buildScrollFadeGradient(
          fadeTop: _fadeTop,
          fadeBottom: _fadeBottom,
          height: bounds.height,
          fadeEdgeHeight: _fadeEdgeHeight,
        );
        return LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: gradient.colors,
          stops: gradient.stops,
        ).createShader(bounds);
      },
      child: SingleChildScrollView(
        controller: _scrollController,
        reverse: true, // Newest at bottom
        padding: widget.padding,
        child: widget.child,
      ),
    );

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: _handleScrollMetricsNotification,
        child: scrollView,
      ),
    );
  }
}

typedef ToastDismissCallback = void Function({bool immediate});

/// Animated wrapper delivering smooth slide & fade entrance and exit transitions,
/// horizontal swipe-to-dismiss, and per-toast countdown progress visualization.
class _AnimatedToastCard extends StatefulWidget {
  final LyraToast toast;
  final LyraToastController controller;
  final ToastDismissCallback onDismiss;

  const _AnimatedToastCard({
    required super.key,
    required this.toast,
    required this.controller,
    required this.onDismiss,
  });

  @override
  State<_AnimatedToastCard> createState() => _AnimatedToastCardState();
}

class _AnimatedToastCardState extends State<_AnimatedToastCard>
    with TickerProviderStateMixin {
  late final AnimationController _animController;
  late final AnimationController _progressController;
  late final Animation<double> _fadeAnimation;
  late final Animation<Offset> _slideAnimation;
  late final Animation<double> _scaleAnimation;
  bool _dismissTriggered = false;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      reverseDuration: const Duration(milliseconds: 180),
    );

    final curved = CurvedAnimation(
      parent: _animController,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );

    _fadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(curved);
    _slideAnimation = Tween<Offset>(
      begin: const Offset(0.0, 0.2),
      end: Offset.zero,
    ).animate(curved);
    _scaleAnimation = Tween<double>(begin: 0.94, end: 1.0).animate(curved);

    _animController.forward();

    // Progress line countdown animation
    final total = widget.controller.getTotalDuration(widget.toast.id);
    _progressController = AnimationController(vsync: this, duration: total);

    _syncProgressAnimation();
  }

  void _syncProgressAnimation() {
    if (!widget.controller.autoDismiss ||
        !widget.toast.autoDismiss ||
        !widget.controller.showProgressBar) {
      _progressController.stop();
      return;
    }

    final total = widget.controller.getTotalDuration(widget.toast.id);
    final remaining = widget.controller.getRemainingDuration(widget.toast.id);
    final totalMs = math.max(total.inMilliseconds, 1);
    final remainingMs = math.max(remaining.inMilliseconds, 0);

    final currentProgress = (1.0 - (remainingMs / totalMs)).clamp(0.0, 1.0);
    _progressController.value = currentProgress;

    if (!widget.controller.isToastPaused(widget.toast.id) && remainingMs > 0) {
      _progressController.animateTo(
        1.0,
        duration: Duration(milliseconds: remainingMs),
        curve: Curves.linear,
      );
    } else {
      _progressController.stop();
    }
  }

  @override
  void didUpdateWidget(covariant _AnimatedToastCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.toast.isDismissing && !_dismissTriggered) {
      _dismissTriggered = true;
      _animController.reverse().then((_) {
        if (mounted) {
          widget.onDismiss(immediate: true);
        }
      });
    } else {
      _syncProgressAnimation();
    }
  }

  void _handleManualDismiss() {
    if (_dismissTriggered) return;
    _dismissTriggered = true;
    _animController.reverse().then((_) {
      if (mounted) {
        widget.onDismiss(immediate: true);
      }
    });
  }

  @override
  void dispose() {
    _animController.dispose();
    _progressController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final showProgress =
        widget.controller.autoDismiss &&
        widget.toast.autoDismiss &&
        widget.controller.showProgressBar;

    return MouseRegion(
      onEnter: (_) {
        widget.controller.pauseToast(widget.toast.id);
        _progressController.stop();
      },
      onExit: (_) {
        widget.controller.resumeToast(widget.toast.id);
        _syncProgressAnimation();
      },
      child: FadeTransition(
        opacity: _fadeAnimation,
        child: SlideTransition(
          position: _slideAnimation,
          child: ScaleTransition(
            scale: _scaleAnimation,
            child: Dismissible(
              key: ValueKey('dismissible_${widget.toast.id}'),
              direction: DismissDirection.horizontal,
              onDismissed: (_) {
                _dismissTriggered = true;
                widget.onDismiss(immediate: true);
              },
              child: LyraToastCard(
                toast: widget.toast,
                onDismiss: _handleManualDismiss,
                progressAnimation: showProgress ? _progressController : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// An individual toast notification card styled after TradingView notifications.
class LyraToastCard extends StatefulWidget {
  final LyraToast toast;
  final VoidCallback onDismiss;
  final Animation<double>? progressAnimation;

  const LyraToastCard({
    super.key,
    required this.toast,
    required this.onDismiss,
    this.progressAnimation,
  });

  @override
  State<LyraToastCard> createState() => _LyraToastCardState();
}

class _LyraToastCardState extends State<LyraToastCard> {
  bool _isCloseHovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final (icon, iconColor, iconBg) = _resolveVariantStyle(tokens);

    return Container(
      key: Key('toast_card_${widget.toast.id}'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: BorderRadius.circular(8.0),
        border: Border.all(color: tokens.border, width: 1.0),
        boxShadow: _resolveToastShadows(
          tokens,
          performance:
              LyraDesignSystemScope.maybeOf(context)?.performance ??
              const LyraPerformanceConfig.high(),
        ),
      ),
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 12.0,
              vertical: 10.0,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Left Status Icon Pill / Badge
                Container(
                  width: 28.0,
                  height: 28.0,
                  decoration: BoxDecoration(
                    color: iconBg,
                    borderRadius: BorderRadius.circular(6.0),
                  ),
                  alignment: Alignment.center,
                  child: Icon(
                    widget.toast.icon ?? icon,
                    size: 15.0,
                    color: iconColor,
                  ),
                ),
                const SizedBox(width: 10.0),

                // Middle Column: Title & Message / Tag
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        // Title
                        widget.toast.title,
                        style: LyraTypography.small(tokens).copyWith(
                          fontWeight: FontWeight.w600,
                          color: tokens.text,
                          fontSize: 13.0,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (widget.toast.tag != null ||
                          widget.toast.message != null) ...[
                        const SizedBox(height: 4.0),
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8.0,
                          runSpacing: 6.0,
                          children: [
                            if (widget.toast.tag != null)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6.0,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: tokens.secondary.withValues(
                                    alpha: 0.7,
                                  ),
                                  borderRadius: BorderRadius.circular(4.0),
                                  border: Border.all(
                                    color: tokens.border.withValues(alpha: 0.5),
                                    width: 0.5,
                                  ),
                                ),
                                child: Text(
                                  // Tag
                                  widget.toast.tag!,
                                  style:
                                      LyraTypography.mono(
                                        tokens,
                                        fontSize: 11,
                                      ).copyWith(
                                        color: tokens.text,
                                        fontWeight: FontWeight.w500,
                                      ),
                                ),
                              ),
                            if (widget.toast.message != null)
                              Text(
                                widget.toast.message!,
                                style: LyraTypography.muted(tokens).copyWith(
                                  fontSize: 11.8,
                                  height: 1.35,
                                  color: tokens.isDark
                                      ? tokens.text.withValues(alpha: 0.85)
                                      : tokens.textMuted,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8.0),

                // Right Close Button (✕) with dedicated hover & tap detection
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  onEnter: (_) => setState(() => _isCloseHovered = true),
                  onExit: (_) => setState(() => _isCloseHovered = false),
                  child: GestureDetector(
                    key: Key('toast_dismiss_${widget.toast.id}'),
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onDismiss,
                    child: Container(
                      width: 24.0,
                      height: 24.0,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(4.0),
                        color: _isCloseHovered
                            ? tokens.text.withValues(alpha: 0.08)
                            : Colors.transparent,
                      ),
                      child: Icon(
                        LucideIcons.x,
                        size: 13.0,
                        color: _isCloseHovered ? tokens.text : tokens.textMuted,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Bottom Countdown Progress Line
          if (widget.progressAnimation != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: AnimatedBuilder(
                animation: widget.progressAnimation!,
                builder: (context, _) {
                  final remainingFactor =
                      (1.0 - widget.progressAnimation!.value).clamp(0.0, 1.0);
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: remainingFactor,
                      child: Container(
                        height: 1.4,
                        color: tokens.text.withValues(alpha: 0.75),
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  (IconData, Color, Color) _resolveVariantStyle(LyraThemeTokens tokens) {
    switch (widget.toast.variant) {
      case LyraToastVariant.success:
        return (
          LucideIcons.check,
          tokens.success,
          tokens.success.withValues(alpha: 0.15),
        );
      case LyraToastVariant.destructive:
        return (
          LucideIcons.alertCircle,
          tokens.destructive,
          tokens.destructive.withValues(alpha: 0.15),
        );
      case LyraToastVariant.warning:
        return (
          LucideIcons.triangleAlert,
          tokens.warning,
          tokens.warning.withValues(alpha: 0.15),
        );
      case LyraToastVariant.info:
        return (
          LucideIcons.info,
          tokens.primary,
          tokens.primary.withValues(alpha: 0.15),
        );
    }
  }
}
