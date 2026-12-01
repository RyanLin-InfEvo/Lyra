// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/core/bridge/mock_lyra_bridge.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/features/audio/controllers/audio_device_controller.dart';
import 'package:ui/features/cas_pool/controllers/backend_settings_controller.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/player/controllers/playback_queue_controller.dart';
import 'package:ui/features/services/core_music_service.dart';
import 'package:ui/features/shell/app_shell.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PlaybackQueueController LyraBridge Integration Tests', () {
    late MockLyraBridge bridge;
    late CoreMusicService service;
    late List<Track> tracks;

    setUp(() async {
      bridge = MockLyraBridge();
      await bridge.initialize();
      service = CoreMusicService(bridge: bridge);
      tracks = await service.getTracks();
      expect(tracks.length, greaterThanOrEqualTo(3));
    });

    tearDown(() async {
      await bridge.dispose();
    });

    test(
      'play, pause, resume, seek, stop, and queue_next dispatch Core audio.* RPCs',
      () async {
        final controller = PlaybackQueueController(
          bridge: bridge,
          autoStartTimer: false,
        );
        addTearDown(controller.dispose);

        // Start playback with 3-track context queue -> audio.play + audio.queue_next
        controller.play(tracks[0], contextQueue: tracks.sublist(0, 3));
        await Future<void>.delayed(const Duration(milliseconds: 20));

        var state = await bridge.executeCommand('audio.get_state');
        expect(state['data']['state'], equals('PLAYING'));
        expect(state['data']['file_path'], isNotEmpty);
        expect(state['data']['next_file_path'], isNotEmpty);

        // Seek -> audio.seek
        controller.seek(const Duration(seconds: 45));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        state = await bridge.executeCommand('audio.get_state');
        expect(
          (state['data']['position'] as num).toDouble(),
          closeTo(45.0, 0.5),
        );

        // Pause -> audio.pause
        controller.pause();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        state = await bridge.executeCommand('audio.get_state');
        expect(state['data']['state'], equals('PAUSED'));

        // Resume -> audio.resume
        controller.resume();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        state = await bridge.executeCommand('audio.get_state');
        expect(state['data']['state'], equals('PLAYING'));

        // Queue mutation (playNext) updates preloaded next_file_path
        final prevNext = state['data']['next_file_path'];
        controller.playNext(tracks[2]);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        state = await bridge.executeCommand('audio.get_state');
        expect(state['data']['next_file_path'], isNot(equals(prevNext)));

        // Stop -> audio.stop
        controller.stop();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        state = await bridge.executeCommand('audio.get_state');
        expect(state['data']['state'], equals('STOPPED'));
        expect(controller.isPlaying, isFalse);
        expect(controller.positionNotifier.value, equals(Duration.zero));
      },
    );

    test(
      'audio.play HTTP error response and thrown exception revert isPlaying to false',
      () async {
        bridge.registerMockHandler('audio.play', (_) {
          return {
            'code': 404,
            'status': 'error',
            'error': {'type': 'AssetNotFound', 'message': 'File missing'},
          };
        });

        final controller = PlaybackQueueController(
          bridge: bridge,
          autoStartTimer: false,
        );
        addTearDown(controller.dispose);

        controller.play(tracks[0], contextQueue: tracks.sublist(0, 2));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(controller.isPlaying, isFalse);

        bridge.registerMockHandler('audio.play', (_) {
          throw Exception('Decode failure');
        });

        controller.play(tracks[1]);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(controller.isPlaying, isFalse);
      },
    );

    test(
      'ignores stale audio_track_changed while manual audio.play is in flight and syncs state on poll',
      () async {
        final playCompleter = Completer<Map<String, dynamic>>();
        bridge.registerMockHandler('audio.play', (_) => playCompleter.future);

        final controller = PlaybackQueueController(
          bridge: bridge,
          timerInterval: const Duration(milliseconds: 25),
          autoStartTimer: true,
        );
        addTearDown(controller.dispose);

        controller.play(tracks[0], contextQueue: tracks.sublist(0, 3));
        expect(controller.currentIndex, equals(0));

        bridge.emitMockEvent({
          'event': 'audio_track_changed',
          'data': {'state': 'PLAYING', 'position': 0.0},
        });
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(controller.currentIndex, equals(0));

        playCompleter.complete({
          'code': 200,
          'status': 'success',
          'data': {'state': 'PLAYING', 'position': 0.0},
        });
        await Future<void>.delayed(const Duration(milliseconds: 10));

        bridge.registerMockHandler('audio.get_state', (_) {
          return {
            'code': 200,
            'status': 'success',
            'data': {'state': 'STOPPED', 'position': 0.0},
          };
        });
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(controller.isPlaying, isFalse);
      },
    );

    test(
      'subscribes to LyraBridge.events for state, seek, volume, gapless track change, ended, and device unavailable',
      () async {
        double? observedVolume;
        String? deviceError;

        final controller = PlaybackQueueController(
          bridge: bridge,
          autoStartTimer: false,
          onVolumeChanged: (v) => observedVolume = v,
          onDeviceUnavailable: (msg) => deviceError = msg,
        );
        addTearDown(controller.dispose);

        controller.play(tracks[0], contextQueue: tracks.sublist(0, 3));
        await Future<void>.delayed(const Duration(milliseconds: 20));

        // audio_seek event updates positionNotifier
        bridge.emitMockEvent({
          'event': 'audio_seek',
          'data': {'position': 32.5},
        });
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(
          controller.positionNotifier.value.inMilliseconds,
          closeTo(32500, 10),
        );

        // audio_volume_changed event invokes callback
        bridge.emitMockEvent({
          'event': 'audio_volume_changed',
          'data': {'volume': 0.42},
        });
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(observedVolume, closeTo(0.42, 0.001));

        // audio_track_changed advances index gaplessly without stopping
        expect(controller.currentIndex, equals(0));
        bridge.emitMockEvent({
          'event': 'audio_track_changed',
          'data': {'state': 'PLAYING', 'position': 0.0},
        });
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(controller.currentIndex, equals(1));
        expect(controller.isPlaying, isTrue);

        // audio_state_changed PAUSED syncs isPlaying
        bridge.emitMockEvent({
          'event': 'audio_state_changed',
          'data': {'state': 'PAUSED', 'position': 12.0},
        });
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(controller.isPlaying, isFalse);
        expect(controller.positionNotifier.value.inSeconds, equals(12));

        // audio_device_unavailable stops playback and reports error
        bridge.emitMockEvent({
          'event': 'audio_device_unavailable',
          'data': {
            'state': 'STOPPED',
            'error': 'DeviceUnavailable',
            'message': 'USB DAC disconnected',
          },
        });
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(controller.isPlaying, isFalse);
        expect(deviceError, equals('USB DAC disconnected'));

        // audio_ended on last track stops cleanly
        controller.playQueueItem(2);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        bridge.emitMockEvent({
          'event': 'audio_ended',
          'data': {'state': 'STOPPED', 'position': 0.0},
        });
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(controller.isPlaying, isFalse);
      },
    );
  });

  group('AppShell Volume, Toast & Bidirectional Device Sync Tests', () {
    testWidgets(
      'AppShell syncs volume to audio.set_volume, shows toast on device unavailable, and syncs output_device_id bidirectionally',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final bridge = MockLyraBridge();
        await bridge.initialize();
        addTearDown(bridge.dispose);

        final service = CoreMusicService(bridge: bridge);
        final audioDeviceController = AudioDeviceController(
          bridge: bridge,
          autoLoad: false,
        );
        addTearDown(audioDeviceController.dispose);
        await audioDeviceController.loadDevices();

        final backendSettingsController = BackendSettingsController(
          bridge: bridge,
          autoLoad: false,
        );
        addTearDown(backendSettingsController.dispose);
        await backendSettingsController.loadConfig();

        final tokens = LyraThemeTokens.dark();
        final shadTheme = ShadThemeData(
          brightness: Brightness.dark,
          colorScheme: const ShadZincColorScheme.dark(),
        );
        final shellKey = GlobalKey<AppShellState>();

        await tester.pumpWidget(
          ShadApp(
            debugShowCheckedModeBanner: false,
            home: ShadTheme(
              data: shadTheme,
              child: LyraDesignSystemScope(
                factory: const ShadcnFactory(),
                tokens: tokens,
                themeModeNotifier: ValueNotifier(ThemeMode.dark),
                child: AppShell(
                  key: shellKey,
                  musicService: service,
                  bridge: bridge,
                  audioDeviceController: audioDeviceController,
                  backendSettingsController: backendSettingsController,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Volume change calls audio.set_volume on bridge
        shellKey.currentState!.volumeNotifier.value = 0.35;
        await tester.pump(const Duration(milliseconds: 50));
        final audioState = await bridge.executeCommand('audio.get_state');
        expect(
          (audioState['data']['volume'] as num).toDouble(),
          closeTo(0.35, 0.01),
        );

        // 2. PlayBar device switch -> immediately syncs BackendSettingsController
        expect(audioDeviceController.devices.length, greaterThanOrEqualTo(2));
        final targetDevice = audioDeviceController.devices.firstWhere(
          (d) => d.id != 'default',
        );
        final switched = await audioDeviceController.selectDevice(
          targetDevice.id,
        );
        expect(switched, isTrue);
        await tester.pump();
        expect(
          backendSettingsController.config.audio.outputDeviceId,
          equals(targetDevice.id),
        );
        expect(
          backendSettingsController.pendingConfig.audio.outputDeviceId,
          equals(targetDevice.id),
        );
        expect(backendSettingsController.isDirty, isFalse);

        // 3. Engine Settings save -> immediately syncs AudioDeviceController
        backendSettingsController.setOutputDevice('default');
        final saved = await backendSettingsController.saveConfig();
        expect(saved, isTrue);
        await tester.pump();
        expect(audioDeviceController.currentDeviceId, equals('default'));

        // 4. audio_device_unavailable event displays LyraToastController toast
        bridge.emitMockEvent({
          'event': 'audio_device_unavailable',
          'data': {
            'state': 'STOPPED',
            'error': 'DeviceUnavailable',
            'message': 'Hardware DAC unplugged',
          },
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text('Audio Device Unavailable'), findsOneWidget);
        expect(find.text('Hardware DAC unplugged'), findsOneWidget);

        // Drain saveConfig status timer and toast auto-dismiss timer cleanly
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 12));
      },
    );
  });
}
