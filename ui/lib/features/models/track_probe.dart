// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:typed_data';

/// Per-field boolean toggles passed to Core `ImportTrack` RPC.
class ImportEmbeddedFlags {
  final bool importEmbeddedTitle;
  final bool importEmbeddedArtist;
  final bool importEmbeddedAlbum;
  final bool importEmbeddedDate;
  final bool importEmbeddedCover;
  final bool importEmbeddedLyrics;
  final String? sourceType;
  final String? note;

  const ImportEmbeddedFlags({
    this.importEmbeddedTitle = true,
    this.importEmbeddedArtist = true,
    this.importEmbeddedAlbum = true,
    this.importEmbeddedDate = true,
    this.importEmbeddedCover = true,
    this.importEmbeddedLyrics = true,
    this.sourceType,
    this.note,
  });

  ImportEmbeddedFlags copyWith({
    bool? importEmbeddedTitle,
    bool? importEmbeddedArtist,
    bool? importEmbeddedAlbum,
    bool? importEmbeddedDate,
    bool? importEmbeddedCover,
    bool? importEmbeddedLyrics,
    String? sourceType,
    String? note,
  }) {
    return ImportEmbeddedFlags(
      importEmbeddedTitle: importEmbeddedTitle ?? this.importEmbeddedTitle,
      importEmbeddedArtist: importEmbeddedArtist ?? this.importEmbeddedArtist,
      importEmbeddedAlbum: importEmbeddedAlbum ?? this.importEmbeddedAlbum,
      importEmbeddedDate: importEmbeddedDate ?? this.importEmbeddedDate,
      importEmbeddedCover: importEmbeddedCover ?? this.importEmbeddedCover,
      importEmbeddedLyrics: importEmbeddedLyrics ?? this.importEmbeddedLyrics,
      sourceType: sourceType ?? this.sourceType,
      note: note ?? this.note,
    );
  }
}

/// Summary of an embedded lyrics tag discovered by `ProbeTrackMetadata`.
class ProbedLyricsSummary {
  final String language;
  final String format;
  final int lineCount;
  final String preview;

  const ProbedLyricsSummary({
    this.language = '',
    this.format = 'txt',
    this.lineCount = 0,
    this.preview = '',
  });

  static int? _parseInt(dynamic value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }

  factory ProbedLyricsSummary.fromJson(Map<String, dynamic> json) {
    return ProbedLyricsSummary(
      language: json['language']?.toString() ?? '',
      format: json['format']?.toString() ?? 'txt',
      lineCount: _parseInt(json['line_count']) ?? 0,
      preview: json['preview']?.toString() ?? '',
    );
  }

  /// Concise display label such as `LRC (jpn)` or `TXT`.
  String get shortLabel {
    final fmt = format.trim().isEmpty ? 'TXT' : format.trim().toUpperCase();
    final lang = language.trim();
    return lang.isEmpty ? fmt : '$fmt ($lang)';
  }
}

/// Read-only metadata snapshot returned by Core `ProbeTrackMetadata` RPC.
class TrackProbeMetadata {
  final String sourcePath;
  final String fileName;
  final String fallbackTitle;
  final int fileSize;
  final String fileHash;
  final bool alreadyInCas;

  final double duration;
  final int sampleRate;
  final int channels;
  final int bitDepth;
  final String format;

  final String? title;
  final String? artist;
  final String? albumArtist;
  final String? album;
  final String? date;
  final int? recordingYear;
  final int? recordingMonth;
  final int? recordingDay;
  final String? trackNumber;
  final int? parsedTrackPosition;

  final bool hasCoverArt;
  final int? coverWidth;
  final int? coverHeight;
  final String? coverCodec;
  final String? coverThumbnailBase64;
  final String? coverThumbnailMime;

  final List<ProbedLyricsSummary> embeddedLyrics;

  Uint8List? _cachedThumbnailBytes;
  bool _thumbnailDecoded = false;

  TrackProbeMetadata({
    required this.sourcePath,
    required this.fileName,
    required this.fallbackTitle,
    this.fileSize = 0,
    this.fileHash = '',
    this.alreadyInCas = false,
    this.duration = 0.0,
    this.sampleRate = 0,
    this.channels = 0,
    this.bitDepth = 0,
    this.format = '',
    this.title,
    this.artist,
    this.albumArtist,
    this.album,
    this.date,
    this.recordingYear,
    this.recordingMonth,
    this.recordingDay,
    this.trackNumber,
    this.parsedTrackPosition,
    this.hasCoverArt = false,
    this.coverWidth,
    this.coverHeight,
    this.coverCodec,
    this.coverThumbnailBase64,
    this.coverThumbnailMime,
    this.embeddedLyrics = const [],
  });

  static String? _nonEmptyString(dynamic value) {
    if (value == null) return null;
    final s = value.toString();
    return s.trim().isEmpty ? null : s;
  }

  static int? _parseInt(dynamic value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }

  static double? _parseDouble(dynamic value) {
    if (value == null) return null;
    if (value is double) return value;
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.trim());
    return null;
  }

  factory TrackProbeMetadata.fromJson(Map<String, dynamic> json) {
    final rawLyrics = json['embedded_lyrics'];
    final lyrics = <ProbedLyricsSummary>[];
    if (rawLyrics is List) {
      for (final item in rawLyrics) {
        if (item is Map) {
          lyrics.add(
            ProbedLyricsSummary.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    }

    final sourcePath = json['source_path']?.toString() ?? '';
    final fileName =
        _nonEmptyString(json['file_name']) ??
        sourcePath.split(RegExp(r'[/\\]')).last;
    final fallbackTitle =
        _nonEmptyString(json['fallback_title']) ??
        fileName.replaceAll(RegExp(r'\.[^.]+$'), '');

    return TrackProbeMetadata(
      sourcePath: sourcePath,
      fileName: fileName,
      fallbackTitle: fallbackTitle,
      fileSize: _parseInt(json['file_size']) ?? 0,
      fileHash: json['file_hash']?.toString() ?? '',
      alreadyInCas: json['already_in_cas'] == true,
      duration: _parseDouble(json['duration']) ?? 0.0,
      sampleRate: _parseInt(json['sample_rate']) ?? 0,
      channels: _parseInt(json['channels']) ?? 0,
      bitDepth: _parseInt(json['bit_depth']) ?? 0,
      format: json['format']?.toString() ?? '',
      title: _nonEmptyString(json['title']),
      artist: _nonEmptyString(json['artist']),
      albumArtist: _nonEmptyString(json['album_artist']),
      album: _nonEmptyString(json['album']),
      date: _nonEmptyString(json['date']),
      recordingYear: _parseInt(json['recording_year']),
      recordingMonth: _parseInt(json['recording_month']),
      recordingDay: _parseInt(json['recording_day']),
      trackNumber: _nonEmptyString(json['track_number']),
      parsedTrackPosition: _parseInt(json['parsed_track_position']),
      hasCoverArt: json['has_cover_art'] == true,
      coverWidth: _parseInt(json['cover_width']),
      coverHeight: _parseInt(json['cover_height']),
      coverCodec: _nonEmptyString(json['cover_codec']),
      coverThumbnailBase64: _nonEmptyString(json['cover_thumbnail_base64']),
      coverThumbnailMime: _nonEmptyString(json['cover_thumbnail_mime']),
      embeddedLyrics: lyrics,
    );
  }

  bool get hasEmbeddedTitle => title != null && title!.trim().isNotEmpty;
  bool get hasEmbeddedArtist => artist != null && artist!.trim().isNotEmpty;
  bool get hasEmbeddedAlbumArtist =>
      albumArtist != null && albumArtist!.trim().isNotEmpty;
  bool get hasEmbeddedAlbum => album != null && album!.trim().isNotEmpty;
  bool get hasEmbeddedDate =>
      recordingYear != null || (date != null && date!.trim().isNotEmpty);
  bool get hasEmbeddedLyrics => embeddedLyrics.isNotEmpty;

  /// True when embedded `ALBUM` matches embedded `TITLE` (common for digital singles).
  bool get isAlbumDuplicateOfTitle {
    if (!hasEmbeddedTitle || !hasEmbeddedAlbum) return false;
    return title!.trim().toLowerCase() == album!.trim().toLowerCase();
  }

  /// Formatted recording date string (`YYYY-MM-DD`, `YYYY-MM`, `YYYY`, or raw tag).
  String? get formattedDate {
    if (recordingYear != null) {
      final y = recordingYear!.toString().padLeft(4, '0');
      if (recordingMonth != null) {
        final m = recordingMonth!.toString().padLeft(2, '0');
        if (recordingDay != null) {
          final d = recordingDay!.toString().padLeft(2, '0');
          return '$y-$m-$d';
        }
        return '$y-$m';
      }
      return y;
    }
    return date;
  }

  /// Concise text representation of embedded cover art.
  String get coverSummaryText {
    if (!hasCoverArt) return '—';
    if (coverWidth != null &&
        coverHeight != null &&
        coverWidth! > 0 &&
        coverHeight! > 0) {
      return '$coverWidth×$coverHeight';
    }
    return 'Embedded';
  }

  /// Concise text representation of embedded lyrics.
  String get lyricsSummaryText {
    if (embeddedLyrics.isEmpty) return '—';
    if (embeddedLyrics.length == 1) {
      return embeddedLyrics.first.shortLabel;
    }
    return '${embeddedLyrics.first.shortLabel} +${embeddedLyrics.length - 1}';
  }

  /// Lazily decodes `coverThumbnailBase64` into raw image bytes, returning `null` if invalid or absent.
  Uint8List? get coverThumbnailBytes {
    if (_thumbnailDecoded) return _cachedThumbnailBytes;
    _thumbnailDecoded = true;
    final b64 = coverThumbnailBase64;
    if (b64 == null || b64.isEmpty) return null;
    try {
      final bytes = base64Decode(b64);
      if (bytes.isEmpty) return null;
      _cachedThumbnailBytes = bytes;
      return _cachedThumbnailBytes;
    } catch (_) {
      return null;
    }
  }
}
