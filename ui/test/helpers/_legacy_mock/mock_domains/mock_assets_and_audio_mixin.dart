// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../mock_lyra_seed.dart';
import 'mock_lyra_state_base.dart';

/// Mock domain handlers for Assets, Audio streams, and Star Topology.
mixin MockAssetsAndAudioMixin on MockLyraStateBase {
  // ---------------------------------------------------------------------------
  // Domain: Assets & Audio
  // ---------------------------------------------------------------------------

  int _countAssetReferences(String fileHash) {
    int count = 0;
    for (final link in audioAssets) {
      if (link['file_hash'] == fileHash) count++;
    }
    for (final img in images) {
      if (img['file_hash'] == fileHash) count++;
    }
    for (final txt in texts) {
      if (txt['file_hash'] == fileHash) count++;
    }
    return count;
  }

  Map<String, dynamic> _hydrateAsset(Map<String, dynamic> asset) {
    final copy = cloneMap(asset);
    final hash = (copy['file_hash'] as String?) ?? '';
    copy['reference_count'] = _countAssetReferences(hash);
    return copy;
  }

  Map<String, dynamic> listAssets(Map<String, dynamic> params) {
    final errRes = validatePagination(params);
    if (errRes != null) return errRes;
    final p = extractPagination(params);

    var filtered = assets;
    if (p.search != null) {
      final q = p.search!.toLowerCase();
      filtered = assets.where((a) {
        return ((a['file_hash'] as String?) ?? '').toLowerCase().contains(q) ||
            ((a['mime_type'] as String?) ?? '').toLowerCase().contains(q) ||
            ((a['asset_type'] as String?) ?? '').toLowerCase().contains(q);
      }).toList();
    }
    final hydrated = filtered.map(_hydrateAsset).toList();
    return MockLyraStateBase.ok(paginate(hydrated, p.offset, p.limit));
  }

  Map<String, dynamic> getAsset(Map<String, dynamic> params) {
    final hashRes = reqString(params, 'file_hash');
    if (hashRes.error != null) return hashRes.error!;
    final asset = findAsset(hashRes.value!);
    if (asset == null) {
      return MockLyraStateBase.err(
        404,
        'AssetNotFound',
        'Asset not found: ${hashRes.value}',
      );
    }
    return MockLyraStateBase.ok(_hydrateAsset(asset));
  }

  Map<String, dynamic> createAsset(Map<String, dynamic> params) {
    final hashRes = reqString(params, 'file_hash');
    if (hashRes.error != null) return hashRes.error!;
    final mimeOpt = optString(params, 'mime_type');
    if (mimeOpt.error != null) return mimeOpt.error!;
    final typeOpt = optString(params, 'asset_type');
    if (typeOpt.error != null) return typeOpt.error!;
    final createdOpt = optString(params, 'created_at');
    if (createdOpt.error != null) return createdOpt.error!;
    final pcmOpt = optString(params, 'pcm_hash', allowEmpty: false);
    if (pcmOpt.error != null) return pcmOpt.error!;
    final sizeOpt = optInt(params, 'file_size');
    if (sizeOpt.error != null) return sizeOpt.error!;
    final verOpt = optBool(params, 'verified');
    if (verOpt.error != null) return verOpt.error!;

    final trimmed = hashRes.value!;
    var asset = findAsset(trimmed);
    if (asset == null) {
      asset = <String, dynamic>{
        'file_hash': trimmed,
        'mime_type': mimeOpt.value ?? 'application/octet-stream',
        'asset_type': typeOpt.value ?? 'other',
        'file_size': sizeOpt.value ?? 0,
        'created_at':
            createdOpt.value ?? DateTime.now().toUtc().toIso8601String(),
        'verified': verOpt.value ?? true,
      };
      assets.add(asset);
    }

    // Core CreateAsset atomically links Audio_Asset (creating Audio if absent)
    // when pcm_hash is supplied.
    if (pcmOpt.value != null) {
      final pcmHash = pcmOpt.value!.trim();
      if (findAudio(pcmHash) == null) {
        audios.add({
          'pcm_hash': pcmHash,
          'parent_hash': '',
          'quality_score': 0,
          'bit_depth': 16,
          'sample_rate': 44100,
          'channels': 2,
          'duration': 0.0,
          'integrated_loudness': 0.0,
          'true_peak': 0.0,
        });
      }
      if (!audioAssets.any(
        (l) => l['pcm_hash'] == pcmHash && l['file_hash'] == trimmed,
      )) {
        audioAssets.add({'pcm_hash': pcmHash, 'file_hash': trimmed});
      }
    }

    return MockLyraStateBase.ok(
      cloneMap(asset),
      code: 201,
      message: 'Create Asset success.',
    );
  }

  Map<String, dynamic> updateAsset(Map<String, dynamic> params) {
    final hashRes = reqString(params, 'file_hash');
    if (hashRes.error != null) return hashRes.error!;
    final mimeOpt = optString(params, 'mime_type');
    if (mimeOpt.error != null) return mimeOpt.error!;
    final typeOpt = optString(params, 'asset_type');
    if (typeOpt.error != null) return typeOpt.error!;
    final sizeOpt = optInt(params, 'file_size');
    if (sizeOpt.error != null) return sizeOpt.error!;
    final verOpt = optBool(params, 'verified');
    if (verOpt.error != null) return verOpt.error!;

    final asset = findAsset(hashRes.value!);
    if (asset == null) {
      return MockLyraStateBase.err(
        404,
        'AssetNotFound',
        'Asset not found: ${hashRes.value}',
      );
    }
    bool updated = false;
    for (final k in ['mime_type', 'asset_type', 'file_size', 'verified']) {
      if (params.containsKey(k) && params[k] != null) {
        asset[k] = params[k];
        updated = true;
      }
    }
    if (!updated) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        'No update fields provided',
      );
    }
    return MockLyraStateBase.ok(
      cloneMap(asset),
      message: 'Update Asset success.',
    );
  }

  Map<String, dynamic> ingestAsset(Map<String, dynamic> params) {
    final pathRes = reqString(params, 'source_path');
    if (pathRes.error != null) return pathRes.error!;
    final sourceTypeOpt = optString(params, 'source_type');
    if (sourceTypeOpt.error != null) return sourceTypeOpt.error!;
    final noteOpt = optString(params, 'note');
    if (noteOpt.error != null) return noteOpt.error!;

    final trimmed = pathRes.value!;
    final extMatch = RegExp(r'\.([a-zA-Z0-9]+)$').firstMatch(trimmed);
    final ext = (extMatch?.group(1) ?? 'flac').toLowerCase();
    final mimeType = mimeForExtension(ext);
    final fileHash = MockLyraSeed.deterministicHex64('ingest:$trimmed');
    final pcmHash = MockLyraSeed.deterministicHex64('ingest-pcm:$trimmed');
    final nowIso = DateTime.now().toUtc().toIso8601String();

    var asset = findAsset(fileHash);
    final alreadyExisted = asset != null;
    if (asset == null) {
      asset = {
        'file_hash': fileHash,
        'mime_type': mimeType,
        'asset_type': 'audio',
        'file_size': 32000000,
        'created_at': nowIso,
        'verified': true,
      };
      assets.add(asset);
      sourceData.add({
        'id': nextId('src'),
        'file_hash': fileHash,
        'source_type': sourceTypeOpt.value ?? 'local_import',
        'original_path': trimmed,
        'created_at': nowIso,
        'note': noteOpt.value ?? '',
      });
    }

    var audio = findAudio(pcmHash);
    if (audio == null) {
      audio = {
        'pcm_hash': pcmHash,
        'parent_hash': '',
        'quality_score': 92,
        'bit_depth': 24,
        'sample_rate': 96000,
        'channels': 2,
        'duration': 240.0,
        'integrated_loudness': -14.0,
        'true_peak': -0.5,
      };
      audios.add(audio);
    }
    if (!audioAssets.any(
      (l) => l['pcm_hash'] == pcmHash && l['file_hash'] == fileHash,
    )) {
      audioAssets.add({'pcm_hash': pcmHash, 'file_hash': fileHash});
    }

    // Matches Core asset_handlers.cpp -> HTTP 200 with {asset, <asset_type>, already_existed}
    return MockLyraStateBase.ok({
      'asset': cloneMap(asset),
      'audio': hydrateAudio(audio),
      'already_existed': alreadyExisted,
    });
  }

  Map<String, dynamic> getResourcePath(Map<String, dynamic> params) {
    final fileOpt = optString(params, 'file_hash', allowEmpty: false);
    if (fileOpt.error != null) return fileOpt.error!;
    final trackOpt = optString(params, 'track_id', allowEmpty: false);
    if (trackOpt.error != null) return trackOpt.error!;
    final pcmOpt = optString(params, 'pcm_hash', allowEmpty: false);
    if (pcmOpt.error != null) return pcmOpt.error!;
    final pinOpt = optBool(params, 'pin_version');
    if (pinOpt.error != null) return pinOpt.error!;
    final prefFmtOpt = optString(params, 'preferred_format');
    if (prefFmtOpt.error != null) return prefFmtOpt.error!;
    final fmtOpt = optString(params, 'format');
    if (fmtOpt.error != null) return fmtOpt.error!;
    final preferredFormat = (prefFmtOpt.value ?? fmtOpt.value)?.trim();

    final fileHash = fileOpt.value?.trim();
    final trackId = trackOpt.value?.trim();
    final pcmHash = pcmOpt.value?.trim();

    // Core priority: file_hash -> track_id -> pcm_hash (router.cpp:978-986)
    String? resolvedFileHash;
    if (fileHash != null && fileHash.isNotEmpty) {
      resolvedFileHash = fileHash;
    } else if (trackId != null && trackId.isNotEmpty) {
      final track = findById(tracks, trackId);
      if (track == null) {
        return MockLyraStateBase.err(
          404,
          'TrackNotFound',
          'Track not found: $trackId',
        );
      }
      final trackPcm = (track['pcm_hash'] as String?) ?? '';
      if (findAudio(trackPcm) == null) {
        return MockLyraStateBase.err(
          404,
          'AudioNotFound',
          'Audio not found: $trackPcm',
        );
      }
      final selectedPcm = selectTrackPlaybackPcm(
        trackPcm,
        pinVersion: pinOpt.value == true,
        preferredFormat: preferredFormat,
        requireAsset: true,
      );
      if (selectedPcm != null) {
        final list = assetsForAudio(selectedPcm);
        if (list.isNotEmpty) {
          resolvedFileHash = list.first['file_hash'] as String;
        }
      }
    } else if (pcmHash != null && pcmHash.isNotEmpty) {
      if (findAudio(pcmHash) == null) {
        return MockLyraStateBase.err(
          404,
          'AudioNotFound',
          'Audio not found: $pcmHash',
        );
      }
      final list = assetsForAudio(pcmHash);
      if (list.isNotEmpty) {
        resolvedFileHash = list.first['file_hash'] as String;
      }
    } else {
      return MockLyraStateBase.err(
        400,
        'MissingParameter',
        "Provide one of 'file_hash', 'track_id', or 'pcm_hash'",
      );
    }

    if (resolvedFileHash == null) {
      return MockLyraStateBase.err(
        404,
        'AssetNotFound',
        'Resource asset not found',
      );
    }
    final asset = findAsset(resolvedFileHash);
    if (asset == null) {
      return MockLyraStateBase.err(
        404,
        'AssetNotFound',
        'Asset not found: $resolvedFileHash',
      );
    }
    final mime = (asset['mime_type'] as String?) ?? 'audio/flac';
    return MockLyraStateBase.ok({
      'path': MockLyraSeed.buildCasObjectPath(resolvedFileHash, mime),
      'mime_type': mime,
      'file_hash': resolvedFileHash,
    });
  }

  Map<String, dynamic> listAudio(Map<String, dynamic> params) {
    final errRes = validatePagination(params);
    if (errRes != null) return errRes;
    final p = extractPagination(params);

    var hydrated = audios.map(hydrateAudio).toList();
    if (p.search != null) {
      final q = p.search!.toLowerCase();
      hydrated = hydrated
          .where((a) => (a['pcm_hash'] as String).toLowerCase().contains(q))
          .toList();
    }
    return MockLyraStateBase.ok(paginate(hydrated, p.offset, p.limit));
  }

  Map<String, dynamic> getAudio(Map<String, dynamic> params) {
    final hashRes = reqString(params, 'pcm_hash');
    if (hashRes.error != null) return hashRes.error!;
    final audio = findAudio(hashRes.value!);
    if (audio == null) {
      return MockLyraStateBase.err(
        404,
        'AudioNotFound',
        'Audio not found: ${hashRes.value}',
      );
    }
    return MockLyraStateBase.ok(hydrateAudio(audio));
  }

  Map<String, dynamic> createAudio(Map<String, dynamic> params) {
    final hashRes = reqString(params, 'pcm_hash');
    if (hashRes.error != null) return hashRes.error!;
    final parentOpt = optString(params, 'parent_hash');
    if (parentOpt.error != null) return parentOpt.error!;
    final qualityOpt = optInt(params, 'quality_score');
    if (qualityOpt.error != null) return qualityOpt.error!;
    final bitDepthOpt = optInt(params, 'bit_depth');
    if (bitDepthOpt.error != null) return bitDepthOpt.error!;
    final sampleRateOpt = optInt(params, 'sample_rate');
    if (sampleRateOpt.error != null) return sampleRateOpt.error!;
    final channelsOpt = optInt(params, 'channels');
    if (channelsOpt.error != null) return channelsOpt.error!;
    final durOpt = optDouble(params, 'duration');
    if (durOpt.error != null) return durOpt.error!;
    final durMsOpt = optDouble(params, 'duration_ms');
    if (durMsOpt.error != null) return durMsOpt.error!;
    final lufsOpt = optDouble(params, 'integrated_loudness');
    if (lufsOpt.error != null) return lufsOpt.error!;
    final peakOpt = optDouble(params, 'true_peak');
    if (peakOpt.error != null) return peakOpt.error!;

    final trimmed = hashRes.value!;
    final existing = findAudio(trimmed);
    if (existing != null) {
      return MockLyraStateBase.err(
        409,
        'Conflict',
        'UNIQUE constraint failed: Audio.pcm_hash',
      );
    }
    final parentHash = (parentOpt.value ?? '').trim();
    if (parentHash.isNotEmpty) {
      final starErr = _validateStarTopology(trimmed, parentHash);
      if (starErr != null) return starErr;
    }

    double durationSec = 0.0;
    if (durOpt.value != null) {
      durationSec = durOpt.value! > 10000
          ? durOpt.value! / 1000.0
          : durOpt.value!;
    } else if (durMsOpt.value != null) {
      durationSec = durMsOpt.value! / 1000.0;
    }

    final record = <String, dynamic>{
      'pcm_hash': trimmed,
      'parent_hash': parentOpt.value ?? '',
      'quality_score': qualityOpt.value ?? 0,
      'bit_depth': bitDepthOpt.value ?? 16,
      'sample_rate': sampleRateOpt.value ?? 44100,
      'channels': channelsOpt.value ?? 2,
      'duration': durationSec,
      'integrated_loudness': lufsOpt.value ?? 0.0,
      'true_peak': peakOpt.value ?? 0.0,
    };
    audios.add(record);
    return MockLyraStateBase.ok(
      hydrateAudio(record),
      code: 201,
      message: 'Create Audio success.',
    );
  }

  Map<String, dynamic> updateAudio(Map<String, dynamic> params) {
    final hashRes = reqString(params, 'pcm_hash');
    if (hashRes.error != null) return hashRes.error!;
    final parentOpt = optString(params, 'parent_hash');
    if (parentOpt.error != null) return parentOpt.error!;
    final qualityOpt = optInt(params, 'quality_score');
    if (qualityOpt.error != null) return qualityOpt.error!;
    final bitDepthOpt = optInt(params, 'bit_depth');
    if (bitDepthOpt.error != null) return bitDepthOpt.error!;
    final sampleRateOpt = optInt(params, 'sample_rate');
    if (sampleRateOpt.error != null) return sampleRateOpt.error!;
    final channelsOpt = optInt(params, 'channels');
    if (channelsOpt.error != null) return channelsOpt.error!;
    final durOpt = optDouble(params, 'duration');
    if (durOpt.error != null) return durOpt.error!;
    final durMsOpt = optDouble(params, 'duration_ms');
    if (durMsOpt.error != null) return durMsOpt.error!;
    final lufsOpt = optDouble(params, 'integrated_loudness');
    if (lufsOpt.error != null) return lufsOpt.error!;
    final peakOpt = optDouble(params, 'true_peak');
    if (peakOpt.error != null) return peakOpt.error!;

    final pcmHash = hashRes.value!.trim();
    if (pcmHash.isEmpty) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Value of key 'pcm_hash' should not be blank.",
      );
    }
    final audio = findAudio(pcmHash);
    if (audio == null) {
      return MockLyraStateBase.err(
        404,
        'AudioNotFound',
        'Audio not found: $pcmHash',
      );
    }
    final currentParent = ((audio['parent_hash'] as String?) ?? '').trim();
    if (params.containsKey('parent_hash') && params['parent_hash'] != null) {
      final newParent = parentOpt.value!.trim();
      if (newParent.isNotEmpty) {
        final starErr = _validateStarTopology(pcmHash, newParent);
        if (starErr != null) return starErr;
        if (newParent != currentParent) {
          if (currentParent.isNotEmpty) {
            return MockLyraStateBase.err(
              409,
              'Conflict',
              'Audio conflict: Audio stream already belongs to another family. Detach it first.',
            );
          }
          final referencedByTrack = tracks.any(
            (t) => ((t['pcm_hash'] as String?) ?? '').trim() == pcmHash,
          );
          if (referencedByTrack) {
            return MockLyraStateBase.err(
              409,
              'Conflict',
              'Audio conflict: Audio stream is currently referenced by another track and cannot be linked as a derived version.',
            );
          }
        }
      }
    }
    bool updated = false;
    for (final k in [
      'parent_hash',
      'quality_score',
      'bit_depth',
      'sample_rate',
      'channels',
      'duration',
      'integrated_loudness',
      'true_peak',
    ]) {
      if (params.containsKey(k) && params[k] != null) {
        audio[k] = k == 'parent_hash' ? parentOpt.value!.trim() : params[k];
        updated = true;
      }
    }
    if (params.containsKey('duration_ms') &&
        params['duration_ms'] != null &&
        (!params.containsKey('duration') || params['duration'] == null)) {
      audio['duration'] = durMsOpt.value! / 1000.0;
      updated = true;
    }
    if (!updated) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        'No update fields provided',
      );
    }
    return MockLyraStateBase.ok(
      hydrateAudio(audio),
      message: 'Update Audio success.',
    );
  }

  @override
  Map<String, dynamic> getAudioVersions(Map<String, dynamic> params) {
    final hasTrackId =
        params.containsKey('track_id') && params['track_id'] != null;
    final hasPcmHash =
        params.containsKey('pcm_hash') && params['pcm_hash'] != null;
    if (!hasTrackId && !hasPcmHash) {
      return MockLyraStateBase.err(
        400,
        'MissingParameter',
        "Provide either 'track_id' or 'pcm_hash'",
      );
    }
    if (hasTrackId && hasPcmHash) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Provide only one of 'track_id' or 'pcm_hash', not both",
      );
    }

    String targetPcmHash;
    if (hasTrackId) {
      final tid = params['track_id'];
      if (tid is! String || tid.trim().isEmpty) {
        return MockLyraStateBase.err(400, 'InvalidValue', "Invalid 'track_id'");
      }
      final track = findById(tracks, tid.trim());
      if (track == null) {
        return MockLyraStateBase.err(
          404,
          'TrackNotFound',
          'Track not found: $tid',
        );
      }
      targetPcmHash = (track['pcm_hash'] as String?) ?? '';
    } else {
      final hash = params['pcm_hash'];
      if (hash is! String || hash.trim().isEmpty) {
        return MockLyraStateBase.err(400, 'InvalidValue', "Invalid 'pcm_hash'");
      }
      targetPcmHash = hash.trim();
    }

    final audio = findAudio(targetPcmHash);
    if (audio == null) {
      return MockLyraStateBase.err(
        404,
        'AudioNotFound',
        'Audio not found: $targetPcmHash',
      );
    }

    // Single-Level Star Topology with Core dangling-parent auto-heal
    // (`sqlite_audio_repository.cpp:209-222`).
    var parentHash = (audio['parent_hash'] as String?) ?? '';
    if (parentHash.isNotEmpty &&
        parentHash != targetPcmHash &&
        findAudio(parentHash) == null) {
      audio['parent_hash'] = '';
      parentHash = '';
    }

    final masterHash = (parentHash.isEmpty || parentHash == targetPcmHash)
        ? targetPcmHash
        : parentHash;

    final master = findAudio(masterHash);
    final derived =
        audios
            .where(
              (a) =>
                  a['pcm_hash'] != masterHash && a['parent_hash'] == masterHash,
            )
            .toList()
          ..sort((a, b) {
            final qCmp = ((b['quality_score'] as int?) ?? 0).compareTo(
              (a['quality_score'] as int?) ?? 0,
            );
            if (qCmp != 0) return qCmp;
            return (a['pcm_hash'] as String).compareTo(b['pcm_hash'] as String);
          });

    final versions = <Map<String, dynamic>>[
      if (master != null) hydrateAudio(master),
      ...derived.map(hydrateAudio),
    ];
    return MockLyraStateBase.ok(versions);
  }

  // ---------------------------------------------------------------------------
  Map<String, dynamic>? _validateStarTopology(
    String pcmHash,
    String parentHash,
  ) {
    if (parentHash.isEmpty) return null;
    if (parentHash == pcmHash) {
      return MockLyraStateBase.err(
        409,
        'Conflict',
        'Star topology violation: Audio cannot be its own parent.',
      );
    }
    final parent = findAudio(parentHash);
    if (parent == null) {
      return MockLyraStateBase.err(
        404,
        'AudioNotFound',
        'Parent Audio not found: $parentHash',
      );
    }
    final grandParent = ((parent['parent_hash'] as String?) ?? '').trim();
    if (grandParent.isNotEmpty) {
      return MockLyraStateBase.err(
        409,
        'Conflict',
        'Star topology violation: parent Audio is already a derived version.',
      );
    }
    final hasChildren = audios.any(
      (a) => a['pcm_hash'] != pcmHash && a['parent_hash'] == pcmHash,
    );
    if (hasChildren) {
      return MockLyraStateBase.err(
        409,
        'Conflict',
        'Star topology violation: Audio with existing children cannot become a child.',
      );
    }
    return null;
  }

  Map<String, dynamic> setFamilyRoot(Map<String, dynamic> params) {
    final hashRes = reqString(params, 'pcm_hash');
    if (hashRes.error != null) return hashRes.error!;
    final newRootHash = hashRes.value!;
    final target = findAudio(newRootHash);
    if (target == null) {
      return MockLyraStateBase.err(
        404,
        'AudioNotFound',
        'Audio not found: $newRootHash',
      );
    }
    final oldRootHash = ((target['parent_hash'] as String?) ?? '').trim();
    var previousRoot = '';
    if (oldRootHash.isNotEmpty && oldRootHash != newRootHash) {
      final oldRoot = findAudio(oldRootHash);
      if (oldRoot != null) {
        previousRoot = oldRootHash;
        final siblings = audios
            .where(
              (a) =>
                  a['parent_hash'] == oldRootHash &&
                  a['pcm_hash'] != newRootHash,
            )
            .toList();
        target['parent_hash'] = '';
        for (final sibling in siblings) {
          sibling['parent_hash'] = newRootHash;
        }
        oldRoot['parent_hash'] = newRootHash;
      } else {
        target['parent_hash'] = '';
      }
    } else if (oldRootHash == newRootHash) {
      target['parent_hash'] = '';
    }
    final versionsRes = getAudioVersions({'pcm_hash': newRootHash});
    if (versionsRes['code'] != 200) return versionsRes;
    return MockLyraStateBase.ok({
      'root_pcm_hash': newRootHash,
      'previous_root_pcm_hash': previousRoot,
      'versions': versionsRes['data'],
    });
  }

  // Domain: Cover Art
  // ---------------------------------------------------------------------------

  Map<String, dynamic> deleteAudio(Map<String, dynamic> params) {
    final hashRes = reqString(params, 'pcm_hash');
    if (hashRes.error != null) return hashRes.error!;
    final pcmHash = hashRes.value!.trim();
    if (pcmHash.isEmpty) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Parameter 'pcm_hash' cannot be empty.",
      );
    }
    final idx = audios.indexWhere((a) => a['pcm_hash'] == pcmHash);
    if (idx == -1) {
      return MockLyraStateBase.err(404, 'AudioNotFound', 'Audio not found.');
    }
    final trackCount = tracks.where((t) => t['pcm_hash'] == pcmHash).length;
    if (trackCount > 0) {
      return MockLyraStateBase.err(
        409,
        'Conflict',
        'Audio conflict: audio stream is still referenced by $trackCount track(s).',
      );
    }
    final childCount = audios.where((a) => a['parent_hash'] == pcmHash).length;
    if (childCount > 0) {
      return MockLyraStateBase.err(
        409,
        'Conflict',
        'Audio conflict: audio stream is the parent root of $childCount child version(s). Promote another root or detach children first.',
      );
    }
    audios.removeAt(idx);
    audioAssets.removeWhere((l) => l['pcm_hash'] == pcmHash);
    return MockLyraStateBase.ok({
      'pcm_hash': pcmHash,
    }, message: 'Delete Audio success.');
  }

  Map<String, dynamic> deleteAsset(Map<String, dynamic> params) {
    final hashRes = reqString(params, 'file_hash');
    if (hashRes.error != null) return hashRes.error!;
    final fileHash = hashRes.value!.trim();
    if (fileHash.isEmpty) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Parameter 'file_hash' cannot be empty.",
      );
    }
    final idx = assets.indexWhere((a) => a['file_hash'] == fileHash);
    if (idx == -1) {
      return MockLyraStateBase.err(404, 'AssetNotFound', 'Asset not found.');
    }
    if (images.any((i) => i['file_hash'] == fileHash)) {
      return MockLyraStateBase.err(
        409,
        'Conflict',
        'Asset conflict: asset is referenced by an image record.',
      );
    }
    if (texts.any((t) => t['file_hash'] == fileHash)) {
      return MockLyraStateBase.err(
        409,
        'Conflict',
        'Asset conflict: asset is referenced by a text record.',
      );
    }
    final linkedPcms = audioAssets
        .where((l) => l['file_hash'] == fileHash)
        .map((l) => l['pcm_hash']!)
        .toSet();
    for (final pcm in linkedPcms) {
      final count = audioAssets.where((l) => l['pcm_hash'] == pcm).length;
      if (count <= 1) {
        return MockLyraStateBase.err(
          409,
          'Conflict',
          "Asset conflict: asset is the sole remaining physical container backing audio stream '$pcm'.",
        );
      }
    }
    assets.removeAt(idx);
    audioAssets.removeWhere((l) => l['file_hash'] == fileHash);
    sourceData.removeWhere((s) => s['file_hash'] == fileHash);
    return MockLyraStateBase.ok({
      'file_hash': fileHash,
    }, message: 'Delete Asset success.');
  }
}
