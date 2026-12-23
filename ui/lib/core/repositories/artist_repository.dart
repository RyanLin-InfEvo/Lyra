// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../../features/models/album.dart';
import '../../features/models/artist.dart';
import '../../features/models/artist_governance.dart';
import '../../features/models/image_asset.dart';
import '../../features/models/track.dart';
import '../bridge/lyra_bridge.dart';
import 'base_repository.dart';

/// Domain repository for musical artist and performer entities.
class ArtistRepository extends BaseRepository {
  ArtistRepository([super.bridge]);

  /// Lists artists with optional pagination and search filter.
  Future<List<Artist>> listArtists({
    int offset = 0,
    int limit = 50,
    String? search,
  }) async {
    final response = await bridge.executeCommand('ListArtists', {
      'offset': offset,
      'limit': limit,
      if (search != null && search.isNotEmpty) 'search': search,
    });
    final items = unpackList(response);
    return items
        .whereType<Map>()
        .map((item) => Artist.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  /// Retrieves an artist entity by its unique [id].
  Future<Artist> getArtist(String id) async {
    final response = await bridge.executeCommand('GetArtist', {'id': id});
    final data = unpackMap(response);
    return Artist.fromJson(data);
  }

  /// Queries artists matching the specified [name].
  Future<List<Artist>> getArtistsByName(String name) async {
    final response = await bridge.executeCommand('GetArtistsByName', {
      'name': name,
    });
    final items = unpackList(response);
    return items
        .whereType<Map>()
        .map((item) => Artist.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  /// Creates a new artist entity.
  Future<Artist> createArtist(Artist artist) async {
    final response = await bridge.executeCommand(
      'CreateArtist',
      artist.toJson(),
    );
    final data = unpackMap(response);
    final hasHydratedFields =
        data.containsKey('musicbrainz_id') ||
        data.containsKey('spotify_id') ||
        data.containsKey('ytm_id') ||
        data.containsKey('created_at');
    if (hasHydratedFields) {
      return Artist.fromJson(data);
    }
    final targetId = data['id']?.toString() ?? artist.id;
    final resolvedName = data['name']?.toString() ?? artist.name;
    if (targetId.isNotEmpty) {
      try {
        return await getArtist(targetId);
      } catch (_) {
        return artist.copyWith(id: targetId, name: resolvedName);
      }
    }
    return artist.copyWith(name: resolvedName);
  }

  /// Updates an existing artist entity.
  Future<Artist> updateArtist(Artist artist) async {
    final response = await bridge.executeCommand(
      'UpdateArtist',
      artist.toJson(),
    );
    final data = unpackMap(response);
    final hasHydratedFields = data.containsKey('name');
    if (hasHydratedFields) {
      return Artist.fromJson(data);
    }
    final targetId = data['id']?.toString() ?? artist.id;
    if (targetId.isNotEmpty) {
      try {
        return await getArtist(targetId);
      } catch (_) {
        return artist.copyWith(id: targetId);
      }
    }
    return artist;
  }

  /// Deletes an artist entity by its unique [artistId].
  Future<void> deleteArtist(String artistId) async {
    final response = await bridge.executeCommand('DeleteArtist', {
      'id': artistId,
    });
    checkResponse(response);
  }

  /// Retrieves all tracks associated with the specified [artistId].
  Future<List<Track>> getArtistTracks(String artistId) async {
    final response = await bridge.executeCommand('GetArtistTracks', {
      'artist_id': artistId,
    });
    final items = unpackList(response);
    return items
        .whereType<Map>()
        .map((item) => Track.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  /// Retrieves all albums associated with the specified [artistId].
  Future<List<Album>> getArtistAlbums(String artistId) async {
    final response = await bridge.executeCommand('GetArtistAlbums', {
      'artist_id': artistId,
    });
    final items = unpackList(response);
    return items
        .whereType<Map>()
        .map((item) => Album.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  /// Resolves the avatar / imagery asset for the specified [artistId].
  Future<ImageAsset?> getArtistCover(String artistId) async {
    try {
      final response = await bridge.executeCommand('GetArtistCover', {
        'artist_id': artistId,
      });
      final data = unpackMap(response);
      if (data.isEmpty) return null;
      return ImageAsset.fromJson(data);
    } on LyraBridgeException catch (e) {
      if (e.code == 404) return null;
      rethrow;
    }
  }

  // ---------------------------------------------------------------------------
  // Artist Governance & Aliases (Phase 2)
  // ---------------------------------------------------------------------------

  /// Lists persisted artist aliases, optionally filtered to [artistId].
  Future<List<ArtistAlias>> listAliases({String? artistId}) async {
    final response = await bridge.executeCommand('artist.list_aliases', {
      'artist_id': ?artistId,
    });
    final data = unpackMap(response);
    final raw = data['aliases'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((item) => ArtistAlias.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  /// Adds a new alias for [artistId] via `artist.add_alias`.
  Future<ArtistAlias> addAlias({
    required String artistId,
    required String aliasName,
    String source = 'manual',
  }) async {
    final response = await bridge.executeCommand('artist.add_alias', {
      'artist_id': artistId,
      'alias_name': aliasName,
      'source': source,
    });
    final data = unpackMap(response);
    return ArtistAlias.fromJson(data);
  }

  /// Removes an alias entry by its [aliasId] via `artist.remove_alias`.
  Future<void> removeAlias(String aliasId) async {
    final response = await bridge.executeCommand('artist.remove_alias', {
      'alias_id': aliasId,
    });
    checkResponse(response);
  }

  /// Resolves [name] across canonical `Artist.name` and `Artist_Alias` entries.
  Future<ArtistNameResolution> resolveName(String name) async {
    final response = await bridge.executeCommand('artist.resolve_name', {
      'name': name,
    });
    final data = unpackMap(response);
    return ArtistNameResolution.fromJson(data);
  }

  /// Computes a read-only preview of merging [sourceArtistIds] into [targetArtistId].
  Future<MergeArtistPreview> getMergeArtistPreview({
    required String targetArtistId,
    required List<String> sourceArtistIds,
    bool recordSourceNamesAsAliases = true,
    bool preferTargetRoleOnConflict = true,
  }) async {
    final response = await bridge.executeCommand('artist.preview_merge', {
      'target_artist_id': targetArtistId,
      'source_artist_ids': sourceArtistIds,
      'record_source_names_as_aliases': recordSourceNamesAsAliases,
      'prefer_target_role_on_conflict': preferTargetRoleOnConflict,
    });
    final data = unpackMap(response);
    return MergeArtistPreview.fromJson(data);
  }

  /// Atomically merges [sourceArtistIds] into [targetArtistId].
  Future<MergeArtistResult> mergeArtist({
    required String targetArtistId,
    required List<String> sourceArtistIds,
    bool recordSourceNamesAsAliases = true,
    bool preferTargetRoleOnConflict = true,
  }) async {
    final response = await bridge.executeCommand('artist.merge', {
      'target_artist_id': targetArtistId,
      'source_artist_ids': sourceArtistIds,
      'record_source_names_as_aliases': recordSourceNamesAsAliases,
      'prefer_target_role_on_conflict': preferTargetRoleOnConflict,
    });
    final data = unpackMap(response);
    return MergeArtistResult.fromJson(data);
  }

  /// Atomically splits [sourceArtistId] into one or more [targets].
  ///
  /// When [trackIds] is `null`, all tracks associated with [sourceArtistId]
  /// are targeted. Passing an explicit empty list (`trackIds: const []`) is
  /// intentionally rejected by Core with `400 InvalidValue` as a fail-safe so
  /// an empty selection cannot silently split every track.
  Future<SplitArtistResult> splitArtist({
    required String sourceArtistId,
    required List<TrackArtistInput> targets,
    List<AliasRecordInput>? aliasesToRecord,
    bool deleteSourceIfEmpty = true,
    List<String>? trackIds,
  }) async {
    final response = await bridge.executeCommand('artist.split', {
      'source_artist_id': sourceArtistId,
      'targets': targets.map((t) => t.toJson()).toList(),
      if (aliasesToRecord != null && aliasesToRecord.isNotEmpty)
        'aliases_to_record': aliasesToRecord.map((a) => a.toJson()).toList(),
      'delete_source_if_empty': deleteSourceIfEmpty,
      'track_ids': ?trackIds,
    });
    final data = unpackMap(response);
    return SplitArtistResult.fromJson(data);
  }
}
