// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/widgets/lyra_badge.dart';
import 'package:ui/design_system/widgets/lyra_table.dart';
import 'package:ui/features/albums/albums_view.dart';
import 'package:ui/features/artists/artists_view.dart';
import 'package:ui/features/common/collection_detail_view.dart';
import 'package:ui/features/models/album.dart';
import 'package:ui/features/models/artist.dart';
import 'package:ui/features/models/playlist.dart';
import 'package:ui/features/models/tag.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/models/work.dart';
import 'package:ui/features/playlists/playlists_view.dart';
import 'package:ui/features/settings/services/preferences_service.dart';
import 'package:ui/features/settings/settings_view.dart';
import 'package:ui/features/tags/tags_view.dart';
import 'package:ui/features/tracks/tracks_view.dart';
import 'package:ui/features/works/works_view.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrapTest(Widget child, {Size? size}) {
  final tokens = LyraThemeTokens.dark();
  final themeModeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
  final app = ShadApp(
    themeMode: ThemeMode.dark,
    darkTheme: ShadThemeData(
      brightness: Brightness.dark,
      colorScheme: const ShadZincColorScheme.dark(),
    ),
    home: LyraDesignSystemScope(
      factory: const ShadcnFactory(),
      tokens: tokens,
      themeModeNotifier: themeModeNotifier,
      child: child,
    ),
  );
  if (size != null) {
    return SizedBox(width: size.width, height: size.height, child: app);
  }
  return app;
}

void main() {
  final sampleTracks = [
    const Track(
      id: 'trk-1',
      title: 'Clair de Lune',
      artistName: 'Claude Debussy',
      albumTitle: 'Suite bergamasque',
      durationMs: 302000,
      sampleRate: 96000,
      bitDepth: 24,
      format: 'FLAC',
      pcmHash: 'hash-1',
      recordingYear: 1905,
    ),
    const Track(
      id: 'trk-2',
      title: 'Gymnopedie No. 1',
      artistName: 'Erik Satie',
      albumTitle: 'Trois Gymnopedies',
      durationMs: 185000,
      sampleRate: 44100,
      bitDepth: 16,
      format: 'FLAC',
      pcmHash: 'hash-2',
      recordingYear: 1888,
    ),
  ];

  final sampleWorks = [
    const Work(
      id: 'wrk-1',
      title: 'Symphony No. 9 in D minor, Op. 125',
      composer: 'Ludwig van Beethoven',
      compositionStartYear: 1822,
      compositionEndYear: 1824,
      iswc: 'T-000.000.001-0',
    ),
    const Work(
      id: 'wrk-2',
      title: 'The Four Seasons',
      composer: 'Antonio Vivaldi',
      compositionStartYear: 1723,
    ),
  ];

  final sampleAlbums = [
    const Album(
      id: 'alb-1',
      title: 'Kind of Blue',
      artist: 'Miles Davis',
      year: 1959,
      trackCount: 5,
      format: 'FLAC',
    ),
    const Album(
      id: 'alb-2',
      title: 'A Love Supreme',
      artist: 'John Coltrane',
      year: 1965,
      trackCount: 4,
      format: 'DSD',
    ),
  ];

  final samplePlaylists = [
    const Playlist(
      id: 'pl-1',
      title: 'Late Night Jazz',
      description: 'Warm acoustic recordings',
      trackIds: ['trk-1', 'trk-2'],
    ),
    const Playlist(
      id: 'pl-2',
      title: 'Reference Masters',
      description: 'Hi-res test tracks',
      trackIds: ['trk-1'],
    ),
  ];

  final sampleArtists = [
    const Artist(id: 'art-1', name: 'Miles Davis', role: 'Trumpet'),
    const Artist(id: 'art-2', name: 'Bill Evans'),
  ];

  group('TracksView 3-way view mode & List mode fixes', () {
    testWidgets(
      'Resolution header and resolution pill badges are right-aligned in List mode',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prefs = InMemoryPreferencesService(
          trackViewMode: TrackListViewMode.list,
        );

        await tester.pumpWidget(
          _wrapTest(
            TracksView(
              tracks: sampleTracks,
              currentTrack: null,
              isPlaying: false,
              preferencesService: prefs,
              onTrackSelected: (_) {},
              onTogglePlay: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        final resolutionHeaderFinder = find.descendant(
          of: find.byKey(const Key('tracks_table_header')),
          matching: find.text('Resolution'),
        );
        expect(resolutionHeaderFinder, findsOneWidget);

        final badgeFinder = find.byType(LyraBadge);
        expect(badgeFinder, findsNWidgets(2));

        final headerRight = tester.getTopRight(resolutionHeaderFinder).dx;
        final badge1Right = tester.getTopRight(badgeFinder.at(0)).dx;
        final badge2Right = tester.getTopRight(badgeFinder.at(1)).dx;

        expect(
          (headerRight - badge1Right).abs(),
          lessThanOrEqualTo(1.0),
          reason:
              'Resolution header ($headerRight) and first badge ($badge1Right) should share right alignment',
        );
        expect(
          (headerRight - badge2Right).abs(),
          lessThanOrEqualTo(1.0),
          reason:
              'Resolution header ($headerRight) and second badge ($badge2Right) should share right alignment',
        );
      },
    );

    testWidgets(
      'Switching directly from Detail (horizontally scrollable) to List keeps header right-click column menu working',
      (tester) async {
        tester.view.physicalSize = const Size(800, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prefs = InMemoryPreferencesService(
          trackViewMode: TrackListViewMode.detail,
          trackColumnWidths: const {'title': 600.0, 'album': 400.0},
        );

        await tester.pumpWidget(
          _wrapTest(
            TracksView(
              tracks: sampleTracks,
              currentTrack: null,
              isPlaying: false,
              preferencesService: prefs,
              onTrackSelected: (_) {},
              onTogglePlay: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch directly Detail -> List (without going through Card)
        await tester.tap(find.byKey(const Key('tracks_view_mode_list')));
        await tester.pumpAndSettle();

        // Right-click the List table header
        final headerCenter = tester.getCenter(
          find.byKey(const Key('tracks_table_header')),
        );
        final gesture = await tester.startGesture(
          headerCenter,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await gesture.up();
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('tracks_columns_window')), findsOneWidget);

        // Close and switch directly List -> Detail, verify right-click still works
        await tester.tap(find.byKey(const Key('tracks_columns_close_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('tracks_view_mode_detail')));
        await tester.pumpAndSettle();

        final detailHeaderCenter = tester.getCenter(
          find.byKey(const Key('tracks_table_header')),
        );
        final gesture2 = await tester.startGesture(
          detailHeaderCenter,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await gesture2.up();
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('tracks_columns_window')), findsOneWidget);
      },
    );

    testWidgets(
      'List mode has its own independent column selector without mutating Detail columns',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prefs = InMemoryPreferencesService(
          trackViewMode: TrackListViewMode.list,
        );

        await tester.pumpWidget(
          _wrapTest(
            TracksView(
              tracks: sampleTracks,
              currentTrack: null,
              isPlaying: false,
              preferencesService: prefs,
              onTrackSelected: (_) {},
              onTogglePlay: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Initially Resolution badge is visible and Year (1905) is not in subtitle
        expect(find.byType(LyraBadge), findsNWidgets(2));
        expect(find.textContaining('1905'), findsNothing);

        // Right-click the List header to open List mode's column menu
        final headerCenter = tester.getCenter(
          find.byKey(const Key('tracks_table_header')),
        );
        final gesture = await tester.startGesture(
          headerCenter,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await gesture.up();
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('tracks_columns_window')), findsOneWidget);

        // Toggle Resolution OFF and Year ON in List mode
        await tester.tap(
          find.byKey(const Key('track_col_checkbox_resolution')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('track_col_checkbox_year')));
        await tester.pumpAndSettle();

        // List mode should immediately hide Resolution badges and display Year
        expect(find.byType(LyraBadge), findsNothing);
        expect(find.textContaining('1905'), findsOneWidget);

        // Verify persistence: List columns updated, Detail columns untouched
        expect(prefs.getTrackListVisibleColumns(), isNotNull);
        expect(
          prefs.getTrackListVisibleColumns()!.contains('resolution'),
          isFalse,
        );
        expect(prefs.getTrackListVisibleColumns()!.contains('year'), isTrue);
        expect(prefs.getTrackVisibleColumns(), isNull);

        // Close overlay and switch to Detail mode
        await tester.tap(find.byKey(const Key('tracks_columns_close_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('tracks_view_mode_detail')));
        await tester.pumpAndSettle();

        // Detail mode still has Resolution visible and Year hidden
        expect(find.byType(LyraBadge), findsNWidgets(2));
        expect(find.text('1905'), findsNothing);
      },
    );

    testWidgets(
      'TracksView 3-way header toggle switches between Detail, List, and Card modes',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prefs = InMemoryPreferencesService();
        Track? playedTrack;

        await tester.pumpWidget(
          _wrapTest(
            TracksView(
              tracks: sampleTracks,
              currentTrack: null,
              isPlaying: false,
              preferencesService: prefs,
              onTrackSelected: (t) => playedTrack = t,
              onTogglePlay: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('tracks_view_mode_toggle')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('tracks_card_grid')), findsNothing);

        // Switch to Card mode
        await tester.tap(find.byKey(const Key('tracks_view_mode_card')));
        await tester.pumpAndSettle();

        expect(prefs.trackViewMode, TrackListViewMode.card);
        expect(find.byKey(const Key('tracks_card_grid')), findsOneWidget);
        expect(find.byKey(const Key('tracks_table_header')), findsNothing);

        // Double-tap a track card plays it
        final firstCard = find.byKey(const ValueKey('track_card_trk-1'));
        expect(firstCard, findsOneWidget);
        await tester.tap(firstCard);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(firstCard);
        await tester.pumpAndSettle();
        expect(playedTrack?.id, 'trk-1');

        // Switch to List mode
        await tester.tap(find.byKey(const Key('tracks_view_mode_list')));
        await tester.pumpAndSettle();
        expect(prefs.trackViewMode, TrackListViewMode.list);
        expect(find.byKey(const Key('tracks_card_grid')), findsNothing);
        expect(find.byKey(const Key('tracks_table_header')), findsOneWidget);
      },
    );
  });

  group(
    'WorksView, AlbumsView, PlaylistsView, ArtistsView List/Card switching',
    () {
      testWidgets('WorksView switches between List (table) and Card grid', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prefs = InMemoryPreferencesService();
        Work? selectedWork;

        await tester.pumpWidget(
          _wrapTest(
            WorksView(
              works: sampleWorks,
              preferencesService: prefs,
              onWorkSelected: (w) => selectedWork = w,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Default is List (table)
        expect(find.byType(LyraTable), findsOneWidget);
        expect(find.byKey(const Key('works_card_grid')), findsNothing);

        // Switch to Card
        await tester.tap(find.byKey(const Key('works_view_mode_card')));
        await tester.pumpAndSettle();

        expect(prefs.worksViewMode, LibraryViewMode.card);
        expect(find.byKey(const Key('works_card_grid')), findsOneWidget);
        expect(find.byType(LyraTable), findsNothing);

        await tester.tap(find.byKey(const ValueKey('work_card_wrk-1')));
        await tester.pumpAndSettle();
        expect(selectedWork?.id, 'wrk-1');
      });

      testWidgets(
        'AlbumsView switches between Card grid and List view without narrow overflow',
        (tester) async {
          tester.view.physicalSize = const Size(420, 720);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final prefs = InMemoryPreferencesService();
          Album? selectedAlbum;

          await tester.pumpWidget(
            _wrapTest(
              AlbumsView(
                albums: sampleAlbums,
                preferencesService: prefs,
                onAlbumSelected: (a) => selectedAlbum = a,
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Default is Card
          expect(find.byKey(const Key('albums_card_grid')), findsOneWidget);
          expect(find.byKey(const Key('albums_list_view')), findsNothing);

          // Switch to List
          await tester.tap(find.byKey(const Key('albums_view_mode_list')));
          await tester.pumpAndSettle();

          expect(prefs.albumsViewMode, LibraryViewMode.list);
          expect(find.byKey(const Key('albums_list_view')), findsOneWidget);
          expect(find.byKey(const Key('albums_card_grid')), findsNothing);
          expect(tester.takeException(), isNull);

          await tester.tap(find.byKey(const ValueKey('album_row_alb-1')));
          await tester.pumpAndSettle();
          expect(selectedAlbum?.id, 'alb-1');
        },
      );

      testWidgets('PlaylistsView switches between Card grid and List view', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(1024, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prefs = InMemoryPreferencesService();
        Playlist? selectedPlaylist;

        await tester.pumpWidget(
          _wrapTest(
            PlaylistsView(
              playlists: samplePlaylists,
              preferencesService: prefs,
              onPlaylistSelected: (p) => selectedPlaylist = p,
              onNewPlaylist: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('playlists_card_grid')), findsOneWidget);

        await tester.tap(find.byKey(const Key('playlists_view_mode_list')));
        await tester.pumpAndSettle();

        expect(prefs.playlistsViewMode, LibraryViewMode.list);
        expect(find.byKey(const Key('playlists_list_view')), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('playlist_row_pl-1')));
        await tester.pumpAndSettle();
        expect(selectedPlaylist?.id, 'pl-1');
      });

      testWidgets('ArtistsView switches between Card grid and List view', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(1024, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prefs = InMemoryPreferencesService();
        Artist? selectedArtist;

        await tester.pumpWidget(
          _wrapTest(
            ArtistsView(
              artists: sampleArtists,
              preferencesService: prefs,
              onArtistSelected: (a) => selectedArtist = a,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('artists_card_grid')), findsOneWidget);

        await tester.tap(find.byKey(const Key('artists_view_mode_list')));
        await tester.pumpAndSettle();

        expect(prefs.artistsViewMode, LibraryViewMode.list);
        expect(find.byKey(const Key('artists_list_view')), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('artist_row_art-1')));
        await tester.pumpAndSettle();
        expect(selectedArtist?.id, 'art-1');

        // Verify Ctrl+A multi-selection works in List view too
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyA);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyA);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(find.textContaining('2 selected'), findsOneWidget);
      });
    },
  );

  group(
    'SharedPreferencesService view mode & track list column persistence',
    () {
      test(
        'persists and restores all library view modes and track list columns',
        () async {
          SharedPreferences.setMockInitialValues({});
          final sp = await SharedPreferences.getInstance();
          final prefs = SharedPreferencesService(sp);

          expect(prefs.worksViewMode, LibraryViewMode.list);
          expect(prefs.albumsViewMode, LibraryViewMode.card);
          expect(prefs.playlistsViewMode, LibraryViewMode.card);
          expect(prefs.artistsViewMode, LibraryViewMode.card);

          await prefs.setTrackViewMode(TrackListViewMode.card);
          await prefs.setWorksViewMode(LibraryViewMode.card);
          await prefs.setAlbumsViewMode(LibraryViewMode.list);
          await prefs.setPlaylistsViewMode(LibraryViewMode.list);
          await prefs.setArtistsViewMode(LibraryViewMode.list);
          await prefs.setTrackListColumnOrder(['cover', 'index', 'title']);
          await prefs.setTrackListVisibleColumns({'title', 'cover', 'year'});
          await prefs.setAlbumColumnOrder(['year', 'title', 'artist']);
          await prefs.setAlbumVisibleColumns({'title', 'year'});
          await prefs.setArtistColumnOrder(['role', 'name']);
          await prefs.setArtistVisibleColumns({'name', 'musicbrainzId'});
          await prefs.setPlaylistListColumnOrder(['tracks', 'title']);
          await prefs.setPlaylistListVisibleColumns({'title', 'tracks'});

          final reloaded = SharedPreferencesService(sp);
          expect(reloaded.trackViewMode, TrackListViewMode.card);
          expect(reloaded.worksViewMode, LibraryViewMode.card);
          expect(reloaded.albumsViewMode, LibraryViewMode.list);
          expect(reloaded.playlistsViewMode, LibraryViewMode.list);
          expect(reloaded.artistsViewMode, LibraryViewMode.list);
          expect(reloaded.getTrackListColumnOrder(), [
            'cover',
            'index',
            'title',
          ]);
          expect(reloaded.getTrackListVisibleColumns(), {
            'title',
            'cover',
            'year',
          });
          expect(reloaded.getAlbumColumnOrder(), ['year', 'title', 'artist']);
          expect(reloaded.getAlbumVisibleColumns(), {'title', 'year'});
          expect(reloaded.getArtistColumnOrder(), ['role', 'name']);
          expect(reloaded.getArtistVisibleColumns(), {'name', 'musicbrainzId'});
          expect(reloaded.getPlaylistListColumnOrder(), ['tracks', 'title']);
          expect(reloaded.getPlaylistListVisibleColumns(), {'title', 'tracks'});

          await reloaded.resetTableColumns();
          expect(reloaded.getTrackListColumnOrder(), isNull);
          expect(reloaded.getTrackListVisibleColumns(), isNull);
          expect(reloaded.getAlbumColumnOrder(), isNull);
          expect(reloaded.getAlbumVisibleColumns(), isNull);
          expect(reloaded.getArtistColumnOrder(), isNull);
          expect(reloaded.getArtistVisibleColumns(), isNull);
          expect(reloaded.getPlaylistListColumnOrder(), isNull);
          expect(reloaded.getPlaylistListVisibleColumns(), isNull);
        },
      );
    },
  );

  group('Audit remediation regression tests', () {
    testWidgets(
      'SettingsView Views & Layout in Tracks List mode reads, edits, and resets TrackList columns independently',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prefs = InMemoryPreferencesService(
          trackViewMode: TrackListViewMode.list,
          trackListVisibleColumns: {'title', 'year'},
        );

        await tester.pumpWidget(
          _wrapTest(SettingsView(preferencesService: prefs)),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Views & Layout'));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('settings_views_reset_columns_button')),
        );
        await tester.pumpAndSettle();

        final resetListCols = prefs.getTrackListVisibleColumns();
        expect(resetListCols, isNotNull);
        expect(resetListCols!.contains('resolution'), isTrue);
        expect(resetListCols.contains('year'), isFalse);
        expect(prefs.getTrackVisibleColumns(), isNull);
      },
    );

    testWidgets(
      'WorksView Card grid renders without vertical RenderFlex overflow on narrow viewport at 1.5x text scale',
      (tester) async {
        tester.view.physicalSize = const Size(360, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prefs = InMemoryPreferencesService(
          worksViewMode: LibraryViewMode.card,
        );

        await tester.pumpWidget(
          _wrapTest(
            MediaQuery(
              data: const MediaQueryData(
                size: Size(360, 720),
                textScaler: TextScaler.linear(1.5),
              ),
              child: WorksView(works: sampleWorks, preferencesService: prefs),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('works_card_grid')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'TracksView Card floating playback button toggles play/pause for currentTrack instead of restarting',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        int toggleCount = 0;
        int selectCount = 0;
        final prefs = InMemoryPreferencesService(
          trackViewMode: TrackListViewMode.card,
        );

        await tester.pumpWidget(
          _wrapTest(
            TracksView(
              tracks: sampleTracks,
              currentTrack: sampleTracks.first,
              isPlaying: true,
              preferencesService: prefs,
              onTrackSelected: (_) => selectCount++,
              onTogglePlay: () => toggleCount++,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final playPauseBtn = find.byKey(
          const ValueKey('track_card_play_btn_trk-1'),
        );
        expect(playPauseBtn, findsOneWidget);
        await tester.tap(playPauseBtn);
        await tester.pumpAndSettle();

        expect(toggleCount, 1);
        expect(selectCount, 0);
      },
    );

    testWidgets(
      'TracksView Card quality badge stays bounded inside card on narrow viewport',
      (tester) async {
        tester.view.physicalSize = const Size(360, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prefs = InMemoryPreferencesService(
          trackViewMode: TrackListViewMode.card,
        );

        await tester.pumpWidget(
          _wrapTest(
            TracksView(
              tracks: sampleTracks,
              currentTrack: null,
              isPlaying: false,
              audioVersionCounts: const {'trk-1': 3},
              preferencesService: prefs,
              onTrackSelected: (_) {},
              onTogglePlay: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        final cardRect = tester.getRect(
          find.byKey(const ValueKey('track_card_trk-1')),
        );
        final badgeRect = tester.getRect(
          find
              .descendant(
                of: find.byKey(const ValueKey('track_card_trk-1')),
                matching: find.byType(LyraBadge),
              )
              .first,
        );

        expect(badgeRect.left, greaterThanOrEqualTo(cardRect.left));
        expect(badgeRect.right, lessThanOrEqualTo(cardRect.right));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'LibraryViewModeToggle segments are keyboard focusable and activatable via Enter',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prefs = InMemoryPreferencesService();
        await tester.pumpWidget(
          _wrapTest(
            ArtistsView(artists: sampleArtists, preferencesService: prefs),
          ),
        );
        await tester.pumpAndSettle();

        final listBtn = find.byKey(const Key('artists_view_mode_list'));
        final detectorFinder = find.descendant(
          of: listBtn,
          matching: find.byType(FocusableActionDetector),
        );
        expect(detectorFinder, findsOneWidget);

        final focusNode = tester
            .widget<FocusableActionDetector>(detectorFinder)
            .focusNode;
        expect(focusNode, isNotNull);
        focusNode!.requestFocus();
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(prefs.artistsViewMode, LibraryViewMode.list);
      },
    );

    testWidgets(
      'AlbumsView omits format in Card/List, shows numeric track count in List, and supports right-click column selection',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prefs = InMemoryPreferencesService(
          albumsViewMode: LibraryViewMode.card,
        );

        await tester.pumpWidget(
          _wrapTest(
            AlbumsView(albums: sampleAlbums, preferencesService: prefs),
          ),
        );
        await tester.pumpAndSettle();

        // Format badge must not appear in Card view
        expect(find.text('FLAC'), findsNothing);
        expect(find.text('DSD'), findsNothing);

        // Switch to List view
        await tester.tap(find.byKey(const Key('albums_view_mode_list')));
        await tester.pumpAndSettle();

        // Format column and badges must not appear in List view
        expect(find.text('Format'), findsNothing);
        expect(find.text('FLAC'), findsNothing);
        expect(find.text('DSD'), findsNothing);

        // Track count must be numeric only (no "tracks" suffix)
        expect(find.text('5'), findsOneWidget);
        expect(find.text('4'), findsOneWidget);
        expect(find.text('5 tracks'), findsNothing);
        expect(find.text('4 tracks'), findsNothing);

        // Right-click Albums table header opens column customization window
        final headerCenter = tester.getCenter(
          find.byKey(const Key('albums_table_header')),
        );
        final gesture = await tester.startGesture(
          headerCenter,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await gesture.up();
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('albums_columns_window')), findsOneWidget);

        // Toggle Year column off
        await tester.tap(find.byKey(const Key('album_col_checkbox_year')));
        await tester.pumpAndSettle();
        expect(find.text('1959'), findsNothing);
      },
    );

    testWidgets('ArtistsView List mode supports right-click column selection', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1024, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final prefs = InMemoryPreferencesService(
        artistsViewMode: LibraryViewMode.list,
      );
      const richArtists = [
        Artist(
          id: 'art-1',
          name: 'Miles Davis',
          role: 'Trumpet',
          musicbrainzId: 'mb-miles-1',
        ),
      ];

      await tester.pumpWidget(
        _wrapTest(ArtistsView(artists: richArtists, preferencesService: prefs)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Trumpet'), findsOneWidget);
      expect(find.text('mb-miles-1'), findsNothing);

      // Right-click Artists table header opens column customization window
      final headerCenter = tester.getCenter(
        find.byKey(const Key('artists_table_header')),
      );
      final gesture = await tester.startGesture(
        headerCenter,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('artists_columns_window')), findsOneWidget);

      // Toggle Role off and MusicBrainz ID on
      await tester.tap(find.byKey(const Key('artist_col_checkbox_role')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('artist_col_checkbox_musicbrainzId')),
      );
      await tester.pumpAndSettle();

      expect(find.text('Trumpet'), findsNothing);
      expect(find.text('mb-miles-1'), findsOneWidget);
    });

    testWidgets(
      'TagsView cards do not render inline trash delete icon buttons',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const tags = [
          Tag(id: 'tag-1', name: 'Jazz', category: 'genre'),
          Tag(id: 'tag-2', name: 'Master', category: 'quality'),
        ];

        await tester.pumpWidget(
          _wrapTest(
            TagsView(
              tags: tags,
              tagTrackCounts: const {'tag-1': 3, 'tag-2': 1},
              onDeleteTag: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byIcon(LucideIcons.trash2), findsNothing);
      },
    );

    testWidgets(
      'Detail mode column edits do not pollute Tracks List mode columns',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prefs = InMemoryPreferencesService(
          trackViewMode: TrackListViewMode.detail,
        );

        await tester.pumpWidget(
          _wrapTest(
            TracksView(
              tracks: sampleTracks,
              currentTrack: null,
              isPlaying: false,
              preferencesService: prefs,
              onTrackSelected: (_) {},
              onTogglePlay: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Mutate Detail columns only (enable Year, hide Resolution)
        await prefs.setTrackVisibleColumns({'title', 'year'});
        await tester.pumpAndSettle();

        // Switch to List mode: List mode must remain at defaults (Resolution visible, Year hidden)
        await tester.tap(find.byKey(const Key('tracks_view_mode_list')));
        await tester.pumpAndSettle();

        expect(find.byType(LyraBadge), findsNWidgets(2));
        expect(find.textContaining('1905'), findsNothing);
      },
    );

    testWidgets(
      'Pressing Enter on focused TrackViewModeToggle activates toggle instead of playing selected track',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        int playCount = 0;
        final prefs = InMemoryPreferencesService(
          trackViewMode: TrackListViewMode.detail,
        );

        await tester.pumpWidget(
          _wrapTest(
            TracksView(
              tracks: sampleTracks,
              currentTrack: null,
              isPlaying: false,
              preferencesService: prefs,
              onTrackSelected: (_) => playCount++,
              onTogglePlay: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Single-click first track to select it
        await tester.tap(find.text('Clair de Lune'));
        await tester.pumpAndSettle();

        // Focus Card mode segment button and press Enter
        final cardBtn = find.byKey(const Key('tracks_view_mode_card'));
        final detectorFinder = find.descendant(
          of: cardBtn,
          matching: find.byType(FocusableActionDetector),
        );
        tester
            .widget<FocusableActionDetector>(detectorFinder)
            .focusNode!
            .requestFocus();
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(prefs.trackViewMode, TrackListViewMode.card);
        expect(playCount, 0);
      },
    );

    testWidgets(
      'SettingsView List mode reset preserves Detail trackColumnWidths and Card mode hides table column controls',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prefs = InMemoryPreferencesService(
          trackViewMode: TrackListViewMode.list,
          trackListVisibleColumns: {'title', 'year'},
          trackColumnWidths: const {'title': 320.0},
        );

        await tester.pumpWidget(
          _wrapTest(SettingsView(preferencesService: prefs)),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Views & Layout'));
        await tester.pumpAndSettle();

        // Reset in List mode must preserve Detail mode's column widths
        await tester.tap(
          find.byKey(const Key('settings_views_reset_columns_button')),
        );
        await tester.pumpAndSettle();
        expect(prefs.trackColumnWidths, const {'title': 320.0});

        // Switch Tracks Library to Card mode in Settings -> table header/columns controls hidden
        await tester.tap(find.byKey(const Key('settings_view_mode_card')));
        await tester.pumpAndSettle();
        expect(find.text('Show Header Bar'), findsNothing);
        expect(
          find.byKey(const Key('settings_views_reset_columns_button')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'Right-clicking tracks_view_header while empty does not latch columns overlay when tracks populate',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prefs = InMemoryPreferencesService(
          trackViewMode: TrackListViewMode.detail,
        );

        await tester.pumpWidget(
          _wrapTest(
            TracksView(
              tracks: const [],
              currentTrack: null,
              isPlaying: false,
              preferencesService: prefs,
              onFilterQueryChanged: (_) {},
              onTrackSelected: (_) {},
              onTogglePlay: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        final headerCenter = tester.getCenter(
          find.byKey(const Key('tracks_view_header')),
        );
        final gesture = await tester.startGesture(
          headerCenter,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await gesture.up();
        await tester.pumpAndSettle();

        // Now populate tracks: columns window must NOT spontaneously appear
        await tester.pumpWidget(
          _wrapTest(
            TracksView(
              tracks: sampleTracks,
              currentTrack: null,
              isPlaying: false,
              preferencesService: prefs,
              onFilterQueryChanged: (_) {},
              onTrackSelected: (_) {},
              onTogglePlay: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('tracks_columns_window')), findsNothing);
      },
    );

    testWidgets(
      'AlbumsView keeps horizontal gap when right-aligned Year column is reordered before Album title, and Escape closes overlay without clearing selection',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prefs = InMemoryPreferencesService(
          albumsViewMode: LibraryViewMode.list,
          albumColumnOrder: const ['year', 'title', 'artist', 'tracks'],
          albumVisibleColumns: const {'year', 'title', 'artist', 'tracks'},
        );

        await tester.pumpWidget(
          _wrapTest(
            AlbumsView(albums: sampleAlbums, preferencesService: prefs),
          ),
        );
        await tester.pumpAndSettle();

        final yearRight = tester.getTopRight(find.text('1959')).dx;
        final titleLeft = tester.getTopLeft(find.text('Kind of Blue')).dx;
        expect(
          titleLeft - yearRight,
          greaterThanOrEqualTo(11.0),
          reason: 'Expected >= 12px gap between reordered Year and Album title',
        );

        // Select two albums via Ctrl+A so selection + batch toolbar are active
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyA);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyA);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(find.textContaining('2 selected'), findsOneWidget);

        // Open columns overlay via right-click on header
        final headerCenter = tester.getCenter(
          find.byKey(const Key('albums_table_header')),
        );
        final gesture = await tester.startGesture(
          headerCenter,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await gesture.up();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('albums_columns_window')), findsOneWidget);

        // Press Escape: should close overlay while keeping the 2-album selection intact
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('albums_columns_window')), findsNothing);
        expect(find.textContaining('2 selected'), findsOneWidget);
      },
    );

    testWidgets(
      'PlaylistsView List mode supports right-click column selection and numeric track count',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prefs = InMemoryPreferencesService(
          playlistsViewMode: LibraryViewMode.list,
        );

        await tester.pumpWidget(
          _wrapTest(
            PlaylistsView(
              playlists: samplePlaylists,
              preferencesService: prefs,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('2'), findsOneWidget);
        expect(find.text('2 tracks'), findsNothing);
        expect(find.text('Warm acoustic recordings'), findsOneWidget);

        final headerCenter = tester.getCenter(
          find.byKey(const Key('playlists_table_header')),
        );
        final gesture = await tester.startGesture(
          headerCenter,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await gesture.up();
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('playlists_columns_window')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('playlist_col_checkbox_description')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Warm acoustic recordings'), findsNothing);
        expect(
          prefs.getPlaylistListVisibleColumns()!.contains('description'),
          isFalse,
        );
      },
    );

    testWidgets(
      'Transitioning TracksView with open columns overlay to empty tracks or controlled Card mode does not throw during build and does not latch overlay',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prefs = InMemoryPreferencesService(
          trackViewMode: TrackListViewMode.detail,
        );

        await tester.pumpWidget(
          _wrapTest(
            TracksView(
              tracks: sampleTracks,
              currentTrack: null,
              isPlaying: false,
              viewMode: TrackListViewMode.detail,
              preferencesService: prefs,
              onFilterQueryChanged: (_) {},
              onTrackSelected: (_) {},
              onTogglePlay: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open the columns overlay
        final headerCenter = tester.getCenter(
          find.byKey(const Key('tracks_table_header')),
        );
        final gesture = await tester.startGesture(
          headerCenter,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await gesture.up();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('tracks_columns_window')), findsOneWidget);

        // Rebuild with empty tracks while overlay is open: must NOT throw in didUpdateWidget
        await tester.pumpWidget(
          _wrapTest(
            TracksView(
              tracks: const [],
              currentTrack: null,
              isPlaying: false,
              viewMode: TrackListViewMode.detail,
              preferencesService: prefs,
              onFilterQueryChanged: (_) {},
              onTrackSelected: (_) {},
              onTogglePlay: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Repopulate tracks: overlay must NOT spontaneously reappear
        await tester.pumpWidget(
          _wrapTest(
            TracksView(
              tracks: sampleTracks,
              currentTrack: null,
              isPlaying: false,
              viewMode: TrackListViewMode.detail,
              preferencesService: prefs,
              onFilterQueryChanged: (_) {},
              onTrackSelected: (_) {},
              onTogglePlay: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('tracks_columns_window')), findsNothing);
      },
    );

    testWidgets(
      'playlistViewMode and upNextViewMode reject Card mode and CollectionDetailView renders List rows consistently when passed Card mode',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          SharedPreferencesService.keyPlaylistViewMode: 'card',
          SharedPreferencesService.keyUpNextViewMode: 'card',
        });
        final sp = await SharedPreferences.getInstance();
        final prefs = SharedPreferencesService(sp);

        expect(prefs.playlistViewMode, TrackListViewMode.detail);
        expect(prefs.upNextViewMode, TrackListViewMode.list);

        await prefs.setPlaylistViewMode(TrackListViewMode.card);
        await prefs.setUpNextViewMode(TrackListViewMode.card);
        expect(prefs.playlistViewMode, TrackListViewMode.detail);
        expect(prefs.upNextViewMode, TrackListViewMode.list);

        final memPrefs = InMemoryPreferencesService(
          playlistViewMode: TrackListViewMode.card,
          upNextViewMode: TrackListViewMode.card,
        );
        expect(memPrefs.playlistViewMode, TrackListViewMode.detail);
        expect(memPrefs.upNextViewMode, TrackListViewMode.list);

        tester.view.physicalSize = const Size(800, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _wrapTest(
            CollectionDetailView(
              entityId: 'col-1',
              keyPrefix: 'test_col',
              backLabel: 'Back',
              eyebrowLabel: 'COLLECTION',
              title: 'Test Collection',
              subtitle: 'Subtitle',
              artworkIcon: LucideIcons.disc,
              defaultVisibleColumns: TrackColumn.defaultVisibleColumns,
              tracks: sampleTracks,
              onBack: () {},
              currentTrack: null,
              isPlaying: false,
              viewMode: TrackListViewMode.card,
              onTrackSelected: (_) {},
              onTogglePlay: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Non-detail viewMode in CollectionDetailView must consistently render List rows (Artist · Album subtitle)
        expect(
          find.textContaining('Claude Debussy · Suite bergamasque'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Escape and Ctrl+A still work in TracksView when TrackViewModeToggle holds keyboard focus',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prefs = InMemoryPreferencesService(
          trackViewMode: TrackListViewMode.detail,
        );

        await tester.pumpWidget(
          _wrapTest(
            TracksView(
              tracks: sampleTracks,
              currentTrack: null,
              isPlaying: false,
              preferencesService: prefs,
              onTrackSelected: (_) {},
              onTogglePlay: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Focus Card mode segment button
        final cardBtn = find.byKey(const Key('tracks_view_mode_card'));
        final detectorFinder = find.descendant(
          of: cardBtn,
          matching: find.byType(FocusableActionDetector),
        );
        tester
            .widget<FocusableActionDetector>(detectorFinder)
            .focusNode!
            .requestFocus();
        await tester.pumpAndSettle();

        // Ctrl+A should still select all tracks even while toggle button has focus
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyA);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyA);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(find.textContaining('2 selected'), findsOneWidget);

        // Escape should clear selection even while toggle button has focus
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.textContaining('2 selected'), findsNothing);
      },
    );

    testWidgets(
      'Standalone WorksView syncs column visibility with PreferencesService',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prefs = InMemoryPreferencesService();
        await tester.pumpWidget(
          _wrapTest(WorksView(works: sampleWorks, preferencesService: prefs)),
        );
        await tester.pumpAndSettle();

        final headerCenter = tester.getCenter(
          find.byKey(const Key('works_table_header')),
        );
        final gesture = await tester.startGesture(
          headerCenter,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await gesture.up();
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('work_col_checkbox_composer')));
        await tester.pumpAndSettle();

        expect(prefs.getWorkVisibleColumns(), isNotNull);
        expect(prefs.getWorkVisibleColumns()!.contains('composer'), isFalse);
      },
    );
  });
}
