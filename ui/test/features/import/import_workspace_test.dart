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

class _TestAppHost extends StatefulWidget {
  final Widget child;
  final double width;
  final double height;
  final double textScale;
  final ThemeMode themeMode;

  const _TestAppHost({
    required this.child,
    required this.width,
    required this.height,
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

    return ShadApp(
      debugShowCheckedModeBanner: false,
      home: MediaQuery(
        data: MediaQueryData(
          size: Size(widget.width, widget.height),
          textScaler: TextScaler.linear(widget.textScale),
        ),
        child: ShadTheme(
          data: shadTheme,
          child: LyraDesignSystemScope(
            factory: const ShadcnFactory(),
            tokens: tokens,
            themeModeNotifier: _themeModeNotifier,
            child: Scaffold(
              body: SizedBox(
                width: widget.width,
                height: widget.height,
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Widget _wrap({
  required Widget child,
  double width = 960.0,
  double height = 720.0,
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

        final nonEmptyInfo = tester
            .widget<Text>(
              find.byKey(const Key('import_workspace_info_message')),
            )
            .data!;
        expect(nonEmptyInfo, contains('$kDefaultMaxSubfolderDepth'));
        expect(nonEmptyInfo, contains('2 unreadable subfolders skipped'));

        // 2. Empty scan with truncation/skipped directories.
        scanResult = const DirectoryScanResult(
          audioPaths: <String>[],
          hitDepthLimit: true,
          skippedDirectoryCount: 1,
        );
        await tester.tap(_findLyraBtn('import_workspace_add_folder_btn'));
        await tester.pump();
        await tester.pump();

        final emptyInfo = tester
            .widget<Text>(
              find.byKey(const Key('import_workspace_info_message')),
            )
            .data!;
        expect(emptyInfo, contains('No supported audio files found'));
        expect(emptyInfo, contains('$kDefaultMaxSubfolderDepth'));
        expect(emptyInfo, contains('1 unreadable subfolder skipped'));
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
}
