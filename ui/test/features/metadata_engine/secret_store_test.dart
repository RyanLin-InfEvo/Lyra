// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:ui/features/metadata_engine/secret_store.dart';
import 'package:ui/features/metadata_engine/secret_store_io.dart';

class _FailingDeleteFallbackStore extends InMemorySecretStore {
  @override
  Future<void> deleteApiKey(String slot) async {
    throw const FileSystemException(
      'Fallback delete failed',
      'ai_secrets.json',
    );
  }
}

void main() {
  group('InMemorySecretStore contract & regressions', () {
    test('stores, trims, reads, and deletes keys with env fallback', () async {
      final store = InMemorySecretStore(
        environment: <String, String>{kLyraLlmApiKeyEnvVar: '  sk-env  '},
      );
      expect(await store.readApiKey(SecretStoreSlots.parserApiKey), 'sk-env');
      expect(
        await store.readApiKey(
          SecretStoreSlots.parserApiKey,
          includeEnvFallback: false,
        ),
        isNull,
      );

      await store.writeApiKey(SecretStoreSlots.parserApiKey, '  sk-stored  ');
      expect(
        await store.readApiKey(
          SecretStoreSlots.parserApiKey,
          includeEnvFallback: false,
        ),
        'sk-stored',
      );

      await store.writeApiKey(SecretStoreSlots.parserApiKey, '   ');
      expect(
        await store.readApiKey(
          SecretStoreSlots.parserApiKey,
          includeEnvFallback: false,
        ),
        isNull,
      );
      expect(await store.readApiKey(SecretStoreSlots.parserApiKey), 'sk-env');
    });

    test('snapshots caller-supplied environment map immutably', () async {
      final env = <String, String>{kLyraLlmApiKeyEnvVar: 'sk-initial'};
      final store = InMemorySecretStore(environment: env);
      env[kLyraLlmApiKeyEnvVar] = 'sk-mutated';
      expect(
        await store.readApiKey(SecretStoreSlots.parserApiKey),
        'sk-initial',
      );
    });

    test(
      'rejects invalid slot names consistently with ArgumentError',
      () async {
        final store = InMemorySecretStore();
        for (final badSlot in <String>[
          '',
          '   ',
          ' parser_api_key ',
          'bad slot!',
          'slot\nwith\nnewline',
          'a' * 65,
          '-x',
          '--help',
          '--collection=session',
          '.',
          '..',
        ]) {
          await expectLater(
            store.readApiKey(badSlot),
            throwsA(isA<ArgumentError>()),
            reason: 'readApiKey should reject "$badSlot"',
          );
          await expectLater(
            store.writeApiKey(badSlot, 'sk-1'),
            throwsA(isA<ArgumentError>()),
            reason: 'writeApiKey should reject "$badSlot"',
          );
          await expectLater(
            store.deleteApiKey(badSlot),
            throwsA(isA<ArgumentError>()),
            reason: 'deleteApiKey should reject "$badSlot"',
          );
        }
        expect(
          () => InMemorySecretStore(
            initialKeys: <String, String>{'bad slot': 'k'},
          ),
          throwsA(isA<ArgumentError>()),
        );
      },
    );
  });

  group('FileSecretStore path validation & default resolution', () {
    test(
      'rejects unsafe, relative, UNC, device, whitespace-padded, and dir paths',
      () {
        for (final badPath in <String>[
          '',
          'relative/ai_secrets.json',
          '/tmp/../etc/passwd',
          '/tmp/secret\x00.json',
          ' /tmp/ai_secrets.json',
          '/tmp/ai_secrets.json ',
          '/tmp/lyra/',
          '/tmp/lyra/.',
          r'\\server\share\ai_secrets.json',
          r'\\.\NUL',
          r'\\?\C:\Users\alice\ai_secrets.json',
          r'\Users\alice\ai_secrets.json',
        ]) {
          expect(
            () => FileSecretStore(filePath: badPath),
            throwsA(isA<ArgumentError>()),
            reason: 'Expected ArgumentError for "$badPath"',
          );
        }
      },
    );

    test(
      'ignores relative XDG_CONFIG_HOME and falls back to HOME/.config on Linux',
      () {
        if (!Platform.isLinux) return;
        final resolved = FileSecretStore.resolveDefaultSecretFilePath(
          <String, String>{
            'XDG_CONFIG_HOME': 'relative/config',
            'HOME': '/home/testuser',
          },
        );
        expect(resolved, '/home/testuser/.config/lyra/ai_secrets.json');
      },
    );

    test('resolveDefaultSecretFilePath honors isWindowsOverride', () {
      final resolved = FileSecretStore.resolveDefaultSecretFilePath(
        <String, String>{'APPDATA': r'C:\Users\Alice\AppData\Roaming'},
        isWindowsOverride: true,
      );
      expect(
        resolved.replaceAll('/', r'\'),
        r'C:\Users\Alice\AppData\Roaming\lyra\ai_secrets.json',
      );
    });
  });

  group('FileSecretStore POSIX security, corruption & concurrency', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('lyra_secret_store_test_');
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        // Restore permissions so temp directory can always be deleted cleanly.
        for (final entity in tempRoot.listSync(
          recursive: true,
          followLinks: false,
        )) {
          if (Platform.isLinux || Platform.isMacOS) {
            if (entity is Directory) {
              Process.runSync('chmod', <String>['0700', entity.path]);
            } else if (entity is File) {
              Process.runSync('chmod', <String>['0600', entity.path]);
            }
          }
        }
        tempRoot.deleteSync(recursive: true);
      }
    });

    test(
      'persists with 0700 dir and 0600 file and enforces env fallback parity',
      () async {
        if (!Platform.isLinux && !Platform.isMacOS) return;
        final secretPath = p.join(tempRoot.path, 'lyra', 'ai_secrets.json');
        final env = <String, String>{
          'lyra_llm_api_key': '   ',
          'LYRA_LLM_API_KEY': 'sk-real-env',
        };
        final store = FileSecretStore(filePath: secretPath, environment: env);
        // Mutating caller's map after construction must not affect store.
        env['LYRA_LLM_API_KEY'] = 'sk-mutated';

        expect(
          await store.readApiKey(SecretStoreSlots.parserApiKey),
          'sk-real-env',
        );
        expect(
          await store.readApiKey(
            SecretStoreSlots.parserApiKey,
            includeEnvFallback: false,
          ),
          isNull,
        );

        await store.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-file-1');
        expect(
          await store.readApiKey(
            SecretStoreSlots.parserApiKey,
            includeEnvFallback: false,
          ),
          'sk-file-1',
        );

        final dirMode = FileStat.statSync(p.dirname(secretPath)).mode & 0xFFF;
        final fileMode = FileStat.statSync(secretPath).mode & 0xFFF;
        expect(dirMode, 0x1C0); // 0700
        expect(fileMode, 0x180); // 0600

        await store.deleteApiKey(SecretStoreSlots.parserApiKey);
        expect(
          await store.readApiKey(
            SecretStoreSlots.parserApiKey,
            includeEnvFallback: false,
          ),
          isNull,
        );
      },
    );

    test(
      'case-insensitive env fallback skips blank entries identically to InMemorySecretStore',
      () async {
        final secretPath = p.join(tempRoot.path, 'win_env', 'ai_secrets.json');
        final env = <String, String>{
          'lyra_llm_api_key': '   ',
          'LYRA_LLM_API_KEY': 'sk-win-real',
        };
        final memStore = InMemorySecretStore(
          environment: env,
          caseInsensitiveEnv: true,
        );
        final fileStore = FileSecretStore(
          filePath: secretPath,
          environment: env,
          isWindowsOverride: true,
        );
        expect(
          await memStore.readApiKey(SecretStoreSlots.parserApiKey),
          'sk-win-real',
        );
        expect(
          await fileStore.readApiKey(SecretStoreSlots.parserApiKey),
          'sk-win-real',
        );
      },
    );

    test(
      'rejects symlinked ancestor directory, parent directory, and target file',
      () async {
        if (!Platform.isLinux && !Platform.isMacOS) return;
        final realDir = Directory(p.join(tempRoot.path, 'real_dir'))
          ..createSync();
        Process.runSync('chmod', <String>['0700', realDir.path]);

        // 1. Symlinked ancestor directory
        final ancestorLink = Link(p.join(tempRoot.path, 'ancestor_link'))
          ..createSync(realDir.path);
        final ancestorStore = FileSecretStore(
          filePath: p.join(ancestorLink.path, 'lyra', 'ai_secrets.json'),
        );
        for (final op in <Future<Object?> Function()>[
          () => ancestorStore.readApiKey(SecretStoreSlots.parserApiKey),
          () =>
              ancestorStore.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-1'),
          () => ancestorStore.deleteApiKey(SecretStoreSlots.parserApiKey),
        ]) {
          await expectLater(op, throwsA(isA<FileSystemException>()));
        }

        // 2. Symlinked direct parent directory
        final parentLink = Link(p.join(tempRoot.path, 'parent_link'))
          ..createSync(realDir.path);
        final parentStore = FileSecretStore(
          filePath: p.join(parentLink.path, 'ai_secrets.json'),
        );
        for (final op in <Future<Object?> Function()>[
          () => parentStore.readApiKey(SecretStoreSlots.parserApiKey),
          () => parentStore.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-1'),
          () => parentStore.deleteApiKey(SecretStoreSlots.parserApiKey),
        ]) {
          await expectLater(op, throwsA(isA<FileSystemException>()));
        }

        // 3. Symlinked target file inside real parent directory
        final realTarget = File(p.join(realDir.path, 'real_target.json'))
          ..writeAsStringSync('{"parser_api_key":"sk-real"}');
        Process.runSync('chmod', <String>['0600', realTarget.path]);
        final targetLink = Link(p.join(realDir.path, 'ai_secrets.json'))
          ..createSync(realTarget.path);
        final targetStore = FileSecretStore(filePath: targetLink.path);
        for (final op in <Future<Object?> Function()>[
          () => targetStore.readApiKey(SecretStoreSlots.parserApiKey),
          () => targetStore.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-2'),
          () => targetStore.deleteApiKey(SecretStoreSlots.parserApiKey),
        ]) {
          await expectLater(op, throwsA(isA<FileSystemException>()));
        }
      },
    );

    test(
      'rejects POSIX special mode bits (setgid/sticky) on parent dir and secret file',
      () async {
        if (!Platform.isLinux && !Platform.isMacOS) return;
        final secretPath = p.join(
          tempRoot.path,
          'special_bits',
          'ai_secrets.json',
        );
        final store = FileSecretStore(filePath: secretPath);
        await store.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-secret');

        // Set sticky bit (01600) on secret file.
        final resFile = Process.runSync('chmod', <String>['1600', secretPath]);
        if (resFile.exitCode == 0 &&
            (FileStat.statSync(secretPath).mode & 0xE00) != 0) {
          await expectLater(
            () => store.readApiKey(SecretStoreSlots.parserApiKey),
            throwsA(isA<FileSystemException>()),
          );
          Process.runSync('chmod', <String>['0600', secretPath]);
        }

        // Set setgid bit (02700) on parent directory.
        final parentPath = p.dirname(secretPath);
        final resDir = Process.runSync('chmod', <String>['2700', parentPath]);
        if (resDir.exitCode == 0 &&
            (FileStat.statSync(parentPath).mode & 0xE00) != 0) {
          await expectLater(
            () => store.readApiKey(SecretStoreSlots.parserApiKey),
            throwsA(isA<FileSystemException>()),
          );
        }
      },
    );

    test(
      'treats non-string JSON values as corrupt instead of silently dropping them',
      () async {
        if (!Platform.isLinux && !Platform.isMacOS) return;
        final dir = Directory(p.join(tempRoot.path, 'corrupt_val'))
          ..createSync();
        Process.runSync('chmod', <String>['0700', dir.path]);
        final secretPath = p.join(dir.path, 'ai_secrets.json');
        File(secretPath).writeAsStringSync('{"parser_api_key": 12345}');
        Process.runSync('chmod', <String>['0600', secretPath]);

        final store = FileSecretStore(filePath: secretPath);
        await expectLater(
          () => store.readApiKey(SecretStoreSlots.parserApiKey),
          throwsA(isA<StateError>()),
        );

        // Writing a new key recovers and creates a 0600 .corrupt backup.
        await store.writeApiKey(SecretStoreSlots.triageApiKey, 'sk-triage');
        final backupFile = File('$secretPath.corrupt');
        expect(backupFile.existsSync(), isTrue);
        expect(FileStat.statSync(backupFile.path).mode & 0xFFF, 0x180);
        expect(
          await store.readApiKey(SecretStoreSlots.triageApiKey),
          'sk-triage',
        );
      },
    );

    test(
      'deleteApiKey on corrupt file recovers without retaining plaintext .corrupt backup',
      () async {
        if (!Platform.isLinux && !Platform.isMacOS) return;
        final dir = Directory(p.join(tempRoot.path, 'corrupt_del'))
          ..createSync();
        Process.runSync('chmod', <String>['0700', dir.path]);
        final secretPath = p.join(dir.path, 'ai_secrets.json');
        File(
          secretPath,
        ).writeAsStringSync('{"parser_api_key": "sk-sensitive", BROKEN');
        Process.runSync('chmod', <String>['0600', secretPath]);

        final store = FileSecretStore(filePath: secretPath);
        await store.deleteApiKey(SecretStoreSlots.parserApiKey);

        expect(File('$secretPath.corrupt').existsSync(), isFalse);
        expect(
          await store.readApiKey(
            SecretStoreSlots.parserApiKey,
            includeEnvFallback: false,
          ),
          isNull,
        );
      },
    );

    test(
      'serializes concurrent writes across distinct FileSecretStore instances for same file',
      () async {
        if (!Platform.isLinux && !Platform.isMacOS) return;
        final secretPath = p.join(
          tempRoot.path,
          'shared_path',
          'ai_secrets.json',
        );
        final storeA = FileSecretStore(filePath: secretPath);
        final storeB = FileSecretStore(filePath: secretPath);

        await Future.wait<void>(<Future<void>>[
          storeA.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-a'),
          storeB.writeApiKey(SecretStoreSlots.triageApiKey, 'sk-b'),
        ]);

        expect(
          await storeA.readApiKey(
            SecretStoreSlots.parserApiKey,
            includeEnvFallback: false,
          ),
          'sk-a',
        );
        expect(
          await storeA.readApiKey(
            SecretStoreSlots.triageApiKey,
            includeEnvFallback: false,
          ),
          'sk-b',
        );
      },
    );

    test(
      'rejects invalid slot names in FileSecretStore asynchronously',
      () async {
        final secretPath = p.join(tempRoot.path, 'slots', 'ai_secrets.json');
        final store = FileSecretStore(filePath: secretPath);
        for (final badSlot in <String>[
          'bad slot!',
          '--help',
          '-x',
          '.',
          '..',
        ]) {
          await expectLater(
            store.writeApiKey(badSlot, 'sk-1'),
            throwsA(isA<ArgumentError>()),
          );
          await expectLater(
            store.deleteApiKey(badSlot),
            throwsA(isA<ArgumentError>()),
          );
        }
      },
    );

    test(
      'writeApiKey with null or blank does not create missing file or parent dir',
      () async {
        if (!Platform.isLinux && !Platform.isMacOS) return;
        final parentPath = p.join(tempRoot.path, 'never_created');
        final secretPath = p.join(parentPath, 'ai_secrets.json');
        final store = FileSecretStore(filePath: secretPath);

        await store.writeApiKey(SecretStoreSlots.parserApiKey, null);
        await store.writeApiKey(SecretStoreSlots.parserApiKey, '   ');

        expect(File(secretPath).existsSync(), isFalse);
        expect(Directory(parentPath).existsSync(), isFalse);
      },
    );

    test(
      'CLI chmod fallback uses 00700 to clear setgid bits on parent directories',
      () async {
        if (!Platform.isLinux && !Platform.isMacOS) return;
        final secretPath = p.join(
          tempRoot.path,
          'cli_chmod',
          'ai_secrets.json',
        );
        final chmodCalls = <List<String>>[];
        final store = FileSecretStore(
          filePath: secretPath,
          runProcess: (exe, args) {
            chmodCalls.add(args);
            return Process.runSync(exe, args);
          },
        );

        await store.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-cli');
        expect(
          chmodCalls.any((args) => args.isNotEmpty && args.first == '00700'),
          isTrue,
        );
      },
    );
  });

  group('FileSecretStore Windows ACL hardening & verification', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('lyra_win_acl_test_');
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test(
      'rejects attacker-controlled SYSTEMROOT and falls back to C:\\Windows\\System32\\icacls.exe',
      () async {
        final secretPath = p.join(
          tempRoot.path,
          'win_sysroot',
          'ai_secrets.json',
        );
        final invokedExecutables = <String>[];

        final store = FileSecretStore(
          filePath: secretPath,
          isWindowsOverride: true,
          environment: <String, String>{
            'SYSTEMROOT': r'C:\Temp\AttackerWin',
            'USERNAME': 'Alice',
            'USERDOMAIN': 'CORP',
          },
          runProcess: (exe, args) {
            invokedExecutables.add(exe);
            final isDir = args.first == p.dirname(secretPath);
            final rights = isDir ? '(OI)(CI)(F)' : '(F)';
            return ProcessResult(
              1,
              0,
              '${args.first} CORP\\Alice:$rights\nSuccessfully processed 1 files\n',
              '',
            );
          },
        );

        await store.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-win');
        expect(invokedExecutables, isNotEmpty);
        for (final exe in invokedExecutables) {
          expect(exe, r'C:\Windows\System32\icacls.exe');
        }
      },
    );

    test(
      'rejects (DENY) and (N) ACEs even for the allowed owner principal',
      () async {
        final dir = Directory(p.join(tempRoot.path, 'win_deny'))..createSync();
        final secretPath = p.join(dir.path, 'ai_secrets.json');
        File(secretPath).writeAsStringSync('{"parser_api_key":"sk-1"}');

        final denyStore = FileSecretStore(
          filePath: secretPath,
          isWindowsOverride: true,
          environment: <String, String>{
            'USERNAME': 'Alice',
            'USERDOMAIN': 'CORP',
          },
          runProcess: (exe, args) {
            return ProcessResult(
              1,
              0,
              '${args.first} CORP\\Alice:(DENY)(F)\n',
              '',
            );
          },
        );
        await expectLater(
          () => denyStore.readApiKey(SecretStoreSlots.parserApiKey),
          throwsA(isA<FileSystemException>()),
        );

        final noAccessStore = FileSecretStore(
          filePath: secretPath,
          isWindowsOverride: true,
          environment: <String, String>{
            'USERNAME': 'Alice',
            'USERDOMAIN': 'CORP',
          },
          runProcess: (exe, args) {
            return ProcessResult(1, 0, '${args.first} CORP\\Alice:(N)\n', '');
          },
        );
        await expectLater(
          () => noAccessStore.readApiKey(SecretStoreSlots.parserApiKey),
          throwsA(isA<FileSystemException>()),
        );
      },
    );

    test('does not invoke icacls /reset on newly created tmpFile', () async {
      final dir = Directory(p.join(tempRoot.path, 'win_no_reset'))
        ..createSync();
      final secretPath = p.join(dir.path, 'ai_secrets.json');
      final invocations = <List<String>>[];

      final store = FileSecretStore(
        filePath: secretPath,
        isWindowsOverride: true,
        environment: <String, String>{
          'USERNAME': 'Alice',
          'USERDOMAIN': 'CORP',
        },
        runProcess: (exe, args) {
          invocations.add(args);
          final isDir = args.first == dir.path;
          final rights = isDir ? '(OI)(CI)(F)' : '(F)';
          return ProcessResult(1, 0, '${args.first} CORP\\Alice:$rights\n', '');
        },
      );

      await store.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-win');
      final tmpResets = invocations.where(
        (args) =>
            args.length >= 2 &&
            args.first.endsWith('.tmp') &&
            args[1] == '/reset',
      );
      expect(tmpResets, isEmpty);
    });

    test(
      'rejects cross-domain same-username principals when SID is set or domain is non-AAD/MSA',
      () async {
        final dir = Directory(p.join(tempRoot.path, 'win_aad'))..createSync();
        final secretPath = p.join(dir.path, 'ai_secrets.json');
        File(secretPath).writeAsStringSync('{"parser_api_key":"sk-aad"}');

        // When authoritative SID is provided, AzureAD\Alice must not match CORP\Alice SID.
        final sidStore = FileSecretStore(
          filePath: secretPath,
          isWindowsOverride: true,
          windowsUserSid: 'S-1-5-21-1000-2000-3000-1001',
          environment: <String, String>{
            'USERNAME': 'Alice',
            'USERDOMAIN': 'CORP',
          },
          runProcess: (exe, args) =>
              ProcessResult(1, 0, '${args.first} AzureAD\\Alice:(F)\n', ''),
        );
        await expectLater(
          () => sidStore.readApiKey(SecretStoreSlots.parserApiKey),
          throwsA(isA<FileSystemException>()),
        );

        // When USERDOMAIN=AzureAD, an unrelated OTHERDOMAIN\Alice must be rejected.
        final otherDomainStore = FileSecretStore(
          filePath: secretPath,
          isWindowsOverride: true,
          environment: <String, String>{
            'USERNAME': 'Alice',
            'USERDOMAIN': 'AzureAD',
          },
          runProcess: (exe, args) =>
              ProcessResult(1, 0, '${args.first} OTHERDOMAIN\\Alice:(F)\n', ''),
        );
        await expectLater(
          () => otherDomainStore.readApiKey(SecretStoreSlots.parserApiKey),
          throwsA(isA<FileSystemException>()),
        );
      },
    );

    test('parses icacls output when path contains ":("', () async {
      final dir = Directory(p.join(tempRoot.path, 'dir:(1)'))..createSync();
      final secretPath = p.join(dir.path, 'ai_secrets.json');
      File(secretPath).writeAsStringSync('{"parser_api_key":"sk-colon"}');

      final store = FileSecretStore(
        filePath: secretPath,
        isWindowsOverride: true,
        environment: <String, String>{
          'USERNAME': 'Alice',
          'USERDOMAIN': 'CORP',
        },
        runProcess: (exe, args) {
          return ProcessResult(1, 0, '${args.first} CORP\\Alice:(F)\n', '');
        },
      );

      expect(await store.readApiKey(SecretStoreSlots.parserApiKey), 'sk-colon');
    });

    test(
      'verifies tmpFile Windows ACL before writing plaintext or overwriting targetFile',
      () async {
        final dir = Directory(p.join(tempRoot.path, 'win_tmp_verify'))
          ..createSync();
        final secretPath = p.join(dir.path, 'ai_secrets.json');
        File(secretPath).writeAsStringSync('{"parser_api_key":"sk-original"}');

        final store = FileSecretStore(
          filePath: secretPath,
          isWindowsOverride: true,
          environment: <String, String>{
            'USERNAME': 'Alice',
            'USERDOMAIN': 'CORP',
          },
          runProcess: (exe, args) {
            final target = args.first;
            if (target == dir.path) {
              return ProcessResult(
                1,
                0,
                '$target CORP\\Alice:(OI)(CI)(F)\n',
                '',
              );
            }
            if (target.endsWith('.tmp')) {
              // Simulate an explicit NT AUTHORITY\SYSTEM ACE that persists on tmpFile
              // even after icacls /inheritance:r /grant:r.
              return ProcessResult(
                1,
                0,
                '$target CORP\\Alice:(F)\n'
                    '        NT AUTHORITY\\SYSTEM:(F)\n',
                '',
              );
            }
            return ProcessResult(1, 0, '$target CORP\\Alice:(F)\n', '');
          },
        );

        await expectLater(
          store.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-new-secret'),
          throwsA(isA<FileSystemException>()),
        );
        // Original file must remain intact and no leftover .tmp files may exist.
        expect(
          File(secretPath).readAsStringSync(),
          '{"parser_api_key":"sk-original"}',
        );
        final leftoverTmps = dir
            .listSync()
            .where((e) => e.path.endsWith('.tmp'))
            .toList();
        expect(leftoverTmps, isEmpty);
      },
    );

    test(
      'heals existing Windows parent directory with explicit non-owner ACE and missing (OI)(CI)',
      () async {
        final dir = Directory(p.join(tempRoot.path, 'win_explicit_ace'))
          ..createSync();
        final secretPath = p.join(dir.path, 'ai_secrets.json');
        final acls = <String, Map<String, String>>{
          dir.path: <String, String>{
            r'CORP\Alice': '(F)', // Missing (OI)(CI)
            'Everyone': '(R)', // Explicit non-owner ACE
            r'OFFLINEDOMAIN\Team': '(I)(OI)(CI)(RX)', // Inherited non-owner ACE
          },
        };
        String? lastHardenedTmpPath;
        final invocations = <List<String>>[];

        final store = FileSecretStore(
          filePath: secretPath,
          isWindowsOverride: true,
          environment: <String, String>{
            'USERNAME': 'Alice',
            'USERDOMAIN': 'CORP',
          },
          runProcess: (exe, args) {
            invocations.add(args);
            final target = args.first;
            if (target == secretPath &&
                !acls.containsKey(secretPath) &&
                lastHardenedTmpPath != null &&
                acls.containsKey(lastHardenedTmpPath)) {
              // Same-directory NTFS rename preserves tmpFile's hardened DACL.
              acls[secretPath] = Map<String, String>.from(
                acls[lastHardenedTmpPath]!,
              );
            }
            acls.putIfAbsent(
              target,
              () => <String, String>{
                r'CORP\Alice': '(F)',
                r'NT AUTHORITY\SYSTEM': '(F)',
              },
            );
            if (args.length == 1) {
              final entries = acls[target]!;
              final lines = entries.entries
                  .map((e) => '$target ${e.key}:${e.value}')
                  .join('\n');
              return ProcessResult(1, 0, '$lines\n', '');
            }
            for (var i = 1; i < args.length; i++) {
              if (args[i] == '/inheritance:r') {
                acls[target]!.removeWhere(
                  (_, rights) => rights.toUpperCase().contains('(I)'),
                );
              } else if (args[i] == '/remove' && i + 1 < args.length) {
                final principalToRemove = args[++i];
                if (principalToRemove == r'OFFLINEDOMAIN\Team') {
                  // Simulate icacls failing LookupAccountName on offline AD principal.
                  return ProcessResult(
                    1,
                    1332,
                    '',
                    'No mapping between account names and security IDs was done.',
                  );
                }
                acls[target]!.remove(principalToRemove);
              } else if (args[i] == '/grant:r' && i + 1 < args.length) {
                final spec = args[++i];
                final split = spec.indexOf(':');
                final principal = spec.substring(0, split);
                final rights = spec.substring(split + 1);
                acls[target]![principal] =
                    rights.endsWith('F') && !rights.endsWith('(F)')
                    ? '${rights.substring(0, rights.length - 1)}(F)'
                    : rights;
              }
            }
            if (target.endsWith('.tmp')) {
              lastHardenedTmpPath = target;
            }
            return ProcessResult(1, 0, 'Successfully processed 1 files\n', '');
          },
        );

        await store.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-healed');
        expect(
          await store.readApiKey(SecretStoreSlots.parserApiKey),
          'sk-healed',
        );
        expect(
          invocations.any(
            (args) =>
                args.first == dir.path &&
                args.contains('/inheritance:r') &&
                args.contains('/remove') &&
                args.contains('Everyone') &&
                !args.contains(r'OFFLINEDOMAIN\Team'),
          ),
          isTrue,
        );
      },
    );

    test(
      'rejects OTHERDOMAIN\\Alice when authoritative SID is set and USERDOMAIN is unset',
      () async {
        final dir = Directory(p.join(tempRoot.path, 'win_sid_no_domain'))
          ..createSync();
        final secretPath = p.join(dir.path, 'ai_secrets.json');
        File(secretPath).writeAsStringSync('{"parser_api_key":"sk-sid"}');

        final store = FileSecretStore(
          filePath: secretPath,
          isWindowsOverride: true,
          windowsUserSid: 'S-1-5-21-1000-2000-3000-1001',
          environment: <String, String>{'USERNAME': 'Alice'},
          runProcess: (exe, args) =>
              ProcessResult(1, 0, '${args.first} OTHERDOMAIN\\Alice:(F)\n', ''),
        );

        await expectLater(
          store.readApiKey(SecretStoreSlots.parserApiKey),
          throwsA(isA<FileSystemException>()),
        );
      },
    );

    test(
      'rejects mutable USERNAME/USERDOMAIN principal when authoritative whoamiAccount is resolved',
      () async {
        final dir = Directory(p.join(tempRoot.path, 'win_whoami_auth'))
          ..createSync();
        final secretPath = p.join(dir.path, 'ai_secrets.json');
        File(secretPath).writeAsStringSync('{"parser_api_key":"sk-whoami"}');

        final store = FileSecretStore(
          filePath: secretPath,
          isWindowsOverride: true,
          windowsUserSid: 'S-1-5-21-1000-2000-3000-1001',
          windowsWhoamiAccount: r'LOCALPC\Alice',
          environment: <String, String>{
            'USERNAME': 'Bob',
            'USERDOMAIN': 'CORP',
          },
          runProcess: (exe, args) =>
              ProcessResult(1, 0, '${args.first} CORP\\Bob:(F)\n', ''),
        );

        await expectLater(
          store.readApiKey(SecretStoreSlots.parserApiKey),
          throwsA(isA<FileSystemException>()),
        );
      },
    );
  });

  group('OsKeychainSecretStore Linux/macOS & process lifecycle', () {
    test(
      'rejects invalid slot names with ArgumentError instead of downgrading to fallback',
      () async {
        final fallback = InMemorySecretStore();
        final store = OsKeychainSecretStore(
          fallback: fallback,
          isLinuxOverride: true,
          isMacOSOverride: false,
          executableOverride: '/usr/bin/secret-tool',
          runProcess: (exe, args, {stdinPayload}) async =>
              ProcessResult(1, 0, '', ''),
        );

        for (final badSlot in <String>[
          'bad slot!',
          '--help',
          '-x',
          '.',
          '..',
        ]) {
          await expectLater(
            store.writeApiKey(badSlot, 'sk-secret'),
            throwsA(isA<ArgumentError>()),
          );
          await expectLater(
            store.deleteApiKey(badSlot),
            throwsA(isA<ArgumentError>()),
          );
        }
        expect(
          await fallback.readApiKey(SecretStoreSlots.parserApiKey),
          isNull,
        );
      },
    );

    test(
      'Linux secret-tool invocations pass -- before positional attribute pairs',
      () async {
        final fallback = InMemorySecretStore();
        final recordedArgs = <List<String>>[];
        final store = OsKeychainSecretStore(
          fallback: fallback,
          isLinuxOverride: true,
          isMacOSOverride: false,
          executableOverride: '/usr/bin/secret-tool',
          runProcess: (exe, args, {stdinPayload}) async {
            recordedArgs.add(args);
            if (args.first == 'lookup') {
              return ProcessResult(1, 0, 'sk-linux\n', '');
            }
            return ProcessResult(1, 0, '', '');
          },
        );

        await store.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-linux');
        expect(
          await store.readApiKey(SecretStoreSlots.parserApiKey),
          'sk-linux',
        );
        await store.deleteApiKey(SecretStoreSlots.parserApiKey);

        expect(recordedArgs.length, 3);
        for (final args in recordedArgs) {
          final sepIdx = args.indexOf('--');
          final serviceIdx = args.indexOf('service');
          expect(sepIdx, greaterThan(0));
          expect(serviceIdx, sepIdx + 1);
        }
      },
    );

    test(
      'rejects dot-traversal USER values in Linux secret-tool candidate paths',
      () {
        for (final badUser in <String>['.', '..', '-root', '../etc']) {
          final candidates =
              OsKeychainSecretStore.linuxSecretToolCandidatePaths(
                <String, String>{'USER': badUser},
              );
          expect(
            candidates.any((c) => c.contains('/etc/profiles/per-user/')),
            isFalse,
            reason: 'Should reject USER="$badUser"',
          );
        }
        final validCandidates =
            OsKeychainSecretStore.linuxSecretToolCandidatePaths(
              <String, String>{'USER': 'ryan'},
            );
        expect(
          validCandidates,
          contains('/etc/profiles/per-user/ryan/bin/secret-tool'),
        );
      },
    );

    test(
      'macOS security -i enforces 4096-byte line budget and falls back cleanly',
      () async {
        final fallback = InMemorySecretStore();
        var sawAddGenericPassword = false;
        final store = OsKeychainSecretStore(
          fallback: fallback,
          isLinuxOverride: false,
          isMacOSOverride: true,
          executableOverride: '/usr/bin/security',
          runProcess: (exe, args, {stdinPayload}) async {
            if (args.contains('-i')) {
              sawAddGenericPassword = true;
              return ProcessResult(1, 0, '', '');
            }
            if (args.contains('delete-generic-password')) {
              return ProcessResult(1, 44, '', '');
            }
            return ProcessResult(1, 44, '', '');
          },
        );

        final hugeKey = 'k' * 2100; // hex-encoded > 4200 bytes > 4096 buffer
        await store.writeApiKey(SecretStoreSlots.parserApiKey, hugeKey);
        expect(sawAddGenericPassword, isFalse);
        expect(
          await fallback.readApiKey(SecretStoreSlots.parserApiKey),
          hugeKey,
        );
      },
    );

    test(
      'macOS hex-encoded non-ASCII read-back decodes while preserving plain ASCII hex keys',
      () async {
        final fallback = InMemorySecretStore();
        final keychain = <String, String>{};
        final store = OsKeychainSecretStore(
          fallback: fallback,
          isLinuxOverride: false,
          isMacOSOverride: true,
          executableOverride: '/usr/bin/security',
          runProcess: (exe, args, {stdinPayload}) async {
            if (args.contains('-i') && stdinPayload != null) {
              final match = RegExp(
                r'add-generic-password -U -s \S+ -a (\S+) -X ([0-9a-fA-F]+)',
              ).firstMatch(stdinPayload);
              if (match != null) {
                keychain[match.group(1)!] = match.group(2)!;
                // Include a benign stderr warning to verify stderr alone does not fail.
                return ProcessResult(1, 0, '', 'security: benign notice\n');
              }
            }
            if (args.contains('find-generic-password')) {
              final slot = args[args.indexOf('-a') + 1];
              final hexVal = keychain[slot];
              if (hexVal == null) {
                return ProcessResult(1, 44, '', '');
              }
              // Simulate macOS 26 returning hex for non-ASCII, and raw ASCII for ASCII.
              final bytes = <int>[
                for (var i = 0; i < hexVal.length; i += 2)
                  int.parse(hexVal.substring(i, i + 2), radix: 16),
              ];
              final hasNonAscii = bytes.any((b) => b < 0x20 || b >= 0x7F);
              final out = hasNonAscii ? hexVal : utf8.decode(bytes);
              return ProcessResult(1, 0, '$out\n', '');
            }
            if (args.contains('delete-generic-password')) {
              final slot = args[args.indexOf('-a') + 1];
              keychain.remove(slot);
              return ProcessResult(1, 0, '', '');
            }
            return ProcessResult(1, 1, '', 'unexpected');
          },
        );

        // 1. Non-ASCII secret round-trips through macOS keychain without downgrading to fallback.
        const nonAsciiKey = 'sk-密鑰-テスト';
        await store.writeApiKey(SecretStoreSlots.parserApiKey, nonAsciiKey);
        expect(
          await store.readApiKey(SecretStoreSlots.parserApiKey),
          nonAsciiKey,
        );
        expect(
          await fallback.readApiKey(
            SecretStoreSlots.parserApiKey,
            includeEnvFallback: false,
          ),
          isNull,
        );

        // 2. Plain ASCII hex-looking keys (including bytes < 0x20 or >= 0x7F when
        //    interpreted as raw bytes) are NOT erroneously hex-decoded or downgraded.
        for (final asciiHexKey in <String>[
          '616263646566', // hex for "abcdef"
          '01234567', // bytes [0x01, 0x23, 0x45, 0x67] (valid UTF-8 with < 0x20)
          '0a1b2c3d4e5f6071', // valid UTF-8 with \n and ESC
          'c3a9', // valid UTF-8 for 'é'
          'lyra:v1:b64:literal', // literal key sharing envelope prefix
        ]) {
          await store.writeApiKey(SecretStoreSlots.triageApiKey, asciiHexKey);
          expect(
            await store.readApiKey(SecretStoreSlots.triageApiKey),
            asciiHexKey,
            reason: 'Expected lossless round-trip for "$asciiHexKey"',
          );
          expect(
            await fallback.readApiKey(
              SecretStoreSlots.triageApiKey,
              includeEnvFallback: false,
            ),
            isNull,
            reason:
                'Should not downgrade "$asciiHexKey" to fallback file store',
          );
        }
      },
    );

    test(
      'fails closed on locked or timed-out macOS keychain during writeApiKey and deleteApiKey',
      () async {
        for (final errorCode in <int>[36, -1]) {
          final fallback = InMemorySecretStore(
            initialKeys: <String, String>{
              SecretStoreSlots.parserApiKey: 'sk-old-fallback',
            },
          );
          final store = OsKeychainSecretStore(
            fallback: fallback,
            isLinuxOverride: false,
            isMacOSOverride: true,
            executableOverride: '/usr/bin/security',
            runProcess: (exe, args, {stdinPayload}) async {
              return ProcessResult(1, errorCode, '', 'keychain locked/timeout');
            },
          );

          await expectLater(
            store.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-rotated'),
            throwsA(isA<FileSystemException>()),
            reason: 'writeApiKey must fail closed on macOS exit $errorCode',
          );
          expect(
            await fallback.readApiKey(
              SecretStoreSlots.parserApiKey,
              includeEnvFallback: false,
            ),
            'sk-old-fallback',
          );

          await expectLater(
            store.deleteApiKey(SecretStoreSlots.parserApiKey),
            throwsA(isA<FileSystemException>()),
            reason: 'deleteApiKey must fail closed on macOS exit $errorCode',
          );
          // Fallback plaintext entry should still be cleared on delete attempt.
          expect(
            await fallback.readApiKey(
              SecretStoreSlots.parserApiKey,
              includeEnvFallback: false,
            ),
            isNull,
          );
        }
      },
    );

    test(
      'fails closed on locked Linux keyring but falls back when Secret Service daemon is absent',
      () async {
        // 1. Locked keyring with stderr error must fail closed.
        final lockedFallback = InMemorySecretStore();
        final lockedStore = OsKeychainSecretStore(
          fallback: lockedFallback,
          isLinuxOverride: true,
          isMacOSOverride: false,
          executableOverride: '/usr/bin/secret-tool',
          runProcess: (exe, args, {stdinPayload}) async => ProcessResult(
            1,
            1,
            '',
            'secret-tool: Cannot unlock default keyring',
          ),
        );
        await expectLater(
          lockedStore.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-new'),
          throwsA(isA<FileSystemException>()),
        );
        expect(
          await lockedFallback.readApiKey(
            SecretStoreSlots.parserApiKey,
            includeEnvFallback: false,
          ),
          isNull,
        );
        await expectLater(
          lockedStore.deleteApiKey(SecretStoreSlots.parserApiKey),
          throwsA(isA<FileSystemException>()),
        );

        // 2. Absent Secret Service daemon falls back cleanly.
        final noDaemonFallback = InMemorySecretStore();
        final noDaemonStore = OsKeychainSecretStore(
          fallback: noDaemonFallback,
          isLinuxOverride: true,
          isMacOSOverride: false,
          executableOverride: '/usr/bin/secret-tool',
          runProcess: (exe, args, {stdinPayload}) async => ProcessResult(
            1,
            1,
            '',
            'secret-tool: The name org.freedesktop.secrets was not provided by any .service files',
          ),
        );
        await noDaemonStore.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-fb');
        expect(
          await noDaemonFallback.readApiKey(
            SecretStoreSlots.parserApiKey,
            includeEnvFallback: false,
          ),
          'sk-fb',
        );
        await noDaemonStore.deleteApiKey(SecretStoreSlots.parserApiKey);
        expect(
          await noDaemonFallback.readApiKey(
            SecretStoreSlots.parserApiKey,
            includeEnvFallback: false,
          ),
          isNull,
        );
      },
    );

    test(
      'serializes concurrent writes across distinct OsKeychainSecretStore instances',
      () async {
        final fallback = InMemorySecretStore();
        final firstStoreStarted = Completer<void>();
        final releaseFirstStore = Completer<void>();
        final events = <String>[];

        final storeA = OsKeychainSecretStore(
          fallback: fallback,
          isLinuxOverride: true,
          isMacOSOverride: false,
          executableOverride: '/usr/bin/secret-tool',
          runProcess: (exe, args, {stdinPayload}) async {
            events.add('A:start');
            firstStoreStarted.complete();
            await releaseFirstStore.future;
            events.add('A:end');
            return ProcessResult(1, 0, '', '');
          },
        );
        final storeB = OsKeychainSecretStore(
          fallback: fallback,
          isLinuxOverride: true,
          isMacOSOverride: false,
          executableOverride: '/usr/bin/secret-tool',
          runProcess: (exe, args, {stdinPayload}) async {
            events.add('B:start');
            events.add('B:end');
            return ProcessResult(1, 0, '', '');
          },
        );

        final futureA = storeA.writeApiKey(
          SecretStoreSlots.parserApiKey,
          'sk-a',
        );
        await firstStoreStarted.future;
        final futureB = storeB.writeApiKey(
          SecretStoreSlots.triageApiKey,
          'sk-b',
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(events, <String>['A:start']);

        releaseFirstStore.complete();
        await Future.wait<void>(<Future<void>>[futureA, futureB]);
        expect(events, <String>['A:start', 'A:end', 'B:start', 'B:end']);
      },
    );

    test(
      'propagates fallback cleanup error without deleting newly written keychain entry',
      () async {
        final fallback = _FailingDeleteFallbackStore();
        var deleteInvoked = false;
        final store = OsKeychainSecretStore(
          fallback: fallback,
          isLinuxOverride: true,
          isMacOSOverride: false,
          executableOverride: '/usr/bin/secret-tool',
          runProcess: (exe, args, {stdinPayload}) async {
            if (args.contains('store')) {
              return ProcessResult(1, 0, '', '');
            }
            if (args.contains('clear')) {
              deleteInvoked = true;
              return ProcessResult(1, 0, '', '');
            }
            return ProcessResult(1, 1, '', 'unexpected');
          },
        );

        await expectLater(
          () => store.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-keychain'),
          throwsA(isA<FileSystemException>()),
        );
        expect(deleteInvoked, isFalse);
      },
    );

    test(
      'real subprocess early exit (EPIPE) does not cause unhandled async error',
      () async {
        if (!Platform.isLinux && !Platform.isMacOS) return;
        final fallback = InMemorySecretStore();
        final store = OsKeychainSecretStore(
          fallback: fallback,
          isLinuxOverride: true,
          isMacOSOverride: false,
          executableOverride: '/bin/false',
        );

        // Writing a large payload to /bin/false triggers immediate child exit / EPIPE
        // and must cleanly fall back without crashing the test zone.
        final payload = 'x' * 131072;
        await store.writeApiKey(SecretStoreSlots.parserApiKey, payload);
        expect(
          await fallback.readApiKey(SecretStoreSlots.parserApiKey),
          payload,
        );
      },
    );

    test(
      'buildLinuxKeychainProcessEnvironment follows POSIX LC_ALL > LC_CTYPE > LANG precedence and sets LC_MESSAGES=C',
      () {
        // LC_ALL overrides LC_CTYPE and LANG.
        final lcAllWins =
            OsKeychainSecretStore.buildLinuxKeychainProcessEnvironment(
              <String, String>{
                'LC_CTYPE': 'C',
                'LC_ALL': 'zh_TW.UTF-8',
                'LANGUAGE': 'zh_TW:en',
                'LANG': 'en_US.UTF-8',
                'DBUS_SESSION_BUS_ADDRESS': 'unix:path=/run/user/1000/bus',
              },
            );
        expect(lcAllWins.containsKey('LC_ALL'), isFalse);
        expect(lcAllWins.containsKey('LANGUAGE'), isFalse);
        expect(lcAllWins['LC_CTYPE'], 'zh_TW.UTF-8');
        expect(lcAllWins['LC_MESSAGES'], 'C');
        expect(
          lcAllWins['DBUS_SESSION_BUS_ADDRESS'],
          'unix:path=/run/user/1000/bus',
        );

        // LC_CTYPE wins over LANG when LC_ALL is unset or blank.
        final ctypeWins =
            OsKeychainSecretStore.buildLinuxKeychainProcessEnvironment(
              <String, String>{
                'LC_ALL': '   ',
                'LC_CTYPE': 'ja_JP.UTF-8',
                'LANG': 'de_DE.UTF-8',
                'LANGUAGE': 'ja',
              },
            );
        expect(ctypeWins['LC_CTYPE'], 'ja_JP.UTF-8');
        expect(ctypeWins['LC_MESSAGES'], 'C');
        expect(ctypeWins.containsKey('LC_ALL'), isFalse);
        expect(ctypeWins.containsKey('LANGUAGE'), isFalse);

        // LANG is inherited when both LC_ALL and LC_CTYPE are unset/blank.
        final langFallback =
            OsKeychainSecretStore.buildLinuxKeychainProcessEnvironment(
              <String, String>{'LC_CTYPE': '', 'LANG': 'de_DE.UTF-8'},
            );
        expect(langFallback['LC_CTYPE'], 'de_DE.UTF-8');
        expect(langFallback['LC_MESSAGES'], 'C');
      },
    );

    test(
      'real Linux keychain subprocess isolates environment (includeParentEnvironment: false) so parent LC_ALL/HOME never leak',
      () async {
        if (!Platform.isLinux || !File('/bin/sh').existsSync()) return;
        final tempDir = Directory.systemTemp.createTempSync(
          'lyra_keychain_env_test_',
        );
        try {
          final probeScript = File(p.join(tempDir.path, 'probe_env.sh'))
            ..writeAsStringSync(
              '#!/bin/sh\n'
              'printf "LC_ALL=%s|LANGUAGE=%s|LC_MESSAGES=%s|LC_CTYPE=%s|HOME=%s\\n" '
              '"\${LC_ALL-__UNSET__}" '
              '"\${LANGUAGE-__UNSET__}" '
              '"\${LC_MESSAGES-__UNSET__}" '
              '"\${LC_CTYPE-__UNSET__}" '
              '"\${HOME-__UNSET__}"\n'
              'exit 0\n',
            );
          Process.runSync('chmod', <String>['0700', probeScript.path]);

          // Deliberately omit HOME (present in ambient Platform.environment)
          // and pass LC_ALL/LANGUAGE/LC_CTYPE=C.
          final store = OsKeychainSecretStore(
            fallback: InMemorySecretStore(),
            isLinuxOverride: true,
            isMacOSOverride: false,
            executableOverride: probeScript.path,
            environment: <String, String>{
              'LC_CTYPE': 'C',
              'LC_ALL': 'zh_TW.UTF-8',
              'LANGUAGE': 'zh_TW',
              'DBUS_SESSION_BUS_ADDRESS': 'unix:path=/run/user/1000/bus',
            },
          );

          final observed = await store.readApiKey(
            SecretStoreSlots.parserApiKey,
          );
          expect(
            observed,
            'LC_ALL=__UNSET__|LANGUAGE=__UNSET__|LC_MESSAGES=C|LC_CTYPE=zh_TW.UTF-8|HOME=__UNSET__',
          );
        } finally {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        }
      },
    );

    test(
      'falls back cleanly on Linux with non-English locale (zh_TW.UTF-8) when D-Bus session socket is unreachable',
      () async {
        if (!Platform.isLinux) return;
        String? secretToolExe;
        for (final candidate
            in OsKeychainSecretStore.linuxSecretToolCandidatePaths(
              Platform.environment,
            )) {
          if (File(candidate).existsSync()) {
            secretToolExe = candidate;
            break;
          }
        }
        if (secretToolExe == null) return;

        final fallback = InMemorySecretStore();
        final store = OsKeychainSecretStore(
          fallback: fallback,
          isLinuxOverride: true,
          isMacOSOverride: false,
          executableOverride: secretToolExe,
          environment: <String, String>{
            'LC_ALL': 'zh_TW.UTF-8',
            'LANGUAGE': 'zh_TW',
            'LANG': 'zh_TW.UTF-8',
            'DBUS_SESSION_BUS_ADDRESS':
                'unix:path=/nonexistent/lyra_secret_store_probe.sock',
          },
        );

        await store.writeApiKey(
          SecretStoreSlots.parserApiKey,
          'sk-zh-fallback',
        );
        expect(
          await fallback.readApiKey(
            SecretStoreSlots.parserApiKey,
            includeEnvFallback: false,
          ),
          'sk-zh-fallback',
        );
        await store.deleteApiKey(SecretStoreSlots.parserApiKey);
        expect(
          await fallback.readApiKey(
            SecretStoreSlots.parserApiKey,
            includeEnvFallback: false,
          ),
          isNull,
        );
      },
    );
  });

  group('createPlatformSecretStore factory', () {
    test(
      'falls back to InMemorySecretStore when config dir cannot be resolved',
      () async {
        final store = createPlatformSecretStore(
          environmentOverride: <String, String>{
            kLyraLlmApiKeyEnvVar: 'sk-mem-fallback',
          },
        );
        expect(store, isA<InMemorySecretStore>());
        expect(
          await store.readApiKey(SecretStoreSlots.parserApiKey),
          'sk-mem-fallback',
        );
      },
    );

    test('propagates ArgumentError for invalid overrideFilePath', () {
      expect(
        () => createPlatformSecretStore(overrideFilePath: 'relative/path.json'),
        throwsA(isA<ArgumentError>()),
      );
    });
  });
}
