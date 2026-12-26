// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:ui/core/bridge/lyra_bridge.dart';

/// Handler signature for stubbed [LyraBridge] command invocations.
typedef StubCommandHandler =
    FutureOr<Map<String, dynamic>> Function(Map<String, dynamic> params);

/// Recorded command invocation captured by [StubLyraBridge].
typedef StubRecordedCall = ({String command, Map<String, dynamic> params});

/// Lightweight, deterministic test double for [LyraBridge] with zero
/// production mock-state dependencies.
class StubLyraBridge implements LyraBridge {
  final bool _isMockMode;
  final StreamController<Map<String, dynamic>> _eventController =
      StreamController<Map<String, dynamic>>.broadcast();
  final Map<String, StubCommandHandler> _handlers = {};
  final List<StubRecordedCall> _recordedCalls = [];

  StubCommandHandler? _defaultHandler;
  bool _initialized = false;
  bool _disposed = false;

  /// Creates a strict [StubLyraBridge] that throws a 501 [LyraBridgeException]
  /// for any command without a registered handler or default handler.
  StubLyraBridge({bool isMockMode = true}) : _isMockMode = isMockMode;

  /// Creates a [StubLyraBridge] pre-populated with empty read-query and idle
  /// playback responses so focused widget tests do not need to stub unrelated
  /// boot queries. Unregistered mutation commands still throw 501.
  factory StubLyraBridge.permissive({bool isMockMode = true}) {
    final stub = StubLyraBridge(isMockMode: isMockMode);
    stub.onCommands(_permissiveReadHandlers());
    return stub;
  }

  static Map<String, dynamic> _ok(Map<String, dynamic> data) => {
    'code': 200,
    'status': 'success',
    'data': data,
  };

  static Map<String, dynamic> _emptyPage() => _ok({
    'items': <Map<String, dynamic>>[],
    'total_count': 0,
    'offset': 0,
    'limit': 0,
  });

  static Map<String, StubCommandHandler> _permissiveReadHandlers() => {
    for (final command in const [
      'ListWorks',
      'ListTracks',
      'ListAlbums',
      'ListArtists',
      'ListPlaylists',
      'ListAssets',
      'ListAudio',
      'ListImages',
      'library.query_tracks',
      'tag.list',
      'tag.get_entity_tags',
      'tag.get_entities',
      'text.get_entity_texts',
      'GetAlbumTracks',
      'GetArtistTracks',
      'GetArtistAlbums',
      'GetPlaylistTracks',
      'GetAudioVersions',
      'GetEntityImages',
      'GetCollectionCoverTiles',
      'GetWorksByTitle',
      'GetTracksByTitle',
      'GetAlbumsByTitle',
      'GetArtistsByName',
      'GetPlaylistsByTitle',
    ])
      command: (_) => _emptyPage(),
    'track.get_by_pcm_hash': (_) => _ok({'tracks': <Map<String, dynamic>>[]}),
    'track.get_artists': (_) => _ok({'artists': <Map<String, dynamic>>[]}),
    'artist.list_aliases': (_) => _ok({'aliases': <String>[]}),
    'source_data.get_by_asset': (_) => _ok(<String, dynamic>{}),
    'audio.get_state': (_) => _ok({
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
    }),
    'audio.list_devices': (_) => _ok({
      'devices': <Map<String, dynamic>>[],
      'current_device_id': 'default',
    }),
  };

  @override
  bool get isMockMode => _isMockMode;

  @override
  bool get isInitialized => _initialized && !_disposed;

  /// Whether [dispose] has been called on this stub.
  bool get isDisposed => _disposed;

  @override
  Stream<Map<String, dynamic>> get events => _eventController.stream;

  /// Unmodifiable snapshot of all commands dispatched to this stub.
  List<StubRecordedCall> get recordedCalls => List.unmodifiable(_recordedCalls);

  /// Registers or replaces the handler for [action].
  void onCommand(String action, StubCommandHandler handler) {
    _handlers[action] = handler;
  }

  /// Registers or replaces multiple command handlers in one call.
  void onCommands(Map<String, StubCommandHandler> handlers) {
    _handlers.addAll(handlers);
  }

  /// Sets a fallback handler invoked when no exact command handler matches.
  void onDefault(StubCommandHandler handler) {
    _defaultHandler = handler;
  }

  /// Removes the handler registered for [action], if any.
  void removeHandler(String action) {
    _handlers.remove(action);
  }

  /// Clears all registered command handlers and the default fallback handler.
  void clearHandlers() {
    _handlers.clear();
    _defaultHandler = null;
  }

  /// Clears all entries from [recordedCalls].
  void clearRecordedCalls() {
    _recordedCalls.clear();
  }

  /// Returns all recorded invocations matching [command].
  List<StubRecordedCall> callsFor(String command) =>
      _recordedCalls.where((call) => call.command == command).toList();

  /// Broadcasts [event] to listeners of [events]. Ignored after [dispose].
  void emitEvent(Map<String, dynamic> event) {
    if (!_disposed && !_eventController.isClosed) {
      _eventController.add(event);
    }
  }

  @override
  Future<void> initialize({
    String? storageRoot,
    String? dynamicLibraryPath,
  }) async {
    if (_disposed) {
      throw const LyraBridgeException(
        'Cannot initialize a disposed StubLyraBridge.',
      );
    }
    _initialized = true;
  }

  @override
  Future<Map<String, dynamic>> executeCommand(
    String action, [
    Map<String, dynamic>? params,
  ]) =>
      rawDispatch({'command': action, 'params': params ?? <String, dynamic>{}});

  @override
  Future<Map<String, dynamic>> rawDispatch(
    Map<dynamic, dynamic> requestPayload,
  ) async {
    if (_disposed) {
      throw const LyraBridgeException('StubLyraBridge has been disposed.');
    }

    if (!_initialized) {
      await initialize();
    }

    final command =
        requestPayload['command']?.toString() ??
        requestPayload['action']?.toString() ??
        '';
    final rawParams = requestPayload['params'];
    final params = rawParams is Map
        ? rawParams.map((key, value) => MapEntry(key.toString(), value))
        : <String, dynamic>{};

    _recordedCalls.add((
      command: command,
      params: Map<String, dynamic>.from(params),
    ));

    final handler = _handlers[command] ?? _defaultHandler;
    if (handler != null) {
      return await handler(params);
    }

    throw LyraBridgeException('Unhandled stub command: $command', code: 501);
  }

  @override
  Future<Map<String, dynamic>> listAudioDevices() =>
      executeCommand('audio.list_devices');

  @override
  Future<Map<String, dynamic>> setAudioOutputDevice(String deviceId) =>
      executeCommand('audio.set_output_device', {'device_id': deviceId});

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _initialized = false;
    await _eventController.close();
  }
}
