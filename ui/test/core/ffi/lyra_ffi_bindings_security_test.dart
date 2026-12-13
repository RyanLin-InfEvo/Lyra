// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ui/core/ffi/lyra_ffi_bindings.dart';

void main() {
  group('LyraFfiBindings [H5] Shared-Library Search Order Security', () {
    final primaryLib = LyraFfiBindings.getLibraryFileNames().first;

    test(
      'customPath takes absolute precedence and returns only customPath',
      () {
        final paths = LyraFfiBindings.getSearchPaths(
          customPath: '/opt/lyra/custom/$primaryLib',
          allowDevPaths: true,
          environment: {'LYRA_CORE_LIB_PATH': '/env/ignored/$primaryLib'},
          resolvedExecutable: '/opt/lyra/bin/lyra',
          currentDirectory: '/tmp/untrusted',
        );

        expect(paths, equals(['/opt/lyra/custom/$primaryLib']));
      },
    );

    test(
      'searches LYRA_CORE_LIB_PATH and \$exeDir/lib + \$exeDir BEFORE CWD devDirs in debug/test mode',
      () {
        final paths = LyraFfiBindings.getSearchPaths(
          allowDevPaths: true,
          environment: {'LYRA_CORE_LIB_PATH': '/override/$primaryLib'},
          resolvedExecutable: '/opt/lyra/bin/lyra',
          currentDirectory: '/tmp/untrusted-cwd',
        );

        final envIdx = paths.indexOf('/override/$primaryLib');
        final exeLibIdx = paths.indexOf('/opt/lyra/bin/lib/$primaryLib');
        final exeDirIdx = paths.indexOf('/opt/lyra/bin/$primaryLib');
        final cwdIdx = paths.indexOf('/tmp/untrusted-cwd/$primaryLib');
        final cwdCoreBuildIdx = paths.indexOf(
          '/tmp/untrusted-cwd/core/build/$primaryLib',
        );
        final systemFallbackIdx = paths.indexOf(primaryLib);

        expect(envIdx, equals(0));
        expect(exeLibIdx, greaterThan(envIdx));
        expect(exeDirIdx, greaterThan(exeLibIdx));
        expect(cwdIdx, greaterThan(exeDirIdx));
        expect(cwdCoreBuildIdx, greaterThan(exeDirIdx));
        expect(systemFallbackIdx, greaterThan(cwdCoreBuildIdx));

        // Ensure bare directory paths without library filenames are never emitted
        expect(paths, isNot(contains('/opt/lyra/bin/lib')));
        expect(paths, isNot(contains('/opt/lyra/bin')));
      },
    );

    test(
      'excludes all CWD-relative devDirs and repo build traversal in release mode',
      () {
        final paths = LyraFfiBindings.getSearchPaths(
          allowDevPaths: false,
          environment: const <String, String>{},
          resolvedExecutable: '/usr/lib/lyra/lyra',
          currentDirectory: '/home/attacker/Downloads',
        );

        expect(paths, contains('/usr/lib/lyra/lib/$primaryLib'));
        expect(paths, contains('/usr/lib/lyra/$primaryLib'));
        expect(paths, contains(primaryLib));

        // No CWD-relative directory may appear in release search paths
        for (final candidate in paths) {
          expect(
            candidate,
            isNot(contains('/home/attacker/Downloads')),
            reason: 'Release bundle must never search CWD: $candidate',
          );
          expect(
            candidate,
            isNot(contains('../../../../../../core/build')),
            reason:
                'Release bundle must never traverse out to dev build tree: $candidate',
          );
        }
      },
    );

    test(
      'supports explicit LYRA_CORE_LIB_PATH override even in release mode',
      () {
        final paths = LyraFfiBindings.getSearchPaths(
          allowDevPaths: false,
          environment: {
            'LYRA_CORE_LIB_PATH': '/nix/store/abc-lyra/$primaryLib',
          },
          resolvedExecutable: '/nix/store/xyz-lyra/bin/lyra',
          currentDirectory: '/tmp/attacker',
        );

        expect(paths.first, equals('/nix/store/abc-lyra/$primaryLib'));
        expect(paths, contains('/nix/store/xyz-lyra/bin/lib/$primaryLib'));
        expect(paths, contains('/nix/store/xyz-lyra/bin/$primaryLib'));
        expect(paths.any((p) => p.contains('/tmp/attacker')), isFalse);
      },
    );

    test(
      'default invocation inside flutter test includes exeDir before current directory',
      () {
        final paths = LyraFfiBindings.getSearchPaths();
        final exeDir = File(Platform.resolvedExecutable).parent.path;
        final cwd = Directory.current.path;

        final exeLibIdx = paths.indexOf('$exeDir/lib/$primaryLib');
        final cwdIdx = paths.indexOf('$cwd/$primaryLib');

        expect(exeLibIdx, greaterThanOrEqualTo(0));
        expect(cwdIdx, greaterThan(exeLibIdx));
      },
    );

    test(
      'ignores FLUTTER_TEST and test runner executable names when isReleaseMode is true',
      () {
        for (final execPath in [
          '/usr/bin/flutter_tester',
          '/usr/bin/dart',
        ]) {
          final paths = LyraFfiBindings.getSearchPaths(
            isReleaseMode: true,
            environment: {'FLUTTER_TEST': 'true'},
            resolvedExecutable: execPath,
            currentDirectory: '/tmp/attacker',
          );

          expect(
            paths.any((p) => p.contains('/tmp/attacker')),
            isFalse,
            reason: 'Release mode must ignore CWD even for $execPath: $paths',
          );
          expect(
            paths.any((p) => p.contains('../../../../../../core/build')),
            isFalse,
            reason: 'Release mode must exclude dev build path for $execPath: $paths',
          );
        }
      },
    );
  });
}
