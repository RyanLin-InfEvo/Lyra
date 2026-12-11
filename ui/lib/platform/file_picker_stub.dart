// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Canonical supported audio file extensions (stub for Web / non-IO targets).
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

/// Canonical supported image file extensions (stub for Web / non-IO targets).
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

/// Returns true if [filePath] has a non-dotfile basename with a supported audio extension.
bool isSupportedAudioFilePath(String filePath) {
  final segments = filePath.split(RegExp(r'[/\\]'));
  final baseName = segments.isEmpty ? '' : segments.last;
  final dotIndex = baseName.lastIndexOf('.');
  if (dotIndex <= 0) return false;
  final ext = baseName.substring(dotIndex).toLowerCase();
  return kSupportedAudioExtensions.contains(ext);
}

/// Returns true if [filePath] has a non-dotfile basename with a supported image extension.
bool isSupportedImageFilePath(String filePath) {
  final segments = filePath.split(RegExp(r'[/\\]'));
  final baseName = segments.isEmpty ? '' : segments.last;
  final dotIndex = baseName.lastIndexOf('.');
  if (dotIndex <= 0) return false;
  final ext = baseName.substring(dotIndex).toLowerCase();
  return kSupportedImageExtensions.contains(ext);
}

/// Web / non-IO stub for path kind inspection.
Future<LocalPathKind> inspectLocalPathKind(String rawPath) async =>
    LocalPathKind.missing;

/// Web / non-IO stub for local directory audio scanning.
Future<DirectoryScanResult> scanLocalAudioDirectory(
  String directoryPath, {
  bool includeSubfolders = false,
  int maxSubfolderDepth = kDefaultMaxSubfolderDepth,
}) async =>
    const DirectoryScanResult(audioPaths: <String>[], directoryExists: false);

/// Web / non-IO stub for desktop audio file picking.
Future<String?> pickLocalAudioFile() async => null;

/// Detailed file-picking result for Web / non-IO targets.
Future<({bool pickerAvailable, String? path})>
pickLocalAudioFileWithStatus() async => (pickerAvailable: false, path: null);

/// Multi-file picking stub for Web / non-IO targets.
Future<({bool pickerAvailable, List<String> paths})>
pickLocalAudioFilesWithStatus() async =>
    (pickerAvailable: false, paths: const <String>[]);

/// Directory picking stub for Web / non-IO targets.
Future<({bool pickerAvailable, String? path})>
pickLocalDirectoryWithStatus() async => (pickerAvailable: false, path: null);

/// Web / non-IO stub for desktop image file picking.
Future<String?> pickImageFile() async => null;

/// Detailed image file-picking result for Web / non-IO targets.
Future<({bool pickerAvailable, String? path})>
pickImageFileWithStatus() async => (pickerAvailable: false, path: null);
