// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../../features/models/image_asset.dart';
import '../../features/models/track.dart';
import '../../features/models/track_probe.dart';
import '../bridge/lyra_bridge.dart';
import 'base_repository.dart';

/// Domain repository for track recording entities (Tier 2).
class TrackRepository extends BaseRepository {
  TrackRepository([super.bridge]);

  /// Lists audio tracks with optional pagination and search query filter.
  Future<List<Track>> listTracks({
    int offset = 0,
    int limit = 50,
    String? search,
  }) async {
    final response = await bridge.executeCommand('ListTracks', {
      'offset': offset,
      'limit': limit,
      if (search != null && search.isNotEmpty) 'search': search,
    });
    final items = unpackList(response);
    return items
        .whereType<Map>()
        .map((item) => Track.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  /// Retrieves a track entity by its unique [id].
  Future<Track> getTrack(String id) async {
    final response = await bridge.executeCommand('GetTrack', {'id': id});
    final data = unpackMap(response);
    return Track.fromJson(data);
  }

  /// Queries audio tracks matching the specified [title].
  Future<List<Track>> getTracksByTitle(String title) async {
    final response = await bridge.executeCommand('GetTracksByTitle', {
      'title': title,
    });
    final items = unpackList(response);
    return items
        .whereType<Map>()
        .map((item) => Track.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  /// Registers and creates a new track metadata record.
  Future<Track> createTrack(Track track) async {
    final response = await bridge.executeCommand('CreateTrack', track.toJson());
    final data = unpackMap(response);
    return Track.fromJson(data);
  }

  /// Updates an existing track metadata record.
  ///
  /// When [clearWork] is `true`, explicitly sends `"work_id": null` so Core
  /// unlinks the track's associated composition work.
  Future<Track> updateTrack(
    Track track, {
    bool includeExplicitNulls = false,
    bool clearWork = false,
  }) async {
    final payload = Map<String, dynamic>.from(track.toJson())
      ..removeWhere(
        (key, value) => key != 'id' && value is String && value.trim().isEmpty,
      );
    if (includeExplicitNulls) {
      if (track.artistName == null) payload['artist_name'] = null;
      if (track.albumTitle == null) payload['album_title'] = null;
    }
    if (clearWork) {
      payload['work_id'] = null;
    }
    final response = await bridge.executeCommand('UpdateTrack', payload);
    final data = unpackMap(response);
    final hasHydratedFields =
        data.containsKey('pcm_hash') ||
        data.containsKey('title') ||
        data.containsKey('artist_name');
    if (hasHydratedFields) {
      return Track.fromJson(data);
    }
    final targetId = data['id']?.toString() ?? track.id;
    if (targetId.isNotEmpty) {
      try {
        return await getTrack(targetId);
      } catch (_) {
        return track;
      }
    }
    return track;
  }

  /// Links [trackId] to [workId], or unlinks its work when [workId] is `null`.
  Future<Track> updateTrackWork(String trackId, String? workId) async {
    final response = await bridge.executeCommand('UpdateTrack', {
      'id': trackId,
      'work_id': workId,
    });
    final data = unpackMap(response);
    final hasHydratedFields =
        data.containsKey('pcm_hash') || data.containsKey('title');
    if (hasHydratedFields) {
      return Track.fromJson(data);
    }
    return getTrack(trackId);
  }

  /// Switches the active decoded audio stream (`pcm_hash`) for [trackId].
  Future<Track> switchTrackAudio(String trackId, String newPcmHash) async {
    final response = await bridge.executeCommand('UpdateTrack', {
      'id': trackId,
      'pcm_hash': newPcmHash,
    });
    final data = unpackMap(response);
    final hasHydratedFields =
        data.containsKey('pcm_hash') || data.containsKey('title');
    if (hasHydratedFields) {
      return Track.fromJson(data);
    }
    return getTrack(trackId);
  }

  /// Links [trackId] to [albumId] with an optional track [position].
  Future<void> addTrackAlbum(
    String trackId,
    String albumId, {
    int? position,
  }) async {
    final response = await bridge.executeCommand('AddTrackAlbum', {
      'track_id': trackId,
      'album_id': albumId,
      'position': ?position,
    });
    checkResponse(response);
  }

  /// Removes a Track-Album relation for [trackId].
  ///
  /// When [albumId] is omitted (`null`), clears all album links for [trackId].
  /// Passing an empty [albumId] is forwarded so Core rejects it with `InvalidValue`.
  Future<void> removeTrackAlbum(String trackId, {String? albumId}) async {
    final response = await bridge.executeCommand('RemoveTrackAlbum', {
      'track_id': trackId,
      'album_id': ?albumId,
    });
    checkResponse(response);
  }

  /// Read-only pre-import probe returning embedded tags, acoustic specs, CAS dedup status,
  /// lyrics summaries, and optional JPEG cover thumbnail without mutating DB or CAS.
  Future<TrackProbeMetadata> probeTrackMetadata(
    String sourcePath, {
    bool includeCoverThumbnail = false,
    int? coverThumbnailMaxDim,
  }) async {
    final params = <String, dynamic>{
      'source_path': sourcePath,
      'include_cover_thumbnail': includeCoverThumbnail,
      'cover_thumbnail_max_dim': ?coverThumbnailMaxDim,
    };
    final response = await bridge.executeCommand('ProbeTrackMetadata', params);
    final data = unpackMap(response);
    return TrackProbeMetadata.fromJson(data);
  }

  /// Ingests and decodes an audio file from [sourcePath] into the Lyra CAS library.
  ///
  /// Optional [extraParams] (e.g., simulated metadata fields in mock mode) are
  /// merged when provided.
  Future<Track> importTrack(
    String sourcePath, {
    String? sourceType,
    String? note,
    bool? importEmbeddedTitle,
    bool? importEmbeddedArtist,
    bool? importEmbeddedAlbum,
    bool? importEmbeddedDate,
    bool? importEmbeddedCover,
    bool? importEmbeddedLyrics,
    Map<String, dynamic>? extraParams,
  }) async {
    final params = <String, dynamic>{
      'source_path': sourcePath,
      if (sourceType != null && sourceType.isNotEmpty)
        'source_type': sourceType,
      if (note != null && note.isNotEmpty) 'note': note,
      'import_embedded_title': ?importEmbeddedTitle,
      'import_embedded_artist': ?importEmbeddedArtist,
      'import_embedded_album': ?importEmbeddedAlbum,
      'import_embedded_date': ?importEmbeddedDate,
      'import_embedded_cover': ?importEmbeddedCover,
      'import_embedded_lyrics': ?importEmbeddedLyrics,
      ...?extraParams,
    };
    final response = await bridge.executeCommand('ImportTrack', params);
    final data = unpackMap(response);

    // Core `ImportTrack` returns `{track_id, pcm_hash, title, ...}` rather than
    // a full hydrated Track record; fetch the complete Track when possible.
    final trackId = (data['track_id'] ?? data['id'])?.toString() ?? '';
    final hasHydratedFields =
        data.containsKey('id') &&
        (data.containsKey('artist_name') ||
            data.containsKey('sample_rate') ||
            data.containsKey('duration'));
    if (!hasHydratedFields && trackId.isNotEmpty) {
      try {
        return await getTrack(trackId);
      } catch (_) {
        return Track.fromJson({...data, 'id': trackId});
      }
    }
    if (!data.containsKey('id') && trackId.isNotEmpty) {
      return Track.fromJson({...data, 'id': trackId});
    }
    return Track.fromJson(data);
  }

  /// Resolves the cover art image asset for the specified [trackId].
  Future<ImageAsset?> getTrackCover(String trackId) async {
    try {
      final response = await bridge.executeCommand('GetTrackCover', {
        'track_id': trackId,
      });
      final data = unpackMap(response);
      if (data.isEmpty) return null;
      return ImageAsset.fromJson(data);
    } on LyraBridgeException catch (e) {
      if (e.code == 404) return null;
      rethrow;
    }
  }
}
