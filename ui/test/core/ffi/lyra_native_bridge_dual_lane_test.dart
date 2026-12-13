// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:ui/core/ffi/lyra_native_bridge.dart';

/// Top-level Fast Audio test worker: handles `audio.*` commands quickly,
/// can emit push events on demand, and can crash or hang on special test commands.
void _testFastAudioWorker(LyraWorkerInitConfig config) {
  final receivePort = ReceivePort();
  config.handshakeSendPort.send(
    LyraWorkerHandshake(success: true, workerSendPort: receivePort.sendPort),
  );

  receivePort.listen((message) {
    if (message is LyraWorkerDispose) {
      receivePort.close();
      message.ackSendPort.send(true);
      return;
    }
    if (message is LyraWorkerRequest) {
      final command = message.commandPayload['command'] as String? ?? '';
      final params =
          message.commandPayload['params'] as Map<String, dynamic>? ?? const {};

      if (command == 'audio.test_crash') {
        // Simulate fatal unhandled crash while request is pending
        throw StateError('Simulated fast-audio fatal crash');
      }

      if (command == 'audio.test_hang_until_killed') {
        // Intentionally never respond so test can kill isolate mid-flight
        return;
      }

      if (command == 'audio.emit_event') {
        config.eventSendPort.send(
          LyraWorkerEvent({
            'event': params['event'] ?? 'audio_state_changed',
            'data': {'lane': 'fastAudio', 'seq': params['seq'] ?? 1},
          }),
        );
      }

      message.responseSendPort.send(
        LyraWorkerResponse(
          requestId: message.requestId,
          code: 200,
          data: {
            'code': 200,
            'lane': 'fastAudio',
            'command': command,
            'timestamp_us': DateTime.now().microsecondsSinceEpoch,
          },
        ),
      );
    }
  });
}

/// Top-level Bulk IO test worker: supports synchronous blocking simulation
/// (`sleep`) to prove Fast Audio lane is never head-of-line blocked, plus
/// simulated crashes and slow teardown.
void _testBulkIoWorker(LyraWorkerInitConfig config) {
  final receivePort = ReceivePort();
  config.handshakeSendPort.send(
    LyraWorkerHandshake(success: true, workerSendPort: receivePort.sendPort),
  );

  receivePort.listen((message) {
    if (message is LyraWorkerDispose) {
      receivePort.close();
      message.ackSendPort.send(true);
      return;
    }
    if (message is LyraWorkerRequest) {
      final command = message.commandPayload['command'] as String? ?? '';
      final params =
          message.commandPayload['params'] as Map<String, dynamic>? ?? const {};

      if (command == 'BulkTestCrash') {
        throw StateError('Simulated bulk-io fatal crash');
      }

      if (command == 'BulkTestHangUntilKilled') {
        return;
      }

      final sleepMs = (params['sleep_ms'] as num?)?.toInt() ?? 0;
      if (sleepMs > 0) {
        // Synchronously block this worker isolate's OS thread, just like a
        // slow C++ FFI call (ImportTrack, db.vacuum, cas.verify, waveform).
        sleep(Duration(milliseconds: sleepMs));
      }

      message.responseSendPort.send(
        LyraWorkerResponse(
          requestId: message.requestId,
          code: 200,
          data: {
            'code': 200,
            'lane': 'bulkIo',
            'command': command,
            'timestamp_us': DateTime.now().microsecondsSinceEpoch,
          },
        ),
      );
    }
  });
}

void main() {
  group('LyraNativeBridge [S2-Isolate] Dual-Lane Routing', () {
    test('routes real-time audio.* commands to fastAudio lane', () {
      const fastCommands = [
        'audio.play',
        'audio.pause',
        'audio.resume',
        'audio.seek',
        'audio.stop',
        'audio.set_volume',
        'audio.get_state',
        'audio.compare_versions',
        'audio.list_devices',
        'audio.set_output_device',
        'audio.preload_next',
        'audio.queue_next',
      ];
      for (final cmd in fastCommands) {
        expect(
          LyraNativeBridge.routeCommandToLane(cmd),
          equals(LyraWorkerLane.fastAudio),
          reason: '$cmd must execute on fastAudio lane',
        );
      }
    });

    test(
      'routes bulk IO, CRUD, CAS, DB, library, and waveform commands to bulkIo lane',
      () {
        const bulkCommands = [
          'ImportTrack',
          'ProbeTrackMetadata',
          'audio.get_waveform',
          'cas.verify',
          'cas.prune',
          'db.vacuum',
          'db.checkpoint',
          'library.query_tracks',
          'ListTracks',
          'ListArtists',
          'CreateArtist',
          'UpdateTrack',
          'DeleteAlbum',
        ];
        for (final cmd in bulkCommands) {
          expect(
            LyraNativeBridge.routeCommandToLane(cmd),
            equals(LyraWorkerLane.bulkIo),
            reason: '$cmd must execute on bulkIo lane',
          );
        }
      },
    );
  });

  group('LyraNativeBridge [S2-Isolate] Dual-Lane Concurrency & Resilience', () {
    late LyraNativeBridge bridge;

    setUp(() async {
      bridge = LyraNativeBridge.forTesting(
        fastAudioWorkerEntry: _testFastAudioWorker,
        bulkIoWorkerEntry: _testBulkIoWorker,
        bulkShutdownTimeout: const Duration(milliseconds: 200),
        audioShutdownTimeout: const Duration(milliseconds: 300),
      );
      await bridge.initialize(
        storageRoot: '/tmp/lyra-dual-lane-test',
        enableMockFallback: false,
      );
    });

    tearDown(() async {
      await bridge.dispose();
    });

    test(
      'spawns two distinct worker isolates with persistent exit listeners',
      () {
        expect(bridge.isInitialized, isTrue);
        expect(bridge.isMockMode, isFalse);
        expect(bridge.debugFastAudioIsolate, isNotNull);
        expect(bridge.debugBulkIoIsolate, isNotNull);
        expect(
          identical(bridge.debugFastAudioIsolate, bridge.debugBulkIoIsolate),
          isFalse,
        );
        expect(bridge.debugHasPersistentExitListeners, isTrue);
      },
    );

    test(
      'Fast Audio commands and events are NEVER head-of-line blocked by slow Bulk IO',
      () async {
        // Start a 350ms synchronous blocking Bulk IO call (simulating ImportTrack / vacuum)
        final bulkFuture = bridge.executeCommand('ImportTrack', {
          'sleep_ms': 350,
        });

        // Give the Bulk IO isolate a brief moment to enter sleep()
        await Future<void>.delayed(const Duration(milliseconds: 30));

        // Dispatch Fast Audio commands and push-event trigger while Bulk IO is blocked
        final eventFuture = bridge.events.firstWhere(
          (e) => e['event'] == 'audio_state_changed',
        );
        final stopwatch = Stopwatch()..start();
        final audioStateRes = await bridge.executeCommand('audio.get_state');
        final audioEmitRes = await bridge.executeCommand('audio.emit_event', {
          'event': 'audio_state_changed',
          'seq': 7,
        });
        final receivedEvent = await eventFuture.timeout(
          const Duration(milliseconds: 200),
        );
        stopwatch.stop();

        // Fast Audio must complete well before the 350ms Bulk IO finishes
        expect(audioStateRes['lane'], equals('fastAudio'));
        expect(audioEmitRes['lane'], equals('fastAudio'));
        expect(receivedEvent['data']['seq'], equals(7));
        expect(
          stopwatch.elapsedMilliseconds,
          lessThan(220),
          reason:
              'Fast Audio lane must not wait behind 350ms blocked Bulk IO call',
        );

        // Bulk IO still completes cleanly on its own lane
        final bulkRes = await bulkFuture;
        expect(bulkRes['lane'], equals('bulkIo'));
        expect(bulkRes['command'], equals('ImportTrack'));
      },
    );

    test(
      'Bulk IO isolate crash fails pending Bulk IO completers fast with StateError while Fast Audio stays alive',
      () async {
        final crashFuture = bridge.executeCommand('BulkTestCrash');

        await expectLater(
          crashFuture.timeout(const Duration(seconds: 2)),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              allOf(contains('bulk-io'), contains('exited unexpectedly')),
            ),
          ),
        );

        // Subsequent Bulk IO commands fail fast with StateError instead of hanging
        await expectLater(
          bridge
              .executeCommand('ListTracks')
              .timeout(const Duration(seconds: 1)),
          throwsA(isA<StateError>()),
        );

        // Fast Audio lane remains completely healthy and responsive!
        final audioRes = await bridge.executeCommand('audio.get_state');
        expect(audioRes['lane'], equals('fastAudio'));
      },
    );

    test(
      'Fast Audio isolate external kill fails pending Fast Audio completers fast with StateError while Bulk IO stays alive',
      () async {
        final pendingAudioFuture = bridge.executeCommand(
          'audio.test_hang_until_killed',
        );

        await Future<void>.delayed(const Duration(milliseconds: 30));
        bridge.debugFastAudioIsolate!.kill(priority: Isolate.immediate);

        await expectLater(
          pendingAudioFuture.timeout(const Duration(seconds: 2)),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              allOf(contains('fast-audio'), contains('exited unexpectedly')),
            ),
          ),
        );

        // Subsequent Fast Audio commands fail fast with StateError
        await expectLater(
          bridge
              .executeCommand('audio.pause')
              .timeout(const Duration(seconds: 1)),
          throwsA(isA<StateError>()),
        );

        // Bulk IO lane remains completely healthy and responsive!
        final bulkRes = await bridge.executeCommand('ListTracks');
        expect(bulkRes['lane'], equals('bulkIo'));
      },
    );

    test(
      'teardown does not block the main isolate event loop even while Bulk IO is stuck in slow work',
      () async {
        // Kick off a slow 800ms blocking call in Bulk IO lane
        final slowFuture = bridge.executeCommand('db.vacuum', {
          'sleep_ms': 800,
        });
        // Prevent unhandled async error when dispose() fails pending requests
        unawaited(slowFuture.catchError((_) => <String, dynamic>{}));

        await Future<void>.delayed(const Duration(milliseconds: 30));

        // Measure main-thread event loop responsiveness during dispose()
        var ticks = 0;
        final timer = Timer.periodic(
          const Duration(milliseconds: 25),
          (_) => ticks++,
        );
        final sw = Stopwatch()..start();
        await bridge.dispose();
        sw.stop();
        timer.cancel();

        // dispose() should respect bulkShutdownTimeout (~200ms) instead of
        // waiting 800ms or blocking the main event loop synchronously.
        expect(ticks, greaterThanOrEqualTo(3));
        expect(sw.elapsedMilliseconds, lessThan(650));
        expect(bridge.isInitialized, isFalse);
      },
    );
  });
}
