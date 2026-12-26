// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:ui/core/bridge/bridge.dart';
import 'package:ui/core/models/waveform_data.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/features/albums/albums_view.dart';
import 'package:ui/features/cas_pool/cas_view.dart';
import 'package:ui/features/common/context_menu_coordinator.dart';
import 'package:ui/features/common/entity_context_menu.dart';
import 'package:ui/features/player/views/components/waveform_scrubber.dart';
import 'package:ui/features/settings/services/preferences_service.dart';
import 'package:ui/features/settings/settings_view.dart';
import 'package:ui/main.dart';
import 'package:ui/widgets/lyra_local_image.dart';

Widget _wrapWithLyraScope(
  Widget child, {
  LyraPerformanceConfig performance = const LyraPerformanceConfig.high(),
}) {
  final tokens = LyraThemeTokens.dark();
  final themeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
  return ShadApp(
    home: ShadTheme(
      data: ShadThemeData(
        brightness: Brightness.dark,
        colorScheme: const ShadZincColorScheme.dark(),
      ),
      child: LyraDesignSystemScope(
        factory: const ShadcnFactory(),
        tokens: tokens,
        performance: performance,
        themeModeNotifier: themeNotifier,
        child: Scaffold(body: child),
      ),
    ),
  );
}

void main() {
  group('LyraPerformanceConfig', () {
    test('presets map to expected visual fidelity and helper outputs', () {
      const high = LyraPerformanceConfig.high();
      const balanced = LyraPerformanceConfig.balanced();
      const low = LyraPerformanceConfig.low();

      expect(high.preset, UiPerformancePreset.high);
      expect(high.animationScale, 1.0);
      expect(high.shadowQuality, UiShadowQuality.full);
      expect(high.blurQuality, UiBlurQuality.high);
      expect(high.enableShadows, isTrue);
      expect(high.enableTranslucency, isTrue);
      expect(high.backdropFilter, isNotNull);
      expect(high.enableAmbientEffects, isTrue);
      expect(high.highResCoverCache, isTrue);
      expect(
        high.duration(const Duration(milliseconds: 200)),
        const Duration(milliseconds: 200),
      );
      expect(
        high.duration(
          const Duration(milliseconds: 200),
          systemDisableAnimations: true,
        ),
        Duration.zero,
      );
      expect(high.effectiveCoverScale(2.0), 2.0);

      expect(balanced.preset, UiPerformancePreset.balanced);
      expect(balanced.animationScale, 0.5);
      expect(balanced.shadowQuality, UiShadowQuality.light);
      expect(balanced.blurQuality, UiBlurQuality.light);
      expect(balanced.enableShadows, isTrue);
      expect(balanced.enableTranslucency, isTrue);
      expect(balanced.backdropFilter, isNotNull);
      expect(balanced.enableAmbientEffects, isFalse);
      expect(balanced.highResCoverCache, isTrue);
      expect(
        balanced.duration(const Duration(milliseconds: 200)),
        const Duration(milliseconds: 100),
      );
      final balancedShadows = balanced.shadows(const [
        BoxShadow(color: Colors.black, blurRadius: 16.0),
        BoxShadow(color: Colors.black, blurRadius: 6.0),
      ]);
      expect(balancedShadows.length, 1);
      expect(balancedShadows.first.blurRadius, 8.0);

      // Slower 2.0x animation scale doubles duration.
      final slower = high.copyWith(animationScale: 1.76);
      expect(slower.animationScale, 1.8);
      expect(
        slower.duration(const Duration(milliseconds: 100)),
        const Duration(milliseconds: 180),
      );

      expect(low.preset, UiPerformancePreset.low);
      expect(low.animationScale, 0.0);
      expect(low.shadowQuality, UiShadowQuality.off);
      expect(low.blurQuality, UiBlurQuality.off);
      expect(low.enableShadows, isFalse);
      expect(low.enableTranslucency, isFalse);
      expect(low.backdropFilter, isNull);
      expect(low.enableAmbientEffects, isFalse);
      expect(low.highResCoverCache, isFalse);
      expect(low.duration(const Duration(milliseconds: 200)), Duration.zero);
      expect(
        low.shadows(const [BoxShadow(color: Colors.black, blurRadius: 12.0)]),
        isEmpty,
      );
      expect(
        low.surfaceColor(const Color(0xFF1B1B1B), translucentAlpha: 0.9),
        const Color(0xFF1B1B1B),
      );
      expect(low.effectiveCoverScale(2.0), 1.0);
    });
  });

  group('PreferencesService UI performance settings', () {
    test(
      'InMemoryPreferencesService presets cascade and individual edits switch to Custom',
      () async {
        final prefs = InMemoryPreferencesService();
        expect(prefs.uiPerformancePreset, UiPerformancePreset.high);
        expect(prefs.uiAnimationScale, 1.0);
        expect(prefs.uiShadowQuality, UiShadowQuality.full);
        expect(prefs.uiBlurQuality, UiBlurQuality.high);

        await prefs.setUiPerformancePreset(UiPerformancePreset.low);
        expect(prefs.uiPerformancePreset, UiPerformancePreset.low);
        expect(prefs.uiAnimationScale, 0.0);
        expect(prefs.uiShadowQuality, UiShadowQuality.off);
        expect(prefs.uiBlurQuality, UiBlurQuality.off);
        expect(prefs.uiEnableTranslucency, isFalse);
        expect(prefs.uiEnableAmbientEffects, isFalse);
        expect(prefs.uiHighResCoverCache, isFalse);

        // Tweaking any individual option automatically moves preset to Custom.
        await prefs.setUiShadowQuality(UiShadowQuality.light);
        expect(prefs.uiPerformancePreset, UiPerformancePreset.custom);
        expect(prefs.uiShadowQuality, UiShadowQuality.light);
        expect(prefs.uiEnableTranslucency, isFalse);

        // Selecting Balanced overrides all individual options again.
        await prefs.setUiPerformancePreset(UiPerformancePreset.balanced);
        expect(prefs.uiPerformancePreset, UiPerformancePreset.balanced);
        expect(prefs.uiAnimationScale, 0.5);
        expect(prefs.uiShadowQuality, UiShadowQuality.light);
        expect(prefs.uiBlurQuality, UiBlurQuality.light);
        expect(prefs.uiEnableTranslucency, isTrue);
        expect(prefs.uiEnableAmbientEffects, isFalse);
        expect(prefs.uiHighResCoverCache, isTrue);

        // Selecting Custom directly preserves current individual options.
        await prefs.setUiPerformancePreset(UiPerformancePreset.custom);
        expect(prefs.uiPerformancePreset, UiPerformancePreset.custom);
        expect(prefs.uiAnimationScale, 0.5);
        expect(prefs.uiShadowQuality, UiShadowQuality.light);
        expect(prefs.uiBlurQuality, UiBlurQuality.light);
      },
    );

    test(
      'SharedPreferencesService persists performance preset and individual options',
      () async {
        SharedPreferences.setMockInitialValues({});
        final rawPrefs = await SharedPreferences.getInstance();
        final service1 = SharedPreferencesService(rawPrefs);

        await service1.setUiPerformancePreset(UiPerformancePreset.low);
        await service1.setUiBlurQuality(UiBlurQuality.light);
        await service1.setUiAnimationScale(1.4);

        final service2 = SharedPreferencesService(rawPrefs);
        expect(service2.uiPerformancePreset, UiPerformancePreset.custom);
        expect(service2.uiAnimationScale, 1.4);
        expect(service2.uiShadowQuality, UiShadowQuality.off);
        expect(service2.uiBlurQuality, UiBlurQuality.light);
        expect(service2.uiEnableTranslucency, isFalse);
        expect(service2.uiEnableAmbientEffects, isFalse);
        expect(service2.uiHighResCoverCache, isFalse);
      },
    );
  });

  group('SettingsView Performance Section', () {
    testWidgets(
      'displays Performance section in sidebar with top preset slider and individual toggles',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final prefs = InMemoryPreferencesService();
        await tester.pumpWidget(
          _wrapWithLyraScope(SettingsView(preferencesService: prefs)),
        );
        await tester.pumpAndSettle();

        // Tap Performance in the Settings left sidebar.
        final perfNav = find.text('Performance');
        expect(perfNav, findsOneWidget);
        await tester.tap(perfNav);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('performance_preset_slider')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('performance_active_preset_label')),
            matching: find.text('High'),
          ),
          findsOneWidget,
        );

        // Tap "Low" preset step -> cascades to all individual toggles.
        await tester.tap(
          find.byKey(const ValueKey('performance_preset_step_low')),
        );
        await tester.pumpAndSettle();
        expect(prefs.uiPerformancePreset, UiPerformancePreset.low);
        expect(prefs.uiShadowQuality, UiShadowQuality.off);
        expect(prefs.uiBlurQuality, UiBlurQuality.off);
        expect(prefs.uiEnableTranslucency, isFalse);
        expect(prefs.uiAnimationScale, 0.0);

        // Adjust an individual option (Shadows -> Light) -> top slider automatically moves to Custom.
        final lightShadowBtn = find
            .byKey(const ValueKey('performance_shadow_quality_light'))
            .first;
        await tester.ensureVisible(lightShadowBtn);
        await tester.tap(lightShadowBtn);
        await tester.pumpAndSettle();
        expect(prefs.uiShadowQuality, UiShadowQuality.light);
        expect(prefs.uiPerformancePreset, UiPerformancePreset.custom);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('performance_active_preset_label')),
            matching: find.text('Custom'),
          ),
          findsOneWidget,
        );

        // Adjust Backdrop Blur -> High -> stays Custom.
        final highBlurBtn = find
            .byKey(const ValueKey('performance_blur_quality_high'))
            .first;
        await tester.ensureVisible(highBlurBtn);
        await tester.tap(highBlurBtn);
        await tester.pumpAndSettle();
        expect(prefs.uiBlurQuality, UiBlurQuality.high);
        expect(prefs.uiPerformancePreset, UiPerformancePreset.custom);

        // Adjust Animation Scale -> 2.0 Slow -> stays Custom with 2.0x.
        final slowAnimBtn = find.byKey(
          const ValueKey('performance_animation_scale_2'),
        );
        await tester.ensureVisible(slowAnimBtn);
        await tester.tap(slowAnimBtn);
        await tester.pumpAndSettle();
        expect(prefs.uiAnimationScale, 2.0);
        expect(prefs.uiPerformancePreset, UiPerformancePreset.custom);
      },
    );
  });

  group('LyraEntityContextMenu lazy mounting', () {
    tearDown(() => LyraContextMenuCoordinator.resetForTesting());

    testWidgets(
      'does not mount ShadContextMenu or call itemsBuilder until secondary-clicked',
      (tester) async {
        int builderCalls = 0;

        await tester.pumpWidget(
          _wrapWithLyraScope(
            Center(
              child: LyraEntityContextMenu(
                itemsBuilder: (context) {
                  builderCalls++;
                  return [
                    ShadContextMenuItem(
                      onPressed: () {},
                      child: const Text('Lazy Action'),
                    ),
                  ];
                },
                child: const SizedBox(
                  width: 160,
                  height: 44,
                  child: Center(child: Text('Row Item')),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(builderCalls, 0);
        expect(find.byType(ShadContextMenu), findsNothing);
        expect(find.text('Lazy Action'), findsNothing);

        // Secondary click mounts the menu on demand.
        await tester.tap(find.text('Row Item'), buttons: kSecondaryMouseButton);
        await tester.pumpAndSettle();

        expect(builderCalls, greaterThanOrEqualTo(1));
        expect(find.byType(ShadContextMenu), findsWidgets);
        expect(find.text('Lazy Action'), findsOneWidget);
      },
    );

    testWidgets(
      'LyraPopupMenuButton keeps trigger mounted with active tooltip across LayoutBuilder resize and toggles cleanly',
      (tester) async {
        int initCount = 0;
        int deactivateCount = 0;
        int actionCalls = 0;
        double boxWidth = 320;
        late StateSetter outerSetState;

        await tester.pumpWidget(
          _wrapWithLyraScope(
            StatefulBuilder(
              builder: (context, setState) {
                outerSetState = setState;
                return Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: boxWidth,
                    height: 200,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        return SizedBox(
                          width: constraints.maxWidth,
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: LyraPopupMenuButton(
                              tooltip: 'Version actions',
                              itemsBuilder: (_) => [
                                ShadContextMenuItem(
                                  onPressed: () => actionCalls++,
                                  child: const Text('Set Active'),
                                ),
                              ],
                              child: _LifecycleCountingChild(
                                onInit: () => initCount++,
                                onDeactivate: () => deactivateCount++,
                                child: const SizedBox(
                                  width: 40,
                                  height: 40,
                                  child: Center(child: Text('...')),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(initCount, 1);
        expect(deactivateCount, 0);
        expect(find.byType(ShadContextMenu), findsNothing);

        final hover = await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(hover.removePointer);
        await hover.addPointer(location: const Offset(700, 500));
        await tester.pump();
        final triggerCenter = tester.getCenter(find.text('...'));
        await hover.moveTo(triggerCenter);
        await tester.pump(const Duration(seconds: 2));
        expect(find.text('Version actions'), findsOneWidget);

        // Open menu and change LayoutBuilder width on the same frame.
        final tapGesture = await tester.startGesture(triggerCenter);
        await tapGesture.up();
        outerSetState(() => boxWidth = 280);
        await tester.pump();
        outerSetState(() => boxWidth = 240);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(initCount, 1);
        expect(deactivateCount, 0);
        expect(find.byType(ShadContextMenu), findsWidgets);
        expect(find.text('Set Active'), findsOneWidget);

        // Selecting a menu item invokes its callback and dismisses cleanly.
        await tester.tap(find.text('Set Active'));
        await tester.pumpAndSettle();
        expect(actionCalls, 1);
        expect(find.text('Set Active'), findsNothing);
        expect(find.byType(ShadContextMenu), findsNothing);
        expect(deactivateCount, 0);

        // Re-open, then tap trigger again while open -> closes without reopening.
        await tester.tap(find.text('...'));
        await tester.pumpAndSettle();
        expect(find.text('Set Active'), findsOneWidget);

        await tester.tap(find.text('...'));
        await tester.pumpAndSettle();
        expect(find.text('Set Active'), findsNothing);
        expect(find.byType(ShadContextMenu), findsNothing);
        expect(deactivateCount, 0);

        // Re-open, then tap outside -> dismisses cleanly.
        await tester.tap(find.text('...'));
        await tester.pumpAndSettle();
        expect(find.text('Set Active'), findsOneWidget);

        await tester.tapAt(const Offset(700, 500));
        await tester.pumpAndSettle();
        expect(find.text('Set Active'), findsNothing);
        expect(find.byType(ShadContextMenu), findsNothing);
        expect(deactivateCount, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'LyraEntityContextMenu keeps child mounted with active tooltip across LayoutBuilder resize and stays open on second secondary-click',
      (tester) async {
        int initCount = 0;
        int deactivateCount = 0;
        double boxWidth = 360;
        late StateSetter outerSetState;

        await tester.pumpWidget(
          _wrapWithLyraScope(
            StatefulBuilder(
              builder: (context, setState) {
                outerSetState = setState;
                return Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: boxWidth,
                    height: 200,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        return SizedBox(
                          width: constraints.maxWidth,
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: LyraEntityContextMenu(
                              itemsBuilder: (_) => [
                                ShadContextMenuItem(
                                  onPressed: () {},
                                  child: const Text('Inspect Track'),
                                ),
                              ],
                              child: Tooltip(
                                message: 'Track details',
                                child: _LifecycleCountingChild(
                                  onInit: () => initCount++,
                                  onDeactivate: () => deactivateCount++,
                                  child: const SizedBox(
                                    width: 220,
                                    height: 48,
                                    child: Center(child: Text('Track Row')),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(initCount, 1);
        expect(deactivateCount, 0);

        final rowRect = tester.getRect(find.byType(_LifecycleCountingChild));
        final hover = await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(hover.removePointer);
        await hover.addPointer(location: const Offset(700, 500));
        await tester.pump();
        await hover.moveTo(rowRect.center);
        await tester.pump(const Duration(seconds: 2));
        expect(find.text('Track details'), findsOneWidget);

        // Secondary-click and resize LayoutBuilder on the same frame.
        final firstClick = await tester.startGesture(
          rowRect.centerLeft + const Offset(30, 0),
          buttons: kSecondaryMouseButton,
        );
        await firstClick.up();
        outerSetState(() => boxWidth = 300);
        await tester.pump();
        outerSetState(() => boxWidth = 260);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(initCount, 1);
        expect(deactivateCount, 0);
        expect(find.text('Inspect Track'), findsOneWidget);

        // Secondary-click the same row at a second offset; TapRegion grouping keeps menu open.
        await tester.tapAt(
          rowRect.centerLeft + const Offset(150, 0),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Inspect Track'), findsOneWidget);
        expect(initCount, 1);
        expect(deactivateCount, 0);

        // Tapping outside dismisses and unmounts the menu cleanly.
        await tester.tapAt(const Offset(700, 500));
        await tester.pumpAndSettle();
        expect(find.text('Inspect Track'), findsNothing);
        expect(find.byType(ShadContextMenu), findsNothing);
        expect(deactivateCount, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'LyraEntityContextMenu under LyraPerformanceConfig.low closes without leaving ShadContextMenu mounted',
      (tester) async {
        await tester.pumpWidget(
          _wrapWithLyraScope(
            performance: const LyraPerformanceConfig.low(),
            Align(
              alignment: Alignment.topLeft,
              child: LyraEntityContextMenu(
                itemsBuilder: (_) => [
                  ShadContextMenuItem(
                    onPressed: () {},
                    child: const Text('Low Preset Action'),
                  ),
                ],
                child: const SizedBox(
                  width: 160,
                  height: 44,
                  child: Center(child: Text('Low Row')),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Low Row'), buttons: kSecondaryMouseButton);
        await tester.pumpAndSettle();
        expect(find.byType(ShadContextMenu), findsWidgets);
        expect(find.text('Low Preset Action'), findsOneWidget);

        await tester.tapAt(const Offset(700, 500));
        await tester.pumpAndSettle();
        expect(find.text('Low Preset Action'), findsNothing);
        expect(find.byType(ShadContextMenu), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('WaveformScrubber idle CPU behavior', () {
    testWidgets(
      'does not run continuous animation when waveform is loaded and paused',
      (tester) async {
        final waveform = WaveformData.mock(points: 60, pcmHash: 'idle-test');

        await tester.pumpWidget(
          _wrapWithLyraScope(
            SizedBox(
              width: 300,
              child: WaveformScrubber(
                waveform: waveform,
                isPlaying: false,
                enableAnimation: true,
                enablePulseAnimation: true,
              ),
            ),
          ),
        );

        // If _animController were running .repeat() while paused, pumpAndSettle
        // would time out. Succeeding proves zero idle animation ticks.
        await tester.pumpAndSettle();
        expect(find.byType(WaveformScrubber), findsOneWidget);
      },
    );
  });

  group('LyraApp performance reactivity', () {
    setUp(() async {
      final demo = DemoLyraBridge();
      await demo.initialize();
      LyraBridge.setInstance(demo);
    });

    tearDown(() async {
      await LyraBridge.resetInstanceAsync();
    });

    testWidgets(
      'propagates performance preset changes to LyraDesignSystemScope and ShadTheme',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final prefs = InMemoryPreferencesService();
        await tester.pumpWidget(LyraApp(preferencesService: prefs));
        await tester.pumpAndSettle();

        final ctxBefore = tester.element(find.byType(Scaffold).first);
        expect(
          LyraDesignSystemScope.of(ctxBefore).performance.preset,
          UiPerformancePreset.high,
        );
        expect(ShadTheme.of(ctxBefore).contextMenuTheme.filter, isNotNull);

        await prefs.setUiPerformancePreset(UiPerformancePreset.low);
        await tester.pumpAndSettle();

        final ctxAfter = tester.element(find.byType(Scaffold).first);
        expect(
          LyraDesignSystemScope.of(ctxAfter).performance.preset,
          UiPerformancePreset.low,
        );
        expect(ShadTheme.of(ctxAfter).contextMenuTheme.filter, isNull);
        expect(ShadTheme.of(ctxAfter).contextMenuTheme.shadows, isEmpty);
      },
    );
  });

  group('Audit Remediation Regression Tests', () {
    setUp(() async {
      final demo = DemoLyraBridge();
      await demo.initialize();
      LyraBridge.setInstance(demo);
    });

    tearDown(() async {
      LyraContextMenuCoordinator.resetForTesting();
      await LyraBridge.resetInstanceAsync();
    });

    testWidgets(
      'Finding #1: offstage TracksView in AppShell does not hijack Ctrl+A when Albums tab is active',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final prefs = InMemoryPreferencesService();
        await tester.pumpWidget(LyraApp(preferencesService: prefs));
        await tester.pumpAndSettle();

        // Switch from Tracks (now offstage in IndexedStack) to Albums.
        await tester.tap(find.text('Albums').first);
        await tester.pumpAndSettle();
        expect(find.byType(AlbumsView), findsOneWidget);

        // Press Ctrl+A: AlbumsView must receive it, not hidden TracksView.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        expect(find.textContaining('selected'), findsOneWidget);
      },
    );

    testWidgets(
      'Finding #2: flipping TickerMode(enabled: false) while context menu is open does not throw setState-during-build',
      (tester) async {
        bool tickerEnabled = true;
        bool parentMenuOpen = false;
        late StateSetter outerSetState;

        await tester.pumpWidget(
          _wrapWithLyraScope(
            StatefulBuilder(
              builder: (context, setState) {
                outerSetState = setState;
                return TickerMode(
                  enabled: tickerEnabled,
                  child: Center(
                    child: LyraEntityContextMenu(
                      onOpenChanged: (isOpen) {
                        setState(() => parentMenuOpen = isOpen);
                      },
                      itemsBuilder: (_) => [
                        ShadContextMenuItem(
                          onPressed: () {},
                          child: const Text('Menu Action'),
                        ),
                      ],
                      child: const SizedBox(
                        width: 160,
                        height: 44,
                        child: Center(child: Text('Row Target')),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.text('Row Target'),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        expect(parentMenuOpen, isTrue);

        // Flip TickerMode off while menu is open -> must NOT throw FlutterError.
        outerSetState(() => tickerEnabled = false);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(parentMenuOpen, isFalse);
      },
    );

    testWidgets(
      'Finding #3: LyraLocalImage does not permanently cache missing files when created later at the same path',
      (tester) async {
        const oneByOnePng =
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';
        final tempDir = Directory.systemTemp.createTempSync(
          'lyra_neg_cache_test_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });
        final targetFile = File('${tempDir.path}/delayed_cover.png');

        await tester.pumpWidget(
          _wrapWithLyraScope(
            LyraLocalImage(
              filePath: targetFile.path,
              isMockMode: false,
              width: 64,
              height: 64,
              fallback: const Text('Fallback'),
            ),
          ),
        );
        expect(find.text('Fallback'), findsOneWidget);
        expect(find.byType(Image), findsNothing);

        // Now create the file at the exact same path and rebuild.
        targetFile.writeAsBytesSync(base64Decode(oneByOnePng));
        await tester.pumpWidget(
          _wrapWithLyraScope(
            LyraLocalImage(
              key: const ValueKey('rebuilt'),
              filePath: targetFile.path,
              isMockMode: false,
              width: 64,
              height: 64,
              fallback: const Text('Fallback'),
            ),
          ),
        );
        expect(find.byType(Image), findsOneWidget);
        expect(find.text('Fallback'), findsNothing);
      },
    );

    testWidgets(
      'Finding #4: LyraEntityContextMenu preserves child State, calls itemsBuilder once per open, and respects Low preset reverseDuration',
      (tester) async {
        int childInitCount = 0;
        int builderCalls = 0;

        await tester.pumpWidget(
          _wrapWithLyraScope(
            performance: const LyraPerformanceConfig.low(),
            Center(
              child: LyraEntityContextMenu(
                itemsBuilder: (_) {
                  builderCalls++;
                  return [
                    ShadContextMenuItem(
                      onPressed: () {},
                      child: const Text('Item A'),
                    ),
                  ];
                },
                child: _InitCountingBox(onInit: () => childInitCount++),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(childInitCount, 1);
        expect(builderCalls, 0);

        await tester.tap(
          find.byType(_InitCountingBox),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();

        expect(childInitCount, 1, reason: 'Child State must not be recreated');
        expect(builderCalls, 1, reason: 'itemsBuilder must run once per open');
        final menu = tester.widget<ShadContextMenu>(
          find.byType(ShadContextMenu).first,
        );
        expect(menu.popoverReverseDuration, Duration.zero);
      },
    );

    testWidgets(
      'Finding #5: LyraLocalImage derives cacheWidth/cacheHeight from LayoutBuilder when width/height are omitted',
      (tester) async {
        const oneByOnePng =
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';
        final tempDir = Directory.systemTemp.createTempSync(
          'lyra_layout_cache_test_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });
        final file = File('${tempDir.path}/cover.png');
        file.writeAsBytesSync(base64Decode(oneByOnePng));

        tester.view.devicePixelRatio = 2.0;
        addTearDown(() => tester.view.resetDevicePixelRatio());

        await tester.pumpWidget(
          _wrapWithLyraScope(
            performance: const LyraPerformanceConfig.low(),
            Center(
              child: SizedBox(
                width: 180,
                height: 180,
                child: LyraLocalImage(
                  filePath: file.path,
                  isMockMode: false,
                  fallback: const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        );

        final image = tester.widget<Image>(find.byType(Image));
        final resizeProvider = image.image as ResizeImage;
        expect(resizeProvider.width, 180);
        expect(resizeProvider.height, 180);
      },
    );

    test(
      'Finding #6: SharedPreferencesService falls back to persisted uiPerformancePreset when individual keys are absent',
      () async {
        SharedPreferences.setMockInitialValues({
          SharedPreferencesService.keyUiPerformancePreset: 'low',
        });
        final rawPrefs = await SharedPreferences.getInstance();
        final service = SharedPreferencesService(rawPrefs);

        expect(service.uiPerformancePreset, UiPerformancePreset.low);
        expect(service.uiAnimationScale, 0.0);
        expect(service.uiShadowQuality, UiShadowQuality.off);
        expect(service.uiBlurQuality, UiBlurQuality.off);
        expect(service.uiEnableTranslucency, isFalse);
        expect(service.uiEnableAmbientEffects, isFalse);
        expect(service.uiHighResCoverCache, isFalse);
      },
    );

    testWidgets(
      'Finding #7: SettingsView Performance Animations row renders without overflow on narrow viewport',
      (tester) async {
        // 680px total width - 250px fixed settings sidebar = 430px content pane (< 520px stacked threshold).
        tester.view.physicalSize = const Size(680, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final prefs = InMemoryPreferencesService();
        await tester.pumpWidget(
          _wrapWithLyraScope(SettingsView(preferencesService: prefs)),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Performance'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Finding #8: WaveformScrubber loading shimmer stops repeating under Low preset',
      (tester) async {
        await tester.pumpWidget(
          _wrapWithLyraScope(
            performance: const LyraPerformanceConfig.low(),
            const SizedBox(
              width: 300,
              child: WaveformScrubber(
                waveform: null,
                isPlaying: false,
                enableAnimation: true,
              ),
            ),
          ),
        );

        // Must settle immediately without timing out on infinite shimmer repeat.
        await tester.pumpAndSettle();
        expect(find.byType(WaveformScrubber), findsOneWidget);
      },
    );

    test(
      'Re-Audit #1: mutating one setting or selecting Custom preserves unmaterialized Low preset values',
      () async {
        SharedPreferences.setMockInitialValues({
          SharedPreferencesService.keyUiPerformancePreset: 'low',
        });
        final rawPrefs = await SharedPreferences.getInstance();
        final service1 = SharedPreferencesService(rawPrefs);

        await service1.setUiShadowQuality(UiShadowQuality.full);

        final service2 = SharedPreferencesService(rawPrefs);
        expect(service2.uiPerformancePreset, UiPerformancePreset.custom);
        expect(service2.uiShadowQuality, UiShadowQuality.full);
        expect(service2.uiAnimationScale, 0.0);
        expect(service2.uiBlurQuality, UiBlurQuality.off);
        expect(service2.uiEnableTranslucency, isFalse);
        expect(service2.uiEnableAmbientEffects, isFalse);
        expect(service2.uiHighResCoverCache, isFalse);

        // Also test direct transition from unmaterialized 'low' -> 'custom'.
        SharedPreferences.setMockInitialValues({
          SharedPreferencesService.keyUiPerformancePreset: 'low',
        });
        final rawPrefs2 = await SharedPreferences.getInstance();
        final service3 = SharedPreferencesService(rawPrefs2);
        await service3.setUiPerformancePreset(UiPerformancePreset.custom);

        final service4 = SharedPreferencesService(rawPrefs2);
        expect(service4.uiPerformancePreset, UiPerformancePreset.custom);
        expect(service4.uiAnimationScale, 0.0);
        expect(service4.uiShadowQuality, UiShadowQuality.off);
        expect(service4.uiBlurQuality, UiBlurQuality.off);
        expect(service4.uiEnableTranslucency, isFalse);
        expect(service4.uiEnableAmbientEffects, isFalse);
        expect(service4.uiHighResCoverCache, isFalse);
      },
    );

    testWidgets(
      'Re-Audit #2: LyraLocalImage uses ResizeImagePolicy.fit to preserve non-square aspect ratios',
      (tester) async {
        const oneByOnePng =
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';
        final tempDir = Directory.systemTemp.createTempSync(
          'lyra_aspect_fit_test_',
        );
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });
        final file = File('${tempDir.path}/wide_cover.png');
        file.writeAsBytesSync(base64Decode(oneByOnePng));

        await tester.pumpWidget(
          _wrapWithLyraScope(
            Center(
              child: LyraLocalImage(
                filePath: file.path,
                isMockMode: false,
                width: 120,
                height: 120,
                fallback: const SizedBox.shrink(),
              ),
            ),
          ),
        );

        final image = tester.widget<Image>(find.byType(Image));
        final resizeProvider = image.image as ResizeImage;
        expect(resizeProvider.policy, ResizeImagePolicy.fit);
      },
    );

    testWidgets(
      'Re-Audit #3: CasView wraps offstage IndexedStack sub-tabs in ExcludeFocus(excluding: true)',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final casController = CasController();
        addTearDown(casController.dispose);

        await tester.pumpWidget(
          _wrapWithLyraScope(
            CasView(
              casObjects: const [],
              controller: casController,
              onVerifyAll: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch from storageOverview to backendSettings so storageOverview is offstage.
        casController.setTab(CasTab.backendSettings);
        await tester.pumpAndSettle();

        final storageTabFinder = find.byType(
          CasStorageTab,
          skipOffstage: false,
        );
        expect(storageTabFinder, findsOneWidget);

        final excludeFocus = tester.widget<ExcludeFocus>(
          find
              .ancestor(
                of: storageTabFinder,
                matching: find.byType(ExcludeFocus, skipOffstage: false),
              )
              .first,
        );
        expect(excludeFocus.excluding, isTrue);
      },
    );

    testWidgets(
      'Low preset (Duration.zero) collapsing NowPlayingView and AudioInspectorDrawer does not throw setState-during-build',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final prefs = InMemoryPreferencesService(
          uiPerformancePreset: UiPerformancePreset.low,
        );
        await tester.pumpWidget(LyraApp(preferencesService: prefs));
        await tester.pumpAndSettle();

        // 1. Expand then collapse NowPlayingView under Duration.zero.
        await tester.tap(find.byTooltip('Expand Now Playing'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<Visibility>(
                find.byKey(const ValueKey('now_playing_visibility')),
              )
              .visible,
          isTrue,
        );
        await tester.tap(find.byTooltip('Collapse Now Playing'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final hiddenNowPlaying = tester.widget<Visibility>(
          find.byKey(const ValueKey('now_playing_visibility')),
        );
        expect(hiddenNowPlaying.visible, isFalse);

        // 2. Open then close Inspector Drawer under Duration.zero via Ctrl+I.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<Visibility>(
                find.byKey(const ValueKey('inspector_visibility')),
              )
              .visible,
          isTrue,
        );
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final hiddenInspector = tester.widget<Visibility>(
          find.byKey(const ValueKey('inspector_visibility')),
        );
        expect(hiddenInspector.visible, isFalse);
      },
    );

    testWidgets(
      'Dragging Performance slider High -> Balanced -> Low -> Balanced in LyraApp does not throw or freeze',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final prefs = InMemoryPreferencesService();
        await tester.pumpWidget(LyraApp(preferencesService: prefs));
        await tester.pumpAndSettle();

        // Open Settings -> Performance
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.comma);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Performance'));
        await tester.pumpAndSettle();

        // Transition High -> Balanced -> Low -> Balanced via UI controls
        // (exercises ShadSwitch + ShadTheme Duration.zero -> non-zero transitions).
        await tester.tap(
          find.byKey(const ValueKey('performance_preset_step_balanced')),
        );
        await tester.pumpAndSettle();
        expect(prefs.uiPerformancePreset, UiPerformancePreset.balanced);

        await tester.tap(
          find.byKey(const ValueKey('performance_preset_step_low')),
        );
        await tester.pumpAndSettle();
        expect(prefs.uiPerformancePreset, UiPerformancePreset.low);

        await tester.tap(
          find.byKey(const ValueKey('performance_preset_step_balanced')),
        );
        await tester.pumpAndSettle();
        expect(prefs.uiPerformancePreset, UiPerformancePreset.balanced);
        expect(tester.takeException(), isNull);
      },
    );
  });
}

class _InitCountingBox extends StatefulWidget {
  final VoidCallback onInit;
  const _InitCountingBox({required this.onInit});

  @override
  State<_InitCountingBox> createState() => _InitCountingBoxState();
}

class _InitCountingBoxState extends State<_InitCountingBox> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: 160,
      height: 44,
      child: Center(child: Text('Stateful Child')),
    );
  }
}

class _LifecycleCountingChild extends StatefulWidget {
  final VoidCallback onInit;
  final VoidCallback onDeactivate;
  final Widget child;

  const _LifecycleCountingChild({
    required this.onInit,
    required this.onDeactivate,
    required this.child,
  });

  @override
  State<_LifecycleCountingChild> createState() =>
      _LifecycleCountingChildState();
}

class _LifecycleCountingChildState extends State<_LifecycleCountingChild> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  void deactivate() {
    widget.onDeactivate();
    super.deactivate();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
