// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ui/platform/file_picker_io.dart';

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
  });
}
