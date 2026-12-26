// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import 'package:ui/core/bridge/lyra_bridge.dart';
import 'package:ui/core/repositories/track_repository.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/features/albums/albums_view.dart';
import 'package:ui/features/artists/artists_view.dart';
import 'package:ui/features/artists/artist_detail_view.dart';
import 'package:ui/features/import/import_queue_controller.dart';
import 'package:ui/features/import/import_workspace.dart';
import 'package:ui/features/metadata_engine/ai_assistant_settings.dart';
import 'package:ui/features/metadata_engine/llm_metadata_parser_service.dart';
import 'package:ui/features/models/album.dart';
import 'package:ui/features/models/artist.dart';
import 'package:ui/features/models/artist_governance.dart';
import 'package:ui/features/models/playlist.dart';
import 'package:ui/features/models/tag.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/models/work.dart';
import 'package:ui/features/player/controllers/playback_queue_controller.dart';
import 'package:ui/features/player/views/now_playing_view.dart';
import 'package:ui/features/tags/tags_view.dart';
import 'package:ui/features/tracks/tracks_view.dart';
import 'package:ui/features/services/core_music_service.dart';
import 'package:ui/features/shell/app_shell.dart';
import 'package:ui/features/shell/header_bar.dart';
import 'package:ui/features/shell/sidebar.dart';

class _StubLyraBridge implements LyraBridge {
  final StreamController<Map<String, dynamic>> _events =
      StreamController<Map<String, dynamic>>.broadcast();

  @override
  bool get isMockMode => true;

  @override
  bool get isInitialized => true;

  @override
  Stream<Map<String, dynamic>> get events => _events.stream;

  @override
  Future<void> initialize({
    String? storageRoot,
    String? dynamicLibraryPath,
    bool enableMockFallback = true,
    bool forceMock = false,
  }) async {}

  @override
  Future<Map<String, dynamic>> executeCommand(
    String action, [
    Map<String, dynamic>? params,
  ]) async => const <String, dynamic>{
    'status': 'ok',
    'data': <String, dynamic>{},
  };

  @override
  Future<Map<String, dynamic>> rawDispatch(
    Map<dynamic, dynamic> requestPayload,
  ) async => const <String, dynamic>{
    'status': 'ok',
    'data': <String, dynamic>{},
  };

  @override
  Future<Map<String, dynamic>> listAudioDevices() async =>
      const <String, dynamic>{
        'devices': <Map<String, dynamic>>[],
        'active_device_id': '',
      };

  @override
  Future<Map<String, dynamic>> setAudioOutputDevice(String deviceId) async =>
      const <String, dynamic>{'status': 'ok'};

  @override
  Future<void> dispose() async {
    await _events.close();
  }
}

class _FakeMusicService extends CoreMusicService {
  _FakeMusicService(LyraBridge bridge) : super(bridge: bridge);

  List<Track> tracks = const <Track>[];
  List<Album> albums = const <Album>[];
  List<Artist> artists = const <Artist>[];
  List<Work> works = const <Work>[];
  List<Playlist> playlists = const <Playlist>[];
  List<Tag> tags = const <Tag>[];
  List<ArtistAlias> aliases = const <ArtistAlias>[];
  Map<String, List<Track>> artistTracks = <String, List<Track>>{};
  Map<String, List<Track>> albumTracks = <String, List<Track>>{};
  Future<List<Track>> Function(String artistId)? getArtistTracksHook;
  Future<List<Artist>> Function({String? query})? getArtistsHook;

  @override
  bool get supportsLibraryTrackProjection => false;

  @override
  Future<List<Track>> getTracks({String? query}) async {
    if (query == null || query.trim().isEmpty) return List<Track>.from(tracks);
    final q = query.trim().toLowerCase();
    return tracks
        .where(
          (t) =>
              t.displayTitle.toLowerCase().contains(q) ||
              t.artist.toLowerCase().contains(q) ||
              t.album.toLowerCase().contains(q),
        )
        .toList();
  }

  @override
  Future<List<Album>> getAlbums({String? query}) async {
    if (query == null || query.trim().isEmpty) return List<Album>.from(albums);
    final q = query.trim().toLowerCase();
    return albums.where((a) => a.title.toLowerCase().contains(q)).toList();
  }

  @override
  Future<List<Artist>> getArtists({String? query}) async {
    if (getArtistsHook != null) return getArtistsHook!(query: query);
    if (query == null || query.trim().isEmpty) {
      return List<Artist>.from(artists);
    }
    final q = query.trim().toLowerCase();
    return artists.where((a) => a.name.toLowerCase().contains(q)).toList();
  }

  @override
  Future<List<Work>> getWorks({String? query}) async {
    if (query == null || query.trim().isEmpty) return List<Work>.from(works);
    final q = query.trim().toLowerCase();
    return works.where((w) => w.title.toLowerCase().contains(q)).toList();
  }

  @override
  Future<List<Playlist>> getPlaylists({String? query}) async {
    if (query == null || query.trim().isEmpty) {
      return List<Playlist>.from(playlists);
    }
    final q = query.trim().toLowerCase();
    return playlists.where((p) => p.title.toLowerCase().contains(q)).toList();
  }

  @override
  Future<List<Tag>> getTags() async => List<Tag>.from(tags);

  @override
  Future<List<ArtistAlias>> listArtistAliases({String? artistId}) async {
    if (artistId == null) return List<ArtistAlias>.from(aliases);
    return aliases.where((a) => a.artistId == artistId).toList();
  }

  @override
  Future<List<Track>> getArtistTracks(String artistId) async {
    if (getArtistTracksHook != null) return getArtistTracksHook!(artistId);
    return List<Track>.from(artistTracks[artistId] ?? const <Track>[]);
  }

  @override
  Future<List<Track>> getAlbumTracks(String albumId) async =>
      List<Track>.from(albumTracks[albumId] ?? const <Track>[]);

  @override
  Future<Playlist> createPlaylist({
    required String title,
    String? description,
    List<String> trackIds = const [],
  }) async {
    final created = Playlist(
      id: 'pl-${playlists.length + 1}',
      title: title,
      description: description,
      trackIds: trackIds,
    );
    playlists = [...playlists, created];
    return created;
  }

  @override
  Future<Artist> updateArtist(Artist artist) async {
    artists = [
      for (final a in artists)
        if (a.id == artist.id) artist else a,
    ];
    return artist;
  }
}

class _FakeProjectedMusicService extends _FakeMusicService {
  _FakeProjectedMusicService(super.bridge);

  List<LibraryTrackItem> projections = const <LibraryTrackItem>[];

  @override
  bool get supportsLibraryTrackProjection => true;

  @override
  Future<List<LibraryTrackItem>> queryAllLibraryTracks({
    String? search,
    String? sortBy,
    String? sortDir,
    String? artistId,
    String? albumId,
    String? workId,
    String? tagId,
    String? playlistId,
    int pageSize = 500,
  }) async {
    if (search == null || search.trim().isEmpty) {
      return List<LibraryTrackItem>.from(projections);
    }
    final q = search.trim().toLowerCase();
    return projections
        .where(
          (item) =>
              item.track.displayTitle.toLowerCase().contains(q) ||
              item.track.artist.toLowerCase().contains(q) ||
              item.track.album.toLowerCase().contains(q),
        )
        .toList();
  }
}

Widget _wrapAppShell({
  required _FakeMusicService service,
  ImportQueueController? importQueueController,
  AiAssistantSettingsController? aiSettingsController,
  PlaybackQueueController? playbackController,
  LyraThemeTokens? tokens,
}) {
  final effectiveTokens = tokens ?? LyraThemeTokens.dark();
  final themeModeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
  return LyraDesignSystemScope(
    factory: const ShadcnFactory(),
    tokens: effectiveTokens,
    themeModeNotifier: themeModeNotifier,
    child: ShadApp(
      themeMode: ThemeMode.dark,
      darkTheme: ShadThemeData(
        brightness: Brightness.dark,
        colorScheme: const ShadZincColorScheme.dark(),
      ),
      home: AppShell(
        musicService: service,
        playbackController: playbackController,
        importQueueController: importQueueController,
        aiSettingsController: aiSettingsController,
      ),
    ),
  );
}

Widget _wrapSidebar({
  required LyraThemeTokens tokens,
  required bool isCollapsed,
  required int pendingImportCount,
  double expandedWidth = 210.0,
  AppTab currentTab = AppTab.tracks,
  TextScaler textScaler = TextScaler.noScaling,
}) {
  final themeModeNotifier = ValueNotifier<ThemeMode>(
    tokens.isDark ? ThemeMode.dark : ThemeMode.light,
  );
  return LyraDesignSystemScope(
    factory: const ShadcnFactory(),
    tokens: tokens,
    themeModeNotifier: themeModeNotifier,
    child: ShadApp(
      themeMode: tokens.isDark ? ThemeMode.dark : ThemeMode.light,
      theme: ShadThemeData(
        brightness: Brightness.light,
        colorScheme: const ShadZincColorScheme.light(),
      ),
      darkTheme: ShadThemeData(
        brightness: Brightness.dark,
        colorScheme: const ShadZincColorScheme.dark(),
      ),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: textScaler),
          child: Scaffold(
            body: Row(
              children: [
                LyraSidebar(
                  currentTab: currentTab,
                  isCollapsed: isCollapsed,
                  expandedWidth: expandedWidth,
                  pendingImportCount: pendingImportCount,
                  onTabSelected: (_) {},
                  onToggleCollapse: () {},
                ),
                const Expanded(child: SizedBox.shrink()),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  late _StubLyraBridge stubBridge;
  late _FakeMusicService service;

  setUp(() {
    stubBridge = _StubLyraBridge();
    LyraBridge.setInstance(stubBridge);
    service = _FakeMusicService(stubBridge);
  });

  tearDown(() async {
    await LyraBridge.resetInstanceAsync();
  });

  group('LyraSidebar pending import badge regressions', () {
    testWidgets(
      'R1-SB1: badge uses high-contrast solid primary/primaryForeground, caps at 99+, and has single button key',
      (tester) async {
        final roseLight = deriveLyraThemeTokens('rose', false);
        await tester.pumpWidget(
          _wrapSidebar(
            tokens: roseLight,
            isCollapsed: false,
            pendingImportCount: 142,
            currentTab: AppTab.import,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('sidebar_nav_import')), findsOneWidget);

        final badgeFinder = find.byKey(
          const Key('sidebar_import_pending_badge'),
        );
        expect(badgeFinder, findsOneWidget);
        final badgeContainer = tester.widget<Container>(badgeFinder);
        final decoration = badgeContainer.decoration! as BoxDecoration;
        expect(decoration.color, equals(roseLight.primary));

        final badgeText = tester.widget<Text>(
          find.descendant(of: badgeFinder, matching: find.byType(Text)),
        );
        expect(badgeText.data, equals('99+'));
        expect(badgeText.style?.color, equals(roseLight.primaryForeground));

        final semanticsNode = tester.getSemantics(badgeFinder);
        expect(semanticsNode.label, contains('142 pending'));
      },
    );

    testWidgets(
      'R1-SB2: collapsed sidebar renders pending indicator dot and unified tooltip/icon semantics',
      (tester) async {
        await tester.pumpWidget(
          _wrapSidebar(
            tokens: LyraThemeTokens.dark(),
            isCollapsed: true,
            pendingImportCount: 4,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('sidebar_import_collapsed_dot')),
          findsOneWidget,
        );
        final navFinder = find.byKey(const Key('sidebar_nav_import'));
        expect(navFinder, findsOneWidget);
        final iconFinder = find.descendant(
          of: navFinder,
          matching: find.byType(Icon),
        );
        expect(
          tester.widget<Icon>(iconFinder).semanticLabel,
          equals('Import (4 pending)'),
        );
        final tooltip = tester.widget<Tooltip>(
          find.descendant(of: navFinder, matching: find.byType(Tooltip)),
        );
        expect(tooltip.message, equals('Import (4 pending)'));
        expect(tooltip.excludeFromSemantics, isTrue);
      },
    );

    testWidgets(
      'R1-SB3: narrow clamped expandedWidth (64px) with pending badge does not overflow',
      (tester) async {
        await tester.pumpWidget(
          _wrapSidebar(
            tokens: LyraThemeTokens.dark(),
            isCollapsed: false,
            expandedWidth: 64.0,
            pendingImportCount: 12345,
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('sidebar_import_collapsed_dot')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('sidebar_import_pending_badge')),
          findsNothing,
        );
        final icon = tester.widget<Icon>(
          find.descendant(
            of: find.byKey(const Key('sidebar_nav_import')),
            matching: find.byType(Icon),
          ),
        );
        expect(icon.semanticLabel, equals('12345 pending'));
      },
    );

    testWidgets(
      'R2-SB1: 200% text scaling at 120px expandedWidth falls back to collapsed dot without overflow',
      (tester) async {
        await tester.pumpWidget(
          _wrapSidebar(
            tokens: LyraThemeTokens.dark(),
            isCollapsed: false,
            expandedWidth: 120.0,
            pendingImportCount: 142,
            textScaler: const TextScaler.linear(2.0),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('sidebar_import_collapsed_dot')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('sidebar_import_pending_badge')),
          findsNothing,
        );
        final icon = tester.widget<Icon>(
          find.descendant(
            of: find.byKey(const Key('sidebar_nav_import')),
            matching: find.byType(Icon),
          ),
        );
        expect(icon.semanticLabel, equals('142 pending'));
      },
    );

    testWidgets(
      'R3-SB1: expanded sidebar nav labels stay start-aligned (not centered by ShadButton DefaultTextStyle)',
      (tester) async {
        await tester.pumpWidget(
          _wrapSidebar(
            tokens: LyraThemeTokens.dark(),
            isCollapsed: false,
            expandedWidth: 240.0,
            pendingImportCount: 5,
          ),
        );
        await tester.pumpAndSettle();

        const labels = <String>[
          'Tracks',
          'Works',
          'Albums',
          'Artists',
          'Import',
          'Settings',
          'About',
        ];
        final playlistsLeft = tester.getTopLeft(find.text('Playlists')).dx;
        for (final label in labels) {
          final textFinder = find.text(label);
          expect(textFinder, findsOneWidget);
          final textWidget = tester.widget<Text>(textFinder);
          expect(
            textWidget.textAlign,
            equals(TextAlign.start),
            reason: '$label must explicitly left/start-align inside Expanded',
          );
          expect(
            tester.getTopLeft(textFinder).dx,
            moreOrLessEquals(playlistsLeft, epsilon: 0.5),
            reason: '$label left edge should match Playlists nav item',
          );
        }
      },
    );
  });

  group('AppShell wiring, lifecycle & state sync regressions', () {
    testWidgets(
      'R1-AS1: unvisited ImportWorkspace stays mounted after background active work completes',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final queueController = ImportQueueController();
        queueController.setParsing(true);
        addTearDown(queueController.dispose);

        final parser = LlmMetadataParserService();
        final aiSettings = AiAssistantSettingsController(parserService: parser);
        addTearDown(() {
          aiSettings.dispose();
          parser.dispose();
        });

        await tester.pumpWidget(
          _wrapAppShell(
            service: service,
            importQueueController: queueController,
            aiSettingsController: aiSettings,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byType(ImportWorkspace, skipOffstage: false),
          findsOneWidget,
        );

        queueController.setParsing(false);
        await tester.pumpAndSettle();

        expect(
          find.byType(ImportWorkspace, skipOffstage: false),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'R1-AS2: ArtistsView.onLibraryMutated preserves closure identity across playback rebuilds',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        service.artists = const [Artist(id: 'art-1', name: 'Artist One')];
        final playback = PlaybackQueueController(bridge: stubBridge);
        addTearDown(playback.dispose);

        final parser = LlmMetadataParserService();
        final aiSettings = AiAssistantSettingsController(parserService: parser);
        addTearDown(() {
          aiSettings.dispose();
          parser.dispose();
        });

        await tester.pumpWidget(
          _wrapAppShell(
            service: service,
            playbackController: playback,
            aiSettingsController: aiSettings,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Artists').first);
        await tester.pumpAndSettle();

        final firstCallback = tester
            .widget<ArtistsView>(find.byType(ArtistsView))
            .onLibraryMutated;
        expect(firstCallback, isNotNull);

        playback.addAllToQueue(const [
          Track(
            id: 'trk-1',
            pcmHash: 'pcm-1',
            title: 'Song 1',
            durationMs: 180000,
          ),
        ]);
        await tester.pump();

        final secondCallback = tester
            .widget<ArtistsView>(find.byType(ArtistsView))
            .onLibraryMutated;
        expect(secondCallback, equals(firstCallback));
      },
    );

    testWidgets(
      'R1-AS3: DragTarget rejects whitespace-only payloads and accepts valid file paths',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final queueController = ImportQueueController();
        addTearDown(queueController.dispose);

        final parser = LlmMetadataParserService();
        final aiSettings = AiAssistantSettingsController(parserService: parser);
        addTearDown(() {
          aiSettings.dispose();
          parser.dispose();
        });

        await tester.pumpWidget(
          _wrapAppShell(
            service: service,
            importQueueController: queueController,
            aiSettingsController: aiSettings,
          ),
        );
        await tester.pumpAndSettle();

        final dragTarget = tester.widget<DragTarget<List<String>>>(
          find.byType(DragTarget<List<String>>),
        );
        final whitespaceAccepted = dragTarget.onWillAcceptWithDetails!(
          DragTargetDetails<List<String>>(
            data: <String>['', '   '],
            offset: Offset.zero,
          ),
        );
        expect(whitespaceAccepted, isFalse);

        final validAccepted = dragTarget.onWillAcceptWithDetails!(
          DragTargetDetails<List<String>>(
            data: <String>[' /music/demo.flac '],
            offset: Offset.zero,
          ),
        );
        expect(validAccepted, isTrue);
      },
    );

    testWidgets(
      'R1-AS4: _loadCatalog clearing all artists does not rebuild aliases from stale _artists',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        service.artists = const [Artist(id: 'art-1', name: 'Old Artist')];
        service.aliases = const [
          ArtistAlias(
            id: 'alias-1',
            artistId: 'art-1',
            artistName: '',
            aliasName: 'OldAlias',
            aliasNormalized: 'oldalias',
            source: 'manual',
          ),
        ];

        final parser = LlmMetadataParserService();
        final aiSettings = AiAssistantSettingsController(parserService: parser);
        addTearDown(() {
          aiSettings.dispose();
          parser.dispose();
        });

        await tester.pumpWidget(
          _wrapAppShell(service: service, aiSettingsController: aiSettings),
        );
        await tester.pumpAndSettle();

        // Delete all artists, leave an orphan alias with empty artistName
        service.artists = const <Artist>[];
        final shellState = tester.state<AppShellState>(find.byType(AppShell));
        await shellState.reloadCatalogForTesting();
        await tester.pumpAndSettle();

        // Open ImportWorkspace to inspect KnownLibraryContext
        await tester.tap(find.byKey(const Key('sidebar_nav_import')));
        await tester.pumpAndSettle();

        final workspace = tester.widget<ImportWorkspace>(
          find.byType(ImportWorkspace),
        );
        expect(workspace.libraryContext.matchAlias('OldAlias'), isEmpty);
      },
    );

    testWidgets(
      'R1-AS5: _navigateToArtist does not split "The Feather" on "feat" substring and preserves virtual-artist across reload',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        service.artists = const [Artist(id: 'art-her', name: 'her')];
        service.tracks = const [
          Track(
            id: 'trk-feather',
            pcmHash: 'pcm-feather',
            title: 'Wing Song',
            artistName: 'The Feather',
            durationMs: 120000,
          ),
        ];

        final parser = LlmMetadataParserService();
        final aiSettings = AiAssistantSettingsController(parserService: parser);
        addTearDown(() {
          aiSettings.dispose();
          parser.dispose();
        });

        await tester.pumpWidget(
          _wrapAppShell(service: service, aiSettingsController: aiSettings),
        );
        await tester.pumpAndSettle();

        // Trigger Go to Artist via TracksView callback
        final tracksView = tester.widget<TracksView>(find.byType(TracksView));
        tracksView.onGoToArtist!('The Feather');
        await tester.pumpAndSettle();

        final detail = tester.widget<ArtistDetailView>(
          find.byType(ArtistDetailView),
        );
        expect(detail.artist.name, equals('The Feather'));
        expect(detail.artist.id, startsWith('virtual-artist:'));
        expect(detail.onEditEntity, isNull);
        expect(detail.onDeleteEntity, isNull);

        // Fresh catalog reload must not evict the active virtual-artist detail page
        final shellState = tester.state<AppShellState>(find.byType(AppShell));
        await shellState.reloadCatalogForTesting();
        await tester.pumpAndSettle();

        expect(find.byType(ArtistDetailView), findsOneWidget);
        expect(
          tester
              .widget<ArtistDetailView>(find.byType(ArtistDetailView))
              .artist
              .name,
          equals('The Feather'),
        );
      },
    );

    testWidgets(
      'R1-AS6: stale track-artist credit refresh does not overwrite newer _loadCatalog result',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        service.artists = const [Artist(id: 'art-1', name: 'Initial Artist')];
        service.tracks = const [
          Track(
            id: 'trk-1',
            pcmHash: 'pcm-1',
            title: 'Track 1',
            artistName: 'Initial Artist',
            durationMs: 180000,
          ),
        ];
        service.artistTracks = {'art-1': service.tracks};

        final parser = LlmMetadataParserService();
        final aiSettings = AiAssistantSettingsController(parserService: parser);
        addTearDown(() {
          aiSettings.dispose();
          parser.dispose();
        });

        await tester.pumpWidget(
          _wrapAppShell(service: service, aiSettingsController: aiSettings),
        );
        await tester.pumpAndSettle();

        // Stall getArtistTracks for the credit refresh
        final creditTracksCompleter = Completer<List<Track>>();
        var stallNext = true;
        service.getArtistTracksHook = (artistId) {
          if (stallNext) {
            stallNext = false;
            return creditTracksCompleter.future;
          }
          return Future<List<Track>>.value(
            service.artistTracks[artistId] ?? const <Track>[],
          );
        };

        // Open inspector to grab onTrackArtistsUpdatedWithIds callback via NowPlayingView
        final nowPlaying = tester.widget<NowPlayingView>(
          find.byType(NowPlayingView, skipOffstage: false),
        );
        nowPlaying.onTrackArtistsUpdatedWithIds!(<String>{'art-1'});
        await tester.pump();

        // Now mutate backend and run a newer full catalog reload while credit refresh is stalled
        service.artists = const [
          Artist(id: 'art-2', name: 'Newer Catalog Artist'),
        ];
        service.artistTracks = {'art-2': service.tracks};
        final shellState = tester.state<AppShellState>(find.byType(AppShell));
        await shellState.reloadCatalogForTesting();
        await tester.pumpAndSettle();

        // Complete the stale credit refresh
        creditTracksCompleter.complete(service.tracks);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Artists').first);
        await tester.pumpAndSettle();

        final artistsView = tester.widget<ArtistsView>(
          find.byType(ArtistsView),
        );
        expect(
          artistsView.artists.map((a) => a.name).toList(),
          equals(<String>['Newer Catalog Artist']),
        );
      },
    );

    testWidgets(
      'R2-AS1: overlapping track-artist credit refreshes coalesce affected artist IDs and preserve full-refresh scope',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const track1 = Track(
          id: 'trk-1',
          pcmHash: 'pcm-1',
          title: 'Track 1',
          artistName: 'Artist One',
          durationMs: 180000,
        );
        const track2 = Track(
          id: 'trk-2',
          pcmHash: 'pcm-2',
          title: 'Track 2',
          artistName: 'Artist Two',
          durationMs: 200000,
        );
        service.artists = const [
          Artist(id: 'art-1', name: 'Artist One'),
          Artist(id: 'art-2', name: 'Artist Two'),
        ];
        service.tracks = const [track1, track2];
        service.artistTracks = {
          'art-1': const [track1],
          'art-2': const [track2],
        };

        final parser = LlmMetadataParserService();
        final aiSettings = AiAssistantSettingsController(parserService: parser);
        addTearDown(() {
          aiSettings.dispose();
          parser.dispose();
        });

        await tester.pumpWidget(
          _wrapAppShell(service: service, aiSettingsController: aiSettings),
        );
        await tester.pumpAndSettle();

        // Stall first credit refresh on getArtists so a second overlapping call lands first
        final firstArtistsCompleter = Completer<List<Artist>>();
        var stallFirst = true;
        service.getArtistsHook = ({String? query}) {
          if (stallFirst) {
            stallFirst = false;
            return firstArtistsCompleter.future;
          }
          return Future<List<Artist>>.value(List<Artist>.from(service.artists));
        };

        final requestedArtistTrackIds = <String>[];
        service.getArtistTracksHook = (artistId) async {
          requestedArtistTrackIds.add(artistId);
          return List<Track>.from(service.artistTracks[artistId] ?? const []);
        };

        final nowPlaying = tester.widget<NowPlayingView>(
          find.byType(NowPlayingView, skipOffstage: false),
        );

        // Edit 1 swaps track1 -> art-2 and track2 -> art-1
        service.artistTracks = {
          'art-1': const [track2],
          'art-2': const [track1],
        };
        nowPlaying.onTrackArtistsUpdatedWithIds!(<String>{'art-1'});
        await tester.pump();

        // Overlapping Edit 2 touches art-2 before Edit 1 completes
        nowPlaying.onTrackArtistsUpdatedWithIds!(<String>{'art-2'});
        await tester.pumpAndSettle();

        // Coalesced Edit 2 must have refreshed BOTH art-1 and art-2 before stale Edit 1 resolves
        expect(
          requestedArtistTrackIds,
          containsAll(<String>['art-1', 'art-2']),
        );
        final fetchCountAfterEdit2 = requestedArtistTrackIds.length;

        // Release stalled Edit 1 — stale run must not issue additional fetches
        firstArtistsCompleter.complete(List<Artist>.from(service.artists));
        await tester.pumpAndSettle();
        expect(requestedArtistTrackIds.length, equals(fetchCountAfterEdit2));

        // Phase 2: stalled full refresh (<String>{}) overlapped by selective {'art-2'}
        // must preserve full-refresh scope and still fetch art-1 as well as art-2.
        requestedArtistTrackIds.clear();
        final fullRefreshArtistsCompleter = Completer<List<Artist>>();
        var stallFull = true;
        service.getArtistsHook = ({String? query}) {
          if (stallFull) {
            stallFull = false;
            return fullRefreshArtistsCompleter.future;
          }
          return Future<List<Artist>>.value(List<Artist>.from(service.artists));
        };

        nowPlaying.onTrackArtistsUpdatedWithIds!(<String>{});
        await tester.pump();
        nowPlaying.onTrackArtistsUpdatedWithIds!(<String>{'art-2'});
        await tester.pumpAndSettle();

        expect(
          requestedArtistTrackIds,
          containsAll(<String>['art-1', 'art-2']),
        );
        final fetchCountAfterFullCoalesce = requestedArtistTrackIds.length;
        fullRefreshArtistsCompleter.complete(
          List<Artist>.from(service.artists),
        );
        await tester.pumpAndSettle();
        expect(
          requestedArtistTrackIds.length,
          equals(fetchCountAfterFullCoalesce),
        );

        // Open Artist One detail and confirm it now shows Track 2 (not stale Track 1)
        await tester.tap(find.text('Artists').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Artist One').first);
        await tester.pumpAndSettle();

        final detail = tester.widget<ArtistDetailView>(
          find.byType(ArtistDetailView),
        );
        expect(
          detail.tracks.map((t) => t.id).toList(),
          equals(<String>['trk-2']),
        );
      },
    );

    testWidgets(
      'R2-AS2: typing and clearing HeaderBar search does not cancel an in-flight track-artist credit refresh',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const track1 = Track(
          id: 'trk-1',
          pcmHash: 'pcm-1',
          title: 'Track 1',
          artistName: 'Artist One',
          durationMs: 180000,
        );
        const track2 = Track(
          id: 'trk-2',
          pcmHash: 'pcm-2',
          title: 'Track 2',
          artistName: 'Artist One',
          durationMs: 210000,
        );
        service.artists = const [Artist(id: 'art-1', name: 'Artist One')];
        service.tracks = const [track1, track2];
        service.artistTracks = {
          'art-1': const [track1],
        };

        final parser = LlmMetadataParserService();
        final aiSettings = AiAssistantSettingsController(parserService: parser);
        addTearDown(() {
          aiSettings.dispose();
          parser.dispose();
        });

        await tester.pumpWidget(
          _wrapAppShell(service: service, aiSettingsController: aiSettings),
        );
        await tester.pumpAndSettle();

        final creditTracksCompleter = Completer<List<Track>>();
        var stallNext = true;
        service.getArtistTracksHook = (artistId) {
          if (stallNext && artistId == 'art-1') {
            stallNext = false;
            return creditTracksCompleter.future;
          }
          return Future<List<Track>>.value(
            service.artistTracks[artistId] ?? const <Track>[],
          );
        };

        // Backend now has a new artist and updated tracks for art-1
        service.artists = const [
          Artist(id: 'art-1', name: 'Artist One'),
          Artist(id: 'art-new', name: 'Added Credit Artist'),
        ];
        service.artistTracks = {
          'art-1': const [track1, track2],
          'art-new': const [track2],
        };

        final nowPlaying = tester.widget<NowPlayingView>(
          find.byType(NowPlayingView, skipOffstage: false),
        );
        nowPlaying.onTrackArtistsUpdatedWithIds!(<String>{'art-1'});
        await tester.pump();

        // Type and immediately submit a search query, then clear it while credit refresh is in flight
        final headerBar = tester.widget<LyraHeaderBar>(
          find.byType(LyraHeaderBar),
        );
        headerBar.searchController.text = 'Track';
        headerBar.onSearchSubmitted!('Track');
        await tester.pumpAndSettle();
        headerBar.searchController.text = '';
        headerBar.onSearchSubmitted!('');
        await tester.pumpAndSettle();

        // Now complete the in-flight credit refresh
        creditTracksCompleter.complete(const [track1, track2]);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Artists').first);
        await tester.pumpAndSettle();

        final artistsView = tester.widget<ArtistsView>(
          find.byType(ArtistsView),
        );
        expect(
          artistsView.artists.map((a) => a.id).toList(),
          containsAll(<String>['art-1', 'art-new']),
        );

        await tester.tap(find.text('Artist One').first);
        await tester.pumpAndSettle();
        final detail = tester.widget<ArtistDetailView>(
          find.byType(ArtistDetailView),
        );
        expect(
          detail.tracks.map((t) => t.id).toList(),
          equals(<String>['trk-1', 'trk-2']),
        );
      },
    );

    testWidgets(
      'R2-AS3: filtered refreshCatalogCaches on projected CoreMusicService hydrates catalog albums, version counts, and tag counts',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final projectedService = _FakeProjectedMusicService(stubBridge);
        const tag1 = Tag(id: 'tag-1', name: 'Lossless', category: 'general');
        const oldTrack = Track(
          id: 'trk-old',
          pcmHash: 'pcm-old',
          title: 'MatchMe Old',
          artistName: 'Old Artist',
          albumTitle: 'Old Album',
          durationMs: 120000,
        );
        projectedService.tags = const [tag1];
        projectedService.tracks = const [oldTrack];
        projectedService.albums = const [
          Album(id: 'alb-old', title: 'Old Album'),
        ];
        projectedService.artists = const [
          Artist(id: 'art-old', name: 'Old Artist'),
        ];
        projectedService.projections = const [
          LibraryTrackItem(
            track: oldTrack,
            albumId: 'alb-old',
            versionCount: 2,
            artists: [
              LibraryTrackArtistCredit(artistId: 'art-old', name: 'Old Artist'),
            ],
            tagIds: ['tag-1'],
          ),
        ];

        final parser = LlmMetadataParserService();
        final aiSettings = AiAssistantSettingsController(parserService: parser);
        addTearDown(() {
          aiSettings.dispose();
          parser.dispose();
        });

        await tester.pumpWidget(
          _wrapAppShell(
            service: projectedService,
            aiSettingsController: aiSettings,
          ),
        );
        await tester.pumpAndSettle();

        // Enter active search filter 'MatchMe'
        final headerBar = tester.widget<LyraHeaderBar>(
          find.byType(LyraHeaderBar),
        );
        headerBar.searchController.text = 'MatchMe';
        headerBar.onSearchSubmitted!('MatchMe');
        await tester.pumpAndSettle();

        // Mutate backend: prune oldTrack, add non-matching hiddenTrack AND a search-matching album
        // whose second sibling track does not match the active search query.
        const hiddenTrack = Track(
          id: 'trk-hidden',
          pcmHash: 'pcm-hidden',
          title: 'Hidden Symphony',
          artistName: 'Hidden Artist',
          albumTitle: 'Hidden Album',
          durationMs: 300000,
        );
        const matchTrack1 = Track(
          id: 'trk-match-1',
          pcmHash: 'pcm-match-1',
          title: 'MatchMe Prelude',
          artistName: 'Match Artist',
          albumTitle: 'MatchMe Anthology',
          durationMs: 180000,
        );
        const matchSiblingTrack2 = Track(
          id: 'trk-match-2',
          pcmHash: 'pcm-match-2',
          title: 'Quiet Coda',
          artistName: 'Match Artist',
          albumTitle: 'Anthology',
          durationMs: 190000,
        );
        projectedService.tracks = const [
          hiddenTrack,
          matchTrack1,
          matchSiblingTrack2,
        ];
        projectedService.albums = const [
          Album(id: 'alb-hidden', title: 'Hidden Album'),
          Album(id: 'alb-match', title: 'MatchMe Anthology'),
        ];
        projectedService.artists = const [
          Artist(id: 'art-hidden', name: 'Hidden Artist'),
          Artist(id: 'art-match', name: 'Match Artist'),
        ];
        projectedService.projections = const [
          LibraryTrackItem(
            track: hiddenTrack,
            albumId: 'alb-hidden',
            versionCount: 3,
            artists: [
              LibraryTrackArtistCredit(
                artistId: 'art-hidden',
                name: 'Hidden Artist',
              ),
            ],
            tagIds: ['tag-1'],
          ),
          LibraryTrackItem(
            track: matchTrack1,
            albumId: 'alb-match',
            versionCount: 1,
            artists: [
              LibraryTrackArtistCredit(
                artistId: 'art-match',
                name: 'Match Artist',
              ),
            ],
          ),
          LibraryTrackItem(
            track: matchSiblingTrack2,
            albumId: 'alb-match',
            versionCount: 1,
            artists: [
              LibraryTrackArtistCredit(
                artistId: 'art-match',
                name: 'Match Artist',
              ),
            ],
          ),
        ];

        // Trigger filtered refreshCatalogCaches via ImportWorkspace.onBatchComplete
        await tester.tap(find.byKey(const Key('sidebar_nav_import')));
        await tester.pumpAndSettle();
        final workspace = tester.widget<ImportWorkspace>(
          find.byType(ImportWorkspace),
        );
        await workspace.onBatchComplete!(1);
        await tester.pumpAndSettle();

        // 0. While search filter is STILL active, AlbumsView must show unfiltered totalTracks=2 for alb-match
        await tester.tap(find.text('Albums').first);
        await tester.pumpAndSettle();
        final filteredAlbumsView = tester.widget<AlbumsView>(
          find.byType(AlbumsView),
        );
        expect(filteredAlbumsView.albums, hasLength(1));
        expect(filteredAlbumsView.albums.single.id, equals('alb-match'));
        expect(filteredAlbumsView.albums.single.totalTracks, equals(2));
        expect(filteredAlbumsView.albums.single.artist, equals('Match Artist'));

        // Clear search filter (restores directly from cached catalog)
        headerBar.searchController.text = '';
        headerBar.onSearchSubmitted!('');
        await tester.pumpAndSettle();

        // 1. TracksView versionCounts must reflect hiddenTrack=3 and drop pruned oldTrack
        await tester.tap(find.text('Tracks').first);
        await tester.pumpAndSettle();
        final tracksView = tester.widget<TracksView>(find.byType(TracksView));
        expect(tracksView.audioVersionCounts!['trk-hidden'], equals(3));
        expect(tracksView.audioVersionCounts!['pcm-hidden'], equals(3));
        expect(tracksView.audioVersionCounts!.containsKey('trk-old'), isFalse);

        // 2. AlbumsView must have inferred totalTracks=1 and artistName='Hidden Artist'
        await tester.tap(find.text('Albums').first);
        await tester.pumpAndSettle();
        final albumsView = tester.widget<AlbumsView>(find.byType(AlbumsView));
        expect(albumsView.albums, hasLength(2));
        final hiddenAlbum = albumsView.albums.firstWhere(
          (a) => a.id == 'alb-hidden',
        );
        expect(hiddenAlbum.totalTracks, equals(1));
        expect(hiddenAlbum.artist, equals('Hidden Artist'));

        // 3. TagsView must show accurate count=1 for tag-1 (not stale 0 or 2)
        await tester.tap(find.text('Tags').first);
        await tester.pumpAndSettle();
        final tagsView = tester.widget<TagsView>(find.byType(TagsView));
        expect(tagsView.tagTrackCounts['tag-1'], equals(1));
      },
    );
  });
}
