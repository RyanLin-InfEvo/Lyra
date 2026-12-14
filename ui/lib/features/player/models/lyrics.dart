// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

/// Represents a single line of lyrics with an associated timestamp.
@immutable
class LyricsLine {
  final Duration timestamp;
  final String text;

  const LyricsLine({required this.timestamp, required this.text});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LyricsLine &&
          runtimeType == other.runtimeType &&
          timestamp == other.timestamp &&
          text == other.text;

  @override
  int get hashCode => Object.hash(timestamp, text);

  @override
  String toString() => 'LyricsLine(timestamp: $timestamp, text: "$text")';
}

/// Container model for parsed lyrics data, supporting both synced LRC and unsynced formats.
@immutable
class LyricsData {
  // Mirrors Core's `is_lrc_timestamp_at` in `core/src/services/text_service.cpp`.
  static final RegExp _lrcTimestampRegex = RegExp(
    r'\[(\d{1,3}):([0-5]\d)(?:[.:](\d{1,8}))?\]',
  );
  static final RegExp _elrcInlineTimingRegex = RegExp(
    r'<\d{1,3}:[0-5]\d(?:[.:]\d{1,8})?>',
  );
  static final RegExp _lrcMetadataRegex = RegExp(r'^\s*\[[a-zA-Z_]+:.*\]\s*$');
  static final RegExp _lineSplitRegex = RegExp(r'\r?\n');
  static final RegExp _multiSpaceRegex = RegExp(r' {2,}');
  static final RegExp _srtIndexRegex = RegExp(r'^\d+$');
  static final RegExp _srtTimecodeRegex = RegExp(
    r'^\s*\d{1,2}:\d{2}:\d{2}[.,]\d{1,3}\s*-->\s*\d{1,2}:\d{2}:\d{2}[.,]\d{1,3}(?:\s+.*)?$',
  );
  static final RegExp _srtInlineTagRegex = RegExp(
    r'</?(?:i|b|u|s|font)(?:\s[^>]*)?>',
    caseSensitive: false,
  );
  static final RegExp _xmlCommentRegex = RegExp(r'<!--[\s\S]*?-->');
  static final RegExp _ttmlBodyRegex = RegExp(
    r'<(?:[a-zA-Z_][\w.-]*:)?body\b[^>]*>([\s\S]*?)</(?:[a-zA-Z_][\w.-]*:)?body>',
    caseSensitive: false,
  );
  static final RegExp _ttmlParagraphRegex = RegExp(
    r'<(?:[a-zA-Z_][\w.-]*:)?p\b[^>]*>([\s\S]*?)</(?:[a-zA-Z_][\w.-]*:)?p>',
    caseSensitive: false,
  );
  static final RegExp _ttmlBreakRegex = RegExp(
    r'<(?:[a-zA-Z_][\w.-]*:)?br\s*/?>',
    caseSensitive: false,
  );
  static final RegExp _xmlTagRegex = RegExp(r'<[^>]+>');
  static final RegExp _horizontalWhitespaceRegex = RegExp(r'[ \t]+');

  final List<LyricsLine> lines;
  final bool isSynced;
  final String? rawText;

  const LyricsData({required this.lines, required this.isSynced, this.rawText});

  const LyricsData.empty() : lines = const [], isSynced = false, rawText = '';

  /// Parses [raw] lyrics text according to the declared asset [format].
  ///
  /// - `lrc` / `elrc`: delegates to [LyricsData.fromLrc].
  /// - `srt`: strips cue numbers, timecode ranges, and simple inline tags.
  /// - `ttml` / `xml`: extracts text from `<body>` `<p>` elements (or strips tags),
  ///   converting `<br/>` into line breaks and decoding basic XML entities.
  /// - `txt` (and any unknown format): preserves raw unsynced lines verbatim,
  ///   including bracketed section headers, blank lines, and literal `[mm:ss]` text.
  factory LyricsData.parse(String raw, {required String format}) {
    switch (format.trim().toLowerCase()) {
      case 'lrc':
      case 'elrc':
        return LyricsData.fromLrc(raw);
      case 'srt':
        return _parseSrt(raw);
      case 'ttml':
      case 'xml':
        return _parseTtml(raw);
      case 'txt':
      default:
        return _parsePlainText(raw);
    }
  }

  /// Parses an LRC or enhanced-LRC formatted string into [LyricsData].
  ///
  /// - Matches timestamps using Core's rule: 1-3 digit minutes, seconds `00..59`,
  ///   and optional `.` or `:` fractional digits (1-8 digits, resolved to ms).
  /// - Handles multiple timestamps per line: `[00:12.30][00:45.00]Hello world`.
  /// - Strips inline enhanced-LRC timing tags such as `<00:12.34>`.
  /// - Strips metadata headers like `[ar: ...]`, `[ti: ...]`, etc.
  /// - Chronologically sorts parsed lines by [LyricsLine.timestamp].
  /// - Falls back to unsynced lines with [Duration.zero] if no timestamps are found.
  factory LyricsData.fromLrc(String lrcContent) {
    final content = _stripUtf8Bom(lrcContent);
    final rawLines = content.split(_lineSplitRegex);
    final List<LyricsLine> syncedLines = [];
    final List<String> plainLines = [];

    for (final rawLine in rawLines) {
      final trimmed = rawLine.trim();
      if (trimmed.isEmpty) continue;

      final matches = _lrcTimestampRegex.allMatches(rawLine).toList();
      if (matches.isNotEmpty) {
        final text = rawLine
            .replaceAll(_lrcTimestampRegex, '')
            .replaceAll(_elrcInlineTimingRegex, '')
            .replaceAll(_multiSpaceRegex, ' ')
            .trim();
        for (final match in matches) {
          final minutes = int.parse(match.group(1)!);
          final seconds = int.parse(match.group(2)!);
          final fractionStr = match.group(3);
          final milliseconds = fractionStr == null
              ? 0
              : int.parse(
                  fractionStr.length >= 3
                      ? fractionStr.substring(0, 3)
                      : fractionStr.padRight(3, '0'),
                );

          syncedLines.add(
            LyricsLine(
              timestamp: Duration(
                minutes: minutes,
                seconds: seconds,
                milliseconds: milliseconds,
              ),
              text: text,
            ),
          );
        }
      } else if (!_lrcMetadataRegex.hasMatch(trimmed)) {
        final cleaned = trimmed
            .replaceAll(_elrcInlineTimingRegex, '')
            .replaceAll(_multiSpaceRegex, ' ')
            .trim();
        if (cleaned.isNotEmpty) {
          plainLines.add(cleaned);
        }
      }
    }

    if (syncedLines.isNotEmpty) {
      syncedLines.sort((a, b) => a.timestamp.compareTo(b.timestamp));
      return LyricsData(
        lines: List.unmodifiable(syncedLines),
        isSynced: true,
        rawText: lrcContent,
      );
    }

    if (plainLines.isNotEmpty) {
      final unsynced = plainLines
          .map((text) => LyricsLine(timestamp: Duration.zero, text: text))
          .toList(growable: false);
      return LyricsData(
        lines: List.unmodifiable(unsynced),
        isSynced: false,
        rawText: lrcContent,
      );
    }

    return LyricsData(lines: const [], isSynced: false, rawText: lrcContent);
  }

  static String _stripUtf8Bom(String input) {
    return input.startsWith('\uFEFF') ? input.substring(1) : input;
  }

  static String _decodeXmlEntities(String input) {
    return input
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&amp;', '&');
  }

  static LyricsData _parsePlainText(String raw) {
    if (raw.trim().isEmpty) {
      return LyricsData(lines: const [], isSynced: false, rawText: raw);
    }
    final lines = raw
        .split(_lineSplitRegex)
        .map((line) => LyricsLine(timestamp: Duration.zero, text: line))
        .toList(growable: false);
    return LyricsData(
      lines: List.unmodifiable(lines),
      isSynced: false,
      rawText: raw,
    );
  }

  static LyricsData _parseSrt(String raw) {
    final content = _stripUtf8Bom(raw);
    final rawLines = content.split(_lineSplitRegex);
    final lines = <LyricsLine>[];

    for (var i = 0; i < rawLines.length; i++) {
      final trimmed = rawLines[i].trim();
      if (trimmed.isEmpty) continue;
      if (_srtTimecodeRegex.hasMatch(trimmed)) continue;
      if (_srtIndexRegex.hasMatch(trimmed) &&
          i + 1 < rawLines.length &&
          _srtTimecodeRegex.hasMatch(rawLines[i + 1])) {
        continue;
      }
      final cleaned = trimmed.replaceAll(_srtInlineTagRegex, '').trim();
      if (cleaned.isNotEmpty) {
        lines.add(LyricsLine(timestamp: Duration.zero, text: cleaned));
      }
    }

    return LyricsData(
      lines: List.unmodifiable(lines),
      isSynced: false,
      rawText: raw,
    );
  }

  static LyricsData _parseTtml(String raw) {
    final content = _stripUtf8Bom(raw).replaceAll(_xmlCommentRegex, '');
    final bodyMatch = _ttmlBodyRegex.firstMatch(content);
    final scope = bodyMatch?.group(1) ?? content;
    final paragraphMatches = _ttmlParagraphRegex.allMatches(scope).toList();
    final lines = <LyricsLine>[];

    void appendFragment(String fragment) {
      final stripped = fragment
          .replaceAll(_ttmlBreakRegex, '\n')
          .replaceAll(_xmlTagRegex, '');
      for (final part in stripped.split(_lineSplitRegex)) {
        final cleaned = _decodeXmlEntities(
          part,
        ).replaceAll(_horizontalWhitespaceRegex, ' ').trim();
        if (cleaned.isNotEmpty) {
          lines.add(LyricsLine(timestamp: Duration.zero, text: cleaned));
        }
      }
    }

    if (paragraphMatches.isNotEmpty) {
      for (final match in paragraphMatches) {
        appendFragment(match.group(1)!);
      }
    } else {
      appendFragment(scope);
    }

    return LyricsData(
      lines: List.unmodifiable(lines),
      isSynced: false,
      rawText: raw,
    );
  }

  /// Returns the 0-based index of the active lyrics line at [position].
  ///
  /// Returns -1 if [lines] is empty or if [position] is earlier than [lines.first.timestamp].
  int findActiveIndex(Duration position) {
    if (lines.isEmpty || position < lines.first.timestamp) {
      return -1;
    }

    int low = 0;
    int high = lines.length - 1;
    int result = -1;

    while (low <= high) {
      final mid = (low + high) >> 1;
      if (lines[mid].timestamp <= position) {
        result = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }

    return result;
  }
}
