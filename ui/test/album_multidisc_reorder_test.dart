// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/core/bridge/lyra_bridge.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/features/albums/album_detail_view.dart';
import 'package:ui/features/inspector/audio_inspector_drawer.dart';
import 'package:ui/features/models/album.dart';
import 'package:ui/features/models/artist.dart';
import 'package:ui/features/models/audio.dart';
import 'package:ui/features/models/playlist.dart';
import 'package:ui/features/models/tag.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/models/work.dart';
import 'package:ui/features/player/controllers/playback_queue_controller.dart';
import 'package:ui/features/services/core_music_service.dart';
import 'package:ui/features/shell/app_shell.dart';
import 'package:ui/features/shell/player_bar.dart';
import 'package:ui/features/tracks/tracks_view.dart';
import 'package:ui/widgets/threshold_reorderable_drag_start_listener.dart';

import 'helpers/native_test_bridge.dart';
import 'helpers/stub_lyra_bridge.dart';

String _hex64(String char) => List.filled(64, char).join();

Future<void> _seedAudio(NativeTestBridge native, String pcmHash) async {
  final resp = await native.executeCommand('CreateAudio', {
    'pcm_hash': pcmHash,
    'bit_depth': 24,
    'sample_rate': 96000,
    'channels': 2,
  });
  expect(resp['code'], anyOf(200, 201));
}

void _invokeReorder(ReorderCallback? callback, int oldIndex, int newIndex) {
  if (callback == null) {
    fail('Expected ReorderableListView.onReorder to be non-null');
  }
  callback(oldIndex, newIndex);
}

void _triggerReorder(ReorderableListView list, int oldIndex, int newIndex) {
  _invokeReorder(list.onReorder, oldIndex, newIndex);
}

Widget _wrap(Widget child) {
  final notifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
  return ShadApp(
    home: LyraDesignSystemScope(
      factory: ShadcnFactory(),
      tokens: LyraThemeTokens.dark(),
      themeModeNotifier: notifier,
      child: Material(
        child: SizedBox(width: 1100, height: 760, child: child),
      ),
    ),
  );
}

Widget _wrapShell(
  CoreMusicService musicService, {
  PlaybackQueueController? playbackController,
}) {
  final notifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
  return ShadApp(
    debugShowCheckedModeBanner: false,
    home: ShadTheme(
      data: ShadThemeData(
        brightness: Brightness.dark,
        colorScheme: const ShadZincColorScheme.dark(),
      ),
      child: LyraDesignSystemScope(
        factory: ShadcnFactory(),
        tokens: LyraThemeTokens.dark(),
        themeModeNotifier: notifier,
        child: AppShell(
          musicService: musicService,
          playbackController: playbackController,
        ),
      ),
    ),
  );
}

class _FakeMultiDiscMusicService extends CoreMusicService {
  final List<Track> catalogTracks;
  final List<Album> albums;
  final Map<String, List<Track>> albumTracks;
  bool failReorder = false;
  final List<
    ({
      String trackId,
      String albumId,
      int? position,
      int? discNumber,
      bool clearDiscNumber,
    })
  >
  reorderCalls = [];

  _FakeMultiDiscMusicService({
    required this.catalogTracks,
    required this.albums,
    required this.albumTracks,
  }) : super(bridge: StubLyraBridge.permissive());

  @override
  bool get supportsLibraryTrackProjection => false;

  @override
  Future<List<Track>> getTracks({String? query}) async => catalogTracks;

  @override
  Future<List<Album>> getAlbums({String? query}) async => albums;

  @override
  Future<List<Work>> getWorks({String? query}) async => const [];

  @override
  Future<List<Artist>> getArtists({String? query}) async => const [];

  @override
  Future<List<Playlist>> getPlaylists({String? query}) async => const [];

  @override
  Future<List<Tag>> getTags() async => const [];

  @override
  Future<Audio?> getAudioDetails(String pcmHash) async => null;

  @override
  Future<List<Audio>> getAudioVersions(String pcmHash) async => const [];

  @override
  Future<List<Track>> getAlbumTracks(String albumId) async =>
      List<Track>.from(albumTracks[albumId] ?? const <Track>[]);

  @override
  Future<void> updateTrackAlbum(
    String trackId,
    String albumId, {
    int? position,
    int? discNumber,
    bool clearDiscNumber = false,
  }) async {
    reorderCalls.add((
      trackId: trackId,
      albumId: albumId,
      position: position,
      discNumber: discNumber,
      clearDiscNumber: clearDiscNumber,
    ));
    if (failReorder) {
      throw Exception('Simulated reorder RPC failure');
    }
    final list = albumTracks[albumId];
    if (list != null) {
      albumTracks[albumId] = [
        for (final t in list)
          if (t.id == trackId)
            t.copyWith(
              trackNumber: position,
              discNumber: discNumber,
              clearDiscNumber: clearDiscNumber,
            )
          else
            t,
      ];
    }
  }
}

void main() {
  group('Track.copyWith clearTrackNumber and clearDiscNumber', () {
    test('clears trackNumber and discNumber only when flags are true', () {
      const track = Track(
        id: 't1',
        title: 'Aria',
        trackNumber: 4,
        discNumber: 2,
      );
      final kept = track.copyWith(title: 'Aria II');
      expect(kept.trackNumber, 4);
      expect(kept.discNumber, 2);

      final cleared = track.copyWith(
        clearTrackNumber: true,
        clearDiscNumber: true,
      );
      expect(cleared.trackNumber, isNull);
      expect(cleared.discNumber, isNull);
    });
  });

  group('AlbumDetailView multi-disc headers & reorder', () {
    testWidgets('hides disc header and disc count for single-disc album', (
      tester,
    ) async {
      const album = Album(id: 'alb-1', title: 'Single Disc');
      const tracks = [
        Track(id: 't1', title: 'Opening', trackNumber: 1, discNumber: 1),
        Track(id: 't2', title: 'Finale', trackNumber: 2, discNumber: 1),
      ];

      await tester.pumpWidget(
        _wrap(AlbumDetailView(album: album, tracks: tracks, onBack: () {})),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('album_disc_header_1_0')),
        findsNothing,
      );
      expect(find.text('Disc 1'), findsNothing);
      expect(find.textContaining('discs'), findsNothing);
      expect(find.text('Opening'), findsOneWidget);
      expect(find.text('Finale'), findsOneWidget);
    });

    testWidgets(
      'shows standalone Disc 1 and Disc 2 headers with xl padding and computed disc count',
      (tester) async {
        const album = Album(id: 'alb-2', title: 'Double Disc');
        const tracks = [
          Track(id: 't3', title: 'D2 Track 1', trackNumber: 1, discNumber: 2),
          Track(id: 't1', title: 'D1 Track 1', trackNumber: 1),
          Track(id: 't2', title: 'D1 Track 2', trackNumber: 2, discNumber: 1),
        ];

        await tester.pumpWidget(
          _wrap(
            AlbumDetailView(
              album: album,
              tracks: tracks,
              onBack: () {},
              onDiscAwareReorderTracks: (_, _, _, _) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        final header1 = find.byKey(const ValueKey('album_disc_header_1_0'));
        final header2 = find.byKey(const ValueKey('album_disc_header_2_3'));
        expect(header1, findsOneWidget);
        expect(header2, findsOneWidget);
        expect(find.text('2 discs'), findsOneWidget);
        expect(
          tester.getTopLeft(header1).dy,
          lessThan(tester.getTopLeft(header2).dy),
        );

        // Headers use LyraSpacing.xl horizontal padding.
        final h1Container = tester.widget<Container>(header1);
        final h1Padding = h1Container.padding! as EdgeInsets;
        expect(h1Padding.left, LyraSpacing.xl);
        expect(h1Padding.right, LyraSpacing.xl);

        // Headers are standalone and never wrapped in or wrapping drag handles or track rows.
        expect(
          find.descendant(of: header1, matching: find.text('D1 Track 1')),
          findsNothing,
        );
        expect(
          find.ancestor(
            of: header1,
            matching: find.byType(ThresholdReorderableDragStartListener),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: header1,
            matching: find.byType(ReorderableDragStartListener),
          ),
          findsNothing,
        );
        expect(
          find.ancestor(
            of: header2,
            matching: find.byType(ThresholdReorderableDragStartListener),
          ),
          findsNothing,
        );
      },
    );

    testWidgets(
      'maps flat disc-header drag drops above/below Disc 2 and ignores header drags',
      (tester) async {
        const album = Album(id: 'alb-2', title: 'Double Disc', totalDiscs: 2);
        const tracks = [
          Track(id: 't1', title: 'D1 Track 1', trackNumber: 1, discNumber: 1),
          Track(id: 't2', title: 'D1 Track 2', trackNumber: 2, discNumber: 1),
          Track(id: 't3', title: 'D2 Track 1', trackNumber: 1, discNumber: 2),
          Track(id: 't4', title: 'D2 Track 2', trackNumber: 2, discNumber: 2),
        ];
        final events = <({int oldIndex, int newIndex, int? targetDisc})>[];

        await tester.pumpWidget(
          _wrap(
            AlbumDetailView(
              album: album,
              tracks: tracks,
              onBack: () {},
              onDiscAwareReorderTracks: (_, oldIndex, newIndex, targetDisc) {
                events.add((
                  oldIndex: oldIndex,
                  newIndex: newIndex,
                  targetDisc: targetDisc,
                ));
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final list = tester.widget<ReorderableListView>(
          find.byType(ReorderableListView),
        );

        // Flat layout: [H1(0), T1(1), T2(2), H2(3), T3(4), T4(5)]
        // Header drags are ignored.
        _triggerReorder(list, 0, 2);
        _triggerReorder(list, 3, 1);
        expect(events, isEmpty);

        // Downward: T1 above H2 -> end of Disc 1.
        _triggerReorder(list, 1, 3);
        // Downward: T1 below H2 -> slot 1 of Disc 2.
        _triggerReorder(list, 1, 4);
        // Downward: T2 below H2 -> same track index, switches to Disc 2.
        _triggerReorder(list, 2, 4);
        // Upward: T4 below H2 -> slot 1 of Disc 2.
        _triggerReorder(list, 5, 4);
        // Upward: T4 above H2 -> end of Disc 1.
        _triggerReorder(list, 5, 3);
        // Upward: T3 above H2 -> same track index, switches to Disc 1.
        _triggerReorder(list, 4, 3);

        expect(events, [
          (oldIndex: 0, newIndex: 2, targetDisc: 1),
          (oldIndex: 0, newIndex: 2, targetDisc: 2),
          (oldIndex: 1, newIndex: 1, targetDisc: 2),
          (oldIndex: 3, newIndex: 2, targetDisc: 2),
          (oldIndex: 3, newIndex: 2, targetDisc: 1),
          (oldIndex: 2, newIndex: 2, targetDisc: 1),
        ]);
      },
    );

    testWidgets('plays tracks in canonical disc/track order on Play All', (
      tester,
    ) async {
      final controller = PlaybackQueueController(autoStartTimer: false);
      addTearDown(controller.dispose);
      const album = Album(id: 'alb-play', title: 'Canonical Album');
      const tracks = [
        Track(id: 't3', title: 'D2 First', trackNumber: 1, discNumber: 2),
        Track(id: 't2', title: 'D1 Second', trackNumber: 2, discNumber: 1),
        Track(id: 't1', title: 'D1 First', trackNumber: 1, discNumber: 1),
      ];

      await tester.pumpWidget(
        _wrap(
          AlbumDetailView(
            album: album,
            tracks: tracks,
            playbackController: controller,
            onBack: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('album_play_all_button')).first);
      await tester.pump();

      expect(controller.currentTrack?.id, 't1');
      expect(controller.queue.map((t) => t.id).toList(), ['t1', 't2', 't3']);
    });

    testWidgets('forwards sorted orderedTracks when reorder callback fires', (
      tester,
    ) async {
      const album = Album(id: 'alb-3', title: 'Reorderable');
      const tracks = [
        Track(id: 't2', title: 'Second', trackNumber: 2),
        Track(id: 't1', title: 'First', trackNumber: 1),
      ];
      List<String>? capturedOrder;
      int? capturedOld;
      int? capturedNew;

      await tester.pumpWidget(
        _wrap(
          AlbumDetailView(
            album: album,
            tracks: tracks,
            onBack: () {},
            onReorderTracks: (ordered, oldIndex, newIndex) {
              capturedOrder = ordered.map((t) => t.id).toList();
              capturedOld = oldIndex;
              capturedNew = newIndex;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      final list = tester.widget<ReorderableListView>(
        find.byType(ReorderableListView),
      );
      _triggerReorder(list, 0, 2);

      expect(capturedOrder, ['t1', 't2']);
      expect(capturedOld, 0);
      expect(capturedNew, 2);
    });
  });

  group('NativeTestBridge multi-disc primary selection and position sort', () {
    late NativeTestBridge native;

    setUp(() async {
      native = await NativeTestBridge.create();
    });

    tearDown(() async {
      await native.dispose();
    });

    test(
      'persists, sorts, updates, clears, and validates disc_number',
      () async {
        final pcmHash = _hex64('a');
        await _seedAudio(native, pcmHash);

        final albumResp = await native.executeCommand('CreateAlbum', {
          'title': 'Multi-Disc Box',
        });
        final albumId = (albumResp['data'] as Map)['id'] as String;
        final t1 =
            ((await native.executeCommand('CreateTrack', {
                      'pcm_hash': pcmHash,
                      'title': 'Track One',
                    }))['data']
                    as Map)['id']
                as String;
        final t2 =
            ((await native.executeCommand('CreateTrack', {
                      'pcm_hash': pcmHash,
                      'title': 'Track Two',
                    }))['data']
                    as Map)['id']
                as String;

        await expectLater(
          () => native.executeCommand('AddTrackAlbum', {
            'track_id': t1,
            'album_id': albumId,
            'position': 1,
            'disc_number': 0,
          }),
          throwsA(
            isA<LyraBridgeException>().having((e) => e.code, 'code', 400),
          ),
        );

        final add1 = await native.executeCommand('AddTrackAlbum', {
          'track_id': t1,
          'album_id': albumId,
          'position': 1,
          'disc_number': 2,
        });
        expect(add1['code'], 201);
        final add2 = await native.executeCommand('AddTrackAlbum', {
          'track_id': t2,
          'album_id': albumId,
          'position': 3,
          'disc_number': 1,
        });
        expect(add2['code'], 201);

        final fetched = await native.executeCommand('GetAlbumTracks', {
          'album_id': albumId,
        });
        final rows = (fetched['data'] as List).cast<Map>();
        expect(rows.map((r) => r['id']).toList(), [t2, t1]);
        expect(rows[0]['disc_number'], 1);
        expect(rows[1]['disc_number'], 2);

        await expectLater(
          () => native.executeCommand('UpdateTrackAlbum', {
            'track_id': t1,
            'album_id': albumId,
            'disc_number': 0,
          }),
          throwsA(
            isA<LyraBridgeException>().having((e) => e.code, 'code', 400),
          ),
        );

        await expectLater(
          () => native.executeCommand('UpdateTrackAlbum', {
            'track_id': t1,
            'album_id': albumId,
          }),
          throwsA(
            isA<LyraBridgeException>().having((e) => e.code, 'code', 400),
          ),
        );

        final clearResp = await native.executeCommand('UpdateTrackAlbum', {
          'track_id': t1,
          'album_id': albumId,
          'disc_number': null,
        });
        expect(clearResp['code'], 200);
        expect((clearResp['data'] as Map)['disc_number'], isNull);

        final afterClear = await native.executeCommand('GetAlbumTracks', {
          'album_id': albumId,
        });
        final clearedRow = (afterClear['data'] as List)
            .cast<Map>()
            .firstWhere((r) => r['id'] == t1);
        expect(clearedRow['disc_number'], isNull);
      },
    );

    test(
      'selects primary album by disc_number ?? 1, position nulls last, album_id and preserves explicit null disc_number',
      () async {
        final pcmHash = _hex64('b');
        await _seedAudio(native, pcmHash);

        final created = await native.executeCommand('CreateTrack', {
          'pcm_hash': pcmHash,
          'title': 'PrimaryAlbumTieTrack',
        });
        final trackId = (created['data'] as Map)['id'] as String;
        final albDisc2 =
            ((await native.executeCommand('CreateAlbum', {
                      'title': 'Disc Two First Inserted',
                    }))['data']
                    as Map)['id']
                as String;
        final albNullPos =
            ((await native.executeCommand('CreateAlbum', {
                      'title': 'Disc One Null Pos',
                    }))['data']
                    as Map)['id']
                as String;
        final albPrimary =
            ((await native.executeCommand('CreateAlbum', {
                      'title': 'Disc One Positioned',
                    }))['data']
                    as Map)['id']
                as String;

        await native.executeCommand('AddTrackAlbum', {
          'track_id': trackId,
          'album_id': albDisc2,
          'position': 1,
          'disc_number': 2,
        });
        await native.executeCommand('AddTrackAlbum', {
          'track_id': trackId,
          'album_id': albNullPos,
        });
        await native.executeCommand('AddTrackAlbum', {
          'track_id': trackId,
          'album_id': albPrimary,
          'position': 4,
        });

        final hydrated =
            (await native.executeCommand('GetTrack', {'id': trackId}))['data']
                as Map;
        expect(hydrated['album_title'], 'Disc One Positioned');
        expect(hydrated['track_number'], 4);
        expect(hydrated['disc_number'], isNull);
      },
    );

    test(
      'library.query_tracks position sort without playlist_id orders by disc_number ?? 1 then position with nulls and unlinked last',
      () async {
        final pcmHash = _hex64('c');
        await _seedAudio(native, pcmHash);

        final albumId =
            ((await native.executeCommand('CreateAlbum', {
                      'title': 'Position Sort Album',
                    }))['data']
                    as Map)['id']
                as String;

        Future<String> makeTrack(String suffix) async {
          final resp = await native.executeCommand('CreateTrack', {
            'pcm_hash': pcmHash,
            'title': 'MultiDiscPosSort $suffix',
          });
          return (resp['data'] as Map)['id'] as String;
        }

        final tD2P1 = await makeTrack('A');
        final tUnlinked = await makeTrack('B');
        final tD1Null = await makeTrack('C');
        final tD1P2 = await makeTrack('D');

        await native.executeCommand('AddTrackAlbum', {
          'track_id': tD2P1,
          'album_id': albumId,
          'position': 1,
          'disc_number': 2,
        });
        await native.executeCommand('AddTrackAlbum', {
          'track_id': tD1Null,
          'album_id': albumId,
          'disc_number': 1,
        });
        await native.executeCommand('AddTrackAlbum', {
          'track_id': tD1P2,
          'album_id': albumId,
          'position': 2,
        });

        final queryResp = await native.executeCommand('library.query_tracks', {
          'search': 'MultiDiscPosSort',
          'sort_by': 'position',
          'sort_dir': 'asc',
        });
        final ids = ((queryResp['data'] as Map)['items'] as List)
            .cast<Map>()
            .map((m) => m['id'] as String)
            .toList();
        expect(ids, [tD1P2, tD1Null, tD2P1, tUnlinked]);
      },
    );
  });

  group('AppShell relational overlay, reorder sync, rollback, and virtual albums', () {
    testWidgets(
      'overlays explicit null relational trackNumber/discNumber and isolates secondary album track on reorder and rollback',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);

        const primaryAlbum = Album(id: 'alb-orig', title: 'Original Album');
        const compAlbum = Album(
          id: 'alb-comp',
          title: 'Box Compilation',
          totalDiscs: 2,
        );
        final service = _FakeMultiDiscMusicService(
          catalogTracks: const [
            Track(
              id: 't-anchor',
              title: 'Anchored Track',
              albumTitle: 'Box Compilation',
              trackNumber: 9,
              discNumber: 5,
            ),
            Track(
              id: 't-secondary',
              title: 'Secondary Track',
              albumTitle: 'Original Album',
              trackNumber: 7,
              discNumber: 3,
            ),
          ],
          albums: const [primaryAlbum, compAlbum],
          albumTracks: {
            'alb-orig': const [
              Track(
                id: 't-secondary',
                title: 'Secondary Track',
                albumTitle: 'Original Album',
                trackNumber: 7,
                discNumber: 3,
              ),
            ],
            'alb-comp': const [
              Track(
                id: 't-anchor',
                title: 'Anchored Track',
                albumTitle: 'Box Compilation',
                trackNumber: null,
                discNumber: null,
              ),
              Track(
                id: 't-secondary',
                title: 'Secondary Track',
                albumTitle: 'Original Album',
                trackNumber: 1,
                discNumber: 2,
              ),
            ],
          },
        );

        await tester.pumpWidget(
          _wrapShell(service, playbackController: controller),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Albums'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Box Compilation'));
        await tester.pumpAndSettle();

        // Explicit null relational trackNumber & discNumber win over stale catalog values (9, 5).
        final detail = tester.widget<AlbumDetailView>(
          find.byType(AlbumDetailView),
        );
        final anchoredInDetail = detail.tracks.firstWhere(
          (t) => t.id == 't-anchor',
        );
        expect(anchoredInDetail.trackNumber, isNull);
        expect(anchoredInDetail.discNumber, isNull);

        // Move t-anchor below Disc 2 header -> t-anchor moves to disc 2, slot 1.
        detail.onDiscAwareReorderTracks!(detail.tracks, 0, 0, 2);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Tracks'));
        await tester.pumpAndSettle();
        var tracksView = tester.widget<TracksView>(find.byType(TracksView));
        final updatedAnchor = tracksView.tracks.firstWhere(
          (t) => t.id == 't-anchor',
        );
        final preservedSecondary = tracksView.tracks.firstWhere(
          (t) => t.id == 't-secondary',
        );
        expect(updatedAnchor.discNumber, 2);
        expect(updatedAnchor.trackNumber, 1);
        expect(preservedSecondary.discNumber, 3);
        expect(preservedSecondary.trackNumber, 7);

        // Failing reorder rolls back anchored catalog track metadata via server reconciliation.
        service.failReorder = true;
        await tester.tap(find.text('Albums'));
        await tester.pumpAndSettle();
        if (find.byType(AlbumDetailView).evaluate().isEmpty) {
          await tester.tap(find.text('Box Compilation'));
          await tester.pumpAndSettle();
        }

        final detailBeforeFail = tester.widget<AlbumDetailView>(
          find.byType(AlbumDetailView),
        );
        detailBeforeFail.onDiscAwareReorderTracks!(
          detailBeforeFail.tracks,
          0,
          2,
          2,
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Tracks'));
        await tester.pumpAndSettle();
        tracksView = tester.widget<TracksView>(find.byType(TracksView));
        final rolledBackAnchor = tracksView.tracks.firstWhere(
          (t) => t.id == 't-anchor',
        );
        expect(rolledBackAnchor.discNumber, 2);
        expect(rolledBackAnchor.trackNumber, 1);
      },
    );

    testWidgets('disables drag reorder on virtual-album entries', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final controller = PlaybackQueueController(autoStartTimer: false);
      addTearDown(controller.dispose);

      final service = _FakeMultiDiscMusicService(
        catalogTracks: const [
          Track(
            id: 'vt-1',
            title: 'Virtual One',
            albumTitle: 'Virtual Release',
            trackNumber: 1,
          ),
          Track(
            id: 'vt-2',
            title: 'Virtual Two',
            albumTitle: 'Virtual Release',
            trackNumber: 2,
          ),
        ],
        albums: const [
          Album(id: 'virtual-album:virtual release', title: 'Virtual Release'),
        ],
        albumTracks: const {},
      );

      await tester.pumpWidget(
        _wrapShell(service, playbackController: controller),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Albums'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Virtual Release'));
      await tester.pumpAndSettle();

      final detail = tester.widget<AlbumDetailView>(
        find.byType(AlbumDetailView),
      );
      expect(detail.onReorderTracks, isNull);
      expect(detail.onDiscAwareReorderTracks, isNull);
      expect(find.byType(ReorderableListView), findsNothing);
    });

    testWidgets(
      'drops album reorder when snapshot disc or trackNumber is stale despite matching ID order',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);

        const album = Album(id: 'alb-stale', title: 'Stale Snapshot Album');
        const t1 = Track(
          id: 'st-1',
          title: 'Part One',
          albumTitle: 'Stale Snapshot Album',
          trackNumber: 1,
          discNumber: 1,
        );
        const t2 = Track(
          id: 'st-2',
          title: 'Part Two',
          albumTitle: 'Stale Snapshot Album',
          trackNumber: 1,
          discNumber: 2,
        );
        final service = _FakeMultiDiscMusicService(
          catalogTracks: const [t1, t2],
          albums: const [album],
          albumTracks: {
            album.id: [t1, t2],
          },
        );

        await tester.pumpWidget(
          _wrapShell(service, playbackController: controller),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Albums'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Stale Snapshot Album'));
        await tester.pumpAndSettle();

        final detail = tester.widget<AlbumDetailView>(
          find.byType(AlbumDetailView),
        );
        // Same ID order [st-1, st-2], but stale trackNumber on st-2.
        detail.onDiscAwareReorderTracks!(
          [t1, t2.copyWith(trackNumber: 9)],
          0,
          2,
          1,
        );
        // Same ID order [st-1, st-2], but stale discNumber on st-2.
        detail.onDiscAwareReorderTracks!(
          [t1, t2.copyWith(discNumber: 1)],
          0,
          2,
          1,
        );
        await tester.pumpAndSettle();

        expect(service.reorderCalls, isEmpty);
      },
    );

    testWidgets(
      'scopes active audio switch to inspected secondary album and clears stale album binding on unfiltered reload',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);

        const primaryAlbum = Album(id: 'alb-primary', title: 'Primary Album');
        const secondaryAlbum = Album(
          id: 'alb-secondary',
          title: 'Secondary Box',
        );
        const primaryTrack = Track(
          id: 't-shared',
          pcmHash: 'pcm-orig',
          title: 'Shared Track',
          albumTitle: 'Primary Album',
          trackNumber: 1,
          discNumber: 1,
          bitDepth: 16,
          sampleRate: 44100,
          durationMs: 180000,
        );
        const secondaryTrack = Track(
          id: 't-shared',
          pcmHash: 'pcm-orig',
          title: 'Shared Track',
          albumTitle: 'Primary Album',
          trackNumber: 7,
          discNumber: 2,
          bitDepth: 16,
          sampleRate: 44100,
          durationMs: 180000,
        );
        final service = _FakeMultiDiscMusicService(
          catalogTracks: [primaryTrack],
          albums: [primaryAlbum, secondaryAlbum],
          albumTracks: {
            primaryAlbum.id: [primaryTrack],
            secondaryAlbum.id: [secondaryTrack],
          },
        );

        await tester.pumpWidget(
          _wrapShell(service, playbackController: controller),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Albums'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Secondary Box'));
        await tester.pumpAndSettle();

        final detail = tester.widget<AlbumDetailView>(
          find.byType(AlbumDetailView),
        );
        detail.onInspectAudio!(detail.tracks.single);
        await tester.pumpAndSettle();

        var drawer = tester.widget<AudioInspectorDrawer>(
          find.byType(AudioInspectorDrawer),
        );
        expect(drawer.albumId, 'alb-secondary');
        expect(drawer.track?.trackNumber, 7);
        expect(drawer.track?.discNumber, 2);

        // Medium #1: switching active audio propagates audio specs to primary while isolating (trackNumber, discNumber).
        drawer.onActiveAudioSelected!(
          const Audio(
            pcmHash: 'pcm-hi',
            bitDepth: 24,
            sampleRate: 192000,
            durationMs: 240000,
          ),
        );
        await tester.pumpAndSettle();

        drawer = tester.widget<AudioInspectorDrawer>(
          find.byType(AudioInspectorDrawer),
        );
        expect(drawer.albumId, 'alb-secondary');
        expect(drawer.track?.pcmHash, 'pcm-hi');
        expect(drawer.track?.trackNumber, 7);
        expect(drawer.track?.discNumber, 2);

        await tester.tap(find.text('Tracks'));
        await tester.pumpAndSettle();
        final tracksView = tester.widget<TracksView>(find.byType(TracksView));
        final primaryAfterSwitch = tracksView.tracks.single;
        expect(primaryAfterSwitch.pcmHash, 'pcm-hi');
        expect(primaryAfterSwitch.bitDepth, 24);
        expect(primaryAfterSwitch.sampleRate, 192000);
        expect(primaryAfterSwitch.durationMs, 240000);
        expect(primaryAfterSwitch.trackNumber, 1);
        expect(primaryAfterSwitch.discNumber, 1);

        // Player-bar audio switch using primary _currentTrack (1, 1) must preserve inspected secondary (7, 2) and albumId.
        controller.play(primaryAfterSwitch, contextQueue: [primaryAfterSwitch]);
        await tester.pumpAndSettle();

        final playerBar = tester.widget<LyraPlayerBar>(
          find.byType(LyraPlayerBar),
        );
        playerBar.onActiveAudioSelected!(
          const Audio(
            pcmHash: 'pcm-ultra',
            bitDepth: 32,
            sampleRate: 384000,
            durationMs: 245000,
          ),
        );
        await tester.pumpAndSettle();

        drawer = tester.widget<AudioInspectorDrawer>(
          find.byType(AudioInspectorDrawer),
        );
        expect(drawer.albumId, 'alb-secondary');
        expect(drawer.track?.pcmHash, 'pcm-ultra');
        expect(drawer.track?.trackNumber, 7);
        expect(drawer.track?.discNumber, 2);

        final primaryAfterPlayerSwitch = tester
            .widget<TracksView>(find.byType(TracksView))
            .tracks
            .single;
        expect(primaryAfterPlayerSwitch.pcmHash, 'pcm-ultra');
        expect(primaryAfterPlayerSwitch.trackNumber, 1);
        expect(primaryAfterPlayerSwitch.discNumber, 1);

        // Medium #2: unfiltered reload without secondary album membership resets inspected track and album binding to primary.
        service.albumTracks.remove(secondaryAlbum.id);
        final shellState = tester.state<AppShellState>(find.byType(AppShell));
        await shellState.reloadCatalogForTesting(query: 'Shared');
        await tester.pumpAndSettle();

        drawer = tester.widget<AudioInspectorDrawer>(
          find.byType(AudioInspectorDrawer),
        );
        expect(drawer.albumId, 'alb-secondary');
        expect(drawer.track?.trackNumber, 7);
        expect(drawer.track?.discNumber, 2);

        await shellState.reloadCatalogForTesting();
        await tester.pumpAndSettle();

        drawer = tester.widget<AudioInspectorDrawer>(
          find.byType(AudioInspectorDrawer),
        );
        expect(drawer.albumId, 'alb-primary');
        expect(drawer.track?.trackNumber, 1);
        expect(drawer.track?.discNumber, 1);
      },
    );
  });
}
