// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/core/bridge/lyra_bridge.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/widgets/lyra_toast.dart';
import 'package:ui/features/albums/album_detail_view.dart';
import 'package:ui/features/albums/albums_view.dart';
import 'package:ui/features/artists/artists_view.dart';
import 'package:ui/features/common/context_menu_coordinator.dart';
import 'package:ui/features/common/entity_context_menu.dart';
import 'package:ui/features/inspector/audio_inspector_drawer.dart';
import 'package:ui/features/models/album.dart';
import 'package:ui/features/models/artist.dart';
import 'package:ui/features/models/playlist.dart';
import 'package:ui/features/models/tag.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/models/work.dart';
import 'package:ui/features/playlists/playlists_view.dart';
import 'package:ui/features/services/core_music_service.dart';
import 'package:ui/features/tags/tag_detail_view.dart';
import 'package:ui/features/tags/tags_view.dart';
import 'package:ui/features/tracks/tracks_view.dart';
import 'package:ui/features/works/works_view.dart';

import 'helpers/stub_lyra_bridge.dart';

StubLyraBridge _createPhase3StubBridge() {
  final bridge = StubLyraBridge.permissive();
  final albums = <Map<String, dynamic>>[
    {
      'id': 'alb-001',
      'title': 'Kind of Blue',
      'artist_name': 'Miles Davis',
      'release_year': 1959,
    },
  ];
  final artists = <Map<String, dynamic>>[
    {'id': 'art-001', 'name': 'Miles Davis'},
  ];
  final playlists = <Map<String, dynamic>>[
    {
      'id': 'pl-001',
      'title': 'Reference Picks',
      'description': 'Studio masters',
    },
  ];
  final works = <Map<String, dynamic>>[
    {'id': 'wrk-001', 'title': 'So What'},
    {'id': 'wrk-002', 'title': 'Hotel California'},
  ];
  final tracks = <Map<String, dynamic>>[
    {
      'id': 'trk-001',
      'pcm_hash': 'pcm-001',
      'title': 'So What',
      'artist_name': 'Miles Davis',
      'album_title': 'Kind of Blue',
      'work_id': 'wrk-002',
      'work_title': 'Hotel California',
    },
  ];
  final tags = <Map<String, dynamic>>[];
  final tagLinks = <({String tagId, String entityId, String entityType})>[];
  var nextTagId = 1;

  Map<String, dynamic> ok(Object? data, {int code = 200}) => {
    'code': code,
    'status': 'success',
    'data': data,
  };
  Map<String, dynamic> page(List<Map<String, dynamic>> items) => ok({
    'items': items.map((e) => Map<String, dynamic>.from(e)).toList(),
    'total_count': items.length,
    'offset': 0,
    'limit': 50,
  });

  bridge.onCommands({
    'ListAlbums': (_) => page(albums),
    'ListArtists': (_) => page(artists),
    'ListPlaylists': (_) => page(playlists),
    'ListWorks': (_) => page(works),
    'ListTracks': (_) => page(tracks),
    'tag.list': (_) => page(tags),
    'tag.create': (p) {
      final tag = <String, dynamic>{
        'id': 'tag-${nextTagId++}',
        'name': p['name']?.toString() ?? '',
        'category': p['category']?.toString() ?? 'general',
      };
      tags.add(tag);
      return ok(Map<String, dynamic>.from(tag), code: 201);
    },
    'tag.assign': (p) {
      final tagId = p['tag_id']?.toString() ?? '';
      final entityId = p['entity_id']?.toString() ?? '';
      final entityType = p['entity_type']?.toString() ?? 'track';
      tagLinks.removeWhere(
        (l) =>
            l.tagId == tagId &&
            l.entityId == entityId &&
            l.entityType == entityType,
      );
      tagLinks.add((tagId: tagId, entityId: entityId, entityType: entityType));
      return ok(<String, dynamic>{});
    },
    'tag.remove': (p) {
      final tagId = p['tag_id']?.toString() ?? '';
      final entityId = p['entity_id']?.toString() ?? '';
      final entityType = p['entity_type']?.toString();
      tagLinks.removeWhere(
        (l) =>
            l.tagId == tagId &&
            l.entityId == entityId &&
            (entityType == null ||
                entityType.isEmpty ||
                l.entityType == entityType),
      );
      return ok(<String, dynamic>{});
    },
    'tag.get_entity_tags': (p) {
      final entityId = p['entity_id']?.toString() ?? '';
      final entityType = p['entity_type']?.toString();
      final matchedIds = tagLinks
          .where(
            (l) =>
                l.entityId == entityId &&
                (entityType == null ||
                    entityType.isEmpty ||
                    l.entityType == entityType),
          )
          .map((l) => l.tagId)
          .toSet();
      return ok(
        tags
            .where((t) => matchedIds.contains(t['id']))
            .map((t) => Map<String, dynamic>.from(t))
            .toList(),
      );
    },
    'tag.get_entities': (p) {
      final tagId = p['tag_id']?.toString() ?? '';
      final entityType = p['entity_type']?.toString();
      return ok(
        tagLinks
            .where(
              (l) =>
                  l.tagId == tagId &&
                  (entityType == null ||
                      entityType.isEmpty ||
                      l.entityType == entityType),
            )
            .map((l) => {'entity_id': l.entityId, 'entity_type': l.entityType})
            .toList(),
      );
    },
    'UpdateTrack': (p) {
      final id = p['id']?.toString() ?? '';
      final idx = tracks.indexWhere((t) => t['id'] == id);
      if (idx == -1) {
        throw const LyraBridgeException('Track not found', code: 404);
      }
      final updated = Map<String, dynamic>.from(tracks[idx]);
      if (p.containsKey('work_id')) {
        final workId = p['work_id']?.toString();
        updated['work_id'] = (workId == null || workId.isEmpty) ? null : workId;
        final work = works.where((w) => w['id'] == workId).firstOrNull;
        updated['work_title'] = work?['title'];
      }
      tracks[idx] = updated;
      return ok(Map<String, dynamic>.from(updated));
    },
  });
  return bridge;
}

Widget _buildTestApp({
  required Widget child,
  LyraToastController? toastController,
}) {
  const factory = ShadcnFactory();
  final tokens = LyraThemeTokens.dark();
  final themeModeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
  final effectiveToastController =
      toastController ?? LyraToastController(autoDismiss: false);

  return ShadApp(
    title: 'Phase 3 CRUD UI Test',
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
          controller: effectiveToastController,
          child: Scaffold(body: child),
        ),
      ),
    ),
  );
}

Future<void> _rightClick(WidgetTester tester, Finder finder) async {
  final center = tester.getCenter(finder);
  await tester.tapAt(center, buttons: kSecondaryMouseButton);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  String? copiedClipboardText;

  setUp(() {
    copiedClipboardText = null;
    LyraContextMenuCoordinator.resetForTesting();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            final args = call.arguments as Map?;
            copiedClipboardText = args?['text']?.toString();
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    LyraContextMenuCoordinator.resetForTesting();
  });

  group('Phase 3 Right-Click Context Menus & Copy Hash', () {
    testWidgets(
      'PlaylistsView right-click opens menu without navigation and copies hash',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        bool navigated = false;
        Playlist? managedTagsFor;
        Playlist? editedPlaylist;
        Playlist? deletedPlaylist;
        final playlist = const Playlist(
          id: 'pl-12345678-abcd-ef00',
          title: 'Midnight Vinyl',
          description: 'Warm analog masters',
        );

        await tester.pumpWidget(
          _buildTestApp(
            child: PlaylistsView(
              playlists: [playlist],
              onPlaylistSelected: (_) => navigated = true,
              onPlayNextPlaylist: (_) {},
              onAddToQueuePlaylist: (_) {},
              onManageTags: (p) => managedTagsFor = p,
              onEditPlaylist: (p) => editedPlaylist = p,
              onDeletePlaylist: (p) => deletedPlaylist = p,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await _rightClick(tester, find.text('Midnight Vinyl'));
        expect(navigated, isFalse);
        expect(find.text('Manage Tags...'), findsOneWidget);
        expect(
          find.text('Copy Hash (${shortEntityHash(playlist.id)})'),
          findsOneWidget,
        );
        expect(find.text('Edit...'), findsOneWidget);
        expect(find.text('Delete...'), findsOneWidget);

        // Copy Hash
        await tester.tap(
          find.text('Copy Hash (${shortEntityHash(playlist.id)})'),
        );
        await tester.pumpAndSettle();
        expect(copiedClipboardText, playlist.id);

        // Manage Tags
        await _rightClick(tester, find.text('Midnight Vinyl'));
        await tester.tap(find.text('Manage Tags...'));
        await tester.pumpAndSettle();
        expect(managedTagsFor, playlist);

        // Edit
        await _rightClick(tester, find.text('Midnight Vinyl'));
        await tester.tap(find.text('Edit...'));
        await tester.pumpAndSettle();
        expect(editedPlaylist, playlist);

        // Delete
        await _rightClick(tester, find.text('Midnight Vinyl'));
        await tester.tap(find.text('Delete...'));
        await tester.pumpAndSettle();
        expect(deletedPlaylist, playlist);
      },
    );

    testWidgets(
      'ArtistsView right-click opens menu without navigation and invokes Rename/Delete',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        bool navigated = false;
        Artist? renamedArtist;
        Artist? deletedArtist;
        const artist = Artist(id: 'art-87654321-0000', name: 'Miles Davis');

        await tester.pumpWidget(
          _buildTestApp(
            child: ArtistsView(
              artists: const [artist],
              onArtistSelected: (_) => navigated = true,
              onPlayNextArtist: (_) {},
              onAddToQueueArtist: (_) {},
              onManageTags: (_) {},
              onRenameArtist: (a) => renamedArtist = a,
              onDeleteArtist: (a) => deletedArtist = a,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await _rightClick(tester, find.text('Miles Davis'));
        expect(navigated, isFalse);
        expect(find.text('Rename...'), findsOneWidget);
        expect(find.text('Delete...'), findsOneWidget);

        await tester.tap(find.text('Rename...'));
        await tester.pumpAndSettle();
        expect(renamedArtist, artist);

        await _rightClick(tester, find.text('Miles Davis'));
        await tester.tap(find.text('Delete...'));
        await tester.pumpAndSettle();
        expect(deletedArtist, artist);
      },
    );

    testWidgets(
      'AlbumsView right-click opens menu without navigation and copies hash',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        bool navigated = false;
        Album? editedAlbum;
        const album = Album(
          id: 'alb-abcdef12-9999',
          title: 'Kind of Blue',
          artistName: 'Miles Davis',
          releaseYear: 1959,
        );

        await tester.pumpWidget(
          _buildTestApp(
            child: AlbumsView(
              albums: const [album],
              onAlbumSelected: (_) => navigated = true,
              onPlayNextAlbum: (_) {},
              onAddToQueueAlbum: (_) {},
              onManageTags: (_) {},
              onEditAlbum: (a) => editedAlbum = a,
              onDeleteAlbum: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await _rightClick(tester, find.text('Kind of Blue'));
        expect(navigated, isFalse);
        await tester.tap(find.text('Copy Hash (${shortEntityHash(album.id)})'));
        await tester.pumpAndSettle();
        expect(copiedClipboardText, album.id);

        await _rightClick(tester, find.text('Kind of Blue'));
        await tester.tap(find.text('Edit...'));
        await tester.pumpAndSettle();
        expect(editedAlbum, album);
      },
    );

    testWidgets(
      'TagsView and WorksView right-click context menus copy hash and invoke Edit/Rename/Delete',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        Tag? editedTag;
        const tag = Tag(
          id: 'tag-11223344-5566',
          name: 'Audiophile',
          category: 'quality',
        );

        await tester.pumpWidget(
          _buildTestApp(
            child: TagsView(
              tags: const [tag],
              onEditTag: (t) => editedTag = t,
              onDeleteTag: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await _rightClick(tester, find.text('Audiophile'));
        expect(
          find.text('Copy Hash (${shortEntityHash(tag.id)})'),
          findsOneWidget,
        );
        await tester.tap(find.text('Edit...'));
        await tester.pumpAndSettle();
        expect(editedTag, tag);

        Work? renamedWork;
        Work? deletedWork;
        const work = Work(
          id: 'wrk-99887766-5544',
          title: 'So What (Composition)',
        );
        await tester.pumpWidget(
          _buildTestApp(
            child: WorksView(
              works: const [work],
              onManageTags: (_) {},
              onRenameWork: (w) => renamedWork = w,
              onDeleteWork: (w) => deletedWork = w,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await _rightClick(tester, find.text('So What (Composition)'));
        await tester.tap(find.text('Rename...'));
        await tester.pumpAndSettle();
        expect(renamedWork, work);

        await _rightClick(tester, find.text('So What (Composition)'));
        await tester.tap(find.text('Delete...'));
        await tester.pumpAndSettle();
        expect(deletedWork, work);
      },
    );

    testWidgets(
      'TracksView right-click exposes Manage Tags, Assign Work, Copy Track ID, and Copy PCM Hash',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        Track? managedTrack;
        Track? assignedWorkTrack;
        const track = Track(
          id: 'trk-aabbccdd-1122',
          pcmHash: 'deadbeef1234567890abcdef',
          title: 'Blue in Green',
          artistName: 'Miles Davis',
          albumTitle: 'Kind of Blue',
        );

        await tester.pumpWidget(
          _buildTestApp(
            child: TracksView(
              tracks: const [track],
              currentTrack: null,
              isPlaying: false,
              onTrackSelected: (_) {},
              onTogglePlay: () {},
              onManageTrackTags: (t) => managedTrack = t,
              onAssignTrackWork: (t) => assignedWorkTrack = t,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await _rightClick(tester, find.text('Blue in Green'));
        expect(find.text('Manage Tags...'), findsOneWidget);
        expect(find.text('Assign Work...'), findsOneWidget);
        expect(
          find.text('Copy Track ID (${shortEntityHash(track.id)})'),
          findsOneWidget,
        );
        expect(
          find.text('Copy PCM Hash (${shortEntityHash(track.pcmHash)})'),
          findsOneWidget,
        );

        await tester.tap(
          find.text('Copy Track ID (${shortEntityHash(track.id)})'),
        );
        await tester.pumpAndSettle();
        expect(copiedClipboardText, track.id);

        await _rightClick(tester, find.text('Blue in Green'));
        await tester.tap(
          find.text('Copy PCM Hash (${shortEntityHash(track.pcmHash)})'),
        );
        await tester.pumpAndSettle();
        expect(copiedClipboardText, track.pcmHash);

        await _rightClick(tester, find.text('Blue in Green'));
        await tester.tap(find.text('Manage Tags...'));
        await tester.pumpAndSettle();
        expect(managedTrack, track);

        await _rightClick(tester, find.text('Blue in Green'));
        await tester.tap(find.text('Assign Work...'));
        await tester.pumpAndSettle();
        expect(assignedWorkTrack, track);
      },
    );
  });

  group('Phase 3 Detail Headers, Cross-Entity TagDetailView & Inspector', () {
    late StubLyraBridge bridge;
    late CoreMusicService service;

    setUp(() async {
      bridge = _createPhase3StubBridge();
      await bridge.initialize();
      service = CoreMusicService(bridge: bridge);
    });

    tearDown(() async {
      await bridge.dispose();
    });

    testWidgets(
      'AlbumDetailView header shows attached tags and Manage Tags / Edit / Delete buttons',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final album = (await service.getAlbums()).first;
        final tag = await service.createTag(
          name: 'Master Reference',
          category: 'quality',
        );
        await service.assignTag(
          entityId: album.id,
          tagId: tag.id,
          entityType: 'album',
        );

        bool manageTapped = false;
        bool editTapped = false;
        bool deleteTapped = false;

        await tester.pumpWidget(
          _buildTestApp(
            child: AlbumDetailView(
              album: album,
              tracks: const [],
              musicService: service,
              onBack: () {},
              onManageEntityTags: () => manageTapped = true,
              onEditEntity: () => editTapped = true,
              onDeleteEntity: () => deleteTapped = true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Master Reference'), findsOneWidget);
        await tester.tap(
          find.byKey(const Key('album_manage_tags_button')).first,
        );
        await tester.tap(
          find.byKey(const Key('album_edit_entity_button')).first,
        );
        await tester.tap(
          find.byKey(const Key('album_delete_entity_button')).first,
        );
        await tester.pumpAndSettle();

        expect(manageTapped, isTrue);
        expect(editTapped, isTrue);
        expect(deleteTapped, isTrue);
      },
    );

    testWidgets(
      'TagDetailView queries tag.get_entities and displays clickable Albums, Artists, Playlists, and Tracks',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final tag = await service.createTag(
          name: 'Cross Entity Test',
          category: 'custom',
        );
        final albums = await service.getAlbums();
        final artists = await service.getArtists();
        final playlists = await service.getPlaylists();
        final tracks = await service.getTracks();

        await service.assignTag(
          entityId: albums.first.id,
          tagId: tag.id,
          entityType: 'album',
        );
        await service.assignTag(
          entityId: artists.first.id,
          tagId: tag.id,
          entityType: 'artist',
        );
        await service.assignTag(
          entityId: playlists.first.id,
          tagId: tag.id,
          entityType: 'playlist',
        );
        await service.assignTag(
          entityId: tracks.first.id,
          tagId: tag.id,
          entityType: 'track',
        );

        Album? clickedAlbum;
        Artist? clickedArtist;
        Playlist? clickedPlaylist;

        await tester.pumpWidget(
          _buildTestApp(
            child: TagDetailView(
              tag: tag,
              tracks: const [],
              allAlbums: albums,
              allArtists: artists,
              allPlaylists: playlists,
              allTracks: tracks,
              musicService: service,
              onBack: () {},
              onAlbumSelected: (a) => clickedAlbum = a,
              onArtistSelected: (a) => clickedArtist = a,
              onPlaylistSelected: (p) => clickedPlaylist = p,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('tag_detail_cross_entities_section')),
          findsOneWidget,
        );
        expect(find.text(tracks.first.displayTitle), findsOneWidget);

        await tester.tap(
          find.byKey(Key('tag_entity_album_${albums.first.id}')),
        );
        await tester.tap(
          find.byKey(Key('tag_entity_artist_${artists.first.id}')),
        );
        await tester.tap(
          find.byKey(Key('tag_entity_playlist_${playlists.first.id}')),
        );
        await tester.pumpAndSettle();

        expect(clickedAlbum, albums.first);
        expect(clickedArtist, artists.first);
        expect(clickedPlaylist, playlists.first);
      },
    );

    testWidgets(
      'AudioInspectorContent manages Track Tags and assigns/unlinks Work via Edit form',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final track = (await service.getTracks()).first;
        final works = await service.getWorks();
        Track? lastUpdatedTrack;

        await tester.pumpWidget(
          _buildTestApp(
            child: AudioInspectorDrawer(
              track: track,
              musicService: service,
              onClose: () {},
              onTrackUpdated: (t) => lastUpdatedTrack = t,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('inspector_tags_section')), findsOneWidget);
        expect(find.byKey(const Key('inspector_work_section')), findsNothing);

        // Open Manage Tags dialog from inspector and create+assign a new tag
        await tester.tap(
          find.byKey(const Key('inspector_manage_tags_button')).first,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('manage_entity_tags_dialog')),
          findsOneWidget,
        );
        await tester.enterText(
          find.byKey(const Key('manage_tags_search_input')),
          'Inspector Tag',
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('manage_tags_create_inline_button')).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('manage_tags_done_button')).first,
        );
        await tester.pumpAndSettle();

        expect(find.text('Inspector Tag'), findsOneWidget);

        // Enter Edit mode and assign a Work via the unified WORK field + Save
        await tester.tap(find.byKey(const Key('inspector_edit_button')).first);
        await tester.pumpAndSettle();

        final targetWork = works.first;
        final workPrefix = targetWork.title.substring(
          0,
          targetWork.title.length >= 3 ? 3 : targetWork.title.length,
        );
        await tester.tap(
          find.byKey(const Key('inspector_edit_work_input')).first,
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('inspector_edit_work_input')).first,
          workPrefix,
        );
        await tester.pumpAndSettle();
        // Clicking the autocomplete dropdown option must select it without focus-loss dismissal
        final optionFinder = find.byKey(
          Key('autocomplete_option_${targetWork.title}'),
        );
        expect(optionFinder, findsOneWidget);
        await tester.tap(optionFinder);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('inspector_save_button')).first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Confirm & Save').first);
        await tester.pumpAndSettle();

        expect(lastUpdatedTrack, isNotNull);
        expect(lastUpdatedTrack!.workId, targetWork.id);
        expect(find.byKey(const Key('inspector_work_badge')), findsOneWidget);

        // Re-enter Edit mode and clear Work + Save to unlink
        await tester.tap(find.byKey(const Key('inspector_edit_button')).first);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('inspector_edit_work_input')),
          '',
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('inspector_save_button')).first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Confirm & Save').first);
        await tester.pumpAndSettle();

        expect(lastUpdatedTrack!.workId, isNull);
        expect(find.byKey(const Key('inspector_work_badge')), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );
  });
}
