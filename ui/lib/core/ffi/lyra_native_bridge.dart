// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../bridge/lyra_bridge.dart';
import '../bridge/mock_lyra_bridge.dart';
import 'lyra_ffi_bindings.dart';

export '../bridge/lyra_bridge.dart';
export '../bridge/mock_lyra_bridge.dart';

/// Execution lane for native FFI commands dispatched by [LyraNativeBridge].
enum LyraWorkerLane {
  /// Low-latency worker lane dedicated to real-time `audio.*` playback controls
  /// and the `NativeCallable.listener` native event callback.
  fastAudio,

  /// Background worker lane dedicated to bulk IO, imports, metadata probing,
  /// waveform generation, CAS/DB maintenance, and catalog queries.
  bulkIo,
}

/// Worker entry point signature for [LyraNativeBridge] isolate lanes.
@visibleForTesting
typedef LyraWorkerEntryPoint = void Function(LyraWorkerInitConfig config);

/// Production asynchronous native bridge executing C++ operations across two
/// isolated background lanes:
///
/// - **Fast Audio Lane** ([LyraWorkerLane.fastAudio]): owns `lyra_init` /
///   `lyra_deinit`, hosts `NativeCallable.listener` for push events, and
///   handles real-time `audio.*` commands so playback is never head-of-line
///   blocked by bulk IO.
/// - **Bulk IO Lane** ([LyraWorkerLane.bulkIo]): handles imports, metadata
///   probing, waveform extraction, `cas.*`, `db.*`, `library.query_tracks`,
///   and catalog/CRUD commands.
class LyraNativeBridge extends MockLyraBridge {
  /// Shared singleton instance for backward compatibility.
  static LyraNativeBridge get instance {
    final current = LyraBridge.instance;
    if (current is LyraNativeBridge) {
      return current;
    }
    final bridge = LyraNativeBridge();
    LyraBridge.setInstance(bridge);
    return bridge;
  }

  /// Sets or replaces the shared singleton instance.
  static void setInstance(LyraNativeBridge bridge) {
    LyraBridge.setInstance(bridge);
  }

  /// Resets the shared singleton instance synchronously.
  static void resetInstance() {
    LyraBridge.resetInstance();
  }

  /// Awaits disposal of the current shared singleton instance before resetting it.
  static Future<void> resetInstanceAsync() => LyraBridge.resetInstanceAsync();

  /// Determines which background worker lane executes [command].
  ///
  /// Real-time `audio.*` commands (excluding `audio.get_waveform`, which
  /// decodes full audio files) route to [LyraWorkerLane.fastAudio]. All other
  /// commands route to [LyraWorkerLane.bulkIo].
  static LyraWorkerLane routeCommandToLane(String command) {
    if (command.startsWith('audio.') && command != 'audio.get_waveform') {
      return LyraWorkerLane.fastAudio;
    }
    return LyraWorkerLane.bulkIo;
  }

  /// Parses a raw JSON event payload emitted by the native core into a map.
  ///
  /// Returns `null` if [rawJson] is empty, malformed, or not a JSON object.
  static Map<String, dynamic>? parseEventJson(String rawJson) {
    if (rawJson.isEmpty) {
      return null;
    }
    try {
      final dynamic decoded = jsonDecode(rawJson);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      if (decoded is Map) {
        return decoded.map((k, v) => MapEntry(k.toString(), v));
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  final LyraWorkerEntryPoint _fastAudioWorkerEntry;
  final LyraWorkerEntryPoint _bulkIoWorkerEntry;
  final bool _skipLibraryPrecheck;
  final bool _skipNativeFallbackDeinit;
  final Duration _bulkShutdownTimeout;
  final Duration _audioShutdownTimeout;

  bool _nativeInitialized = false;
  bool _mockMode = false;
  bool _nativeDisposed = false;
  bool _nativeCoreMayBeInitialized = false;

  Future<void>? _initFuture;
  Future<void>? _disposeFuture;

  _WorkerLaneHandle? _fastAudioLane;
  _WorkerLaneHandle? _bulkIoLane;
  String? _activeDynamicLibraryPath;

  int _requestCounter = 0;

  LyraNativeBridge()
    : _fastAudioWorkerEntry = _fastAudioWorkerEntryPoint,
      _bulkIoWorkerEntry = _bulkIoWorkerEntryPoint,
      _skipLibraryPrecheck = false,
      _skipNativeFallbackDeinit = false,
      _bulkShutdownTimeout = const Duration(seconds: 2),
      _audioShutdownTimeout = const Duration(seconds: 5),
      super();

  /// Test-only constructor allowing custom worker entry points and shutdown
  /// timeouts to verify dual-lane isolation, crash fail-fast, and non-blocking
  /// teardown deterministically without requiring a compiled native library.
  @visibleForTesting
  LyraNativeBridge.forTesting({
    LyraWorkerEntryPoint? fastAudioWorkerEntry,
    LyraWorkerEntryPoint? bulkIoWorkerEntry,
    bool skipLibraryPrecheck = true,
    bool skipNativeFallbackDeinit = true,
    Duration bulkShutdownTimeout = const Duration(milliseconds: 250),
    Duration audioShutdownTimeout = const Duration(milliseconds: 500),
  }) : _fastAudioWorkerEntry =
           fastAudioWorkerEntry ?? _fastAudioWorkerEntryPoint,
       _bulkIoWorkerEntry = bulkIoWorkerEntry ?? _bulkIoWorkerEntryPoint,
       _skipLibraryPrecheck = skipLibraryPrecheck,
       _skipNativeFallbackDeinit = skipNativeFallbackDeinit,
       _bulkShutdownTimeout = bulkShutdownTimeout,
       _audioShutdownTimeout = audioShutdownTimeout,
       super();

  /// Exposes the active Fast Audio worker isolate for white-box tests.
  @visibleForTesting
  Isolate? get debugFastAudioIsolate => _fastAudioLane?.isolate;

  /// Exposes the active Bulk IO worker isolate for white-box tests.
  @visibleForTesting
  Isolate? get debugBulkIoIsolate => _bulkIoLane?.isolate;

  /// Whether persistent exit listeners are currently attached to both lanes.
  @visibleForTesting
  bool get debugHasPersistentExitListeners =>
      (_fastAudioLane?.exitSubscription != null) &&
      (_bulkIoLane?.exitSubscription != null);

  @override
  bool get isMockMode => _mockMode;

  @override
  bool get isInitialized => _nativeInitialized && !_nativeDisposed;

  @override
  bool get isDisposed => _nativeDisposed || super.isDisposed;

  /// Initializes the bridge.
  ///
  /// If [forceMock] is true or if dynamic library loading / native init fails
  /// with [enableMockFallback] enabled, the bridge operates in mock fallback mode.
  @override
  Future<void> initialize({
    String? storageRoot,
    String? dynamicLibraryPath,
    bool enableMockFallback = true,
    bool forceMock = false,
  }) async {
    if (_nativeDisposed) {
      throw const LyraBridgeException(
        'Cannot initialize a disposed LyraNativeBridge.',
      );
    }

    if (_nativeInitialized) {
      return;
    }

    if (_initFuture != null) {
      return _initFuture!;
    }

    final future = _initializeInternal(
      storageRoot: storageRoot,
      dynamicLibraryPath: dynamicLibraryPath,
      enableMockFallback: enableMockFallback,
      forceMock: forceMock,
    );
    _initFuture = future;
    try {
      await future;
    } finally {
      if (identical(_initFuture, future)) {
        _initFuture = null;
      }
    }
  }

  Future<void> _initializeInternal({
    String? storageRoot,
    String? dynamicLibraryPath,
    required bool enableMockFallback,
    required bool forceMock,
  }) async {
    if (forceMock) {
      _mockMode = true;
      _nativeInitialized = true;
      return;
    }

    if (storageRoot == null || storageRoot.isEmpty) {
      if (enableMockFallback) {
        _mockMode = true;
        _nativeInitialized = true;
        return;
      }
      throw const LyraBridgeException(
        'storageRoot is required to initialize native Lyra core.',
      );
    }

    try {
      if (!_skipLibraryPrecheck) {
        // Test dynamic library availability in current process first
        final dylib = LyraFfiBindings.tryLoadDynamicLibrary(
          customPath: dynamicLibraryPath,
        );

        if (dylib == null) {
          if (enableMockFallback) {
            _mockMode = true;
            _nativeInitialized = true;
            return;
          }
          throw const LyraBridgeException(
            'Lyra dynamic library not found and mock fallback is disabled.',
          );
        }
      }

      _activeDynamicLibraryPath = dynamicLibraryPath;
      await _spawnWorkerLanes(
        storageRoot: storageRoot,
        dynamicLibraryPath: dynamicLibraryPath,
      );

      if (_nativeDisposed) {
        await _teardownWorkerIsolates();
        throw const LyraBridgeException(
          'LyraNativeBridge was disposed during initialization.',
        );
      }

      _mockMode = false;
      _nativeInitialized = true;
    } catch (e) {
      await _teardownWorkerIsolates();
      if (_nativeDisposed) {
        if (e is LyraBridgeException) {
          rethrow;
        }
        throw const LyraBridgeException(
          'LyraNativeBridge was disposed during initialization.',
        );
      }
      if (enableMockFallback) {
        _mockMode = true;
        _nativeInitialized = true;
      } else {
        if (e is LyraBridgeException) {
          rethrow;
        }
        throw LyraBridgeException(
          'Failed to initialize native bridge: $e',
          details: {'error': e.toString()},
        );
      }
    }
  }

  /// Spawns both worker lanes: Fast Audio first (initializing `lyra_init` and
  /// registering `NativeCallable.listener`), then Bulk IO.
  Future<void> _spawnWorkerLanes({
    required String storageRoot,
    String? dynamicLibraryPath,
  }) async {
    final audioHandle = await _spawnLane(
      lane: LyraWorkerLane.fastAudio,
      entryPoint: _fastAudioWorkerEntry,
      storageRoot: storageRoot,
      dynamicLibraryPath: dynamicLibraryPath,
    );
    _fastAudioLane = audioHandle;
    _nativeCoreMayBeInitialized = !_skipNativeFallbackDeinit;

    if (_nativeDisposed) {
      return;
    }

    final bulkHandle = await _spawnLane(
      lane: LyraWorkerLane.bulkIo,
      entryPoint: _bulkIoWorkerEntry,
      storageRoot: storageRoot,
      dynamicLibraryPath: dynamicLibraryPath,
    );
    _bulkIoLane = bulkHandle;
  }

  /// Spawns a single worker lane with persistent `onExit` and `onError`
  /// listeners that remain active for the entire lifetime of the isolate.
  Future<_WorkerLaneHandle> _spawnLane({
    required LyraWorkerLane lane,
    required LyraWorkerEntryPoint entryPoint,
    required String storageRoot,
    String? dynamicLibraryPath,
  }) async {
    final handle = _WorkerLaneHandle(lane);
    final initReceivePort = ReceivePort();
    final handshakeCompleter = Completer<Object?>();

    final initSub = initReceivePort.listen((message) {
      if (!handshakeCompleter.isCompleted) {
        handshakeCompleter.complete(message);
      }
    });

    handle.responseReceivePort = ReceivePort();
    handle.responseSubscription = handle.responseReceivePort!.listen(
      (message) => _handleLaneMessage(handle, message),
      onError: (Object error) {
        handle.failAllPending(
          LyraBridgeException(
            '${handle.label} worker isolate communication error: $error',
          ),
        );
      },
      onDone: () {
        if (!handle.shuttingDown && !_nativeDisposed) {
          handle.failAllPending(
            StateError(
              'Lyra ${handle.label} worker isolate channel closed unexpectedly.',
            ),
          );
        }
      },
    );

    handle.errorReceivePort = ReceivePort();
    handle.errorSubscription = handle.errorReceivePort!.listen((dynamic msg) {
      if (msg is List && msg.isNotEmpty) {
        handle.lastError = msg.first?.toString();
      } else if (msg != null) {
        handle.lastError = msg.toString();
      }
    });

    // Persistent onExit port — attached atomically via Isolate.spawn(onExit:)
    // and intentionally kept alive after handshake so unexpected crashes fail
    // all pending completers immediately with a descriptive StateError.
    handle.exitReceivePort = ReceivePort();
    handle.exitSubscription = handle.exitReceivePort!.listen((_) {
      if (!handshakeCompleter.isCompleted) {
        handshakeCompleter.complete(null);
      }
      _handleLaneUnexpectedExit(handle);
    });

    try {
      final isolate = await Isolate.spawn(
        entryPoint,
        LyraWorkerInitConfig(
          lane: lane,
          handshakeSendPort: initReceivePort.sendPort,
          eventSendPort: handle.responseReceivePort!.sendPort,
          storageRoot: storageRoot,
          dynamicLibraryPath: dynamicLibraryPath,
        ),
        onExit: handle.exitReceivePort!.sendPort,
        onError: handle.errorReceivePort!.sendPort,
        errorsAreFatal: true,
        debugName: 'lyra_${handle.label}_worker',
      );
      handle.isolate = isolate;

      final dynamic rawHandshake = await handshakeCompleter.future;
      if (rawHandshake is! LyraWorkerHandshake) {
        throw LyraBridgeException(
          '${handle.label} worker isolate terminated unexpectedly during startup.',
        );
      }

      if (!rawHandshake.success || rawHandshake.workerSendPort == null) {
        throw LyraBridgeException(
          rawHandshake.errorMessage ??
              '${handle.label} isolate worker failed during startup initialization.',
        );
      }

      handle.sendPort = rawHandshake.workerSendPort;
      return handle;
    } catch (_) {
      handle.shuttingDown = true;
      handle.isolate?.kill(priority: Isolate.immediate);
      handle.isolate = null;
      handle.sendPort = null;
      await handle.closePorts();
      rethrow;
    } finally {
      await initSub.cancel();
      initReceivePort.close();
    }
  }

  /// Handles unexpected exit of either worker lane, failing all pending
  /// requests for that lane immediately with a descriptive [StateError]
  /// without disturbing the other lane.
  void _handleLaneUnexpectedExit(_WorkerLaneHandle handle) {
    if (handle.exited) {
      return;
    }
    handle.exited = true;
    handle.sendPort = null;
    handle.isolate = null;

    if (handle.shuttingDown || _nativeDisposed) {
      return;
    }

    final detail = handle.lastError != null
        ? ' Last error: ${handle.lastError}'
        : '';
    handle.failAllPending(
      StateError(
        'Lyra ${handle.label} worker isolate exited unexpectedly.$detail',
      ),
    );
    unawaited(handle.closePorts());
  }

  /// Handles response and push-event messages delivered from a worker lane.
  void _handleLaneMessage(_WorkerLaneHandle handle, dynamic message) {
    if (message is LyraWorkerEvent) {
      if (!_nativeDisposed) {
        emitMockEvent(message.event);
      }
      return;
    }

    if (message is LyraWorkerResponse) {
      final completer = handle.pendingRequests.remove(message.requestId);
      if (completer != null && !completer.isCompleted) {
        if (message.error != null) {
          completer.completeError(
            LyraBridgeException(
              message.error!,
              code: message.code ?? 500,
              details: message.data,
            ),
          );
        } else {
          completer.complete(message.data ?? <String, dynamic>{});
        }
      }
    }
  }

  /// Coordinates orderly shutdown across both worker lanes without ever
  /// blocking the main UI thread on synchronous FFI `deinit()`.
  ///
  /// Shutdown order:
  /// 1. Bulk IO lane drains/stops first so no new DB/CAS calls race with teardown.
  /// 2. Fast Audio lane unregisters `NativeCallable.listener`, calls `lyra_deinit()`,
  ///    drains queued native event strings, and closes `NativeCallable`.
  /// 3. If Fast Audio lane could not acknowledge teardown (e.g. crashed earlier
  ///    or timed out), best-effort native cleanup runs in a detached background
  ///    isolate — NEVER synchronously on the main UI thread.
  Future<void> _teardownWorkerIsolates() async {
    final bulkLane = _bulkIoLane;
    final audioLane = _fastAudioLane;
    final activeLibPath = _activeDynamicLibraryPath;
    final shouldFallbackDeinit = _nativeCoreMayBeInitialized;

    _bulkIoLane = null;
    _fastAudioLane = null;
    _activeDynamicLibraryPath = null;
    _nativeCoreMayBeInitialized = false;

    if (bulkLane != null) {
      await _shutdownLane(bulkLane, timeout: _bulkShutdownTimeout);
    }

    var audioLaneAcked = false;
    if (audioLane != null) {
      audioLaneAcked = await _shutdownLane(
        audioLane,
        timeout: _audioShutdownTimeout,
      );
    }

    if (audioLane != null && !audioLaneAcked && shouldFallbackDeinit) {
      await _runBackgroundFallbackDeinit(activeLibPath);
    }
  }

  Future<bool> _shutdownLane(
    _WorkerLaneHandle handle, {
    required Duration timeout,
  }) async {
    handle.shuttingDown = true;
    final isolate = handle.isolate;
    final sendPort = handle.sendPort;
    handle.isolate = null;
    handle.sendPort = null;

    var workerAcked = false;
    if (isolate != null && sendPort != null && !handle.exited) {
      final ackPort = ReceivePort();
      final exitWaitPort = ReceivePort();
      final doneCompleter = Completer<Object?>();

      final ackSub = ackPort.listen((message) {
        if (!doneCompleter.isCompleted) {
          doneCompleter.complete(message);
        }
      });
      final exitSub = exitWaitPort.listen((_) {
        if (!doneCompleter.isCompleted) {
          doneCompleter.complete(null);
        }
      });

      isolate.addOnExitListener(exitWaitPort.sendPort);
      try {
        sendPort.send(LyraWorkerDispose(ackSendPort: ackPort.sendPort));
        final dynamic ack = await doneCompleter.future.timeout(timeout);
        workerAcked = ack == true;
      } catch (_) {
        // Timeout or isolate exited before acknowledging; terminate isolate
        // below without blocking the main UI thread on native FFI calls.
      } finally {
        isolate.removeOnExitListener(exitWaitPort.sendPort);
        await ackSub.cancel();
        await exitSub.cancel();
        ackPort.close();
        exitWaitPort.close();
        if (!handle.exited) {
          isolate.kill(priority: Isolate.immediate);
        }
      }
    } else if (isolate != null && !handle.exited) {
      isolate.kill(priority: Isolate.immediate);
    }

    await handle.closePorts();
    return workerAcked;
  }

  /// Runs fallback native `unregisterOwnedEventCallback()` + `deinit()` on a
  /// detached background isolate so the main UI thread never blocks waiting on
  /// in-flight C++ locks.
  Future<void> _runBackgroundFallbackDeinit(String? dynamicLibraryPath) async {
    final donePort = ReceivePort();
    final exitPort = ReceivePort();
    final completer = Completer<void>();

    final doneSub = donePort.listen((_) {
      if (!completer.isCompleted) {
        completer.complete();
      }
    });
    final exitSub = exitPort.listen((_) {
      if (!completer.isCompleted) {
        completer.complete();
      }
    });

    try {
      await Isolate.spawn(
        _fallbackNativeDeinitEntry,
        _FallbackDeinitConfig(
          dynamicLibraryPath: dynamicLibraryPath,
          doneSendPort: donePort.sendPort,
        ),
        onExit: exitPort.sendPort,
        debugName: 'lyra_fallback_deinit',
      );
      await completer.future.timeout(const Duration(seconds: 2));
    } catch (_) {
      // Best-effort off-main-thread teardown: never block the UI thread if
      // native deinit is waiting on an in-flight slow C++ command.
    } finally {
      await doneSub.cancel();
      await exitSub.cancel();
      donePort.close();
      exitPort.close();
    }
  }

  @override
  Future<Map<String, dynamic>> rawDispatch(
    Map<dynamic, dynamic> requestPayload,
  ) async {
    if (_nativeDisposed) {
      throw const LyraBridgeException('Bridge has been disposed.');
    }

    if (!_nativeInitialized) {
      // Auto-initialize with default mock fallback if not yet initialized
      await initialize(enableMockFallback: true);
    }

    if (_nativeDisposed) {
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

    if (_mockMode) {
      return dispatchMockCommand(command, params);
    }

    final lane = routeCommandToLane(command);
    final handle = lane == LyraWorkerLane.fastAudio
        ? _fastAudioLane
        : _bulkIoLane;

    if (handle == null) {
      throw LyraBridgeException(
        '${lane.name} worker isolate is not available.',
      );
    }

    if (handle.exited) {
      throw StateError(
        'Lyra ${handle.label} worker isolate is not running (exited unexpectedly).',
      );
    }

    final workerSendPort = handle.sendPort;
    final responseReceivePort = handle.responseReceivePort;
    if (workerSendPort == null || responseReceivePort == null) {
      throw LyraBridgeException(
        '${handle.label} worker isolate is not available.',
      );
    }

    final requestId = ++_requestCounter;
    final completer = Completer<Map<String, dynamic>>();
    handle.pendingRequests[requestId] = completer;

    final request = LyraWorkerRequest(
      requestId: requestId,
      commandPayload: {'command': command, 'params': params},
      responseSendPort: responseReceivePort.sendPort,
    );

    workerSendPort.send(request);

    return completer.future;
  }

  @override
  Future<void> dispose() async {
    if (_disposeFuture != null) {
      return _disposeFuture!;
    }
    if (_nativeDisposed) {
      return;
    }

    final future = _disposeInternal();
    _disposeFuture = future;
    try {
      await future;
    } finally {
      if (identical(_disposeFuture, future)) {
        _disposeFuture = null;
      }
    }
  }

  Future<void> _disposeInternal() async {
    _nativeDisposed = true;
    _nativeInitialized = false;

    const disposedError = LyraBridgeException(
      'LyraNativeBridge disposed while request was pending.',
    );
    _fastAudioLane?.failAllPending(disposedError);
    _bulkIoLane?.failAllPending(disposedError);

    final pendingInit = _initFuture;
    if (pendingInit != null) {
      try {
        await pendingInit;
      } catch (_) {
        // Ignore initialization errors triggered by disposal
      }
    }

    await _teardownWorkerIsolates();
    await super.dispose();
  }
}

// ---------------------------------------------------------------------------
// Per-Lane Lifecycle State
// ---------------------------------------------------------------------------

class _WorkerLaneHandle {
  final LyraWorkerLane lane;
  Isolate? isolate;
  SendPort? sendPort;
  ReceivePort? responseReceivePort;
  StreamSubscription<dynamic>? responseSubscription;
  ReceivePort? exitReceivePort;
  StreamSubscription<dynamic>? exitSubscription;
  ReceivePort? errorReceivePort;
  StreamSubscription<dynamic>? errorSubscription;
  final Map<int, Completer<Map<String, dynamic>>> pendingRequests = {};

  bool exited = false;
  bool shuttingDown = false;
  String? lastError;

  _WorkerLaneHandle(this.lane);

  String get label =>
      lane == LyraWorkerLane.fastAudio ? 'fast-audio' : 'bulk-io';

  void failAllPending(Object error) {
    if (pendingRequests.isEmpty) {
      return;
    }
    final pending = List<Completer<Map<String, dynamic>>>.of(
      pendingRequests.values,
    );
    pendingRequests.clear();
    for (final completer in pending) {
      if (!completer.isCompleted) {
        completer.completeError(error);
      }
    }
  }

  Future<void> closePorts() async {
    final respSub = responseSubscription;
    final respPort = responseReceivePort;
    final exSub = exitSubscription;
    final exPort = exitReceivePort;
    final errSub = errorSubscription;
    final errPort = errorReceivePort;

    responseSubscription = null;
    responseReceivePort = null;
    exitSubscription = null;
    exitReceivePort = null;
    errorSubscription = null;
    errorReceivePort = null;

    await respSub?.cancel();
    respPort?.close();
    await exSub?.cancel();
    exPort?.close();
    await errSub?.cancel();
    errPort?.close();
  }
}

// ---------------------------------------------------------------------------
// Background Worker Isolate Protocol & Entry Points
// ---------------------------------------------------------------------------

@visibleForTesting
class LyraWorkerInitConfig {
  final LyraWorkerLane lane;
  final SendPort handshakeSendPort;
  final SendPort eventSendPort;
  final String storageRoot;
  final String? dynamicLibraryPath;

  const LyraWorkerInitConfig({
    required this.lane,
    required this.handshakeSendPort,
    required this.eventSendPort,
    required this.storageRoot,
    this.dynamicLibraryPath,
  });
}

@visibleForTesting
class LyraWorkerHandshake {
  final bool success;
  final SendPort? workerSendPort;
  final String? errorMessage;

  const LyraWorkerHandshake({
    required this.success,
    this.workerSendPort,
    this.errorMessage,
  });
}

@visibleForTesting
class LyraWorkerRequest {
  final int requestId;
  final Map<String, dynamic> commandPayload;
  final SendPort responseSendPort;

  const LyraWorkerRequest({
    required this.requestId,
    required this.commandPayload,
    required this.responseSendPort,
  });
}

@visibleForTesting
class LyraWorkerResponse {
  final int requestId;
  final Map<String, dynamic>? data;
  final int? code;
  final String? error;

  const LyraWorkerResponse({
    required this.requestId,
    this.data,
    this.code,
    this.error,
  });
}

@visibleForTesting
class LyraWorkerEvent {
  final Map<String, dynamic> event;

  const LyraWorkerEvent(this.event);
}

@visibleForTesting
class LyraWorkerDispose {
  final SendPort ackSendPort;

  const LyraWorkerDispose({required this.ackSendPort});
}

class _FallbackDeinitConfig {
  final String? dynamicLibraryPath;
  final SendPort doneSendPort;

  const _FallbackDeinitConfig({
    required this.dynamicLibraryPath,
    required this.doneSendPort,
  });
}

void _fallbackNativeDeinitEntry(_FallbackDeinitConfig config) {
  try {
    final bindings = LyraFfiBindings.load(
      customPath: config.dynamicLibraryPath,
    );
    bindings.unregisterOwnedEventCallback();
    bindings.deinit();
  } catch (_) {
    // Best-effort cleanup
  } finally {
    config.doneSendPort.send(true);
  }
}

void _dispatchRequestOnBindings(
  LyraFfiBindings bindings,
  LyraWorkerRequest message,
) {
  try {
    final jsonRequestStr = jsonEncode(message.commandPayload);
    final jsonResponseStr = bindings.dispatch(jsonRequestStr);
    final dynamic decoded = jsonDecode(jsonResponseStr);

    if (decoded is Map<String, dynamic>) {
      final rawCode = decoded['code'];
      final code = rawCode is num ? rawCode.toInt() : null;
      if (code != null && code >= 400) {
        final errorMap = decoded['error'];
        final errorMsg = errorMap is Map
            ? errorMap['message']?.toString()
            : null;
        message.responseSendPort.send(
          LyraWorkerResponse(
            requestId: message.requestId,
            data: decoded,
            code: code,
            error: errorMsg ?? 'Command failed with code $code',
          ),
        );
      } else {
        message.responseSendPort.send(
          LyraWorkerResponse(
            requestId: message.requestId,
            data: decoded,
            code: code ?? 200,
          ),
        );
      }
    } else {
      message.responseSendPort.send(
        LyraWorkerResponse(
          requestId: message.requestId,
          data: {'result': decoded},
          code: 200,
        ),
      );
    }
  } catch (e) {
    message.responseSendPort.send(
      LyraWorkerResponse(
        requestId: message.requestId,
        error: e.toString(),
        code: 500,
      ),
    );
  }
}

/// Fast Audio Lane entry point: owns `lyra_init` / `lyra_deinit`, hosts
/// `NativeCallable.listener` for push events, and serves real-time `audio.*`
/// commands without head-of-line blocking from bulk IO.
void _fastAudioWorkerEntryPoint(LyraWorkerInitConfig config) {
  final requestReceivePort = ReceivePort();
  LyraFfiBindings? bindings;
  NativeCallable<LyraEventCallbackNative>? eventCallable;
  var coreInitialized = false;
  var callbackRegistered = false;
  var disposing = false;

  Future<void> cleanupNative({required bool drainQueuedEvents}) async {
    disposing = true;
    if (bindings != null && callbackRegistered) {
      try {
        bindings.unregisterOwnedEventCallback();
      } catch (_) {}
      callbackRegistered = false;
    }
    if (bindings != null && coreInitialized) {
      try {
        bindings.deinit();
      } catch (_) {}
      coreInitialized = false;
    }
    if (drainQueuedEvents && eventCallable != null) {
      // Drain any NativeCallable.listener messages posted before
      // unregisterOwnedEventCallback() / deinit() returned so every
      // strdup()'d C string is freed via freeString() prior to close().
      final barrier = ReceivePort();
      barrier.sendPort.send(null);
      await barrier.first;
      barrier.close();
      await Future<void>.delayed(Duration.zero);
    }
    final callable = eventCallable;
    if (callable != null) {
      try {
        callable.close();
      } catch (_) {}
      eventCallable = null;
    }
  }

  try {
    bindings = LyraFfiBindings.load(customPath: config.dynamicLibraryPath);

    final initCode = bindings.init(config.storageRoot);
    if (initCode != 0) {
      config.handshakeSendPort.send(
        LyraWorkerHandshake(
          success: false,
          errorMessage: 'lyra_init returned non-zero error code: $initCode',
        ),
      );
      requestReceivePort.close();
      return;
    }
    coreInitialized = true;

    final activeBindings = bindings;
    final callable = NativeCallable<LyraEventCallbackNative>.listener((
      Pointer<Utf8> jsonEventPtr,
      Pointer<Void> userData,
    ) {
      if (jsonEventPtr.address == 0) {
        return;
      }
      if (disposing) {
        activeBindings.freeString(jsonEventPtr);
        return;
      }
      final String rawJson;
      try {
        rawJson = jsonEventPtr.toDartString();
      } catch (_) {
        return;
      } finally {
        activeBindings.freeString(jsonEventPtr);
      }

      final parsed = LyraNativeBridge.parseEventJson(rawJson);
      if (parsed != null) {
        config.eventSendPort.send(LyraWorkerEvent(parsed));
      }
    });
    eventCallable = callable;

    activeBindings.registerOwnedEventCallback(callable.nativeFunction);
    callbackRegistered = true;

    config.handshakeSendPort.send(
      LyraWorkerHandshake(
        success: true,
        workerSendPort: requestReceivePort.sendPort,
      ),
    );
  } catch (e) {
    unawaited(
      cleanupNative(drainQueuedEvents: false).whenComplete(() {
        config.handshakeSendPort.send(
          LyraWorkerHandshake(
            success: false,
            errorMessage:
                'Failed to initialize fast-audio native bindings in isolate: $e',
          ),
        );
        requestReceivePort.close();
      }),
    );
    return;
  }

  requestReceivePort.listen((message) async {
    if (message is LyraWorkerDispose) {
      if (disposing) {
        message.ackSendPort.send(true);
        return;
      }
      await cleanupNative(drainQueuedEvents: true);
      requestReceivePort.close();
      message.ackSendPort.send(true);
      return;
    }

    if (disposing) {
      return;
    }

    if (message is LyraWorkerRequest) {
      _dispatchRequestOnBindings(bindings!, message);
    }
  });
}

/// Bulk IO Lane entry point: shares the already-initialized process-wide
/// `lyra_core` library to serve imports, probing, waveform generation,
/// `cas.*`, `db.*`, and catalog queries without blocking playback.
void _bulkIoWorkerEntryPoint(LyraWorkerInitConfig config) {
  final requestReceivePort = ReceivePort();
  LyraFfiBindings? bindings;
  var disposing = false;

  try {
    bindings = LyraFfiBindings.load(customPath: config.dynamicLibraryPath);
    config.handshakeSendPort.send(
      LyraWorkerHandshake(
        success: true,
        workerSendPort: requestReceivePort.sendPort,
      ),
    );
  } catch (e) {
    config.handshakeSendPort.send(
      LyraWorkerHandshake(
        success: false,
        errorMessage: 'Failed to load bulk-io native bindings in isolate: $e',
      ),
    );
    requestReceivePort.close();
    return;
  }

  requestReceivePort.listen((message) {
    if (message is LyraWorkerDispose) {
      disposing = true;
      requestReceivePort.close();
      message.ackSendPort.send(true);
      return;
    }

    if (disposing) {
      return;
    }

    if (message is LyraWorkerRequest) {
      _dispatchRequestOnBindings(bindings!, message);
    }
  });
}
