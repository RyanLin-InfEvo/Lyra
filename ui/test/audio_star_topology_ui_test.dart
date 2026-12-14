// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:ui/core/bridge/mock_lyra_bridge.dart';
import 'package:ui/core/models/audio_version_comparison.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/widgets/lyra_button.dart';
import 'package:ui/features/common/entity_context_menu.dart';
import 'package:ui/features/inspector/audio_family_link_dialog.dart';
import 'package:ui/features/inspector/audio_inspector_drawer.dart';
import 'package:ui/features/models/asset.dart';
import 'package:ui/features/models/audio.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/services/core_music_service.dart';

Widget _wrap(Widget child) {
  final notifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
  return ShadApp(
    home: LyraDesignSystemScope(
      factory: ShadcnFactory(),
      tokens: LyraThemeTokens.dark(),
      themeModeNotifier: notifier,
      child: Material(child: child),
    ),
  );
}


class _RecordingAudioLinkService extends CoreMusicService {
  final IngestAssetResult ingestResult;
  final Audio? candidateAudio;
  final bool throwOnCandidateLookup;
  final List<Audio> candidateVersions;
  final List<String> deletedAssetHashes = [];
  final List<String> deletedAudioHashes = [];

  _RecordingAudioLinkService({
    required super.bridge,
    required this.ingestResult,
    this.candidateAudio,
    this.throwOnCandidateLookup = false,
    this.candidateVersions = const [],
  });

  @override
  Future<IngestAssetResult> ingestAsset(
    String sourcePath, {
    String? sourceType,
    String? note,
  }) async => ingestResult;

  @override
  Future<Audio?> getAudioDetails(String pcmHash) async {
    if (pcmHash == ingestResult.pcmHash) {
      if (throwOnCandidateLookup) {
        throw Exception('Preview lookup failed');
      }
      return candidateAudio;
    }
    return null;
  }

  @override
  Future<List<Track>> getTracksByPcmHash(String pcmHash) async => const [];

  @override
  Future<List<Audio>> getAudioVersions(String pcmHash) async =>
      candidateVersions;

  @override
  Future<void> deleteAsset(String fileHash) async {
    deletedAssetHashes.add(fileHash);
  }

  @override
  Future<void> deleteAudio(String pcmHash) async {
    deletedAudioHashes.add(pcmHash);
  }
}

void main() {
  test('MockLyraBridge enforces star topology (409/404) and setFamilyRoot', () async {
    final bridge = MockLyraBridge();
    await bridge.initialize();

    final r1 = await bridge.executeCommand('CreateAudio', {
      'pcm_hash': 'mock-star-root',
      'sample_rate': 44100,
      'bit_depth': 16,
      'quality_score': 70,
    });
    expect(r1['code'], 201);

    final dup = await bridge.executeCommand('CreateAudio', {
      'pcm_hash': 'mock-star-root',
    });
    expect(dup['code'], 409);

    final missingParent = await bridge.executeCommand('CreateAudio', {
      'pcm_hash': 'mock-star-orphan',
      'parent_hash': 'nonexistent-root',
    });
    expect(missingParent['code'], 404);

    final c1 = await bridge.executeCommand('CreateAudio', {
      'pcm_hash': 'mock-star-child-a',
      'parent_hash': 'mock-star-root',
      'sample_rate': 96000,
      'bit_depth': 24,
      'quality_score': 97,
    });
    expect(c1['code'], 201);

    final c2 = await bridge.executeCommand('CreateAudio', {
      'pcm_hash': 'mock-star-child-b',
      'parent_hash': 'mock-star-root',
      'sample_rate': 48000,
      'bit_depth': 16,
      'quality_score': 82,
    });
    expect(c2['code'], 201);

    final gc = await bridge.executeCommand('CreateAudio', {
      'pcm_hash': 'mock-star-gc',
      'parent_hash': 'mock-star-child-a',
    });
    expect(gc['code'], 409);

    final promoted = await bridge.executeCommand('audio.set_family_root', {
      'pcm_hash': 'mock-star-child-a',
    });
    expect(promoted['code'], 200);
    final data = promoted['data'] as Map<String, dynamic>;
    expect(data['root_pcm_hash'], 'mock-star-child-a');
    expect(data['previous_root_pcm_hash'], 'mock-star-root');
    final versions = (data['versions'] as List).cast<Map<String, dynamic>>();
    expect(versions.first['pcm_hash'], 'mock-star-child-a');
    final parentByHash = {
      for (final v in versions) v['pcm_hash']: v['parent_hash'],
    };
    expect(parentByHash, {
      'mock-star-child-a': '',
      'mock-star-root': 'mock-star-child-a',
      'mock-star-child-b': 'mock-star-child-a',
    });
  });

  testWidgets('Inspector compares versions and promotes child to master', (tester) async {
    final bridge = MockLyraBridge();
    await bridge.initialize();
    final service = CoreMusicService(bridge: bridge);

    await bridge.executeCommand('CreateAudio', {
      'pcm_hash': 'ui-star-root',
      'sample_rate': 44100,
      'bit_depth': 16,
      'channels': 2,
      'quality_score': 70,
    });
    await bridge.executeCommand('CreateAsset', {
      'file_hash': 'f' * 64,
      'pcm_hash': 'ui-star-root',
      'mime_type': 'audio/mpeg',
      'asset_type': 'audio',
      'file_size': 5000000,
    });
    await bridge.executeCommand('CreateAudio', {
      'pcm_hash': 'ui-star-hires',
      'parent_hash': 'ui-star-root',
      'sample_rate': 96000,
      'bit_depth': 24,
      'channels': 2,
      'quality_score': 97,
    });
    await bridge.executeCommand('CreateAsset', {
      'file_hash': 'e' * 64,
      'pcm_hash': 'ui-star-hires',
      'mime_type': 'audio/flac',
      'asset_type': 'audio',
      'file_size': 48000000,
    });

    int familyChanges = 0;
    final track = Track(
      id: 'trk-star-1',
      title: 'Star Song',
      artistName: 'Artist',
      albumTitle: 'Album',
      pcmHash: 'ui-star-root',
      sampleRate: 44100,
      bitDepth: 16,
      durationMs: 180000,
      format: 'MP3',
    );
    final initialAudio = Audio(
      pcmHash: 'ui-star-root',
      sampleRate: 44100,
      bitDepth: 16,
      channels: 2,
      qualityScore: 70,
      assets: [
        Asset(
          fileHash: 'f' * 64,
          mimeType: 'audio/mpeg',
          fileSize: 5000000,
          assetType: 'audio',
          createdAt: DateTime.utc(2026),
        ),
      ],
    );

    await tester.pumpWidget(
      _wrap(
        SizedBox(
          width: 420,
          height: 800,
          child: AudioInspectorDrawer(
            track: track,
            initialAudio: initialAudio,
            musicService: service,
            onClose: () {},
            onAudioFamilyChanged: () => familyChanges++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('audio_versions_compare_button')), findsWidgets);
    expect(find.byKey(const Key('audio_version_menu_ui-star-hires')), findsOneWidget);
    expect(find.byType(LyraPopupMenuButton), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is PopupMenuButton), findsNothing);
    expect(find.byKey(const Key('audio_version_menu_ui-star-root')), findsNothing);

    await tester.tap(find.byKey(const Key('audio_versions_compare_button')).first);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('audio_version_compare_dialog')), findsWidgets);
    expect(find.byKey(const Key('compare_recommended_badge')), findsWidgets);
    await tester.tap(find.text('Close').first);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('audio_version_menu_ui-star-hires')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Promote to Master'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('promote_master_confirm_dialog')), findsWidgets);
    expect(find.byKey(const Key('promote_master_root_diff')), findsOneWidget);
    await tester.tap(find.byKey(const Key('promote_master_confirm_button')).first);
    await tester.pumpAndSettle();

    expect(familyChanges, 1);
    final versions = await service.getAudioVersions('ui-star-hires');
    expect(versions.first.pcmHash, 'ui-star-hires');
    expect(versions.first.parentHash, isEmpty);
  });

  testWidgets('AudioInspector hides compare button for single-version audio', (tester) async {
    final bridge = MockLyraBridge();
    await bridge.initialize();
    final service = CoreMusicService(bridge: bridge);
    await bridge.executeCommand('CreateAudio', {
      'pcm_hash': 'ui-single-pcm',
      'sample_rate': 44100,
      'bit_depth': 16,
      'channels': 2,
    });
    final track = Track(
      id: 'trk-single-1',
      title: 'Solo Version',
      artistName: 'Artist',
      albumTitle: 'Album',
      pcmHash: 'ui-single-pcm',
    );
    await tester.pumpWidget(
      _wrap(
        SizedBox(
          width: 420,
          height: 800,
          child: AudioInspectorDrawer(
            track: track,
            musicService: service,
            onClose: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('audio_versions_compare_button')), findsNothing);
    expect(find.byKey(const Key('audio_versions_link_button')), findsWidgets);
  });

  testWidgets('AudioFamilyLinkDialog branches cleanly when IngestAsset yields different PCM', (tester) async {
    final bridge = MockLyraBridge();
    await bridge.initialize();
    final service = CoreMusicService(bridge: bridge);
    await bridge.executeCommand('CreateAudio', {
      'pcm_hash': 'ui-ingest-root',
      'sample_rate': 44100,
      'bit_depth': 16,
      'channels': 2,
    });

    bool changed = false;
    await tester.pumpWidget(
      _wrap(
        AudioFamilyLinkDialog(
          musicService: service,
          familyRootPcmHash: 'ui-ingest-root',
          familyPcmHashes: const {'ui-ingest-root'},
          pickFile: () async => (pickerAvailable: true, path: '/music/alt_master.flac'),
          onChanged: () => changed = true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('audio_family_browse_button')).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('audio_family_ingest_submit')).first);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('audio_family_different_pcm_prompt')), findsOneWidget);
    await tester.tap(find.byKey(const Key('audio_family_confirm_link_button')).first);
    await tester.pumpAndSettle();

    expect(changed, isTrue);
    final versions = await service.getAudioVersions('ui-ingest-root');
    expect(versions.length, 2);
  });

  test('MockLyraBridge enforces UpdateAudio hijack/track guards, track.get_by_pcm_hash, and already_existed', () async {
    final bridge = MockLyraBridge();
    await bridge.initialize();

    final rootA = 'a' * 64;
    final rootB = 'b' * 64;
    final childA = 'c' * 64;
    final owned = 'd' * 64;

    for (final h in [rootA, rootB, owned]) {
      expect((await bridge.executeCommand('CreateAudio', {'pcm_hash': h}))['code'], 201);
    }
    expect(
      (await bridge.executeCommand('CreateAudio', {
        'pcm_hash': childA,
        'parent_hash': rootA,
      }))['code'],
      201,
    );

    final hijack = await bridge.executeCommand('UpdateAudio', {
      'pcm_hash': ' $childA ',
      'parent_hash': ' $rootB ',
    });
    expect(hijack['code'], 409);

    final createTrack = await bridge.executeCommand('CreateTrack', {
      'title': 'Bound Song',
      'pcm_hash': owned,
    });
    expect(createTrack['code'], 201);

    final trackBlocked = await bridge.executeCommand('UpdateAudio', {
      'pcm_hash': owned,
      'parent_hash': rootA,
    });
    expect(trackBlocked['code'], 409);

    final byPcm = await bridge.executeCommand('track.get_by_pcm_hash', {
      'pcm_hash': ' $owned ',
    });
    expect(byPcm['code'], 200);
    final tracks = ((byPcm['data'] as Map<String, dynamic>)['tracks'] as List)
        .cast<Map<String, dynamic>>();
    expect(tracks.length, 1);
    expect(tracks.first['title'], 'Bound Song');

    final firstIngest = await bridge.executeCommand('IngestAsset', {
      'source_path': '/music/dedup_check.flac',
    });
    expect(firstIngest['code'], 200);
    expect((firstIngest['data'] as Map<String, dynamic>)['already_existed'], isFalse);

    final secondIngest = await bridge.executeCommand('IngestAsset', {
      'source_path': '/music/dedup_check.flac',
    });
    expect(secondIngest['code'], 200);
    expect((secondIngest['data'] as Map<String, dynamic>)['already_existed'], isTrue);
  });

  testWidgets('AudioFamilyLinkDialog Link Existing PCM requires lookup preview and blocks track-bound stream', (tester) async {
    final bridge = MockLyraBridge();
    await bridge.initialize();
    final service = CoreMusicService(bridge: bridge);

    final rootHash = '1' * 64;
    final ownedHash = '2' * 64;
    final standaloneHash = '3' * 64;

    await bridge.executeCommand('CreateAudio', {
      'pcm_hash': rootHash,
      'sample_rate': 44100,
      'bit_depth': 16,
      'channels': 2,
      'duration': 180.0,
    });
    await bridge.executeCommand('CreateAudio', {
      'pcm_hash': ownedHash,
      'sample_rate': 96000,
      'bit_depth': 24,
      'channels': 2,
      'duration': 195.0,
    });
    await bridge.executeCommand('CreateAsset', {
      'file_hash': '4' * 64,
      'pcm_hash': ownedHash,
      'mime_type': 'audio/flac',
      'asset_type': 'audio',
      'file_size': 42000000,
    });
    await bridge.executeCommand('CreateTrack', {
      'title': 'Existing Track',
      'pcm_hash': ownedHash,
    });

    await bridge.executeCommand('CreateAudio', {
      'pcm_hash': standaloneHash,
      'sample_rate': 96000,
      'bit_depth': 24,
      'channels': 2,
      'duration': 180.5,
    });
    await bridge.executeCommand('CreateAsset', {
      'file_hash': '5' * 64,
      'pcm_hash': standaloneHash,
      'mime_type': 'audio/flac',
      'asset_type': 'audio',
      'file_size': 44000000,
    });

    bool changed = false;
    await tester.pumpWidget(
      _wrap(
        AudioFamilyLinkDialog(
          musicService: service,
          familyRootPcmHash: rootHash,
          familyPcmHashes: {rootHash},
          onChanged: () => changed = true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('audio_family_mode_link')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('audio_family_lookup_button')), findsWidgets);
    expect(find.byKey(const Key('audio_family_link_submit')), findsNothing);

    final hashField = find.descendant(
      of: find.byKey(const Key('audio_family_pcm_hash_input')).first,
      matching: find.byType(EditableText),
    );
    await tester.enterText(hashField, ownedHash);
    await tester.tap(find.byKey(const Key('audio_family_lookup_button')).first);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('audio_family_lookup_preview')), findsOneWidget);
    expect(find.byKey(const Key('audio_family_duration_delta_warning')), findsOneWidget);
    expect(find.byKey(const Key('audio_family_lookup_blocked_reason')), findsOneWidget);
    final linkSubmitFinder = find.byWidgetPredicate(
      (w) => w is LyraButton && w.key == const Key('audio_family_link_submit'),
    );
    final blockedBtn = tester.widget<LyraButton>(linkSubmitFinder);
    expect(blockedBtn.onPressed, isNull);

    // Editing input clears stale preview and returns to Look Up step
    await tester.enterText(hashField, standaloneHash);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('audio_family_lookup_preview')), findsNothing);
    expect(find.byKey(const Key('audio_family_lookup_button')), findsWidgets);

    await tester.tap(find.byKey(const Key('audio_family_lookup_button')).first);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('audio_family_link_diff_summary')), findsOneWidget);
    final confirmBtn = tester.widget<LyraButton>(linkSubmitFinder);
    expect(confirmBtn.onPressed, isNotNull);

    await tester.tap(linkSubmitFinder);
    await tester.pumpAndSettle();
    expect(changed, isTrue);
    final versions = await service.getAudioVersions(rootHash);
    expect(versions.length, 2);
  });

  testWidgets('Inspector confirms detach and warns when detaching active child version', (tester) async {
    final bridge = MockLyraBridge();
    await bridge.initialize();
    final service = CoreMusicService(bridge: bridge);

    await bridge.executeCommand('CreateAudio', {
      'pcm_hash': 'ui-detach-root',
      'sample_rate': 44100,
      'bit_depth': 16,
      'channels': 2,
    });
    await bridge.executeCommand('CreateAudio', {
      'pcm_hash': 'ui-detach-child',
      'parent_hash': 'ui-detach-root',
      'sample_rate': 96000,
      'bit_depth': 24,
      'channels': 2,
    });

    final track = Track(
      id: 'trk-detach-1',
      title: 'Detach Song',
      artistName: 'Artist',
      albumTitle: 'Album',
      pcmHash: 'ui-detach-child',
      sampleRate: 96000,
      bitDepth: 24,
      durationMs: 180000,
      format: 'FLAC',
    );
    final initialAudio = Audio(
      pcmHash: 'ui-detach-child',
      parentHash: 'ui-detach-root',
      sampleRate: 96000,
      bitDepth: 24,
      channels: 2,
    );

    await tester.pumpWidget(
      _wrap(
        SizedBox(
          width: 420,
          height: 800,
          child: AudioInspectorDrawer(
            track: track,
            initialAudio: initialAudio,
            musicService: service,
            onClose: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('audio_version_menu_ui-detach-child')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Detach from Family'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('detach_version_confirm_dialog')), findsWidgets);
    expect(find.byKey(const Key('detach_version_pcm_hash_text')), findsOneWidget);
    expect(find.byKey(const Key('detach_active_version_warning')), findsOneWidget);

    await tester.tap(find.byKey(const Key('detach_version_confirm_button')).first);
    await tester.pumpAndSettle();

    final detached = await service.getAudioDetails('ui-detach-child');
    expect(detached, isNotNull);
    expect(detached!.parentHash, isEmpty);
  });

  testWidgets(
    'AudioFamilyLinkDialog Discard deletes only new asset when target Audio has multiple assets',
    (tester) async {
      final bridge = MockLyraBridge();
      const targetPcm = 'ui-discard-multi-pcm';
      final existingFileHash = 'a1' * 32;
      final newFileHash = 'b2' * 32;
      final candidate = Audio(
        pcmHash: targetPcm,
        sampleRate: 96000,
        bitDepth: 24,
        channels: 2,
        assets: [
          Asset(
            fileHash: existingFileHash,
            mimeType: 'audio/wav',
            fileSize: 60000000,
            assetType: 'audio',
            createdAt: DateTime.utc(2026),
          ),
          Asset(
            fileHash: newFileHash,
            mimeType: 'audio/flac',
            fileSize: 32000000,
            assetType: 'audio',
            createdAt: DateTime.utc(2026),
          ),
        ],
      );
      final service = _RecordingAudioLinkService(
        bridge: bridge,
        ingestResult: IngestAssetResult(
          fileHash: newFileHash,
          assetType: 'audio',
          mimeType: 'audio/flac',
          fileSize: 32000000,
          pcmHash: targetPcm,
          raw: const {},
        ),
        candidateAudio: candidate,
        candidateVersions: [candidate],
      );

      bool changed = false;
      await tester.pumpWidget(
        _wrap(
          AudioFamilyLinkDialog(
            musicService: service,
            familyRootPcmHash: 'ui-discard-root',
            familyPcmHashes: const {'ui-discard-root'},
            pickFile: () async =>
                (pickerAvailable: true, path: '/music/reencode.flac'),
            onChanged: () => changed = true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('audio_family_browse_button')).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('audio_family_ingest_submit')).first);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('audio_family_different_pcm_prompt')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('audio_family_pending_preview')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('audio_family_discard_button')),
        findsWidgets,
      );

      await tester.tap(find.byKey(const Key('audio_family_discard_button')).first);
      await tester.pumpAndSettle();

      expect(service.deletedAssetHashes, [newFileHash]);
      expect(service.deletedAudioHashes, isEmpty);
      expect(changed, isTrue);
      expect(
        find.byKey(const Key('audio_family_different_pcm_prompt')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('audio_family_same_pcm_banner')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'AudioFamilyLinkDialog hides Discard for single-asset Audio belonging to another family',
    (tester) async {
      final bridge = MockLyraBridge();
      const targetPcm = 'ui-discard-child-pcm';
      final newFileHash = 'c3' * 32;
      final candidate = Audio(
        pcmHash: targetPcm,
        parentHash: 'other-family-root',
        sampleRate: 48000,
        bitDepth: 24,
        channels: 2,
        assets: [
          Asset(
            fileHash: newFileHash,
            mimeType: 'audio/flac',
            fileSize: 28000000,
            assetType: 'audio',
            createdAt: DateTime.utc(2026),
          ),
        ],
      );
      final service = _RecordingAudioLinkService(
        bridge: bridge,
        ingestResult: IngestAssetResult(
          fileHash: newFileHash,
          assetType: 'audio',
          mimeType: 'audio/flac',
          fileSize: 28000000,
          pcmHash: targetPcm,
          raw: const {},
        ),
        candidateAudio: candidate,
        candidateVersions: [candidate],
      );

      await tester.pumpWidget(
        _wrap(
          AudioFamilyLinkDialog(
            musicService: service,
            familyRootPcmHash: 'ui-discard-root',
            familyPcmHashes: const {'ui-discard-root'},
            pickFile: () async =>
                (pickerAvailable: true, path: '/music/other_child.flac'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('audio_family_browse_button')).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('audio_family_ingest_submit')).first);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('audio_family_different_pcm_prompt')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('audio_family_pending_preview')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('audio_family_discard_button')),
        findsNothing,
      );
      expect(service.deletedAssetHashes, isEmpty);
      expect(service.deletedAudioHashes, isEmpty);
    },
  );

  testWidgets(
    'AudioFamilyLinkDialog hides Discard when pending preview lookup fails',
    (tester) async {
      final bridge = MockLyraBridge();
      const targetPcm = 'ui-discard-err-pcm';
      final newFileHash = 'd4' * 32;
      final service = _RecordingAudioLinkService(
        bridge: bridge,
        ingestResult: IngestAssetResult(
          fileHash: newFileHash,
          assetType: 'audio',
          mimeType: 'audio/flac',
          fileSize: 24000000,
          pcmHash: targetPcm,
          raw: const {},
        ),
        throwOnCandidateLookup: true,
      );

      await tester.pumpWidget(
        _wrap(
          AudioFamilyLinkDialog(
            musicService: service,
            familyRootPcmHash: 'ui-discard-root',
            familyPcmHashes: const {'ui-discard-root'},
            pickFile: () async =>
                (pickerAvailable: true, path: '/music/lookup_fail.flac'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('audio_family_browse_button')).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('audio_family_ingest_submit')).first);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('audio_family_different_pcm_prompt')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('audio_family_pending_preview')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('audio_family_error_banner')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('audio_family_discard_button')),
        findsNothing,
      );
      expect(service.deletedAssetHashes, isEmpty);
      expect(service.deletedAudioHashes, isEmpty);
    },
  );
}
