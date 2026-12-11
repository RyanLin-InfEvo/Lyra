// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/core/bridge/mock_lyra_bridge.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/features/common/dialogs/dialogs.dart';
import 'package:ui/features/common/entity_context_menu.dart';
import 'package:ui/features/models/cover_tile_set.dart';
import 'package:ui/features/models/image_asset.dart';
import 'package:ui/features/services/core_music_service.dart';
import 'package:ui/features/services/music_service.dart';
import 'package:ui/platform/file_picker_io.dart';
import 'package:ui/platform/file_picker_stub.dart' as file_picker_stub;

Widget _buildHarness({required Widget child, bool darkMode = true}) {
  const factory = ShadcnFactory();
  final tokens = darkMode ? LyraThemeTokens.dark() : LyraThemeTokens.light();
  final themeModeNotifier = ValueNotifier<ThemeMode>(
    darkMode ? ThemeMode.dark : ThemeMode.light,
  );
  addTearDown(themeModeNotifier.dispose);

  return ShadApp(
    title: 'Cover Manager Dialog Test',
    debugShowCheckedModeBanner: false,
    home: ShadTheme(
      data: ShadThemeData(
        brightness: darkMode ? Brightness.dark : Brightness.light,
        colorScheme: darkMode
            ? const ShadZincColorScheme.dark()
            : const ShadZincColorScheme.light(),
      ),
      child: LyraDesignSystemScope(
        factory: factory,
        tokens: tokens,
        themeModeNotifier: themeModeNotifier,
        child: Scaffold(body: child),
      ),
    ),
  );
}

/// Configurable fake [MusicService] focused on cover/image RPCs for deterministic
/// unit & widget tests (including pagination, search, errors, and concurrency).
class _FakeImageMusicService extends CoreMusicService {
  final List<ImageAsset> entityImages;
  final List<ImageAsset> collectionCandidates;
  final List<ImageAsset> libraryImages;
  final Map<String, List<ImageAsset>>? entityImagesById;
  final Map<String, List<ImageAsset>>? collectionCandidatesById;

  final List<String> ingestedPaths = [];
  final List<({String entityId, String imageHash, String role, bool? replace})>
  setCalls = [];
  final List<({String entityId, String? imageHash, String? role})> unlinkCalls =
      [];
  final List<({int offset, int limit, String? entityId, String? search})>
  listCalls = [];

  Object? ingestError;
  Object? setError;
  Object? unlinkError;
  Completer<ImageAsset>? ingestGate;
  Completer<void>? ingestWaitGate;
  Completer<void>? setGate;
  Completer<void>? Function(String entityId)? entityImagesGateBuilder;
  Object? Function(String entityId)? entityImagesSyncErrorBuilder;
  Object? Function(String entityId)? entityImagesErrorBuilder;
  Object? Function({
    required int offset,
    required int limit,
    String? entityId,
    String? search,
  })?
  listSyncErrorBuilder;
  Completer<void>? Function({
    required int offset,
    required int limit,
    String? entityId,
    String? search,
  })?
  listGateBuilder;
  Object? Function({
    required int offset,
    required int limit,
    String? entityId,
    String? search,
  })?
  listErrorBuilder;
  ImagePage? Function({
    required int callIndex,
    required int offset,
    required int limit,
    String? entityId,
    String? search,
  })?
  listResponseOverride;
  bool _disposed = false;

  _FakeImageMusicService({
    required super.bridge,
    List<ImageAsset>? entityImages,
    List<ImageAsset>? collectionCandidates,
    List<ImageAsset>? libraryImages,
    Map<String, List<ImageAsset>>? entityImagesById,
    Map<String, List<ImageAsset>>? collectionCandidatesById,
  }) : entityImages = List<ImageAsset>.from(entityImages ?? const []),
       collectionCandidates = List<ImageAsset>.from(
         collectionCandidates ?? const [],
       ),
       libraryImages = List<ImageAsset>.from(libraryImages ?? const []),
       entityImagesById = entityImagesById?.map(
         (k, v) => MapEntry(k, List<ImageAsset>.from(v)),
       ),
       collectionCandidatesById = collectionCandidatesById?.map(
         (k, v) => MapEntry(k, List<ImageAsset>.from(v)),
       ) {
    addTearDown(dispose);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    super.dispose();
  }

  @override
  Future<List<ImageAsset>> getEntityImages(String entityId, {String? role}) {
    final syncError = entityImagesSyncErrorBuilder?.call(entityId);
    if (syncError != null) {
      throw syncError;
    }
    return _getEntityImagesAsync(entityId, role: role);
  }

  Future<List<ImageAsset>> _getEntityImagesAsync(
    String entityId, {
    String? role,
  }) async {
    final gate = entityImagesGateBuilder?.call(entityId);
    if (gate != null) {
      await gate.future;
    }
    final error = entityImagesErrorBuilder?.call(entityId);
    if (error != null) {
      throw error;
    }
    final source = entityImagesById?[entityId] ?? entityImages;
    if (role == null || role.isEmpty) {
      return List<ImageAsset>.from(source);
    }
    return source.where((e) => (e.role ?? '') == role).toList(growable: false);
  }

  @override
  Future<ImagePage> listImages({
    int offset = 0,
    int limit = 50,
    String? entityId,
    String? search,
  }) {
    final syncError = listSyncErrorBuilder?.call(
      offset: offset,
      limit: limit,
      entityId: entityId,
      search: search,
    );
    if (syncError != null) {
      throw syncError;
    }
    return _listImagesAsync(
      offset: offset,
      limit: limit,
      entityId: entityId,
      search: search,
    );
  }

  Future<ImagePage> _listImagesAsync({
    int offset = 0,
    int limit = 50,
    String? entityId,
    String? search,
  }) async {
    final callIndex = listCalls.length;
    listCalls.add((
      offset: offset,
      limit: limit,
      entityId: entityId,
      search: search,
    ));
    if (limit < 1 || limit > 200) {
      throw StateError('OutOfRange: limit $limit exceeds maximum 200');
    }
    final gate = listGateBuilder?.call(
      offset: offset,
      limit: limit,
      entityId: entityId,
      search: search,
    );
    if (gate != null) {
      await gate.future;
    }
    final error = listErrorBuilder?.call(
      offset: offset,
      limit: limit,
      entityId: entityId,
      search: search,
    );
    if (error != null) {
      throw error;
    }
    final override = listResponseOverride?.call(
      callIndex: callIndex,
      offset: offset,
      limit: limit,
      entityId: entityId,
      search: search,
    );
    if (override != null) {
      return override;
    }
    final rawSource = (entityId != null && entityId.isNotEmpty)
        ? (collectionCandidatesById?[entityId] ?? collectionCandidates)
        : libraryImages;
    final query = search?.trim().toLowerCase() ?? '';
    final source = query.isEmpty
        ? rawSource
        : rawSource
              .where(
                (e) =>
                    e.imageHash.toLowerCase().contains(query) ||
                    (e.sourceLabel ?? '').toLowerCase().contains(query),
              )
              .toList(growable: false);
    final start = offset.clamp(0, source.length);
    final end = (start + limit).clamp(0, source.length);
    return ImagePage(
      items: source.sublist(start, end),
      total: source.length,
      offset: offset,
      limit: limit,
    );
  }

  @override
  Future<ImageAsset> ingestImage(
    String sourcePath, {
    String sourceType = 'local_import',
    String? note,
  }) async {
    ingestedPaths.add(sourcePath);
    if (ingestError != null) {
      throw ingestError!;
    }
    if (ingestGate != null) {
      return ingestGate!.future;
    }
    if (ingestWaitGate != null) {
      await ingestWaitGate!.future;
    }
    final hash = 'ingested_${ingestedPaths.length.toString().padLeft(4, '0')}';
    final asset = ImageAsset(
      imageHash: hash,
      fileHash: 'file_$hash',
      width: 1200,
      height: 1200,
      dominantColor: '#3B82F6',
      filePath: sourcePath,
    );
    if (!libraryImages.any((e) => e.imageHash == hash)) {
      libraryImages.insert(0, asset);
    }
    return asset;
  }

  @override
  Future<ImageAsset> setEntityImage({
    required String entityId,
    required String imageHash,
    required String role,
    bool? replaceRole,
  }) async {
    setCalls.add((
      entityId: entityId,
      imageHash: imageHash,
      role: role,
      replace: replaceRole,
    ));
    if (setGate != null) {
      await setGate!.future;
    }
    if (setError != null) {
      throw setError!;
    }
    final target = entityImagesById != null
        ? (entityImagesById![entityId] ??= <ImageAsset>[])
        : entityImages;
    final candidates =
        collectionCandidatesById?[entityId] ?? collectionCandidates;
    if (replaceRole ?? false) {
      target.removeWhere((e) => e.role == role);
    }
    final match = libraryImages
        .followedBy(candidates)
        .firstWhere(
          (e) => e.imageHash == imageHash,
          orElse: () => ImageAsset(
            imageHash: imageHash,
            fileHash: 'file_$imageHash',
            width: 800,
            height: 800,
          ),
        );
    final linked = match.copyWith(role: role, isCustom: true);
    target.add(linked);
    return linked;
  }

  @override
  Future<int> unlinkEntityImage({
    required String entityId,
    String? imageHash,
    String? role,
  }) async {
    unlinkCalls.add((entityId: entityId, imageHash: imageHash, role: role));
    if (unlinkError != null) {
      throw unlinkError!;
    }
    final target = entityImagesById != null
        ? entityImagesById![entityId]
        : entityImages;
    if (target == null) {
      return 0;
    }
    final before = target.length;
    target.removeWhere((e) {
      final hashMatches = imageHash == null || e.imageHash == imageHash;
      final roleMatches = role == null || e.role == role;
      return hashMatches && roleMatches;
    });
    return before - target.length;
  }
}

ImageAsset _img(
  String hash, {
  String? role,
  String color = '#2563EB',
  String? sourceLabel,
}) {
  return ImageAsset(
    imageHash: hash,
    fileHash: 'f_$hash',
    width: 1000,
    height: 1000,
    dominantColor: color,
    role: role,
    sourceLabel: sourceLabel,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Platform pickImageFile', () {
    test(
      'uses zenity image filter on Linux and does not fall back on cancel',
      () async {
        final invoked = <String>[];
        List<String>? capturedArgs;
        final res = await pickImageFileWithRunnerDetailed(
          isLinux: true,
          isMacOS: false,
          runner: (exe, args) async {
            invoked.add(exe);
            capturedArgs = args;
            return ProcessResult(0, 1, '', '');
          },
        );

        expect(res.pickerAvailable, isTrue);
        expect(res.path, isNull);
        expect(invoked, equals(['zenity']));
        expect(capturedArgs, isNotNull);
        final joined = capturedArgs!.join(' ');
        expect(joined, contains('*.png'));
        expect(joined, contains('*.jpg'));
        expect(joined, contains('*.jpeg'));
        expect(joined, contains('*.webp'));
        expect(joined, contains('*.gif'));
        expect(joined, contains('*.bmp'));
        expect(joined, contains('*.tiff'));
        expect(joined, contains('*.avif'));
        expect(joined, contains('*.heic'));
      },
    );

    test(
      'falls back to kdialog only when zenity binary is missing on Linux',
      () async {
        final invoked = <String>[];
        final res = await pickImageFileWithRunnerDetailed(
          isLinux: true,
          isMacOS: false,
          runner: (exe, args) async {
            invoked.add(exe);
            if (exe == 'zenity') {
              throw const ProcessException('zenity', [], 'missing', 2);
            }
            expect(args.join(' '), contains('*.webp'));
            return ProcessResult(0, 0, '/covers/album.webp\n', '');
          },
        );

        expect(invoked, equals(['zenity', 'kdialog']));
        expect(res.pickerAvailable, isTrue);
        expect(res.path, '/covers/album.webp');
      },
    );

    test('uses osascript image UTI filter on macOS', () async {
      final res = await pickImageFileWithRunnerDetailed(
        isLinux: false,
        isMacOS: true,
        runner: (exe, args) async {
          expect(exe, 'osascript');
          expect(args.join(' '), contains('public.image'));
          return ProcessResult(0, 0, '/Users/ryan/cover.png\n', '');
        },
      );

      expect(res.pickerAvailable, isTrue);
      expect(res.path, '/Users/ryan/cover.png');
    });

    test('web stub returns null safely and matches image extensions', () async {
      expect(await file_picker_stub.pickImageFile(), isNull);
      final status = await file_picker_stub.pickImageFileWithStatus();
      expect(status.pickerAvailable, isFalse);
      expect(status.path, isNull);

      expect(file_picker_stub.isSupportedImageFilePath('/a/b.PNG'), isTrue);
      expect(file_picker_stub.isSupportedImageFilePath('/a/b.heic'), isTrue);
      expect(file_picker_stub.isSupportedImageFilePath('/a/b.avif'), isTrue);
      expect(file_picker_stub.isSupportedImageFilePath('/a/.png'), isFalse);
      expect(file_picker_stub.isSupportedImageFilePath('/a/b.flac'), isFalse);
    });
  });

  group('CoverManagerDialog', () {
    late MockLyraBridge bridge;

    setUp(() async {
      bridge = MockLyraBridge();
      await bridge.initialize(forceMock: true);
    });

    tearDown(() async {
      await bridge.dispose();
    });

    testWidgets(
      'Primary Cover tab: displays Cover & Images title, uploads local image, sets front role, and resets to auto',
      (tester) async {
        final service = _FakeImageMusicService(
          bridge: bridge,
          collectionCandidates: [_img('cand_001', sourceLabel: 'Kind of Blue')],
          libraryImages: [_img('lib_001'), _img('lib_002')],
        );
        var changeCount = 0;

        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: service,
              entityId: 'pl-1',
              entityType: 'playlist',
              entityTitle: 'Late Night Jazz',
              onPickImageFile: () async => '/tmp/custom_cover.png',
              onChanged: () => changeCount++,
              onClose: () {},
              isMockMode: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Cover & Images'), findsOneWidget);
        expect(find.text('Manage Artwork'), findsNothing);
        expect(find.text('Automatic'), findsOneWidget);
        expect(find.text('1 image'), findsOneWidget);

        // Tap Upload Image
        await tester.tap(
          find.byKey(const Key('cover_manager_upload_primary_button')).first,
        );
        await tester.pumpAndSettle();

        expect(service.ingestedPaths, equals(['/tmp/custom_cover.png']));
        expect(service.setCalls.length, 1);
        expect(service.setCalls.first.entityId, 'pl-1');
        expect(service.setCalls.first.role, 'front');
        expect(service.setCalls.first.replace, isTrue);
        expect(changeCount, 1);
        expect(find.text('Custom Cover'), findsOneWidget);

        // Tap Reset to Auto
        await tester.tap(
          find.byKey(const Key('cover_manager_reset_auto_button')).first,
        );
        await tester.pumpAndSettle();

        expect(service.unlinkCalls.length, 1);
        expect(service.unlinkCalls.first.entityId, 'pl-1');
        expect(service.unlinkCalls.first.role, 'front');
        expect(service.unlinkCalls.first.imageHash, isNull);
        expect(changeCount, 2);
        expect(find.text('Automatic'), findsOneWidget);
      },
    );

    testWidgets('uses artist_avatar as primary role for artist entities', (
      tester,
    ) async {
      final service = _FakeImageMusicService(
        bridge: bridge,
        collectionCandidates: [_img('artist_cand_1')],
        libraryImages: [_img('lib_artist_1')],
      );

      await tester.pumpWidget(
        _buildHarness(
          child: CoverManagerDialog(
            musicService: service,
            entityId: 'art-1',
            entityType: 'artist',
            entityTitle: 'Miles Davis',
            onPickImageFile: () async => '/tmp/miles.jpg',
            onClose: () {},
            isMockMode: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('cover_manager_upload_primary_button')).first,
      );
      await tester.pumpAndSettle();

      expect(service.setCalls.single.role, 'artist_avatar');
      expect(service.setCalls.single.replace, isTrue);
      expect(find.text('Custom Cover'), findsOneWidget);
    });

    testWidgets(
      'virtualized grid paginates BOTH This Collection and All Library with smart count labels',
      (tester) async {
        final candidates = List<ImageAsset>.generate(
          55,
          (i) => _img('cand_${i.toString().padLeft(3, '0')}'),
        );
        final library = List<ImageAsset>.generate(
          50,
          (i) => _img('lib_${i.toString().padLeft(3, '0')}'),
        );
        final service = _FakeImageMusicService(
          bridge: bridge,
          collectionCandidates: candidates,
          libraryImages: library,
        );

        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: service,
              entityId: 'alb-1',
              entityType: 'album',
              entityTitle: 'Kind of Blue',
              onClose: () {},
              isMockMode: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Initially on This Collection (55) with 40 loaded -> shows "40 of 55"
        expect(find.text('This Collection (55)'), findsOneWidget);
        expect(find.text('All Library (50)'), findsOneWidget);
        expect(find.text('40 of 55'), findsOneWidget);

        // Scroll down in the virtualized grid to trigger infinite scroll / Load More
        await tester.drag(
          find.byKey(const Key('cover_manager_candidate_grid')),
          const Offset(0, -1500),
        );
        await tester.pumpAndSettle();

        // Scroll back to top to inspect updated header count ("55 images")
        await tester.drag(
          find.byKey(const Key('cover_manager_candidate_grid')),
          const Offset(0, 1500),
        );
        await tester.pumpAndSettle();
        expect(find.text('55 images'), findsOneWidget);

        // Switch to All Library (50) -> 40 of 50 loaded
        await tester.tap(find.byKey(const Key('cover_manager_source_library')));
        await tester.pumpAndSettle();
        expect(find.text('40 of 50'), findsOneWidget);

        // Drag to bottom -> infinite scroll loads remaining 10 -> scroll back to top -> "50 images"
        await tester.drag(
          find.byKey(const Key('cover_manager_library_grid')),
          const Offset(0, -1500),
        );
        await tester.pumpAndSettle();
        await tester.drag(
          find.byKey(const Key('cover_manager_library_grid')),
          const Offset(0, 1500),
        );
        await tester.pumpAndSettle();
        expect(find.text('50 images'), findsOneWidget);
      },
    );

    testWidgets(
      'search field debounces 250ms, forwards search param to listImages, and clears cleanly',
      (tester) async {
        final service = _FakeImageMusicService(
          bridge: bridge,
          collectionCandidates: [
            _img('cand_1', sourceLabel: 'Kind of Blue'),
            _img('cand_2', sourceLabel: 'Bitches Brew'),
          ],
          libraryImages: [
            _img('lib_1', sourceLabel: 'Kind of Blue'),
            _img('lib_2', sourceLabel: 'A Love Supreme'),
          ],
        );

        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: service,
              entityId: 'pl-search',
              entityType: 'playlist',
              entityTitle: 'Jazz Classics',
              onClose: () {},
              isMockMode: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final initialListCount = service.listCalls.length;
        await tester.enterText(
          find.byKey(const Key('cover_manager_search_input')),
          'Blue',
        );
        await tester.pump(const Duration(milliseconds: 100));
        // Still debouncing — no RPC fired yet
        expect(service.listCalls.length, initialListCount);

        // Advance past 250ms debounce
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();

        expect(service.listCalls.any((c) => c.search == 'Blue'), isTrue);
        expect(find.text('This Collection (1)'), findsOneWidget);
        expect(find.text('All Library (1)'), findsOneWidget);
        expect(find.text('1 image'), findsOneWidget);

        // Clear search
        await tester.tap(
          find.byKey(const Key('cover_manager_search_clear_button')),
        );
        await tester.pumpAndSettle();
        expect(find.text('This Collection (2)'), findsOneWidget);
        expect(find.text('2 images'), findsOneWidget);
      },
    );

    testWidgets(
      'segmented tab switcher has distinct high-contrast decoration in Light and Dark modes',
      (tester) async {
        final service = _FakeImageMusicService(bridge: bridge);

        for (final darkMode in [false, true]) {
          await tester.pumpWidget(
            _buildHarness(
              darkMode: darkMode,
              child: CoverManagerDialog(
                musicService: service,
                entityId: 'pl-theme',
                entityType: 'playlist',
                entityTitle: 'Theme Test',
                onClose: () {},
                isMockMode: true,
              ),
            ),
          );
          await tester.pumpAndSettle();

          final track = tester.widget<DecoratedBox>(
            find.byKey(const Key('cover_manager_tab_track')),
          );
          final trackDecoration = track.decoration as BoxDecoration;
          expect(
            trackDecoration.color,
            darkMode ? LyraColors.charcoal950 : LyraColors.zinc100,
          );

          final selectedContainer = tester.widget<Container>(
            find.descendant(
              of: find.byKey(const Key('cover_manager_tab_primary')),
              matching: find.byType(Container),
            ),
          );
          final selectedDecoration =
              selectedContainer.decoration! as BoxDecoration;
          expect(
            selectedDecoration.color,
            darkMode
                ? LyraColors.charcoal750
                : LyraThemeTokens.light().background,
          );
          expect(selectedDecoration.color, isNot(trackDecoration.color));
        }
      },
    );

    testWidgets(
      'Roles & Gallery tab displays entity-appropriate roles and supports upload, library pick, and unlink',
      (tester) async {
        final service = _FakeImageMusicService(
          bridge: bridge,
          entityImages: [_img('existing_back', role: 'back')],
          libraryImages: [_img('lib_leaflet_1', sourceLabel: 'Booklet Scan')],
        );

        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: service,
              entityId: 'alb-2',
              entityType: 'album',
              entityTitle: 'A Love Supreme',
              onPickImageFile: () async => '/tmp/disc.png',
              onClose: () {},
              isMockMode: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch to Roles & Gallery tab
        await tester.tap(find.byKey(const Key('cover_manager_tab_roles')));
        await tester.pumpAndSettle();

        // Album role slots
        expect(find.text('Front Cover'), findsOneWidget);
        expect(find.text('Back Cover'), findsOneWidget);
        expect(find.text('Disc / Vinyl'), findsOneWidget);

        // Unlink existing back cover
        await tester.tap(
          find.byKey(const Key('cover_manager_unlink_back_existing_back')),
        );
        await tester.pumpAndSettle();
        expect(service.unlinkCalls.last.imageHash, 'existing_back');
        expect(service.unlinkCalls.last.role, 'back');

        // Upload into Disc / Vinyl (multi-image gallery role: replaceRole == false)
        final uploadMedium = find
            .byKey(const Key('cover_manager_role_upload_medium'))
            .first;
        await tester.ensureVisible(uploadMedium);
        await tester.pumpAndSettle();
        await tester.tap(uploadMedium);
        await tester.pumpAndSettle();
        expect(service.setCalls.last.role, 'medium');
        expect(service.setCalls.last.replace, isFalse);

        // Scroll roles list down to reveal Booklet / Leaflet and pick from library
        await tester.drag(find.byType(ListView), const Offset(0, -300));
        await tester.pumpAndSettle();
        expect(find.text('Booklet / Leaflet'), findsOneWidget);
        final pickLeaflet = find
            .byKey(const Key('cover_manager_role_pick_library_leaflet'))
            .first;
        await tester.ensureVisible(pickLeaflet);
        await tester.pumpAndSettle();
        await tester.tap(pickLeaflet);
        await tester.pumpAndSettle();

        expect(
          find.text('Select Library Image for Booklet / Leaflet'),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('cover_manager_role_library_lib_leaflet_1')),
        );
        await tester.pumpAndSettle();

        expect(service.setCalls.last.imageHash, 'lib_leaflet_1');
        expect(service.setCalls.last.role, 'leaflet');
        expect(service.setCalls.last.replace, isFalse);
      },
    );

    testWidgets('shows artist and work role slots on Roles & Gallery tab', (
      tester,
    ) async {
      final service = _FakeImageMusicService(bridge: bridge);

      await tester.pumpWidget(
        _buildHarness(
          child: CoverManagerDialog(
            musicService: service,
            entityId: 'art-2',
            entityType: 'artist',
            entityTitle: 'Bill Evans',
            onClose: () {},
            isMockMode: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('cover_manager_tab_roles')));
      await tester.pumpAndSettle();

      expect(find.text('Avatar'), findsOneWidget);
      expect(find.text('Banner'), findsOneWidget);
      expect(find.text('Logo'), findsOneWidget);
      expect(find.text('Live Photos'), findsOneWidget);

      // Work entity type
      await tester.pumpWidget(
        _buildHarness(
          child: CoverManagerDialog(
            musicService: service,
            entityId: 'wrk-1',
            entityType: 'work',
            entityTitle: 'Goldberg Variations',
            onClose: () {},
            isMockMode: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('cover_manager_tab_roles')));
      await tester.pumpAndSettle();

      expect(find.text('Cover'), findsOneWidget);
      expect(find.text('Score / Liner Notes'), findsOneWidget);
      expect(find.text('Other'), findsOneWidget);
    });

    testWidgets(
      'surfaces inline error banner on failure and dismisses cleanly',
      (tester) async {
        final service = _FakeImageMusicService(bridge: bridge)
          ..ingestError = StateError('corrupt image file');

        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: service,
              entityId: 'tag-1',
              entityType: 'tag',
              entityTitle: 'Audiophile',
              onPickImageFile: () async => '/tmp/bad.png',
              onClose: () {},
              isMockMode: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('cover_manager_upload_primary_button')).first,
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('cover_manager_error_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('corrupt image file'), findsOneWidget);

        await tester.tap(find.byKey(const Key('cover_manager_error_dismiss')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('cover_manager_error_banner')),
          findsNothing,
        );
      },
    );

    testWidgets('showCoverManagerDialog opens modal and returns changed flag', (
      tester,
    ) async {
      final service = _FakeImageMusicService(
        bridge: bridge,
        libraryImages: [_img('lib_modal_1')],
      );
      bool? dialogResult;

      await tester.pumpWidget(
        _buildHarness(
          child: Builder(
            builder: (context) => GestureDetector(
              key: const Key('open_cover_manager_trigger'),
              onTap: () async {
                dialogResult = await showCoverManagerDialog(
                  context: context,
                  musicService: service,
                  entityId: 'trk-1',
                  entityType: 'track',
                  entityTitle: 'So What',
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('open_cover_manager_trigger')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('cover_manager_dialog')), findsOneWidget);

      await tester.tap(
        find.byKey(const Key('cover_manager_library_lib_modal_1')),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('cover_manager_done_button')).first,
      );
      await tester.pumpAndSettle();

      expect(dialogResult, isTrue);
    });

    testWidgets(
      'does not overflow on compact viewport, supports Esc, and disposes cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(380, 440);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final service = _FakeImageMusicService(
          bridge: bridge,
          collectionCandidates: [_img('c1'), _img('c2')],
          libraryImages: [_img('l1'), _img('l2')],
        );
        var closed = false;

        await tester.pumpWidget(
          _buildHarness(
            darkMode: false,
            child: CoverManagerDialog(
              musicService: service,
              entityId: 'pl-compact',
              entityType: 'playlist',
              entityTitle: 'Compact Viewport Playlist With Long Title',
              onClose: () => closed = true,
              isMockMode: true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(closed, isTrue);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'clamps ListImages limit to <= 200 on post-upload refresh with > 200 library images',
      (tester) async {
        final library = List<ImageAsset>.generate(
          220,
          (i) => _img('lib_${i.toString().padLeft(3, '0')}'),
        );
        final service = _FakeImageMusicService(
          bridge: bridge,
          libraryImages: library,
        );

        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: service,
              entityId: 'pl-big',
              entityType: 'playlist',
              entityTitle: 'Large Library Playlist',
              onPickImageFile: () async => '/tmp/new_cover.png',
              onClose: () {},
              isMockMode: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Paginate via infinite scroll until > 200 images are loaded
        for (var i = 0; i < 6; i++) {
          await tester.drag(
            find.byKey(const Key('cover_manager_library_grid')),
            const Offset(0, -1500),
          );
          await tester.pumpAndSettle();
        }

        // Scroll back to top so header count & Upload Image button are visible
        await tester.drag(
          find.byKey(const Key('cover_manager_library_grid')),
          const Offset(0, 9000),
        );
        await tester.pumpAndSettle();
        expect(find.text('220 images'), findsOneWidget);

        final uploadBtn = find
            .byKey(const Key('cover_manager_upload_primary_button'))
            .first;
        await tester.tap(uploadBtn);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('cover_manager_error_banner')),
          findsNothing,
        );
        expect(service.listCalls.every((c) => c.limit <= 200), isTrue);
        expect(find.text('Custom Cover'), findsOneWidget);
      },
    );

    testWidgets(
      'recognizes thumbnail role as custom primary cover for playlist/tag and unlinks it on Reset to Auto',
      (tester) async {
        final service = _FakeImageMusicService(
          bridge: bridge,
          entityImages: [_img('thumb_001', role: 'thumbnail')],
        );

        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: service,
              entityId: 'tag-thumb',
              entityType: 'tag',
              entityTitle: 'Jazz',
              onClose: () {},
              isMockMode: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Custom Cover'), findsOneWidget);

        await tester.tap(
          find.byKey(const Key('cover_manager_reset_auto_button')).first,
        );
        await tester.pumpAndSettle();

        expect(service.unlinkCalls.any((c) => c.role == 'thumbnail'), isTrue);
        expect(find.text('Automatic'), findsOneWidget);
      },
    );

    testWidgets(
      'surfaces inline error banner when native file picker is unavailable',
      (tester) async {
        final service = _FakeImageMusicService(bridge: bridge);

        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: service,
              entityId: 'pl-nopicker',
              entityType: 'playlist',
              entityTitle: 'No Picker Playlist',
              onPickImageFileWithStatus: () async =>
                  (pickerAvailable: false, path: null),
              onClose: () {},
              isMockMode: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('cover_manager_upload_primary_button')).first,
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('cover_manager_error_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('picker'), findsOneWidget);
        expect(service.ingestedPaths, isEmpty);
      },
    );

    testWidgets('refreshes collection candidates after mutation', (
      tester,
    ) async {
      final service = _FakeImageMusicService(
        bridge: bridge,
        collectionCandidates: [_img('cand_initial')],
        libraryImages: [_img('lib_new_cand')],
      );

      await tester.pumpWidget(
        _buildHarness(
          child: CoverManagerDialog(
            musicService: service,
            entityId: 'pl-refresh',
            entityType: 'playlist',
            entityTitle: 'Refresh Test',
            onClose: () {},
            isMockMode: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to All Library, simulate Core returning newly linked direct image in candidates
      await tester.tap(find.byKey(const Key('cover_manager_source_library')));
      await tester.pumpAndSettle();
      service.collectionCandidates.add(_img('lib_new_cand'));

      final libTile = find.byKey(
        const Key('cover_manager_library_lib_new_cand'),
      );
      await tester.tap(libTile);
      await tester.pumpAndSettle();

      expect(find.text('This Collection (2)'), findsOneWidget);
    });

    testWidgets(
      'search preempting in-flight This Collection Load More clears flag immediately and keeps newer Load More locked when stale completes',
      (tester) async {
        final staleLoadMoreGate = Completer<void>();
        final activeLoadMoreGate = Completer<void>();
        final candidates = <ImageAsset>[
          ...List<ImageAsset>.generate(
            5,
            (i) => _img('other_col_$i', sourceLabel: 'Other Genre'),
          ),
          ...List<ImageAsset>.generate(
            55,
            (i) => _img(
              'cand_${i.toString().padLeft(3, '0')}',
              sourceLabel: 'Jazz Set',
            ),
          ),
        ];
        final service =
            _FakeImageMusicService(
                bridge: bridge,
                collectionCandidates: candidates,
              )
              ..listGateBuilder =
                  ({
                    required int offset,
                    required int limit,
                    String? entityId,
                    String? search,
                  }) {
                    if (entityId == 'pl-race-col' && offset == 40) {
                      if (search == null) return staleLoadMoreGate;
                      if (search == 'Jazz') return activeLoadMoreGate;
                    }
                    return null;
                  };

        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: service,
              entityId: 'pl-race-col',
              entityType: 'playlist',
              entityTitle: 'Collection Race Playlist',
              onClose: () {},
              isMockMode: true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('40 of 60'), findsOneWidget);

        // Trigger initial Load More (remains pending across search preemption).
        await tester.drag(
          find.byKey(const Key('cover_manager_candidate_grid')),
          const Offset(0, -1500),
        );
        await tester.pump();
        expect(
          service.listCalls
              .where(
                (c) =>
                    c.entityId == 'pl-race-col' &&
                    c.offset == 40 &&
                    c.search == null,
              )
              .length,
          1,
        );
        expect(staleLoadMoreGate.isCompleted, isFalse);

        // Scroll back to reveal search input while stale Load More is still in flight.
        await tester.drag(
          find.byKey(const Key('cover_manager_candidate_grid')),
          const Offset(0, 1500),
        );
        await tester.pump();

        // Preempt with a search whose total (55) differs from unfiltered total (60).
        await tester.enterText(
          find.byKey(const Key('cover_manager_search_input')),
          'Jazz',
        );
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        await tester.pump();
        expect(find.text('40 of 55'), findsOneWidget);
        expect(staleLoadMoreGate.isCompleted, isFalse);

        // Start paginating filtered results BEFORE the stale Load More resolves.
        await tester.drag(
          find.byKey(const Key('cover_manager_candidate_grid')),
          const Offset(0, -1500),
        );
        await tester.pump();
        expect(
          service.listCalls
              .where(
                (c) =>
                    c.entityId == 'pl-race-col' &&
                    c.offset == 40 &&
                    c.search == 'Jazz',
              )
              .length,
          1,
        );
        expect(find.text('Load More'), findsNothing);

        // Resolve the stale Load More mid-flight; it must NOT clear the active loading flag
        // or append/clobber filtered items.
        staleLoadMoreGate.complete();
        await tester.pump();
        await tester.pump();
        expect(find.text('Load More'), findsNothing);

        // Another scroll while activeLoadMoreGate is pending must NOT issue a duplicate call.
        await tester.drag(
          find.byKey(const Key('cover_manager_candidate_grid')),
          const Offset(0, -600),
        );
        await tester.pump();
        expect(
          service.listCalls
              .where(
                (c) =>
                    c.entityId == 'pl-race-col' &&
                    c.offset == 40 &&
                    c.search == 'Jazz',
              )
              .length,
          1,
        );

        // Complete the active filtered Load More and verify final count.
        activeLoadMoreGate.complete();
        await tester.pumpAndSettle();
        await tester.drag(
          find.byKey(const Key('cover_manager_candidate_grid')),
          const Offset(0, 1800),
        );
        await tester.pumpAndSettle();
        expect(find.text('55 images'), findsOneWidget);
      },
    );

    testWidgets(
      'search preempting in-flight All Library Load More clears flag immediately and ignores mid-flight stale error',
      (tester) async {
        final staleLoadMoreGate = Completer<void>();
        final activeLoadMoreGate = Completer<void>();
        final library = <ImageAsset>[
          ...List<ImageAsset>.generate(
            5,
            (i) => _img('other_lib_$i', sourceLabel: 'Other Label'),
          ),
          ...List<ImageAsset>.generate(
            50,
            (i) => _img(
              'lib_${i.toString().padLeft(3, '0')}',
              sourceLabel: 'Blue Note',
            ),
          ),
        ];
        final service =
            _FakeImageMusicService(bridge: bridge, libraryImages: library)
              ..listGateBuilder =
                  ({
                    required int offset,
                    required int limit,
                    String? entityId,
                    String? search,
                  }) {
                    if (entityId == null && offset == 40) {
                      if (search == null) return staleLoadMoreGate;
                      if (search == 'Blue') return activeLoadMoreGate;
                    }
                    return null;
                  };

        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: service,
              entityId: 'pl-race-lib',
              entityType: 'playlist',
              entityTitle: 'Library Race Playlist',
              onClose: () {},
              isMockMode: true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('40 of 55'), findsOneWidget);

        // Trigger initial All Library Load More (remains pending across preemption).
        await tester.drag(
          find.byKey(const Key('cover_manager_library_grid')),
          const Offset(0, -1500),
        );
        await tester.pump();
        expect(
          service.listCalls
              .where(
                (c) => c.entityId == null && c.offset == 40 && c.search == null,
              )
              .length,
          1,
        );
        expect(staleLoadMoreGate.isCompleted, isFalse);

        // Scroll back up while stale Load More is in flight and preempt with search.
        await tester.drag(
          find.byKey(const Key('cover_manager_library_grid')),
          const Offset(0, 1500),
        );
        await tester.pump();

        await tester.enterText(
          find.byKey(const Key('cover_manager_search_input')),
          'Blue',
        );
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        await tester.pump();
        expect(find.text('40 of 50'), findsOneWidget);
        expect(staleLoadMoreGate.isCompleted, isFalse);

        // Trigger filtered Load More BEFORE the stale Load More fails.
        await tester.drag(
          find.byKey(const Key('cover_manager_library_grid')),
          const Offset(0, -1500),
        );
        await tester.pump();
        expect(
          service.listCalls
              .where(
                (c) =>
                    c.entityId == null && c.offset == 40 && c.search == 'Blue',
              )
              .length,
          1,
        );
        expect(find.text('Load More'), findsNothing);

        // Fail the stale Load More mid-flight; it must not surface an error or unlock duplicates.
        staleLoadMoreGate.completeError(StateError('stale load more failure'));
        await tester.pump();
        await tester.pump();
        expect(
          find.byKey(const Key('cover_manager_error_banner')),
          findsNothing,
        );
        expect(find.text('Load More'), findsNothing);

        await tester.drag(
          find.byKey(const Key('cover_manager_library_grid')),
          const Offset(0, -600),
        );
        await tester.pump();
        expect(
          service.listCalls
              .where(
                (c) =>
                    c.entityId == null && c.offset == 40 && c.search == 'Blue',
              )
              .length,
          1,
        );

        // Complete the active filtered Load More and verify final count.
        activeLoadMoreGate.complete();
        await tester.pumpAndSettle();
        await tester.drag(
          find.byKey(const Key('cover_manager_library_grid')),
          const Offset(0, 1800),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('cover_manager_error_banner')),
          findsNothing,
        );
        expect(find.text('50 images'), findsOneWidget);
      },
    );

    testWidgets(
      'search completing during pending post-mutation refresh is preserved while custom cover status still updates',
      (tester) async {
        final service = _FakeImageMusicService(
          bridge: bridge,
          collectionCandidates: [
            _img('cand_001', sourceLabel: 'Kind of Blue'),
            _img('cand_002', sourceLabel: 'Miles Ahead'),
          ],
          libraryImages: [
            _img('lib_001', sourceLabel: 'Blue Train'),
            _img('lib_002', sourceLabel: 'Miles Smiles'),
          ],
        );

        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: service,
              entityId: 'pl-1',
              entityType: 'playlist',
              entityTitle: 'Jazz Essentials',
              isMockMode: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final refreshEntityGate = Completer<void>();
        final refreshCollectionGate = Completer<void>();
        service.entityImagesGateBuilder = (_) => refreshEntityGate;
        service.listGateBuilder =
            ({required offset, required limit, entityId, search}) {
              if (entityId == 'pl-1' && search == null) {
                return refreshCollectionGate;
              }
              return null;
            };

        await tester.tap(
          find.byKey(const Key('cover_manager_candidate_cand_001')),
        );
        await tester.pump();
        await tester.pump();

        // Issue and complete a newer search while the post-mutation refresh is pending.
        await tester.enterText(
          find.byKey(const Key('cover_manager_search_input')),
          'Miles',
        );
        await tester.pump(const Duration(milliseconds: 260));
        await tester.pump(const Duration(milliseconds: 50));

        expect(
          find.byKey(const Key('cover_manager_candidate_cand_002')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('cover_manager_candidate_cand_001')),
          findsNothing,
        );

        // Complete the stale refresh: search results stay filtered, entity cover updates.
        refreshEntityGate.complete();
        refreshCollectionGate.complete();
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('cover_manager_candidate_cand_002')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('cover_manager_candidate_cand_001')),
          findsNothing,
        );
        expect(
          tester
              .widget<Text>(find.byKey(const Key('cover_manager_status_label')))
              .data,
          'Custom Cover',
        );
        expect(
          find.byKey(const Key('cover_manager_error_banner')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'post-mutation collection refresh preempting an in-flight search keeps refreshed collection and clears searching spinner',
      (tester) async {
        final service = _FakeImageMusicService(
          bridge: bridge,
          collectionCandidates: [
            _img('cand_001', sourceLabel: 'Alpha'),
            _img('cand_pre_jazz', sourceLabel: 'Jazz Old'),
          ],
          libraryImages: [
            _img('lib_001', sourceLabel: 'Beta'),
            _img('lib_002', sourceLabel: 'Jazz Trio'),
          ],
        );

        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: service,
              entityId: 'pl-1',
              entityType: 'playlist',
              entityTitle: 'Evening Mix',
              isMockMode: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final setGate = Completer<void>();
        final searchCollectionGate = Completer<void>();
        final searchLibraryGate = Completer<void>();
        final refreshCollectionGate = Completer<void>();
        int? searchCollectionCallIndex;
        int? refreshCollectionCallIndex;

        service.setGate = setGate;
        service.listGateBuilder =
            ({required offset, required limit, entityId, search}) {
              final currentIndex = service.listCalls.length - 1;
              if (entityId == 'pl-1') {
                if (searchCollectionCallIndex == null) {
                  searchCollectionCallIndex = currentIndex;
                  return searchCollectionGate;
                }
                if (refreshCollectionCallIndex == null) {
                  refreshCollectionCallIndex = currentIndex;
                  return refreshCollectionGate;
                }
              } else if (search == 'Jazz') {
                return searchLibraryGate;
              }
              return null;
            };
        service.listResponseOverride =
            ({
              required callIndex,
              required offset,
              required limit,
              entityId,
              search,
            }) {
              if (callIndex == searchCollectionCallIndex) {
                return ImagePage(
                  items: [_img('cand_pre_jazz', sourceLabel: 'Jazz Old')],
                  total: 1,
                  offset: 0,
                  limit: limit,
                );
              }
              if (callIndex == refreshCollectionCallIndex && search == 'Jazz') {
                return ImagePage(
                  items: [_img('cand_post_jazz', sourceLabel: 'Jazz Fresh')],
                  total: 1,
                  offset: 0,
                  limit: limit,
                );
              }
              return null;
            };

        await tester.tap(
          find.byKey(const Key('cover_manager_candidate_cand_001')),
        );
        await tester.pump();

        await tester.enterText(
          find.byKey(const Key('cover_manager_search_input')),
          'Jazz',
        );
        await tester.pump(const Duration(milliseconds: 260));
        await tester.pump();

        // Advance mutation into _refreshAfterMutation(refreshLibrary: false).
        setGate.complete();
        await tester.pump();
        await tester.pump();

        // Complete collection refresh first, then let stale search collection + live search library resolve.
        refreshCollectionGate.complete();
        await tester.pump();
        searchCollectionGate.complete();
        searchLibraryGate.complete();
        await tester.pumpAndSettle();

        expect(searchCollectionCallIndex, isNotNull);
        expect(refreshCollectionCallIndex, isNotNull);
        expect(service.listCalls[refreshCollectionCallIndex!].search, 'Jazz');
        expect(
          find.byKey(const Key('cover_manager_candidate_cand_post_jazz')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('cover_manager_candidate_cand_pre_jazz')),
          findsNothing,
        );
        expect(find.text('Custom Cover'), findsOneWidget);

        await tester.tap(find.byKey(const Key('cover_manager_source_library')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('cover_manager_library_lib_002')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('cover_manager_library_lib_001')),
          findsNothing,
        );
      },
    );

    Future<void> dragUntilCondition(
      WidgetTester tester,
      Key gridKey,
      bool Function() predicate, {
      double dy = -1200,
      int maxDrags = 30,
      bool settle = true,
    }) async {
      for (var i = 0; i < maxDrags && !predicate(); i++) {
        await tester.drag(find.byKey(gridKey), Offset(0, dy));
        if (settle) {
          await tester.pumpAndSettle();
        } else {
          await tester.pump();
        }
      }
    }

    testWidgets(
      'stale pre-upload Load More beyond clamped 200-item library refresh is discarded and next page starts at 200',
      (tester) async {
        final library = List.generate(
          260,
          (i) => _img('lib_${i.toString().padLeft(3, '0')}'),
        );
        final service = _FakeImageMusicService(
          bridge: bridge,
          libraryImages: library,
        );
        const gridKey = Key('cover_manager_library_grid');

        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: service,
              entityId: 'pl-big',
              entityType: 'playlist',
              entityTitle: 'Large Library',
              onPickImageFile: () async => '/tmp/new_cover.png',
              isMockMode: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Hold the offset=240 Load More request open across an upload refresh.
        final staleLoadMoreGate = Completer<void>();
        final ingestWaitGate = Completer<void>();
        service.ingestWaitGate = ingestWaitGate;
        service.listGateBuilder =
            ({required offset, required limit, entityId, search}) {
              if (entityId == null && offset == 240) {
                return staleLoadMoreGate;
              }
              return null;
            };

        // Load through offset 200 (240 loaded items), then trigger pending offset 240.
        await dragUntilCondition(
          tester,
          gridKey,
          () => service.listCalls.any(
            (c) => c.entityId == null && c.offset == 240,
          ),
          settle: false,
          maxDrags: 60,
        );
        expect(
          service.listCalls
              .where((c) => c.entityId == null && c.offset == 200)
              .length,
          1,
        );
        expect(
          service.listCalls
              .where((c) => c.entityId == null && c.offset == 240)
              .length,
          1,
        );

        // Scroll back to header and upload a new cover image (total becomes 261).
        await dragUntilCondition(
          tester,
          gridKey,
          () => find
              .byKey(const Key('cover_manager_upload_primary_button'))
              .evaluate()
              .isNotEmpty,
          dy: 2000,
          settle: false,
          maxDrags: 60,
        );
        await tester.ensureVisible(
          find.byKey(const Key('cover_manager_upload_primary_button')).first,
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('cover_manager_upload_primary_button')).first,
        );
        await tester.pump();

        ingestWaitGate.complete();
        await tester.pumpAndSettle();

        // Release the stale offset=240 page after refresh clamped back to 200 items.
        staleLoadMoreGate.complete();
        await tester.pumpAndSettle();

        expect(
          service.listCalls.where(
            (c) => c.entityId == null && c.offset == 0 && c.limit == 200,
          ),
          hasLength(1),
        );
        expect(find.text('200 of 261'), findsOneWidget);

        // Next pagination must resume from offset 200 (not 220 or 240).
        final beforeCount = service.listCalls
            .where((c) => c.entityId == null && c.offset == 200)
            .length;
        await dragUntilCondition(
          tester,
          gridKey,
          () =>
              service.listCalls
                  .where((c) => c.entityId == null && c.offset == 200)
                  .length >
              beforeCount,
          maxDrags: 60,
        );
        expect(
          service.listCalls
              .where((c) => c.entityId == null && c.offset == 200)
              .length,
          beforeCount + 1,
        );
      },
    );

    testWidgets(
      'Load More button and infinite scroll are blocked while a mutation is in flight',
      (tester) async {
        final candidates = List.generate(
          60,
          (i) => _img('cand_${i.toString().padLeft(3, '0')}'),
        );
        final service = _FakeImageMusicService(
          bridge: bridge,
          collectionCandidates: candidates,
        );
        final setGate = Completer<void>();

        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: service,
              entityId: 'pl-1',
              entityType: 'playlist',
              entityTitle: 'Mix',
              isMockMode: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        service.setGate = setGate;
        await tester.tap(
          find.byKey(const Key('cover_manager_candidate_cand_000')),
        );
        await tester.pump();

        for (var i = 0; i < 6; i++) {
          await tester.drag(
            find.byKey(const Key('cover_manager_candidate_grid')),
            const Offset(0, -600),
          );
          await tester.pump();
          if (find
              .byKey(const Key('cover_manager_load_more_button'))
              .evaluate()
              .isNotEmpty) {
            break;
          }
        }
        expect(
          find.byKey(const Key('cover_manager_load_more_button')).first,
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('cover_manager_load_more_button')).first,
        );
        await tester.pump();

        expect(
          service.listCalls.where(
            (c) => c.entityId == 'pl-1' && c.offset == 40,
          ),
          isEmpty,
        );

        setGate.complete();
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'failed search keeps unfiltered pagination aligned, retries same trimmed query, and clear supersedes in-flight retry',
      (tester) async {
        final candidates = List.generate(
          60,
          (i) => _img(
            'cand_${i.toString().padLeft(3, '0')}',
            sourceLabel: i < 15 ? 'Jazz Track $i' : 'Rock Track $i',
          ),
        );
        final service = _FakeImageMusicService(
          bridge: bridge,
          collectionCandidates: candidates,
        );

        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: service,
              entityId: 'pl-1',
              entityType: 'playlist',
              entityTitle: 'Genre Mix',
              isMockMode: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        service.listErrorBuilder =
            ({required offset, required limit, entityId, search}) =>
                search == 'Jazz' ? StateError('search backend offline') : null;

        await tester.enterText(
          find.byKey(const Key('cover_manager_search_input')),
          'Jazz',
        );
        await tester.pump(const Duration(milliseconds: 260));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('cover_manager_error_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('search backend offline'), findsOneWidget);
        expect(find.textContaining('ParallelWaitError'), findsNothing);

        const gridKey = Key('cover_manager_candidate_grid');

        // Paginating after failed search must still request search: null.
        await dragUntilCondition(
          tester,
          gridKey,
          () => service.listCalls.any(
            (c) => c.entityId == 'pl-1' && c.offset == 40,
          ),
        );
        final pageTwoCalls = service.listCalls
            .where((c) => c.entityId == 'pl-1' && c.offset == 40)
            .toList();
        expect(pageTwoCalls, hasLength(1));
        expect(pageTwoCalls.single.search, isNull);

        // Re-typing the same trimmed query ('Jaz' -> 'Jazz' within debounce) must retry.
        await dragUntilCondition(
          tester,
          gridKey,
          () => find
              .byKey(const Key('cover_manager_search_input'))
              .evaluate()
              .isNotEmpty,
          dy: 1600,
        );
        await tester.ensureVisible(
          find.byKey(const Key('cover_manager_search_input')).first,
        );
        await tester.pumpAndSettle();

        final retryGate = Completer<void>();
        service.listErrorBuilder = null;
        service.listGateBuilder =
            ({required offset, required limit, entityId, search}) =>
                search == 'Jazz' ? retryGate : null;

        await tester.enterText(
          find.byKey(const Key('cover_manager_search_input')),
          'Jaz',
        );
        await tester.pump(const Duration(milliseconds: 50));
        await tester.enterText(
          find.byKey(const Key('cover_manager_search_input')),
          'Jazz',
        );
        await tester.pump(const Duration(milliseconds: 260));
        await tester.pump();

        expect(
          service.listCalls
              .where((c) => c.entityId == 'pl-1' && c.search == 'Jazz')
              .length,
          2,
        );

        // Clearing while the retry search is still in flight supersedes it.
        await tester.drag(find.byKey(gridKey), const Offset(0, 2000));
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('cover_manager_search_clear_button')),
        );
        await tester.pump();
        retryGate.complete();
        await tester.pumpAndSettle();

        expect(find.text('40 of 60'), findsOneWidget);
      },
    );

    testWidgets(
      'dual asynchronous search rejection triggers no unhandled exception and displays unwrapped error',
      (tester) async {
        final service = _FakeImageMusicService(
          bridge: bridge,
          collectionCandidates: [_img('cand_001', sourceLabel: 'Alpha')],
          libraryImages: [_img('lib_001', sourceLabel: 'Beta')],
        );

        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: service,
              entityId: 'pl-1',
              entityType: 'playlist',
              entityTitle: 'Mix',
              isMockMode: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final collGate = Completer<void>();
        final libGate = Completer<void>();
        service.listGateBuilder =
            ({required offset, required limit, entityId, search}) {
              if (search == 'Boom') {
                return entityId != null ? collGate : libGate;
              }
              return null;
            };

        await tester.enterText(
          find.byKey(const Key('cover_manager_search_input')),
          'Boom',
        );
        await tester.pump(const Duration(milliseconds: 260));
        await tester.pump();

        collGate.completeError(StateError('collection search boom'));
        await tester.pump();
        libGate.completeError(StateError('library search boom'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('cover_manager_error_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('collection search boom'), findsOneWidget);
        expect(find.textContaining('ParallelWaitError'), findsNothing);
      },
    );

    testWidgets(
      'didUpdateWidget suppresses stale initial-load errors from the previous entityId',
      (tester) async {
        final oldGate = Completer<void>();
        final service = _FakeImageMusicService(
          bridge: bridge,
          collectionCandidatesById: {
            'alb-new': [_img('new_001', sourceLabel: 'Fresh Cover')],
          },
        );
        service.entityImagesGateBuilder = (entityId) =>
            entityId == 'alb-old' ? oldGate : null;

        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: service,
              entityId: 'alb-old',
              entityType: 'album',
              entityTitle: 'Old Album',
              isMockMode: true,
            ),
          ),
        );
        await tester.pump();

        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: service,
              entityId: 'alb-new',
              entityType: 'album',
              entityTitle: 'New Album',
              isMockMode: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        oldGate.completeError(StateError('old album load failed'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('cover_manager_error_banner')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('cover_manager_candidate_new_001')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'didUpdateWidget reloads data, resets search and active tab, and discards late responses for previous entityId',
      (tester) async {
        final service = _FakeImageMusicService(
          bridge: bridge,
          entityImagesById: {
            'alb-1': [_img('cover_1', role: 'front')],
            'alb-2': const [],
          },
          collectionCandidatesById: {
            'alb-1': [_img('a1', sourceLabel: 'One')],
            'alb-2': [_img('b1', sourceLabel: 'Two')],
          },
        );

        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: service,
              entityId: 'alb-1',
              entityType: 'album',
              entityTitle: 'Album One',
              isMockMode: true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Custom Cover'), findsOneWidget);
        expect(
          find.byKey(const Key('cover_manager_candidate_a1')),
          findsOneWidget,
        );

        final staleSearchGate = Completer<void>();
        service.listGateBuilder =
            ({required offset, required limit, entityId, search}) =>
                search == 'One' ? staleSearchGate : null;

        await tester.enterText(
          find.byKey(const Key('cover_manager_search_input')),
          'One',
        );
        await tester.pump(const Duration(milliseconds: 260));
        await tester.pump();

        await tester.tap(find.byKey(const Key('cover_manager_tab_roles')));
        await tester.pump();

        // Switch entityId in place before the previous entity's search completes.
        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: service,
              entityId: 'alb-2',
              entityType: 'album',
              entityTitle: 'Album Two',
              isMockMode: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        staleSearchGate.complete();
        await tester.pumpAndSettle();

        expect(find.text('Automatic'), findsOneWidget);
        expect(
          find.byKey(const Key('cover_manager_candidate_b1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('cover_manager_candidate_a1')),
          findsNothing,
        );
        final editable = tester.widget<EditableText>(find.byType(EditableText));
        expect(editable.controller.text, isEmpty);
        expect(
          find.byKey(const Key('cover_manager_error_banner')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'pagination advances using raw page offsets when a page returns only duplicate hashes',
      (tester) async {
        final page1 = List.generate(
          40,
          (i) => _img('cand_${i.toString().padLeft(3, '0')}'),
        );
        final page3 = List.generate(
          20,
          (i) => _img('cand_${(80 + i).toString().padLeft(3, '0')}'),
        );
        final service = _FakeImageMusicService(bridge: bridge);
        service.listResponseOverride =
            ({
              required callIndex,
              required offset,
              required limit,
              entityId,
              search,
            }) {
              if (entityId != 'pl-dup') {
                return const ImagePage(
                  items: [],
                  total: 0,
                  offset: 0,
                  limit: 40,
                );
              }
              if (offset == 0) {
                return ImagePage(
                  items: page1,
                  total: 100,
                  offset: 0,
                  limit: limit,
                );
              }
              if (offset == 40) {
                return ImagePage(
                  items: page1,
                  total: 100,
                  offset: 40,
                  limit: limit,
                );
              }
              return ImagePage(
                items: page3,
                total: 100,
                offset: 80,
                limit: limit,
              );
            };

        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: service,
              entityId: 'pl-dup',
              entityType: 'playlist',
              entityTitle: 'Dup Page Test',
              isMockMode: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // First Load More hits offset 40 with 40 duplicate items.
        await dragUntilCondition(
          tester,
          const Key('cover_manager_candidate_grid'),
          () => service.listCalls.any(
            (c) => c.entityId == 'pl-dup' && c.offset == 40,
          ),
        );
        await dragUntilCondition(
          tester,
          const Key('cover_manager_candidate_grid'),
          () => find
              .byKey(const Key('cover_manager_load_more_button'))
              .evaluate()
              .isNotEmpty,
        );
        expect(
          service.listCalls
              .where((c) => c.entityId == 'pl-dup' && c.offset == 40)
              .length,
          1,
        );

        // Second Load More must advance to offset 80 instead of repeating offset 40.
        await tester.tap(
          find.byKey(const Key('cover_manager_load_more_button')).first,
        );
        await tester.pumpAndSettle();
        expect(
          service.listCalls
              .where((c) => c.entityId == 'pl-dup' && c.offset == 80)
              .length,
          1,
        );
        expect(
          service.listCalls
              .where((c) => c.entityId == 'pl-dup' && c.offset == 40)
              .length,
          1,
        );
      },
    );

    testWidgets(
      'onChanged fires and showCoverManagerDialog returns true when mutation succeeds even if follow-up refresh fails',
      (tester) async {
        final service = _FakeImageMusicService(
          bridge: bridge,
          collectionCandidates: [_img('cand_001', sourceLabel: 'Cover One')],
        );
        var changeCount = 0;
        bool? dialogResult;

        await tester.pumpWidget(
          _buildHarness(
            child: Builder(
              builder: (context) => GestureDetector(
                key: const Key('open_cover_dialog_trigger'),
                onTap: () async {
                  dialogResult = await showCoverManagerDialog(
                    context: context,
                    musicService: service,
                    entityId: 'pl-1',
                    entityType: 'playlist',
                    entityTitle: 'Mix',
                    onChanged: () => changeCount++,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('open_cover_dialog_trigger')));
        await tester.pumpAndSettle();

        service.listErrorBuilder =
            ({required offset, required limit, entityId, search}) =>
                entityId == 'pl-1' ? StateError('refresh timeout') : null;

        await tester.tap(
          find.byKey(const Key('cover_manager_candidate_cand_001')),
        );
        await tester.pumpAndSettle();

        expect(changeCount, 1);
        expect(find.text('Custom Cover'), findsOneWidget);
        expect(
          find.byKey(const Key('cover_manager_error_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('refresh timeout'), findsOneWidget);
        expect(find.textContaining('ParallelWaitError'), findsNothing);

        await tester.tap(
          find.byKey(const Key('cover_manager_done_button')).first,
        );
        await tester.pumpAndSettle();
        expect(dialogResult, isTrue);
      },
    );

    testWidgets(
      'superseded collection search rejection does not discard live library search or show stale error',
      (tester) async {
        final service = _FakeImageMusicService(
          bridge: bridge,
          collectionCandidates: [_img('cand_001', sourceLabel: 'Rock Cover')],
          libraryImages: [
            _img('lib_001', sourceLabel: 'Rock Lib'),
            _img('lib_002', sourceLabel: 'Jazz Lib'),
          ],
        );

        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: service,
              entityId: 'pl-1',
              entityType: 'playlist',
              entityTitle: 'Evening Mix',
              isMockMode: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final setGate = Completer<void>();
        final searchCollectionGate = Completer<void>();
        final searchLibraryGate = Completer<void>();
        final refreshCollectionGate = Completer<void>();
        var searchCollectionIndex = -1;
        service.setGate = setGate;
        var refreshCollectionIndex = -1;
        service.listGateBuilder =
            ({required offset, required limit, entityId, search}) {
              final idx = service.listCalls.length - 1;
              if (entityId == 'pl-1') {
                if (searchCollectionIndex == -1) {
                  searchCollectionIndex = idx;
                  return searchCollectionGate;
                }
                if (refreshCollectionIndex == -1) {
                  refreshCollectionIndex = idx;
                  return refreshCollectionGate;
                }
              } else if (search == 'Jazz') {
                return searchLibraryGate;
              }
              return null;
            };
        var failedStale = false;
        service.listErrorBuilder =
            ({required offset, required limit, entityId, search}) {
              if (entityId == 'pl-1' &&
                  !failedStale &&
                  searchCollectionGate.isCompleted) {
                failedStale = true;
                return StateError('stale search failed');
              }
              return null;
            };
        service.listResponseOverride =
            ({
              required callIndex,
              required offset,
              required limit,
              entityId,
              search,
            }) {
              if (callIndex == refreshCollectionIndex && search == 'Jazz') {
                return ImagePage(
                  items: [_img('cand_post_jazz', sourceLabel: 'Jazz Fresh')],
                  total: 1,
                  offset: 0,
                  limit: limit,
                );
              }
              return null;
            };

        await tester.tap(
          find.byKey(const Key('cover_manager_candidate_cand_001')),
        );
        await tester.pump();

        await tester.enterText(
          find.byKey(const Key('cover_manager_search_input')).first,
          'Jazz',
        );
        await tester.pump(const Duration(milliseconds: 260));
        await tester.pump();

        setGate.complete();
        await tester.pump();
        await tester.pump();

        // Resolve fresh collection refresh before rejecting the superseded collection search.
        refreshCollectionGate.complete();
        await tester.pump();
        searchCollectionGate.complete();
        searchLibraryGate.complete();
        await tester.pumpAndSettle();

        expect(failedStale, isTrue);
        expect(find.text('Custom Cover'), findsOneWidget);
        expect(
          find.byKey(const Key('cover_manager_candidate_cand_post_jazz')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('cover_manager_error_banner')),
          findsNothing,
        );

        await tester.tap(find.byKey(const Key('cover_manager_source_library')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('cover_manager_library_lib_002')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('cover_manager_library_lib_001')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'superseded post-mutation collection rejection still commits entityImages with no stale error',
      (tester) async {
        final service = _FakeImageMusicService(
          bridge: bridge,
          collectionCandidates: [
            _img('cand_001', sourceLabel: 'Alpha'),
            _img('cand_002', sourceLabel: 'Beta'),
          ],
        );

        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: service,
              entityId: 'pl-1',
              entityType: 'playlist',
              entityTitle: 'Mix',
              isMockMode: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final setGate = Completer<void>();
        final refreshCollectionGate = Completer<void>();
        var failStaleRefresh = false;

        service.setGate = setGate;
        service.listGateBuilder =
            ({required offset, required limit, entityId, search}) {
              if (entityId == 'pl-1' && (search == null || search.isEmpty)) {
                return refreshCollectionGate;
              }
              return null;
            };
        service.listErrorBuilder =
            ({required offset, required limit, entityId, search}) {
              if (entityId == 'pl-1' &&
                  (search == null || search.isEmpty) &&
                  failStaleRefresh) {
                return StateError('stale refresh boom');
              }
              return null;
            };

        await tester.tap(
          find.byKey(const Key('cover_manager_candidate_cand_001')),
        );
        await tester.pump();

        setGate.complete();
        await tester.pump();
        await tester.pump();

        // Supersede the pending collection refresh with a fresh search for 'Beta'.
        await tester.enterText(
          find.byKey(const Key('cover_manager_search_input')).first,
          'Beta',
        );
        await tester.pump(const Duration(milliseconds: 260));
        await tester.pump();

        failStaleRefresh = true;
        refreshCollectionGate.complete();
        await tester.pumpAndSettle();

        expect(find.text('Custom Cover'), findsOneWidget);
        expect(
          find.byKey(const Key('cover_manager_candidate_cand_002')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('cover_manager_candidate_cand_001')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('cover_manager_error_banner')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'per-pane search updates library without stalling on hung superseded collection search and hides unfiltered collection until refresh resolves',
      (tester) async {
        final service = _FakeImageMusicService(
          bridge: bridge,
          collectionCandidates: [_img('cand_001', sourceLabel: 'Alpha Rock')],
          libraryImages: [
            _img('lib_001', sourceLabel: 'Rock Lib'),
            _img('lib_002', sourceLabel: 'Jazz Lib'),
          ],
        );

        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: service,
              entityId: 'pl-1',
              entityType: 'playlist',
              entityTitle: 'Mix',
              isMockMode: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final setGate = Completer<void>();
        final searchCollectionGate = Completer<void>();
        final searchLibraryGate = Completer<void>();
        final refreshCollectionGate = Completer<void>();
        int? searchCollectionIndex;
        int? refreshCollectionIndex;

        service.setGate = setGate;
        service.listGateBuilder =
            ({required offset, required limit, entityId, search}) {
              final idx = service.listCalls.length - 1;
              if (entityId == 'pl-1') {
                if (searchCollectionIndex == null) {
                  searchCollectionIndex = idx;
                  return searchCollectionGate;
                }
                if (refreshCollectionIndex == null) {
                  refreshCollectionIndex = idx;
                  return refreshCollectionGate;
                }
              } else if (search == 'Jazz') {
                return searchLibraryGate;
              }
              return null;
            };
        service.listResponseOverride =
            ({
              required callIndex,
              required offset,
              required limit,
              entityId,
              search,
            }) {
              if (callIndex == refreshCollectionIndex && search == 'Jazz') {
                return ImagePage(
                  items: [_img('cand_post_jazz', sourceLabel: 'Jazz Fresh')],
                  total: 1,
                  offset: 0,
                  limit: limit,
                );
              }
              return null;
            };

        await tester.tap(
          find.byKey(const Key('cover_manager_candidate_cand_001')),
        );
        await tester.pump();

        await tester.enterText(
          find.byKey(const Key('cover_manager_search_input')).first,
          'Jazz',
        );
        await tester.pump(const Duration(milliseconds: 260));
        await tester.pump();

        setGate.complete();
        await tester.pump();
        await tester.pump();

        // Resolve only the library search while both collection futures remain pending.
        searchLibraryGate.complete();
        await tester.pump();
        await tester.pump();

        expect(
          find.byKey(const Key('cover_manager_candidate_cand_001')),
          findsNothing,
        );

        await tester.tap(find.byKey(const Key('cover_manager_source_library')));
        await tester.pump();
        await tester.pump();
        expect(
          find.byKey(const Key('cover_manager_library_lib_002')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('cover_manager_library_lib_001')),
          findsNothing,
        );

        await tester.tap(
          find.byKey(const Key('cover_manager_source_collection')),
        );
        await tester.pump();
        await tester.pump();
        expect(
          find.byKey(const Key('cover_manager_candidate_cand_001')),
          findsNothing,
        );

        // Complete refresh while superseded searchCollectionGate stays hung.
        refreshCollectionGate.complete();
        await tester.pumpAndSettle();
        expect(searchCollectionGate.isCompleted, isFalse);
        expect(
          find.byKey(const Key('cover_manager_candidate_cand_post_jazz')),
          findsOneWidget,
        );

        searchCollectionGate.complete();
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'onChanged fires immediately on write even if dialog closes during refresh, and retargeting entityId suppresses the new entity callback',
      (tester) async {
        final service = _FakeImageMusicService(
          bridge: bridge,
          entityImagesById: {'pl-1': const [], 'pl-2': const []},
          collectionCandidatesById: {
            'pl-1': [_img('cand_1', sourceLabel: 'One')],
            'pl-2': [_img('cand_2', sourceLabel: 'Two')],
          },
        );
        var pl1Changes = 0;
        bool? dialogResult;
        final refreshGate = Completer<void>();

        await tester.pumpWidget(
          _buildHarness(
            child: Builder(
              builder: (context) => GestureDetector(
                key: const Key('open_cover_dialog_trigger'),
                onTap: () async {
                  dialogResult = await showCoverManagerDialog(
                    context: context,
                    musicService: service,
                    entityId: 'pl-1',
                    entityType: 'playlist',
                    entityTitle: 'Mix 1',
                    onChanged: () => pl1Changes++,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('open_cover_dialog_trigger')));
        await tester.pumpAndSettle();

        service.listGateBuilder =
            ({required offset, required limit, entityId, search}) =>
                entityId == 'pl-1' ? refreshGate : null;

        await tester.tap(
          find.byKey(const Key('cover_manager_candidate_cand_1')),
        );
        await tester.pump();
        await tester.pump();

        expect(pl1Changes, 1);

        // Close while follow-up refresh is still pending.
        await tester.tap(
          find.byKey(const Key('cover_manager_done_button')).first,
        );
        await tester.pumpAndSettle();
        expect(dialogResult, isTrue);
        expect(pl1Changes, 1);
        refreshGate.complete();

        // Part B: retarget entityId mid-setEntityImage must not fire the new entity's onChanged.
        final setGate = Completer<void>();
        service.listGateBuilder = null;
        service.setGate = setGate;
        var entityId = 'pl-1';
        var pl1RetargetChanges = 0;
        var pl2RetargetChanges = 0;
        late StateSetter setHostState;

        await tester.pumpWidget(
          _buildHarness(
            child: StatefulBuilder(
              builder: (context, setState) {
                setHostState = setState;
                return CoverManagerDialog(
                  musicService: service,
                  entityId: entityId,
                  entityType: 'playlist',
                  entityTitle: entityId,
                  isMockMode: true,
                  onChanged: () {
                    if (entityId == 'pl-1') {
                      pl1RetargetChanges++;
                    } else {
                      pl2RetargetChanges++;
                    }
                  },
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('cover_manager_candidate_cand_1')),
        );
        await tester.pump();

        setHostState(() => entityId = 'pl-2');
        await tester.pumpAndSettle();

        setGate.complete();
        await tester.pumpAndSettle();

        expect(pl1RetargetChanges, 0);
        expect(pl2RetargetChanges, 0);
      },
    );

    testWidgets(
      'synchronous throws during initial mount and post-upload refresh show inline error without stranding spinners',
      (tester) async {
        final mountFailService = _FakeImageMusicService(
          bridge: bridge,
          collectionCandidates: [_img('cand_001', sourceLabel: 'Alpha')],
        )..entityImagesSyncErrorBuilder = (_) => StateError('sync mount boom');

        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: mountFailService,
              entityId: 'pl-sync-1',
              entityType: 'playlist',
              entityTitle: 'Sync Mount',
              isMockMode: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('cover_manager_error_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('sync mount boom'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);

        // Synchronous throw on post-upload collection refresh with sibling async library failure.
        final refreshFailService = _FakeImageMusicService(
          bridge: bridge,
          collectionCandidates: [_img('cand_001', sourceLabel: 'Alpha')],
          libraryImages: [_img('lib_001', sourceLabel: 'Jazz Lib')],
        );
        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: refreshFailService,
              entityId: 'pl-sync-2',
              entityType: 'playlist',
              entityTitle: 'Sync Refresh',
              isMockMode: true,
              onPickImageFile: () async => '/tmp/new_cover.png',
            ),
          ),
        );
        await tester.pumpAndSettle();

        final ingestWaitGate = Completer<void>();
        final searchCollectionGate = Completer<void>();
        final searchLibraryGate = Completer<void>();
        var throwSyncOnCollectionRefresh = false;

        refreshFailService.ingestWaitGate = ingestWaitGate;
        refreshFailService.listGateBuilder =
            ({required offset, required limit, entityId, search}) {
              if (!throwSyncOnCollectionRefresh && search == 'Jazz') {
                return entityId == 'pl-sync-2'
                    ? searchCollectionGate
                    : searchLibraryGate;
              }
              return null;
            };
        refreshFailService.listSyncErrorBuilder =
            ({required offset, required limit, entityId, search}) {
              if (throwSyncOnCollectionRefresh && entityId == 'pl-sync-2') {
                throwSyncOnCollectionRefresh = false;
                return StateError('sync refresh boom');
              }
              return null;
            };
        refreshFailService.listErrorBuilder =
            ({required offset, required limit, entityId, search}) {
              if (entityId == null &&
                  search == 'Jazz' &&
                  ingestWaitGate.isCompleted &&
                  searchLibraryGate.isCompleted) {
                return StateError('sibling library boom');
              }
              return null;
            };

        await tester.tap(
          find.byKey(const Key('cover_manager_upload_primary_button')).first,
        );
        await tester.pump();

        await tester.enterText(
          find.byKey(const Key('cover_manager_search_input')).first,
          'Jazz',
        );
        await tester.pump(const Duration(milliseconds: 260));
        await tester.pump();

        throwSyncOnCollectionRefresh = true;
        searchLibraryGate.complete();
        ingestWaitGate.complete();
        await tester.pump();
        searchCollectionGate.complete();
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('cover_manager_error_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('sync refresh boom'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
      },
    );

    testWidgets(
      'empty Load More page hides Load More instead of looping and Clear dismisses failed-search error banner',
      (tester) async {
        final initialItems = List.generate(
          40,
          (i) => _img(
            'cand_${i.toString().padLeft(3, '0')}',
            sourceLabel: 'Item $i',
          ),
        );
        final service = _FakeImageMusicService(
          bridge: bridge,
          collectionCandidates: initialItems,
        );
        service.listResponseOverride =
            ({
              required callIndex,
              required offset,
              required limit,
              entityId,
              search,
            }) {
              if (entityId == 'pl-empty-page' &&
                  (search == null || search.isEmpty)) {
                if (offset == 0) {
                  return ImagePage(
                    items: initialItems,
                    total: 80,
                    offset: 0,
                    limit: limit,
                  );
                }
                return ImagePage(
                  items: const [],
                  total: 80,
                  offset: offset,
                  limit: limit,
                );
              }
              return null;
            };

        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: service,
              entityId: 'pl-empty-page',
              entityType: 'playlist',
              entityTitle: 'Empty Page',
              isMockMode: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await dragUntilCondition(
          tester,
          const Key('cover_manager_candidate_grid'),
          () => service.listCalls.any(
            (c) => c.entityId == 'pl-empty-page' && c.offset == 40,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          service.listCalls
              .where((c) => c.entityId == 'pl-empty-page' && c.offset == 40)
              .length,
          1,
        );
        expect(
          find.byKey(const Key('cover_manager_load_more_button')),
          findsNothing,
        );

        // Failed search banner must disappear when tapping Clear (X).
        final clearService =
            _FakeImageMusicService(
                bridge: bridge,
                collectionCandidates: [
                  _img('cand_keep', sourceLabel: 'Keep Me'),
                ],
              )
              ..listErrorBuilder =
                  ({required offset, required limit, entityId, search}) =>
                      search == 'Nope' ? StateError('search boom') : null;
        await tester.pumpWidget(
          _buildHarness(
            child: CoverManagerDialog(
              musicService: clearService,
              entityId: 'pl-clear-err',
              entityType: 'playlist',
              entityTitle: 'Clear Error',
              isMockMode: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('cover_manager_search_input')).first,
          'Nope',
        );
        await tester.pump(const Duration(milliseconds: 260));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('cover_manager_error_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('search boom'), findsOneWidget);

        await tester.tap(
          find.byKey(const Key('cover_manager_search_clear_button')).first,
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('cover_manager_error_banner')),
          findsNothing,
        );
      },
    );
  });

  group('EntityEditDialog & EntityContextMenu artwork hooks', () {
    testWidgets(
      'EntityEditDialog shows Edit Cover... for album and Edit Images... for artist',
      (tester) async {
        var artworkTapped = false;

        // Without callback
        await tester.pumpWidget(
          _buildHarness(
            child: EntityEditDialog(
              kind: EntityEditKind.album,
              initialName: 'Blue Train',
              onSubmit: (_) {},
              onCancel: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('entity_edit_manage_artwork_button')),
          findsNothing,
        );

        // Album with callback -> Edit Cover...
        await tester.pumpWidget(
          _buildHarness(
            child: EntityEditDialog(
              kind: EntityEditKind.album,
              initialName: 'Blue Train',
              onSubmit: (_) {},
              onCancel: () {},
              onManageArtwork: () => artworkTapped = true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Edit Cover...'), findsOneWidget);

        await tester.tap(
          find.byKey(const Key('entity_edit_manage_artwork_button')).first,
        );
        await tester.pumpAndSettle();
        expect(artworkTapped, isTrue);

        // Artist with callback -> Edit Images...
        await tester.pumpWidget(
          _buildHarness(
            child: EntityEditDialog(
              kind: EntityEditKind.artist,
              initialName: 'Miles Davis',
              onSubmit: (_) {},
              onCancel: () {},
              onManageArtwork: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Edit Images...'), findsOneWidget);
      },
    );

    testWidgets(
      'LyraEntityContextMenu appends Edit Cover... item by default and invokes callback',
      (tester) async {
        var artworkTapped = false;

        await tester.pumpWidget(
          _buildHarness(
            child: Center(
              child: LyraEntityContextMenu(
                items: [
                  ShadContextMenuItem(
                    onPressed: () {},
                    child: const Text('Rename...'),
                  ),
                ],
                onManageArtwork: () => artworkTapped = true,
                child: const SizedBox(
                  key: Key('context_target'),
                  width: 120,
                  height: 40,
                  child: Center(child: Text('Target')),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final center = tester.getCenter(
          find.byKey(const Key('context_target')),
        );
        await tester.tapAt(center, buttons: kSecondaryMouseButton);
        await tester.pumpAndSettle();

        expect(find.text('Edit Cover...'), findsOneWidget);
        await tester.tap(find.text('Edit Cover...'));
        await tester.pumpAndSettle();
        expect(artworkTapped, isTrue);
      },
    );
  });
}
