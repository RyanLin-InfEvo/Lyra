// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:ui/core/bridge/lyra_bridge.dart';

import 'native_test_bridge.dart';
import 'stub_lyra_bridge.dart';

void main() {
  group('StubLyraBridge', () {
    late StubLyraBridge bridge;

    setUp(() {
      bridge = StubLyraBridge();
    });

    tearDown(() async {
      await bridge.dispose();
    });

    test(
      'defaults to mock mode and transitions initialized on initialize',
      () async {
        expect(bridge.isMockMode, isTrue);
        expect(bridge.isInitialized, isFalse);
        expect(bridge.isDisposed, isFalse);

        await bridge.initialize(storageRoot: '/tmp/unused');
        expect(bridge.isInitialized, isTrue);

        final nonMock = StubLyraBridge(isMockMode: false);
        addTearDown(nonMock.dispose);
        expect(nonMock.isMockMode, isFalse);
      },
    );

    test(
      'dispatches registered handlers, default handler, and throws 501',
      () async {
        bridge.onCommand(
          'ping',
          (params) => {'code': 200, 'echo': params['v']},
        );
        bridge.onCommands({
          'async.op': (params) async => {'code': 200, 'ok': true},
        });

        final pingRes = await bridge.executeCommand('ping', {'v': 42});
        expect(pingRes, equals({'code': 200, 'echo': 42}));

        final asyncRes = await bridge.executeCommand('async.op');
        expect(asyncRes, equals({'code': 200, 'ok': true}));

        bridge.removeHandler('ping');
        expect(
          bridge.executeCommand('ping'),
          throwsA(
            isA<LyraBridgeException>()
                .having((e) => e.code, 'code', 501)
                .having((e) => e.message, 'message', contains('ping')),
          ),
        );

        bridge.onDefault((params) => {'code': 200, 'fallback': params['x']});
        final fallbackRes = await bridge.executeCommand('unknown.cmd', {
          'x': 7,
        });
        expect(fallbackRes, equals({'code': 200, 'fallback': 7}));

        bridge.clearHandlers();
        expect(
          bridge.executeCommand('async.op'),
          throwsA(
            isA<LyraBridgeException>().having((e) => e.code, 'code', 501),
          ),
        );
      },
    );

    test('records defensive call snapshots and filters by command', () async {
      bridge.onDefault((_) => {'code': 200, 'status': 'success'});

      final params = <String, dynamic>{'id': 'trk-1'};
      await bridge.executeCommand('GetTrack', params);
      params['id'] = 'mutated';

      await bridge.rawDispatch({
        'action': 'GetArtist',
        'params': {'id': 'art-1'},
      });
      await bridge.listAudioDevices();
      await bridge.setAudioOutputDevice('dac-01');

      expect(bridge.recordedCalls, hasLength(4));
      expect(bridge.callsFor('GetTrack').single.params['id'], equals('trk-1'));
      expect(bridge.callsFor('GetArtist').single.params['id'], equals('art-1'));
      expect(bridge.callsFor('audio.list_devices'), hasLength(1));
      expect(
        bridge.callsFor('audio.set_output_device').single.params,
        equals({'device_id': 'dac-01'}),
      );

      bridge.clearRecordedCalls();
      expect(bridge.recordedCalls, isEmpty);
    });

    test('broadcasts events and guards all operations after dispose', () async {
      final receivedA = <Map<String, dynamic>>[];
      final receivedB = <Map<String, dynamic>>[];
      final subA = bridge.events.listen(receivedA.add);
      final subB = bridge.events.listen(receivedB.add);
      addTearDown(subA.cancel);
      addTearDown(subB.cancel);

      bridge.emitEvent({'event': 'track_changed', 'id': 't1'});
      await Future<void>.delayed(Duration.zero);
      expect(
        receivedA,
        equals([
          {'event': 'track_changed', 'id': 't1'},
        ]),
      );
      expect(
        receivedB,
        equals([
          {'event': 'track_changed', 'id': 't1'},
        ]),
      );

      await bridge.dispose();
      await bridge.dispose();
      expect(bridge.isDisposed, isTrue);
      expect(bridge.isInitialized, isFalse);

      // Safe no-op after dispose.
      bridge.emitEvent({'event': 'ignored'});

      expect(bridge.initialize(), throwsA(isA<LyraBridgeException>()));
      expect(
        bridge.executeCommand('ListTracks'),
        throwsA(isA<LyraBridgeException>()),
      );
      expect(
        bridge.rawDispatch({'command': 'ListTracks'}),
        throwsA(isA<LyraBridgeException>()),
      );
    });

    test(
      'permissive mode serves empty read shapes and rejects mutations',
      () async {
        final permissive = StubLyraBridge.permissive();
        addTearDown(permissive.dispose);

        for (final readCmd in const [
          'ListArtists',
          'ListTracks',
          'library.query_tracks',
          'tag.list',
        ]) {
          final res = await permissive.executeCommand(readCmd);
          expect(res['code'], equals(200));
          expect(res['status'], equals('success'));
          expect((res['data'] as Map)['items'], isEmpty);
        }

        final trackArtists = await permissive.executeCommand(
          'track.get_artists',
        );
        expect((trackArtists['data'] as Map)['artists'], isEmpty);

        final aliases = await permissive.executeCommand('artist.list_aliases');
        expect((aliases['data'] as Map)['aliases'], isEmpty);

        final sourceData = await permissive.executeCommand(
          'source_data.get_by_asset',
        );
        expect(sourceData['data'], isEmpty);

        final state = await permissive.executeCommand('audio.get_state');
        expect((state['data'] as Map)['state'], equals('STOPPED'));

        final devices = await permissive.listAudioDevices();
        expect((devices['data'] as Map)['devices'], isEmpty);

        permissive.onCommand(
          'ListArtists',
          (_) => {
            'code': 200,
            'status': 'success',
            'data': {
              'items': [
                {'id': 'a1', 'name': 'Override'},
              ],
            },
          },
        );
        final overridden = await permissive.executeCommand('ListArtists');
        expect(((overridden['data'] as Map)['items'] as List), hasLength(1));

        expect(
          permissive.executeCommand('DeleteArtist', {'id': 'a1'}),
          throwsA(
            isA<LyraBridgeException>().having((e) => e.code, 'code', 501),
          ),
        );
      },
    );
  });

  group('NativeTestBridge', () {
    test('resolveLibraryPath returns null for missing custom path', () {
      expect(
        NativeTestBridge.resolveLibraryPath(
          customPath: '/nonexistent/path/liblyra_core.so',
        ),
        isNull,
      );
    });

    if (NativeTestBridge.isAvailable) {
      test(
        'boots real liblyra_core, executes artist CRUD, and deletes tempDir',
        () async {
          final native = await NativeTestBridge.create();
          final tempDir = native.tempDir;

          try {
            expect(tempDir.existsSync(), isTrue);
            expect(native.bridge.isInitialized, isTrue);
            expect(native.bridge.isMockMode, isFalse);

            final initialList = await native.executeCommand('ListArtists', {
              'offset': 0,
              'limit': 10,
            });
            expect(initialList['code'], equals(200));
            expect(_extractItems(initialList), isEmpty);

            final created = await native.executeCommand('CreateArtist', {
              'name': 'Native Helper Test Artist',
            });
            expect(created['code'], equals(201));
            expect(
              (created['data'] as Map)['name'],
              equals('Native Helper Test Artist'),
            );

            final afterCreate = await native.executeCommand('ListArtists', {
              'offset': 0,
              'limit': 10,
            });
            expect(afterCreate['code'], equals(200));
            final items = _extractItems(afterCreate);
            expect(items, hasLength(1));
            expect(
              (items.single as Map)['name'],
              equals('Native Helper Test Artist'),
            );
          } finally {
            await native.dispose();
          }

          // Idempotent second dispose and verified tempDir cleanup.
          await native.dispose();
          expect(tempDir.existsSync(), isFalse);
        },
      );

      test(
        'installAsSingleton wires LyraBridge.instance and cleans up',
        () async {
          final native = await NativeTestBridge.create(
            installAsSingleton: true,
          );
          final tempDir = native.tempDir;

          try {
            expect(identical(LyraBridge.instance, native.bridge), isTrue);
            final res = await LyraBridge.instance.executeCommand(
              'ListArtists',
              {'offset': 0, 'limit': 10},
            );
            expect(res['code'], equals(200));
          } finally {
            await native.dispose();
          }

          expect(tempDir.existsSync(), isFalse);
        },
      );
    }
  });
}

List<dynamic> _extractItems(Map<String, dynamic> response) {
  final data = response['data'];
  if (data is List) return data;
  if (data is Map && data['items'] is List) return data['items'] as List;
  return const [];
}
