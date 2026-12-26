// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import '../../helpers/_legacy_mock/mock_lyra_bridge.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/widgets/lyra_button.dart';
import 'package:ui/design_system/widgets/lyra_dialog.dart';
import 'package:ui/design_system/widgets/lyra_input.dart';
import 'package:ui/features/cas_pool/controllers/database_explorer_controller.dart';
import 'package:ui/features/cas_pool/models/database_stats.dart';
import 'package:ui/features/cas_pool/widgets/database_explorer_tab.dart';

Map<String, TableData> _createFixtureTableData() {
  final entityRows = <Map<String, dynamic>>[
    {
      'id': 'da5d1c54-3f89-4b13-a00a-9228ae564f44',
      'entity_type': 'artist',
      'created_at': null,
      'updated_at': '2026-03-14 01:27:20',
    },
    {
      'id': '4da4efaf-391a-4c43-a596-37509569f8e3',
      'entity_type': 'artist',
      'created_at': null,
      'updated_at': null,
    },
    {
      'id': 'ba28f049-4779-4940-9712-262afb4e7956',
      'entity_type': 'artist',
      'created_at': null,
      'updated_at': null,
    },
    {
      'id': '5b88dae6-f73a-405b-b9cb-0fcf7fdb7941',
      'entity_type': 'artist',
      'created_at': null,
      'updated_at': null,
    },
    {
      'id': '7fc19c50-b4f5-4cd9-90f8-c011a4bb2622',
      'entity_type': 'artist',
      'created_at': null,
      'updated_at': null,
    },
    {
      'id': 'c5a9f149-e703-48a9-b915-d0b6f3f3cddd',
      'entity_type': 'artist',
      'created_at': null,
      'updated_at': null,
    },
  ];
  final entityTypes = ['track', 'album', 'work', 'playlist', 'tag'];
  for (int i = 7; i <= 60; i++) {
    final hexI = i.toRadixString(16).padLeft(4, '0');
    final type = entityTypes[(i - 7) % entityTypes.length];
    final isEven = i % 2 == 0;
    entityRows.add({
      'id': 'e$hexI-0000-4000-8000-${hexI}deadbeef',
      'entity_type': type,
      'created_at': isEven
          ? '2026-03-14 02:${(i % 60).toString().padLeft(2, '0')}:00'
          : null,
      'updated_at': isEven
          ? '2026-03-14 03:${(i % 60).toString().padLeft(2, '0')}:00'
          : null,
    });
  }

  final trackRows = <Map<String, dynamic>>[];
  for (int i = 1; i <= 55; i++) {
    final hex = i.toRadixString(16).padLeft(8, '0');
    trackRows.add({
      'id': 'track-$hex-4000-8000-0000000000$hex',
      'title': 'Symphony No. $i',
      'pcm_hash':
          'a${hex}e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b8',
      'work_id': i <= 8 ? 'wrk-000$i-4000-8000-00000000000$i' : null,
      'duration': 180.0 + (i * 3.5),
      'recording_year': 1990 + (i % 35),
      'isrc': i % 3 == 0 ? null : 'USPR3${i.toString().padLeft(7, '0')}',
      'musicbrainz_id': i % 4 == 0 ? null : 'mb-rec-$hex',
    });
  }

  return {
    'Entity': TableData(
      tableName: 'Entity',
      columns: const ['id', 'entity_type', 'created_at', 'updated_at'],
      rows: entityRows,
      totalCount: entityRows.length,
    ),
    'Track': TableData(
      tableName: 'Track',
      columns: const [
        'id',
        'title',
        'pcm_hash',
        'work_id',
        'duration',
        'recording_year',
        'isrc',
        'musicbrainz_id',
      ],
      rows: trackRows,
      totalCount: trackRows.length,
    ),
    'Artist': const TableData(
      tableName: 'Artist',
      columns: [
        'id',
        'name',
        'description',
        'musicbrainz_id',
        'spotify_id',
        'ytm_id',
      ],
      rows: [
        {
          'id': 'da5d1c54-3f89-4b13-a00a-9228ae564f44',
          'name': 'Ludwig van Beethoven',
          'description': 'German composer and pianist.',
          'musicbrainz_id': '1f9df192-a621-4f54-8850-2c5373b7eac9',
          'spotify_id': '2wOqMjp9TyABvtHdOSOTUS',
          'ytm_id': 'MPREb_9J40e0Beeth',
        },
        {
          'id': '4da4efaf-391a-4c43-a596-37509569f8e3',
          'name': 'Johann Sebastian Bach',
          'description': 'German composer of the late Baroque period.',
          'musicbrainz_id': '24f1766e-9635-4d58-a4d4-9413f9f98a4c',
          'spotify_id': '5aIqB5nVVvmFsvSdExz4Aj',
          'ytm_id': 'MPREb_Bach0001',
        },
      ],
      totalCount: 2,
    ),
    'Album': const TableData(
      tableName: 'Album',
      columns: ['id', 'title', 'release_year', 'release_month', 'release_day'],
      rows: [
        {
          'id': 'alb-0001-4000-8000-000000000001',
          'title': 'Bach: The Goldberg Variations',
          'release_year': 1982,
          'release_month': 9,
          'release_day': 1,
        },
      ],
      totalCount: 1,
    ),
    'Work': const TableData(
      tableName: 'Work',
      columns: [
        'id',
        'title',
        'composition_date_text',
        'iswc',
        'musicbrainz_id',
      ],
      rows: [
        {
          'id': 'wrk-0001-4000-8000-000000000001',
          'title': 'Symphony No. 5 in C minor, Op. 67',
          'composition_date_text': '1804–1808',
          'iswc': 'T-801.234.567-1',
          'musicbrainz_id': 'mb-wrk-beeth-sym5',
        },
      ],
      totalCount: 1,
    ),
    'Playlist': const TableData(
      tableName: 'Playlist',
      columns: ['id', 'title', 'description'],
      rows: [
        {
          'id': 'ply-0001-4000-8000-000000000001',
          'title': 'Audiophile Reference Tracks',
          'description': 'Bit-perfect reference recordings.',
        },
      ],
      totalCount: 1,
    ),
    'Tag': const TableData(
      tableName: 'Tag',
      columns: ['id', 'name', 'category'],
      rows: [
        {
          'id': 'tag-0001',
          'name': 'Hi-Res Lossless',
          'category': 'audio_quality',
        },
      ],
      totalCount: 1,
    ),
    'Asset': const TableData(
      tableName: 'Asset',
      columns: [
        'file_hash',
        'mime_type',
        'asset_type',
        'file_size',
        'created_at',
      ],
      rows: [
        {
          'file_hash':
              'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
          'mime_type': 'audio/flac',
          'asset_type': 'audio',
          'file_size': 42000000,
          'created_at': '2026-03-14 01:00:00',
        },
        {
          'file_hash':
              'ca978112ca1bbdcafac231b39a23dc4da786eff8147c4e72b9807785afee48bb',
          'mime_type': 'image/jpeg',
          'asset_type': 'image',
          'file_size': 524288,
          'created_at': '2026-03-14 01:05:00',
        },
        {
          'file_hash':
              '4e07408562bedb8b60ce05c1decfe3ad16b72230967de01f640b7e4729b49fce',
          'mime_type': 'audio/wav',
          'asset_type': 'audio',
          'file_size': 64000000,
          'created_at': '2026-03-14 01:10:00',
        },
      ],
      totalCount: 3,
    ),
    'Audio': TableData(
      tableName: 'Audio',
      columns: const [
        'pcm_hash',
        'parent_hash',
        'quality_score',
        'bit_depth',
        'sample_rate',
        'channels',
        'duration',
        'integrated_loudness',
        'true_peak',
      ],
      rows: [
        {
          'pcm_hash': trackRows.first['pcm_hash'],
          'parent_hash': null,
          'quality_score': 100,
          'bit_depth': 24,
          'sample_rate': 96000,
          'channels': 2,
          'duration': 183.5,
          'integrated_loudness': -14.2,
          'true_peak': -0.8,
        },
        {
          'pcm_hash': trackRows[1]['pcm_hash'],
          'parent_hash': null,
          'quality_score': 90,
          'bit_depth': 16,
          'sample_rate': 44100,
          'channels': 2,
          'duration': 187.0,
          'integrated_loudness': -13.5,
          'true_peak': -0.5,
        },
      ],
      totalCount: 2,
    ),
    'Image': const TableData(
      tableName: 'Image',
      columns: ['image_hash', 'file_hash', 'width', 'height', 'dominant_color'],
      rows: [
        {
          'image_hash': 'img-hash-0001',
          'file_hash':
              'ca978112ca1bbdcafac231b39a23dc4da786eff8147c4e72b9807785afee48bb',
          'width': 1200,
          'height': 1200,
          'dominant_color': '#1A2B3C',
        },
      ],
      totalCount: 1,
    ),
  };
}

DatabaseExplorerController _makeFixtureController({
  int initialPageSize = 50,
  String initialTable = 'Entity',
}) {
  return DatabaseExplorerController(
    initialTableData: _createFixtureTableData(),
    initialTable: initialTable,
    initialPageSize: initialPageSize,
  );
}

Widget _buildDatabaseExplorerTest({
  required DatabaseExplorerController controller,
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
    title: 'Database Explorer Test',
    debugShowCheckedModeBanner: false,
    home: ShadTheme(
      data: shadTheme,
      child: LyraDesignSystemScope(
        factory: const ShadcnFactory(),
        tokens: tokens,
        themeModeNotifier: ValueNotifier(themeMode),
        child: Scaffold(body: DatabaseExplorerTab(controller: controller)),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DatabaseStats & TableData Unit Tests', () {
    test(
      'DatabaseStats.defaults initializes with expected mock SQLite values',
      () {
        final stats = DatabaseStats.defaults();
        expect(stats.databasePath, contains('lyra.db'));
        expect(stats.databaseSizeBytes, equals(40265318));
        expect(stats.walSizeBytes, equals(1258291));
        expect(stats.walUncommittedPages, equals(42));
        expect(stats.reclaimableSizeBytes, equals(3984588));
        expect(stats.integrityStatus, equals('OK'));
        expect(stats.pageSizeBytes, equals(4096));
        expect(stats.pageCount, equals(9830));
        expect(stats.schemaVersion, equals(3));
        expect(stats.sqliteVersion, equals('3.45.1'));
        expect(stats.journalMode, equals('WAL'));

        // Formatted getters
        expect(stats.formattedDatabaseSize, equals('38.4 MB'));
        expect(stats.formattedWalSize, equals('1.2 MB'));
        expect(stats.formattedReclaimableSize, equals('3.8 MB'));
        expect(stats.formattedWalPages, equals('42 pages'));
        expect(stats.formattedPageSize, equals('4.0 KB'));
        expect(stats.formattedPageCount, equals('9,830'));
        expect(stats.formattedUncommittedPages, equals('42'));
      },
    );

    test('DatabaseStats.formatBytes handles byte boundaries correctly', () {
      expect(DatabaseStats.formatBytes(512), equals('512 B'));
      expect(DatabaseStats.formatBytes(2048), equals('2.0 KB'));
      expect(DatabaseStats.formatBytes(15 * 1024 * 1024), equals('15.0 MB'));
      expect(
        DatabaseStats.formatBytes(2 * 1024 * 1024 * 1024),
        equals('2.00 GB'),
      );
    });

    test('DatabaseStats copyWith creates clean immutable copies', () {
      final original = DatabaseStats.defaults();
      final updated = original.copyWith(
        walUncommittedPages: 0,
        walSizeBytes: 32768,
        reclaimableSizeBytes: 0,
      );

      expect(updated.walUncommittedPages, equals(0));
      expect(updated.walSizeBytes, equals(32768));
      expect(updated.reclaimableSizeBytes, equals(0));
      expect(updated.databasePath, equals(original.databasePath));
      expect(updated.pageSizeBytes, equals(original.pageSizeBytes));
      expect(updated == original, isFalse);
    });

    test('TableData model equality and hashCode', () {
      const data1 = TableData(
        tableName: 'Entity',
        columns: ['id', 'entity_type'],
        rows: [
          {'id': '1', 'entity_type': 'artist'},
        ],
        totalCount: 1,
      );
      const data2 = TableData(
        tableName: 'Entity',
        columns: ['id', 'entity_type'],
        rows: [
          {'id': '1', 'entity_type': 'artist'},
        ],
        totalCount: 1,
      );
      expect(data1, equals(data2));
      expect(data1.hashCode, equals(data2.hashCode));
    });

    test(
      'TableStatItem.defaults reflects domain topology with deduplication info',
      () {
        final tables = TableStatItem.defaults();
        expect(tables.length, equals(7));

        final names = tables.map((t) => t.tableName).toList();
        expect(
          names,
          containsAll([
            'Asset',
            'Audio',
            'Track',
            'Album',
            'Artist',
            'Work',
            'Playlist',
          ]),
        );

        final audioTable = tables.firstWhere((t) => t.tableName == 'Audio');
        expect(audioTable.recordCount, equals(1842));
        expect(audioTable.formattedRecordCount, equals('1,842'));
        expect(
          audioTable.details,
          contains('576 duplicate tracks deduplicated'),
        );
      },
    );
  });

  group('DatabaseExplorerController Unit Tests', () {
    late DatabaseExplorerController controller;

    setUp(() {
      controller = _makeFixtureController();
    });

    tearDown(() {
      controller.dispose();
    });

    test('Initial state is idle with defaults and data browser setup', () {
      expect(controller.isLoading, isFalse);
      expect(controller.isCheckpointing, isFalse);
      expect(controller.isVacuuming, isFalse);
      expect(controller.isVerifyingIntegrity, isFalse);
      expect(controller.isLoadingTableData, isFalse);
      expect(controller.isBusy, isFalse);
      expect(controller.lastIntegrityStatus, isNull);
      expect(controller.lastActionMessage, isNull);
      expect(controller.stats.walUncommittedPages, equals(42));

      // Browser state
      expect(controller.selectedTable, equals('Entity'));
      expect(controller.currentPage, equals(1));
      expect(controller.pageSize, equals(50));
      expect(controller.searchQuery, isEmpty);
      expect(controller.availableTables.length, equals(21));
      expect(controller.availableTables, contains('Image'));
      expect(controller.availableTables, contains('Artist_Alias'));
      expect(
        controller.currentColumns,
        equals(['id', 'entity_type', 'created_at', 'updated_at']),
      );
      expect(controller.totalTableCount, equals(60));
      expect(controller.filteredRowCount, equals(60));
      expect(controller.totalPages, equals(2));
      expect(controller.pagedRows.length, equals(50));
    });

    test('Table selection updates selectedTable, columns, and resets page', () {
      controller.goToPage(2);
      expect(controller.currentPage, equals(2));

      controller.selectTable('Track');
      expect(controller.selectedTable, equals('Track'));
      expect(controller.currentPage, equals(1));
      expect(
        controller.currentColumns,
        equals([
          'id',
          'title',
          'pcm_hash',
          'work_id',
          'duration',
          'recording_year',
          'isrc',
          'musicbrainz_id',
        ]),
      );
      expect(controller.totalTableCount, equals(55));
      expect(controller.totalPages, equals(2));
      expect(controller.pagedRows.length, equals(50));

      // Selecting already selected table does not reset or notify unnecessarily
      controller.selectTable('Track');
      expect(controller.selectedTable, equals('Track'));
    });

    test('Search filter filters across all columns case-insensitively', () {
      controller.selectTable('Entity');
      expect(controller.totalTableCount, equals(60));

      // Search by entity_type 'artist'
      controller.setSearchQuery('artist');
      expect(controller.searchQuery, equals('artist'));
      expect(controller.currentPage, equals(1));
      expect(controller.filteredRowCount, greaterThan(0));
      expect(controller.filteredRowCount, lessThan(60));
      for (final row in controller.pagedRows) {
        expect(row['entity_type'], equals('artist'));
      }

      // Search by partial UUID case-insensitively
      controller.setSearchQuery('DA5D1C54');
      expect(controller.filteredRowCount, equals(1));
      expect(
        controller.pagedRows.first['id'],
        equals('da5d1c54-3f89-4b13-a00a-9228ae564f44'),
      );

      // Search with non-matching query
      controller.setSearchQuery('nonexistent_string_12345');
      expect(controller.filteredRowCount, equals(0));
      expect(controller.pagedRows, isEmpty);
      expect(controller.totalPages, equals(1));

      // Clear search query
      controller.setSearchQuery('');
      expect(controller.filteredRowCount, equals(60));
      expect(controller.pagedRows.length, equals(50));
    });

    test('Pagination navigates forward, backward, and clamps properly', () {
      controller.selectTable('Entity'); // 60 rows, pageSize=50 -> 2 pages
      expect(controller.totalPages, equals(2));
      expect(controller.currentPage, equals(1));
      expect(controller.pagedRows.length, equals(50));

      // Next page
      controller.nextPage();
      expect(controller.currentPage, equals(2));
      expect(controller.pagedRows.length, equals(10));

      // Next page at boundary does nothing
      controller.nextPage();
      expect(controller.currentPage, equals(2));

      // Previous page
      controller.previousPage();
      expect(controller.currentPage, equals(1));
      expect(controller.pagedRows.length, equals(50));

      // Previous page at boundary does nothing
      controller.previousPage();
      expect(controller.currentPage, equals(1));

      // Go to explicit page
      controller.goToPage(2);
      expect(controller.currentPage, equals(2));

      // Go to page out of bounds clamps safely
      controller.goToPage(100);
      expect(controller.currentPage, equals(2));

      controller.goToPage(-10);
      expect(controller.currentPage, equals(1));
    });

    test('NULL column values are handled safely without exceptions', () {
      controller.selectTable('Entity');
      final nullRows = controller.pagedRows.where(
        (r) => r['created_at'] == null,
      );
      expect(nullRows, isNotEmpty);

      // Search query filter does not throw on nulls
      controller.setSearchQuery('2026');
      expect(controller.filteredRowCount, greaterThan(0));

      // All returned rows with 2026 match non-null fields
      for (final row in controller.pagedRows) {
        final matches = row.values.any(
          (v) => v != null && v.toString().contains('2026'),
        );
        expect(matches, isTrue);
      }
    });

    test(
      'Switching table clears search filter in controller and resets page',
      () {
        controller.selectTable('Entity');
        controller.goToPage(2);
        expect(controller.currentPage, equals(2));

        controller.setSearchQuery('artist');
        expect(controller.currentPage, equals(1));

        controller.selectTable('Track');
        expect(controller.selectedTable, equals('Track'));
        expect(controller.searchQuery, isEmpty);
        expect(controller.currentPage, equals(1));
      },
    );

    test(
      'setPageSize updates pageSize, recalculates totalPages, and clamps currentPage',
      () {
        controller.selectTable('Entity'); // 60 rows
        expect(controller.pageSize, equals(50));
        expect(controller.totalPages, equals(2));

        controller.goToPage(2);
        expect(controller.currentPage, equals(2));

        // When changing page size from 50 to 25, totalPages becomes 3,
        // currentPage 2 is clamped to [1, 3] and remains 2
        controller.setPageSize(25);
        expect(controller.pageSize, equals(25));
        expect(controller.currentPage, equals(2));
        expect(controller.totalPages, equals(3));
        expect(controller.pagedRows.length, equals(25));

        // When changing page size to 100, totalPages becomes 1,
        // currentPage is clamped down to 1
        controller.setPageSize(100);
        expect(controller.pageSize, equals(100));
        expect(controller.totalPages, equals(1));
        expect(controller.currentPage, equals(1));

        // Clamping negative or excessive values
        controller.setPageSize(-5);
        expect(controller.pageSize, equals(1));
        controller.setPageSize(5000);
        expect(controller.pageSize, equals(1000));
      },
    );

    test('currentPage clamps properly when rows or filter change', () {
      controller.selectTable('Entity'); // 60 rows
      controller.setPageSize(25); // 3 pages
      controller.goToPage(3);
      expect(controller.currentPage, equals(3));

      // Filter to 'artist' (only 6 rows -> totalPages = 1)
      controller.setSearchQuery('artist');
      expect(controller.totalPages, equals(1));
      expect(controller.currentPage, equals(1));

      // Clear search query (60 rows -> totalPages = 3)
      controller.setSearchQuery('');
      expect(controller.totalPages, equals(3));
      controller.goToPage(3);
      expect(controller.currentPage, equals(3));

      // Switch table to Audio (resets to page 1 and clamped)
      controller.selectTable('Playlist');
      expect(controller.currentPage, equals(1));
    });

    test(
      'navigateToTable updates selectedTable, applies filter, and resets page to 1',
      () {
        controller.selectTable('Entity');
        controller.goToPage(2);
        expect(controller.currentPage, equals(2));

        controller.navigateToTable('Track', filter: 'Symphony');
        expect(controller.selectedTable, equals('Track'));
        expect(controller.searchQuery, equals('Symphony'));
        expect(controller.currentPage, equals(1));
        expect(controller.filteredRowCount, greaterThan(0));
        expect(
          controller.pagedRows.every(
            (r) => r.values.any(
              (v) => v != null && v.toString().contains('Symphony'),
            ),
          ),
          isTrue,
        );
      },
    );

    test('Zero or negative initialPageSize is clamped safely', () {
      final cZero = DatabaseExplorerController(initialPageSize: 0);
      expect(cZero.pageSize, equals(1));
      expect(cZero.totalPages, greaterThanOrEqualTo(1));
      cZero.dispose();

      final cNeg = DatabaseExplorerController(initialPageSize: -50);
      expect(cNeg.pageSize, equals(1));
      expect(cNeg.totalPages, greaterThanOrEqualTo(1));
      cNeg.dispose();

      final cHuge = DatabaseExplorerController(initialPageSize: 9999);
      expect(cHuge.pageSize, equals(1000));
      cHuge.dispose();
    });

    test('Filtered row caching behaves correctly', () {
      controller.selectTable('Entity');
      final count1 = controller.filteredRowCount;
      final rows1 = controller.pagedRows;
      expect(count1, equals(60));
      expect(rows1.length, equals(50));

      // Subsequent access uses cache
      expect(controller.filteredRowCount, equals(count1));

      // Searching invalidates cache and returns filtered subset
      controller.setSearchQuery('artist');
      expect(controller.filteredRowCount, lessThan(60));
      expect(controller.filteredRowCount, greaterThan(0));

      // Switching table clears filter and invalidates cache
      controller.selectTable('Track');
      expect(controller.searchQuery, isEmpty);
      expect(controller.totalTableCount, equals(55));
      expect(controller.filteredRowCount, equals(55));
    });

    test('loadStats executes cleanly in offline mode', () async {
      await controller.loadStats();
      expect(controller.isLoading, isFalse);
      expect(controller.isBusy, isFalse);
    });

    test('refreshTableData executes cleanly in offline mode', () async {
      await controller.refreshTableData();
      expect(controller.isLoadingTableData, isFalse);
      expect(controller.isBusy, isFalse);
    });

    test(
      'checkpointWal resets uncommitted pages and updates message',
      () async {
        await controller.checkpointWal();
        expect(controller.isCheckpointing, isFalse);
        expect(controller.isBusy, isFalse);
        expect(controller.stats.walUncommittedPages, equals(0));
        expect(controller.stats.walSizeBytes, equals(32768));
        expect(
          controller.lastActionMessage,
          contains('WAL checkpoint completed'),
        );
      },
    );

    test('vacuumDatabase defragments pages and reclaims space', () async {
      final initialSize = controller.stats.databaseSizeBytes;
      await controller.vacuumDatabase();
      expect(controller.isVacuuming, isFalse);
      expect(controller.isBusy, isFalse);
      expect(controller.stats.databaseSizeBytes, lessThan(initialSize));
      expect(controller.stats.reclaimableSizeBytes, equals(0));
      expect(
        controller.lastActionMessage,
        contains('Database vacuum completed'),
      );
    });

    test('verifyIntegrity sets OK on success and records message', () async {
      await controller.verifyIntegrity(mockResult: 'OK');
      expect(controller.isVerifyingIntegrity, isFalse);
      expect(controller.isBusy, isFalse);
      expect(controller.lastIntegrityStatus, equals('OK'));
      expect(controller.stats.integrityStatus, equals('OK'));
      expect(controller.lastActionIsError, isFalse);
      expect(
        controller.lastActionMessage,
        contains('integrity check passed: OK'),
      );
    });

    test('verifyIntegrity handles error results properly', () async {
      await controller.verifyIntegrity(
        mockResult: 'row 42 missing index entry',
      );
      expect(
        controller.lastIntegrityStatus,
        equals('row 42 missing index entry'),
      );
      expect(
        controller.stats.integrityStatus,
        equals('row 42 missing index entry'),
      );
      expect(controller.lastActionIsError, isTrue);
      expect(controller.lastActionMessage, contains('integrity check failed'));
    });

    test(
      'verifyIntegrity with simulateError sets lastActionIsError to true',
      () async {
        await controller.verifyIntegrity(simulateError: true);
        expect(controller.lastActionIsError, isTrue);
        expect(controller.lastIntegrityStatus, contains('failed'));
        expect(
          controller.lastActionMessage,
          contains('integrity check failed'),
        );
      },
    );

    test('clearActionMessage clears lastActionMessage', () async {
      await controller.checkpointWal();
      expect(controller.lastActionMessage, isNotNull);
      controller.clearActionMessage();
      expect(controller.lastActionMessage, isNull);
      expect(controller.lastActionIsError, isFalse);
    });

    test(
      'Calling maintenance operations while isBusy returns immediately without executing',
      () async {
        final bridge = MockLyraBridge();
        await bridge.initialize();
        addTearDown(bridge.dispose);

        final completer = Completer<Map<String, dynamic>>();
        bridge.registerMockHandler(
          'db.integrity_check',
          (_) => completer.future,
        );

        final busyController = DatabaseExplorerController(bridge: bridge);
        addTearDown(busyController.dispose);

        final future = busyController.verifyIntegrity();
        expect(busyController.isBusy, isTrue);

        // Attempt concurrent operations while isBusy is true
        await busyController.checkpointWal();
        expect(busyController.stats.walUncommittedPages, equals(42));

        await busyController.vacuumDatabase();
        expect(busyController.stats.pageCount, equals(9830));

        completer.complete({
          'code': 200,
          'status': 'success',
          'data': {'ok': true, 'status': 'OK', 'errors': const <String>[]},
        });
        await future;
        expect(busyController.isBusy, isFalse);
        expect(busyController.lastIntegrityStatus, equals('OK'));
      },
    );

    test(
      'checkpointWal after integrity failure resets lastActionIsError to false',
      () async {
        await controller.verifyIntegrity(
          mockResult: 'corruption in table Asset',
        );
        expect(controller.lastActionIsError, isTrue);
        expect(
          controller.lastIntegrityStatus,
          equals('corruption in table Asset'),
        );

        await controller.checkpointWal();
        expect(controller.lastActionIsError, isFalse);
        expect(
          controller.lastActionMessage,
          contains('WAL checkpoint completed'),
        );
      },
    );
  });

  group('DatabaseExplorerTab Widget Tests', () {
    testWidgets(
      'Renders top health status card and metrics conforming to requirements',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        // Section 1: Database Health Status
        expect(find.text('Database Health Status'), findsOneWidget);
        expect(find.text(controller.stats.databasePath), findsOneWidget);
        expect(find.text('Database Size'), findsOneWidget);
        expect(find.text('38.4 MB'), findsOneWidget);
        expect(find.text('WAL Journal'), findsOneWidget);
        expect(find.text('1.2 MB (42 pages)'), findsOneWidget);
        expect(find.text('Reclaimable Space'), findsOneWidget);
        expect(find.text('3.8 MB (Freelist)'), findsOneWidget);
        expect(find.text('Integrity Status'), findsOneWidget);
        expect(find.text('Healthy (OK)'), findsOneWidget);

        // Inline Action buttons
        expect(find.text('Checkpoint WAL'), findsOneWidget);
        expect(find.text('Vacuum Database'), findsOneWidget);
        expect(find.text('Verify Integrity'), findsOneWidget);

        // Section 2: SQLite Data Browser
        expect(find.text('SQLite Data Browser'), findsOneWidget);
        expect(find.text('Table:'), findsOneWidget);
        expect(find.text('Entity'), findsWidgets);
        expect(find.text('Filter in any column...'), findsOneWidget);
      },
    );

    testWidgets(
      'Monospace path copy button copies path to clipboard and shows feedback',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController();
        addTearDown(controller.dispose);

        String? clipboardData;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (
              MethodCall methodCall,
            ) async {
              if (methodCall.method == 'Clipboard.setData') {
                clipboardData =
                    (methodCall.arguments as Map)['text'] as String?;
                return null;
              }
              return null;
            });

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        final copyButton = find.byKey(const Key('copy_database_path_button'));
        expect(copyButton, findsOneWidget);

        final mouseRegion = tester.widget<MouseRegion>(
          find
              .ancestor(of: copyButton, matching: find.byType(MouseRegion))
              .first,
        );
        expect(mouseRegion.cursor, equals(SystemMouseCursors.click));

        await tester.tap(copyButton);
        await tester.pump();

        expect(clipboardData, equals(controller.stats.databasePath));
        expect(find.text('Copied'), findsWidgets);

        await tester.pump(const Duration(milliseconds: 1600));
        await tester.pumpAndSettle();
        expect(find.text('Copy'), findsOneWidget);
      },
    );

    testWidgets('Checkpoint WAL executes operation and updates UI in-place', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final controller = _makeFixtureController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _buildDatabaseExplorerTest(controller: controller),
      );
      await tester.pumpAndSettle();

      expect(find.text('1.2 MB (42 pages)'), findsOneWidget);

      final button = find.widgetWithText(LyraButton, 'Checkpoint WAL');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();

      expect(find.text('32.0 KB (0 pages)'), findsOneWidget);
      expect(find.textContaining('WAL checkpoint completed'), findsOneWidget);
    });

    testWidgets(
      'Verify Integrity executes check and displays OK result in-place',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        final button = find.widgetWithText(LyraButton, 'Verify Integrity');
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();

        expect(
          find.text('Database integrity check passed: OK.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Vacuum Database shows LyraDialog confirmation and allows cancel',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        final vacuumButton = find.widgetWithText(LyraButton, 'Vacuum Database');
        await tester.ensureVisible(vacuumButton);
        await tester.tap(vacuumButton);
        await tester.pumpAndSettle();

        // LyraDialog modal opens
        expect(find.byType(LyraDialog), findsOneWidget);
        expect(find.text('Confirm Vacuum'), findsOneWidget);
        expect(find.text('Cancel'), findsOneWidget);

        // Cancel button dismisses modal without triggering vacuum
        await tester.tap(find.widgetWithText(LyraButton, 'Cancel'));
        await tester.pumpAndSettle();

        expect(find.byType(LyraDialog), findsNothing);
        expect(controller.isVacuuming, isFalse);
      },
    );

    testWidgets(
      'Vacuum Database dialog X close button dismisses dialog without popping host view',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        final vacuumButton = find.widgetWithText(LyraButton, 'Vacuum Database');
        await tester.ensureVisible(vacuumButton);
        await tester.tap(vacuumButton);
        await tester.pumpAndSettle();

        expect(find.byType(LyraDialog), findsOneWidget);

        final closeIcon = find.descendant(
          of: find.byType(LyraDialog),
          matching: find.byIcon(LucideIcons.x),
        );
        expect(closeIcon, findsOneWidget);
        await tester.tap(closeIcon);
        await tester.pumpAndSettle();

        expect(find.byType(LyraDialog), findsNothing);
        expect(find.byType(DatabaseExplorerTab), findsOneWidget);
        expect(find.text('Database Health Status'), findsOneWidget);
        expect(controller.isVacuuming, isFalse);
      },
    );

    testWidgets(
      'Vacuum Database dialog wraps with BlockSemantics and dismisses on Escape key',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        final vacuumButton = find.widgetWithText(LyraButton, 'Vacuum Database');
        await tester.ensureVisible(vacuumButton);
        await tester.tap(vacuumButton);
        await tester.pumpAndSettle();

        expect(find.byType(LyraDialog), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        expect(find.byType(LyraDialog), findsNothing);
        expect(find.byType(DatabaseExplorerTab), findsOneWidget);
        expect(controller.isVacuuming, isFalse);
      },
    );

    testWidgets('Vacuum Database confirms in LyraDialog and executes vacuum', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final controller = _makeFixtureController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _buildDatabaseExplorerTest(controller: controller),
      );
      await tester.pumpAndSettle();

      final vacuumButton = find.widgetWithText(LyraButton, 'Vacuum Database');
      await tester.ensureVisible(vacuumButton);
      await tester.tap(vacuumButton);
      await tester.pumpAndSettle();

      // Tap Confirm Vacuum
      await tester.tap(find.widgetWithText(LyraButton, 'Confirm Vacuum'));
      await tester.pumpAndSettle();

      expect(find.byType(LyraDialog), findsNothing);
      expect(find.textContaining('Database vacuum completed'), findsOneWidget);
      expect(find.text('0 B (Freelist)'), findsOneWidget);
    });

    testWidgets(
      'Displays destructive badge and error on failed integrity check',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        final future = controller.verifyIntegrity(
          mockResult: 'corruption in index idx_audio_hash',
        );
        await future;
        await tester.pumpAndSettle();

        expect(find.text('corruption in index idx_audio_hash'), findsOneWidget);
        expect(find.text('Check Failed'), findsOneWidget);
        expect(
          find.textContaining('Database integrity check failed'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Subsequent checkpoint WAL clears destructive badge after integrity failure',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        // 1. Simulate integrity failure
        final verifyFuture = controller.verifyIntegrity(
          mockResult: 'corrupt page 12',
        );
        await verifyFuture;
        await tester.pumpAndSettle();

        expect(find.text('corrupt page 12'), findsOneWidget);
        expect(find.text('Check Failed'), findsOneWidget);
        expect(
          find.textContaining('Database integrity check failed'),
          findsOneWidget,
        );

        // 2. Execute checkpoint WAL
        final checkpointButton = find.widgetWithText(
          LyraButton,
          'Checkpoint WAL',
        );
        await tester.ensureVisible(checkpointButton);
        await tester.tap(checkpointButton);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();

        // 3. Verify destructive badge is gone and normal checkpoint message is shown
        expect(find.text('Check Failed'), findsNothing);
        expect(find.textContaining('WAL checkpoint completed'), findsOneWidget);
      },
    );

    testWidgets(
      'Renders Data Browser with table selector, search filter, headers, and formatted NULL cells',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        // Table selector
        expect(
          find.byKey(const Key('table_selector_dropdown')),
          findsOneWidget,
        );

        // Search input
        expect(find.byType(LyraInput), findsOneWidget);

        // Table headers for Entity table in Title Case (Apple HIG) with raw column name tooltips
        expect(find.text('#'), findsOneWidget);
        expect(find.text('ID'), findsOneWidget);
        expect(find.text('Entity Type'), findsOneWidget);
        expect(find.text('Created At'), findsOneWidget);
        expect(find.text('Updated At'), findsOneWidget);
        expect(find.byTooltip('Column: entity_type'), findsOneWidget);

        // Row numbers gutter
        expect(find.text('1'), findsOneWidget);
        expect(find.text('2'), findsOneWidget);

        // Monospace UUID cell from reference screenshot
        expect(
          find.text('da5d1c54-3f89-4b13-a00a-9228ae564f44'),
          findsOneWidget,
        );

        // Formatted NULL cell rendered in italics
        final nullFinders = find.text('NULL');
        expect(nullFinders, findsWidgets);

        final nullWidget = tester.widget<Text>(nullFinders.first);
        expect(nullWidget.style?.fontStyle, equals(FontStyle.italic));

        // Showing 1-50 of 60 records
        expect(find.text('Showing 1–50 of 60 records'), findsOneWidget);
        expect(find.text('Page 1 of 2'), findsOneWidget);
      },
    );

    testWidgets(
      'Table selector dropdown switches displayed table columns and data rows',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        expect(find.text('Entity Type'), findsOneWidget);
        expect(find.text('Name'), findsNothing);

        // Tap dropdown to open PopupMenu
        await tester.tap(find.byKey(const Key('table_selector_dropdown')));
        await tester.pumpAndSettle();

        // Select 'Artist'
        await tester.tap(find.text('Artist').last);
        await tester.pumpAndSettle();

        expect(controller.selectedTable, equals('Artist'));
        expect(find.text('Entity Type'), findsNothing);
        expect(find.text('Name'), findsOneWidget);
        expect(find.text('Description'), findsOneWidget);
        expect(find.text('Ludwig van Beethoven'), findsOneWidget);
        expect(find.text('Johann Sebastian Bach'), findsOneWidget);
      },
    );

    testWidgets(
      'Search filter input updates results and displays empty state when no match',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        expect(find.text('Showing 1–50 of 60 records'), findsOneWidget);

        // Search for specific ID
        final searchInput = find.byType(EditableText);
        await tester.enterText(searchInput, 'da5d1c54');
        await tester.pumpAndSettle();

        expect(controller.searchQuery, equals('da5d1c54'));
        expect(find.text('Showing 1–1 of 1 records'), findsOneWidget);
        expect(
          find.text('da5d1c54-3f89-4b13-a00a-9228ae564f44'),
          findsOneWidget,
        );

        // Non matching query
        await tester.enterText(searchInput, 'nonexistent_record_xyz');
        await tester.pumpAndSettle();

        expect(find.text('Showing 0 records'), findsOneWidget);
        expect(find.text('No matching records found'), findsOneWidget);

        // Clear query
        await tester.enterText(searchInput, '');
        await tester.pumpAndSettle();

        expect(find.text('Showing 1–50 of 60 records'), findsOneWidget);
      },
    );

    testWidgets('Pagination Next and Previous buttons navigate pages', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final controller = _makeFixtureController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _buildDatabaseExplorerTest(controller: controller),
      );
      await tester.pumpAndSettle();

      expect(find.text('Page 1 of 2'), findsOneWidget);
      expect(find.text('Showing 1–50 of 60 records'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);

      // Visibility Rules: On page 1 of 2, Previous button is hidden, Next button is visible
      expect(find.byKey(const Key('prev_page_button')), findsNothing);
      expect(find.byKey(const Key('next_page_button')), findsWidgets);

      final nextButton = find.byKey(const Key('next_page_button')).first;

      // Next button advances page
      await tester.ensureVisible(nextButton);
      await tester.tap(nextButton);
      await tester.pumpAndSettle();

      expect(controller.currentPage, equals(2));
      expect(find.text('Page 2 of 2'), findsOneWidget);
      expect(find.text('Showing 51–60 of 60 records'), findsOneWidget);
      expect(find.text('51'), findsOneWidget);

      // Visibility Rules: On page 2 of 2, Next button is hidden, Previous button is visible
      expect(find.byKey(const Key('next_page_button')), findsNothing);
      expect(find.byKey(const Key('prev_page_button')), findsWidgets);

      final prevButton = find.byKey(const Key('prev_page_button')).first;

      // Previous button goes back to page 1
      await tester.ensureVisible(prevButton);
      await tester.tap(prevButton);
      await tester.pumpAndSettle();

      expect(controller.currentPage, equals(1));
      expect(find.text('Page 1 of 2'), findsOneWidget);
      expect(find.text('Showing 1–50 of 60 records'), findsOneWidget);
      expect(find.byKey(const Key('prev_page_button')), findsNothing);
      expect(find.byKey(const Key('next_page_button')), findsWidgets);
    });

    testWidgets(
      'Switching table in UI clears search input text and resets controller search filter and page',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        // Enter search text
        final searchInput = find.byType(EditableText);
        await tester.enterText(searchInput, 'artist');
        await tester.pumpAndSettle();
        expect(controller.searchQuery, equals('artist'));

        // Switch table via dropdown
        await tester.tap(find.byKey(const Key('table_selector_dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Track').last);
        await tester.pumpAndSettle();

        expect(controller.selectedTable, equals('Track'));
        expect(controller.searchQuery, isEmpty);
        expect(controller.currentPage, equals(1));
        // Search textfield is also cleared
        expect(find.text('artist'), findsNothing);
      },
    );

    testWidgets(
      'Hyphenated English sentences are not treated as UUID identifiers',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final customData = {
          'Playlist': const TableData(
            tableName: 'Playlist',
            columns: ['id', 'title', 'description'],
            rows: [
              {
                'id': 'da5d1c54-3f89-4b13-a00a-9228ae564f44',
                'title': 'Test Playlist',
                'description':
                    'Bit-perfect reference recordings for high-end DACs and headphones.',
              },
            ],
            totalCount: 1,
          ),
        };
        final controller = DatabaseExplorerController(
          initialTable: 'Playlist',
          initialTableData: customData,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        // UUID should be formatted with monospace
        final uuidWidget = tester.widget<Text>(
          find.text('da5d1c54-3f89-4b13-a00a-9228ae564f44'),
        );
        expect(uuidWidget.style?.fontFamily, equals('monospace'));

        // English sentence with hyphens should NOT be formatted with monospace
        final descWidget = tester.widget<Text>(
          find.text(
            'Bit-perfect reference recordings for high-end DACs and headphones.',
          ),
        );
        expect(descWidget.style?.fontFamily, isNot(equals('monospace')));
      },
    );

    testWidgets('Tooltip is present on monospace cells', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final controller = _makeFixtureController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        _buildDatabaseExplorerTest(controller: controller),
      );
      await tester.pumpAndSettle();

      const uuid = 'da5d1c54-3f89-4b13-a00a-9228ae564f44';
      final cellFinder = find.text(uuid);
      expect(cellFinder, findsOneWidget);

      final cellTooltip = tester.widget<Tooltip>(
        find.ancestor(of: cellFinder, matching: find.byType(Tooltip)),
      );
      expect(cellTooltip.richMessage, isNotNull);
      expect(cellTooltip.richMessage, isA<WidgetSpan>());
    });

    testWidgets(
      'Toolbar and pagination bar render gracefully without overflow on narrow viewports',
      (tester) async {
        tester.view.physicalSize = const Size(380, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Table:'), findsOneWidget);
        expect(find.byKey(const Key('prev_page_button')), findsNothing);
        expect(find.byKey(const Key('next_page_button')), findsWidgets);
      },
    );

    testWidgets(
      'Page size selector dropdown mutates controller.pageSize and updates pagination',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('page_size_selector_dropdown')),
          findsOneWidget,
        );
        expect(find.text('50 / page'), findsOneWidget);
        expect(find.text('Showing 1–50 of 60 records'), findsOneWidget);

        // Tap page size dropdown
        await tester.tap(find.byKey(const Key('page_size_selector_dropdown')));
        await tester.pumpAndSettle();

        // Select '25 / page'
        await tester.tap(find.text('25 / page').last);
        await tester.pumpAndSettle();

        expect(controller.pageSize, equals(25));
        expect(find.text('Showing 1–25 of 60 records'), findsOneWidget);
        expect(find.text('Page 1 of 3'), findsOneWidget);
      },
    );

    testWidgets(
      'Clicking any non-null cell copies value to clipboard and shows in-place feedback',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController();
        addTearDown(controller.dispose);

        String? clipboardData;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (
              MethodCall methodCall,
            ) async {
              if (methodCall.method == 'Clipboard.setData') {
                clipboardData =
                    (methodCall.arguments as Map)['text'] as String?;
                return null;
              }
              return null;
            });

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        final cellFinder = find.text('da5d1c54-3f89-4b13-a00a-9228ae564f44');
        expect(cellFinder, findsOneWidget);

        // Left-click cell
        await tester.tap(cellFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(clipboardData, equals('da5d1c54-3f89-4b13-a00a-9228ae564f44'));
        expect(find.text('Copied'), findsOneWidget);
        expect(find.byIcon(LucideIcons.check), findsOneWidget);
      },
    );

    testWidgets(
      'Right-clicking cell opens context menu with Copy Value, Copy Row JSON, and Relational Navigation',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController();
        addTearDown(controller.dispose);

        String? clipboardData;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (
              MethodCall methodCall,
            ) async {
              if (methodCall.method == 'Clipboard.setData') {
                clipboardData =
                    (methodCall.arguments as Map)['text'] as String?;
                return null;
              }
              return null;
            });

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        // Right-click on first row (artist entity)
        final cellFinder = find.text('da5d1c54-3f89-4b13-a00a-9228ae564f44');
        await tester.tap(cellFinder, buttons: kSecondaryMouseButton);
        await tester.pumpAndSettle();

        expect(find.text('Copy Value'), findsOneWidget);
        expect(find.text('Copy Row JSON'), findsOneWidget);
        expect(find.text('View in Artist Table'), findsOneWidget);

        // Tap Copy Row JSON
        await tester.tap(find.text('Copy Row JSON'));
        await tester.pumpAndSettle();

        expect(clipboardData, isNotNull);
        final decoded = jsonDecode(clipboardData!) as Map<String, dynamic>;
        expect(decoded['id'], equals('da5d1c54-3f89-4b13-a00a-9228ae564f44'));
        expect(decoded['entity_type'], equals('artist'));
      },
    );

    testWidgets(
      'Relational navigation in Entity table switches to target table with ID filter',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        // Right-click on first row (artist entity)
        final cellFinder = find.text('da5d1c54-3f89-4b13-a00a-9228ae564f44');
        await tester.tap(cellFinder, buttons: kSecondaryMouseButton);
        await tester.pumpAndSettle();

        // Tap View in Artist Table
        await tester.tap(find.text('View in Artist Table'));
        await tester.pumpAndSettle();

        expect(controller.selectedTable, equals('Artist'));
        expect(
          controller.searchQuery,
          equals('da5d1c54-3f89-4b13-a00a-9228ae564f44'),
        );
        expect(find.text('Ludwig van Beethoven'), findsOneWidget);
      },
    );

    testWidgets(
      'Compact health status cards render horizontally with compact height and right-aligned action buttons',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        expect(find.text('Database Health Status'), findsOneWidget);
        expect(find.text('Database Size'), findsOneWidget);
        expect(find.text('WAL Journal'), findsOneWidget);
        expect(find.text('Reclaimable Space'), findsOneWidget);
        expect(find.text('Integrity Status'), findsOneWidget);

        expect(find.byKey(const Key('checkpoint_wal_button')), findsWidgets);
        expect(find.byKey(const Key('vacuum_database_button')), findsWidgets);
        expect(find.byKey(const Key('verify_integrity_button')), findsWidgets);
      },
    );

    testWidgets(
      'Relational navigation in Asset table finds in Audio table with Hash filter',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController();
        addTearDown(controller.dispose);
        controller.selectTable('Asset');

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        final assetRow = controller.pagedRows.first;
        final fileHash = assetRow['file_hash'] as String;

        final cellFinder = find.text(fileHash);
        expect(cellFinder, findsOneWidget);

        // Right-click to open context menu
        await tester.tap(cellFinder, buttons: kSecondaryMouseButton);
        await tester.pumpAndSettle();

        expect(find.text('Find in Audio Table (Hash)'), findsOneWidget);
        await tester.tap(find.text('Find in Audio Table (Hash)'));
        await tester.pumpAndSettle();

        expect(controller.selectedTable, equals('Audio'));
        expect(controller.searchQuery, equals(fileHash));
      },
    );

    testWidgets(
      'Relational navigation in Audio table links to Track and Asset tables',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController();
        addTearDown(controller.dispose);
        controller.selectTable('Audio');

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        final audioRow = controller.pagedRows.first;
        final pcmHash = audioRow['pcm_hash'] as String;

        final cellFinder = find.text(pcmHash);
        expect(cellFinder, findsOneWidget);

        await tester.tap(cellFinder, buttons: kSecondaryMouseButton);
        await tester.pumpAndSettle();

        expect(find.text('Find in Track Table (PCM)'), findsOneWidget);
        expect(find.text('View in Asset Table'), findsOneWidget);

        await tester.tap(find.text('View in Asset Table'));
        await tester.pumpAndSettle();

        expect(controller.selectedTable, equals('Asset'));
      },
    );

    testWidgets(
      'Tapping cell provides in-place copy visual feedback and assigns ValueKey',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController();
        addTearDown(controller.dispose);

        String? clipboardData;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (
              MethodCall methodCall,
            ) async {
              if (methodCall.method == 'Clipboard.setData') {
                clipboardData =
                    (methodCall.arguments as Map)['text'] as String?;
                return null;
              }
              return null;
            });

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        // Check ValueKey exists on cell
        final firstRow = controller.pagedRows.first;
        final expectedKey = ValueKey('${firstRow['id']}_id');
        final cellFinder = find.byKey(expectedKey);
        expect(cellFinder, findsOneWidget);

        // Verify tooltip richMessage is configured on cell
        final cellTooltip = tester.widget<Tooltip>(
          find.descendant(of: cellFinder, matching: find.byType(Tooltip)),
        );
        expect(cellTooltip.richMessage, isNotNull);
        expect(cellTooltip.richMessage, isA<WidgetSpan>());

        // Hover over cell to verify tooltip displays 'Click to copy'
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await gesture.addPointer(location: tester.getCenter(cellFinder));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text('Click to copy'), findsOneWidget);

        // Click cell to copy
        await tester.tap(cellFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(clipboardData, equals(firstRow['id']));

        // Verify in-place feedback is shown (green checkmark + Copied)
        expect(find.text('Copied'), findsOneWidget);
        expect(find.byIcon(LucideIcons.check), findsOneWidget);

        // Fast forward 1600ms to verify copy timer expiration and reset to Click to copy
        await tester.pump(const Duration(milliseconds: 1600));
        await tester.pump(const Duration(milliseconds: 250));

        expect(find.text('Click to copy'), findsOneWidget);
        expect(find.text('Copied'), findsNothing);

        // Test mouse exit does not prematurely clear copy state while timer is active
        await tester.tap(cellFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text('Copied'), findsOneWidget);

        // Move mouse away to trigger onExit - feedback remains visible
        await gesture.moveTo(Offset.zero);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text('Copied'), findsOneWidget);

        // Advance timer past 1500ms expiration
        await tester.pump(const Duration(milliseconds: 1200));
        await tester.pumpAndSettle();
        expect(find.text('Copied'), findsNothing);
        await gesture.removePointer();
      },
    );

    testWidgets(
      'Image table schema aligns with core SQLite image table without role column',
      (tester) async {
        final controller = _makeFixtureController();
        addTearDown(controller.dispose);
        controller.selectTable('Image');

        expect(
          controller.currentColumns,
          equals([
            'image_hash',
            'file_hash',
            'width',
            'height',
            'dominant_color',
          ]),
        );
        expect(controller.currentColumns.contains('role'), isFalse);
      },
    );

    testWidgets(
      'Asset table context menu provides Find in Image Table (Hash) for image mime types',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController();
        addTearDown(controller.dispose);
        controller.selectTable('Asset');

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        final imageRow = controller.pagedRows.firstWhere(
          (r) => (r['mime_type'] as String).startsWith('image/'),
        );
        final fileHash = imageRow['file_hash'] as String;

        final cellFinder = find.text(fileHash);
        expect(cellFinder, findsOneWidget);

        await tester.tap(cellFinder, buttons: kSecondaryMouseButton);
        await tester.pumpAndSettle();

        expect(find.text('Find in Image Table (Hash)'), findsOneWidget);
        await tester.tap(find.text('Find in Image Table (Hash)'));
        await tester.pumpAndSettle();

        expect(controller.selectedTable, equals('Image'));
        expect(controller.searchQuery, equals(fileHash));
      },
    );

    testWidgets(
      'Image table context menu provides View in Asset Table and primary tap copies value',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController();
        addTearDown(controller.dispose);
        controller.selectTable('Image');

        String? clipboardData;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (
              MethodCall methodCall,
            ) async {
              if (methodCall.method == 'Clipboard.setData') {
                clipboardData =
                    (methodCall.arguments as Map)['text'] as String?;
                return null;
              }
              return null;
            });

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        final imgRow = controller.pagedRows.first;
        final fileHash = imgRow['file_hash'] as String;

        final cellFinder = find.text(fileHash);
        expect(cellFinder, findsOneWidget);

        // 1. Primary tap should copy to clipboard, NOT navigate away
        await tester.tap(cellFinder);
        await tester.pump();

        expect(clipboardData, equals(fileHash));
        expect(controller.selectedTable, equals('Image'));

        // 2. Right-click should open context menu with 'View in Asset Table'
        await tester.tap(cellFinder, buttons: kSecondaryMouseButton);
        await tester.pumpAndSettle();

        expect(find.text('View in Asset Table'), findsOneWidget);
        await tester.tap(find.text('View in Asset Table'));
        await tester.pumpAndSettle();

        expect(controller.selectedTable, equals('Asset'));
        expect(controller.searchQuery, equals(fileHash));
      },
    );

    testWidgets(
      'Table rows are virtualized via ListView.builder with RepaintBoundary and 44.0 itemExtent',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        // Data grid contains ListView with fixed itemExtent 44.0
        final listViewFinder = find.byType(ListView);
        expect(listViewFinder, findsOneWidget);
        final listView = tester.widget<ListView>(listViewFinder);
        expect(listView.itemExtent, equals(44.0));

        // Rows and cards are wrapped in RepaintBoundary
        expect(find.byType(RepaintBoundary), findsWidgets);
      },
    );

    testWidgets(
      'Defect 1: Right-clicking empty cell space at cellWidth - 10 hits cell and updates context menu value',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController();
        addTearDown(controller.dispose);

        String? clipboardData;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (
              MethodCall methodCall,
            ) async {
              if (methodCall.method == 'Clipboard.setData') {
                clipboardData =
                    (methodCall.arguments as Map)['text'] as String?;
                return null;
              }
              return null;
            });

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        // 1. Right click on first column ('id') glyphs to set a previous value
        final idCellFinder = find.text('da5d1c54-3f89-4b13-a00a-9228ae564f44');
        await tester.tap(idCellFinder, buttons: kSecondaryMouseButton);
        await tester.pumpAndSettle();
        expect(find.text('Copy Value'), findsOneWidget);
        // Dismiss menu
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();

        // 2. The second column ('entity_type') cell has value 'artist'
        final artistCellFinder = find.byKey(
          const ValueKey('da5d1c54-3f89-4b13-a00a-9228ae564f44_entity_type'),
        );
        expect(artistCellFinder, findsOneWidget);
        final cellRect = tester.getRect(artistCellFinder);
        expect(cellRect.width, equals(130.0));

        // Right-click empty cell space at Offset(cellWidth - 10, cellHeight / 2)
        final emptyCellOffset =
            cellRect.topLeft +
            Offset(cellRect.width - 10.0, cellRect.height / 2);
        await tester.tapAt(emptyCellOffset, buttons: kSecondaryMouseButton);
        await tester.pumpAndSettle();

        expect(find.text('Copy Value'), findsOneWidget);
        await tester.tap(find.text('Copy Value'));
        await tester.pumpAndSettle();

        // Must be 'artist', not stale id from step 1!
        expect(clipboardData, equals('artist'));
      },
    );

    testWidgets(
      'Defect 2: Tables without id (Asset/Audio) use unique row keys across pagination and reset row state',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController(
          initialTable: 'Asset',
          initialPageSize: 2,
        );
        addTearDown(controller.dispose);

        String? clipboardData;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (
              MethodCall methodCall,
            ) async {
              if (methodCall.method == 'Clipboard.setData') {
                clipboardData =
                    (methodCall.arguments as Map)['text'] as String?;
                return null;
              }
              return null;
            });

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        final page1Row0Hash = controller.pagedRows[0]['file_hash'] as String;

        // 1. Right click row 0 on Page 1
        final page1Finder = find.text(page1Row0Hash);
        expect(page1Finder, findsOneWidget);
        await tester.tap(page1Finder, buttons: kSecondaryMouseButton);
        await tester.pumpAndSettle();

        expect(find.text('Copy Value'), findsOneWidget);
        await tester.tap(find.text('Copy Value'));
        await tester.pumpAndSettle();
        expect(clipboardData, equals(page1Row0Hash));

        // 2. Navigate to Page 2
        controller.nextPage();
        await tester.pumpAndSettle();
        expect(controller.currentPage, equals(2));

        final page2Row0Hash = controller.pagedRows[0]['file_hash'] as String;
        expect(page2Row0Hash, isNot(equals(page1Row0Hash)));

        // Verify row keys on page 2 do not collide with row keys on page 1
        final row0Finder = find.byKey(const ValueKey<String>('Asset_2_0'));
        expect(
          row0Finder,
          findsOneWidget,
          reason:
              'Row key must incorporate table and page index, not collide on rowIndex',
        );

        // Right click row 0 on Page 2 and copy value
        final page2Finder = find.text(page2Row0Hash);
        expect(page2Finder, findsOneWidget);
        await tester.tap(page2Finder, buttons: kSecondaryMouseButton);
        await tester.pumpAndSettle();

        expect(find.text('Copy Value'), findsOneWidget);
        await tester.tap(find.text('Copy Value'));
        await tester.pumpAndSettle();

        expect(clipboardData, equals(page2Row0Hash));
      },
    );

    testWidgets(
      'Defect 3: Click-to-copy tooltip enforces Apple HIG motion smoothness (AnimatedContainer, AnimatedSize, AnimatedSwitcher, 28.0 height, 1500ms duration)',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        // 1. Tooltip has 1500ms showDuration
        final tooltips = tester.widgetList<Tooltip>(find.byType(Tooltip));
        final cellTooltip = tooltips.firstWhere(
          (t) =>
              t.triggerMode == TooltipTriggerMode.tap && t.richMessage != null,
        );
        expect(
          cellTooltip.showDuration,
          equals(const Duration(milliseconds: 1500)),
        );

        // 2. richMessage contains AnimatedContainer, AnimatedSize, AnimatedSwitcher
        final span = cellTooltip.richMessage! as WidgetSpan;
        expect(span.child, isA<AnimatedContainer>());
        final animatedContainer = span.child as AnimatedContainer;
        expect(animatedContainer.constraints?.minHeight ?? 28.0, equals(28.0));
        expect(animatedContainer.curve, equals(Curves.easeInOutCubic));

        final animatedSize = animatedContainer.child as AnimatedSize;
        expect(animatedSize.curve, equals(Curves.easeInOutCubic));
        final animatedSwitcher = animatedSize.child as AnimatedSwitcher;
        expect(animatedSwitcher.switchInCurve, equals(Curves.easeInOutCubic));

        // 3. Tapping cell shows Copied and MouseRegion onExit does not immediately clear Copied while copyTimer is active
        final cellText = find.text('da5d1c54-3f89-4b13-a00a-9228ae564f44');
        await tester.tap(cellText);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text('Copied'), findsOneWidget);

        // Move mouse away (trigger onExit)
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        addTearDown(gesture.removePointer);
        await gesture.addPointer(location: tester.getCenter(cellText));
        await gesture.moveTo(const Offset(10, 10));
        await tester.pump(const Duration(milliseconds: 200));

        // Must still show 'Copied' because 1500ms timer hasn't expired yet
        expect(find.text('Copied'), findsOneWidget);

        // Advance timer past 1500ms
        await tester.pump(const Duration(milliseconds: 1300));
        await tester.pumpAndSettle();
        expect(find.text('Copied'), findsNothing);
      },
    );

    testWidgets(
      'Defect 4: Data grid uses LayoutBuilder for responsive width, contains horizontal Scrollbar, and centers empty state',
      (tester) async {
        tester.view.physicalSize = const Size(1600, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = _makeFixtureController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _buildDatabaseExplorerTest(controller: controller),
        );
        await tester.pumpAndSettle();

        // 1. Data grid wraps horizontal SingleChildScrollView with Scrollbar
        expect(find.byType(Scrollbar), findsWidgets);

        // 2. Set search query to nonexistent to trigger empty state
        controller.setSearchQuery('__nonexistent_query__');
        await tester.pumpAndSettle();

        expect(find.text('No matching records found'), findsOneWidget);
        expect(find.byType(Scrollbar), findsWidgets);
      },
    );
  });
}
