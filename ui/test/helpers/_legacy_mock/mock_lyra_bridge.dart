// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:ui/core/bridge/lyra_bridge.dart';
import 'mock_audio_player.dart';
import 'mock_lyra_state.dart';

/// Handler signature for custom mock command overrides in tests.
typedef MockCommandHandler =
    FutureOr<Map<String, dynamic>> Function(Map<String, dynamic> params);

/// Pure Dart implementation of [LyraBridge] providing a single stateful mock
/// backend aligned 1:1 with the Lyra Core JSON-RPC and event contracts.
///
/// Designed to run identically in Flutter Web (Cloudflare Demo UI), Desktop
/// (`--dart-define=LYRA_MOCK=true`), and headless test environments with zero
/// dependency on `dart:ffi` or `dart:io`.
class MockLyraBridge implements LyraBridge {
  bool _initialized = false;
  bool _disposed = false;

  final StreamController<Map<String, dynamic>> _eventController =
      StreamController<Map<String, dynamic>>.broadcast();
  final Map<String, MockCommandHandler> _mockHandlers = {};
  final MockLyraState _state = MockLyraState();
  final Duration _commandDelay;
  late final MockAudioPlayer _audioPlayer;

  MockLyraBridge({
    Duration playbackTickInterval = const Duration(milliseconds: 250),
    Duration commandDelay = Duration.zero,
    bool strictUuidValidation = false,
  }) : _commandDelay = commandDelay {
    _state.strictUuidValidation = strictUuidValidation;
    _audioPlayer = MockAudioPlayer(
      emitEvent: emitMockEvent,
      getConfig: () => _state.engineConfig,
      getOutputDeviceId: () => _state.audioOutputDeviceId,
      tickInterval: playbackTickInterval,
    );
    registerDefaultMockHandlers();
  }

  @override
  bool get isMockMode => true;

  @override
  bool get isInitialized => _initialized && !_disposed;

  /// Whether this bridge has been disposed.
  bool get isDisposed => _disposed;

  /// Whether the internal simulated playback timer is currently active.
  bool get hasActivePlaybackTimer => _audioPlayer.hasActiveTimer;

  @override
  Stream<Map<String, dynamic>> get events => _eventController.stream;

  /// Broadcasts a simulated backend event to listeners of [events].
  ///
  /// Safely ignored if the bridge has already been disposed.
  void emitMockEvent(Map<String, dynamic> event) {
    if (!_disposed && !_eventController.isClosed) {
      _eventController.add(event);
    }
  }

  /// Deterministically advances simulated playback by [elapsed].
  ///
  /// Intended for unit and widget tests that want deterministic progression
  /// without waiting on wall-clock timers.
  void advancePlayback(Duration elapsed) {
    if (!_disposed) {
      _audioPlayer.advance(elapsed);
    }
  }

  @override
  Future<void> initialize({
    String? storageRoot,
    String? dynamicLibraryPath,
    bool enableMockFallback = true,
    bool forceMock = false,
  }) async {
    if (_disposed) {
      throw const LyraBridgeException('Cannot initialize a disposed bridge.');
    }
    _initialized = true;
  }

  @override
  Future<Map<String, dynamic>> executeCommand(
    String action, [
    Map<String, dynamic>? params,
  ]) async {
    return rawDispatch({
      'command': action,
      'params': params ?? <String, dynamic>{},
    });
  }

  @override
  Future<Map<String, dynamic>> listAudioDevices() =>
      executeCommand('audio.list_devices');

  @override
  Future<Map<String, dynamic>> setAudioOutputDevice(String deviceId) =>
      executeCommand('audio.set_output_device', {'device_id': deviceId});

  @override
  Future<Map<String, dynamic>> rawDispatch(
    Map<dynamic, dynamic> requestPayload,
  ) async {
    if (_disposed) {
      throw const LyraBridgeException('Bridge has been disposed.');
    }

    if (!_initialized) {
      await initialize(enableMockFallback: true);
    }

    if (_disposed) {
      throw const LyraBridgeException('Bridge has been disposed.');
    }

    final command =
        requestPayload['command']?.toString() ??
        requestPayload['action']?.toString() ??
        '';

    final rawParams = requestPayload['params'];
    final Map<String, dynamic> params;
    if (rawParams is Map) {
      params = rawParams.map((k, v) => MapEntry(k.toString(), v));
    } else {
      params = <String, dynamic>{};
    }

    return dispatchMockCommand(command, params);
  }

  /// Registers a custom mock command handler for testing.
  void registerMockHandler(String action, MockCommandHandler handler) {
    _mockHandlers[action] = handler;
  }

  /// Removes a custom mock handler.
  void removeMockHandler(String action) {
    _mockHandlers.remove(action);
  }

  /// Clears all custom mock handlers and restores default stateful handlers.
  void clearMockHandlers() {
    _mockHandlers.clear();
    registerDefaultMockHandlers();
  }

  /// Test helper that configures simulated multi-value `raw_artists` returned
  /// by `ProbeTrackMetadata` and used by default `ImportTrack` for [sourcePath].
  void setMockProbedRawArtists(String sourcePath, List<String> rawArtists) {
    _state.mockedProbedRawArtists[sourcePath.trim()] = List<String>.from(
      rawArtists,
    );
  }

  /// Test helper that configures a simulated per-file failure returned in
  /// `cas.prune_orphans` `failed_files` when `dry_run` is false.
  void setOrphanPruneFailure(
    String fileHash, {
    required String reason,
    String stage = 'remove',
    String? path,
  }) {
    _state.setOrphanPruneFailure(
      fileHash,
      reason: reason,
      stage: stage,
      path: path,
    );
  }

  /// Executes a command against registered mock handlers or built-in defaults.
  Future<Map<String, dynamic>> dispatchMockCommand(
    String action,
    Map<String, dynamic> params,
  ) async {
    // Yield asynchronously to simulate off-thread isolate dispatch without
    // leaving pending fake timers in Flutter widget test zones.
    if (_commandDelay > Duration.zero) {
      await Future<void>.delayed(_commandDelay);
    } else {
      await Future<void>.microtask(() {});
    }

    if (isDisposed) {
      throw const LyraBridgeException(
        'Bridge disposed while request was pending.',
      );
    }

    if (_mockHandlers.containsKey(action)) {
      final handler = _mockHandlers[action]!;
      return await handler(params);
    }

    // Mirror Core router rejection for unregistered commands (404 UnknownCommand).
    return MockLyraState.err(404, 'UnknownCommand', 'Unknown command: $action');
  }

  /// Registers stateful mock handlers for all 120 Core RPC commands.
  void registerDefaultMockHandlers() {
    _state.reset();
    _audioPlayer.reset();

    // --- Works ---
    _mockHandlers['ListWorks'] = (p) => _state.listWorks(p);
    _mockHandlers['GetWork'] = (p) => _state.getWork(p);
    _mockHandlers['GetWorksByTitle'] = (p) => _state.getWorksByTitle(p);
    _mockHandlers['CreateWork'] = (p) => _state.createWork(p);
    _mockHandlers['UpdateWork'] = (p) => _state.updateWork(p);
    _mockHandlers['DeleteWork'] = (p) => _state.deleteWork(p);
    _mockHandlers['track.delete'] = (p) => _state.deleteTrack(p);
    _mockHandlers['audio.delete'] = (p) => _state.deleteAudio(p);
    _mockHandlers['asset.delete'] = (p) => _state.deleteAsset(p);

    // --- Tracks & Library Query ---
    _mockHandlers['library.query_tracks'] = (p) => _state.queryLibraryTracks(p);
    _mockHandlers['ListTracks'] = (p) => _state.listTracks(p);
    _mockHandlers['GetTrack'] = (p) => _state.getTrack(p);
    _mockHandlers['GetTracksByTitle'] = (p) => _state.getTracksByTitle(p);
    _mockHandlers['track.get_by_pcm_hash'] = (p) =>
        _state.getTracksByPcmHash(p);
    _mockHandlers['CreateTrack'] = (p) => _state.createTrack(p);
    _mockHandlers['UpdateTrack'] = (p) => _state.updateTrack(p);
    _mockHandlers['ProbeTrackMetadata'] = (p) => _state.probeTrackMetadata(p);
    _mockHandlers['ImportTrack'] = (p) => _state.importTrack(p);

    // --- Track-Album ---
    _mockHandlers['AddTrackAlbum'] = (p) => _state.addTrackAlbum(p);
    _mockHandlers['RemoveTrackAlbum'] = (p) => _state.removeTrackAlbum(p);
    _mockHandlers['UpdateTrackAlbum'] = (p) => _state.updateTrackAlbum(p);

    // --- Artists ---
    _mockHandlers['ListArtists'] = (p) => _state.listArtists(p);
    _mockHandlers['GetArtist'] = (p) => _state.getArtist(p);
    _mockHandlers['GetArtistsByName'] = (p) => _state.getArtistsByName(p);
    _mockHandlers['CreateArtist'] = (p) => _state.createArtist(p);
    _mockHandlers['UpdateArtist'] = (p) => _state.updateArtist(p);
    _mockHandlers['DeleteArtist'] = (p) => _state.deleteArtist(p);
    _mockHandlers['GetArtistTracks'] = (p) => _state.getArtistTracks(p);
    _mockHandlers['GetArtistAlbums'] = (p) => _state.getArtistAlbums(p);

    // --- Albums ---
    _mockHandlers['ListAlbums'] = (p) => _state.listAlbums(p);
    _mockHandlers['GetAlbum'] = (p) => _state.getAlbum(p);
    _mockHandlers['GetAlbumsByTitle'] = (p) => _state.getAlbumsByTitle(p);
    _mockHandlers['CreateAlbum'] = (p) => _state.createAlbum(p);
    _mockHandlers['UpdateAlbum'] = (p) => _state.updateAlbum(p);
    _mockHandlers['DeleteAlbum'] = (p) => _state.deleteAlbum(p);
    _mockHandlers['GetAlbumTracks'] = (p) => _state.getAlbumTracks(p);

    // --- Track-Artist ---
    _mockHandlers['track.get_artists'] = (p) => _state.getTrackArtists(p);
    _mockHandlers['track.set_artists'] = (p) => _state.setTrackArtists(p);
    _mockHandlers['AddTrackArtist'] = (p) => _state.addTrackArtist(p);
    _mockHandlers['UpdateTrackArtist'] = (p) => _state.updateTrackArtist(p);
    _mockHandlers['RemoveTrackArtist'] = (p) => _state.removeTrackArtist(p);

    // --- Artist Governance & Aliases (Phase 2) ---
    _mockHandlers['artist.list_aliases'] = (p) => _state.listArtistAliases(p);
    _mockHandlers['artist.add_alias'] = (p) => _state.addArtistAlias(p);
    _mockHandlers['artist.remove_alias'] = (p) => _state.removeArtistAlias(p);
    _mockHandlers['artist.resolve_name'] = (p) => _state.resolveArtistName(p);
    _mockHandlers['artist.preview_merge'] = (p) =>
        _state.getMergeArtistPreview(p);
    _mockHandlers['artist.merge'] = (p) => _state.mergeArtist(p);
    _mockHandlers['artist.split'] = (p) => _state.splitArtist(p);

    // --- Playlists & Playlist-Track ---
    _mockHandlers['ListPlaylists'] = (p) => _state.listPlaylists(p);
    _mockHandlers['GetPlaylist'] = (p) => _state.getPlaylist(p);
    _mockHandlers['GetPlaylistsByTitle'] = (p) => _state.getPlaylistsByTitle(p);
    _mockHandlers['CreatePlaylist'] = (p) => _state.createPlaylist(p);
    _mockHandlers['UpdatePlaylist'] = (p) => _state.updatePlaylist(p);
    _mockHandlers['DeletePlaylist'] = (p) => _state.deletePlaylist(p);
    _mockHandlers['AddPlaylistTrack'] = (p) => _state.addPlaylistTrack(p);
    _mockHandlers['RemovePlaylistTrack'] = (p) => _state.removePlaylistTrack(p);
    _mockHandlers['GetPlaylistTracks'] = (p) => _state.getPlaylistTracks(p);
    _mockHandlers['ReorderPlaylistTracks'] = (p) =>
        _state.reorderPlaylistTracks(p);

    // --- Assets ---
    _mockHandlers['ListAssets'] = (p) => _state.listAssets(p);
    _mockHandlers['GetAsset'] = (p) => _state.getAsset(p);
    _mockHandlers['CreateAsset'] = (p) => _state.createAsset(p);
    _mockHandlers['UpdateAsset'] = (p) => _state.updateAsset(p);
    _mockHandlers['IngestAsset'] = (p) => _state.ingestAsset(p);
    _mockHandlers['GetResourcePath'] = (p) => _state.getResourcePath(p);

    // --- Audio Entities & Versions ---
    _mockHandlers['ListAudio'] = (p) => _state.listAudio(p);
    _mockHandlers['GetAudio'] = (p) => _state.getAudio(p);
    _mockHandlers['CreateAudio'] = (p) => _state.createAudio(p);
    _mockHandlers['UpdateAudio'] = (p) => _state.updateAudio(p);
    _mockHandlers['GetAudioVersions'] = (p) => _state.getAudioVersions(p);
    _mockHandlers['audio.set_family_root'] = (p) => _state.setFamilyRoot(p);

    // --- Cover Art & Image Management ---
    _mockHandlers['IngestImage'] = (p) => _state.ingestImage(p);
    _mockHandlers['SetEntityImage'] = (p) => _state.setEntityImage(p);
    _mockHandlers['UnlinkEntityImage'] = (p) => _state.unlinkEntityImage(p);
    _mockHandlers['ListImages'] = (p) => _state.listImages(p);
    _mockHandlers['GetAlbumCover'] = (p) => _state.getAlbumCover(p);
    _mockHandlers['GetTrackCover'] = (p) => _state.getTrackCover(p);
    _mockHandlers['GetArtistCover'] = (p) => _state.getArtistCover(p);
    _mockHandlers['GetPlaylistCover'] = (p) => _state.getPlaylistCover(p);
    _mockHandlers['GetTagCover'] = (p) => _state.getTagCover(p);
    _mockHandlers['GetWorkCover'] = (p) => _state.getWorkCover(p);
    _mockHandlers['GetCollectionCoverTiles'] = (p) =>
        _state.getCollectionCoverTiles(p);
    _mockHandlers['GetEntityImages'] = (p) => _state.getEntityImages(p);

    // --- Tags (Core dot-names) ---
    _mockHandlers['tag.list'] = (p) => _state.listTags(p);
    _mockHandlers['tag.create'] = (p) => _state.createTag(p);
    _mockHandlers['tag.update'] = (p) => _state.updateTag(p);
    _mockHandlers['tag.delete'] = (p) => _state.deleteTag(p);
    _mockHandlers['tag.assign'] = (p) => _state.assignTag(p);
    _mockHandlers['tag.remove'] = (p) => _state.removeTag(p);
    _mockHandlers['tag.get_entity_tags'] = (p) => _state.getEntityTags(p);
    _mockHandlers['tag.get_entities'] = (p) => _state.getTagEntities(p);

    // --- Source Data (Core dot-names) ---
    _mockHandlers['source_data.get_by_asset'] = (p) =>
        _state.getSourceDataByAsset(p);
    _mockHandlers['source_data.create'] = (p) => _state.createSourceData(p);

    // --- Text & Lyrics (`text.*`) ---
    _mockHandlers['text.save'] = (p) => _state.saveText(p);
    _mockHandlers['text.get'] = (p) => _state.getText(p);
    _mockHandlers['text.get_entity_texts'] = (p) => _state.getEntityTexts(p);
    _mockHandlers['text.unlink'] = (p) => _state.unlinkText(p);

    // --- CAS Maintenance (`cas.*`) ---
    _mockHandlers['cas.stats'] = (_) => _state.getCasStats();
    _mockHandlers['cas.verify_all'] = (_) => _state.verifyCasAll();
    _mockHandlers['cas.prune_orphans'] = (p) => _state.pruneCasOrphans(p);
    _mockHandlers['cas.clear_waveforms'] = (_) => _state.clearCasWaveforms();

    // --- Database Maintenance & 21-Table Explorer (`db.*`) ---
    _mockHandlers['db.stats'] = (_) => _state.getDbStats();
    _mockHandlers['db.browse_table'] = (p) => _state.browseDbTable(p);
    _mockHandlers['db.checkpoint'] = (_) => _state.checkpointDb();
    _mockHandlers['db.vacuum'] = (_) => _state.vacuumDb();
    _mockHandlers['db.integrity_check'] = (_) => _state.integrityCheckDb();

    // --- Audio Playback Transport & Analysis (`audio.*`) ---
    _mockHandlers['audio.play'] = _handleAudioPlay;
    _mockHandlers['audio.pause'] = _handleAudioPause;
    _mockHandlers['audio.resume'] = _handleAudioResume;
    _mockHandlers['audio.seek'] = _handleAudioSeek;
    _mockHandlers['audio.stop'] = (_) => MockLyraState.ok(_audioPlayer.stop());
    _mockHandlers['audio.set_volume'] = _handleAudioSetVolume;
    _mockHandlers['audio.get_state'] = (_) =>
        MockLyraState.ok(_audioPlayer.getStateJson());
    _mockHandlers['audio.preload_next'] = _handleAudioQueueNext;
    _mockHandlers['audio.queue_next'] = _handleAudioQueueNext;
    _mockHandlers['audio.list_devices'] = (_) => _state.listAudioDevices();
    _mockHandlers['audio.set_output_device'] = (p) =>
        _state.setAudioOutputDevice(p);
    _mockHandlers['audio.compare_versions'] = (p) =>
        _state.compareAudioVersions(p);
    _mockHandlers['audio.get_waveform'] = _handleAudioGetWaveform;

    // --- System Config (`system.*`) ---
    _mockHandlers['system.get_config'] = (_) => _state.getSystemConfig();
    _mockHandlers['system.set_config'] = _handleSystemSetConfig;
  }

  Map<String, dynamic> _handleAudioPlay(Map<String, dynamic> params) {
    double startPos = 0.0;
    final rawStart =
        params['start_position'] ?? params['start_position_seconds'];
    if (rawStart != null) {
      if (rawStart is! num || !rawStart.isFinite || rawStart < 0) {
        return MockLyraState.err(
          400,
          'InvalidValue',
          "Parameter 'start_position' must be a non-negative finite number",
        );
      }
      startPos = rawStart.toDouble();
    }

    final resolved = _state.resolveAudioTargetChecked(params);
    if (resolved.error != null) {
      return resolved.error!;
    }

    return MockLyraState.ok(
      _audioPlayer.play(resolved.target!, startPositionSeconds: startPos),
    );
  }

  Map<String, dynamic> _handleAudioPause(Map<String, dynamic> params) {
    if (!_audioPlayer.pause()) {
      return MockLyraState.err(
        400,
        'InvalidValue',
        'Cannot pause playback: audio is not playing',
      );
    }
    return MockLyraState.ok(_audioPlayer.getStateJson());
  }

  Map<String, dynamic> _handleAudioResume(Map<String, dynamic> params) {
    if (!_audioPlayer.resume()) {
      return MockLyraState.err(
        400,
        'InvalidValue',
        'Cannot resume playback: audio is not paused',
      );
    }
    return MockLyraState.ok(_audioPlayer.getStateJson());
  }

  Map<String, dynamic> _handleAudioSeek(Map<String, dynamic> params) {
    // Mirrors Core router.cpp:1735-1763 (`position` falls through to
    // `position_seconds` when absent or null).
    final rawPos = params['position'] ?? params['position_seconds'];
    if (rawPos == null) {
      return MockLyraState.err(
        400,
        'MissingParameter',
        "Missing required parameter 'position'",
      );
    }
    if (rawPos is! num || !rawPos.isFinite) {
      return MockLyraState.err(
        400,
        'InvalidValue',
        "Parameter 'position' must be a finite number",
      );
    }
    bool relative = false;
    if (params.containsKey('relative') && params['relative'] != null) {
      final rawRel = params['relative'];
      if (rawRel is! bool) {
        return MockLyraState.err(
          400,
          'InvalidValue',
          "Parameter 'relative' must be a boolean",
        );
      }
      relative = rawRel;
    }

    if (!_audioPlayer.seek(rawPos.toDouble(), relative: relative)) {
      return MockLyraState.err(
        400,
        'InvalidValue',
        'Cannot seek playback: no active track',
      );
    }
    return MockLyraState.ok(_audioPlayer.getStateJson());
  }

  Map<String, dynamic> _handleAudioSetVolume(Map<String, dynamic> params) {
    if (!params.containsKey('volume') || params['volume'] == null) {
      return MockLyraState.err(
        400,
        'MissingParameter',
        "Missing required parameter 'volume'",
      );
    }
    final rawVol = params['volume'];
    if (rawVol is! num || !rawVol.isFinite) {
      return MockLyraState.err(
        400,
        'InvalidValue',
        "Parameter 'volume' must be a finite number",
      );
    }
    final vol = rawVol.toDouble();
    if (vol < 0.0 || vol > 1.0) {
      return MockLyraState.err(
        400,
        'OutOfRange',
        "Parameter 'volume' must be between 0.0 and 1.0",
      );
    }
    _state.setAudioVolume(vol);
    return MockLyraState.ok(_audioPlayer.setVolume(vol));
  }

  Map<String, dynamic> _handleAudioQueueNext(Map<String, dynamic> params) {
    final hasOtherIds =
        params['track_id'] != null ||
        params['id'] != null ||
        params['pcm_hash'] != null ||
        params['audio_id'] != null ||
        params['file_hash'] != null ||
        params['asset_id'] != null;
    final rawFilePath = params['file_path'];
    final isClearRequest =
        !hasOtherIds &&
        (params.isEmpty ||
            (params.containsKey('file_path') &&
                (rawFilePath == null ||
                    (rawFilePath is String && rawFilePath.trim().isEmpty))));
    if (isClearRequest) {
      return MockLyraState.ok(_audioPlayer.queueNext(null));
    }

    final resolved = _state.resolveAudioTargetChecked(params);
    if (resolved.error != null) {
      return resolved.error!;
    }
    return MockLyraState.ok(_audioPlayer.queueNext(resolved.target));
  }

  Map<String, dynamic> _handleAudioGetWaveform(Map<String, dynamic> params) {
    final resolved = _state.resolveWaveformPcmHash(params);
    if (resolved.error != null) {
      return resolved.error!;
    }

    int pts = 300;
    if (params.containsKey('points')) {
      final rawPts = params['points'];
      if (rawPts is! int) {
        return MockLyraState.err(
          400,
          'InvalidValue',
          "Parameter 'points' must be an integer",
        );
      }
      if (rawPts < 30 || rawPts > 1200) {
        return MockLyraState.err(
          400,
          'OutOfRange',
          "Parameter 'points' must be between 30 and 1200",
        );
      }
      pts = rawPts;
    }

    return MockLyraState.ok(
      MockAudioPlayer.generateWaveform(pcmHash: resolved.pcmHash!, points: pts),
    );
  }

  Map<String, dynamic> _handleSystemSetConfig(Map<String, dynamic> params) {
    final result = _state.setSystemConfig(params);
    if (result['code'] == 200) {
      final audioPatch = params['audio'];
      if (audioPatch is Map && audioPatch['volume'] is num) {
        final vol = (audioPatch['volume'] as num).toDouble();
        if (vol.isFinite && vol >= 0.0 && vol <= 1.0) {
          _audioPlayer.setVolume(vol);
        }
      }
    }
    return result;
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _initialized = false;
    _audioPlayer.dispose();
    if (!_eventController.isClosed) {
      await _eventController.close();
    }
  }
}
