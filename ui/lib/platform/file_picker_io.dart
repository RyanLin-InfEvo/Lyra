// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter/foundation.dart';

typedef PickerProcessRunner =
    Future<ProcessResult> Function(String executable, List<String> arguments);

/// Opens a native desktop file dialog to select a local audio file path.
///
/// Returns `null` if the user cancels or if no native picker utility is available
/// (in which case the caller lets the user type or paste the path directly).
Future<String?> pickLocalAudioFile() async {
  final result = await pickLocalAudioFileWithStatus();
  return result.path;
}

/// Opens a native desktop file dialog and reports whether a native picker was available.
Future<({bool pickerAvailable, String? path})> pickLocalAudioFileWithStatus() {
  return pickLocalAudioFileWithRunnerDetailed(
    runner: Process.run,
    isLinux: Platform.isLinux,
    isMacOS: Platform.isMacOS,
  );
}

@visibleForTesting
Future<String?> pickLocalAudioFileWithRunner({
  required PickerProcessRunner runner,
  required bool isLinux,
  required bool isMacOS,
}) async {
  final result = await pickLocalAudioFileWithRunnerDetailed(
    runner: runner,
    isLinux: isLinux,
    isMacOS: isMacOS,
  );
  return result.path;
}

@visibleForTesting
Future<({bool pickerAvailable, String? path})>
pickLocalAudioFileWithRunnerDetailed({
  required PickerProcessRunner runner,
  required bool isLinux,
  required bool isMacOS,
}) async {
  if (isLinux) {
    // Prefer zenity (GNOME/GTK); only fall back to kdialog when zenity binary is missing.
    final zenity = await _runPicker(runner, 'zenity', const [
      '--file-selection',
      '--title=Select Audio File',
      '--file-filter=Audio files | *.flac *.wav *.mp3 *.m4a *.aac *.ogg *.opus *.dsf *.dff *.aiff *.wv',
      '--file-filter=All files | *',
    ]);
    if (zenity.invoked) {
      return (pickerAvailable: true, path: zenity.path);
    }

    final kdialog = await _runPicker(runner, 'kdialog', const [
      '--getopenfilename',
      '.',
      '*.flac *.wav *.mp3 *.m4a *.aac *.ogg *.opus *.dsf *.dff *.aiff *.wv | Audio files',
    ]);
    return (pickerAvailable: kdialog.invoked, path: kdialog.path);
  }

  if (isMacOS) {
    final res = await _runPicker(runner, 'osascript', const [
      '-e',
      'POSIX path of (choose file with prompt "Select Audio File")',
    ]);
    return (pickerAvailable: res.invoked, path: res.path);
  }

  return (pickerAvailable: false, path: null);
}

Future<({bool invoked, String? path})> _runPicker(
  PickerProcessRunner runner,
  String executable,
  List<String> args,
) async {
  try {
    final result = await runner(executable, args);
    if (result.exitCode != 0) {
      return (invoked: true, path: null);
    }
    final selected = result.stdout.toString().trim();
    return (invoked: true, path: selected.isEmpty ? null : selected);
  } on ProcessException {
    return (invoked: false, path: null);
  } catch (_) {
    return (invoked: false, path: null);
  }
}
