// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/widgets/lyra_button.dart';
import 'package:ui/design_system/widgets/lyra_checkbox.dart';
import 'package:ui/design_system/widgets/lyra_input.dart';
import 'package:ui/design_system/widgets/lyra_select.dart';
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
  addTearDown(themeModeNotifier.dispose);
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

    testWidgets(
      'pre-populates deterministic Tier 0 targets and resolves known alias seed to canonical artistId',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        // 1. Compound semicolon name pre-populates 2 main rows.
        const compound = Artist(id: 'art_comp', name: 'Yorushika; Suis');
        final service1 = _FakeSplitMusicService();

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: compound,
              musicService: service1,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('split_artist_target_row_0')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('split_artist_target_row_1')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(service1.splitCallCount, 1);
        expect(service1.lastTargets?.length, 2);
        expect(service1.lastTargets?[0].name, 'Yorushika');
        expect(service1.lastTargets?[0].role, 'main');
        expect(service1.lastTargets?[1].name, 'Suis');
        expect(service1.lastTargets?[1].role, 'main');

        // 2. Known alias resolves on initial Tier 0 seed to canonical artistId and auto-records alias.
        const canonical = Artist(id: 'art_canon', name: 'Yorushika');
        const aliasArtist = Artist(id: 'art_alias', name: 'ヨルシカ');
        final service2 = _FakeSplitMusicService();

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: aliasArtist,
              allArtists: const <Artist>[canonical, aliasArtist],
              aliasesByAlias: const <String, List<String>>{
                'ヨルシカ': <String>['Yorushika'],
              },
              musicService: service2,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Yorushika'), findsOneWidget);
        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(service2.splitCallCount, 1);
        expect(service2.lastTargets?.single.artistId, 'art_canon');
        expect(service2.lastTargets?.single.name, isNull);
        expect(service2.lastAliases?.single.artistId, 'art_canon');
        expect(service2.lastAliases?.single.canonicalArtistName, isNull);
        expect(service2.lastAliases?.single.aliasName, 'ヨルシカ');
      },
    );

    testWidgets(
      'disposing dialog during slow readApiKey does not invoke parser or throw',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final slowSecrets = _SlowSecretStore();
        var transportCalls = 0;
        final parser = LlmMetadataParserService(
          transport: _StubLlmHttpTransport((uri, headers, body, token) async {
            transportCalls++;
            return const LlmHttpResponse(statusCode: 200, body: '{}');
          }),
        );
        addTearDown(parser.dispose);

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: slowSecrets,
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4o-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
        );
        addTearDown(settingsCtrl.dispose);

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: compoundSource,
              musicService: _FakeSplitMusicService(),
              aiSettingsController: settingsCtrl,
              parserService: parser,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('split_artist_ai_suggest_btn')).first,
        );
        await tester.pump();
        expect(slowSecrets.readCount, 1);

        await tester.pumpWidget(_wrapDialog(const SizedBox.shrink()));
        slowSecrets.completer.complete('sk-late');
        await tester.pumpAndSettle();

        expect(transportCalls, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'skips readApiKey for local LLM provider before invoking parser',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final slowSecrets = _SlowSecretStore();
        var transportCalls = 0;
        final parser = LlmMetadataParserService(
          transport: _StubLlmHttpTransport((uri, headers, body, token) async {
            transportCalls++;
            return LlmHttpResponse(
              statusCode: 200,
              body: jsonEncode(<String, dynamic>{
                'choices': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'message': <String, dynamic>{
                      'content': jsonEncode(<String, dynamic>{
                        'items': <Map<String, dynamic>>[
                          <String, dynamic>{
                            'item_id': 't0',
                            'artists': <Map<String, dynamic>>[
                              <String, dynamic>{
                                'name': 'Aimer (Canonical)',
                                'role': 'main',
                              },
                              <String, dynamic>{
                                'name': 'chelly (EGOIST)',
                                'role': 'featured',
                              },
                            ],
                          },
                        ],
                      }),
                    },
                  },
                ],
              }),
            );
          }),
        );
        addTearDown(parser.dispose);

        final localSettingsCtrl = AiAssistantSettingsController(
          secretStore: slowSecrets,
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(enabled: true),
        );
        addTearDown(localSettingsCtrl.dispose);

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: compoundSource,
              musicService: _FakeSplitMusicService(),
              aiSettingsController: localSettingsCtrl,
              parserService: parser,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('split_artist_ai_suggest_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(slowSecrets.readCount, 0);
        expect(transportCalls, 1);
        expect(find.text('Aimer (Canonical)'), findsOneWidget);
        expect(find.text('chelly (EGOIST)'), findsOneWidget);
        expect(
          find.byKey(const Key('split_artist_error_banner')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'blocks AI suggest while tracks are loading and disables row controls during AI suggest and submit',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final tracksCompleter = Completer<List<Track>>();
        final aiCompleter = Completer<List<ProposedArtistCredit>>();
        final submitCompleter = Completer<SplitArtistResult>();
        var aiCalls = 0;

        final service = _FakeSplitMusicService();
        service.onGetArtistTracks = (_) => tracksCompleter.future;
        service.onSplitArtist =
            ({
              required sourceArtistId,
              required targets,
              aliasesToRecord,
              required deleteSourceIfEmpty,
              trackIds,
            }) => submitCompleter.future;

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: const Artist(id: 'src-1', name: 'Aimer; chelly'),
              allArtists: const <Artist>[compoundSource, aimer, chelly],
              musicService: service,
              customAiSuggester: (artist, tracks) {
                aiCalls++;
                return aiCompleter.future;
              },
              onClose: () {},
            ),
          ),
        );
        await tester.pump();

        // 1. While tracks are loading, AI suggest cannot trigger.
        expect(
          tester
              .widget<LyraButton>(
                find.byKey(const Key('split_artist_ai_suggest_btn')).first,
              )
              .onPressed,
          isNull,
        );
        expect(aiCalls, 0);

        tracksCompleter.complete(const <Track>[
          Track(id: 'tr_1', title: 'Track 1', albumTitle: 'Album A'),
        ]);
        await tester.pumpAndSettle();

        // 2. During AI suggest, all row controls and add/remove buttons are locked.
        await tester.tap(
          find.byKey(const Key('split_artist_ai_suggest_btn')).first,
        );
        await tester.pump();
        expect(aiCalls, 1);

        expect(
          tester
              .widget<LyraInput>(
                find.byKey(const Key('split_artist_target_name_0')).first,
              )
              .enabled,
          isFalse,
        );
        expect(
          tester
              .widget<LyraSelect<String>>(
                find.byKey(const Key('split_artist_target_role_0')).first,
              )
              .enabled,
          isFalse,
        );
        expect(
          tester
              .widget<LyraCheckbox>(
                find.ancestor(
                  of: find.byKey(const Key('split_artist_alias_checkbox_0')),
                  matching: find.byType(LyraCheckbox),
                ),
              )
              .enabled,
          isFalse,
        );
        expect(
          tester
              .widget<LyraCheckbox>(
                find.ancestor(
                  of: find.byKey(
                    const Key('split_artist_delete_source_checkbox'),
                  ),
                  matching: find.byType(LyraCheckbox),
                ),
              )
              .enabled,
          isFalse,
        );
        expect(
          tester
              .widget<LyraButton>(
                find.byKey(const Key('split_artist_add_target_btn')).first,
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<LyraButton>(
                find.byKey(const Key('split_artist_remove_target_0')).first,
              )
              .onPressed,
          isNull,
        );
        expect(
          find.byKey(const Key('split_artist_target_row_1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('split_artist_target_row_2')),
          findsNothing,
        );

        aiCompleter.complete(const <ProposedArtistCredit>[
          ProposedArtistCredit(name: 'Aimer', role: ArtistCreditRole.main),
          ProposedArtistCredit(name: 'chelly', role: ArtistCreditRole.featured),
        ]);
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<LyraInput>(
                find.byKey(const Key('split_artist_target_name_0')).first,
              )
              .enabled,
          isTrue,
        );

        // 3. During submit, all row controls are locked again.
        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pump();

        expect(
          tester
              .widget<LyraInput>(
                find.byKey(const Key('split_artist_target_name_0')).first,
              )
              .enabled,
          isFalse,
        );
        expect(
          tester
              .widget<LyraSelect<String>>(
                find.byKey(const Key('split_artist_target_role_0')).first,
              )
              .enabled,
          isFalse,
        );
        expect(
          tester
              .widget<LyraCheckbox>(
                find.ancestor(
                  of: find.byKey(const Key('split_artist_alias_checkbox_0')),
                  matching: find.byType(LyraCheckbox),
                ),
              )
              .enabled,
          isFalse,
        );
        expect(
          tester
              .widget<LyraCheckbox>(
                find.ancestor(
                  of: find.byKey(
                    const Key('split_artist_delete_source_checkbox'),
                  ),
                  matching: find.byType(LyraCheckbox),
                ),
              )
              .enabled,
          isFalse,
        );
        expect(
          tester
              .widget<LyraButton>(
                find.byKey(const Key('split_artist_add_target_btn')).first,
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<LyraButton>(
                find.byKey(const Key('split_artist_remove_target_0')).first,
              )
              .onPressed,
          isNull,
        );

        submitCompleter.complete(
          const SplitArtistResult(
            sourceArtistId: 'src-1',
            sourceDeleted: true,
            affectedTrackCount: 1,
            targetArtistIds: <String>['a-aimer', 'a-chelly'],
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('PopScope blocks pop while split submission is in flight', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final submitCompleter = Completer<SplitArtistResult>();
      final service = _FakeSplitMusicService()
        ..onSplitArtist =
            ({
              required sourceArtistId,
              required targets,
              aliasesToRecord,
              required deleteSourceIfEmpty,
              trackIds,
            }) => submitCompleter.future;

      await tester.pumpWidget(
        _wrapDialog(
          SplitArtistDialog(
            sourceArtist: const Artist(id: 'src-1', name: 'Aimer; chelly'),
            musicService: service,
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final popScopeBefore = tester.widget<PopScope>(
        find
            .ancestor(
              of: find.byKey(const Key('split_artist_dialog')),
              matching: find.byType(PopScope),
            )
            .first,
      );
      expect(popScopeBefore.canPop, isTrue);

      await tester.tap(find.byKey(const Key('split_artist_submit_btn')).first);
      await tester.pump();

      final popScopeDuring = tester.widget<PopScope>(
        find
            .ancestor(
              of: find.byKey(const Key('split_artist_dialog')),
              matching: find.byType(PopScope),
            )
            .first,
      );
      expect(popScopeDuring.canPop, isFalse);

      submitCompleter.complete(
        const SplitArtistResult(
          sourceArtistId: 'src-1',
          sourceDeleted: true,
          affectedTrackCount: 1,
          targetArtistIds: <String>['t1', 't2'],
        ),
      );
      await tester.pumpAndSettle();
    });

    testWidgets(
      'defers controller disposal cleanly when removing a focused row and replacing rows via AI suggest',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: const Artist(id: 'src-1', name: 'Aimer; chelly'),
              allArtists: const <Artist>[compoundSource, aimer, chelly],
              musicService: _FakeSplitMusicService(),
              customAiSuggester: (_, _) async => const <ProposedArtistCredit>[
                ProposedArtistCredit(name: 'Alpha Canonical'),
                ProposedArtistCredit(name: 'Beta Canonical'),
              ],
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('split_artist_target_name_0')).first,
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('split_artist_remove_target_0')).first,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.tap(
          find.byKey(const Key('split_artist_ai_suggest_btn')).first,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Alpha Canonical'), findsOneWidget);
        expect(find.text('Beta Canonical'), findsOneWidget);
      },
    );

    testWidgets(
      'blocks cross-row alias-to-canonical duplicate, blocks self-split alias, and discards stale getArtistTracks across didUpdateWidget',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const source1 = Artist(id: 'src_1', name: 'Joe Hisaishi; Guest');
        const source2 = Artist(id: 'src_2', name: 'Ryuichi Sakamoto');
        const canonical = Artist(id: 'art_canon', name: 'Joe Hisaishi');

        final firstTracksCompleter = Completer<List<Track>>();
        final secondTracksCompleter = Completer<List<Track>>();
        final service = _FakeSplitMusicService()
          ..onGetArtistTracks = (artistId) {
            if (artistId == source1.id) return firstTracksCompleter.future;
            return secondTracksCompleter.future;
          };

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: source1,
              allArtists: const <Artist>[source1, source2, canonical],
              aliasesByAlias: const <String, List<String>>{
                '久石譲': <String>['Joe Hisaishi'],
              },
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pump();

        // Swap sourceArtist while source1 tracks are still in flight.
        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: source2,
              allArtists: const <Artist>[source1, source2, canonical],
              aliasesByAlias: const <String, List<String>>{
                '久石譲': <String>['Joe Hisaishi'],
                'prof. sakamoto': <String>['Ryuichi Sakamoto'],
              },
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pump();

        secondTracksCompleter.complete(const <Track>[
          Track(id: 't_src2', title: 'Merry Christmas Mr. Lawrence'),
        ]);
        await tester.pumpAndSettle();
        expect(find.text('Affected Tracks (1)'), findsOneWidget);

        firstTracksCompleter.complete(const <Track>[
          Track(id: 't_stale_1', title: 'Stale 1'),
          Track(id: 't_stale_2', title: 'Stale 2'),
        ]);
        await tester.pumpAndSettle();
        expect(find.text('Affected Tracks (1)'), findsOneWidget);

        // 1. Self-split alias block: "Prof. Sakamoto" resolves to source2.id.
        await tester.enterText(
          find.byKey(const Key('split_artist_target_name_0')).first,
          'Prof. Sakamoto',
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(service.splitCallCount, 0);
        expect(
          find.textContaining('is an alias of source artist'),
          findsOneWidget,
        );

        // 2. Cross-row alias-to-canonical duplicate block: 'Joe Hisaishi' + '久石譲'.
        await tester.enterText(
          find.byKey(const Key('split_artist_target_name_0')).first,
          'Joe Hisaishi',
        );
        await tester.tap(
          find.byKey(const Key('split_artist_add_target_btn')).first,
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('split_artist_target_name_1')).first,
          '久石譲',
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('split_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(service.splitCallCount, 0);
        expect(find.textContaining('Duplicate target artist'), findsOneWidget);
      },
    );

    testWidgets(
      'discards stale AI suggestion or error after sourceArtist swap without clearing active _isSuggestingAi',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final service = _FakeSplitMusicService();
        final req1 = Completer<List<ProposedArtistCredit>>();
        final req2 = Completer<List<ProposedArtistCredit>>();
        final req3 = Completer<List<ProposedArtistCredit>>();
        var callCount = 0;

        Future<List<ProposedArtistCredit>> suggester(
          Artist artist,
          List<Track> tracks,
        ) {
          callCount++;
          if (callCount == 1) return req1.future;
          if (callCount == 2) return req2.future;
          return req3.future;
        }

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: compoundSource,
              allArtists: const <Artist>[compoundSource, otherSource],
              musicService: service,
              customAiSuggester: suggester,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('split_artist_ai_suggest_btn')).first,
        );
        await tester.pump();
        expect(callCount, 1);
        expect(find.text('Suggesting...'), findsOneWidget);

        // Swap sourceArtist while req1 is in flight.
        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: otherSource,
              allArtists: const <Artist>[compoundSource, otherSource],
              musicService: service,
              customAiSuggester: suggester,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Suggest with AI'), findsOneWidget);

        await tester.tap(
          find.byKey(const Key('split_artist_ai_suggest_btn')).first,
        );
        await tester.pump();
        expect(callCount, 2);
        expect(find.text('Suggesting...'), findsOneWidget);

        // Completing stale req1 must not apply targets or clear Suggesting... for req2.
        req1.complete(const <ProposedArtistCredit>[
          ProposedArtistCredit(name: 'Stale Artist One'),
        ]);
        await tester.pump();
        expect(find.text('Stale Artist One'), findsNothing);
        expect(find.text('Suggesting...'), findsOneWidget);

        req2.complete(const <ProposedArtistCredit>[
          ProposedArtistCredit(name: 'Fresh Artist Two'),
          ProposedArtistCredit(
            name: 'Fresh Guest B',
            role: ArtistCreditRole.featured,
          ),
        ]);
        await tester.pumpAndSettle();
        expect(find.text('Fresh Artist Two'), findsOneWidget);
        expect(find.text('Fresh Guest B'), findsOneWidget);
        expect(find.text('Suggest with AI'), findsOneWidget);

        // Stale req3 error after swapping back must be ignored.
        await tester.tap(
          find.byKey(const Key('split_artist_ai_suggest_btn')).first,
        );
        await tester.pump();
        expect(callCount, 3);

        await tester.pumpWidget(
          _wrapDialog(
            SplitArtistDialog(
              sourceArtist: compoundSource,
              allArtists: const <Artist>[compoundSource, otherSource],
              musicService: service,
              customAiSuggester: suggester,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        req3.completeError(Exception('Stale AI failure should be ignored'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Stale AI failure should be ignored'),
          findsNothing,
        );
      },
    );
  });
}

class _SlowSecretStore implements SecretStore {
  final Completer<String?> completer = Completer<String?>();
  int readCount = 0;

  @override
  Future<String?> readApiKey(String slot, {bool includeEnvFallback = true}) {
    readCount++;
    return completer.future;
  }

  @override
  Future<void> writeApiKey(String slot, String? key) async {}

  @override
  Future<void> deleteApiKey(String slot) async {}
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
