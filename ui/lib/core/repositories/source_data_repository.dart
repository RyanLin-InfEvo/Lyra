// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../../features/models/source_data.dart';
import '../bridge/lyra_bridge.dart';
import 'base_repository.dart';

/// Domain repository for source provenance records.
class SourceDataRepository extends BaseRepository {
  SourceDataRepository([super.bridge]);

  /// Retrieves source provenance data for a physical file asset identified by [fileHash].
  Future<SourceData?> getSourceDataByAssetHash(String fileHash) async {
    try {
      final response = await bridge.executeCommand('source_data.get_by_asset', {
        'file_hash': fileHash,
      });
      final data = unpackMap(response);
      if (data.isEmpty) return null;
      return SourceData.fromJson(data);
    } on LyraBridgeException catch (e) {
      if (e.code == 404) return null;
      rethrow;
    }
  }

  /// Creates a new source provenance data record.
  Future<SourceData> createSourceData(SourceData sourceData) async {
    final payload = <String, dynamic>{
      'file_hash': sourceData.fileHash.trim(),
      'source_type': sourceData.sourceType,
      'original_path': sourceData.originalPath,
      'note': sourceData.note,
    };
    final response = await bridge.executeCommand(
      'source_data.create',
      payload,
    );
    final data = unpackMap(response);
    return SourceData.fromJson(data);
  }
}
