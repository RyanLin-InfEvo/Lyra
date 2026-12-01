// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/core/bridge/mock_lyra_bridge.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/widgets/lyra_dialog.dart';
import 'package:ui/features/import/import_modal.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/services/core_music_service.dart';

Widget _buildImportModalTest({
  required VoidCallback onClose,
  bool? isMockMode,
  Future<String?> Function()? onPickFile,
  Future<({bool pickerAvailable, String? path})> Function()?
  onPickFileWithStatus,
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
    'Mock mode (isMockMode: true) routes simulated import through CoreMusicService and MockLyraBridge',
    (tester) async {
      final bridge = MockLyraBridge();
      await bridge.initialize(forceMock: true);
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
}
