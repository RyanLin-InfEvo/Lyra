// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/core/bridge/mock_lyra_bridge.dart';
import 'package:ui/design_system/contracts/lyra_contracts.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/features/cas_pool/controllers/database_explorer_controller.dart';
import 'package:ui/features/cas_pool/models/database_stats.dart';
import 'package:ui/features/cas_pool/widgets/database_explorer_tab.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DatabaseStats & TableStatItem JSON Parsing', () {
    test('DatabaseStats.fromJson parses db.stats payload accurately', () {
      final stats = DatabaseStats.fromJson({
        'database_path': '/tmp/lyra/lyra.db',
        'database_size_bytes': 1048576,
        'wal_size_bytes': 65536,
        'wal_uncommitted_pages': 16,
        'reclaimable_size_bytes': 8192,
        'integrity_status': 'OK',
        'page_size_bytes': 4096,
        'page_count': 256,
        'schema_version': 14,
        'sqlite_version': '3.46.0',
        'journal_mode': 'WAL',
      });

      expect(stats.databasePath, equals('/tmp/lyra/lyra.db'));
      expect(stats.databaseSizeBytes, equals(1048576));
      expect(stats.walSizeBytes, equals(65536));
      expect(stats.walUncommittedPages, equals(16));
      expect(stats.reclaimableSizeBytes, equals(8192));
      expect(stats.integrityStatus, equals('OK'));
      expect(stats.pageSizeBytes, equals(4096));
      expect(stats.pageCount, equals(256));
      expect(stats.schemaVersion, equals(14));
      expect(stats.sqliteVersion, equals('3.46.0'));
      expect(stats.journalMode, equals('WAL'));
    });

    test('TableStatItem.fromJson parses is_junction flag', () {
      final primary = TableStatItem.fromJson({
        'table_name': 'Track',
        'record_count': 42,
        'role': 'Playback Track Records',
        'is_junction': false,
        'details': null,
      });
      final junction = TableStatItem.fromJson({
        'table_name': 'Audio_Asset',
        'record_count': 50,
        'role': 'Audio ↔ Asset Links',
        'is_junction': true,
      });

      expect(primary.tableName, equals('Track'));
      expect(primary.recordCount, equals(42));
      expect(primary.isJunction, isFalse);

      expect(junction.tableName, equals('Audio_Asset'));
      expect(junction.recordCount, equals(50));
      expect(junction.isJunction, isTrue);
    });
  });

  group('DatabaseExplorerController LyraBridge Integration Tests', () {
    late MockLyraBridge bridge;

    setUp(() async {
      bridge = MockLyraBridge();
      await bridge.initialize();
    });

    tearDown(() async {
      await bridge.dispose();
    });

    test(
      'loadStats populates all 20 tables dynamically from db.stats',
      () async {
        final controller = DatabaseExplorerController(bridge: bridge);
        addTearDown(controller.dispose);

        await controller.loadStats();

        expect(controller.availableTables.length, equals(20));
        expect(controller.tableStats.length, equals(20));

        final junctionTables = controller.tableStats
            .where((t) => t.isJunction)
            .map((t) => t.tableName)
            .toList();
        final primaryTables = controller.tableStats
            .where((t) => !t.isJunction)
            .map((t) => t.tableName)
            .toList();

        expect(primaryTables.length, equals(13));
        expect(junctionTables.length, equals(7));
        expect(
          junctionTables,
          containsAll([
            'Audio_Asset',
            'Track_Artist',
            'Track_Album',
            'Playlist_Track',
            'Entity_Images',
            'Entity_Tag',
            'Entity_Text',
          ]),
        );
      },
    );

    test(
      'loadTableData, search, and pagination up to 1000 invoke db.browse_table',
      () async {
        final controller = DatabaseExplorerController(bridge: bridge);
        addTearDown(controller.dispose);

        await controller.loadStats();
        await controller.loadTableData();

        expect(controller.currentColumns, isNotEmpty);
        expect(controller.pagedRows, isNotEmpty);
        expect(controller.totalTableCount, greaterThan(0));

        // Page size limit aligns to 1000 (default 50)
        expect(controller.pageSize, equals(50));
        controller.setPageSize(1000);
        expect(controller.pageSize, equals(1000));
        controller.setPageSize(5000);
        expect(controller.pageSize, equals(1000));

        // Switch table and filter via db.browse_table
        controller.selectTable('Track');
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(controller.selectedTable, equals('Track'));
        expect(controller.currentColumns, contains('title'));
        expect(controller.pagedRows, isNotEmpty);

        final firstTitle = controller.pagedRows.first['title'].toString();
        controller.setSearchQuery(firstTitle);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(controller.filteredRowCount, greaterThanOrEqualTo(1));
      },
    );

    test(
      'checkpointWal, vacuumDatabase, and verifyIntegrity invoke db.* RPCs',
      () async {
        final controller = DatabaseExplorerController(bridge: bridge);
        addTearDown(controller.dispose);

        await controller.loadStats();

        await controller.checkpointWal();
        expect(controller.lastActionIsError, isFalse);
        expect(controller.stats.walUncommittedPages, equals(0));
        expect(controller.lastActionMessage, contains('WAL checkpoint'));

        await controller.vacuumDatabase();
        expect(controller.lastActionIsError, isFalse);
        expect(controller.stats.reclaimableSizeBytes, equals(0));
        expect(controller.lastActionMessage, contains('Database vacuum'));

        await controller.verifyIntegrity();
        expect(controller.lastActionIsError, isFalse);
        expect(controller.lastIntegrityStatus, equals('OK'));
        expect(controller.stats.integrityStatus, equals('OK'));
      },
    );
  });

  group('DatabaseExplorerTab 20-Table Semantic & Junction Icon Tests', () {
    test(
      'all 7 junction tables use LucideIcons.link2 and 13 primary tables have distinct semantic icons',
      () {
        final primaryTables = [
          'Entity',
          'Track',
          'Artist',
          'Album',
          'Work',
          'Playlist',
          'Tag',
          'Asset',
          'Audio',
          'Image',
          'Text',
          'Source_Data',
          'System_Config',
        ];
        final junctionTables = [
          'Audio_Asset',
          'Track_Artist',
          'Track_Album',
          'Playlist_Track',
          'Entity_Images',
          'Entity_Tag',
          'Entity_Text',
        ];

        final primaryIcons = <IconData>{};
        for (final table in primaryTables) {
          final icon = DatabaseExplorerTab.iconForTable(
            table,
            isJunction: false,
          );
          expect(icon, isNot(equals(LucideIcons.link2)));
          expect(icon, isNot(equals(LucideIcons.table)));
          primaryIcons.add(icon);
        }
        expect(primaryIcons.length, equals(13));

        for (final table in junctionTables) {
          final icon = DatabaseExplorerTab.iconForTable(
            table,
            isJunction: true,
          );
          expect(icon, equals(LucideIcons.link2));
        }
      },
    );

    testWidgets(
      'DatabaseExplorerTab renders all 20 tables from db.stats in LyraSelect',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final bridge = MockLyraBridge();
        await bridge.initialize();
        addTearDown(bridge.dispose);

        final controller = DatabaseExplorerController(bridge: bridge);
        addTearDown(controller.dispose);
        await controller.loadStats();
        await controller.loadTableData();

        final tokens = LyraThemeTokens.dark();
        final shadTheme = ShadThemeData(
          brightness: Brightness.dark,
          colorScheme: const ShadZincColorScheme.dark(),
        );

        await tester.pumpWidget(
          ShadApp(
            debugShowCheckedModeBanner: false,
            home: ShadTheme(
              data: shadTheme,
              child: LyraDesignSystemScope(
                factory: const ShadcnFactory(),
                tokens: tokens,
                themeModeNotifier: ValueNotifier(ThemeMode.dark),
                child: Scaffold(
                  body: DatabaseExplorerTab(controller: controller),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Verify LyraSelect receives all 20 tables with link2 on all 7 junction tables
        final dropdown = tester.widget<LyraSelect<String>>(
          find.byKey(const Key('table_selector_dropdown')),
        );
        expect(dropdown.items.length, equals(20));
        expect(
          dropdown.items.map((i) => i.value),
          containsAll([
            'Entity',
            'System_Config',
            'Audio_Asset',
            'Entity_Text',
          ]),
        );
        final linkIconCount = dropdown.items.where((item) {
          final icon = item.leading;
          return icon is Icon && icon.icon == LucideIcons.link2;
        }).length;
        expect(linkIconCount, equals(7));

        // Open table selector dropdown and verify it renders cleanly
        await tester.tap(find.byKey(const Key('table_selector_dropdown')));
        await tester.pumpAndSettle();
        expect(find.text('Track'), findsWidgets);
      },
    );

    testWidgets(
      'DatabaseExplorerTab renders junction tables with duplicate file_hash without duplicate key crash',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final bridge = MockLyraBridge();
        await bridge.initialize();
        addTearDown(bridge.dispose);

        bridge.registerMockHandler('db.browse_table', (_) {
          return {
            'code': 200,
            'status': 'success',
            'data': {
              'table': 'Audio_Asset',
              'columns': ['pcm_hash', 'file_hash'],
              'rows': [
                {'pcm_hash': 'pcm_1', 'file_hash': 'shared_file_hash_001'},
                {'pcm_hash': 'pcm_2', 'file_hash': 'shared_file_hash_001'},
              ],
              'total': 2,
              'table_total': 2,
              'offset': 0,
              'limit': 50,
            },
          };
        });

        final controller = DatabaseExplorerController(
          bridge: bridge,
          initialTable: 'Audio_Asset',
        );
        addTearDown(controller.dispose);
        await controller.loadStats();
        await controller.loadTableData();

        final tokens = LyraThemeTokens.dark();
        final shadTheme = ShadThemeData(
          brightness: Brightness.dark,
          colorScheme: const ShadZincColorScheme.dark(),
        );

        await tester.pumpWidget(
          ShadApp(
            debugShowCheckedModeBanner: false,
            home: ShadTheme(
              data: shadTheme,
              child: LyraDesignSystemScope(
                factory: const ShadcnFactory(),
                tokens: tokens,
                themeModeNotifier: ValueNotifier(ThemeMode.dark),
                child: Scaffold(
                  body: DatabaseExplorerTab(controller: controller),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('pcm_1'), findsOneWidget);
        expect(find.text('pcm_2'), findsOneWidget);
        expect(find.text('shared_file_hash_001'), findsNWidgets(2));
      },
    );
  });
}
