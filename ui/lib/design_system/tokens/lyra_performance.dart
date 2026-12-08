// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// Unified UI performance preset controlling visual fidelity vs. CPU/GPU cost.
enum UiPerformancePreset {
  /// Minimal visual overhead for low-power or older devices.
  low('Low'),

  /// Shorter transitions and lighter effects with crisp layout responsiveness.
  balanced('Balanced'),

  /// Full motion, shadows, translucency, blur, and HiDPI artwork decoding.
  high('High'),

  /// Automatically selected when the user customizes any individual setting.
  custom('Custom');

  final String label;
  const UiPerformancePreset(this.label);

  /// Discrete slider stop index (0 = Low, 1 = Balanced, 2 = High, 3 = Custom).
  int get sliderIndex => index;

  static UiPerformancePreset fromSliderIndex(int index) {
    final clamped = index.clamp(0, UiPerformancePreset.values.length - 1);
    return UiPerformancePreset.values[clamped];
  }

  static UiPerformancePreset fromString(String? value) {
    if (value == null) return UiPerformancePreset.high;
    final normalized = value.trim().toLowerCase();
    for (final preset in UiPerformancePreset.values) {
      if (preset.name.toLowerCase() == normalized) {
        return preset;
      }
    }
    return UiPerformancePreset.high;
  }
}

/// Three-tier elevation shadow quality.
enum UiShadowQuality {
  off('Off'),
  light('Light'),
  full('Full');

  final String label;
  const UiShadowQuality(this.label);

  static UiShadowQuality fromString(String? value) {
    if (value == null) return UiShadowQuality.full;
    final normalized = value.trim().toLowerCase();
    for (final quality in UiShadowQuality.values) {
      if (quality.name.toLowerCase() == normalized) {
        return quality;
      }
    }
    return UiShadowQuality.full;
  }
}

/// Three-tier backdrop blur quality for translucent overlays and context menus.
enum UiBlurQuality {
  off('Off', 0.0),
  light('Light', 6.0),
  high('High', 14.0);

  final String label;
  final double sigma;
  const UiBlurQuality(this.label, this.sigma);

  ui.ImageFilter? get imageFilter => sigma > 0.0
      ? ui.ImageFilter.blur(
          sigmaX: sigma,
          sigmaY: sigma,
          tileMode: ui.TileMode.clamp,
        )
      : null;

  static UiBlurQuality fromString(String? value) {
    if (value == null) return UiBlurQuality.high;
    final normalized = value.trim().toLowerCase();
    for (final quality in UiBlurQuality.values) {
      if (quality.name.toLowerCase() == normalized) {
        return quality;
      }
    }
    return UiBlurQuality.high;
  }
}

/// Normalizes an animation scale value to `[0.0, 2.0]` at 0.1 precision.
double normalizeAnimationScale(double value) {
  if (!value.isFinite) return 1.0;
  final clamped = value.clamp(0.0, 2.0);
  return (clamped * 10.0).round() / 10.0;
}

/// Immutable visual performance configuration injected via [LyraDesignSystemScope].
///
/// Widgets query this object to scale animation durations, drop shadows,
/// surface translucency, backdrop blur, ambient/hover effects, and thumbnail
/// decode resolution consistently across the application.
@immutable
class LyraPerformanceConfig {
  final UiPerformancePreset preset;

  /// Animation duration multiplier in `[0.0, 2.0]` (0.0 = off, 1.0 = standard, 2.0 = slower).
  final double animationScale;
  final UiShadowQuality shadowQuality;
  final UiBlurQuality blurQuality;
  final bool enableTranslucency;
  final bool enableAmbientEffects;
  final bool highResCoverCache;

  const LyraPerformanceConfig({
    this.preset = UiPerformancePreset.high,
    this.animationScale = 1.0,
    this.shadowQuality = UiShadowQuality.full,
    this.blurQuality = UiBlurQuality.high,
    this.enableTranslucency = true,
    this.enableAmbientEffects = true,
    this.highResCoverCache = true,
  });

  const LyraPerformanceConfig.high()
    : preset = UiPerformancePreset.high,
      animationScale = 1.0,
      shadowQuality = UiShadowQuality.full,
      blurQuality = UiBlurQuality.high,
      enableTranslucency = true,
      enableAmbientEffects = true,
      highResCoverCache = true;

  const LyraPerformanceConfig.balanced()
    : preset = UiPerformancePreset.balanced,
      animationScale = 0.5,
      shadowQuality = UiShadowQuality.light,
      blurQuality = UiBlurQuality.light,
      enableTranslucency = true,
      enableAmbientEffects = false,
      highResCoverCache = true;

  const LyraPerformanceConfig.low()
    : preset = UiPerformancePreset.low,
      animationScale = 0.0,
      shadowQuality = UiShadowQuality.off,
      blurQuality = UiBlurQuality.off,
      enableTranslucency = false,
      enableAmbientEffects = false,
      highResCoverCache = false;

  factory LyraPerformanceConfig.fromPreset(UiPerformancePreset preset) {
    switch (preset) {
      case UiPerformancePreset.low:
        return const LyraPerformanceConfig.low();
      case UiPerformancePreset.balanced:
        return const LyraPerformanceConfig.balanced();
      case UiPerformancePreset.high:
      case UiPerformancePreset.custom:
        return const LyraPerformanceConfig.high();
    }
  }

  /// Whether transition animations should run.
  bool get animationsEnabled => animationScale > 0.0;

  /// Whether decorative shadows are enabled at any level.
  bool get enableShadows => shadowQuality != UiShadowQuality.off;

  /// Whether subtle hover scale/pulse micro-interactions should run.
  bool get hoverAnimationsEnabled => animationsEnabled && enableAmbientEffects;

  /// Backdrop blur filter for translucent surfaces (null when opaque or blur off).
  ui.ImageFilter? get backdropFilter =>
      enableTranslucency ? blurQuality.imageFilter : null;

  /// Scales [normal] duration according to [animationScale] and OS accessibility.
  Duration duration(Duration normal, {bool systemDisableAnimations = false}) {
    if (systemDisableAnimations || animationScale <= 0.0) {
      return Duration.zero;
    }
    if (normal == Duration.zero) {
      return Duration.zero;
    }
    final scaledMs = math.max(
      1,
      (normal.inMilliseconds * animationScale).round(),
    );
    return Duration(milliseconds: scaledMs);
  }

  /// Resolves decorative drop shadows according to [shadowQuality].
  List<BoxShadow> shadows(
    List<BoxShadow> fullShadows, {
    List<BoxShadow>? lightShadows,
  }) {
    switch (shadowQuality) {
      case UiShadowQuality.off:
        return const <BoxShadow>[];
      case UiShadowQuality.light:
        if (lightShadows != null) {
          return lightShadows;
        }
        if (fullShadows.isEmpty) {
          return const <BoxShadow>[];
        }
        final first = fullShadows.first;
        return <BoxShadow>[
          BoxShadow(
            color: first.color,
            offset: first.offset,
            blurRadius: first.blurRadius * 0.5,
            spreadRadius: first.spreadRadius,
            blurStyle: first.blurStyle,
          ),
        ];
      case UiShadowQuality.full:
        return fullShadows;
    }
  }

  /// Returns either a translucent or solid opaque surface color.
  Color surfaceColor(Color base, {required double translucentAlpha}) {
    if (!enableTranslucency) {
      return base;
    }
    return base.withValues(alpha: translucentAlpha);
  }

  /// Decode multiplier applied to logical cover dimensions for `cacheWidth`/`cacheHeight`.
  double effectiveCoverScale(double devicePixelRatio) {
    if (!highResCoverCache) {
      return 1.0;
    }
    return devicePixelRatio.clamp(1.0, 2.0);
  }

  LyraPerformanceConfig copyWith({
    UiPerformancePreset? preset,
    double? animationScale,
    UiShadowQuality? shadowQuality,
    UiBlurQuality? blurQuality,
    bool? enableTranslucency,
    bool? enableAmbientEffects,
    bool? highResCoverCache,
  }) {
    return LyraPerformanceConfig(
      preset: preset ?? this.preset,
      animationScale: animationScale != null
          ? normalizeAnimationScale(animationScale)
          : this.animationScale,
      shadowQuality: shadowQuality ?? this.shadowQuality,
      blurQuality: blurQuality ?? this.blurQuality,
      enableTranslucency: enableTranslucency ?? this.enableTranslucency,
      enableAmbientEffects: enableAmbientEffects ?? this.enableAmbientEffects,
      highResCoverCache: highResCoverCache ?? this.highResCoverCache,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is LyraPerformanceConfig &&
        other.preset == preset &&
        other.animationScale == animationScale &&
        other.shadowQuality == shadowQuality &&
        other.blurQuality == blurQuality &&
        other.enableTranslucency == enableTranslucency &&
        other.enableAmbientEffects == enableAmbientEffects &&
        other.highResCoverCache == highResCoverCache;
  }

  @override
  int get hashCode => Object.hash(
    preset,
    animationScale,
    shadowQuality,
    blurQuality,
    enableTranslucency,
    enableAmbientEffects,
    highResCoverCache,
  );
}
