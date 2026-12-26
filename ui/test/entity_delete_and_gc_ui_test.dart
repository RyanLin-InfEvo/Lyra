// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:ui/design_system/widgets/lyra_button.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/core/bridge/lyra_bridge.dart'
    show LyraBridge, LyraBridgeException;
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/features/cas_pool/controllers/cas_controller.dart';
import 'package:ui/features/cas_pool/widgets/orphan_inspection_dialog.dart';
import 'package:ui/features/common/dialogs/entity_delete_confirm_dialog.dart';
import 'package:ui/features/inspector/audio_inspector_drawer.dart';
import 'package:ui/features/models/asset.dart';
import 'package:ui/features/models/audio.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/services/core_music_service.dart';

import 'helpers/native_test_bridge.dart';
import 'helpers/stub_lyra_bridge.dart';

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
    return {
      'code': e.code,
      'status': 'error',
      'error': {'message': e.message},
    };
  }
}

String _hex64(String hexSeed) => hexSeed.padLeft(64, '0');

StubLyraBridge _createOrphanStubBridge() {
  final bridge = StubLyraBridge.permissive();
  final orphanAudios = <String>{};
  final orphanAssets = <Map<String, dynamic>>[];

  Map<String, dynamic> ok(Object? data, {int code = 200}) => {
    'code': code,
    'status': 'success',
    'data': data,
  };

  Map<String, dynamic> buildPruneResponse(Map<String, dynamic> params) {
    final dryRun = params['dry_run'] == true;
    final pruneAudio = params['prune_unreferenced_audio'] == true;
    final rawFileHashes = params['file_hashes'];
    final selectedHashes = rawFileHashes is List
        ? rawFileHashes.map((e) => e.toString()).toSet()
        : null;

    final allOrphans = orphanAssets
        .map(
          (a) => {
            'file_hash': a['file_hash'],
            'source': 'db_orphan',
            'file_exists': true,
            'file_size': a['file_size'] ?? 0,
            'mime_type': a['mime_type'] ?? 'audio/flac',
            'asset_type': a['asset_type'] ?? 'audio',
          },
        )
        .toList();

    final deletedAssets = orphanAssets.where((a) {
      final hash = a['file_hash']?.toString() ?? '';
      return selectedHashes == null || selectedHashes.contains(hash);
    }).toList();

    final prunedAudioSet = <String>{};
    if (pruneAudio) {
      prunedAudioSet.addAll(orphanAudios);
      for (final asset in deletedAssets) {
        final pcm = asset['pcm_hash']?.toString();
        if (pcm != null && pcm.isNotEmpty) {
          prunedAudioSet.add(pcm);
        }
      }
    }
    final prunedAudios = prunedAudioSet.toList()..sort();

    final deletedOrphanCount = selectedHashes == null
        ? allOrphans.length
        : allOrphans
              .where((o) => selectedHashes.contains(o['file_hash']))
              .length;
    final freedBytes = deletedAssets.fold<int>(
      0,
      (sum, a) => sum + ((a['file_size'] as int?) ?? 0),
    );

    if (!dryRun) {
      final removedHashes = deletedAssets
          .map((a) => a['file_hash']?.toString() ?? '')
          .toSet();
      orphanAssets.removeWhere((a) => removedHashes.contains(a['file_hash']));
      orphanAudios.removeWhere(prunedAudioSet.contains);
    }

    return ok({
      'dry_run': dryRun,
      'deleted_count': deletedOrphanCount,
      'freed_bytes': freedBytes,
      'pruned_audio_count': prunedAudios.length,
      'pruned_audio_hashes': prunedAudios,
      'pruned_image_count': 0,
      'pruned_text_count': 0,
      'orphans': dryRun
          ? (selectedHashes == null
                ? allOrphans
                : allOrphans
                      .where((o) => selectedHashes.contains(o['file_hash']))
                      .toList())
          : deletedAssets,
      'failed_files': const <Map<String, dynamic>>[],
    });
  }

  bridge.onCommands({
    'CreateAudio': (p) {
      final pcm = p['pcm_hash']?.toString() ?? '';
      orphanAudios.add(pcm);
      return ok({'pcm_hash': pcm}, code: 201);
    },
    'GetAudio': (p) {
      final pcm = p['pcm_hash']?.toString() ?? '';
      if (!orphanAudios.contains(pcm)) {
        return {
          'code': 404,
          'status': 'error',
          'error': {'type': 'AudioNotFound', 'message': 'Audio not found'},
        };
      }
      return ok({'pcm_hash': pcm});
    },
    'CreateAsset': (p) {
      orphanAssets.add(Map<String, dynamic>.from(p));
      return ok({'file_hash': p['file_hash']}, code: 201);
    },
    'cas.prune_orphans': buildPruneResponse,
    'cas.stats': (_) => ok({
      'total_objects': orphanAssets.length,
      'total_bytes': orphanAssets.fold<int>(
        0,
        (s, a) => s + ((a['file_size'] as int?) ?? 0),
      ),
      'audio_bytes': 0,
      'image_bytes': 0,
      'text_bytes': 0,
      'other_bytes': 0,
      'disk_objects': orphanAssets.length,
      'disk_bytes': 0,
      'has_disk_mismatch': false,
      'waveform_cache_bytes': 0,
      'database_bytes': 0,
      'orphaned_count': orphanAssets.length,
      'orphaned_bytes': orphanAssets.fold<int>(
        0,
        (s, a) => s + ((a['file_size'] as int?) ?? 0),
      ),
    }),
  });
  return bridge;
}

Widget _wrap(Widget child) {
  final notifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
  return ShadApp(
    home: LyraDesignSystemScope(
      factory: ShadcnFactory(),
      tokens: LyraThemeTokens.dark(),
      themeModeNotifier: notifier,
      child: Material(child: SizedBox(width: 1100, height: 800, child: child)),
    ),
  );
}

void main() {
  group('Slice 8 entity deletes & opt-in CAS GC', () {
    test(
      'Native Core enforces 404/409 lifecycle rules for track/audio/asset.delete',
      () async {
        final native = await NativeTestBridge.create();
        addTearDown(native.dispose);
        final bridge = native.bridge;

        final pcmMissing = _hex64('f0');
        final pcmRoot = _hex64('01');
        final pcmChild = _hex64('02');

        expect(
          (await _dispatchAllowError(bridge, 'track.delete', {
            'id': '00000000-0000-4000-8000-000000000099',
          }))['code'],
          404,
        );
        expect(
          (await _dispatchAllowError(bridge, 'audio.delete', {
            'pcm_hash': pcmMissing,
          }))['code'],
          404,
        );
        expect(
          (await _dispatchAllowError(bridge, 'asset.delete', {
            'file_hash': _hex64('f1'),
          }))['code'],
          404,
        );

        final rootRes = await bridge.executeCommand('CreateAudio', {
          'pcm_hash': pcmRoot,
        });
        expect(rootRes['code'], 201);
        final childRes = await bridge.executeCommand('CreateAudio', {
          'pcm_hash': pcmChild,
          'parent_hash': pcmRoot,
        });
        expect(childRes['code'], 201);
        final trRes = await bridge.executeCommand('CreateTrack', {
          'title': 'Lifecycle Test Track',
          'pcm_hash': pcmChild,
        });
        expect(trRes['code'], 201);
        final trackId = (trRes['data'] as Map)['id'] as String;

        expect(
          (await _dispatchAllowError(bridge, 'audio.delete', {
            'pcm_hash': pcmChild,
          }))['code'],
          409,
        );
        expect(
          (await _dispatchAllowError(bridge, 'audio.delete', {
            'pcm_hash': pcmRoot,
          }))['code'],
          409,
        );

        expect(
          (await bridge.executeCommand('track.delete', {
            'id': trackId,
          }))['code'],
          200,
        );
        expect(
          (await bridge.executeCommand('GetAudio', {
            'pcm_hash': pcmChild,
          }))['code'],
          200,
        );
        expect(
          (await bridge.executeCommand('audio.delete', {
            'pcm_hash': pcmChild,
          }))['code'],
          200,
        );
        expect(
          (await bridge.executeCommand('audio.delete', {
            'pcm_hash': pcmRoot,
          }))['code'],
          200,
        );

        final badFlag = await _dispatchAllowError(bridge, 'cas.prune_orphans', {
          'prune_unreferenced_audio': null,
        });
        expect(badFlag['code'], 400);
      },
      skip: !NativeTestBridge.isAvailable,
    );

    test(
      'Native Core cas.prune_orphans opt-in audio GC protects kept parent',
      () async {
        final native = await NativeTestBridge.create();
        addTearDown(native.dispose);
        final bridge = native.bridge;

        final pcmKeptRoot = _hex64('11');
        final pcmKeptChild = _hex64('12');
        final pcmOrphan = _hex64('13');

        await bridge.executeCommand('CreateAudio', {'pcm_hash': pcmKeptRoot});
        await bridge.executeCommand('CreateAudio', {
          'pcm_hash': pcmKeptChild,
          'parent_hash': pcmKeptRoot,
        });
        await bridge.executeCommand('CreateTrack', {
          'title': 'Keeps Root Alive',
          'pcm_hash': pcmKeptChild,
        });
        await bridge.executeCommand('CreateAudio', {'pcm_hash': pcmOrphan});

        final dryOff = await bridge.executeCommand('cas.prune_orphans', {
          'dry_run': true,
        });
        expect((dryOff['data'] as Map)['pruned_audio_count'], 0);

        final dryOn = await bridge.executeCommand('cas.prune_orphans', {
          'dry_run': true,
          'prune_unreferenced_audio': true,
        });
        final previewHashes =
            ((dryOn['data'] as Map)['pruned_audio_hashes'] as List)
                .cast<String>();
        expect(previewHashes, contains(pcmOrphan));
        expect(previewHashes, isNot(contains(pcmKeptRoot)));
        expect(previewHashes, isNot(contains(pcmKeptChild)));

        final execOn = await bridge.executeCommand('cas.prune_orphans', {
          'dry_run': false,
          'prune_unreferenced_audio': true,
        });
        expect(execOn['code'], 200);
        expect(
          (await _dispatchAllowError(bridge, 'GetAudio', {
            'pcm_hash': pcmOrphan,
          }))['code'],
          404,
        );
        expect(
          (await bridge.executeCommand('GetAudio', {
            'pcm_hash': pcmKeptRoot,
          }))['code'],
          200,
        );
      },
      skip: !NativeTestBridge.isAvailable,
    );

    testWidgets(
      'EntityDeleteConfirmDialog shows tailored scope copy for track, audio, asset',
      (tester) async {
        for (final kind in const [
          EntityDeleteKind.track,
          EntityDeleteKind.audio,
          EntityDeleteKind.asset,
        ]) {
          await tester.pumpWidget(
            _wrap(EntityDeleteConfirmDialog(kind: kind, entityName: 'Item X')),
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('entity_delete_confirm_dialog')),
            findsOneWidget,
          );
          expect(find.textContaining('Item X'), findsOneWidget);
        }
      },
    );

    testWidgets(
      'OrphanInspectionDialog renders 3 unchecked-by-default opt-in GC toggles and re-scans',
      (tester) async {
        final bridge = _createOrphanStubBridge();
        await bridge.initialize();
        addTearDown(bridge.dispose);
        await bridge.executeCommand('CreateAudio', {
          'pcm_hash': 'pcm_ui_orphan',
        });
        final controller = CasController(bridge: bridge);
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _wrap(OrphanInspectionDialog(controller: controller, onClose: () {})),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('orphan_gc_audio_checkbox')), findsWidgets);
        expect(
          find.byKey(const Key('orphan_gc_images_checkbox')),
          findsWidgets,
        );
        expect(find.byKey(const Key('orphan_gc_texts_checkbox')), findsWidgets);
        expect(
          find.byKey(const Key('orphan_gc_preview_summary')),
          findsNothing,
        );

        await tester.tap(find.text('Unreferenced audio'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('orphan_gc_preview_summary')),
          findsOneWidget,
        );
        expect(find.textContaining('audio'), findsWidgets);
      },
    );

    testWidgets(
      'AudioInspectorDrawer shows Delete Track button when callback provided',
      (tester) async {
        final bridge = StubLyraBridge.permissive();
        await bridge.initialize();
        addTearDown(bridge.dispose);
        final service = CoreMusicService(bridge: bridge);
        var tapped = false;

        await tester.pumpWidget(
          _wrap(
            AudioInspectorDrawer(
              track: const Track(
                id: 't-del',
                title: 'Track To Remove',
                pcmHash: 'p-1',
              ),
              initialAudio: Audio(
                pcmHash: 'p-1',
                assets: [
                  Asset(
                    fileHash: 'f-1',
                    mimeType: 'audio/flac',
                    fileSize: 1024,
                    createdAt: DateTime(2026, 1, 1),
                  ),
                ],
              ),
              musicService: service,
              onClose: () {},
              onDeleteTrack: () => tapped = true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final btn = find
            .byKey(const Key('inspector_delete_track_button'))
            .first;
        await tester.ensureVisible(btn);
        await tester.tap(btn);
        await tester.pump();
        expect(tapped, isTrue);
      },
    );

    testWidgets(
      'OrphanInspectionDialog permits zero-blob entity-only delete when blobs are unchecked',
      (tester) async {
        final bridge = _createOrphanStubBridge();
        await bridge.initialize();
        addTearDown(bridge.dispose);
        await bridge.executeCommand('cas.prune_orphans', {
          'dry_run': false,
          'prune_unreferenced_audio': true,
          'prune_unreferenced_images': true,
          'prune_unreferenced_texts': true,
        });
        await bridge.executeCommand('CreateAudio', {
          'pcm_hash': 'pcm_ui_guard',
        });
        final blobHash = 'a' * 64;
        await bridge.executeCommand('CreateAsset', {
          'file_hash': blobHash,
          'mime_type': 'audio/flac',
          'asset_type': 'audio',
          'file_size': 512,
        });
        final controller = CasController(bridge: bridge);
        addTearDown(controller.dispose);
        var closed = false;

        await tester.pumpWidget(
          _wrap(
            OrphanInspectionDialog(
              controller: controller,
              onClose: () => closed = true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Unreferenced audio'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Deselect All'));
        await tester.pumpAndSettle();

        expect(find.text('Delete Records (1)'), findsOneWidget);
        final btn = tester.widget<LyraButton>(
          find.byWidgetPredicate(
            (w) =>
                w is LyraButton &&
                w.key == const Key('orphan_dialog_confirm_button'),
          ),
        );
        expect(btn.onPressed, isNotNull);

        await tester.tap(
          find.byKey(const Key('orphan_dialog_confirm_button')).first,
        );
        await tester.pumpAndSettle();
        expect(closed, isTrue);
        expect(
          (await bridge.executeCommand('GetAudio', {
            'pcm_hash': 'pcm_ui_guard',
          }))['code'],
          404,
        );
        final remaining = await bridge.executeCommand('cas.prune_orphans', {
          'dry_run': true,
        });
        final orphans = (remaining['data'] as Map)['orphans'] as List;
        expect(orphans.length, 1);
        expect((orphans.first as Map)['file_hash'], blobHash);
      },
    );

    testWidgets(
      'OrphanInspectionDialog refreshes selection preview and disables Delete with hint when 0 entities match empty selection',
      (tester) async {
        final bridge = _createOrphanStubBridge();
        await bridge.initialize();
        addTearDown(bridge.dispose);
        await bridge.executeCommand('cas.prune_orphans', {
          'dry_run': false,
          'prune_unreferenced_audio': true,
          'prune_unreferenced_images': true,
          'prune_unreferenced_texts': true,
        });
        await bridge.executeCommand('CreateAsset', {
          'file_hash': 'b' * 64,
          'mime_type': 'audio/flac',
          'asset_type': 'audio',
          'file_size': 512,
          'pcm_hash': 'pcm_backed_only',
        });
        final controller = CasController(bridge: bridge);
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _wrap(OrphanInspectionDialog(controller: controller, onClose: () {})),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Unreferenced audio'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Deselect All'));
        await tester.pumpAndSettle();

        final btn = tester.widget<LyraButton>(
          find.byWidgetPredicate(
            (w) =>
                w is LyraButton &&
                w.key == const Key('orphan_dialog_confirm_button'),
          ),
        );
        expect(btn.onPressed, isNull);
        expect(find.byKey(const Key('orphan_select_hint')), findsOneWidget);
        expect(find.text('Select at least one file to prune.'), findsOneWidget);
        // Full orphan catalog remains visible after filtered dry-run refresh.
        expect(find.textContaining('0 of 1 selected'), findsOneWidget);
      },
    );

    testWidgets(
      'OrphanInspectionDialog shows Close when all clear and neutral warning when only entity records are queued',
      (tester) async {
        final bridge = _createOrphanStubBridge();
        await bridge.initialize();
        addTearDown(bridge.dispose);
        await bridge.executeCommand('cas.prune_orphans', {
          'dry_run': false,
          'prune_unreferenced_audio': true,
          'prune_unreferenced_images': true,
          'prune_unreferenced_texts': true,
        });
        await bridge.executeCommand('CreateAudio', {
          'pcm_hash': 'pcm_meta_only',
        });
        final controller = CasController(bridge: bridge);
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _wrap(OrphanInspectionDialog(controller: controller, onClose: () {})),
        );
        await tester.pumpAndSettle();

        expect(find.text('No orphaned blobs found.'), findsOneWidget);
        expect(find.text('Close'), findsOneWidget);

        await tester.tap(find.text('Unreferenced audio'));
        await tester.pumpAndSettle();

        expect(find.text('No orphaned files on disk.'), findsOneWidget);
        expect(find.text('No orphaned blobs found.'), findsNothing);
        expect(find.text('Cancel'), findsOneWidget);
        expect(find.text('Delete Records (1)'), findsOneWidget);
      },
    );

    testWidgets(
      'OrphanInspectionDialog invokes onPruned on partial failure when entity records were pruned',
      (tester) async {
        final bridge = StubLyraBridge.permissive();
        await bridge.initialize();
        addTearDown(bridge.dispose);
        final orphanHash = 'c' * 64;
        bridge.onCommand('cas.prune_orphans', (params) {
          if (params['dry_run'] == true) {
            return {
              'code': 200,
              'data': {
                'dry_run': true,
                'deleted_count': 1,
                'freed_bytes': 128,
                'pruned_audio_count': 1,
                'pruned_audio_hashes': ['pcm_partial_pruned'],
                'orphans': [
                  {
                    'file_hash': orphanHash,
                    'source': 'db_orphan',
                    'file_exists': true,
                    'file_size': 128,
                    'mime_type': 'audio/flac',
                    'asset_type': 'audio',
                  },
                ],
                'failed_files': const <Map<String, dynamic>>[],
              },
            };
          }
          return {
            'code': 200,
            'data': {
              'dry_run': false,
              'deleted_count': 0,
              'freed_bytes': 0,
              'pruned_audio_count': 1,
              'pruned_audio_hashes': ['pcm_partial_pruned'],
              'orphans': const <Map<String, dynamic>>[],
              'failed_files': [
                {
                  'file_hash': orphanHash,
                  'source': 'db_orphan',
                  'path': '/cas/objects/cc/cc/$orphanHash.flac',
                  'stage': 'stage_rename',
                  'reason': 'Permission denied',
                },
              ],
            },
          };
        });
        final controller = CasController(bridge: bridge);
        addTearDown(controller.dispose);
        var onPrunedCalls = 0;

        await tester.pumpWidget(
          _wrap(
            OrphanInspectionDialog(
              controller: controller,
              onClose: () {},
              onPruned: (_) async => onPrunedCalls++,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('orphan_dialog_confirm_button')).first,
        );
        await tester.pumpAndSettle();
        expect(onPrunedCalls, 1);
      },
    );

    testWidgets(
      'EntityDeleteConfirmDialog wraps content in an autofocused Focus node',
      (tester) async {
        await tester.pumpWidget(
          _wrap(
            const EntityDeleteConfirmDialog(
              kind: EntityDeleteKind.track,
              entityName: 'Focused Track',
            ),
          ),
        );
        await tester.pumpAndSettle();

        final focusAncestors = find.ancestor(
          of: find.byKey(const Key('entity_delete_confirm_dialog')),
          matching: find.byType(Focus),
        );
        expect(focusAncestors, findsWidgets);
        expect(tester.widget<Focus>(focusAncestors.first).autofocus, isTrue);
      },
    );

    test(
      'Native Core cas.prune_orphans keeps dry-run/live parity with zero-blob entities under file_hashes filter',
      () async {
        final native = await NativeTestBridge.create();
        addTearDown(native.dispose);
        final bridge = native.bridge;
        final fSel = 'd' * 64;
        final fKeep = 'e' * 64;
        final pcmZero = _hex64('21');
        final pcmSel = _hex64('22');
        final pcmKeep = _hex64('23');
        await bridge.executeCommand('CreateAudio', {'pcm_hash': pcmZero});
        await bridge.executeCommand('CreateAsset', {
          'file_hash': fSel,
          'mime_type': 'audio/flac',
          'asset_type': 'audio',
          'file_size': 256,
          'pcm_hash': pcmSel,
        });
        await bridge.executeCommand('CreateAsset', {
          'file_hash': fKeep,
          'mime_type': 'audio/flac',
          'asset_type': 'audio',
          'file_size': 256,
          'pcm_hash': pcmKeep,
        });

        final dryEmpty = await bridge.executeCommand('cas.prune_orphans', {
          'dry_run': true,
          'file_hashes': const <String>[],
          'prune_unreferenced_audio': true,
        });
        expect((dryEmpty['data'] as Map)['deleted_count'], 0);
        expect((dryEmpty['data'] as Map)['pruned_audio_hashes'], [pcmZero]);

        final drySub = await bridge.executeCommand('cas.prune_orphans', {
          'dry_run': true,
          'file_hashes': [fSel],
          'prune_unreferenced_audio': true,
        });
        expect((drySub['data'] as Map)['deleted_count'], 1);
        expect((drySub['data'] as Map)['pruned_audio_hashes'], [
          pcmZero,
          pcmSel,
        ]);

        final liveSub = await bridge.executeCommand('cas.prune_orphans', {
          'dry_run': false,
          'file_hashes': [fSel],
          'prune_unreferenced_audio': true,
        });
        expect((liveSub['data'] as Map)['deleted_count'], 1);
        expect((liveSub['data'] as Map)['pruned_audio_hashes'], [
          pcmZero,
          pcmSel,
        ]);
        expect(
          (await bridge.executeCommand('GetAudio', {
            'pcm_hash': pcmKeep,
          }))['code'],
          200,
        );
      },
      skip: !NativeTestBridge.isAvailable,
    );

    test('CasController formats bridge errors via formatBridgeError', () async {
      final bridge = StubLyraBridge();
      await bridge.initialize();
      addTearDown(bridge.dispose);
      bridge.onCommand('cas.prune_orphans', (_) {
        throw const LyraBridgeException(
          'Storage temporarily locked',
          code: 503,
        );
      });
      final controller = CasController(bridge: bridge);
      addTearDown(controller.dispose);

      await controller.inspectOrphans();
      expect(controller.lastErrorMessage, 'Storage temporarily locked');
    });

    test(
      'Native Core admits unreferenced entities on pinned shared assets under empty file_hashes',
      () async {
        final native = await NativeTestBridge.create();
        addTearDown(native.dispose);
        final bridge = native.bridge;

        final hPinned = '1' * 64;
        final hUnpinned = '2' * 64;
        final pcmPinRoot = _hex64('31');
        final pcmPinChild = _hex64('32');
        final pcmPinDeadShared = _hex64('33');
        final pcmUnpinA = _hex64('34');
        final pcmUnpinB = _hex64('35');
        await bridge.executeCommand('CreateAudio', {'pcm_hash': pcmPinRoot});
        await bridge.executeCommand('CreateAudio', {
          'pcm_hash': pcmPinChild,
          'parent_hash': pcmPinRoot,
        });
        await bridge.executeCommand('CreateTrack', {
          'title': 'Pin Holder',
          'pcm_hash': pcmPinChild,
        });
        await bridge.executeCommand('CreateAsset', {
          'file_hash': hPinned,
          'mime_type': 'audio/flac',
          'asset_type': 'audio',
          'file_size': 256,
          'pcm_hash': pcmPinRoot,
        });
        await bridge.executeCommand('CreateAsset', {
          'file_hash': hPinned,
          'mime_type': 'audio/flac',
          'asset_type': 'audio',
          'file_size': 256,
          'pcm_hash': pcmPinDeadShared,
        });
        await bridge.executeCommand('CreateAsset', {
          'file_hash': hUnpinned,
          'mime_type': 'audio/flac',
          'asset_type': 'audio',
          'file_size': 256,
          'pcm_hash': pcmUnpinA,
        });
        await bridge.executeCommand('CreateAsset', {
          'file_hash': hUnpinned,
          'mime_type': 'audio/flac',
          'asset_type': 'audio',
          'file_size': 256,
          'pcm_hash': pcmUnpinB,
        });

        final dryAll = await bridge.executeCommand('cas.prune_orphans', {
          'dry_run': true,
          'prune_unreferenced_audio': true,
        });
        final dryAllData = dryAll['data'] as Map;
        final dryAllOrphans = (dryAllData['orphans'] as List)
            .map((o) => (o as Map)['file_hash'] as String)
            .toList();
        expect(dryAllOrphans, [hUnpinned]);
        expect(dryAllData['pruned_audio_hashes'], [
          pcmPinDeadShared,
          pcmUnpinA,
          pcmUnpinB,
        ]);

        final dryEmpty = await bridge.executeCommand('cas.prune_orphans', {
          'dry_run': true,
          'file_hashes': const <String>[],
          'prune_unreferenced_audio': true,
        });
        final dryEmptyData = dryEmpty['data'] as Map;
        expect(dryEmptyData['deleted_count'], 0);
        expect(dryEmptyData['orphans'], isEmpty);
        expect(dryEmptyData['pruned_audio_hashes'], [pcmPinDeadShared]);

        final liveEmpty = await bridge.executeCommand('cas.prune_orphans', {
          'dry_run': false,
          'file_hashes': const <String>[],
          'prune_unreferenced_audio': true,
        });
        final liveEmptyData = liveEmpty['data'] as Map;
        expect(liveEmptyData['deleted_count'], 0);
        expect(liveEmptyData['pruned_audio_hashes'], [pcmPinDeadShared]);
        expect(
          (await _dispatchAllowError(bridge, 'GetAudio', {
            'pcm_hash': pcmPinDeadShared,
          }))['code'],
          404,
        );
        expect(
          (await bridge.executeCommand('GetAudio', {
            'pcm_hash': pcmPinRoot,
          }))['code'],
          200,
        );
        expect(
          (await bridge.executeCommand('GetAudio', {
            'pcm_hash': pcmUnpinA,
          }))['code'],
          200,
        );
        expect(
          (await bridge.executeCommand('GetAudio', {
            'pcm_hash': pcmUnpinB,
          }))['code'],
          200,
        );

        final liveUnpinned = await bridge.executeCommand('cas.prune_orphans', {
          'dry_run': false,
          'file_hashes': [hUnpinned],
          'prune_unreferenced_audio': true,
        });
        final liveUnpinnedData = liveUnpinned['data'] as Map;
        expect(liveUnpinnedData['deleted_count'], 1);
        expect(liveUnpinnedData['pruned_audio_hashes'], [pcmUnpinA, pcmUnpinB]);

        final afterAll = await bridge.executeCommand('cas.prune_orphans', {
          'dry_run': true,
          'prune_unreferenced_audio': true,
        });
        final afterData = afterAll['data'] as Map;
        expect(afterData['orphans'], isEmpty);
        expect(afterData['pruned_audio_count'], 0);
      },
      skip: !NativeTestBridge.isAvailable,
    );
  });
}
