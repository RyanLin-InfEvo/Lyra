// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter/widgets.dart';

const int _kMaxExistsCacheEntries = 512;
final Map<String, bool> _fileExistsCache = <String, bool>{};

bool _cachedFileExists(String path) {
  if (_fileExistsCache[path] == true) {
    return true;
  }
  bool exists;
  try {
    exists = File(path).existsSync();
  } catch (_) {
    exists = false;
  }
  if (exists) {
    if (_fileExistsCache.length >= _kMaxExistsCacheEntries) {
      _fileExistsCache.remove(_fileExistsCache.keys.first);
    }
    _fileExistsCache[path] = true;
  }
  return exists;
}

/// Desktop (`dart:io`) local image renderer using `Image.file`.
///
/// Safely falls back to [fallback] whenever [filePath] is null/empty, the file
/// does not exist on disk, or decoding fails. Caches file-existence lookups to
/// avoid repeated synchronous `stat()` calls inside `build()` and forwards
/// [cacheWidth]/[cacheHeight] so full-resolution cover art is downscaled during
/// decoding.
Widget buildPlatformLocalImage({
  required String? filePath,
  required Widget fallback,
  double? width,
  double? height,
  int? cacheWidth,
  int? cacheHeight,
  BoxFit fit = BoxFit.cover,
  String? semanticLabel,
  double? opacity,
}) {
  final trimmed = filePath?.trim();
  if (trimmed == null || trimmed.isEmpty) {
    return fallback;
  }

  if (!_cachedFileExists(trimmed)) {
    return fallback;
  }

  final ImageProvider<Object> baseProvider = FileImage(File(trimmed));
  final ImageProvider<Object> provider =
      (cacheWidth != null || cacheHeight != null)
      ? ResizeImage(
          baseProvider,
          width: cacheWidth,
          height: cacheHeight,
          policy: ResizeImagePolicy.fit,
        )
      : baseProvider;

  return Image(
    image: provider,
    width: width,
    height: height,
    fit: fit,
    semanticLabel: semanticLabel,
    opacity: opacity != null ? AlwaysStoppedAnimation<double>(opacity) : null,
    gaplessPlayback: true,
    errorBuilder: (context, error, stackTrace) {
      _fileExistsCache.remove(trimmed);
      return fallback;
    },
  );
}
