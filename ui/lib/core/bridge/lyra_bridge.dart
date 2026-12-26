// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'bridge_factory_web.dart'
    if (dart.library.ffi) 'bridge_factory_native.dart'
    as bridge_factory;

/// Exception thrown when a bridge request fails or is rejected by the backend.
class LyraBridgeException implements Exception {
  final String message;
  final int? code;
  final Map<String, dynamic>? details;

  const LyraBridgeException(this.message, {this.code, this.details});

  @override
  String toString() => 'LyraBridgeException(code: $code, message: $message)';
}

/// Formats a bridge or generic error object into a concise user-facing message.
String formatBridgeError(Object error) {
  if (error is LyraBridgeException) return error.message;
  final text = error.toString();
  return text.startsWith('Exception: ') ? text.substring(11) : text;
}

/// Abstract contract for interacting with the Lyra backend.
abstract class LyraBridge {
  static LyraBridge? _instance;

  /// Shared singleton instance.
  static LyraBridge get instance => _instance ??= bridge_factory.createBridge();

  /// Sets or replaces the shared singleton instance.
  static void setInstance(LyraBridge bridge) {
    _instance = bridge;
  }

  /// Resets the shared singleton instance synchronously (fire-and-forget dispose).
  static void resetInstance() {
    _instance?.dispose();
    _instance = null;
  }

  /// Awaits disposal of the current shared singleton instance before resetting it.
  ///
  /// Prefer this over [resetInstance] when re-initializing a native bridge so
  /// `lyra_deinit()` completes before a new `lyra_init()` begins.
  static Future<void> resetInstanceAsync() async {
    final current = _instance;
    _instance = null;
    if (current != null) {
      await current.dispose();
    }
  }

  /// Whether the bridge is operating in non-native demo/stub mode rather than
  /// against the native C++ Core.
  ///
  /// UI components (such as `LyraLocalImage`, `LyraCoverMosaic`, `ImportModal`,
  /// and `CoreMusicService`) use this flag to skip filesystem-backed calls and
  /// present demo/stub-safe behavior.
  bool get isMockMode;

  /// Whether the bridge has been initialized and is ready to process requests.
  bool get isInitialized;

  /// Broadcast stream of JSON events pushed asynchronously from the backend.
  Stream<Map<String, dynamic>> get events;

  /// Initializes the bridge with optional [storageRoot] and [dynamicLibraryPath].
  Future<void> initialize({String? storageRoot, String? dynamicLibraryPath});

  /// Executes a named backend command with optional parameters off the UI thread.
  Future<Map<String, dynamic>> executeCommand(
    String action, [
    Map<String, dynamic>? params,
  ]);

  /// Dispatches a raw request map (containing `command` or `action` and `params`).
  Future<Map<String, dynamic>> rawDispatch(
    Map<dynamic, dynamic> requestPayload,
  );

  /// Retrieves detected audio output devices and currently active device.
  Future<Map<String, dynamic>> listAudioDevices();

  /// Switches active audio output device by [deviceId].
  Future<Map<String, dynamic>> setAudioOutputDevice(String deviceId);

  /// Disposes of active background isolates and communication channels.
  Future<void> dispose();
}
