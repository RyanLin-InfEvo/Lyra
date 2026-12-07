// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../../features/models/album.dart';
import '../../features/models/artist.dart';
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
    return Artist.fromJson(data);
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
}
