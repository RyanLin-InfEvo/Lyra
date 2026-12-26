// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/core/bridge/lyra_bridge.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/widgets/lyra_button.dart';
import 'package:ui/design_system/widgets/lyra_spinner.dart';
import 'package:ui/features/import/import_queue_controller.dart';
import 'package:ui/features/import/import_staged_item.dart';
import 'package:ui/features/import/import_workspace.dart';
import 'package:ui/features/import/metadata_parser_view.dart';
import 'package:ui/features/metadata_engine/adaptive_triage_router.dart';
import 'package:ui/features/metadata_engine/deterministic_metadata_gate.dart';
import 'package:ui/features/metadata_engine/llm_metadata_parser_service.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/models/track_probe.dart';
import 'package:ui/platform/file_picker.dart';
import 'package:ui/design_system/widgets/lyra_input.dart';
import 'package:ui/features/metadata_engine/ai_assistant_settings.dart';
import 'package:ui/features/metadata_engine/secret_store.dart';
import 'package:ui/features/shell/sidebar.dart';

class _TestAppHost extends StatefulWidget {
  final Widget child;
  final double? width;
  final double? height;
  final double textScale;
  final ThemeMode themeMode;

  const _TestAppHost({
    required this.child,
    this.width,
    this.height,
    required this.textScale,
    required this.themeMode,
  });

  @override
  State<_TestAppHost> createState() => _TestAppHostState();
}

class _TestAppHostState extends State<_TestAppHost> {
  late final ValueNotifier<ThemeMode> _themeModeNotifier;

  @override
  void initState() {
    super.initState();
    _themeModeNotifier = ValueNotifier<ThemeMode>(widget.themeMode);
  }

  @override
  void didUpdateWidget(covariant _TestAppHost oldWidget) {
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
    final tokens = widget.themeMode == ThemeMode.light
        ? LyraThemeTokens.light()
        : LyraThemeTokens.dark();
    final shadTheme = ShadThemeData(
      brightness: widget.themeMode == ThemeMode.light
          ? Brightness.light
          : Brightness.dark,
      colorScheme: widget.themeMode == ThemeMode.light
          ? const ShadZincColorScheme.light()
          : const ShadZincColorScheme.dark(),
    );

    final Widget body = widget.width != null && widget.height != null
        ? SizedBox(
            width: widget.width,
            height: widget.height,
            child: widget.child,
          )
        : widget.child;

    final Widget themed = ShadTheme(
      data: shadTheme,
      child: LyraDesignSystemScope(
        factory: const ShadcnFactory(),
        tokens: tokens,
        themeModeNotifier: _themeModeNotifier,
        child: Scaffold(body: body),
      ),
    );

    return ShadApp(
      debugShowCheckedModeBanner: false,
      home: widget.width != null && widget.height != null
          ? MediaQuery(
              data: MediaQueryData(
                size: Size(widget.width!, widget.height!),
                textScaler: TextScaler.linear(widget.textScale),
              ),
              child: themed,
            )
          : themed,
    );
  }
}

Widget _wrap({
  required Widget child,
  double? width = 960.0,
  double? height = 720.0,
  double textScale = 1.0,
  ThemeMode themeMode = ThemeMode.dark,
}) {
  return _TestAppHost(
    width: width,
    height: height,
    textScale: textScale,
    themeMode: themeMode,
    child: child,
  );
}

Finder _findLyraBtn(String key) =>
    find.byWidgetPredicate((w) => w is LyraButton && w.key == Key(key));

void _expectSinglePrimaryScrollAttachment(WidgetTester tester) {
  final controllers = tester.widgetList<PrimaryScrollController>(
    find.byType(PrimaryScrollController),
  );
  for (final psc in controllers) {
    expect(psc.controller?.positions.length ?? 0, lessThanOrEqualTo(1));
  }
}

Track _fakeTrack(String sourcePath, {String? title}) => Track(
  id: 'track-${sourcePath.hashCode}',
  pcmHash: 'pcm-${sourcePath.hashCode}',
  title: title ?? 'Imported Track',
);

TrackProbeMetadata _fakeProbe(
  String sourcePath, {
  String? title,
  String? artist,
  List<String> rawArtists = const <String>[],
  String? album,
  int? parsedTrackPosition,
  String format = 'flac',
  int sampleRate = 44100,
  int bitDepth = 16,
}) {
  final fileName = sourcePath.split(RegExp(r'[/\\]')).last;
  return TrackProbeMetadata(
    sourcePath: sourcePath,
    fileName: fileName,
    fallbackTitle: fileName,
    format: format,
    sampleRate: sampleRate,
    bitDepth: bitDepth,
    title: title,
    rawTitle: title,
    artist: artist,
    rawArtist: artist,
    rawArtists: rawArtists,
    album: album,
    rawAlbum: album,
    parsedTrackPosition: parsedTrackPosition,
  );
}

MetadataProposalDraft _buildDraft({
  required String sourcePath,
  String? rawTitle,
  String? title,
  String? rawAlbum,
  String? album,
  String? work,
  int? rawTrackNumber,
  int? trackNumber,
  List<String> rawArtists = const <String>[],
  List<ProposedArtistCredit> artists = const <ProposedArtistCredit>[],
  List<AliasApprovalItem> aliasApprovals = const <AliasApprovalItem>[],
  bool approved = true,
  bool isManuallyEdited = false,
  bool isFromAi = false,
}) {
  final probeItem = MetadataProbeItem(
    itemId: sourcePath,
    sourcePath: sourcePath,
    relativePath: sourcePath,
    rawTitle: rawTitle,
    rawAlbum: rawAlbum,
    rawArtist: rawArtists.isNotEmpty ? rawArtists.first : null,
    rawArtists: rawArtists,
    trackNumber: rawTrackNumber,
  );
  final gateResult = const DeterministicMetadataGate().evaluate(
    probeItem,
    context: KnownLibraryContext.empty,
  );
  return MetadataProposalDraft(
    probeItem: probeItem,
    gateResult: gateResult,
    title: title,
    album: album,
    work: work,
    trackNumber: trackNumber,
    artists: artists,
    aliasApprovals: aliasApprovals,
    approved: approved,
    isManuallyEdited: isManuallyEdited,
    isFromAi: isFromAi,
  );
}

void main() {
  group('ImportWorkspace — State, Lifecycle & Async Concurrency', () {
    testWidgets(
      'R1-LC1: external queueController.setParsing syncs action button disabled state',
      (tester) async {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: controller,
              onImportTrackWithOptions:
                  ({required sourcePath, required flags}) async =>
                      _fakeTrack(sourcePath),
            ),
          ),
        );
        await tester.pump();

        LyraButton addFilesBtn() => tester.widget<LyraButton>(
          _findLyraBtn('import_workspace_add_files_btn'),
        );

        expect(addFilesBtn().onPressed, isNotNull);

        controller.setParsing(true);
        await tester.pump();
        expect(addFilesBtn().onPressed, isNull);

        controller.setParsing(false);
        await tester.pump();
        expect(addFilesBtn().onPressed, isNotNull);
      },
    );

    testWidgets(
      'R1-LC2: swapping queueController during slow probe does not stall new controller or leak stale result',
      (tester) async {
        final ctrlA = ImportQueueController();
        final ctrlB = ImportQueueController();
        addTearDown(ctrlA.dispose);
        addTearDown(ctrlB.dispose);

        final probeACompleter = Completer<TrackProbeMetadata>();
        final probeBCalls = <String>[];

        ctrlA.enqueuePaths(const ['/music/a.flac'], startProbing: true);
        ctrlB.enqueuePaths(const ['/music/b.flac'], startProbing: true);

        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: ctrlA,
              onProbeTrack:
                  ({required sourcePath, bool includeCoverThumbnail = false}) =>
                      probeACompleter.future,
            ),
          ),
        );
        await tester.pump();

        expect(ctrlA.isProbeInFlight('/music/a.flac'), isTrue);

        // Swap to ctrlB while ctrlA's probe is still pending.
        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: ctrlB,
              onProbeTrack:
                  ({
                    required sourcePath,
                    bool includeCoverThumbnail = false,
                  }) async {
                    probeBCalls.add(sourcePath);
                    return _fakeProbe(sourcePath, title: 'Track B');
                  },
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(probeBCalls, equals(['/music/b.flac']));
        expect(ctrlB.items.single.probe?.title, equals('Track B'));
        expect(ctrlB.items.single.isProbing, isFalse);

        // Now resolve ctrlA's stale probe; it must not write into ctrlA since
        // the callback/controller was superseded.
        probeACompleter.complete(_fakeProbe('/music/a.flac', title: 'Stale A'));
        await tester.pump();
        expect(ctrlA.items.single.probe, isNull);
        expect(ctrlA.isProbeInFlight('/music/a.flac'), isFalse);
      },
    );

    testWidgets(
      'R1-LC3: swapping queueController mid-import isolates UI banners and MetadataParserView drafts',
      (tester) async {
        final ctrlA = ImportQueueController();
        final ctrlB = ImportQueueController();
        addTearDown(ctrlA.dispose);
        addTearDown(ctrlB.dispose);

        const sharedPath = '/music/shared.flac';
        ctrlA.enqueueProbedItems([_fakeProbe(sharedPath, title: 'Raw Shared')]);
        ctrlA.updateDrafts([
          _buildDraft(
            sourcePath: sharedPath,
            rawTitle: 'Raw Shared',
            title: 'Edited In A',
            isManuallyEdited: true,
          ),
        ]);

        ctrlB.enqueueProbedItems([_fakeProbe(sharedPath, title: 'Raw Shared')]);
        ctrlB.updateDrafts([
          _buildDraft(
            sourcePath: sharedPath,
            rawTitle: 'Raw Shared',
            title: 'Edited In B',
            isManuallyEdited: true,
          ),
        ]);

        final importCompleter = Completer<Track>();
        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: ctrlA,
              onImportTrackWithOptions:
                  ({required sourcePath, required flags}) =>
                      importCompleter.future,
            ),
          ),
        );
        await tester.pump();

        // Start import on ctrlA.
        await tester.tap(_findLyraBtn('import_workspace_import_approved_btn'));
        await tester.pump();
        expect(ctrlA.isImporting, isTrue);

        // Swap to ctrlB mid-import.
        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: ctrlB,
              onImportTrackWithOptions:
                  ({required sourcePath, required flags}) async =>
                      _fakeTrack(sourcePath),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        // ctrlB's draft must not be overwritten by ctrlA's MetadataParserView state.
        expect(ctrlB.draftsByPath[sharedPath]?.title, equals('Edited In B'));

        // Complete ctrlA's import; ctrlB's workspace must NOT show ctrlA's info banner.
        importCompleter.complete(_fakeTrack(sharedPath));
        await tester.pump();
        await tester.pump();

        expect(
          find.byKey(const Key('import_workspace_info_message')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'R1-LC4: async file picker ignores result after controller swap and manual path is not wiped when blocked',
      (tester) async {
        final ctrlA = ImportQueueController();
        final ctrlB = ImportQueueController();
        addTearDown(ctrlA.dispose);
        addTearDown(ctrlB.dispose);

        final pickerCompleter =
            Completer<({bool pickerAvailable, List<String> paths})>();
        final inspectCompleter = Completer<LocalPathKind>();

        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: ctrlA,
              onPickFilesWithStatus: () => pickerCompleter.future,
              onInspectPathKind: (_) => inspectCompleter.future,
            ),
          ),
        );
        await tester.pump();

        // Start file picking on ctrlA, then swap to ctrlB before picker returns.
        await tester.tap(_findLyraBtn('import_workspace_add_files_btn'));
        await tester.pump();

        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: ctrlB,
              onInspectPathKind: (_) => inspectCompleter.future,
            ),
          ),
        );
        await tester.pump();

        // While ctrlA's picker is still pending, ctrlB's buttons must remain enabled.
        expect(
          tester
              .widget<LyraButton>(
                _findLyraBtn('import_workspace_add_files_btn'),
              )
              .onPressed,
          isNotNull,
        );
        expect(
          tester
              .widget<LyraButton>(
                _findLyraBtn('import_workspace_add_folder_btn'),
              )
              .onPressed,
          isNotNull,
        );
        expect(
          tester
              .widget<LyraButton>(
                _findLyraBtn('import_workspace_manual_path_add_btn'),
              )
              .onPressed,
          isNotNull,
        );

        pickerCompleter.complete((
          pickerAvailable: true,
          paths: ['/music/picked_for_a.flac'],
        ));
        await tester.pump();
        expect(ctrlB.items, isEmpty);

        // Enter a manual folder path on ctrlB, trigger Queue Path, and set parsing=true
        // while inspector is still pending: input must NOT be silently wiped.
        await tester.enterText(
          find.byKey(const Key('import_workspace_manual_path_input')),
          '/music/album_dir',
        );
        await tester.pump();

        await tester.tap(_findLyraBtn('import_workspace_manual_path_add_btn'));
        await tester.pump();

        ctrlB.setParsing(true);
        await tester.pump();

        inspectCompleter.complete(LocalPathKind.directory);
        await tester.pump();

        expect(find.text('/music/album_dir'), findsOneWidget);
        expect(
          find.byKey(const Key('import_workspace_info_message')),
          findsOneWidget,
        );
      },
    );
  });

  group('ImportWorkspace — Cross-Layer Contract & Four-Layer Overrides', () {
    testWidgets(
      'R1-CL1: knownNormalizedArtistNames preserves library-target aliases in stats and ImportEmbeddedFlags',
      (tester) async {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        const path = '/music/01.flac';
        controller.enqueueProbedItems([
          _fakeProbe(
            path,
            title: 'Track 1',
            artist: 'Artist A',
            rawArtists: const ['Artist A'],
          ),
        ]);
        controller.updateDrafts([
          _buildDraft(
            sourcePath: path,
            rawTitle: 'Track 1',
            title: 'Track 1',
            rawArtists: const ['Artist A'],
            artists: const [ProposedArtistCredit(name: 'Artist A')],
            aliasApprovals: [
              AliasApprovalItem(
                aliasName: 'Legacy Alias',
                canonicalArtistName: 'Existing Library Artist',
                approved: true,
              ),
            ],
          ),
        ]);

        final recordedFlags = <ImportEmbeddedFlags>[];
        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: controller,
              libraryContext: KnownLibraryContext(
                artistNames: const <String>[
                  'Existing Library Artist',
                  'Artist A',
                ],
              ),
              onImportTrackWithOptions:
                  ({required sourcePath, required flags}) async {
                    recordedFlags.add(flags);
                    return _fakeTrack(sourcePath);
                  },
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(
          find.text('1 new alias'),
          findsOneWidget,
          reason:
              'Approved alias targeting Existing Library Artist must be counted in bottom bar',
        );

        await tester.tap(_findLyraBtn('import_workspace_import_approved_btn'));
        await tester.pump();
        await tester.pump();

        expect(recordedFlags, hasLength(1));
        expect(recordedFlags.single.aliasesToRecord, isNotNull);
        expect(recordedFlags.single.aliasesToRecord!.length, equals(1));
        expect(
          recordedFlags.single.aliasesToRecord!.single.canonicalArtistName,
          equals('Existing Library Artist'),
        );
      },
    );

    testWidgets(
      'R1-CL2: NUL bytes are stripped from overrides and NUL/BOM-only artist credits do not inflate newArtists',
      (tester) async {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        const path = '/music/nul.flac';
        controller.enqueueProbedItems([
          _fakeProbe(
            path,
            title: 'Raw Title',
            album: 'Raw Album',
            artist: 'Known Artist',
            rawArtists: const ['Known Artist'],
          ),
        ]);
        controller.updateDrafts([
          _buildDraft(
            sourcePath: path,
            rawTitle: 'Raw Title',
            title: 'Clean\x00 Title',
            rawAlbum: 'Raw Album',
            album: '\x00',
            work: '\x00\uFEFF',
            rawArtists: const ['Known Artist'],
            artists: const [
              ProposedArtistCredit(name: 'Known Artist'),
              ProposedArtistCredit(name: '\x00\uFEFF'),
            ],
            isManuallyEdited: true,
          ),
        ]);

        final recordedFlags = <ImportEmbeddedFlags>[];
        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: controller,
              libraryContext: KnownLibraryContext(
                artistNames: const <String>['Known Artist'],
              ),
              onImportTrackWithOptions:
                  ({required sourcePath, required flags}) async {
                    recordedFlags.add(flags);
                    return _fakeTrack(sourcePath);
                  },
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(
          find.text('0 new artists'),
          findsOneWidget,
          reason: 'NUL/BOM-only credit must not be counted as a new artist',
        );

        await tester.tap(_findLyraBtn('import_workspace_import_approved_btn'));
        await tester.pump();
        await tester.pump();

        expect(recordedFlags, hasLength(1));
        final flags = recordedFlags.single;
        expect(flags.titleOverride, equals('Clean Title'));
        expect(flags.titleOverride!.contains('\x00'), isFalse);
        expect(flags.importEmbeddedAlbum, isFalse);
        expect(flags.albumOverride, isNull);
        expect(flags.workOverride, isNull);
      },
    );

    testWidgets(
      'R1-CL3: clearing all artists sends importEmbeddedArtist=false with null artistsOverride, and trackNumber respects importEmbeddedTrackNumber=false',
      (tester) async {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        const path = '/music/clear_artist.flac';
        controller.enqueueProbedItems([
          _fakeProbe(
            path,
            title: 'Original',
            artist: 'Artist A',
            rawArtists: const ['Artist A', '   '],
            parsedTrackPosition: 3,
          ),
        ]);
        controller.items.single.flags = const ImportEmbeddedFlags(
          importEmbeddedTrackNumber: false,
        );
        controller.updateDrafts([
          _buildDraft(
            sourcePath: path,
            rawTitle: 'Original',
            title: 'Renamed',
            rawTrackNumber: 3,
            trackNumber: 3,
            rawArtists: const ['Artist A', '   '],
            artists: const <ProposedArtistCredit>[],
            isManuallyEdited: true,
          ),
        ]);

        final recordedFlags = <ImportEmbeddedFlags>[];
        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: controller,
              onImportTrackWithOptions:
                  ({required sourcePath, required flags}) async {
                    recordedFlags.add(flags);
                    return _fakeTrack(sourcePath);
                  },
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        await tester.tap(_findLyraBtn('import_workspace_import_approved_btn'));
        await tester.pump();
        await tester.pump();

        expect(recordedFlags, hasLength(1));
        final flags = recordedFlags.single;
        expect(flags.importEmbeddedArtist, isFalse);
        expect(flags.artistsOverride, isNull);
        expect(
          flags.trackNumberOverride,
          isNull,
          reason:
              'Unchanged trackNumber must not override when importEmbeddedTrackNumber is false',
        );
      },
    );

    testWidgets(
      'R1-CL4: formatBridgeError formats LyraBridgeException cleanly in picker error path',
      (tester) async {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: controller,
              onPickFilesWithStatus: () async {
                throw const LyraBridgeException(
                  'Desktop portal unavailable',
                  code: 500,
                );
              },
            ),
          ),
        );
        await tester.pump();

        await tester.tap(_findLyraBtn('import_workspace_add_files_btn'));
        await tester.pump();

        expect(find.text('Desktop portal unavailable'), findsOneWidget);
        expect(find.textContaining('LyraBridgeException'), findsNothing);
      },
    );
  });

  group('ImportWorkspace — Layout Safety, Accessibility & HIG', () {
    testWidgets(
      'R1-UI1: zero RenderFlex overflow at 280x480 with TextScaler.linear(2.0) under heavy banners & importing state',
      (tester) async {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        controller.enqueuePaths(const [
          '/music/Very_Long_Classical_Symphony_Box_Set_2026/01.flac',
          '/music/err1.flac',
          '/music/err2.flac',
          '/music/err3.flac',
          '/music/err4.flac',
          '/music/failed_import.flac',
        ], commonRoot: '/music');
        controller.setProbeResult(
          '/music/Very_Long_Classical_Symphony_Box_Set_2026/01.flac',
          _fakeProbe(
            '/music/Very_Long_Classical_Symphony_Box_Set_2026/01.flac',
            title: 'Track 1',
          ),
        );
        for (var i = 1; i <= 4; i++) {
          controller.setProbeError(
            '/music/err$i.flac',
            'Corrupted container header in err$i.flac',
          );
        }
        controller.setProbeResult(
          '/music/failed_import.flac',
          _fakeProbe('/music/failed_import.flac', title: 'Failed Track'),
        );
        controller.setItemStatus(
          '/music/failed_import.flac',
          ImportItemStatus.failed,
          importError: 'Disk full during CAS write',
        );
        controller.beginImportRun(total: 100);

        final errors = <FlutterErrorDetails>[];
        final prevOnError = FlutterError.onError;
        FlutterError.onError = (details) => errors.add(details);
        addTearDown(() => FlutterError.onError = prevOnError);

        await tester.pumpWidget(
          _wrap(
            width: 280.0,
            height: 480.0,
            textScale: 2.0,
            child: ImportWorkspace(
              queueController: controller,
              onProbeTrack:
                  ({
                    required sourcePath,
                    bool includeCoverThumbnail = false,
                  }) async => _fakeProbe(sourcePath),
              onImportTrackWithOptions:
                  ({required sourcePath, required flags}) async =>
                      _fakeTrack(sourcePath),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
        FlutterError.onError = prevOnError;

        expect(
          errors,
          isEmpty,
          reason:
              'Narrow + short viewport at 2.0x text scale must have zero RenderFlex overflow',
        );
        expect(find.text('4 files failed metadata probe'), findsOneWidget);
        expect(find.text('+1 more probe failure'), findsOneWidget);
      },
    );

    testWidgets(
      'R1-UI2: liveRegion semantics on error/info banners, spinner omits redundant Loading label, and cancelled spelling is consistent',
      (tester) async {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        const path1 = '/music/t1.flac';
        const path2 = '/music/t2.flac';
        controller.enqueueProbedItems([
          _fakeProbe(path1, title: 'T1'),
          _fakeProbe(path2, title: 'T2'),
        ]);

        final firstCompleter = Completer<Track>();
        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: controller,
              onImportTrackWithOptions:
                  ({required sourcePath, required flags}) {
                    if (sourcePath == path1) return firstCompleter.future;
                    return Future.value(_fakeTrack(sourcePath));
                  },
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        // Start import, verify spinner has null semanticsLabel during active import.
        await tester.tap(_findLyraBtn('import_workspace_import_approved_btn'));
        await tester.pump();

        final spinners = tester
            .widgetList<LyraSpinner>(find.byType(LyraSpinner))
            .toList();
        expect(spinners, isNotEmpty);
        for (final spinner in spinners) {
          expect(spinner.semanticsLabel, isNull);
        }

        // Request cancel so second track is cancelled.
        await tester.tap(_findLyraBtn('import_workspace_cancel_import_btn'));
        await tester.pump();

        firstCompleter.complete(_fakeTrack(path1));
        await tester.pump();
        await tester.pump();

        // Spelling must use 'cancelled' consistently with 'Cancelled' status label.
        final infoFinder = find.byKey(
          const Key('import_workspace_info_message'),
        );
        expect(infoFinder, findsOneWidget);
        expect(tester.widget<Text>(infoFinder).data, contains('1 cancelled'));

        // Info message must be inside a liveRegion Semantics widget.
        final liveRegionFinder = find.ancestor(
          of: infoFinder,
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.liveRegion == true,
          ),
        );
        expect(liveRegionFinder, findsOneWidget);

        // Manual path input must have an explicit accessibility label.
        final inputSemantics = find.ancestor(
          of: find.byKey(const Key('import_workspace_manual_path_input')).first,
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && (w.properties.label?.isNotEmpty ?? false),
          ),
        );
        expect(inputSemantics, findsOneWidget);
      },
    );

    testWidgets(
      'R1-CL5: Windows case-insensitive commonRoot normalizes relativePath and groups folders cleanly',
      (tester) async {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        const winPath = r'C:\Music\Classical\..\Jazz\\01.flac';
        controller.enqueueProbedItems([
          _fakeProbe(winPath, title: 'Blue in Green'),
        ], commonRoot: r'  c:\music  ');

        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: controller,
              onImportTrackWithOptions:
                  ({required sourcePath, required flags}) async =>
                      _fakeTrack(sourcePath),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(find.text('Jazz (1)'), findsOneWidget);
      },
    );

    testWidgets(
      'R1-LC5: onBatchComplete failure formats bridge error and Clear Completed clears banners',
      (tester) async {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        const path = '/music/done.flac';
        controller.enqueueProbedItems([_fakeProbe(path, title: 'Done')]);

        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: controller,
              onImportTrackWithOptions:
                  ({required sourcePath, required flags}) async =>
                      _fakeTrack(sourcePath),
              onBatchComplete: (_) async {
                throw const LyraBridgeException('Catalog DB locked', code: 503);
              },
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        await tester.tap(_findLyraBtn('import_workspace_import_approved_btn'));
        await tester.pump();
        await tester.pump();

        expect(
          find.text(
            'Imported 1 track, but catalog reload failed: Catalog DB locked',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('LyraBridgeException'), findsNothing);

        await tester.tap(_findLyraBtn('import_workspace_clear_completed_btn'));
        await tester.pump();

        expect(
          find.text(
            'Imported 1 track, but catalog reload failed: Catalog DB locked',
          ),
          findsNothing,
        );
        expect(
          find.byKey(const Key('import_workspace_info_message')),
          findsNothing,
        );
      },
    );
  });

  group('ImportWorkspace — Stage 2 Audit Regressions', () {
    testWidgets(
      'S2-LC1: external removeItem mid-import skips removed track without calling onImportTrack',
      (tester) async {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        const path1 = '/music/first.flac';
        const path2 = '/music/second.flac';
        controller.enqueueProbedItems([
          _fakeProbe(path1, title: 'First'),
          _fakeProbe(path2, title: 'Second'),
        ]);

        final firstCompleter = Completer<Track>();
        final importedPaths = <String>[];
        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: controller,
              onImportTrackWithOptions:
                  ({required sourcePath, required flags}) {
                    importedPaths.add(sourcePath);
                    if (sourcePath == path1) return firstCompleter.future;
                    return Future.value(_fakeTrack(sourcePath));
                  },
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        await tester.tap(_findLyraBtn('import_workspace_import_approved_btn'));
        await tester.pump();

        // Remove second track externally while first is still importing.
        controller.removeItem(path2);
        await tester.pump();

        firstCompleter.complete(_fakeTrack(path1));
        await tester.pump();
        await tester.pump();

        expect(importedPaths, equals([path1]));
      },
    );

    testWidgets(
      'S2-LC2: detaching and reattaching onProbeTrack on same controller cancels stale write-back and re-probes',
      (tester) async {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        controller.enqueuePaths(const [
          '/music/reprobe.flac',
        ], startProbing: true);
        final staleCompleter = Completer<TrackProbeMetadata>();
        final freshCalls = <String>[];

        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: controller,
              onProbeTrack:
                  ({required sourcePath, bool includeCoverThumbnail = false}) =>
                      staleCompleter.future,
            ),
          ),
        );
        await tester.pump();

        // Detach onProbeTrack (non-null -> null), then reattach a fresh probe callback.
        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: controller,
              onProbeTrack: null,
            ),
          ),
        );
        await tester.pump();

        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: controller,
              onProbeTrack:
                  ({
                    required sourcePath,
                    bool includeCoverThumbnail = false,
                  }) async {
                    freshCalls.add(sourcePath);
                    return _fakeProbe(sourcePath, title: 'Fresh Probe');
                  },
            ),
          ),
        );
        await tester.pump();

        // Settle the stale probe; it must NOT write 'Stale Probe' and must release
        // in-flight tracking so the fresh callback runs.
        staleCompleter.complete(
          _fakeProbe('/music/reprobe.flac', title: 'Stale Probe'),
        );
        await tester.pump();
        await tester.pump();

        expect(freshCalls, equals(['/music/reprobe.flac']));
        expect(controller.items.single.probe?.title, equals('Fresh Probe'));
      },
    );

    testWidgets(
      'S2-CL1: unique alias is not over-counted as new artist and draft==null falls back to probe artists',
      (tester) async {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        const path = '/music/alias_only.flac';
        controller.enqueueProbedItems([
          _fakeProbe(
            path,
            title: 'Alias Track',
            artist: 'Chopin Alias',
            rawArtists: const ['Chopin Alias'],
          ),
        ]);

        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: controller,
              libraryContext: KnownLibraryContext(
                artistNames: const <String>['Frédéric Chopin'],
                aliasesByAlias: const <String, List<String>>{
                  'chopin alias': <String>['Frédéric Chopin'],
                },
              ),
            ),
          ),
        );
        // Check initial frame before MetadataParserView emits onDraftsChanged
        // (draft == null fallback path) AND after pump.
        expect(find.text('0 new artists'), findsOneWidget);
        await tester.pump();
        expect(find.text('0 new artists'), findsOneWidget);
      },
    );

    testWidgets(
      'S2-CL2: ASCII control characters are sanitized in overrides and disc/total trackNumber parses leading digits',
      (tester) async {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        const path = '/music/ctrl.flac';
        final probe = TrackProbeMetadata(
          sourcePath: path,
          fileName: 'ctrl.flac',
          fallbackTitle: 'ctrl',
          title: 'Raw',
          rawTitle: 'Raw',
          trackNumber: '03/12',
          parsedTrackPosition: null,
        );
        controller.enqueueProbedItems([probe]);
        controller.updateDrafts([
          _buildDraft(
            sourcePath: path,
            rawTitle: 'Raw',
            title: 'Line1\nLine2\t\x07',
            rawAlbum: 'Album',
            album: 'Alb\rum',
            work: 'Op.\x07 10\nNo. 1',
            rawTrackNumber: 3,
            trackNumber: 3,
            isManuallyEdited: true,
          ),
        ]);

        final recordedFlags = <ImportEmbeddedFlags>[];
        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: controller,
              onImportTrackWithOptions:
                  ({required sourcePath, required flags}) async {
                    recordedFlags.add(flags);
                    return _fakeTrack(sourcePath);
                  },
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        await tester.tap(_findLyraBtn('import_workspace_import_approved_btn'));
        await tester.pump();
        await tester.pump();

        expect(recordedFlags, hasLength(1));
        final flags = recordedFlags.single;
        expect(flags.titleOverride, equals('Line1 Line2'));
        expect(flags.albumOverride, equals('Alb um'));
        expect(flags.workOverride, equals('Op. 10 No. 1'));
        expect(flags.trackNumberOverride, equals(3));
      },
    );

    testWidgets(
      'S2-UI1: Light theme, unbounded height, bounded desktop height, and per-file Retry/Remove semantics',
      (tester) async {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        controller.enqueuePaths(const ['/music/bad_track.flac']);
        controller.setProbeError('/music/bad_track.flac', 'Unsupported codec');

        final errors = <FlutterErrorDetails>[];
        final prevOnError = FlutterError.onError;
        addTearDown(() => FlutterError.onError = prevOnError);

        // 1. Light theme inside unbounded-height SingleChildScrollView.
        FlutterError.onError = (details) => errors.add(details);
        try {
          await tester.pumpWidget(
            _wrap(
              width: 320.0,
              height: 700.0,
              themeMode: ThemeMode.light,
              child: SingleChildScrollView(
                child: ImportWorkspace(
                  queueController: controller,
                  onProbeTrack:
                      ({
                        required sourcePath,
                        bool includeCoverThumbnail = false,
                      }) async => _fakeProbe(sourcePath),
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump();
        } finally {
          FlutterError.onError = prevOnError;
        }

        _expectSinglePrimaryScrollAttachment(tester);

        // Per-file accessibility labels on Retry and Remove buttons.
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is Text &&
                w.semanticsLabel == 'Retry metadata probe for bad_track.flac',
          ),
          findsOneWidget,
        );
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is Text &&
                w.semanticsLabel == 'Remove bad_track.flac from import queue',
          ),
          findsOneWidget,
        );

        // 2. Bounded desktop height (1280x720) at 1.0x text scale.
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1280.0, 720.0);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        FlutterError.onError = (details) => errors.add(details);
        try {
          await tester.pumpWidget(
            _wrap(
              width: 1280.0,
              height: 720.0,
              themeMode: ThemeMode.light,
              child: ImportWorkspace(
                queueController: controller,
                onProbeTrack:
                    ({
                      required sourcePath,
                      bool includeCoverThumbnail = false,
                    }) async => _fakeProbe(sourcePath),
              ),
            ),
          );
          await tester.pump();
          await tester.pump();
        } finally {
          FlutterError.onError = prevOnError;
        }

        _expectSinglePrimaryScrollAttachment(tester);
        expect(errors, isEmpty);
      },
    );

    testWidgets(
      'S3-CL1: ASCII control characters are sanitized in artistsOverride and aliasesToRecord',
      (tester) async {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        const path = '/music/ctrl_artists.flac';
        controller.enqueueProbedItems([
          _fakeProbe(
            path,
            title: 'Nocturne',
            artist: 'Raw\x07Alias',
            rawArtists: const ['Raw\x07Alias'],
          ),
        ]);
        controller.updateDrafts([
          _buildDraft(
            sourcePath: path,
            rawTitle: 'Nocturne',
            title: 'Nocturne',
            rawArtists: const ['Raw\x07Alias'],
            artists: const [
              ProposedArtistCredit(name: '\x07\x1F'),
              ProposedArtistCredit(name: 'Chopin\n\t\x07'),
              ProposedArtistCredit(name: 'Chopin'),
            ],
            aliasApprovals: [
              AliasApprovalItem(
                aliasName: 'Raw\r\n\x07Alias',
                canonicalArtistName: 'Chopin\t\x07',
                approved: true,
              ),
              AliasApprovalItem(
                aliasName: '\x07',
                canonicalArtistName: 'Chopin',
                approved: true,
              ),
            ],
            isManuallyEdited: true,
          ),
        ]);

        final recordedFlags = <ImportEmbeddedFlags>[];
        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: controller,
              onImportTrackWithOptions:
                  ({required sourcePath, required flags}) async {
                    recordedFlags.add(flags);
                    return _fakeTrack(sourcePath);
                  },
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        // Control-only alias is dropped; only 1 sanitized alias remains.
        expect(find.text('1 new alias'), findsOneWidget);

        await tester.tap(_findLyraBtn('import_workspace_import_approved_btn'));
        await tester.pump();
        await tester.pump();

        expect(recordedFlags, hasLength(1));
        final flags = recordedFlags.single;
        expect(flags.artistsOverride, isNotNull);
        expect(flags.artistsOverride, hasLength(1));
        expect(flags.artistsOverride!.single.name, equals('Chopin'));
        expect(flags.artistsOverride!.single.position, equals(0));
        expect(flags.aliasesToRecord, isNotNull);
        expect(flags.aliasesToRecord, hasLength(1));
        expect(flags.aliasesToRecord!.single.aliasName, equals('Raw Alias'));
        expect(
          flags.aliasesToRecord!.single.canonicalArtistName,
          equals('Chopin'),
        );
      },
    );

    testWidgets(
      'S3-CL2: control-only or control-polluted known artist names do not inflate newArtists',
      (tester) async {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        const path = '/music/ctrl_known.flac';
        controller.enqueueProbedItems([
          _fakeProbe(
            path,
            title: 'Prelude',
            artist: 'Known\x07Artist',
            rawArtists: const ['Known\x07Artist', '\x07'],
          ),
        ]);
        controller.updateDrafts([
          _buildDraft(
            sourcePath: path,
            rawTitle: 'Prelude',
            title: 'Prelude',
            rawArtists: const ['Known\x07Artist', '\x07'],
            artists: const [
              ProposedArtistCredit(name: 'Known\x07Artist'),
              ProposedArtistCredit(name: 'OtherKnown'),
              ProposedArtistCredit(name: '\x07\x1B'),
            ],
          ),
        ]);

        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: controller,
              libraryContext: KnownLibraryContext(
                artistNames: const <String>['KnownArtist', 'Other\x07Known'],
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(find.text('0 new artists'), findsOneWidget);
      },
    );

    testWidgets(
      'S4-CL1: dirty canonical name in aliasApprovals still matches clean draft artist before override check',
      (tester) async {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        const path = '/music/dirty_alias_canonical.flac';
        controller.enqueueProbedItems([
          _fakeProbe(
            path,
            title: 'Ballade',
            artist: 'Chopin',
            rawArtists: const ['Chopin'],
          ),
        ]);
        controller.updateDrafts([
          _buildDraft(
            sourcePath: path,
            rawTitle: 'Ballade',
            title: 'Ballade',
            rawArtists: const ['Chopin'],
            artists: const [ProposedArtistCredit(name: 'Chopin')],
            aliasApprovals: [
              AliasApprovalItem(
                aliasName: 'F. Chopin',
                canonicalArtistName: 'Chopin\t\x07',
                approved: true,
              ),
            ],
            isManuallyEdited: false,
            isFromAi: false,
          ),
        ]);

        final recordedFlags = <ImportEmbeddedFlags>[];
        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: controller,
              onImportTrackWithOptions:
                  ({required sourcePath, required flags}) async {
                    recordedFlags.add(flags);
                    return _fakeTrack(sourcePath);
                  },
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(find.text('1 new alias'), findsOneWidget);

        await tester.tap(_findLyraBtn('import_workspace_import_approved_btn'));
        await tester.pump();
        await tester.pump();

        expect(recordedFlags, hasLength(1));
        final flags = recordedFlags.single;
        expect(flags.aliasesToRecord, isNotNull);
        expect(flags.aliasesToRecord, hasLength(1));
        expect(flags.aliasesToRecord!.single.aliasName, equals('F. Chopin'));
        expect(
          flags.aliasesToRecord!.single.canonicalArtistName,
          equals('Chopin'),
        );
      },
    );
  });

  group('ImportWorkspace — Adversarial Audit Regressions', () {
    testWidgets(
      'A1-LC1: parent rebuilding with inline onProbeTrack closure on queue notifications probes once without livelock',
      (tester) async {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        controller.enqueuePaths(const [
          '/music/inline.flac',
        ], startProbing: true);
        final probeCalls = <String>[];

        await tester.pumpWidget(
          _wrap(
            child: ListenableBuilder(
              listenable: controller,
              builder: (context, _) {
                // Fresh inline closure on every rebuild, matching AppShell wiring.
                return ImportWorkspace(
                  queueController: controller,
                  onProbeTrack:
                      ({
                        required sourcePath,
                        bool includeCoverThumbnail = false,
                      }) async {
                        probeCalls.add(sourcePath);
                        await Future<void>.delayed(Duration.zero);
                        return _fakeProbe(sourcePath, title: 'Inline Probed');
                      },
                );
              },
            ),
          ),
        );

        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
        await tester.pump();

        expect(probeCalls, equals(['/music/inline.flac']));
        expect(controller.items.single.isProbing, isFalse);
        expect(controller.items.single.probe?.title, equals('Inline Probed'));
      },
    );

    testWidgets(
      'A1-CL1: Unicode C1 control characters (U+0080..U+009F) are sanitized across overrides and stats',
      (tester) async {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        const path = '/music/c1_ctrl.flac';
        controller.enqueueProbedItems([
          _fakeProbe(
            path,
            title: 'Raw Title',
            album: 'Raw Album',
            artist: 'Raw\u0085Artist',
            rawArtists: const ['Raw\u0085Artist'],
          ),
        ]);
        controller.updateDrafts([
          _buildDraft(
            sourcePath: path,
            rawTitle: 'Raw Title',
            title: 'Line1\u0085Line2\u0092',
            rawAlbum: 'Raw Album',
            album: 'Alb\u009Fum',
            work: 'Op.\u008510\u0096',
            rawArtists: const ['Raw\u0085Artist'],
            artists: const [
              ProposedArtistCredit(name: 'Chopin\u0092s'),
              ProposedArtistCredit(name: '\u0080\u009F'),
            ],
            aliasApprovals: [
              AliasApprovalItem(
                aliasName: 'Raw\u0085Alias\u0092',
                canonicalArtistName: 'Chopin\u0092s',
                approved: true,
              ),
            ],
            isManuallyEdited: true,
          ),
        ]);

        final recordedFlags = <ImportEmbeddedFlags>[];
        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: controller,
              libraryContext: KnownLibraryContext(
                artistNames: const <String>['Chopins'],
              ),
              onImportTrackWithOptions:
                  ({required sourcePath, required flags}) async {
                    recordedFlags.add(flags);
                    return _fakeTrack(sourcePath);
                  },
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(find.text('0 new artists'), findsOneWidget);
        expect(find.text('1 new alias'), findsOneWidget);

        await tester.tap(_findLyraBtn('import_workspace_import_approved_btn'));
        await tester.pump();
        await tester.pump();

        expect(recordedFlags, hasLength(1));
        final flags = recordedFlags.single;
        expect(flags.titleOverride, equals('Line1 Line2'));
        expect(flags.albumOverride, equals('Album'));
        expect(flags.workOverride, equals('Op. 10'));
        expect(flags.artistsOverride, hasLength(1));
        expect(flags.artistsOverride!.single.name, equals('Chopins'));
        expect(flags.aliasesToRecord, hasLength(1));
        expect(flags.aliasesToRecord!.single.aliasName, equals('Raw Alias'));
        expect(
          flags.aliasesToRecord!.single.canonicalArtistName,
          equals('Chopins'),
        );
      },
    );

    testWidgets(
      'A1-LC2: in-flight directory scan blocks Import Approved, aborts if parsing starts, and is invalidated by Clear Queue',
      (tester) async {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        controller.enqueueProbedItems([
          _fakeProbe('/music/existing.flac', title: 'Existing'),
        ]);

        var scanCompleter = Completer<DirectoryScanResult>();
        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: controller,
              onPickDirectoryWithStatus: () async =>
                  (pickerAvailable: true, path: '/music/new_dir'),
              onScanDirectory:
                  (
                    dirPath, {
                    bool includeSubfolders = false,
                    int maxSubfolderDepth = kDefaultMaxSubfolderDepth,
                  }) => scanCompleter.future,
              onImportTrackWithOptions:
                  ({required sourcePath, required flags}) async =>
                      _fakeTrack(sourcePath),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        // Start folder scan; Import Approved must be disabled while scanning.
        await tester.tap(_findLyraBtn('import_workspace_add_folder_btn'));
        await tester.pump();
        expect(
          tester
              .widget<LyraButton>(
                _findLyraBtn('import_workspace_import_approved_btn'),
              )
              .onPressed,
          isNull,
        );

        // Start parsing externally before scan finishes; late scan must NOT enqueue.
        controller.setParsing(true);
        await tester.pump();

        scanCompleter.complete(
          const DirectoryScanResult(
            audioPaths: <String>['/music/new_dir/late.flac'],
          ),
        );
        await tester.pump();
        expect(controller.items.map((e) => e.sourcePath), [
          '/music/existing.flac',
        ]);
        expect(
          find.byKey(const Key('import_workspace_info_message')),
          findsOneWidget,
        );

        // Now test Clear Queue invalidating an in-flight directory scan.
        controller.setParsing(false);
        await tester.pump();

        scanCompleter = Completer<DirectoryScanResult>();
        await tester.tap(_findLyraBtn('import_workspace_add_folder_btn'));
        await tester.pump();

        await tester.tap(_findLyraBtn('import_workspace_clear_all_btn'));
        await tester.pump();
        expect(controller.items, isEmpty);

        scanCompleter.complete(
          const DirectoryScanResult(
            audioPaths: <String>['/music/new_dir/after_clear.flac'],
          ),
        );
        await tester.pump();
        expect(controller.items, isEmpty);
      },
    );

    testWidgets(
      'A1-UI1: narrow, compact, and split-boundary viewports (320x568..760x720) with AI/offline/banners have zero RenderFlex overflow',
      (tester) async {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        controller.enqueuePaths(const [
          '/music/Symphony_Box_Set/01.flac',
          '/music/err1.flac',
          '/music/err2.flac',
          '/music/err3.flac',
          '/music/failed.flac',
        ], commonRoot: '/music');
        controller.setProbeResult(
          '/music/Symphony_Box_Set/01.flac',
          _fakeProbe(
            '/music/Symphony_Box_Set/01.flac',
            title: '01 - Track (Live)',
            artist: 'Artist A feat. Artist B',
            rawArtists: const ['Artist A feat. Artist B'],
          ),
        );
        for (var i = 1; i <= 3; i++) {
          controller.setProbeError('/music/err$i.flac', 'Corrupted header $i');
        }
        controller.setProbeResult(
          '/music/failed.flac',
          _fakeProbe('/music/failed.flac', title: 'Failed Track'),
        );
        controller.setItemStatus(
          '/music/failed.flac',
          ImportItemStatus.failed,
          importError: 'Disk full during CAS write',
        );
        controller.beginImportRun(total: 5);

        final errors = <FlutterErrorDetails>[];
        final prevOnError = FlutterError.onError;
        addTearDown(() => FlutterError.onError = prevOnError);

        Future<void> captureErrors(Future<void> Function() body) async {
          FlutterError.onError = (details) => errors.add(details);
          try {
            await body();
          } finally {
            FlutterError.onError = prevOnError;
          }
        }

        Future<List<ParsedMetadataProposal>> stubParser(
          List<MetadataProbeItem> batch,
          CancellationToken token,
        ) async => const <ParsedMetadataProposal>[];

        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        await captureErrors(() async {
          for (final cfg in const [
            (width: 320.0, height: 568.0, textScale: 1.0, aiEnabled: false),
            (width: 360.0, height: 640.0, textScale: 1.4, aiEnabled: false),
            (width: 600.0, height: 560.0, textScale: 1.0, aiEnabled: true),
            (width: 600.0, height: 560.0, textScale: 1.4, aiEnabled: false),
            (width: 700.0, height: 600.0, textScale: 1.0, aiEnabled: true),
            (width: 760.0, height: 720.0, textScale: 1.0, aiEnabled: true),
          ]) {
            tester.view.physicalSize = Size(cfg.width, cfg.height);
            await tester.pumpWidget(
              _wrap(
                width: cfg.width,
                height: cfg.height,
                textScale: cfg.textScale,
                child: ImportWorkspace(
                  queueController: controller,
                  onOpenAiSettings: () {},
                  customParserExecutor: cfg.aiEnabled ? stubParser : null,
                  onProbeTrack:
                      ({
                        required sourcePath,
                        bool includeCoverThumbnail = false,
                      }) async => _fakeProbe(sourcePath),
                  onImportTrackWithOptions:
                      ({required sourcePath, required flags}) async =>
                          _fakeTrack(sourcePath),
                ),
              ),
            );
            await tester.pump();
            await tester.pump();
          }
        });

        // Also test 760x720 (exact split-layout boundary) and 700x600 with an
        // active AI parse progress banner (not importing so Run AI button is active).
        final parseCtrl = ImportQueueController();
        addTearDown(parseCtrl.dispose);
        parseCtrl.enqueuePaths(const [
          '/music/Symphony_Box_Set/01.flac',
          '/music/err1.flac',
          '/music/err2.flac',
          '/music/err3.flac',
        ], commonRoot: '/music');
        parseCtrl.setProbeResult(
          '/music/Symphony_Box_Set/01.flac',
          _fakeProbe(
            '/music/Symphony_Box_Set/01.flac',
            title: '01 - Track (Live)',
            artist: 'Artist A feat. Artist B',
            rawArtists: const ['Artist A feat. Artist B'],
          ),
        );
        for (var i = 1; i <= 3; i++) {
          parseCtrl.setProbeError('/music/err$i.flac', 'Corrupted header $i');
        }
        final pendingParse = Completer<List<ParsedMetadataProposal>>();
        Future<List<ParsedMetadataProposal>> pendingParser(
          List<MetadataProbeItem> batch,
          CancellationToken token,
        ) => pendingParse.future;

        await captureErrors(() async {
          tester.view.physicalSize = const Size(760.0, 720.0);
          await tester.pumpWidget(
            _wrap(
              width: 760.0,
              height: 720.0,
              textScale: 1.0,
              child: ImportWorkspace(
                queueController: parseCtrl,
                onOpenAiSettings: () {},
                customParserExecutor: pendingParser,
              ),
            ),
          );
          await tester.pump();
          await tester.pump();

          await tester.tap(_findLyraBtn('metadata_parser_run_ai_button'));
          // Pump past LyraAnimation.normal (250ms) WHILE STILL at 760x720 so
          // AnimatedSize fully expands the progress banner in split layout.
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
        });
        expect(
          tester
              .getSize(find.byKey(const Key('metadata_parser_progress_banner')))
              .height,
          greaterThan(0.0),
        );
        _expectSinglePrimaryScrollAttachment(tester);

        // Also verify 760x720 @ textScale 1.14 (scaledBody = 15.96 <= 16.0, split layout)
        // with expanded progress banner AND with a long 320-char error banner.
        await captureErrors(() async {
          await tester.pumpWidget(
            _wrap(
              width: 760.0,
              height: 720.0,
              textScale: 1.14,
              child: ImportWorkspace(
                queueController: parseCtrl,
                onOpenAiSettings: () {},
                customParserExecutor: pendingParser,
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));

          // Check 700x600 (compact sticky-bottom tier) while progress banner is active.
          tester.view.physicalSize = const Size(700.0, 600.0);
          await tester.pumpWidget(
            _wrap(
              width: 700.0,
              height: 600.0,
              textScale: 1.0,
              child: ImportWorkspace(
                queueController: parseCtrl,
                onOpenAiSettings: () {},
                customParserExecutor: pendingParser,
              ),
            ),
          );
          await tester.pump();
        });
        _expectSinglePrimaryScrollAttachment(tester);

        // Fail the parse with a long error message, return to 760x720 @ 1.14x,
        // and pump 300ms so the expanded error banner renders in split layout.
        await captureErrors(() async {
          pendingParse.completeError(
            Exception(
              'Provider request failed due to rate limit and malformed response payload: ${List.filled(25, 'detail-segment').join(' ')}',
            ),
          );
          await tester.pump();
          tester.view.physicalSize = const Size(760.0, 720.0);
          await tester.pumpWidget(
            _wrap(
              width: 760.0,
              height: 720.0,
              textScale: 1.14,
              child: ImportWorkspace(
                queueController: parseCtrl,
                onOpenAiSettings: () {},
                customParserExecutor: pendingParser,
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
        });
        expect(
          tester
              .getSize(find.byKey(const Key('metadata_parser_error_banner')))
              .height,
          greaterThan(0.0),
        );

        // Also check Tier 1 bounded (< 420px height) for single PrimaryScrollController attachment.
        await captureErrors(() async {
          tester.view.physicalSize = const Size(600.0, 360.0);
          await tester.pumpWidget(
            _wrap(
              width: 600.0,
              height: 360.0,
              textScale: 1.0,
              child: ImportWorkspace(
                queueController: parseCtrl,
                onOpenAiSettings: () {},
                customParserExecutor: pendingParser,
              ),
            ),
          );
          await tester.pump();
        });
        _expectSinglePrimaryScrollAttachment(tester);

        expect(
          errors,
          isEmpty,
          reason:
              'Narrow, compact, and split-boundary viewports must not overflow RenderFlex',
        );
      },
    );

    testWidgets(
      'A1-UI2: resizing viewport height across unified-scroll threshold preserves MetadataParserView and active AI parse',
      (tester) async {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        const path = '/music/ambiguous.flac';
        controller.enqueueProbedItems([
          _fakeProbe(
            path,
            title: '01 - Chopin Nocturne Op. 9 No. 2 (Live)',
            artist: 'Artist A feat. Artist B',
            rawArtists: const ['Artist A feat. Artist B'],
          ),
        ]);

        final parserCompleter = Completer<List<ParsedMetadataProposal>>();
        CancellationToken? observedToken;
        Future<List<ParsedMetadataProposal>> parserExecutor(
          List<MetadataProbeItem> batch,
          CancellationToken token,
        ) {
          observedToken = token;
          return parserCompleter.future;
        }

        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        Future<void> pumpAtHeight(double height) async {
          tester.view.physicalSize = Size(960.0, height);
          await tester.pumpWidget(
            _wrap(
              width: 960.0,
              height: height,
              child: ImportWorkspace(
                queueController: controller,
                customParserExecutor: parserExecutor,
              ),
            ),
          );
          await tester.pump();
        }

        await pumpAtHeight(760.0);
        await tester.pump();

        final parserStateBefore = tester.state(find.byType(MetadataParserView));
        expect(
          tester
              .widget<MetadataParserView>(find.byType(MetadataParserView))
              .shrinkWrap,
          isFalse,
        );

        // Start AI parse in split layout mode.
        await tester.tap(_findLyraBtn('metadata_parser_run_ai_button'));
        await tester.pump();
        expect(controller.isParsing, isTrue);
        expect(observedToken, isNotNull);
        expect(observedToken!.isCancelled, isFalse);

        // Resize into compact sticky-bottom mode (shrinkWrap == true).
        await pumpAtHeight(560.0);
        expect(
          tester
              .widget<MetadataParserView>(find.byType(MetadataParserView))
              .shrinkWrap,
          isTrue,
        );
        expect(
          identical(
            tester.state(find.byType(MetadataParserView)),
            parserStateBefore,
          ),
          isTrue,
        );
        expect(observedToken!.isCancelled, isFalse);
        expect(controller.isParsing, isTrue);

        // Resize into full unified-scroll mode (< 420px height).
        await pumpAtHeight(360.0);
        expect(
          identical(
            tester.state(find.byType(MetadataParserView)),
            parserStateBefore,
          ),
          isTrue,
        );
        expect(observedToken!.isCancelled, isFalse);
        expect(controller.isParsing, isTrue);

        // Resize back to split layout mode (shrinkWrap == false).
        await pumpAtHeight(760.0);
        expect(
          tester
              .widget<MetadataParserView>(find.byType(MetadataParserView))
              .shrinkWrap,
          isFalse,
        );
        expect(
          identical(
            tester.state(find.byType(MetadataParserView)),
            parserStateBefore,
          ),
          isTrue,
        );
        expect(observedToken!.isCancelled, isFalse);
        expect(controller.isParsing, isTrue);

        // Finish parse and verify result is applied without cancellation.
        parserCompleter.complete([
          const ParsedMetadataProposal(
            itemId: path,
            title: 'Nocturne in E-flat major, Op. 9 No. 2',
            artists: [ProposedArtistCredit(name: 'Frédéric Chopin')],
            confidence: 0.95,
          ),
        ]);
        await tester.pump();
        await tester.pump();

        expect(controller.isParsing, isFalse);
        expect(
          controller.draftsByPath[path]?.title,
          equals('Nocturne in E-flat major, Op. 9 No. 2'),
        );
      },
    );

    testWidgets(
      'A1-UX1: directory scan surfaces hitDepthLimit and skippedDirectoryCount notices for both non-empty and empty scans',
      (tester) async {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        var scanResult = const DirectoryScanResult(
          audioPaths: <String>['/music/root/01.flac'],
          hitDepthLimit: true,
          skippedDirectoryCount: 2,
        );

        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: controller,
              onPickDirectoryWithStatus: () async =>
                  (pickerAvailable: true, path: '/music/root'),
              onScanDirectory:
                  (
                    dirPath, {
                    bool includeSubfolders = false,
                    int maxSubfolderDepth = kDefaultMaxSubfolderDepth,
                  }) async => scanResult,
            ),
          ),
        );
        await tester.pump();

        // 1. Non-empty scan with truncation/skipped directories.
        await tester.tap(_findLyraBtn('import_workspace_add_folder_btn'));
        await tester.pump();
        await tester.pump();

        expect(
          find.byKey(const Key('import_workspace_warning_banner')),
          findsOneWidget,
        );
        final nonEmptyWarning = tester
            .widget<Text>(
              find.byKey(const Key('import_workspace_warning_message')),
            )
            .data!;
        expect(nonEmptyWarning, contains('$kDefaultMaxSubfolderDepth'));
        expect(nonEmptyWarning, contains('were not queued'));
        expect(nonEmptyWarning, contains('2 unreadable subfolders skipped'));

        // 2. Empty scan with truncation/skipped directories.
        scanResult = const DirectoryScanResult(
          audioPaths: <String>[],
          hitDepthLimit: true,
          skippedDirectoryCount: 1,
        );
        await tester.tap(_findLyraBtn('import_workspace_add_folder_btn'));
        await tester.pump();
        await tester.pump();

        expect(
          find.byKey(const Key('import_workspace_warning_banner')),
          findsOneWidget,
        );
        final emptyWarning = tester
            .widget<Text>(
              find.byKey(const Key('import_workspace_warning_message')),
            )
            .data!;
        expect(emptyWarning, contains('No supported audio files found'));
        expect(emptyWarning, contains('$kDefaultMaxSubfolderDepth'));
        expect(emptyWarning, contains('1 unreadable subfolder skipped'));
      },
    );

    testWidgets(
      'A1-CL2: relative commonRoot is not double-stripped when subfolder name matches root segment',
      (tester) async {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        controller.enqueueProbedItems([
          _fakeProbe('music/music/01.flac', title: 'Relative Track'),
        ], commonRoot: 'music');

        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: controller,
              onImportTrackWithOptions:
                  ({required sourcePath, required flags}) async =>
                      _fakeTrack(sourcePath),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(find.text('music (1)'), findsOneWidget);
        expect(find.text('(Root) (1)'), findsNothing);
      },
    );

    testWidgets(
      'A1-CL3: importEmbeddedArtist=false with unchanged artists excludes unimported artists from newArtists and aliasesToRecord while keeping library-target aliases',
      (tester) async {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        const path = '/music/no_embedded_artist.flac';
        controller.enqueueProbedItems([
          _fakeProbe(
            path,
            title: 'Sonata',
            artist: 'Unimported Artist',
            rawArtists: const ['Unimported Artist'],
          ),
        ]);
        controller.items.single.flags = const ImportEmbeddedFlags(
          importEmbeddedArtist: false,
        );

        // First verify draft == null fallback respects importEmbeddedArtist == false.
        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: controller,
              libraryContext: KnownLibraryContext(
                artistNames: const <String>['Existing Library Artist'],
              ),
            ),
          ),
        );
        expect(find.text('0 new artists'), findsOneWidget);

        // Now test with a draft containing unchanged artist + two approved aliases:
        // one targeting the unimported artist (must be dropped) and one targeting
        // Existing Library Artist (must be kept).
        final controller2 = ImportQueueController();
        addTearDown(controller2.dispose);
        controller2.enqueueProbedItems([
          _fakeProbe(
            path,
            title: 'Sonata',
            artist: 'Unimported Artist',
            rawArtists: const ['Unimported Artist'],
          ),
        ]);
        controller2.items.single.flags = const ImportEmbeddedFlags(
          importEmbeddedArtist: false,
        );
        controller2.updateDrafts([
          _buildDraft(
            sourcePath: path,
            rawTitle: 'Sonata',
            title: 'Sonata',
            rawArtists: const ['Unimported Artist'],
            artists: const [ProposedArtistCredit(name: 'Unimported Artist')],
            aliasApprovals: [
              AliasApprovalItem(
                aliasName: 'Bad Target Alias',
                canonicalArtistName: 'Unimported Artist',
                approved: true,
              ),
              AliasApprovalItem(
                aliasName: 'Known Target Alias',
                canonicalArtistName: 'Existing Library Artist',
                approved: true,
              ),
            ],
            isManuallyEdited: false,
            isFromAi: false,
          ),
        ]);

        final recordedFlags = <ImportEmbeddedFlags>[];
        await tester.pumpWidget(
          _wrap(
            child: ImportWorkspace(
              queueController: controller2,
              libraryContext: KnownLibraryContext(
                artistNames: const <String>['Existing Library Artist'],
              ),
              onImportTrackWithOptions:
                  ({required sourcePath, required flags}) async {
                    recordedFlags.add(flags);
                    return _fakeTrack(sourcePath);
                  },
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(find.text('0 new artists'), findsOneWidget);
        expect(find.text('1 new alias'), findsOneWidget);

        await tester.tap(_findLyraBtn('import_workspace_import_approved_btn'));
        await tester.pump();
        await tester.pump();

        expect(recordedFlags, hasLength(1));
        final flags = recordedFlags.single;
        expect(flags.importEmbeddedArtist, isFalse);
        expect(flags.artistsOverride, isNull);
        expect(flags.aliasesToRecord, hasLength(1));
        expect(
          flags.aliasesToRecord!.single.canonicalArtistName,
          equals('Existing Library Artist'),
        );
      },
    );

    testWidgets(
      'A1-CL4: trackNumber exceeding Core kIntMax is rejected, empty bridge error uses fallback notice, and folder chip uses secondaryForeground',
      (tester) async {
        final controller = ImportQueueController();
        addTearDown(controller.dispose);

        const pathOk = '/music/Jazz/overflow_track_num.flac';
        const pathFail = '/music/Jazz/empty_err.flac';
        const pathProbeFail = '/music/Jazz/empty_probe_err.flac';
        controller.enqueueProbedItems([
          TrackProbeMetadata(
            sourcePath: pathOk,
            fileName: 'overflow_track_num.flac',
            fallbackTitle: 'overflow_track_num',
            title: 'Track 1',
            rawTitle: 'Track 1',
            trackNumber: '20260101001/12',
            parsedTrackPosition: null,
          ),
          _fakeProbe(pathFail, title: 'Track 2'),
        ], commonRoot: '/music');
        controller.enqueuePaths(const [pathProbeFail], startProbing: false);
        controller.setProbeError(pathProbeFail, '');
        controller.updateDrafts([
          _buildDraft(
            sourcePath: pathOk,
            rawTitle: 'Track 1',
            title: 'Track 1',
            rawTrackNumber: null,
            trackNumber: 20260101001,
            isManuallyEdited: true,
          ),
        ]);

        final recordedFlags = <String, ImportEmbeddedFlags>{};
        await tester.pumpWidget(
          _wrap(
            themeMode: ThemeMode.light,
            child: ImportWorkspace(
              queueController: controller,
              onImportTrackWithOptions:
                  ({required sourcePath, required flags}) async {
                    if (sourcePath == pathFail) {
                      throw const LyraBridgeException('');
                    }
                    recordedFlags[sourcePath] = flags;
                    return _fakeTrack(sourcePath);
                  },
            ),
          ),
        );
        await tester.pump();
        await tester.pump();

        // Folder summary chip text must use tokens.secondaryForeground.
        final chipText = tester.widget<Text>(find.text('Jazz (2)'));
        expect(
          chipText.style?.color,
          equals(LyraThemeTokens.light().secondaryForeground),
        );

        // Empty probe error must render non-empty fallback text.
        expect(
          find.text('empty_probe_err.flac: Metadata probe failed.'),
          findsOneWidget,
        );

        await tester.tap(_findLyraBtn('import_workspace_import_approved_btn'));
        await tester.pump();
        await tester.pump();

        expect(recordedFlags[pathOk]?.trackNumberOverride, isNull);
        final failItem = controller.items.firstWhere(
          (e) => e.sourcePath == pathFail,
        );
        expect(failItem.importError, equals('Import failed.'));
        final failedErrorFinder = find.byKey(
          const Key('import_workspace_failed_error_$pathFail'),
        );
        expect(failedErrorFinder, findsOneWidget);
        expect(
          tester.widget<Text>(failedErrorFinder).data,
          equals('Import failed (empty_err.flac): Import failed.'),
        );
      },
    );
  });

  group('Sidebar Import navigation & quiet badge', () {
    testWidgets(
      'hides pending badge when pendingImportCount is 0 and shows tabular count when > 0',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        AppTab? selectedTab;

        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: LyraSidebar(
              currentTab: AppTab.tracks,
              onTabSelected: (tab) => selectedTab = tab,
              isCollapsed: false,
              pendingImportCount: 0,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('sidebar_nav_import')).first,
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('sidebar_import_pending_badge')),
          findsNothing,
        );

        // Update with pendingImportCount = 3
        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: LyraSidebar(
              currentTab: AppTab.tracks,
              onTabSelected: (tab) => selectedTab = tab,
              isCollapsed: false,
              pendingImportCount: 3,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('sidebar_import_pending_badge')),
          findsOneWidget,
        );
        expect(find.text('3'), findsOneWidget);

        await tester.tap(find.byKey(const Key('sidebar_nav_import')).first);
        await tester.pumpAndSettle();
        expect(selectedTab, AppTab.import);
      },
    );
  });

  group('ImportWorkspace', () {
    testWidgets(
      'supports folder grouping toggle, per-folder counts, and executing Import Approved with four-layer overrides',
      (tester) async {
        tester.view.physicalSize = const Size(1360, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final queueCtrl = ImportQueueController();
        addTearDown(queueCtrl.dispose);

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(enabled: false),
        );
        addTearDown(settingsCtrl.dispose);

        queueCtrl.enqueueProbedItems([
          TrackProbeMetadata(
            sourcePath: '/music/album_a/01 - Opening.flac',
            fileName: '01 - Opening.flac',
            fallbackTitle: 'Opening',
            format: 'FLAC',
            sampleRate: 48000,
            bitDepth: 24,
            duration: 210.0,
            rawTitle: 'Opening',
            rawArtist: 'Yorushika; Suis',
            rawArtists: const ['Yorushika; Suis'],
            rawAlbum: 'Plagiarism',
          ),
          TrackProbeMetadata(
            sourcePath: '/music/album_b/02 - Finale.wav',
            fileName: '02 - Finale.wav',
            fallbackTitle: 'Finale',
            format: 'WAV',
            sampleRate: 44100,
            bitDepth: 16,
            duration: 185.0,
            rawTitle: 'Finale',
            rawArtist: 'New Composer',
            rawArtists: const ['New Composer'],
            rawAlbum: 'Encore',
          ),
        ], commonRoot: '/music');

        final importedCalls =
            <({String sourcePath, ImportEmbeddedFlags flags})>[];
        var batchCompleteCount = 0;

        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              libraryContext: KnownLibraryContext(
                artistNames: const ['Yorushika'],
              ),
              aiSettingsController: settingsCtrl,
              onImportTrackWithOptions:
                  ({
                    required String sourcePath,
                    required ImportEmbeddedFlags flags,
                  }) async {
                    importedCalls.add((sourcePath: sourcePath, flags: flags));
                    return Track(
                      id: 'tr_${importedCalls.length}',
                      title: flags.titleOverride ?? 'Track',
                      artistName: flags.artistsOverride?.first.name ?? 'Artist',
                      albumTitle: flags.albumOverride ?? 'Album',
                      durationMs: 200000,
                      format: 'FLAC',
                      sampleRate: 48000,
                      bitDepth: 24,
                      pcmHash: 'hash_${importedCalls.length}',
                    );
                  },
              onBatchComplete: (count) async {
                batchCompleteCount = count;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Per-folder summary bar visible with folder grouping enabled by default
        expect(
          find.byKey(const Key('import_workspace_folder_summary')),
          findsOneWidget,
        );
        expect(find.textContaining('album_a'), findsWidgets);
        expect(find.textContaining('album_b'), findsWidgets);

        // Toggle to Flat View via single canonical MetadataParserView switch
        expect(
          find.byKey(const Key('import_workspace_toggle_group_btn')),
          findsNothing,
        );
        await tester.tap(
          find.byKey(const Key('metadata_parser_group_folder_switch')).first,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('import_workspace_folder_summary')),
          findsNothing,
        );

        // Bottom bar shows approved count and new artist estimate
        expect(
          find.byKey(const Key('import_workspace_bottom_bar')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('import_workspace_approved_count')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('import_workspace_new_artists_count')),
          findsOneWidget,
        );

        // Edit Work and Track # fields on first track so overrides are exercised
        final workInput = find
            .byKey(
              const Key('metadata_work_input_/music/album_a/01 - Opening.flac'),
            )
            .first;
        await tester.ensureVisible(workInput);
        await tester.enterText(workInput, 'Plagiarism Suite');

        final trackNumInput = find
            .byKey(
              const Key(
                'metadata_track_num_input_/music/album_a/01 - Opening.flac',
              ),
            )
            .first;
        await tester.ensureVisible(trackNumInput);
        await tester.enterText(trackNumInput, '1');
        await tester.pumpAndSettle();

        // Execute Import Approved
        await tester.tap(
          find.byKey(const Key('import_workspace_import_approved_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(importedCalls.length, 2);
        expect(batchCompleteCount, 2);
        expect(queueCtrl.pendingCount, 0);
        expect(queueCtrl.importedCount, 2);

        // Verify four-layer overrides on first track
        final firstCall = importedCalls.firstWhere(
          (c) => c.sourcePath == '/music/album_a/01 - Opening.flac',
        );
        expect(firstCall.flags.titleOverride, 'Opening');
        expect(firstCall.flags.albumOverride, 'Plagiarism');
        expect(firstCall.flags.workOverride, 'Plagiarism Suite');
        expect(firstCall.flags.trackNumberOverride, 1);
        expect(firstCall.flags.artistsOverride, isNotNull);
        expect(firstCall.flags.artistsOverride!.length, 2);
        expect(firstCall.flags.artistsOverride![0].name, 'Yorushika');
        expect(firstCall.flags.artistsOverride![0].position, 0);
        expect(firstCall.flags.artistsOverride![1].name, 'Suis');
        expect(firstCall.flags.artistsOverride![1].role, 'main');
        expect(firstCall.flags.artistsOverride![1].position, 1);
      },
    );

    testWidgets(
      'renders cleanly across compact (380px), tablet (768px), and desktop (1280px) viewports and disposes cleanly',
      (tester) async {
        addTearDown(tester.view.reset);
        final queueCtrl = ImportQueueController();
        addTearDown(queueCtrl.dispose);

        queueCtrl.enqueueProbedItems([
          TrackProbeMetadata(
            sourcePath: '/music/folder/track.flac',
            fileName: 'track.flac',
            fallbackTitle: 'Test Track',
            format: 'FLAC',
            sampleRate: 44100,
            bitDepth: 16,
            rawTitle: 'Test Track',
            rawArtists: const ['Test Artist'],
          ),
        ]);

        for (final size in const [
          Size(380, 760),
          Size(768, 900),
          Size(1280, 900),
        ]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;

          await tester.pumpWidget(
            _wrap(
              width: null,
              height: null,
              child: ImportWorkspace(queueController: queueCtrl),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }

        await tester.pumpWidget(
          _wrap(width: null, height: null, child: const SizedBox.shrink()),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Finding 5a: failed import renders per-item importError details in ImportWorkspace',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final queueCtrl = ImportQueueController();
        addTearDown(queueCtrl.dispose);

        queueCtrl.enqueueProbedItems([
          TrackProbeMetadata(
            sourcePath: '/music/bad/corrupt.flac',
            fileName: 'corrupt.flac',
            fallbackTitle: 'Corrupt Track',
            rawTitle: 'Corrupt Track',
            rawArtists: const ['Artist'],
          ),
        ]);

        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              onImportTrackWithOptions:
                  ({
                    required String sourcePath,
                    required ImportEmbeddedFlags flags,
                  }) async {
                    throw Exception('Disk full while hashing PCM stream');
                  },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('import_workspace_import_approved_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(
          find.textContaining('Disk full while hashing PCM stream'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Finding 5b: unmounting mid-import still marks item imported and invokes onBatchComplete',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final queueCtrl = ImportQueueController();
        addTearDown(queueCtrl.dispose);

        queueCtrl.enqueueProbedItems([
          TrackProbeMetadata(
            sourcePath: '/music/album/01.flac',
            fileName: '01.flac',
            fallbackTitle: 'Track 1',
            rawTitle: 'Track 1',
            rawArtists: const ['Artist 1'],
          ),
        ]);

        final importCompleter = Completer<Track>();
        var batchCompleteCalls = 0;

        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              onImportTrackWithOptions:
                  ({
                    required String sourcePath,
                    required ImportEmbeddedFlags flags,
                  }) => importCompleter.future,
              onBatchComplete: (count) async {
                batchCompleteCalls += count;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Start import (now in-flight)
        await tester.tap(
          find.byKey(const Key('import_workspace_import_approved_btn')).first,
        );
        await tester.pump();
        expect(queueCtrl.items.single.status, ImportItemStatus.importing);

        // Unmount ImportWorkspace while import is in-flight
        await tester.pumpWidget(
          _wrap(width: null, height: null, child: const SizedBox.shrink()),
        );
        await tester.pump();

        // Complete the import future after unmount
        importCompleter.complete(
          const Track(
            id: 'tr_1',
            title: 'Track 1',
            artistName: 'Artist 1',
            albumTitle: 'Album',
            durationMs: 1000,
            format: 'FLAC',
            sampleRate: 44100,
            bitDepth: 16,
            pcmHash: 'h1',
          ),
        );
        await tester.pumpAndSettle();

        expect(queueCtrl.items.single.status, ImportItemStatus.imported);
        expect(batchCompleteCalls, 1);
      },
    );

    testWidgets(
      'Finding 5c: Revert to Raw Tag sends null overrides instead of stale container tags',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final queueCtrl = ImportQueueController();
        addTearDown(queueCtrl.dispose);

        queueCtrl.enqueueProbedItems([
          TrackProbeMetadata(
            sourcePath: '/music/album/01.flac',
            fileName: '01.flac',
            fallbackTitle: 'Opening',
            rawTitle: 'Opening',
            rawArtist: 'Yorushika; Suis',
            rawArtists: const ['Yorushika; Suis'],
            rawAlbum: 'Plagiarism',
          ),
        ]);

        ImportEmbeddedFlags? capturedFlags;

        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              onImportTrackWithOptions:
                  ({
                    required String sourcePath,
                    required ImportEmbeddedFlags flags,
                  }) async {
                    capturedFlags = flags;
                    return const Track(
                      id: 'tr_1',
                      title: 'Opening',
                      artistName: 'Yorushika; Suis',
                      albumTitle: 'Plagiarism',
                      durationMs: 1000,
                      format: 'FLAC',
                      sampleRate: 44100,
                      bitDepth: 16,
                      pcmHash: 'h1',
                    );
                  },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Revert to Raw Tag
        await tester.tap(
          find
              .byKey(const Key('metadata_revert_row_/music/album/01.flac'))
              .first,
        );
        await tester.pumpAndSettle();

        // Execute Import Approved
        await tester.tap(
          find.byKey(const Key('import_workspace_import_approved_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(capturedFlags, isNotNull);
        expect(capturedFlags!.titleOverride, isNull);
        expect(capturedFlags!.albumOverride, isNull);
        expect(capturedFlags!.workOverride, isNull);
        expect(capturedFlags!.trackNumberOverride, isNull);
        expect(capturedFlags!.artistsOverride, isNull);
        expect(capturedFlags!.aliasesToRecord, isNull);
      },
    );

    test(
      'Finding 11: ImportQueueController resets commonRoot when queue becomes empty via removeItem or clearCompleted',
      () {
        final ctrl = ImportQueueController();
        addTearDown(ctrl.dispose);

        ctrl.enqueuePaths(
          ['/music/a/01.flac'],
          commonRoot: '/music',
          startProbing: false,
        );
        expect(ctrl.commonRoot, '/music');

        ctrl.removeItem('/music/a/01.flac');
        expect(ctrl.commonRoot, isNull);

        ctrl.enqueuePaths(
          ['/music/b/02.flac'],
          commonRoot: '/music',
          startProbing: false,
        );
        ctrl.setItemStatus('/music/b/02.flac', ImportItemStatus.imported);
        ctrl.clearCompleted();
        expect(ctrl.commonRoot, isNull);
      },
    );

    testWidgets(
      'Spec §4.4: AI detected_aliases and track_number flow into ImportTrack aliasesToRecord and trackNumberOverride',
      (tester) async {
        tester.view.physicalSize = const Size(1360, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final queueCtrl = ImportQueueController();
        addTearDown(queueCtrl.dispose);

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
          ),
        );
        addTearDown(settingsCtrl.dispose);

        queueCtrl.enqueueProbedItems([
          TrackProbeMetadata(
            sourcePath: '/music/jp/04 - Song.flac',
            fileName: '04 - Song.flac',
            fallbackTitle: 'Song',
            format: 'FLAC',
            sampleRate: 48000,
            bitDepth: 24,
            rawTitle: '04 - Song',
            rawArtist: 'ヨルシカ',
            rawArtists: const ['ヨルシカ'],
            rawAlbum: 'Plagiarism',
          ),
        ], commonRoot: '/music');

        ImportEmbeddedFlags? capturedFlags;

        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              aiSettingsController: settingsCtrl,
              customParserExecutor: (batch, ct) async => [
                ParsedMetadataProposal(
                  itemId: batch.first.itemId,
                  title: 'Song',
                  album: 'Plagiarism',
                  trackNumber: 4,
                  artists: const [
                    ProposedArtistCredit(
                      name: 'Yorushika',
                      role: ArtistCreditRole.main,
                    ),
                  ],
                  detectedAliases: const [
                    DetectedAliasProposal(
                      alias: 'ヨルシカ',
                      canonicalName: 'Yorushika',
                      note: 'Japanese name',
                    ),
                  ],
                  reasoning: 'Matched known Japanese alias.',
                ),
              ],
              onImportTrackWithOptions:
                  ({
                    required String sourcePath,
                    required ImportEmbeddedFlags flags,
                  }) async {
                    capturedFlags = flags;
                    return const Track(
                      id: 'tr_ai_1',
                      title: 'Song',
                      artistName: 'Yorushika',
                      albumTitle: 'Plagiarism',
                      durationMs: 180000,
                      format: 'FLAC',
                      sampleRate: 48000,
                      bitDepth: 24,
                      pcmHash: 'h_ai_1',
                    );
                  },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Run AI Parse
        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pumpAndSettle();

        // Execute Import Approved
        await tester.tap(
          find.byKey(const Key('import_workspace_import_approved_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(capturedFlags, isNotNull);
        expect(capturedFlags!.trackNumberOverride, 4);
        expect(capturedFlags!.aliasesToRecord, isNotNull);
        expect(capturedFlags!.aliasesToRecord!.length, 1);
        expect(capturedFlags!.aliasesToRecord!.single.aliasName, 'ヨルシカ');
        expect(
          capturedFlags!.aliasesToRecord!.single.canonicalArtistName,
          'Yorushika',
        );
      },
    );

    testWidgets(
      'Track # 0 is filtered out and never sent as trackNumberOverride: 0',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final queueCtrl = ImportQueueController();
        addTearDown(queueCtrl.dispose);

        queueCtrl.enqueueProbedItems([
          TrackProbeMetadata(
            sourcePath: '/music/album/00.flac',
            fileName: '00.flac',
            fallbackTitle: 'Intro',
            rawTitle: 'Intro',
            rawArtists: const ['Artist'],
            rawAlbum: 'Album',
          ),
        ]);

        ImportEmbeddedFlags? capturedFlags;

        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              onImportTrackWithOptions:
                  ({
                    required String sourcePath,
                    required ImportEmbeddedFlags flags,
                  }) async {
                    capturedFlags = flags;
                    return const Track(
                      id: 'tr_zero',
                      title: 'Edited Intro',
                      artistName: 'Artist',
                      albumTitle: 'Album',
                      durationMs: 1000,
                      format: 'FLAC',
                      sampleRate: 44100,
                      bitDepth: 16,
                      pcmHash: 'h_zero',
                    );
                  },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Trigger explicit overrides via Title, and enter 0 in Track #
        final titleInput = find
            .byKey(const Key('metadata_title_input_/music/album/00.flac'))
            .first;
        await tester.enterText(titleInput, 'Edited Intro');

        final trackNumInput = find
            .byKey(const Key('metadata_track_num_input_/music/album/00.flac'))
            .first;
        await tester.enterText(trackNumInput, '0');
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('import_workspace_import_approved_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(capturedFlags, isNotNull);
        expect(capturedFlags!.titleOverride, 'Edited Intro');
        expect(capturedFlags!.trackNumberOverride, isNull);
      },
    );

    testWidgets(
      'displays error states for unavailable pickers, missing or empty folders, and probe failures',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final queueCtrl = ImportQueueController();
        addTearDown(queueCtrl.dispose);

        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              onPickFilesWithStatus: () async =>
                  (pickerAvailable: false, paths: const <String>[]),
              onPickDirectoryWithStatus: () async =>
                  (pickerAvailable: false, path: null),
              onInspectPathKind: (path) async => path.endsWith('.flac')
                  ? LocalPathKind.file
                  : LocalPathKind.directory,
              onScanDirectory:
                  (
                    dirPath, {
                    bool includeSubfolders = true,
                    int maxSubfolderDepth = 8,
                  }) async {
                    if (dirPath == '/missing') {
                      return const DirectoryScanResult(
                        directoryExists: false,
                        audioPaths: <String>[],
                      );
                    }
                    return const DirectoryScanResult(
                      directoryExists: true,
                      audioPaths: <String>[],
                    );
                  },
              onProbeTrack:
                  ({
                    required String sourcePath,
                    bool includeCoverThumbnail = false,
                  }) async {
                    throw Exception('Unsupported container header');
                  },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Unavailable file picker
        await tester.tap(
          find.byKey(const Key('import_workspace_add_files_btn')).first,
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('No native file dialog available'),
          findsOneWidget,
        );

        // 2. Unavailable folder picker
        await tester.tap(
          find.byKey(const Key('import_workspace_add_folder_btn')).first,
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('No native folder dialog available'),
          findsOneWidget,
        );

        // 3. Missing folder via manual path
        final pathInput = find
            .byKey(const Key('import_workspace_manual_path_input'))
            .first;
        await tester.enterText(pathInput, '/missing');
        await tester.tap(
          find.byKey(const Key('import_workspace_manual_path_add_btn')).first,
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Folder not found: /missing'),
          findsOneWidget,
        );

        // 4. Empty folder via manual path
        await tester.enterText(pathInput, '/empty_dir');
        await tester.tap(
          find.byKey(const Key('import_workspace_manual_path_add_btn')).first,
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('No supported audio files found in /empty_dir'),
          findsOneWidget,
        );

        // 5. Probe failure for queued audio file
        await tester.enterText(pathInput, '/music/broken.flac');
        await tester.tap(
          find.byKey(const Key('import_workspace_manual_path_add_btn')).first,
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Unsupported container header'),
          findsOneWidget,
        );
      },
    );

    testWidgets('renders cleanly in Light Mode without exceptions', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final queueCtrl = ImportQueueController();
      addTearDown(queueCtrl.dispose);

      queueCtrl.enqueueProbedItems([
        TrackProbeMetadata(
          sourcePath: '/music/album_a/01 - Opening.flac',
          fileName: '01 - Opening.flac',
          fallbackTitle: 'Opening',
          format: 'FLAC',
          sampleRate: 48000,
          bitDepth: 24,
          rawTitle: 'Opening',
          rawArtists: const ['Yorushika'],
          rawAlbum: 'Plagiarism',
        ),
      ], commonRoot: '/music');

      await tester.pumpWidget(
        _wrap(
          width: null,
          height: null,
          themeMode: ThemeMode.light,
          child: ImportWorkspace(queueController: queueCtrl),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('import_workspace')), findsOneWidget);
      expect(
        find.byKey(const Key('import_workspace_bottom_bar')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'High #3: multi-value rawArtists on clean Tier 0 emits artistsOverride, and clearing rawAlbum/artists disables embedded fallback',
      (tester) async {
        tester.view.physicalSize = const Size(1360, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final queueCtrl = ImportQueueController();
        addTearDown(queueCtrl.dispose);

        queueCtrl.enqueueProbedItems([
          TrackProbeMetadata(
            sourcePath: '/music/multi/01 - Duet.flac',
            fileName: '01 - Duet.flac',
            fallbackTitle: 'Duet',
            format: 'FLAC',
            sampleRate: 48000,
            bitDepth: 24,
            rawTitle: 'Duet',
            rawArtist: 'Artist A; Artist B',
            rawArtists: const ['Artist A', 'Artist B'],
            rawAlbum: 'Original Album',
          ),
          TrackProbeMetadata(
            sourcePath: '/music/clear/02 - Solo.flac',
            fileName: '02 - Solo.flac',
            fallbackTitle: 'Solo',
            format: 'FLAC',
            sampleRate: 48000,
            bitDepth: 24,
            rawTitle: 'Solo',
            rawArtist: 'Solo Artist',
            rawArtists: const ['Solo Artist'],
            rawAlbum: 'Unwanted Album',
          ),
        ], commonRoot: '/music');

        final capturedByPath = <String, ImportEmbeddedFlags>{};

        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              libraryContext: KnownLibraryContext(
                artistNames: const ['Artist A', 'Artist B', 'Solo Artist'],
              ),
              onImportTrackWithOptions:
                  ({
                    required String sourcePath,
                    required ImportEmbeddedFlags flags,
                  }) async {
                    capturedByPath[sourcePath] = flags;
                    return Track(
                      id: 'tr_${capturedByPath.length}',
                      title: flags.titleOverride ?? 'Track',
                      artistName: '',
                      albumTitle: flags.albumOverride ?? '',
                      durationMs: 120000,
                      format: 'FLAC',
                      sampleRate: 48000,
                      bitDepth: 24,
                      pcmHash: 'h_${capturedByPath.length}',
                    );
                  },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Clear rawAlbum and remove the sole artist on track 2
        final albumInput2 = find
            .byKey(
              const Key('metadata_album_input_/music/clear/02 - Solo.flac'),
            )
            .first;
        await tester.ensureVisible(albumInput2);
        await tester.enterText(albumInput2, '');
        await tester.pumpAndSettle();

        final artistChip2 = find.byKey(
          const Key(
            'metadata_artist_chip_/music/clear/02 - Solo.flac_solo artist',
          ),
        );
        await tester.ensureVisible(artistChip2);
        final removeIcon2 = find.descendant(
          of: artistChip2,
          matching: find.byIcon(LucideIcons.x),
        );
        await tester.tap(removeIcon2);
        await tester.pumpAndSettle();

        // Execute Import Approved
        await tester.tap(
          find.byKey(const Key('import_workspace_import_approved_btn')).first,
        );
        await tester.pumpAndSettle();

        // Track 1: clean Tier 0 native multi-value rawArtists MUST emit artistsOverride
        final multiFlags = capturedByPath['/music/multi/01 - Duet.flac']!;
        expect(multiFlags.artistsOverride, isNotNull);
        expect(
          multiFlags.artistsOverride!.map((a) => a.name).toList(),
          equals(['Artist A', 'Artist B']),
        );
        expect(multiFlags.importEmbeddedArtist, isTrue);

        // Track 2: cleared rawAlbum and cleared artists disable embedded flags and pass null overrides
        final clearFlags = capturedByPath['/music/clear/02 - Solo.flac']!;
        expect(clearFlags.importEmbeddedAlbum, isFalse);
        expect(clearFlags.albumOverride, isNull);
        expect(clearFlags.importEmbeddedArtist, isFalse);
        expect(clearFlags.artistsOverride, isNull);
      },
    );

    testWidgets(
      'High #12a: Import Approved is disabled during active AI parse and snapshots drafts during batch import',
      (tester) async {
        tester.view.physicalSize = const Size(1360, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final queueCtrl = ImportQueueController();
        addTearDown(queueCtrl.dispose);

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
          ),
        );
        addTearDown(settingsCtrl.dispose);

        queueCtrl.enqueueProbedItems([
          TrackProbeMetadata(
            sourcePath: '/music/race/01 - Track One.flac',
            fileName: '01 - Track One.flac',
            fallbackTitle: 'Track One',
            rawTitle: '01 - Track One',
            rawArtist: 'Yorushika; Suis',
            rawArtists: const ['Yorushika; Suis'],
            rawAlbum: 'Plagiarism',
          ),
          TrackProbeMetadata(
            sourcePath: '/music/race/02 - Track Two.flac',
            fileName: '02 - Track Two.flac',
            fallbackTitle: 'Track Two',
            rawTitle: '02 - Track Two',
            rawArtist: 'Yorushika',
            rawArtists: const ['Yorushika'],
            rawAlbum: 'Plagiarism',
          ),
        ], commonRoot: '/music');

        final aiGate = Completer<void>();
        final importGate1 = Completer<Track>();
        final importedFlagsByPath = <String, ImportEmbeddedFlags>{};

        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              aiSettingsController: settingsCtrl,
              customParserExecutor: (batch, ct) async {
                await aiGate.future;
                return [
                  for (final item in batch)
                    ParsedMetadataProposal(
                      itemId: item.itemId,
                      title: 'AI ${item.rawTitle}',
                      album: item.rawAlbum,
                      artists: const [
                        ProposedArtistCredit(
                          name: 'Yorushika',
                          role: ArtistCreditRole.main,
                        ),
                      ],
                    ),
                ];
              },
              onImportTrackWithOptions:
                  ({
                    required String sourcePath,
                    required ImportEmbeddedFlags flags,
                  }) async {
                    importedFlagsByPath[sourcePath] = flags;
                    if (sourcePath == '/music/race/01 - Track One.flac') {
                      return importGate1.future;
                    }
                    return const Track(
                      id: 'tr_2',
                      title: 'Track Two',
                      artistName: 'Yorushika',
                      albumTitle: 'Plagiarism',
                      durationMs: 120000,
                      format: 'FLAC',
                      sampleRate: 48000,
                      bitDepth: 24,
                      pcmHash: 'h_2',
                    );
                  },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Start AI parse -> Import Approved must be disabled while parsing
        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();

        await tester.tap(
          find.byKey(const Key('import_workspace_import_approved_btn')).first,
          warnIfMissed: false,
        );
        await tester.pump();
        expect(importedFlagsByPath, isEmpty);

        // Finish AI parse -> Import Approved re-enables
        aiGate.complete();
        await tester.pumpAndSettle();

        // Start batch import (blocks on track 1)
        await tester.tap(
          find.byKey(const Key('import_workspace_import_approved_btn')).first,
        );
        await tester.pump();
        expect(
          importedFlagsByPath.containsKey('/music/race/01 - Track One.flac'),
          isTrue,
        );

        // Mutate queueController draft for track 2 mid-import -> snapshot must isolate it
        final liveDraft2 =
            queueCtrl.draftsByPath['/music/race/02 - Track Two.flac'];
        expect(liveDraft2, isNotNull);
        final originalTitle2 = liveDraft2!.title;
        liveDraft2.title = 'Mutated Mid-Import Title';
        liveDraft2.approved = false;

        importGate1.complete(
          const Track(
            id: 'tr_1',
            title: 'AI 01 - Track One',
            artistName: 'Yorushika',
            albumTitle: 'Plagiarism',
            durationMs: 120000,
            format: 'FLAC',
            sampleRate: 48000,
            bitDepth: 24,
            pcmHash: 'h_1',
          ),
        );
        await tester.pumpAndSettle();

        // Track 2 was still imported using the pre-import snapshot, not the mutated draft
        expect(
          importedFlagsByPath.containsKey('/music/race/02 - Track Two.flac'),
          isTrue,
        );
        expect(
          importedFlagsByPath['/music/race/02 - Track Two.flac']!.titleOverride,
          isNot('Mutated Mid-Import Title'),
        );
        expect(originalTitle2, 'AI 02 - Track Two');
        expect(
          importedFlagsByPath['/music/race/02 - Track Two.flac']!.titleOverride,
          'AI 02 - Track Two',
        );
      },
    );

    testWidgets(
      'Finding 6: probing status row does not overflow at 360px narrow viewport when isProbing is true',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final queueCtrl = ImportQueueController();
        addTearDown(queueCtrl.dispose);

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(enabled: false),
        );
        addTearDown(settingsCtrl.dispose);

        queueCtrl.enqueuePaths(
          const ['/music/narrow_viewport/01 - Probing Track.flac'],
          commonRoot: '/music',
          startProbing: true,
        );
        expect(queueCtrl.items.single.isProbing, isTrue);

        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              libraryContext: KnownLibraryContext(),
              aiSettingsController: settingsCtrl,
              onProbeTrack:
                  ({
                    required String sourcePath,
                    bool includeCoverThumbnail = true,
                  }) => Completer<TrackProbeMetadata>().future,
              onImportTrackWithOptions:
                  ({
                    required String sourcePath,
                    required ImportEmbeddedFlags flags,
                  }) async => throw UnimplementedError(),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(tester.takeException(), isNull);
        expect(
          find.textContaining('Probing container metadata (1 remaining)...'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'I #5: ImportWorkspace listens to aiSettingsController for groupByTopLevelFolder until user toggles manually',
      (tester) async {
        final queueCtrl = ImportQueueController();
        addTearDown(queueCtrl.dispose);
        final settingsCtrl = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          initialSettings: const AiAssistantSettings(
            groupByTopLevelFolder: true,
          ),
          persistToSharedPreferences: false,
        );
        addTearDown(settingsCtrl.dispose);

        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              libraryContext: KnownLibraryContext(),
              aiSettingsController: settingsCtrl,
            ),
          ),
        );
        await tester.pumpAndSettle();
        bool isGrouped() => tester
            .widget<MetadataParserView>(find.byType(MetadataParserView))
            .groupByTopLevelFolder;
        expect(isGrouped(), isTrue);

        // Controller updates -> workspace follows while user hasn't manually toggled.
        await settingsCtrl.updateSettings(
          settingsCtrl.settings.copyWith(groupByTopLevelFolder: false),
        );
        await tester.pumpAndSettle();
        expect(isGrouped(), isFalse);

        // User manually toggles back to grouped -> subsequent controller changes do not override.
        await tester.tap(
          find.byKey(const Key('metadata_parser_group_folder_switch')).first,
        );
        await tester.pumpAndSettle();
        expect(isGrouped(), isTrue);

        await settingsCtrl.updateSettings(
          settingsCtrl.settings.copyWith(groupByTopLevelFolder: false),
        );
        await tester.pumpAndSettle();
        expect(isGrouped(), isTrue);
      },
    );

    testWidgets(
      'II-D #7 & #8: manual path inspection lock preserves new input and batch import cancel reports canceled count',
      (tester) async {
        final queueCtrl = ImportQueueController();
        addTearDown(queueCtrl.dispose);
        final inspectCompleter = Completer<LocalPathKind>();
        var inspectCalls = 0;

        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              libraryContext: KnownLibraryContext(),
              onInspectPathKind: (path) {
                inspectCalls++;
                return inspectCompleter.future;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final pathInput = find
            .byKey(const Key('import_workspace_manual_path_input'))
            .first;
        await tester.enterText(pathInput, '/music/first.flac');
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('import_workspace_manual_path_add_btn')).first,
        );
        await tester.pump();
        expect(inspectCalls, 1);

        // While inspecting, typing a new path and submitting again is locked (no 2nd inspect call)
        // and completing the 1st inspection must NOT clear the newly typed path.
        await tester.enterText(pathInput, '/music/second.flac');
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('import_workspace_manual_path_add_btn')).first,
        );
        await tester.pump();
        expect(inspectCalls, 1);

        inspectCompleter.complete(LocalPathKind.file);
        await tester.pumpAndSettle();
        expect(queueCtrl.items.map((e) => e.sourcePath), ['/music/first.flac']);
        final editable = tester.widget<EditableText>(
          find.descendant(of: pathInput, matching: find.byType(EditableText)),
        );
        expect(editable.controller.text, '/music/second.flac');

        // Batch import canceled summary includes canceled count even when failed == 0.
        final queueCtrl2 = ImportQueueController();
        addTearDown(queueCtrl2.dispose);
        queueCtrl2.enqueuePaths([
          '/music/a.flac',
          '/music/b.flac',
        ], startProbing: false);
        final importCompleter = Completer<Track>();

        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl2,
              libraryContext: KnownLibraryContext(),
              onImportTrackWithOptions:
                  ({
                    required String sourcePath,
                    required ImportEmbeddedFlags flags,
                  }) {
                    if (sourcePath == '/music/a.flac') {
                      return importCompleter.future;
                    }
                    return Future.value(
                      Track(
                        id: 'trk-b',
                        title: 'B',
                        artistName: 'Artist',
                        albumTitle: 'Album',
                        durationMs: 1000,
                      ),
                    );
                  },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('import_workspace_import_approved_btn')).first,
        );
        await tester.pump();
        // Cancel while first track is importing -> second track gets marked canceled.
        await tester.tap(
          find.byKey(const Key('import_workspace_cancel_import_btn')).first,
        );
        await tester.pump();
        importCompleter.complete(
          Track(
            id: 'trk-a',
            title: 'A',
            artistName: 'Artist',
            albumTitle: 'Album',
            durationMs: 1000,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Imported 1 track (1 cancelled).'), findsOneWidget);
      },
    );

    testWidgets(
      'P1-4: enqueueing multiple folders computes longest common directory prefix and preserves folder grouping',
      (tester) async {
        tester.view.physicalSize = const Size(1360, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final queueCtrl = ImportQueueController();
        addTearDown(queueCtrl.dispose);

        queueCtrl.enqueueProbedItems([
          TrackProbeMetadata(
            sourcePath: '/music/album_a/01.flac',
            fileName: '01.flac',
            fallbackTitle: 'Track A',
            format: 'FLAC',
            sampleRate: 48000,
            bitDepth: 24,
            rawTitle: 'Track A',
            rawArtists: const ['Artist A'],
            rawAlbum: 'Album A',
          ),
        ], commonRoot: '/music/album_a');
        expect(queueCtrl.commonRoot, '/music/album_a');

        queueCtrl.enqueueProbedItems([
          TrackProbeMetadata(
            sourcePath: '/music/album_b/02.flac',
            fileName: '02.flac',
            fallbackTitle: 'Track B',
            format: 'FLAC',
            sampleRate: 48000,
            bitDepth: 24,
            rawTitle: 'Track B',
            rawArtists: const ['Artist B'],
            rawAlbum: 'Album B',
          ),
        ], commonRoot: '/music/album_b');
        expect(queueCtrl.commonRoot, '/music');

        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(queueController: queueCtrl),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('import_workspace_folder_summary')),
          findsOneWidget,
        );
        expect(find.textContaining('album_a'), findsWidgets);
        expect(find.textContaining('album_b'), findsWidgets);
      },
    );

    test(
      'P1-4: ImportQueueController commonRoot handles boundary segments, disjoint roots, and ignores duplicate enqueues',
      () {
        final ctrl = ImportQueueController();
        addTearDown(ctrl.dispose);

        // Segment-boundary-aware prefix: /music/a and /music/ab -> /music (not /music/a)
        ctrl.enqueuePaths(
          ['/music/a/01.flac'],
          commonRoot: '/music/a',
          startProbing: false,
        );
        expect(ctrl.commonRoot, '/music/a');

        // Duplicate path with different commonRoot must NOT overwrite _commonRoot
        final dupAdded = ctrl.enqueuePaths(
          ['/music/a/01.flac'],
          commonRoot: '/other/root',
          startProbing: false,
        );
        expect(dupAdded, isEmpty);
        expect(ctrl.commonRoot, '/music/a');

        // Duplicate via enqueueProbedItems must NOT overwrite _commonRoot
        ctrl.enqueueProbedItems([
          TrackProbeMetadata(
            sourcePath: '/music/a/01.flac',
            fileName: '01.flac',
            fallbackTitle: '01',
          ),
        ], commonRoot: '/other/probed_root');
        expect(ctrl.commonRoot, '/music/a');

        // Boundary-aware LCP with /music/ab -> /music
        ctrl.enqueuePaths(
          ['/music/ab/02.flac'],
          commonRoot: '/music/ab',
          startProbing: false,
        );
        expect(ctrl.commonRoot, '/music');

        // Disjoint roots sharing only '/' -> null
        ctrl.enqueuePaths(
          ['/audio/c/03.flac'],
          commonRoot: '/audio/c',
          startProbing: false,
        );
        expect(ctrl.commonRoot, isNull);

        // Windows drive paths with different drives -> null
        final winCtrl = ImportQueueController();
        addTearDown(winCtrl.dispose);
        winCtrl.enqueuePaths(
          [r'C:\Music\AlbumA\01.flac'],
          commonRoot: r'C:\Music\AlbumA',
          startProbing: false,
        );
        winCtrl.enqueuePaths(
          [r'C:\Music\AlbumB\02.flac'],
          commonRoot: r'C:\Music\AlbumB',
          startProbing: false,
        );
        expect(winCtrl.commonRoot, 'C:/Music');

        winCtrl.enqueuePaths(
          [r'D:\Music\AlbumC\03.flac'],
          commonRoot: r'D:\Music\AlbumC',
          startProbing: false,
        );
        expect(winCtrl.commonRoot, isNull);
      },
    );

    testWidgets(
      'P1-5a: swapping queueController while probe is in flight discards stale write-back, clears in-flight marker, and does not corrupt new controller',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final ctrlA = ImportQueueController();
        final ctrlB = ImportQueueController();
        addTearDown(ctrlA.dispose);
        addTearDown(ctrlB.dispose);

        ctrlA.enqueuePaths(['/music/shared.flac'], startProbing: true);
        ctrlB.enqueuePaths(['/music/shared.flac'], startProbing: false);

        final probeCompleter = Completer<TrackProbeMetadata>();

        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: ctrlA,
              onProbeTrack:
                  ({
                    required String sourcePath,
                    bool includeCoverThumbnail = false,
                  }) => probeCompleter.future,
            ),
          ),
        );
        await tester.pump();

        // Swap to ctrlB while probe for ctrlA is still in flight
        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: ctrlB,
              onProbeTrack:
                  ({
                    required String sourcePath,
                    bool includeCoverThumbnail = false,
                  }) => probeCompleter.future,
            ),
          ),
        );
        await tester.pump();

        // Complete the in-flight probe
        probeCompleter.complete(
          TrackProbeMetadata(
            sourcePath: '/music/shared.flac',
            fileName: 'shared.flac',
            fallbackTitle: 'Probed For A',
            format: 'FLAC',
            sampleRate: 48000,
            bitDepth: 24,
            rawTitle: 'Probed For A',
          ),
        );
        await tester.pumpAndSettle();

        // Stale probe from swapped-out controller is discarded and in-flight marker cleared;
        // new controller was not corrupted
        expect(ctrlA.isProbeInFlight('/music/shared.flac'), isFalse);
        expect(ctrlA.items.single.isProbing, isTrue);
        expect(ctrlA.items.single.probe, isNull);
        expect(ctrlA.items.single.probeError, isNull);
        expect(ctrlB.items.single.probe, isNull);
        expect(ctrlB.items.single.probeError, isNull);
      },
    );

    testWidgets(
      'P1-5b: setting onProbeTrack to null mid-batch discards stale write-back cleanly without TypeError, and restoring it re-probes with fresh results across remaining items',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final queueCtrl = ImportQueueController();
        addTearDown(queueCtrl.dispose);

        queueCtrl.enqueuePaths([
          '/music/batch/01.flac',
          '/music/batch/02.flac',
          '/music/batch/03.flac',
        ], startProbing: true);

        final firstProbeCompleter = Completer<TrackProbeMetadata>();
        final probedPaths = <String>[];
        var track01Calls = 0;

        Future<TrackProbeMetadata> probeCallback({
          required String sourcePath,
          bool includeCoverThumbnail = false,
        }) {
          probedPaths.add(sourcePath);
          if (sourcePath == '/music/batch/01.flac') {
            track01Calls++;
            if (track01Calls == 1) {
              return firstProbeCompleter.future;
            }
            return Future.value(
              TrackProbeMetadata(
                sourcePath: sourcePath,
                fileName: '01.flac',
                fallbackTitle: 'Fresh Track 01',
                format: 'FLAC',
                sampleRate: 44100,
                bitDepth: 16,
                rawTitle: 'Fresh Track 01',
              ),
            );
          }
          if (sourcePath == '/music/batch/02.flac') {
            return Future.value(
              TrackProbeMetadata(
                sourcePath: sourcePath,
                fileName: '02.flac',
                fallbackTitle: 'Track 2',
                format: 'FLAC',
                sampleRate: 44100,
                bitDepth: 16,
                rawTitle: 'Track 2',
              ),
            );
          }
          return Future.value(
            TrackProbeMetadata(
              sourcePath: sourcePath,
              fileName: '03.flac',
              fallbackTitle: 'Track 3',
              format: 'FLAC',
              sampleRate: 44100,
              bitDepth: 16,
              rawTitle: 'Track 3',
            ),
          );
        }

        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              onProbeTrack: probeCallback,
            ),
          ),
        );
        await tester.pump();
        expect(probedPaths, ['/music/batch/01.flac']);

        // Remove onProbeTrack while first probe is still in flight
        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              onProbeTrack: null,
            ),
          ),
        );
        await tester.pump();

        // Complete stale first probe -> must NOT fail with TypeError or write stale result
        firstProbeCompleter.complete(
          TrackProbeMetadata(
            sourcePath: '/music/batch/01.flac',
            fileName: '01.flac',
            fallbackTitle: 'Stale Track 01',
            format: 'FLAC',
            sampleRate: 44100,
            bitDepth: 16,
            rawTitle: 'Stale Track 01',
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Stale probe completion after detaching onProbeTrack is discarded cleanly without TypeError
        expect(queueCtrl.isProbeInFlight('/music/batch/01.flac'), isFalse);
        expect(queueCtrl.items[0].isProbing, isTrue);
        expect(queueCtrl.items[0].probe, isNull);
        expect(queueCtrl.items[0].probeError, isNull);
        expect(queueCtrl.items[1].isProbing, isTrue);
        expect(queueCtrl.items[1].probe, isNull);
        expect(queueCtrl.items[1].probeError, isNull);
        expect(queueCtrl.items[2].isProbing, isTrue);
        expect(queueCtrl.items[2].probe, isNull);
        expect(queueCtrl.items[2].probeError, isNull);

        // Restore onProbeTrack from null to non-null -> probing resumes cleanly with fresh results
        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              onProbeTrack: probeCallback,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(probedPaths, [
          '/music/batch/01.flac',
          '/music/batch/01.flac',
          '/music/batch/02.flac',
          '/music/batch/03.flac',
        ]);
        expect(queueCtrl.items[0].isProbing, isFalse);
        expect(queueCtrl.items[0].probe?.rawTitle, 'Fresh Track 01');
        expect(queueCtrl.items[0].probeError, isNull);
        expect(queueCtrl.items[1].isProbing, isFalse);
        expect(queueCtrl.items[1].probe?.rawTitle, 'Track 2');
        expect(queueCtrl.items[1].probeError, isNull);
        expect(queueCtrl.items[2].isProbing, isFalse);
        expect(queueCtrl.items[2].probe?.rawTitle, 'Track 3');
        expect(queueCtrl.items[2].probeError, isNull);
      },
    );
    testWidgets(
      'Audit HIGH #1a: unmounting and remounting ImportWorkspace with pending probe avoids concurrent duplicate dispatch, discards stale write-back, and re-probes cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final queueCtrl = ImportQueueController();
        addTearDown(queueCtrl.dispose);

        queueCtrl.enqueuePaths(['/music/pending/01.flac'], startProbing: true);

        final staleCompleter = Completer<TrackProbeMetadata>();
        final freshCompleter = Completer<TrackProbeMetadata>();
        final probeCounts = <String, int>{};

        Future<TrackProbeMetadata> probeCallback({
          required String sourcePath,
          bool includeCoverThumbnail = false,
        }) {
          final count = (probeCounts[sourcePath] ?? 0) + 1;
          probeCounts[sourcePath] = count;
          return count == 1 ? staleCompleter.future : freshCompleter.future;
        }

        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              onProbeTrack: probeCallback,
            ),
          ),
        );
        await tester.pump();

        expect(probeCounts['/music/pending/01.flac'], 1);
        expect(queueCtrl.isProbeInFlight('/music/pending/01.flac'), isTrue);

        // Unmount ImportWorkspace while probe is still pending
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        // Remount ImportWorkspace with the same queueController
        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              onProbeTrack: probeCallback,
            ),
          ),
        );
        await tester.pump();

        // Must NOT dispatch a concurrent duplicate probeTrack while first probe is still in-flight
        expect(probeCounts['/music/pending/01.flac'], 1);

        // Complete the stale unmounted probe: write-back is discarded and in-flight clears,
        // allowing the remounted workspace to dispatch a fresh probe.
        staleCompleter.complete(
          TrackProbeMetadata(
            sourcePath: '/music/pending/01.flac',
            fileName: '01.flac',
            fallbackTitle: '01',
            rawTitle: 'Stale Track',
            rawArtist: 'Stale Artist',
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(probeCounts['/music/pending/01.flac'], 2);
        expect(queueCtrl.isProbeInFlight('/music/pending/01.flac'), isTrue);
        expect(queueCtrl.items.single.probe, isNull);

        // Complete the fresh probe and verify it populates the item cleanly
        freshCompleter.complete(
          TrackProbeMetadata(
            sourcePath: '/music/pending/01.flac',
            fileName: '01.flac',
            fallbackTitle: '01',
            rawTitle: 'Fresh Track',
            rawArtist: 'Artist A',
          ),
        );
        await tester.pumpAndSettle();

        expect(probeCounts['/music/pending/01.flac'], 2);
        expect(queueCtrl.isProbeInFlight('/music/pending/01.flac'), isFalse);
        expect(queueCtrl.items.single.isProbing, isFalse);
        expect(queueCtrl.items.single.probe?.rawTitle, 'Fresh Track');
      },
    );

    testWidgets(
      'H4: stale in-flight probe completion after removeItem + re-enqueue is ignored and fresh probe populates item',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final queueCtrl = ImportQueueController();
        addTearDown(queueCtrl.dispose);

        const path = '/music/race/01.flac';
        queueCtrl.enqueuePaths([path], startProbing: true);

        final firstCompleter = Completer<TrackProbeMetadata>();
        final secondCompleter = Completer<TrackProbeMetadata>();
        var probeCallCount = 0;

        Future<TrackProbeMetadata> probeCallback({
          required String sourcePath,
          bool includeCoverThumbnail = false,
        }) {
          probeCallCount++;
          return probeCallCount == 1
              ? firstCompleter.future
              : secondCompleter.future;
        }

        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              onProbeTrack: probeCallback,
            ),
          ),
        );
        await tester.pump();
        expect(probeCallCount, 1);
        expect(queueCtrl.isProbeInFlight(path), isTrue);

        // Remove item while first probe is still pending, then re-enqueue same path
        queueCtrl.removeItem(path);
        expect(queueCtrl.isProbeInFlight(path), isFalse);
        queueCtrl.enqueuePaths([path], startProbing: true);
        await tester.pump();

        // Complete the stale first probe -> must be ignored, and second probe starts
        firstCompleter.complete(
          TrackProbeMetadata(
            sourcePath: path,
            fileName: '01.flac',
            fallbackTitle: 'Stale',
            rawTitle: 'Stale Probe 1',
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(probeCallCount, 2);
        expect(queueCtrl.items.single.isProbing, isTrue);
        expect(queueCtrl.items.single.probe, isNull);
        expect(queueCtrl.isProbeInFlight(path), isTrue);

        // Complete the fresh second probe -> item receives fresh metadata
        secondCompleter.complete(
          TrackProbeMetadata(
            sourcePath: path,
            fileName: '01.flac',
            fallbackTitle: 'Fresh',
            rawTitle: 'Fresh Probe 2',
          ),
        );
        await tester.pumpAndSettle();

        expect(queueCtrl.isProbeInFlight(path), isFalse);
        expect(queueCtrl.items.single.isProbing, isFalse);
        expect(queueCtrl.items.single.probe?.rawTitle, 'Fresh Probe 2');
        expect(queueCtrl.items.single.probeError, isNull);
      },
    );

    testWidgets(
      'M6: top-bar controls are disabled during active AI parsing and during active import',
      (tester) async {
        tester.view.physicalSize = const Size(1360, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final queueCtrl = ImportQueueController();
        addTearDown(queueCtrl.dispose);

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
          ),
        );
        addTearDown(settingsCtrl.dispose);

        queueCtrl.enqueueProbedItems([
          TrackProbeMetadata(
            sourcePath: '/music/done.flac',
            fileName: 'done.flac',
            fallbackTitle: 'Done',
            rawTitle: 'Done',
            rawArtist: 'Artist A',
            rawAlbum: 'Album A',
          ),
          TrackProbeMetadata(
            sourcePath: '/music/ambiguous.flac',
            fileName: 'ambiguous.flac',
            fallbackTitle: 'Ambiguous',
            rawTitle: 'Track 01 (feat. Guest)',
            rawArtist: 'Artist A; Guest',
            rawArtists: const ['Artist A; Guest'],
            rawAlbum: 'Album A',
          ),
        ], commonRoot: '/music');
        queueCtrl.setItemStatus('/music/done.flac', ImportItemStatus.imported);

        final parseCompleter = Completer<List<ParsedMetadataProposal>>();
        final importCompleter = Completer<Track>();
        var pickFilesCalls = 0;
        var pickDirCalls = 0;
        var inspectCalls = 0;

        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              aiSettingsController: settingsCtrl,
              onPickFilesWithStatus: () async {
                pickFilesCalls++;
                return (pickerAvailable: true, paths: const <String>[]);
              },
              onPickDirectoryWithStatus: () async {
                pickDirCalls++;
                return (pickerAvailable: true, path: null);
              },
              onInspectPathKind: (path) async {
                inspectCalls++;
                return LocalPathKind.file;
              },
              customParserExecutor: (batch, ct) => parseCompleter.future,
              onImportTrackWithOptions:
                  ({
                    required String sourcePath,
                    required ImportEmbeddedFlags flags,
                  }) => importCompleter.future,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Enter text in manual path field before parsing starts
        await tester.enterText(
          find.byKey(const Key('import_workspace_manual_path_input')).first,
          '/music/extra.flac',
        );
        await tester.pump();

        // Start AI parse -> _isParsing becomes true
        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pump();

        // Tapping top-bar controls while parsing must be no-ops
        await tester.tap(
          find.byKey(const Key('import_workspace_add_files_btn')).first,
          warnIfMissed: false,
        );
        await tester.tap(
          find.byKey(const Key('import_workspace_add_folder_btn')).first,
          warnIfMissed: false,
        );
        await tester.tap(
          find.byKey(const Key('import_workspace_manual_path_add_btn')).first,
          warnIfMissed: false,
        );
        await tester.tap(
          find.byKey(const Key('import_workspace_clear_completed_btn')).first,
          warnIfMissed: false,
        );
        await tester.tap(
          find.byKey(const Key('import_workspace_clear_all_btn')).first,
          warnIfMissed: false,
        );
        await tester.tap(
          find.byKey(const Key('metadata_parser_group_folder_switch')).first,
          warnIfMissed: false,
        );
        await tester.pump();

        expect(pickFilesCalls, 0);
        expect(pickDirCalls, 0);
        expect(inspectCalls, 0);
        expect(queueCtrl.importedCount, 1);
        expect(queueCtrl.items.length, 2);
        expect(
          tester
              .widget<MetadataParserView>(find.byType(MetadataParserView))
              .groupByTopLevelFolder,
          isTrue,
        );
        final manualInputDuringParse = tester.widget<ShadInput>(
          find.descendant(
            of: find
                .byKey(const Key('import_workspace_manual_path_input'))
                .first,
            matching: find.byType(ShadInput),
          ),
        );
        expect(manualInputDuringParse.enabled, isFalse);

        // Complete AI parse -> controls unlock
        parseCompleter.complete(const []);
        await tester.pumpAndSettle();

        // Start batch import -> _isImporting becomes true
        await tester.tap(
          find.byKey(const Key('import_workspace_import_approved_btn')).first,
        );
        await tester.pump();

        // Group switch and Clear Queue must also be locked during active import
        await tester.tap(
          find.byKey(const Key('import_workspace_clear_all_btn')).first,
          warnIfMissed: false,
        );
        await tester.tap(
          find.byKey(const Key('metadata_parser_group_folder_switch')).first,
          warnIfMissed: false,
        );
        await tester.pump();
        expect(queueCtrl.items.length, 2);
        expect(
          tester
              .widget<MetadataParserView>(find.byType(MetadataParserView))
              .groupByTopLevelFolder,
          isTrue,
        );

        // Finish import cleanly
        importCompleter.complete(
          const Track(
            id: 'trk-done',
            title: 'Ambiguous',
            artistName: 'Artist A',
            albumTitle: 'Album A',
            durationMs: 1000,
          ),
        );
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'H4: already-imported track is locked and excluded from paid AI parsing when new track is staged',
      (tester) async {
        tester.view.physicalSize = const Size(1360, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final queueCtrl = ImportQueueController();
        addTearDown(queueCtrl.dispose);

        final settingsCtrl = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
          ),
        );
        addTearDown(settingsCtrl.dispose);

        const trackAPath = '/music/album_a/01 - Track A.flac';
        const trackBPath = '/music/album_b/02 - Track B.flac';

        queueCtrl.enqueueProbedItems([
          TrackProbeMetadata(
            sourcePath: trackAPath,
            fileName: '01 - Track A.flac',
            fallbackTitle: 'Track A',
            format: 'FLAC',
            sampleRate: 48000,
            bitDepth: 24,
            rawTitle: '01 - Track A',
            rawArtist: 'Artist A feat. Guest A',
            rawArtists: const ['Artist A feat. Guest A'],
            rawAlbum: 'Album A',
          ),
        ], commonRoot: '/music');

        final parsedItemIds = <String>[];

        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              aiSettingsController: settingsCtrl,
              customParserExecutor: (batch, ct) async {
                parsedItemIds.addAll(batch.map((e) => e.itemId));
                return [
                  for (final item in batch)
                    ParsedMetadataProposal(
                      itemId: item.itemId,
                      title: 'Parsed ${item.rawTitle}',
                      album: item.rawAlbum,
                      artists: const [
                        ProposedArtistCredit(
                          name: 'Normalized Artist',
                          role: ArtistCreditRole.main,
                        ),
                      ],
                    ),
                ];
              },
              onImportTrackWithOptions:
                  ({
                    required String sourcePath,
                    required ImportEmbeddedFlags flags,
                  }) async => Track(
                    id: 'tr_$sourcePath',
                    title: flags.titleOverride ?? 'Track',
                    artistName: 'Artist',
                    albumTitle: 'Album',
                    durationMs: 180000,
                    format: 'FLAC',
                    sampleRate: 48000,
                    bitDepth: 24,
                    pcmHash: 'hash_$sourcePath',
                  ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Complete importing Track A
        await tester.tap(
          find.byKey(const Key('import_workspace_import_approved_btn')).first,
        );
        await tester.pumpAndSettle();
        expect(queueCtrl.items.single.status, ImportItemStatus.imported);

        // 2. Stage Track B without clearing completed items
        queueCtrl.enqueueProbedItems([
          TrackProbeMetadata(
            sourcePath: trackBPath,
            fileName: '02 - Track B.flac',
            fallbackTitle: 'Track B',
            format: 'FLAC',
            sampleRate: 48000,
            bitDepth: 24,
            rawTitle: '02 - Track B',
            rawArtist: 'Artist B feat. Guest B',
            rawArtists: const ['Artist B feat. Guest B'],
            rawAlbum: 'Album B',
          ),
        ], commonRoot: '/music');
        await tester.pumpAndSettle();

        // Track A's inputs and approval checkbox must be disabled
        final trackATitleInput = tester.widget<LyraInput>(
          find.byKey(const Key('metadata_title_input_$trackAPath')).first,
        );
        expect(trackATitleInput.enabled, isFalse);

        final trackACheckbox = tester.widget<ShadCheckbox>(
          find.byKey(const Key('metadata_approve_checkbox_$trackAPath')).last,
        );
        expect(trackACheckbox.enabled, isFalse);

        // Track B's inputs and approval checkbox must remain enabled
        final trackBTitleInput = tester.widget<LyraInput>(
          find.byKey(const Key('metadata_title_input_$trackBPath')).first,
        );
        expect(trackBTitleInput.enabled, isTrue);

        final trackBCheckbox = tester.widget<ShadCheckbox>(
          find.byKey(const Key('metadata_approve_checkbox_$trackBPath')).last,
        );
        expect(trackBCheckbox.enabled, isTrue);

        // 3. Click Parse with AI -> customParserExecutor receives ONLY Track B
        await tester.tap(
          find.byKey(const Key('metadata_parser_run_ai_button')).first,
        );
        await tester.pumpAndSettle();

        expect(parsedItemIds, equals([trackBPath]));
      },
    );

    testWidgets(
      'M7: remounting ImportWorkspace while import is in flight keeps Import Approved disabled and blocks duplicate import',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final queueCtrl = ImportQueueController();
        addTearDown(queueCtrl.dispose);

        queueCtrl.enqueueProbedItems([
          TrackProbeMetadata(
            sourcePath: '/music/album/01.flac',
            fileName: '01.flac',
            fallbackTitle: 'Track 1',
            rawTitle: 'Track 1',
            rawArtists: const ['Artist 1'],
          ),
          TrackProbeMetadata(
            sourcePath: '/music/album/02.flac',
            fileName: '02.flac',
            fallbackTitle: 'Track 2',
            rawTitle: 'Track 2',
            rawArtists: const ['Artist 2'],
          ),
        ]);

        final firstImportCompleter = Completer<Track>();
        final importCalls = <String>[];

        Future<Track> handleImport({
          required String sourcePath,
          required ImportEmbeddedFlags flags,
        }) {
          importCalls.add(sourcePath);
          return firstImportCompleter.future;
        }

        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              onImportTrackWithOptions: handleImport,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Start import -> Track 1 is in flight
        await tester.tap(
          find.byKey(const Key('import_workspace_import_approved_btn')).first,
        );
        await tester.pump();
        expect(importCalls, equals(['/music/album/01.flac']));
        expect(queueCtrl.isImporting, isTrue);

        // Unmount ImportWorkspace while Track 1 is still in flight
        await tester.pumpWidget(
          _wrap(width: null, height: null, child: const SizedBox.shrink()),
        );
        await tester.pump();

        // Remount ImportWorkspace with the same ImportQueueController
        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              onImportTrackWithOptions: handleImport,
            ),
          ),
        );
        await tester.pump();

        // Import Approved must remain disabled and cannot trigger a duplicate import
        final importBtn = tester.widget<LyraButton>(
          find.byKey(const Key('import_workspace_import_approved_btn')).first,
        );
        expect(importBtn.onPressed, isNull);

        await tester.tap(
          find.byKey(const Key('import_workspace_import_approved_btn')).first,
          warnIfMissed: false,
        );
        await tester.pump();
        expect(importCalls, equals(['/music/album/01.flac']));

        // Complete the in-flight import cleanly
        firstImportCompleter.complete(
          const Track(
            id: 'tr_1',
            title: 'Track 1',
            artistName: 'Artist 1',
            albumTitle: 'Album',
            durationMs: 1000,
            format: 'FLAC',
            sampleRate: 44100,
            bitDepth: 16,
            pcmHash: 'h1',
          ),
        );
        await tester.pumpAndSettle();
        expect(queueCtrl.isImporting, isFalse);
      },
    );

    test(
      'Wave 2A #1 & #5: ImportQueueController O(1) index stays consistent and markProbeStarted/clearProbeInFlight notify listeners',
      () {
        final ctrl = ImportQueueController();
        addTearDown(ctrl.dispose);

        var notifyCount = 0;
        ctrl.addListener(() => notifyCount++);

        ctrl.enqueuePaths(const ['/m/a.flac', '/m/b.flac', '/m/c.flac']);
        expect(ctrl.items.length, 3);

        // markProbeStarted notifies listeners immediately so hasActiveWork flips true
        final beforeMark = notifyCount;
        final tokA = ctrl.markProbeStarted('/m/a.flac');
        expect(ctrl.hasActiveWork, isTrue);
        expect(notifyCount, greaterThan(beforeMark));

        // clearProbeInFlight notifies listeners when removing an in-flight probe
        final beforeClear = notifyCount;
        ctrl.clearProbeInFlight('/m/a.flac', probeToken: tokA);
        expect(ctrl.hasActiveWork, isFalse);
        expect(notifyCount, greaterThan(beforeClear));

        // Remove middle item and verify O(1) index updates for remaining items
        ctrl.removeItem('/m/b.flac');
        expect(ctrl.items.map((e) => e.sourcePath), ['/m/a.flac', '/m/c.flac']);
        ctrl.setItemStatus('/m/c.flac', ImportItemStatus.imported);
        expect(ctrl.items.last.status, ImportItemStatus.imported);
        ctrl.clearCompleted();
        expect(ctrl.items.map((e) => e.sourcePath), ['/m/a.flac']);
        ctrl.setProbeError('/m/a.flac', 'bad header');
        expect(ctrl.items.single.probeError, 'bad header');
        ctrl.retryProbe('/m/a.flac');
        expect(ctrl.items.single.probeError, isNull);
        expect(ctrl.items.single.isProbing, isTrue);
      },
    );

    testWidgets(
      'Wave 2A #2: endImportRun stays active until onBatchComplete finishes and surfaces reload errors',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final queueCtrl = ImportQueueController();
        addTearDown(queueCtrl.dispose);
        queueCtrl.enqueueProbedItems([
          TrackProbeMetadata(
            sourcePath: '/music/a/01.flac',
            fileName: '01.flac',
            fallbackTitle: 'Track 1',
            rawTitle: 'Track 1',
            rawArtists: const ['Artist 1'],
          ),
        ]);

        final reloadCompleter = Completer<void>();
        bool? wasImportingDuringReload;

        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              onImportTrackWithOptions:
                  ({
                    required String sourcePath,
                    required ImportEmbeddedFlags flags,
                  }) async => const Track(
                    id: 'tr_1',
                    title: 'Track 1',
                    artistName: 'Artist 1',
                    albumTitle: 'Album',
                    durationMs: 1000,
                    format: 'FLAC',
                    sampleRate: 44100,
                    bitDepth: 16,
                    pcmHash: 'h1',
                  ),
              onBatchComplete: (count) async {
                wasImportingDuringReload = queueCtrl.isImporting;
                await reloadCompleter.future;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('import_workspace_import_approved_btn')).first,
        );
        await tester.pump();

        // Import run must still be active while onBatchComplete is awaiting
        expect(wasImportingDuringReload, isTrue);
        expect(queueCtrl.isImporting, isTrue);

        // Fail catalog reload -> error must be surfaced and isImporting cleared
        reloadCompleter.completeError(Exception('Catalog DB busy'));
        await tester.pumpAndSettle();

        expect(queueCtrl.isImporting, isFalse);
        expect(find.textContaining('Catalog DB busy'), findsOneWidget);
      },
    );

    testWidgets(
      'Wave 2A #3: Clear Queue, per-item Remove, probe-failed Retry/Remove, and +N more failed',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final queueCtrl = ImportQueueController();
        addTearDown(queueCtrl.dispose);

        var probeAttempts = 0;
        queueCtrl.enqueuePaths(const ['/music/bad.flac', '/music/bad2.flac']);
        queueCtrl.setProbeError('/music/bad.flac', 'Corrupt header');
        queueCtrl.setProbeError('/music/bad2.flac', 'Truncated file');

        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              onProbeTrack:
                  ({
                    required String sourcePath,
                    bool includeCoverThumbnail = false,
                  }) async {
                    probeAttempts++;
                    return TrackProbeMetadata(
                      sourcePath: sourcePath,
                      fileName: 'bad.flac',
                      fallbackTitle: 'Recovered',
                      rawTitle: 'Recovered',
                      rawArtists: const ['Artist'],
                    );
                  },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Retry bad.flac -> succeeds and moves into diff list
        await tester.tap(
          find
              .byKey(const Key('import_workspace_retry_probe_/music/bad.flac'))
              .first,
        );
        await tester.pumpAndSettle();
        expect(probeAttempts, 1);
        expect(
          find.byKey(const Key('metadata_diff_row_/music/bad.flac')),
          findsOneWidget,
        );

        // Remove bad2.flac from probe error row
        await tester.tap(
          find
              .byKey(
                const Key('import_workspace_remove_probe_/music/bad2.flac'),
              )
              .first,
        );
        await tester.pumpAndSettle();
        expect(queueCtrl.items.length, 1);

        // Per-item Remove button in MetadataParserView removes bad.flac
        await tester.tap(
          find.byKey(const Key('metadata_remove_row_/music/bad.flac')).first,
        );
        await tester.pumpAndSettle();
        expect(queueCtrl.items, isEmpty);

        // Enqueue 5 failed import items -> renders '+2 more failed'
        queueCtrl.enqueueProbedItems([
          for (var i = 1; i <= 5; i++)
            TrackProbeMetadata(
              sourcePath: '/music/f$i.flac',
              fileName: 'f$i.flac',
              fallbackTitle: 'F$i',
              rawTitle: 'F$i',
              rawArtists: const ['A'],
            ),
        ]);
        for (var i = 1; i <= 5; i++) {
          queueCtrl.setItemStatus(
            '/music/f$i.flac',
            ImportItemStatus.failed,
            importError: 'Disk full $i',
          );
        }
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('import_workspace_failed_more_count')),
          findsOneWidget,
        );
        expect(find.text('+2 more failed'), findsOneWidget);

        // Clear Queue button clears everything
        await tester.tap(
          find.byKey(const Key('import_workspace_clear_all_btn')).first,
        );
        await tester.pumpAndSettle();
        expect(queueCtrl.items, isEmpty);
      },
    );

    testWidgets(
      'Wave 2A #5: importEmbeddedTitle=false is not bypassed when another field changes, and remount preserves progress & Cancel',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final queueCtrl = ImportQueueController();
        addTearDown(queueCtrl.dispose);
        queueCtrl.enqueueProbedItems([
          TrackProbeMetadata(
            sourcePath: '/music/a/01.flac',
            fileName: '01.flac',
            fallbackTitle: 'Orig Title',
            rawTitle: 'Orig Title',
            rawAlbum: 'Orig Album',
            rawArtists: const ['Orig Artist'],
          ),
          TrackProbeMetadata(
            sourcePath: '/music/a/02.flac',
            fileName: '02.flac',
            fallbackTitle: 'Track 2',
            rawTitle: 'Track 2',
            rawArtists: const ['Artist 2'],
          ),
        ]);
        // Disable embedded title & artist on track 1
        queueCtrl.items.first.flags = const ImportEmbeddedFlags(
          importEmbeddedTitle: false,
          importEmbeddedArtist: false,
          importEmbeddedAlbum: true,
        );

        final capturedFlags = <String, ImportEmbeddedFlags>{};
        final firstCompleter = Completer<Track>();

        Future<Track> handleImport({
          required String sourcePath,
          required ImportEmbeddedFlags flags,
        }) {
          capturedFlags[sourcePath] = flags;
          if (sourcePath == '/music/a/01.flac') {
            return firstCompleter.future;
          }
          return Future.value(
            const Track(
              id: 'tr_2',
              title: 'Track 2',
              artistName: 'Artist 2',
              albumTitle: 'Album',
              durationMs: 1000,
              format: 'FLAC',
              sampleRate: 44100,
              bitDepth: 16,
              pcmHash: 'h2',
            ),
          );
        }

        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              onImportTrackWithOptions: handleImport,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Edit ONLY Album on track 1 (Title and Artist unchanged)
        await tester.enterText(
          find.byKey(const Key('metadata_album_input_/music/a/01.flac')),
          'Edited Album',
        );
        await tester.pump();

        // Start import
        await tester.tap(
          find.byKey(const Key('import_workspace_import_approved_btn')).first,
        );
        await tester.pump();

        // Verify track 1 flags: albumOverride set, titleOverride & artistsOverride MUST be null
        final f1 = capturedFlags['/music/a/01.flac']!;
        expect(f1.importEmbeddedTitle, isFalse);
        expect(f1.titleOverride, isNull);
        expect(f1.importEmbeddedArtist, isFalse);
        expect(f1.artistsOverride, isNull);
        expect(f1.albumOverride, 'Edited Album');

        // Unmount & remount mid-import -> progress and Cancel button preserved on controller
        await tester.pumpWidget(
          _wrap(width: null, height: null, child: const SizedBox.shrink()),
        );
        await tester.pump();
        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              onImportTrackWithOptions: handleImport,
            ),
          ),
        );
        await tester.pump();

        expect(find.text('Importing 0 / 2...'), findsOneWidget);
        expect(
          find.byKey(const Key('import_workspace_cancel_import_btn')).first,
          findsOneWidget,
        );

        // Tap Cancel on remounted widget -> track 2 gets canceled
        await tester.tap(
          find.byKey(const Key('import_workspace_cancel_import_btn')).first,
        );
        await tester.pump();
        firstCompleter.complete(
          const Track(
            id: 'tr_1',
            title: 'Orig Title',
            artistName: 'Orig Artist',
            albumTitle: 'Edited Album',
            durationMs: 1000,
            format: 'FLAC',
            sampleRate: 44100,
            bitDepth: 16,
            pcmHash: 'h1',
          ),
        );
        await tester.pumpAndSettle();

        expect(queueCtrl.items[0].status, ImportItemStatus.imported);
        expect(queueCtrl.items[1].status, ImportItemStatus.canceled);
      },
    );

    testWidgets(
      'Lifecycle #1: updating libraryContext in didUpdateWidget defers approval stats update without build-phase FlutterError',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final queueCtrl = ImportQueueController();
        addTearDown(queueCtrl.dispose);
        queueCtrl.enqueueProbedItems([
          TrackProbeMetadata(
            sourcePath: '/music/a/01.flac',
            fileName: '01.flac',
            fallbackTitle: 'Say It',
            rawTitle: 'Say It',
            rawArtists: const ['Yorushika'],
          ),
        ]);

        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              libraryContext: KnownLibraryContext.empty,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('import_workspace_new_artists_count')),
          findsOneWidget,
        );
        expect(find.text('1 new artist'), findsOneWidget);

        // Update libraryContext so Yorushika is now known -> stats change from 1 to 0 new artists.
        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(
              queueController: queueCtrl,
              libraryContext: KnownLibraryContext(artistNames: ['Yorushika']),
            ),
          ),
        );
        expect(tester.takeException(), isNull);

        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('0 new artists'), findsOneWidget);
      },
    );

    testWidgets(
      'Wave 1D #4: ImportWorkspace syncs _isParsing when queueController swaps in didUpdateWidget',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final ctrlIdle = ImportQueueController();
        final ctrlParsing = ImportQueueController()..setParsing(true);
        addTearDown(() {
          ctrlIdle.dispose();
          ctrlParsing.dispose();
        });

        ctrlIdle.enqueueProbedItems([
          TrackProbeMetadata(
            sourcePath: '/music/a/01.flac',
            fileName: '01.flac',
            fallbackTitle: 'Track 1',
            rawTitle: 'Track 1',
            rawArtists: const ['Artist 1'],
          ),
        ]);
        ctrlParsing.enqueueProbedItems([
          TrackProbeMetadata(
            sourcePath: '/music/b/02.flac',
            fileName: '02.flac',
            fallbackTitle: 'Track 2',
            rawTitle: 'Track 2',
            rawArtists: const ['Artist 2'],
          ),
        ]);

        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(queueController: ctrlIdle),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<LyraButton>(
                find.byKey(const Key('import_workspace_clear_all_btn')).first,
              )
              .onPressed,
          isNotNull,
        );

        // Swap to a queueController that is already parsing -> controls lock immediately
        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(queueController: ctrlParsing),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<LyraButton>(
                find.byKey(const Key('import_workspace_clear_all_btn')).first,
              )
              .onPressed,
          isNull,
        );

        // Swap back to idle controller -> controls unlock
        await tester.pumpWidget(
          _wrap(
            width: null,
            height: null,
            child: ImportWorkspace(queueController: ctrlIdle),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<LyraButton>(
                find.byKey(const Key('import_workspace_clear_all_btn')).first,
              )
              .onPressed,
          isNotNull,
        );
      },
    );
  });
}
