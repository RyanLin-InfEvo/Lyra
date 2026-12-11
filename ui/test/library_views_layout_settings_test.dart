// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/features/albums/albums_view.dart';
import 'package:ui/features/artists/artists_view.dart';
import 'package:ui/features/models/album.dart';
import 'package:ui/features/models/artist.dart';
import 'package:ui/features/models/playlist.dart';
import 'package:ui/features/models/work.dart';
import 'package:ui/features/playlists/playlists_view.dart';
import 'package:ui/features/settings/services/preferences_service.dart';
import 'package:ui/features/settings/settings_view.dart';
import 'package:ui/features/settings/widgets/library_view_layout_preview.dart';
import 'package:ui/features/works/works_view.dart';

Widget _wrapTest(
  Widget child, {
  bool isDark = true,
  double textScale = 1.0,
  bool tickerEnabled = true,
}) {
  return _TestHarness(
    isDark: isDark,
    textScale: textScale,
    tickerEnabled: tickerEnabled,
    child: child,
  );
}

class _TestHarness extends StatefulWidget {
  final Widget child;
  final bool isDark;
  final double textScale;
  final bool tickerEnabled;

  const _TestHarness({
    required this.child,
    required this.isDark,
    required this.textScale,
    required this.tickerEnabled,
  });

  @override
  State<_TestHarness> createState() => _TestHarnessState();
}

class _TestHarnessState extends State<_TestHarness> {
  late final ValueNotifier<ThemeMode> _themeModeNotifier;

  @override
  void initState() {
    super.initState();
    _themeModeNotifier = ValueNotifier<ThemeMode>(
      widget.isDark ? ThemeMode.dark : ThemeMode.light,
    );
  }

  @override
  void dispose() {
    _themeModeNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.isDark
        ? LyraThemeTokens.dark()
        : LyraThemeTokens.light();
    return TickerMode(
      enabled: widget.tickerEnabled,
      child: ShadApp(
        themeMode: widget.isDark ? ThemeMode.dark : ThemeMode.light,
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
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(widget.textScale)),
            child: LyraDesignSystemScope(
              factory: const ShadcnFactory(),
              tokens: tokens,
              themeModeNotifier: _themeModeNotifier,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _openViewsAndLayout(
  WidgetTester tester,
  PreferencesService prefs, {
  Size size = const Size(1280, 800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(_wrapTest(SettingsView(preferencesService: prefs)));
  await tester.pumpAndSettle();

  await tester.tap(find.text('Views & Layout'));
  await tester.pumpAndSettle();
}

Future<void> _selectViewsTab(
  WidgetTester tester,
  ViewSettingsTarget target,
) async {
  final finder = find.byKey(ValueKey('settings_views_tab_${target.name}'));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  const sampleWorks = [
    Work(
      id: 'wrk-1',
      title: 'Symphony No. 9 in D minor, Op. 125',
      composer: 'Ludwig van Beethoven',
      compositionStartYear: 1822,
      compositionEndYear: 1824,
      iswc: 'T-000.000.001-0',
    ),
  ];

  const samplePlaylists = [
    Playlist(
      id: 'pl-1',
      title: 'Late Night Jazz',
      description: 'Warm acoustic recordings',
      trackIds: ['trk-1', 'trk-2'],
    ),
  ];

  const sampleAlbums = [
    Album(
      id: 'alb-1',
      title: 'Kind of Blue',
      artist: 'Miles Davis',
      year: 1959,
      trackCount: 5,
      format: 'FLAC',
    ),
  ];

  const sampleArtists = [
    Artist(id: 'art-1', name: 'Miles Davis', role: 'Trumpet'),
    Artist(id: 'art-2', name: 'Bill Evans'),
  ];

  group('Library show-header preferences persistence', () {
    test(
      'SharedPreferencesService defaults to true and persists round-trips',
      () async {
        SharedPreferences.setMockInitialValues({});
        final sp = await SharedPreferences.getInstance();
        final prefs = SharedPreferencesService(sp);

        expect(prefs.showWorksHeader, isTrue);
        expect(prefs.showPlaylistsHeader, isTrue);
        expect(prefs.showAlbumsHeader, isTrue);
        expect(prefs.showArtistsHeader, isTrue);
        expect(prefs.showArtistSplitHeader, isTrue);

        int notifications = 0;
        prefs.addListener(() => notifications++);

        await prefs.setShowWorksHeader(false);
        await prefs.setShowPlaylistsHeader(false);
        await prefs.setShowAlbumsHeader(false);
        await prefs.setShowArtistsHeader(false);
        await prefs.setShowArtistSplitHeader(false);

        expect(prefs.showWorksHeader, isFalse);
        expect(prefs.showPlaylistsHeader, isFalse);
        expect(prefs.showAlbumsHeader, isFalse);
        expect(prefs.showArtistsHeader, isFalse);
        expect(prefs.showArtistSplitHeader, isFalse);
        expect(notifications, 5);

        // Re-setting identical value notifies or preserves value without failing.
        final reloaded = SharedPreferencesService(sp);
        expect(reloaded.showWorksHeader, isFalse);
        expect(reloaded.showPlaylistsHeader, isFalse);
        expect(reloaded.showAlbumsHeader, isFalse);
        expect(reloaded.showArtistsHeader, isFalse);
        expect(reloaded.showArtistSplitHeader, isFalse);

        await reloaded.setShowWorksHeader(true);
        await reloaded.setShowArtistSplitHeader(true);
        expect(reloaded.showWorksHeader, isTrue);
        expect(reloaded.showArtistSplitHeader, isTrue);
        expect(reloaded.showArtistsHeader, isFalse);
      },
    );

    test(
      'SharedPreferencesService parses string and malformed header entries safely',
      () async {
        SharedPreferences.setMockInitialValues({
          SharedPreferencesService.keyShowWorksHeader: 'false',
          SharedPreferencesService.keyShowPlaylistsHeader: 'TRUE',
          SharedPreferencesService.keyShowAlbumsHeader: 'not-a-bool',
          SharedPreferencesService.keyShowArtistsHeader: 42,
          SharedPreferencesService.keyShowArtistSplitHeader: ' false ',
        });
        final sp = await SharedPreferences.getInstance();
        final prefs = SharedPreferencesService(sp);

        expect(prefs.showWorksHeader, isFalse);
        expect(prefs.showPlaylistsHeader, isTrue);
        expect(prefs.showAlbumsHeader, isTrue);
        expect(prefs.showArtistsHeader, isTrue);
        expect(prefs.showArtistSplitHeader, isFalse);
      },
    );

    test(
      'InMemoryPreferencesService honors initial values and updates independently',
      () async {
        final prefs = InMemoryPreferencesService(
          showWorksHeader: false,
          showPlaylistsHeader: true,
          showAlbumsHeader: false,
          showArtistsHeader: true,
          showArtistSplitHeader: false,
        );
        expect(prefs.showWorksHeader, isFalse);
        expect(prefs.showPlaylistsHeader, isTrue);
        expect(prefs.showAlbumsHeader, isFalse);
        expect(prefs.showArtistsHeader, isTrue);
        expect(prefs.showArtistSplitHeader, isFalse);

        int count = 0;
        prefs.addListener(() => count++);
        await prefs.setShowAlbumsHeader(true);
        await prefs.setShowArtistsHeader(false);
        expect(prefs.showAlbumsHeader, isTrue);
        expect(prefs.showArtistsHeader, isFalse);
        expect(prefs.showArtistSplitHeader, isFalse);
        expect(count, 2);
      },
    );
  });

  group(
    'Library views react to showHeader preferences and keep header menu accessible',
    () {
      testWidgets(
        'WorksView hides table header and opens columns menu via view header right-click',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 800);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final prefs = InMemoryPreferencesService(
            worksViewMode: LibraryViewMode.list,
          );
          await tester.pumpWidget(
            _wrapTest(WorksView(works: sampleWorks, preferencesService: prefs)),
          );
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('works_table_header')), findsOneWidget);

          await prefs.setShowWorksHeader(false);
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('works_table_header')), findsNothing);

          await tester.tap(
            find.byKey(const Key('works_view_header')),
            buttons: kSecondaryButton,
          );
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('works_columns_window')), findsOneWidget);

          // Controlled showHeader overrides preference.
          await tester.pumpWidget(
            _wrapTest(
              WorksView(
                works: sampleWorks,
                showHeader: true,
                preferencesService: prefs,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('works_table_header')), findsOneWidget);
        },
      );

      testWidgets(
        'PlaylistsView hides table header and opens columns menu via view header right-click',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 800);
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

          expect(
            find.byKey(const Key('playlists_table_header')),
            findsOneWidget,
          );

          await prefs.setShowPlaylistsHeader(false);
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('playlists_table_header')), findsNothing);

          await tester.tap(
            find.byKey(const Key('playlists_view_header')),
            buttons: kSecondaryButton,
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('playlists_columns_window')),
            findsOneWidget,
          );
        },
      );

      testWidgets(
        'AlbumsView hides table header and opens columns menu via view header right-click',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 800);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final prefs = InMemoryPreferencesService(
            albumsViewMode: LibraryViewMode.list,
          );
          await tester.pumpWidget(
            _wrapTest(
              AlbumsView(albums: sampleAlbums, preferencesService: prefs),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('albums_table_header')), findsOneWidget);

          await prefs.setShowAlbumsHeader(false);
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('albums_table_header')), findsNothing);

          await tester.tap(
            find.byKey(const Key('albums_view_header')),
            buttons: kSecondaryButton,
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('albums_columns_window')),
            findsOneWidget,
          );
        },
      );

      testWidgets(
        'ArtistsView controls list and split table headers independently with wide and narrow right-click access',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 800);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final prefs = InMemoryPreferencesService(
            artistsViewMode: ArtistViewMode.list,
            showArtistsHeader: false,
            showArtistSplitHeader: true,
          );
          await tester.pumpWidget(
            _wrapTest(
              ArtistsView(artists: sampleArtists, preferencesService: prefs),
            ),
          );
          await tester.pumpAndSettle();

          // List header hidden; view header right-click opens list columns window.
          expect(find.byKey(const Key('artists_table_header')), findsNothing);
          await tester.tap(
            find.byKey(const Key('artists_view_header')),
            buttons: kSecondaryButton,
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('artists_columns_window')),
            findsOneWidget,
          );

          // Switch to wide split: split header remains visible independently.
          await prefs.setArtistsViewMode(ArtistViewMode.split);
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('artists_split_table_header')),
            findsOneWidget,
          );

          // Hide split header in wide layout; view header right-click opens split menu.
          await prefs.setShowArtistSplitHeader(false);
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('artists_split_table_header')),
            findsNothing,
          );
          await tester.tap(
            find.byKey(const Key('artists_view_header')),
            buttons: kSecondaryButton,
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('artists_split_columns_window')),
            findsOneWidget,
          );

          // Close before narrowing and verify narrow split view header right-click.
          await tester.tap(
            find.byKey(const Key('artists_split_columns_close_button')),
          );
          await tester.pumpAndSettle();

          tester.view.physicalSize = const Size(520, 800);
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('artists_split_table_header')),
            findsNothing,
          );
          await tester.tap(
            find.byKey(const Key('artists_view_header')),
            buttons: kSecondaryButton,
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('artists_split_columns_window')),
            findsOneWidget,
          );
        },
      );
    },
  );

  group('SettingsView -> Views & Layout library targets', () {
    testWidgets(
      'renders all 7 tabs cleanly at desktop and narrow widths without overflow',
      (tester) async {
        final prefs = InMemoryPreferencesService();
        await _openViewsAndLayout(tester, prefs, size: const Size(1280, 800));

        for (final target in ViewSettingsTarget.values) {
          expect(
            find.byKey(ValueKey('settings_views_tab_${target.name}')),
            findsOneWidget,
          );
        }
        expect(tester.takeException(), isNull);

        tester.view.physicalSize = const Size(480, 800);
        await tester.pumpAndSettle();
        await _selectViewsTab(tester, ViewSettingsTarget.artists);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'configures Works, Playlists, and Albums mode, header bar, columns, and reset',
      (tester) async {
        final prefs = InMemoryPreferencesService(
          worksViewMode: LibraryViewMode.list,
          playlistsViewMode: LibraryViewMode.card,
          albumsViewMode: LibraryViewMode.card,
        );
        await prefs.setPlaylistVisibleColumns({'title', 'artist'});

        await _openViewsAndLayout(tester, prefs);

        // Works: starts in list mode with header visible.
        await _selectViewsTab(tester, ViewSettingsTarget.works);
        expect(
          find.byKey(const Key('library_preview_header_bar')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('works_show_header_switch')));
        await tester.pumpAndSettle();
        expect(prefs.showWorksHeader, isFalse);
        expect(
          find.byKey(const Key('library_preview_header_bar')),
          findsNothing,
        );

        await tester.tap(find.byKey(const Key('settings_view_mode_card')));
        await tester.pumpAndSettle();
        expect(prefs.worksViewMode, LibraryViewMode.card);
        expect(
          find.byKey(const Key('library_preview_card_grid')),
          findsOneWidget,
        );

        // Playlists: switch to list, toggle header + column, reset without altering Playlist Detail columns.
        await _selectViewsTab(tester, ViewSettingsTarget.playlists);
        expect(
          find.byKey(const Key('library_preview_card_grid')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('settings_view_mode_list')));
        await tester.pumpAndSettle();
        expect(prefs.playlistsViewMode, LibraryViewMode.list);

        await tester.tap(find.byKey(const Key('playlists_show_header_switch')));
        await tester.pumpAndSettle();
        expect(prefs.showPlaylistsHeader, isFalse);

        await tester.tap(
          find.byKey(const Key('settings_col_checkbox_createdAt')),
        );
        await tester.pumpAndSettle();
        expect(prefs.getPlaylistListVisibleColumns(), contains('createdAt'));
        expect(prefs.getPlaylistVisibleColumns(), {'title', 'artist'});

        await tester.tap(
          find.byKey(const Key('settings_views_reset_columns_button')),
        );
        await tester.pumpAndSettle();
        expect(
          prefs.getPlaylistListVisibleColumns(),
          PlaylistColumn.defaultVisibleColumns.map((c) => c.name).toSet(),
        );
        expect(prefs.getPlaylistVisibleColumns(), {'title', 'artist'});

        // Albums: switch to list and toggle header bar.
        await _selectViewsTab(tester, ViewSettingsTarget.albums);
        await tester.tap(find.byKey(const Key('settings_view_mode_list')));
        await tester.pumpAndSettle();
        expect(prefs.albumsViewMode, LibraryViewMode.list);

        await tester.tap(find.byKey(const Key('albums_show_header_switch')));
        await tester.pumpAndSettle();
        expect(prefs.showAlbumsHeader, isFalse);
        expect(
          find.byKey(const Key('library_preview_header_bar')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'configures Artists list and split mode headers, columns, sidebar width, reset, and external sync',
      (tester) async {
        final prefs = InMemoryPreferencesService(
          artistsViewMode: ArtistViewMode.card,
        );
        await _openViewsAndLayout(tester, prefs);
        await _selectViewsTab(tester, ViewSettingsTarget.artists);

        expect(
          find.byKey(const Key('library_preview_card_grid')),
          findsOneWidget,
        );

        // List mode.
        await tester.tap(find.byKey(const Key('settings_view_mode_list')));
        await tester.pumpAndSettle();
        expect(prefs.artistsViewMode, ArtistViewMode.list);
        expect(
          find.byKey(const Key('artists_split_pane_width_slider')),
          findsNothing,
        );

        await tester.tap(find.byKey(const Key('artists_show_header_switch')));
        await tester.pumpAndSettle();
        expect(prefs.showArtistsHeader, isFalse);
        expect(prefs.showArtistSplitHeader, isTrue);

        // Split mode keeps header bar and columns independent.
        await tester.tap(find.byKey(const Key('settings_view_mode_split')));
        await tester.pumpAndSettle();
        expect(prefs.artistsViewMode, ArtistViewMode.split);
        expect(
          find.byKey(const Key('library_preview_artist_split')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('library_preview_header_bar')),
          findsOneWidget,
        );
        expect(find.text('260 px'), findsOneWidget);

        await tester.tap(
          find.byKey(const Key('artists_split_show_header_switch')),
        );
        await tester.pumpAndSettle();
        expect(prefs.showArtistSplitHeader, isFalse);
        expect(
          find.byKey(const Key('library_preview_header_bar')),
          findsNothing,
        );

        // Enable 'role' in split mode without altering list visible columns.
        await prefs.setArtistVisibleColumns({'name', 'spotifyId'});
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('settings_col_checkbox_role')));
        await tester.pumpAndSettle();
        expect(prefs.getArtistSplitVisibleColumns(), contains('role'));
        expect(prefs.getArtistVisibleColumns(), {'name', 'spotifyId'});

        // Drag sidebar width slider and verify persisted update.
        final sliderFinder = find.byKey(
          const Key('artists_split_pane_width_slider'),
        );
        await tester.ensureVisible(sliderFinder);
        await tester.pumpAndSettle();
        await tester.timedDrag(
          sliderFinder,
          const Offset(80, 0),
          const Duration(milliseconds: 200),
        );
        await tester.pumpAndSettle();
        expect(
          prefs.artistSplitPaneWidth,
          isNot(PreferencesService.defaultArtistSplitPaneWidth),
        );

        // Reset split mode restores default split columns AND width without touching list columns.
        final resetFinder = find.byKey(
          const Key('settings_views_reset_columns_button'),
        );
        await tester.ensureVisible(resetFinder);
        await tester.pumpAndSettle();
        await tester.tap(resetFinder);
        await tester.pumpAndSettle();
        expect(
          prefs.getArtistSplitVisibleColumns(),
          ArtistColumn.defaultSplitVisibleColumns.map((c) => c.name).toSet(),
        );
        expect(
          prefs.artistSplitPaneWidth,
          PreferencesService.defaultArtistSplitPaneWidth,
        );
        expect(find.text('260 px'), findsOneWidget);
        expect(prefs.getArtistVisibleColumns(), {'name', 'spotifyId'});

        // External PreferencesService changes propagate into SettingsView.
        await prefs.setArtistSplitPaneWidth(340.0);
        await prefs.setShowArtistSplitHeader(true);
        await tester.pumpAndSettle();
        expect(find.text('340 px'), findsOneWidget);
        expect(
          find.byKey(const Key('library_preview_header_bar')),
          findsOneWidget,
        );
      },
    );
  });

  group('Round 2 audit regression tests', () {
    testWidgets(
      'LibraryViewLayoutPreviewCard renders narrow Artist Split, light mode, and scaled text without throwing or overflowing',
      (tester) async {
        for (final width in [0.0, 140.0, 180.0, 182.0, 420.0]) {
          for (final isDark in [true, false]) {
            final tokens = isDark
                ? LyraThemeTokens.dark()
                : LyraThemeTokens.light();
            await tester.pumpWidget(
              _wrapTest(
                Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: width,
                    child: LibraryViewLayoutPreviewCard(
                      target: ViewSettingsTarget.artists,
                      libraryViewMode: LibraryViewMode.list,
                      artistViewMode: ArtistViewMode.split,
                      showHeader: true,
                      artistSplitPaneWidth: 260.0,
                      workColumns: WorkColumn.values,
                      playlistColumns: PlaylistColumn.values,
                      albumColumns: AlbumColumn.values,
                      artistColumns: const [
                        ArtistColumn.avatar,
                        ArtistColumn.nameCol,
                      ],
                      tokens: tokens,
                    ),
                  ),
                ),
                isDark: isDark,
                textScale: 1.6,
              ),
            );
            await tester.pumpAndSettle();
            expect(
              tester.takeException(),
              isNull,
              reason: 'Unexpected exception at width=$width isDark=$isDark',
            );
          }
        }
      },
    );

    testWidgets(
      'Artists split width slider releases drag latch on pointer cancel and tab switch, and exposes accessible label/units',
      (tester) async {
        final prefs = InMemoryPreferencesService(
          artistsViewMode: ArtistViewMode.split,
        );
        await _openViewsAndLayout(tester, prefs);
        await _selectViewsTab(tester, ViewSettingsTarget.artists);

        final semanticsHandle = tester.ensureSemantics();
        try {
          final sliderFinder = find.byKey(
            const Key('artists_split_pane_width_slider'),
          );
          await tester.ensureVisible(sliderFinder);
          await tester.pumpAndSettle();

          expect(
            find.bySemanticsLabel(RegExp('Artist list pane width')),
            findsOneWidget,
          );
          final sliderWidget = tester.widget<ShadSlider>(sliderFinder);
          expect(
            sliderWidget.semanticFormatterCallback?.call(260.0),
            '260 pixels',
          );

          // Start a drag and cancel the pointer without lifting.
          final center = tester.getCenter(sliderFinder);
          final gesture = await tester.startGesture(center);
          await gesture.moveBy(const Offset(40, 0));
          await tester.pump();
          await gesture.moveBy(const Offset(60, 0));
          await tester.pump();
          expect(prefs.artistSplitPaneWidth, 260.0);
          expect(find.text('260 px'), findsNothing);

          // External update while actively dragging must not override slider state.
          await prefs.setArtistSplitPaneWidth(200.0);
          await tester.pump();
          expect(find.text('200 px'), findsNothing);

          await gesture.cancel();
          await tester.pumpAndSettle();

          // After pointer cancel, draft is flushed (> 260) and external updates sync again.
          expect(prefs.artistSplitPaneWidth, greaterThan(260.0));
          await prefs.setArtistSplitPaneWidth(350.0);
          await tester.pumpAndSettle();
          expect(find.text('350 px'), findsOneWidget);

          // Start a second drag and switch tabs mid-drag.
          final gesture2 = await tester.startGesture(center);
          await gesture2.moveBy(const Offset(-40, 0));
          await tester.pump();
          await gesture2.moveBy(const Offset(-40, 0));
          await tester.pump();
          await _selectViewsTab(tester, ViewSettingsTarget.works);
          await gesture2.cancel();
          await tester.pumpAndSettle();

          await prefs.setArtistSplitPaneWidth(310.0);
          await _selectViewsTab(tester, ViewSettingsTarget.artists);
          expect(find.text('310 px'), findsOneWidget);
        } finally {
          semanticsHandle.dispose();
        }
      },
    );

    testWidgets(
      'Controlled-to-uncontrolled showHeader and showSplitHeader transitions resync to preferences',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prefs = InMemoryPreferencesService(
          worksViewMode: LibraryViewMode.list,
          playlistsViewMode: LibraryViewMode.list,
          albumsViewMode: LibraryViewMode.list,
          artistsViewMode: ArtistViewMode.list,
          showWorksHeader: false,
          showPlaylistsHeader: false,
          showAlbumsHeader: false,
          showArtistsHeader: false,
          showArtistSplitHeader: false,
        );

        // WorksView
        await tester.pumpWidget(
          _wrapTest(
            WorksView(
              works: sampleWorks,
              showHeader: true,
              preferencesService: prefs,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('works_table_header')), findsOneWidget);
        await tester.pumpWidget(
          _wrapTest(WorksView(works: sampleWorks, preferencesService: prefs)),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('works_table_header')), findsNothing);

        // PlaylistsView
        await tester.pumpWidget(
          _wrapTest(
            PlaylistsView(
              playlists: samplePlaylists,
              showHeader: true,
              preferencesService: prefs,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('playlists_table_header')), findsOneWidget);
        await tester.pumpWidget(
          _wrapTest(
            PlaylistsView(
              playlists: samplePlaylists,
              preferencesService: prefs,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('playlists_table_header')), findsNothing);

        // AlbumsView
        await tester.pumpWidget(
          _wrapTest(
            AlbumsView(
              albums: sampleAlbums,
              showHeader: true,
              preferencesService: prefs,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('albums_table_header')), findsOneWidget);
        await tester.pumpWidget(
          _wrapTest(
            AlbumsView(albums: sampleAlbums, preferencesService: prefs),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('albums_table_header')), findsNothing);

        // ArtistsView list & split
        await tester.pumpWidget(
          _wrapTest(
            ArtistsView(
              artists: sampleArtists,
              showHeader: true,
              showSplitHeader: true,
              preferencesService: prefs,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('artists_table_header')), findsOneWidget);
        await tester.pumpWidget(
          _wrapTest(
            ArtistsView(artists: sampleArtists, preferencesService: prefs),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('artists_table_header')), findsNothing);

        await prefs.setArtistsViewMode(ArtistViewMode.split);
        await tester.pumpWidget(
          _wrapTest(
            ArtistsView(
              artists: sampleArtists,
              showSplitHeader: true,
              preferencesService: prefs,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('artists_split_table_header')),
          findsOneWidget,
        );
        await tester.pumpWidget(
          _wrapTest(
            ArtistsView(artists: sampleArtists, preferencesService: prefs),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('artists_split_table_header')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'Works, Playlists, and Albums hide open columns overlay when TickerMode disables',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prefs = InMemoryPreferencesService(
          worksViewMode: LibraryViewMode.list,
          playlistsViewMode: LibraryViewMode.list,
          albumsViewMode: LibraryViewMode.list,
        );

        final cases = <(Widget, String, String)>[
          (
            WorksView(works: sampleWorks, preferencesService: prefs),
            'works_view_header',
            'works_columns_window',
          ),
          (
            PlaylistsView(
              playlists: samplePlaylists,
              preferencesService: prefs,
            ),
            'playlists_view_header',
            'playlists_columns_window',
          ),
          (
            AlbumsView(albums: sampleAlbums, preferencesService: prefs),
            'albums_view_header',
            'albums_columns_window',
          ),
        ];

        for (final (view, headerKey, windowKey) in cases) {
          await tester.pumpWidget(_wrapTest(view, tickerEnabled: true));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(Key(headerKey)),
            buttons: kSecondaryButton,
          );
          await tester.pumpAndSettle();
          expect(find.byKey(Key(windowKey)), findsOneWidget);

          await tester.pumpWidget(_wrapTest(view, tickerEnabled: false));
          await tester.pump();
          await tester.pump();
          expect(find.byKey(Key(windowKey)), findsNothing);
        }
      },
    );

    testWidgets(
      'Library column list locks mandatory columns and persists drag-reorder updates',
      (tester) async {
        final prefs = InMemoryPreferencesService(
          worksViewMode: LibraryViewMode.list,
          artistsViewMode: ArtistViewMode.split,
        );
        await _openViewsAndLayout(tester, prefs);
        await _selectViewsTab(tester, ViewSettingsTarget.works);

        final titleCheckbox = tester.widget<ShadCheckbox>(
          find.byKey(const Key('settings_col_checkbox_title')),
        );
        expect(titleCheckbox.enabled, isFalse);

        Future<void> dragColumnBelow(String sourceCol, String targetCol) async {
          final listSource = find.byKey(
            ValueKey('settings_col_item_$sourceCol'),
          );
          final listTarget = find.byKey(
            ValueKey('settings_col_item_$targetCol'),
          );
          await tester.ensureVisible(listTarget);
          await tester.ensureVisible(listSource);
          await tester.pumpAndSettle();

          final handle = find.descendant(
            of: listSource,
            matching: find.byType(ReorderableDragStartListener),
          );
          final start = tester.getCenter(handle);
          final targetRect = tester.getRect(listTarget);
          final end = Offset(start.dx, targetRect.bottom + 8.0);
          final gesture = await tester.startGesture(
            start,
            kind: PointerDeviceKind.mouse,
          );
          await tester.pump(const Duration(milliseconds: 50));
          await gesture.moveTo(Offset(start.dx, (start.dy + end.dy) / 2));
          await tester.pump(const Duration(milliseconds: 100));
          await gesture.moveTo(end);
          await tester.pump(const Duration(milliseconds: 300));
          await gesture.up();
          await tester.pumpAndSettle();
        }

        expect(
          find.byKey(const ValueKey('settings_library_columns_works_list')),
          findsOneWidget,
        );
        final initialWorksOrder = WorkColumn.values.map((c) => c.name).toList();
        await dragColumnBelow(initialWorksOrder[0], initialWorksOrder[2]);
        final reorderedWorks = prefs.getWorkColumnOrder();
        expect(reorderedWorks, isNotNull);
        expect(reorderedWorks!.length, initialWorksOrder.length);
        expect(reorderedWorks.toSet(), initialWorksOrder.toSet());
        expect(reorderedWorks, isNot(initialWorksOrder));
        expect(reorderedWorks.indexOf(initialWorksOrder[0]), greaterThan(0));

        // Artists split lock & reorder isolation.
        await _selectViewsTab(tester, ViewSettingsTarget.artists);
        final nameCheckbox = tester.widget<ShadCheckbox>(
          find.byKey(const Key('settings_col_checkbox_name')),
        );
        expect(nameCheckbox.enabled, isFalse);
        expect(find.text('Reset layout'), findsOneWidget);

        expect(
          find.byKey(const ValueKey('settings_library_columns_artists_split')),
          findsOneWidget,
        );
        final initialArtistOrder = ArtistColumn.values
            .map((c) => c.name)
            .toList();
        await dragColumnBelow(initialArtistOrder[0], initialArtistOrder[1]);
        final reorderedSplit = prefs.getArtistSplitColumnOrder();
        expect(reorderedSplit, isNotNull);
        expect(reorderedSplit!.length, initialArtistOrder.length);
        expect(reorderedSplit.toSet(), initialArtistOrder.toSet());
        expect(reorderedSplit, isNot(initialArtistOrder));
        expect(reorderedSplit.indexOf(initialArtistOrder[0]), greaterThan(0));
        expect(prefs.getArtistColumnOrder(), isNull);
      },
    );
  });
}
