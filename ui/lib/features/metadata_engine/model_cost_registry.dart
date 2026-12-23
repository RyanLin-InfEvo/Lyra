// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

import 'adaptive_triage_router.dart';

double _sanitizeNonNegativeFinite(double value) {
  if (!value.isFinite || value <= 0.0) {
    return 0.0;
  }
  return value;
}

double _sanitizeNonNegativeSaturating(double value) {
  if (value.isNaN || value <= 0.0) {
    return 0.0;
  }
  if (value.isInfinite) {
    return double.maxFinite;
  }
  return value;
}

double _normalizeComparableRate(double value) {
  if (value.isNaN || value <= 0.0) {
    return 0.0;
  }
  return value;
}

double? _sanitizeUnitIntervalNullable(double? value) {
  if (value == null || !value.isFinite || value < 0.0) {
    return null;
  }
  final clamped = value.clamp(0.0, 1.0);
  return clamped == 0.0 ? 0.0 : clamped;
}

/// Pricing profile for a single LLM model used in cost-aware adaptive routing.
class ModelCostProfile {
  final String providerId;
  final String modelId;
  final String displayName;
  final double inputUsdPer1m;
  final double outputUsdPer1m;
  final bool isLocal;
  final bool isCustom;
  final bool hasKnownPricing;

  const ModelCostProfile({
    required this.providerId,
    required this.modelId,
    required this.displayName,
    this.inputUsdPer1m = 0.0,
    this.outputUsdPer1m = 0.0,
    this.isLocal = false,
    this.isCustom = false,
    this.hasKnownPricing = true,
  });

  /// Stable composite key identifying this provider + model entry.
  String get key =>
      '${ModelCostRegistry._canonicalizeProviderId(providerId)}::${modelId.trim().toLowerCase()}';

  /// Whether this profile represents a local runtime (either explicitly marked
  /// [isLocal] or belonging to a known local provider such as `ollama` or
  /// `lm_studio` / `lmStudio`).
  bool get isEffectiveLocal =>
      isLocal || ModelCostRegistry.isLocalProvider(providerId);

  /// Whether this profile has valid, known pricing (either local `$0` or a
  /// cloud model with finite non-negative rates and [hasKnownPricing] `true`).
  bool get hasEffectiveKnownPricing =>
      isEffectiveLocal ||
      (hasKnownPricing &&
          inputUsdPer1m.isFinite &&
          inputUsdPer1m >= 0.0 &&
          outputUsdPer1m.isFinite &&
          outputUsdPer1m >= 0.0);

  /// Whether this profile is a cloud model whose pricing is unknown rather than
  /// explicitly configured or local `$0`.
  bool get isPricingUnknown => !hasEffectiveKnownPricing;

  double get effectiveInputUsdPer1m =>
      isEffectiveLocal ? 0.0 : _sanitizeNonNegativeFinite(inputUsdPer1m);
  double get effectiveOutputUsdPer1m =>
      isEffectiveLocal ? 0.0 : _sanitizeNonNegativeFinite(outputUsdPer1m);

  double get _comparableInputUsdPer1m =>
      isEffectiveLocal ? 0.0 : _normalizeComparableRate(inputUsdPer1m);
  double get _comparableOutputUsdPer1m =>
      isEffectiveLocal ? 0.0 : _normalizeComparableRate(outputUsdPer1m);

  ModelCostProfile copyWith({
    String? providerId,
    String? modelId,
    String? displayName,
    double? inputUsdPer1m,
    double? outputUsdPer1m,
    bool? isLocal,
    bool? isCustom,
    bool? hasKnownPricing,
  }) {
    return ModelCostProfile(
      providerId: providerId ?? this.providerId,
      modelId: modelId ?? this.modelId,
      displayName: displayName ?? this.displayName,
      inputUsdPer1m: inputUsdPer1m ?? this.inputUsdPer1m,
      outputUsdPer1m: outputUsdPer1m ?? this.outputUsdPer1m,
      isLocal: isLocal ?? this.isLocal,
      isCustom: isCustom ?? this.isCustom,
      hasKnownPricing: hasKnownPricing ?? this.hasKnownPricing,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'providerId': providerId,
    'modelId': modelId,
    'displayName': displayName,
    'inputUsdPer1m': effectiveInputUsdPer1m,
    'outputUsdPer1m': effectiveOutputUsdPer1m,
    'isLocal': isEffectiveLocal,
    'isCustom': isCustom,
    'hasKnownPricing': hasEffectiveKnownPricing,
  };

  factory ModelCostProfile.fromJson(Map<String, dynamic> json) {
    final rawProvider = json['providerId'];
    final rawModel = json['modelId'];
    final rawDisplay = json['displayName'];
    final rawInput = json['inputUsdPer1m'];
    final rawOutput = json['outputUsdPer1m'];
    final providerId = rawProvider is String
        ? ModelCostRegistry._canonicalizeProviderId(rawProvider)
        : '';
    final modelId = rawModel is String ? rawModel.trim() : '';
    final rawDisplayTrimmed = rawDisplay is String ? rawDisplay.trim() : '';
    final displayName =
        rawDisplayTrimmed.isEmpty && providerId.isNotEmpty && modelId.isNotEmpty
        ? '$providerId — $modelId'
        : rawDisplayTrimmed;
    final isLocal =
        json['isLocal'] == true ||
        ModelCostRegistry.isLocalProvider(providerId);
    final hasValidInput = rawInput is num && rawInput.isFinite && rawInput >= 0;
    final hasValidOutput =
        rawOutput is num && rawOutput.isFinite && rawOutput >= 0;
    final parsedInput = hasValidInput
        ? _sanitizeNonNegativeFinite(rawInput.toDouble())
        : 0.0;
    final parsedOutput = hasValidOutput
        ? _sanitizeNonNegativeFinite(rawOutput.toDouble())
        : 0.0;
    final rawKnown = json['hasKnownPricing'];
    final hasKnownPricing =
        isLocal ||
        ((rawKnown == null || rawKnown == true) &&
            hasValidInput &&
            hasValidOutput);
    return ModelCostProfile(
      providerId: providerId,
      modelId: modelId,
      displayName: displayName,
      inputUsdPer1m: isLocal ? 0.0 : parsedInput,
      outputUsdPer1m: isLocal ? 0.0 : parsedOutput,
      isLocal: isLocal,
      isCustom: json['isCustom'] == true,
      hasKnownPricing: hasKnownPricing,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ModelCostProfile &&
        other.providerId == providerId &&
        other.modelId == modelId &&
        other.displayName == displayName &&
        other._comparableInputUsdPer1m == _comparableInputUsdPer1m &&
        other._comparableOutputUsdPer1m == _comparableOutputUsdPer1m &&
        other.isEffectiveLocal == isEffectiveLocal &&
        other.isCustom == isCustom &&
        other.hasEffectiveKnownPricing == hasEffectiveKnownPricing;
  }

  @override
  int get hashCode => Object.hash(
    providerId,
    modelId,
    displayName,
    _comparableInputUsdPer1m,
    _comparableOutputUsdPer1m,
    isEffectiveLocal,
    isCustom,
    hasEffectiveKnownPricing,
  );
}

/// Token budgets used to estimate per-track costs for Triage vs. Parser tiers.
class MetadataTokenBudget {
  final int triageInputTokensPerTrack;
  final int triageOutputTokensPerTrack;
  final int parserInputTokensPerTrack;
  final int parserOutputTokensPerTrack;

  const MetadataTokenBudget({
    this.triageInputTokensPerTrack = 120,
    this.triageOutputTokensPerTrack = 12,
    this.parserInputTokensPerTrack = 320,
    this.parserOutputTokensPerTrack = 140,
  });
}

/// Derived routing cost metrics for a Triage + Parser model pair.
class RoutingCostMetrics {
  /// Estimated cost per track in USD for the Triage model (`c_d`).
  final double triageCostPerTrackUsd;

  /// Estimated cost per track in USD for the Parser model (`c_p`).
  final double parserCostPerTrackUsd;

  /// Cost ratio `r = c_d / c_p` (or manual override).
  final double costRatio;

  /// Safety margin `delta` (default `0.10`).
  final double safetyMargin;

  /// Computed bypass threshold `(1 - r - delta).clamp(0.50, 0.90)` (or `0.0`
  /// when triage is disabled via `r >= 1.0` or explicit `0.0` manual override;
  /// positive manual overrides are clamped to `[0.50, 0.90]`).
  final double bypassThreshold;

  /// Whether `costRatio` came from a user-provided manual override.
  final bool usedManualCostRatio;

  /// Whether `bypassThreshold` came from a user-provided manual override.
  final bool usedManualBypassThreshold;

  /// Whether both the parser profile and any active triage profile have known
  /// pricing (local `$0` counts as known pricing).
  final bool hasKnownPricing;

  /// Convenience inverse of [hasKnownPricing] for UI/callers to avoid displaying
  /// `$0.00` as known free cost for unrecognized cloud models.
  bool get isPricingUnknown => !hasKnownPricing;

  const RoutingCostMetrics({
    required this.triageCostPerTrackUsd,
    required this.parserCostPerTrackUsd,
    required this.costRatio,
    required this.safetyMargin,
    required this.bypassThreshold,
    this.usedManualCostRatio = false,
    this.usedManualBypassThreshold = false,
    this.hasKnownPricing = true,
  });
}

/// Estimated USD cost range for processing a batch of candidate tracks.
class BatchCostEstimate {
  final int candidateTrackCount;
  final double minUsd;
  final double maxUsd;
  final RoutingCostMetrics metrics;

  const BatchCostEstimate({
    required this.candidateTrackCount,
    required this.minUsd,
    required this.maxUsd,
    required this.metrics,
  });

  bool get hasKnownPricing => metrics.hasKnownPricing;
  bool get isPricingUnknown => metrics.isPricingUnknown;
}

/// Registry of built-in and custom model pricing profiles, plus dynamic
/// cost-aware routing math (`r`, `p_bypass`, and batch cost range estimation).
///
/// Persisted via `SharedPreferences` (strictly isolated from `lyra.db` and
/// API keys).
class ModelCostRegistry {
  static const String storageKey = 'lyra.ai.model_cost_registry.v1';
  static const double minBypassThreshold = 0.50;
  static const double maxBypassThreshold = 0.90;
  static const double defaultSafetyMargin = 0.10;
  static const double defaultUnknownPricingCostRatio = 0.20;

  static const Set<String> _localProviderIds = <String>{
    'ollama',
    'lm_studio',
    'lmstudio',
    'lm-studio',
    'local',
  };

  /// Returns `true` when [providerId] identifies a local inference runtime
  /// whose per-token API cost is always `$0`.
  static bool isLocalProvider(String providerId) {
    return _localProviderIds.contains(providerId.trim().toLowerCase());
  }

  /// Infers a canonical pricing provider ID from an endpoint [baseUrl] host, or
  /// returns `null` when the host is not a recognized HTTP(S) vendor endpoint.
  static String? inferPricingProviderFromBaseUrl(String? baseUrl) {
    final trimmed = baseUrl?.trim() ?? '';
    if (trimmed.isEmpty || trimmed.startsWith('/')) return null;

    final hasScheme = trimmed.contains('://');
    if (!hasScheme &&
        RegExp(
          r'^[a-zA-Z][a-zA-Z0-9+.-]*:(?!\d+(?:[/?#]|$))',
        ).hasMatch(trimmed)) {
      return null;
    }
    final uri = Uri.tryParse(hasScheme ? trimmed : 'https://$trimmed');
    if (uri == null) return null;

    if (hasScheme) {
      final scheme = uri.scheme.toLowerCase();
      if (scheme != 'http' && scheme != 'https') {
        return null;
      }
    }

    var host = uri.host.trim().toLowerCase();
    if (host.endsWith('.')) {
      host = host.substring(0, host.length - 1);
    }
    if (host.isEmpty || host.endsWith('.') || host.contains('..')) return null;

    if (host == 'api.deepseek.com' || host.endsWith('.deepseek.com')) {
      return 'deepseek';
    }
    if (host == 'openrouter.ai' || host.endsWith('.openrouter.ai')) {
      return 'openrouter';
    }
    if (host == 'api.groq.com' || host.endsWith('.groq.com')) {
      return 'groq';
    }
    if (host == 'api.anthropic.com' || host.endsWith('.anthropic.com')) {
      return 'anthropic';
    }
    if (host == 'generativelanguage.googleapis.com') {
      return 'gemini';
    }
    if (host == 'api.openai.com' || host.endsWith('.openai.com')) {
      return 'openai';
    }
    return null;
  }

  /// Built-in reference pricing profiles for common local and cloud providers.
  static const List<ModelCostProfile> builtInProfiles = <ModelCostProfile>[
    ModelCostProfile(
      providerId: 'ollama',
      modelId: 'qwen3.5:4b',
      displayName: 'Ollama — Qwen 3.5 4B (Local)',
      inputUsdPer1m: 0.0,
      outputUsdPer1m: 0.0,
      isLocal: true,
    ),
    ModelCostProfile(
      providerId: 'ollama',
      modelId: 'qwen3.5:9b',
      displayName: 'Ollama — Qwen 3.5 9B (Local)',
      inputUsdPer1m: 0.0,
      outputUsdPer1m: 0.0,
      isLocal: true,
    ),
    ModelCostProfile(
      providerId: 'ollama',
      modelId: 'gemma4:e4b',
      displayName: 'Ollama — Gemma 4 E4B (Local)',
      inputUsdPer1m: 0.0,
      outputUsdPer1m: 0.0,
      isLocal: true,
    ),
    ModelCostProfile(
      providerId: 'lm_studio',
      modelId: 'local-model',
      displayName: 'LM Studio — Local Model',
      inputUsdPer1m: 0.0,
      outputUsdPer1m: 0.0,
      isLocal: true,
    ),
    ModelCostProfile(
      providerId: 'openai',
      modelId: 'gpt-5-nano',
      displayName: 'OpenAI — GPT-5 nano',
      inputUsdPer1m: 0.05,
      outputUsdPer1m: 0.40,
    ),
    ModelCostProfile(
      providerId: 'openai',
      modelId: 'gpt-5.4-nano',
      displayName: 'OpenAI — GPT-5.4 nano',
      inputUsdPer1m: 0.20,
      outputUsdPer1m: 1.25,
    ),
    ModelCostProfile(
      providerId: 'openai',
      modelId: 'gpt-5.4-mini',
      displayName: 'OpenAI — GPT-5.4 mini',
      inputUsdPer1m: 0.75,
      outputUsdPer1m: 4.50,
    ),
    ModelCostProfile(
      providerId: 'gemini',
      modelId: 'gemini-3.1-flash-lite',
      displayName: 'Google Gemini — 3.1 Flash-Lite',
      inputUsdPer1m: 0.25,
      outputUsdPer1m: 1.50,
    ),
    ModelCostProfile(
      providerId: 'gemini',
      modelId: 'gemini-3-flash',
      displayName: 'Google Gemini — 3 Flash',
      inputUsdPer1m: 0.50,
      outputUsdPer1m: 3.00,
    ),
    ModelCostProfile(
      providerId: 'gemini',
      modelId: 'gemini-helium',
      displayName: 'Google Gemini — Helium',
      inputUsdPer1m: 1.50,
      outputUsdPer1m: 7.50,
    ),
    ModelCostProfile(
      providerId: 'deepseek',
      modelId: 'deepseek-flash',
      displayName: 'DeepSeek — DeepSeek Flash',
      inputUsdPer1m: 0.30,
      outputUsdPer1m: 1.20,
    ),
    ModelCostProfile(
      providerId: 'deepseek',
      modelId: 'deepseek-v4-pro',
      displayName: 'DeepSeek — DeepSeek V4 Pro',
      inputUsdPer1m: 1.32,
      outputUsdPer1m: 3.96,
    ),
    ModelCostProfile(
      providerId: 'anthropic',
      modelId: 'claude-haiku-5-5',
      displayName: 'Anthropic — Claude Haiku 5.5',
      inputUsdPer1m: 0.10,
      outputUsdPer1m: 0.50,
    ),
    ModelCostProfile(
      providerId: 'openrouter',
      modelId: 'google/gemini-3.1-flash-lite',
      displayName: 'OpenRouter — Gemini 3.1 Flash-Lite',
      inputUsdPer1m: 0.25,
      outputUsdPer1m: 1.50,
    ),
    ModelCostProfile(
      providerId: 'openrouter',
      modelId: 'deepseek/deepseek-v4.1-flash',
      displayName: 'OpenRouter — DeepSeek V4.1 Flash',
      inputUsdPer1m: 0.05,
      outputUsdPer1m: 0.50,
    ),
  ];

  final Map<(String, String), ModelCostProfile> _customProfiles =
      <(String, String), ModelCostProfile>{};
  final MetadataTokenBudget tokenBudget;
  double? _manualCostRatioOverride;

  static String _canonicalizeProviderId(String providerId) {
    final normalized = providerId.trim().toLowerCase();
    if (normalized == 'lmstudio' || normalized == 'lm-studio') {
      return 'lm_studio';
    }
    return normalized;
  }

  static (String, String) _profileKeyTuple(String providerId, String modelId) =>
      (_canonicalizeProviderId(providerId), modelId.trim().toLowerCase());

  static ModelCostProfile _normalizeCustomProfile(ModelCostProfile profile) {
    final normalizedProvider = _canonicalizeProviderId(profile.providerId);
    final trimmedModel = profile.modelId.trim();
    final effectiveLocal =
        profile.isLocal || isLocalProvider(normalizedProvider);
    final trimmedDisplay = profile.displayName.trim();
    final hasValidPricing =
        effectiveLocal ||
        (profile.hasKnownPricing &&
            profile.inputUsdPer1m.isFinite &&
            profile.inputUsdPer1m >= 0.0 &&
            profile.outputUsdPer1m.isFinite &&
            profile.outputUsdPer1m >= 0.0);
    return profile.copyWith(
      providerId: normalizedProvider,
      modelId: trimmedModel,
      displayName: trimmedDisplay.isEmpty
          ? '$normalizedProvider — $trimmedModel'
          : trimmedDisplay,
      inputUsdPer1m: effectiveLocal
          ? 0.0
          : _sanitizeNonNegativeFinite(profile.inputUsdPer1m),
      outputUsdPer1m: effectiveLocal
          ? 0.0
          : _sanitizeNonNegativeFinite(profile.outputUsdPer1m),
      isLocal: effectiveLocal,
      isCustom: true,
      hasKnownPricing: hasValidPricing,
    );
  }

  ModelCostRegistry({
    Iterable<ModelCostProfile> customProfiles = const <ModelCostProfile>[],
    double? manualCostRatioOverride,
    this.tokenBudget = const MetadataTokenBudget(),
  }) : _manualCostRatioOverride = _sanitizeUnitIntervalNullable(
         manualCostRatioOverride,
       ) {
    for (final profile in customProfiles) {
      if (profile.providerId.trim().isEmpty || profile.modelId.trim().isEmpty) {
        continue;
      }
      final normalized = _normalizeCustomProfile(profile);
      _customProfiles[_profileKeyTuple(
            normalized.providerId,
            normalized.modelId,
          )] =
          normalized;
    }
  }

  /// Optional user-defined override for the cost ratio `r`.
  double? get manualCostRatioOverride => _manualCostRatioOverride;

  set manualCostRatioOverride(double? value) {
    _manualCostRatioOverride = _sanitizeUnitIntervalNullable(value);
  }

  /// Returns all effective profiles (built-in entries overlaid with any custom
  /// overrides, followed by user-added custom profiles).
  List<ModelCostProfile> get allProfiles {
    final merged = <(String, String), ModelCostProfile>{};
    for (final builtIn in builtInProfiles) {
      merged[_profileKeyTuple(builtIn.providerId, builtIn.modelId)] = builtIn;
    }
    for (final entry in _customProfiles.entries) {
      merged[entry.key] = entry.value;
    }
    return List<ModelCostProfile>.unmodifiable(merged.values);
  }

  /// Returns only user-added or user-edited custom profiles.
  List<ModelCostProfile> get customProfiles =>
      List<ModelCostProfile>.unmodifiable(_customProfiles.values);

  ModelCostProfile? _findInProvider(
    String normalizedProvider,
    String trimmedModel,
  ) {
    if (normalizedProvider.isEmpty || trimmedModel.isEmpty) return null;
    final keyTuple = (normalizedProvider, trimmedModel.toLowerCase());
    if (_customProfiles.containsKey(keyTuple)) {
      return _customProfiles[keyTuple];
    }
    for (final builtIn in builtInProfiles) {
      if (_profileKeyTuple(builtIn.providerId, builtIn.modelId) == keyTuple) {
        return builtIn;
      }
    }
    return null;
  }

  ModelCostProfile? _findCloudModelAcrossProviders(String trimmedModel) {
    // Prefer exact custom cloud profile match, then case-insensitive custom,
    // then exact built-in cloud profile, then case-insensitive built-in.
    for (final custom in _customProfiles.values) {
      if (!custom.isEffectiveLocal && custom.modelId.trim() == trimmedModel) {
        return custom;
      }
    }
    final lowerModel = trimmedModel.toLowerCase();
    for (final custom in _customProfiles.values) {
      if (!custom.isEffectiveLocal &&
          custom.modelId.trim().toLowerCase() == lowerModel) {
        return custom;
      }
    }
    for (final builtIn in builtInProfiles) {
      if (!builtIn.isEffectiveLocal && builtIn.modelId.trim() == trimmedModel) {
        return builtIn;
      }
    }
    for (final builtIn in builtInProfiles) {
      if (!builtIn.isEffectiveLocal &&
          builtIn.modelId.trim().toLowerCase() == lowerModel) {
        return builtIn;
      }
    }
    return null;
  }

  /// Looks up a profile by [providerId] and [modelId].
  ///
  /// When [pricingProviderId] or [baseUrl] is supplied for a non-local
  /// provider, vendor-specific pricing profiles (such as `deepseek`,
  /// `openrouter`, or `groq`) are resolved before falling back to [providerId].
  ///
  /// When [allowCrossProviderModelFallback] is `true` (used for
  /// `openAiCompatible` endpoints whose [baseUrl] does not match a known host),
  /// falls back to matching [modelId] across non-local profiles.
  ///
  /// For local providers (`ollama`, `lm_studio`, `lmStudio`), returns a
  /// matching registered local profile if present, or a `$0` local profile so
  /// local models are never priced using cloud rates.
  ///
  /// Returns `null` when [modelId] is empty, when no provider can be resolved
  /// for a non-local lookup, or when no profile exists for a non-local
  /// provider.
  ModelCostProfile? findProfile(
    String providerId,
    String modelId, {
    String? baseUrl,
    String? pricingProviderId,
    bool isLocal = false,
    bool allowCrossProviderModelFallback = false,
  }) {
    final normalizedProvider = _canonicalizeProviderId(providerId);
    final trimmedModel = modelId.trim();
    if (trimmedModel.isEmpty) return null;

    final explicitPricingProvider = pricingProviderId == null
        ? ''
        : _canonicalizeProviderId(pricingProviderId);
    final effectiveLocal =
        isLocal ||
        isLocalProvider(normalizedProvider) ||
        (explicitPricingProvider.isNotEmpty &&
            isLocalProvider(explicitPricingProvider));

    if (effectiveLocal) {
      final localProvider =
          (explicitPricingProvider.isNotEmpty &&
              isLocalProvider(explicitPricingProvider))
          ? explicitPricingProvider
          : (normalizedProvider.isNotEmpty ? normalizedProvider : 'local');
      final localMatch = _findInProvider(localProvider, trimmedModel);
      if (localMatch != null && localMatch.isEffectiveLocal) {
        return localMatch;
      }
      if (normalizedProvider.isNotEmpty &&
          normalizedProvider != localProvider) {
        final fallbackLocalMatch = _findInProvider(
          normalizedProvider,
          trimmedModel,
        );
        if (fallbackLocalMatch != null && fallbackLocalMatch.isEffectiveLocal) {
          return fallbackLocalMatch;
        }
      }
      // Local runtimes are always free ($0) and must never fall back to cloud
      // provider pricing tables.
      return ModelCostProfile(
        providerId: localProvider,
        modelId: trimmedModel,
        displayName: '$localProvider — $trimmedModel (Local)',
        inputUsdPer1m: 0.0,
        outputUsdPer1m: 0.0,
        isLocal: true,
        hasKnownPricing: true,
      );
    }

    final inferredProvider = inferPricingProviderFromBaseUrl(baseUrl);
    if (normalizedProvider.isEmpty &&
        explicitPricingProvider.isEmpty &&
        inferredProvider == null) {
      return null;
    }

    if (explicitPricingProvider.isNotEmpty) {
      final explicitMatch = _findInProvider(
        explicitPricingProvider,
        trimmedModel,
      );
      if (explicitMatch != null) {
        return explicitMatch;
      }
    }

    if (inferredProvider != null && inferredProvider != normalizedProvider) {
      final inferredMatch = _findInProvider(inferredProvider, trimmedModel);
      if (inferredMatch != null) {
        return inferredMatch;
      }
    }

    if (normalizedProvider.isNotEmpty) {
      final directMatch = _findInProvider(normalizedProvider, trimmedModel);
      if (directMatch != null) {
        return directMatch;
      }
    }

    if (allowCrossProviderModelFallback &&
        inferredProvider == null &&
        explicitPricingProvider.isEmpty) {
      return _findCloudModelAcrossProviders(trimmedModel);
    }

    return null;
  }

  /// Resolves a [ModelCostProfile] for an endpoint configuration, returning a
  /// fallback profile with `hasKnownPricing: false` for unrecognized cloud
  /// models rather than treating them as known `$0.00` free models.
  ModelCostProfile resolveProfileForEndpoint({
    required String providerId,
    required String modelId,
    String? baseUrl,
    String? pricingProviderId,
    bool isLocal = false,
    bool isOpenAiCompatible = false,
  }) {
    final matched = findProfile(
      providerId,
      modelId,
      baseUrl: baseUrl,
      pricingProviderId: pricingProviderId,
      isLocal: isLocal,
      allowCrossProviderModelFallback: !isLocal && isOpenAiCompatible,
    );
    if (matched != null) {
      return matched;
    }

    final normalizedProvider = _canonicalizeProviderId(providerId);
    final explicitPricingProvider = pricingProviderId == null
        ? ''
        : _canonicalizeProviderId(pricingProviderId);
    final resolvedProvider = explicitPricingProvider.isNotEmpty
        ? explicitPricingProvider
        : (inferPricingProviderFromBaseUrl(baseUrl) ?? normalizedProvider);
    final effectiveLocal =
        isLocal ||
        isLocalProvider(normalizedProvider) ||
        isLocalProvider(resolvedProvider);
    final trimmedModel = modelId.trim();
    final fallbackDisplayName = trimmedModel.isNotEmpty
        ? trimmedModel
        : (resolvedProvider.isNotEmpty
              ? '$resolvedProvider (Unknown Model)'
              : 'Unknown Model');

    return ModelCostProfile(
      providerId: resolvedProvider,
      modelId: trimmedModel,
      displayName: fallbackDisplayName,
      inputUsdPer1m: 0.0,
      outputUsdPer1m: 0.0,
      isLocal: effectiveLocal,
      hasKnownPricing: effectiveLocal,
    );
  }

  /// Adds a new custom profile or updates an existing one.
  void upsertCustomProfile(ModelCostProfile profile) {
    if (profile.providerId.trim().isEmpty || profile.modelId.trim().isEmpty) {
      throw ArgumentError('providerId and modelId must be non-empty.');
    }
    final normalized = _normalizeCustomProfile(profile);
    _customProfiles[_profileKeyTuple(
          normalized.providerId,
          normalized.modelId,
        )] =
        normalized;
  }

  /// Deletes a custom profile by [providerId] and [modelId].
  /// Returns `true` if a custom entry was removed.
  bool deleteCustomProfile(String providerId, String modelId) {
    return _customProfiles.remove(_profileKeyTuple(providerId, modelId)) !=
        null;
  }

  /// Estimates the USD cost of processing a single track with [profile] under
  /// the given token counts.
  ///
  /// Note: For profiles with `profile.isPricingUnknown == true`, callers should
  /// use [computeRoutingMetrics] (which applies conservative positive fallback
  /// per-track costs) rather than interpreting a `0.0` result as known free.
  double estimatePerTrackCostUsd(
    ModelCostProfile profile, {
    required int inputTokens,
    required int outputTokens,
  }) {
    if (profile.isEffectiveLocal) return 0.0;
    final safeInputTokens = math.max(0, inputTokens);
    final safeOutputTokens = math.max(0, outputTokens);
    if ((profile.inputUsdPer1m.isInfinite &&
            !profile.inputUsdPer1m.isNegative &&
            safeInputTokens > 0) ||
        (profile.outputUsdPer1m.isInfinite &&
            !profile.outputUsdPer1m.isNegative &&
            safeOutputTokens > 0)) {
      return double.maxFinite;
    }
    final inputCost =
        (profile.effectiveInputUsdPer1m / 1000000.0) * safeInputTokens;
    final outputCost =
        (profile.effectiveOutputUsdPer1m / 1000000.0) * safeOutputTokens;
    final total = inputCost + outputCost;
    if (total.isInfinite && !total.isNegative) {
      return double.maxFinite;
    }
    return _sanitizeNonNegativeFinite(total);
  }

  /// Computes cost ratio `r` and dynamic `bypassThreshold` for a Triage/Parser
  /// pair.
  RoutingCostMetrics computeRoutingMetrics({
    ModelCostProfile? triageProfile,
    required ModelCostProfile parserProfile,
    double safetyMargin = defaultSafetyMargin,
    double? manualCostRatioOverride,
    double? manualBypassThresholdOverride,
  }) {
    final parserPricingKnown = parserProfile.hasEffectiveKnownPricing;
    final triagePricingKnown =
        triageProfile == null || triageProfile.hasEffectiveKnownPricing;
    final hasKnownPricing = parserPricingKnown && triagePricingKnown;

    final cD = triageProfile == null
        ? 0.0
        : !triagePricingKnown
        ? AdaptiveTriageConfig.defaultEstimatedTriageCostPerTrackUsd
        : estimatePerTrackCostUsd(
            triageProfile,
            inputTokens: tokenBudget.triageInputTokensPerTrack,
            outputTokens: tokenBudget.triageOutputTokensPerTrack,
          );
    final cP = !parserPricingKnown
        ? AdaptiveTriageConfig.defaultEstimatedParserCostPerTrackUsd
        : estimatePerTrackCostUsd(
            parserProfile,
            inputTokens: tokenBudget.parserInputTokensPerTrack,
            outputTokens: tokenBudget.parserOutputTokensPerTrack,
          );

    final effectiveRatioOverride =
        _sanitizeUnitIntervalNullable(manualCostRatioOverride) ??
        _sanitizeUnitIntervalNullable(_manualCostRatioOverride);
    final bool usedManualRatio = effectiveRatioOverride != null;

    final triageIsFree =
        triageProfile == null ||
        triageProfile.isEffectiveLocal ||
        (triagePricingKnown && cD <= 0.0);

    final double r;
    if (usedManualRatio) {
      r = effectiveRatioOverride;
    } else if (parserProfile.isEffectiveLocal ||
        (parserPricingKnown && cP <= 0.0)) {
      // Guard division by zero and free local parser + unknown cloud triage:
      // if both are local/free (or triage is disabled), r = 0.0; if triage is
      // a paid cloud model (known or unknown), r = 1.0 (skip triage immediately).
      r = triageIsFree ? 0.0 : 1.0;
    } else if (!hasKnownPricing) {
      // Do not treat an unknown paid cloud parser as $0 free, and do not enable
      // negative-ROI triage when estimated triage cost >= estimated parser cost.
      if (triageIsFree) {
        r = 0.0;
      } else {
        final rawRatio = cD / cP;
        if (!rawRatio.isFinite || rawRatio >= 1.0) {
          r = 1.0;
        } else {
          r = math.max(
            defaultUnknownPricingCostRatio,
            rawRatio.clamp(0.0, 1.0),
          );
        }
      }
    } else {
      final rawRatio = cD / cP;
      r = rawRatio.isFinite ? rawRatio.clamp(0.0, 1.0) : 1.0;
    }

    final rawClampedMargin = safetyMargin.isFinite
        ? safetyMargin.clamp(0.0, 0.50)
        : defaultSafetyMargin;
    final clampedMargin = rawClampedMargin == 0.0 ? 0.0 : rawClampedMargin;
    final double? validManualThreshold;
    if (manualBypassThresholdOverride != null &&
        manualBypassThresholdOverride.isFinite &&
        manualBypassThresholdOverride >= 0.0) {
      validManualThreshold = manualBypassThresholdOverride == 0.0
          ? 0.0
          : manualBypassThresholdOverride.clamp(
              minBypassThreshold,
              maxBypassThreshold,
            );
    } else {
      validManualThreshold = null;
    }
    final bool usedManualThreshold = validManualThreshold != null;
    final double threshold =
        validManualThreshold ??
        (r >= 1.0
            ? 0.0
            : (1.0 - r - clampedMargin).clamp(
                minBypassThreshold,
                maxBypassThreshold,
              ));

    return RoutingCostMetrics(
      triageCostPerTrackUsd: cD,
      parserCostPerTrackUsd: cP,
      costRatio: r,
      safetyMargin: clampedMargin,
      bypassThreshold: threshold,
      usedManualCostRatio: usedManualRatio,
      usedManualBypassThreshold: usedManualThreshold,
      hasKnownPricing: hasKnownPricing,
    );
  }

  /// Estimates the `[minUsd, maxUsd]` cost range for [candidateTrackCount]
  /// post-Tier-0 candidate tracks under a single-pool execution model.
  ///
  /// Note: Multi-folder grouping in [AdaptiveTriageRouter] applies
  /// [minBatchSizeForTriage] and [sampleSize] independently per top-level
  /// folder, and sampling variance can cause full-triage runs to parse more
  /// than `bypassThreshold` of remaining tracks.
  BatchCostEstimate estimateBatchCostRange({
    required int candidateTrackCount,
    ModelCostProfile? triageProfile,
    required ModelCostProfile parserProfile,
    bool triageEnabled = true,
    int minBatchSizeForTriage = 30,
    int sampleSize = 50,
    double safetyMargin = defaultSafetyMargin,
    double? manualCostRatioOverride,
    double? manualBypassThresholdOverride,
  }) {
    final count = math.max(0, candidateTrackCount);
    final safeMinBatchSize = math.max(1, minBatchSizeForTriage);
    final safeSampleSize = sampleSize.clamp(1, 500);
    final metrics = computeRoutingMetrics(
      triageProfile: triageEnabled ? triageProfile : null,
      parserProfile: parserProfile,
      safetyMargin: safetyMargin,
      manualCostRatioOverride: manualCostRatioOverride,
      manualBypassThresholdOverride: manualBypassThresholdOverride,
    );

    if (count == 0) {
      return BatchCostEstimate(
        candidateTrackCount: 0,
        minUsd: 0.0,
        maxUsd: 0.0,
        metrics: metrics,
      );
    }

    final useTriage =
        triageEnabled &&
        triageProfile != null &&
        count >= safeMinBatchSize &&
        metrics.bypassThreshold > 0.0;

    if (!useTriage) {
      final directCost = _sanitizeNonNegativeSaturating(
        count * metrics.parserCostPerTrackUsd,
      );
      return BatchCostEstimate(
        candidateTrackCount: count,
        minUsd: directCost,
        maxUsd: directCost,
        metrics: metrics,
      );
    }

    final effectiveSample = math.min(safeSampleSize, count);
    // Best case (when cD <= cP): 0% dirty -> only triage cost across all tracks.
    final bestFullTriageUsd = _sanitizeNonNegativeSaturating(
      count * metrics.triageCostPerTrackUsd,
    );
    // Worst case 1: 100% dirty -> sample triaged + all tracks parsed.
    final worstBypassUsd = _sanitizeNonNegativeSaturating(
      effectiveSample * metrics.triageCostPerTrackUsd +
          count * metrics.parserCostPerTrackUsd,
    );
    // Worst case 2: right at bypassThreshold -> all triaged + threshold parsed.
    final worstFullTriageUsd = _sanitizeNonNegativeSaturating(
      count * metrics.triageCostPerTrackUsd +
          (count * metrics.bypassThreshold) * metrics.parserCostPerTrackUsd,
    );
    final minUsd = math.min(bestFullTriageUsd, worstBypassUsd);
    final maxUsd = math.max(worstBypassUsd, worstFullTriageUsd);

    return BatchCostEstimate(
      candidateTrackCount: count,
      minUsd: minUsd,
      maxUsd: maxUsd,
      metrics: metrics,
    );
  }

  /// Serializes custom profiles and manual ratio override to JSON.
  String toJsonString() {
    return json.encode(<String, dynamic>{
      'manualCostRatioOverride': _manualCostRatioOverride,
      'customProfiles': _customProfiles.values.map((e) => e.toJson()).toList(),
    });
  }

  /// Loads custom profiles and manual ratio override from JSON atomically.
  ///
  /// Throws [FormatException] without mutating existing in-memory state if the
  /// JSON syntax or field types (`manualCostRatioOverride`, `customProfiles`)
  /// are invalid.
  void loadFromJsonString(String rawJson) {
    if (rawJson.trim().isEmpty) return;
    final decoded = json.decode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException(
        'Expected JSON object for ModelCostRegistry.',
      );
    }

    final bool hasRatioKey = decoded.containsKey('manualCostRatioOverride');
    double? nextRatio;
    if (hasRatioKey) {
      final ratio = decoded['manualCostRatioOverride'];
      if (ratio == null) {
        nextRatio = null;
      } else if (ratio is num &&
          ratio.isFinite &&
          ratio >= 0.0 &&
          ratio <= 1.0) {
        nextRatio = _sanitizeUnitIntervalNullable(ratio.toDouble());
      } else {
        throw const FormatException(
          'Invalid manualCostRatioOverride value in ModelCostRegistry payload.',
        );
      }
    }

    final bool hasProfilesKey = decoded.containsKey('customProfiles');
    final nextProfiles = <(String, String), ModelCostProfile>{};
    if (hasProfilesKey) {
      final rawProfiles = decoded['customProfiles'];
      if (rawProfiles is! List) {
        throw const FormatException(
          'Invalid customProfiles value in ModelCostRegistry payload.',
        );
      }
      for (final item in rawProfiles) {
        if (item is! Map<String, dynamic>) {
          throw const FormatException(
            'Invalid customProfiles entry in ModelCostRegistry payload.',
          );
        }
        final parsed = ModelCostProfile.fromJson(item);
        if (parsed.providerId.isEmpty || parsed.modelId.isEmpty) {
          throw const FormatException(
            'Missing providerId or modelId in customProfiles entry.',
          );
        }
        final normalized = _normalizeCustomProfile(parsed);
        nextProfiles[_profileKeyTuple(
              normalized.providerId,
              normalized.modelId,
            )] =
            normalized;
      }
    }

    if (hasRatioKey) {
      _manualCostRatioOverride = nextRatio;
    }
    if (hasProfilesKey) {
      _customProfiles
        ..clear()
        ..addAll(nextProfiles);
    }
  }

  /// Persists the registry state into [SharedPreferences].
  Future<void> saveToPreferences([SharedPreferences? prefs]) async {
    final store = prefs ?? await SharedPreferences.getInstance();
    await store.setString(storageKey, toJsonString());
  }

  /// Hydrates the registry state from [SharedPreferences].
  Future<void> loadFromPreferences([SharedPreferences? prefs]) async {
    final store = prefs ?? await SharedPreferences.getInstance();
    try {
      final raw = store.get(storageKey);
      if (raw is String && raw.trim().isNotEmpty) {
        loadFromJsonString(raw);
      }
    } catch (_) {
      // Ignore corrupt preference payload; keep existing state intact.
    }
  }
}
