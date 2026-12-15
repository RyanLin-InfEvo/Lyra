// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../models/track.dart';
import '../models/track_probe.dart';

/// Lifecycle status of a single staged audio file in `ImportAudioModal`.
enum ImportItemStatus { pending, importing, imported, failed, canceled }

/// Embedded metadata fields that can be toggled per row or per column on import.
enum ImportMetadataField { title, artist, album, date, cover, lyrics }

/// Shared column widths and minimum viewport width for the import preview table.
abstract final class ImportTableMetrics {
  static const double colCheckW = 36.0;
  static const double colTitleW = 200.0;
  static const double colArtistW = 128.0;
  static const double colAlbumW = 152.0;
  static const double colDateW = 92.0;
  static const double colCoverW = 104.0;
  static const double colLyricsW = 112.0;
  static const double tableMinWidth =
      colCheckW +
      colTitleW +
      colArtistW +
      colAlbumW +
      colDateW +
      colCoverW +
      colLyricsW;
}

/// Mutable staging entry representing one local audio file queued for probe/import.
class StagedImportItem {
  final String sourcePath;
  TrackProbeMetadata? probe;
  bool isProbing;
  bool needsThumbnailBackfill;
  String? probeError;
  bool selected;
  ImportEmbeddedFlags flags;
  ImportItemStatus status;
  String? importError;
  Track? importedTrack;

  StagedImportItem({required this.sourcePath, this.isProbing = true})
    : needsThumbnailBackfill = false,
      selected = true,
      flags = const ImportEmbeddedFlags(),
      status = ImportItemStatus.pending;

  String get displayFileName {
    if (probe != null && probe!.fileName.isNotEmpty) return probe!.fileName;
    final parts = sourcePath.split(RegExp(r'[/\\]'));
    return parts.isEmpty ? sourcePath : parts.last;
  }

  String get displayFallbackTitle {
    if (probe != null && probe!.fallbackTitle.isNotEmpty) {
      return probe!.fallbackTitle;
    }
    return displayFileName.replaceAll(RegExp(r'\.[^.]+$'), '');
  }

  bool get canImport =>
      !isProbing &&
      probeError == null &&
      status != ImportItemStatus.imported &&
      selected;

  bool hasField(ImportMetadataField field) {
    final p = probe;
    if (p == null) return false;
    switch (field) {
      case ImportMetadataField.title:
        return p.hasEmbeddedTitle;
      case ImportMetadataField.artist:
        return p.hasEmbeddedArtist;
      case ImportMetadataField.album:
        return p.hasEmbeddedAlbum;
      case ImportMetadataField.date:
        return p.hasEmbeddedDate;
      case ImportMetadataField.cover:
        return p.hasCoverArt;
      case ImportMetadataField.lyrics:
        return p.hasEmbeddedLyrics;
    }
  }

  bool isFieldEnabled(ImportMetadataField field) {
    switch (field) {
      case ImportMetadataField.title:
        return flags.importEmbeddedTitle;
      case ImportMetadataField.artist:
        return flags.importEmbeddedArtist;
      case ImportMetadataField.album:
        return flags.importEmbeddedAlbum;
      case ImportMetadataField.date:
        return flags.importEmbeddedDate;
      case ImportMetadataField.cover:
        return flags.importEmbeddedCover;
      case ImportMetadataField.lyrics:
        return flags.importEmbeddedLyrics;
    }
  }

  void setFieldEnabled(ImportMetadataField field, bool value) {
    switch (field) {
      case ImportMetadataField.title:
        flags = flags.copyWith(importEmbeddedTitle: value);
      case ImportMetadataField.artist:
        flags = flags.copyWith(importEmbeddedArtist: value);
      case ImportMetadataField.album:
        flags = flags.copyWith(importEmbeddedAlbum: value);
      case ImportMetadataField.date:
        flags = flags.copyWith(importEmbeddedDate: value);
      case ImportMetadataField.cover:
        flags = flags.copyWith(importEmbeddedCover: value);
      case ImportMetadataField.lyrics:
        flags = flags.copyWith(importEmbeddedLyrics: value);
    }
  }
}

/// Computes the tri-state header checkbox state for a metadata [field] column.
({bool value, bool indeterminate, bool enabled}) computeImportFieldHeaderState(
  List<StagedImportItem> items,
  ImportMetadataField field,
) {
  final applicable = items
      .where(
        (item) =>
            item.status != ImportItemStatus.imported &&
            item.selected &&
            item.hasField(field),
      )
      .toList();
  if (applicable.isEmpty) {
    return (value: false, indeterminate: false, enabled: false);
  }
  final enabledCount = applicable
      .where((item) => item.isFieldEnabled(field))
      .length;
  if (enabledCount == applicable.length) {
    return (value: true, indeterminate: false, enabled: true);
  }
  if (enabledCount == 0) {
    return (value: false, indeterminate: false, enabled: true);
  }
  return (value: false, indeterminate: true, enabled: true);
}

/// Computes the tri-state header checkbox state for row selection across [items].
({bool value, bool indeterminate, bool enabled}) computeImportRowSelectAllState(
  List<StagedImportItem> items,
) {
  final selectable = items
      .where(
        (item) =>
            !item.isProbing &&
            item.probeError == null &&
            item.status != ImportItemStatus.imported,
      )
      .toList();
  if (selectable.isEmpty) {
    return (value: false, indeterminate: false, enabled: false);
  }
  final selectedCount = selectable.where((item) => item.selected).length;
  if (selectedCount == selectable.length) {
    return (value: true, indeterminate: false, enabled: true);
  }
  if (selectedCount == 0) {
    return (value: false, indeterminate: false, enabled: true);
  }
  return (value: false, indeterminate: true, enabled: true);
}
