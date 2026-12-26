// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/core/bridge/demo_lyra_bridge.dart';
import 'package:ui/design_system/contracts/lyra_contracts.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/widgets/lyra_badge.dart';
import 'package:ui/design_system/widgets/lyra_toast.dart';
import 'package:ui/design_system/widgets/lyra_tooltip.dart';
import 'package:ui/features/inspector/audio_inspector_drawer.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/player/controllers/playback_queue_controller.dart';
import 'package:ui/features/player/models/lyrics.dart';
import 'package:ui/features/player/views/components/lyrics_tab.dart';
import 'package:ui/features/player/views/components/media_viewport.dart';
import 'package:ui/features/player/views/components/song_artwork_card.dart';
import 'package:ui/features/player/views/components/up_next_tab.dart';
import 'package:ui/features/player/views/components/video_surface_card.dart';
import 'package:ui/features/player/views/now_playing_view.dart';
import 'package:ui/features/services/core_music_service.dart';
import 'package:ui/features/services/music_service.dart';
import 'package:ui/features/settings/services/preferences_service.dart';
import 'package:ui/features/shell/player_bar.dart';
import 'package:ui/features/tracks/tracks_view.dart'
    show TrackColumn, TrackCoverThumbnail;

import 'helpers/stub_lyra_bridge.dart';

const _sampleLrcLyrics = '''
[00:00.00]Hotel California (Live on MTV 1994) - Eagles
[00:04.00]Soundwaves drifting through the digital sea
[00:10.00]Every frequency aligning in place
[00:16.00]Melodies echoing across cyberspace
[00:22.00]Bit-perfect playback, crystal clear
[00:28.00]Feel the rhythm in your soul
[00:34.00]Let the music take control
[00:40.00]Lyra audio engine in harmony''';

const _sampleLyricsRecords = <Map<String, dynamic>>[
  {
    'text_hash': 'hash_sample_lrc',
    'file_hash': 'file_sample_lrc',
    'role': 'lyrics',
    'format': 'lrc',
    'language': 'en',
  },
];

Future<StubLyraBridge> _createLyricsStubBridge({
  List<Map<String, dynamic>>? entityTexts,
  Map<String, dynamic> Function(Map<String, dynamic> params)? onGetText,
}) async {
  final bridge = StubLyraBridge.permissive();
  await bridge.initialize();
  addTearDown(bridge.dispose);
  bridge.onCommand('text.get_entity_texts', (_) {
    return {
      'code': 200,
      'status': 'success',
      'data': entityTexts ?? <dynamic>[],
    };
  });
  if (onGetText != null) {
    bridge.onCommand('text.get', onGetText);
  }
  return bridge;
}

Map<String, dynamic> _sampleLyricsResponse(Map<String, dynamic> _) => {
  'code': 200,
  'status': 'success',
  'data': {
    'text_hash': 'hash_sample_lrc',
    'file_hash': 'file_sample_lrc',
    'role': 'lyrics',
    'format': 'lrc',
    'language': 'en',
    'content': _sampleLrcLyrics,
  },
};

Widget _buildNowPlayingTest({
  required PlaybackQueueController playbackController,
  Track? track,
  VoidCallback? onCollapse,
  String? queueSource,
  ValueNotifier<ThemeMode>? themeNotifier,
  double? videoAspectRatio,
  Widget? customVideoPlayer,
  String? videoTag,
  LyricsData? lyrics,
  ValueNotifier<int>? selectedTabNotifier,
  MusicService? musicService,
  void Function(Track track)? onAddToPlaylist,
  void Function(Track track)? onInspectAudio,
  void Function(Track updatedTrack)? onTrackUpdated,
  void Function(String newPcmHash)? onActiveAudioChanged,
  ValueChanged<String>? onGoToAlbum,
  ValueChanged<String>? onGoToArtist,
  PreferencesService? preferencesService,
}) {
  final themeModeNotifier =
      themeNotifier ?? ValueNotifier<ThemeMode>(ThemeMode.dark);
  const factory = ShadcnFactory();

  return ShadApp(
    title: 'Lyra Test',
    debugShowCheckedModeBanner: false,
    home: ValueListenableBuilder<ThemeMode>(
      valueListenable: themeModeNotifier,
      builder: (context, themeMode, _) {
        final isDark = themeMode == ThemeMode.dark;
        final tokens = isDark
            ? LyraThemeTokens.dark()
            : LyraThemeTokens.light();
        final shadTheme = ShadThemeData(
          brightness: isDark ? Brightness.dark : Brightness.light,
          colorScheme: isDark
              ? const ShadZincColorScheme.dark()
              : const ShadZincColorScheme.light(),
        );

        return ShadTheme(
          data: shadTheme,
          child: LyraDesignSystemScope(
            factory: factory,
            tokens: tokens,
            themeModeNotifier: themeModeNotifier,
            child: Scaffold(
              body: NowPlayingView(
                track: track ?? playbackController.currentTrack,
                playbackController: playbackController,
                onCollapse: onCollapse ?? () {},
                queueSource: queueSource,
                videoAspectRatio: videoAspectRatio,
                customVideoPlayer: customVideoPlayer,
                videoTag: videoTag,
                lyrics: lyrics,
                selectedTabNotifier: selectedTabNotifier,
                musicService: musicService,
                onAddToPlaylist: onAddToPlaylist,
                onInspectAudio: onInspectAudio,
                onTrackUpdated: onTrackUpdated,
                onActiveAudioChanged: onActiveAudioChanged,
                onGoToAlbum: onGoToAlbum,
                onGoToArtist: onGoToArtist,
                preferencesService: preferencesService,
              ),
            ),
          ),
        );
      },
    ),
  );
}

Widget _buildVideoCardTest({
  required Track? track,
  required PlaybackQueueController playbackController,
  double? aspectRatio,
  String? videoTag,
  Widget? customVideoPlayer,
  ThemeMode themeMode = ThemeMode.dark,
  double? maxWidth,
}) {
  final isDark = themeMode == ThemeMode.dark;
  final themeModeNotifier = ValueNotifier<ThemeMode>(themeMode);
  const factory = ShadcnFactory();
  final tokens = isDark ? LyraThemeTokens.dark() : LyraThemeTokens.light();
  final shadTheme = ShadThemeData(
    brightness: isDark ? Brightness.dark : Brightness.light,
    colorScheme: isDark
        ? const ShadZincColorScheme.dark()
        : const ShadZincColorScheme.light(),
  );
  final card = VideoSurfaceCard(
    track: track,
    playbackController: playbackController,
    aspectRatio: aspectRatio,
    videoTag: videoTag,
    customVideoPlayer: customVideoPlayer,
  );

  return ShadApp(
    title: 'Lyra Test',
    debugShowCheckedModeBanner: false,
    home: ShadTheme(
      data: shadTheme,
      child: LyraDesignSystemScope(
        factory: factory,
        tokens: tokens,
        themeModeNotifier: themeModeNotifier,
        child: Scaffold(
          body: Center(
            child: maxWidth != null
                ? SizedBox(width: maxWidth, child: card)
                : card,
          ),
        ),
      ),
    ),
  );
}

Widget _buildMediaViewportTest({
  required Track? track,
  required PlaybackQueueController playbackController,
  MediaViewportMode initialMode = MediaViewportMode.song,
  ValueChanged<MediaViewportMode>? onModeChanged,
  Widget? customVideoPlayer,
  String? videoTag,
  ThemeMode themeMode = ThemeMode.dark,
}) {
  final isDark = themeMode == ThemeMode.dark;
  final themeModeNotifier = ValueNotifier<ThemeMode>(themeMode);
  const factory = ShadcnFactory();
  final tokens = isDark ? LyraThemeTokens.dark() : LyraThemeTokens.light();
  final shadTheme = ShadThemeData(
    brightness: isDark ? Brightness.dark : Brightness.light,
    colorScheme: isDark
        ? const ShadZincColorScheme.dark()
        : const ShadZincColorScheme.light(),
  );

  return ShadApp(
    title: 'Lyra Test',
    debugShowCheckedModeBanner: false,
    home: ShadTheme(
      data: shadTheme,
      child: LyraDesignSystemScope(
        factory: factory,
        tokens: tokens,
        themeModeNotifier: themeModeNotifier,
        child: Scaffold(
          body: MediaViewport(
            track: track,
            playbackController: playbackController,
            initialMode: initialMode,
            onModeChanged: onModeChanged,
            customVideoPlayer: customVideoPlayer,
            videoTag: videoTag,
          ),
        ),
      ),
    ),
  );
}

Widget _buildPlayerBarTest({
  Track? currentTrack,
  bool isPlaying = false,
  bool isNowPlayingExpanded = false,
  VoidCallback? onExpandNowPlaying,
}) {
  final themeModeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
  const factory = ShadcnFactory();
  final tokens = LyraThemeTokens.dark();
  final shadTheme = ShadThemeData(
    brightness: Brightness.dark,
    colorScheme: const ShadZincColorScheme.dark(),
  );

  return ShadApp(
    title: 'Lyra Test',
    debugShowCheckedModeBanner: false,
    home: ShadTheme(
      data: shadTheme,
      child: LyraDesignSystemScope(
        factory: factory,
        tokens: tokens,
        themeModeNotifier: themeModeNotifier,
        child: Scaffold(
          body: LyraPlayerBar(
            currentTrack: currentTrack,
            isPlaying: isPlaying,
            currentPosition: const Duration(seconds: 45),
            volume: 0.8,
            isNowPlayingExpanded: isNowPlayingExpanded,
            onTogglePlay: () {},
            onNext: () {},
            onPrevious: () {},
            onSeek: (_) {},
            onVolumeChanged: (_) {},
            onExpandNowPlaying: onExpandNowPlaying,
          ),
        ),
      ),
    ),
  );
}

void main() {
  const track1 = Track(
    id: 'trk-001',
    title: 'Hotel California (Live on MTV 1994)',
    artistName: 'Eagles',
    albumTitle: 'Hell Freezes Over',
    durationMs: 432000,
    format: 'FLAC',
    sampleRate: 96000,
    bitDepth: 24,
    ytmId: 'BciS5krYL80',
    verified: true,
  );

  const track2 = Track(
    id: 'trk-002',
    title: 'So What',
    artistName: 'Miles Davis',
    albumTitle: 'Kind of Blue',
    durationMs: 562000,
    format: 'FLAC',
    sampleRate: 192000,
    bitDepth: 24,
    verified: true,
  );

  const track3 = Track(
    id: 'trk-003',
    title: 'Giorgio by Moroder',
    artistName: 'Daft Punk',
    albumTitle: 'Random Access Memories',
    durationMs: 544000,
    format: 'FLAC',
    sampleRate: 88200,
    bitDepth: 24,
    verified: true,
  );

  group('NowPlayingView - Song Mode & Metadata Display', () {
    testWidgets(
      'renders track title, artist, album, and SongArtworkCard by default',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1, contextQueue: [track1, track2]);

        await tester.pumpWidget(
          _buildNowPlayingTest(playbackController: controller),
        );
        await tester.pumpAndSettle();

        // Zero top bar clutter - floating collapse button
        expect(find.text('Now Playing'), findsNothing);
        expect(find.text('Collapse'), findsOneWidget);

        // Media Viewport in Song mode
        expect(find.byType(MediaViewport), findsOneWidget);
        expect(find.byType(SongArtworkCard), findsOneWidget);
        expect(find.byType(VideoSurfaceCard), findsNothing);

        // Fallback disc icon in artwork
        expect(find.byIcon(LucideIcons.disc), findsOneWidget);
      },
    );
  });

  group('NowPlayingView - Song vs Video Mode Toggling', () {
    testWidgets('hides Song/Video toggle when no customVideoPlayer is provided', (
      tester,
    ) async {
      final controller = PlaybackQueueController(autoStartTimer: false);
      addTearDown(controller.dispose);
      controller.play(track1, contextQueue: [track1, track2]);

      await tester.pumpWidget(
        _buildNowPlayingTest(playbackController: controller),
      );
      await tester.pumpAndSettle();

      expect(find.byType(SongArtworkCard), findsOneWidget);
      expect(find.byType(VideoSurfaceCard), findsNothing);
      expect(find.text('Video'), findsNothing);
      expect(find.text('Video (Preview)'), findsNothing);
      expect(find.text('MV 1080p'), findsNothing);
    });

    testWidgets(
      'switches between SongArtworkCard and VideoSurfaceCard when player is supplied',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1, contextQueue: [track1, track2]);

        await tester.pumpWidget(
          _buildNowPlayingTest(
            playbackController: controller,
            customVideoPlayer: const SizedBox(
              key: Key('fake_video_player'),
              width: 320,
              height: 180,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(SongArtworkCard), findsOneWidget);
        expect(find.byType(VideoSurfaceCard), findsNothing);

        final videoTab = find.text('Video');
        expect(videoTab, findsOneWidget);
        await tester.tap(videoTab);
        await tester.pumpAndSettle();

        expect(find.byType(VideoSurfaceCard), findsOneWidget);
        expect(find.byKey(const Key('fake_video_player')), findsOneWidget);
        expect(find.byType(SongArtworkCard), findsNothing);
        expect(find.text('MV 1080p'), findsNothing);
        expect(find.textContaining('unavailable'), findsNothing);

        final songTab = find.text('Song');
        expect(songTab, findsOneWidget);
        await tester.tap(songTab);
        await tester.pumpAndSettle();

        expect(find.byType(SongArtworkCard), findsOneWidget);
        expect(find.byType(VideoSurfaceCard), findsNothing);
      },
    );

    testWidgets(
      'VideoSurfaceCard shows resolution-free honest fallback without player',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1, contextQueue: [track1, track2]);

        await tester.pumpWidget(
          _buildVideoCardTest(track: track1, playbackController: controller),
        );
        await tester.pumpAndSettle();

        expect(find.text('MV 1080p'), findsNothing);
        expect(find.text('YouTube Music'), findsOneWidget);
        expect(
          find.text('Video playback unavailable. YouTube Music ID: BciS5krYL80'),
          findsOneWidget,
        );

        await tester.pumpWidget(
          _buildVideoCardTest(track: track2, playbackController: controller),
        );
        await tester.pumpAndSettle();

        expect(find.text('Video unavailable'), findsOneWidget);
        expect(
          find.text('No video player is configured for this track.'),
          findsOneWidget,
        );
      },
    );
  });

  group('NowPlayingView - UpNextTab & Queue Interactions', () {
    testWidgets('renders queue tracks and plays selected track upon click', (
      tester,
    ) async {
      final controller = PlaybackQueueController(autoStartTimer: false);
      addTearDown(controller.dispose);
      controller.play(track1, contextQueue: [track1, track2, track3]);

      await tester.pumpWidget(
        _buildNowPlayingTest(
          playbackController: controller,
          queueSource: 'Playing from Album: Hell Freezes Over',
        ),
      );
      await tester.pumpAndSettle();

      // Queue header
      expect(find.text('Up next'), findsOneWidget);
      expect(
        find.text('3'),
        findsNWidgets(2),
      ); // Queue count badge & track 3 index
      expect(
        find.text('Playing from Album: Hell Freezes Over'),
        findsOneWidget,
      );

      // Active track has volume indicator
      expect(find.byIcon(LucideIcons.volume2), findsOneWidget);

      // Track 2 in the queue
      final track2Finder = find.text('So What');
      expect(track2Finder, findsOneWidget);

      // Click track 2 in queue
      await tester.tap(track2Finder);
      await tester.pumpAndSettle();

      // Current track switched to track 2
      expect(controller.currentTrack, equals(track2));
      expect(controller.currentIndex, equals(1));

      // Verify queue items are isolated within RepaintBoundary
      final track2Repaint = find.ancestor(
        of: track2Finder,
        matching: find.byType(RepaintBoundary),
      );
      expect(track2Repaint, findsWidgets);
    });

    testWidgets(
      'permanent remove x button and grip handles are no longer rendered in rows',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1, contextQueue: [track1, track2, track3]);

        await tester.pumpWidget(
          _buildNowPlayingTest(playbackController: controller),
        );
        await tester.pumpAndSettle();

        // Verify no permanent 'x' buttons or gripVertical icons exist in the row trailing areas
        expect(find.byIcon(LucideIcons.x), findsNothing);
        expect(find.byIcon(LucideIcons.gripVertical), findsNothing);

        // Verify clean duration display in the trailing area for each track in UpNextTab
        final upNextFinder = find.byType(UpNextTab);
        expect(
          find.descendant(
            of: upNextFinder,
            matching: find.text(track1.formattedDuration),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: upNextFinder,
            matching: find.text(track2.formattedDuration),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: upNextFinder,
            matching: find.text(track3.formattedDuration),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'right-clicking a row opens context menu with actions and removing from queue works',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1, contextQueue: [track1, track2, track3]);

        await tester.pumpWidget(
          _buildNowPlayingTest(playbackController: controller),
        );
        await tester.pumpAndSettle();

        expect(controller.queue.length, equals(3));

        // Right-click on track 3
        final track3Finder = find.text('Giorgio by Moroder');
        await tester.tap(
          track3Finder,
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();

        // Verify context menu items are present
        expect(find.text('Play Now'), findsOneWidget);
        expect(find.text('Play Next'), findsOneWidget);
        expect(find.text('Remove from Queue'), findsOneWidget);

        // Tap "Remove from Queue"
        await tester.tap(find.text('Remove from Queue'));
        await tester.pumpAndSettle();

        expect(controller.queue.length, equals(2));
        expect(controller.queue.contains(track3), isFalse);
      },
    );

    testWidgets(
      'context menu actions invoke playback controls and custom callbacks',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1, contextQueue: [track1, track2, track3]);

        Track? addedToPlaylistTrack;
        Track? inspectedTrack;

        await tester.pumpWidget(
          _buildNowPlayingTest(
            playbackController: controller,
            onAddToPlaylist: (track) => addedToPlaylistTrack = track,
            onInspectAudio: (track) => inspectedTrack = track,
          ),
        );
        await tester.pumpAndSettle();

        // Right click track 2 to test "Play Now"
        await tester.tap(
          find.text('So What'),
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        expect(find.text('Play Now'), findsOneWidget);
        expect(find.text('Add to Playlist...'), findsOneWidget);
        expect(find.text('Inspect Audio...'), findsOneWidget);

        await tester.tap(find.text('Play Now'));
        await tester.pumpAndSettle();

        expect(controller.currentTrack, equals(track2));

        // Right click track 3 to test "Play Next"
        await tester.tap(
          find.text('Giorgio by Moroder'),
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Play Next'));
        await tester.pumpAndSettle();

        // After playNext on track3 (when current is track2), track3 is next after track2
        expect(controller.queue[1], equals(track2));
        expect(controller.queue[2], equals(track3));

        // Right click track 2 to test "Add to Playlist..."
        await tester.tap(
          find.text('So What'),
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Add to Playlist...'));
        await tester.pumpAndSettle();
        expect(addedToPlaylistTrack, equals(track2));

        // Right click track 2 to test "Inspect Audio..."
        await tester.tap(
          find.text('So What'),
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Inspect Audio...'));
        await tester.pumpAndSettle();
        expect(inspectedTrack, equals(track2));
      },
    );

    testWidgets(
      'UpNextTab context menu includes Go to Album and Go to Artist and triggers callbacks',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1, contextQueue: [track1, track2, track3]);

        String? goToAlbumTitle;
        String? goToArtistName;

        await tester.pumpWidget(
          _buildNowPlayingTest(
            playbackController: controller,
            onGoToAlbum: (a) => goToAlbumTitle = a,
            onGoToArtist: (a) => goToArtistName = a,
          ),
        );
        await tester.pumpAndSettle();

        // Right-click track 1
        await tester.tap(
          find.text(track1.displayTitle),
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();

        expect(find.text('Go to Album'), findsOneWidget);
        expect(find.text('Go to Artist'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(ShadContextMenu),
            matching: find.byIcon(LucideIcons.disc),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(ShadContextMenu),
            matching: find.byIcon(LucideIcons.mic2),
          ),
          findsOneWidget,
        );

        // Tap Go to Album
        await tester.tap(find.text('Go to Album'));
        await tester.pumpAndSettle();
        expect(goToAlbumTitle, equals(track1.album));
        expect(find.text('Go to Album'), findsNothing);

        // Right-click again and tap Go to Artist
        await tester.tap(
          find.text(track1.displayTitle),
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Go to Artist'));
        await tester.pumpAndSettle();
        expect(goToArtistName, equals(track1.artist));
        expect(find.text('Go to Artist'), findsNothing);
      },
    );

    testWidgets(
      'UpNextTab right-clicking row 1 then row 2 transfers context menu without residual menu',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1, contextQueue: [track1, track2, track3]);

        String? selectedAlbum;

        await tester.pumpWidget(
          _buildNowPlayingTest(
            playbackController: controller,
            onGoToAlbum: (a) => selectedAlbum = a,
          ),
        );
        await tester.pumpAndSettle();

        // 1. Right click on Row 3 (Giorgio by Moroder)
        await tester.tap(
          find.text('Giorgio by Moroder'),
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();

        expect(find.text('Play Now'), findsOneWidget);
        expect(find.text('Go to Album'), findsOneWidget);

        // 2. Right click on Row 2 (So What) which is above Row 3 without closing Row 3's menu first
        await tester.tap(
          find.text('So What'),
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();

        // Should have exactly one context menu open, no residual menu
        expect(find.text('Play Now'), findsOneWidget);
        expect(find.text('Go to Album'), findsOneWidget);

        // Tap Go to Album - should act on Track 2 (Kind of Blue)
        await tester.tap(find.text('Go to Album'));
        await tester.pumpAndSettle();

        expect(selectedAlbum, equals(track2.album));
        expect(find.text('Go to Album'), findsNothing);
      },
    );

    testWidgets(
      'UpNextTab left-clicking another row dismisses context menu and plays that row',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1, contextQueue: [track1, track2, track3]);

        await tester.pumpWidget(
          _buildNowPlayingTest(playbackController: controller),
        );
        await tester.pumpAndSettle();

        // 1. Right click on Row 3 (Giorgio by Moroder)
        await tester.tap(
          find.text('Giorgio by Moroder'),
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();

        expect(find.text('Play Now'), findsOneWidget);

        // 2. Left click on Row 2 (So What) which is unoccluded above Row 3
        await tester.tap(find.text('So What'));
        await tester.pumpAndSettle();

        // Context menu should be dismissed immediately
        expect(find.text('Play Now'), findsNothing);

        // Active queue item should be index 1 (track2)
        expect(controller.currentIndex, equals(1));
      },
    );

    testWidgets(
      'UpNextTab scrolling the queue list dismisses the context menu',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        final manyTracks = List.generate(
          30,
          (i) => Track(
            id: 'qi_$i',
            title: 'Queue Track $i',
            artistName: 'Artist $i',
            albumTitle: 'Album $i',
            durationMs: 180000,
          ),
        );
        controller.play(manyTracks[0], contextQueue: manyTracks);

        await tester.pumpWidget(
          _buildNowPlayingTest(playbackController: controller),
        );
        await tester.pumpAndSettle();

        // 1. Right click on first queue item
        await tester.tap(
          find.text('Queue Track 0'),
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();

        expect(find.text('Play Now'), findsOneWidget);

        // 2. Scroll the queue list downwards
        await tester.drag(
          find.byType(ReorderableListView),
          const Offset(0, -100),
        );
        await tester.pumpAndSettle();

        // Context menu should be dismissed
        expect(find.text('Play Now'), findsNothing);
      },
    );

    testWidgets('clears queue when clicking clear queue button', (
      tester,
    ) async {
      final controller = PlaybackQueueController(autoStartTimer: false);
      addTearDown(controller.dispose);
      controller.play(track1, contextQueue: [track1, track2]);

      await tester.pumpWidget(
        _buildNowPlayingTest(playbackController: controller),
      );
      await tester.pumpAndSettle();

      final clearBtn = find.byIcon(LucideIcons.trash2);
      expect(clearBtn, findsOneWidget);
      await tester.tap(clearBtn);
      await tester.pumpAndSettle();

      expect(controller.queue, isEmpty);
      expect(find.text('Queue is empty'), findsOneWidget);
    });

    testWidgets(
      'queue items respond to mouse hover events with localized hover state',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1, contextQueue: [track1, track2, track3]);

        await tester.pumpWidget(
          _buildNowPlayingTest(playbackController: controller),
        );
        await tester.pumpAndSettle();

        final track2Finder = find.text('So What');
        expect(track2Finder, findsOneWidget);

        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await gesture.addPointer(location: Offset.zero);
        addTearDown(gesture.removePointer);

        // Hover over track 2 item
        await gesture.moveTo(tester.getCenter(track2Finder));
        await tester.pumpAndSettle();

        expect(track2Finder, findsOneWidget);

        // Hover exit
        await gesture.moveTo(Offset.zero);
        await tester.pumpAndSettle();

        expect(track2Finder, findsOneWidget);
      },
    );

    testWidgets(
      'Light Theme: Up Next rows have transparent backgrounds by default with only hovered item receiving alpha highlight and current track using border',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1, contextQueue: [track1, track2, track3]);

        final lightThemeNotifier = ValueNotifier<ThemeMode>(ThemeMode.light);
        addTearDown(lightThemeNotifier.dispose);
        final lightTokens = LyraThemeTokens.light();

        await tester.pumpWidget(
          _buildNowPlayingTest(
            playbackController: controller,
            themeNotifier: lightThemeNotifier,
          ),
        );
        await tester.pumpAndSettle();

        final queueItemIds = controller.queueItemIds;
        final track1Key = ValueKey('queue_item_${queueItemIds[0]}');
        final track2Key = ValueKey('queue_item_${queueItemIds[1]}');

        BoxDecoration getRowDecoration(Key rowKey) {
          final container = tester.widget<AnimatedContainer>(
            find.descendant(
              of: find.byKey(rowKey),
              matching: find.byType(AnimatedContainer),
            ),
          );
          return container.decoration as BoxDecoration;
        }

        // 1. Initial State (No hover):
        // Current playing track (track1) has subtle background tint (alpha 0.35) and 1px border
        final track1InitialDeco = getRowDecoration(track1Key);
        expect(
          track1InitialDeco.color,
          equals(lightTokens.secondary.withValues(alpha: 0.35)),
        );
        expect(
          track1InitialDeco.border,
          equals(Border.all(color: lightTokens.border, width: 1.0)),
        );

        // Non-playing track (track2) has zero-alpha background sharing secondary RGB and no border
        final track2InitialDeco = getRowDecoration(track2Key);
        expect(
          track2InitialDeco.color,
          equals(lightTokens.secondary.withValues(alpha: 0.0)),
        );
        expect(track2InitialDeco.border, isNull);

        // 2. Hover over track2:
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await gesture.addPointer(location: Offset.zero);
        addTearDown(gesture.removePointer);

        await gesture.moveTo(tester.getCenter(find.byKey(track2Key)));
        await tester.pumpAndSettle();

        // Track 2 receives 50% alpha hover highlight
        final track2HoverDeco = getRowDecoration(track2Key);
        expect(
          track2HoverDeco.color,
          equals(lightTokens.secondary.withValues(alpha: 0.5)),
        );

        // Track 1 (playing track) remains at 35% alpha subtle tint, NOT simultaneously highlighted or whitened!
        final track1DuringTrack2HoverDeco = getRowDecoration(track1Key);
        expect(
          track1DuringTrack2HoverDeco.color,
          equals(lightTokens.secondary.withValues(alpha: 0.35)),
        );

        // 3. Hover over track1 (current playing track):
        await gesture.moveTo(tester.getCenter(find.byKey(track1Key)));
        await tester.pumpAndSettle();

        // Track 1 receives deepened 65% alpha hover highlight
        final track1HoverDeco = getRowDecoration(track1Key);
        expect(
          track1HoverDeco.color,
          equals(lightTokens.secondary.withValues(alpha: 0.65)),
        );

        // Track 2 returns to zero-alpha secondary
        final track2PostHoverDeco = getRowDecoration(track2Key);
        expect(
          track2PostHoverDeco.color,
          equals(lightTokens.secondary.withValues(alpha: 0.0)),
        );
      },
    );

    testWidgets(
      'UpNextTab moving hover between rows preserves RGB channels without flashing dark gray during animation',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1, contextQueue: [track1, track2, track3]);

        final lightThemeNotifier = ValueNotifier<ThemeMode>(ThemeMode.light);
        addTearDown(lightThemeNotifier.dispose);
        final lightTokens = LyraThemeTokens.light();

        await tester.pumpWidget(
          _buildNowPlayingTest(
            playbackController: controller,
            themeNotifier: lightThemeNotifier,
          ),
        );
        await tester.pumpAndSettle();

        final queueItemIds = controller.queueItemIds;
        final track2Key = ValueKey('queue_item_${queueItemIds[1]}');
        final track3Key = ValueKey('queue_item_${queueItemIds[2]}');

        BoxDecoration getRowDecoration(Key rowKey) {
          final container = tester.widget<AnimatedContainer>(
            find.descendant(
              of: find.byKey(rowKey),
              matching: find.byType(AnimatedContainer),
            ),
          );
          return container.decoration as BoxDecoration;
        }

        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await gesture.addPointer(location: Offset.zero);
        addTearDown(gesture.removePointer);

        // Hover over track 2
        await gesture.moveTo(tester.getCenter(find.byKey(track2Key)));
        await tester.pumpAndSettle();

        expect(
          getRowDecoration(track2Key).color,
          equals(lightTokens.secondary.withValues(alpha: 0.5)),
        );

        // Move hover directly from track 2 to track 3
        await gesture.moveTo(tester.getCenter(find.byKey(track3Key)));
        // Pump halfway through the 120ms animation (60ms)
        await tester.pump(const Duration(milliseconds: 60));

        final track2MidDeco = getRowDecoration(track2Key);
        final track3MidDeco = getRowDecoration(track3Key);

        // Verify that intermediate RGB strictly matches tokens.secondary RGB (no dark gray dip towards 0,0,0)
        final expectedR = lightTokens.secondary.r;
        final expectedG = lightTokens.secondary.g;
        final expectedB = lightTokens.secondary.b;

        expect(track2MidDeco.color!.r, closeTo(expectedR, 0.01));
        expect(track2MidDeco.color!.g, closeTo(expectedG, 0.01));
        expect(track2MidDeco.color!.b, closeTo(expectedB, 0.01));

        expect(track3MidDeco.color!.r, closeTo(expectedR, 0.01));
        expect(track3MidDeco.color!.g, closeTo(expectedG, 0.01));
        expect(track3MidDeco.color!.b, closeTo(expectedB, 0.01));

        // Complete the animation
        await tester.pumpAndSettle();
        expect(
          getRowDecoration(track2Key).color,
          equals(lightTokens.secondary.withValues(alpha: 0.0)),
        );
        expect(
          getRowDecoration(track3Key).color,
          equals(lightTokens.secondary.withValues(alpha: 0.5)),
        );
      },
    );

    testWidgets(
      'whole-row dragging with movement >= 10px reorders queue in controller and view',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1, contextQueue: [track1, track2, track3]);

        await tester.pumpWidget(
          _buildNowPlayingTest(playbackController: controller),
        );
        await tester.pumpAndSettle();

        // Initial queue order: track1, track2, track3
        expect(controller.queue, equals([track1, track2, track3]));

        final track1PosBefore = tester.getTopLeft(
          find.text('Hotel California (Live on MTV 1994)'),
        );
        final track2PosBefore = tester.getTopLeft(find.text('So What'));
        expect(track1PosBefore.dy, lessThan(track2PosBefore.dy));

        // Drag the first item's row down past track2 (80px down)
        final start = tester.getCenter(
          find.text('Hotel California (Live on MTV 1994)'),
        );
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await gesture.addPointer(location: start);
        await gesture.down(start);
        await tester.pump();

        for (var i = 0; i < 8; i++) {
          await gesture.moveBy(const Offset(0, 10));
          await tester.pump(const Duration(milliseconds: 50));
        }

        await gesture.up();
        await tester.pumpAndSettle();

        // Queue order should now have track1 moved after track2
        expect(controller.queue, equals([track2, track1, track3]));

        // Verify visual coordinates updated in the widget tree
        final track1PosAfter = tester.getTopLeft(
          find.text('Hotel California (Live on MTV 1994)'),
        );
        final track2PosAfter = tester.getTopLeft(find.text('So What'));
        expect(track2PosAfter.dy, lessThan(track1PosAfter.dy));

        // Also test programmatic reorderQueue updates the view reactively
        controller.reorderQueue(0, 3);
        await tester.pumpAndSettle();

        expect(controller.queue.last, equals(track2));
        expect(find.text('So What'), findsOneWidget);
      },
    );

    testWidgets(
      'mouse dragging (movement >= 10px) initiates reordering drag and reorders queue',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1, contextQueue: [track1, track2, track3]);

        await tester.pumpWidget(
          _buildNowPlayingTest(playbackController: controller),
        );
        await tester.pumpAndSettle();

        expect(controller.queue, equals([track1, track2, track3]));

        // Mouse drag track 1 down 80px (past track 2) in steps
        final start = tester.getCenter(
          find.text('Hotel California (Live on MTV 1994)'),
        );
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await gesture.addPointer(location: start);
        await gesture.down(start);
        await tester.pump();

        // Drag down exceeding the 10px slop threshold
        for (var i = 0; i < 8; i++) {
          await gesture.moveBy(const Offset(0, 10));
          await tester.pump(const Duration(milliseconds: 50));
        }

        // Release mouse button
        await gesture.up();
        await tester.pumpAndSettle();

        // Queue order should now have track1 moved after track2
        expect(controller.queue, equals([track2, track1, track3]));
      },
    );

    testWidgets(
      'mouse pointer movement under slop threshold (< 10px) triggers play onTap rather than drag',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1, contextQueue: [track1, track2, track3]);

        await tester.pumpWidget(
          _buildNowPlayingTest(playbackController: controller),
        );
        await tester.pumpAndSettle();

        expect(controller.currentTrack, equals(track1));
        expect(controller.currentIndex, equals(0));

        // Perform a small mouse jitter (5px movement, which is < 10px slop threshold) on track 2
        final target = tester.getCenter(find.text('So What'));
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await gesture.addPointer(location: target);
        await gesture.down(target);
        // Move by 5px (below 10px slop threshold)
        await gesture.moveBy(const Offset(0, 5));
        await tester.pump();
        // Release pointer
        await gesture.up();
        await tester.pumpAndSettle();

        // Queue order must NOT have changed
        expect(controller.queue, equals([track1, track2, track3]));

        // But onTap was triggered, so current track switched to track2!
        expect(controller.currentTrack, equals(track2));
        expect(controller.currentIndex, equals(1));
      },
    );

    testWidgets('drag listener is disabled when queue has single track', (
      tester,
    ) async {
      final controller = PlaybackQueueController(autoStartTimer: false);
      addTearDown(controller.dispose);
      controller.play(track1, contextQueue: [track1]);

      await tester.pumpWidget(
        _buildNowPlayingTest(playbackController: controller),
      );
      await tester.pumpAndSettle();

      final dragListenerFinder = find.byType(
        ThresholdReorderableDragStartListener,
      );
      expect(dragListenerFinder, findsOneWidget);
      final ThresholdReorderableDragStartListener dragListener = tester.widget(
        dragListenerFinder,
      );
      expect(dragListener.enabled, isFalse);
    });

    testWidgets(
      'tapping a duplicate track in UpNextTab selects that exact index without resetting _queueItemIds',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);

        // Queue with duplicate track1 at index 0 and index 2: [track1, track2, track1]
        controller.play(track1, contextQueue: [track1, track2, track1]);
        expect(controller.currentIndex, equals(0));

        final initialItemIds = List<String>.from(controller.queueItemIds);
        expect(initialItemIds.length, equals(3));
        expect(initialItemIds[0], isNot(equals(initialItemIds[2])));

        await tester.pumpWidget(
          _buildNowPlayingTest(playbackController: controller),
        );
        await tester.pumpAndSettle();

        // Target the second instance of track1 in the queue (index 2)
        final secondTrack1Row = find.byKey(
          ValueKey('queue_item_${initialItemIds[2]}'),
        );
        expect(secondTrack1Row, findsOneWidget);

        // Tap the second instance of track1 in the queue (index 2)
        await tester.tap(secondTrack1Row);
        await tester.pumpAndSettle();

        // Verify currentIndex moved directly to index 2, not resetting to index 0
        expect(controller.currentIndex, equals(2));
        expect(controller.currentTrack, equals(track1));

        // Verify queueItemIds were preserved and not regenerated
        expect(controller.queueItemIds, equals(initialItemIds));

        // Test context menu "Play Now" on the first instance of track1 (index 0)
        final firstTrack1Row = find.byKey(
          ValueKey('queue_item_${initialItemIds[0]}'),
        );
        await tester.tap(
          firstTrack1Row,
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();

        expect(find.text('Play Now'), findsOneWidget);
        await tester.tap(find.text('Play Now'));
        await tester.pumpAndSettle();

        expect(controller.currentIndex, equals(0));
        expect(controller.queueItemIds, equals(initialItemIds));
      },
    );
  });

  group('NowPlayingView - Tab Switching to Lyrics', () {
    testWidgets('switches between Up Next and Lyrics tabs', (tester) async {
      final bridge = await _createLyricsStubBridge(
        entityTexts: _sampleLyricsRecords,
        onGetText: _sampleLyricsResponse,
      );
      final service = CoreMusicService(bridge: bridge);
      final controller = PlaybackQueueController(autoStartTimer: false);
      addTearDown(controller.dispose);
      controller.play(track1, contextQueue: [track1]);

      await tester.pumpWidget(
        _buildNowPlayingTest(
          playbackController: controller,
          musicService: service,
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Lyrics tab
      final lyricsTab = find.text('Lyrics');
      expect(lyricsTab, findsOneWidget);
      await tester.tap(lyricsTab);
      await tester.pumpAndSettle();

      // Shows LyricsTab with sample lyrics
      expect(find.byType(LyricsTab), findsOneWidget);
      expect(find.byType(UpNextTab), findsNothing);
      expect(
        find.descendant(
          of: find.byType(LyricsTab),
          matching: find.textContaining('Hotel California'),
        ),
        findsOneWidget,
      );

      // Switch back to Up Next
      final upNextTab = find.text('Up Next');
      expect(upNextTab, findsOneWidget);
      await tester.tap(upNextTab);
      await tester.pumpAndSettle();

      expect(find.byType(UpNextTab), findsOneWidget);
      expect(find.byType(LyricsTab), findsNothing);
    });
  });

  group('NowPlayingView - Tab Switching to Details / Inspector', () {
    testWidgets('switches to Details tab and renders AudioInspectorContent', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final controller = PlaybackQueueController(autoStartTimer: false);
      addTearDown(controller.dispose);
      controller.play(track1, contextQueue: [track1]);

      await tester.pumpWidget(
        _buildNowPlayingTest(playbackController: controller),
      );
      await tester.pumpAndSettle();

      // Details tab button is present in right-side segmented pill switcher
      final detailsTab = find.text('Details');
      expect(detailsTab, findsOneWidget);

      // Tap Details tab
      await tester.tap(detailsTab);
      await tester.pumpAndSettle();

      // Displays AudioInspectorContent starting cleanly below tab header without blank vertical gap
      expect(find.byType(AudioInspectorContent), findsOneWidget);
      expect(find.byType(UpNextTab), findsNothing);
      expect(find.byType(LyricsTab), findsNothing);

      final inspectorTop = tester
          .getTopLeft(find.byType(AudioInspectorContent))
          .dy;
      final detailsTabTop = tester.getTopLeft(detailsTab).dy;
      expect(inspectorTop - detailsTabTop, lessThan(50.0));

      // Shows technical info from track
      expect(find.text('24-bit/96kHz'), findsOneWidget);
      expect(find.text('Audio Specifications'), findsOneWidget);
    });

    testWidgets('external selectedTabNotifier controls active tab', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final controller = PlaybackQueueController(autoStartTimer: false);
      addTearDown(controller.dispose);
      controller.play(track1, contextQueue: [track1]);

      final tabNotifier = ValueNotifier<int>(0);
      addTearDown(tabNotifier.dispose);

      await tester.pumpWidget(
        _buildNowPlayingTest(
          playbackController: controller,
          selectedTabNotifier: tabNotifier,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(UpNextTab), findsOneWidget);
      expect(find.byType(AudioInspectorContent), findsNothing);

      // Programmatically switch to Details tab (index 2) via notifier
      tabNotifier.value = 2;
      await tester.pumpAndSettle();

      expect(find.byType(AudioInspectorContent), findsOneWidget);
      expect(find.byType(UpNextTab), findsNothing);
    });
  });

  group('NowPlayingView - Collapse & Keyboard Escape', () {
    testWidgets('invokes onCollapse when collapse button is tapped', (
      tester,
    ) async {
      final controller = PlaybackQueueController(autoStartTimer: false);
      addTearDown(controller.dispose);
      controller.play(track1);

      bool collapsed = false;
      await tester.pumpWidget(
        _buildNowPlayingTest(
          playbackController: controller,
          onCollapse: () => collapsed = true,
        ),
      );
      await tester.pumpAndSettle();

      final collapseBtn = find.text('Collapse');
      expect(collapseBtn, findsOneWidget);
      await tester.tap(collapseBtn);
      await tester.pumpAndSettle();

      expect(collapsed, isTrue);
    });

    testWidgets('invokes onCollapse when Escape keyboard key is pressed', (
      tester,
    ) async {
      final controller = PlaybackQueueController(autoStartTimer: false);
      addTearDown(controller.dispose);
      controller.play(track1);

      bool collapsed = false;
      await tester.pumpWidget(
        _buildNowPlayingTest(
          playbackController: controller,
          onCollapse: () => collapsed = true,
        ),
      );
      await tester.pumpAndSettle();

      // Send Escape key event
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(collapsed, isTrue);
    });
  });

  group('PlayerBar - Expand Now Playing Integration', () {
    testWidgets('invokes onExpandNowPlaying when chevronUp button is tapped', (
      tester,
    ) async {
      bool expanded = false;
      await tester.pumpWidget(
        _buildPlayerBarTest(
          currentTrack: track1,
          isPlaying: true,
          onExpandNowPlaying: () => expanded = true,
        ),
      );
      await tester.pumpAndSettle();

      final expandBtn = find.byIcon(LucideIcons.chevronUp);
      expect(expandBtn, findsOneWidget);
      await tester.tap(expandBtn);
      await tester.pumpAndSettle();

      expect(expanded, isTrue);
    });

    testWidgets(
      'invokes onExpandNowPlaying when track title or album art is clicked',
      (tester) async {
        int expandCalls = 0;
        await tester.pumpWidget(
          _buildPlayerBarTest(
            currentTrack: track1,
            isPlaying: true,
            onExpandNowPlaying: () => expandCalls++,
          ),
        );
        await tester.pumpAndSettle();

        // Tap album art
        final albumArtSquare = find.byIcon(LucideIcons.music).first;
        await tester.tap(albumArtSquare);
        await tester.pumpAndSettle();
        expect(expandCalls, equals(1));

        // Tap track title
        final titleText = find.text('Hotel California (Live on MTV 1994)');
        await tester.tap(titleText);
        await tester.pumpAndSettle();
        expect(expandCalls, equals(2));
      },
    );

    testWidgets(
      'displays chevronDown and Collapse tooltip when isNowPlayingExpanded is true',
      (tester) async {
        await tester.pumpWidget(
          _buildPlayerBarTest(
            currentTrack: track1,
            isPlaying: true,
            isNowPlayingExpanded: true,
            onExpandNowPlaying: () {},
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byIcon(LucideIcons.chevronDown), findsOneWidget);
        expect(find.byIcon(LucideIcons.chevronUp), findsNothing);
        expect(find.byTooltip('Collapse Now Playing'), findsOneWidget);
      },
    );
  });

  group('SongArtworkCard - Artwork Presentation', () {
    testWidgets(
      'renders square album art presentation card with disc fallback',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1, contextQueue: [track1, track2]);

        await tester.pumpWidget(
          _buildNowPlayingTest(playbackController: controller),
        );
        await tester.pumpAndSettle();

        // 1. SongArtworkCard is present
        expect(find.byType(SongArtworkCard), findsOneWidget);
        expect(find.byIcon(LucideIcons.disc), findsOneWidget);

        // 2. Secondary buttons under artwork are removed
        expect(find.byIcon(LucideIcons.heart), findsNothing);
      },
    );

    testWidgets('tapping large artwork cover toggles play and pause', (
      tester,
    ) async {
      final controller = PlaybackQueueController(autoStartTimer: false);
      addTearDown(controller.dispose);
      controller.play(track1, contextQueue: [track1, track2]);

      await tester.pumpWidget(
        _buildNowPlayingTest(playbackController: controller),
      );
      await tester.pumpAndSettle();

      expect(controller.isPlaying, isTrue);
      expect(
        find.descendant(
          of: find.byType(SongArtworkCard),
          matching: find.bySemanticsLabel('Pause'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byType(SongArtworkCard));
      await tester.pumpAndSettle();
      expect(controller.isPlaying, isFalse);
      expect(
        find.descendant(
          of: find.byType(SongArtworkCard),
          matching: find.bySemanticsLabel('Play'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byType(SongArtworkCard));
      await tester.pumpAndSettle();
      expect(controller.isPlaying, isTrue);
    });
  });

  group('VideoSurfaceCard - Dynamic Aspect Ratios & Theater Viewport', () {
    testWidgets(
      'adapts to 4:3 classic ratio without emitting synthetic MV ratio tag',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1);

        await tester.pumpWidget(
          _buildVideoCardTest(
            track: track1,
            playbackController: controller,
            aspectRatio: 4 / 3,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(VideoSurfaceCard), findsOneWidget);
        expect(find.text('MV 4:3'), findsNothing);
        expect(find.text('YouTube Music'), findsOneWidget);

        final aspectRatioFinder = find.descendant(
          of: find.byType(VideoSurfaceCard),
          matching: find.byType(AspectRatio),
        );
        expect(aspectRatioFinder, findsOneWidget);
        final AspectRatio aspectRatioWidget = tester.widget(aspectRatioFinder);
        expect(aspectRatioWidget.aspectRatio, closeTo(4 / 3, 0.001));
      },
    );

    testWidgets(
      'adapts to 21:9 cinemascope ratio without emitting synthetic MV ratio tag',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1);

        await tester.pumpWidget(
          _buildVideoCardTest(
            track: track1,
            playbackController: controller,
            aspectRatio: 21 / 9,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(VideoSurfaceCard), findsOneWidget);
        expect(find.text('MV 21:9'), findsNothing);
        expect(find.text('YouTube Music'), findsOneWidget);

        final aspectRatioFinder = find.descendant(
          of: find.byType(VideoSurfaceCard),
          matching: find.byType(AspectRatio),
        );
        expect(aspectRatioFinder, findsOneWidget);
        final AspectRatio aspectRatioWidget = tester.widget(aspectRatioFinder);
        expect(aspectRatioWidget.aspectRatio, closeTo(21 / 9, 0.001));
      },
    );

    testWidgets(
      'adapts to 9:16 vertical ratio without emitting synthetic MV ratio tag',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1);

        await tester.pumpWidget(
          _buildVideoCardTest(
            track: track1,
            playbackController: controller,
            aspectRatio: 9 / 16,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(VideoSurfaceCard), findsOneWidget);
        expect(find.text('MV 9:16'), findsNothing);
        expect(find.text('YouTube Music'), findsOneWidget);

        final aspectRatioFinder = find.descendant(
          of: find.byType(VideoSurfaceCard),
          matching: find.byType(AspectRatio),
        );
        expect(aspectRatioFinder, findsOneWidget);
        final AspectRatio aspectRatioWidget = tester.widget(aspectRatioFinder);
        expect(aspectRatioWidget.aspectRatio, closeTo(9 / 16, 0.001));

        // Check rendered constraints do not exceed maxHeight 460
        final Size cardSize = tester.getSize(aspectRatioFinder);
        expect(cardSize.height, lessThanOrEqualTo(460.0));
        expect(cardSize.width, closeTo(cardSize.height * (9 / 16), 0.5));
      },
    );

    testWidgets(
      'expands customVideoPlayer inside bounded theater surface without FittedBox',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1);

        const playerKey = ValueKey('custom_player_surface');
        const customPlayer = SizedBox(key: playerKey, width: 640, height: 480);

        await tester.pumpWidget(
          _buildVideoCardTest(
            track: track1,
            playbackController: controller,
            customVideoPlayer: customPlayer,
          ),
        );
        await tester.pumpAndSettle();

        final playerFinder = find.byKey(playerKey);
        expect(playerFinder, findsOneWidget);
        expect(
          find.ancestor(of: playerFinder, matching: find.byType(FittedBox)),
          findsNothing,
        );
        final expandBox = tester.widget<SizedBox>(
          find.ancestor(of: playerFinder, matching: find.byType(SizedBox)).first,
        );
        expect(expandBox.width, equals(double.infinity));
        expect(expandBox.height, equals(double.infinity));

        final aspectSize = tester.getSize(
          find.descendant(
            of: find.byType(VideoSurfaceCard),
            matching: find.byType(AspectRatio),
          ),
        );
        final playerSize = tester.getSize(playerFinder);
        expect(playerSize.width, closeTo(aspectSize.width - 2.0, 0.5));
        expect(playerSize.height, closeTo(aspectSize.height - 2.0, 0.5));
      },
    );

    testWidgets(
      'hides unavailable banner when customVideoPlayer is supplied and shows metadata row only for non-empty trimmed values',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        const blankYtmTrack = Track(
          id: 'trk-blank-ytm',
          title: 'Studio Session',
          artistName: 'Trio',
          ytmId: '   ',
        );
        const paddedYtmTrack = Track(
          id: 'trk-padded-ytm',
          title: 'Live Session',
          artistName: 'Quartet',
          ytmId: '  BciS5krYL80  ',
        );
        const player = SizedBox(
          key: ValueKey('active_player'),
          width: 320,
          height: 180,
        );

        await tester.pumpWidget(
          _buildVideoCardTest(
            track: blankYtmTrack,
            playbackController: controller,
            customVideoPlayer: player,
            videoTag: '   ',
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('active_player')), findsOneWidget);
        expect(find.textContaining('unavailable'), findsNothing);
        expect(find.textContaining('No video player'), findsNothing);
        expect(
          find.descendant(
            of: find.byType(VideoSurfaceCard),
            matching: find.byType(LyraBadge),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byType(VideoSurfaceCard),
            matching: find.byType(Wrap),
          ),
          findsNothing,
        );

        await tester.pumpWidget(
          _buildVideoCardTest(
            track: paddedYtmTrack,
            playbackController: controller,
            customVideoPlayer: player,
            videoTag: '  4K HDR  ',
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('unavailable'), findsNothing);
        expect(find.textContaining('No video player'), findsNothing);
        final badgeFinder = find.descendant(
          of: find.byType(VideoSurfaceCard),
          matching: find.byType(LyraBadge),
        );
        expect(badgeFinder, findsOneWidget);
        expect(
          tester.widget<LyraBadge>(badgeFinder).variant,
          equals(LyraBadgeVariant.secondary),
        );
        expect(find.text('4K HDR'), findsOneWidget);
        expect(find.text('YouTube Music: BciS5krYL80'), findsOneWidget);
      },
    );

    testWidgets(
      'fallback without customVideoPlayer never emits synthetic ratio tags and trims metadata',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        const paddedYtmTrack = Track(
          id: 'trk-fallback-ytm',
          title: 'Concert Film',
          artistName: 'Ensemble',
          ytmId: '  BciS5krYL80  ',
        );
        const blankYtmTrack = Track(
          id: 'trk-fallback-local',
          title: 'Local Audio',
          artistName: 'Soloist',
          ytmId: '   ',
        );

        await tester.pumpWidget(
          _buildVideoCardTest(
            track: paddedYtmTrack,
            playbackController: controller,
            aspectRatio: 16 / 9,
            videoTag: '  Director Cut  ',
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Director Cut'), findsOneWidget);
        expect(find.text('MV 16:9'), findsNothing);
        expect(find.text('Preview 16:9'), findsNothing);

        await tester.pumpWidget(
          _buildVideoCardTest(
            track: paddedYtmTrack,
            playbackController: controller,
            aspectRatio: 1.85,
            videoTag: '   ',
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('YouTube Music'), findsOneWidget);
        expect(find.text('MV 1.85:1'), findsNothing);
        expect(
          find.text('Video playback unavailable. YouTube Music ID: BciS5krYL80'),
          findsOneWidget,
        );

        await tester.pumpWidget(
          _buildVideoCardTest(
            track: blankYtmTrack,
            playbackController: controller,
            aspectRatio: 4 / 3,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Video unavailable'), findsOneWidget);
        expect(find.text('Preview 4:3'), findsNothing);
        expect(find.text('MV 4:3'), findsNothing);
        expect(
          find.text('No video player is configured for this track.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'falls back to 16:9 without layout error for invalid aspectRatio values',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1);

        for (final invalidRatio in [
          0.0,
          -1.0,
          double.nan,
          double.infinity,
          double.negativeInfinity,
        ]) {
          await tester.pumpWidget(
            _buildVideoCardTest(
              track: track1,
              playbackController: controller,
              aspectRatio: invalidRatio,
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          final aspectRatioWidget = tester.widget<AspectRatio>(
            find.descendant(
              of: find.byType(VideoSurfaceCard),
              matching: find.byType(AspectRatio),
            ),
          );
          expect(aspectRatioWidget.aspectRatio, closeTo(16 / 9, 0.001));
        }
      },
    );

    testWidgets(
      'MediaViewport invokes onModeChanged(song) once after frame when revoking video mode',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1, contextQueue: [track1, track2, track3]);
        final reportedModes = <MediaViewportMode>[];
        const player = SizedBox(
          key: ValueKey('viewport_player'),
          width: 320,
          height: 180,
        );

        await tester.pumpWidget(
          _buildMediaViewportTest(
            track: track1,
            playbackController: controller,
            initialMode: MediaViewportMode.video,
            customVideoPlayer: player,
            onModeChanged: reportedModes.add,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(VideoSurfaceCard), findsOneWidget);
        expect(reportedModes, isEmpty);

        await tester.pumpWidget(
          _buildMediaViewportTest(
            track: track2,
            playbackController: controller,
            initialMode: MediaViewportMode.video,
            customVideoPlayer: null,
            onModeChanged: reportedModes.add,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(SongArtworkCard), findsOneWidget);
        expect(find.byType(VideoSurfaceCard), findsNothing);
        expect(reportedModes, equals([MediaViewportMode.song]));

        // Subsequent update with video still unavailable does not emit duplicates.
        await tester.pumpWidget(
          _buildMediaViewportTest(
            track: track3,
            playbackController: controller,
            initialMode: MediaViewportMode.video,
            customVideoPlayer: null,
            onModeChanged: reportedModes.add,
          ),
        );
        await tester.pumpAndSettle();

        expect(reportedModes, equals([MediaViewportMode.song]));
      },
    );

    testWidgets(
      'fallback Play button pins high-contrast dark-on-light styling, semantics, tooltip, and disables when track is null',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1);
        controller.pause();

        await tester.pumpWidget(
          _buildVideoCardTest(
            track: track1,
            playbackController: controller,
            themeMode: ThemeMode.light,
          ),
        );
        await tester.pumpAndSettle();

        final playIconFinder = find.descendant(
          of: find.byType(VideoSurfaceCard),
          matching: find.byIcon(LucideIcons.play),
        );
        expect(playIconFinder, findsOneWidget);
        expect(
          tester.widget<Icon>(playIconFinder).color,
          equals(LyraColors.charcoal950),
        );

        final buttonContainer = tester.widget<Container>(
          find
              .ancestor(of: playIconFinder, matching: find.byType(Container))
              .first,
        );
        final decoration = buttonContainer.decoration! as BoxDecoration;
        expect(decoration.color, equals(LyraColors.softWhite));

        final tooltipFinder = find.descendant(
          of: find.byType(VideoSurfaceCard),
          matching: find.byType(LyraTooltip),
        );
        expect(tooltipFinder, findsOneWidget);
        expect(
          tester.widget<LyraTooltip>(tooltipFinder).message,
          equals('Play'),
        );

        final semanticsFinder = find.descendant(
          of: find.byType(VideoSurfaceCard),
          matching: find.byWidgetPredicate(
            (widget) => widget is Semantics && widget.properties.button == true,
          ),
        );
        expect(semanticsFinder, findsOneWidget);
        final playSemantics = tester.widget<Semantics>(semanticsFinder);
        expect(playSemantics.properties.label, equals('Play'));
        expect(playSemantics.properties.enabled, isTrue);

        await tester.tap(playIconFinder);
        await tester.pump();
        expect(controller.isPlaying, isTrue);
        expect(
          find.descendant(
            of: find.byType(VideoSurfaceCard),
            matching: find.byIcon(LucideIcons.pause),
          ),
          findsOneWidget,
        );
        expect(
          tester.widget<LyraTooltip>(tooltipFinder).message,
          equals('Pause'),
        );
        expect(
          tester.widget<Semantics>(semanticsFinder).properties.label,
          equals('Pause'),
        );

        controller.pause();
        await tester.pumpWidget(
          _buildVideoCardTest(
            track: null,
            playbackController: controller,
            themeMode: ThemeMode.light,
          ),
        );
        await tester.pumpAndSettle();

        expect(playIconFinder, findsOneWidget);
        expect(
          tester.widget<Semantics>(semanticsFinder).properties.enabled,
          isFalse,
        );
        expect(
          tester.widget<LyraTooltip>(tooltipFinder).message,
          equals('No track selected'),
        );
        await tester.tap(playIconFinder);
        await tester.pump();
        expect(controller.isPlaying, isFalse);
      },
    );

    testWidgets(
      'long videoTag on a narrow fallback surface truncates without overflow',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1);

        const longTag =
            'Ultra High Definition Remastered Live Concert Extended Edition 2026';

        await tester.pumpWidget(
          _buildVideoCardTest(
            track: track1,
            playbackController: controller,
            videoTag: longTag,
            maxWidth: 240.0,
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final tagFinder = find.text(longTag);
        expect(tagFinder, findsOneWidget);
        expect(
          tester.widget<Text>(tagFinder).overflow,
          equals(TextOverflow.ellipsis),
        );
        expect(
          find.ancestor(of: tagFinder, matching: find.byType(Flexible)),
          findsWidgets,
        );
      },
    );

    testWidgets(
      'MediaViewport segmented toggle aligns track and active thumb tokens with LyraSegmentedViewToggle',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        const player = SizedBox(width: 320, height: 180);

        for (final entry in [
          (
            mode: ThemeMode.dark,
            trackColor: LyraColors.charcoal950,
            thumbColor: LyraColors.charcoal750,
            thumbBorder: LyraColors.charcoal700,
          ),
          (
            mode: ThemeMode.light,
            trackColor: LyraColors.zinc100,
            thumbColor: const Color(0xFFFFFFFF),
            thumbBorder: LyraColors.zinc200,
          ),
        ]) {
          await tester.pumpWidget(
            _buildMediaViewportTest(
              track: track1,
              playbackController: controller,
              customVideoPlayer: player,
              themeMode: entry.mode,
            ),
          );
          await tester.pumpAndSettle();

          final songSegmentFinder = find
              .ancestor(
                of: find.text('Song'),
                matching: find.byType(AnimatedContainer),
              )
              .first;
          final thumbDecoration =
              tester.widget<AnimatedContainer>(songSegmentFinder).decoration!
                  as BoxDecoration;
          expect(thumbDecoration.color, equals(entry.thumbColor));
          expect(thumbDecoration.boxShadow, isNull);
          expect(
            (thumbDecoration.border! as Border).top.color,
            equals(entry.thumbBorder),
          );

          final trackBox = tester.widget<DecoratedBox>(
            find
                .ancestor(
                  of: songSegmentFinder,
                  matching: find.byType(DecoratedBox),
                )
                .first,
          );
          final trackDecoration = trackBox.decoration as BoxDecoration;
          expect(trackDecoration.color, equals(entry.trackColor));
        }
      },
    );

    testWidgets('respects explicit custom videoTag override', (tester) async {
      final controller = PlaybackQueueController(autoStartTimer: false);
      addTearDown(controller.dispose);
      controller.play(track1);

      await tester.pumpWidget(
        _buildVideoCardTest(
          track: track1,
          playbackController: controller,
          aspectRatio: 16 / 9,
          videoTag: '4K HDR',
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('4K HDR'), findsOneWidget);
    });

    testWidgets(
      'NowPlayingView propagates videoAspectRatio to VideoSurfaceCard',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1);

        await tester.pumpWidget(
          _buildNowPlayingTest(
            playbackController: controller,
            videoAspectRatio: 4 / 3,
            customVideoPlayer: const SizedBox(width: 320, height: 240),
          ),
        );
        await tester.pumpAndSettle();

        // Switch to Video mode
        await tester.tap(find.text('Video'));
        await tester.pumpAndSettle();

        expect(find.byType(VideoSurfaceCard), findsOneWidget);

        final AspectRatio aspectRatioWidget = tester.widget(
          find.byType(AspectRatio),
        );
        expect(aspectRatioWidget.aspectRatio, closeTo(4 / 3, 0.001));
      },
    );
  });

  group('NowPlayingView - 2:1 Responsive Split View Ratio', () {
    testWidgets(
      'verifies 2:1 ratio for wide screen split-view and narrow screen stacked view',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1);

        // 1. Wide Screen (Desktop Split-View)
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          _buildNowPlayingTest(playbackController: controller),
        );
        await tester.pumpAndSettle();

        final mediaViewportFinder = find.byType(MediaViewport);
        expect(mediaViewportFinder, findsOneWidget);

        final splitRowFinder = find
            .ancestor(of: mediaViewportFinder, matching: find.byType(Row))
            .first;
        final Row splitRow = tester.widget<Row>(splitRowFinder);
        expect(splitRow.children.length, equals(3));
        final leftExpanded = splitRow.children[0] as Expanded;
        final rightExpanded = splitRow.children[2] as Expanded;
        expect(leftExpanded.flex, equals(2));
        expect(rightExpanded.flex, equals(1));

        // 2. Narrow Screen (Stacked Column)
        tester.view.physicalSize = const Size(600, 800);
        await tester.pumpAndSettle();

        final splitColFinder = find.byKey(
          const ValueKey('now_playing_split_column'),
        );
        final Column splitCol = tester.widget<Column>(splitColFinder);
        expect(splitCol.children.length, equals(3));
        final topExpanded = splitCol.children[0] as Expanded;
        final bottomExpanded = splitCol.children[2] as Expanded;
        expect(topExpanded.flex, equals(2));
        expect(bottomExpanded.flex, equals(1));
      },
    );

    testWidgets(
      'switches between UpNext and Lyrics tabs via AnimatedSwitcher without errors',
      (tester) async {
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.addAllToQueue([track1, track2]);

        await tester.pumpWidget(
          _buildNowPlayingTest(playbackController: controller),
        );
        await tester.pumpAndSettle();

        // Initially Up Next tab is selected
        expect(find.byType(UpNextTab), findsOneWidget);
        expect(find.byType(LyricsTab), findsNothing);

        // Tap shuffle button (uses closure)
        await tester.tap(find.byIcon(LucideIcons.shuffle).first);
        await tester.pumpAndSettle();
        expect(controller.shuffleMode, isTrue);

        // Switch to Lyrics tab
        await tester.tap(find.text('Lyrics'));
        await tester.pumpAndSettle();

        expect(find.byType(LyricsTab), findsOneWidget);
        expect(find.byType(UpNextTab), findsNothing);

        // Switch back to Up Next tab
        await tester.tap(find.text('Up Next'));
        await tester.pumpAndSettle();

        expect(find.byType(UpNextTab), findsOneWidget);
        expect(find.byType(LyricsTab), findsNothing);
      },
    );
  });

  group('UpNextTab - View Modes, Column Customization & Header Visibility', () {
    testWidgets(
      'UpNextTab switches between List and Detail modes and customizes attributes via right-click or Columns button',
      (tester) async {
        tester.view.physicalSize = const Size(800, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final prefs = InMemoryPreferencesService();
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        const richTrack = Track(
          id: 'uq-1',
          title: 'Autumn Leaves',
          artistName: 'Cannonball Adderley',
          albumTitle: 'Somethin Else',
          genre: 'Hard Bop',
          recordingYear: 1958,
          durationMs: 659000,
          format: 'FLAC',
        );
        controller.addAllToQueue([richTrack]);

        await tester.pumpWidget(
          ShadApp(
            home: LyraDesignSystemScope(
              factory: const ShadcnFactory(),
              tokens: LyraThemeTokens.dark(),
              themeModeNotifier: ValueNotifier(ThemeMode.dark),
              child: Scaffold(
                body: UpNextTab(
                  playbackController: controller,
                  preferencesService: prefs,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('up_next_view_mode_toggle_detail')),
          findsNothing,
        );
        expect(find.byKey(const Key('up_next_columns_button')), findsNothing);
        expect(prefs.upNextViewMode, TrackListViewMode.list);
        expect(find.byKey(const Key('up_next_table_header')), findsOneWidget);
        expect(find.byType(TrackCoverThumbnail), findsOneWidget);
        expect(
          find.text('Cannonball Adderley · Somethin Else'),
          findsOneWidget,
        );

        // Verify List-mode hover swaps row index to play icon before mouse secondary taps
        final hoverGesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await hoverGesture.addPointer(location: Offset.zero);
        await hoverGesture.moveTo(tester.getCenter(find.text('Autumn Leaves')));
        await tester.pumpAndSettle();
        expect(find.byIcon(LucideIcons.play), findsWidgets);
        await hoverGesture.moveTo(Offset.zero);
        await tester.pumpAndSettle();
        await hoverGesture.removePointer();

        // Right-click table header to open columns overlay and enable Genre
        await tester.tap(
          find.byKey(const Key('up_next_table_header')),
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('up_next_columns_window')), findsOneWidget);

        await tester.tap(find.byKey(const Key('up_next_col_checkbox_genre')));
        await tester.pumpAndSettle();
        expect(find.textContaining('Hard Bop'), findsOneWidget);

        await tester.tap(find.byKey(const Key('up_next_columns_close_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('up_next_columns_window')), findsNothing);

        // Switch to Detail mode via preference
        await prefs.setUpNextViewMode(TrackListViewMode.detail);
        await tester.pumpAndSettle();
        expect(prefs.upNextViewMode, TrackListViewMode.detail);
        expect(find.text('Genre'), findsOneWidget);
        expect(find.text('Hard Bop'), findsOneWidget);

        // Hide header via preference and confirm right-clicking top header still opens menu
        await prefs.setShowUpNextHeader(false);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('up_next_table_header')), findsNothing);

        await tester.tap(
          find.byKey(const Key('up_next_top_header')),
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('up_next_columns_window')), findsOneWidget);

        // Reset restores defaults (Genre removed from queue rows)
        await tester.tap(find.byKey(const Key('up_next_columns_reset_button')));
        await tester.pumpAndSettle();
        expect(find.textContaining('Hard Bop'), findsNothing);

        // Close overlay and verify Detail and List modes inside NowPlayingView split pane at 2.0x text scaling
        await tester.tap(find.byKey(const Key('up_next_columns_close_button')));
        await tester.pumpAndSettle();

        // Verify Detail and List modes inside NowPlayingView split pane (and narrow 266px UpNextTab pane) at 2.0x text scaling
        tester.view.physicalSize = const Size(900, 600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final allColsTrack = Track(
          id: 'trk-all',
          title: 'Somethin Else',
          artistName: 'Cannonball Adderley',
          albumTitle: 'Somethin Else',
          workTitle: 'Somethin Else Work',
          genre: 'Hard Bop',
          recordingYear: 1958,
          trackNumber: 2,
          iswc: 'T-123.456.789-0',
          isrc: 'USBN15800001',
          musicbrainzId: 'mb-somethin-else-1',
          durationMs: 659000,
          format: 'FLAC',
          sampleRate: 96000,
          bitDepth: 24,
        );
        controller.clearQueue();
        controller.addAllToQueue([allColsTrack]);
        await prefs.setUpNextVisibleColumns(
          TrackColumn.values.map((c) => c.name).toSet(),
        );
        await prefs.setShowUpNextHeader(true);
        await prefs.setUpNextViewMode(TrackListViewMode.detail);
        await tester.pumpWidget(
          _buildNowPlayingTest(
            playbackController: controller,
            preferencesService: prefs,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await prefs.setUpNextViewMode(TrackListViewMode.list);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.textContaining('Trk 2'), findsOneWidget);

        // Also stress-test UpNextTab standalone in a 266px narrow pane at 2.0x text scaling
        await prefs.setUpNextViewMode(TrackListViewMode.detail);
        await tester.pumpWidget(
          ShadApp(
            home: LyraDesignSystemScope(
              factory: const ShadcnFactory(),
              tokens: LyraThemeTokens.dark(),
              themeModeNotifier: ValueNotifier(ThemeMode.dark),
              child: Scaffold(
                body: SizedBox(
                  width: 266,
                  height: 600,
                  child: UpNextTab(
                    playbackController: controller,
                    preferencesService: prefs,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await prefs.setUpNextViewMode(TrackListViewMode.list);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.textContaining('Trk 2'), findsOneWidget);

        // Ultra-narrow UpNextTab List pane (195px at 2.0x): omits Resolution badge & matching header cleanly
        await tester.pumpWidget(
          ShadApp(
            home: LyraDesignSystemScope(
              factory: const ShadcnFactory(),
              tokens: LyraThemeTokens.dark(),
              themeModeNotifier: ValueNotifier(ThemeMode.dark),
              child: Scaffold(
                body: SizedBox(
                  width: 195,
                  height: 600,
                  child: UpNextTab(
                    playbackController: controller,
                    preferencesService: prefs,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.descendant(
            of: find.byKey(const Key('up_next_table_header')),
            matching: find.text('Resolution'),
          ),
          findsNothing,
        );
        expect(
          tester
              .widget<Text>(
                find.descendant(
                  of: find.byKey(const Key('up_next_table_header')),
                  matching: find.text('Cover'),
                ),
              )
              .maxLines,
          1,
        );
      },
    );

    testWidgets(
      'NowPlayingView shows LyricsTab empty state (no fake fallback) when Core has no lyrics',
      (tester) async {
        final bridge = await _createLyricsStubBridge(entityTexts: const []);
        final service = CoreMusicService(bridge: bridge);
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1, contextQueue: [track1]);

        final tabNotifier = ValueNotifier<int>(1);
        addTearDown(tabNotifier.dispose);

        await tester.pumpWidget(
          _buildNowPlayingTest(
            playbackController: controller,
            track: track1,
            musicService: service,
            selectedTabNotifier: tabNotifier,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('No lyrics available'), findsOneWidget);
        expect(
          find.textContaining('Soundwaves drifting through the digital sea'),
          findsNothing,
        );
      },
    );

    testWidgets(
      'NowPlayingView loads and parses LRC lyrics from CoreMusicService + StubLyraBridge',
      (tester) async {
        final bridge = await _createLyricsStubBridge(
          entityTexts: _sampleLyricsRecords,
          onGetText: _sampleLyricsResponse,
        );
        final service = CoreMusicService(bridge: bridge);
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1, contextQueue: [track1]);

        final tabNotifier = ValueNotifier<int>(1);
        addTearDown(tabNotifier.dispose);

        await tester.pumpWidget(
          _buildNowPlayingTest(
            playbackController: controller,
            track: track1,
            musicService: service,
            selectedTabNotifier: tabNotifier,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('No lyrics available'), findsNothing);
        expect(
          find.textContaining('Soundwaves drifting through the digital sea'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'NowPlayingView forwards onTrackUpdated from embedded AudioInspectorContent',
      (tester) async {
        final bridge = DemoLyraBridge();
        await bridge.initialize();
        addTearDown(bridge.dispose);
        final service = CoreMusicService(bridge: bridge);
        final tracks = await service.getTracks();
        final targetTrack = tracks.first;

        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(targetTrack, contextQueue: [targetTrack]);

        final tabNotifier = ValueNotifier<int>(2); // Inspector tab
        addTearDown(tabNotifier.dispose);

        Track? propagatedTrack;
        String? propagatedPcmHash;
        await tester.pumpWidget(
          _buildNowPlayingTest(
            playbackController: controller,
            track: targetTrack,
            musicService: service,
            selectedTabNotifier: tabNotifier,
            onTrackUpdated: (updated) => propagatedTrack = updated,
            onActiveAudioChanged: (hash) => propagatedPcmHash = hash,
          ),
        );
        await tester.pumpAndSettle();

        final inspectorWidget = tester.widget<AudioInspectorContent>(
          find.byType(AudioInspectorContent),
        );
        expect(inspectorWidget.onTrackUpdated, isNotNull);
        expect(inspectorWidget.onActiveAudioChanged, isNotNull);

        // Invoke the callbacks and verify propagation
        final clearedTrack = Track(
          id: targetTrack.id,
          pcmHash: targetTrack.pcmHash,
          title: targetTrack.title,
          artistName: targetTrack.artistName,
          albumTitle: null,
        );
        inspectorWidget.onTrackUpdated!(clearedTrack);
        expect(propagatedTrack?.id, targetTrack.id);
        expect(propagatedTrack?.albumTitle, isNull);

        inspectorWidget.onActiveAudioChanged!('new-pcm-hash-123');
        expect(propagatedPcmHash, 'new-pcm-hash-123');
      },
    );

    testWidgets(
      'NowPlayingView preserves lyric variants and shows destructive toast when initial getText fails',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final bridge = await _createLyricsStubBridge(
          entityTexts: [
            {
              'text_hash': 'hash_broken_lrc',
              'file_hash': 'file_1',
              'role': 'lyrics',
              'format': 'lrc',
              'language': 'ja',
            },
            {
              'text_hash': 'hash_healthy_txt',
              'file_hash': 'file_2',
              'role': 'lyrics_translation',
              'format': 'txt',
              'language': 'en',
            },
          ],
          onGetText: (params) {
            if (params['text_hash'] == 'hash_broken_lrc') {
              return {
                'code': 500,
                'status': 'error',
                'error_type': 'InternalError',
                'message': 'Corrupt blob payload',
              };
            }
            return {
              'code': 200,
              'status': 'success',
              'data': {
                'text_hash': 'hash_healthy_txt',
                'file_hash': 'file_2',
                'role': 'lyrics_translation',
                'format': 'txt',
                'language': 'en',
                'content': '[Verse 1]\nHealthy fallback line',
              },
            };
          },
        );

        final service = CoreMusicService(bridge: bridge);
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1, contextQueue: [track1]);

        final tabNotifier = ValueNotifier<int>(1);
        addTearDown(tabNotifier.dispose);
        final toastController = LyraToastController(autoDismiss: false);
        addTearDown(toastController.dispose);

        await tester.pumpWidget(
          LyraToastScope(
            controller: toastController,
            child: _buildNowPlayingTest(
              playbackController: controller,
              track: track1,
              musicService: service,
              selectedTabNotifier: tabNotifier,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('lyrics_variant_selector')), findsOneWidget);
        expect(
          find.byKey(const Key('lyrics_variant_chip_hash_broken_lrc')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('lyrics_variant_chip_hash_healthy_txt')),
          findsOneWidget,
        );
        expect(toastController.toasts.length, 1);
        expect(
          toastController.toasts.single.variant,
          LyraToastVariant.destructive,
        );
        expect(toastController.toasts.single.message, 'Corrupt blob payload');

        await tester.tap(
          find.byKey(const Key('lyrics_variant_chip_hash_healthy_txt')),
        );
        await tester.pumpAndSettle();

        expect(find.text('[Verse 1]'), findsOneWidget);
        expect(find.text('Healthy fallback line'), findsOneWidget);
      },
    );

    testWidgets(
      'NowPlayingView skips redundant getTrackLyrics RPC when getEntityTexts succeeds empty',
      (tester) async {
        var getEntityTextsCalls = 0;
        final bridge = StubLyraBridge.permissive();
        await bridge.initialize();
        addTearDown(bridge.dispose);
        bridge.onCommand('text.get_entity_texts', (_) {
          getEntityTextsCalls++;
          return {'code': 200, 'status': 'success', 'data': <dynamic>[]};
        });

        final service = CoreMusicService(bridge: bridge);
        final controller = PlaybackQueueController(autoStartTimer: false);
        addTearDown(controller.dispose);
        controller.play(track1, contextQueue: [track1]);

        final tabNotifier = ValueNotifier<int>(1);
        addTearDown(tabNotifier.dispose);

        await tester.pumpWidget(
          _buildNowPlayingTest(
            playbackController: controller,
            track: track1,
            musicService: service,
            selectedTabNotifier: tabNotifier,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('No lyrics available'), findsOneWidget);
        expect(getEntityTextsCalls, 1);
      },
    );
  });
}
