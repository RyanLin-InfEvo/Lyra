// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';
import 'package:ui/features/settings/services/preferences_service.dart';
import 'package:ui/main.dart';
import 'package:ui/platform/linux_storage_io.dart';

void main() {
  group('[C8] Atomic Linux Preferences Store & Corrupt JSON Recovery', () {
    late Directory tempDir;
    late SharedPreferencesStorePlatform originalStore;
    late SharedPreferencesAsyncPlatform? originalAsyncStore;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('lyra_atomic_prefs_test_');
      originalStore = SharedPreferencesStorePlatform.instance;
      originalAsyncStore = SharedPreferencesAsyncPlatform.instance;
      SharedPreferences.resetStatic();
    });

    tearDown(() {
      SharedPreferencesStorePlatform.instance = originalStore;
      SharedPreferencesAsyncPlatform.instance = originalAsyncStore;
      SharedPreferences.resetStatic();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test(
      'writeFileAtomicallySync writes content via temp+fsync+rename and leaves no .tmp artifacts',
      () {
        final target = File(p.join(tempDir.path, 'nested', 'prefs.json'));
        writeFileAtomicallySync(target, '{"flutter.volume":0.8}');

        expect(target.existsSync(), isTrue);
        expect(
          jsonDecode(target.readAsStringSync()),
          equals({'flutter.volume': 0.8}),
        );

        // Overwrite atomically
        writeFileAtomicallySync(target, '{"flutter.volume":0.5}');
        expect(
          jsonDecode(target.readAsStringSync()),
          equals({'flutter.volume': 0.5}),
        );

        // No stray .tmp files left behind
        final entries = target.parent.listSync();
        expect(entries.where((e) => e.path.endsWith('.tmp')), isEmpty);
      },
    );

    test(
      'AtomicLinuxSharedPreferencesStore persists values atomically and serializes concurrent writes',
      () async {
        final store = AtomicLinuxSharedPreferencesStore(
          directoryOverride: tempDir,
        );

        // Fire concurrent mutations without awaiting each sequentially
        final results = await Future.wait([
          store.setValue('String', 'flutter.lyra_theme_mode', 'dark'),
          store.setValue('Double', 'flutter.lyra_volume', 0.72),
          store.setValue('Bool', 'flutter.lyra_sidebar_collapsed', true),
          store.setValue('Int', 'flutter.lyra_audio_buffer_size', 2048),
          store.setValue('StringList', 'flutter.lyra_cols', [
            'title',
            'artist',
          ]),
        ]);
        expect(results.every((ok) => ok), isTrue);

        // Reload from a brand-new store instance to verify on-disk persistence
        final reloadedStore = AtomicLinuxSharedPreferencesStore(
          directoryOverride: tempDir,
        );
        final all = await reloadedStore.getAll();
        expect(all['flutter.lyra_theme_mode'], equals('dark'));
        expect(all['flutter.lyra_volume'], equals(0.72));
        expect(all['flutter.lyra_sidebar_collapsed'], isTrue);
        expect(all['flutter.lyra_audio_buffer_size'], equals(2048));
        expect(all['flutter.lyra_cols'], equals(['title', 'artist']));

        // Verify no leftover .tmp files
        final tmpFiles = tempDir.listSync().where(
          (e) => e.path.endsWith('.tmp'),
        );
        expect(tmpFiles, isEmpty);

        // Remove and clear work cleanly
        expect(await reloadedStore.remove('flutter.lyra_volume'), isTrue);
        reloadedStore.resetCache();
        final afterRemove = await reloadedStore.getAll();
        expect(afterRemove.containsKey('flutter.lyra_volume'), isFalse);
        expect(afterRemove['flutter.lyra_theme_mode'], equals('dark'));
      },
    );

    test(
      'AtomicLinuxSharedPreferencesStore backs up corrupt JSON to .corrupt.<timestamp> and remains persistent',
      () async {
        final prefsFile = File(p.join(tempDir.path, 'shared_preferences.json'));
        const corruptContent = '{"flutter.lyra_theme_mode": "dark", "broken": ';
        prefsFile.writeAsStringSync(corruptContent);

        final fixedTime = DateTime.utc(2026, 12, 13, 14, 30, 5);
        final store = AtomicLinuxSharedPreferencesStore(
          directoryOverride: tempDir,
          now: () => fixedTime,
        );

        SharedPreferencesStorePlatform.instance = store;
        final prefs = await SharedPreferences.getInstance();
        final service = SharedPreferencesService(prefs);

        // Backup file exists with exact original corrupt bytes
        final expectedBackup = File(
          p.join(
            tempDir.path,
            'shared_preferences.json.corrupt.20261213T143005Z',
          ),
        );
        expect(expectedBackup.existsSync(), isTrue);
        expect(expectedBackup.readAsStringSync(), equals(corruptContent));
        expect(store.lastCorruptBackupPath, equals(expectedBackup.path));

        // Active preferences file was reset to valid JSON and persists new settings
        expect(
          jsonDecode(prefsFile.readAsStringSync()),
          equals(<String, Object>{}),
        );
        await service.setAccentColor('emerald');

        // Confirm persistence across a fresh store read
        final verifyStore = AtomicLinuxSharedPreferencesStore(
          directoryOverride: tempDir,
        );
        final persisted = await verifyStore.getAll();
        expect(persisted['flutter.lyra_accent_color'], equals('emerald'));
      },
    );

    test(
      'backs up non-object JSON root and invalid UTF-8 bytes without clobbering prior backups',
      () async {
        final prefsFile = File(p.join(tempDir.path, 'shared_preferences.json'));
        final fixedTime = DateTime.utc(2026, 12, 13, 15, 0, 0);

        // Case 1: Valid JSON array (not an object)
        prefsFile.writeAsStringSync('[1, 2, 3]');
        final store1 = AtomicLinuxSharedPreferencesStore(
          directoryOverride: tempDir,
          now: () => fixedTime,
        );
        expect(await store1.getAll(), isEmpty);
        final backup1 = File(
          p.join(
            tempDir.path,
            'shared_preferences.json.corrupt.20261213T150000Z',
          ),
        );
        expect(backup1.existsSync(), isTrue);
        expect(backup1.readAsStringSync(), equals('[1, 2, 3]'));

        // Case 2: Invalid UTF-8 bytes at same timestamp -> disambiguated backup (.1)
        prefsFile.writeAsBytesSync([0xFF, 0xFE, 0x00, 0x80]);
        final store2 = AtomicLinuxSharedPreferencesStore(
          directoryOverride: tempDir,
          now: () => fixedTime,
        );
        expect(await store2.getAll(), isEmpty);
        final backup2 = File(
          p.join(
            tempDir.path,
            'shared_preferences.json.corrupt.20261213T150000Z.1',
          ),
        );
        expect(backup2.existsSync(), isTrue);
        expect(backup2.readAsBytesSync(), equals([0xFF, 0xFE, 0x00, 0x80]));
        // First backup remains untouched
        expect(backup1.readAsStringSync(), equals('[1, 2, 3]'));
      },
    );

    test(
      'AtomicLinuxSharedPreferencesAsyncStore writes atomically and recovers from corrupt JSON',
      () async {
        final prefsFile = File(p.join(tempDir.path, 'shared_preferences.json'));
        prefsFile.writeAsStringSync('{corrupt');

        final fixedTime = DateTime.utc(2026, 12, 13, 16, 1, 2);
        final asyncStore = AtomicLinuxSharedPreferencesAsyncStore(
          directoryOverride: tempDir,
          now: () => fixedTime,
        );
        const options = SharedPreferencesOptions();

        await asyncStore.setString('theme', 'light', options);
        expect(await asyncStore.getString('theme', options), equals('light'));
        expect(
          asyncStore.lastCorruptBackupPath,
          equals(
            p.join(
              tempDir.path,
              'shared_preferences.json.corrupt.20261213T160102Z',
            ),
          ),
        );

        final keys = await asyncStore.getKeys(
          const GetPreferencesParameters(filter: PreferencesFilters()),
          options,
        );
        expect(keys, contains('theme'));
      },
    );

    test(
      'configureLinuxSharedPreferences installs AtomicLinuxSharedPreferencesStore instances',
      () {
        final provider = PathProviderLinux.private(applicationId: 'lyra');
        configureLinuxSharedPreferences(provider);

        expect(
          SharedPreferencesStorePlatform.instance,
          isA<AtomicLinuxSharedPreferencesStore>(),
        );
        expect(
          SharedPreferencesAsyncPlatform.instance,
          isA<AtomicLinuxSharedPreferencesAsyncStore>(),
        );
      },
    );

    test(
      'initializePreferencesService in main.dart backs up corrupt store and retries persistent SharedPreferencesService',
      () async {
        final prefsFile = File(p.join(tempDir.path, 'shared_preferences.json'));
        prefsFile.writeAsStringSync('{"flutter.broken":');

        final fixedTime = DateTime.utc(2026, 12, 13, 17, 45, 0);
        // Disable auto-recovery on store to exercise main.dart's catch -> recover -> retry path
        final store = AtomicLinuxSharedPreferencesStore(
          directoryOverride: tempDir,
          autoRecoverCorruptJson: false,
          now: () => fixedTime,
        );
        SharedPreferencesStorePlatform.instance = store;

        final result = await initializePreferencesService(
          recoverCorruptPreferences: store.recoverCorruptFile,
        );

        expect(result.service, isA<SharedPreferencesService>());
        expect(result.isInMemoryFallback, isFalse);
        expect(result.recoveredFromCorruption, isTrue);
        expect(
          result.recoveryBackupPath,
          equals(
            p.join(
              tempDir.path,
              'shared_preferences.json.corrupt.20261213T174500Z',
            ),
          ),
        );
        expect(File(result.recoveryBackupPath!).existsSync(), isTrue);

        // Verify future settings persist to disk rather than being lost in memory
        await result.service.setAccentColor('blue');
        final reloaded = AtomicLinuxSharedPreferencesStore(
          directoryOverride: tempDir,
        );
        expect(
          (await reloaded.getAll())['flutter.lyra_accent_color'],
          equals('blue'),
        );
      },
    );

    test(
      'initializePreferencesService falls back to InMemoryPreferencesService only when unrecoverable',
      () async {
        final result = await initializePreferencesService(
          getSharedPreferences: () => Future<SharedPreferences>.error(
            const FileSystemException('EACCES'),
          ),
        );

        expect(result.service, isA<InMemoryPreferencesService>());
        expect(result.isInMemoryFallback, isTrue);
        expect(result.recoveredFromCorruption, isFalse);
        expect(result.error, isA<FileSystemException>());
      },
    );
  });
}
