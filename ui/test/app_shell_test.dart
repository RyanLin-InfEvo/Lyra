// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/widgets/lyra_button.dart';
import 'package:ui/design_system/widgets/lyra_dialog.dart';
import 'package:ui/design_system/widgets/lyra_input.dart';
import 'package:ui/features/albums/album_detail_view.dart';
import 'package:ui/features/albums/albums_view.dart';
import 'package:ui/features/artists/artist_detail_view.dart';
import 'package:ui/features/works/work_detail_view.dart';
import 'package:ui/features/artists/artists_view.dart';
import 'package:ui/features/cas_pool/cas_view.dart';
import 'package:ui/features/common/context_menu_coordinator.dart';
import 'package:ui/features/inspector/asset_inspector_drawer.dart';
import 'package:ui/features/player/views/now_playing_view.dart';
import 'package:ui/features/models/album.dart';
import 'package:ui/features/models/artist.dart';
import 'package:ui/features/models/playlist.dart';
import 'package:ui/features/models/tag.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/models/work.dart';
import 'package:ui/features/playlists/playlist_detail_view.dart';
import 'package:ui/features/playlists/playlists_view.dart';
import 'package:ui/core/bridge/mock_lyra_bridge.dart';
import 'package:ui/core/repositories/track_repository.dart';
import 'package:ui/features/player/controllers/playback_queue_controller.dart';
import 'package:ui/features/services/core_music_service.dart';
import 'package:ui/features/services/music_service.dart';
import 'package:ui/features/settings/services/preferences_service.dart';
import 'package:ui/features/settings/settings_view.dart';
import 'package:ui/features/import/import_workspace.dart';
import 'package:ui/features/shell/app_shell.dart';
import 'package:ui/features/shell/header_bar.dart';
import 'package:ui/features/shell/player_bar.dart';
import 'package:ui/features/shell/sidebar.dart';
import 'package:ui/features/tags/tag_detail_view.dart';
import 'package:ui/features/tags/tags_view.dart';
import 'package:ui/features/tracks/tracks_view.dart';
import 'package:ui/features/works/works_view.dart';
import 'package:ui/main.dart';

class _TrackingPlaylistMusicService extends CoreMusicService {
  _TrackingPlaylistMusicService() : super(bridge: MockLyraBridge());

  final List<String> addedTrackIds = [];

  @override
  Future<void> addTrackToPlaylist(String playlistId, String trackId) async {
    addedTrackIds.add(trackId);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await super.addTrackToPlaylist(playlistId, trackId);
  }
}

class _MutableCatalogMusicService extends CoreMusicService {
  _MutableCatalogMusicService() : super(bridge: MockLyraBridge());

  final Set<String> removedAlbumIds = {};
  final List<Artist> extraArtists = [];
  final List<Track> extraTracks = [];
  final List<Tag> extraTags = [];

  @override
  Future<List<Album>> getAlbums({String? query}) async {
    final base = await super.getAlbums(query: query);
    return base.where((a) => !removedAlbumIds.contains(a.id)).toList();
  }

  @override
  Future<List<Artist>> getArtists({String? query}) async {
    final base = await super.getArtists(query: query);
    return [...base, ...extraArtists];
  }

  @override
  Future<List<Track>> getTracks({String? query}) async {
    final base = await super.getTracks(query: query);
    return [...base, ...extraTracks];
  }

  @override
  Future<List<Tag>> getTags() async {
    final base = await super.getTags();
    return [...base, ...extraTags];
  }
}

class _DuplicatePlaylistMusicService extends CoreMusicService {
  _DuplicatePlaylistMusicService() : super(bridge: MockLyraBridge());

  final List<Playlist> _customPlaylists = [];

  @override
  Future<List<Playlist>> getPlaylists({String? query}) async {
    final base = await super.getPlaylists(query: query);
    return [..._customPlaylists, ...base];
  }

  @override
  Future<Playlist> createPlaylist({
    required String title,
    String? description,
    List<String> trackIds = const [],
  }) async {
    final playlist = Playlist(
      id: 'pl-dup-${_customPlaylists.length + 1}',
      title: title,
      description: description,
      trackIds: List<String>.from(trackIds),
      createdAt: DateTime.now(),
    );
    _customPlaylists.insert(0, playlist);
    return playlist;
  }

  @override
  Future<void> removeTrackFromPlaylist(
    String playlistId,
    String trackId, {
    int? atIndex,
  }) async {
    final idx = _customPlaylists.indexWhere((p) => p.id == playlistId);
    if (idx != -1) {
      final pl = _customPlaylists[idx];
      final updated = List<String>.from(pl.trackIds);
      if (atIndex != null && atIndex >= 0 && atIndex < updated.length) {
        updated.removeAt(atIndex);
      } else {
        updated.remove(trackId);
      }
      _customPlaylists[idx] = pl.copyWith(trackIds: updated);
      return;
    }
    return super.removeTrackFromPlaylist(playlistId, trackId, atIndex: atIndex);
  }
}

Widget _buildAppShellTest({
  MusicService? service,
  PlaybackQueueController? playbackController,
  ValueNotifier<ThemeMode>? themeNotifier,
  Curve? nowPlayingCurve,
  Duration? nowPlayingDuration,
  PreferencesService? preferencesService,
  Map<String, Set<String>>? initialTaggedTrackIds,
}) {
  final themeModeNotifier =
      themeNotifier ?? ValueNotifier<ThemeMode>(ThemeMode.dark);
  const factory = ShadcnFactory();
  final musicService = service ?? CoreMusicService(bridge: MockLyraBridge());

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
            child: AppShell(
              musicService: musicService,
              playbackController: playbackController,
              nowPlayingCurve: nowPlayingCurve ?? LyraAnimation.defaultCurve,
              nowPlayingDuration: nowPlayingDuration ?? LyraAnimation.sheet,
              preferencesService: preferencesService,
              initialTaggedTrackIds: initialTaggedTrackIds,
            ),
          ),
        );
      },
    ),
  );
}

void main() {
  testWidgets('AppShell renders sidebar, header, tracks, and player bar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(_buildAppShellTest());
    await tester.pumpAndSettle();

    // Verify Brand / Sidebar
    expect(find.text('Lyra'), findsOneWidget);
    expect(find.text('Tracks'), findsOneWidget);
    expect(find.text('Works'), findsOneWidget);
    expect(find.text('Albums'), findsOneWidget);
    expect(find.text('Artists'), findsOneWidget);
    expect(find.text('Playlists'), findsOneWidget);
    expect(find.text('Tags'), findsOneWidget);
    expect(find.text('All Playlists'), findsNothing);
    expect(find.text('CAS Storage'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);

    // Verify Tracks table loaded
    expect(find.text('Tracks Library'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(TracksView),
        matching: find.text('Hotel California (Live on MTV 1994)'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(TracksView),
        matching: find.text('So What'),
      ),
      findsOneWidget,
    );

    // Verify Player Bar
    expect(find.byType(LyraPlayerBar), findsOneWidget);

    // Verify redundant status badges are removed per Rule 3
    expect(find.text('Bit-Perfect Engine'), findsNothing);
    expect(find.text('CAS Validated'), findsNothing);
    expect(find.text('Direct Out'), findsNothing);
    expect(find.text('Bit-Perfect CAS'), findsNothing);
  });

  testWidgets('AppShell navigates between all sidebar tabs', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(_buildAppShellTest());
    await tester.pumpAndSettle();

    // 1. Switch to Works
    await tester.tap(find.text('Works'));
    await tester.pumpAndSettle();
    expect(find.byType(WorksView), findsOneWidget);
    expect(find.text('Musical Works'), findsOneWidget);
    expect(find.text('Hotel California'), findsOneWidget);

    // 2. Switch to Albums
    await tester.tap(find.text('Albums'));
    await tester.pumpAndSettle();
    expect(find.byType(AlbumsView), findsOneWidget);
    expect(find.text('Kind of Blue'), findsOneWidget);
    expect(find.text('Hell Freezes Over'), findsOneWidget);

    // 3. Switch to Artists
    await tester.tap(find.text('Artists'));
    await tester.pumpAndSettle();
    expect(find.byType(ArtistsView), findsOneWidget);
    expect(find.text('Miles Davis'), findsWidgets);
    expect(find.text('Pink Floyd'), findsWidgets);

    // 4. Switch to Playlists
    await tester.tap(find.text('Playlists'));
    await tester.pumpAndSettle();
    expect(find.byType(PlaylistsView), findsOneWidget);
    expect(find.text('Audiophile Reference Master'), findsWidgets);
    expect(find.text('Late Night Jazz'), findsWidgets);

    // 5. Switch to Tags
    await tester.tap(find.text('Tags'));
    await tester.pumpAndSettle();
    expect(find.byType(TagsView), findsOneWidget);
    expect(find.text('Tags'), findsWidgets);
    expect(find.text('Audiophile'), findsWidgets);
    expect(find.text('Hi-Res'), findsWidgets);

    // 6. Switch to CAS Storage
    await tester.tap(find.text('CAS Storage').first);
    await tester.pumpAndSettle();
    expect(find.byType(CasView), findsOneWidget);
    expect(find.text('CAS Storage'), findsWidgets);
    expect(find.text('Integrity Hash'), findsOneWidget);

    // 7. Switch to Settings
    await tester.ensureVisible(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsView), findsOneWidget);
    expect(find.text('Waveform Visualization'), findsOneWidget);
    expect(find.text('Zinc Dark'), findsOneWidget);

    // 8. Switch back to Tracks
    await tester.ensureVisible(find.text('Tracks'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tracks'));
    await tester.pumpAndSettle();
    expect(find.byType(TracksView), findsOneWidget);
  });

  testWidgets('AppShell search bar filters tracks in real-time', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(_buildAppShellTest());
    await tester.pumpAndSettle();

    // Enter search query
    final searchInput = find.byType(EditableText).first;
    await tester.enterText(searchInput, 'Daft Punk');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();

    // Should find Giorgio by Moroder in TracksView but not Hotel California
    expect(
      find.descendant(
        of: find.byType(TracksView),
        matching: find.text('Giorgio by Moroder'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(TracksView),
        matching: find.text('Hotel California (Live on MTV 1994)'),
      ),
      findsNothing,
    );
  });

  testWidgets(
    'AppShell sidebar tag click filters tracks library with badge and Tags header opens TagsView',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(_buildAppShellTest());
      await tester.pumpAndSettle();

      // Switch to Albums first
      await tester.tap(find.text('Albums'));
      await tester.pumpAndSettle();
      expect(find.byType(AlbumsView), findsOneWidget);

      // Click 'Audiophile' tag in sidebar
      expect(find.text('Audiophile'), findsOneWidget);
      await tester.tap(find.text('Audiophile'));
      await tester.pumpAndSettle();

      // Should navigate to TracksView with filter badge 'Tag: Audiophile'
      expect(find.byType(TracksView), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(TracksView),
          matching: find.text('Tag: Audiophile'),
        ),
        findsOneWidget,
      );

      // Search controller must NOT be mutated
      final searchInput = tester.widget<EditableText>(
        find.byType(EditableText).first,
      );
      expect(searchInput.controller.text, isEmpty);

      // Clear filter via X button
      await tester.tap(
        find
            .descendant(
              of: find.byType(TracksView),
              matching: find.byIcon(LucideIcons.x),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(TracksView),
          matching: find.text('Tag: Audiophile'),
        ),
        findsNothing,
      );

      // Click 'Tags' header in sidebar -> navigates to TagsView
      await tester.tap(find.text('Tags'));
      await tester.pumpAndSettle();
      expect(find.byType(TagsView), findsOneWidget);
      expect(find.text('Tags'), findsWidgets);
    },
  );

  testWidgets('AppShell sidebar tag tapping toggles selection ON and OFF', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(_buildAppShellTest());
    await tester.pumpAndSettle();

    // 1. Initial state: Audiophile capsule is rendered
    expect(find.text('Audiophile'), findsOneWidget);

    // 2. Tap Audiophile capsule -> selects it, showing filter badge
    await tester.tap(find.text('Audiophile'));
    await tester.pumpAndSettle();

    expect(find.byType(TracksView), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(TracksView),
        matching: find.text('Tag: Audiophile'),
      ),
      findsOneWidget,
    );

    // 3. Tap Audiophile capsule again -> toggles OFF, clearing filter badge
    await tester.tap(find.text('Audiophile'));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(TracksView),
        matching: find.text('Tag: Audiophile'),
      ),
      findsNothing,
    );
  });

  testWidgets(
    'AppShell sidebar supports multi-selection of tags and toggling',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(_buildAppShellTest());
      await tester.pumpAndSettle();

      // 1. Tap Audiophile -> verify filter 'Tag: Audiophile'
      await tester.tap(find.text('Audiophile'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(TracksView),
          matching: find.text('Tag: Audiophile'),
        ),
        findsOneWidget,
      );

      // 2. Tap Hi-Res -> verify multi-tag filter 'Tags: Audiophile, Hi-Res'
      await tester.tap(find.text('Hi-Res'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(TracksView),
          matching: find.text('Tags: Audiophile, Hi-Res'),
        ),
        findsOneWidget,
      );

      // 3. Tap Audiophile again -> verify toggles off, leaving 'Tag: Hi-Res'
      await tester.tap(find.text('Audiophile'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(TracksView),
          matching: find.text('Tag: Hi-Res'),
        ),
        findsOneWidget,
      );

      // 4. Tap Hi-Res again -> verify toggles off, clearing the filter
      await tester.tap(find.text('Hi-Res'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(TracksView),
          matching: find.text('Tag: Hi-Res'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(TracksView),
          matching: find.textContaining('Tag'),
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'AppShell clears _activeTrackFilter unconditionally when switching tabs from sidebar',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(_buildAppShellTest());
      await tester.pumpAndSettle();

      // 1. Filter by Audiophile tag
      await tester.tap(find.text('Audiophile'));
      await tester.pumpAndSettle();

      expect(find.text('Tag: Audiophile'), findsWidgets);
      final shellState = tester.state<AppShellState>(find.byType(AppShell));
      expect(shellState.activeTrackFilter, isNotNull);
      expect(shellState.activeTrackFilter!.label, equals('Tag: Audiophile'));

      // 2. Switch to Albums tab via sidebar
      await tester.tap(find.text('Albums'));
      await tester.pumpAndSettle();

      // 3. activeTrackFilter must be cleared unconditionally on tab switch
      expect(shellState.activeTrackFilter, isNull);
      expect(find.text('Tag: Audiophile'), findsNothing);
    },
  );

  testWidgets(
    'AppShell onWorkSelected resets selectedTagId, selectedTagIds, and selectedPlaylistId',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(_buildAppShellTest());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Works'));
      await tester.pumpAndSettle();

      final shellState = tester.state<AppShellState>(find.byType(AppShell));
      final worksView = tester.widget<WorksView>(find.byType(WorksView));

      // Simulate residual tag and playlist selections
      shellState.setTagAndPlaylistSelectionForTesting(
        tagId: 'tag-001',
        tagIds: {'tag-001'},
        playlistId: 'pl-001',
      );

      // Invoke onWorkSelected callback
      worksView.onWorkSelected!(
        const Work(id: 'wrk-test', title: 'Hotel California'),
      );
      await tester.pumpAndSettle();

      // Acceptance Criteria: onWorkSelected must reset _selectedTagId, _selectedTagIds, _selectedPlaylistId
      expect(shellState.selectedTagId, isNull);
      expect(shellState.selectedTagIds, isEmpty);
      expect(shellState.selectedPlaylistId, isNull);
      expect(shellState.activeTrackFilter, isNull);
      expect(find.byType(WorkDetailView), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(WorkDetailView),
          matching: find.text('Hotel California'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'AppShell filters by hierarchical tag audio/low_quality with subTagName via _taggedTrackIdsByTag',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final service = _MutableCatalogMusicService()
        ..extraTags.add(
          const Tag(
            id: 'tag-008',
            name: 'audio/low_quality',
            category: 'audio',
          ),
        );
      await tester.pumpWidget(
        _buildAppShellTest(
          service: service,
          initialTaggedTrackIds: {
            'tag-008': {'trk-007'},
          },
        ),
      );
      await tester.pumpAndSettle();

      // 1. Group # audio has low_quality capsule
      expect(find.text('# audio'), findsOneWidget);
      expect(find.text('low_quality'), findsOneWidget);

      // 2. Tap low_quality capsule -> selects it, filter badge shown
      await tester.tap(find.text('low_quality'));
      await tester.pumpAndSettle();

      expect(find.byType(TracksView), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(TracksView),
          matching: find.text('Tag: audio/low_quality'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(TracksView),
          matching: find.text('Brothers in Arms'),
        ),
        findsWidgets,
      );
      expect(
        find.descendant(
          of: find.byType(TracksView),
          matching: find.text('Dire Straits'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(TracksView),
          matching: find.text('Hotel California (Live on MTV 1994)'),
        ),
        findsNothing,
      );

      // 3. Tap low_quality capsule again -> toggles OFF
      await tester.tap(find.text('low_quality'));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(TracksView),
          matching: find.text('Tag: audio/low_quality'),
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'AppShell PlaylistsView "New Playlist" action creates playlist and sidebar has no redundant button',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(_buildAppShellTest());
      await tester.pumpAndSettle();

      // Verify no "+ New Playlist" button in sidebar
      expect(find.text('+ New Playlist'), findsNothing);

      // Navigate to Playlists tab
      await tester.tap(find.text('Playlists'));
      await tester.pumpAndSettle();
      expect(find.byType(PlaylistsView), findsOneWidget);

      // Click top-right 'New Playlist' button in PlaylistsView
      final newPlaylistBtn = find.descendant(
        of: find.byType(PlaylistsView),
        matching: find.text('New Playlist'),
      );
      expect(newPlaylistBtn, findsOneWidget);
      await tester.tap(newPlaylistBtn);
      await tester.pumpAndSettle();

      // Should have newly created playlist in the list
      expect(find.text('New Playlist 4'), findsWidgets);
    },
  );

  testWidgets(
    'AppShell clicking a playlist opens PlaylistDetailView and back navigation returns to PlaylistsView',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(_buildAppShellTest());
      await tester.pumpAndSettle();

      // Navigate to Playlists tab
      await tester.tap(find.text('Playlists').first);
      await tester.pumpAndSettle();
      expect(find.byType(PlaylistsView), findsOneWidget);
      expect(find.byType(PlaylistDetailView), findsNothing);

      // Click on a playlist card
      await tester.tap(find.text('Audiophile Reference Master').first);
      await tester.pumpAndSettle();

      // Verify PlaylistDetailView is now displayed
      expect(find.byType(PlaylistDetailView), findsOneWidget);
      expect(find.text('PLAYLIST'), findsOneWidget);
      expect(find.text('Audiophile Reference Master'), findsWidgets);
      expect(find.text('Play All'), findsOneWidget);
      expect(find.text('Shuffle All'), findsOneWidget);

      // Click back button in PlaylistDetailView
      await tester.tap(
        find.byKey(const Key('playlist_detail_back_button')).first,
      );
      await tester.pumpAndSettle();

      // Verify returned to PlaylistsView
      expect(find.byType(PlaylistsView), findsOneWidget);
      expect(find.byType(PlaylistDetailView), findsNothing);

      // Re-enter PlaylistDetailView
      await tester.tap(find.text('Audiophile Reference Master').first);
      await tester.pumpAndSettle();
      expect(find.byType(PlaylistDetailView), findsOneWidget);

      // Click 'Playlists' in sidebar navigation to return to grid
      await tester.tap(find.text('Playlists').first);
      await tester.pumpAndSettle();
      expect(find.byType(PlaylistsView), findsOneWidget);
      expect(find.byType(PlaylistDetailView), findsNothing);
    },
  );

  testWidgets(
    'AppShell removes duplicate track by index from playlist without affecting earlier instance',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final service = _DuplicatePlaylistMusicService();
      final dupPl = await service.createPlaylist(
        title: 'Duplicates Test',
        trackIds: const ['trk-001', 'trk-002', 'trk-001'],
      );

      await tester.pumpWidget(_buildAppShellTest(service: service));
      await tester.pumpAndSettle();

      // Navigate to Playlists tab
      await tester.tap(find.text('Playlists').first);
      await tester.pumpAndSettle();

      // Click on 'Duplicates Test' playlist
      await tester.tap(find.text('Duplicates Test').first);
      await tester.pumpAndSettle();

      expect(find.byType(PlaylistDetailView), findsOneWidget);
      // Key for 2nd instance of trk-001 is playlist_track_trk-001_1
      final secondInstance = find.byKey(
        const ValueKey('playlist_track_trk-001_1'),
      );
      expect(secondInstance, findsOneWidget);

      // Right-click second instance and remove
      await tester.tap(
        secondInstance,
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Remove from Playlist'));
      await tester.pumpAndSettle();

      // Verify second instance is removed, first instance remains
      expect(
        find.byKey(const ValueKey('playlist_track_trk-001_0')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('playlist_track_trk-001_1')),
        findsNothing,
      );

      // Verify updated trackIds in service
      final updatedPlaylists = await service.getPlaylists();
      final updatedPl = updatedPlaylists.firstWhere((p) => p.id == dupPl.id);
      expect(updatedPl.trackIds, equals(['trk-001', 'trk-002']));
    },
  );

  testWidgets(
    'AppShell resets _selectedPlaylistId when switching to Playlists tab from another tab',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(_buildAppShellTest());
      await tester.pumpAndSettle();

      // 1. Go to Playlists tab and click a playlist
      await tester.tap(find.text('Playlists').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Audiophile Reference Master').first);
      await tester.pumpAndSettle();
      expect(find.byType(PlaylistDetailView), findsOneWidget);

      // 2. Switch to Tracks tab
      await tester.tap(find.text('Tracks').first);
      await tester.pumpAndSettle();
      expect(find.byType(TracksView), findsOneWidget);
      expect(find.byType(PlaylistDetailView), findsNothing);

      // 3. Switch back to Playlists tab
      await tester.tap(find.text('Playlists').first);
      await tester.pumpAndSettle();

      // Should open PlaylistsView grid, NOT the previously selected playlist
      expect(find.byType(PlaylistsView), findsOneWidget);
      expect(find.byType(PlaylistDetailView), findsNothing);
    },
  );

  testWidgets(
    'AppShell top search bar does not wipe out tracks when resolving playlist tracks',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(_buildAppShellTest());
      await tester.pumpAndSettle();

      // Type search in top search bar that only matches 'Daft Punk' (trk-003)
      final searchInput = find.byType(EditableText).first;
      await tester.enterText(searchInput, 'Daft Punk');
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();

      // Go to Playlists tab
      await tester.tap(find.text('Playlists').first);
      await tester.pumpAndSettle();

      // Click on 'Audiophile Reference Master' which contains trk-001, trk-002, trk-003
      await tester.tap(find.text('Audiophile Reference Master').first);
      await tester.pumpAndSettle();

      expect(find.byType(PlaylistDetailView), findsOneWidget);
      // All 3 tracks should be resolved from _catalogTracks, not lost!
      expect(
        find.descendant(
          of: find.byType(PlaylistDetailView),
          matching: find.text('Hotel California (Live on MTV 1994)'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(PlaylistDetailView),
          matching: find.text('So What'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(PlaylistDetailView),
          matching: find.text('Giorgio by Moroder'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'AppShell responsive sidebar collapses automatically on small screens and allows toggle',
    (tester) async {
      // 1. Wide Desktop (1280px) -> Sidebar expanded by default
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(_buildAppShellTest());
      await tester.pumpAndSettle();

      expect(find.text('Lyra'), findsOneWidget);
      expect(find.text('LIBRARY'), findsOneWidget);
      expect(find.text('Playlists'), findsOneWidget);
      expect(find.byTooltip('Toggle Sidebar  Ctrl+B'), findsOneWidget);

      final lyraPosExpanded = tester.getTopLeft(find.text('Lyra'));
      final togglePosExpanded = tester.getTopLeft(
        find.byTooltip('Toggle Sidebar  Ctrl+B'),
      );

      // 2. Toggle collapse manually on wide desktop
      await tester.tap(find.byTooltip('Toggle Sidebar  Ctrl+B'));
      await tester.pumpAndSettle();

      expect(find.text('LIBRARY'), findsNothing);
      expect(find.text('Playlists'), findsNothing);
      expect(find.byTooltip('Toggle Sidebar  Ctrl+B'), findsOneWidget);

      // Lyra brand text and Toggle Sidebar button remain strictly stationary in the independent Top layer
      expect(find.text('Lyra'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Lyra')), equals(lyraPosExpanded));
      expect(
        tester.getTopLeft(find.byTooltip('Toggle Sidebar  Ctrl+B')),
        equals(togglePosExpanded),
      );

      // 3. Small Screen (< 900px, e.g. 800px) -> Effective collapsed
      tester.view.physicalSize = const Size(800, 600);
      await tester.pumpAndSettle();

      expect(find.text('LIBRARY'), findsNothing);
      expect(find.text('Playlists'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(LyraSidebar),
          matching: find.text('Collapse'),
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'LyraSidebar icons and logo are precisely centered when collapsed',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(_buildAppShellTest());
      await tester.pumpAndSettle();

      // Collapse sidebar
      await tester.tap(find.byTooltip('Toggle Sidebar  Ctrl+B'));
      await tester.pumpAndSettle();

      // 1. Sidebar width is 64.0
      final sidebarFinder = find.byType(LyraSidebar);
      expect(sidebarFinder, findsOneWidget);
      final sidebarSize = tester.getSize(sidebarFinder);
      expect(sidebarSize.width, 64.0);

      // 2. Music icon removed per Apple HIG & minimal design
      final musicIcon = find.descendant(
        of: sidebarFinder,
        matching: find.byIcon(LucideIcons.music),
      );
      expect(musicIcon, findsNothing);

      // 3. Navigation icons are centered at x = 31.5
      final tracksIcon = find.descendant(
        of: sidebarFinder,
        matching: find.byIcon(LucideIcons.listMusic),
      );
      expect(tracksIcon, findsOneWidget);
      expect(tester.getCenter(tracksIcon).dx, 31.5);

      final worksIcon = find.descendant(
        of: sidebarFinder,
        matching: find.byIcon(LucideIcons.layers),
      );
      expect(worksIcon, findsOneWidget);
      expect(tester.getCenter(worksIcon).dx, 31.5);

      final albumsIcon = find.descendant(
        of: sidebarFinder,
        matching: find.byIcon(LucideIcons.disc),
      );
      expect(albumsIcon, findsOneWidget);
      expect(tester.getCenter(albumsIcon).dx, 31.5);

      final artistsIcon = find.descendant(
        of: sidebarFinder,
        matching: find.byIcon(LucideIcons.mic),
      );
      expect(artistsIcon, findsOneWidget);
      expect(tester.getCenter(artistsIcon).dx, 31.5);

      final playlistsIcon = find.descendant(
        of: sidebarFinder,
        matching: find.byIcon(LucideIcons.listPlus),
      );
      expect(playlistsIcon, findsOneWidget);
      expect(tester.getCenter(playlistsIcon).dx, 31.5);

      final tagIcon = find.descendant(
        of: sidebarFinder,
        matching: find.byIcon(LucideIcons.tag),
      );
      expect(tagIcon, findsOneWidget);
      expect(tester.getCenter(tagIcon).dx, 31.5);

      final casIcon = find.descendant(
        of: sidebarFinder,
        matching: find.byIcon(LucideIcons.hardDrive),
      );
      expect(casIcon, findsOneWidget);
      expect(tester.getCenter(casIcon).dx, 31.5);

      final settingsIcon = find.descendant(
        of: sidebarFinder,
        matching: find.byIcon(LucideIcons.settings),
      );
      expect(settingsIcon, findsOneWidget);
      expect(tester.getCenter(settingsIcon).dx, 31.5);

      // 4. Collapse toggle icon is not present at sidebar bottom per HIG
      expect(
        find.descendant(
          of: sidebarFinder,
          matching: find.byIcon(LucideIcons.chevronRight),
        ),
        findsNothing,
      );

      // 5. Verify text labels are hidden
      expect(find.text('Tracks'), findsNothing);
      expect(find.text('Works'), findsNothing);
      expect(find.text('Albums'), findsNothing);
      expect(find.text('Artists'), findsNothing);
      expect(
        find.descendant(of: sidebarFinder, matching: find.text('Collapse')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'AppShell search bar query does not filter or wipe out left sidebar playlists',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(_buildAppShellTest());
      await tester.pumpAndSettle();

      // Verify sidebar contains initial playlists
      final sidebarFinder = find.byType(LyraSidebar);
      expect(
        find.descendant(
          of: sidebarFinder,
          matching: find.text('Audiophile Reference Master'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: sidebarFinder,
          matching: find.text('Late Night Jazz'),
        ),
        findsOneWidget,
      );

      // Perform a search query that matches a track but NO playlist
      final searchInput = find.byType(EditableText).first;
      await tester.enterText(searchInput, 'Daft Punk');
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();

      // Main content filtered
      expect(
        find.descendant(
          of: find.byType(TracksView),
          matching: find.text('Giorgio by Moroder'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(TracksView),
          matching: find.text('Hotel California (Live on MTV 1994)'),
        ),
        findsNothing,
      );

      // Left sidebar navigation playlists remain intact and visible
      expect(
        find.descendant(
          of: sidebarFinder,
          matching: find.text('Audiophile Reference Master'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: sidebarFinder,
          matching: find.text('Late Night Jazz'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'AppShell AlbumsView navigation opens AlbumDetailView without mutating search input',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(_buildAppShellTest());
      await tester.pumpAndSettle();

      // Navigate to Albums
      await tester.tap(find.text('Albums'));
      await tester.pumpAndSettle();
      expect(find.byType(AlbumsView), findsOneWidget);

      // Click 'Hell Freezes Over' album card
      await tester.tap(find.text('Hell Freezes Over'));
      await tester.pumpAndSettle();

      // Should open independent AlbumDetailView
      expect(find.byType(AlbumDetailView), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AlbumDetailView),
          matching: find.text('ALBUM'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(AlbumDetailView),
          matching: find.text('Hotel California (Live on MTV 1994)'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(AlbumDetailView),
          matching: find.text('So What'),
        ),
        findsNothing,
      );

      // Search controller must NOT be mutated
      final searchInput = tester.widget<EditableText>(
        find.byType(EditableText).first,
      );
      expect(searchInput.controller.text, isEmpty);

      // Back button returns to AlbumsView grid
      await tester.tap(find.byKey(const Key('album_detail_back_button')).first);
      await tester.pumpAndSettle();
      expect(find.byType(AlbumsView), findsOneWidget);
      expect(find.byType(AlbumDetailView), findsNothing);
    },
  );

  testWidgets(
    'AppShell WorksView filters TracksView while ArtistsView opens ArtistDetailView with album shelf',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(_buildAppShellTest());
      await tester.pumpAndSettle();

      // 1. Works navigation opens independent exact work_id WorkDetailView
      await tester.tap(find.text('Works'));
      await tester.pumpAndSettle();
      expect(find.byType(WorksView), findsOneWidget);

      await tester.tap(find.text('Hotel California'));
      await tester.pumpAndSettle();

      expect(find.byType(WorkDetailView), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(WorkDetailView),
          matching: find.text('Hotel California (Live on MTV 1994)'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(WorkDetailView),
          matching: find.text('So What'),
        ),
        findsNothing,
      );

      // Search text still empty
      var searchInput = tester.widget<EditableText>(
        find.byType(EditableText).first,
      );
      expect(searchInput.controller.text, isEmpty);

      // 2. Artists navigation opens ArtistDetailView with albums shelf + tracks
      await tester.tap(find.text('Artists'));
      await tester.pumpAndSettle();
      expect(find.byType(ArtistsView), findsOneWidget);

      await tester.tap(find.text('Miles Davis'));
      await tester.pumpAndSettle();

      expect(find.byType(ArtistDetailView), findsOneWidget);
      expect(find.byKey(const Key('artist_albums_shelf')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('artist_albums_shelf')),
          matching: find.text('Kind of Blue'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(ArtistDetailView),
          matching: find.text('So What'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(ArtistDetailView),
          matching: find.text('Blue in Green'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(ArtistDetailView),
          matching: find.text('Hotel California (Live on MTV 1994)'),
        ),
        findsNothing,
      );

      // Clicking Kind of Blue inside artist albums shelf opens AlbumDetailView and returns back to ArtistDetailView
      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('artist_albums_shelf')),
          matching: find.text('Kind of Blue'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AlbumDetailView), findsOneWidget);
      await tester.tap(find.byKey(const Key('album_detail_back_button')).first);
      await tester.pumpAndSettle();
      expect(find.byType(ArtistDetailView), findsOneWidget);

      // Search text still empty
      searchInput = tester.widget<EditableText>(
        find.byType(EditableText).first,
      );
      expect(searchInput.controller.text, isEmpty);

      // 3. Clicking Tracks in sidebar opens unfiltered TracksView
      await tester.tap(find.text('Tracks'));
      await tester.pumpAndSettle();

      expect(find.byType(TracksView), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(TracksView),
          matching: find.text('Hotel California (Live on MTV 1994)'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(TracksView),
          matching: find.text('So What'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Toggling theme from header updates background, sidebar, playlist cards, and tags in real-time',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final themeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
      addTearDown(themeNotifier.dispose);

      await tester.pumpWidget(_buildAppShellTest(themeNotifier: themeNotifier));
      await tester.pumpAndSettle();

      // 1. Initial dark mode
      expect(themeNotifier.value, equals(ThemeMode.dark));
      final scaffoldDark = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(scaffoldDark.backgroundColor, equals(LyraColors.charcoal950));

      // Toggle to Light Mode via theme button in HeaderBar (shows sun icon in dark mode)
      final themeToggleBtn = find.byIcon(LucideIcons.sun);
      expect(themeToggleBtn, findsOneWidget);
      await tester.tap(themeToggleBtn);
      await tester.pumpAndSettle();

      expect(themeNotifier.value, equals(ThemeMode.light));
      expect(find.byIcon(LucideIcons.moon), findsOneWidget);
      final scaffoldLight = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(scaffoldLight.backgroundColor, equals(const Color(0xFFFFFFFF)));

      // 2. Check PlaylistsView in Light Mode
      await tester.tap(find.text('Playlists').first);
      await tester.pumpAndSettle();
      expect(find.byType(PlaylistsView), findsOneWidget);

      // Verify that ShadTheme inside PlaylistsView is light
      final playlistsElement = find.byType(PlaylistsView).evaluate().first;
      final playlistsShadTheme = ShadTheme.of(playlistsElement);
      expect(playlistsShadTheme.brightness, equals(Brightness.light));
      expect(
        playlistsShadTheme.colorScheme.card,
        equals(const ShadZincColorScheme.light().card),
      );

      // 3. Check TagsView in Light Mode
      await tester.tap(find.text('Tags').first);
      await tester.pumpAndSettle();
      expect(find.byType(TagsView), findsOneWidget);

      final tagsElement = find.byType(TagsView).evaluate().first;
      final tagsShadTheme = ShadTheme.of(tagsElement);
      expect(tagsShadTheme.brightness, equals(Brightness.light));
      expect(
        tagsShadTheme.colorScheme.card,
        equals(const ShadZincColorScheme.light().card),
      );

      // 4. Check SettingsView and switch back to Dark Mode via Settings card
      await tester.ensureVisible(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsView), findsOneWidget);

      // Tap the Zinc Dark theme option card
      await tester.tap(find.text('Zinc Dark'));
      await tester.pumpAndSettle();

      expect(themeNotifier.value, equals(ThemeMode.dark));
      final scaffoldBackDark = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(scaffoldBackDark.backgroundColor, equals(LyraColors.charcoal950));
    },
  );

  testWidgets(
    'AppShell opens AssetInspectorDrawer from PlayerBar, track info icon, track resolution badge, and dynamically updates on track switch',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(_buildAppShellTest());
      await tester.pumpAndSettle();

      // 1. Initial State: Inspector is closed
      expect(find.byType(AssetInspectorDrawer), findsNothing);

      // 2. Open Inspector via PlayerBar inspect button
      final playerBarFinder = find.byType(LyraPlayerBar);
      final playerBarInspectBtn = find.descendant(
        of: playerBarFinder,
        matching: find.byIcon(LucideIcons.fileSearch),
      );
      expect(playerBarInspectBtn, findsOneWidget);
      await tester.tap(playerBarInspectBtn);
      await tester.pumpAndSettle();

      // Drawer is opened
      expect(find.byType(AssetInspectorDrawer), findsOneWidget);
      expect(find.text('Inspector'), findsOneWidget);
      expect(find.text('Audio Specifications'), findsOneWidget);
      expect(find.text('Source Information'), findsOneWidget);

      // 3. Dynamic track update: while inspector is open, select a different track ('So What')
      final soWhatTrack = find.descendant(
        of: find.byType(TracksView),
        matching: find.text('So What'),
      );
      expect(soWhatTrack, findsOneWidget);
      await tester.tap(soWhatTrack);
      await tester.pumpAndSettle();

      // Inspector dynamically updates to 'So What'
      expect(find.byType(AssetInspectorDrawer), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AssetInspectorDrawer),
          matching: find.text('So What'),
        ),
        findsWidgets,
      );

      // 4. Toggle Inspector off via PlayerBar button
      await tester.tap(playerBarInspectBtn);
      await tester.pumpAndSettle();
      expect(find.byType(AssetInspectorDrawer), findsNothing);

      // 5. Open Inspector via Track row resolution badge
      final firstTrackResolutionBadge = find.descendant(
        of: find.byType(TracksView),
        matching: find.textContaining('24-bit/96kHz'),
      );
      expect(firstTrackResolutionBadge, findsWidgets);
      await tester.tap(firstTrackResolutionBadge.first);
      await tester.pumpAndSettle();

      expect(find.byType(AssetInspectorDrawer), findsOneWidget);
      expect(find.text('Hotel California (Live on MTV 1994)'), findsWidgets);

      // 6. Close Drawer via X button in header
      final drawerCloseBtn = find.descendant(
        of: find.byType(AssetInspectorDrawer),
        matching: find.byIcon(LucideIcons.x),
      );
      expect(drawerCloseBtn, findsOneWidget);
      await tester.tap(drawerCloseBtn);
      await tester.pumpAndSettle();

      expect(find.byType(AssetInspectorDrawer), findsNothing);

      // 7. Open Inspector via PlayerBar inspect button again
      await tester.tap(playerBarInspectBtn);
      await tester.pumpAndSettle();

      expect(find.byType(AssetInspectorDrawer), findsOneWidget);

      // 8. Close Drawer again
      await tester.tap(drawerCloseBtn);
      await tester.pumpAndSettle();
      expect(find.byType(AssetInspectorDrawer), findsNothing);

      // 9. Open Inspector by clicking on a Track Resolution Badge (Hotel California row)
      final hotelRow = find.ancestor(
        of: find.text('Hotel California (Live on MTV 1994)').first,
        matching: find.byType(Row),
      );
      final trackResolutionBadge = find.descendant(
        of: hotelRow,
        matching: find.textContaining('24-bit/96kHz'),
      );
      expect(trackResolutionBadge, findsWidgets);
      await tester.tap(trackResolutionBadge.first);
      await tester.pumpAndSettle();

      expect(find.byType(AssetInspectorDrawer), findsOneWidget);
      expect(find.text('Hotel California (Live on MTV 1994)'), findsWidgets);
      expect(find.text('CD-Rip'), findsOneWidget);

      // 10. Navigate to CAS Storage and click a blob to inspect
      await tester.tap(find.text('CAS Storage').first);
      await tester.pumpAndSettle();
      expect(find.byType(CasView), findsOneWidget);

      // Tap on a CAS object row cell (MIME type) in CasView to inspect asset
      final casRowCell = find.text('audio/flac').first;
      expect(casRowCell, findsOneWidget);
      await tester.tap(casRowCell);
      await tester.pumpAndSettle();

      // Verify inspector switches to CAS Asset mode
      expect(find.byType(AssetInspectorDrawer), findsOneWidget);
      expect(find.text('CAS Asset'), findsOneWidget);
    },
  );

  testWidgets(
    'AppShell keeps Sidebar, HeaderBar, and PlayerBar visible and interactive when NowPlaying is expanded',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(_buildAppShellTest());
      await tester.pumpAndSettle();

      // 1. Play a track by tapping the first track in TracksView
      final trackFinder = find
          .text('Hotel California (Live on MTV 1994)')
          .first;
      await tester.tap(trackFinder);
      await tester.pumpAndSettle();

      // Verify NowPlayingView is initially pre-warmed offscreen
      final initialSlide = tester.widget<AnimatedSlide>(
        find.byKey(const ValueKey('now_playing_animated_slide')),
      );
      expect(initialSlide.offset, equals(const Offset(0.0, 1.0)));
      final initialIgnorePointer = tester.widget<IgnorePointer>(
        find.byKey(const ValueKey('now_playing_ignore_pointer')),
      );
      expect(initialIgnorePointer.ignoring, isTrue);
      final initialVisibility = tester.widget<Visibility>(
        find.byKey(const ValueKey('now_playing_visibility')),
      );
      expect(initialVisibility.visible, isFalse);
      expect(initialVisibility.maintainState, isTrue);

      // PlayerBar toggle button is chevronUp
      expect(find.byIcon(LucideIcons.chevronUp), findsOneWidget);
      expect(find.byTooltip('Expand Now Playing'), findsOneWidget);

      // 2. Expand NowPlaying by tapping the expand button on PlayerBar
      await tester.tap(find.byTooltip('Expand Now Playing'));
      await tester.pumpAndSettle();

      // NowPlayingView is now slid into view in the center area
      final expandedSlide = tester.widget<AnimatedSlide>(
        find.byKey(const ValueKey('now_playing_animated_slide')),
      );
      expect(expandedSlide.offset, equals(Offset.zero));
      final expandedIgnorePointer = tester.widget<IgnorePointer>(
        find.byKey(const ValueKey('now_playing_ignore_pointer')),
      );
      expect(expandedIgnorePointer.ignoring, isFalse);
      final expandedVisibility = tester.widget<Visibility>(
        find.byKey(const ValueKey('now_playing_visibility')),
      );
      expect(expandedVisibility.visible, isTrue);
      expect(find.byType(NowPlayingView), findsOneWidget);

      // 3. Verify Sidebar, HeaderBar, and PlayerBar remain fully visible!
      expect(find.byType(LyraSidebar), findsOneWidget);
      expect(find.byType(LyraHeaderBar), findsOneWidget);
      expect(find.byType(LyraPlayerBar), findsOneWidget);

      // PlayerBar now shows chevronDown with Collapse tooltip
      expect(find.byTooltip('Collapse Now Playing'), findsOneWidget);

      // Sidebar items remain visible
      expect(find.text('Tracks'), findsOneWidget);
      expect(find.text('Albums'), findsOneWidget);
      expect(find.text('Artists'), findsWidgets);

      // HeaderBar search input remains interactive
      final searchInput = find.byType(EditableText).first;
      await tester.enterText(searchInput, 'Miles');
      await tester.pumpAndSettle();
      final editable = tester.widget<EditableText>(searchInput);
      expect(editable.controller.text, equals('Miles'));

      // 4. Collapse NowPlaying by tapping the Collapse button on PlayerBar
      await tester.tap(find.byTooltip('Collapse Now Playing'));
      await tester.pumpAndSettle();

      // NowPlayingView is collapsed and slid back offscreen
      final collapsedSlide = tester.widget<AnimatedSlide>(
        find.byKey(const ValueKey('now_playing_animated_slide')),
      );
      expect(collapsedSlide.offset, equals(const Offset(0.0, 1.0)));
      final collapsedIgnorePointer = tester.widget<IgnorePointer>(
        find.byKey(const ValueKey('now_playing_ignore_pointer')),
      );
      expect(collapsedIgnorePointer.ignoring, isTrue);
      final collapsedVisibility = tester.widget<Visibility>(
        find.byKey(const ValueKey('now_playing_visibility')),
      );
      expect(collapsedVisibility.visible, isFalse);
      expect(find.byTooltip('Expand Now Playing'), findsOneWidget);
      expect(find.byIcon(LucideIcons.chevronUp), findsOneWidget);

      // 5. Expand again and collapse via Escape keyboard shortcut
      await tester.tap(find.byTooltip('Expand Now Playing'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<AnimatedSlide>(
              find.byKey(const ValueKey('now_playing_animated_slide')),
            )
            .offset,
        equals(Offset.zero),
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<AnimatedSlide>(
              find.byKey(const ValueKey('now_playing_animated_slide')),
            )
            .offset,
        equals(const Offset(0.0, 1.0)),
      );
    },
  );

  testWidgets(
    'NowPlayingView overlay does not have artificial drop shadow BoxShadow in Light Theme',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final lightThemeNotifier = ValueNotifier<ThemeMode>(ThemeMode.light);
      addTearDown(lightThemeNotifier.dispose);

      await tester.pumpWidget(
        _buildAppShellTest(themeNotifier: lightThemeNotifier),
      );
      await tester.pumpAndSettle();

      // Start playback and expand Now Playing
      final trackFinder = find
          .descendant(
            of: find.byType(TracksView),
            matching: find.text('Hotel California (Live on MTV 1994)'),
          )
          .first;
      await tester.tap(trackFinder);
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Expand Now Playing'));
      await tester.pumpAndSettle();

      expect(find.byType(NowPlayingView), findsOneWidget);

      // Ensure there is no DecoratedBox ancestor with BoxShadow between Visibility and NowPlayingView
      final nowPlayingVisibility = find.byKey(
        const ValueKey('now_playing_visibility'),
      );
      final decoratedBoxAncestors = find.ancestor(
        of: find.byType(NowPlayingView),
        matching: find.descendant(
          of: nowPlayingVisibility,
          matching: find.byType(DecoratedBox),
        ),
      );
      expect(decoratedBoxAncestors, findsNothing);
    },
  );

  testWidgets(
    'AppShell isolates AnimatedSlide within RepaintBoundary and supports custom animation curve and duration',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      const customCurve = LyraAnimation.springGentle;
      const customDuration = Duration(milliseconds: 280);

      await tester.pumpWidget(
        _buildAppShellTest(
          nowPlayingCurve: customCurve,
          nowPlayingDuration: customDuration,
        ),
      );
      await tester.pumpAndSettle();

      // 1. Verify AnimatedSlide configured with custom curve and duration
      final slideFinder = find.byKey(
        const ValueKey('now_playing_animated_slide'),
      );
      expect(slideFinder, findsOneWidget);
      final slideWidget = tester.widget<AnimatedSlide>(slideFinder);
      expect(slideWidget.curve, equals(customCurve));
      expect(slideWidget.duration, equals(customDuration));

      // 2. Verify AnimatedSlide is isolated inside an outer RepaintBoundary
      final ancestorRepaint = find.ancestor(
        of: slideFinder,
        matching: find.byType(RepaintBoundary),
      );
      expect(ancestorRepaint, findsWidgets);

      // 3. Verify HeaderBar and PlayerBar are encapsulated within RepaintBoundary
      expect(
        find.ancestor(
          of: find.byType(LyraHeaderBar),
          matching: find.byType(RepaintBoundary),
        ),
        findsWidgets,
      );
      expect(
        find.ancestor(
          of: find.byType(LyraPlayerBar),
          matching: find.byType(RepaintBoundary),
        ),
        findsWidgets,
      );
    },
  );

  testWidgets(
    'AppShell persists column visibility customizations across tab switches',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(_buildAppShellTest());
      await tester.pumpAndSettle();

      final tracksHeader = find.byKey(const Key('tracks_table_header'));
      expect(tracksHeader, findsOneWidget);

      // In initial Tracks view, verify Album is visible
      expect(
        find.descendant(of: tracksHeader, matching: find.text('Album')),
        findsOneWidget,
      );

      final gesture = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await gesture.down(tester.getCenter(tracksHeader));
      await gesture.up();
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('track_col_menu_album')));
      await tester.pumpAndSettle();

      // Album is now hidden
      expect(
        find.descendant(of: tracksHeader, matching: find.text('Album')),
        findsNothing,
      );

      // Switch to Works tab
      await tester.tap(find.text('Works'));
      await tester.pumpAndSettle();
      expect(find.byType(WorksView), findsOneWidget);

      // Right click Works header to toggle off Year / Date
      final worksHeader = find.byKey(const Key('works_table_header'));
      expect(worksHeader, findsOneWidget);

      await gesture.down(tester.getCenter(worksHeader));
      await gesture.up();
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: worksHeader,
          matching: find.text('Composition Year / Date'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('work_col_menu_date')));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: worksHeader,
          matching: find.text('Composition Year / Date'),
        ),
        findsNothing,
      );

      // Switch back to Tracks tab
      await tester.tap(find.text('Tracks'));
      await tester.pumpAndSettle();
      expect(find.byType(TracksView), findsOneWidget);

      final tracksHeaderAgain = find.byKey(const Key('tracks_table_header'));
      // Verify Album is still hidden (session persistence)
      expect(
        find.descendant(of: tracksHeaderAgain, matching: find.text('Album')),
        findsNothing,
      );

      // Switch back to Works tab
      await tester.tap(find.text('Works'));
      await tester.pumpAndSettle();
      expect(find.byType(WorksView), findsOneWidget);

      final worksHeaderAgain = find.byKey(const Key('works_table_header'));
      // Verify Composition Year / Date is still hidden (session persistence)
      expect(
        find.descendant(
          of: worksHeaderAgain,
          matching: find.text('Composition Year / Date'),
        ),
        findsNothing,
      );
    },
  );

  testWidgets('AppShell persists column order customizations across tab switches', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(_buildAppShellTest());
    await tester.pumpAndSettle();

    // 1. In TracksView, verify # is to the left of Time
    final tracksHeader = find.byKey(const Key('tracks_table_header'));
    expect(tracksHeader, findsOneWidget);
    expect(
      tester.getTopLeft(find.text('#')).dx,
      lessThan(
        tester
            .getTopLeft(
              find.descendant(of: tracksHeader, matching: find.text('Time')),
            )
            .dx,
      ),
    );

    // Right-click Tracks header to reorder Time to the front
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await gesture.down(tester.getCenter(tracksHeader));
    await gesture.up();
    await tester.pumpAndSettle();

    final durationGrip = find.descendant(
      of: find.byKey(const Key('track_col_menu_duration')),
      matching: find.byIcon(LucideIcons.gripVertical),
    );
    await tester.timedDrag(
      durationGrip,
      const Offset(0, -450),
      const Duration(milliseconds: 500),
    );
    await tester.pumpAndSettle();

    expect(
      tester
          .getTopLeft(
            find.descendant(of: tracksHeader, matching: find.text('Time')),
          )
          .dx,
      lessThan(tester.getTopLeft(find.text('#')).dx),
    );

    // 2. Switch to Works tab
    await tester.tap(find.text('Works'));
    await tester.pumpAndSettle();
    expect(find.byType(WorksView), findsOneWidget);

    // In WorksView, verify # is to the left of MusicBrainz ID
    final worksHeader = find.byKey(const Key('works_table_header'));
    expect(
      tester
          .getTopLeft(
            find.descendant(of: worksHeader, matching: find.text('#')),
          )
          .dx,
      lessThan(
        tester
            .getTopLeft(
              find.descendant(
                of: worksHeader,
                matching: find.text('MusicBrainz ID'),
              ),
            )
            .dx,
      ),
    );

    // Right-click Works header to reorder MusicBrainz ID to the front
    await gesture.down(tester.getCenter(worksHeader));
    await gesture.up();
    await tester.pumpAndSettle();

    final mbGrip = find.descendant(
      of: find.byKey(const Key('work_col_menu_musicbrainzId')),
      matching: find.byIcon(LucideIcons.gripVertical),
    );
    await tester.timedDrag(
      mbGrip,
      const Offset(0, -320),
      const Duration(milliseconds: 500),
    );
    await tester.pumpAndSettle();

    expect(
      tester
          .getTopLeft(
            find.descendant(
              of: worksHeader,
              matching: find.text('MusicBrainz ID'),
            ),
          )
          .dx,
      lessThan(
        tester
            .getTopLeft(
              find.descendant(of: worksHeader, matching: find.text('#')),
            )
            .dx,
      ),
    );

    // 3. Switch back to Tracks tab
    await tester.tap(find.text('Tracks'));
    await tester.pumpAndSettle();
    expect(find.byType(TracksView), findsOneWidget);

    // Verify Time is STILL to the left of # (column order preserved across tabs)
    final tracksHeaderRevisited = find.byKey(const Key('tracks_table_header'));
    expect(
      tester
          .getTopLeft(
            find.descendant(
              of: tracksHeaderRevisited,
              matching: find.text('Time'),
            ),
          )
          .dx,
      lessThan(
        tester
            .getTopLeft(
              find.descendant(
                of: tracksHeaderRevisited,
                matching: find.text('#'),
              ),
            )
            .dx,
      ),
    );

    // 4. Switch back to Works tab
    await tester.tap(find.text('Works'));
    await tester.pumpAndSettle();
    expect(find.byType(WorksView), findsOneWidget);

    final worksHeaderRevisited = find.byKey(const Key('works_table_header'));
    // Verify MusicBrainz ID is STILL to the left of # (column order preserved across tabs)
    expect(
      tester
          .getTopLeft(
            find.descendant(
              of: worksHeaderRevisited,
              matching: find.text('MusicBrainz ID'),
            ),
          )
          .dx,
      lessThan(
        tester
            .getTopLeft(
              find.descendant(
                of: worksHeaderRevisited,
                matching: find.text('#'),
              ),
            )
            .dx,
      ),
    );
  });

  testWidgets(
    'Desktop keyboard shortcuts: Spacebar toggles playback guarded against text input',
    (tester) async {
      await tester.pumpWidget(_buildAppShellTest());
      await tester.pumpAndSettle();

      // Initial state: not playing, Play button shown
      expect(find.byIcon(LucideIcons.play), findsOneWidget);
      expect(find.byIcon(LucideIcons.pause), findsNothing);

      // Press Space when not in text input -> Toggles to playing
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();

      expect(find.byIcon(LucideIcons.pause), findsOneWidget);
      expect(find.byIcon(LucideIcons.play), findsNothing);

      // Press Space again -> Toggles to paused
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();

      expect(find.byIcon(LucideIcons.play), findsOneWidget);
      expect(find.byIcon(LucideIcons.pause), findsNothing);

      // Focus the search bar EditableText
      final searchInput = find.byType(EditableText).first;
      await tester.tap(searchInput);
      await tester.pumpAndSettle();

      // Ensure search input is focused
      expect(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<EditableText>(),
        isNotNull,
      );

      // Press Space while typing in search bar -> Should NOT trigger playback
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();

      expect(find.byIcon(LucideIcons.play), findsOneWidget);
      expect(find.byIcon(LucideIcons.pause), findsNothing);
    },
  );

  testWidgets(
    'Desktop keyboard shortcuts: Meta+F/Ctrl+F focuses search input and Meta+I/Ctrl+I toggles inspector drawer',
    (tester) async {
      await tester.pumpWidget(_buildAppShellTest());
      await tester.pumpAndSettle();

      // Inspector drawer initially closed
      expect(find.byType(AudioInspectorDrawer), findsNothing);

      // Meta+I toggles inspector drawer open
      await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
      await tester.pumpAndSettle();

      expect(find.byType(AudioInspectorDrawer), findsOneWidget);

      // Meta+I toggles inspector drawer closed
      await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
      await tester.pumpAndSettle();

      expect(find.byType(AudioInspectorDrawer), findsNothing);

      // Ctrl+I toggles inspector drawer open
      await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
      await tester.pumpAndSettle();

      expect(find.byType(AudioInspectorDrawer), findsOneWidget);

      // Meta+F focuses search bar
      await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
      await tester.pumpAndSettle();

      final searchInput = find.byType(EditableText).first;
      expect(
        tester.widget<EditableText>(searchInput).focusNode.hasFocus,
        isTrue,
      );

      // Meta+B toggles sidebar collapse
      final shellState = tester.state<AppShellState>(find.byType(AppShell));
      expect(shellState.isSidebarCollapsed, isFalse);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
      await tester.pumpAndSettle();
      expect(shellState.isSidebarCollapsed, isTrue);

      // Ctrl+B toggles sidebar expand
      await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
      await tester.pumpAndSettle();
      expect(shellState.isSidebarCollapsed, isFalse);
    },
  );

  testWidgets(
    'Inspector right sidebar: smooth expand/collapse animation, OverflowBox fixed width, pointer safety, and state preservation',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(_buildAppShellTest());
      await tester.pumpAndSettle();

      final animContainerFinder = find.byKey(
        const ValueKey('inspector_animated_container'),
      );
      final overflowBoxFinder = find.byKey(
        const ValueKey('inspector_overflow_box'),
      );
      final ignorePointerFinder = find.byKey(
        const ValueKey('inspector_ignore_pointer'),
      );
      final visibilityFinder = find.byKey(
        const ValueKey('inspector_visibility'),
      );

      // Initially closed:
      // 1. Container width is 0.0 with HIG motion curve and normal duration
      expect(
        tester.widget<AnimatedContainer>(animContainerFinder).curve,
        Curves.easeInOutCubic,
      );
      expect(
        tester.widget<AnimatedContainer>(animContainerFinder).duration,
        LyraAnimation.normal,
      );
      expect(tester.getSize(animContainerFinder).width, 0.0);

      // 2. Pointer safety: IgnorePointer ignores events when closed
      expect(
        tester.widget<IgnorePointer>(ignorePointerFinder).ignoring,
        isTrue,
      );

      // 3. Lazy mounting: drawer is not mounted initially until first opened
      expect(find.byType(AudioInspectorDrawer), findsNothing);
      expect(
        find.byType(AudioInspectorDrawer, skipOffstage: false),
        findsNothing,
      );
      expect(tester.widget<Visibility>(visibilityFinder).maintainState, isTrue);

      // Trigger expand via Meta+I
      await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
      await tester.pump(); // Start animation frame

      // Mid-flight animation at t=100ms: width is animating
      await tester.pump(const Duration(milliseconds: 100));
      final midWidth = tester.getSize(animContainerFinder).width;
      expect(midWidth, greaterThan(0.0));
      expect(midWidth, lessThan(420.0));

      // OverflowBox ensures AudioInspectorDrawer retains target fixed width without squashing
      final overflowBox = tester.widget<OverflowBox>(overflowBoxFinder);
      expect(overflowBox.alignment, Alignment.topRight);
      expect(overflowBox.minWidth, 420.0);
      expect(overflowBox.maxWidth, 420.0);
      expect(tester.getSize(find.byType(AudioInspectorDrawer)).width, 420.0);

      // Settle expand animation
      await tester.pumpAndSettle();
      expect(tester.getSize(animContainerFinder).width, 420.0);
      expect(
        tester.widget<IgnorePointer>(ignorePointerFinder).ignoring,
        isFalse,
      );
      expect(find.byType(AudioInspectorDrawer), findsOneWidget);

      // Trigger collapse via Meta+I
      await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
      await tester.pump(); // Start closing animation

      // While closing, pointer events are immediately ignored for safety
      expect(
        tester.widget<IgnorePointer>(ignorePointerFinder).ignoring,
        isTrue,
      );

      // Mid-flight closing animation at t=100ms: still rendering while sliding out
      await tester.pump(const Duration(milliseconds: 100));
      final closingWidth = tester.getSize(animContainerFinder).width;
      expect(closingWidth, greaterThan(0.0));
      expect(closingWidth, lessThan(420.0));
      expect(find.byType(AudioInspectorDrawer), findsOneWidget);

      // Settle closing animation
      await tester.pumpAndSettle();
      expect(tester.getSize(animContainerFinder).width, 0.0);
      expect(find.byType(AudioInspectorDrawer), findsNothing);
      // State is maintained offstage
      expect(
        find.byType(AudioInspectorDrawer, skipOffstage: false),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Inspector right sidebar: resizing sets duration to zero for instantaneous feedback',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(_buildAppShellTest());
      await tester.pumpAndSettle();

      // Open inspector
      await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
      await tester.pumpAndSettle();

      final animContainerFinder = find.byKey(
        const ValueKey('inspector_animated_container'),
      );
      final resizeHandle = find.byKey(const Key('inspector_resize_handle'));
      expect(resizeHandle, findsOneWidget);

      // Initial duration is LyraAnimation.normal
      expect(
        tester.widget<AnimatedContainer>(animContainerFinder).duration,
        LyraAnimation.normal,
      );

      // Start drag gesture
      final gesture = await tester.startGesture(tester.getCenter(resizeHandle));
      await tester.pump();

      // Dragging is active: duration is Duration.zero
      await gesture.moveBy(const Offset(-50.0, 0.0));
      await tester.pump();
      expect(
        tester.widget<AnimatedContainer>(animContainerFinder).duration,
        Duration.zero,
      );

      // End drag gesture
      await gesture.up();
      await tester.pumpAndSettle();

      // Duration restores to LyraAnimation.normal after resize end
      expect(
        tester.widget<AnimatedContainer>(animContainerFinder).duration,
        LyraAnimation.normal,
      );
    },
  );

  testWidgets(
    'Desktop keyboard shortcuts: Meta+I/Ctrl+I in expanded NowPlayingView toggles Details tab',
    (tester) async {
      await tester.pumpWidget(_buildAppShellTest());
      await tester.pumpAndSettle();

      // Expand NowPlayingView
      await tester.tap(find.byTooltip('Expand Now Playing'));
      await tester.pumpAndSettle();

      expect(find.byType(NowPlayingView), findsOneWidget);
      // Initially Tab 0 (Up Next)
      expect(find.byType(AudioInspectorContent), findsNothing);

      // Meta+I toggles to Details (Tab 2)
      await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
      await tester.pumpAndSettle();

      expect(find.byType(AudioInspectorContent), findsOneWidget);

      // Ctrl+I toggles back to Up Next (Tab 0)
      await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
      await tester.pumpAndSettle();

      expect(find.byType(AudioInspectorContent), findsNothing);
    },
  );

  testWidgets(
    'HeaderBar Import Audio routes to top-level ImportWorkspace tab',
    (tester) async {
      await tester.pumpWidget(_buildAppShellTest());
      await tester.pumpAndSettle();

      // Tap Import Audio in HeaderBar
      await tester.tap(find.text('Import Audio'));
      await tester.pumpAndSettle();

      // Top-level ImportWorkspace is displayed
      expect(find.byType(ImportWorkspace), findsOneWidget);
    },
  );

  testWidgets(
    'Native dialog routing: Add to Playlist opens as modal dialog route and allows creating new playlist',
    (tester) async {
      await tester.pumpWidget(_buildAppShellTest());
      await tester.pumpAndSettle();

      // Start playing a track so player bar has currentTrack
      await tester.tap(find.text('Hotel California (Live on MTV 1994)').first);
      await tester.pumpAndSettle();

      // Tap Add to Playlist in Player Bar
      final addToPlaylistFinder = find.byTooltip('Add to Playlist');
      expect(addToPlaylistFinder, findsOneWidget);
      await tester.tap(addToPlaylistFinder);
      await tester.pumpAndSettle();

      // Modal dialog route is open
      expect(find.text('Add to Playlist'), findsOneWidget);

      // Tap New Playlist in dialog
      await tester.tap(find.text('New Playlist'));
      await tester.pumpAndSettle();

      expect(find.text('Create & Add'), findsOneWidget);
      expect(find.text('Enter a name for the new playlist'), findsOneWidget);

      // Tap Back in dialog
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();

      expect(find.text('Add to Playlist'), findsOneWidget);

      // Press Escape to dismiss dialog route
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.text('Add to Playlist'), findsNothing);
    },
  );

  testWidgets(
    'submitting search with enter collapses expanded NowPlayingView and displays search results',
    (tester) async {
      await tester.pumpWidget(_buildAppShellTest());
      await tester.pumpAndSettle();

      // Expand NowPlayingView by tapping expand button on PlayerBar
      expect(find.byTooltip('Expand Now Playing'), findsOneWidget);
      await tester.tap(find.byTooltip('Expand Now Playing'));
      await tester.pumpAndSettle();

      // Verify NowPlayingView is visible / expanded
      expect(find.byType(NowPlayingView), findsOneWidget);
      final expandedSlide = tester.widget<AnimatedSlide>(
        find.byKey(const ValueKey('now_playing_animated_slide')),
      );
      expect(expandedSlide.offset, equals(Offset.zero));

      final nowPlayingNotifier =
          tester
                  .widget<ValueListenableBuilder<bool>>(
                    find.byKey(const ValueKey('now_playing_expanded_builder')),
                  )
                  .valueListenable
              as ValueNotifier<bool>;
      expect(nowPlayingNotifier.value, isTrue);

      // Enter search text into find.byType(LyraInput)
      final searchInput = find.byType(LyraInput);
      expect(searchInput, findsOneWidget);
      await tester.enterText(searchInput, 'So What');
      await tester.pumpAndSettle();

      // Trigger submit action (Enter / done action)
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      // Verify NowPlayingView is collapsed
      expect(nowPlayingNotifier.value, isFalse);
      final collapsedSlide = tester.widget<AnimatedSlide>(
        find.byKey(const ValueKey('now_playing_animated_slide')),
      );
      expect(collapsedSlide.offset, equals(const Offset(0.0, 1.0)));
      expect(find.byTooltip('Expand Now Playing'), findsOneWidget);

      // Verify search results are displayed
      expect(find.text('So What'), findsWidgets);
      expect(
        find.descendant(
          of: find.byType(TracksView),
          matching: find.text('Hotel California (Live on MTV 1994)'),
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'submitting search with enter from non-library tab switches to tracks tab and collapses NowPlayingView',
    (tester) async {
      await tester.pumpWidget(_buildAppShellTest());
      await tester.pumpAndSettle();

      // Navigate to Settings tab
      await tester.ensureVisible(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsView), findsOneWidget);

      // Expand NowPlayingView
      await tester.tap(find.byTooltip('Expand Now Playing'));
      await tester.pumpAndSettle();

      final nowPlayingNotifier =
          tester
                  .widget<ValueListenableBuilder<bool>>(
                    find.byKey(const ValueKey('now_playing_expanded_builder')),
                  )
                  .valueListenable
              as ValueNotifier<bool>;
      expect(nowPlayingNotifier.value, isTrue);

      // Enter search text and submit
      final searchInput = find.byType(LyraInput);
      await tester.enterText(searchInput, 'Eagles');
      await tester.pumpAndSettle();

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      // NowPlayingView is collapsed
      expect(nowPlayingNotifier.value, isFalse);

      // Current tab was switched to Tracks and displays results
      expect(find.byType(TracksView), findsOneWidget);
      expect(find.byType(SettingsView), findsNothing);
      expect(find.text('Hotel California (Live on MTV 1994)'), findsWidgets);
      expect(find.text('So What'), findsNothing);
    },
  );

  testWidgets('clicking any sidebar button collapses expanded NowPlayingView', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(_buildAppShellTest());
    await tester.pumpAndSettle();

    final shellState = tester.state<AppShellState>(find.byType(AppShell));
    final nowPlayingNotifier =
        tester
                .widget<ValueListenableBuilder<bool>>(
                  find.byKey(const ValueKey('now_playing_expanded_builder')),
                )
                .valueListenable
            as ValueNotifier<bool>;

    // 1. Expand NowPlayingView -> click Albums sidebar button -> collapses
    await tester.tap(find.byTooltip('Expand Now Playing'));
    await tester.pumpAndSettle();
    expect(shellState.isNowPlayingExpanded, isTrue);
    expect(nowPlayingNotifier.value, isTrue);

    await tester.tap(find.text('Albums'));
    await tester.pumpAndSettle();
    expect(shellState.isNowPlayingExpanded, isFalse);
    expect(nowPlayingNotifier.value, isFalse);
    expect(find.byType(AlbumsView), findsOneWidget);

    // 2. Expand NowPlayingView -> click Tracks sidebar button -> collapses
    await tester.tap(find.byTooltip('Expand Now Playing'));
    await tester.pumpAndSettle();
    expect(shellState.isNowPlayingExpanded, isTrue);
    expect(nowPlayingNotifier.value, isTrue);

    await tester.tap(find.text('Tracks'));
    await tester.pumpAndSettle();
    expect(shellState.isNowPlayingExpanded, isFalse);
    expect(nowPlayingNotifier.value, isFalse);
    expect(find.byType(TracksView), findsOneWidget);

    // 3. Expand NowPlayingView -> click Playlists header button -> collapses
    await tester.tap(find.byTooltip('Expand Now Playing'));
    await tester.pumpAndSettle();
    expect(shellState.isNowPlayingExpanded, isTrue);
    expect(nowPlayingNotifier.value, isTrue);

    await tester.tap(find.text('Playlists'));
    await tester.pumpAndSettle();
    expect(shellState.isNowPlayingExpanded, isFalse);
    expect(nowPlayingNotifier.value, isFalse);
    expect(find.byType(PlaylistsView), findsOneWidget);

    // 4. Expand NowPlayingView -> click a specific playlist item in sidebar -> collapses
    await tester.tap(find.byTooltip('Expand Now Playing'));
    await tester.pumpAndSettle();
    expect(shellState.isNowPlayingExpanded, isTrue);
    expect(nowPlayingNotifier.value, isTrue);

    // Find playlist in sidebar (Audiophile Reference Master)
    final sidebarPlaylist = find.descendant(
      of: find.byType(LyraSidebar),
      matching: find.text('Audiophile Reference Master'),
    );
    expect(sidebarPlaylist, findsOneWidget);
    await tester.tap(sidebarPlaylist);
    await tester.pumpAndSettle();
    expect(shellState.isNowPlayingExpanded, isFalse);
    expect(nowPlayingNotifier.value, isFalse);
    expect(find.byType(PlaylistDetailView), findsOneWidget);

    // 5. Expand NowPlayingView -> click Settings sidebar button -> collapses
    await tester.tap(find.byTooltip('Expand Now Playing'));
    await tester.pumpAndSettle();
    expect(shellState.isNowPlayingExpanded, isTrue);
    expect(nowPlayingNotifier.value, isTrue);

    await tester.ensureVisible(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(shellState.isNowPlayingExpanded, isFalse);
    expect(nowPlayingNotifier.value, isFalse);
    expect(find.byType(SettingsView), findsOneWidget);

    // 6. Expand NowPlayingView -> click Works sidebar button -> collapses
    await tester.tap(find.byTooltip('Expand Now Playing'));
    await tester.pumpAndSettle();
    expect(shellState.isNowPlayingExpanded, isTrue);
    expect(nowPlayingNotifier.value, isTrue);

    await tester.tap(find.text('Works'));
    await tester.pumpAndSettle();
    expect(shellState.isNowPlayingExpanded, isFalse);
    expect(nowPlayingNotifier.value, isFalse);
    expect(find.byType(WorksView), findsOneWidget);

    // 7. Expand NowPlayingView -> click Tags sidebar button -> collapses
    await tester.tap(find.byTooltip('Expand Now Playing'));
    await tester.pumpAndSettle();
    expect(shellState.isNowPlayingExpanded, isTrue);
    expect(nowPlayingNotifier.value, isTrue);

    await tester.tap(find.text('Tags'));
    await tester.pumpAndSettle();
    expect(shellState.isNowPlayingExpanded, isFalse);
    expect(nowPlayingNotifier.value, isFalse);
    expect(find.byType(TagsView), findsOneWidget);
  });

  group('AppShell Preferences & State Persistence Tests', () {
    testWidgets(
      'AppShell restores sidebar collapsed state, volume, and custom column orders from PreferencesService',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final prefs = InMemoryPreferencesService(
          isSidebarCollapsed: true,
          volume: 0.42,
          trackColumnOrder: [
            'duration',
            'title',
            'album',
            'resolution',
            'index',
          ],
          trackVisibleColumns: {'duration', 'title', 'album'},
          workColumnOrder: ['date', 'title', 'composer'],
          workVisibleColumns: {'date', 'title'},
          playlistColumnOrder: ['duration', 'title'],
          playlistVisibleColumns: {'duration', 'title'},
        );

        await tester.pumpWidget(_buildAppShellTest(preferencesService: prefs));
        await tester.pumpAndSettle();

        final shellState = tester.state<AppShellState>(find.byType(AppShell));

        // 1. Sidebar is collapsed initially
        expect(shellState.isSidebarCollapsed, isTrue);

        // 2. Volume is initialized to saved value
        expect(shellState.volumeNotifier.value, 0.42);

        // 3. Track columns restored
        expect(shellState.trackColumnOrder.first, TrackColumn.duration);
        expect(shellState.trackVisibleColumns.map((c) => c.name).toSet(), {
          'duration',
          'title',
          'album',
        });

        // 4. Work columns restored
        expect(shellState.workColumnOrder.first, WorkColumn.date);
        expect(shellState.workVisibleColumns.map((c) => c.name).toSet(), {
          'date',
          'title',
        });

        // 5. Playlist columns restored
        expect(shellState.playlistColumnOrder.first, TrackColumn.duration);
        expect(shellState.playlistVisibleColumns.map((c) => c.name).toSet(), {
          'duration',
          'title',
        });
      },
    );

    testWidgets(
      'Toggling sidebar or modifying volume/columns updates PreferencesService',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final prefs = InMemoryPreferencesService(
          isSidebarCollapsed: false,
          volume: 0.85,
        );

        await tester.pumpWidget(_buildAppShellTest(preferencesService: prefs));
        await tester.pumpAndSettle();

        final shellState = tester.state<AppShellState>(find.byType(AppShell));

        // 1. Toggle sidebar via header button
        expect(prefs.isSidebarCollapsed, isFalse);
        final toggleSidebarFinder = find.byTooltip('Toggle Sidebar  Ctrl+B');
        expect(toggleSidebarFinder, findsOneWidget);
        await tester.tap(toggleSidebarFinder);
        await tester.pumpAndSettle();

        expect(shellState.isSidebarCollapsed, isTrue);
        expect(prefs.isSidebarCollapsed, isTrue);

        // Toggle back
        await tester.tap(toggleSidebarFinder);
        await tester.pumpAndSettle();

        expect(shellState.isSidebarCollapsed, isFalse);
        expect(prefs.isSidebarCollapsed, isFalse);

        // 2. Modify volume updates PreferencesService (debounced)
        shellState.volumeNotifier.value = 0.35;
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(prefs.volume, 0.35);

        // 3. Modifying track columns updates PreferencesService
        final tracksView = tester.widget<TracksView>(find.byType(TracksView));
        tracksView.onColumnOrderChanged?.call([
          TrackColumn.album,
          TrackColumn.title,
        ]);
        await tester.pumpAndSettle();
        expect(prefs.getTrackColumnOrder(), ['album', 'title']);

        tracksView.onVisibleColumnsChanged?.call({
          TrackColumn.title,
          TrackColumn.album,
        });
        await tester.pumpAndSettle();
        expect(prefs.getTrackVisibleColumns(), {'title', 'album'});

        // 4. Switch to Works tab and modify work columns
        await tester.tap(find.text('Works'));
        await tester.pumpAndSettle();

        final worksView = tester.widget<WorksView>(find.byType(WorksView));
        worksView.onColumnOrderChanged?.call([
          WorkColumn.composer,
          WorkColumn.title,
        ]);
        await tester.pumpAndSettle();
        expect(prefs.getWorkColumnOrder(), ['composer', 'title']);

        worksView.onVisibleColumnsChanged?.call({
          WorkColumn.title,
          WorkColumn.composer,
        });
        await tester.pumpAndSettle();
        expect(prefs.getWorkVisibleColumns(), {'title', 'composer'});

        // 5. Switch to Playlists tab, open playlist detail, and modify playlist columns
        await tester.tap(find.text('Playlists'));
        await tester.pumpAndSettle();

        // Tap the first playlist card
        await tester.tap(find.text('Audiophile Reference Master').first);
        await tester.pumpAndSettle();

        final playlistDetail = tester.widget<PlaylistDetailView>(
          find.byType(PlaylistDetailView),
        );
        playlistDetail.onColumnOrderChanged?.call([
          TrackColumn.duration,
          TrackColumn.title,
        ]);
        await tester.pumpAndSettle();
        expect(prefs.getPlaylistColumnOrder(), ['duration', 'title']);

        playlistDetail.onVisibleColumnsChanged?.call({
          TrackColumn.duration,
          TrackColumn.title,
        });
        await tester.pumpAndSettle();
        expect(prefs.getPlaylistVisibleColumns(), {'duration', 'title'});
      },
    );

    testWidgets(
      'External updates to PreferencesService (inspectorWidth and volume) update AppShell notifiers',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final prefs = InMemoryPreferencesService(
          inspectorWidth: 420.0,
          volume: 0.85,
        );

        await tester.pumpWidget(_buildAppShellTest(preferencesService: prefs));
        await tester.pumpAndSettle();

        final shellState = tester.state<AppShellState>(find.byType(AppShell));
        expect(shellState.inspectorWidthNotifier.value, 420.0);
        expect(shellState.volumeNotifier.value, 0.85);

        // Update inspector width externally in PreferencesService
        await prefs.setInspectorWidth(550.0);
        await tester.pumpAndSettle();
        expect(shellState.inspectorWidthNotifier.value, 550.0);

        // Update volume externally in PreferencesService
        await prefs.setVolume(0.30);
        await tester.pumpAndSettle();
        expect(shellState.volumeNotifier.value, closeTo(0.30, 0.001));
      },
    );

    testWidgets(
      'TracksView context menu Go to Album and Go to Artist open independent detail pages',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(_buildAppShellTest());
        await tester.pumpAndSettle();

        // Right-click on first track in TracksView
        final trackFinder = find
            .text('Hotel California (Live on MTV 1994)')
            .first;
        await tester.tap(
          trackFinder,
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();

        expect(find.text('Go to Album'), findsOneWidget);
        await tester.tap(find.text('Go to Album'));
        await tester.pumpAndSettle();

        expect(find.byType(AlbumDetailView), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(AlbumDetailView),
            matching: find.text('Hell Freezes Over'),
          ),
          findsWidgets,
        );

        // Return to Tracks tab, right-click and choose Go to Artist
        await tester.tap(find.text('Tracks'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.text('Hotel California (Live on MTV 1994)').first,
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();

        expect(find.text('Go to Artist'), findsOneWidget);
        await tester.tap(find.text('Go to Artist'));
        await tester.pumpAndSettle();

        expect(find.byType(ArtistDetailView), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(ArtistDetailView),
            matching: find.text('Eagles'),
          ),
          findsWidgets,
        );
      },
    );

    testWidgets(
      'navigating to Album/Artist from UpNextTab collapses NowPlayingView, clears sidebar selection, and opens AlbumDetailView',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(_buildAppShellTest());
        await tester.pumpAndSettle();

        // 1. Play first track so queue is active and player bar is visible
        await tester.tap(
          find.text('Hotel California (Live on MTV 1994)').first,
        );
        await tester.pumpAndSettle();

        // 2. Select 'Audiophile' tag in sidebar to establish non-null _selectedTagId
        await tester.tap(find.text('Audiophile'));
        await tester.pumpAndSettle();
        expect(find.text('Tag: Audiophile'), findsOneWidget);

        // 3. Expand NowPlayingView
        expect(find.byTooltip('Expand Now Playing'), findsOneWidget);
        await tester.tap(find.byTooltip('Expand Now Playing'));
        await tester.pumpAndSettle();

        final nowPlayingNotifier =
            tester
                    .widget<ValueListenableBuilder<bool>>(
                      find.byKey(
                        const ValueKey('now_playing_expanded_builder'),
                      ),
                    )
                    .valueListenable
                as ValueNotifier<bool>;
        expect(nowPlayingNotifier.value, isTrue);

        // 4. In UpNextTab, right click on 'So What' row
        final soWhatFinder = find.descendant(
          of: find.byKey(const ValueKey('up_next_tab')),
          matching: find.text('So What'),
        );
        expect(soWhatFinder, findsOneWidget);
        await tester.tap(
          soWhatFinder,
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();

        expect(find.text('Go to Album'), findsOneWidget);

        // 5. Tap 'Go to Album'
        await tester.tap(find.text('Go to Album'));
        await tester.pumpAndSettle();

        // NowPlayingView must be collapsed
        expect(nowPlayingNotifier.value, isFalse);
        final collapsedSlide = tester.widget<AnimatedSlide>(
          find.byKey(const ValueKey('now_playing_animated_slide')),
        );
        expect(collapsedSlide.offset, isNot(equals(Offset.zero)));

        // Sidebar selection for Tag must be cleared
        expect(find.text('Tag: Audiophile'), findsNothing);

        // AlbumDetailView is visible for 'Kind of Blue' with 'So What'
        expect(find.byType(AlbumDetailView), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(AlbumDetailView),
            matching: find.text('Kind of Blue'),
          ),
          findsWidgets,
        );
        expect(
          find.descendant(
            of: find.byType(AlbumDetailView),
            matching: find.text('So What'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(AlbumDetailView),
            matching: find.text('Hotel California (Live on MTV 1994)'),
          ),
          findsNothing,
        );
      },
    );

    testWidgets(
      'cross-widget context menu transfer closes TracksView context menu when UpNextTab row is right-clicked',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(_buildAppShellTest());
        await tester.pumpAndSettle();

        // 1. Play first track to populate player queue
        await tester.tap(
          find.text('Hotel California (Live on MTV 1994)').first,
        );
        await tester.pumpAndSettle();

        // 2. Right-click on first track in TracksView
        final trackFinder = find
            .text('Hotel California (Live on MTV 1994)')
            .first;
        await tester.tap(
          trackFinder,
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();

        expect(find.text('Add to Playlist...'), findsOneWidget);

        // 3. Expand NowPlayingView
        await tester.tap(find.byTooltip('Expand Now Playing'));
        await tester.pumpAndSettle();

        // 4. In UpNextTab, right-click on 'So What'
        final soWhatFinder = find.descendant(
          of: find.byKey(const ValueKey('up_next_tab')),
          matching: find.text('So What'),
        );
        await tester.tap(
          soWhatFinder,
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();

        // Exactly one context menu should be active and open
        expect(find.text('Remove from Queue'), findsOneWidget);
        // The active controller belongs to the UpNextTab context menu
        expect(LyraContextMenuCoordinator.activeController, isNotNull);
      },
    );

    testWidgets(
      'AppShell: AudioInspectorDrawer edits track, updating table and player bar in real time',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(_buildAppShellTest());
        await tester.pumpAndSettle();

        // Start playback of first track (trk-001: Hotel California)
        await tester.tap(
          find.text('Hotel California (Live on MTV 1994)').first,
        );
        await tester.pumpAndSettle();

        // Open inspector with Meta+I
        await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
        await tester.pumpAndSettle();

        expect(find.byType(AudioInspectorDrawer), findsOneWidget);

        // Click Edit button in AudioInspectorDrawer
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        // Edit Title
        await tester.enterText(
          find.byKey(const Key('inspector_edit_title_input')).first,
          'Hotel California (Renamed in Test)',
        );
        await tester.pumpAndSettle();

        // Click Save
        await tester.tap(find.widgetWithText(LyraButton, 'Save'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // Confirm & Save in diff dialog
        final confirmBtn = find.widgetWithText(LyraButton, 'Confirm & Save');
        if (confirmBtn.evaluate().isNotEmpty) {
          await tester.tap(confirmBtn.first);
          await tester.pumpAndSettle();
        }

        // Verify updated title appears in TracksView table, PlayerBar, and AudioInspectorDrawer
        expect(find.text('Hotel California (Renamed in Test)'), findsWidgets);
      },
    );

    testWidgets(
      'AppShell: clicking Track A -> enter Inspector Edit -> click Track B switches tracks cleanly without freezing',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: MockLyraBridge());
        await tester.pumpWidget(_buildAppShellTest(service: service));
        await tester.pumpAndSettle();

        // Start playback of first track (trk-001: Hotel California)
        await tester.tap(
          find.text('Hotel California (Live on MTV 1994)').first,
        );
        await tester.pumpAndSettle();

        // Open inspector with Meta+I
        await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
        await tester.pumpAndSettle();

        expect(find.byType(AudioInspectorDrawer), findsOneWidget);

        // Click Edit button in AudioInspectorDrawer
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        expect(find.text('Edit Metadata'), findsOneWidget);

        // Now click second track ('So What') in TracksView table
        final soWhatTrack = find.descendant(
          of: find.byType(TracksView),
          matching: find.text('So What'),
        );
        expect(soWhatTrack, findsOneWidget);
        await tester.tap(soWhatTrack);
        await tester.pumpAndSettle();

        // Inspector should update to 'So What' and not hang
        expect(
          find.descendant(
            of: find.byType(AudioInspectorDrawer),
            matching: find.text('So What'),
          ),
          findsWidgets,
        );
        expect(find.text('Edit Metadata'), findsNothing);
      },
    );

    testWidgets(
      'AppShell navigates between CAS Storage sub-tabs from left sidebar',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 950);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(_buildAppShellTest());
        await tester.pumpAndSettle();

        // 1. Expand CAS Storage section via chevron
        await tester.tap(find.byKey(const Key('cas_header_chevron')));
        await tester.pumpAndSettle();

        // 2. Navigate to CAS Storage via sidebar sub-item 'Storage Overview'
        await tester.tap(find.text('Storage Overview'));
        await tester.pumpAndSettle();

        expect(find.byType(CasView), findsOneWidget);
        expect(find.text('Integrity Hash'), findsOneWidget);

        // 2. Click 'Database Explorer' sub-item in sidebar
        await tester.tap(find.text('Database Explorer'));
        await tester.pumpAndSettle();

        expect(find.byType(DatabaseExplorerTab), findsOneWidget);
        expect(find.text('Database Health Status'), findsOneWidget);
        expect(find.text('Integrity Hash'), findsNothing);

        // 3. Click 'Engine Settings' sub-item in sidebar
        await tester.tap(find.text('Engine Settings'));
        await tester.pumpAndSettle();

        expect(find.text('Audio Hardware'), findsOneWidget);

        // 4. Click back to 'Storage Overview'
        await tester.tap(find.text('Storage Overview'));
        await tester.pumpAndSettle();

        expect(find.text('Integrity Hash'), findsOneWidget);
      },
    );

    testWidgets(
      'AppShell retains DatabaseExplorerController state across tab navigations',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 950);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(_buildAppShellTest());
        await tester.pumpAndSettle();

        // 1. Expand CAS Storage section and go to Database Explorer
        await tester.tap(find.byKey(const Key('cas_header_chevron')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Database Explorer'));
        await tester.pumpAndSettle();

        expect(find.byType(DatabaseExplorerTab), findsOneWidget);

        // 2. Switch table in Database Explorer to 'Track'
        final casView = tester.widget<CasView>(find.byType(CasView));
        expect(casView.dbController, isNotNull);
        final dbController = casView.dbController!;
        dbController.selectTable('Track');
        await tester.pumpAndSettle();
        expect(dbController.selectedTable, equals('Track'));

        // 3. Navigate away to Tracks tab
        await tester.tap(find.text('Tracks').first);
        await tester.pumpAndSettle();
        expect(find.byType(TracksView), findsOneWidget);

        // 4. Navigate back to Database Explorer
        await tester.tap(find.text('Database Explorer'));
        await tester.pumpAndSettle();

        // 5. DatabaseExplorerController is retained and table remains 'Track'
        final casViewReturned = tester.widget<CasView>(find.byType(CasView));
        expect(casViewReturned.dbController, same(dbController));
        expect(dbController.selectedTable, equals('Track'));
      },
    );

    testWidgets(
      'Defect 5: AppShell maintains CasController and BackendSettingsController symmetry with DatabaseExplorerController',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 950);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(_buildAppShellTest());
        await tester.pumpAndSettle();

        // 1. Expand CAS Storage section and go to CAS Storage Overview
        await tester.tap(find.byKey(const Key('cas_header_chevron')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Storage Overview'));
        await tester.pumpAndSettle();

        expect(find.byType(CasView), findsOneWidget);
        final casView = tester.widget<CasView>(find.byType(CasView));
        expect(
          casView.controller,
          isNotNull,
          reason: 'CasController must be owned symmetrically by AppShell',
        );
        expect(
          casView.backendSettingsController,
          isNotNull,
          reason:
              'BackendSettingsController must be owned symmetrically by AppShell',
        );
        expect(casView.dbController, isNotNull);

        final casController = casView.controller!;
        final backendSettingsController = casView.backendSettingsController!;

        // 2. Navigate away to Tracks
        await tester.tap(find.text('Tracks').first);
        await tester.pumpAndSettle();
        expect(find.byType(TracksView), findsOneWidget);

        // 3. Navigate back to CAS Storage Overview
        await tester.tap(find.text('Storage Overview'));
        await tester.pumpAndSettle();

        // 4. Verify controllers are retained symmetrically
        final casViewReturned = tester.widget<CasView>(find.byType(CasView));
        expect(casViewReturned.controller, same(casController));
        expect(
          casViewReturned.backendSettingsController,
          same(backendSettingsController),
        );
      },
    );

    testWidgets(
      'AppShell clears _selectedTagId when switching tabs, opens TagDetailView from TagsView, and can jump to Tracks filter',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(_buildAppShellTest());
        await tester.pumpAndSettle();

        // 1. Tap Audiophile tag in sidebar -> instant quick-filter in TracksView
        await tester.tap(find.text('Audiophile'));
        await tester.pumpAndSettle();
        expect(find.byType(TracksView), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(TracksView),
            matching: find.text('Tag: Audiophile'),
          ),
          findsOneWidget,
        );
        expect(find.text('0 tracks'), findsNothing);
        expect(
          find.descendant(
            of: find.byType(TracksView),
            matching: find.text('So What'),
          ),
          findsOneWidget,
        );

        // 2. Switch away to Tags tab via onTabSelected
        final sidebar = tester.widget<LyraSidebar>(find.byType(LyraSidebar));
        sidebar.onTabSelected(AppTab.tags);
        await tester.pumpAndSettle();
        expect(find.byType(TagsView), findsOneWidget);

        // 3. Tap Audiophile tag in TagsView -> opens independent TagDetailView
        await tester.tap(
          find.descendant(
            of: find.byType(TagsView),
            matching: find.text('Audiophile'),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(TagDetailView), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(TagDetailView),
            matching: find.text('TAG'),
          ),
          findsOneWidget,
        );

        // 4. Clicking 'Filter in Tracks' jumps to TracksView filtered by this tag
        await tester.tap(
          find.byKey(const Key('tag_filter_in_tracks_button')).first,
        );
        await tester.pumpAndSettle();
        expect(find.byType(TracksView), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(TracksView),
            matching: find.text('Tag: Audiophile'),
          ),
          findsOneWidget,
        );
        expect(find.text('0 tracks'), findsNothing);
        expect(
          find.descendant(
            of: find.byType(TracksView),
            matching: find.text('So What'),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'AppShell empty or whitespace tag names open TagDetailView with zero matching tracks',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = _MutableCatalogMusicService()
          ..extraTags.add(
            const Tag(id: 'tag-empty', name: '', category: 'general'),
          );
        await tester.pumpWidget(_buildAppShellTest(service: service));
        await tester.pumpAndSettle();

        // Go to Tags tab
        await tester.tap(find.text('Tags').first);
        await tester.pumpAndSettle();
        expect(find.byType(TagsView), findsOneWidget);

        // In TagsView, scroll to find the empty tag ('Untitled Tag') and tap it
        final untitledInTags = find.descendant(
          of: find.byType(TagsView),
          matching: find.text('Untitled Tag'),
        );
        await tester.scrollUntilVisible(
          untitledInTags,
          200.0,
          scrollable: find.descendant(
            of: find.byType(GridView),
            matching: find.byType(Scrollable),
          ),
        );
        // Ensure card is scrolled clear of the bottom PlayerBar before tapping.
        await tester.drag(
          find.descendant(
            of: find.byType(GridView),
            matching: find.byType(Scrollable),
          ),
          const Offset(0, -150),
        );
        await tester.pumpAndSettle();
        expect(untitledInTags, findsOneWidget);
        await tester.tap(untitledInTags);
        await tester.pumpAndSettle();

        // Opened TagDetailView with empty state
        expect(find.byType(TagDetailView), findsOneWidget);
        expect(find.text('No tracks with this tag'), findsOneWidget);

        // Clicking 'Filter in Tracks' switches to TracksView with zero matches
        await tester.tap(
          find.byKey(const Key('tag_filter_in_tracks_button')).first,
        );
        await tester.pumpAndSettle();
        expect(find.byType(TracksView), findsOneWidget);
        expect(find.text('No matching tracks found'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(TracksView),
            matching: find.text('Hotel California (Live on MTV 1994)'),
          ),
          findsNothing,
        );
      },
    );

    group('Scoped Tag Matching Rules (Task 4)', () {
      test(
        'scoped artist tag matches artist name and does NOT match track title',
        () {
          const tag = Tag(
            id: 'tag-artist-time',
            name: 'artist/Time',
            category: 'artist',
          );
          const trackPinkFloyd = Track(
            id: 'trk-pf-time',
            title: 'Time',
            artistName: 'Pink Floyd',
            albumTitle: 'The Dark Side of the Moon',
            genre: 'Rock',
          );
          // "Time" is the title, NOT the artist -> must NOT match
          expect(AppShellState.trackMatchesTag(trackPinkFloyd, tag), isFalse);

          const trackTimeArtist = Track(
            id: 'trk-time-band',
            title: 'Jungle Love',
            artistName: 'The Time',
            albumTitle: 'Ice Cream Castle',
            genre: 'Funk',
          );
          expect(AppShellState.trackMatchesTag(trackTimeArtist, tag), isTrue);
        },
      );

      test(
        'scoped genre tag matches track genre and does NOT match track title',
        () {
          const genreTag = Tag(
            id: 'tag-genre-jazz',
            name: 'genre/Jazz',
            category: 'genre',
          );
          const trackWithGenre = Track(
            id: 'trk-jazz-1',
            title: 'Blue in Green',
            artistName: 'Miles Davis',
            albumTitle: 'Kind of Blue',
            genre: 'Jazz',
          );
          expect(
            AppShellState.trackMatchesTag(trackWithGenre, genreTag),
            isTrue,
          );

          const trackWithTitleJazz = Track(
            id: 'trk-rock-jazz-song',
            title: 'Jazz Police',
            artistName: 'Leonard Cohen',
            albumTitle: 'I\'m Your Man',
            genre: 'Singer-Songwriter',
          );
          // "Jazz Police" has Jazz in title, but genre is Singer-Songwriter -> must NOT match
          expect(
            AppShellState.trackMatchesTag(trackWithTitleJazz, genreTag),
            isFalse,
          );
        },
      );

      test('scoped album tag matches album title and does NOT match artist', () {
        const albumTag = Tag(
          id: 'tag-album-abbey',
          name: 'album/Abbey Road',
          category: 'album',
        );
        const trackOnAlbum = Track(
          id: 'trk-beatles-come-together',
          title: 'Come Together',
          artistName: 'The Beatles',
          albumTitle: 'Abbey Road',
          genre: 'Rock',
        );
        expect(AppShellState.trackMatchesTag(trackOnAlbum, albumTag), isTrue);

        const trackWithArtistAbbey = Track(
          id: 'trk-abbey-lincoln',
          title: 'Afro Blue',
          artistName: 'Abbey Lincoln',
          albumTitle: 'Abbey Is Blue',
          genre: 'Jazz',
        );
        // Abbey Lincoln has Abbey in artist, but album is Abbey Is Blue (not Abbey Road) -> must NOT match
        expect(
          AppShellState.trackMatchesTag(trackWithArtistAbbey, albumTag),
          isFalse,
        );
      });

      test(
        'general un-scoped tag matches across genre as well as standard fields',
        () {
          const flatGenreTag = Tag(
            id: 'tag-flat-fusion',
            name: 'Fusion',
            category: 'general',
          );
          const trackFusionGenre = Track(
            id: 'trk-fusion-genre',
            title: 'Chameleon',
            artistName: 'Herbie Hancock',
            albumTitle: 'Head Hunters',
            genre: 'Jazz-Fusion',
          );
          expect(
            AppShellState.trackMatchesTag(trackFusionGenre, flatGenreTag),
            isTrue,
          );
        },
      );
    });

    testWidgets(
      'AppShell updates _inspectedTrack synchronously when active audio changes in inspector drawer',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: MockLyraBridge());
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');
        final versions = await service.getAudioVersions(track.pcmHash);
        final alternateVersion = versions.firstWhere(
          (v) => v.pcmHash != track.pcmHash,
        );

        await tester.pumpWidget(_buildAppShellTest(service: service));
        await tester.pumpAndSettle();

        // Activate track trk-001 (double-click plays & sets currentTrack)
        final trackFinder = find.text(track.title!).first;
        await tester.tap(trackFinder);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(trackFinder);
        await tester.pumpAndSettle();

        // Open inspector (Meta+I)
        await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
        await tester.pumpAndSettle();

        // Find the alternate version card and tap it
        await tester.tap(
          find.textContaining(alternateVersion.shortPcmHash).first,
        );
        await tester.pumpAndSettle();

        // Tap 'Set as Active Audio'
        final setActiveBtn = find.widgetWithText(
          LyraButton,
          'Set as Active Audio',
        );
        expect(setActiveBtn, findsOneWidget);
        await tester.tap(setActiveBtn);
        await tester.pumpAndSettle();

        // Verify the inspector drawer's track now has the alternate pcmHash
        final drawerFinder = find.byType(AudioInspectorDrawer);
        expect(drawerFinder, findsOneWidget);
        final drawerWidget = tester.widget<AudioInspectorDrawer>(drawerFinder);
        expect(drawerWidget.track?.pcmHash, equals(alternateVersion.pcmHash));
      },
    );

    testWidgets(
      'AppShell AnimatedContainer draws left border on outer container when visible and drawer showLeftBorder is false',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(_buildAppShellTest());
        await tester.pumpAndSettle();

        final animContainerFinder = find.byKey(
          const ValueKey('inspector_animated_container'),
        );
        expect(animContainerFinder, findsOneWidget);

        // Initially closed -> decoration is null
        final closedContainer = tester.widget<AnimatedContainer>(
          animContainerFinder,
        );
        expect(closedContainer.decoration, isNull);

        // Open inspector (Meta+I)
        await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
        await tester.pumpAndSettle();

        // When visible -> AnimatedContainer decoration has left border
        final openContainer = tester.widget<AnimatedContainer>(
          animContainerFinder,
        );
        expect(openContainer.decoration, isNotNull);
        final boxDec = openContainer.decoration as BoxDecoration;
        final border = boxDec.border as Border?;
        expect(border?.left, isNotNull);
        expect(border!.left.width, equals(1.0));

        // Inner AudioInspectorDrawer has showLeftBorder = false
        final drawer = tester.widget<AudioInspectorDrawer>(
          find.byType(AudioInspectorDrawer),
        );
        expect(drawer.showLeftBorder, isFalse);
      },
    );

    testWidgets(
      'AppShell does not mount AudioInspectorDrawer until inspector has been opened at least once',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(_buildAppShellTest());
        await tester.pumpAndSettle();

        // 1. Initially on app launch, drawer is NOT mounted at all (even offstage)
        expect(
          find.byType(AudioInspectorDrawer, skipOffstage: false),
          findsNothing,
        );

        // 2. Open inspector with Meta+I
        await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
        await tester.pumpAndSettle();

        // Now it is mounted and visible
        expect(find.byType(AudioInspectorDrawer), findsOneWidget);

        // 3. Close inspector with Meta+I
        await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
        await tester.pumpAndSettle();

        // Now that it has been opened once, state is preserved offstage
        expect(find.byType(AudioInspectorDrawer), findsNothing);
        expect(
          find.byType(AudioInspectorDrawer, skipOffstage: false),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '[CRITICAL-1] Batch playlist deletion persists to musicService and does not resurrect on catalog reload',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: MockLyraBridge());
        await tester.pumpWidget(_buildAppShellTest(service: service));
        await tester.pumpAndSettle();

        // Switch to Playlists tab
        await tester.tap(find.text('Playlists'));
        await tester.pumpAndSettle();
        expect(find.byType(PlaylistsView), findsOneWidget);

        // Select all playlists via Ctrl+A
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('batch_delete_button')), findsOneWidget);
        await tester.tap(find.byKey(const Key('batch_delete_button')));
        await tester.pumpAndSettle();

        // Confirm destructive deletion in EntityDeleteConfirmDialog
        expect(
          find.byKey(const Key('entity_delete_confirm_dialog')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('entity_delete_confirm_button')).first,
        );
        await tester.pumpAndSettle();

        // Verify musicService no longer contains the deleted playlists
        final remaining = await service.getPlaylists();
        expect(remaining, isEmpty);

        // Trigger a catalog reload via search input and verify they do not resurrect
        final searchInput = find.byType(EditableText).first;
        await tester.enterText(searchInput, 'Jazz');
        await tester.pumpAndSettle();
        await tester.enterText(searchInput, '');
        await tester.pumpAndSettle();

        expect(find.text('No playlists created yet'), findsOneWidget);
      },
    );

    testWidgets(
      '[CRITICAL-2] _AddToPlaylistDialog awaits service persistence and filters out tracks already in playlist',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = _TrackingPlaylistMusicService();
        await tester.pumpWidget(_buildAppShellTest(service: service));
        await tester.pumpAndSettle();

        // Select all tracks in TracksView (includes trk-001 which is already in pl-001, and trk-004 which is not)
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('batch_add_to_playlist_button')));
        await tester.pumpAndSettle();

        // Tap 'Audiophile Reference Master' (pl-001, which already has trk-001, trk-002, trk-003, trk-006)
        await tester.tap(
          find.descendant(
            of: find.byType(LyraDialog),
            matching: find.text('Audiophile Reference Master'),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        // Must NOT have called addTrackToPlaylist for tracks already present in pl-001
        expect(service.addedTrackIds, isNot(contains('trk-001')));
        expect(service.addedTrackIds, isNot(contains('trk-002')));
        expect(service.addedTrackIds, contains('trk-004'));

        // And the AppShell state must have all 8 tracks in pl-001 after awaited persistence
        await tester.tap(find.text('Audiophile Reference Master').first);
        await tester.pumpAndSettle();
        expect(find.byType(PlaylistDetailView), findsOneWidget);
        final detailView = tester.widget<PlaylistDetailView>(
          find.byType(PlaylistDetailView),
        );
        expect(detailView.tracks.length, equals(8));
      },
    );

    testWidgets(
      '[CRITICAL-3] Searching does not corrupt tag track counts in TagsView',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(_buildAppShellTest());
        await tester.pumpAndSettle();

        // Enter a search query that matches 0 tracks
        final searchInput = find.byType(EditableText).first;
        await tester.enterText(searchInput, 'NonExistentSearchQueryXYZ');
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pumpAndSettle();

        // Navigate to TagsView
        await tester.tap(find.text('Tags').first);
        await tester.pumpAndSettle();
        expect(find.byType(TagsView), findsOneWidget);

        final tagsView = tester.widget<TagsView>(find.byType(TagsView));
        // 'Audiophile' (tag-001) has 2 real Entity_Tag track links in MockLyraSeed, must NOT be 0!
        expect(tagsView.tagTrackCounts['tag-001'], equals(2));
      },
    );

    testWidgets(
      '[HIGH-1] LyraApp resolves ThemeMode.system against platformBrightness and syncs toggleTheme with PreferencesService',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.platformDispatcher.clearPlatformBrightnessTestValue();
        });

        final prefs = InMemoryPreferencesService(themeMode: ThemeMode.system);
        await tester.pumpWidget(LyraApp(preferencesService: prefs));
        await tester.pumpAndSettle();

        final shellContext = tester.element(find.byType(AppShell));
        expect(
          LyraDesignSystemScope.of(shellContext).tokens.isDark,
          isTrue,
          reason:
              'When ThemeMode.system and platformBrightness is dark, tokens must resolve to dark',
        );

        // Toggle theme via LyraHeaderBar sun button -> should switch to light and update prefs
        final sunBtn = find.descendant(
          of: find.byType(LyraHeaderBar),
          matching: find.byIcon(LucideIcons.sun),
        );
        expect(sunBtn, findsOneWidget);
        await tester.tap(sunBtn);
        await tester.pumpAndSettle();

        expect(prefs.themeMode, equals(ThemeMode.light));
        expect(LyraDesignSystemScope.of(shellContext).tokens.isDark, isFalse);
      },
    );

    testWidgets(
      'AppShell does not mark itself dirty on non-structural preference changes',
      (tester) async {
        final prefs = InMemoryPreferencesService();
        await tester.pumpWidget(_buildAppShellTest(preferencesService: prefs));
        await tester.pumpAndSettle();

        final shellElement = tester.element(find.byType(AppShell));
        expect(shellElement.dirty, isFalse);

        // Mutating a non-structural preference (e.g. showNowPlayingWaveform, nowPlayingWaveformPulseAnimation, nowPlayingWaveformHoverTimeGuide)
        prefs.setShowNowPlayingWaveform(false);
        // Before pumping frames, if setState(() {}) was called, shellElement.dirty is true!
        // We assert that it does NOT mark AppShell dirty:
        expect(
          shellElement.dirty,
          isFalse,
          reason:
              'Non-structural preference changes must not mark AppShell dirty or trigger full window rebuilds',
        );

        prefs.setNowPlayingWaveformPulseAnimation(false);
        expect(
          shellElement.dirty,
          isFalse,
          reason: 'Pulse shimmer change must not mark AppShell dirty',
        );

        prefs.setNowPlayingWaveformHoverTimeGuide(false);
        expect(
          shellElement.dirty,
          isFalse,
          reason: 'Hover timecode guide change must not mark AppShell dirty',
        );
      },
    );

    testWidgets(
      'AppShell search bar debounces query by 250ms and Enter submits immediately',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(_buildAppShellTest());
        await tester.pumpAndSettle();

        final searchInput = find.byType(EditableText).first;

        // Enter search query
        await tester.enterText(searchInput, 'Daft Punk');
        // Advance clock by 100ms (< 250ms debounce threshold)
        await tester.pump(const Duration(milliseconds: 100));

        // Prior to 250ms elapsed, tracks should not be filtered yet
        expect(
          find.descendant(
            of: find.byType(TracksView),
            matching: find.text('Hotel California (Live on MTV 1994)'),
          ),
          findsOneWidget,
        );

        // Advance by 200ms more (> 250ms elapsed)
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();

        // Now filtered!
        expect(
          find.descendant(
            of: find.byType(TracksView),
            matching: find.text('Giorgio by Moroder'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(TracksView),
            matching: find.text('Hotel California (Live on MTV 1994)'),
          ),
          findsNothing,
        );
      },
    );

    testWidgets(
      'AppShell Cmd+, or Ctrl+, opens SettingsView even when text editing is active',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(_buildAppShellTest());
        await tester.pumpAndSettle();

        expect(find.byType(SettingsView), findsNothing);

        // Focus search bar (active text editing)
        final searchInput = find.byType(EditableText).first;
        await tester.tap(searchInput);
        await tester.pumpAndSettle();
        expect(
          tester.widget<EditableText>(searchInput).focusNode.hasFocus,
          isTrue,
        );

        // Press Meta+,
        await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
        await tester.sendKeyEvent(LogicalKeyboardKey.comma);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
        await tester.pumpAndSettle();

        // Navigated to SettingsView
        expect(find.byType(SettingsView), findsOneWidget);
      },
    );

    testWidgets(
      'AppShell + TracksView column drag resize commits once on drag end and reset without per-frame or duplicate writes',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final prefs = _TrackWidthCountingPreferencesService();
        await tester.pumpWidget(_buildAppShellTest(preferencesService: prefs));
        await tester.pumpAndSettle();

        final handleFinder = find.byKey(
          const Key('column_resize_handle_title'),
        );
        final albumHandleFinder = find.byKey(
          const Key('column_resize_handle_album'),
        );
        expect(handleFinder, findsOneWidget);
        expect(albumHandleFinder, findsOneWidget);
        expect(prefs.setTrackColumnWidthsCalls, 0);

        // Double-tapping an unresized handle is a no-op (zero preference writes)
        await tester.tap(albumHandleFinder);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(albumHandleFinder);
        await tester.pumpAndSettle();
        expect(prefs.setTrackColumnWidthsCalls, 0);

        // A zero-delta gesture that ends without changing widths is a no-op
        final noOpGesture = await tester.startGesture(
          tester.getCenter(handleFinder),
        );
        await noOpGesture.moveBy(Offset.zero);
        await tester.pump();
        await noOpGesture.up();
        await tester.pumpAndSettle();
        expect(prefs.setTrackColumnWidthsCalls, 0);

        final gesture = await tester.startGesture(
          tester.getCenter(handleFinder),
        );
        await gesture.moveBy(const Offset(25.0, 0.0));
        await tester.pump();
        await gesture.moveBy(const Offset(25.0, 0.0));
        await tester.pump();

        // Zero preference writes while dragging
        expect(prefs.setTrackColumnWidthsCalls, 0);

        await gesture.up();
        await tester.pumpAndSettle();

        // Exactly one preference write on drag end
        expect(prefs.setTrackColumnWidthsCalls, 1);
        expect(prefs.trackColumnWidths['title'], isNotNull);

        // Double-tap handle resets width with exactly one preference write
        await tester.tap(handleFinder);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(handleFinder);
        await tester.pumpAndSettle();

        expect(prefs.setTrackColumnWidthsCalls, 2);
        expect(prefs.trackColumnWidths.containsKey('title'), isFalse);
      },
    );

    testWidgets(
      'AppShell syncs sidebar tag filter into Tracks Filter Builder and Clear All resets sidebar selection',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(_buildAppShellTest());
        await tester.pumpAndSettle();

        // 1. Tap Audiophile in sidebar -> jumps to TracksView and syncs _trackFilterQuery
        await tester.tap(find.text('Audiophile'));
        await tester.pumpAndSettle();
        expect(find.byType(TracksView), findsOneWidget);
        expect(find.text('0 tracks'), findsNothing);
        expect(
          find.descendant(
            of: find.byType(TracksView),
            matching: find.text('So What'),
          ),
          findsOneWidget,
        );

        // Expand Tracks Filter Builder Panel and verify Audiophile rule is populated
        await tester.tap(find.byKey(const Key('tracks_filter_toggle_button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('track_filter_builder_panel')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('track_filter_builder_panel')),
            matching: find.text('Audiophile'),
          ),
          findsOneWidget,
        );

        // 2. Tap Hi-Res in sidebar -> updates both sidebar selectedTagIds and filter panel
        await tester.tap(find.text('Hi-Res'));
        await tester.pumpAndSettle();
        final sidebarAfterSecondTag = tester.widget<LyraSidebar>(
          find.byType(LyraSidebar),
        );
        expect(sidebarAfterSecondTag.selectedTagIds, {'tag-001', 'tag-002'});
        expect(
          find.descendant(
            of: find.byKey(const Key('track_filter_builder_panel')),
            matching: find.text('Hi-Res'),
          ),
          findsOneWidget,
        );

        // 3. Clear All inside Tracks Filter Builder Panel clears sidebar tag selection
        await tester.tap(
          find.byKey(const Key('track_filter_clear_all_button')).first,
        );
        await tester.pumpAndSettle();
        final sidebarAfterClear = tester.widget<LyraSidebar>(
          find.byType(LyraSidebar),
        );
        expect(sidebarAfterClear.selectedTagIds, isEmpty);
        expect(sidebarAfterClear.selectedTagId, isNull);
      },
    );

    testWidgets(
      'AppShell preserves virtual-artist return target across Artist -> Album -> Back navigation',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        // Provide a track whose artist ("Pink Floyd") has NO Artist record,
        // so Go to Artist creates a virtual-artist:pink floyd transient record.
        await tester.pumpWidget(_buildAppShellTest());
        await tester.pumpAndSettle();

        // Right-click "Time" row (Pink Floyd / The Dark Side of the Moon) -> Go to Artist
        await tester.tap(find.text('Tracks').first);
        await tester.pumpAndSettle();
        await tester.tap(
          find
              .descendant(
                of: find.byType(TracksView),
                matching: find.text('Time'),
              )
              .last,
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Go to Artist').last);
        await tester.pumpAndSettle();

        expect(find.byType(ArtistDetailView), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(ArtistDetailView),
            matching: find.text('Pink Floyd'),
          ),
          findsWidgets,
        );

        // Open an album card from ArtistDetailView (via album column or context menu inside artist view)
        // Navigate to "The Dark Side of the Moon" via right-click Go to Album inside ArtistDetailView
        await tester.tap(
          find
              .descendant(
                of: find.byType(ArtistDetailView),
                matching: find.text('Time'),
              )
              .last,
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Go to Album').last);
        await tester.pumpAndSettle();

        expect(find.byType(AlbumDetailView), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(AlbumDetailView),
            matching: find.text('Pink Floyd'),
          ),
          findsWidgets,
        );

        // Back button should say 'Pink Floyd' and return to ArtistDetailView
        await tester.tap(
          find.byKey(const Key('album_detail_back_button')).first,
        );
        await tester.pumpAndSettle();
        expect(find.byType(ArtistDetailView), findsOneWidget);
        expect(find.byType(AlbumDetailView), findsNothing);
      },
    );

    testWidgets(
      'AppShell preserves Tracks filter query and panel state across tab navigation and cleans up deleted tags',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final mockMusicService = _MutableCatalogMusicService();
        await tester.pumpWidget(_buildAppShellTest(service: mockMusicService));
        await tester.pumpAndSettle();

        final shellState = tester.state<AppShellState>(find.byType(AppShell));

        // 1. Expand Filter Builder in TracksView and set a multi-condition filter (Format=FLAC)
        await tester.tap(find.byKey(const Key('tracks_filter_toggle_button')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('track_filter_builder_panel')),
          findsOneWidget,
        );

        final tracksView = tester.widget<TracksView>(find.byType(TracksView));
        tracksView.onFilterQueryChanged?.call(
          const TrackFilterQuery(
            groups: [
              TrackFilterGroup(
                id: 'g-persist',
                rules: [
                  TrackFilterRule(
                    id: 'r-persist',
                    field: TrackFilterField.format,
                    operator: TrackFilterOperator.isAnyOf,
                    values: ['FLAC'],
                  ),
                ],
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();
        expect(shellState.trackFilterQuery.isActive, isTrue);

        // 2. Switch across Albums, a Playlist, Tags, and back to Tracks -> filter query & panel stay preserved
        await tester.tap(find.text('Albums').first);
        await tester.pumpAndSettle();
        expect(find.byType(AlbumsView), findsOneWidget);

        await tester.tap(find.text('Late Night Jazz').first);
        await tester.pumpAndSettle();
        expect(find.byType(PlaylistDetailView), findsOneWidget);
        final sidebarOnPlaylist = tester.widget<LyraSidebar>(
          find.byType(LyraSidebar),
        );
        expect(sidebarOnPlaylist.selectedTagIds, isEmpty);

        await tester.tap(find.text('Tags').first);
        await tester.pumpAndSettle();
        expect(find.byType(TagsView), findsOneWidget);

        await tester.tap(find.text('Tracks').first);
        await tester.pumpAndSettle();
        expect(find.byType(TracksView), findsOneWidget);
        expect(shellState.trackFilterQuery.isActive, isTrue);
        expect(shellState.trackFilterQuery.groups.length, 1);
        expect(
          find.byKey(const Key('track_filter_builder_panel')),
          findsOneWidget,
        );

        // Clear filter before testing sidebar multi-tag deletion cleanup
        await tester.tap(
          find.byKey(const Key('track_filter_clear_all_button')).first,
        );
        await tester.pumpAndSettle();
        expect(shellState.trackFilterQuery.isActive, isFalse);

        // 3. Multi-tag delete cleanup: keep Hi-Res when Audiophile is deleted
        await tester.tap(find.text('Audiophile'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Hi-Res'));
        await tester.pumpAndSettle();
        expect(shellState.selectedTagIds, {'tag-001', 'tag-002'});
        expect(shellState.activeTrackFilter?.label, 'Tags: Audiophile, Hi-Res');

        await mockMusicService.deleteTag('tag-001');
        await shellState.reloadCatalogForTesting();
        await tester.pumpAndSettle();

        expect(shellState.selectedTagIds, {'tag-002'});
        expect(shellState.trackFilterQuery.referencedTagIds, {'tag-002'});
        expect(shellState.activeTrackFilter?.label, 'Tag: Hi-Res');
      },
    );

    testWidgets(
      'AppShell preserves sidebar tag sync across Go to Album / Settings and selects hidden tag from non-Tracks tabs',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(_buildAppShellTest());
        await tester.pumpAndSettle();

        final shellState = tester.state<AppShellState>(find.byType(AppShell));

        // 1. Activate Audiophile tag filter on Tracks
        await tester.tap(find.text('Audiophile'));
        await tester.pumpAndSettle();
        expect(shellState.selectedTagIds, {'tag-001'});

        // 2. Navigate via Go to Album -> returns to Tracks -> filter and sidebar tag sync stay intact
        await tester.tap(
          find.text('Hotel California (Live on MTV 1994)').first,
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Go to Album').last);
        await tester.pumpAndSettle();
        expect(find.byType(AlbumDetailView), findsOneWidget);

        await tester.tap(find.text('Tracks').first);
        await tester.pumpAndSettle();
        expect(find.byType(TracksView), findsOneWidget);
        expect(shellState.trackFilterQuery.referencedTagIds, {'tag-001'});
        expect(shellState.selectedTagIds, {'tag-001'});

        // 3. Navigate to Settings and back -> filter stays intact
        await tester.ensureVisible(find.text('Settings').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Settings').first);
        await tester.pumpAndSettle();
        expect(find.byType(SettingsView), findsOneWidget);

        await tester.ensureVisible(find.text('Tracks').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Tracks').first);
        await tester.pumpAndSettle();
        expect(shellState.trackFilterQuery.referencedTagIds, {'tag-001'});
        expect(shellState.selectedTagIds, {'tag-001'});

        // 4. Switch to Albums (Audiophile pill hidden/unselected in sidebar), then tap Audiophile ->
        // must activate Audiophile and jump back to Tracks instead of toggling it OFF on Albums.
        await tester.tap(find.text('Albums').first);
        await tester.pumpAndSettle();
        expect(find.byType(AlbumsView), findsOneWidget);

        await tester.tap(find.text('Audiophile'));
        await tester.pumpAndSettle();
        expect(find.byType(TracksView), findsOneWidget);
        expect(shellState.selectedTagIds, {'tag-001'});
        expect(shellState.trackFilterQuery.referencedTagIds, {'tag-001'});
      },
    );

    testWidgets(
      'AppShell reconciles removed detail entity on catalog reload and prevents non-ASCII artist substring false match',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final mockMusicService = _MutableCatalogMusicService();
        await tester.pumpWidget(_buildAppShellTest(service: mockMusicService));
        await tester.pumpAndSettle();

        final shellState = tester.state<AppShellState>(find.byType(AppShell));

        // 1. Open Kind of Blue album detail, then simulate album removal on catalog reload
        await tester.tap(find.text('Albums').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Kind of Blue').first);
        await tester.pumpAndSettle();
        expect(find.byType(AlbumDetailView), findsOneWidget);
        expect(shellState.selectedAlbumId, isNotNull);

        mockMusicService.removedAlbumIds.add(shellState.selectedAlbumId!);
        await shellState.reloadCatalogForTesting();
        await tester.pumpAndSettle();

        expect(find.byType(AlbumDetailView), findsNothing);
        expect(shellState.selectedAlbumId, isNull);

        // 2. Non-ASCII artist boundary check: artist "r" must NOT match track artist "Björk"
        mockMusicService.extraArtists.add(Artist(id: 'art-short-r', name: 'r'));
        mockMusicService.extraTracks.add(
          Track(
            id: 'trk-bjork',
            title: 'Hyperballad',
            artistName: 'Björk',
            albumTitle: 'Post',
            durationMs: const Duration(minutes: 5, seconds: 21).inMilliseconds,
          ),
        );
        await shellState.reloadCatalogForTesting();
        await tester.pumpAndSettle();

        await tester.tap(find.text('Artists').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('r').first);
        await tester.pumpAndSettle();
        expect(find.byType(ArtistDetailView), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(ArtistDetailView),
            matching: find.text('Hyperballad'),
          ),
          findsNothing,
        );
      },
    );

    testWidgets(
      'AppShell catalog reload preserves Work filter, preserves compound OR builder queries on tag delete, and prunes isNoneOf deleted tags',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final mockMusicService = _MutableCatalogMusicService();
        await tester.pumpWidget(_buildAppShellTest(service: mockMusicService));
        await tester.pumpAndSettle();

        final shellState = tester.state<AppShellState>(find.byType(AppShell));

        // 1. Work filter survives _loadCatalog()
        await tester.tap(find.text('Works').first);
        await tester.pumpAndSettle();
        final worksView = tester.widget<WorksView>(find.byType(WorksView));
        final firstWork = worksView.works.first;
        worksView.onWorkSelected?.call(firstWork);
        await tester.pumpAndSettle();

        expect(find.byType(WorkDetailView), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(WorkDetailView),
            matching: find.text(firstWork.title),
          ),
          findsOneWidget,
        );
        await shellState.reloadCatalogForTesting();
        await tester.pumpAndSettle();
        expect(find.byType(WorkDetailView), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(WorkDetailView),
            matching: find.text(firstWork.title),
          ),
          findsOneWidget,
        );

        // 2. Compound FilterBuilder OR query stays intact (no synthetic _activeTrackFilter) when a referenced tag is deleted
        await tester.tap(find.text('Tracks').first);
        await tester.pumpAndSettle();
        final tracksView = tester.widget<TracksView>(find.byType(TracksView));
        tracksView.onFilterQueryChanged?.call(
          const TrackFilterQuery(
            groups: [
              TrackFilterGroup(
                id: 'g1',
                rules: [
                  TrackFilterRule(
                    id: 'r1',
                    field: TrackFilterField.tag,
                    operator: TrackFilterOperator.isAnyOf,
                    values: ['tag-001', 'tag-002'],
                  ),
                ],
              ),
              TrackFilterGroup(
                id: 'g2',
                rules: [
                  TrackFilterRule(
                    id: 'r2',
                    field: TrackFilterField.format,
                    operator: TrackFilterOperator.isAnyOf,
                    values: ['FLAC'],
                  ),
                ],
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();
        expect(shellState.activeTrackFilter, isNull);

        await mockMusicService.deleteTag('tag-001');
        await shellState.reloadCatalogForTesting();
        await tester.pumpAndSettle();

        // Crucially, _activeTrackFilter must remain null so Group 2 (Format=FLAC) is not masked
        expect(shellState.activeTrackFilter, isNull);
        expect(shellState.trackFilterQuery.groups.length, 2);
        expect(shellState.trackFilterQuery.referencedTagIds, {'tag-002'});

        // 3. Tag isNoneOf rule referencing a deleted tag is also pruned on reload
        final tracksView2 = tester.widget<TracksView>(find.byType(TracksView));
        tracksView2.onFilterQueryChanged?.call(
          const TrackFilterQuery(
            groups: [
              TrackFilterGroup(
                id: 'g-none',
                rules: [
                  TrackFilterRule(
                    id: 'r-none',
                    field: TrackFilterField.tag,
                    operator: TrackFilterOperator.isNoneOf,
                    values: ['tag-002'],
                  ),
                ],
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        await mockMusicService.deleteTag('tag-002');
        await shellState.reloadCatalogForTesting();
        await tester.pumpAndSettle();

        expect(shellState.trackFilterQuery.isActive, isFalse);
      },
    );

    testWidgets(
      'AppShell hydrates album track counts and AlbumDetailView tracks when Core ListTracks omits album_title',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = _UnjoinedCoreCatalogMusicService();
        await tester.pumpWidget(_buildAppShellTest(service: service));
        await tester.pumpAndSettle();

        // Navigate to Albums tab
        await tester.tap(find.text('Albums').first);
        await tester.pumpAndSettle();

        // Album card should show hydrated track count (1 track, not 0 tracks)
        final albumsView = tester.widget<AlbumsView>(find.byType(AlbumsView));
        expect(albumsView.albums.single.trackCount, equals(1));
        expect(albumsView.albums.single.artistName, equals('Imported Artist'));

        // Open AlbumDetailView and verify the track is listed
        await tester.tap(
          find.descendant(
            of: find.byType(AlbumsView),
            matching: find.text('Imported Single'),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(AlbumDetailView), findsOneWidget);
        final detailView = tester.widget<AlbumDetailView>(
          find.byType(AlbumDetailView),
        );
        expect(detailView.tracks.length, equals(1));
        expect(detailView.tracks.single.title, equals('Imported Single'));
        expect(detailView.tracks.single.album, equals('Imported Single'));
        expect(detailView.tracks.single.artist, equals('Imported Artist'));
      },
    );

    testWidgets(
      'AppShell preserves hydrated album/artist metadata across search queries and supports multi-artist relational tracks',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = _MultiArtistSearchCatalogMusicService();
        await tester.pumpWidget(_buildAppShellTest(service: service));
        await tester.pumpAndSettle();

        // 1. Search by track title only (getAlbums(query:) and getArtists(query:) return empty)
        final searchInput = find.byType(EditableText).first;
        await tester.enterText(searchInput, 'Nocturne');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();

        final tracksView = tester.widget<TracksView>(find.byType(TracksView));
        expect(tracksView.tracks.length, equals(1));
        expect(tracksView.tracks.single.album, equals('Chopin Masterworks'));
        expect(tracksView.tracks.single.artist, contains('Frederic Chopin'));
        expect(tracksView.tracks.single.artist, contains('Arthur Rubinstein'));

        // Clear search
        await tester.enterText(searchInput, '');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();

        // 2. Navigate to Artists tab and open the SECONDARY artist ('Arthur Rubinstein')
        await tester.tap(find.text('Artists').first);
        await tester.pumpAndSettle();

        await tester.tap(
          find.descendant(
            of: find.byType(ArtistsView),
            matching: find.text('Arthur Rubinstein'),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ArtistDetailView), findsOneWidget);
        final artistDetail = tester.widget<ArtistDetailView>(
          find.byType(ArtistDetailView),
        );
        expect(artistDetail.tracks.length, equals(1));
        expect(artistDetail.tracks.single.title, equals('Nocturne Op. 9'));
      },
    );

    testWidgets(
      'AppShell full catalog reload clears unlinked album/artist metadata instead of resurrecting stale cache',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = _MultiArtistSearchCatalogMusicService();
        await tester.pumpWidget(_buildAppShellTest(service: service));
        await tester.pumpAndSettle();

        final initialTracksView = tester.widget<TracksView>(
          find.byType(TracksView),
        );
        expect(
          initialTracksView.tracks.single.album,
          equals('Chopin Masterworks'),
        );
        expect(
          initialTracksView.tracks.single.artist,
          contains('Frederic Chopin'),
        );

        service.unlinked = true;
        final shellState = tester.state<AppShellState>(find.byType(AppShell));
        await shellState.reloadCatalogForTesting();
        await tester.pumpAndSettle();

        final reloadedTracksView = tester.widget<TracksView>(
          find.byType(TracksView),
        );
        expect(reloadedTracksView.tracks.single.album, isEmpty);
        expect(reloadedTracksView.tracks.single.artist, isEmpty);
      },
    );
  });

  group('WorkDetailView navigation and lifecycle hardening', () {
    testWidgets('_navigateToWorkById ignores stale out-of-order response', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final service = _WorkLifecycleMusicService();
      await tester.pumpWidget(_buildAppShellTest(service: service));
      await tester.pumpAndSettle();

      final firstCompleter = Completer<List<Work>>();
      final secondCompleter = Completer<List<Work>>();
      addTearDown(() {
        if (!firstCompleter.isCompleted) firstCompleter.complete(const []);
        if (!secondCompleter.isCompleted) secondCompleter.complete(const []);
      });
      service.getWorksCalls = 0;
      service.onGetWorks = (call) =>
          call == 1 ? firstCompleter.future : secondCompleter.future;

      final shellState = tester.state<AppShellState>(find.byType(AppShell));
      final firstNav = shellState.navigateToWorkByIdForTesting('wrk-first');
      final secondNav = shellState.navigateToWorkByIdForTesting('wrk-second');

      secondCompleter.complete(const [
        Work(id: 'wrk-second', title: 'Second Work'),
      ]);
      await secondNav;
      await tester.pumpAndSettle();

      expect(shellState.selectedWorkId, 'wrk-second');
      expect(
        find.descendant(
          of: find.byType(WorkDetailView),
          matching: find.text('Second Work'),
        ),
        findsOneWidget,
      );

      firstCompleter.complete(const [
        Work(id: 'wrk-first', title: 'First Work'),
      ]);
      await firstNav;
      await tester.pumpAndSettle();

      expect(shellState.selectedWorkId, 'wrk-second');
      expect(
        find.descendant(
          of: find.byType(WorkDetailView),
          matching: find.text('First Work'),
        ),
        findsNothing,
      );
    });

    testWidgets(
      '_navigateToWorkById shows toast for missing work and formatted error on failure',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = _WorkLifecycleMusicService();
        await tester.pumpWidget(_buildAppShellTest(service: service));
        await tester.pumpAndSettle();

        final shellState = tester.state<AppShellState>(find.byType(AppShell));
        await shellState.navigateToWorkByIdForTesting('wrk-missing');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(shellState.selectedWorkId, isNull);
        expect(find.textContaining('Work not found'), findsOneWidget);

        service.onGetWorks = (_) =>
            Future<List<Work>>.error(Exception('lookup boom'));
        await shellState.navigateToWorkByIdForTesting('wrk-error');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.textContaining('Failed to open work'), findsOneWidget);
        expect(find.textContaining('lookup boom'), findsOneWidget);
        expect(find.textContaining('Exception:'), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      '_navigateToWorkById captures album return route and restores it on back',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = _WorkLifecycleMusicService()
          ..catalogWorks = const [
            Work(id: 'wrk-transient', title: 'Nocturne Old'),
          ];
        await tester.pumpWidget(_buildAppShellTest(service: service));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Albums').first);
        await tester.pumpAndSettle();
        final albumsView = tester.widget<AlbumsView>(find.byType(AlbumsView));
        albumsView.onAlbumSelected?.call(albumsView.albums.first);
        await tester.pumpAndSettle();
        expect(find.byType(AlbumDetailView), findsOneWidget);

        final shellState = tester.state<AppShellState>(find.byType(AppShell));
        await shellState.navigateToWorkByIdForTesting('wrk-transient');
        await tester.pumpAndSettle();

        final detail = tester.widget<WorkDetailView>(
          find.byType(WorkDetailView),
        );
        expect(detail.backLabel, 'Complete Nocturnes');

        await tester.tap(
          find.byKey(const Key('work_detail_back_button')).first,
        );
        await tester.pumpAndSettle();

        expect(find.byType(AlbumDetailView), findsOneWidget);
        expect(shellState.selectedAlbumId, 'alb-w-1');
        expect(shellState.selectedWorkId, isNull);
      },
    );

    testWidgets(
      'rename and delete sync transient work, playback queue, return route, and reload clears stale transient work',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const transientWork = Work(id: 'wrk-transient', title: 'Nocturne Old');
        final service = _WorkLifecycleMusicService();
        final playback = PlaybackQueueController();
        addTearDown(playback.dispose);

        await tester.pumpWidget(
          _buildAppShellTest(service: service, playbackController: playback),
        );
        await tester.pumpAndSettle();

        expect(playback.currentTrack?.workId, 'wrk-transient');
        expect(playback.currentTrack?.workTitle, 'Nocturne Old');

        await tester.tap(find.text('Albums').first);
        await tester.pumpAndSettle();
        final albumsView = tester.widget<AlbumsView>(find.byType(AlbumsView));
        albumsView.onAlbumSelected?.call(albumsView.albums.first);
        await tester.pumpAndSettle();
        expect(find.byType(AlbumDetailView), findsOneWidget);

        service.onGetWorks = (_) async => const [transientWork];
        final shellState = tester.state<AppShellState>(find.byType(AppShell));
        await shellState.navigateToWorkByIdForTesting(transientWork.id);
        await tester.pumpAndSettle();

        final beforeRename = tester.widget<WorkDetailView>(
          find.byType(WorkDetailView),
        );
        expect(beforeRename.work.title, 'Nocturne Old');
        final revBefore = beforeRename.reloadRevision;

        beforeRename.onEditEntity!.call();
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('entity_edit_name_input')),
          'Nocturne Renamed',
        );
        await tester.tap(
          find.byKey(const Key('entity_edit_submit_button')).first,
        );
        await tester.pumpAndSettle();

        final afterRename = tester.widget<WorkDetailView>(
          find.byType(WorkDetailView),
        );
        expect(afterRename.work.title, 'Nocturne Renamed');
        expect(afterRename.reloadRevision, greaterThan(revBefore));
        expect(playback.currentTrack?.workTitle, 'Nocturne Renamed');

        afterRename.onDeleteEntity!.call();
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('entity_delete_confirm_button')).first,
        );
        await tester.pumpAndSettle();

        expect(shellState.selectedWorkId, isNull);
        expect(find.byType(AlbumDetailView), findsOneWidget);
        expect(playback.currentTrack?.workId, isNull);
        expect(playback.currentTrack?.workTitle, isNull);

        await shellState.navigateToWorkByIdForTesting(transientWork.id);
        await tester.pumpAndSettle();
        expect(shellState.selectedWorkId, transientWork.id);

        service.onGetWorks = (_) async => const [];
        await shellState.reloadCatalogForTesting();
        await tester.pumpAndSettle();

        expect(shellState.selectedWorkId, isNull);
        expect(find.byType(WorkDetailView), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'transient work stays mounted across sequential filtered queries that match then exclude it',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const existingWork = Work(id: 'wrk-existing', title: 'Existing Work');
        const transientWork = Work(id: 'wrk-transient', title: 'Nocturne Old');
        final service = _WorkLifecycleMusicService()
          ..catalogWorks = const [existingWork];

        await tester.pumpWidget(_buildAppShellTest(service: service));
        await tester.pumpAndSettle();

        service.onGetWorksByQuery = (query) async {
          if (query == null || query == 'nocturne') {
            return const [transientWork];
          }
          return const [existingWork];
        };

        final shellState = tester.state<AppShellState>(find.byType(AppShell));
        await shellState.navigateToWorkByIdForTesting(transientWork.id);
        await tester.pumpAndSettle();
        expect(shellState.selectedWorkId, transientWork.id);
        expect(find.byType(WorkDetailView), findsOneWidget);

        await shellState.reloadCatalogForTesting(query: 'nocturne');
        await tester.pumpAndSettle();
        await shellState.reloadCatalogForTesting(query: 'existing');
        await tester.pumpAndSettle();
        expect(shellState.selectedWorkId, transientWork.id);
        expect(find.byType(WorkDetailView), findsOneWidget);

        await shellState.reloadCatalogForTesting(query: 'nocturne');
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('work_detail_back_button')).first,
        );
        await tester.pumpAndSettle();
        expect(shellState.selectedWorkId, isNull);

        await shellState.navigateToWorkByIdForTesting(transientWork.id);
        await tester.pumpAndSettle();
        expect(shellState.selectedWorkId, transientWork.id);

        await shellState.reloadCatalogForTesting(query: 'existing');
        await tester.pumpAndSettle();
        expect(shellState.selectedWorkId, transientWork.id);
        expect(find.byType(WorkDetailView), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'in-flight _navigateToWorkById is canceled by detail back, playlist select, and expanding now playing',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = _WorkLifecycleMusicService()
          ..artists = const [Artist(id: 'art-w-1', name: 'Frédéric Chopin')]
          ..playlists = const [
            Playlist(id: 'pl-w-1', title: 'Late Night Chopin'),
          ]
          ..tags = const [Tag(id: 'tag-w-1', name: 'Romantic')];

        await tester.pumpWidget(_buildAppShellTest(service: service));
        await tester.pumpAndSettle();
        final shellState = tester.state<AppShellState>(find.byType(AppShell));

        Future<void> expectCanceledBy(
          VoidCallback triggerAction, {
          bool settle = true,
        }) async {
          final completer = Completer<List<Work>>();
          addTearDown(() {
            if (!completer.isCompleted) completer.complete(const []);
          });
          service.onGetWorks = (_) => completer.future;
          final pendingNav = shellState.navigateToWorkByIdForTesting(
            'wrk-canceled',
          );
          triggerAction();
          completer.complete(const [
            Work(id: 'wrk-canceled', title: 'Canceled Work'),
          ]);
          await pendingNav;
          if (settle) {
            await tester.pumpAndSettle();
          } else {
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 400));
          }
          expect(shellState.selectedWorkId, isNull);
          expect(find.byType(WorkDetailView), findsNothing);
        }

        await tester.tap(
          find
              .descendant(
                of: find.byType(LyraSidebar),
                matching: find.text('Artists'),
              )
              .first,
        );
        await tester.pumpAndSettle();
        final artistsView = tester.widget<ArtistsView>(
          find.byType(ArtistsView),
        );
        artistsView.onArtistSelected?.call(artistsView.artists.first);
        await tester.pumpAndSettle();
        expect(find.byType(ArtistDetailView), findsOneWidget);
        await expectCanceledBy(() {
          tester
              .widget<ArtistDetailView>(find.byType(ArtistDetailView))
              .onBack();
        });
        expect(find.byType(ArtistDetailView), findsNothing);

        await tester.tap(
          find
              .descendant(
                of: find.byType(LyraSidebar),
                matching: find.text('Playlists'),
              )
              .first,
        );
        await tester.pumpAndSettle();
        final playlistsView = tester.widget<PlaylistsView>(
          find.byType(PlaylistsView),
        );
        await expectCanceledBy(() {
          playlistsView.onPlaylistSelected?.call(playlistsView.playlists.first);
        });
        expect(find.byType(PlaylistDetailView), findsOneWidget);

        await expectCanceledBy(() {
          tester
              .widget<PlaylistDetailView>(find.byType(PlaylistDetailView))
              .onBack();
        });
        expect(find.byType(PlaylistDetailView), findsNothing);

        await tester.tap(
          find
              .descendant(of: find.byType(LyraSidebar), matching: find.text('Tags'))
              .first,
        );
        await tester.pumpAndSettle();
        final tagsView = tester.widget<TagsView>(find.byType(TagsView));
        tagsView.onTagSelected?.call(tagsView.tags.first);
        await tester.pumpAndSettle();
        expect(find.byType(TagDetailView), findsOneWidget);
        await expectCanceledBy(() {
          tester.widget<TagDetailView>(find.byType(TagDetailView)).onBack();
        });
        expect(find.byType(TagDetailView), findsNothing);

        await expectCanceledBy(() {
          shellState.isNowPlayingExpanded = true;
        }, settle: false);
        expect(shellState.isNowPlayingExpanded, isTrue);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      '_handleTrackUpdated bumps WorkDetailView reloadRevision on non-workId edit and off-catalog unlink',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const openWork = Work(id: 'wrk-transient', title: 'Nocturne Old');
        final service = _WorkLifecycleMusicService()
          ..catalogWorks = const [openWork];

        await tester.pumpWidget(_buildAppShellTest(service: service));
        await tester.pumpAndSettle();

        final shellState = tester.state<AppShellState>(find.byType(AppShell));
        await shellState.navigateToWorkByIdForTesting(openWork.id);
        await tester.pumpAndSettle();
        final initialRev = tester
            .widget<WorkDetailView>(find.byType(WorkDetailView))
            .reloadRevision;

        shellState.handleTrackUpdatedForTesting(
          service.tracks.first.copyWith(title: 'Nocturne Edited Title'),
        );
        await tester.pumpAndSettle();
        final afterTitleEditRev = tester
            .widget<WorkDetailView>(find.byType(WorkDetailView))
            .reloadRevision;
        expect(afterTitleEditRev, greaterThan(initialRev));

        shellState.handleTrackUpdatedForTesting(
          const Track(
            id: 'trk-off-catalog',
            pcmHash: 'pcm-off-catalog',
            title: 'Off-Catalog Recording',
            artistName: 'Frédéric Chopin',
            albumTitle: '',
            durationMs: 210000,
          ),
        );
        await tester.pumpAndSettle();
        final afterOffCatalogRev = tester
            .widget<WorkDetailView>(find.byType(WorkDetailView))
            .reloadRevision;
        expect(afterOffCatalogRev, greaterThan(afterTitleEditRev));

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  });
}

class _WorkLifecycleMusicService extends CoreMusicService {
  _WorkLifecycleMusicService() : super(bridge: MockLyraBridge());

  List<Track> tracks = [
    const Track(
      id: 'trk-w-1',
      pcmHash: 'pcm-w-1',
      title: 'Nocturne Op. 9 No. 2',
      artistName: 'Frédéric Chopin',
      albumTitle: 'Complete Nocturnes',
      durationMs: 264000,
      workId: 'wrk-transient',
      workTitle: 'Nocturne Old',
    ),
  ];
  List<Album> albums = const [
    Album(id: 'alb-w-1', title: 'Complete Nocturnes'),
  ];
  List<Artist> artists = const [];
  List<Playlist> playlists = const [];
  List<Tag> tags = const [];
  List<Work> catalogWorks = const [];
  Future<List<Work>> Function(int callNumber)? onGetWorks;
  Future<List<Work>> Function(String? query)? onGetWorksByQuery;
  int getWorksCalls = 0;

  @override
  Future<List<Track>> getTracks({String? query}) async => List.of(tracks);

  @override
  Future<List<Album>> getAlbums({String? query}) async => List.of(albums);

  @override
  Future<List<Artist>> getArtists({String? query}) async => List.of(artists);

  @override
  Future<List<Track>> getAlbumTracks(String albumId) async =>
      albumId == 'alb-w-1' ? List.of(tracks) : const [];

  @override
  Future<List<Track>> getArtistTracks(String artistId) async => const [];

  @override
  Future<List<Playlist>> getPlaylists({String? query}) async =>
      List.of(playlists);

  @override
  Future<List<Tag>> getTags() async => List.of(tags);

  @override
  Future<List<Work>> getWorks({String? query}) {
    final call = ++getWorksCalls;
    final queryHandler = onGetWorksByQuery;
    if (queryHandler != null) {
      return queryHandler(query);
    }
    final handler = onGetWorks;
    if (handler != null) {
      return handler(call);
    }
    return Future<List<Work>>.value(List.of(catalogWorks));
  }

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
    return [
      for (final t in tracks)
        if (workId == null || t.workId == workId) LibraryTrackItem(track: t),
    ];
  }

  @override
  Future<Work> updateWork(Work work) async {
    catalogWorks = [
      for (final w in catalogWorks)
        if (w.id == work.id) work else w,
    ];
    return work;
  }

  @override
  Future<void> deleteWork(String workId) async {
    catalogWorks = catalogWorks.where((w) => w.id != workId).toList();
  }
}

class _MultiArtistSearchCatalogMusicService extends CoreMusicService {
  _MultiArtistSearchCatalogMusicService() : super(bridge: MockLyraBridge());

  @override
  bool get supportsLibraryTrackProjection => false;

  bool unlinked = false;

  static const _track = Track(
    id: 'trk-multi-1',
    pcmHash: 'pcm-multi-1',
    title: 'Nocturne Op. 9',
    durationMs: 260000,
  );

  static const _album = Album(id: 'alb-chopin', title: 'Chopin Masterworks');
  static const _artistA = Artist(id: 'art-chopin', name: 'Frederic Chopin');
  static const _artistB = Artist(
    id: 'art-rubinstein',
    name: 'Arthur Rubinstein',
  );

  @override
  Future<List<Track>> getTracks({String? query}) async {
    if (query == null || query.trim().isEmpty) return const [_track];
    return _track.displayTitle.toLowerCase().contains(query.toLowerCase())
        ? const [_track]
        : const [];
  }

  @override
  Future<List<Album>> getAlbums({String? query}) async {
    if (unlinked) return const [];
    if (query == null || query.trim().isEmpty) return const [_album];
    return _album.title.toLowerCase().contains(query.toLowerCase())
        ? const [_album]
        : const [];
  }

  @override
  Future<List<Artist>> getArtists({String? query}) async {
    if (unlinked) return const [];
    if (query == null || query.trim().isEmpty) {
      return const [_artistA, _artistB];
    }
    return [
      _artistA,
      _artistB,
    ].where((a) => a.name.toLowerCase().contains(query.toLowerCase())).toList();
  }

  @override
  Future<List<Track>> getAlbumTracks(String albumId) async =>
      (!unlinked && albumId == _album.id) ? const [_track] : const [];

  @override
  Future<List<Track>> getArtistTracks(String artistId) async =>
      (!unlinked && (artistId == _artistA.id || artistId == _artistB.id))
      ? const [_track]
      : const [];

  @override
  Future<List<Playlist>> getPlaylists({String? query}) async => const [];

  @override
  Future<List<Tag>> getTags() async => const [];

  @override
  Future<List<Work>> getWorks({String? query}) async => const [];
}

class _UnjoinedCoreCatalogMusicService extends CoreMusicService {
  _UnjoinedCoreCatalogMusicService() : super(bridge: MockLyraBridge());

  @override
  bool get supportsLibraryTrackProjection => false;

  static const _track = Track(
    id: 'trk-real-1',
    pcmHash: 'pcm-real-1',
    title: 'Imported Single',
    durationMs: 210000,
  );

  static const _album = Album(id: 'alb-real-1', title: 'Imported Single');

  static const _artist = Artist(id: 'art-real-1', name: 'Imported Artist');

  @override
  Future<List<Track>> getTracks({String? query}) async => const [_track];

  @override
  Future<List<Album>> getAlbums({String? query}) async => const [_album];

  @override
  Future<List<Artist>> getArtists({String? query}) async => const [_artist];

  @override
  Future<List<Track>> getAlbumTracks(String albumId) async =>
      albumId == _album.id ? const [_track] : const [];

  @override
  Future<List<Track>> getArtistTracks(String artistId) async =>
      artistId == _artist.id ? const [_track] : const [];

  @override
  Future<List<Playlist>> getPlaylists({String? query}) async => const [];

  @override
  Future<List<Tag>> getTags() async => const [];

  @override
  Future<List<Work>> getWorks({String? query}) async => const [];
}

class _TrackWidthCountingPreferencesService extends InMemoryPreferencesService {
  int setTrackColumnWidthsCalls = 0;

  @override
  Future<void> setTrackColumnWidths(Map<String, double> widths) {
    setTrackColumnWidthsCalls++;
    return super.setTrackColumnWidths(widths);
  }
}
