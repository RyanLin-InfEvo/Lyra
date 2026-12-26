// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/core/bridge/lyra_bridge.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/features/models/tag.dart';
import 'package:ui/features/player/controllers/playback_queue_controller.dart';
import 'package:ui/features/player/views/now_playing_view.dart';
import 'package:ui/features/services/core_music_service.dart';
import 'package:ui/features/shell/app_shell.dart';
import 'package:ui/features/tags/tag_detail_view.dart';
import 'package:ui/features/tags/tags_view.dart';
import 'package:ui/features/tracks/tracks_view.dart';

import 'helpers/stub_lyra_bridge.dart';

StubLyraBridge _createTagTestBridge() {
  final bridge = StubLyraBridge.permissive();
  var tagSeq = 1;

  final tracks = <Map<String, dynamic>>[
    {
      'id': 'trk-001',
      'pcm_hash':
          '7f83b1657ff1fc53b92dc18148a1d65dfc2d4b1fa3d677284addd200126d9069',
      'title': 'Hotel California (Live on MTV 1994)',
      'recording_year': 1994,
      'duration': 432000,
      'track_number': 6,
      'disc_number': 1,
      'genre': 'Jazz',
      'artist_name': 'Eagles',
      'album_title': 'Hell Freezes Over',
      'bit_depth': 24,
      'sample_rate': 96000,
      'channels': 2,
      'format': 'FLAC',
    },
    {
      'id': 'trk-002',
      'pcm_hash':
          'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      'title': 'So What',
      'recording_year': 1959,
      'duration': 562000,
      'track_number': 1,
      'disc_number': 1,
      'genre': 'Modal Jazz',
      'artist_name': 'Miles Davis',
      'album_title': 'Kind of Blue',
      'bit_depth': 24,
      'sample_rate': 192000,
      'channels': 2,
      'format': 'FLAC',
    },
    {
      'id': 'trk-003',
      'pcm_hash':
          'a591a6d40bf420404a011733cfb7b190d62c65bf0bcda32b57b277d9ad9f146e',
      'title': 'Giorgio by Moroder',
      'recording_year': 2013,
      'duration': 544000,
      'track_number': 3,
      'disc_number': 1,
      'genre': 'Electronic / Disco',
      'artist_name': 'Daft Punk',
      'album_title': 'Random Access Memories',
      'bit_depth': 24,
      'sample_rate': 88200,
      'channels': 2,
      'format': 'FLAC',
    },
    {
      'id': 'trk-004',
      'pcm_hash':
          '2c26b46b68ffc68ff99b453c1d30413413422d706483bfa0f98a5e886266e7ae',
      'title': 'Time',
      'recording_year': 1973,
      'duration': 413000,
      'track_number': 4,
      'disc_number': 1,
      'genre': 'Progressive Rock',
      'artist_name': 'Pink Floyd',
      'album_title': 'The Dark Side of the Moon',
      'bit_depth': 24,
      'sample_rate': 96000,
      'channels': 2,
      'format': 'WAV',
    },
    {
      'id': 'trk-005',
      'pcm_hash':
          '9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08',
      'title': 'Take Five',
      'recording_year': 1959,
      'duration': 324000,
      'track_number': 3,
      'disc_number': 1,
      'genre': 'Cool Jazz',
      'artist_name': 'Dave Brubeck',
      'album_title': 'Time Out',
      'bit_depth': 24,
      'sample_rate': 96000,
      'channels': 2,
      'format': 'FLAC',
    },
  ];
  final tags = <Map<String, dynamic>>[
    {'id': 'tag-001', 'name': 'Audiophile', 'category': 'quality'},
  ];
  // Each link stores (tagId, entityId, entityType).
  final tagLinks = <({String tagId, String entityId, String entityType})>[
    (tagId: 'tag-001', entityId: 'trk-001', entityType: 'track'),
    (tagId: 'tag-001', entityId: 'trk-002', entityType: 'track'),
  ];

  Map<String, dynamic> ok(Object? data, {int code = 200}) => {
    'code': code,
    'status': 'success',
    'data': data,
  };

  Map<String, dynamic> page(
    List<Map<String, dynamic>> rows,
    Map<String, dynamic> params,
    List<String> searchKeys,
  ) {
    final search = (params['search'] ?? '').toString().trim().toLowerCase();
    final filtered = search.isEmpty
        ? rows
        : rows
              .where(
                (r) => searchKeys.any(
                  (k) => (r[k]?.toString() ?? '').toLowerCase().contains(search),
                ),
              )
              .toList();
    final offset = ((params['offset'] as num?)?.toInt() ?? 0).clamp(
      0,
      filtered.length,
    );
    final limit = ((params['limit'] as num?)?.toInt() ?? 50).clamp(1, 1000);
    final end = (offset + limit).clamp(0, filtered.length);
    return {
      'items': filtered
          .sublist(offset, end)
          .map((m) => Map<String, dynamic>.from(m))
          .toList(),
      'total_count': filtered.length,
      'offset': offset,
      'limit': limit,
    };
  }

  bridge.onCommands({
    'ListTracks': (p) =>
        ok(page(tracks, p, ['title', 'artist_name', 'album_title'])),
    'GetTrack': (p) {
      final id = p['id'].toString();
      final hit = tracks.where((t) => t['id'] == id).firstOrNull;
      if (hit == null) {
        throw LyraBridgeException('Track not found: $id', code: 404);
      }
      return ok(Map<String, dynamic>.from(hit));
    },
    'library.query_tracks': (p) {
      final tagId = (p['tag_id'] ?? '').toString();
      final taggedIds = tagId.isEmpty
          ? null
          : tagLinks
                .where((l) => l.tagId == tagId && l.entityType == 'track')
                .map((l) => l.entityId)
                .toSet();
      final filtered = taggedIds == null
          ? tracks
          : tracks.where((t) => taggedIds.contains(t['id'])).toList();
      final paged = page(filtered, p, ['title', 'artist_name', 'album_title']);
      final items = (paged['items'] as List<Map<String, dynamic>>).map((row) {
        final trackId = row['id']?.toString() ?? '';
        final rowTagIds = tagLinks
            .where((l) => l.entityType == 'track' && l.entityId == trackId)
            .map((l) => l.tagId)
            .toList();
        return {...row, 'tag_ids': rowTagIds};
      }).toList();
      return ok({...paged, 'items': items});
    },
    'tag.list': (p) {
      final category = (p['category'] ?? '').toString();
      final filtered = category.isEmpty
          ? tags
          : tags.where((t) => t['category'] == category).toList();
      return ok(page(filtered, p, ['name', 'category']));
    },
    'tag.create': (p) {
      tagSeq++;
      final tag = <String, dynamic>{
        'id': 'tag-${tagSeq.toString().padLeft(3, '0')}',
        'name': p['name']?.toString() ?? '',
        'category': p['category']?.toString() ?? 'general',
      };
      tags.add(tag);
      return ok(Map<String, dynamic>.from(tag), code: 201);
    },
    'tag.update': (p) {
      final id = p['id'].toString();
      final tag = tags.where((t) => t['id'] == id).firstOrNull;
      if (tag == null) {
        throw LyraBridgeException('Tag not found: $id', code: 404);
      }
      if (p.containsKey('name')) tag['name'] = p['name'];
      if (p.containsKey('category')) tag['category'] = p['category'];
      return ok(Map<String, dynamic>.from(tag));
    },
    'tag.delete': (p) {
      final id = p['id'].toString();
      tags.removeWhere((t) => t['id'] == id);
      tagLinks.removeWhere((l) => l.tagId == id);
      return ok({'id': id});
    },
    'tag.assign': (p) {
      final tagId = p['tag_id'].toString();
      final entityId = p['entity_id'].toString();
      final entityType = (p['entity_type'] ?? 'track').toString();
      final exists = tagLinks.any(
        (l) =>
            l.tagId == tagId &&
            l.entityId == entityId &&
            l.entityType == entityType,
      );
      if (!exists) {
        tagLinks.add((
          tagId: tagId,
          entityId: entityId,
          entityType: entityType,
        ));
      }
      return ok({
        'tag_id': tagId,
        'entity_id': entityId,
        'entity_type': entityType,
      }, code: 201);
    },
    'tag.remove': (p) {
      final tagId = p['tag_id'].toString();
      final entityId = p['entity_id'].toString();
      final entityType = p['entity_type']?.toString();
      tagLinks.removeWhere(
        (l) =>
            l.tagId == tagId &&
            l.entityId == entityId &&
            (entityType == null ||
                entityType.isEmpty ||
                l.entityType == entityType),
      );
      return ok({'tag_id': tagId, 'entity_id': entityId});
    },
    'tag.get_entity_tags': (p) {
      final entityId = p['entity_id'].toString();
      final entityType = p['entity_type']?.toString();
      final tagIds = tagLinks
          .where(
            (l) =>
                l.entityId == entityId &&
                (entityType == null ||
                    entityType.isEmpty ||
                    l.entityType == entityType),
          )
          .map((l) => l.tagId)
          .toSet();
      final matched = tags
          .where((t) => tagIds.contains(t['id']))
          .map((t) => Map<String, dynamic>.from(t))
          .toList();
      return ok(matched);
    },
    'tag.get_entities': (p) {
      final tagId = p['tag_id'].toString();
      final entityType = p['entity_type']?.toString();
      final matched = tagLinks
          .where(
            (l) =>
                l.tagId == tagId &&
                (entityType == null ||
                    entityType.isEmpty ||
                    l.entityType == entityType),
          )
          .map((l) => {'entity_id': l.entityId, 'entity_type': l.entityType})
          .toList();
      return ok(matched);
    },
  });

  return bridge;
}

class _ControllableTagMusicService extends CoreMusicService {
  final Set<String> failingTagIds = {};
  bool failAllGetTagEntities = false;
  Completer<void>? getTagEntitiesGate;
  int getTagEntitiesCallCount = 0;

  _ControllableTagMusicService({required super.bridge});

  @override
  Future<List<TagEntityRef>> getTagEntities(
    String tagId, {
    String? entityType,
  }) async {
    getTagEntitiesCallCount += 1;
    final gate = getTagEntitiesGate;
    if (gate != null && !gate.isCompleted) {
      await gate.future;
    }
    if (failAllGetTagEntities || failingTagIds.contains(tagId)) {
      throw StateError('Simulated transient getTagEntities failure for $tagId');
    }
    return super.getTagEntities(tagId, entityType: entityType);
  }
}

Widget _buildShellHarness({
  required CoreMusicService service,
  Map<String, Set<String>>? initialTaggedTrackIds,
}) {
  final tokens = LyraThemeTokens.dark();
  final themeModeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);

  return ShadApp(
    title: 'Lyra Tag Filter Hydration Test',
    debugShowCheckedModeBanner: false,
    home: ShadTheme(
      data: ShadThemeData(
        brightness: Brightness.dark,
        colorScheme: const ShadZincColorScheme.dark(),
      ),
      child: LyraDesignSystemScope(
        factory: const ShadcnFactory(),
        tokens: tokens,
        themeModeNotifier: themeModeNotifier,
        child: AppShell(
          musicService: service,
          initialTaggedTrackIds: initialTaggedTrackIds,
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Tag hydration, strict Entity_Tag filtering, and live sync', () {
    late StubLyraBridge bridge;
    late CoreMusicService service;

    setUp(() async {
      bridge = _createTagTestBridge();
      await bridge.initialize();
      service = CoreMusicService(bridge: bridge);
    });

    tearDown(() async {
      await bridge.dispose();
    });

    testWidgets(
      'hydrates tag-track links on startup so sidebar filter, Filter Builder, TagsView counts, and TagDetailView all match real Entity_Tag assignments',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        // Create two custom tags whose names do not appear in any track metadata.
        final popTag = await service.createTag(name: 'pop', category: 'genre');
        final ytmTag = await service.createTag(name: 'ytm', category: 'source');

        // Assign pop to 3 tracks and ytm to 2 tracks in backend Entity_Tag.
        await service.assignTag(
          entityId: 'trk-001',
          tagId: popTag.id,
          entityType: 'track',
        );
        await service.assignTag(
          entityId: 'trk-003',
          tagId: popTag.id,
          entityType: 'track',
        );
        await service.assignTag(
          entityId: 'trk-005',
          tagId: popTag.id,
          entityType: 'track',
        );
        await service.assignTag(
          entityId: 'trk-002',
          tagId: ytmTag.id,
          entityType: 'track',
        );
        await service.assignTag(
          entityId: 'trk-004',
          tagId: ytmTag.id,
          entityType: 'track',
        );

        await tester.pumpWidget(_buildShellHarness(service: service));
        await tester.pumpAndSettle();

        // 1. Sidebar click on 'pop' filters TracksView to the exact 3 tagged tracks.
        await tester.tap(find.text('pop'));
        await tester.pumpAndSettle();

        final tracksViewAfterSidebar = tester.widget<TracksView>(
          find.byType(TracksView),
        );
        expect(
          tracksViewAfterSidebar.tracks.map((t) => t.id).toSet(),
          equals({'trk-001', 'trk-003', 'trk-005'}),
        );

        // 2. Clear sidebar filter, then use Tracks Library top-right Filter Builder for Tag = pop.
        await tester.tap(find.byKey(const Key('tracks_filter_toggle_button')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('track_filter_clear_all_button')).first,
        );
        await tester.pumpAndSettle();

        // Select 'pop' in the Filter Builder draft rule (Field defaults to Tag, Operator isAnyOf).
        await tester.tap(
          find.byKey(const Key('track_filter_rule_values_draft-rule')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('track_filter_option_${popTag.id}')));
        await tester.pumpAndSettle();
        // Close popover.
        await tester.tap(find.text('Tracks Library'));
        await tester.pumpAndSettle();

        final tracksViewAfterBuilder = tester.widget<TracksView>(
          find.byType(TracksView),
        );
        expect(
          tracksViewAfterBuilder.tracks.map((t) => t.id).toSet(),
          equals({'trk-001', 'trk-003', 'trk-005'}),
        );

        // 3. TagsView shows accurate counts: 3 tracks for pop, 2 tracks for ytm.
        await tester.tap(find.text('Tags').first);
        await tester.pumpAndSettle();
        expect(find.byType(TagsView), findsOneWidget);

        final tagsView = tester.widget<TagsView>(find.byType(TagsView));
        expect(tagsView.tagTrackCounts[popTag.id], equals(3));
        expect(tagsView.tagTrackCounts[ytmTag.id], equals(2));

        // 4. Opening pop in TagDetailView passes all 3 tracks in widget.tracks
        //    so Play All / Shuffle All have the real track list immediately.
        await tester.tap(
          find.descendant(
            of: find.byType(TagsView),
            matching: find.text('pop'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(TagDetailView), findsOneWidget);

        final detailView = tester.widget<TagDetailView>(
          find.byType(TagDetailView),
        );
        expect(
          detailView.tracks.map((t) => t.id).toSet(),
          equals({'trk-001', 'trk-003', 'trk-005'}),
        );
      },
    );

    testWidgets(
      'uses strict Entity_Tag authority without heuristic substring fallback in Mock mode',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        // Create a tag named 'Jazz' (matches trk-001 genre heuristically) but assign 0 tracks.
        final jazzTag = await service.createTag(
          name: 'Jazz',
          category: 'genre',
        );

        await tester.pumpWidget(_buildShellHarness(service: service));
        await tester.pumpAndSettle();

        // Navigate to TagsView and check counts.
        await tester.tap(find.text('Tags').first);
        await tester.pumpAndSettle();
        final tagsView = tester.widget<TagsView>(find.byType(TagsView));

        // Unassigned 'Jazz' tag must have 0 tracks (no genre substring guessing).
        expect(tagsView.tagTrackCounts[jazzTag.id], equals(0));
        // Seeded 'Audiophile' (tag-001) has exactly 2 track links (trk-001, trk-002), not 8.
        expect(tagsView.tagTrackCounts['tag-001'], equals(2));

        // Clicking 'Jazz' in sidebar must yield 0 tracks.
        await tester.tap(find.text('Jazz').first);
        await tester.pumpAndSettle();
        final tracksView = tester.widget<TracksView>(find.byType(TracksView));
        expect(tracksView.tracks, isEmpty);
      },
    );

    testWidgets(
      'assigning and removing tags via ManageEntityTagsDialog updates Tracks filter and TagsView counts',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final popTag = await service.createTag(name: 'pop', category: 'genre');
        final soWhat = (await service.getTracks()).firstWhere(
          (t) => t.title == 'So What',
        );

        await tester.pumpWidget(_buildShellHarness(service: service));
        await tester.pumpAndSettle();

        // Right-click 'So What' -> Manage Tags -> check 'pop' -> Done.
        await tester.tap(
          find.text('So What').first,
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Manage Tags...').last);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(Key('manage_tags_row_${popTag.id}')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('manage_tags_done_button')).first,
        );
        await tester.pumpAndSettle();

        // Sidebar filter for 'pop' must immediately find 'So What'.
        await tester.tap(find.text('pop'));
        await tester.pumpAndSettle();
        var tracksView = tester.widget<TracksView>(find.byType(TracksView));
        expect(tracksView.tracks.map((t) => t.id).toSet(), equals({soWhat.id}));

        // Now remove 'pop' via Manage Tags -> Done.
        await tester.tap(
          find.text('So What').first,
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Manage Tags...').last);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('manage_tags_row_${popTag.id}')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('manage_tags_done_button')).first,
        );
        await tester.pumpAndSettle();

        // Filter for 'pop' must now be empty.
        tracksView = tester.widget<TracksView>(find.byType(TracksView));
        expect(tracksView.tracks, isEmpty);

        // TagsView must show 0 tracks for 'pop'.
        await tester.tap(find.text('Tags').first);
        await tester.pumpAndSettle();
        final tagsView = tester.widget<TagsView>(find.byType(TagsView));
        expect(tagsView.tagTrackCounts[popTag.id], equals(0));
      },
    );

    testWidgets(
      'NowPlayingView forwards onTagsChanged from embedded AudioInspectorContent',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final tracks = await service.getTracks();
        final popTag = await service.createTag(name: 'pop', category: 'genre');
        final playbackController = PlaybackQueueController(bridge: bridge);
        addTearDown(playbackController.dispose);
        int tagsChangedCalls = 0;

        final tokens = LyraThemeTokens.dark();
        final themeModeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);

        await tester.pumpWidget(
          ShadApp(
            debugShowCheckedModeBanner: false,
            home: ShadTheme(
              data: ShadThemeData(
                brightness: Brightness.dark,
                colorScheme: const ShadZincColorScheme.dark(),
              ),
              child: LyraDesignSystemScope(
                factory: const ShadcnFactory(),
                tokens: tokens,
                themeModeNotifier: themeModeNotifier,
                child: Scaffold(
                  body: NowPlayingView(
                    track: tracks.first,
                    playbackController: playbackController,
                    onCollapse: () {},
                    musicService: service,
                    initialTabIndex: 2,
                    onTagsChanged: () => tagsChangedCalls += 1,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open Manage Tags from Inspector tab inside NowPlayingView.
        final manageTagsBtn = find
            .byKey(const Key('inspector_manage_tags_button'))
            .first;
        expect(manageTagsBtn, findsOneWidget);
        await tester.ensureVisible(manageTagsBtn);
        await tester.tap(manageTagsBtn);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(Key('manage_tags_row_${popTag.id}')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('manage_tags_done_button')).first,
        );
        await tester.pumpAndSettle();

        expect(tagsChangedCalls, greaterThanOrEqualTo(1));
      },
    );

    testWidgets(
      '[Finding 1] superseding filtered reload preserves sticky tag-link invalidation and still hydrates updated tags',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controllable = _ControllableTagMusicService(bridge: bridge);
        final popTag = await controllable.createTag(
          name: 'pop',
          category: 'genre',
        );

        await tester.pumpWidget(_buildShellHarness(service: controllable));
        await tester.pumpAndSettle();

        // Enter an active search query so subsequent reloads are filtered (isFilteredQuery == true).
        final searchInput = find.byType(EditableText).first;
        await tester.enterText(searchInput, 'So');
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        // Right-click 'So What' -> Manage Tags -> assign 'pop' while search is active.
        await tester.tap(
          find.text('So What').first,
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Manage Tags...').last);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('manage_tags_row_${popTag.id}')));
        await tester.pumpAndSettle();

        // Gate getTagEntities so the refreshTagLinks:true reload is in-flight when superseded.
        final gate = Completer<void>();
        controllable.getTagEntitiesGate = gate;

        // Close dialog -> starts _loadCatalog(query: 'So', refreshTagLinks: true).
        await tester.tap(
          find.byKey(const Key('manage_tags_done_button')).first,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Immediately supersede with a non-tag filtered search reload ('So W').
        await tester.enterText(searchInput, 'So W');
        await tester.pump(const Duration(milliseconds: 300));

        // Release gate and settle both calls.
        gate.complete();
        await tester.pumpAndSettle();

        // Navigate to TagsView: 'pop' MUST show 1 track even though call N was superseded by call N+1.
        await tester.tap(find.text('Tags').first);
        await tester.pumpAndSettle();
        final tagsView = tester.widget<TagsView>(find.byType(TagsView));
        expect(tagsView.tagTrackCounts[popTag.id], equals(1));
      },
    );

    testWidgets(
      '[Finding 2a] partial getTagEntities failure preserves cached links for failing tag while hydrating sibling tags',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controllable = _ControllableTagMusicService(bridge: bridge);
        final popTag = await controllable.createTag(
          name: 'pop',
          category: 'genre',
        );
        final ytmTag = await controllable.createTag(
          name: 'ytm',
          category: 'source',
        );
        await controllable.assignTag(
          entityId: 'trk-003',
          tagId: ytmTag.id,
          entityType: 'track',
        );
        // Simulate transient failure only for popTag; pre-seed cached link for popTag.
        controllable.failingTagIds.add(popTag.id);

        await tester.pumpWidget(
          _buildShellHarness(
            service: controllable,
            initialTaggedTrackIds: {
              popTag.id: {'trk-001'},
            },
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Tags').first);
        await tester.pumpAndSettle();
        final tagsView = tester.widget<TagsView>(find.byType(TagsView));
        // Cached link preserved for popTag, while ytmTag hydrated normally.
        expect(tagsView.tagTrackCounts[popTag.id], equals(1));
        expect(tagsView.tagTrackCounts[ytmTag.id], equals(1));
      },
    );

    testWidgets(
      '[Finding 2b] end-to-end AppShell + NowPlayingView Inspector tag mutation refreshes TagsView counts',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final popTag = await service.createTag(name: 'pop', category: 'genre');

        await tester.pumpWidget(_buildShellHarness(service: service));
        await tester.pumpAndSettle();

        // Trigger onTagsChanged through the mounted NowPlayingView wired by AppShell.
        final nowPlaying = tester.widget<NowPlayingView>(
          find.byType(NowPlayingView, skipOffstage: false),
        );
        expect(nowPlaying.onTagsChanged, isNotNull);

        await service.assignTag(
          entityId: 'trk-001',
          tagId: popTag.id,
          entityType: 'track',
        );
        nowPlaying.onTagsChanged!();
        await tester.pumpAndSettle();

        await tester.tap(find.text('Tags').first);
        await tester.pumpAndSettle();
        final tagsView = tester.widget<TagsView>(find.byType(TagsView));
        expect(tagsView.tagTrackCounts[popTag.id], equals(1));
      },
    );

    testWidgets(
      '[Finding 3] total startup getTagEntities failure retries hydration on subsequent filtered reload',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controllable = _ControllableTagMusicService(bridge: bridge);
        final popTag = await controllable.createTag(
          name: 'pop',
          category: 'genre',
        );
        await controllable.assignTag(
          entityId: 'trk-001',
          tagId: popTag.id,
          entityType: 'track',
        );
        // Fail all getTagEntities calls during initial startup load.
        controllable.failAllGetTagEntities = true;

        await tester.pumpWidget(_buildShellHarness(service: controllable));
        await tester.pumpAndSettle();

        // Startup failed transiently -> now backend recovers before a filtered search reload.
        controllable.failAllGetTagEntities = false;
        final searchInput = find.byType(EditableText).first;
        await tester.enterText(searchInput, 'So');
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Tags').first);
        await tester.pumpAndSettle();
        final tagsView = tester.widget<TagsView>(find.byType(TagsView));
        expect(tagsView.tagTrackCounts[popTag.id], equals(1));
      },
    );
  });
}
