// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/material.dart' show MaterialApp, ThemeMode;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/features/common/artist_autocomplete_input.dart';
import 'package:ui/features/common/metadata_autocomplete_field.dart';
import 'package:ui/features/import/import_queue_controller.dart';
import 'package:ui/features/import/import_workspace.dart';
import 'package:ui/features/import/metadata_parser_view.dart';
import 'package:ui/features/metadata_engine/ai_assistant_settings.dart';
import 'package:ui/features/metadata_engine/deterministic_metadata_gate.dart';
import 'package:ui/features/metadata_engine/secret_store.dart';
import 'package:ui/features/models/track_probe.dart';
import 'package:ui/platform/file_picker.dart';

Widget _wrapTestApp({
  required Widget child,
  double width = 1280.0,
  double height = 960.0,
  double textScale = 1.0,
  bool isDark = false,
}) {
  final tokens = isDark ? LyraThemeTokens.dark() : LyraThemeTokens.light();
  final shadTheme = ShadThemeData(
    brightness: isDark ? Brightness.dark : Brightness.light,
    colorScheme: isDark
        ? const ShadZincColorScheme.dark()
        : const ShadZincColorScheme.light(),
  );
  return ShadTheme(
    data: shadTheme,
    child: LyraDesignSystemScope(
      factory: const ShadcnFactory(),
      tokens: tokens,
      themeModeNotifier: ValueNotifier<ThemeMode>(
        isDark ? ThemeMode.dark : ThemeMode.light,
      ),
      child: MaterialApp(
        builder: (context, appChild) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            size: Size(width, height),
            textScaler: TextScaler.linear(textScale),
          ),
          child: appChild!,
        ),
        home: Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(width: width, height: height, child: child),
        ),
      ),
    ),
  );
}

MetadataProbeItem _makeItem(
  String id, {
  String? relativePath,
  String rawTitle = 'Track Title',
  String rawArtist = 'Solo Artist',
  String? rawAlbum = 'Debut Album',
}) {
  final rel = relativePath ?? 'AlbumA/$id.flac';
  return MetadataProbeItem(
    itemId: id,
    sourcePath: '/music/$rel',
    relativePath: rel,
    rawTitle: rawTitle,
    rawArtist: rawArtist,
    rawArtists: <String>[rawArtist],
    rawAlbum: rawAlbum,
  );
}

void _setViewport(
  WidgetTester tester, {
  double width = 1280.0,
  double height = 960.0,
}) {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  group('ImportWorkspace — Interactive Import Guide Dialog', () {
    testWidgets(
      'opens on demand, navigates interactive stages, keeps privacy collapsed by default, and closes cleanly',
      (tester) async {
        _setViewport(tester);
        final queueController = ImportQueueController();
        addTearDown(queueController.dispose);

        await tester.pumpWidget(
          _wrapTestApp(
            child: ImportWorkspace(queueController: queueController),
          ),
        );
        await tester.pumpAndSettle();

        // Quiet default: guide dialog is not shown until requested.
        expect(find.byKey(const Key('import_guide_dialog')), findsNothing);
        final guideBtn = find
            .byKey(const Key('import_workspace_guide_btn'))
            .first;
        expect(guideBtn, findsOneWidget);

        await tester.tap(guideBtn);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('import_guide_dialog')).first,
          findsOneWidget,
        );
        expect(find.text('Stage Files & Read-Only Probe'), findsOneWidget);
        expect(find.text('Staging Queue'), findsOneWidget);

        // Privacy guarantees start collapsed by default.
        expect(
          find.byKey(const Key('import_guide_privacy_content')),
          findsNothing,
        );

        // Clicking Tier 0 Gate node shows how clean vs dirty data is decided.
        await tester.tap(find.byKey(const Key('import_guide_stage_tier0')));
        await tester.pumpAndSettle();
        expect(
          find.text('Tier 0 Gate — How Dirty Data Is Decided'),
          findsOneWidget,
        );
        expect(find.text('Auto-Clean (Skips AI Completely)'), findsOneWidget);
        expect(find.text('Flagged as Dirty (Routes to AI)'), findsOneWidget);

        // Clicking Adaptive Router node displays the typeset LaTeX sampling & bypass formulas.
        final routerNode = find.byKey(
          const Key('import_guide_stage_adaptive_router'),
        );
        await tester.tap(routerNode);
        await tester.pumpAndSettle();
        expect(
          find.text('Adaptive Router — Sampling & Bypass Formula'),
          findsOneWidget,
        );
        expect(find.byKey(const Key('import_guide_formula_0')), findsOneWidget);
        expect(find.byKey(const Key('import_guide_formula_1')), findsOneWidget);
        expect(find.byKey(const Key('import_guide_formula_2')), findsOneWidget);
        expect(find.byKey(const Key('import_guide_formula_3')), findsOneWidget);

        // VS Code-style synchronized symbol highlighting: hovering `r` in Card 2
        // highlights the matching `r` occurrence in Card 3 with ZERO size/position
        // shift and ZERO horizontal squeeze of adjacent text to its right.
        final rInCard2 = find.byKey(const Key('math_var_r_formula2'));
        final rInCard3 = find.byKey(const Key('math_var_r_formula3'));
        final rightOfR2 = find.text(' = clamp(');
        Container varContainer(Finder varFinder) => tester.widget<Container>(
          find
              .descendant(of: varFinder, matching: find.byType(Container))
              .first,
        );
        expect(
          (varContainer(rInCard3).decoration! as BoxDecoration).color,
          equals(const Color(0x00000000)),
        );
        final r2RectBefore = tester.getRect(rInCard2);
        final r3RectBefore = tester.getRect(rInCard3);
        final rightOfR2RectBefore = tester.getRect(rightOfR2);

        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(mouse.removePointer);
        await mouse.addPointer(location: Offset.zero);
        await tester.pump();
        await mouse.moveTo(tester.getCenter(rInCard2));
        await tester.pump();
        expect(
          (varContainer(rInCard2).decoration! as BoxDecoration).color,
          isNot(equals(const Color(0x00000000))),
        );
        expect(
          (varContainer(rInCard3).decoration! as BoxDecoration).color,
          isNot(equals(const Color(0x00000000))),
        );
        // Hovering must not resize/shift the variable or compress text to its right.
        expect(tester.getRect(rInCard2), equals(r2RectBefore));
        expect(tester.getRect(rInCard3), equals(r3RectBefore));
        expect(tester.getRect(rightOfR2), equals(rightOfR2RectBefore));

        await mouse.moveTo(Offset.zero);
        await tester.pump();
        expect(
          (varContainer(rInCard3).decoration! as BoxDecoration).color,
          equals(const Color(0x00000000)),
        );

        // Pinning variable `d` and Shift/Ctrl multi-selecting `p_bypass` in
        // Adaptive Router assigns each variable its own distinct color and
        // persists both highlights across node switches (Tier 1 & Tier 2).
        final dInCard1 = find.byKey(const Key('math_var_d_formula1'));
        final pBypassInCard3 = find.byKey(
          const Key('math_var_p_bypass_formula3'),
        );
        await tester.tap(dInCard1);
        await tester.pumpAndSettle();
        final dColor =
            (varContainer(dInCard1).decoration! as BoxDecoration).color;
        expect(dColor, isNot(equals(const Color(0x00000000))));

        // Shift+click adds `p_bypass` without clearing `d`, using a distinct color.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        try {
          await tester.tap(pBypassInCard3);
          await tester.pumpAndSettle();
        } finally {
          await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        }
        final pBypassColor =
            (varContainer(pBypassInCard3).decoration! as BoxDecoration).color;
        expect(pBypassColor, isNot(equals(const Color(0x00000000))));
        expect(pBypassColor, isNot(equals(dColor)));
        expect(
          (varContainer(dInCard1).decoration! as BoxDecoration).color,
          equals(dColor),
        );

        // Interactive Tier 1 Triage switch updates workflow routing & node state live.
        expect(find.text('Sample & decide'), findsOneWidget);
        expect(find.text('Fast AI filter'), findsOneWidget);
        await tester.tap(find.byKey(const Key('import_guide_triage_toggle')));
        await tester.pumpAndSettle();
        expect(find.text('Direct to Tier 2'), findsOneWidget);
        expect(find.text('Skipped (Off)'), findsOneWidget);
        expect(
          find.byKey(const Key('math_var_N_formula1_off')),
          findsOneWidget,
        );
        // Toggle back on.
        await tester.tap(find.byKey(const Key('import_guide_triage_toggle')));
        await tester.pumpAndSettle();
        expect(find.text('Sample & decide'), findsOneWidget);

        // Next button advances to Tier 1 Triage; both `d` and `p_bypass` stay
        // highlighted in their own colors.
        final nextBtn = find
            .byKey(const Key('import_guide_next_stage_btn'))
            .first;
        await tester.tap(nextBtn);
        await tester.pumpAndSettle();
        expect(
          find.text('Tier 1 Triage — Fast Batch Screening'),
          findsOneWidget,
        );
        final dInTier1 = find.byKey(const Key('math_var_d_tier1'));
        final pBypassInTier1 = find.byKey(const Key('math_var_p_bypass_tier1'));
        expect(
          (varContainer(dInTier1).decoration! as BoxDecoration).color,
          equals(dColor),
        );
        expect(
          (varContainer(pBypassInTier1).decoration! as BoxDecoration).color,
          equals(pBypassColor),
        );

        // Ctrl+click toggles off `p_bypass` while preserving `d` across Tier 2 Parser.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        try {
          await tester.tap(pBypassInTier1);
          await tester.pumpAndSettle();
        } finally {
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        }
        expect(
          (varContainer(pBypassInTier1).decoration! as BoxDecoration).color,
          equals(const Color(0x00000000)),
        );
        expect(
          (varContainer(dInTier1).decoration! as BoxDecoration).color,
          equals(dColor),
        );

        // Advancing to Tier 2 Parser keeps `d` highlighted; plain click on `d`
        // (when it is the sole pinned symbol) unpins it cleanly.
        await tester.tap(
          find.byKey(const Key('import_guide_stage_tier2_parser')),
        );
        await tester.pumpAndSettle();
        final dInTier2 = find.byKey(const Key('math_var_d_tier2'));
        final pBypassInTier2 = find.byKey(const Key('math_var_p_bypass_tier2'));
        expect(
          (varContainer(dInTier2).decoration! as BoxDecoration).color,
          equals(dColor),
        );
        expect(
          (varContainer(pBypassInTier2).decoration! as BoxDecoration).color,
          equals(const Color(0x00000000)),
        );
        await tester.tap(dInTier2);
        await tester.pumpAndSettle();
        expect(
          (varContainer(dInTier2).decoration! as BoxDecoration).color,
          equals(const Color(0x00000000)),
        );

        // Dragging the workflow canvas pans it and shows the Reset view button.
        final beforePos = tester.getTopLeft(
          find.byKey(const Key('import_guide_stage_stage')),
        );
        expect(
          find.byKey(const Key('import_guide_reset_pan_btn')),
          findsNothing,
        );
        await tester.drag(
          find.byKey(const Key('import_guide_canvas_pan_area')),
          const Offset(-40.0, 0.0),
        );
        await tester.pumpAndSettle();
        final afterPos = tester.getTopLeft(
          find.byKey(const Key('import_guide_stage_stage')),
        );
        expect(afterPos.dx, lessThan(beforePos.dx));
        expect(
          find.byKey(const Key('import_guide_reset_pan_btn')).first,
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('import_guide_reset_pan_btn')).first,
        );
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(find.byKey(const Key('import_guide_stage_stage'))),
          equals(beforePos),
        );

        // Expand collapsed-by-default privacy guarantees at the bottom.
        final privacyToggle = find.byKey(
          const Key('import_guide_privacy_toggle'),
        );
        await tester.ensureVisible(privacyToggle);
        await tester.tap(privacyToggle);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('import_guide_privacy_content')),
          findsOneWidget,
        );
        expect(find.textContaining('never audio data'), findsOneWidget);
        expect(
          find.textContaining('Inspect AI Requests Before Sending'),
          findsOneWidget,
        );

        // Close dialog via Done button.
        await tester.tap(find.byKey(const Key('import_guide_close_btn')).first);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('import_guide_dialog')), findsNothing);
      },
    );

    testWidgets(
      'guide dialog renders without overflow on narrow 360px viewport with 1.5x text scale in Dark and Light themes',
      (tester) async {
        _setViewport(tester, width: 360.0, height: 640.0);
        for (final isDark in const <bool>[false, true]) {
          final queueController = ImportQueueController();
          await tester.pumpWidget(
            _wrapTestApp(
              width: 360.0,
              height: 640.0,
              textScale: 1.5,
              isDark: isDark,
              child: ImportWorkspace(queueController: queueController),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(
            find.byKey(const Key('import_workspace_guide_btn')).first,
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('import_guide_dialog')).first,
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);

          await tester.tap(
            find.byKey(const Key('import_guide_close_btn')).first,
          );
          await tester.pumpAndSettle();
          queueController.dispose();
        }
      },
    );
  });

  group('MetadataParserView — Batch Selection, Shift+Click & Group Toggle', () {
    testWidgets(
      'batch bar (Select All / Clear / Invert), folder group checkbox, and Shift+Click range selection work cleanly',
      (tester) async {
        _setViewport(tester, width: 1280.0, height: 1600.0);
        final items = <MetadataProbeItem>[
          _makeItem('t1', relativePath: 'AlbumA/01.flac', rawTitle: 'One'),
          _makeItem('t2', relativePath: 'AlbumA/02.flac', rawTitle: 'Two'),
          _makeItem('t3', relativePath: 'AlbumB/03.flac', rawTitle: 'Three'),
        ];
        final latest = <MetadataProposalDraft>[];

        await tester.pumpWidget(
          _wrapTestApp(
            height: 1600.0,
            child: MetadataParserView(
              items: items,
              groupByTopLevelFolder: true,
              onDraftsChanged: (drafts) {
                latest
                  ..clear()
                  ..addAll(drafts);
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Clear Selection unchecks all rows.
        await tester.tap(
          find.byKey(const Key('metadata_parser_clear_selection_btn')).first,
        );
        await tester.pumpAndSettle();
        expect(latest.every((d) => !d.approved && !d.selected), isTrue);
        expect(find.text('0 of 3 included'), findsOneWidget);

        // Folder group checkbox selects only AlbumA (t1, t2).
        await tester.tap(
          find.byKey(const Key('metadata_parser_group_checkbox_AlbumA')).first,
        );
        await tester.pumpAndSettle();
        expect(
          latest.where((d) => d.approved).map((d) => d.probeItem.itemId),
          equals(<String>['t1', 't2']),
        );
        expect(find.text('2 of 3 included'), findsOneWidget);

        // Invert flips selection to only t3.
        await tester.tap(
          find.byKey(const Key('metadata_parser_invert_selection_btn')).first,
        );
        await tester.pumpAndSettle();
        expect(
          latest.where((d) => d.approved).map((d) => d.probeItem.itemId),
          equals(<String>['t3']),
        );

        // Shift+Click range select: click t1 header strip (sets anchor=t1, included=true),
        // then Shift+Click t3 header strip to include t1..t3.
        await tester.tap(
          find.byKey(const Key('metadata_parser_clear_selection_btn')).first,
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('metadata_row_select_strip_t1')));
        await tester.pumpAndSettle();
        expect(
          latest.where((d) => d.approved).map((d) => d.probeItem.itemId),
          equals(<String>['t1']),
        );

        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        try {
          await tester.tap(
            find.byKey(const Key('metadata_row_select_strip_t3')),
          );
          await tester.pumpAndSettle();
        } finally {
          await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        }
        expect(
          latest.where((d) => d.approved).map((d) => d.probeItem.itemId),
          equals(<String>['t1', 't2', 't3']),
        );
        expect(find.text('3 of 3 included'), findsOneWidget);
      },
    );
  });

  group('MetadataParserView — Explicit Artist Role Dropdown', () {
    testWidgets(
      'removes cycle-role helper copy, ignores taps on artist name, and selects role from dropdown',
      (tester) async {
        _setViewport(tester);
        final item = _makeItem(
          'role-1',
          rawTitle: 'Nocturne',
          rawArtist: 'Claudio Abbado',
        );
        final latest = <MetadataProposalDraft>[];

        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              onDraftsChanged: (drafts) {
                latest
                  ..clear()
                  ..addAll(drafts);
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Legacy cycle-role copy is removed.
        expect(find.textContaining('select chip to cycle role'), findsNothing);
        expect(find.text('Artists'), findsOneWidget);

        // Tapping artist name does not accidentally change role.
        final chipFinder = find.byKey(
          const Key('metadata_artist_chip_role-1_claudio abbado'),
        );
        await tester.tap(
          find.descendant(
            of: chipFinder,
            matching: find.text('Claudio Abbado'),
          ),
        );
        await tester.pumpAndSettle();
        expect(latest.single.artists.single.role, ArtistCreditRole.main);

        // Opening role dropdown and picking Conductor updates draft immediately.
        await tester.tap(
          find.byKey(
            const Key('metadata_artist_role_select_role-1_claudio abbado'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Conductor').last);
        await tester.pumpAndSettle();
        expect(latest.single.artists.single.role, ArtistCreditRole.conductor);
        expect(latest.single.isManuallyEdited, isTrue);

        // Remove button still removes the artist cleanly.
        await tester.tap(
          find.descendant(of: chipFinder, matching: find.byIcon(LucideIcons.x)),
        );
        await tester.pumpAndSettle();
        expect(latest.single.artists, isEmpty);
      },
    );
  });

  group('MetadataParserView — Album, Work & Artist Library Autocomplete', () {
    testWidgets(
      'suggests existing Albums, Works, canonical Artists and Aliases, and still allows creating new names',
      (tester) async {
        _setViewport(tester);
        final libraryContext = KnownLibraryContext(
          artistNames: const <String>['Yorushika', 'Joe Hisaishi'],
          aliasesByAlias: const <String, List<String>>{
            'ヨルシカ': <String>['Yorushika'],
          },
          albums: const <String>['Plagiarism', 'Spirited Away OST'],
          works: const <String>['Symphony No. 9', 'One Summer Day'],
        );
        final item = _makeItem(
          'ac-1',
          rawTitle: 'Track 1',
          rawArtist: 'Joe Hisaishi',
          rawAlbum: '',
        );
        final latest = <MetadataProposalDraft>[];

        await tester.pumpWidget(
          _wrapTestApp(
            child: MetadataParserView(
              items: <MetadataProbeItem>[item],
              libraryContext: libraryContext,
              onDraftsChanged: (drafts) {
                latest
                  ..clear()
                  ..addAll(drafts);
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Album autocomplete
        final albumInput = find
            .byKey(const Key('metadata_album_input_ac-1'))
            .first;
        await tester.tap(albumInput);
        await tester.enterText(albumInput, 'Spir');
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('autocomplete_option_Spirited Away OST')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('autocomplete_option_Spirited Away OST')),
        );
        await tester.pumpAndSettle();
        expect(latest.single.album, 'Spirited Away OST');
        expect(latest.single.isManuallyEdited, isTrue);

        // 2. Work autocomplete
        final workInput = find
            .byKey(const Key('metadata_work_input_ac-1'))
            .first;
        await tester.tap(workInput);
        await tester.enterText(workInput, 'Symph');
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('autocomplete_option_Symphony No. 9')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('autocomplete_option_Symphony No. 9')),
        );
        await tester.pumpAndSettle();
        expect(latest.single.work, 'Symphony No. 9');

        // 3. Artist alias autocomplete resolves to canonical artist name
        final artistInput = find
            .byKey(const Key('metadata_add_artist_input_ac-1'))
            .first;
        await tester.tap(artistInput);
        await tester.enterText(artistInput, 'ヨル');
        await tester.pumpAndSettle();
        final aliasOption = find.byKey(
          const Key('artist_autocomplete_alias_ヨルシカ_Yorushika'),
        );
        expect(aliasOption, findsOneWidget);
        await tester.tap(aliasOption);
        await tester.pumpAndSettle();
        expect(
          latest.single.artists.map((a) => a.name).toList(),
          contains('Yorushika'),
        );

        // 4. Brand-new artist creation via Create option
        await tester.tap(artistInput);
        await tester.enterText(artistInput, 'Brand New Guest');
        await tester.pumpAndSettle();
        final createOption = find.byKey(
          const Key('artist_autocomplete_create_Brand New Guest'),
        );
        expect(createOption, findsOneWidget);
        await tester.tap(createOption);
        await tester.pumpAndSettle();
        expect(
          latest.single.artists.map((a) => a.name).toList(),
          contains('Brand New Guest'),
        );
      },
    );

    testWidgets(
      'Audit F1 & F2: parent rebuild preserves keyboard highlight, keeps Esc-dismissed overlay closed, and Tab has no ghost stops',
      (tester) async {
        _setViewport(tester);
        final libraryContext = KnownLibraryContext(
          artistNames: const <String>['Yorushika', 'Yorushika Acoustic'],
          aliasesByAlias: const <String, List<String>>{
            'ヨルシカ': <String>['Yorushika'],
          },
          albums: const <String>['Plagiarism'],
          works: const <String>['Symphony No. 9'],
        );
        final items = <MetadataProbeItem>[
          _makeItem(
            'ac-f1',
            rawTitle: 'Track 1',
            rawArtist: 'Solo Artist',
            rawAlbum: '',
          ),
          _makeItem(
            'ac-f2',
            rawTitle: 'Track 2',
            rawArtist: 'Other Artist',
            rawAlbum: '',
          ),
        ];
        final latest = <MetadataProposalDraft>[];

        await tester.pumpWidget(
          _wrapTestApp(
            height: 1200.0,
            child: MetadataParserView(
              items: items,
              libraryContext: libraryContext,
              onDraftsChanged: (drafts) {
                latest
                  ..clear()
                  ..addAll(drafts);
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // F2: Verify single Tab from Title lands on Track #, and single Tab from Track # lands directly in Album EditableText (no ghost Focus stop).
        final titleInput = find
            .byKey(const Key('metadata_title_input_ac-f1'))
            .first;
        final trackNumInput = find
            .byKey(const Key('metadata_track_num_input_ac-f1'))
            .first;
        final albumInput = find
            .byKey(const Key('metadata_album_input_ac-f1'))
            .first;
        await tester.tap(titleInput);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final trackNumEditable = tester.widget<EditableText>(
          find.descendant(
            of: trackNumInput,
            matching: find.byType(EditableText),
          ),
        );
        expect(trackNumEditable.focusNode.hasFocus, isTrue);

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final albumEditable = tester.widget<EditableText>(
          find.descendant(of: albumInput, matching: find.byType(EditableText)),
        );
        expect(albumEditable.focusNode.hasFocus, isTrue);

        // F1a: Open artist autocomplete, ArrowDown to highlight 2nd option,
        // trigger parent rebuild (toggle row 2), then Enter must commit 2nd option.
        final artistInput = find
            .byKey(const Key('metadata_add_artist_input_ac-f1'))
            .first;
        await tester.tap(artistInput);
        await tester.enterText(artistInput, 'Yorushika');
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('artist_autocomplete_option_Yorushika')),
          findsOneWidget,
        );
        expect(
          find.byKey(
            const Key('artist_autocomplete_option_Yorushika Acoustic'),
          ),
          findsOneWidget,
        );

        // ArrowDown twice: index 0 (Yorushika) -> index 1 (Yorushika Acoustic).
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();

        // Trigger parent rebuild (simulating background probe / catalog update).
        await tester.pumpWidget(
          _wrapTestApp(
            height: 1200.0,
            child: MetadataParserView(
              items: items,
              libraryContext: libraryContext,
              onDraftsChanged: (drafts) {
                latest
                  ..clear()
                  ..addAll(drafts);
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(
          latest
              .firstWhere((d) => d.probeItem.itemId == 'ac-f1')
              .artists
              .map((a) => a.name)
              .toList(),
          contains('Yorushika Acoustic'),
        );

        // F1b: Press Escape to dismiss overlay, then trigger parent rebuild -> must stay closed.
        await tester.tap(artistInput);
        await tester.enterText(artistInput, 'Yorushika');
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('artist_autocomplete_option_Yorushika')),
          findsOneWidget,
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('artist_autocomplete_option_Yorushika')),
          findsNothing,
        );

        await tester.pumpWidget(
          _wrapTestApp(
            height: 1200.0,
            child: MetadataParserView(
              items: items,
              libraryContext: libraryContext,
              onDraftsChanged: (drafts) {
                latest
                  ..clear()
                  ..addAll(drafts);
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('artist_autocomplete_option_Yorushika')),
          findsNothing,
        );
      },
    );
  });

  group('ImportGuideDialog — Keyboard Accessibility (Audit F4)', () {
    testWidgets(
      'pipeline stage nodes and Data & Privacy toggle support keyboard focus and Enter/Space activation',
      (tester) async {
        _setViewport(tester);
        final queueController = ImportQueueController();
        addTearDown(queueController.dispose);

        await tester.pumpWidget(
          _wrapTestApp(
            child: ImportWorkspace(queueController: queueController),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('import_workspace_guide_btn')).first,
        );
        await tester.pumpAndSettle();

        // Focus Adaptive Router node and activate via Enter.
        final aiStageFinder = find.byKey(
          const Key('import_guide_stage_adaptive_router'),
        );
        final aiFocusNode = Focus.of(
          tester.element(
            find
                .descendant(
                  of: aiStageFinder,
                  matching: find.byType(GestureDetector),
                )
                .first,
          ),
        );
        aiFocusNode.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(
          find.text('Adaptive Router — Sampling & Bypass Formula'),
          findsOneWidget,
        );

        // Focus privacy toggle and activate via Space.
        final privacyToggle = find.byKey(
          const Key('import_guide_privacy_toggle'),
        );
        await tester.ensureVisible(privacyToggle);
        final privacyFocusNode = Focus.of(tester.element(privacyToggle));
        privacyFocusNode.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('import_guide_privacy_content')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'showImportGuideDialog works when LyraDesignSystemScope is mounted inside MaterialApp.home',
      (tester) async {
        _setViewport(tester);
        final queueController = ImportQueueController();
        addTearDown(queueController.dispose);
        final tokens = LyraThemeTokens.dark();

        await tester.pumpWidget(
          ShadTheme(
            data: ShadThemeData(
              brightness: Brightness.dark,
              colorScheme: const ShadZincColorScheme.dark(),
            ),
            child: MaterialApp(
              home: LyraDesignSystemScope(
                factory: const ShadcnFactory(),
                tokens: tokens,
                themeModeNotifier: ValueNotifier<ThemeMode>(ThemeMode.dark),
                child: ImportWorkspace(queueController: queueController),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('import_workspace_guide_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('import_guide_dialog')).first,
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('ImportWorkspace & MetadataParserView — Collapsible Folders & Capsules', () {
    testWidgets(
      'folder groups collapse/expand independently of group checkbox, and folder capsules support click-focus and right-click menu',
      (tester) async {
        _setViewport(tester, width: 1280.0, height: 1200.0);
        final queueController = ImportQueueController();
        addTearDown(queueController.dispose);
        queueController.enqueuePaths(const <String>[
          '/music/AlbumA/01.flac',
          '/music/AlbumA/02.flac',
          '/music/AlbumB/03.flac',
        ], startProbing: false);

        await tester.pumpWidget(
          _wrapTestApp(
            width: 1280.0,
            height: 1200.0,
            child: ImportWorkspace(queueController: queueController),
          ),
        );
        await tester.pumpAndSettle();

        // Both folders' tracks are initially visible.
        expect(
          find.byKey(const Key('metadata_diff_row_/music/AlbumA/01.flac')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('metadata_diff_row_/music/AlbumB/03.flac')),
          findsOneWidget,
        );

        // Clicking AlbumA folder header toggle collapses AlbumA tracks while leaving AlbumB visible.
        await tester.tap(
          find.byKey(const Key('metadata_parser_group_toggle_AlbumA')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('metadata_diff_row_/music/AlbumA/01.flac')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('metadata_diff_row_/music/AlbumB/03.flac')),
          findsOneWidget,
        );

        // Clicking AlbumA group checkbox toggles inclusion WITHOUT expanding AlbumA.
        await tester.tap(
          find.byKey(const Key('metadata_parser_group_checkbox_AlbumA')).first,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('metadata_diff_row_/music/AlbumA/01.flac')),
          findsNothing,
        );
        expect(find.text('1 of 3 included'), findsOneWidget);

        // Left-clicking AlbumA folder capsule focuses AlbumA and auto-expands it.
        final albumAChip = find.byKey(
          const Key('import_workspace_folder_chip_AlbumA'),
        );
        await tester.tap(albumAChip);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('metadata_diff_row_/music/AlbumA/01.flac')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('metadata_diff_row_/music/AlbumB/03.flac')),
          findsNothing,
        );

        // Batch bar "Show All Folders" clears active folder filter.
        final showAllBtn = find
            .byKey(const Key('metadata_parser_clear_folder_filter_btn'))
            .first;
        expect(showAllBtn, findsOneWidget);
        await tester.tap(showAllBtn);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('metadata_diff_row_/music/AlbumB/03.flac')),
          findsOneWidget,
        );

        // Collapse All / Expand All in batch bar collapses and restores both folders.
        final collapseAllBtn = find
            .byKey(const Key('metadata_parser_toggle_collapse_all_btn'))
            .first;
        await tester.tap(collapseAllBtn);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('metadata_diff_row_/music/AlbumA/01.flac')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('metadata_diff_row_/music/AlbumB/03.flac')),
          findsNothing,
        );
        await tester.tap(collapseAllBtn);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('metadata_diff_row_/music/AlbumA/01.flac')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('metadata_diff_row_/music/AlbumB/03.flac')),
          findsOneWidget,
        );

        // Keyboard focus + Enter on AlbumB folder group header toggle collapses it.
        final albumBToggle = find.byKey(
          const Key('metadata_parser_group_toggle_AlbumB'),
        );
        final albumBFocusNode = Focus.of(tester.element(albumBToggle));
        albumBFocusNode.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('metadata_diff_row_/music/AlbumB/03.flac')),
          findsNothing,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('metadata_diff_row_/music/AlbumB/03.flac')),
          findsOneWidget,
        );

        // Right-clicking AlbumA capsule opens context menu -> Include All in Folder.
        await tester.tap(albumAChip, buttons: kSecondaryMouseButton);
        await tester.pumpAndSettle();
        final includeAllItem = find.byKey(
          const Key('import_folder_menu_include_AlbumA'),
        );
        expect(includeAllItem, findsOneWidget);
        await tester.tap(includeAllItem);
        await tester.pumpAndSettle();
        expect(find.text('3 of 3 included'), findsOneWidget);

        // Right-clicking AlbumA capsule -> Remove Folder from Queue removes AlbumA
        // while keeping AlbumB capsule & right-click menu cleanly intact.
        await tester.tap(albumAChip, buttons: kSecondaryMouseButton);
        await tester.pumpAndSettle();
        final removeFolderItem = find.byKey(
          const Key('import_folder_menu_remove_AlbumA'),
        );
        expect(removeFolderItem, findsOneWidget);
        await tester.tap(removeFolderItem);
        await tester.pumpAndSettle();
        expect(albumAChip, findsNothing);

        final albumBChip = find.byKey(
          const Key('import_workspace_folder_chip_AlbumB'),
        );
        expect(albumBChip, findsOneWidget);
        await tester.tap(albumBChip, buttons: kSecondaryMouseButton);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('import_folder_menu_exclude_AlbumB')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('import_folder_menu_exclude_AlbumB')),
        );
        await tester.pumpAndSettle();
        expect(find.text('0 of 1 included'), findsOneWidget);
      },
    );

    testWidgets(
      'Proposed DB Fields use consistent column alignment across tracks regardless of title length',
      (tester) async {
        _setViewport(tester, width: 1280.0, height: 1200.0);
        final items = <MetadataProbeItem>[
          _makeItem('short', rawTitle: 'Intro', rawAlbum: 'Short'),
          _makeItem(
            'long',
            rawTitle:
                'Piano Sonata No. 14 in C-sharp minor, Op. 27, No. 2 "Moonlight": I. Adagio sostenuto',
            rawAlbum: 'Complete Piano Sonatas Deluxe Box Set',
          ),
        ];

        await tester.pumpWidget(
          _wrapTestApp(
            width: 1280.0,
            height: 1200.0,
            child: MetadataParserView(
              items: items,
              groupByTopLevelFolder: false,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final shortTitleRect = tester.getRect(
          find.byKey(const Key('metadata_title_input_short')).first,
        );
        final longTitleRect = tester.getRect(
          find.byKey(const Key('metadata_title_input_long')).first,
        );
        final shortAlbumRect = tester.getRect(
          find.byKey(const Key('metadata_album_input_short')).first,
        );
        final longAlbumRect = tester.getRect(
          find.byKey(const Key('metadata_album_input_long')).first,
        );
        final shortWorkRect = tester.getRect(
          find.byKey(const Key('metadata_work_input_short')).first,
        );
        final longWorkRect = tester.getRect(
          find.byKey(const Key('metadata_work_input_long')).first,
        );

        // Identical horizontal alignment across rows for effortless scanning.
        expect(shortTitleRect.left, closeTo(longTitleRect.left, 0.5));
        expect(shortTitleRect.width, closeTo(longTitleRect.width, 0.5));
        expect(shortAlbumRect.left, closeTo(longAlbumRect.left, 0.5));
        expect(shortWorkRect.left, closeTo(longWorkRect.left, 0.5));

        // Title gets generous fluid width (well above legacy 210px cap).
        expect(shortTitleRect.width, greaterThan(350.0));
      },
    );
  });

  group('ImportWorkspace — Dropdown Popover Width Regression', () {
    testWidgets(
      'Scope, Triage Model, and Parser Model dropdowns match their trigger widths instead of stretching to the right edge of the viewport',
      (tester) async {
        _setViewport(tester, width: 1280.0, height: 960.0);

        final queueController = ImportQueueController();
        addTearDown(queueController.dispose);
        queueController.enqueuePaths(const [
          '/music/AlbumA/01_track.flac',
        ], startProbing: false);
        queueController.setProbeResult(
          '/music/AlbumA/01_track.flac',
          TrackProbeMetadata(
            sourcePath: '/music/AlbumA/01_track.flac',
            fileName: '01_track.flac',
            fallbackTitle: '01_track',
            format: 'flac',
            sampleRate: 44100,
            bitDepth: 16,
            title: 'Track One',
            artist: 'Artist A',
            album: 'Album A',
          ),
        );

        final aiController = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(enabled: true),
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
        );
        addTearDown(aiController.dispose);

        await tester.pumpWidget(
          _wrapTestApp(
            width: 1280.0,
            height: 960.0,
            child: ImportWorkspace(
              queueController: queueController,
              aiSettingsController: aiController,
            ),
          ),
        );
        await tester.pumpAndSettle();

        Future<void> verifyDropdown(Key triggerKey, String optionText) async {
          final triggerFinder = find.byKey(triggerKey);
          expect(triggerFinder, findsOneWidget);
          final triggerRect = tester.getRect(triggerFinder);

          await tester.tap(triggerFinder);
          await tester.pumpAndSettle();

          final optionFinder = find.text(optionText);
          expect(optionFinder, findsWidgets);
          final menuFinder = find.ancestor(
            of: optionFinder.last,
            matching: find.byType(ListView),
          );
          expect(menuFinder, findsOneWidget);
          final menuRect = tester.getRect(menuFinder);

          expect(
            menuRect.width,
            closeTo(triggerRect.width, 2.0),
            reason: 'Dropdown $triggerKey popover should match trigger width',
          );
          expect(
            menuRect.left,
            closeTo(triggerRect.left, 2.0),
            reason: 'Dropdown $triggerKey popover should align with trigger',
          );
          expect(
            menuRect.right,
            lessThan(1280.0 - 100.0),
            reason:
                'Dropdown $triggerKey popover must not stretch to screen right edge',
          );

          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
        }

        await verifyDropdown(
          const Key('metadata_parser_scope_select'),
          'Selected Only',
        );
        await verifyDropdown(
          const Key('metadata_parser_triage_select'),
          'Off (Direct to Parser)',
        );
        await verifyDropdown(
          const Key('metadata_parser_model_select'),
          aiController.activeParserProfile.displayName,
        );
      },
    );
  });

  group('ImportWorkspace — Depth-Limit Warning & 3-Level Folder Grouping', () {
    testWidgets(
      'shows dismissible warning banner when scan hits depth limit and groups up to 3 folder levels under Group by Folders',
      (tester) async {
        _setViewport(tester, width: 1280.0, height: 960.0);

        final queueController = ImportQueueController();
        addTearDown(queueController.dispose);

        await tester.pumpWidget(
          _wrapTestApp(
            width: 1280.0,
            height: 960.0,
            child: ImportWorkspace(
              queueController: queueController,
              onPickDirectoryWithStatus: () async =>
                  (pickerAvailable: true, path: '/music'),
              onScanDirectory:
                  (
                    dirPath, {
                    bool includeSubfolders = false,
                    int maxSubfolderDepth = kDefaultMaxSubfolderDepth,
                  }) async => const DirectoryScanResult(
                    audioPaths: <String>[
                      '/music/Genre/ArtistA/Album1/01.flac',
                      '/music/Genre/ArtistA/Album1/Disc1/02.flac',
                      '/music/Genre/ArtistA/Album2/01.flac',
                    ],
                    hitDepthLimit: true,
                    directoryExists: true,
                  ),
              onProbeTrack:
                  ({
                    required String sourcePath,
                    bool includeCoverThumbnail = false,
                  }) async => TrackProbeMetadata(
                    sourcePath: sourcePath,
                    fileName: sourcePath.split('/').last,
                    fallbackTitle: sourcePath.split('/').last,
                    format: 'flac',
                    sampleRate: 44100,
                    bitDepth: 16,
                    title: sourcePath.split('/').last,
                    artist: 'ArtistA',
                    album: 'Album',
                  ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('import_workspace_add_folder_btn')).first,
        );
        await tester.pumpAndSettle();

        // 1. Bordered warning banner clearly explains files deeper than 4 levels were skipped.
        expect(
          find.byKey(const Key('import_workspace_warning_banner')),
          findsOneWidget,
        );
        final warningText = tester
            .widget<Text>(
              find.byKey(const Key('import_workspace_warning_message')),
            )
            .data!;
        expect(warningText, contains('$kDefaultMaxSubfolderDepth'));
        expect(warningText, contains('were not queued'));

        // 2. Toggle label reads "Group by Folders" and groups up to 3 levels deep.
        expect(find.text('Group by Folders'), findsOneWidget);
        expect(
          find.byKey(
            const Key('import_workspace_folder_chip_Genre/ArtistA/Album1'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(
            const Key('import_workspace_folder_chip_Genre/ArtistA/Album2'),
          ),
          findsOneWidget,
        );

        // 3. Warning banner can be dismissed cleanly.
        await tester.tap(
          find.byKey(const Key('import_workspace_dismiss_warning_btn')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('import_workspace_warning_banner')),
          findsNothing,
        );
      },
    );
  });

  group('Autocomplete Overlays — Viewport Clamping & Enter Dedup', () {
    testWidgets(
      'LyraArtistAutocompleteInput clamps overlay inside right viewport edge',
      (tester) async {
        const viewportWidth = 800.0;
        _setViewport(tester, width: viewportWidth, height: 600.0);
        final controller = TextEditingController();
        final focusNode = FocusNode();
        addTearDown(() {
          controller.dispose();
          focusNode.dispose();
        });

        await tester.pumpWidget(
          _wrapTestApp(
            width: viewportWidth,
            height: 600.0,
            child: Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.only(top: 40.0, right: 8.0),
                child: SizedBox(
                  width: 180.0,
                  child: LyraArtistAutocompleteInput(
                    inputKey: const Key('right_edge_artist_input'),
                    controller: controller,
                    focusNode: focusNode,
                    knownArtistNames: const ['Yorushika', 'Yorushika Acoustic'],
                    tokens: LyraThemeTokens.light(),
                    onCommitArtist: (_) {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final inputFinder = find
            .byKey(const Key('right_edge_artist_input'))
            .first;
        await tester.tap(inputFinder);
        await tester.enterText(inputFinder, 'Yoru');
        await tester.pumpAndSettle();

        final optionFinder = find.byKey(
          const Key('artist_autocomplete_option_Yorushika'),
        );
        expect(optionFinder, findsOneWidget);
        final optionRect = tester.getRect(optionFinder);
        expect(optionRect.right, lessThanOrEqualTo(viewportWidth - 12.0 + 0.5));
        expect(optionRect.left, greaterThanOrEqualTo(12.0 - 0.5));
      },
    );

    testWidgets(
      'LyraMetadataAutocompleteField clamps overlay inside right viewport edge',
      (tester) async {
        const viewportWidth = 800.0;
        _setViewport(tester, width: viewportWidth, height: 600.0);
        final controller = TextEditingController();
        final focusNode = FocusNode();
        addTearDown(() {
          controller.dispose();
          focusNode.dispose();
        });

        await tester.pumpWidget(
          _wrapTestApp(
            width: viewportWidth,
            height: 600.0,
            child: Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.only(top: 40.0, right: 8.0),
                child: SizedBox(
                  width: 140.0,
                  child: LyraMetadataAutocompleteField(
                    inputKey: const Key('right_edge_metadata_input'),
                    controller: controller,
                    focusNode: focusNode,
                    placeholder: 'Work',
                    suggestions: const ['Album Alpha', 'Album Beta'],
                    itemIcon: LucideIcons.disc3,
                    tokens: LyraThemeTokens.light(),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final inputFinder = find
            .byKey(const Key('right_edge_metadata_input'))
            .first;
        await tester.tap(inputFinder);
        await tester.enterText(inputFinder, 'Alb');
        await tester.pumpAndSettle();

        final optionFinder = find.byKey(
          const Key('autocomplete_option_Album Alpha'),
        );
        expect(optionFinder, findsOneWidget);
        final optionRect = tester.getRect(optionFinder);
        expect(optionRect.right, lessThanOrEqualTo(viewportWidth - 12.0 + 0.5));
        expect(optionRect.left, greaterThanOrEqualTo(12.0 - 0.5));
      },
    );

    testWidgets(
      'LyraArtistAutocompleteInput flips overlay above input near bottom viewport edge',
      (tester) async {
        const viewportHeight = 600.0;
        _setViewport(tester, width: 800.0, height: viewportHeight);
        final controller = TextEditingController();
        final focusNode = FocusNode();
        addTearDown(() {
          controller.dispose();
          focusNode.dispose();
        });

        await tester.pumpWidget(
          _wrapTestApp(
            width: 800.0,
            height: viewportHeight,
            child: Align(
              alignment: Alignment.bottomLeft,
              child: Padding(
                padding: const EdgeInsets.only(left: 24.0, bottom: 12.0),
                child: SizedBox(
                  width: 240.0,
                  child: LyraArtistAutocompleteInput(
                    inputKey: const Key('bottom_edge_artist_input'),
                    controller: controller,
                    focusNode: focusNode,
                    knownArtistNames: const [
                      'Yorushika',
                      'Yorushika Acoustic',
                      'Yorushika Live',
                      'Yorushika Piano',
                      'Yorushika Studio',
                    ],
                    tokens: LyraThemeTokens.light(),
                    onCommitArtist: (_) {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final inputFinder = find
            .byKey(const Key('bottom_edge_artist_input'))
            .first;
        await tester.tap(inputFinder);
        await tester.enterText(inputFinder, 'Yoru');
        await tester.pumpAndSettle();

        final triggerRect = tester.getRect(inputFinder);
        final optionFinder = find.byKey(
          const Key('artist_autocomplete_option_Yorushika'),
        );
        expect(optionFinder, findsOneWidget);
        final optionRect = tester.getRect(optionFinder);
        expect(optionRect.top, greaterThanOrEqualTo(12.0 - 0.5));
        expect(
          optionRect.bottom,
          lessThanOrEqualTo(viewportHeight - 12.0 + 0.5),
        );
        expect(optionRect.bottom, lessThanOrEqualTo(triggerRect.top + 0.5));
      },
    );

    testWidgets(
      'LyraMetadataAutocompleteField flips overlay above input near bottom viewport edge',
      (tester) async {
        const viewportHeight = 600.0;
        _setViewport(tester, width: 800.0, height: viewportHeight);
        final controller = TextEditingController();
        final focusNode = FocusNode();
        addTearDown(() {
          controller.dispose();
          focusNode.dispose();
        });

        await tester.pumpWidget(
          _wrapTestApp(
            width: 800.0,
            height: viewportHeight,
            child: Align(
              alignment: Alignment.bottomLeft,
              child: Padding(
                padding: const EdgeInsets.only(left: 24.0, bottom: 12.0),
                child: SizedBox(
                  width: 240.0,
                  child: LyraMetadataAutocompleteField(
                    inputKey: const Key('bottom_edge_metadata_input'),
                    controller: controller,
                    focusNode: focusNode,
                    placeholder: 'Album',
                    suggestions: const [
                      'Album Alpha',
                      'Album Beta',
                      'Album Gamma',
                      'Album Delta',
                      'Album Epsilon',
                    ],
                    itemIcon: LucideIcons.disc3,
                    tokens: LyraThemeTokens.light(),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final inputFinder = find
            .byKey(const Key('bottom_edge_metadata_input'))
            .first;
        await tester.tap(inputFinder);
        await tester.enterText(inputFinder, 'Alb');
        await tester.pumpAndSettle();

        final triggerRect = tester.getRect(inputFinder);
        final optionFinder = find.byKey(
          const Key('autocomplete_option_Album Alpha'),
        );
        expect(optionFinder, findsOneWidget);
        final optionRect = tester.getRect(optionFinder);
        expect(optionRect.top, greaterThanOrEqualTo(12.0 - 0.5));
        expect(
          optionRect.bottom,
          lessThanOrEqualTo(viewportHeight - 12.0 + 0.5),
        );
        expect(optionRect.bottom, lessThanOrEqualTo(triggerRect.top + 0.5));
      },
    );

    testWidgets(
      'LyraArtistAutocompleteInput ignores KeyRepeatEvent on Enter across frames, does not leak repeat to ancestors, and commits again after KeyUpEvent',
      (tester) async {
        _setViewport(tester, width: 800.0, height: 600.0);
        final controller = TextEditingController();
        final focusNode = FocusNode();
        final committed = <String>[];
        var leakedEnterRepeats = 0;
        addTearDown(() {
          controller.dispose();
          focusNode.dispose();
        });

        await tester.pumpWidget(
          _wrapTestApp(
            width: 800.0,
            height: 600.0,
            child: Focus(
              canRequestFocus: false,
              onKeyEvent: (node, event) {
                if (event is KeyRepeatEvent &&
                    (event.logicalKey == LogicalKeyboardKey.enter ||
                        event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
                  leakedEnterRepeats++;
                }
                return KeyEventResult.ignored;
              },
              child: Padding(
                padding: const EdgeInsets.all(24.0),
                child: SizedBox(
                  width: 240.0,
                  child: LyraArtistAutocompleteInput(
                    inputKey: const Key('enter_dedup_artist_input'),
                    controller: controller,
                    focusNode: focusNode,
                    knownArtistNames: const ['Yorushika', 'Aimer'],
                    tokens: LyraThemeTokens.light(),
                    // Deliberately do NOT clear controller.text synchronously.
                    onCommitArtist: committed.add,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final inputFinder = find
            .byKey(const Key('enter_dedup_artist_input'))
            .first;
        await tester.tap(inputFinder);
        await tester.enterText(inputFinder, 'Yoru');
        await tester.pumpAndSettle();

        // Highlight the canonical option via ArrowDown.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();

        // 1. KeyDownEvent(enter), advance frame, then held KeyRepeatEvent(enter)
        //    and cross-frame TextInputAction.done must commit only once and
        //    swallow KeyRepeatEvent without leaking to ancestor Focus.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(committed, equals(<String>['Yorushika']));
        expect(leakedEnterRepeats, equals(0));

        // 2. After KeyUpEvent, a subsequent Enter press commits again.
        await tester.tap(inputFinder);
        await tester.enterText(inputFinder, 'Aimer');
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(committed, equals(<String>['Yorushika', 'Aimer']));
      },
    );
  });
}
