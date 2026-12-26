// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/core/repositories/text_repository.dart';
import 'package:ui/design_system/contracts/lyra_contracts.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/widgets/lyra_button.dart';
import 'package:ui/design_system/widgets/lyra_copy_button.dart';
import 'package:ui/design_system/widgets/lyra_dialog.dart';
import 'package:ui/design_system/widgets/lyra_input.dart';
import 'package:ui/design_system/widgets/lyra_tooltip.dart';
import 'package:ui/features/common/dialogs/entity_text_manager_sheet.dart';
import 'package:ui/features/player/controllers/playback_queue_controller.dart';
import 'package:ui/features/player/models/lyrics.dart';
import 'package:ui/features/player/views/components/lyrics_tab.dart';
import 'package:ui/features/services/core_music_service.dart';

import 'helpers/stub_lyra_bridge.dart';

class _TextManagerBridge extends StubLyraBridge {
  _TextManagerBridge() : super(isMockMode: true) {
    onCommands({
      'text.get_entity_texts': (params) {
        final role = params['role']?.toString();
        final filtered = role == null
            ? records
            : records.where((r) => r['role'] == role).toList();
        return {
          'status': 'ok',
          'code': 200,
          'data': filtered
              .map((r) => Map<String, dynamic>.from(r)..remove('content'))
              .toList(),
        };
      },
      'text.get': (params) {
        final hash = params['text_hash']?.toString();
        if (hash != null) {
          final found = records
              .where((r) => r['text_hash'] == hash)
              .firstOrNull;
          if (found == null) {
            return {'status': 'error', 'code': 404, 'error_type': 'NotFound'};
          }
          return {
            'status': 'ok',
            'code': 200,
            'data': Map<String, dynamic>.from(found),
          };
        }
        entityGetByRoleCalls++;
        if (return409OnEntityGet) {
          return {
            'status': 'error',
            'code': 409,
            'error_type': 'Conflict',
            'message': 'Multiple text variants match query',
          };
        }
        final role = params['role']?.toString();
        final matches = records
            .where((r) => role == null || r['role'] == role)
            .toList();
        if (matches.isEmpty) {
          return {'status': 'error', 'code': 404, 'error_type': 'NotFound'};
        }
        if (matches.length > 1) {
          return {
            'status': 'error',
            'code': 409,
            'error_type': 'Conflict',
            'message': 'Ambiguous',
          };
        }
        return {
          'status': 'ok',
          'code': 200,
          'data': Map<String, dynamic>.from(matches.first),
        };
      },
      'text.save': (params) {
        final copy = Map<String, dynamic>.from(params);
        saveCalls.add(copy);
        final isAttach = copy.containsKey('text_hash');
        final newHash = isAttach
            ? copy['text_hash'] as String
            : 'hash_new_${saveCalls.length}';
        final existing = records
            .where((r) => r['text_hash'] == newHash)
            .firstOrNull;
        final role = copy['role'] as String;
        final lang = isAttach
            ? (existing?['language']?.toString() ?? '')
            : (copy['language']?.toString() ?? '');
        final existingCount =
            forcedExistingSameSlotCount ??
            records
                .where(
                  (r) =>
                      r['role'] == role &&
                      r['language'] == lang &&
                      r['text_hash'] != newHash,
                )
                .length;
        final rec = {
          'text_hash': newHash,
          'file_hash': existing?['file_hash'] ?? 'file_$newHash',
          'role': role,
          'format': isAttach
              ? (existing?['format'] ?? 'txt')
              : (copy['format'] ?? 'txt'),
          'language': lang,
          'content': isAttach
              ? (existing?['content'] ?? 'Attached text body')
              : copy['content'],
        };
        records.removeWhere((r) => r['text_hash'] == newHash);
        records.add(rec);
        return {
          'status': 'ok',
          'code': 201,
          'data': {...rec, 'existing_same_slot_count': existingCount},
        };
      },
      'text.unlink': (params) async {
        final hash = params['text_hash']?.toString() ?? '';
        unlinkedHashes.add(hash);
        final gate = unlinkCompleter;
        if (gate != null && !gate.isCompleted) {
          await gate.future;
        }
        records.removeWhere((r) => r['text_hash'] == hash);
        return {
          'status': 'ok',
          'code': 200,
          'data': {'text_hash': hash},
        };
      },
    });
  }

  final List<Map<String, dynamic>> records = [
    {
      'text_hash': 'hash_old_ja',
      'file_hash': 'file_old_ja',
      'role': 'lyrics',
      'format': 'lrc',
      'language': 'ja',
      'content': '[00:01.00]古い歌詞',
    },
  ];
  final List<Map<String, dynamic>> saveCalls = [];
  final List<String> unlinkedHashes = [];
  int entityGetByRoleCalls = 0;
  bool return409OnEntityGet = false;
  int? forcedExistingSameSlotCount;
  Completer<void>? unlinkCompleter;
}

Widget _wrap(Widget child) {
  final notifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
  return ShadApp(
    themeMode: ThemeMode.dark,
    darkTheme: ShadThemeData(
      brightness: Brightness.dark,
      colorScheme: const ShadZincColorScheme.dark(),
    ),
    home: LyraDesignSystemScope(
      factory: ShadcnFactory(),
      tokens: LyraThemeTokens.dark(),
      themeModeNotifier: notifier,
      child: Scaffold(body: child),
    ),
  );
}

void main() {
  test(
    'control character scanner flags C0/DEL/C1 while allowing tab, LF, CR',
    () {
      expect(findDisallowedControlChars('Hello\tWorld\r\nLine 2'), isEmpty);
      expect(findDisallowedControlChars('Bad\x00Null\x07Bell\x7F\u0085End'), [
        0x00,
        0x07,
        0x7F,
        0x85,
      ]);
      expect(
        stripDisallowedControlChars('Bad\x00Null\nKeep\tTab\u0085'),
        'BadNull\nKeep\tTab',
      );
    },
  );

  test('kEntityTextRoles exposes all 10 semantic roles', () {
    expect(kEntityTextRoles.length, 10);
    expect(kEntityTextFormats, ['lrc', 'txt', 'srt', 'ttml']);
  });

  test(
    'resolveEntityTextWithFallback lists variants on HTTP 409 Conflict',
    () async {
      final bridge = _TextManagerBridge()..return409OnEntityGet = true;
      bridge.records.add({
        'text_hash': 'hash_en',
        'file_hash': 'file_en',
        'role': 'lyrics',
        'format': 'txt',
        'language': 'en',
        'content': 'English lyrics',
      });
      addTearDown(bridge.dispose);
      final service = CoreMusicService(bridge: bridge);

      final outcome = await resolveEntityTextWithFallback(
        service,
        entityId: 'track-1',
        role: 'lyrics',
      );
      expect(outcome.isAmbiguous, isTrue);
      expect(outcome.ambiguousVariants.map((v) => v.textHash), [
        'hash_old_ja',
        'hash_en',
      ]);
    },
  );

  testWidgets(
    'EntityTextManagerSheet blocks disallowed control chars until user cleans explicitly, requires opt-in destructive bulk unlink, resets language input, and respects attach-hash XOR contract',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final bridge = _TextManagerBridge();
      addTearDown(bridge.dispose);
      final service = CoreMusicService(bridge: bridge);

      await tester.pumpWidget(
        _wrap(
          EntityTextManagerSheet(
            entityId: 'track-1',
            entityType: 'track',
            entityName: 'Nocturne',
            musicService: service,
            initialRole: 'lyrics',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open composer: single Cancel dismissal (no Back to List) and ShadTextarea editor.
      await tester.tap(
        find.byKey(const Key('entity_text_toggle_compose_button')).first,
      );
      await tester.pumpAndSettle();
      expect(find.byType(ShadTextarea), findsOneWidget);
      expect(find.text('Back to List'), findsNothing);
      expect(find.text('Cancel'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('entity_text_language_input')).first,
        'ja',
      );
      await tester.enterText(
        find.byKey(const Key('entity_text_content_input')),
        '[00:01.00]新しい\x07歌詞',
      );
      await tester.tap(find.byKey(const Key('entity_text_save_button')).first);
      await tester.pumpAndSettle();

      // Must NOT silently strip or call text.save yet.
      expect(bridge.saveCalls, isEmpty);
      expect(
        find.byKey(const Key('entity_text_clean_ctrl_button')).first,
        findsOneWidget,
      );

      // Clean explicitly, then save.
      await tester.tap(
        find.byKey(const Key('entity_text_clean_ctrl_button')).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('entity_text_save_button')).first);
      await tester.pumpAndSettle();

      expect(bridge.saveCalls.length, 1);
      expect(bridge.saveCalls.first['content'], '[00:01.00]新しい歌詞');
      expect(bridge.saveCalls.first['format'], 'lrc');
      expect(bridge.saveCalls.first['language'], 'ja');

      // Same-slot duplicate banner starts opt-in (destructive button disabled until checked).
      expect(
        find.byKey(const Key('entity_text_duplicate_slot_banner')),
        findsOneWidget,
      );
      final unlinkBtnFinder = find
          .byKey(const Key('entity_text_unlink_duplicates_button'))
          .first;
      final initialBtn = tester.widget<LyraButton>(unlinkBtnFinder);
      expect(initialBtn.variant, LyraButtonVariant.destructive);
      expect(initialBtn.onPressed, isNull);

      await tester.tap(
        find.byKey(const Key('duplicate_unlink_check_hash_old_ja')).first,
      );
      await tester.pumpAndSettle();
      expect(tester.widget<LyraButton>(unlinkBtnFinder).onPressed, isNotNull);

      await tester.tap(unlinkBtnFinder);
      await tester.pumpAndSettle();
      expect(bridge.unlinkedHashes, ['hash_old_ja']);

      // Reopen composer: language controller was cleared after successful save.
      await tester.tap(
        find.byKey(const Key('entity_text_toggle_compose_button')).first,
      );
      await tester.pumpAndSettle();
      final langInput = tester.widget<LyraInput>(
        find.byKey(const Key('entity_text_language_input')).first,
      );
      expect(langInput.controller?.text, isEmpty);

      // Attach-existing text_hash XOR mode must omit format and language.
      await tester.tap(find.byKey(const Key('entity_text_mode_hash')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('entity_text_role_liner_notes')));
      await tester.enterText(
        find.byKey(const Key('entity_text_hash_input')).first,
        'existing_sha256_hash',
      );
      await tester.tap(find.byKey(const Key('entity_text_save_button')).first);
      await tester.pumpAndSettle();

      expect(bridge.saveCalls.length, 2);
      final attachPayload = bridge.saveCalls.last;
      expect(attachPayload['text_hash'], 'existing_sha256_hash');
      expect(attachPayload['role'], 'liner_notes');
      expect(attachPayload.containsKey('format'), isFalse);
      expect(attachPayload.containsKey('language'), isFalse);
      expect(attachPayload.containsKey('content'), isFalse);
    },
  );

  testWidgets(
    'EntityTextManagerSheet confirms row unlink, wraps trigger in LyraTooltip, guards re-entrant unlink, and shows LyraCopyButton',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final bridge = _TextManagerBridge();
      addTearDown(bridge.dispose);
      final service = CoreMusicService(bridge: bridge);

      await tester.pumpWidget(
        _wrap(
          EntityTextManagerSheet(
            entityId: 'track-1',
            entityType: 'track',
            entityName: 'Nocturne',
            musicService: service,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(LyraDialog), findsOneWidget);
      final copyFinder = find.byKey(const Key('entity_text_copy_hash_button'));
      expect(copyFinder, findsOneWidget);
      expect(tester.widget<LyraCopyButton>(copyFinder).text, 'hash_old_ja');

      final rowUnlinkFinder = find
          .byKey(const Key('entity_text_unlink_hash_old_ja'))
          .first;
      expect(
        find.ancestor(of: rowUnlinkFinder, matching: find.byType(LyraTooltip)),
        findsOneWidget,
      );

      // Cancel in confirmation dialog leaves the link intact.
      await tester.tap(rowUnlinkFinder);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('entity_text_unlink_confirm_dialog')).first,
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const Key('entity_text_unlink_cancel_button')).first,
      );
      await tester.pumpAndSettle();
      expect(bridge.unlinkedHashes, isEmpty);

      // Confirm while unlink is in flight disables the trigger and blocks duplicates.
      final completer = Completer<void>();
      bridge.unlinkCompleter = completer;

      await tester.tap(rowUnlinkFinder);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('entity_text_unlink_confirm_button')).first,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(bridge.unlinkedHashes, ['hash_old_ja']);
      expect(tester.widget<LyraButton>(rowUnlinkFinder).onPressed, isNull);
      await tester.tap(rowUnlinkFinder, warnIfMissed: false);
      await tester.pump();
      expect(bridge.unlinkedHashes, ['hash_old_ja']);

      completer.complete();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('entity_text_item_hash_old_ja')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'EntityTextManagerSheet warns when re-attaching a text_hash already linked under another role',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final bridge = _TextManagerBridge();
      addTearDown(bridge.dispose);
      final service = CoreMusicService(bridge: bridge);

      await tester.pumpWidget(
        _wrap(
          EntityTextManagerSheet(
            entityId: 'track-1',
            entityType: 'track',
            entityName: 'Nocturne',
            musicService: service,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('entity_text_toggle_compose_button')).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('entity_text_mode_hash')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('entity_text_role_liner_notes')));
      await tester.enterText(
        find.byKey(const Key('entity_text_hash_input')).first,
        'hash_old_ja',
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('entity_text_cross_role_warning')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('entity_text_save_button')).first);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('entity_text_cross_role_warning')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'EntityTextManagerSheet matches language tags case-sensitively for duplicate slot suggestions',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final bridge = _TextManagerBridge()
        ..records.clear()
        ..records.add({
          'text_hash': 'hash_upper_en',
          'file_hash': 'file_upper_en',
          'role': 'lyrics',
          'format': 'txt',
          'language': 'EN',
          'content': 'Uppercase language tag line',
        })
        ..forcedExistingSameSlotCount = 1;
      addTearDown(bridge.dispose);
      final service = CoreMusicService(bridge: bridge);

      await tester.pumpWidget(
        _wrap(
          EntityTextManagerSheet(
            entityId: 'track-1',
            entityType: 'track',
            entityName: 'Nocturne',
            musicService: service,
            initialRole: 'lyrics',
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('entity_text_toggle_compose_button')).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('entity_text_format_txt')));
      await tester.enterText(
        find.byKey(const Key('entity_text_language_input')).first,
        'en',
      );
      await tester.enterText(
        find.byKey(const Key('entity_text_content_input')),
        'Lowercase language tag line',
      );
      await tester.tap(find.byKey(const Key('entity_text_save_button')).first);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('entity_text_duplicate_slot_banner')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'EntityTextManagerSheet stacks browser vertically under 460px width without overflow and skips redundant role-filter RPCs',
    (tester) async {
      tester.view.physicalSize = const Size(420, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final bridge = _TextManagerBridge();
      addTearDown(bridge.dispose);
      final service = CoreMusicService(bridge: bridge);

      await tester.pumpWidget(
        _wrap(
          EntityTextManagerSheet(
            entityId: 'track-1',
            entityType: 'track',
            entityName: 'Nocturne',
            musicService: service,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('entity_text_browser_stacked')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('entity_text_browser_split')), findsNothing);
      expect(tester.takeException(), isNull);

      final bioChip = find.byKey(const Key('entity_text_filter_biography'));
      await tester.ensureVisible(bioChip);
      await tester.pumpAndSettle();
      await tester.tap(bioChip);
      await tester.pumpAndSettle();
      expect(bridge.entityGetByRoleCalls, 0);

      await tester.tap(
        find.byKey(const Key('entity_text_toggle_compose_button')).first,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'LyricsTab shows variant selector only when multiple variants exist and disambiguates colliding chip labels',
    (tester) async {
      final controller = PlaybackQueueController();
      addTearDown(controller.dispose);
      final lyrics = LyricsData.fromLrc('[00:00.00]Hello');
      const v1 = TextAssetRecord(
        textHash: 'aaaa1111bbbb2222',
        fileHash: 'f1',
        role: 'lyrics',
        format: 'lrc',
        language: 'ja',
      );
      const v2 = TextAssetRecord(
        textHash: 'cccc3333dddd4444',
        fileHash: 'f2',
        role: 'lyrics',
        format: 'lrc',
        language: 'ja',
      );
      const v3 = TextAssetRecord(
        textHash: 'eeee5555ffff6666',
        fileHash: 'f3',
        role: 'lyrics_translation',
        format: 'txt',
        language: 'en',
      );
      TextAssetRecord? picked;

      await tester.pumpWidget(
        _wrap(
          LyricsTab(
            playbackController: controller,
            lyrics: lyrics,
            variants: const [v1],
          ),
        ),
      );
      expect(find.byKey(const Key('lyrics_variant_selector')), findsNothing);

      await tester.pumpWidget(
        _wrap(
          LyricsTab(
            playbackController: controller,
            lyrics: lyrics,
            variants: const [v1, v2, v3],
            selectedTextHash: 'aaaa1111bbbb2222',
            onSelectVariant: (r) => picked = r,
          ),
        ),
      );
      expect(find.byKey(const Key('lyrics_variant_selector')), findsOneWidget);
      expect(find.text('JA • LRC (aaaa1111)'), findsOneWidget);
      expect(find.text('JA • LRC (cccc3333)'), findsOneWidget);
      expect(find.text('Trans. • EN • TXT'), findsOneWidget);
      await tester.tap(
        find.byKey(const Key('lyrics_variant_chip_eeee5555ffff6666')),
      );
      expect(picked?.textHash, 'eeee5555ffff6666');
    },
  );
}
