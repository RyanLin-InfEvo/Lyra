// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

import '../../../core/bridge/lyra_bridge.dart';
import '../models/audio_device.dart';

/// Controller managing available audio output devices and active device selection.
class AudioDeviceController extends ChangeNotifier {
  final LyraBridge _bridge;

  static const List<AudioDevice> defaultInitialDevices = [
    AudioDevice(
      id: 'default',
      name: 'Default System Audio',
      isDefault: true,
      minChannels: 2,
      maxChannels: 2,
      minSampleRate: 44100,
      maxSampleRate: 48000,
    ),
    AudioDevice(
      id: 'usb-dac-01',
      name: 'USB Audio DAC (Hi-Res PCM 192kHz)',
      isDefault: false,
      minChannels: 2,
      maxChannels: 8,
      minSampleRate: 44100,
      maxSampleRate: 192000,
    ),
    AudioDevice(
      id: 'headphones-01',
      name: 'Headphones (3.5mm)',
      isDefault: false,
      minChannels: 2,
      maxChannels: 2,
      minSampleRate: 44100,
      maxSampleRate: 96000,
    ),
  ];

  final ValueChanged<String>? onDeviceChanged;

  List<AudioDevice> _devices;
  String _currentDeviceId;
  bool _isLoading = false;
  String? _errorMessage;
  bool _disposed = false;

  AudioDeviceController({
    LyraBridge? bridge,
    List<AudioDevice>? initialDevices,
    String initialDeviceId = 'default',
    bool autoLoad = true,
    this.onDeviceChanged,
  }) : _bridge = bridge ?? LyraBridge.instance,
       _devices = initialDevices ?? defaultInitialDevices,
       _currentDeviceId = initialDeviceId {
    if (autoLoad) {
      loadDevices();
    }
  }

  /// Available audio output devices.
  List<AudioDevice> get devices => List.unmodifiable(_devices);

  /// ID of the currently active audio output device.
  String get currentDeviceId => _currentDeviceId;

  /// Currently active [AudioDevice], or null if unknown.
  AudioDevice? get currentDevice {
    for (final device in _devices) {
      if (device.id == _currentDeviceId) {
        return device;
      }
    }
    if (_currentDeviceId == 'default') {
      return const AudioDevice(
        id: 'default',
        name: 'Default System Audio',
        isDefault: true,
      );
    }
    return _devices.isNotEmpty ? _devices.first : null;
  }

  /// Whether device enumeration or switching is currently in progress.
  bool get isLoading => _isLoading;

  /// Error message from the last operation, if any.
  String? get errorMessage => _errorMessage;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _safeNotifyListeners() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Enumerate output devices from the backend audio engine.
  Future<void> loadDevices() async {
    _isLoading = true;
    _errorMessage = null;
    _safeNotifyListeners();

    try {
      final response = await _bridge.listAudioDevices();
      final data = response['data'];
      if (data is Map<String, dynamic>) {
        final rawDevices = data['devices'];
        if (rawDevices is List) {
          _devices = rawDevices
              .whereType<Map>()
              .map((d) => AudioDevice.fromJson(Map<String, dynamic>.from(d)))
              .toList();
        }
        final currentId = data['current_device_id'] as String?;
        if (currentId != null && currentId.isNotEmpty) {
          _currentDeviceId = currentId;
        }
      }
      _isLoading = false;
      _safeNotifyListeners();
    } catch (e) {
      _isLoading = false;
      _errorMessage = e.toString();
      _safeNotifyListeners();
    }
  }

  /// Set the active audio output device by [deviceId].
  Future<bool> selectDevice(String deviceId) async {
    if (_currentDeviceId == deviceId) return true;

    final previousId = _currentDeviceId;
    _currentDeviceId = deviceId;
    _errorMessage = null;
    _safeNotifyListeners();

    try {
      final response = await _bridge.setAudioOutputDevice(deviceId);
      final status = response['status'];
      final data = response['data'];
      final bool success =
          status == 'success' || (data is Map && data['success'] == true);

      if (!success) {
        _currentDeviceId = previousId;
        _errorMessage =
            response['message']?.toString() ?? 'Failed to switch output device';
        _safeNotifyListeners();
        return false;
      }
      onDeviceChanged?.call(_currentDeviceId);
      return true;
    } catch (e) {
      _currentDeviceId = previousId;
      _errorMessage = e.toString();
      _safeNotifyListeners();
      return false;
    }
  }

  /// Synchronizes the active [deviceId] locally without dispatching a redundant RPC.
  ///
  /// Used for bidirectional state sync when the output device is updated from
  /// Engine Settings (`BackendSettingsController`).
  void syncCurrentDevice(String deviceId) {
    if (_disposed || deviceId.isEmpty || _currentDeviceId == deviceId) return;
    _currentDeviceId = deviceId;
    _errorMessage = null;
    _safeNotifyListeners();
  }
}
