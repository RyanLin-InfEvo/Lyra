// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/features/artists/artist_detail_view.dart';
import 'package:ui/features/common/collection_detail_view.dart';
import 'package:ui/features/inspector/audio_inspector_drawer.dart';
import 'package:ui/features/models/album.dart';
import 'package:ui/features/models/artist.dart';
import 'package:ui/features/models/asset.dart';
import 'package:ui/features/models/cover_tile_set.dart';
import 'package:ui/features/models/image_asset.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/models/work.dart';
import 'package:ui/features/player/controllers/playback_queue_controller.dart';
import 'package:ui/features/player/views/now_playing_view.dart';
import 'package:ui/features/settings/services/preferences_service.dart';
import 'package:ui/features/tracks/tracks_view.dart';
import 'package:ui/features/works/works_view.dart';
import 'package:ui/widgets/lyra_cover_mosaic.dart';
import 'package:ui/widgets/lyra_local_image.dart';

Widget _wrapWithApp(Widget child) {
  final tokens = LyraThemeTokens.dark();
  final themeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
  return ShadApp(
    themeMode: ThemeMode.dark,
    darkTheme: ShadThemeData(
      brightness: Brightness.dark,
      colorScheme: const ShadSlateColorScheme.dark(),
    ),
    home: LyraDesignSystemScope(
      factory: const ShadcnFactory(),
      tokens: tokens,
      themeModeNotifier: themeNotifier,
      child: child,
    ),
  );
}

ImageAsset _fakeTile(int index) => ImageAsset(
  imageHash: 'img_hash_$index',
  fileHash: 'file_hash_$index',
  width: 600,
  height: 600,
  filePath: '/tmp/nonexistent_lyra_tile_$index.jpg',
);

void main() {
  group('computeMosaicGrid', () {
    test('handles empty, single, and degenerate sizes', () {
      expect(
        computeMosaicGrid(const Size(200, 200), 0),
        const MosaicGridSpec.empty(),
      );
      expect(
        computeMosaicGrid(const Size(200, 200), -3),
        const MosaicGridSpec.empty(),
      );
      expect(
        computeMosaicGrid(const Size(200, 200), 1),
        const MosaicGridSpec.single(),
      );
      expect(computeMosaicGrid(Size.zero, 4), const MosaicGridSpec.single());
      expect(
        computeMosaicGrid(const Size(24, 24), 4, minTileExtent: 28.0),
        const MosaicGridSpec.single(),
      );
    });

    test('adapts 1:1 square containers cleanly without duplicates', () {
      final sq2 = computeMosaicGrid(const Size(200, 200), 2);
      expect(sq2.kind, MosaicLayoutKind.grid);
      expect(sq2.cols, 2);
      expect(sq2.rows, 1);
      expect(sq2.tileCount, 2);

      final sq3 = computeMosaicGrid(const Size(200, 200), 3);
      expect(sq3.kind, MosaicLayoutKind.asymmetricThree);
      expect(sq3.tileCount, 3);

      final sq4 = computeMosaicGrid(const Size(200, 200), 4);
      expect(sq4.kind, MosaicLayoutKind.grid);
      expect(sq4.cols, 2);
      expect(sq4.rows, 2);
      expect(sq4.tileCount, 4);

      // Typical card (<= 260px) caps cleanly at 2x2 even with 9 images.
      final sq9Card = computeMosaicGrid(const Size(200, 200), 9);
      expect(sq9Card.cols, 2);
      expect(sq9Card.rows, 2);
      expect(sq9Card.tileCount, 4);

      // Large container (> 260px) expands to 3x3 when 9 images are available.
      final sq9Large = computeMosaicGrid(const Size(360, 360), 9);
      expect(sq9Large.cols, 3);
      expect(sq9Large.rows, 3);
      expect(sq9Large.tileCount, 9);
    });

    test('adapts 2:1 wide containers', () {
      final wide2 = computeMosaicGrid(const Size(240, 120), 2);
      expect(wide2.cols, 2);
      expect(wide2.rows, 1);

      final wide3 = computeMosaicGrid(const Size(240, 120), 3);
      expect(wide3.cols, 3);
      expect(wide3.rows, 1);

      final wide8 = computeMosaicGrid(const Size(240, 120), 8);
      expect(wide8.cols, 4);
      expect(wide8.rows, 2);
    });

    test('adapts 3:1 banner containers', () {
      final banner3 = computeMosaicGrid(const Size(360, 120), 3);
      expect(banner3.cols, 3);
      expect(banner3.rows, 1);

      final banner4 = computeMosaicGrid(const Size(360, 120), 4);
      expect(banner4.cols, 4);
      expect(banner4.rows, 1);

      // On a 3:1 banner (360x120), 4x1 yields 90x120 (0.75 AR) vs 3x2 120x60 (2.0 AR).
      final banner6 = computeMosaicGrid(const Size(360, 120), 6);
      expect(banner6.cols, 4);
      expect(banner6.rows, 1);

      // On a taller banner (360x180) with 6 covers, 3x2 uses all 6 tiles cleanly.
      final tallBanner6 = computeMosaicGrid(const Size(360, 180), 6);
      expect(tallBanner6.cols, 3);
      expect(tallBanner6.rows, 2);
    });

    test('adapts 1:2 tall containers', () {
      final tall2 = computeMosaicGrid(const Size(120, 240), 2);
      expect(tall2.cols, 1);
      expect(tall2.rows, 2);

      final tall3 = computeMosaicGrid(const Size(120, 240), 3);
      expect(tall3.cols, 1);
      expect(tall3.rows, 3);

      final tall6 = computeMosaicGrid(const Size(120, 240), 6);
      expect(tall6.cols, 2);
      expect(tall6.rows, 3);
    });

    test('never exceeds available imageCount across matrix of sizes', () {
      final sizes = [
        const Size(40, 40),
        const Size(140, 140),
        const Size(240, 120),
        const Size(360, 120),
        const Size(120, 240),
        const Size(400, 400),
      ];
      for (final size in sizes) {
        for (var count = 0; count <= 9; count++) {
          final spec = computeMosaicGrid(size, count);
          expect(
            spec.tileCount,
            lessThanOrEqualTo(count),
            reason: 'size=$size count=$count produced $spec',
          );
        }
      }
    });
  });

  group('LyraCoverMosaic widget', () {
    testWidgets('renders fallback when empty or in mock mode', (tester) async {
      await tester.pumpWidget(
        _wrapWithApp(
          Center(
            child: LyraCoverMosaic(
              entityKey: 'playlist:pl-empty',
              isMockMode: true,
              loader: () async => const CoverTileSet.empty(
                entityId: 'pl-empty',
                entityType: 'playlist',
              ),
              width: 140.0,
              height: 140.0,
              fallback: const Text('EMPTY_FALLBACK'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('EMPTY_FALLBACK'), findsOneWidget);
    });

    testWidgets('renders custom single cover mode', (tester) async {
      await tester.pumpWidget(
        _wrapWithApp(
          Center(
            child: LyraCoverMosaic(
              entityKey: 'playlist:pl-custom',
              isMockMode: false,
              loader: () async => CoverTileSet(
                entityId: 'pl-custom',
                entityType: 'playlist',
                mode: CoverTileMode.custom,
                primary: _fakeTile(0),
              ),
              width: 140.0,
              height: 140.0,
              fallback: const Text('FALLBACK'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(LyraLocalImage), findsOneWidget);
    });

    testWidgets(
      'renders 3-tile asymmetric mosaic, deduplicates tiles, and reloads on revision',
      (tester) async {
        final revision = ValueNotifier<int>(0);
        addTearDown(revision.dispose);
        var loadCalls = 0;

        await tester.pumpWidget(
          _wrapWithApp(
            Center(
              child: LyraCoverMosaic(
                entityKey: 'playlist:pl-mosaic',
                isMockMode: false,
                revisionListenable: revision,
                loader: () async {
                  loadCalls++;
                  if (loadCalls == 1) {
                    // 3 unique tiles + 1 duplicate hash -> should render 3 tiles.
                    return CoverTileSet(
                      entityId: 'pl-mosaic',
                      entityType: 'playlist',
                      mode: CoverTileMode.mosaic,
                      tiles: [
                        _fakeTile(1),
                        _fakeTile(2),
                        _fakeTile(3),
                        _fakeTile(1),
                      ],
                    );
                  }
                  // On revision bump -> 4 unique tiles -> 2x2 grid.
                  return CoverTileSet(
                    entityId: 'pl-mosaic',
                    entityType: 'playlist',
                    mode: CoverTileMode.mosaic,
                    tiles: [
                      _fakeTile(1),
                      _fakeTile(2),
                      _fakeTile(3),
                      _fakeTile(4),
                    ],
                  );
                },
                width: 140.0,
                height: 140.0,
                fallback: const Text('FALLBACK'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(loadCalls, 1);
        expect(find.byType(LyraLocalImage), findsNWidgets(3));

        revision.value++;
        await tester.pumpAndSettle();
        expect(loadCalls, 2);
        expect(find.byType(LyraLocalImage), findsNWidgets(4));
      },
    );
  });

  group('LyraCoverImage revisionListenable', () {
    testWidgets('re-invokes loader when revisionListenable notifies', (
      tester,
    ) async {
      final revision = ValueNotifier<int>(0);
      addTearDown(revision.dispose);
      var loadCalls = 0;

      await tester.pumpWidget(
        _wrapWithApp(
          Center(
            child: LyraCoverImage(
              entityKey: 'album:alb-1',
              isMockMode: false,
              revisionListenable: revision,
              loader: () async {
                loadCalls++;
                return _fakeTile(loadCalls);
              },
              width: 80.0,
              height: 80.0,
              fallback: const Text('ALBUM_FALLBACK'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(loadCalls, 1);

      revision.value++;
      await tester.pumpAndSettle();
      expect(loadCalls, 2);
    });
  });

  group('CollectionDetailView artwork overlay and hero banner', () {
    testWidgets('invokes onManageArtwork and renders heroBannerImage', (
      tester,
    ) async {
      var manageArtworkTapped = false;

      await tester.pumpWidget(
        _wrapWithApp(
          SizedBox(
            width: 900.0,
            height: 600.0,
            child: CollectionDetailView(
              entityId: 'art-1',
              entityType: 'artist',
              keyPrefix: 'artist',
              backLabel: 'Artists',
              eyebrowLabel: 'ARTIST',
              title: 'Test Artist',
              artworkIcon: LucideIcons.mic2,
              defaultVisibleColumns: {TrackColumn.title},
              tracks: const [],
              onBack: () {},
              onManageArtwork: () => manageArtworkTapped = true,
              heroBannerImage: _fakeTile(99),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('artist_hero_banner_image')), findsOneWidget);
      await tester.tap(find.byKey(const Key('artist_hero_artwork')));
      await tester.pumpAndSettle();
      expect(manageArtworkTapped, isTrue);
    });
  });

  group('AudioInspectorDrawer real-image preview & artwork action', () {
    testWidgets(
      'uses LyraLocalImage in image preview surface and lightbox with fallback',
      (tester) async {
        final imageAsset = Asset(
          fileHash: 'img-file-hash-001',
          mimeType: 'image/jpeg',
          assetType: 'image',
          fileSize: 123456,
          createdAt: DateTime(2026, 1, 1),
        );

        await tester.pumpWidget(
          _wrapWithApp(
            SizedBox(
              width: 420.0,
              height: 700.0,
              child: AudioInspectorDrawer(asset: imageAsset, onClose: () {}),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('image_preview_local_image')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('image_preview_inkwell')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('image_lightbox_local_image')),
          findsOneWidget,
        );
      },
    );

    testWidgets('wires optional onManageArtwork on track inspector thumbnail', (
      tester,
    ) async {
      var manageArtworkCalled = false;
      final track = Track(
        id: 'trk-001',
        title: 'Test Track',
        artistName: 'Test Artist',
        albumTitle: 'Test Album',
        pcmHash: 'pcm-001',
      );

      await tester.pumpWidget(
        _wrapWithApp(
          SizedBox(
            width: 420.0,
            height: 700.0,
            child: AudioInspectorDrawer(
              track: track,
              onClose: () {},
              onManageArtwork: () => manageArtworkCalled = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('inspector_manage_artwork_button')),
      );
      await tester.pumpAndSettle();
      expect(manageArtworkCalled, isTrue);
    });
  });

  group('Manage Artwork hooks in ArtistDetailView & NowPlayingView', () {
    testWidgets(
      'ArtistDetailView album shelf exposes Manage Artwork context menu item',
      (tester) async {
        Album? managedAlbum;
        const artist = Artist(id: 'art-1', name: 'Test Artist');
        final album = Album(
          id: 'alb-1',
          title: 'Shelf Album',
          artist: 'Test Artist',
          year: 2024,
          coverColor: const Color(0xFF334155),
          trackCount: 1,
        );

        await tester.pumpWidget(
          _wrapWithApp(
            SizedBox(
              width: 1000.0,
              height: 700.0,
              child: ArtistDetailView(
                artist: artist,
                albums: [album],
                tracks: const [],
                onBack: () {},
                onManageAlbumArtwork: (a) => managedAlbum = a,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final albumCard = find.byKey(const Key('artist_album_card_alb-1'));
        expect(albumCard, findsOneWidget);
        await tester.tap(albumCard, buttons: kSecondaryButton);
        await tester.pumpAndSettle();

        final menuItem = find.text('Edit Cover...');
        expect(menuItem, findsOneWidget);
        await tester.tap(menuItem);
        await tester.pumpAndSettle();
        expect(managedAlbum?.id, 'alb-1');
      },
    );

    testWidgets(
      'NowPlayingView forwards onManageArtwork to AudioInspectorContent',
      (tester) async {
        var manageArtworkCalled = false;
        final track = Track(
          id: 'trk-np-1',
          title: 'Now Playing Track',
          artistName: 'NP Artist',
          albumTitle: 'NP Album',
          pcmHash: 'pcm-np-1',
        );
        final playbackController = PlaybackQueueController();
        addTearDown(playbackController.dispose);

        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          _wrapWithApp(
            NowPlayingView(
              track: track,
              playbackController: playbackController,
              onCollapse: () {},
              initialTabIndex: 2,
              onManageArtwork: () => manageArtworkCalled = true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final btn = find.byKey(const Key('inspector_manage_artwork_button'));
        expect(btn, findsOneWidget);
        await tester.tap(btn);
        await tester.pumpAndSettle();
        expect(manageArtworkCalled, isTrue);
      },
    );
  });

  group('Raster performance & offstage TickerMode deferral', () {
    testWidgets(
      'LyraCoverImage defers revision reload while offstage and flushes when visible',
      (tester) async {
        final revision = ValueNotifier<int>(0);
        addTearDown(revision.dispose);
        var loadCalls = 0;

        Widget buildTree({required bool visible}) => _wrapWithApp(
          TickerMode(
            enabled: visible,
            child: Center(
              child: LyraCoverImage(
                entityKey: 'album:alb-offstage',
                isMockMode: false,
                revisionListenable: revision,
                loader: () async {
                  loadCalls++;
                  return _fakeTile(loadCalls);
                },
                width: 80.0,
                height: 80.0,
                fallback: const Text('FALLBACK'),
              ),
            ),
          ),
        );

        await tester.pumpWidget(buildTree(visible: true));
        await tester.pumpAndSettle();
        expect(loadCalls, 1);

        // Move offstage (simulating inactive IndexedStack tab).
        await tester.pumpWidget(buildTree(visible: false));
        await tester.pump();

        // Increment revision while offstage -> MUST NOT trigger loader.
        revision.value++;
        await tester.pump();
        expect(loadCalls, 1);

        // Return to visible -> pending revision flushes immediately.
        await tester.pumpWidget(buildTree(visible: true));
        await tester.pumpAndSettle();
        expect(loadCalls, 2);
      },
    );

    testWidgets(
      'LyraCoverMosaic defers revision reload while offstage and flushes when visible',
      (tester) async {
        final revision = ValueNotifier<int>(0);
        addTearDown(revision.dispose);
        var loadCalls = 0;

        Widget buildTree({required bool visible}) => _wrapWithApp(
          TickerMode(
            enabled: visible,
            child: Center(
              child: LyraCoverMosaic(
                entityKey: 'playlist:pl-offstage',
                isMockMode: false,
                revisionListenable: revision,
                loader: () async {
                  loadCalls++;
                  return CoverTileSet(
                    entityId: 'pl-offstage',
                    entityType: 'playlist',
                    mode: CoverTileMode.mosaic,
                    tiles: [_fakeTile(1), _fakeTile(2)],
                  );
                },
                width: 140.0,
                height: 140.0,
                fallback: const Text('FALLBACK'),
              ),
            ),
          ),
        );

        await tester.pumpWidget(buildTree(visible: true));
        await tester.pumpAndSettle();
        expect(loadCalls, 1);

        await tester.pumpWidget(buildTree(visible: false));
        await tester.pump();

        revision.value++;
        await tester.pump();
        expect(loadCalls, 1);

        await tester.pumpWidget(buildTree(visible: true));
        await tester.pumpAndSettle();
        expect(loadCalls, 2);
      },
    );

    testWidgets(
      'CollectionDetailView hero banner uses direct LyraLocalImage opacity (no saveLayer Opacity)',
      (tester) async {
        await tester.pumpWidget(
          _wrapWithApp(
            SizedBox(
              width: 900.0,
              height: 600.0,
              child: CollectionDetailView(
                entityId: 'art-banner-1',
                entityType: 'artist',
                keyPrefix: 'artist',
                backLabel: 'Artists',
                eyebrowLabel: 'ARTIST',
                title: 'Banner Artist',
                artworkIcon: LucideIcons.mic2,
                defaultVisibleColumns: {TrackColumn.title},
                tracks: const [],
                onBack: () {},
                onManageArtwork: () {},
                heroBannerImage: _fakeTile(42),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final bannerFinder = find.byKey(const Key('artist_hero_banner_image'));
        expect(bannerFinder, findsOneWidget);
        final bannerWidget = tester.widget<LyraLocalImage>(bannerFinder);
        expect(bannerWidget.opacity, closeTo(0.28, 1e-6));
        expect(
          find.ancestor(of: bannerFinder, matching: find.byType(Opacity)),
          findsNothing,
        );
        expect(find.text('Edit Images'), findsOneWidget);
      },
    );
  });

  group('WorksView mosaic & Edit Cover context menu', () {
    testWidgets(
      'WorksView renders LyraCoverMosaic in card & list views and exposes Edit Cover',
      (tester) async {
        Work? managedWork;
        final work = Work(
          id: 'wrk-1',
          title: 'Symphony No. 9',
          composer: 'Beethoven',
        );

        await tester.pumpWidget(
          _wrapWithApp(
            SizedBox(
              width: 1000.0,
              height: 700.0,
              child: WorksView(
                works: [work],
                viewMode: LibraryViewMode.card,
                onManageArtwork: (w) => managedWork = w,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(LyraCoverMosaic), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('work_card_wrk-1')),
          buttons: kSecondaryButton,
        );
        await tester.pumpAndSettle();
        expect(find.text('Edit Cover...'), findsOneWidget);
        await tester.tap(find.text('Edit Cover...'));
        await tester.pumpAndSettle();
        expect(managedWork?.id, 'wrk-1');

        // Also verify list view renders 32x32 LyraCoverMosaic thumbnail.
        await tester.pumpWidget(
          _wrapWithApp(
            SizedBox(
              width: 1000.0,
              height: 700.0,
              child: WorksView(
                works: [work],
                viewMode: LibraryViewMode.list,
                onManageArtwork: (w) => managedWork = w,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(LyraCoverMosaic), findsOneWidget);
      },
    );
  });
}
