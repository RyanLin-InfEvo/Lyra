// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import 'package:ui/core/bridge/lyra_bridge.dart';
import 'helpers/stub_lyra_bridge.dart';
import 'package:ui/core/repositories/album_repository.dart';
import 'package:ui/core/repositories/artist_repository.dart';
import 'package:ui/core/repositories/asset_repository.dart';
import 'package:ui/core/repositories/audio_repository.dart';
import 'package:ui/core/repositories/playlist_repository.dart';
import 'package:ui/core/repositories/source_data_repository.dart';
import 'package:ui/core/repositories/tag_repository.dart';
import 'package:ui/core/repositories/track_repository.dart';
import 'package:ui/core/repositories/work_repository.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/core/repositories/text_repository.dart' show TextAssetRecord;
import 'package:ui/features/models/album.dart';
import 'package:ui/features/models/artist.dart';
import 'package:ui/features/models/audio.dart';
import 'package:ui/features/albums/album_detail_view.dart';
import 'package:ui/features/works/work_detail_view.dart';
import 'package:ui/features/artists/artist_detail_view.dart';
import 'package:ui/features/cas_pool/cas_view.dart';
import 'package:ui/features/import/import_workspace.dart';
import 'package:ui/features/models/cas_object.dart';
import 'package:ui/features/models/cover_tile_set.dart';
import 'package:ui/features/models/image_asset.dart';
import 'package:ui/features/models/playlist.dart';
import 'package:ui/features/models/source_data.dart';
import 'package:ui/features/models/track_probe.dart';
import 'package:ui/features/models/tag.dart';
import 'package:ui/features/models/artist_governance.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/models/work.dart';
import 'package:ui/core/models/audio_version_comparison.dart';
import 'package:ui/core/models/waveform_data.dart';
import 'package:ui/features/player/models/lyrics.dart';
import 'package:ui/features/services/core_music_service.dart';
import 'package:ui/features/services/music_service.dart';
import 'package:ui/features/shell/app_shell.dart';
import 'package:ui/features/shell/sidebar.dart';

Widget buildTestApp({MusicService? musicService}) {
  final service =
      musicService ?? CoreMusicService(bridge: _createTypeSafetyStubBridge());
  final themeModeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
  const factory = ShadcnFactory();

  return ShadApp(
    title: 'Lyra Test',
    debugShowCheckedModeBanner: false,
    home: ShadTheme(
      data: ShadThemeData(
        brightness: Brightness.dark,
        colorScheme: const ShadZincColorScheme.dark(),
      ),
      child: LyraDesignSystemScope(
        factory: factory,
        tokens: LyraThemeTokens.dark(),
        themeModeNotifier: themeModeNotifier,
        child: AppShell(musicService: service),
      ),
    ),
  );
}

class EmptyMusicService implements MusicService {
  @override
  Future<List<Track>> getTracks({String? query}) async => [];

  @override
  Future<List<Work>> getWorks({String? query}) async => [];

  @override
  Future<List<Album>> getAlbums({String? query}) async => [];

  @override
  Future<List<Artist>> getArtists({String? query}) async => [];

  @override
  Future<List<Playlist>> getPlaylists({String? query}) async => [];

  @override
  Future<List<Tag>> getTags() async => [];

  @override
  Future<Tag> createTag({
    required String name,
    String category = 'general',
  }) async {
    return Tag(id: 'tag-test', name: name, category: category);
  }

  @override
  Future<Tag> updateTag({
    required String id,
    String? name,
    String? category,
  }) async {
    return Tag(
      id: id,
      name: name ?? 'Updated',
      category: category ?? 'general',
    );
  }

  @override
  Future<void> deleteTag(String tagId) async {}

  @override
  Future<void> assignTag({
    required String entityId,
    required String tagId,
    String? entityType,
  }) async {}

  @override
  Future<void> removeTag({
    required String entityId,
    required String tagId,
    String? entityType,
  }) async {}

  @override
  Future<List<Tag>> getEntityTags(
    String entityId, {
    String? entityType,
  }) async => [];

  @override
  Future<List<TagEntityRef>> getTagEntities(
    String tagId, {
    String? entityType,
  }) async => [];

  @override
  Future<Playlist> createPlaylist({
    required String title,
    String? description,
    List<String> trackIds = const [],
  }) async {
    return Playlist(
      id: 'pl-test-new',
      title: title,
      description: description,
      trackIds: trackIds,
    );
  }

  @override
  Future<Playlist> updatePlaylist(Playlist playlist) async => playlist;

  @override
  Future<void> deletePlaylist(String playlistId) async {}

  @override
  Future<Album> createAlbum({
    required String title,
    int? releaseYear,
    int? releaseMonth,
    int? releaseDay,
  }) async => Album(
    id: 'alb-test-new',
    title: title,
    releaseYear: releaseYear,
    releaseMonth: releaseMonth,
    releaseDay: releaseDay,
  );

  @override
  Future<Album> updateAlbum(Album album) async => album;

  @override
  Future<void> deleteAlbum(String albumId) async {}

  @override
  Future<Artist> createArtist({required String name}) async =>
      Artist(id: 'art-test-new', name: name);

  @override
  Future<Artist> updateArtist(Artist artist) async => artist;

  @override
  Future<void> deleteArtist(String artistId) async {}

  @override
  Future<Work> createWork({
    required String title,
    int? compositionStartYear,
    int? compositionEndYear,
    String? compositionDateText,
    String? iswc,
    String? composer,
  }) async => Work(
    id: 'wrk-test-new',
    title: title,
    compositionStartYear: compositionStartYear,
    compositionEndYear: compositionEndYear,
    compositionDateText: compositionDateText,
    iswc: iswc,
    composer: composer,
  );

  @override
  Future<Work> updateWork(Work work) async => work;

  @override
  Future<void> deleteWork(String workId) async {}

  @override
  Future<List<CasObject>> getCasObjects() async => [];

  @override
  Future<TrackProbeMetadata> probeTrackMetadata(
    String sourcePath, {
    bool includeCoverThumbnail = false,
    int? coverThumbnailMaxDim,
  }) async {
    return TrackProbeMetadata(
      sourcePath: sourcePath,
      fileName: sourcePath.split('/').last,
      fallbackTitle: sourcePath.split('/').last,
    );
  }

  @override
  Future<Track> importTrack({
    String? sourcePath,
    String? sourceType,
    String? note,
    bool? importEmbeddedTitle,
    bool? importEmbeddedArtist,
    bool? importEmbeddedAlbum,
    bool? importEmbeddedDate,
    bool? importEmbeddedCover,
    bool? importEmbeddedLyrics,
    bool? importEmbeddedTrackNumber,
    String? title,
    String? artist,
    String? album,
    String? format,
    int? sampleRate,
    int? bitDepth,
    String? simulatedHash,
    String? titleOverride,
    String? albumOverride,
    String? workOverride,
    int? trackNumberOverride,
    List<TrackArtistInput>? artistsOverride,
    List<AliasRecordInput>? aliasesToRecord,
  }) async {
    return Track(
      id: 'trk-test-imported',
      title: title,
      artistName: artist,
      albumTitle: album,
      format: format,
      sampleRate: sampleRate,
      bitDepth: bitDepth,
      pcmHash: simulatedHash ?? '',
    );
  }

  @override
  Future<Audio?> getAudioDetails(String pcmHash) async => null;

  @override
  Future<SourceData?> getSourceData(String fileHash) async => null;

  @override
  Future<SourceData> createSourceData(SourceData sourceData) async =>
      sourceData;

  @override
  Future<Asset?> getAsset(String fileHash) async => null;

  @override
  Future<ImageAsset?> getImageAsset(String fileHash) async => null;

  @override
  Future<List<Audio>> getAudioVersions(String pcmHash) async => [];

  @override
  Future<List<Track>> getTracksByPcmHash(String pcmHash) async => [];

  @override
  Future<void> switchTrackAudio(String trackId, String newPcmHash) async {}

  @override
  Future<void> updateAudioParent(String pcmHash, String? parentHash) async {}

  @override
  Future<List<Audio>> setFamilyRoot(String pcmHash) async => const [];

  @override
  Future<AudioVersionComparison> compareAudioVersions({
    String? trackId,
    List<String>? pcmHashes,
    String? preferredFormat,
  }) async => const AudioVersionComparison(recommendedMaster: '', versions: []);

  @override
  Future<IngestAssetResult> ingestAsset(
    String sourcePath, {
    String? sourceType,
    String? note,
  }) async => const IngestAssetResult(
    fileHash: '',
    assetType: 'audio',
    mimeType: '',
    fileSize: 0,
    pcmHash: '',
    raw: {},
  );

  @override
  Future<void> addTrackToPlaylist(String playlistId, String trackId) async {}

  @override
  Future<void> removeTrackFromPlaylist(
    String playlistId,
    String trackId, {
    int? atIndex,
  }) async {}

  @override
  Future<void> reorderPlaylistTracks(
    String playlistId,
    int oldIndex,
    int newIndex,
  ) async {}

  @override
  Future<Track> updateTrack(
    Track track, {
    bool clearWork = false,
    bool syncAlbumRelation = true,
    bool syncArtistRelation = true,
    String? targetAlbumId,
    int? previousTrackNumber,
    int? previousDiscNumber,
  }) async => track;

  @override
  Future<Track> updateTrackWork(String trackId, String? workId) async =>
      Track(id: trackId, workId: workId);

  @override
  Future<void> deleteTrack(String trackId) async {}

  @override
  Future<void> deleteAudio(String pcmHash) async {}

  @override
  Future<void> deleteAsset(String fileHash) async {}

  @override
  Future<void> updateTrackAlbum(
    String trackId,
    String albumId, {
    int? position,
    int? discNumber,
    bool clearDiscNumber = false,
  }) async {}

  @override
  Future<WaveformData> getWaveform(
    String trackIdOrPcmHash, {
    int points = 120,
  }) async => WaveformData.fallback(pcmHash: trackIdOrPcmHash, points: points);

  @override
  Future<LyricsData?> getTrackLyrics(
    String trackId, {
    String? language,
  }) async => null;

  @override
  Future<List<TextAssetRecord>> getEntityTexts(
    String entityId, {
    String? role,
    String? language,
  }) async => const [];

  @override
  Future<TextAssetRecord> getText({
    String? textHash,
    String? entityId,
    String? role,
    String? language,
  }) async => TextAssetRecord(textHash: textHash ?? '', fileHash: '');

  @override
  Future<TextAssetRecord> saveText({
    required String entityId,
    required String role,
    String? content,
    String? format,
    String? language,
    String? textHash,
  }) async => TextAssetRecord(
    textHash: textHash ?? 'mock-text',
    fileHash: 'mock-file',
    role: role,
    format: format ?? 'txt',
    language: language ?? '',
    content: content,
  );

  @override
  Future<void> unlinkText({
    required String entityId,
    required String textHash,
  }) async {}

  @override
  Future<ImageAsset?> getTrackCover(String trackId) async => null;

  @override
  Future<ImageAsset?> getAlbumCover(String albumId) async => null;

  @override
  Future<ImageAsset?> getArtistCover(String artistId) async => null;

  @override
  Future<ImageAsset?> getPlaylistCover(String playlistId) async => null;

  final ValueNotifier<int> _coverRevision = ValueNotifier<int>(0);

  @override
  ValueListenable<int> get coverRevision => _coverRevision;

  @override
  Future<ImageAsset?> getTagCover(String tagId) async => null;

  @override
  Future<ImageAsset?> getWorkCover(String workId) async => null;

  @override
  Future<CoverTileSet> getCollectionCoverTiles(
    String entityId, {
    int maxTiles = 9,
  }) async => CoverTileSet.empty(entityId: entityId);

  @override
  Future<List<ImageAsset>> getEntityImages(
    String entityId, {
    String? role,
  }) async => [];

  @override
  Future<ImageAsset> ingestImage(
    String sourcePath, {
    String sourceType = 'local_import',
    String? note,
  }) async => const ImageAsset(imageHash: 'img-test', fileHash: 'img-test');

  @override
  Future<ImageAsset> setEntityImage({
    required String entityId,
    required String imageHash,
    required String role,
    bool? replaceRole,
  }) async => ImageAsset(imageHash: imageHash, fileHash: imageHash, role: role);

  @override
  Future<int> unlinkEntityImage({
    required String entityId,
    String? imageHash,
    String? role,
  }) async => 1;

  @override
  Future<ImagePage> listImages({
    int offset = 0,
    int limit = 50,
    String? entityId,
    String? search,
  }) async => const ImagePage();

  @override
  Future<List<Track>> getAlbumTracks(String albumId) async => [];

  @override
  Future<List<Track>> getArtistTracks(String artistId) async => [];

  @override
  Future<List<Album>> getArtistAlbums(String artistId) async => [];
}

void main() {
  group('Model Deserialization & Null Safety Tests', () {
    test(
      'Playlist.fromJson handles nulls, int IDs, and diverse structures',
      () {
        // Completely empty map
        final p1 = Playlist.fromJson({});
        expect(p1.id, '');
        expect(p1.title, '');
        expect(p1.description, isNull);
        expect(p1.trackIds, isEmpty);
        expect(p1.trackCount, 0);
        expect(p1.displayTitle, 'Untitled Playlist');

        // Integer id, integer title, tracks list with map items
        final p2 = Playlist.fromJson({
          'id': 12345,
          'title': 9999,
          'description': 'Description text',
          'tracks': [
            {'id': 'trk-1'},
            {'track_id': 'trk-2'},
            'trk-3',
            null,
          ],
          'created_at': '2026-01-01T00:00:00.000Z',
          'cover_art_hash': 445566,
        });
        expect(p2.id, '12345');
        expect(p2.title, '9999');
        expect(p2.description, 'Description text');
        expect(p2.trackIds, equals(['trk-1', 'trk-2', 'trk-3']));
        expect(p2.coverArtHash, '445566');
      },
    );

    test('Track.fromJson handles nulls, doubles, integer booleans', () {
      final t1 = Track.fromJson({});
      expect(t1.id, '');
      expect(t1.pcmHash, '');
      expect(t1.title, isNull);
      expect(t1.displayTitle, 'Untitled Track');
      expect(t1.artist, '');
      expect(t1.album, '');
      expect(t1.verified, isTrue);

      final t2 = Track.fromJson({
        'id': 101,
        'pcm_hash': 998877,
        'recording_year': 1994.0, // double
        'recording_month': '12', // string
        'recording_day': 25,
        'duration_ms': '360000', // string ms
        'sample_rate': 96000.0, // double
        'bit_depth': '24', // string
        'verified': 0, // integer bool
      });
      expect(t2.id, '101');
      expect(t2.pcmHash, '998877');
      expect(t2.recordingYear, 1994);
      expect(t2.recordingMonth, 12);
      expect(t2.recordingDay, 25);
      expect(t2.durationMs, 360000);
      expect(t2.sampleRate, 96000);
      expect(t2.bitDepth, 24);
      expect(t2.verified, isFalse);
    });

    test('Album.fromJson handles nulls, int colors, and numeric years', () {
      final a1 = Album.fromJson({});
      expect(a1.id, '');
      expect(a1.title, '');
      expect(a1.displayTitle, 'Untitled Album');
      expect(a1.displayArtist, 'Unknown Artist');
      expect(a1.year, 0);
      expect(a1.trackCount, 0);

      final a2 = Album.fromJson({
        'id': 500,
        'title': 'Test Album',
        'release_year': '2026',
        'total_tracks': 12.0,
        'total_discs': '2',
        'cover_color': 0xFF1E3A8A,
      });
      expect(a2.id, '500');
      expect(a2.releaseYear, 2026);
      expect(a2.totalTracks, 12);
      expect(a2.totalDiscs, 2);
      expect(a2.coverColor, const Color(0xFF1E3A8A));
    });

    test('Artist.fromJson handles nulls and non-strings', () {
      final art1 = Artist.fromJson({});
      expect(art1.id, '');
      expect(art1.name, '');
      expect(art1.displayName, 'Unknown Artist');
      expect(art1.hasExternalIds, isFalse);

      final art2 = Artist.fromJson({
        'id': 77,
        'name': 'Daft Punk',
        'spotify_id': 12345,
      });
      expect(art2.id, '77');
      expect(art2.name, 'Daft Punk');
      expect(art2.spotifyId, '12345');
      expect(art2.hasExternalIds, isTrue);
    });

    test('Work.fromJson handles nulls and non-strings', () {
      final w1 = Work.fromJson({});
      expect(w1.id, '');
      expect(w1.title, '');
      expect(w1.compositionStartYear, isNull);

      final w2 = Work.fromJson({
        'id': 10,
        'title': 'Symphony No. 9',
        'composition_start_year': '1822',
        'composition_end_year': 1824.0,
      });
      expect(w2.id, '10');
      expect(w2.compositionStartYear, 1822);
      expect(w2.compositionEndYear, 1824);
    });

    test('Asset.fromJson and ImageAsset.fromJson handle type conversions', () {
      final asset = Asset.fromJson({
        'file_hash': 123456,
        'file_size': '1048576',
        'verified': 1,
      });
      expect(asset.fileHash, '123456');
      expect(asset.fileSize, 1048576);
      expect(asset.verified, isTrue);

      final image = ImageAsset.fromJson({
        'image_hash': 'img1',
        'file_hash': 'file1',
        'width': '500',
        'height': 500.0,
        'dominant_color': '#1E3A8A',
        'file_size': 50000.0,
      });
      expect(image.width, 500);
      expect(image.height, 500);
      expect(image.fileSize, 50000);
      expect(image.isSquare, isTrue);
      expect(image.parsedDominantColor, const Color(0xFF1E3A8A));
    });

    test('CasObject.fromJson safely parses nulls, booleans, and formats', () {
      // Empty map
      final c1 = CasObject.fromJson({});
      expect(c1.fileHash, '');
      expect(c1.hash, '');
      expect(c1.fileSize, 0);
      expect(c1.sizeBytes, 0);
      expect(c1.mimeType, '');
      expect(c1.assetType, 'audio');
      expect(c1.verified, isTrue);

      // Explicit null verified
      final c2 = CasObject.fromJson({
        'file_hash':
            'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
        'file_size': 1048576,
        'mime_type': 'audio/flac',
        'verified': null,
      });
      expect(c2.verified, isTrue);
      expect(c2.formattedSize, '1.0 MB');
      expect(c2.shortHash, 'e3b0c442...52b855');

      // False string and int boolean
      final c3 = CasObject.fromJson({
        'hash': '1234567890abcdef1234567890abcdef',
        'size_bytes': 512,
        'verified': 'false',
      });
      expect(c3.verified, isFalse);
      expect(c3.formattedSize, '512 B');

      final c4 = CasObject.fromJson({'hash': 'abcdef', 'verified': 0});
      expect(c4.verified, isFalse);

      final c5 = CasObject.fromJson({'hash': 'abcdef', 'verified': 1});
      expect(c5.verified, isTrue);
    });

    test(
      'TrackProbeMetadata.fromJson and ProbedLyricsSummary.fromJson handle stringified and malformed numbers safely',
      () {
        final empty = TrackProbeMetadata.fromJson({});
        expect(empty.sourcePath, '');
        expect(empty.fileSize, 0);
        expect(empty.duration, 0.0);
        expect(empty.sampleRate, 0);
        expect(empty.channels, 0);
        expect(empty.bitDepth, 0);
        expect(empty.albumArtist, isNull);
        expect(empty.hasEmbeddedAlbumArtist, isFalse);
        expect(empty.recordingYear, isNull);
        expect(empty.embeddedLyrics, isEmpty);

        final coerced = TrackProbeMetadata.fromJson({
          'source_path': '/music/coerced.flac',
          'file_size': '1048576',
          'duration': '245.5',
          'sample_rate': '96000',
          'channels': '2',
          'bit_depth': '24',
          'album_artist': 'Various Artists',
          'recording_year': '2024',
          'recording_month': '6',
          'recording_day': '15',
          'parsed_track_position': '3',
          'has_cover_art': true,
          'cover_width': '800',
          'cover_height': '600',
          'embedded_lyrics': [
            {
              'language': 'jpn',
              'format': 'lrc',
              'line_count': '12',
              'preview': '[00:01.00] Line',
            },
          ],
        });
        expect(coerced.fileSize, 1048576);
        expect(coerced.duration, 245.5);
        expect(coerced.sampleRate, 96000);
        expect(coerced.channels, 2);
        expect(coerced.bitDepth, 24);
        expect(coerced.albumArtist, 'Various Artists');
        expect(coerced.hasEmbeddedAlbumArtist, isTrue);
        expect(coerced.recordingYear, 2024);
        expect(coerced.recordingMonth, 6);
        expect(coerced.recordingDay, 15);
        expect(coerced.parsedTrackPosition, 3);
        expect(coerced.coverWidth, 800);
        expect(coerced.coverHeight, 600);
        expect(coerced.embeddedLyrics.single.lineCount, 12);

        final malformed = TrackProbeMetadata.fromJson({
          'source_path': '/music/malformed.flac',
          'file_size': 'not_a_number',
          'duration': <String, dynamic>{},
          'sample_rate': <int>[],
          'channels': 'bad',
          'bit_depth': '24bit',
          'album_artist': '   ',
          'recording_year': 'yyyy',
          'cover_width': 'wide',
          'embedded_lyrics': [
            {'line_count': 'many'},
          ],
        });
        expect(malformed.fileSize, 0);
        expect(malformed.duration, 0.0);
        expect(malformed.sampleRate, 0);
        expect(malformed.channels, 0);
        expect(malformed.bitDepth, 0);
        expect(malformed.albumArtist, isNull);
        expect(malformed.hasEmbeddedAlbumArtist, isFalse);
        expect(malformed.recordingYear, isNull);
        expect(malformed.coverWidth, isNull);
        expect(malformed.embeddedLyrics.single.lineCount, 0);
      },
    );

    test('Tag.fromJson and SourceData.fromJson handle nulls and types', () {
      final tag1 = Tag.fromJson({});
      expect(tag1.id, '');
      expect(tag1.name, '');
      expect(tag1.category, 'general');
      expect(tag1.displayName, 'Untitled Tag');
      expect(tag1.displayCategory, 'general');
      expect(tag1.createdAt, isNull);

      final tag2 = Tag.fromJson({
        'id': 999,
        'name': 888,
        'category': 'genre',
        'created_at': '2026-01-01T12:00:00.000Z',
      });
      expect(tag2.id, '999');
      expect(tag2.name, '888');
      expect(tag2.category, 'genre');
      expect(tag2.createdAt, isNotNull);

      final src1 = SourceData.fromJson({});
      expect(src1.id, '');
      expect(src1.fileHash, '');
      expect(src1.sourceType, '');
      expect(src1.originalPath, '');
      expect(src1.note, '');
      expect(src1.hasNote, isFalse);

      final src2 = SourceData.fromJson({
        'id': 123,
        'file_hash': 456,
        'source_type': 'vinyl_rip',
        'note': 'EAC AccurateRip log: 100% confidence',
      });
      expect(src2.id, '123');
      expect(src2.fileHash, '456');
      expect(src2.sourceType, 'vinyl_rip');
      expect(src2.hasNote, isTrue);
    });

    test('Audio.fromJson handles nulls and numeric conversions', () {
      final audio = Audio.fromJson({
        'pcm_hash': 'hash1',
        'quality_score': '99',
        'bit_depth': 24.0,
        'sample_rate': 96000,
        'duration_ms': 250.5,
        'integrated_loudness': '-14.0',
        'true_peak': -0.1,
      });
      expect(audio.qualityScore, 99);
      expect(audio.bitDepth, 24);
      expect(audio.sampleRate, 96000);
      expect(audio.integratedLoudness, -14.0);
      expect(audio.truePeak, -0.1);
    });

    test(
      'Comprehensive boolean null-safety sweep (no Null is not a subtype of bool)',
      () {
        // Test Asset with null, boolean, num, string, and malformed verified values
        final assetNull = Asset.fromJson({'verified': null});
        expect(assetNull.verified, isTrue);

        final assetFalseBool = Asset.fromJson({'verified': false});
        expect(assetFalseBool.verified, isFalse);

        final assetTrueBool = Asset.fromJson({'verified': true});
        expect(assetTrueBool.verified, isTrue);

        final assetZeroNum = Asset.fromJson({'verified': 0});
        expect(assetZeroNum.verified, isFalse);

        final assetOneNum = Asset.fromJson({'verified': 1});
        expect(assetOneNum.verified, isTrue);

        final assetFalseStr = Asset.fromJson({'verified': 'false'});
        expect(assetFalseStr.verified, isFalse);

        final assetTrueStr = Asset.fromJson({'verified': 'true'});
        expect(assetTrueStr.verified, isTrue);

        final assetZeroStr = Asset.fromJson({'verified': '0'});
        expect(assetZeroStr.verified, isFalse);

        final assetOneStr = Asset.fromJson({'verified': '1'});
        expect(assetOneStr.verified, isTrue);

        final assetMalformedStr = Asset.fromJson({'verified': 'unrecognized'});
        expect(assetMalformedStr.verified, isTrue); // fallback to default

        // Test Track with identical matrix
        final trackNull = Track.fromJson({'verified': null});
        expect(trackNull.verified, isTrue);

        final trackFalseBool = Track.fromJson({'verified': false});
        expect(trackFalseBool.verified, isFalse);

        final trackZeroNum = Track.fromJson({'verified': 0});
        expect(trackZeroNum.verified, isFalse);

        final trackFalseStr = Track.fromJson({'verified': 'false'});
        expect(trackFalseStr.verified, isFalse);

        final trackZeroStr = Track.fromJson({'verified': '0'});
        expect(trackZeroStr.verified, isFalse);

        final trackOneStr = Track.fromJson({'verified': '1'});
        expect(trackOneStr.verified, isTrue);

        // Test CasObject with identical matrix
        final casNull = CasObject.fromJson({'verified': null});
        expect(casNull.verified, isTrue);

        final casFalse = CasObject.fromJson({'verified': false});
        expect(casFalse.verified, isFalse);

        // Verify copyWith with null parameter preserves existing boolean value
        final assetCopyNull = assetFalseBool.copyWith(verified: null);
        expect(assetCopyNull.verified, isFalse);

        final trackCopyNull = trackFalseBool.copyWith(verified: null);
        expect(trackCopyNull.verified, isFalse);

        // Verify getters returning bool do not fail on empty/null models
        final emptyArtist = Artist.fromJson({});
        expect(emptyArtist.hasExternalIds, isFalse);

        final emptyPlaylist = Playlist.fromJson({});
        expect(emptyPlaylist.isEmpty, isTrue);
        expect(emptyPlaylist.isNotEmpty, isFalse);

        final emptySource = SourceData.fromJson({});
        expect(emptySource.hasNote, isFalse);

        final emptyImage = ImageAsset.fromJson({});
        expect(emptyImage.isSquare, isFalse);
      },
    );

    test(
      'ArtistGovernance typed models handle nulls, coercion, and round-trip serialization safely',
      () {
        // TrackArtistCredit
        final emptyCredit = TrackArtistCredit.fromJson({});
        expect(emptyCredit.artistId, '');
        expect(emptyCredit.name, '');
        expect(emptyCredit.role, 'main');
        expect(emptyCredit.position, isNull);

        final credit = TrackArtistCredit.fromJson({
          'id': 42,
          'name': 'Miles Davis',
          'role': 'featured',
          'position': 2.0,
        });
        expect(credit.artistId, '42');
        expect(credit.name, 'Miles Davis');
        expect(credit.role, 'featured');
        expect(credit.position, 2);
        expect(credit.toJson(), {
          'artist_id': '42',
          'name': 'Miles Davis',
          'role': 'featured',
          'position': 2,
        });
        final inputFromCredit = credit.toInput(positionOverride: 1);
        expect(inputFromCredit.toJson(), {
          'artist_id': '42',
          'role': 'featured',
          'position': 1,
        });

        // ArtistAlias & AliasRecordInput
        final emptyAlias = ArtistAlias.fromJson({});
        expect(emptyAlias.id, '');
        expect(emptyAlias.artistId, '');
        expect(emptyAlias.aliasName, '');
        expect(emptyAlias.source, 'manual');
        expect(emptyAlias.createdAt, isNull);

        final alias = ArtistAlias.fromJson({
          'id': 1001,
          'artist_id': 'art-001',
          'artist_name': 'Miles Davis',
          'alias_name': 'Miles Dewey Davis III',
          'alias_normalized': 'miles dewey davis iii',
          'source': 'import',
          'created_at': '2026-06-01T12:00:00.000Z',
        });
        expect(alias.id, '1001');
        expect(alias.artistId, 'art-001');
        expect(alias.artistName, 'Miles Davis');
        expect(alias.aliasName, 'Miles Dewey Davis III');
        expect(alias.aliasNormalized, 'miles dewey davis iii');
        expect(alias.source, 'import');
        expect(alias.createdAt, isNotNull);

        const aliasInput = AliasRecordInput(
          aliasName: '  Miles D.  ',
          canonicalArtistName: ' Miles Davis ',
          source: 'llm_confirmed',
        );
        expect(aliasInput.toJson(), {
          'alias_name': 'Miles D.',
          'canonical_artist_name': 'Miles Davis',
          'source': 'llm_confirmed',
        });

        // ArtistNameResolution
        final unmatched = ArtistNameResolution.fromJson({});
        expect(unmatched.isUnmatched, isTrue);
        expect(unmatched.isUnique, isFalse);
        expect(unmatched.uniqueMatch, isNull);

        final resolved = ArtistNameResolution.fromJson({
          'normalized': 'miles d.',
          'matches': [
            {
              'artist_id': 'art-001',
              'name': 'Miles Davis',
              'matched_via': 'alias',
              'alias_name': 'Miles D.',
            },
          ],
        });
        expect(resolved.normalized, 'miles d.');
        expect(resolved.isUnique, isTrue);
        expect(resolved.isAmbiguous, isFalse);
        expect(resolved.uniqueMatch!.isAlias, isTrue);
        expect(resolved.uniqueMatch!.isCanonical, isFalse);
        expect(resolved.uniqueMatch!.artistId, 'art-001');

        // MergeArtistPreview, MergeArtistResult, SplitArtistResult
        final preview = MergeArtistPreview.fromJson({
          'migrated_track_count': 3.0,
          'merged_image_count': 1,
          'merged_tag_count': 2,
          'merged_text_count': 0,
          'aliases_to_add': ['Miles D.'],
          'role_conflicts': [
            {
              'track_id': 'trk-001',
              'target_role': 'main',
              'source_artist_id': 'art-dup',
              'source_role': 'featured',
              'resolved_role': 'main',
            },
          ],
        });
        expect(preview.migratedTrackCount, 3);
        expect(preview.roleConflicts.single.resolvedRole, 'main');
        expect(preview.aliasesToAdd, equals(['Miles D.']));

        final mergeRes = MergeArtistResult.fromJson({
          'target_artist_id': 'art-001',
          'merged_source_artist_ids': ['art-dup'],
          'migrated_track_count': 3,
          'aliases_added': ['Miles D.'],
        });
        expect(mergeRes.targetArtistId, 'art-001');
        expect(mergeRes.mergedSourceArtistIds, equals(['art-dup']));
        expect(mergeRes.aliasesAdded, equals(['Miles D.']));

        final splitRes = SplitArtistResult.fromJson({
          'source_artist_id': 'art-joint',
          'source_deleted': true,
          'affected_track_count': 4,
          'target_artist_ids': ['art-001', 'art-002'],
          'aliases_added': ['Miles & Pink'],
        });
        expect(splitRes.sourceArtistId, 'art-joint');
        expect(splitRes.sourceDeleted, isTrue);
        expect(splitRes.affectedTrackCount, 4);
        expect(splitRes.targetArtistIds, equals(['art-001', 'art-002']));
        expect(splitRes.aliasesAdded, equals(['Miles & Pink']));
      },
    );

    test(
      'Artist governance models defensively parse stringified ints and filter null list entries',
      () {
        final creditFromIntStr = TrackArtistCredit.fromJson({
          'artist_id': 'art-1',
          'name': 'Artist One',
          'role': 'featured',
          'position': '3',
        });
        expect(creditFromIntStr.position, 3);

        final creditFromDoubleStr = TrackArtistCredit.fromJson({
          'artist_id': 'art-2',
          'name': 'Artist Two',
          'position': '2.0',
        });
        expect(creditFromDoubleStr.position, 2);

        final creditBadPos = TrackArtistCredit.fromJson({
          'artist_id': 'art-3',
          'name': 'Artist Three',
          'position': 'not-a-number',
        });
        expect(creditBadPos.position, isNull);

        final preview = MergeArtistPreview.fromJson({
          'migrated_track_count': '3',
          'merged_image_count': '2.0',
          'merged_tag_count': '1',
          'merged_text_count': 'bad',
          'aliases_to_add': [null, 'Valid Alias', '   ', null],
        });
        expect(preview.migratedTrackCount, 3);
        expect(preview.mergedImageCount, 2);
        expect(preview.mergedTagCount, 1);
        expect(preview.mergedTextCount, 0);
        expect(preview.aliasesToAdd, equals(['Valid Alias']));

        final previewNullOnly = MergeArtistPreview.fromJson({
          'aliases_to_add': [null],
        });
        expect(previewNullOnly.aliasesToAdd, isEmpty);

        final mergeRes = MergeArtistResult.fromJson({
          'target_artist_id': 'art-001',
          'merged_source_artist_ids': [null, 'art-src-1', null],
          'migrated_track_count': '4',
          'merged_image_count': '2.0',
          'merged_tag_count': '5',
          'merged_text_count': '1.0',
          'aliases_added': [null, 'Alias A'],
        });
        expect(mergeRes.mergedSourceArtistIds, equals(['art-src-1']));
        expect(mergeRes.migratedTrackCount, 4);
        expect(mergeRes.mergedImageCount, 2);
        expect(mergeRes.mergedTagCount, 5);
        expect(mergeRes.mergedTextCount, 1);
        expect(mergeRes.aliasesAdded, equals(['Alias A']));

        final mergeResNullOnly = MergeArtistResult.fromJson({
          'target_artist_id': 'art-001',
          'merged_source_artist_ids': [null],
          'aliases_added': [null],
        });
        expect(mergeResNullOnly.mergedSourceArtistIds, isEmpty);
        expect(mergeResNullOnly.aliasesAdded, isEmpty);

        final splitRes = SplitArtistResult.fromJson({
          'source_artist_id': 'art-joint',
          'source_deleted': true,
          'affected_track_count': '2.0',
          'target_artist_ids': [null, 'art-a', null, 'art-b'],
          'aliases_added': [null, 'Joint Alias', null],
        });
        expect(splitRes.affectedTrackCount, 2);
        expect(splitRes.targetArtistIds, equals(['art-a', 'art-b']));
        expect(splitRes.aliasesAdded, equals(['Joint Alias']));

        final splitResNullOnly = SplitArtistResult.fromJson({
          'source_artist_id': 'art-joint',
          'affected_track_count': '3',
          'target_artist_ids': [null],
          'aliases_added': [null],
        });
        expect(splitResNullOnly.affectedTrackCount, 3);
        expect(splitResNullOnly.targetArtistIds, isEmpty);
        expect(splitResNullOnly.aliasesAdded, isEmpty);
      },
    );

    test(
      'Artist governance parsers reject fractional/overflow floats, non-string list entries, and edge inputs',
      () {
        // Fractional and out-of-range numeric values must not silently truncate/saturate.
        final fractionalDouble = TrackArtistCredit.fromJson({
          'artist_id': 'art-1',
          'name': 'Artist',
          'position': 2.7,
        });
        expect(fractionalDouble.position, isNull);

        final fractionalStr = TrackArtistCredit.fromJson({
          'artist_id': 'art-1',
          'name': 'Artist',
          'position': '2.7',
        });
        expect(fractionalStr.position, isNull);

        final hugeFloat = TrackArtistCredit.fromJson({
          'artist_id': 'art-1',
          'name': 'Artist',
          'position': '1e20',
        });
        expect(hugeFloat.position, isNull);

        final nanPos = TrackArtistCredit.fromJson({
          'artist_id': 'art-1',
          'name': 'Artist',
          'position': double.nan,
        });
        expect(nanPos.position, isNull);

        // Non-string list entries must be skipped instead of stringified.
        final dirtyLists = MergeArtistPreview.fromJson({
          'aliases_to_add': [
            null,
            {'bad': 1},
            ['nested'],
            true,
            123,
            '  Clean Alias  ',
          ],
        });
        expect(dirtyLists.aliasesToAdd, equals(['Clean Alias']));

        // TrackArtistCredit.fromJson blank artist_id fallback & blank role fallback.
        final fallbackCredit = TrackArtistCredit.fromJson({
          'artist_id': '   ',
          'id': 'art-fallback',
          'name': 'Fallback Artist',
          'role': '   ',
        });
        expect(fallbackCredit.artistId, 'art-fallback');
        expect(fallbackCredit.role, 'main');

        // TrackArtistCredit.toInput() with blank artistId + blank name omits invalid empty name.
        const blankCredit = TrackArtistCredit(
          artistId: '   ',
          name: '   ',
          role: 'main',
          position: 4,
        );
        expect(blankCredit.toInput().toJson(), {'role': 'main', 'position': 4});
        expect(blankCredit.toInput(clearPosition: true).toJson(), {
          'role': 'main',
        });

        // TrackArtistCredit.toInput() blank artistId + non-blank name fallback, copyWith, toJson, ==/hashCode.
        const nameFallbackCredit = TrackArtistCredit(
          artistId: '   ',
          name: '  Guest Soloist  ',
          role: 'featured',
        );
        expect(nameFallbackCredit.toInput().toJson(), {
          'name': 'Guest Soloist',
          'role': 'featured',
        });
        expect(nameFallbackCredit.toJson(), {
          'artist_id': '   ',
          'name': '  Guest Soloist  ',
          'role': 'featured',
        });
        final withPos = nameFallbackCredit.copyWith(position: 2);
        expect(withPos.position, 2);
        expect(
          withPos.copyWith(clearPosition: true),
          equals(nameFallbackCredit),
        );
        expect(
          withPos.copyWith(clearPosition: true).hashCode,
          equals(nameFallbackCredit.hashCode),
        );

        // ArtistRoleConstants edge cases & C++ parity.
        expect(ArtistRoleConstants.orderedRoles.length, 7);
        expect(
          ArtistRoleConstants.allowedAliasSources,
          containsAll(['manual', 'merge', 'llm_confirmed', 'import']),
        );
        for (var i = 0; i < ArtistRoleConstants.orderedRoles.length; i++) {
          final role = ArtistRoleConstants.orderedRoles[i];
          expect(ArtistRoleConstants.isValidRole(role), isTrue);
          expect(ArtistRoleConstants.weightOf(role), i);
        }
        expect(ArtistRoleConstants.isValidRole('unknown_role'), isFalse);
        expect(ArtistRoleConstants.weightOf('unknown_role'), 7);
        expect(ArtistRoleConstants.labelOf(''), 'Main');
        expect(ArtistRoleConstants.labelOf('   '), 'Main');
        expect(ArtistRoleConstants.labelOf(' producer '), 'Producer');
        expect(ArtistRoleConstants.labelOf('🎵mix'), '🎵mix');

        // Governance models toJson(), ==, hashCode, and unmodifiable lists.
        final aliasA = ArtistAlias.fromJson({
          'id': 'al-1',
          'artist_id': 'art-1',
          'artist_name': 'Artist',
          'alias_name': 'Alias',
          'alias_normalized': 'alias',
          'source': 'manual',
          'created_at': '2026-06-01T12:00:00.000Z',
        });
        final aliasB = ArtistAlias.fromJson(aliasA.toJson());
        expect(aliasB, equals(aliasA));
        expect(aliasB.hashCode, equals(aliasA.hashCode));
        expect(aliasB.createdAt, DateTime.utc(2026, 6, 1, 12, 0, 0));

        // Blank source / matched_via fallback and local DateTime UTC normalization.
        final localTimestamp = DateTime(2026, 6, 1, 12, 0, 0);
        final blankSourceAlias = ArtistAlias.fromJson({
          'id': 'al-2',
          'artist_id': 'art-1',
          'alias_name': 'Alias',
          'source': '   ',
          'created_at': localTimestamp,
        });
        expect(blankSourceAlias.source, 'manual');
        expect(blankSourceAlias.createdAt, isNotNull);
        expect(blankSourceAlias.createdAt!.isUtc, isTrue);
        expect(blankSourceAlias.createdAt, localTimestamp.toUtc());

        final emptySourceAlias = ArtistAlias.fromJson({
          'id': 'al-3',
          'artist_id': 'art-1',
          'alias_name': 'Alias',
          'source': '',
        });
        expect(emptySourceAlias.source, 'manual');

        final blankMatchedVia = ArtistNameMatch.fromJson({
          'artist_id': 'art-1',
          'name': 'Artist',
          'matched_via': '   ',
        });
        expect(blankMatchedVia.matchedVia, 'canonical');
        expect(blankMatchedVia.isCanonical, isTrue);

        final emptyMatchedVia = ArtistNameMatch.fromJson({
          'artist_id': 'art-1',
          'name': 'Artist',
          'matched_via': '',
        });
        expect(emptyMatchedVia.matchedVia, 'canonical');
        expect(emptyMatchedVia.isCanonical, isTrue);

        final resolution = ArtistNameResolution.fromJson({
          'normalized': 'artist',
          'matches': [
            'ignored-non-map',
            {
              'artist_id': 'art-1',
              'name': 'Artist',
              'matched_via': 'alias',
              'alias_name': 'Alias',
            },
          ],
        });
        expect(resolution.matches, hasLength(1));
        expect(
          () => resolution.matches.add(resolution.matches.first),
          throwsUnsupportedError,
        );
        final resolutionCopy = ArtistNameResolution.fromJson(
          resolution.toJson(),
        );
        expect(resolutionCopy, equals(resolution));
        expect(resolutionCopy.hashCode, equals(resolution.hashCode));

        final preview = MergeArtistPreview.fromJson({
          'migrated_track_count': 2,
          'role_conflicts': [
            'ignored-non-map',
            {
              'track_id': 't-1',
              'track_title': 'Song',
              'target_role': 'main',
              'source_role': 'featured',
              'resolved_role': 'main',
            },
          ],
          'merged_image_count': 1,
          'merged_tag_count': 0,
          'merged_text_count': 0,
          'aliases_to_add': ['Alias A'],
        });
        expect(preview.roleConflicts, hasLength(1));
        expect(() => preview.aliasesToAdd.add('x'), throwsUnsupportedError);
        final previewCopy = MergeArtistPreview.fromJson(preview.toJson());
        expect(previewCopy, equals(preview));
        expect(previewCopy.hashCode, equals(preview.hashCode));

        final mergeRes = MergeArtistResult.fromJson({
          'target_artist_id': 'art-1',
          'merged_source_artist_ids': ['art-2'],
          'migrated_track_count': 3,
          'merged_image_count': 1,
          'merged_tag_count': 2,
          'merged_text_count': 0,
          'aliases_added': ['Old Name'],
        });
        final mergeResCopy = MergeArtistResult.fromJson(mergeRes.toJson());
        expect(mergeResCopy, equals(mergeRes));
        expect(mergeResCopy.hashCode, equals(mergeRes.hashCode));

        final splitRes = SplitArtistResult.fromJson({
          'source_artist_id': 'art-1',
          'source_deleted': true,
          'affected_track_count': 4,
          'target_artist_ids': ['art-2', 'art-3'],
          'aliases_added': ['Combined'],
        });
        final splitResCopy = SplitArtistResult.fromJson(splitRes.toJson());
        expect(splitResCopy, equals(splitRes));
        expect(splitResCopy.hashCode, equals(splitRes.hashCode));
      },
    );

    test(
      'Track.copyWith(clearArtistName), ImportEmbeddedFlags, and TrackProbeMetadata handle Phase 2 fields safely',
      () {
        // Track.copyWith(clearArtistName: true)
        final track = Track(
          id: 'trk-1',
          title: 'So What',
          pcmHash: 'hash-1',
          artistName: 'Miles Davis',
        );
        expect(track.copyWith(clearArtistName: true).artistName, isNull);
        expect(
          track
              .copyWith(artistName: 'Ignored', clearArtistName: true)
              .artistName,
          isNull,
        );
        expect(
          track.copyWith(artistName: 'Bill Evans').artistName,
          'Bill Evans',
        );

        // ImportEmbeddedFlags defaults, copyWith, clear*Override precedence, and equality
        const defaults = ImportEmbeddedFlags();
        expect(defaults.importEmbeddedTrackNumber, isTrue);
        expect(defaults.titleOverride, isNull);

        const overridden = ImportEmbeddedFlags(
          importEmbeddedTrackNumber: false,
          titleOverride: 'Title',
          albumOverride: 'Album',
          workOverride: 'Work',
          trackNumberOverride: 5,
          artistsOverride: [TrackArtistInput(name: 'Ado', role: 'main')],
          aliasesToRecord: [AliasRecordInput(aliasName: 'Ado-san')],
        );
        final copiedSame = defaults.copyWith(
          importEmbeddedTrackNumber: false,
          titleOverride: 'Title',
          albumOverride: 'Album',
          workOverride: 'Work',
          trackNumberOverride: 5,
          artistsOverride: const [TrackArtistInput(name: 'Ado', role: 'main')],
          aliasesToRecord: const [AliasRecordInput(aliasName: 'Ado-san')],
        );
        expect(copiedSame, equals(overridden));
        expect(copiedSame.hashCode, equals(overridden.hashCode));

        final cleared = overridden.copyWith(
          titleOverride: 'Should Be Cleared',
          albumOverride: 'Should Be Cleared',
          workOverride: 'Should Be Cleared',
          trackNumberOverride: 99,
          artistsOverride: const [TrackArtistInput(name: 'Ignored')],
          aliasesToRecord: const [AliasRecordInput(aliasName: 'Ignored')],
          clearTitleOverride: true,
          clearAlbumOverride: true,
          clearWorkOverride: true,
          clearTrackNumberOverride: true,
          clearArtistsOverride: true,
          clearAliasesToRecord: true,
        );
        expect(cleared.titleOverride, isNull);
        expect(cleared.albumOverride, isNull);
        expect(cleared.workOverride, isNull);
        expect(cleared.trackNumberOverride, isNull);
        expect(cleared.artistsOverride, isNull);
        expect(cleared.aliasesToRecord, isNull);
        expect(
          const ImportEmbeddedFlags(artistsOverride: []),
          isNot(equals(const ImportEmbeddedFlags())),
        );
        expect(
          const ImportEmbeddedFlags(aliasesToRecord: []),
          isNot(equals(const ImportEmbeddedFlags())),
        );

        // TrackProbeMetadata new Phase 2 fields, defensive parsing, and unmodifiable lists
        final probed = TrackProbeMetadata.fromJson({
          'source_path': '/music/demo.flac',
          'raw_artists': [
            null,
            {'bad': 1},
            '  YOASOBI  ',
            '   ',
            'Ayase',
          ],
          'composer': 'Ayase',
          'raw_artist': 'YOASOBI / Ayase',
          'raw_title': 'Idol (Raw)',
          'raw_album': 'THE BOOK 3 (Raw)',
          'file_size': double.nan,
          'sample_rate': double.infinity,
          'parsed_track_position': 2.7,
          'embedded_lyrics': [
            {
              'language': 'jpn',
              'format': 'lrc',
              'line_count': double.infinity,
              'preview': 'hi',
            },
          ],
        });
        expect(probed.rawArtists, equals(['YOASOBI', 'Ayase']));
        expect(probed.composer, 'Ayase');
        expect(probed.rawArtist, 'YOASOBI / Ayase');
        expect(probed.rawTitle, 'Idol (Raw)');
        expect(probed.rawAlbum, 'THE BOOK 3 (Raw)');
        expect(probed.fileSize, 0);
        expect(probed.sampleRate, 0);
        expect(probed.parsedTrackPosition, isNull);
        expect(probed.embeddedLyrics.single.lineCount, 0);
        expect(probed.hasEmbeddedArtist, isTrue);
        expect(() => probed.rawArtists.add('mut'), throwsUnsupportedError);
        expect(
          () => probed.embeddedLyrics.add(const ProbedLyricsSummary()),
          throwsUnsupportedError,
        );

        final blankRawOnly = TrackProbeMetadata(
          sourcePath: '/music/blank.flac',
          fileName: 'blank.flac',
          fallbackTitle: 'blank',
          artist: '   ',
          rawArtists: const ['   '],
        );
        expect(blankRawOnly.hasEmbeddedArtist, isFalse);
      },
    );
  });

  group('BaseRepository Response Unpacking & Null Safety', () {
    late StubLyraBridge bridge;

    setUp(() async {
      bridge = _createTypeSafetyStubBridge();
      await bridge.initialize();
      LyraBridge.setInstance(bridge);
    });

    tearDown(() async {
      await LyraBridge.resetInstanceAsync();
      await bridge.dispose();
    });

    test('unpackMap returns empty map when data is null', () async {
      bridge.onCommand(
        'TestNullData',
        (params) async => {'code': 200, 'status': 'success', 'data': null},
      );

      final repo = PlaylistRepository(bridge);
      final res = await bridge.executeCommand('TestNullData');
      final data = repo.unpackMap(res);
      expect(data, isEmpty);
    });

    test('unpackList returns empty list when data is null', () async {
      bridge.onCommand(
        'TestNullList',
        (params) async => {'code': 200, 'status': 'success', 'data': null},
      );

      final repo = PlaylistRepository(bridge);
      final res = await bridge.executeCommand('TestNullList');
      final items = repo.unpackList(res);
      expect(items, isEmpty);
    });

    test(
      'All repositories execute list and get operations without TypeErrors',
      () async {
        final playlistRepo = PlaylistRepository(bridge);
        final trackRepo = TrackRepository(bridge);
        final albumRepo = AlbumRepository(bridge);
        final artistRepo = ArtistRepository(bridge);
        final assetRepo = AssetRepository(bridge);
        final audioRepo = AudioRepository(bridge);
        final tagRepo = TagRepository(bridge);
        final workRepo = WorkRepository(bridge);
        final sourceDataRepo = SourceDataRepository(bridge);

        // Verify list calls
        final playlists = await playlistRepo.listPlaylists();
        expect(playlists, isNotEmpty);

        final tracks = await trackRepo.listTracks();
        expect(tracks, isNotEmpty);

        final albums = await albumRepo.listAlbums();
        expect(albums, isNotEmpty);

        final artists = await artistRepo.listArtists();
        expect(artists, isNotEmpty);

        final assets = await assetRepo.listAssets();
        expect(assets, isNotEmpty);

        final audioList = await audioRepo.listAudio();
        expect(audioList, isNotEmpty);

        final tags = await tagRepo.listTags();
        expect(tags, isNotEmpty);

        final works = await workRepo.listWorks();
        expect(works, isNotEmpty);

        // Verify individual gets
        final pl = await playlistRepo.getPlaylist('pl-001');
        expect(pl.id, 'pl-001');

        final trk = await trackRepo.getTrack('trk-001');
        expect(trk.id, 'trk-001');

        final alb = await albumRepo.getAlbum('alb-001');
        expect(alb.id, 'alb-001');

        final art = await artistRepo.getArtist('art-001');
        expect(art.id, 'art-001');

        final cover = await albumRepo.getAlbumCover('alb-001');
        expect(cover, isNotNull);

        final srcData = await sourceDataRepo.getSourceDataByAssetHash(
          assets.first.fileHash,
        );
        expect(srcData, isNotNull);
      },
    );
  });

  group('Full UI Workflow & Navigation Stress Test', () {
    testWidgets(
      'Clicking through all tabs, tracks, playlists, create playlist has zero TypeErrors',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final stubBridge = _createTypeSafetyStubBridge();
        addTearDown(stubBridge.dispose);
        final service = CoreMusicService(bridge: stubBridge);
        addTearDown(service.dispose);
        await tester.pumpWidget(buildTestApp(musicService: service));
        await tester.pumpAndSettle();

        // 1. Initial State: Tracks tab is active
        expect(find.text('Tracks Library'), findsOneWidget);
        expect(find.text('Hotel California (Live on MTV 1994)'), findsWidgets);

        // 2. Click on Works tab
        await tester.tap(find.text('Works'));
        await tester.pumpAndSettle();
        expect(find.text('Musical Works'), findsOneWidget);
        expect(
          find.text('Symphony No. 9 in D minor, Op. 125 "Choral"'),
          findsOneWidget,
        );

        // 3. Click a work row to open independent WorkDetailView
        await tester.tap(find.text('Hotel California').first);
        await tester.pumpAndSettle();
        expect(find.byType(WorkDetailView), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(WorkDetailView),
            matching: find.text('Hotel California'),
          ),
          findsWidgets,
        );

        // 4. Navigate back to WorksView
        await tester.tap(find.byIcon(LucideIcons.arrowLeft).first);
        await tester.pumpAndSettle();
        expect(find.text('Musical Works'), findsOneWidget);

        // 5. Click on Albums tab
        await tester.tap(find.text('Albums').first);
        await tester.pumpAndSettle();
        expect(find.text('Albums'), findsWidgets);
        expect(find.text('Kind of Blue'), findsOneWidget);

        // 6. Click an album to open independent AlbumDetailView
        await tester.tap(find.text('Kind of Blue').first);
        await tester.pumpAndSettle();
        expect(find.byType(AlbumDetailView), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(AlbumDetailView),
            matching: find.text('Kind of Blue'),
          ),
          findsWidgets,
        );

        // 7. Click on Artists tab
        await tester.tap(find.text('Artists').first);
        await tester.pumpAndSettle();
        expect(find.text('Artists'), findsWidgets);
        expect(find.text('Miles Davis'), findsWidgets);

        // 8. Click an artist to open independent ArtistDetailView
        await tester.tap(find.text('Miles Davis').first);
        await tester.pumpAndSettle();
        expect(find.byType(ArtistDetailView), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(ArtistDetailView),
            matching: find.text('Miles Davis'),
          ),
          findsWidgets,
        );

        // 9. Click on Playlists tab header in sidebar
        await tester.tap(find.text('Playlists').first);
        await tester.pumpAndSettle();
        expect(find.text('Playlists'), findsWidgets);
        expect(find.text('Audiophile Reference Master'), findsWidgets);

        // 10. Click a playlist card
        await tester.tap(find.text('Late Night Jazz').first);
        await tester.pumpAndSettle();

        // Navigate back to Playlists grid
        await tester.tap(
          find.byKey(const Key('playlist_detail_back_button')).first,
        );
        await tester.pumpAndSettle();

        // 11. Create a new playlist via New Playlist button
        final newPlaylistBtn = find.text('New Playlist');
        expect(newPlaylistBtn, findsOneWidget);
        await tester.tap(newPlaylistBtn);
        await tester.pumpAndSettle();

        // Verify new playlist was added
        expect(find.text('New Playlist 4'), findsWidgets);

        // 11b. Click on Tags tab
        await tester.tap(find.text('Tags').first);
        await tester.pumpAndSettle();
        expect(find.text('Tags'), findsWidgets);
        expect(find.text('Audiophile'), findsWidgets);

        // 12. Click on CAS Storage tab
        final sidebarScrollable = find.descendant(
          of: find.byType(LyraSidebar),
          matching: find.byType(Scrollable),
        );
        await tester.scrollUntilVisible(
          find.text('CAS Storage').first,
          50.0,
          scrollable: sidebarScrollable,
        );
        await tester.tap(find.text('CAS Storage').first);
        await tester.pumpAndSettle();
        expect(find.byType(CasView), findsOneWidget);
        expect(find.text('CAS Storage'), findsWidgets);

        // Expand and navigate to Engine Settings sub-tab
        await tester.scrollUntilVisible(
          find.byKey(const Key('cas_header_chevron')),
          50.0,
          scrollable: sidebarScrollable,
        );
        await tester.tap(find.byKey(const Key('cas_header_chevron')));
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('Engine Settings'),
          50.0,
          scrollable: sidebarScrollable,
        );
        await tester.tap(find.text('Engine Settings'));
        await tester.pumpAndSettle();

        // Navigate to Storage & Maintenance section
        await tester.tap(find.text('Storage & Maintenance'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Verify Integrity'));
        await tester.pumpAndSettle();

        // 13. Click on Settings tab
        await tester.scrollUntilVisible(
          find.text('Settings').first,
          50.0,
          scrollable: sidebarScrollable,
        );
        await tester.tap(find.text('Settings').first);
        await tester.pumpAndSettle();
        expect(find.text('Settings'), findsWidgets);
        expect(find.text('Appearance'), findsWidgets);

        // Toggle Theme
        await tester.tap(find.text('Zinc Light'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Zinc Dark'));
        await tester.pumpAndSettle();

        // 14. Open Import Audio Workspace
        await tester.tap(find.text('Import Audio'));
        await tester.pumpAndSettle();
        expect(find.byType(ImportWorkspace), findsOneWidget);

        // 15. Player controls: Play, Pause, Next, Prev
        await tester.drag(sidebarScrollable, const Offset(0, 500));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Tracks'));
        await tester.pumpAndSettle();

        // Play track
        await tester.tap(
          find.text('Hotel California (Live on MTV 1994)').first,
        );
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();

        // Next track
        final skipForwardIcon = find.byIcon(LucideIcons.skipForward);
        expect(skipForwardIcon, findsOneWidget);
        await tester.tap(skipForwardIcon);
        await tester.pumpAndSettle();

        // Previous track
        final skipBackIcon = find.byIcon(LucideIcons.skipBack);
        expect(skipBackIcon, findsOneWidget);
        await tester.tap(skipBackIcon);
        await tester.pumpAndSettle();
      },
    );

    testWidgets('Empty catalog handles all views with zero TypeErrors', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final emptyService = EmptyMusicService();
      await tester.pumpWidget(buildTestApp(musicService: emptyService));
      await tester.pumpAndSettle();

      // Tracks empty state
      expect(find.text('No tracks found'), findsOneWidget);
      expect(find.text('No track selected'), findsOneWidget);

      // Works empty state
      await tester.tap(find.text('Works'));
      await tester.pumpAndSettle();
      expect(find.text('No musical works found'), findsOneWidget);

      // Albums empty state
      await tester.tap(find.text('Albums').first);
      await tester.pumpAndSettle();
      expect(find.text('No albums found'), findsOneWidget);

      // Artists empty state
      await tester.tap(find.text('Artists').first);
      await tester.pumpAndSettle();
      expect(find.text('No artists found'), findsOneWidget);

      // Playlists empty state
      await tester.tap(find.text('Playlists').first);
      await tester.pumpAndSettle();
      expect(find.text('No playlists created yet'), findsOneWidget);

      // Create playlist on empty state
      await tester.tap(find.text('Create Playlist'));
      await tester.pumpAndSettle();

      // Tags empty state
      await tester.tap(find.text('Tags').first);
      await tester.pumpAndSettle();
      expect(find.text('No tags created yet'), findsOneWidget);
    });
  });
}

StubLyraBridge _createTypeSafetyStubBridge() {
  final bridge = StubLyraBridge.permissive();
  const hash1 =
      '7f83b1657ff1fc53b92dc18148a1d65dfc2d4b1fa3d677284addd200126d9069';
  const hash2 =
      'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855';

  const works = <Map<String, dynamic>>[
    {
      'id': 'wrk-001',
      'title': 'So What',
      'composer': 'Miles Davis',
      'composition_start_year': 1959,
      'composition_end_year': 1959,
      'composition_date_text': '1959',
      'iswc': 'T-070.123.456-7',
    },
    {
      'id': 'wrk-002',
      'title': 'Hotel California',
      'composer': 'Don Felder, Don Henley, Glenn Frey',
      'composition_start_year': 1976,
      'composition_end_year': 1976,
      'composition_date_text': '1976',
      'iswc': 'T-070.789.012-3',
    },
    {
      'id': 'wrk-003',
      'title': 'Symphony No. 9 in D minor, Op. 125 "Choral"',
      'composer': 'Ludwig van Beethoven',
      'composition_start_year': 1822,
      'composition_end_year': 1824,
      'composition_date_text': '1822-1824',
      'iswc': 'T-070.000.009-1',
    },
  ];
  const artists = <Map<String, dynamic>>[
    {'id': 'art-001', 'name': 'Miles Davis', 'role': 'Composer / Trumpet'},
    {'id': 'art-002', 'name': 'Eagles', 'role': 'Rock Band'},
  ];
  const albums = <Map<String, dynamic>>[
    {
      'id': 'alb-001',
      'title': 'Kind of Blue',
      'artist_name': 'Miles Davis',
      'release_year': 1959,
      'total_tracks': 5,
      'cover_color': '#1E3A8A',
      'format': 'FLAC 24/192',
    },
    {
      'id': 'alb-002',
      'title': 'Hell Freezes Over',
      'artist_name': 'Eagles',
      'release_year': 1994,
      'total_tracks': 15,
      'cover_color': '#78350F',
      'format': 'FLAC 24/96',
    },
  ];
  const tracks = <Map<String, dynamic>>[
    {
      'id': 'trk-001',
      'pcm_hash': hash1,
      'work_id': 'wrk-002',
      'album_id': 'alb-002',
      'title': 'Hotel California (Live on MTV 1994)',
      'recording_year': 1994,
      'duration': 432000,
      'track_number': 6,
      'disc_number': 1,
      'genre': 'Classic Rock',
      'artist_name': 'Eagles',
      'album_title': 'Hell Freezes Over',
      'bit_depth': 24,
      'sample_rate': 96000,
      'channels': 2,
      'format': 'FLAC',
    },
    {
      'id': 'trk-002',
      'pcm_hash': hash2,
      'work_id': 'wrk-001',
      'album_id': 'alb-001',
      'title': 'So What',
      'recording_year': 1959,
      'duration': 562000,
      'track_number': 1,
      'disc_number': 1,
      'genre': 'Modal Jazz',
      'artist_name': 'Miles Davis',
      'album_title': 'Kind of Blue',
      'bit_depth': 24,
      'sample_rate': 192000,
      'channels': 2,
      'format': 'FLAC',
    },
  ];
  final playlists = <Map<String, dynamic>>[
    {
      'id': 'pl-001',
      'title': 'Audiophile Reference Master',
      'description': 'High-resolution reference samples',
      'track_ids': ['trk-001', 'trk-002'],
    },
    {
      'id': 'pl-002',
      'title': 'Late Night Jazz',
      'description': 'Relaxed late-night rotation',
      'track_ids': ['trk-002'],
    },
    {
      'id': 'pl-003',
      'title': 'Acoustic Sessions',
      'description': 'Live unplugged tracks',
      'track_ids': ['trk-001'],
    },
  ];
  const tags = <Map<String, dynamic>>[
    {'id': 'tag-001', 'name': 'Audiophile', 'category': 'quality'},
  ];
  const assets = <Map<String, dynamic>>[
    {
      'file_hash': hash1,
      'mime_type': 'audio/flac',
      'asset_type': 'audio',
      'file_size': 156824912,
      'reference_count': 1,
      'verified': true,
    },
  ];
  const audios = <Map<String, dynamic>>[
    {
      'pcm_hash': hash1,
      'parent_hash': '',
      'quality_score': 99,
      'bit_depth': 24,
      'sample_rate': 96000,
      'channels': 2,
      'duration': 432.0,
    },
  ];
  const trackArtistIds = <String, String>{
    'trk-001': 'art-002',
    'trk-002': 'art-001',
  };
  const trackAlbumIds = <String, String>{
    'trk-001': 'alb-002',
    'trk-002': 'alb-001',
  };
  var playlistSeq = playlists.length;

  Map<String, dynamic> ok(Object? data) => {
    'code': 200,
    'status': 'success',
    'data': data,
  };

  Map<String, dynamic> page(List<Map<String, dynamic>> items) => ok({
    'items': items.map(Map<String, dynamic>.from).toList(),
    'total_count': items.length,
    'offset': 0,
    'limit': items.length,
  });

  Map<String, dynamic> findById(
    List<Map<String, dynamic>> items,
    String id,
    String label, {
    String key = 'id',
  }) {
    final hit = items.where((item) => item[key] == id).firstOrNull;
    if (hit == null) {
      throw LyraBridgeException('$label not found: $id', code: 404);
    }
    return ok(Map<String, dynamic>.from(hit));
  }

  bridge.onCommands({
    'ListWorks': (_) => page(works),
    'GetWork': (params) =>
        findById(works, params['id']?.toString() ?? '', 'Work'),
    'ListArtists': (_) => page(artists),
    'GetArtist': (params) =>
        findById(artists, params['id']?.toString() ?? '', 'Artist'),
    'GetArtistTracks': (params) {
      final id = params['artist_id']?.toString() ?? '';
      return ok(
        tracks
            .where((t) => trackArtistIds[t['id']] == id)
            .map(Map<String, dynamic>.from)
            .toList(),
      );
    },
    'GetArtistAlbums': (params) {
      final id = params['artist_id']?.toString() ?? '';
      final albumIds = tracks
          .where((t) => trackArtistIds[t['id']] == id)
          .map((t) => trackAlbumIds[t['id']])
          .toSet();
      return ok(
        albums
            .where((a) => albumIds.contains(a['id']))
            .map(Map<String, dynamic>.from)
            .toList(),
      );
    },
    'ListAlbums': (_) => page(albums),
    'GetAlbum': (params) =>
        findById(albums, params['id']?.toString() ?? '', 'Album'),
    'GetAlbumTracks': (params) {
      final id = params['album_id']?.toString() ?? '';
      return ok(
        tracks
            .where((t) => trackAlbumIds[t['id']] == id)
            .map(Map<String, dynamic>.from)
            .toList(),
      );
    },
    'ListTracks': (_) => page(tracks),
    'library.query_tracks': (params) {
      final artistId = params['artist_id']?.toString() ?? '';
      final albumId = params['album_id']?.toString() ?? '';
      final workId = params['work_id']?.toString() ?? '';
      final playlistId = params['playlist_id']?.toString() ?? '';
      final playlistTrackIds = playlistId.isEmpty
          ? null
          : (playlists
                        .where((p) => p['id'] == playlistId)
                        .firstOrNull?['track_ids']
                    as List?)
                ?.map((e) => e.toString())
                .toSet();
      final filtered = tracks.where((t) {
        if (artistId.isNotEmpty && trackArtistIds[t['id']] != artistId) {
          return false;
        }
        if (albumId.isNotEmpty && t['album_id'] != albumId) return false;
        if (workId.isNotEmpty && t['work_id'] != workId) return false;
        if (playlistTrackIds != null && !playlistTrackIds.contains(t['id'])) {
          return false;
        }
        return true;
      }).toList();
      return page(filtered);
    },
    'GetTrack': (params) =>
        findById(tracks, params['id']?.toString() ?? '', 'Track'),
    'ListPlaylists': (_) => page(playlists),
    'GetPlaylist': (params) =>
        findById(playlists, params['id']?.toString() ?? '', 'Playlist'),
    'GetPlaylistTracks': (params) {
      final id = params['playlist_id']?.toString() ?? '';
      final rawIds = playlists
          .where((p) => p['id'] == id)
          .firstOrNull?['track_ids'];
      return ok(
        rawIds is List
            ? rawIds.map((e) => e.toString()).toList()
            : const <String>[],
      );
    },
    'CreatePlaylist': (params) {
      final id = 'pl-${(++playlistSeq).toString().padLeft(3, '0')}';
      final created = <String, dynamic>{
        'id': id,
        'title': params['title']?.toString() ?? 'New Playlist $playlistSeq',
        'description': params['description'],
        'track_ids': <String>[],
        'created_at': DateTime.now().toUtc().toIso8601String(),
      };
      playlists.add(created);
      return ok(Map<String, dynamic>.from(created));
    },
    'tag.list': (_) => page(tags),
    'ListAssets': (_) => page(assets),
    'GetAsset': (params) => findById(
      assets,
      params['file_hash']?.toString() ?? '',
      'Asset',
      key: 'file_hash',
    ),
    'ListAudio': (_) => page(audios),
    'GetAudio': (params) => findById(
      audios,
      params['pcm_hash']?.toString() ?? '',
      'Audio',
      key: 'pcm_hash',
    ),
    'GetAlbumCover': (_) => ok({
      'image_hash': 'img-alb-001',
      'file_hash': 'file-alb-001',
      'width': 1000,
      'height': 1000,
      'role': 'cover',
    }),
    'GetTrackCover': (_) =>
        throw const LyraBridgeException('Cover not found', code: 404),
    'GetArtistCover': (_) =>
        throw const LyraBridgeException('Cover not found', code: 404),
    'GetPlaylistCover': (_) =>
        throw const LyraBridgeException('Cover not found', code: 404),
    'GetTagCover': (_) =>
        throw const LyraBridgeException('Cover not found', code: 404),
    'GetWorkCover': (_) =>
        throw const LyraBridgeException('Cover not found', code: 404),
    'GetResourcePath': (_) =>
        throw const LyraBridgeException('Resource not found', code: 404),
    'source_data.get_by_asset': (params) => ok({
      'id': 'src-001',
      'file_hash': params['file_hash']?.toString() ?? hash1,
      'source_type': 'cd_rip',
      'original_path': '/music/hotel.flac',
      'note': 'Verified rip',
    }),
    'audio.get_waveform': (params) => ok({
      'pcm_hash': (params['pcm_hash'] ?? params['track_id'] ?? '').toString(),
      'points': 0,
      'peaks': const <List<double>>[],
      'rms': const <double>[],
    }),
    'audio.play': (_) => ok({'state': 'PLAYING'}),
    'audio.pause': (_) => ok({'state': 'PAUSED'}),
    'audio.resume': (_) => ok({'state': 'PLAYING'}),
    'audio.stop': (_) => ok({'state': 'STOPPED'}),
    'audio.seek': (_) => ok({'state': 'PLAYING'}),
    'audio.set_volume': (_) => ok({'volume': 1.0}),
    'audio.preload_next': (_) => ok({'ok': true}),
    'audio.queue_next': (_) => ok({'ok': true}),
    'cas.stats': (_) => ok({
      'total_objects': assets.length,
      'total_bytes': 156824912,
      'audio_bytes': 156824912,
      'image_bytes': 0,
      'text_bytes': 0,
      'other_bytes': 0,
      'disk_objects': assets.length,
      'disk_bytes': 156824912,
      'has_disk_mismatch': false,
      'waveform_cache_bytes': 0,
      'database_bytes': 409600,
      'orphaned_count': 0,
      'orphaned_bytes': 0,
    }),
    'db.stats': (_) => ok({
      'database_path': '/test/lyra/lyra.db',
      'database_size_bytes': 409600,
      'wal_size_bytes': 0,
      'wal_uncommitted_pages': 0,
      'reclaimable_size_bytes': 0,
      'integrity_status': 'OK',
      'page_size_bytes': 4096,
      'page_count': 100,
      'schema_version': 3,
      'sqlite_version': 'stub',
      'journal_mode': 'WAL',
      'table_stats': const [
        {
          'table_name': 'Track',
          'role': 'Playback Track Records',
          'is_junction': false,
          'record_count': 2,
          'details': null,
        },
      ],
    }),
    'db.integrity_check': (_) => ok({
      'ok': true,
      'status': 'OK',
      'errors': const <String>[],
    }),
    'system.get_config': (_) =>
        ok(EngineConfig.defaults(storageRoot: '/test/lyra').toJson()),
  });

  return bridge;
}
