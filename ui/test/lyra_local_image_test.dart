// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:ui/features/models/image_asset.dart';
import 'package:ui/widgets/lyra_local_image.dart';

// Minimal valid 1x1 transparent PNG
const _kOneByOnePngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';

void main() {
  group('LyraLocalImage & LyraCoverImage', () {
    late Directory tempDir;
    late File validImageFile;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('lyra_local_image_test_');
      validImageFile = File('${tempDir.path}/cover.png');
      await validImageFile.writeAsBytes(base64Decode(_kOneByOnePngBase64));
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    testWidgets('renders fallback when filePath is null or empty', (
      tester,
    ) async {
      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: LyraLocalImage(
            filePath: null,
            isMockMode: false,
            fallback: Icon(LucideIcons.disc),
          ),
        ),
      );

      expect(find.byIcon(LucideIcons.disc), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });

    testWidgets('renders fallback when file does not exist on disk', (
      tester,
    ) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: LyraLocalImage(
            filePath: '${tempDir.path}/does_not_exist.png',
            isMockMode: false,
            fallback: const Icon(LucideIcons.disc),
          ),
        ),
      );

      expect(find.byIcon(LucideIcons.disc), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });

    testWidgets('renders fallback in mock mode even when file exists on disk', (
      tester,
    ) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: LyraLocalImage(
            filePath: validImageFile.path,
            isMockMode: true,
            fallback: const Icon(LucideIcons.disc),
          ),
        ),
      );

      expect(find.byIcon(LucideIcons.disc), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });

    testWidgets(
      'renders Image.file on desktop when not in mock mode and file exists',
      (tester) async {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: LyraLocalImage(
              filePath: validImageFile.path,
              isMockMode: false,
              width: 64,
              height: 64,
              fallback: const Icon(LucideIcons.disc),
            ),
          ),
        );

        expect(find.byType(Image), findsOneWidget);
        expect(find.byIcon(LucideIcons.disc), findsNothing);
      },
    );

    testWidgets(
      'LyraCoverImage resolves async ImageAsset path and renders Image',
      (tester) async {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: LyraCoverImage(
              entityKey: 'album:alb-001',
              isMockMode: false,
              loader: () async => ImageAsset(
                imageHash: 'img-1',
                fileHash: 'file-1',
                filePath: validImageFile.path,
              ),
              fallback: const Icon(LucideIcons.disc),
            ),
          ),
        );

        await tester.pumpAndSettle();
        expect(find.byType(Image), findsOneWidget);
        expect(find.byIcon(LucideIcons.disc), findsNothing);
      },
    );

    testWidgets(
      'LyraCoverImage immediately clears stale artwork when entityKey changes while new cover loads',
      (tester) async {
        final pendingLoader = Completer<ImageAsset?>();

        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: LyraCoverImage(
              entityKey: 'track:trk-A',
              isMockMode: false,
              loader: () async => ImageAsset(
                imageHash: 'img-A',
                fileHash: 'file-A',
                filePath: validImageFile.path,
              ),
              fallback: const Icon(LucideIcons.disc),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(Image), findsOneWidget);

        // Switch to track B whose loader is still pending
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: LyraCoverImage(
              entityKey: 'track:trk-B',
              isMockMode: false,
              loader: () => pendingLoader.future,
              fallback: const Icon(LucideIcons.disc),
            ),
          ),
        );
        await tester.pump();

        // Previous track's image must be cleared immediately
        expect(find.byType(Image), findsNothing);
        expect(find.byIcon(LucideIcons.disc), findsOneWidget);

        pendingLoader.complete(null);
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'LyraCoverImage clears stale artwork and cancels in-flight loads when loader becomes null',
      (tester) async {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: LyraCoverImage(
              entityKey: 'track:trk-A',
              isMockMode: false,
              loader: () async => ImageAsset(
                imageHash: 'img-A',
                fileHash: 'file-A',
                filePath: validImageFile.path,
              ),
              fallback: const Icon(LucideIcons.disc),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(Image), findsOneWidget);

        // Rebuild with same entityKey & isMockMode, but loader removed (null)
        await tester.pumpWidget(
          const Directionality(
            textDirection: TextDirection.ltr,
            child: LyraCoverImage(
              entityKey: 'track:trk-A',
              isMockMode: false,
              loader: null,
              fallback: Icon(LucideIcons.disc),
            ),
          ),
        );
        await tester.pump();

        expect(find.byType(Image), findsNothing);
        expect(find.byIcon(LucideIcons.disc), findsOneWidget);

        // Now test canceling an in-flight loader when loader transitions to null
        final inflight = Completer<ImageAsset?>();
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: LyraCoverImage(
              entityKey: 'track:trk-A',
              isMockMode: false,
              loader: () => inflight.future,
              fallback: const Icon(LucideIcons.disc),
            ),
          ),
        );
        await tester.pump();

        await tester.pumpWidget(
          const Directionality(
            textDirection: TextDirection.ltr,
            child: LyraCoverImage(
              entityKey: 'track:trk-A',
              isMockMode: false,
              loader: null,
              fallback: Icon(LucideIcons.disc),
            ),
          ),
        );
        await tester.pump();

        inflight.complete(
          ImageAsset(
            imageHash: 'img-late',
            fileHash: 'file-late',
            filePath: validImageFile.path,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(Image), findsNothing);
        expect(find.byIcon(LucideIcons.disc), findsOneWidget);
      },
    );
  });
}
