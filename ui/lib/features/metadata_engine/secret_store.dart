// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'secret_store_stub.dart'
    if (dart.library.io) 'secret_store_io.dart'
    as impl;

/// Standard secret storage slots for the AI metadata engine.
class SecretStoreSlots {
  SecretStoreSlots._();

  static const String parserApiKey = 'parser_api_key';
  static const String triageApiKey = 'triage_api_key';
}

/// Environment variable name supported as a secondary fallback/override for
/// LLM API keys when no slot-specific secret is stored.
const String kLyraLlmApiKeyEnvVar = 'LYRA_LLM_API_KEY';

final RegExp _validSecretStoreSlotRegex = RegExp(
  r'^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$',
);

/// Validates [slot] against the cross-platform secret slot contract
/// (`^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$`), throwing [ArgumentError] on invalid
/// values (including leading `-` CLI flags or `.`/`..`).
String validateSecretStoreSlot(String slot) {
  if (!_validSecretStoreSlotRegex.hasMatch(slot)) {
    throw ArgumentError.value(
      slot,
      'slot',
      'Secret store slot must match ^[A-Za-z0-9][A-Za-z0-9._-]{0,63}\$.',
    );
  }
  return slot;
}

/// Looks up [kLyraLlmApiKeyEnvVar] in [environment] with exact-case preference
/// and blank-entry skipping when [caseInsensitive] is `true`.
String? lookupEnvApiKey(
  Map<String, String> environment, {
  required bool caseInsensitive,
}) {
  final exact = environment[kLyraLlmApiKeyEnvVar]?.trim();
  if (exact != null && exact.isNotEmpty) {
    return exact;
  }
  if (!caseInsensitive) {
    return null;
  }
  final targetLower = kLyraLlmApiKeyEnvVar.toLowerCase();
  for (final entry in environment.entries) {
    if (entry.key.toLowerCase() == targetLower) {
      final trimmed = entry.value.trim();
      if (trimmed.isNotEmpty) {
        return trimmed;
      }
    }
  }
  return null;
}

/// Isolated credential store for AI provider API keys.
///
/// API keys are strictly isolated from `lyra.db` and `shared_preferences`,
/// never logged, and stored with `0600` POSIX permissions on desktop platforms.
abstract class SecretStore {
  /// Reads the stored API key for [slot], or `null` if none is configured.
  ///
  /// When [includeEnvFallback] is `false`, only persisted/stored keys are
  /// returned and `LYRA_LLM_API_KEY` is NOT consulted (preventing UI hydration
  /// from copying an environment secret to disk).
  Future<String?> readApiKey(String slot, {bool includeEnvFallback = true});

  /// Stores [key] for [slot]. Passing `null` or a blank string deletes [slot].
  Future<void> writeApiKey(String slot, String? key);

  /// Deletes any stored API key for [slot].
  Future<void> deleteApiKey(String slot);
}

/// Safe in-memory [SecretStore] used on Web (no disk persistence) and in tests.
class InMemorySecretStore implements SecretStore {
  final Map<String, String> _keys = <String, String>{};
  final Map<String, String> _environment;
  final bool _caseInsensitiveEnv;

  InMemorySecretStore({
    Map<String, String>? initialKeys,
    Map<String, String>? environment,
    bool caseInsensitiveEnv = false,
  }) : _environment = environment == null
           ? const <String, String>{}
           : Map<String, String>.unmodifiable(environment),
       _caseInsensitiveEnv = caseInsensitiveEnv {
    if (initialKeys != null) {
      for (final entry in initialKeys.entries) {
        final validSlot = validateSecretStoreSlot(entry.key);
        final trimmed = entry.value.trim();
        if (trimmed.isNotEmpty) {
          _keys[validSlot] = trimmed;
        }
      }
    }
  }

  @override
  Future<String?> readApiKey(
    String slot, {
    bool includeEnvFallback = true,
  }) async {
    final validSlot = validateSecretStoreSlot(slot);
    final stored = _keys[validSlot];
    if (stored != null && stored.isNotEmpty) {
      return stored;
    }
    if (includeEnvFallback) {
      return lookupEnvApiKey(
        _environment,
        caseInsensitive: _caseInsensitiveEnv,
      );
    }
    return null;
  }

  @override
  Future<void> writeApiKey(String slot, String? key) async {
    final validSlot = validateSecretStoreSlot(slot);
    final trimmed = key?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      _keys.remove(validSlot);
      return;
    }
    _keys[validSlot] = trimmed;
  }

  @override
  Future<void> deleteApiKey(String slot) async {
    final validSlot = validateSecretStoreSlot(slot);
    _keys.remove(validSlot);
  }
}

/// Creates the platform-appropriate [SecretStore].
///
/// On desktop/IO platforms, persists keys to an isolated `0600` JSON file under
/// the XDG config/app-data directory (falling back to [InMemorySecretStore] if
/// no safe absolute config directory can be resolved). On Web, returns an
/// in-memory store (ignoring [overrideFilePath]).
SecretStore createPlatformSecretStore({
  String? overrideFilePath,
  Map<String, String>? environmentOverride,
}) {
  return impl.createPlatformSecretStoreImpl(
    overrideFilePath: overrideFilePath,
    environmentOverride: environmentOverride,
  );
}
