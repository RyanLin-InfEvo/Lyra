// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter/widgets.dart';

/// Desktop (`dart:io`) local image renderer using `Image.file`.
///
/// Safely falls back to [fallback] whenever [filePath] is null/empty, the file
/// does not exist on disk, or decoding fails.
Widget buildPlatformLocalImage({
  required String? filePath,
  required Widget fallback,
  double? width,
  double? height,
  BoxFit fit = BoxFit.cover,
  String? semanticLabel,
}) {
  final trimmed = filePath?.trim();
  if (trimmed == null || trimmed.isEmpty) {
    return fallback;
  }

  final file = File(trimmed);
  try {
    if (!file.existsSync()) {
      return fallback;
    }
  } catch (_) {
    return fallback;
  }

  return Image.file(
    file,
    width: width,
    height: height,
    fit: fit,
    semanticLabel: semanticLabel,
    gaplessPlayback: true,
    errorBuilder: (context, error, stackTrace) => fallback,
  );
}
