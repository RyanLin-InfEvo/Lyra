// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Web / non-IO stub for desktop audio file picking.
Future<String?> pickLocalAudioFile() async => null;

/// Detailed file-picking result for Web / non-IO targets.
Future<({bool pickerAvailable, String? path})>
pickLocalAudioFileWithStatus() async => (pickerAvailable: false, path: null);
