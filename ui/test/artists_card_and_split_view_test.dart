// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/widgets/lyra_badge.dart';
import 'package:ui/features/artists/artist_split_pane.dart';
import 'package:ui/features/artists/artists_view.dart';
import 'package:ui/features/models/album.dart';
import 'package:ui/features/models/artist.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/settings/services/preferences_service.dart';

Widget _wrap({
  required Widget child,
  bool dark = true,
  double textScale = 1.0,
  bool disableAnimations = false,
}) {
  final tokens = dark ? LyraThemeTokens.dark() : LyraThemeTokens.light();
  final themeMode = dark ? ThemeMode.dark : ThemeMode.light;
  final notifier = ValueNotifier<ThemeMode>(themeMode);
  return ShadApp(
    themeMode: themeMode,
    theme: ShadThemeData(
      brightness: Brightness.light,
      colorScheme: const ShadZincColorScheme.light(),
    ),
    darkTheme: ShadThemeData(
      brightness: Brightness.dark,
      colorScheme: const ShadZincColorScheme.dark(),
    ),
    builder: (context, inner) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(textScale),
        disableAnimations: disableAnimations,
      ),
      child: inner ?? const SizedBox.shrink(),
    ),
    home: LyraDesignSystemScope(
      factory: const ShadcnFactory(),
      tokens: tokens,
      themeModeNotifier: notifier,
      child: Scaffold(backgroundColor: tokens.background, body: child),
    ),
  );
}

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

BoxDecoration? _surfaceDecoration(WidgetTester tester, Key key) {
  final widget = tester.widget(find.byKey(key));
  if (widget is AnimatedContainer) {
    return widget.decoration as BoxDecoration?;
  }
  if (widget is Container) {
    return widget.decoration as BoxDecoration?;
  }
  if (widget is DecoratedBox) {
    return widget.decoration as BoxDecoration?;
  }
  return null;
}

const _sampleArtists = [
  Artist(
    id: 'art-1',
    name: 'Marino',
    role: '  Singer-Songwriter  ',
    musicbrainzId: 'mb-1',
  ),
  Artist(id: 'art-2', name: 'Mayday', role: '   ', musicbrainzId: 'mb-2'),
  Artist(id: 'art-3', name: 'Stefanie Sun', musicbrainzId: 'mb-3'),
];

const _album2024 = Album(
  id: 'alb-2024',
  title: 'Night Drive',
  artistName: 'Marino',
  releaseYear: 2024,
  releaseMonth: 5,
  releaseDay: 12,
);

const _album2022 = Album(
  id: 'alb-2022',
  title: 'Early Demos',
  artistName: 'Marino',
  releaseYear: 2022,
);

const _albumTrack = Track(
  id: 'trk-alb-1',
  title: 'Highway Lights',
  artistName: 'Marino',
  albumTitle: 'Night Drive',
  recordingYear: 2024,
  recordingMonth: 5,
  recordingDay: 12,
);

const _standaloneSingle = Track(
  id: 'trk-single-1',
  title: 'All In - Single',
  artistName: 'Marino',
  recordingYear: 2025,
  recordingMonth: 2,
  recordingDay: 1,
);

const _whitespaceAlbumSingle = Track(
  id: 'trk-single-2',
  title: 'Midnight Sketch',
  artistName: 'Marino',
  albumTitle: '   ',
  recordingYear: 2023,
);

const _orphanAlbumSingle = Track(
  id: 'trk-single-3',
  title: 'Unmatched Session',
  artistName: 'Marino',
  albumTitle: 'Missing Album Title',
);

void main() {
  group('resolveArtistSplitReleases', () {
    test(
      'groups album tracks under albums and exposes standalone, blank-album, and orphan tracks as singles',
      () {
        final items = resolveArtistSplitReleases(
          const ArtistSplitData(
            albums: [_album2022, _album2024],
            tracks: [
              _orphanAlbumSingle,
              _albumTrack,
              _standaloneSingle,
              _whitespaceAlbumSingle,
            ],
          ),
        );

        expect(items.length, 5);
        expect(items[0], isA<ArtistSingleRelease>());
        expect((items[0] as ArtistSingleRelease).track.id, 'trk-single-1');
        expect(items[1], isA<ArtistAlbumRelease>());
        final album2024 = items[1] as ArtistAlbumRelease;
        expect(album2024.album.id, 'alb-2024');
        expect(album2024.tracks.map((t) => t.id), ['trk-alb-1']);
        expect(items[2], isA<ArtistSingleRelease>());
        expect((items[2] as ArtistSingleRelease).track.id, 'trk-single-2');
        expect(items[3], isA<ArtistAlbumRelease>());
        expect((items[3] as ArtistAlbumRelease).album.id, 'alb-2022');
        expect(items[4], isA<ArtistSingleRelease>());
        expect((items[4] as ArtistSingleRelease).track.id, 'trk-single-3');
      },
    );

    test(
      'treats explicit tracksByAlbumId entry as authoritative and surfaces unlinked same-title track as single',
      () {
        const unlinkedSameTitle = Track(
          id: 'trk-unlinked',
          title: 'Night Drive (Acoustic)',
          artistName: 'Marino',
          albumTitle: 'Night Drive',
          recordingYear: 2024,
          recordingMonth: 6,
        );

        final items = resolveArtistSplitReleases(
          const ArtistSplitData(
            albums: [_album2024],
            tracks: [_albumTrack, unlinkedSameTitle],
            tracksByAlbumId: {
              'alb-2024': [_albumTrack],
            },
          ),
        );

        expect(items.length, 2);
        expect((items[0] as ArtistSingleRelease).track.id, 'trk-unlinked');
        final albumRelease = items[1] as ArtistAlbumRelease;
        expect(albumRelease.album.id, 'alb-2024');
        expect(albumRelease.tracks.map((t) => t.id), ['trk-alb-1']);
      },
    );

    test(
      'deduplicates albums and tracks by non-empty id and preserves order on date ties',
      () {
        const tieA = Track(id: 't-a', title: 'Alpha', recordingYear: 2024);
        const tieB = Track(id: 't-b', title: 'Beta', recordingYear: 2024);
        const dupAlbum = Album(
          id: 'alb-2022',
          title: 'Early Demos Duplicate',
          releaseYear: 2022,
        );

        final items = resolveArtistSplitReleases(
          const ArtistSplitData(
            albums: [_album2022, dupAlbum],
            tracks: [tieA, tieA, tieB],
          ),
        );

        expect(items.length, 3);
        expect((items[0] as ArtistSingleRelease).track.id, 't-a');
        expect((items[1] as ArtistSingleRelease).track.id, 't-b');
        expect((items[2] as ArtistAlbumRelease).album.id, 'alb-2022');
      },
    );
  });

  group('Artist view mode and split preferences persistence', () {
    test(
      'persists ArtistViewMode values with invalid fallback and isolates split columns from list columns',
      () async {
        SharedPreferences.setMockInitialValues({
          SharedPreferencesService.keyArtistsViewMode: 'unknown_mode',
          SharedPreferencesService.keyArtistSplitPaneWidth: 999.0,
        });
        final sp = await SharedPreferences.getInstance();
        final prefs = SharedPreferencesService(sp);

        expect(prefs.artistsViewMode, ArtistViewMode.card);
        expect(
          prefs.artistSplitPaneWidth,
          PreferencesService.maxArtistSplitPaneWidth,
        );

        await prefs.setArtistsViewMode(ArtistViewMode.split);
        await prefs.setArtistColumnOrder(['role', 'name', 'musicbrainzId']);
        await prefs.setArtistVisibleColumns({'name', 'role', 'musicbrainzId'});
        await prefs.setArtistSplitColumnOrder(['avatar', 'name', 'createdAt']);
        await prefs.setArtistSplitVisibleColumns({'avatar', 'name'});
        await prefs.setArtistSplitPaneWidth(80.0);

        final reloaded = SharedPreferencesService(sp);
        expect(reloaded.artistsViewMode, ArtistViewMode.split);
        expect(reloaded.getArtistColumnOrder(), [
          'role',
          'name',
          'musicbrainzId',
        ]);
        expect(reloaded.getArtistVisibleColumns(), {
          'name',
          'role',
          'musicbrainzId',
        });
        expect(reloaded.getArtistSplitColumnOrder(), [
          'avatar',
          'name',
          'createdAt',
        ]);
        expect(reloaded.getArtistSplitVisibleColumns(), {'avatar', 'name'});
        expect(
          reloaded.artistSplitPaneWidth,
          PreferencesService.minArtistSplitPaneWidth,
        );

        await reloaded.setArtistSplitPaneWidth(double.nan);
        expect(
          reloaded.artistSplitPaneWidth,
          PreferencesService.defaultArtistSplitPaneWidth,
        );
        await reloaded.setArtistSplitPaneWidth(double.infinity);
        expect(
          reloaded.artistSplitPaneWidth,
          PreferencesService.defaultArtistSplitPaneWidth,
        );

        await reloaded.resetTableColumns();
        expect(reloaded.getArtistColumnOrder(), isNull);
        expect(reloaded.getArtistVisibleColumns(), isNull);
        expect(reloaded.getArtistSplitColumnOrder(), isNull);
        expect(reloaded.getArtistSplitVisibleColumns(), isNull);
      },
    );

    test(
      'InMemoryPreferencesService clamps split pane width and clears split columns on resetTableColumns',
      () async {
        final prefs = InMemoryPreferencesService(
          artistSplitPaneWidth: 40.0,
          artistColumnOrder: ['name', 'role'],
          artistVisibleColumns: {'name', 'role'},
          artistSplitColumnOrder: ['avatar', 'name'],
          artistSplitVisibleColumns: {'avatar', 'name'},
        );

        expect(
          prefs.artistSplitPaneWidth,
          PreferencesService.minArtistSplitPaneWidth,
        );
        await prefs.setArtistSplitPaneWidth(340.0);
        expect(prefs.artistSplitPaneWidth, 340.0);
        await prefs.resetArtistSplitPaneWidth();
        expect(
          prefs.artistSplitPaneWidth,
          PreferencesService.defaultArtistSplitPaneWidth,
        );
        await prefs.setArtistSplitPaneWidth(double.negativeInfinity);
        expect(
          prefs.artistSplitPaneWidth,
          PreferencesService.defaultArtistSplitPaneWidth,
        );

        await prefs.resetTableColumns();
        expect(prefs.getArtistColumnOrder(), isNull);
        expect(prefs.getArtistVisibleColumns(), isNull);
        expect(prefs.getArtistSplitColumnOrder(), isNull);
        expect(prefs.getArtistSplitVisibleColumns(), isNull);
      },
    );
  });

  group('ArtistsView circular portrait Card mode', () {
    testWidgets(
      'renders fluid circular avatar larger than 72px, trims role with Artist fallback, and uses no LyraBadge',
      (tester) async {
        _setViewport(tester, const Size(1280, 800));
        await tester.pumpWidget(
          _wrap(
            child: const ArtistsView(
              artists: _sampleArtists,
              viewMode: ArtistViewMode.card,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final avatarSize = tester.getSize(
          find.byKey(const Key('artist_card_avatar_art-1')),
        );
        expect(avatarSize.width, greaterThan(72.0));
        expect(avatarSize.width, closeTo(avatarSize.height, 0.5));
        expect(find.byType(LyraBadge), findsNothing);
        expect(find.text('Singer-Songwriter'), findsOneWidget);
        expect(find.text('Artist'), findsNWidgets(2));
        expect(find.byKey(const Key('artist_card_play_art-1')), findsNothing);
      },
    );

    testWidgets(
      'shows frameless resting surface and themed hover surface in dark and light modes, with decoupled hover Play button',
      (tester) async {
        for (final dark in [true, false]) {
          _setViewport(tester, const Size(1280, 800));
          final tokens = dark
              ? LyraThemeTokens.dark()
              : LyraThemeTokens.light();
          Artist? selected;
          Artist? played;

          await tester.pumpWidget(
            _wrap(
              dark: dark,
              child: ArtistsView(
                artists: _sampleArtists,
                viewMode: ArtistViewMode.card,
                onArtistSelected: (artist) => selected = artist,
                onPlayArtist: (artist) => played = artist,
              ),
            ),
          );
          await tester.pumpAndSettle();

          const surfaceKey = Key('artist_card_surface_art-1');
          final resting = _surfaceDecoration(tester, surfaceKey);
          expect(resting?.color?.a, 0.0);

          final gesture = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await gesture.addPointer(location: Offset.zero);
          await gesture.moveTo(tester.getCenter(find.byKey(surfaceKey)));
          await tester.pumpAndSettle();

          final hovered = _surfaceDecoration(tester, surfaceKey);
          expect(hovered?.color, dark ? tokens.card : tokens.secondary);

          final playFinder = find.byKey(const Key('artist_card_play_art-1'));
          expect(playFinder, findsOneWidget);
          await tester.tap(playFinder);
          await tester.pumpAndSettle();

          expect(played?.id, 'art-1');
          expect(selected, isNull);
          await gesture.removePointer();
          await tester.pumpAndSettle();
        }
      },
    );

    testWidgets('uses tokens.primaryForeground on selected card checkmark', (
      tester,
    ) async {
      _setViewport(tester, const Size(1280, 800));
      final tokens = LyraThemeTokens.dark();

      await tester.pumpWidget(
        _wrap(
          child: const ArtistsView(
            artists: _sampleArtists,
            viewMode: ArtistViewMode.card,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.tap(find.byKey(const Key('artist_card_art-1')));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      final checkIcon = tester.widget<Icon>(find.byIcon(LucideIcons.check));
      expect(checkIcon.color, tokens.primaryForeground);
    });

    testWidgets(
      'has no overflow across phone, tablet, desktop widths and 1.8x text scale',
      (tester) async {
        final configs = [
          (const Size(360, 700), 1.0),
          (const Size(768, 800), 1.0),
          (const Size(1440, 900), 1.0),
          (const Size(1280, 800), 1.8),
        ];
        for (final (size, scale) in configs) {
          _setViewport(tester, size);
          await tester.pumpWidget(
            _wrap(
              textScale: scale,
              child: ArtistsView(
                artists: _sampleArtists,
                viewMode: ArtistViewMode.card,
                onPlayArtist: (_) {},
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'Overflow for size=$size scale=$scale',
          );
        }
      },
    );
  });

  group('ArtistsView Split mode & independent header columns', () {
    ArtistSplitData buildSplitData(Artist artist) {
      if (artist.id == 'art-1') {
        return const ArtistSplitData(
          albums: [_album2024],
          tracks: [_albumTrack, _standaloneSingle],
          tracksByAlbumId: {
            'alb-2024': [_albumTrack],
          },
        );
      }
      return ArtistSplitData.empty;
    }

    testWidgets(
      'auto-selects first artist, defaults split columns independently of list columns, and right-click edits stay isolated',
      (tester) async {
        _setViewport(tester, const Size(1280, 800));
        final prefs = InMemoryPreferencesService(
          artistsViewMode: ArtistViewMode.split,
        );

        await tester.pumpWidget(
          _wrap(
            child: ArtistsView(
              artists: _sampleArtists,
              preferencesService: prefs,
              artistSplitDataBuilder: buildSplitData,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('artists_split_view')), findsOneWidget);
        expect(
          find.byKey(const Key('artists_split_detail_pane')),
          findsOneWidget,
        );
        // Split defaults hide Role column.
        expect(find.text('Role'), findsNothing);
        expect(find.text('Night Drive'), findsOneWidget);
        expect(find.text('All In - Single'), findsOneWidget);
        // Album track must not be duplicated as a standalone single card.
        expect(find.text('Highway Lights'), findsNothing);

        // Right-click Split header and enable MusicBrainz ID.
        await tester.tap(
          find.byKey(const Key('artists_split_table_header')),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('artists_split_columns_window')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('artist_split_col_checkbox_musicbrainzId')),
        );
        await tester.pumpAndSettle();
        expect(prefs.getArtistSplitVisibleColumns(), contains('musicbrainzId'));
        expect(prefs.getArtistVisibleColumns(), isNull);

        // Switch to List mode with overlay still open: overlay unmounts and List shows default Role without MusicBrainz ID.
        await tester.tap(find.byKey(const Key('artists_view_mode_list')));
        await tester.pumpAndSettle();
        expect(prefs.artistsViewMode, ArtistViewMode.list);
        expect(
          find.byKey(const Key('artists_split_columns_window')),
          findsNothing,
        );
        expect(find.text('Role'), findsOneWidget);
        expect(find.text('MusicBrainz ID'), findsNothing);

        // Right-click List header and toggle Spotify ID without affecting Split columns.
        await tester.tap(
          find.byKey(const Key('artists_table_header')),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('artist_col_checkbox_spotifyId')),
        );
        await tester.pumpAndSettle();
        expect(prefs.getArtistVisibleColumns(), contains('spotifyId'));
        expect(
          prefs.getArtistSplitVisibleColumns(),
          isNot(contains('spotifyId')),
        );
        expect(prefs.getArtistSplitVisibleColumns(), contains('musicbrainzId'));

        // Switch back to Split and reset Split columns only.
        await tester.tap(find.byKey(const Key('artists_view_mode_split')));
        await tester.pumpAndSettle();
        expect(find.text('Spotify ID'), findsNothing);
        expect(find.text('MusicBrainz ID'), findsOneWidget);

        await tester.tap(
          find.byKey(const Key('artists_split_table_header')),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('artists_split_columns_reset_button')),
        );
        await tester.pumpAndSettle();
        expect(
          prefs.getArtistSplitVisibleColumns(),
          equals({'avatar', 'name'}),
        );
        expect(prefs.getArtistVisibleColumns(), contains('spotifyId'));
      },
    );

    testWidgets(
      'switches detail pane on row tap, navigates on header title link, supports arrow navigation, Escape overlay dismissal, and fallback when active artist is removed',
      (tester) async {
        _setViewport(tester, const Size(1280, 800));
        final prefs = InMemoryPreferencesService(
          artistsViewMode: ArtistViewMode.split,
        );
        Artist? openedDetail;
        Artist? splitChanged;

        Widget buildWidget(List<Artist> artists) => _wrap(
          child: ArtistsView(
            artists: artists,
            preferencesService: prefs,
            artistSplitDataBuilder: buildSplitData,
            onArtistSelected: (artist) => openedDetail = artist,
            onSplitArtistChanged: (artist) => splitChanged = artist,
          ),
        );

        await tester.pumpWidget(buildWidget(_sampleArtists));
        await tester.pumpAndSettle();

        // Tap second artist switches detail pane immediately without navigating away.
        await tester.tap(find.byKey(const ValueKey('artist_split_row_art-2')));
        await tester.pumpAndSettle();
        expect(openedDetail, isNull);
        expect(splitChanged?.id, 'art-2');
        expect(
          find.byKey(const Key('artist_split_empty_state')),
          findsOneWidget,
        );

        // Arrow up moves back to first artist; clamped at start.
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        expect(splitChanged?.id, 'art-1');
        expect(find.text('Night Drive'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        expect(splitChanged?.id, 'art-1');

        // Header button opens full artist detail view.
        await tester.tap(
          find.byKey(const Key('artist_split_open_detail_button')),
        );
        await tester.pumpAndSettle();
        expect(openedDetail?.id, 'art-1');

        // Multi-select a row, open split columns menu, then press Escape: closes menu first.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.tap(find.byKey(const ValueKey('artist_split_row_art-2')));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('artists_split_table_header')),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('artists_split_columns_window')),
          findsOneWidget,
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('artists_split_columns_window')),
          findsNothing,
        );

        // Removing the active artist falls back cleanly to the first remaining artist.
        await tester.pumpWidget(buildWidget(_sampleArtists.sublist(1)));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('artist_split_empty_state')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'resizes split pane on divider drag and resets width on double-tap',
      (tester) async {
        _setViewport(tester, const Size(1280, 800));
        final prefs = InMemoryPreferencesService(
          artistsViewMode: ArtistViewMode.split,
        );

        await tester.pumpWidget(
          _wrap(
            child: ArtistsView(
              artists: _sampleArtists,
              preferencesService: prefs,
              artistSplitDataBuilder: buildSplitData,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final divider = find.byKey(const Key('artists_split_divider'));
        expect(divider, findsOneWidget);

        await tester.drag(divider, const Offset(80, 0));
        await tester.pumpAndSettle();
        expect(
          prefs.artistSplitPaneWidth,
          greaterThan(PreferencesService.defaultArtistSplitPaneWidth),
        );

        final center = tester.getCenter(divider);
        await tester.tapAt(center);
        await tester.pump(kDoubleTapMinTime);
        await tester.tapAt(center);
        await tester.pumpAndSettle();
        expect(
          prefs.artistSplitPaneWidth,
          PreferencesService.defaultArtistSplitPaneWidth,
        );
      },
    );

    testWidgets(
      'collapses to single-pane list below minSplitLayoutWidth and opens artist on tap',
      (tester) async {
        _setViewport(tester, const Size(600, 800));
        Artist? openedDetail;

        await tester.pumpWidget(
          _wrap(
            child: ArtistsView(
              artists: _sampleArtists,
              viewMode: ArtistViewMode.split,
              artistSplitDataBuilder: buildSplitData,
              onArtistSelected: (artist) => openedDetail = artist,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('artists_split_view')), findsNothing);
        expect(
          find.byKey(const Key('artists_split_list_view')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey('artist_split_row_art-1')));
        await tester.pumpAndSettle();
        expect(openedDetail?.id, 'art-1');
      },
    );

    testWidgets(
      'fires decoupled album play, album selection, single play, active single toggle, and header play/shuffle actions without overflow',
      (tester) async {
        _setViewport(tester, const Size(1280, 800));
        Album? openedAlbum;
        Album? playedAlbum;
        Track? playedSingle;
        var playAllCount = 0;
        var shuffleAllCount = 0;
        var toggleCount = 0;

        await tester.pumpWidget(
          _wrap(
            dark: false,
            textScale: 1.6,
            child: ArtistSplitDetailPane(
              tokens: LyraThemeTokens.light(),
              artist: _sampleArtists.first,
              data: buildSplitData(_sampleArtists.first),
              onOpenArtistDetail: () {},
              onPlayAll: () => playAllCount++,
              onShuffleAll: () => shuffleAllCount++,
              onAlbumSelected: (album) => openedAlbum = album,
              onPlayAlbum: (album, _) => playedAlbum = album,
              onPlayTrack: (track, _) => playedSingle = track,
              currentTrack: _standaloneSingle,
              isPlaying: true,
              onTogglePlay: () => toggleCount++,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.tap(find.byKey(const Key('artist_split_play_all_button')));
        await tester.tap(
          find.byKey(const Key('artist_split_shuffle_all_button')),
        );
        await tester.pumpAndSettle();
        expect(playAllCount, 1);
        expect(shuffleAllCount, 1);

        // Hover album card and click its Play button without opening album detail.
        final albumTile = find.byKey(const Key('artist_split_album_alb-2024'));
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await gesture.addPointer(location: Offset.zero);
        addTearDown(gesture.removePointer);
        await gesture.moveTo(tester.getCenter(albumTile));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('artist_split_play_album_alb-2024')),
        );
        await tester.pumpAndSettle();
        expect(playedAlbum?.id, 'alb-2024');
        expect(openedAlbum, isNull);

        // Clicking the album tile body navigates to album detail.
        await tester.tap(albumTile);
        await tester.pumpAndSettle();
        expect(openedAlbum?.id, 'alb-2024');

        // Active playing single exposes pause toggle button when tapped via play overlay or tile.
        await tester.tap(
          find.byKey(const Key('artist_split_play_single_trk-single-1')),
        );
        await tester.pumpAndSettle();
        expect(toggleCount, 1);

        await tester.tap(
          find.byKey(const Key('artist_split_single_trk-single-1')),
        );
        await tester.pumpAndSettle();
        expect(toggleCount, 2);
        expect(playedSingle, isNull);
      },
    );
  });

  group('Audit remediation regression tests', () {
    ArtistSplitData buildSplitData(Artist artist) {
      if (artist.id == 'art-1') {
        return const ArtistSplitData(
          albums: [_album2024],
          tracks: [_albumTrack, _standaloneSingle],
          tracksByAlbumId: {
            'alb-2024': [_albumTrack],
          },
        );
      }
      return ArtistSplitData.empty;
    }

    testWidgets(
      '#1 switching split artist while tile overflow menu is open does not throw during build (normal and reduced motion)',
      (tester) async {
        for (final disableAnimations in [false, true]) {
          _setViewport(tester, const Size(1280, 800));
          final active = ValueNotifier<Artist>(_sampleArtists.first);
          await tester.pumpWidget(
            _wrap(
              disableAnimations: disableAnimations,
              child: ValueListenableBuilder<Artist>(
                valueListenable: active,
                builder: (_, artist, _) => ArtistSplitDetailPane(
                  tokens: LyraThemeTokens.dark(),
                  artist: artist,
                  data: buildSplitData(artist),
                  onPlayNextAlbum: (_) {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final tile = find.byKey(const Key('artist_split_album_alb-2024'));
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: Offset.zero);
          await mouse.moveTo(tester.getCenter(tile));
          await tester.pumpAndSettle();

          await tester.tap(
            find.byKey(const Key('artist_split_menu_album_alb-2024')),
          );
          await tester.pumpAndSettle();
          expect(find.text('Play Next'), findsOneWidget);

          active.value = _sampleArtists[1];
          await tester.pump();
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'disableAnimations=$disableAnimations',
          );
          expect(find.text('Play Next'), findsNothing);
          await mouse.removePointer();
          active.dispose();
        }
      },
    );

    testWidgets(
      '#2 resizing split mode across minSplitLayoutWidth preserves header right-click column menu in both directions',
      (tester) async {
        _setViewport(tester, const Size(1000, 800));
        await tester.pumpWidget(
          _wrap(
            child: ArtistsView(
              artists: _sampleArtists,
              viewMode: ArtistViewMode.split,
              artistSplitDataBuilder: buildSplitData,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Cross below 680px while closed.
        tester.view.physicalSize = const Size(600, 800);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('artists_split_table_header')),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('artists_split_columns_window')),
          findsOneWidget,
        );

        // Cross back above 680px while open; overlay hides instead of latching, and right-clicking still works.
        tester.view.physicalSize = const Size(1000, 800);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('artists_split_columns_window')),
          findsNothing,
        );

        await tester.tap(
          find.byKey(const Key('artists_split_table_header')),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('artists_split_columns_window')),
          findsOneWidget,
        );
      },
    );

    test(
      '#4 title fallback rejects unrelated album artist and disambiguates duplicate album titles by year',
      () {
        const unrelatedAlbum = Album(
          id: 'alb-other',
          title: 'Home',
          artistName: 'Other Artist',
          releaseYear: 2020,
        );
        const trackHome = Track(
          id: 'trk-home',
          title: 'Home Intro',
          artistName: 'Marino',
          albumTitle: 'Home',
          recordingYear: 2020,
        );
        final crossArtist = resolveArtistSplitReleases(
          const ArtistSplitData(albums: [unrelatedAlbum], tracks: [trackHome]),
        );
        expect(crossArtist.whereType<ArtistSingleRelease>().length, 1);
        expect(
          crossArtist.whereType<ArtistAlbumRelease>().single.tracks,
          isEmpty,
        );

        const edition2015 = Album(
          id: 'alb-gh-1',
          title: 'Greatest Hits',
          artistName: 'Marino',
          releaseYear: 2015,
        );
        const edition2024 = Album(
          id: 'alb-gh-2',
          title: 'Greatest Hits',
          artistName: 'Marino',
          releaseYear: 2024,
        );
        const track2015 = Track(
          id: 't-15',
          title: 'Old Hit',
          artistName: 'Marino',
          albumTitle: 'Greatest Hits',
          recordingYear: 2015,
        );
        const track2024 = Track(
          id: 't-24',
          title: 'New Hit',
          artistName: 'Marino',
          albumTitle: 'Greatest Hits',
          recordingYear: 2024,
        );
        final dupes = resolveArtistSplitReleases(
          const ArtistSplitData(
            albums: [edition2015, edition2024],
            tracks: [track2015, track2024],
          ),
        ).whereType<ArtistAlbumRelease>().toList();
        final byId = {for (final a in dupes) a.album.id: a.tracks};
        expect(byId['alb-gh-1']?.map((t) => t.id), ['t-15']);
        expect(byId['alb-gh-2']?.map((t) => t.id), ['t-24']);
      },
    );

    testWidgets('#5 re-clicking open header more button dismisses the menu', (
      tester,
    ) async {
      _setViewport(tester, const Size(1280, 800));
      await tester.pumpWidget(
        _wrap(
          child: ArtistSplitDetailPane(
            tokens: LyraThemeTokens.dark(),
            artist: _sampleArtists.first,
            data: buildSplitData(_sampleArtists.first),
            onRenameArtist: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final moreBtn = find.byKey(const Key('artist_split_more_button'));
      await tester.tap(moreBtn, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(find.text('Rename...'), findsOneWidget);

      await tester.tap(moreBtn, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(find.text('Rename...'), findsNothing);
    });

    testWidgets(
      '#6 split columns overlay hides when TickerMode becomes disabled',
      (tester) async {
        _setViewport(tester, const Size(1280, 800));
        final activeTab = ValueNotifier<bool>(true);
        await tester.pumpWidget(
          _wrap(
            child: ValueListenableBuilder<bool>(
              valueListenable: activeTab,
              builder: (_, enabled, _) => TickerMode(
                enabled: enabled,
                child: ArtistsView(
                  artists: _sampleArtists,
                  viewMode: ArtistViewMode.split,
                  artistSplitDataBuilder: buildSplitData,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('artists_split_table_header')),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('artists_split_columns_window')),
          findsOneWidget,
        );

        activeTab.value = false;
        await tester.pump();
        await tester.pump();
        expect(
          find.byKey(const Key('artists_split_columns_window')),
          findsNothing,
        );
        activeTab.dispose();
      },
    );

    testWidgets(
      '#8 arrow stepping repeats on KeyRepeatEvent and pauses while context menu is open',
      (tester) async {
        _setViewport(tester, const Size(1280, 800));
        Artist? splitChanged;
        await tester.pumpWidget(
          _wrap(
            child: ArtistsView(
              artists: _sampleArtists,
              viewMode: ArtistViewMode.split,
              artistSplitDataBuilder: buildSplitData,
              onSplitArtistChanged: (a) => splitChanged = a,
              onRenameArtist: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(splitChanged?.id, 'art-2');

        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(splitChanged?.id, 'art-3');

        // Open header menu -> arrowUp must not change active artist behind menu.
        await tester.tap(find.byKey(const Key('artist_split_more_button')));
        await tester.pumpAndSettle();
        expect(find.text('Rename...'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        expect(splitChanged?.id, 'art-3');
      },
    );

    testWidgets(
      '#9 unrelated PreferencesService notification mid-drag does not snap split pane width back',
      (tester) async {
        _setViewport(tester, const Size(1280, 800));
        final prefs = InMemoryPreferencesService(
          artistsViewMode: ArtistViewMode.split,
        );
        await tester.pumpWidget(
          _wrap(
            child: ArtistsView(
              artists: _sampleArtists,
              preferencesService: prefs,
              artistSplitDataBuilder: buildSplitData,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final divider = find.byKey(const Key('artists_split_divider'));
        final start = tester.getCenter(divider);
        final drag = await tester.startGesture(
          start,
          kind: PointerDeviceKind.mouse,
        );
        await drag.moveBy(const Offset(25, 0));
        await tester.pump();
        await drag.moveBy(const Offset(65, 0));
        await tester.pump();
        final draggedX = tester.getCenter(divider).dx;
        expect(draggedX, greaterThan(start.dx + 40));

        // Unrelated preference update while drag is still active.
        await prefs.setVolume(0.5);
        await tester.pump();
        expect(tester.getCenter(divider).dx, closeTo(draggedX, 1.0));

        await drag.up();
        await tester.pumpAndSettle();
        expect(
          prefs.artistSplitPaneWidth,
          closeTo(260.0 + (draggedX - start.dx), 1.0),
        );
      },
    );

    testWidgets(
      '#10 artist list row exposes FocusNode and button tap semantics in List mode',
      (tester) async {
        _setViewport(tester, const Size(1280, 800));
        Artist? selected;
        await tester.pumpWidget(
          _wrap(
            child: ArtistsView(
              artists: _sampleArtists,
              viewMode: ArtistViewMode.list,
              onArtistSelected: (a) => selected = a,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final rowFinder = find.byKey(const ValueKey('artist_row_art-1'));
        final focusable = find.descendant(
          of: rowFinder,
          matching: find.byType(FocusableActionDetector),
        );
        expect(focusable, findsOneWidget);
        tester
            .widget<FocusableActionDetector>(focusable)
            .focusNode!
            .requestFocus();
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(selected?.id, 'art-1');
      },
    );

    test(
      '#11 normalizes whitespace-padded album IDs when matching tracksByAlbumId and avoids duplicating non-identical empty-id tracks',
      () {
        const paddedAlbum = Album(
          id: ' alb-pad ',
          title: 'Padded',
          releaseYear: 2024,
        );
        const relTrack = Track(
          id: 'trk-1',
          title: 'Track One',
          recordingYear: 2024,
        );
        final res = resolveArtistSplitReleases(
          const ArtistSplitData(
            albums: [paddedAlbum],
            tracks: [relTrack],
            tracksByAlbumId: {
              'alb-pad': [relTrack],
            },
          ),
        );
        expect(res.length, 1);
        expect(res.single, isA<ArtistAlbumRelease>());
        expect((res.single as ArtistAlbumRelease).tracks.length, 1);

        final emptyCopyA = Track(
          id: '',
          title: 'Untitled',
          artistName: 'Marino',
          durationMs: 120000,
        );
        final emptyCopyB = Track(
          id: '',
          title: 'Untitled',
          artistName: 'Marino',
          durationMs: 120000,
        );
        final emptyRes = resolveArtistSplitReleases(
          ArtistSplitData(
            albums: const [Album(id: 'alb-e', title: 'Empty IDs')],
            tracks: [emptyCopyB],
            tracksByAlbumId: {
              'alb-e': [emptyCopyA],
            },
          ),
        );
        expect(emptyRes.length, 1);
        expect(emptyRes.single, isA<ArtistAlbumRelease>());
      },
    );

    testWidgets(
      '#12 hides overflow menu button on release tile when no menu items are available',
      (tester) async {
        _setViewport(tester, const Size(1280, 800));
        await tester.pumpWidget(
          _wrap(
            child: ArtistSplitDetailPane(
              tokens: LyraThemeTokens.dark(),
              artist: _sampleArtists.first,
              data: const ArtistSplitData(
                albums: [Album(id: '', title: 'No Actions Album')],
                tracks: [Track(id: '', title: 'No Actions Single')],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('artist_split_menu_album_')), findsNothing);
        expect(
          find.byKey(const Key('artist_split_menu_single_')),
          findsNothing,
        );
      },
    );

    testWidgets(
      '#7 splitArtistRestoreRevision restores active split artist after transient filter exclusion',
      (tester) async {
        _setViewport(tester, const Size(1280, 800));
        await tester.pumpWidget(
          _wrap(
            child: ArtistsView(
              artists: _sampleArtists,
              viewMode: ArtistViewMode.split,
              initialSplitArtistId: 'art-2',
              splitArtistRestoreRevision: 0,
              artistSplitDataBuilder: buildSplitData,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('artist_split_empty_state')),
          findsOneWidget,
        );

        await tester.pumpWidget(
          _wrap(
            child: ArtistsView(
              artists: [_sampleArtists.first],
              viewMode: ArtistViewMode.split,
              initialSplitArtistId: 'art-2',
              splitArtistRestoreRevision: 0,
              artistSplitDataBuilder: buildSplitData,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Night Drive'), findsOneWidget);

        await tester.pumpWidget(
          _wrap(
            child: ArtistsView(
              artists: _sampleArtists,
              viewMode: ArtistViewMode.split,
              initialSplitArtistId: 'art-2',
              splitArtistRestoreRevision: 1,
              artistSplitDataBuilder: buildSplitData,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('artist_split_empty_state')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '#8 ignores arrow stepping while isNowPlayingExpanded is true',
      (tester) async {
        _setViewport(tester, const Size(1280, 800));
        Artist? splitChanged;
        await tester.pumpWidget(
          _wrap(
            child: ArtistsView(
              artists: _sampleArtists,
              viewMode: ArtistViewMode.split,
              isNowPlayingExpanded: true,
              artistSplitDataBuilder: buildSplitData,
              onSplitArtistChanged: (a) => splitChanged = a,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(splitChanged, isNull);
      },
    );

    test(
      'authoritative empty album track list overrides stale album.trackCount in ArtistAlbumRelease',
      () {
        const emptied = Album(id: 'alb-empty', title: 'Emptied', trackCount: 8);
        const unlinkedTrack = Track(
          id: 'trk-u',
          title: 'Loose Song',
          albumTitle: 'Emptied',
        );
        final res = resolveArtistSplitReleases(
          const ArtistSplitData(
            albums: [emptied],
            tracks: [unlinkedTrack],
            tracksByAlbumId: {'alb-empty': []},
          ),
        );
        expect(res.length, 2);
        final albumRel = res.whereType<ArtistAlbumRelease>().single;
        expect(albumRel.hasAuthoritativeTracks, isTrue);
        expect(albumRel.tracks, isEmpty);
        expect(res.whereType<ArtistSingleRelease>().single.track.id, 'trk-u');
      },
    );

    testWidgets(
      '#8 mouse-clicking a split row after focusing detail pane restores arrow navigation',
      (tester) async {
        _setViewport(tester, const Size(1280, 800));
        final prefs = InMemoryPreferencesService(
          artistsViewMode: ArtistViewMode.split,
        );
        Artist? splitChanged;
        await tester.pumpWidget(
          _wrap(
            child: ArtistsView(
              artists: _sampleArtists,
              preferencesService: prefs,
              artistSplitDataBuilder: buildSplitData,
              onSplitArtistChanged: (a) => splitChanged = a,
              onArtistSelected: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Move keyboard focus inside the detail pane and confirm arrows pause.
        final titleLink = find.byKey(
          const Key('artist_split_open_detail_button'),
        );
        final titleText = find
            .descendant(of: titleLink, matching: find.byType(Text))
            .first;
        Focus.of(tester.element(titleText)).requestFocus();
        await tester.pump();

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(splitChanged, isNull);

        // Clicking a row in the left split pane reclaims focus for arrow stepping.
        await tester.tap(find.byKey(const ValueKey('artist_split_row_art-1')));
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(splitChanged?.id, 'art-2');
      },
    );

    testWidgets(
      '#13 Card mode and Split release grid do not overflow at 3.0x text scale',
      (tester) async {
        _setViewport(tester, const Size(1280, 800));
        final cardPrefs = InMemoryPreferencesService(
          artistsViewMode: ArtistViewMode.card,
        );
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(
              size: Size(1280, 800),
              textScaler: TextScaler.linear(3.0),
            ),
            child: _wrap(
              child: ArtistsView(
                artists: _sampleArtists,
                preferencesService: cardPrefs,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final splitPrefs = InMemoryPreferencesService(
          artistsViewMode: ArtistViewMode.split,
        );
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(
              size: Size(1280, 800),
              textScaler: TextScaler.linear(3.0),
            ),
            child: _wrap(
              child: ArtistsView(
                artists: _sampleArtists,
                preferencesService: splitPrefs,
                artistSplitDataBuilder: buildSplitData,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '#15 tapping an active playing single tile toggles pause instead of restarting',
      (tester) async {
        _setViewport(tester, const Size(1280, 800));
        const activeSingle = Track(id: 'trk-single-live', title: 'Live Track');
        final prefs = InMemoryPreferencesService(
          artistsViewMode: ArtistViewMode.split,
        );
        var playCalls = 0;
        var toggleCalls = 0;
        await tester.pumpWidget(
          _wrap(
            child: ArtistsView(
              artists: [_sampleArtists.first],
              preferencesService: prefs,
              currentTrack: activeSingle,
              isPlaying: true,
              artistSplitDataBuilder: (_) =>
                  const ArtistSplitData(albums: [], tracks: [activeSingle]),
              onPlayTrack: (_, _) => playCalls++,
              onTogglePlay: () => toggleCalls++,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('artist_split_single_trk-single-live')),
        );
        await tester.pumpAndSettle();
        expect(toggleCalls, 1);
        expect(playCalls, 0);
      },
    );

    test(
      '#18 SharedPreferencesService parses string artistSplitPaneWidth and clamps',
      () async {
        SharedPreferences.setMockInitialValues({
          SharedPreferencesService.keyArtistSplitPaneWidth: '340.5',
        });
        final raw = await SharedPreferences.getInstance();
        final prefs = SharedPreferencesService(raw);
        expect(prefs.artistSplitPaneWidth, 340.5);

        SharedPreferences.setMockInitialValues({
          SharedPreferencesService.keyArtistSplitPaneWidth: '9999',
        });
        final clampedRaw = await SharedPreferences.getInstance();
        final clampedPrefs = SharedPreferencesService(clampedRaw);
        expect(
          clampedPrefs.artistSplitPaneWidth,
          PreferencesService.maxArtistSplitPaneWidth,
        );
      },
    );

    testWidgets(
      '#19 artist overflow menu reuses shared artwork key and omits orphaned leading divider',
      (tester) async {
        _setViewport(tester, const Size(1280, 800));
        final tokens = LyraThemeTokens.dark();
        await tester.pumpWidget(
          _wrap(
            child: ArtistSplitDetailPane(
              artist: const Artist(id: '', name: 'Nameless'),
              data: const ArtistSplitData(albums: [], tracks: []),
              tokens: tokens,
              onDeleteArtist: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('artist_split_more_button')));
        await tester.pumpAndSettle();
        expect(find.text('Delete...'), findsOneWidget);
        expect(find.byType(ShadSeparator), findsNothing);

        await tester.pumpWidget(
          _wrap(
            child: ArtistSplitDetailPane(
              artist: _sampleArtists.first,
              data: const ArtistSplitData(albums: [], tracks: []),
              tokens: tokens,
              onManageArtistArtwork: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('artist_split_more_button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('context_menu_manage_artwork_item')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '#22 hides releaseYear 0, deduplicates trailing Single subtitle, and scrolls short empty state',
      (tester) async {
        _setViewport(tester, const Size(1280, 800));
        final tokens = LyraThemeTokens.dark();
        const undatedAlbum = Album(
          id: 'alb-zero',
          title: 'Zero Year',
          releaseYear: 0,
          trackCount: 0,
        );
        const titledSingle = Track(
          id: 'trk-ts',
          title: 'Sunset - Single',
          recordingYear: 2025,
        );
        await tester.pumpWidget(
          _wrap(
            child: ArtistSplitDetailPane(
              artist: _sampleArtists.first,
              data: const ArtistSplitData(
                albums: [undatedAlbum],
                tracks: [titledSingle],
              ),
              tokens: tokens,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('0'), findsNothing);
        expect(find.text('Album'), findsOneWidget);
        expect(find.text('2025'), findsOneWidget);
        expect(find.text('2025 • Single'), findsNothing);

        await tester.pumpWidget(
          _wrap(
            child: SizedBox(
              width: 600,
              height: 160,
              child: ArtistSplitDetailPane(
                artist: _sampleArtists.first,
                data: const ArtistSplitData(albums: [], tracks: []),
                tokens: tokens,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '#23 deleting active split artist notifies onSplitArtistChanged, clears stale detail focus, and handles empty list safely',
      (tester) async {
        _setViewport(tester, const Size(1280, 800));
        final artistsNotifier = ValueNotifier<List<Artist>>(
          List<Artist>.from(_sampleArtists),
        );
        addTearDown(artistsNotifier.dispose);

        final splitChanges = <Artist?>[];
        await tester.pumpWidget(
          _wrap(
            child: ValueListenableBuilder<List<Artist>>(
              valueListenable: artistsNotifier,
              builder: (_, artists, _) => ArtistsView(
                artists: artists,
                viewMode: ArtistViewMode.split,
                artistSplitDataBuilder: buildSplitData,
                onSplitArtistChanged: splitChanges.add,
                onPlayArtist: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Give focus to a control inside the right-hand detail pane.
        final detailScopeFinder = find.byWidgetPredicate(
          (w) =>
              w is FocusScope &&
              w.focusNode?.debugLabel == 'artists_split_detail_scope',
        );
        expect(detailScopeFinder, findsOneWidget);
        final detailScope = tester.widget<FocusScope>(detailScopeFinder);
        detailScope.focusNode!.requestFocus();
        await tester.pump();
        expect(detailScope.focusNode!.hasFocus, isTrue);

        // Simulate merge/split/delete removing the currently active artist (art-1).
        artistsNotifier.value = _sampleArtists.sublist(1);
        await tester.pumpAndSettle();

        expect(splitChanges, isNotEmpty);
        expect(splitChanges.last?.id, 'art-2');
        expect(detailScope.focusNode!.hasFocus, isFalse);

        // ArrowDown should immediately navigate from art-2 to art-3 without
        // being blocked by stale focus in the detail pane.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(splitChanges.last?.id, 'art-3');

        // Removing all remaining artists notifies null and does not throw.
        artistsNotifier.value = const [];
        await tester.pumpAndSettle();
        expect(splitChanges.last, isNull);
        expect(find.text('No artists found'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '#24 stale parent initialSplitArtistId heals via onSplitArtistChanged even when fallback matches local active id',
      (tester) async {
        _setViewport(tester, const Size(1280, 800));
        final parentIdNotifier = ValueNotifier<String?>('art-1');
        addTearDown(parentIdNotifier.dispose);

        final splitChanges = <Artist?>[];
        await tester.pumpWidget(
          _wrap(
            child: ValueListenableBuilder<String?>(
              valueListenable: parentIdNotifier,
              builder: (_, initialId, _) => ArtistsView(
                artists: _sampleArtists,
                viewMode: ArtistViewMode.split,
                initialSplitArtistId: initialId,
                artistSplitDataBuilder: buildSplitData,
                onSplitArtistChanged: splitChanges.add,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(splitChanges, isEmpty);

        // Parent updates initialSplitArtistId to a deleted/missing ID while
        // local _splitActiveArtistId is already art-1 (artists.first.id).
        parentIdNotifier.value = 'art-deleted';
        await tester.pumpAndSettle();

        expect(splitChanges, hasLength(1));
        expect(splitChanges.single?.id, 'art-1');
      },
    );
  });
}
