// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import '../mock_lyra_seed.dart';
import 'mock_lyra_state_base.dart';

/// Mock domain handlers for Artists, Albums, Track relations, Library Query
/// Projection, and Playlists.
mixin MockCatalogRelationsMixin on MockLyraStateBase {
  // ---------------------------------------------------------------------------
  // Domain: Artists & Albums & Relations
  // ---------------------------------------------------------------------------

  Map<String, dynamic> listArtists(Map<String, dynamic> params) {
    final errRes = validatePagination(params);
    if (errRes != null) return errRes;
    final p = extractPagination(params);

    var filtered = artists;
    if (p.search != null) {
      final q = p.search!.toLowerCase();
      filtered = artists.where((a) {
        return ((a['name'] as String?) ?? '').toLowerCase().contains(q) ||
            ((a['role'] as String?) ?? '').toLowerCase().contains(q);
      }).toList();
    }
    return MockLyraStateBase.ok(paginate(filtered, p.offset, p.limit));
  }

  Map<String, dynamic> getArtist(Map<String, dynamic> params) {
    final idRes = reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final artist = findById(artists, idRes.value!);
    if (artist == null) {
      return MockLyraStateBase.err(
        404,
        'ArtistNotFound',
        'Artist not found: ${idRes.value}',
      );
    }
    return MockLyraStateBase.ok(cloneMap(artist));
  }

  Map<String, dynamic> getArtistsByName(Map<String, dynamic> params) {
    final nameRes = reqString(params, 'name');
    if (nameRes.error != null) return nameRes.error!;
    final q = nameRes.value!.toLowerCase();
    final matches = artists
        .where((a) => ((a['name'] as String?) ?? '').toLowerCase().contains(q))
        .map(cloneMap)
        .toList();
    return MockLyraStateBase.ok(matches);
  }

  Map<String, dynamic> createArtist(Map<String, dynamic> params) {
    final nameRes = reqString(params, 'name');
    if (nameRes.error != null) return nameRes.error!;
    for (final k in ['id', 'role', 'musicbrainz_id', 'spotify_id', 'ytm_id']) {
      final r = optString(params, k);
      if (r.error != null) return r.error!;
    }
    final idOpt = params['id'] as String?;
    final id = (idOpt != null && idOpt.isNotEmpty) ? idOpt : nextId('art');
    final record = <String, dynamic>{
      'id': id,
      'name': nameRes.value!,
      'role': params['role'] ?? 'main',
      'musicbrainz_id': params['musicbrainz_id'],
      'spotify_id': params['spotify_id'],
      'ytm_id': params['ytm_id'],
      'created_at': DateTime.now().toUtc().toIso8601String(),
    };
    artists.add(record);
    return MockLyraStateBase.ok(
      cloneMap(record),
      code: 201,
      message: 'Create Artist success.',
    );
  }

  Map<String, dynamic> updateArtist(Map<String, dynamic> params) {
    final idRes = reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final nameOpt = optString(params, 'name', allowEmpty: false);
    if (nameOpt.error != null) return nameOpt.error!;
    for (final k in ['role', 'musicbrainz_id', 'spotify_id', 'ytm_id']) {
      final r = optString(params, k);
      if (r.error != null) return r.error!;
    }
    final artist = findById(artists, idRes.value!);
    if (artist == null) {
      return MockLyraStateBase.err(
        404,
        'ArtistNotFound',
        'Artist not found: ${idRes.value}',
      );
    }
    const editableKeys = [
      'name',
      'role',
      'musicbrainz_id',
      'spotify_id',
      'ytm_id',
    ];
    bool updated = false;
    for (final k in editableKeys) {
      if (params.containsKey(k) && params[k] != null) {
        artist[k] = params[k];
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
      cloneMap(artist),
      message: 'Update Artist success.',
    );
  }

  Map<String, dynamic> deleteArtist(Map<String, dynamic> params) {
    final targetRes = extractEntityIdOrAlias(
      params,
      aliasKey: 'artist_id',
      entityLabel: 'artist',
    );
    if (targetRes.error != null) return targetRes.error!;
    final targetId = targetRes.id!;
    final idx = artists.indexWhere((a) => a['id'] == targetId);
    if (idx < 0) {
      return MockLyraStateBase.err(
        404,
        'ArtistNotFound',
        'Artist not found: $targetId',
      );
    }
    artists.removeAt(idx);
    trackArtists.removeWhere((l) => l['artist_id'] == targetId);
    entityTags.removeWhere((e) => e['entity_id'] == targetId);
    entityImages.removeWhere((e) => e['entity_id'] == targetId);
    entityTexts.removeWhere((e) => e['entity_id'] == targetId);
    return MockLyraStateBase.ok({
      'id': targetId,
    }, message: 'Delete Artist success.');
  }

  Map<String, dynamic> getArtistTracks(Map<String, dynamic> params) {
    final idRes = reqString(params, 'artist_id');
    if (idRes.error != null) return idRes.error!;
    final artistId = idRes.value!;
    if (findById(artists, artistId) == null) {
      return MockLyraStateBase.err(
        404,
        'ArtistNotFound',
        'Artist not found: $artistId',
      );
    }
    final trackIds = trackArtists
        .where((l) => l['artist_id'] == artistId)
        .map((l) => l['track_id'] as String)
        .toSet();
    final matchedTracks = tracks
        .where((t) => trackIds.contains(t['id']))
        .map(hydrateTrack)
        .toList();
    return MockLyraStateBase.ok(matchedTracks);
  }

  Map<String, dynamic> getArtistAlbums(Map<String, dynamic> params) {
    final idRes = reqString(params, 'artist_id');
    if (idRes.error != null) return idRes.error!;
    final artistId = idRes.value!;
    if (findById(artists, artistId) == null) {
      return MockLyraStateBase.err(
        404,
        'ArtistNotFound',
        'Artist not found: $artistId',
      );
    }
    final trackIds = trackArtists
        .where((l) => l['artist_id'] == artistId)
        .map((l) => l['track_id'] as String)
        .toSet();
    final albumIds = trackAlbums
        .where((l) => trackIds.contains(l['track_id']))
        .map((l) => l['album_id'] as String)
        .toSet();
    final matchedAlbums = albums
        .where((a) => albumIds.contains(a['id']))
        .map(cloneMap)
        .toList();
    return MockLyraStateBase.ok(matchedAlbums);
  }

  Map<String, dynamic> listAlbums(Map<String, dynamic> params) {
    final errRes = validatePagination(params);
    if (errRes != null) return errRes;
    final p = extractPagination(params);

    var filtered = albums;
    if (p.search != null) {
      final q = p.search!.toLowerCase();
      filtered = albums.where((a) {
        return ((a['title'] as String?) ?? '').toLowerCase().contains(q) ||
            ((a['artist_name'] as String?) ?? '').toLowerCase().contains(q);
      }).toList();
    }
    return MockLyraStateBase.ok(paginate(filtered, p.offset, p.limit));
  }

  Map<String, dynamic> getAlbum(Map<String, dynamic> params) {
    final idRes = reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final album = findById(albums, idRes.value!);
    if (album == null) {
      return MockLyraStateBase.err(
        404,
        'AlbumNotFound',
        'Album not found: ${idRes.value}',
      );
    }
    return MockLyraStateBase.ok(cloneMap(album));
  }

  Map<String, dynamic> getAlbumsByTitle(Map<String, dynamic> params) {
    final titleRes = reqString(params, 'title');
    if (titleRes.error != null) return titleRes.error!;
    final q = titleRes.value!.toLowerCase();
    final matches = albums
        .where((a) => ((a['title'] as String?) ?? '').toLowerCase().contains(q))
        .map(cloneMap)
        .toList();
    return MockLyraStateBase.ok(matches);
  }

  Map<String, dynamic> createAlbum(Map<String, dynamic> params) {
    final titleRes = reqString(params, 'title');
    if (titleRes.error != null) return titleRes.error!;
    for (final k in [
      'id',
      'artist_name',
      'artist',
      'cover_art_hash',
      'cover_color',
      'format',
    ]) {
      final r = optString(params, k);
      if (r.error != null) return r.error!;
    }
    for (final k in [
      'release_year',
      'release_month',
      'release_day',
      'total_tracks',
    ]) {
      final r = optInt(params, k);
      if (r.error != null) return r.error!;
    }
    final idOpt = params['id'] as String?;
    final id = (idOpt != null && idOpt.isNotEmpty) ? idOpt : nextId('alb');
    final record = <String, dynamic>{
      'id': id,
      'title': titleRes.value!,
      'artist_name': params['artist_name'] ?? params['artist'],
      'release_year': params['release_year'],
      'release_month': params['release_month'],
      'release_day': params['release_day'],
      'total_tracks': params['total_tracks'] ?? 0,
      'cover_art_hash': params['cover_art_hash'],
      'cover_color': params['cover_color'] ?? '#1E293B',
      'format': params['format'] ?? 'FLAC',
      'created_at': DateTime.now().toUtc().toIso8601String(),
    };
    albums.add(record);
    return MockLyraStateBase.ok(
      cloneMap(record),
      code: 201,
      message: 'Create Album success.',
    );
  }

  Map<String, dynamic> updateAlbum(Map<String, dynamic> params) {
    final idRes = reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final titleOpt = optString(params, 'title', allowEmpty: false);
    if (titleOpt.error != null) return titleOpt.error!;
    for (final k in [
      'artist_name',
      'cover_art_hash',
      'cover_color',
      'format',
    ]) {
      final r = optString(params, k);
      if (r.error != null) return r.error!;
    }
    for (final k in [
      'release_year',
      'release_month',
      'release_day',
      'total_tracks',
    ]) {
      final r = optInt(params, k);
      if (r.error != null) return r.error!;
    }
    final album = findById(albums, idRes.value!);
    if (album == null) {
      return MockLyraStateBase.err(
        404,
        'AlbumNotFound',
        'Album not found: ${idRes.value}',
      );
    }
    const editableKeys = [
      'title',
      'artist_name',
      'release_year',
      'release_month',
      'release_day',
      'total_tracks',
      'cover_art_hash',
      'cover_color',
      'format',
    ];
    bool updated = false;
    for (final k in editableKeys) {
      if (params.containsKey(k) && params[k] != null) {
        album[k] = params[k];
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
      cloneMap(album),
      message: 'Update Album success.',
    );
  }

  Map<String, dynamic> deleteAlbum(Map<String, dynamic> params) {
    final targetRes = extractEntityIdOrAlias(
      params,
      aliasKey: 'album_id',
      entityLabel: 'album',
    );
    if (targetRes.error != null) return targetRes.error!;
    final targetId = targetRes.id!;
    final idx = albums.indexWhere((a) => a['id'] == targetId);
    if (idx < 0) {
      return MockLyraStateBase.err(
        404,
        'AlbumNotFound',
        'Album not found: $targetId',
      );
    }
    albums.removeAt(idx);
    trackAlbums.removeWhere((l) => l['album_id'] == targetId);
    entityTags.removeWhere((e) => e['entity_id'] == targetId);
    entityImages.removeWhere((e) => e['entity_id'] == targetId);
    entityTexts.removeWhere((e) => e['entity_id'] == targetId);
    return MockLyraStateBase.ok({
      'id': targetId,
    }, message: 'Delete Album success.');
  }

  Map<String, dynamic> getAlbumTracks(Map<String, dynamic> params) {
    final idRes = reqString(params, 'album_id');
    if (idRes.error != null) return idRes.error!;
    final albumId = idRes.value!;
    if (findById(albums, albumId) == null) {
      return MockLyraStateBase.err(
        404,
        'AlbumNotFound',
        'Album not found: $albumId',
      );
    }
    final links = trackAlbums.where((l) => l['album_id'] == albumId).toList()
      ..sort((a, b) {
        final discCmp = ((a['disc_number'] as int?) ?? 1).compareTo(
          (b['disc_number'] as int?) ?? 1,
        );
        if (discCmp != 0) return discCmp;
        final aPos = a['position'] as int?;
        final bPos = b['position'] as int?;
        if (aPos == null && bPos != null) return 1;
        if (aPos != null && bPos == null) return -1;
        if (aPos != null && bPos != null && aPos != bPos) {
          return aPos.compareTo(bPos);
        }
        final aTitle =
            (findById(tracks, a['track_id'] as String)?['title'] as String?) ??
            '';
        final bTitle =
            (findById(tracks, b['track_id'] as String)?['title'] as String?) ??
            '';
        final titleCmp = aTitle.compareTo(bTitle);
        if (titleCmp != 0) return titleCmp;
        return (a['track_id'] as String).compareTo(b['track_id'] as String);
      });

    final result = <Map<String, dynamic>>[];
    for (final link in links) {
      final track = findById(tracks, link['track_id'] as String);
      if (track != null) {
        result.add(
          hydrateTrack(
            track,
            anchorAlbumId: albumId,
            anchorTrackNumber: link['position'] as int?,
            anchorDiscNumber: link['disc_number'] as int?,
            hasAnchorDisc: true,
          ),
        );
      }
    }
    return MockLyraStateBase.ok(result);
  }

  // Track-Artist relations
  Map<String, dynamic> addTrackArtist(Map<String, dynamic> params) {
    final trackRes = reqString(params, 'track_id');
    if (trackRes.error != null) return trackRes.error!;
    final artistRes = reqString(params, 'artist_id');
    if (artistRes.error != null) return artistRes.error!;
    final roleRes = reqString(params, 'role');
    if (roleRes.error != null) return roleRes.error!;
    final role = roleRes.value!;
    if (!MockLyraSeed.allowedArtistRoles.contains(role)) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Invalid 'role' '$role'. Must be one of ${MockLyraSeed.allowedArtistRoles.join(', ')}",
      );
    }
    final posOpt = optInt(params, 'position');
    if (posOpt.error != null) return posOpt.error!;
    final position = posOpt.value ?? 0;
    if (position < 0) {
      return MockLyraStateBase.err(
        400,
        'OutOfRange',
        "Parameter 'position' must be >= 0",
      );
    }

    final trackId = trackRes.value!;
    final artistId = artistRes.value!;
    if (findById(tracks, trackId) == null) {
      return MockLyraStateBase.err(
        404,
        'TrackNotFound',
        'Track not found: $trackId',
      );
    }
    if (findById(artists, artistId) == null) {
      return MockLyraStateBase.err(
        404,
        'ArtistNotFound',
        'Artist not found: $artistId',
      );
    }
    final exists = trackArtists.any(
      (l) => l['track_id'] == trackId && l['artist_id'] == artistId,
    );
    if (!exists) {
      trackArtists.add({
        'track_id': trackId,
        'artist_id': artistId,
        'role': role,
        'position': position,
      });
    }
    return MockLyraStateBase.ok(
      {
        'track_id': trackId,
        'artist_id': artistId,
        'role': role,
        'position': position,
      },
      code: 201,
      message: 'Add TrackArtist success.',
    );
  }

  Map<String, dynamic> updateTrackArtist(Map<String, dynamic> params) {
    final trackRes = reqString(params, 'track_id');
    if (trackRes.error != null) return trackRes.error!;
    final artistRes = reqString(params, 'artist_id');
    if (artistRes.error != null) return artistRes.error!;

    final hasRole = params.containsKey('role');
    final hasPosition = params.containsKey('position');
    if (!hasRole && !hasPosition) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        'No update fields provided',
      );
    }
    if (hasRole) {
      final roleOpt = optString(params, 'role', allowEmpty: false);
      if (roleOpt.error != null) return roleOpt.error!;
      if (roleOpt.value == null ||
          !MockLyraSeed.allowedArtistRoles.contains(roleOpt.value)) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Invalid 'role'. Must be one of ${MockLyraSeed.allowedArtistRoles.join(', ')}",
        );
      }
    }
    if (hasPosition) {
      final posOpt = optInt(params, 'position');
      if (posOpt.error != null || posOpt.value == null) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Parameter 'position' must be an integer",
        );
      }
      if (posOpt.value! < 0) {
        return MockLyraStateBase.err(
          400,
          'OutOfRange',
          "Parameter 'position' must be >= 0",
        );
      }
    }

    final link = trackArtists
        .where(
          (l) =>
              l['track_id'] == trackRes.value &&
              l['artist_id'] == artistRes.value,
        )
        .firstOrNull;
    if (link == null) {
      return MockLyraStateBase.err(
        404,
        'RelationNotFound',
        'Track-Artist relation not found',
      );
    }
    if (hasRole) link['role'] = params['role'];
    if (hasPosition) link['position'] = params['position'];
    return MockLyraStateBase.ok(
      cloneMap(link),
      message: 'Update TrackArtist success.',
    );
  }

  Map<String, dynamic> removeTrackArtist(Map<String, dynamic> params) {
    final trackRes = reqString(params, 'track_id');
    if (trackRes.error != null) return trackRes.error!;
    final artistRes = reqString(params, 'artist_id');
    if (artistRes.error != null) return artistRes.error!;
    final before = trackArtists.length;
    trackArtists.removeWhere(
      (l) =>
          l['track_id'] == trackRes.value && l['artist_id'] == artistRes.value,
    );
    if (trackArtists.length == before) {
      return MockLyraStateBase.err(
        404,
        'RelationNotFound',
        'Track-Artist relation not found',
      );
    }
    return MockLyraStateBase.ok({
      'track_id': trackRes.value,
      'artist_id': artistRes.value,
    }, message: 'Remove TrackArtist success.');
  }

  // Track-Album relations
  Map<String, dynamic> addTrackAlbum(Map<String, dynamic> params) {
    final trackRes = reqString(params, 'track_id');
    if (trackRes.error != null) return trackRes.error!;
    final albumRes = reqString(params, 'album_id');
    if (albumRes.error != null) return albumRes.error!;
    final posOpt = optInt(params, 'position');
    if (posOpt.error != null) return posOpt.error!;
    final discOpt = optInt(params, 'disc_number');
    if (discOpt.error != null) return discOpt.error!;
    if (discOpt.value != null && discOpt.value! < 1) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Parameter 'disc_number' must be >= 1",
      );
    }

    final trackId = trackRes.value!;
    final albumId = albumRes.value!;
    final track = findById(tracks, trackId);
    if (track == null) {
      return MockLyraStateBase.err(
        404,
        'TrackNotFound',
        'Track not found: $trackId',
      );
    }
    if (findById(albums, albumId) == null) {
      return MockLyraStateBase.err(
        404,
        'AlbumNotFound',
        'Album not found: $albumId',
      );
    }

    final existing = trackAlbums
        .where((l) => l['track_id'] == trackId && l['album_id'] == albumId)
        .firstOrNull;
    if (existing != null) {
      existing['position'] = posOpt.value;
      existing['disc_number'] = discOpt.value;
    } else {
      trackAlbums.add({
        'track_id': trackId,
        'album_id': albumId,
        if (posOpt.value != null) 'position': posOpt.value,
        'disc_number': discOpt.value,
      });
    }
    track['_album_overridden'] = false;

    return MockLyraStateBase.ok(
      {
        'track_id': trackId,
        'album_id': albumId,
        if (posOpt.value != null) 'position': posOpt.value,
        if (discOpt.value != null) 'disc_number': discOpt.value,
      },
      code: 201,
      message: 'Add Track_Album success.',
    );
  }

  Map<String, dynamic> updateTrackAlbum(Map<String, dynamic> params) {
    final trackRes = reqString(params, 'track_id');
    if (trackRes.error != null) return trackRes.error!;
    final albumRes = reqString(params, 'album_id');
    if (albumRes.error != null) return albumRes.error!;
    final hasPosition = params.containsKey('position');
    final hasDisc = params.containsKey('disc_number');
    if (!hasPosition && !hasDisc) {
      return MockLyraStateBase.err(
        400,
        'MissingParameter',
        "At least one of 'position' or 'disc_number' must be provided",
      );
    }
    int? nextPosition;
    if (hasPosition) {
      if (params['position'] == null) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Parameter 'position' cannot be null",
        );
      }
      final posOpt = optInt(params, 'position');
      if (posOpt.error != null || posOpt.value == null) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Parameter 'position' must be an integer",
        );
      }
      nextPosition = posOpt.value;
    }
    bool clearDisc = false;
    int? nextDisc;
    if (hasDisc) {
      if (params['disc_number'] == null) {
        clearDisc = true;
      } else {
        final discOpt = optInt(params, 'disc_number');
        if (discOpt.error != null || discOpt.value == null) {
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            "Parameter 'disc_number' must be an integer",
          );
        }
        if (discOpt.value! < 1) {
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            "Parameter 'disc_number' must be >= 1",
          );
        }
        nextDisc = discOpt.value;
      }
    }

    final link = trackAlbums
        .where(
          (l) =>
              l['track_id'] == trackRes.value &&
              l['album_id'] == albumRes.value,
        )
        .firstOrNull;
    if (link == null) {
      return MockLyraStateBase.err(
        404,
        'RelationNotFound',
        'Relation between Track and Album not found.',
      );
    }
    if (nextPosition != null) {
      link['position'] = nextPosition;
    }
    if (clearDisc) {
      link['disc_number'] = null;
    } else if (nextDisc != null) {
      link['disc_number'] = nextDisc;
    }
    return MockLyraStateBase.ok({
      'track_id': trackRes.value,
      'album_id': albumRes.value,
      'position': ?nextPosition,
      if (clearDisc) 'disc_number': null else 'disc_number': ?nextDisc,
    }, message: 'Update Track_Album success.');
  }

  Map<String, dynamic> removeTrackAlbum(Map<String, dynamic> params) {
    final trackRes = reqString(params, 'track_id');
    if (trackRes.error != null) return trackRes.error!;
    final trackId = trackRes.value!;

    String? albumId;
    if (params.containsKey('album_id')) {
      final rawAlbumId = params['album_id'];
      if (rawAlbumId == null ||
          rawAlbumId is! String ||
          rawAlbumId.trim().isEmpty) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Parameter 'album_id' must be a non-empty string",
        );
      }
      albumId = rawAlbumId.trim();
    }

    final track = findById(tracks, trackId);
    if (track == null) {
      return MockLyraStateBase.err(
        404,
        'TrackNotFound',
        'Track not found: $trackId',
      );
    }

    if (albumId != null) {
      final before = trackAlbums.length;
      trackAlbums.removeWhere(
        (l) => l['track_id'] == trackId && l['album_id'] == albumId,
      );
      if (trackAlbums.length == before) {
        return MockLyraStateBase.err(
          404,
          'RelationNotFound',
          'Relation between Track and Album not found.',
        );
      }
    } else {
      trackAlbums.removeWhere((l) => l['track_id'] == trackId);
      track['album_title'] = null;
      track['track_number'] = null;
      track['_album_overridden'] = false;
    }

    return MockLyraStateBase.ok(
      <String, dynamic>{},
      message: 'Remove Track_Album success.',
    );
  }

  // ---------------------------------------------------------------------------
  // Domain: Library Query Projection (`library.query_tracks`)
  // ---------------------------------------------------------------------------

  static const Set<String> _allowedLibraryQueryKeys = {
    'search',
    'sort_by',
    'sort_dir',
    'artist_id',
    'album_id',
    'work_id',
    'tag_id',
    'playlist_id',
    'limit',
    'offset',
  };

  static const Set<String> _allowedLibrarySortBy = {
    'title',
    'artist',
    'album',
    'duration',
    'year',
    'created_at',
    'updated_at',
    'position',
    'sample_rate',
    'bit_depth',
  };

  int _audioVersionCountForPcmHash(String pcmHash) {
    if (pcmHash.isEmpty) return 0;
    final audio = findAudio(pcmHash);
    if (audio == null) return 0;
    final parentHash = (audio['parent_hash'] as String?) ?? '';
    final hasValidParent =
        parentHash.isNotEmpty &&
        parentHash != pcmHash &&
        findAudio(parentHash) != null;
    final masterHash = hasValidParent ? parentHash : pcmHash;
    int count = findAudio(masterHash) != null ? 1 : 0;
    for (final a in audios) {
      if (a['pcm_hash'] != masterHash && a['parent_hash'] == masterHash) {
        count++;
      }
    }
    return count;
  }

  Map<String, dynamic> queryLibraryTracks(Map<String, dynamic> params) {
    for (final entry in params.entries) {
      if (!_allowedLibraryQueryKeys.contains(entry.key)) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Unknown parameter: '${entry.key}'.",
        );
      }
      if (entry.value == null) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Value of key '${entry.key}' cannot be null.",
        );
      }
    }

    int limit = 200;
    if (params.containsKey('limit')) {
      final raw = params['limit'];
      if (raw is! int) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Parameter 'limit' must be an integer",
        );
      }
      if (raw < 1 || raw > 2000) {
        return MockLyraStateBase.err(
          400,
          'OutOfRange',
          "Parameter 'limit' must be between 1 and 2000",
        );
      }
      limit = raw;
    }

    int offset = 0;
    if (params.containsKey('offset')) {
      final raw = params['offset'];
      if (raw is! int) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Parameter 'offset' must be an integer",
        );
      }
      if (raw < 0) {
        return MockLyraStateBase.err(
          400,
          'OutOfRange',
          "Parameter 'offset' must be >= 0",
        );
      }
      offset = raw;
    }

    String sortBy = 'title';
    if (params.containsKey('sort_by')) {
      final raw = params['sort_by'];
      if (raw is! String || !_allowedLibrarySortBy.contains(raw)) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Invalid sort_by value: '$raw'.",
        );
      }
      sortBy = raw;
    }

    String sortDir = 'asc';
    if (params.containsKey('sort_dir')) {
      final raw = params['sort_dir'];
      if (raw is! String || (raw != 'asc' && raw != 'desc')) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Invalid sort_dir value: '$raw'. Must be 'asc' or 'desc'.",
        );
      }
      sortDir = raw;
    }

    String? search;
    if (params.containsKey('search')) {
      final raw = params['search'];
      if (raw is! String || hasControlChars(raw)) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Parameter 'search' must be a single-line string",
        );
      }
      final trimmed = raw.trim();
      if (trimmed.isNotEmpty) {
        search = trimmed.toLowerCase();
      }
    }

    String? extractIdFilter(String key) {
      if (!params.containsKey(key)) return null;
      final raw = params[key];
      if (raw is! String || raw.trim().isEmpty) {
        return null;
      }
      return raw.trim();
    }

    for (final idKey in const [
      'artist_id',
      'album_id',
      'work_id',
      'tag_id',
      'playlist_id',
    ]) {
      if (params.containsKey(idKey)) {
        final raw = params[idKey];
        if (raw is! String || raw.trim().isEmpty) {
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            "Parameter '$idKey' must be a non-empty string",
          );
        }
      }
    }

    final filterArtistId = extractIdFilter('artist_id');
    final filterAlbumId = extractIdFilter('album_id');
    final filterWorkId = extractIdFilter('work_id');
    final filterTagId = extractIdFilter('tag_id');
    final filterPlaylistId = extractIdFilter('playlist_id');

    final playlistOrder = filterPlaylistId != null
        ? (playlistTracks[filterPlaylistId] ?? const <String>[])
        : null;
    final playlistIndexByTrackId = <String, int>{};
    if (playlistOrder != null) {
      for (int i = 0; i < playlistOrder.length; i++) {
        playlistIndexByTrackId.putIfAbsent(playlistOrder[i], () => i);
      }
    }

    final projections =
        <
          ({
            Map<String, dynamic> json,
            int? playlistPos,
            int? albumDisc,
            int? albumPos,
          })
        >[];

    for (final rawTrack in tracks) {
      final trackId = rawTrack['id'] as String;

      if (filterWorkId != null && rawTrack['work_id'] != filterWorkId) {
        continue;
      }
      if (filterPlaylistId != null &&
          !playlistIndexByTrackId.containsKey(trackId)) {
        continue;
      }

      final artistLinks =
          trackArtists.where((l) => l['track_id'] == trackId).toList()
            ..sort((a, b) {
              final posCmp = ((a['position'] as int?) ?? 0).compareTo(
                (b['position'] as int?) ?? 0,
              );
              if (posCmp != 0) return posCmp;
              return ((a['artist_id'] as String?) ?? '').compareTo(
                (b['artist_id'] as String?) ?? '',
              );
            });

      if (filterArtistId != null &&
          !artistLinks.any((l) => l['artist_id'] == filterArtistId)) {
        continue;
      }

      final albumLinks =
          trackAlbums.where((l) => l['track_id'] == trackId).toList()
            ..sort(compareTrackAlbumPrimary);

      Map<String, dynamic>? matchedAlbumLink;
      if (filterAlbumId != null) {
        matchedAlbumLink = albumLinks
            .where((l) => l['album_id'] == filterAlbumId)
            .firstOrNull;
        if (matchedAlbumLink == null) continue;
      } else if (rawTrack['_album_overridden'] != true &&
          albumLinks.isNotEmpty) {
        matchedAlbumLink = albumLinks.first;
      }

      final tagIds =
          entityTags
              .where((e) => e['entity_id'] == trackId)
              .map((e) => e['tag_id'] ?? '')
              .where((id) => id.isNotEmpty)
              .toSet()
              .toList()
            ..sort();

      if (filterTagId != null && !tagIds.contains(filterTagId)) {
        continue;
      }

      final anchorAlbumId = matchedAlbumLink?['album_id'] as String?;
      final anchorTrackNumber = matchedAlbumLink?['position'] as int?;
      final anchorDiscNumber = matchedAlbumLink?['disc_number'] as int?;
      final hydrated = hydrateTrack(
        rawTrack,
        anchorAlbumId: anchorAlbumId,
        anchorTrackNumber: anchorTrackNumber,
        anchorDiscNumber: anchorDiscNumber,
        hasAnchorDisc: matchedAlbumLink != null,
      );

      final artistsArr = <Map<String, dynamic>>[];
      for (final link in artistLinks) {
        final aid = (link['artist_id'] as String?) ?? '';
        final artist = findById(artists, aid);
        if (artist == null) continue;
        artistsArr.add({
          'artist_id': aid,
          'name': artist['name'] as String? ?? '',
          'role': link['role'],
          'position': link['position'],
        });
      }

      if (search != null) {
        final matchesTitle = ((hydrated['title'] as String?) ?? '')
            .toLowerCase()
            .contains(search);
        final matchesWork = ((hydrated['work_title'] as String?) ?? '')
            .toLowerCase()
            .contains(search);
        final matchesArtist =
            ((hydrated['artist_name'] as String?) ?? '').toLowerCase().contains(
              search,
            ) ||
            artistsArr.any(
              (a) => ((a['name'] as String?) ?? '').toLowerCase().contains(
                search!,
              ),
            );
        final matchesAlbum = ((hydrated['album_title'] as String?) ?? '')
            .toLowerCase()
            .contains(search);
        final matchesIsrc = ((hydrated['isrc'] as String?) ?? '')
            .toLowerCase()
            .contains(search);
        if (!matchesTitle &&
            !matchesWork &&
            !matchesArtist &&
            !matchesAlbum &&
            !matchesIsrc) {
          continue;
        }
      }

      final pcmHash = (hydrated['pcm_hash'] as String?) ?? '';
      final itemJson = <String, dynamic>{
        ...hydrated,
        'album_id': anchorAlbumId,
        'created_at': rawTrack['created_at'],
        'updated_at': rawTrack['updated_at'],
        'version_count': _audioVersionCountForPcmHash(pcmHash),
        'artists': artistsArr,
        'tag_ids': tagIds,
      };

      projections.add((
        json: itemJson,
        playlistPos: playlistIndexByTrackId[trackId],
        albumDisc: matchedAlbumLink != null ? (anchorDiscNumber ?? 1) : null,
        albumPos: matchedAlbumLink != null ? anchorTrackNumber : null,
      ));
    }

    int compareNullable<T extends Comparable<Object>>(
      T? a,
      T? b, {
      required bool desc,
    }) {
      if (a == null && b == null) return 0;
      if (a == null) return 1; // NULLs always sort LAST
      if (b == null) return -1;
      final cmp = a.compareTo(b);
      return desc ? -cmp : cmp;
    }

    final isDesc = sortDir == 'desc';
    projections.sort((a, b) {
      int cmp = 0;
      switch (sortBy) {
        case 'title':
          cmp = compareNullable(
            (a.json['title'] as String?)?.toLowerCase(),
            (b.json['title'] as String?)?.toLowerCase(),
            desc: isDesc,
          );
          break;
        case 'artist':
          cmp = compareNullable(
            (a.json['artist_name'] as String?)?.toLowerCase(),
            (b.json['artist_name'] as String?)?.toLowerCase(),
            desc: isDesc,
          );
          break;
        case 'album':
          cmp = compareNullable(
            (a.json['album_title'] as String?)?.toLowerCase(),
            (b.json['album_title'] as String?)?.toLowerCase(),
            desc: isDesc,
          );
          break;
        case 'duration':
          cmp = compareNullable(
            a.json['duration'] as int?,
            b.json['duration'] as int?,
            desc: isDesc,
          );
          break;
        case 'year':
          cmp = compareNullable(
            a.json['recording_year'] as int?,
            b.json['recording_year'] as int?,
            desc: isDesc,
          );
          break;
        case 'created_at':
          cmp = compareNullable(
            a.json['created_at'] as String?,
            b.json['created_at'] as String?,
            desc: isDesc,
          );
          break;
        case 'updated_at':
          cmp = compareNullable(
            a.json['updated_at'] as String?,
            b.json['updated_at'] as String?,
            desc: isDesc,
          );
          break;
        case 'position':
          if (filterPlaylistId != null) {
            cmp = compareNullable(a.playlistPos, b.playlistPos, desc: isDesc);
          } else {
            cmp = compareNullable(a.albumDisc, b.albumDisc, desc: isDesc);
            if (cmp == 0) {
              cmp = compareNullable(a.albumPos, b.albumPos, desc: isDesc);
            }
          }
          break;
        case 'sample_rate':
          cmp = compareNullable(
            a.json['sample_rate'] as int?,
            b.json['sample_rate'] as int?,
            desc: isDesc,
          );
          break;
        case 'bit_depth':
          cmp = compareNullable(
            a.json['bit_depth'] as int?,
            b.json['bit_depth'] as int?,
            desc: isDesc,
          );
          break;
      }
      if (cmp != 0) return cmp;
      return ((a.json['id'] as String?) ?? '').compareTo(
        (b.json['id'] as String?) ?? '',
      );
    });

    final totalCount = projections.length;
    final start = offset.clamp(0, totalCount);
    final end = math.min(start + limit, totalCount);
    final slice = start < end
        ? projections.sublist(start, end).map((e) => cloneMap(e.json)).toList()
        : <Map<String, dynamic>>[];

    return MockLyraStateBase.ok({
      'items': slice,
      'total_count': totalCount,
      'offset': offset,
      'limit': limit,
    });
  }

  // ---------------------------------------------------------------------------
  // Domain: Playlists & Playlist_Track
  // ---------------------------------------------------------------------------

  Map<String, dynamic> listPlaylists(Map<String, dynamic> params) {
    final errRes = validatePagination(params);
    if (errRes != null) return errRes;
    final p = extractPagination(params);

    var hydrated = playlists.map(hydratePlaylist).toList();
    if (p.search != null) {
      final q = p.search!.toLowerCase();
      hydrated = hydrated.where((pl) {
        return ((pl['title'] as String?) ?? '').toLowerCase().contains(q) ||
            ((pl['description'] as String?) ?? '').toLowerCase().contains(q);
      }).toList();
    }
    return MockLyraStateBase.ok(paginate(hydrated, p.offset, p.limit));
  }

  Map<String, dynamic> getPlaylist(Map<String, dynamic> params) {
    final idRes = reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final pl = findById(playlists, idRes.value!);
    if (pl == null) {
      return MockLyraStateBase.err(
        404,
        'PlaylistNotFound',
        'Playlist not found: ${idRes.value}',
      );
    }
    return MockLyraStateBase.ok(hydratePlaylist(pl));
  }

  Map<String, dynamic> getPlaylistsByTitle(Map<String, dynamic> params) {
    final titleRes = reqString(params, 'title');
    if (titleRes.error != null) return titleRes.error!;
    final q = titleRes.value!.toLowerCase();
    final matches = playlists
        .where((p) => ((p['title'] as String?) ?? '').toLowerCase().contains(q))
        .map(hydratePlaylist)
        .toList();
    return MockLyraStateBase.ok(matches);
  }

  Map<String, dynamic> createPlaylist(Map<String, dynamic> params) {
    final titleRes = reqString(params, 'title');
    if (titleRes.error != null) return titleRes.error!;
    final idOpt = optString(params, 'id');
    if (idOpt.error != null) return idOpt.error!;
    final descOpt = optString(params, 'description');
    if (descOpt.error != null) return descOpt.error!;

    final trackIds = <String>[];
    if (params.containsKey('track_ids') && params['track_ids'] != null) {
      final rawTrackIds = params['track_ids'];
      if (rawTrackIds is! List) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Parameter 'track_ids' must be an array of strings",
        );
      }
      for (final item in rawTrackIds) {
        if (item is! String || item.trim().isEmpty) {
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            "All entries in 'track_ids' must be non-empty strings",
          );
        }
        trackIds.add(item.trim());
      }
    }

    final id = (idOpt.value != null && idOpt.value!.isNotEmpty)
        ? idOpt.value!
        : nextId('pl');
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final record = <String, dynamic>{
      'id': id,
      'title': titleRes.value!,
      'description': descOpt.value,
      'created_at': nowIso,
      'updated_at': nowIso,
    };
    playlists.insert(0, record);
    playlistTracks[id] = trackIds;
    return MockLyraStateBase.ok(
      hydratePlaylist(record),
      code: 201,
      message: 'Create Playlist success.',
    );
  }

  Map<String, dynamic> updatePlaylist(Map<String, dynamic> params) {
    final idRes = reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final titleOpt = optString(params, 'title', allowEmpty: false);
    if (titleOpt.error != null) return titleOpt.error!;
    final descOpt = optString(params, 'description');
    if (descOpt.error != null) return descOpt.error!;

    final pl = findById(playlists, idRes.value!);
    if (pl == null) {
      return MockLyraStateBase.err(
        404,
        'PlaylistNotFound',
        'Playlist not found: ${idRes.value}',
      );
    }
    bool updated = false;
    if (params.containsKey('title') && params['title'] != null) {
      pl['title'] = titleOpt.value;
      updated = true;
    }
    if (params.containsKey('description') && params['description'] != null) {
      pl['description'] = descOpt.value;
      updated = true;
    }
    if (!updated) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        'No update fields provided',
      );
    }
    pl['updated_at'] = DateTime.now().toUtc().toIso8601String();
    return MockLyraStateBase.ok(
      hydratePlaylist(pl),
      message: 'Update Playlist success.',
    );
  }

  ({String? id, Map<String, dynamic>? error}) _extractPlaylistIdOrAlias(
    Map<String, dynamic> params,
  ) => extractEntityIdOrAlias(
    params,
    aliasKey: 'playlist_id',
    entityLabel: 'playlist',
  );

  Map<String, dynamic> deletePlaylist(Map<String, dynamic> params) {
    final targetRes = _extractPlaylistIdOrAlias(params);
    if (targetRes.error != null) return targetRes.error!;
    final targetId = targetRes.id!;
    final idx = playlists.indexWhere((p) => p['id'] == targetId);
    if (idx < 0) {
      return MockLyraStateBase.err(
        404,
        'PlaylistNotFound',
        'Playlist not found: $targetId',
      );
    }
    playlists.removeAt(idx);
    playlistTracks.remove(targetId);
    entityTags.removeWhere((e) => e['entity_id'] == targetId);
    entityImages.removeWhere((e) => e['entity_id'] == targetId);
    entityTexts.removeWhere((e) => e['entity_id'] == targetId);
    return MockLyraStateBase.ok({
      'id': targetId,
    }, message: 'Delete Playlist success.');
  }

  Map<String, dynamic> addPlaylistTrack(Map<String, dynamic> params) {
    final plRes = reqString(params, 'playlist_id');
    if (plRes.error != null) return plRes.error!;
    final trackRes = reqString(params, 'track_id');
    if (trackRes.error != null) return trackRes.error!;
    final posOpt = optInt(params, 'position');
    if (posOpt.error != null) return posOpt.error!;

    final playlistId = plRes.value!;
    final trackId = trackRes.value!;
    final pl = findById(playlists, playlistId);
    if (pl == null) {
      return MockLyraStateBase.err(
        404,
        'PlaylistNotFound',
        'Playlist not found: $playlistId',
      );
    }
    if (findById(tracks, trackId) == null) {
      return MockLyraStateBase.err(
        404,
        'TrackNotFound',
        'Track not found: $trackId',
      );
    }
    final list = playlistTracks.putIfAbsent(playlistId, () => <String>[]);
    if (!list.contains(trackId)) {
      final pos = posOpt.value;
      if (pos != null && pos >= 0 && pos <= list.length) {
        list.insert(pos, trackId);
      } else {
        list.add(trackId);
      }
      pl['updated_at'] = DateTime.now().toUtc().toIso8601String();
    }
    return MockLyraStateBase.ok(
      {'playlist_id': playlistId, 'track_id': trackId},
      code: 201,
      message: 'Add PlaylistTrack success.',
    );
  }

  Map<String, dynamic> removePlaylistTrack(Map<String, dynamic> params) {
    final plRes = reqString(params, 'playlist_id');
    if (plRes.error != null) return plRes.error!;
    final trackRes = reqString(params, 'track_id');
    if (trackRes.error != null) return trackRes.error!;

    final playlistId = plRes.value!;
    final trackId = trackRes.value!;
    final pl = findById(playlists, playlistId);
    if (pl == null) {
      return MockLyraStateBase.err(
        404,
        'PlaylistNotFound',
        'Playlist not found: $playlistId',
      );
    }
    final list = playlistTracks[playlistId] ?? <String>[];
    final removed = list.remove(trackId);
    if (!removed) {
      return MockLyraStateBase.err(
        404,
        'RelationNotFound',
        'Track $trackId not in playlist $playlistId',
      );
    }
    pl['updated_at'] = DateTime.now().toUtc().toIso8601String();
    return MockLyraStateBase.ok({
      'playlist_id': playlistId,
      'track_id': trackId,
    }, message: 'Remove PlaylistTrack success.');
  }

  Map<String, dynamic> getPlaylistTracks(Map<String, dynamic> params) {
    final targetRes = _extractPlaylistIdOrAlias(params);
    if (targetRes.error != null) return targetRes.error!;
    return MockLyraStateBase.ok(
      List<String>.from(playlistTracks[targetRes.id!] ?? const <String>[]),
    );
  }

  Map<String, dynamic> reorderPlaylistTracks(Map<String, dynamic> params) {
    final plRes = reqString(params, 'playlist_id');
    if (plRes.error != null) return plRes.error!;
    if (!params.containsKey('old_index') || !params.containsKey('new_index')) {
      return MockLyraStateBase.err(
        400,
        'MissingParameter',
        "Missing required parameters 'old_index' and 'new_index'",
      );
    }
    final oldIndex = params['old_index'];
    final newIndex = params['new_index'];
    if (oldIndex is! int || newIndex is! int) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "'old_index' and 'new_index' must be integers",
      );
    }
    final playlistId = plRes.value!;
    final pl = findById(playlists, playlistId);
    if (pl == null) {
      return MockLyraStateBase.err(
        404,
        'PlaylistNotFound',
        'Playlist not found: $playlistId',
      );
    }
    final list = playlistTracks[playlistId] ?? <String>[];
    if (list.isEmpty ||
        oldIndex < 0 ||
        newIndex < 0 ||
        oldIndex >= list.length ||
        newIndex >= list.length) {
      return MockLyraStateBase.err(400, 'OutOfRange', 'Index out of range.');
    }
    if (oldIndex != newIndex) {
      final moved = list.removeAt(oldIndex);
      list.insert(newIndex, moved);
      pl['updated_at'] = DateTime.now().toUtc().toIso8601String();
    }
    return MockLyraStateBase.ok({
      'playlist_id': playlistId,
      'track_ids': List<String>.from(list),
    }, message: 'Reorder PlaylistTracks success.');
  }
}
