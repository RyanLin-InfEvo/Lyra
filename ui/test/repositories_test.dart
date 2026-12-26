// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ui/core/bridge/lyra_bridge.dart';
import 'package:ui/core/repositories/repositories.dart';
import 'package:ui/features/models/models.dart';

import 'helpers/native_test_bridge.dart';
import 'helpers/stub_lyra_bridge.dart';

String _hex64(String char) => List.filled(64, char).join();

File _writeMinimalWav(Directory dir, String filename) {
  final file = File('${dir.path}/$filename');
  const sampleRate = 44100;
  const channels = 1;
  const bitsPerSample = 16;
  const numSamples = 4410; // 0.1s silence
  const dataSize = numSamples * channels * (bitsPerSample ~/ 8);
  const byteRate = sampleRate * channels * (bitsPerSample ~/ 8);
  const blockAlign = channels * (bitsPerSample ~/ 8);

  final bytes = BytesBuilder();
  bytes.add('RIFF'.codeUnits);
  bytes.add(_u32le(36 + dataSize));
  bytes.add('WAVE'.codeUnits);
  bytes.add('fmt '.codeUnits);
  bytes.add(_u32le(16));
  bytes.add(_u16le(1)); // PCM
  bytes.add(_u16le(channels));
  bytes.add(_u32le(sampleRate));
  bytes.add(_u32le(byteRate));
  bytes.add(_u16le(blockAlign));
  bytes.add(_u16le(bitsPerSample));
  bytes.add('data'.codeUnits);
  bytes.add(_u32le(dataSize));
  bytes.add(Uint8List(dataSize));
  file.writeAsBytesSync(bytes.toBytes());
  return file;
}

File _writeTinyPng(Directory dir, String filename) {
  final file = File('${dir.path}/$filename');
  final ihdr = Uint8List.fromList([
    ..._u32be(1), // width
    ..._u32be(1), // height
    8, // bit depth
    2, // RGB
    0, // compression
    0, // filter
    0, // interlace
  ]);
  final idat = Uint8List.fromList(zlib.encode([0, 0x1e, 0x3a, 0x8a]));
  final bytes = BytesBuilder()
    ..add([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
    ..add(_pngChunk('IHDR', ihdr))
    ..add(_pngChunk('IDAT', idat))
    ..add(_pngChunk('IEND', Uint8List(0)));
  file.writeAsBytesSync(bytes.toBytes());
  return file;
}

Uint8List _u16le(int v) =>
    (ByteData(2)..setUint16(0, v, Endian.little)).buffer.asUint8List();
Uint8List _u32le(int v) =>
    (ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List();
Uint8List _u32be(int v) =>
    (ByteData(4)..setUint32(0, v, Endian.big)).buffer.asUint8List();

Uint8List _pngChunk(String type, Uint8List data) {
  final typeAndData = Uint8List.fromList([...type.codeUnits, ...data]);
  return Uint8List.fromList([
    ..._u32be(data.length),
    ...typeAndData,
    ..._u32be(_crc32(typeAndData)),
  ]);
}

int _crc32(List<int> bytes) {
  var crc = 0xffffffff;
  for (final b in bytes) {
    crc ^= b;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xedb88320 : (crc >> 1);
    }
  }
  return (crc ^ 0xffffffff) & 0xffffffff;
}

Future<String> _ingestAndLinkImage(
  NativeTestBridge native, {
  required String entityType,
  required String entityId,
  required String role,
  String filename = 'cover.png',
}) async {
  final png = _writeTinyPng(native.tempDir, filename);
  final ingestResp = await native.executeCommand('IngestImage', {
    'source_path': png.path,
  });
  expect(ingestResp['code'], anyOf(equals(200), equals(201)));
  final imageHash = (ingestResp['data'] as Map)['image_hash'] as String;
  final linkResp = await native.executeCommand('SetEntityImage', {
    'entity_type': entityType,
    'entity_id': entityId,
    'image_hash': imageHash,
    'role': role,
  });
  expect(linkResp['code'], anyOf(equals(200), equals(201)));
  return imageHash;
}

Future<Track> _seedAudioAndTrack(
  NativeTestBridge native, {
  required String title,
  required String pcmHash,
  int durationMs = 432000,
  String? parentHash,
}) async {
  final audioRepo = AudioRepository(native.bridge);
  final trackRepo = TrackRepository(native.bridge);
  await audioRepo.createAudio(
    Audio(
      pcmHash: pcmHash,
      parentHash: parentHash ?? '',
      bitDepth: 24,
      sampleRate: 96000,
      channels: 2,
      qualityScore: 99,
      integratedLoudness: -14.2,
      truePeak: -0.5,
    ),
  );
  return trackRepo.createTrack(
    Track(id: '', title: title, pcmHash: pcmHash, durationMs: durationMs),
  );
}

void main() {
  group(
    'Native Core Repository Round-Trips',
    () {
      late NativeTestBridge native;

      setUp(() async {
        native = await NativeTestBridge.create(installAsSingleton: true);
      });

      tearDown(() async {
        await native.dispose();
      });

      group('WorkRepository', () {
        late WorkRepository repo;

        setUp(() {
          repo = WorkRepository(native.bridge);
        });

        test('create, list, get, search by title, and update work', () async {
          final created = await repo.createWork(
            const Work(
              id: '',
              title: 'Symphony No. 9 in D minor',
              compositionStartYear: 1822,
              compositionEndYear: 1824,
            ),
          );
          expect(created.id, isNotEmpty);
          expect(created.title, 'Symphony No. 9 in D minor');
          expect(created.compositionStartYear, 1822);
          expect(created.compositionEndYear, 1824);

          await repo.createWork(
            const Work(
              id: '',
              title: 'Clair de Lune',
              compositionStartYear: 1890,
              compositionEndYear: 1905,
            ),
          );

          final works = await repo.listWorks(offset: 0, limit: 10);
          expect(works.length, equals(2));

          final fetched = await repo.getWork(created.id);
          expect(fetched.id, equals(created.id));
          expect(fetched.title, equals('Symphony No. 9 in D minor'));
          expect(fetched.compositionStartYear, equals(1822));

          final matches = await repo.getWorksByTitle(
            'Symphony No. 9 in D minor',
          );
          expect(matches, isNotEmpty);
          expect(matches.first.id, equals(created.id));

          final updated = await repo.updateWork(
            Work(
              id: created.id,
              title: 'Symphony No. 5 in C minor (Revised)',
            ),
          );
          expect(updated.id, equals(created.id));
          final reloaded = await repo.getWork(created.id);
          expect(reloaded.title, equals('Symphony No. 5 in C minor (Revised)'));
        });
      });

      group('TrackRepository', () {
        late TrackRepository repo;

        setUp(() {
          repo = TrackRepository(native.bridge);
        });

        test('create, list, get, search by title, and update track', () async {
          final pcmHash = _hex64('1');
          final created = await _seedAudioAndTrack(
            native,
            title: 'Hotel California (Live)',
            pcmHash: pcmHash,
            durationMs: 432000,
          );
          expect(created.id, isNotEmpty);
          expect(created.title, equals('Hotel California (Live)'));

          final tracks = await repo.listTracks(offset: 0, limit: 10);
          expect(tracks.length, equals(1));
          expect(tracks.first.id, equals(created.id));

          final fetched = await repo.getTrack(created.id);
          expect(fetched.id, equals(created.id));
          expect(fetched.title, contains('Hotel California'));
          expect(fetched.durationMs, equals(432000));

          final byTitle = await repo.getTracksByTitle(
            'Hotel California (Live)',
          );
          expect(byTitle, isNotEmpty);
          expect(byTitle.first.id, equals(created.id));

          await repo.updateTrack(
            Track(
              id: created.id,
              pcmHash: pcmHash,
              title: 'Hotel California (2024 Remaster)',
            ),
          );
          final reloaded = await repo.getTrack(created.id);
          expect(reloaded.id, equals(created.id));
          expect(reloaded.title, equals('Hotel California (2024 Remaster)'));
        });

        test('importTrack ingests file and returns parsed track entity', () async {
          final wavFile = _writeMinimalWav(native.tempDir, 'Track01.wav');
          final imported = await repo.importTrack(wavFile.path);
          expect(imported.id, isNotEmpty);
          expect(imported.title, equals('Track01'));
          expect(imported.pcmHash.length, equals(64));
        });
      });

      group('AlbumRepository', () {
        late AlbumRepository repo;

        setUp(() {
          repo = AlbumRepository(native.bridge);
        });

        test('create, list, get, search by title, update, and get cover', () async {
          final created = await repo.createAlbum(
            const Album(id: '', title: 'Kind of Blue', releaseYear: 1959),
          );
          expect(created.id, isNotEmpty);
          expect(created.title, equals('Kind of Blue'));
          expect(created.releaseYear, equals(1959));

          final albums = await repo.listAlbums();
          expect(albums.length, equals(1));
          expect(albums.first.title, equals('Kind of Blue'));

          final fetched = await repo.getAlbum(created.id);
          expect(fetched.id, equals(created.id));
          expect(fetched.releaseYear, equals(1959));

          final matches = await repo.getAlbumsByTitle('Kind of Blue');
          expect(matches, isNotEmpty);
          expect(matches.first.id, equals(created.id));

          await repo.updateAlbum(
            Album(id: created.id, title: 'Kind of Blue (50th Anniversary)'),
          );
          final reloaded = await repo.getAlbum(created.id);
          expect(reloaded.title, equals('Kind of Blue (50th Anniversary)'));

          final imageHash = await _ingestAndLinkImage(
            native,
            entityType: 'album',
            entityId: created.id,
            role: 'front',
          );
          final cover = await repo.getAlbumCover(created.id);
          expect(cover, isNotNull);
          expect(cover!.imageHash, equals(imageHash));
          expect(cover.width, equals(1));
          expect(cover.height, equals(1));
        });
      });

      group('ArtistRepository', () {
        late ArtistRepository repo;

        setUp(() {
          repo = ArtistRepository(native.bridge);
        });

        test('create, list, get, search by name, update, and get cover', () async {
          final created = await repo.createArtist(
            const Artist(id: '', name: 'Miles Davis'),
          );
          expect(created.id, isNotEmpty);
          expect(created.name, equals('Miles Davis'));

          final artists = await repo.listArtists();
          expect(artists.length, equals(1));
          expect(artists.first.name, equals('Miles Davis'));

          final fetched = await repo.getArtist(created.id);
          expect(fetched.id, equals(created.id));
          expect(fetched.name, equals('Miles Davis'));

          final matches = await repo.getArtistsByName('Miles Davis');
          expect(matches, isNotEmpty);
          expect(matches.first.id, equals(created.id));

          await repo.updateArtist(
            Artist(id: created.id, name: 'Miles Dewey Davis III'),
          );
          final reloaded = await repo.getArtist(created.id);
          expect(reloaded.name, equals('Miles Dewey Davis III'));

          final imageHash = await _ingestAndLinkImage(
            native,
            entityType: 'artist',
            entityId: created.id,
            role: 'artist_avatar',
            filename: 'avatar.png',
          );
          final cover = await repo.getArtistCover(created.id);
          expect(cover, isNotNull);
          expect(cover!.imageHash, equals(imageHash));
          expect(cover.role, equals('artist_avatar'));
        });
      });

      group('PlaylistRepository', () {
        late PlaylistRepository repo;

        setUp(() {
          repo = PlaylistRepository(native.bridge);
        });

        test(
          'create, list, get, search, update, track membership, and cover',
          () async {
            final t1 = await _seedAudioAndTrack(
              native,
              title: 'T1',
              pcmHash: _hex64('2'),
            );
            final t2 = await _seedAudioAndTrack(
              native,
              title: 'T2',
              pcmHash: _hex64('3'),
            );
            final t3 = await _seedAudioAndTrack(
              native,
              title: 'T3',
              pcmHash: _hex64('4'),
            );
            final t4 = await _seedAudioAndTrack(
              native,
              title: 'T4',
              pcmHash: _hex64('5'),
            );

            final created = await repo.createPlaylist(
              const Playlist(
                id: '',
                title: 'Audiophile Reference Master',
                description: 'Selected acoustic recordings',
              ),
            );
            expect(created.id, isNotEmpty);
            expect(created.title, equals('Audiophile Reference Master'));

            await repo.addPlaylistTrack(created.id, t1.id, position: 0);
            await repo.addPlaylistTrack(created.id, t2.id, position: 2);
            await repo.addPlaylistTrack(created.id, t3.id, position: 3);

            final playlists = await repo.listPlaylists();
            expect(playlists.length, equals(1));

            final fetched = await repo.getPlaylist(created.id);
            expect(fetched.id, equals(created.id));
            expect(fetched.title, equals('Audiophile Reference Master'));

            final matches = await repo.getPlaylistsByTitle(
              'Audiophile Reference Master',
            );
            expect(matches, isNotEmpty);
            expect(matches.first.id, equals(created.id));

            await repo.updatePlaylist(
              Playlist(id: created.id, title: 'Master Reference Tracks'),
            );
            expect(
              (await repo.getPlaylist(created.id)).title,
              equals('Master Reference Tracks'),
            );

            await repo.addPlaylistTrack(created.id, t4.id, position: 1);
            expect(
              await repo.getPlaylistTracks(created.id),
              equals([t1.id, t4.id, t2.id, t3.id]),
            );

            await repo.removePlaylistTrack(created.id, t4.id);
            expect(
              await repo.getPlaylistTracks(created.id),
              equals([t1.id, t2.id, t3.id]),
            );

            final imageHash = await _ingestAndLinkImage(
              native,
              entityType: 'playlist',
              entityId: created.id,
              role: 'front',
              filename: 'playlist.png',
            );
            final cover = await repo.getPlaylistCover(created.id);
            expect(cover, isNotNull);
            expect(cover!.imageHash, equals(imageHash));
          },
        );
      });

      group('AssetRepository', () {
        late AssetRepository repo;

        setUp(() {
          repo = AssetRepository(native.bridge);
        });

        test('create, list, get, update, and resolve resource paths', () async {
          final fileHash = _hex64('a');
          final newAsset = Asset(
            fileHash: fileHash,
            mimeType: 'audio/wav',
            assetType: 'audio',
            fileSize: 52000000,
            createdAt: DateTime.utc(2026, 1, 1),
          );
          final created = await repo.createAsset(newAsset);
          expect(created.fileHash, equals(fileHash));

          final assets = await repo.listAssets();
          expect(assets.any((a) => a.fileHash == fileHash), isTrue);

          final fetched = await repo.getAsset(fileHash);
          expect(fetched.fileHash, equals(fileHash));
          expect(fetched.assetType, equals('audio'));

          final updated = await repo.updateAsset(
            Asset(
              fileHash: fileHash,
              mimeType: 'audio/flac',
              assetType: 'audio',
              fileSize: 52000000,
              createdAt: DateTime.utc(2026, 1, 1),
            ),
          );
          expect(updated.fileHash, equals(fileHash));
          expect((await repo.getAsset(fileHash)).mimeType, equals('audio/flac'));

          // Ingest a real WAV file so GetResourcePath resolves physical CAS paths.
          final wavFile = _writeMinimalWav(native.tempDir, 'cas_probe.wav');
          final imported = await TrackRepository(native.bridge).importTrack(
            wavFile.path,
          );
          final trackPath = await repo.getResourcePath('track', imported.id);
          expect(trackPath, isNotEmpty);
          expect(File(trackPath).existsSync(), isTrue);

          final audioPath = await repo.getResourcePath(
            'audio',
            imported.pcmHash,
          );
          expect(audioPath, isNotEmpty);
          expect(File(audioPath).existsSync(), isTrue);

          final listed = await repo.listAssets();
          final ingestedAsset = listed.firstWhere(
            (a) => a.fileHash != fileHash,
          );
          final filePath = await repo.getResourcePath(
            'file',
            ingestedAsset.fileHash,
          );
          expect(filePath, isNotEmpty);
          expect(File(filePath).existsSync(), isTrue);
        });
      });

      group('AudioRepository', () {
        late AudioRepository repo;

        setUp(() {
          repo = AudioRepository(native.bridge);
        });

        test('create, list, get, and update audio entities', () async {
          final pcmHash = _hex64('b');
          const newAudio = Audio(
            pcmHash: '',
            bitDepth: 24,
            sampleRate: 96000,
            channels: 2,
            qualityScore: 99,
            integratedLoudness: -14.2,
            truePeak: -0.5,
          );
          final created = await repo.createAudio(
            newAudio.copyWith(pcmHash: pcmHash),
          );
          expect(created.pcmHash, equals(pcmHash));

          final audios = await repo.listAudio();
          expect(audios.length, equals(1));
          expect(audios.first.sampleRate, equals(96000));
          expect(audios.first.bitDepth, equals(24));
          expect(audios.first.channels, equals(2));
          expect(audios.first.integratedLoudness, equals(-14.2));

          final fetched = await repo.getAudio(pcmHash);
          expect(fetched.pcmHash, equals(pcmHash));
          expect(fetched.qualityScore, equals(99));
          expect(fetched.truePeak, equals(-0.5));

          await repo.updateAudio(
            Audio(
              pcmHash: pcmHash,
              bitDepth: 24,
              sampleRate: 192000,
              channels: 2,
              qualityScore: 99,
            ),
          );
          expect((await repo.getAudio(pcmHash)).sampleRate, equals(192000));
        });
      });

      group('TagRepository', () {
        late TagRepository repo;

        setUp(() {
          repo = TagRepository(native.bridge);
        });

        test('create, list with category filter, assign, and remove tags', () async {
          final track = await _seedAudioAndTrack(
            native,
            title: 'Tagged Track',
            pcmHash: _hex64('c'),
          );
          final tagQuality = await repo.createTag(
            const Tag(id: '', name: 'Audiophile', category: 'quality'),
          );
          await repo.createTag(
            const Tag(id: '', name: 'DSD Remaster', category: 'source'),
          );
          expect(tagQuality.id, isNotEmpty);
          expect(tagQuality.name, equals('Audiophile'));

          final qualityTags = await repo.listTags(category: 'quality');
          expect(qualityTags.length, equals(1));
          expect(qualityTags.first.name, equals('Audiophile'));
          expect(qualityTags.every((t) => t.category == 'quality'), isTrue);

          await repo.assignTag(
            entityId: track.id,
            tagId: tagQuality.id,
            entityType: 'track',
          );
          final entityTags = await repo.getEntityTags(
            track.id,
            entityType: 'track',
          );
          expect(entityTags.any((t) => t.id == tagQuality.id), isTrue);

          await repo.removeTag(
            entityId: track.id,
            tagId: tagQuality.id,
            entityType: 'track',
          );
          expect(
            await repo.getEntityTags(track.id, entityType: 'track'),
            isEmpty,
          );
        });
      });

      group('SourceDataRepository', () {
        late SourceDataRepository repo;

        setUp(() {
          repo = SourceDataRepository(native.bridge);
        });

        test('createSourceData and getSourceDataByAssetHash round-trip', () async {
          final fileHash = _hex64('d');
          await AssetRepository(native.bridge).createAsset(
            Asset(
              fileHash: fileHash,
              mimeType: 'audio/flac',
              assetType: 'audio',
              fileSize: 156824912,
              createdAt: DateTime.utc(2026, 1, 1),
            ),
          );
          final newSource = SourceData(
            id: '',
            fileHash: fileHash,
            sourceType: 'vinyl_rip',
            originalPath: '/rips/album.flac',
            createdAt: DateTime.utc(2026, 1, 1),
            note: 'Technics SL-1200MK7 + Nagaoka MP-500',
          );
          final created = await repo.createSourceData(newSource);
          expect(created.id, isNotEmpty);
          expect(created.fileHash, equals(fileHash));
          expect(created.sourceType, equals('vinyl_rip'));
          expect(created.note, contains('Nagaoka'));

          final fetched = await repo.getSourceDataByAssetHash(fileHash);
          expect(fetched, isNotNull);
          expect(fetched!.sourceType, equals('vinyl_rip'));
          expect(fetched.originalPath, equals('/rips/album.flac'));
          expect(fetched.note, contains('Nagaoka'));
        });
      });

      group(
        'Extended Repository Methods (Playlist, Audio, Album, Artist, Tag, Text)',
        () {
          test(
            'PlaylistRepository deletePlaylist and reorderPlaylistTracks',
            () async {
              final repo = PlaylistRepository(native.bridge);
              final t1 = await _seedAudioAndTrack(
                native,
                title: 'R1',
                pcmHash: _hex64('6'),
              );
              final t2 = await _seedAudioAndTrack(
                native,
                title: 'R2',
                pcmHash: _hex64('7'),
              );
              final t3 = await _seedAudioAndTrack(
                native,
                title: 'R3',
                pcmHash: _hex64('8'),
              );
              final pl = await repo.createPlaylist(
                const Playlist(id: '', title: 'Reorder Test'),
              );
              await repo.addPlaylistTrack(pl.id, t1.id, position: 0);
              await repo.addPlaylistTrack(pl.id, t2.id, position: 1);
              await repo.addPlaylistTrack(pl.id, t3.id, position: 2);

              final reordered = await repo.reorderPlaylistTracks(pl.id, 0, 2);
              expect(reordered, equals([t2.id, t3.id, t1.id]));

              await expectLater(repo.deletePlaylist(pl.id), completes);
              final remaining = await repo.listPlaylists();
              expect(remaining.any((p) => p.id == pl.id), isFalse);
            },
          );

          test(
            'AudioRepository getAudioVersions validates exclusivity and returns star versions',
            () async {
              final repo = AudioRepository(native.bridge);
              expect(() => repo.getAudioVersions(), throwsArgumentError);
              expect(
                () => repo.getAudioVersions(trackId: 'trk-001', pcmHash: 'abc'),
                throwsArgumentError,
              );

              final rootHash = _hex64('e');
              final childHash = _hex64('f');
              final track = await _seedAudioAndTrack(
                native,
                title: 'Multi-Version',
                pcmHash: rootHash,
              );
              await repo.createAudio(
                Audio(
                  pcmHash: childHash,
                  parentHash: rootHash,
                  bitDepth: 16,
                  sampleRate: 44100,
                  channels: 2,
                  qualityScore: 80,
                ),
              );

              final versionsByTrack = await repo.getAudioVersions(
                trackId: track.id,
              );
              expect(versionsByTrack.length, greaterThanOrEqualTo(2));

              final versionsByHash = await repo.getAudioVersions(
                pcmHash: rootHash,
              );
              expect(versionsByHash.length, equals(versionsByTrack.length));
            },
          );

          test(
            'AlbumRepository getAlbumTracks, ArtistRepository getArtistTracks/getArtistAlbums, and TrackRepository getTrackCover',
            () async {
              final albumRepo = AlbumRepository(native.bridge);
              final artistRepo = ArtistRepository(native.bridge);
              final trackRepo = TrackRepository(native.bridge);

              final track = await _seedAudioAndTrack(
                native,
                title: 'Relational Track',
                pcmHash: _hex64('9'),
              );
              final album = await albumRepo.createAlbum(
                const Album(id: '', title: 'Relational Album'),
              );
              final artist = await artistRepo.createArtist(
                const Artist(id: '', name: 'Relational Artist'),
              );
              await trackRepo.addTrackAlbum(track.id, album.id, position: 1);
              await trackRepo.setTrackArtists(track.id, [
                TrackArtistInput(artistId: artist.id, role: 'main', position: 0),
              ]);
              await _ingestAndLinkImage(
                native,
                entityType: 'track',
                entityId: track.id,
                role: 'front',
                filename: 'track_cover.png',
              );

              final albumTracks = await albumRepo.getAlbumTracks(album.id);
              expect(albumTracks.map((t) => t.id), contains(track.id));

              final artistTracks = await artistRepo.getArtistTracks(artist.id);
              expect(artistTracks.map((t) => t.id), contains(track.id));

              final artistAlbums = await artistRepo.getArtistAlbums(artist.id);
              expect(artistAlbums.map((a) => a.id), contains(album.id));

              final trackCover = await trackRepo.getTrackCover(track.id);
              expect(trackCover, isNotNull);
              expect(trackCover!.filePath, isNotEmpty);
            },
          );

          test('TagRepository deleteTag removes tag cleanly', () async {
            final repo = TagRepository(native.bridge);
            final tag = await repo.createTag(
              const Tag(id: '', name: 'Disposable', category: 'custom'),
            );
            await expectLater(repo.deleteTag(tag.id), completes);
            final tags = await repo.listTags();
            expect(tags.any((t) => t.id == tag.id), isFalse);
          });

          test(
            'TextRepository saveText, getText, getEntityTexts, and unlinkText',
            () async {
              final track = await _seedAudioAndTrack(
                native,
                title: 'Liner Notes Track',
                pcmHash: _hex64('0'),
              );
              final repo = TextRepository(native.bridge);
              final saved = await repo.saveText(
                entityId: track.id,
                role: 'liner_notes',
                content: 'Live acoustic recording.',
                format: 'txt',
                language: 'en',
              );
              expect(saved.textHash, isNotEmpty);

              final byHash = await repo.getText(textHash: saved.textHash);
              expect(byHash.content, equals('Live acoustic recording.'));

              final entityTexts = await repo.getEntityTexts(
                track.id,
                role: 'liner_notes',
              );
              expect(entityTexts.any((t) => t.textHash == saved.textHash), isTrue);

              await repo.unlinkText(
                entityId: track.id,
                textHash: saved.textHash,
              );
              final afterUnlink = await repo.getEntityTexts(
                track.id,
                role: 'liner_notes',
              );
              expect(afterUnlink.any((t) => t.textHash == saved.textHash), isFalse);
            },
          );
        },
      );
    },
    skip: !NativeTestBridge.isAvailable
        ? 'Native liblyra_core library unavailable'
        : false,
  );

  group('Repository Error Handling & Default Bridge', () {
    late StubLyraBridge bridge;

    setUp(() async {
      bridge = StubLyraBridge();
      await bridge.initialize();
      LyraBridge.setInstance(bridge);
    });

    tearDown(() async {
      await LyraBridge.resetInstanceAsync();
    });

    test('BaseRepository uses LyraBridge.instance by default', () {
      final defaultRepo = WorkRepository();
      expect(identical(defaultRepo.bridge, LyraBridge.instance), isTrue);
    });

    test(
      'BaseRepository throws LyraBridgeException on error response code',
      () async {
        bridge.onCommand(
          'GetWork',
          (params) async => {
            'code': 404,
            'status': 'error',
            'error': {'message': 'Work not found with id wrk-invalid'},
          },
        );

        final repo = WorkRepository(bridge);
        expect(
          () => repo.getWork('wrk-invalid'),
          throwsA(
            isA<LyraBridgeException>().having(
              (e) => e.code,
              'code',
              equals(404),
            ),
          ),
        );
      },
    );

    test(
      'SourceDataRepository.getSourceDataByAssetHash returns null on 404 but propagates 500 DatabaseError',
      () async {
        bridge.onCommand(
          'source_data.get_by_asset',
          (params) async => {
            'code': 404,
            'status': 'error',
            'error': {'type': 'AssetNotFound', 'message': 'Asset not found'},
          },
        );

        final repo = SourceDataRepository(bridge);
        expect(await repo.getSourceDataByAssetHash('missing-hash'), isNull);

        bridge.onCommand(
          'source_data.get_by_asset',
          (params) async => {
            'code': 500,
            'status': 'error',
            'error': {'type': 'DatabaseError', 'message': 'SQLite I/O failure'},
          },
        );

        await expectLater(
          repo.getSourceDataByAssetHash('err-hash'),
          throwsA(
            isA<LyraBridgeException>()
                .having((e) => e.code, 'code', equals(500))
                .having(
                  (e) => (e.details?['error'] as Map?)?['type'],
                  'error.type',
                  equals('DatabaseError'),
                ),
          ),
        );
      },
    );
  });
}
