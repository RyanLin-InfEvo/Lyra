// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import '../bridge/lyra_bridge.dart';
import '../bridge/mock_lyra_bridge.dart';
import 'lyra_ffi_bindings.dart';

export '../bridge/lyra_bridge.dart';
export '../bridge/mock_lyra_bridge.dart';

/// Production asynchronous native bridge executing C++ operations via background [Isolate].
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

  bool _nativeInitialized = false;
  bool _mockMode = false;
  bool _nativeDisposed = false;

  Future<void>? _initFuture;
  Future<void>? _disposeFuture;

  Isolate? _workerIsolate;
  SendPort? _workerSendPort;
  ReceivePort? _responseReceivePort;
  StreamSubscription<dynamic>? _responseSubscription;
  String? _activeDynamicLibraryPath;

  int _requestCounter = 0;
  final Map<int, Completer<Map<String, dynamic>>> _pendingRequests = {};

  LyraNativeBridge() : super();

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

      _activeDynamicLibraryPath = dynamicLibraryPath;
      await _spawnWorkerIsolate(
        storageRoot: storageRoot,
        dynamicLibraryPath: dynamicLibraryPath,
      );

      if (_nativeDisposed) {
        await _teardownWorkerIsolate();
        throw const LyraBridgeException(
          'LyraNativeBridge was disposed during initialization.',
        );
      }

      _mockMode = false;
      _nativeInitialized = true;
    } catch (e) {
      await _teardownWorkerIsolate();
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

  /// Spawns background worker isolate and establishes handshake.
  Future<void> _spawnWorkerIsolate({
    required String storageRoot,
    String? dynamicLibraryPath,
  }) async {
    final initReceivePort = ReceivePort();
    _responseReceivePort = ReceivePort();
    _responseSubscription = _responseReceivePort!.listen(
      _handleWorkerMessage,
      onError: (error) {
        for (final completer in _pendingRequests.values) {
          if (!completer.isCompleted) {
            completer.completeError(
              LyraBridgeException('Worker isolate communication error: $error'),
            );
          }
        }
        _pendingRequests.clear();
      },
      onDone: () {
        for (final completer in _pendingRequests.values) {
          if (!completer.isCompleted) {
            completer.completeError(
              const LyraBridgeException(
                'Worker isolate terminated unexpectedly.',
              ),
            );
          }
        }
        _pendingRequests.clear();
      },
    );

    Isolate? isolate;
    try {
      isolate = await Isolate.spawn(
        _isolateWorkerEntry,
        _IsolateInitConfig(
          handshakeSendPort: initReceivePort.sendPort,
          eventSendPort: _responseReceivePort!.sendPort,
          storageRoot: storageRoot,
          dynamicLibraryPath: dynamicLibraryPath,
        ),
      );
      _workerIsolate = isolate;
      isolate.addOnExitListener(initReceivePort.sendPort);

      final dynamic rawHandshake = await initReceivePort.first;
      if (rawHandshake is! _IsolateHandshakeMessage) {
        throw const LyraBridgeException(
          'Worker isolate terminated unexpectedly during startup.',
        );
      }

      if (!rawHandshake.success || rawHandshake.workerSendPort == null) {
        throw LyraBridgeException(
          rawHandshake.errorMessage ??
              'Isolate worker failed during startup initialization.',
        );
      }

      _workerSendPort = rawHandshake.workerSendPort;
    } finally {
      isolate?.removeOnExitListener(initReceivePort.sendPort);
      initReceivePort.close();
    }
  }

  /// Handles response and push-event messages delivered from the background worker.
  void _handleWorkerMessage(dynamic message) {
    if (message is _IsolateEventMessage) {
      if (!_nativeDisposed) {
        emitMockEvent(message.event);
      }
      return;
    }

    if (message is _IsolateResponseMessage) {
      final completer = _pendingRequests.remove(message.requestId);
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

  /// Gracefully tears down the background worker isolate, ensuring the native
  /// event callback is unregistered, `lyra_deinit()` completes, queued native
  /// event strings are drained and freed, and `NativeCallable` is closed before
  /// terminating the isolate.
  Future<void> _teardownWorkerIsolate() async {
    final isolate = _workerIsolate;
    final sendPort = _workerSendPort;
    final activeLibPath = _activeDynamicLibraryPath;
    _workerIsolate = null;
    _workerSendPort = null;
    _activeDynamicLibraryPath = null;

    var workerAcked = false;
    if (isolate != null && sendPort != null) {
      final ackPort = ReceivePort();
      isolate.addOnExitListener(ackPort.sendPort);
      try {
        sendPort.send(_IsolateDisposeMessage(ackSendPort: ackPort.sendPort));
        final dynamic ack = await ackPort.first.timeout(
          const Duration(seconds: 5),
        );
        workerAcked = ack == true;
      } catch (_) {
        // Timeout or isolate already terminated; force kill and run fallback below
      } finally {
        isolate.removeOnExitListener(ackPort.sendPort);
        ackPort.close();
        isolate.kill(priority: Isolate.immediate);
      }

      if (!workerAcked) {
        try {
          final fallbackBindings = LyraFfiBindings.load(
            customPath: activeLibPath,
          );
          fallbackBindings.unregisterOwnedEventCallback();
          fallbackBindings.deinit();
        } catch (_) {
          // Best-effort native teardown when worker could not acknowledge
        }
      }
    } else if (isolate != null) {
      isolate.kill(priority: Isolate.immediate);
    }

    final sub = _responseSubscription;
    final port = _responseReceivePort;
    _responseSubscription = null;
    _responseReceivePort = null;
    await sub?.cancel();
    port?.close();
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

    final workerSendPort = _workerSendPort;
    final responseReceivePort = _responseReceivePort;
    if (workerSendPort == null || responseReceivePort == null) {
      throw const LyraBridgeException('Worker isolate is not available.');
    }

    final requestId = ++_requestCounter;
    final completer = Completer<Map<String, dynamic>>();
    _pendingRequests[requestId] = completer;

    final request = _IsolateRequestMessage(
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

    for (final completer in _pendingRequests.values) {
      if (!completer.isCompleted) {
        completer.completeError(
          const LyraBridgeException(
            'LyraNativeBridge disposed while request was pending.',
          ),
        );
      }
    }
    _pendingRequests.clear();

    final pendingInit = _initFuture;
    if (pendingInit != null) {
      try {
        await pendingInit;
      } catch (_) {
        // Ignore initialization errors triggered by disposal
      }
    }

    await _teardownWorkerIsolate();
    await super.dispose();
  }
}

// ---------------------------------------------------------------------------
// Background Worker Isolate Implementation
// ---------------------------------------------------------------------------

class _IsolateInitConfig {
  final SendPort handshakeSendPort;
  final SendPort eventSendPort;
  final String storageRoot;
  final String? dynamicLibraryPath;

  const _IsolateInitConfig({
    required this.handshakeSendPort,
    required this.eventSendPort,
    required this.storageRoot,
    this.dynamicLibraryPath,
  });
}

class _IsolateHandshakeMessage {
  final bool success;
  final SendPort? workerSendPort;
  final String? errorMessage;

  const _IsolateHandshakeMessage({
    required this.success,
    this.workerSendPort,
    this.errorMessage,
  });
}

class _IsolateRequestMessage {
  final int requestId;
  final Map<String, dynamic> commandPayload;
  final SendPort responseSendPort;

  const _IsolateRequestMessage({
    required this.requestId,
    required this.commandPayload,
    required this.responseSendPort,
  });
}

class _IsolateResponseMessage {
  final int requestId;
  final Map<String, dynamic>? data;
  final int? code;
  final String? error;

  const _IsolateResponseMessage({
    required this.requestId,
    this.data,
    this.code,
    this.error,
  });
}

class _IsolateEventMessage {
  final Map<String, dynamic> event;

  const _IsolateEventMessage(this.event);
}

class _IsolateDisposeMessage {
  final SendPort ackSendPort;

  const _IsolateDisposeMessage({required this.ackSendPort});
}

/// Worker entry point executed inside background [Isolate].
void _isolateWorkerEntry(_IsolateInitConfig config) {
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
        _IsolateHandshakeMessage(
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
        config.eventSendPort.send(_IsolateEventMessage(parsed));
      }
    });
    eventCallable = callable;

    activeBindings.registerOwnedEventCallback(callable.nativeFunction);
    callbackRegistered = true;

    config.handshakeSendPort.send(
      _IsolateHandshakeMessage(
        success: true,
        workerSendPort: requestReceivePort.sendPort,
      ),
    );
  } catch (e) {
    unawaited(
      cleanupNative(drainQueuedEvents: false).whenComplete(() {
        config.handshakeSendPort.send(
          _IsolateHandshakeMessage(
            success: false,
            errorMessage: 'Failed to load native bindings in isolate: $e',
          ),
        );
        requestReceivePort.close();
      }),
    );
    return;
  }

  requestReceivePort.listen((message) async {
    if (message is _IsolateDisposeMessage) {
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

    if (message is _IsolateRequestMessage) {
      try {
        final jsonRequestStr = jsonEncode(message.commandPayload);
        final jsonResponseStr = bindings!.dispatch(jsonRequestStr);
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
              _IsolateResponseMessage(
                requestId: message.requestId,
                data: decoded,
                code: code,
                error: errorMsg ?? 'Command failed with code $code',
              ),
            );
          } else {
            message.responseSendPort.send(
              _IsolateResponseMessage(
                requestId: message.requestId,
                data: decoded,
                code: code ?? 200,
              ),
            );
          }
        } else {
          message.responseSendPort.send(
            _IsolateResponseMessage(
              requestId: message.requestId,
              data: {'result': decoded},
              code: 200,
            ),
          );
        }
      } catch (e) {
        message.responseSendPort.send(
          _IsolateResponseMessage(
            requestId: message.requestId,
            error: e.toString(),
            code: 500,
          ),
        );
      }
    }
  });
}
