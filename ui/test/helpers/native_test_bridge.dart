// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:ui/core/ffi/ffi.dart';

/// Test harness wrapping a real [LyraNativeBridge] backed by an isolated
/// temporary storage directory (never `:memory:` SQLite, since C++ Core uses
/// WAL mode, thread-local connections, and CAS directories).
class NativeTestBridge {
  /// Live native bridge instance initialized against [tempDir].
  final LyraNativeBridge bridge;

  /// Isolated temporary storage root created for this test session.
  final Directory tempDir;

  final bool _installedAsSingleton;
  bool _disposed = false;

  NativeTestBridge._({
    required this.bridge,
    required this.tempDir,
    required bool installedAsSingleton,
  }) : _installedAsSingleton = installedAsSingleton;

  /// Resolves a loadable path (or system library name) for `lyra_core`, or
  /// returns `null` when no compiled native library is available.
  static String? resolveLibraryPath({String? customPath}) {
    final candidates = LyraFfiBindings.getSearchPaths(
      customPath: customPath,
      allowDevPaths: customPath == null ? true : null,
    );

    final seen = <String>{};
    for (final candidate in candidates) {
      if (!seen.add(candidate)) continue;
      if (candidate.contains('/') || candidate.contains('\\')) {
        final file = File(candidate);
        if (!file.existsSync()) continue;
        final absolutePath = file.absolute.path;
        if (LyraFfiBindings.tryLoadDynamicLibrary(customPath: absolutePath) !=
            null) {
          return absolutePath;
        }
      } else if (LyraFfiBindings.tryLoadDynamicLibrary(customPath: candidate) !=
          null) {
        return candidate;
      }
    }

    return null;
  }

  /// Whether a compiled `lyra_core` dynamic library can be resolved and loaded.
  static bool get isAvailable => resolveLibraryPath() != null;

  /// Creates an isolated temp directory, initializes a real [LyraNativeBridge],
  /// and optionally installs it as [LyraBridge.instance].
  static Future<NativeTestBridge> create({
    bool installAsSingleton = false,
    String? dynamicLibraryPath,
  }) async {
    final libPath = resolveLibraryPath(customPath: dynamicLibraryPath);
    if (libPath == null) {
      throw StateError(
        'Native lyra_core library could not be resolved for NativeTestBridge.',
      );
    }

    final tempDir = Directory.systemTemp.createTempSync('lyra_test_');
    final bridge = LyraNativeBridge();

    try {
      await bridge.initialize(
        storageRoot: tempDir.path,
        dynamicLibraryPath: libPath,
      );
      if (installAsSingleton) {
        LyraBridge.setInstance(bridge);
      }
      return NativeTestBridge._(
        bridge: bridge,
        tempDir: tempDir,
        installedAsSingleton: installAsSingleton,
      );
    } catch (_) {
      try {
        await bridge.dispose();
      } finally {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      }
      rethrow;
    }
  }

  /// Broadcast stream of native push events from [bridge].
  Stream<Map<String, dynamic>> get events => bridge.events;

  /// Dispatches a named backend command through [bridge].
  Future<Map<String, dynamic>> executeCommand(
    String action, [
    Map<String, dynamic>? params,
  ]) => bridge.executeCommand(action, params);

  /// Dispatches a raw request map through [bridge].
  Future<Map<String, dynamic>> rawDispatch(
    Map<dynamic, dynamic> requestPayload,
  ) => bridge.rawDispatch(requestPayload);

  /// Disposes [bridge] (resetting [LyraBridge] singleton when installed) and
  /// recursively deletes [tempDir]. Safe to call multiple times.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;

    try {
      if (_installedAsSingleton) {
        await LyraBridge.resetInstanceAsync();
      }
      if (!bridge.isDisposed) {
        await bridge.dispose();
      }
    } finally {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    }
  }
}
