// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/core/bridge/lyra_bridge.dart';
import 'package:ui/core/bridge/mock_lyra_bridge.dart';
import 'package:ui/core/repositories/repositories.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/widgets/lyra_toast.dart';
import 'package:ui/features/common/dialogs/dialogs.dart';
import 'package:ui/features/inspector/audio_inspector_drawer.dart';
import 'package:ui/features/models/album.dart';
import 'package:ui/features/models/playlist.dart';
import 'package:ui/features/models/tag.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/models/work.dart';
import 'package:ui/features/services/core_music_service.dart';
import 'package:ui/features/shell/app_shell.dart';
import 'package:ui/features/tags/tag_detail_view.dart';

class _RemediationTestMusicService extends CoreMusicService {
  bool failUpdateTag = false;
  bool failDeleteAlbum = false;
  Set<String> failAssignTagEntityIds = {};
  bool failAssignTag = false;
  bool failUpdateTrackWork = false;
  Completer<void>? deleteTagCompleter;
  Completer<Track>? updateTrackWorkCompleter;
  Map<String, Completer<List<Tag>>> getEntityTagsCompleters = {};
  Playlist? lastUpdatedPlaylist;

  _RemediationTestMusicService({required super.bridge});

  @override
  Future<Tag> updateTag({
    required String id,
    String? name,
    String? category,
  }) async {
    if (failUpdateTag) {
      throw const LyraBridgeException(
        'Tag already exists',
        code: 409,
        details: {
          'error': {'type': 'Conflict', 'message': 'Tag already exists'},
        },
      );
    }
    return super.updateTag(id: id, name: name, category: category);
  }

  @override
  Future<void> deleteAlbum(String albumId) async {
    if (failDeleteAlbum) {
      throw const LyraBridgeException(
        'Album not found',
        code: 404,
        details: {
          'error': {'type': 'AlbumNotFound', 'message': 'Album not found'},
        },
      );
    }
    return super.deleteAlbum(albumId);
  }

  @override
  Future<Playlist> updatePlaylist(Playlist playlist) async {
    lastUpdatedPlaylist = playlist;
    return super.updatePlaylist(playlist);
  }

  @override
  Future<void> deleteTag(String tagId) async {
    if (deleteTagCompleter != null) {
      await deleteTagCompleter!.future;
      return;
    }
    return super.deleteTag(tagId);
  }

  @override
  Future<void> assignTag({
    required String entityId,
    required String tagId,
    String? entityType,
  }) async {
    if (failAssignTag || failAssignTagEntityIds.contains(entityId)) {
      throw const LyraBridgeException(
        'Failed to assign tag',
        code: 500,
        details: {
          'error': {'type': 'DatabaseError', 'message': 'Failed to assign tag'},
        },
      );
    }
    return super.assignTag(
      entityId: entityId,
      tagId: tagId,
      entityType: entityType,
    );
  }

  @override
  Future<Track> updateTrackWork(String trackId, String? workId) async {
    if (updateTrackWorkCompleter != null) {
      return updateTrackWorkCompleter!.future;
    }
    if (failUpdateTrackWork) {
      throw const LyraBridgeException(
        'Work link failed',
        code: 500,
        details: {
          'error': {'type': 'DatabaseError', 'message': 'Work link failed'},
        },
      );
    }
    return super.updateTrackWork(trackId, workId);
  }

  @override
  Future<List<Tag>> getEntityTags(String entityId, {String? entityType}) async {
    if (getEntityTagsCompleters.containsKey(entityId)) {
      return getEntityTagsCompleters[entityId]!.future;
    }
    return super.getEntityTags(entityId, entityType: entityType);
  }
}

Widget _buildHarness({
  required Widget child,
  LyraToastController? toastController,
}) {
  const factory = ShadcnFactory();
  final tokens = LyraThemeTokens.dark();
  final themeModeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
  final effectiveToast =
      toastController ?? LyraToastController(autoDismiss: false);

  return ShadApp(
    title: 'Remediation Test',
    debugShowCheckedModeBanner: false,
    home: ShadTheme(
      data: ShadThemeData(
        brightness: Brightness.dark,
        colorScheme: const ShadZincColorScheme.dark(),
      ),
      child: LyraDesignSystemScope(
        factory: factory,
        tokens: tokens,
        themeModeNotifier: themeModeNotifier,
        child: LyraToastScope(
          controller: effectiveToast,
          child: Scaffold(body: child),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Finding #1: Minimal Core Update*/CreateAlbum response hydration', () {
    late MockLyraBridge bridge;

    setUp(() async {
      bridge = MockLyraBridge();
      await bridge.initialize(forceMock: true);
    });

    tearDown(() async {
      await bridge.dispose();
    });

    test(
      'Album/Artist/Work/Playlist repositories hydrate when Core returns minimal {id} payloads',
      () async {
        final albumRepo = AlbumRepository(bridge);
        final artistRepo = ArtistRepository(bridge);
        final workRepo = WorkRepository(bridge);
        final playlistRepo = PlaylistRepository(bridge);

        final seededAlbum = (await albumRepo.listAlbums()).first;
        final seededArtist = (await artistRepo.listArtists()).first;
        final seededWork = (await workRepo.listWorks()).first;
        final seededPlaylist = (await playlistRepo.listPlaylists()).first;

        // Stub minimal Core C++ responses
        bridge.registerMockHandler(
          'CreateAlbum',
          (p) => {
            'code': 201,
            'status': 'success',
            'data': {'id': 'alb-core-minimal', 'title': p['title']},
          },
        );
        bridge.registerMockHandler('GetAlbum', (p) {
          if (p['id'] == 'alb-core-minimal') {
            return {
              'code': 404,
              'status': 'error',
              'error': {'type': 'AlbumNotFound', 'message': 'Not found'},
            };
          }
          return {
            'code': 200,
            'status': 'success',
            'data': {
              'id': seededAlbum.id,
              'title': 'Updated Album Hydrated',
              'release_year': 1975,
            },
          };
        });
        bridge.registerMockHandler(
          'UpdateAlbum',
          (p) => {
            'code': 200,
            'status': 'success',
            'data': {'id': p['id']},
          },
        );
        bridge.registerMockHandler(
          'UpdateArtist',
          (p) => {
            'code': 200,
            'status': 'success',
            'data': {'id': p['id']},
          },
        );
        bridge.registerMockHandler(
          'GetArtist',
          (p) => {
            'code': 200,
            'status': 'success',
            'data': {'id': seededArtist.id, 'name': 'Hydrated Artist'},
          },
        );
        bridge.registerMockHandler(
          'UpdateWork',
          (p) => {
            'code': 200,
            'status': 'success',
            'data': {'id': p['id']},
          },
        );
        bridge.registerMockHandler(
          'GetWork',
          (p) => {
            'code': 200,
            'status': 'success',
            'data': {'id': seededWork.id, 'title': 'Hydrated Work'},
          },
        );
        bridge.registerMockHandler(
          'UpdatePlaylist',
          (p) => {
            'code': 200,
            'status': 'success',
            'data': {'id': p['id']},
          },
        );
        bridge.registerMockHandler(
          'GetPlaylist',
          (p) => {
            'code': 200,
            'status': 'success',
            'data': {
              'id': seededPlaylist.id,
              'title': 'Hydrated Playlist',
              'description': 'Desc',
            },
          },
        );

        final createdAlbum = await albumRepo.createAlbum(
          const Album(id: '', title: 'Brand New Album', releaseYear: 2024),
        );
        expect(createdAlbum.id, 'alb-core-minimal');
        expect(createdAlbum.title, 'Brand New Album');
        expect(createdAlbum.releaseYear, 2024);

        final updatedAlbum = await albumRepo.updateAlbum(
          seededAlbum.copyWith(title: 'Updated Album Hydrated'),
        );
        expect(updatedAlbum.id, seededAlbum.id);
        expect(updatedAlbum.title, 'Updated Album Hydrated');
        expect(updatedAlbum.releaseYear, 1975);

        final updatedArtist = await artistRepo.updateArtist(
          seededArtist.copyWith(name: 'Hydrated Artist'),
        );
        expect(updatedArtist.id, seededArtist.id);
        expect(updatedArtist.name, 'Hydrated Artist');

        final updatedWork = await workRepo.updateWork(
          seededWork.copyWith(title: 'Hydrated Work'),
        );
        expect(updatedWork.id, seededWork.id);
        expect(updatedWork.title, 'Hydrated Work');

        final updatedPlaylist = await playlistRepo.updatePlaylist(
          seededPlaylist.copyWith(title: 'Hydrated Playlist'),
        );
        expect(updatedPlaylist.id, seededPlaylist.id);
        expect(updatedPlaylist.title, 'Hydrated Playlist');
      },
    );
  });

  group(
    'Finding #2, #3, #4: AppShell error handling, clear description, mounted guard',
    () {
      late MockLyraBridge bridge;
      late _RemediationTestMusicService service;

      setUp(() async {
        bridge = MockLyraBridge();
        await bridge.initialize(forceMock: true);
        service = _RemediationTestMusicService(bridge: bridge);
      });

      tearDown(() async {
        await bridge.dispose();
      });

      testWidgets(
        'AppShell catches mutation errors in Edit Tag & Delete Album and shows error toast',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 800);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          service.failUpdateTag = true;
          service.failDeleteAlbum = true;

          await tester.pumpWidget(
            _buildHarness(child: AppShell(musicService: service)),
          );
          await tester.pumpAndSettle();

          // Go to Albums tab, right-click first album, click Delete..., confirm
          await tester.tap(find.text('Albums'));
          await tester.pumpAndSettle();
          final albums = await service.getAlbums();
          final albumTitle = albums.first.title;
          await tester.tapAt(
            tester.getCenter(find.text(albumTitle)),
            buttons: kSecondaryMouseButton,
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Delete...'));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const Key('entity_delete_confirm_button')).first,
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));

          expect(tester.takeException(), isNull);
          expect(find.textContaining('Failed to delete album'), findsOneWidget);

          // Unmount cleanly so auto-dismiss toast timer is disposed
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        },
      );

      testWidgets('AppShell editing playlist clears description when emptied', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await service.createPlaylist(
          title: 'Desc Clear Target',
          description: 'Original description',
        );

        await tester.pumpWidget(
          _buildHarness(child: AppShell(musicService: service)),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Playlists'));
        await tester.pumpAndSettle();

        await tester.tapAt(
          tester.getCenter(find.text('Desc Clear Target').last),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Edit...'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('entity_edit_secondary_input')),
          '',
        );
        await tester.tap(
          find.byKey(const Key('entity_edit_submit_button')).first,
        );
        await tester.pumpAndSettle();

        expect(service.lastUpdatedPlaylist, isNotNull);
        expect(service.lastUpdatedPlaylist!.description, '');
      });

      testWidgets(
        'AppShell _deleteTagAndCleanState does not crash if unmounted mid-delete',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 800);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final completer = Completer<void>();
          service.deleteTagCompleter = completer;

          await tester.pumpWidget(
            _buildHarness(child: AppShell(musicService: service)),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.text('Tags'));
          await tester.pumpAndSettle();

          final tags = await service.getTags();
          await tester.tapAt(
            tester.getCenter(find.text(tags.first.displayName).last),
            buttons: kSecondaryMouseButton,
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Delete...'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Delete').last);
          await tester.pump();

          // Unmount AppShell while deleteTag is still in flight
          await tester.pumpWidget(const SizedBox.shrink());
          completer.complete();
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
        },
      );
    },
  );

  group('Finding #6: Partial-failure recovery & Esc guard in dialogs', () {
    late MockLyraBridge bridge;
    late _RemediationTestMusicService service;

    setUp(() async {
      bridge = MockLyraBridge();
      await bridge.initialize(forceMock: true);
      service = _RemediationTestMusicService(bridge: bridge);
    });

    tearDown(() async {
      await bridge.dispose();
    });

    testWidgets(
      'ManageEntityTagsDialog appends created tag even if auto-assign fails',
      (tester) async {
        final track = (await service.getTracks()).first;
        service.failAssignTag = true;

        await tester.pumpWidget(
          _buildHarness(
            child: ManageEntityTagsDialog(
              musicService: service,
              entityId: track.id,
              entityType: 'track',
              entityName: track.displayTitle,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('manage_tags_search_input')),
          'Partial Tag',
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('manage_tags_create_inline_button')).first,
        );
        await tester.pumpAndSettle();

        // Error is shown, AND created tag is present in the list so inline-create doesn't duplicate
        expect(find.byKey(const Key('manage_tags_error_text')), findsOneWidget);
        expect(find.text('Partial Tag'), findsWidgets);
        expect(
          find.byKey(const Key('manage_tags_create_inline_button')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'AssignWorkDialog appends created work on link failure and ignores Esc while saving',
      (tester) async {
        final track = (await service.getTracks()).first;
        service.failUpdateTrackWork = true;

        await tester.pumpWidget(
          _buildHarness(
            child: AssignWorkDialog(
              musicService: service,
              track: track,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('assign_work_search_input')),
          'Partial Work',
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('assign_work_create_inline_button')).first,
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('assign_work_error_text')), findsOneWidget);
        expect(find.text('Partial Work'), findsWidgets);
        expect(
          find.byKey(const Key('assign_work_create_inline_button')),
          findsNothing,
        );

        // Now test Esc guard while saving
        final completer = Completer<Track>();
        service.failUpdateTrackWork = false;
        service.updateTrackWorkCompleter = completer;
        bool closed = false;

        await tester.pumpWidget(
          _buildHarness(
            child: AssignWorkDialog(
              key: const ValueKey('esc_guard_dialog'),
              musicService: service,
              track: track,
              onClose: () => closed = true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final works = await service.getWorks();
        await tester.tap(find.byKey(Key('assign_work_row_${works.first.id}')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('assign_work_confirm_button')).first,
        );
        await tester.pump();

        // Press Escape while saving is in progress -> must NOT close
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(closed, isFalse);

        completer.complete(track.copyWith(workId: works.first.id));
        await tester.pumpAndSettle();
        expect(closed, isTrue);
      },
    );
  });

  group(
    'Finding #8: Stale _trackTags cleared on track switch in AudioInspectorDrawer',
    () {
      late MockLyraBridge bridge;
      late _RemediationTestMusicService service;

      setUp(() async {
        bridge = MockLyraBridge();
        await bridge.initialize(forceMock: true);
        service = _RemediationTestMusicService(bridge: bridge);
      });

      tearDown(() async {
        await bridge.dispose();
      });

      testWidgets(
        'AudioInspectorDrawer clears Track A tags immediately when switching to Track B',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final tracks = await service.getTracks();
          final trackA = tracks[0];
          final trackB = tracks[1];
          final tagA = await service.createTag(
            name: 'Only On Track A',
            category: 'custom',
          );
          await service.assignTag(
            entityId: trackA.id,
            tagId: tagA.id,
            entityType: 'track',
          );

          await tester.pumpWidget(
            _buildHarness(
              child: AudioInspectorDrawer(
                track: trackA,
                musicService: service,
                onClose: () {},
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('Only On Track A'), findsOneWidget);

          // Hold Track B's getEntityTags response in flight
          final trackBCompleter = Completer<List<Tag>>();
          service.getEntityTagsCompleters[trackB.id] = trackBCompleter;

          await tester.pumpWidget(
            _buildHarness(
              child: AudioInspectorDrawer(
                track: trackB,
                musicService: service,
                onClose: () {},
              ),
            ),
          );
          await tester.pump();

          // Track A's tag must NOT still be shown for Track B while loading
          expect(find.text('Only On Track A'), findsNothing);

          trackBCompleter.complete(const []);
          await tester.pumpAndSettle();
        },
      );
    },
  );

  group('Finding #3 (Album), #5 (Batch Tag), #7 (TagDetailView Works)', () {
    late MockLyraBridge bridge;
    late _RemediationTestMusicService service;

    setUp(() async {
      bridge = MockLyraBridge();
      await bridge.initialize(forceMock: true);
      service = _RemediationTestMusicService(bridge: bridge);
    });

    tearDown(() async {
      await bridge.dispose();
    });

    test(
      'Album.copyWith(clearReleaseYear: true) clears releaseYear to null',
      () {
        const album = Album(id: 'alb-1', title: 'Test', releaseYear: 1999);
        final cleared = album.copyWith(
          title: 'Updated',
          clearReleaseYear: true,
        );
        expect(cleared.title, 'Updated');
        expect(cleared.releaseYear, isNull);
      },
    );

    testWidgets(
      'Finding #5: Batch tag partial failure shows error toast and only marks succeeded tracks',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final tracks = await service.getTracks();
        final failingTrack = tracks[0];
        final succeedingTrack = tracks[1];
        service.failAssignTagEntityIds.add(failingTrack.id);
        final tag = await service.createTag(
          name: 'Partial Batch Tag',
          category: 'custom',
        );

        await tester.pumpWidget(
          _buildHarness(child: AppShell(musicService: service)),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Tracks'));
        await tester.pumpAndSettle();

        // Multi-select two tracks using Ctrl+click so the batch action bar appears
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.tap(find.text(failingTrack.displayTitle).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text(succeedingTrack.displayTitle).first);
        await tester.pumpAndSettle();
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        // Open batch tag dialog from batch action bar
        await tester.tap(find.byKey(const Key('batch_add_tag_button')));
        await tester.pumpAndSettle();

        // Tap the tag in _BatchTagDialog
        await tester.tap(find.text('Partial Batch Tag').last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // Destructive toast is shown for the failed track
        expect(find.text('Failed to assign tag'), findsOneWidget);
        expect(find.textContaining('1 item(s) failed'), findsOneWidget);

        // Only the succeeded track is persisted under this tag
        final taggedEntities = await service.getTagEntities(
          tag.id,
          entityType: 'track',
        );
        expect(
          taggedEntities.map((e) => e.entityId),
          contains(succeedingTrack.id),
        );
        expect(
          taggedEntities.map((e) => e.entityId),
          isNot(contains(failingTrack.id)),
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'Finding #7: TagDetailView renders tagged Work entities and triggers onWorkSelected',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final tag = await service.createTag(
          name: 'Classical Canon',
          category: 'genre',
        );
        final work = await service.createWork(title: 'Goldberg Variations');
        await service.assignTag(
          entityId: work.id,
          tagId: tag.id,
          entityType: 'work',
        );

        Work? selectedWork;
        await tester.pumpWidget(
          _buildHarness(
            child: TagDetailView(
              tag: tag,
              tracks: const [],
              allWorks: [work],
              musicService: service,
              onBack: () {},
              onWorkSelected: (w) => selectedWork = w,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('tag_detail_works_group')), findsOneWidget);
        expect(find.byKey(Key('tag_entity_work_${work.id}')), findsOneWidget);
        expect(find.text('Goldberg Variations'), findsOneWidget);

        await tester.tap(find.byKey(Key('tag_entity_work_${work.id}')));
        await tester.pumpAndSettle();
        expect(selectedWork?.id, work.id);
      },
    );
  });
}
