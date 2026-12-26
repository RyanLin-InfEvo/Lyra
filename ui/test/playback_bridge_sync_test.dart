// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/features/cas_pool/models/engine_config.dart';
import 'helpers/stub_lyra_bridge.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/features/audio/controllers/audio_device_controller.dart';
import 'package:ui/features/cas_pool/controllers/backend_settings_controller.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/player/controllers/playback_queue_controller.dart';
import 'package:ui/features/services/core_music_service.dart';
import 'package:ui/features/shell/app_shell.dart';

StubLyraBridge _createPlaybackStubBridge() {
  final bridge = StubLyraBridge.permissive();
  final tracks = <Map<String, dynamic>>[
    {
      'id': 'trk-001',
      'pcm_hash':
          '7f83b1657ff1fc53b92dc18148a1d65dfc2d4b1fa3d677284addd200126d9069',
      'title': 'Hotel California',
      'duration': 432000,
      'artist_name': 'Eagles',
      'album_title': 'Hell Freezes Over',
      'bit_depth': 24,
      'sample_rate': 96000,
      'channels': 2,
      'format': 'FLAC',
    },
    {
      'id': 'trk-002',
      'pcm_hash':
          'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      'title': 'So What',
      'duration': 562000,
      'artist_name': 'Miles Davis',
      'album_title': 'Kind of Blue',
      'bit_depth': 24,
      'sample_rate': 192000,
      'channels': 2,
      'format': 'FLAC',
    },
    {
      'id': 'trk-003',
      'pcm_hash':
          'a591a6d40bf420404a011733cfb7b190d62c65bf0bcda32b57b277d9ad9f146e',
      'title': 'Giorgio by Moroder',
      'duration': 544000,
      'artist_name': 'Daft Punk',
      'album_title': 'Random Access Memories',
      'bit_depth': 24,
      'sample_rate': 88200,
      'channels': 2,
      'format': 'FLAC',
    },
    {
      'id': 'trk-004',
      'pcm_hash':
          '2c26b46b68ffc68ff99b453c1d30413413422d706483bfa0f98a5e886266e7ae',
      'title': 'Time',
      'duration': 413000,
      'artist_name': 'Pink Floyd',
      'album_title': 'The Dark Side of the Moon',
      'bit_depth': 24,
      'sample_rate': 96000,
      'channels': 2,
      'format': 'WAV',
    },
  ];
  final devices = <Map<String, dynamic>>[
    {
      'id': 'default',
      'name': 'Default System Audio',
      'is_default': true,
      'min_channels': 2,
      'max_channels': 2,
      'min_sample_rate': 44100,
      'max_sample_rate': 48000,
    },
    {
      'id': 'usb-dac-01',
      'name': 'USB Audio DAC (Hi-Res PCM 192kHz)',
      'is_default': false,
      'min_channels': 2,
      'max_channels': 8,
      'min_sample_rate': 44100,
      'max_sample_rate': 192000,
    },
  ];

  final audioState = <String, dynamic>{
    'state': 'STOPPED',
    'file_path': '',
    'next_file_path': '',
    'device_id': 'default',
    'position': 0.0,
    'duration': 0.0,
    'volume': 1.0,
    'buffer_size_frames': 1024,
    'exclusive_mode': false,
    'exclusive_mode_active': false,
  };
  var engineConfig = EngineConfig.defaults();

  Map<String, dynamic>? findTrack(Map<String, dynamic> params) {
    final trackId = params['track_id']?.toString() ?? params['id']?.toString();
    if (trackId != null && trackId.isNotEmpty) {
      return tracks.where((t) => t['id'] == trackId).firstOrNull;
    }
    final pcmHash = params['pcm_hash']?.toString();
    if (pcmHash != null && pcmHash.isNotEmpty) {
      return tracks.where((t) => t['pcm_hash'] == pcmHash).firstOrNull;
    }
    return null;
  }

  String pathFor(Map<String, dynamic> params) {
    final track = findTrack(params);
    if (track != null) {
      return '/cas/objects/${track['pcm_hash']}.flac';
    }
    final fallback = params['pcm_hash'] ?? params['track_id'] ?? 'unknown';
    return '/cas/objects/$fallback.flac';
  }

  Map<String, dynamic> ok(Object? data) => {
    'code': 200,
    'status': 'success',
    'data': data,
  };

  Map<String, dynamic> page() => ok({
    'items': tracks.map(Map<String, dynamic>.from).toList(),
    'total_count': tracks.length,
    'offset': 0,
    'limit': 50,
  });

  bridge.onCommands({
    'ListTracks': (_) => page(),
    'library.query_tracks': (_) => page(),
    'GetTrack': (params) {
      final track = findTrack(params);
      if (track == null) {
        return {
          'code': 404,
          'status': 'error',
          'error': {'type': 'TrackNotFound', 'message': 'Track not found'},
        };
      }
      return ok(Map<String, dynamic>.from(track));
    },
    'GetAudioVersions': (params) {
      final track = findTrack(params);
      if (track == null) return ok(<Map<String, dynamic>>[]);
      return ok([
        {
          'pcm_hash': track['pcm_hash'],
          'parent_hash': '',
          'bit_depth': track['bit_depth'],
          'sample_rate': track['sample_rate'],
          'channels': track['channels'],
          'duration_ms': (track['duration'] as num).toDouble(),
          'assets': <Map<String, dynamic>>[],
        },
      ]);
    },
    'GetCollectionCoverTiles': (params) => ok({
      'entity_id': (params['entity_id'] ?? '').toString(),
      'entity_type': '',
      'mode': 'empty',
      'primary': null,
      'tiles': <Map<String, dynamic>>[],
    }),
    'audio.get_waveform': (params) => ok({
      'pcm_hash': (params['pcm_hash'] ?? '').toString(),
      'points': 0,
      'peaks': <List<double>>[],
      'rms': <double>[],
    }),
    'audio.get_state': (_) => ok(Map<String, dynamic>.from(audioState)),
    'audio.play': (params) {
      audioState['state'] = 'PLAYING';
      audioState['file_path'] = pathFor(params);
      audioState['position'] =
          (params['start_position'] as num?)?.toDouble() ?? 0.0;
      return ok(Map<String, dynamic>.from(audioState));
    },
    'audio.queue_next': (params) {
      final hasTarget =
          params['track_id'] != null ||
          params['pcm_hash'] != null ||
          params['file_hash'] != null;
      audioState['next_file_path'] = hasTarget ? pathFor(params) : '';
      return ok({'next_file_path': audioState['next_file_path']});
    },
    'audio.pause': (_) {
      audioState['state'] = 'PAUSED';
      return ok(Map<String, dynamic>.from(audioState));
    },
    'audio.resume': (_) {
      audioState['state'] = 'PLAYING';
      return ok(Map<String, dynamic>.from(audioState));
    },
    'audio.seek': (params) {
      audioState['position'] = (params['position'] as num?)?.toDouble() ?? 0.0;
      return ok(Map<String, dynamic>.from(audioState));
    },
    'audio.stop': (_) {
      audioState['state'] = 'STOPPED';
      audioState['position'] = 0.0;
      return ok(Map<String, dynamic>.from(audioState));
    },
    'audio.set_volume': (params) {
      audioState['volume'] = (params['volume'] as num?)?.toDouble() ?? 1.0;
      return ok({'volume': audioState['volume']});
    },
    'audio.list_devices': (_) => ok({
      'devices': devices.map(Map<String, dynamic>.from).toList(),
      'current_device_id': audioState['device_id'],
    }),
    'audio.set_output_device': (params) {
      final deviceId = params['device_id']?.toString() ?? 'default';
      audioState['device_id'] = deviceId;
      engineConfig = engineConfig.copyWith(
        audio: engineConfig.audio.copyWith(outputDeviceId: deviceId),
      );
      return ok({'device_id': deviceId, 'success': true});
    },
    'system.get_config': (_) => ok(engineConfig.toJson()),
    'system.set_config': (params) {
      final parsed = EngineConfig.fromJson(params);
      engineConfig = params.containsKey('storage')
          ? parsed
          : parsed.copyWith(storage: engineConfig.storage);
      audioState['device_id'] = engineConfig.audio.outputDeviceId;
      return ok(engineConfig.toJson());
    },
  });

  return bridge;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PlaybackQueueController LyraBridge Integration Tests', () {
    late StubLyraBridge bridge;
    late CoreMusicService service;
    late List<Track> tracks;

    setUp(() async {
      bridge = _createPlaybackStubBridge();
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
        bridge.onCommand('audio.play', (_) {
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

        bridge.onCommand('audio.play', (_) {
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
        bridge.onCommand('audio.play', (_) => playCompleter.future);

        final controller = PlaybackQueueController(
          bridge: bridge,
          timerInterval: const Duration(milliseconds: 25),
          autoStartTimer: true,
        );
        addTearDown(controller.dispose);

        controller.play(tracks[0], contextQueue: tracks.sublist(0, 3));
        expect(controller.currentIndex, equals(0));

        bridge.emitEvent({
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

        bridge.onCommand('audio.get_state', (_) {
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
        bridge.emitEvent({
          'event': 'audio_seek',
          'data': {'position': 32.5},
        });
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(
          controller.positionNotifier.value.inMilliseconds,
          closeTo(32500, 10),
        );

        // audio_volume_changed event invokes callback
        bridge.emitEvent({
          'event': 'audio_volume_changed',
          'data': {'volume': 0.42},
        });
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(observedVolume, closeTo(0.42, 0.001));

        // audio_track_changed advances index gaplessly without stopping
        expect(controller.currentIndex, equals(0));
        bridge.emitEvent({
          'event': 'audio_track_changed',
          'data': {'state': 'PLAYING', 'position': 0.0},
        });
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(controller.currentIndex, equals(1));
        expect(controller.isPlaying, isTrue);

        // audio_state_changed PAUSED syncs isPlaying
        bridge.emitEvent({
          'event': 'audio_state_changed',
          'data': {'state': 'PAUSED', 'position': 12.0},
        });
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(controller.isPlaying, isFalse);
        expect(controller.positionNotifier.value.inSeconds, equals(12));

        // audio_device_unavailable stops playback and reports error
        bridge.emitEvent({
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
        bridge.emitEvent({
          'event': 'audio_ended',
          'data': {'state': 'STOPPED', 'position': 0.0},
        });
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(controller.isPlaying, isFalse);
      },
    );

    test(
      'restarts position polling after STOPPED -> PLAYING audio_state_changed sequence',
      () async {
        var pollCount = 0;
        bridge.onCommand('audio.get_state', (_) {
          pollCount++;
          return {
            'code': 200,
            'status': 'success',
            'data': {'state': 'PLAYING', 'position': pollCount.toDouble()},
          };
        });

        final controller = PlaybackQueueController(
          bridge: bridge,
          timerInterval: const Duration(milliseconds: 20),
          autoStartTimer: true,
        );
        addTearDown(controller.dispose);

        controller.play(tracks[0], contextQueue: tracks.sublist(0, 2));
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // Simulate native AudioEngine::play() emitting STOPPED then PLAYING
        // after the audio.play response has already returned.
        bridge.emitEvent({
          'event': 'audio_state_changed',
          'data': {'state': 'STOPPED', 'position': 0.0},
        });
        bridge.emitEvent({
          'event': 'audio_state_changed',
          'data': {'state': 'PLAYING', 'position': 0.0},
        });

        await Future<void>.delayed(const Duration(milliseconds: 90));

        expect(controller.isPlaying, isTrue);
        expect(pollCount, greaterThanOrEqualTo(2));
        expect(
          controller.positionNotifier.value,
          greaterThanOrEqualTo(const Duration(seconds: 2)),
        );
      },
    );

    test(
      'restarts position polling after PAUSED -> PLAYING audio_state_changed sequence',
      () async {
        var pollCount = 0;
        bridge.onCommand('audio.get_state', (_) {
          pollCount++;
          return {
            'code': 200,
            'status': 'success',
            'data': {
              'state': 'PLAYING',
              'position': 10.0 + pollCount.toDouble(),
            },
          };
        });

        final controller = PlaybackQueueController(
          bridge: bridge,
          timerInterval: const Duration(milliseconds: 20),
          autoStartTimer: true,
        );
        addTearDown(controller.dispose);

        controller.play(tracks[0], contextQueue: tracks.sublist(0, 2));
        await Future<void>.delayed(const Duration(milliseconds: 10));

        bridge.emitEvent({
          'event': 'audio_state_changed',
          'data': {'state': 'PAUSED', 'position': 10.0},
        });
        await Future<void>.delayed(const Duration(milliseconds: 10));
        final countWhilePaused = pollCount;
        expect(controller.isPlaying, isFalse);

        // Wait longer than 2x timerInterval (20ms) to verify polling actually stopped while paused.
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(pollCount, equals(countWhilePaused));

        bridge.emitEvent({
          'event': 'audio_state_changed',
          'data': {'state': 'PLAYING', 'position': 10.0},
        });
        await Future<void>.delayed(const Duration(milliseconds: 90));

        expect(controller.isPlaying, isTrue);
        expect(pollCount, greaterThanOrEqualTo(countWhilePaused + 2));
        expect(
          controller.positionNotifier.value,
          greaterThanOrEqualTo(const Duration(seconds: 12)),
        );
      },
    );

    test(
      'ignores transient STOPPED while audio.play is in flight and preserves concurrent pause',
      () async {
        final playCompleter = Completer<Map<String, dynamic>>();
        bridge.onCommand('audio.play', (_) => playCompleter.future);

        var pauseCalls = 0;
        bridge.onCommand('audio.pause', (_) {
          pauseCalls++;
          return {
            'code': 200,
            'status': 'success',
            'data': {'state': 'PAUSED', 'position': 0.0},
          };
        });

        final controller = PlaybackQueueController(
          bridge: bridge,
          timerInterval: const Duration(milliseconds: 20),
          autoStartTimer: true,
        );
        addTearDown(controller.dispose);

        controller.play(tracks[0], contextQueue: tracks.sublist(0, 2));

        // Transient STOPPED event from AudioEngine::play() -> stop() arrives while audio.play is in flight.
        bridge.emitEvent({
          'event': 'audio_state_changed',
          'data': {'state': 'STOPPED', 'position': 0.0},
        });
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // Must NOT flicker isPlaying to false during in-flight play dispatch.
        expect(controller.isPlaying, isTrue);

        // Concurrent user pause must not be dropped.
        controller.pause();
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(pauseCalls, equals(1));
        expect(controller.isPlaying, isFalse);

        // Late audio.play completion must NOT resurrect playback after pause.
        playCompleter.complete({
          'code': 200,
          'status': 'success',
          'data': {'state': 'PLAYING', 'position': 0.0},
        });
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(controller.isPlaying, isFalse);
      },
    );

    test(
      'discards stale audio.get_state PLAYING response after clearQueue',
      () async {
        final firstPollCompleter = Completer<Map<String, dynamic>>();
        final stopCompleter = Completer<Map<String, dynamic>>();
        bridge.onCommand('audio.stop', (_) => stopCompleter.future);
        var pollCount = 0;
        bridge.onCommand('audio.get_state', (_) {
          pollCount++;
          if (pollCount == 1) {
            return firstPollCompleter.future;
          }
          return {
            'code': 200,
            'status': 'success',
            'data': {'state': 'PLAYING', 'position': 99.0},
          };
        });

        final controller = PlaybackQueueController(
          bridge: bridge,
          timerInterval: const Duration(milliseconds: 20),
          autoStartTimer: true,
        );
        addTearDown(controller.dispose);

        controller.play(tracks[0], contextQueue: tracks.sublist(0, 2));
        // Wait for the first poll to be dispatched and held in flight.
        await Future<void>.delayed(const Duration(milliseconds: 35));
        expect(pollCount, equals(1));

        controller.clearQueue();
        expect(controller.isPlaying, isFalse);
        expect(controller.currentTrack, isNull);
        expect(controller.positionNotifier.value, equals(Duration.zero));

        // Stale poll resolves after clearQueue() before audio.stop completes.
        firstPollCompleter.complete({
          'code': 200,
          'status': 'success',
          'data': {'state': 'PLAYING', 'position': 42.5},
        });
        await Future<void>.delayed(const Duration(milliseconds: 70));

        expect(controller.isPlaying, isFalse);
        expect(controller.currentTrack, isNull);
        expect(controller.positionNotifier.value, equals(Duration.zero));
        expect(pollCount, equals(1));
      },
    );

    test(
      'discards stale audio.play response after clearQueue without restarting polling',
      () async {
        final playCompleter = Completer<Map<String, dynamic>>();
        final stopCompleter = Completer<Map<String, dynamic>>();
        bridge.onCommand('audio.play', (_) => playCompleter.future);
        bridge.onCommand('audio.stop', (_) => stopCompleter.future);

        var pollCount = 0;
        bridge.onCommand('audio.get_state', (_) {
          pollCount++;
          return {
            'code': 200,
            'status': 'success',
            'data': {'state': 'PLAYING', 'position': pollCount.toDouble()},
          };
        });

        final controller = PlaybackQueueController(
          bridge: bridge,
          timerInterval: const Duration(milliseconds: 20),
          autoStartTimer: true,
        );
        addTearDown(controller.dispose);

        controller.play(tracks[0], contextQueue: tracks.sublist(0, 2));
        controller.clearQueue();
        final pollsAfterClear = pollCount;

        playCompleter.complete({
          'code': 200,
          'status': 'success',
          'data': {'state': 'PLAYING', 'position': 5.0},
        });
        await Future<void>.delayed(const Duration(milliseconds: 70));

        expect(controller.isPlaying, isFalse);
        expect(controller.currentTrack, isNull);
        expect(controller.positionNotifier.value, equals(Duration.zero));
        expect(pollCount, equals(pollsAfterClear));
      },
    );

    test(
      'continues position polling when removing the currently playing track from queue',
      () async {
        var pollCount = 0;
        bridge.onCommand('audio.get_state', (_) {
          pollCount++;
          return {
            'code': 200,
            'status': 'success',
            'data': {'state': 'PLAYING', 'position': pollCount.toDouble()},
          };
        });

        final controller = PlaybackQueueController(
          bridge: bridge,
          timerInterval: const Duration(milliseconds: 20),
          autoStartTimer: true,
        );
        addTearDown(controller.dispose);

        controller.play(tracks[0], contextQueue: tracks.sublist(0, 2));
        await Future<void>.delayed(const Duration(milliseconds: 10));

        final pollsBeforeRemove = pollCount;
        controller.removeFromQueue(0);

        await Future<void>.delayed(const Duration(milliseconds: 80));

        expect(controller.isPlaying, isTrue);
        expect(controller.currentTrack?.id, equals(tracks[1].id));
        expect(pollCount, greaterThanOrEqualTo(pollsBeforeRemove + 2));
      },
    );

    test(
      'does not dispatch audio.get_state while audio.play is in flight',
      () async {
        final playCompleter = Completer<Map<String, dynamic>>();
        bridge.onCommand('audio.play', (_) => playCompleter.future);

        var pollCount = 0;
        bridge.onCommand('audio.get_state', (_) {
          pollCount++;
          return {
            'code': 200,
            'status': 'success',
            'data': {'state': 'STOPPED', 'position': 77.0},
          };
        });

        final controller = PlaybackQueueController(
          bridge: bridge,
          timerInterval: const Duration(milliseconds: 20),
          autoStartTimer: true,
        );
        addTearDown(controller.dispose);

        controller.play(tracks[0], contextQueue: tracks.sublist(0, 2));
        // Wait across multiple poll intervals while audio.play is still in flight.
        await Future<void>.delayed(const Duration(milliseconds: 70));

        expect(pollCount, equals(0));
        expect(controller.positionNotifier.value, equals(Duration.zero));
        expect(controller.isPlaying, isTrue);

        // Now complete audio.play and switch audio.get_state to PLAYING.
        bridge.onCommand('audio.get_state', (_) {
          pollCount++;
          return {
            'code': 200,
            'status': 'success',
            'data': {'state': 'PLAYING', 'position': pollCount.toDouble()},
          };
        });
        playCompleter.complete({
          'code': 200,
          'status': 'success',
          'data': {'state': 'PLAYING', 'position': 0.0},
        });
        await Future<void>.delayed(const Duration(milliseconds: 70));

        expect(controller.isPlaying, isTrue);
        expect(pollCount, greaterThanOrEqualTo(2));
      },
    );

    test(
      'discards stale audio.get_state PLAYING response after backend audio_state_changed PAUSED',
      () async {
        final firstPollCompleter = Completer<Map<String, dynamic>>();
        var pollCount = 0;
        bridge.onCommand('audio.get_state', (_) {
          pollCount++;
          if (pollCount == 1) {
            return firstPollCompleter.future;
          }
          return {
            'code': 200,
            'status': 'success',
            'data': {'state': 'PLAYING', 'position': 99.0},
          };
        });

        final controller = PlaybackQueueController(
          bridge: bridge,
          timerInterval: const Duration(milliseconds: 20),
          autoStartTimer: true,
        );
        addTearDown(controller.dispose);

        controller.play(tracks[0], contextQueue: tracks.sublist(0, 2));
        await Future<void>.delayed(const Duration(milliseconds: 35));
        expect(pollCount, equals(1));

        // Backend emits PAUSED while the poll is still in flight.
        bridge.emitEvent({
          'event': 'audio_state_changed',
          'data': {'state': 'PAUSED', 'position': 10.0},
        });
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(controller.isPlaying, isFalse);

        // Stale PLAYING poll resolves after PAUSED event.
        firstPollCompleter.complete({
          'code': 200,
          'status': 'success',
          'data': {'state': 'PLAYING', 'position': 9.5},
        });
        await Future<void>.delayed(const Duration(milliseconds: 70));

        expect(controller.isPlaying, isFalse);
        expect(
          controller.positionNotifier.value,
          equals(const Duration(seconds: 10)),
        );
        expect(pollCount, equals(1));
      },
    );

    test(
      'ignores delayed audio_state_changed PLAYING when currentTrack is null after clearQueue',
      () async {
        final stopCompleter = Completer<Map<String, dynamic>>();
        bridge.onCommand('audio.stop', (_) => stopCompleter.future);

        final controller = PlaybackQueueController(
          bridge: bridge,
          timerInterval: const Duration(milliseconds: 20),
          autoStartTimer: true,
        );
        addTearDown(controller.dispose);

        controller.play(tracks[0], contextQueue: tracks.sublist(0, 2));
        controller.clearQueue();

        bridge.emitEvent({
          'event': 'audio_state_changed',
          'data': {'state': 'PLAYING', 'position': 3.0},
        });
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(controller.isPlaying, isFalse);
        expect(controller.currentTrack, isNull);
        expect(controller.positionNotifier.value, equals(Duration.zero));
      },
    );

    test(
      'ignores stale audio_ended event while manual audio.play is in flight',
      () async {
        final playCompleter = Completer<Map<String, dynamic>>();
        bridge.onCommand('audio.play', (_) => playCompleter.future);
        bridge.onCommand('audio.get_state', (_) {
          return {
            'code': 200,
            'status': 'success',
            'data': {'state': 'PLAYING', 'position': 1.0},
          };
        });

        final controller = PlaybackQueueController(
          bridge: bridge,
          timerInterval: const Duration(milliseconds: 20),
          autoStartTimer: true,
        );
        addTearDown(controller.dispose);

        // Play the last track in a 2-track queue.
        controller.play(tracks[1], contextQueue: tracks.sublist(0, 2));
        expect(controller.currentIndex, equals(1));

        // Stale audio_ended from outgoing track arrives while audio.play is in flight.
        bridge.emitEvent({
          'event': 'audio_ended',
          'data': {'state': 'STOPPED', 'position': 0.0},
        });
        await Future<void>.delayed(const Duration(milliseconds: 10));

        expect(controller.isPlaying, isTrue);
        expect(controller.currentIndex, equals(1));

        playCompleter.complete({
          'code': 200,
          'status': 'success',
          'data': {'state': 'PLAYING', 'position': 0.0},
        });
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(controller.isPlaying, isTrue);
        expect(controller.currentIndex, equals(1));
      },
    );

    test(
      'ignores delayed audio_track_changed and audio_state_changed PAUSED when currentTrack is null',
      () async {
        final stopCompleter = Completer<Map<String, dynamic>>();
        bridge.onCommand('audio.stop', (_) => stopCompleter.future);

        var playCalls = 0;
        var resumeCalls = 0;
        bridge.onCommand('audio.play', (_) {
          playCalls++;
          return {
            'code': 200,
            'status': 'success',
            'data': {'state': 'PLAYING', 'position': 0.0},
          };
        });
        bridge.onCommand('audio.resume', (_) {
          resumeCalls++;
          return {
            'code': 200,
            'status': 'success',
            'data': {'state': 'PLAYING', 'position': 0.0},
          };
        });

        final controller = PlaybackQueueController(
          bridge: bridge,
          autoStartTimer: false,
        );
        addTearDown(controller.dispose);

        controller.play(tracks[0], contextQueue: tracks.sublist(0, 2));
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(playCalls, equals(1));

        controller.clearQueue();
        expect(controller.currentTrack, isNull);

        // Delayed audio_track_changed after clearQueue must not flip isPlaying to true.
        bridge.emitEvent({
          'event': 'audio_track_changed',
          'data': {'state': 'PLAYING', 'position': 2.0},
        });
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(controller.isPlaying, isFalse);
        expect(controller.currentTrack, isNull);
        expect(controller.positionNotifier.value, equals(Duration.zero));

        // Delayed audio_state_changed PAUSED after clearQueue must not poison _backendState or position.
        bridge.emitEvent({
          'event': 'audio_state_changed',
          'data': {'state': 'PAUSED', 'position': 15.0},
        });
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(controller.isPlaying, isFalse);
        expect(controller.positionNotifier.value, equals(Duration.zero));

        // Adding a new track and resuming must dispatch audio.play (not audio.resume).
        controller.addToQueue(tracks[1]);
        controller.resume();
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(playCalls, equals(2));
        expect(resumeCalls, equals(0));
      },
    );

    test(
      'M11-UI: audio_track_changed reconciles file_path after queue mutation near gapless boundary',
      () async {
        final controller = PlaybackQueueController(
          bridge: bridge,
          autoStartTimer: false,
        );
        addTearDown(controller.dispose);

        // Start playing tracks[0] with [tracks[0], tracks[1], tracks[2]]
        controller.play(tracks[0], contextQueue: tracks.sublist(0, 3));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(controller.currentIndex, equals(0));

        // Backend preloaded tracks[1]. Mutate queue before gapless boundary by
        // inserting tracks[3] right after currentIndex, pushing tracks[1] to index 2.
        controller.playNext(tracks[3]);
        expect(controller.queue[1].id, equals(tracks[3].id));
        expect(controller.queue[2].id, equals(tracks[1].id));

        bridge.emitEvent({
          'event': 'audio_track_changed',
          'data': {
            'state': 'PLAYING',
            'position': 0.0,
            'file_path': '/cas/objects/${tracks[1].pcmHash}.flac',
          },
        });
        await Future<void>.delayed(const Duration(milliseconds: 20));

        // Reconciled to index 2 (tracks[1]), NOT blindly index 1 (tracks[3]).
        expect(controller.currentIndex, equals(2));
        expect(controller.currentTrack?.id, equals(tracks[1].id));
        expect(controller.isPlaying, isTrue);
      },
    );

    test(
      'M11-UI: audio_error transitions to stopped/error state and resume recovers via audio.play',
      () async {
        String? reportedError;
        var playCalls = 0;
        var resumeCalls = 0;
        bridge.onCommand('audio.play', (params) {
          playCalls++;
          return {
            'code': 200,
            'status': 'success',
            'data': {
              'state': 'PLAYING',
              'position': 0.0,
              'file_path': '/mock/cas/${params['track_id']}.flac',
            },
          };
        });
        bridge.onCommand('audio.resume', (_) {
          resumeCalls++;
          return {
            'code': 200,
            'status': 'success',
            'data': {'state': 'PLAYING', 'position': 0.0},
          };
        });

        final controller = PlaybackQueueController(
          bridge: bridge,
          autoStartTimer: false,
          onPlaybackError: (msg) => reportedError = msg,
        );
        addTearDown(controller.dispose);

        controller.play(tracks[0], contextQueue: tracks.sublist(0, 2));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(controller.isPlaying, isTrue);
        expect(playCalls, equals(1));

        bridge.emitEvent({
          'event': 'audio_error',
          'data': {'message': 'Decoder read failure'},
        });
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(controller.isPlaying, isFalse);
        expect(controller.lastError, equals('Decoder read failure'));
        expect(reportedError, equals('Decoder read failure'));

        // Resuming after error should re-dispatch audio.play (not audio.resume)
        controller.resume();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(playCalls, equals(2));
        expect(resumeCalls, equals(0));
        expect(controller.isPlaying, isTrue);
        expect(controller.lastError, isNull);
      },
    );

    test(
      'M12: removing current track while paused sends audio.stop so resume plays new track',
      () async {
        final commands = <String>[];
        final playedTrackIds = <String>[];
        bridge.onCommand('audio.play', (params) {
          commands.add('audio.play');
          playedTrackIds.add(params['track_id']?.toString() ?? '');
          return {
            'code': 200,
            'status': 'success',
            'data': {'state': 'PLAYING', 'position': 0.0},
          };
        });
        bridge.onCommand('audio.pause', (_) {
          commands.add('audio.pause');
          return {
            'code': 200,
            'status': 'success',
            'data': {'state': 'PAUSED', 'position': 10.0},
          };
        });
        bridge.onCommand('audio.stop', (_) {
          commands.add('audio.stop');
          return {
            'code': 200,
            'status': 'success',
            'data': {'state': 'STOPPED', 'position': 0.0},
          };
        });
        bridge.onCommand('audio.resume', (_) {
          commands.add('audio.resume');
          return {
            'code': 200,
            'status': 'success',
            'data': {'state': 'PLAYING', 'position': 10.0},
          };
        });

        final controller = PlaybackQueueController(
          bridge: bridge,
          autoStartTimer: false,
        );
        addTearDown(controller.dispose);

        controller.play(tracks[0], contextQueue: tracks.sublist(0, 2));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        controller.pause();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(controller.isPlaying, isFalse);

        // Remove current (index 0) while paused; tracks[1] becomes new current.
        controller.removeFromQueue(0);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(controller.currentTrack?.id, equals(tracks[1].id));
        expect(commands, contains('audio.stop'));

        // Resume must dispatch audio.play for tracks[1], NOT audio.resume.
        controller.resume();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(commands.where((c) => c == 'audio.resume'), isEmpty);
        expect(playedTrackIds.last, equals(tracks[1].id));
      },
    );

    test(
      'M12: RepeatMode.one allows manual next/previous while audio_ended still repeats current track',
      () async {
        final playedTrackIds = <String>[];
        bridge.onCommand('audio.play', (params) {
          playedTrackIds.add(params['track_id']?.toString() ?? '');
          return {
            'code': 200,
            'status': 'success',
            'data': {'state': 'PLAYING', 'position': 0.0},
          };
        });

        final controller = PlaybackQueueController(
          bridge: bridge,
          autoStartTimer: false,
        );
        addTearDown(controller.dispose);

        controller.play(tracks[0], contextQueue: tracks.sublist(0, 2));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        controller.setRepeatMode(RepeatMode.one);

        // Automatic completion (audio_ended) repeats tracks[0]
        bridge.emitEvent({
          'event': 'audio_ended',
          'data': {'state': 'STOPPED'},
        });
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(controller.currentIndex, equals(0));
        expect(playedTrackIds.last, equals(tracks[0].id));

        // Manual next() advances to tracks[1]
        controller.next();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(controller.currentIndex, equals(1));
        expect(playedTrackIds.last, equals(tracks[1].id));

        // Manual previous() retreats back to tracks[0]
        controller.previous();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(controller.currentIndex, equals(0));
        expect(playedTrackIds.last, equals(tracks[0].id));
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

        final bridge = _createPlaybackStubBridge();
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
        bridge.emitEvent({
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

    test(
      'unresolved audio_track_changed does not force PLAYING or reset position while paused',
      () async {
        final bridge = _createPlaybackStubBridge();
        await bridge.initialize();
        addTearDown(bridge.dispose);
        final service = CoreMusicService(bridge: bridge);
        addTearDown(service.dispose);
        final tracks = await service.getTracks();

        final controller = PlaybackQueueController(
          bridge: bridge,
          autoStartTimer: false,
        );
        addTearDown(controller.dispose);

        controller.play(tracks[0], contextQueue: tracks.sublist(0, 2));
        await Future<void>.delayed(const Duration(milliseconds: 25));
        controller.seek(const Duration(seconds: 30));
        await Future<void>.delayed(const Duration(milliseconds: 25));
        controller.pause();
        await Future<void>.delayed(const Duration(milliseconds: 25));

        expect(controller.isPlaying, isFalse);
        expect(
          controller.positionNotifier.value,
          equals(const Duration(seconds: 30)),
        );

        bridge.emitEvent({
          'event': 'audio_track_changed',
          'data': {
            'file_path': '/cas/objects/removed/missing_track.flac',
            'duration': 200.0,
          },
        });
        await Future<void>.delayed(const Duration(milliseconds: 40));

        expect(controller.isPlaying, isFalse);
        expect(controller.currentIndex, equals(0));
        expect(controller.currentTrack?.id, equals(tracks[0].id));
        expect(
          controller.positionNotifier.value,
          equals(const Duration(seconds: 30)),
        );
      },
    );

    test(
      'unresolved audio_track_changed stops playback when backend confirms missing track is PLAYING',
      () async {
        final bridge = _createPlaybackStubBridge();
        await bridge.initialize();
        addTearDown(bridge.dispose);
        final service = CoreMusicService(bridge: bridge);
        addTearDown(service.dispose);
        final tracks = await service.getTracks();

        const missingPath = '/cas/objects/removed/gapless_missing.flac';
        var stopCount = 0;

        final controller = PlaybackQueueController(
          bridge: bridge,
          autoStartTimer: false,
        );
        addTearDown(controller.dispose);

        controller.play(tracks[0], contextQueue: tracks.sublist(0, 2));
        await Future<void>.delayed(const Duration(milliseconds: 25));
        controller.seek(const Duration(seconds: 30));
        await Future<void>.delayed(const Duration(milliseconds: 25));

        bridge.onCommand('audio.get_state', (_) async {
          return {
            'code': 200,
            'data': {
              'state': 'PLAYING',
              'file_path': missingPath,
              'position': 0.2,
              'duration': 180.0,
            },
          };
        });
        bridge.onCommand('audio.stop', (_) async {
          stopCount++;
          return {
            'code': 200,
            'data': {'state': 'STOPPED'},
          };
        });

        bridge.emitEvent({
          'event': 'audio_track_changed',
          'data': {'file_path': missingPath, 'duration': 180.0},
        });
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(controller.isPlaying, isFalse);
        expect(stopCount, greaterThanOrEqualTo(1));
      },
    );
  });
}
