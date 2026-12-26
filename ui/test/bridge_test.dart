// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ui/core/bridge/bridge.dart';
import 'package:ui/main.dart';

import 'helpers/stub_lyra_bridge.dart';

class _SpyBridge implements LyraBridge {
  int initCallCount = 0;
  String? lastStorageRoot;
  bool _initialized = false;
  bool _disposed = false;
  final StreamController<Map<String, dynamic>> _events =
      StreamController<Map<String, dynamic>>.broadcast();

  @override
  bool get isMockMode => true;

  @override
  bool get isInitialized => _initialized && !_disposed;

  @override
  Stream<Map<String, dynamic>> get events => _events.stream;

  @override
  Future<void> initialize({
    String? storageRoot,
    String? dynamicLibraryPath,
  }) async {
    if (_disposed) {
      throw const LyraBridgeException('Cannot initialize a disposed spy.');
    }
    initCallCount++;
    lastStorageRoot = storageRoot;
    _initialized = true;
  }

  @override
  Future<Map<String, dynamic>> executeCommand(
    String action, [
    Map<String, dynamic>? params,
  ]) async {
    throw LyraBridgeException('Unhandled spy command: $action', code: 501);
  }

  @override
  Future<Map<String, dynamic>> rawDispatch(
    Map<dynamic, dynamic> requestPayload,
  ) async {
    throw const LyraBridgeException('Unhandled spy rawDispatch', code: 501);
  }

  @override
  Future<Map<String, dynamic>> listAudioDevices() =>
      executeCommand('audio.list_devices');

  @override
  Future<Map<String, dynamic>> setAudioOutputDevice(String deviceId) =>
      executeCommand('audio.set_output_device', {'device_id': deviceId});

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _initialized = false;
    await _events.close();
  }
}

void main() {
  group('StubLyraBridge', () {
    late StubLyraBridge bridge;

    setUp(() async {
      bridge = StubLyraBridge.permissive();
      await bridge.initialize();
    });

    tearDown(() async {
      await bridge.dispose();
    });

    test('operates in mock mode and is initialized', () {
      expect(bridge.isMockMode, isTrue);
      expect(bridge.isInitialized, isTrue);
    });

    test('serves permissive read responses for works, tracks, albums', () async {
      final worksRes = await bridge.executeCommand('ListWorks');
      expect(worksRes['code'], equals(200));
      expect(worksRes['data']['items'], isA<List>());

      final tracksRes = await bridge.executeCommand('ListTracks');
      expect(tracksRes['code'], equals(200));
      expect(tracksRes['data']['items'], isA<List>());

      final albumsRes = await bridge.executeCommand('ListAlbums');
      expect(albumsRes['code'], equals(200));
      expect(albumsRes['data']['items'], isA<List>());
    });

    test('delegates audio device switcher commands', () async {
      var currentDevice = 'default';
      bridge.onCommand(
        'audio.list_devices',
        (_) => {
          'code': 200,
          'status': 'success',
          'data': {
            'devices': [
              {'id': 'default', 'name': 'Default'},
              {'id': 'usb-dac-01', 'name': 'USB DAC'},
            ],
            'current_device_id': currentDevice,
          },
        },
      );
      bridge.onCommand('audio.set_output_device', (params) {
        currentDevice = params['device_id'].toString();
        return {'code': 200, 'status': 'success', 'data': {}};
      });

      final listRes = await bridge.listAudioDevices();
      expect(listRes['code'], equals(200));
      final devices = listRes['data']['devices'] as List;
      expect(devices, hasLength(2));

      final setRes = await bridge.setAudioOutputDevice('usb-dac-01');
      expect(setRes['code'], equals(200));

      final updatedListRes = await bridge.listAudioDevices();
      expect(updatedListRes['data']['current_device_id'], equals('usb-dac-01'));
    });

    test('supports custom command handlers and clearing', () async {
      bridge.onCommand(
        'custom.ping',
        (params) async => {
          'code': 200,
          'status': 'pong',
          'echo': params['text'],
        },
      );

      final pingRes = await bridge.executeCommand('custom.ping', {
        'text': 'hello',
      });
      expect(pingRes['status'], equals('pong'));
      expect(pingRes['echo'], equals('hello'));

      bridge.removeHandler('custom.ping');
      await expectLater(
        bridge.executeCommand('custom.ping'),
        throwsA(isA<LyraBridgeException>().having((e) => e.code, 'code', 501)),
      );

      bridge.onCommand(
        'ListWorks',
        (params) async => {'code': 200, 'data': []},
      );
      final emptyRes = await bridge.executeCommand('ListWorks');
      expect(emptyRes['data'], isEmpty);

      bridge.clearHandlers();
      await expectLater(
        bridge.executeCommand('ListWorks'),
        throwsA(isA<LyraBridgeException>().having((e) => e.code, 'code', 501)),
      );
    });

    test('disposed bridge prevents execution and initialization', () async {
      await bridge.dispose();
      expect(bridge.isInitialized, isFalse);

      expect(
        bridge.executeCommand('ListTracks'),
        throwsA(isA<LyraBridgeException>()),
      );
      expect(bridge.initialize(), throwsA(isA<LyraBridgeException>()));
    });

    test('events broadcast stream delivers simulated events', () async {
      final receivedA = <Map<String, dynamic>>[];
      final receivedB = <Map<String, dynamic>>[];
      final subA = bridge.events.listen(receivedA.add);
      final subB = bridge.events.listen(receivedB.add);

      bridge.emitEvent({
        'event': 'audio_state_changed',
        'data': {'state': 'PLAYING'},
      });
      await Future<void>.delayed(Duration.zero);

      expect(receivedA, hasLength(1));
      expect(receivedB, hasLength(1));
      expect(receivedA.first['event'], equals('audio_state_changed'));
      expect(receivedB.first['data']['state'], equals('PLAYING'));

      await subA.cancel();
      await subB.cancel();
    });

    test(
      'repeated initialize and dispose are idempotent and close events',
      () async {
        await bridge.initialize();
        await bridge.initialize();
        expect(bridge.isInitialized, isTrue);

        final doneFuture = expectLater(bridge.events, emitsDone);
        await bridge.dispose();
        await bridge.dispose();
        await doneFuture;

        // Emitting after dispose must not throw
        expect(
          () => bridge.emitEvent({'event': 'ignored'}),
          returnsNormally,
        );
      },
    );
  });

  group('DemoLyraBridge', () {
    late DemoLyraBridge demo;

    setUp(() async {
      demo = DemoLyraBridge();
      await demo.initialize();
    });

    tearDown(() async {
      await demo.dispose();
    });

    test('serves curated read-only sample data and reports mock mode', () async {
      expect(demo.isMockMode, isTrue);
      expect(demo.isInitialized, isTrue);

      for (final cmd in [
        'ListWorks',
        'ListTracks',
        'ListAlbums',
        'ListArtists',
        'ListPlaylists',
        'tag.list',
      ]) {
        final res = await demo.executeCommand(cmd);
        expect(res['code'], equals(200), reason: '$cmd should succeed');
        expect((res['data'] as Map)['items'], isNotEmpty, reason: cmd);
      }

      expect((await demo.executeCommand('cas.stats'))['code'], equals(200));
      expect((await demo.executeCommand('db.stats'))['code'], equals(200));
      expect(
        (await demo.executeCommand('audio.get_state'))['data']['state'],
        equals('STOPPED'),
      );
      expect(
        (await demo.listAudioDevices())['data']['devices'],
        isNotEmpty,
      );
      expect(
        (await demo.executeCommand('system.get_config'))['code'],
        equals(200),
      );

      final byPcm = await demo.executeCommand('track.get_by_pcm_hash', {
        'pcm_hash':
            '7f83b1657ff1fc53b92dc18148a1d65dfc2d4b1fa3d677284addd200126d9069',
      });
      expect(byPcm['data'], isA<Map<String, dynamic>>());
      expect(((byPcm['data'] as Map)['tracks'] as List).single['id'], 'trk-001');

      final byArtist = await demo.executeCommand('library.query_tracks', {
        'artist_id': 'art-001',
      });
      expect(((byArtist['data'] as Map)['items'] as List).single['id'], 'trk-002');
      final byAlbum = await demo.executeCommand('library.query_tracks', {
        'album_id': 'alb-003',
      });
      expect(((byAlbum['data'] as Map)['items'] as List).single['id'], 'trk-003');
      final byWork = await demo.executeCommand('library.query_tracks', {
        'work_id': 'wrk-004',
      });
      expect(((byWork['data'] as Map)['items'] as List).single['id'], 'trk-004');
      final byPlaylist = await demo.executeCommand('library.query_tracks', {
        'playlist_id': 'pl-002',
      });
      expect(
        ((byPlaylist['data'] as Map)['items'] as List)
            .map((e) => (e as Map)['id'])
            .toList(),
        equals(['trk-002', 'trk-004']),
      );

      final versionsByTrack = await demo.executeCommand('GetAudioVersions', {
        'track_id': 'trk-001',
      });
      expect(
        (versionsByTrack['data'] as List).single['pcm_hash'],
        '7f83b1657ff1fc53b92dc18148a1d65dfc2d4b1fa3d677284addd200126d9069',
      );
    });

    test('rejects every mutating command with 403 read-only error', () async {
      final mutations = <(String, Map<String, dynamic>)>[
        ('CreateTrack', {'title': 'Nope'}),
        ('UpdateTrack', {'id': 'trk-001', 'title': 'Nope'}),
        ('DeleteArtist', {'id': 'art-001'}),
        ('ImportTrack', {'source_path': '/tmp/x.flac'}),
        ('artist.merge', {'target_artist_id': 'art-001'}),
        ('artist.preview_merge', {'target_artist_id': 'art-001'}),
        ('cas.prune_orphans', {'dry_run': true}),
        ('db.vacuum', {}),
        ('audio.play', {'track_id': 'trk-001'}),
        ('system.set_config', {'audio': {'volume': 0.5}}),
      ];
      for (final (cmd, params) in mutations) {
        await expectLater(
          demo.executeCommand(cmd, params),
          throwsA(
            isA<LyraBridgeException>()
                .having((e) => e.code, 'code', equals(403))
                .having((e) => e.message, 'message', 'Demo mode is read-only'),
          ),
          reason: '$cmd must fail fast with 403',
        );
      }

      await expectLater(
        demo.setAudioOutputDevice('demo-dac'),
        throwsA(
          isA<LyraBridgeException>()
              .having((e) => e.code, 'code', equals(403))
              .having((e) => e.message, 'message', 'Demo mode is read-only'),
        ),
      );
    });

    test('rejects unknown commands with 404 and guards dispose', () async {
      await expectLater(
        demo.executeCommand('nonexistent.command'),
        throwsA(
          isA<LyraBridgeException>().having((e) => e.code, 'code', equals(404)),
        ),
      );

      await demo.dispose();
      expect(demo.isDisposed, isTrue);
      expect(demo.isInitialized, isFalse);
      await expectLater(
        demo.executeCommand('ListTracks'),
        throwsA(isA<LyraBridgeException>()),
      );
      await expectLater(
        demo.initialize(),
        throwsA(isA<LyraBridgeException>()),
      );
    });
  });

  group('Main Bootstrap & Demo Mode Switch', () {
    tearDown(() async {
      await LyraBridge.resetInstanceAsync();
    });

    test('shouldUseMockMode evaluates kIsWeb || kForceMock correctly', () {
      expect(kForceMock, isFalse);
      expect(shouldUseMockMode(isWeb: true, forceMock: false), isTrue);
      expect(shouldUseMockMode(isWeb: false, forceMock: true), isTrue);
      expect(shouldUseMockMode(isWeb: true, forceMock: true), isTrue);
      expect(shouldUseMockMode(isWeb: false, forceMock: false), isFalse);
    });

    test(
      'initializeLyraBridge installs DemoLyraBridge when useMockMode is true and no bridge injected',
      () async {
        var resolverCalled = false;

        await initializeLyraBridge(
          useMockMode: true,
          storageRootResolver: () async {
            resolverCalled = true;
            return '/should/not/be/called';
          },
        );

        expect(resolverCalled, isFalse);
        expect(LyraBridge.instance, isA<DemoLyraBridge>());
        expect(LyraBridge.instance.isMockMode, isTrue);
        expect(LyraBridge.instance.isInitialized, isTrue);
      },
    );

    test(
      'initializeLyraBridge initializes injected bridge without resolving storageRoot in demo mode',
      () async {
        final spy = _SpyBridge();
        var resolverCalled = false;

        await initializeLyraBridge(
          bridge: spy,
          useMockMode: true,
          storageRootResolver: () async {
            resolverCalled = true;
            return '/should/not/be/called';
          },
        );

        expect(spy.initCallCount, equals(1));
        expect(spy.lastStorageRoot, isNull);
        expect(resolverCalled, isFalse);
        expect(spy.isInitialized, isTrue);

        await spy.dispose();
      },
    );

    test(
      'initializeLyraBridge resolves storageRoot and calls initialize without fallback flags in native mode',
      () async {
        final spy = _SpyBridge();

        await initializeLyraBridge(
          bridge: spy,
          useMockMode: false,
          storageRootResolver: () async => '/tmp/lyra-test-storage',
        );

        expect(spy.initCallCount, equals(1));
        expect(spy.lastStorageRoot, equals('/tmp/lyra-test-storage'));
        expect(spy.isInitialized, isTrue);

        await spy.dispose();
      },
    );
  });

  group('LyraBridge Singleton & Factory', () {
    tearDown(() {
      LyraBridge.resetInstance();
    });

    test('LyraBridge.instance returns valid bridge instance', () {
      final instance = LyraBridge.instance;
      expect(instance, isNotNull);
      expect(instance.isMockMode, isNotNull);
    });

    test('setInstance and resetInstance update singleton', () {
      final custom = StubLyraBridge();
      LyraBridge.setInstance(custom);
      expect(identical(LyraBridge.instance, custom), isTrue);

      LyraBridge.resetInstance();
      final newInstance = LyraBridge.instance;
      expect(identical(newInstance, custom), isFalse);
    });
  });
}
