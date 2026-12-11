// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

typedef PickerProcessRunner =
    Future<ProcessResult> Function(String executable, List<String> arguments);

/// Canonical supported audio file extensions aligned with Core `IngestionService`
/// and `CasMaintenanceService`.
const Set<String> kSupportedAudioExtensions = {
  '.flac',
  '.wav',
  '.mp3',
  '.m4a',
  '.aac',
  '.alac',
  '.ogg',
  '.opus',
  '.aiff',
  '.aif',
  '.wv',
  '.ape',
  '.dsf',
  '.dff',
  '.webm',
};

/// Canonical supported image file extensions aligned with Core `ImageService`.
const Set<String> kSupportedImageExtensions = {
  '.png',
  '.jpg',
  '.jpeg',
  '.webp',
  '.gif',
  '.bmp',
  '.tiff',
  '.tif',
  '.avif',
  '.heic',
};

/// Maximum nested subfolder levels allowed during recursive folder scanning.
const int kDefaultMaxSubfolderDepth = 4;

const String _zenityAudioFilter =
    '--file-filter=Audio files | *.flac *.wav *.mp3 *.m4a *.aac *.alac *.ogg *.opus *.dsf *.dff *.aiff *.aif *.wv *.ape *.webm';

const String _kdialogAudioFilter =
    '*.flac *.wav *.mp3 *.m4a *.aac *.alac *.ogg *.opus *.dsf *.dff *.aiff *.aif *.wv *.ape *.webm | Audio files';

const String _zenityImageFilter =
    '--file-filter=Image files | *.png *.jpg *.jpeg *.webp *.gif *.bmp *.tiff *.tif *.avif *.heic';

const String _kdialogImageFilter =
    '*.png *.jpg *.jpeg *.webp *.gif *.bmp *.tiff *.tif *.avif *.heic | Image files';

/// Kind of a user-provided local filesystem path.
enum LocalPathKind { missing, file, directory }

/// Result returned by [scanLocalAudioDirectory].
class DirectoryScanResult {
  final List<String> audioPaths;
  final bool hitDepthLimit;
  final int skippedDirectoryCount;
  final bool directoryExists;

  const DirectoryScanResult({
    required this.audioPaths,
    this.hitDepthLimit = false,
    this.skippedDirectoryCount = 0,
    this.directoryExists = true,
  });
}

/// Returns true if [filePath] has a supported audio file extension (case-insensitive).
bool isSupportedAudioFilePath(String filePath) {
  final ext = p.extension(filePath).toLowerCase();
  return kSupportedAudioExtensions.contains(ext);
}

/// Returns true if [filePath] has a supported image file extension (case-insensitive).
bool isSupportedImageFilePath(String filePath) {
  final ext = p.extension(filePath).toLowerCase();
  return kSupportedImageExtensions.contains(ext);
}

/// Inspects whether [rawPath] points to a local file, directory, or is missing.
Future<LocalPathKind> inspectLocalPathKind(String rawPath) async {
  final trimmed = rawPath.trim();
  if (trimmed.isEmpty) return LocalPathKind.missing;
  try {
    final type = await FileSystemEntity.type(trimmed, followLinks: true);
    if (type == FileSystemEntityType.directory) return LocalPathKind.directory;
    if (type == FileSystemEntityType.file) return LocalPathKind.file;
    return LocalPathKind.missing;
  } catch (_) {
    return LocalPathKind.missing;
  }
}

/// Scans [directoryPath] for supported audio files.
///
/// When [includeSubfolders] is false, only files directly inside [directoryPath]
/// (depth 0) are returned. When true, nested subfolders are traversed up to
/// [maxSubfolderDepth] levels (hard-capped at [kDefaultMaxSubfolderDepth] = 4).
/// Hidden entries (`.`-prefixed, including macOS `._*` AppleDouble files) and
/// symlinks (`followLinks: false`) are skipped safely.
Future<DirectoryScanResult> scanLocalAudioDirectory(
  String directoryPath, {
  bool includeSubfolders = false,
  int maxSubfolderDepth = kDefaultMaxSubfolderDepth,
}) async {
  final trimmed = directoryPath.trim();
  if (trimmed.isEmpty) {
    return const DirectoryScanResult(
      audioPaths: <String>[],
      directoryExists: false,
    );
  }

  final root = Directory(trimmed);
  if (!await root.exists()) {
    return const DirectoryScanResult(
      audioPaths: <String>[],
      directoryExists: false,
    );
  }

  final effectiveMaxDepth = includeSubfolders
      ? maxSubfolderDepth.clamp(0, kDefaultMaxSubfolderDepth)
      : 0;

  final discovered = <String>[];
  var hitDepthLimit = false;
  var skippedDirCount = 0;

  final queue = Queue<({Directory dir, int depth})>()
    ..add((dir: root, depth: 0));

  while (queue.isNotEmpty) {
    final current = queue.removeFirst();
    List<FileSystemEntity> entries;
    try {
      entries = await current.dir
          .list(recursive: false, followLinks: false)
          .toList();
    } catch (_) {
      skippedDirCount += 1;
      continue;
    }

    for (final entity in entries) {
      final baseName = p.basename(entity.path);
      if (baseName.isEmpty || baseName.startsWith('.')) {
        continue;
      }

      if (entity is File) {
        if (isSupportedAudioFilePath(entity.path)) {
          discovered.add(entity.path);
        }
      } else if (entity is Directory) {
        if (current.depth < effectiveMaxDepth) {
          queue.add((dir: entity, depth: current.depth + 1));
        } else if (includeSubfolders) {
          hitDepthLimit = true;
        }
      }
    }
  }

  discovered.sort();
  return DirectoryScanResult(
    audioPaths: discovered,
    hitDepthLimit: hitDepthLimit,
    skippedDirectoryCount: skippedDirCount,
    directoryExists: true,
  );
}

/// Opens a native desktop file dialog to select a single local audio file path.
Future<String?> pickLocalAudioFile() async {
  final result = await pickLocalAudioFileWithStatus();
  return result.path;
}

/// Opens a native desktop file dialog and reports whether a native picker was available.
Future<({bool pickerAvailable, String? path})> pickLocalAudioFileWithStatus() {
  return pickLocalAudioFileWithRunnerDetailed(
    runner: Process.run,
    isLinux: Platform.isLinux,
    isMacOS: Platform.isMacOS,
  );
}

/// Opens a native desktop file dialog supporting multi-file selection.
Future<({bool pickerAvailable, List<String> paths})>
pickLocalAudioFilesWithStatus() {
  return pickLocalAudioFilesWithRunnerDetailed(
    runner: Process.run,
    isLinux: Platform.isLinux,
    isMacOS: Platform.isMacOS,
  );
}

/// Opens a native desktop directory picker dialog.
Future<({bool pickerAvailable, String? path})> pickLocalDirectoryWithStatus() {
  return pickLocalDirectoryWithRunnerDetailed(
    runner: Process.run,
    isLinux: Platform.isLinux,
    isMacOS: Platform.isMacOS,
  );
}

/// Opens a native desktop file dialog to select a single local image file path.
Future<String?> pickImageFile() async {
  final result = await pickImageFileWithStatus();
  return result.path;
}

/// Opens a native desktop image file dialog and reports whether a native picker was available.
Future<({bool pickerAvailable, String? path})> pickImageFileWithStatus() {
  return pickImageFileWithRunnerDetailed(
    runner: Process.run,
    isLinux: Platform.isLinux,
    isMacOS: Platform.isMacOS,
  );
}

@visibleForTesting
Future<String?> pickLocalAudioFileWithRunner({
  required PickerProcessRunner runner,
  required bool isLinux,
  required bool isMacOS,
}) async {
  final result = await pickLocalAudioFileWithRunnerDetailed(
    runner: runner,
    isLinux: isLinux,
    isMacOS: isMacOS,
  );
  return result.path;
}

@visibleForTesting
Future<({bool pickerAvailable, String? path})>
pickLocalAudioFileWithRunnerDetailed({
  required PickerProcessRunner runner,
  required bool isLinux,
  required bool isMacOS,
}) async {
  if (isLinux) {
    // Prefer zenity (GNOME/GTK); only fall back to kdialog when zenity binary is missing.
    final zenity = await _runPicker(runner, 'zenity', const [
      '--file-selection',
      '--title=Select Audio File',
      _zenityAudioFilter,
      '--file-filter=All files | *',
    ]);
    if (zenity.invoked) {
      return (pickerAvailable: true, path: zenity.path);
    }

    final kdialog = await _runPicker(runner, 'kdialog', const [
      '--getopenfilename',
      '.',
      _kdialogAudioFilter,
    ]);
    return (pickerAvailable: kdialog.invoked, path: kdialog.path);
  }

  if (isMacOS) {
    final res = await _runPicker(runner, 'osascript', const [
      '-e',
      'POSIX path of (choose file with prompt "Select Audio File")',
    ]);
    return (pickerAvailable: res.invoked, path: res.path);
  }

  return (pickerAvailable: false, path: null);
}

@visibleForTesting
Future<({bool pickerAvailable, List<String> paths})>
pickLocalAudioFilesWithRunnerDetailed({
  required PickerProcessRunner runner,
  required bool isLinux,
  required bool isMacOS,
}) async {
  if (isLinux) {
    final zenity = await _runMultiPicker(runner, 'zenity', const [
      '--file-selection',
      '--multiple',
      '--separator=\n',
      '--title=Select Audio Files',
      _zenityAudioFilter,
      '--file-filter=All files | *',
    ]);
    if (zenity.invoked) {
      return (pickerAvailable: true, paths: zenity.paths);
    }

    final kdialog = await _runMultiPicker(runner, 'kdialog', const [
      '--getopenfilename',
      '.',
      _kdialogAudioFilter,
      '--multiple',
      '--separate-output',
    ]);
    return (pickerAvailable: kdialog.invoked, paths: kdialog.paths);
  }

  if (isMacOS) {
    const script =
        'set chosenFiles to choose file with prompt "Select Audio Files" with multiple selections allowed\n'
        'set outPaths to ""\n'
        'repeat with f in chosenFiles\n'
        '  set outPaths to outPaths & (POSIX path of f) & linefeed\n'
        'end repeat\n'
        'return outPaths';
    final res = await _runMultiPicker(runner, 'osascript', const [
      '-e',
      script,
    ]);
    return (pickerAvailable: res.invoked, paths: res.paths);
  }

  return (pickerAvailable: false, paths: const <String>[]);
}

@visibleForTesting
Future<({bool pickerAvailable, String? path})>
pickLocalDirectoryWithRunnerDetailed({
  required PickerProcessRunner runner,
  required bool isLinux,
  required bool isMacOS,
}) async {
  if (isLinux) {
    final zenity = await _runPicker(runner, 'zenity', const [
      '--file-selection',
      '--directory',
      '--title=Select Music Folder',
    ]);
    if (zenity.invoked) {
      return (pickerAvailable: true, path: zenity.path);
    }

    final kdialog = await _runPicker(runner, 'kdialog', const [
      '--getexistingdirectory',
      '.',
    ]);
    return (pickerAvailable: kdialog.invoked, path: kdialog.path);
  }

  if (isMacOS) {
    final res = await _runPicker(runner, 'osascript', const [
      '-e',
      'POSIX path of (choose folder with prompt "Select Music Folder")',
    ]);
    return (pickerAvailable: res.invoked, path: res.path);
  }

  return (pickerAvailable: false, path: null);
}

@visibleForTesting
Future<({bool pickerAvailable, String? path})> pickImageFileWithRunnerDetailed({
  required PickerProcessRunner runner,
  required bool isLinux,
  required bool isMacOS,
}) async {
  if (isLinux) {
    final zenity = await _runPicker(runner, 'zenity', const [
      '--file-selection',
      '--title=Select Image File',
      _zenityImageFilter,
      '--file-filter=All files | *',
    ]);
    if (zenity.invoked) {
      return (pickerAvailable: true, path: zenity.path);
    }

    final kdialog = await _runPicker(runner, 'kdialog', const [
      '--getopenfilename',
      '.',
      _kdialogImageFilter,
    ]);
    return (pickerAvailable: kdialog.invoked, path: kdialog.path);
  }

  if (isMacOS) {
    final res = await _runPicker(runner, 'osascript', const [
      '-e',
      'POSIX path of (choose file with prompt "Select Image File" of type {"public.image", "public.png", "public.jpeg", "org.webmproject.webp", "com.compuserve.gif", "com.microsoft.bmp", "public.tiff", "public.avif", "public.heic"})',
    ]);
    return (pickerAvailable: res.invoked, path: res.path);
  }

  return (pickerAvailable: false, path: null);
}

Future<({bool invoked, String? path})> _runPicker(
  PickerProcessRunner runner,
  String executable,
  List<String> args,
) async {
  try {
    final result = await runner(executable, args);
    if (result.exitCode != 0) {
      return (invoked: true, path: null);
    }
    final selected = result.stdout.toString().trim();
    return (invoked: true, path: selected.isEmpty ? null : selected);
  } on ProcessException {
    return (invoked: false, path: null);
  } catch (_) {
    return (invoked: false, path: null);
  }
}

Future<({bool invoked, List<String> paths})> _runMultiPicker(
  PickerProcessRunner runner,
  String executable,
  List<String> args,
) async {
  try {
    final result = await runner(executable, args);
    if (result.exitCode != 0) {
      return (invoked: true, paths: const <String>[]);
    }
    final raw = result.stdout.toString();
    final seen = <String>{};
    final paths = <String>[];
    for (final line in raw.split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty && seen.add(trimmed)) {
        paths.add(trimmed);
      }
    }
    return (invoked: true, paths: paths);
  } on ProcessException {
    return (invoked: false, paths: const <String>[]);
  } catch (_) {
    return (invoked: false, paths: const <String>[]);
  }
}
