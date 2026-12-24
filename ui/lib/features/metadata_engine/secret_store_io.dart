// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:math';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;
import 'package:xdg_directories/xdg_directories.dart' as xdg;

import 'secret_store.dart';

typedef PosixProcessRunner =
    ProcessResult Function(String executable, List<String> arguments);

typedef PosixChmodRunner = int Function(String path, int modeBits);

typedef _NativePosixChmod32 = ffi.Int32 Function(ffi.Pointer<Utf8>, ffi.Uint32);
typedef _NativePosixChmod16 = ffi.Int32 Function(ffi.Pointer<Utf8>, ffi.Uint16);
typedef _DartPosixChmod = int Function(ffi.Pointer<Utf8>, int);

typedef _NativePosixMkdir32 = ffi.Int32 Function(ffi.Pointer<Utf8>, ffi.Uint32);
typedef _NativePosixMkdir16 = ffi.Int32 Function(ffi.Pointer<Utf8>, ffi.Uint16);
typedef _DartPosixMkdir = int Function(ffi.Pointer<Utf8>, int);

typedef KeychainProcessRunner =
    Future<ProcessResult> Function(
      String executable,
      List<String> arguments, {
      String? stdinPayload,
    });

/// Desktop/IO [SecretStore] backed by an isolated local JSON file with strict
/// POSIX `0600` permissions on Linux/macOS and user-only `icacls` ACLs on
/// Windows (never stored in `lyra.db` or `shared_preferences`).
class FileSecretStore implements SecretStore {
  static int _tmpCounter = 0;
  static final Random _secureRandom = Random.secure();
  static _DartPosixChmod? _ffiPosixChmod;
  static _DartPosixMkdir? _ffiPosixMkdir;
  static final Map<String, Future<void>> _sharedWriteQueues =
      <String, Future<void>>{};

  final String _filePath;
  late final String _queueKey = _computeQueueKey(
    _filePath,
    isWindows: _isWindows,
  );
  final Map<String, String> _environment;
  final PosixProcessRunner _runProcess;
  final bool _hasCustomRunProcess;
  final PosixChmodRunner? _posixChmod;
  final bool _isWindows;
  final String? _windowsUserSidOverride;
  final String? _windowsWhoamiAccountOverride;
  String? _cachedWindowsUserSid;
  String? _cachedWindowsWhoamiAccount;
  bool _didAttemptWhoamiLookup = false;

  FileSecretStore({
    String? filePath,
    Map<String, String>? environment,
    PosixProcessRunner? runProcess,
    @visibleForTesting PosixChmodRunner? posixChmod,
    bool? isWindowsOverride,
    @visibleForTesting String? windowsUserSid,
    @visibleForTesting String? windowsWhoamiAccount,
  }) : _isWindows = isWindowsOverride ?? Platform.isWindows,
       _filePath = filePath != null
           ? _validateOverrideFilePath(
               filePath,
               isWindowsOverride: isWindowsOverride,
             )
           : resolveDefaultSecretFilePath(
               environment,
               isWindowsOverride: isWindowsOverride,
             ),
       _environment = environment == null
           ? Platform.environment
           : Map<String, String>.unmodifiable(environment),
       _runProcess = runProcess ?? Process.runSync,
       _hasCustomRunProcess = runProcess != null,
       _posixChmod = posixChmod,
       _windowsUserSidOverride = windowsUserSid,
       _windowsWhoamiAccountOverride = windowsWhoamiAccount;

  /// Resolved absolute path to the isolated secrets JSON file.
  String get filePath => _filePath;

  static String _computeQueueKey(String path, {required bool isWindows}) {
    final normalized = isWindows
        ? p.windows.normalize(path)
        : p.normalize(path);
    return isWindows ? normalized.toLowerCase() : normalized;
  }

  static final RegExp _windowsDrivePrefixRegex = RegExp(r'^[A-Za-z]:[\\/]');

  static bool _isSafeAbsolutePath(String path, {required bool allowWindows}) {
    if (path.isEmpty || _controlCharsRegex.hasMatch(path)) {
      return false;
    }
    if (path != path.trim()) {
      return false;
    }
    // Reject UNC paths (\\server\share, //server/share), Windows device/extended
    // paths (\\.\..., \\?\...), and root-relative backslash paths (\foo).
    if (path.startsWith(r'\\') ||
        path.startsWith('//') ||
        path.startsWith(r'\')) {
      return false;
    }
    if (_containsParentTraversal(path)) {
      return false;
    }
    if (allowWindows && _windowsDrivePrefixRegex.hasMatch(path)) {
      return true;
    }
    if (Platform.isWindows) {
      // On Windows, p.isAbsolute accepts drive-less root-relative "/foo";
      // require an explicit drive prefix instead.
      return false;
    }
    return p.isAbsolute(path);
  }

  static String _validateOverrideFilePath(
    String filePath, {
    bool? isWindowsOverride,
  }) {
    final effectiveWindows = isWindowsOverride ?? Platform.isWindows;
    if (_controlCharsRegex.hasMatch(filePath)) {
      throw ArgumentError.value(
        filePath,
        'overrideFilePath',
        'Secret store overrideFilePath must not contain control characters.',
      );
    }
    if (filePath != filePath.trim()) {
      throw ArgumentError.value(
        filePath,
        'overrideFilePath',
        'Secret store overrideFilePath must not have leading or trailing whitespace.',
      );
    }
    if (filePath.isEmpty ||
        filePath.endsWith('/') ||
        filePath.endsWith(r'\') ||
        filePath.split(RegExp(r'[/\\]')).last == '.') {
      throw ArgumentError.value(
        filePath,
        'overrideFilePath',
        'Secret store overrideFilePath must be an absolute file path.',
      );
    }
    if (_containsParentTraversal(filePath)) {
      throw ArgumentError.value(
        filePath,
        'overrideFilePath',
        'Secret store overrideFilePath must not contain ".." path traversal segments.',
      );
    }
    if (!_isSafeAbsolutePath(filePath, allowWindows: effectiveWindows)) {
      throw ArgumentError.value(
        filePath,
        'overrideFilePath',
        'Secret store overrideFilePath must be a safe local absolute path.',
      );
    }
    return filePath;
  }

  /// Resolves an absolute user-scoped path for `ai_secrets.json`, throwing
  /// [StateError] rather than falling back to `.` or shared `/tmp`.
  static String resolveDefaultSecretFilePath(
    Map<String, String>? environment, {
    bool? isWindowsOverride,
  }) {
    final env = environment ?? Platform.environment;
    final effectiveWindows = isWindowsOverride ?? Platform.isWindows;
    String? baseDir;
    if (effectiveWindows) {
      final appData = _lookupEnvCaseInsensitiveIn(env, 'APPDATA')?.trim();
      final userProfile = _lookupEnvCaseInsensitiveIn(
        env,
        'USERPROFILE',
      )?.trim();
      if (appData != null && _isSafeAbsolutePath(appData, allowWindows: true)) {
        baseDir = appData;
      } else if (userProfile != null &&
          _isSafeAbsolutePath(userProfile, allowWindows: true)) {
        baseDir = userProfile;
      }
    } else if (Platform.isLinux) {
      final xdgConfigHome = env['XDG_CONFIG_HOME']?.trim();
      // Per XDG Base Directory Specification, ignore relative XDG_CONFIG_HOME
      // and fall back to $HOME/.config.
      if (xdgConfigHome != null &&
          _isSafeAbsolutePath(xdgConfigHome, allowWindows: false)) {
        baseDir = xdgConfigHome;
      } else {
        final home = env['HOME']?.trim();
        if (home != null && _isSafeAbsolutePath(home, allowWindows: false)) {
          baseDir = p.join(home, '.config');
        } else if (environment == null) {
          baseDir = xdg.configHome.path;
        }
      }
    } else if (Platform.isMacOS) {
      final home = env['HOME']?.trim();
      if (home != null && _isSafeAbsolutePath(home, allowWindows: false)) {
        baseDir = p.join(home, 'Library', 'Application Support');
      }
    }

    if (baseDir == null ||
        !_isSafeAbsolutePath(baseDir, allowWindows: effectiveWindows)) {
      throw StateError(
        'Unable to resolve a safe absolute config directory for SecretStore.',
      );
    }
    if (effectiveWindows) {
      return p.windows.join(baseDir, 'lyra', 'ai_secrets.json');
    }
    return p.join(baseDir, 'lyra', 'ai_secrets.json');
  }

  Future<T> _enqueueWrite<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    final prev = _sharedWriteQueues[_queueKey] ?? Future<void>.value();
    late final Future<void> next;
    next = prev.then((_) async {
      try {
        final result = await action();
        completer.complete(result);
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      } finally {
        if (identical(_sharedWriteQueues[_queueKey], next)) {
          _sharedWriteQueues.remove(_queueKey);
        }
      }
    });
    _sharedWriteQueues[_queueKey] = next;
    return completer.future;
  }

  @override
  Future<String?> readApiKey(
    String slot, {
    bool includeEnvFallback = true,
  }) async {
    final validSlot = validateSecretStoreSlot(slot);
    final pending = _sharedWriteQueues[_queueKey];
    if (pending != null) {
      await pending;
    }
    final map = _readMapSync();
    final stored = map[validSlot]?.trim();
    if (stored != null && stored.isNotEmpty) {
      return stored;
    }
    if (includeEnvFallback) {
      // Secondary fallback/override via LYRA_LLM_API_KEY (never persisted to disk).
      return lookupEnvApiKey(_environment, caseInsensitive: _isWindows);
    }
    return null;
  }

  @override
  Future<void> writeApiKey(String slot, String? key) async {
    final validSlot = validateSecretStoreSlot(slot);
    final trimmed = key?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return deleteApiKey(validSlot);
    }
    return _enqueueWrite<void>(() async {
      final readResult = _readMapForMutationSync();
      final map = readResult.map;
      map[validSlot] = trimmed;
      if (readResult.wasCorrupt) {
        _backupCorruptFileBestEffortSync();
      }
      _writeMapAtomicallySync(map);
    });
  }

  @override
  Future<void> deleteApiKey(String slot) async {
    final validSlot = validateSecretStoreSlot(slot);
    return _enqueueWrite<void>(() async {
      final readResult = _readMapForMutationSync();
      final map = readResult.map;
      if (!readResult.wasCorrupt && !map.containsKey(validSlot)) {
        return;
      }
      map.remove(validSlot);
      // Do not retain a plaintext `.corrupt` backup when explicitly deleting.
      _writeMapAtomicallySync(map);
    });
  }

  ({Map<String, String> map, bool wasCorrupt}) _readMapForMutationSync() {
    try {
      return (map: _readMapSync(), wasCorrupt: false);
    } on StateError {
      // Corrupt JSON or non-object root: allow write/delete to recover cleanly
      // after all symlink, file-type, and permission checks in _readMapSync passed.
      return (map: <String, String>{}, wasCorrupt: true);
    }
  }

  void _backupCorruptFileBestEffortSync() {
    final backupPath = '$_filePath.corrupt';
    var renamedToBackup = false;
    try {
      _rejectSymlinksSync();
      if (FileSystemEntity.typeSync(_filePath, followLinks: false) !=
          FileSystemEntityType.file) {
        return;
      }
      final backupType = FileSystemEntity.typeSync(
        backupPath,
        followLinks: false,
      );
      // Never follow, delete, or overwrite a symlink (or non-regular entity)
      // at the .corrupt backup path.
      if (backupType == FileSystemEntityType.link ||
          (backupType != FileSystemEntityType.notFound &&
              backupType != FileSystemEntityType.file)) {
        return;
      }
      // On POSIX, rename(2) atomically replaces an existing regular file without
      // an unlink window. Windows renameSync requires clearing an existing target.
      if (_isWindows && backupType == FileSystemEntityType.file) {
        File(backupPath).deleteSync();
      }
      File(_filePath).renameSync(backupPath);
      renamedToBackup = true;
      if (_isWindows) {
        try {
          _verifyWindowsAclSync(backupPath);
        } on FileSystemException {
          _enforceWindowsAclOrThrow(
            backupPath,
            isDirectory: false,
            resetExistingAcl: false,
          );
          _verifyWindowsAclSync(backupPath);
        }
      } else {
        _enforcePosixModeOrThrow(backupPath, '0600', expectedBits: 0x180);
      }
    } catch (_) {
      // If hardening the backup failed after rename, remove the backup so no
      // under-protected copy of corrupt secret data remains on disk.
      if (renamedToBackup) {
        try {
          if (FileSystemEntity.typeSync(backupPath, followLinks: false) ==
              FileSystemEntityType.file) {
            File(backupPath).deleteSync();
          }
        } catch (_) {}
      }
      // Best-effort backup; proceed with atomic replacement so recovery is never blocked.
    }
  }

  static const Set<String> _macOsSystemRootSymlinks = <String>{
    '/var',
    '/tmp',
    '/etc',
  };

  void _rejectSymlinksSync() {
    final targetFile = File(_filePath);
    if (FileSystemEntity.typeSync(targetFile.path, followLinks: false) ==
        FileSystemEntityType.link) {
      throw FileSystemException(
        'Refusing to access secret storage through a symlink target file.',
        targetFile.path,
      );
    }

    // Walk every ancestor directory up to the filesystem root to prevent
    // symlinked ancestor redirection. On macOS, permit OS-managed root links
    // (/var -> /private/var, /tmp -> /private/tmp, /etc -> /private/etc).
    var current = targetFile.parent;
    while (true) {
      final currentPath = current.path;
      final isMacOsRootLink =
          !_isWindows &&
          Platform.isMacOS &&
          _macOsSystemRootSymlinks.contains(currentPath);
      if (!isMacOsRootLink &&
          FileSystemEntity.typeSync(currentPath, followLinks: false) ==
              FileSystemEntityType.link) {
        throw FileSystemException(
          'Refusing to access secret storage through a symlink ancestor directory.',
          currentPath,
        );
      }
      final parent = current.parent;
      if (parent.path == currentPath) {
        break;
      }
      current = parent;
    }
  }

  Map<String, String> _readMapSync() {
    _rejectSymlinksSync();
    final fileType = FileSystemEntity.typeSync(_filePath, followLinks: false);
    if (fileType == FileSystemEntityType.notFound) {
      return <String, String>{};
    }
    if (fileType != FileSystemEntityType.file) {
      throw FileSystemException(
        'Refusing to read secret storage from non-regular file ($fileType).',
        _filePath,
      );
    }
    final parentPath = File(_filePath).parent.path;
    if (_isWindows) {
      _verifyWindowsAclSync(parentPath);
      _verifyWindowsAclSync(_filePath);
    } else {
      // Check full 12-bit POSIX mode (including setuid/setgid/sticky 07000).
      final dirMode = FileStat.statSync(parentPath).mode & 0xFFF;
      if ((dirMode & 0xE3F) != 0) {
        throw FileSystemException(
          'Refusing to read secret storage from parent directory with overly '
          'permissive POSIX mode 0${dirMode.toRadixString(8)} '
          '(special, group, and other bits must be cleared).',
          parentPath,
        );
      }
      final mode = FileStat.statSync(_filePath).mode & 0xFFF;
      if ((mode & 0xE7F) != 0) {
        throw FileSystemException(
          'Refusing to read secret storage with overly permissive POSIX mode '
          '0${mode.toRadixString(8)} '
          '(special, execute, group, and other bits must be cleared).',
          _filePath,
        );
      }
    }

    final file = File(_filePath);
    final String raw;
    try {
      raw = utf8.decode(file.readAsBytesSync());
    } on FormatException catch (e) {
      throw StateError(
        'Secret store file at $_filePath contains invalid UTF-8: ${e.message}',
      );
    }
    if (raw.trim().isEmpty) {
      return <String, String>{};
    }

    final Object? decoded;
    try {
      decoded = json.decode(raw);
    } on FormatException catch (e) {
      throw StateError(
        'Secret store file at $_filePath contains invalid JSON: ${e.message}',
      );
    }
    if (decoded is! Map) {
      throw StateError(
        'Secret store file at $_filePath must contain a JSON object, '
        'found ${decoded.runtimeType}.',
      );
    }

    final result = <String, String>{};
    for (final entry in decoded.entries) {
      if (entry.key is! String || entry.value is! String) {
        throw StateError(
          'Secret store file at $_filePath contains non-string entry.',
        );
      }
      final value = (entry.value as String).trim();
      if (value.isNotEmpty) {
        result[entry.key as String] = value;
      }
    }
    return result;
  }

  static String _generateRandomHex(int byteLength) {
    final buffer = StringBuffer();
    for (var i = 0; i < byteLength; i++) {
      buffer.write(
        _secureRandom.nextInt(256).toRadixString(16).padLeft(2, '0'),
      );
    }
    return buffer.toString();
  }

  void _writeMapAtomicallySync(Map<String, String> data) {
    _rejectSymlinksSync();
    final targetFile = File(_filePath);
    final parentDir = targetFile.parent;
    final parentExisted = parentDir.existsSync();
    if (!parentExisted) {
      _createParentDirectorySecurelySync(parentDir);
    }
    _rejectSymlinksSync();
    // Always ensure parent directory is hardened without invoking `icacls /reset`
    // on an already-hardened Windows directory (avoids TOCTOU ACL downgrade).
    if (_isWindows) {
      var needsParentHarden = !parentExisted;
      if (!needsParentHarden) {
        try {
          _verifyWindowsAclSync(
            parentDir.path,
            requireDirectoryInheritance: true,
          );
        } on FileSystemException {
          needsParentHarden = true;
        }
      }
      if (needsParentHarden) {
        _enforceWindowsAclOrThrow(
          parentDir.path,
          isDirectory: true,
          resetExistingAcl: !parentExisted,
        );
        _verifyWindowsAclSync(
          parentDir.path,
          requireDirectoryInheritance: true,
        );
      }
    } else {
      _enforcePosixModeOrThrow(parentDir.path, '00700', expectedBits: 0x1C0);
    }

    final nonce = _generateRandomHex(8);
    final tmpFile = File('$_filePath.$pid.${_tmpCounter++}.$nonce.tmp');
    RandomAccessFile? raf;
    var createdTmp = false;
    try {
      // Create empty 0-byte file exclusively inside the already-0700 parent
      // directory and harden/verify 0600 / Windows ACL BEFORE encoding or
      // writing any plaintext secret bytes.
      tmpFile.createSync(exclusive: true);
      createdTmp = true;
      if (_isWindows) {
        _enforceWindowsAclOrThrow(
          tmpFile.path,
          isDirectory: false,
          resetExistingAcl: false,
        );
        _verifyWindowsAclSync(tmpFile.path);
      } else {
        _enforcePosixModeOrThrow(tmpFile.path, '0600', expectedBits: 0x180);
      }
      if (FileSystemEntity.typeSync(tmpFile.path, followLinks: false) !=
          FileSystemEntityType.file) {
        throw FileSystemException(
          'Refusing to write secret storage to non-regular temporary file.',
          tmpFile.path,
        );
      }

      final payload = utf8.encode(json.encode(data));
      raf = tmpFile.openSync(mode: FileMode.writeOnly);
      raf.writeFromSync(payload);
      raf.flushSync();
      raf.closeSync();
      raf = null;

      _rejectSymlinksSync();
      tmpFile.renameSync(targetFile.path);
      createdTmp = false;
      if (_isWindows) {
        // Same-directory NTFS rename preserves tmpFile's hardened DACL; verify
        // without calling `icacls /reset` on the live populated secret file.
        _verifyWindowsAclSync(targetFile.path);
      } else {
        _enforcePosixModeOrThrow(targetFile.path, '0600', expectedBits: 0x180);
      }
    } catch (_) {
      try {
        raf?.closeSync();
      } catch (_) {}
      if (createdTmp) {
        try {
          if (tmpFile.existsSync()) {
            tmpFile.deleteSync();
          }
        } catch (_) {}
      }
      rethrow;
    }
  }

  static final RegExp _safeWindowsIdentitySegment = RegExp(
    r'^[^:()*\\/"<>|?;\x00-\x1F\x7F]+$',
  );

  static bool _containsParentTraversal(String path) {
    return p.split(path).contains('..') ||
        path.split(RegExp(r'[/\\]')).contains('..');
  }

  static bool _isValidWindowsIdentitySegment(String value) {
    if (value.isEmpty || value == '.' || value == '..') {
      return false;
    }
    return _safeWindowsIdentitySegment.hasMatch(value);
  }

  static final RegExp _trustedWindowsSystemRootRegex = RegExp(
    r'^[A-Za-z]:[\\/](?:Windows|WINNT)$',
    caseSensitive: false,
  );

  static const Set<String> _disallowedWindowsPrincipals = <String>{
    'everyone',
    'users',
    'authenticated users',
    'administrators',
    'guests',
    r'builtin\users',
    r'builtin\administrators',
    r'builtin\guests',
    r'nt authority\authenticated users',
    'world',
    'anonymous logon',
    r'nt authority\anonymous logon',
  };

  static String? _lookupEnvCaseInsensitiveIn(
    Map<String, String> env,
    String key,
  ) {
    final exact = env[key];
    if (exact != null &&
        (exact.trim().isNotEmpty || _controlCharsRegex.hasMatch(exact))) {
      return exact;
    }
    final lower = key.toLowerCase();
    for (final entry in env.entries) {
      if (entry.key.toLowerCase() == lower &&
          (entry.value.trim().isNotEmpty ||
              _controlCharsRegex.hasMatch(entry.value))) {
        return entry.value;
      }
    }
    return null;
  }

  String? _lookupEnvCaseInsensitive(String key) =>
      _lookupEnvCaseInsensitiveIn(_environment, key);

  String _resolveWindowsIcaclsPath() {
    final rawSystemRoot = _lookupEnvCaseInsensitive('systemroot');
    final systemRoot = rawSystemRoot?.trim();
    if (systemRoot != null &&
        systemRoot.isNotEmpty &&
        !_controlCharsRegex.hasMatch(systemRoot) &&
        !_containsParentTraversal(systemRoot)) {
      final cleaned = systemRoot
          .replaceAll('/', r'\')
          .replaceAll(RegExp(r'\\+$'), '');
      if (_trustedWindowsSystemRootRegex.hasMatch(cleaned)) {
        return '$cleaned\\System32\\icacls.exe';
      }
    }
    return r'C:\Windows\System32\icacls.exe';
  }

  static String _resolvePosixChmodPath(String targetPath) {
    for (final candidate in const <String>[
      '/bin/chmod',
      '/usr/bin/chmod',
      '/run/current-system/sw/bin/chmod',
    ]) {
      if (File(candidate).existsSync()) {
        return candidate;
      }
    }
    throw FileSystemException(
      'Unable to locate system chmod binary (/bin/chmod, /usr/bin/chmod, or '
      '/run/current-system/sw/bin/chmod) for secret storage hardening.',
      targetPath,
    );
  }

  static int _invokeNativePosixChmod(String path, int modeBits) {
    final chmodFn = _ffiPosixChmod ??= Platform.isMacOS
        ? ffi.DynamicLibrary.process()
              .lookupFunction<_NativePosixChmod16, _DartPosixChmod>('chmod')
        : ffi.DynamicLibrary.process()
              .lookupFunction<_NativePosixChmod32, _DartPosixChmod>('chmod');
    final nativePath = path.toNativeUtf8();
    try {
      return chmodFn(nativePath, modeBits);
    } finally {
      calloc.free(nativePath);
    }
  }

  static int _invokeNativePosixMkdir(String path, int modeBits) {
    final mkdirFn = _ffiPosixMkdir ??= Platform.isMacOS
        ? ffi.DynamicLibrary.process()
              .lookupFunction<_NativePosixMkdir16, _DartPosixMkdir>('mkdir')
        : ffi.DynamicLibrary.process()
              .lookupFunction<_NativePosixMkdir32, _DartPosixMkdir>('mkdir');
    final nativePath = path.toNativeUtf8();
    try {
      return mkdirFn(nativePath, modeBits);
    } finally {
      calloc.free(nativePath);
    }
  }

  void _createParentDirectorySecurelySync(Directory parentDir) {
    // On POSIX, create missing ancestors first and then create the leaf secret
    // directory directly with 0700 via mkdir(2) to eliminate the umask window.
    if (!_isWindows &&
        (Platform.isLinux || Platform.isMacOS) &&
        _posixChmod == null &&
        !_hasCustomRunProcess) {
      final grandParent = parentDir.parent;
      if (grandParent.path != parentDir.path) {
        if (!grandParent.existsSync()) {
          grandParent.createSync(recursive: true);
        }
        try {
          final rc = _invokeNativePosixMkdir(parentDir.path, 0x1C0);
          if (rc == 0) {
            return;
          }
        } catch (_) {
          // Fall back to Dart createSync + chmod hardening below.
        }
      }
    }
    parentDir.createSync(recursive: true);
  }

  static final RegExp _controlCharsRegex = RegExp(r'[\x00-\x1F\x7F]');

  static bool _isOverlyBroadWindowsPrincipal(
    String username, {
    String? domain,
  }) {
    final lowerUser = username.toLowerCase();
    if (_disallowedWindowsPrincipals.contains(lowerUser)) {
      return true;
    }
    if (domain != null && domain.isNotEmpty) {
      final lowerQualified = '${domain.toLowerCase()}\\$lowerUser';
      if (_disallowedWindowsPrincipals.contains(lowerQualified)) {
        return true;
      }
    }
    return false;
  }

  String _resolveWindowsUserIdentityOrThrow(String path) {
    final rawUsername = _lookupEnvCaseInsensitive('USERNAME') ?? '';
    final username = rawUsername.trim();
    if (_controlCharsRegex.hasMatch(rawUsername) ||
        !_isValidWindowsIdentitySegment(username)) {
      throw FileSystemException(
        'Unable to resolve a safe Windows user identity (USERNAME) for secret storage ACL hardening.',
        path,
      );
    }
    final rawDomain = _lookupEnvCaseInsensitive('USERDOMAIN') ?? '';
    if (_controlCharsRegex.hasMatch(rawDomain)) {
      throw FileSystemException(
        'Invalid Windows user domain (USERDOMAIN) for secret storage ACL hardening.',
        path,
      );
    }
    final domain = rawDomain.trim();
    if (domain.isNotEmpty) {
      if (!_isValidWindowsIdentitySegment(domain)) {
        throw FileSystemException(
          'Invalid Windows user domain (USERDOMAIN) for secret storage ACL hardening.',
          path,
        );
      }
      if (_isOverlyBroadWindowsPrincipal(username, domain: domain)) {
        throw FileSystemException(
          'Refusing to grant secret storage ACL to overly broad Windows principal.',
          path,
        );
      }
      return '$domain\\$username';
    }
    if (_isOverlyBroadWindowsPrincipal(username)) {
      throw FileSystemException(
        'Refusing to grant secret storage ACL to overly broad Windows principal.',
        path,
      );
    }
    return username;
  }

  static final RegExp _validWindowsUserSidRegex = RegExp(
    r'^S-1-(?:5-21|12-1)(?:-[0-9]+){4,}$',
    caseSensitive: false,
  );

  String _resolveWindowsSystem32Executable(String executableName) {
    final icaclsPath = _resolveWindowsIcaclsPath();
    final suffix = r'\icacls.exe';
    if (icaclsPath.toLowerCase().endsWith(suffix)) {
      return '${icaclsPath.substring(0, icaclsPath.length - suffix.length)}\\$executableName';
    }
    return 'C:\\Windows\\System32\\$executableName';
  }

  static ({String account, String sid})? _parseWhoamiCsvOutput(String stdout) {
    final csvRowRegex = RegExp(r'^"((?:[^"]|"")+)","([^"]+)"$');
    for (final rawLine in const LineSplitter().convert(stdout)) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        continue;
      }
      final match = csvRowRegex.firstMatch(line);
      if (match != null) {
        final account = match.group(1)!.replaceAll('""', '"').trim();
        final sid = match.group(2)!.trim();
        if (_validWindowsUserSidRegex.hasMatch(sid)) {
          return (account: account, sid: sid);
        }
      }
    }
    return null;
  }

  String? _resolveWindowsUserSidOrNull(String path) {
    final overrideSid = _windowsUserSidOverride;
    if (overrideSid != null) {
      final trimmed = overrideSid.trim();
      if (_controlCharsRegex.hasMatch(overrideSid) ||
          !_validWindowsUserSidRegex.hasMatch(trimmed)) {
        throw FileSystemException(
          'Invalid or overly broad Windows user SID for secret storage ACL hardening.',
          path,
        );
      }
      return trimmed;
    }
    if (_hasCustomRunProcess) {
      return null;
    }
    if (!_didAttemptWhoamiLookup) {
      _didAttemptWhoamiLookup = true;
      try {
        final whoamiPath = _resolveWindowsSystem32Executable('whoami.exe');
        final res = _runProcess(whoamiPath, const <String>[
          '/user',
          '/fo',
          'csv',
          '/nh',
        ]);
        if (res.exitCode == 0) {
          final parsed = _parseWhoamiCsvOutput(res.stdout?.toString() ?? '');
          if (parsed != null) {
            _cachedWindowsUserSid = parsed.sid;
            if (parsed.account.isNotEmpty) {
              _cachedWindowsWhoamiAccount = parsed.account;
            }
          }
        }
      } catch (_) {
        // Fall back to USERNAME / USERDOMAIN identity resolution below.
      }
    }
    return _cachedWindowsUserSid;
  }

  String? get _effectiveWindowsWhoamiAccount =>
      _windowsWhoamiAccountOverride ?? _cachedWindowsWhoamiAccount;

  static final RegExp _genericWindowsSidRegex = RegExp(
    r'^S-1-[0-9]+(?:-[0-9]+)+$',
    caseSensitive: false,
  );

  static String _formatIcaclsPrincipal(String principal) {
    final trimmed = principal.trim();
    if (_genericWindowsSidRegex.hasMatch(trimmed)) {
      return '*$trimmed';
    }
    return trimmed;
  }

  static bool _isAllowedWindowsAclPrincipal(
    String principal,
    String? expectedIdentity, {
    String? expectedSid,
    String? whoamiAccount,
  }) {
    final lowerPrincipal = principal.trim().toLowerCase();
    if (lowerPrincipal.isEmpty) {
      return false;
    }
    if (_disallowedWindowsPrincipals.contains(lowerPrincipal)) {
      return false;
    }
    final backslashIdx = lowerPrincipal.indexOf(r'\');
    if (backslashIdx >= 0) {
      final accountPart = lowerPrincipal.substring(backslashIdx + 1);
      if (_disallowedWindowsPrincipals.contains(accountPart)) {
        return false;
      }
    }
    if (expectedSid != null) {
      final lowerSid = expectedSid.trim().toLowerCase();
      if (lowerPrincipal == lowerSid || lowerPrincipal == '*$lowerSid') {
        return true;
      }
    }
    if (whoamiAccount != null && whoamiAccount.trim().isNotEmpty) {
      // Authoritative whoami account takes precedence over mutable USERNAME /
      // USERDOMAIN environment variables.
      return lowerPrincipal == whoamiAccount.trim().toLowerCase();
    }
    if (expectedIdentity == null || expectedIdentity.trim().isEmpty) {
      return false;
    }
    final lowerExpected = expectedIdentity.trim().toLowerCase();
    if (lowerPrincipal == lowerExpected) {
      return true;
    }
    final expectedBackslashIdx = lowerExpected.indexOf(r'\');
    if (expectedSid == null && expectedBackslashIdx < 0 && backslashIdx > 0) {
      final domainPart = lowerPrincipal.substring(0, backslashIdx);
      final accountPart = lowerPrincipal.substring(backslashIdx + 1);
      if (accountPart == lowerExpected &&
          domainPart != 'builtin' &&
          domainPart != 'nt authority') {
        return true;
      }
    }
    // Only when SID / whoami resolution is unavailable, allow AAD / MSA
    // principal mismatch (e.g. USERDOMAIN=DESKTOP-123 while icacls reports
    // AzureAD\alice or MicrosoftAccount\alice). Never accept arbitrary
    // OTHERDOMAIN\<sameUser> or override an authoritative expectedSid.
    if (expectedSid == null && expectedBackslashIdx > 0 && backslashIdx > 0) {
      final expectedAccount = lowerExpected.substring(expectedBackslashIdx + 1);
      final domainPart = lowerPrincipal.substring(0, backslashIdx);
      final accountPart = lowerPrincipal.substring(backslashIdx + 1);
      final principalIsAadOrMsa =
          domainPart == 'azuread' || domainPart == 'microsoftaccount';
      if (principalIsAadOrMsa && accountPart == expectedAccount) {
        return true;
      }
    }
    return false;
  }

  static final RegExp _disallowedWindowsAceRightsRegex = RegExp(
    r'\((?:DENY|N)\)',
    caseSensitive: false,
  );

  static final RegExp _inheritedWindowsAceRegex = RegExp(
    r'\(I\)',
    caseSensitive: false,
  );

  List<({String principal, String rightsSpec})> _inspectWindowsAclSync(
    String path,
  ) {
    final icaclsPath = _resolveWindowsIcaclsPath();
    final ProcessResult result;
    try {
      result = _runProcess(icaclsPath, <String>[path]);
    } catch (e) {
      throw FileSystemException(
        'Failed to inspect Windows ACL permissions for secret storage: $e',
        path,
      );
    }
    if (result.exitCode != 0) {
      throw FileSystemException(
        'icacls inspection failed with exit code ${result.exitCode} for secret storage.',
        path,
      );
    }
    final stdoutText = result.stdout?.toString() ?? '';
    final lowerPath = path.toLowerCase();
    final altLowerPath = path.replaceAll('/', r'\').toLowerCase();
    final normLowerPath = p.windows.normalize(path).toLowerCase();
    final posixNormLowerPath = p.normalize(path).toLowerCase();
    final aces = <({String principal, String rightsSpec})>[];

    for (final rawLine in const LineSplitter().convert(stdoutText)) {
      final line = rawLine.trimRight();
      if (line.trim().isEmpty) {
        continue;
      }
      var candidate = line;
      final lowerLine = line.toLowerCase();
      if (lowerLine.startsWith(lowerPath)) {
        candidate = line.substring(path.length);
      } else if (lowerLine.startsWith(altLowerPath)) {
        candidate = line.substring(altLowerPath.length);
      } else if (lowerLine.startsWith(normLowerPath)) {
        candidate = line.substring(normLowerPath.length);
      } else if (lowerLine.startsWith(posixNormLowerPath)) {
        candidate = line.substring(posixNormLowerPath.length);
      }
      candidate = candidate.trim();
      if (candidate.isEmpty) {
        continue;
      }
      // Use lastIndexOf(':(') so paths containing ":(" do not mis-split.
      final aceSplitIdx = candidate.lastIndexOf(':(');
      if (aceSplitIdx <= 0) {
        continue;
      }
      final principal = candidate.substring(0, aceSplitIdx).trim();
      final rightsSpec = candidate.substring(aceSplitIdx + 1).trim();
      aces.add((principal: principal, rightsSpec: rightsSpec));
    }

    if (aces.isEmpty) {
      throw FileSystemException(
        'Refusing to read secret storage: unable to verify Windows ACL entries from icacls output.',
        path,
      );
    }
    return aces;
  }

  void _verifyWindowsAclSync(
    String path, {
    bool requireDirectoryInheritance = false,
  }) {
    final userSid = _resolveWindowsUserSidOrNull(path);
    final whoamiAccount = _effectiveWindowsWhoamiAccount;
    String? expectedIdentity;
    if (userSid == null && whoamiAccount == null) {
      expectedIdentity = _resolveWindowsUserIdentityOrThrow(path);
    } else {
      try {
        expectedIdentity = _resolveWindowsUserIdentityOrThrow(path);
      } on FileSystemException {
        expectedIdentity = null;
      }
    }

    final aces = _inspectWindowsAclSync(path);
    var hasDirectoryInheritance = false;

    for (final ace in aces) {
      if (_disallowedWindowsAceRightsRegex.hasMatch(ace.rightsSpec)) {
        throw FileSystemException(
          'Refusing to read secret storage: Windows ACL contains deny/no-access '
          'ACE "${ace.rightsSpec}" for principal "${ace.principal}".',
          path,
        );
      }
      if (!_isAllowedWindowsAclPrincipal(
        ace.principal,
        expectedIdentity,
        expectedSid: userSid,
        whoamiAccount: whoamiAccount,
      )) {
        throw FileSystemException(
          'Refusing to read secret storage: Windows ACL grants access to '
          'disallowed or non-owner principal "${ace.principal}".',
          path,
        );
      }
      if (requireDirectoryInheritance) {
        final upperRights = ace.rightsSpec.toUpperCase();
        if (upperRights.contains('(OI)') && upperRights.contains('(CI)')) {
          hasDirectoryInheritance = true;
        }
      }
    }

    if (requireDirectoryInheritance && !hasDirectoryInheritance) {
      throw FileSystemException(
        'Refusing to use secret storage parent directory: Windows ACL is '
        'missing required (OI)(CI) inheritance flags.',
        path,
      );
    }
  }

  void _enforceWindowsAclOrThrow(
    String path, {
    bool isDirectory = false,
    bool resetExistingAcl = true,
  }) {
    final userSid = _resolveWindowsUserSidOrNull(path);
    final whoamiAccount = _effectiveWindowsWhoamiAccount;
    String? expectedIdentity;
    if (userSid == null && whoamiAccount == null) {
      expectedIdentity = _resolveWindowsUserIdentityOrThrow(path);
    } else {
      try {
        expectedIdentity = _resolveWindowsUserIdentityOrThrow(path);
      } on FileSystemException {
        expectedIdentity = null;
      }
    }
    final grantPrincipal = userSid != null
        ? '*$userSid'
        : (whoamiAccount ?? _resolveWindowsUserIdentityOrThrow(path));
    final icaclsPath = _resolveWindowsIcaclsPath();
    final grantSpec = isDirectory
        ? '$grantPrincipal:(OI)(CI)F'
        : '$grantPrincipal:(F)';
    if (resetExistingAcl) {
      final ProcessResult resetResult;
      try {
        resetResult = _runProcess(icaclsPath, <String>[path, '/reset']);
      } catch (e) {
        throw FileSystemException(
          'Failed to reset Windows ACL permissions for secret storage: $e',
          path,
        );
      }
      if (resetResult.exitCode != 0) {
        throw FileSystemException(
          'icacls /reset failed with exit code ${resetResult.exitCode} for secret storage.',
          path,
        );
      }
    }
    final args = <String>[path, '/inheritance:r'];
    if (!resetExistingAcl) {
      // Discover and explicitly remove any non-owner or deny ACEs because
      // `/inheritance:r /grant:r <owner>` only clears inherited ACEs and
      // replaces explicit grants for the owner principal alone.
      try {
        final existingAces = _inspectWindowsAclSync(path);
        final removedPrincipals = <String>{};
        final removedDenyPrincipals = <String>{};
        for (final ace in existingAces) {
          if (_inheritedWindowsAceRegex.hasMatch(ace.rightsSpec)) {
            // `/inheritance:r` strips all inherited ACEs unconditionally
            // without reverse name-to-SID lookup via `/remove`.
            continue;
          }
          final formatted = _formatIcaclsPrincipal(ace.principal);
          final lowerKey = formatted.toLowerCase();
          final allowed = _isAllowedWindowsAclPrincipal(
            ace.principal,
            expectedIdentity,
            expectedSid: userSid,
            whoamiAccount: whoamiAccount,
          );
          if (!allowed) {
            if (removedPrincipals.add(lowerKey)) {
              args.addAll(<String>['/remove', formatted]);
            }
          } else if (_disallowedWindowsAceRightsRegex.hasMatch(
            ace.rightsSpec,
          )) {
            if (removedDenyPrincipals.add(lowerKey)) {
              args.addAll(<String>['/remove:d', formatted]);
            }
          }
        }
      } on FileSystemException {
        // Proceed with hardening; subsequent _verifyWindowsAclSync fails closed.
      }
    }
    args.addAll(<String>['/grant:r', grantSpec]);
    final ProcessResult result;
    try {
      result = _runProcess(icaclsPath, args);
    } catch (e) {
      throw FileSystemException(
        'Failed to harden Windows ACL permissions for secret storage: $e',
        path,
      );
    }
    if (result.exitCode != 0) {
      throw FileSystemException(
        'icacls failed with exit code ${result.exitCode} for secret storage.',
        path,
      );
    }
  }

  void _enforcePosixModeOrThrow(
    String path,
    String mode, {
    required int expectedBits,
  }) {
    if (!Platform.isLinux && !Platform.isMacOS) {
      throw UnsupportedError(
        'POSIX secret file permission hardening is only supported on Linux and macOS.',
      );
    }
    if (_posixChmod != null || !_hasCustomRunProcess) {
      final int rc;
      try {
        rc = (_posixChmod ?? _invokeNativePosixChmod)(path, expectedBits);
      } catch (e) {
        throw FileSystemException(
          'Failed to harden POSIX permissions ($mode) via chmod(2) for secret storage: $e',
          path,
        );
      }
      if (rc != 0) {
        throw FileSystemException(
          'POSIX chmod(2) ($mode) failed with status $rc for secret storage.',
          path,
        );
      }
    } else {
      final chmodPath = _resolvePosixChmodPath(path);
      final ProcessResult result;
      try {
        result = _runProcess(chmodPath, <String>[mode, '--', path]);
      } catch (e) {
        throw FileSystemException(
          'Failed to harden POSIX permissions ($mode) for secret storage: $e',
          path,
        );
      }
      if (result.exitCode != 0) {
        throw FileSystemException(
          'chmod $mode failed with exit code ${result.exitCode} for secret storage.',
          path,
        );
      }
    }
    final actualBits = FileStat.statSync(path).mode & 0xFFF;
    if (actualBits != expectedBits) {
      throw FileSystemException(
        'Expected POSIX mode 0${expectedBits.toRadixString(8)} but observed '
        '0${actualBits.toRadixString(8)} for secret storage.',
        path,
      );
    }
  }
}

enum _KeychainLookupStatus { found, notFound, daemonUnavailable, error }

final class _KeychainLookupResult {
  final _KeychainLookupStatus status;
  final String? value;

  const _KeychainLookupResult(this.status, [this.value]);
}

enum _KeychainDeleteStatus { deletedOrNotFound, daemonUnavailable, error }

/// OS-keychain-backed [SecretStore] wrapper with automatic fallback to
/// [FileSecretStore] in headless, CI, or unavailable-daemon environments.
///
/// Supports:
/// - Linux Secret Service (`secret-tool`, passing secret strictly via `stdin`,
///   never via command-line arguments) when `DBUS_SESSION_BUS_ADDRESS` is set.
/// - macOS Keychain (`/usr/bin/security -i`, passing secret strictly via
///   `stdin`, never via command-line arguments).
class OsKeychainSecretStore implements SecretStore {
  static const String _serviceName = 'lyra_metadata_engine';
  static const String _macOsEnvelopePrefix = 'lyra:v1:b64:';
  static const Duration _defaultTimeout = Duration(seconds: 3);
  // macOS `/usr/bin/security -i` reads interactive commands with a 4,096-byte
  // line buffer; stay comfortably below it to avoid truncation/command split.
  static const int _macOsInteractiveMaxLineBytes = 3800;
  static final RegExp _safeUnixUserRegex = RegExp(
    r'^[A-Za-z0-9_][A-Za-z0-9._-]*$',
  );
  static final Map<String, Future<void>> _sharedWriteQueues =
      <String, Future<void>>{};

  final SecretStore _fallback;
  final Map<String, String> _environment;
  final KeychainProcessRunner? _customRunProcess;
  final bool _isLinux;
  final bool _isMacOS;
  final String? _executableOverride;
  late final String _queueKey =
      '${_isLinux ? 'linux' : (_isMacOS ? 'macos' : 'other')}|$_serviceName';

  OsKeychainSecretStore({
    required SecretStore fallback,
    Map<String, String>? environment,
    @visibleForTesting KeychainProcessRunner? runProcess,
    @visibleForTesting bool? isLinuxOverride,
    @visibleForTesting bool? isMacOSOverride,
    @visibleForTesting String? executableOverride,
  }) : _fallback = fallback,
       _environment = environment == null
           ? Platform.environment
           : Map<String, String>.unmodifiable(environment),
       _customRunProcess = runProcess,
       _isLinux = isLinuxOverride ?? Platform.isLinux,
       _isMacOS = isMacOSOverride ?? Platform.isMacOS,
       _executableOverride = executableOverride;

  static String _encodeUtf8Hex(String value) {
    final bytes = utf8.encode(value);
    final buffer = StringBuffer();
    for (final b in bytes) {
      buffer.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  static String _encodeMacOsKeychainPayload(String value) {
    return '$_macOsEnvelopePrefix${base64Url.encode(utf8.encode(value))}';
  }

  /// Decodes a macOS `security find-generic-password -w` value.
  ///
  /// Values written by Lyra use an unambiguous ASCII envelope
  /// (`lyra:v1:b64:<base64url>`) so `security -w` never hex-encodes them and
  /// plain ASCII hex API keys (e.g. `01234567`, `c3a9`) are never corrupted.
  /// Legacy un-enveloped entries are returned verbatim.
  static String? _decodeMacOsKeychainOutput(String raw) {
    if (!raw.startsWith(_macOsEnvelopePrefix)) {
      return raw;
    }
    final encoded = raw.substring(_macOsEnvelopePrefix.length);
    if (encoded.isEmpty) {
      return null;
    }
    try {
      final bytes = base64Url.decode(encoded);
      return utf8.decode(bytes, allowMalformed: false);
    } on FormatException {
      return null;
    }
  }

  static bool _isLinuxSecretServiceUnavailable(String stderr) {
    final lower = stderr.toLowerCase();
    return lower.contains('org.freedesktop.secrets was not provided') ||
        lower.contains('org.freedesktop.dbus.error.serviceunknown') ||
        lower.contains('org.freedesktop.dbus.error.spawn.') ||
        lower.contains('cannot autolaunch d-bus') ||
        lower.contains('failed to execute child process "dbus-launch"') ||
        lower.contains('cannot spawn a message bus') ||
        lower.contains('could not connect:');
  }

  /// Returns whether an OS keychain CLI is available in the current session.
  static bool isAvailable({Map<String, String>? environment}) {
    final env = environment ?? Platform.environment;
    if (Platform.isLinux) {
      final dbus = env['DBUS_SESSION_BUS_ADDRESS']?.trim();
      if (dbus == null || dbus.isEmpty) {
        return false;
      }
      return _resolveLinuxSecretToolPath(env) != null;
    }
    if (Platform.isMacOS) {
      return File('/usr/bin/security').existsSync();
    }
    return false;
  }

  @visibleForTesting
  static List<String> linuxSecretToolCandidatePaths(Map<String, String> env) {
    final candidates = <String>[
      '/usr/bin/secret-tool',
      '/bin/secret-tool',
      '/run/current-system/sw/bin/secret-tool',
    ];
    final user = env['USER']?.trim();
    if (user != null &&
        user != '.' &&
        user != '..' &&
        _safeUnixUserRegex.hasMatch(user)) {
      candidates.add('/etc/profiles/per-user/$user/bin/secret-tool');
    }
    return candidates;
  }

  static String? _resolveLinuxSecretToolPath(Map<String, String> env) {
    for (final candidate in linuxSecretToolCandidatePaths(env)) {
      if (File(candidate).existsSync()) {
        return candidate;
      }
    }
    return null;
  }

  String? _resolveExecutable() {
    if (_executableOverride != null) {
      return _executableOverride;
    }
    if (_isLinux) {
      final dbus = _environment['DBUS_SESSION_BUS_ADDRESS']?.trim();
      if (dbus == null || dbus.isEmpty) {
        return null;
      }
      return _resolveLinuxSecretToolPath(_environment);
    }
    if (_isMacOS) {
      return File('/usr/bin/security').existsSync()
          ? '/usr/bin/security'
          : null;
    }
    return null;
  }

  Future<ProcessResult> _invokeKeychainProcess(
    String executable,
    List<String> arguments, {
    String? stdinPayload,
  }) {
    final custom = _customRunProcess;
    if (custom != null) {
      return custom(executable, arguments, stdinPayload: stdinPayload);
    }
    return _defaultRunKeychainProcess(
      executable,
      arguments,
      stdinPayload: stdinPayload,
    );
  }

  Future<T> _enqueueWrite<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    final prev = _sharedWriteQueues[_queueKey] ?? Future<void>.value();
    late final Future<void> next;
    next = prev.then((_) async {
      try {
        final result = await action();
        completer.complete(result);
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      } finally {
        if (identical(_sharedWriteQueues[_queueKey], next)) {
          _sharedWriteQueues.remove(_queueKey);
        }
      }
    });
    _sharedWriteQueues[_queueKey] = next;
    return completer.future;
  }

  @visibleForTesting
  static Map<String, String> buildLinuxKeychainProcessEnvironment(
    Map<String, String> base,
  ) {
    final env = Map<String, String>.from(base);
    // Resolve effective LC_CTYPE using strict POSIX precedence:
    // LC_ALL > LC_CTYPE > LANG, then clear LC_ALL/LANGUAGE and pin LC_MESSAGES=C.
    final lcAll = env['LC_ALL']?.trim();
    final lcCtype = env['LC_CTYPE']?.trim();
    final lang = env['LANG']?.trim();
    final effectiveCtype = (lcAll != null && lcAll.isNotEmpty)
        ? lcAll
        : ((lcCtype != null && lcCtype.isNotEmpty)
              ? lcCtype
              : ((lang != null && lang.isNotEmpty) ? lang : null));
    if (effectiveCtype != null) {
      env['LC_CTYPE'] = effectiveCtype;
    }
    env.remove('LC_ALL');
    env.remove('LANGUAGE');
    env['LC_MESSAGES'] = 'C';
    return env;
  }

  Future<ProcessResult> _defaultRunKeychainProcess(
    String executable,
    List<String> arguments, {
    String? stdinPayload,
  }) async {
    final processEnv = _isLinux
        ? buildLinuxKeychainProcessEnvironment(_environment)
        : _environment;
    final process = await Process.start(
      executable,
      arguments,
      environment: processEnv,
      includeParentEnvironment: false,
    );
    // Attach error handler immediately so early child exit (EPIPE) never
    // escapes as an unhandled async Zone error.
    unawaited(process.stdin.done.catchError((_) {}));
    const decoder = Utf8Decoder(allowMalformed: true);
    final stdoutFuture = process.stdout
        .transform(decoder)
        .join()
        .catchError((_) => '');
    final stderrFuture = process.stderr
        .transform(decoder)
        .join()
        .catchError((_) => '');
    try {
      if (stdinPayload != null) {
        try {
          process.stdin.write(stdinPayload);
        } on SocketException {
          // Child closed stdin early; fall through to collect exitCode.
        } on OSError {
          // Child closed stdin early; fall through to collect exitCode.
        }
      }
      try {
        await process.stdin.close().timeout(_defaultTimeout);
      } on SocketException {
        // Child exited before consuming stdin; fall through to collect exitCode.
      } on OSError {
        // Child exited before consuming stdin; fall through to collect exitCode.
      }
      final exitCode = await process.exitCode.timeout(_defaultTimeout);
      final out = await stdoutFuture.timeout(
        _defaultTimeout,
        onTimeout: () => '',
      );
      final err = await stderrFuture.timeout(
        _defaultTimeout,
        onTimeout: () => '',
      );
      return ProcessResult(process.pid, exitCode, out, err);
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
      await process.exitCode.timeout(
        const Duration(milliseconds: 500),
        onTimeout: () => -1,
      );
      return ProcessResult(process.pid, -1, '', 'Keychain command timed out');
    }
  }

  Future<_KeychainLookupResult> _tryReadKeychainEntry(
    String exe,
    String slot,
  ) async {
    try {
      final ProcessResult res;
      if (_isLinux) {
        res = await _invokeKeychainProcess(exe, <String>[
          'lookup',
          '--',
          'service',
          _serviceName,
          'slot',
          slot,
        ]);
      } else if (_isMacOS) {
        res = await _invokeKeychainProcess(exe, <String>[
          'find-generic-password',
          '-s',
          _serviceName,
          '-a',
          slot,
          '-w',
        ]);
      } else {
        return const _KeychainLookupResult(
          _KeychainLookupStatus.daemonUnavailable,
        );
      }
      if (res.exitCode == 0) {
        final rawSecret = (res.stdout?.toString() ?? '').trim();
        if (rawSecret.isEmpty) {
          return const _KeychainLookupResult(_KeychainLookupStatus.notFound);
        }
        final secret = _isMacOS
            ? _decodeMacOsKeychainOutput(rawSecret)
            : rawSecret;
        if (secret == null) {
          return const _KeychainLookupResult(_KeychainLookupStatus.error);
        }
        if (secret.isNotEmpty) {
          return _KeychainLookupResult(_KeychainLookupStatus.found, secret);
        }
        return const _KeychainLookupResult(_KeychainLookupStatus.notFound);
      }
      if (_isMacOS) {
        // 44 = errSecItemNotFound; any other exit code (36 locked, 128 user
        // canceled, -1 timeout, etc.) is a hard error and must not be treated
        // as confirmed absent.
        return res.exitCode == 44
            ? const _KeychainLookupResult(_KeychainLookupStatus.notFound)
            : const _KeychainLookupResult(_KeychainLookupStatus.error);
      }
      final errText = (res.stderr?.toString() ?? '').trim();
      if (res.exitCode == 1 && errText.isEmpty) {
        return const _KeychainLookupResult(_KeychainLookupStatus.notFound);
      }
      if (_isLinuxSecretServiceUnavailable(errText)) {
        return const _KeychainLookupResult(
          _KeychainLookupStatus.daemonUnavailable,
        );
      }
      return const _KeychainLookupResult(_KeychainLookupStatus.error);
    } catch (_) {
      return const _KeychainLookupResult(_KeychainLookupStatus.error);
    }
  }

  Future<_KeychainDeleteStatus> _tryDeleteKeychainEntry(
    String exe,
    String slot,
  ) async {
    try {
      if (_isLinux) {
        final res = await _invokeKeychainProcess(exe, <String>[
          'clear',
          '--',
          'service',
          _serviceName,
          'slot',
          slot,
        ]);
        if (res.exitCode == 0) {
          return _KeychainDeleteStatus.deletedOrNotFound;
        }
        final errText = (res.stderr?.toString() ?? '').trim();
        if (_isLinuxSecretServiceUnavailable(errText)) {
          return _KeychainDeleteStatus.daemonUnavailable;
        }
        return _KeychainDeleteStatus.error;
      } else if (_isMacOS) {
        final res = await _invokeKeychainProcess(exe, <String>[
          'delete-generic-password',
          '-s',
          _serviceName,
          '-a',
          slot,
        ]);
        // 0 = deleted; 44 = errSecItemNotFound (nothing stale remains).
        return (res.exitCode == 0 || res.exitCode == 44)
            ? _KeychainDeleteStatus.deletedOrNotFound
            : _KeychainDeleteStatus.error;
      }
      return _KeychainDeleteStatus.daemonUnavailable;
    } catch (_) {
      return _KeychainDeleteStatus.error;
    }
  }

  @override
  Future<String?> readApiKey(
    String slot, {
    bool includeEnvFallback = true,
  }) async {
    final validSlot = validateSecretStoreSlot(slot);
    final pending = _sharedWriteQueues[_queueKey];
    if (pending != null) {
      await pending;
    }
    final exe = _resolveExecutable();
    if (exe != null) {
      final lookup = await _tryReadKeychainEntry(exe, validSlot);
      if (lookup.status == _KeychainLookupStatus.found &&
          lookup.value != null) {
        return lookup.value;
      }
    }
    return _fallback.readApiKey(
      validSlot,
      includeEnvFallback: includeEnvFallback,
    );
  }

  @override
  Future<void> writeApiKey(String slot, String? key) async {
    final validSlot = validateSecretStoreSlot(slot);
    final trimmed = key?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return deleteApiKey(validSlot);
    }
    return _enqueueWrite<void>(() async {
      final activeExe = _resolveExecutable();
      var wroteToKeychain = false;
      if (activeExe != null) {
        try {
          ProcessResult? res;
          if (_isLinux) {
            res = await _invokeKeychainProcess(activeExe, <String>[
              'store',
              '--label=Lyra AI API Key',
              '--',
              'service',
              _serviceName,
              'slot',
              validSlot,
            ], stdinPayload: trimmed);
          } else if (_isMacOS) {
            // Wrap in an ASCII-only envelope and pass UTF-8 hex bytes via -X so
            // quotes, spaces, backslashes, non-ASCII, and ASCII hex tokens are
            // stored and read back losslessly without interactive-shell quirks.
            final envelope = _encodeMacOsKeychainPayload(trimmed);
            final hexSecret = _encodeUtf8Hex(envelope);
            final cmd =
                'add-generic-password -U -s $_serviceName -a $validSlot -X $hexSecret\n';
            if (utf8.encode(cmd).length <= _macOsInteractiveMaxLineBytes) {
              res = await _invokeKeychainProcess(activeExe, const <String>[
                '-i',
              ], stdinPayload: cmd);
            }
          }
          if (res != null && res.exitCode == 0) {
            if (_isMacOS) {
              final readBack = await _tryReadKeychainEntry(
                activeExe,
                validSlot,
              );
              wroteToKeychain =
                  readBack.status == _KeychainLookupStatus.found &&
                  readBack.value == trimmed;
            } else {
              wroteToKeychain = true;
            }
          }
        } catch (_) {
          // Fall back to FileSecretStore below after verifying no stale entry remains.
        }
      }
      if (wroteToKeychain) {
        // Remove any stale plaintext copy from fallback store after persisting
        // securely in the OS keychain; propagate cleanup errors rather than
        // deleting the valid keychain entry.
        await _fallback.deleteApiKey(validSlot);
        return;
      }
      if (activeExe != null) {
        final deleteStatus = await _tryDeleteKeychainEntry(
          activeExe,
          validSlot,
        );
        if (deleteStatus == _KeychainDeleteStatus.error) {
          if (_isMacOS) {
            throw FileSystemException(
              'Refusing to fall back to file secret store because OS keychain deletion failed or was locked/timed out.',
              validSlot,
            );
          }
          final lookup = await _tryReadKeychainEntry(activeExe, validSlot);
          if (lookup.status == _KeychainLookupStatus.found ||
              lookup.status == _KeychainLookupStatus.error) {
            throw FileSystemException(
              'Refusing to fall back to file secret store because OS keychain could not be cleared or verified absent.',
              validSlot,
            );
          }
        }
      }
      await _fallback.writeApiKey(validSlot, trimmed);
    });
  }

  @override
  Future<void> deleteApiKey(String slot) async {
    final validSlot = validateSecretStoreSlot(slot);
    return _enqueueWrite<void>(() async {
      final activeExe = _resolveExecutable();
      var deleteStatus = _KeychainDeleteStatus.deletedOrNotFound;
      if (activeExe != null) {
        deleteStatus = await _tryDeleteKeychainEntry(activeExe, validSlot);
      }
      await _fallback.deleteApiKey(validSlot);
      if (activeExe != null && deleteStatus == _KeychainDeleteStatus.error) {
        if (_isMacOS) {
          throw FileSystemException(
            'Unable to delete API key from OS keychain; keychain error, lock, or timeout occurred.',
            validSlot,
          );
        }
        final lookup = await _tryReadKeychainEntry(activeExe, validSlot);
        if (lookup.status == _KeychainLookupStatus.found ||
            lookup.status == _KeychainLookupStatus.error) {
          throw FileSystemException(
            'Unable to delete API key from OS keychain; secret entry remains readable or keychain is unavailable.',
            validSlot,
          );
        }
      }
    });
  }
}

/// Desktop/IO factory implementation for [createPlatformSecretStore].
SecretStore createPlatformSecretStoreImpl({
  String? overrideFilePath,
  Map<String, String>? environmentOverride,
}) {
  try {
    final fileStore = FileSecretStore(
      filePath: overrideFilePath,
      environment: environmentOverride,
    );
    if (overrideFilePath == null &&
        OsKeychainSecretStore.isAvailable(environment: environmentOverride)) {
      return OsKeychainSecretStore(
        fallback: fileStore,
        environment: environmentOverride,
      );
    }
    return fileStore;
  } on StateError {
    // Fail safe to in-memory store if no absolute user config directory exists.
    return InMemorySecretStore(
      environment: environmentOverride ?? Platform.environment,
      caseInsensitiveEnv: Platform.isWindows,
    );
  }
}
