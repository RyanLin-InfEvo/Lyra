// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/core/bridge/demo_lyra_bridge.dart';
import 'package:ui/core/bridge/lyra_bridge.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/widgets/lyra_spinner.dart';
import 'package:ui/features/import/import_modal.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/models/track_probe.dart';
import 'package:ui/features/services/core_music_service.dart';
import 'package:ui/features/settings/services/preferences_service.dart';
import 'package:ui/features/shell/app_shell.dart';

import 'helpers/stub_lyra_bridge.dart';

class _RecordingDemoBridge implements LyraBridge {
  final DemoLyraBridge _delegate = DemoLyraBridge();
  final Map<String, StubCommandHandler> _overrides = {};
  final List<String> recordedCommands = [];

  void onCommand(String action, StubCommandHandler handler) {
    _overrides[action] = handler;
  }

  void clearOverrides() => _overrides.clear();

  @override
  bool get isMockMode => _delegate.isMockMode;

  @override
  bool get isInitialized => _delegate.isInitialized;

  @override
  Stream<Map<String, dynamic>> get events => _delegate.events;

  @override
  Future<void> initialize({String? storageRoot, String? dynamicLibraryPath}) =>
      _delegate.initialize(
        storageRoot: storageRoot,
        dynamicLibraryPath: dynamicLibraryPath,
      );

  @override
  Future<Map<String, dynamic>> executeCommand(
    String action, [
    Map<String, dynamic>? params,
  ]) async {
    recordedCommands.add(action);
    final handler = _overrides[action];
    if (handler != null) {
      return await handler(params ?? const <String, dynamic>{});
    }
    return _delegate.executeCommand(action, params);
  }

  @override
  Future<Map<String, dynamic>> rawDispatch(
    Map<dynamic, dynamic> requestPayload,
  ) {
    final action =
        requestPayload['command']?.toString() ??
        requestPayload['action']?.toString() ??
        '';
    final rawParams = requestPayload['params'];
    final params = rawParams is Map
        ? rawParams.map((k, v) => MapEntry(k.toString(), v))
        : const <String, dynamic>{};
    return executeCommand(action, params);
  }

  @override
  Future<Map<String, dynamic>> listAudioDevices() =>
      executeCommand('audio.list_devices');

  @override
  Future<Map<String, dynamic>> setAudioOutputDevice(String deviceId) =>
      executeCommand('audio.set_output_device', {'device_id': deviceId});

  @override
  Future<void> dispose() => _delegate.dispose();
}

Widget _wrapShell({
  required CoreMusicService service,
  required LyraBridge bridge,
}) {
  final tokens = LyraThemeTokens.dark();
  final shadTheme = ShadThemeData(
    brightness: Brightness.dark,
    colorScheme: const ShadZincColorScheme.dark(),
  );
  return ShadApp(
    debugShowCheckedModeBanner: false,
    home: ShadTheme(
      data: shadTheme,
      child: LyraDesignSystemScope(
        factory: const ShadcnFactory(),
        tokens: tokens,
        themeModeNotifier: ValueNotifier(ThemeMode.dark),
        child: AppShell(musicService: service, bridge: bridge),
      ),
    ),
  );
}

void main() {
  group('S2-CatalogStorm & P2-9 Hardening Tests', () {
    testWidgets(
      'AppShell._loadCatalog uses library.query_tracks with zero N+1 GetAudioVersions/GetAlbumTracks/GetArtistTracks/GetTagEntities calls',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final bridge = _RecordingDemoBridge();
        await bridge.initialize();
        addTearDown(bridge.dispose);

        final service = CoreMusicService(bridge: bridge);
        addTearDown(service.dispose);

        await tester.pumpWidget(_wrapShell(service: service, bridge: bridge));
        await tester.pumpAndSettle();

        expect(bridge.recordedCommands, contains('library.query_tracks'));
        expect(
          bridge.recordedCommands.where((c) => c == 'GetAudioVersions'),
          isEmpty,
        );
        expect(
          bridge.recordedCommands.where((c) => c == 'GetAlbumTracks'),
          isEmpty,
        );
        expect(
          bridge.recordedCommands.where((c) => c == 'GetArtistTracks'),
          isEmpty,
        );
        expect(
          bridge.recordedCommands.where((c) => c == 'GetTagEntities'),
          isEmpty,
        );
        expect(
          bridge.recordedCommands.where((c) => c == 'ListTracks'),
          isEmpty,
        );

        // Search debounce should NOT trigger ListAssets / GetTags / GetAudioVersions
        bridge.recordedCommands.clear();
        final searchInput = find.byType(EditableText).first;
        await tester.enterText(searchInput, 'So What');
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        expect(bridge.recordedCommands, contains('library.query_tracks'));
        expect(
          bridge.recordedCommands.where((c) => c == 'ListAssets'),
          isEmpty,
        );
        expect(bridge.recordedCommands.where((c) => c == 'tag.list'), isEmpty);
        expect(
          bridge.recordedCommands.where((c) => c == 'GetAudioVersions'),
          isEmpty,
        );

        // Clearing search restores cached catalog with ZERO RPCs
        bridge.recordedCommands.clear();
        await tester.enterText(searchInput, '');
        await tester.pumpAndSettle();
        expect(
          bridge.recordedCommands.where((c) => c == 'library.query_tracks'),
          isEmpty,
        );
        expect(
          bridge.recordedCommands.where((c) => c == 'ListAssets'),
          isEmpty,
        );
      },
    );

    testWidgets(
      'AppShell._loadCatalog catches RPC error, exits loading spinner, and recovers on Retry',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final bridge = _RecordingDemoBridge();
        await bridge.initialize();
        addTearDown(bridge.dispose);

        bool failQuery = true;
        bridge.onCommand('library.query_tracks', (params) {
          if (failQuery) {
            return {
              'code': 500,
              'status': 'error',
              'error': {'type': 'DatabaseError', 'message': 'Disk I/O error'},
            };
          }
          bridge.clearOverrides();
          return bridge.executeCommand('library.query_tracks', params);
        });

        final service = CoreMusicService(bridge: bridge);
        addTearDown(service.dispose);

        await tester.pumpWidget(_wrapShell(service: service, bridge: bridge));
        await tester.pumpAndSettle();

        // Must NOT hang in loading state
        expect(find.byType(LyraSpinner), findsNothing);
        expect(find.text('Unable to load library'), findsOneWidget);
        expect(find.text('Retry'), findsOneWidget);

        // Retry recovers cleanly
        failQuery = false;
        await tester.tap(find.text('Retry'));
        await tester.pumpAndSettle();

        expect(find.text('Unable to load library'), findsNothing);
        expect(find.text('So What'), findsWidgets);
      },
    );

    testWidgets(
      'P2-9: ImportModal thumbnail Image.memory sets bounded cacheWidth and cacheHeight',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        // Minimal 1x1 transparent PNG
        final tinyPng = base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
        );

        final tokens = LyraThemeTokens.dark();
        final shadTheme = ShadThemeData(
          brightness: Brightness.dark,
          colorScheme: const ShadZincColorScheme.dark(),
        );

        await tester.pumpWidget(
          ShadApp(
            debugShowCheckedModeBanner: false,
            home: ShadTheme(
              data: shadTheme,
              child: LyraDesignSystemScope(
                factory: const ShadcnFactory(),
                tokens: tokens,
                themeModeNotifier: ValueNotifier(ThemeMode.dark),
                child: Scaffold(
                  body: ImportAudioModal(
                    isMockMode: false,
                    initialCoverPreviewMode: ImportCoverPreviewMode.thumbnail,
                    onPickFilesWithStatus: () async =>
                        (pickerAvailable: true, paths: ['/music/test.flac']),
                    onProbeTrack:
                        ({
                          required String sourcePath,
                          bool includeCoverThumbnail = false,
                        }) async {
                          return TrackProbeMetadata(
                            sourcePath: sourcePath,
                            fileName: 'test.flac',
                            fallbackTitle: 'test',
                            fileSize: 1024,
                            format: 'FLAC',
                            duration: 180.0,
                            sampleRate: 96000,
                            channels: 2,
                            title: 'Thumb Test',
                            artist: 'Artist',
                            album: 'Album',
                            hasCoverArt: true,
                            coverThumbnailBase64: base64Encode(tinyPng),
                          );
                        },
                    onImportTrackWithOptions:
                        ({
                          required String sourcePath,
                          required ImportEmbeddedFlags flags,
                        }) async => const Track(id: 'trk-new', title: 'Thumb'),
                    onImport:
                        ({
                          required String title,
                          required String artist,
                          required String album,
                          required String format,
                          required int sampleRate,
                          required int bitDepth,
                          required String simulatedHash,
                        }) async => const Track(id: 'trk-new', title: 'Thumb'),
                    onClose: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Trigger file selection so probe runs and thumbnail renders
        await tester.tap(find.byKey(const Key('import_browse_button')).first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        await tester.tap(find.byKey(const Key('import_browse_files_option')));
        await tester.pumpAndSettle();

        final thumbFinder = find.descendant(
          of: find.byKey(const Key('import_cell_cover_0')),
          matching: find.byType(Image),
        );
        expect(thumbFinder, findsOneWidget);
        final img = tester.widget<Image>(thumbFinder);
        expect(img.image, isA<ResizeImage>());
        final resized = img.image as ResizeImage;
        expect(resized.width, equals(72));
        expect(resized.height, equals(72));
      },
    );

    testWidgets(
      'AppShell defers ListAssets, cas.stats, db.stats, system.get_config, and audio.list_devices until CAS tabs are opened',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final bridge = _RecordingDemoBridge();
        await bridge.initialize();
        addTearDown(bridge.dispose);

        final service = CoreMusicService(bridge: bridge);
        addTearDown(service.dispose);

        await tester.pumpWidget(_wrapShell(service: service, bridge: bridge));
        await tester.pumpAndSettle();

        for (final eagerCmd in const [
          'ListAssets',
          'cas.stats',
          'db.stats',
          'system.get_config',
          'audio.list_devices',
        ]) {
          expect(
            bridge.recordedCommands,
            isNot(contains(eagerCmd)),
            reason: 'Cold start should not eagerly dispatch $eagerCmd',
          );
        }

        // Open CAS Storage -> triggers ListAssets and cas.stats on demand
        await tester.tap(find.text('CAS Storage').first);
        await tester.pumpAndSettle();
        expect(bridge.recordedCommands, contains('ListAssets'));
        expect(bridge.recordedCommands, contains('cas.stats'));

        // Expand CAS Storage sidebar group to reveal sub-tabs
        if (find.text('Database Explorer').evaluate().isEmpty) {
          await tester.tap(find.byKey(const Key('cas_header_chevron')));
          await tester.pumpAndSettle();
        }

        // Switch to Database Explorer -> triggers db.stats on demand
        await tester.tap(find.text('Database Explorer').first);
        await tester.pumpAndSettle();
        expect(bridge.recordedCommands, contains('db.stats'));

        // Switch to Engine Settings -> triggers system.get_config on demand
        await tester.tap(find.text('Engine Settings').first);
        await tester.pumpAndSettle();
        expect(bridge.recordedCommands, contains('system.get_config'));
      },
    );

    testWidgets(
      'stale in-flight ListAssets completing after catalog invalidation does not clear dirty flag',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final bridge = _RecordingDemoBridge();
        await bridge.initialize();
        addTearDown(bridge.dispose);

        final firstListAssets = Completer<Map<String, dynamic>>();
        var listAssetsCalls = 0;
        bridge.onCommand('ListAssets', (_) {
          listAssetsCalls++;
          if (listAssetsCalls == 1) {
            return firstListAssets.future;
          }
          return {'code': 200, 'data': const <Map<String, dynamic>>[]};
        });

        final service = CoreMusicService(bridge: bridge);
        addTearDown(service.dispose);

        await tester.pumpWidget(_wrapShell(service: service, bridge: bridge));
        await tester.pumpAndSettle();
        expect(listAssetsCalls, equals(0));

        // Enter CAS Storage; first ListAssets remains in flight.
        await tester.tap(find.text('CAS Storage').first);
        await tester.pump();
        expect(listAssetsCalls, equals(1));

        // Navigate away to Tracks before first ListAssets completes.
        await tester.tap(find.text('Tracks').first);
        await tester.pumpAndSettle();

        // Unfiltered catalog reload invalidates CAS cache while away.
        final shellState = tester.state<AppShellState>(find.byType(AppShell));
        await shellState.reloadCatalogForTesting();
        await tester.pumpAndSettle();
        expect(listAssetsCalls, equals(1));

        // Resolve the pre-invalidation ListAssets response.
        firstListAssets.complete({
          'code': 200,
          'data': const <Map<String, dynamic>>[],
        });
        await tester.pumpAndSettle();

        // Returning to CAS Storage must trigger a fresh ListAssets request.
        await tester.tap(find.text('CAS Storage').first);
        await tester.pumpAndSettle();
        expect(listAssetsCalls, equals(2));
      },
    );
  });
}
