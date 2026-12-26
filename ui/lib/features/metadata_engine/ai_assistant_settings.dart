// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'adaptive_triage_router.dart';
import 'llm_metadata_parser_service.dart';
import 'model_cost_registry.dart';
import 'secret_store.dart';

/// Persistent configuration for Lyra's Adaptive Hybrid Metadata Recognition
/// Engine. Defaults to AI disabled (Quiet Defaults).
class AiAssistantSettings {
  static const int minMaxTotalCalls = 1;
  static const int maxMaxTotalCalls = 10000;
  static const double minMaxEstimatedUsd = 0.01;
  static const double maxMaxEstimatedUsd = 1000.0;
  static const Object _nanSentinel = Object();

  final bool enabled;
  final LlmEndpointConfig parserEndpoint;
  final bool triageEnabled;
  final LlmEndpointConfig triageEndpoint;
  final bool groupByTopLevelFolder;
  final double safetyMargin;
  final double? manualCostRatioOverride;
  final double? manualBypassThresholdOverride;
  final PathContextMode pathContextMode;
  final int maxTotalCalls;
  final double maxEstimatedUsd;
  final bool inspectRequestsBeforeSend;

  const AiAssistantSettings({
    this.enabled = false,
    this.parserEndpoint = const LlmEndpointConfig(
      provider: LlmProviderType.ollama,
      baseUrl: 'http://127.0.0.1:11434/v1',
      modelId: 'qwen3.5:9b',
      secretSlot: SecretStoreSlots.parserApiKey,
    ),
    this.triageEnabled = false,
    this.triageEndpoint = const LlmEndpointConfig(
      provider: LlmProviderType.ollama,
      baseUrl: 'http://127.0.0.1:11434/v1',
      modelId: 'qwen3.5:4b',
      secretSlot: SecretStoreSlots.triageApiKey,
    ),
    this.groupByTopLevelFolder = true,
    this.safetyMargin = ModelCostRegistry.defaultSafetyMargin,
    this.manualCostRatioOverride,
    this.manualBypassThresholdOverride,
    this.pathContextMode = PathContextMode.relative,
    this.maxTotalCalls = AdaptiveTriageConfig.defaultMaxTotalCalls,
    this.maxEstimatedUsd = AdaptiveTriageConfig.defaultMaxEstimatedUsd,
    this.inspectRequestsBeforeSend = false,
  });

  AiAssistantSettings copyWith({
    bool? enabled,
    LlmEndpointConfig? parserEndpoint,
    bool? triageEnabled,
    LlmEndpointConfig? triageEndpoint,
    bool? groupByTopLevelFolder,
    double? safetyMargin,
    double? manualCostRatioOverride,
    bool clearManualCostRatioOverride = false,
    double? manualBypassThresholdOverride,
    bool clearManualBypassThresholdOverride = false,
    PathContextMode? pathContextMode,
    int? maxTotalCalls,
    double? maxEstimatedUsd,
    bool? inspectRequestsBeforeSend,
  }) {
    return AiAssistantSettings(
      enabled: enabled ?? this.enabled,
      parserEndpoint: parserEndpoint ?? this.parserEndpoint,
      triageEnabled: triageEnabled ?? this.triageEnabled,
      triageEndpoint: triageEndpoint ?? this.triageEndpoint,
      groupByTopLevelFolder:
          groupByTopLevelFolder ?? this.groupByTopLevelFolder,
      safetyMargin: safetyMargin ?? this.safetyMargin,
      manualCostRatioOverride: clearManualCostRatioOverride
          ? null
          : (manualCostRatioOverride ?? this.manualCostRatioOverride),
      manualBypassThresholdOverride: clearManualBypassThresholdOverride
          ? null
          : (manualBypassThresholdOverride ??
                this.manualBypassThresholdOverride),
      pathContextMode: pathContextMode ?? this.pathContextMode,
      maxTotalCalls: maxTotalCalls ?? this.maxTotalCalls,
      maxEstimatedUsd: maxEstimatedUsd ?? this.maxEstimatedUsd,
      inspectRequestsBeforeSend:
          inspectRequestsBeforeSend ?? this.inspectRequestsBeforeSend,
    );
  }

  static double _canonicalZero(double value) => value == 0.0 ? 0.0 : value;

  static Object _comparableDouble(double value) {
    if (value.isNaN) return _nanSentinel;
    return _canonicalZero(value);
  }

  static Object? _comparableNullableDouble(double? value) {
    if (value == null) return null;
    return _comparableDouble(value);
  }

  static double _sanitizeSafetyMargin(double value) {
    if (!value.isFinite) return ModelCostRegistry.defaultSafetyMargin;
    return _canonicalZero(value.clamp(0.0, 0.50).toDouble());
  }

  static double? _sanitizeManualCostRatioOverride(double? value) {
    if (value == null || !value.isFinite || value < 0.0) return null;
    return _canonicalZero(value.clamp(0.0, 1.0).toDouble());
  }

  static double? _sanitizeManualBypassThresholdOverride(double? value) {
    if (value == null || !value.isFinite || value < 0.0) return null;
    if (value == 0.0) return 0.0;
    return _canonicalZero(
      value
          .clamp(
            ModelCostRegistry.minBypassThreshold,
            ModelCostRegistry.maxBypassThreshold,
          )
          .toDouble(),
    );
  }

  static int _sanitizeMaxTotalCalls(int value) {
    return value.clamp(minMaxTotalCalls, maxMaxTotalCalls);
  }

  static int _sanitizeMaxTotalCallsFromJson(Object? raw) {
    if (raw is int) {
      return _sanitizeMaxTotalCalls(raw);
    }
    if (raw is double && raw.isFinite && raw == raw.truncateToDouble()) {
      return raw
          .clamp(minMaxTotalCalls.toDouble(), maxMaxTotalCalls.toDouble())
          .toInt();
    }
    return AdaptiveTriageConfig.defaultMaxTotalCalls;
  }

  static double _sanitizeMaxEstimatedUsd(double value) {
    if (!value.isFinite) return AdaptiveTriageConfig.defaultMaxEstimatedUsd;
    return _canonicalZero(
      value.clamp(minMaxEstimatedUsd, maxMaxEstimatedUsd).toDouble(),
    );
  }

  static Map<String, dynamic>? _asStringKeyedMap(Object? raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) {
      final result = <String, dynamic>{};
      for (final entry in raw.entries) {
        if (entry.key is! String) return null;
        result[entry.key as String] = entry.value;
      }
      return result;
    }
    return null;
  }

  /// Returns a copy with numeric overrides clamped and non-finite values
  /// normalized to safe defaults.
  AiAssistantSettings sanitized() {
    final safeRatio = _sanitizeManualCostRatioOverride(manualCostRatioOverride);
    final safeThreshold = _sanitizeManualBypassThresholdOverride(
      manualBypassThresholdOverride,
    );
    return copyWith(
      safetyMargin: _sanitizeSafetyMargin(safetyMargin),
      manualCostRatioOverride: safeRatio,
      clearManualCostRatioOverride: safeRatio == null,
      manualBypassThresholdOverride: safeThreshold,
      clearManualBypassThresholdOverride: safeThreshold == null,
      maxTotalCalls: _sanitizeMaxTotalCalls(maxTotalCalls),
      maxEstimatedUsd: _sanitizeMaxEstimatedUsd(maxEstimatedUsd),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'enabled': enabled,
    'parserEndpoint': parserEndpoint.toJson(),
    'triageEnabled': triageEnabled,
    'triageEndpoint': triageEndpoint.toJson(),
    'groupByTopLevelFolder': groupByTopLevelFolder,
    'safetyMargin': _sanitizeSafetyMargin(safetyMargin),
    'manualCostRatioOverride': _sanitizeManualCostRatioOverride(
      manualCostRatioOverride,
    ),
    'manualBypassThresholdOverride': _sanitizeManualBypassThresholdOverride(
      manualBypassThresholdOverride,
    ),
    'pathContextMode': pathContextMode.name,
    'maxTotalCalls': _sanitizeMaxTotalCalls(maxTotalCalls),
    'maxEstimatedUsd': _sanitizeMaxEstimatedUsd(maxEstimatedUsd),
    'inspectRequestsBeforeSend': inspectRequestsBeforeSend,
  };

  factory AiAssistantSettings.fromJson(Map<String, dynamic> json) {
    final parserJson = _asStringKeyedMap(json['parserEndpoint']);
    final triageJson = _asStringKeyedMap(json['triageEndpoint']);
    final rawEnabled = json['enabled'];
    final rawTriageEnabled = json['triageEnabled'];
    final rawGroupByFolder = json['groupByTopLevelFolder'];
    final rawSafety = json['safetyMargin'];
    final rawRatio = json['manualCostRatioOverride'];
    final rawThreshold = json['manualBypassThresholdOverride'];
    final rawPathMode = json['pathContextMode'];
    final rawMaxTotalCalls = json['maxTotalCalls'];
    final rawMaxEstimatedUsd = json['maxEstimatedUsd'];
    final rawInspectBeforeSend = json['inspectRequestsBeforeSend'];

    return AiAssistantSettings(
      enabled: rawEnabled is bool ? rawEnabled : false,
      parserEndpoint: parserJson != null
          ? LlmEndpointConfig.fromJson(
              parserJson,
              fallbackSecretSlot: SecretStoreSlots.parserApiKey,
            )
          : const AiAssistantSettings().parserEndpoint,
      triageEnabled: rawTriageEnabled is bool ? rawTriageEnabled : false,
      triageEndpoint: triageJson != null
          ? LlmEndpointConfig.fromJson(
              triageJson,
              fallbackSecretSlot: SecretStoreSlots.triageApiKey,
            )
          : const AiAssistantSettings().triageEndpoint,
      groupByTopLevelFolder: rawGroupByFolder is bool ? rawGroupByFolder : true,
      safetyMargin: rawSafety is num
          ? _sanitizeSafetyMargin(rawSafety.toDouble())
          : ModelCostRegistry.defaultSafetyMargin,
      manualCostRatioOverride: rawRatio is num
          ? _sanitizeManualCostRatioOverride(rawRatio.toDouble())
          : null,
      manualBypassThresholdOverride: rawThreshold is num
          ? _sanitizeManualBypassThresholdOverride(rawThreshold.toDouble())
          : null,
      pathContextMode: PathContextMode.fromName(
        rawPathMode is String ? rawPathMode : null,
      ),
      maxTotalCalls: _sanitizeMaxTotalCallsFromJson(rawMaxTotalCalls),
      maxEstimatedUsd: rawMaxEstimatedUsd is num
          ? _sanitizeMaxEstimatedUsd(rawMaxEstimatedUsd.toDouble())
          : AdaptiveTriageConfig.defaultMaxEstimatedUsd,
      inspectRequestsBeforeSend: rawInspectBeforeSend is bool
          ? rawInspectBeforeSend
          : false,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AiAssistantSettings &&
        other.enabled == enabled &&
        other.parserEndpoint == parserEndpoint &&
        other.triageEnabled == triageEnabled &&
        other.triageEndpoint == triageEndpoint &&
        other.groupByTopLevelFolder == groupByTopLevelFolder &&
        _comparableDouble(other.safetyMargin) ==
            _comparableDouble(safetyMargin) &&
        _comparableNullableDouble(other.manualCostRatioOverride) ==
            _comparableNullableDouble(manualCostRatioOverride) &&
        _comparableNullableDouble(other.manualBypassThresholdOverride) ==
            _comparableNullableDouble(manualBypassThresholdOverride) &&
        other.pathContextMode == pathContextMode &&
        other.maxTotalCalls == maxTotalCalls &&
        _comparableDouble(other.maxEstimatedUsd) ==
            _comparableDouble(maxEstimatedUsd) &&
        other.inspectRequestsBeforeSend == inspectRequestsBeforeSend;
  }

  @override
  int get hashCode => Object.hash(
    enabled,
    parserEndpoint,
    triageEnabled,
    triageEndpoint,
    groupByTopLevelFolder,
    _comparableDouble(safetyMargin),
    _comparableNullableDouble(manualCostRatioOverride),
    _comparableNullableDouble(manualBypassThresholdOverride),
    pathContextMode,
    maxTotalCalls,
    _comparableDouble(maxEstimatedUsd),
    inspectRequestsBeforeSend,
  );
}

/// Shared controller coordinating [AiAssistantSettings], [ModelCostRegistry],
/// [SecretStore], and connection testing for SettingsView and MetadataParserView.
class AiAssistantSettingsController extends ChangeNotifier {
  static const String storageKey = 'lyra.ai.assistant_settings.v1';

  AiAssistantSettings _settings;
  final ModelCostRegistry costRegistry;
  final SecretStore secretStore;
  final LlmMetadataParserService _parserService;
  final bool _ownsParserService;
  final bool _persistToSharedPreferences;

  bool _isLoaded = false;
  bool _isDisposed = false;
  int _mutationEpoch = 0;
  final Map<String, Future<void>> _pendingWrites = <String, Future<void>>{};
  Future<void>? _pendingPersistence;

  AiAssistantSettingsController({
    AiAssistantSettings? initialSettings,
    ModelCostRegistry? costRegistry,
    SecretStore? secretStore,
    LlmMetadataParserService? parserService,
    bool persistToSharedPreferences = true,
  }) : _settings = (initialSettings ?? const AiAssistantSettings()).sanitized(),
       costRegistry = costRegistry ?? ModelCostRegistry(),
       secretStore = secretStore ?? createPlatformSecretStore(),
       _parserService = parserService ?? LlmMetadataParserService(),
       _ownsParserService = parserService == null,
       _persistToSharedPreferences = persistToSharedPreferences {
    if (initialSettings != null) {
      this.costRegistry.manualCostRatioOverride =
          _settings.manualCostRatioOverride;
    } else if (this.costRegistry.manualCostRatioOverride != null) {
      _settings = _settings
          .copyWith(
            manualCostRatioOverride: this.costRegistry.manualCostRatioOverride,
          )
          .sanitized();
    }
  }

  AiAssistantSettings get settings => _settings;
  bool get isLoaded => _isLoaded;
  bool get isDisposed => _isDisposed;

  void _safeNotifyListeners() {
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  static String _canonicalizeProviderId(String providerId) {
    final normalized = providerId.trim().toLowerCase();
    if (normalized == 'lmstudio' || normalized == 'lm-studio') {
      return 'lm_studio';
    }
    return normalized;
  }

  Future<void> _enqueuePersistence(Future<void> Function() task) {
    final previous = _pendingPersistence;
    Future<void> run() async {
      if (previous != null) {
        await previous;
      }
      await task();
    }

    final current = run();
    final tracked = current.then<void>((_) {}, onError: (Object _) {});
    _pendingPersistence = tracked;
    tracked.whenComplete(() {
      if (identical(_pendingPersistence, tracked)) {
        _pendingPersistence = null;
      }
    });
    return current;
  }

  /// Resolves the active [ModelCostProfile] for the Parser slot.
  ModelCostProfile get activeParserProfile {
    final endpoint = _settings.parserEndpoint;
    return costRegistry.resolveProfileForEndpoint(
      providerId: endpoint.provider.id,
      modelId: endpoint.modelId,
      baseUrl: endpoint.baseUrl,
      pricingProviderId: endpoint.pricingProviderId,
      isLocal: endpoint.provider.isLocal,
      isOpenAiCompatible: endpoint.provider == LlmProviderType.openAiCompatible,
    );
  }

  /// Resolves the active [ModelCostProfile] for the Triage slot, or `null`
  /// when Triage is disabled.
  ModelCostProfile? get activeTriageProfile {
    if (!_settings.triageEnabled) return null;
    final endpoint = _settings.triageEndpoint;
    return costRegistry.resolveProfileForEndpoint(
      providerId: endpoint.provider.id,
      modelId: endpoint.modelId,
      baseUrl: endpoint.baseUrl,
      pricingProviderId: endpoint.pricingProviderId,
      isLocal: endpoint.provider.isLocal,
      isOpenAiCompatible: endpoint.provider == LlmProviderType.openAiCompatible,
    );
  }

  /// Live cost-ratio and auto-bypass threshold metrics for UI preview.
  RoutingCostMetrics get currentRoutingMetrics {
    return costRegistry.computeRoutingMetrics(
      triageProfile: activeTriageProfile,
      parserProfile: activeParserProfile,
      safetyMargin: _settings.safetyMargin,
      manualCostRatioOverride: _settings.manualCostRatioOverride,
      manualBypassThresholdOverride: _settings.manualBypassThresholdOverride,
    );
  }

  /// Hydrates settings and cost registry from [SharedPreferences].
  Future<void> load([SharedPreferences? prefs]) async {
    final loadEpoch = _mutationEpoch;
    if (_persistToSharedPreferences || prefs != null) {
      while (_pendingPersistence != null) {
        final pending = _pendingPersistence!;
        await pending;
        if (_isDisposed) return;
        if (_mutationEpoch != loadEpoch) break;
        if (identical(_pendingPersistence, pending)) {
          break;
        }
      }
      if (_isDisposed) return;
      if (_mutationEpoch == loadEpoch) {
        SharedPreferences? store;
        try {
          store = prefs ?? await SharedPreferences.getInstance();
        } catch (_) {
          // Keep defaults on storage failure.
        }
        if (_isDisposed) return;
        if (store != null && _mutationEpoch == loadEpoch) {
          var loadedSettings = false;
          try {
            final raw = store.get(storageKey);
            if (raw is String && raw.trim().isNotEmpty) {
              final decoded = json.decode(raw);
              final decodedMap = AiAssistantSettings._asStringKeyedMap(decoded);
              if (decodedMap != null) {
                _settings = AiAssistantSettings.fromJson(decodedMap);
                loadedSettings = true;
              }
            }
          } catch (_) {
            // Keep default settings on corrupt settings JSON; still load costRegistry below.
          }
          try {
            final rawRegistry = store.get(ModelCostRegistry.storageKey);
            if (rawRegistry is String && rawRegistry.trim().isNotEmpty) {
              costRegistry.loadFromJsonString(rawRegistry);
            }
          } catch (_) {
            // Keep default cost registry on storage failure or corrupt JSON.
          }
          if (loadedSettings) {
            // Reconcile manualCostRatioOverride with loaded settings as source of truth.
            costRegistry.manualCostRatioOverride =
                _settings.manualCostRatioOverride;
          } else if (costRegistry.manualCostRatioOverride != null) {
            // Settings payload was missing or corrupt; preserve registry override.
            _settings = _settings
                .copyWith(
                  manualCostRatioOverride: costRegistry.manualCostRatioOverride,
                )
                .sanitized();
          }
        }
      }
    }
    if (_isDisposed) return;
    _isLoaded = true;
    _safeNotifyListeners();
  }

  Future<void> updateSettings(
    AiAssistantSettings next, {
    SharedPreferences? prefs,
  }) async {
    if (_isDisposed) return;
    _mutationEpoch++;
    final sanitizedNext = next.sanitized();
    _settings = sanitizedNext;
    costRegistry.manualCostRatioOverride =
        sanitizedNext.manualCostRatioOverride;
    _safeNotifyListeners();
    if (_persistToSharedPreferences || prefs != null) {
      await _enqueuePersistence(() async {
        try {
          final store = prefs ?? await SharedPreferences.getInstance();
          await store.setString(storageKey, json.encode(_settings.toJson()));
          await costRegistry.saveToPreferences(store);
        } catch (_) {
          // Ignore persistence errors in sandboxed/test environments.
        }
      });
    }
  }

  Future<void> upsertCustomModel(
    ModelCostProfile profile, {
    String? previousProviderId,
    String? previousModelId,
    SharedPreferences? prefs,
  }) async {
    if (_isDisposed) return;
    // Validate and upsert first so invalid replacement profiles never delete
    // an existing custom entry before throwing ArgumentError.
    costRegistry.upsertCustomProfile(profile);
    _mutationEpoch++;
    if (previousProviderId != null && previousModelId != null) {
      final prevProvider = _canonicalizeProviderId(previousProviderId);
      final nextProvider = _canonicalizeProviderId(profile.providerId);
      final prevModel = previousModelId.trim().toLowerCase();
      final nextModel = profile.modelId.trim().toLowerCase();
      if (prevProvider != nextProvider || prevModel != nextModel) {
        costRegistry.deleteCustomProfile(previousProviderId, previousModelId);
      }
    }
    _safeNotifyListeners();
    if (_persistToSharedPreferences || prefs != null) {
      await _enqueuePersistence(() async {
        try {
          await costRegistry.saveToPreferences(prefs);
        } catch (_) {}
      });
    }
  }

  Future<void> deleteCustomModel(
    String providerId,
    String modelId, {
    SharedPreferences? prefs,
  }) async {
    if (_isDisposed) return;
    _mutationEpoch++;
    costRegistry.deleteCustomProfile(providerId, modelId);
    _safeNotifyListeners();
    if (_persistToSharedPreferences || prefs != null) {
      await _enqueuePersistence(() async {
        try {
          await costRegistry.saveToPreferences(prefs);
        } catch (_) {}
      });
    }
  }

  Future<String?> readApiKey(
    String slot, {
    bool includeEnvFallback = true,
  }) async {
    validateSecretStoreSlot(slot);
    while (true) {
      final pending = _pendingWrites[slot];
      if (pending == null) break;
      await pending;
      if (identical(_pendingWrites[slot], pending)) {
        break;
      }
    }
    return secretStore.readApiKey(slot, includeEnvFallback: includeEnvFallback);
  }

  Future<void> writeApiKey(String slot, String? key) {
    try {
      validateSecretStoreSlot(slot);
    } on Object catch (error, stackTrace) {
      return Future<void>.error(error, stackTrace);
    }
    final previous = _pendingWrites[slot];
    Future<void> runWrite() async {
      if (previous != null) {
        await previous;
      }
      await secretStore.writeApiKey(slot, key);
      _safeNotifyListeners();
    }

    final current = runWrite();
    final tracked = current.then<void>((_) {}, onError: (Object _) {});
    _pendingWrites[slot] = tracked;
    tracked.whenComplete(() {
      if (identical(_pendingWrites[slot], tracked)) {
        _pendingWrites.remove(slot);
      }
    });
    return current;
  }

  Future<void> deleteApiKey(String slot) => writeApiKey(slot, null);

  Future<ConnectionTestResult> _testEndpointConnection(
    LlmEndpointConfig endpoint,
    String roleLabel,
  ) async {
    if (_isDisposed) {
      return const ConnectionTestResult(
        ok: false,
        message:
            'Connection test cancelled because settings controller was disposed.',
      );
    }
    final String? apiKey;
    if (endpoint.provider.isLocal) {
      apiKey = null;
    } else {
      try {
        apiKey = await readApiKey(endpoint.secretSlot);
      } catch (_) {
        return ConnectionTestResult(
          ok: false,
          message:
              'Unable to read $roleLabel API key from local secret storage. Check file permissions or storage integrity.',
        );
      }
    }
    if (_isDisposed) {
      return const ConnectionTestResult(
        ok: false,
        message:
            'Connection test cancelled because settings controller was disposed.',
      );
    }
    return _parserService.testConnection(endpoint, apiKey: apiKey);
  }

  Future<ConnectionTestResult> testParserConnection() {
    return _testEndpointConnection(_settings.parserEndpoint, 'Parser');
  }

  Future<ConnectionTestResult> testTriageConnection() {
    return _testEndpointConnection(_settings.triageEndpoint, 'Triage');
  }

  @override
  void dispose() {
    _isDisposed = true;
    if (_ownsParserService) {
      _parserService.dispose();
    }
    super.dispose();
  }
}
