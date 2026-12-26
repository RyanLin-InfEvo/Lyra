// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import '../../helpers/native_test_bridge.dart';
import '../../helpers/stub_lyra_bridge.dart';
import 'package:ui/features/cas_pool/controllers/cas_controller.dart';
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

void main() {
  group('CasController Unit Tests', () {
    late List<CasObject> testObjects;

    setUp(() {
      testObjects = [
        CasObject(
          hash:
              'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
          sizeBytes: 10 * 1024 * 1024, // 10 MB
          mimeType: 'audio/flac',
          createdAt: DateTime.parse('2026-01-01T00:00:00Z'),
          assetType: 'audio',
        ),
        CasObject(
          hash:
              'ca978112ca1bbdcafac231b39a23dc4da786eff8147c4e72b9807785afee48bb',
          sizeBytes: 2 * 1024 * 1024, // 2 MB
          mimeType: 'image/jpeg',
          createdAt: DateTime.parse('2026-01-02T00:00:00Z'),
          assetType: 'cover',
        ),
        CasObject(
          hash:
              '4e07408562bedb8b60ce05c1decfe3ad16b72230967de01f640b7e4729b49fce',
          sizeBytes: 500 * 1024, // 500 KB
          mimeType: 'audio/mp3',
          createdAt: DateTime.parse('2026-01-03T00:00:00Z'),
          assetType: 'audio',
        ),
      ];
    });

    test(
      'Initializes with default values and calculates metrics correctly',
      () {
        final controller = CasController(initialObjects: testObjects);
        addTearDown(controller.dispose);

        expect(controller.activeTab, equals(CasTab.storageOverview));
        expect(controller.totalBlobs, equals(3));
        expect(
          controller.totalBytes,
          equals(10 * 1024 * 1024 + 2 * 1024 * 1024 + 500 * 1024),
        );
        expect(controller.audioBytes, equals(10 * 1024 * 1024 + 500 * 1024));
        expect(controller.coverBytes, equals(2 * 1024 * 1024));
        expect(controller.formattedCoverBytes, equals('2.0 MB'));
        expect(controller.formattedImageBytes, equals('2.0 MB'));
        expect(controller.immutabilityStatus, equals('Verified'));
        expect(controller.searchQuery, isEmpty);
        expect(controller.filteredCasObjects.length, equals(3));
        expect(controller.isVerifying, isFalse);
        expect(controller.verificationProgress, equals(0.0));
        expect(controller.isPruning, isFalse);
        expect(controller.isClearingWaveforms, isFalse);
      },
    );

    test('Switching tabs updates activeTab and notifies listeners', () {
      final controller = CasController();
      addTearDown(controller.dispose);

      int notificationCount = 0;
      controller.addListener(() => notificationCount++);

      controller.setTab(CasTab.databaseExplorer);
      expect(controller.activeTab, equals(CasTab.databaseExplorer));
      expect(notificationCount, equals(1));

      // Re-selecting current tab should not notify
      controller.setTab(CasTab.databaseExplorer);
      expect(notificationCount, equals(1));

      controller.setTab(CasTab.backendSettings);
      expect(controller.activeTab, equals(CasTab.backendSettings));
      expect(notificationCount, equals(2));
    });

    test(
      'Search query filters CAS objects by hash substring (case-insensitive)',
      () {
        final controller = CasController(initialObjects: testObjects);
        addTearDown(controller.dispose);

        // Search by partial hash
        controller.setSearchQuery('e3b0c4');
        expect(controller.filteredCasObjects.length, equals(1));
        expect(controller.filteredCasObjects.first.hash, startsWith('e3b0c4'));

        // Case-insensitive uppercase search
        controller.setSearchQuery('E3B0C4');
        expect(controller.filteredCasObjects.length, equals(1));

        // Empty query restores full list
        controller.setSearchQuery('');
        expect(controller.filteredCasObjects.length, equals(3));
      },
    );

    test('Search query filters CAS objects by MIME type', () {
      final controller = CasController(initialObjects: testObjects);
      addTearDown(controller.dispose);

      controller.setSearchQuery('image');
      expect(controller.filteredCasObjects.length, equals(1));
      expect(
        controller.filteredCasObjects.first.mimeType,
        equals('image/jpeg'),
      );

      controller.setSearchQuery('audio');
      expect(controller.filteredCasObjects.length, equals(2));

      controller.setSearchQuery('non-existent');
      expect(controller.filteredCasObjects, isEmpty);
    });

    test(
      'verifyIntegrity completes and updates verificationProgress to 1.0',
      () async {
        final controller = CasController(initialObjects: testObjects);
        addTearDown(controller.dispose);

        await controller.verifyIntegrity();

        expect(controller.isVerifying, isFalse);
        expect(controller.verificationProgress, equals(1.0));
      },
    );

    test(
      'Orphan pruning handles dryRun and actual cleanup correctly',
      () async {
        final controller = CasController(
          initialObjects: testObjects,
          initialOrphanedCount: 5,
          initialOrphanedBytes: 15 * 1024 * 1024,
        );
        addTearDown(controller.dispose);

        // Dry run should report metrics without mutating state
        final dryRunResult = await controller.pruneOrphans(dryRun: true);
        expect(dryRunResult['orphanedCount'], equals(5));
        expect(dryRunResult['orphanedBytes'], equals(15 * 1024 * 1024));
        expect(controller.orphanedCount, equals(5));
        expect(controller.orphanedBytes, equals(15 * 1024 * 1024));

        // Actual pruning resets count and bytes to 0
        final actualResult = await controller.pruneOrphans(dryRun: false);
        expect(actualResult['orphanedCount'], equals(5));
        expect(actualResult['orphanedBytes'], equals(15 * 1024 * 1024));
        expect(controller.orphanedCount, equals(0));
        expect(controller.orphanedBytes, equals(0));
        expect(controller.isPruning, isFalse);
      },
    );

    test('clearWaveforms resets waveform cache bytes to 0', () async {
      final controller = CasController(
        initialObjects: testObjects,
        initialWaveformCacheBytes: 50 * 1024 * 1024,
      );
      addTearDown(controller.dispose);

      expect(controller.waveformCacheBytes, equals(50 * 1024 * 1024));

      await controller.clearWaveforms();

      expect(controller.waveformCacheBytes, equals(0));
      expect(controller.formattedWaveformCacheBytes, equals('0 B'));
      expect(controller.isClearingWaveforms, isFalse);
    });

    test('Byte formatting utility handles various sizes properly', () {
      expect(CasController.formatBytes(512), equals('512 B'));
      expect(CasController.formatBytes(2048), equals('2.0 KB'));
      expect(CasController.formatBytes(15 * 1024 * 1024), equals('15.0 MB'));
      expect(
        CasController.formatBytes(2 * 1024 * 1024 * 1024),
        equals('2.00 GB'),
      );
    });

    test('Disposed controller guards against further notifications', () {
      final controller = CasController();
      controller.dispose();
      expect(controller.isDisposed, isTrue);

      // Should not throw
      controller.setTab(CasTab.databaseExplorer);
      controller.setSearchQuery('test');
    });

    test('pruneOrphans guards against concurrent invocations', () async {
      final bridge = StubLyraBridge();
      await bridge.initialize();
      addTearDown(bridge.dispose);

      final completer = Completer<Map<String, dynamic>>();
      bridge.onCommand('cas.prune_orphans', (_) => completer.future);
      bridge.onCommand(
        'cas.stats',
        (_) => _casStatsResponse(orphanedCount: 0, orphanedBytes: 0),
      );

      final controller = CasController(
        bridge: bridge,
        initialObjects: testObjects,
        initialOrphanedCount: 5,
        initialOrphanedBytes: 15 * 1024 * 1024,
      );
      addTearDown(controller.dispose);

      // Launch two concurrent pruneOrphans calls
      final future1 = controller.pruneOrphans();
      expect(controller.isPruning, isTrue);

      final future2 = controller.pruneOrphans();

      // Second invocation should immediately return 0 without doing duplicate work
      final result2 = await future2;
      expect(result2['orphanedCount'], equals(0));
      expect(result2['orphanedBytes'], equals(0));

      completer.complete({
        'code': 200,
        'status': 'success',
        'data': {
          'dry_run': false,
          'deleted_count': 5,
          'freed_bytes': 15 * 1024 * 1024,
          'orphans': const <Map<String, dynamic>>[],
        },
      });

      final result1 = await future1;
      expect(result1['orphanedCount'], equals(5));
      expect(result1['orphanedBytes'], equals(15 * 1024 * 1024));
      expect(controller.isPruning, isFalse);
    });

    test('immutabilityStatus reflects empty and unverified states', () {
      final emptyController = CasController();
      addTearDown(emptyController.dispose);
      expect(emptyController.immutabilityStatus, equals('No Blobs'));

      final unverifiedObject = CasObject(
        hash:
            'b1c2d3e4f5a6b7c8d9e0f1a2b3c4d5e6f7a8b9c0d1e2f3a4b5c6d7e8f9a0b1c2',
        sizeBytes: 1024,
        mimeType: 'audio/wav',
        createdAt: DateTime.parse('2026-01-01T00:00:00Z'),
        assetType: 'audio',
        verified: false,
      );

      final unverifiedController = CasController(
        initialObjects: [testObjects.first, unverifiedObject],
      );
      addTearDown(unverifiedController.dispose);
      expect(
        unverifiedController.immutabilityStatus,
        equals('Integrity Warning'),
      );

      final verifiedController = CasController(initialObjects: testObjects);
      addTearDown(verifiedController.dispose);
      expect(verifiedController.immutabilityStatus, equals('Verified'));
    });

    test('databaseBytes and totalPoolBytes calculate and format correctly', () {
      final controller = CasController(
        initialObjects: testObjects,
        initialDatabaseBytes: 40 * 1024 * 1024,
        initialWaveformCacheBytes: 20 * 1024 * 1024,
      );
      addTearDown(controller.dispose);

      expect(controller.databaseBytes, equals(40 * 1024 * 1024));
      expect(controller.formattedDatabaseBytes, equals('40.0 MB'));
      expect(
        controller.totalPoolBytes,
        equals(controller.totalBytes + 20 * 1024 * 1024 + 40 * 1024 * 1024),
      );
      expect(controller.formattedTotalPoolBytes, isNotEmpty);

      controller.setDatabaseBytes(10 * 1024 * 1024);
      expect(controller.databaseBytes, equals(10 * 1024 * 1024));
      expect(controller.formattedDatabaseBytes, equals('10.0 MB'));
    });
  });

  group('CasController LyraBridge Integration Tests', () {
    late StubLyraBridge bridge;

    setUp(() async {
      bridge = StubLyraBridge();
      await bridge.initialize();
    });

    tearDown(() async {
      await bridge.dispose();
    });

    test(
      'loadStats hydrates 6 capacity categories and hasDiskMismatch',
      () async {
        bridge.onCommand(
          'cas.stats',
          (_) => _casStatsResponse(
            totalObjects: 8,
            totalBytes: 50000,
            audioBytes: 30000,
            imageBytes: 10000,
            textBytes: 6000,
            otherBytes: 4000,
            diskObjects: 10,
            diskBytes: 58000,
            hasDiskMismatch: true,
            waveformCacheBytes: 142 * 1024 * 1024,
            databaseBytes: 40 * 1024 * 1024,
            orphanedCount: 3,
            orphanedBytes: 12000,
          ),
        );

        final controller = CasController(bridge: bridge);
        addTearDown(controller.dispose);

        final stats = await controller.loadStats();
        expect(stats, isNotNull);
        expect(controller.totalObjects, equals(8));
        expect(controller.audioBytes, equals(30000));
        expect(controller.imageBytes, equals(10000));
        expect(controller.textBytes, equals(6000));
        expect(controller.otherBytes, equals(4000));
        expect(controller.waveformCacheBytes, equals(142 * 1024 * 1024));
        expect(controller.databaseBytes, equals(40 * 1024 * 1024));
        expect(controller.hasDiskMismatch, isTrue);
        expect(controller.diskObjects, greaterThan(controller.totalObjects));
        expect(controller.orphanedCount, equals(3));
      },
    );

    test(
      'verifyIntegrity executes cas.verify_all and populates lastVerifyResult',
      () async {
        const untrackedHash =
            '9999999999999999999999999999999999999999999999999999999999999999';
        bridge.onCommand(
          'cas.verify_all',
          (_) => {
            'code': 200,
            'status': 'success',
            'data': {
              'checked': 4,
              'valid': 3,
              'missing': 0,
              'corrupted': 0,
              'untracked': 1,
              'mismatches': const [
                {
                  'file_hash': untrackedHash,
                  'reason': 'untracked',
                  'expected_hash': null,
                  'actual_hash': untrackedHash,
                  'path': '/cas/objects/99/$untrackedHash.flac',
                },
              ],
            },
          },
        );
        bridge.onCommand('cas.stats', (_) => _casStatsResponse());

        final controller = CasController(bridge: bridge);
        addTearDown(controller.dispose);

        final result = await controller.verifyIntegrity();
        expect(result, isNotNull);
        expect(result!.checked, greaterThan(0));
        expect(result.valid, greaterThan(0));
        expect(result.untracked, greaterThan(0));
        expect(controller.verificationProgress, equals(1.0));
        expect(controller.isVerifying, isFalse);
        expect(bridge.callsFor('cas.verify_all'), hasLength(1));
      },
    );

    test(
      'inspectOrphans dry-run and selective pruneOrphans update cas.stats',
      () async {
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
            'file_size': 1024,
            'mime_type': 'audio/flac',
            'asset_type': 'audio',
          },
          {
            'file_hash': untrackedHash,
            'source': 'disk_untracked',
            'path': '/cas/objects/22/$untrackedHash.flac',
            'file_exists': true,
            'file_size': 2048,
            'mime_type': 'audio/flac',
            'asset_type': 'audio',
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

        final controller = CasController(bridge: bridge);
        addTearDown(controller.dispose);

        await controller.loadStats();
        final initialOrphans = controller.orphanedCount;
        expect(initialOrphans, greaterThan(1));

        final dryRun = await controller.inspectOrphans();
        expect(dryRun.dryRun, isTrue);
        expect(dryRun.orphans.length, equals(initialOrphans));
        expect(dryRun.orphans.any((o) => o.isDbOrphan), isTrue);
        expect(dryRun.orphans.any((o) => o.isDiskUntracked), isTrue);

        // Selectively prune just the first orphan
        final target = dryRun.orphans.first;
        final pruneResult = await controller.pruneOrphans(
          dryRun: false,
          fileHashes: [target.fileHash],
        );
        expect(pruneResult['deleted_count'], equals(1));
        expect(controller.orphanedCount, equals(initialOrphans - 1));
      },
    );

    test(
      'clearWaveforms invokes cas.clear_waveforms and refreshes stats',
      () async {
        var waveformBytes = 142 * 1024 * 1024;
        bridge.onCommand(
          'cas.stats',
          (_) => _casStatsResponse(waveformCacheBytes: waveformBytes),
        );
        bridge.onCommand('cas.clear_waveforms', (_) {
          final freed = waveformBytes;
          waveformBytes = 0;
          return {
            'code': 200,
            'status': 'success',
            'data': {'cleared_files': 5, 'freed_bytes': freed},
          };
        });

        final controller = CasController(bridge: bridge);
        addTearDown(controller.dispose);

        await controller.loadStats();
        expect(controller.waveformCacheBytes, greaterThan(0));

        await controller.clearWaveforms();
        expect(controller.waveformCacheBytes, equals(0));
        expect(controller.isClearingWaveforms, isFalse);
        expect(bridge.callsFor('cas.clear_waveforms'), hasLength(1));
      },
    );

    if (NativeTestBridge.isAvailable) {
      test(
        'Native ListAssets computes dynamic cross-table reference_count',
        () async {
          final native = await NativeTestBridge.create();
          addTearDown(native.dispose);

          final referencedHash = '1' * 64;
          final pcmHash = '2' * 64;
          final orphanHash = '3' * 64;

          final refRes = await native.executeCommand('CreateAsset', {
            'file_hash': referencedHash,
            'pcm_hash': pcmHash,
            'mime_type': 'audio/flac',
            'asset_type': 'audio',
            'file_size': 2048,
          });
          expect(refRes['code'], equals(201));

          final orphanRes = await native.executeCommand('CreateAsset', {
            'file_hash': orphanHash,
            'mime_type': 'audio/flac',
            'asset_type': 'audio',
            'file_size': 1024,
          });
          expect(orphanRes['code'], equals(201));

          final resp = await native.executeCommand('ListAssets', {
            'offset': 0,
            'limit': 100,
          });
          final items = (resp['data']['items'] as List)
              .cast<Map<String, dynamic>>();
          expect(items, hasLength(2));

          final casObjects = items.map(CasObject.fromJson).toList();
          // Referenced asset linked via Audio_Asset has reference_count >= 1
          final refObj = casObjects.singleWhere(
            (o) => o.hash == referencedHash,
          );
          expect(refObj.references, greaterThanOrEqualTo(1));
          // Standalone DB orphan asset has reference_count == 0
          final orphanObj = casObjects.singleWhere((o) => o.hash == orphanHash);
          expect(orphanObj.references, equals(0));
        },
      );
    }

    test(
      'CasObject.fromJson falls back to 1 when reference_count is explicitly null',
      () {
        final obj = CasObject.fromJson({
          'file_hash':
              'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
          'file_size': 1024,
          'mime_type': 'audio/flac',
          'asset_type': 'audio',
          'created_at': '2026-01-01T00:00:00Z',
          'reference_count': null,
        });
        expect(obj.references, equals(1));
      },
    );

    test(
      'pruneOrphans preserves lastErrorMessage across post-op loadStats refresh',
      () async {
        bridge.onCommand('cas.prune_orphans', (_) {
          return {
            'code': 500,
            'status': 'error',
            'error': {'type': 'InternalError', 'message': 'Disk I/O failure'},
          };
        });
        bridge.onCommand('cas.stats', (_) => _casStatsResponse());

        final controller = CasController(bridge: bridge);
        addTearDown(controller.dispose);

        await controller.pruneOrphans(dryRun: false, fileHashes: const ['abc']);
        expect(controller.lastErrorMessage, contains('Disk I/O failure'));
      },
    );

    test('CasPruneResult.fromJson parses failed_files entries accurately', () {
      final result = CasPruneResult.fromJson({
        'dry_run': false,
        'deleted_count': 1,
        'freed_bytes': 2048,
        'orphans': const [],
        'failed_files': const [
          {
            'file_hash':
                'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
            'source': 'disk_untracked',
            'path': '/cas/objects/aa/aaa.flac',
            'stage': 'remove',
            'reason': 'Permission denied',
          },
        ],
      });
      expect(result.hasFailures, isTrue);
      expect(result.failedFiles, hasLength(1));
      expect(result.failedFiles.first.source, equals('disk_untracked'));
      expect(result.failedFiles.first.stage, equals('remove'));
      expect(result.failedFiles.first.reason, equals('Permission denied'));
      expect(result.failedFiles.first.path, equals('/cas/objects/aa/aaa.flac'));
    });

    test(
      'pruneOrphans surfaces failed_files, preserves failed hashes, and inspectOrphans clears stale failures',
      () async {
        const okHash =
            '1111111111111111111111111111111111111111111111111111111111111111';
        const failHash =
            '2222222222222222222222222222222222222222222222222222222222222222';

        bridge.onCommand('cas.stats', (_) => _casStatsResponse());
        bridge.onCommand('cas.prune_orphans', (params) {
          if (params['dry_run'] == true) {
            return {
              'code': 200,
              'data': {
                'dry_run': true,
                'deleted_count': 2,
                'freed_bytes': 3000,
                'orphans': [
                  {
                    'file_hash': okHash,
                    'source': 'db_orphan',
                    'file_size': 1000,
                    'mime_type': 'audio/flac',
                    'asset_type': 'audio',
                  },
                  {
                    'file_hash': failHash,
                    'source': 'db_orphan',
                    'file_size': 2000,
                    'mime_type': 'audio/flac',
                    'asset_type': 'audio',
                  },
                ],
                'failed_files': const [],
              },
            };
          }
          return {
            'code': 200,
            'data': {
              'dry_run': false,
              'deleted_count': 1,
              'freed_bytes': 1000,
              'orphans': [
                {'file_hash': okHash, 'source': 'db_orphan', 'file_size': 1000},
              ],
              'failed_files': [
                {
                  'file_hash': failHash,
                  'source': 'db_orphan',
                  'path': '/cas/objects/22/$failHash.flac',
                  'stage': 'remove',
                  'reason': 'Resource busy',
                },
              ],
            },
          };
        });

        final controller = CasController(bridge: bridge, autoLoad: false);
        addTearDown(controller.dispose);
        controller.setCasObjects([
          CasObject(
            hash: okHash,
            sizeBytes: 1000,
            mimeType: 'audio/flac',
            createdAt: DateTime.parse('2026-01-01T00:00:00Z'),
            assetType: 'audio',
            references: 0,
          ),
          CasObject(
            hash: failHash,
            sizeBytes: 2000,
            mimeType: 'audio/flac',
            createdAt: DateTime.parse('2026-01-01T00:00:00Z'),
            assetType: 'audio',
            references: 0,
          ),
        ]);

        await controller.inspectOrphans();
        final res = await controller.pruneOrphans(
          dryRun: false,
          fileHashes: const [okHash, failHash],
        );

        expect(res['deleted_count'], equals(1));
        expect((res['failed_files'] as List), hasLength(1));
        expect(controller.lastPruneFailedFiles, hasLength(1));
        expect(
          controller.lastPruneFailedFiles.first.fileHash,
          equals(failHash),
        );
        expect(controller.casObjects.map((o) => o.hash), equals([failHash]));
        expect(
          controller.lastInspectedOrphans.map((o) => o.fileHash),
          equals([failHash]),
        );

        await controller.inspectOrphans();
        expect(controller.lastPruneFailedFiles, isEmpty);
      },
    );

    test(
      'CasPruneFailedFile maps prune_staging and preserves unknown source labels',
      () {
        const disk = CasPruneFailedFile(
          fileHash: '',
          source: 'disk_untracked',
          reason: 'err',
        );
        const db = CasPruneFailedFile(
          fileHash: '',
          source: 'db_orphan',
          reason: 'err',
        );
        const staging = CasPruneFailedFile(
          fileHash: '',
          source: 'prune_staging',
          reason: 'err',
        );
        const other = CasPruneFailedFile(
          fileHash: '',
          source: 'future_source',
          reason: 'err',
        );
        expect(disk.sourceLabel, equals('Disk Untracked'));
        expect(db.sourceLabel, equals('DB Orphan'));
        expect(staging.isPruneStaging, isTrue);
        expect(staging.sourceLabel, equals('Prune Staging'));
        expect(other.sourceLabel, equals('future_source'));
      },
    );

    test(
      'pruneOrphans matches failed hashes case-insensitively and ignores trailing cas.stats error',
      () async {
        const okUpper =
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
        const failUpper =
            'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB';
        final failLower = failUpper.toLowerCase();

        final bridge = StubLyraBridge();
        await bridge.initialize();
        addTearDown(bridge.dispose);

        bridge.onCommand('cas.prune_orphans', (_) {
          return {
            'code': 200,
            'data': {
              'dry_run': false,
              'deleted_count': 1,
              'freed_bytes': 1000,
              'orphans': const [
                {
                  'file_hash': okUpper,
                  'source': 'db_orphan',
                  'file_size': 1000,
                },
                {
                  'file_hash': failUpper,
                  'source': 'db_orphan',
                  'file_size': 2000,
                },
              ],
              'failed_files': [
                {
                  'file_hash': failLower,
                  'source': 'db_orphan',
                  'stage': 'remove',
                  'reason': 'Device busy',
                },
              ],
            },
          };
        });
        bridge.onCommand('cas.stats', (_) {
          return {
            'code': 500,
            'status': 'error',
            'error': {'type': 'InternalError', 'message': 'stats I/O failure'},
          };
        });

        final controller = CasController(bridge: bridge, autoLoad: false);
        addTearDown(controller.dispose);
        controller.setCasObjects([
          CasObject(
            hash: okUpper,
            sizeBytes: 1000,
            mimeType: 'audio/flac',
            createdAt: DateTime.parse('2026-01-01T00:00:00Z'),
            assetType: 'audio',
            references: 0,
          ),
          CasObject(
            hash: failUpper,
            sizeBytes: 2000,
            mimeType: 'audio/flac',
            createdAt: DateTime.parse('2026-01-01T00:00:00Z'),
            assetType: 'audio',
            references: 0,
          ),
        ]);

        final res = await controller.pruneOrphans(
          dryRun: false,
          fileHashes: const [okUpper, failUpper],
        );

        expect(res['error'], isNull);
        expect(res['deleted_count'], equals(1));
        expect((res['failed_files'] as List), hasLength(1));
        expect(controller.casObjects.map((o) => o.hash), equals([failUpper]));
      },
    );
  });
}
