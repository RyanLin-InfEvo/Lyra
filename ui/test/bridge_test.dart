// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:ui/core/bridge/lyra_bridge.dart';
import 'package:ui/core/bridge/mock_lyra_bridge.dart';
import 'package:ui/main.dart';

class _SpyBridge extends MockLyraBridge {
  int initCallCount = 0;
  String? lastStorageRoot;
  bool? lastForceMock;
  bool? lastEnableMockFallback;

  @override
  Future<void> initialize({
    String? storageRoot,
    String? dynamicLibraryPath,
    bool enableMockFallback = true,
    bool forceMock = false,
  }) async {
    initCallCount++;
    lastStorageRoot = storageRoot;
    lastForceMock = forceMock;
    lastEnableMockFallback = enableMockFallback;
    await super.initialize(
      storageRoot: storageRoot,
      dynamicLibraryPath: dynamicLibraryPath,
      enableMockFallback: enableMockFallback,
      forceMock: forceMock,
    );
  }
}

void main() {
  group('MockLyraBridge', () {
    late MockLyraBridge bridge;

    setUp(() async {
      bridge = MockLyraBridge();
      await bridge.initialize();
    });

    tearDown(() async {
      await bridge.dispose();
    });

    test('operates in mock mode and is initialized', () {
      expect(bridge.isMockMode, isTrue);
      expect(bridge.isInitialized, isTrue);
    });

    test('executes built-in mock commands for works, tracks, albums', () async {
      final worksRes = await bridge.executeCommand('ListWorks');
      expect(worksRes['code'], equals(200));
      expect(worksRes['data']['items'], isNotEmpty);

      final tracksRes = await bridge.executeCommand('ListTracks');
      expect(tracksRes['code'], equals(200));
      expect(tracksRes['data']['items'], isNotEmpty);

      final albumsRes = await bridge.executeCommand('ListAlbums');
      expect(albumsRes['code'], equals(200));
      expect(albumsRes['data']['items'], isNotEmpty);
    });

    test('executes audio device switcher commands', () async {
      final listRes = await bridge.listAudioDevices();
      expect(listRes['code'], equals(200));
      final devices = listRes['data']['devices'] as List;
      expect(devices, isNotEmpty);

      final setRes = await bridge.setAudioOutputDevice('usb-dac-01');
      expect(setRes['code'], equals(200));

      final updatedListRes = await bridge.listAudioDevices();
      expect(updatedListRes['data']['current_device_id'], equals('usb-dac-01'));
    });

    test('supports custom mock handlers and clearing', () async {
      bridge.registerMockHandler(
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

      bridge.removeMockHandler('custom.ping');
      final fallbackRes = await bridge.executeCommand('custom.ping');
      expect(fallbackRes['code'], equals(404));
      expect(fallbackRes['status'], equals('error'));
      expect((fallbackRes['error'] as Map)['type'], equals('UnknownCommand'));
      expect(fallbackRes['echo'], isNull);

      bridge.registerMockHandler(
        'ListWorks',
        (params) async => {'code': 200, 'data': []},
      );
      final emptyRes = await bridge.executeCommand('ListWorks');
      expect(emptyRes['data'], isEmpty);

      bridge.clearMockHandlers();
      final restoredRes = await bridge.executeCommand('ListWorks');
      expect(restoredRes['data']['items'], isNotEmpty);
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

    test('events broadcast stream delivers simulated mock events', () async {
      final receivedA = <Map<String, dynamic>>[];
      final receivedB = <Map<String, dynamic>>[];
      final subA = bridge.events.listen(receivedA.add);
      final subB = bridge.events.listen(receivedB.add);

      bridge.emitMockEvent({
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
        await bridge.initialize(forceMock: true);
        expect(bridge.isInitialized, isTrue);

        final doneFuture = expectLater(bridge.events, emitsDone);
        await bridge.dispose();
        await bridge.dispose();
        await doneFuture;

        // Emitting after dispose must not throw
        expect(
          () => bridge.emitMockEvent({'event': 'ignored'}),
          returnsNormally,
        );
      },
    );
  });

  group('Main Bootstrap & Mock Mode Switch', () {
    test('shouldUseMockMode evaluates kIsWeb || kForceMock correctly', () {
      expect(kForceMock, isFalse);
      expect(shouldUseMockMode(isWeb: true, forceMock: false), isTrue);
      expect(shouldUseMockMode(isWeb: false, forceMock: true), isTrue);
      expect(shouldUseMockMode(isWeb: true, forceMock: true), isTrue);
      expect(shouldUseMockMode(isWeb: false, forceMock: false), isFalse);
    });

    test(
      'initializeLyraBridge uses forceMock when useMockMode is true',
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
        expect(spy.lastForceMock, isTrue);
        expect(spy.lastStorageRoot, isNull);
        expect(resolverCalled, isFalse);
        expect(spy.isInitialized, isTrue);

        await spy.dispose();
      },
    );

    test(
      'initializeLyraBridge resolves storageRoot and preserves mock fallback when native mode',
      () async {
        final spy = _SpyBridge();

        await initializeLyraBridge(
          bridge: spy,
          useMockMode: false,
          storageRootResolver: () async => '/tmp/lyra-test-storage',
        );

        expect(spy.initCallCount, equals(1));
        expect(spy.lastForceMock, isFalse);
        expect(spy.lastStorageRoot, equals('/tmp/lyra-test-storage'));
        expect(spy.lastEnableMockFallback, isTrue);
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
      final custom = MockLyraBridge();
      LyraBridge.setInstance(custom);
      expect(identical(LyraBridge.instance, custom), isTrue);

      LyraBridge.resetInstance();
      final newInstance = LyraBridge.instance;
      expect(identical(newInstance, custom), isFalse);
    });
  });
}
