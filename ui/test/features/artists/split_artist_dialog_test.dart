// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/features/artists/split_artist_dialog.dart';
import 'package:ui/features/metadata_engine/adaptive_triage_router.dart';
import 'package:ui/features/metadata_engine/ai_assistant_settings.dart';
import 'package:ui/features/metadata_engine/deterministic_metadata_gate.dart';
import 'package:ui/features/metadata_engine/llm_metadata_parser_service.dart';
import 'package:ui/features/metadata_engine/secret_store.dart';
import 'package:ui/features/models/artist.dart';
import 'package:ui/features/models/artist_governance.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/services/music_service.dart';

class _StubLlmHttpTransport implements LlmHttpTransport {
  final Future<LlmHttpResponse> Function(
    Uri uri,
    Map<String, String> headers,
    Map<String, dynamic> body,
    CancellationToken? cancellationToken,
  )
  onPostJson;

  Map<String, dynamic>? lastBody;

  _StubLlmHttpTransport(this.onPostJson);

  @override
  Future<LlmHttpResponse> postJson(
    Uri uri, {
    required Map<String, String> headers,
    required Map<String, dynamic> body,
    Duration? timeout,
    CancellationToken? cancellationToken,
  }) {
    lastBody = body;
    return onPostJson(uri, headers, body, cancellationToken);
  }

  @override
  Future<LlmHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    Duration? timeout,
    CancellationToken? cancellationToken,
  }) {
    throw UnimplementedError();
  }

  @override
  void close() {}
}

class _FakeSplitMusicService implements MusicService, ArtistGovernanceService {
  Future<List<Track>> Function(String artistId)? onGetArtistTracks;
  Future<SplitArtistResult> Function({
    required String sourceArtistId,
    required List<TrackArtistInput> targets,
    List<AliasRecordInput>? aliasesToRecord,
    required bool deleteSourceIfEmpty,
    List<String>? trackIds,
  })?
  onSplitArtist;

  int getTracksCallCount = 0;
  int splitCallCount = 0;
  List<TrackArtistInput>? lastTargets;
  List<AliasRecordInput>? lastAliases;
  bool? lastDeleteSourceIfEmpty;

  @override
  Future<List<Track>> getArtistTracks(String artistId) {
    getTracksCallCount++;
    if (onGetArtistTracks != null) {
      return onGetArtistTracks!(artistId);
    }
    return Future<List<Track>>.value(const <Track>[
      Track(id: 't1', title: 'Track One', albumTitle: 'Album A'),
    ]);
  }

  @override
  Future<SplitArtistResult> splitArtist({
    required String sourceArtistId,
    required List<TrackArtistInput> targets,
    List<AliasRecordInput>? aliasesToRecord,
    bool deleteSourceIfEmpty = true,
    List<String>? trackIds,
  }) {
    splitCallCount++;
    lastTargets = targets;
    lastAliases = aliasesToRecord;
    lastDeleteSourceIfEmpty = deleteSourceIfEmpty;
    if (onSplitArtist != null) {
      return onSplitArtist!(
        sourceArtistId: sourceArtistId,
        targets: targets,
        aliasesToRecord: aliasesToRecord,
        deleteSourceIfEmpty: deleteSourceIfEmpty,
        trackIds: trackIds,
      );
    }
    return Future<SplitArtistResult>.value(
      SplitArtistResult(
        sourceArtistId: sourceArtistId,
        sourceDeleted: deleteSourceIfEmpty,
        affectedTrackCount: 1,
        targetArtistIds: const <String>['target-1'],
      ),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _wrapDialog(
  Widget child, {
  ThemeMode themeMode = ThemeMode.dark,
  double textScaleFactor = 1.0,
}) {
  final isDark = themeMode == ThemeMode.dark;
  final themeModeNotifier = ValueNotifier<ThemeMode>(themeMode);
  final tokens = isDark ? LyraThemeTokens.dark() : LyraThemeTokens.light();
  return LyraDesignSystemScope(
    factory: const ShadcnFactory(),
    tokens: tokens,
    themeModeNotifier: themeModeNotifier,
    child: ShadApp(
      debugShowCheckedModeBanner: false,
      themeMode: themeMode,
      theme: ShadThemeData(
        brightness: Brightness.light,
        colorScheme: const ShadZincColorScheme.light(),
      ),
      darkTheme: ShadThemeData(
        brightness: Brightness.dark,
        colorScheme: const ShadZincColorScheme.dark(),
      ),
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScaleFactor)),
          child: Scaffold(body: Center(child: child)),
        ),
      ),
    ),
  );
}

void main() {
  const compoundSource = Artist(id: 'src-1', name: 'Aimer feat. chelly');
  const otherSource = Artist(id: 'src-2', name: 'YOASOBI & Ikura');
  const aimer = Artist(id: 'a-aimer', name: 'Aimer');
  const chelly = Artist(id: 'a-chelly', name: 'chelly');

  group('SplitArtistDialog', () {
    testWidgets(
      'rejects ambiguous existing artist name (2+ artists share normalized name)',
      (tester) async {
        final service = _FakeSplitMusicService();
        const dup1 = Artist(id: 'dup-1', name: 'Aimer');
        const dup2 = Artist(id: 'dup-2', name: 'aimer');

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: compoundSource,
              allArtists: const [compoundSource, dup1, dup2, chelly],
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('split_artist_target_name_0')).first,
          'Aimer',
        );
        await tester.pump();

        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(service.splitCallCount, 0);
        expect(
          find.byKey(const Key('split_artist_error_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('Ambiguous'), findsOneWidget);
      },
    );

    testWidgets(
      'rejects ambiguous alias shared by multiple canonical artists',
      (tester) async {
        final service = _FakeSplitMusicService();
        const otherArtist = Artist(id: 'a-other', name: 'EGOIST');

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: const Artist(
                id: 'src-alias',
                name: 'Unknown Alias',
              ),
              allArtists: const [aimer, otherArtist],
              aliasesByAlias: const {
                'SharedAlias': ['Aimer', 'EGOIST'],
              },
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('split_artist_target_name_0')).first,
          'SharedAlias',
        );
        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(service.splitCallCount, 0);
        expect(find.textContaining('Ambiguous'), findsOneWidget);
      },
    );

    testWidgets(
      'rejects recording alias for a brand-new target when source has 0 linked tracks',
      (tester) async {
        final service = _FakeSplitMusicService()
          ..onGetArtistTracks = (_) async => const <Track>[];

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: const Artist(id: 'src-empty', name: 'Old Alias'),
              allArtists: const <Artist>[],
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('split_artist_target_name_0')).first,
          'Brand New Artist',
        );
        await tester.tap(
          find.byKey(const Key('split_artist_alias_checkbox_0')),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(service.splitCallCount, 0);
        expect(
          find.byKey(const Key('split_artist_error_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('no linked tracks'), findsOneWidget);
      },
    );

    testWidgets(
      'trims Unicode whitespace (BOM/U+FEFF, U+3000) consistently with Core',
      (tester) async {
        final service = _FakeSplitMusicService();

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: const Artist(
                id: 'src-ws',
                name: '\uFEFFOldName\u3000',
              ),
              allArtists: const <Artist>[],
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('split_artist_target_name_0')).first,
          '\uFEFFNew Artist\u3000',
        );
        await tester.tap(
          find.byKey(const Key('split_artist_alias_checkbox_0')),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(service.splitCallCount, 1);
        expect(service.lastTargets!.single.name, 'New Artist');
        expect(service.lastAliases!.single.aliasName, 'OldName');
      },
    );

    testWidgets(
      'sanitizes blank and duplicate AI suggestions keeping highest-priority role',
      (tester) async {
        final service = _FakeSplitMusicService();

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: compoundSource,
              allArtists: const [aimer, chelly],
              musicService: service,
              customAiSuggester: (_, _) async => const [
                ProposedArtistCredit(name: '   ', role: ArtistCreditRole.main),
                ProposedArtistCredit(
                  name: 'Aimer',
                  role: ArtistCreditRole.featured,
                ),
                ProposedArtistCredit(
                  name: 'aimer',
                  role: ArtistCreditRole.main,
                ),
                ProposedArtistCredit(
                  name: 'chelly',
                  role: ArtistCreditRole.featured,
                ),
              ],
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('split_artist_ai_suggest_btn')).first,
        );
        await tester.pumpAndSettle();

        // Should have exactly 2 sanitized target rows (Aimer as Main, chelly as Featured).
        expect(
          find.byKey(const Key('split_artist_target_row_0')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('split_artist_target_row_1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('split_artist_target_row_2')),
          findsNothing,
        );

        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(service.splitCallCount, 1);
        expect(service.lastTargets!.length, 2);
        expect(service.lastTargets![0].artistId, aimer.id);
        expect(service.lastTargets![0].role, 'main');
        expect(service.lastTargets![1].artistId, chelly.id);
        expect(service.lastTargets![1].role, 'featured');
      },
    );

    testWidgets(
      'fails fast with clear message when cloud AI parser API key is missing',
      (tester) async {
        final service = _FakeSplitMusicService();
        final secretStore = InMemorySecretStore();
        final settingsCtrl = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.gemini,
              baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
              modelId: 'gemini-2.5-flash',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: secretStore,
          persistToSharedPreferences: false,
        );
        addTearDown(settingsCtrl.dispose);

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: compoundSource,
              allArtists: const [aimer, chelly],
              musicService: service,
              aiSettingsController: settingsCtrl,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('split_artist_ai_suggest_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('split_artist_error_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('API key'), findsOneWidget);
      },
    );

    testWidgets(
      'updates AI Suggest button visibility reactively when AiAssistantSettingsController toggles',
      (tester) async {
        final service = _FakeSplitMusicService();
        final settingsCtrl = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(enabled: false),
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
        );
        addTearDown(settingsCtrl.dispose);

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: compoundSource,
              allArtists: const [aimer, chelly],
              musicService: service,
              aiSettingsController: settingsCtrl,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('split_artist_ai_suggest_btn')),
          findsNothing,
        );

        await settingsCtrl.updateSettings(
          settingsCtrl.settings.copyWith(enabled: true),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('split_artist_ai_suggest_btn')).first,
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'calls onClose even when onCompleted synchronously mutates sourceArtist',
      (tester) async {
        final service = _FakeSplitMusicService();
        var closeCount = 0;
        SplitArtistResult? completed;

        await tester.pumpWidget(
          _wrapDialog(
            _SplitHostHarness(
              initialSource: compoundSource,
              allArtists: const [aimer, chelly],
              musicService: service,
              onCompleted: (result, updateSource) {
                completed = result;
                updateSource(otherSource);
              },
              onClose: () => closeCount++,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('split_artist_target_name_0')).first,
          'Aimer',
        );
        await tester.pump();

        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(completed, isNotNull);
        expect(closeCount, 1);
      },
    );

    testWidgets('does not fire onCompleted or onClose if unmounted mid-split', (
      tester,
    ) async {
      final splitCompleter = Completer<SplitArtistResult>();
      final service = _FakeSplitMusicService()
        ..onSplitArtist =
            ({
              required sourceArtistId,
              required targets,
              aliasesToRecord,
              required deleteSourceIfEmpty,
              trackIds,
            }) => splitCompleter.future;

      var completedCount = 0;
      var closeCount = 0;

      await tester.pumpWidget(
        _wrapDialog(
          SplitArtistDialog(
            sourceArtist: compoundSource,
            allArtists: const [aimer, chelly],
            musicService: service,
            onCompleted: (_) => completedCount++,
            onClose: () => closeCount++,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('split_artist_target_name_0')).first,
        'Aimer',
      );
      await tester.pump();

      await tester.tap(find.byKey(const Key('split_artist_submit_btn')).first);
      await tester.pump();

      await tester.pumpWidget(_wrapDialog(const SizedBox.shrink()));
      await tester.pump();

      splitCompleter.complete(const SplitArtistResult(sourceArtistId: 'src-1'));
      await tester.pumpAndSettle();

      expect(completedCount, 0);
      expect(closeCount, 0);
    });

    testWidgets(
      'keeps submission locked when didUpdateWidget changes sourceArtist mid-split',
      (tester) async {
        final splitCompleter = Completer<SplitArtistResult>();
        final service = _FakeSplitMusicService()
          ..onSplitArtist =
              ({
                required sourceArtistId,
                required targets,
                aliasesToRecord,
                required deleteSourceIfEmpty,
                trackIds,
              }) => splitCompleter.future;

        late void Function(Artist) updateSource;
        var closeCount = 0;

        await tester.pumpWidget(
          _wrapDialog(
            _SplitHostHarness(
              initialSource: compoundSource,
              allArtists: const [aimer, chelly],
              musicService: service,
              onRegisterUpdater: (fn) => updateSource = fn,
              onClose: () => closeCount++,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('split_artist_target_name_0')).first,
          'Aimer',
        );
        await tester.pump();

        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pump();
        expect(find.text('Splitting...'), findsOneWidget);

        updateSource(otherSource);
        await tester.pump();

        expect(find.text('Splitting...'), findsOneWidget);
        await tester.tap(
          find.byKey(const Key('split_artist_cancel_btn')).first,
        );
        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pump();
        expect(closeCount, 0);
        expect(service.splitCallCount, 1);

        splitCompleter.complete(
          const SplitArtistResult(sourceArtistId: 'src-1'),
        );
        await tester.pumpAndSettle();
        expect(closeCount, 1);
      },
    );

    testWidgets(
      'clicking delete-source checkbox label toggles deleteSourceIfEmpty',
      (tester) async {
        final service = _FakeSplitMusicService();

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: compoundSource,
              allArtists: const [aimer, chelly],
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.text(
            'Delete "${compoundSource.displayName}" if no tracks remain',
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('split_artist_target_name_0')).first,
          'Aimer',
        );
        await tester.pump();

        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(service.splitCallCount, 1);
        expect(service.lastDeleteSourceIfEmpty, isFalse);
      },
    );

    testWidgets(
      'does not leak stale submit error onto new artist when sourceArtist changes mid-split and split fails',
      (tester) async {
        final splitCompleter = Completer<SplitArtistResult>();
        final service = _FakeSplitMusicService()
          ..onSplitArtist =
              ({
                required sourceArtistId,
                required targets,
                aliasesToRecord,
                required deleteSourceIfEmpty,
                trackIds,
              }) => splitCompleter.future;

        late void Function(Artist) updateSource;

        await tester.pumpWidget(
          _wrapDialog(
            _SplitHostHarness(
              initialSource: compoundSource,
              allArtists: const [aimer, chelly],
              musicService: service,
              onRegisterUpdater: (fn) => updateSource = fn,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('split_artist_target_name_0')).first,
          'Aimer',
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pump();

        updateSource(otherSource);
        await tester.pump();

        splitCompleter.completeError(Exception('Old split failed'));
        await tester.pumpAndSettle();

        expect(find.text('Old split failed'), findsNothing);
        expect(find.textContaining(otherSource.displayName), findsWidgets);
      },
    );

    testWidgets(
      'does not falsely block new-target alias recording when getArtistTracks fails',
      (tester) async {
        final service = _FakeSplitMusicService()
          ..onGetArtistTracks = (_) async =>
              throw Exception('Tracks IPC error');

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: const Artist(id: 'src-err', name: 'Old Alias'),
              allArtists: const <Artist>[],
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Unable to load affected tracks.'), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('split_artist_target_name_0')).first,
          'Brand New Artist',
        );
        await tester.tap(
          find.byKey(const Key('split_artist_alias_checkbox_0')),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(service.splitCallCount, 1);
      },
    );

    testWidgets(
      'deduplicates identical Artist IDs in allArtists without false ambiguity',
      (tester) async {
        final service = _FakeSplitMusicService();

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: compoundSource,
              allArtists: const [aimer, aimer, chelly],
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('split_artist_target_name_0')).first,
          'Aimer',
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(service.splitCallCount, 1);
        expect(service.lastTargets!.single.artistId, aimer.id);
      },
    );

    testWidgets(
      'rejects recording whitespace-only source artist name as alias client-side',
      (tester) async {
        final service = _FakeSplitMusicService();

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: const Artist(id: 'src-blank', name: '﻿　'),
              allArtists: const [aimer],
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('split_artist_target_name_0')).first,
          'Aimer',
        );
        await tester.tap(
          find.byKey(const Key('split_artist_alias_checkbox_0')),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(service.splitCallCount, 0);
        expect(
          find.text('Cannot record an empty source artist name as an alias.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'rejects ambiguous alias even when allArtists only contains one of the canonical artists',
      (tester) async {
        final service = _FakeSplitMusicService();

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: const Artist(
                id: 'src-alias-partial',
                name: 'Unknown Alias',
              ),
              // 'EGOIST' is absent from the local allArtists list.
              allArtists: const [aimer],
              aliasesByAlias: const {
                'SharedAlias': ['Aimer', 'EGOIST'],
              },
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('split_artist_target_name_0')).first,
          'SharedAlias',
        );
        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(service.splitCallCount, 0);
        expect(
          find.byKey(const Key('split_artist_error_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('Ambiguous'), findsOneWidget);
      },
    );

    testWidgets(
      'uses raw artist.name rather than displayName fallback for empty source artist',
      (tester) async {
        final service = _FakeSplitMusicService();
        const emptySource = Artist(id: 'src-empty-name', name: '');
        const otherEmpty = Artist(id: 'other-empty', name: '');

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: emptySource,
              allArtists: const [emptySource, otherEmpty, aimer],
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Initial target row should not be seeded with synthetic 'Unknown Artist'.
        final initialInput = tester.widget<ShadInput>(
          find.byWidgetPredicate(
            (w) =>
                w is ShadInput &&
                w.key == const Key('split_artist_target_name_0'),
          ),
        );
        expect(initialInput.controller?.text, isEmpty);

        // Recording alias on empty source artist name must be rejected client-side.
        await tester.enterText(
          find.byKey(const Key('split_artist_target_name_0')).first,
          'Unknown Artist',
        );
        await tester.tap(
          find.byKey(const Key('split_artist_alias_checkbox_0')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(service.splitCallCount, 0);
        expect(
          find.text('Cannot record an empty source artist name as an alias.'),
          findsOneWidget,
        );

        // Unchecking alias allows splitting empty-named artist into 'Unknown Artist'
        // without false self-target or false collision against otherEmpty.
        await tester.tap(
          find.byKey(const Key('split_artist_alias_checkbox_0')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(service.splitCallCount, 1);
        expect(service.lastTargets!.single.artistId, isNull);
        expect(service.lastTargets!.single.name, 'Unknown Artist');
      },
    );

    testWidgets(
      'preserves user targets and surfaces error when LLM parser returns malformed fallback proposal',
      (tester) async {
        final service = _FakeSplitMusicService()
          ..onGetArtistTracks = (_) async => const <Track>[
            Track(id: 't-untitled', title: '', albumTitle: 'Album X'),
          ];
        final transport = _StubLlmHttpTransport((
          uri,
          headers,
          body,
          cancellationToken,
        ) async {
          return const LlmHttpResponse(
            statusCode: 200,
            body: '{"choices":[{"message":{"content":"not-valid-json"}}]}',
          );
        });
        final parserService = LlmMetadataParserService(transport: transport);
        addTearDown(parserService.dispose);
        final settingsCtrl = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.ollama,
              baseUrl: 'http://127.0.0.1:11434/v1',
              modelId: 'qwen3.5:4b',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
        );
        addTearDown(settingsCtrl.dispose);

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: compoundSource,
              allArtists: const [aimer, chelly],
              musicService: service,
              aiSettingsController: settingsCtrl,
              parserService: parserService,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('split_artist_target_name_0')).first,
          'Custom User Entry',
        );
        await tester.pump();

        await tester.tap(
          find.byKey(const Key('split_artist_ai_suggest_btn')).first,
        );
        await tester.pumpAndSettle();

        // Must preserve existing target text, show exact fallback error, and never leak 'Untitled Track'.
        expect(transport.lastBody, isNotNull);
        final serializedBody = transport.lastBody.toString();
        expect(serializedBody.contains(compoundSource.name), isTrue);
        expect(serializedBody.contains('Untitled Track'), isFalse);

        final input = tester.widget<ShadInput>(
          find.byWidgetPredicate(
            (w) =>
                w is ShadInput &&
                w.key == const Key('split_artist_target_name_0'),
          ),
        );
        expect(input.controller?.text, 'Custom User Entry');
        expect(
          find.byKey(const Key('split_artist_error_banner')),
          findsOneWidget,
        );
        expect(
          find.text('AI parser could not generate valid artist suggestions.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'cancels in-flight AI suggestion and unlocks controls when AI is disabled mid-request',
      (tester) async {
        final service = _FakeSplitMusicService();
        final aiCompleter = Completer<List<ProposedArtistCredit>>();
        final settingsCtrl = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(enabled: true),
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
        );
        addTearDown(settingsCtrl.dispose);

        final transport = _StubLlmHttpTransport((
          uri,
          headers,
          body,
          cancellationToken,
        ) async {
          final completer = Completer<LlmHttpResponse>();
          void onCancel() {
            if (!completer.isCompleted) {
              completer.completeError(const LlmRequestCancelledException());
            }
          }

          cancellationToken?.addListener(onCancel);
          unawaited(
            aiCompleter.future.then((_) {
              if (!completer.isCompleted) {
                completer.complete(
                  const LlmHttpResponse(
                    statusCode: 200,
                    body:
                        '{"choices":[{"message":{"content":"{\\"items\\":[{\\"item_id\\":\\"0\\",\\"artists\\":[{\\"name\\":\\"Stale AI\\",\\"role\\":\\"main\\"}]}]}"}}]}',
                  ),
                );
              }
            }),
          );
          try {
            return await completer.future;
          } finally {
            cancellationToken?.removeListener(onCancel);
          }
        });
        final parserService = LlmMetadataParserService(transport: transport);
        addTearDown(parserService.dispose);

        await settingsCtrl.updateSettings(
          const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.ollama,
              baseUrl: 'http://127.0.0.1:11434/v1',
              modelId: 'qwen3.5:4b',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
        );

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: compoundSource,
              allArtists: const [aimer, chelly],
              musicService: service,
              aiSettingsController: settingsCtrl,
              parserService: parserService,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('split_artist_target_name_0')).first,
          'Aimer',
        );
        await tester.pump();

        await tester.tap(
          find.byKey(const Key('split_artist_ai_suggest_btn')).first,
        );
        await tester.pump();
        expect(find.text('Suggesting...'), findsOneWidget);

        // Disable AI while request is still in-flight.
        await settingsCtrl.updateSettings(
          settingsCtrl.settings.copyWith(enabled: false),
        );
        await tester.pumpAndSettle();

        // AI button is hidden and controls must be immediately unlocked.
        expect(
          find.byKey(const Key('split_artist_ai_suggest_btn')),
          findsNothing,
        );
        await tester.tap(
          find.byKey(const Key('split_artist_add_target_btn')).first,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('split_artist_target_row_1')),
          findsOneWidget,
        );

        // Even if the stale completer resolves later, targets are not overwritten.
        aiCompleter.complete(const [ProposedArtistCredit(name: 'Stale AI')]);
        await tester.pumpAndSettle();
        expect(find.text('Stale AI'), findsNothing);
      },
    );

    testWidgets(
      'uses high-contrast card surface on target rows in both dark and light themes',
      (tester) async {
        for (final mode in const [ThemeMode.dark, ThemeMode.light]) {
          final service = _FakeSplitMusicService();
          final expectedTokens = mode == ThemeMode.dark
              ? LyraThemeTokens.dark()
              : LyraThemeTokens.light();
          await tester.pumpWidget(
            _wrapDialog(
              SplitArtistDialog(
                sourceArtist: compoundSource,
                allArtists: const [aimer, chelly],
                musicService: service,
                onClose: () {},
              ),
              themeMode: mode,
            ),
          );
          await tester.pumpAndSettle();

          final container = tester.widget<Container>(
            find.byKey(const Key('split_artist_target_row_0')),
          );
          final decoration = container.decoration! as BoxDecoration;
          expect(decoration.color, expectedTokens.card);
        }
      },
    );

    testWidgets(
      'calls onClose and avoids false RPC error banner when onCompleted throws after split commit',
      (tester) async {
        final service = _FakeSplitMusicService();
        var closeCount = 0;

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: compoundSource,
              allArtists: const [aimer, chelly],
              musicService: service,
              onCompleted: (_) {
                throw StateError('Parent refresh failed');
              },
              onClose: () => closeCount++,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('split_artist_target_name_0')).first,
          'Aimer',
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isA<StateError>());
        expect(closeCount, 1);
        expect(
          find.byKey(const Key('split_artist_error_banner')),
          findsNothing,
        );
      },
    );

    testWidgets('retries affected tracks loading after transient failure', (
      tester,
    ) async {
      var shouldFail = true;
      final service = _FakeSplitMusicService()
        ..onGetArtistTracks = (_) async {
          if (shouldFail) {
            throw Exception('Transient tracks error');
          }
          return const <Track>[
            Track(id: 't1', title: 'Recovered Track', albumTitle: 'Album R'),
          ];
        };

      await tester.pumpWidget(
        _wrapDialog(
          SplitArtistDialog(
            sourceArtist: compoundSource,
            allArtists: const [aimer, chelly],
            musicService: service,
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Unable to load affected tracks.'), findsOneWidget);
      expect(
        find.byKey(const Key('split_artist_retry_tracks_btn')).first,
        findsOneWidget,
      );

      shouldFail = false;
      await tester.tap(
        find.byKey(const Key('split_artist_retry_tracks_btn')).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Affected Tracks (1)'), findsOneWidget);
      expect(find.text('Recovered Track — Album R'), findsOneWidget);
      expect(find.byKey(const Key('split_artist_error_banner')), findsNothing);
    });

    testWidgets(
      'supports adding, editing roles, enforcing exclusive alias checkboxes, and removing target rows',
      (tester) async {
        final service = _FakeSplitMusicService();

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: compoundSource,
              allArtists: const [aimer, chelly],
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('split_artist_target_name_0')).first,
          'Aimer',
        );
        await tester.tap(
          find.byKey(const Key('split_artist_add_target_btn')).first,
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('split_artist_target_name_1')).first,
          'chelly',
        );
        await tester.tap(find.byKey(const Key('split_artist_target_role_1')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Featured').last);
        await tester.pumpAndSettle();

        // Check row 0 alias, then check row 1 alias -> row 0 must uncheck.
        await tester.tap(
          find.byKey(const Key('split_artist_alias_checkbox_0')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('split_artist_alias_checkbox_1')),
        );
        await tester.pumpAndSettle();

        // Add and remove a 3rd row.
        await tester.tap(
          find.byKey(const Key('split_artist_add_target_btn')).first,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('split_artist_target_row_2')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('split_artist_remove_target_2')).first,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('split_artist_target_row_2')),
          findsNothing,
        );

        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(service.splitCallCount, 1);
        expect(service.lastTargets!.length, 2);
        expect(service.lastTargets![0].artistId, aimer.id);
        expect(service.lastTargets![0].role, 'main');
        expect(service.lastTargets![1].artistId, chelly.id);
        expect(service.lastTargets![1].role, 'featured');
        expect(service.lastAliases!.single.artistId, chelly.id);
      },
    );

    testWidgets(
      'surfaces self-target, duplicate-target, and RPC error banners cleanly',
      (tester) async {
        final service = _FakeSplitMusicService()
          ..onSplitArtist =
              ({
                required sourceArtistId,
                required targets,
                aliasesToRecord,
                required deleteSourceIfEmpty,
                trackIds,
              }) async => throw Exception('Split RPC failed');

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: compoundSource,
              allArtists: const [aimer, chelly],
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Self-target (seeded with sourceArtist name).
        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();
        expect(service.splitCallCount, 0);
        expect(
          find.textContaining('cannot be the same as source artist'),
          findsOneWidget,
        );

        // Duplicate target.
        await tester.enterText(
          find.byKey(const Key('split_artist_target_name_0')).first,
          'Aimer',
        );
        await tester.tap(
          find.byKey(const Key('split_artist_add_target_btn')).first,
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('split_artist_target_name_1')).first,
          'aimer',
        );
        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();
        expect(service.splitCallCount, 0);
        expect(find.textContaining('Duplicate target artist'), findsOneWidget);

        // Remove duplicate -> RPC error surfaces cleanly.
        await tester.tap(
          find.byKey(const Key('split_artist_remove_target_1')).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();
        expect(service.splitCallCount, 1);
        expect(find.text('Split RPC failed'), findsOneWidget);
      },
    );

    testWidgets(
      'renders compact layout without overflow on 320px viewport and at 2.0x text scale in light theme',
      (tester) async {
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final service = _FakeSplitMusicService();
        const longSource = Artist(
          id: 'src-long',
          name: 'Aimer feat. chelly (EGOIST) & Hiroyuki Sawano',
        );

        // 1. Compact 320px mobile width exercises isCompactRow (< 340px).
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: longSource,
              allArtists: const [aimer, chelly],
              musicService: service,
              onClose: () {},
            ),
            themeMode: ThemeMode.light,
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final aliasLabel = tester.widget<Text>(
          find.text(
            'Record "${longSource.displayName}" as alias for this target',
          ),
        );
        expect(aliasLabel.maxLines, isNull);

        // 2. 2.0x Dynamic Type / text scaling renders without overflow.
        tester.view.physicalSize = const Size(480, 800);
        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: longSource,
              allArtists: const [aimer, chelly],
              musicService: service,
              onClose: () {},
            ),
            themeMode: ThemeMode.light,
            textScaleFactor: 2.0,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'rejects alias matching both omitted sourceArtist and another artist sharing the same name',
      (tester) async {
        final service = _FakeSplitMusicService();
        const srcA = Artist(id: 'src-dup', name: 'Aimer');
        const otherA = Artist(id: 'other-dup', name: 'aimer');

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: srcA,
              // srcA is omitted from allArtists, but otherA shares normalized name 'aimer'.
              allArtists: const [otherA],
              aliasesByAlias: const {
                'Eme': ['Aimer'],
              },
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('split_artist_target_name_0')).first,
          'Eme',
        );
        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(service.splitCallCount, 0);
        expect(
          find.byKey(const Key('split_artist_error_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('Ambiguous'), findsOneWidget);
      },
    );

    testWidgets(
      'renders error banner on high-contrast card surface in both dark and light themes',
      (tester) async {
        for (final mode in const [ThemeMode.dark, ThemeMode.light]) {
          final service = _FakeSplitMusicService()
            ..onGetArtistTracks = (_) async =>
                throw Exception('Tracks load error');
          final expectedTokens = mode == ThemeMode.dark
              ? LyraThemeTokens.dark()
              : LyraThemeTokens.light();

          await tester.pumpWidget(
            _wrapDialog(
              SplitArtistDialog(
                sourceArtist: compoundSource,
                allArtists: const [aimer, chelly],
                musicService: service,
                onClose: () {},
              ),
              themeMode: mode,
            ),
          );
          await tester.pumpAndSettle();

          final banner = tester.widget<Container>(
            find.byKey(const Key('split_artist_error_banner')),
          );
          final decoration = banner.decoration! as BoxDecoration;
          expect(decoration.color, expectedTokens.card);
        }
      },
    );

    testWidgets(
      'does not trigger redundant getArtistTracks RPC during modal route pop transition after mid-split update',
      (tester) async {
        final splitCompleter = Completer<SplitArtistResult>();
        final service = _FakeSplitMusicService()
          ..onSplitArtist =
              ({
                required sourceArtistId,
                required targets,
                aliasesToRecord,
                required deleteSourceIfEmpty,
                trackIds,
              }) => splitCompleter.future;
        final sourceNotifier = ValueNotifier<Artist>(compoundSource);
        addTearDown(sourceNotifier.dispose);

        await tester.pumpWidget(
          _wrapDialog(
            Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showDialog<void>(
                    context: context,
                    builder: (dialogContext) => ValueListenableBuilder<Artist>(
                      valueListenable: sourceNotifier,
                      builder: (_, source, _) => SplitArtistDialog(
                        sourceArtist: source,
                        allArtists: const [aimer, chelly],
                        musicService: service,
                        onClose: () => Navigator.of(dialogContext).pop(),
                      ),
                    ),
                  );
                },
                child: const Text('Open Split'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open Split'));
        await tester.pumpAndSettle();
        expect(service.getTracksCallCount, 1);

        await tester.enterText(
          find.byKey(const Key('split_artist_target_name_0')).first,
          'Aimer',
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pump();

        // Mutate sourceArtist while split is in-flight.
        sourceNotifier.value = otherSource;
        await tester.pump();

        splitCompleter.complete(
          const SplitArtistResult(sourceArtistId: 'src-1'),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('split_artist_dialog')), findsNothing);
        expect(service.getTracksCallCount, 1);
      },
    );
  });
}

class _SplitHostHarness extends StatefulWidget {
  final Artist initialSource;
  final List<Artist> allArtists;
  final MusicService musicService;
  final void Function(void Function(Artist))? onRegisterUpdater;
  final void Function(
    SplitArtistResult result,
    void Function(Artist) updateSource,
  )?
  onCompleted;
  final VoidCallback onClose;

  const _SplitHostHarness({
    required this.initialSource,
    required this.allArtists,
    required this.musicService,
    this.onRegisterUpdater,
    this.onCompleted,
    required this.onClose,
  });

  @override
  State<_SplitHostHarness> createState() => _SplitHostHarnessState();
}

class _SplitHostHarnessState extends State<_SplitHostHarness> {
  late Artist _source;

  @override
  void initState() {
    super.initState();
    _source = widget.initialSource;
    widget.onRegisterUpdater?.call(_setSource);
  }

  void _setSource(Artist next) {
    setState(() => _source = next);
  }

  @override
  Widget build(BuildContext context) {
    return SplitArtistDialog(
      sourceArtist: _source,
      allArtists: widget.allArtists,
      musicService: widget.musicService,
      onCompleted: (result) => widget.onCompleted?.call(result, _setSource),
      onClose: widget.onClose,
    );
  }
}
