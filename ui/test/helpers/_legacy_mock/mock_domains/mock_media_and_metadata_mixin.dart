// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import '../mock_lyra_seed.dart';
import 'mock_lyra_state_base.dart';

/// Mock domain handlers for Cover Art/Images, Tags, Source_Data, and Lyrics.
mixin MockMediaAndMetadataMixin on MockLyraStateBase {
  // ---------------------------------------------------------------------------
  // Domain: Cover Art & Images
  // ---------------------------------------------------------------------------

  static const Set<String> _allowedImageRoles = {
    'front',
    'back',
    'leaflet',
    'medium',
    'matrix',
    'spine',
    'tray',
    'sleeve',
    'artist_avatar',
    'artist_banner',
    'artist_logo',
    'live',
    'studio',
    'series_logo',
    'thumbnail',
    'other',
  };

  static const Set<String> _singleSlotImageRoles = {
    'front',
    'artist_avatar',
    'artist_banner',
    'artist_logo',
    'back',
    'thumbnail',
  };

  static const List<String> _imageRolePriority = [
    'front',
    'artist_avatar',
    'thumbnail',
    'artist_logo',
    'artist_banner',
    'back',
  ];

  static const Set<String> _primaryCoverRoles = {
    'front',
    'thumbnail',
    'artist_avatar',
  };

  static const Set<String> _collectionTileEntityTypes = {
    'playlist',
    'tag',
    'album',
    'artist',
    'work',
  };

  static const Map<String, String> _imageExtToMime = {
    'png': 'image/png',
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'webp': 'image/webp',
    'gif': 'image/gif',
    'bmp': 'image/bmp',
    'tif': 'image/tiff',
    'tiff': 'image/tiff',
    'avif': 'image/avif',
    'heic': 'image/heic',
    'heif': 'image/heic',
  };

  static int _rolePriority(String? role) {
    if (role == null) return _imageRolePriority.length;
    final idx = _imageRolePriority.indexOf(role);
    return idx >= 0 ? idx : _imageRolePriority.length;
  }

  Map<String, dynamic>? _findImageByImageHash(String imageHash) {
    for (final item in images) {
      if (item['image_hash'] == imageHash) {
        return item;
      }
    }
    return null;
  }

  List<Map<String, dynamic>> _sortedEntityImageLinks(
    String entityId, {
    String? roleFilter,
  }) {
    final links = entityImages.where((l) {
      if (l['entity_id'] != entityId) return false;
      if (roleFilter != null && l['role'] != roleFilter) return false;
      return true;
    }).toList();
    links.sort((a, b) {
      final pa = _rolePriority(a['role'] as String?);
      final pb = _rolePriority(b['role'] as String?);
      if (pa != pb) return pa.compareTo(pb);
      final ha = (a['image_hash'] as String?) ?? '';
      final hb = (b['image_hash'] as String?) ?? '';
      return ha.compareTo(hb);
    });
    return links;
  }

  Map<String, dynamic> ingestImage(Map<String, dynamic> params) {
    final pathRes = reqString(params, 'source_path');
    if (pathRes.error != null) return pathRes.error!;
    final sourcePath = pathRes.value!;

    final sourceTypeOpt = optString(params, 'source_type', allowEmpty: false);
    if (sourceTypeOpt.error != null) return sourceTypeOpt.error!;
    final sourceType = sourceTypeOpt.value?.trim() ?? 'local_import';

    final noteOpt = optString(params, 'note');
    if (noteOpt.error != null) return noteOpt.error!;
    final note = noteOpt.value;

    final fileName = sourcePath.split('/').last.split('\\').last;
    final dotIdx = fileName.lastIndexOf('.');
    final ext = (dotIdx > 0 && dotIdx < fileName.length - 1)
        ? fileName.substring(dotIdx + 1).toLowerCase()
        : '';
    final mimeType = _imageExtToMime[ext];
    if (mimeType == null) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Unsupported or non-image file format for '$sourcePath'",
      );
    }

    final fileHash = MockLyraSeed.deterministicHex64('image:$sourcePath');
    final imageHash = fileHash;
    final existing = _findImageByImageHash(imageHash);
    if (existing != null) {
      final existingMime = (existing['mime_type'] as String?) ?? mimeType;
      return MockLyraStateBase.ok({
        'image_hash': existing['image_hash'],
        'file_hash': existing['file_hash'],
        'path': MockLyraSeed.buildCasObjectPath(
          existing['file_hash'] as String,
          existingMime,
        ),
        'mime_type': existingMime,
        'width': existing['width'] ?? 1600,
        'height': existing['height'] ?? 1600,
        'file_size': existing['file_size'] ?? 1024000,
        'dominant_color': existing['dominant_color'] ?? '#1E3A8A',
      });
    }

    final now = DateTime.now().toUtc().toIso8601String();
    final dominantColor = '#${fileHash.substring(0, 6).toUpperCase()}';
    const width = 1600;
    const height = 1600;
    const fileSize = 1024000;

    if (findAsset(fileHash) == null) {
      assets.add({
        'file_hash': fileHash,
        'mime_type': mimeType,
        'asset_type': 'image',
        'file_size': fileSize,
        'created_at': now,
        'verified': true,
      });
    }
    images.add({
      'image_hash': imageHash,
      'file_hash': fileHash,
      'width': width,
      'height': height,
      'dominant_color': dominantColor,
      'mime_type': mimeType,
      'file_size': fileSize,
      'color_format': (mimeType == 'image/png' || mimeType == 'image/webp')
          ? '32-bit RGBA'
          : '24-bit RGB',
    });
    sourceData.add({
      'id': nextId('src'),
      'file_hash': fileHash,
      'source_type': sourceType,
      'original_path': sourcePath,
      'created_at': now,
      'note': note ?? '',
    });

    return MockLyraStateBase.ok({
      'image_hash': imageHash,
      'file_hash': fileHash,
      'path': MockLyraSeed.buildCasObjectPath(fileHash, mimeType),
      'mime_type': mimeType,
      'width': width,
      'height': height,
      'file_size': fileSize,
      'dominant_color': dominantColor,
    });
  }

  Map<String, dynamic> setEntityImage(Map<String, dynamic> params) {
    final entityRes = reqString(params, 'entity_id');
    if (entityRes.error != null) return entityRes.error!;
    final hashRes = reqString(params, 'image_hash');
    if (hashRes.error != null) return hashRes.error!;
    final roleRes = reqString(params, 'role');
    if (roleRes.error != null) return roleRes.error!;
    final replaceOpt = optBool(params, 'replace_role');
    if (replaceOpt.error != null) return replaceOpt.error!;

    final entityId = entityRes.value!;
    final imageHash = hashRes.value!;
    final role = roleRes.value!;

    if (!_allowedImageRoles.contains(role)) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Invalid image role: '$role'",
      );
    }
    if (entityTypeOf(entityId) == null) {
      return MockLyraStateBase.err(
        404,
        'EntityNotFound',
        'Entity not found: $entityId',
      );
    }
    final img = _findImageByImageHash(imageHash);
    if (img == null) {
      return MockLyraStateBase.err(
        404,
        'NotFound',
        'Image not found: $imageHash',
      );
    }

    final replaceRole =
        replaceOpt.value ?? _singleSlotImageRoles.contains(role);
    if (replaceRole) {
      entityImages.removeWhere(
        (l) => l['entity_id'] == entityId && l['role'] == role,
      );
    }
    // Enforce SQLite Entity_Images PRIMARY KEY (entity_id, image_hash)
    // matching Core's `INSERT OR REPLACE INTO Entity_Images`.
    entityImages.removeWhere(
      (l) => l['entity_id'] == entityId && l['image_hash'] == imageHash,
    );
    entityImages.add({
      'entity_id': entityId,
      'image_hash': imageHash,
      'role': role,
    });

    final fileHash = img['file_hash'] as String;
    final mime = (img['mime_type'] as String?) ?? 'image/jpeg';
    return MockLyraStateBase.ok({
      'entity_id': entityId,
      'image_hash': img['image_hash'],
      'file_hash': fileHash,
      'path': MockLyraSeed.buildCasObjectPath(fileHash, mime),
      'mime_type': mime,
      'width': img['width'] ?? 0,
      'height': img['height'] ?? 0,
      'dominant_color': img['dominant_color'] ?? '',
      'role': role,
      if (img['file_size'] != null) 'file_size': img['file_size'],
    });
  }

  Map<String, dynamic> unlinkEntityImage(Map<String, dynamic> params) {
    final entityRes = reqString(params, 'entity_id');
    if (entityRes.error != null) return entityRes.error!;
    final hashOpt = optString(params, 'image_hash', allowEmpty: false);
    if (hashOpt.error != null) return hashOpt.error!;
    final roleOpt = optString(params, 'role', allowEmpty: false);
    if (roleOpt.error != null) return roleOpt.error!;

    final entityId = entityRes.value!;
    final imageHash = hashOpt.value?.trim();
    final role = roleOpt.value?.trim();

    if (role != null && !_allowedImageRoles.contains(role)) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Invalid image role: '$role'",
      );
    }
    if (imageHash == null && role == null) {
      return MockLyraStateBase.err(
        400,
        'MissingParameter',
        "At least one of 'image_hash' or 'role' must be provided",
      );
    }
    if (entityTypeOf(entityId) == null) {
      return MockLyraStateBase.err(
        404,
        'EntityNotFound',
        'Entity not found: $entityId',
      );
    }

    final before = entityImages.length;
    entityImages.removeWhere((l) {
      if (l['entity_id'] != entityId) return false;
      if (imageHash != null && l['image_hash'] != imageHash) return false;
      if (role != null && l['role'] != role) return false;
      return true;
    });
    final removedCount = before - entityImages.length;
    if (removedCount == 0) {
      return MockLyraStateBase.err(
        404,
        'RelationNotFound',
        'No matching image link found for entity: $entityId',
      );
    }

    return MockLyraStateBase.ok({
      'entity_id': entityId,
      'removed_count': removedCount,
    });
  }

  Map<String, dynamic> listImages(Map<String, dynamic> params) {
    final pageErr = validatePagination(params, defaultLimit: 50, maxLimit: 200);
    if (pageErr != null) return pageErr;
    final p = extractPagination(params, defaultLimit: 50);

    final entityOpt = optString(params, 'entity_id', allowEmpty: false);
    if (entityOpt.error != null) return entityOpt.error!;
    final entityId = entityOpt.value?.trim();

    List<Map<String, dynamic>> candidates;
    if (entityId == null) {
      candidates = images.map(_formatListImageItem).toList();
    } else {
      final entityType = entityTypeOf(entityId);
      if (entityType == null) {
        return MockLyraStateBase.err(
          404,
          'EntityNotFound',
          'Entity not found: $entityId',
        );
      }
      final seenHashes = <String>{};
      final collected = <Map<String, dynamic>>[];

      void addEntityDirectImages(String targetId) {
        for (final link in _sortedEntityImageLinks(targetId)) {
          final hash = link['image_hash'] as String;
          if (seenHashes.add(hash)) {
            final img = _findImageByImageHash(hash);
            if (img != null) {
              collected.add(_formatListImageItem(img));
            }
          }
        }
      }

      void addTrackAndAlbumImages(String trackId) {
        addEntityDirectImages(trackId);
        for (final link in trackAlbums) {
          if (link['track_id'] == trackId) {
            addEntityDirectImages(link['album_id'] as String);
          }
        }
      }

      switch (entityType) {
        case 'playlist':
          addEntityDirectImages(entityId);
          for (final trackId in playlistTracks[entityId] ?? const <String>[]) {
            addTrackAndAlbumImages(trackId);
          }
          break;
        case 'tag':
          addEntityDirectImages(entityId);
          for (final link in entityTags) {
            if (link['tag_id'] != entityId) continue;
            final targetId = link['entity_id']!;
            final targetType = entityTypeOf(targetId);
            if (targetType == 'track') {
              addTrackAndAlbumImages(targetId);
            } else {
              addEntityDirectImages(targetId);
            }
          }
          break;
        case 'album':
          addEntityDirectImages(entityId);
          final albumTracks =
              trackAlbums.where((l) => l['album_id'] == entityId).toList()
                ..sort(
                  (a, b) => ((a['position'] as int?) ?? 0).compareTo(
                    (b['position'] as int?) ?? 0,
                  ),
                );
          for (final link in albumTracks) {
            addEntityDirectImages(link['track_id'] as String);
          }
          break;
        case 'artist':
          addEntityDirectImages(entityId);
          final trackIds = trackArtists
              .where((l) => l['artist_id'] == entityId)
              .map((l) => l['track_id'] as String)
              .toList();
          for (final link in trackAlbums) {
            if (trackIds.contains(link['track_id'])) {
              addEntityDirectImages(link['album_id'] as String);
            }
          }
          for (final trackId in trackIds) {
            addEntityDirectImages(trackId);
          }
          break;
        case 'track':
          addTrackAndAlbumImages(entityId);
          break;
        case 'work':
          addEntityDirectImages(entityId);
          for (final track in tracks) {
            if (track['work_id'] == entityId) {
              addTrackAndAlbumImages(track['id'] as String);
            }
          }
          break;
      }
      candidates = collected;
    }

    if (p.search != null) {
      final q = p.search!.toLowerCase();
      candidates = candidates.where((item) {
        final imageHash = (item['image_hash'] as String?) ?? '';
        final fileHash = (item['file_hash'] as String?) ?? '';
        final sourceLabel = (item['source_label'] as String?) ?? '';
        if (imageHash.toLowerCase().contains(q) ||
            fileHash.toLowerCase().contains(q) ||
            sourceLabel.toLowerCase().contains(q)) {
          return true;
        }
        return _imageMatchesSearchQuery(imageHash, q);
      }).toList();
    }

    return MockLyraStateBase.ok(paginate(candidates, p.offset, p.limit));
  }

  String _entityDisplayName(String entityId) {
    final album = findById(albums, entityId);
    if (album != null) return (album['title'] as String?) ?? '';
    final track = findById(tracks, entityId);
    if (track != null) return (track['title'] as String?) ?? '';
    final artist = findById(artists, entityId);
    if (artist != null) return (artist['name'] as String?) ?? '';
    final playlist = findById(playlists, entityId);
    if (playlist != null) return (playlist['title'] as String?) ?? '';
    final work = findById(works, entityId);
    if (work != null) return (work['title'] as String?) ?? '';
    final tag = findById(tags, entityId);
    if (tag != null) return (tag['name'] as String?) ?? '';
    return '';
  }

  String _sourceLabelForImage(String imageHash, String fileHash) {
    const typePriority = [
      'album',
      'track',
      'artist',
      'playlist',
      'work',
      'tag',
    ];
    String bestLabel = '';
    int bestRank = typePriority.length + 1;
    for (final link in entityImages) {
      if (link['image_hash'] != imageHash) continue;
      final eid = link['entity_id'] as String?;
      if (eid == null) continue;
      final eType = entityTypeOf(eid);
      final name = _entityDisplayName(eid);
      if (name.isEmpty) continue;
      final rank = eType != null ? typePriority.indexOf(eType) : -1;
      final effectiveRank = rank >= 0 ? rank : typePriority.length;
      if (effectiveRank < bestRank) {
        bestRank = effectiveRank;
        bestLabel = name;
      }
    }
    if (bestLabel.isNotEmpty) return bestLabel;
    for (final src in sourceData) {
      if (src['file_hash'] == fileHash) {
        final orig = (src['original_path'] as String?) ?? '';
        if (orig.isNotEmpty) {
          return orig.split('/').last.split('\\').last;
        }
      }
    }
    return imageHash.length > 12 ? imageHash.substring(0, 12) : imageHash;
  }

  bool _imageMatchesSearchQuery(String imageHash, String lowerQuery) {
    for (final link in entityImages) {
      if (link['image_hash'] != imageHash) continue;
      final eid = link['entity_id'] as String?;
      if (eid == null) continue;
      if (_entityDisplayName(eid).toLowerCase().contains(lowerQuery)) {
        return true;
      }
      // Also match tracks/artists belonging to a linked album.
      if (findById(albums, eid) != null) {
        for (final ta in trackAlbums) {
          if (ta['album_id'] != eid) continue;
          final tid = ta['track_id'] as String;
          if (_entityDisplayName(tid).toLowerCase().contains(lowerQuery)) {
            return true;
          }
          for (final trArt in trackArtists) {
            if (trArt['track_id'] == tid &&
                _entityDisplayName(
                  trArt['artist_id'] as String,
                ).toLowerCase().contains(lowerQuery)) {
              return true;
            }
          }
        }
      }
    }
    return false;
  }

  Map<String, dynamic> getTagCover(Map<String, dynamic> params) {
    final idRes = reqString(params, 'tag_id');
    if (idRes.error != null) return idRes.error!;
    final tagId = idRes.value!;
    if (findById(tags, tagId) == null) {
      return MockLyraStateBase.err(404, 'TagNotFound', 'Tag not found: $tagId');
    }
    var cover = _resolveDirectImage(
      tagId,
      rolesFilter: _primaryCoverRoles,
      isCustom: true,
    );
    if (cover == null) {
      for (final link in entityTags) {
        if (link['tag_id'] != tagId) continue;
        final targetId = link['entity_id']!;
        final targetType = entityTypeOf(targetId);
        if (targetType == 'track') {
          cover = _resolveTrackCoverRaw(targetId, markCustom: false);
        } else if (targetType == 'album') {
          cover = _resolveAlbumCoverRaw(targetId, markCustom: false);
        }
        if (cover != null) break;
      }
    }
    if (cover == null) {
      return MockLyraStateBase.err(
        404,
        'NotFound',
        'No cover art found for tag: $tagId',
      );
    }
    return MockLyraStateBase.ok(cover);
  }

  Map<String, dynamic> getWorkCover(Map<String, dynamic> params) {
    final idRes = reqString(params, 'work_id');
    if (idRes.error != null) return idRes.error!;
    final workId = idRes.value!;
    if (findById(works, workId) == null) {
      return MockLyraStateBase.err(
        404,
        'WorkNotFound',
        'Work not found: $workId',
      );
    }
    var cover = _resolveDirectImage(
      workId,
      rolesFilter: _primaryCoverRoles,
      isCustom: true,
    );
    if (cover == null) {
      for (final track in tracks) {
        if (track['work_id'] != workId) continue;
        cover = _resolveTrackCoverRaw(track['id'] as String, markCustom: false);
        if (cover != null) break;
      }
    }
    if (cover == null) {
      return MockLyraStateBase.err(
        404,
        'NotFound',
        'No cover art found for work: $workId',
      );
    }
    return MockLyraStateBase.ok(cover);
  }

  Map<String, dynamic> getCollectionCoverTiles(Map<String, dynamic> params) {
    final idRes = reqString(params, 'entity_id');
    if (idRes.error != null) return idRes.error!;
    final entityId = idRes.value!;

    int maxTiles = 9;
    if (params.containsKey('max_tiles') && params['max_tiles'] != null) {
      final rawMax = params['max_tiles'];
      if (rawMax is! int) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Parameter 'max_tiles' must be an integer",
        );
      }
      if (rawMax < 1 || rawMax > 16) {
        return MockLyraStateBase.err(
          400,
          'OutOfRange',
          "Parameter 'max_tiles' must be between 1 and 16",
        );
      }
      maxTiles = rawMax;
    }

    final entityType = entityTypeOf(entityId);
    if (entityType == null) {
      return MockLyraStateBase.err(
        404,
        'EntityNotFound',
        'Entity not found: $entityId',
      );
    }
    if (!_collectionTileEntityTypes.contains(entityType)) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Entity type '$entityType' does not support collection cover tiles",
      );
    }

    // Custom mode: entity has a direct primary cover (`front`, `thumbnail`, `artist_avatar`).
    final primaryLinks = _sortedEntityImageLinks(
      entityId,
    ).where((l) => _primaryCoverRoles.contains(l['role'])).toList();
    if (primaryLinks.isNotEmpty) {
      final best = primaryLinks.first;
      final img = _findImageByImageHash(best['image_hash'] as String);
      if (img != null) {
        final primary = _formatCoverResult(
          img,
          roleOverride: best['role'] as String?,
          isCustom: true,
        );
        return MockLyraStateBase.ok({
          'entity_id': entityId,
          'entity_type': entityType,
          'mode': 'custom',
          'primary': primary,
          'tiles': [primary],
        });
      }
    }

    // Mosaic mode: collect up to maxTiles distinct-by-image_hash covers.
    final seenHashes = <String>{};
    final tiles = <Map<String, dynamic>>[];

    void tryAddCover(Map<String, dynamic>? candidate) {
      if (candidate == null || tiles.length >= maxTiles) return;
      final hash = candidate['image_hash'] as String?;
      if (hash == null || hash.isEmpty || !seenHashes.add(hash)) return;
      tiles.add({...candidate, 'is_custom': false});
    }

    switch (entityType) {
      case 'playlist':
        for (final trackId in playlistTracks[entityId] ?? const <String>[]) {
          if (tiles.length >= maxTiles) break;
          tryAddCover(_resolveTrackCoverRaw(trackId, markCustom: false));
        }
        break;
      case 'tag':
        for (final link in entityTags) {
          if (tiles.length >= maxTiles) break;
          if (link['tag_id'] != entityId) continue;
          final targetId = link['entity_id']!;
          final targetType = entityTypeOf(targetId);
          if (targetType == 'track') {
            tryAddCover(_resolveTrackCoverRaw(targetId, markCustom: false));
          } else if (targetType == 'album') {
            tryAddCover(_resolveAlbumCoverRaw(targetId, markCustom: false));
          }
        }
        break;
      case 'album':
        final albumTracks =
            trackAlbums.where((l) => l['album_id'] == entityId).toList()..sort(
              (a, b) => ((a['position'] as int?) ?? 0).compareTo(
                (b['position'] as int?) ?? 0,
              ),
            );
        for (final link in albumTracks) {
          if (tiles.length >= maxTiles) break;
          tryAddCover(
            _resolveDirectImage(link['track_id'] as String, isCustom: false),
          );
        }
        break;
      case 'artist':
        final trackIds = trackArtists
            .where((l) => l['artist_id'] == entityId)
            .map((l) => l['track_id'] as String)
            .toList();
        final albumIds = <String>{};
        for (final link in trackAlbums) {
          if (trackIds.contains(link['track_id'])) {
            albumIds.add(link['album_id'] as String);
          }
        }
        for (final albumId in albumIds) {
          if (tiles.length >= maxTiles) break;
          tryAddCover(_resolveAlbumCoverRaw(albumId, markCustom: false));
        }
        for (final trackId in trackIds) {
          if (tiles.length >= maxTiles) break;
          tryAddCover(_resolveDirectImage(trackId, isCustom: false));
        }
        break;
      case 'work':
        for (final track in tracks) {
          if (tiles.length >= maxTiles) break;
          if (track['work_id'] != entityId) continue;
          tryAddCover(
            _resolveTrackCoverRaw(track['id'] as String, markCustom: false),
          );
        }
        break;
    }

    if (tiles.isEmpty) {
      return MockLyraStateBase.ok({
        'entity_id': entityId,
        'entity_type': entityType,
        'mode': 'empty',
        'primary': null,
        'tiles': <Map<String, dynamic>>[],
      });
    }

    return MockLyraStateBase.ok({
      'entity_id': entityId,
      'entity_type': entityType,
      'mode': 'mosaic',
      'primary': tiles.first,
      'tiles': tiles,
    });
  }

  Map<String, dynamic>? _resolveAlbumCoverRaw(
    String albumId, {
    bool markCustom = true,
  }) {
    final direct = _resolveDirectImage(
      albumId,
      rolesFilter: _primaryCoverRoles,
      isCustom: markCustom,
    );
    if (direct != null) return direct;
    final albumTracks =
        trackAlbums.where((l) => l['album_id'] == albumId).toList()..sort(
          (a, b) => ((a['position'] as int?) ?? 0).compareTo(
            (b['position'] as int?) ?? 0,
          ),
        );
    for (final link in albumTracks) {
      final trackCover = _resolveDirectImage(
        link['track_id'] as String,
        isCustom: false,
      );
      if (trackCover != null) return trackCover;
    }
    return null;
  }

  Map<String, dynamic>? _resolveTrackCoverRaw(
    String trackId, {
    bool markCustom = true,
  }) {
    final direct = _resolveDirectImage(trackId, isCustom: markCustom);
    if (direct != null) return direct;
    final albumLinks =
        trackAlbums.where((l) => l['track_id'] == trackId).toList()
          ..sort(compareTrackAlbumPrimary);
    final albumLink = albumLinks.firstOrNull;
    if (albumLink != null) {
      return _resolveDirectImage(
        albumLink['album_id'] as String,
        isCustom: false,
      );
    }
    return null;
  }

  Map<String, dynamic> getAlbumCover(Map<String, dynamic> params) {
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
    final cover = _resolveAlbumCoverRaw(albumId);
    if (cover == null) {
      return MockLyraStateBase.err(
        404,
        'NotFound',
        'No cover art found for album: $albumId',
      );
    }
    return MockLyraStateBase.ok(cover);
  }

  Map<String, dynamic> getTrackCover(Map<String, dynamic> params) {
    final idRes = reqString(params, 'track_id');
    if (idRes.error != null) return idRes.error!;
    final trackId = idRes.value!;
    if (findById(tracks, trackId) == null) {
      return MockLyraStateBase.err(
        404,
        'TrackNotFound',
        'Track not found: $trackId',
      );
    }
    final cover = _resolveTrackCoverRaw(trackId);
    if (cover == null) {
      return MockLyraStateBase.err(
        404,
        'NotFound',
        'No cover art found for track: $trackId',
      );
    }
    return MockLyraStateBase.ok(cover);
  }

  Map<String, dynamic> getArtistCover(Map<String, dynamic> params) {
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
    var cover = _resolveDirectImage(
      artistId,
      roleFilter: 'artist_avatar',
      isCustom: true,
    );
    if (cover == null) {
      final trackIds = trackArtists
          .where((l) => l['artist_id'] == artistId)
          .map((l) => l['track_id'] as String)
          .toList();
      for (final link in trackAlbums) {
        if (trackIds.contains(link['track_id'])) {
          cover = _resolveDirectImage(
            link['album_id'] as String,
            isCustom: false,
          );
          if (cover != null) break;
        }
      }
      if (cover == null) {
        for (final trackId in trackIds) {
          cover = _resolveDirectImage(trackId, isCustom: false);
          if (cover != null) break;
        }
      }
    }
    if (cover == null) {
      return MockLyraStateBase.err(
        404,
        'NotFound',
        'No cover art found for artist: $artistId',
      );
    }
    return MockLyraStateBase.ok(cover);
  }

  Map<String, dynamic> getPlaylistCover(Map<String, dynamic> params) {
    final idRes = reqString(params, 'playlist_id');
    if (idRes.error != null) return idRes.error!;
    final playlistId = idRes.value!;
    if (findById(playlists, playlistId) == null) {
      return MockLyraStateBase.err(
        404,
        'PlaylistNotFound',
        'Playlist not found: $playlistId',
      );
    }
    var cover = _resolveDirectImage(
      playlistId,
      rolesFilter: _primaryCoverRoles,
      isCustom: true,
    );
    if (cover == null) {
      for (final trackId in playlistTracks[playlistId] ?? const <String>[]) {
        cover = _resolveTrackCoverRaw(trackId, markCustom: false);
        if (cover != null) break;
      }
    }
    if (cover == null) {
      return MockLyraStateBase.err(
        404,
        'NotFound',
        'No cover art found for playlist: $playlistId',
      );
    }
    return MockLyraStateBase.ok(cover);
  }

  Map<String, dynamic> getEntityImages(Map<String, dynamic> params) {
    final idRes = reqString(params, 'entity_id');
    if (idRes.error != null) return idRes.error!;
    final roleOpt = optString(params, 'role', allowEmpty: false);
    if (roleOpt.error != null) return roleOpt.error!;

    final entityId = idRes.value!;
    if (entityTypeOf(entityId) == null) {
      return MockLyraStateBase.err(
        404,
        'NotFound',
        'Entity not found: $entityId',
      );
    }
    final roleFilter = roleOpt.value?.trim();
    if (roleFilter != null && !_allowedImageRoles.contains(roleFilter)) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Invalid image role: '$roleFilter'",
      );
    }
    final links = _sortedEntityImageLinks(entityId, roleFilter: roleFilter);
    final results = <Map<String, dynamic>>[];
    for (final link in links) {
      final img = findImage(link['image_hash'] as String);
      if (img != null) {
        results.add(
          _formatCoverResult(
            img,
            roleOverride: link['role'] as String?,
            isCustom: true,
          ),
        );
      }
    }
    return MockLyraStateBase.ok(results);
  }

  Map<String, dynamic>? _resolveDirectImage(
    String entityId, {
    String? roleFilter,
    Set<String>? rolesFilter,
    bool isCustom = true,
  }) {
    var links = _sortedEntityImageLinks(entityId, roleFilter: roleFilter);
    if (rolesFilter != null) {
      links = links.where((l) => rolesFilter.contains(l['role'])).toList();
    }
    if (links.isEmpty) return null;
    final preferred = links.first;
    final img = findImage(preferred['image_hash'] as String);
    if (img == null) return null;
    return _formatCoverResult(
      img,
      roleOverride: preferred['role'] as String?,
      isCustom: isCustom,
    );
  }

  Map<String, dynamic> _formatListImageItem(Map<String, dynamic> img) {
    final imageHash = img['image_hash'] as String;
    final fileHash = img['file_hash'] as String;
    final mime = (img['mime_type'] as String?) ?? 'image/jpeg';
    final refCount = entityImages
        .where((l) => l['image_hash'] == imageHash)
        .length;
    final sourceLabel = _sourceLabelForImage(imageHash, fileHash);
    return {
      'image_hash': imageHash,
      'file_hash': fileHash,
      'path': MockLyraSeed.buildCasObjectPath(fileHash, mime),
      'mime_type': mime,
      'width': img['width'] ?? 0,
      'height': img['height'] ?? 0,
      'file_size': img['file_size'] ?? 0,
      'dominant_color': img['dominant_color'] ?? '',
      'reference_count': refCount,
      if (sourceLabel.isNotEmpty) 'source_label': sourceLabel,
    };
  }

  Map<String, dynamic> _formatCoverResult(
    Map<String, dynamic> img, {
    String? roleOverride,
    bool? isCustom,
  }) {
    final fileHash = img['file_hash'] as String;
    final mime = (img['mime_type'] as String?) ?? 'image/jpeg';
    return {
      'image_hash': img['image_hash'],
      'file_hash': fileHash,
      'path': MockLyraSeed.buildCasObjectPath(fileHash, mime),
      'mime_type': mime,
      'width': img['width'] ?? 0,
      'height': img['height'] ?? 0,
      'dominant_color': img['dominant_color'] ?? '',
      'role': roleOverride ?? img['role'] ?? '',
      'is_custom': ?isCustom,
      if (img['file_size'] != null) 'file_size': img['file_size'],
      if (img['color_format'] != null) 'color_format': img['color_format'],
    };
  }

  // ---------------------------------------------------------------------------
  // Domain: Tags & Entity_Tag
  // ---------------------------------------------------------------------------

  Map<String, dynamic> listTags(Map<String, dynamic> params) {
    final errRes = validatePagination(params);
    if (errRes != null) return errRes;
    final p = extractPagination(params);

    String? categoryFilter;
    if (params.containsKey('category') && params['category'] != null) {
      final rawCat = params['category'];
      if (rawCat is! String || rawCat.trim().isEmpty) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Parameter 'category' must be a non-empty string",
        );
      }
      categoryFilter = rawCat.trim().toLowerCase();
    }

    var filtered = tags;
    if (categoryFilter != null) {
      filtered = filtered
          .where(
            (t) =>
                ((t['category'] as String?) ?? '').toLowerCase() ==
                categoryFilter,
          )
          .toList();
    }
    if (p.search != null) {
      final q = p.search!.toLowerCase();
      filtered = filtered
          .where(
            (t) => ((t['name'] as String?) ?? '').toLowerCase().contains(q),
          )
          .toList();
    }
    return MockLyraStateBase.ok(paginate(filtered, p.offset, p.limit));
  }

  Map<String, dynamic> createTag(Map<String, dynamic> params) {
    final nameRes = reqString(params, 'name');
    if (nameRes.error != null) return nameRes.error!;
    final idOpt = optString(params, 'id');
    if (idOpt.error != null) return idOpt.error!;

    String category = 'general';
    if (params.containsKey('category') && params['category'] != null) {
      final rawCat = params['category'];
      if (rawCat is! String || rawCat.trim().isEmpty) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Parameter 'category' must be a non-empty string",
        );
      }
      category = rawCat.trim();
    }
    final trimmedName = nameRes.value!;
    final duplicate = tags.any(
      (t) => (t['name'] as String).toLowerCase() == trimmedName.toLowerCase(),
    );
    if (duplicate) {
      return MockLyraStateBase.err(
        409,
        'Conflict',
        'Tag already exists: $trimmedName',
      );
    }

    final id = (idOpt.value != null && idOpt.value!.isNotEmpty)
        ? idOpt.value!
        : nextId('tag');
    final record = <String, dynamic>{
      'id': id,
      'name': trimmedName,
      'category': category,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    };
    tags.add(record);
    return MockLyraStateBase.ok(
      cloneMap(record),
      code: 201,
      message: 'Create Tag success.',
    );
  }

  Map<String, dynamic> updateTag(Map<String, dynamic> params) {
    final idRes = reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final id = idRes.value!;

    final hasName = params.containsKey('name');
    final hasCategory = params.containsKey('category');
    if (!hasName && !hasCategory) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        'At least one of name or category must be provided',
      );
    }

    String? newName;
    if (hasName) {
      final rawName = params['name'];
      if (rawName is! String ||
          rawName.trim().isEmpty ||
          hasControlChars(rawName)) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Parameter 'name' must be a non-empty single-line string",
        );
      }
      newName = rawName.trim();
    }

    String? newCategory;
    if (hasCategory) {
      final rawCat = params['category'];
      if (rawCat is! String ||
          rawCat.trim().isEmpty ||
          hasControlChars(rawCat)) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Parameter 'category' must be a non-empty single-line string",
        );
      }
      newCategory = rawCat.trim();
    }

    final tag = findById(tags, id);
    if (tag == null) {
      return MockLyraStateBase.err(404, 'TagNotFound', 'Tag not found: $id');
    }

    if (newName != null) {
      final duplicate = tags.any(
        (t) =>
            t['id'] != id &&
            (t['name'] as String).toLowerCase() == newName!.toLowerCase(),
      );
      if (duplicate) {
        return MockLyraStateBase.err(
          409,
          'Conflict',
          'Tag already exists: $newName',
        );
      }
      tag['name'] = newName;
    }
    if (newCategory != null) {
      tag['category'] = newCategory;
    }

    return MockLyraStateBase.ok(cloneMap(tag), message: 'Update Tag success.');
  }

  Map<String, dynamic> deleteTag(Map<String, dynamic> params) {
    final idRes = reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final id = idRes.value!;
    final idx = tags.indexWhere((t) => t['id'] == id);
    if (idx < 0) {
      return MockLyraStateBase.err(404, 'TagNotFound', 'Tag not found: $id');
    }
    tags.removeAt(idx);
    entityTags.removeWhere((e) => e['tag_id'] == id);
    return MockLyraStateBase.ok({'id': id}, message: 'Delete Tag success.');
  }

  Map<String, dynamic> assignTag(Map<String, dynamic> params) {
    final entityRes = reqString(params, 'entity_id');
    if (entityRes.error != null) return entityRes.error!;
    final tagRes = reqString(params, 'tag_id');
    if (tagRes.error != null) return tagRes.error!;
    final entityTypeErr = _validateOptionalTagEntityType(params['entity_type']);
    if (entityTypeErr != null) return entityTypeErr;

    final entityId = entityRes.value!;
    final tagId = tagRes.value!;
    final expectedType = params['entity_type'] as String?;
    final actualType = contentEntityTypeOf(entityId);
    if (actualType == null ||
        (expectedType != null && actualType != expectedType)) {
      return MockLyraStateBase.err(
        404,
        'NotFound',
        'Entity not found: $entityId',
      );
    }
    if (findById(tags, tagId) == null) {
      return MockLyraStateBase.err(404, 'TagNotFound', 'Tag not found: $tagId');
    }
    final exists = entityTags.any(
      (e) => e['entity_id'] == entityId && e['tag_id'] == tagId,
    );
    if (!exists) {
      entityTags.add({'entity_id': entityId, 'tag_id': tagId});
    }
    return MockLyraStateBase.ok(
      {'entity_id': entityId, 'tag_id': tagId},
      code: 201,
      message: 'Assign Tag success.',
    );
  }

  Map<String, dynamic> removeTag(Map<String, dynamic> params) {
    final entityRes = reqString(params, 'entity_id');
    if (entityRes.error != null) return entityRes.error!;
    final tagRes = reqString(params, 'tag_id');
    if (tagRes.error != null) return tagRes.error!;
    final entityTypeErr = _validateOptionalTagEntityType(params['entity_type']);
    if (entityTypeErr != null) return entityTypeErr;

    final entityId = entityRes.value!;
    final tagId = tagRes.value!;
    final expectedType = params['entity_type'] as String?;
    final actualType = contentEntityTypeOf(entityId);
    if (actualType == null ||
        (expectedType != null && actualType != expectedType)) {
      return MockLyraStateBase.err(
        404,
        'NotFound',
        'Entity not found: $entityId',
      );
    }

    final before = entityTags.length;
    entityTags.removeWhere(
      (e) => e['entity_id'] == entityId && e['tag_id'] == tagId,
    );
    if (entityTags.length == before) {
      return MockLyraStateBase.err(
        404,
        'RelationNotFound',
        'Tag $tagId is not assigned to $entityId',
      );
    }
    return MockLyraStateBase.ok({
      'entity_id': entityId,
      'tag_id': tagId,
    }, message: 'Remove Tag success.');
  }

  Map<String, dynamic> getEntityTags(Map<String, dynamic> params) {
    final entityRes = reqString(params, 'entity_id');
    if (entityRes.error != null) return entityRes.error!;
    final entityTypeErr = _validateOptionalTagEntityType(params['entity_type']);
    if (entityTypeErr != null) return entityTypeErr;

    final entityId = entityRes.value!;
    final expectedType = params['entity_type'] as String?;
    final actualType = contentEntityTypeOf(entityId);
    if (actualType == null ||
        (expectedType != null && actualType != expectedType)) {
      return MockLyraStateBase.err(
        404,
        'NotFound',
        'Entity not found: $entityId',
      );
    }
    final tagIds = entityTags
        .where((e) => e['entity_id'] == entityId)
        .map((e) => e['tag_id']!)
        .toSet();
    final matchedTags = tags
        .where((t) => tagIds.contains(t['id']))
        .map(cloneMap)
        .toList();
    return MockLyraStateBase.ok(matchedTags);
  }

  Map<String, dynamic> getTagEntities(Map<String, dynamic> params) {
    final tagRes = reqString(params, 'tag_id');
    if (tagRes.error != null) return tagRes.error!;
    final entityTypeErr = _validateOptionalTagEntityType(params['entity_type']);
    if (entityTypeErr != null) return entityTypeErr;

    final tagId = tagRes.value!;
    final filterType = params['entity_type'] as String?;
    if (findById(tags, tagId) == null) {
      return MockLyraStateBase.err(404, 'TagNotFound', 'Tag not found: $tagId');
    }

    final results = <Map<String, String>>[];
    for (final link in entityTags) {
      if (link['tag_id'] != tagId) continue;
      final entityId = link['entity_id']!;
      final actualType = contentEntityTypeOf(entityId);
      if (actualType == null) continue;
      if (filterType != null && actualType != filterType) continue;
      results.add({'entity_id': entityId, 'entity_type': actualType});
    }
    results.sort((a, b) {
      final typeCmp = a['entity_type']!.compareTo(b['entity_type']!);
      if (typeCmp != 0) return typeCmp;
      return a['entity_id']!.compareTo(b['entity_id']!);
    });
    return MockLyraStateBase.ok(results);
  }

  Map<String, dynamic>? _validateOptionalTagEntityType(dynamic raw) {
    if (raw == null) return null;
    if (raw is! String || !MockLyraSeed.allowedTagEntityTypes.contains(raw)) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Parameter 'entity_type' must be one of ${MockLyraSeed.allowedTagEntityTypes.join(', ')}",
      );
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Domain: Source_Data
  // ---------------------------------------------------------------------------

  Map<String, dynamic> getSourceDataByAsset(Map<String, dynamic> params) {
    final rawHash =
        params['file_hash'] ??
        params['fileHash'] ??
        params['asset_hash'] ??
        params['hash'];
    if (rawHash == null) {
      return MockLyraStateBase.err(
        400,
        'MissingParameter',
        "Missing required parameter 'file_hash'",
      );
    }
    if (rawHash is! String) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Parameter 'file_hash' must be a string",
      );
    }
    if (rawHash.trim().isEmpty) {
      return MockLyraStateBase.err(
        400,
        'MissingParameter',
        "Missing required parameter 'file_hash'",
      );
    }
    final hash = rawHash.trim();
    if (findAsset(hash) == null) {
      return MockLyraStateBase.err(
        404,
        'AssetNotFound',
        'Asset not found: $hash',
      );
    }
    final record = sourceData.where((s) => s['file_hash'] == hash).lastOrNull;
    if (record == null) {
      return MockLyraStateBase.err(
        404,
        'NotFound',
        'No Source_Data found for asset: $hash',
      );
    }
    return MockLyraStateBase.ok(cloneMap(record));
  }

  Map<String, dynamic> createSourceData(Map<String, dynamic> params) {
    final hashRes = reqString(params, 'file_hash');
    if (hashRes.error != null) return hashRes.error!;
    final idOpt = optString(params, 'id');
    if (idOpt.error != null) return idOpt.error!;
    final typeOpt = optString(params, 'source_type');
    if (typeOpt.error != null) return typeOpt.error!;
    final pathOpt = optString(params, 'original_path');
    if (pathOpt.error != null) return pathOpt.error!;
    final noteOpt = optString(params, 'note');
    if (noteOpt.error != null) return noteOpt.error!;

    final trimmedHash = hashRes.value!;
    if (findAsset(trimmedHash) == null) {
      return MockLyraStateBase.err(
        404,
        'AssetNotFound',
        'Asset not found: $trimmedHash',
      );
    }
    final id = (idOpt.value != null && idOpt.value!.isNotEmpty)
        ? idOpt.value!
        : nextId('src');
    final record = <String, dynamic>{
      'id': id,
      'file_hash': trimmedHash,
      'source_type': typeOpt.value ?? '',
      'original_path': pathOpt.value ?? '',
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'note': noteOpt.value ?? '',
    };
    sourceData.add(record);
    return MockLyraStateBase.ok(
      cloneMap(record),
      code: 201,
      message: 'Create SourceData success.',
    );
  }

  // ---------------------------------------------------------------------------
  // Domain: Text & Entity_Text (Lyrics)
  // ---------------------------------------------------------------------------

  ({String? value, Map<String, dynamic>? error}) _validateOptionalTextLanguage(
    dynamic rawLang,
  ) {
    if (rawLang == null) {
      return (value: null, error: null);
    }
    if (rawLang is! String || hasControlChars(rawLang)) {
      return (
        value: null,
        error: MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Parameter 'language' must be a valid single-line string",
        ),
      );
    }
    if (utf8.encode(rawLang).length > MockLyraStateBase.maxLanguageBytes) {
      return (
        value: null,
        error: MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Parameter 'language' exceeds ${MockLyraStateBase.maxLanguageBytes} bytes",
        ),
      );
    }
    if (rawLang.isNotEmpty && rawLang.trim().isEmpty) {
      return (
        value: null,
        error: MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Parameter 'language' cannot be whitespace-only",
        ),
      );
    }
    return (value: rawLang.trim(), error: null);
  }

  @override
  Map<String, dynamic> saveText(Map<String, dynamic> params) {
    final entityRes = reqString(params, 'entity_id');
    if (entityRes.error != null) return entityRes.error!;
    final roleRes = reqString(params, 'role');
    if (roleRes.error != null) return roleRes.error!;
    final entityId = entityRes.value!;
    final role = roleRes.value!;

    if (!MockLyraSeed.allowedTextRoles.contains(role)) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Unsupported text role '$role'",
      );
    }

    final hasContent =
        params.containsKey('content') && params['content'] != null;
    final hasTextHash =
        params.containsKey('text_hash') && params['text_hash'] != null;
    if (!hasContent && !hasTextHash) {
      return MockLyraStateBase.err(
        400,
        'MissingParameter',
        "Provide either 'content' or 'text_hash'",
      );
    }
    if (hasContent && hasTextHash) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Provide only one of 'content' or 'text_hash', not both",
      );
    }

    // Validate all request parameters before entity existence lookup
    String? validatedTextHash;
    String? validatedNormalizedContent;
    String? validatedFormat;
    String validatedLanguage = '';
    int validatedContentBytes = 0;

    if (hasTextHash) {
      if (params.containsKey('format') || params.containsKey('language')) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "'format' and 'language' cannot be provided when attaching by 'text_hash'",
        );
      }
      final rawHash = params['text_hash'];
      if (rawHash is! String || rawHash.trim().isEmpty) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Invalid 'text_hash'",
        );
      }
      validatedTextHash = rawHash.trim();
    } else {
      final rawContent = params['content'];
      final rawFormat = params['format'];
      if (rawContent is! String) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Parameter 'content' must be a string",
        );
      }
      if (rawContent.trim().isEmpty ||
          hasDisallowedMultilineControlChars(rawContent)) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Parameter 'content' must be non-blank valid text without control characters",
        );
      }
      if (rawFormat == null) {
        return MockLyraStateBase.err(
          400,
          'MissingParameter',
          "Missing required parameter 'format'",
        );
      }
      if (rawFormat is! String || rawFormat.trim().isEmpty) {
        return MockLyraStateBase.err(400, 'InvalidValue', "Invalid 'format'");
      }
      if (!MockLyraSeed.allowedTextFormats.contains(rawFormat)) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Unsupported text format '$rawFormat'",
        );
      }
      final langRes = _validateOptionalTextLanguage(params['language']);
      if (langRes.error != null) return langRes.error!;
      validatedLanguage = langRes.value ?? '';
      validatedFormat = rawFormat;
      validatedNormalizedContent = rawContent
          .replaceAll('\r\n', '\n')
          .replaceAll('\r', '\n');
      validatedContentBytes = utf8.encode(validatedNormalizedContent).length;
      if (validatedContentBytes > MockLyraStateBase.maxTextContentBytes) {
        return MockLyraStateBase.err(
          400,
          'OutOfRange',
          'Text content exceeds 2 MiB maximum limit',
        );
      }
    }

    if (contentEntityTypeOf(entityId) == null) {
      return MockLyraStateBase.err(
        404,
        'NotFound',
        'Entity not found: $entityId',
      );
    }

    late Map<String, dynamic> textMeta;
    late String language;

    if (hasTextHash) {
      final existing = texts
          .where((t) => t['text_hash'] == validatedTextHash)
          .firstOrNull;
      if (existing == null) {
        return MockLyraStateBase.err(
          404,
          'NotFound',
          'Text not found: $validatedTextHash',
        );
      }
      textMeta = existing;
      language = (existing['language'] as String?) ?? '';
    } else {
      language = validatedLanguage;
      final textHash = MockLyraSeed.deterministicHex64(
        'text:$validatedFormat:$language:$validatedNormalizedContent',
      );
      final existing = texts
          .where((t) => t['text_hash'] == textHash)
          .firstOrNull;
      if (existing != null) {
        textMeta = existing;
      } else {
        final fileHash = MockLyraSeed.deterministicHex64('file:$textHash');
        if (findAsset(fileHash) == null) {
          assets.add({
            'file_hash': fileHash,
            'mime_type': MockLyraSeed.mimeTypeForTextFormat(validatedFormat!),
            'asset_type': 'text',
            'file_size': validatedContentBytes,
            'created_at': DateTime.now().toUtc().toIso8601String(),
            'verified': true,
          });
        }
        textMeta = {
          'text_hash': textHash,
          'file_hash': fileHash,
          'language': language,
          'encoding': 'utf-8',
          'format': validatedFormat,
        };
        texts.add(textMeta);
        textContents[textHash] = validatedNormalizedContent!;
      }
    }

    final textHash = textMeta['text_hash'] as String;
    final sameSlotCount = entityTexts.where((l) {
      if (l['entity_id'] != entityId ||
          l['role'] != role ||
          l['text_hash'] == textHash) {
        return false;
      }
      final linkedText = texts
          .where((t) => t['text_hash'] == l['text_hash'])
          .firstOrNull;
      return ((linkedText?['language'] as String?) ?? '') == language;
    }).length;

    // ON CONFLICT(entity_id, text_hash) DO UPDATE SET role = excluded.role
    final existingLink = entityTexts
        .where((l) => l['entity_id'] == entityId && l['text_hash'] == textHash)
        .firstOrNull;
    if (existingLink != null) {
      existingLink['role'] = role;
    } else {
      entityTexts.add({
        'entity_id': entityId,
        'text_hash': textHash,
        'role': role,
      });
    }

    return MockLyraStateBase.ok(
      {
        'text_hash': textMeta['text_hash'],
        'file_hash': textMeta['file_hash'],
        'language': textMeta['language'],
        'encoding': textMeta['encoding'],
        'format': textMeta['format'],
        'role': role,
        'existing_same_slot_count': sameSlotCount,
      },
      code: 201,
      message: 'Save Text success.',
    );
  }

  Map<String, dynamic> getText(Map<String, dynamic> params) {
    final hasTextHash =
        params.containsKey('text_hash') && params['text_hash'] != null;
    final hasEntityId =
        params.containsKey('entity_id') && params['entity_id'] != null;
    if (!hasTextHash && !hasEntityId) {
      return MockLyraStateBase.err(
        400,
        'MissingParameter',
        "Provide either 'text_hash' or 'entity_id'",
      );
    }
    if (hasTextHash && hasEntityId) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Provide only one of 'text_hash' or 'entity_id', not both",
      );
    }

    if (hasTextHash) {
      if (params.containsKey('role') || params.containsKey('language')) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "'role' and 'language' cannot be used with 'text_hash'",
        );
      }
      final rawHash = params['text_hash'];
      if (rawHash is! String || rawHash.trim().isEmpty) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Invalid 'text_hash'",
        );
      }
      final text = texts
          .where((t) => t['text_hash'] == rawHash.trim())
          .firstOrNull;
      if (text == null) {
        return MockLyraStateBase.err(
          404,
          'NotFound',
          'Text not found: $rawHash',
        );
      }
      return MockLyraStateBase.ok({
        'text_hash': text['text_hash'],
        'file_hash': text['file_hash'],
        'language': text['language'],
        'encoding': text['encoding'],
        'format': text['format'],
        'role': null,
        'content': textContents[text['text_hash']] ?? '',
      });
    }

    final entityId = params['entity_id'];
    if (entityId is! String || entityId.trim().isEmpty) {
      return MockLyraStateBase.err(400, 'InvalidValue', "Invalid 'entity_id'");
    }
    final role = params['role'];
    if (role != null &&
        (role is! String || !MockLyraSeed.allowedTextRoles.contains(role))) {
      return MockLyraStateBase.err(400, 'InvalidValue', "Invalid 'role'");
    }
    final langRes = _validateOptionalTextLanguage(params['language']);
    if (langRes.error != null) return langRes.error!;
    final language = langRes.value;

    if (contentEntityTypeOf(entityId.trim()) == null) {
      return MockLyraStateBase.err(
        404,
        'NotFound',
        'Entity not found: $entityId',
      );
    }

    final matches = entityTexts.where((l) {
      if (l['entity_id'] != entityId.trim()) return false;
      if (role != null && l['role'] != role) return false;
      if (language != null) {
        final text = texts
            .where((t) => t['text_hash'] == l['text_hash'])
            .firstOrNull;
        if (((text?['language'] as String?) ?? '') != language) {
          return false;
        }
      }
      return true;
    }).toList();

    if (matches.isEmpty) {
      return MockLyraStateBase.err(
        404,
        'NotFound',
        'No matching text found for entity $entityId',
      );
    }
    if (matches.length > 1) {
      return MockLyraStateBase.err(
        409,
        'Conflict',
        'Multiple texts match query for entity $entityId; specify role/language or text_hash',
      );
    }

    final link = matches.first;
    final text = texts
        .where((t) => t['text_hash'] == link['text_hash'])
        .firstOrNull;
    if (text == null) {
      return MockLyraStateBase.err(404, 'NotFound', 'Text record missing');
    }
    return MockLyraStateBase.ok({
      'text_hash': text['text_hash'],
      'file_hash': text['file_hash'],
      'language': text['language'],
      'encoding': text['encoding'],
      'format': text['format'],
      'role': link['role'],
      'content': textContents[text['text_hash']] ?? '',
    });
  }

  Map<String, dynamic> getEntityTexts(Map<String, dynamic> params) {
    final entityRes = reqString(params, 'entity_id');
    if (entityRes.error != null) return entityRes.error!;
    final role = params['role'];
    if (role != null &&
        (role is! String || !MockLyraSeed.allowedTextRoles.contains(role))) {
      return MockLyraStateBase.err(400, 'InvalidValue', "Invalid 'role'");
    }
    final langRes = _validateOptionalTextLanguage(params['language']);
    if (langRes.error != null) return langRes.error!;
    final language = langRes.value;

    final entityId = entityRes.value!;
    if (contentEntityTypeOf(entityId) == null) {
      return MockLyraStateBase.err(
        404,
        'NotFound',
        'Entity not found: $entityId',
      );
    }

    final results = <Map<String, dynamic>>[];
    for (final link in entityTexts) {
      if (link['entity_id'] != entityId) continue;
      if (role != null && link['role'] != role) continue;
      final text = texts
          .where((t) => t['text_hash'] == link['text_hash'])
          .firstOrNull;
      if (text == null) continue;
      if (language != null &&
          ((text['language'] as String?) ?? '') != language) {
        continue;
      }
      results.add({
        'text_hash': text['text_hash'],
        'file_hash': text['file_hash'],
        'language': text['language'],
        'encoding': text['encoding'],
        'format': text['format'],
        'role': link['role'],
      });
    }
    return MockLyraStateBase.ok(results);
  }

  Map<String, dynamic> unlinkText(Map<String, dynamic> params) {
    final entityRes = reqString(params, 'entity_id');
    if (entityRes.error != null) return entityRes.error!;
    final hashRes = reqString(params, 'text_hash');
    if (hashRes.error != null) return hashRes.error!;

    final entityId = entityRes.value!;
    final textHash = hashRes.value!;
    if (contentEntityTypeOf(entityId) == null) {
      return MockLyraStateBase.err(
        404,
        'NotFound',
        'Entity not found: $entityId',
      );
    }
    final before = entityTexts.length;
    entityTexts.removeWhere(
      (l) => l['entity_id'] == entityId && l['text_hash'] == textHash,
    );
    if (entityTexts.length == before) {
      return MockLyraStateBase.err(
        404,
        'RelationNotFound',
        'Text $textHash is not linked to entity $entityId',
      );
    }
    return MockLyraStateBase.ok({
      'entity_id': entityId,
      'text_hash': textHash,
    }, message: 'Unlink Text success.');
  }
}
