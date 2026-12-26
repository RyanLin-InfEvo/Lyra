// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:ui/core/utils/unicode_normalizer.dart' as unicode_norm;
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
        return ((a['name'] as String?) ?? '').toLowerCase().contains(q);
      }).toList();
    }
    return MockLyraStateBase.ok(paginate(filtered, p.offset, p.limit));
  }

  Map<String, dynamic> getArtist(Map<String, dynamic> params) {
    final idRes = reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final idUuidErr = validateStrictUuid(idRes.value!, 'id');
    if (idUuidErr != null) return idUuidErr;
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
    if (!params.containsKey('name') || params['name'] == null) {
      return MockLyraStateBase.err(
        400,
        'MissingParameter',
        "Missing required parameter 'name'",
      );
    }
    final rawName = params['name'];
    if (rawName is! String) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Parameter 'name' must be a string",
      );
    }
    if (rawName.isEmpty) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Value of key 'name' should not be empty.",
      );
    }
    final nameLineErr = validateSingleLineString(rawName, 'name');
    if (nameLineErr != null) return nameLineErr;
    final trimmedName = unicode_norm.trimUnicodeWhitespace(rawName);
    if (trimmedName.isEmpty || normalizeArtistName(trimmedName).isEmpty) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Value of key 'name' must not be whitespace-only.",
      );
    }
    final matches =
        artists
            .where((a) => ((a['name'] as String?) ?? '') == trimmedName)
            .map(cloneMap)
            .toList()
          ..sort(
            (a, b) => ((a['id'] as String?) ?? '').compareTo(
              (b['id'] as String?) ?? '',
            ),
          );
    return MockLyraStateBase.ok(matches);
  }

  Map<String, dynamic> createArtist(Map<String, dynamic> params) {
    final nameRes = reqString(params, 'name');
    if (nameRes.error != null) return nameRes.error!;
    final rawName = nameRes.value!;
    final nameLineErr = validateSingleLineString(rawName, 'name');
    if (nameLineErr != null) return nameLineErr;
    final trimmedName = unicode_norm.trimUnicodeWhitespace(rawName);
    if (trimmedName.isEmpty || normalizeArtistName(trimmedName).isEmpty) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Value of key 'name' must not be whitespace-only.",
      );
    }
    final trimmedExternalIds = <String, String>{};
    for (final k in ['musicbrainz_id', 'spotify_id', 'ytm_id']) {
      final r = optString(params, k, rejectNull: true);
      if (r.error != null) return r.error!;
      if (r.value != null) {
        if (r.value!.isEmpty) {
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            "Value of key '$k' should not be empty.",
          );
        }
        final lineErr = validateSingleLineString(r.value!, k);
        if (lineErr != null) return lineErr;
        final trimmed = unicode_norm.trimUnicodeWhitespace(r.value!);
        if (trimmed.isEmpty) {
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            "Value of key '$k' must not be whitespace-only.",
          );
        }
        trimmedExternalIds[k] = trimmed;
      }
    }
    final id = nextId('art');
    final record = <String, dynamic>{
      'id': id,
      'name': trimmedName,
      'musicbrainz_id': trimmedExternalIds['musicbrainz_id'],
      'spotify_id': trimmedExternalIds['spotify_id'],
      'ytm_id': trimmedExternalIds['ytm_id'],
      'created_at': DateTime.now().toUtc().toIso8601String(),
    };
    artists.add(record);
    return MockLyraStateBase.ok(
      {'id': id, 'name': trimmedName},
      code: 201,
      message: 'Create Artist success.',
    );
  }

  Map<String, dynamic> updateArtist(Map<String, dynamic> params) {
    final idRes = reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final idUuidErr = validateStrictUuid(idRes.value!, 'id');
    if (idUuidErr != null) return idUuidErr;
    final nameOpt = optString(
      params,
      'name',
      allowEmpty: false,
      rejectNull: true,
    );
    if (nameOpt.error != null) return nameOpt.error!;
    String? trimmedName;
    if (nameOpt.value != null) {
      final nameLineErr = validateSingleLineString(nameOpt.value!, 'name');
      if (nameLineErr != null) return nameLineErr;
      final candidate = unicode_norm.trimUnicodeWhitespace(nameOpt.value!);
      if (candidate.isEmpty || normalizeArtistName(candidate).isEmpty) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Value of key 'name' must not be whitespace-only.",
        );
      }
      trimmedName = candidate;
    }
    final trimmedExternalIds = <String, String>{};
    for (final k in ['musicbrainz_id', 'spotify_id', 'ytm_id']) {
      final r = optString(params, k, rejectNull: true);
      if (r.error != null) return r.error!;
      if (r.value != null) {
        if (r.value!.isEmpty) {
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            "Value of key '$k' should not be empty.",
          );
        }
        final lineErr = validateSingleLineString(r.value!, k);
        if (lineErr != null) return lineErr;
        final trimmed = unicode_norm.trimUnicodeWhitespace(r.value!);
        if (trimmed.isEmpty) {
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            "Value of key '$k' must not be whitespace-only.",
          );
        }
        trimmedExternalIds[k] = trimmed;
      }
    }
    const editableKeys = [
      'name',
      'musicbrainz_id',
      'spotify_id',
      'ytm_id',
    ];
    if (!editableKeys.any((k) => params.containsKey(k) && params[k] != null)) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        'No fields provided to update.',
      );
    }
    final artist = findById(artists, idRes.value!);
    if (artist == null) {
      return MockLyraStateBase.err(
        404,
        'ArtistNotFound',
        'Artist not found: ${idRes.value}',
      );
    }
    for (final k in editableKeys) {
      if (params.containsKey(k) && params[k] != null) {
        artist[k] = k == 'name' ? trimmedName! : trimmedExternalIds[k]!;
      }
    }
    artist['updated_at'] = DateTime.now().toUtc().toIso8601String();
    if (params.containsKey('name') && trimmedName != null) {
      final normalizedName = normalizeArtistName(trimmedName);
      artistAliases.removeWhere(
        (a) =>
            a['artist_id'] == idRes.value! &&
            a['alias_normalized'] == normalizedName,
      );
    }
    return MockLyraStateBase.ok(
      {'id': idRes.value!},
      message: 'Update Artist success.',
    );
  }

  Map<String, dynamic> deleteArtist(Map<String, dynamic> params) {
    final targetRes = extractEntityIdOrAlias(
      params,
      aliasKey: 'artist_id',
      entityLabel: 'artist',
      validateUuid: true,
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
    final affectedTrackIds = trackArtists
        .where((l) => l['artist_id'] == targetId)
        .map((l) => l['track_id'] as String)
        .toSet();
    artists.removeAt(idx);
    trackArtists.removeWhere((l) => l['artist_id'] == targetId);
    for (final tid in affectedTrackIds) {
      syncTrackArtistSummary(tid);
    }
    entityTags.removeWhere((e) => e['entity_id'] == targetId);
    entityImages.removeWhere((e) => e['entity_id'] == targetId);
    entityTexts.removeWhere((e) => e['entity_id'] == targetId);
    artistAliases.removeWhere((a) => a['artist_id'] == targetId);
    return MockLyraStateBase.ok({
      'id': targetId,
    }, message: 'Delete Artist success.');
  }

  Map<String, dynamic> getArtistTracks(Map<String, dynamic> params) {
    final idRes = reqString(params, 'artist_id');
    if (idRes.error != null) return idRes.error!;
    final artistId = idRes.value!;
    final artistUuidErr = validateStrictUuid(artistId, 'artist_id');
    if (artistUuidErr != null) return artistUuidErr;
    final artist = findById(artists, artistId);
    if (artist == null) {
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
    final artistUuidErr = validateStrictUuid(artistId, 'artist_id');
    if (artistUuidErr != null) return artistUuidErr;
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
    final albumUuidErr = validateStrictUuid(albumId, 'album_id');
    if (albumUuidErr != null) return albumUuidErr;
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

  // ---------------------------------------------------------------------------
  // Phase 2: Multi-Artist Credits & Artist Governance
  // ---------------------------------------------------------------------------

  Map<String, dynamic> getTrackArtists(Map<String, dynamic> params) {
    final trackRes = reqString(params, 'track_id');
    if (trackRes.error != null) return trackRes.error!;
    final trackId = trackRes.value!;
    final trackUuidErr = validateStrictUuid(trackId, 'track_id');
    if (trackUuidErr != null) return trackUuidErr;
    if (findById(tracks, trackId) == null) {
      return MockLyraStateBase.err(
        404,
        'TrackNotFound',
        'Track not found: $trackId',
      );
    }
    return MockLyraStateBase.ok({
      'track_id': trackId,
      'artists': orderedTrackArtistEntries(trackId),
    });
  }

  Map<String, dynamic> setTrackArtists(Map<String, dynamic> params) {
    final trackRes = reqString(params, 'track_id');
    if (trackRes.error != null) return trackRes.error!;
    final trackId = trackRes.value!;
    final trackUuidErr = validateStrictUuid(trackId, 'track_id');
    if (trackUuidErr != null) return trackUuidErr;
    final rawArtists = params['artists'];
    if (rawArtists == null) {
      return MockLyraStateBase.err(
        400,
        'MissingParameter',
        "Missing required parameter 'artists'",
      );
    }
    if (rawArtists is! List) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Parameter 'artists' must be an array",
      );
    }
    if (rawArtists.length > MockLyraStateBase.maxTrackArtists) {
      return MockLyraStateBase.err(
        400,
        'OutOfRange',
        "Value of key 'artists' exceeds maximum allowed count of ${MockLyraStateBase.maxTrackArtists}.",
      );
    }

    // Validate all parameter schemas/types/domains/ranges before any DB lookups
    // (fail-fast 400 before 404, matching C++ Core).
    final parsedEntries =
        <({String? artistId, String? name, String role, int? position})>[];
    for (var i = 0; i < rawArtists.length; i++) {
      final item = rawArtists[i];
      if (item is! Map) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "'artists[$i]' must be a JSON object.",
        );
      }
      final map = item.map((k, v) => MapEntry(k.toString(), v));
      final roleRes = reqString(map, 'role');
      if (roleRes.error != null) return roleRes.error!;
      final role = roleRes.value!;
      if (!MockLyraSeed.allowedArtistRoles.contains(role)) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Invalid artist role at 'artists[$i].role': $role",
        );
      }

      String? artistId;
      if (map.containsKey('artist_id')) {
        final rawId = map['artist_id'];
        if (rawId is! String || rawId.trim().isEmpty) {
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            "'artists[$i].artist_id' must be a valid non-empty string.",
          );
        }
        artistId = rawId;
        final artistUuidErr = validateStrictUuid(
          artistId,
          'artists[$i].artist_id',
        );
        if (artistUuidErr != null) return artistUuidErr;
      }

      String? name;
      if (map.containsKey('name')) {
        final rawName = map['name'];
        if (rawName is! String) {
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            "'artists[$i].name' must be a non-empty string.",
          );
        }
        final nameSingleLineErr = validateSingleLineString(
          rawName,
          'artists[$i].name',
        );
        if (nameSingleLineErr != null) return nameSingleLineErr;
        if (normalizeArtistName(rawName).isEmpty) {
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            "'artists[$i].name' must not be whitespace-only.",
          );
        }
        name = rawName.trim();
      }

      if (artistId == null && name == null) {
        return MockLyraStateBase.err(
          400,
          'MissingParameter',
          "'artists[$i]' must provide 'artist_id' or 'name'.",
        );
      }
      if (artistId != null && name != null) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "'artists[$i]' must not specify both 'artist_id' and 'name'.",
        );
      }

      int? position;
      if (map.containsKey('position')) {
        final posOpt = optInt(map, 'position', rejectNull: true);
        if (posOpt.error != null) return posOpt.error!;
        if (posOpt.value != null) {
          if (posOpt.value! < 0 || posOpt.value! > MockLyraStateBase.maxInt32) {
            return MockLyraStateBase.err(
              400,
              'OutOfRange',
              posOpt.value! > MockLyraStateBase.maxInt32
                  ? "'artists[$i].position' must be <= ${MockLyraStateBase.maxInt32}."
                  : "'artists[$i].position' must be >= 0.",
            );
          }
          position = posOpt.value;
        }
      }

      parsedEntries.add((
        artistId: artistId,
        name: name,
        role: role,
        position: position,
      ));
    }

    // DB existence lookups after all schema/type validation passes.
    if (findById(tracks, trackId) == null) {
      return MockLyraStateBase.err(
        404,
        'TrackNotFound',
        'Track not found: $trackId',
      );
    }
    for (final entry in parsedEntries) {
      if (entry.artistId != null &&
          findById(artists, entry.artistId!) == null) {
        return MockLyraStateBase.err(
          404,
          'ArtistNotFound',
          'Artist not found: ${entry.artistId}',
        );
      }
    }

    // Deduplicate by resolved artist_id keeping highest role priority
    // (lowest weight; on tie, lowest position). Snapshot artists for rollback
    // if a later entry triggers 409 Conflict.
    final snapArtists = cloneListOfMaps(artists);
    final deduped = <String, ({String role, int? position})>{};
    for (final entry in parsedEntries) {
      final String resolvedId;
      if (entry.artistId != null) {
        resolvedId = entry.artistId!;
      } else {
        final resolved = resolveOrCreateArtistByName(entry.name!);
        if (resolved.error != null) {
          artists = snapArtists;
          return resolved.error!;
        }
        resolvedId = resolved.artist!['id'] as String;
      }
      final existing = deduped[resolvedId];
      if (existing == null) {
        deduped[resolvedId] = (role: entry.role, position: entry.position);
      } else {
        final newW = MockLyraSeed.artistRoleWeight(entry.role);
        final oldW = MockLyraSeed.artistRoleWeight(existing.role);
        if (newW < oldW) {
          deduped[resolvedId] = (role: entry.role, position: entry.position);
        } else if (newW == oldW) {
          final newPos = entry.position;
          final oldPos = existing.position;
          if (newPos != null && (oldPos == null || newPos < oldPos)) {
            deduped[resolvedId] = (role: entry.role, position: newPos);
          }
        }
      }
    }

    trackArtists.removeWhere((l) => l['track_id'] == trackId);
    for (final kv in deduped.entries) {
      trackArtists.add({
        'track_id': trackId,
        'artist_id': kv.key,
        'role': kv.value.role,
        if (kv.value.position != null) 'position': kv.value.position,
      });
    }
    syncTrackArtistSummary(trackId);

    return MockLyraStateBase.ok({
      'track_id': trackId,
      'artists': orderedTrackArtistEntries(trackId),
    });
  }

  Map<String, dynamic> _hydrateAlias(Map<String, dynamic> raw) {
    final artist = findById(artists, (raw['artist_id'] as String?) ?? '');
    return {
      'id': raw['id'],
      'artist_id': raw['artist_id'],
      'artist_name': (artist?['name'] as String?) ?? '',
      'alias_name': raw['alias_name'],
      'alias_normalized': raw['alias_normalized'],
      'source': raw['source'],
      'created_at': raw['created_at'],
    };
  }

  Map<String, dynamic> listArtistAliases(Map<String, dynamic> params) {
    final artistIdOpt = optString(
      params,
      'artist_id',
      allowEmpty: false,
      rejectNull: true,
    );
    if (artistIdOpt.error != null) return artistIdOpt.error!;
    final artistId = artistIdOpt.value;
    if (artistId != null) {
      final uuidErr = validateStrictUuid(artistId, 'artist_id');
      if (uuidErr != null) return uuidErr;
    }
    if (artistId != null && findById(artists, artistId) == null) {
      return MockLyraStateBase.err(
        404,
        'ArtistNotFound',
        'Artist not found: $artistId',
      );
    }
    final filtered =
        artistAliases
            .where((a) => artistId == null || a['artist_id'] == artistId)
            .map(_hydrateAlias)
            .toList()
          ..sort((a, b) {
            final artistCmp = ((a['artist_name'] as String?) ?? '').compareTo(
              (b['artist_name'] as String?) ?? '',
            );
            if (artistCmp != 0) return artistCmp;
            final aliasCmp = ((a['alias_name'] as String?) ?? '').compareTo(
              (b['alias_name'] as String?) ?? '',
            );
            if (aliasCmp != 0) return aliasCmp;
            return ((a['id'] as String?) ?? '').compareTo(
              (b['id'] as String?) ?? '',
            );
          });
    return MockLyraStateBase.ok({'aliases': filtered});
  }

  Map<String, dynamic> addArtistAlias(Map<String, dynamic> params) {
    final artistRes = reqString(params, 'artist_id');
    if (artistRes.error != null) return artistRes.error!;
    final artistId = artistRes.value!;
    final artistUuidErr = validateStrictUuid(artistId, 'artist_id');
    if (artistUuidErr != null) return artistUuidErr;
    final aliasRes = reqString(params, 'alias_name');
    if (aliasRes.error != null) return aliasRes.error!;
    final rawAliasName = params['alias_name'] as String;
    final aliasLineErr = validateSingleLineString(rawAliasName, 'alias_name');
    if (aliasLineErr != null) return aliasLineErr;
    final aliasName = aliasRes.value!.trim();
    final normalized = normalizeArtistName(aliasName);
    if (aliasName.isEmpty || normalized.isEmpty) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Value of key 'alias_name' must not be whitespace-only.",
      );
    }
    final sourceOpt = optString(
      params,
      'source',
      allowEmpty: false,
      rejectNull: true,
    );
    if (sourceOpt.error != null) return sourceOpt.error!;
    final source = sourceOpt.value ?? 'manual';
    if (!MockLyraSeed.allowedAliasSources.contains(source)) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Invalid alias source '$source'.",
      );
    }

    final artist = findById(artists, artistId);
    if (artist == null) {
      return MockLyraStateBase.err(
        404,
        'ArtistNotFound',
        'Artist not found: $artistId',
      );
    }

    if (normalized == normalizeArtistName((artist['name'] as String?) ?? '')) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        'Alias name must not match canonical artist name.',
      );
    }
    final duplicate = artistAliases.any(
      (a) => a['artist_id'] == artistId && a['alias_normalized'] == normalized,
    );
    if (duplicate) {
      return MockLyraStateBase.err(
        409,
        'Conflict',
        'Alias already exists for artist $artistId: $aliasName',
      );
    }

    final nowIso = DateTime.now().toUtc().toIso8601String();
    final record = <String, dynamic>{
      'id': nextId('alias'),
      'artist_id': artistId,
      'alias_name': aliasName,
      'alias_normalized': normalized,
      'source': source,
      'created_at': nowIso,
    };
    artistAliases.add(record);
    artist['updated_at'] = nowIso;
    return MockLyraStateBase.ok(
      _hydrateAlias(record),
      code: 201,
      message: 'Add Artist_Alias success.',
    );
  }

  Map<String, dynamic> removeArtistAlias(Map<String, dynamic> params) {
    final aliasRes = reqString(params, 'alias_id');
    if (aliasRes.error != null) return aliasRes.error!;
    final aliasId = aliasRes.value!;
    final aliasUuidErr = validateStrictUuid(aliasId, 'alias_id');
    if (aliasUuidErr != null) return aliasUuidErr;
    final idx = artistAliases.indexWhere((a) => a['id'] == aliasId);
    if (idx < 0) {
      return MockLyraStateBase.err(
        404,
        'NotFound',
        'Artist_Alias not found: $aliasId',
      );
    }
    final removed = artistAliases.removeAt(idx);
    final parentArtistId = removed['artist_id'] as String?;
    if (parentArtistId != null) {
      final parentArtist = findById(artists, parentArtistId);
      if (parentArtist != null) {
        parentArtist['updated_at'] = DateTime.now().toUtc().toIso8601String();
      }
    }
    return MockLyraStateBase.ok({
      'alias_id': aliasId,
    }, message: 'Remove Artist_Alias success.');
  }

  Map<String, dynamic> resolveArtistName(Map<String, dynamic> params) {
    final nameRes = reqString(params, 'name');
    if (nameRes.error != null) return nameRes.error!;
    final rawName = params['name'] as String;
    final nameLineErr = validateSingleLineString(rawName, 'name');
    if (nameLineErr != null) return nameLineErr;
    final trimmed = nameRes.value!.trim();
    final normalized = normalizeArtistName(trimmed);
    if (trimmed.isEmpty || normalized.isEmpty) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Value of key 'name' must not be whitespace-only.",
      );
    }
    final matches = <Map<String, dynamic>>[];
    final seenArtistIds = <String>{};

    // Canonical matches first (ORDER BY name ASC, id ASC)
    final canonicalMatches = <Map<String, dynamic>>[];
    for (final artist in artists) {
      final canonicalName = (artist['name'] as String?) ?? '';
      if (normalizeArtistName(canonicalName) == normalized) {
        final id = artist['id'] as String;
        if (seenArtistIds.add(id)) {
          canonicalMatches.add({
            'artist_id': id,
            'name': canonicalName,
            'matched_via': 'canonical',
          });
        }
      }
    }
    canonicalMatches.sort((a, b) {
      final nameCmp = ((a['name'] as String?) ?? '').compareTo(
        (b['name'] as String?) ?? '',
      );
      if (nameCmp != 0) return nameCmp;
      return ((a['artist_id'] as String?) ?? '').compareTo(
        (b['artist_id'] as String?) ?? '',
      );
    });
    matches.addAll(canonicalMatches);

    // Alias matches (ORDER BY a.name ASC, aa.artist_id ASC)
    final aliasMatches = <Map<String, dynamic>>[];
    for (final alias in artistAliases) {
      if (alias['alias_normalized'] == normalized) {
        final id = alias['artist_id'] as String;
        final artist = findById(artists, id);
        if (artist != null) {
          aliasMatches.add({
            'artist_id': id,
            'name': (artist['name'] as String?) ?? '',
            'matched_via': 'alias',
            'alias_name': alias['alias_name'],
          });
        }
      }
    }
    aliasMatches.sort((a, b) {
      final nameCmp = ((a['name'] as String?) ?? '').compareTo(
        (b['name'] as String?) ?? '',
      );
      if (nameCmp != 0) return nameCmp;
      return ((a['artist_id'] as String?) ?? '').compareTo(
        (b['artist_id'] as String?) ?? '',
      );
    });
    for (final m in aliasMatches) {
      if (seenArtistIds.add(m['artist_id'] as String)) {
        matches.add(m);
      }
    }

    return MockLyraStateBase.ok({'normalized': normalized, 'matches': matches});
  }

  ({
    String? targetId,
    List<String>? sourceIds,
    bool recordAliases,
    bool preferTargetRole,
    Map<String, dynamic>? error,
  })
  _validateMergeArgs(Map<String, dynamic> params) {
    ({
      String? targetId,
      List<String>? sourceIds,
      bool recordAliases,
      bool preferTargetRole,
      Map<String, dynamic>? error,
    })
    fail(Map<String, dynamic> err) => (
      targetId: null,
      sourceIds: null,
      recordAliases: true,
      preferTargetRole: true,
      error: err,
    );

    final targetRes = reqString(params, 'target_artist_id');
    if (targetRes.error != null) return fail(targetRes.error!);
    final targetId = targetRes.value!;
    final targetUuidErr = validateStrictUuid(targetId, 'target_artist_id');
    if (targetUuidErr != null) return fail(targetUuidErr);

    final rawSources = params['source_artist_ids'];
    if (rawSources == null) {
      return fail(
        MockLyraStateBase.err(
          400,
          'MissingParameter',
          "Missing required parameter 'source_artist_ids'",
        ),
      );
    }
    if (rawSources is! List || rawSources.isEmpty) {
      return fail(
        MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Value of key 'source_artist_ids' must be a non-empty array.",
        ),
      );
    }
    if (rawSources.length > MockLyraStateBase.maxMergeSources) {
      return fail(
        MockLyraStateBase.err(
          400,
          'OutOfRange',
          "Value of key 'source_artist_ids' exceeds maximum allowed count of ${MockLyraStateBase.maxMergeSources}.",
        ),
      );
    }
    final sourceIds = <String>[];
    final seen = <String>{};
    for (final item in rawSources) {
      if (item is! String || item.trim().isEmpty) {
        return fail(
          MockLyraStateBase.err(
            400,
            'InvalidValue',
            "Each item in 'source_artist_ids' must be a non-empty string.",
          ),
        );
      }
      final sid = item;
      final sourceUuidErr = validateStrictUuid(sid, 'source_artist_ids');
      if (sourceUuidErr != null) return fail(sourceUuidErr);
      if (sid == targetId) {
        return fail(
          MockLyraStateBase.err(
            400,
            'InvalidValue',
            'Cannot merge an artist into itself.',
          ),
        );
      }
      if (seen.add(sid)) {
        sourceIds.add(sid);
      }
    }

    final recordAliasesOpt = optBool(
      params,
      'record_source_names_as_aliases',
      rejectNull: true,
    );
    if (recordAliasesOpt.error != null) return fail(recordAliasesOpt.error!);
    final preferTargetOpt = optBool(
      params,
      'prefer_target_role_on_conflict',
      rejectNull: true,
    );
    if (preferTargetOpt.error != null) return fail(preferTargetOpt.error!);

    // DB existence checks after all schema/type validation passes.
    if (findById(artists, targetId) == null) {
      return fail(
        MockLyraStateBase.err(
          404,
          'ArtistNotFound',
          'Target artist not found: $targetId',
        ),
      );
    }
    for (final sid in sourceIds) {
      if (findById(artists, sid) == null) {
        return fail(
          MockLyraStateBase.err(
            404,
            'ArtistNotFound',
            'Source artist not found: $sid',
          ),
        );
      }
    }
    return (
      targetId: targetId,
      sourceIds: sourceIds,
      recordAliases: recordAliasesOpt.value ?? true,
      preferTargetRole: preferTargetOpt.value ?? true,
      error: null,
    );
  }

  Map<String, dynamic> getMergeArtistPreview(Map<String, dynamic> params) {
    final validated = _validateMergeArgs(params);
    if (validated.error != null) return validated.error!;
    final recordAliases = validated.recordAliases;
    final preferTargetRole = validated.preferTargetRole;

    final targetId = validated.targetId!;
    final sourceIds = validated.sourceIds!;
    final sourceSet = sourceIds.toSet();
    final targetArtist = findById(artists, targetId)!;
    final targetNorm = normalizeArtistName(
      (targetArtist['name'] as String?) ?? '',
    );

    final migratedTrackIds = <String>{};
    final roleConflicts = <Map<String, dynamic>>[];

    // Group source links by track so we compute the cumulative winning role
    // across target and all merged sources on each track.
    final sourceLinksByTrack = <String, List<Map<String, dynamic>>>{};
    for (final link in trackArtists) {
      final sid = link['artist_id'] as String;
      if (!sourceSet.contains(sid)) continue;
      final trackId = link['track_id'] as String;
      sourceLinksByTrack.putIfAbsent(trackId, () => []).add(link);
    }

    final sortedTrackIds = sourceLinksByTrack.keys.toList()..sort();
    for (final trackId in sortedTrackIds) {
      final srcLinks =
          List<Map<String, dynamic>>.from(sourceLinksByTrack[trackId]!)..sort(
            (a, b) => ((a['artist_id'] as String?) ?? '').compareTo(
              (b['artist_id'] as String?) ?? '',
            ),
          );
      final targetLink = trackArtists
          .where((l) => l['track_id'] == trackId && l['artist_id'] == targetId)
          .firstOrNull;
      if (targetLink != null) {
        bool isBetterRolePosition(
          String candRole,
          int? candPos,
          String curRole,
          int? curPos,
        ) {
          final cw = MockLyraSeed.artistRoleWeight(candRole);
          final ew = MockLyraSeed.artistRoleWeight(curRole);
          if (cw != ew) return cw < ew;
          if (candPos != null && curPos == null) return true;
          if (candPos == null && curPos != null) return false;
          if (candPos != null && curPos != null) return candPos < curPos;
          return false;
        }

        final targetRole = (targetLink['role'] as String?) ?? 'main';
        final targetPos = (targetLink['position'] as num?)?.toInt();
        var overallRole = targetRole;
        var overallPos = targetPos;
        if (!preferTargetRole) {
          for (final link in srcLinks) {
            final srcRole = (link['role'] as String?) ?? 'main';
            final srcPos = (link['position'] as num?)?.toInt();
            if (isBetterRolePosition(srcRole, srcPos, overallRole, overallPos)) {
              overallRole = srcRole;
              overallPos = srcPos;
            }
          }
        }
        for (final link in srcLinks) {
          final sid = link['artist_id'] as String;
          final sourceRole = (link['role'] as String?) ?? 'main';
          final sourcePos = (link['position'] as num?)?.toInt();
          final roleDiff = targetRole != sourceRole;
          final posUpdate =
              !preferTargetRole &&
              isBetterRolePosition(sourceRole, sourcePos, targetRole, targetPos);
          if (roleDiff || posUpdate) {
            roleConflicts.add({
              'track_id': trackId,
              'target_role': targetRole,
              'source_artist_id': sid,
              'source_role': sourceRole,
              'resolved_role': overallRole,
              'target_position': ?targetPos,
              'source_position': ?sourcePos,
              'resolved_position': ?overallPos,
            });
          }
        }
      } else {
        migratedTrackIds.add(trackId);
      }
    }

    final existingTargetImageKeys = entityImages
        .where((e) => e['entity_id'] == targetId)
        .map((e) => (e['image_hash'] as String?) ?? '')
        .toSet();
    final newImageKeys = <String>{};
    for (final e in entityImages) {
      if (sourceSet.contains(e['entity_id'])) {
        final key = (e['image_hash'] as String?) ?? '';
        if (!existingTargetImageKeys.contains(key)) newImageKeys.add(key);
      }
    }

    final existingTargetTags = entityTags
        .where((e) => e['entity_id'] == targetId)
        .map((e) => e['tag_id']!)
        .toSet();
    final newTagIds = <String>{};
    for (final e in entityTags) {
      if (sourceSet.contains(e['entity_id'])) {
        final tid = e['tag_id']!;
        if (!existingTargetTags.contains(tid)) newTagIds.add(tid);
      }
    }

    final existingTargetTextKeys = entityTexts
        .where((e) => e['entity_id'] == targetId)
        .map((e) => e['text_hash'] ?? '')
        .toSet();
    final newTextKeys = <String>{};
    for (final e in entityTexts) {
      if (sourceSet.contains(e['entity_id'])) {
        final key = e['text_hash'] ?? '';
        if (!existingTargetTextKeys.contains(key)) newTextKeys.add(key);
      }
    }

    final existingTargetAliases = artistAliases
        .where((a) => a['artist_id'] == targetId)
        .map((a) => a['alias_normalized'] as String)
        .toSet();
    final aliasesToAdd = <String>[];
    final plannedNorms = <String>{...existingTargetAliases, targetNorm};
    for (final sid in sourceIds) {
      final srcAliases =
          artistAliases.where((a) => a['artist_id'] == sid).toList()..sort(
            (a, b) => ((a['alias_name'] as String?) ?? '').compareTo(
              (b['alias_name'] as String?) ?? '',
            ),
          );
      for (final alias in srcAliases) {
        final aliasName = ((alias['alias_name'] as String?) ?? '').trim();
        final aliasNorm = (alias['alias_normalized'] as String?) ?? '';
        if (aliasName.isNotEmpty &&
            aliasNorm.isNotEmpty &&
            plannedNorms.add(aliasNorm)) {
          aliasesToAdd.add(aliasName);
        }
      }
      if (recordAliases) {
        final src = findById(artists, sid)!;
        final srcName = ((src['name'] as String?) ?? '').trim();
        final srcNorm = normalizeArtistName(srcName);
        if (srcName.isNotEmpty &&
            srcNorm.isNotEmpty &&
            plannedNorms.add(srcNorm)) {
          aliasesToAdd.add(srcName);
        }
      }
    }

    return MockLyraStateBase.ok({
      'migrated_track_count': migratedTrackIds.length,
      'role_conflicts': roleConflicts,
      'merged_image_count': newImageKeys.length,
      'merged_tag_count': newTagIds.length,
      'merged_text_count': newTextKeys.length,
      'aliases_to_add': aliasesToAdd,
    });
  }

  Map<String, dynamic> mergeArtist(Map<String, dynamic> params) {
    final validated = _validateMergeArgs(params);
    if (validated.error != null) return validated.error!;

    final targetId = validated.targetId!;
    final sourceIds = validated.sourceIds!;
    final sourceSet = sourceIds.toSet();
    final recordAliases = validated.recordAliases;
    final preferTargetRole = validated.preferTargetRole;

    final targetArtist = findById(artists, targetId)!;
    final targetNorm = normalizeArtistName(
      (targetArtist['name'] as String?) ?? '',
    );
    final affectedTracks = <String>{};
    var migratedTrackCount = 0;

    // Snapshot tracks where target already existed before the source loop so
    // prefer_target_role_on_conflict applies ONLY to pre-existing target rows,
    // while multi-source-only tracks always resolve by highest role priority.
    final preExistingTargetTracks = trackArtists
        .where((l) => l['artist_id'] == targetId)
        .map((l) => l['track_id'] as String)
        .toSet();

    // Migrate Track_Artist links
    final sourceLinks = trackArtists
        .where((l) => sourceSet.contains(l['artist_id']))
        .toList();
    for (final link in sourceLinks) {
      final trackId = link['track_id'] as String;
      final sourceRole = (link['role'] as String?) ?? 'main';
      final sourcePos = (link['position'] as num?)?.toInt();
      affectedTracks.add(trackId);
      final targetLink = trackArtists
          .where((l) => l['track_id'] == trackId && l['artist_id'] == targetId)
          .firstOrNull;
      if (targetLink != null) {
        final hasPreExistingTarget = preExistingTargetTracks.contains(trackId);
        if (!preferTargetRole || !hasPreExistingTarget) {
          final targetRole = (targetLink['role'] as String?) ?? 'main';
          final targetPos = (targetLink['position'] as num?)?.toInt();
          final srcWeight = MockLyraSeed.artistRoleWeight(sourceRole);
          final tgtWeight = MockLyraSeed.artistRoleWeight(targetRole);
          if (srcWeight < tgtWeight) {
            targetLink['role'] = sourceRole;
            if (sourcePos != null) {
              targetLink['position'] = sourcePos;
            } else {
              targetLink.remove('position');
            }
          } else if (srcWeight == tgtWeight &&
              sourcePos != null &&
              (targetPos == null || sourcePos < targetPos)) {
            targetLink['position'] = sourcePos;
          }
        }
      } else {
        trackArtists.add({
          'track_id': trackId,
          'artist_id': targetId,
          'role': sourceRole,
          'position': ?sourcePos,
        });
        migratedTrackCount += 1;
      }
    }
    trackArtists.removeWhere((l) => sourceSet.contains(l['artist_id']));

    int imageRolePriority(String? role) {
      if (role == null) return 16;
      const order = [
        'artist_avatar',
        'artist_banner',
        'artist_logo',
        'front',
        'back',
        'live',
        'studio',
        'series_logo',
        'thumbnail',
        'leaflet',
        'medium',
        'matrix',
        'spine',
        'tray',
        'sleeve',
        'other',
      ];
      final idx = order.indexOf(role);
      return idx >= 0 ? idx : 15;
    }

    bool isBetterImageRole(String? cand, String? existing) {
      final cp = imageRolePriority(cand);
      final ep = imageRolePriority(existing);
      if (cp != ep) return cp < ep;
      if (cand != null && existing != null) return cand.compareTo(existing) < 0;
      return cand != null && existing == null;
    }

    int textRolePriority(String role) {
      const order = [
        'biography',
        'description',
        'liner_notes',
        'credits',
        'lyrics',
        'lyrics_translation',
        'lyrics_transliteration',
        'review',
        'trivia',
        'other',
      ];
      final idx = order.indexOf(role);
      return idx >= 0 ? idx : 9;
    }

    bool isBetterTextRole(String cand, String existing) {
      final cp = textRolePriority(cand);
      final ep = textRolePriority(existing);
      if (cp != ep) return cp < ep;
      return cand.compareTo(existing) < 0;
    }

    // Merge Entity_Images with deterministic role priority across sources
    final bestSourceImages = <String, String?>{};
    for (final e in entityImages) {
      if (!sourceSet.contains(e['entity_id'])) continue;
      final hash = (e['image_hash'] as String?) ?? '';
      if (hash.isEmpty) continue;
      final role = e['role'] as String?;
      if (!bestSourceImages.containsKey(hash) ||
          isBetterImageRole(role, bestSourceImages[hash])) {
        bestSourceImages[hash] = role;
      }
    }
    var mergedImageCount = 0;
    for (final kv in bestSourceImages.entries) {
      final exists = entityImages.any(
        (t) => t['entity_id'] == targetId && t['image_hash'] == kv.key,
      );
      if (!exists) {
        entityImages.add({
          'entity_id': targetId,
          'image_hash': kv.key,
          'role': kv.value,
        });
        mergedImageCount += 1;
      }
    }
    entityImages.removeWhere((e) => sourceSet.contains(e['entity_id']));

    // Merge Entity_Tag
    var mergedTagCount = 0;
    for (final e
        in entityTags
            .where((e) => sourceSet.contains(e['entity_id']))
            .toList()) {
      final exists = entityTags.any(
        (t) => t['entity_id'] == targetId && t['tag_id'] == e['tag_id'],
      );
      if (!exists) {
        entityTags.add({'entity_id': targetId, 'tag_id': e['tag_id']!});
        mergedTagCount += 1;
      }
    }
    entityTags.removeWhere((e) => sourceSet.contains(e['entity_id']));

    // Merge Entity_Text with deterministic role priority across sources
    final bestSourceTexts = <String, String>{};
    for (final e in entityTexts) {
      if (!sourceSet.contains(e['entity_id'])) continue;
      final hash = e['text_hash'] ?? '';
      if (hash.isEmpty) continue;
      final role = e['role'] ?? 'other';
      if (!bestSourceTexts.containsKey(hash) ||
          isBetterTextRole(role, bestSourceTexts[hash]!)) {
        bestSourceTexts[hash] = role;
      }
    }
    var mergedTextCount = 0;
    for (final kv in bestSourceTexts.entries) {
      final exists = entityTexts.any(
        (t) => t['entity_id'] == targetId && t['text_hash'] == kv.key,
      );
      if (!exists) {
        entityTexts.add({
          'entity_id': targetId,
          'text_hash': kv.key,
          'role': kv.value,
        });
        mergedTextCount += 1;
      }
    }
    entityTexts.removeWhere((e) => sourceSet.contains(e['entity_id']));

    // Transfer existing aliases (alias_name ASC) and record canonical source
    // names per source artist in sequence (matching C++ merge_artist).
    final aliasesAdded = <String>[];
    final nowIso = DateTime.now().toUtc().toIso8601String();
    for (final sid in sourceIds) {
      final srcAliases =
          artistAliases.where((a) => a['artist_id'] == sid).toList()..sort(
            (a, b) => ((a['alias_name'] as String?) ?? '').compareTo(
              (b['alias_name'] as String?) ?? '',
            ),
          );
      artistAliases.removeWhere((a) => a['artist_id'] == sid);
      for (final alias in srcAliases) {
        final norm = (alias['alias_normalized'] as String?) ?? '';
        final alreadyOnTarget = artistAliases.any(
          (a) => a['artist_id'] == targetId && a['alias_normalized'] == norm,
        );
        if (norm.isNotEmpty && norm != targetNorm && !alreadyOnTarget) {
          final aliasName = ((alias['alias_name'] as String?) ?? '').trim();
          final createdAt = (alias['created_at'] as String?)?.isNotEmpty == true
              ? alias['created_at']
              : nowIso;
          artistAliases.add({
            'id': nextId('alias'),
            'artist_id': targetId,
            'alias_name': alias['alias_name'],
            'alias_normalized': norm,
            'source': alias['source'],
            'created_at': createdAt,
          });
          if (aliasName.isNotEmpty) {
            aliasesAdded.add(aliasName);
          }
        }
      }

      if (recordAliases) {
        final src = findById(artists, sid);
        if (src != null) {
          final srcName = ((src['name'] as String?) ?? '').trim();
          final srcNorm = normalizeArtistName(srcName);
          final already = artistAliases.any(
            (a) =>
                a['artist_id'] == targetId && a['alias_normalized'] == srcNorm,
          );
          if (srcName.isNotEmpty && srcNorm != targetNorm && !already) {
            artistAliases.add({
              'id': nextId('alias'),
              'artist_id': targetId,
              'alias_name': srcName,
              'alias_normalized': srcNorm,
              'source': 'merge',
              'created_at': nowIso,
            });
            aliasesAdded.add(srcName);
          }
        }
      }
    }

    // Delete source artists and touch target & affected track updated_at
    artists.removeWhere((a) => sourceSet.contains(a['id']));
    targetArtist['updated_at'] = nowIso;
    for (final tid in affectedTracks) {
      syncTrackArtistSummary(tid);
      touchEntityUpdatedAt(tracks, tid, nowIso);
    }

    return MockLyraStateBase.ok({
      'target_artist_id': targetId,
      'merged_source_artist_ids': sourceIds,
      'migrated_track_count': migratedTrackCount,
      'merged_image_count': mergedImageCount,
      'merged_tag_count': mergedTagCount,
      'merged_text_count': mergedTextCount,
      'aliases_added': aliasesAdded,
    });
  }

  Map<String, dynamic> splitArtist(Map<String, dynamic> params) {
    // Phase 1: Validate all parameter types, nullability, enum domains, and
    // ranges across the entire payload before any DB lookups (400 before 404).
    final sourceRes = reqString(params, 'source_artist_id');
    if (sourceRes.error != null) return sourceRes.error!;
    final sourceId = sourceRes.value!;
    final sourceUuidErr = validateStrictUuid(sourceId, 'source_artist_id');
    if (sourceUuidErr != null) return sourceUuidErr;

    final rawTargets = params['targets'];
    if (rawTargets == null) {
      return MockLyraStateBase.err(
        400,
        'MissingParameter',
        "Missing required parameter 'targets'",
      );
    }
    if (rawTargets is! List || rawTargets.isEmpty) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Value of key 'targets' must be a non-empty array.",
      );
    }
    if (rawTargets.length > MockLyraStateBase.maxTrackArtists) {
      return MockLyraStateBase.err(
        400,
        'OutOfRange',
        "Value of key 'targets' exceeds maximum allowed count of ${MockLyraStateBase.maxTrackArtists}.",
      );
    }
    final deleteOpt = optBool(
      params,
      'delete_source_if_empty',
      rejectNull: true,
    );
    if (deleteOpt.error != null) return deleteOpt.error!;
    final deleteSourceIfEmpty = deleteOpt.value ?? true;

    Set<String>? scopedTrackIds;
    if (params.containsKey('track_ids')) {
      final rawTrackIds = params['track_ids'];
      if (rawTrackIds is! List || rawTrackIds.isEmpty) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Value of key 'track_ids' must be a non-empty array of track IDs.",
        );
      }
      if (rawTrackIds.length > MockLyraStateBase.maxSplitTrackIds) {
        return MockLyraStateBase.err(
          400,
          'OutOfRange',
          "Value of key 'track_ids' exceeds maximum allowed count of ${MockLyraStateBase.maxSplitTrackIds}.",
        );
      }
      final parsedIds = <String>{};
      for (var i = 0; i < rawTrackIds.length; i++) {
        final elem = rawTrackIds[i];
        if (elem is! String || elem.trim().isEmpty) {
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            "'track_ids[$i]' must be a non-empty string.",
          );
        }
        final tid = elem;
        final trackUuidErr = validateStrictUuid(tid, 'track_ids[$i]');
        if (trackUuidErr != null) return trackUuidErr;
        parsedIds.add(tid);
      }
      scopedTrackIds = parsedIds;
    }

    // Validate optional aliases_to_record schema/types upfront; artist existence
    // is pre-validated in Phase 2 before the zero-match early return (matching Core).
    final parsedAliases =
        <
          ({
            String? artistId,
            String? canonicalName,
            String aliasName,
            String source,
          })
        >[];
    if (params.containsKey('aliases_to_record')) {
      final rawAliases = params['aliases_to_record'];
      if (rawAliases is! List) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Value of key 'aliases_to_record' must be an array.",
        );
      }
      if (rawAliases.length > MockLyraStateBase.maxAliasesPerRequest) {
        return MockLyraStateBase.err(
          400,
          'OutOfRange',
          "Value of key 'aliases_to_record' exceeds maximum allowed count of ${MockLyraStateBase.maxAliasesPerRequest}.",
        );
      }
      for (var i = 0; i < rawAliases.length; i++) {
        final item = rawAliases[i];
        if (item is! Map) {
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            "'aliases_to_record[$i]' must be an object.",
          );
        }
        final map = item.map((k, v) => MapEntry(k.toString(), v));
        final aliasNameRes = reqString(map, 'alias_name');
        if (aliasNameRes.error != null) return aliasNameRes.error!;
        final aliasLineErr = validateSingleLineString(
          map['alias_name'] as String,
          'aliases_to_record[$i].alias_name',
        );
        if (aliasLineErr != null) return aliasLineErr;
        final aliasName = aliasNameRes.value!.trim();
        if (aliasName.isEmpty || normalizeArtistName(aliasName).isEmpty) {
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            "'aliases_to_record[$i].alias_name' must not be empty.",
          );
        }
        final aidOpt = optString(
          map,
          'artist_id',
          allowEmpty: false,
          rejectNull: true,
        );
        if (aidOpt.error != null) return aidOpt.error!;
        if (aidOpt.value != null) {
          final uuidErr = validateStrictUuid(
            aidOpt.value!,
            'aliases_to_record[$i].artist_id',
          );
          if (uuidErr != null) return uuidErr;
        }
        final canonOpt = optString(
          map,
          'canonical_artist_name',
          allowEmpty: false,
          rejectNull: true,
        );
        if (canonOpt.error != null) return canonOpt.error!;
        if (canonOpt.value != null) {
          final canonLineErr = validateSingleLineString(
            canonOpt.value!,
            'aliases_to_record[$i].canonical_artist_name',
          );
          if (canonLineErr != null) return canonLineErr;
          if (normalizeArtistName(canonOpt.value!).isEmpty) {
            return MockLyraStateBase.err(
              400,
              'InvalidValue',
              "'aliases_to_record[$i].canonical_artist_name' must not be whitespace-only.",
            );
          }
        }
        if (aidOpt.value == null && canonOpt.value == null) {
          return MockLyraStateBase.err(
            400,
            'MissingParameter',
            "'aliases_to_record[$i]' must provide 'artist_id' or 'canonical_artist_name'.",
          );
        }
        if (aidOpt.value != null && canonOpt.value != null) {
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            "'aliases_to_record[$i]' must not specify both 'artist_id' and 'canonical_artist_name'.",
          );
        }
        final srcOpt = optString(
          map,
          'source',
          allowEmpty: false,
          rejectNull: true,
        );
        if (srcOpt.error != null) return srcOpt.error!;
        final src = srcOpt.value ?? 'manual';
        if (!MockLyraSeed.allowedAliasSources.contains(src)) {
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            "Invalid alias source at 'aliases_to_record[$i].source': '$src'.",
          );
        }
        parsedAliases.add((
          artistId: aidOpt.value,
          canonicalName: canonOpt.value?.trim(),
          aliasName: aliasName,
          source: src,
        ));
      }
    }

    // Validate targets schema/types/ranges upfront
    final parsedTargets =
        <({String? artistId, String? name, String? role, int? position})>[];
    for (var i = 0; i < rawTargets.length; i++) {
      final item = rawTargets[i];
      if (item is! Map) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "'targets[$i]' must be an object.",
        );
      }
      final map = item.map((k, v) => MapEntry(k.toString(), v));
      final artistIdOpt = optString(
        map,
        'artist_id',
        allowEmpty: false,
        rejectNull: true,
      );
      if (artistIdOpt.error != null) return artistIdOpt.error!;
      if (artistIdOpt.value != null) {
        final uuidErr = validateStrictUuid(
          artistIdOpt.value!,
          'targets[$i].artist_id',
        );
        if (uuidErr != null) return uuidErr;
      }
      final nameOpt = optString(
        map,
        'name',
        allowEmpty: false,
        rejectNull: true,
      );
      if (nameOpt.error != null) return nameOpt.error!;
      if (nameOpt.value != null) {
        final nameLineErr = validateSingleLineString(
          nameOpt.value!,
          'targets[$i].name',
        );
        if (nameLineErr != null) return nameLineErr;
        if (normalizeArtistName(nameOpt.value!).isEmpty) {
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            "'targets[$i].name' must not be whitespace-only.",
          );
        }
      }
      if (artistIdOpt.value == null && nameOpt.value == null) {
        return MockLyraStateBase.err(
          400,
          'MissingParameter',
          "'targets[$i]' must provide 'artist_id' or 'name'.",
        );
      }
      if (artistIdOpt.value != null && nameOpt.value != null) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "'targets[$i]' must not specify both 'artist_id' and 'name'.",
        );
      }
      if (artistIdOpt.value != null && artistIdOpt.value == sourceId) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          'Split target cannot be the same as source_artist_id.',
        );
      }
      final roleOpt = optString(
        map,
        'role',
        allowEmpty: false,
        rejectNull: true,
      );
      if (roleOpt.error != null) return roleOpt.error!;
      final role = roleOpt.value;
      if (role != null && !MockLyraSeed.allowedArtistRoles.contains(role)) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Invalid artist role at 'targets[$i].role': $role",
        );
      }
      final posOpt = optInt(map, 'position', rejectNull: true);
      if (posOpt.error != null) return posOpt.error!;
      if (posOpt.value != null &&
          (posOpt.value! < 0 || posOpt.value! > MockLyraStateBase.maxInt32)) {
        return MockLyraStateBase.err(
          400,
          'OutOfRange',
          posOpt.value! > MockLyraStateBase.maxInt32
              ? "'targets[$i].position' must be <= ${MockLyraStateBase.maxInt32}."
              : "'targets[$i].position' must be >= 0.",
        );
      }
      parsedTargets.add((
        artistId: artistIdOpt.value,
        name: nameOpt.value?.trim(),
        role: role,
        position: posOpt.value,
      ));
    }

    // Phase 2: DB existence checks (404) after all schema validation passes.
    final sourceArtist = findById(artists, sourceId);
    if (sourceArtist == null) {
      return MockLyraStateBase.err(
        404,
        'ArtistNotFound',
        'Source artist not found: $sourceId',
      );
    }
    final sourceNorm = normalizeArtistName(
      (sourceArtist['name'] as String?) ?? '',
    );
    if (scopedTrackIds != null) {
      for (final tid in scopedTrackIds) {
        if (findById(tracks, tid) == null) {
          return MockLyraStateBase.err(
            404,
            'TrackNotFound',
            'Track not found: $tid',
          );
        }
      }
    }

    // Pre-resolve existing target IDs (canonical + unique alias), reject
    // self-target splits (including by normalized source name), and propagate
    // 409 Conflict when a target name matches multiple canonical artists.
    final preResolvedIds = <String?>[];
    final preResolvedExistingIds = <String>[];
    for (final t in parsedTargets) {
      if (t.artistId != null && findById(artists, t.artistId!) == null) {
        return MockLyraStateBase.err(
          404,
          'ArtistNotFound',
          'Target artist not found: ${t.artistId}',
        );
      }
      String? existingId = t.artistId;
      if (t.name != null) {
        final targetNorm = normalizeArtistName(t.name!);
        if (sourceNorm.isNotEmpty && targetNorm == sourceNorm) {
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            'Cannot split an artist into itself.',
          );
        }
        final resolved = resolveExistingArtistByName(t.name!);
        if (resolved.error != null) {
          return resolved.error!;
        }
        existingId = resolved.artist?['id'] as String?;
      }
      if (existingId == sourceId) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          'Cannot split an artist into itself.',
        );
      }
      preResolvedIds.add(existingId);
      if (existingId != null && !preResolvedExistingIds.contains(existingId)) {
        preResolvedExistingIds.add(existingId);
      }
    }

    // Determine affected tracks before resolving/creating target artists so an
    // empty split does not create orphaned target artists.
    final affectedLinks = trackArtists
        .where(
          (l) =>
              l['artist_id'] == sourceId &&
              (scopedTrackIds == null ||
                  scopedTrackIds.contains(l['track_id'])),
        )
        .toList();
    final sourceLinkByTrack = <String, ({String role, int? position})>{};
    for (final link in affectedLinks) {
      final tid = link['track_id'] as String;
      sourceLinkByTrack.putIfAbsent(
        tid,
        () => (
          role: (link['role'] as String?) ?? 'main',
          position: (link['position'] as num?)?.toInt(),
        ),
      );
    }
    final affectedTrackIds = sourceLinkByTrack.keys.toList();

    // Pre-validate aliases_to_record target existence BEFORE the zero-match
    // early return (matching C++ Core artist_governance_service.cpp:972-1028).
    // Planned (uncreated) target names are only accepted when affectedTrackIds
    // is non-empty; on zero-match early return, nonexistent targets fail 404.
    final plannedTargetNorms = <String>{};
    if (affectedTrackIds.isNotEmpty) {
      for (var i = 0; i < parsedTargets.length; i++) {
        if (preResolvedIds[i] == null && parsedTargets[i].name != null) {
          final norm = normalizeArtistName(parsedTargets[i].name!);
          if (norm.isNotEmpty) {
            plannedTargetNorms.add(norm);
          }
        }
      }
    }
    final preResolvedAliases =
        <
          ({
            String? existingArtistId,
            String targetNorm,
            String aliasName,
            String aliasNorm,
            String source,
          })
        >[];
    for (final item in parsedAliases) {
      final aliasNorm = normalizeArtistName(item.aliasName);
      String? existingArtistId;
      String targetNorm;
      if (item.artistId != null) {
        final found = findById(artists, item.artistId!);
        if (found == null) {
          return MockLyraStateBase.err(
            404,
            'ArtistNotFound',
            'Alias target artist not found: ${item.artistId}',
          );
        }
        existingArtistId = item.artistId!;
        targetNorm = normalizeArtistName((found['name'] as String?) ?? '');
      } else {
        final unique = findUniqueArtistByName(item.canonicalName!);
        if (unique.isAmbiguous) {
          return MockLyraStateBase.err(
            409,
            'Conflict',
            'Ambiguous artist name (multiple canonical artists match): ${item.canonicalName}',
          );
        }
        if (unique.artist != null) {
          existingArtistId = unique.artist!['id'] as String;
          targetNorm = normalizeArtistName(
            (unique.artist!['name'] as String?) ?? '',
          );
        } else {
          final norm = normalizeArtistName(item.canonicalName!);
          if (norm.isEmpty || !plannedTargetNorms.contains(norm)) {
            return MockLyraStateBase.err(
              404,
              'ArtistNotFound',
              'Artist not found for canonical name: ${item.canonicalName}',
            );
          }
          targetNorm = norm;
        }
      }
      if (targetNorm.isNotEmpty && aliasNorm == targetNorm) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          'Alias name must not match canonical artist name.',
        );
      }
      preResolvedAliases.add((
        existingArtistId: existingArtistId,
        targetNorm: targetNorm,
        aliasName: item.aliasName,
        aliasNorm: aliasNorm,
        source: item.source,
      ));
    }

    // Matching C++ Core: when no tracks are affected, return early without
    // creating orphaned target artists or deleting the source artist, while
    // still recording any validated aliases_to_record targeting existing artists.
    if (affectedTrackIds.isEmpty) {
      final aliasesAdded = <String>[];
      if (preResolvedAliases.isNotEmpty) {
        final nowIso = DateTime.now().toUtc().toIso8601String();
        for (final entry in preResolvedAliases) {
          final targetId = entry.existingArtistId;
          if (targetId == null) {
            return MockLyraStateBase.err(
              404,
              'ArtistNotFound',
              'Artist not found for alias target.',
            );
          }
          final targetArtist = findById(artists, targetId);
          if (targetArtist == null) {
            return MockLyraStateBase.err(
              404,
              'ArtistNotFound',
              'Artist not found: $targetId',
            );
          }
          final exists = artistAliases.any(
            (a) =>
                a['artist_id'] == targetId &&
                a['alias_normalized'] == entry.aliasNorm,
          );
          if (!exists) {
            artistAliases.add({
              'id': nextId('alias'),
              'artist_id': targetId,
              'alias_name': entry.aliasName,
              'alias_normalized': entry.aliasNorm,
              'source': entry.source,
              'created_at': nowIso,
            });
            targetArtist['updated_at'] = nowIso;
            aliasesAdded.add(entry.aliasName);
          }
        }
      }
      return MockLyraStateBase.ok({
        'source_artist_id': sourceId,
        'target_artist_ids': preResolvedExistingIds,
        'affected_track_count': 0,
        'source_deleted': false,
        'aliases_added': aliasesAdded,
      });
    }

    // Snapshot mutable state for atomic rollback if alias recording fails.
    final snapArtists = cloneListOfMaps(artists);
    final snapTracks = cloneListOfMaps(tracks);
    final snapTrackArtists = cloneListOfMaps(trackArtists);
    final snapEntityTags = entityTags
        .map((e) => Map<String, String>.from(e))
        .toList();
    final snapEntityImages = cloneListOfMaps(entityImages);
    final snapEntityTexts = entityTexts
        .map((e) => Map<String, String>.from(e))
        .toList();
    final snapArtistAliases = cloneListOfMaps(artistAliases);

    void rollbackSplit() {
      artists = snapArtists;
      tracks = snapTracks;
      trackArtists = snapTrackArtists;
      entityTags = snapEntityTags;
      entityImages = snapEntityImages;
      entityTexts = snapEntityTexts;
      artistAliases = snapArtistAliases;
    }

    // Resolve (or create) target artist IDs only when there are affected tracks.
    final resolvedTargets = <({String id, String? role, int? position})>[];
    final targetArtistIds = <String>[];
    if (affectedTrackIds.isNotEmpty) {
      for (final t in parsedTargets) {
        final String id;
        if (t.artistId != null) {
          id = t.artistId!;
        } else {
          final resolved = resolveOrCreateArtistByName(t.name!);
          if (resolved.error != null) {
            rollbackSplit();
            return resolved.error!;
          }
          id = resolved.artist!['id'] as String;
        }
        if (id == sourceId) {
          rollbackSplit();
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            'Cannot split an artist into itself.',
          );
        }
        resolvedTargets.add((id: id, role: t.role, position: t.position));
        if (!targetArtistIds.contains(id)) {
          targetArtistIds.add(id);
        }
      }
    }

    for (final trackId in affectedTrackIds) {
      final sourceLink = sourceLinkByTrack[trackId];
      final inheritedRole = sourceLink?.role ?? 'main';
      final inheritedPos = sourceLink?.position;

      trackArtists.removeWhere(
        (l) => l['track_id'] == trackId && l['artist_id'] == sourceId,
      );
      for (final t in resolvedTargets) {
        final effectiveRole = t.role ?? inheritedRole;
        final effectivePos = t.position ?? inheritedPos;
        final existing = trackArtists
            .where((l) => l['track_id'] == trackId && l['artist_id'] == t.id)
            .firstOrNull;
        if (existing != null) {
          final existingRole = (existing['role'] as String?) ?? 'main';
          final existingPos = (existing['position'] as num?)?.toInt();
          final tWeight = MockLyraSeed.artistRoleWeight(effectiveRole);
          final eWeight = MockLyraSeed.artistRoleWeight(existingRole);
          if (tWeight < eWeight) {
            existing['role'] = effectiveRole;
            if (effectivePos != null) {
              existing['position'] = effectivePos;
            } else {
              existing.remove('position');
            }
          } else if (tWeight == eWeight &&
              effectivePos != null &&
              (existingPos == null || effectivePos < existingPos)) {
            existing['position'] = effectivePos;
          }
        } else {
          trackArtists.add({
            'track_id': trackId,
            'artist_id': t.id,
            'role': effectiveRole,
            'position': ?effectivePos,
          });
        }
      }
      syncTrackArtistSummary(trackId);
      touchEntityUpdatedAt(tracks, trackId);
    }

    // Delete source ONLY if ALL associations (Track_Artist, Artist_Alias,
    // Entity_Images, Entity_Tag, Entity_Text) are empty BEFORE recording
    // aliases_to_record (matching C++ Core order) so any alias targeting the
    // deleted source fails cleanly with 404 and rolls back.
    final hasRemainingReferences =
        trackArtists.any((l) => l['artist_id'] == sourceId) ||
        artistAliases.any((a) => a['artist_id'] == sourceId) ||
        entityImages.any((e) => e['entity_id'] == sourceId) ||
        entityTags.any((e) => e['entity_id'] == sourceId) ||
        entityTexts.any((e) => e['entity_id'] == sourceId);
    var sourceDeleted = false;
    if (deleteSourceIfEmpty && !hasRemainingReferences) {
      artists.removeWhere((a) => a['id'] == sourceId);
      sourceDeleted = true;
    }

    // Record pre-validated aliases_to_record (rejecting self-aliases was enforced upfront)
    final aliasesAdded = <String>[];
    if (preResolvedAliases.isNotEmpty) {
      final nowIso = DateTime.now().toUtc().toIso8601String();
      for (final entry in preResolvedAliases) {
        final Map<String, dynamic>? targetArtist;
        if (entry.existingArtistId != null) {
          if (sourceDeleted && entry.existingArtistId == sourceId) {
            rollbackSplit();
            return MockLyraStateBase.err(
              404,
              'ArtistNotFound',
              'Artist not found: ${entry.existingArtistId}',
            );
          }
          targetArtist = findById(artists, entry.existingArtistId!);
          if (targetArtist == null) {
            rollbackSplit();
            return MockLyraStateBase.err(
              404,
              'ArtistNotFound',
              'Alias target artist not found: ${entry.existingArtistId}',
            );
          }
        } else {
          final unique = artists
              .where(
                (a) =>
                    normalizeArtistName((a['name'] as String?) ?? '') ==
                    entry.targetNorm,
              )
              .firstOrNull;
          if (unique == null) {
            rollbackSplit();
            return MockLyraStateBase.err(
              404,
              'ArtistNotFound',
              'Artist not found for alias target.',
            );
          }
          targetArtist = unique;
        }
        final targetId = targetArtist['id'] as String;
        final exists = artistAliases.any(
          (a) =>
              a['artist_id'] == targetId &&
              a['alias_normalized'] == entry.aliasNorm,
        );
        if (!exists) {
          artistAliases.add({
            'id': nextId('alias'),
            'artist_id': targetId,
            'alias_name': entry.aliasName,
            'alias_normalized': entry.aliasNorm,
            'source': entry.source,
            'created_at': nowIso,
          });
          targetArtist['updated_at'] = nowIso;
          aliasesAdded.add(entry.aliasName);
        }
      }
    }

    return MockLyraStateBase.ok({
      'source_artist_id': sourceId,
      'source_deleted': sourceDeleted,
      'affected_track_count': affectedTrackIds.length,
      'target_artist_ids': targetArtistIds,
      'aliases_added': aliasesAdded,
    });
  }

  // Track-Artist relations
  Map<String, dynamic> addTrackArtist(Map<String, dynamic> params) {
    final trackRes = reqString(params, 'track_id');
    if (trackRes.error != null) return trackRes.error!;
    final trackUuidErr = validateStrictUuid(trackRes.value!, 'track_id');
    if (trackUuidErr != null) return trackUuidErr;
    final artistRes = reqString(params, 'artist_id');
    if (artistRes.error != null) return artistRes.error!;
    final artistUuidErr = validateStrictUuid(artistRes.value!, 'artist_id');
    if (artistUuidErr != null) return artistUuidErr;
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
    final posOpt = optInt(params, 'position', rejectNull: true);
    if (posOpt.error != null) return posOpt.error!;
    final int? position = posOpt.value;
    if (position != null &&
        (position < 0 || position > MockLyraStateBase.maxInt32)) {
      return MockLyraStateBase.err(
        400,
        'OutOfRange',
        position > MockLyraStateBase.maxInt32
            ? "Parameter 'position' must be <= ${MockLyraStateBase.maxInt32}"
            : "Parameter 'position' must be >= 0",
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
    final existing = trackArtists
        .where((l) => l['track_id'] == trackId && l['artist_id'] == artistId)
        .firstOrNull;
    if (existing != null) {
      existing['role'] = role;
      if (position != null) {
        existing['position'] = position;
      } else {
        existing.remove('position');
      }
    } else {
      trackArtists.add({
        'track_id': trackId,
        'artist_id': artistId,
        'role': role,
        'position': ?position,
      });
    }
    syncTrackArtistSummary(trackId);
    touchEntityUpdatedAt(tracks, trackId);
    return MockLyraStateBase.ok(
      {
        'track_id': trackId,
        'artist_id': artistId,
        'role': role,
        'position': ?position,
      },
      code: 201,
      message: 'Add TrackArtist success.',
    );
  }

  Map<String, dynamic> updateTrackArtist(Map<String, dynamic> params) {
    final trackRes = reqString(params, 'track_id');
    if (trackRes.error != null) return trackRes.error!;
    final trackUuidErr = validateStrictUuid(trackRes.value!, 'track_id');
    if (trackUuidErr != null) return trackUuidErr;
    final artistRes = reqString(params, 'artist_id');
    if (artistRes.error != null) return artistRes.error!;
    final artistUuidErr = validateStrictUuid(artistRes.value!, 'artist_id');
    if (artistUuidErr != null) return artistUuidErr;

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
      if (posOpt.value! < 0 || posOpt.value! > MockLyraStateBase.maxInt32) {
        return MockLyraStateBase.err(
          400,
          'OutOfRange',
          posOpt.value! > MockLyraStateBase.maxInt32
              ? "Parameter 'position' must be <= ${MockLyraStateBase.maxInt32}"
              : "Parameter 'position' must be >= 0",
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
    syncTrackArtistSummary(trackRes.value!);
    touchEntityUpdatedAt(tracks, trackRes.value!);
    final responseData = <String, dynamic>{
      'track_id': trackRes.value,
      'artist_id': artistRes.value,
      if (hasRole) 'role': params['role'],
      if (hasPosition) 'position': params['position'],
    };
    return MockLyraStateBase.ok(
      responseData,
      message: 'Update Track_Artist success.',
    );
  }

  Map<String, dynamic> removeTrackArtist(Map<String, dynamic> params) {
    final trackRes = reqString(params, 'track_id');
    if (trackRes.error != null) return trackRes.error!;
    final trackUuidErr = validateStrictUuid(trackRes.value!, 'track_id');
    if (trackUuidErr != null) return trackUuidErr;
    final artistRes = reqString(params, 'artist_id');
    if (artistRes.error != null) return artistRes.error!;
    final artistUuidErr = validateStrictUuid(artistRes.value!, 'artist_id');
    if (artistUuidErr != null) return artistUuidErr;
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
    syncTrackArtistSummary(trackRes.value!);
    touchEntityUpdatedAt(tracks, trackRes.value!);
    return {
      'code': 200,
      'status': 'success',
      'message': 'Remove Track_Artist success.',
    };
  }

  // Track-Album relations
  Map<String, dynamic> addTrackAlbum(Map<String, dynamic> params) {
    final trackRes = reqString(params, 'track_id');
    if (trackRes.error != null) return trackRes.error!;
    final trackUuidErr = validateStrictUuid(trackRes.value!, 'track_id');
    if (trackUuidErr != null) return trackUuidErr;
    final albumRes = reqString(params, 'album_id');
    if (albumRes.error != null) return albumRes.error!;
    final albumUuidErr = validateStrictUuid(albumRes.value!, 'album_id');
    if (albumUuidErr != null) return albumUuidErr;
    const minInt32 = -2147483648;
    const maxInt32 = 2147483647;
    final posOpt = optInt(params, 'position', rejectNull: true);
    if (posOpt.error != null) return posOpt.error!;
    if (posOpt.value != null &&
        (posOpt.value! < minInt32 || posOpt.value! > maxInt32)) {
      return MockLyraStateBase.err(
        400,
        'OutOfRange',
        "Parameter 'position' must be between $minInt32 and $maxInt32",
      );
    }
    final discOpt = optInt(params, 'disc_number', rejectNull: true);
    if (discOpt.error != null) return discOpt.error!;
    if (discOpt.value != null &&
        (discOpt.value! < 1 || discOpt.value! > maxInt32)) {
      return MockLyraStateBase.err(
        400,
        'OutOfRange',
        "Parameter 'disc_number' must be between 1 and $maxInt32",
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
    touchEntityUpdatedAt(tracks, trackId);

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
    final trackUuidErr = validateStrictUuid(trackRes.value!, 'track_id');
    if (trackUuidErr != null) return trackUuidErr;
    final albumRes = reqString(params, 'album_id');
    if (albumRes.error != null) return albumRes.error!;
    final albumUuidErr = validateStrictUuid(albumRes.value!, 'album_id');
    if (albumUuidErr != null) return albumUuidErr;
    final hasPosition = params.containsKey('position');
    final hasDisc = params.containsKey('disc_number');
    if (!hasPosition && !hasDisc) {
      return MockLyraStateBase.err(
        400,
        'MissingParameter',
        "At least one of 'position' or 'disc_number' must be provided",
      );
    }
    const minInt32 = -2147483648;
    const maxInt32 = 2147483647;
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
      if (posOpt.value! < minInt32 || posOpt.value! > maxInt32) {
        return MockLyraStateBase.err(
          400,
          'OutOfRange',
          "Parameter 'position' must be between $minInt32 and $maxInt32",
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
        if (discOpt.value! < 1 || discOpt.value! > maxInt32) {
          return MockLyraStateBase.err(
            400,
            'OutOfRange',
            "Parameter 'disc_number' must be between 1 and $maxInt32",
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
    touchEntityUpdatedAt(tracks, trackRes.value!);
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
    final trackUuidErr = validateStrictUuid(trackId, 'track_id');
    if (trackUuidErr != null) return trackUuidErr;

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
      final albumUuidErr = validateStrictUuid(rawAlbumId, 'album_id');
      if (albumUuidErr != null) return albumUuidErr;
      albumId = rawAlbumId.trim();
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
      final track = findById(tracks, trackId);
      if (track == null) {
        return MockLyraStateBase.err(
          404,
          'TrackNotFound',
          'Track not found: $trackId',
        );
      }
      trackAlbums.removeWhere((l) => l['track_id'] == trackId);
      track['album_title'] = null;
      track['track_number'] = null;
      track['_album_overridden'] = false;
    }
    touchEntityUpdatedAt(tracks, trackId);

    return {
      'code': 200,
      'status': 'success',
      'message': 'Remove Track_Album success.',
    };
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

      final orderedArtists = orderedTrackArtistEntries(trackId);

      if (filterArtistId != null &&
          !orderedArtists.any((l) => l['artist_id'] == filterArtistId)) {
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

      final artistsArr = orderedArtists
          .map(
            (entry) => <String, dynamic>{
              'artist_id': entry['artist_id'],
              'name': entry['name'],
              'role': entry['role'],
              'position': entry['position'],
            },
          )
          .toList();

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
