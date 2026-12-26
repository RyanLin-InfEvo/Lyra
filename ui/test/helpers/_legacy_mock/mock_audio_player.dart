// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:ui/features/cas_pool/models/engine_config.dart';

/// Resolved audio playback target inside [MockAudioPlayer].
class MockResolvedAudioTarget {
  final String filePath;
  final double durationSeconds;
  final String? pcmHash;

  const MockResolvedAudioTarget({
    required this.filePath,
    required this.durationSeconds,
    this.pcmHash,
  });
}

/// Callback invoked by [MockAudioPlayer] to emit Core-compatible events.
typedef MockAudioEventEmitter = void Function(Map<String, dynamic> event);

/// Pure Dart simulated audio transport state machine matching Core's
/// `AudioEngine` JSON state and event contracts.
///
/// Uses a single periodic [Timer] while playing and cancels it deterministically
/// on pause, stop, reset, or [dispose] so no pending timers leak in tests.
class MockAudioPlayer {
  final Duration tickInterval;
  final MockAudioEventEmitter _emitEvent;
  final EngineConfig Function() _getConfig;
  final String Function() _getOutputDeviceId;

  String _state = 'STOPPED';
  String _filePath = '';
  String _nextFilePath = '';
  double _nextDurationSeconds = 0.0;
  double _position = 0.0;
  double _duration = 0.0;
  double _volume = 1.0;

  Timer? _timer;
  bool _disposed = false;

  MockAudioPlayer({
    required MockAudioEventEmitter emitEvent,
    required EngineConfig Function() getConfig,
    required String Function() getOutputDeviceId,
    this.tickInterval = const Duration(milliseconds: 250),
  }) : _emitEvent = emitEvent,
       _getConfig = getConfig,
       _getOutputDeviceId = getOutputDeviceId;

  String get state => _state;
  String get filePath => _filePath;
  String get nextFilePath => _nextFilePath;
  double get position => _position;
  double get duration => _duration;
  double get volume => _volume;
  bool get hasActiveTimer => _timer?.isActive ?? false;

  /// Builds the exact 10-field Core `AudioEngine::get_state_json()` payload.
  Map<String, dynamic> getStateJson() {
    final cfg = _getConfig();
    return {
      'state': _state,
      'file_path': _filePath,
      'next_file_path': _nextFilePath,
      'device_id': _getOutputDeviceId(),
      'position': _position,
      'duration': _duration,
      'volume': _volume,
      'buffer_size_frames': cfg.audio.bufferSizeFrames,
      'exclusive_mode': cfg.audio.exclusiveMode,
      'exclusive_mode_active': cfg.audio.exclusiveMode && _state == 'PLAYING',
    };
  }

  /// Starts playback of [target] at optional [startPositionSeconds].
  ///
  /// Clears any previously queued next track, matching Core `AudioEngine::play`.
  Map<String, dynamic> play(
    MockResolvedAudioTarget target, {
    double startPositionSeconds = 0.0,
  }) {
    _cancelTimer();
    _filePath = target.filePath;
    _nextFilePath = '';
    _nextDurationSeconds = 0.0;
    _duration = target.durationSeconds > 0 ? target.durationSeconds : 180.0;
    _position = startPositionSeconds.clamp(0.0, _duration).toDouble();
    _state = 'PLAYING';
    _startTimer();
    _emit('audio_state_changed');
    return getStateJson();
  }

  /// Pauses playback. Returns `false` if not currently `PLAYING`.
  bool pause() {
    if (_state != 'PLAYING') {
      return false;
    }
    _cancelTimer();
    _state = 'PAUSED';
    _emit('audio_state_changed');
    return true;
  }

  /// Resumes playback. Returns `false` if not currently `PAUSED`.
  bool resume() {
    if (_state != 'PAUSED') {
      return false;
    }
    _state = 'PLAYING';
    _startTimer();
    _emit('audio_state_changed');
    return true;
  }

  /// Seeks to [positionSeconds] (absolute or relative).
  /// Returns `false` if currently `STOPPED` or no active file.
  bool seek(double positionSeconds, {bool relative = false}) {
    if (_state == 'STOPPED' || _filePath.isEmpty) {
      return false;
    }
    final target = relative ? _position + positionSeconds : positionSeconds;
    if (_duration > 0) {
      _position = target.clamp(0.0, _duration).toDouble();
    } else {
      _position = math.max(0.0, target);
    }
    _emit('audio_seek');
    return true;
  }

  /// Stops playback and resets transport state.
  Map<String, dynamic> stop() {
    _cancelTimer();
    _state = 'STOPPED';
    _filePath = '';
    _nextFilePath = '';
    _nextDurationSeconds = 0.0;
    _position = 0.0;
    _duration = 0.0;
    _emit('audio_state_changed');
    return getStateJson();
  }

  /// Updates playback volume (`0.0..1.0`) and emits `audio_volume_changed`.
  Map<String, dynamic> setVolume(double volume) {
    _volume = volume.clamp(0.0, 1.0).toDouble();
    _emit('audio_volume_changed');
    return getStateJson();
  }

  /// Queues the next track for gapless transition, or clears queue when `null`.
  Map<String, dynamic> queueNext(MockResolvedAudioTarget? target) {
    if (target == null || target.filePath.isEmpty) {
      _nextFilePath = '';
      _nextDurationSeconds = 0.0;
      return {'next_file_path': '', 'queued': false};
    }
    _nextFilePath = target.filePath;
    _nextDurationSeconds = target.durationSeconds > 0
        ? target.durationSeconds
        : 180.0;
    return {'next_file_path': _nextFilePath, 'queued': true};
  }

  /// Advances playback by [elapsed]. Useful both for timer ticks and
  /// deterministic unit testing without wall-clock flakiness.
  void advance(Duration elapsed) {
    if (_disposed || _state != 'PLAYING') {
      return;
    }
    final deltaSeconds =
        elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    if (deltaSeconds <= 0) {
      return;
    }
    _position += deltaSeconds;

    if (_duration > 0 && _position >= _duration) {
      if (_nextFilePath.isNotEmpty) {
        _filePath = _nextFilePath;
        _duration = _nextDurationSeconds > 0 ? _nextDurationSeconds : 180.0;
        _nextFilePath = '';
        _nextDurationSeconds = 0.0;
        _position = 0.0;
        _emit('audio_track_changed');
      } else {
        _cancelTimer();
        _position = _duration;
        _state = 'STOPPED';
        _emit('audio_ended');
      }
    }
  }

  /// Generates deterministic musical waveform peaks and RMS arrays matching
  /// Core `audio.get_waveform` schema (`peaks: [[min, max], ...]`, `rms: [...]`).
  static Map<String, dynamic> generateWaveform({
    required String pcmHash,
    required int points,
  }) {
    int seed = 5381;
    for (int i = 0; i < pcmHash.length; i++) {
      seed = ((seed << 5) + seed + pcmHash.codeUnitAt(i)) & 0x7FFFFFFF;
    }
    final rng = math.Random(seed);

    final peaks = <List<double>>[];
    final rmsList = <double>[];

    for (int i = 0; i < points; i++) {
      final double t = points > 1 ? i / (points - 1) : 0.0;
      double energy;
      if (t < 0.12) {
        energy = 0.15 + 0.25 * (t / 0.12);
      } else if (t < 0.35) {
        final subT = (t - 0.12) / (0.35 - 0.12);
        energy = 0.45 + 0.15 * math.sin(subT * math.pi * 3);
      } else if (t < 0.52) {
        final subT = (t - 0.35) / (0.52 - 0.35);
        energy = 0.75 + 0.18 * math.sin(subT * math.pi * 4);
      } else if (t < 0.68) {
        final subT = (t - 0.52) / (0.68 - 0.52);
        energy = 0.38 + 0.12 * math.cos(subT * math.pi * 2);
      } else if (t < 0.88) {
        final subT = (t - 0.68) / (0.88 - 0.68);
        energy = 0.85 + 0.14 * math.sin(subT * math.pi * 5);
      } else {
        final subT = (t - 0.88) / (1.0 - 0.88);
        energy = (1.0 - subT) * 0.85 + 0.05;
      }

      final beatPulse = 0.85 + 0.15 * math.sin(t * points * 0.75);
      final noise = 0.90 + 0.20 * rng.nextDouble();
      final currentAmp = (energy * beatPulse * noise).clamp(0.05, 1.0);
      final rms = (currentAmp * 0.70 + 0.04).clamp(0.02, 0.95);
      final posSkew = 0.92 + 0.16 * rng.nextDouble();
      final negSkew = 0.92 + 0.16 * rng.nextDouble();
      final maxPeak = (currentAmp * posSkew).clamp(0.08, 1.0);
      final minPeak = (-currentAmp * negSkew).clamp(-1.0, -0.08);

      peaks.add([minPeak, maxPeak]);
      rmsList.add(rms);
    }

    return {
      'pcm_hash': pcmHash,
      'points': points,
      'peaks': peaks,
      'rms': rmsList,
    };
  }

  /// Resets player back to initial stopped state and cancels any active timer.
  void reset() {
    _cancelTimer();
    _state = 'STOPPED';
    _filePath = '';
    _nextFilePath = '';
    _nextDurationSeconds = 0.0;
    _position = 0.0;
    _duration = 0.0;
    _volume = 1.0;
  }

  /// Disposes the player and cancels any active timer.
  void dispose() {
    _disposed = true;
    _cancelTimer();
  }

  void _startTimer() {
    if (_disposed || tickInterval <= Duration.zero) {
      return;
    }
    _cancelTimer();
    _timer = Timer.periodic(tickInterval, (_) {
      advance(tickInterval);
    });
  }

  void _cancelTimer() {
    _timer?.cancel();
    _timer = null;
  }

  void _emit(String eventName) {
    if (_disposed) return;
    _emitEvent({'event': eventName, 'data': getStateJson()});
  }
}
