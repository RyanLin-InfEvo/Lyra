// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:ui/features/import/import_queue_controller.dart';
import 'package:ui/features/import/import_staged_item.dart';
import 'package:ui/features/import/metadata_parser_models.dart';
import 'package:ui/features/metadata_engine/deterministic_metadata_gate.dart';
import 'package:ui/features/models/track_probe.dart';

TrackProbeMetadata _probeMeta(String path, {String? title}) {
  return TrackProbeMetadata(
    sourcePath: path,
    fileName: path.split(RegExp(r'[/\\]')).last,
    fallbackTitle: title ?? 'Track',
    title: title,
  );
}

MetadataProposalDraft _draftFor(String path, {String title = 'Draft'}) {
  final probeItem = MetadataProbeItem(
    itemId: path,
    sourcePath: path,
    relativePath: path,
    rawTitle: title,
  );
  return MetadataProposalDraft.fromTier0(
    probeItem: probeItem,
    gateResult: GateEvaluationResult(
      itemId: path,
      verdict: GateVerdict.clean,
      reasons: const <String>[],
    ),
  );
}

void main() {
  group('ImportQueueController lifecycle & disposal', () {
    test(
      'dispose cancels active import runs, clears active work, and blocks post-dispose mutations',
      () {
        final controller = ImportQueueController();
        var notifications = 0;
        controller.addListener(() => notifications++);

        controller.enqueuePaths(const <String>['/music/a.flac']);
        final probeToken = controller.markProbeStarted('/music/a.flac');
        final runToken = controller.beginImportRun(total: 3);
        controller.setParsing(true);

        expect(controller.isImportRunCancelled(runToken), isFalse);
        expect(controller.hasActiveWork, isTrue);
        expect(controller.isProbeInFlight('/music/a.flac'), isTrue);

        controller.dispose();
        final notificationsAfterDispose = notifications;

        expect(controller.isImportRunCancelled(runToken), isTrue);
        expect(controller.hasActiveWork, isFalse);
        expect(controller.isImporting, isFalse);
        expect(controller.isParsing, isFalse);
        expect(controller.isProbeInFlight('/music/a.flac'), isFalse);

        // Post-dispose mutations must be strict no-ops leaving state and listener count unchanged.
        controller.setProbeResult(
          '/music/a.flac',
          _probeMeta('/music/a.flac', title: 'Mutated'),
          probeToken: probeToken,
        );
        controller.clearProbeInFlight('/music/a.flac', probeToken: probeToken);
        controller.endImportRun(runToken);
        controller.removeItem('/music/a.flac');
        controller.updateDrafts([_draftFor('/music/a.flac')]);

        expect(controller.items, hasLength(1));
        expect(controller.items.single.isProbing, isTrue);
        expect(controller.items.single.probe, isNull);
        expect(controller.draftsByPath, isEmpty);
        expect(notifications, notificationsAfterDispose);
      },
    );
  });

  group('ImportQueueController import run & token safety', () {
    test(
      'setImporting(true) while already importing does not clobber active token or cancel flag',
      () {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        var notifications = 0;
        controller.addListener(() => notifications++);

        final token = controller.beginImportRun(total: 4);
        controller.updateImportProgress(token, completed: 2);
        controller.requestCancelImport();
        final notificationsBefore = notifications;

        controller.setImporting(true);

        expect(controller.isImporting, isTrue);
        expect(controller.cancelImportRequested, isTrue);
        expect(controller.importCompleted, 2);
        expect(controller.importTotal, 4);
        expect(notifications, notificationsBefore);

        // The original token must still be able to end its own run.
        controller.endImportRun(token);
        expect(controller.isImporting, isFalse);
        expect(controller.importCompleted, 0);
        expect(controller.importTotal, 0);
      },
    );

    test(
      'updateImportProgress clamps negative values and completed > total',
      () {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        final token = controller.beginImportRun(total: 3);
        controller.updateImportProgress(token, completed: -5);
        expect(controller.importCompleted, 0);
        expect(controller.importTotal, 3);

        controller.updateImportProgress(token, completed: 10);
        expect(controller.importCompleted, 3);
        expect(controller.importTotal, 3);

        controller.updateImportProgress(token, completed: 4, total: 2);
        expect(controller.importCompleted, 2);
        expect(controller.importTotal, 2);

        controller.updateImportProgress(token, completed: 5, total: -1);
        expect(controller.importTotal, 0);
        expect(controller.importCompleted, 5);
      },
    );

    test('clearAll during active import run requests cancellation', () {
      final controller = ImportQueueController();
      addTearDown(controller.dispose);

      controller.enqueuePaths(const <String>['/music/a.flac']);
      final token = controller.beginImportRun(total: 1);
      expect(controller.isImportRunCancelled(token), isFalse);

      controller.clearAll();
      expect(controller.items, isEmpty);
      expect(controller.cancelImportRequested, isTrue);
      expect(controller.isImportRunCancelled(token), isTrue);
    });

    test('stale run tokens cannot overwrite progress or end a newer run', () {
      final controller = ImportQueueController();
      addTearDown(controller.dispose);

      final t1 = controller.beginImportRun(total: 2);
      final t2 = controller.beginImportRun(total: 5);

      expect(controller.isImportRunCancelled(t1), isTrue);
      expect(controller.isImportRunCancelled(t2), isFalse);

      controller.updateImportProgress(t1, completed: 1, total: 99);
      expect(controller.importCompleted, 0);
      expect(controller.importTotal, 5);

      controller.endImportRun(t1);
      expect(controller.isImporting, isTrue);

      controller.endImportRun(t2);
      expect(controller.isImporting, isFalse);
    });
  });

  group('ImportQueueController path key consistency, probes & drafts', () {
    test(
      'trims paths consistently across probe, status, draft, and remove operations',
      () {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        controller.enqueuePaths(const <String>['  /music/song.flac  ']);
        expect(controller.items.single.sourcePath, '/music/song.flac');

        final token = controller.markProbeStarted(' /music/song.flac ');
        expect(controller.isProbeInFlight('/music/song.flac'), isTrue);
        expect(controller.isProbeInFlight(' /music/song.flac '), isTrue);

        controller.setProbeResult(
          ' /music/song.flac ',
          _probeMeta('/music/song.flac', title: 'Song'),
          probeToken: token,
        );
        expect(controller.isProbeInFlight('/music/song.flac'), isFalse);
        expect(controller.items.single.isProbing, isFalse);
        expect(controller.items.single.probe?.title, 'Song');

        controller.updateDrafts([_draftFor(' /music/song.flac ')]);
        expect(controller.draftsByPath.containsKey('/music/song.flac'), isTrue);

        controller.setItemStatus(
          ' /music/song.flac ',
          ImportItemStatus.imported,
        );
        expect(controller.importedCount, 1);

        controller.removeItem(' /music/song.flac ');
        expect(controller.items, isEmpty);
        expect(controller.draftsByPath, isEmpty);
        expect(controller.hasActiveWork, isFalse);
      },
    );

    test(
      'enqueueProbedItems deduplicates trimmed paths and computes commonRoot',
      () {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        controller.enqueueProbedItems([
          _probeMeta(' /music/album/01.flac ', title: 'One'),
          _probeMeta('/music/album/01.flac', title: 'Duplicate'),
          _probeMeta('/music/album/02.flac', title: 'Two'),
        ]);

        expect(controller.items, hasLength(2));
        expect(controller.items[0].sourcePath, '/music/album/01.flac');
        expect(controller.items[0].probe?.title, 'One');
        expect(controller.items[1].sourcePath, '/music/album/02.flac');
        expect(controller.readyCount, 2);
        expect(controller.commonRoot, '/music/album');
      },
    );

    test('stale probe tokens are rejected across remove and re-enqueue', () {
      final controller = ImportQueueController();
      addTearDown(controller.dispose);

      controller.enqueuePaths(const <String>['/music/a.flac']);
      final staleToken = controller.markProbeStarted('/music/a.flac');

      controller.removeItem('/music/a.flac');
      controller.enqueuePaths(const <String>['/music/a.flac']);
      final freshToken = controller.markProbeStarted('/music/a.flac');

      controller.setProbeResult(
        '/music/a.flac',
        _probeMeta('/music/a.flac', title: 'Stale'),
        probeToken: staleToken,
      );
      controller.setProbeError(
        '/music/a.flac',
        'stale error',
        probeToken: staleToken,
      );
      expect(controller.items.single.isProbing, isTrue);
      expect(controller.items.single.probe, isNull);
      expect(controller.items.single.probeError, isNull);
      expect(controller.isProbeInFlight('/music/a.flac'), isTrue);

      controller.setProbeResult(
        '/music/a.flac',
        _probeMeta('/music/a.flac', title: 'Fresh'),
        probeToken: freshToken,
      );
      expect(controller.items.single.isProbing, isFalse);
      expect(controller.items.single.probe?.title, 'Fresh');
      expect(controller.isProbeInFlight('/music/a.flac'), isFalse);
    });

    test(
      'updateDrafts ignores unqueued paths, respects notify: false, and skips no-op notifications',
      () {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        var notifications = 0;
        controller.addListener(() => notifications++);

        controller.enqueuePaths(const <String>['/music/a.flac']);
        final before = notifications;

        controller.updateDrafts([_draftFor('/music/not_queued.flac')]);
        expect(controller.draftsByPath, isEmpty);
        expect(notifications, before);

        controller.updateDrafts(const <MetadataProposalDraft>[]);
        expect(notifications, before);

        controller.updateDrafts([_draftFor('/music/a.flac')], notify: false);
        expect(controller.draftsByPath.containsKey('/music/a.flac'), isTrue);
        expect(notifications, before);
      },
    );

    test(
      'markProbeStarted ignores unqueued paths to prevent leaked active work',
      () {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        controller.markProbeStarted('/music/missing.flac');
        expect(controller.isProbeInFlight('/music/missing.flac'), isFalse);
        expect(controller.hasActiveWork, isFalse);
      },
    );

    test('retryProbe clears stale draft and resets probe error state', () {
      final controller = ImportQueueController();
      addTearDown(controller.dispose);

      controller.enqueuePaths(const <String>['/music/a.flac']);
      controller.updateDrafts([_draftFor('/music/a.flac')]);
      controller.setProbeError('/music/a.flac', 'ffprobe failed');
      expect(controller.draftsByPath.containsKey('/music/a.flac'), isTrue);

      controller.retryProbe('/music/a.flac');
      expect(controller.items.single.isProbing, isTrue);
      expect(controller.items.single.probeError, isNull);
      expect(controller.draftsByPath.containsKey('/music/a.flac'), isFalse);
    });
  });

  group('ImportQueueController commonRoot computation', () {
    test('rejects invalid UNC server-only prefix across different shares', () {
      final controller = ImportQueueController();
      addTearDown(controller.dispose);

      controller.enqueuePaths(const <String>[
        r'\\server\share1\a.wav',
        r'\\server\share2\b.wav',
      ]);

      expect(controller.commonRoot, isNull);
    });

    test('accepts valid UNC shared prefix including share name', () {
      final controller = ImportQueueController();
      addTearDown(controller.dispose);

      controller.enqueuePaths(const <String>[
        r'\\server\share\album1\a.wav',
        r'\\server\share\album2\b.wav',
      ]);

      expect(controller.commonRoot, '//server/share');
    });

    test('normalizes incoming commonRoot on empty queue', () {
      final controller = ImportQueueController();
      addTearDown(controller.dispose);

      controller.enqueuePaths(const <String>[
        r'C:\Music\01.wav',
      ], commonRoot: r'C:\Music\\');

      expect(controller.commonRoot, 'C:/Music');
    });

    test(
      'recomputes commonRoot when removeItem or clearCompleted narrows remaining files',
      () {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        controller.enqueuePaths(const <String>[
          '/music/jazz/01.flac',
          '/music/jazz/02.flac',
          '/other/03.flac',
        ]);
        expect(controller.commonRoot, isNull);

        controller.removeItem('/other/03.flac');
        expect(controller.commonRoot, '/music/jazz');

        // Leaving a single item under the existing commonRoot retains it.
        controller.removeItem('/music/jazz/02.flac');
        expect(controller.commonRoot, '/music/jazz');

        controller.setItemStatus(
          '/music/jazz/01.flac',
          ImportItemStatus.imported,
        );
        controller.clearCompleted();
        expect(controller.commonRoot, isNull);
      },
    );

    test(
      'clears stale single-item commonRoot when remaining file is outside prior root',
      () {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        controller.enqueuePaths(const <String>[
          '/music/a.flac',
          '/other/b.flac',
        ], commonRoot: '/music');
        expect(controller.commonRoot, '/music');

        controller.removeItem('/music/a.flac');
        expect(controller.items.single.sourcePath, '/other/b.flac');
        expect(controller.commonRoot, isNull);
      },
    );
  });
}
