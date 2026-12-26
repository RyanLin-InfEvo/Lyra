// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/design_system/contracts/lyra_contracts.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/widgets/lyra_badge.dart';
import 'package:ui/design_system/widgets/lyra_button.dart';
import 'package:ui/design_system/widgets/lyra_card.dart';
import 'package:ui/design_system/widgets/lyra_checkbox.dart';
import 'package:ui/design_system/widgets/lyra_dialog.dart';
import 'package:ui/design_system/widgets/lyra_input.dart';
import 'package:ui/design_system/widgets/lyra_skeleton.dart';
import 'package:ui/design_system/widgets/lyra_switch.dart';
import 'package:ui/design_system/widgets/lyra_table.dart';
import 'package:ui/design_system/widgets/lyra_tooltip.dart';

Widget _buildTestApp({
  required Widget child,
  ThemeMode initialThemeMode = ThemeMode.dark,
  ValueNotifier<ThemeMode>? themeNotifier,
}) {
  final themeModeNotifier =
      themeNotifier ?? ValueNotifier<ThemeMode>(initialThemeMode);
  const factory = ShadcnFactory();

  return ShadApp(
    title: 'Lyra Test',
    debugShowCheckedModeBanner: false,
    home: ValueListenableBuilder<ThemeMode>(
      valueListenable: themeModeNotifier,
      builder: (context, themeMode, _) {
        final isDark = themeMode == ThemeMode.dark;
        final tokens = isDark
            ? LyraThemeTokens.dark()
            : LyraThemeTokens.light();
        final shadTheme = ShadThemeData(
          brightness: isDark ? Brightness.dark : Brightness.light,
          colorScheme: isDark
              ? const ShadZincColorScheme.dark()
              : const ShadZincColorScheme.light(),
        );

        return ShadTheme(
          data: shadTheme,
          child: LyraDesignSystemScope(
            factory: factory,
            tokens: tokens,
            themeModeNotifier: themeModeNotifier,
            child: Scaffold(body: child),
          ),
        );
      },
    ),
  );
}

void main() {
  group('Design System Tokens', () {
    test('LyraThemeTokens dark mode sets zinc palette correctly', () {
      final tokens = LyraThemeTokens.dark();
      expect(tokens.isDark, isTrue);
      expect(tokens.background, equals(LyraColors.charcoal950));
      expect(tokens.card, equals(LyraColors.charcoal850));
      expect(tokens.border, equals(LyraColors.charcoal800));
      expect(tokens.text, equals(LyraColors.softWhite));
      expect(tokens.textMuted, equals(LyraColors.appleGray));
      expect(tokens.ring, equals(const Color(0xFF007AFF)));
      expect(tokens.successForeground, equals(LyraColors.charcoal950));
    });

    test('LyraThemeTokens light mode sets zinc light palette', () {
      final tokens = LyraThemeTokens.light();
      expect(tokens.isDark, isFalse);
      expect(tokens.background, equals(const Color(0xFFFFFFFF)));
      expect(tokens.text, equals(LyraColors.zinc950));
      expect(tokens.border, equals(LyraColors.zinc200));
      expect(tokens.warningForeground, equals(LyraColors.zinc950));
    });

    test('LyraAnimation defines standard motion durations and curves', () {
      expect(LyraAnimation.fast, equals(const Duration(milliseconds: 150)));
      expect(LyraAnimation.normal, equals(const Duration(milliseconds: 250)));
      expect(LyraAnimation.sheet, equals(const Duration(milliseconds: 350)));
      expect(LyraAnimation.slow, equals(const Duration(milliseconds: 500)));
      expect(LyraAnimation.defaultCurve, equals(Curves.easeInOutCubic));
      expect(
        LyraAnimation.springGentle,
        equals(const Cubic(0.32, 0.72, 0.0, 1.0)),
      );
    });
  });

  group('Facade Widgets with ShadcnFactory', () {
    testWidgets(
      'LyraButton renders primary, secondary, outline, ghost variants',
      (tester) async {
        bool primaryClicked = false;
        bool secondaryClicked = false;

        await tester.pumpWidget(
          _buildTestApp(
            child: Column(
              children: [
                LyraButton(
                  onPressed: () => primaryClicked = true,
                  child: const Text('Primary Action'),
                ),
                LyraButton.secondary(
                  onPressed: () => secondaryClicked = true,
                  child: const Text('Secondary Action'),
                ),
                const LyraButton.outline(child: Text('Outline Action')),
                const LyraButton.ghost(child: Text('Ghost Action')),
                const LyraButton.destructive(child: Text('Destructive Action')),
              ],
            ),
          ),
        );

        expect(find.text('Primary Action'), findsOneWidget);
        expect(find.text('Secondary Action'), findsOneWidget);
        expect(find.text('Outline Action'), findsOneWidget);
        expect(find.text('Ghost Action'), findsOneWidget);
        expect(find.text('Destructive Action'), findsOneWidget);

        await tester.tap(find.text('Primary Action'));
        expect(primaryClicked, isTrue);

        await tester.tap(find.text('Secondary Action'));
        expect(secondaryClicked, isTrue);
      },
    );

    testWidgets('LyraCard renders header, description, child, and footer', (
      tester,
    ) async {
      await tester.pumpWidget(
        _buildTestApp(
          child: const LyraCard(
            title: Text('Card Title'),
            description: Text('Card Description'),
            footer: Text('Card Footer'),
            child: Text('Card Body Content'),
          ),
        ),
      );

      expect(find.text('Card Title'), findsOneWidget);
      expect(find.text('Card Description'), findsOneWidget);
      expect(find.text('Card Body Content'), findsOneWidget);
      expect(find.text('Card Footer'), findsOneWidget);
    });

    testWidgets('LyraCard renders elevated variant with shadows', (
      tester,
    ) async {
      await tester.pumpWidget(
        _buildTestApp(
          child: const LyraCard(
            variant: LyraCardVariant.elevated,
            child: Text('Elevated Card Content'),
          ),
        ),
      );

      expect(find.text('Elevated Card Content'), findsOneWidget);
      final card = tester.widget<ShadCard>(find.byType(ShadCard));
      expect(card.shadows, isNotNull);
      expect(card.shadows, isNotEmpty);
    });

    testWidgets('LyraDialog wires onClose callback to close button', (
      tester,
    ) async {
      bool closed = false;
      await tester.pumpWidget(
        _buildTestApp(
          child: LyraDialog(
            title: const Text('Test Dialog'),
            onClose: () => closed = true,
            child: const Text('Dialog Content'),
          ),
        ),
      );

      expect(find.text('Test Dialog'), findsOneWidget);
      expect(find.byIcon(LucideIcons.x), findsOneWidget);
      await tester.tap(find.byIcon(LucideIcons.x));
      expect(closed, isTrue);
    });

    testWidgets(
      'LyraDialog with onClose == null guards against popping root navigator in non-route context',
      (tester) async {
        await tester.pumpWidget(
          _buildTestApp(
            child: const LyraDialog(
              title: Text('Non-route Dialog'),
              child: Text('Dialog Content'),
            ),
          ),
        );

        expect(find.text('Non-route Dialog'), findsOneWidget);
        final closeIcon = find.byIcon(LucideIcons.x);
        expect(closeIcon, findsOneWidget);

        // Tapping X button when canPop is false should not pop the root route or crash
        await tester.tap(closeIcon);
        await tester.pumpAndSettle();

        // Host page remains mounted without white screen or unmounting
        expect(find.text('Non-route Dialog'), findsOneWidget);
      },
    );

    testWidgets(
      'LyraDialog with onClose == null in a modal route pops dialog route safely',
      (tester) async {
        await tester.pumpWidget(
          _buildTestApp(
            child: Builder(
              builder: (context) {
                final scope = LyraDesignSystemScope.of(context);
                return ElevatedButton(
                  onPressed: () {
                    showDialog<void>(
                      context: context,
                      builder: (ctx) => LyraDesignSystemScope(
                        factory: scope.factory,
                        tokens: scope.tokens,
                        themeModeNotifier: scope.themeModeNotifier,
                        child: const LyraDialog(
                          title: Text('Modal Route Dialog'),
                          child: Text('Modal Content'),
                        ),
                      ),
                    );
                  },
                  child: const Text('Open Modal'),
                );
              },
            ),
          ),
        );

        await tester.tap(find.text('Open Modal'));
        await tester.pumpAndSettle();

        expect(find.text('Modal Route Dialog'), findsOneWidget);

        // In a modal route, canPop() is true, so tapping X pops the modal route
        final closeIcon = find.descendant(
          of: find.byType(LyraDialog),
          matching: find.byIcon(LucideIcons.x),
        );
        expect(closeIcon, findsOneWidget);
        await tester.tap(closeIcon);
        await tester.pumpAndSettle();

        expect(find.text('Modal Route Dialog'), findsNothing);
        expect(find.text('Open Modal'), findsOneWidget);
      },
    );

    testWidgets(
      'LyraDialog with onClose == null inside a pushed PageRoute does not pop the PageRoute',
      (tester) async {
        await tester.pumpWidget(
          _buildTestApp(
            child: Builder(
              builder: (context) {
                final scope = LyraDesignSystemScope.of(context);
                return ElevatedButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (pushedCtx) => LyraDesignSystemScope(
                          factory: scope.factory,
                          tokens: scope.tokens,
                          themeModeNotifier: scope.themeModeNotifier,
                          child: const Scaffold(
                            body: Column(
                              children: [
                                Text('Pushed Page Host'),
                                LyraDialog(
                                  title: Text('In-Tree Dialog in PageRoute'),
                                  child: Text('Content'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                  child: const Text('Push Page'),
                );
              },
            ),
          ),
        );

        await tester.tap(find.text('Push Page'));
        await tester.pumpAndSettle();

        expect(find.text('Pushed Page Host'), findsOneWidget);
        expect(find.text('In-Tree Dialog in PageRoute'), findsOneWidget);

        final closeIcon = find.descendant(
          of: find.byType(LyraDialog),
          matching: find.byIcon(LucideIcons.x),
        );
        expect(closeIcon, findsOneWidget);

        // Tapping X button on in-tree dialog with onClose == null must NOT pop the enclosing PageRoute
        await tester.tap(closeIcon);
        await tester.pumpAndSettle();

        expect(find.text('Pushed Page Host'), findsOneWidget);
        expect(find.text('In-Tree Dialog in PageRoute'), findsOneWidget);
      },
    );

    testWidgets(
      'LyraDialog with onClose == null rapid double-tap on PopupRoute does not pop host route',
      (tester) async {
        await tester.pumpWidget(
          _buildTestApp(
            child: Builder(
              builder: (context) {
                final scope = LyraDesignSystemScope.of(context);
                return ElevatedButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (pageCtx) => Scaffold(
                          body: Column(
                            children: [
                              const Text('Host Page Screen'),
                              ElevatedButton(
                                onPressed: () {
                                  showDialog<void>(
                                    context: pageCtx,
                                    builder: (dlgCtx) => LyraDesignSystemScope(
                                      factory: scope.factory,
                                      tokens: scope.tokens,
                                      themeModeNotifier:
                                          scope.themeModeNotifier,
                                      child: const LyraDialog(
                                        title: Text('Popup Dialog'),
                                        child: Text('Dialog Content'),
                                      ),
                                    ),
                                  );
                                },
                                child: const Text('Show Dialog'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                  child: const Text('Open Page'),
                );
              },
            ),
          ),
        );

        // Push the host page
        await tester.tap(find.text('Open Page'));
        await tester.pumpAndSettle();
        expect(find.text('Host Page Screen'), findsOneWidget);

        // Open the popup dialog
        await tester.tap(find.text('Show Dialog'));
        await tester.pumpAndSettle();
        expect(find.text('Popup Dialog'), findsOneWidget);

        final closeIcon = find.descendant(
          of: find.byType(LyraDialog),
          matching: find.byIcon(LucideIcons.x),
        );
        expect(closeIcon, findsOneWidget);

        final closeButton = tester.widget<ShadButton>(
          find.ancestor(of: closeIcon, matching: find.byType(ShadButton)),
        );
        closeButton.onPressed?.call();
        closeButton.onPressed?.call();
        await tester.pumpAndSettle();

        // Dialog should be dismissed, and Host Page Screen MUST still be present
        expect(find.text('Popup Dialog'), findsNothing);
        expect(find.text('Host Page Screen'), findsOneWidget);
      },
    );

    testWidgets(
      'LyraDialog close button respects PopScope(canPop: false) via maybePop and dismisses when canPop is true',
      (tester) async {
        final canPopNotifier = ValueNotifier<bool>(false);
        addTearDown(canPopNotifier.dispose);
        final popInvocations = <bool>[];

        await tester.pumpWidget(
          _buildTestApp(
            child: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () {
                  final scope = LyraDesignSystemScope.of(ctx);
                  showDialog<void>(
                    context: ctx,
                    builder: (dlgCtx) => LyraDesignSystemScope(
                      factory: scope.factory,
                      tokens: scope.tokens,
                      themeModeNotifier: scope.themeModeNotifier,
                      child: ValueListenableBuilder<bool>(
                        valueListenable: canPopNotifier,
                        builder: (context, canPop, _) => PopScope(
                          canPop: canPop,
                          onPopInvokedWithResult: (didPop, result) {
                            popInvocations.add(didPop);
                          },
                          child: const LyraDialog(
                            title: Text('Guarded Dialog'),
                            child: Text('Unsaved Changes'),
                          ),
                        ),
                      ),
                    ),
                  );
                },
                child: const Text('Open Guarded Dialog'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Guarded Dialog'));
        await tester.pumpAndSettle();
        expect(find.text('Guarded Dialog'), findsOneWidget);

        final closeIcon = find.descendant(
          of: find.byType(LyraDialog),
          matching: find.byIcon(LucideIcons.x),
        );
        expect(closeIcon, findsOneWidget);

        // With canPop == false, maybePop() vetoes dismissal and fires callback.
        await tester.tap(closeIcon);
        await tester.pumpAndSettle();
        expect(find.text('Guarded Dialog'), findsOneWidget);
        expect(popInvocations, equals([false]));

        // Once canPop == true, close button dismisses the dialog.
        canPopNotifier.value = true;
        await tester.pumpAndSettle();
        await tester.tap(closeIcon);
        await tester.pumpAndSettle();
        expect(find.text('Guarded Dialog'), findsNothing);
        expect(popInvocations, equals([false, true]));
      },
    );

    testWidgets('LyraBadge renders variants correctly', (tester) async {
      await tester.pumpWidget(
        _buildTestApp(
          child: const Wrap(
            spacing: 8.0,
            runSpacing: 8.0,
            children: [
              LyraBadge(child: Text('Default Badge')),
              LyraBadge.secondary(child: Text('Secondary Badge')),
              LyraBadge.outline(child: Text('Outline Badge')),
              LyraBadge.destructive(child: Text('Destructive Badge')),
              LyraBadge.success(child: Text('Success Badge')),
            ],
          ),
        ),
      );

      expect(find.text('Default Badge'), findsOneWidget);
      expect(find.text('Secondary Badge'), findsOneWidget);
      expect(find.text('Outline Badge'), findsOneWidget);
      expect(find.text('Destructive Badge'), findsOneWidget);
      expect(find.text('Success Badge'), findsOneWidget);
    });

    testWidgets('LyraInput accepts text and handles controllers', (
      tester,
    ) async {
      final controller = TextEditingController();
      String changedText = '';

      await tester.pumpWidget(
        _buildTestApp(
          child: LyraInput(
            controller: controller,
            placeholder: 'Search test',
            onChanged: (val) => changedText = val,
          ),
        ),
      );

      expect(find.text('Search test'), findsOneWidget);

      await tester.enterText(find.byType(LyraInput), 'FLAC 24/96');
      expect(controller.text, equals('FLAC 24/96'));
      expect(changedText, equals('FLAC 24/96'));
    });

    testWidgets(
      'LyraSwitch verifies initial value, toggling, and disabled state',
      (tester) async {
        bool switchValue = false;
        const bool disabledSwitchValue = true;
        bool disabledToggled = false;

        await tester.pumpWidget(
          _buildTestApp(
            child: StatefulBuilder(
              builder: (context, setState) {
                return Column(
                  children: [
                    LyraSwitch(
                      key: const Key('active_switch'),
                      value: switchValue,
                      onChanged: (val) => setState(() => switchValue = val),
                    ),
                    LyraSwitch(
                      key: const Key('disabled_switch'),
                      value: disabledSwitchValue,
                      enabled: false,
                      onChanged: (val) => disabledToggled = true,
                    ),
                  ],
                );
              },
            ),
          ),
        );

        // Verify initial values
        final activeSwitch = find.byKey(const Key('active_switch')).first;
        final disabledSwitch = find.byKey(const Key('disabled_switch')).first;

        final activeShad = tester.widget<ShadSwitch>(
          find.byType(ShadSwitch).first,
        );
        expect(activeShad.value, isFalse);
        expect(activeShad.enabled, isTrue);

        final disabledShad = tester.widget<ShadSwitch>(
          find.byType(ShadSwitch).last,
        );
        expect(disabledShad.value, isTrue);
        expect(disabledShad.enabled, isFalse);

        // Tap active switch -> triggers onChanged with true
        await tester.tap(activeSwitch);
        await tester.pumpAndSettle();
        expect(switchValue, isTrue);

        // Tap again -> triggers onChanged with false
        await tester.tap(activeSwitch);
        await tester.pumpAndSettle();
        expect(switchValue, isFalse);

        // Tap disabled switch -> should not trigger callback
        await tester.tap(disabledSwitch, warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(disabledToggled, isFalse);
        expect(disabledSwitchValue, isTrue);
      },
    );

    testWidgets('LyraSwitch passes focusNode and autofocus to ShadSwitch', (
      tester,
    ) async {
      final focusNode = FocusNode();
      addTearDown(focusNode.dispose);

      await tester.pumpWidget(
        _buildTestApp(
          child: LyraSwitch(
            value: true,
            autofocus: true,
            focusNode: focusNode,
            onChanged: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final lyraSwitch = tester.widget<LyraSwitch>(find.byType(LyraSwitch));
      expect(lyraSwitch.focusNode, equals(focusNode));
      expect(lyraSwitch.autofocus, isTrue);

      final shadSwitch = tester.widget<ShadSwitch>(find.byType(ShadSwitch));
      expect(shadSwitch.focusNode, equals(focusNode));
      expect(focusNode.hasFocus, isTrue);
    });

    testWidgets(
      'LyraSwitch accepts GlobalKey without duplicate key collision or crash',
      (tester) async {
        final switchKey = GlobalKey();
        await tester.pumpWidget(
          _buildTestApp(
            child: LyraSwitch(key: switchKey, value: false, onChanged: (_) {}),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(switchKey), findsOneWidget);
      },
    );

    testWidgets(
      'LyraSwitch with autofocus accepts GlobalKey without duplicate key collision',
      (tester) async {
        final switchKey = GlobalKey();
        await tester.pumpWidget(
          _buildTestApp(
            child: LyraSwitch(
              key: switchKey,
              value: false,
              autofocus: true,
              onChanged: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(switchKey), findsOneWidget);
      },
    );

    testWidgets(
      'LyraSwitch preserves accessibility semantics (toggled, enabled, tap action)',
      (tester) async {
        final handle = tester.ensureSemantics();
        bool switchVal = false;
        await tester.pumpWidget(
          _buildTestApp(
            child: StatefulBuilder(
              builder: (context, setState) {
                return LyraSwitch(
                  key: const Key('sem_switch'),
                  value: switchVal,
                  onChanged: (val) => setState(() => switchVal = val),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester.getSemantics(find.byType(SmoothShadSwitch)),
          matchesSemantics(
            hasToggledState: true,
            isToggled: false,
            isEnabled: true,
            hasEnabledState: true,
            hasTapAction: true,
          ),
        );

        handle.dispose();
      },
    );

    testWidgets(
      'SmoothShadSwitch has unified semantics without duplicate inner semantic nodes',
      (tester) async {
        final handle = tester.ensureSemantics();
        await tester.pumpWidget(
          _buildTestApp(child: LyraSwitch(value: false, onChanged: (_) {})),
        );
        await tester.pumpAndSettle();

        // The track's GestureDetector must exclude semantics so it does not create a redundant tap node
        final gestureDetectors = tester.widgetList<GestureDetector>(
          find.descendant(
            of: find.byType(SmoothShadSwitch),
            matching: find.byType(GestureDetector),
          ),
        );
        expect(
          gestureDetectors.first.excludeFromSemantics,
          isTrue,
          reason:
              'GestureDetector must exclude semantics to prevent duplicate tap node',
        );

        // Opacity must not force semantics inclusion on hidden child
        final opacities = tester.widgetList<Opacity>(
          find.descendant(
            of: find.byType(SmoothShadSwitch),
            matching: find.byType(Opacity),
          ),
        );
        final zeroOpacity = opacities.firstWhere((w) => w.opacity == 0.0);
        expect(
          zeroOpacity.alwaysIncludeSemantics,
          isFalse,
          reason:
              'Opacity must have alwaysIncludeSemantics: false to avoid duplicate child node',
        );

        // All semantics must belong to top-level Semantics node without duplicate child nodes
        final semanticsNode = tester.getSemantics(
          find.byType(SmoothShadSwitch),
        );
        expect(
          semanticsNode.childrenCount,
          equals(0),
          reason:
              'SmoothShadSwitch must have unified root semantics without child nodes',
        );

        handle.dispose();
      },
    );

    testWidgets(
      'LyraSwitch draws visible focus ring outline/border on container when focused',
      (tester) async {
        final focusNode = FocusNode();
        addTearDown(focusNode.dispose);

        await tester.pumpWidget(
          _buildTestApp(
            child: LyraSwitch(
              value: false,
              focusNode: focusNode,
              onChanged: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        focusNode.requestFocus();
        await tester.pumpAndSettle();
        expect(focusNode.hasFocus, isTrue);

        final container = tester.widget<Container>(
          find
              .descendant(
                of: find.byType(SmoothShadSwitch),
                matching: find.byType(Container),
              )
              .first,
        );
        final decoration = container.decoration as BoxDecoration?;
        expect(decoration, isNotNull);
        expect(decoration!.border, isNotNull);
        expect(
          decoration.border!.top.color,
          isNot(equals(const Color(0x00000000))),
        );
      },
    );

    testWidgets(
      'SmoothShadSwitch smoothly animates when toggling off (true -> false)',
      (tester) async {
        bool switchVal = true;
        late StateSetter updateState;

        await tester.pumpWidget(
          _buildTestApp(
            child: StatefulBuilder(
              builder: (context, setState) {
                updateState = setState;
                return LyraSwitch(
                  key: const Key('animated_switch'),
                  value: switchVal,
                  onChanged: (val) => updateState(() => switchVal = val),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final switchFinder = find.byType(SmoothShadSwitch);
        expect(switchFinder, findsOneWidget);
        final state = tester.state<SmoothShadSwitchState>(switchFinder);
        expect(state.animationValue, equals(1.0));

        // Toggle OFF (value: true -> false)
        updateState(() => switchVal = false);
        await tester.pump(); // Register didUpdateWidget and start animation

        // At 0ms, animation is still near 1.0
        expect(state.animationValue, equals(1.0));

        // Advance 100ms (half of 200ms duration)
        await tester.pump(const Duration(milliseconds: 100));

        // Smooth easeInOut animation at 100ms is exactly 0.5
        expect(state.animationValue, closeTo(0.5, 0.05));

        // Multiple parent rebuilds during transition must not snap or reset the animation
        updateState(() {});
        await tester.pump(Duration.zero);
        expect(state.animationValue, closeTo(0.5, 0.05));

        // Advance remaining 100ms to complete 200ms
        await tester.pump(const Duration(milliseconds: 100));
        expect(state.animationValue, equals(0.0));

        await tester.pumpAndSettle();
        expect(state.animationValue, equals(0.0));
      },
    );

    testWidgets(
      'SmoothShadSwitch begins moving immediately on first frame when tapped or triggered via keyboard',
      (tester) async {
        bool switchVal = false;
        final focusNode = FocusNode();
        addTearDown(focusNode.dispose);

        await tester.pumpWidget(
          _buildTestApp(
            child: StatefulBuilder(
              builder: (context, setState) {
                return LyraSwitch(
                  key: const Key('responsive_switch'),
                  value: switchVal,
                  focusNode: focusNode,
                  onChanged: (val) => setState(() => switchVal = val),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final switchFinder = find.byType(SmoothShadSwitch);
        expect(switchFinder, findsOneWidget);
        final state = tester.state<SmoothShadSwitchState>(switchFinder);
        expect(state.animationValue, equals(0.0));

        // 1. Pointer tap begins moving immediately on frame 1
        await tester.tap(switchFinder);
        await tester.pump(); // Starts ticker
        // Advance 20ms (first frame of 200ms animation)
        await tester.pump(const Duration(milliseconds: 20));
        expect(
          state.animationValue,
          greaterThan(0.0),
          reason:
              'Switch animation must begin moving immediately on frame 1 without delay',
        );
        expect(
          state.animationValue,
          lessThan(1.0),
          reason: 'Switch must be mid-transition on early frame',
        );

        // Complete tap animation
        await tester.pumpAndSettle();
        expect(state.animationValue, equals(1.0));
        expect(switchVal, isTrue);

        // 2. Keyboard Enter key begins moving immediately on frame 1
        focusNode.requestFocus();
        await tester.pumpAndSettle();
        expect(focusNode.hasFocus, isTrue);

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump(); // Starts ticker
        // Advance 20ms
        await tester.pump(const Duration(milliseconds: 20));
        expect(
          state.animationValue,
          lessThan(1.0),
          reason:
              'Reverse switch animation must begin moving immediately on Enter keypress',
        );
        expect(
          state.animationValue,
          greaterThan(0.0),
          reason: 'Switch must be mid-transition on early frame',
        );

        // Complete keyboard animation
        await tester.pumpAndSettle();
        expect(state.animationValue, equals(0.0));
        expect(switchVal, isFalse);
      },
    );

    testWidgets(
      'SmoothShadSwitch starts animation on tap immediately without waiting for parent didUpdateWidget',
      (tester) async {
        bool callbackFired = false;
        bool callbackValue = false;

        await tester.pumpWidget(
          _buildTestApp(
            child: LyraSwitch(
              value: false,
              onChanged: (val) {
                callbackFired = true;
                callbackValue = val;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final switchFinder = find.byType(SmoothShadSwitch);
        final state = tester.state<SmoothShadSwitchState>(switchFinder);
        expect(state.animationValue, equals(0.0));

        // Tap the switch
        await tester.tap(switchFinder);
        await tester.pump(); // Starts ticker
        await tester.pump(const Duration(milliseconds: 20));

        // Verify that animation starts immediately on tap even though parent widget did not update widget.value
        expect(callbackFired, isTrue);
        expect(callbackValue, isTrue);
        expect(
          state.animationValue,
          greaterThan(0.0),
          reason:
              'Animation must start immediately on tap rather than passively waiting for didUpdateWidget',
        );
      },
    );

    testWidgets(
      'SmoothShadSwitch reconciles and stays at 0.0 when parent rejects toggle (controlled widget)',
      (tester) async {
        bool parentValue = false;
        late StateSetter parentSetState;

        await tester.pumpWidget(
          _buildTestApp(
            child: StatefulBuilder(
              builder: (context, setState) {
                parentSetState = setState;
                return LyraSwitch(
                  value: parentValue,
                  onChanged: (newVal) {
                    // Parent rejects change: forces parentValue to stay false
                    parentSetState(() {
                      parentValue = false;
                    });
                  },
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final switchFinder = find.byType(SmoothShadSwitch);
        final state = tester.state<SmoothShadSwitchState>(switchFinder);
        expect(state.animationValue, equals(0.0));

        // Tap the switch.
        await tester.tap(switchFinder);
        // Synchronous setState inside onChanged rebuilds parent before animation ticks.
        await tester.pump();
        await tester.pumpAndSettle();

        // Controller should be reconciled to 0.0, NOT stuck or running forward to 1.0.
        expect(
          state.animationValue,
          equals(0.0),
          reason:
              'Switch must reconcile back to 0.0 when parent keeps value false',
        );
      },
    );

    testWidgets(
      'SmoothShadSwitch reconciles and stays at 1.0 when parent rejects toggle off (controlled widget)',
      (tester) async {
        bool parentValue = true;
        late StateSetter parentSetState;

        await tester.pumpWidget(
          _buildTestApp(
            child: StatefulBuilder(
              builder: (context, setState) {
                parentSetState = setState;
                return LyraSwitch(
                  value: parentValue,
                  onChanged: (newVal) {
                    // Parent rejects change: forces parentValue to stay true
                    parentSetState(() {
                      parentValue = true;
                    });
                  },
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final switchFinder = find.byType(SmoothShadSwitch);
        final state = tester.state<SmoothShadSwitchState>(switchFinder);
        expect(state.animationValue, equals(1.0));

        // Tap the switch to attempt turning off.
        await tester.tap(switchFinder);
        await tester.pump();
        await tester.pumpAndSettle();

        // Controller should reconcile back to 1.0, NOT reverse to 0.0.
        expect(
          state.animationValue,
          equals(1.0),
          reason:
              'Switch must reconcile back to 1.0 when parent keeps value true',
        );
      },
    );

    testWidgets(
      'SmoothShadSwitch provides at least 28px desktop hit target height and respects MediaQuery.disableAnimations',
      (tester) async {
        bool switchVal = false;
        late StateSetter updateState;

        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: _buildTestApp(
              child: StatefulBuilder(
                builder: (context, setState) {
                  updateState = setState;
                  return LyraSwitch(
                    key: const Key('a11y_switch'),
                    value: switchVal,
                    onChanged: (val) => updateState(() => switchVal = val),
                  );
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final switchFinder = find.byType(SmoothShadSwitch);
        final size = tester.getSize(switchFinder);
        expect(size.width, greaterThanOrEqualTo(44.0));
        expect(
          size.height,
          greaterThanOrEqualTo(28.0),
          reason: 'Desktop switch hit target height must be at least 28px',
        );

        final state = tester.state<SmoothShadSwitchState>(switchFinder);
        expect(state.animationValue, equals(0.0));

        // Tapping near top edge of 28px hit target should toggle immediately when animations are disabled
        final rect = tester.getRect(switchFinder);
        await tester.tapAt(Offset(rect.center.dx, rect.top + 1.0));
        await tester.pump();
        expect(switchVal, isTrue);
        expect(
          state.animationValue,
          equals(1.0),
          reason:
              'SmoothShadSwitch must snap immediately when MediaQuery.disableAnimations is true',
        );

        // External value change must also snap immediately without 200ms transition
        updateState(() => switchVal = false);
        await tester.pump();
        expect(
          state.animationValue,
          equals(0.0),
          reason:
              'SmoothShadSwitch must snap on didUpdateWidget when MediaQuery.disableAnimations is true',
        );
      },
    );

    testWidgets(
      'LyraCheckbox verifies initial value, toggling, and disabled state',
      (tester) async {
        bool checkedValue = false;
        bool disabledToggled = false;

        await tester.pumpWidget(
          _buildTestApp(
            child: StatefulBuilder(
              builder: (context, setState) {
                return Column(
                  children: [
                    LyraCheckbox(
                      key: const Key('active_checkbox'),
                      value: checkedValue,
                      onChanged: (val) => setState(() => checkedValue = val),
                      label: const Text('Active Option'),
                    ),
                    LyraCheckbox(
                      key: const Key('disabled_checkbox'),
                      value: true,
                      enabled: false,
                      onChanged: (_) => disabledToggled = true,
                      label: const Text('Disabled Option'),
                    ),
                  ],
                );
              },
            ),
          ),
        );

        final activeBox = find.byKey(const Key('active_checkbox'));
        final disabledBox = find.byKey(const Key('disabled_checkbox'));

        expect(activeBox, findsOneWidget);
        expect(disabledBox, findsOneWidget);
        expect(find.text('Active Option'), findsOneWidget);
        expect(find.text('Disabled Option'), findsOneWidget);

        final activeShad = tester.widget<ShadCheckbox>(activeBox);
        expect(activeShad.value, isFalse);
        expect(activeShad.enabled, isTrue);

        final disabledShad = tester.widget<ShadCheckbox>(disabledBox);
        expect(disabledShad.value, isTrue);
        expect(disabledShad.enabled, isFalse);

        // Tap active checkbox to toggle true
        await tester.tap(activeBox);
        await tester.pumpAndSettle();
        expect(checkedValue, isTrue);

        // Tap again to toggle false
        await tester.tap(activeBox);
        await tester.pumpAndSettle();
        expect(checkedValue, isFalse);

        // Tap disabled checkbox
        await tester.tap(disabledBox, warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(disabledToggled, isFalse);
      },
    );

    testWidgets(
      'LyraTooltip renders wrapped child with informational tooltip',
      (tester) async {
        await tester.pumpWidget(
          _buildTestApp(
            child: const LyraTooltip(
              message: 'Information Tooltip',
              child: Text('Hover Target'),
            ),
          ),
        );

        expect(find.text('Hover Target'), findsOneWidget);
        expect(find.byTooltip('Information Tooltip'), findsOneWidget);
        expect(find.byType(LyraTooltip), findsOneWidget);
      },
    );

    testWidgets(
      'LyraTooltip forwards excludeFromSemantics to underlying Tooltip and semantics tree',
      (tester) async {
        final semanticsHandle = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            _buildTestApp(
              child: const Column(
                children: [
                  LyraTooltip(
                    message: 'Default Semantics Tooltip',
                    child: Text('Default Target'),
                  ),
                  LyraTooltip(
                    message: 'Excluded Semantics Tooltip',
                    excludeFromSemantics: true,
                    child: Text('Excluded Target'),
                  ),
                ],
              ),
            ),
          );

          final defaultTooltip = tester.widget<Tooltip>(
            find.ancestor(
              of: find.text('Default Target'),
              matching: find.byType(Tooltip),
            ),
          );
          final excludedTooltip = tester.widget<Tooltip>(
            find.ancestor(
              of: find.text('Excluded Target'),
              matching: find.byType(Tooltip),
            ),
          );

          expect(defaultTooltip.excludeFromSemantics, isFalse);
          expect(excludedTooltip.excludeFromSemantics, isTrue);

          final defaultSemantics = tester.getSemantics(
            find.text('Default Target'),
          );
          final excludedSemantics = tester.getSemantics(
            find.text('Excluded Target'),
          );
          expect(defaultSemantics.tooltip, equals('Default Semantics Tooltip'));
          expect(excludedSemantics.tooltip, isEmpty);
        } finally {
          semanticsHandle.dispose();
        }
      },
    );

    testWidgets('LyraSkeleton renders placeholder with specified dimensions', (
      tester,
    ) async {
      await tester.pumpWidget(
        _buildTestApp(
          child: const Column(
            children: [
              LyraSkeleton(width: 120.0, height: 16.0),
              LyraSkeleton(width: 48.0, height: 48.0),
            ],
          ),
        ),
      );

      expect(find.byType(LyraSkeleton), findsNWidgets(2));
      final skeletons = tester
          .widgetList<LyraSkeleton>(find.byType(LyraSkeleton))
          .toList();
      expect(skeletons[0].width, equals(120.0));
      expect(skeletons[0].height, equals(16.0));
      expect(skeletons[1].width, equals(48.0));
      expect(skeletons[1].height, equals(48.0));
    });

    testWidgets('LyraTable renders static header and rows', (tester) async {
      int? tappedRow;

      await tester.pumpWidget(
        _buildTestApp(
          child: LyraTable(
            headers: const [Text('Header 1'), Text('Header 2')],
            rows: const [
              [Text('Row 1 Cell 1'), Text('Row 1 Cell 2')],
              [Text('Row 2 Cell 1'), Text('Row 2 Cell 2')],
            ],
            onRowTap: (index) => tappedRow = index,
          ),
        ),
      );

      expect(find.text('Header 1'), findsOneWidget);
      expect(find.text('Header 2'), findsOneWidget);
      expect(find.text('Row 1 Cell 1'), findsOneWidget);
      expect(find.text('Row 2 Cell 2'), findsOneWidget);

      await tester.tap(find.text('Row 1 Cell 1'));
      await tester.pumpAndSettle();
      expect(tappedRow, equals(1));
    });

    testWidgets('LyraTable.builder renders virtualized list with header', (
      tester,
    ) async {
      final items = List.generate(50, (i) => 'Track item #$i');

      await tester.pumpWidget(
        _buildTestApp(
          child: SizedBox(
            height: 400.0,
            child: LyraTable.builder(
              header: const SizedBox(
                key: Key('table_header_container'),
                height: 40.0,
                child: Text('Table Header Sticky'),
              ),
              itemCount: items.length,
              itemExtent: 48.0,
              itemBuilder: (context, index) {
                return Text(items[index]);
              },
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('table_header_container')), findsOneWidget);
      expect(find.text('Table Header Sticky'), findsOneWidget);
      expect(find.text('Track item #0'), findsOneWidget);
      expect(find.byType(ListView), findsOneWidget);
    });
  });

  group('Dynamic Theme Switching', () {
    testWidgets(
      'Toggling theme switches tokens and ShadTheme brightness and colors synchronously in a single frame',
      (tester) async {
        final themeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
        addTearDown(themeNotifier.dispose);

        late LyraThemeTokens currentTokens;
        late ShadThemeData currentShadTheme;

        final testWidget = Builder(
          builder: (context) {
            currentTokens = LyraDesignSystemScope.of(context).tokens;
            currentShadTheme = ShadTheme.of(context);
            return Column(
              children: [
                LyraButton.secondary(child: Text('Active Selection Item')),
                LyraCard(child: Text('Card Content')),
              ],
            );
          },
        );

        await tester.pumpWidget(
          _buildTestApp(child: testWidget, themeNotifier: themeNotifier),
        );
        await tester.pump();

        // Verify initial Dark Theme
        expect(currentTokens.isDark, isTrue);
        expect(currentTokens.background, equals(LyraColors.charcoal950));
        expect(currentTokens.card, equals(LyraColors.charcoal850));
        expect(currentTokens.secondary, equals(LyraColors.charcoal750));
        expect(currentShadTheme.brightness, equals(Brightness.dark));
        expect(
          currentShadTheme.colorScheme.card,
          equals(const ShadZincColorScheme.dark().card),
        );

        // Switch to Light Theme (single frame 0ms)
        themeNotifier.value = ThemeMode.light;
        await tester.pump();

        // Verify updated Light Theme synchronously in the exact same frame
        expect(currentTokens.isDark, isFalse);
        expect(currentTokens.background, equals(const Color(0xFFFFFFFF)));
        expect(currentTokens.card, equals(const Color(0xFFFFFFFF)));
        expect(currentTokens.secondary, equals(LyraColors.zinc100));
        expect(currentTokens.text, equals(LyraColors.zinc950));
        expect(currentShadTheme.brightness, equals(Brightness.light));
        expect(
          currentShadTheme.colorScheme.secondary,
          equals(const ShadZincColorScheme.light().secondary),
        );
        expect(
          currentShadTheme.colorScheme.card,
          equals(const ShadZincColorScheme.light().card),
        );

        // Switch back to Dark Theme (single frame 0ms)
        themeNotifier.value = ThemeMode.dark;
        await tester.pump();

        expect(currentTokens.isDark, isTrue);
        expect(currentShadTheme.brightness, equals(Brightness.dark));
      },
    );
  });
}
