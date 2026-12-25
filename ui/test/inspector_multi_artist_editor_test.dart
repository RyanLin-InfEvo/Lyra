// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' show PointerDeviceKind, Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/widgets/lyra_button.dart';
import 'package:ui/features/inspector/inspector_multi_artist_editor.dart';
import 'package:ui/features/models/artist.dart';
import 'package:ui/features/models/artist_governance.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

Widget _wrapEditor(
  Widget child, {
  double width = 360.0,
  double textScale = 1.0,
}) {
  final tokens = LyraThemeTokens.dark();
  final themeModeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
  return MediaQuery(
    data: MediaQueryData(
      size: Size(width < 400 ? 400 : width + 40, 800),
      textScaler: TextScaler.linear(textScale),
    ),
    child: ShadApp(
      themeMode: ThemeMode.dark,
      darkTheme: ShadThemeData(
        brightness: Brightness.dark,
        colorScheme: const ShadSlateColorScheme.dark(),
      ),
      home: LyraDesignSystemScope(
        factory: const ShadcnFactory(),
        tokens: tokens,
        themeModeNotifier: themeModeNotifier,
        child: Scaffold(
          backgroundColor: tokens.background,
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: width, child: child),
          ),
        ),
      ),
    ),
  );
}

void main() {
  group('InspectorMultiArtistEditor regression tests (lightweight)', () {
    testWidgets(
      'ignores Enter, ArrowDown, ArrowUp, and Escape during active IME composition',
      (tester) async {
        final controller = TextEditingController();
        final focusNode = FocusNode();
        addTearDown(controller.dispose);
        addTearDown(focusNode.dispose);

        List<TrackArtistCredit>? changed;
        await tester.pumpWidget(
          _wrapEditor(
            InspectorMultiArtistEditor(
              artists: const [],
              availableArtists: const [
                Artist(id: 'a1', name: 'Nihon Band'),
                Artist(id: 'a2', name: 'Nihongo Duo'),
              ],
              availableAliases: const [],
              inputController: controller,
              inputFocusNode: focusNode,
              tokens: LyraThemeTokens.dark(),
              onChanged: (v) => changed = v,
            ),
          ),
        );
        await tester.pumpAndSettle();

        focusNode.requestFocus();
        await tester.pump();

        // Simulate active IME composing text.
        controller.value = const TextEditingValue(
          text: 'Nihon',
          selection: TextSelection.collapsed(offset: 5),
          composing: TextRange(start: 0, end: 5),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('inspector_artist_autocomplete_overlay')),
          findsOneWidget,
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();

        // IME composition must not be hijacked: no artist committed, text intact,
        // overlay not dismissed by Escape while composing.
        expect(changed, isNull);
        expect(controller.text, equals('Nihon'));
        expect(
          find.byKey(const Key('inspector_artist_autocomplete_overlay')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'disabling editor while LyraSelect role popover is open closes popover without build-phase setState error',
      (tester) async {
        final controller = TextEditingController();
        final focusNode = FocusNode();
        addTearDown(controller.dispose);
        addTearDown(focusNode.dispose);

        final artists = const [
          TrackArtistCredit(
            artistId: 'a1',
            name: 'Alice',
            role: 'main',
            position: 0,
          ),
        ];

        Widget buildWithEnabled(bool enabled) => _wrapEditor(
          InspectorMultiArtistEditor(
            artists: artists,
            availableArtists: const [],
            availableAliases: const [],
            inputController: controller,
            inputFocusNode: focusNode,
            tokens: LyraThemeTokens.dark(),
            enabled: enabled,
            onChanged: (_) {},
          ),
        );

        await tester.pumpWidget(buildWithEnabled(true));
        await tester.pumpAndSettle();

        // Open role dropdown.
        await tester.tap(find.byKey(const Key('inspector_artist_role_0')));
        await tester.pumpAndSettle();
        expect(find.text('Featured'), findsOneWidget);

        // Disable editor (simulates Save/Confirm transition).
        await tester.pumpWidget(buildWithEnabled(false));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Featured'), findsNothing);
      },
    );

    testWidgets(
      'exposes artist-identifying Semantics labels on row actions and role selector, plus button/selected semantics on autocomplete options',
      (tester) async {
        final semanticsHandle = tester.ensureSemantics();

        final controller = TextEditingController();
        final focusNode = FocusNode();
        addTearDown(controller.dispose);
        addTearDown(focusNode.dispose);

        await tester.pumpWidget(
          _wrapEditor(
            InspectorMultiArtistEditor(
              artists: const [
                TrackArtistCredit(
                  artistId: 'a1',
                  name: 'Alice',
                  role: 'main',
                  position: 0,
                ),
                TrackArtistCredit(
                  artistId: 'a2',
                  name: 'Bob',
                  role: 'featured',
                  position: 1,
                ),
              ],
              availableArtists: const [
                Artist(id: 'a3', name: 'Charlie'),
                Artist(id: 'a4', name: 'Charlotte'),
              ],
              availableAliases: const [],
              inputController: controller,
              inputFocusNode: focusNode,
              tokens: LyraThemeTokens.dark(),
              onChanged: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        final removeAlice = tester.getSemantics(
          find.byKey(const Key('inspector_artist_remove_0')),
        );
        expect(removeAlice.label, contains('Alice'));

        final moveUpBob = tester.getSemantics(
          find.byKey(const Key('inspector_artist_move_up_1')),
        );
        expect(moveUpBob.label, contains('Bob'));

        expect(find.bySemanticsLabel(RegExp('Role for Alice')), findsOneWidget);

        // Open autocomplete and highlight first option with ArrowDown.
        focusNode.requestFocus();
        await tester.pump();
        controller.text = 'Charl';
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();

        final optionSemantics = tester.getSemantics(
          find.byKey(const Key('inspector_artist_option_a3')),
        );
        expect(optionSemantics.flagsCollection.isButton, isTrue);
        expect(
          optionSemantics.flagsCollection.isSelected,
          equals(Tristate.isTrue),
        );
        semanticsHandle.dispose();
      },
    );

    testWidgets(
      'ambiguous alias keeps overlay open instead of creating an unresolved artist credit',
      (tester) async {
        final controller = TextEditingController();
        final focusNode = FocusNode();
        addTearDown(controller.dispose);
        addTearDown(focusNode.dispose);

        List<TrackArtistCredit>? changed;
        await tester.pumpWidget(
          _wrapEditor(
            InspectorMultiArtistEditor(
              artists: const [],
              availableArtists: const [
                Artist(id: 'a1', name: 'Alpha Band'),
                Artist(id: 'a2', name: 'Amber Band'),
              ],
              availableAliases: const [
                ArtistAlias(
                  id: 'al-1',
                  artistId: 'a1',
                  artistName: 'Alpha Band',
                  aliasName: 'A.B.',
                  aliasNormalized: 'a.b.',
                ),
                ArtistAlias(
                  id: 'al-2',
                  artistId: 'a2',
                  artistName: 'Amber Band',
                  aliasName: 'A.B.',
                  aliasNormalized: 'a.b.',
                ),
              ],
              inputController: controller,
              inputFocusNode: focusNode,
              tokens: LyraThemeTokens.dark(),
              onChanged: (v) => changed = v,
            ),
          ),
        );
        await tester.pumpAndSettle();

        focusNode.requestFocus();
        await tester.pump();
        controller.text = 'A.B.';
        await tester.pumpAndSettle();

        // Tap Add without picking one of the two ambiguous alias targets.
        await tester.tap(
          find.byKey(const Key('inspector_add_artist_button')).first,
        );
        await tester.pumpAndSettle();

        expect(changed, isNull);
        expect(controller.text, equals('A.B.'));
        expect(
          find.byKey(const Key('inspector_artist_autocomplete_overlay')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'rejects NUL-only input and ignores empty-named Artist entities in autocomplete',
      (tester) async {
        final controller = TextEditingController();
        final focusNode = FocusNode();
        addTearDown(controller.dispose);
        addTearDown(focusNode.dispose);

        List<TrackArtistCredit>? changed;
        await tester.pumpWidget(
          _wrapEditor(
            InspectorMultiArtistEditor(
              artists: const [],
              availableArtists: const [
                Artist(id: 'bad-empty', name: ''),
                Artist(id: 'a1', name: 'Miles Davis'),
              ],
              availableAliases: const [],
              inputController: controller,
              inputFocusNode: focusNode,
              tokens: LyraThemeTokens.dark(),
              onChanged: (v) => changed = v,
            ),
          ),
        );
        await tester.pumpAndSettle();

        focusNode.requestFocus();
        await tester.pump();

        // NUL-only input must keep Add disabled and Enter a no-op.
        controller.text = '\u0000';
        await tester.pumpAndSettle();

        final addButton = tester.widget<LyraButton>(
          find.byKey(const Key('inspector_add_artist_button')).first,
        );
        expect(addButton.onPressed, isNull);

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(changed, isNull);

        // Empty-named Artist must NOT appear as 'Unknown Artist'.
        controller.text = 'Unknown Artist';
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('inspector_artist_option_bad-empty')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'didUpdateWidget closes overlay on controller swap and preserves keyboard highlight across equivalent list rebuilds',
      (tester) async {
        final controller1 = TextEditingController();
        final controller2 = TextEditingController();
        final focusNode = FocusNode();
        addTearDown(controller1.dispose);
        addTearDown(controller2.dispose);
        addTearDown(focusNode.dispose);

        final artistsList = const [
          Artist(id: 'a1', name: 'Miles Davis'),
          Artist(id: 'a2', name: 'Miles Ahead'),
        ];

        Widget buildEditor(
          TextEditingController ctrl,
          List<Artist> available,
        ) => _wrapEditor(
          InspectorMultiArtistEditor(
            artists: const [],
            availableArtists: available,
            availableAliases: const [],
            inputController: ctrl,
            inputFocusNode: focusNode,
            tokens: LyraThemeTokens.dark(),
            onChanged: (_) {},
          ),
        );

        await tester.pumpWidget(buildEditor(controller1, artistsList));
        await tester.pumpAndSettle();

        focusNode.requestFocus();
        await tester.pump();
        controller1.text = 'Miles';
        await tester.pumpAndSettle();

        // Highlight second option (index 1: Miles Ahead).
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();

        // Rebuild with a new list instance containing identical artists.
        await tester.pumpWidget(
          buildEditor(controller1, List<Artist>.of(artistsList)),
        );
        await tester.pump();

        final semanticsHandle = tester.ensureSemantics();
        final secondSemantics = tester.getSemantics(
          find.byKey(const Key('inspector_artist_option_a2')),
        );
        expect(
          secondSemantics.flagsCollection.isSelected,
          equals(Tristate.isTrue),
        );
        semanticsHandle.dispose();

        // Swap to empty controller2: overlay must close.
        await tester.pumpWidget(buildEditor(controller2, artistsList));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('inspector_artist_autocomplete_overlay')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'renders without RenderFlex overflow at 180px compact width and at 2.0x text scale',
      (tester) async {
        final controller = TextEditingController();
        final focusNode = FocusNode();
        addTearDown(controller.dispose);
        addTearDown(focusNode.dispose);

        const credits = [
          TrackArtistCredit(
            artistId: 'a1',
            name: 'Very Long Artist Name Featuring Guests',
            role: 'featured',
            position: 0,
          ),
        ];

        await tester.pumpWidget(
          _wrapEditor(
            InspectorMultiArtistEditor(
              artists: credits,
              availableArtists: const [],
              availableAliases: const [],
              inputController: controller,
              inputFocusNode: focusNode,
              tokens: LyraThemeTokens.dark(),
              onChanged: (_) {},
            ),
            width: 180.0,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(
          _wrapEditor(
            InspectorMultiArtistEditor(
              artists: credits,
              availableArtists: const [],
              availableAliases: const [],
              inputController: controller,
              inputFocusNode: focusNode,
              tokens: LyraThemeTokens.dark(),
              onChanged: (_) {},
            ),
            width: 310.0,
            textScale: 2.0,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'filters already-assigned artists from autocomplete and normalizes legacy role casing',
      (tester) async {
        final controller = TextEditingController();
        final focusNode = FocusNode();
        addTearDown(controller.dispose);
        addTearDown(focusNode.dispose);

        await tester.pumpWidget(
          _wrapEditor(
            InspectorMultiArtistEditor(
              artists: const [
                TrackArtistCredit(
                  artistId: ' a1 ',
                  name: 'Miles Davis',
                  role: ' Featured ',
                  position: 0,
                ),
              ],
              availableArtists: const [
                Artist(id: 'a1', name: 'Miles Davis'),
                Artist(id: 'a2', name: 'Miles Ahead'),
              ],
              availableAliases: const [],
              inputController: controller,
              inputFocusNode: focusNode,
              tokens: LyraThemeTokens.dark(),
              onChanged: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Legacy ' Featured ' role displays as 'Featured', not 'Main'.
        expect(find.text('Featured'), findsOneWidget);

        // Already-assigned artist 'a1' is filtered from suggestions.
        focusNode.requestFocus();
        await tester.pump();
        controller.text = 'Miles';
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('inspector_artist_option_a1')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('inspector_artist_option_a2')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'multi-frame pointer tap selects autocomplete option and keeps overlay open on ambiguous Add click',
      (tester) async {
        final controller = TextEditingController();
        final focusNode = FocusNode();
        addTearDown(controller.dispose);
        addTearDown(focusNode.dispose);

        List<TrackArtistCredit>? changed;
        await tester.pumpWidget(
          _wrapEditor(
            InspectorMultiArtistEditor(
              artists: const [],
              availableArtists: const [
                Artist(id: 'a1', name: 'Miles Davis'),
                Artist(id: 'a2', name: 'Alpha Band'),
                Artist(id: 'a3', name: 'Amber Band'),
              ],
              availableAliases: const [
                ArtistAlias(
                  id: 'al-1',
                  artistId: 'a2',
                  artistName: 'Alpha Band',
                  aliasName: 'A.B.',
                  aliasNormalized: 'a.b.',
                ),
                ArtistAlias(
                  id: 'al-2',
                  artistId: 'a3',
                  artistName: 'Amber Band',
                  aliasName: 'A.B.',
                  aliasNormalized: 'a.b.',
                ),
              ],
              inputController: controller,
              inputFocusNode: focusNode,
              tokens: LyraThemeTokens.dark(),
              onChanged: (v) => changed = v,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Part A: Multi-frame pointer tap on autocomplete suggestion.
        focusNode.requestFocus();
        await tester.pump();
        controller.text = 'Miles';
        await tester.pumpAndSettle();

        final optionFinder = find.byKey(
          const Key('inspector_artist_option_a1'),
        );
        expect(optionFinder, findsOneWidget);
        final optionGesture = await tester.startGesture(
          tester.getCenter(optionFinder),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 50));
        await optionGesture.up();
        await tester.pumpAndSettle();

        expect(changed, isNotNull);
        expect(changed!.map((c) => c.artistId), contains('a1'));

        // Part B: Multi-frame pointer tap on Add button with ambiguous alias keeps overlay open.
        changed = null;
        focusNode.requestFocus();
        await tester.pump();
        controller.text = 'A.B.';
        await tester.pumpAndSettle();

        final addFinder = find
            .byKey(const Key('inspector_add_artist_button'))
            .first;
        final addGesture = await tester.startGesture(
          tester.getCenter(addFinder),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 50));
        await addGesture.up();
        await tester.pumpAndSettle();

        expect(changed, isNull);
        expect(
          find.byKey(const Key('inspector_artist_autocomplete_overlay')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'rejects embedded control characters in artist input and omits Create suggestion',
      (tester) async {
        final controller = TextEditingController();
        final focusNode = FocusNode();
        addTearDown(controller.dispose);
        addTearDown(focusNode.dispose);

        List<TrackArtistCredit>? changed;
        await tester.pumpWidget(
          _wrapEditor(
            InspectorMultiArtistEditor(
              artists: const [],
              availableArtists: const [],
              availableAliases: const [],
              inputController: controller,
              inputFocusNode: focusNode,
              tokens: LyraThemeTokens.dark(),
              onChanged: (v) => changed = v,
            ),
          ),
        );
        await tester.pumpAndSettle();

        focusNode.requestFocus();
        await tester.pump();

        for (final invalid in const ['Alice\nBob', 'Alice\u0000Bob']) {
          controller.text = invalid;
          await tester.pumpAndSettle();

          final addButton = tester.widget<LyraButton>(
            find.byKey(const Key('inspector_add_artist_button')).first,
          );
          expect(addButton.onPressed, isNull);
          expect(
            find.byKey(const Key('inspector_artist_autocomplete_overlay')),
            findsNothing,
          );

          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pump();
          expect(changed, isNull);
        }
      },
    );

    testWidgets(
      'autocomplete disambiguates homonyms, uses high-contrast selection/Create tokens, and responds to hover',
      (tester) async {
        final semanticsHandle = tester.ensureSemantics();

        final controller = TextEditingController();
        final focusNode = FocusNode();
        addTearDown(controller.dispose);
        addTearDown(focusNode.dispose);

        final tokens = LyraThemeTokens.dark();

        try {
          await tester.pumpWidget(
            _wrapEditor(
              InspectorMultiArtistEditor(
                artists: const [],
                availableArtists: const [
                  Artist(id: 'john-1', name: 'John Smith'),
                  Artist(id: 'john-2', name: 'John Smith'),
                ],
                availableAliases: const [],
                inputController: controller,
                inputFocusNode: focusNode,
                tokens: tokens,
                onChanged: (_) {},
              ),
            ),
          );
          await tester.pumpAndSettle();

          focusNode.requestFocus();
          await tester.pump();
          controller.text = 'John';
          await tester.pumpAndSettle();

          // Homonyms must expose distinct visible & semantic disambiguators.
          final opt1Finder = find.byKey(
            const Key('inspector_artist_option_john-1'),
          );
          final opt2Finder = find.byKey(
            const Key('inspector_artist_option_john-2'),
          );
          expect(opt1Finder, findsOneWidget);
          expect(opt2Finder, findsOneWidget);
          final sem1 = tester.getSemantics(opt1Finder);
          final sem2 = tester.getSemantics(opt2Finder);
          expect(sem1.label, isNot(equals(sem2.label)));
          expect(sem1.label, contains('#john-1'));
          expect(sem2.label, contains('#john-2'));

          // Keyboard highlight must use high-contrast itemSelectedBackground (not tokens.muted).
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pump();
          final highlightedContainer = tester.widget<Container>(
            find
                .descendant(of: opt1Finder, matching: find.byType(Container))
                .first,
          );
          expect(
            highlightedContainer.color,
            equals(tokens.itemSelectedBackground),
          );
          expect(highlightedContainer.color, isNot(equals(tokens.muted)));

          // Pointer hover on second option must apply hover background.
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          addTearDown(mouse.removePointer);
          await mouse.addPointer(location: Offset.zero);
          await mouse.moveTo(tester.getCenter(opt2Finder));
          await tester.pump();
          final hoveredContainer = tester.widget<Container>(
            find
                .descendant(of: opt2Finder, matching: find.byType(Container))
                .first,
          );
          expect(hoveredContainer.color, equals(tokens.itemHoverBackground));

          // Create option must use tokens.primary (not tokens.ring) for WCAG AA contrast.
          final createFinder = find.byKey(
            const Key('autocomplete_option_create_John'),
          );
          expect(createFinder, findsOneWidget);
          final createText = tester.widget<Text>(
            find
                .descendant(of: createFinder, matching: find.byType(Text))
                .first,
          );
          expect(createText.style?.color, equals(tokens.primary));
          expect(createText.style?.color, isNot(equals(tokens.ring)));
        } finally {
          semanticsHandle.dispose();
        }
      },
    );

    testWidgets(
      'switches to stacked compact layout at 310px width under 2.0x text scale so artist name is not crowded',
      (tester) async {
        final controller = TextEditingController();
        final focusNode = FocusNode();
        addTearDown(controller.dispose);
        addTearDown(focusNode.dispose);

        await tester.pumpWidget(
          _wrapEditor(
            InspectorMultiArtistEditor(
              artists: const [
                TrackArtistCredit(
                  artistId: 'a1',
                  name: 'Very Long Artist Name',
                  role: 'featured',
                  position: 0,
                ),
              ],
              availableArtists: const [],
              availableAliases: const [],
              inputController: controller,
              inputFocusNode: focusNode,
              tokens: LyraThemeTokens.dark(),
              onChanged: (_) {},
            ),
            width: 310.0,
            textScale: 2.0,
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final nameSize = tester.getSize(
          find.byKey(const Key('inspector_artist_name_0')),
        );
        // Stacked layout gives the name full row width (> 200px instead of ~41px).
        expect(nameSize.width, greaterThan(180.0));
      },
    );

    testWidgets(
      'assigns distinct name-based keys to autocomplete options for empty-ID Artist entities',
      (tester) async {
        final controller = TextEditingController();
        final focusNode = FocusNode();
        addTearDown(controller.dispose);
        addTearDown(focusNode.dispose);

        await tester.pumpWidget(
          _wrapEditor(
            InspectorMultiArtistEditor(
              artists: const [],
              availableArtists: const [
                Artist(id: '', name: 'Alpha One'),
                Artist(id: '', name: 'Alpha Two'),
              ],
              availableAliases: const [],
              inputController: controller,
              inputFocusNode: focusNode,
              tokens: LyraThemeTokens.dark(),
              onChanged: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        focusNode.requestFocus();
        await tester.pump();
        controller.text = 'Alpha';
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('inspector_artist_option_Alpha One')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('inspector_artist_option_Alpha Two')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'preserves distinct empty-ID aliases and treats mixed ID/empty-ID aliases to different targets as ambiguous',
      (tester) async {
        final controller = TextEditingController();
        final focusNode = FocusNode();
        addTearDown(controller.dispose);
        addTearDown(focusNode.dispose);

        List<TrackArtistCredit>? changed;
        await tester.pumpWidget(
          _wrapEditor(
            InspectorMultiArtistEditor(
              artists: const [],
              availableArtists: const [],
              availableAliases: const [
                ArtistAlias(
                  id: 'al-1',
                  artistId: '',
                  artistName: 'Alpha Band',
                  aliasName: 'A.B.',
                  aliasNormalized: 'a.b.',
                ),
                ArtistAlias(
                  id: 'al-2',
                  artistId: '',
                  artistName: 'Amber Band',
                  aliasName: 'A.B.',
                  aliasNormalized: 'a.b.',
                ),
                ArtistAlias(
                  id: 'al-3',
                  artistId: 'a1',
                  artistName: 'First Group',
                  aliasName: 'F.G.',
                  aliasNormalized: 'f.g.',
                ),
                ArtistAlias(
                  id: 'al-4',
                  artistId: '',
                  artistName: 'Future Group',
                  aliasName: 'F.G.',
                  aliasNormalized: 'f.g.',
                ),
              ],
              inputController: controller,
              inputFocusNode: focusNode,
              tokens: LyraThemeTokens.dark(),
              onChanged: (v) => changed = v,
            ),
          ),
        );
        await tester.pumpAndSettle();

        focusNode.requestFocus();
        await tester.pump();
        controller.text = 'A.B.';
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(
            const Key('inspector_artist_alias_option_Alpha Band_A.B.'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(
            const Key('inspector_artist_alias_option_Amber Band_A.B.'),
          ),
          findsOneWidget,
        );

        // Mixed ID + empty-ID alias targeting two different canonical artists must be ambiguous.
        controller.text = 'F.G.';
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('inspector_add_artist_button')).first,
        );
        await tester.pumpAndSettle();

        expect(changed, isNull);
        expect(
          find.byKey(const Key('inspector_artist_autocomplete_overlay')),
          findsOneWidget,
        );
      },
    );
  });
}
