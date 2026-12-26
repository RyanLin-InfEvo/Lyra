// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/core/bridge/lyra_bridge.dart';
import '../../helpers/stub_lyra_bridge.dart';
import 'package:ui/core/repositories/track_repository.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/contracts/lyra_contracts.dart';
import 'package:ui/design_system/widgets/lyra_button.dart';
import 'package:ui/design_system/widgets/lyra_input.dart';
import 'package:ui/features/inspector/audio_inspector_drawer.dart';
import 'package:ui/features/inspector/inspector_multi_artist_editor.dart';
import 'package:ui/features/models/models.dart';
import 'package:flutter/foundation.dart';
import 'package:ui/features/services/core_music_service.dart';
import 'package:ui/features/services/music_service.dart';

class _LegacyMusicService implements MusicService {
  final CoreMusicService _delegate;
  int updateTrackCallCount = 0;
  bool? lastSyncArtistRelation;

  _LegacyMusicService(this._delegate);

  @override
  Future<Track> updateTrack(
    Track track, {
    bool clearWork = false,
    bool syncAlbumRelation = true,
    bool syncArtistRelation = true,
    String? targetAlbumId,
    int? previousTrackNumber,
    int? previousDiscNumber,
  }) async {
    updateTrackCallCount++;
    lastSyncArtistRelation = syncArtistRelation;
    return _delegate.updateTrack(
      track,
      clearWork: clearWork,
      syncAlbumRelation: syncAlbumRelation,
      syncArtistRelation: syncArtistRelation,
      targetAlbumId: targetAlbumId,
      previousTrackNumber: previousTrackNumber,
      previousDiscNumber: previousDiscNumber,
    );
  }

  @override
  Future<List<Artist>> getArtists({String? query}) =>
      _delegate.getArtists(query: query);

  @override
  Future<List<Album>> getAlbums({String? query}) =>
      _delegate.getAlbums(query: query);

  @override
  Future<List<Work>> getWorks({String? query}) =>
      _delegate.getWorks(query: query);

  @override
  Future<List<Tag>> getTags() => _delegate.getTags();

  @override
  Future<List<Tag>> getEntityTags(String entityId, {String? entityType}) =>
      _delegate.getEntityTags(entityId, entityType: entityType);

  @override
  Future<ImageAsset?> getTrackCover(String trackId) =>
      _delegate.getTrackCover(trackId);

  @override
  Future<List<ImageAsset>> getEntityImages(String entityId, {String? role}) =>
      _delegate.getEntityImages(entityId, role: role);

  @override
  Future<WaveformData> getWaveform(
    String trackIdOrPcmHash, {
    int points = 120,
  }) => _delegate.getWaveform(trackIdOrPcmHash, points: points);

  @override
  ValueListenable<int> get coverRevision => _delegate.coverRevision;

  @override
  Future<List<Track>> getTracks({String? query}) =>
      _delegate.getTracks(query: query);

  @override
  Future<List<Audio>> getAudioVersions(String pcmHash) =>
      _delegate.getAudioVersions(pcmHash);

  @override
  Future<Audio?> getAudioDetails(String pcmHash) =>
      _delegate.getAudioDetails(pcmHash);

  @override
  Future<Asset?> getAsset(String fileHash) => _delegate.getAsset(fileHash);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TrackingGovernanceMusicService extends CoreMusicService {
  final List<List<TrackArtistInput>> setTrackArtistsCalls = [];
  final Map<String, Completer<List<TrackArtistCredit>>>
  getTrackArtistsCompleters = {};
  Future<List<Artist>> Function()? onGetArtists;
  bool failSetTrackArtists = false;
  Completer<void>? updateTrackGate;

  _TrackingGovernanceMusicService({required super.bridge});

  @override
  Future<Track> updateTrack(
    Track track, {
    bool clearWork = false,
    bool syncAlbumRelation = true,
    bool syncArtistRelation = true,
    String? targetAlbumId,
    int? previousTrackNumber,
    int? previousDiscNumber,
  }) async {
    final gate = updateTrackGate;
    if (gate != null && !gate.isCompleted) {
      await gate.future;
    }
    return super.updateTrack(
      track,
      clearWork: clearWork,
      syncAlbumRelation: syncAlbumRelation,
      syncArtistRelation: syncArtistRelation,
      targetAlbumId: targetAlbumId,
      previousTrackNumber: previousTrackNumber,
      previousDiscNumber: previousDiscNumber,
    );
  }

  @override
  Future<List<Artist>> getArtists({String? query}) {
    if (onGetArtists != null) {
      return onGetArtists!();
    }
    return super.getArtists(query: query);
  }

  @override
  Future<List<TrackArtistCredit>> getTrackArtists(String trackId) {
    final completer = getTrackArtistsCompleters[trackId];
    if (completer != null) {
      return completer.future;
    }
    return super.getTrackArtists(trackId);
  }

  @override
  Future<List<TrackArtistCredit>> setTrackArtists(
    String trackId,
    List<TrackArtistInput> artists,
  ) async {
    setTrackArtistsCalls.add(List<TrackArtistInput>.from(artists));
    if (failSetTrackArtists) {
      throw Exception('Simulated SetTrackArtists RPC failure');
    }
    return super.setTrackArtists(trackId, artists);
  }
}

class _ManagedThemeScope extends StatefulWidget {
  final ThemeMode themeMode;
  final LyraPerformanceConfig performance;
  final Widget child;

  const _ManagedThemeScope({
    required this.themeMode,
    required this.performance,
    required this.child,
  });

  @override
  State<_ManagedThemeScope> createState() => _ManagedThemeScopeState();
}

class _ManagedThemeScopeState extends State<_ManagedThemeScope> {
  late final ValueNotifier<ThemeMode> _themeModeNotifier =
      ValueNotifier<ThemeMode>(widget.themeMode);

  @override
  void didUpdateWidget(covariant _ManagedThemeScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.themeMode != widget.themeMode) {
      _themeModeNotifier.value = widget.themeMode;
    }
  }

  @override
  void dispose() {
    _themeModeNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.themeMode == ThemeMode.dark;
    final tokens = isDark ? LyraThemeTokens.dark() : LyraThemeTokens.light();
    final shadTheme = ShadThemeData(
      brightness: isDark ? Brightness.dark : Brightness.light,
      colorScheme: isDark
          ? const ShadZincColorScheme.dark()
          : const ShadZincColorScheme.light(),
    );
    return ShadTheme(
      data: shadTheme,
      child: LyraDesignSystemScope(
        factory: const ShadcnFactory(),
        tokens: tokens,
        themeModeNotifier: _themeModeNotifier,
        performance: widget.performance,
        child: widget.child,
      ),
    );
  }
}

Widget _wrapDrawer({
  required Widget child,
  double width = 1280,
  double height = 800,
  ThemeMode themeMode = ThemeMode.dark,
  LyraPerformanceConfig performance = const LyraPerformanceConfig.high(),
}) {
  return ShadApp(
    title: 'Lyra Test',
    debugShowCheckedModeBanner: false,
    home: _ManagedThemeScope(
      themeMode: themeMode,
      performance: performance,
      child: Scaffold(
        body: SizedBox(
          width: width,
          height: height,
          child: Align(alignment: Alignment.centerRight, child: child),
        ),
      ),
    ),
  );
}

void main() {
  group('AudioInspectorDrawer Multi-Artist Editor', () {
    late StubLyraBridge bridge;
    late _TrackingGovernanceMusicService musicService;
    late Track track;
    late Artist primaryArtist;
    late Artist secondArtist;
    late Artist thirdArtist;

    setUp(() async {
      bridge = _createMultiArtistStubBridge();
      await bridge.initialize();
      musicService = _TrackingGovernanceMusicService(bridge: bridge);

      final tracks = await musicService.getTracks();
      track = tracks.first;

      primaryArtist = await musicService.createArtist(name: 'Joe Hisaishi');
      secondArtist = await musicService.createArtist(name: 'Ryuichi Sakamoto');
      thirdArtist = await musicService.createArtist(name: 'Yoko Kanno');

      await musicService.addArtistAlias(
        artistId: primaryArtist.id,
        aliasName: 'Mamoru Fujisawa',
        source: 'manual',
      );

      await musicService.setTrackArtists(track.id, [
        TrackArtistInput(artistId: primaryArtist.id, role: 'main', position: 0),
        TrackArtistInput(
          artistId: secondArtist.id,
          role: 'featured',
          position: 1,
        ),
      ]);
      track = (await musicService.getTracks()).firstWhere(
        (t) => t.id == track.id,
      );
      musicService.setTrackArtistsCalls.clear();
    });

    tearDown(() async {
      musicService.dispose();
      await bridge.dispose();
    });

    Future<void> openEditMode(
      WidgetTester tester, {
      ValueChanged<Track>? onTrackUpdated,
      VoidCallback? onTrackArtistsUpdated,
      double width = 1280,
      double height = 900,
    }) async {
      tester.view.physicalSize = Size(width, height);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrapDrawer(
          width: width,
          height: height,
          child: AudioInspectorDrawer(
            track: track,
            musicService: musicService,
            onClose: () {},
            onTrackUpdated: onTrackUpdated,
            onTrackArtistsUpdated: onTrackArtistsUpdated,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final editButton = find.byKey(const Key('inspector_edit_button')).first;
      expect(editButton, findsOneWidget);
      await tester.tap(editButton);
      await tester.pumpAndSettle();
    }

    testWidgets(
      'loads multi-artists via GetTrackArtists and renders rows with roles',
      (tester) async {
        await openEditMode(tester);

        expect(
          find.byKey(const Key('inspector_multi_artist_editor')),
          findsOneWidget,
        );
        final row0 = find.byKey(const Key('inspector_artist_row_0'));
        final row1 = find.byKey(const Key('inspector_artist_row_1'));
        expect(row0, findsOneWidget);
        expect(row1, findsOneWidget);
        expect(
          find.descendant(of: row0, matching: find.text('Joe Hisaishi')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: row1, matching: find.text('Ryuichi Sakamoto')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: row0,
            matching: find.byKey(const Key('inspector_artist_role_0')),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: row1,
            matching: find.byKey(const Key('inspector_artist_role_1')),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets('autocomplete matches Artist_Alias and adds canonical artist', (
      tester,
    ) async {
      // Remove Joe Hisaishi first so we can add him back via his alias
      await musicService.setTrackArtists(track.id, [
        TrackArtistInput(artistId: secondArtist.id, role: 'main', position: 0),
      ]);
      track = (await musicService.getTracks()).firstWhere(
        (t) => t.id == track.id,
      );
      musicService.setTrackArtistsCalls.clear();

      await openEditMode(tester);

      final inputFinder = find
          .byKey(const Key('inspector_edit_artist_input'))
          .first;
      await tester.ensureVisible(inputFinder);
      await tester.tap(inputFinder);
      await tester.pumpAndSettle();

      await tester.enterText(inputFinder, 'Mamoru');
      await tester.pumpAndSettle();

      // Overlay should show alias option pointing to canonical artist
      final aliasOption = find.byKey(
        Key(
          'inspector_artist_alias_option_${primaryArtist.id}_Mamoru Fujisawa',
        ),
      );
      expect(aliasOption, findsOneWidget);

      await tester.tap(aliasOption);
      await tester.pumpAndSettle();

      // Canonical artist Joe Hisaishi is added as row 1
      expect(find.byKey(const Key('inspector_artist_row_1')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('inspector_artist_row_1')),
          matching: find.text('Joe Hisaishi'),
        ),
        findsOneWidget,
      );
    });

    testWidgets(
      'supports changing role, reordering, removing, adding, and atomic SetTrackArtists save',
      (tester) async {
        Track? updatedTrack;
        await openEditMode(tester, onTrackUpdated: (t) => updatedTrack = t);

        // 1. Add thirdArtist via autocomplete
        final inputFinder = find
            .byKey(const Key('inspector_edit_artist_input'))
            .first;
        await tester.ensureVisible(inputFinder);
        await tester.tap(inputFinder);
        await tester.pumpAndSettle();
        await tester.enterText(inputFinder, 'Yoko');
        await tester.pumpAndSettle();

        final canonicalOption = find.byKey(
          Key('inspector_artist_option_${thirdArtist.id}'),
        );
        expect(canonicalOption, findsOneWidget);
        await tester.tap(canonicalOption);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('inspector_artist_row_2')), findsOneWidget);

        // 2. Reorder: move row 1 (Ryuichi Sakamoto) up to row 0
        final moveUp1 = find.byKey(const Key('inspector_artist_move_up_1'));
        await tester.ensureVisible(moveUp1);
        await tester.tap(moveUp1);
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const Key('inspector_artist_row_0')),
            matching: find.text('Ryuichi Sakamoto'),
          ),
          findsOneWidget,
        );

        // 3. Change role of row 2 (Yoko Kanno) to Remixer
        final roleSelect2 = find
            .byKey(const Key('inspector_artist_role_2'))
            .first;
        await tester.ensureVisible(roleSelect2);
        await tester.tap(roleSelect2);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Remixer').last);
        await tester.pumpAndSettle();

        // 4. Remove row 1 (Joe Hisaishi)
        final remove1 = find.byKey(const Key('inspector_artist_remove_1'));
        await tester.ensureVisible(remove1);
        await tester.tap(remove1);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('inspector_artist_row_2')), findsNothing);

        // 5. Save and confirm diff dialog
        final saveButton = find.byKey(const Key('inspector_save_button')).first;
        await tester.ensureVisible(saveButton);
        await tester.tap(saveButton);
        await tester.pump(const Duration(milliseconds: 300));

        final confirmButton = find.text('Confirm & Save');
        expect(confirmButton, findsOneWidget);
        await tester.tap(confirmButton);
        await tester.pumpAndSettle();

        // Verify SetTrackArtists was called atomically with updated roles & positions
        expect(musicService.setTrackArtistsCalls.length, 1);
        final sent = musicService.setTrackArtistsCalls.single;
        expect(sent.length, 2);
        expect(sent[0].artistId, secondArtist.id);
        expect(sent[0].role, 'featured');
        expect(sent[0].position, 0);
        expect(sent[1].artistId, thirdArtist.id);
        expect(sent[1].role, 'remixer');
        expect(sent[1].position, 1);

        // Verify synced Track state (remixer is excluded from display artistName when a performer exists)
        expect(updatedTrack, isNotNull);
        expect(updatedTrack!.artistName, equals('Ryuichi Sakamoto'));
        expect(updatedTrack!.artistName, isNot(contains('Yoko Kanno')));
      },
    );

    testWidgets(
      'renders cleanly without overflow on narrow (300px) and desktop (1280px) viewports and disposes cleanly',
      (tester) async {
        // Narrow 300px viewport
        await openEditMode(tester, width: 300, height: 800);
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('inspector_multi_artist_editor')),
          findsOneWidget,
        );

        // Reset widget tree then test desktop 1280px viewport
        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
        );
        await tester.pumpAndSettle();
        await openEditMode(tester, width: 1280, height: 900);
        expect(tester.takeException(), isNull);

        // Unmount drawer to verify clean TextEditingController & FocusNode disposal
        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'typing substring "Joe" and tapping Add creates "Joe" instead of hijacking with "Joe Hisaishi"',
      (tester) async {
        await musicService.setTrackArtists(track.id, [
          TrackArtistInput(
            artistId: secondArtist.id,
            role: 'main',
            position: 0,
          ),
        ]);
        track = (await musicService.getTracks()).firstWhere(
          (t) => t.id == track.id,
        );

        await openEditMode(tester);

        final inputFinder = find
            .byKey(const Key('inspector_edit_artist_input'))
            .first;
        await tester.ensureVisible(inputFinder);
        await tester.tap(inputFinder);
        await tester.pumpAndSettle();
        await tester.enterText(inputFinder, 'Joe');
        await tester.pumpAndSettle();

        final addButton = find
            .byKey(const Key('inspector_add_artist_button'))
            .first;
        await tester.tap(addButton);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('inspector_artist_row_1')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('inspector_artist_row_1')),
            matching: find.text('Joe'),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'delayed getTrackArtists response does not overwrite user edits and Cancel resets draft',
      (tester) async {
        final delayed = Completer<List<TrackArtistCredit>>();
        addTearDown(() {
          if (!delayed.isCompleted) delayed.complete(const []);
        });
        musicService.getTrackArtistsCompleters[track.id] = delayed;

        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _wrapDrawer(
            width: 1280,
            height: 900,
            child: AudioInspectorDrawer(
              track: track,
              musicService: musicService,
              onClose: () {},
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        await tester.tap(find.byKey(const Key('inspector_edit_button')).first);
        await tester.pump(const Duration(milliseconds: 300));

        final inputFinder = find
            .byKey(const Key('inspector_edit_artist_input'))
            .first;
        await tester.enterText(inputFinder, 'Yoko Kanno');
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(
          find.byKey(const Key('inspector_add_artist_button')).first,
        );
        await tester.pump(const Duration(milliseconds: 100));

        final editorFinder = find.byKey(
          const Key('inspector_multi_artist_editor'),
        );
        expect(
          find.descendant(of: editorFinder, matching: find.text('Yoko Kanno')),
          findsOneWidget,
        );

        delayed.complete([
          TrackArtistCredit(
            artistId: primaryArtist.id,
            name: primaryArtist.displayName,
            role: 'main',
            position: 0,
          ),
        ]);
        await tester.pumpAndSettle();

        expect(
          find.descendant(of: editorFinder, matching: find.text('Yoko Kanno')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('inspector_cancel_button')).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('inspector_edit_button')).first);
        await tester.pumpAndSettle();

        expect(find.text('Yoko Kanno'), findsNothing);
      },
    );

    testWidgets(
      'rapid track switch drops stale getTrackArtists response from previous track',
      (tester) async {
        final tracks = await musicService.getTracks();
        final secondTrack = tracks.firstWhere((t) => t.id != track.id);
        await musicService.setTrackArtists(secondTrack.id, [
          TrackArtistInput(
            artistId: secondArtist.id,
            role: 'main',
            position: 0,
          ),
        ]);

        final staleFirst = Completer<List<TrackArtistCredit>>();
        addTearDown(() {
          if (!staleFirst.isCompleted) staleFirst.complete(const []);
        });
        musicService.getTrackArtistsCompleters[track.id] = staleFirst;

        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _wrapDrawer(
            width: 1280,
            height: 900,
            child: AudioInspectorDrawer(
              track: track,
              musicService: musicService,
              onClose: () {},
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));

        // Switch immediately to secondTrack before first track's response completes.
        await tester.pumpWidget(
          _wrapDrawer(
            width: 1280,
            height: 900,
            child: AudioInspectorDrawer(
              track: secondTrack,
              musicService: musicService,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Now complete the stale first-track load with a distinct artist name.
        staleFirst.complete([
          TrackArtistCredit(
            artistId: primaryArtist.id,
            name: 'Stale Ghost Artist',
            role: 'main',
            position: 0,
          ),
        ]);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('inspector_edit_button')).first);
        await tester.pumpAndSettle();

        final editorFinder = find.byKey(
          const Key('inspector_multi_artist_editor'),
        );
        expect(
          find.descendant(
            of: editorFinder,
            matching: find.text('Stale Ghost Artist'),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: editorFinder,
            matching: find.text(secondArtist.displayName),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Save auto-commits uncommitted text in artist input without pressing Enter or Add',
      (tester) async {
        Track? updatedTrack;
        await openEditMode(tester, onTrackUpdated: (t) => updatedTrack = t);

        final inputFinder = find
            .byKey(const Key('inspector_edit_artist_input'))
            .first;
        await tester.ensureVisible(inputFinder);
        await tester.tap(inputFinder);
        await tester.pumpAndSettle();
        await tester.enterText(inputFinder, 'Yoko Kanno');
        await tester.pumpAndSettle();

        // Click Save directly without pressing Enter or Add.
        final saveButton = find.byKey(const Key('inspector_save_button')).first;
        await tester.ensureVisible(saveButton);
        await tester.tap(saveButton);
        await tester.pump(const Duration(milliseconds: 300));

        final confirmButton = find.text('Confirm & Save');
        expect(confirmButton, findsOneWidget);
        await tester.tap(confirmButton);
        await tester.pumpAndSettle();

        expect(musicService.setTrackArtistsCalls.length, 1);
        final sent = musicService.setTrackArtistsCalls.single;
        expect(sent.length, 3);
        expect(sent[0].artistId, primaryArtist.id);
        expect(sent[1].artistId, secondArtist.id);
        expect(sent[2].artistId, thirdArtist.id);
        expect(sent[2].position, 2);

        expect(updatedTrack, isNotNull);
        expect(updatedTrack!.artistName, contains('Yoko Kanno'));
      },
    );

    testWidgets(
      'async getTrackArtists load race replaces synthetic fallback cleanly and guards Save while loading',
      (tester) async {
        final delayed = Completer<List<TrackArtistCredit>>();
        addTearDown(() {
          if (!delayed.isCompleted) delayed.complete(const []);
        });
        musicService.getTrackArtistsCompleters[track.id] = delayed;

        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _wrapDrawer(
            width: 1280,
            height: 900,
            child: AudioInspectorDrawer(
              track: track,
              musicService: musicService,
              onClose: () {},
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));

        await tester.tap(find.byKey(const Key('inspector_edit_button')).first);
        await tester.pump(const Duration(milliseconds: 200));

        // Add a new artist while getTrackArtists is still in flight.
        final inputFinder = find
            .byKey(const Key('inspector_edit_artist_input'))
            .first;
        await tester.enterText(inputFinder, 'Yoko Kanno');
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(
          find.byKey(const Key('inspector_add_artist_button')).first,
        );
        await tester.pump(const Duration(milliseconds: 100));

        // Tapping Save while still loading must be guarded (no dialog/RPC).
        final saveButton = find.byKey(const Key('inspector_save_button')).first;
        await tester.ensureVisible(saveButton);
        expect(tester.widget<LyraButton>(saveButton).onPressed, isNull);
        // Save button is disabled while loading and rejects pointer hit-testing.
        await tester.tap(saveButton, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('Confirm & Save'), findsNothing);
        expect(musicService.setTrackArtistsCalls, isEmpty);

        // Now resolve getTrackArtists with the real 2-artist credits.
        delayed.complete([
          TrackArtistCredit(
            artistId: primaryArtist.id,
            name: primaryArtist.displayName,
            role: 'main',
            position: 0,
          ),
          TrackArtistCredit(
            artistId: secondArtist.id,
            name: secondArtist.displayName,
            role: 'featured',
            position: 1,
          ),
        ]);
        await tester.pumpAndSettle();

        // Synthetic compound string must be replaced; real credits + user chip kept.
        expect(
          find.descendant(
            of: find.byKey(const Key('inspector_multi_artist_editor')),
            matching: find.text('Joe Hisaishi, Ryuichi Sakamoto'),
          ),
          findsNothing,
        );
        expect(find.byKey(const Key('inspector_artist_row_0')), findsOneWidget);
        expect(find.byKey(const Key('inspector_artist_row_1')), findsOneWidget);
        expect(find.byKey(const Key('inspector_artist_row_2')), findsOneWidget);

        // Saving now sends the 3 real artists, never the synthetic compound string.
        await tester.ensureVisible(saveButton);
        await tester.tap(saveButton);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Confirm & Save'));
        await tester.pumpAndSettle();

        expect(musicService.setTrackArtistsCalls.length, 1);
        final sent = musicService.setTrackArtistsCalls.single;
        expect(sent.length, 3);
        expect(sent[0].artistId, primaryArtist.id);
        expect(sent[0].role, 'main');
        expect(sent[1].artistId, secondArtist.id);
        expect(sent[1].role, 'featured');
        expect(sent[2].artistId, thirdArtist.id);
      },
    );

    testWidgets(
      'partial RPC failure syncs savedTrack and displays error banner when SetTrackArtists fails',
      (tester) async {
        Track? syncedTrack;
        await openEditMode(tester, onTrackUpdated: (t) => syncedTrack = t);

        // Update both title (UpdateTrack) and artists (SetTrackArtists).
        final titleInput = find
            .byKey(const Key('inspector_edit_title_input'))
            .first;
        await tester.ensureVisible(titleInput);
        await tester.enterText(titleInput, 'Synced Title After Partial Fail');
        await tester.pumpAndSettle();

        final artistInput = find
            .byKey(const Key('inspector_edit_artist_input'))
            .first;
        await tester.ensureVisible(artistInput);
        await tester.enterText(artistInput, 'Yoko Kanno');
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('inspector_add_artist_button')).first,
        );
        await tester.pumpAndSettle();

        musicService.failSetTrackArtists = true;

        final saveButton = find.byKey(const Key('inspector_save_button')).first;
        await tester.ensureVisible(saveButton);
        await tester.tap(saveButton);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Confirm & Save'));
        await tester.pumpAndSettle();

        // UpdateTrack succeeded -> syncedTrack notified with updated title.
        expect(syncedTrack, isNotNull);
        expect(syncedTrack!.title, 'Synced Title After Partial Fail');

        // Error banner clearly reports partial failure and stays in edit mode.
        final errorBanner = find.byKey(
          const Key('inspector_save_error_banner'),
        );
        expect(errorBanner, findsOneWidget);
        expect(
          find.descendant(
            of: errorBanner,
            matching: find.textContaining(
              'Track metadata saved, but updating artists failed',
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('inspector_multi_artist_editor')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'renders cleanly in Light Mode theme without layout or contrast exceptions',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _wrapDrawer(
            width: 1280,
            height: 900,
            themeMode: ThemeMode.light,
            child: AudioInspectorDrawer(
              track: track,
              musicService: musicService,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('inspector_edit_button')).first);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('inspector_multi_artist_editor')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('inspector_artist_row_0')), findsOneWidget);
        expect(find.byKey(const Key('inspector_artist_row_1')), findsOneWidget);
      },
    );

    testWidgets(
      'invokes onTrackArtistsUpdated when multi-artist credits are saved',
      (tester) async {
        var artistRefreshCalls = 0;
        await openEditMode(
          tester,
          onTrackArtistsUpdated: () => artistRefreshCalls++,
        );

        final inputFinder = find
            .byKey(const Key('inspector_edit_artist_input'))
            .first;
        await tester.ensureVisible(inputFinder);
        await tester.tap(inputFinder);
        await tester.pumpAndSettle();
        await tester.enterText(inputFinder, 'Yoko Kanno');
        await tester.pumpAndSettle();

        final addButton = find
            .byKey(const Key('inspector_add_artist_button'))
            .first;
        await tester.tap(addButton);
        await tester.pumpAndSettle();

        final saveButton = find.byKey(const Key('inspector_save_button')).first;
        await tester.ensureVisible(saveButton);
        await tester.tap(saveButton);
        await tester.pump(const Duration(milliseconds: 300));

        await tester.tap(find.text('Confirm & Save'));
        await tester.pumpAndSettle();

        expect(musicService.setTrackArtistsCalls.length, 1);
        expect(artistRefreshCalls, 1);
      },
    );

    testWidgets(
      'InspectorMultiArtistEditor renders cleanly at 360px and 480px widths without overflow or Material dependency',
      (tester) async {
        for (final width in const [360.0, 480.0]) {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          await openEditMode(tester, width: width, height: 800);
          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const Key('inspector_multi_artist_editor')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('inspector_artist_row_0')),
            findsOneWidget,
          );

          final inputFinder = find
              .byKey(const Key('inspector_edit_artist_input'))
              .first;
          await tester.ensureVisible(inputFinder);
          await tester.tap(inputFinder);
          await tester.pumpAndSettle();
          await tester.enterText(inputFinder, 'Yoko');
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('inspector_artist_autocomplete_overlay')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        }

        // Also mount InspectorMultiArtistEditor directly without a Material/Scaffold ancestor.
        final inputController = TextEditingController();
        final inputFocusNode = FocusNode();
        addTearDown(inputController.dispose);
        addTearDown(inputFocusNode.dispose);

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: MediaQuery(
              data: const MediaQueryData(size: Size(360, 600)),
              child: Overlay(
                initialEntries: [
                  OverlayEntry(
                    builder: (_) => _ManagedThemeScope(
                      themeMode: ThemeMode.dark,
                      performance: const LyraPerformanceConfig.high(),
                      child: Align(
                        alignment: Alignment.topLeft,
                        child: SizedBox(
                          width: 360,
                          height: 600,
                          child: InspectorMultiArtistEditor(
                            artists: const [
                              TrackArtistCredit(
                                artistId: 'a1',
                                name: 'Joe Hisaishi',
                                role: 'main',
                                position: 0,
                              ),
                            ],
                            availableArtists: const [
                              Artist(id: 'a2', name: 'Yoko Kanno'),
                            ],
                            availableAliases: const [],
                            inputController: inputController,
                            inputFocusNode: inputFocusNode,
                            tokens: LyraThemeTokens.dark(),
                            onChanged: (_) {},
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(Material), findsNothing);
        expect(
          find.byKey(const Key('inspector_multi_artist_editor')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'saving artist edit on legacy MusicService (non-ArtistGovernanceService) exits edit mode cleanly without UnsupportedError',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final legacyService = _LegacyMusicService(musicService);
        expect(legacyService is ArtistGovernanceService, isFalse);

        Track? updatedTrack;
        var artistsUpdatedCallbacks = 0;

        await tester.pumpWidget(
          _wrapDrawer(
            width: 1280,
            height: 900,
            child: AudioInspectorDrawer(
              track: track,
              musicService: legacyService,
              onClose: () {},
              onTrackUpdated: (t) => updatedTrack = t,
              onTrackArtistsUpdated: () => artistsUpdatedCallbacks++,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('inspector_edit_button')).first);
        await tester.pumpAndSettle();

        final inputFinder = find
            .byKey(const Key('inspector_edit_artist_input'))
            .first;
        await tester.ensureVisible(inputFinder);
        await tester.tap(inputFinder);
        await tester.pumpAndSettle();
        await tester.enterText(inputFinder, 'Yoko');
        await tester.pumpAndSettle();

        final canonicalOption = find.byKey(
          Key('inspector_artist_option_${thirdArtist.id}'),
        );
        expect(canonicalOption, findsOneWidget);
        await tester.tap(canonicalOption);
        await tester.pumpAndSettle();

        final saveBtn = find.byKey(const Key('inspector_save_button')).first;
        await tester.ensureVisible(saveBtn);
        await tester.tap(saveBtn);
        await tester.pump(const Duration(milliseconds: 300));

        final confirmBtn = find.text('Confirm & Save');
        expect(confirmBtn, findsOneWidget);
        await tester.tap(confirmBtn);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(legacyService.updateTrackCallCount, 1);
        expect(legacyService.lastSyncArtistRelation, isTrue);
        expect(artistsUpdatedCallbacks, 1);
        expect(updatedTrack, isNotNull);
        expect(updatedTrack!.artistName, contains('Yoko Kanno'));
        // Cleanly exited edit mode with no error banner
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is LyraButton && w.key == const Key('inspector_edit_button'),
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining(
            'Track metadata saved, but updating artists failed',
          ),
          findsNothing,
        );
      },
    );

    testWidgets(
      'InspectorMultiArtistEditor autocomplete overlay uses dark shadow in light mode and empty shadow when UiShadowQuality.off',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        // Light mode with high shadows -> must use dark zinc950 shadow, not tokens.background
        await tester.pumpWidget(
          _wrapDrawer(
            width: 1280,
            height: 900,
            themeMode: ThemeMode.light,
            child: AudioInspectorDrawer(
              track: track,
              musicService: musicService,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('inspector_edit_button')).first);
        await tester.pumpAndSettle();

        final inputFinder = find
            .byKey(const Key('inspector_edit_artist_input'))
            .first;
        await tester.ensureVisible(inputFinder);
        await tester.tap(inputFinder);
        await tester.pumpAndSettle();
        await tester.enterText(inputFinder, 'Yoko');
        await tester.pumpAndSettle();

        final overlayFinder = find.byKey(
          const Key('inspector_artist_autocomplete_overlay'),
        );
        expect(overlayFinder, findsOneWidget);
        final lightContainer = tester.widget<Container>(overlayFinder);
        final lightDecoration = lightContainer.decoration! as BoxDecoration;
        expect(lightDecoration.boxShadow, isNotEmpty);
        final lightTokens = LyraThemeTokens.light();
        expect(
          lightDecoration.boxShadow!.first.color,
          equals(LyraColors.zinc950.withValues(alpha: 0.14)),
        );
        expect(
          lightDecoration.boxShadow!.first.color,
          isNot(equals(lightTokens.background.withValues(alpha: 0.35))),
        );

        // Rebuild with UiShadowQuality.off -> empty boxShadow
        await tester.pumpWidget(
          _wrapDrawer(
            width: 1280,
            height: 900,
            themeMode: ThemeMode.light,
            performance: const LyraPerformanceConfig(
              shadowQuality: UiShadowQuality.off,
            ),
            child: AudioInspectorDrawer(
              track: track,
              musicService: musicService,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        final offContainer = tester.widget<Container>(overlayFinder);
        final offDecoration = offContainer.decoration! as BoxDecoration;
        expect(offDecoration.boxShadow, isEmpty);
      },
    );

    testWidgets(
      'dirty fallback merge preserves user deletions/role edits and unmounting inside onTrackUpdated does not throw',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        final bridge = _createMultiArtistStubBridge();
        addTearDown(bridge.dispose);
        await bridge.initialize();
        final musicService = _TrackingGovernanceMusicService(bridge: bridge);
        addTearDown(musicService.dispose);
        final primaryArtist = await musicService.createArtist(
          name: 'Joe Hisaishi',
        );
        final tracks = await musicService.getTracks();
        final track = tracks.first.copyWith(artistName: 'Joe Hisaishi');

        final delayed = Completer<List<TrackArtistCredit>>();
        addTearDown(() {
          if (!delayed.isCompleted) delayed.complete(const []);
        });
        musicService.getTrackArtistsCompleters[track.id] = delayed;

        await tester.pumpWidget(
          _wrapDrawer(
            width: 1280,
            height: 900,
            child: AudioInspectorDrawer(
              track: track,
              musicService: musicService,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('inspector_edit_button')).first);
        await tester.pumpAndSettle();

        // Delete the fallback artist and add a new artist while getTrackArtists is still in flight.
        final remove0 = find
            .byKey(const Key('inspector_artist_remove_0'))
            .first;
        await tester.ensureVisible(remove0);
        await tester.pumpAndSettle();
        await tester.tap(remove0);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('inspector_edit_artist_input')).first,
          'Yoko Kanno',
        );
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(
          find.byKey(const Key('inspector_add_artist_button')).first,
        );
        await tester.pump(const Duration(milliseconds: 100));

        // Now resolve getTrackArtists with Joe Hisaishi — must NOT restore deleted Joe Hisaishi!
        delayed.complete([
          TrackArtistCredit(
            artistId: primaryArtist.id,
            name: primaryArtist.displayName,
            role: 'main',
            position: 0,
          ),
        ]);
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byKey(const Key('inspector_multi_artist_editor')),
            matching: find.text('Joe Hisaishi'),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('inspector_multi_artist_editor')),
            matching: find.text('Yoko Kanno'),
          ),
          findsOneWidget,
        );

        // Unmounting drawer synchronously inside onTrackUpdated during _saveEditing must not throw.
        final showDrawer = ValueNotifier<bool>(true);
        addTearDown(showDrawer.dispose);
        musicService.getTrackArtistsCompleters.remove(track.id);
        await tester.pumpWidget(
          _wrapDrawer(
            width: 1280,
            height: 900,
            child: ValueListenableBuilder<bool>(
              valueListenable: showDrawer,
              builder: (_, visible, _) => visible
                  ? AudioInspectorDrawer(
                      track: track,
                      musicService: musicService,
                      onTrackUpdated: (_) => showDrawer.value = false,
                      onClose: () {},
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('inspector_edit_button')).first);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('inspector_edit_title_input')).first,
          'Updated Title',
        );
        await tester.pump();
        final saveBtn = find.byKey(const Key('inspector_save_button')).first;
        await tester.ensureVisible(saveBtn);
        await tester.tap(saveBtn);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Confirm & Save'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(showDrawer.value, isFalse);
      },
    );

    testWidgets(
      'stale getArtists autocomplete response across catalogRevision bump is discarded',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final staleCompleter = Completer<List<Artist>>();
        final freshCompleter = Completer<List<Artist>>();
        addTearDown(() {
          if (!staleCompleter.isCompleted) staleCompleter.complete(const []);
          if (!freshCompleter.isCompleted) freshCompleter.complete(const []);
        });
        var getArtistsCallCount = 0;
        musicService.onGetArtists = () {
          getArtistsCallCount++;
          if (getArtistsCallCount == 1) return staleCompleter.future;
          if (getArtistsCallCount == 2) return freshCompleter.future;
          return Future.value(const <Artist>[]);
        };

        final catalogRevision = ValueNotifier<int>(0);
        addTearDown(catalogRevision.dispose);

        await tester.pumpWidget(
          _wrapDrawer(
            width: 1280,
            height: 900,
            child: ValueListenableBuilder<int>(
              valueListenable: catalogRevision,
              builder: (_, rev, _) => AudioInspectorDrawer(
                track: track,
                musicService: musicService,
                catalogRevision: rev,
                onClose: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Enter edit mode -> triggers _fetchAutocompleteSuggestions #1 (staleCompleter)
        await tester.tap(find.byKey(const Key('inspector_edit_button')).first);
        await tester.pump();
        await tester.pump();
        expect(getArtistsCallCount, 1);

        // Bump catalogRevision -> triggers _fetchAutocompleteSuggestions #2 (freshCompleter)
        catalogRevision.value = 1;
        await tester.pump();
        await tester.pump();
        expect(getArtistsCallCount, 2);

        // Complete newer response FIRST
        freshCompleter.complete(const [
          Artist(id: 'art_fresh', name: 'Fresh Artist', role: 'Artist'),
        ]);
        await tester.pumpAndSettle();

        // Complete older response SECOND -> must be discarded!
        staleCompleter.complete(const [
          Artist(id: 'art_stale', name: 'Stale Artist', role: 'Artist'),
        ]);
        await tester.pumpAndSettle();

        final inputFinder = find
            .byKey(const Key('inspector_edit_artist_input'))
            .first;
        await tester.ensureVisible(inputFinder);
        await tester.tap(inputFinder);
        await tester.pumpAndSettle();
        await tester.enterText(inputFinder, 'Artist');
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('inspector_artist_option_art_fresh')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('inspector_artist_option_art_stale')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'switching tracks during in-flight save still invokes parent catalog callbacks while inspector shows new track',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final tracks = await musicService.getTracks();
        final trackB = tracks.firstWhere((t) => t.id != track.id);

        final activeTrack = ValueNotifier<Track>(track);
        addTearDown(activeTrack.dispose);

        final updatedTracks = <Track>[];
        final updatedForAlbum = <(Track, String?)>[];
        var artistsUpdatedCount = 0;

        await tester.pumpWidget(
          _wrapDrawer(
            width: 1280,
            height: 900,
            child: ValueListenableBuilder<Track>(
              valueListenable: activeTrack,
              builder: (_, current, _) => AudioInspectorDrawer(
                track: current,
                musicService: musicService,
                onClose: () {},
                onTrackUpdated: updatedTracks.add,
                onTrackUpdatedForAlbum: (t, albumId) =>
                    updatedForAlbum.add((t, albumId)),
                onTrackArtistsUpdated: () => artistsUpdatedCount++,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('inspector_edit_button')).first);
        await tester.pumpAndSettle();

        final titleInput = find
            .byKey(const Key('inspector_edit_title_input'))
            .first;
        await tester.ensureVisible(titleInput);
        await tester.enterText(titleInput, 'Track A Saved In Background');
        await tester.pumpAndSettle();

        final artistInput = find
            .byKey(const Key('inspector_edit_artist_input'))
            .first;
        await tester.ensureVisible(artistInput);
        await tester.enterText(artistInput, 'Yoko Kanno');
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('inspector_add_artist_button')).first,
        );
        await tester.pumpAndSettle();

        final gate = Completer<void>();
        addTearDown(() {
          if (!gate.isCompleted) gate.complete();
        });
        musicService.updateTrackGate = gate;

        final saveButton = find.byKey(const Key('inspector_save_button')).first;
        await tester.ensureVisible(saveButton);
        await tester.tap(saveButton);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Confirm & Save'));
        await tester.pump(const Duration(milliseconds: 100));

        // Switch inspector to Track B while Track A's save is still in flight.
        activeTrack.value = trackB;
        await tester.pumpAndSettle();
        expect(find.text(trackB.displayTitle), findsWidgets);

        // Complete Track A's backend commit.
        gate.complete();
        await tester.pumpAndSettle();

        // Parent catalog notifications must still fire with Track A's saved data.
        // onTrackUpdatedForAlbum is mutually exclusive with onTrackUpdated.
        expect(updatedTracks, isEmpty);
        expect(updatedForAlbum.length, 1);
        expect(updatedForAlbum.single.$1.id, track.id);
        expect(updatedForAlbum.single.$1.title, 'Track A Saved In Background');
        expect(updatedForAlbum.single.$1.artistName, contains('Yoko Kanno'));
        expect(artistsUpdatedCount, 1);

        // Inspector must continue displaying Track B without being clobbered.
        expect(find.text(trackB.displayTitle), findsWidgets);
        expect(find.text('Track A Saved In Background'), findsNothing);
      },
    );

    testWidgets(
      'multi-artist editor controls ignore taps and are disabled while save is in flight',
      (tester) async {
        await openEditMode(tester);

        // Make form dirty so Save is enabled.
        final titleInput = find
            .byKey(const Key('inspector_edit_title_input'))
            .first;
        await tester.ensureVisible(titleInput);
        await tester.enterText(titleInput, 'In-Flight Lock Test');
        await tester.pumpAndSettle();

        final gate = Completer<void>();
        addTearDown(() {
          if (!gate.isCompleted) gate.complete();
        });
        musicService.updateTrackGate = gate;

        final saveButton = find.byKey(const Key('inspector_save_button')).first;
        await tester.ensureVisible(saveButton);
        await tester.tap(saveButton);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Confirm & Save'));
        await tester.pump(const Duration(milliseconds: 100));

        // Verify editor and its sub-controls are disabled while saving.
        final editorWidget = tester.widget<InspectorMultiArtistEditor>(
          find.byType(InspectorMultiArtistEditor),
        );
        expect(editorWidget.enabled, isFalse);

        final artistInputWidget = tester.widget<LyraInput>(
          find.byKey(const Key('inspector_edit_artist_input')).first,
        );
        expect(artistInputWidget.enabled, isFalse);

        final roleSelectWidget = tester.widget<LyraSelect<String>>(
          find.byKey(const Key('inspector_artist_role_0')).first,
        );
        expect(roleSelectWidget.enabled, isFalse);

        // Attempt to tap remove, reorder, and role controls while saving.
        final remove0 = find.byKey(const Key('inspector_artist_remove_0'));
        final moveUp1 = find.byKey(const Key('inspector_artist_move_up_1'));
        final moveDown0 = find.byKey(const Key('inspector_artist_move_down_0'));
        final role0 = find.byKey(const Key('inspector_artist_role_0')).first;
        for (final control in [remove0, moveUp1, moveDown0, role0]) {
          await tester.ensureVisible(control);
          // Disabled controls are wrapped in IgnorePointer/disabled semantics while saving.
          await tester.tap(control, warnIfMissed: false);
        }
        await tester.pump(const Duration(milliseconds: 100));
        expect(musicService.setTrackArtistsCalls, isEmpty);

        // Rows must remain untouched and role dropdown must not open.
        expect(find.byKey(const Key('inspector_artist_row_0')), findsOneWidget);
        expect(find.byKey(const Key('inspector_artist_row_1')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('inspector_artist_row_0')),
            matching: find.text('Joe Hisaishi'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('inspector_artist_row_1')),
            matching: find.text('Ryuichi Sakamoto'),
          ),
          findsOneWidget,
        );
        expect(find.text('Remixer'), findsNothing);

        // Cleanly finish the in-flight save.
        gate.complete();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'read-only inspector summary formats multi-artist credits in position order with non-main roles annotated',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        // Return credits out of position order to verify position sorting,
        // and include main, featured, and composer roles.
        final completer = Completer<List<TrackArtistCredit>>();
        addTearDown(() {
          if (!completer.isCompleted) completer.complete(const []);
        });
        musicService.getTrackArtistsCompleters[track.id] = completer;

        await tester.pumpWidget(
          _wrapDrawer(
            width: 1280,
            height: 900,
            child: AudioInspectorDrawer(
              track: track,
              musicService: musicService,
              onClose: () {},
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));

        completer.complete([
          TrackArtistCredit(
            artistId: thirdArtist.id,
            name: 'Yoko Kanno',
            role: 'composer',
            position: 2,
          ),
          TrackArtistCredit(
            artistId: primaryArtist.id,
            name: 'Joe Hisaishi',
            role: 'main',
            position: 0,
          ),
          TrackArtistCredit(
            artistId: secondArtist.id,
            name: 'Ryuichi Sakamoto',
            role: 'featured',
            position: 1,
          ),
        ]);
        await tester.pumpAndSettle();

        final expectedArtists =
            'Joe Hisaishi, Ryuichi Sakamoto (Featured), Yoko Kanno (Composer)';
        expect(find.textContaining(expectedArtists), findsOneWidget);
        expect(find.textContaining('Joe Hisaishi (Main)'), findsNothing);
      },
    );

    testWidgets(
      'offline save (musicService == null) updates summary header and persists artist credits on re-entering edit mode',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        Track? updatedTrack;
        await tester.pumpWidget(
          _wrapDrawer(
            width: 1280,
            height: 900,
            child: AudioInspectorDrawer(
              track: track,
              musicService: null,
              onClose: () {},
              onTrackUpdated: (t) => updatedTrack = t,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Enter edit mode
        await tester.tap(find.byKey(const Key('inspector_edit_button')).first);
        await tester.pumpAndSettle();

        // Add a new artist credit offline
        final artistInput = find
            .byKey(const Key('inspector_edit_artist_input'))
            .first;
        await tester.ensureVisible(artistInput);
        await tester.enterText(artistInput, 'Yoko Kanno');
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('inspector_add_artist_button')).first,
        );
        await tester.pumpAndSettle();

        // Save and confirm diff dialog
        final saveButton = find.byKey(const Key('inspector_save_button')).first;
        await tester.ensureVisible(saveButton);
        await tester.tap(saveButton);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Confirm & Save'));
        await tester.pumpAndSettle();

        // Summary header and callback reflect the new artist credit
        expect(updatedTrack, isNotNull);
        expect(updatedTrack!.artistName, contains('Yoko Kanno'));
        expect(find.textContaining('Yoko Kanno'), findsWidgets);

        // Re-enter edit mode and confirm the new credits persist (not stale _originalTrackArtists)
        await tester.tap(find.byKey(const Key('inspector_edit_button')).first);
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const Key('inspector_multi_artist_editor')),
            matching: find.text('Yoko Kanno'),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'setting musicService to null while updateTrack is awaiting completes _saveEditing cleanly without null-check error',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gate = Completer<void>();
        addTearDown(() {
          if (!gate.isCompleted) gate.complete();
        });
        musicService.updateTrackGate = gate;

        MusicService? activeService = musicService;
        late StateSetter parentSetState;

        await tester.pumpWidget(
          StatefulBuilder(
            builder: (context, setState) {
              parentSetState = setState;
              return _wrapDrawer(
                width: 1280,
                height: 900,
                child: AudioInspectorDrawer(
                  track: track,
                  musicService: activeService,
                  onClose: () {},
                ),
              );
            },
          ),
        );
        await tester.pumpAndSettle();

        // Enter edit mode, modify title and add artist so both updateTrack & setTrackArtists run
        await tester.tap(find.byKey(const Key('inspector_edit_button')).first);
        await tester.pumpAndSettle();

        final titleInput = find
            .byKey(const Key('inspector_edit_title_input'))
            .first;
        await tester.ensureVisible(titleInput);
        await tester.enterText(titleInput, 'Captured Service Title');
        await tester.pumpAndSettle();

        final artistInput = find
            .byKey(const Key('inspector_edit_artist_input'))
            .first;
        await tester.ensureVisible(artistInput);
        await tester.enterText(artistInput, 'Yoko Kanno');
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('inspector_add_artist_button')).first,
        );
        await tester.pumpAndSettle();

        // Start save and confirm dialog -> pauses at updateTrackGate
        final saveButton = find.byKey(const Key('inspector_save_button')).first;
        await tester.ensureVisible(saveButton);
        await tester.tap(saveButton);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Confirm & Save'));
        await tester.pump(const Duration(milliseconds: 50));

        // Parent disconnects musicService while updateTrack is still awaiting
        parentSetState(() {
          activeService = null;
        });
        await tester.pump();

        // Complete updateTrack -> should finish setTrackArtists cleanly without throwing
        gate.complete();
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('inspector_save_error_banner')),
          findsNothing,
        );
        expect(musicService.setTrackArtistsCalls.length, 1);
      },
    );

    testWidgets(
      'InspectorMultiArtistEditor normalizes Unicode queries, supports numpadEnter, and exposes Semantics on compact icon actions',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final inputController = TextEditingController();
        final inputFocusNode = FocusNode();
        addTearDown(inputController.dispose);
        addTearDown(inputFocusNode.dispose);

        var credits = const <TrackArtistCredit>[
          TrackArtistCredit(
            artistId: 'a1',
            name: 'Joe Hisaishi',
            role: 'main',
            position: 0,
          ),
        ];

        await tester.pumpWidget(
          _wrapDrawer(
            width: 600,
            height: 600,
            child: StatefulBuilder(
              builder: (context, setState) {
                return InspectorMultiArtistEditor(
                  artists: credits,
                  availableArtists: const [
                    Artist(id: 'a_bjork', name: 'Björk'),
                    Artist(id: 'a_yoko', name: 'Yoko Kanno'),
                  ],
                  availableAliases: const [
                    ArtistAlias(
                      id: 'al1',
                      artistId: 'a_yoko',
                      artistName: 'Yoko Kanno',
                      aliasName: '菅野　よう子',
                      aliasNormalized: '菅野 よう子',
                    ),
                    ArtistAlias(
                      id: 'al2',
                      artistId: 'a_yoko',
                      artistName: 'Yoko Kanno',
                      aliasName: '菅野 よう子',
                      aliasNormalized: '菅野 よう子',
                    ),
                  ],
                  inputController: inputController,
                  inputFocusNode: inputFocusNode,
                  tokens: LyraThemeTokens.dark(),
                  onChanged: (next) => setState(() => credits = next),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Compact icon action exposes artist-identifying Semantics label
        expect(find.bySemanticsLabel('Remove Joe Hisaishi'), findsOneWidget);

        // Focus input and type decomposed Unicode "Björk" -> matches precomposed "Björk"
        // without offering a duplicate "Create" option.
        inputFocusNode.requestFocus();
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('inspector_edit_artist_input')),
          'Björk',
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('inspector_artist_autocomplete_overlay')),
          findsOneWidget,
        );
        expect(find.text('Björk'), findsOneWidget);
        expect(find.textContaining('Create'), findsNothing);

        // Press numpadEnter to commit the matched artist
        await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
        await tester.pumpAndSettle();

        expect(credits.any((c) => c.artistId == 'a_bjork'), isTrue);

        // Type normalized alias with ASCII space -> matches full-width space alias and deduplicates
        await tester.enterText(
          find.byKey(const Key('inspector_edit_artist_input')),
          '菅野 よう子',
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const Key('inspector_artist_autocomplete_overlay')),
            matching: find.textContaining('Yoko Kanno'),
          ),
          findsOneWidget,
        );
        expect(find.textContaining('Create'), findsNothing);
      },
    );

    testWidgets(
      'AudioInspectorDrawer emits affected artist IDs (before union after), expands single-credit resolved over mismatched fallback, and disambiguates same-name different-ID diff',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        // Part 1: Single-credit resolved replaces mismatched synthetic fallback during dirty edit
        final loadGate = Completer<List<TrackArtistCredit>>();
        addTearDown(() {
          if (!loadGate.isCompleted) loadGate.complete(const []);
        });
        const fallbackTrack = Track(
          id: 't_fallback',
          title: 'Track Fallback',
          artistName: 'Joe Hisaishi & Orchestra',
        );
        musicService.getTrackArtistsCompleters[fallbackTrack.id] = loadGate;

        await tester.pumpWidget(
          _wrapDrawer(
            width: 1280,
            height: 900,
            child: AudioInspectorDrawer(
              track: fallbackTrack,
              musicService: musicService,
              onClose: () {},
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        await tester.tap(find.byKey(const Key('inspector_edit_button')).first);
        await tester.pump(const Duration(milliseconds: 300));

        // Make draft dirty by adding another artist while getTrackArtists is still pending
        final fallbackArtistInput = find
            .byKey(const Key('inspector_edit_artist_input'))
            .first;
        await tester.ensureVisible(fallbackArtistInput);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.enterText(fallbackArtistInput, 'Yoko Kanno');
        await tester.pump(const Duration(milliseconds: 100));
        final fallbackAddBtn = find
            .byKey(const Key('inspector_add_artist_button'))
            .first;
        await tester.ensureVisible(fallbackAddBtn);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(fallbackAddBtn);
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byKey(const Key('inspector_artist_row_1')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('inspector_artist_row_1')),
            matching: find.text('Yoko Kanno'),
          ),
          findsOneWidget,
        );

        // Resolve getTrackArtists with a SINGLE canonical credit whose name differs from fallback
        loadGate.complete(const [
          TrackArtistCredit(
            artistId: 'art_canon',
            name: 'Joe Hisaishi',
            role: 'main',
            position: 0,
          ),
        ]);
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byKey(const Key('inspector_multi_artist_editor')),
            matching: find.text('Yoko Kanno'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('inspector_multi_artist_editor')),
            matching: find.text('Joe Hisaishi'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('inspector_multi_artist_editor')),
            matching: find.text('Joe Hisaishi & Orchestra'),
          ),
          findsNothing,
        );

        // Part 2: Same-name different-ID replacement shows disambiguated diff & emits before U after IDs
        Set<String>? emittedIds;
        final homonymBridge = _createMultiArtistStubBridge();
        addTearDown(homonymBridge.dispose);
        await homonymBridge.initialize();
        final homonymService = _TrackingGovernanceMusicService(
          bridge: homonymBridge,
        );
        addTearDown(homonymService.dispose);
        final createdJw1 = await homonymService.createArtist(
          name: 'John Williams',
        );
        final createdJw2 = await homonymService.createArtist(
          name: 'John Williams',
        );
        final jw1Id = createdJw1.id;
        final jw2Id = createdJw2.id;
        homonymService.onGetArtists = () async => [
          Artist(id: jw1Id, name: 'John Williams'),
          Artist(id: jw2Id, name: 'John Williams'),
        ];
        final homonymLoad = Completer<List<TrackArtistCredit>>()
          ..complete([
            TrackArtistCredit(
              artistId: jw1Id,
              name: 'John Williams',
              role: 'main',
              position: 0,
            ),
          ]);
        homonymService.getTrackArtistsCompleters[track.id] = homonymLoad;

        await tester.pumpWidget(
          _wrapDrawer(
            width: 1280,
            height: 900,
            child: AudioInspectorDrawer(
              key: const ValueKey('homonym_drawer'),
              track: track.copyWith(artistName: 'John Williams'),
              musicService: homonymService,
              onClose: () {},
              onTrackArtistsUpdatedWithIds: (ids) => emittedIds = ids,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final homonymEditBtn = find
            .byKey(const Key('inspector_edit_button'))
            .first;
        await tester.ensureVisible(homonymEditBtn);
        await tester.pumpAndSettle();
        await tester.tap(homonymEditBtn);
        await tester.pumpAndSettle();

        // Remove jw1Id and add jw2Id via autocomplete
        await tester.tap(
          find.byKey(const Key('inspector_artist_remove_0')).first,
        );
        await tester.pumpAndSettle();

        final artistInput = find
            .byKey(const Key('inspector_edit_artist_input'))
            .first;
        await tester.tap(artistInput);
        await tester.pumpAndSettle();
        await tester.enterText(artistInput, 'John Williams');
        await tester.pumpAndSettle();

        // Verify both disambiguated homonym options render and tap the second (jw2Id)
        final overlayFinder = find.byKey(
          const Key('inspector_artist_autocomplete_overlay'),
        );
        expect(
          find.descendant(
            of: overlayFinder,
            matching: find.textContaining('John Williams'),
          ),
          findsNWidgets(2),
        );
        final jw1Option = find.byKey(Key('inspector_artist_option_$jw1Id'));
        final jw2Option = find.byKey(Key('inspector_artist_option_$jw2Id'));
        expect(jw1Option, findsOneWidget);
        expect(jw2Option, findsOneWidget);
        await tester.tap(jw2Option);
        await tester.pumpAndSettle();

        // Click Save -> diff dialog must distinguish [#$jw1Id] vs [#$jw2Id]
        final saveButton = find.byKey(const Key('inspector_save_button')).first;
        await tester.ensureVisible(saveButton);
        await tester.tap(saveButton);
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.textContaining('[#$jw1Id]'), findsOneWidget);
        expect(find.textContaining('[#$jw2Id]'), findsOneWidget);

        await tester.tap(find.text('Confirm & Save'));
        await tester.pumpAndSettle();

        expect(emittedIds, containsAll(<String>{jw1Id, jw2Id}));
      },
    );

    testWidgets(
      'AudioInspectorDrawer reconciles deleted artistId in dirty _draftTrackArtists on external merge/split',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final bridge = _createMultiArtistStubBridge();
        addTearDown(bridge.dispose);
        await bridge.initialize();
        final service = _TrackingGovernanceMusicService(bridge: bridge);
        addTearDown(service.dispose);
        final tracks = await service.getTracks();
        final track = tracks.first;
        final keepArtist = await service.createArtist(name: 'Keeper');
        final newSameNameArtist = await service.createArtist(
          name: 'Same Name Band',
        );
        final canonArtist = await service.createArtist(name: 'Canonical Band');

        // Initial load: art_old (will be merged/deleted), keepArtist (remains), art_old_same_name (same name, new ID)
        final initialLoad = Completer<List<TrackArtistCredit>>()
          ..complete([
            const TrackArtistCredit(
              artistId: 'art_old_deleted',
              name: 'Old Band',
              role: 'main',
              position: 0,
            ),
            TrackArtistCredit(
              artistId: keepArtist.id,
              name: 'Keeper',
              role: 'featured',
              position: 1,
            ),
            const TrackArtistCredit(
              artistId: 'art_old_same_name',
              name: 'Same Name Band',
              role: 'producer',
              position: 2,
            ),
          ]);
        service.getTrackArtistsCompleters[track.id] = initialLoad;

        await tester.pumpWidget(
          _wrapDrawer(
            width: 1280,
            height: 900,
            child: AudioInspectorDrawer(
              track: track,
              musicService: service,
              catalogRevision: 1,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Enter edit mode and dirty _draftTrackArtists by adding a new artist
        await tester.tap(find.byKey(const Key('inspector_edit_button')).first);
        await tester.pumpAndSettle();

        final artistInput = find
            .byKey(const Key('inspector_edit_artist_input'))
            .first;
        await tester.ensureVisible(artistInput);
        await tester.enterText(artistInput, 'User Added Guest');
        await tester.pumpAndSettle();
        final addArtistBtn = find
            .byKey(const Key('inspector_add_artist_button'))
            .first;
        await tester.ensureVisible(addArtistBtn);
        await tester.tap(addArtistBtn);
        await tester.pumpAndSettle();
        expect(find.text('User Added Guest'), findsOneWidget);

        // Simulate external merge/split: art_old_deleted replaced by canonArtist,
        // art_old_same_name replaced by newSameNameArtist, keepArtist stays.
        final postMergeLoad = Completer<List<TrackArtistCredit>>()
          ..complete([
            TrackArtistCredit(
              artistId: canonArtist.id,
              name: 'Canonical Band',
              role: 'main',
              position: 0,
            ),
            TrackArtistCredit(
              artistId: keepArtist.id,
              name: 'Keeper',
              role: 'featured',
              position: 1,
            ),
            TrackArtistCredit(
              artistId: newSameNameArtist.id,
              name: 'Same Name Band',
              role: 'producer',
              position: 2,
            ),
          ]);
        service.getTrackArtistsCompleters[track.id] = postMergeLoad;

        // Bump catalogRevision while editing -> triggers _loadTrackArtists(resetDraft: false)
        await tester.pumpWidget(
          _wrapDrawer(
            width: 1280,
            height: 900,
            child: AudioInspectorDrawer(
              track: track,
              musicService: service,
              catalogRevision: 2,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        service.setTrackArtistsCalls.clear();
        final saveButton = find.byKey(const Key('inspector_save_button')).first;
        await tester.ensureVisible(saveButton);
        await tester.tap(saveButton);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Confirm & Save'));
        await tester.pumpAndSettle();

        expect(service.setTrackArtistsCalls, hasLength(1));
        final savedInputs = service.setTrackArtistsCalls.single;
        expect(savedInputs, hasLength(4));
        // Deleted art_old_deleted must have stale artistId stripped so it resolves by name
        expect(savedInputs[0].artistId, isNull);
        expect(savedInputs[0].name, 'Old Band');
        // Unchanged keepArtist keeps its ID
        expect(savedInputs[1].artistId, keepArtist.id);
        // Same-name artist remaps to newSameNameArtist.id
        expect(savedInputs[2].artistId, newSameNameArtist.id);
        // User-added draft entry preserved
        expect(savedInputs[3].artistId, isNull);
        expect(savedInputs[3].name, 'User Added Guest');
      },
    );
  });

  group('Lightweight-Stub Regression Coverage', () {
    testWidgets(
      'switching tracks during in-flight save invokes onTrackUpdated when onTrackUpdatedForAlbum is absent',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const trackA = Track(
          id: 'trk-a',
          title: 'Track A',
          artistName: 'Joe Hisaishi',
        );
        const trackB = Track(
          id: 'trk-b',
          title: 'Track B',
          artistName: 'Yoko Kanno',
        );

        final gate = Completer<void>();
        addTearDown(() {
          if (!gate.isCompleted) gate.complete();
        });
        final stubService = _LightweightInspectorStubMusicService(
          updateTrackGate: gate,
          trackArtistsById: {
            'trk-a': const [
              TrackArtistCredit(
                artistId: 'art-1',
                name: 'Joe Hisaishi',
                role: 'main',
                position: 0,
              ),
            ],
            'trk-b': const [
              TrackArtistCredit(
                artistId: 'art-2',
                name: 'Yoko Kanno',
                role: 'main',
                position: 0,
              ),
            ],
          },
        );
        addTearDown(stubService.dispose);

        final activeTrack = ValueNotifier<Track>(trackA);
        addTearDown(activeTrack.dispose);

        final updatedTracks = <Track>[];
        var artistsUpdatedCount = 0;

        await tester.pumpWidget(
          _wrapDrawer(
            width: 1280,
            height: 900,
            child: ValueListenableBuilder<Track>(
              valueListenable: activeTrack,
              builder: (_, current, _) => AudioInspectorDrawer(
                track: current,
                musicService: stubService,
                onClose: () {},
                onTrackUpdated: updatedTracks.add,
                onTrackArtistsUpdated: () => artistsUpdatedCount++,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('inspector_edit_button')).first);
        await tester.pumpAndSettle();

        final titleInput = find
            .byKey(const Key('inspector_edit_title_input'))
            .first;
        await tester.ensureVisible(titleInput);
        await tester.enterText(titleInput, 'Track A Updated Solo Callback');
        await tester.pumpAndSettle();

        final saveButton = find.byKey(const Key('inspector_save_button')).first;
        await tester.ensureVisible(saveButton);
        await tester.tap(saveButton);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Confirm & Save'));
        await tester.pump(const Duration(milliseconds: 100));

        // Switch to Track B while Track A's save is in flight.
        activeTrack.value = trackB;
        await tester.pumpAndSettle();

        gate.complete();
        await tester.pumpAndSettle();

        expect(updatedTracks, hasLength(1));
        expect(updatedTracks.single.id, 'trk-a');
        expect(updatedTracks.single.title, 'Track A Updated Solo Callback');
        expect(artistsUpdatedCount, 0);
        expect(find.text('Track A Updated Solo Callback'), findsNothing);
      },
    );

    test(
      'CoreMusicService.updateTrack hydrates mixed-case performer roles case-insensitively like AudioInspectorDrawer',
      () async {
        final stubBridge = _StubJoinArtistsLyraBridge();
        addTearDown(stubBridge.dispose);
        final service = CoreMusicService(bridge: stubBridge);
        addTearDown(service.dispose);

        const track = Track(
          id: 'trk-case',
          title: 'Mixed Case Roles',
          artistName: 'Joe Hisaishi',
        );

        final updated = await service.updateTrack(
          track,
          syncAlbumRelation: false,
          syncArtistRelation: false,
        );

        // Mixed-case ' Featured ' must be treated identically to 'featured'
        // while 'Remixer' is excluded because performer credits exist.
        expect(updated.artistName, equals('Joe Hisaishi, Ryuichi Sakamoto'));
      },
    );

    test(
      'LibraryTrackItem.fromJson hydrates mixed-case performer roles case-insensitively like CoreMusicService.updateTrack',
      () {
        final item = LibraryTrackItem.fromJson({
          'id': 'trk-lib-case',
          'title': 'Mixed Case Library Roles',
          'artists': [
            {
              'artist_id': 'a1',
              'name': 'Joe Hisaishi',
              'role': ' Main ',
              'position': 0,
            },
            {
              'artist_id': 'a2',
              'name': 'Ryuichi Sakamoto',
              'role': ' Featured ',
              'position': 1,
            },
            {
              'artist_id': 'a3',
              'name': 'Yoko Kanno',
              'role': 'Remixer',
              'position': 2,
            },
          ],
        });

        expect(item.track.artistName, equals('Joe Hisaishi, Ryuichi Sakamoto'));
      },
    );
  });
}

/// Lightweight in-memory [MusicService] + [ArtistGovernanceService] stub
/// without any dependency on the legacy mock bridge.
class _LightweightInspectorStubMusicService
    implements MusicService, ArtistGovernanceService {
  final ValueNotifier<int> _coverRevision = ValueNotifier<int>(0);
  final Completer<void>? updateTrackGate;
  final Map<String, List<TrackArtistCredit>> trackArtistsById;

  _LightweightInspectorStubMusicService({
    this.updateTrackGate,
    this.trackArtistsById = const {},
  });

  void dispose() => _coverRevision.dispose();

  @override
  ValueListenable<int> get coverRevision => _coverRevision;

  @override
  Future<List<Artist>> getArtists({String? query}) async => const [];

  @override
  Future<List<ArtistAlias>> listArtistAliases({String? artistId}) async =>
      const [];

  @override
  Future<List<Album>> getAlbums({String? query}) async => const [];

  @override
  Future<List<Work>> getWorks({String? query}) async => const [];

  @override
  Future<List<Tag>> getTags() async => const [];

  @override
  Future<List<Tag>> getEntityTags(
    String entityId, {
    String? entityType,
  }) async => const [];

  @override
  Future<ImageAsset?> getTrackCover(String trackId) async => null;

  @override
  Future<List<ImageAsset>> getEntityImages(
    String entityId, {
    String? role,
  }) async => const [];

  @override
  Future<WaveformData> getWaveform(
    String trackIdOrPcmHash, {
    int points = 120,
  }) async => WaveformData(pcmHash: trackIdOrPcmHash, points: const []);

  @override
  Future<List<TrackArtistCredit>> getTrackArtists(String trackId) async =>
      List<TrackArtistCredit>.of(trackArtistsById[trackId] ?? const []);

  @override
  Future<List<TrackArtistCredit>> setTrackArtists(
    String trackId,
    List<TrackArtistInput> artists,
  ) async {
    return [
      for (var i = 0; i < artists.length; i++)
        TrackArtistCredit(
          artistId: artists[i].artistId ?? 'stub-art-$i',
          name: artists[i].name ?? 'Artist $i',
          role: artists[i].role ?? 'main',
          position: artists[i].position ?? i,
        ),
    ];
  }

  @override
  Future<Track> updateTrack(
    Track track, {
    bool clearWork = false,
    bool syncAlbumRelation = true,
    bool syncArtistRelation = true,
    String? targetAlbumId,
    int? previousTrackNumber,
    int? previousDiscNumber,
  }) async {
    final gate = updateTrackGate;
    if (gate != null && !gate.isCompleted) {
      await gate.future;
    }
    return track;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName.toString();
    if (name.contains('getTrackAudioVersions') ||
        name.contains('getTrackAlbums')) {
      return Future.value(const <Never>[]);
    }
    if (name.contains('getAudio') ||
        name.contains('getAsset') ||
        name.contains('getTrackLyrics')) {
      return Future.value(null);
    }
    return super.noSuchMethod(invocation);
  }
}

/// Minimal [LyraBridge] stub exercising [CoreMusicService.updateTrack]
/// artist-name hydration without the legacy mock bridge.
class _StubJoinArtistsLyraBridge implements LyraBridge {
  final StreamController<Map<String, dynamic>> _events =
      StreamController<Map<String, dynamic>>.broadcast();

  @override
  bool get isMockMode => true;

  @override
  bool get isInitialized => true;

  @override
  Stream<Map<String, dynamic>> get events => _events.stream;

  @override
  Future<void> initialize({
    String? storageRoot,
    String? dynamicLibraryPath,
  }) async {}

  @override
  Future<Map<String, dynamic>> executeCommand(
    String action, [
    Map<String, dynamic>? params,
  ]) async {
    switch (action) {
      case 'UpdateTrack':
        return {
          'track': {
            'id': params?['id'] ?? 'trk-case',
            'title': params?['title'] ?? 'Mixed Case Roles',
          },
        };
      case 'track.get_artists':
        return {
          'artists': [
            {
              'artist_id': 'a1',
              'name': 'Joe Hisaishi',
              'role': 'main',
              'position': 0,
            },
            {
              'artist_id': 'a2',
              'name': 'Ryuichi Sakamoto',
              'role': ' Featured ',
              'position': 1,
            },
            {
              'artist_id': 'a3',
              'name': 'Yoko Kanno',
              'role': 'Remixer',
              'position': 2,
            },
          ],
        };
      default:
        throw UnsupportedError('Unexpected command in stub: $action');
    }
  }

  @override
  Future<Map<String, dynamic>> rawDispatch(
    Map<dynamic, dynamic> requestPayload,
  ) => executeCommand(
    (requestPayload['command'] ?? requestPayload['action']).toString(),
    (requestPayload['params'] as Map?)?.cast<String, dynamic>(),
  );

  @override
  Future<Map<String, dynamic>> listAudioDevices() async => {'devices': []};

  @override
  Future<Map<String, dynamic>> setAudioOutputDevice(String deviceId) async =>
      {};

  @override
  Future<void> dispose() async {
    await _events.close();
  }
}

StubLyraBridge _createMultiArtistStubBridge() {
  final bridge = StubLyraBridge.permissive();
  final tracks = <String, Map<String, dynamic>>{
    'trk-001': {
      'id': 'trk-001',
      'pcm_hash':
          '7f83b1657ff1fc53b92dc18148a1d65dfc2d4b1fa3d677284addd200126d9069',
      'title': 'Hotel California (Live on MTV 1994)',
      'duration': 432000,
      'track_number': 6,
      'disc_number': 1,
      'genre': 'Classic Rock',
      'artist_name': 'Eagles',
      'album_title': 'Hell Freezes Over',
      'bit_depth': 24,
      'sample_rate': 96000,
      'format': 'FLAC',
    },
    'trk-002': {
      'id': 'trk-002',
      'pcm_hash':
          'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      'title': 'So What',
      'duration': 562000,
      'track_number': 1,
      'disc_number': 1,
      'genre': 'Modal Jazz',
      'artist_name': 'Miles Davis',
      'album_title': 'Kind of Blue',
      'bit_depth': 24,
      'sample_rate': 192000,
      'format': 'FLAC',
    },
  };
  final artists = <String, Map<String, dynamic>>{};
  final aliases = <Map<String, dynamic>>[];
  final trackArtists = <String, List<Map<String, dynamic>>>{};
  var artistSeq = 0;
  var aliasSeq = 0;

  Map<String, dynamic> ok(Object? data) => {
    'code': 200,
    'status': 'success',
    'data': data,
  };

  Map<String, dynamic> page(List<Map<String, dynamic>> items) => ok({
    'items': items,
    'total_count': items.length,
    'offset': 0,
    'limit': items.length,
  });

  String normalize(String raw) => raw.trim().toLowerCase();

  Map<String, dynamic> insertArtist(String name, {String? role}) {
    final id = 'art-${(++artistSeq).toString().padLeft(3, '0')}';
    final record = <String, dynamic>{
      'id': id,
      'name': name.trim(),
      'role': role ?? '',
      'created_at': DateTime.now().toUtc().toIso8601String(),
    };
    artists[id] = record;
    return record;
  }

  Map<String, dynamic> findOrCreateArtist(String name) {
    final target = normalize(name);
    for (final existing in artists.values) {
      if (normalize(existing['name']?.toString() ?? '') == target) {
        return existing;
      }
    }
    return insertArtist(name);
  }

  String joinCredits(List<Map<String, dynamic>> credits) {
    final performers = credits
        .where((c) {
          final role = (c['role']?.toString() ?? '').trim().toLowerCase();
          return role.isEmpty || role == 'main' || role == 'featured';
        })
        .map((c) => (c['name']?.toString() ?? '').trim())
        .where((n) => n.isNotEmpty)
        .join(', ');
    if (performers.isNotEmpty) return performers;
    return credits
        .map((c) => (c['name']?.toString() ?? '').trim())
        .where((n) => n.isNotEmpty)
        .join(', ');
  }

  bridge.onCommands({
    'ListTracks': (_) =>
        page(tracks.values.map(Map<String, dynamic>.from).toList()),
    'GetTrack': (params) {
      final id = params['id']?.toString() ?? '';
      final track = tracks[id];
      if (track == null) {
        throw LyraBridgeException('Track not found: $id', code: 404);
      }
      return ok(Map<String, dynamic>.from(track));
    },
    'UpdateTrack': (params) {
      final id = params['id']?.toString() ?? '';
      final existing = tracks[id];
      final updated = existing != null
          ? Map<String, dynamic>.from(existing)
          : <String, dynamic>{'id': id};
      for (final entry in params.entries) {
        if (entry.key == 'work_id' && entry.value == null) {
          updated.remove('work_id');
        } else if (entry.value != null) {
          updated[entry.key] = entry.value;
        }
      }
      if (existing != null) {
        tracks[id] = updated;
      }
      return ok(Map<String, dynamic>.from(updated));
    },
    'ListArtists': (_) =>
        page(artists.values.map(Map<String, dynamic>.from).toList()),
    'GetArtist': (params) {
      final id = params['id']?.toString() ?? '';
      final artist = artists[id];
      if (artist == null) {
        throw LyraBridgeException('Artist not found: $id', code: 404);
      }
      return ok(Map<String, dynamic>.from(artist));
    },
    'GetArtistsByName': (params) {
      final query = normalize(params['name']?.toString() ?? '');
      final matches = artists.values
          .where((a) => normalize(a['name']?.toString() ?? '').contains(query))
          .map(Map<String, dynamic>.from)
          .toList();
      return ok(matches);
    },
    'CreateArtist': (params) {
      final record = insertArtist(
        params['name']?.toString() ?? '',
        role: params['role']?.toString(),
      );
      return ok(Map<String, dynamic>.from(record));
    },
    'artist.list_aliases': (params) {
      final artistId = params['artist_id']?.toString().trim() ?? '';
      final filtered = artistId.isEmpty
          ? aliases
          : aliases.where((a) => a['artist_id'] == artistId);
      return ok({'aliases': filtered.map(Map<String, dynamic>.from).toList()});
    },
    'artist.add_alias': (params) {
      final artistId = params['artist_id']?.toString() ?? '';
      final aliasName = (params['alias_name']?.toString() ?? '').trim();
      final source = (params['source']?.toString() ?? '').trim();
      final record = <String, dynamic>{
        'id': 'alias-${(++aliasSeq).toString().padLeft(3, '0')}',
        'artist_id': artistId,
        'artist_name': artists[artistId]?['name'] ?? '',
        'alias_name': aliasName,
        'alias_normalized': normalize(aliasName),
        'source': source.isEmpty ? 'manual' : source,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      };
      aliases.add(record);
      return ok(Map<String, dynamic>.from(record));
    },
    'track.get_artists': (params) {
      final trackId = params['track_id']?.toString() ?? '';
      final credits = trackArtists[trackId] ?? const <Map<String, dynamic>>[];
      return ok({
        'track_id': trackId,
        'artists': credits.map(Map<String, dynamic>.from).toList(),
      });
    },
    'track.set_artists': (params) {
      final trackId = params['track_id']?.toString() ?? '';
      final rawArtists = params['artists'];
      final saved = <Map<String, dynamic>>[];
      if (rawArtists is List) {
        for (var i = 0; i < rawArtists.length; i++) {
          final raw = rawArtists[i];
          if (raw is! Map) continue;
          final requestedId = raw['artist_id']?.toString().trim() ?? '';
          final requestedName = raw['name']?.toString().trim() ?? '';
          Map<String, dynamic>? artist;
          if (requestedId.isNotEmpty && artists.containsKey(requestedId)) {
            artist = artists[requestedId];
          } else if (requestedName.isNotEmpty) {
            artist = findOrCreateArtist(requestedName);
          } else if (requestedId.isNotEmpty) {
            artist = {'id': requestedId, 'name': requestedName};
          }
          if (artist == null) continue;
          final rawRole = (raw['role']?.toString() ?? '').trim().toLowerCase();
          final pos = (raw['position'] as num?)?.toInt() ?? i;
          saved.add({
            'artist_id': artist['id'],
            'name': artist['name'],
            'role': rawRole.isEmpty ? 'main' : rawRole,
            'position': pos,
          });
        }
      }
      saved.sort(
        (a, b) => (a['position'] as int).compareTo(b['position'] as int),
      );
      trackArtists[trackId] = saved;
      final track = tracks[trackId];
      if (track != null) {
        final joined = joinCredits(saved);
        if (joined.isEmpty) {
          track.remove('artist_name');
        } else {
          track['artist_name'] = joined;
        }
      }
      return ok({
        'track_id': trackId,
        'artists': saved.map(Map<String, dynamic>.from).toList(),
      });
    },
    'GetTrackCover': (_) =>
        throw const LyraBridgeException('Cover not found', code: 404),
    'GetAudio': (_) =>
        throw const LyraBridgeException('Audio not found', code: 404),
    'GetAsset': (_) =>
        throw const LyraBridgeException('Asset not found', code: 404),
    'audio.get_waveform': (params) => ok({
      'pcm_hash': (params['pcm_hash'] ?? params['track_id'] ?? '').toString(),
      'points': 0,
      'peaks': const <List<double>>[],
      'rms': const <double>[],
    }),
  });

  return bridge;
}
