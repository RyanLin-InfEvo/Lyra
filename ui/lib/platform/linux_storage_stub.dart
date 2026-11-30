// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

export 'package:path_provider_platform_interface/path_provider_platform_interface.dart'
    show PathProviderPlatform;

/// Stub implementation of PathProviderLinux for non-IO platforms (e.g. Web).
class PathProviderLinux extends PathProviderPlatform {
  /// Constructs a stub instance.
  PathProviderLinux.private({
    Map<String, String> environment = const <String, String>{},
    String? executableName,
    String? applicationId,
  });
}

/// Stub migration function for non-IO platforms.
Future<void> migrateLinuxPreferences({dynamic dataHomeDir}) async {}

/// Stub preference synchronizer for non-IO platforms.
void configureLinuxSharedPreferences(PathProviderPlatform provider) {}

/// Stub platform-path resolver for non-IO platforms (e.g. Web).
String? resolveStorageRootPath({
  required String operatingSystem,
  required Map<String, String> environment,
  String? linuxDataHomePath,
}) => null;

/// Stub storage root resolver for non-IO platforms (e.g. Web).
Future<String?> resolveLyraStorageRoot({
  dynamic dataHomeDir,
  Map<String, String>? environment,
}) async => null;
