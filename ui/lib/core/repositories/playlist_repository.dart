// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../../features/models/image_asset.dart';
import '../../features/models/playlist.dart';
import '../bridge/lyra_bridge.dart';
import 'base_repository.dart';

/// Domain repository for user playlist and collection entities.
class PlaylistRepository extends BaseRepository {
  PlaylistRepository([super.bridge]);

  /// Lists playlists with optional pagination and search filter.
  Future<List<Playlist>> listPlaylists({
    int offset = 0,
    int limit = 50,
    String? search,
  }) async {
    final response = await bridge.executeCommand('ListPlaylists', {
      'offset': offset,
      'limit': limit,
      if (search != null && search.isNotEmpty) 'search': search,
    });
    final items = unpackList(response);
    return items
        .whereType<Map>()
        .map((item) => Playlist.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  /// Retrieves a playlist entity by its unique [id].
  Future<Playlist> getPlaylist(String id) async {
    final response = await bridge.executeCommand('GetPlaylist', {'id': id});
    final data = unpackMap(response);
    return Playlist.fromJson(data);
  }

  /// Queries playlists matching the specified [title].
  Future<List<Playlist>> getPlaylistsByTitle(String title) async {
    final response = await bridge.executeCommand('GetPlaylistsByTitle', {
      'title': title,
    });
    final items = unpackList(response);
    return items
        .whereType<Map>()
        .map((item) => Playlist.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  /// Creates a new playlist entity.
  Future<Playlist> createPlaylist(Playlist playlist) async {
    final response = await bridge.executeCommand(
      'CreatePlaylist',
      playlist.toJson(),
    );
    final data = unpackMap(response);
    return Playlist.fromJson(data);
  }

  /// Updates an existing playlist entity.
  Future<Playlist> updatePlaylist(Playlist playlist) async {
    final response = await bridge.executeCommand(
      'UpdatePlaylist',
      playlist.toJson(),
    );
    final data = unpackMap(response);
    final hasHydratedFields = data.containsKey('title');
    if (hasHydratedFields) {
      return Playlist.fromJson(data);
    }
    final targetId = data['id']?.toString() ?? playlist.id;
    if (targetId.isNotEmpty) {
      try {
        return await getPlaylist(targetId);
      } catch (_) {
        return playlist.copyWith(id: targetId);
      }
    }
    return playlist;
  }

  /// Deletes a playlist entity by its unique [playlistId].
  Future<void> deletePlaylist(String playlistId) async {
    final response = await bridge.executeCommand('DeletePlaylist', {
      'id': playlistId,
    });
    checkResponse(response);
  }

  /// Adds a track to the specified playlist.
  Future<void> addPlaylistTrack(
    String playlistId,
    String trackId, {
    int? position,
  }) async {
    final response = await bridge.executeCommand('AddPlaylistTrack', {
      'playlist_id': playlistId,
      'track_id': trackId,
      'position': ?position,
    });
    checkResponse(response);
  }

  /// Removes a track from the specified playlist.
  Future<void> removePlaylistTrack(String playlistId, String trackId) async {
    final response = await bridge.executeCommand('RemovePlaylistTrack', {
      'playlist_id': playlistId,
      'track_id': trackId,
    });
    checkResponse(response);
  }

  /// Atomically reorders a track within the specified playlist.
  ///
  /// Both [oldIndex] and [newIndex] follow Core's 0-based destination index
  /// semantics in `[0, trackCount - 1]`.
  Future<List<String>> reorderPlaylistTracks(
    String playlistId,
    int oldIndex,
    int newIndex,
  ) async {
    final response = await bridge.executeCommand('ReorderPlaylistTracks', {
      'playlist_id': playlistId,
      'old_index': oldIndex,
      'new_index': newIndex,
    });
    final data = unpackMap(response);
    final rawIds = data['track_ids'];
    if (rawIds is List) {
      return rawIds.map((e) => e.toString()).toList();
    }
    return const [];
  }

  /// Retrieves ordered list of track IDs for the specified [playlistId].
  Future<List<String>> getPlaylistTracks(String playlistId) async {
    final response = await bridge.executeCommand('GetPlaylistTracks', {
      'playlist_id': playlistId,
    });
    final items = unpackList(response);
    return items
        .where((item) => item != null)
        .map((item) {
          if (item is String) return item;
          if (item is Map) {
            final id = item['track_id'] ?? item['id'];
            return id?.toString() ?? '';
          }
          return item.toString();
        })
        .where((id) => id.isNotEmpty)
        .toList();
  }

  /// Resolves the cover art image asset for the specified [playlistId].
  Future<ImageAsset?> getPlaylistCover(String playlistId) async {
    try {
      final response = await bridge.executeCommand('GetPlaylistCover', {
        'playlist_id': playlistId,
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
