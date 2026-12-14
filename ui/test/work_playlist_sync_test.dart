// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/core/bridge/mock_lyra_bridge.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/widgets/lyra_input.dart';
import 'package:ui/features/models/playlist.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/models/work.dart';
import 'package:ui/features/playlists/playlist_detail_view.dart';
import 'package:ui/features/playlists/playlists_view.dart';
import 'package:ui/features/services/core_music_service.dart';
import 'package:ui/features/services/music_service.dart';
import 'package:ui/features/shell/app_shell.dart';
import 'package:ui/features/shell/player_bar.dart';
import 'package:ui/features/shell/sidebar.dart';
import 'package:ui/features/works/work_detail_view.dart';
import 'package:ui/features/works/works_view.dart';

class _StaleWorkRefreshService extends CoreMusicService {
  _StaleWorkRefreshService() : super(bridge: MockLyraBridge());

  int _getWorksCalls = 0;
  Completer<List<Work>>? pendingRefresh;
  List<Work>? staleSnapshotToReturn;

  @override
  Future<List<Work>> getWorks({String? query}) async {
    _getWorksCalls++;
    final live = await super.getWorks(query: query);
    // Initial catalog load is call #1; Inspector autocomplete is #2;
    // _handleTrackUpdated background refresh is intercepted when pendingRefresh is armed.
    if (_getWorksCalls >= 2 && pendingRefresh != null && query == null) {
      staleSnapshotToReturn ??= live;
      return pendingRefresh!.future;
    }
    return live;
  }
}

class _FailingTrackWorkLinkService extends CoreMusicService {
  _FailingTrackWorkLinkService() : super(bridge: MockLyraBridge());

  @override
  Future<Track> updateTrackWork(String trackId, String? workId) async {
    throw Exception('Simulated link failure');
  }
}

class _PartialBatchPlaylistService extends CoreMusicService {
  _PartialBatchPlaylistService() : super(bridge: MockLyraBridge());

  final List<String> addCalls = [];
  bool failSecondTrackOnce = true;
  String? failingTrackId;

  @override
  Future<void> addTrackToPlaylist(String playlistId, String trackId) async {
    addCalls.add(trackId);
    if (failSecondTrackOnce && trackId == failingTrackId) {
      failSecondTrackOnce = false;
      throw Exception('Transient playlist write error');
    }
    return super.addTrackToPlaylist(playlistId, trackId);
  }
}

class _FailingCreatePlaylistService extends CoreMusicService {
  _FailingCreatePlaylistService() : super(bridge: MockLyraBridge());

  @override
  Future<Playlist> createPlaylist({
    required String title,
    String? description,
    List<String> trackIds = const [],
  }) async {
    throw Exception('Disk full');
  }
}

class _UnlabeledWorkRefreshFailureService extends CoreMusicService {
  _UnlabeledWorkRefreshFailureService() : super(bridge: MockLyraBridge());

  bool failNextGetWorks = false;

  @override
  Future<List<Work>> getWorks({String? query}) async {
    if (failNextGetWorks && query == null) {
      failNextGetWorks = false;
      throw Exception('Works endpoint unavailable');
    }
    return super.getWorks(query: query);
  }

  @override
  Future<Track> updateTrackWork(String trackId, String? workId) async {
    final updated = await super.updateTrackWork(trackId, workId);
    // Simulate a backend response that returns workId without hydrated workTitle
    return Track(
      id: updated.id,
      pcmHash: updated.pcmHash,
      workId: updated.workId,
      workTitle: null,
      title: updated.title,
      artistName: updated.artistName,
      albumTitle: updated.albumTitle,
      durationMs: updated.durationMs,
    );
  }
}

Widget _buildShell({MusicService? service}) {
  final themeModeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
  const factory = ShadcnFactory();
  final musicService = service ?? CoreMusicService(bridge: MockLyraBridge());

  return ShadApp(
    title: 'Lyra Sync Test',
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
            child: AppShell(musicService: musicService),
          ),
        );
      },
    ),
  );
}

void main() {
  testWidgets(
    'Creating a new playlist from PlayerBar Add to Playlist updates sidebar, PlaylistsView, PlaylistDetailView, and PlayerBar dialog',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_buildShell());
      await tester.pumpAndSettle();

      const trackTitle = 'Hotel California (Live on MTV 1994)';
      await tester.tap(find.text(trackTitle).first);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text(trackTitle).first);
      await tester.pumpAndSettle();

      // Open Add to Playlist from PlayerBar
      await tester.tap(find.byTooltip('Add to Playlist'));
      await tester.pumpAndSettle();
      expect(find.text('Add to Playlist'), findsOneWidget);

      // Switch to New Playlist mode and create & assign
      await tester.tap(find.text('New Playlist'));
      await tester.pumpAndSettle();

      final inputFinder = find.descendant(
        of: find.byType(LyraInput),
        matching: find.byType(EditableText),
      );
      await tester.enterText(inputFinder.last, 'Late Night Mix');
      await tester.pumpAndSettle();

      await tester.tap(find.text('Create & Add'));
      await tester.pumpAndSettle();

      // 1. Appears in Sidebar immediately
      expect(
        find.descendant(
          of: find.byType(LyraSidebar),
          matching: find.text('Late Night Mix'),
        ),
        findsOneWidget,
      );

      // 2. Appears in PlayerBar's Add to Playlist dialog when reopened
      await tester.tap(find.byTooltip('Add to Playlist'));
      await tester.pumpAndSettle();
      expect(find.text('Late Night Mix'), findsWidgets);
      // Dismiss dialog
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // 3. Appears in PlaylistsView
      await tester.tap(
        find.descendant(
          of: find.byType(LyraSidebar),
          matching: find.text('Playlists'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PlaylistsView), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(PlaylistsView),
          matching: find.text('Late Night Mix'),
        ),
        findsOneWidget,
      );

      // 4. Opening the playlist shows the assigned track
      await tester.tap(
        find.descendant(
          of: find.byType(PlaylistsView),
          matching: find.text('Late Night Mix'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PlaylistDetailView), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(PlaylistDetailView),
          matching: find.text(trackTitle),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Creating and assigning a new Work via AssignWorkDialog updates WorksView and WorkDetailView immediately',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_buildShell());
      await tester.pumpAndSettle();

      const trackTitle = 'Hotel California (Live on MTV 1994)';
      final trackFinder = find.text(trackTitle).first;
      expect(trackFinder, findsOneWidget);

      // Right-click track to open context menu -> Assign Work...
      await tester.tap(trackFinder, buttons: kSecondaryButton);
      await tester.pumpAndSettle();

      final assignWorkMenuItem = find.text('Assign Work...');
      expect(assignWorkMenuItem, findsOneWidget);
      await tester.tap(assignWorkMenuItem);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('assign_work_dialog')), findsOneWidget);

      // Enter a brand new work title and click Create & Assign
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('assign_work_search_input')),
          matching: find.byType(EditableText),
        ),
        'Nocturne in E-flat',
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('assign_work_create_inline_button')).first,
      );
      await tester.pumpAndSettle();

      // Dialog should close
      expect(find.byKey(const Key('assign_work_dialog')), findsNothing);

      // Navigate to Works tab
      await tester.tap(
        find.descendant(
          of: find.byType(LyraSidebar),
          matching: find.text('Works'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(WorksView), findsOneWidget);

      // Newly created Work must be visible in WorksView
      final newWorkFinder = find.descendant(
        of: find.byType(WorksView),
        matching: find.text('Nocturne in E-flat'),
      );
      expect(newWorkFinder, findsOneWidget);

      // Opening the Work must display the assigned track
      await tester.tap(newWorkFinder);
      await tester.pumpAndSettle();
      expect(find.byType(WorkDetailView), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(WorkDetailView),
          matching: find.text(trackTitle),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Add to Playlist dialog shows all playlists even when global search filters playlists out, and newly created playlist syncs',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_buildShell());
      await tester.pumpAndSettle();

      const trackTitle = 'Hotel California (Live on MTV 1994)';
      await tester.tap(find.text(trackTitle).first);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text(trackTitle).first);
      await tester.pumpAndSettle();

      // Enter a search query matching the track but not any playlist title
      final searchInput = find.descendant(
        of: find.byType(LyraInput).first,
        matching: find.byType(EditableText),
      );
      await tester.enterText(searchInput, 'Hotel California');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();

      // Open Add to Playlist from PlayerBar
      await tester.tap(find.byTooltip('Add to Playlist'));
      await tester.pumpAndSettle();

      // Existing playlists from catalog should still be shown (not empty state)
      expect(
        find.text('No playlists available. Create a playlist first.'),
        findsNothing,
      );

      // Create a new playlist from the dialog while search is active
      await tester.tap(find.text('New Playlist'));
      await tester.pumpAndSettle();

      final dialogInput = find.descendant(
        of: find.byType(LyraInput).last,
        matching: find.byType(EditableText),
      );
      await tester.enterText(dialogInput, 'Filtered Session');
      await tester.pumpAndSettle();

      await tester.tap(find.text('Create & Add'));
      await tester.pumpAndSettle();

      // Appears in Sidebar immediately
      expect(
        find.descendant(
          of: find.byType(LyraSidebar),
          matching: find.text('Filtered Session'),
        ),
        findsOneWidget,
      );

      // Navigate to PlaylistsView while search is still active: filtered out
      await tester.tap(
        find.descendant(
          of: find.byType(LyraSidebar),
          matching: find.text('Playlists'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(PlaylistsView),
          matching: find.text('Filtered Session'),
        ),
        findsNothing,
      );

      // Clear search query -> Filtered Session appears in PlaylistsView
      await tester.enterText(searchInput, '');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(PlaylistsView),
          matching: find.text('Filtered Session'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Creating a work from AudioInspectorDrawer AssignWorkDialog updates WorksView even when updateTrackWork fails',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _buildShell(service: _FailingTrackWorkLinkService()),
      );
      await tester.pumpAndSettle();

      const trackTitle = 'Hotel California (Live on MTV 1994)';
      await tester.tap(find.text(trackTitle).first);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text(trackTitle).first);
      await tester.pumpAndSettle();

      // Open AudioInspectorDrawer via PlayerBar inspect button
      final playerBarInspectBtn = find.descendant(
        of: find.byType(LyraPlayerBar),
        matching: find.byIcon(LucideIcons.fileSearch),
      );
      await tester.tap(playerBarInspectBtn);
      await tester.pumpAndSettle();

      // Open AssignWorkDialog from Inspector drawer
      final assignBtn = find.byKey(const Key('inspector_work_badge'));
      await tester.ensureVisible(assignBtn.first);
      await tester.tap(assignBtn.first);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('assign_work_dialog')), findsOneWidget);

      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('assign_work_search_input')),
          matching: find.byType(EditableText),
        ),
        'Inspector Fallback Work',
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('assign_work_create_inline_button')).first,
      );
      await tester.pumpAndSettle();

      // updateTrackWork threw, so dialog stays open with error
      expect(find.byKey(const Key('assign_work_error_text')), findsOneWidget);

      // Close dialog
      await tester.tap(
        find.byKey(const Key('assign_work_cancel_button')).first,
      );
      await tester.pumpAndSettle();

      // Navigate to WorksView: newly created work must still be present
      await tester.tap(
        find.descendant(
          of: find.byType(LyraSidebar),
          matching: find.text('Works'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(WorksView),
          matching: find.text('Inspector Fallback Work'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Delayed getWorks() refresh in _handleTrackUpdated does not resurrect a work deleted in the meantime',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final service = _StaleWorkRefreshService();
      await tester.pumpWidget(_buildShell(service: service));
      await tester.pumpAndSettle();

      final initialWorks = await service.getWorks();
      expect(initialWorks, isNotEmpty);
      final workToDelete = initialWorks.first;

      // Create a work directly in backend (not yet in AppShell._catalogWorks)
      final newWork = await service.createWork(title: 'Race Condition Work');
      final tracks = await service.getTracks();
      final targetTrack = tracks.first;
      final updatedTrack = await service.updateTrackWork(
        targetTrack.id,
        newWork.id,
      );

      // Arm a delayed getWorks() refresh that will resolve with a stale snapshot
      // still containing workToDelete.
      service.pendingRefresh = Completer<List<Work>>();
      final staleWorks = [...initialWorks, newWork];

      // Trigger AppShell._handleTrackUpdated via inspector callback by opening
      // Inspector and saving, OR directly via AppShellState? Better: trigger via
      // AssignWorkDialog? No, AssignWorkDialog calls onWorkCreated first.
      // Instead, trigger via NowPlaying / Inspector where track workId is updated
      // to an already-created backend work via AssignWorkDialog selecting existing work.
      // Wait: if we open AssignWorkDialog when newWork is in backend (fetched by dialog),
      // selecting newWork and clicking Assign calls onWorkChanged -> _handleTrackUpdated
      // WITHOUT calling onWorkCreated! That exercises isMissingCatalogWork directly!
      await tester.tap(
        find.text(targetTrack.displayTitle).first,
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Assign Work...'));
      await tester.pump();
      await tester.pump();

      // Let AssignWorkDialog's own getWorks() complete with staleWorks
      service.pendingRefresh!.complete(staleWorks);
      await tester.pumpAndSettle();

      // Re-arm pendingRefresh for _handleTrackUpdated's background getWorks()
      service.pendingRefresh = Completer<List<Work>>();

      // Filter to newWork so it is visible in the dialog list, select it, and click Assign Work
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('assign_work_search_input')),
          matching: find.byType(EditableText),
        ),
        newWork.title,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('assign_work_row_${newWork.id}')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('assign_work_confirm_button')).first,
      );
      await tester.pumpAndSettle();

      // Navigate to WorksView and delete workToDelete BEFORE stale refresh resolves
      await tester.tap(
        find.descendant(
          of: find.byType(LyraSidebar),
          matching: find.text('Works'),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(WorksView),
          matching: find.text(newWork.title),
        ),
        findsOneWidget,
      );

      await tester.tap(
        find.descendant(
          of: find.byType(WorksView),
          matching: find.text(workToDelete.title),
        ),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete...'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete Work').last);
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(WorksView),
          matching: find.text(workToDelete.title),
        ),
        findsNothing,
      );

      // Now resolve the stale getWorks() snapshot that still contains workToDelete
      service.pendingRefresh!.complete(staleWorks);
      await tester.pumpAndSettle();

      // workToDelete must NOT be resurrected, and newWork must remain visible!
      expect(
        find.descendant(
          of: find.byType(WorksView),
          matching: find.text(workToDelete.title),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(WorksView),
          matching: find.text(newWork.title),
        ),
        findsOneWidget,
      );
      expect(updatedTrack.workId, newWork.id);
    },
  );

  testWidgets(
    'Partial batch failure in Add to Playlist commits succeeded track and avoids duplicate re-send on retry',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final service = _PartialBatchPlaylistService();
      final emptyPl = await service.createPlaylist(title: 'Batch Target');
      await tester.pumpWidget(_buildShell(service: service));
      await tester.pumpAndSettle();

      final tracks = await service.getTracks();
      expect(tracks.length, greaterThanOrEqualTo(2));
      final track1 = tracks[0];
      final track2 = tracks[1];
      service.failingTrackId = track2.id;

      // Select track1 and Ctrl+click track2 for multi-selection
      await tester.tap(find.text(track1.displayTitle).first);
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.tap(find.text(track2.displayTitle).first);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      // Open batch Add to Playlist via BatchActionToolbar
      await tester.tap(find.byTooltip('Add to Playlist').first);
      await tester.pumpAndSettle();

      // Tap 'Batch Target' playlist -> track1 succeeds, track2 fails
      await tester.tap(find.text(emptyPl.title).last);
      await tester.pumpAndSettle();

      expect(find.textContaining('Failed to add to playlist:'), findsOneWidget);
      expect(service.addCalls, [track1.id, track2.id]);

      // Retry tapping 'Batch Target' -> only track2 should be sent (not track1 again!)
      await tester.tap(find.text(emptyPl.title).last);
      await tester.pumpAndSettle();

      expect(find.text('Add to Playlist'), findsNothing);
      expect(service.addCalls, [track1.id, track2.id, track2.id]);
    },
  );

  testWidgets(
    'Add to Playlist dialog shows error message and stays open when createPlaylist fails',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _buildShell(service: _FailingCreatePlaylistService()),
      );
      await tester.pumpAndSettle();

      const trackTitle = 'Hotel California (Live on MTV 1994)';
      await tester.tap(find.text(trackTitle).first);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text(trackTitle).first);
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Add to Playlist'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New Playlist'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Create & Add'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Failed to create playlist:'), findsOneWidget);
      expect(find.text('Create & Add'), findsOneWidget);
    },
  );

  testWidgets(
    'Delayed getWorks() refresh in _handleTrackUpdated does not revert a concurrent rename of the same work',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final service = _StaleWorkRefreshService();
      await tester.pumpWidget(_buildShell(service: service));
      await tester.pumpAndSettle();

      final initialWorks = await service.getWorks();
      final newWork = await service.createWork(title: 'Original Work Name');
      final tracks = await service.getTracks();
      final targetTrack = tracks.first;

      service.pendingRefresh = Completer<List<Work>>();
      final staleWorks = [...initialWorks, newWork];

      await tester.tap(
        find.text(targetTrack.displayTitle).first,
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Assign Work...'));
      await tester.pump();
      await tester.pump();

      service.pendingRefresh!.complete(staleWorks);
      await tester.pumpAndSettle();

      // Re-arm for _handleTrackUpdated's background getWorks()
      service.pendingRefresh = Completer<List<Work>>();

      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('assign_work_search_input')),
          matching: find.byType(EditableText),
        ),
        newWork.title,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('assign_work_row_${newWork.id}')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('assign_work_confirm_button')).first,
      );
      await tester.pumpAndSettle();

      // Navigate to WorksView and rename newWork BEFORE stale refresh resolves
      await tester.tap(
        find.descendant(
          of: find.byType(LyraSidebar),
          matching: find.text('Works'),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.descendant(
          of: find.byType(WorksView),
          matching: find.text('Original Work Name'),
        ),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename...'));
      await tester.pumpAndSettle();

      final editInputs = find.descendant(
        of: find.byType(LyraInput),
        matching: find.byType(EditableText),
      );
      await tester.enterText(editInputs.last, 'Renamed Work Name');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save Changes').last);
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(WorksView),
          matching: find.text('Renamed Work Name'),
        ),
        findsOneWidget,
      );

      // Now complete stale getWorks() snapshot containing 'Original Work Name'
      service.pendingRefresh!.complete(staleWorks);
      await tester.pumpAndSettle();

      // Renamed title must be preserved and NOT reverted to stale title
      expect(
        find.descendant(
          of: find.byType(WorksView),
          matching: find.text('Renamed Work Name'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(WorksView),
          matching: find.text('Original Work Name'),
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'Surfaces error toast when background getWorks() refresh fails without optimistic work title',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final service = _UnlabeledWorkRefreshFailureService();
      await tester.pumpWidget(_buildShell(service: service));
      await tester.pumpAndSettle();

      final newWork = await service.createWork(title: 'Unlabeled Backend Work');
      final tracks = await service.getTracks();
      final targetTrack = tracks.first;

      await tester.tap(
        find.text(targetTrack.displayTitle).first,
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Assign Work...'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('assign_work_search_input')),
          matching: find.byType(EditableText),
        ),
        newWork.title,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('assign_work_row_${newWork.id}')));
      await tester.pumpAndSettle();

      // Arm getWorks() failure for _handleTrackUpdated's background refresh
      service.failNextGetWorks = true;
      await tester.tap(
        find.byKey(const Key('assign_work_confirm_button')).first,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Failed to refresh works'), findsOneWidget);
      await tester.pumpAndSettle();
    },
  );
}
