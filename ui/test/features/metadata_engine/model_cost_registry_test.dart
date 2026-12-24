// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui/features/metadata_engine/adaptive_triage_router.dart';
import 'package:ui/features/metadata_engine/deterministic_metadata_gate.dart';
import 'package:ui/features/metadata_engine/model_cost_registry.dart';

List<MetadataProbeItem> _makeItems(int count, {String folder = 'import_set'}) {
  return List<MetadataProbeItem>.generate(
    count,
    (i) => MetadataProbeItem(
      itemId: '${folder}_item_$i',
      sourcePath: '/import/$folder/track_$i.flac',
      relativePath: '$folder/track_$i.flac',
      rawArtist: 'Artist $i',
      rawTitle: 'Title $i',
    ),
  );
}

void main() {
  group('ModelCostProfile', () {
    test(
      'computes key, local status, pricing unknown status, and effective rates',
      () {
        const localByProvider = ModelCostProfile(
          providerId: ' Ollama ',
          modelId: ' Qwen2.5:7B ',
          displayName: 'Local Qwen',
          inputUsdPer1m: 9.99,
          outputUsdPer1m: 19.99,
          isLocal: false,
          hasKnownPricing: false,
        );

        expect(localByProvider.key, equals('ollama::qwen2.5:7b'));
        expect(localByProvider.isEffectiveLocal, isTrue);
        expect(localByProvider.isPricingUnknown, isFalse);
        expect(localByProvider.effectiveInputUsdPer1m, equals(0.0));
        expect(localByProvider.effectiveOutputUsdPer1m, equals(0.0));

        const unknownCloud = ModelCostProfile(
          providerId: 'openai',
          modelId: 'mystery-model',
          displayName: 'Mystery',
          hasKnownPricing: false,
        );
        expect(unknownCloud.isEffectiveLocal, isFalse);
        expect(unknownCloud.isPricingUnknown, isTrue);
      },
    );

    test(
      'equality and hashCode are reflexive on NaN and align with effective local semantics',
      () {
        const nanProfile = ModelCostProfile(
          providerId: 'openai',
          modelId: 'm',
          displayName: 'd',
          inputUsdPer1m: double.nan,
          outputUsdPer1m: double.nan,
        );
        expect(nanProfile == nanProfile, isTrue);
        expect(nanProfile.hashCode, equals(nanProfile.hashCode));

        const localImplicit = ModelCostProfile(
          providerId: 'ollama',
          modelId: 'qwen2.5:7b',
          displayName: 'Local',
          inputUsdPer1m: 5.0,
          isLocal: false,
          hasKnownPricing: false,
        );
        const localExplicit = ModelCostProfile(
          providerId: 'ollama',
          modelId: 'qwen2.5:7b',
          displayName: 'Local',
          inputUsdPer1m: 0.0,
          isLocal: true,
          hasKnownPricing: true,
        );
        expect(localImplicit, equals(localExplicit));
        expect(localImplicit.hashCode, equals(localExplicit.hashCode));
        expect(localImplicit.toJson(), equals(localExplicit.toJson()));
      },
    );

    test(
      'fromJson normalizes providerId and fails closed on corrupt or negative cloud pricing',
      () {
        final parsed = ModelCostProfile.fromJson(<String, dynamic>{
          'providerId': ' OpenAI ',
          'modelId': ' gpt-4o ',
          'displayName': '  ',
          'inputUsdPer1m': 2.5,
          'outputUsdPer1m': 10.0,
          'isCustom': true,
        });
        expect(parsed.providerId, equals('openai'));
        expect(parsed.modelId, equals('gpt-4o'));
        expect(parsed.displayName, equals('openai — gpt-4o'));
        expect(parsed.hasKnownPricing, isTrue);

        // Negative, missing, or non-numeric cloud costs must NOT become known $0.00.
        for (final badPayload in <Map<String, dynamic>>[
          <String, dynamic>{
            'providerId': 'openai',
            'modelId': 'neg',
            'inputUsdPer1m': -1.5,
            'outputUsdPer1m': 2.0,
          },
          <String, dynamic>{
            'providerId': 'openai',
            'modelId': 'str',
            'inputUsdPer1m': 'abc',
            'outputUsdPer1m': 2.0,
          },
          <String, dynamic>{
            'providerId': 'openai',
            'modelId': 'missing',
            'outputUsdPer1m': 2.0,
          },
        ]) {
          final bad = ModelCostProfile.fromJson(badPayload);
          expect(bad.isEffectiveLocal, isFalse);
          expect(bad.hasKnownPricing, isFalse);
          expect(bad.isPricingUnknown, isTrue);
        }
      },
    );
  });

  group('ModelCostRegistry URL inference & profile resolution', () {
    test(
      'inferPricingProviderFromBaseUrl handles schemes, scheme-less URLs, trailing dots, and rejects non-HTTP',
      () {
        expect(
          ModelCostRegistry.inferPricingProviderFromBaseUrl(
            'https://api.deepseek.com/v1',
          ),
          equals('deepseek'),
        );
        expect(
          ModelCostRegistry.inferPricingProviderFromBaseUrl(
            'https://openrouter.ai/api/v1',
          ),
          equals('openrouter'),
        );
        expect(
          ModelCostRegistry.inferPricingProviderFromBaseUrl(
            'https://api.groq.com/openai/v1',
          ),
          equals('groq'),
        );
        expect(
          ModelCostRegistry.inferPricingProviderFromBaseUrl(
            'https://api.anthropic.com/v1',
          ),
          equals('anthropic'),
        );
        expect(
          ModelCostRegistry.inferPricingProviderFromBaseUrl(
            'https://generativelanguage.googleapis.com/v1beta',
          ),
          equals('gemini'),
        );
        expect(
          ModelCostRegistry.inferPricingProviderFromBaseUrl(
            'https://api.openai.com/v1',
          ),
          equals('openai'),
        );

        // Scheme-less and trailing-dot FQDN support.
        expect(
          ModelCostRegistry.inferPricingProviderFromBaseUrl(
            'api.openai.com/v1',
          ),
          equals('openai'),
        );
        expect(
          ModelCostRegistry.inferPricingProviderFromBaseUrl(
            'https://api.openai.com./v1',
          ),
          equals('openai'),
        );

        // Spoofed suffixes and non-HTTP schemes are rejected.
        expect(
          ModelCostRegistry.inferPricingProviderFromBaseUrl(
            'https://evil-deepseek.com/v1',
          ),
          isNull,
        );
        expect(
          ModelCostRegistry.inferPricingProviderFromBaseUrl(
            'ftp://api.openai.com/v1',
          ),
          isNull,
        );
        expect(
          ModelCostRegistry.inferPricingProviderFromBaseUrl('/relative/path'),
          isNull,
        );
        expect(
          ModelCostRegistry.inferPricingProviderFromBaseUrl(
            'http://localhost:11434/v1',
          ),
          isNull,
        );
      },
    );

    test(
      'findProfile and resolveProfileForEndpoint stay consistent across pricingProviderId, baseUrl, local, and empty providerId',
      () {
        final registry = ModelCostRegistry();

        // Explicit local pricingProviderId must never fall through to cloud pricing.
        final localOverride = registry.resolveProfileForEndpoint(
          providerId: 'openai',
          modelId: 'gpt-5.4-mini',
          pricingProviderId: 'ollama',
          isLocal: false,
        );
        expect(localOverride.isEffectiveLocal, isTrue);
        expect(localOverride.effectiveInputUsdPer1m, equals(0.0));
        expect(localOverride.hasKnownPricing, isTrue);

        // Empty providerId with explicit pricingProviderId or known baseUrl still resolves.
        final viaPricingProvider = registry.findProfile(
          '',
          'gpt-5.4-mini',
          pricingProviderId: 'openai',
        );
        expect(viaPricingProvider, isNotNull);
        expect(viaPricingProvider!.providerId, equals('openai'));
        expect(viaPricingProvider.inputUsdPer1m, equals(0.75));

        final viaBaseUrl = registry.findProfile(
          '',
          'deepseek-flash',
          baseUrl: 'https://api.deepseek.com/v1',
        );
        expect(viaBaseUrl, isNotNull);
        expect(viaBaseUrl!.providerId, equals('deepseek'));
        expect(viaBaseUrl.inputUsdPer1m, equals(0.30));

        final viaAnthropicBaseUrl = registry.findProfile(
          '',
          'claude-haiku-5-5',
          baseUrl: 'https://api.anthropic.com/v1',
        );
        expect(viaAnthropicBaseUrl, isNotNull);
        expect(viaAnthropicBaseUrl!.providerId, equals('anthropic'));
        expect(viaAnthropicBaseUrl.inputUsdPer1m, equals(0.10));

        final geminiHelium = registry.findProfile('gemini', 'gemini-helium');
        expect(geminiHelium, isNotNull);
        expect(geminiHelium!.inputUsdPer1m, equals(1.50));
        expect(geminiHelium.outputUsdPer1m, equals(7.50));

        final gemma4Local = registry.findProfile('ollama', 'gemma4:e4b');
        expect(gemma4Local, isNotNull);
        expect(gemma4Local!.isEffectiveLocal, isTrue);

        // Cross-provider fallback works for openAiCompatible with unknown host.
        final viaFallback = registry.resolveProfileForEndpoint(
          providerId: 'openAiCompatible',
          modelId: 'gpt-5-nano',
          baseUrl: 'https://proxy.example.internal/v1',
          isOpenAiCompatible: true,
        );
        expect(viaFallback.hasKnownPricing, isTrue);
        expect(viaFallback.inputUsdPer1m, equals(0.05));

        // Unknown cloud model returns hasKnownPricing: false (not $0.00 known free).
        final unknownCloud = registry.resolveProfileForEndpoint(
          providerId: 'openAiCompatible',
          modelId: 'brand-new-model-x',
          baseUrl: 'https://api.openai.com/v1',
          isOpenAiCompatible: true,
        );
        expect(unknownCloud.providerId, equals('openai'));
        expect(unknownCloud.isEffectiveLocal, isFalse);
        expect(unknownCloud.hasKnownPricing, isFalse);
        expect(unknownCloud.isPricingUnknown, isTrue);

        // Empty modelId on local provider still produces a safe non-empty displayName.
        final emptyLocalModel = registry.resolveProfileForEndpoint(
          providerId: 'ollama',
          modelId: '   ',
        );
        expect(emptyLocalModel.isEffectiveLocal, isTrue);
        expect(emptyLocalModel.displayName, isNotEmpty);
      },
    );

    test(
      'custom profile key storage avoids :: delimiter collisions and normalizes consistently',
      () {
        final registry = ModelCostRegistry(
          customProfiles: const <ModelCostProfile>[
            ModelCostProfile(
              providerId: ' OpenAI ',
              modelId: ' custom-a ',
              displayName: '  ',
              inputUsdPer1m: 1.0,
              outputUsdPer1m: 2.0,
            ),
          ],
        );

        final fromCtor = registry.findProfile('openai', 'custom-a')!;
        expect(fromCtor.providerId, equals('openai'));
        expect(fromCtor.modelId, equals('custom-a'));
        expect(fromCtor.displayName, equals('openai — custom-a'));
        expect(fromCtor.hasKnownPricing, isTrue);

        // Delimiter collision check: ('a', 'b::c') vs ('a::b', 'c').
        registry.upsertCustomProfile(
          const ModelCostProfile(
            providerId: 'a',
            modelId: 'b::c',
            displayName: 'First',
            inputUsdPer1m: 1.0,
            outputUsdPer1m: 1.0,
          ),
        );
        registry.upsertCustomProfile(
          const ModelCostProfile(
            providerId: 'a::b',
            modelId: 'c',
            displayName: 'Second',
            inputUsdPer1m: 2.0,
            outputUsdPer1m: 2.0,
          ),
        );
        expect(registry.findProfile('a', 'b::c')!.displayName, equals('First'));
        expect(
          registry.findProfile('a::b', 'c')!.displayName,
          equals('Second'),
        );
        expect(registry.deleteCustomProfile('a', 'b::c'), isTrue);
        expect(registry.findProfile('a', 'b::c'), isNull);
        expect(
          registry.findProfile('a::b', 'c')!.displayName,
          equals('Second'),
        );

        expect(
          () => registry.upsertCustomProfile(
            const ModelCostProfile(
              providerId: ' ',
              modelId: 'm',
              displayName: 'bad',
            ),
          ),
          throwsArgumentError,
        );
      },
    );
  });

  group('ModelCostRegistry pricing math & routing metrics', () {
    test(
      'estimatePerTrackCostUsd handles local, normal, negative tokens, and +Infinity rate',
      () {
        final registry = ModelCostRegistry();
        final parserModel = registry.findProfile('openai', 'gpt-5.4-mini')!;
        // 320 * 0.75 / 1e6 + 140 * 4.50 / 1e6 = 0.00024 + 0.00063 = 0.00087
        expect(
          registry.estimatePerTrackCostUsd(
            parserModel,
            inputTokens: 320,
            outputTokens: 140,
          ),
          closeTo(0.00087, 1e-12),
        );
        expect(
          registry.estimatePerTrackCostUsd(
            parserModel,
            inputTokens: -50,
            outputTokens: -10,
          ),
          equals(0.0),
        );

        final local = registry.findProfile('ollama', 'qwen3.5:9b')!;
        expect(
          registry.estimatePerTrackCostUsd(
            local,
            inputTokens: 1000,
            outputTokens: 1000,
          ),
          equals(0.0),
        );

        // +Infinity cloud rate must saturate to double.maxFinite, not fail open to 0.0.
        const infCloud = ModelCostProfile(
          providerId: 'openai',
          modelId: 'inf-model',
          displayName: 'Inf',
          inputUsdPer1m: double.infinity,
          outputUsdPer1m: 1.0,
        );
        expect(
          registry.estimatePerTrackCostUsd(
            infCloud,
            inputTokens: 100,
            outputTokens: 10,
          ),
          equals(double.maxFinite),
        );
      },
    );

    test(
      'computeRoutingMetrics handles unknown pricing monotonically without enabling negative-ROI triage',
      () {
        final registry = ModelCostRegistry();
        const unknownCloud = ModelCostProfile(
          providerId: 'openai',
          modelId: 'unknown-cloud',
          displayName: 'Unknown',
          hasKnownPricing: false,
        );
        const expensiveTriage = ModelCostProfile(
          providerId: 'openai',
          modelId: 'ultra-expensive',
          displayName: 'Expensive',
          inputUsdPer1m: 100.0,
          outputUsdPer1m: 100.0,
        );
        const cheapKnownParser = ModelCostProfile(
          providerId: 'openai',
          modelId: 'ultra-cheap',
          displayName: 'Cheap',
          inputUsdPer1m: 0.01,
          outputUsdPer1m: 0.01,
        );
        const freeCloudTriage = ModelCostProfile(
          providerId: 'openrouter',
          modelId: 'free-tier:free',
          displayName: 'Free Cloud',
          inputUsdPer1m: 0.0,
          outputUsdPer1m: 0.0,
          hasKnownPricing: true,
        );

        // Both unknown -> default conservative r = 0.20, bypassThreshold = 0.70.
        final bothUnknown = registry.computeRoutingMetrics(
          triageProfile: unknownCloud,
          parserProfile: unknownCloud,
        );
        expect(bothUnknown.isPricingUnknown, isTrue);
        expect(bothUnknown.costRatio, closeTo(0.20, 1e-12));
        expect(bothUnknown.bypassThreshold, closeTo(0.70, 1e-12));

        // Expensive known triage ($100/1M -> cD = 0.0132) + unknown parser (cP = 0.0005)
        // must set r = 1.0 and bypassThreshold = 0.0 (skip triage!).
        final expensiveVsUnknown = registry.computeRoutingMetrics(
          triageProfile: expensiveTriage,
          parserProfile: unknownCloud,
        );
        expect(expensiveVsUnknown.costRatio, equals(1.0));
        expect(expensiveVsUnknown.bypassThreshold, equals(0.0));

        // Unknown triage (cD = 0.00005) + ultra-cheap known parser (cP < 0.00005)
        // must set r = 1.0 and bypassThreshold = 0.0 (skip triage!).
        final unknownVsCheap = registry.computeRoutingMetrics(
          triageProfile: unknownCloud,
          parserProfile: cheapKnownParser,
        );
        expect(unknownVsCheap.costRatio, equals(1.0));
        expect(unknownVsCheap.bypassThreshold, equals(0.0));

        // Known-free cloud triage ($0) + unknown cloud parser -> r = 0.0, threshold = 0.90.
        final freeTriageVsUnknown = registry.computeRoutingMetrics(
          triageProfile: freeCloudTriage,
          parserProfile: unknownCloud,
        );
        expect(freeTriageVsUnknown.costRatio, equals(0.0));
        expect(freeTriageVsUnknown.bypassThreshold, closeTo(0.90, 1e-12));
      },
    );

    test(
      'manualBypassThresholdOverride preserves 0.0 disable sentinel, ignores negative/non-finite, and clamps positive values',
      () {
        final registry = ModelCostRegistry();
        final mini = registry.findProfile('openai', 'gpt-5-nano')!;
        final full = registry.findProfile('openai', 'gpt-5.4-mini')!;

        // 0.0 explicitly disables triage.
        final disabled = registry.computeRoutingMetrics(
          triageProfile: mini,
          parserProfile: full,
          manualBypassThresholdOverride: 0.0,
        );
        expect(disabled.usedManualBypassThreshold, isTrue);
        expect(disabled.bypassThreshold, equals(0.0));

        // Negative finite value is rejected (falls back to computed threshold).
        final negativeIgnored = registry.computeRoutingMetrics(
          triageProfile: mini,
          parserProfile: full,
          manualBypassThresholdOverride: -0.2,
        );
        expect(negativeIgnored.usedManualBypassThreshold, isFalse);
        expect(negativeIgnored.bypassThreshold, greaterThanOrEqualTo(0.50));

        // Positive values clamp to [0.50, 0.90].
        final clampedLow = registry.computeRoutingMetrics(
          triageProfile: mini,
          parserProfile: full,
          manualBypassThresholdOverride: 0.20,
        );
        expect(clampedLow.usedManualBypassThreshold, isTrue);
        expect(clampedLow.bypassThreshold, equals(0.50));

        final clampedHigh = registry.computeRoutingMetrics(
          triageProfile: mini,
          parserProfile: full,
          manualBypassThresholdOverride: 0.99,
        );
        expect(clampedHigh.usedManualBypassThreshold, isTrue);
        expect(clampedHigh.bypassThreshold, equals(0.90));
      },
    );

    test(
      'estimateBatchCostRange maintains minUsd <= worstBypass <= maxUsd and matches AdaptiveTriageConfig sampleSize clamp',
      () {
        final registry = ModelCostRegistry();
        const expensiveTriage = ModelCostProfile(
          providerId: 'openai',
          modelId: 'expensive',
          displayName: 'Expensive',
          inputUsdPer1m: 100.0,
          outputUsdPer1m: 100.0,
        );
        const cheapParser = ModelCostProfile(
          providerId: 'openai',
          modelId: 'cheap',
          displayName: 'Cheap',
          inputUsdPer1m: 0.50,
          outputUsdPer1m: 0.50,
        );

        // Even when manualBypassThresholdOverride forces triage while cD > cP,
        // minUsd must never exceed worstBypassUsd or maxUsd.
        final forced = registry.estimateBatchCostRange(
          candidateTrackCount: 100,
          triageProfile: expensiveTriage,
          parserProfile: cheapParser,
          sampleSize: 50,
          manualBypassThresholdOverride: 0.70,
        );
        final expectedWorstBypass =
            50 * forced.metrics.triageCostPerTrackUsd +
            100 * forced.metrics.parserCostPerTrackUsd;
        expect(forced.minUsd, lessThanOrEqualTo(expectedWorstBypass));
        expect(forced.minUsd, lessThanOrEqualTo(forced.maxUsd));

        // sampleSize <= 0 clamps to 1; sampleSize > 500 clamps to 500 (matching AdaptiveTriageConfig).
        final mini = registry.findProfile('openai', 'gpt-5-nano')!;
        final full = registry.findProfile('openai', 'gpt-5.4-mini')!;
        final zeroSample = registry.estimateBatchCostRange(
          candidateTrackCount: 100,
          triageProfile: mini,
          parserProfile: full,
          sampleSize: 0,
        );
        final oneSample = registry.estimateBatchCostRange(
          candidateTrackCount: 100,
          triageProfile: mini,
          parserProfile: full,
          sampleSize: 1,
        );
        expect(zeroSample.maxUsd, closeTo(oneSample.maxUsd, 1e-12));

        final hugeSample = registry.estimateBatchCostRange(
          candidateTrackCount: 1000,
          triageProfile: mini,
          parserProfile: full,
          sampleSize: 1000,
        );
        final cappedSample = registry.estimateBatchCostRange(
          candidateTrackCount: 1000,
          triageProfile: mini,
          parserProfile: full,
          sampleSize: 500,
        );
        expect(hugeSample.maxUsd, closeTo(cappedSample.maxUsd, 1e-12));
      },
    );
  });

  group('ModelCostRegistry JSON & SharedPreferences persistence', () {
    test(
      'toJsonString and loadFromJsonString round-trip identically and canonicalize -0.0',
      () {
        final original = ModelCostRegistry(manualCostRatioOverride: -0.0);
        expect(original.manualCostRatioOverride!.isNegative, isFalse);

        original.manualCostRatioOverride = 0.35;
        original.upsertCustomProfile(
          const ModelCostProfile(
            providerId: 'OpenAI',
            modelId: 'gpt-4.1-mini',
            displayName: 'GPT-4.1 Mini',
            inputUsdPer1m: 0.40,
            outputUsdPer1m: 1.60,
          ),
        );

        final encoded = original.toJsonString();
        final restored = ModelCostRegistry();
        restored.loadFromJsonString(encoded);

        expect(restored.manualCostRatioOverride, equals(0.35));
        expect(restored.customProfiles, equals(original.customProfiles));
      },
    );

    test(
      'loadFromJsonString is atomic and preserves existing state on malformed or partial payloads',
      () {
        final registry = ModelCostRegistry(manualCostRatioOverride: 0.25);
        registry.upsertCustomProfile(
          const ModelCostProfile(
            providerId: 'openai',
            modelId: 'existing-model',
            displayName: 'Existing',
            inputUsdPer1m: 1.0,
            outputUsdPer1m: 2.0,
          ),
        );

        // Non-list customProfiles must throw FormatException without wiping existing state.
        expect(
          () => registry.loadFromJsonString(
            json.encode(<String, dynamic>{
              'manualCostRatioOverride': 0.9,
              'customProfiles': 'corrupt-not-a-list',
            }),
          ),
          throwsFormatException,
        );
        expect(registry.manualCostRatioOverride, equals(0.25));
        expect(registry.findProfile('openai', 'existing-model'), isNotNull);

        // Missing customProfiles key preserves existing profiles while updating ratio.
        registry.loadFromJsonString(
          json.encode(<String, dynamic>{'manualCostRatioOverride': 0.45}),
        );
        expect(registry.manualCostRatioOverride, equals(0.45));
        expect(registry.findProfile('openai', 'existing-model'), isNotNull);
      },
    );

    test(
      'saveToPreferences and loadFromPreferences persist state and recover from corrupt payloads',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final prefs = await SharedPreferences.getInstance();

        final writer = ModelCostRegistry(manualCostRatioOverride: 0.40);
        writer.upsertCustomProfile(
          const ModelCostProfile(
            providerId: 'deepseek',
            modelId: 'deepseek-reasoner',
            displayName: 'DeepSeek Reasoner',
            inputUsdPer1m: 0.55,
            outputUsdPer1m: 2.19,
          ),
        );
        await writer.saveToPreferences(prefs);

        final reader = ModelCostRegistry();
        await reader.loadFromPreferences(prefs);
        expect(reader.manualCostRatioOverride, equals(0.40));
        expect(
          reader.findProfile('deepseek', 'deepseek-reasoner')!.outputUsdPer1m,
          equals(2.19),
        );

        // Corrupt payload in preferences leaves existing state intact.
        await prefs.setString(ModelCostRegistry.storageKey, '{not valid json');
        await reader.loadFromPreferences(prefs);
        expect(reader.manualCostRatioOverride, equals(0.40));
        expect(reader.findProfile('deepseek', 'deepseek-reasoner'), isNotNull);
      },
    );
  });

  group('ModelCostRegistry + AdaptiveTriageRouter integration', () {
    test(
      'unknown-pricing cloud model from ModelCostRegistry trips AdaptiveTriageRouter USD circuit breaker instead of bypassing as \$0',
      () async {
        final registry = ModelCostRegistry();
        final unknownCloud = registry.resolveProfileForEndpoint(
          providerId: 'openAiCompatible',
          modelId: 'mystery-cloud-model-2026',
          baseUrl: 'https://api.openai.com/v1',
          isOpenAiCompatible: true,
        );
        final metrics = registry.computeRoutingMetrics(
          triageProfile: unknownCloud,
          parserProfile: unknownCloud,
        );
        expect(metrics.isPricingUnknown, isTrue);

        final router = AdaptiveTriageRouter(random: math.Random(51));
        var unknownParserCalls = 0;
        // 10 tracks * 0.0005 = $0.005 per parser chunk -> maxEstimatedUsd = $0.005 allows 1 chunk.
        final report = await router.routeAndParse<String>(
          candidateItems: _makeItems(30, folder: 'unknown_cloud'),
          config: AdaptiveTriageConfig(
            triageEnabled: false,
            parserChunkSize: 10,
            maxTotalCalls: 100,
            maxEstimatedUsd: 0.005,
            estimatedTriageCostPerTrackUsd: metrics.triageCostPerTrackUsd,
            estimatedParserCostPerTrackUsd: metrics.parserCostPerTrackUsd,
          ),
          parserExecutor: (batch, token) async {
            unknownParserCalls++;
            return batch.map((e) => e.itemId).toList();
          },
        );
        expect(report.budgetExhausted, isTrue);
        expect(report.budgetExhaustedReason, contains('maxEstimatedUsd'));
        expect(unknownParserCalls, equals(1));
        expect(report.skippedDueToBudgetItemIds.length, equals(20));
      },
    );
  });

  group('Stage 2 regressions & full API coverage', () {
    test(
      'direct cloud ModelCostProfile with NaN, Infinity, or negative rates fails closed in toJson, ==, and computeRoutingMetrics',
      () {
        const freeCloud = ModelCostProfile(
          providerId: 'openai',
          modelId: 'm',
          displayName: 'M',
          inputUsdPer1m: 0.0,
          outputUsdPer1m: 1.0,
        );
        const infCloud = ModelCostProfile(
          providerId: 'openai',
          modelId: 'm',
          displayName: 'M',
          inputUsdPer1m: double.infinity,
          outputUsdPer1m: 1.0,
        );
        const nanCloud = ModelCostProfile(
          providerId: 'openai',
          modelId: 'm',
          displayName: 'M',
          inputUsdPer1m: double.nan,
          outputUsdPer1m: 1.0,
        );
        const negCloud = ModelCostProfile(
          providerId: 'openai',
          modelId: 'm',
          displayName: 'M',
          inputUsdPer1m: -2.0,
          outputUsdPer1m: 1.0,
        );

        final registry = ModelCostRegistry();
        for (final bad in const <ModelCostProfile>[
          infCloud,
          nanCloud,
          negCloud,
        ]) {
          expect(bad.hasEffectiveKnownPricing, isFalse);
          expect(bad.isPricingUnknown, isTrue);
          expect(bad == freeCloud, isFalse);
          expect(bad.toJson()['hasKnownPricing'], isFalse);

          final roundTripped = ModelCostProfile.fromJson(bad.toJson());
          expect(roundTripped.hasKnownPricing, isFalse);
          expect(roundTripped.isPricingUnknown, isTrue);

          final metrics = registry.computeRoutingMetrics(parserProfile: bad);
          expect(metrics.hasKnownPricing, isFalse);
          expect(
            metrics.parserCostPerTrackUsd,
            equals(AdaptiveTriageConfig.defaultEstimatedParserCostPerTrackUsd),
          );
        }
      },
    );

    test('fromJson fails closed on non-boolean hasKnownPricing values', () {
      for (final rawVal in const <Object>['false', 0, <String, dynamic>{}]) {
        final parsed = ModelCostProfile.fromJson(<String, dynamic>{
          'providerId': 'openai',
          'modelId': 'm',
          'inputUsdPer1m': 0.0,
          'outputUsdPer1m': 0.0,
          'hasKnownPricing': rawVal,
        });
        expect(parsed.hasKnownPricing, isFalse);
        expect(parsed.isPricingUnknown, isTrue);
      }
    });

    test(
      'inferPricingProviderFromBaseUrl rejects single-colon schemes, multiple trailing dots, and userinfo spoofing',
      () {
        expect(
          ModelCostRegistry.inferPricingProviderFromBaseUrl(
            'mailto:user@api.openai.com',
          ),
          isNull,
        );
        expect(
          ModelCostRegistry.inferPricingProviderFromBaseUrl(
            'https://api.openai.com../v1',
          ),
          isNull,
        );
        expect(
          ModelCostRegistry.inferPricingProviderFromBaseUrl(
            'https://api.openai.com@evil.com/v1',
          ),
          isNull,
        );
        expect(
          ModelCostRegistry.inferPricingProviderFromBaseUrl(
            '//api.openai.com/v1',
          ),
          isNull,
        );
        expect(
          ModelCostRegistry.inferPricingProviderFromBaseUrl(
            'api.openai.com:443/v1',
          ),
          equals('openai'),
        );
      },
    );

    test(
      'loadFromJsonString rejects non-object roots, non-Map/incomplete list elements, and out-of-range ratios atomically',
      () {
        final registry = ModelCostRegistry(manualCostRatioOverride: 0.30);
        registry.upsertCustomProfile(
          const ModelCostProfile(
            providerId: 'openai',
            modelId: 'keep-me',
            displayName: 'Keep Me',
            inputUsdPer1m: 1.0,
            outputUsdPer1m: 2.0,
          ),
        );

        final badPayloads = <String>[
          '[]',
          '123',
          json.encode(<String, dynamic>{'manualCostRatioOverride': '0.5'}),
          json.encode(<String, dynamic>{'manualCostRatioOverride': -5.0}),
          json.encode(<String, dynamic>{'manualCostRatioOverride': 42.0}),
          json.encode(<String, dynamic>{
            'customProfiles': <dynamic>['corrupt', 123, null],
          }),
          json.encode(<String, dynamic>{
            'customProfiles': <dynamic>[
              <String, dynamic>{'foo': 'bar'},
            ],
          }),
          json.encode(<String, dynamic>{
            'customProfiles': <dynamic>[
              <String, dynamic>{
                'providerId': 'openai',
                'modelId': 'valid-one',
                'inputUsdPer1m': 1.0,
                'outputUsdPer1m': 2.0,
              },
              'corrupt',
            ],
          }),
        ];

        for (final payload in badPayloads) {
          expect(
            () => registry.loadFromJsonString(payload),
            throwsFormatException,
            reason: 'payload=$payload',
          );
          expect(registry.manualCostRatioOverride, equals(0.30));
          expect(registry.findProfile('openai', 'keep-me'), isNotNull);
        }

        // Explicit null clears manualCostRatioOverride while preserving customProfiles.
        registry.loadFromJsonString(
          json.encode(<String, dynamic>{'manualCostRatioOverride': null}),
        );
        expect(registry.manualCostRatioOverride, isNull);
        expect(registry.findProfile('openai', 'keep-me'), isNotNull);
      },
    );

    test(
      'loadFromPreferences ignores non-String stored values without crashing',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          ModelCostRegistry.storageKey: 42,
        });
        final prefs = await SharedPreferences.getInstance();

        final registry = ModelCostRegistry(manualCostRatioOverride: 0.25);
        await expectLater(registry.loadFromPreferences(prefs), completes);
        expect(registry.manualCostRatioOverride, equals(0.25));
      },
    );

    test(
      'covers allProfiles overlay, immutability, isLocalProvider, deleteCustomProfile miss, safetyMargin -0.0, negative manualCostRatioOverride, and direct-parse batch estimates',
      () {
        expect(ModelCostRegistry.isLocalProvider('ollama'), isTrue);
        expect(ModelCostRegistry.isLocalProvider('LM-Studio'), isTrue);
        expect(ModelCostRegistry.isLocalProvider('lmstudio'), isTrue);
        expect(ModelCostRegistry.isLocalProvider('local'), isTrue);
        expect(ModelCostRegistry.isLocalProvider('openai'), isFalse);

        final registry = ModelCostRegistry(manualCostRatioOverride: -0.5);
        expect(registry.manualCostRatioOverride, isNull);

        expect(registry.deleteCustomProfile('openai', 'nonexistent'), isFalse);
        expect(registry.deleteCustomProfile('openai', 'gpt-5.4-mini'), isFalse);

        // Custom override replaces built-in entry in allProfiles without duplicating.
        final baseCount = registry.allProfiles.length;
        final overridden = registry
            .findProfile('openai', 'gpt-5.4-mini')!
            .copyWith(inputUsdPer1m: 1.00);
        registry.upsertCustomProfile(overridden);
        expect(registry.allProfiles.length, equals(baseCount));
        expect(
          registry.allProfiles
              .singleWhere(
                (p) => p.providerId == 'openai' && p.modelId == 'gpt-5.4-mini',
              )
              .inputUsdPer1m,
          equals(1.00),
        );
        expect(
          () => registry.allProfiles.add(overridden),
          throwsUnsupportedError,
        );
        expect(
          () => registry.customProfiles.add(overridden),
          throwsUnsupportedError,
        );

        // safetyMargin clamping & -0.0 canonicalization, plus local parser + unknown cloud triage.
        final localParser = registry.findProfile('ollama', 'qwen3.5:9b')!;
        const unknownCloud = ModelCostProfile(
          providerId: 'openai',
          modelId: 'unknown',
          displayName: 'Unknown',
          hasKnownPricing: false,
        );
        final localVsUnknown = registry.computeRoutingMetrics(
          triageProfile: unknownCloud,
          parserProfile: localParser,
          safetyMargin: -0.0,
        );
        expect(localVsUnknown.safetyMargin.isNegative, isFalse);
        expect(localVsUnknown.costRatio, equals(1.0));
        expect(localVsUnknown.bypassThreshold, equals(0.0));

        final clampedMarginMetrics = registry.computeRoutingMetrics(
          parserProfile: overridden,
          safetyMargin: 0.99,
          manualCostRatioOverride: -0.5,
        );
        expect(clampedMarginMetrics.safetyMargin, equals(0.50));
        expect(clampedMarginMetrics.usedManualCostRatio, isFalse);

        final nanMarginMetrics = registry.computeRoutingMetrics(
          parserProfile: overridden,
          safetyMargin: double.nan,
        );
        expect(
          nanMarginMetrics.safetyMargin,
          equals(ModelCostRegistry.defaultSafetyMargin),
        );

        // Batch estimate direct-parse paths (count <= 0, < minBatchSize, triageEnabled: false).
        final zeroBatch = registry.estimateBatchCostRange(
          candidateTrackCount: -5,
          parserProfile: overridden,
        );
        expect(zeroBatch.candidateTrackCount, equals(0));
        expect(zeroBatch.minUsd, equals(0.0));
        expect(zeroBatch.maxUsd, equals(0.0));
        expect(zeroBatch.hasKnownPricing, isTrue);
        expect(zeroBatch.isPricingUnknown, isFalse);

        final smallBatch = registry.estimateBatchCostRange(
          candidateTrackCount: 10,
          triageProfile: registry.findProfile('openai', 'gpt-5-nano'),
          parserProfile: overridden,
          minBatchSizeForTriage: 30,
        );
        expect(smallBatch.minUsd, equals(smallBatch.maxUsd));

        final disabledBatch = registry.estimateBatchCostRange(
          candidateTrackCount: 100,
          triageProfile: registry.findProfile('openai', 'gpt-5-nano'),
          parserProfile: overridden,
          triageEnabled: false,
        );
        expect(disabledBatch.minUsd, equals(disabledBatch.maxUsd));
      },
    );

    test(
      'custom local profiles under non-local providerIds resolve cleanly without falling through to cloud pricing',
      () {
        final registry = ModelCostRegistry();
        registry.upsertCustomProfile(
          const ModelCostProfile(
            providerId: 'vllm',
            modelId: 'qwen2.5-72b',
            displayName: 'vLLM — Qwen 2.5 72B',
            isLocal: true,
          ),
        );
        registry.upsertCustomProfile(
          const ModelCostProfile(
            providerId: 'openAiCompatible',
            modelId: 'gpt-5-nano',
            displayName: 'Self-hosted GPT-5 nano proxy',
            isLocal: true,
          ),
        );

        final vllmFound = registry.findProfile('vllm', 'qwen2.5-72b');
        expect(vllmFound, isNotNull);
        expect(vllmFound!.isEffectiveLocal, isTrue);
        expect(vllmFound.hasKnownPricing, isTrue);
        expect(vllmFound.effectiveInputUsdPer1m, equals(0.0));
        expect(vllmFound.displayName, equals('vLLM — Qwen 2.5 72B'));

        final vllmResolved = registry.resolveProfileForEndpoint(
          providerId: 'vllm',
          modelId: 'qwen2.5-72b',
        );
        expect(vllmResolved.isEffectiveLocal, isTrue);
        expect(vllmResolved.hasKnownPricing, isTrue);
        expect(vllmResolved.displayName, equals('vLLM — Qwen 2.5 72B'));

        // Self-hosted openAiCompatible local profile must NOT fall through to OpenAI cloud pricing.
        final selfHosted = registry.resolveProfileForEndpoint(
          providerId: 'openAiCompatible',
          modelId: 'gpt-5-nano',
          baseUrl: 'https://proxy.example.internal/v1',
          isOpenAiCompatible: true,
        );
        expect(selfHosted.isEffectiveLocal, isTrue);
        expect(selfHosted.hasKnownPricing, isTrue);
        expect(selfHosted.effectiveInputUsdPer1m, equals(0.0));
        expect(selfHosted.effectiveOutputUsdPer1m, equals(0.0));
        expect(selfHosted.displayName, equals('Self-hosted GPT-5 nano proxy'));
      },
    );

    test(
      'lmStudio and lm-studio aliases resolve built-in and custom lm_studio profiles consistently',
      () {
        final registry = ModelCostRegistry();

        final viaCamel = registry.findProfile('lmStudio', 'local-model');
        final viaHyphen = registry.findProfile('lm-studio', 'local-model');
        expect(viaCamel, isNotNull);
        expect(viaCamel!.providerId, equals('lm_studio'));
        expect(viaCamel.displayName, equals('LM Studio — Local Model'));
        expect(viaHyphen, equals(viaCamel));

        const directCamel = ModelCostProfile(
          providerId: 'lmStudio',
          modelId: 'local-model',
          displayName: 'LM Studio — Local Model',
          isLocal: true,
        );
        const directHyphen = ModelCostProfile(
          providerId: 'lm-studio',
          modelId: 'local-model',
          displayName: 'LM Studio — Local Model',
          isLocal: true,
        );
        expect(directCamel.key, equals('lm_studio::local-model'));
        expect(directHyphen.key, equals('lm_studio::local-model'));
        expect(viaCamel.key, equals('lm_studio::local-model'));

        final fromJsonCamel = ModelCostProfile.fromJson(<String, dynamic>{
          'providerId': 'lmStudio',
          'modelId': 'local-model',
        });
        expect(fromJsonCamel.providerId, equals('lm_studio'));
        expect(fromJsonCamel.isEffectiveLocal, isTrue);

        final resolvedFallback = registry.resolveProfileForEndpoint(
          providerId: 'lm-studio',
          modelId: '   ',
        );
        expect(resolvedFallback.providerId, equals('lm_studio'));
        expect(resolvedFallback.isEffectiveLocal, isTrue);

        registry.upsertCustomProfile(
          const ModelCostProfile(
            providerId: 'lmStudio',
            modelId: 'custom-local-gguf',
            displayName: 'LM Studio — Custom GGUF',
            isLocal: true,
          ),
        );
        final customViaSnake = registry.findProfile(
          'lm_studio',
          'custom-local-gguf',
        );
        expect(customViaSnake, isNotNull);
        expect(customViaSnake!.providerId, equals('lm_studio'));
        expect(customViaSnake.displayName, equals('LM Studio — Custom GGUF'));
        expect(
          registry.deleteCustomProfile('lm-studio', 'custom-local-gguf'),
          isTrue,
        );
      },
    );

    test(
      'ModelCostProfile equality distinguishes +Infinity from NaN rates to match estimatePerTrackCostUsd',
      () {
        const infCloud = ModelCostProfile(
          providerId: 'openai',
          modelId: 'm',
          displayName: 'M',
          inputUsdPer1m: double.infinity,
          outputUsdPer1m: 1.0,
        );
        const nanCloud = ModelCostProfile(
          providerId: 'openai',
          modelId: 'm',
          displayName: 'M',
          inputUsdPer1m: double.nan,
          outputUsdPer1m: 1.0,
        );

        const maxFiniteUnknownCloud = ModelCostProfile(
          providerId: 'openai',
          modelId: 'm',
          displayName: 'M',
          inputUsdPer1m: double.maxFinite,
          outputUsdPer1m: 1.0,
          hasKnownPricing: false,
        );

        expect(infCloud == infCloud, isTrue);
        expect(infCloud == nanCloud, isFalse);
        expect(infCloud == maxFiniteUnknownCloud, isFalse);
      },
    );

    test(
      'estimatePerTrackCostUsd divides before multiplying and fails closed on overflow',
      () {
        final registry = ModelCostRegistry();

        const hugePriceProfile = ModelCostProfile(
          providerId: 'openai',
          modelId: 'huge-price-model',
          displayName: 'Huge Price Model',
          inputUsdPer1m: 1e307,
          outputUsdPer1m: 1e307,
        );
        final cost = registry.estimatePerTrackCostUsd(
          hugePriceProfile,
          inputTokens: 1000,
          outputTokens: 500,
        );
        expect(cost, greaterThan(0.0));
        expect(cost.isFinite, isTrue);
        expect(cost, closeTo(1.5e304, 1e295));

        const overflowProfile = ModelCostProfile(
          providerId: 'openai',
          modelId: 'overflow-price-model',
          displayName: 'Overflow Price Model',
          inputUsdPer1m: double.maxFinite,
          outputUsdPer1m: double.maxFinite,
        );
        final overflowCost = registry.estimatePerTrackCostUsd(
          overflowProfile,
          inputTokens: 10000000,
          outputTokens: 10000000,
        );
        expect(overflowCost, equals(double.maxFinite));
      },
    );

    test(
      'estimateBatchCostRange saturates positive overflow and skips paid triage when r >= 1.0',
      () {
        final registry = ModelCostRegistry();
        const hugeParser = ModelCostProfile(
          providerId: 'custom',
          modelId: 'huge-model',
          displayName: 'Huge',
          inputUsdPer1m: 1e308,
          outputUsdPer1m: 1e308,
          isLocal: false,
          isCustom: true,
        );
        final saturated = registry.estimateBatchCostRange(
          candidateTrackCount: 1000000,
          triageProfile: null,
          parserProfile: hugeParser,
          triageEnabled: false,
        );
        expect(saturated.minUsd, equals(double.maxFinite));
        expect(saturated.maxUsd, equals(double.maxFinite));

        final localParser = registry.findProfile('ollama', 'qwen3.5:9b')!;
        final paidTriage = registry.findProfile('openai', 'gpt-5.4-nano')!;
        final skippedTriage = registry.estimateBatchCostRange(
          candidateTrackCount: 500,
          triageProfile: paidTriage,
          parserProfile: localParser,
        );
        expect(skippedTriage.minUsd, equals(0.0));
        expect(skippedTriage.maxUsd, equals(0.0));
      },
    );

    test(
      'resolveProfileForEndpoint short-circuits isLocal before cloud fallback and local triage + unknown cloud parser keeps costRatio at 0.0',
      () {
        final registry = ModelCostRegistry();
        final forcedLocal = registry.resolveProfileForEndpoint(
          providerId: 'openai',
          modelId: 'gpt-5.4-nano',
          baseUrl: 'http://127.0.0.1:8080/v1',
          isLocal: true,
          isOpenAiCompatible: true,
        );
        expect(forcedLocal.isLocal, isTrue);
        expect(forcedLocal.hasKnownPricing, isTrue);
        expect(forcedLocal.inputUsdPer1m, equals(0.0));
        expect(forcedLocal.outputUsdPer1m, equals(0.0));

        final unknownCloud = registry.resolveProfileForEndpoint(
          providerId: 'openAiCompatible',
          modelId: 'unlisted-cloud-model-x',
          baseUrl: 'https://api.example-llm.com/v1',
          isOpenAiCompatible: true,
        );
        final localTriage = registry.resolveProfileForEndpoint(
          providerId: 'ollama',
          modelId: 'qwen3.5:4b',
          isLocal: true,
        );
        final metrics = registry.computeRoutingMetrics(
          triageProfile: localTriage,
          parserProfile: unknownCloud,
        );
        expect(metrics.hasKnownPricing, isFalse);
        expect(metrics.triageCostPerTrackUsd, equals(0.0));
        expect(
          metrics.parserCostPerTrackUsd,
          equals(AdaptiveTriageConfig.defaultEstimatedParserCostPerTrackUsd),
        );
        expect(metrics.costRatio, equals(0.0));
      },
    );
  });
}
