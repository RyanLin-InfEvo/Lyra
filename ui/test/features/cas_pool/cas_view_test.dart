// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import '../../helpers/stub_lyra_bridge.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/widgets/lyra_button.dart';
import 'package:ui/design_system/widgets/lyra_dialog.dart';
import 'package:ui/features/cas_pool/cas_view.dart';
import 'package:ui/features/models/cas_object.dart';

Map<String, dynamic> _casStatsResponse({
  int totalObjects = 4,
  int totalBytes = 4096,
  int audioBytes = 2048,
  int imageBytes = 1024,
  int textBytes = 512,
  int otherBytes = 512,
  int diskObjects = 5,
  int diskBytes = 5120,
  bool hasDiskMismatch = true,
  int waveformCacheBytes = 0,
  int databaseBytes = 40 * 1024 * 1024,
  int orphanedCount = 0,
  int orphanedBytes = 0,
}) => {
  'code': 200,
  'status': 'success',
  'data': {
    'total_objects': totalObjects,
    'total_bytes': totalBytes,
    'audio_bytes': audioBytes,
    'image_bytes': imageBytes,
    'text_bytes': textBytes,
    'other_bytes': otherBytes,
    'disk_objects': diskObjects,
    'disk_bytes': diskBytes,
    'has_disk_mismatch': hasDiskMismatch,
    'waveform_cache_bytes': waveformCacheBytes,
    'database_bytes': databaseBytes,
    'orphaned_count': orphanedCount,
    'orphaned_bytes': orphanedBytes,
  },
};

Widget _buildCasViewTest({
  List<CasObject>? casObjects,
  VoidCallback? onVerifyAll,
  ValueChanged<CasObject>? onInspectAsset,
  CasController? controller,
  DatabaseExplorerController? dbController,
  ValueNotifier<ThemeMode>? themeNotifier,
}) {
  final themeModeNotifier =
      themeNotifier ?? ValueNotifier<ThemeMode>(ThemeMode.dark);
  const factory = ShadcnFactory();

  final defaultObjects = [
    CasObject(
      hash: 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      sizeBytes: 15 * 1024 * 1024,
      mimeType: 'audio/flac',
      createdAt: DateTime.parse('2026-01-01T00:00:00Z'),
      assetType: 'audio',
      references: 3,
    ),
    CasObject(
      hash: 'a1b2c3d4e5f60718293a4b5c6d7e8f90123456789abcdef0123456789abcdef0',
      sizeBytes: 2 * 1024 * 1024,
      mimeType: 'image/jpeg',
      createdAt: DateTime.parse('2026-01-02T00:00:00Z'),
      assetType: 'cover',
      references: 1,
    ),
  ];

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
            child: Scaffold(
              body: CasView(
                casObjects: casObjects ?? defaultObjects,
                onVerifyAll: onVerifyAll,
                onInspectAsset: onInspectAsset,
                controller: controller,
                dbController: dbController,
              ),
            ),
          ),
        );
      },
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CasView Widget Tests', () {
    testWidgets('Renders header, segmented storage bar, table headers, and rows', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(_buildCasViewTest());
      await tester.pumpAndSettle();

      // 1. Header check: Clean title, no long subtitle
      expect(find.text('CAS Storage'), findsOneWidget);
      expect(
        find.text(
          'Content-addressed storage metrics, SQLite database explorer, and engine settings.',
        ),
        findsNothing,
      );

      // 2. Action buttons removed from top header (100% clean and safe in Storage Overview)
      expect(find.text('Verify Integrity'), findsNothing);
      expect(find.text('Prune Orphans'), findsNothing);
      expect(find.text('Clear Waveforms'), findsNothing);
      expect(find.text('Clear Waveform Cache'), findsNothing);

      // 3. Horizontal Segmented Storage Bar & Legend check
      expect(find.text('Audio '), findsOneWidget);
      expect(find.text('Images '), findsOneWidget);
      expect(find.text('Covers '), findsNothing);
      expect(find.text('Waveforms '), findsOneWidget);
      expect(find.text('Database '), findsOneWidget);
      expect(find.textContaining('Total'), findsOneWidget);

      // Verify rich non-white colors are present
      final containers = tester.widgetList<Container>(find.byType(Container));
      final colors = <Color>[];
      for (final c in containers) {
        if (c.color != null) colors.add(c.color!);
        if (c.decoration is BoxDecoration &&
            (c.decoration as BoxDecoration).color != null) {
          colors.add((c.decoration as BoxDecoration).color!);
        }
      }
      expect(colors.contains(const Color(0xFF3B82F6)), isTrue);
      expect(colors.contains(const Color(0xFF10B981)), isTrue);
      expect(colors.contains(const Color(0xFFF59E0B)), isTrue);
      expect(colors.contains(const Color(0xFF8B5CF6)), isTrue);

      // 4. Old square metric cards must be completely removed
      expect(find.text('TOTAL BLOBS'), findsNothing);
      expect(find.text('STORAGE CAPACITY'), findsNothing);
      expect(find.text('IMMUTABILITY STATUS'), findsNothing);

      // 5. Table headers check: Title Case, no ALL CAPS
      expect(find.text('Integrity Hash'), findsOneWidget);
      expect(find.text('File Size'), findsOneWidget);
      expect(find.text('MIME Type'), findsOneWidget);
      expect(find.text('References'), findsOneWidget);
      expect(find.text('STATUS / ACTIONS'), findsNothing);

      // 6. Blob row items
      expect(
        find.text(
          'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
        ),
        findsOneWidget,
      );
      expect(find.text('15.0 MB'), findsWidgets);
      expect(find.text('audio/flac'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);

      // 7. No redundant Verified badge on normal items
      expect(find.text('Verified'), findsNothing);
    });

    testWidgets('Switches views cleanly between the three CAS tabs', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final controller = CasController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(_buildCasViewTest(controller: controller));
      await tester.pumpAndSettle();

      // Initially on Storage Overview
      expect(find.text('CAS Storage'), findsOneWidget);
      expect(find.text('Integrity Hash'), findsOneWidget);

      // Switch to Database Explorer
      controller.setTab(CasTab.databaseExplorer);
      await tester.pumpAndSettle();

      expect(find.text('Database Explorer'), findsOneWidget);
      expect(find.byType(DatabaseExplorerTab), findsOneWidget);
      expect(find.text('Database Health Status'), findsOneWidget);
      expect(find.text('SQLite Data Browser'), findsOneWidget);
      expect(find.text('Integrity Hash'), findsNothing);

      // Switch to Backend Engine Settings
      controller.setTab(CasTab.backendSettings);
      await tester.pumpAndSettle();

      expect(find.text('Engine Settings'), findsOneWidget);
      expect(find.text('Audio Hardware'), findsOneWidget);
      expect(find.text('Database Engine'), findsOneWidget);
      expect(find.text('Ingestion Pipeline'), findsOneWidget);
      expect(find.text('Storage & Maintenance'), findsOneWidget);

      await tester.tap(find.text('Storage & Maintenance'));
      await tester.pumpAndSettle();

      expect(find.text('Storage & Cache Maintenance'), findsOneWidget);
      expect(find.text('Verify Integrity'), findsOneWidget);
      expect(find.text('Prune Orphans'), findsOneWidget);
      expect(find.text('Clear Waveform Cache'), findsOneWidget);

      // Switch back to Storage Overview
      controller.setTab(CasTab.storageOverview);
      await tester.pumpAndSettle();

      expect(find.text('CAS Storage'), findsOneWidget);
      expect(find.text('Integrity Hash'), findsOneWidget);
    });

    testWidgets(
      'CasView uses IndexedStack to preserve subtab state across tab switches',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = CasController();
        addTearDown(controller.dispose);
        final dbController = DatabaseExplorerController();
        addTearDown(dbController.dispose);

        await tester.pumpWidget(
          _buildCasViewTest(controller: controller, dbController: dbController),
        );
        await tester.pumpAndSettle();

        // 1. IndexedStack exists in widget tree
        expect(find.byType(IndexedStack), findsOneWidget);

        // 2. Switch to Database Explorer
        controller.setTab(CasTab.databaseExplorer);
        await tester.pumpAndSettle();

        expect(find.text('Database Explorer'), findsOneWidget);
        // Select 'Track' table
        dbController.selectTable('Track');
        await tester.pumpAndSettle();
        expect(dbController.selectedTable, equals('Track'));

        // 3. Switch back to Storage Overview
        controller.setTab(CasTab.storageOverview);
        await tester.pumpAndSettle();
        expect(find.text('CAS Storage'), findsOneWidget);

        // 4. Switch back to Database Explorer: selection is preserved without re-mounting
        controller.setTab(CasTab.databaseExplorer);
        await tester.pumpAndSettle();
        expect(find.text('Database Explorer'), findsOneWidget);
        expect(dbController.selectedTable, equals('Track'));
      },
    );

    testWidgets('Search input filters blob objects and shows empty state', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(_buildCasViewTest());
      await tester.pumpAndSettle();

      expect(find.text('audio/flac'), findsOneWidget);
      expect(find.text('image/jpeg'), findsOneWidget);

      // Type into search field
      final searchInput = find.byType(EditableText);
      await tester.enterText(searchInput, 'image');
      await tester.pumpAndSettle();

      expect(find.text('audio/flac'), findsNothing);
      expect(find.text('image/jpeg'), findsOneWidget);

      // Type non-matching query
      await tester.enterText(searchInput, 'xyz_not_found');
      await tester.pumpAndSettle();

      expect(find.text('No Matching CAS Objects'), findsOneWidget);

      // Clear search
      await tester.enterText(searchInput, '');
      await tester.pumpAndSettle();

      expect(find.text('audio/flac'), findsOneWidget);
      expect(find.text('image/jpeg'), findsOneWidget);
    });

    testWidgets(
      'Verify Integrity button in Engine Settings shows progress bar during verification',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final bridge = StubLyraBridge();
        await bridge.initialize();
        addTearDown(bridge.dispose);

        final completer = Completer<Map<String, dynamic>>();
        bridge.onCommand('cas.verify_all', (_) => completer.future);
        bridge.onCommand('cas.stats', (_) => _casStatsResponse());

        final controller = CasController(
          bridge: bridge,
          initialTab: CasTab.backendSettings,
        );
        addTearDown(controller.dispose);

        bool verifyAllCalled = false;
        await tester.pumpWidget(
          _buildCasViewTest(
            controller: controller,
            onVerifyAll: () => verifyAllCalled = true,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Storage & Maintenance'));
        await tester.pumpAndSettle();

        expect(find.text('Storage & Cache Maintenance'), findsOneWidget);

        // Tap Verify Integrity
        await tester.tap(find.text('Verify Integrity'));
        await tester.pump();

        // While verifying, callback has NOT been invoked yet
        expect(verifyAllCalled, isFalse);
        expect(find.text('Verifying Storage Integrity...'), findsOneWidget);

        // Finish verification
        completer.complete({
          'code': 200,
          'status': 'success',
          'data': {
            'checked': 2,
            'valid': 2,
            'missing': 0,
            'corrupted': 0,
            'untracked': 0,
            'mismatches': const <Map<String, dynamic>>[],
          },
        });
        await tester.pumpAndSettle();

        expect(verifyAllCalled, isTrue);
        expect(find.text('Verifying Storage Integrity...'), findsNothing);
      },
    );

    testWidgets(
      'Prune Orphans button in Engine Settings opens OrphanInspectionDialog and allows cancel or selective confirm',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final bridge = StubLyraBridge();
        await bridge.initialize();
        addTearDown(bridge.dispose);

        const dbOrphanHash =
            '1111111111111111111111111111111111111111111111111111111111111111';
        const untrackedHash =
            '2222222222222222222222222222222222222222222222222222222222222222';
        final orphans = <Map<String, dynamic>>[
          {
            'file_hash': dbOrphanHash,
            'source': 'db_orphan',
            'path': '/cas/objects/11/$dbOrphanHash.flac',
            'file_exists': true,
            'file_size': 2048,
            'mime_type': 'audio/flac',
            'asset_type': 'audio',
            'created_at': '2026-01-01T00:00:00Z',
            'source_data': [
              {
                'id': 'sd-001',
                'source_type': 'local_import',
                'original_path': '/music/orphan.flac',
                'created_at': '2026-01-01T00:00:00Z',
                'note': 'Unreferenced import',
              },
            ],
            'inspection': {
              'kind': 'audio',
              'format': 'FLAC',
              'duration': 180.0,
              'sample_rate': 44100,
              'channels': 2,
              'has_cover_art': false,
            },
          },
          {
            'file_hash': untrackedHash,
            'source': 'disk_untracked',
            'path': '/cas/objects/22/$untrackedHash.flac',
            'file_exists': true,
            'file_size': 1024,
            'mime_type': 'audio/flac',
            'asset_type': 'audio',
            'created_at': null,
            'source_data': const <Map<String, dynamic>>[],
            'inspection': null,
          },
        ];

        int orphanBytes() =>
            orphans.fold<int>(0, (sum, o) => sum + (o['file_size'] as int));

        bridge.onCommand(
          'cas.stats',
          (_) => _casStatsResponse(
            orphanedCount: orphans.length,
            orphanedBytes: orphanBytes(),
          ),
        );
        bridge.onCommand('cas.prune_orphans', (params) {
          final dryRun = params['dry_run'] == true;
          final filter = (params['file_hashes'] as List?)?.cast<String>();
          final selected = filter == null
              ? List<Map<String, dynamic>>.from(orphans)
              : orphans
                    .where((o) => filter.contains(o['file_hash'] as String))
                    .toList();
          final freed = selected.fold<int>(
            0,
            (sum, o) => sum + (o['file_size'] as int),
          );
          if (!dryRun) {
            final selectedHashes = selected
                .map((o) => o['file_hash'] as String)
                .toSet();
            orphans.removeWhere(
              (o) => selectedHashes.contains(o['file_hash'] as String),
            );
          }
          return {
            'code': 200,
            'status': 'success',
            'data': {
              'dry_run': dryRun,
              'deleted_count': selected.length,
              'freed_bytes': freed,
              'orphans': selected,
              'failed_files': const <Map<String, dynamic>>[],
            },
          };
        });

        final controller = CasController(
          bridge: bridge,
          initialTab: CasTab.backendSettings,
        );
        addTearDown(controller.dispose);
        await controller.loadStats();
        final initialOrphans = controller.orphanedCount;
        expect(initialOrphans, greaterThan(1));

        await tester.pumpWidget(_buildCasViewTest(controller: controller));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Storage & Maintenance'));
        await tester.pumpAndSettle();

        expect(find.text('Storage & Cache Maintenance'), findsOneWidget);
        expect(find.textContaining('Prune Orphans'), findsOneWidget);

        // Open Orphan Inspection Dialog (dry_run: true)
        await tester.tap(find.textContaining('Prune Orphans'));
        await tester.pumpAndSettle();

        expect(find.byType(LyraDialog), findsOneWidget);
        expect(find.text('Inspect Orphaned Blobs'), findsOneWidget);
        expect(find.text('DB Orphan'), findsWidgets);
        expect(find.text('Disk Untracked'), findsWidgets);

        // Click Cancel
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        expect(find.byType(LyraDialog), findsNothing);
        expect(controller.orphanedCount, equals(initialOrphans));

        // Re-open, expand first orphan to verify inspection & Source_Data, then confirm selective delete
        await tester.tap(find.textContaining('Prune Orphans'));
        await tester.pumpAndSettle();

        final firstOrphan = controller.lastInspectedOrphans.first;
        await tester.tap(
          find.byKey(Key('orphan_expand_${firstOrphan.fileHash}')).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Provenance (Source_Data)'), findsOneWidget);

        // Uncheck all but the first orphan, then confirm selective deletion
        await tester.tap(
          find.byKey(const Key('orphan_select_all_checkbox')).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(Key('orphan_checkbox_${firstOrphan.fileHash}')).first,
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('orphan_dialog_confirm_button')).first,
        );
        await tester.pumpAndSettle();

        expect(find.byType(LyraDialog), findsNothing);
        expect(controller.orphanedCount, equals(initialOrphans - 1));
      },
    );

    testWidgets(
      'Clear Waveform Cache button in Engine Settings opens LyraDialog and clears cache on confirm',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = CasController(
          initialTab: CasTab.backendSettings,
          initialWaveformCacheBytes: 40 * 1024 * 1024,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_buildCasViewTest(controller: controller));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Storage & Maintenance'));
        await tester.pumpAndSettle();

        expect(find.text('Storage & Cache Maintenance'), findsOneWidget);

        // Open Dialog
        await tester.tap(find.text('Clear Waveform Cache'));
        await tester.pumpAndSettle();

        expect(find.byType(LyraDialog), findsOneWidget);
        expect(find.text('Clear Waveform Cache'), findsWidgets);

        // Confirm Clear
        await tester.tap(find.text('Clear Cache'));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();

        expect(find.byType(LyraDialog), findsNothing);
        expect(controller.waveformCacheBytes, equals(0));
      },
    );

    testWidgets(
      'Prune Orphans dialog X close button dismisses dialog without popping host view',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = CasController(
          initialTab: CasTab.backendSettings,
          initialOrphanedCount: 3,
          initialOrphanedBytes: 12 * 1024 * 1024,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_buildCasViewTest(controller: controller));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Storage & Maintenance'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Prune Orphans (12.0 MB)'));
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
        expect(find.byType(CasView), findsOneWidget);
        expect(find.text('Storage & Cache Maintenance'), findsOneWidget);
        expect(controller.orphanedCount, equals(3));
      },
    );

    testWidgets(
      'Clear Waveform Cache dialog X close button dismisses dialog without popping host view',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = CasController(
          initialTab: CasTab.backendSettings,
          initialWaveformCacheBytes: 40 * 1024 * 1024,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_buildCasViewTest(controller: controller));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Storage & Maintenance'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Clear Waveform Cache'));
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
        expect(find.byType(CasView), findsOneWidget);
        expect(find.text('Storage & Cache Maintenance'), findsOneWidget);
        expect(controller.waveformCacheBytes, equals(40 * 1024 * 1024));
      },
    );

    testWidgets(
      'Prune Orphans dialog wraps with BlockSemantics and dismisses on Escape key',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = CasController(
          initialTab: CasTab.backendSettings,
          initialOrphanedCount: 3,
          initialOrphanedBytes: 12 * 1024 * 1024,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_buildCasViewTest(controller: controller));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Storage & Maintenance'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Prune Orphans (12.0 MB)'));
        await tester.pumpAndSettle();

        expect(find.byType(LyraDialog), findsOneWidget);
        expect(
          find.ancestor(
            of: find.byType(LyraDialog),
            matching: find.byType(BlockSemantics),
          ),
          findsOneWidget,
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        expect(find.byType(LyraDialog), findsNothing);
        expect(find.byType(CasView), findsOneWidget);
      },
    );

    testWidgets(
      'Clear Waveform Cache dialog wraps with BlockSemantics and dismisses on Escape key',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = CasController(
          initialTab: CasTab.backendSettings,
          initialWaveformCacheBytes: 40 * 1024 * 1024,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_buildCasViewTest(controller: controller));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Storage & Maintenance'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Clear Waveform Cache'));
        await tester.pumpAndSettle();

        expect(find.byType(LyraDialog), findsOneWidget);
        expect(
          find.ancestor(
            of: find.byType(LyraDialog),
            matching: find.byType(BlockSemantics),
          ),
          findsOneWidget,
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();

        expect(find.byType(LyraDialog), findsNothing);
        expect(find.byType(CasView), findsOneWidget);
      },
    );

    testWidgets('Tapping blob row triggers onInspectAsset callback', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      CasObject? inspected;
      await tester.pumpWidget(
        _buildCasViewTest(onInspectAsset: (obj) => inspected = obj),
      );
      await tester.pumpAndSettle();

      final mimeCell = find.text('audio/flac').first;
      expect(mimeCell, findsOneWidget);

      await tester.tap(mimeCell);
      await tester.pumpAndSettle();

      expect(inspected, isNotNull);
      expect(
        inspected!.hash,
        equals(
          'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
        ),
      );
    });

    testWidgets(
      'Clicking Integrity Hash copies hash to clipboard and does not inspect asset',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final List<MethodCall> clipboardCalls = <MethodCall>[];
        CasObject? inspected;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (
              MethodCall methodCall,
            ) async {
              if (methodCall.method == 'Clipboard.setData') {
                clipboardCalls.add(methodCall);
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        await tester.pumpWidget(
          _buildCasViewTest(onInspectAsset: (obj) => inspected = obj),
        );
        await tester.pumpAndSettle();

        final hashFinder = find.text(
          'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
        );
        expect(hashFinder, findsOneWidget);

        // Initially tooltip is configured with richMessage WidgetSpan
        final initialTooltip = tester.widget<Tooltip>(
          find.byType(Tooltip).first,
        );
        expect(initialTooltip.richMessage, isNotNull);
        expect(initialTooltip.richMessage, isA<WidgetSpan>());

        // Click hash text
        await tester.tap(hashFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        // Tapping hash MUST NOT trigger onInspectAsset
        expect(inspected, isNull);

        // Hash string remains visible in place
        expect(hashFinder, findsOneWidget);

        // Tooltip updates to 'Copied' with green checkmark icon
        expect(find.text('Copied'), findsOneWidget);
        expect(find.byIcon(LucideIcons.check), findsOneWidget);

        expect(
          clipboardCalls.any(
            (call) =>
                call.arguments['text'] ==
                'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
          ),
          isTrue,
        );

        // After timer reverts back to 'Click to copy hash'
        await tester.pump(const Duration(milliseconds: 1600));
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text('Click to copy hash'), findsOneWidget);
        expect(hashFinder, findsOneWidget);

        // Test stale-state reset immediately on mouse exit
        await tester.tap(hashFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text('Copied'), findsOneWidget);

        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await gesture.addPointer(location: tester.getCenter(hashFinder));
        await tester.pump();
        await gesture.moveTo(Offset.zero);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        // When mouse exits, stale Copied state is reset immediately
        expect(find.text('Copied'), findsNothing);
        expect(find.text('Click to copy hash'), findsOneWidget);
        await gesture.removePointer();
      },
    );

    testWidgets(
      'Adversarial check: Anti-clutter no-emoji policy & encapsulated immutability',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(_buildCasViewTest());
        await tester.pumpAndSettle();

        // 1. Strictly NO "Reveal in File Manager"
        expect(find.textContaining('Reveal in File Manager'), findsNothing);
        expect(find.textContaining('Show in Folder'), findsNothing);

        // 2. Strictly NO emojis across any Text widget in CasView
        final textWidgets = tester.widgetList<Text>(find.byType(Text));
        final emojiRegex = RegExp(
          r'[\u{1F300}-\u{1F64F}\u{1F680}-\u{1F6FF}\u{2600}-\u{26FF}\u{2700}-\u{27BF}\u{1F900}-\u{1F9FF}\u{1F1E0}-\u{1F1FF}]',
          unicode: true,
        );

        for (final textWidget in textWidgets) {
          final data = textWidget.data;
          if (data != null) {
            expect(
              emojiRegex.hasMatch(data),
              isFalse,
              reason: 'Found decorative emoji in UI text: "$data"',
            );
          }
        }
      },
    );

    testWidgets(
      'Renders unverified badge and warning when obj.verified is false',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final objects = [
          CasObject(
            hash:
                'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
            sizeBytes: 1024,
            mimeType: 'audio/wav',
            createdAt: DateTime.parse('2026-01-01T00:00:00Z'),
            verified: false,
          ),
        ];

        await tester.pumpWidget(_buildCasViewTest(casObjects: objects));
        await tester.pumpAndSettle();

        expect(find.text('Unverified'), findsOneWidget);
        expect(find.text('Verified'), findsNothing);
      },
    );

    testWidgets(
      'Engine Settings Verify Integrity button is disabled during verification and calls callback upon completion',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final bridge = StubLyraBridge();
        await bridge.initialize();
        addTearDown(bridge.dispose);

        final completer = Completer<Map<String, dynamic>>();
        bridge.onCommand('cas.verify_all', (_) => completer.future);
        bridge.onCommand('cas.stats', (_) => _casStatsResponse());

        final controller = CasController(
          bridge: bridge,
          initialTab: CasTab.backendSettings,
        );
        addTearDown(controller.dispose);

        bool verifyAllCalled = false;
        await tester.pumpWidget(
          _buildCasViewTest(
            controller: controller,
            onVerifyAll: () => verifyAllCalled = true,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Storage & Maintenance'));
        await tester.pumpAndSettle();

        final button = find.widgetWithText(LyraButton, 'Verify Integrity');
        expect(button, findsOneWidget);

        await tester.tap(button);
        await tester.pump();

        expect(verifyAllCalled, isFalse);
        expect(find.text('Verifying Storage Integrity...'), findsOneWidget);

        completer.complete({
          'code': 200,
          'status': 'success',
          'data': {
            'checked': 2,
            'valid': 2,
            'missing': 0,
            'corrupted': 0,
            'untracked': 0,
            'mismatches': const <Map<String, dynamic>>[],
          },
        });
        await tester.pumpAndSettle();

        expect(verifyAllCalled, isTrue);
      },
    );

    testWidgets(
      'CasStorageTab displays DB/Disk mismatch warning icon and tooltip when hasDiskMismatch is true',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = CasController(
          initialStats: const CasStats(
            totalObjects: 10,
            totalBytes: 50 * 1024 * 1024,
            audioBytes: 40 * 1024 * 1024,
            imageBytes: 5 * 1024 * 1024,
            textBytes: 2 * 1024 * 1024,
            otherBytes: 3 * 1024 * 1024,
            diskObjects: 12,
            diskBytes: 58 * 1024 * 1024,
            hasDiskMismatch: true,
            waveformCacheBytes: 4 * 1024 * 1024,
            databaseBytes: 8 * 1024 * 1024,
            orphanedCount: 2,
            orphanedBytes: 8 * 1024 * 1024,
          ),
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_buildCasViewTest(controller: controller));
        await tester.pumpAndSettle();

        expect(find.text('Text '), findsOneWidget);
        expect(find.text('Other '), findsOneWidget);
        expect(
          find.byKey(const Key('cas_disk_mismatch_warning')),
          findsOneWidget,
        );

        final tooltip = tester.widget<Tooltip>(
          find.byKey(const Key('cas_disk_mismatch_tooltip')),
        );
        expect(tooltip.message, contains('DB: 10 objects (50.0 MB)'));
        expect(tooltip.message, contains('Disk: 12 objects (58.0 MB)'));
        expect(tooltip.message, contains('Verify Integrity'));
        expect(tooltip.message, contains('Prune Orphans'));
      },
    );

    testWidgets(
      'OrphanInspectionDialog keeps dialog open and displays error when selective prune fails',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final bridge = StubLyraBridge();
        await bridge.initialize();
        addTearDown(bridge.dispose);

        const orphanHash =
            '3333333333333333333333333333333333333333333333333333333333333333';
        bridge.onCommand(
          'cas.stats',
          (_) => _casStatsResponse(orphanedCount: 1, orphanedBytes: 2048),
        );
        bridge.onCommand('cas.prune_orphans', (_) {
          return {
            'code': 200,
            'status': 'success',
            'data': {
              'dry_run': true,
              'deleted_count': 1,
              'freed_bytes': 2048,
              'orphans': const [
                {
                  'file_hash': orphanHash,
                  'source': 'db_orphan',
                  'path': '/cas/objects/33/$orphanHash.flac',
                  'file_exists': true,
                  'file_size': 2048,
                  'mime_type': 'audio/flac',
                  'asset_type': 'audio',
                },
              ],
              'failed_files': const <Map<String, dynamic>>[],
            },
          };
        });

        final controller = CasController(
          bridge: bridge,
          initialTab: CasTab.backendSettings,
        );
        addTearDown(controller.dispose);
        await controller.loadStats();

        bool onPrunedCalled = false;
        await tester.pumpWidget(
          _buildCasViewTest(controller: controller, onVerifyAll: () {}),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Storage & Maintenance'));
        await tester.pumpAndSettle();

        await tester.tap(find.textContaining('Prune Orphans'));
        await tester.pumpAndSettle();
        expect(find.text('Inspect Orphaned Blobs'), findsOneWidget);

        // Make actual prune fail after dry-run succeeded
        bridge.onCommand('cas.prune_orphans', (_) {
          return {
            'code': 500,
            'status': 'error',
            'error': {'type': 'IoError', 'message': 'Permission denied'},
          };
        });

        await tester.tap(
          find.byKey(const Key('orphan_dialog_confirm_button')).first,
        );
        await tester.pumpAndSettle();

        // Dialog must remain open and show the error message
        expect(onPrunedCalled, isFalse);
        expect(find.text('Inspect Orphaned Blobs'), findsOneWidget);
        expect(find.textContaining('Permission denied'), findsOneWidget);
      },
    );

    testWidgets(
      'Synchronizes search text when controller searchQuery is updated externally',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = CasController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(_buildCasViewTest(controller: controller));
        await tester.pumpAndSettle();

        controller.setSearchQuery('external_query');
        await tester.pumpAndSettle();

        final editableText = tester.widget<EditableText>(
          find.byType(EditableText),
        );
        expect(editableText.controller.text, equals('external_query'));
      },
    );

    testWidgets(
      'Right-clicking table header opens column picker context menu',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(_buildCasViewTest());
        await tester.pumpAndSettle();

        expect(find.text('File Size'), findsOneWidget);

        // Right-click on header
        final headerFinder = find.text('Integrity Hash');
        await tester.tap(headerFinder, buttons: kSecondaryMouseButton);
        await tester.pumpAndSettle();

        expect(find.byType(ShadContextMenuRegion), findsWidgets);
      },
    );

    testWidgets(
      'OrphanInspectionDialog stays open and displays failed_files banner on partial prune failure',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const okHash =
            'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
        const failHash =
            'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
        final bridge = StubLyraBridge();
        await bridge.initialize();
        addTearDown(bridge.dispose);

        bridge.onCommand('cas.stats', (_) => _casStatsResponse());
        bridge.onCommand('cas.prune_orphans', (_) {
          return {
            'code': 200,
            'data': {
              'dry_run': false,
              'deleted_count': 1,
              'freed_bytes': 1024,
              'orphans': const [
                {'file_hash': okHash, 'source': 'db_orphan', 'file_size': 1024},
              ],
              'failed_files': const [
                {
                  'file_hash': failHash,
                  'source': 'db_orphan',
                  'path': '/cas/objects/bb/$failHash.flac',
                  'stage': 'remove',
                  'reason': 'Permission denied',
                },
              ],
            },
          };
        });

        final controller = CasController(bridge: bridge, autoLoad: false);
        addTearDown(controller.dispose);
        var closed = false;
        var prunedCalls = 0;

        await tester.pumpWidget(
          ShadApp(
            home: ShadTheme(
              data: ShadThemeData(
                brightness: Brightness.dark,
                colorScheme: const ShadZincColorScheme.dark(),
              ),
              child: LyraDesignSystemScope(
                factory: const ShadcnFactory(),
                tokens: LyraThemeTokens.dark(),
                themeModeNotifier: ValueNotifier(ThemeMode.dark),
                child: Scaffold(
                  body: OrphanInspectionDialog(
                    controller: controller,
                    initialOrphans: const [
                      CasOrphanItem(
                        fileHash: okHash,
                        source: 'db_orphan',
                        fileSize: 1024,
                        mimeType: 'audio/flac',
                        assetType: 'audio',
                      ),
                      CasOrphanItem(
                        fileHash: failHash,
                        source: 'db_orphan',
                        fileSize: 2048,
                        mimeType: 'audio/flac',
                        assetType: 'audio',
                      ),
                    ],
                    onPruned: (_) async => prunedCalls++,
                    onClose: () => closed = true,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('orphan_prune_failed_files_banner')),
          findsNothing,
        );

        await tester.tap(
          find.byKey(const Key('orphan_dialog_confirm_button')).first,
        );
        await tester.pumpAndSettle();

        expect(closed, isFalse);
        expect(prunedCalls, equals(1));
        expect(
          find.byKey(const Key('orphan_prune_failed_files_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('Permission denied'), findsOneWidget);
        expect(find.textContaining('remove'), findsOneWidget);
        expect(find.text('Delete (1)'), findsOneWidget);
      },
    );

    testWidgets(
      'OrphanInspectionDialog skips onPruned when deleted_count is 0 and switches Cancel to Close when no rows remain',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const selectedHash =
            'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc';
        const stagingHash =
            'dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd';
        final bridge = StubLyraBridge();
        await bridge.initialize();
        addTearDown(bridge.dispose);

        bridge.onCommand('cas.stats', (_) => _casStatsResponse());
        bridge.onCommand('cas.prune_orphans', (_) {
          return {
            'code': 200,
            'data': {
              'dry_run': false,
              'deleted_count': 0,
              'freed_bytes': 0,
              'orphans': const [],
              'failed_files': const [
                {
                  'file_hash': stagingHash,
                  'source': 'disk_untracked',
                  'path': '/cas/tmp/$stagingHash.tmp',
                  'stage': 'cleanup_staging',
                  'reason': 'Read-only file system',
                },
              ],
            },
          };
        });

        final controller = CasController(bridge: bridge, autoLoad: false);
        addTearDown(controller.dispose);
        var closed = false;
        var prunedCalls = 0;

        await tester.pumpWidget(
          ShadApp(
            home: ShadTheme(
              data: ShadThemeData(
                brightness: Brightness.dark,
                colorScheme: const ShadZincColorScheme.dark(),
              ),
              child: LyraDesignSystemScope(
                factory: const ShadcnFactory(),
                tokens: LyraThemeTokens.dark(),
                themeModeNotifier: ValueNotifier(ThemeMode.dark),
                child: Scaffold(
                  body: OrphanInspectionDialog(
                    controller: controller,
                    initialOrphans: const [
                      CasOrphanItem(
                        fileHash: selectedHash,
                        source: 'db_orphan',
                        fileSize: 512,
                        mimeType: 'audio/flac',
                        assetType: 'audio',
                      ),
                    ],
                    onPruned: (_) async => prunedCalls++,
                    onClose: () => closed = true,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('orphan_dialog_confirm_button')).first,
        );
        await tester.pumpAndSettle();

        expect(closed, isFalse);
        expect(prunedCalls, equals(0));
        expect(
          find.byKey(const Key('orphan_prune_failed_files_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('Read-only file system'), findsOneWidget);
        expect(find.text('Close'), findsOneWidget);
      },
    );

    testWidgets(
      'OrphanInspectionDialog shows failed_files with mixed-case hash even when trailing cas.stats fails',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const okUpper =
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
        const failUpper =
            'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB';
        final bridge = StubLyraBridge();
        await bridge.initialize();
        addTearDown(bridge.dispose);

        bridge.onCommand('cas.prune_orphans', (_) {
          return {
            'code': 200,
            'data': {
              'dry_run': false,
              'deleted_count': 1,
              'freed_bytes': 1024,
              'orphans': const [
                {
                  'file_hash': okUpper,
                  'source': 'db_orphan',
                  'file_size': 1024,
                },
              ],
              'failed_files': [
                {
                  'file_hash': failUpper.toLowerCase(),
                  'source': 'db_orphan',
                  'stage': 'remove',
                  'reason': 'Permission denied',
                },
              ],
            },
          };
        });
        bridge.onCommand('cas.stats', (_) {
          return {
            'code': 500,
            'status': 'error',
            'error': {'type': 'InternalError', 'message': 'stats failed'},
          };
        });

        final controller = CasController(bridge: bridge, autoLoad: false);
        addTearDown(controller.dispose);
        var closed = false;
        var prunedCalls = 0;

        await tester.pumpWidget(
          ShadApp(
            home: ShadTheme(
              data: ShadThemeData(
                brightness: Brightness.dark,
                colorScheme: const ShadZincColorScheme.dark(),
              ),
              child: LyraDesignSystemScope(
                factory: const ShadcnFactory(),
                tokens: LyraThemeTokens.dark(),
                themeModeNotifier: ValueNotifier(ThemeMode.dark),
                child: Scaffold(
                  body: OrphanInspectionDialog(
                    controller: controller,
                    initialOrphans: const [
                      CasOrphanItem(
                        fileHash: okUpper,
                        source: 'db_orphan',
                        fileSize: 1024,
                        mimeType: 'audio/flac',
                        assetType: 'audio',
                      ),
                      CasOrphanItem(
                        fileHash: failUpper,
                        source: 'db_orphan',
                        fileSize: 2048,
                        mimeType: 'audio/flac',
                        assetType: 'audio',
                      ),
                    ],
                    onPruned: (_) async => prunedCalls++,
                    onClose: () => closed = true,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('orphan_dialog_confirm_button')).first,
        );
        await tester.pumpAndSettle();

        expect(closed, isFalse);
        expect(prunedCalls, equals(1));
        expect(
          find.byKey(const Key('orphan_prune_failed_files_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('Permission denied'), findsOneWidget);
        expect(find.text('Delete (1)'), findsOneWidget);
      },
    );

    testWidgets(
      'OrphanInspectionDialog triggers onPruned when deleted_count is 0 for post-commit db_orphan remove failure',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const failHash =
            'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee';
        final bridge = StubLyraBridge();
        await bridge.initialize();
        addTearDown(bridge.dispose);

        bridge.onCommand('cas.stats', (_) => _casStatsResponse());
        bridge.onCommand('cas.prune_orphans', (_) {
          return {
            'code': 200,
            'data': {
              'dry_run': false,
              'deleted_count': 0,
              'freed_bytes': 0,
              'orphans': const [],
              'failed_files': const [
                {
                  'file_hash': failHash,
                  'source': 'db_orphan',
                  'stage': 'remove',
                  'reason': 'Text file busy',
                },
              ],
            },
          };
        });

        final controller = CasController(bridge: bridge, autoLoad: false);
        addTearDown(controller.dispose);
        var closed = false;
        var prunedCalls = 0;

        await tester.pumpWidget(
          ShadApp(
            home: ShadTheme(
              data: ShadThemeData(
                brightness: Brightness.dark,
                colorScheme: const ShadZincColorScheme.dark(),
              ),
              child: LyraDesignSystemScope(
                factory: const ShadcnFactory(),
                tokens: LyraThemeTokens.dark(),
                themeModeNotifier: ValueNotifier(ThemeMode.dark),
                child: Scaffold(
                  body: OrphanInspectionDialog(
                    controller: controller,
                    initialOrphans: const [
                      CasOrphanItem(
                        fileHash: failHash,
                        source: 'db_orphan',
                        fileSize: 512,
                        mimeType: 'audio/flac',
                        assetType: 'audio',
                      ),
                    ],
                    onPruned: (_) async => prunedCalls++,
                    onClose: () => closed = true,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('orphan_dialog_confirm_button')).first,
        );
        await tester.pumpAndSettle();

        expect(closed, isFalse);
        expect(prunedCalls, equals(1));
        expect(find.textContaining('Text file busy'), findsOneWidget);
        expect(find.text('Delete (1)'), findsOneWidget);
      },
    );
  });
}
