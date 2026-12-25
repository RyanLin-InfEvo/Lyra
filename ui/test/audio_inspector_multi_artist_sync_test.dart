// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/core/models/waveform_data.dart';
import 'package:ui/features/models/tag.dart';
import 'package:ui/features/player/controllers/playback_queue_controller.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/widgets/lyra_button.dart';
import 'package:ui/features/inspector/audio_inspector_drawer.dart';
import 'package:ui/features/models/album.dart';
import 'package:ui/features/models/image_asset.dart';
import 'package:ui/features/models/artist.dart';
import 'package:ui/features/models/artist_governance.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/models/work.dart';
import 'package:ui/features/player/views/now_playing_view.dart';
import 'package:ui/features/services/music_service.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

/// Lightweight in-memory stub implementing [MusicService] +
/// [ArtistGovernanceService] without any dependency on MockLyraBridge.
class _StubGovernanceMusicService
    implements MusicService, ArtistGovernanceService {
  final ValueNotifier<int> _coverRevision = ValueNotifier<int>(0);
  @override
  ValueNotifier<int> get coverRevision => _coverRevision;

  @override
  Future<WaveformData> getWaveform(
    String trackIdOrPcmHash, {
    int points = 120,
  }) async => WaveformData(pcmHash: trackIdOrPcmHash, points: const []);
  List<Artist> artists = const [];
  List<ArtistAlias> aliases = const [];
  Map<String, List<TrackArtistCredit>> trackArtistsById = {};
  Completer<List<TrackArtistCredit>>? pendingGetTrackArtists;
  bool failNextGetTrackArtists = false;
  Object? updateTrackError;
  Object? setTrackArtistsError;
  bool strictRoleValidation = false;
  int updateTrackCallCount = 0;
  int setTrackArtistsCallCount = 0;
  List<TrackArtistInput>? lastSetTrackArtistInputs;

  @override
  Future<List<Artist>> getArtists({String? query}) async => artists;

  @override
  Future<List<ArtistAlias>> listArtistAliases({String? artistId}) async =>
      aliases;

  @override
  Future<List<Album>> getAlbums({String? query}) async => const [];

  @override
  Future<List<Work>> getWorks({String? query}) async => const [];

  @override
  Future<List<TrackArtistCredit>> getTrackArtists(String trackId) async {
    if (failNextGetTrackArtists) {
      failNextGetTrackArtists = false;
      throw Exception('transient getTrackArtists failure');
    }
    if (pendingGetTrackArtists != null) {
      final completer = pendingGetTrackArtists!;
      pendingGetTrackArtists = null;
      return completer.future;
    }
    return List<TrackArtistCredit>.of(trackArtistsById[trackId] ?? const []);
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
    updateTrackCallCount++;
    if (updateTrackError != null) {
      final err = updateTrackError!;
      updateTrackError = null;
      throw err;
    }
    return track;
  }

  @override
  Future<List<TrackArtistCredit>> setTrackArtists(
    String trackId,
    List<TrackArtistInput> artists,
  ) async {
    setTrackArtistsCallCount++;
    lastSetTrackArtistInputs = artists;
    if (strictRoleValidation) {
      for (var i = 0; i < artists.length; i++) {
        final role = artists[i].role ?? '';
        if (!ArtistRoleConstants.isValidRole(role)) {
          throw Exception(
            "400 InvalidValue: Invalid artist role at 'artists[$i].role': $role",
          );
        }
      }
    }
    if (setTrackArtistsError != null) {
      final err = setTrackArtistsError!;
      setTrackArtistsError = null;
      throw err;
    }
    final persisted = [
      for (var i = 0; i < artists.length; i++)
        TrackArtistCredit(
          artistId: (artists[i].artistId ?? '').trim().isNotEmpty
              ? artists[i].artistId!.trim()
              : 'created-$i',
          name: (artists[i].name ?? '').trim().isNotEmpty
              ? artists[i].name!.trim()
              : this.artists
                        .where((a) => a.id == artists[i].artistId)
                        .map((a) => a.name)
                        .firstOrNull ??
                    'Artist $i',
          role: artists[i].role ?? 'main',
          position: artists[i].position ?? i,
        ),
    ];
    trackArtistsById[trackId] = persisted;
    return persisted;
  }

  @override
  Future<ImageAsset?> getTrackCover(String trackId) async => null;

  @override
  Future<ImageAsset?> getAlbumCover(String albumId) async => null;

  @override
  Future<List<Tag>> getEntityTags(
    String entityId, {
    String? entityType,
  }) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName.toString();
    if (name.contains('getTrackTags') ||
        name.contains('getAudioVersions') ||
        name.contains('getAssetsForAudio') ||
        name.contains('getEntityImages') ||
        name.contains('getEntityTexts') ||
        name.contains('getTrackAlbums') ||
        name.contains('getTags')) {
      return Future.value(const <Never>[]);
    }
    if (name.contains('getAudio') ||
        name.contains('getWaveform') ||
        name.contains('getTrackLyrics') ||
        name.contains('getAsset')) {
      return Future.value(null);
    }
    return super.noSuchMethod(invocation);
  }
}

/// Non-governance stub for testing PartialTrackUpdateException(artistsSynced: true).
class _StubBasicMusicService implements MusicService {
  final ValueNotifier<int> _coverRevision = ValueNotifier<int>(0);
  @override
  ValueNotifier<int> get coverRevision => _coverRevision;

  @override
  Future<WaveformData> getWaveform(
    String trackIdOrPcmHash, {
    int points = 120,
  }) async => WaveformData(pcmHash: trackIdOrPcmHash, points: const []);
  Object? updateTrackError;

  @override
  Future<List<Artist>> getArtists({String? query}) async => const [];

  @override
  Future<List<Album>> getAlbums({String? query}) async => const [];

  @override
  Future<List<Work>> getWorks({String? query}) async => const [];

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
    if (updateTrackError != null) {
      final err = updateTrackError!;
      updateTrackError = null;
      throw err;
    }
    return track;
  }

  @override
  Future<ImageAsset?> getTrackCover(String trackId) async => null;

  @override
  Future<ImageAsset?> getAlbumCover(String albumId) async => null;

  @override
  Future<List<Tag>> getEntityTags(
    String entityId, {
    String? entityType,
  }) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName.toString();
    if (name.contains('getTrackTags') ||
        name.contains('getAudioVersions') ||
        name.contains('getAssetsForAudio') ||
        name.contains('getEntityImages') ||
        name.contains('getEntityTexts') ||
        name.contains('getTrackAlbums') ||
        name.contains('getTags')) {
      return Future.value(const <Never>[]);
    }
    if (name.contains('getAudio') ||
        name.contains('getWaveform') ||
        name.contains('getTrackLyrics') ||
        name.contains('getAsset')) {
      return Future.value(null);
    }
    return super.noSuchMethod(invocation);
  }
}

Widget _wrapApp(Widget child) {
  final tokens = LyraThemeTokens.dark();
  final themeModeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
  return ShadApp(
    themeMode: ThemeMode.dark,
    darkTheme: ShadThemeData(
      brightness: Brightness.dark,
      colorScheme: const ShadSlateColorScheme.dark(),
    ),
    home: LyraDesignSystemScope(
      factory: const ShadcnFactory(),
      tokens: tokens,
      themeModeNotifier: themeModeNotifier,
      child: Scaffold(backgroundColor: tokens.background, body: child),
    ),
  );
}

void main() {
  group(
    'AudioInspectorDrawer & NowPlayingView multi-artist sync (lightweight stubs)',
    () {
      testWidgets(
        'pending artist input is not committed or cleared when validation fails or diff dialog is cancelled',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          final service = _StubGovernanceMusicService()
            ..artists = const [
              Artist(id: 'a1', name: 'Alice'),
              Artist(id: 'a2', name: 'Bob'),
            ]
            ..trackArtistsById = {
              'trk-1': const [
                TrackArtistCredit(
                  artistId: 'a1',
                  name: 'Alice',
                  role: 'main',
                  position: 0,
                ),
              ],
            };

          const track = Track(
            id: 'trk-1',
            title: 'Track One',
            artistName: 'Alice',
            pcmHash: '',
          );

          await tester.pumpWidget(
            _wrapApp(
              SizedBox(
                width: 420,
                child: AudioInspectorContent(
                  track: track,
                  musicService: service,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
          await tester.pumpAndSettle();

          // 1. Type pending artist 'Bob' AND clear Title to force validation failure.
          await tester.enterText(
            find.byKey(const Key('inspector_edit_artist_input')).first,
            'Bob',
          );
          await tester.enterText(
            find.byKey(const Key('inspector_edit_title_input')).first,
            '',
          );
          await tester.pumpAndSettle();

          await tester.tap(
            find.byKey(const Key('inspector_save_button')).first,
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));

          // Validation fails: 'Bob' must NOT have been committed to a chip, and input text stays.
          expect(
            find.byKey(const Key('inspector_artist_name_1')),
            findsNothing,
          );
          expect(find.text('Bob'), findsWidgets);

          // 2. Restore Title, tap Save, then cancel the diff confirmation dialog.
          await tester.enterText(
            find.byKey(const Key('inspector_edit_title_input')).first,
            'Track One',
          );
          await tester.pumpAndSettle();

          await tester.tap(
            find.byKey(const Key('inspector_save_button')).first,
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.byKey(const Key('metadata_diff_dialog')), findsOneWidget);

          await tester.tap(
            find.byKey(const Key('diff_dialog_cancel_button')).first,
          );
          await tester.pumpAndSettle();

          // Cancelled: 'Bob' must still NOT be committed to a chip row.
          expect(
            find.byKey(const Key('inspector_artist_name_1')),
            findsNothing,
          );
          expect(service.setTrackArtistsCallCount, equals(0));
        },
      );

      testWidgets(
        'transient getTrackArtists error preserves existing structured credits instead of overwriting with synthetic fallback',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          final service = _StubGovernanceMusicService()
            ..trackArtistsById = {
              'trk-1': const [
                TrackArtistCredit(
                  artistId: 'a1',
                  name: 'Alice',
                  role: 'main',
                  position: 0,
                ),
                TrackArtistCredit(
                  artistId: 'a2',
                  name: 'Bob',
                  role: 'featured',
                  position: 1,
                ),
              ],
            };

          const track = Track(
            id: 'trk-1',
            title: 'Duet',
            artistName: 'Alice, Bob',
            pcmHash: '',
          );

          await tester.pumpWidget(
            _wrapApp(
              SizedBox(
                width: 420,
                child: AudioInspectorContent(
                  track: track,
                  musicService: service,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Fail the refresh triggered by clicking Edit.
          service.failNextGetTrackArtists = true;
          await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
          await tester.pumpAndSettle();

          // Both structured chips (Alice & Bob) must remain intact.
          expect(
            find.byKey(const Key('inspector_artist_name_0')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('inspector_artist_name_1')),
            findsOneWidget,
          );
          expect(find.text('Featured'), findsOneWidget);
        },
      );

      testWidgets(
        'homonym artists resolved after fallback edit do not produce duplicate artistIds',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          final completer = Completer<List<TrackArtistCredit>>();
          final service = _StubGovernanceMusicService()
            ..failNextGetTrackArtists = true;

          const track = Track(
            id: 'trk-1',
            title: 'Homonym Track',
            artistName: 'John Smith',
            pcmHash: '',
          );

          await tester.pumpWidget(
            _wrapApp(
              SizedBox(
                width: 420,
                child: AudioInspectorContent(
                  track: track,
                  musicService: service,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Now attach the pending completer and enter edit mode (fallback active).
          service.pendingGetTrackArtists = completer;
          await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));

          // Add another artist so draft becomes dirty while fallback is active.
          await tester.enterText(
            find.byKey(const Key('inspector_edit_artist_input')).first,
            'Guest',
          );
          await tester.pump();
          await tester.tap(
            find.byKey(const Key('inspector_add_artist_button')).first,
          );
          await tester.pump();

          // Resolve getTrackArtists with two homonym John Smiths (id-1 and id-2).
          completer.complete(const [
            TrackArtistCredit(
              artistId: 'john-1',
              name: 'John Smith',
              role: 'main',
              position: 0,
            ),
            TrackArtistCredit(
              artistId: 'john-2',
              name: 'John Smith',
              role: 'featured',
              position: 1,
            ),
          ]);
          await tester.pumpAndSettle();

          // Save and verify setTrackArtists receives distinct john-1 and john-2 (never duplicate john-1).
          await tester.tap(
            find.byKey(const Key('inspector_save_button')).first,
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          await tester.tap(find.widgetWithText(LyraButton, 'Confirm & Save'));
          await tester.pumpAndSettle();

          expect(service.lastSetTrackArtistInputs, isNotNull);
          final ids = service.lastSetTrackArtistInputs!
              .map((e) => e.artistId)
              .whereType<String>()
              .where((id) => id.isNotEmpty)
              .toList();
          expect(ids.toSet().length, equals(ids.length));
          expect(ids, containsAll(['john-1', 'john-2']));
        },
      );

      testWidgets(
        'PartialTrackUpdateException(artistsSynced: true) syncs artist dirty state and invokes onTrackArtistsUpdatedWithIds even if onTrackUpdated throws',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          const track = Track(
            id: 'trk-1',
            title: 'Original',
            artistName: 'Alice',
            pcmHash: '',
          );

          final service = _StubBasicMusicService()
            ..updateTrackError = PartialTrackUpdateException(
              persistedTrack: track.copyWith(artistName: 'Alice, Bob'),
              artistsSynced: true,
              cause: 'album link failed',
            );

          Set<String>? notifiedArtistIds;

          await tester.pumpWidget(
            _wrapApp(
              SizedBox(
                width: 420,
                child: AudioInspectorContent(
                  track: track,
                  musicService: service,
                  onTrackUpdated: (_) => throw StateError('listener boom'),
                  onTrackArtistsUpdatedWithIds: (ids) =>
                      notifiedArtistIds = ids,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
          await tester.pumpAndSettle();

          await tester.enterText(
            find.byKey(const Key('inspector_edit_artist_input')).first,
            'Bob',
          );
          await tester.pump();
          await tester.tap(
            find.byKey(const Key('inspector_add_artist_button')).first,
          );
          await tester.pumpAndSettle();

          await tester.tap(
            find.byKey(const Key('inspector_save_button')).first,
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          await tester.tap(find.widgetWithText(LyraButton, 'Confirm & Save'));
          await tester.pumpAndSettle();

          // Must not crash unhandled, must notify artist IDs, and Save must be disabled
          // because artists are already synced (clean dirty state).
          expect(tester.takeException(), isNull);
          expect(notifiedArtistIds, isNotNull);

          final saveButton = tester.widget<LyraButton>(
            find.byKey(const Key('inspector_save_button')).first,
          );
          expect(saveButton.onPressed, isNull);
        },
      );

      testWidgets(
        'projects artistName consistently with CoreMusicService (main/featured preferred over producer)',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          final service = _StubGovernanceMusicService()
            ..artists = const [
              Artist(id: 'a1', name: 'Alice'),
              Artist(id: 'a2', name: 'Bob'),
            ]
            ..trackArtistsById = {
              'trk-1': const [
                TrackArtistCredit(
                  artistId: 'a1',
                  name: 'Alice',
                  role: 'main',
                  position: 0,
                ),
              ],
            };

          const track = Track(
            id: 'trk-1',
            title: 'Produced Track',
            artistName: 'Alice',
            pcmHash: '',
          );

          Track? savedTrack;
          await tester.pumpWidget(
            _wrapApp(
              SizedBox(
                width: 420,
                child: AudioInspectorContent(
                  track: track,
                  musicService: service,
                  onTrackUpdated: (t) => savedTrack = t,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
          await tester.pumpAndSettle();

          // Add Bob and change Bob's role to producer.
          await tester.enterText(
            find.byKey(const Key('inspector_edit_artist_input')).first,
            'Bob',
          );
          await tester.pump();
          await tester.tap(
            find.byKey(const Key('inspector_add_artist_button')).first,
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const Key('inspector_artist_role_1')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Producer'));
          await tester.pumpAndSettle();

          await tester.tap(
            find.byKey(const Key('inspector_save_button')).first,
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          await tester.tap(find.widgetWithText(LyraButton, 'Confirm & Save'));
          await tester.pumpAndSettle();

          expect(savedTrack, isNotNull);
          // CoreMusicService projects main/featured artists only when present.
          expect(savedTrack!.artistName, equals('Alice'));
        },
      );

      testWidgets(
        'AudioInspectorContent suppresses onTrackUpdated when onTrackUpdatedForAlbum is also provided',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          final service = _StubGovernanceMusicService();
          const track = Track(
            id: 'trk-1',
            title: 'Old Title',
            artistName: 'Alice',
            pcmHash: '',
          );

          var onTrackUpdatedCalls = 0;
          var onTrackUpdatedForAlbumCalls = 0;

          await tester.pumpWidget(
            _wrapApp(
              SizedBox(
                width: 420,
                child: AudioInspectorContent(
                  track: track,
                  albumId: 'alb-1',
                  musicService: service,
                  onTrackUpdated: (_) => onTrackUpdatedCalls++,
                  onTrackUpdatedForAlbum: (_, _) =>
                      onTrackUpdatedForAlbumCalls++,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const Key('inspector_edit_title_input')).first,
            'New Title',
          );
          await tester.pumpAndSettle();

          await tester.tap(
            find.byKey(const Key('inspector_save_button')).first,
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          await tester.tap(find.widgetWithText(LyraButton, 'Confirm & Save'));
          await tester.pumpAndSettle();

          expect(onTrackUpdatedForAlbumCalls, equals(1));
          expect(onTrackUpdatedCalls, equals(0));
        },
      );

      testWidgets(
        'NowPlayingView forwards albumId, catalogRevision, onTrackUpdatedForAlbum, and onTrackArtistsUpdatedWithIds',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          final service = _StubGovernanceMusicService()
            ..artists = const [
              Artist(id: 'a1', name: 'Alice'),
              Artist(id: 'a2', name: 'Bob'),
            ]
            ..trackArtistsById = {
              'trk-1': const [
                TrackArtistCredit(
                  artistId: 'a1',
                  name: 'Alice',
                  role: 'main',
                  position: 0,
                ),
              ],
            };
          final playbackController = PlaybackQueueController();
          addTearDown(playbackController.dispose);

          const track = Track(
            id: 'trk-1',
            title: 'Now Playing Track',
            artistName: 'Alice',
            albumTitle: 'Album One',
            pcmHash: '',
          );

          var onTrackUpdatedCalls = 0;
          String? receivedAlbumId;
          Set<String>? receivedArtistIds;

          await tester.pumpWidget(
            _wrapApp(
              NowPlayingView(
                track: track,
                albumId: 'alb-99',
                musicService: service,
                playbackController: playbackController,
                onCollapse: () {},
                initialTabIndex: 2,
                catalogRevision: 1,
                onTrackUpdated: (_) => onTrackUpdatedCalls++,
                onTrackUpdatedForAlbum: (_, albumId) =>
                    receivedAlbumId = albumId,
                onTrackArtistsUpdatedWithIds: (ids) => receivedArtistIds = ids,
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
          await tester.pumpAndSettle();

          await tester.enterText(
            find.byKey(const Key('inspector_edit_artist_input')).first,
            'Bob',
          );
          await tester.pump();
          await tester.tap(
            find.byKey(const Key('inspector_add_artist_button')).first,
          );
          await tester.pumpAndSettle();

          await tester.tap(
            find.byKey(const Key('inspector_save_button')).first,
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          await tester.tap(find.widgetWithText(LyraButton, 'Confirm & Save'));
          await tester.pumpAndSettle();

          expect(onTrackUpdatedCalls, equals(0));
          expect(receivedAlbumId, equals('alb-99'));
          expect(receivedArtistIds, containsAll(['a1', 'a2']));
        },
      );

      testWidgets(
        'direct Save blocks ambiguous homonym, ambiguous alias, and embedded control-char pending artist input with inline error',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          final service = _StubGovernanceMusicService()
            ..artists = const [
              Artist(id: 'a1', name: 'Alice'),
              Artist(id: 'john-1', name: 'John Smith'),
              Artist(id: 'john-2', name: 'John Smith'),
              Artist(id: 'alpha', name: 'Alpha Band'),
              Artist(id: 'amber', name: 'Amber Band'),
            ]
            ..aliases = const [
              ArtistAlias(
                id: 'al-1',
                artistId: 'alpha',
                artistName: 'Alpha Band',
                aliasName: 'A.B.',
                aliasNormalized: 'a.b.',
              ),
              ArtistAlias(
                id: 'al-2',
                artistId: 'amber',
                artistName: 'Amber Band',
                aliasName: 'A.B.',
                aliasNormalized: 'a.b.',
              ),
            ]
            ..trackArtistsById = {
              'trk-1': const [
                TrackArtistCredit(
                  artistId: 'a1',
                  name: 'Alice',
                  role: 'main',
                  position: 0,
                ),
              ],
            };

          const track = Track(
            id: 'trk-1',
            title: 'Track One',
            artistName: 'Alice',
            pcmHash: '',
          );

          await tester.pumpWidget(
            _wrapApp(
              SizedBox(
                width: 420,
                child: AudioInspectorContent(
                  track: track,
                  musicService: service,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
          await tester.pumpAndSettle();

          // 1. Ambiguous homonym pending text -> Save shows inline error, no dialog, no RPC.
          await tester.enterText(
            find.byKey(const Key('inspector_edit_artist_input')).first,
            'John Smith',
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const Key('inspector_save_button')).first,
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));

          expect(
            find.byKey(const Key('inspector_edit_artists_error')),
            findsOneWidget,
          );
          expect(find.byKey(const Key('metadata_diff_dialog')), findsNothing);
          expect(
            find.byKey(const Key('inspector_artist_name_1')),
            findsNothing,
          );
          expect(service.updateTrackCallCount, equals(0));
          expect(service.setTrackArtistsCallCount, equals(0));

          // 2. Ambiguous alias pending text -> Save shows inline error, no dialog, no RPC.
          await tester.enterText(
            find.byKey(const Key('inspector_edit_artist_input')).first,
            'A.B.',
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const Key('inspector_save_button')).first,
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));

          expect(
            find.byKey(const Key('inspector_edit_artists_error')),
            findsOneWidget,
          );
          expect(find.byKey(const Key('metadata_diff_dialog')), findsNothing);
          expect(
            find.byKey(const Key('inspector_artist_name_1')),
            findsNothing,
          );
          expect(service.updateTrackCallCount, equals(0));
          expect(service.setTrackArtistsCallCount, equals(0));

          // 3. Embedded control character pending text -> Save shows inline error, no dialog, no RPC.
          // Note: NUL (\u0000) bypasses Flutter's single-line newline stripper and reaches
          // the controller verbatim, exercising our control-character guard directly.
          await tester.enterText(
            find.byKey(const Key('inspector_edit_artist_input')).first,
            'Alice\u0000Bob',
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const Key('inspector_save_button')).first,
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));

          expect(
            find.byKey(const Key('inspector_edit_artists_error')),
            findsOneWidget,
          );
          expect(find.byKey(const Key('metadata_diff_dialog')), findsNothing);
          expect(service.updateTrackCallCount, equals(0));
          expect(service.setTrackArtistsCallCount, equals(0));
        },
      );

      testWidgets(
        'normalizes legacy mixed-case padded credit roles before diff display and setTrackArtists RPC',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          final service = _StubGovernanceMusicService()
            ..strictRoleValidation = true
            ..artists = const [
              Artist(id: 'a1', name: 'Alice'),
              Artist(id: 'a2', name: 'Bob'),
            ]
            ..trackArtistsById = {
              'trk-1': const [
                TrackArtistCredit(
                  artistId: 'a1',
                  name: 'Alice',
                  role: ' Featured ',
                  position: 0,
                ),
              ],
            };

          const track = Track(
            id: 'trk-1',
            title: 'Legacy Role Track',
            artistName: 'Alice',
            pcmHash: '',
          );

          await tester.pumpWidget(
            _wrapApp(
              SizedBox(
                width: 420,
                child: AudioInspectorContent(
                  track: track,
                  musicService: service,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
          await tester.pumpAndSettle();

          await tester.enterText(
            find.byKey(const Key('inspector_edit_artist_input')).first,
            'Bob',
          );
          await tester.pump();
          await tester.tap(
            find.byKey(const Key('inspector_add_artist_button')).first,
          );
          await tester.pumpAndSettle();

          await tester.tap(
            find.byKey(const Key('inspector_save_button')).first,
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.byKey(const Key('metadata_diff_dialog')), findsOneWidget);
          expect(find.textContaining('Alice (Featured)'), findsWidgets);

          await tester.tap(find.widgetWithText(LyraButton, 'Confirm & Save'));
          await tester.pumpAndSettle();

          expect(service.setTrackArtistsCallCount, equals(1));
          expect(service.lastSetTrackArtistInputs, isNotNull);
          expect(
            service.lastSetTrackArtistInputs!.first.role,
            equals('featured'),
          );
          expect(service.lastSetTrackArtistInputs!.last.role, equals('main'));
          expect(
            find.byKey(const Key('inspector_save_error_banner')),
            findsNothing,
          );
        },
      );

      testWidgets(
        'fallback backfill does not duplicate manually added unlinked artist matching hidden resolved credit',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          final completer = Completer<List<TrackArtistCredit>>();
          final service = _StubGovernanceMusicService()
            ..failNextGetTrackArtists = true;

          const track = Track(
            id: 'trk-1',
            title: 'Hidden Producer Track',
            artistName: 'Alice',
            pcmHash: '',
          );

          await tester.pumpWidget(
            _wrapApp(
              SizedBox(
                width: 420,
                child: AudioInspectorContent(
                  track: track,
                  musicService: service,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          service.pendingGetTrackArtists = completer;
          await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));

          // While fallback is active, user manually adds 'Bob' as 'Featured'.
          await tester.enterText(
            find.byKey(const Key('inspector_edit_artist_input')).first,
            'Bob',
          );
          await tester.pump();
          await tester.tap(
            find.byKey(const Key('inspector_add_artist_button')).first,
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(const Key('inspector_artist_role_1')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Featured'));
          await tester.pumpAndSettle();

          // Now resolve getTrackArtists with Alice (main) + hidden Bob (producer).
          completer.complete(const [
            TrackArtistCredit(
              artistId: 'a1',
              name: 'Alice',
              role: 'main',
              position: 0,
            ),
            TrackArtistCredit(
              artistId: 'a2',
              name: 'Bob',
              role: 'producer',
              position: 1,
            ),
          ]);
          await tester.pumpAndSettle();

          // Must have exactly 2 rows (no duplicate Bob) and preserve user's Featured role.
          expect(
            find.byKey(const Key('inspector_artist_name_0')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('inspector_artist_name_1')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('inspector_artist_name_2')),
            findsNothing,
          );
          expect(find.text('Featured'), findsOneWidget);

          await tester.tap(
            find.byKey(const Key('inspector_save_button')).first,
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          await tester.tap(find.widgetWithText(LyraButton, 'Confirm & Save'));
          await tester.pumpAndSettle();

          expect(service.lastSetTrackArtistInputs, hasLength(2));
          expect(service.lastSetTrackArtistInputs![0].artistId, equals('a1'));
          expect(service.lastSetTrackArtistInputs![1].artistId, equals('a2'));
          expect(service.lastSetTrackArtistInputs![1].role, equals('featured'));
        },
      );

      testWidgets(
        'stale in-flight getTrackArtists from catalogRevision during confirmation does not overwrite saved artists',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          final service = _StubGovernanceMusicService()
            ..artists = const [
              Artist(id: 'a1', name: 'Alice'),
              Artist(id: 'a2', name: 'Bob'),
            ]
            ..trackArtistsById = {
              'trk-1': const [
                TrackArtistCredit(
                  artistId: 'a1',
                  name: 'Alice',
                  role: 'main',
                  position: 0,
                ),
              ],
            };

          const track = Track(
            id: 'trk-1',
            title: 'Race Track',
            artistName: 'Alice',
            pcmHash: '',
          );

          Widget buildWithRev(int rev) => _wrapApp(
            SizedBox(
              width: 420,
              child: AudioInspectorContent(
                track: track,
                musicService: service,
                catalogRevision: rev,
              ),
            ),
          );

          await tester.pumpWidget(buildWithRev(0));
          await tester.pumpAndSettle();

          await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
          await tester.pumpAndSettle();

          await tester.enterText(
            find.byKey(const Key('inspector_edit_artist_input')).first,
            'Bob',
          );
          await tester.pump();
          await tester.tap(
            find.byKey(const Key('inspector_add_artist_button')).first,
          );
          await tester.pumpAndSettle();

          await tester.tap(
            find.byKey(const Key('inspector_save_button')).first,
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.byKey(const Key('metadata_diff_dialog')), findsOneWidget);

          // Bump catalogRevision during confirmation: reload must be deferred
          // until after save completes so no stale pre-save fetch races setTrackArtists.
          await tester.pumpWidget(buildWithRev(1));
          await tester.pump();

          // Confirm and complete save (persists Alice + Bob).
          await tester.tap(find.widgetWithText(LyraButton, 'Confirm & Save'));
          await tester.pumpAndSettle();
          expect(find.textContaining('Alice, Bob'), findsWidgets);
        },
      );

      testWidgets(
        'pending artist becoming ambiguous during confirmation aborts save with inline error instead of silently dropping input',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          final service = _StubGovernanceMusicService()
            ..artists = const [
              Artist(id: 'a1', name: 'Alice'),
              Artist(id: 'b1', name: 'Bob'),
            ]
            ..trackArtistsById = {
              'trk-1': const [
                TrackArtistCredit(
                  artistId: 'a1',
                  name: 'Alice',
                  role: 'main',
                  position: 0,
                ),
              ],
            };

          const track = Track(
            id: 'trk-1',
            title: 'Track One',
            artistName: 'Alice',
            pcmHash: '',
          );

          Widget buildWithRev(int rev) => _wrapApp(
            SizedBox(
              width: 420,
              child: AudioInspectorContent(
                track: track,
                musicService: service,
                catalogRevision: rev,
              ),
            ),
          );

          await tester.pumpWidget(buildWithRev(0));
          await tester.pumpAndSettle();

          await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
          await tester.pumpAndSettle();

          // Type 'Bob' without clicking Add (currently unique in catalog).
          await tester.enterText(
            find.byKey(const Key('inspector_edit_artist_input')).first,
            'Bob',
          );
          await tester.pumpAndSettle();

          // Click Save -> diff dialog opens showing Bob will be added.
          await tester.tap(
            find.byKey(const Key('inspector_save_button')).first,
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.byKey(const Key('metadata_diff_dialog')), findsOneWidget);

          // While dialog is open, catalog refreshes with a second homonym 'Bob'.
          service.artists = const [
            Artist(id: 'a1', name: 'Alice'),
            Artist(id: 'b1', name: 'Bob'),
            Artist(id: 'b2', name: 'Bob'),
          ];
          await tester.pumpWidget(buildWithRev(1));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));

          // Tap Confirm & Save -> must NOT silently drop 'Bob' or exit edit mode.
          await tester.tap(find.widgetWithText(LyraButton, 'Confirm & Save'));
          await tester.pumpAndSettle();

          expect(
            find.byKey(const Key('inspector_edit_artists_error')),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('inspector_edit_metadata_form')),
            findsOneWidget,
          );
          expect(find.text('Bob'), findsWidgets);
          expect(service.updateTrackCallCount, equals(0));
          expect(service.setTrackArtistsCallCount, equals(0));
        },
      );

      testWidgets(
        'catalogRevision bump during confirmation defers artist reload until after Title-only save or cancel',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          final service = _StubGovernanceMusicService()
            ..artists = const [
              Artist(id: 'a1', name: 'Alice'),
              Artist(id: 'a2', name: 'Alice Renamed'),
            ]
            ..trackArtistsById = {
              'trk-1': const [
                TrackArtistCredit(
                  artistId: 'a1',
                  name: 'Alice',
                  role: 'main',
                  position: 0,
                ),
              ],
            };

          const track = Track(
            id: 'trk-1',
            title: 'Old Title',
            artistName: 'Alice',
            pcmHash: '',
          );

          Widget buildWithRev(int rev) => _wrapApp(
            SizedBox(
              width: 420,
              child: AudioInspectorContent(
                track: track,
                musicService: service,
                catalogRevision: rev,
              ),
            ),
          );

          await tester.pumpWidget(buildWithRev(0));
          await tester.pumpAndSettle();

          await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
          await tester.pumpAndSettle();

          // Edit Title only (artists untouched).
          await tester.enterText(
            find.byKey(const Key('inspector_edit_title_input')).first,
            'New Title',
          );
          await tester.pumpAndSettle();

          // Open confirmation dialog.
          await tester.tap(
            find.byKey(const Key('inspector_save_button')).first,
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.byKey(const Key('metadata_diff_dialog')), findsOneWidget);

          // External artist rename happens while dialog is open -> catalogRevision bumps.
          service.trackArtistsById['trk-1'] = const [
            TrackArtistCredit(
              artistId: 'a2',
              name: 'Alice Renamed',
              role: 'main',
              position: 0,
            ),
          ];
          await tester.pumpWidget(buildWithRev(1));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));

          // While dialog is still open, artist chip underneath must NOT have mutated yet.
          expect(
            tester
                .widget<Text>(find.byKey(const Key('inspector_artist_name_0')))
                .data,
            equals('Alice'),
          );

          // Cancel dialog -> deferred reload must now run and update artist chip.
          await tester.tap(
            find.byKey(const Key('diff_dialog_cancel_button')).first,
          );
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<Text>(find.byKey(const Key('inspector_artist_name_0')))
                .data,
            equals('Alice Renamed'),
          );

          // Now test Title-only Confirm & Save with catalogRevision bump during confirmation:
          await tester.tap(
            find.byKey(const Key('inspector_save_button')).first,
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.byKey(const Key('metadata_diff_dialog')), findsOneWidget);

          service.trackArtistsById['trk-1'] = const [
            TrackArtistCredit(
              artistId: 'a3',
              name: 'Alice Merged',
              role: 'main',
              position: 0,
            ),
          ];
          await tester.pumpWidget(buildWithRev(2));
          await tester.pump();

          await tester.tap(find.widgetWithText(LyraButton, 'Confirm & Save'));
          await tester.pumpAndSettle();

          // Post-save summary must reflect the deferred external artist update.
          expect(find.textContaining('Alice Merged'), findsWidgets);
          expect(service.setTrackArtistsCallCount, equals(0));
        },
      );
    },
  );
}
