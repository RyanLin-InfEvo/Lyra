// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:ui/core/bridge/lyra_bridge.dart';
import 'package:ui/core/bridge/mock_lyra_bridge.dart';
import 'package:ui/features/models/models.dart';
import 'package:ui/features/services/core_music_service.dart';
import 'package:ui/features/services/music_service.dart';

class _NativeRecordingBridge implements LyraBridge {
  final List<Map<String, dynamic>> calls = [];
  Track storedTrack;
  List<TrackArtistCredit> storedArtists;
  final bool failAddTrackAlbum;
  int trackCoverFetches = 0;
  final Map<String, int> artistCoverFetches = {};

  _NativeRecordingBridge({
    required this.storedTrack,
    required this.storedArtists,
    this.failAddTrackAlbum = false,
  });

  @override
  bool get isMockMode => false;

  @override
  bool get isInitialized => true;

  @override
  Stream<Map<String, dynamic>> get events => const Stream.empty();

  @override
  Future<void> initialize({
    String? storageRoot,
    String? dynamicLibraryPath,
    bool enableMockFallback = true,
    bool forceMock = false,
  }) async {}

  @override
  Future<void> dispose() async {}

  @override
  Future<Map<String, dynamic>> rawDispatch(
    Map<dynamic, dynamic> requestPayload,
  ) async => {'code': 200, 'data': {}};

  @override
  Future<Map<String, dynamic>> listAudioDevices() async => {
    'code': 200,
    'data': {'devices': []},
  };

  @override
  Future<Map<String, dynamic>> setAudioOutputDevice(String deviceId) async => {
    'code': 200,
    'data': {},
  };

  @override
  Future<Map<String, dynamic>> executeCommand(
    String command, [
    Map<String, dynamic>? params,
  ]) async {
    final safeParams = params ?? const <String, dynamic>{};
    calls.add({
      'command': command,
      'params': Map<String, dynamic>.from(safeParams),
    });

    switch (command) {
      case 'UpdateTrack':
        // Real Core UpdateTrack does NOT modify Track_Artist or artist_name;
        // it updates scalar track fields and returns {id}.
        storedTrack = storedTrack.copyWith(
          title: safeParams['title']?.toString() ?? storedTrack.title,
        );
        return {
          'code': 200,
          'data': {'id': storedTrack.id},
        };

      case 'GetTrack':
        // Real native Core GetTrack omits artist_name (see core_api_reference.md).
        final map = storedTrack.toMap()..remove('artist_name');
        return {'code': 200, 'data': map};

      case 'track.get_artists':
        return {
          'code': 200,
          'data': {
            'track_id': storedTrack.id,
            'artists': storedArtists.map((a) => a.toJson()).toList(),
          },
        };

      case 'track.set_artists':
        final rawList = (safeParams['artists'] as List?) ?? const [];
        final previousNamesById = {
          for (final existing in storedArtists)
            existing.artistId: existing.name,
        };
        storedArtists = [
          for (var i = 0; i < rawList.length; i++)
            () {
              final map = rawList[i] as Map;
              final artistId = map['artist_id']?.toString();
              final resolvedId = artistId ?? 'artist-generated-$i';
              final resolvedName =
                  map['name']?.toString() ??
                  (artistId != null ? previousNamesById[artistId] : null) ??
                  'Artist $resolvedId';
              return TrackArtistCredit(
                artistId: resolvedId,
                name: resolvedName,
                role: map['role']?.toString() ?? 'main',
                position: i,
              );
            }(),
        ];
        final joined = storedArtists.map((a) => a.name).join(', ');
        storedTrack = storedTrack.copyWith(
          artistName: joined.isEmpty ? null : joined,
          clearArtistName: joined.isEmpty,
        );
        return {
          'code': 200,
          'data': {
            'track_id': storedTrack.id,
            'artists': storedArtists.map((a) => a.toJson()).toList(),
          },
        };

      case 'GetAlbumsByTitle':
        return {'code': 200, 'data': []};

      case 'CreateAlbum':
        return {
          'code': 201,
          'data': {'id': 'alb-new', 'title': safeParams['title']},
        };

      case 'AddTrackAlbum':
        if (failAddTrackAlbum) {
          return {
            'code': 500,
            'status': 'error',
            'error': {
              'type': 'DatabaseError',
              'message': 'Simulated AddTrackAlbum failure',
            },
          };
        }
        return {'code': 201, 'data': {}};

      case 'GetTrackCover':
        trackCoverFetches += 1;
        return {
          'code': 200,
          'data': {
            'image_hash': 'trk-cover-$trackCoverFetches',
            'file_hash': 'trk-file-$trackCoverFetches',
            'mime_type': 'image/jpeg',
            'width': 500,
            'height': 500,
          },
        };

      case 'GetArtistCover':
        final aid = (safeParams['artist_id'] as String?) ?? '';
        artistCoverFetches[aid] = (artistCoverFetches[aid] ?? 0) + 1;
        return {
          'code': 200,
          'data': {
            'image_hash': 'art-cover-$aid-${artistCoverFetches[aid]}',
            'file_hash': 'art-file-$aid-${artistCoverFetches[aid]}',
            'mime_type': 'image/jpeg',
            'width': 500,
            'height': 500,
          },
        };

      default:
        return {'code': 200, 'data': {}};
    }
  }
}

class _FailingMockBridgeWrapper implements LyraBridge {
  final MockLyraBridge inner;
  final Set<String> failCommands;
  int trackCoverFetches = 0;

  _FailingMockBridgeWrapper(this.inner, {this.failCommands = const {}});

  @override
  bool get isMockMode => true;

  @override
  bool get isInitialized => inner.isInitialized;

  @override
  Stream<Map<String, dynamic>> get events => inner.events;

  @override
  Future<void> initialize({
    String? storageRoot,
    String? dynamicLibraryPath,
    bool enableMockFallback = true,
    bool forceMock = false,
  }) => inner.initialize(
    storageRoot: storageRoot,
    dynamicLibraryPath: dynamicLibraryPath,
    enableMockFallback: enableMockFallback,
    forceMock: forceMock,
  );

  @override
  Future<void> dispose() => inner.dispose();

  @override
  Future<Map<String, dynamic>> rawDispatch(
    Map<dynamic, dynamic> requestPayload,
  ) => inner.rawDispatch(requestPayload);

  @override
  Future<Map<String, dynamic>> listAudioDevices() => inner.listAudioDevices();

  @override
  Future<Map<String, dynamic>> setAudioOutputDevice(String deviceId) =>
      inner.setAudioOutputDevice(deviceId);

  @override
  Future<Map<String, dynamic>> executeCommand(
    String command, [
    Map<String, dynamic>? params,
  ]) async {
    if (command == 'GetTrackCover') {
      trackCoverFetches += 1;
    }
    if (failCommands.contains(command)) {
      return {
        'code': 500,
        'status': 'error',
        'error': {
          'type': 'DatabaseError',
          'message': 'Simulated $command failure in mock mode',
        },
      };
    }
    return inner.executeCommand(command, params);
  }
}

void main() {
  group('CoreMusicService native mode artist persistence fix', () {
    test(
      'updateTrack persists artistName change via track.set_artists in native mode',
      () async {
        final bridge = _NativeRecordingBridge(
          storedTrack: const Track(
            id: 'track-1',
            pcmHash: 'pcm-1',
            title: 'Bohemian Rhapsody',
            artistName: 'Queen',
          ),
          storedArtists: const [
            TrackArtistCredit(
              artistId: 'artist-queen',
              name: 'Queen',
              role: 'main',
              position: 0,
            ),
          ],
        );
        final service = CoreMusicService(bridge: bridge);

        final updated = await service.updateTrack(
          const Track(
            id: 'track-1',
            pcmHash: 'pcm-1',
            title: 'Bohemian Rhapsody (Remastered)',
            artistName: 'Freddie Mercury',
          ),
        );

        expect(updated.title, 'Bohemian Rhapsody (Remastered)');
        expect(updated.artistName, 'Freddie Mercury');

        final setArtistCalls = bridge.calls
            .where((c) => c['command'] == 'track.set_artists')
            .toList();
        expect(setArtistCalls.length, 1);
        final artistsPayload =
            setArtistCalls.single['params']['artists'] as List<dynamic>;
        expect(artistsPayload.length, 1);
        expect((artistsPayload.single as Map)['name'], 'Freddie Mercury');
        expect((artistsPayload.single as Map)['role'], 'main');
      },
    );

    test(
      'updateTrack clears Track_Artist when artistName is cleared to null in native mode',
      () async {
        final bridge = _NativeRecordingBridge(
          storedTrack: const Track(
            id: 'track-2',
            pcmHash: 'pcm-2',
            title: 'Instrumental',
            artistName: 'Old Artist',
          ),
          storedArtists: const [
            TrackArtistCredit(
              artistId: 'artist-old',
              name: 'Old Artist',
              role: 'main',
              position: 0,
            ),
          ],
        );
        final service = CoreMusicService(bridge: bridge);

        final updated = await service.updateTrack(
          const Track(
            id: 'track-2',
            pcmHash: 'pcm-2',
            title: 'Instrumental',
            artistName: null,
          ),
        );

        expect(updated.artistName, isNull);
        final setArtistCalls = bridge.calls
            .where((c) => c['command'] == 'track.set_artists')
            .toList();
        expect(setArtistCalls.length, 1);
        expect(setArtistCalls.single['params']['artists'], isEmpty);
      },
    );

    test(
      'updateTrack skips track.set_artists when artistName is unchanged',
      () async {
        final bridge = _NativeRecordingBridge(
          storedTrack: const Track(
            id: 'track-3',
            pcmHash: 'pcm-3',
            title: 'Original Title',
            artistName: 'Miles Davis',
          ),
          storedArtists: const [
            TrackArtistCredit(
              artistId: 'artist-miles',
              name: 'Miles Davis',
              role: 'main',
              position: 0,
            ),
          ],
        );
        final service = CoreMusicService(bridge: bridge);

        final updated = await service.updateTrack(
          const Track(
            id: 'track-3',
            pcmHash: 'pcm-3',
            title: 'New Title',
            artistName: 'Miles Davis',
          ),
        );

        expect(updated.title, 'New Title');
        expect(updated.artistName, 'Miles Davis');
        expect(
          bridge.calls.where((c) => c['command'] == 'track.set_artists'),
          isEmpty,
        );
      },
    );

    test(
      'getTrackArtists and setTrackArtists persist multi-artist roles directly',
      () async {
        final bridge = _NativeRecordingBridge(
          storedTrack: const Track(
            id: 'track-4',
            pcmHash: 'pcm-4',
            title: 'Collab Track',
            artistName: 'Artist A',
          ),
          storedArtists: const [
            TrackArtistCredit(
              artistId: 'a-1',
              name: 'Artist A',
              role: 'main',
              position: 0,
            ),
          ],
        );
        final service = CoreMusicService(bridge: bridge);

        final initial = await service.getTrackArtists('track-4');
        expect(initial.length, 1);
        expect(initial.single.artistId, 'a-1');

        final saved = await service.setTrackArtists('track-4', const [
          TrackArtistInput(artistId: 'a-1', role: 'main', position: 0),
          TrackArtistInput(name: 'Artist B', role: 'featured', position: 1),
        ]);
        expect(saved.length, 2);
        expect(saved[0].artistId, 'a-1');
        expect(saved[0].name, 'Artist A');
        expect(saved[0].role, 'main');
        expect(saved[1].name, 'Artist B');
        expect(saved[1].role, 'featured');
      },
    );

    test(
      'editing only title on a 2-artist track does NOT call track.set_artists and preserves hydrated artistName',
      () async {
        final bridge = _NativeRecordingBridge(
          storedTrack: const Track(
            id: 'track-5',
            pcmHash: 'pcm-5',
            title: 'Under Pressure',
            artistName: 'Queen, David Bowie',
          ),
          storedArtists: const [
            TrackArtistCredit(
              artistId: 'a-queen',
              name: 'Queen',
              role: 'main',
              position: 0,
            ),
            TrackArtistCredit(
              artistId: 'a-bowie',
              name: 'David Bowie',
              role: 'featured',
              position: 1,
            ),
          ],
        );
        final service = CoreMusicService(bridge: bridge);

        final updated = await service.updateTrack(
          const Track(
            id: 'track-5',
            pcmHash: 'pcm-5',
            title: 'Under Pressure (Remaster)',
            artistName: 'Queen, David Bowie',
          ),
        );

        expect(updated.title, 'Under Pressure (Remaster)');
        expect(updated.artistName, 'Queen, David Bowie');
        expect(
          bridge.calls.where((c) => c['command'] == 'track.set_artists'),
          isEmpty,
        );
      },
    );

    test(
      'updateTrack with syncArtistRelation: false never calls track.set_artists',
      () async {
        final bridge = _NativeRecordingBridge(
          storedTrack: const Track(
            id: 'track-6',
            pcmHash: 'pcm-6',
            title: 'Original',
            artistName: 'Queen, David Bowie',
          ),
          storedArtists: const [
            TrackArtistCredit(
              artistId: 'a-queen',
              name: 'Queen',
              role: 'main',
              position: 0,
            ),
            TrackArtistCredit(
              artistId: 'a-bowie',
              name: 'David Bowie',
              role: 'featured',
              position: 1,
            ),
          ],
        );
        final service = CoreMusicService(bridge: bridge);

        final updated = await service.updateTrack(
          const Track(
            id: 'track-6',
            pcmHash: 'pcm-6',
            title: 'Updated Title',
            artistName: 'Completely Different Artist',
          ),
          syncArtistRelation: false,
        );

        expect(updated.title, 'Updated Title');
        expect(updated.artistName, 'Queen, David Bowie');
        expect(
          bridge.calls.where((c) => c['command'] == 'track.set_artists'),
          isEmpty,
        );
      },
    );

    test(
      'updateTrack with syncArtistRelation: true does NOT flatten multi-artist track when persistedArtists.length > 1',
      () async {
        final bridge = _NativeRecordingBridge(
          storedTrack: const Track(
            id: 'track-7',
            pcmHash: 'pcm-7',
            title: 'Under Pressure',
            artistName: 'Queen, David Bowie',
          ),
          storedArtists: const [
            TrackArtistCredit(
              artistId: 'a-queen',
              name: 'Queen',
              role: 'main',
              position: 0,
            ),
            TrackArtistCredit(
              artistId: 'a-bowie',
              name: 'David Bowie',
              role: 'featured',
              position: 1,
            ),
          ],
        );
        final service = CoreMusicService(bridge: bridge);

        final updated = await service.updateTrack(
          const Track(
            id: 'track-7',
            pcmHash: 'pcm-7',
            title: 'Under Pressure (Deluxe)',
            artistName: 'Queen & David Bowie',
          ),
          syncArtistRelation: true,
        );

        expect(updated.title, 'Under Pressure (Deluxe)');
        expect(updated.artistName, 'Queen, David Bowie');
        expect(
          bridge.calls.where((c) => c['command'] == 'track.set_artists'),
          isEmpty,
        );
        expect(bridge.storedArtists.length, 2);
        expect(bridge.storedArtists[0].artistId, 'a-queen');
        expect(bridge.storedArtists[1].artistId, 'a-bowie');
      },
    );

    test(
      'native updateTrack throws PartialTrackUpdateException and invalidates cover cache when AddTrackAlbum fails after UpdateTrack and track.set_artists succeed',
      () async {
        final bridge = _NativeRecordingBridge(
          storedTrack: const Track(
            id: 'track-partial-native',
            pcmHash: 'pcm-partial-native',
            title: 'Original Title',
            artistName: 'Old Artist',
            albumTitle: 'Old Album',
          ),
          storedArtists: const [
            TrackArtistCredit(
              artistId: 'artist-old',
              name: 'Old Artist',
              role: 'main',
              position: 0,
            ),
          ],
          failAddTrackAlbum: true,
        );
        final service = CoreMusicService(bridge: bridge);

        // Prime track and old artist cover caches.
        await service.getTrackCover('track-partial-native');
        await service.getArtistCover('artist-old');
        expect(bridge.trackCoverFetches, 1);
        expect(bridge.artistCoverFetches['artist-old'], 1);

        PartialTrackUpdateException? caught;
        try {
          await service.updateTrack(
            const Track(
              id: 'track-partial-native',
              pcmHash: 'pcm-partial-native',
              title: 'Updated Title',
              artistName: 'New Artist',
              albumTitle: 'New Album',
            ),
          );
        } on PartialTrackUpdateException catch (e) {
          caught = e;
        }

        expect(caught, isNotNull);
        expect(caught, isA<PartialTrackUpdateBridgeException>());
        final bridgeErr = caught! as PartialTrackUpdateBridgeException;
        expect(bridgeErr.code, 500);
        expect(bridgeErr.message, 'Simulated AddTrackAlbum failure');
        expect((bridgeErr.details?['error'] as Map?)?['type'], 'DatabaseError');
        expect(caught.persistedTrack.title, 'Updated Title');
        expect(caught.persistedTrack.artistName, 'New Artist');
        expect(caught.persistedTrack.albumTitle, isNull);
        expect(caught.artistsSynced, isTrue);
        expect(caught.cause, isA<LyraBridgeException>());

        // Cover caches must have been invalidated despite AddTrackAlbum failure.
        await service.getTrackCover('track-partial-native');
        await service.getArtistCover('artist-old');
        expect(bridge.trackCoverFetches, 2);
        expect(bridge.artistCoverFetches['artist-old'], 2);
      },
    );

    test(
      'mock updateTrack throws PartialTrackUpdateException and invalidates cover cache when relation sync fails after UpdateTrack succeeds',
      () async {
        final inner = MockLyraBridge(playbackTickInterval: Duration.zero);
        await inner.initialize();
        addTearDown(inner.dispose);

        final bridge = _FailingMockBridgeWrapper(
          inner,
          failCommands: const {'track.set_artists'},
        );
        final service = CoreMusicService(bridge: bridge);
        final tracks = await service.getTracks();
        final original = tracks.first;

        // Prime track cover cache.
        await service.getTrackCover(original.id);
        expect(bridge.trackCoverFetches, 1);

        PartialTrackUpdateException? caught;
        try {
          await service.updateTrack(
            original.copyWith(
              title: 'Updated Mock Title',
              artistName: 'Different Mock Artist',
            ),
          );
        } on PartialTrackUpdateException catch (e) {
          caught = e;
        }

        expect(caught, isNotNull);
        expect(caught, isA<PartialTrackUpdateBridgeException>());
        final bridgeErr = caught! as PartialTrackUpdateBridgeException;
        expect(bridgeErr.code, 500);
        expect(
          bridgeErr.message,
          'Simulated track.set_artists failure in mock mode',
        );
        expect((bridgeErr.details?['error'] as Map?)?['type'], 'DatabaseError');
        expect(caught.persistedTrack.id, original.id);
        expect(caught.persistedTrack.title, 'Updated Mock Title');
        expect(caught.artistsSynced, isFalse);
        expect(caught.cause, isA<LyraBridgeException>());

        // Cover cache must still be invalidated via try/finally in mock mode.
        await service.getTrackCover(original.id);
        expect(bridge.trackCoverFetches, 2);
      },
    );

    test(
      'H7: mock updateTrack with syncAlbumRelation: false preserves album projection and does not latch _album_overridden',
      () async {
        final bridge = MockLyraBridge(playbackTickInterval: Duration.zero);
        await bridge.initialize();
        addTearDown(bridge.dispose);

        final service = CoreMusicService(bridge: bridge);
        final tracks = await service.getTracks();
        final original = tracks.firstWhere(
          (t) => (t.albumTitle ?? '').isNotEmpty,
        );
        final originalAlbumTitle = original.albumTitle;
        final originalTrackNumber = original.trackNumber;
        final originalDiscNumber = original.discNumber;

        final updated = await service.updateTrack(
          original.copyWith(
            title: 'Scalar Title Only Edit',
            albumTitle: 'Should Be Ignored Album',
            trackNumber: 99,
            discNumber: 9,
          ),
          syncAlbumRelation: false,
        );

        expect(updated.title, 'Scalar Title Only Edit');
        expect(updated.albumTitle, originalAlbumTitle);
        expect(updated.trackNumber, originalTrackNumber);
        expect(updated.discNumber, originalDiscNumber);

        final reloaded = await service.trackRepository.getTrack(original.id);
        expect(reloaded.albumTitle, originalAlbumTitle);
        expect(reloaded.trackNumber, originalTrackNumber);
        expect(reloaded.discNumber, originalDiscNumber);
      },
    );

    test(
      'H7: mock non-artist updateTrack does not latch _artist_overridden so subsequent updateArtist rename propagates',
      () async {
        final bridge = MockLyraBridge(playbackTickInterval: Duration.zero);
        await bridge.initialize();
        addTearDown(bridge.dispose);

        final service = CoreMusicService(bridge: bridge);
        final artist = await service.createArtist(name: 'H7 Original Artist');
        final tracks = await service.getTracks();
        final target = tracks.first;
        await service.setTrackArtists(target.id, [
          TrackArtistInput(artistId: artist.id, role: 'main', position: 0),
        ]);

        final hydratedBefore = await service.trackRepository.getTrack(
          target.id,
        );
        expect(hydratedBefore.artistName, 'H7 Original Artist');

        // Perform a scalar non-artist edit (title only) with syncArtistRelation: true.
        await service.updateTrack(
          hydratedBefore.copyWith(title: 'H7 Scalar Edited Title'),
        );

        // Now rename the artist; if _artist_overridden was not latched, getTrack reflects the new name.
        await service.updateArtist(artist.copyWith(name: 'H7 Renamed Artist'));

        final hydratedAfter = await service.trackRepository.getTrack(target.id);
        expect(hydratedAfter.title, 'H7 Scalar Edited Title');
        expect(hydratedAfter.artistName, 'H7 Renamed Artist');
      },
    );

    test(
      'H6: mock-mode updateTrack rethrows non-404 errors from getTrackArtists',
      () async {
        final inner = MockLyraBridge(playbackTickInterval: Duration.zero);
        await inner.initialize();
        addTearDown(inner.dispose);
        final wrapper = _FailingMockBridgeWrapper(
          inner,
          failCommands: {'track.get_artists'},
        );
        final service = CoreMusicService(bridge: wrapper);
        final target = (await service.getTracks()).first;

        await expectLater(
          () => service.updateTrack(target.copyWith(title: 'Should Fail H6')),
          throwsA(
            isA<PartialTrackUpdateBridgeException>()
                .having((e) => e.code, 'code', 500)
                .having(
                  (e) => e.message,
                  'message',
                  'Simulated track.get_artists failure in mock mode',
                )
                .having(
                  (e) => (e.details?['error'] as Map?)?['type'],
                  'error.type',
                  'DatabaseError',
                )
                .having((e) => e.artistsSynced, 'artistsSynced', isFalse),
          ),
        );
      },
    );

    test(
      'M10: mock-mode updateTrack preserves single-artist role/position and hydrates artistName',
      () async {
        final bridge = MockLyraBridge(playbackTickInterval: Duration.zero);
        await bridge.initialize();
        addTearDown(bridge.dispose);
        final service = CoreMusicService(bridge: bridge);
        final target = (await service.getTracks()).first;
        await service.setTrackArtists(target.id, [
          const TrackArtistInput(
            name: 'M10 Initial Conductor',
            role: 'conductor',
            position: 3,
          ),
        ]);
        final before = await service.trackRepository.getTrack(target.id);
        final updated = await service.updateTrack(
          before.copyWith(artistName: 'M10 Renamed Conductor'),
        );
        expect(updated.artistName, 'M10 Renamed Conductor');
        final credits = await service.trackRepository.getTrackArtists(
          target.id,
        );
        expect(credits.length, 1);
        expect(credits.first.role, 'conductor');
        expect(credits.first.position, 3);
      },
    );
  });
}
