// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ui/platform/file_picker_io.dart';
import 'package:ui/platform/file_picker_stub.dart' as file_picker_stub;

void main() {
  group('pickLocalAudioFileWithRunner (Linux fallback semantics)', () {
    test(
      'does not launch kdialog when user cancels zenity (non-zero exit code)',
      () async {
        final invoked = <String>[];
        final result = await pickLocalAudioFileWithRunner(
          isLinux: true,
          isMacOS: false,
          runner: (exe, args) async {
            invoked.add(exe);
            return ProcessResult(0, 1, '', '');
          },
        );

        expect(result, isNull);
        expect(invoked, equals(['zenity']));
      },
    );

    test(
      'falls back to kdialog only when zenity binary is missing (ProcessException)',
      () async {
        final invoked = <String>[];
        final result = await pickLocalAudioFileWithRunner(
          isLinux: true,
          isMacOS: false,
          runner: (exe, args) async {
            invoked.add(exe);
            if (exe == 'zenity') {
              throw const ProcessException('zenity', [], 'No such file', 2);
            }
            return ProcessResult(0, 0, '/music/master.flac\n', '');
          },
        );

        expect(result, '/music/master.flac');
        expect(invoked, equals(['zenity', 'kdialog']));
      },
    );

    test(
      'pickLocalAudioFileWithRunnerDetailed distinguishes unavailable picker from user cancel',
      () async {
        final unavailable = await pickLocalAudioFileWithRunnerDetailed(
          isLinux: true,
          isMacOS: false,
          runner: (exe, args) async {
            throw ProcessException(exe, args, 'No such file', 2);
          },
        );
        expect(unavailable.pickerAvailable, isFalse);
        expect(unavailable.path, isNull);

        final canceled = await pickLocalAudioFileWithRunnerDetailed(
          isLinux: true,
          isMacOS: false,
          runner: (exe, args) async => ProcessResult(0, 1, '', ''),
        );
        expect(canceled.pickerAvailable, isTrue);
        expect(canceled.path, isNull);
      },
    );

    test(
      'pickLocalAudioFilesWithRunnerDetailed parses newline-separated paths with spaces and falls back to kdialog',
      () async {
        final zenityArgs = <List<String>>[];
        final resZenity = await pickLocalAudioFilesWithRunnerDetailed(
          isLinux: true,
          isMacOS: false,
          runner: (exe, args) async {
            zenityArgs.add(args);
            return ProcessResult(
              0,
              0,
              '/music/01 First Song.flac\n/music/02 Second Song.mp3\n/music/01 First Song.flac\n',
              '',
            );
          },
        );
        expect(resZenity.pickerAvailable, isTrue);
        expect(
          resZenity.paths,
          equals(['/music/01 First Song.flac', '/music/02 Second Song.mp3']),
        );
        expect(zenityArgs.first, contains('--multiple'));
        expect(zenityArgs.first, contains('--separator=\n'));

        final kdialogInvoked = <String>[];
        final resKdialog = await pickLocalAudioFilesWithRunnerDetailed(
          isLinux: true,
          isMacOS: false,
          runner: (exe, args) async {
            kdialogInvoked.add(exe);
            if (exe == 'zenity') {
              throw const ProcessException('zenity', [], 'missing', 2);
            }
            expect(args, contains('--separate-output'));
            return ProcessResult(0, 0, '/a/track 1.wav\n/a/track 2.flac\n', '');
          },
        );
        expect(kdialogInvoked, equals(['zenity', 'kdialog']));
        expect(resKdialog.pickerAvailable, isTrue);
        expect(resKdialog.paths, equals(['/a/track 1.wav', '/a/track 2.flac']));
      },
    );

    test(
      'pickLocalDirectoryWithRunnerDetailed supports Linux zenity/kdialog and macOS osascript',
      () async {
        final linuxRes = await pickLocalDirectoryWithRunnerDetailed(
          isLinux: true,
          isMacOS: false,
          runner: (exe, args) async {
            expect(exe, 'zenity');
            expect(args, contains('--directory'));
            return ProcessResult(0, 0, '/home/user/Music\n', '');
          },
        );
        expect(linuxRes.pickerAvailable, isTrue);
        expect(linuxRes.path, '/home/user/Music');

        final macRes = await pickLocalDirectoryWithRunnerDetailed(
          isLinux: false,
          isMacOS: true,
          runner: (exe, args) async {
            expect(exe, 'osascript');
            expect(args.join(' '), contains('choose folder'));
            return ProcessResult(0, 0, '/Users/ryan/Music\n', '');
          },
        );
        expect(macRes.pickerAvailable, isTrue);
        expect(macRes.path, '/Users/ryan/Music');
      },
    );
  });

  group('scanLocalAudioDirectory (bounded depth-4 recursion & filtering)', () {
    test(
      'respects includeSubfolders, caps recursion at 4 subfolder levels, and skips hidden/non-audio files',
      () async {
        final tempRoot = await Directory.systemTemp.createTemp(
          'lyra_scan_test_',
        );
        addTearDown(() async {
          if (await tempRoot.exists()) {
            await tempRoot.delete(recursive: true);
          }
        });

        Future<void> touch(String relPath) async {
          final f = File('${tempRoot.path}/$relPath');
          await f.parent.create(recursive: true);
          await f.writeAsBytes(const [0, 1, 2]);
        }

        await touch('root.flac');
        await touch('notes.txt');
        await touch('.hidden.flac');
        await touch('._appledouble.flac');
        await touch('.hidden_dir/inside_hidden.flac');
        await touch('d1/level1.mp3');
        await touch('d1/d2/level2.wav');
        await touch('d1/d2/d3/level3.opus');
        await touch('d1/d2/d3/d4/level4.m4a');
        await touch('d1/d2/d3/d4/d5/level5_too_deep.flac');

        // Non-recursive: only depth 0
        final flat = await scanLocalAudioDirectory(
          tempRoot.path,
          includeSubfolders: false,
        );
        expect(flat.directoryExists, isTrue);
        expect(flat.hitDepthLimit, isFalse);
        expect(flat.audioPaths.length, 1);
        expect(flat.audioPaths.single, endsWith('/root.flac'));

        // Recursive: depths 0..4 included, depth 5 skipped with hitDepthLimit == true
        final deep = await scanLocalAudioDirectory(
          tempRoot.path,
          includeSubfolders: true,
          maxSubfolderDepth: kDefaultMaxSubfolderDepth,
        );
        expect(deep.directoryExists, isTrue);
        expect(deep.hitDepthLimit, isTrue);
        expect(deep.audioPaths.length, 5);
        expect(deep.audioPaths.any((p) => p.endsWith('root.flac')), isTrue);
        expect(deep.audioPaths.any((p) => p.endsWith('level1.mp3')), isTrue);
        expect(deep.audioPaths.any((p) => p.endsWith('level2.wav')), isTrue);
        expect(deep.audioPaths.any((p) => p.endsWith('level3.opus')), isTrue);
        expect(deep.audioPaths.any((p) => p.endsWith('level4.m4a')), isTrue);
        expect(
          deep.audioPaths.any((p) => p.endsWith('level5_too_deep.flac')),
          isFalse,
        );
        expect(deep.audioPaths.any((p) => p.contains('hidden')), isFalse);

        // Missing directory
        final missing = await scanLocalAudioDirectory(
          '${tempRoot.path}/does_not_exist',
        );
        expect(missing.directoryExists, isFalse);
        expect(missing.audioPaths, isEmpty);
      },
    );

    test('file_picker_stub extension matching matches IO dotfile behavior', () {
      expect(
        file_picker_stub.isSupportedAudioFilePath('/dir/song.FLAC'),
        isTrue,
      );
      expect(file_picker_stub.isSupportedAudioFilePath('/dir/.flac'), isFalse);
      expect(file_picker_stub.isSupportedAudioFilePath('.flac'), isFalse);
      expect(file_picker_stub.isSupportedAudioFilePath('/dir/noext'), isFalse);
    });
  });
}
