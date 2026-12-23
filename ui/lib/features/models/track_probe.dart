// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'artist_governance.dart';

const double _kMaxSafeDoubleInt = 9007199254740991.0;

int? _parseSafeInt(dynamic value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) {
    final d = value.toDouble();
    if (!d.isFinite ||
        d != d.truncateToDouble() ||
        d.abs() > _kMaxSafeDoubleInt) {
      return null;
    }
    return d.toInt();
  }
  if (value is String) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    final parsedInt = int.tryParse(trimmed);
    if (parsedInt != null) return parsedInt;
    final parsedDouble = double.tryParse(trimmed);
    if (parsedDouble != null &&
        parsedDouble.isFinite &&
        parsedDouble == parsedDouble.truncateToDouble() &&
        parsedDouble.abs() <= _kMaxSafeDoubleInt) {
      return parsedDouble.toInt();
    }
  }
  return null;
}

/// Per-field boolean toggles and Phase 2 overrides passed to Core `ImportTrack` RPC.
@immutable
class ImportEmbeddedFlags {
  final bool importEmbeddedTitle;
  final bool importEmbeddedArtist;
  final bool importEmbeddedAlbum;
  final bool importEmbeddedDate;
  final bool importEmbeddedCover;
  final bool importEmbeddedLyrics;
  final bool importEmbeddedTrackNumber;
  final String? sourceType;
  final String? note;

  /// Optional Phase 2 explicit overrides.
  final String? titleOverride;
  final String? albumOverride;
  final String? workOverride;
  final int? trackNumberOverride;
  final List<TrackArtistInput>? artistsOverride;
  final List<AliasRecordInput>? aliasesToRecord;

  const ImportEmbeddedFlags({
    this.importEmbeddedTitle = true,
    this.importEmbeddedArtist = true,
    this.importEmbeddedAlbum = true,
    this.importEmbeddedDate = true,
    this.importEmbeddedCover = true,
    this.importEmbeddedLyrics = true,
    this.importEmbeddedTrackNumber = true,
    this.sourceType,
    this.note,
    this.titleOverride,
    this.albumOverride,
    this.workOverride,
    this.trackNumberOverride,
    this.artistsOverride,
    this.aliasesToRecord,
  });

  ImportEmbeddedFlags copyWith({
    bool? importEmbeddedTitle,
    bool? importEmbeddedArtist,
    bool? importEmbeddedAlbum,
    bool? importEmbeddedDate,
    bool? importEmbeddedCover,
    bool? importEmbeddedLyrics,
    bool? importEmbeddedTrackNumber,
    String? sourceType,
    String? note,
    String? titleOverride,
    String? albumOverride,
    String? workOverride,
    int? trackNumberOverride,
    List<TrackArtistInput>? artistsOverride,
    List<AliasRecordInput>? aliasesToRecord,
    bool clearTitleOverride = false,
    bool clearAlbumOverride = false,
    bool clearWorkOverride = false,
    bool clearTrackNumberOverride = false,
    bool clearArtistsOverride = false,
    bool clearAliasesToRecord = false,
  }) {
    return ImportEmbeddedFlags(
      importEmbeddedTitle: importEmbeddedTitle ?? this.importEmbeddedTitle,
      importEmbeddedArtist: importEmbeddedArtist ?? this.importEmbeddedArtist,
      importEmbeddedAlbum: importEmbeddedAlbum ?? this.importEmbeddedAlbum,
      importEmbeddedDate: importEmbeddedDate ?? this.importEmbeddedDate,
      importEmbeddedCover: importEmbeddedCover ?? this.importEmbeddedCover,
      importEmbeddedLyrics: importEmbeddedLyrics ?? this.importEmbeddedLyrics,
      importEmbeddedTrackNumber:
          importEmbeddedTrackNumber ?? this.importEmbeddedTrackNumber,
      sourceType: sourceType ?? this.sourceType,
      note: note ?? this.note,
      titleOverride: clearTitleOverride
          ? null
          : (titleOverride ?? this.titleOverride),
      albumOverride: clearAlbumOverride
          ? null
          : (albumOverride ?? this.albumOverride),
      workOverride: clearWorkOverride
          ? null
          : (workOverride ?? this.workOverride),
      trackNumberOverride: clearTrackNumberOverride
          ? null
          : (trackNumberOverride ?? this.trackNumberOverride),
      artistsOverride: clearArtistsOverride
          ? null
          : (artistsOverride ?? this.artistsOverride),
      aliasesToRecord: clearAliasesToRecord
          ? null
          : (aliasesToRecord ?? this.aliasesToRecord),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ImportEmbeddedFlags &&
        other.importEmbeddedTitle == importEmbeddedTitle &&
        other.importEmbeddedArtist == importEmbeddedArtist &&
        other.importEmbeddedAlbum == importEmbeddedAlbum &&
        other.importEmbeddedDate == importEmbeddedDate &&
        other.importEmbeddedCover == importEmbeddedCover &&
        other.importEmbeddedLyrics == importEmbeddedLyrics &&
        other.importEmbeddedTrackNumber == importEmbeddedTrackNumber &&
        other.sourceType == sourceType &&
        other.note == note &&
        other.titleOverride == titleOverride &&
        other.albumOverride == albumOverride &&
        other.workOverride == workOverride &&
        other.trackNumberOverride == trackNumberOverride &&
        listEquals(other.artistsOverride, artistsOverride) &&
        listEquals(other.aliasesToRecord, aliasesToRecord);
  }

  @override
  int get hashCode => Object.hash(
    importEmbeddedTitle,
    importEmbeddedArtist,
    importEmbeddedAlbum,
    importEmbeddedDate,
    importEmbeddedCover,
    importEmbeddedLyrics,
    importEmbeddedTrackNumber,
    sourceType,
    note,
    titleOverride,
    albumOverride,
    workOverride,
    trackNumberOverride,
    artistsOverride == null ? null : Object.hashAll(artistsOverride!),
    aliasesToRecord == null ? null : Object.hashAll(aliasesToRecord!),
  );

  @override
  String toString() =>
      'ImportEmbeddedFlags(title: $importEmbeddedTitle, artist: $importEmbeddedArtist, album: $importEmbeddedAlbum, date: $importEmbeddedDate, cover: $importEmbeddedCover, lyrics: $importEmbeddedLyrics, trackNumber: $importEmbeddedTrackNumber)';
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

  static int? _parseInt(dynamic value) => _parseSafeInt(value);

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
  final List<String> rawArtists;
  final String? composer;
  final String? rawArtist;
  final String? rawTitle;
  final String? rawAlbum;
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
    this.rawArtists = const [],
    this.composer,
    this.rawArtist,
    this.rawTitle,
    this.rawAlbum,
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

  static int? _parseInt(dynamic value) => _parseSafeInt(value);

  static double? _parseDouble(dynamic value) {
    if (value == null) return null;
    if (value is double) return value;
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.trim());
    return null;
  }

  static List<String> _parseStringList(dynamic value) {
    if (value is! List) return const [];
    final out = <String>[];
    for (final item in value) {
      if (item is! String) continue;
      final s = item.trim();
      if (s.isNotEmpty) out.add(s);
    }
    return List<String>.unmodifiable(out);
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
      rawArtists: _parseStringList(json['raw_artists']),
      composer: _nonEmptyString(json['composer']),
      rawArtist: _nonEmptyString(json['raw_artist']),
      rawTitle: _nonEmptyString(json['raw_title']),
      rawAlbum: _nonEmptyString(json['raw_album']),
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
      embeddedLyrics: List<ProbedLyricsSummary>.unmodifiable(lyrics),
    );
  }

  bool get hasEmbeddedTitle => title != null && title!.trim().isNotEmpty;
  bool get hasEmbeddedArtist =>
      (artist != null && artist!.trim().isNotEmpty) ||
      rawArtists.any((a) => a.trim().isNotEmpty);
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
