// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'mock_domains/mock_assets_and_audio_mixin.dart';
import 'mock_domains/mock_catalog_relations_mixin.dart';
import 'mock_domains/mock_lyra_state_base.dart';
import 'mock_domains/mock_maintenance_and_system_mixin.dart';
import 'mock_domains/mock_media_and_metadata_mixin.dart';
import 'mock_domains/mock_works_and_tracks_mixin.dart';

/// Stateful in-memory database and domain engine backing [MockLyraBridge].
///
/// Mirrors the Core C++ SQLite schema (all 20 tables), hydration joins,
/// Single-Level Star Topology audio versioning, CAS maintenance, and
/// Database Explorer contracts in pure Dart.
class MockLyraState extends MockLyraStateBase
    with
        MockWorksAndTracksMixin,
        MockCatalogRelationsMixin,
        MockAssetsAndAudioMixin,
        MockMediaAndMetadataMixin,
        MockMaintenanceAndSystemMixin {
  static const int maxTextContentBytes = MockLyraStateBase.maxTextContentBytes;
  static const int maxLanguageBytes = MockLyraStateBase.maxLanguageBytes;
  static const int maxDomainListLimit = MockLyraStateBase.maxDomainListLimit;
  static const int maxBrowseLimit = MockLyraStateBase.maxBrowseLimit;

  MockLyraState() {
    reset();
  }

  static Map<String, dynamic> ok(
    dynamic data, {
    int code = 200,
    String? message,
  }) => MockLyraStateBase.ok(data, code: code, message: message);

  static Map<String, dynamic> err(int code, String errorType, String message) =>
      MockLyraStateBase.err(code, errorType, message);
}
