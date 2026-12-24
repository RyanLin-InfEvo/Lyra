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
          '/tmp/lyra/\n/ai_secrets.json',
          '/tmp/lyra/ai_secrets\r.json',
          '/tmp/lyra/ai_secrets\x1F.json',
          '/tmp/lyra/ai_secrets\x7F.json',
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

    test(
      'resolveDefaultSecretFilePath rejects .. traversal in config env vars',
      () {
        expect(
          () => FileSecretStore.resolveDefaultSecretFilePath(
            const <String, String>{
              'XDG_CONFIG_HOME': '/tmp/lyra/../escaped',
              'HOME': '/tmp/lyra/../escaped',
              'APPDATA': r'C:\Users\alice\..\escaped',
            },
          ),
          throwsStateError,
        );
        expect(
          () => FileSecretStore.resolveDefaultSecretFilePath(
            const <String, String>{
              'APPDATA': r'C:\Users\alice\..\escaped',
              'USERPROFILE': r'C:\Users\alice\..\escaped',
            },
            isWindowsOverride: true,
          ),
          throwsStateError,
        );
      },
    );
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

    test(
      'hardens pre-existing 0755 parent directory to 0700 and fails closed on CLI chmod failure without leaving temp files',
      () async {
        if (!Platform.isLinux && !Platform.isMacOS) return;
        final existingParent = Directory(
          p.join(tempRoot.path, 'existing_0755_dir'),
        )..createSync();
        Process.runSync('chmod', <String>['755', existingParent.path]);
        expect(existingParent.statSync().mode & 0x1FF, equals(0x1ED));

        final chmodInvocations = <List<String>>[];
        final secretPath = p.join(existingParent.path, 'ai_secrets.json');
        final store = FileSecretStore(
          filePath: secretPath,
          environment: const <String, String>{},
          runProcess: (executable, arguments) {
            if (executable == '/bin/chmod' ||
                executable == '/usr/bin/chmod' ||
                executable == '/run/current-system/sw/bin/chmod') {
              chmodInvocations.add(List<String>.from(arguments));
            }
            return Process.runSync(executable, arguments);
          },
        );

        await store.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-hardened');
        expect(existingParent.statSync().mode & 0xFFF, equals(0x1C0));
        expect(File(secretPath).statSync().mode & 0xFFF, equals(0x180));
        expect(chmodInvocations, isNotEmpty);
        for (final args in chmodInvocations) {
          expect(args.length, equals(3));
          expect(args[0], anyOf(equals('00700'), equals('0600')));
          expect(args[1], equals('--'));
        }

        // Simulate CLI chmod failure on file hardening: must fail closed and
        // leave no target file or leftover temp file on disk.
        final failingDir = Directory(p.join(tempRoot.path, 'fail_cli_chmod'));
        final failingPath = p.join(failingDir.path, 'ai_secrets.json');
        final failingStore = FileSecretStore(
          filePath: failingPath,
          environment: const <String, String>{},
          runProcess: (executable, arguments) {
            if ((executable == '/bin/chmod' ||
                    executable == '/usr/bin/chmod' ||
                    executable == '/run/current-system/sw/bin/chmod') &&
                arguments.length >= 2 &&
                arguments[0] == '0600' &&
                arguments[1] == '--') {
              return ProcessResult(0, 1, '', 'Operation not permitted');
            }
            return Process.runSync(executable, arguments);
          },
        );

        await expectLater(
          failingStore.writeApiKey(
            SecretStoreSlots.parserApiKey,
            'sk-must-not-be-written',
          ),
          throwsA(isA<FileSystemException>()),
        );
        expect(File(failingPath).existsSync(), isFalse);
        expect(failingDir.listSync(), isEmpty);
      },
    );

    test(
      'default POSIX path hardens pre-existing 0755 dir via native dart:ffi chmod(2) and fails closed on posixChmod failure',
      () async {
        if (!Platform.isLinux && !Platform.isMacOS) return;

        // 1. Default FileSecretStore (no runProcess or posixChmod override)
        // hardens a pre-existing 0755 parent dir to 0700 and creates a 0600
        // file via native dart:ffi chmod(2).
        final ffiParent = Directory(p.join(tempRoot.path, 'ffi_existing_0755'))
          ..createSync();
        Process.runSync('chmod', <String>['0755', ffiParent.path]);
        expect(ffiParent.statSync().mode & 0xFFF, equals(0x1ED));

        final ffiSecretPath = p.join(ffiParent.path, 'ai_secrets.json');
        final defaultStore = FileSecretStore(
          filePath: ffiSecretPath,
          environment: const <String, String>{},
        );
        await defaultStore.writeApiKey(
          SecretStoreSlots.parserApiKey,
          'sk-ffi-ok',
        );
        expect(ffiParent.statSync().mode & 0xFFF, equals(0x1C0));
        expect(File(ffiSecretPath).statSync().mode & 0xFFF, equals(0x180));
        expect(
          await defaultStore.readApiKey(SecretStoreSlots.parserApiKey),
          equals('sk-ffi-ok'),
        );

        // 2. Failing posixChmod callback fails closed and cleans up temp file.
        final failDir = Directory(p.join(tempRoot.path, 'ffi_chmod_fail'))
          ..createSync();
        Process.runSync('chmod', <String>['0700', failDir.path]);
        final failPath = p.join(failDir.path, 'ai_secrets.json');
        final recordedCalls = <(String, int)>[];

        final failingStore = FileSecretStore(
          filePath: failPath,
          environment: const <String, String>{},
          posixChmod: (path, modeBits) {
            recordedCalls.add((path, modeBits));
            if (modeBits == 0x180) {
              return -1;
            }
            return Process.runSync('chmod', <String>[
              modeBits.toRadixString(8).padLeft(4, '0'),
              '--',
              path,
            ]).exitCode;
          },
        );

        await expectLater(
          failingStore.writeApiKey(
            SecretStoreSlots.parserApiKey,
            'sk-must-fail',
          ),
          throwsA(isA<FileSystemException>()),
        );
        expect(recordedCalls.any((c) => c.$2 == 0x180), isTrue);
        expect(File(failPath).existsSync(), isFalse);
        expect(failDir.listSync(), isEmpty);
      },
    );

    test(
      'rejects non-regular target file (directory) and overly permissive POSIX modes (0644 file / 0755 parent)',
      () async {
        if (!Platform.isLinux && !Platform.isMacOS) return;

        // 1. Target path is a directory -> throws FileSystemException.
        final dirParent = Directory(p.join(tempRoot.path, 'dir_target_parent'))
          ..createSync();
        Process.runSync('chmod', <String>['0700', dirParent.path]);
        final dirAsFile = Directory(p.join(dirParent.path, 'ai_secrets.json'))
          ..createSync();
        final dirStore = FileSecretStore(
          filePath: dirAsFile.path,
          environment: const <String, String>{},
        );
        await expectLater(
          dirStore.readApiKey(SecretStoreSlots.parserApiKey),
          throwsA(isA<FileSystemException>()),
        );

        // 2. Overly permissive regular file (0644) -> read and write fail closed.
        final looseFileParent = Directory(
          p.join(tempRoot.path, 'loose_file_parent'),
        )..createSync();
        Process.runSync('chmod', <String>['0700', looseFileParent.path]);
        final loosePath = p.join(looseFileParent.path, 'ai_secrets.json');
        File(loosePath).writeAsStringSync('{"parser_api_key":"sk-leaked"}');
        Process.runSync('chmod', <String>['0644', loosePath]);
        expect(File(loosePath).statSync().mode & 0x1FF, equals(0x1A4));

        final looseStore = FileSecretStore(
          filePath: loosePath,
          environment: const <String, String>{},
        );
        await expectLater(
          looseStore.readApiKey(SecretStoreSlots.parserApiKey),
          throwsA(isA<FileSystemException>()),
        );
        await expectLater(
          looseStore.writeApiKey(SecretStoreSlots.triageApiKey, 'sk-other'),
          throwsA(isA<FileSystemException>()),
        );

        // Tightening to 0600 restores read access.
        Process.runSync('chmod', <String>['0600', loosePath]);
        expect(
          await looseStore.readApiKey(SecretStoreSlots.parserApiKey),
          equals('sk-leaked'),
        );

        // 3. Overly permissive parent directory (0755) is rejected on read even
        // when the secret file itself is 0600.
        Process.runSync('chmod', <String>['0755', looseFileParent.path]);
        await expectLater(
          looseStore.readApiKey(SecretStoreSlots.parserApiKey),
          throwsA(isA<FileSystemException>()),
        );
        Process.runSync('chmod', <String>['0700', looseFileParent.path]);
        expect(
          await looseStore.readApiKey(SecretStoreSlots.parserApiKey),
          equals('sk-leaked'),
        );
      },
    );

    test(
      'corrupt backup refuses symlink .corrupt target and leaves victim untouched',
      () async {
        if (!Platform.isLinux && !Platform.isMacOS) return;
        final workDir = Directory(p.join(tempRoot.path, 'corrupt_symlink'))
          ..createSync();
        Process.runSync('chmod', <String>['0700', workDir.path]);

        final victimFile = File(p.join(workDir.path, 'victim.txt'))
          ..writeAsStringSync('victim-must-stay-intact');
        final secretPath = p.join(workDir.path, 'ai_secrets.json');
        final backupSymlinkPath = '$secretPath.corrupt';

        File(secretPath).writeAsStringSync('{corrupt json');
        Process.runSync('chmod', <String>['0600', secretPath]);
        Link(backupSymlinkPath).createSync(victimFile.path);

        final store = FileSecretStore(
          filePath: secretPath,
          environment: const <String, String>{},
        );
        await store.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-recovered');

        expect(
          await store.readApiKey(SecretStoreSlots.parserApiKey),
          equals('sk-recovered'),
        );
        expect(victimFile.existsSync(), isTrue);
        expect(
          victimFile.readAsStringSync(),
          equals('victim-must-stay-intact'),
        );
        expect(
          FileSystemEntity.typeSync(backupSymlinkPath, followLinks: false),
          equals(FileSystemEntityType.link),
        );
      },
    );

    test(
      'non-UTF-8 corrupt secret file throws StateError and recovers on write and delete',
      () async {
        if (!Platform.isLinux && !Platform.isMacOS) return;
        final secretPath = p.join(tempRoot.path, 'bad_utf8', 'ai_secrets.json');
        final store = FileSecretStore(
          filePath: secretPath,
          environment: const <String, String>{},
        );
        await store.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-initial');
        File(secretPath).writeAsBytesSync(const <int>[0xFF, 0xFE, 0x80]);

        await expectLater(
          store.readApiKey(SecretStoreSlots.parserApiKey),
          throwsA(isA<StateError>()),
        );

        await store.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-recovered');
        expect(
          await store.readApiKey(SecretStoreSlots.parserApiKey),
          equals('sk-recovered'),
        );
        final backupFile = File('$secretPath.corrupt');
        expect(backupFile.existsSync(), isTrue);
        expect(FileStat.statSync(backupFile.path).mode & 0xFFF, equals(0x180));
        backupFile.deleteSync();

        // deleteApiKey recovers without creating a new plaintext .corrupt backup.
        File(secretPath).writeAsBytesSync(const <int>[0xFF, 0xFE]);
        await store.deleteApiKey(SecretStoreSlots.parserApiKey);
        expect(await store.readApiKey(SecretStoreSlots.parserApiKey), isNull);
        expect(backupFile.existsSync(), isFalse);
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

    test(
      'resolves trusted alternate drive SystemRoot, handles case-insensitive/whitespace env, and blocks identity injection or icacls failure',
      () async {
        // 1. Trusted alternate drive SystemRoot (D:\Windows) resolves cleanly.
        final invocations = <(String, List<String>)>[];
        final secretPath = p.join(
          tempRoot.path,
          'trusted_d_root',
          'ai_secrets.json',
        );
        final parentPath = p.dirname(secretPath);
        final store = FileSecretStore(
          filePath: secretPath,
          isWindowsOverride: true,
          environment: const <String, String>{
            'SystemRoot': r'D:\Windows',
            'username': 'alice',
            'userdomain': 'ACME',
          },
          runProcess: (executable, arguments) {
            invocations.add((executable, List<String>.from(arguments)));
            final isDir = arguments.first == parentPath;
            final rights = isDir ? '(OI)(CI)(F)' : '(F)';
            return ProcessResult(
              0,
              0,
              '${arguments.first} ACME\\alice:$rights\n',
              '',
            );
          },
        );
        await store.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-d-root');
        expect(invocations, isNotEmpty);
        expect(invocations.first.$1, equals(r'D:\Windows\System32\icacls.exe'));
        expect(
          invocations.any((c) => c.$2.contains(r'ACME\alice:(OI)(CI)F')),
          isTrue,
        );

        // 2. Whitespace-only USERDOMAIN is ignored cleanly.
        final wsInvocations = <(String, List<String>)>[];
        final wsPath = p.join(tempRoot.path, 'ws_domain', 'ai_secrets.json');
        final wsParent = p.dirname(wsPath);
        final wsStore = FileSecretStore(
          filePath: wsPath,
          isWindowsOverride: true,
          environment: const <String, String>{
            'USERNAME': 'alice',
            'USERDOMAIN': '   ',
          },
          runProcess: (executable, arguments) {
            wsInvocations.add((executable, List<String>.from(arguments)));
            final isDir = arguments.first == wsParent;
            final rights = isDir ? '(OI)(CI)(F)' : '(F)';
            return ProcessResult(
              0,
              0,
              '${arguments.first} alice:$rights\n',
              '',
            );
          },
        );
        await wsStore.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-ws');
        expect(
          wsInvocations.any((c) => c.$2.contains('alice:(OI)(CI)F')),
          isTrue,
        );

        // 3. Missing USERNAME and icacls identity injection/control chars fail closed.
        const badEnvs = <Map<String, String>>[
          <String, String>{'USERDOMAIN': 'CORP'},
          <String, String>{'USERNAME': 'alice:(F)'},
          <String, String>{'USERNAME': r'corp\alice'},
          <String, String>{'USERNAME': 'alice*'},
          <String, String>{'USERNAME': 'alice\n'},
          <String, String>{'USERNAME': 'alice', 'USERDOMAIN': 'CORP:BAD'},
          <String, String>{'USERNAME': 'alice', 'USERDOMAIN': 'CORP/BAD'},
          <String, String>{'USERNAME': 'alice', 'USERDOMAIN': ' \n '},
        ];
        for (var i = 0; i < badEnvs.length; i++) {
          final badEnv = badEnvs[i];
          final badStore = FileSecretStore(
            filePath: p.join(tempRoot.path, 'bad_id_$i', 'ai_secrets.json'),
            environment: badEnv,
            isWindowsOverride: true,
            runProcess: (executable, arguments) => throw StateError(
              'icacls must not be invoked for invalid identity: $arguments',
            ),
          );
          await expectLater(
            badStore.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-nope'),
            throwsA(
              isA<FileSystemException>().having(
                (e) => e.message,
                'message',
                anyOf(contains('USERNAME'), contains('USERDOMAIN')),
              ),
            ),
            reason: 'Expected invalid Windows identity $badEnv to fail closed',
          );
        }

        // 4. Non-zero icacls exit on tmp file fails closed and cleans up tmp file.
        final failAclDir = p.join(tempRoot.path, 'fail_win_tmp_acl');
        final failAclPath = p.join(failAclDir, 'ai_secrets.json');
        final failAclStore = FileSecretStore(
          filePath: failAclPath,
          environment: const <String, String>{'USERNAME': 'bob'},
          isWindowsOverride: true,
          runProcess: (executable, arguments) {
            if (arguments.isNotEmpty &&
                arguments[0].startsWith('$failAclPath.') &&
                arguments[0].endsWith('.tmp')) {
              return ProcessResult(0, 5, '', 'Access is denied.');
            }
            return ProcessResult(
              0,
              0,
              '${arguments.first} bob:(OI)(CI)(F)\n',
              '',
            );
          },
        );
        await expectLater(
          failAclStore.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-nope'),
          throwsA(isA<FileSystemException>()),
        );
        expect(File(failAclPath).existsSync(), isFalse);
        expect(Directory(failAclDir).listSync(), isEmpty);

        // 5. Non-zero icacls /reset exit on newly created parent dir fails closed.
        final resetFailPath = p.join(
          tempRoot.path,
          'reset_fail_parent',
          'ai_secrets.json',
        );
        final resetFailStore = FileSecretStore(
          filePath: resetFailPath,
          environment: const <String, String>{'USERNAME': 'alice'},
          isWindowsOverride: true,
          runProcess: (executable, arguments) {
            if (arguments.contains('/reset')) {
              return ProcessResult(0, 5, '', 'Access is denied.');
            }
            return ProcessResult(
              0,
              0,
              '${arguments.first} alice:(OI)(CI)(F)\n',
              '',
            );
          },
        );
        await expectLater(
          resetFailStore.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-fail'),
          throwsA(isA<FileSystemException>()),
        );
        expect(File(resetFailPath).existsSync(), isFalse);
      },
    );

    test(
      'rejects broad well-known Windows principals case-insensitively',
      () async {
        const broadEnvs = <Map<String, String>>[
          <String, String>{'USERNAME': 'Everyone'},
          <String, String>{'username': 'everyone'},
          <String, String>{'USERNAME': 'Users'},
          <String, String>{'USERNAME': 'Authenticated Users'},
          <String, String>{'USERDOMAIN': 'BUILTIN', 'USERNAME': 'Users'},
          <String, String>{'USERNAME': 'World'},
          <String, String>{'USERNAME': 'Anonymous Logon'},
          <String, String>{'USERNAME': 'Administrators'},
          <String, String>{'USERNAME': 'Guests'},
          <String, String>{
            'USERDOMAIN': 'BUILTIN',
            'USERNAME': 'Administrators',
          },
          <String, String>{'USERDOMAIN': 'BUILTIN', 'USERNAME': 'Guests'},
          <String, String>{
            'USERDOMAIN': 'NT AUTHORITY',
            'USERNAME': 'Authenticated Users',
          },
        ];
        for (var i = 0; i < broadEnvs.length; i++) {
          final broadEnv = broadEnvs[i];
          final broadStore = FileSecretStore(
            filePath: p.join(tempRoot.path, 'broad_$i', 'ai_secrets.json'),
            environment: broadEnv,
            isWindowsOverride: true,
            runProcess: (executable, arguments) => throw StateError(
              'icacls must not be invoked for broad principal: $arguments',
            ),
          );
          await expectLater(
            broadStore.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-nope'),
            throwsA(
              isA<FileSystemException>().having(
                (e) => e.message,
                'message',
                contains('overly broad Windows principal'),
              ),
            ),
            reason: 'Expected broad principal $broadEnv to be rejected',
          );
        }
      },
    );

    test(
      'readApiKey fails closed on non-owner Windows ACEs, empty icacls output, or non-zero exit code',
      () async {
        final dir = Directory(p.join(tempRoot.path, 'win_read_guard'))
          ..createSync();
        final secretPath = p.join(dir.path, 'ai_secrets.json');
        File(secretPath).writeAsStringSync('{"parser_api_key":"sk-guarded"}');

        for (final badAclOutput in <String>[
          '$secretPath CORP\\alice:(F)\n'
              '                BUILTIN\\Users:(R)\n',
          '$secretPath CORP\\alice:(F)\n'
              '                Everyone:(RX)\n',
          '$secretPath CORP\\alice:(F)\n'
              '                BUILTIN\\Administrators:(F)\n',
          '$secretPath CORP\\alice:(F)\n'
              '                NT AUTHORITY\\Authenticated Users:(R)\n',
          '$secretPath CORP\\alice:(F)\n'
              '                BUILTIN\\Guests:(R)\n',
          '$secretPath CORP\\alice:(F)\n'
              '                CORP\\mallory:(R)\n',
          '',
        ]) {
          final badReadStore = FileSecretStore(
            filePath: secretPath,
            environment: const <String, String>{
              'USERDOMAIN': 'CORP',
              'USERNAME': 'alice',
            },
            isWindowsOverride: true,
            runProcess: (executable, arguments) {
              if (arguments.length == 1 && arguments[0] == dir.path) {
                return ProcessResult(
                  0,
                  0,
                  '${dir.path} CORP\\alice:(OI)(CI)(F)\n',
                  '',
                );
              }
              return ProcessResult(0, 0, badAclOutput, '');
            },
          );
          await expectLater(
            badReadStore.readApiKey(SecretStoreSlots.parserApiKey),
            throwsA(isA<FileSystemException>()),
            reason: 'Expected readApiKey to fail closed for ACL: $badAclOutput',
          );
        }

        // Non-owner ACE on parent directory fails closed.
        final badParentStore = FileSecretStore(
          filePath: secretPath,
          environment: const <String, String>{
            'USERDOMAIN': 'CORP',
            'USERNAME': 'alice',
          },
          isWindowsOverride: true,
          runProcess: (executable, arguments) {
            if (arguments.length == 1 && arguments[0] == dir.path) {
              return ProcessResult(
                0,
                0,
                '${dir.path} CORP\\alice:(OI)(CI)(F)\n'
                    '                Everyone:(RX)\n',
                '',
              );
            }
            return ProcessResult(0, 0, '$secretPath CORP\\alice:(F)\n', '');
          },
        );
        await expectLater(
          badParentStore.readApiKey(SecretStoreSlots.parserApiKey),
          throwsA(isA<FileSystemException>()),
        );

        // Non-zero icacls exit fails closed.
        final nonZeroStore = FileSecretStore(
          filePath: secretPath,
          environment: const <String, String>{
            'USERDOMAIN': 'CORP',
            'USERNAME': 'alice',
          },
          isWindowsOverride: true,
          runProcess: (executable, arguments) =>
              ProcessResult(0, 5, '', 'Access is denied.'),
        );
        await expectLater(
          nonZeroStore.readApiKey(SecretStoreSlots.parserApiKey),
          throwsA(isA<FileSystemException>()),
        );
      },
    );

    test(
      'supports SID-based *<SID> grant, rejects broad/invalid SIDs, and allows AAD/MSA same-user fallback without SID',
      () async {
        // 1. Valid SID-based grant (*<SID>) succeeds on write and read.
        const userSid = 'S-1-12-1-1234567890-123456789-987654321-1001';
        final sidInvocations = <(String, List<String>)>[];
        final sidPath = p.join(tempRoot.path, 'sid_dir', 'ai_secrets.json');
        final sidParent = p.dirname(sidPath);
        final sidStore = FileSecretStore(
          filePath: sidPath,
          environment: const <String, String>{
            'USERDOMAIN': 'DESKTOP-LOCAL',
            'USERNAME': 'alice',
          },
          isWindowsOverride: true,
          windowsUserSid: userSid,
          runProcess: (executable, arguments) {
            sidInvocations.add((executable, List<String>.from(arguments)));
            final isDir = arguments.first == sidParent;
            final rights = isDir ? '(OI)(CI)(F)' : '(F)';
            return ProcessResult(
              0,
              0,
              '${arguments.first} *$userSid:$rights\n',
              '',
            );
          },
        );
        await sidStore.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-sid-ok');
        expect(
          await sidStore.readApiKey(SecretStoreSlots.parserApiKey),
          equals('sk-sid-ok'),
        );
        expect(
          sidInvocations.any((call) => call.$2.contains('*$userSid:(OI)(CI)F')),
          isTrue,
        );
        expect(
          sidInvocations.any((call) => call.$2.contains('*$userSid:(F)')),
          isTrue,
        );

        // 2. Broad/invalid SIDs are rejected.
        const badSids = <String>[
          'S-1-1-0',
          'S-1-5-11',
          'S-1-5-32-544',
          'S-1-5-32-545',
          'not-a-sid',
        ];
        for (var i = 0; i < badSids.length; i++) {
          final badSid = badSids[i];
          final badSidStore = FileSecretStore(
            filePath: p.join(tempRoot.path, 'bad_sid_$i', 'ai_secrets.json'),
            environment: const <String, String>{'USERNAME': 'alice'},
            isWindowsOverride: true,
            windowsUserSid: badSid,
            runProcess: (executable, arguments) => throw StateError(
              'icacls must not be invoked for invalid SID: $arguments',
            ),
          );
          await expectLater(
            badSidStore.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-nope'),
            throwsA(
              isA<FileSystemException>().having(
                (e) => e.message,
                'message',
                contains('Invalid or overly broad Windows user SID'),
              ),
            ),
            reason: 'Expected invalid/broad SID $badSid to be rejected',
          );
        }

        // 3. Without authoritative SID, AAD/MSA same-user principal avoids
        // lockout while rejecting a different user under AzureAD.
        const allowedPrincipals = <String>[
          r'AzureAD\alice',
          r'MicrosoftAccount\alice',
        ];
        for (var i = 0; i < allowedPrincipals.length; i++) {
          final allowedPrincipal = allowedPrincipals[i];
          final aadPath = p.join(tempRoot.path, 'aad_$i', 'ai_secrets.json');
          final aadParent = p.dirname(aadPath);
          final aadStore = FileSecretStore(
            filePath: aadPath,
            environment: const <String, String>{
              'USERDOMAIN': 'DESKTOP-LOCAL',
              'USERNAME': 'alice',
            },
            isWindowsOverride: true,
            runProcess: (executable, arguments) {
              final isDir = arguments.first == aadParent;
              final rights = isDir ? '(OI)(CI)(F)' : '(F)';
              return ProcessResult(
                0,
                0,
                '${arguments.first} $allowedPrincipal:$rights\n',
                '',
              );
            },
          );
          await aadStore.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-aad');
          expect(
            await aadStore.readApiKey(SecretStoreSlots.parserApiKey),
            equals('sk-aad'),
          );
        }

        final otherUserPath = p.join(
          tempRoot.path,
          'aad_mallory',
          'ai_secrets.json',
        );
        File(otherUserPath)
          ..parent.createSync(recursive: true)
          ..writeAsStringSync('{"parser_api_key":"sk-secret"}');
        final otherUserStore = FileSecretStore(
          filePath: otherUserPath,
          environment: const <String, String>{
            'USERDOMAIN': 'DESKTOP-LOCAL',
            'USERNAME': 'alice',
          },
          isWindowsOverride: true,
          runProcess: (executable, arguments) => ProcessResult(
            0,
            0,
            '${arguments.first} AzureAD\\mallory:(F)\n',
            '',
          ),
        );
        await expectLater(
          otherUserStore.readApiKey(SecretStoreSlots.parserApiKey),
          throwsA(isA<FileSystemException>()),
        );
      },
    );

    test(
      'post-rename targetFile ACL failure and surviving broad parent ACE fail closed with FileSystemException without /reset',
      () async {
        // 1. Post-rename targetFile verification failure throws FileSystemException
        // and never runs /reset on targetFile.
        final badTargetPath = p.join(
          tempRoot.path,
          'bad_post_rename',
          'ai_secrets.json',
        );
        final badTargetParent = p.dirname(badTargetPath);
        final badTargetInvocations = <(String, List<String>)>[];
        final badTargetStore = FileSecretStore(
          filePath: badTargetPath,
          environment: const <String, String>{
            'USERDOMAIN': 'CORP',
            'USERNAME': 'alice',
          },
          isWindowsOverride: true,
          runProcess: (executable, arguments) {
            badTargetInvocations.add((
              executable,
              List<String>.from(arguments),
            ));
            if (arguments.length == 1 && arguments[0] == badTargetPath) {
              return ProcessResult(
                0,
                0,
                '$badTargetPath CORP\\alice:(F)\n'
                    '                Everyone:(R)\n',
                '',
              );
            }
            final isDir = arguments.first == badTargetParent;
            final rights = isDir ? '(OI)(CI)(F)' : '(F)';
            return ProcessResult(
              0,
              0,
              '${arguments.first} CORP\\alice:$rights\n',
              '',
            );
          },
        );
        await expectLater(
          badTargetStore.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-bad'),
          throwsA(isA<FileSystemException>()),
        );
        expect(
          badTargetInvocations.any(
            (call) =>
                call.$2.length >= 2 &&
                call.$2[0] == badTargetPath &&
                call.$2.contains('/reset'),
          ),
          isFalse,
        );

        // 2. Pre-existing parent dir where broad ACEs survive hardening fails
        // closed with FileSystemException and never runs /reset on parent dir.
        final existingParent = Directory(
          p.join(tempRoot.path, 'existing_broad_dir'),
        )..createSync(recursive: true);
        final survivingInvocations = <(String, List<String>)>[];
        final survivingStore = FileSecretStore(
          filePath: p.join(existingParent.path, 'ai_secrets.json'),
          environment: const <String, String>{
            'SystemRoot': r'C:\Windows',
            'USERNAME': 'alice',
          },
          isWindowsOverride: true,
          windowsUserSid: 'S-1-5-21-1000-2000-3000-1001',
          runProcess: (exe, args) {
            survivingInvocations.add((exe, List<String>.from(args)));
            if (args.length == 1 && args.first == existingParent.path) {
              return ProcessResult(
                1,
                0,
                '${existingParent.path} Everyone:(RX)\n'
                    '                  BUILTIN\\Users:(RX)\n',
                '',
              );
            }
            return ProcessResult(1, 0, 'processed 1 files', '');
          },
        );
        await expectLater(
          survivingStore.writeApiKey(
            SecretStoreSlots.parserApiKey,
            'sk-win-test',
          ),
          throwsA(isA<FileSystemException>()),
        );
        expect(
          File(p.join(existingParent.path, 'ai_secrets.json')).existsSync(),
          isFalse,
        );
        expect(existingParent.listSync(), isEmpty);
        expect(
          survivingInvocations.any(
            (call) =>
                call.$2.length >= 2 &&
                call.$2[0] == existingParent.path &&
                call.$2.contains('/remove') &&
                call.$2.contains('Everyone') &&
                call.$2.contains(r'BUILTIN\Users'),
          ),
          isTrue,
        );
        expect(
          survivingInvocations.any(
            (call) =>
                call.$2.length >= 2 &&
                call.$2[0] == existingParent.path &&
                call.$2.contains('/reset'),
          ),
          isFalse,
        );

        // 3. Subsequent writeApiKey update on already-hardened parentDir + live
        // targetFile never invokes /reset on parentDir, targetFile, or tmpFile.
        final updatePath = p.join(
          tempRoot.path,
          'win_update_no_reset',
          'ai_secrets.json',
        );
        final updateParent = p.dirname(updatePath);
        final updateInvocations = <(String, List<String>)>[];
        final updateStore = FileSecretStore(
          filePath: updatePath,
          environment: const <String, String>{
            'USERDOMAIN': 'CORP',
            'USERNAME': 'alice',
          },
          isWindowsOverride: true,
          runProcess: (executable, arguments) {
            updateInvocations.add((executable, List<String>.from(arguments)));
            final isDir = arguments.first == updateParent;
            final rights = isDir ? '(OI)(CI)(F)' : '(F)';
            return ProcessResult(
              0,
              0,
              '${arguments.first} CORP\\alice:$rights\n',
              '',
            );
          },
        );
        await updateStore.writeApiKey(
          SecretStoreSlots.parserApiKey,
          'sk-first',
        );
        updateInvocations.clear();
        await updateStore.writeApiKey(
          SecretStoreSlots.triageApiKey,
          'sk-second',
        );
        expect(
          updateInvocations.any((call) => call.$2.contains('/reset')),
          isFalse,
          reason:
              'Subsequent update must not invoke icacls /reset on already-hardened parentDir, live targetFile, or tmpFile',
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

    test(
      'Linux secret-tool passes secrets strictly via stdin (never argv) and removes stale plaintext fallback',
      () async {
        final fileFallback = InMemorySecretStore(
          environment: const <String, String>{},
        );
        await fileFallback.writeApiKey(
          SecretStoreSlots.parserApiKey,
          'sk-stale-plaintext',
        );

        final keychainMemory = <String, String>{};
        final recordedCalls =
            <({String exe, List<String> args, String? stdinPayload})>[];

        final linuxStore = OsKeychainSecretStore(
          fallback: fileFallback,
          environment: const <String, String>{
            'DBUS_SESSION_BUS_ADDRESS': 'unix:path=/run/user/1000/bus',
          },
          isLinuxOverride: true,
          isMacOSOverride: false,
          executableOverride: '/usr/bin/secret-tool',
          runProcess: (exe, args, {stdinPayload}) async {
            recordedCalls.add((
              exe: exe,
              args: List<String>.from(args),
              stdinPayload: stdinPayload,
            ));
            final slotIdx = args.indexOf('slot');
            final slot = slotIdx >= 0 ? args[slotIdx + 1] : '';
            if (args.isNotEmpty && args[0] == 'store') {
              keychainMemory[slot] = stdinPayload ?? '';
              return ProcessResult(0, 0, '', '');
            }
            if (args.isNotEmpty && args[0] == 'lookup') {
              final val = keychainMemory[slot];
              if (val == null) return ProcessResult(0, 1, '', '');
              return ProcessResult(0, 0, '$val\n', '');
            }
            if (args.isNotEmpty && args[0] == 'clear') {
              keychainMemory.remove(slot);
              return ProcessResult(0, 0, '', '');
            }
            return ProcessResult(0, 1, '', 'unsupported');
          },
        );

        await linuxStore.writeApiKey(
          SecretStoreSlots.parserApiKey,
          'sk-keychain-secret-123',
        );
        final storeCall = recordedCalls.first;
        expect(storeCall.exe, equals('/usr/bin/secret-tool'));
        expect(storeCall.stdinPayload, equals('sk-keychain-secret-123'));
        expect(
          storeCall.args.any((a) => a.contains('sk-keychain-secret-123')),
          isFalse,
        );
        expect(
          await fileFallback.readApiKey(
            SecretStoreSlots.parserApiKey,
            includeEnvFallback: false,
          ),
          isNull,
        );
        expect(
          await linuxStore.readApiKey(SecretStoreSlots.parserApiKey),
          equals('sk-keychain-secret-123'),
        );

        await linuxStore.deleteApiKey(SecretStoreSlots.parserApiKey);
        expect(
          await linuxStore.readApiKey(SecretStoreSlots.parserApiKey),
          isNull,
        );
      },
    );

    test(
      'clears stale keychain entry before fallback write, and fails closed if stale entry remains readable on write, delete, or blank write',
      () async {
        // 1. When keychain store fails, clearing stale keychain entry allows
        // safe fallback without shadowing.
        final fallback1 = InMemorySecretStore();
        String? storedInKeychain = 'sk-old-revoked';
        final clearOnFallbackStore = OsKeychainSecretStore(
          fallback: fallback1,
          environment: const <String, String>{
            'DBUS_SESSION_BUS_ADDRESS': 'unix:path=/run/user/1000/bus',
          },
          isLinuxOverride: true,
          isMacOSOverride: false,
          executableOverride: '/usr/bin/secret-tool',
          runProcess: (exe, args, {stdinPayload}) async {
            if (args.first == 'store') {
              return ProcessResult(0, 1, '', 'denied');
            }
            if (args.first == 'clear') {
              storedInKeychain = null;
              return ProcessResult(0, 0, '', '');
            }
            if (args.first == 'lookup') {
              if (storedInKeychain == null) return ProcessResult(0, 1, '', '');
              return ProcessResult(0, 0, '$storedInKeychain\n', '');
            }
            return ProcessResult(0, 1, '', '');
          },
        );
        await clearOnFallbackStore.writeApiKey(
          SecretStoreSlots.parserApiKey,
          'sk-new-rotated',
        );
        expect(storedInKeychain, isNull);
        expect(
          await clearOnFallbackStore.readApiKey(SecretStoreSlots.parserApiKey),
          equals('sk-new-rotated'),
        );

        // 2. When both store and clear fail while stale entry remains readable,
        // writeApiKey, deleteApiKey, and blank writeApiKey must all fail closed.
        final fallback2 = InMemorySecretStore();
        final stuckKeychainStore = OsKeychainSecretStore(
          fallback: fallback2,
          environment: const <String, String>{
            'DBUS_SESSION_BUS_ADDRESS': 'unix:path=/run/user/1000/bus',
          },
          isLinuxOverride: true,
          isMacOSOverride: false,
          executableOverride: '/usr/bin/secret-tool',
          runProcess: (exe, args, {stdinPayload}) async {
            if (args.first == 'store') return ProcessResult(0, 1, '', 'denied');
            if (args.first == 'clear') return ProcessResult(0, 1, '', 'denied');
            if (args.first == 'lookup') {
              return ProcessResult(0, 0, 'sk-old-stuck\n', '');
            }
            return ProcessResult(0, 1, '', '');
          },
        );
        await expectLater(
          stuckKeychainStore.writeApiKey(
            SecretStoreSlots.parserApiKey,
            'sk-new-blocked',
          ),
          throwsA(isA<FileSystemException>()),
        );
        expect(
          await fallback2.readApiKey(
            SecretStoreSlots.parserApiKey,
            includeEnvFallback: false,
          ),
          isNull,
        );
        await expectLater(
          stuckKeychainStore.deleteApiKey(SecretStoreSlots.parserApiKey),
          throwsA(isA<FileSystemException>()),
        );
        await expectLater(
          stuckKeychainStore.writeApiKey(SecretStoreSlots.parserApiKey, ''),
          throwsA(isA<FileSystemException>()),
        );
      },
    );

    test(
      'serializes mixed-outcome concurrent writeApiKey calls without clobbering fallback',
      () async {
        final fallback = InMemorySecretStore(
          environment: const <String, String>{},
        );
        final firstStoreStarted = Completer<void>();
        final firstWriteCompleter = Completer<ProcessResult>();
        var storeCallCount = 0;

        final osStore = OsKeychainSecretStore(
          fallback: fallback,
          environment: const <String, String>{
            'DBUS_SESSION_BUS_ADDRESS': 'unix:path=/run/user/1000/bus',
          },
          isLinuxOverride: true,
          isMacOSOverride: false,
          executableOverride: '/usr/bin/secret-tool',
          runProcess: (exe, args, {stdinPayload}) async {
            if (args.isNotEmpty && args.first == 'store') {
              storeCallCount++;
              if (storeCallCount == 1) {
                firstStoreStarted.complete();
                return firstWriteCompleter.future;
              }
              return ProcessResult(1, 1, '', 'transient keychain failure');
            }
            if (args.isNotEmpty && args.first == 'clear') {
              return ProcessResult(1, 0, '', '');
            }
            return ProcessResult(1, 1, '', 'not found');
          },
        );

        // Write 1 succeeds in keychain and clears fallback; write 2 fails
        // keychain and writes to fallback. Serialization must prevent write 1's
        // cleanup from clobbering write 2's fallback value.
        final w1 = osStore.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-one');
        await firstStoreStarted.future;
        final w2 = osStore.writeApiKey(SecretStoreSlots.parserApiKey, 'sk-two');
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(storeCallCount, equals(1));
        expect(
          await fallback.readApiKey(
            SecretStoreSlots.parserApiKey,
            includeEnvFallback: false,
          ),
          isNull,
        );
        firstWriteCompleter.complete(ProcessResult(1, 0, '', ''));
        await Future.wait<void>(<Future<void>>[w1, w2]);

        expect(
          await fallback.readApiKey(
            SecretStoreSlots.parserApiKey,
            includeEnvFallback: false,
          ),
          equals('sk-two'),
        );
      },
    );

    test(
      'macOS security -i encodes quotes/spaces/backslashes in lyra:v1:b64 -X hex envelope and falls back when readback fails despite exit 0',
      () async {
        // 1. Quotes, spaces, and backslashes survive verbatim via -X <hex>
        // wrapping the lyra:v1:b64:<base64url> envelope.
        const trickySecret = "sk-abc'def\"ghi\\jkl mno";
        final macFallback = InMemorySecretStore();
        final macStdinPayloads = <String>[];
        String? storedEnvelope;
        final macStore = OsKeychainSecretStore(
          fallback: macFallback,
          environment: const <String, String>{},
          isLinuxOverride: false,
          isMacOSOverride: true,
          executableOverride: '/usr/bin/security',
          runProcess: (exe, args, {stdinPayload}) async {
            if (args.isNotEmpty && args.first == '-i' && stdinPayload != null) {
              macStdinPayloads.add(stdinPayload);
              final hexToken = stdinPayload.trim().split(' -X ').last;
              final decodedBytes = <int>[
                for (var i = 0; i < hexToken.length; i += 2)
                  int.parse(hexToken.substring(i, i + 2), radix: 16),
              ];
              storedEnvelope = utf8.decode(decodedBytes);
              return ProcessResult(0, 0, '', '');
            }
            if (args.isNotEmpty && args.first == 'find-generic-password') {
              if (storedEnvelope == null) return ProcessResult(0, 44, '', '');
              return ProcessResult(0, 0, '$storedEnvelope\n', '');
            }
            return ProcessResult(0, 0, '', '');
          },
        );
        await macStore.writeApiKey(SecretStoreSlots.parserApiKey, trickySecret);
        expect(macStdinPayloads, hasLength(1));
        expect(macStdinPayloads.single, contains(' -X '));
        expect(macStdinPayloads.single, isNot(contains(' -w ')));
        expect(macStdinPayloads.single, isNot(contains(trickySecret)));
        expect(storedEnvelope, startsWith('lyra:v1:b64:'));
        expect(
          await macStore.readApiKey(SecretStoreSlots.parserApiKey),
          equals(trickySecret),
        );

        // 2. macOS security -i returning exitCode 0 with failure stderr and
        // unsuccessful readback must NOT delete fallback or treat write as persisted.
        final stderrFallback = InMemorySecretStore();
        await stderrFallback.writeApiKey(
          SecretStoreSlots.parserApiKey,
          'sk-existing-fallback',
        );
        final macStderrStore = OsKeychainSecretStore(
          fallback: stderrFallback,
          environment: const <String, String>{},
          isLinuxOverride: false,
          isMacOSOverride: true,
          executableOverride: '/usr/bin/security',
          runProcess: (exe, args, {stdinPayload}) async {
            if (args.isNotEmpty && args.first == '-i') {
              return ProcessResult(
                0,
                0,
                '',
                'security: SecKeychainItemAdd failed',
              );
            }
            if (args.isNotEmpty && args.first == 'delete-generic-password') {
              return ProcessResult(0, 44, '', '');
            }
            return ProcessResult(0, 44, '', '');
          },
        );
        await macStderrStore.writeApiKey(
          SecretStoreSlots.parserApiKey,
          'sk-new-secret',
        );
        expect(
          await stderrFallback.readApiKey(
            SecretStoreSlots.parserApiKey,
            includeEnvFallback: false,
          ),
          equals('sk-new-secret'),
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
