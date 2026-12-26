// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Immutable seed data builders for [MockLyraState].
///
/// Pure Dart with zero `dart:io`, `dart:ffi`, or `package:flutter` dependencies
/// so it runs identically on Flutter Web, Desktop (`LYRA_MOCK=true`), and
/// headless Dart/Flutter tests.
class MockLyraSeed {
  const MockLyraSeed._();

  static const String mockStorageRoot = '/mock/lyra';
  static const String mockDatabasePath = '/mock/lyra/lyra.db';
  static const String mockCasObjectsDir = '/mock/lyra/objects';

  /// Exact 21-table Core SQLite schema whitelist matching
  /// `core/src/services/database_maintenance_service.h` (`kAllowedTables`).
  static const List<Map<String, dynamic>> allowedTables = [
    {
      'table_name': 'Entity',
      'role': 'Polymorphic Entity Registry',
      'is_junction': false,
    },
    {
      'table_name': 'Track',
      'role': 'Playback Track Records',
      'is_junction': false,
    },
    {
      'table_name': 'Artist',
      'role': 'Creator & Performer Entities',
      'is_junction': false,
    },
    {
      'table_name': 'Artist_Alias',
      'role': 'Artist Name Aliases & Legal Names',
      'is_junction': false,
    },
    {
      'table_name': 'Album',
      'role': 'Release Collections',
      'is_junction': false,
    },
    {
      'table_name': 'Work',
      'role': 'Musical Compositions',
      'is_junction': false,
    },
    {
      'table_name': 'Playlist',
      'role': 'User Collections',
      'is_junction': false,
    },
    {'table_name': 'Tag', 'role': 'Classification Tags', 'is_junction': false},
    {'table_name': 'Asset', 'role': 'Physical CAS Blobs', 'is_junction': false},
    {
      'table_name': 'Audio',
      'role': 'Decoded Audio Entities',
      'is_junction': false,
    },
    {
      'table_name': 'Image',
      'role': 'Cover & Visual Assets',
      'is_junction': false,
    },
    {
      'table_name': 'Text',
      'role': 'Lyrics & Text Assets',
      'is_junction': false,
    },
    {
      'table_name': 'Source_Data',
      'role': 'Asset Provenance Records',
      'is_junction': false,
    },
    {
      'table_name': 'System_Config',
      'role': 'Engine Configuration Store',
      'is_junction': false,
    },
    {
      'table_name': 'Audio_Asset',
      'role': 'Audio ↔ Asset Links',
      'is_junction': true,
    },
    {
      'table_name': 'Track_Artist',
      'role': 'Track ↔ Artist Credits',
      'is_junction': true,
    },
    {
      'table_name': 'Track_Album',
      'role': 'Track ↔ Album Placements',
      'is_junction': true,
    },
    {
      'table_name': 'Playlist_Track',
      'role': 'Playlist ↔ Track Entries',
      'is_junction': true,
    },
    {
      'table_name': 'Entity_Images',
      'role': 'Entity ↔ Image Associations',
      'is_junction': true,
    },
    {
      'table_name': 'Entity_Tag',
      'role': 'Entity ↔ Tag Assignments',
      'is_junction': true,
    },
    {
      'table_name': 'Entity_Text',
      'role': 'Entity ↔ Text Associations',
      'is_junction': true,
    },
  ];

  static const Set<String> allowedTextFormats = {'lrc', 'txt', 'srt', 'ttml'};

  static const Set<String> allowedTextRoles = {
    'lyrics',
    'lyrics_translation',
    'lyrics_transliteration',
    'description',
    'biography',
    'liner_notes',
    'credits',
    'review',
    'trivia',
    'other',
  };

  static const Set<String> allowedTagEntityTypes = {
    'track',
    'album',
    'artist',
    'work',
    'playlist',
  };

  static const Set<String> allowedAliasSources = {
    'manual',
    'merge',
    'llm_confirmed',
    'import',
  };

  static const List<String> artistRolePriority = [
    'main',
    'featured',
    'remixer',
    'producer',
    'conductor',
    'performer',
    'engineer',
  ];

  static int artistRoleWeight(String role) {
    final idx = artistRolePriority.indexOf(role);
    return idx >= 0 ? idx : artistRolePriority.length;
  }

  static List<Map<String, dynamic>> createInitialArtistAliases() => [
    {
      'id': 'alias-001',
      'artist_id': 'art-001',
      'alias_name': 'Miles Dewey Davis III',
      'alias_normalized': 'miles dewey davis iii',
      'source': 'manual',
      'created_at': '2026-01-05T00:10:00.000Z',
    },
    {
      'id': 'alias-002',
      'artist_id': 'art-002',
      'alias_name': 'The Eagles',
      'alias_normalized': 'the eagles',
      'source': 'import',
      'created_at': '2026-01-08T00:10:00.000Z',
    },
  ];

  static const Set<String> allowedArtistRoles = {
    'main',
    'featured',
    'remixer',
    'producer',
    'conductor',
    'performer',
    'engineer',
  };

  static String mimeTypeForTextFormat(String format) {
    switch (format.toLowerCase()) {
      case 'lrc':
        return 'text/x-lrc';
      case 'srt':
        return 'application/x-subrip';
      case 'ttml':
        return 'application/ttml+xml';
      default:
        return 'text/plain';
    }
  }

  static const String orphanDbAudioHash =
      'aa11bb22cc33dd44ee55ff6600112233445566778899aabbccddeeff00112233';
  static const String orphanDbTextHash =
      'bb22cc33dd44ee55ff6600112233445566778899aabbccddeeff001122334455';
  static const String orphanDiskAudioHash =
      'cc33dd44ee55ff6600112233445566778899aabbccddeeff0011223344556677';

  static String buildCasObjectPath(String fileHash, String mimeType) {
    final ext = extensionForMime(mimeType);
    final dir1 = fileHash.length >= 2 ? fileHash.substring(0, 2) : '00';
    final dir2 = fileHash.length >= 4 ? fileHash.substring(2, 4) : '00';
    return '$mockCasObjectsDir/$dir1/$dir2/$fileHash.$ext';
  }

  static String extensionForMime(String mimeType) {
    final lower = mimeType.toLowerCase();
    if (lower.contains('flac')) return 'flac';
    if (lower.contains('wav')) return 'wav';
    if (lower.contains('mpeg') || lower.contains('mp3')) return 'mp3';
    if (lower.contains('aac') || lower.contains('mp4')) return 'm4a';
    if (lower.contains('ogg')) return 'ogg';
    if (lower.contains('jpeg') || lower.contains('jpg')) return 'jpg';
    if (lower.contains('png')) return 'png';
    if (lower.contains('webp')) return 'webp';
    if (lower.contains('lrc')) return 'lrc';
    if (lower.contains('subrip') || lower.contains('srt')) return 'srt';
    if (lower.contains('ttml')) return 'ttml';
    if (lower.contains('text')) return 'txt';
    return 'bin';
  }

  static String formatLabelForMime(String mimeType) {
    final lower = mimeType.toLowerCase();
    if (lower.contains('flac')) return 'FLAC';
    if (lower.contains('wav')) return 'WAV';
    if (lower.contains('mpeg') || lower.contains('mp3')) return 'MP3';
    if (lower.contains('aac') || lower.contains('mp4')) return 'AAC';
    if (lower.contains('ogg')) return 'OGG';
    if (lower.contains('dsd') || lower.contains('dsf')) return 'DSD';
    return 'FLAC';
  }

  /// Builds sample LRC lyrics migrated from `NowPlayingView`.
  static String sampleLyricsForTrack(String title, String artist) {
    return '''
[00:00.00]$title - $artist
[00:04.00]Soundwaves drifting through the digital sea
[00:10.00]Every frequency aligning in place
[00:16.00]Melodies echoing across cyberspace
[00:22.00]Bit-perfect playback, crystal clear
[00:28.00]Feel the rhythm in your soul
[00:34.00]Let the music take control
[00:40.00]Lyra audio engine in harmony''';
  }

  /// Deterministic 64-char hex digest for pure-Dart mock hashes.
  static String deterministicHex64(String input) {
    final buf = StringBuffer();
    for (int lane = 0; lane < 8; lane++) {
      int hash = (0x811c9dc5 ^ (lane * 0x9e3779b1)) & 0xffffffff;
      for (int i = 0; i < input.length; i++) {
        hash ^= input.codeUnitAt(i);
        hash = (hash * 0x01000193) & 0xffffffff;
      }
      hash ^= (lane * 0x45d9f3b) & 0xffffffff;
      hash = (hash * 0x01000193) & 0xffffffff;
      buf.write(hash.toRadixString(16).padLeft(8, '0'));
    }
    return buf.toString();
  }

  static List<Map<String, dynamic>> createInitialWorks() => [
    {
      'id': 'wrk-001',
      'title': 'Symphony No. 9 in D minor, Op. 125 "Choral"',
      'composer': 'Ludwig van Beethoven',
      'lyricist': 'Friedrich Schiller',
      'movement': 'IV. Presto - Allegro assai (Ode to Joy)',
      'composition_start_year': 1822,
      'composition_end_year': 1824,
      'composition_date_text': '1822-1824',
      'iswc': 'T-070.240.123-1',
      'musicbrainz_id': '0c72e276-8080-4965-9856-11f4864cbf7d',
    },
    {
      'id': 'wrk-002',
      'title': 'So What',
      'composer': 'Miles Davis',
      'composition_start_year': 1959,
      'composition_end_year': 1959,
      'composition_date_text': '1959',
      'iswc': 'T-070.123.456-7',
      'musicbrainz_id': '8d264585-e11a-4c28-bb8e-b8d910b8cf89',
    },
    {
      'id': 'wrk-003',
      'title': 'Hotel California',
      'composer': 'Don Felder, Don Henley, Glenn Frey',
      'lyricist': 'Don Henley, Glenn Frey',
      'composition_start_year': 1976,
      'composition_end_year': 1976,
      'composition_date_text': '1976',
      'iswc': 'T-070.789.012-3',
      'musicbrainz_id': '47d79b90-1cfa-4db8-b593-9c86950280eb',
    },
    {
      'id': 'wrk-004',
      'title': 'Giorgio by Moroder',
      'composer':
          'Thomas Bangalter, Guy-Manuel de Homem-Christo, Giorgio Moroder',
      'lyricist': 'Giorgio Moroder',
      'composition_start_year': 2013,
      'composition_end_year': 2013,
      'composition_date_text': '2013',
      'iswc': 'T-070.345.678-9',
      'musicbrainz_id': '7689de78-3a81-424d-bfe3-94c6f3708e1f',
    },
    {
      'id': 'wrk-005',
      'title': 'Time',
      'composer': 'David Gilmour, Nick Mason, Roger Waters, Richard Wright',
      'lyricist': 'Roger Waters',
      'composition_start_year': 1973,
      'composition_end_year': 1973,
      'composition_date_text': '1973',
      'iswc': 'T-070.901.234-5',
      'musicbrainz_id': 'b94b0d87-6e42-491c-b633-4fecbb5770b5',
    },
    {
      'id': 'wrk-006',
      'title': 'Aja',
      'composer': 'Donald Fagen, Walter Becker',
      'lyricist': 'Donald Fagen, Walter Becker',
      'composition_start_year': 1977,
      'composition_end_year': 1977,
      'composition_date_text': '1977',
      'iswc': 'T-070.567.890-1',
      'musicbrainz_id': 'cd0214db-0a4d-488f-a953-333e9d8e75db',
    },
  ];

  static List<Map<String, dynamic>> createInitialArtists() => [
    {
      'id': 'art-001',
      'name': 'Miles Davis',
      'role': 'Composer / Trumpet',
      'musicbrainz_id': '561d854a-6a28-4aa7-8c99-323e6ce46c2a',
      'spotify_id': '0kbYTNQb4Pb1rYvBk69HG8',
      'ytm_id': null,
      'created_at': '2026-01-05T00:00:00.000Z',
    },
    {
      'id': 'art-002',
      'name': 'Eagles',
      'role': 'Rock Band',
      'musicbrainz_id': 'f4a31f0a-51dd-4fa7-986d-3095c40c5ed9',
      'spotify_id': '0ECwFtbIWEVNwjlrfc6xoL',
      'ytm_id': null,
      'created_at': '2026-01-08T00:00:00.000Z',
    },
    {
      'id': 'art-003',
      'name': 'Daft Punk',
      'role': 'Electronic Duo',
      'musicbrainz_id': '056e4f3e-d505-4dad-8ec1-d04f521cbb56',
      'spotify_id': '4tZwfgrHOc3mvqYxwDOiq0',
      'ytm_id': null,
      'created_at': '2026-01-12T00:00:00.000Z',
    },
    {
      'id': 'art-004',
      'name': 'Pink Floyd',
      'role': 'Progressive Rock',
      'musicbrainz_id': '83d91898-d30c-47c0-b424-9592e8b9b412',
      'spotify_id': '0k17h0D3J5VfsdmQ1iZtE9',
      'ytm_id': null,
      'created_at': '2026-01-15T00:00:00.000Z',
    },
    {
      'id': 'art-005',
      'name': 'Herbert von Karajan',
      'role': 'Conductor',
      'musicbrainz_id': 'd2dda26a-9204-406a-a996-fb9d95d4293b',
      'spotify_id': null,
      'ytm_id': null,
      'created_at': '2026-01-18T00:00:00.000Z',
    },
    {
      'id': 'art-006',
      'name': 'Steely Dan',
      'role': 'Jazz Rock Ensemble',
      'musicbrainz_id': '9b28a9b2-3850-4ff6-8b2b-4ec404b85c18',
      'spotify_id': null,
      'ytm_id': null,
      'created_at': '2026-01-22T00:00:00.000Z',
    },
    {
      'id': 'art-007',
      'name': 'Dire Straits',
      'role': 'Rock Band',
      'musicbrainz_id': '614e3804-7d34-41d9-8777-7da44f627049',
      'spotify_id': null,
      'ytm_id': null,
      'created_at': '2026-01-25T00:00:00.000Z',
    },
  ];

  static List<Map<String, dynamic>> createInitialAlbums() => [
    {
      'id': 'alb-001',
      'title': 'Kind of Blue',
      'artist_name': 'Miles Davis',
      'release_year': 1959,
      'release_month': 8,
      'release_day': 17,
      'total_tracks': 5,
      'cover_art_hash': 'img-hash-001',
      'cover_color': '#1E3A8A',
      'format': 'FLAC 24/192',
      'created_at': '2026-01-05T00:00:00.000Z',
    },
    {
      'id': 'alb-002',
      'title': 'Hell Freezes Over',
      'artist_name': 'Eagles',
      'release_year': 1994,
      'release_month': 11,
      'release_day': 8,
      'total_tracks': 15,
      'cover_art_hash': 'img-hash-002',
      'cover_color': '#78350F',
      'format': 'FLAC 24/96',
      'created_at': '2026-01-08T00:00:00.000Z',
    },
    {
      'id': 'alb-003',
      'title': 'The Dark Side of the Moon',
      'artist_name': 'Pink Floyd',
      'release_year': 1973,
      'release_month': 3,
      'release_day': 1,
      'total_tracks': 10,
      'cover_art_hash': 'img-hash-004',
      'cover_color': '#0F172A',
      'format': 'WAV 24/96',
      'created_at': '2026-01-15T00:00:00.000Z',
    },
    {
      'id': 'alb-004',
      'title': 'Random Access Memories',
      'artist_name': 'Daft Punk',
      'release_year': 2013,
      'release_month': 5,
      'release_day': 17,
      'total_tracks': 13,
      'cover_art_hash': 'img-hash-003',
      'cover_color': '#475569',
      'format': 'FLAC 24/88.2',
      'created_at': '2026-01-12T00:00:00.000Z',
    },
    {
      'id': 'alb-005',
      'title': 'Aja',
      'artist_name': 'Steely Dan',
      'release_year': 1977,
      'release_month': 9,
      'release_day': 23,
      'total_tracks': 7,
      'cover_art_hash': null,
      'cover_color': '#14532D',
      'format': 'FLAC 24/96',
      'created_at': '2026-01-22T00:00:00.000Z',
    },
    {
      'id': 'alb-006',
      'title': 'Beethoven: 9 Symphonies',
      'artist_name': 'Berliner Philharmoniker',
      'release_year': 1963,
      'release_month': null,
      'release_day': null,
      'total_tracks': 36,
      'cover_art_hash': 'img-hash-006',
      'cover_color': '#831843',
      'format': 'FLAC 24/96',
      'created_at': '2026-01-18T00:00:00.000Z',
    },
  ];

  static List<Map<String, dynamic>> createInitialTracks() => [
    {
      'id': 'trk-001',
      'pcm_hash':
          '7f83b1657ff1fc53b92dc18148a1d65dfc2d4b1fa3d677284addd200126d9069',
      'work_id': 'wrk-003',
      'title': 'Hotel California (Live on MTV 1994)',
      'recording_year': 1994,
      'recording_month': 4,
      'recording_day': 25,
      'recording_location': 'Warner Bros. Studios, Burbank',
      'duration': 432000,
      'isrc': 'USPR37600010',
      'iswc': 'T-070.789.012-3',
      'musicbrainz_id': '7203e05a-8b83-4903-b09e-7bd048a1c93a',
      'ytm_id': null,
      'spotify_id': null,
      'track_number': 6,
      'disc_number': 1,
      'genre': 'Classic Rock',
      'artist_name': 'Eagles',
      'album_title': 'Hell Freezes Over',
      'verified': true,
    },
    {
      'id': 'trk-002',
      'pcm_hash':
          'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      'work_id': 'wrk-002',
      'title': 'So What',
      'recording_year': 1959,
      'recording_month': 3,
      'recording_day': 2,
      'recording_location': 'Columbia 30th Street Studio, NYC',
      'duration': 562000,
      'isrc': 'USSM15900001',
      'iswc': 'T-070.123.456-7',
      'musicbrainz_id': '8d264585-e11a-4c28-bb8e-b8d910b8cf89',
      'ytm_id': null,
      'spotify_id': null,
      'track_number': 1,
      'disc_number': 1,
      'genre': 'Modal Jazz',
      'artist_name': 'Miles Davis',
      'album_title': 'Kind of Blue',
      'verified': true,
    },
    {
      'id': 'trk-003',
      'pcm_hash':
          'a591a6d40bf420404a011733cfb7b190d62c65bf0bcda32b57b277d9ad9f146e',
      'work_id': 'wrk-004',
      'title': 'Giorgio by Moroder',
      'recording_year': 2013,
      'recording_month': null,
      'recording_day': null,
      'recording_location': 'Henson Recording Studios, Los Angeles',
      'duration': 544000,
      'isrc': 'USQX91300103',
      'iswc': 'T-070.345.678-9',
      'musicbrainz_id': '47023306-03f4-42b7-872f-57896fb3d45d',
      'ytm_id': null,
      'spotify_id': null,
      'track_number': 3,
      'disc_number': 1,
      'genre': 'Electronic / Disco',
      'artist_name': 'Daft Punk',
      'album_title': 'Random Access Memories',
      'verified': true,
    },
    {
      'id': 'trk-004',
      'pcm_hash':
          '2c26b46b68ffc68ff99b453c1d30413413422d706483bfa0f98a5e886266e7ae',
      'work_id': 'wrk-005',
      'title': 'Time',
      'recording_year': 1973,
      'recording_month': null,
      'recording_day': null,
      'recording_location': 'Abbey Road Studios, London',
      'duration': 413000,
      'isrc': 'GBAYE7300040',
      'iswc': 'T-070.901.234-5',
      'musicbrainz_id': '3b320ec6-9130-4eec-8c10-53bcba06a6b5',
      'ytm_id': null,
      'spotify_id': null,
      'track_number': 4,
      'disc_number': 1,
      'genre': 'Progressive Rock',
      'artist_name': 'Pink Floyd',
      'album_title': 'The Dark Side of the Moon',
      'verified': true,
    },
    {
      'id': 'trk-005',
      'pcm_hash':
          'fcde2b2edba56bf408601fb721fe9b5c338d10ee429ea04fae5511b68fbf8fb9',
      'work_id': 'wrk-001',
      'title': 'Symphony No. 9 in D Minor, Op. 125',
      'recording_year': 1977,
      'recording_month': null,
      'recording_day': null,
      'recording_location': 'Philharmonie, Berlin',
      'duration': 1455000,
      'isrc': 'DEF057700125',
      'iswc': 'T-070.240.123-1',
      'musicbrainz_id': '21f4be5c-4f76-47a3-8386-3507cf274b5c',
      'ytm_id': null,
      'spotify_id': null,
      'track_number': 4,
      'disc_number': 1,
      'genre': 'Classical / Romantic',
      'artist_name': 'Berliner Philharmoniker & Herbert von Karajan',
      'album_title': 'Beethoven: 9 Symphonies',
      'verified': true,
    },
    {
      'id': 'trk-006',
      'pcm_hash':
          'd2a5b672c22829af6ec173d5226b7ff33354972c50c4004383f80f6e5d439059',
      'work_id': 'wrk-006',
      'title': 'Aja',
      'recording_year': 1977,
      'recording_month': null,
      'recording_day': null,
      'recording_location': 'Village Recorder, West Los Angeles',
      'duration': 477000,
      'isrc': 'USMC17700020',
      'iswc': 'T-070.567.890-1',
      'musicbrainz_id': '7db86df0-0b61-460d-85ad-290076cf4843',
      'ytm_id': null,
      'spotify_id': null,
      'track_number': 2,
      'disc_number': 1,
      'genre': 'Jazz Rock',
      'artist_name': 'Steely Dan',
      'album_title': 'Aja',
      'verified': true,
    },
    {
      'id': 'trk-007',
      'pcm_hash':
          'ef2d127de37b942baad06145e54b0c619a1f22327b2ebbcfbec78f5564afe39d',
      'work_id': null,
      'title': 'Brothers in Arms',
      'recording_year': 1985,
      'recording_month': null,
      'recording_day': null,
      'recording_location': 'AIR Studios, Montserrat',
      'duration': 418000,
      'isrc': 'GBF088500009',
      'iswc': null,
      'musicbrainz_id': '86f99090-ffb8-4c12-a162-bbbe578a1a2e',
      'ytm_id': null,
      'spotify_id': null,
      'track_number': 9,
      'disc_number': 1,
      'genre': 'Roots Rock',
      'artist_name': 'Dire Straits',
      'album_title': 'Brothers in Arms',
      'verified': true,
    },
    {
      'id': 'trk-008',
      'pcm_hash':
          '8f434346648f6b96df89dda901c5176b10e6d83961dd3c1ac88b59b2dc327aa4',
      'work_id': 'wrk-002',
      'title': 'Blue in Green',
      'recording_year': 1959,
      'recording_month': 3,
      'recording_day': 2,
      'recording_location': 'Columbia 30th Street Studio, NYC',
      'duration': 337000,
      'isrc': 'USSM15900003',
      'iswc': null,
      'musicbrainz_id': 'bfb9b5f5-04fe-4dae-ba9b-648b260f1e82',
      'ytm_id': null,
      'spotify_id': null,
      'track_number': 3,
      'disc_number': 1,
      'genre': 'Modal Jazz',
      'artist_name': 'Miles Davis',
      'album_title': 'Kind of Blue',
      'verified': true,
    },
  ];

  static List<Map<String, dynamic>> createInitialTrackArtists() => [
    {
      'track_id': 'trk-001',
      'artist_id': 'art-002',
      'role': 'main',
      'position': 0,
    },
    {
      'track_id': 'trk-002',
      'artist_id': 'art-001',
      'role': 'main',
      'position': 0,
    },
    {
      'track_id': 'trk-003',
      'artist_id': 'art-003',
      'role': 'main',
      'position': 0,
    },
    {
      'track_id': 'trk-004',
      'artist_id': 'art-004',
      'role': 'main',
      'position': 0,
    },
    {
      'track_id': 'trk-005',
      'artist_id': 'art-005',
      'role': 'conductor',
      'position': 0,
    },
    {
      'track_id': 'trk-006',
      'artist_id': 'art-006',
      'role': 'main',
      'position': 0,
    },
    {
      'track_id': 'trk-007',
      'artist_id': 'art-007',
      'role': 'main',
      'position': 0,
    },
    {
      'track_id': 'trk-008',
      'artist_id': 'art-001',
      'role': 'main',
      'position': 0,
    },
  ];

  static List<Map<String, dynamic>> createInitialTrackAlbums() => [
    {'track_id': 'trk-002', 'album_id': 'alb-001', 'position': 1, 'disc_number': 1},
    {'track_id': 'trk-008', 'album_id': 'alb-001', 'position': 3, 'disc_number': 1},
    {'track_id': 'trk-001', 'album_id': 'alb-002', 'position': 6, 'disc_number': 1},
    {'track_id': 'trk-004', 'album_id': 'alb-003', 'position': 4, 'disc_number': 1},
    {'track_id': 'trk-003', 'album_id': 'alb-004', 'position': 3, 'disc_number': 1},
    {'track_id': 'trk-006', 'album_id': 'alb-005', 'position': 2, 'disc_number': 1},
    {'track_id': 'trk-005', 'album_id': 'alb-006', 'position': 4, 'disc_number': 1},
  ];

  static List<Map<String, dynamic>> createInitialPlaylists() => [
    {
      'id': 'pl-001',
      'title': 'Audiophile Reference Master',
      'description':
          'Bit-perfect 24-bit / 96-192 kHz acoustic reference recordings',
      'created_at': '2026-01-10T00:00:00.000Z',
      'updated_at': '2026-01-10T00:00:00.000Z',
    },
    {
      'id': 'pl-002',
      'title': 'Late Night Jazz',
      'description': 'Modal and post-bop classics in ultra-high resolution',
      'created_at': '2026-01-20T00:00:00.000Z',
      'updated_at': '2026-01-20T00:00:00.000Z',
    },
    {
      'id': 'pl-003',
      'title': 'Hi-Res Direct Stream',
      'description': 'DSD and master tape transfers without lossy compression',
      'created_at': '2026-02-01T00:00:00.000Z',
      'updated_at': '2026-02-01T00:00:00.000Z',
    },
  ];

  static Map<String, List<String>> createInitialPlaylistTracks() => {
    'pl-001': ['trk-001', 'trk-002', 'trk-003', 'trk-006'],
    'pl-002': ['trk-002', 'trk-008'],
    'pl-003': ['trk-004', 'trk-005', 'trk-007'],
  };

  static List<Map<String, dynamic>> createInitialTags() => [
    {
      'id': 'tag-001',
      'name': 'Audiophile',
      'category': 'quality',
      'created_at': '2026-01-03T00:00:00.000Z',
    },
    {
      'id': 'tag-002',
      'name': 'Hi-Res',
      'category': 'quality',
      'created_at': '2026-01-04T00:00:00.000Z',
    },
    {
      'id': 'tag-003',
      'name': 'DSD',
      'category': 'format',
      'created_at': '2026-01-06T00:00:00.000Z',
    },
    {
      'id': 'tag-004',
      'name': 'Direct Stream',
      'category': 'source',
      'created_at': '2026-01-09T00:00:00.000Z',
    },
    {
      'id': 'tag-005',
      'name': 'Live Recording',
      'category': 'type',
      'created_at': '2026-01-11T00:00:00.000Z',
    },
    {
      'id': 'tag-006',
      'name': 'Reference Master',
      'category': 'quality',
      'created_at': '2026-01-14T00:00:00.000Z',
    },
  ];

  static List<Map<String, String>> createInitialEntityTags() => [
    {'entity_id': 'trk-001', 'tag_id': 'tag-001'},
    {'entity_id': 'trk-001', 'tag_id': 'tag-005'},
    {'entity_id': 'trk-001', 'tag_id': 'tag-006'},
    {'entity_id': 'trk-002', 'tag_id': 'tag-001'},
    {'entity_id': 'trk-002', 'tag_id': 'tag-002'},
    {'entity_id': 'alb-001', 'tag_id': 'tag-001'},
    {'entity_id': 'alb-001', 'tag_id': 'tag-006'},
  ];

  static List<Map<String, dynamic>> createInitialAssets() => [
    // Audio assets (11 referenced audio files)
    {
      'file_hash':
          '7f83b1657ff1fc53b92dc18148a1d65dfc2d4b1fa3d677284addd200126d9069',
      'mime_type': 'audio/flac',
      'asset_type': 'audio',
      'file_size': 156824912,
      'created_at': '2026-01-15T10:30:00.000Z',
      'verified': true,
    },
    {
      'file_hash':
          'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      'mime_type': 'audio/flac',
      'asset_type': 'audio',
      'file_size': 382910400,
      'created_at': '2026-01-16T14:20:00.000Z',
      'verified': true,
    },
    {
      'file_hash':
          'a591a6d40bf420404a011733cfb7b190d62c65bf0bcda32b57b277d9ad9f146e',
      'mime_type': 'audio/flac',
      'asset_type': 'audio',
      'file_size': 192840192,
      'created_at': '2026-02-01T09:12:00.000Z',
      'verified': true,
    },
    {
      'file_hash':
          '2c26b46b68ffc68ff99b453c1d30413413422d706483bfa0f98a5e886266e7ae',
      'mime_type': 'audio/wav',
      'asset_type': 'audio',
      'file_size': 238192000,
      'created_at': '2026-02-05T16:45:00.000Z',
      'verified': true,
    },
    {
      'file_hash':
          'fcde2b2edba56bf408601fb721fe9b5c338d10ee429ea04fae5511b68fbf8fb9',
      'mime_type': 'audio/flac',
      'asset_type': 'audio',
      'file_size': 524288000,
      'created_at': '2026-02-10T11:00:00.000Z',
      'verified': true,
    },
    {
      'file_hash':
          'cda1b2c3d4e5f60718293a4b5c6d7e8f0123456789abcdef0123456789abcdef',
      'mime_type': 'audio/wav',
      'asset_type': 'audio',
      'file_size': 76200000,
      'created_at': '2026-01-20T11:15:00.000Z',
      'verified': true,
    },
    {
      'file_hash':
          '9f8e7d6c5b4a39281701f2e3d4c5b6a70123456789abcdef0123456789abcdef',
      'mime_type': 'audio/flac',
      'asset_type': 'audio',
      'file_size': 312000000,
      'created_at': '2026-01-25T14:00:00.000Z',
      'verified': true,
    },
    {
      'file_hash':
          'b5a2c3d4e5f60718293a4b5c6d7e8f000123456789abcdef0123456789abcdef',
      'mime_type': 'audio/mpeg',
      'asset_type': 'audio',
      'file_size': 17280000,
      'created_at': '2026-01-28T16:00:00.000Z',
      'verified': true,
    },
    {
      'file_hash':
          'd2a5b672c22829af6ec173d5226b7ff33354972c50c4004383f80f6e5d439059',
      'mime_type': 'audio/flac',
      'asset_type': 'audio',
      'file_size': 180000000,
      'created_at': '2026-02-12T15:30:00.000Z',
      'verified': true,
    },
    {
      'file_hash':
          'ef2d127de37b942baad06145e54b0c619a1f22327b2ebbcfbec78f5564afe39d',
      'mime_type': 'audio/wav',
      'asset_type': 'audio',
      'file_size': 73700000,
      'created_at': '2026-02-15T13:00:00.000Z',
      'verified': true,
    },
    {
      'file_hash':
          '8f434346648f6b96df89dda901c5176b10e6d83961dd3c1ac88b59b2dc327aa4',
      'mime_type': 'audio/flac',
      'asset_type': 'audio',
      'file_size': 228000000,
      'created_at': '2026-02-16T17:45:00.000Z',
      'verified': true,
    },
    // Image assets (6 referenced image files)
    {
      'file_hash': 'img-hash-001',
      'mime_type': 'image/jpeg',
      'asset_type': 'image',
      'file_size': 4200000,
      'created_at': '2026-01-15T10:30:00.000Z',
      'verified': true,
    },
    {
      'file_hash': 'img-hash-002',
      'mime_type': 'image/jpeg',
      'asset_type': 'image',
      'file_size': 3100000,
      'created_at': '2026-01-16T11:00:00.000Z',
      'verified': true,
    },
    {
      'file_hash': 'img-hash-003',
      'mime_type': 'image/png',
      'asset_type': 'image',
      'file_size': 1500000,
      'created_at': '2026-01-17T14:15:00.000Z',
      'verified': true,
    },
    {
      'file_hash': 'img-hash-004',
      'mime_type': 'image/webp',
      'asset_type': 'image',
      'file_size': 2800000,
      'created_at': '2026-01-18T09:20:00.000Z',
      'verified': true,
    },
    {
      'file_hash': 'img-hash-005',
      'mime_type': 'image/jpeg',
      'asset_type': 'image',
      'file_size': 1900000,
      'created_at': '2026-01-19T16:40:00.000Z',
      'verified': true,
    },
    {
      'file_hash': 'img-hash-006',
      'mime_type': 'image/png',
      'asset_type': 'image',
      'file_size': 2200000,
      'created_at': '2026-01-20T13:10:00.000Z',
      'verified': true,
    },
    // DB orphan assets (unreferenced by Audio_Asset, Image, or Text)
    {
      'file_hash': orphanDbAudioHash,
      'mime_type': 'audio/flac',
      'asset_type': 'audio',
      'file_size': 48234496,
      'created_at': '2026-02-18T08:15:00.000Z',
      'verified': true,
    },
    {
      'file_hash': orphanDbTextHash,
      'mime_type': 'text/plain',
      'asset_type': 'text',
      'file_size': 312,
      'created_at': '2026-02-20T12:00:00.000Z',
      'verified': true,
    },
  ];

  static Map<String, Map<String, dynamic>> createInitialOrphanInspections() => {
    orphanDbAudioHash: {
      'kind': 'audio',
      'format': 'FLAC',
      'duration': 214.5,
      'sample_rate': 96000,
      'channels': 2,
      'has_cover_art': false,
      'title': 'Soundcheck Demo (Unused Take)',
      'artist': 'Studio Session',
      'album': 'Test Pressings',
    },
    orphanDbTextHash: {
      'kind': 'text',
      'format': 'LRC',
      'preview':
          '[00:00.00]Draft liner notes & alternate lyrics\n[00:08.50]Archived before final mastering pass',
      'truncated': false,
    },
  };

  /// Untracked disk files existing under `objects/` with no DB `Asset` row.
  static List<Map<String, dynamic>> createInitialDiskUntrackedFiles() => [
    {
      'file_hash': orphanDiskAudioHash,
      'path': buildCasObjectPath(orphanDiskAudioHash, 'audio/wav'),
      'file_exists': true,
      'file_size': 19456000,
      'mime_type': 'audio/wav',
      'asset_type': 'audio',
      'inspection': {
        'kind': 'audio',
        'format': 'WAV',
        'duration': 98.2,
        'sample_rate': 44100,
        'channels': 2,
        'has_cover_art': false,
        'title': 'Tape Calibration Tone (1kHz)',
        'artist': null,
        'album': null,
      },
    },
  ];

  static List<Map<String, dynamic>> createInitialAudios() => [
    // trk-001 Version 1: Master 24/96 FLAC
    {
      'pcm_hash':
          '7f83b1657ff1fc53b92dc18148a1d65dfc2d4b1fa3d677284addd200126d9069',
      'parent_hash': '',
      'quality_score': 99,
      'bit_depth': 24,
      'sample_rate': 96000,
      'channels': 2,
      'duration': 432.0,
      'integrated_loudness': -14.2,
      'true_peak': -0.5,
    },
    // trk-001 Version 2: Derived 16/44.1 CD WAV
    {
      'pcm_hash':
          '7f83b16500000000000000000000000000000000000000000000000000004416',
      'parent_hash':
          '7f83b1657ff1fc53b92dc18148a1d65dfc2d4b1fa3d677284addd200126d9069',
      'quality_score': 92,
      'bit_depth': 16,
      'sample_rate': 44100,
      'channels': 2,
      'duration': 432.0,
      'integrated_loudness': -14.0,
      'true_peak': -0.1,
    },
    // trk-001 Version 3: Derived 24/192 Vinyl Rip FLAC
    {
      'pcm_hash':
          '7f83b16500000000000000000000000000000000000000000000000000019224',
      'parent_hash':
          '7f83b1657ff1fc53b92dc18148a1d65dfc2d4b1fa3d677284addd200126d9069',
      'quality_score': 98,
      'bit_depth': 24,
      'sample_rate': 192000,
      'channels': 2,
      'duration': 432.1,
      'integrated_loudness': -16.5,
      'true_peak': -1.1,
    },
    // trk-001 Version 4: Derived 16/44.1 MP3 Lossy
    {
      'pcm_hash':
          '7f83b16500000000000000000000000000000000000000000000000000000320',
      'parent_hash':
          '7f83b1657ff1fc53b92dc18148a1d65dfc2d4b1fa3d677284addd200126d9069',
      'quality_score': 78,
      'bit_depth': 16,
      'sample_rate': 44100,
      'channels': 2,
      'duration': 432.0,
      'integrated_loudness': -13.8,
      'true_peak': -0.2,
    },
    {
      'pcm_hash':
          'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      'parent_hash': '',
      'quality_score': 98,
      'bit_depth': 24,
      'sample_rate': 192000,
      'channels': 2,
      'duration': 562.0,
      'integrated_loudness': -18.5,
      'true_peak': -1.2,
    },
    {
      'pcm_hash':
          'a591a6d40bf420404a011733cfb7b190d62c65bf0bcda32b57b277d9ad9f146e',
      'parent_hash': '',
      'quality_score': 96,
      'bit_depth': 24,
      'sample_rate': 88200,
      'channels': 2,
      'duration': 544.0,
      'integrated_loudness': -11.8,
      'true_peak': -0.1,
    },
    {
      'pcm_hash':
          '2c26b46b68ffc68ff99b453c1d30413413422d706483bfa0f98a5e886266e7ae',
      'parent_hash': '',
      'quality_score': 97,
      'bit_depth': 24,
      'sample_rate': 96000,
      'channels': 2,
      'duration': 413.0,
      'integrated_loudness': -13.6,
      'true_peak': -0.3,
    },
    {
      'pcm_hash':
          'fcde2b2edba56bf408601fb721fe9b5c338d10ee429ea04fae5511b68fbf8fb9',
      'parent_hash': '',
      'quality_score': 95,
      'bit_depth': 24,
      'sample_rate': 96000,
      'channels': 2,
      'duration': 1455.0,
      'integrated_loudness': -20.4,
      'true_peak': -1.8,
    },
    {
      'pcm_hash':
          'd2a5b672c22829af6ec173d5226b7ff33354972c50c4004383f80f6e5d439059',
      'parent_hash': '',
      'quality_score': 99,
      'bit_depth': 24,
      'sample_rate': 96000,
      'channels': 2,
      'duration': 477.0,
      'integrated_loudness': -15.1,
      'true_peak': -0.6,
    },
    {
      'pcm_hash':
          'ef2d127de37b942baad06145e54b0c619a1f22327b2ebbcfbec78f5564afe39d',
      'parent_hash': '',
      'quality_score': 92,
      'bit_depth': 16,
      'sample_rate': 44100,
      'channels': 2,
      'duration': 418.0,
      'integrated_loudness': -16.0,
      'true_peak': -0.8,
    },
    {
      'pcm_hash':
          '8f434346648f6b96df89dda901c5176b10e6d83961dd3c1ac88b59b2dc327aa4',
      'parent_hash': '',
      'quality_score': 98,
      'bit_depth': 24,
      'sample_rate': 192000,
      'channels': 2,
      'duration': 337.0,
      'integrated_loudness': -19.2,
      'true_peak': -1.4,
    },
  ];

  static List<Map<String, String>> createInitialAudioAssets() => [
    {
      'pcm_hash':
          '7f83b1657ff1fc53b92dc18148a1d65dfc2d4b1fa3d677284addd200126d9069',
      'file_hash':
          '7f83b1657ff1fc53b92dc18148a1d65dfc2d4b1fa3d677284addd200126d9069',
    },
    {
      'pcm_hash':
          '7f83b16500000000000000000000000000000000000000000000000000004416',
      'file_hash':
          'cda1b2c3d4e5f60718293a4b5c6d7e8f0123456789abcdef0123456789abcdef',
    },
    {
      'pcm_hash':
          '7f83b16500000000000000000000000000000000000000000000000000019224',
      'file_hash':
          '9f8e7d6c5b4a39281701f2e3d4c5b6a70123456789abcdef0123456789abcdef',
    },
    {
      'pcm_hash':
          '7f83b16500000000000000000000000000000000000000000000000000000320',
      'file_hash':
          'b5a2c3d4e5f60718293a4b5c6d7e8f000123456789abcdef0123456789abcdef',
    },
    {
      'pcm_hash':
          'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      'file_hash':
          'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
    },
    {
      'pcm_hash':
          'a591a6d40bf420404a011733cfb7b190d62c65bf0bcda32b57b277d9ad9f146e',
      'file_hash':
          'a591a6d40bf420404a011733cfb7b190d62c65bf0bcda32b57b277d9ad9f146e',
    },
    {
      'pcm_hash':
          '2c26b46b68ffc68ff99b453c1d30413413422d706483bfa0f98a5e886266e7ae',
      'file_hash':
          '2c26b46b68ffc68ff99b453c1d30413413422d706483bfa0f98a5e886266e7ae',
    },
    {
      'pcm_hash':
          'fcde2b2edba56bf408601fb721fe9b5c338d10ee429ea04fae5511b68fbf8fb9',
      'file_hash':
          'fcde2b2edba56bf408601fb721fe9b5c338d10ee429ea04fae5511b68fbf8fb9',
    },
    {
      'pcm_hash':
          'd2a5b672c22829af6ec173d5226b7ff33354972c50c4004383f80f6e5d439059',
      'file_hash':
          'd2a5b672c22829af6ec173d5226b7ff33354972c50c4004383f80f6e5d439059',
    },
    {
      'pcm_hash':
          'ef2d127de37b942baad06145e54b0c619a1f22327b2ebbcfbec78f5564afe39d',
      'file_hash':
          'ef2d127de37b942baad06145e54b0c619a1f22327b2ebbcfbec78f5564afe39d',
    },
    {
      'pcm_hash':
          '8f434346648f6b96df89dda901c5176b10e6d83961dd3c1ac88b59b2dc327aa4',
      'file_hash':
          '8f434346648f6b96df89dda901c5176b10e6d83961dd3c1ac88b59b2dc327aa4',
    },
  ];

  static List<Map<String, dynamic>> createInitialImages() => [
    {
      'image_hash': 'img-meta-001',
      'file_hash': 'img-hash-001',
      'width': 3000,
      'height': 3000,
      'dominant_color': '#1E3A8A',
      'role': 'front',
      'mime_type': 'image/jpeg',
      'file_size': 4200000,
      'color_format': '24-bit RGB',
    },
    {
      'image_hash': 'img-meta-002',
      'file_hash': 'img-hash-002',
      'width': 2400,
      'height': 2400,
      'dominant_color': '#D97706',
      'role': 'front',
      'mime_type': 'image/jpeg',
      'file_size': 3100000,
      'color_format': '24-bit RGB',
    },
    {
      'image_hash': 'img-meta-003',
      'file_hash': 'img-hash-003',
      'width': 2048,
      'height': 1024,
      'dominant_color': '#065F46',
      'role': 'spectrogram',
      'mime_type': 'image/png',
      'file_size': 1500000,
      'color_format': '32-bit RGBA',
    },
    {
      'image_hash': 'img-meta-004',
      'file_hash': 'img-hash-004',
      'width': 3000,
      'height': 3000,
      'dominant_color': '#111827',
      'role': 'front',
      'mime_type': 'image/webp',
      'file_size': 2800000,
      'color_format': '24-bit RGB',
    },
    {
      'image_hash': 'img-meta-005',
      'file_hash': 'img-hash-005',
      'width': 1600,
      'height': 2000,
      'dominant_color': '#4B5563',
      'role': 'artist_avatar',
      'mime_type': 'image/jpeg',
      'file_size': 1900000,
      'color_format': '24-bit RGB',
    },
    {
      'image_hash': 'img-meta-006',
      'file_hash': 'img-hash-006',
      'width': 1800,
      'height': 2400,
      'dominant_color': '#F3F4F6',
      'role': 'leaflet',
      'mime_type': 'image/png',
      'file_size': 2200000,
      'color_format': '24-bit RGB',
    },
  ];

  static List<Map<String, dynamic>> createInitialEntityImages() => [
    {'entity_id': 'alb-001', 'image_hash': 'img-meta-001', 'role': 'front'},
    {'entity_id': 'alb-002', 'image_hash': 'img-meta-002', 'role': 'front'},
    {'entity_id': 'alb-004', 'image_hash': 'img-meta-003', 'role': 'front'},
    {'entity_id': 'alb-003', 'image_hash': 'img-meta-004', 'role': 'front'},
    {
      'entity_id': 'art-001',
      'image_hash': 'img-meta-005',
      'role': 'artist_avatar',
    },
    {'entity_id': 'alb-006', 'image_hash': 'img-meta-006', 'role': 'leaflet'},
  ];

  static List<Map<String, dynamic>> createInitialSourceData() => [
    {
      'id': 'src-001',
      'file_hash':
          '7f83b1657ff1fc53b92dc18148a1d65dfc2d4b1fa3d677284addd200126d9069',
      'source_type': 'cd_rip',
      'original_path':
          '/Volumes/MasterAudio/Eagles/HellFreezesOver/01_Hotel_California.flac',
      'created_at': '2026-01-15T10:30:00.000Z',
      'note':
          'EAC Secure Mode (v1.6), AccurateRip confidence 28/28, Plextor Premium II',
    },
    {
      'id': 'src-001-cd',
      'file_hash':
          'cda1b2c3d4e5f60718293a4b5c6d7e8f0123456789abcdef0123456789abcdef',
      'source_type': 'cd_rip',
      'original_path':
          '/Volumes/RedbookCD/Eagles/HellFreezesOver_CD/01_HotelCalifornia.wav',
      'created_at': '2026-01-20T11:15:00.000Z',
      'note':
          'EAC Secure Mode (v1.6) AccurateRip confidence 28/28, Plextor Premium II CD-DA',
    },
    {
      'id': 'src-001-vinyl',
      'file_hash':
          '9f8e7d6c5b4a39281701f2e3d4c5b6a70123456789abcdef0123456789abcdef',
      'source_type': 'vinyl_rip',
      'original_path':
          '/Volumes/VinylRip/Eagles/HellFreezesOver_LP/01_HotelCalifornia.flac',
      'created_at': '2026-01-25T14:00:00.000Z',
      'note':
          'Technics SL-1200G + Audio-Technica ART9XI MC cartridge, RME ADI-2 Pro FS R 192kHz/24bit',
    },
    {
      'id': 'src-002',
      'file_hash':
          'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      'source_type': 'studio_master',
      'original_path':
          '/Volumes/StudioVault/MilesDavis/KindOfBlue_192k24b/01_SoWhat.flac',
      'created_at': '2026-01-16T14:20:00.000Z',
      'note':
          'Columbia Legacy 192kHz/24bit Transfer from 3-track 1/2" original session tapes',
    },
    {
      'id': 'src-003',
      'file_hash':
          'a591a6d40bf420404a011733cfb7b190d62c65bf0bcda32b57b277d9ad9f146e',
      'source_type': 'digital_download',
      'original_path': '/Volumes/Downloads/DaftPunk/RAM_Qobuz/03_Giorgio.flac',
      'created_at': '2026-02-01T09:12:00.000Z',
      'note': 'Qobuz Hi-Res Master 24-Bit / 88.2 kHz Purchase',
    },
    {
      'id': 'src-004',
      'file_hash':
          '2c26b46b68ffc68ff99b453c1d30413413422d706483bfa0f98a5e886266e7ae',
      'source_type': 'vinyl_rip',
      'original_path':
          '/Volumes/VinylArchive/PinkFloyd/DSOTM_UK_1st_Press/04_Time.wav',
      'created_at': '2026-02-05T16:45:00.000Z',
      'note':
          'SME 30/2 + SME V + Koetsu Rosewood Signature, Lynx Hilo 24/96 PCM',
    },
    {
      'id': 'src-005',
      'file_hash':
          'fcde2b2edba56bf408601fb721fe9b5c338d10ee429ea04fae5511b68fbf8fb9',
      'source_type': 'studio_master',
      'original_path':
          '/Volumes/ClassicalMaster/DG/Beethoven9_Karajan_1963/04_Presto.flac',
      'created_at': '2026-02-10T11:00:00.000Z',
      'note':
          'Deutsche Grammophon 24/96 Remaster from original analogue master',
    },
    {
      'id': 'src-006',
      'file_hash':
          'd2a5b672c22829af6ec173d5226b7ff33354972c50c4004383f80f6e5d439059',
      'source_type': 'digital_download',
      'original_path':
          '/Volumes/HiRes/SteelyDan/Aja_AcousticSounds/01_BlackCow.flac',
      'created_at': '2026-02-12T15:30:00.000Z',
      'note': 'Acoustic Sounds / Analogue Productions Master',
    },
    {
      'id': 'src-007',
      'file_hash':
          'ef2d127de37b942baad06145e54b0c619a1f22327b2ebbcfbec78f5564afe39d',
      'source_type': 'cd_rip',
      'original_path':
          '/Volumes/Redbook/DireStraits/BrothersInArms_CD/01_SoFarAway.wav',
      'created_at': '2026-02-15T13:00:00.000Z',
      'note': 'Vertigo original 1985 Redbook CD rip',
    },
    {
      'id': 'src-008',
      'file_hash':
          '8f434346648f6b96df89dda901c5176b10e6d83961dd3c1ac88b59b2dc327aa4',
      'source_type': 'studio_master',
      'original_path':
          '/Volumes/StudioVault/MilesDavis/KindOfBlue_192k24b/03_BlueInGreen.flac',
      'created_at': '2026-02-16T17:45:00.000Z',
      'note': 'Columbia Legacy 192kHz/24bit Transfer',
    },
    {
      'id': 'src-001-mp3',
      'file_hash':
          'b5a2c3d4e5f60718293a4b5c6d7e8f000123456789abcdef0123456789abcdef',
      'source_type': 'digital_download',
      'original_path':
          '/Volumes/Downloads/Eagles/HellFreezesOver/01_HotelCalifornia_320k.mp3',
      'created_at': '2026-01-28T16:00:00.000Z',
      'note': 'LAME 3.100 -b 320 CBR stereo MP3 release',
    },
    // Provenance attached to DB orphan audio asset (will CASCADE on prune)
    {
      'id': 'src-orphan-001',
      'file_hash': orphanDbAudioHash,
      'source_type': 'cd_rip',
      'original_path': '/Volumes/Staging/Bonus/00_Soundcheck_Demo.flac',
      'created_at': '2026-02-18T08:15:00.000Z',
      'note': 'Unlinked staging import kept for manual review',
    },
  ];

  static List<Map<String, dynamic>> createInitialAudioDevices() => [
    {
      'id': 'default',
      'name': 'Default System Audio',
      'is_default': true,
      'min_channels': 2,
      'max_channels': 2,
      'min_sample_rate': 44100,
      'max_sample_rate': 48000,
    },
    {
      'id': 'usb-dac-01',
      'name': 'USB Audio DAC (Hi-Res PCM 192kHz)',
      'is_default': false,
      'min_channels': 2,
      'max_channels': 8,
      'min_sample_rate': 44100,
      'max_sample_rate': 192000,
    },
    {
      'id': 'headphones-01',
      'name': 'Headphones (3.5mm)',
      'is_default': false,
      'min_channels': 2,
      'max_channels': 2,
      'min_sample_rate': 44100,
      'max_sample_rate': 96000,
    },
  ];
}
