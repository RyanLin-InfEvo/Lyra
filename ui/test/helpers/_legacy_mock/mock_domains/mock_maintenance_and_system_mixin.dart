// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:ui/features/cas_pool/models/engine_config.dart';
import '../mock_audio_player.dart';
import '../mock_lyra_seed.dart';
import 'mock_lyra_state_base.dart';

/// Mock domain handlers for CAS Maintenance, Database Maintenance & Explorer,
/// Audio Resolution/Comparison, Devices, and System Config.
mixin MockMaintenanceAndSystemMixin on MockLyraStateBase {
  // ---------------------------------------------------------------------------
  // Domain: CAS Maintenance (`cas.*`)
  // ---------------------------------------------------------------------------

  Set<String> _referencedAssetHashes() {
    final referenced = <String>{};
    for (final link in audioAssets) {
      referenced.add(link['file_hash']!);
    }
    for (final img in images) {
      referenced.add(img['file_hash'] as String);
    }
    for (final txt in texts) {
      referenced.add(txt['file_hash'] as String);
    }
    return referenced;
  }

  List<Map<String, dynamic>> _collectCurrentOrphans() {
    final referenced = _referencedAssetHashes();
    final orphans = <Map<String, dynamic>>[];

    for (final asset in assets) {
      final hash = asset['file_hash'] as String;
      if (referenced.contains(hash)) continue;
      final mime =
          (asset['mime_type'] as String?) ?? 'application/octet-stream';
      final assetType = (asset['asset_type'] as String?) ?? 'other';
      final sdList = sourceData
          .where((s) => s['file_hash'] == hash)
          .map(
            (s) => {
              'id': s['id'],
              'source_type': s['source_type'],
              'original_path': s['original_path'],
              'created_at': s['created_at'],
              'note': s['note'],
            },
          )
          .toList();
      final inspection = orphanInspections[hash] != null
          ? cloneMap(orphanInspections[hash]!)
          : _defaultInspectionFor(assetType, mime);

      orphans.add({
        'file_hash': hash,
        'source': 'db_orphan',
        'path': MockLyraSeed.buildCasObjectPath(hash, mime),
        'file_exists': true,
        'file_size': (asset['file_size'] as int?) ?? 0,
        'mime_type': mime,
        'asset_type': assetType,
        'created_at': asset['created_at'],
        'source_data': sdList,
        'inspection': inspection,
      });
    }

    for (final untracked in diskUntracked) {
      orphans.add({
        'file_hash': untracked['file_hash'],
        'source': 'disk_untracked',
        'path': untracked['path'],
        'file_exists': untracked['file_exists'] ?? true,
        'file_size': (untracked['file_size'] as int?) ?? 0,
        'mime_type': untracked['mime_type'] ?? 'application/octet-stream',
        'asset_type': untracked['asset_type'] ?? 'other',
        'created_at': null,
        'source_data': <Map<String, dynamic>>[],
        'inspection': untracked['inspection'] != null
            ? cloneMap(untracked['inspection'] as Map<String, dynamic>)
            : null,
      });
    }

    return orphans;
  }

  Map<String, dynamic> _defaultInspectionFor(String assetType, String mime) {
    final extUpper = MockLyraSeed.extensionForMime(mime).toUpperCase();
    switch (assetType) {
      case 'audio':
        return {
          'kind': 'audio',
          'format': extUpper,
          'duration': 180.0,
          'sample_rate': 44100,
          'channels': 2,
          'has_cover_art': false,
          'title': null,
          'artist': null,
          'album': null,
        };
      case 'image':
        return {
          'kind': 'image',
          'format': extUpper,
          'width': 1000,
          'height': 1000,
        };
      case 'text':
        return {
          'kind': 'text',
          'format': extUpper,
          'preview': '',
          'truncated': false,
        };
      default:
        return {'kind': 'other', 'format': extUpper};
    }
  }

  Map<String, dynamic> getCasStats() {
    int totalBytes = 0;
    int audioBytes = 0;
    int imageBytes = 0;
    int textBytes = 0;
    int otherBytes = 0;

    for (final asset in assets) {
      final size = (asset['file_size'] as int?) ?? 0;
      final type = ((asset['asset_type'] as String?) ?? 'other').toLowerCase();
      totalBytes += size;
      switch (type) {
        case 'audio':
          audioBytes += size;
          break;
        case 'image':
          imageBytes += size;
          break;
        case 'text':
          textBytes += size;
          break;
        default:
          otherBytes += size;
          break;
      }
    }

    int diskUntrackedBytes = 0;
    for (final u in diskUntracked) {
      diskUntrackedBytes += (u['file_size'] as int?) ?? 0;
    }

    final totalObjects = assets.length;
    final diskObjects = totalObjects + diskUntracked.length;
    final diskBytes = totalBytes + diskUntrackedBytes;
    final hasDiskMismatch =
        diskObjects != totalObjects || diskBytes != totalBytes;

    final orphans = _collectCurrentOrphans();
    int orphanedBytes = 0;
    for (final o in orphans) {
      orphanedBytes += (o['file_size'] as int?) ?? 0;
    }

    return MockLyraStateBase.ok({
      'total_objects': totalObjects,
      'total_bytes': totalBytes,
      'audio_bytes': audioBytes,
      'image_bytes': imageBytes,
      'text_bytes': textBytes,
      'other_bytes': otherBytes,
      'disk_objects': diskObjects,
      'disk_bytes': diskBytes,
      'has_disk_mismatch': hasDiskMismatch,
      'waveform_cache_bytes': waveformCacheBytes,
      'database_bytes': databaseSizeBytes + walSizeBytes,
      'orphaned_count': orphans.length,
      'orphaned_bytes': orphanedBytes,
    });
  }

  Map<String, dynamic> verifyCasAll() {
    final mismatches = <Map<String, dynamic>>[];
    int valid = 0;
    int missing = 0;
    int corrupted = 0;

    for (final asset in assets) {
      final hash = asset['file_hash'] as String;
      final verified = (asset['verified'] as bool?) ?? true;
      if (verified) {
        valid += 1;
      } else {
        corrupted += 1;
        final mime =
            (asset['mime_type'] as String?) ?? 'application/octet-stream';
        mismatches.add({
          'file_hash': hash,
          'reason': 'hash_mismatch',
          'expected_hash': hash,
          'actual_hash': MockLyraSeed.deterministicHex64('corrupted:$hash'),
          'path': MockLyraSeed.buildCasObjectPath(hash, mime),
        });
      }
    }

    for (final untracked in diskUntracked) {
      final hash = untracked['file_hash'] as String;
      mismatches.add({
        'file_hash': hash,
        'reason': 'untracked',
        'expected_hash': null,
        'actual_hash': hash,
        'path': untracked['path'],
      });
    }

    return MockLyraStateBase.ok({
      'checked': assets.length,
      'valid': valid,
      'missing': missing,
      'corrupted': corrupted,
      'untracked': diskUntracked.length,
      'mismatches': mismatches,
    });
  }

  Map<String, dynamic> pruneCasOrphans(Map<String, dynamic> params) {
    for (final key in const [
      'dry_run',
      'prune_unreferenced_audio',
      'prune_unreferenced_images',
      'prune_unreferenced_texts',
    ]) {
      if (params.containsKey(key) && params[key] is! bool) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Parameter '$key' must be a boolean",
        );
      }
    }
    final pruneAudio = (params['prune_unreferenced_audio'] as bool?) ?? false;
    final pruneImages = (params['prune_unreferenced_images'] as bool?) ?? false;
    final pruneTexts = (params['prune_unreferenced_texts'] as bool?) ?? false;
    Set<String>? filterHashes;
    if (params.containsKey('file_hashes')) {
      final rawHashes = params['file_hashes'];
      if (rawHashes is! List) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Parameter 'file_hashes' must be an array of strings",
        );
      }
      filterHashes = <String>{};
      for (final item in rawHashes) {
        if (item is! String || item.isEmpty || hasControlChars(item)) {
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            "Every item in 'file_hashes' must be a non-empty valid string",
          );
        }
        filterHashes.add(item);
      }
    }

    final dryRun = (params['dry_run'] as bool?) ?? false;
    final filterLower = filterHashes?.map((h) => h.toLowerCase()).toSet();
    void expandAudioParents(Map<String, String> parents, Set<String> keptSet) {
      var expanded = true;
      while (expanded) {
        expanded = false;
        for (final pcm in keptSet.toList()) {
          final parent = parents[pcm] ?? '';
          if (parent.isNotEmpty &&
              parents.containsKey(parent) &&
              keptSet.add(parent)) {
            expanded = true;
          }
        }
      }
    }

    final parentByAudio = <String, String>{};
    final uncondKeptAudio = <String>{};
    if (pruneAudio) {
      for (final a in audios) {
        final pcm = a['pcm_hash'] as String;
        parentByAudio[pcm] = ((a['parent_hash'] as String?) ?? '');
      }
      for (final t in tracks) {
        final pcm = t['pcm_hash'] as String?;
        if (pcm != null && pcm.isNotEmpty) {
          uncondKeptAudio.add(pcm);
        }
      }
      expandAudioParents(parentByAudio, uncondKeptAudio);
    }

    final linkedImages = pruneImages
        ? entityImages
              .map((e) => e['image_hash'] as String?)
              .whereType<String>()
              .toSet()
        : null;
    final linkedTexts = pruneTexts
        ? entityTexts
              .map((e) => e['text_hash'] ?? '')
              .where((h) => h.isNotEmpty)
              .toSet()
        : null;

    final assetHashes = filterHashes == null
        ? null
        : assets.map((a) => a['file_hash'] as String).toSet();
    final pinnedAssets = filterHashes == null ? null : <String>{};
    if (pinnedAssets != null) {
      for (final link in audioAssets) {
        final pcm = link['pcm_hash'];
        final fh = link['file_hash'];
        if (fh == null || fh.isEmpty) continue;
        if (!pruneAudio || (pcm != null && uncondKeptAudio.contains(pcm))) {
          pinnedAssets.add(fh);
        }
      }
      for (final img in images) {
        final ih = img['image_hash'] as String;
        final fh = img['file_hash'] as String?;
        if (fh == null || fh.isEmpty) continue;
        if (!pruneImages || linkedImages!.contains(ih)) {
          pinnedAssets.add(fh);
        }
      }
      for (final txt in texts) {
        final th = txt['text_hash'] as String;
        final fh = txt['file_hash'] as String?;
        if (fh == null || fh.isEmpty) continue;
        if (!pruneTexts || linkedTexts!.contains(th)) {
          pinnedAssets.add(fh);
        }
      }
    }

    bool matchesFilter(String hash) =>
        filterHashes == null ||
        filterHashes.contains(hash) ||
        filterLower!.contains(hash.toLowerCase());
    bool requiresUnselectedBlob(String? hash) =>
        filterHashes != null &&
        hash != null &&
        hash.isNotEmpty &&
        assetHashes!.contains(hash) &&
        !pinnedAssets!.contains(hash) &&
        !matchesFilter(hash);

    final candidateAudioSet = <String>{};
    if (pruneAudio) {
      final kept = Set<String>.from(uncondKeptAudio);
      if (filterHashes != null) {
        for (final pcm in parentByAudio.keys) {
          if (kept.contains(pcm)) continue;
          final linked = audioAssets
              .where((l) => l['pcm_hash'] == pcm)
              .map((l) => l['file_hash']!)
              .toList();
          if (linked.any(requiresUnselectedBlob)) {
            kept.add(pcm);
          }
        }
        expandAudioParents(parentByAudio, kept);
      }
      for (final pcm in parentByAudio.keys) {
        if (!kept.contains(pcm)) {
          candidateAudioSet.add(pcm);
        }
      }
    }

    final candidateImageSet = <String>{};
    if (pruneImages) {
      for (final img in images) {
        final ih = img['image_hash'] as String;
        final fh = img['file_hash'] as String?;
        if (!linkedImages!.contains(ih) && !requiresUnselectedBlob(fh)) {
          candidateImageSet.add(ih);
        }
      }
    }

    final candidateTextSet = <String>{};
    if (pruneTexts) {
      for (final txt in texts) {
        final th = txt['text_hash'] as String;
        final fh = txt['file_hash'] as String?;
        if (!linkedTexts!.contains(th) && !requiresUnselectedBlob(fh)) {
          candidateTextSet.add(th);
        }
      }
    }

    final prunedAudioHashes = candidateAudioSet.toList()..sort();
    final prunedImageHashes = candidateImageSet.toList()..sort();
    final prunedTextHashes = candidateTextSet.toList()..sort();

    final survivingReferenced = <String>{
      for (final link in audioAssets)
        if (!candidateAudioSet.contains(link['pcm_hash'])) link['file_hash']!,
      for (final img in images)
        if (!candidateImageSet.contains(img['image_hash']) &&
            img['file_hash'] is String)
          img['file_hash'] as String,
      for (final txt in texts)
        if (!candidateTextSet.contains(txt['text_hash']) &&
            txt['file_hash'] is String)
          txt['file_hash'] as String,
    };

    final allOrphans = <Map<String, dynamic>>[];
    if (candidateAudioSet.isEmpty &&
        candidateImageSet.isEmpty &&
        candidateTextSet.isEmpty) {
      allOrphans.addAll(_collectCurrentOrphans());
    } else {
      for (final asset in assets) {
        final hash = asset['file_hash'] as String;
        if (survivingReferenced.contains(hash)) continue;
        final mime =
            (asset['mime_type'] as String?) ?? 'application/octet-stream';
        final assetType = (asset['asset_type'] as String?) ?? 'other';
        final sdList = sourceData
            .where((s) => s['file_hash'] == hash)
            .map(
              (s) => {
                'id': s['id'],
                'source_type': s['source_type'],
                'original_path': s['original_path'],
                'created_at': s['created_at'],
                'note': s['note'],
              },
            )
            .toList();
        final inspection = orphanInspections[hash] != null
            ? cloneMap(orphanInspections[hash]!)
            : _defaultInspectionFor(assetType, mime);
        allOrphans.add({
          'file_hash': hash,
          'source': 'db_orphan',
          'path': MockLyraSeed.buildCasObjectPath(hash, mime),
          'file_exists': true,
          'file_size': (asset['file_size'] as int?) ?? 0,
          'mime_type': mime,
          'asset_type': assetType,
          'created_at': asset['created_at'],
          'source_data': sdList,
          'inspection': inspection,
        });
      }
      for (final o in _collectCurrentOrphans()) {
        if (o['source'] != 'db_orphan') {
          allOrphans.add(o);
        }
      }
    }
    final matched = filterHashes == null
        ? allOrphans
        : allOrphans
              .where((o) => matchesFilter(o['file_hash'] as String))
              .toList();

    if (dryRun) {
      int dryRunBytes = 0;
      for (final o in matched) {
        dryRunBytes += (o['file_size'] as int?) ?? 0;
      }
      return MockLyraStateBase.ok({
        'dry_run': true,
        'deleted_count': matched.length,
        'freed_bytes': dryRunBytes,
        'pruned_audio_count': prunedAudioHashes.length,
        'pruned_image_count': prunedImageHashes.length,
        'pruned_text_count': prunedTextHashes.length,
        'pruned_audio_hashes': prunedAudioHashes,
        'pruned_image_hashes': prunedImageHashes,
        'pruned_text_hashes': prunedTextHashes,
        'orphans': matched,
        'failed_files': <Map<String, dynamic>>[],
      });
    }

    if (candidateTextSet.isNotEmpty) {
      texts.removeWhere((t) => candidateTextSet.contains(t['text_hash']));
    }
    if (candidateImageSet.isNotEmpty) {
      images.removeWhere((i) => candidateImageSet.contains(i['image_hash']));
    }
    if (candidateAudioSet.isNotEmpty) {
      audios.removeWhere((a) => candidateAudioSet.contains(a['pcm_hash']));
      audioAssets.removeWhere((l) => candidateAudioSet.contains(l['pcm_hash']));
    }

    final deleted = <Map<String, dynamic>>[];
    final failedFiles = <Map<String, dynamic>>[];
    int freedBytes = 0;
    for (final o in matched) {
      final hash = o['file_hash'] as String;
      final failure = orphanPruneFailures[hash.toLowerCase()];
      if (failure != null) {
        failedFiles.add({
          'file_hash': hash,
          'source': o['source']?.toString() ?? 'db_orphan',
          'path': failure['path'] ?? o['path']?.toString() ?? '',
          'stage': failure['stage'] ?? 'remove',
          'reason': failure['reason'] ?? 'Failed to remove file',
        });
      } else {
        deleted.add(o);
        freedBytes += (o['file_size'] as int?) ?? 0;
      }
    }

    final dbHashesToDelete = deleted
        .where((o) => o['source'] == 'db_orphan')
        .map((o) => o['file_hash'] as String)
        .toSet();
    final diskHashesToDelete = deleted
        .where((o) => o['source'] == 'disk_untracked')
        .map((o) => o['file_hash'] as String)
        .toSet();

    assets.removeWhere((a) => dbHashesToDelete.contains(a['file_hash']));
    sourceData.removeWhere((s) => dbHashesToDelete.contains(s['file_hash']));
    for (final h in dbHashesToDelete) {
      orphanInspections.remove(h);
    }
    diskUntracked.removeWhere(
      (u) => diskHashesToDelete.contains(u['file_hash']),
    );

    return MockLyraStateBase.ok({
      'dry_run': false,
      'deleted_count': deleted.length,
      'freed_bytes': freedBytes,
      'pruned_audio_count': prunedAudioHashes.length,
      'pruned_image_count': prunedImageHashes.length,
      'pruned_text_count': prunedTextHashes.length,
      'pruned_audio_hashes': prunedAudioHashes,
      'pruned_image_hashes': prunedImageHashes,
      'pruned_text_hashes': prunedTextHashes,
      'orphans': deleted,
      'failed_files': failedFiles,
    });
  }

  Map<String, dynamic> clearCasWaveforms() {
    final clearedFiles = waveformCacheFiles;
    final freedBytes = waveformCacheBytes;
    waveformCacheFiles = 0;
    waveformCacheBytes = 0;
    return MockLyraStateBase.ok({
      'cleared_files': clearedFiles,
      'freed_bytes': freedBytes,
    });
  }

  // ---------------------------------------------------------------------------
  // Domain: Database Maintenance & 21-Table Explorer (`db.*`)
  // Exact 1:1 column alignment with `core/src/services/database_context.cpp`
  // ---------------------------------------------------------------------------

  ({List<String> columns, List<Map<String, dynamic>> rows}) _projectTable(
    String tableName,
  ) {
    switch (tableName) {
      case 'Entity':
        final rows = <Map<String, dynamic>>[
          ...tracks.map(
            (t) => {
              'id': t['id'],
              'entity_type': 'track',
              'created_at': '2026-01-15T10:30:00.000Z',
              'updated_at': '2026-01-15T10:30:00.000Z',
            },
          ),
          ...artists.map(
            (a) => {
              'id': a['id'],
              'entity_type': 'artist',
              'created_at': a['created_at'],
              'updated_at': a['updated_at'] ?? a['created_at'],
            },
          ),
          ...albums.map(
            (a) => {
              'id': a['id'],
              'entity_type': 'album',
              'created_at': a['created_at'],
              'updated_at': a['created_at'],
            },
          ),
          ...works.map(
            (w) => {
              'id': w['id'],
              'entity_type': 'work',
              'created_at': '2026-01-01T00:00:00.000Z',
              'updated_at': '2026-01-01T00:00:00.000Z',
            },
          ),
          ...playlists.map(
            (p) => {
              'id': p['id'],
              'entity_type': 'playlist',
              'created_at': p['created_at'],
              'updated_at': p['updated_at'] ?? p['created_at'],
            },
          ),
          ...tags.map(
            (t) => {
              'id': t['id'],
              'entity_type': 'tag',
              'created_at': t['created_at'],
              'updated_at': t['created_at'],
            },
          ),
        ];
        return (
          columns: ['id', 'entity_type', 'created_at', 'updated_at'],
          rows: rows,
        );
      case 'Track':
        return (
          columns: [
            'id',
            'work_id',
            'pcm_hash',
            'title',
            'recording_year',
            'recording_month',
            'recording_day',
            'recording_location',
            'duration',
            'isrc',
            'musicbrainz_id',
            'ytm_id',
            'spotify_id',
          ],
          rows: tracks
              .map(
                (t) => {
                  'id': t['id'],
                  'work_id': t['work_id'],
                  'pcm_hash': t['pcm_hash'],
                  'title': t['title'],
                  'recording_year': t['recording_year'],
                  'recording_month': t['recording_month'],
                  'recording_day': t['recording_day'],
                  'recording_location': t['recording_location'],
                  'duration': t['duration'],
                  'isrc': t['isrc'],
                  'musicbrainz_id': t['musicbrainz_id'],
                  'ytm_id': t['ytm_id'],
                  'spotify_id': t['spotify_id'],
                },
              )
              .toList(),
        );
      case 'Artist':
        return (
          columns: ['id', 'name', 'musicbrainz_id', 'spotify_id', 'ytm_id'],
          rows: artists
              .map(
                (a) => {
                  'id': a['id'],
                  'name': a['name'],
                  'musicbrainz_id': a['musicbrainz_id'],
                  'spotify_id': a['spotify_id'],
                  'ytm_id': a['ytm_id'],
                },
              )
              .toList(),
        );
      case 'Artist_Alias':
        return (
          columns: [
            'id',
            'artist_id',
            'alias_name',
            'alias_normalized',
            'source',
            'created_at',
          ],
          rows: artistAliases
              .map(
                (a) => {
                  'id': a['id'],
                  'artist_id': a['artist_id'],
                  'alias_name': a['alias_name'],
                  'alias_normalized': a['alias_normalized'],
                  'source': a['source'],
                  'created_at': a['created_at'],
                },
              )
              .toList(),
        );
      case 'Album':
        return (
          columns: [
            'id',
            'title',
            'release_year',
            'release_month',
            'release_day',
          ],
          rows: albums
              .map(
                (a) => {
                  'id': a['id'],
                  'title': a['title'],
                  'release_year': a['release_year'],
                  'release_month': a['release_month'],
                  'release_day': a['release_day'],
                },
              )
              .toList(),
        );
      case 'Work':
        return (
          columns: [
            'id',
            'title',
            'composition_start_year',
            'composition_end_year',
            'composition_date_text',
            'iswc',
            'musicbrainz_id',
          ],
          rows: works
              .map(
                (w) => {
                  'id': w['id'],
                  'title': w['title'],
                  'composition_start_year': w['composition_start_year'],
                  'composition_end_year': w['composition_end_year'],
                  'composition_date_text': w['composition_date_text'],
                  'iswc': w['iswc'],
                  'musicbrainz_id': w['musicbrainz_id'],
                },
              )
              .toList(),
        );
      case 'Playlist':
        return (
          columns: ['id', 'title', 'description'],
          rows: playlists
              .map(
                (p) => {
                  'id': p['id'],
                  'title': p['title'],
                  'description': p['description'],
                },
              )
              .toList(),
        );
      case 'Tag':
        return (
          columns: ['id', 'name', 'category', 'created_at'],
          rows: tags.map(cloneMap).toList(),
        );
      case 'Asset':
        return (
          columns: [
            'file_hash',
            'mime_type',
            'asset_type',
            'file_size',
            'created_at',
          ],
          rows: assets
              .map(
                (a) => {
                  'file_hash': a['file_hash'],
                  'mime_type': a['mime_type'],
                  'asset_type': a['asset_type'],
                  'file_size': a['file_size'],
                  'created_at': a['created_at'],
                },
              )
              .toList(),
        );
      case 'Audio':
        return (
          columns: [
            'pcm_hash',
            'parent_hash',
            'quality_score',
            'bit_depth',
            'sample_rate',
            'channels',
            'duration',
            'integrated_loudness',
            'true_peak',
          ],
          rows: audios.map(cloneMap).toList(),
        );
      case 'Image':
        return (
          columns: [
            'image_hash',
            'file_hash',
            'width',
            'height',
            'dominant_color',
          ],
          rows: images
              .map(
                (i) => {
                  'image_hash': i['image_hash'],
                  'file_hash': i['file_hash'],
                  'width': i['width'],
                  'height': i['height'],
                  'dominant_color': i['dominant_color'],
                },
              )
              .toList(),
        );
      case 'Text':
        return (
          columns: ['text_hash', 'file_hash', 'language', 'encoding', 'format'],
          rows: texts.map(cloneMap).toList(),
        );
      case 'Source_Data':
        return (
          columns: [
            'id',
            'file_hash',
            'source_type',
            'original_path',
            'created_at',
            'note',
          ],
          rows: sourceData.map(cloneMap).toList(),
        );
      case 'System_Config':
        // Core only persists writable settings (never storage.* or detected_cpu_cores).
        final cfgJson = _buildConfigJson();
        final rows = <Map<String, dynamic>>[];
        for (final sectionName in ['database', 'audio', 'ingestion']) {
          final section = cfgJson[sectionName] as Map<String, dynamic>;
          for (final kv in section.entries) {
            if (sectionName == 'ingestion' && kv.key == 'detected_cpu_cores') {
              continue;
            }
            rows.add({
              'key': '$sectionName.${kv.key}',
              'value': kv.value?.toString() ?? '',
              'updated_at': configUpdatedAt,
            });
          }
        }
        return (columns: ['key', 'value', 'updated_at'], rows: rows);
      case 'Audio_Asset':
        return (
          columns: ['pcm_hash', 'file_hash'],
          rows: audioAssets.map((l) => Map<String, dynamic>.from(l)).toList(),
        );
      case 'Track_Artist':
        return (
          columns: ['track_id', 'artist_id', 'role', 'position'],
          rows: trackArtists.map(cloneMap).toList(),
        );
      case 'Track_Album':
        return (
          columns: ['track_id', 'album_id', 'position', 'disc_number'],
          rows: trackAlbums
              .map(
                (l) => {
                  'track_id': l['track_id'],
                  'album_id': l['album_id'],
                  'position': l['position'],
                  'disc_number': l['disc_number'],
                },
              )
              .toList(),
        );
      case 'Playlist_Track':
        final rows = <Map<String, dynamic>>[];
        for (final entry in playlistTracks.entries) {
          for (int i = 0; i < entry.value.length; i++) {
            rows.add({
              'playlist_id': entry.key,
              'track_id': entry.value[i],
              'position': i,
            });
          }
        }
        return (columns: ['playlist_id', 'track_id', 'position'], rows: rows);
      case 'Entity_Images':
        return (
          columns: ['entity_id', 'image_hash', 'role'],
          rows: entityImages.map(cloneMap).toList(),
        );
      case 'Entity_Tag':
        return (
          columns: ['entity_id', 'tag_id'],
          rows: entityTags.map((l) => Map<String, dynamic>.from(l)).toList(),
        );
      case 'Entity_Text':
        return (
          columns: ['entity_id', 'text_hash', 'role'],
          rows: entityTexts
              .map(
                (l) => {
                  'entity_id': l['entity_id'],
                  'text_hash': l['text_hash'],
                  'role': l['role'],
                },
              )
              .toList(),
        );
      default:
        return (columns: const [], rows: const []);
    }
  }

  Map<String, dynamic> getDbStats() {
    final tableStats = MockLyraSeed.allowedTables.map((spec) {
      final name = spec['table_name'] as String;
      final projected = _projectTable(name);
      return {
        'table_name': name,
        'record_count': projected.rows.length,
        'role': spec['role'],
        'is_junction': spec['is_junction'],
        'details': null,
      };
    }).toList();

    final pageCount = (databaseSizeBytes / pageSizeBytes).ceil();
    return MockLyraStateBase.ok({
      'database_path': MockLyraSeed.mockDatabasePath,
      'database_size_bytes': databaseSizeBytes,
      'wal_size_bytes': walSizeBytes,
      'wal_uncommitted_pages': walUncommittedPages,
      'reclaimable_size_bytes': reclaimableSizeBytes,
      'integrity_status': integrityStatus,
      'page_size_bytes': pageSizeBytes,
      'page_count': pageCount,
      'schema_version': schemaVersion,
      'sqlite_version': sqliteVersion,
      'journal_mode': journalMode,
      'table_stats': tableStats,
    });
  }

  Map<String, dynamic> browseDbTable(Map<String, dynamic> params) {
    final table = params['table'];
    if (table == null) {
      return MockLyraStateBase.err(
        400,
        'MissingParameter',
        "Missing required parameter 'table'",
      );
    }
    if (table is! String || table.isEmpty || hasControlChars(table)) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Invalid 'table' parameter",
      );
    }
    final allowed = MockLyraSeed.allowedTables.any(
      (spec) => spec['table_name'] == table,
    );
    if (!allowed) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Table '$table' is not in the allowed schema whitelist",
      );
    }

    final pageErr = validatePagination(
      params,
      defaultLimit: 50,
      maxLimit: MockLyraStateBase.maxBrowseLimit,
    );
    if (pageErr != null) return pageErr;
    final p = extractPagination(params, defaultLimit: 50);

    final projected = _projectTable(table);
    final tableTotal = projected.rows.length;
    var filtered = projected.rows;
    if (p.search != null) {
      final q = p.search!.toLowerCase();
      filtered = projected.rows.where((row) {
        return row.values.any(
          (v) => v != null && v.toString().toLowerCase().contains(q),
        );
      }).toList();
    }

    final total = filtered.length;
    final start = p.offset.clamp(0, total);
    final end = math.min(start + p.limit, total);
    final pageRows = start < end
        ? filtered.sublist(start, end).map(cloneMap).toList()
        : <Map<String, dynamic>>[];

    return MockLyraStateBase.ok({
      'table': table,
      'columns': projected.columns,
      'rows': pageRows,
      'total': total,
      'table_total': tableTotal,
      'offset': p.offset,
      'limit': p.limit,
    });
  }

  Map<String, dynamic> checkpointDb() {
    final frames = walUncommittedPages;
    walUncommittedPages = 0;
    walSizeBytes = 0;
    return MockLyraStateBase.ok({
      'busy': false,
      'log_frames': frames,
      'checkpointed_frames': frames,
      'remaining_frames': 0,
      'wal_size_bytes': walSizeBytes,
    });
  }

  Map<String, dynamic> vacuumDb() {
    final before = databaseSizeBytes + walSizeBytes;
    final reclaimed = math.min(reclaimableSizeBytes, databaseSizeBytes);
    databaseSizeBytes = math.max(pageSizeBytes, databaseSizeBytes - reclaimed);
    reclaimableSizeBytes = 0;
    walSizeBytes = 0;
    walUncommittedPages = 0;
    final after = databaseSizeBytes;
    return MockLyraStateBase.ok({
      'size_before_bytes': before,
      'size_after_bytes': after,
      'reclaimed_bytes': math.max(0, before - after),
      'checkpoint_busy': false,
    });
  }

  Map<String, dynamic> integrityCheckDb() {
    integrityStatus = 'OK';
    return MockLyraStateBase.ok({
      'ok': true,
      'status': 'OK',
      'errors': <String>[],
    });
  }

  // ---------------------------------------------------------------------------
  // Domain: Audio Resolution, Comparison, Devices, & System Config
  // ---------------------------------------------------------------------------

  ({MockResolvedAudioTarget? target, Map<String, dynamic>? error})
  resolveAudioTargetChecked(Map<String, dynamic> params) {
    const targetKeys = [
      'file_path',
      'file_hash',
      'asset_id',
      'track_id',
      'id',
      'pcm_hash',
      'audio_id',
    ];
    for (final key in targetKeys) {
      final check = optString(params, key);
      if (check.error != null) {
        return (target: null, error: check.error);
      }
      // Match Core `reject_empty_string_keys` (`router.cpp:1658-1666`).
      if (check.value != null && check.value!.trim().isEmpty) {
        return (
          target: null,
          error: MockLyraStateBase.err(
            400,
            'MissingParameter',
            "Parameter '$key' must not be empty",
          ),
        );
      }
    }

    final pinOpt = optBool(params, 'pin_version');
    if (pinOpt.error != null) {
      return (target: null, error: pinOpt.error);
    }
    final prefFmtOpt = optString(params, 'preferred_format');
    if (prefFmtOpt.error != null) {
      return (target: null, error: prefFmtOpt.error);
    }
    final fmtOpt = optString(params, 'format');
    if (fmtOpt.error != null) {
      return (target: null, error: fmtOpt.error);
    }
    final pinVersion = pinOpt.value == true;
    final preferredFormat = (prefFmtOpt.value ?? fmtOpt.value)?.trim();

    final filePath = (params['file_path'] as String?)?.trim();
    final fileHash = ((params['file_hash'] ?? params['asset_id']) as String?)
        ?.trim();
    final trackId = ((params['track_id'] ?? params['id']) as String?)?.trim();
    final pcmHash = ((params['pcm_hash'] ?? params['audio_id']) as String?)
        ?.trim();

    if ((filePath == null || filePath.isEmpty) &&
        (fileHash == null || fileHash.isEmpty) &&
        (trackId == null || trackId.isEmpty) &&
        (pcmHash == null || pcmHash.isEmpty)) {
      return (
        target: null,
        error: MockLyraStateBase.err(
          400,
          'MissingParameter',
          "Provide one of 'file_path', 'file_hash', 'track_id', or 'pcm_hash'",
        ),
      );
    }

    // Core precedence (`router.cpp:1676-1688`):
    // file_path -> file_hash/asset_id -> track_id/id -> pcm_hash/audio_id
    if (filePath != null && filePath.isNotEmpty) {
      for (final link in audioAssets) {
        if (filePath.contains(link['file_hash']!)) {
          final audio = findAudio(link['pcm_hash']!);
          if (audio != null) {
            return (
              target: MockResolvedAudioTarget(
                filePath: filePath,
                durationSeconds: ((audio['duration'] as num?) ?? 180.0)
                    .toDouble(),
                pcmHash: audio['pcm_hash'] as String,
              ),
              error: null,
            );
          }
        }
      }
      return (
        target: MockResolvedAudioTarget(
          filePath: filePath,
          durationSeconds: 180.0,
        ),
        error: null,
      );
    }

    if (fileHash != null && fileHash.isNotEmpty) {
      final asset = findAsset(fileHash);
      if (asset == null) {
        return (
          target: null,
          error: MockLyraStateBase.err(
            404,
            'AssetNotFound',
            'Asset not found: $fileHash',
          ),
        );
      }
      final link = audioAssets
          .where((l) => l['file_hash'] == fileHash)
          .firstOrNull;
      final audio = link != null ? findAudio(link['pcm_hash']!) : null;
      final mime = (asset['mime_type'] as String?) ?? 'audio/flac';
      return (
        target: MockResolvedAudioTarget(
          filePath: MockLyraSeed.buildCasObjectPath(fileHash, mime),
          durationSeconds: ((audio?['duration'] as num?) ?? 180.0).toDouble(),
          pcmHash: audio?['pcm_hash'] as String?,
        ),
        error: null,
      );
    }

    if (trackId != null && trackId.isNotEmpty) {
      final track = findById(tracks, trackId);
      if (track == null) {
        return (
          target: null,
          error: MockLyraStateBase.err(
            404,
            'TrackNotFound',
            'Track not found: $trackId',
          ),
        );
      }
      final trackPcm = (track['pcm_hash'] as String?) ?? '';
      if (findAudio(trackPcm) == null) {
        return (
          target: null,
          error: MockLyraStateBase.err(
            404,
            'AudioNotFound',
            'Audio not found: $trackPcm',
          ),
        );
      }
      final selectedPcm =
          selectTrackPlaybackPcm(
            trackPcm,
            pinVersion: pinVersion,
            preferredFormat: preferredFormat,
          ) ??
          trackPcm;
      final resolved = _resolveTargetByPcmHash(
        selectedPcm,
        fallbackDurationSec:
            ((track['duration'] as num?)?.toDouble() ?? 180000.0) / 1000.0,
      );
      if (resolved == null) {
        return (
          target: null,
          error: MockLyraStateBase.err(
            404,
            'AudioNotFound',
            'Audio not found: $selectedPcm',
          ),
        );
      }
      return (target: resolved, error: null);
    }

    final resolved = _resolveTargetByPcmHash(pcmHash!);
    if (resolved == null) {
      return (
        target: null,
        error: MockLyraStateBase.err(
          404,
          'AudioNotFound',
          'Audio not found: $pcmHash',
        ),
      );
    }
    return (target: resolved, error: null);
  }

  static ({String format, bool isLossless, int rank}) _mockContainerInfo(
    String mime,
  ) {
    final lower = mime.toLowerCase();
    if (lower.contains('wav') || lower.contains('wave')) {
      return (format: 'wav', isLossless: true, rank: 60);
    }
    if (lower.contains('aiff') || lower.contains('aif')) {
      return (format: 'aiff', isLossless: true, rank: 50);
    }
    if (lower.contains('flac')) {
      return (format: 'flac', isLossless: true, rank: 40);
    }
    if (lower.contains('alac')) {
      return (format: 'alac', isLossless: true, rank: 35);
    }
    if (lower.contains('dff') || lower.contains('dsdiff')) {
      return (format: 'dff', isLossless: true, rank: 30);
    }
    if (lower.contains('dsf')) {
      return (format: 'dsf', isLossless: true, rank: 30);
    }
    if (lower.contains('dsd')) {
      return (format: 'dsd', isLossless: true, rank: 30);
    }
    if (lower.contains('opus')) {
      return (format: 'opus', isLossless: false, rank: 20);
    }
    if (lower.contains('aac') ||
        lower.contains('m4a') ||
        lower.contains('mp4')) {
      return (format: 'm4a', isLossless: false, rank: 15);
    }
    if (lower.contains('ogg') || lower.contains('vorbis')) {
      return (format: 'ogg', isLossless: false, rank: 12);
    }
    if (lower.contains('mpeg') || lower.contains('mp3')) {
      return (format: 'mp3', isLossless: false, rank: 10);
    }
    return (format: '', isLossless: false, rank: 0);
  }

  Map<String, dynamic>? _selectPreferredAssetMap(
    List<Map<String, dynamic>> assets,
  ) {
    if (assets.isEmpty) return null;
    final sorted = List<Map<String, dynamic>>.from(assets)
      ..sort((a, b) {
        final aInfo = _mockContainerInfo((a['mime_type'] as String?) ?? '');
        final bInfo = _mockContainerInfo((b['mime_type'] as String?) ?? '');
        final rankCmp = bInfo.rank.compareTo(aInfo.rank);
        if (rankCmp != 0) return rankCmp;
        final aSize = (a['file_size'] as num?)?.toInt() ?? 0;
        final bSize = (b['file_size'] as num?)?.toInt() ?? 0;
        final sizeCmp = bSize.compareTo(aSize);
        if (sizeCmp != 0) return sizeCmp;
        return ((a['file_hash'] as String?) ?? '').compareTo(
          (b['file_hash'] as String?) ?? '',
        );
      });
    return sorted.first;
  }

  /// Mirrors Core `PlaybackService::resolve_track`: returns exact [trackPcm]
  /// only when [pinVersion] is `true`; otherwise arbitrates the audio family
  /// using AudioScorer precedence (`score DESC -> isLossless DESC -> fileSize DESC -> pcmHash ASC`).
  @override
  String? selectTrackPlaybackPcm(
    String trackPcm, {
    required bool pinVersion,
    String? preferredFormat,
    bool requireAsset = false,
  }) {
    final anchor = findAudio(trackPcm);
    if (anchor == null) return null;
    if (pinVersion) {
      if (requireAsset && assetsForAudio(trackPcm).isEmpty) return null;
      return trackPcm;
    }

    var parentHash = (anchor['parent_hash'] as String?) ?? '';
    if (parentHash.isNotEmpty &&
        parentHash != trackPcm &&
        findAudio(parentHash) == null) {
      parentHash = '';
    }
    final masterHash = (parentHash.isEmpty || parentHash == trackPcm)
        ? trackPcm
        : parentHash;
    final master = findAudio(masterHash);
    final family = <Map<String, dynamic>>[
      ?master,
      ...audios.where(
        (a) => a['pcm_hash'] != masterHash && a['parent_hash'] == masterHash,
      ),
    ];
    if (family.isEmpty) return trackPcm;

    final playable = family
        .where(
          (a) => assetsForAudio((a['pcm_hash'] as String?) ?? '').isNotEmpty,
        )
        .toList();
    if (playable.isEmpty) {
      return requireAsset ? null : trackPcm;
    }

    final prefNorm = (preferredFormat ?? '').trim().toLowerCase();
    final ranked =
        playable.map((audio) {
          final pcm = (audio['pcm_hash'] as String?) ?? '';
          final bestAsset = _selectPreferredAssetMap(assetsForAudio(pcm));
          final info = _mockContainerInfo(
            (bestAsset?['mime_type'] as String?) ?? '',
          );
          var score = (audio['quality_score'] as num?)?.toInt() ?? 0;
          if (info.isLossless) score += 500;
          if (prefNorm.isNotEmpty && info.format == prefNorm) score += 1000;
          return (
            pcm: pcm,
            score: score,
            isLossless: info.isLossless ? 1 : 0,
            fileSize: (bestAsset?['file_size'] as num?)?.toInt() ?? 0,
          );
        }).toList()..sort((a, b) {
          final sCmp = b.score.compareTo(a.score);
          if (sCmp != 0) return sCmp;
          final lCmp = b.isLossless.compareTo(a.isLossless);
          if (lCmp != 0) return lCmp;
          final fCmp = b.fileSize.compareTo(a.fileSize);
          if (fCmp != 0) return fCmp;
          return a.pcm.compareTo(b.pcm);
        });
    return ranked.first.pcm;
  }

  MockResolvedAudioTarget? _resolveTargetByPcmHash(
    String pcmHash, {
    double fallbackDurationSec = 180.0,
  }) {
    final audio = findAudio(pcmHash);
    if (audio == null) return null;
    final assets = assetsForAudio(pcmHash);
    final fileHash = assets.isNotEmpty
        ? assets.first['file_hash'] as String
        : pcmHash;
    final mime = assets.isNotEmpty
        ? ((assets.first['mime_type'] as String?) ?? 'audio/flac')
        : 'audio/flac';
    return MockResolvedAudioTarget(
      filePath: MockLyraSeed.buildCasObjectPath(fileHash, mime),
      durationSeconds:
          ((audio['duration'] as num?)?.toDouble() ?? fallbackDurationSec),
      pcmHash: pcmHash,
    );
  }

  /// Resolves waveform target matching Core `router.cpp:1894-1920` (`track_id`
  /// checked first, rejecting empty target strings fail-fast, and verifying
  /// entity existence in `tracks` and `audios`).
  ({String? pcmHash, Map<String, dynamic>? error}) resolveWaveformPcmHash(
    Map<String, dynamic> params,
  ) {
    final trackOpt = optString(params, 'track_id');
    if (trackOpt.error != null) return (pcmHash: null, error: trackOpt.error);
    final pcmOpt = optString(params, 'pcm_hash');
    if (pcmOpt.error != null) return (pcmHash: null, error: pcmOpt.error);

    if (trackOpt.value != null && trackOpt.value!.trim().isEmpty) {
      return (
        pcmHash: null,
        error: MockLyraStateBase.err(
          400,
          'MissingParameter',
          "Parameter 'track_id' must not be empty",
        ),
      );
    }
    if (pcmOpt.value != null && pcmOpt.value!.trim().isEmpty) {
      return (
        pcmHash: null,
        error: MockLyraStateBase.err(
          400,
          'MissingParameter',
          "Parameter 'pcm_hash' must not be empty",
        ),
      );
    }

    final trackId = trackOpt.value?.trim();
    final pcmHash = pcmOpt.value?.trim();
    if (trackId == null && pcmHash == null) {
      return (
        pcmHash: null,
        error: MockLyraStateBase.err(
          400,
          'MissingParameter',
          "Provide either 'track_id' or 'pcm_hash'",
        ),
      );
    }

    if (trackId != null) {
      final track = findById(tracks, trackId);
      if (track == null) {
        return (
          pcmHash: null,
          error: MockLyraStateBase.err(
            404,
            'TrackNotFound',
            'Track not found: $trackId',
          ),
        );
      }
      final trackPcm = (track['pcm_hash'] as String?) ?? '';
      if (findAudio(trackPcm) == null) {
        return (
          pcmHash: null,
          error: MockLyraStateBase.err(
            404,
            'AudioNotFound',
            'Audio not found: $trackPcm',
          ),
        );
      }
      return (pcmHash: trackPcm, error: null);
    }

    if (findAudio(pcmHash!) == null) {
      return (
        pcmHash: null,
        error: MockLyraStateBase.err(
          404,
          'AudioNotFound',
          'Audio not found: $pcmHash',
        ),
      );
    }
    return (pcmHash: pcmHash, error: null);
  }

  Map<String, dynamic> compareAudioVersions(Map<String, dynamic> params) {
    final candidates = <Map<String, dynamic>>[];

    final trackOpt = optString(params, 'track_id');
    if (trackOpt.error != null) return trackOpt.error!;
    final trackId = trackOpt.value?.trim();
    final pcmHashes = params['pcm_hashes'];

    if (trackId != null && trackId.isNotEmpty) {
      final versionsRes = getAudioVersions({'track_id': trackId});
      if (versionsRes['code'] != 200) return versionsRes;
      candidates.addAll(
        (versionsRes['data'] as List).cast<Map<String, dynamic>>(),
      );
    } else if (pcmHashes != null) {
      if (pcmHashes is! List || pcmHashes.isEmpty) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Parameter 'pcm_hashes' must be a non-empty array of strings",
        );
      }
      for (final h in pcmHashes) {
        if (h is! String || h.trim().isEmpty) {
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            "All entries in 'pcm_hashes' must be non-empty strings",
          );
        }
        final audio = findAudio(h.trim());
        if (audio == null) {
          return MockLyraStateBase.err(
            404,
            'AudioNotFound',
            'Audio not found: $h',
          );
        }
        candidates.add(hydrateAudio(audio));
      }
    } else {
      return MockLyraStateBase.err(
        400,
        'MissingParameter',
        "Provide either 'track_id' or non-empty 'pcm_hashes'",
      );
    }

    final versions = candidates.map((a) {
      final assets =
          (a['assets'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
      final mime = assets.isNotEmpty
          ? ((assets.first['mime_type'] as String?) ?? 'audio/flac')
          : 'audio/flac';
      final format = MockLyraSeed.formatLabelForMime(mime);
      final isLossless = format == 'FLAC' || format == 'WAV' || format == 'DSD';
      final fileSize = assets.isNotEmpty
          ? (assets.first['file_size'] as int? ?? 0)
          : 0;
      return {
        'pcm_hash': a['pcm_hash'],
        'format': format,
        'quality_score': a['quality_score'],
        'is_lossless': isLossless,
        'file_size': fileSize,
        'is_master': ((a['parent_hash'] as String?) ?? '').isEmpty,
      };
    }).toList();

    versions.sort((a, b) {
      final losslessCmp =
          ((b['is_lossless'] as bool) ? 1 : 0) -
          ((a['is_lossless'] as bool) ? 1 : 0);
      if (losslessCmp != 0) return losslessCmp;
      return ((b['quality_score'] as int?) ?? 0).compareTo(
        (a['quality_score'] as int?) ?? 0,
      );
    });

    return MockLyraStateBase.ok({
      'recommended_master': versions.isNotEmpty
          ? versions.first['pcm_hash']
          : '',
      'versions': versions,
    });
  }

  bool _isKnownAudioDevice(String deviceId) =>
      audioDevices.any((d) => d['id'] == deviceId);

  Map<String, dynamic> listAudioDevices() => MockLyraStateBase.ok({
    'devices': cloneListOfMaps(audioDevices),
    'current_device_id': audioOutputDeviceId,
  });

  Map<String, dynamic> setAudioOutputDevice(Map<String, dynamic> params) {
    if (!params.containsKey('device_id') || params['device_id'] == null) {
      return MockLyraStateBase.err(
        400,
        'MissingParameter',
        "Missing required parameter 'device_id'",
      );
    }
    final raw = params['device_id'];
    if (raw is! String || raw.isEmpty || !_isKnownAudioDevice(raw)) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Unknown audio device '$raw'",
      );
    }
    audioOutputDeviceId = raw;
    engineConfig = engineConfig.copyWith(
      audio: engineConfig.audio.copyWith(outputDeviceId: audioOutputDeviceId),
    );
    configUpdatedAt = DateTime.now().toUtc().toIso8601String();
    return MockLyraStateBase.ok({
      'device_id': audioOutputDeviceId,
      'success': true,
    }, message: 'Output device updated successfully.');
  }

  Map<String, dynamic> _buildConfigJson() {
    final json = engineConfig.toJson();
    final audio = Map<String, dynamic>.from(
      json['audio'] as Map<String, dynamic>,
    );
    audio['volume'] = audioVolume;
    json['audio'] = audio;
    return json;
  }

  Map<String, dynamic> getSystemConfig() =>
      MockLyraStateBase.ok(_buildConfigJson());

  Map<String, dynamic> setSystemConfig(Map<String, dynamic> params) {
    if (params.isEmpty) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        'No settings provided to update',
      );
    }

    const allowedSections = {'storage', 'database', 'audio', 'ingestion'};
    const readOnlyStorageKeys = {
      'storage_root',
      'database_path',
      'cas_objects_dir',
    };
    const allowedDatabaseKeys = {
      'cache_size_kb',
      'mmap_size_bytes',
      'busy_timeout_ms',
      'wal_autocheckpoint',
    };
    const allowedAudioKeys = {
      'output_device_id',
      'volume',
      'buffer_size_frames',
      'exclusive_mode',
      'volume_mode',
      'resampler_quality',
      'dsd_mode',
    };
    const allowedIngestionKeys = {
      'parallel_threads',
      'detected_cpu_cores',
      'mode',
    };

    int settingCount = 0;
    for (final entry in params.entries) {
      final section = entry.key;
      final value = entry.value;
      if (!allowedSections.contains(section)) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Unknown config section '$section'",
        );
      }
      if (value is! Map) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Config section '$section' must be a JSON object",
        );
      }
      if (value.isEmpty) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Config section '$section' must not be empty",
        );
      }
      for (final kv in value.entries) {
        final key = kv.key.toString();
        final v = kv.value;
        settingCount += 1;
        if (v == null) {
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            "Config key '$section.$key' cannot be null",
          );
        }
        if (section == 'storage') {
          if (readOnlyStorageKeys.contains(key)) {
            return MockLyraStateBase.err(
              400,
              'InvalidValue',
              "Config key 'storage.$key' is read-only",
            );
          }
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            "Unknown config key 'storage.$key'",
          );
        }
        if (section == 'database') {
          if (!allowedDatabaseKeys.contains(key)) {
            return MockLyraStateBase.err(
              400,
              'InvalidValue',
              "Unknown config key 'database.$key'",
            );
          }
          if (v is! int) {
            return MockLyraStateBase.err(
              400,
              'InvalidValue',
              "Config key 'database.$key' must be an integer",
            );
          }
          if (key == 'cache_size_kb' && (v < 1024 || v > 4194304)) {
            return MockLyraStateBase.err(
              400,
              'OutOfRange',
              'database.cache_size_kb must be 1024..4194304',
            );
          }
          if (key == 'mmap_size_bytes' && (v < 0 || v > 107374182400)) {
            return MockLyraStateBase.err(
              400,
              'OutOfRange',
              'database.mmap_size_bytes must be 0..107374182400',
            );
          }
          if (key == 'busy_timeout_ms' && v < 1000) {
            return MockLyraStateBase.err(
              400,
              'OutOfRange',
              'database.busy_timeout_ms must be >= 1000',
            );
          }
          if (key == 'wal_autocheckpoint' && v < 10) {
            return MockLyraStateBase.err(
              400,
              'OutOfRange',
              'database.wal_autocheckpoint must be >= 10',
            );
          }
        }
        if (section == 'audio') {
          if (!allowedAudioKeys.contains(key)) {
            return MockLyraStateBase.err(
              400,
              'InvalidValue',
              "Unknown config key 'audio.$key'",
            );
          }
          if (key == 'output_device_id') {
            if (v is! String || v.isEmpty || !_isKnownAudioDevice(v)) {
              return MockLyraStateBase.err(
                400,
                'InvalidValue',
                "Unknown audio.output_device_id '$v'",
              );
            }
          }
          if (key == 'volume') {
            if (v is! num || !v.isFinite) {
              return MockLyraStateBase.err(
                400,
                'InvalidValue',
                'audio.volume must be a finite number',
              );
            }
            if (v < 0.0 || v > 1.0) {
              return MockLyraStateBase.err(
                400,
                'OutOfRange',
                'audio.volume must be 0.0..1.0',
              );
            }
          }
          if (key == 'exclusive_mode' && v is! bool) {
            return MockLyraStateBase.err(
              400,
              'InvalidValue',
              'audio.exclusive_mode must be a boolean',
            );
          }
          if (key == 'volume_mode' &&
              (v is! String || !{'linear', 'log', 'fixed'}.contains(v))) {
            return MockLyraStateBase.err(
              400,
              'InvalidValue',
              "Invalid audio.volume_mode '$v'",
            );
          }
          if (key == 'resampler_quality' &&
              (v is! String ||
                  !{'native', 'sinc_medium', 'soxr_hq'}.contains(v))) {
            return MockLyraStateBase.err(
              400,
              'InvalidValue',
              "Invalid audio.resampler_quality '$v'",
            );
          }
          if (key == 'dsd_mode' &&
              (v is! String || !{'dop', 'pcm_transcode'}.contains(v))) {
            return MockLyraStateBase.err(
              400,
              'InvalidValue',
              "Invalid audio.dsd_mode '$v'",
            );
          }
          if (key == 'buffer_size_frames') {
            if (v is! int) {
              return MockLyraStateBase.err(
                400,
                'InvalidValue',
                'audio.buffer_size_frames must be an integer',
              );
            }
            if (v < 32 || v > 8192) {
              return MockLyraStateBase.err(
                400,
                'OutOfRange',
                'audio.buffer_size_frames must be 32..8192',
              );
            }
          }
        }
        if (section == 'ingestion') {
          if (!allowedIngestionKeys.contains(key)) {
            return MockLyraStateBase.err(
              400,
              'InvalidValue',
              "Unknown config key 'ingestion.$key'",
            );
          }
          if (key == 'detected_cpu_cores') {
            return MockLyraStateBase.err(
              400,
              'InvalidValue',
              "Config key 'ingestion.detected_cpu_cores' is read-only",
            );
          }
          if (key == 'mode' &&
              (v is! String || !{'fast', 'full'}.contains(v))) {
            return MockLyraStateBase.err(
              400,
              'InvalidValue',
              "Invalid ingestion.mode '$v'",
            );
          }
          if (key == 'parallel_threads') {
            if (v is! int) {
              return MockLyraStateBase.err(
                400,
                'InvalidValue',
                'ingestion.parallel_threads must be an integer',
              );
            }
            if (v < 0 || v > 1024) {
              return MockLyraStateBase.err(
                400,
                'OutOfRange',
                'ingestion.parallel_threads must be 0..1024',
              );
            }
          }
        }
      }
    }
    if (settingCount == 0) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        'No settings provided to update',
      );
    }

    final currentJson = _buildConfigJson();
    for (final entry in params.entries) {
      final section = entry.key;
      final patch = entry.value as Map;
      if (currentJson[section] is Map) {
        (currentJson[section] as Map<String, dynamic>).addAll(
          patch.map((k, v) => MapEntry(k.toString(), v)),
        );
      }
    }
    final updatedAudio = currentJson['audio'] as Map<String, dynamic>;
    if (updatedAudio['volume'] is num) {
      audioVolume = (updatedAudio['volume'] as num).toDouble();
    }
    engineConfig = EngineConfig.fromJson(currentJson);
    if (engineConfig.audio.outputDeviceId.isNotEmpty) {
      audioOutputDeviceId = engineConfig.audio.outputDeviceId;
    }
    configUpdatedAt = DateTime.now().toUtc().toIso8601String();

    return MockLyraStateBase.ok({
      ..._buildConfigJson(),
      'success': true,
    }, message: 'Engine configuration updated successfully.');
  }
}
