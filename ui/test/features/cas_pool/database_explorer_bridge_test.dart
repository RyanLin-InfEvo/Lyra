// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import '../../helpers/native_test_bridge.dart';
import '../../helpers/stub_lyra_bridge.dart';
import 'package:ui/design_system/contracts/lyra_contracts.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/features/cas_pool/controllers/database_explorer_controller.dart';
import 'package:ui/features/cas_pool/models/database_stats.dart';
import 'package:ui/features/cas_pool/widgets/database_explorer_tab.dart';

Map<String, dynamic> _stubFull21TableDbStatsResponse() => {
  'code': 200,
  'status': 'success',
  'data': {
    'database_path': '/tmp/lyra/lyra.db',
    'database_size_bytes': 1048576,
    'wal_size_bytes': 0,
    'wal_uncommitted_pages': 0,
    'reclaimable_size_bytes': 0,
    'integrity_status': 'OK',
    'page_size_bytes': 4096,
    'page_count': 256,
    'schema_version': 3,
    'sqlite_version': '3.46.0',
    'journal_mode': 'WAL',
    'table_stats': DatabaseExplorerController.defaultTables
        .map(
          (name) => {
            'table_name': name,
            'record_count': name == 'Audio_Asset' ? 2 : 1,
            'role': '$name records',
            'is_junction': DatabaseExplorerController.canonicalJunctionTables
                .contains(name),
          },
        )
        .toList(),
  },
};

Map<String, dynamic> _stubDbStatsResponse() => {
  'code': 200,
  'status': 'success',
  'data': {
    'database_path': '/tmp/lyra/lyra.db',
    'database_size_bytes': 1048576,
    'wal_size_bytes': 0,
    'wal_uncommitted_pages': 0,
    'reclaimable_size_bytes': 0,
    'integrity_status': 'OK',
    'page_size_bytes': 4096,
    'page_count': 256,
    'schema_version': 3,
    'sqlite_version': '3.46.0',
    'journal_mode': 'WAL',
    'table_stats': [
      {
        'table_name': 'Artist',
        'record_count': 1,
        'role': 'Creator & Performer Entities',
        'is_junction': false,
      },
      {
        'table_name': 'Artist_Alias',
        'record_count': 2,
        'role': 'Artist Name Aliases & Legal Names',
        'is_junction': false,
      },
    ],
  },
};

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

  if (NativeTestBridge.isAvailable) {
    group('DatabaseExplorerController LyraBridge Integration Tests', () {
      late NativeTestBridge native;

      setUp(() async {
        native = await NativeTestBridge.create();
      });

      tearDown(() async {
        await native.dispose();
      });

      test(
        'loadStats populates all 21 tables dynamically from db.stats',
        () async {
          final controller = DatabaseExplorerController(bridge: native.bridge);
          addTearDown(controller.dispose);

          await controller.loadStats();

          expect(controller.availableTables.length, equals(21));
          expect(controller.tableStats.length, equals(21));

          final junctionTables = controller.tableStats
              .where((t) => t.isJunction)
              .map((t) => t.tableName)
              .toList();
          final primaryTables = controller.tableStats
              .where((t) => !t.isJunction)
              .map((t) => t.tableName)
              .toList();

          expect(primaryTables.length, equals(14));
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
          final assetRes = await native.executeCommand('CreateAsset', {
            'file_hash': 'a' * 64,
            'pcm_hash': 'b' * 64,
            'mime_type': 'audio/flac',
            'asset_type': 'audio',
            'file_size': 1024,
          });
          expect(assetRes['code'], equals(201));

          final trackRes = await native.executeCommand('CreateTrack', {
            'pcm_hash': 'b' * 64,
            'title': 'Native Explorer Track',
          });
          expect(trackRes['code'], equals(201));

          final controller = DatabaseExplorerController(bridge: native.bridge);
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
          await controller.loadTableData();
          expect(controller.selectedTable, equals('Track'));
          expect(controller.currentColumns, contains('title'));
          expect(controller.pagedRows, isNotEmpty);

          final firstTitle = controller.pagedRows.first['title'].toString();
          controller.setSearchQuery(firstTitle);
          await controller.loadTableData();
          expect(controller.filteredRowCount, greaterThanOrEqualTo(1));
        },
      );

      test(
        'checkpointWal, vacuumDatabase, and verifyIntegrity invoke db.* RPCs',
        () async {
          final controller = DatabaseExplorerController(bridge: native.bridge);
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
  }

  group('DatabaseExplorerTab 21-Table Semantic & Junction Icon Tests', () {
    test(
      'all 7 junction tables use LucideIcons.link2 and 14 primary tables have distinct semantic icons',
      () {
        final primaryTables = [
          'Entity',
          'Track',
          'Artist',
          'Artist_Alias',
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
        expect(primaryIcons.length, equals(14));
        expect(
          DatabaseExplorerTab.iconForTable('Artist_Alias', isJunction: false),
          equals(LucideIcons.atSign),
        );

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
      'DatabaseExplorerTab renders all 21 tables from db.stats in LyraSelect',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final bridge = StubLyraBridge()
          ..onCommand('db.stats', (_) => _stubFull21TableDbStatsResponse())
          ..onCommand(
            'db.browse_table',
            (params) => {
              'code': 200,
              'status': 'success',
              'data': {
                'table': params['table'] ?? 'Entity',
                'columns': const ['id', 'entity_type'],
                'rows': const [
                  {'id': 'ent-001', 'entity_type': 'track'},
                ],
                'total': 1,
                'table_total': 1,
                'offset': 0,
                'limit': 50,
              },
            },
          );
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

        // Verify LyraSelect receives all 21 tables with link2 on all 7 junction tables
        final dropdown = tester.widget<LyraSelect<String>>(
          find.byKey(const Key('table_selector_dropdown')),
        );
        expect(dropdown.items.length, equals(21));
        expect(
          dropdown.items.map((i) => i.value),
          containsAll([
            'Entity',
            'Artist_Alias',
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

        final bridge = StubLyraBridge()
          ..onCommand('db.stats', (_) => _stubFull21TableDbStatsResponse());
        await bridge.initialize();
        addTearDown(bridge.dispose);

        bridge.onCommand('db.browse_table', (_) {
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

  group('Artist_Alias Regression Tests (Lightweight LyraBridge Stub)', () {
    test(
      'defaultTables and availableTables include Artist_Alias when tableStats is empty',
      () {
        expect(DatabaseExplorerController.defaultTables.length, equals(21));
        final artistIndex = DatabaseExplorerController.defaultTables.indexOf(
          'Artist',
        );
        expect(artistIndex, greaterThanOrEqualTo(0));
        expect(
          DatabaseExplorerController.defaultTables[artistIndex + 1],
          equals('Artist_Alias'),
        );

        final stubBridge = StubLyraBridge();
        addTearDown(stubBridge.dispose);
        final controller = DatabaseExplorerController(bridge: stubBridge);
        addTearDown(controller.dispose);
        expect(controller.tableStats, isEmpty);
        expect(controller.availableTables.length, equals(21));
        expect(controller.availableTables, contains('Artist_Alias'));
        expect(stubBridge.recordedCalls, isEmpty);
      },
    );

    testWidgets(
      'Artist_Alias context menu navigates to Artist table filtered by artist_id and uses formatted headers and widths',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final stubBridge = StubLyraBridge()
          ..onCommand('db.stats', (_) => _stubDbStatsResponse())
          ..onCommand('db.browse_table', (params) {
            final table = params['table'] as String?;
            final search = (params['search'] as String?) ?? '';
            if (table == 'Artist_Alias') {
              return {
                'code': 200,
                'status': 'success',
                'data': {
                  'table': 'Artist_Alias',
                  'columns': [
                    'id',
                    'artist_id',
                    'alias_name',
                    'alias_normalized',
                    'source',
                    'created_at',
                  ],
                  'rows': [
                    {
                      'id': 'alias-001',
                      'artist_id': 'art-001',
                      'alias_name': 'Miles Dewey Davis III',
                      'alias_normalized': 'miles dewey davis iii',
                      'source': 'manual',
                      'created_at': '2026-01-01T00:00:00Z',
                    },
                  ],
                  'total': 1,
                  'table_total': 1,
                  'offset': 0,
                  'limit': 50,
                },
              };
            }
            if (table == 'Artist') {
              final allRows = [
                {
                  'id': 'art-001',
                  'name': 'Miles Davis',
                  'musicbrainz_id': null,
                  'spotify_id': null,
                  'ytm_id': null,
                },
                {
                  'id': 'art-002',
                  'name': 'John Coltrane',
                  'musicbrainz_id': null,
                  'spotify_id': null,
                  'ytm_id': null,
                },
              ];
              final filtered = search.isEmpty
                  ? allRows
                  : allRows
                        .where(
                          (r) => r.values.any(
                            (v) =>
                                v != null &&
                                v.toString().toLowerCase().contains(
                                  search.toLowerCase(),
                                ),
                          ),
                        )
                        .toList();
              return {
                'code': 200,
                'status': 'success',
                'data': {
                  'table': 'Artist',
                  'columns': [
                    'id',
                    'name',
                    'musicbrainz_id',
                    'spotify_id',
                    'ytm_id',
                  ],
                  'rows': filtered,
                  'total': filtered.length,
                  'table_total': allRows.length,
                  'offset': 0,
                  'limit': 50,
                },
              };
            }
            throw StateError('Unexpected table in stub: $table');
          });

        final controller = DatabaseExplorerController(
          bridge: stubBridge,
          initialTable: 'Artist_Alias',
        );
        addTearDown(controller.dispose);
        await controller.loadStats();
        await controller.loadTableData();

        final tokens = LyraThemeTokens.dark();
        final shadTheme = ShadThemeData(
          brightness: Brightness.dark,
          colorScheme: const ShadZincColorScheme.dark(),
        );
        final themeModeNotifier = ValueNotifier(ThemeMode.dark);
        addTearDown(themeModeNotifier.dispose);

        await tester.pumpWidget(
          ShadApp(
            debugShowCheckedModeBanner: false,
            home: ShadTheme(
              data: shadTheme,
              child: LyraDesignSystemScope(
                factory: const ShadcnFactory(),
                tokens: tokens,
                themeModeNotifier: themeModeNotifier,
                child: Scaffold(
                  body: DatabaseExplorerTab(controller: controller),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(controller.selectedTable, equals('Artist_Alias'));
        expect(find.text('Artist ID'), findsOneWidget);
        expect(
          tester
              .getSize(
                find
                    .ancestor(
                      of: find.text('Artist ID'),
                      matching: find.byType(Container),
                    )
                    .first,
              )
              .width,
          equals(280.0),
        );
        expect(
          tester
              .getSize(
                find
                    .ancestor(
                      of: find.text('Alias Name'),
                      matching: find.byType(Container),
                    )
                    .first,
              )
              .width,
          equals(220.0),
        );
        expect(
          tester
              .getSize(
                find
                    .ancestor(
                      of: find.text('Alias Normalized'),
                      matching: find.byType(Container),
                    )
                    .first,
              )
              .width,
          equals(220.0),
        );

        final aliasCell = find.text('Miles Dewey Davis III');
        expect(aliasCell, findsOneWidget);

        // Right-click alias row to open FK navigation context menu
        await tester.tap(
          aliasCell,
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();

        expect(find.text('View in Artist Table'), findsOneWidget);
        await tester.tap(find.text('View in Artist Table'));
        await tester.pumpAndSettle();

        expect(controller.selectedTable, equals('Artist'));
        expect(controller.searchQuery, equals('art-001'));
        expect(find.text('Miles Davis'), findsOneWidget);
        expect(find.text('John Coltrane'), findsNothing);
        expect(
          stubBridge.recordedCalls.where(
            (c) =>
                c.command == 'db.browse_table' &&
                c.params['table'] == 'Artist' &&
                c.params['search'] == 'art-001',
          ),
          isNotEmpty,
        );
      },
    );

    testWidgets(
      'Artist_Alias context menu omits View in Artist Table when artist_id is null or blank',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final stubBridge = StubLyraBridge()
          ..onCommand('db.stats', (_) => _stubDbStatsResponse())
          ..onCommand('db.browse_table', (params) {
            final table = params['table'] as String?;
            if (table != 'Artist_Alias') {
              throw StateError('Unexpected table in stub: $table');
            }
            return {
              'code': 200,
              'status': 'success',
              'data': {
                'table': 'Artist_Alias',
                'columns': [
                  'id',
                  'artist_id',
                  'alias_name',
                  'alias_normalized',
                  'source',
                  'created_at',
                ],
                'rows': [
                  {
                    'id': 'alias-null',
                    'artist_id': null,
                    'alias_name': 'Null Artist Alias',
                    'alias_normalized': 'null artist alias',
                    'source': 'manual',
                    'created_at': '2026-01-01T00:00:00Z',
                  },
                  {
                    'id': 'alias-blank',
                    'artist_id': '   ',
                    'alias_name': 'Blank Artist Alias',
                    'alias_normalized': 'blank artist alias',
                    'source': 'manual',
                    'created_at': '2026-01-01T00:00:00Z',
                  },
                ],
                'total': 2,
                'table_total': 2,
                'offset': 0,
                'limit': 50,
              },
            };
          });

        final controller = DatabaseExplorerController(
          bridge: stubBridge,
          initialTable: 'Artist_Alias',
        );
        addTearDown(controller.dispose);
        await controller.loadStats();
        await controller.loadTableData();

        final tokens = LyraThemeTokens.dark();
        final shadTheme = ShadThemeData(
          brightness: Brightness.dark,
          colorScheme: const ShadZincColorScheme.dark(),
        );
        final themeModeNotifier = ValueNotifier(ThemeMode.dark);
        addTearDown(themeModeNotifier.dispose);

        await tester.pumpWidget(
          ShadApp(
            debugShowCheckedModeBanner: false,
            home: ShadTheme(
              data: shadTheme,
              child: LyraDesignSystemScope(
                factory: const ShadcnFactory(),
                tokens: tokens,
                themeModeNotifier: themeModeNotifier,
                child: Scaffold(
                  body: DatabaseExplorerTab(controller: controller),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Right-click row 2 (blank artist_id) first so its hover tooltip appears below row 2
        await tester.tap(
          find.text('Blank Artist Alias'),
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        expect(find.text('Copy Row JSON'), findsOneWidget);
        expect(find.text('View in Artist Table'), findsNothing);

        // Dismiss menu, verify it closed, and right-click row 1 (null artist_id)
        await tester.tapAt(const Offset(5, 5));
        await tester.pumpAndSettle();
        expect(find.text('Copy Row JSON'), findsNothing);
        await tester.tap(
          find.text('Null Artist Alias'),
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        expect(find.text('Copy Row JSON'), findsOneWidget);
        expect(find.text('View in Artist Table'), findsNothing);
      },
    );
  });
}
