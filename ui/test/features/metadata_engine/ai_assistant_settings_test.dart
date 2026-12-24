// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui/features/metadata_engine/ai_assistant_settings.dart';
import 'package:ui/features/metadata_engine/llm_metadata_parser_service.dart';
import 'package:ui/features/metadata_engine/model_cost_registry.dart';
import 'package:ui/features/metadata_engine/secret_store.dart';

void main() {
  group('AiAssistantSettings & Controller', () {
    test(
      'toJson, sanitized, and updateSettings sanitize NaN, Infinity, -0.0, negative overrides, and 0.0 disable-triage sentinel',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final prefs = await SharedPreferences.getInstance();

        const dirty = AiAssistantSettings(
          enabled: true,
          safetyMargin: double.nan,
          manualCostRatioOverride: double.infinity,
          manualBypassThresholdOverride: double.negativeInfinity,
        );

        final encoded = json.encode(dirty.toJson());
        final decoded = json.decode(encoded) as Map<String, dynamic>;
        expect(
          decoded['safetyMargin'],
          equals(ModelCostRegistry.defaultSafetyMargin),
        );
        expect(decoded['manualCostRatioOverride'], isNull);
        expect(decoded['manualBypassThresholdOverride'], isNull);

        const outOfRange = AiAssistantSettings(
          enabled: true,
          safetyMargin: 2.5,
          manualCostRatioOverride: -0.4,
          manualBypassThresholdOverride: 0.99,
        );
        final clampedJson = outOfRange.toJson();
        expect(clampedJson['safetyMargin'], equals(0.50));
        expect(clampedJson['manualCostRatioOverride'], isNull);
        expect(
          clampedJson['manualBypassThresholdOverride'],
          equals(ModelCostRegistry.maxBypassThreshold),
        );

        // 0.0 (and -0.0) disable-triage sentinel must be preserved; negative threshold rejected to null.
        const disableTriage = AiAssistantSettings(
          enabled: true,
          safetyMargin: -0.0,
          manualCostRatioOverride: -0.0,
          manualBypassThresholdOverride: -0.0,
        );
        final sanitizedDisable = disableTriage.sanitized();
        expect(sanitizedDisable.safetyMargin, equals(0.0));
        expect(sanitizedDisable.safetyMargin.isNegative, isFalse);
        expect(sanitizedDisable.manualCostRatioOverride, equals(0.0));
        expect(sanitizedDisable.manualCostRatioOverride!.isNegative, isFalse);
        expect(sanitizedDisable.manualBypassThresholdOverride, equals(0.0));
        expect(
          sanitizedDisable.manualBypassThresholdOverride!.isNegative,
          isFalse,
        );
        expect(
          AiAssistantSettings.fromJson(
            disableTriage.toJson(),
          ).manualBypassThresholdOverride,
          equals(0.0),
        );

        const negativeThreshold = AiAssistantSettings(
          manualBypassThresholdOverride: -0.2,
        );
        expect(
          negativeThreshold.sanitized().manualBypassThresholdOverride,
          isNull,
        );
        expect(
          AiAssistantSettings.fromJson(const <String, dynamic>{
            'manualBypassThresholdOverride': -0.2,
          }).manualBypassThresholdOverride,
          isNull,
        );

        final controller = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await controller.updateSettings(dirty, prefs: prefs);
        expect(
          controller.settings.safetyMargin,
          equals(ModelCostRegistry.defaultSafetyMargin),
        );
        expect(controller.settings.manualCostRatioOverride, isNull);
        expect(controller.settings.manualBypassThresholdOverride, isNull);

        await controller.updateSettings(outOfRange, prefs: prefs);
        expect(controller.settings.safetyMargin, equals(0.50));
        expect(controller.settings.manualCostRatioOverride, isNull);
        expect(
          controller.settings.manualBypassThresholdOverride,
          equals(ModelCostRegistry.maxBypassThreshold),
        );

        await controller.updateSettings(
          const AiAssistantSettings(manualBypassThresholdOverride: 0.0),
          prefs: prefs,
        );
        expect(controller.settings.manualBypassThresholdOverride, equals(0.0));
        expect(controller.currentRoutingMetrics.bypassThreshold, equals(0.0));
        expect(
          controller.currentRoutingMetrics.usedManualBypassThreshold,
          isTrue,
        );
      },
    );

    test(
      'operator == and hashCode are reflexive on NaN and canonicalize -0.0',
      () {
        const nanSettings = AiAssistantSettings(
          safetyMargin: double.nan,
          manualCostRatioOverride: double.nan,
          manualBypassThresholdOverride: double.nan,
          maxEstimatedUsd: double.nan,
        );
        final nanCopy = nanSettings.copyWith();
        expect(nanSettings == nanCopy, isTrue);
        expect(nanSettings.hashCode, equals(nanCopy.hashCode));

        const negZero = AiAssistantSettings(
          safetyMargin: -0.0,
          manualCostRatioOverride: -0.0,
          manualBypassThresholdOverride: -0.0,
        );
        const posZero = AiAssistantSettings(
          safetyMargin: 0.0,
          manualCostRatioOverride: 0.0,
          manualBypassThresholdOverride: 0.0,
        );
        expect(negZero == posZero, isTrue);
        expect(negZero.hashCode, equals(posZero.hashCode));
      },
    );

    test(
      'constructor sanitizes initialSettings and syncs costRegistry.manualCostRatioOverride',
      () {
        final registry = ModelCostRegistry();
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            safetyMargin: double.nan,
            manualCostRatioOverride: 0.35,
            manualBypassThresholdOverride: 0.0,
            maxTotalCalls: -10,
            maxEstimatedUsd: double.infinity,
          ),
          costRegistry: registry,
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        expect(
          controller.settings.safetyMargin,
          equals(ModelCostRegistry.defaultSafetyMargin),
        );
        expect(controller.settings.manualCostRatioOverride, equals(0.35));
        expect(controller.settings.manualBypassThresholdOverride, equals(0.0));
        expect(
          controller.settings.maxTotalCalls,
          equals(AiAssistantSettings.minMaxTotalCalls),
        );
        expect(registry.manualCostRatioOverride, equals(0.35));
      },
    );

    test(
      'mutation epoch prevents in-flight load() from overwriting a concurrent updateSettings()',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          AiAssistantSettingsController.storageKey: json.encode(
            const AiAssistantSettings(
              enabled: false,
              safetyMargin: 0.10,
            ).toJson(),
          ),
        });

        final controller = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: true,
        );
        addTearDown(controller.dispose);

        final loadFuture = controller.load();
        final updateFuture = controller.updateSettings(
          const AiAssistantSettings(enabled: true, safetyMargin: 0.25),
        );

        await Future.wait<void>(<Future<void>>[loadFuture, updateFuture]);

        expect(controller.isLoaded, isTrue);
        expect(controller.settings.enabled, isTrue);
        expect(controller.settings.safetyMargin, equals(0.25));
      },
    );

    test(
      'serialized persistence prevents out-of-order updateSettings writes from overwriting newer state',
      () async {
        final gatedPrefs = _GatedSharedPreferences();
        final gate1 = Completer<void>();
        gatedPrefs.nextSetStringGate = gate1;

        final controller = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        final firstWrite = controller.updateSettings(
          const AiAssistantSettings(enabled: true, safetyMargin: 0.12),
          prefs: gatedPrefs,
        );
        final secondWrite = controller.updateSettings(
          const AiAssistantSettings(enabled: true, safetyMargin: 0.34),
          prefs: gatedPrefs,
        );

        // Allow microtasks to settle while first write is blocked.
        await Future<void>.delayed(Duration.zero);
        gate1.complete();

        await Future.wait<void>(<Future<void>>[firstWrite, secondWrite]);

        final persistedRaw = gatedPrefs.getString(
          AiAssistantSettingsController.storageKey,
        );
        expect(persistedRaw, isNotNull);
        final persisted = AiAssistantSettings.fromJson(
          json.decode(persistedRaw!) as Map<String, dynamic>,
        );
        expect(persisted.safetyMargin, equals(0.34));
      },
    );

    test(
      'writeApiKey still persists to SecretStore after controller.dispose() without notifying listeners',
      () async {
        final secretStore = InMemorySecretStore();
        final controller = AiAssistantSettingsController(
          secretStore: secretStore,
          persistToSharedPreferences: false,
        );
        var listenerCalls = 0;
        controller.addListener(() => listenerCalls++);

        controller.dispose();
        expect(controller.isDisposed, isTrue);

        await controller.writeApiKey(
          SecretStoreSlots.parserApiKey,
          'sk-teardown-flush-key',
        );

        expect(
          await secretStore.readApiKey(
            SecretStoreSlots.parserApiKey,
            includeEnvFallback: false,
          ),
          equals('sk-teardown-flush-key'),
        );
        expect(listenerCalls, equals(0));
      },
    );

    test(
      'Quiet Defaults: AI disabled, local Ollama defaults aligned with built-in profiles, no API keys leaked to SharedPreferences',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final prefs = await SharedPreferences.getInstance();
        final secretStore = InMemorySecretStore();
        final controller = AiAssistantSettingsController(
          secretStore: secretStore,
          persistToSharedPreferences: true,
        );
        addTearDown(controller.dispose);

        expect(controller.settings.enabled, isFalse);
        expect(controller.settings.triageEnabled, isFalse);
        expect(
          controller.settings.parserEndpoint.provider,
          equals(LlmProviderType.ollama),
        );
        expect(
          controller.settings.parserEndpoint.modelId,
          equals('qwen3.5:9b'),
        );
        expect(
          controller.settings.triageEndpoint.provider,
          equals(LlmProviderType.ollama),
        );
        expect(
          controller.settings.triageEndpoint.modelId,
          equals('qwen3.5:4b'),
        );
        expect(
          controller.costRegistry.findProfile(
            'ollama',
            controller.settings.parserEndpoint.modelId,
          ),
          isNotNull,
        );
        expect(
          controller.costRegistry.findProfile(
            'ollama',
            controller.settings.triageEndpoint.modelId,
          ),
          isNotNull,
        );
        expect(controller.settings.groupByTopLevelFolder, isTrue);
        expect(
          controller.settings.pathContextMode,
          equals(PathContextMode.relative),
        );

        await controller.writeApiKey(
          SecretStoreSlots.parserApiKey,
          'sk-secret-isolated-123',
        );
        await controller.updateSettings(
          controller.settings.copyWith(enabled: true),
          prefs: prefs,
        );

        expect(
          await controller.readApiKey(
            SecretStoreSlots.parserApiKey,
            includeEnvFallback: false,
          ),
          equals('sk-secret-isolated-123'),
        );
        final storedSettingsRaw = prefs.getString(
          AiAssistantSettingsController.storageKey,
        );
        expect(storedSettingsRaw, isNotNull);
        expect(storedSettingsRaw, isNot(contains('sk-secret-isolated-123')));
      },
    );

    test(
      'fromJson validates/clamps malformed values, handles non-generic maps and huge/fractional maxTotalCalls, and copyWith clear flags reset overrides',
      () {
        final parsed = AiAssistantSettings.fromJson(<String, dynamic>{
          'enabled': true,
          'parserEndpoint': 'invalid-not-a-map',
          'triageEnabled': true,
          'triageEndpoint': 42,
          'groupByTopLevelFolder': false,
          'safetyMargin': 99.0,
          'manualCostRatioOverride': -0.5,
          'manualBypassThresholdOverride': 0.10,
          'pathContextMode': 'unknown_mode',
          'maxTotalCalls': 1e308,
        });

        expect(parsed.enabled, isTrue);
        expect(parsed.triageEnabled, isTrue);
        expect(parsed.groupByTopLevelFolder, isFalse);
        expect(parsed.parserEndpoint.provider, equals(LlmProviderType.ollama));
        expect(parsed.triageEndpoint.provider, equals(LlmProviderType.ollama));
        expect(parsed.safetyMargin, equals(0.50));
        expect(parsed.manualCostRatioOverride, isNull);
        expect(
          parsed.manualBypassThresholdOverride,
          equals(ModelCostRegistry.minBypassThreshold),
        );
        expect(parsed.pathContextMode, equals(PathContextMode.relative));
        expect(
          parsed.maxTotalCalls,
          equals(AiAssistantSettings.maxMaxTotalCalls),
        );

        // Non-bool values fall back to safe defaults; fractional maxTotalCalls falls back to default.
        final coerced = AiAssistantSettings.fromJson(<String, dynamic>{
          'enabled': 'true',
          'triageEnabled': 1,
          'groupByTopLevelFolder': 'false',
          'maxTotalCalls': 1.9,
          'parserEndpoint': <dynamic, dynamic>{
            'provider': 'openAiCompatible',
            'baseUrl': 'https://api.openai.com/v1',
            'modelId': 'gpt-5.4-mini',
            'secretSlot': SecretStoreSlots.parserApiKey,
          },
        });
        expect(coerced.enabled, isFalse);
        expect(coerced.triageEnabled, isFalse);
        expect(coerced.groupByTopLevelFolder, isTrue);
        expect(coerced.maxTotalCalls, equals(200));
        expect(
          coerced.parserEndpoint.provider,
          equals(LlmProviderType.openAiCompatible),
        );
        expect(coerced.parserEndpoint.modelId, equals('gpt-5.4-mini'));

        // Huge negative double maxTotalCalls clamps to minMaxTotalCalls without overflow.
        final hugeNeg = AiAssistantSettings.fromJson(const <String, dynamic>{
          'maxTotalCalls': -1e308,
        });
        expect(
          hugeNeg.maxTotalCalls,
          equals(AiAssistantSettings.minMaxTotalCalls),
        );

        final withOverrides = parsed.copyWith(
          manualCostRatioOverride: 0.25,
          manualBypassThresholdOverride: 0.72,
        );
        expect(withOverrides.manualCostRatioOverride, equals(0.25));
        expect(withOverrides.manualBypassThresholdOverride, equals(0.72));

        final clearedRatio = withOverrides.copyWith(
          clearManualCostRatioOverride: true,
        );
        expect(clearedRatio.manualCostRatioOverride, isNull);
        expect(clearedRatio.manualBypassThresholdOverride, equals(0.72));

        final clearedBoth = clearedRatio.copyWith(
          clearManualBypassThresholdOverride: true,
        );
        expect(clearedBoth.manualCostRatioOverride, isNull);
        expect(clearedBoth.manualBypassThresholdOverride, isNull);
      },
    );

    test(
      'upsertCustomModel, rename cleanup (including case/alias and invalid replacement atomicity), deleteCustomModel, active profiles, pricingProviderId, and currentRoutingMetrics',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final prefs = await SharedPreferences.getInstance();
        final controller = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: true,
        );
        addTearDown(controller.dispose);

        // Local default metrics
        expect(controller.activeParserProfile.isEffectiveLocal, isTrue);
        expect(controller.activeTriageProfile, isNull);
        expect(
          controller.currentRoutingMetrics.parserCostPerTrackUsd,
          equals(0.0),
        );
        expect(
          controller.currentRoutingMetrics.triageCostPerTrackUsd,
          equals(0.0),
        );

        // Upsert custom model and verify persistence
        await controller.upsertCustomModel(
          const ModelCostProfile(
            providerId: 'openai',
            modelId: 'custom-parser-v1',
            displayName: 'Custom Parser V1',
            inputUsdPer1m: 2.0,
            outputUsdPer1m: 8.0,
            isCustom: true,
          ),
          prefs: prefs,
        );
        expect(
          controller.costRegistry.findProfile('openai', 'custom-parser-v1'),
          isNotNull,
        );

        // Invalid replacement must throw ArgumentError WITHOUT deleting the previous profile.
        await expectLater(
          controller.upsertCustomModel(
            const ModelCostProfile(
              providerId: '   ',
              modelId: '',
              displayName: 'Invalid',
              inputUsdPer1m: 1.0,
              outputUsdPer1m: 2.0,
              isCustom: true,
            ),
            previousProviderId: 'openai',
            previousModelId: 'custom-parser-v1',
            prefs: prefs,
          ),
          throwsArgumentError,
        );
        expect(
          controller.costRegistry.findProfile('openai', 'custom-parser-v1'),
          isNotNull,
        );

        // Case-only rename keeps the profile updated cleanly without losing it.
        await controller.upsertCustomModel(
          const ModelCostProfile(
            providerId: 'OpenAI',
            modelId: 'CUSTOM-PARSER-V1',
            displayName: 'Custom Parser V1 Upper',
            inputUsdPer1m: 2.2,
            outputUsdPer1m: 8.8,
            isCustom: true,
          ),
          previousProviderId: 'openai',
          previousModelId: 'custom-parser-v1',
          prefs: prefs,
        );
        expect(
          controller.costRegistry
              .findProfile('openai', 'custom-parser-v1')
              ?.displayName,
          equals('Custom Parser V1 Upper'),
        );

        // Provider alias rename (lmStudio -> lm_studio) keeps the single entry intact.
        await controller.upsertCustomModel(
          const ModelCostProfile(
            providerId: 'lmStudio',
            modelId: 'local-gguf',
            displayName: 'Local GGUF',
            isLocal: true,
            isCustom: true,
          ),
          prefs: prefs,
        );
        await controller.upsertCustomModel(
          const ModelCostProfile(
            providerId: 'lm_studio',
            modelId: 'LOCAL-GGUF',
            displayName: 'Local GGUF Renamed',
            isLocal: true,
            isCustom: true,
          ),
          previousProviderId: 'lmStudio',
          previousModelId: 'local-gguf',
          prefs: prefs,
        );
        expect(
          controller.costRegistry
              .findProfile('lm_studio', 'local-gguf')
              ?.displayName,
          equals('Local GGUF Renamed'),
        );

        // Rename custom model to a new key -> removes previous key
        await controller.upsertCustomModel(
          const ModelCostProfile(
            providerId: 'openai',
            modelId: 'custom-parser-v2',
            displayName: 'Custom Parser V2',
            inputUsdPer1m: 2.5,
            outputUsdPer1m: 10.0,
            isCustom: true,
          ),
          previousProviderId: 'openai',
          previousModelId: 'custom-parser-v1',
          prefs: prefs,
        );
        expect(
          controller.costRegistry.findProfile('openai', 'custom-parser-v1'),
          isNull,
        );
        expect(
          controller.costRegistry.findProfile('openai', 'custom-parser-v2'),
          isNotNull,
        );

        // Configure cloud parser + triage and inspect active profiles + metrics
        await controller.updateSettings(
          const AiAssistantSettings(
            enabled: true,
            triageEnabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'custom-parser-v2',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
            triageEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-5.4-nano',
              secretSlot: SecretStoreSlots.triageApiKey,
            ),
          ),
          prefs: prefs,
        );

        expect(
          controller.activeParserProfile.modelId,
          equals('custom-parser-v2'),
        );
        expect(controller.activeTriageProfile?.modelId, equals('gpt-5.4-nano'));
        final metrics = controller.currentRoutingMetrics;
        expect(metrics.parserCostPerTrackUsd, greaterThan(0.0));
        expect(metrics.triageCostPerTrackUsd, greaterThan(0.0));
        expect(metrics.costRatio, greaterThan(0.0));
        expect(metrics.costRatio, lessThan(1.0));

        // Explicit pricingProviderId on LlmEndpointConfig round-trips JSON and resolves activeParserProfile.
        await controller.upsertCustomModel(
          const ModelCostProfile(
            providerId: 'groq',
            modelId: 'llama-3.3-70b-versatile',
            displayName: 'Groq — Llama 3.3 70B',
            inputUsdPer1m: 0.59,
            outputUsdPer1m: 0.79,
            isCustom: true,
          ),
          prefs: prefs,
        );
        const cfg = LlmEndpointConfig(
          provider: LlmProviderType.openAiCompatible,
          baseUrl: 'https://custom-host.example.com/v1',
          modelId: 'llama-3.3-70b-versatile',
          secretSlot: SecretStoreSlots.parserApiKey,
          pricingProviderId: 'groq',
        );
        final roundTripped = LlmEndpointConfig.fromJson(
          cfg.toJson(),
          fallbackSecretSlot: SecretStoreSlots.parserApiKey,
        );
        expect(roundTripped.pricingProviderId, equals('groq'));
        await controller.updateSettings(
          controller.settings.copyWith(parserEndpoint: roundTripped),
          prefs: prefs,
        );
        expect(controller.activeParserProfile.providerId, equals('groq'));
        expect(controller.activeParserProfile.hasKnownPricing, isTrue);

        // Delete custom model
        await controller.deleteCustomModel(
          'openai',
          'custom-parser-v2',
          prefs: prefs,
        );
        expect(
          controller.costRegistry.findProfile('openai', 'custom-parser-v2'),
          isNull,
        );
      },
    );

    test(
      'mutation epoch prevents in-flight load() from clobbering concurrent upsertCustomModel or deleteCustomModel',
      () async {
        final seededRegistry = ModelCostRegistry();
        seededRegistry.upsertCustomProfile(
          const ModelCostProfile(
            providerId: 'openai',
            modelId: 'stale-model',
            displayName: 'Stale Model',
            inputUsdPer1m: 1.0,
            outputUsdPer1m: 2.0,
            isCustom: true,
          ),
        );
        SharedPreferences.setMockInitialValues(<String, Object>{
          ModelCostRegistry.storageKey: seededRegistry.toJsonString(),
        });

        final controller1 = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: true,
        );
        addTearDown(controller1.dispose);

        final loadFuture1 = controller1.load();
        final upsertFuture = controller1.upsertCustomModel(
          const ModelCostProfile(
            providerId: 'openai',
            modelId: 'fresh-custom-model',
            displayName: 'Fresh Custom Model',
            inputUsdPer1m: 3.0,
            outputUsdPer1m: 9.0,
            isCustom: true,
          ),
        );
        await Future.wait<void>(<Future<void>>[loadFuture1, upsertFuture]);

        expect(controller1.isLoaded, isTrue);
        expect(
          controller1.costRegistry.findProfile('openai', 'fresh-custom-model'),
          isNotNull,
        );

        final preloadedRegistry = ModelCostRegistry();
        preloadedRegistry.upsertCustomProfile(
          const ModelCostProfile(
            providerId: 'openai',
            modelId: 'stale-model',
            displayName: 'Stale Model',
            inputUsdPer1m: 1.0,
            outputUsdPer1m: 2.0,
            isCustom: true,
          ),
        );
        SharedPreferences.setMockInitialValues(<String, Object>{
          ModelCostRegistry.storageKey: preloadedRegistry.toJsonString(),
        });

        final controller2 = AiAssistantSettingsController(
          costRegistry: preloadedRegistry,
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: true,
        );
        addTearDown(controller2.dispose);

        final loadFuture2 = controller2.load();
        final deleteFuture = controller2.deleteCustomModel(
          'openai',
          'stale-model',
        );
        await Future.wait<void>(<Future<void>>[loadFuture2, deleteFuture]);

        expect(controller2.isLoaded, isTrue);
        expect(
          controller2.costRegistry.findProfile('openai', 'stale-model'),
          isNull,
        );
      },
    );

    test(
      'testParserConnection and testTriageConnection skip secretStore reads and send no Authorization header for local providers',
      () async {
        final spyStore = _SpySecretStore()..throwOnRead = true;
        final capturedHeaders = <Map<String, String>>[];
        final mockClient = MockClient((request) async {
          capturedHeaders.add(Map<String, String>.from(request.headers));
          return http.Response('{"data":[]}', 200);
        });
        final parserService = LlmMetadataParserService(httpClient: mockClient);
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.ollama,
              baseUrl: 'http://127.0.0.1:11434/v1',
              modelId: 'qwen3.5:9b',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
            triageEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.lmStudio,
              baseUrl: 'http://127.0.0.1:1234/v1',
              modelId: 'local-model',
              secretSlot: SecretStoreSlots.triageApiKey,
            ),
          ),
          secretStore: spyStore,
          parserService: parserService,
          persistToSharedPreferences: false,
        );
        addTearDown(() {
          controller.dispose();
          parserService.dispose();
          mockClient.close();
        });

        final parserResult = await controller.testParserConnection();
        final triageResult = await controller.testTriageConnection();

        expect(parserResult.ok, isTrue);
        expect(triageResult.ok, isTrue);
        expect(spyStore.readCalls, equals(0));
        expect(capturedHeaders, hasLength(2));
        for (final headers in capturedHeaders) {
          expect(headers.containsKey('Authorization'), isFalse);
          expect(headers.containsKey('authorization'), isFalse);
        }
      },
    );

    test(
      'testParserConnection and testTriageConnection handle cloud API keys, secret store errors, and controller disposal',
      () async {
        final spyStore = _SpySecretStore();
        final capturedHeaders = <Map<String, String>>[];
        final mockClient = MockClient((request) async {
          capturedHeaders.add(Map<String, String>.from(request.headers));
          return http.Response('{"data":[]}', 200);
        });
        final parserService = LlmMetadataParserService(httpClient: mockClient);
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-5.4-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
            triageEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-5.4-nano',
              secretSlot: SecretStoreSlots.triageApiKey,
            ),
          ),
          secretStore: spyStore,
          parserService: parserService,
          persistToSharedPreferences: false,
        );
        addTearDown(() {
          if (!controller.isDisposed) controller.dispose();
          parserService.dispose();
          mockClient.close();
        });

        // 1. Valid cloud API key sends Authorization header.
        await controller.writeApiKey(
          SecretStoreSlots.parserApiKey,
          'sk-cloud-parser',
        );
        final okRes = await controller.testParserConnection();
        expect(okRes.ok, isTrue);
        expect(
          capturedHeaders.single['Authorization'],
          equals('Bearer sk-cloud-parser'),
        );

        // 2. Unreadable SecretStore returns user-facing error without throwing.
        spyStore.throwOnRead = true;
        final errParser = await controller.testParserConnection();
        final errTriage = await controller.testTriageConnection();
        expect(errParser.ok, isFalse);
        expect(errParser.message, contains('Unable to read Parser API key'));
        expect(errTriage.ok, isFalse);
        expect(errTriage.message, contains('Unable to read Triage API key'));
        spyStore.throwOnRead = false;

        // 3. Disposing while readApiKey is in-flight cancels before touching parserService.
        final readGate = Completer<void>();
        spyStore.readGate = readGate;
        final callsBeforeDispose = capturedHeaders.length;
        final pendingTest = controller.testParserConnection();
        await Future<void>.delayed(Duration.zero);
        controller.dispose();
        readGate.complete();
        final cancelledMidFlight = await pendingTest;
        expect(cancelledMidFlight.ok, isFalse);
        expect(cancelledMidFlight.message, contains('disposed'));
        expect(capturedHeaders.length, equals(callsBeforeDispose));

        // 4. Calling testParserConnection / testTriageConnection after dispose returns cleanly.
        final afterDisposeParser = await controller.testParserConnection();
        final afterDisposeTriage = await controller.testTriageConnection();
        expect(afterDisposeParser.ok, isFalse);
        expect(afterDisposeTriage.ok, isFalse);
        expect(capturedHeaders.length, equals(callsBeforeDispose));
      },
    );

    test(
      'readApiKey and deleteApiKey serialize behind in-flight writeApiKey, failed writes do not poison subsequent operations, and invalid slots throw ArgumentError',
      () async {
        final spyStore = _SpySecretStore();
        final controller = AiAssistantSettingsController(
          secretStore: spyStore,
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        // Invalid slot names fail fast before queuing.
        await expectLater(
          controller.readApiKey('../bad-slot'),
          throwsArgumentError,
        );
        await expectLater(
          controller.writeApiKey('-flag', 'sk-x'),
          throwsArgumentError,
        );
        await expectLater(controller.deleteApiKey(''), throwsArgumentError);

        // 1. Start a blocked write on parserApiKey, then immediately read it.
        final gate1 = Completer<void>();
        spyStore.writeGate = gate1;

        final writeFuture = controller.writeApiKey(
          SecretStoreSlots.parserApiKey,
          'sk-fresh-key',
        );
        final readFuture = controller.readApiKey(
          SecretStoreSlots.parserApiKey,
          includeEnvFallback: false,
        );

        await Future<void>.delayed(Duration.zero);
        expect(spyStore.readCalls, equals(0));

        gate1.complete();
        await writeFuture;
        final readValue = await readFuture;
        expect(readValue, equals('sk-fresh-key'));
        expect(
          spyStore.events.indexOf('write_end:parser_api_key:sk-fresh-key'),
          lessThan(spyStore.events.indexOf('read:parser_api_key')),
        );

        // 2. deleteApiKey serializes behind an in-flight write on the same slot.
        final gateDelete = Completer<void>();
        spyStore.writeGate = gateDelete;
        final writeBeforeDelete = controller.writeApiKey(
          SecretStoreSlots.parserApiKey,
          'sk-temp',
        );
        final deleteFuture = controller.deleteApiKey(
          SecretStoreSlots.parserApiKey,
        );
        gateDelete.complete();
        await Future.wait<void>(<Future<void>>[
          writeBeforeDelete,
          deleteFuture,
        ]);
        expect(
          await controller.readApiKey(
            SecretStoreSlots.parserApiKey,
            includeEnvFallback: false,
          ),
          isNull,
        );

        // 3. A failing write propagates its error without poisoning subsequent writes/reads.
        final gate2 = Completer<void>();
        spyStore.writeGate = gate2;
        spyStore.throwNextWrite = true;

        final failingWrite = controller.writeApiKey(
          SecretStoreSlots.parserApiKey,
          'sk-broken',
        );
        final recoveryWrite = controller.writeApiKey(
          SecretStoreSlots.parserApiKey,
          'sk-recovered',
        );
        final recoveryRead = controller.readApiKey(
          SecretStoreSlots.parserApiKey,
          includeEnvFallback: false,
        );

        gate2.complete();
        await expectLater(failingWrite, throwsStateError);
        await recoveryWrite;
        expect(await recoveryRead, equals('sk-recovered'));
      },
    );

    test(
      'persists/sanitizes maxTotalCalls & maxEstimatedUsd with equality, and corrupt or missing settings JSON preserves costRegistry state',
      () async {
        // 1. Defaults match AdaptiveTriageConfig.
        const defaults = AiAssistantSettings();
        expect(defaults.maxTotalCalls, equals(200));
        expect(defaults.maxEstimatedUsd, equals(5.0));
        expect(defaults, equals(const AiAssistantSettings()));
        expect(defaults.hashCode, equals(const AiAssistantSettings().hashCode));

        // 2. copyWith, equality, and JSON round-trip.
        final custom = defaults.copyWith(
          maxTotalCalls: 500,
          maxEstimatedUsd: 12.5,
        );
        expect(custom, isNot(equals(defaults)));
        expect(AiAssistantSettings.fromJson(custom.toJson()), equals(custom));

        // 3. Sanitization clamps out-of-range and non-finite budget caps.
        final clampedLow = defaults
            .copyWith(maxTotalCalls: -5, maxEstimatedUsd: 0.0)
            .sanitized();
        expect(clampedLow.maxTotalCalls, equals(1));
        expect(clampedLow.maxEstimatedUsd, equals(0.01));

        final clampedHigh = defaults
            .copyWith(maxTotalCalls: 999999, maxEstimatedUsd: 99999.0)
            .sanitized();
        expect(clampedHigh.maxTotalCalls, equals(10000));
        expect(clampedHigh.maxEstimatedUsd, equals(1000.0));

        final nonFinite = AiAssistantSettings.fromJson(<String, dynamic>{
          'maxTotalCalls': double.nan,
          'maxEstimatedUsd': double.infinity,
        });
        expect(nonFinite.maxTotalCalls, equals(200));
        expect(nonFinite.maxEstimatedUsd, equals(5.0));

        // 4. Corrupt settings JSON must NOT prevent costRegistry from loading or wipe its manualCostRatioOverride.
        final seedRegistry = ModelCostRegistry(manualCostRatioOverride: 0.18);
        seedRegistry.upsertCustomProfile(
          const ModelCostProfile(
            providerId: 'openai',
            modelId: 'my-saved-model',
            displayName: 'My Saved Model',
            inputUsdPer1m: 1.25,
            outputUsdPer1m: 2.5,
          ),
        );
        SharedPreferences.setMockInitialValues(<String, Object>{
          AiAssistantSettingsController.storageKey: '{corrupt-json',
          ModelCostRegistry.storageKey: seedRegistry.toJsonString(),
        });
        final prefs = await SharedPreferences.getInstance();
        final controller = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
        );
        addTearDown(controller.dispose);

        await controller.load(prefs);
        expect(controller.isLoaded, isTrue);
        expect(controller.costRegistry.manualCostRatioOverride, equals(0.18));
        expect(controller.settings.manualCostRatioOverride, equals(0.18));
        final loaded = controller.costRegistry.resolveProfileForEndpoint(
          providerId: 'openai',
          modelId: 'my-saved-model',
        );
        expect(loaded.isCustom, isTrue);
        expect(loaded.inputUsdPer1m, equals(1.25));
      },
    );

    test(
      'constructor hydrates manualCostRatioOverride from injected costRegistry when initialSettings is null',
      () async {
        final registry = ModelCostRegistry(manualCostRatioOverride: 0.42);
        final controller = AiAssistantSettingsController(
          costRegistry: registry,
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        expect(controller.settings.manualCostRatioOverride, equals(0.42));
        expect(controller.currentRoutingMetrics.usedManualCostRatio, isTrue);
        expect(controller.currentRoutingMetrics.costRatio, closeTo(0.42, 1e-9));

        await controller.updateSettings(
          controller.settings.copyWith(enabled: true),
        );
        expect(controller.settings.manualCostRatioOverride, equals(0.42));
        expect(registry.manualCostRatioOverride, equals(0.42));
      },
    );

    test(
      'load() preserves costRegistry override when settings key is missing or non-String, and clears stale registry override when loaded settings has null',
      () async {
        // 1. Missing settings key preserves persisted costRegistry.manualCostRatioOverride.
        final seedMissing = ModelCostRegistry(manualCostRatioOverride: 0.27);
        SharedPreferences.setMockInitialValues(<String, Object>{
          ModelCostRegistry.storageKey: seedMissing.toJsonString(),
        });
        final prefsMissing = await SharedPreferences.getInstance();
        final c1 = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
        );
        addTearDown(c1.dispose);
        await c1.load(prefsMissing);
        expect(c1.costRegistry.manualCostRatioOverride, equals(0.27));
        expect(c1.settings.manualCostRatioOverride, equals(0.27));

        // 2. Non-String value at storageKey is ignored cleanly without throwing.
        SharedPreferences.setMockInitialValues(<String, Object>{
          AiAssistantSettingsController.storageKey: 12345,
          ModelCostRegistry.storageKey: seedMissing.toJsonString(),
        });
        final prefsNonString = await SharedPreferences.getInstance();
        final c2 = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
        );
        addTearDown(c2.dispose);
        await c2.load(prefsNonString);
        expect(c2.isLoaded, isTrue);
        expect(c2.costRegistry.manualCostRatioOverride, equals(0.27));
        expect(c2.settings.manualCostRatioOverride, equals(0.27));

        // 3. Valid loaded settings with manualCostRatioOverride == null clears stale registry override.
        SharedPreferences.setMockInitialValues(<String, Object>{
          AiAssistantSettingsController.storageKey: json.encode(
            const AiAssistantSettings(enabled: true).toJson(),
          ),
          ModelCostRegistry.storageKey: seedMissing.toJsonString(),
        });
        final prefsClear = await SharedPreferences.getInstance();
        final c3 = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
        );
        addTearDown(c3.dispose);
        await c3.load(prefsClear);
        expect(c3.settings.enabled, isTrue);
        expect(c3.settings.manualCostRatioOverride, isNull);
        expect(c3.costRegistry.manualCostRatioOverride, isNull);
      },
    );

    test(
      'testParserConnection sends x-goog-api-key header for Gemini endpoints',
      () async {
        final spyStore = _SpySecretStore();
        final capturedHeaders = <Map<String, String>>[];
        final mockClient = MockClient((request) async {
          capturedHeaders.add(Map<String, String>.from(request.headers));
          return http.Response('{"models":[]}', 200);
        });
        final parserService = LlmMetadataParserService(httpClient: mockClient);
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.gemini,
              baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
              modelId: 'gemini-3.1-flash-lite',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: spyStore,
          parserService: parserService,
          persistToSharedPreferences: false,
        );
        addTearDown(() {
          controller.dispose();
          parserService.dispose();
          mockClient.close();
        });

        await controller.writeApiKey(
          SecretStoreSlots.parserApiKey,
          'AIza-test-gemini-key',
        );
        final res = await controller.testParserConnection();
        expect(res.ok, isTrue);
        expect(
          capturedHeaders.single['x-goog-api-key'],
          equals('AIza-test-gemini-key'),
        );
        expect(capturedHeaders.single.containsKey('Authorization'), isFalse);
      },
    );

    test(
      'load() reconciles manualCostRatioOverride synchronously without async gap before concurrent upsertCustomModel',
      () async {
        const customProfile = ModelCostProfile(
          providerId: 'openai',
          modelId: 'custom-sync-model',
          displayName: 'Custom Sync Model',
          inputUsdPer1m: 1.0,
          outputUsdPer1m: 2.0,
          isCustom: true,
        );

        // Case A: valid settings (manualCostRatioOverride == null) + stale registry override (0.27).
        final staleRegistry = ModelCostRegistry(manualCostRatioOverride: 0.27);
        SharedPreferences.setMockInitialValues(<String, Object>{
          AiAssistantSettingsController.storageKey: json.encode(
            const AiAssistantSettings(enabled: true).toJson(),
          ),
          ModelCostRegistry.storageKey: staleRegistry.toJsonString(),
        });
        final prefsA = await SharedPreferences.getInstance();
        final cA = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
        );
        addTearDown(cA.dispose);

        final loadA = cA.load(prefsA);
        final upsertA = cA.upsertCustomModel(customProfile, prefs: prefsA);
        await Future.wait<void>(<Future<void>>[loadA, upsertA]);

        expect(cA.settings.manualCostRatioOverride, isNull);
        expect(cA.costRegistry.manualCostRatioOverride, isNull);
        expect(cA.currentRoutingMetrics.usedManualCostRatio, isFalse);

        // Case B: missing settings key + persisted registry override (0.27).
        SharedPreferences.setMockInitialValues(<String, Object>{
          ModelCostRegistry.storageKey: staleRegistry.toJsonString(),
        });
        final prefsB = await SharedPreferences.getInstance();
        final cB = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
        );
        addTearDown(cB.dispose);

        final loadB = cB.load(prefsB);
        final upsertB = cB.upsertCustomModel(customProfile, prefs: prefsB);
        await Future.wait<void>(<Future<void>>[loadB, upsertB]);

        expect(cB.settings.manualCostRatioOverride, equals(0.27));
        expect(cB.costRegistry.manualCostRatioOverride, equals(0.27));
        expect(cB.currentRoutingMetrics.usedManualCostRatio, isTrue);
      },
    );

    test(
      'load() awaits in-flight persistence so concurrent updateSettings is never overwritten by stale storage',
      () async {
        final gatedPrefs = _GatedSharedPreferences();
        await gatedPrefs.setString(
          AiAssistantSettingsController.storageKey,
          json.encode(
            const AiAssistantSettings(
              enabled: false,
              safetyMargin: 0.10,
            ).toJson(),
          ),
        );

        final controller = AiAssistantSettingsController(
          secretStore: InMemorySecretStore(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        final writeGate = Completer<void>();
        gatedPrefs.nextSetStringGate = writeGate;

        final writeFuture = controller.updateSettings(
          const AiAssistantSettings(enabled: true, safetyMargin: 0.34),
          prefs: gatedPrefs,
        );
        final loadFuture = controller.load(gatedPrefs);

        await Future<void>.delayed(Duration.zero);
        expect(controller.settings.safetyMargin, closeTo(0.34, 1e-9));

        writeGate.complete();
        await Future.wait<void>(<Future<void>>[writeFuture, loadFuture]);

        expect(controller.settings.enabled, isTrue);
        expect(controller.settings.safetyMargin, closeTo(0.34, 1e-9));
        final persisted = AiAssistantSettings.fromJson(
          json.decode(
                gatedPrefs.getString(AiAssistantSettingsController.storageKey)!,
              )
              as Map<String, dynamic>,
        );
        expect(persisted.enabled, isTrue);
        expect(persisted.safetyMargin, closeTo(0.34, 1e-9));
      },
    );
  });
}

class _GatedSharedPreferences implements SharedPreferences {
  final Map<String, Object> _store = <String, Object>{};
  Completer<void>? nextSetStringGate;

  @override
  Object? get(String key) => _store[key];

  @override
  String? getString(String key) {
    final v = _store[key];
    return v is String ? v : null;
  }

  @override
  Future<bool> setString(String key, String value) async {
    final gate = nextSetStringGate;
    if (gate != null) {
      nextSetStringGate = null;
      await gate.future;
    }
    _store[key] = value;
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SpySecretStore implements SecretStore {
  final Map<String, String> _values = <String, String>{};
  int readCalls = 0;
  bool throwOnRead = false;
  bool throwNextWrite = false;
  Completer<void>? writeGate;
  Completer<void>? readGate;
  final List<String> events = <String>[];

  @override
  Future<String?> readApiKey(
    String slot, {
    bool includeEnvFallback = true,
  }) async {
    readCalls++;
    events.add('read:$slot');
    final gate = readGate;
    if (gate != null) {
      readGate = null;
      await gate.future;
    }
    if (throwOnRead) {
      throw StateError('unreadable secret store');
    }
    return _values[slot];
  }

  @override
  Future<void> writeApiKey(String slot, String? key) async {
    events.add('write_start:$slot:${key ?? "null"}');
    final gate = writeGate;
    if (gate != null) {
      writeGate = null;
      await gate.future;
    }
    if (throwNextWrite) {
      throwNextWrite = false;
      events.add('write_error:$slot');
      throw StateError('disk full');
    }
    if (key == null || key.trim().isEmpty) {
      _values.remove(slot);
    } else {
      _values[slot] = key.trim();
    }
    events.add('write_end:$slot:${key ?? "null"}');
  }

  @override
  Future<void> deleteApiKey(String slot) => writeApiKey(slot, null);
}
