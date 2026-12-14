// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'asset.dart';
import 'audio.dart';

/// Deterministic ranking for physical CAS assets sharing a single decoded PCM stream.
///
/// Reflects Lyra's container preference (WAV -> AIFF -> FLAC -> ALAC -> other lossless -> lossy)
/// with larger byte size and lexical hash ordering as deterministic tie-breakers.
int rankAssetContainer(Asset asset) {
  final mime = asset.mimeType.toLowerCase();
  if (mime.contains('wav') || mime.contains('wave')) return 60;
  if (mime.contains('aiff') || mime.contains('aif')) return 50;
  if (mime.contains('flac')) return 40;
  if (mime.contains('alac')) return 35;
  if (mime.contains('dsd') || mime.contains('dsf') || mime.contains('dff')) {
    return 30;
  }
  if (mime.contains('opus')) return 20;
  if (mime.contains('aac') || mime.contains('m4a') || mime.contains('mp4')) {
    return 15;
  }
  if (mime.contains('ogg') || mime.contains('vorbis')) return 12;
  if (mime.contains('mpeg') || mime.contains('mp3')) return 10;
  return 0;
}

/// Returns [assets] sorted with the preferred physical encoding first.
List<Asset> sortAssetsByPreference(Iterable<Asset> assets) {
  final list = List<Asset>.from(assets);
  list.sort((a, b) {
    final rankCmp = rankAssetContainer(b).compareTo(rankAssetContainer(a));
    if (rankCmp != 0) return rankCmp;
    final sizeCmp = b.fileSize.compareTo(a.fileSize);
    if (sizeCmp != 0) return sizeCmp;
    return a.fileHash.compareTo(b.fileHash);
  });
  return list;
}

/// Selects the preferred physical [Asset] for display or fallback binding,
/// returning `null` when [assets] is empty.
Asset? selectPreferredAsset(
  Iterable<Asset> assets, {
  String? preferredFileHash,
}) {
  final sorted = sortAssetsByPreference(assets);
  if (sorted.isEmpty) return null;
  final target = preferredFileHash?.trim() ?? '';
  if (target.isNotEmpty) {
    for (final asset in sorted) {
      if (asset.fileHash == target) return asset;
    }
  }
  return sorted.first;
}

/// Derives a concise uppercase container format token (e.g. `WAV`, `FLAC`,
/// `DSD`, `DSF`, `DFF`) from a single physical [asset], falling back to its
/// trimmed MIME type or `'FILE'` when unrecognized.
String deriveAssetShortFormat(Asset asset) {
  final token = _shortTokenFromString(asset.mimeType);
  if (token != null) return token;
  final trimmed = asset.mimeType.trim();
  return trimmed.isNotEmpty ? trimmed : 'FILE';
}

/// Derives a concise uppercase format token (e.g. `WAV`, `FLAC`) from [audio]'s
/// preferred physical asset, or `null` when undetermined.
String? deriveAudioShortFormat(Audio audio, {String? preferredFileHash}) {
  final asset = selectPreferredAsset(
    audio.assets,
    preferredFileHash: preferredFileHash,
  );
  return _shortTokenFromString(asset?.mimeType ?? '');
}

/// Derives a descriptive container label for inspector display, avoiding
/// hardcoded `.assets.first` indexing.
String describeAudioContainer(
  Audio audio, {
  String? preferredFileHash,
  String? fallbackTrackFormat,
}) {
  final sorted = sortAssetsByPreference(audio.assets);
  final asset = selectPreferredAsset(
    sorted,
    preferredFileHash: preferredFileHash,
  );
  final base = _describeFormatString(asset?.mimeType ?? '');
  if (base != null) {
    if (sorted.length > 1) {
      final formats = <String>[];
      for (final item in sorted) {
        final token = _shortTokenFromString(item.mimeType);
        if (token != null && !formats.contains(token)) {
          formats.add(token);
        }
      }
      if (formats.length > 1) {
        return '${formats.join(' / ')} (${sorted.length} files)';
      }
      return '$base (${sorted.length} files)';
    }
    return base;
  }

  final fallback = _describeFormatString(fallbackTrackFormat ?? '');
  if (fallback != null) return fallback;
  if (audio.bitDepth > 0) return 'PCM (${audio.bitDepth}-bit)';
  return 'Unknown';
}

String? _shortTokenFromString(String raw) {
  final lower = raw.toLowerCase();
  if (lower.contains('wav') || lower.contains('wave')) return 'WAV';
  if (lower.contains('aiff') || lower.contains('aif')) return 'AIFF';
  if (lower.contains('flac')) return 'FLAC';
  if (lower.contains('alac')) return 'ALAC';
  if (lower.contains('dff') || lower.contains('dsdiff')) return 'DFF';
  if (lower.contains('dsf')) return 'DSF';
  if (lower.contains('dsd')) return 'DSD';
  if (lower.contains('opus')) return 'OPUS';
  if (lower.contains('mpeg') || lower.contains('mp3')) return 'MP3';
  if (lower.contains('aac') || lower.contains('m4a') || lower.contains('mp4')) {
    return 'M4A';
  }
  if (lower.contains('ogg') || lower.contains('vorbis')) return 'OGG';
  return null;
}

String? _describeFormatString(String raw) {
  final lower = raw.toLowerCase();
  if (lower.contains('wav') || lower.contains('wave')) return 'WAV (Lossless)';
  if (lower.contains('aiff') || lower.contains('aif')) return 'AIFF (Lossless)';
  if (lower.contains('flac')) return 'FLAC (Lossless)';
  if (lower.contains('alac')) return 'ALAC (Lossless)';
  if (lower.contains('dff') || lower.contains('dsdiff')) {
    return 'DFF (Lossless)';
  }
  if (lower.contains('dsf')) return 'DSF (Lossless)';
  if (lower.contains('dsd')) return 'DSD (Lossless)';
  if (lower.contains('opus')) return 'Opus (Lossy)';
  if (lower.contains('mpeg') || lower.contains('mp3')) return 'MP3 (Lossy)';
  if (lower.contains('aac') || lower.contains('m4a') || lower.contains('mp4')) {
    return 'M4A (Lossy)';
  }
  if (lower.contains('ogg') || lower.contains('vorbis')) return 'OGG (Lossy)';
  return null;
}
