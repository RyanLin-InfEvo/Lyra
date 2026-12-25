// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/widgets/lyra_button.dart';
import 'package:ui/features/artists/merge_artist_dialog.dart';
import 'package:ui/features/models/artist.dart';
import 'package:ui/features/models/artist_governance.dart';
import 'package:ui/features/services/music_service.dart';

class _FakeMergeMusicService implements MusicService, ArtistGovernanceService {
  Future<MergeArtistPreview> Function({
    required String targetArtistId,
    required List<String> sourceArtistIds,
    required bool recordSourceNamesAsAliases,
    required bool preferTargetRoleOnConflict,
  })?
  onPreview;

  Future<MergeArtistResult> Function({
    required String targetArtistId,
    required List<String> sourceArtistIds,
    required bool recordSourceNamesAsAliases,
    required bool preferTargetRoleOnConflict,
  })?
  onMerge;

  int previewCallCount = 0;
  int mergeCallCount = 0;

  @override
  Future<MergeArtistPreview> getMergeArtistPreview({
    required String targetArtistId,
    required List<String> sourceArtistIds,
    bool recordSourceNamesAsAliases = true,
    bool preferTargetRoleOnConflict = true,
  }) {
    previewCallCount++;
    if (onPreview != null) {
      return onPreview!(
        targetArtistId: targetArtistId,
        sourceArtistIds: sourceArtistIds,
        recordSourceNamesAsAliases: recordSourceNamesAsAliases,
        preferTargetRoleOnConflict: preferTargetRoleOnConflict,
      );
    }
    return Future<MergeArtistPreview>.value(
      const MergeArtistPreview(
        migratedTrackCount: 3,
        mergedImageCount: 1,
        mergedTagCount: 2,
        mergedTextCount: 1,
        aliasesToAdd: <String>['Alias One'],
      ),
    );
  }

  @override
  Future<MergeArtistResult> mergeArtist({
    required String targetArtistId,
    required List<String> sourceArtistIds,
    bool recordSourceNamesAsAliases = true,
    bool preferTargetRoleOnConflict = true,
  }) {
    mergeCallCount++;
    if (onMerge != null) {
      return onMerge!(
        targetArtistId: targetArtistId,
        sourceArtistIds: sourceArtistIds,
        recordSourceNamesAsAliases: recordSourceNamesAsAliases,
        preferTargetRoleOnConflict: preferTargetRoleOnConflict,
      );
    }
    return Future<MergeArtistResult>.value(
      MergeArtistResult(
        targetArtistId: targetArtistId,
        mergedSourceArtistIds: sourceArtistIds,
        migratedTrackCount: 3,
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
  const artistA = Artist(id: 'a1', name: 'Aimer');
  const artistB = Artist(id: 'a2', name: 'Aimer (JP)');
  const artistC = Artist(id: 'a3', name: 'エメ');

  group('MergeArtistDialog', () {
    testWidgets('deduplicates selected artists and blocks merge when < 2', (
      tester,
    ) async {
      final service = _FakeMergeMusicService();
      await tester.pumpWidget(
        _wrapDialog(
          MergeArtistDialog(
            selectedArtists: const [artistA, artistA],
            musicService: service,
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Select at least 2 artists to merge.'), findsOneWidget);
      expect(service.previewCallCount, 0);
    });

    testWidgets(
      'preserves transferred aliases matching a source name when recordSourceNamesAsAliases is false',
      (tester) async {
        final service = _FakeMergeMusicService()
          ..onPreview =
              ({
                required targetArtistId,
                required sourceArtistIds,
                required recordSourceNamesAsAliases,
                required preferTargetRoleOnConflict,
              }) async {
                if (recordSourceNamesAsAliases) {
                  return const MergeArtistPreview(
                    migratedTrackCount: 4,
                    aliasesToAdd: <String>['Aimer (JP)', 'エメ'],
                  );
                }
                // Backend omits source canonical names, but still transfers an
                // existing Artist_Alias on source B whose text matches source C.
                return const MergeArtistPreview(
                  migratedTrackCount: 4,
                  aliasesToAdd: <String>['エメ'],
                );
              };

        await tester.pumpWidget(
          _wrapDialog(
            MergeArtistDialog(
              selectedArtists: const [artistA, artistB, artistC],
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Uncheck "Record source artist names as aliases"
        await tester.tap(
          find.byKey(const Key('merge_artist_record_aliases_checkbox')),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Aliases to transfer: エメ (source names skipped)'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'drops stale out-of-order preview responses via sequence guard',
      (tester) async {
        final first = Completer<MergeArtistPreview>();
        final second = Completer<MergeArtistPreview>();
        var calls = 0;

        final service = _FakeMergeMusicService()
          ..onPreview =
              ({
                required targetArtistId,
                required sourceArtistIds,
                required recordSourceNamesAsAliases,
                required preferTargetRoleOnConflict,
              }) {
                calls++;
                return calls == 1 ? first.future : second.future;
              };

        await tester.pumpWidget(
          _wrapDialog(
            MergeArtistDialog(
              selectedArtists: const [artistA, artistB],
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pump();

        // Trigger a second preview before the first resolves.
        await tester.tap(
          find.byKey(const Key('merge_artist_prefer_target_role_checkbox')),
        );
        await tester.pump();

        second.complete(
          const MergeArtistPreview(migratedTrackCount: 9, mergedImageCount: 2),
        );
        await tester.pumpAndSettle();

        // Complete the stale first request afterwards; UI must keep 9, not 1.
        first.complete(
          const MergeArtistPreview(migratedTrackCount: 1, mergedImageCount: 0),
        );
        await tester.pumpAndSettle();

        expect(find.text('9'), findsOneWidget);
        expect(find.text('1'), findsNothing);
      },
    );

    testWidgets(
      'calls onClose even when onCompleted synchronously mutates selectedArtists',
      (tester) async {
        final service = _FakeMergeMusicService();
        var closeCount = 0;
        MergeArtistResult? completedResult;

        await tester.pumpWidget(
          _wrapDialog(
            _MergeHostHarness(
              initialArtists: const [artistA, artistB],
              musicService: service,
              onCompleted: (result, updateArtists) {
                completedResult = result;
                // Parent removes merged source artist immediately.
                updateArtists(const [artistA]);
              },
              onClose: () => closeCount++,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('merge_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(completedResult, isNotNull);
        expect(closeCount, 1);
      },
    );

    testWidgets(
      'does not fire onCompleted or onClose if unmounted before merge completes',
      (tester) async {
        final mergeCompleter = Completer<MergeArtistResult>();
        final service = _FakeMergeMusicService()
          ..onMerge =
              ({
                required targetArtistId,
                required sourceArtistIds,
                required recordSourceNamesAsAliases,
                required preferTargetRoleOnConflict,
              }) => mergeCompleter.future;

        var completedCount = 0;
        var closeCount = 0;

        await tester.pumpWidget(
          _wrapDialog(
            MergeArtistDialog(
              selectedArtists: const [artistA, artistB],
              musicService: service,
              onCompleted: (_) => completedCount++,
              onClose: () => closeCount++,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('merge_artist_submit_btn')).first,
        );
        await tester.pump();

        // Unmount dialog while mergeArtist is still in flight.
        await tester.pumpWidget(_wrapDialog(const SizedBox.shrink()));
        await tester.pump();

        mergeCompleter.complete(
          const MergeArtistResult(
            targetArtistId: 'a1',
            mergedSourceArtistIds: ['a2'],
          ),
        );
        await tester.pumpAndSettle();

        expect(completedCount, 0);
        expect(closeCount, 0);
      },
    );

    testWidgets(
      'keeps submission locked when didUpdateWidget changes selectedArtists mid-merge',
      (tester) async {
        final mergeCompleter = Completer<MergeArtistResult>();
        final service = _FakeMergeMusicService()
          ..onMerge =
              ({
                required targetArtistId,
                required sourceArtistIds,
                required recordSourceNamesAsAliases,
                required preferTargetRoleOnConflict,
              }) => mergeCompleter.future;

        late void Function(List<Artist>) updateArtists;
        var closeCount = 0;

        await tester.pumpWidget(
          _wrapDialog(
            _MergeHostHarness(
              initialArtists: const [artistA, artistB],
              musicService: service,
              onRegisterUpdater: (fn) => updateArtists = fn,
              onClose: () => closeCount++,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('merge_artist_submit_btn')).first,
        );
        await tester.pump();
        expect(find.text('Merging...'), findsOneWidget);

        // Parent changes selectedArtists while merge is still running.
        updateArtists(const [artistA, artistC]);
        await tester.pump();

        // Must remain locked in submitting state and block cancel/double submit.
        expect(find.text('Merging...'), findsOneWidget);
        await tester.tap(
          find.byKey(const Key('merge_artist_cancel_btn')).first,
        );
        await tester.tap(
          find.byKey(const Key('merge_artist_submit_btn')).first,
        );
        await tester.pump();
        expect(closeCount, 0);
        expect(service.mergeCallCount, 1);

        mergeCompleter.complete(
          const MergeArtistResult(
            targetArtistId: 'a1',
            mergedSourceArtistIds: ['a2'],
          ),
        );
        await tester.pumpAndSettle();
        expect(closeCount, 1);
      },
    );

    testWidgets(
      'reloads preview when musicService instance changes with identical artist IDs',
      (tester) async {
        final service1 = _FakeMergeMusicService()
          ..onPreview =
              ({
                required targetArtistId,
                required sourceArtistIds,
                required recordSourceNamesAsAliases,
                required preferTargetRoleOnConflict,
              }) async => const MergeArtistPreview(migratedTrackCount: 2);

        final service2 = _FakeMergeMusicService()
          ..onPreview =
              ({
                required targetArtistId,
                required sourceArtistIds,
                required recordSourceNamesAsAliases,
                required preferTargetRoleOnConflict,
              }) async => const MergeArtistPreview(migratedTrackCount: 7);

        await tester.pumpWidget(
          _wrapDialog(
            MergeArtistDialog(
              selectedArtists: const [artistA, artistB],
              musicService: service1,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('2'), findsOneWidget);

        await tester.pumpWidget(
          _wrapDialog(
            MergeArtistDialog(
              selectedArtists: const [artistA, artistB],
              musicService: service2,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('7'), findsOneWidget);
        expect(service2.previewCallCount, 1);
      },
    );

    testWidgets('clicking checkbox label toggles recordSourceNamesAsAliases', (
      tester,
    ) async {
      final service = _FakeMergeMusicService();
      bool? lastRecordAliases;
      service.onPreview =
          ({
            required targetArtistId,
            required sourceArtistIds,
            required recordSourceNamesAsAliases,
            required preferTargetRoleOnConflict,
          }) async {
            lastRecordAliases = recordSourceNamesAsAliases;
            return const MergeArtistPreview(migratedTrackCount: 1);
          };

      await tester.pumpWidget(
        _wrapDialog(
          MergeArtistDialog(
            selectedArtists: const [artistA, artistB],
            musicService: service,
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(lastRecordAliases, isTrue);

      await tester.tap(find.text('Record source artist names as aliases'));
      await tester.pumpAndSettle();
      expect(lastRecordAliases, isFalse);
    });

    testWidgets(
      'surfaces preview error with Retry recovery and role conflicts',
      (tester) async {
        var shouldFail = true;
        final service = _FakeMergeMusicService()
          ..onPreview =
              ({
                required targetArtistId,
                required sourceArtistIds,
                required recordSourceNamesAsAliases,
                required preferTargetRoleOnConflict,
              }) async {
                if (shouldFail) {
                  throw Exception('Database busy');
                }
                return const MergeArtistPreview(
                  migratedTrackCount: 5,
                  roleConflicts: <MergeRoleConflict>[
                    MergeRoleConflict(
                      trackId: 'trk-42',
                      targetRole: 'main',
                      sourceArtistId: 'a2',
                      sourceRole: 'featured',
                      resolvedRole: 'main',
                    ),
                  ],
                );
              };

        await tester.pumpWidget(
          _wrapDialog(
            MergeArtistDialog(
              selectedArtists: const [artistA, artistB],
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Preview unavailable.'), findsOneWidget);
        expect(find.text('Database busy'), findsOneWidget);

        shouldFail = false;
        await tester.tap(
          find.byKey(const Key('merge_artist_retry_preview_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(find.text('Role Conflicts (1)'), findsOneWidget);
        expect(
          find.text('Track trk-42: Main vs Featured → Main'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'surfaces mergeArtist error on normal failure without dropping banner',
      (tester) async {
        final service = _FakeMergeMusicService()
          ..onMerge =
              ({
                required targetArtistId,
                required sourceArtistIds,
                required recordSourceNamesAsAliases,
                required preferTargetRoleOnConflict,
              }) async {
                throw Exception('Merge transaction failed');
              };

        await tester.pumpWidget(
          _wrapDialog(
            MergeArtistDialog(
              selectedArtists: const [artistA, artistB],
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('merge_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('merge_artist_error_banner')),
          findsOneWidget,
        );
        expect(find.text('Merge transaction failed'), findsOneWidget);
      },
    );

    testWidgets(
      'syncs new selection cleanly without leaking stale error when mid-merge update precedes failure',
      (tester) async {
        final mergeCompleter = Completer<MergeArtistResult>();
        final service = _FakeMergeMusicService()
          ..onPreview =
              ({
                required targetArtistId,
                required sourceArtistIds,
                required recordSourceNamesAsAliases,
                required preferTargetRoleOnConflict,
              }) async {
                final count = sourceArtistIds.contains('a3') ? 11 : 3;
                return MergeArtistPreview(migratedTrackCount: count);
              }
          ..onMerge =
              ({
                required targetArtistId,
                required sourceArtistIds,
                required recordSourceNamesAsAliases,
                required preferTargetRoleOnConflict,
              }) => mergeCompleter.future;

        late void Function(List<Artist>) updateArtists;

        await tester.pumpWidget(
          _wrapDialog(
            _MergeHostHarness(
              initialArtists: const [artistA, artistB],
              musicService: service,
              onRegisterUpdater: (fn) => updateArtists = fn,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('merge_artist_submit_btn')).first,
        );
        await tester.pump();

        updateArtists(const [artistA, artistC]);
        await tester.pump();

        mergeCompleter.completeError(Exception('Old merge failed'));
        await tester.pumpAndSettle();

        // Synced to new selection (11 tracks) without showing stale error from old pair.
        expect(find.text('11'), findsOneWidget);
        expect(find.text('Old merge failed'), findsNothing);
      },
    );

    testWidgets(
      'uses high-contrast card surface on preview card in both dark and light themes',
      (tester) async {
        for (final mode in const [ThemeMode.dark, ThemeMode.light]) {
          final service = _FakeMergeMusicService();
          final expectedTokens = mode == ThemeMode.dark
              ? LyraThemeTokens.dark()
              : LyraThemeTokens.light();
          await tester.pumpWidget(
            _wrapDialog(
              MergeArtistDialog(
                selectedArtists: const [artistA, artistB],
                musicService: service,
                onClose: () {},
              ),
              themeMode: mode,
            ),
          );
          await tester.pumpAndSettle();

          final container = tester.widget<Container>(
            find.byKey(const Key('merge_artist_preview_card')),
          );
          final decoration = container.decoration! as BoxDecoration;
          expect(decoration.color, expectedTokens.card);
        }
      },
    );

    testWidgets(
      'calls onClose and avoids false RPC error banner when onCompleted throws after commit',
      (tester) async {
        final service = _FakeMergeMusicService();
        var closeCount = 0;

        await tester.pumpWidget(
          _wrapDialog(
            MergeArtistDialog(
              selectedArtists: const [artistA, artistB],
              musicService: service,
              onCompleted: (_) {
                throw StateError('Parent refresh failed');
              },
              onClose: () => closeCount++,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('merge_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isA<StateError>());
        expect(closeCount, 1);
        expect(
          find.byKey(const Key('merge_artist_error_banner')),
          findsNothing,
        );
      },
    );

    testWidgets('renders position delta for same-role position conflicts', (
      tester,
    ) async {
      final service = _FakeMergeMusicService()
        ..onPreview =
            ({
              required targetArtistId,
              required sourceArtistIds,
              required recordSourceNamesAsAliases,
              required preferTargetRoleOnConflict,
            }) async => const MergeArtistPreview(
              migratedTrackCount: 1,
              roleConflicts: <MergeRoleConflict>[
                MergeRoleConflict(
                  trackId: 'trk-pos',
                  targetRole: 'main',
                  sourceArtistId: 'a2',
                  sourceRole: 'main',
                  resolvedRole: 'main',
                  targetPosition: 1,
                  sourcePosition: 0,
                  resolvedPosition: 0,
                ),
              ],
            );

      await tester.pumpWidget(
        _wrapDialog(
          MergeArtistDialog(
            selectedArtists: const [artistA, artistB],
            musicService: service,
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Track trk-pos: Main (#2) vs Main (#1) → Main (#1)'),
        findsOneWidget,
      );
    });

    testWidgets(
      'switches target artist via dropdown and submits exact merge parameters',
      (tester) async {
        String? mergedTargetId;
        List<String>? mergedSourceIds;
        bool? mergedRecordAliases;
        bool? mergedPreferTargetRole;

        final service = _FakeMergeMusicService()
          ..onMerge =
              ({
                required targetArtistId,
                required sourceArtistIds,
                required recordSourceNamesAsAliases,
                required preferTargetRoleOnConflict,
              }) async {
                mergedTargetId = targetArtistId;
                mergedSourceIds = sourceArtistIds;
                mergedRecordAliases = recordSourceNamesAsAliases;
                mergedPreferTargetRole = preferTargetRoleOnConflict;
                return MergeArtistResult(
                  targetArtistId: targetArtistId,
                  mergedSourceArtistIds: sourceArtistIds,
                );
              };

        await tester.pumpWidget(
          _wrapDialog(
            MergeArtistDialog(
              selectedArtists: const [artistA, artistB, artistC],
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('merge_artist_target_select')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Aimer (JP)').last);
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('merge_artist_record_aliases_checkbox')),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('merge_artist_prefer_target_role_checkbox')),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('merge_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(service.mergeCallCount, 1);
        expect(mergedTargetId, artistB.id);
        expect(mergedSourceIds, const ['a1', 'a3']);
        expect(mergedRecordAliases, isFalse);
        expect(mergedPreferTargetRole, isFalse);
      },
    );

    testWidgets(
      'renders without overflow on 320px compact viewport and at 2.0x text scale in light theme',
      (tester) async {
        final service = _FakeMergeMusicService()
          ..onPreview =
              ({
                required targetArtistId,
                required sourceArtistIds,
                required recordSourceNamesAsAliases,
                required preferTargetRoleOnConflict,
              }) async => const MergeArtistPreview(
                migratedTrackCount: 12345,
                mergedImageCount: 99,
                mergedTagCount: 42,
                mergedTextCount: 17,
                aliasesToAdd: <String>['Aimer (JP)', 'エメ'],
                roleConflicts: <MergeRoleConflict>[
                  MergeRoleConflict(
                    trackId: 'trk-overflow-check',
                    targetRole: 'main',
                    sourceArtistId: 'a2',
                    sourceRole: 'featured',
                    resolvedRole: 'main',
                  ),
                ],
              );

        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        // 1. Compact 320px mobile width at default text scale.
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(
          _wrapDialog(
            MergeArtistDialog(
              selectedArtists: const [artistA, artistB, artistC],
              musicService: service,
              onClose: () {},
            ),
            themeMode: ThemeMode.light,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // 2. 2.0x Dynamic Type / text scaling (verifies _ImpactStat wraps cleanly).
        tester.view.physicalSize = const Size(480, 800);
        await tester.pumpWidget(
          _wrapDialog(
            MergeArtistDialog(
              selectedArtists: const [artistA, artistB, artistC],
              musicService: service,
              onClose: () {},
            ),
            themeMode: ThemeMode.light,
            textScaleFactor: 2.0,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('merge_artist_preview_card')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'keeps submit disabled and never calls mergeArtist when fewer than 2 unique artists',
      (tester) async {
        final service = _FakeMergeMusicService();
        await tester.pumpWidget(
          _wrapDialog(
            MergeArtistDialog(
              selectedArtists: const [artistA, artistA],
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('merge_artist_submit_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(service.mergeCallCount, 0);
      },
    );

    testWidgets(
      'renders error banner on high-contrast card surface in both dark and light themes',
      (tester) async {
        for (final mode in const [ThemeMode.dark, ThemeMode.light]) {
          final service = _FakeMergeMusicService()
            ..onPreview =
                ({
                  required targetArtistId,
                  required sourceArtistIds,
                  required recordSourceNamesAsAliases,
                  required preferTargetRoleOnConflict,
                }) async => throw Exception('Preview failed');
          final expectedTokens = mode == ThemeMode.dark
              ? LyraThemeTokens.dark()
              : LyraThemeTokens.light();

          await tester.pumpWidget(
            _wrapDialog(
              MergeArtistDialog(
                selectedArtists: const [artistA, artistB],
                musicService: service,
                onClose: () {},
              ),
              themeMode: mode,
            ),
          );
          await tester.pumpAndSettle();

          final banner = tester.widget<Container>(
            find.byKey(const Key('merge_artist_error_banner')),
          );
          final decoration = banner.decoration! as BoxDecoration;
          expect(decoration.color, expectedTokens.card);
        }
      },
    );

    testWidgets(
      'does not trigger redundant preview RPC during modal route pop transition after mid-merge update',
      (tester) async {
        final mergeCompleter = Completer<MergeArtistResult>();
        final service = _FakeMergeMusicService()
          ..onMerge =
              ({
                required targetArtistId,
                required sourceArtistIds,
                required recordSourceNamesAsAliases,
                required preferTargetRoleOnConflict,
              }) => mergeCompleter.future;
        final selectionNotifier = ValueNotifier<List<Artist>>(const [
          artistA,
          artistB,
        ]);
        addTearDown(selectionNotifier.dispose);

        await tester.pumpWidget(
          _wrapDialog(
            Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showDialog<void>(
                    context: context,
                    builder: (dialogContext) =>
                        ValueListenableBuilder<List<Artist>>(
                          valueListenable: selectionNotifier,
                          builder: (_, artists, _) => MergeArtistDialog(
                            selectedArtists: artists,
                            musicService: service,
                            onClose: () => Navigator.of(dialogContext).pop(),
                          ),
                        ),
                  );
                },
                child: const Text('Open Merge'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open Merge'));
        await tester.pumpAndSettle();
        expect(service.previewCallCount, 1);

        await tester.tap(
          find.byKey(const Key('merge_artist_submit_btn')).first,
        );
        await tester.pump();

        // Mutate selection while merge is in-flight.
        selectionNotifier.value = const [artistA, artistC];
        await tester.pump();

        mergeCompleter.complete(
          const MergeArtistResult(
            targetArtistId: 'a1',
            mergedSourceArtistIds: ['a2'],
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('merge_artist_dialog')), findsNothing);
        expect(service.previewCallCount, 1);
      },
    );

    testWidgets(
      'switching target artist to a failing preview clears stale counts, shows error, and disables submit',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final service = _FakeMergeMusicService()
          ..onPreview =
              ({
                required targetArtistId,
                required sourceArtistIds,
                required recordSourceNamesAsAliases,
                required preferTargetRoleOnConflict,
              }) async {
                if (targetArtistId == artistB.id) {
                  throw Exception('Preview RPC failed for ${artistB.id}');
                }
                return const MergeArtistPreview(
                  migratedTrackCount: 12,
                  mergedImageCount: 3,
                  mergedTagCount: 4,
                  mergedTextCount: 1,
                  aliasesToAdd: <String>['Aimer (JP)'],
                );
              };

        await tester.pumpWidget(
          _wrapDialog(
            MergeArtistDialog(
              selectedArtists: const <Artist>[artistA, artistB],
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('12'), findsOneWidget);

        await tester.tap(
          find.byKey(const Key('merge_artist_target_select')).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(artistB.name).last);
        await tester.pumpAndSettle();

        expect(find.text('12'), findsNothing);
        expect(
          find.textContaining('Preview RPC failed for ${artistB.id}'),
          findsOneWidget,
        );
        expect(
          tester
              .widget<LyraButton>(
                find.byKey(const Key('merge_artist_submit_btn')).first,
              )
              .onPressed,
          isNull,
        );
        expect(service.mergeCallCount, 0);
      },
    );

    testWidgets(
      'shows skipped source-name aliases notice when recordSourceNamesAsAliases is false and no transferred aliases remain',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        bool? lastPreviewRecordAliases;
        final service = _FakeMergeMusicService()
          ..onPreview =
              ({
                required targetArtistId,
                required sourceArtistIds,
                required recordSourceNamesAsAliases,
                required preferTargetRoleOnConflict,
              }) async {
                lastPreviewRecordAliases = recordSourceNamesAsAliases;
                return MergeArtistPreview(
                  migratedTrackCount: 4,
                  aliasesToAdd: recordSourceNamesAsAliases
                      ? const <String>['Aimer (JP)']
                      : const <String>[],
                );
              };

        await tester.pumpWidget(
          _wrapDialog(
            MergeArtistDialog(
              selectedArtists: const <Artist>[artistA, artistB],
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(lastPreviewRecordAliases, isTrue);
        expect(find.text('Aliases to add: Aimer (JP)'), findsOneWidget);

        await tester.tap(
          find.byKey(const Key('merge_artist_record_aliases_checkbox')),
        );
        await tester.pumpAndSettle();

        expect(lastPreviewRecordAliases, isFalse);
        expect(
          find.text('Source artist names will not be recorded as aliases.'),
          findsOneWidget,
        );
      },
    );

    testWidgets('PopScope blocks pop while merge submission is in flight', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final mergeCompleter = Completer<MergeArtistResult>();
      final service = _FakeMergeMusicService()
        ..onMerge =
            ({
              required targetArtistId,
              required sourceArtistIds,
              required recordSourceNamesAsAliases,
              required preferTargetRoleOnConflict,
            }) => mergeCompleter.future;

      await tester.pumpWidget(
        _wrapDialog(
          MergeArtistDialog(
            selectedArtists: const <Artist>[artistA, artistB],
            musicService: service,
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final popScopeBefore = tester.widget<PopScope>(
        find
            .ancestor(
              of: find.byKey(const Key('merge_artist_dialog')),
              matching: find.byType(PopScope),
            )
            .first,
      );
      expect(popScopeBefore.canPop, isTrue);

      await tester.tap(find.byKey(const Key('merge_artist_submit_btn')).first);
      await tester.pump();

      final popScopeDuring = tester.widget<PopScope>(
        find
            .ancestor(
              of: find.byKey(const Key('merge_artist_dialog')),
              matching: find.byType(PopScope),
            )
            .first,
      );
      expect(popScopeDuring.canPop, isFalse);

      mergeCompleter.complete(
        const MergeArtistResult(
          targetArtistId: 'a1',
          mergedSourceArtistIds: <String>['a2'],
          migratedTrackCount: 3,
        ),
      );
      await tester.pumpAndSettle();
    });

    testWidgets(
      'realigns target artist and refreshes preview in didUpdateWidget when active target is removed',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final previewTargets = <String>[];
        final previewSources = <List<String>>[];
        final service = _FakeMergeMusicService()
          ..onPreview =
              ({
                required targetArtistId,
                required sourceArtistIds,
                required recordSourceNamesAsAliases,
                required preferTargetRoleOnConflict,
              }) async {
                previewTargets.add(targetArtistId);
                previewSources.add(List<String>.from(sourceArtistIds));
                return const MergeArtistPreview(migratedTrackCount: 2);
              };

        await tester.pumpWidget(
          _wrapDialog(
            MergeArtistDialog(
              selectedArtists: const <Artist>[artistA, artistB],
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(previewTargets, <String>[artistA.id]);
        expect(previewSources.last, <String>[artistB.id]);

        await tester.pumpWidget(
          _wrapDialog(
            MergeArtistDialog(
              selectedArtists: const <Artist>[artistB, artistC],
              musicService: service,
              onClose: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(previewTargets, <String>[artistA.id, artistB.id]);
        expect(previewSources.last, <String>[artistC.id]);
      },
    );
  });
}

class _MergeHostHarness extends StatefulWidget {
  final List<Artist> initialArtists;
  final MusicService musicService;
  final void Function(void Function(List<Artist>))? onRegisterUpdater;
  final void Function(
    MergeArtistResult result,
    void Function(List<Artist>) updateArtists,
  )?
  onCompleted;
  final VoidCallback onClose;

  const _MergeHostHarness({
    required this.initialArtists,
    required this.musicService,
    this.onRegisterUpdater,
    this.onCompleted,
    required this.onClose,
  });

  @override
  State<_MergeHostHarness> createState() => _MergeHostHarnessState();
}

class _MergeHostHarnessState extends State<_MergeHostHarness> {
  late List<Artist> _artists;

  @override
  void initState() {
    super.initState();
    _artists = widget.initialArtists;
    widget.onRegisterUpdater?.call(_setArtists);
  }

  void _setArtists(List<Artist> next) {
    setState(() => _artists = next);
  }

  @override
  Widget build(BuildContext context) {
    return MergeArtistDialog(
      selectedArtists: _artists,
      musicService: widget.musicService,
      onCompleted: (result) => widget.onCompleted?.call(result, _setArtists),
      onClose: widget.onClose,
    );
  }
}
