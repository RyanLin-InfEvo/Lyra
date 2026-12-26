// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ui/core/ffi/ffi.dart';

void main() {
  group('LyraFfiBindings', () {
    test('getLibraryFileNames returns correct platform library names', () {
      final names = LyraFfiBindings.getLibraryFileNames();
      expect(names, isNotEmpty);
      if (Platform.isLinux) {
        expect(names, contains('liblyra_core.so'));
      } else if (Platform.isMacOS) {
        expect(names, contains('liblyra_core.dylib'));
      } else if (Platform.isWindows) {
        expect(names, contains('lyra_core.dll'));
      }
    });

    test('getSearchPaths includes custom path, dev dirs, and lib names', () {
      final paths = LyraFfiBindings.getSearchPaths();
      expect(paths.length, greaterThan(1));
      final customPaths = LyraFfiBindings.getSearchPaths(
        customPath: '/custom/path/liblyra.so',
      );
      expect(customPaths, equals(['/custom/path/liblyra.so']));
    });

    test('tryLoadDynamicLibrary returns null on non-existent path', () {
      final dylib = LyraFfiBindings.tryLoadDynamicLibrary(
        customPath: '/invalid/path/that/does/not/exist.so',
      );
      expect(dylib, isNull);
    });

    test('loadDynamicLibrary throws LyraFfiException on non-existent path', () {
      expect(
        () => LyraFfiBindings.loadDynamicLibrary(
          customPath: '/invalid/path/that/does/not/exist.so',
        ),
        throwsA(isA<LyraFfiException>()),
      );
    });

    // Detect if compiled dynamic library is available in workspace
    final detectedDylib = LyraFfiBindings.tryLoadDynamicLibrary();
    if (detectedDylib != null) {
      group('Native C API Integration (Live liblyra_core)', () {
        late LyraFfiBindings bindings;
        late Directory tempDbDir;

        setUpAll(() {
          bindings = LyraFfiBindings(detectedDylib);
          tempDbDir = Directory.systemTemp.createTempSync('lyra_ffi_test_');
          final initRes = bindings.init(tempDbDir.path);
          expect(initRes, equals(0));
        });

        tearDownAll(() {
          bindings.unregisterEventCallback();
          bindings.unregisterOwnedEventCallback();
          bindings.deinit();
          if (tempDbDir.existsSync()) {
            tempDbDir.deleteSync(recursive: true);
          }
        });

        test('bindings.deinit and re-init lifecycle works cleanly', () {
          expect(bindings.deinit(), equals(0));
          // Dispatching after deinit returns typed 400 error JSON
          final postDeinitRes =
              jsonDecode(
                    bindings.dispatch(
                      jsonEncode({'command': 'ListArtists', 'params': {}}),
                    ),
                  )
                  as Map<String, dynamic>;
          expect(postDeinitRes['code'], equals(400));
          final errorObj = postDeinitRes['error'] as Map<String, dynamic>;
          expect(errorObj['type'], equals('InvalidCommandFormat'));
          expect(
            errorObj['message'].toString(),
            contains('Lyra not initialized'),
          );

          // Re-initializing restores normal dispatch
          expect(bindings.init(tempDbDir.path), equals(0));
          final reinitRes =
              jsonDecode(
                    bindings.dispatch(
                      jsonEncode({
                        'command': 'ListArtists',
                        'params': {'offset': 0, 'limit': 10},
                      }),
                    ),
                  )
                  as Map<String, dynamic>;
          expect(reinitRes['code'], equals(200));
        });

        test('bindings.dispatch successfully routes valid command', () {
          final request = jsonEncode({
            'command': 'ListArtists',
            'params': {'offset': 0, 'limit': 10},
          });

          final responseStr = bindings.dispatch(request);
          final response = jsonDecode(responseStr) as Map<String, dynamic>;

          expect(response['code'], equals(200));
          final data = response['data'];
          final items = data is Map ? data['items'] : data;
          expect(items, isA<List>());
        });

        test('bindings.executeCommand handles creation and querying', () {
          final createReq = jsonEncode({
            'command': 'CreateArtist',
            'params': {'name': 'FFI Test Artist'},
          });

          final createResStr = bindings.executeCommand(createReq);
          final createRes = jsonDecode(createResStr) as Map<String, dynamic>;

          expect(createRes['code'], equals(201));
          expect(createRes['data']['name'], equals('FFI Test Artist'));
        });

        test('bindings.dispatch returns error code for unknown command', () {
          final badReq = jsonEncode({
            'command': 'NonExistentCommand',
            'params': {},
          });

          final resStr = bindings.dispatch(badReq);
          final res = jsonDecode(resStr) as Map<String, dynamic>;

          expect(res['code'], greaterThanOrEqualTo(400));
          expect(res['error'], isNotNull);
        });
      });
    }
  });

  group('LyraNativeBridge Event JSON Parsing', () {
    test('parseEventJson decodes valid JSON object payloads', () {
      final parsed = LyraNativeBridge.parseEventJson(
        '{"event":"audio_volume_changed","data":{"volume":0.5}}',
      );
      expect(parsed, isNotNull);
      expect(parsed!['event'], equals('audio_volume_changed'));
      expect((parsed['data'] as Map)['volume'], equals(0.5));
    });

    test('parseEventJson ignores empty, malformed, or non-object JSON', () {
      expect(LyraNativeBridge.parseEventJson(''), isNull);
      expect(LyraNativeBridge.parseEventJson('{invalid json'), isNull);
      expect(LyraNativeBridge.parseEventJson('[1, 2, 3]'), isNull);
      expect(LyraNativeBridge.parseEventJson('"plain string"'), isNull);
      expect(LyraNativeBridge.parseEventJson('42'), isNull);
    });
  });

  group('LyraNativeBridge (Fail-Fast & Lifecycle)', () {
    test('isMockMode is always false and rawDispatch fails before initialize', () async {
      final bridge = LyraNativeBridge();
      expect(bridge.isMockMode, isFalse);
      expect(bridge.isInitialized, isFalse);

      await expectLater(
        bridge.rawDispatch({'command': 'ListTracks', 'params': {}}),
        throwsA(
          isA<LyraBridgeException>().having(
            (e) => e.message,
            'message',
            contains('not initialized'),
          ),
        ),
      );
      await bridge.dispose();
    });

    test('missing storageRoot throws LyraBridgeException', () async {
      final strictBridge = LyraNativeBridge();
      await expectLater(
        strictBridge.initialize(),
        throwsA(
          isA<LyraBridgeException>().having(
            (e) => e.message,
            'message',
            contains('storageRoot is required'),
          ),
        ),
      );
      expect(strictBridge.isInitialized, isFalse);
      expect(strictBridge.isMockMode, isFalse);
      await strictBridge.dispose();
    });

    test('initialization with invalid library path throws LyraBridgeException', () async {
      final tempDir = Directory.systemTemp.createTempSync(
        'lyra_invalid_lib_strict_',
      );
      final bridge = LyraNativeBridge();
      try {
        await expectLater(
          bridge.initialize(
            storageRoot: tempDir.path,
            dynamicLibraryPath: '/non/existent/path/liblyra.so',
          ),
          throwsA(
            isA<LyraBridgeException>().having(
              (e) => e.message,
              'message',
              contains('dynamic library not found'),
            ),
          ),
        );
        expect(bridge.isInitialized, isFalse);
        expect(bridge.isMockMode, isFalse);
      } finally {
        await bridge.dispose();
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      }
    });

    test('disposing uninitialized bridge prevents init/dispatch and closes events', () async {
      final bridge = LyraNativeBridge();
      final doneFuture = expectLater(bridge.events, emitsDone);
      await Future.wait([bridge.dispose(), bridge.dispose()]);
      await bridge.dispose();
      await doneFuture;
      expect(bridge.isDisposed, isTrue);
      expect(bridge.isInitialized, isFalse);

      await expectLater(
        bridge.initialize(storageRoot: '/tmp/ignored'),
        throwsA(isA<LyraBridgeException>()),
      );
      await expectLater(
        bridge.executeCommand('ListTracks'),
        throwsA(isA<LyraBridgeException>()),
      );
    });

    test(
      'singleton instance management and async reset work correctly',
      () async {
        final instance1 = LyraNativeBridge.instance;
        final instance2 = LyraNativeBridge.instance;
        expect(identical(instance1, instance2), isTrue);

        final customInstance = LyraNativeBridge();
        LyraNativeBridge.setInstance(customInstance);
        expect(identical(LyraNativeBridge.instance, customInstance), isTrue);

        await LyraNativeBridge.resetInstanceAsync();
        expect(customInstance.isDisposed, isTrue);
        expect(customInstance.isInitialized, isFalse);
        final newInstance = LyraNativeBridge.instance;
        expect(identical(newInstance, customInstance), isFalse);
        await LyraNativeBridge.resetInstanceAsync();
      },
    );
  });

  final detectedDylib = LyraFfiBindings.tryLoadDynamicLibrary();
  if (detectedDylib != null) {
    group('LyraNativeBridge (Background Isolate Execution)', () {
      late LyraNativeBridge bridge;
      late Directory tempDbDir;

      setUp(() async {
        bridge = LyraNativeBridge();
        tempDbDir = Directory.systemTemp.createTempSync('lyra_isolate_test_');
        await bridge.initialize(storageRoot: tempDbDir.path);
      });

      tearDown(() async {
        await bridge.dispose();
        if (tempDbDir.existsSync()) {
          tempDbDir.deleteSync(recursive: true);
        }
      });

      test('initializes in native mode with live isolate', () {
        expect(bridge.isInitialized, isTrue);
        expect(bridge.isMockMode, isFalse);
      });

      test('executes ListArtists across isolate boundary', () async {
        final res = await bridge.executeCommand('ListArtists', {
          'offset': 0,
          'limit': 10,
        });
        expect(res['code'], equals(200));
        final data = res['data'];
        final items = data is Map ? data['items'] : data;
        expect(items, isA<List>());
      });

      test(
        'executes CreateArtist and queries it via ListArtists in native backend',
        () async {
          final createRes = await bridge.executeCommand('CreateArtist', {
            'name': 'Isolate Test Artist',
          });
          expect(createRes['code'], equals(201));
          expect(createRes['data']['name'], equals('Isolate Test Artist'));

          final listRes = await bridge.executeCommand('ListArtists', {
            'search': 'Isolate Test Artist',
          });
          expect(listRes['code'], equals(200));
          final listData = listRes['data'];
          final list = (listData is Map ? listData['items'] : listData) as List;
          expect(list.any((a) => a['name'] == 'Isolate Test Artist'), isTrue);
        },
      );

      test(
        'handles unknown command rejection from native core gracefully',
        () async {
          expect(
            bridge.executeCommand('UnknownCommandThatDoesNotExist'),
            throwsA(isA<LyraBridgeException>()),
          );
        },
      );

      test(
        'streams native C++ events across NativeCallable.listener and Isolate boundary',
        () async {
          final volumeEventFutureA = bridge.events.firstWhere(
            (e) => e['event'] == 'audio_volume_changed',
          );
          final volumeEventFutureB = bridge.events.firstWhere(
            (e) => e['event'] == 'audio_volume_changed',
          );

          final res = await bridge.executeCommand('audio.set_volume', {
            'volume': 0.5,
          });
          expect(res['code'], equals(200));

          final eventA = await volumeEventFutureA.timeout(
            const Duration(seconds: 5),
          );
          final eventB = await volumeEventFutureB.timeout(
            const Duration(seconds: 5),
          );

          expect(eventA['event'], equals('audio_volume_changed'));
          expect(eventB['event'], equals('audio_volume_changed'));
          final data = eventA['data'] as Map<String, dynamic>;
          expect((data['volume'] as num).toDouble(), closeTo(0.5, 0.01));
        },
      );

      test(
        'repeated initialize and dispose in native mode cleans up and allows fresh re-init',
        () async {
          // Repeated initialize on already-initialized bridge is a no-op
          await bridge.initialize(storageRoot: tempDbDir.path);
          expect(bridge.isInitialized, isTrue);
          expect(bridge.isMockMode, isFalse);

          final doneFuture = expectLater(bridge.events, emitsDone);
          await Future.wait([bridge.dispose(), bridge.dispose()]);
          await doneFuture;
          expect(bridge.isInitialized, isFalse);

          // A fresh bridge instance can initialize cleanly after prior deinit
          final freshBridge = LyraNativeBridge();
          try {
            await Future.wait([
              freshBridge.initialize(storageRoot: tempDbDir.path),
              freshBridge.initialize(storageRoot: tempDbDir.path),
            ]);
            expect(freshBridge.isInitialized, isTrue);
            expect(freshBridge.isMockMode, isFalse);

            final res = await freshBridge.executeCommand('ListArtists', {
              'offset': 0,
              'limit': 5,
            });
            expect(res['code'], equals(200));
          } finally {
            await freshBridge.dispose();
          }
        },
      );

      test(
        'racing native initialize, rawDispatch, and dispose throws LyraBridgeException (no null TypeError)',
        () async {
          await bridge.dispose();

          final racedBridge = LyraNativeBridge();
          final initFuture = racedBridge.initialize(storageRoot: tempDbDir.path);
          final dispatchFuture = racedBridge.executeCommand('ListArtists');
          final dispatchExpectation = expectLater(
            dispatchFuture,
            throwsA(
              isA<LyraBridgeException>().having(
                (e) => e.message,
                'message',
                contains('not initialized'),
              ),
            ),
          );
          await initFuture;
          final disposeFuture = racedBridge.dispose();

          await dispatchExpectation;
          await disposeFuture;
        },
      );

      test(
        'burst event emissions followed immediately by dispose drain cleanly without error',
        () async {
          for (var i = 0; i < 8; i++) {
            final res = await bridge.executeCommand('audio.set_volume', {
              'volume': 0.1 * (i + 1),
            });
            expect(res['code'], equals(200));
          }
          await bridge.dispose();
          expect(bridge.isInitialized, isFalse);
        },
      );
    });
  }
}
