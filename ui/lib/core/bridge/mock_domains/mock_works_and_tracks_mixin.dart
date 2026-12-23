// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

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
    final idUuidErr = validateStrictUuid(idRes.value!, 'id');
    if (idUuidErr != null) return idUuidErr;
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
    final titleErr = validateSingleLineString(titleRes.value!, 'title');
    if (titleErr != null) return titleErr;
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
    if (hasControlChars(hashRes.value!)) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Value of key 'pcm_hash' must not contain control characters.",
      );
    }
    final target = hashRes.value!.trim();
    if (target.isEmpty) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Value of key 'pcm_hash' should not be blank.",
      );
    }
    final shaErr = validateSha256Hex(target, 'pcm_hash');
    if (shaErr != null) return shaErr;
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

  Map<String, dynamic>? _validateTrackFields(
    Map<String, dynamic> params, {
    bool allowNullWorkId = false,
  }) {
    const strictTrackMetaStringKeys = <String>{
      'title',
      'recording_location',
      'isrc',
      'musicbrainz_id',
      'ytm_id',
      'spotify_id',
    };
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
      final isStrictMeta = strictTrackMetaStringKeys.contains(key);
      final rejectNull =
          isStrictMeta || (key == 'work_id' && !allowNullWorkId);
      final r = optString(
        params,
        key,
        allowEmpty: true,
        rejectNull: rejectNull,
      );
      if (r.error != null) return r.error;
      if (isStrictMeta && r.value != null) {
        if (r.value!.isEmpty) {
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            "Value of key '$key' should not be empty.",
          );
        }
        final fieldErr = validateSingleLineString(r.value!, key);
        if (fieldErr != null) return fieldErr;
      }
    }
    const nonNullableIntKeys = <String>{
      'recording_year',
      'recording_month',
      'recording_day',
      'duration',
    };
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
      final r = optInt(
        params,
        key,
        rejectNull: nonNullableIntKeys.contains(key),
      );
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
    final duration = params['duration'] as int?;
    if (duration != null && (duration < 0 || duration > 0xFFFFFFFF)) {
      return MockLyraStateBase.err(
        400,
        'OutOfRange',
        'duration must be 0..4294967295',
      );
    }
    final durationMs = params['duration_ms'] as int?;
    if (durationMs != null && (durationMs < 0 || durationMs > 0xFFFFFFFF)) {
      return MockLyraStateBase.err(
        400,
        'OutOfRange',
        'duration_ms must be 0..4294967295',
      );
    }
    return null;
  }

  Map<String, dynamic> createTrack(Map<String, dynamic> params) {
    final pcmRes = reqString(params, 'pcm_hash');
    if (pcmRes.error != null) return pcmRes.error!;
    if (hasControlChars(pcmRes.value!)) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Value of key 'pcm_hash' must not contain control characters.",
      );
    }
    final pcmShaErr = validateSha256Hex(
      pcmRes.value!,
      'pcm_hash',
      strictOnly: true,
    );
    if (pcmShaErr != null) return pcmShaErr;
    final fieldErr = _validateTrackFields(params);
    if (fieldErr != null) return fieldErr;

    final rawWorkId = params['work_id'];
    if (rawWorkId != null) {
      final rawWorkIdStr = rawWorkId as String;
      final workUuidErr = validateStrictUuid(rawWorkIdStr, 'work_id');
      if (workUuidErr != null) return workUuidErr;
      final workId = rawWorkIdStr.trim();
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
    if (strictUuidValidation && findAudio(pcmRes.value!) == null) {
      return MockLyraStateBase.err(
        404,
        'AudioNotFound',
        'Audio not found: ${pcmRes.value!}',
      );
    }

    final idOpt = params['id'] as String?;
    if (idOpt != null && idOpt.isNotEmpty) {
      final idLineErr = validateSingleLineString(idOpt, 'id');
      if (idLineErr != null) return idLineErr;
      final idUuidErr = validateStrictUuid(idOpt, 'id');
      if (idUuidErr != null) return idUuidErr;
      if (findById(tracks, idOpt) != null) {
        return MockLyraStateBase.err(
          409,
          'Conflict',
          'Track already exists: $idOpt',
        );
      }
    }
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
      {'id': id, 'pcm_hash': pcmRes.value!, 'title': record['title']},
      code: 201,
      message: 'Create Track success.',
    );
  }

  Map<String, dynamic> updateTrack(Map<String, dynamic> params) {
    final idRes = reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final idUuidErr = validateStrictUuid(idRes.value!, 'id');
    if (idUuidErr != null) return idUuidErr;
    if (params.containsKey('pcm_hash')) {
      final pcmOpt = optString(
        params,
        'pcm_hash',
        allowEmpty: false,
        rejectNull: true,
      );
      if (pcmOpt.error != null) return pcmOpt.error!;
      if (hasControlChars(pcmOpt.value!)) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Value of key 'pcm_hash' must not contain control characters.",
        );
      }
      final pcmShaErr = validateSha256Hex(
        pcmOpt.value!,
        'pcm_hash',
        strictOnly: true,
      );
      if (pcmShaErr != null) return pcmShaErr;
    }
    final fieldErr = _validateTrackFields(params, allowNullWorkId: true);
    if (fieldErr != null) return fieldErr;

    String? validatedWorkId;
    if (params.containsKey('work_id') && params['work_id'] != null) {
      final rawWorkIdStr = params['work_id'] as String;
      final workUuidErr = validateStrictUuid(rawWorkIdStr, 'work_id');
      if (workUuidErr != null) return workUuidErr;
      final workId = rawWorkIdStr.trim();
      if (workId.isEmpty) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Parameter 'work_id' must be a non-empty string or null",
        );
      }
      validatedWorkId = workId;
    }

    const coreUpdateKeys = [
      'pcm_hash',
      'work_id',
      'title',
      'recording_year',
      'recording_month',
      'recording_day',
      'recording_location',
      'duration',
      'isrc',
      'musicbrainz_id',
      'ytm_id',
      'spotify_id',
    ];
    bool hasAnyUpdateField = false;
    for (final k in coreUpdateKeys) {
      if (params.containsKey(k)) {
        if (params[k] != null || k == 'work_id') {
          hasAnyUpdateField = true;
          break;
        }
      }
    }
    if (!hasAnyUpdateField) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        'No update fields provided',
      );
    }

    final track = findById(tracks, idRes.value!);
    if (track == null) {
      return MockLyraStateBase.err(
        404,
        'TrackNotFound',
        'Track not found: ${idRes.value}',
      );
    }
    if (validatedWorkId != null && findById(works, validatedWorkId) == null) {
      return MockLyraStateBase.err(
        404,
        'WorkNotFound',
        'Work not found: $validatedWorkId',
      );
    }
    if (strictUuidValidation &&
        params.containsKey('pcm_hash') &&
        findAudio(params['pcm_hash'] as String) == null) {
      return MockLyraStateBase.err(
        404,
        'AudioNotFound',
        'Audio not found: ${params['pcm_hash']}',
      );
    }
    final previousPcmHash = (track['pcm_hash'] as String?) ?? '';
    final hasExplicitDuration =
        params.containsKey('duration') && params['duration'] != null;
    for (final k in coreUpdateKeys) {
      if (params.containsKey(k)) {
        if (params[k] != null) {
          track[k] = k == 'work_id' ? (params[k] as String).trim() : params[k];
        } else if (k == 'work_id') {
          track[k] = null;
        }
      }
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
      {'id': idRes.value!},
      message: 'Update Track success.',
    );
  }

  static String _truncateUtf8Bytes(String input, int maxBytes) {
    final bytes = utf8.encode(input);
    if (bytes.length <= maxBytes) return input;
    var end = maxBytes;
    while (end > 0 && (bytes[end] & 0xC0) == 0x80) {
      end--;
    }
    return utf8.decode(bytes.sublist(0, end), allowMalformed: false);
  }

  static const String _mockThumbnailBase64 =
      '/9j/4AAQSkZJRgABAQEASABIAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRof'
      'Hh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/wAALCAABAAEBAREA/8QAFAAB'
      'AAAAAAAAAAAAAAAAAAAACf/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AVN//2Q==';

  Map<String, dynamic> probeTrackMetadata(Map<String, dynamic> params) {
    final rawPath = params['source_path'];
    if (rawPath is String) {
      final pathErr = validateSingleLineString(
        rawPath,
        'source_path',
        maxLength: 4096,
      );
      if (pathErr != null) return pathErr;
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

    final mockedRawArtists = mockedProbedRawArtists[trimmedPath];
    final probedRawArtists =
        (mockedRawArtists != null && mockedRawArtists.isNotEmpty)
        ? List<String>.from(mockedRawArtists)
        : const <String>['Imported Artist'];
    final probedPrimaryArtist = probedRawArtists.isNotEmpty
        ? probedRawArtists.first
        : null;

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
      'artist': probedPrimaryArtist,
      'raw_artists': probedRawArtists,
      'composer': null,
      'raw_artist': probedPrimaryArtist,
      'raw_title': stem.isEmpty ? 'Untitled Track' : stem,
      'raw_album': 'Imported Releases',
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
    if (rawPath is String) {
      final pathErr = validateSingleLineString(
        rawPath,
        'source_path',
        maxLength: 4096,
      );
      if (pathErr != null) return pathErr;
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
      'import_embedded_track_number',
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
    final sourceTypeOpt = optString(params, 'source_type', rejectNull: true);
    if (sourceTypeOpt.error != null) return sourceTypeOpt.error!;
    if (sourceTypeOpt.value != null) {
      final sourceTypeErr = validateSingleLineString(
        sourceTypeOpt.value!,
        'source_type',
      );
      if (sourceTypeErr != null) return sourceTypeErr;
    }
    final noteOpt = optString(params, 'note', rejectNull: true);
    if (noteOpt.error != null) return noteOpt.error!;
    if (noteOpt.value != null &&
        hasDisallowedMultilineControlChars(noteOpt.value!)) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Value of key 'note' must not contain control characters other than tab, LF, or CR.",
      );
    }
    final sampleRateOpt = optInt(params, 'sample_rate');
    if (sampleRateOpt.error != null) return sampleRateOpt.error!;
    final bitDepthOpt = optInt(params, 'bit_depth');
    if (bitDepthOpt.error != null) return bitDepthOpt.error!;
    final titleOverrideOpt = optString(
      params,
      'title_override',
      allowEmpty: false,
      rejectNull: true,
    );
    if (titleOverrideOpt.error != null) return titleOverrideOpt.error!;
    if (titleOverrideOpt.value != null) {
      final err = validateSingleLineString(
        titleOverrideOpt.value!,
        'title_override',
      );
      if (err != null) return err;
    }
    final albumOverrideOpt = optString(
      params,
      'album_override',
      allowEmpty: false,
      rejectNull: true,
    );
    if (albumOverrideOpt.error != null) return albumOverrideOpt.error!;
    if (albumOverrideOpt.value != null) {
      final err = validateSingleLineString(
        albumOverrideOpt.value!,
        'album_override',
      );
      if (err != null) return err;
    }
    final workOverrideOpt = optString(
      params,
      'work_override',
      allowEmpty: false,
      rejectNull: true,
    );
    if (workOverrideOpt.error != null) return workOverrideOpt.error!;
    if (workOverrideOpt.value != null) {
      final err = validateSingleLineString(
        workOverrideOpt.value!,
        'work_override',
      );
      if (err != null) return err;
    }
    final trackNumberOverrideOpt = optInt(
      params,
      'track_number_override',
      rejectNull: true,
    );
    if (trackNumberOverrideOpt.error != null) {
      return trackNumberOverrideOpt.error!;
    }
    if (trackNumberOverrideOpt.value != null &&
        (trackNumberOverrideOpt.value! < 1 ||
            trackNumberOverrideOpt.value! > MockLyraStateBase.maxInt32)) {
      return MockLyraStateBase.err(
        400,
        'OutOfRange',
        trackNumberOverrideOpt.value! > MockLyraStateBase.maxInt32
            ? "Value of key 'track_number_override' must be <= ${MockLyraStateBase.maxInt32}."
            : "Value of key 'track_number_override' must be >= 1.",
      );
    }

    final importTitle = flagValues['import_embedded_title']!;
    final importArtist = flagValues['import_embedded_artist']!;
    final importAlbum = flagValues['import_embedded_album']!;
    final importDate = flagValues['import_embedded_date']!;
    final importLyrics = flagValues['import_embedded_lyrics']!;
    final importTrackNumber = flagValues['import_embedded_track_number']!;

    final trimmedPath = pathRes.value!;
    final fileName = trimmedPath.split(RegExp(r'[/\\]')).last;
    final extMatch = RegExp(r'\.([a-zA-Z0-9]+)$').firstMatch(fileName);
    final ext = (extMatch?.group(1) ?? 'flac').toLowerCase();
    final stem = fileName.replaceAll(RegExp(r'\.[a-zA-Z0-9]+$'), '');
    final title =
        (titleOverrideOpt.value != null &&
            titleOverrideOpt.value!.trim().isNotEmpty)
        ? titleOverrideOpt.value!.trim()
        : ((importTitle &&
                  titleOpt.value != null &&
                  titleOpt.value!.trim().isNotEmpty)
              ? titleOpt.value!.trim()
              : stem);
    // Fail-fast validation for artists_override before mutating any state
    final parsedArtistsOverride =
        <({String? artistId, String? name, String role, int? position})>[];
    var hasArtistsOverride = false;
    if (params.containsKey('artists_override')) {
      final rawArtistsOverride = params['artists_override'];
      if (rawArtistsOverride is! List) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Value of key 'artists_override' must be an array.",
        );
      }
      if (rawArtistsOverride.length > MockLyraStateBase.maxTrackArtists) {
        return MockLyraStateBase.err(
          400,
          'OutOfRange',
          "Value of key 'artists_override' exceeds maximum allowed count of ${MockLyraStateBase.maxTrackArtists}.",
        );
      }
      hasArtistsOverride = true;
      for (var i = 0; i < rawArtistsOverride.length; i++) {
        final item = rawArtistsOverride[i];
        if (item is! Map) {
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            "'artists_override[$i]' must be an object.",
          );
        }
        final map = item.map((k, v) => MapEntry(k.toString(), v));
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
            'artists_override[$i].artist_id',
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
            'artists_override[$i].name',
          );
          if (nameLineErr != null) return nameLineErr;
          if (normalizeArtistName(nameOpt.value!).isEmpty) {
            return MockLyraStateBase.err(
              400,
              'InvalidValue',
              "'artists_override[$i].name' must not be whitespace-only.",
            );
          }
        }
        if (aidOpt.value == null && nameOpt.value == null) {
          return MockLyraStateBase.err(
            400,
            'MissingParameter',
            "'artists_override[$i]' must provide 'artist_id' or 'name'.",
          );
        }
        if (aidOpt.value != null && nameOpt.value != null) {
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            "'artists_override[$i]' must not specify both 'artist_id' and 'name'.",
          );
        }
        final roleOpt = optString(
          map,
          'role',
          allowEmpty: false,
          rejectNull: true,
        );
        if (roleOpt.error != null) return roleOpt.error!;
        final role = roleOpt.value ?? 'main';
        if (!MockLyraSeed.allowedArtistRoles.contains(role)) {
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            "Invalid artist role at 'artists_override[$i].role': $role",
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
                ? "'artists_override[$i].position' must be <= ${MockLyraStateBase.maxInt32}."
                : "'artists_override[$i].position' must be >= 0.",
          );
        }
        parsedArtistsOverride.add((
          artistId: aidOpt.value,
          name: nameOpt.value?.trim(),
          role: role,
          position: posOpt.value,
        ));
      }
    }

    // Fail-fast validation for aliases_to_record before mutating any state
    final parsedAliasesToRecord =
        <
          ({
            String? artistId,
            String? canonicalName,
            String aliasName,
            String source,
          })
        >[];
    if (params.containsKey('aliases_to_record')) {
      final rawAliasesToRecord = params['aliases_to_record'];
      if (rawAliasesToRecord is! List) {
        return MockLyraStateBase.err(
          400,
          'InvalidValue',
          "Value of key 'aliases_to_record' must be an array.",
        );
      }
      if (rawAliasesToRecord.length > MockLyraStateBase.maxAliasesPerRequest) {
        return MockLyraStateBase.err(
          400,
          'OutOfRange',
          "Value of key 'aliases_to_record' exceeds maximum allowed count of ${MockLyraStateBase.maxAliasesPerRequest}.",
        );
      }
      for (var i = 0; i < rawAliasesToRecord.length; i++) {
        final item = rawAliasesToRecord[i];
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
        final src = srcOpt.value ?? 'import';
        if (!MockLyraSeed.allowedAliasSources.contains(src)) {
          return MockLyraStateBase.err(
            400,
            'InvalidValue',
            "Invalid alias source at 'aliases_to_record[$i].source': '$src'.",
          );
        }
        parsedAliasesToRecord.add((
          artistId: aidOpt.value,
          canonicalName: canonOpt.value?.trim(),
          aliasName: aliasName,
          source: src,
        ));
      }
    }
    // Deferred 404 existence checks after all 400 validation loops complete.
    for (final item in parsedArtistsOverride) {
      if (item.artistId != null && findById(artists, item.artistId!) == null) {
        return MockLyraStateBase.err(
          404,
          'ArtistNotFound',
          'Override artist not found: ${item.artistId}',
        );
      }
    }
    for (final item in parsedAliasesToRecord) {
      if (item.artistId != null && findById(artists, item.artistId!) == null) {
        return MockLyraStateBase.err(
          404,
          'ArtistNotFound',
          'Alias target artist not found: ${item.artistId}',
        );
      }
    }
    final artistName = hasArtistsOverride
        ? null
        : (importArtist
              ? ((artistOpt.value != null && artistOpt.value!.trim().isNotEmpty)
                    ? artistOpt.value!.trim()
                    : 'Imported Artist')
              : null);
    final albumTitle =
        (albumOverrideOpt.value != null &&
            albumOverrideOpt.value!.trim().isNotEmpty)
        ? albumOverrideOpt.value!.trim()
        : (importAlbum
              ? ((albumOpt.value != null && albumOpt.value!.trim().isNotEmpty)
                    ? albumOpt.value!.trim()
                    : 'Imported Releases')
              : null);
    final sampleRate = sampleRateOpt.value ?? 44100;
    final bitDepth = bitDepthOpt.value ?? 16;
    final format =
        (formatOpt.value != null && formatOpt.value!.trim().isNotEmpty)
        ? formatOpt.value!.trim().toUpperCase()
        : ext.toUpperCase();
    final mimeType = mimeForExtension(ext);

    // Snapshot mutable state for atomic rollback if aliases_to_record fails.
    final snapIdCounter = idCounter;
    final snapArtists = cloneListOfMaps(artists);
    final snapWorks = cloneListOfMaps(works);
    final snapAlbums = cloneListOfMaps(albums);
    final snapAssets = cloneListOfMaps(assets);
    final snapAudios = cloneListOfMaps(audios);
    final snapAudioAssets = audioAssets
        .map((e) => Map<String, String>.from(e))
        .toList();
    final snapSourceData = cloneListOfMaps(sourceData);
    final snapTracks = cloneListOfMaps(tracks);
    final snapTrackArtists = cloneListOfMaps(trackArtists);
    final snapTrackAlbums = cloneListOfMaps(trackAlbums);
    final snapArtistAliases = cloneListOfMaps(artistAliases);

    void rollbackImport() {
      restoreIdCounter(snapIdCounter);
      artists = snapArtists;
      works = snapWorks;
      albums = snapAlbums;
      assets = snapAssets;
      audios = snapAudios;
      audioAssets = snapAudioAssets;
      sourceData = snapSourceData;
      tracks = snapTracks;
      trackArtists = snapTrackArtists;
      trackAlbums = snapTrackAlbums;
      artistAliases = snapArtistAliases;
    }

    final trackId = nextId('trk-imported');
    final pcmHash = (pcmOpt.value != null && pcmOpt.value!.trim().isNotEmpty)
        ? pcmOpt.value!.trim()
        : MockLyraSeed.deterministicHex64('pcm:$trackId:$trimmedPath');
    final fileHash = MockLyraSeed.deterministicHex64('file:$trimmedPath');
    final nowIso = DateTime.now().toUtc().toIso8601String();

    final rawArtistsCandidates = <String>[];
    if (!hasArtistsOverride && importArtist) {
      final rawParam = params['raw_artists'];
      final sourceList = rawParam is List
          ? rawParam
          : mockedProbedRawArtists[trimmedPath];
      if (sourceList != null) {
        for (final entry in sourceList) {
          if (entry is String) {
            final trimmed = _truncateUtf8Bytes(entry.trim(), 512).trim();
            if (trimmed.isNotEmpty && normalizeArtistName(trimmed).isNotEmpty) {
              rawArtistsCandidates.add(trimmed);
            }
          }
        }
      }
    }
    final useMultiValueRawArtists =
        !hasArtistsOverride && importArtist && rawArtistsCandidates.isNotEmpty;

    Map<String, dynamic>? artist;
    if (!useMultiValueRawArtists && artistName != null) {
      final resolved = resolveOrCreateArtistByName(artistName);
      if (resolved.error != null) {
        rollbackImport();
        return resolved.error!;
      }
      artist = resolved.artist;
    }

    String? workId;
    if (workOverrideOpt.value != null &&
        workOverrideOpt.value!.trim().isNotEmpty) {
      final workTitle = workOverrideOpt.value!.trim();
      var existingWork = works
          .where((w) => ((w['title'] as String?) ?? '') == workTitle)
          .firstOrNull;
      if (existingWork == null) {
        existingWork = {
          'id': nextId('wrk'),
          'title': workTitle,
          'created_at': nowIso,
        };
        works.add(existingWork);
      }
      workId = existingWork['id'] as String;
    }

    Map<String, dynamic>? album;
    var createdNewAlbum = false;
    if (albumTitle != null) {
      album = albums
          .where((a) => (a['title'] as String) == albumTitle)
          .firstOrNull;
      if (album == null) {
        createdNewAlbum = true;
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
      'work_id': workId,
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
      'artist_name': artist?['name'] as String? ?? artistName,
      'album_title': albumTitle,
      'track_number': album != null
          ? (trackNumberOverrideOpt.value ?? (importTrackNumber ? 1 : null))
          : null,
      'disc_number': null,
      'verified': true,
    };
    tracks.insert(0, trackRecord);
    String? primaryArtistId;
    final linkedArtistIds = <String>[];
    if (hasArtistsOverride) {
      final deduped = <String, ({String role, int? position})>{};
      for (final item in parsedArtistsOverride) {
        final String resolvedId;
        if (item.artistId != null) {
          resolvedId = item.artistId!;
        } else {
          final resolved = resolveOrCreateArtistByName(item.name!);
          if (resolved.error != null) {
            rollbackImport();
            return resolved.error!;
          }
          resolvedId = resolved.artist!['id'] as String;
        }
        final existing = deduped[resolvedId];
        if (existing == null) {
          deduped[resolvedId] = (role: item.role, position: item.position);
        } else {
          final newW = MockLyraSeed.artistRoleWeight(item.role);
          final oldW = MockLyraSeed.artistRoleWeight(existing.role);
          if (newW < oldW) {
            deduped[resolvedId] = (role: item.role, position: item.position);
          } else if (newW == oldW) {
            final newPos = item.position;
            final oldPos = existing.position;
            if (newPos != null && (oldPos == null || newPos < oldPos)) {
              deduped[resolvedId] = (role: item.role, position: newPos);
            }
          }
        }
      }
      for (final kv in deduped.entries) {
        trackArtists.add({
          'track_id': trackId,
          'artist_id': kv.key,
          'role': kv.value.role,
          if (kv.value.position != null) 'position': kv.value.position,
        });
      }
      syncTrackArtistSummary(trackId);
      final resolvedArtistSummary = (trackRecord['artist_name'] as String?)
          ?.trim();
      if (createdNewAlbum &&
          album != null &&
          resolvedArtistSummary != null &&
          resolvedArtistSummary.isNotEmpty) {
        album['artist_name'] = resolvedArtistSummary;
      }
      for (final credit in orderedTrackArtistEntries(trackId)) {
        linkedArtistIds.add(credit['artist_id'] as String);
      }
      if (linkedArtistIds.isNotEmpty) {
        primaryArtistId = linkedArtistIds.first;
      }
    } else if (useMultiValueRawArtists) {
      final seenIds = <String>{};
      var pos = 0;
      for (final rawName in rawArtistsCandidates) {
        if (seenIds.length >= MockLyraStateBase.maxTrackArtists) break;
        final boundedName = _truncateUtf8Bytes(rawName, 512).trim();
        if (boundedName.isEmpty || normalizeArtistName(boundedName).isEmpty) {
          continue;
        }
        final resolved = resolveOrCreateArtistByName(boundedName);
        if (resolved.error != null) {
          rollbackImport();
          return resolved.error!;
        }
        final aid = resolved.artist!['id'] as String;
        if (!seenIds.add(aid)) continue;
        trackArtists.add({
          'track_id': trackId,
          'artist_id': aid,
          'role': 'main',
          'position': pos,
        });
        pos += 1;
      }
      syncTrackArtistSummary(trackId);
      final resolvedArtistSummary = (trackRecord['artist_name'] as String?)
          ?.trim();
      if (createdNewAlbum &&
          album != null &&
          resolvedArtistSummary != null &&
          resolvedArtistSummary.isNotEmpty) {
        album['artist_name'] = resolvedArtistSummary;
      }
      for (final credit in orderedTrackArtistEntries(trackId)) {
        linkedArtistIds.add(credit['artist_id'] as String);
      }
      if (linkedArtistIds.isNotEmpty) {
        primaryArtistId = linkedArtistIds.first;
      }
    } else if (artist != null) {
      final aid = artist['id'] as String;
      trackArtists.add({
        'track_id': trackId,
        'artist_id': aid,
        'role': 'main',
        'position': 0,
      });
      syncTrackArtistSummary(trackId);
      primaryArtistId = aid;
      linkedArtistIds.add(aid);
    }

    if (parsedAliasesToRecord.isNotEmpty) {
      for (final item in parsedAliasesToRecord) {
        final Map<String, dynamic>? targetArtist;
        if (item.artistId != null) {
          targetArtist = findById(artists, item.artistId!);
          if (targetArtist == null) {
            rollbackImport();
            return MockLyraStateBase.err(
              404,
              'ArtistNotFound',
              'Alias target artist not found: ${item.artistId}',
            );
          }
        } else {
          final unique = findUniqueArtistByName(item.canonicalName!);
          if (unique.isAmbiguous) {
            rollbackImport();
            return MockLyraStateBase.err(
              409,
              'Conflict',
              'Ambiguous artist name (multiple canonical artists match): ${item.canonicalName}',
            );
          }
          targetArtist = unique.artist;
          if (targetArtist == null) {
            rollbackImport();
            return MockLyraStateBase.err(
              404,
              'ArtistNotFound',
              'Artist not found for canonical name: ${item.canonicalName}',
            );
          }
        }
        final targetId = targetArtist['id'] as String;
        final targetNorm = normalizeArtistName(
          (targetArtist['name'] as String?) ?? '',
        );
        final norm = normalizeArtistName(item.aliasName);
        if (norm == targetNorm) continue;
        final exists = artistAliases.any(
          (a) => a['artist_id'] == targetId && a['alias_normalized'] == norm,
        );
        if (!exists) {
          artistAliases.add({
            'id': nextId('alias'),
            'artist_id': targetId,
            'alias_name': item.aliasName,
            'alias_normalized': norm,
            'source': item.source,
            'created_at': nowIso,
          });
          targetArtist['updated_at'] = nowIso;
        }
      }
    }
    if (album != null) {
      final resolvedTrackNumber =
          trackNumberOverrideOpt.value ?? (importTrackNumber ? 1 : null);
      trackAlbums.add({
        'track_id': trackId,
        'album_id': album['id'],
        'position': ?resolvedTrackNumber,
      });
    }

    // Mock state does not synthesize binary embedded cover image assets into CAS;
    // `import_embedded_cover` is validated above for RPC parity.
    final importedTexts = <Map<String, dynamic>>[];
    if (importLyrics) {
      final resolvedLyricsArtist = (trackRecord['artist_name'] as String?)
          ?.trim();
      final lyricsContent = MockLyraSeed.sampleLyricsForTrack(
        title,
        (resolvedLyricsArtist != null && resolvedLyricsArtist.isNotEmpty)
            ? resolvedLyricsArtist
            : (artistName ?? 'Unknown Artist'),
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

    // Return Core-parity minimal ImportTrack payload so TrackRepository.importTrack
    // exercises its GetTrack hydration path identically in Mock and Native modes.
    return MockLyraStateBase.ok({
      'track_id': trackId,
      'pcm_hash': pcmHash,
      'title': title,
      'artist_id': ?primaryArtistId,
      if (linkedArtistIds.isNotEmpty) 'artist_ids': linkedArtistIds,
      if (album != null) 'album_id': album['id'],
      'work_id': ?workId,
      'imported_texts': importedTexts,
    });
  }

  Map<String, dynamic> deleteTrack(Map<String, dynamic> params) {
    final idRes = reqString(params, 'id');
    if (idRes.error != null) return idRes.error!;
    final lineErr = validateSingleLineString(idRes.value!, 'id');
    if (lineErr != null) return lineErr;
    final targetId = idRes.value!.trim();
    if (targetId.isEmpty) {
      return MockLyraStateBase.err(
        400,
        'InvalidValue',
        "Value of key 'id' should not be blank.",
      );
    }
    final idUuidErr = validateStrictUuid(targetId, 'id');
    if (idUuidErr != null) return idUuidErr;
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
