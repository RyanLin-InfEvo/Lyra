// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../mock_lyra_seed.dart';
import 'mock_lyra_state_base.dart';

/// Mock domain handlers for Works, Tracks, metadata probing, and ingestion.
mixin MockWorksAndTracksMixin on MockLyraStateBase {
  // ---------------------------------------------------------------------------
  // Domain: Works
  // ---------------------------------------------------------------------------

  Map<String, dynamic> listWorks(Map<String, dynamic> params) {
    final errRes = validatePagination(params);
    if (errRes != null) return errRes;
    final p = extractPagination(params);

    var filtered = works;
    if (p.search != null) {
      final q = p.search!.toLowerCase();
      filtered = works.where((w) {
        return ((w['title'] as String?) ?? '').toLowerCase().contains(q) ||
            ((w['iswc'] as String?) ?? '').toLowerCase().contains(q) ||
            ((w['composer'] as String?) ?? '').toLowerCase().contains(q) ||
            ((w['musicbrainz_id'] as String?) ?? '').toLowerCase().contains(q);
      }).toList();
    }
    return MockLyraStateBase.ok(paginate(filtered, p.offset, p.limit));
  }

  Map<String, dynamic> getWork(Map<String, dynamic> params) {
    final idRes = reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final work = findById(works, idRes.value!);
    if (work == null) {
      return MockLyraStateBase.err(
        404,
        'WorkNotFound',
        'Work not found: ${idRes.value}',
      );
    }
    return MockLyraStateBase.ok(cloneMap(work));
  }

  Map<String, dynamic> getWorksByTitle(Map<String, dynamic> params) {
    final titleRes = reqString(params, 'title');
    if (titleRes.error != null) return titleRes.error!;
    final q = titleRes.value!.toLowerCase();
    final matches = works
        .where((w) => ((w['title'] as String?) ?? '').toLowerCase().contains(q))
        .map(cloneMap)
        .toList();
    return MockLyraStateBase.ok(matches);
  }

  Map<String, dynamic>? _validateWorkYears(int? startYear, int? endYear) {
    if (startYear != null && (startYear < 1 || startYear > 3000)) {
      return MockLyraStateBase.err(
        400,
        'OutOfRange',
        'composition_start_year must be 1..3000',
      );
    }
    if (endYear != null && (endYear < 1 || endYear > 3000)) {
      return MockLyraStateBase.err(
        400,
        'OutOfRange',
        'composition_end_year must be 1..3000',
      );
    }
    if (startYear != null && endYear != null && startYear > endYear) {
      return MockLyraStateBase.err(
        400,
        'OutOfRange',
        'composition_start_year cannot exceed composition_end_year',
      );
    }
    return null;
  }

  Map<String, dynamic> createWork(Map<String, dynamic> params) {
    final titleRes = reqString(params, 'title');
    if (titleRes.error != null) return titleRes.error!;
    final idOpt = optString(params, 'id');
    if (idOpt.error != null) return idOpt.error!;
    final startOpt = optInt(params, 'composition_start_year');
    if (startOpt.error != null) return startOpt.error!;
    final endOpt = optInt(params, 'composition_end_year');
    if (endOpt.error != null) return endOpt.error!;
    final dateTextOpt = optString(params, 'composition_date_text');
    if (dateTextOpt.error != null) return dateTextOpt.error!;
    final iswcOpt = optString(params, 'iswc');
    if (iswcOpt.error != null) return iswcOpt.error!;
    final mbOpt = optString(params, 'musicbrainz_id');
    if (mbOpt.error != null) return mbOpt.error!;
    final composerOpt = optString(params, 'composer');
    if (composerOpt.error != null) return composerOpt.error!;
    final lyricistOpt = optString(params, 'lyricist');
    if (lyricistOpt.error != null) return lyricistOpt.error!;
    final movementOpt = optString(params, 'movement');
    if (movementOpt.error != null) return movementOpt.error!;

    final yearErr = _validateWorkYears(startOpt.value, endOpt.value);
    if (yearErr != null) return yearErr;

    final iswc = iswcOpt.value;
    if (iswc != null &&
        iswc.isNotEmpty &&
        works.any((w) => w['iswc'] == iswc)) {
      return MockLyraStateBase.err(409, 'Conflict', 'Duplicate ISWC: $iswc');
    }

    final id = (idOpt.value != null && idOpt.value!.isNotEmpty)
        ? idOpt.value!
        : nextId('wrk');
    final record = <String, dynamic>{
      'id': id,
      'title': titleRes.value!,
      'composition_start_year': startOpt.value,
      'composition_end_year': endOpt.value,
      'composition_date_text': dateTextOpt.value,
      'iswc': iswc,
      'musicbrainz_id': mbOpt.value,
      if (composerOpt.value != null) 'composer': composerOpt.value,
      if (lyricistOpt.value != null) 'lyricist': lyricistOpt.value,
      if (movementOpt.value != null) 'movement': movementOpt.value,
    };
    works.add(record);
    return MockLyraStateBase.ok(
      cloneMap(record),
      code: 201,
      message: 'Create Work success.',
    );
  }

  Map<String, dynamic> updateWork(Map<String, dynamic> params) {
    final idRes = reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final work = findById(works, idRes.value!);
    if (work == null) {
      return MockLyraStateBase.err(
        404,
        'WorkNotFound',
        'Work not found: ${idRes.value}',
      );
    }

    final titleOpt = optString(params, 'title', allowEmpty: false);
    if (titleOpt.error != null) return titleOpt.error!;
    final startOpt = optInt(params, 'composition_start_year');
    if (startOpt.error != null) return startOpt.error!;
    final endOpt = optInt(params, 'composition_end_year');
    if (endOpt.error != null) return endOpt.error!;
    final dateTextOpt = optString(params, 'composition_date_text');
    if (dateTextOpt.error != null) return dateTextOpt.error!;
    final iswcOpt = optString(params, 'iswc');
    if (iswcOpt.error != null) return iswcOpt.error!;
    final mbOpt = optString(params, 'musicbrainz_id');
    if (mbOpt.error != null) return mbOpt.error!;
    final composerOpt = optString(params, 'composer');
    if (composerOpt.error != null) return composerOpt.error!;
    final lyricistOpt = optString(params, 'lyricist');
    if (lyricistOpt.error != null) return lyricistOpt.error!;
    final movementOpt = optString(params, 'movement');
    if (movementOpt.error != null) return movementOpt.error!;

    final effectiveStart =
        (params.containsKey('composition_start_year') &&
            params['composition_start_year'] != null)
        ? startOpt.value
        : work['composition_start_year'] as int?;
    final effectiveEnd =
        (params.containsKey('composition_end_year') &&
            params['composition_end_year'] != null)
        ? endOpt.value
        : work['composition_end_year'] as int?;
    final yearErr = _validateWorkYears(effectiveStart, effectiveEnd);
    if (yearErr != null) return yearErr;

    if (params.containsKey('iswc') &&
        iswcOpt.value != null &&
        iswcOpt.value!.isNotEmpty) {
      final dup = works.any(
        (w) => w['id'] != work['id'] && w['iswc'] == iswcOpt.value,
      );
      if (dup) {
        return MockLyraStateBase.err(
          409,
          'Conflict',
          'Duplicate ISWC: ${iswcOpt.value}',
        );
      }
    }

    const editableKeys = [
      'title',
      'composition_start_year',
      'composition_end_year',
      'composition_date_text',
      'iswc',
      'musicbrainz_id',
      'composer',
      'lyricist',
      'movement',
    ];
    bool updated = false;
    for (final k in editableKeys) {
      if (params.containsKey(k) && params[k] != null) {
        work[k] = params[k];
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
      cloneMap(work),
      message: 'Update Work success.',
    );
  }

  Map<String, dynamic> deleteWork(Map<String, dynamic> params) {
    final targetRes = extractEntityIdOrAlias(
      params,
      aliasKey: 'work_id',
      entityLabel: 'work',
    );
    if (targetRes.error != null) return targetRes.error!;
    final targetId = targetRes.id!;
    final idx = works.indexWhere((w) => w['id'] == targetId);
    if (idx < 0) {
      return MockLyraStateBase.err(
        404,
        'WorkNotFound',
        'Work not found: $targetId',
      );
    }
    works.removeAt(idx);
    for (final track in tracks) {
      if (track['work_id'] == targetId) {
        track['work_id'] = null;
      }
    }
    entityTags.removeWhere((e) => e['entity_id'] == targetId);
    entityImages.removeWhere((e) => e['entity_id'] == targetId);
    entityTexts.removeWhere((e) => e['entity_id'] == targetId);
    return MockLyraStateBase.ok({
      'id': targetId,
    }, message: 'Delete Work success.');
  }

  // ---------------------------------------------------------------------------
  // Domain: Tracks
  // ---------------------------------------------------------------------------

  Map<String, dynamic> listTracks(Map<String, dynamic> params) {
    final errRes = validatePagination(params);
    if (errRes != null) return errRes;
    final p = extractPagination(params);

    var hydrated = tracks.map(hydrateTrack).toList();
    if (p.search != null) {
      final q = p.search!.toLowerCase();
      hydrated = hydrated.where((t) {
        return ((t['title'] as String?) ?? '').toLowerCase().contains(q) ||
            ((t['artist_name'] as String?) ?? '').toLowerCase().contains(q) ||
            ((t['album_title'] as String?) ?? '').toLowerCase().contains(q) ||
            ((t['format'] as String?) ?? '').toLowerCase().contains(q) ||
            ((t['pcm_hash'] as String?) ?? '').toLowerCase().contains(q);
      }).toList();
    }
    return MockLyraStateBase.ok(paginate(hydrated, p.offset, p.limit));
  }

  Map<String, dynamic> getTrack(Map<String, dynamic> params) {
    final idRes = reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final track = findById(tracks, idRes.value!);
    if (track == null) {
      return MockLyraStateBase.err(
        404,
        'TrackNotFound',
        'Track not found: ${idRes.value}',
      );
    }
    return MockLyraStateBase.ok(hydrateTrack(track));
  }

  Map<String, dynamic> getTracksByTitle(Map<String, dynamic> params) {
    final titleRes = reqString(params, 'title');
    if (titleRes.error != null) return titleRes.error!;
    final q = titleRes.value!.toLowerCase();
    final matches = tracks
        .where((t) => ((t['title'] as String?) ?? '').toLowerCase().contains(q))
        .map(hydrateTrack)
        .toList();
    return MockLyraStateBase.ok(matches);
  }

  Map<String, dynamic> getTracksByPcmHash(Map<String, dynamic> params) {
    final hashRes = reqString(params, 'pcm_hash');
    if (hashRes.error != null) return hashRes.error!;
    final target = hashRes.value!.trim();
    if (target.isEmpty) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Value of key 'pcm_hash' should not be blank.",
      );
    }
    final matches =
        tracks
            .where((t) => ((t['pcm_hash'] as String?) ?? '').trim() == target)
            .map(hydrateTrack)
            .toList()
          ..sort(
            (a, b) => ((a['id'] as String?) ?? '').compareTo(
              (b['id'] as String?) ?? '',
            ),
          );
    return MockLyraStateBase.ok({'tracks': matches});
  }

  Map<String, dynamic>? _validateTrackFields(Map<String, dynamic> params) {
    for (final key in [
      'id',
      'work_id',
      'title',
      'recording_location',
      'isrc',
      'iswc',
      'musicbrainz_id',
      'ytm_id',
      'spotify_id',
      'artist_name',
      'album_title',
      'format',
      'genre',
    ]) {
      final r = optString(params, key);
      if (r.error != null) return r.error;
    }
    for (final key in [
      'recording_year',
      'recording_month',
      'recording_day',
      'duration',
      'duration_ms',
      'sample_rate',
      'bit_depth',
      'track_number',
      'disc_number',
    ]) {
      final r = optInt(params, key);
      if (r.error != null) return r.error;
    }
    final ver = optBool(params, 'verified');
    if (ver.error != null) return ver.error;

    final year = params['recording_year'] as int?;
    if (year != null && (year < 1 || year > 3000)) {
      return MockLyraStateBase.err(
        400,
        'OutOfRange',
        'recording_year must be 1..3000',
      );
    }
    final month = params['recording_month'] as int?;
    if (month != null && (month < 1 || month > 12)) {
      return MockLyraStateBase.err(
        400,
        'OutOfRange',
        'recording_month must be 1..12',
      );
    }
    final day = params['recording_day'] as int?;
    if (day != null && (day < 1 || day > 31)) {
      return MockLyraStateBase.err(
        400,
        'OutOfRange',
        'recording_day must be 1..31',
      );
    }
    return null;
  }

  Map<String, dynamic> createTrack(Map<String, dynamic> params) {
    final pcmRes = reqString(params, 'pcm_hash');
    if (pcmRes.error != null) return pcmRes.error!;
    final fieldErr = _validateTrackFields(params);
    if (fieldErr != null) return fieldErr;

    final rawWorkId = params['work_id'];
    if (rawWorkId != null) {
      final workId = (rawWorkId as String).trim();
      if (workId.isEmpty) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Parameter 'work_id' must be a non-empty string",
        );
      }
      if (findById(works, workId) == null) {
        return MockLyraStateBase.err(
          404,
          'WorkNotFound',
          'Work not found: $workId',
        );
      }
    }

    final idOpt = params['id'] as String?;
    final id = (idOpt != null && idOpt.isNotEmpty) ? idOpt : nextId('trk');
    final record = <String, dynamic>{
      'id': id,
      'pcm_hash': pcmRes.value!,
      'work_id': rawWorkId is String ? rawWorkId.trim() : null,
      'title': params['title'] ?? 'Untitled Track',
      'recording_year': params['recording_year'],
      'recording_month': params['recording_month'],
      'recording_day': params['recording_day'],
      'recording_location': params['recording_location'],
      'duration': params['duration'] ?? params['duration_ms'],
      'isrc': params['isrc'],
      'iswc': params['iswc'],
      'musicbrainz_id': params['musicbrainz_id'],
      'ytm_id': params['ytm_id'],
      'spotify_id': params['spotify_id'],
      'artist_name': params['artist_name'],
      'album_title': params['album_title'],
      'format': params['format'],
      'sample_rate': params['sample_rate'],
      'bit_depth': params['bit_depth'],
      'track_number': params['track_number'],
      'disc_number': params['disc_number'],
      'genre': params['genre'],
      'verified': params['verified'] ?? true,
    };
    tracks.add(record);
    return MockLyraStateBase.ok(
      hydrateTrack(record),
      code: 201,
      message: 'Create Track success.',
    );
  }

  Map<String, dynamic> updateTrack(Map<String, dynamic> params) {
    final idRes = reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    if (params.containsKey('pcm_hash')) {
      final pcmOpt = optString(params, 'pcm_hash', allowEmpty: false);
      if (pcmOpt.error != null) return pcmOpt.error!;
    }
    final fieldErr = _validateTrackFields(params);
    if (fieldErr != null) return fieldErr;

    if (params.containsKey('work_id') && params['work_id'] != null) {
      final workId = (params['work_id'] as String).trim();
      if (workId.isEmpty) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Parameter 'work_id' must be a non-empty string or null",
        );
      }
      if (findById(works, workId) == null) {
        return MockLyraStateBase.err(
          404,
          'WorkNotFound',
          'Work not found: $workId',
        );
      }
    }

    final track = findById(tracks, idRes.value!);
    if (track == null) {
      return MockLyraStateBase.err(
        404,
        'TrackNotFound',
        'Track not found: ${idRes.value}',
      );
    }
    final previousPcmHash = (track['pcm_hash'] as String?) ?? '';
    final hasExplicitDuration =
        (params.containsKey('duration') && params['duration'] != null) ||
        (params.containsKey('duration_ms') && params['duration_ms'] != null);
    const editableKeys = [
      'pcm_hash',
      'work_id',
      'title',
      'recording_year',
      'recording_month',
      'recording_day',
      'recording_location',
      'duration',
      'isrc',
      'iswc',
      'musicbrainz_id',
      'ytm_id',
      'spotify_id',
      'artist_name',
      'album_title',
      'format',
      'sample_rate',
      'bit_depth',
      'track_number',
      'disc_number',
      'genre',
      'verified',
    ];
    bool updated = false;
    for (final k in editableKeys) {
      if (params.containsKey(k)) {
        if (params[k] != null) {
          track[k] = k == 'work_id' ? (params[k] as String).trim() : params[k];
          updated = true;
          if (k == 'artist_name') track['_artist_overridden'] = true;
          if (k == 'album_title' || k == 'track_number') {
            track['_album_overridden'] = true;
          }
        } else if (k == 'artist_name' || k == 'album_title' || k == 'work_id') {
          track[k] = null;
          updated = true;
          if (k == 'artist_name') track['_artist_overridden'] = true;
          if (k == 'album_title') track['_album_overridden'] = true;
        }
      }
    }
    if (params.containsKey('duration_ms') &&
        params['duration_ms'] != null &&
        (!params.containsKey('duration') || params['duration'] == null)) {
      track['duration'] = params['duration_ms'];
      updated = true;
    }
    if (!updated) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        'No update fields provided',
      );
    }
    if (params.containsKey('pcm_hash') && params['pcm_hash'] != null) {
      final newPcmHash = (track['pcm_hash'] as String?) ?? '';
      final audio = findAudio(newPcmHash);
      if (audio != null) {
        track.remove('format');
        track.remove('sample_rate');
        track.remove('bit_depth');
        if (newPcmHash != previousPcmHash && !hasExplicitDuration) {
          final rawDuration = audio['duration'];
          if (rawDuration is num && rawDuration.isFinite && rawDuration >= 0) {
            track['duration'] = (rawDuration.toDouble() * 1000.0).round().clamp(
              0,
              0xFFFFFFFF,
            );
          } else {
            track['duration'] = null;
          }
        }
      }
    }
    return MockLyraStateBase.ok(
      hydrateTrack(track),
      message: 'Update Track success.',
    );
  }

  static const String _mockThumbnailBase64 =
      '/9j/4AAQSkZJRgABAQEASABIAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRof'
      'Hh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/wAALCAABAAEBAREA/8QAFAAB'
      'AAAAAAAAAAAAAAAAAAAACf/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AVN//2Q==';

  Map<String, dynamic> probeTrackMetadata(Map<String, dynamic> params) {
    final rawPath = params['source_path'];
    if (rawPath is String && hasControlChars(rawPath)) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Value of key 'source_path' must not contain control characters.",
      );
    }
    final pathRes = reqString(params, 'source_path');
    if (pathRes.error != null) return pathRes.error!;
    final trimmedPath = pathRes.value!;

    if (params.containsKey('include_cover_thumbnail') &&
        params['include_cover_thumbnail'] == null) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Value of key 'include_cover_thumbnail' must be a boolean, not null.",
      );
    }
    final includeThumbOpt = optBool(params, 'include_cover_thumbnail');
    if (includeThumbOpt.error != null) return includeThumbOpt.error!;

    if (params.containsKey('cover_thumbnail_max_dim') &&
        params['cover_thumbnail_max_dim'] == null) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Value of key 'cover_thumbnail_max_dim' must be an integer, not null.",
      );
    }
    final maxDimOpt = optInt(params, 'cover_thumbnail_max_dim');
    if (maxDimOpt.error != null) return maxDimOpt.error!;
    if (maxDimOpt.value != null &&
        (maxDimOpt.value! < 32 || maxDimOpt.value! > 512)) {
      return MockLyraStateBase.err(
        400,
        'OutOfRange',
        "Value of key 'cover_thumbnail_max_dim' must be between 32 and 512.",
      );
    }

    final includeThumb = includeThumbOpt.value ?? false;
    final fileName = trimmedPath.split(RegExp(r'[/\\]')).last;
    final extMatch = RegExp(r'\.([a-zA-Z0-9]+)$').firstMatch(fileName);
    final ext = (extMatch?.group(1) ?? 'flac').toLowerCase();
    final stem = fileName.replaceAll(RegExp(r'\.[a-zA-Z0-9]+$'), '');
    final fileHash = MockLyraSeed.deterministicHex64('file:$trimmedPath');
    final alreadyInCas =
        findAsset(fileHash) != null ||
        sourceData.any((s) => s['original_path'] == trimmedPath);
    final year = DateTime.now().year;

    return MockLyraStateBase.ok({
      'source_path': trimmedPath,
      'file_name': fileName,
      'fallback_title': stem,
      'file_size': 64250000,
      'file_hash': fileHash,
      'already_in_cas': alreadyInCas,
      'duration': 258.0,
      'sample_rate': 44100,
      'channels': 2,
      'bit_depth': 16,
      'format': ext.toUpperCase(),
      'title': stem.isEmpty ? 'Untitled Track' : stem,
      'artist': 'Imported Artist',
      'album_artist': 'Imported Artist',
      'album': 'Imported Releases',
      'date': '$year-01-01',
      'recording_year': year,
      'recording_month': 1,
      'recording_day': 1,
      'track_number': '1/1',
      'parsed_track_position': 1,
      'has_cover_art': true,
      'cover_width': 600,
      'cover_height': 600,
      'cover_codec': 'mjpeg',
      'cover_thumbnail_base64': includeThumb ? _mockThumbnailBase64 : null,
      'cover_thumbnail_mime': includeThumb ? 'image/jpeg' : null,
      'embedded_lyrics': [
        {
          'language': 'en',
          'format': 'lrc',
          'line_count': 4,
          'preview': '[00:00.00] $stem',
        },
      ],
    });
  }

  Map<String, dynamic> importTrack(Map<String, dynamic> params) {
    final rawPath = params['source_path'];
    if (rawPath is String && hasControlChars(rawPath)) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Value of key 'source_path' must not contain control characters.",
      );
    }
    final pathRes = reqString(params, 'source_path');
    if (pathRes.error != null) return pathRes.error!;

    const boolFlagKeys = <String>[
      'import_embedded_title',
      'import_embedded_artist',
      'import_embedded_album',
      'import_embedded_date',
      'import_embedded_cover',
      'import_embedded_lyrics',
    ];
    final flagValues = <String, bool>{};
    for (final key in boolFlagKeys) {
      if (params.containsKey(key) && params[key] == null) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Parameter '$key' must be a boolean",
        );
      }
      final opt = optBool(params, key);
      if (opt.error != null) return opt.error!;
      flagValues[key] = opt.value ?? true;
    }

    final titleOpt = optString(params, 'title');
    if (titleOpt.error != null) return titleOpt.error!;
    final artistOpt = optString(params, 'artist');
    if (artistOpt.error != null) return artistOpt.error!;
    final albumOpt = optString(params, 'album');
    if (albumOpt.error != null) return albumOpt.error!;
    final formatOpt = optString(params, 'format');
    if (formatOpt.error != null) return formatOpt.error!;
    final pcmOpt = optString(params, 'pcm_hash');
    if (pcmOpt.error != null) return pcmOpt.error!;
    final sourceTypeOpt = optString(params, 'source_type');
    if (sourceTypeOpt.error != null) return sourceTypeOpt.error!;
    final noteOpt = optString(params, 'note');
    if (noteOpt.error != null) return noteOpt.error!;
    final sampleRateOpt = optInt(params, 'sample_rate');
    if (sampleRateOpt.error != null) return sampleRateOpt.error!;
    final bitDepthOpt = optInt(params, 'bit_depth');
    if (bitDepthOpt.error != null) return bitDepthOpt.error!;

    final importTitle = flagValues['import_embedded_title']!;
    final importArtist = flagValues['import_embedded_artist']!;
    final importAlbum = flagValues['import_embedded_album']!;
    final importDate = flagValues['import_embedded_date']!;
    final importLyrics = flagValues['import_embedded_lyrics']!;

    final trimmedPath = pathRes.value!;
    if (sourceTypeOpt.value != null && hasControlChars(sourceTypeOpt.value!)) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Value of key 'source_type' must not contain control characters.",
      );
    }
    if (noteOpt.value != null &&
        hasDisallowedMultilineControlChars(noteOpt.value!)) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Value of key 'note' must not contain disallowed control characters.",
      );
    }
    final fileName = trimmedPath.split(RegExp(r'[/\\]')).last;
    final extMatch = RegExp(r'\.([a-zA-Z0-9]+)$').firstMatch(fileName);
    final ext = (extMatch?.group(1) ?? 'flac').toLowerCase();
    final stem = fileName.replaceAll(RegExp(r'\.[a-zA-Z0-9]+$'), '');
    final title =
        (importTitle &&
            titleOpt.value != null &&
            titleOpt.value!.trim().isNotEmpty)
        ? titleOpt.value!.trim()
        : stem;
    final artistName = importArtist
        ? ((artistOpt.value != null && artistOpt.value!.trim().isNotEmpty)
              ? artistOpt.value!.trim()
              : 'Imported Artist')
        : null;
    final albumTitle = importAlbum
        ? ((albumOpt.value != null && albumOpt.value!.trim().isNotEmpty)
              ? albumOpt.value!.trim()
              : 'Imported Releases')
        : null;
    final sampleRate = sampleRateOpt.value ?? 44100;
    final bitDepth = bitDepthOpt.value ?? 16;
    final format =
        (formatOpt.value != null && formatOpt.value!.trim().isNotEmpty)
        ? formatOpt.value!.trim().toUpperCase()
        : ext.toUpperCase();
    final mimeType = mimeForExtension(ext);

    final trackId = nextId('trk-imported');
    final pcmHash = (pcmOpt.value != null && pcmOpt.value!.trim().isNotEmpty)
        ? pcmOpt.value!.trim()
        : MockLyraSeed.deterministicHex64('pcm:$trackId:$trimmedPath');
    final fileHash = MockLyraSeed.deterministicHex64('file:$trimmedPath');
    final nowIso = DateTime.now().toUtc().toIso8601String();

    Map<String, dynamic>? artist;
    if (artistName != null) {
      artist = artists
          .where(
            (a) =>
                (a['name'] as String).toLowerCase() == artistName.toLowerCase(),
          )
          .firstOrNull;
      if (artist == null) {
        artist = {
          'id': nextId('art'),
          'name': artistName,
          'role': 'main',
          'musicbrainz_id': null,
          'spotify_id': null,
          'ytm_id': null,
          'created_at': nowIso,
        };
        artists.add(artist);
      }
    }

    Map<String, dynamic>? album;
    if (albumTitle != null) {
      album = albums
          .where(
            (a) =>
                (a['title'] as String).toLowerCase() ==
                albumTitle.toLowerCase(),
          )
          .firstOrNull;
      if (album == null) {
        album = {
          'id': nextId('alb'),
          'title': albumTitle,
          'artist_name': artistName ?? 'Unknown Artist',
          'release_year': importDate ? DateTime.now().year : null,
          'release_month': importDate ? 1 : null,
          'release_day': importDate ? 1 : null,
          'total_tracks': 1,
          'cover_art_hash': null,
          'cover_color': '#334155',
          'format': format,
          'created_at': nowIso,
        };
        albums.add(album);
      }
    }

    if (findAsset(fileHash) == null) {
      assets.add({
        'file_hash': fileHash,
        'mime_type': mimeType,
        'asset_type': 'audio',
        'file_size': 64250000,
        'created_at': nowIso,
        'verified': true,
      });
    }
    if (findAudio(pcmHash) == null) {
      audios.add({
        'pcm_hash': pcmHash,
        'parent_hash': '',
        'quality_score': bitDepth >= 24 ? 96 : 88,
        'bit_depth': bitDepth,
        'sample_rate': sampleRate,
        'channels': 2,
        'duration': 258.0,
        'integrated_loudness': -14.0,
        'true_peak': -0.5,
      });
    }
    if (!audioAssets.any(
      (l) => l['pcm_hash'] == pcmHash && l['file_hash'] == fileHash,
    )) {
      audioAssets.add({'pcm_hash': pcmHash, 'file_hash': fileHash});
    }
    sourceData.add({
      'id': nextId('src'),
      'file_hash': fileHash,
      'source_type': sourceTypeOpt.value ?? 'local_import',
      'original_path': trimmedPath,
      'created_at': nowIso,
      'note': noteOpt.value ?? '',
    });

    final trackRecord = <String, dynamic>{
      'id': trackId,
      'pcm_hash': pcmHash,
      'work_id': null,
      'title': title,
      'recording_year': importDate ? DateTime.now().year : null,
      'recording_month': importDate ? 1 : null,
      'recording_day': importDate ? 1 : null,
      'recording_location': null,
      'duration': 258000,
      'isrc': null,
      'musicbrainz_id': null,
      'ytm_id': null,
      'spotify_id': null,
      'artist_name': artistName,
      'album_title': albumTitle,
      'track_number': album != null ? 1 : null,
      'disc_number': 1,
      'verified': true,
    };
    tracks.insert(0, trackRecord);
    if (artist != null) {
      trackArtists.add({
        'track_id': trackId,
        'artist_id': artist['id'],
        'role': 'main',
        'position': 0,
      });
    }
    if (album != null) {
      trackAlbums.add({
        'track_id': trackId,
        'album_id': album['id'],
        'position': 1,
      });
    }

    // Mock state does not synthesize binary embedded cover image assets into CAS;
    // `import_embedded_cover` is validated above for RPC parity.
    final importedTexts = <Map<String, dynamic>>[];
    if (importLyrics) {
      final lyricsContent = MockLyraSeed.sampleLyricsForTrack(
        title,
        artistName ?? 'Unknown Artist',
      );
      final saveRes = saveText({
        'entity_id': trackId,
        'role': 'lyrics',
        'format': 'lrc',
        'language': 'en',
        'content': lyricsContent,
      });
      if (saveRes['code'] == 201 && saveRes['data'] is Map<String, dynamic>) {
        final saved = cloneMap(saveRes['data'] as Map<String, dynamic>)
          ..remove('existing_same_slot_count');
        importedTexts.add(saved);
      }
    }

    final hydrated = hydrateTrack(trackRecord);
    return MockLyraStateBase.ok({
      ...hydrated,
      'track_id': trackId,
      if (artist != null) 'artist_id': artist['id'],
      if (album != null) 'album_id': album['id'],
      'imported_texts': importedTexts,
    });
  }

  Map<String, dynamic> deleteTrack(Map<String, dynamic> params) {
    final idRes = reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final targetId = idRes.value!;
    final idx = tracks.indexWhere((t) => t['id'] == targetId);
    if (idx == -1) {
      return MockLyraStateBase.err(404, 'TrackNotFound', 'Track not found.');
    }
    tracks.removeAt(idx);
    trackArtists.removeWhere((l) => l['track_id'] == targetId);
    trackAlbums.removeWhere((l) => l['track_id'] == targetId);
    for (final list in playlistTracks.values) {
      list.removeWhere((id) => id == targetId);
    }
    entityTags.removeWhere((e) => e['entity_id'] == targetId);
    entityImages.removeWhere((e) => e['entity_id'] == targetId);
    entityTexts.removeWhere((e) => e['entity_id'] == targetId);
    return MockLyraStateBase.ok({
      'id': targetId,
    }, message: 'Delete Track success.');
  }
}
