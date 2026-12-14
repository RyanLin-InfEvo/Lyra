// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../../features/models/audio.dart';
import '../models/audio_version_comparison.dart';
import '../models/waveform_data.dart';
import 'base_repository.dart';
import 'i_audio_repository.dart';

/// Domain repository for decoded PCM audio stream entities (Tier 3).
class AudioRepository extends BaseRepository implements IAudioRepository {
  AudioRepository([super.bridge]);

  /// Lists decoded audio streams with optional pagination and search filter.
  @override
  Future<List<Audio>> listAudio({
    int offset = 0,
    int limit = 50,
    String? search,
  }) async {
    final response = await bridge.executeCommand('ListAudio', {
      'offset': offset,
      'limit': limit,
      if (search != null && search.isNotEmpty) 'search': search,
    });
    final items = unpackList(response);
    return items
        .whereType<Map>()
        .map((item) => Audio.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  /// Retrieves a decoded audio stream entity by its unique [pcmHash].
  @override
  Future<Audio> getAudio(String pcmHash) async {
    final response = await bridge.executeCommand('GetAudio', {
      'pcm_hash': pcmHash,
    });
    final data = unpackMap(response);
    return Audio.fromJson(data);
  }

  /// Registers a new decoded audio stream metadata entry.
  @override
  Future<Audio> createAudio(Audio audio) async {
    final response = await bridge.executeCommand('CreateAudio', audio.toJson());
    final data = unpackMap(response);
    return Audio.fromJson(data);
  }

  /// Updates an existing decoded audio stream metadata entry.
  @override
  Future<Audio> updateAudio(Audio audio) async {
    final response = await bridge.executeCommand('UpdateAudio', audio.toJson());
    final data = unpackMap(response);
    return Audio.fromJson(data);
  }

  /// Retrieves all related Audio versions (Single-Level Star Topology)
  /// for the given [trackId] or [pcmHash] (provide exactly one).
  @override
  Future<List<Audio>> getAudioVersions({
    String? trackId,
    String? pcmHash,
  }) async {
    final hasTrack = trackId != null && trackId.trim().isNotEmpty;
    final hasPcm = pcmHash != null && pcmHash.trim().isNotEmpty;
    if (!hasTrack && !hasPcm) {
      throw ArgumentError("Provide either 'trackId' or 'pcmHash'.");
    }
    if (hasTrack && hasPcm) {
      throw ArgumentError("Provide only one of 'trackId' or 'pcmHash'.");
    }
    final response = await bridge.executeCommand('GetAudioVersions', {
      if (hasTrack) 'track_id': trackId.trim(),
      if (hasPcm) 'pcm_hash': pcmHash.trim(),
    });
    final items = unpackList(response);
    return items
        .whereType<Map>()
        .map((item) => Audio.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  /// Links [pcmHash] as a derived child of [parentHash], or detaches it when [parentHash] is null/empty.
  @override
  Future<void> updateAudioParent(String pcmHash, String? parentHash) async {
    final trimmed = pcmHash.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError("'pcmHash' cannot be empty.");
    }
    final response = await bridge.executeCommand('UpdateAudio', {
      'pcm_hash': trimmed,
      'parent_hash': (parentHash ?? '').trim(),
    });
    unpackMap(response);
  }

  /// Atomically promotes [pcmHash] to be the root master of its Star Topology version family.
  @override
  Future<List<Audio>> setFamilyRoot(String pcmHash) async {
    final trimmed = pcmHash.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError("'pcmHash' cannot be empty.");
    }
    final response = await bridge.executeCommand('audio.set_family_root', {
      'pcm_hash': trimmed,
    });
    final data = unpackMap(response);
    final rawVersions = data['versions'];
    if (rawVersions is! List) return const [];
    return rawVersions
        .whereType<Map>()
        .map((item) => Audio.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  /// Deletes an unreferenced leaf/standalone Audio stream metadata row via `audio.delete`.
  @override
  Future<void> deleteAudio(String pcmHash) async {
    final trimmed = pcmHash.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError("'pcmHash' cannot be empty.");
    }
    final response = await bridge.executeCommand('audio.delete', {
      'pcm_hash': trimmed,
    });
    checkResponse(response);
  }

  /// Compares candidate audio versions using Core `audio.compare_versions`.
  @override
  Future<AudioVersionComparison> compareVersions({
    String? trackId,
    List<String>? pcmHashes,
    String? preferredFormat,
  }) async {
    final cleanTrackId = trackId?.trim();
    final cleanHashes = pcmHashes
        ?.map((h) => h.trim())
        .where((h) => h.isNotEmpty)
        .toList();
    final hasTrack = cleanTrackId != null && cleanTrackId.isNotEmpty;
    final hasHashes = cleanHashes != null && cleanHashes.isNotEmpty;
    if (!hasTrack && !hasHashes) {
      throw ArgumentError("Provide either 'trackId' or non-empty 'pcmHashes'.");
    }
    final response = await bridge.executeCommand('audio.compare_versions', {
      if (hasTrack) 'track_id': cleanTrackId,
      if (!hasTrack && hasHashes) 'pcm_hashes': cleanHashes,
      if (preferredFormat != null && preferredFormat.trim().isNotEmpty)
        'preferred_format': preferredFormat.trim(),
    });
    final data = unpackMap(response);
    return AudioVersionComparison.fromJson(data);
  }

  /// Retrieves downsampled or cached waveform visualization points for a track or PCM stream.
  @override
  Future<WaveformData> getWaveform(
    String trackIdOrPcmHash, {
    int points = 120,
  }) async {
    if (points <= 0) {
      return WaveformData(pcmHash: trackIdOrPcmHash, points: const []);
    }
    final bool isPcmHash =
        trackIdOrPcmHash.startsWith('pcm') ||
        RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(trackIdOrPcmHash);
    final clampedPoints = points.clamp(30, 1200);
    final response = await bridge.executeCommand('audio.get_waveform', {
      isPcmHash ? 'pcm_hash' : 'track_id': trackIdOrPcmHash,
      'points': clampedPoints,
    });
    final data = unpackMap(response);
    final wf = WaveformData.fromJson(data);
    if (wf.points.length != points && points > 0) {
      return wf.resample(points);
    }
    return wf;
  }
}
