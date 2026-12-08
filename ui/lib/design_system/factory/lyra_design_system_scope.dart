// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../tokens/lyra_performance.dart';
import '../tokens/lyra_tokens.dart';
import 'lyra_design_system_factory.dart';

export '../tokens/lyra_performance.dart';

/// Inherited scope providing access to the current Design System Factory,
/// active theme tokens, visual performance config, and dynamic theme switching.
class LyraDesignSystemScope extends InheritedWidget {
  final LyraDesignSystemFactory factory;
  final LyraThemeTokens tokens;
  final LyraPerformanceConfig performance;
  final ValueNotifier<ThemeMode> themeModeNotifier;

  const LyraDesignSystemScope({
    super.key,
    required this.factory,
    required this.tokens,
    this.performance = const LyraPerformanceConfig.high(),
    required this.themeModeNotifier,
    required super.child,
  });

  /// Access the nearest [LyraDesignSystemScope] ancestor.
  static LyraDesignSystemScope of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<LyraDesignSystemScope>();
    assert(scope != null, 'No LyraDesignSystemScope found in context.');
    return scope!;
  }

  /// Optionally access the nearest [LyraDesignSystemScope] ancestor.
  static LyraDesignSystemScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<LyraDesignSystemScope>();
  }

  /// Toggle between dark and light themes.
  void toggleTheme() {
    if (themeModeNotifier.value == ThemeMode.dark) {
      themeModeNotifier.value = ThemeMode.light;
    } else if (themeModeNotifier.value == ThemeMode.light) {
      themeModeNotifier.value = ThemeMode.dark;
    } else {
      themeModeNotifier.value = tokens.isDark
          ? ThemeMode.light
          : ThemeMode.dark;
    }
  }

  /// Set explicit theme mode.
  void setThemeMode(ThemeMode mode) {
    themeModeNotifier.value = mode;
  }

  @override
  bool updateShouldNotify(LyraDesignSystemScope oldWidget) {
    return factory != oldWidget.factory ||
        tokens != oldWidget.tokens ||
        performance != oldWidget.performance ||
        themeModeNotifier != oldWidget.themeModeNotifier;
  }
}
