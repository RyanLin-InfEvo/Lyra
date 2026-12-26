// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/core/bridge/lyra_bridge.dart';
import 'package:ui/core/repositories/asset_repository.dart';
import 'helpers/native_test_bridge.dart';
import 'helpers/stub_lyra_bridge.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/widgets/lyra_toast.dart';
import 'package:ui/features/models/asset.dart';
import 'package:ui/features/models/audio.dart';
import 'package:ui/features/models/audio_asset_selector.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/player/controllers/playback_queue_controller.dart';
import 'package:ui/features/services/core_music_service.dart';
import 'package:ui/features/shell/player_bar_version_picker.dart';

typedef _MockFamilyVersion = ({
  String pcmHash,
  int score,
  bool hasAsset,
  String filePath,
});

class _RecordingPlaybackBridge extends StubLyraBridge {
  final List<({String action, Map<String, dynamic> params})> calls = [];
  final List<Completer<Map<String, dynamic>>> pendingPlays = [];
  final Map<String, String> activePcmByTrack = {};
  final Map<String, List<_MockFamilyVersion>> familiesByTrack = {};
  bool deferPlays = false;
  bool echoStartPosition = false;
  Map<String, dynamic>? nextPlayError;
  Object? nextPlayException;

  String? _resolveFilePath(Map<String, dynamic> params) {
    final trackId = params['track_id']?.toString();
    if (trackId != null && familiesByTrack.containsKey(trackId)) {
      final family = familiesByTrack[trackId]!;
      final pinVersion = params['pin_version'] == true;
      if (pinVersion) {
        final activePcm = activePcmByTrack[trackId];
        for (final version in family) {
          if (version.pcmHash == activePcm) {
            return version.hasAsset ? version.filePath : null;
          }
        }
        return null;
      }
      final playable = family.where((v) => v.hasAsset).toList()
        ..sort((a, b) {
          final cmp = b.score.compareTo(a.score);
          if (cmp != 0) return cmp;
          return a.pcmHash.compareTo(b.pcmHash);
        });
      return playable.isEmpty ? null : playable.first.filePath;
    }
    return '/cas/${params['track_id'] ?? params['pcm_hash']}';
  }

  @override
  Future<Map<String, dynamic>> executeCommand(
    String action, [
    Map<String, dynamic>? params,
  ]) {
    final copy = params == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(params);
    calls.add((action: action, params: copy));
    if (action == 'audio.play') {
      final exception = nextPlayException;
      if (exception != null) {
        nextPlayException = null;
        return Future<Map<String, dynamic>>.error(exception);
      }
      final errorResponse = nextPlayError;
      if (errorResponse != null) {
        nextPlayError = null;
        return Future.value(errorResponse);
      }
      if (deferPlays) {
        final c = Completer<Map<String, dynamic>>();
        pendingPlays.add(c);
        return c.future;
      }
      final resolvedPath = _resolveFilePath(copy);
      if (resolvedPath == null) {
        return Future.value({
          'status': 'error',
          'code': 404,
          'error': {
            'type': 'AssetNotFound',
            'message': 'No physical audio file available',
          },
        });
      }
      final echoedPos = echoStartPosition
          ? ((copy['start_position'] as num?)?.toDouble() ?? 0.0)
          : 0.0;
      return Future.value({
        'status': 'ok',
        'code': 200,
        'data': {
          'state': 'PLAYING',
          'position': echoedPos,
          'file_path': resolvedPath,
        },
      });
    }
    if (action == 'audio.queue_next') {
      final hasTarget = copy['track_id'] != null || copy['pcm_hash'] != null;
      final resolvedPath = hasTarget ? _resolveFilePath(copy) : null;
      return Future.value({
        'status': 'ok',
        'code': 200,
        'data': {'next_file_path': ?resolvedPath},
      });
    }
    if (action == 'audio.seek' ||
        action == 'audio.pause' ||
        action == 'audio.resume' ||
        action == 'audio.stop') {
      return Future.value({'status': 'ok', 'code': 200, 'data': {}});
    }
    if (action == 'audio.get_state') {
      return Future.value({
        'status': 'ok',
        'code': 200,
        'data': {'state': 'STOPPED', 'position': 0.0},
      });
    }
    if (action == 'GetResourcePath') {
      final resolvedPath = _resolveFilePath(copy);
      return Future.value({
        'status': 'ok',
        'code': 200,
        'data': {'path': resolvedPath ?? '', 'mime_type': 'audio/flac'},
      });
    }
    return super.executeCommand(action, params);
  }
}

class _VersionPickerBridge extends StubLyraBridge {
  List<Map<String, dynamic>> versions;
  String? switchedTrackId;
  String? switchedPcmHash;
  Object? switchError;

  _VersionPickerBridge(this.versions);

  @override
  Future<Map<String, dynamic>> executeCommand(
    String action, [
    Map<String, dynamic>? params,
  ]) async {
    if (action == 'GetAudioVersions') {
      return {'status': 'ok', 'code': 200, 'data': versions};
    }
    if (action == 'UpdateTrack') {
      if (switchError != null) {
        throw switchError!;
      }
      switchedTrackId = params?['id']?.toString();
      switchedPcmHash = params?['pcm_hash']?.toString();
      return {
        'status': 'ok',
        'code': 200,
        'data': {
          'id': switchedTrackId,
          'title': 'Sample',
          'pcm_hash': switchedPcmHash,
        },
      };
    }
    return super.executeCommand(action, params);
  }
}

void _writeSilenceWav(
  File file, {
  required int sampleRate,
  required int channels,
  required int bitDepth,
  required int durationMs,
}) {
  final sampleCount = (sampleRate * durationMs) ~/ 1000;
  final bytesPerSample = bitDepth ~/ 8;
  final blockAlign = channels * bytesPerSample;
  final byteRate = sampleRate * blockAlign;
  final dataSize = sampleCount * blockAlign;
  final bytes = ByteData(44 + dataSize);

  void writeAscii(int offset, String value) {
    for (var i = 0; i < value.length; i++) {
      bytes.setUint8(offset + i, value.codeUnitAt(i));
    }
  }

  writeAscii(0, 'RIFF');
  bytes.setUint32(4, 36 + dataSize, Endian.little);
  writeAscii(8, 'WAVE');
  writeAscii(12, 'fmt ');
  bytes.setUint32(16, 16, Endian.little);
  bytes.setUint16(20, 1, Endian.little);
  bytes.setUint16(22, channels, Endian.little);
  bytes.setUint32(24, sampleRate, Endian.little);
  bytes.setUint32(28, byteRate, Endian.little);
  bytes.setUint16(32, blockAlign, Endian.little);
  bytes.setUint16(34, bitDepth, Endian.little);
  writeAscii(36, 'data');
  bytes.setUint32(40, dataSize, Endian.little);
  file.writeAsBytesSync(bytes.buffer.asUint8List());
}

Widget _wrap(Widget child, {LyraToastController? toastController}) {
  final notifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
  Widget body = Scaffold(body: Center(child: child));
  if (toastController != null) {
    body = LyraToastScope(controller: toastController, child: body);
  }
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
      child: body,
    ),
  );
}

void main() {
  test(
    'playing pcmHash switch reloads playback and clamps seek to shorter duration',
    () async {
      final bridge = _RecordingPlaybackBridge();
      addTearDown(bridge.dispose);
      final controller = PlaybackQueueController(
        bridge: bridge,
        autoStartTimer: false,
      );
      addTearDown(controller.dispose);

      const trackV1 = Track(
        id: 't-1',
        title: 'Track One',
        durationMs: 200000,
        pcmHash: 'pcm-v1',
      );
      controller.play(trackV1, contextQueue: const [trackV1]);
      await Future<void>.delayed(Duration.zero);

      controller.seek(const Duration(seconds: 150));
      bridge.calls.clear();

      // Switch to a shorter master (120s); seek must clamp to 120.0s.
      final trackV2 = trackV1.copyWith(pcmHash: 'pcm-v2', durationMs: 120000);
      controller.updateTrack(trackV2);
      await Future<void>.delayed(Duration.zero);

      expect(controller.isPlaying, isTrue);
      expect(controller.positionNotifier.value, const Duration(seconds: 120));
      final actions = bridge.calls.map((c) => c.action).toList();
      expect(actions.indexOf('audio.play'), isNonNegative);
      final seekCall = bridge.calls.firstWhere((c) => c.action == 'audio.seek');
      expect(seekCall.params['position'], closeTo(120.0, 0.01));
    },
  );

  test(
    'paused pcmHash switch stops stale backend buffer without auto-playing and seeks on resume',
    () async {
      final bridge = _RecordingPlaybackBridge();
      addTearDown(bridge.dispose);
      final controller = PlaybackQueueController(
        bridge: bridge,
        autoStartTimer: false,
      );
      addTearDown(controller.dispose);

      const trackV1 = Track(
        id: 't-1',
        title: 'Track One',
        durationMs: 200000,
        pcmHash: 'pcm-v1',
      );
      controller.play(trackV1, contextQueue: const [trackV1]);
      await Future<void>.delayed(Duration.zero);
      controller.seek(const Duration(seconds: 95));
      controller.pause();
      bridge.calls.clear();

      controller.updateTrack(
        trackV1.copyWith(pcmHash: 'pcm-v2', durationMs: 80000),
      );
      await Future<void>.delayed(Duration.zero);

      expect(controller.isPlaying, isFalse);
      expect(controller.positionNotifier.value, const Duration(seconds: 80));
      expect(bridge.calls.any((c) => c.action == 'audio.stop'), isTrue);
      expect(bridge.calls.any((c) => c.action == 'audio.play'), isFalse);

      bridge.calls.clear();
      controller.resume();
      await Future<void>.delayed(Duration.zero);

      expect(controller.isPlaying, isTrue);
      expect(bridge.calls.any((c) => c.action == 'audio.play'), isTrue);
      final seekCall = bridge.calls.firstWhere((c) => c.action == 'audio.seek');
      expect(seekCall.params['position'], closeTo(80.0, 0.01));
    },
  );

  test(
    'rapid pcmHash switches ignore superseded in-flight play responses',
    () async {
      final bridge = _RecordingPlaybackBridge();
      addTearDown(bridge.dispose);
      final controller = PlaybackQueueController(
        bridge: bridge,
        autoStartTimer: false,
      );
      addTearDown(controller.dispose);

      const t1 = Track(
        id: 't-1',
        title: 'Race',
        durationMs: 200000,
        pcmHash: 'pcm-1',
      );
      controller.play(t1, contextQueue: const [t1]);
      await Future<void>.delayed(Duration.zero);
      controller.seek(const Duration(seconds: 100));

      bridge.deferPlays = true;
      bridge.calls.clear();

      controller.updateTrack(t1.copyWith(pcmHash: 'pcm-2', durationMs: 180000));
      controller.updateTrack(t1.copyWith(pcmHash: 'pcm-3', durationMs: 60000));
      expect(bridge.pendingPlays.length, 2);

      // Complete stale first switch first: must not trigger seek.
      bridge.pendingPlays[0].complete({
        'status': 'ok',
        'code': 200,
        'data': {'state': 'PLAYING', 'position': 0.0},
      });
      await Future<void>.delayed(Duration.zero);
      expect(bridge.calls.where((c) => c.action == 'audio.seek'), isEmpty);

      // Complete latest switch: seeks to clamped 60s.
      bridge.pendingPlays[1].complete({
        'status': 'ok',
        'code': 200,
        'data': {'state': 'PLAYING', 'position': 0.0},
      });
      await Future<void>.delayed(Duration.zero);
      final seeks = bridge.calls
          .where((c) => c.action == 'audio.seek')
          .toList();
      expect(seeks.length, 1);
      expect(seeks.single.params['position'], closeTo(60.0, 0.01));
    },
  );

  test(
    'updating next queued track pcmHash forces audio.queue_next refresh',
    () async {
      final bridge = _RecordingPlaybackBridge();
      addTearDown(bridge.dispose);
      final controller = PlaybackQueueController(
        bridge: bridge,
        autoStartTimer: false,
      );
      addTearDown(controller.dispose);

      const t1 = Track(
        id: 't-1',
        title: 'First',
        durationMs: 180000,
        pcmHash: 'pcm-1',
      );
      const t2 = Track(
        id: 't-2',
        title: 'Second',
        durationMs: 180000,
        pcmHash: 'pcm-2a',
      );
      controller.play(t1, contextQueue: const [t1, t2]);
      await Future<void>.delayed(Duration.zero);
      bridge.calls.clear();

      controller.updateTrack(t2.copyWith(pcmHash: 'pcm-2b'));
      await Future<void>.delayed(Duration.zero);

      expect(
        bridge.calls.any(
          (c) =>
              c.action == 'audio.queue_next' && c.params['track_id'] == 't-2',
        ),
        isTrue,
      );
      expect(bridge.calls.any((c) => c.action == 'audio.play'), isFalse);
    },
  );

  testWidgets(
    'PlayerBarVersionPicker stays hidden for single-version track and switches when multiple exist',
    (tester) async {
      final singleBridge = _VersionPickerBridge([
        {
          'pcm_hash': 'pcm-master',
          'parent_hash': '',
          'bit_depth': 24,
          'sample_rate': 96000,
          'duration_ms': 180000.0,
          'assets': [
            {'file_hash': 'f1', 'mime_type': 'audio/flac', 'file_size': 50000},
          ],
        },
      ]);
      addTearDown(singleBridge.dispose);
      const track = Track(id: 't-1', title: 'Song', pcmHash: 'pcm-master');

      await tester.pumpWidget(
        _wrap(
          PlayerBarVersionPicker(
            track: track,
            musicService: CoreMusicService(bridge: singleBridge),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('player_bar_version_picker')), findsNothing);

      final multiBridge = _VersionPickerBridge([
        {
          'pcm_hash': 'pcm-master',
          'parent_hash': '',
          'bit_depth': 24,
          'sample_rate': 96000,
          'duration_ms': 180000.0,
          'quality_score': 95,
          'assets': [
            {'file_hash': 'f1', 'mime_type': 'audio/wav', 'file_size': 90000},
          ],
        },
        {
          'pcm_hash': 'pcm-cd',
          'parent_hash': 'pcm-master',
          'bit_depth': 16,
          'sample_rate': 44100,
          'duration_ms': 179000.0,
          'quality_score': 80,
          'assets': [
            {'file_hash': 'f2', 'mime_type': 'audio/flac', 'file_size': 30000},
          ],
        },
      ]);
      addTearDown(multiBridge.dispose);
      Audio? selected;

      await tester.pumpWidget(
        _wrap(
          PlayerBarVersionPicker(
            track: track,
            musicService: CoreMusicService(bridge: multiBridge),
            onVersionSelected: (audio) => selected = audio,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final trigger = find.byKey(const Key('player_bar_version_picker')).first;
      expect(trigger, findsOneWidget);

      await tester.tap(trigger);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('player_bar_version_option_pcm-cd')),
      );
      await tester.pumpAndSettle();

      expect(multiBridge.switchedTrackId, 't-1');
      expect(multiBridge.switchedPcmHash, 'pcm-cd');
      expect(selected?.pcmHash, 'pcm-cd');
    },
  );

  test('sortAssetsByPreference ranks WAV ahead of FLAC deterministically', () {
    final flac = Asset(
      fileHash: 'aaa',
      mimeType: 'audio/flac',
      fileSize: 500,
      createdAt: DateTime.utc(2026),
    );
    final wav = Asset(
      fileHash: 'zzz',
      mimeType: 'audio/wav',
      fileSize: 400,
      createdAt: DateTime.utc(2026),
    );
    final sorted = sortAssetsByPreference([flac, wav]);
    expect(sorted.map((a) => a.fileHash).toList(), ['zzz', 'aaa']);
    final audio = Audio(pcmHash: 'p', assets: [flac, wav]);
    expect(deriveAudioShortFormat(audio), 'WAV');

    final dsf = Asset(
      fileHash: 'd1',
      mimeType: 'audio/x-dsf',
      fileSize: 100,
      createdAt: DateTime.utc(2026),
    );
    final dff = Asset(
      fileHash: 'd2',
      mimeType: 'audio/x-dff',
      fileSize: 100,
      createdAt: DateTime.utc(2026),
    );
    final dsd = Asset(
      fileHash: 'd3',
      mimeType: 'audio/dsd',
      fileSize: 100,
      createdAt: DateTime.utc(2026),
    );
    expect(deriveAudioShortFormat(Audio(pcmHash: 'p1', assets: [dsf])), 'DSF');
    expect(deriveAudioShortFormat(Audio(pcmHash: 'p2', assets: [dff])), 'DFF');
    expect(deriveAudioShortFormat(Audio(pcmHash: 'p3', assets: [dsd])), 'DSD');
  });

  test(
    'audio.play and audio.queue_next pin active version and skip redundant seek when start_position is honored',
    () async {
      final bridge = _RecordingPlaybackBridge()..echoStartPosition = true;
      addTearDown(bridge.dispose);
      bridge.familiesByTrack['t-1'] = const [
        (
          pcmHash: 'pcm-master',
          score: 99,
          hasAsset: true,
          filePath: '/cas/master.flac',
        ),
        (
          pcmHash: 'pcm-child',
          score: 80,
          hasAsset: true,
          filePath: '/cas/child.wav',
        ),
      ];
      bridge.activePcmByTrack['t-1'] = 'pcm-child';

      // Without pin_version, recording bridge arbitrates to the higher-scored master.
      final unpinned = await bridge.executeCommand('audio.play', {
        'track_id': 't-1',
      });
      expect((unpinned['data'] as Map)['file_path'], '/cas/master.flac');
      bridge.calls.clear();

      final controller = PlaybackQueueController(
        bridge: bridge,
        autoStartTimer: false,
      );
      addTearDown(controller.dispose);

      const t1 = Track(
        id: 't-1',
        title: 'Track One',
        durationMs: 200000,
        pcmHash: 'pcm-master',
      );
      const t2 = Track(
        id: 't-2',
        title: 'Track Two',
        durationMs: 180000,
        pcmHash: 'pcm-2',
      );
      bridge.activePcmByTrack['t-1'] = 'pcm-master';
      controller.play(t1, contextQueue: const [t1, t2]);
      await Future<void>.delayed(Duration.zero);

      final initialPlay = bridge.calls.firstWhere(
        (c) => c.action == 'audio.play',
      );
      expect(initialPlay.params['track_id'], 't-1');
      expect(initialPlay.params['pin_version'], isTrue);
      final initialNext = bridge.calls.firstWhere(
        (c) => c.action == 'audio.queue_next',
      );
      expect(initialNext.params['track_id'], 't-2');
      expect(initialNext.params['pin_version'], isTrue);

      controller.seek(const Duration(seconds: 75));
      bridge.calls.clear();
      bridge.activePcmByTrack['t-1'] = 'pcm-child';
      controller.updateTrack(
        t1.copyWith(pcmHash: 'pcm-child', durationMs: 150000),
      );
      await Future<void>.delayed(Duration.zero);

      final switchPlay = bridge.calls.firstWhere(
        (c) => c.action == 'audio.play',
      );
      expect(switchPlay.params['pin_version'], isTrue);
      expect(switchPlay.params['start_position'], closeTo(75.0, 0.01));
      expect(bridge.calls.where((c) => c.action == 'audio.seek'), isEmpty);
    },
  );

  test(
    'Core arbitrates unpinned track resolution, honors pin_version, and syncs Track.duration',
    () async {
      final native = await NativeTestBridge.create();
      addTearDown(native.dispose);

      final masterFile = File('${native.tempDir.path}/master_96_24.wav');
      final derivedFile = File('${native.tempDir.path}/derived_44_16.wav');
      final hiResFile = File('${native.tempDir.path}/derived_48_24.wav');
      _writeSilenceWav(
        masterFile,
        sampleRate: 96000,
        channels: 2,
        bitDepth: 24,
        durationMs: 1000,
      );
      _writeSilenceWav(
        derivedFile,
        sampleRate: 44100,
        channels: 2,
        bitDepth: 16,
        durationMs: 1000,
      );
      _writeSilenceWav(
        hiResFile,
        sampleRate: 48000,
        channels: 2,
        bitDepth: 24,
        durationMs: 1500,
      );

      final masterIngest = await native.executeCommand('IngestAsset', {
        'source_path': masterFile.path,
      });
      final derivedIngest = await native.executeCommand('IngestAsset', {
        'source_path': derivedFile.path,
      });
      final hiResIngest = await native.executeCommand('IngestAsset', {
        'source_path': hiResFile.path,
      });

      final masterPcm =
          ((masterIngest['data'] as Map)['audio'] as Map)['pcm_hash'] as String;
      final derivedPcm =
          ((derivedIngest['data'] as Map)['audio'] as Map)['pcm_hash']
              as String;
      final hiResPcm =
          ((hiResIngest['data'] as Map)['audio'] as Map)['pcm_hash'] as String;

      await native.executeCommand('UpdateAudio', {
        'pcm_hash': derivedPcm,
        'parent_hash': masterPcm,
      });
      await native.executeCommand('UpdateAudio', {
        'pcm_hash': hiResPcm,
        'parent_hash': masterPcm,
      });

      final createdTrack = await native.executeCommand('CreateTrack', {
        'title': 'Star Arbitration Track',
        'pcm_hash': masterPcm,
        'duration': 1000,
      });
      final trackId = (createdTrack['data'] as Map)['id'] as String;

      final masterResource = await native.executeCommand('GetResourcePath', {
        'pcm_hash': masterPcm,
      });
      final masterPath = (masterResource['data'] as Map)['path'] as String;
      final derivedResource = await native.executeCommand('GetResourcePath', {
        'pcm_hash': derivedPcm,
      });
      final derivedPath = (derivedResource['data'] as Map)['path'] as String;
      expect(derivedPath, isNot(masterPath));

      await native.executeCommand('UpdateTrack', {
        'id': trackId,
        'pcm_hash': derivedPcm,
      });
      final unpinned = await native.executeCommand('GetResourcePath', {
        'track_id': trackId,
      });
      final unpinnedFalse = await native.executeCommand('GetResourcePath', {
        'track_id': trackId,
        'pin_version': false,
      });
      final pinned = await native.executeCommand('GetResourcePath', {
        'track_id': trackId,
        'pin_version': true,
      });
      expect((unpinned['data'] as Map)['path'], masterPath);
      expect((unpinnedFalse['data'] as Map)['path'], masterPath);
      expect((pinned['data'] as Map)['path'], derivedPath);

      // Switching pcm_hash to hiResPcm (duration 1.5s) syncs Track.duration to 1500ms.
      final updated = await native.executeCommand('UpdateTrack', {
        'id': trackId,
        'pcm_hash': hiResPcm,
      });
      expect(updated['data'], {'id': trackId});
      final refetched = await native.executeCommand('GetTrack', {
        'id': trackId,
      });
      expect((refetched['data'] as Map)['duration'], 1500);
    },
    skip: !NativeTestBridge.isAvailable ? 'liblyra_core.so not built' : false,
  );

  test(
    'AssetRepository.getResourcePath passes pin_version true for track targets',
    () async {
      final bridge = _RecordingPlaybackBridge();
      addTearDown(bridge.dispose);
      final repo = AssetRepository(bridge);

      await repo.getResourcePath('track', 'trk-001');
      final call = bridge.calls.firstWhere(
        (c) => c.action == 'GetResourcePath',
      );
      expect(call.params['track_id'], 'trk-001');
      expect(call.params['pin_version'], isTrue);
    },
  );

  test(
    'failed audio.play error response and exception update lastError and invoke onPlaybackError',
    () async {
      final bridge = _RecordingPlaybackBridge();
      addTearDown(bridge.dispose);
      final errors = <String>[];
      final controller = PlaybackQueueController(
        bridge: bridge,
        autoStartTimer: false,
        onPlaybackError: errors.add,
      );
      addTearDown(controller.dispose);

      const track = Track(
        id: 't-1',
        title: 'Track',
        durationMs: 120000,
        pcmHash: 'pcm-1',
      );
      bridge.nextPlayError = {
        'status': 'error',
        'code': 404,
        'error': {'type': 'AssetNotFound', 'message': 'Missing CAS blob'},
      };
      controller.play(track, contextQueue: const [track]);
      await Future<void>.delayed(Duration.zero);

      expect(controller.isPlaying, isFalse);
      expect(controller.lastError, 'Missing CAS blob');
      expect(errors, ['Missing CAS blob']);

      bridge.nextPlayException = const LyraBridgeException(
        'Decode stream failed',
        code: 500,
      );
      controller.play(track, contextQueue: const [track]);
      await Future<void>.delayed(Duration.zero);

      expect(controller.lastError, 'Decode stream failed');
      expect(errors, ['Missing CAS blob', 'Decode stream failed']);
    },
  );

  test(
    'late PAUSED bridge event after paused pcmHash switch does not hijack resume',
    () async {
      final bridge = _RecordingPlaybackBridge();
      addTearDown(bridge.dispose);
      final controller = PlaybackQueueController(
        bridge: bridge,
        autoStartTimer: false,
      );
      addTearDown(controller.dispose);

      const trackV1 = Track(
        id: 't-1',
        title: 'Track',
        durationMs: 200000,
        pcmHash: 'pcm-v1',
      );
      controller.play(trackV1, contextQueue: const [trackV1]);
      await Future<void>.delayed(Duration.zero);
      controller.seek(const Duration(seconds: 60));
      controller.pause();

      controller.updateTrack(
        trackV1.copyWith(pcmHash: 'pcm-v2', durationMs: 180000),
      );
      bridge.emitEvent({
        'event': 'audio_state_changed',
        'data': {'state': 'PAUSED', 'position': 12.0},
      });
      await Future<void>.delayed(Duration.zero);
      expect(controller.positionNotifier.value, const Duration(seconds: 60));

      bridge.calls.clear();
      controller.resume();
      await Future<void>.delayed(Duration.zero);
      expect(bridge.calls.any((c) => c.action == 'audio.play'), isTrue);
      expect(bridge.calls.any((c) => c.action == 'audio.resume'), isFalse);
    },
  );

  testWidgets(
    'PlayerBarVersionPicker disables 0-asset rows and surfaces switch errors via LyraToaster',
    (tester) async {
      final bridge =
          _VersionPickerBridge([
              {
                'pcm_hash': 'pcm-master',
                'parent_hash': '',
                'bit_depth': 24,
                'sample_rate': 96000,
                'duration_ms': 180000.0,
                'quality_score': 95,
                'assets': [
                  {
                    'file_hash': 'f1',
                    'mime_type': 'audio/flac',
                    'file_size': 90000,
                  },
                ],
              },
              {
                'pcm_hash': 'pcm-empty',
                'parent_hash': 'pcm-master',
                'bit_depth': 16,
                'sample_rate': 44100,
                'duration_ms': 180000.0,
                'quality_score': 70,
                'assets': <Map<String, dynamic>>[],
              },
              {
                'pcm_hash': 'pcm-fail',
                'parent_hash': 'pcm-master',
                'bit_depth': 16,
                'sample_rate': 48000,
                'duration_ms': 180000.0,
                'quality_score': 85,
                'assets': [
                  {
                    'file_hash': 'f2',
                    'mime_type': 'audio/wav',
                    'file_size': 60000,
                  },
                ],
              },
            ])
            ..switchError = const LyraBridgeException(
              'Target file locked',
              code: 500,
            );
      addTearDown(bridge.dispose);
      final toastController = LyraToastController(autoDismiss: false);
      addTearDown(toastController.dispose);
      const track = Track(id: 't-1', title: 'Song', pcmHash: 'pcm-master');

      await tester.pumpWidget(
        _wrap(
          PlayerBarVersionPicker(
            track: track,
            musicService: CoreMusicService(bridge: bridge),
          ),
          toastController: toastController,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('player_bar_version_picker')).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('No physical audio file available'), findsOneWidget);
      await tester.tap(
        find.byKey(const Key('player_bar_version_option_pcm-empty')),
      );
      await tester.pumpAndSettle();
      expect(bridge.switchedPcmHash, isNull);
      expect(toastController.toasts, isEmpty);

      await tester.tap(
        find.byKey(const Key('player_bar_version_option_pcm-fail')),
      );
      await tester.pumpAndSettle();
      expect(toastController.toasts, hasLength(1));
      expect(
        toastController.toasts.first.variant,
        LyraToastVariant.destructive,
      );
      expect(toastController.toasts.first.message, 'Target file locked');
    },
  );
}
