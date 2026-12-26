// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/widgets/lyra_select.dart';

Widget _buildSelectTestApp({
  required Widget child,
  ThemeMode themeMode = ThemeMode.dark,
}) {
  final isDark = themeMode == ThemeMode.dark;
  final tokens = isDark ? LyraThemeTokens.dark() : LyraThemeTokens.light();
  final shadTheme = ShadThemeData(
    brightness: isDark ? Brightness.dark : Brightness.light,
    colorScheme: isDark
        ? const ShadZincColorScheme.dark()
        : const ShadZincColorScheme.light(),
  );

  return ShadApp(
    title: 'LyraSelect Test',
    debugShowCheckedModeBanner: false,
    home: ShadTheme(
      data: shadTheme,
      child: LyraDesignSystemScope(
        factory: const ShadcnFactory(),
        tokens: tokens,
        themeModeNotifier: ValueNotifier(themeMode),
        child: Scaffold(body: Center(child: child)),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LyraSelect Component Tests', () {
    testWidgets('Renders trigger with placeholder when value is null', (
      tester,
    ) async {
      await tester.pumpWidget(
        _buildSelectTestApp(
          child: const LyraSelect<String>(
            placeholder: 'Choose item...',
            items: [
              LyraSelectItem(value: 'a', label: 'Option A'),
              LyraSelectItem(value: 'b', label: 'Option B'),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Choose item...'), findsOneWidget);
      expect(find.byIcon(LucideIcons.chevronDown), findsOneWidget);
    });

    testWidgets('Renders selected item label and opens overlay on click', (
      tester,
    ) async {
      String? selectedValue = 'b';

      await tester.pumpWidget(
        _buildSelectTestApp(
          child: StatefulBuilder(
            builder: (context, setState) {
              return LyraSelect<String>(
                key: const Key('test_select'),
                value: selectedValue,
                items: const [
                  LyraSelectItem(value: 'a', label: 'Option A'),
                  LyraSelectItem(value: 'b', label: 'Option B'),
                  LyraSelectItem(value: 'c', label: 'Option C'),
                ],
                onChanged: (val) => setState(() => selectedValue = val),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Option B'), findsOneWidget);

      // Open dropdown
      await tester.tap(find.byKey(const Key('test_select')));
      await tester.pumpAndSettle();

      // All options are now visible in the overlay
      expect(find.text('Option A'), findsOneWidget);
      expect(find.text('Option B'), findsWidgets); // trigger + overlay
      expect(find.text('Option C'), findsOneWidget);

      // Select Option C
      await tester.tap(find.text('Option C'));
      await tester.pumpAndSettle();

      expect(selectedValue, equals('c'));
      expect(find.text('Option C'), findsOneWidget);
      // Overlay is closed, Option A is no longer visible
      expect(find.text('Option A'), findsNothing);
    });

    testWidgets('Closes overlay on click outside', (tester) async {
      await tester.pumpWidget(
        _buildSelectTestApp(
          child: Stack(
            children: const [
              Positioned(
                top: 50,
                left: 50,
                child: LyraSelect<String>(
                  key: Key('test_select'),
                  value: 'a',
                  items: [
                    LyraSelectItem(value: 'a', label: 'Alpha'),
                    LyraSelectItem(value: 'b', label: 'Beta'),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open select
      await tester.tap(find.byKey(const Key('test_select')));
      await tester.pumpAndSettle();
      expect(find.text('Beta'), findsOneWidget);

      // Tap outside overlay (at bottom-right corner)
      await tester.tapAt(const Offset(400, 400));
      await tester.pumpAndSettle();

      expect(find.text('Beta'), findsNothing);
    });

    testWidgets('Closes overlay when Escape key is pressed', (tester) async {
      await tester.pumpWidget(
        _buildSelectTestApp(
          child: const LyraSelect<String>(
            key: Key('test_select'),
            value: 'a',
            items: [
              LyraSelectItem(value: 'a', label: 'Alpha'),
              LyraSelectItem(value: 'b', label: 'Beta'),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open select
      await tester.tap(find.byKey(const Key('test_select')));
      await tester.pumpAndSettle();
      expect(find.text('Beta'), findsOneWidget);

      // Send Escape key event
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.text('Beta'), findsNothing);
    });

    testWidgets('Disabled state does not open overlay on tap', (tester) async {
      await tester.pumpWidget(
        _buildSelectTestApp(
          child: const LyraSelect<String>(
            key: Key('test_select'),
            enabled: false,
            value: 'a',
            items: [
              LyraSelectItem(value: 'a', label: 'Alpha'),
              LyraSelectItem(value: 'b', label: 'Beta'),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap disabled select
      await tester.tap(find.byKey(const Key('test_select')));
      await tester.pumpAndSettle();

      expect(find.text('Beta'), findsNothing);
    });

    testWidgets('Custom triggerBuilder renders custom trigger widget', (
      tester,
    ) async {
      await tester.pumpWidget(
        _buildSelectTestApp(
          child: LyraSelect<String>(
            key: const Key('custom_select'),
            value: 'custom_val',
            items: const [
              LyraSelectItem(value: 'custom_val', label: 'Custom Label'),
              LyraSelectItem(value: 'other_val', label: 'Other Label'),
            ],
            triggerBuilder: (context, selectedItem) {
              return Container(
                key: const Key('custom_trigger_box'),
                child: Text('TRIGGER: ${selectedItem?.label}'),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('custom_trigger_box')), findsOneWidget);
      expect(find.text('TRIGGER: Custom Label'), findsOneWidget);

      // Tap custom trigger
      await tester.tap(find.byKey(const Key('custom_trigger_box')));
      await tester.pumpAndSettle();

      expect(find.text('Other Label'), findsOneWidget);
    });

    testWidgets(
      'Keyboard navigation: Tab focus, Enter to open, ArrowDown to navigate, Enter to select',
      (tester) async {
        String? selectedValue;
        await tester.pumpWidget(
          _buildSelectTestApp(
            child: StatefulBuilder(
              builder: (context, setState) {
                return LyraSelect<String>(
                  key: const Key('kb_select'),
                  value: selectedValue,
                  placeholder: 'Select fruit...',
                  items: const [
                    LyraSelectItem(value: 'apple', label: 'Apple'),
                    LyraSelectItem(value: 'banana', label: 'Banana'),
                    LyraSelectItem(value: 'cherry', label: 'Cherry'),
                  ],
                  onChanged: (val) => setState(() => selectedValue = val),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Tab into the select trigger
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();

        // 2. Press Enter to open
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(find.text('Apple'), findsOneWidget);
        expect(find.text('Banana'), findsOneWidget);
        expect(find.text('Cherry'), findsOneWidget);

        // 3. Arrow down to navigate to second item ('Banana')
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();

        // 4. Press Enter to select
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(selectedValue, equals('banana'));
        expect(find.text('Banana'), findsOneWidget);
        expect(find.text('Cherry'), findsNothing); // overlay closed
      },
    );

    testWidgets(
      'Width constraint safety: renders inside unconstrained horizontal flex without exception',
      (tester) async {
        await tester.pumpWidget(
          _buildSelectTestApp(
            child: Row(
              children: const [
                LyraSelect<String>(
                  key: Key('unconstrained_select'),
                  items: [LyraSelectItem(value: '1', label: 'Item 1')],
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('unconstrained_select')), findsOneWidget);
      },
    );

    testWidgets('Dynamically setting enabled to false closes open overlay', (
      tester,
    ) async {
      bool isEnabled = true;
      await tester.pumpWidget(
        _buildSelectTestApp(
          child: StatefulBuilder(
            builder: (context, setState) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ElevatedButton(
                    key: const Key('toggle_btn'),
                    onPressed: () => setState(() => isEnabled = false),
                    child: const Text('Disable'),
                  ),
                  const SizedBox(height: 100),
                  LyraSelect<String>(
                    key: const Key('dynamic_select'),
                    enabled: isEnabled,
                    value: '1',
                    items: const [
                      LyraSelectItem(value: '1', label: 'Option 1'),
                      LyraSelectItem(value: '2', label: 'Option 2'),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open select
      await tester.tap(find.byKey(const Key('dynamic_select')));
      await tester.pumpAndSettle();
      expect(find.text('Option 2'), findsOneWidget);

      // Disable select
      await tester.tap(find.byKey(const Key('toggle_btn')));
      await tester.pumpAndSettle();

      expect(find.text('Option 2'), findsNothing); // overlay closed
    });

    testWidgets(
      'Dark mode idle trigger uses visible charcoal700 border instead of dim charcoal800',
      (tester) async {
        await tester.pumpWidget(
          _buildSelectTestApp(
            themeMode: ThemeMode.dark,
            child: const LyraSelect<String>(
              key: Key('dark_border_select'),
              value: 'a',
              items: [
                LyraSelectItem(value: 'a', label: 'Alpha'),
                LyraSelectItem(value: 'b', label: 'Beta'),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();

        final container = tester.widget<Container>(
          find.descendant(
            of: find.byKey(const Key('dark_border_select')),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is Container &&
                  w.decoration is BoxDecoration &&
                  (w.decoration! as BoxDecoration).border != null,
            ),
          ),
        );
        final border =
            (container.decoration! as BoxDecoration).border! as Border;
        expect(border.top.color, equals(LyraColors.charcoal700));
      },
    );

    testWidgets(
      'Popover width matches trigger width inside loose Wrap instead of stretching to parent maxWidth',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          _buildSelectTestApp(
            child: Align(
              alignment: Alignment.topLeft,
              child: Padding(
                padding: const EdgeInsets.all(24.0),
                child: SizedBox(
                  width: 1100.0,
                  child: Wrap(
                    spacing: 12.0,
                    children: const [
                      LyraSelect<String>(
                        key: Key('fixed_width_select'),
                        width: 176.0,
                        value: 'a',
                        items: [
                          LyraSelectItem(value: 'a', label: 'Needs Review'),
                          LyraSelectItem(value: 'b', label: 'All Staged'),
                        ],
                      ),
                      LyraSelect<String>(
                        key: Key('auto_width_select'),
                        value: 'x',
                        items: [
                          LyraSelectItem(value: 'x', label: 'Compact'),
                          LyraSelectItem(value: 'y', label: 'Other'),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Explicit width inside loose Wrap
        final fixedTriggerRect = tester.getRect(
          find.byKey(const Key('fixed_width_select')),
        );
        expect(fixedTriggerRect.width, closeTo(176.0, 1.0));

        await tester.tap(find.byKey(const Key('fixed_width_select')));
        await tester.pumpAndSettle();

        final fixedMenuRect = tester.getRect(
          find.ancestor(
            of: find.text('All Staged'),
            matching: find.byType(ListView),
          ),
        );
        expect(fixedMenuRect.width, closeTo(fixedTriggerRect.width, 2.0));
        expect(fixedMenuRect.left, closeTo(fixedTriggerRect.left, 2.0));
        expect(fixedMenuRect.right, lessThan(400.0));

        // Close first dropdown
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        // 2. Auto-sized trigger inside loose Wrap
        final autoTriggerRect = tester.getRect(
          find.byKey(const Key('auto_width_select')),
        );
        expect(autoTriggerRect.width, lessThan(200.0));

        await tester.tap(find.byKey(const Key('auto_width_select')));
        await tester.pumpAndSettle();

        final autoMenuRect = tester.getRect(
          find.ancestor(
            of: find.text('Other'),
            matching: find.byType(ListView),
          ),
        );
        expect(autoMenuRect.width, closeTo(autoTriggerRect.width, 2.0));
        expect(autoMenuRect.left, closeTo(autoTriggerRect.left, 2.0));
        expect(autoMenuRect.right, lessThan(600.0));
      },
    );

    testWidgets(
      'Popover near right viewport edge shifts left to stay within viewport margin',
      (tester) async {
        tester.view.physicalSize = const Size(800, 600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          _buildSelectTestApp(
            child: Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.only(top: 24.0, right: 8.0),
                child: const LyraSelect<String>(
                  key: Key('right_edge_select'),
                  width: 80.0,
                  popoverWidth: 200.0,
                  value: 'a',
                  items: [
                    LyraSelectItem(value: 'a', label: 'Alpha'),
                    LyraSelectItem(value: 'b', label: 'Beta'),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('right_edge_select')));
        await tester.pumpAndSettle();

        final menuRect = tester.getRect(
          find.ancestor(of: find.text('Beta'), matching: find.byType(ListView)),
        );
        expect(menuRect.width, closeTo(200.0, 2.0));
        expect(menuRect.right, lessThanOrEqualTo(800.0 - 12.0 + 1.0));
        expect(menuRect.left, greaterThanOrEqualTo(12.0 - 1.0));
      },
    );

    testWidgets(
      'Renders disabled opacity, tokens.ring focus outline, and button semantics',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          final darkTokens = LyraThemeTokens.dark();

          // 1. Enabled state: Semantics(button: true, enabled: true) and tokens.ring focus outline
          await tester.pumpWidget(
            _buildSelectTestApp(
              child: const LyraSelect<String>(
                key: Key('a11y_enabled_select'),
                value: 'a',
                items: [
                  LyraSelectItem(value: 'a', label: 'Alpha'),
                  LyraSelectItem(value: 'b', label: 'Beta'),
                ],
              ),
            ),
          );
          await tester.pumpAndSettle();

          final enabledFinder = find.byKey(const Key('a11y_enabled_select'));
          final enabledSemantics = tester.getSemantics(enabledFinder);
          expect(
            enabledSemantics,
            matchesSemantics(
              isButton: true,
              hasEnabledState: true,
              isEnabled: true,
              isFocusable: true,
              hasFocusAction: true,
              hasTapAction: true,
              label: 'Alpha',
            ),
          );

          // Focus via FocusNode inside LyraSelect
          final focusWidget = tester.widget<Focus>(
            find
                .descendant(of: enabledFinder, matching: find.byType(Focus))
                .first,
          );
          focusWidget.focusNode!.requestFocus();
          await tester.pumpAndSettle();

          final triggerContainer = tester.widget<Container>(
            find
                .descendant(of: enabledFinder, matching: find.byType(Container))
                .first,
          );
          final decoration = triggerContainer.decoration as BoxDecoration?;
          expect(decoration, isNotNull);
          expect(decoration!.border, isNotNull);
          expect(decoration.border!.top.color, equals(darkTokens.ring));

          // 2. Disabled state: Opacity < 1.0 and Semantics(button: true, enabled: false)
          await tester.pumpWidget(
            _buildSelectTestApp(
              child: const LyraSelect<String>(
                key: Key('a11y_disabled_select'),
                enabled: false,
                value: 'a',
                items: [
                  LyraSelectItem(value: 'a', label: 'Alpha'),
                  LyraSelectItem(value: 'b', label: 'Beta'),
                ],
              ),
            ),
          );
          await tester.pumpAndSettle();

          final disabledFinder = find.byKey(const Key('a11y_disabled_select'));
          final disabledOpacities = tester
              .widgetList<Opacity>(
                find.descendant(
                  of: disabledFinder,
                  matching: find.byType(Opacity),
                ),
              )
              .where((w) => w.opacity < 1.0);
          expect(
            disabledOpacities,
            isNotEmpty,
            reason: 'Disabled LyraSelect must reduce visual opacity',
          );

          final disabledSemantics = tester.getSemantics(disabledFinder);
          expect(
            disabledSemantics,
            matchesSemantics(
              isButton: true,
              hasEnabledState: true,
              isEnabled: false,
              label: 'Alpha',
            ),
          );
        } finally {
          handle.dispose();
        }
      },
    );

    testWidgets(
      'Merges semantics cleanly into enclosing Semantics container and avoids double-dimming triggerBuilder',
      (tester) async {
        final handle = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            _buildSelectTestApp(
              child: Semantics(
                key: const Key('outer_role_semantics'),
                container: true,
                label: 'Role for Miles Davis',
                value: 'Main',
                child: LyraSelect<String>(
                  value: 'main',
                  items: const [
                    LyraSelectItem(value: 'main', label: 'Main'),
                    LyraSelectItem(value: 'featured', label: 'Featured'),
                  ],
                  triggerBuilder: (context, selectedItem) => ExcludeSemantics(
                    child: Text(selectedItem?.label ?? 'Main'),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final outerSemantics = tester.getSemantics(
            find.byKey(const Key('outer_role_semantics')),
          );
          expect(
            outerSemantics.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
            reason:
                'Outer Semantics container must inherit tap action from LyraSelect',
          );
          expect(
            outerSemantics.childrenCount,
            equals(0),
            reason:
                'LyraSelect must not create a nested child button SemanticsNode',
          );

          // Disabled custom triggerBuilder must not be wrapped in an extra Opacity(0.5)
          await tester.pumpWidget(
            _buildSelectTestApp(
              child: LyraSelect<String>(
                key: const Key('disabled_custom_select'),
                enabled: false,
                value: 'main',
                items: const [LyraSelectItem(value: 'main', label: 'Main')],
                triggerBuilder: (context, selectedItem) =>
                    Text(selectedItem?.label ?? 'Main'),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final customOpacities = tester
              .widgetList<Opacity>(
                find.descendant(
                  of: find.byKey(const Key('disabled_custom_select')),
                  matching: find.byType(Opacity),
                ),
              )
              .where((w) => w.opacity < 1.0);
          expect(
            customOpacities,
            isEmpty,
            reason:
                'Custom triggerBuilder owns its disabled opacity and must not be double-dimmed',
          );
        } finally {
          handle.dispose();
        }
      },
    );
  });
}
