// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';

/// Web / non-IO stub for local image rendering.
///
/// Never references `dart:io` or `Image.file`; always renders [fallback].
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
  return fallback;
}
