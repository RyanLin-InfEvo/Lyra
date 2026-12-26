// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/core/bridge/lyra_bridge.dart';
import 'helpers/stub_lyra_bridge.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/widgets/lyra_dialog.dart';
import 'package:ui/features/import/import_modal.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/models/track_probe.dart';
import 'package:ui/features/services/core_music_service.dart';
import 'package:ui/features/settings/services/preferences_service.dart';
import 'package:ui/platform/file_picker.dart';

const String _testJpegBase64 =
    '/9j/4AAQSkZJRgABAQEASABIAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRof'
    'Hh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/wAALCAABAAEBAREA/8QAFAAB'
    'AAAAAAAAAAAAAAAAAAAACf/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AVN//2Q==';

StubLyraBridge _createImportStubBridge() {
  final tracks = <Map<String, dynamic>>[];
  final bridge = StubLyraBridge.permissive();
  bridge.onCommands({
    'ImportTrack': (params) {
      final id = 'trk-mock-${tracks.length + 1}';
      final track = <String, dynamic>{
        'id': id,
        'title': params['title'] ?? 'Untitled Track',
        'artist_name': params['artist'],
        'album_title': params['album'],
        'format': params['format'] ?? 'FLAC',
        'sample_rate': params['sample_rate'] ?? 44100,
        'bit_depth': params['bit_depth'] ?? 16,
        'pcm_hash': params['pcm_hash'] ?? 'mock-pcm-$id',
        'duration': 180.0,
      };
      tracks.add(track);
      return {'code': 200, 'status': 'success', 'data': track};
    },
    'GetTrack': (params) {
      final id = params['id']?.toString();
      final match = tracks.where((t) => t['id'] == id).firstOrNull;
      if (match == null) {
        return {
          'code': 404,
          'status': 'error',
          'error': {'type': 'NotFound', 'message': 'Track not found: $id'},
        };
      }
      return {'code': 200, 'status': 'success', 'data': match};
    },
    'ListTracks': (params) {
      final offset = (params['offset'] as num?)?.toInt() ?? 0;
      final limit = (params['limit'] as num?)?.toInt() ?? 100;
      final slice = tracks.skip(offset).take(limit).toList();
      return {
        'code': 200,
        'status': 'success',
        'data': {
          'items': slice,
          'total_count': tracks.length,
          'offset': offset,
          'limit': limit,
        },
      };
    },
  });
  return bridge;
}

Future<void> _tapBrowseFiles(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('import_browse_button')).first);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
  await tester.tap(find.byKey(const Key('import_browse_files_option')));
}

Future<void> _tapBrowseFolder(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('import_browse_button')).first);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
  await tester.tap(find.byKey(const Key('import_browse_folder_option')));
}

Future<void> _tapCoverModeToggle(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('import_cover_mode_toggle_btn')));
}

Widget _buildImportModalTest({
  required VoidCallback onClose,
  bool? isMockMode,
  Future<String?> Function()? onPickFile,
  Future<({bool pickerAvailable, String? path})> Function()?
  onPickFileWithStatus,
  Future<({bool pickerAvailable, List<String> paths})> Function()?
  onPickFilesWithStatus,
  Future<({bool pickerAvailable, String? path})> Function()?
  onPickDirectoryWithStatus,
  Future<DirectoryScanResult> Function(
    String directoryPath, {
    bool includeSubfolders,
    int maxSubfolderDepth,
  })?
  onScanDirectory,
  Future<LocalPathKind> Function(String path)? onInspectPathKind,
  Future<TrackProbeMetadata> Function({
    required String sourcePath,
    bool includeCoverThumbnail,
  })?
  onProbeTrack,
  Future<Track> Function({
    required String sourcePath,
    required ImportEmbeddedFlags flags,
  })?
  onImportTrackWithOptions,
  Future<void> Function(int importedCount)? onBatchComplete,
  ImportCoverPreviewMode initialCoverPreviewMode = ImportCoverPreviewMode.text,
  ValueChanged<ImportCoverPreviewMode>? onCoverPreviewModeChanged,
  Future<Track> Function({
    required String sourcePath,
    bool importEmbeddedLyrics,
  })?
  onImportFile,
  Future<Track> Function({
    required String title,
    required String artist,
    required String album,
    required String format,
    required int sampleRate,
    required int bitDepth,
    required String simulatedHash,
  })?
  onImport,
}) {
  final themeModeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
  const factory = ShadcnFactory();

  return ShadApp(
    title: 'Lyra Test',
    debugShowCheckedModeBanner: false,
    home: ValueListenableBuilder<ThemeMode>(
      valueListenable: themeModeNotifier,
      builder: (context, themeMode, _) {
        final tokens = LyraThemeTokens.dark();
        final shadTheme = ShadThemeData(
          brightness: Brightness.dark,
          colorScheme: const ShadZincColorScheme.dark(),
        );

        return ShadTheme(
          data: shadTheme,
          child: LyraDesignSystemScope(
            factory: factory,
            tokens: tokens,
            themeModeNotifier: themeModeNotifier,
            child: Scaffold(
              body: ImportAudioModal(
                isMockMode: isMockMode,
                onPickFile: onPickFile,
                onPickFileWithStatus: onPickFileWithStatus,
                onPickFilesWithStatus: onPickFilesWithStatus,
                onPickDirectoryWithStatus: onPickDirectoryWithStatus,
                onScanDirectory: onScanDirectory,
                onInspectPathKind: onInspectPathKind,
                onProbeTrack: onProbeTrack,
                onImportTrackWithOptions: onImportTrackWithOptions,
                onBatchComplete: onBatchComplete,
                initialCoverPreviewMode: initialCoverPreviewMode,
                onCoverPreviewModeChanged: onCoverPreviewModeChanged,
                onImportFile: onImportFile,
                onClose: onClose,
                onImport:
                    onImport ??
                    ({
                      required title,
                      required artist,
                      required album,
                      required format,
                      required sampleRate,
                      required bitDepth,
                      required simulatedHash,
                    }) async {
                      return Track(
                        id: 'test-track',
                        title: title,
                        artistName: artist,
                        albumTitle: album,
                        durationMs: 180000,
                        format: format,
                        sampleRate: sampleRate,
                        bitDepth: bitDepth,
                        pcmHash: simulatedHash,
                      );
                    },
              ),
            ),
          ),
        );
      },
    ),
  );
}

void main() {
  testWidgets(
    'Clicking the X button in ImportAudioModal invokes widget.onClose',
    (tester) async {
      bool closed = false;

      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: true,
          onClose: () {
            closed = true;
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(ImportAudioModal), findsOneWidget);
      expect(find.text('Import Audio to CAS Pool'), findsOneWidget);

      final closeIcon = find.descendant(
        of: find.byType(LyraDialog),
        matching: find.byIcon(LucideIcons.x),
      );
      expect(closeIcon, findsOneWidget);

      await tester.tap(closeIcon);
      await tester.pumpAndSettle();

      expect(closed, isTrue);
    },
  );

  testWidgets(
    'Real Core mode (isMockMode: false) picks local path, handles errors, and imports via onImportFile',
    (tester) async {
      bool closed = false;
      String? importedPath;
      bool? importedLyricsFlag;
      bool shouldFail = true;

      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: false,
          onPickFile: () async => '/home/user/music/reference.flac',
          onImportFile:
              ({
                required String sourcePath,
                bool importEmbeddedLyrics = true,
              }) async {
                if (shouldFail) {
                  throw Exception('File unreadable');
                }
                importedPath = sourcePath;
                importedLyricsFlag = importEmbeddedLyrics;
                return const Track(
                  id: 'trk-real-1',
                  title: 'Reference Master',
                  pcmHash: 'abcdef0123456789abcdef0123456789',
                );
              },
          onClose: () {
            closed = true;
          },
        ),
      );
      await tester.pumpAndSettle();

      // Empty path shows validation error without closing
      await tester.tap(find.text('Import Track'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('import_error_banner')), findsOneWidget);
      expect(closed, isFalse);

      // Browse populates path
      await tester.tap(find.text('Browse'));
      await tester.pumpAndSettle();
      expect(find.text('/home/user/music/reference.flac'), findsOneWidget);

      // Failed import shows error banner and keeps modal open
      await tester.tap(find.text('Import Track'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('import_error_banner')), findsOneWidget);
      expect(find.text('File unreadable'), findsOneWidget);
      expect(closed, isFalse);

      // Successful import displays status banner and closes modal
      shouldFail = false;
      await tester.tap(find.text('Import Track'));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(importedPath, '/home/user/music/reference.flac');
      expect(importedLyricsFlag, isTrue);
      expect(closed, isTrue);
    },
  );

  testWidgets(
    'Mock mode (isMockMode: true) routes simulated import through CoreMusicService and StubLyraBridge',
    (tester) async {
      final bridge = _createImportStubBridge();
      await bridge.initialize();
      addTearDown(bridge.dispose);
      final service = CoreMusicService(bridge: bridge);
      bool closed = false;

      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: true,
          onImport:
              ({
                required title,
                required artist,
                required album,
                required format,
                required sampleRate,
                required bitDepth,
                required simulatedHash,
              }) => service.importTrack(
                title: title,
                artist: artist,
                album: album,
                format: format,
                sampleRate: sampleRate,
                bitDepth: bitDepth,
                simulatedHash: simulatedHash,
              ),
          onClose: () {
            closed = true;
          },
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Ingest & Verify'));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();

      expect(closed, isTrue);
      final tracks = await service.getTracks();
      expect(tracks.any((t) => t.title == 'Clair de Lune'), isTrue);
    },
  );

  testWidgets(
    'ImportAudioModal shows inline guidance when no native file dialog is available',
    (tester) async {
      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: false,
          onPickFileWithStatus: () async =>
              (pickerAvailable: false, path: null),
          onClose: () {},
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Browse'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'No native file dialog available. Enter or paste a local file path directly.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Table preview supports per-cell toggle, tri-state header, duplicate-single helper, CAS dedup default, and batch import flags',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final importedCalls = <({String path, ImportEmbeddedFlags flags})>[];
      int batchCompleteCalls = 0;
      int? batchCompleteCount;

      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: false,
          onPickFilesWithStatus: () async => (
            pickerAvailable: true,
            paths: [
              '/music/clair.flac',
              '/music/single_yoru.mp3',
              '/music/already_imported.flac',
            ],
          ),
          onProbeTrack:
              ({
                required String sourcePath,
                bool includeCoverThumbnail = false,
              }) async {
                if (sourcePath.endsWith('clair.flac')) {
                  return TrackProbeMetadata(
                    sourcePath: sourcePath,
                    fileName: 'clair.flac',
                    fallbackTitle: 'clair',
                    title: 'Clair de Lune',
                    artist: 'Claude Debussy',
                    album: 'Suite Bergamasque',
                    recordingYear: 2024,
                    hasCoverArt: true,
                    coverWidth: 600,
                    coverHeight: 600,
                    coverThumbnailBase64: includeCoverThumbnail
                        ? _testJpegBase64
                        : null,
                    embeddedLyrics: const [
                      ProbedLyricsSummary(
                        language: 'fr',
                        format: 'lrc',
                        lineCount: 12,
                      ),
                    ],
                  );
                }
                if (sourcePath.endsWith('single_yoru.mp3')) {
                  return TrackProbeMetadata(
                    sourcePath: sourcePath,
                    fileName: 'single_yoru.mp3',
                    fallbackTitle: 'single_yoru',
                    title: '夜に駆ける',
                    artist: 'YOASOBI',
                    album: '夜に駆ける',
                    recordingYear: 2020,
                    hasCoverArt: true,
                    coverWidth: 500,
                    coverHeight: 500,
                    coverThumbnailBase64: includeCoverThumbnail
                        ? _testJpegBase64
                        : null,
                  );
                }
                return TrackProbeMetadata(
                  sourcePath: sourcePath,
                  fileName: 'already_imported.flac',
                  fallbackTitle: 'already_imported',
                  title: 'Existing Track',
                  artist: 'Existing Artist',
                  alreadyInCas: true,
                );
              },
          onImportTrackWithOptions:
              ({
                required String sourcePath,
                required ImportEmbeddedFlags flags,
              }) async {
                importedCalls.add((path: sourcePath, flags: flags));
                return Track(
                  id: 'trk-${importedCalls.length}',
                  title: sourcePath.split('/').last,
                  pcmHash: 'hash-${importedCalls.length}',
                );
              },
          onBatchComplete: (count) async {
            batchCompleteCalls++;
            batchCompleteCount = count;
          },
          onClose: () {},
        ),
      );
      await tester.pumpAndSettle();

      // Trigger multi-file pick via Browse -> Files... -> probes all 3 files
      await _tapBrowseFiles(tester);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('import_preview_table')), findsOneWidget);
      expect(find.text('Clair de Lune'), findsOneWidget);
      expect(find.text('YOASOBI'), findsOneWidget);
      expect(find.text('Already in CAS library'), findsOneWidget);

      // 3rd file (alreadyInCas) defaults unchecked -> button shows "Import 2 Tracks"
      expect(find.text('Import 2 Tracks'), findsOneWidget);
      // Redundant "Skip single albums" button is removed
      expect(find.textContaining('Skip single albums'), findsNothing);

      // Click single cell (row 1 album) to disable album for the single
      await tester.tap(find.byKey(const Key('import_cell_album_1')));
      await tester.pumpAndSettle();

      // Album header should now be indeterminate (shows minus icon)
      final albumHeader = find.byKey(const Key('import_header_album_checkbox'));
      expect(
        find.descendant(
          of: albumHeader,
          matching: find.byIcon(LucideIcons.minus),
        ),
        findsOneWidget,
      );

      // Toggle Artist column OFF via header checkbox
      await tester.tap(find.byKey(const Key('import_header_artist_checkbox')));
      await tester.pumpAndSettle();

      // Execute batch import
      await tester.tap(find.byKey(const Key('import_submit_button')).first);
      await tester.pumpAndSettle();

      expect(importedCalls.length, 2);
      expect(batchCompleteCalls, 1);
      expect(batchCompleteCount, 2);

      // Row 0: album=true, artist=false (toggled off via header)
      expect(importedCalls[0].path, '/music/clair.flac');
      expect(importedCalls[0].flags.importEmbeddedAlbum, isTrue);
      expect(importedCalls[0].flags.importEmbeddedArtist, isFalse);

      // Row 1: album=false (clicked single cell), artist=false
      expect(importedCalls[1].path, '/music/single_yoru.mp3');
      expect(importedCalls[1].flags.importEmbeddedAlbum, isFalse);
      expect(importedCalls[1].flags.importEmbeddedArtist, isFalse);
    },
  );

  testWidgets(
    'Cover preview toggle switches between Text and Thumbnail, re-probes thumbnails, and notifies preference callback',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final probeThumbFlags = <bool>[];
      ImportCoverPreviewMode? persistedMode;

      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: false,
          initialCoverPreviewMode: ImportCoverPreviewMode.text,
          onCoverPreviewModeChanged: (m) => persistedMode = m,
          onPickFilesWithStatus: () async =>
              (pickerAvailable: true, paths: ['/music/cover_song.mp3']),
          onProbeTrack:
              ({
                required String sourcePath,
                bool includeCoverThumbnail = false,
              }) async {
                probeThumbFlags.add(includeCoverThumbnail);
                return TrackProbeMetadata(
                  sourcePath: sourcePath,
                  fileName: 'cover_song.mp3',
                  fallbackTitle: 'cover_song',
                  title: 'Cover Song',
                  hasCoverArt: true,
                  coverWidth: 400,
                  coverHeight: 400,
                  coverThumbnailBase64: includeCoverThumbnail
                      ? _testJpegBase64
                      : null,
                  coverThumbnailMime: includeCoverThumbnail
                      ? 'image/jpeg'
                      : null,
                );
              },
          onClose: () {},
        ),
      );
      await tester.pumpAndSettle();

      await _tapBrowseFiles(tester);
      await tester.pumpAndSettle();

      expect(probeThumbFlags, equals([false]));
      expect(find.text('400×400'), findsOneWidget);

      // Switch to Thumbnail mode via compact Cover header icon -> triggers lazy thumbnail re-probe and renders 36x36 Image.memory
      await _tapCoverModeToggle(tester);
      await tester.pumpAndSettle();

      expect(persistedMode, ImportCoverPreviewMode.thumbnail);
      expect(probeThumbFlags, equals([false, true]));
      final thumbFinder = find.descendant(
        of: find.byKey(const Key('import_cell_cover_0')),
        matching: find.byType(Image),
      );
      expect(thumbFinder, findsOneWidget);
      final thumbImage = tester.widget<Image>(thumbFinder);
      expect(thumbImage.width, 36.0);
      expect(thumbImage.height, 36.0);
    },
  );

  testWidgets(
    'Folder scan honors include subfolders checkbox (max depth 4), handles partial batch failure, and retries failed items',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final scanInvocations = <({String dir, bool sub, int depth})>[];
      var failSecondOnce = true;

      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: false,
          onPickDirectoryWithStatus: () async =>
              (pickerAvailable: true, path: '/music/library'),
          onScanDirectory:
              (
                dir, {
                bool includeSubfolders = false,
                int maxSubfolderDepth = kDefaultMaxSubfolderDepth,
              }) async {
                scanInvocations.add((
                  dir: dir,
                  sub: includeSubfolders,
                  depth: maxSubfolderDepth,
                ));
                return DirectoryScanResult(
                  audioPaths: includeSubfolders
                      ? ['/music/library/a.flac', '/music/library/sub/b.flac']
                      : ['/music/library/a.flac'],
                  hitDepthLimit: includeSubfolders,
                );
              },
          onProbeTrack:
              ({
                required String sourcePath,
                bool includeCoverThumbnail = false,
              }) async {
                final name = sourcePath.split('/').last;
                return TrackProbeMetadata(
                  sourcePath: sourcePath,
                  fileName: name,
                  fallbackTitle: name.replaceAll('.flac', ''),
                  title: name,
                );
              },
          onImportTrackWithOptions:
              ({
                required String sourcePath,
                required ImportEmbeddedFlags flags,
              }) async {
                if (sourcePath.endsWith('b.flac') && failSecondOnce) {
                  failSecondOnce = false;
                  throw Exception('Corrupt bitstream');
                }
                return Track(
                  id: 'trk-$sourcePath',
                  title: sourcePath,
                  pcmHash: 'pcm-$sourcePath',
                );
              },
          onClose: () {},
        ),
      );
      await tester.pumpAndSettle();

      // 1. Pick folder via Browse -> Folder... (includeSubfolders defaults to false)
      await _tapBrowseFolder(tester);
      await tester.pumpAndSettle();
      expect(scanInvocations.length, 1);
      expect(scanInvocations.last.sub, isFalse);
      expect(scanInvocations.last.depth, 4);
      expect(find.text('Import 1 Track'), findsOneWidget);

      // 2. Toggle Include subfolders -> re-scans with includeSubfolders: true, depth: 4
      await tester.tap(
        find.byKey(const Key('import_include_subfolders_checkbox')),
      );
      await tester.pumpAndSettle();
      expect(scanInvocations.length, 2);
      expect(scanInvocations.last.sub, isTrue);
      expect(scanInvocations.last.depth, 4);
      expect(find.byKey(const Key('import_info_banner')), findsOneWidget);
      expect(find.text('Import 2 Tracks'), findsOneWidget);

      // 3. Import batch -> 1 succeeds, 1 fails -> stays open with Retry Failed (1)
      await tester.tap(find.byKey(const Key('import_submit_button')).first);
      await tester.pumpAndSettle();
      expect(find.text('Imported 1 · Failed 1'), findsOneWidget);
      expect(find.byKey(const Key('import_retry_failed_button')), findsWidgets);

      // 4. Retry Failed -> remaining track succeeds
      await tester.tap(
        find.byKey(const Key('import_retry_failed_button')).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Imported 1'), findsOneWidget);
      expect(find.byKey(const Key('import_done_button')), findsWidgets);
    },
  );

  testWidgets(
    'ImportAudioModal preview table renders cleanly without overflow on narrow viewport',
    (tester) async {
      tester.view.physicalSize = const Size(420, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: false,
          onPickFilesWithStatus: () async => (
            pickerAvailable: true,
            paths: ['/music/narrow_viewport_track.flac'],
          ),
          onProbeTrack:
              ({
                required String sourcePath,
                bool includeCoverThumbnail = false,
              }) async => TrackProbeMetadata(
                sourcePath: sourcePath,
                fileName: 'narrow_viewport_track.flac',
                fallbackTitle: 'narrow_viewport_track',
                title: 'Very Long Symphony Track Title For Responsive Check',
                artist: 'Philharmonic Orchestra',
                album: 'Complete Recordings Vol. 1',
                recordingYear: 2026,
                hasCoverArt: true,
                coverWidth: 1000,
                coverHeight: 1000,
              ),
          onClose: () {},
        ),
      );
      await tester.pumpAndSettle();

      await _tapBrowseFiles(tester);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('import_preview_table')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ImportAudioModal preview cells work inside ShadApp showDialog without Material/Scaffold ancestor',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final themeModeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
      const factory = ShadcnFactory();
      final tokens = LyraThemeTokens.dark();

      await tester.pumpWidget(
        ShadApp(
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
              child: Builder(
                builder: (ctx) => Center(
                  child: GestureDetector(
                    key: const Key('open_dialog_trigger'),
                    onTap: () {
                      showDialog<void>(
                        context: ctx,
                        builder: (dialogCtx) => LyraDesignSystemScope(
                          factory: factory,
                          tokens: tokens,
                          themeModeNotifier: themeModeNotifier,
                          child: ImportAudioModal(
                            isMockMode: false,
                            onPickFilesWithStatus: () async => (
                              pickerAvailable: true,
                              paths: ['/music/no_material.flac'],
                            ),
                            onProbeTrack:
                                ({
                                  required String sourcePath,
                                  bool includeCoverThumbnail = false,
                                }) async => TrackProbeMetadata(
                                  sourcePath: sourcePath,
                                  fileName: 'no_material.flac',
                                  fallbackTitle: 'no_material',
                                  title: 'No Material Track',
                                  artist: 'Artist',
                                  album: 'Album',
                                  hasCoverArt: true,
                                  coverWidth: 500,
                                  coverHeight: 500,
                                ),
                            onClose: () => Navigator.of(dialogCtx).pop(),
                          ),
                        ),
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('open_dialog_trigger')));
      await tester.pumpAndSettle();

      await _tapBrowseFiles(tester);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('import_cell_album_0')), findsOneWidget);
      expect(find.byKey(const Key('import_cell_cover_0')), findsOneWidget);

      await tester.tap(find.byKey(const Key('import_cell_album_0')));
      await tester.tap(find.byKey(const Key('import_cell_cover_0')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ImportAudioModal recovers cleanly if onBatchComplete throws after importing tracks',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var closed = false;
      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: false,
          onPickFilesWithStatus: () async => (
            pickerAvailable: true,
            paths: ['/music/a.flac', '/music/b.flac'],
          ),
          onProbeTrack:
              ({
                required String sourcePath,
                bool includeCoverThumbnail = false,
              }) async => TrackProbeMetadata(
                sourcePath: sourcePath,
                fileName: sourcePath.split('/').last,
                fallbackTitle: 'track',
                title: sourcePath.split('/').last,
              ),
          onImportTrackWithOptions:
              ({
                required String sourcePath,
                required ImportEmbeddedFlags flags,
              }) async => Track(
                id: 'trk-$sourcePath',
                title: sourcePath,
                pcmHash: 'pcm-$sourcePath',
              ),
          onBatchComplete: (_) async {
            throw const LyraBridgeException('Catalog reload failed', code: 500);
          },
          onClose: () => closed = true,
        ),
      );
      await tester.pumpAndSettle();

      await _tapBrowseFiles(tester);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('import_submit_button')).first);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('import_error_banner')), findsOneWidget);
      expect(find.textContaining('Catalog reload failed'), findsOneWidget);
      expect(find.textContaining('LyraBridgeException'), findsNothing);
      expect(find.byKey(const Key('import_done_button')), findsWidgets);

      await tester.tap(find.byKey(const Key('import_done_button')).first);
      await tester.pumpAndSettle();
      expect(closed, isTrue);
    },
  );

  testWidgets(
    'Toggling cover preview mode or appending paths mid-probe does not leave items stuck in probing',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final completers = <String, Completer<TrackProbeMetadata>>{};
      final probeCalls = <({String path, bool thumb})>[];

      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: false,
          onPickFilesWithStatus: () async => (
            pickerAvailable: true,
            paths: ['/music/one.flac', '/music/two.flac'],
          ),
          onInspectPathKind: (_) async => LocalPathKind.file,
          onProbeTrack:
              ({
                required String sourcePath,
                bool includeCoverThumbnail = false,
              }) {
                probeCalls.add((
                  path: sourcePath,
                  thumb: includeCoverThumbnail,
                ));
                final key = '$sourcePath|$includeCoverThumbnail';
                final c = Completer<TrackProbeMetadata>();
                completers[key] = c;
                return c.future;
              },
          onClose: () {},
        ),
      );
      await tester.pumpAndSettle();

      // Stage 2 tracks
      await _tapBrowseFiles(tester);
      await tester.pump();

      // Complete track 1 (without thumbnail) -> track 2 starts probing
      completers['/music/one.flac|false']!.complete(
        TrackProbeMetadata(
          sourcePath: '/music/one.flac',
          fileName: 'one.flac',
          fallbackTitle: 'one',
          title: 'One',
          hasCoverArt: true,
          coverWidth: 300,
          coverHeight: 300,
        ),
      );
      await tester.pump();
      expect(completers.containsKey('/music/two.flac|false'), isTrue);

      // While track 2 is still probing, switch cover preview to Thumbnails via compact Cover header toggle
      await _tapCoverModeToggle(tester);
      await tester.pump();

      // Also append a 3rd track via manual input submit while probing is active
      await tester.enterText(
        find.byKey(const Key('import_source_path_input')),
        '/music/three.flac',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();

      // Complete track 2's in-flight probe
      completers['/music/two.flac|false']!.complete(
        TrackProbeMetadata(
          sourcePath: '/music/two.flac',
          fileName: 'two.flac',
          fallbackTitle: 'two',
          title: 'Two',
          hasCoverArt: true,
          coverWidth: 300,
          coverHeight: 300,
        ),
      );
      await tester.pump();

      // Complete any remaining queued probes (track 3 + thumbnail backfills)
      for (var round = 0; round < 6; round++) {
        for (final entry in List.of(completers.entries)) {
          if (!entry.value.isCompleted) {
            final parts = entry.key.split('|');
            final p = parts[0];
            final withThumb = parts[1] == 'true';
            entry.value.complete(
              TrackProbeMetadata(
                sourcePath: p,
                fileName: p.split('/').last,
                fallbackTitle: p.split('/').last,
                title: p.split('/').last,
                hasCoverArt: true,
                coverWidth: 300,
                coverHeight: 300,
                coverThumbnailBase64: withThumb ? _testJpegBase64 : null,
                coverThumbnailMime: withThumb ? 'image/jpeg' : null,
              ),
            );
          }
        }
        await tester.pump();
      }
      await tester.pumpAndSettle();

      // All 3 tracks must finish probing (none stuck in isProbing)
      expect(find.text('Import 3 Tracks'), findsOneWidget);
      expect(find.byKey(const Key('import_row_checkbox_0')), findsOneWidget);
      expect(find.byKey(const Key('import_row_checkbox_1')), findsOneWidget);
      expect(find.byKey(const Key('import_row_checkbox_2')), findsOneWidget);
    },
  );

  testWidgets(
    'Post-batch state machine allows selecting remaining rows, honors canceled deselection on retry, and clears stale items on empty rescan',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final importedPaths = <String>[];
      Completer<Track>? firstImportCompleter;

      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: false,
          onPickDirectoryWithStatus: () async =>
              (pickerAvailable: true, path: '/music/dir'),
          onScanDirectory:
              (
                dir, {
                bool includeSubfolders = false,
                int maxSubfolderDepth = kDefaultMaxSubfolderDepth,
              }) async {
                if (!includeSubfolders) {
                  return const DirectoryScanResult(audioPaths: []);
                }
                return const DirectoryScanResult(
                  audioPaths: [
                    '/music/dir/sub/1.flac',
                    '/music/dir/sub/2.flac',
                    '/music/dir/sub/3.flac',
                  ],
                );
              },
          onProbeTrack:
              ({
                required String sourcePath,
                bool includeCoverThumbnail = false,
              }) async => TrackProbeMetadata(
                sourcePath: sourcePath,
                fileName: sourcePath.split('/').last,
                fallbackTitle: sourcePath.split('/').last,
                title: sourcePath.split('/').last,
                artist: 'Artist',
                album: 'Album',
                alreadyInCas: sourcePath.endsWith('3.flac'),
              ),
          onImportTrackWithOptions:
              ({
                required String sourcePath,
                required ImportEmbeddedFlags flags,
              }) async {
                importedPaths.add(sourcePath);
                if (sourcePath.endsWith('1.flac') &&
                    firstImportCompleter != null) {
                  return firstImportCompleter.future;
                }
                return Track(
                  id: 'trk-$sourcePath',
                  title: sourcePath,
                  pcmHash: 'pcm-$sourcePath',
                );
              },
          onClose: () {},
        ),
      );
      await tester.pumpAndSettle();

      // Enable subfolders and scan via Browse -> Folder... -> 3 tracks staged (track 3 unchecked as alreadyInCas)
      await tester.tap(
        find.byKey(const Key('import_include_subfolders_checkbox')),
      );
      await tester.pumpAndSettle();
      await _tapBrowseFolder(tester);
      await tester.pumpAndSettle();
      expect(find.text('Import 2 Tracks'), findsOneWidget);

      // Start batch import, click Stop while track 1 is importing -> track 2 becomes canceled
      firstImportCompleter = Completer<Track>();
      await tester.tap(find.byKey(const Key('import_submit_button')).first);
      await tester.pump();
      await tester.tap(find.byKey(const Key('import_stop_button')).first);
      await tester.pump();
      firstImportCompleter.complete(
        Track(id: 'trk-1', title: '1.flac', pcmHash: 'pcm-1'),
      );
      await tester.pumpAndSettle();

      expect(importedPaths, equals(['/music/dir/sub/1.flac']));
      expect(find.byKey(const Key('import_retry_failed_button')), findsWidgets);

      // Uncheck canceled track 2 -> Retry Failed must disappear (or not import track 2)
      await tester.tap(find.byKey(const Key('import_row_checkbox_1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('import_retry_failed_button')), findsNothing);

      // Check previously-unchecked track 3 (alreadyInCas) -> Import 1 Track must reappear!
      await tester.tap(find.byKey(const Key('import_row_checkbox_2')));
      await tester.pumpAndSettle();
      expect(find.text('Import 1 Track'), findsOneWidget);
      await tester.tap(find.byKey(const Key('import_submit_button')).first);
      await tester.pumpAndSettle();
      expect(
        importedPaths,
        equals(['/music/dir/sub/1.flac', '/music/dir/sub/3.flac']),
      );

      // Now uncheck Include subfolders -> empty top-level rescan must clear stale table!
      await tester.tap(
        find.byKey(const Key('import_include_subfolders_checkbox')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('import_preview_table')), findsNothing);
      expect(find.byKey(const Key('import_info_banner')), findsOneWidget);
    },
  );

  testWidgets(
    'ImportAudioModal handles corrupt thumbnail bytes, formats LyraBridgeException cleanly, and uses Metadata/Thumbnails labels',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      // Corrupt non-image bytes encoded as valid base64
      final corruptBase64 = base64Encode(const [1, 2, 3, 4, 5, 6]);

      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: false,
          initialCoverPreviewMode: ImportCoverPreviewMode.thumbnail,
          onPickFilesWithStatus: () async => (
            pickerAvailable: true,
            paths: ['/music/corrupt_thumb.flac', '/music/bad_probe.flac'],
          ),
          onProbeTrack:
              ({
                required String sourcePath,
                bool includeCoverThumbnail = false,
              }) async {
                if (sourcePath.endsWith('bad_probe.flac')) {
                  throw const LyraBridgeException(
                    'Unsupported audio stream',
                    code: 400,
                  );
                }
                return TrackProbeMetadata(
                  sourcePath: sourcePath,
                  fileName: 'corrupt_thumb.flac',
                  fallbackTitle: 'corrupt_thumb',
                  title: 'Corrupt Thumb',
                  hasCoverArt: true,
                  coverWidth: 400,
                  coverHeight: 400,
                  coverThumbnailBase64: corruptBase64,
                  coverThumbnailMime: 'image/jpeg',
                );
              },
          onClose: () {},
        ),
      );
      await tester.pumpAndSettle();

      await _tapBrowseFiles(tester);
      await tester.pumpAndSettle();

      // Compact cover toggle lives in the Cover column header (not a bulky toolbar row)
      expect(
        find.byKey(const Key('import_cover_mode_toggle_btn')),
        findsOneWidget,
      );

      // Corrupt thumbnail falls back to icon via errorBuilder (no unhandled exception)
      expect(tester.takeException(), isNull);
      expect(
        find.descendant(
          of: find.byKey(const Key('import_cell_cover_0')),
          matching: find.byIcon(LucideIcons.image),
        ),
        findsOneWidget,
      );

      // LyraBridgeException renders clean message without class prefix
      expect(find.text('Unsupported audio stream'), findsOneWidget);
      expect(find.textContaining('LyraBridgeException'), findsNothing);
    },
  );

  testWidgets(
    'ImportAudioModal constraints never exceed very small viewport (300x320)',
    (tester) async {
      tester.view.physicalSize = const Size(300, 320);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: false,
          onProbeTrack:
              ({
                required String sourcePath,
                bool includeCoverThumbnail = false,
              }) async => TrackProbeMetadata(
                sourcePath: sourcePath,
                fileName: 'tiny.flac',
                fallbackTitle: 'tiny',
              ),
          onClose: () {},
        ),
      );
      await tester.pumpAndSettle();

      final dialog = tester.widget<LyraDialog>(find.byType(LyraDialog));
      expect(dialog.constraints!.maxWidth, lessThanOrEqualTo(300.0));
      expect(dialog.constraints!.maxHeight, lessThanOrEqualTo(320.0));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ImportAudioModal does not show non-functional Stop button in mock mode',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final importCompleter = Completer<Track>();
      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: true,
          onImport:
              ({
                required String title,
                required String artist,
                required String album,
                required String format,
                required int sampleRate,
                required int bitDepth,
                required String simulatedHash,
              }) => importCompleter.future,
          onClose: () {},
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('import_submit_button')).first);
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byKey(const Key('import_stop_button')), findsNothing);

      importCompleter.complete(
        Track(id: 'trk-mock', title: 'Mock', pcmHash: 'pcm-mock'),
      );
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'Epoch bump mid-probe (Clear + Browse) drains newly staged items without deadlock',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var pickRound = 0;
      final completers = <String, Completer<TrackProbeMetadata>>{};

      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: false,
          onPickFilesWithStatus: () async {
            pickRound++;
            return (
              pickerAvailable: true,
              paths: [
                pickRound == 1 ? '/music/first.flac' : '/music/second.flac',
              ],
            );
          },
          onProbeTrack:
              ({
                required String sourcePath,
                bool includeCoverThumbnail = false,
              }) {
                final c = Completer<TrackProbeMetadata>();
                completers[sourcePath] = c;
                return c.future;
              },
          onClose: () {},
        ),
      );
      await tester.pumpAndSettle();

      // 1. Start probing first.flac (suspended)
      await _tapBrowseFiles(tester);
      await tester.pump();
      expect(completers.containsKey('/music/first.flac'), isTrue);

      // 2. Click Clear (bumps _probeEpoch while first.flac is in flight)
      await tester.tap(
        find.byKey(const Key('import_clear_staged_button')).first,
      );
      await tester.pump();

      // 3. Immediately stage second.flac while first.flac is still unresolved
      await _tapBrowseFiles(tester);
      await tester.pump();

      // 4. Resolve the superseded epoch-0 probe first
      completers['/music/first.flac']!.complete(
        TrackProbeMetadata(
          sourcePath: '/music/first.flac',
          fileName: 'first.flac',
          fallbackTitle: 'first',
          title: 'First',
        ),
      );
      await tester.pump();

      // 5. Loop must automatically restart and start probing second.flac
      expect(completers.containsKey('/music/second.flac'), isTrue);
      completers['/music/second.flac']!.complete(
        TrackProbeMetadata(
          sourcePath: '/music/second.flac',
          fileName: 'second.flac',
          fallbackTitle: 'second',
          title: 'Second',
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Second'), findsOneWidget);
      expect(find.text('Import 1 Track'), findsOneWidget);
    },
  );

  testWidgets(
    'Toggling Thumbnails -> Metadata -> Thumbnails mid-backfill finishes cleanly without infinite loop or counter inflation',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final thumbCompleters = <String, Completer<TrackProbeMetadata>>{};

      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: false,
          initialCoverPreviewMode: ImportCoverPreviewMode.text,
          onPickFilesWithStatus: () async => (
            pickerAvailable: true,
            paths: ['/music/cover_a.flac', '/music/cover_b.flac'],
          ),
          onProbeTrack:
              ({
                required String sourcePath,
                bool includeCoverThumbnail = false,
              }) {
                final name = sourcePath.split('/').last;
                if (!includeCoverThumbnail) {
                  return Future.value(
                    TrackProbeMetadata(
                      sourcePath: sourcePath,
                      fileName: name,
                      fallbackTitle: name,
                      title: name,
                      hasCoverArt: true,
                      coverWidth: 500,
                      coverHeight: 500,
                    ),
                  );
                }
                final c = Completer<TrackProbeMetadata>();
                thumbCompleters[sourcePath] = c;
                return c.future;
              },
          onClose: () {},
        ),
      );
      await tester.pumpAndSettle();

      // Stage 2 tracks in Metadata mode
      await _tapBrowseFiles(tester);
      await tester.pumpAndSettle();

      // Switch to Thumbnails -> starts backfill for cover_a (cover_b queued)
      await _tapCoverModeToggle(tester);
      await tester.pump();
      expect(thumbCompleters.containsKey('/music/cover_a.flac'), isTrue);
      expect(find.text('Scanning metadata (0 / 2)...'), findsOneWidget);

      // Rapidly toggle Metadata -> Thumbnails twice while cover_a backfill is in-flight
      for (var i = 0; i < 2; i++) {
        await _tapCoverModeToggle(tester);
        await tester.pump();
        await _tapCoverModeToggle(tester);
        await tester.pump();
      }

      // Denominator must stay 2 (never inflated to 3 or 4)
      expect(find.text('Scanning metadata (0 / 2)...'), findsOneWidget);
      expect(find.textContaining('/ 3'), findsNothing);
      expect(find.textContaining('/ 4'), findsNothing);

      // Resolve cover_a then cover_b -> must terminate cleanly
      thumbCompleters['/music/cover_a.flac']!.complete(
        TrackProbeMetadata(
          sourcePath: '/music/cover_a.flac',
          fileName: 'cover_a.flac',
          fallbackTitle: 'cover_a',
          title: 'cover_a.flac',
          hasCoverArt: true,
          coverWidth: 500,
          coverHeight: 500,
          coverThumbnailBase64: _testJpegBase64,
          coverThumbnailMime: 'image/jpeg',
        ),
      );
      await tester.pump();
      expect(thumbCompleters.containsKey('/music/cover_b.flac'), isTrue);
      thumbCompleters['/music/cover_b.flac']!.complete(
        TrackProbeMetadata(
          sourcePath: '/music/cover_b.flac',
          fileName: 'cover_b.flac',
          fallbackTitle: 'cover_b',
          title: 'cover_b.flac',
          hasCoverArt: true,
          coverWidth: 500,
          coverHeight: 500,
          coverThumbnailBase64: _testJpegBase64,
          coverThumbnailMime: 'image/jpeg',
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Import 2 Tracks'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('import_cell_cover_0')),
          matching: find.byType(Image),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Batch failure -> Clear -> single-file import resets batch counters, hides Stop, and shows clean success icon; Retry Failed disabled while busy',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Completer<Track>? singleImportCompleter;
      Completer<TrackProbeMetadata>? thumbBackfillCompleter;
      var importInvocations = 0;

      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: false,
          onPickFilesWithStatus: () async => (
            pickerAvailable: true,
            paths: ['/music/ok.flac', '/music/fail.flac'],
          ),
          onInspectPathKind: (_) async => LocalPathKind.file,
          onProbeTrack:
              ({
                required String sourcePath,
                bool includeCoverThumbnail = false,
              }) {
                if (includeCoverThumbnail) {
                  thumbBackfillCompleter = Completer<TrackProbeMetadata>();
                  return thumbBackfillCompleter!.future;
                }
                return Future.value(
                  TrackProbeMetadata(
                    sourcePath: sourcePath,
                    fileName: sourcePath.split('/').last,
                    fallbackTitle: sourcePath.split('/').last,
                    title: sourcePath.split('/').last,
                    artist: 'Artist',
                    hasCoverArt: true,
                    coverWidth: 500,
                    coverHeight: 500,
                  ),
                );
              },
          onImportTrackWithOptions:
              ({
                required String sourcePath,
                required ImportEmbeddedFlags flags,
              }) {
                importInvocations++;
                if (sourcePath.endsWith('fail.flac')) {
                  return Future.error(Exception('Boom'));
                }
                if (singleImportCompleter != null) {
                  return singleImportCompleter.future;
                }
                return Future.value(
                  Track(
                    id: 'trk-$sourcePath',
                    title: sourcePath,
                    pcmHash: 'pcm-$sourcePath',
                  ),
                );
              },
          onClose: () {},
        ),
      );
      await tester.pumpAndSettle();

      // 1. Run 2-track batch where track 2 fails
      await _tapBrowseFiles(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('import_submit_button')).first);
      await tester.pumpAndSettle();
      expect(find.text('Imported 1 · Failed 1'), findsOneWidget);
      expect(importInvocations, 2);

      // 2. While a thumbnail backfill is running (_isBusy == true), Retry Failed must be disabled
      await _tapCoverModeToggle(tester);
      await tester.pump();
      expect(thumbBackfillCompleter, isNotNull);
      await tester.tap(
        find.byKey(const Key('import_retry_failed_button')).first,
      );
      await tester.pump();
      expect(importInvocations, 2);

      // Complete backfill cleanly
      thumbBackfillCompleter!.complete(
        TrackProbeMetadata(
          sourcePath: '/music/ok.flac',
          fileName: 'ok.flac',
          fallbackTitle: 'ok',
          title: 'ok.flac',
          hasCoverArt: true,
          coverThumbnailBase64: _testJpegBase64,
        ),
      );
      await tester.pump();
      // Complete second track backfill if started
      if (thumbBackfillCompleter != null &&
          !thumbBackfillCompleter!.isCompleted) {
        thumbBackfillCompleter!.complete(
          TrackProbeMetadata(
            sourcePath: '/music/fail.flac',
            fileName: 'fail.flac',
            fallbackTitle: 'fail',
            title: 'fail.flac',
            hasCoverArt: true,
            coverThumbnailBase64: _testJpegBase64,
          ),
        );
      }
      await tester.pumpAndSettle();

      // 3. Click Clear -> enter single path directly -> import (legacy single-file branch)
      await tester.tap(
        find.byKey(const Key('import_clear_staged_button')).first,
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('import_source_path_input')),
        '/music/single_clean.flac',
      );
      await tester.pump();

      singleImportCompleter = Completer<Track>();
      await tester.tap(find.byKey(const Key('import_submit_button')).first);
      await tester.pump();

      // Must NOT show stale Stop button or stale 100% batch progress bar
      expect(find.byKey(const Key('import_stop_button')), findsNothing);
      expect(find.byKey(const Key('import_progress_banner')), findsNothing);

      // Complete single-file import -> must show shieldCheck (NOT triangleAlert from stale _lastFailedCount)
      singleImportCompleter.complete(
        Track(id: 'trk-single', title: 'Single Clean', pcmHash: 'pcm-single'),
      );
      await tester.pump();
      expect(
        find.descendant(
          of: find.byKey(const Key('import_status_banner')),
          matching: find.byIcon(LucideIcons.shieldCheck),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('import_status_banner')),
          matching: find.byIcon(LucideIcons.triangleAlert),
        ),
        findsNothing,
      );

      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'Virtualized table (>5 rows) renders cleanly and header toggles exclude already-imported rows',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final paths = List.generate(8, (i) => '/music/track_$i.flac');
      final importedFlagsByPath = <String, ImportEmbeddedFlags>{};

      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: false,
          onPickFilesWithStatus: () async =>
              (pickerAvailable: true, paths: paths),
          onProbeTrack:
              ({
                required String sourcePath,
                bool includeCoverThumbnail = false,
              }) async => TrackProbeMetadata(
                sourcePath: sourcePath,
                fileName: sourcePath.split('/').last,
                fallbackTitle: sourcePath.split('/').last,
                title: sourcePath.split('/').last,
                artist: 'Composer',
                album: 'Symphonies',
                alreadyInCas: sourcePath.endsWith('track_1.flac'),
              ),
          onImportTrackWithOptions:
              ({
                required String sourcePath,
                required ImportEmbeddedFlags flags,
              }) async {
                importedFlagsByPath[sourcePath] = flags;
                return Track(
                  id: 'trk-$sourcePath',
                  title: sourcePath,
                  pcmHash: 'pcm-$sourcePath',
                );
              },
          onClose: () {},
        ),
      );
      await tester.pumpAndSettle();

      await _tapBrowseFiles(tester);
      await tester.pumpAndSettle();

      // Virtualized >5 rows renders with zero exceptions
      expect(find.byKey(const Key('import_preview_table')), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Import the 7 selected tracks (track_1 is unchecked as alreadyInCas)
      await tester.tap(find.byKey(const Key('import_submit_button')).first);
      await tester.pumpAndSettle();
      expect(importedFlagsByPath.length, 7);

      // Now select track_1 (unchecked pending row) and toggle Artist header OFF
      await tester.tap(find.byKey(const Key('import_row_checkbox_1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('import_header_artist_checkbox')));
      await tester.pumpAndSettle();

      // Row 0 (already imported) must NOT show strikethrough on Artist; Row 1 must show strikethrough
      final row0ArtistText = tester.widget<Text>(
        find
            .descendant(
              of: find.byKey(const Key('import_cell_artist_0')),
              matching: find.byType(Text),
            )
            .first,
      );
      final row1ArtistText = tester.widget<Text>(
        find
            .descendant(
              of: find.byKey(const Key('import_cell_artist_1')),
              matching: find.byType(Text),
            )
            .first,
      );
      expect(row0ArtistText.style?.decoration, TextDecoration.none);
      expect(row1ArtistText.style?.decoration, TextDecoration.lineThrough);
    },
  );

  testWidgets(
    'Non-probe mode does not stage hidden items on directory Enter or show Folder button',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var scanCalled = false;
      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: false,
          // onProbeTrack intentionally null (legacy non-probe mode)
          onPickDirectoryWithStatus: () async =>
              (pickerAvailable: true, path: '/music/dir'),
          onInspectPathKind: (_) async => LocalPathKind.directory,
          onScanDirectory:
              (
                dir, {
                bool includeSubfolders = false,
                int maxSubfolderDepth = kDefaultMaxSubfolderDepth,
              }) async {
                scanCalled = true;
                return const DirectoryScanResult(
                  audioPaths: ['/music/dir/a.flac', '/music/dir/b.flac'],
                );
              },
          onClose: () {},
        ),
      );
      await tester.pumpAndSettle();

      // Browse menu must not exist when probe flow is absent
      expect(
        find.byKey(const Key('import_browse_folder_option')),
        findsNothing,
      );

      // Submitting a directory path via Enter must not silently stage hidden _items
      await tester.enterText(
        find.byKey(const Key('import_source_path_input')),
        '/music/dir',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(scanCalled, isFalse);
      expect(find.text('Import Track'), findsOneWidget);
      expect(find.text('Import 2 Tracks'), findsNothing);
    },
  );

  testWidgets(
    'Toggling Include subfolders mid-probe triggers epoch-bumped rescan instead of silently dropping',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final scanFlags = <bool>[];
      final completers = <String, Completer<TrackProbeMetadata>>{};

      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: false,
          onPickDirectoryWithStatus: () async =>
              (pickerAvailable: true, path: '/music/lib'),
          onScanDirectory:
              (
                dir, {
                bool includeSubfolders = false,
                int maxSubfolderDepth = kDefaultMaxSubfolderDepth,
              }) async {
                scanFlags.add(includeSubfolders);
                return DirectoryScanResult(
                  audioPaths: includeSubfolders
                      ? ['/music/lib/top.flac', '/music/lib/sub/nested.flac']
                      : ['/music/lib/top.flac'],
                );
              },
          onProbeTrack:
              ({
                required String sourcePath,
                bool includeCoverThumbnail = false,
              }) {
                final c = Completer<TrackProbeMetadata>();
                completers[sourcePath] = c;
                return c.future;
              },
          onClose: () {},
        ),
      );
      await tester.pumpAndSettle();

      // Start shallow folder scan via Browse -> Folder... -> top.flac begins probing (suspended)
      await _tapBrowseFolder(tester);
      await tester.pump();
      expect(scanFlags, equals([false]));
      expect(completers.containsKey('/music/lib/top.flac'), isTrue);

      // Toggle Include subfolders WHILE top.flac is still probing -> must rescan!
      await tester.tap(
        find.byKey(const Key('import_include_subfolders_checkbox')),
      );
      await tester.pump();
      expect(scanFlags, equals([false, true]));

      // Complete superseded top.flac probe, then new epoch probes
      completers
          .remove('/music/lib/top.flac')!
          .complete(
            TrackProbeMetadata(
              sourcePath: '/music/lib/top.flac',
              fileName: 'top.flac',
              fallbackTitle: 'top',
              title: 'Top Old',
            ),
          );
      await tester.pump();

      for (var round = 0; round < 4; round++) {
        for (final entry in List.of(completers.entries)) {
          if (!entry.value.isCompleted) {
            final name = entry.key.split('/').last;
            entry.value.complete(
              TrackProbeMetadata(
                sourcePath: entry.key,
                fileName: name,
                fallbackTitle: name,
                title: name,
              ),
            );
          }
        }
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(find.text('Import 2 Tracks'), findsOneWidget);
      expect(find.text('nested.flac'), findsOneWidget);
    },
  );

  testWidgets(
    'Default OS picker dispatches single-file picker in non-probe mode and multi-file picker in probe mode',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var singlePickerCalls = 0;
      var multiPickerCalls = 0;
      final origSingle = ImportAudioModal.debugDefaultSingleFilePicker;
      final origMulti = ImportAudioModal.debugDefaultMultiFilePicker;
      addTearDown(() {
        ImportAudioModal.debugDefaultSingleFilePicker = origSingle;
        ImportAudioModal.debugDefaultMultiFilePicker = origMulti;
      });

      ImportAudioModal.debugDefaultSingleFilePicker = () async {
        singlePickerCalls++;
        return (pickerAvailable: true, path: '/music/legacy_single.flac');
      };
      ImportAudioModal.debugDefaultMultiFilePicker = () async {
        multiPickerCalls++;
        return (
          pickerAvailable: true,
          paths: ['/music/multi_1.flac', '/music/multi_2.flac'],
        );
      };

      // 1. Legacy non-probe mode (onProbeTrack == null, no custom onPick* overrides)
      await tester.pumpWidget(
        _buildImportModalTest(isMockMode: false, onClose: () {}),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('import_browse_button')).first);
      await tester.pumpAndSettle();

      expect(singlePickerCalls, 1);
      expect(multiPickerCalls, 0);
      expect(find.text('/music/legacy_single.flac'), findsOneWidget);

      // 2. Probe mode (onProbeTrack != null, no custom onPick* overrides) -> Browse -> Files...
      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: false,
          onProbeTrack:
              ({
                required String sourcePath,
                bool includeCoverThumbnail = false,
              }) async => TrackProbeMetadata(
                sourcePath: sourcePath,
                fileName: sourcePath.split('/').last,
                fallbackTitle: sourcePath.split('/').last,
                title: sourcePath.split('/').last,
              ),
          onClose: () {},
        ),
      );
      await tester.pumpAndSettle();

      await _tapBrowseFiles(tester);
      await tester.pumpAndSettle();

      expect(singlePickerCalls, 1);
      expect(multiPickerCalls, 1);
      expect(find.text('Import 2 Tracks'), findsOneWidget);
    },
  );

  testWidgets(
    'Inline Add appears inside input only when text is entered, Browse popover offers Files/Folder, and Include subfolders sits to the right of Browse',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: false,
          onInspectPathKind: (_) async => LocalPathKind.file,
          onProbeTrack:
              ({
                required String sourcePath,
                bool includeCoverThumbnail = false,
              }) async => TrackProbeMetadata(
                sourcePath: sourcePath,
                fileName: sourcePath.split('/').last,
                fallbackTitle: sourcePath.split('/').last,
                title: 'Manual Track',
              ),
          onClose: () {},
        ),
      );
      await tester.pumpAndSettle();

      // 1. Add button is hidden when input is empty
      expect(find.byKey(const Key('import_add_path_button')), findsNothing);

      // 2. Include subfolders checkbox is placed to the right of Browse
      final browseRect = tester.getRect(
        find.byKey(const Key('import_browse_button')).first,
      );
      final subfoldersRect = tester.getRect(
        find.byKey(const Key('import_include_subfolders_checkbox')),
      );
      expect(subfoldersRect.left, greaterThanOrEqualTo(browseRect.right));

      // 3. Typing into input reveals inline Add button inside the input
      await tester.enterText(
        find.byKey(const Key('import_source_path_input')),
        '/music/manual.flac',
      );
      await tester.pump();
      expect(find.byKey(const Key('import_add_path_button')), findsOneWidget);

      // 4. Tapping inline Add stages the file and clears the input (hiding Add again)
      await tester.tap(find.byKey(const Key('import_add_path_button')));
      await tester.pumpAndSettle();
      expect(find.text('Manual Track'), findsOneWidget);
      expect(find.byKey(const Key('import_add_path_button')), findsNothing);
    },
  );

  testWidgets(
    'In-flight path inspection blocks duplicate Add, double Import Track, and text clobbering, and surfaces inspector errors',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var inspectCalls = 0;
      var probeCalls = 0;
      final inspectCompleter = Completer<LocalPathKind>();

      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: false,
          onInspectPathKind: (_) {
            inspectCalls++;
            return inspectCompleter.future;
          },
          onProbeTrack:
              ({
                required String sourcePath,
                bool includeCoverThumbnail = false,
              }) async {
                probeCalls++;
                return TrackProbeMetadata(
                  sourcePath: sourcePath,
                  fileName: sourcePath.split('/').last,
                  fallbackTitle: sourcePath.split('/').last,
                  title: 'Inspected Track',
                );
              },
          onClose: () {},
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('import_source_path_input')),
        '/music/slow.flac',
      );
      await tester.pump();

      // Double-tap inline Add while inspector is still pending
      await tester.tap(find.byKey(const Key('import_add_path_button')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('import_add_path_button')));
      await tester.pump();

      expect(inspectCalls, 1);

      // User edits input while inspection is in flight -> must NOT be wiped
      await tester.enterText(
        find.byKey(const Key('import_source_path_input')),
        '/music/next.flac',
      );
      await tester.pump();

      inspectCompleter.complete(LocalPathKind.file);
      await tester.pumpAndSettle();

      expect(probeCalls, 1);
      expect(find.text('Inspected Track'), findsOneWidget);
      expect(find.text('/music/next.flac'), findsOneWidget);
    },
  );

  testWidgets(
    'Inspector error is caught and displayed, and double-tapping Import Track while inspecting imports only once',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      // 1. Inspector error must be caught and shown in error banner
      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: false,
          onInspectPathKind: (_) async => throw Exception('I/O timeout'),
          onProbeTrack:
              ({
                required String sourcePath,
                bool includeCoverThumbnail = false,
              }) async => TrackProbeMetadata(
                sourcePath: sourcePath,
                fileName: sourcePath.split('/').last,
                fallbackTitle: sourcePath.split('/').last,
              ),
          onClose: () {},
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('import_source_path_input')),
        '/mnt/offline/a.flac',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('import_add_path_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('import_error_banner')), findsOneWidget);
      expect(find.text('I/O timeout'), findsOneWidget);

      // 2. Unmount before remounting a fresh modal for double-tap Import Track
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      var importCalls = 0;
      final importInspectCompleter = Completer<LocalPathKind>();
      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: false,
          onInspectPathKind: (_) => importInspectCompleter.future,
          onProbeTrack:
              ({
                required String sourcePath,
                bool includeCoverThumbnail = false,
              }) async => TrackProbeMetadata(
                sourcePath: sourcePath,
                fileName: sourcePath.split('/').last,
                fallbackTitle: sourcePath.split('/').last,
              ),
          onImportTrackWithOptions:
              ({
                required String sourcePath,
                required ImportEmbeddedFlags flags,
              }) async {
                importCalls++;
                return const Track(
                  id: 't-1',
                  title: 'Single Track',
                  pcmHash: 'abcdef123456',
                );
              },
          onClose: () {},
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('import_source_path_input')),
        '/music/single.flac',
      );
      await tester.pump();

      await tester.tap(find.byKey(const Key('import_submit_button')).first);
      await tester.pump();
      await tester.tap(find.byKey(const Key('import_submit_button')).first);
      await tester.pump();

      importInspectCompleter.complete(LocalPathKind.file);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 300));

      expect(importCalls, 1);
    },
  );

  testWidgets(
    'Inline Add is disabled while OS file picker is open and Browse staging clears stale Add pill',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var inspectCalls = 0;
      final pickerCompleter =
          Completer<({bool pickerAvailable, List<String> paths})>();

      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: false,
          onPickFilesWithStatus: () => pickerCompleter.future,
          onInspectPathKind: (_) async {
            inspectCalls++;
            return LocalPathKind.file;
          },
          onProbeTrack:
              ({
                required String sourcePath,
                bool includeCoverThumbnail = false,
              }) async => TrackProbeMetadata(
                sourcePath: sourcePath,
                fileName: sourcePath.split('/').last,
                fallbackTitle: sourcePath.split('/').last,
                title: 'Picked Track',
              ),
          onClose: () {},
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('import_source_path_input')),
        '/music/manual.flac',
      );
      await tester.pump();

      // Open Browse -> Files... while picker stays pending
      await _tapBrowseFiles(tester);
      await tester.pump();

      // Tapping inline Add while picker is open must be ignored
      await tester.tap(find.byKey(const Key('import_add_path_button')));
      await tester.pump();
      expect(inspectCalls, 0);

      // Complete picker with a single file -> input is cleared so stale Add pill disappears
      pickerCompleter.complete((
        pickerAvailable: true,
        paths: ['/music/picked.flac'],
      ));
      await tester.pumpAndSettle();

      expect(find.text('Picked Track'), findsOneWidget);
      expect(find.byKey(const Key('import_add_path_button')), findsNothing);
    },
  );

  testWidgets(
    'Browse popover dismisses on outside tap, second Browse tap, and scroll, and stays within narrow viewport bounds',
    (tester) async {
      tester.view.physicalSize = const Size(415, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var scanCalls = 0;
      bool? lastIncludeSubfolders;

      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: false,
          onPickDirectoryWithStatus: () async =>
              (pickerAvailable: true, path: '/music/album'),
          onScanDirectory:
              (
                dir, {
                bool includeSubfolders = false,
                int maxSubfolderDepth = 4,
              }) async {
                scanCalls++;
                lastIncludeSubfolders = includeSubfolders;
                return DirectoryScanResult(
                  directoryExists: true,
                  audioPaths: List.generate(
                    12,
                    (i) => '/music/album/track_$i.flac',
                  ),
                );
              },
          onProbeTrack:
              ({
                required String sourcePath,
                bool includeCoverThumbnail = false,
              }) async => TrackProbeMetadata(
                sourcePath: sourcePath,
                fileName: sourcePath.split('/').last,
                fallbackTitle: sourcePath.split('/').last,
                title: sourcePath.split('/').last,
              ),
          onClose: () {},
        ),
      );
      await tester.pumpAndSettle();

      // 1. Open Browse popover on narrow 415px viewport and verify it stays in bounds
      await tester.tap(find.byKey(const Key('import_browse_button')).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const Key('import_browse_menu')), findsOneWidget);

      final menuRect = tester.getRect(
        find.byKey(const Key('import_browse_menu')),
      );
      expect(menuRect.left, greaterThanOrEqualTo(0.0));
      expect(menuRect.right, lessThanOrEqualTo(415.0));

      // 2. Tapping Browse button a second time closes the popover
      await tester.tap(find.byKey(const Key('import_browse_button')).first);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('import_browse_menu')), findsNothing);

      // 3. Reopen and tap outside to dismiss via TapRegion.onTapOutside
      await tester.tap(find.byKey(const Key('import_browse_button')).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const Key('import_browse_menu')), findsOneWidget);

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('import_browse_menu')), findsNothing);

      // 4. Stage folder via Browse -> Folder... (clears input -> no stale Add pill)
      await _tapBrowseFolder(tester);
      await tester.pumpAndSettle();
      expect(scanCalls, 1);
      expect(find.byKey(const Key('import_add_path_button')), findsNothing);

      // 5. Tapping the "Include subfolders" text label toggles checkbox and rescans
      await tester.tap(find.text('Include subfolders'));
      await tester.pumpAndSettle();
      expect(scanCalls, 2);
      expect(lastIncludeSubfolders, isTrue);

      // 6. Scrolling the dialog dismisses an open Browse popover
      await tester.tap(find.byKey(const Key('import_browse_button')).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const Key('import_browse_menu')), findsOneWidget);

      final scrollable = find.byType(SingleChildScrollView).first;
      await tester.drag(scrollable, const Offset(0, -120));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('import_browse_menu')), findsNothing);
    },
  );

  testWidgets(
    'Submitting directory via Import Track clears stale Add pill, Clear is disabled during folder scan, and scanner errors surface in error banner',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var scanCall = 0;
      final rescanCompleter = Completer<DirectoryScanResult>();

      await tester.pumpWidget(
        _buildImportModalTest(
          isMockMode: false,
          onInspectPathKind: (_) async => LocalPathKind.directory,
          onScanDirectory:
              (
                dir, {
                bool includeSubfolders = false,
                int maxSubfolderDepth = 4,
              }) {
                scanCall++;
                if (scanCall == 1) {
                  return Future.value(
                    const DirectoryScanResult(
                      directoryExists: true,
                      audioPaths: ['/music/dir/a.flac'],
                    ),
                  );
                }
                if (scanCall == 2) {
                  return rescanCompleter.future;
                }
                return Future.error(Exception('Permission denied'));
              },
          onProbeTrack:
              ({
                required String sourcePath,
                bool includeCoverThumbnail = false,
              }) async => TrackProbeMetadata(
                sourcePath: sourcePath,
                fileName: sourcePath.split('/').last,
                fallbackTitle: sourcePath.split('/').last,
                title: sourcePath.split('/').last,
              ),
          onClose: () {},
        ),
      );
      await tester.pumpAndSettle();

      // 1. Enter directory path and submit via primary Import Track button ->
      // stages folder AND clears stale inline Add pill
      await tester.enterText(
        find.byKey(const Key('import_source_path_input')),
        '/music/dir',
      );
      await tester.pump();
      expect(find.byKey(const Key('import_add_path_button')), findsOneWidget);

      await tester.tap(find.byKey(const Key('import_submit_button')).first);
      await tester.pumpAndSettle();
      expect(find.text('a.flac'), findsOneWidget);
      expect(find.byKey(const Key('import_add_path_button')), findsNothing);

      // 2. Toggle Include subfolders -> scan 2 stays pending; Clear must be disabled
      await tester.tap(find.text('Include subfolders'));
      await tester.pump();

      await tester.tap(
        find.byKey(const Key('import_clear_staged_button')).first,
      );
      await tester.pump();
      expect(find.text('a.flac'), findsOneWidget);

      rescanCompleter.complete(
        const DirectoryScanResult(
          directoryExists: true,
          audioPaths: ['/music/dir/a.flac', '/music/dir/sub/b.flac'],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('b.flac'), findsOneWidget);

      // 3. Toggle Include subfolders again -> scan 3 throws -> caught in error banner
      await tester.tap(find.text('Include subfolders'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('import_error_banner')), findsOneWidget);
      expect(find.text('Permission denied'), findsOneWidget);
    },
  );
}
