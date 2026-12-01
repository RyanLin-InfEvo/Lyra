// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

import 'base_repository.dart';

/// Represents a CAS-backed text asset (e.g. synced LRC lyrics, liner notes, biography).
@immutable
class TextAssetRecord {
  final String textHash;
  final String fileHash;
  final String language;
  final String encoding;
  final String format;
  final String? role;
  final String? content;
  final int? existingSameSlotCount;

  const TextAssetRecord({
    required this.textHash,
    required this.fileHash,
    this.language = '',
    this.encoding = 'utf-8',
    this.format = 'txt',
    this.role,
    this.content,
    this.existingSameSlotCount,
  });

  factory TextAssetRecord.fromJson(Map<String, dynamic> json) {
    final rawSlotCount = json['existing_same_slot_count'];
    return TextAssetRecord(
      textHash: (json['text_hash'] ?? json['textHash'])?.toString() ?? '',
      fileHash: (json['file_hash'] ?? json['fileHash'])?.toString() ?? '',
      language: json['language']?.toString() ?? '',
      encoding: json['encoding']?.toString() ?? 'utf-8',
      format: json['format']?.toString() ?? 'txt',
      role: json['role']?.toString(),
      content: json['content']?.toString(),
      existingSameSlotCount: rawSlotCount is num ? rawSlotCount.toInt() : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'text_hash': textHash,
      'file_hash': fileHash,
      'language': language,
      'encoding': encoding,
      'format': format,
      if (role != null) 'role': role,
      if (content != null) 'content': content,
      if (existingSameSlotCount != null)
        'existing_same_slot_count': existingSameSlotCount,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TextAssetRecord &&
        other.textHash == textHash &&
        other.fileHash == fileHash &&
        other.language == language &&
        other.encoding == encoding &&
        other.format == format &&
        other.role == role &&
        other.content == content &&
        other.existingSameSlotCount == existingSameSlotCount;
  }

  @override
  int get hashCode => Object.hash(
    textHash,
    fileHash,
    language,
    encoding,
    format,
    role,
    content,
    existingSameSlotCount,
  );
}

/// Domain repository for CAS-backed text and lyrics entities (`text.*` RPCs).
class TextRepository extends BaseRepository {
  TextRepository([super.bridge]);

  /// Saves text content (or attaches an existing [textHash]) to [entityId] with [role].
  Future<TextAssetRecord> saveText({
    required String entityId,
    required String role,
    String? content,
    String? format,
    String? language,
    String? textHash,
  }) async {
    final hasContent = content != null;
    final hasHash = textHash != null && textHash.trim().isNotEmpty;
    if (!hasContent && !hasHash) {
      throw ArgumentError("Provide either 'content' or 'textHash'.");
    }
    if (hasContent && hasHash) {
      throw ArgumentError("Provide only one of 'content' or 'textHash'.");
    }

    final params = <String, dynamic>{
      'entity_id': entityId,
      'role': role,
      if (hasHash) 'text_hash': textHash.trim(),
      if (hasContent) 'content': content,
      if (hasContent && format != null) 'format': format,
      if (hasContent && language != null) 'language': language,
    };
    final response = await bridge.executeCommand('text.save', params);
    final data = unpackMap(response);
    return TextAssetRecord.fromJson(data);
  }

  /// Retrieves a text record with its UTF-8 content by [textHash] or by [entityId]
  /// (optionally filtered by [role] and [language]).
  Future<TextAssetRecord> getText({
    String? textHash,
    String? entityId,
    String? role,
    String? language,
  }) async {
    final hasHash = textHash != null && textHash.trim().isNotEmpty;
    final hasEntity = entityId != null && entityId.trim().isNotEmpty;
    if (!hasHash && !hasEntity) {
      throw ArgumentError("Provide either 'textHash' or 'entityId'.");
    }
    if (hasHash && hasEntity) {
      throw ArgumentError("Provide only one of 'textHash' or 'entityId'.");
    }

    final params = <String, dynamic>{
      if (hasHash) 'text_hash': textHash.trim(),
      if (hasEntity) 'entity_id': entityId.trim(),
      if (hasEntity && role != null) 'role': role,
      if (hasEntity && language != null) 'language': language,
    };
    final response = await bridge.executeCommand('text.get', params);
    final data = unpackMap(response);
    return TextAssetRecord.fromJson(data);
  }

  /// Lists all text metadata records linked to [entityId], optionally filtered
  /// by [role] and/or [language].
  Future<List<TextAssetRecord>> getEntityTexts(
    String entityId, {
    String? role,
    String? language,
  }) async {
    final response = await bridge.executeCommand('text.get_entity_texts', {
      'entity_id': entityId,
      'role': ?role,
      'language': ?language,
    });
    final items = unpackList(response);
    return items
        .whereType<Map>()
        .map(
          (item) => TextAssetRecord.fromJson(Map<String, dynamic>.from(item)),
        )
        .toList();
  }

  /// Unlinks a text asset [textHash] from [entityId].
  Future<void> unlinkText({
    required String entityId,
    required String textHash,
  }) async {
    final response = await bridge.executeCommand('text.unlink', {
      'entity_id': entityId,
      'text_hash': textHash,
    });
    checkResponse(response);
  }
}
