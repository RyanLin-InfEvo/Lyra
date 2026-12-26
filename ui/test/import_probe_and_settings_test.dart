// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'helpers/native_test_bridge.dart';
import 'package:ui/core/bridge/lyra_bridge.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/features/services/core_music_service.dart';
import 'package:ui/features/settings/services/preferences_service.dart';
import 'package:ui/features/settings/settings_view.dart';

Future<Map<String, dynamic>> _dispatchAllowError(
  LyraBridge bridge,
  String command, [
  Map<String, dynamic>? params,
]) async {
  try {
    return await bridge.executeCommand(command, params);
  } on LyraBridgeException catch (e) {
    final details = e.details;
    if (details != null) return details;
    rethrow;
  }
}

Future<String> _createTaggedFlac({
  required Directory dir,
  required String filename,
  required int freq,
  required String color,
}) async {
  final outputPath = '${dir.path}/$filename';
  final coverPath = '$outputPath.cover.jpg';
  final wavPath = '$outputPath.audio.wav';
  try {
    final coverRes = await Process.run('ffmpeg', [
      '-y',
      '-v',
      'error',
      '-f',
      'lavfi',
      '-i',
      'color=c=$color:s=128x128',
      '-vframes',
      '1',
      coverPath,
    ]);
    if (coverRes.exitCode != 0) {
      throw StateError('ffmpeg cover creation failed: ${coverRes.stderr}');
    }
    final wavRes = await Process.run('ffmpeg', [
      '-y',
      '-v',
      'error',
      '-f',
      'lavfi',
      '-i',
      'sine=frequency=$freq:duration=0.6',
      wavPath,
    ]);
    if (wavRes.exitCode != 0) {
      throw StateError('ffmpeg audio creation failed: ${wavRes.stderr}');
    }
    final flacRes = await Process.run('ffmpeg', [
      '-y',
      '-v',
      'error',
      '-i',
      wavPath,
      '-i',
      coverPath,
      '-map',
      '0:0',
      '-map',
      '1:0',
      '-c:a',
      'flac',
      '-sample_fmt',
      's16',
      '-c:v',
      'copy',
      '-disposition:v',
      'attached_pic',
      '-metadata',
      'title=Embedded Title',
      '-metadata',
      'artist=Embedded Artist',
      '-metadata',
      'album_artist=Imported Artist',
      '-metadata',
      'album=Embedded Album',
      '-metadata',
      'date=2019-12-15',
      '-metadata',
      'track=1/1',
      '-metadata',
      'lyrics-eng=[00:01.00]First line\n[00:03.00]Second line',
      outputPath,
    ]);
    if (flacRes.exitCode != 0) {
      throw StateError('ffmpeg flac mux failed: ${flacRes.stderr}');
    }
    return outputPath;
  } finally {
    for (final path in [coverPath, wavPath]) {
      final f = File(path);
      if (f.existsSync()) f.deleteSync();
    }
  }
}

void main() {
  group(
    'NativeTestBridge ProbeTrackMetadata & selective ImportTrack flags',
    skip: !NativeTestBridge.isAvailable
        ? 'Native liblyra_core library unavailable'
        : null,
    () {
      test(
        'probes metadata read-only, toggles thumbnail, and respects all 6 import_embedded_* flags',
        () async {
          final native = await NativeTestBridge.create();
          addTearDown(native.dispose);
          final bridge = native.bridge;
          final service = CoreMusicService(bridge: bridge);

          final demoPath = await _createTaggedFlac(
            dir: native.tempDir,
            filename: 'demo.flac',
            freq: 440,
            color: 'teal',
          );
          final withDatePath = await _createTaggedFlac(
            dir: native.tempDir,
            filename: 'with_date.flac',
            freq: 520,
            color: 'purple',
          );

          // 1. Default probe (no thumbnail, not yet in CAS)
          final probe1 = await service.probeTrackMetadata(demoPath);
          expect(probe1.fileName, 'demo.flac');
          expect(probe1.fallbackTitle, 'demo');
          expect(probe1.alreadyInCas, isFalse);
          expect(probe1.bitDepth, 16);
          expect(probe1.albumArtist, 'Imported Artist');
          expect(probe1.hasEmbeddedAlbumArtist, isTrue);
          expect(probe1.hasCoverArt, isTrue);
          expect(probe1.coverThumbnailBase64, isNull);
          expect(probe1.embeddedLyrics, isNotEmpty);

          // 2. Probe with thumbnail enabled
          final probeThumb = await service.probeTrackMetadata(
            demoPath,
            includeCoverThumbnail: true,
            coverThumbnailMaxDim: 64,
          );
          expect(probeThumb.coverThumbnailBase64, isNotNull);
          expect(probeThumb.coverThumbnailBytes, isNotNull);

          // 3. Negative boundary validation with exact semantic error types
          final missingPath = await _dispatchAllowError(
            bridge,
            'ProbeTrackMetadata',
            {},
          );
          expect(missingPath['code'], 400);
          expect((missingPath['error'] as Map)['type'], 'MissingParameter');

          final nullPath = await _dispatchAllowError(
            bridge,
            'ProbeTrackMetadata',
            {'source_path': null},
          );
          expect(nullPath['code'], 400);
          expect((nullPath['error'] as Map)['type'], 'MissingParameter');

          final tabControlPath = await _dispatchAllowError(
            bridge,
            'ProbeTrackMetadata',
            {'source_path': '/music/bad\tname.flac'},
          );
          expect(tabControlPath['code'], 400);
          expect((tabControlPath['error'] as Map)['type'], 'InvalidValue');

          final trailingNewlineProbe = await _dispatchAllowError(
            bridge,
            'ProbeTrackMetadata',
            {'source_path': '$demoPath\n'},
          );
          expect(trailingNewlineProbe['code'], 400);
          expect(
            (trailingNewlineProbe['error'] as Map)['type'],
            'InvalidValue',
          );

          final leadingTabProbe = await _dispatchAllowError(
            bridge,
            'ProbeTrackMetadata',
            {'source_path': '\t$demoPath'},
          );
          expect(leadingTabProbe['code'], 400);
          expect((leadingTabProbe['error'] as Map)['type'], 'InvalidValue');

          final nullThumbFlag = await _dispatchAllowError(
            bridge,
            'ProbeTrackMetadata',
            {'source_path': demoPath, 'include_cover_thumbnail': null},
          );
          expect(nullThumbFlag['code'], 400);
          expect((nullThumbFlag['error'] as Map)['type'], 'InvalidValue');

          final badThumbType = await _dispatchAllowError(
            bridge,
            'ProbeTrackMetadata',
            {'source_path': demoPath, 'include_cover_thumbnail': 'yes'},
          );
          expect(badThumbType['code'], 400);
          expect((badThumbType['error'] as Map)['type'], 'InvalidValue');

          final nullDim = await _dispatchAllowError(
            bridge,
            'ProbeTrackMetadata',
            {'source_path': demoPath, 'cover_thumbnail_max_dim': null},
          );
          expect(nullDim['code'], 400);
          expect((nullDim['error'] as Map)['type'], 'InvalidValue');

          final badDimLow = await _dispatchAllowError(
            bridge,
            'ProbeTrackMetadata',
            {'source_path': demoPath, 'cover_thumbnail_max_dim': 16},
          );
          expect(badDimLow['code'], 400);
          expect((badDimLow['error'] as Map)['type'], 'OutOfRange');

          final badDimHigh = await _dispatchAllowError(
            bridge,
            'ProbeTrackMetadata',
            {'source_path': demoPath, 'cover_thumbnail_max_dim': 1024},
          );
          expect(badDimHigh['code'], 400);
          expect((badDimHigh['error'] as Map)['type'], 'OutOfRange');

          final badDimType = await _dispatchAllowError(
            bridge,
            'ProbeTrackMetadata',
            {'source_path': demoPath, 'cover_thumbnail_max_dim': '64'},
          );
          expect(badDimType['code'], 400);
          expect((badDimType['error'] as Map)['type'], 'InvalidValue');

          // ImportTrack negative boundary validation
          final importTabPath = await _dispatchAllowError(
            bridge,
            'ImportTrack',
            {'source_path': '/music/bad\tname.flac'},
          );
          expect(importTabPath['code'], 400);
          expect((importTabPath['error'] as Map)['type'], 'InvalidValue');

          final importTrailingNewline = await _dispatchAllowError(
            bridge,
            'ImportTrack',
            {'source_path': '$demoPath\n'},
          );
          expect(importTrailingNewline['code'], 400);
          expect(
            (importTrailingNewline['error'] as Map)['type'],
            'InvalidValue',
          );

          final importLeadingTab = await _dispatchAllowError(
            bridge,
            'ImportTrack',
            {'source_path': '\t$demoPath'},
          );
          expect(importLeadingTab['code'], 400);
          expect((importLeadingTab['error'] as Map)['type'], 'InvalidValue');

          final importBadNote = await _dispatchAllowError(
            bridge,
            'ImportTrack',
            {'source_path': demoPath, 'note': 'bad\x00note'},
          );
          expect(importBadNote['code'], 400);
          expect((importBadNote['error'] as Map)['type'], 'InvalidValue');

          for (final flagKey in const [
            'import_embedded_title',
            'import_embedded_artist',
            'import_embedded_album',
            'import_embedded_date',
            'import_embedded_cover',
            'import_embedded_lyrics',
          ]) {
            final nullFlagRes = await _dispatchAllowError(
              bridge,
              'ImportTrack',
              {'source_path': demoPath, flagKey: null},
            );
            expect(nullFlagRes['code'], 400, reason: '$flagKey: null');
            expect(
              (nullFlagRes['error'] as Map)['type'],
              'InvalidValue',
              reason: '$flagKey: null',
            );

            final wrongTypeRes = await _dispatchAllowError(
              bridge,
              'ImportTrack',
              {'source_path': demoPath, flagKey: 'true'},
            );
            expect(wrongTypeRes['code'], 400, reason: '$flagKey: string');
            expect(
              (wrongTypeRes['error'] as Map)['type'],
              'InvalidValue',
              reason: '$flagKey: string',
            );
          }

          // 4. Import with import_embedded_date=true populates recording_month/day consistently
          final importedWithDate = await bridge.executeCommand('ImportTrack', {
            'source_path': withDatePath,
            'import_embedded_date': true,
          });
          expect(importedWithDate['code'], 200);
          final withDateData = importedWithDate['data'] as Map<String, dynamic>;
          final hydratedRes = await bridge.executeCommand('GetTrack', {
            'id': withDateData['track_id'],
          });
          expect(hydratedRes['code'], 200);
          final hydratedTrack = hydratedRes['data'] as Map<String, dynamic>;
          expect(hydratedTrack['recording_year'], probe1.recordingYear);
          expect(hydratedTrack['recording_month'], probe1.recordingMonth);
          expect(hydratedTrack['recording_day'], probe1.recordingDay);

          // 5. Import with all 6 import_embedded_* flags false falls back to filename title and skips embedded relations
          final imported = await service.importTrack(
            sourcePath: demoPath,
            title: 'Ignored Title',
            artist: 'Ignored Artist',
            album: 'Ignored Album',
            importEmbeddedTitle: false,
            importEmbeddedArtist: false,
            importEmbeddedAlbum: false,
            importEmbeddedDate: false,
            importEmbeddedCover: false,
            importEmbeddedLyrics: false,
          );
          expect(imported.title, 'demo');
          expect(imported.artistName, isNull);
          expect(imported.albumTitle, isNull);

          // 6. Re-probe after import -> alreadyInCas flips to true
          final probeAfter = await service.probeTrackMetadata(demoPath);
          expect(probeAfter.alreadyInCas, isTrue);
        },
      );
    },
  );

  group('ImportCoverPreviewMode preference & SettingsView integration', () {
    test('SharedPreferencesService persists ImportCoverPreviewMode', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final service = SharedPreferencesService(prefs);

      expect(service.importCoverPreviewMode, ImportCoverPreviewMode.text);
      await service.setImportCoverPreviewMode(ImportCoverPreviewMode.thumbnail);
      expect(service.importCoverPreviewMode, ImportCoverPreviewMode.thumbnail);

      // Re-instantiate to verify persistence across reloads
      final reloaded = SharedPreferencesService(prefs);
      expect(reloaded.importCoverPreviewMode, ImportCoverPreviewMode.thumbnail);
    });

    testWidgets(
      'SettingsView allows switching Import Cover Preview mode and updates PreferencesService',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final prefs = InMemoryPreferencesService();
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
                tokens: LyraThemeTokens.dark(),
                themeModeNotifier: themeModeNotifier,
                child: Scaffold(body: SettingsView(preferencesService: prefs)),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Navigate to Interaction & Behavior section
        await tester.tap(find.text('Interaction & Behavior').first);
        await tester.pumpAndSettle();

        expect(find.text('Import Cover Preview'), findsOneWidget);
        expect(prefs.importCoverPreviewMode, ImportCoverPreviewMode.text);

        await tester.tap(
          find.byKey(const Key('import_cover_preview_thumbnail_tab')),
        );
        await tester.pumpAndSettle();

        expect(prefs.importCoverPreviewMode, ImportCoverPreviewMode.thumbnail);
      },
    );
  });
}
