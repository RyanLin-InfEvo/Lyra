// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

import '../../features/models/artist_governance.dart';
import '../../features/models/image_asset.dart';
import '../../features/models/track.dart';
import '../../features/models/track_probe.dart';
import '../bridge/lyra_bridge.dart';
import 'base_repository.dart';

/// Ordered artist credit returned by `library.query_tracks`.
@immutable
class LibraryTrackArtistCredit {
  final String artistId;
  final String name;
  final String? role;
  final int? position;

  const LibraryTrackArtistCredit({
    required this.artistId,
    required this.name,
    this.role,
    this.position,
  });

  factory LibraryTrackArtistCredit.fromJson(Map<String, dynamic> json) {
    return LibraryTrackArtistCredit(
      artistId: json['artist_id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      role: json['role']?.toString(),
      position: (json['position'] as num?)?.toInt(),
    );
  }
}

/// Pre-hydrated track projection item returned by `library.query_tracks`.
@immutable
class LibraryTrackItem {
  final Track track;
  final String? albumId;
  final int versionCount;
  final List<LibraryTrackArtistCredit> artists;
  final List<String> tagIds;
  final String? createdAt;
  final String? updatedAt;

  const LibraryTrackItem({
    required this.track,
    this.albumId,
    this.versionCount = 0,
    this.artists = const [],
    this.tagIds = const [],
    this.createdAt,
    this.updatedAt,
  });

  factory LibraryTrackItem.fromJson(Map<String, dynamic> json) {
    final rawArtists = json['artists'];
    final artists = rawArtists is List
        ? rawArtists
              .whereType<Map>()
              .map(
                (a) => LibraryTrackArtistCredit.fromJson(
                  Map<String, dynamic>.from(a),
                ),
              )
              .toList(growable: false)
        : const <LibraryTrackArtistCredit>[];

    final rawTagIds = json['tag_ids'];
    final tagIds = rawTagIds is List
        ? rawTagIds
              .map((t) => t?.toString() ?? '')
              .where((id) => id.isNotEmpty)
              .toList(growable: false)
        : const <String>[];

    final parsedTrack = Track.fromJson(json);
    final hasExplicitArtistName =
        parsedTrack.artistName != null &&
        parsedTrack.artistName!.trim().isNotEmpty;
    String? resolvedArtistName;
    if (!hasExplicitArtistName && artists.isNotEmpty) {
      final performerNames = artists
          .where((a) {
            final role = a.role?.trim().toLowerCase();
            return role == null ||
                role.isEmpty ||
                role == 'main' ||
                role == 'featured';
          })
          .map((a) => a.name.trim())
          .where((name) => name.isNotEmpty)
          .join(', ');
      if (performerNames.isNotEmpty) {
        resolvedArtistName = performerNames;
      } else {
        final fallbackNames = artists
            .map((a) => a.name.trim())
            .where((name) => name.isNotEmpty)
            .join(', ');
        if (fallbackNames.isNotEmpty) {
          resolvedArtistName = fallbackNames;
        }
      }
    }
    final track = resolvedArtistName != null
        ? parsedTrack.copyWith(artistName: resolvedArtistName)
        : parsedTrack;

    return LibraryTrackItem(
      track: track,
      albumId: json['album_id']?.toString(),
      versionCount: (json['version_count'] as num?)?.toInt() ?? 0,
      artists: artists,
      tagIds: tagIds,
      createdAt: json['created_at']?.toString(),
      updatedAt: json['updated_at']?.toString(),
    );
  }
}

/// Paginated response envelope returned by `library.query_tracks`.
@immutable
class LibraryTracksPage {
  final List<LibraryTrackItem> items;
  final int totalCount;
  final int offset;
  final int limit;

  const LibraryTracksPage({
    required this.items,
    required this.totalCount,
    required this.offset,
    required this.limit,
  });

  bool get hasMore => offset + items.length < totalCount;
}

/// Domain repository for track recording entities (Tier 2).
class TrackRepository extends BaseRepository {
  TrackRepository([super.bridge]);

  /// Executes the pre-hydrated `library.query_tracks` projection query.
  Future<LibraryTracksPage> queryLibraryTracks({
    String? search,
    String? sortBy,
    String? sortDir,
    String? artistId,
    String? albumId,
    String? workId,
    String? tagId,
    String? playlistId,
    int limit = 200,
    int offset = 0,
  }) async {
    final trimmedSearch = search?.trim();
    final params = <String, dynamic>{
      'limit': limit,
      'offset': offset,
      if (trimmedSearch != null && trimmedSearch.isNotEmpty)
        'search': trimmedSearch,
      if (sortBy != null && sortBy.isNotEmpty) 'sort_by': sortBy,
      if (sortDir != null && sortDir.isNotEmpty) 'sort_dir': sortDir,
      if (artistId != null && artistId.isNotEmpty) 'artist_id': artistId,
      if (albumId != null && albumId.isNotEmpty) 'album_id': albumId,
      if (workId != null && workId.isNotEmpty) 'work_id': workId,
      if (tagId != null && tagId.isNotEmpty) 'tag_id': tagId,
      if (playlistId != null && playlistId.isNotEmpty)
        'playlist_id': playlistId,
    };
    final response = await bridge.executeCommand(
      'library.query_tracks',
      params,
    );
    final data = unpackMap(response);
    final rawItems = data['items'];
    final items = rawItems is List
        ? rawItems
              .whereType<Map>()
              .map(
                (item) =>
                    LibraryTrackItem.fromJson(Map<String, dynamic>.from(item)),
              )
              .toList()
        : const <LibraryTrackItem>[];
    final totalCount = (data['total_count'] as num?)?.toInt() ?? items.length;
    final resOffset = (data['offset'] as num?)?.toInt() ?? offset;
    final resLimit = (data['limit'] as num?)?.toInt() ?? limit;
    return LibraryTracksPage(
      items: items,
      totalCount: totalCount,
      offset: resOffset,
      limit: resLimit,
    );
  }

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

  /// Queries audio tracks currently referencing the decoded stream [pcmHash].
  Future<List<Track>> getTracksByPcmHash(String pcmHash) async {
    final trimmed = pcmHash.trim();
    if (trimmed.isEmpty) return const [];
    final response = await bridge.executeCommand('track.get_by_pcm_hash', {
      'pcm_hash': trimmed,
    });
    final data = unpackMap(response);
    final rawTracks = data['tracks'];
    if (rawTracks is! List) return const [];
    return rawTracks
        .whereType<Map>()
        .map((item) => Track.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  /// Registers and creates a new track metadata record.
  Future<Track> createTrack(Track track) async {
    final response = await bridge.executeCommand('CreateTrack', track.toJson());
    final data = unpackMap(response);
    final hasHydratedFields =
        data.containsKey('artist_name') ||
        data.containsKey('album_title') ||
        data.containsKey('duration') ||
        data.containsKey('duration_ms') ||
        data.containsKey('work_id') ||
        data.containsKey('created_at');
    if (hasHydratedFields) {
      return Track.fromJson(data);
    }
    final targetId = data['id']?.toString() ?? track.id;
    if (targetId.isNotEmpty) {
      try {
        return await getTrack(targetId);
      } catch (_) {
        return track.copyWith(
          id: targetId,
          pcmHash: data['pcm_hash']?.toString(),
          title: data['title']?.toString(),
        );
      }
    }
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

  /// Deletes the Track row (and cascading link rows) while leaving Audio and Asset records intact.
  Future<void> deleteTrack(String trackId) async {
    final trimmed = trackId.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError("'trackId' cannot be empty.");
    }
    final response = await bridge.executeCommand('track.delete', {
      'id': trimmed,
    });
    checkResponse(response);
  }

  /// Retrieves ordered artist credits for [trackId] via `track.get_artists`.
  Future<List<TrackArtistCredit>> getTrackArtists(String trackId) async {
    final response = await bridge.executeCommand('track.get_artists', {
      'track_id': trackId,
    });
    final data = unpackMap(response);
    final rawArtists = data['artists'];
    if (rawArtists is! List) return const [];
    return rawArtists
        .whereType<Map>()
        .map(
          (item) => TrackArtistCredit.fromJson(Map<String, dynamic>.from(item)),
        )
        .toList();
  }

  /// Atomically replaces all `Track_Artist` associations for [trackId] via `track.set_artists`.
  Future<List<TrackArtistCredit>> setTrackArtists(
    String trackId,
    List<TrackArtistInput> artists,
  ) async {
    final response = await bridge.executeCommand('track.set_artists', {
      'track_id': trackId,
      'artists': artists.map((a) {
        final json = a.toJson();
        if (a.role == null) {
          json['role'] = 'main';
        }
        return json;
      }).toList(),
    });
    final data = unpackMap(response);
    final rawArtists = data['artists'];
    if (rawArtists is! List) return const [];
    return rawArtists
        .whereType<Map>()
        .map(
          (item) => TrackArtistCredit.fromJson(Map<String, dynamic>.from(item)),
        )
        .toList();
  }

  /// Links [trackId] to [albumId] with optional [position] and 1-based [discNumber].
  Future<void> addTrackAlbum(
    String trackId,
    String albumId, {
    int? position,
    int? discNumber,
  }) async {
    final response = await bridge.executeCommand('AddTrackAlbum', {
      'track_id': trackId,
      'album_id': albumId,
      'position': ?position,
      'disc_number': ?discNumber,
    });
    checkResponse(response);
  }

  /// Updates [position] and/or [discNumber] on an existing Track-Album link.
  /// Set [clearDiscNumber] to `true` to explicitly clear `disc_number` to `null`.
  Future<void> updateTrackAlbum(
    String trackId,
    String albumId, {
    int? position,
    int? discNumber,
    bool clearDiscNumber = false,
  }) async {
    final params = <String, dynamic>{
      'track_id': trackId,
      'album_id': albumId,
      'position': ?position,
    };
    if (clearDiscNumber) {
      params['disc_number'] = null;
    } else if (discNumber != null) {
      params['disc_number'] = discNumber;
    }
    final response = await bridge.executeCommand('UpdateTrackAlbum', params);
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
  /// Optional Phase 2 overrides ([titleOverride], [albumOverride], [workOverride],
  /// [trackNumberOverride], [artistsOverride], [aliasesToRecord]) and [extraParams]
  /// (e.g., simulated metadata fields in mock mode) are merged when provided.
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
    bool? importEmbeddedTrackNumber,
    String? titleOverride,
    String? albumOverride,
    String? workOverride,
    int? trackNumberOverride,
    List<TrackArtistInput>? artistsOverride,
    List<AliasRecordInput>? aliasesToRecord,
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
      'import_embedded_track_number': ?importEmbeddedTrackNumber,
      'title_override': ?titleOverride,
      'album_override': ?albumOverride,
      'work_override': ?workOverride,
      'track_number_override': ?trackNumberOverride,
      if (artistsOverride != null)
        'artists_override': artistsOverride.map((a) => a.toJson()).toList(),
      if (aliasesToRecord != null && aliasesToRecord.isNotEmpty)
        'aliases_to_record': aliasesToRecord.map((a) => a.toJson()).toList(),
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
