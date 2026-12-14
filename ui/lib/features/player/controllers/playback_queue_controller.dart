// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../../core/bridge/lyra_bridge.dart';
import '../../models/track.dart';

/// Playback repeat modes for the audio queue.
enum RepeatMode {
  /// Playback stops when the queue reaches the end.
  off,

  /// The entire queue repeats from the beginning when it reaches the end.
  all,

  /// The current track repeats indefinitely.
  one,
}

/// Represents an entry in the playback queue with a stable unique [id] and [track].
class QueueItem {
  final String id;
  final Track track;

  const QueueItem({required this.id, required this.track});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is QueueItem &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          track == other.track;

  @override
  int get hashCode => Object.hash(id, track);
}

/// Controller managing audio playback queue state, transport controls, and position progression.
class PlaybackQueueController extends ChangeNotifier {
  final LyraBridge? _bridge;
  final Duration timerInterval;
  final Random _random;
  final bool autoStartTimer;
  final ValueChanged<double>? onVolumeChanged;
  final ValueChanged<String>? onDeviceUnavailable;
  final ValueChanged<String>? onPlaybackError;

  final List<Track> _queue = [];
  final List<String> _queueItemIds = [];
  int _nextQueueItemId = 0;

  int _currentIndex = -1;
  bool _isPlaying = false;
  bool _shuffleMode = false;
  RepeatMode _repeatMode = RepeatMode.off;
  final ValueNotifier<Duration> _positionNotifier = ValueNotifier<Duration>(
    Duration.zero,
  );
  Timer? _playbackTimer;
  Timer? _positionPollTimer;
  bool _isPollingState = false;
  StreamSubscription<Map<String, dynamic>>? _eventSubscription;
  String _backendState = 'STOPPED';
  Duration? _pendingResumeSeek;
  String? _lastError;
  int _playSequence = 0;
  int _transportGeneration = 0;
  int _userSeekGeneration = 0;
  bool _isPlayDispatchInFlight = false;
  String? _lastQueuedNextKey;
  final Map<String, String> _filePathToTrackKey = {};
  bool _isDisposed = false;

  List<int> _shuffledOrder = [];
  int _shuffledCurrentIndex = 0;

  PlaybackQueueController({
    LyraBridge? bridge,
    this.timerInterval = const Duration(milliseconds: 200),
    Random? random,
    this.autoStartTimer = true,
    this.onVolumeChanged,
    this.onDeviceUnavailable,
    this.onPlaybackError,
  }) : _bridge = bridge,
       _random = random ?? Random() {
    if (_bridge != null) {
      _eventSubscription = _bridge.events.listen(_onBridgeEvent);
    }
  }

  String _generateQueueItemId() => 'qi_${_nextQueueItemId++}';

  /// Unmodifiable view of the current playback queue.
  List<Track> get queue => List.unmodifiable(_queue);

  /// Stable unique IDs for each item currently in [queue].
  List<String> get queueItemIds => List.unmodifiable(_queueItemIds);

  /// Queue items with stable identities for list rendering and animations.
  List<QueueItem> get queueItems => List.unmodifiable(
    List.generate(
      _queue.length,
      (i) => QueueItem(
        id: i < _queueItemIds.length ? _queueItemIds[i] : 'qi_$i',
        track: _queue[i],
      ),
    ),
  );

  /// Index of the currently active track in [queue], or -1 if none.
  int get currentIndex => _currentIndex;

  /// The currently active [Track], or null if none is selected.
  Track? get currentTrack =>
      (_currentIndex >= 0 && _currentIndex < _queue.length)
      ? _queue[_currentIndex]
      : null;

  /// Whether audio is currently actively playing.
  bool get isPlaying => _isPlaying;

  /// Last playback error message emitted by the audio backend, if any.
  String? get lastError => _lastError;

  /// Whether shuffle playback order is active.
  bool get shuffleMode => _shuffleMode;

  /// Shuffled order indices (for testing and verification).
  @visibleForTesting
  List<int> get shuffledOrder => List.unmodifiable(_shuffledOrder);

  /// Current index in shuffled order (for testing and verification).
  @visibleForTesting
  int get shuffledCurrentIndex => _shuffledCurrentIndex;

  /// Current repeat mode.
  RepeatMode get repeatMode => _repeatMode;

  /// High-frequency position notifier for audio scrubbers.
  ValueNotifier<Duration> get positionNotifier => _positionNotifier;

  /// Total duration of the current track, or [Duration.zero] if none.
  Duration get duration => currentTrack?.duration ?? Duration.zero;

  /// Plays [track], optionally populating the queue with [contextQueue].
  void play(Track track, {List<Track>? contextQueue}) {
    if (contextQueue != null && contextQueue.isNotEmpty) {
      _queue
        ..clear()
        ..addAll(contextQueue);
      _queueItemIds
        ..clear()
        ..addAll(List.generate(_queue.length, (_) => _generateQueueItemId()));
      final idx = _queue.indexOf(track);
      if (idx != -1) {
        _currentIndex = idx;
      } else {
        final idIdx = _queue.indexWhere((t) => t.id == track.id);
        if (idIdx != -1) {
          _currentIndex = idIdx;
        } else {
          _queue.insert(0, track);
          _queueItemIds.insert(0, _generateQueueItemId());
          _currentIndex = 0;
        }
      }
    } else {
      final idx = _queue.indexOf(track);
      if (idx != -1) {
        _currentIndex = idx;
      } else {
        final idIdx = _queue.indexWhere((t) => t.id == track.id);
        if (idIdx != -1) {
          _currentIndex = idIdx;
        } else {
          _queue
            ..clear()
            ..add(track);
          _queueItemIds
            ..clear()
            ..add(_generateQueueItemId());
          _currentIndex = 0;
        }
      }
    }

    _positionNotifier.value = Duration.zero;
    _lastError = null;
    _isPlaying = true;
    if (_shuffleMode) {
      _initShuffleOrder();
    }
    if (_bridge != null) {
      final active = currentTrack;
      if (active != null) {
        _dispatchPlay(active);
      }
      _startPositionPollTimer();
    } else {
      _startPlaybackTimer();
    }
    notifyListeners();
  }

  /// Plays the track at [index] in the queue, preserving existing queue IDs and shuffle order.
  void playQueueItem(int index) {
    if (index < 0 || index >= _queue.length) return;
    _currentIndex = index;
    if (_shuffleMode && _shuffledOrder.isNotEmpty) {
      final pos = _shuffledOrder.indexOf(index);
      if (pos != -1) {
        _shuffledCurrentIndex = pos;
      }
    }
    _positionNotifier.value = Duration.zero;
    _lastError = null;
    _isPlaying = true;
    if (_bridge != null) {
      final active = currentTrack;
      if (active != null) {
        _dispatchPlay(active);
      }
      _startPositionPollTimer();
    } else {
      _startPlaybackTimer();
    }
    notifyListeners();
  }

  /// Toggles between play and pause states.
  void togglePlay() {
    if (currentTrack == null) {
      if (_queue.isNotEmpty) {
        _currentIndex = 0;
        _positionNotifier.value = Duration.zero;
        _lastError = null;
        _isPlaying = true;
        if (_shuffleMode) {
          _initShuffleOrder();
        }
        if (_bridge != null) {
          final active = currentTrack;
          if (active != null) {
            _dispatchPlay(active);
          }
          _startPositionPollTimer();
        } else {
          _startPlaybackTimer();
        }
        notifyListeners();
      }
      return;
    }

    if (_isPlaying) {
      pause();
    } else {
      resume();
    }
  }

  /// Pauses audio playback and stops the progress timer.
  void pause() {
    if (!_isPlaying) return;
    _invalidateInFlightPlay();
    _isPlaying = false;
    _stopPlaybackTimer();
    _stopPositionPollTimer();
    if (_bridge != null) {
      _backendState = 'PAUSED';
      _fireAndForget('audio.pause');
    }
    notifyListeners();
  }

  /// Resumes playback if a track is selected.
  void resume() {
    if (_isPlaying || currentTrack == null) return;
    _transportGeneration++;
    _lastError = null;
    _isPlaying = true;
    if (_bridge != null) {
      if (_backendState == 'PAUSED') {
        _pendingResumeSeek = null;
        _backendState = 'PLAYING';
        _fireAndForget('audio.resume');
      } else {
        final pendingSeek = _pendingResumeSeek;
        _pendingResumeSeek = null;
        _dispatchPlay(currentTrack!, seekAfterStart: pendingSeek);
      }
      _startPositionPollTimer();
    } else {
      _startPlaybackTimer();
    }
    notifyListeners();
  }

  /// Stops playback and resets transport position to zero.
  void stop() {
    _invalidateInFlightPlay();
    _isPlaying = false;
    _lastError = null;
    _stopPlaybackTimer();
    _stopPositionPollTimer();
    _positionNotifier.value = Duration.zero;
    if (_bridge != null) {
      _backendState = 'STOPPED';
      _lastQueuedNextKey = null;
      _fireAndForget('audio.stop');
    }
    notifyListeners();
  }

  /// Advances to the next track according to repeat and shuffle configurations.
  ///
  /// Manual skip advances even when [RepeatMode.one] is active; [RepeatMode.one]
  /// repeats only on automatic track completion or gapless advance.
  void next() {
    if (_queue.isEmpty) return;

    if (_currentIndex < 0) {
      _currentIndex = 0;
      if (_shuffleMode) {
        _initShuffleOrder();
      }
      _positionNotifier.value = Duration.zero;
      _lastError = null;
      _isPlaying = true;
      _startActivePlayback();
      notifyListeners();
      return;
    }

    if (_shuffleMode) {
      if (_shuffledOrder.isEmpty) {
        _initShuffleOrder();
      }
      if (_shuffledCurrentIndex < _shuffledOrder.length - 1) {
        _shuffledCurrentIndex++;
        _currentIndex = _shuffledOrder[_shuffledCurrentIndex];
        _positionNotifier.value = Duration.zero;
        _lastError = null;
        _isPlaying = true;
        _startActivePlayback();
        notifyListeners();
      } else {
        if (_repeatMode == RepeatMode.all) {
          _shuffledCurrentIndex = 0;
          _currentIndex = _shuffledOrder[_shuffledCurrentIndex];
          _positionNotifier.value = Duration.zero;
          _lastError = null;
          _isPlaying = true;
          _startActivePlayback();
          notifyListeners();
        } else {
          stop();
        }
      }
      return;
    }

    if (_currentIndex < _queue.length - 1) {
      _currentIndex++;
      _positionNotifier.value = Duration.zero;
      _lastError = null;
      _isPlaying = true;
      _startActivePlayback();
      notifyListeners();
    } else {
      if (_repeatMode == RepeatMode.all) {
        _currentIndex = 0;
        _positionNotifier.value = Duration.zero;
        _lastError = null;
        _isPlaying = true;
        _startActivePlayback();
        notifyListeners();
      } else {
        stop();
      }
    }
  }

  /// Skips to the previous track, or seeks to start if > 3 seconds in.
  ///
  /// Manual skip retreats even when [RepeatMode.one] is active; [RepeatMode.one]
  /// repeats only on automatic track completion or gapless advance.
  void previous() {
    if (_queue.isEmpty || _currentIndex < 0) return;

    if (_positionNotifier.value > const Duration(seconds: 3)) {
      seek(Duration.zero);
      notifyListeners();
      return;
    }

    if (_shuffleMode) {
      if (_shuffledOrder.isEmpty) {
        _initShuffleOrder();
      }
      if (_shuffledCurrentIndex > 0) {
        _shuffledCurrentIndex--;
        _currentIndex = _shuffledOrder[_shuffledCurrentIndex];
        _positionNotifier.value = Duration.zero;
        _lastError = null;
        _isPlaying = true;
        _startActivePlayback();
        notifyListeners();
      } else {
        if (_repeatMode == RepeatMode.all) {
          _shuffledCurrentIndex = _shuffledOrder.length - 1;
          _currentIndex = _shuffledOrder[_shuffledCurrentIndex];
          _positionNotifier.value = Duration.zero;
          _lastError = null;
          _isPlaying = true;
          _startActivePlayback();
          notifyListeners();
        } else {
          seek(Duration.zero);
          notifyListeners();
        }
      }
      return;
    }

    if (_currentIndex > 0) {
      _currentIndex--;
      _positionNotifier.value = Duration.zero;
      _lastError = null;
      _isPlaying = true;
      _startActivePlayback();
      notifyListeners();
    } else {
      if (_repeatMode == RepeatMode.all) {
        _currentIndex = _queue.length - 1;
        _positionNotifier.value = Duration.zero;
        _lastError = null;
        _isPlaying = true;
        _startActivePlayback();
        notifyListeners();
      } else {
        seek(Duration.zero);
        notifyListeners();
      }
    }
  }

  /// Seeks to [position] within the bounds of the current track's duration.
  void seek(Duration position) {
    if (currentTrack == null) return;
    final trackDuration = duration;
    Duration target = position;
    if (target < Duration.zero) {
      target = Duration.zero;
    } else if (trackDuration > Duration.zero && target > trackDuration) {
      target = trackDuration;
    }
    _transportGeneration++;
    _userSeekGeneration++;
    _positionNotifier.value = target;
    if (_bridge != null) {
      if (_backendState != 'STOPPED' && _backendState != 'ERROR') {
        _pendingResumeSeek = null;
        _fireAndForget('audio.seek', {
          'position': target.inMilliseconds / 1000.0,
        });
      } else if (_pendingResumeSeek != null) {
        _pendingResumeSeek = target;
      }
    }
  }

  /// Appends [track] to the end of the queue.
  void addToQueue(Track track) {
    _queue.add(track);
    _queueItemIds.add(_generateQueueItemId());
    if (_currentIndex == -1) {
      _currentIndex = 0;
    }
    if (_shuffleMode) {
      _shuffledOrder.add(_queue.length - 1);
    }
    _syncQueueNext();
    notifyListeners();
  }

  /// Appends all [tracks] to the end of the queue, notifying listeners once.
  void addAllToQueue(List<Track> tracks) {
    if (tracks.isEmpty) return;
    final startIndex = _queue.length;
    _queue.addAll(tracks);
    _queueItemIds.addAll(
      List.generate(tracks.length, (_) => _generateQueueItemId()),
    );
    if (_currentIndex == -1 && _queue.isNotEmpty) {
      _currentIndex = 0;
    }
    if (_shuffleMode) {
      for (var i = startIndex; i < _queue.length; i++) {
        _shuffledOrder.add(i);
      }
    }
    _syncQueueNext();
    notifyListeners();
  }

  /// Inserts [track] immediately after [currentIndex].
  void playNext(Track track) {
    if (_queue.isEmpty || _currentIndex < 0) {
      _queue.add(track);
      _queueItemIds.add(_generateQueueItemId());
      _currentIndex = 0;
      if (_shuffleMode) {
        _shuffledOrder = [0];
        _shuffledCurrentIndex = 0;
      }
    } else {
      final insertIndex = _currentIndex + 1;
      _queue.insert(insertIndex, track);
      _queueItemIds.insert(insertIndex, _generateQueueItemId());
      if (_shuffleMode) {
        for (var i = 0; i < _shuffledOrder.length; i++) {
          if (_shuffledOrder[i] >= insertIndex) {
            _shuffledOrder[i]++;
          }
        }
        _shuffledOrder.insert(_shuffledCurrentIndex + 1, insertIndex);
      }
    }
    _syncQueueNext();
    notifyListeners();
  }

  /// Inserts all [tracks] immediately after [currentIndex] in order.
  void playAllNext(List<Track> tracks) {
    if (tracks.isEmpty) return;

    if (_queue.isEmpty || _currentIndex < 0) {
      _queue.addAll(tracks);
      _queueItemIds.addAll(
        List.generate(tracks.length, (_) => _generateQueueItemId()),
      );
      _currentIndex = 0;
      if (_shuffleMode) {
        _shuffledOrder = List.generate(tracks.length, (i) => i);
        _shuffledCurrentIndex = 0;
      }
    } else {
      final insertIndex = _currentIndex + 1;
      _queue.insertAll(insertIndex, tracks);
      _queueItemIds.insertAll(
        insertIndex,
        List.generate(tracks.length, (_) => _generateQueueItemId()),
      );
      if (_shuffleMode) {
        for (var i = 0; i < _shuffledOrder.length; i++) {
          if (_shuffledOrder[i] >= insertIndex) {
            _shuffledOrder[i] += tracks.length;
          }
        }
        final newIndices = List.generate(tracks.length, (i) => insertIndex + i);
        _shuffledOrder.insertAll(_shuffledCurrentIndex + 1, newIndices);
      }
    }
    _syncQueueNext();
    notifyListeners();
  }

  /// Removes the track at [index] from the queue.
  void removeFromQueue(int index) {
    if (index < 0 || index >= _queue.length) return;

    if (_shuffleMode) {
      final shuffledPos = _shuffledOrder.indexOf(index);
      if (shuffledPos != -1) {
        _shuffledOrder.removeAt(shuffledPos);
        if (shuffledPos < _shuffledCurrentIndex) {
          _shuffledCurrentIndex--;
        } else if (_shuffledCurrentIndex >= _shuffledOrder.length) {
          _shuffledCurrentIndex = _shuffledOrder.isNotEmpty
              ? _shuffledOrder.length - 1
              : 0;
        }
      }
      for (var i = 0; i < _shuffledOrder.length; i++) {
        if (_shuffledOrder[i] > index) {
          _shuffledOrder[i]--;
        }
      }
    }

    if (index < _queueItemIds.length) {
      _queueItemIds.removeAt(index);
    }

    if (index == _currentIndex) {
      _queue.removeAt(index);
      if (_queue.isEmpty) {
        _invalidateInFlightPlay();
        _currentIndex = -1;
        _isPlaying = false;
        _stopPlaybackTimer();
        _stopPositionPollTimer();
        _positionNotifier.value = Duration.zero;
        if (_bridge != null) {
          _backendState = 'STOPPED';
          _lastQueuedNextKey = null;
          _fireAndForget('audio.stop');
        }
      } else {
        if (_shuffleMode && _shuffledOrder.isNotEmpty) {
          _currentIndex = _shuffledOrder[_shuffledCurrentIndex];
        } else if (_currentIndex >= _queue.length) {
          _currentIndex = _queue.length - 1;
        }
        _positionNotifier.value = Duration.zero;
        if (_bridge != null && _isPlaying && currentTrack != null) {
          _dispatchPlay(currentTrack!);
          _startPositionPollTimer();
        } else {
          _invalidateInFlightPlay();
          if (_bridge != null) {
            _backendState = 'STOPPED';
            _lastQueuedNextKey = null;
            _fireAndForget('audio.stop');
          }
        }
      }
    } else if (index < _currentIndex) {
      _queue.removeAt(index);
      _currentIndex--;
      _syncQueueNext();
    } else {
      _queue.removeAt(index);
      _syncQueueNext();
    }

    notifyListeners();
  }

  /// Reorders items in the queue compatible with Flutter's [ReorderCallback].
  void reorderQueue(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _queue.length) return;
    if (newIndex < 0) return;
    if (newIndex > _queue.length) newIndex = _queue.length;

    var targetIndex = newIndex;
    if (oldIndex < targetIndex) {
      targetIndex -= 1;
    }
    if (oldIndex == targetIndex) return;

    final track = _queue.removeAt(oldIndex);
    _queue.insert(targetIndex, track);

    if (oldIndex < _queueItemIds.length) {
      final itemId = _queueItemIds.removeAt(oldIndex);
      _queueItemIds.insert(targetIndex, itemId);
    }

    if (oldIndex == _currentIndex) {
      _currentIndex = targetIndex;
    } else if (oldIndex < _currentIndex && targetIndex >= _currentIndex) {
      _currentIndex--;
    } else if (oldIndex > _currentIndex && targetIndex <= _currentIndex) {
      _currentIndex++;
    }

    if (_shuffleMode && _shuffledOrder.isNotEmpty) {
      for (var i = 0; i < _shuffledOrder.length; i++) {
        final val = _shuffledOrder[i];
        if (val == oldIndex) {
          _shuffledOrder[i] = targetIndex;
        } else if (oldIndex < targetIndex &&
            val > oldIndex &&
            val <= targetIndex) {
          _shuffledOrder[i] = val - 1;
        } else if (oldIndex > targetIndex &&
            val >= targetIndex &&
            val < oldIndex) {
          _shuffledOrder[i] = val + 1;
        }
      }
    }

    _syncQueueNext();
    notifyListeners();
  }

  Duration _clampToTrackDuration(Duration position, Duration trackDuration) {
    if (position < Duration.zero) return Duration.zero;
    if (trackDuration > Duration.zero && position > trackDuration) {
      return trackDuration;
    }
    return position;
  }

  /// Updates a track's metadata in the playback queue if present.
  ///
  /// When [updatedTrack.pcmHash] changes for the currently loaded track, reloads
  /// active playback at the clamped position (preserving play/pause state so a
  /// paused switch never auto-plays) and refreshes any preloaded next-track buffer.
  void updateTrack(Track updatedTrack) {
    final previousCurrent = currentTrack;
    final previousNext = _computeNextTrack();
    bool changed = false;
    bool anyPcmChanged = false;
    for (int i = 0; i < _queue.length; i++) {
      if (_queue[i].id == updatedTrack.id) {
        if (_queue[i].pcmHash.trim() != updatedTrack.pcmHash.trim()) {
          anyPcmChanged = true;
        }
        _queue[i] = updatedTrack;
        changed = true;
      }
    }
    if (!changed) return;
    if (anyPcmChanged) {
      _evictTrackFilePaths(updatedTrack);
    }

    final currentPcmChanged =
        previousCurrent != null &&
        previousCurrent.id == updatedTrack.id &&
        previousCurrent.pcmHash.trim() != updatedTrack.pcmHash.trim();

    if (currentPcmChanged) {
      final clamped = _clampToTrackDuration(
        _positionNotifier.value,
        updatedTrack.duration,
      );
      _positionNotifier.value = clamped;
      if (_bridge != null) {
        if (_isPlaying) {
          _pendingResumeSeek = null;
          _dispatchPlay(updatedTrack, seekAfterStart: clamped);
        } else if (_backendState != 'STOPPED' && _backendState != 'ERROR') {
          _invalidateInFlightPlay();
          _backendState = 'STOPPED';
          _lastQueuedNextKey = null;
          _pendingResumeSeek = clamped;
          _fireAndForget('audio.stop');
        } else {
          _pendingResumeSeek = clamped;
        }
      }
    } else {
      final nextTrack = _computeNextTrack();
      final nextPcmChanged =
          previousNext != null &&
          nextTrack != null &&
          previousNext.id == nextTrack.id &&
          previousNext.pcmHash.trim() != nextTrack.pcmHash.trim();
      if (nextPcmChanged) {
        _syncQueueNext(force: true);
      }
    }

    notifyListeners();
  }

  /// Clears the queue and resets all playback state.
  void clearQueue() {
    _invalidateInFlightPlay();
    _queue.clear();
    _queueItemIds.clear();
    _currentIndex = -1;
    _isPlaying = false;
    _lastError = null;
    _stopPlaybackTimer();
    _stopPositionPollTimer();
    _positionNotifier.value = Duration.zero;
    _shuffledOrder.clear();
    _shuffledCurrentIndex = 0;
    _filePathToTrackKey.clear();
    if (_bridge != null) {
      _backendState = 'STOPPED';
      _lastQueuedNextKey = null;
      _fireAndForget('audio.stop');
    }
    notifyListeners();
  }

  /// Sets whether shuffle playback mode is enabled.
  void setShuffle(bool enabled) {
    if (_shuffleMode == enabled) return;
    _shuffleMode = enabled;
    if (_shuffleMode) {
      _initShuffleOrder();
    } else {
      _shuffledOrder.clear();
      _shuffledCurrentIndex = 0;
    }
    _syncQueueNext();
    notifyListeners();
  }

  /// Toggles shuffle mode on or off.
  void toggleShuffle() => setShuffle(!_shuffleMode);

  /// Sets the repeat mode.
  void setRepeat(RepeatMode mode) => setRepeatMode(mode);

  /// Sets the repeat mode.
  void setRepeatMode(RepeatMode mode) {
    if (_repeatMode == mode) return;
    _repeatMode = mode;
    _syncQueueNext();
    notifyListeners();
  }

  /// Cycles repeat mode: off -> all -> one -> off.
  void cycleRepeatMode() {
    switch (_repeatMode) {
      case RepeatMode.off:
        setRepeatMode(RepeatMode.all);
        break;
      case RepeatMode.all:
        setRepeatMode(RepeatMode.one);
        break;
      case RepeatMode.one:
        setRepeatMode(RepeatMode.off);
        break;
    }
  }

  /// Advances playback position by [elapsed], advancing to next track if complete.
  @visibleForTesting
  void tick([Duration? elapsed]) {
    if (!_isPlaying || currentTrack == null) return;
    final step = elapsed ?? timerInterval;
    final trackDuration = duration;
    final newPosition = _positionNotifier.value + step;
    if (trackDuration > Duration.zero && newPosition >= trackDuration) {
      _advanceAuto();
    } else {
      _positionNotifier.value = newPosition;
    }
  }

  /// Automatic track completion handler that honors [RepeatMode.one].
  void _advanceAuto() {
    if (_repeatMode == RepeatMode.one && currentTrack != null) {
      _positionNotifier.value = Duration.zero;
      _lastError = null;
      _isPlaying = true;
      _startActivePlayback();
      notifyListeners();
      return;
    }
    next();
  }

  void _startActivePlayback() {
    if (_bridge != null) {
      final active = currentTrack;
      if (active != null) {
        _dispatchPlay(active);
      }
      _startPositionPollTimer();
    } else {
      _startPlaybackTimer();
    }
  }

  Map<String, dynamic>? _buildTrackPayload(Track track) {
    final trackId = track.id.trim();
    if (trackId.isNotEmpty) {
      return {'track_id': trackId, 'pin_version': true};
    }
    final pcmHash = track.pcmHash.trim();
    if (pcmHash.isNotEmpty) {
      return {'pcm_hash': pcmHash};
    }
    return null;
  }

  String _extractResponseError(Map<String, dynamic> response) {
    final error = response['error'];
    if (error is Map) {
      final msg = error['message']?.toString().trim();
      if (msg != null && msg.isNotEmpty) return msg;
    } else if (error is String && error.trim().isNotEmpty) {
      return error.trim();
    }
    final msg = response['message']?.toString().trim();
    if (msg != null && msg.isNotEmpty) return msg;
    return 'Audio playback failed.';
  }

  bool _isErrorResponse(Map<String, dynamic> response) {
    final status = response['status']?.toString();
    final code = response['code'];
    return status == 'error' || (code is int && (code < 200 || code >= 300));
  }

  void _invalidateInFlightPlay() {
    _playSequence++;
    _isPlayDispatchInFlight = false;
    _pendingResumeSeek = null;
    _transportGeneration++;
  }

  void _revertFailedPlay([Object? error]) {
    final formatted = error != null ? formatBridgeError(error).trim() : '';
    final message = formatted.isNotEmpty ? formatted : 'Audio playback failed.';
    _isPlayDispatchInFlight = false;
    _transportGeneration++;
    _isPlaying = false;
    _backendState = 'STOPPED';
    _lastQueuedNextKey = null;
    _lastError = message;
    _stopPositionPollTimer();
    onPlaybackError?.call(message);
    notifyListeners();
  }

  String _trackKey(Track track) {
    final trackId = track.id.trim();
    final pcmHash = track.pcmHash.trim();
    if (trackId.isNotEmpty) return 't:$trackId@$pcmHash';
    return 'p:$pcmHash';
  }

  void _evictTrackFilePaths(Track track) {
    final trackId = track.id.trim();
    if (trackId.isNotEmpty) {
      final prefix = 't:$trackId';
      _filePathToTrackKey.removeWhere(
        (_, mappedKey) =>
            mappedKey == prefix || mappedKey.startsWith('$prefix@'),
      );
      return;
    }
    final key = _trackKey(track);
    _filePathToTrackKey.removeWhere((_, mappedKey) => mappedKey == key);
  }

  void _recordTrackFilePath(String? filePath, Track track) {
    final trimmed = filePath?.trim() ?? '';
    if (trimmed.isEmpty) return;
    _filePathToTrackKey[trimmed] = _trackKey(track);
  }

  bool _trackMatchesFilePath(Track track, String filePath) {
    final mappedKey = _filePathToTrackKey[filePath];
    if (mappedKey != null && mappedKey == _trackKey(track)) {
      return true;
    }
    final pcmHash = track.pcmHash.trim();
    if (pcmHash.isNotEmpty && filePath.contains(pcmHash)) {
      return true;
    }
    final id = track.id.trim();
    if (id.isNotEmpty && filePath.contains(id)) {
      return true;
    }
    return false;
  }

  int? _findQueueIndexForFilePath(String filePath) {
    if (_queue.isEmpty) return null;
    final expectedNext = _computeNextIndex();
    if (expectedNext != null &&
        expectedNext >= 0 &&
        expectedNext < _queue.length &&
        _trackMatchesFilePath(_queue[expectedNext], filePath)) {
      return expectedNext;
    }
    final start = (_currentIndex >= 0 && _currentIndex < _queue.length)
        ? (_currentIndex + 1) % _queue.length
        : 0;
    for (int offset = 0; offset < _queue.length; offset++) {
      final idx = (start + offset) % _queue.length;
      if (_trackMatchesFilePath(_queue[idx], filePath)) {
        return idx;
      }
    }
    return null;
  }

  void _dispatchPlay(Track track, {Duration? seekAfterStart}) {
    final bridge = _bridge;
    if (bridge == null || _isDisposed) return;
    final payload = _buildTrackPayload(track);
    if (payload == null) return;

    final clampedStart =
        (seekAfterStart != null && seekAfterStart > Duration.zero)
        ? _clampToTrackDuration(seekAfterStart, track.duration)
        : null;
    if (clampedStart != null && clampedStart > Duration.zero) {
      payload['start_position'] = clampedStart.inMilliseconds / 1000.0;
    }

    _pendingResumeSeek = null;
    _backendState = 'PLAYING';
    _isPlayDispatchInFlight = true;
    _lastQueuedNextKey = null;
    _transportGeneration++;
    final playSeekGen = _userSeekGeneration;
    final seq = ++_playSequence;

    bridge
        .executeCommand('audio.play', payload)
        .then((response) {
          if (_isDisposed || seq != _playSequence) return;
          if (_isErrorResponse(response)) {
            _revertFailedPlay(_extractResponseError(response));
            return;
          }
          final userSeekedInFlight = _userSeekGeneration != playSeekGen;
          _isPlayDispatchInFlight = false;
          _transportGeneration++;
          final data = response['data'];
          if (data is Map) {
            final map = Map<String, dynamic>.from(data);
            _recordTrackFilePath(map['file_path']?.toString(), track);
            if (userSeekedInFlight) {
              final target = _clampToTrackDuration(
                _positionNotifier.value,
                track.duration,
              );
              _positionNotifier.value = target;
              _fireAndForget('audio.seek', {
                'position': target.inMilliseconds / 1000.0,
              });
            } else if (clampedStart != null && clampedStart > Duration.zero) {
              final targetSeconds = clampedStart.inMilliseconds / 1000.0;
              final rawPos = map['position'];
              final startedAtTarget =
                  rawPos is num &&
                  rawPos.isFinite &&
                  rawPos > 0 &&
                  (rawPos.toDouble() - targetSeconds).abs() <= 0.25;
              _positionNotifier.value = clampedStart;
              if (!startedAtTarget) {
                _fireAndForget('audio.seek', {'position': targetSeconds});
              }
            } else {
              _syncPositionFromPayload(map);
            }
            final state = map['state']?.toString().toUpperCase();
            if (state != null && state.isNotEmpty) {
              _applyBackendPlayingState(state);
            }
          }
          if (_isPlaying) {
            _syncQueueNext(force: true);
          }
        })
        .catchError((Object error) {
          if (_isDisposed || seq != _playSequence) return;
          _revertFailedPlay(error);
        });
  }

  int? _computeNextIndex() {
    if (_queue.isEmpty || _currentIndex < 0) return null;
    if (_repeatMode == RepeatMode.one) {
      return _currentIndex;
    }
    if (_shuffleMode) {
      if (_shuffledOrder.isEmpty) {
        _initShuffleOrder();
      }
      if (_shuffledCurrentIndex < _shuffledOrder.length - 1) {
        return _shuffledOrder[_shuffledCurrentIndex + 1];
      }
      if (_repeatMode == RepeatMode.all && _shuffledOrder.isNotEmpty) {
        return _shuffledOrder[0];
      }
      return null;
    }
    if (_currentIndex < _queue.length - 1) {
      return _currentIndex + 1;
    }
    if (_repeatMode == RepeatMode.all) {
      return 0;
    }
    return null;
  }

  Track? _computeNextTrack() {
    final nextIdx = _computeNextIndex();
    if (nextIdx == null || nextIdx < 0 || nextIdx >= _queue.length) {
      return null;
    }
    return _queue[nextIdx];
  }

  void _syncQueueNext({bool force = false}) {
    final bridge = _bridge;
    if (bridge == null || _isDisposed) return;
    // Avoid preloading while nothing has started playing on the backend yet.
    if ((_backendState == 'STOPPED' || _backendState == 'ERROR') &&
        !_isPlaying) {
      return;
    }

    final nextTrack = _computeNextTrack();
    final key = nextTrack == null ? '' : _trackKey(nextTrack);
    if (!force && key == _lastQueuedNextKey) return;
    _lastQueuedNextKey = key;

    if (nextTrack == null) {
      _fireAndForget('audio.queue_next', const <String, dynamic>{});
      return;
    }
    final payload = _buildTrackPayload(nextTrack);
    if (payload == null) {
      _fireAndForget('audio.queue_next', const <String, dynamic>{});
      return;
    }
    bridge
        .executeCommand('audio.queue_next', payload)
        .then((response) {
          if (_isDisposed ||
              key != _lastQueuedNextKey ||
              _isErrorResponse(response)) {
            return;
          }
          final data = response['data'];
          if (data is Map) {
            _recordTrackFilePath(data['next_file_path']?.toString(), nextTrack);
          }
        })
        .catchError((_) {});
  }

  void _fireAndForget(String action, [Map<String, dynamic>? params]) {
    final bridge = _bridge;
    if (bridge == null || _isDisposed) return;
    bridge
        .executeCommand(action, params)
        .catchError((_) => <String, dynamic>{});
  }

  void _syncPositionFromPayload(Map<String, dynamic> data) {
    final rawPos = data['position'];
    if (rawPos is num && rawPos.isFinite && rawPos >= 0) {
      final pos = Duration(milliseconds: (rawPos.toDouble() * 1000).round());
      final trackDuration = duration;
      final clamped = (trackDuration > Duration.zero && pos > trackDuration)
          ? trackDuration
          : pos;
      if (_positionNotifier.value != clamped) {
        _positionNotifier.value = clamped;
      }
    }
  }

  void _onBridgeEvent(Map<String, dynamic> event) {
    if (_isDisposed) return;
    final eventName = event['event']?.toString();
    final rawData = event['data'];
    final data = rawData is Map
        ? Map<String, dynamic>.from(rawData)
        : const <String, dynamic>{};

    switch (eventName) {
      case 'audio_state_changed':
        if (currentTrack == null) break;
        final state = data['state']?.toString().toUpperCase();
        if (state != null && state.isNotEmpty) {
          if (_isPlayDispatchInFlight && state == 'STOPPED') {
            break;
          }
          if (!_isPlaying &&
              _backendState == 'STOPPED' &&
              _pendingResumeSeek != null &&
              state == 'PAUSED') {
            break;
          }
          _transportGeneration++;
          _syncPositionFromPayload(data);
          _applyBackendPlayingState(state);
        }
        break;

      case 'audio_seek':
        if (currentTrack == null) break;
        _transportGeneration++;
        _syncPositionFromPayload(data);
        break;

      case 'audio_volume_changed':
        final rawVol = data['volume'];
        if (rawVol is num && rawVol.isFinite) {
          onVolumeChanged?.call(rawVol.toDouble().clamp(0.0, 1.0));
        }
        break;

      case 'audio_track_changed':
        if (_isPlayDispatchInFlight || currentTrack == null) break;
        final reportedFilePath = data['file_path']?.toString().trim() ?? '';
        final int? resolvedIdx = reportedFilePath.isNotEmpty
            ? _findQueueIndexForFilePath(reportedFilePath)
            : _computeNextIndex();
        if (resolvedIdx == null ||
            resolvedIdx < 0 ||
            resolvedIdx >= _queue.length) {
          if (reportedFilePath.isNotEmpty) {
            // Do not force the stale currentTrack to PLAYING at 0:00 when the
            // reported file is no longer in the queue. Confirm live engine state
            // before stopping so a delayed stale event cannot abort active playback.
            _reconcileUnresolvedTrackChange(reportedFilePath);
          }
          break;
        }
        if (_shuffleMode && _shuffledOrder.isNotEmpty) {
          final expectedNext = _computeNextIndex();
          if (resolvedIdx == expectedNext && _repeatMode != RepeatMode.one) {
            if (_shuffledCurrentIndex < _shuffledOrder.length - 1) {
              _shuffledCurrentIndex++;
            } else if (_repeatMode == RepeatMode.all) {
              _shuffledCurrentIndex = 0;
            }
          } else {
            final pos = _shuffledOrder.indexOf(resolvedIdx);
            if (pos != -1) {
              _shuffledCurrentIndex = pos;
            }
          }
        }
        _currentIndex = resolvedIdx;
        _transportGeneration++;
        _backendState = 'PLAYING';
        _lastError = null;
        _isPlaying = true;
        _positionNotifier.value = Duration.zero;
        _syncPositionFromPayload(data);
        _lastQueuedNextKey = null;
        _syncQueueNext(force: true);
        _startPositionPollTimer();
        notifyListeners();
        break;

      case 'audio_ended':
        if (_isPlayDispatchInFlight) break;
        final nextIdx = _computeNextIndex();
        if (nextIdx != null && nextIdx >= 0 && nextIdx < _queue.length) {
          _advanceAuto();
        } else {
          _invalidateInFlightPlay();
          _isPlaying = false;
          _backendState = 'STOPPED';
          _stopPositionPollTimer();
          _positionNotifier.value = Duration.zero;
          _lastQueuedNextKey = null;
          notifyListeners();
        }
        break;

      case 'audio_error':
        _invalidateInFlightPlay();
        _isPlaying = false;
        _backendState = 'ERROR';
        _stopPlaybackTimer();
        _stopPositionPollTimer();
        _lastQueuedNextKey = null;
        final errorMessage =
            data['message']?.toString() ??
            data['error']?.toString() ??
            'Audio playback error occurred.';
        _lastError = errorMessage;
        onPlaybackError?.call(errorMessage);
        notifyListeners();
        break;

      case 'audio_device_unavailable':
        _invalidateInFlightPlay();
        _isPlaying = false;
        _backendState = 'STOPPED';
        _stopPositionPollTimer();
        final message =
            data['message']?.toString() ??
            data['error']?.toString() ??
            'Audio output device is unavailable.';
        onDeviceUnavailable?.call(message);
        notifyListeners();
        break;
    }
  }

  void _reconcileUnresolvedTrackChange(String reportedFilePath) {
    final bridge = _bridge;
    if (bridge == null || _isDisposed) return;
    final gen = _transportGeneration;
    final normalizedReported = reportedFilePath.trim();
    bridge
        .executeCommand('audio.get_state')
        .then((response) {
          if (_isDisposed ||
              gen != _transportGeneration ||
              _isPlayDispatchInFlight ||
              _isErrorResponse(response)) {
            return;
          }
          final data = response['data'];
          if (data is! Map) return;
          final activePath = data['file_path']?.toString().trim() ?? '';
          final activeState = data['state']?.toString().toUpperCase() ?? '';
          if (activePath.isEmpty ||
              activeState != 'PLAYING' ||
              activePath != normalizedReported) {
            return;
          }
          if (_findQueueIndexForFilePath(activePath) != null) {
            return;
          }
          _invalidateInFlightPlay();
          _isPlaying = false;
          _backendState = 'STOPPED';
          _stopPlaybackTimer();
          _stopPositionPollTimer();
          _lastQueuedNextKey = null;
          _fireAndForget('audio.stop');
          notifyListeners();
        })
        .catchError((_) {});
  }

  void _applyBackendPlayingState(String state) {
    _backendState = state;
    final nowPlaying = state == 'PLAYING' && currentTrack != null;
    final playingChanged = _isPlaying != nowPlaying;
    _isPlaying = nowPlaying;
    if (_isPlaying) {
      _startPositionPollTimer();
    } else {
      _stopPositionPollTimer();
    }
    if (playingChanged) {
      notifyListeners();
    }
  }

  void _startPositionPollTimer() {
    if (_bridge == null ||
        !autoStartTimer ||
        _isDisposed ||
        !_isPlaying ||
        currentTrack == null ||
        timerInterval <= Duration.zero) {
      _stopPositionPollTimer();
      return;
    }
    if (_positionPollTimer?.isActive ?? false) {
      return;
    }
    _stopPositionPollTimer();
    _positionPollTimer = Timer.periodic(timerInterval, (_) {
      _pollAudioState();
    });
  }

  void _stopPositionPollTimer() {
    _positionPollTimer?.cancel();
    _positionPollTimer = null;
  }

  void _pollAudioState() {
    final bridge = _bridge;
    if (bridge == null ||
        _isDisposed ||
        !_isPlaying ||
        _isPollingState ||
        _isPlayDispatchInFlight) {
      return;
    }
    _isPollingState = true;
    final gen = _transportGeneration;
    bridge
        .executeCommand('audio.get_state')
        .then((response) {
          if (_isDisposed || gen != _transportGeneration) return;
          final data = response['data'];
          if (data is Map) {
            final map = Map<String, dynamic>.from(data);
            _syncPositionFromPayload(map);
            if (!_isPlayDispatchInFlight) {
              final state = map['state']?.toString().toUpperCase();
              if (state != null && state.isNotEmpty) {
                _applyBackendPlayingState(state);
              }
            }
          }
        })
        .catchError((_) {})
        .whenComplete(() {
          _isPollingState = false;
        });
  }

  void _startPlaybackTimer() {
    _stopPlaybackTimer();
    if (_bridge != null ||
        !autoStartTimer ||
        _isDisposed ||
        !_isPlaying ||
        currentTrack == null) {
      return;
    }
    _playbackTimer = Timer.periodic(timerInterval, (_) {
      _onPlaybackTick();
    });
  }

  void _stopPlaybackTimer() {
    _playbackTimer?.cancel();
    _playbackTimer = null;
  }

  void _onPlaybackTick() {
    if (_isDisposed || !_isPlaying || currentTrack == null) {
      _stopPlaybackTimer();
      return;
    }
    tick(timerInterval);
  }

  void _initShuffleOrder() {
    _shuffledOrder.clear();
    if (_queue.isEmpty) {
      _shuffledCurrentIndex = 0;
      return;
    }
    final indices = List<int>.generate(_queue.length, (i) => i);
    if (_currentIndex >= 0 && _currentIndex < _queue.length) {
      indices.remove(_currentIndex);
      indices.shuffle(_random);
      _shuffledOrder = [_currentIndex, ...indices];
      _shuffledCurrentIndex = 0;
    } else {
      indices.shuffle(_random);
      _shuffledOrder = indices;
      _shuffledCurrentIndex = 0;
    }
  }

  @override
  void dispose() {
    if (_bridge != null &&
        _backendState != 'STOPPED' &&
        _backendState != 'ERROR') {
      _backendState = 'STOPPED';
      _bridge
          .executeCommand('audio.stop')
          .catchError((_) => <String, dynamic>{});
    }
    _isDisposed = true;
    _eventSubscription?.cancel();
    _eventSubscription = null;
    _stopPlaybackTimer();
    _stopPositionPollTimer();
    _positionNotifier.dispose();
    super.dispose();
  }
}
