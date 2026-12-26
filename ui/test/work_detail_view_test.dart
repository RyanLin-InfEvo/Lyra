// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/core/bridge/lyra_bridge.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/features/inspector/audio_inspector_drawer.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/models/work.dart';
import 'package:ui/features/player/controllers/playback_queue_controller.dart';
import 'package:ui/features/services/core_music_service.dart';
import 'package:ui/features/works/work_detail_view.dart';

import 'helpers/stub_lyra_bridge.dart';

class _FakeWorkQueryBridge implements LyraBridge {
  final StubLyraBridge _inner = StubLyraBridge.permissive();

  int queryCalls = 0;
  bool shouldFail = false;
  String errorMessage = 'query boom';
  int? serverPageCap;
  final List<int> requestedOffsets = [];
  Completer<void>? pendingGate;
  Map<String, dynamic>? lastParams;
  List<Map<String, dynamic>> items = const [];
  Map<String, List<Map<String, dynamic>>>? itemsByWorkId;

  _FakeWorkQueryBridge() {
    _inner.onCommand('library.query_tracks', _handleQueryTracks);
  }

  Future<Map<String, dynamic>> _handleQueryTracks(
    Map<String, dynamic> params,
  ) async {
    queryCalls++;
    final snapshot = Map<String, dynamic>.from(params);
    lastParams = snapshot;
    final gate = pendingGate;
    if (gate != null) {
      await gate.future;
    }
    if (shouldFail) {
      return {
        'status': 'error',
        'code': 500,
        'error_type': 'DatabaseError',
        'message': errorMessage,
      };
    }
    final requestedWorkId = snapshot['work_id']?.toString();
    final source = (requestedWorkId != null && itemsByWorkId != null)
        ? (itemsByWorkId![requestedWorkId] ?? const [])
        : items;
    final rawLimit = (snapshot['limit'] as num?)?.toInt() ?? 200;
    final rawOffset = (snapshot['offset'] as num?)?.toInt() ?? 0;
    requestedOffsets.add(rawOffset);
    final cap = serverPageCap;
    final effectiveLimit = (cap != null && cap < rawLimit) ? cap : rawLimit;
    final start = rawOffset.clamp(0, source.length);
    final end = (start + effectiveLimit).clamp(0, source.length);
    final pageItems = source.sublist(start, end);
    return {
      'status': 'ok',
      'code': 200,
      'data': {
        'items': pageItems,
        'total_count': source.length,
        'limit': effectiveLimit,
        'offset': start,
      },
    };
  }

  @override
  bool get isMockMode => _inner.isMockMode;

  @override
  bool get isInitialized => _inner.isInitialized;

  @override
  Stream<Map<String, dynamic>> get events => _inner.events;

  @override
  Future<void> initialize({
    String? storageRoot,
    String? dynamicLibraryPath,
  }) => _inner.initialize(
    storageRoot: storageRoot,
    dynamicLibraryPath: dynamicLibraryPath,
  );

  @override
  Future<Map<String, dynamic>> executeCommand(
    String action, [
    Map<String, dynamic>? params,
  ]) => _inner.executeCommand(action, params);

  @override
  Future<Map<String, dynamic>> rawDispatch(
    Map<dynamic, dynamic> requestPayload,
  ) => _inner.rawDispatch(requestPayload);

  @override
  Future<Map<String, dynamic>> listAudioDevices() => _inner.listAudioDevices();

  @override
  Future<Map<String, dynamic>> setAudioOutputDevice(String deviceId) =>
      _inner.setAudioOutputDevice(deviceId);

  @override
  Future<void> dispose() => _inner.dispose();
}

Widget _wrap(Widget child) {
  final notifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
  return ShadApp(
    themeMode: ThemeMode.dark,
    darkTheme: ShadThemeData(
      brightness: Brightness.dark,
      colorScheme: const ShadZincColorScheme.dark(),
    ),
    home: LyraDesignSystemScope(
      factory: ShadcnFactory(),
      tokens: LyraThemeTokens.dark(),
      themeModeNotifier: notifier,
      child: Scaffold(body: child),
    ),
  );
}

Widget _buildWorkDetail({
  required Work work,
  required PlaybackQueueController playback,
  required CoreMusicService service,
  List<Track> fallbackTracks = const [],
  int reloadRevision = 0,
}) {
  return _wrap(
    WorkDetailView(
      work: work,
      fallbackTracks: fallbackTracks,
      reloadRevision: reloadRevision,
      onBack: () {},
      playbackController: playback,
      musicService: service,
      onPlayAll: (_) {},
      onShuffleAll: (_) {},
      onTrackSelected: (_, _) {},
      onPlayNext: (_) {},
      onAddToQueue: (_) {},
      onInspectAudio: (_) {},
    ),
  );
}

void main() {
  const work = Work(
    id: 'work-nocturne-9-2',
    title: 'Nocturne',
    composer: 'Frédéric Chopin',
    iswc: 'T-000.000.001-0',
  );
  const otherWork = Work(
    id: 'work-ballade-1',
    title: 'Ballade No. 1',
    composer: 'Frédéric Chopin',
  );

  test(
    'filterTracksByWorkId uses strict work_id equality, never substrings',
    () {
      final matchingRenamed = Track(
        id: 't-1',
        title: 'Op. 9 No. 2 in E-flat Major (Rubinstein 1965)',
        artistName: 'Arthur Rubinstein',
        albumTitle: 'Chopin Complete Nocturnes',
        durationMs: 270000,
        pcmHash: 'pcm-1',
        workId: work.id,
      );
      final substringLookalike = Track(
        id: 't-2',
        title: 'Nocturne in C-sharp minor',
        artistName: 'Other Artist',
        albumTitle: 'Other Album',
        durationMs: 250000,
        pcmHash: 'pcm-2',
        workId: 'work-other',
      );
      final unlinkedSameTitle = Track(
        id: 't-3',
        title: 'Nocturne',
        artistName: 'Unlinked Artist',
        albumTitle: 'Singles',
        durationMs: 200000,
        pcmHash: 'pcm-3',
      );

      final filtered = WorkDetailView.filterTracksByWorkId([
        matchingRenamed,
        substringLookalike,
        unlinkedSameTitle,
      ], work.id);

      expect(filtered.map((t) => t.id).toList(), ['t-1']);
    },
  );

  testWidgets(
    'WorkDetailView queries library.query_tracks with exact work_id',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final bridge = _FakeWorkQueryBridge()
        ..items = [
          {
            'id': 't-renamed',
            'title': '夜想曲第2番 変ホ長調',
            'artist_name': 'Maurizio Pollini',
            'album_title': 'Nocturnes',
            'duration': 264000,
            'pcm_hash': 'pcm-pollini',
            'work_id': work.id,
            'recording_year': 2005,
          },
        ];
      addTearDown(bridge.dispose);
      final service = CoreMusicService(bridge: bridge);
      final playback = PlaybackQueueController();
      addTearDown(playback.dispose);

      final lookalike = Track(
        id: 't-false',
        title: 'Nocturne (False Match)',
        artistName: 'Unrelated',
        albumTitle: 'Hits',
        durationMs: 180000,
        pcmHash: 'pcm-false',
        workId: 'different-work',
      );

      await tester.pumpWidget(
        _buildWorkDetail(
          work: work,
          fallbackTracks: [lookalike],
          playback: playback,
          service: service,
        ),
      );
      await tester.pumpAndSettle();

      expect(bridge.queryCalls, greaterThanOrEqualTo(1));
      expect(bridge.lastParams?['work_id'], work.id);
      expect(find.text('夜想曲第2番 変ホ長調'), findsOneWidget);
      expect(find.text('Nocturne (False Match)'), findsNothing);
    },
  );

  testWidgets('WorkDetailView loads multiple pages using total_count', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final bridge = _FakeWorkQueryBridge()
      ..serverPageCap = 1
      ..items = [
        {
          'id': 't-page-1',
          'title': 'Page One Recording',
          'artist_name': 'Arthur Rubinstein',
          'album_title': 'Nocturnes Vol. 1',
          'duration': 240000,
          'pcm_hash': 'pcm-p1',
          'work_id': work.id,
          'recording_year': 1965,
        },
        {
          'id': 't-page-2',
          'title': 'Page Two Recording',
          'artist_name': 'Claudio Arrau',
          'album_title': 'Nocturnes Vol. 2',
          'duration': 255000,
          'pcm_hash': 'pcm-p2',
          'work_id': work.id,
          'recording_year': 1978,
        },
      ];
    addTearDown(bridge.dispose);
    final service = CoreMusicService(bridge: bridge);
    final playback = PlaybackQueueController();
    addTearDown(playback.dispose);

    await tester.pumpWidget(
      _buildWorkDetail(work: work, playback: playback, service: service),
    );
    await tester.pumpAndSettle();

    expect(bridge.queryCalls, 2);
    expect(bridge.requestedOffsets, [0, 1]);
    expect(find.text('Page One Recording'), findsOneWidget);
    expect(find.text('Page Two Recording'), findsOneWidget);
  });

  testWidgets('WorkDetailView suppresses empty state while loading', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final gate = Completer<void>();
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    final bridge = _FakeWorkQueryBridge()..pendingGate = gate;
    addTearDown(bridge.dispose);
    final service = CoreMusicService(bridge: bridge);
    final playback = PlaybackQueueController();
    addTearDown(playback.dispose);

    await tester.pumpWidget(
      _buildWorkDetail(work: work, playback: playback, service: service),
    );
    await tester.pump();

    expect(find.text('Loading recordings...'), findsOneWidget);
    expect(find.text('No recordings linked to this work'), findsNothing);

    gate.complete();
    await tester.pumpAndSettle();

    expect(find.text('No recordings linked to this work'), findsOneWidget);
  });

  testWidgets(
    'WorkDetailView surfaces query error with retry and hides empty state until retry succeeds',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final bridge = _FakeWorkQueryBridge()..shouldFail = true;
      addTearDown(bridge.dispose);
      final service = CoreMusicService(bridge: bridge);
      final playback = PlaybackQueueController();
      addTearDown(playback.dispose);

      await tester.pumpWidget(
        _buildWorkDetail(work: work, playback: playback, service: service),
      );
      await tester.pumpAndSettle();

      expect(find.text('Retry'), findsOneWidget);
      expect(find.textContaining('query boom'), findsOneWidget);
      expect(find.textContaining('LyraBridgeException'), findsNothing);
      expect(find.text('No recordings linked to this work'), findsNothing);

      bridge.shouldFail = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();

      expect(find.text('No recordings linked to this work'), findsOneWidget);
    },
  );

  testWidgets(
    'WorkDetailView preserves queried tracks on same-work refresh and clears on work change',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final bridge = _FakeWorkQueryBridge()
        ..itemsByWorkId = {
          work.id: [
            {
              'id': 't-initial',
              'title': 'Recording Initial',
              'artist_name': 'Maurizio Pollini',
              'album_title': 'Nocturnes',
              'duration': 264000,
              'pcm_hash': 'pcm-init',
              'work_id': work.id,
              'recording_year': 2005,
            },
          ],
          otherWork.id: [
            {
              'id': 't-other',
              'title': 'Other Work Recording',
              'artist_name': 'Krystian Zimerman',
              'album_title': 'Ballades',
              'duration': 540000,
              'pcm_hash': 'pcm-other',
              'work_id': otherWork.id,
              'recording_year': 1987,
            },
          ],
        };
      addTearDown(bridge.dispose);
      final service = CoreMusicService(bridge: bridge);
      final playback = PlaybackQueueController();
      addTearDown(playback.dispose);

      await tester.pumpWidget(
        _buildWorkDetail(
          work: work,
          playback: playback,
          service: service,
          reloadRevision: 0,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Recording Initial'), findsOneWidget);

      final refreshGate = Completer<void>();
      addTearDown(() {
        if (!refreshGate.isCompleted) refreshGate.complete();
      });
      bridge.pendingGate = refreshGate;
      bridge.itemsByWorkId![work.id] = [
        {
          'id': 't-refreshed',
          'title': 'Recording Refreshed',
          'artist_name': 'Maurizio Pollini',
          'album_title': 'Nocturnes',
          'duration': 264000,
          'pcm_hash': 'pcm-refreshed',
          'work_id': work.id,
          'recording_year': 2005,
        },
      ];

      await tester.pumpWidget(
        _buildWorkDetail(
          work: work,
          playback: playback,
          service: service,
          reloadRevision: 1,
        ),
      );
      await tester.pump();
      expect(find.text('Recording Initial'), findsOneWidget);
      expect(find.text('No recordings linked to this work'), findsNothing);

      refreshGate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Recording Refreshed'), findsOneWidget);

      final switchGate = Completer<void>();
      addTearDown(() {
        if (!switchGate.isCompleted) switchGate.complete();
      });
      bridge.pendingGate = switchGate;

      await tester.pumpWidget(
        _buildWorkDetail(
          work: otherWork,
          playback: playback,
          service: service,
          reloadRevision: 1,
        ),
      );
      await tester.pump();
      expect(find.text('Recording Refreshed'), findsNothing);
      expect(find.text('Loading recordings...'), findsOneWidget);

      switchGate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Other Work Recording'), findsOneWidget);
    },
  );

  testWidgets(
    'WorkDetailView formats refresh error and notes cached tracks when retained',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final bridge = _FakeWorkQueryBridge()
        ..items = [
          {
            'id': 't-cached',
            'title': 'Cached Nocturne',
            'artist_name': 'Arthur Rubinstein',
            'album_title': 'Nocturnes',
            'duration': 270000,
            'pcm_hash': 'pcm-cached',
            'work_id': work.id,
            'recording_year': 1965,
          },
        ];
      addTearDown(bridge.dispose);
      final service = CoreMusicService(bridge: bridge);
      final playback = PlaybackQueueController();
      addTearDown(playback.dispose);

      await tester.pumpWidget(
        _buildWorkDetail(
          work: work,
          playback: playback,
          service: service,
          reloadRevision: 0,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Cached Nocturne'), findsOneWidget);

      bridge.shouldFail = true;
      bridge.errorMessage = 'database temporarily locked';
      await tester.pumpWidget(
        _buildWorkDetail(
          work: work,
          playback: playback,
          service: service,
          reloadRevision: 1,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Cached Nocturne'), findsOneWidget);
      expect(find.textContaining('database temporarily locked'), findsOneWidget);
      expect(find.textContaining('Showing cached tracks.'), findsOneWidget);
      expect(find.textContaining('LyraBridgeException'), findsNothing);
      expect(find.textContaining('Exception:'), findsNothing);
    },
  );

  testWidgets(
    'WorkDetailView notes cached fallback tracks on initial load failure and formats empty error cleanly',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final bridge = _FakeWorkQueryBridge()
        ..shouldFail = true
        ..errorMessage = 'network offline';
      addTearDown(bridge.dispose);
      final service = CoreMusicService(bridge: bridge);
      final playback = PlaybackQueueController();
      addTearDown(playback.dispose);

      const fallbackTrack = Track(
        id: 't-fallback',
        title: 'Fallback Nocturne',
        artistName: 'Arthur Rubinstein',
        albumTitle: 'Nocturnes',
        durationMs: 270000,
        pcmHash: 'pcm-fallback',
        workId: 'work-nocturne-9-2',
      );

      await tester.pumpWidget(
        _buildWorkDetail(
          work: work,
          fallbackTracks: const [fallbackTrack],
          playback: playback,
          service: service,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Fallback Nocturne'), findsOneWidget);
      expect(
        find.text(
          'Failed to refresh recordings for this work: network offline. Showing cached tracks.',
        ),
        findsOneWidget,
      );
      expect(find.text('No recordings linked to this work'), findsNothing);

      bridge.errorMessage = '   ';
      await tester.pumpWidget(
        _buildWorkDetail(
          work: work,
          fallbackTracks: const [fallbackTrack],
          playback: playback,
          service: service,
          reloadRevision: 1,
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Failed to refresh recordings for this work. Showing cached tracks.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining(': .'), findsNothing);

      bridge.errorMessage = '';
      await tester.pumpWidget(
        _buildWorkDetail(
          work: work,
          playback: playback,
          service: service,
          reloadRevision: 2,
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Failed to refresh recordings for this work.'),
        findsOneWidget,
      );
      expect(find.textContaining('Showing cached tracks.'), findsNothing);
      expect(find.textContaining(': .'), findsNothing);
    },
  );

  testWidgets(
    'WorkDetailView sorts tracks deterministically by id when sort keys tie',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final bridge = _FakeWorkQueryBridge()
        ..items = [
          {
            'id': 't-b',
            'title': 'Identical Title',
            'artist_name': 'Martha Argerich',
            'album_title': 'Album B',
            'duration': 250000,
            'pcm_hash': 'pcm-b',
            'work_id': work.id,
            'recording_year': 1995,
          },
          {
            'id': 't-a',
            'title': 'Identical Title',
            'artist_name': 'Martha Argerich',
            'album_title': 'Album A',
            'duration': 250000,
            'pcm_hash': 'pcm-a',
            'work_id': work.id,
            'recording_year': 1995,
          },
        ];
      addTearDown(bridge.dispose);
      final service = CoreMusicService(bridge: bridge);
      final playback = PlaybackQueueController();
      addTearDown(playback.dispose);

      await tester.pumpWidget(
        _buildWorkDetail(work: work, playback: playback, service: service),
      );
      await tester.pumpAndSettle();

      final rowA = find.byKey(const ValueKey('work_track_t-a_0'));
      final rowB = find.byKey(const ValueKey('work_track_t-b_0'));
      expect(rowA, findsOneWidget);
      expect(rowB, findsOneWidget);
      expect(tester.getTopLeft(rowA).dy, lessThan(tester.getTopLeft(rowB).dy));
    },
  );

  testWidgets(
    'AudioInspectorDrawer open-work button invokes onOpenWork with track workId',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      String? openedWorkId;
      final track = Track(
        id: 't-1',
        title: 'Op. 9 No. 2',
        artistName: 'Chopin',
        albumTitle: 'Nocturnes',
        durationMs: 264000,
        pcmHash: 'pcm-1',
        workId: work.id,
        workTitle: work.title,
      );

      await tester.pumpWidget(
        _wrap(
          AudioInspectorDrawer(
            track: track,
            onClose: () {},
            onOpenWork: (id) => openedWorkId = id,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final openBtn = find.byKey(const Key('inspector_open_work_button'));
      expect(openBtn, findsOneWidget);
      final btnSize = tester.getSize(openBtn);
      expect(btnSize.width, greaterThanOrEqualTo(32.0));
      expect(btnSize.height, greaterThanOrEqualTo(32.0));
      await tester.tap(openBtn);
      await tester.pump();
      expect(openedWorkId, work.id);
    },
  );

  testWidgets(
    'AudioInspectorDrawer hides open-work button for whitespace-only workId and trims padded id',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      String? openedWorkId;
      const blankWorkTrack = Track(
        id: 't-blank-work',
        title: 'Untitled Study',
        artistName: 'Chopin',
        albumTitle: 'Studies',
        durationMs: 180000,
        pcmHash: 'pcm-blank',
        workId: '   ',
        workTitle: '   ',
      );

      await tester.pumpWidget(
        _wrap(
          AudioInspectorDrawer(
            track: blankWorkTrack,
            onClose: () {},
            onOpenWork: (id) => openedWorkId = id,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('inspector_open_work_button')), findsNothing);
      expect(find.byKey(const Key('inspector_work_badge')), findsNothing);

      const paddedWorkTrack = Track(
        id: 't-padded-work',
        title: 'Study No. 1',
        artistName: 'Chopin',
        albumTitle: 'Studies',
        durationMs: 180000,
        pcmHash: 'pcm-padded',
        workId: '  work-padded  ',
        workTitle: 'Padded Work',
      );

      await tester.pumpWidget(
        _wrap(
          AudioInspectorDrawer(
            track: paddedWorkTrack,
            onClose: () {},
            onOpenWork: (id) => openedWorkId = id,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final openBtn = find.byKey(const Key('inspector_open_work_button'));
      expect(openBtn, findsOneWidget);
      await tester.tap(openBtn);
      await tester.pump();
      expect(openedWorkId, 'work-padded');
    },
  );
}
