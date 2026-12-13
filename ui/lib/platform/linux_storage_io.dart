// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_linux/path_provider_linux.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences_linux/shared_preferences_linux.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';
import 'package:xdg_directories/xdg_directories.dart' as xdg;

export 'package:path_provider_linux/path_provider_linux.dart'
    show PathProviderLinux;
export 'package:path_provider_platform_interface/path_provider_platform_interface.dart'
    show PathProviderPlatform;

const String _defaultPreferencesFileName = 'shared_preferences';
const String _defaultPreferencesPrefix = 'flutter.';

int _atomicTempWriteSeq = 0;

/// Atomically writes [content] (UTF-8) to [targetFile] using:
/// 1. Write to a sibling temporary file in the same directory
/// 2. Flush & `fsync` (`RandomAccessFile.flushSync()`)
/// 3. Atomic POSIX `renameSync` onto [targetFile]
///
/// Cleans up the temporary file on any failure before rethrowing.
void writeFileAtomicallySync(File targetFile, String content) {
  final parentDir = targetFile.parent;
  if (!parentDir.existsSync()) {
    parentDir.createSync(recursive: true);
  }
  final tmpFile = File('${targetFile.path}.$pid.${_atomicTempWriteSeq++}.tmp');
  RandomAccessFile? raf;
  try {
    final bytes = utf8.encode(content);
    raf = tmpFile.openSync(mode: FileMode.writeOnly);
    raf.writeFromSync(bytes);
    raf.flushSync();
    raf.closeSync();
    raf = null;
    tmpFile.renameSync(targetFile.path);
  } catch (_) {
    try {
      raf?.closeSync();
    } catch (_) {}
    try {
      if (tmpFile.existsSync()) {
        tmpFile.deleteSync();
      }
    } catch (_) {}
    rethrow;
  }
}

/// Formats a filesystem-safe UTC timestamp for corrupt-file backups
/// (e.g. `20261213T123456Z`).
String formatCorruptBackupTimestamp(DateTime timestamp) {
  final utc = timestamp.toUtc();
  final y = utc.year.toString().padLeft(4, '0');
  final mo = utc.month.toString().padLeft(2, '0');
  final d = utc.day.toString().padLeft(2, '0');
  final h = utc.hour.toString().padLeft(2, '0');
  final mi = utc.minute.toString().padLeft(2, '0');
  final s = utc.second.toString().padLeft(2, '0');
  return '$y$mo${d}T$h$mi${s}Z';
}

/// Backs up a corrupt preferences JSON file to `<path>.corrupt.<timestamp>`
/// and atomically initializes a clean `{}` JSON file at [prefsFile].
File backupCorruptPreferencesFile(File prefsFile, {DateTime Function()? now}) {
  final stamp = formatCorruptBackupTimestamp((now ?? DateTime.now)());
  var backupFile = File('${prefsFile.path}.corrupt.$stamp');
  var suffix = 1;
  while (backupFile.existsSync()) {
    backupFile = File('${prefsFile.path}.corrupt.$stamp.$suffix');
    suffix++;
  }

  prefsFile.renameSync(backupFile.path);
  writeFileAtomicallySync(prefsFile, '{}');
  debugPrint(
    '[Lyra] WARNING: Corrupt preferences JSON detected at ${prefsFile.path}; '
    'backed up to ${backupFile.path} and reset to a clean persistent store.',
  );
  return backupFile;
}

/// Parses a preferences JSON file strictly, throwing [FormatException] when
/// the file contains invalid UTF-8, malformed JSON, or a non-object root.
/// Real OS I/O failures (e.g. EACCES) propagate as [FileSystemException].
Map<String, Object> _parsePreferencesFileSync(File file) {
  final bytes = file.readAsBytesSync();
  final raw = utf8.decode(bytes);
  if (raw.trim().isEmpty) {
    return <String, Object>{};
  }
  final Object? decoded = json.decode(raw);
  if (decoded is! Map) {
    throw FormatException(
      'Preferences JSON root must be an object, found ${decoded.runtimeType}.',
    );
  }
  final result = <String, Object>{};
  decoded.forEach((key, value) {
    if (key is String && value != null) {
      result[key] = value;
    }
  });
  return result;
}

/// Atomic, crash-safe Linux implementation of [SharedPreferencesStorePlatform].
///
/// Replaces `shared_preferences_linux`'s in-place `writeAsStringSync` with
/// serialized atomic writes (`.tmp` -> `flushSync`/fsync -> `renameSync`) and
/// backs up corrupt JSON files to `.corrupt.<timestamp>` instead of failing
/// permanently into an ephemeral in-memory store.
class AtomicLinuxSharedPreferencesStore extends SharedPreferencesStorePlatform {
  /// The path provider used to locate the application support directory.
  PathProviderPlatform pathProvider;

  final Directory? _directoryOverride;
  final bool autoRecoverCorruptJson;
  final DateTime Function() _now;

  Map<String, Object>? _cachedPreferences;
  Future<void> _serialQueue = Future<void>.value();
  String? _lastCorruptBackupPath;

  AtomicLinuxSharedPreferencesStore({
    PathProviderPlatform? pathProvider,
    Directory? directoryOverride,
    this.autoRecoverCorruptJson = true,
    DateTime Function()? now,
  }) : pathProvider = pathProvider ?? PathProviderLinux(),
       _directoryOverride = directoryOverride,
       _now = now ?? DateTime.now;

  /// Backup path created during the most recent corrupt-JSON recovery, if any.
  String? get lastCorruptBackupPath => _lastCorruptBackupPath;

  /// Clears [lastCorruptBackupPath] after a caller has surfaced it.
  void clearLastCorruptBackupPath() {
    _lastCorruptBackupPath = null;
  }

  /// Drops the in-memory cache so the next read reloads from disk.
  @visibleForTesting
  void resetCache() {
    _cachedPreferences = null;
  }

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final next = _serialQueue.then((_) => action());
    _serialQueue = next.then((_) {}, onError: (_, _) {});
    return next;
  }

  Future<File?> _getLocalDataFile() async {
    final override = _directoryOverride;
    final String? directory =
        override?.path ?? await pathProvider.getApplicationSupportPath();
    if (directory == null || directory.isEmpty) {
      return null;
    }
    return File(p.join(directory, '$_defaultPreferencesFileName.json'));
  }

  Future<Map<String, Object>> _readPreferencesLocked() async {
    if (_cachedPreferences != null) {
      return _cachedPreferences!;
    }
    final localDataFile = await _getLocalDataFile();
    if (localDataFile == null || !localDataFile.existsSync()) {
      _cachedPreferences = <String, Object>{};
      return _cachedPreferences!;
    }

    try {
      _cachedPreferences = _parsePreferencesFileSync(localDataFile);
      return _cachedPreferences!;
    } on FormatException catch (e) {
      if (!autoRecoverCorruptJson) {
        rethrow;
      }
      debugPrint(
        '[Lyra] Failed to parse preferences JSON (${localDataFile.path}): $e',
      );
      final backupFile = backupCorruptPreferencesFile(localDataFile, now: _now);
      _lastCorruptBackupPath = backupFile.path;
      _cachedPreferences = <String, Object>{};
      return _cachedPreferences!;
    }
  }

  /// Explicitly backs up a corrupt preferences file to `.corrupt.<timestamp>`,
  /// atomically writes a clean `{}`, resets cache, and returns the backup path.
  Future<String?> recoverCorruptFile() {
    return _enqueue(() async {
      final localDataFile = await _getLocalDataFile();
      if (localDataFile == null || !localDataFile.existsSync()) {
        _cachedPreferences = <String, Object>{};
        return null;
      }
      final backupFile = backupCorruptPreferencesFile(localDataFile, now: _now);
      _lastCorruptBackupPath = backupFile.path;
      _cachedPreferences = <String, Object>{};
      return backupFile.path;
    });
  }

  Future<bool> _writePreferencesLocked(Map<String, Object> preferences) async {
    try {
      final localDataFile = await _getLocalDataFile();
      if (localDataFile == null) {
        debugPrint('[Lyra] Unable to determine where to write preferences.');
        return false;
      }
      writeFileAtomicallySync(localDataFile, json.encode(preferences));
      return true;
    } catch (e, stack) {
      debugPrint('[Lyra] Error saving preferences atomically: $e\n$stack');
      return false;
    }
  }

  @override
  Future<bool> clear() {
    return clearWithParameters(
      ClearParameters(
        filter: PreferencesFilter(prefix: _defaultPreferencesPrefix),
      ),
    );
  }

  @override
  Future<bool> clearWithPrefix(String prefix) {
    return clearWithParameters(
      ClearParameters(filter: PreferencesFilter(prefix: prefix)),
    );
  }

  @override
  Future<bool> clearWithParameters(ClearParameters parameters) {
    return _enqueue(() async {
      final filter = parameters.filter;
      final preferences = await _readPreferencesLocked();
      preferences.removeWhere(
        (String key, _) =>
            key.startsWith(filter.prefix) &&
            (filter.allowList == null || filter.allowList!.contains(key)),
      );
      return _writePreferencesLocked(preferences);
    });
  }

  @override
  Future<Map<String, Object>> getAll() {
    return getAllWithParameters(
      GetAllParameters(
        filter: PreferencesFilter(prefix: _defaultPreferencesPrefix),
      ),
    );
  }

  @override
  Future<Map<String, Object>> getAllWithPrefix(String prefix) {
    return getAllWithParameters(
      GetAllParameters(filter: PreferencesFilter(prefix: prefix)),
    );
  }

  @override
  Future<Map<String, Object>> getAllWithParameters(
    GetAllParameters parameters,
  ) {
    return _enqueue(() async {
      final filter = parameters.filter;
      final withPrefix = Map<String, Object>.from(
        await _readPreferencesLocked(),
      );
      withPrefix.removeWhere(
        (String key, _) =>
            !(key.startsWith(filter.prefix) &&
                (filter.allowList?.contains(key) ?? true)),
      );
      return withPrefix;
    });
  }

  @override
  Future<bool> remove(String key) {
    return _enqueue(() async {
      final preferences = await _readPreferencesLocked();
      preferences.remove(key);
      return _writePreferencesLocked(preferences);
    });
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    return _enqueue(() async {
      final preferences = await _readPreferencesLocked();
      preferences[key] = value;
      return _writePreferencesLocked(preferences);
    });
  }
}

/// Atomic, crash-safe Linux implementation of [SharedPreferencesAsyncPlatform].
final class AtomicLinuxSharedPreferencesAsyncStore
    extends SharedPreferencesAsyncPlatform {
  /// The path provider used to locate the application support directory.
  PathProviderPlatform pathProvider;

  final Directory? _directoryOverride;
  final bool autoRecoverCorruptJson;
  final DateTime Function() _now;

  final Map<String, Map<String, Object>> _cachedByFile = {};
  Future<void> _serialQueue = Future<void>.value();
  String? _lastCorruptBackupPath;

  AtomicLinuxSharedPreferencesAsyncStore({
    PathProviderPlatform? pathProvider,
    Directory? directoryOverride,
    this.autoRecoverCorruptJson = true,
    DateTime Function()? now,
  }) : pathProvider = pathProvider ?? PathProviderLinux(),
       _directoryOverride = directoryOverride,
       _now = now ?? DateTime.now;

  /// Backup path created during the most recent corrupt-JSON recovery, if any.
  String? get lastCorruptBackupPath => _lastCorruptBackupPath;

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final next = _serialQueue.then((_) => action());
    _serialQueue = next.then((_) {}, onError: (_, _) {});
    return next;
  }

  Future<File?> _getLocalDataFile(String fileName) async {
    final override = _directoryOverride;
    final String? directory =
        override?.path ?? await pathProvider.getApplicationSupportPath();
    if (directory == null || directory.isEmpty) {
      return null;
    }
    final safeFileName = p.basename(fileName);
    return File(p.join(directory, '$safeFileName.json'));
  }

  Future<Map<String, Object>> _readPreferencesLocked(String fileName) async {
    final cached = _cachedByFile[fileName];
    if (cached != null) {
      return cached;
    }
    final localDataFile = await _getLocalDataFile(fileName);
    if (localDataFile == null || !localDataFile.existsSync()) {
      final fresh = <String, Object>{};
      _cachedByFile[fileName] = fresh;
      return fresh;
    }

    try {
      final parsed = _parsePreferencesFileSync(localDataFile);
      _cachedByFile[fileName] = parsed;
      return parsed;
    } on FormatException catch (e) {
      if (!autoRecoverCorruptJson) {
        rethrow;
      }
      debugPrint(
        '[Lyra] Failed to parse async preferences JSON (${localDataFile.path}): $e',
      );
      final backupFile = backupCorruptPreferencesFile(localDataFile, now: _now);
      _lastCorruptBackupPath = backupFile.path;
      final fresh = <String, Object>{};
      _cachedByFile[fileName] = fresh;
      return fresh;
    }
  }

  Future<void> _writePreferencesLocked(
    Map<String, Object> preferences,
    String fileName,
  ) async {
    final localDataFile = await _getLocalDataFile(fileName);
    if (localDataFile == null) {
      debugPrint('[Lyra] Unable to determine where to write preferences.');
      return;
    }
    writeFileAtomicallySync(localDataFile, json.encode(preferences));
  }

  Future<Map<String, Object>> _readAllLocked(
    Set<String>? allowList,
    SharedPreferencesOptions options,
  ) async {
    final linuxOptions =
        SharedPreferencesLinuxOptions.fromSharedPreferencesOptions(options);
    final prefs = Map<String, Object>.from(
      await _readPreferencesLocked(linuxOptions.fileName),
    );
    prefs.removeWhere((String key, _) => !(allowList?.contains(key) ?? true));
    return prefs;
  }

  Future<void> _setValue(
    String key,
    Object value,
    SharedPreferencesOptions options,
  ) {
    return _enqueue(() async {
      final linuxOptions =
          SharedPreferencesLinuxOptions.fromSharedPreferencesOptions(options);
      final preferences = await _readPreferencesLocked(linuxOptions.fileName);
      preferences[key] = value;
      await _writePreferencesLocked(preferences, linuxOptions.fileName);
    });
  }

  @override
  Future<Set<String>> getKeys(
    GetPreferencesParameters parameters,
    SharedPreferencesOptions options,
  ) async {
    return (await getPreferences(parameters, options)).keys.toSet();
  }

  @override
  Future<void> setString(
    String key,
    String value,
    SharedPreferencesOptions options,
  ) => _setValue(key, value, options);

  @override
  Future<void> setBool(
    String key,
    bool value,
    SharedPreferencesOptions options,
  ) => _setValue(key, value, options);

  @override
  Future<void> setDouble(
    String key,
    double value,
    SharedPreferencesOptions options,
  ) => _setValue(key, value, options);

  @override
  Future<void> setInt(
    String key,
    int value,
    SharedPreferencesOptions options,
  ) => _setValue(key, value, options);

  @override
  Future<void> setStringList(
    String key,
    List<String> value,
    SharedPreferencesOptions options,
  ) => _setValue(key, value, options);

  @override
  Future<String?> getString(
    String key,
    SharedPreferencesOptions options,
  ) async {
    final data = await _enqueue(() => _readAllLocked(<String>{key}, options));
    return data[key] as String?;
  }

  @override
  Future<bool?> getBool(String key, SharedPreferencesOptions options) async {
    final data = await _enqueue(() => _readAllLocked(<String>{key}, options));
    return data[key] as bool?;
  }

  @override
  Future<double?> getDouble(
    String key,
    SharedPreferencesOptions options,
  ) async {
    final data = await _enqueue(() => _readAllLocked(<String>{key}, options));
    return data[key] as double?;
  }

  @override
  Future<int?> getInt(String key, SharedPreferencesOptions options) async {
    final data = await _enqueue(() => _readAllLocked(<String>{key}, options));
    return data[key] as int?;
  }

  @override
  Future<List<String>?> getStringList(
    String key,
    SharedPreferencesOptions options,
  ) async {
    final data = await _enqueue(() => _readAllLocked(<String>{key}, options));
    return (data[key] as List<Object?>?)?.cast<String>().toList();
  }

  @override
  Future<void> clear(
    ClearPreferencesParameters parameters,
    SharedPreferencesOptions options,
  ) {
    return _enqueue(() async {
      final linuxOptions =
          SharedPreferencesLinuxOptions.fromSharedPreferencesOptions(options);
      final filter = parameters.filter;
      final preferences = await _readPreferencesLocked(linuxOptions.fileName);
      preferences.removeWhere(
        (String key, _) =>
            filter.allowList == null || filter.allowList!.contains(key),
      );
      await _writePreferencesLocked(preferences, linuxOptions.fileName);
    });
  }

  @override
  Future<Map<String, Object>> getPreferences(
    GetPreferencesParameters parameters,
    SharedPreferencesOptions options,
  ) {
    return _enqueue(() => _readAllLocked(parameters.filter.allowList, options));
  }
}

/// Synchronizes Linux SharedPreferences plugins with the configured PathProvider
/// instance and installs the atomic, crash-safe Linux preference stores.
void configureLinuxSharedPreferences(PathProviderPlatform provider) {
  if (provider is PathProviderLinux) {
    final store = SharedPreferencesStorePlatform.instance;
    if (store is SharedPreferencesLinux) {
      // ignore: invalid_use_of_visible_for_testing_member
      store.pathProvider = provider;
    }
    SharedPreferencesStorePlatform.instance = AtomicLinuxSharedPreferencesStore(
      pathProvider: provider,
    );

    final asyncStore = SharedPreferencesAsyncPlatform.instance;
    if (asyncStore is SharedPreferencesAsyncLinux) {
      // ignore: invalid_use_of_visible_for_testing_member
      asyncStore.pathProvider = provider;
    }
    SharedPreferencesAsyncPlatform.instance =
        AtomicLinuxSharedPreferencesAsyncStore(pathProvider: provider);
  }
}

/// Migrates legacy preferences from ~/.local/share/ui/shared_preferences.json
/// to ~/.local/share/lyra/shared_preferences.json.
///
/// If [legacyFile] exists and [targetFile] either does not exist or is 0 bytes,
/// atomically copies the file via temporary file to the target path, deletes the legacy file,
/// and removes the legacy directory if it is empty.
Future<void> migrateLinuxPreferences({Directory? dataHomeDir}) async {
  try {
    final baseDir = dataHomeDir ?? xdg.dataHome;
    final legacyDir = Directory(p.join(baseDir.path, 'ui'));
    final legacyFile = File(
      p.join(baseDir.path, 'ui', 'shared_preferences.json'),
    );
    final targetDir = Directory(p.join(baseDir.path, 'lyra'));
    final targetFile = File(
      p.join(baseDir.path, 'lyra', 'shared_preferences.json'),
    );

    if (legacyFile.existsSync()) {
      final targetNeedsMigration =
          !targetFile.existsSync() || targetFile.lengthSync() == 0;
      if (targetNeedsMigration) {
        if (!targetDir.existsSync()) {
          targetDir.createSync(recursive: true);
        }
        final tmpFile = File(
          p.join(targetDir.path, 'shared_preferences.json.tmp'),
        );
        if (tmpFile.existsSync()) {
          tmpFile.deleteSync();
        }
        final legacyBytes = legacyFile.readAsBytesSync();
        RandomAccessFile? raf;
        try {
          raf = tmpFile.openSync(mode: FileMode.writeOnly);
          raf.writeFromSync(legacyBytes);
          raf.flushSync();
          raf.closeSync();
          raf = null;
          tmpFile.renameSync(targetFile.path); // Atomic POSIX rename
        } catch (_) {
          try {
            raf?.closeSync();
          } catch (_) {}
          try {
            if (tmpFile.existsSync()) {
              tmpFile.deleteSync();
            }
          } catch (_) {}
          rethrow;
        }
        legacyFile.deleteSync();
        debugPrint(
          '[Lyra] Migrated shared_preferences.json atomically from legacy "ui" to "lyra".',
        );
      }

      if (legacyDir.existsSync()) {
        final remaining = legacyDir.listSync();
        if (remaining.isEmpty) {
          legacyDir.deleteSync();
          debugPrint(
            '[Lyra] Removed empty legacy directory: ${legacyDir.path}',
          );
        }
      }
    }
  } on FileSystemException catch (e, stack) {
    debugPrint(
      '[Lyra] FileSystemException during preferences migration: $e\n$stack',
    );
  } catch (e, stack) {
    debugPrint(
      '[Lyra] Failed to migrate preferences from legacy path: $e\n$stack',
    );
  }
}

/// Pure platform-path resolver for Lyra storage root without filesystem side effects.
///
/// - Linux: `<linuxDataHomePath>/lyra`
/// - macOS: `$HOME/Library/Application Support/lyra`
/// - Windows: `%APPDATA%\lyra` (falls back to `%LOCALAPPDATA%\lyra` if `APPDATA` is unset or empty)
String? resolveStorageRootPath({
  required String operatingSystem,
  required Map<String, String> environment,
  String? linuxDataHomePath,
}) {
  if (operatingSystem == 'linux') {
    if (linuxDataHomePath != null && linuxDataHomePath.isNotEmpty) {
      return p.join(linuxDataHomePath, 'lyra');
    }
    return null;
  } else if (operatingSystem == 'macos') {
    final home = environment['HOME'];
    if (home != null && home.isNotEmpty) {
      return p.join(home, 'Library', 'Application Support', 'lyra');
    }
    return null;
  } else if (operatingSystem == 'windows') {
    final rawAppData = environment['APPDATA'];
    final appData = (rawAppData != null && rawAppData.isNotEmpty)
        ? rawAppData
        : environment['LOCALAPPDATA'];
    if (appData != null && appData.isNotEmpty) {
      return p.join(appData, 'lyra');
    }
    return null;
  }
  return null;
}

/// Resolves and ensures the platform-specific Lyra storage root directory exists.
///
/// - Linux: `$XDG_DATA_HOME/lyra` (defaults to `~/.local/share/lyra`).
/// - macOS: `$HOME/Library/Application Support/lyra`.
/// - Windows: `%APPDATA%\lyra` (or `%LOCALAPPDATA%\lyra`).
///
/// An optional [dataHomeDir] can be supplied in tests to override the Linux XDG base directory.
Future<String?> resolveLyraStorageRoot({
  Directory? dataHomeDir,
  Map<String, String>? environment,
}) async {
  try {
    final env = environment ?? Platform.environment;
    final linuxDataHome = Platform.isLinux
        ? (dataHomeDir ?? xdg.dataHome).path
        : null;
    String? storagePath = resolveStorageRootPath(
      operatingSystem: Platform.operatingSystem,
      environment: env,
      linuxDataHomePath: linuxDataHome,
    );

    if (storagePath == null || storagePath.isEmpty) {
      try {
        storagePath = await PathProviderPlatform.instance
            .getApplicationSupportPath();
      } catch (_) {
        storagePath = null;
      }
    }

    if (storagePath == null || storagePath.isEmpty) {
      return null;
    }

    final dir = Directory(storagePath);
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    return dir.path;
  } catch (e, stack) {
    debugPrint('[Lyra] Failed to resolve storage root: $e\n$stack');
    return null;
  }
}
