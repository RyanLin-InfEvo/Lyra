// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../../features/models/album.dart';
import '../../features/models/image_asset.dart';
import '../../features/models/track.dart';
import '../bridge/lyra_bridge.dart';
import 'base_repository.dart';

/// Domain repository for album and release collection entities.
class AlbumRepository extends BaseRepository {
  AlbumRepository([super.bridge]);

  /// Lists albums with optional pagination and search filter.
  Future<List<Album>> listAlbums({
    int offset = 0,
    int limit = 50,
    String? search,
  }) async {
    final response = await bridge.executeCommand('ListAlbums', {
      'offset': offset,
      'limit': limit,
      if (search != null && search.isNotEmpty) 'search': search,
    });
    final items = unpackList(response);
    return items
        .whereType<Map>()
        .map((item) => Album.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  /// Retrieves an album entity by its unique [id].
  Future<Album> getAlbum(String id) async {
    final response = await bridge.executeCommand('GetAlbum', {'id': id});
    final data = unpackMap(response);
    return Album.fromJson(data);
  }

  /// Queries albums matching the specified [title].
  Future<List<Album>> getAlbumsByTitle(String title) async {
    final response = await bridge.executeCommand('GetAlbumsByTitle', {
      'title': title,
    });
    final items = unpackList(response);
    return items
        .whereType<Map>()
        .map((item) => Album.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  /// Creates a new album release entity.
  Future<Album> createAlbum(Album album) async {
    final response = await bridge.executeCommand('CreateAlbum', album.toJson());
    final data = unpackMap(response);
    final hasHydratedFields =
        data.containsKey('title') &&
        (album.releaseYear == null || data.containsKey('release_year'));
    if (hasHydratedFields) {
      return Album.fromJson(data);
    }
    final targetId = data['id']?.toString() ?? album.id;
    if (targetId.isNotEmpty) {
      try {
        return await getAlbum(targetId);
      } catch (_) {
        return album.copyWith(
          id: targetId,
          title: data['title']?.toString() ?? album.title,
        );
      }
    }
    return album.copyWith(
      id: targetId,
      title: data['title']?.toString() ?? album.title,
    );
  }

  /// Updates an existing album release entity.
  Future<Album> updateAlbum(Album album) async {
    final response = await bridge.executeCommand('UpdateAlbum', album.toJson());
    final data = unpackMap(response);
    final hasHydratedFields = data.containsKey('title');
    if (hasHydratedFields) {
      return Album.fromJson(data);
    }
    final targetId = data['id']?.toString() ?? album.id;
    if (targetId.isNotEmpty) {
      try {
        return await getAlbum(targetId);
      } catch (_) {
        return album.copyWith(id: targetId);
      }
    }
    return album;
  }

  /// Deletes an album entity by its unique [albumId].
  Future<void> deleteAlbum(String albumId) async {
    final response = await bridge.executeCommand('DeleteAlbum', {
      'id': albumId,
    });
    checkResponse(response);
  }

  /// Retrieves all tracks belonging to the specified [albumId].
  Future<List<Track>> getAlbumTracks(String albumId) async {
    final response = await bridge.executeCommand('GetAlbumTracks', {
      'album_id': albumId,
    });
    final items = unpackList(response);
    return items
        .whereType<Map>()
        .map((item) => Track.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  /// Resolves the cover art image asset for the specified [albumId].
  Future<ImageAsset?> getAlbumCover(String albumId) async {
    try {
      final response = await bridge.executeCommand('GetAlbumCover', {
        'album_id': albumId,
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
