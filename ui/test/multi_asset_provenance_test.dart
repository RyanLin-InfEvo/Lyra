// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/core/bridge/lyra_bridge.dart';
import 'package:ui/core/repositories/source_data_repository.dart';
import 'helpers/native_test_bridge.dart';
import 'helpers/stub_lyra_bridge.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/widgets/lyra_badge.dart';
import 'package:ui/design_system/widgets/lyra_tooltip.dart';
import 'package:ui/features/import/import_modal.dart';
import 'package:ui/features/import/import_source_section.dart';
import 'package:ui/features/inspector/audio_asset_list_section.dart';
import 'package:ui/features/inspector/audio_inspector_drawer.dart';
import 'package:ui/features/models/asset.dart';
import 'package:ui/features/models/audio_asset_selector.dart';
import 'package:ui/features/models/source_data.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/models/track_probe.dart';
import 'package:ui/features/services/core_music_service.dart';

class _MultiAssetBridge implements LyraBridge {
  final StubLyraBridge _inner = StubLyraBridge.permissive();
  final bool singleAsset;
  final Map<String, Map<String, dynamic>> sources;
  final Set<String> failSourceGetWith500;
  final Map<String, int> sourceGetCounts = {};
  Map<String, dynamic>? lastCreatePayload;

  _MultiAssetBridge({
    this.singleAsset = false,
    Map<String, Map<String, dynamic>>? initialSources,
    Set<String>? failSourceGetWith500,
  }) : sources =
           initialSources ??
           {
             'hash_wav_00000001': {
               'id': 'src-wav',
               'file_hash': 'hash_wav_00000001',
               'source_type': 'cd_rip',
               'original_path': '/rips/track.wav',
               'created_at': '2026-01-01T00:00:00Z',
               'note': 'EAC AccurateRip 100%',
             },
             'hash_flac_0000002': {
               'id': 'src-flac',
               'file_hash': 'hash_flac_0000002',
               'source_type': 'digital_download',
               'original_path': '',
               'created_at': '2026-01-02T00:00:00Z',
               'note': 'Qobuz 16/44.1',
             },
           },
       failSourceGetWith500 = failSourceGetWith500 ?? {} {
    _inner.onCommands({
      'GetAudioVersions': (_) {
        final assets = <Map<String, dynamic>>[
          if (!singleAsset)
            {
              'file_hash': 'hash_flac_0000002',
              'mime_type': 'audio/flac',
              'file_size': 25000000,
              'created_at': '2026-01-02T00:00:00Z',
            },
          {
            'file_hash': 'hash_wav_00000001',
            'mime_type': 'audio/wav',
            'file_size': 42000000,
            'created_at': '2026-01-01T00:00:00Z',
          },
        ];
        return {
          'status': 'ok',
          'code': 200,
          'data': [
            {
              'pcm_hash': 'pcm-dual',
              'parent_hash': '',
              'bit_depth': 16,
              'sample_rate': 44100,
              'duration_ms': 180000.0,
              'assets': assets,
            },
          ],
        };
      },
      'GetAsset': (params) {
        final hash = params['file_hash']?.toString() ?? '';
        return {
          'status': 'ok',
          'code': 200,
          'data': hash == 'hash_wav_00000001'
              ? {
                  'file_hash': hash,
                  'mime_type': 'audio/wav',
                  'file_size': 42000000,
                  'created_at': '2026-01-01T00:00:00Z',
                }
              : {
                  'file_hash': hash,
                  'mime_type': 'audio/flac',
                  'file_size': 25000000,
                  'created_at': '2026-01-02T00:00:00Z',
                },
        };
      },
      'source_data.get_by_asset': (params) {
        final hash = params['file_hash']?.toString() ?? '';
        sourceGetCounts[hash] = (sourceGetCounts[hash] ?? 0) + 1;
        if (this.failSourceGetWith500.contains(hash)) {
          return {
            'status': 'error',
            'code': 500,
            'error': {'type': 'DatabaseError', 'message': 'Temporary failure'},
          };
        }
        final src = sources[hash];
        if (src == null) {
          return {'status': 'error', 'code': 404, 'error_type': 'NotFound'};
        }
        return {'status': 'ok', 'code': 200, 'data': src};
      },
      'source_data.create': (params) {
        lastCreatePayload = Map<String, dynamic>.from(params);
        final created = {
          'id': 'src-new',
          'file_hash': params['file_hash'] ?? '',
          'source_type': params['source_type'] ?? '',
          'original_path': params['original_path'] ?? '',
          'created_at': '2026-01-03T00:00:00Z',
          'note': params['note'] ?? '',
        };
        sources[created['file_hash'] as String] = created;
        return {'status': 'ok', 'code': 201, 'data': created};
      },
    });
  }

  @override
  bool get isMockMode => _inner.isMockMode;

  @override
  bool get isInitialized => _inner.isInitialized;

  @override
  Stream<Map<String, dynamic>> get events => _inner.events;

  @override
  Future<void> initialize({String? storageRoot, String? dynamicLibraryPath}) =>
      _inner.initialize(
        storageRoot: storageRoot,
        dynamicLibraryPath: dynamicLibraryPath,
      );

  @override
  Future<Map<String, dynamic>> executeCommand(
    String action, [
    Map<String, dynamic>? params,
  ]) => _inner.executeCommand(action, params);

  @override
  Future<Map<String, dynamic>> rawDispatch(
    Map<dynamic, dynamic> requestPayload,
  ) => _inner.rawDispatch(requestPayload);

  @override
  Future<Map<String, dynamic>> listAudioDevices() => _inner.listAudioDevices();

  @override
  Future<Map<String, dynamic>> setAudioOutputDevice(String deviceId) =>
      _inner.setAudioOutputDevice(deviceId);

  @override
  Future<void> dispose() => _inner.dispose();
}

Widget _wrap(Widget child) {
  final notifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
  return ShadApp(
    themeMode: ThemeMode.dark,
    darkTheme: ShadThemeData(
      brightness: Brightness.dark,
      colorScheme: const ShadZincColorScheme.dark(),
    ),
    home: LyraDesignSystemScope(
      factory: ShadcnFactory(),
      tokens: LyraThemeTokens.dark(),
      themeModeNotifier: notifier,
      child: Scaffold(body: child),
    ),
  );
}

EditableText _editableInside(WidgetTester tester, Key inputKey) {
  return tester.widget<EditableText>(
    find
        .descendant(
          of: find.byKey(inputKey),
          matching: find.byType(EditableText),
        )
        .first,
  );
}

void main() {
  test(
    'SourceDataRepository.createSourceData sends strictly allowlisted Core fields',
    () async {
      final bridge = _MultiAssetBridge();
      addTearDown(bridge.dispose);
      final repo = SourceDataRepository(bridge);

      await repo.createSourceData(
        SourceData(
          id: 'client-ignored',
          fileHash: 'hash_wav_00000001',
          sourceType: 'vinyl_rip',
          originalPath: '/vinyl/side_a.wav',
          createdAt: DateTime.utc(2026, 2, 1),
          note: '24/96 needle drop',
        ),
      );

      expect(bridge.lastCreatePayload?.keys.toSet(), {
        'file_hash',
        'source_type',
        'original_path',
        'note',
      });
      expect(bridge.lastCreatePayload?['source_type'], 'vinyl_rip');
    },
  );

  test(
    'deriveAssetShortFormat supports DSD, DSF, DFF, and fallback tokens',
    () {
      Asset make(String mime) => Asset(
        fileHash: 'hash_test',
        mimeType: mime,
        fileSize: 1024,
        createdAt: DateTime.utc(2026),
      );
      expect(deriveAssetShortFormat(make('audio/x-dsf')), 'DSF');
      expect(deriveAssetShortFormat(make('audio/x-dff')), 'DFF');
      expect(deriveAssetShortFormat(make('audio/dsd')), 'DSD');
      expect(deriveAssetShortFormat(make('audio/flac')), 'FLAC');
      expect(deriveAssetShortFormat(make('')), 'FILE');
    },
  );

  testWidgets(
    'AudioAssetListSection hides single asset, renders compact rows, decouples delete, and shows shortHash only on format+size collision',
    (tester) async {
      final tokens = LyraThemeTokens.dark();
      final wav = Asset(
        fileHash: 'cccc3333_wav_0003',
        mimeType: 'audio/wav',
        fileSize: 42000000,
        createdAt: DateTime.utc(2026),
      );
      final flacA = Asset(
        fileHash: 'aaaa1111_flac_001',
        mimeType: 'audio/flac',
        fileSize: 25000000,
        createdAt: DateTime.utc(2026),
      );
      final flacB = Asset(
        fileHash: 'bbbb2222_flac_002',
        mimeType: 'audio/flac',
        fileSize: 25000000,
        createdAt: DateTime.utc(2026),
      );

      // Single asset is hidden.
      await tester.pumpWidget(
        _wrap(
          AudioAssetListSection(
            assets: [wav],
            selectedFileHash: wav.fileHash,
            onSelectAsset: (_) {},
          ),
        ),
      );
      expect(find.byKey(const Key('audio_asset_list_section')), findsNothing);

      // Two distinct format+size assets omit shortHash and per-row copy button.
      String? selected;
      String? deleted;
      await tester.pumpWidget(
        _wrap(
          AudioAssetListSection(
            assets: [flacA, wav],
            selectedFileHash: wav.fileHash,
            onSelectAsset: (a) => selected = a.fileHash,
            onDeleteAsset: (a) => deleted = a.fileHash,
          ),
        ),
      );
      expect(find.byKey(const Key('audio_asset_list_section')), findsOneWidget);
      expect(find.textContaining(wav.shortHash), findsNothing);
      expect(find.textContaining(flacA.shortHash), findsNothing);
      expect(find.byKey(Key('asset_copy_${flacA.fileHash}')), findsNothing);
      expect(find.byType(LyraBadge), findsOneWidget);
      expect(
        find.ancestor(
          of: find.byType(LyraBadge),
          matching: find.byType(LyraTooltip),
        ),
        findsOneWidget,
      );

      final selectedCard = tester.widget<Container>(
        find.byKey(Key('audio_asset_card_${wav.fileHash}')),
      );
      final border =
          (selectedCard.decoration! as BoxDecoration).border! as Border;
      expect(border.top.width, 1.5);
      expect(border.top.color, tokens.primary);

      await tester.tap(find.byKey(Key('asset_delete_${flacA.fileHash}')).first);
      await tester.pump();
      expect(deleted, flacA.fileHash);
      expect(selected, isNull);

      await tester.tap(find.byKey(Key('audio_asset_row_${flacA.fileHash}')));
      await tester.pump();
      expect(selected, flacA.fileHash);

      // Colliding format+size rows append shortHash; non-colliding WAV stays clean.
      await tester.pumpWidget(
        _wrap(
          AudioAssetListSection(
            assets: [flacA, flacB, wav],
            selectedFileHash: wav.fileHash,
            onSelectAsset: (_) {},
          ),
        ),
      );
      expect(find.textContaining(flacA.shortHash), findsOneWidget);
      expect(find.textContaining(flacB.shortHash), findsOneWidget);
      expect(find.textContaining(wav.shortHash), findsNothing);
    },
  );

  testWidgets(
    'Inspector omits AudioAssetListSection when audio has only one physical asset',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final bridge = _MultiAssetBridge(singleAsset: true);
      addTearDown(bridge.dispose);
      final service = CoreMusicService(bridge: bridge);
      const track = Track(
        id: 't-single',
        title: 'Single Asset',
        pcmHash: 'pcm-dual',
      );

      await tester.pumpWidget(
        _wrap(
          AudioInspectorDrawer(
            track: track,
            musicService: service,
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('audio_asset_list_section')), findsNothing);
      expect(find.text('File Hash'), findsOneWidget);
    },
  );

  testWidgets(
    'sourceData == null shows Add Record, hides header Close while open, blocks empty save, toggles presets, and confirms via diff dialog',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final bridge = _MultiAssetBridge(singleAsset: true, initialSources: {});
      addTearDown(bridge.dispose);
      final service = CoreMusicService(bridge: bridge);
      const track = Track(
        id: 't-empty-src',
        title: 'No Source Yet',
        pcmHash: 'pcm-dual',
      );

      await tester.pumpWidget(
        _wrap(
          AudioInspectorDrawer(
            track: track,
            musicService: service,
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Add Record'), findsOneWidget);
      expect(
        find.byKey(const Key('inspector_amend_source_button')),
        findsNothing,
      );

      await tester.ensureVisible(
        find.byKey(const Key('inspector_add_source_button')).first,
      );
      await tester.tap(
        find.byKey(const Key('inspector_add_source_button')).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Close'), findsNothing);
      expect(
        find.byKey(const Key('inspector_add_source_button')),
        findsNothing,
      );
      expect(find.text('Cancel'), findsOneWidget);
      expect(find.text('Review & Save…'), findsOneWidget);

      // Submitting blank form is blocked inline with no dialog or write.
      await tester.ensureVisible(
        find.byKey(const Key('provenance_save_button')).first,
      );
      await tester.tap(find.byKey(const Key('provenance_save_button')).first);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('provenance_form_error')), findsOneWidget);
      expect(find.byKey(const Key('metadata_diff_dialog')), findsNothing);
      expect(bridge.lastCreatePayload, isNull);

      // Re-tapping selected studio_master preset clears source_type.
      final studioChip = find.byKey(
        const Key('provenance_source_preset_studio_master'),
      );
      await tester.ensureVisible(studioChip);
      await tester.tap(studioChip);
      await tester.pump();
      expect(
        _editableInside(
          tester,
          const Key('provenance_source_type_input'),
        ).controller.text,
        'studio_master',
      );
      await tester.tap(studioChip);
      await tester.pump();
      expect(
        _editableInside(
          tester,
          const Key('provenance_source_type_input'),
        ).controller.text,
        isEmpty,
      );

      // Choose web_dl and enter a note, then cancel and confirm via diff dialog.
      await tester.tap(
        find.byKey(const Key('provenance_source_preset_web_dl')),
      );
      await tester.enterText(
        find.byKey(const Key('provenance_note_input')).first,
        'Bandcamp 24/48',
      );
      await tester.ensureVisible(
        find.byKey(const Key('provenance_save_button')).first,
      );
      await tester.tap(find.byKey(const Key('provenance_save_button')).first);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('metadata_diff_dialog')), findsOneWidget);
      expect(find.text('Confirm Source Record'), findsOneWidget);
      expect(find.text('Save Record'), findsOneWidget);
      expect(find.byKey(const Key('diff_dialog_warning_banner')), findsNothing);
      expect(bridge.lastCreatePayload, isNull);

      await tester.tap(
        find.byKey(const Key('diff_dialog_cancel_button')).first,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('asset_provenance_form')), findsOneWidget);
      expect(bridge.lastCreatePayload, isNull);

      await tester.tap(find.byKey(const Key('provenance_save_button')).first);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('diff_dialog_confirm_button')).first,
      );
      await tester.pumpAndSettle();

      expect(bridge.lastCreatePayload?['file_hash'], 'hash_wav_00000001');
      expect(bridge.lastCreatePayload?['source_type'], 'web_dl');
      expect(bridge.lastCreatePayload?['note'], 'Bandcamp 24/48');
      expect(find.text('Web DL'), findsOneWidget);
      expect(find.text('Bandcamp 24/48'), findsOneWidget);
      expect(find.text('Add Record'), findsNothing);
      expect(find.text('Amend Provenance…'), findsOneWidget);
    },
  );

  testWidgets(
    'Inspector lists WAV and FLAC dual assets, switches provenance, uses Amend Provenance… without leaking recordingLocation, blocks unchanged writes, and shows immutable warning',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final bridge = _MultiAssetBridge();
      addTearDown(bridge.dispose);
      final service = CoreMusicService(bridge: bridge);
      const track = Track(
        id: 't-dual',
        title: 'Dual Asset',
        pcmHash: 'pcm-dual',
        recordingLocation: 'Abbey Road Studio 2',
      );

      await tester.pumpWidget(
        _wrap(
          AudioInspectorDrawer(
            track: track,
            musicService: service,
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Both physical asset rows exist and WAV is preferred over FLAC regardless of RPC order.
      expect(
        find.byKey(const Key('audio_asset_row_hash_wav_00000001')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('audio_asset_row_hash_flac_0000002')),
        findsOneWidget,
      );
      expect(find.text('EAC AccurateRip 100%'), findsOneWidget);

      // Selecting the FLAC row updates active provenance display.
      await tester.ensureVisible(
        find.byKey(const Key('audio_asset_row_hash_flac_0000002')),
      );
      await tester.tap(
        find.byKey(const Key('audio_asset_row_hash_flac_0000002')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Qobuz 16/44.1'), findsOneWidget);
      expect(find.text('Add Record'), findsNothing);
      expect(find.text('Amend Provenance…'), findsOneWidget);
      expect(find.text('Abbey Road Studio 2'), findsNothing);

      // Open amendment form and ensure originalPath does not leak track.recordingLocation.
      await tester.ensureVisible(
        find.byKey(const Key('inspector_amend_source_button')).first,
      );
      await tester.tap(
        find.byKey(const Key('inspector_amend_source_button')).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Close'), findsNothing);
      expect(find.text('Review Amendment…'), findsOneWidget);
      expect(
        _editableInside(
          tester,
          const Key('provenance_original_path_input'),
        ).controller.text,
        isEmpty,
      );

      // Unchanged amendment is blocked inline.
      await tester.ensureVisible(
        find.byKey(const Key('provenance_save_button')).first,
      );
      await tester.tap(find.byKey(const Key('provenance_save_button')).first);
      await tester.pumpAndSettle();
      expect(find.text('No changes to save.'), findsOneWidget);
      expect(find.byKey(const Key('metadata_diff_dialog')), findsNothing);
      expect(bridge.lastCreatePayload, isNull);

      // Modifying note opens diff dialog with immutable revision warning before creating.
      await tester.enterText(
        find.byKey(const Key('provenance_note_input')).first,
        'Verified MD5 match',
      );
      await tester.ensureVisible(
        find.byKey(const Key('provenance_save_button')).first,
      );
      await tester.tap(find.byKey(const Key('provenance_save_button')).first);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('metadata_diff_dialog')), findsOneWidget);
      expect(
        find.byKey(const Key('diff_dialog_warning_banner')),
        findsOneWidget,
      );
      expect(
        find.textContaining('immutable provenance revision'),
        findsOneWidget,
      );
      expect(find.textContaining('source_data.get_by_asset'), findsOneWidget);
      expect(find.text('Append Revision'), findsOneWidget);
      expect(bridge.lastCreatePayload, isNull);

      await tester.tap(
        find.byKey(const Key('diff_dialog_confirm_button')).first,
      );
      await tester.pumpAndSettle();

      expect(bridge.lastCreatePayload?['file_hash'], 'hash_flac_0000002');
      expect(bridge.lastCreatePayload?['original_path'], '');
      expect(bridge.lastCreatePayload?['note'], 'Verified MD5 match');
      expect(find.text('Verified MD5 match'), findsOneWidget);
    },
  );

  testWidgets(
    'Inspector rejects ASCII control characters in source_type and original_path inline',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final bridge = _MultiAssetBridge(singleAsset: true, initialSources: {});
      addTearDown(bridge.dispose);
      final service = CoreMusicService(bridge: bridge);
      const track = Track(
        id: 't-ctrl',
        title: 'Control Char Guard',
        pcmHash: 'pcm-dual',
      );

      await tester.pumpWidget(
        _wrap(
          AudioInspectorDrawer(
            track: track,
            musicService: service,
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const Key('inspector_add_source_button')).first,
      );
      await tester.tap(
        find.byKey(const Key('inspector_add_source_button')).first,
      );
      await tester.pumpAndSettle();

      _editableInside(
        tester,
        const Key('provenance_source_type_input'),
      ).controller.text = 'cd\nrip';
      await tester.pump();
      await tester.ensureVisible(
        find.byKey(const Key('provenance_save_button')).first,
      );
      await tester.tap(find.byKey(const Key('provenance_save_button')).first);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('provenance_form_error')), findsOneWidget);
      expect(find.byKey(const Key('metadata_diff_dialog')), findsNothing);
      expect(bridge.lastCreatePayload, isNull);

      _editableInside(
        tester,
        const Key('provenance_source_type_input'),
      ).controller.text = 'cd_rip';
      _editableInside(
        tester,
        const Key('provenance_original_path_input'),
      ).controller.text = '/rips/track\n01.flac';
      await tester.pump();
      await tester.tap(find.byKey(const Key('provenance_save_button')).first);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('provenance_form_error')), findsOneWidget);
      expect(find.byKey(const Key('metadata_diff_dialog')), findsNothing);
      expect(bridge.lastCreatePayload, isNull);
    },
  );

  testWidgets(
    'Inspector caches 404 provenance lookups without caching transient 500 errors',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final bridge404 = _MultiAssetBridge(initialSources: {});
      addTearDown(bridge404.dispose);
      final service404 = CoreMusicService(bridge: bridge404);
      const track = Track(
        id: 't-cache',
        title: 'Cache Test',
        pcmHash: 'pcm-dual',
      );

      await tester.pumpWidget(
        _wrap(
          AudioInspectorDrawer(
            track: track,
            musicService: service404,
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(bridge404.sourceGetCounts['hash_flac_0000002'], 1);
      await tester.ensureVisible(
        find.byKey(const Key('audio_asset_row_hash_flac_0000002')),
      );
      await tester.tap(
        find.byKey(const Key('audio_asset_row_hash_flac_0000002')),
      );
      await tester.pumpAndSettle();
      expect(bridge404.sourceGetCounts['hash_flac_0000002'], 1);

      // Open form before switching tracks to confirm didUpdateWidget resets it.
      await tester.ensureVisible(
        find.byKey(const Key('inspector_add_source_button')).first,
      );
      await tester.tap(
        find.byKey(const Key('inspector_add_source_button')).first,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('asset_provenance_form')), findsOneWidget);

      final bridge500 = _MultiAssetBridge(
        initialSources: {},
        failSourceGetWith500: {'hash_flac_0000002'},
      );
      addTearDown(bridge500.dispose);
      final service500 = CoreMusicService(bridge: bridge500);

      await tester.pumpWidget(
        _wrap(
          AudioInspectorDrawer(
            track: const Track(
              id: 't-cache-500',
              title: 'Cache 500 Test',
              pcmHash: 'pcm-dual',
            ),
            musicService: service500,
            onClose: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('asset_provenance_form')), findsNothing);
      expect(bridge500.sourceGetCounts['hash_flac_0000002'], 1);
      await tester.ensureVisible(
        find.byKey(const Key('audio_asset_row_hash_flac_0000002')),
      );
      await tester.tap(
        find.byKey(const Key('audio_asset_row_hash_flac_0000002')),
      );
      await tester.pumpAndSettle();
      expect(bridge500.sourceGetCounts['hash_flac_0000002'], 2);
    },
  );

  test(
    'Core source_data.get_by_asset returns the latest appended revision',
    () async {
      final native = await NativeTestBridge.create();
      addTearDown(native.dispose);

      const fileHash =
          'aa11bb22cc33dd44ee55ff6600112233445566778899aabbccddeeff00112233';
      await native.executeCommand('CreateAsset', {
        'file_hash': fileHash,
        'mime_type': 'audio/flac',
        'asset_type': 'audio',
        'file_size': 1024,
      });

      final first = await native.executeCommand('source_data.create', {
        'file_hash': fileHash,
        'source_type': 'web_dl',
        'original_path': '/dl/v1.flac',
        'note': 'First revision',
      });
      expect(first['code'], 201);

      final second = await native.executeCommand('source_data.create', {
        'file_hash': fileHash,
        'source_type': 'studio_master',
        'original_path': '/master/v2.flac',
        'note': 'Latest revision',
      });
      expect(second['code'], 201);

      final fetched = await native.executeCommand('source_data.get_by_asset', {
        'file_hash': fileHash,
      });
      expect(fetched['code'], 200);
      final data = fetched['data'] as Map<String, dynamic>;
      expect(data['id'], (second['data'] as Map<String, dynamic>)['id']);
      expect(data['source_type'], 'studio_master');
      expect(data['note'], 'Latest revision');
    },
    skip: !NativeTestBridge.isAvailable ? 'liblyra_core.so not built' : false,
  );

  testWidgets(
    'ImportSourceSection updates collapsed indicator via controller listeners and displays batch helper note',
    (tester) async {
      final typeController = TextEditingController();
      final noteController = TextEditingController();
      addTearDown(typeController.dispose);
      addTearDown(noteController.dispose);

      await tester.pumpWidget(
        _wrap(
          ImportSourceSection(
            sourceTypeController: typeController,
            noteController: noteController,
          ),
        ),
      );

      expect(find.text('Source Provenance (optional)'), findsOneWidget);
      typeController.text = 'studio_master';
      await tester.pump();
      expect(find.text('Source Provenance (set)'), findsOneWidget);

      typeController.clear();
      await tester.pump();
      expect(find.text('Source Provenance (optional)'), findsOneWidget);

      await tester.tap(
        find.byKey(const Key('import_source_disclosure_toggle')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('import_source_batch_helper_note')),
        findsOneWidget,
      );
      expect(find.textContaining('already in the CAS pool'), findsOneWidget);
    },
  );

  testWidgets(
    'ImportAudioModal hides ImportSourceSection when onImportTrackWithOptions is null',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrap(
          ImportAudioModal(
            isMockMode: false,
            onClose: () {},
            onImportFile:
                ({
                  required sourcePath,
                  bool importEmbeddedLyrics = true,
                }) async => const Track(id: 't-legacy', title: 'Legacy'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(ImportSourceSection), findsNothing);
      expect(
        find.byKey(const Key('import_source_disclosure_toggle')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'ImportAudioModal forwards optional provenance sourceType and note via progressive disclosure',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      ImportEmbeddedFlags? capturedFlags;

      await tester.pumpWidget(
        _wrap(
          ImportAudioModal(
            isMockMode: false,
            onClose: () {},
            onImportTrackWithOptions:
                ({required sourcePath, required flags}) async {
                  capturedFlags = flags;
                  return const Track(
                    id: 't-new',
                    title: 'Imported',
                    pcmHash: 'pcm-new',
                  );
                },
            onBatchComplete: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('import_source_path_input')).first,
        '/music/album/01.flac',
      );
      // Collapsed by default.
      expect(find.byKey(const Key('import_source_type_input')), findsNothing);

      await tester.tap(
        find.byKey(const Key('import_source_disclosure_toggle')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('import_source_batch_helper_note')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('import_source_preset_cd_rip')));
      await tester.enterText(
        find.byKey(const Key('import_source_note_input')).first,
        'Japan 1st press',
      );
      await tester.pumpAndSettle();

      final importBtn = find.textContaining('Import').last;
      await tester.tap(importBtn);
      await tester.pumpAndSettle();

      expect(capturedFlags?.sourceType, 'cd_rip');
      expect(capturedFlags?.note, 'Japan 1st press');
      await tester.pump(const Duration(milliseconds: 300));
    },
  );

  testWidgets(
    'ImportAudioModal shows CAS skip hint for existing CAS files and snapshots provenance for batch import',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final firstImport = Completer<Track>();
      final captured = <String, ImportEmbeddedFlags>{};

      await tester.pumpWidget(
        _wrap(
          ImportAudioModal(
            isMockMode: false,
            onClose: () {},
            onPickFilesWithStatus: () async => (
              pickerAvailable: true,
              paths: ['/music/01.flac', '/music/02.flac', '/music/03.flac'],
            ),
            onProbeTrack:
                ({
                  required sourcePath,
                  bool includeCoverThumbnail = false,
                }) async => TrackProbeMetadata(
                  sourcePath: sourcePath,
                  fileName: sourcePath.split('/').last,
                  fallbackTitle: sourcePath.split('/').last,
                  alreadyInCas: sourcePath.endsWith('02.flac'),
                ),
            onImportTrackWithOptions:
                ({required sourcePath, required flags}) async {
                  captured[sourcePath] = flags;
                  if (sourcePath.endsWith('01.flac')) {
                    return firstImport.future;
                  }
                  return const Track(
                    id: 't-2',
                    title: 'Track 2',
                    pcmHash: 'pcm-2',
                  );
                },
            onBatchComplete: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('import_browse_button')).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.byKey(const Key('import_browse_files_option')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('import_source_cas_skip_hint')),
        findsNothing,
      );

      await tester.tap(
        find.byKey(const Key('import_source_disclosure_toggle')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('import_source_preset_cd_rip')));
      await tester.enterText(
        find.byKey(const Key('import_source_note_input')).first,
        'Initial note',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('import_source_cas_skip_hint')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('import_submit_button')).first);
      await tester.pump();

      // Mutate controllers mid-batch; queued file 2 must still receive initial snapshot.
      _editableInside(
        tester,
        const Key('import_source_type_input'),
      ).controller.text = 'vinyl_rip';
      _editableInside(
        tester,
        const Key('import_source_note_input'),
      ).controller.text = 'Mutated mid-batch';
      await tester.pump();

      firstImport.complete(
        const Track(id: 't-1', title: 'Track 1', pcmHash: 'pcm-1'),
      );
      await tester.pumpAndSettle();

      expect(captured['/music/01.flac']?.sourceType, 'cd_rip');
      expect(captured['/music/01.flac']?.note, 'Initial note');
      expect(captured['/music/03.flac']?.sourceType, 'cd_rip');
      expect(captured['/music/03.flac']?.note, 'Initial note');
      await tester.pump(const Duration(milliseconds: 300));
    },
  );
}
