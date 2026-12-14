// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../../features/models/audio.dart';
import '../models/audio_version_comparison.dart';
import '../models/waveform_data.dart';

/// Abstract contract interface for Audio stream metadata and waveform repositories.
abstract class IAudioRepository {
  /// Lists decoded audio streams with optional pagination and search filter.
  Future<List<Audio>> listAudio({
    int offset = 0,
    int limit = 50,
    String? search,
  });

  /// Retrieves a decoded audio stream entity by its unique [pcmHash].
  Future<Audio> getAudio(String pcmHash);

  /// Registers a new decoded audio stream metadata entry.
  Future<Audio> createAudio(Audio audio);

  /// Updates an existing decoded audio stream metadata entry.
  Future<Audio> updateAudio(Audio audio);

  /// Retrieves all related Audio versions (Single-Level Star Topology)
  /// for the given [trackId] or [pcmHash] (provide exactly one).
  Future<List<Audio>> getAudioVersions({String? trackId, String? pcmHash});

  /// Links [pcmHash] as a derived child of [parentHash], or detaches it when [parentHash] is null/empty.
  Future<void> updateAudioParent(String pcmHash, String? parentHash);

  /// Atomically promotes [pcmHash] to be the root master of its Star Topology version family.
  Future<List<Audio>> setFamilyRoot(String pcmHash);

  /// Deletes an unreferenced leaf/standalone Audio metadata row (409 if used by a Track or child Audio).
  Future<void> deleteAudio(String pcmHash);

  /// Compares candidate audio versions using Core `audio.compare_versions`.
  Future<AudioVersionComparison> compareVersions({
    String? trackId,
    List<String>? pcmHashes,
    String? preferredFormat,
  });

  /// Retrieves downsampled or cached waveform visualization points for a track or PCM stream.
  Future<WaveformData> getWaveform(String trackIdOrPcmHash, {int points = 120});
}
