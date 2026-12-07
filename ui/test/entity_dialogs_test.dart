// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/core/bridge/mock_lyra_bridge.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/features/common/dialogs/dialogs.dart';
import 'package:ui/features/services/core_music_service.dart';

Widget _buildDialogHarness({required Widget child, bool darkMode = true}) {
  const factory = ShadcnFactory();
  final tokens = darkMode ? LyraThemeTokens.dark() : LyraThemeTokens.light();
  final themeModeNotifier = ValueNotifier<ThemeMode>(
    darkMode ? ThemeMode.dark : ThemeMode.light,
  );

  return ShadApp(
    title: 'Entity Dialogs Test',
    debugShowCheckedModeBanner: false,
    home: ShadTheme(
      data: ShadThemeData(
        brightness: darkMode ? Brightness.dark : Brightness.light,
        colorScheme: darkMode
            ? const ShadZincColorScheme.dark()
            : const ShadZincColorScheme.light(),
      ),
      child: LyraDesignSystemScope(
        factory: factory,
        tokens: tokens,
        themeModeNotifier: themeModeNotifier,
        child: Scaffold(body: child),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('EntityEditDialog', () {
    testWidgets(
      'validates required name and submits playlist title + description',
      (tester) async {
        EntityEditResult? submitted;
        await tester.pumpWidget(
          _buildDialogHarness(
            child: EntityEditDialog(
              kind: EntityEditKind.playlist,
              isCreate: true,
              onSubmit: (r) => submitted = r,
              onCancel: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Empty submit should display validation error and not invoke onSubmit.
        await tester.tap(
          find.byKey(const Key('entity_edit_submit_button')).first,
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('entity_edit_name_error')), findsOneWidget);
        expect(submitted, isNull);

        // Fill title & description and submit.
        await tester.enterText(
          find.byKey(const Key('entity_edit_name_input')),
          '  Evening Acoustics  ',
        );
        await tester.enterText(
          find.byKey(const Key('entity_edit_secondary_input')),
          'Relaxed Hi-Res picks',
        );
        await tester.tap(
          find.byKey(const Key('entity_edit_submit_button')).first,
        );
        await tester.pumpAndSettle();

        expect(
          submitted,
          const EntityEditResult(
            name: 'Evening Acoustics',
            description: 'Relaxed Hi-Res picks',
          ),
        );
      },
    );

    testWidgets('validates album releaseYear range and supports Enter submit', (
      tester,
    ) async {
      EntityEditResult? submitted;
      await tester.pumpWidget(
        _buildDialogHarness(
          child: EntityEditDialog(
            kind: EntityEditKind.album,
            initialName: 'Kind of Blue',
            initialReleaseYear: 1959,
            onSubmit: (r) => submitted = r,
            onCancel: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Enter invalid year > 3000
      await tester.enterText(
        find.byKey(const Key('entity_edit_secondary_input')),
        '9999',
      );
      await tester.tap(
        find.byKey(const Key('entity_edit_submit_button')).first,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('entity_edit_secondary_error')),
        findsOneWidget,
      );
      expect(submitted, isNull);

      // Enter valid year and press Enter on input.
      await tester.enterText(
        find.byKey(const Key('entity_edit_secondary_input')),
        '1959',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(
        submitted,
        const EntityEditResult(name: 'Kind of Blue', releaseYear: 1959),
      );
    });

    testWidgets('supports Esc cancel and clean controller disposal on unmount', (
      tester,
    ) async {
      bool cancelled = false;
      await tester.pumpWidget(
        _buildDialogHarness(
          child: EntityEditDialog(
            kind: EntityEditKind.tag,
            initialName: 'Audiophile',
            initialCategory: 'quality',
            onSubmit: (_) {},
            onCancel: () => cancelled = true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(cancelled, isTrue);

      // Unmount dialog to verify TextEditingControllers dispose without errors.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('does not overflow on compact viewport', (tester) async {
      tester.view.physicalSize = const Size(380, 420);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _buildDialogHarness(
          darkMode: false,
          child: EntityEditDialog(
            kind: EntityEditKind.album,
            initialName: 'A Very Long Album Title That Should Not Overflow',
            onSubmit: (_) {},
            onCancel: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('EntityDeleteConfirmDialog', () {
    testWidgets(
      'renders explicit verb button and non-destructive scope note for each kind',
      (tester) async {
        final expectedVerbs = <EntityDeleteKind, String>{
          EntityDeleteKind.playlist: 'Delete Playlist',
          EntityDeleteKind.album: 'Delete Album',
          EntityDeleteKind.artist: 'Delete Artist',
          EntityDeleteKind.tag: 'Delete Tag',
          EntityDeleteKind.work: 'Delete Work',
        };

        for (final entry in expectedVerbs.entries) {
          bool confirmed = false;
          bool cancelled = false;
          await tester.pumpWidget(
            _buildDialogHarness(
              child: EntityDeleteConfirmDialog(
                kind: entry.key,
                entityName: 'Sample Item',
                onConfirm: () => confirmed = true,
                onCancel: () => cancelled = true,
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('${entry.value}?'), findsOneWidget);
          expect(find.text(entry.value), findsOneWidget);
          expect(find.textContaining('will not be deleted'), findsOneWidget);

          await tester.tap(
            find.byKey(const Key('entity_delete_confirm_button')).first,
          );
          await tester.pumpAndSettle();
          expect(confirmed, isTrue);

          await tester.tap(
            find.byKey(const Key('entity_delete_cancel_button')).first,
          );
          await tester.pumpAndSettle();
          expect(cancelled, isTrue);
        }
      },
    );
  });

  group('ManageEntityTagsDialog', () {
    late MockLyraBridge bridge;
    late CoreMusicService service;

    setUp(() async {
      bridge = MockLyraBridge();
      await bridge.initialize(forceMock: true);
      service = CoreMusicService(bridge: bridge);
    });

    tearDown(() async {
      await bridge.dispose();
    });

    testWidgets(
      'loads tags, toggles assignment, and creates + auto-assigns inline tag',
      (tester) async {
        final track = (await service.getTracks()).first;
        final tags = await service.getTags();
        final firstTag = tags.first;
        int changeCount = 0;

        await tester.pumpWidget(
          _buildDialogHarness(
            child: ManageEntityTagsDialog(
              musicService: service,
              entityId: track.id,
              entityType: 'track',
              entityName: track.displayTitle,
              onChanged: () => changeCount++,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Toggle the first tag
        final initiallyAssigned = (await service.getEntityTags(
          track.id,
          entityType: 'track',
        )).any((t) => t.id == firstTag.id);

        await tester.tap(find.byKey(Key('manage_tags_row_${firstTag.id}')));
        await tester.pumpAndSettle();

        final afterToggle = (await service.getEntityTags(
          track.id,
          entityType: 'track',
        )).any((t) => t.id == firstTag.id);
        expect(afterToggle, !initiallyAssigned);
        expect(changeCount, 1);

        // Search for a non-existent tag and create inline
        await tester.enterText(
          find.byKey(const Key('manage_tags_search_input')),
          'Late Night Vinyl',
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('manage_tags_create_inline_button')).first,
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('manage_tags_create_inline_button')).first,
        );
        await tester.pumpAndSettle();

        final updatedEntityTags = await service.getEntityTags(
          track.id,
          entityType: 'track',
        );
        expect(
          updatedEntityTags.any((t) => t.name == 'Late Night Vinyl'),
          isTrue,
        );
        expect(changeCount, 2);

        // Unmount cleanly
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('does not overflow on compact viewport', (tester) async {
      tester.view.physicalSize = const Size(380, 440);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final track = (await service.getTracks()).first;
      await tester.pumpWidget(
        _buildDialogHarness(
          child: ManageEntityTagsDialog(
            musicService: service,
            entityId: track.id,
            entityType: 'track',
            entityName: track.displayTitle,
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('AssignWorkDialog', () {
    late MockLyraBridge bridge;
    late CoreMusicService service;

    setUp(() async {
      bridge = MockLyraBridge();
      await bridge.initialize(forceMock: true);
      service = CoreMusicService(bridge: bridge);
    });

    tearDown(() async {
      await bridge.dispose();
    });

    testWidgets(
      'assigns existing work, unlinks work, and creates + assigns inline work',
      (tester) async {
        final track = (await service.getTracks()).first;
        final works = await service.getWorks();
        final targetWork = works.last;
        String? updatedWorkId;

        await tester.pumpWidget(
          _buildDialogHarness(
            child: AssignWorkDialog(
              musicService: service,
              track: track,
              onWorkChanged: (t) => updatedWorkId = t.workId,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Select targetWork and click Assign Work
        final targetRow = find.byKey(Key('assign_work_row_${targetWork.id}'));
        await tester.ensureVisible(targetRow);
        await tester.pumpAndSettle();
        await tester.tap(targetRow);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('assign_work_confirm_button')).first,
        );
        await tester.pumpAndSettle();
        expect(updatedWorkId, targetWork.id);

        // Re-open with linked track and click Unlink
        final linkedTrack = (await service.getTracks()).firstWhere(
          (t) => t.id == track.id,
        );
        expect(linkedTrack.workId, targetWork.id);

        bool unlinkFired = false;
        await tester.pumpWidget(
          _buildDialogHarness(
            child: AssignWorkDialog(
              musicService: service,
              track: linkedTrack,
              onWorkChanged: (t) {
                unlinkFired = true;
                updatedWorkId = t.workId;
              },
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('assign_work_unlink_button')).first,
        );
        await tester.pumpAndSettle();
        expect(unlinkFired, isTrue);
        expect(updatedWorkId, isNull);

        // Re-open and create a brand new Work inline
        final unlinkedTrack = (await service.getTracks()).firstWhere(
          (t) => t.id == track.id,
        );
        String? createdWorkTitle;
        await tester.pumpWidget(
          _buildDialogHarness(
            child: AssignWorkDialog(
              musicService: service,
              track: unlinkedTrack,
              onWorkChanged: (t) => createdWorkTitle = t.workTitle,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('assign_work_search_input')),
          'Blue in Green',
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('assign_work_create_inline_button')).first,
        );
        await tester.pumpAndSettle();

        expect(createdWorkTitle, 'Blue in Green');

        // Unmount cleanly
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('does not overflow on compact viewport', (tester) async {
      tester.view.physicalSize = const Size(380, 440);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final track = (await service.getTracks()).first;
      await tester.pumpWidget(
        _buildDialogHarness(
          child: AssignWorkDialog(
            musicService: service,
            track: track,
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
