// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/widgets/lyra_card.dart';
import 'package:ui/design_system/widgets/lyra_switch.dart';
import 'package:ui/design_system/widgets/lyra_toast.dart';
import 'package:ui/features/metadata_engine/adaptive_triage_router.dart'
    show CancellationToken;
import 'package:ui/features/metadata_engine/ai_assistant_settings.dart';
import 'package:ui/features/metadata_engine/llm_metadata_parser_service.dart';
import 'package:ui/features/metadata_engine/model_cost_registry.dart';
import 'package:ui/features/metadata_engine/secret_store.dart';
import 'package:ui/features/settings/services/preferences_service.dart';
import 'package:ui/features/settings/settings_view.dart';
import 'package:ui/features/settings/widgets/settings_ai_section.dart';
import 'package:ui/main.dart';

class _RecordingSecretStore implements SecretStore {
  final Map<String, String> _values = <String, String>{};
  final Map<String, String> envFallbacks = <String, String>{};
  bool failNextWrite = false;
  bool failAllWrites = false;
  bool failDeleteWrites = false;
  bool Function(String slot, String? apiKey)? failWriteWhen;
  Completer<void>? readDelay;
  Completer<void>? writeDelay;
  final List<String> readLog = <String>[];
  final List<String> writeLog = <String>[];

  _RecordingSecretStore([Map<String, String>? initial]) {
    if (initial != null) {
      _values.addAll(initial);
    }
  }

  String? operator [](String slot) => _values[slot];

  @override
  Future<String?> readApiKey(
    String slot, {
    bool includeEnvFallback = true,
  }) async {
    validateSecretStoreSlot(slot);
    readLog.add('$slot(env=$includeEnvFallback)');
    if (readDelay != null) {
      await readDelay!.future;
    }
    final stored = _values[slot];
    if (stored != null && stored.isNotEmpty) return stored;
    if (includeEnvFallback) {
      return envFallbacks[slot];
    }
    return null;
  }

  @override
  Future<void> writeApiKey(String slot, String? apiKey) async {
    validateSecretStoreSlot(slot);
    writeLog.add('$slot=${apiKey ?? "<null>"}');
    if (writeDelay != null) {
      await writeDelay!.future;
    }
    if (failAllWrites ||
        failNextWrite ||
        (failDeleteWrites && apiKey == null) ||
        (failWriteWhen?.call(slot, apiKey) ?? false)) {
      failNextWrite = false;
      throw StateError('Simulated secret store write failure');
    }
    final trimmed = apiKey?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      _values.remove(slot);
    } else {
      _values[slot] = trimmed;
    }
  }

  @override
  Future<void> deleteApiKey(String slot) => writeApiKey(slot, null);
}

class _ThrowingSecretStore implements SecretStore {
  @override
  Future<String?> readApiKey(
    String slot, {
    bool includeEnvFallback = true,
  }) async {
    throw const FileSystemException(
      'Permission denied',
      '/secret/ai_secrets.json',
    );
  }

  @override
  Future<void> writeApiKey(String slot, String? key) async {
    throw const FileSystemException(
      'Read-only file system',
      '/secret/ai_secrets.json',
    );
  }

  @override
  Future<void> deleteApiKey(String slot) async {
    throw const FileSystemException(
      'Read-only file system',
      '/secret/ai_secrets.json',
    );
  }
}

class _FakeParserService extends LlmMetadataParserService {
  int testConnectionCalls = 0;
  LlmEndpointConfig? lastTestedEndpoint;
  String? lastTestedApiKey;
  ConnectionTestResult nextResult = const ConnectionTestResult(
    ok: true,
    message: 'Connected successfully.',
  );

  @override
  Future<ConnectionTestResult> testConnection(
    LlmEndpointConfig endpoint, {
    String? apiKey,
    CancellationToken? cancellationToken,
  }) async {
    testConnectionCalls++;
    lastTestedEndpoint = endpoint;
    lastTestedApiKey = apiKey;
    return nextResult;
  }
}

class _FailingRegistryController extends AiAssistantSettingsController {
  bool failUpsert = false;
  bool failDelete = false;
  String failureMessage = 'INTERNAL_SECRET_STACK_DETAIL_XYZ';

  _FailingRegistryController({
    super.initialSettings,
    super.secretStore,
    super.parserService,
    super.costRegistry,
  }) : super(persistToSharedPreferences: false);

  @override
  Future<void> upsertCustomModel(
    ModelCostProfile profile, {
    String? previousProviderId,
    String? previousModelId,
    SharedPreferences? prefs,
  }) async {
    if (failUpsert) {
      throw StateError(failureMessage);
    }
    return super.upsertCustomModel(
      profile,
      previousProviderId: previousProviderId,
      previousModelId: previousModelId,
      prefs: prefs,
    );
  }

  @override
  Future<void> deleteCustomModel(
    String providerId,
    String modelId, {
    SharedPreferences? prefs,
  }) async {
    if (failDelete) {
      throw StateError(failureMessage);
    }
    return super.deleteCustomModel(providerId, modelId, prefs: prefs);
  }
}

class _HookedUpdateController extends AiAssistantSettingsController {
  Future<void> Function(AiAssistantSettings next)? onUpdateSettings;

  _HookedUpdateController({
    super.initialSettings,
    super.secretStore,
    super.parserService,
  }) : super(persistToSharedPreferences: false);

  @override
  Future<void> updateSettings(
    AiAssistantSettings next, {
    SharedPreferences? prefs,
  }) async {
    await super.updateSettings(next, prefs: prefs);
    await onUpdateSettings?.call(next);
  }
}

Widget _wrapApp(
  Widget child, {
  PreferencesService? prefs,
  Brightness brightness = Brightness.dark,
  LyraPerformanceConfig performance = const LyraPerformanceConfig.high(),
  bool? disableAnimations,
  TextScaler? textScaler,
  EdgeInsets? viewInsets,
}) {
  final effectivePrefs = prefs ?? InMemoryPreferencesService();
  final isDark = brightness == Brightness.dark;
  final themeModeNotifier = ValueNotifier<ThemeMode>(
    isDark ? ThemeMode.dark : ThemeMode.light,
  );
  const factory = ShadcnFactory();
  final toastController = LyraToastController(
    preferencesService: effectivePrefs,
  );
  final tokens = deriveLyraThemeTokens(effectivePrefs.accentColor, isDark);
  final colorScheme = deriveShadColorScheme(
    effectivePrefs.accentColor,
    brightness,
  );

  Widget content = ShadTheme(
    data: ShadThemeData(brightness: brightness, colorScheme: colorScheme),
    child: LyraDesignSystemScope(
      factory: factory,
      tokens: tokens,
      themeModeNotifier: themeModeNotifier,
      performance: performance,
      child: LyraToastScope(
        controller: toastController,
        child: Scaffold(body: child),
      ),
    ),
  );

  return ShadApp(
    debugShowCheckedModeBanner: false,
    builder:
        (disableAnimations != null || textScaler != null || viewInsets != null)
        ? (context, appChild) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: disableAnimations,
              textScaler: textScaler,
              viewInsets: viewInsets,
            ),
            child: appChild ?? const SizedBox.shrink(),
          )
        : null,
    home: content,
  );
}

Widget _wrapAiSection(
  AiAssistantSettingsController controller, {
  Brightness brightness = Brightness.dark,
  LyraPerformanceConfig performance = const LyraPerformanceConfig.high(),
  bool? disableAnimations,
  TextScaler? textScaler,
  EdgeInsets? viewInsets,
}) {
  final prefs = InMemoryPreferencesService();
  final tokens = deriveLyraThemeTokens(
    prefs.accentColor,
    brightness == Brightness.dark,
  );
  return _wrapApp(
    SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: SettingsAiSection(tokens: tokens, controller: controller),
    ),
    prefs: prefs,
    brightness: brightness,
    performance: performance,
    disableAnimations: disableAnimations,
    textScaler: textScaler,
    viewInsets: viewInsets,
  );
}

Finder _editableForKey(String keyName) => find.descendant(
  of: find.byKey(ValueKey(keyName)).first,
  matching: find.byType(EditableText),
);

Future<void> _enterTextInKey(
  WidgetTester tester,
  String keyName,
  String text,
) async {
  final outer = find.byKey(ValueKey(keyName)).first;
  await tester.ensureVisible(outer);
  await tester.pumpAndSettle();
  await tester.enterText(_editableForKey(keyName), text);
  await tester.pump();
}

void main() {
  group('SettingsView AI Assistant wiring', () {
    testWidgets(
      'opens initialSection aiAssistant and honors sectionRequestRevision',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final prefs = InMemoryPreferencesService();
        final controller = AiAssistantSettingsController(
          secretStore: _RecordingSecretStore(),
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _wrapApp(
            SettingsView(
              preferencesService: prefs,
              aiSettingsController: controller,
              initialSection: SettingsNavSection.aiAssistant,
              sectionRequestRevision: 1,
            ),
            prefs: prefs,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('AI Metadata Assistant'), findsOneWidget);

        // Navigate away to Appearance.
        await tester.tap(find.text('Appearance').first);
        await tester.pumpAndSettle();
        expect(find.text('AI Metadata Assistant'), findsNothing);

        // Bump sectionRequestRevision to jump back to AI Assistant.
        await tester.pumpWidget(
          _wrapApp(
            SettingsView(
              preferencesService: prefs,
              aiSettingsController: controller,
              initialSection: SettingsNavSection.aiAssistant,
              sectionRequestRevision: 2,
            ),
            prefs: prefs,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('AI Metadata Assistant'), findsOneWidget);
        // Injected controller must not be disposed while mounted or unmounted.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(controller.isDisposed, isFalse);
      },
    );
  });

  group('SettingsAiSection validation and privacy', () {
    testWidgets(
      'privacy notice dynamically reflects PathContextMode.relative vs full',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            pathContextMode: PathContextMode.relative,
          ),
          secretStore: _RecordingSecretStore(),
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        final noticeFinder = find.byKey(
          const ValueKey('ai_privacy_notice_text'),
        );
        expect(
          tester.widget<Text>(noticeFinder).data,
          contains('relative file paths/filenames'),
        );

        await controller.updateSettings(
          controller.settings.copyWith(pathContextMode: PathContextMode.full),
        );
        await tester.pumpAndSettle();

        expect(
          tester.widget<Text>(noticeFinder).data,
          contains('full file paths/filenames'),
        );
      },
    );

    testWidgets(
      'manualBypassThresholdOverride accepts 0.0 disable-triage sentinel without error or clamping',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(enabled: true),
          secretStore: _RecordingSecretStore(),
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        await _enterTextInKey(tester, 'ai_manual_threshold_input', '0');
        await tester.pumpAndSettle();

        expect(controller.settings.manualBypassThresholdOverride, 0.0);
        expect(
          find.byKey(const ValueKey('ai_manual_threshold_error_text')),
          findsNothing,
        );

        await _enterTextInKey(tester, 'ai_manual_threshold_input', '0.00');
        await tester.pumpAndSettle();

        expect(controller.settings.manualBypassThresholdOverride, 0.0);
        expect(
          find.byKey(const ValueKey('ai_manual_threshold_error_text')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'out-of-range numeric inputs show validation error without persisting clamped values and revert on blur',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            manualCostRatioOverride: 0.25,
            manualBypassThresholdOverride: 0.70,
            maxTotalCalls: 50,
            maxEstimatedUsd: 2.50,
          ),
          secretStore: _RecordingSecretStore(),
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        // Out-of-range ratio 1.50 must not overwrite 0.25.
        await _enterTextInKey(tester, 'ai_manual_ratio_input', '1.50');
        await tester.pump();
        expect(controller.settings.manualCostRatioOverride, 0.25);
        expect(
          find.byKey(const ValueKey('ai_manual_ratio_error_text')),
          findsOneWidget,
        );

        // Out-of-range threshold 0.25 must not overwrite 0.70.
        await _enterTextInKey(tester, 'ai_manual_threshold_input', '0.25');
        await tester.pump();
        expect(controller.settings.manualBypassThresholdOverride, 0.70);
        expect(
          find.byKey(const ValueKey('ai_manual_threshold_error_text')),
          findsOneWidget,
        );

        // Out-of-range maxEstimatedUsd 0 must not overwrite 2.50.
        await _enterTextInKey(tester, 'ai_max_estimated_usd_input', '0');
        await tester.pump();
        expect(controller.settings.maxEstimatedUsd, 2.50);
        expect(
          find.byKey(const ValueKey('ai_max_estimated_usd_error_text')),
          findsOneWidget,
        );

        // Blur resets invalid fields back to persisted valid values.
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('ai_manual_ratio_error_text')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('ai_manual_threshold_error_text')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('ai_max_estimated_usd_error_text')),
          findsNothing,
        );
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_manual_ratio_input'))
              .controller
              .text,
          '0.25',
        );
        expect(
          tester
              .widget<EditableText>(
                _editableForKey('ai_manual_threshold_input'),
              )
              .controller
              .text,
          '0.70',
        );
        expect(
          tester
              .widget<EditableText>(
                _editableForKey('ai_max_estimated_usd_input'),
              )
              .controller
              .text,
          '2.50',
        );
      },
    );
  });

  group('SettingsAiSection secret isolation and lifecycle', () {
    testWidgets(
      'cloud Base URL typing does not wipe API key until blur, and origin change on blur clears key',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-secret',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
              pricingProviderId: 'openai',
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        // Mid-edit typo while focused must NOT wipe secret or pricingProviderId.
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.openai.co/v1',
        );
        await tester.pump(const Duration(milliseconds: 50));
        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-openai-secret');
        expect(controller.settings.parserEndpoint.pricingProviderId, 'openai');

        // Commit a different cloud origin and blur -> secret & pricingProviderId cleared.
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        expect(secrets[SecretStoreSlots.parserApiKey], isNull);
        expect(controller.settings.parserEndpoint.pricingProviderId, isNull);
      },
    );

    testWidgets(
      'failed secret clear during origin change aborts Test Connection without sending old key',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-old-provider',
        });
        final parserService = _FakeParserService();
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: secrets,
          parserService: parserService,
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        secrets.failAllWrites = true;
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );

        // Clicking Test Connection must abort because clearing the old key failed.
        final testBtn = find
            .byKey(const ValueKey('ai_parser_test_connection_btn'))
            .first;
        await tester.ensureVisible(testBtn);
        await tester.tap(testBtn);
        await tester.pumpAndSettle();

        expect(parserService.testConnectionCalls, 0);
        expect(find.textContaining('Connection test aborted'), findsOneWidget);
      },
    );

    testWidgets(
      'external controller.updateSettings origin change clears stored API key',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-old-host',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        await controller.updateSettings(
          controller.settings.copyWith(
            parserEndpoint: controller.settings.parserEndpoint.copyWith(
              baseUrl: 'https://api.anthropic.com/v1',
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(secrets[SecretStoreSlots.parserApiKey], isNull);
      },
    );

    testWidgets(
      'respects custom endpoint.secretSlot for hydration and saving',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const customSlot = 'custom_parser_slot';
        final secrets = _RecordingSecretStore(<String, String>{
          customSlot: 'sk-custom-initial',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: customSlot,
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-custom-new',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        expect(secrets[customSlot], 'sk-custom-new');
        expect(secrets[SecretStoreSlots.parserApiKey], isNull);
      },
    );

    testWidgets(
      'focusing API key field during initial hydration still hydrates on blur if unedited',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final readCompleter = Completer<void>();
        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-delayed-hydration',
        })..readDelay = readCompleter;
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pump();

        // Focus API key field before hydration finishes.
        await tester.tap(_editableForKey('ai_parser_apikey_input'));
        await tester.pump();

        // Complete hydration while focused.
        readCompleter.complete();
        await tester.pumpAndSettle();

        // Blur without typing -> field should now populate with persisted key.
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        final editable = tester.widget<EditableText>(
          find.descendant(
            of: find.byKey(const ValueKey('ai_parser_apikey_input')).first,
            matching: find.byType(EditableText),
          ),
        );
        expect(editable.controller.text, 'sk-delayed-hydration');
      },
    );
    testWidgets(
      'controller swap does not clobber API key typed immediately after swap',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secretsA = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-controller-a',
        });
        final secretsB = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-controller-b',
        });
        final controllerA = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: secretsA,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        final controllerB = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: secretsB,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controllerA.dispose);
        addTearDown(controllerB.dispose);

        await tester.pumpWidget(_wrapAiSection(controllerA));
        await tester.pumpAndSettle();

        // Swap to controllerB and immediately type a new key before microtasks settle.
        await tester.pumpWidget(_wrapAiSection(controllerB));
        await tester.enterText(
          _editableForKey('ai_parser_apikey_input'),
          'sk-fresh-after-swap',
        );
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpAndSettle();

        expect(secretsB[SecretStoreSlots.parserApiKey], 'sk-fresh-after-swap');
      },
    );
  });

  group('SettingsAiSection Model Cost Registry & Dialog', () {
    testWidgets(
      'preserves sub-micro-dollar rates without truncating to 0.00 on display or edit round-trip',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final registry = ModelCostRegistry();
        registry.upsertCustomProfile(
          const ModelCostProfile(
            providerId: 'openai',
            modelId: 'nano-ultra-cheap',
            displayName: 'Nano Cheap',
            inputUsdPer1m: 0.0000004,
            outputUsdPer1m: 0.0000008,
            isLocal: false,
            isCustom: true,
          ),
        );
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(enabled: true),
          costRegistry: registry,
          secretStore: _RecordingSecretStore(),
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        // Should NOT render as $0.00 for a paid sub-micro-dollar model.
        expect(find.text('\$0.0000004'), findsOneWidget);

        // Open edit dialog and save without changing costs -> rate preserved.
        final editBtn = find.byKey(
          const ValueKey('edit_model_openai::nano-ultra-cheap'),
        );
        await tester.ensureVisible(editBtn);
        await tester.tap(editBtn);
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('custom_model_save_btn')).first,
        );
        await tester.pumpAndSettle();

        final saved = registry.findProfile('openai', 'nano-ultra-cheap');
        expect(saved, isNotNull);
        expect(saved!.inputUsdPer1m, closeTo(4e-7, 1e-12));
        expect(saved.outputUsdPer1m, closeTo(8e-7, 1e-12));
      },
    );

    testWidgets(
      'ModelCostEditorDialog locks Local Model ON for local providers and hides cost fields',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(enabled: true),
          secretStore: _RecordingSecretStore(),
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        final addBtn = find
            .byKey(const ValueKey('ai_add_custom_model_btn'))
            .first;
        await tester.ensureVisible(addBtn);
        await tester.tap(addBtn);
        await tester.pumpAndSettle();

        // Initially provider is 'openai' -> cost inputs visible and local switch enabled.
        expect(
          find.byKey(const ValueKey('custom_model_input_cost')),
          findsWidgets,
        );
        final initialLocalSwitch = tester.widget<LyraSwitch>(
          find.ancestor(
            of: find.byKey(const ValueKey('custom_model_local_switch')),
            matching: find.byType(LyraSwitch),
          ),
        );
        expect(initialLocalSwitch.enabled, isTrue);
        expect(initialLocalSwitch.value, isFalse);

        // Change provider to 'ollama' -> cost inputs hidden and local switch locked ON & disabled.
        await tester.enterText(
          _editableForKey('custom_model_provider_input'),
          'ollama',
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('custom_model_input_cost')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('custom_model_output_cost')),
          findsNothing,
        );
        final lockedLocalSwitch = tester.widget<LyraSwitch>(
          find.ancestor(
            of: find.byKey(const ValueKey('custom_model_local_switch')),
            matching: find.byType(LyraSwitch),
          ),
        );
        expect(lockedLocalSwitch.enabled, isFalse);
        expect(lockedLocalSwitch.value, isTrue);
      },
    );

    testWidgets('renders cleanly on narrow viewport without overflow', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final controller = AiAssistantSettingsController(
        initialSettings: const AiAssistantSettings(
          enabled: true,
          triageEnabled: true,
        ),
        secretStore: _RecordingSecretStore(),
        parserService: _FakeParserService(),
        persistToSharedPreferences: false,
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(_wrapAiSection(controller));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });

  group('Stage 2 regressions: isolation, precision, and dialog state', () {
    testWidgets(
      'unmounting while cloud Base URL is focused with changed origin still clears stored API key',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-secret',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
              pricingProviderId: 'openai',
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        // Type new origin without blurring, then unmount immediately.
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-openai-secret');

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();

        expect(secrets[SecretStoreSlots.parserApiKey], isNull);
        expect(controller.settings.parserEndpoint.pricingProviderId, isNull);
      },
    );

    testWidgets(
      'external provider change while Base URL field is focused still clears stored API key',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-gemini-secret',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.gemini,
              baseUrl: 'https://proxy.example.com/v1',
              modelId: 'gemini-2.5-flash',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        await tester.tap(_editableForKey('ai_parser_baseurl_input'));
        await tester.pump();

        // External provider switch to openAiCompatible on the same proxy origin.
        await controller.updateSettings(
          controller.settings.copyWith(
            parserEndpoint: controller.settings.parserEndpoint.copyWith(
              provider: LlmProviderType.openAiCompatible,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(secrets[SecretStoreSlots.parserApiKey], isNull);
      },
    );

    testWidgets(
      'external secretSlot change re-hydrates API key field from the new slot',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          'slot_a': 'sk-from-slot-a',
          'slot_b': 'sk-from-slot-b',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: 'slot_a',
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_parser_apikey_input'))
              .controller
              .text,
          'sk-from-slot-a',
        );

        await controller.updateSettings(
          controller.settings.copyWith(
            parserEndpoint: controller.settings.parserEndpoint.copyWith(
              secretSlot: 'slot_b',
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_parser_apikey_input'))
              .controller
              .text,
          'sk-from-slot-b',
        );
      },
    );

    testWidgets(
      'UI provider change clears API key exactly once (no double-clear)',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-secret',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        secrets.writeLog.clear();
        // Open Provider dropdown and pick Google Gemini.
        final selectFinder = find
            .byKey(const ValueKey('ai_parser_provider_select'))
            .first;
        await tester.ensureVisible(selectFinder);
        await tester.tap(selectFinder);
        await tester.pumpAndSettle();
        await tester.tap(find.text(LlmProviderType.gemini.displayName).last);
        await tester.pumpAndSettle();

        final clearWrites = secrets.writeLog
            .where(
              (entry) => entry == '${SecretStoreSlots.parserApiKey}=<null>',
            )
            .toList();
        expect(clearWrites.length, 1);
      },
    );

    testWidgets(
      '3-decimal numeric overrides are preserved without rounding on blur',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(enabled: true),
          secretStore: _RecordingSecretStore(),
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        await _enterTextInKey(tester, 'ai_manual_ratio_input', '0.125');
        await _enterTextInKey(tester, 'ai_manual_threshold_input', '0.725');
        await _enterTextInKey(tester, 'ai_max_estimated_usd_input', '2.555');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        expect(controller.settings.manualCostRatioOverride, 0.125);
        expect(controller.settings.manualBypassThresholdOverride, 0.725);
        expect(controller.settings.maxEstimatedUsd, 2.555);
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_manual_ratio_input'))
              .controller
              .text,
          '0.125',
        );
        expect(
          tester
              .widget<EditableText>(
                _editableForKey('ai_manual_threshold_input'),
              )
              .controller
              .text,
          '0.725',
        );
        expect(
          tester
              .widget<EditableText>(
                _editableForKey('ai_max_estimated_usd_input'),
              )
              .controller
              .text,
          '2.555',
        );
      },
    );

    testWidgets(
      'editing a local ollama profile and changing provider to openai unlocks cost fields and saves non-local',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final registry = ModelCostRegistry();
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(enabled: true),
          costRegistry: registry,
          secretStore: _RecordingSecretStore(),
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        final ollamaProfile = registry.allProfiles.firstWhere(
          (p) => p.providerId == 'ollama',
        );
        final editBtn = find.byKey(ValueKey('edit_model_${ollamaProfile.key}'));
        await tester.ensureVisible(editBtn);
        await tester.tap(editBtn);
        await tester.pumpAndSettle();

        // Initially ollama -> cost fields hidden.
        expect(
          find.byKey(const ValueKey('custom_model_input_cost')),
          findsNothing,
        );

        // Switch provider to openai -> cost fields automatically appear.
        await tester.enterText(
          _editableForKey('custom_model_provider_input'),
          'openai',
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('custom_model_input_cost')),
          findsWidgets,
        );

        await tester.enterText(
          _editableForKey('custom_model_input_cost'),
          '1.25',
        );
        await tester.enterText(
          _editableForKey('custom_model_output_cost'),
          '3.50',
        );
        await tester.tap(
          find.byKey(const ValueKey('custom_model_save_btn')).first,
        );
        await tester.pumpAndSettle();

        final saved = registry.findProfile('openai', ollamaProfile.modelId);
        expect(saved, isNotNull);
        expect(saved!.isLocal, isFalse);
        expect(saved.inputUsdPer1m, 1.25);
        expect(saved.outputUsdPer1m, 3.50);
      },
    );

    testWidgets(
      'sub-picodollar rate formats as fixed decimal without scientific notation and remains editable',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final registry = ModelCostRegistry();
        registry.upsertCustomProfile(
          const ModelCostProfile(
            providerId: 'openai',
            modelId: 'pico-model',
            displayName: 'Pico Model',
            inputUsdPer1m: 1e-13,
            outputUsdPer1m: 2e-13,
            isLocal: false,
            isCustom: true,
          ),
        );
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(enabled: true),
          costRegistry: registry,
          secretStore: _RecordingSecretStore(),
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        expect(find.text('\$0.0000000000001'), findsOneWidget);

        final editBtn = find.byKey(
          const ValueKey('edit_model_openai::pico-model'),
        );
        await tester.ensureVisible(editBtn);
        await tester.tap(editBtn);
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<EditableText>(_editableForKey('custom_model_input_cost'))
              .controller
              .text,
          '0.0000000000001',
        );
        await tester.tap(
          find.byKey(const ValueKey('custom_model_save_btn')).first,
        );
        await tester.pumpAndSettle();

        final saved = registry.findProfile('openai', 'pico-model');
        expect(saved, isNotNull);
        expect(saved!.inputUsdPer1m, closeTo(1e-13, 1e-18));
      },
    );
  });

  group('Audit remediation regressions', () {
    testWidgets(
      'deferred cloud origin change does not persist new baseUrl until isolation commits, and keeps old baseUrl if key clear fails',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-secret',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
              pricingProviderId: 'openai',
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        // While focused on Base URL with a different cloud origin, controller
        // settings must NOT eagerly persist the new baseUrl while old key lives.
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        await tester.pump();
        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-openai-secret');
        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.openai.com/v1',
        );

        // If secret clear fails on blur, baseUrl must NOT switch to deepseek.
        secrets.failNextWrite = true;
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-openai-secret');
        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.openai.com/v1',
        );
        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );

        // When secret clear succeeds on subsequent commit, both clear and
        // new baseUrl commit atomically.
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        expect(secrets[SecretStoreSlots.parserApiKey], isNull);
        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.deepseek.com/v1',
        );
        expect(controller.settings.parserEndpoint.pricingProviderId, isNull);
      },
    );

    testWidgets(
      'invalid Base URL and empty Model ID show inline errors without overwriting valid settings and revert on blur',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: _RecordingSecretStore(),
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'http://api.openai.com/v1',
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('ai_parser_baseurl_error_text')),
          findsOneWidget,
        );
        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.openai.com/v1',
        );

        await _enterTextInKey(tester, 'ai_parser_model_input', '   ');
        await tester.pump();
        expect(
          find.byKey(const ValueKey('ai_parser_model_error_text')),
          findsOneWidget,
        );
        expect(controller.settings.parserEndpoint.modelId, 'gpt-4.1-mini');

        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_parser_baseurl_input'))
              .controller
              .text,
          'https://api.openai.com/v1',
        );
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_parser_model_input'))
              .controller
              .text,
          'gpt-4.1-mini',
        );
      },
    );

    testWidgets(
      'unmounting or swapping controller during pending cloud origin change does not throw when sibling ListenableBuilder is mounted',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secretsA = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-a',
        });
        final controllerA = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
              pricingProviderId: 'openai',
            ),
          ),
          secretStore: secretsA,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        final controllerB = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(enabled: true),
          secretStore: _RecordingSecretStore(),
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controllerA.dispose);
        addTearDown(controllerB.dispose);

        final prefs = InMemoryPreferencesService();
        final tokens = deriveLyraThemeTokens(prefs.accentColor, true);

        Widget buildTree({
          required bool showSection,
          required AiAssistantSettingsController sectionController,
        }) {
          return _wrapApp(
            Column(
              children: [
                ListenableBuilder(
                  listenable: controllerA,
                  builder: (_, _) => Text(
                    'mirror:${controllerA.settings.parserEndpoint.baseUrl}',
                  ),
                ),
                if (showSection)
                  Expanded(
                    child: SingleChildScrollView(
                      child: SettingsAiSection(
                        tokens: tokens,
                        controller: sectionController,
                      ),
                    ),
                  ),
              ],
            ),
            prefs: prefs,
          );
        }

        // Case 1: Controller swap while sibling ListenableBuilder is mounted.
        await tester.pumpWidget(
          buildTree(showSection: true, sectionController: controllerA),
        );
        await tester.pumpAndSettle();

        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        await tester.pumpWidget(
          buildTree(showSection: true, sectionController: controllerB),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(secretsA[SecretStoreSlots.parserApiKey], isNull);
        expect(
          controllerA.settings.parserEndpoint.baseUrl,
          'https://api.deepseek.com/v1',
        );
        expect(controllerA.settings.parserEndpoint.pricingProviderId, isNull);

        // Case 2: Unmount while sibling ListenableBuilder is mounted.
        final secretsC = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-c',
        });
        final controllerC = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
              pricingProviderId: 'openai',
            ),
          ),
          secretStore: secretsC,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controllerC.dispose);

        await tester.pumpWidget(
          _wrapApp(
            Column(
              children: [
                ListenableBuilder(
                  listenable: controllerC,
                  builder: (_, _) => Text(
                    'mirrorC:${controllerC.settings.parserEndpoint.baseUrl}',
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    child: SettingsAiSection(
                      tokens: tokens,
                      controller: controllerC,
                    ),
                  ),
                ),
              ],
            ),
            prefs: prefs,
          ),
        );
        await tester.pumpAndSettle();

        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.anthropic.com/v1',
        );
        await tester.pumpWidget(
          _wrapApp(
            ListenableBuilder(
              listenable: controllerC,
              builder: (_, _) => Text(
                'mirrorC:${controllerC.settings.parserEndpoint.baseUrl}',
              ),
            ),
            prefs: prefs,
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(secretsC[SecretStoreSlots.parserApiKey], isNull);
        expect(
          controllerC.settings.parserEndpoint.baseUrl,
          'https://api.anthropic.com/v1',
        );
        expect(controllerC.settings.parserEndpoint.pricingProviderId, isNull);
      },
    );

    testWidgets(
      'control onChanged uses live controller settings instead of stale build snapshot',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
              pricingProviderId: 'openai',
            ),
          ),
          secretStore: _RecordingSecretStore(),
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        // Update controller BEFORE pumping a rebuild frame, then toggle Triage
        // switch in the same frame so its closure still holds the previous build.
        unawaited(
          controller.updateSettings(
            controller.settings.copyWith(
              parserEndpoint: controller.settings.parserEndpoint.copyWith(
                clearPricingProviderId: true,
              ),
            ),
          ),
        );
        await tester.tap(
          find.byKey(const ValueKey('ai_triage_enable_switch')).first,
        );
        await tester.pumpAndSettle();

        expect(controller.settings.triageEnabled, isTrue);
        expect(controller.settings.parserEndpoint.pricingProviderId, isNull);
      },
    );

    testWidgets(
      'local Ollama endpoint hides API key input and never claims to use LYRA_LLM_API_KEY env fallback',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore()
          ..envFallbacks[SecretStoreSlots.parserApiKey] = 'sk-env-secret';
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(enabled: true),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('ai_parser_apikey_input')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('ai_parser_local_no_key_note')),
          findsOneWidget,
        );
        expect(find.textContaining(kLyraLlmApiKeyEnvVar), findsNothing);
        expect(secrets.readLog, isEmpty);
        expect(secrets.writeLog, isEmpty);
      },
    );

    testWidgets(
      'external update changing both provider/origin and secretSlot preserves old slot and hydrates new slot',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          'slot_a': 'sk-openai-a',
          'slot_b': 'sk-gemini-b',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: 'slot_a',
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_parser_apikey_input'))
              .controller
              .text,
          'sk-openai-a',
        );

        await controller.updateSettings(
          controller.settings.copyWith(
            parserEndpoint: const LlmEndpointConfig(
              provider: LlmProviderType.gemini,
              baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
              modelId: 'gemini-2.5-flash',
              secretSlot: 'slot_b',
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(secrets['slot_a'], 'sk-openai-a');
        expect(secrets['slot_b'], 'sk-gemini-b');
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_parser_apikey_input'))
              .controller
              .text,
          'sk-gemini-b',
        );
      },
    );

    testWidgets(
      'custom model delete requires confirmation, action buttons have spacing, and dialog error has alert icon and rate cap',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final registry = ModelCostRegistry();
        registry.upsertCustomProfile(
          const ModelCostProfile(
            providerId: 'openai',
            modelId: 'custom-test-model',
            displayName: 'Custom Test',
            inputUsdPer1m: 1.0,
            outputUsdPer1m: 2.0,
            isLocal: false,
            isCustom: true,
          ),
        );
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(enabled: true),
          costRegistry: registry,
          secretStore: _RecordingSecretStore(),
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        final editBtn = find.byKey(
          const ValueKey('edit_model_openai::custom-test-model'),
        );
        final deleteBtn = find.byKey(
          const ValueKey('delete_model_openai::custom-test-model'),
        );
        await tester.ensureVisible(deleteBtn);
        await tester.pumpAndSettle();

        // Edit and Delete buttons must have explicit spacing (>= 4px).
        final editRect = tester.getRect(editBtn);
        final deleteRect = tester.getRect(deleteBtn);
        expect(deleteRect.left - editRect.right, greaterThanOrEqualTo(4.0));

        // Tapping delete must open a confirmation dialog; Cancel preserves model.
        await tester.tap(deleteBtn);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('confirm_delete_model_cancel_btn')),
          findsWidgets,
        );
        await tester.tap(
          find.byKey(const ValueKey('confirm_delete_model_cancel_btn')).first,
        );
        await tester.pumpAndSettle();
        expect(registry.findProfile('openai', 'custom-test-model'), isNotNull);

        // Confirming deletes the custom model.
        await tester.tap(deleteBtn);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('confirm_delete_model_confirm_btn')).first,
        );
        await tester.pumpAndSettle();
        expect(registry.findProfile('openai', 'custom-test-model'), isNull);

        // Open Add Custom Model dialog and test >= 1e21 rate rejection + alert icon.
        final addBtn = find
            .byKey(const ValueKey('ai_add_custom_model_btn'))
            .first;
        await tester.ensureVisible(addBtn);
        await tester.tap(addBtn);
        await tester.pumpAndSettle();

        await tester.enterText(
          _editableForKey('custom_model_id_input'),
          'extreme-rate-model',
        );
        await tester.enterText(
          _editableForKey('custom_model_input_cost'),
          '1000000000000000000000',
        );
        await tester.tap(
          find.byKey(const ValueKey('custom_model_save_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('custom_model_error_text')),
          findsOneWidget,
        );
        expect(find.byIcon(LucideIcons.triangleAlert), findsWidgets);
        expect(registry.findProfile('openai', 'extreme-rate-model'), isNull);
      },
    );

    testWidgets(
      'swapping controller clears stale numeric validation error even while secret hydration is pending',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controllerA = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            manualCostRatioOverride: 0.25,
          ),
          secretStore: _RecordingSecretStore(),
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        final delayedRead = Completer<void>();
        final controllerB = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            manualCostRatioOverride: 0.25,
          ),
          secretStore: _RecordingSecretStore()..readDelay = delayedRead,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(() {
          if (!delayedRead.isCompleted) delayedRead.complete();
          controllerA.dispose();
          controllerB.dispose();
        });

        await tester.pumpWidget(_wrapAiSection(controllerA));
        await tester.pumpAndSettle();

        await _enterTextInKey(tester, 'ai_manual_ratio_input', '1.50');
        await tester.pump();
        expect(
          find.byKey(const ValueKey('ai_manual_ratio_error_text')),
          findsOneWidget,
        );

        // Swap to controllerB while its secret hydration is still blocked.
        await tester.pumpWidget(_wrapAiSection(controllerB));
        await tester.pump();

        expect(
          find.byKey(const ValueKey('ai_manual_ratio_error_text')),
          findsNothing,
        );
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_manual_ratio_input'))
              .controller
              .text,
          '0.25',
        );

        delayedRead.complete();
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'failed secret delete during provider switch keeps previous provider instead of leaking key cross-provider',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-secret',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
              pricingProviderId: 'openai',
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        secrets.failAllWrites = true;
        final selectFinder = find
            .byKey(const ValueKey('ai_parser_provider_select'))
            .first;
        await tester.ensureVisible(selectFinder);
        await tester.tap(selectFinder);
        await tester.pumpAndSettle();
        await tester.tap(find.text(LlmProviderType.gemini.displayName).last);
        await tester.pumpAndSettle();

        expect(
          controller.settings.parserEndpoint.provider,
          LlmProviderType.openAiCompatible,
        );
        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.openai.com/v1',
        );
        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-openai-secret');
        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'external cloud origin change while Base URL field is focused still clears key and updates input text',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-secret',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        await tester.tap(_editableForKey('ai_parser_baseurl_input'));
        await tester.pump();

        await controller.updateSettings(
          controller.settings.copyWith(
            parserEndpoint: controller.settings.parserEndpoint.copyWith(
              baseUrl: 'https://api.deepseek.com/v1',
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(secrets[SecretStoreSlots.parserApiKey], isNull);
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_parser_baseurl_input'))
              .controller
              .text,
          'https://api.deepseek.com/v1',
        );
      },
    );

    testWidgets(
      'external secretSlot switch while API key field is focused clears old key immediately and cannot leak to new slot',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          'slot_a': 'sk-from-slot-a',
          'slot_b': 'sk-from-slot-b',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: 'slot_a',
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        // Focus API key input and block hydration of slot_b temporarily.
        await tester.tap(_editableForKey('ai_parser_apikey_input'));
        await tester.pump();
        final hydrationDelay = Completer<void>();
        secrets.readDelay = hydrationDelay;
        addTearDown(() {
          if (!hydrationDelay.isCompleted) hydrationDelay.complete();
        });

        await controller.updateSettings(
          controller.settings.copyWith(
            parserEndpoint: controller.settings.parserEndpoint.copyWith(
              secretSlot: 'slot_b',
              baseUrl: 'https://api.deepseek.com/v1',
            ),
          ),
        );
        await tester.pump();

        // Slot A's key must already be cleared from the text controller while
        // slot B hydrates, and Base URL must have synced.
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_parser_apikey_input'))
              .controller
              .text,
          isEmpty,
        );
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_parser_baseurl_input'))
              .controller
              .text,
          'https://api.deepseek.com/v1',
        );

        hydrationDelay.complete();
        await tester.pumpAndSettle();

        expect(secrets['slot_a'], 'sk-from-slot-a');
        expect(secrets['slot_b'], 'sk-from-slot-b');
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_parser_apikey_input'))
              .controller
              .text,
          'sk-from-slot-b',
        );
      },
    );

    testWidgets(
      'slow in-flight origin clear + immediate new API key + Test Connection preserves new key and commits new origin without URL snap-back',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
        });
        final parserService = _FakeParserService();
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
              pricingProviderId: 'openai',
            ),
          ),
          secretStore: secrets,
          parserService: parserService,
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        final slowDelete = Completer<void>();
        secrets.writeDelay = slowDelete;
        addTearDown(() {
          if (!slowDelete.isCompleted) slowDelete.complete();
        });

        // Change Base URL and move focus to API Key (triggers blur & slow clear).
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-deepseek-new',
        );

        // Immediately tap Test Connection while slowDelete is still in flight.
        final testBtn = find
            .byKey(const ValueKey('ai_parser_test_connection_btn'))
            .first;
        await tester.ensureVisible(testBtn);
        await tester.tap(testBtn);
        await tester.pump();

        // Release slow delete and let FIFO writes + Test Connection complete.
        secrets.writeDelay = null;
        slowDelete.complete();
        await tester.pumpAndSettle();

        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-deepseek-new');
        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.deepseek.com/v1',
        );
        expect(controller.settings.parserEndpoint.pricingProviderId, isNull);
        expect(parserService.testConnectionCalls, 1);
        expect(
          parserService.lastTestedEndpoint?.baseUrl,
          'https://api.deepseek.com/v1',
        );
        expect(parserService.lastTestedApiKey, 'sk-deepseek-new');
      },
    );

    testWidgets(
      'typing a new API key after a failed origin clear commits both the new key and target origin without pairing new key with old origin',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
              pricingProviderId: 'openai',
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        secrets.failNextWrite = true;
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        // Clear failed: old origin & old key remain intact.
        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.openai.com/v1',
        );
        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-openai-old');

        // Now user enters the DeepSeek key (write succeeds) -> target origin
        // must commit alongside the new key so DeepSeek key is never paired
        // with OpenAI.
        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-deepseek-new',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-deepseek-new');
        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.deepseek.com/v1',
        );
        expect(controller.settings.parserEndpoint.pricingProviderId, isNull);
      },
    );

    testWidgets(
      'reverting a failed Base URL origin change back to original origin clears secret-clear failure and allows Test Connection',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-secret',
        });
        final parserService = _FakeParserService();
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: secrets,
          parserService: parserService,
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        secrets.failNextWrite = true;
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );

        // Revert back to the original OpenAI URL.
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.openai.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsNothing,
        );

        final testBtn = find
            .byKey(const ValueKey('ai_parser_test_connection_btn'))
            .first;
        await tester.ensureVisible(testBtn);
        await tester.tap(testBtn);
        await tester.pumpAndSettle();

        expect(parserService.testConnectionCalls, 1);
        expect(
          parserService.lastTestedEndpoint?.baseUrl,
          'https://api.openai.com/v1',
        );
        expect(parserService.lastTestedApiKey, 'sk-openai-secret');
      },
    );

    testWidgets('ModelCostEditorDialog stays above bottom keyboard viewInsets', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(480, 800);
      tester.view.devicePixelRatio = 1.0;
      tester.view.viewInsets = const FakeViewPadding(bottom: 360);
      addTearDown(() {
        tester.view.resetViewInsets();
        tester.view.resetPhysicalSize();
      });

      final controller = AiAssistantSettingsController(
        initialSettings: const AiAssistantSettings(enabled: true),
        secretStore: _RecordingSecretStore(),
        parserService: _FakeParserService(),
        persistToSharedPreferences: false,
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(_wrapAiSection(controller));
      await tester.pumpAndSettle();

      final addBtn = find
          .byKey(const ValueKey('ai_add_custom_model_btn'))
          .first;
      await tester.ensureVisible(addBtn);
      await tester.tap(addBtn);
      await tester.pumpAndSettle();

      final saveBtn = find.byKey(const ValueKey('custom_model_save_btn')).first;
      final saveRect = tester.getRect(saveBtn);
      // Save button bottom edge must sit above the 360px keyboard inset (y <= 440).
      expect(saveRect.bottom, lessThanOrEqualTo(440.0));
    });

    testWidgets(
      'old-origin API key write completing while Base URL is focused on new origin does not commit new origin or bypass isolation',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-v1',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
              pricingProviderId: 'openai',
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        final slowKeyWrite = Completer<void>();
        secrets.writeDelay = slowKeyWrite;
        addTearDown(() {
          if (!slowKeyWrite.isCompleted) slowKeyWrite.complete();
        });

        // Edit API key on OpenAI, then focus Base URL (blurs API key -> slow write starts).
        await _enterTextInKey(tester, 'ai_parser_apikey_input', 'sk-openai-v2');
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );

        // Complete the old-origin key write while Base URL is still focused.
        secrets.writeDelay = null;
        slowKeyWrite.complete();
        await tester.pumpAndSettle();

        // Must NOT have committed DeepSeek paired with sk-openai-v2!
        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.openai.com/v1',
        );
        expect(controller.settings.parserEndpoint.pricingProviderId, 'openai');
        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-openai-v2');

        // Now blurring Base URL must clear sk-openai-v2 and commit DeepSeek.
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        expect(secrets[SecretStoreSlots.parserApiKey], isNull);
        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.deepseek.com/v1',
        );
        expect(controller.settings.parserEndpoint.pricingProviderId, isNull);
      },
    );

    testWidgets(
      'superseded slow old-origin key write followed by failing isolation clear never commits new origin',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-v1',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
              pricingProviderId: 'openai',
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        final slowFirstWrite = Completer<void>();
        secrets.writeDelay = slowFirstWrite;
        addTearDown(() {
          if (!slowFirstWrite.isCompleted) slowFirstWrite.complete();
        });

        // Write #1 (old origin key) starts on blur to Base URL.
        await _enterTextInKey(tester, 'ai_parser_apikey_input', 'sk-openai-v2');
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        // Blur Base URL -> queues Write #2 (isolation clear) behind Write #1.
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();

        // Let Write #1 ('sk-openai-v2') succeed, while Write #2 (<null> clear) fails.
        secrets.writeDelay = null;
        secrets.failDeleteWrites = true;
        slowFirstWrite.complete();
        await tester.pumpAndSettle();

        // Write #2 failed, so endpoint MUST stay on OpenAI (never DeepSeek + sk-openai-v2).
        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.openai.com/v1',
        );
        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-openai-v2');
      },
    );

    testWidgets(
      'pressing Enter on unmodified API key after failed origin clear does not commit new origin with old key',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
              pricingProviderId: 'openai',
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        secrets.failNextWrite = true;
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        // Focus API key without modifying it and submit via Enter.
        await tester.tap(_editableForKey('ai_parser_apikey_input'));
        await tester.pump();
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();

        // Must NOT have paired sk-openai-old with DeepSeek!
        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.openai.com/v1',
        );
        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-openai-old');
      },
    );

    testWidgets(
      'external origin or provider change with failing secret delete still blocks Test Connection and path edits from leaking old key',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-secret',
        });
        final parserService = _FakeParserService();
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: secrets,
          parserService: parserService,
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        secrets.failAllWrites = true;
        await controller.updateSettings(
          controller.settings.copyWith(
            parserEndpoint: controller.settings.parserEndpoint.copyWith(
              baseUrl: 'https://api.deepseek.com/v1',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );

        // Editing path on the unisolated DeepSeek origin must NOT clear error.
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v2',
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );

        // Clicking Test Connection must abort and NEVER transmit sk-openai-secret.
        final testBtn = find
            .byKey(const ValueKey('ai_parser_test_connection_btn'))
            .first;
        await tester.ensureVisible(testBtn);
        await tester.tap(testBtn);
        await tester.pumpAndSettle();

        expect(parserService.testConnectionCalls, 0);
        expect(find.textContaining('Connection test aborted'), findsOneWidget);

        // External provider change (to Gemini) under failAllWrites also blocks Test Connection.
        await controller.updateSettings(
          controller.settings.copyWith(
            parserEndpoint: const LlmEndpointConfig(
              provider: LlmProviderType.gemini,
              baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
              modelId: 'gemini-2.5-flash',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(testBtn);
        await tester.pumpAndSettle();

        expect(parserService.testConnectionCalls, 0);
        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'unmounting after typing a new API key during in-flight origin clear flushes new key and commits new origin',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
              pricingProviderId: 'openai',
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        final slowDelete = Completer<void>();
        secrets.writeDelay = slowDelete;
        addTearDown(() {
          if (!slowDelete.isCompleted) slowDelete.complete();
        });

        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-deepseek-new',
        );

        // Unmount before debounce or slowDelete completes.
        await tester.pumpWidget(const SizedBox.shrink());
        secrets.writeDelay = null;
        slowDelete.complete();
        await tester.pumpAndSettle();

        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-deepseek-new');
        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.deepseek.com/v1',
        );
        expect(controller.settings.parserEndpoint.pricingProviderId, isNull);
      },
    );

    testWidgets(
      'failed secret clear during local-to-cloud provider switch does not block local Ollama Test Connection',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore();
        final parserService = _FakeParserService();
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(enabled: true),
          secretStore: secrets,
          parserService: parserService,
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        secrets.failNextWrite = true;
        final selectFinder = find
            .byKey(const ValueKey('ai_parser_provider_select'))
            .first;
        await tester.ensureVisible(selectFinder);
        await tester.tap(selectFinder);
        await tester.pumpAndSettle();
        await tester.tap(
          find.text(LlmProviderType.openAiCompatible.displayName).last,
        );
        await tester.pumpAndSettle();

        // Provider stayed on local Ollama.
        expect(
          controller.settings.parserEndpoint.provider,
          LlmProviderType.ollama,
        );

        // Clicking Test Connection on local Ollama must succeed without API key.
        final testBtn = find
            .byKey(const ValueKey('ai_parser_test_connection_btn'))
            .first;
        await tester.ensureVisible(testBtn);
        await tester.tap(testBtn);
        await tester.pumpAndSettle();

        expect(parserService.testConnectionCalls, 1);
        expect(parserService.lastTestedApiKey, isNull);
      },
    );

    testWidgets(
      'failed origin clear followed by entering new API key and immediately tapping Test Connection preserves new key and commits target origin',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
        });
        final parserService = _FakeParserService();
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
              pricingProviderId: 'openai',
            ),
          ),
          secretStore: secrets,
          parserService: parserService,
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        secrets.failNextWrite = true;
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        // Storage recovers; user types new DeepSeek key and immediately taps
        // Test Connection before the 450ms debounce fires.
        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-deepseek-new',
        );
        final testBtn = find
            .byKey(const ValueKey('ai_parser_test_connection_btn'))
            .first;
        await tester.ensureVisible(testBtn);
        await tester.tap(testBtn);
        await tester.pumpAndSettle();

        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-deepseek-new');
        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.deepseek.com/v1',
        );
        expect(parserService.testConnectionCalls, 1);
        expect(
          parserService.lastTestedEndpoint?.baseUrl,
          'https://api.deepseek.com/v1',
        );
        expect(parserService.lastTestedApiKey, 'sk-deepseek-new');
      },
    );

    testWidgets(
      'saving a new API key after an external origin change whose clear failed marks the new origin isolated across Test Connection, edits, and unmount',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
        });
        final parserService = _FakeParserService();
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: secrets,
          parserService: parserService,
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        // External origin change while clear fails once.
        secrets.failNextWrite = true;
        await controller.updateSettings(
          controller.settings.copyWith(
            parserEndpoint: controller.settings.parserEndpoint.copyWith(
              baseUrl: 'https://api.deepseek.com/v1',
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Storage recovers; user saves DeepSeek key.
        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-deepseek-new',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-deepseek-new');

        // Test Connection, Model ID edit, and unmount must all preserve sk-deepseek-new.
        final testBtn = find
            .byKey(const ValueKey('ai_parser_test_connection_btn'))
            .first;
        await tester.ensureVisible(testBtn);
        await tester.tap(testBtn);
        await tester.pumpAndSettle();
        expect(parserService.testConnectionCalls, 1);
        expect(parserService.lastTestedApiKey, 'sk-deepseek-new');

        await _enterTextInKey(tester, 'ai_parser_model_input', 'deepseek-chat');
        await tester.pumpAndSettle();
        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-deepseek-new');

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-deepseek-new');
      },
    );

    testWidgets(
      'reverting Base URL back to original origin during slow isolation delete cancels the pending origin switch',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
              pricingProviderId: 'openai',
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        final slowDelete = Completer<void>();
        secrets.writeDelay = slowDelete;
        addTearDown(() {
          if (!slowDelete.isCompleted) slowDelete.complete();
        });

        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();

        // Before slowDelete completes, revert Base URL back to OpenAI.
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.openai.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();

        secrets.writeDelay = null;
        slowDelete.complete();
        await tester.pumpAndSettle();

        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.openai.com/v1',
        );
        expect(controller.settings.parserEndpoint.pricingProviderId, 'openai');
      },
    );

    testWidgets(
      're-selecting original provider during slow isolation delete cancels the pending provider switch',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
              pricingProviderId: 'openai',
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        final slowDelete = Completer<void>();
        secrets.writeDelay = slowDelete;
        addTearDown(() {
          if (!slowDelete.isCompleted) slowDelete.complete();
        });

        final selectFinder = find
            .byKey(const ValueKey('ai_parser_provider_select'))
            .first;
        await tester.ensureVisible(selectFinder);
        await tester.tap(selectFinder);
        await tester.pumpAndSettle();
        await tester.tap(find.text(LlmProviderType.gemini.displayName).last);
        await tester.pump();

        // Before slowDelete completes, re-select OpenAI-Compatible.
        await tester.tap(selectFinder);
        await tester.pumpAndSettle();
        await tester.tap(
          find.text(LlmProviderType.openAiCompatible.displayName).last,
        );
        await tester.pump();

        secrets.writeDelay = null;
        slowDelete.complete();
        await tester.pumpAndSettle();

        expect(
          controller.settings.parserEndpoint.provider,
          LlmProviderType.openAiCompatible,
        );
        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.openai.com/v1',
        );
      },
    );

    testWidgets(
      'unrelated secret hydration from Triage slot change does not clear active Parser secret-clear error banner',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
          'triage_slot_b': 'sk-triage-b',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        // Trigger a failed Parser origin clear.
        secrets.failAllWrites = true;
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );

        // External Triage secretSlot change triggers _hydrateApiKeys().
        await controller.updateSettings(
          controller.settings.copyWith(
            triageEndpoint: controller.settings.triageEndpoint.copyWith(
              secretSlot: 'triage_slot_b',
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Parser's active clear-failure error banner must still be visible.
        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'overwriting an in-flight target-origin key write with an isolation clear does not leave stale target URL blocking a later origin test',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
        });
        final parserService = _FakeParserService();
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
              pricingProviderId: 'openai',
            ),
          ),
          secretStore: secrets,
          parserService: parserService,
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        // Fail DeepSeek origin clear -> awaiting DeepSeek.
        secrets.failNextWrite = true;
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        // Storage recovers with delay; start in-flight DeepSeek key write.
        final slowWrites = Completer<void>();
        secrets.writeDelay = slowWrites;
        addTearDown(() {
          if (!slowWrites.isCompleted) slowWrites.complete();
        });

        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-deepseek-1',
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();

        // Before writeFuture1 finishes, switch Base URL to Anthropic and blur
        // (queues isolation clear writeFuture2).
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.anthropic.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();

        // While writeFuture2 is still in flight, enter DeepSeek in Base URL
        // (focused) and tap Test Connection.
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        final testBtn = find
            .byKey(const ValueKey('ai_parser_test_connection_btn'))
            .first;
        await tester.ensureVisible(testBtn);
        await tester.tap(testBtn);
        await tester.pump();

        secrets.writeDelay = null;
        slowWrites.complete();
        await tester.pumpAndSettle();

        expect(parserService.testConnectionCalls, 1);
        expect(
          parserService.lastTestedEndpoint?.baseUrl,
          'https://api.deepseek.com/v1',
        );
        expect(secrets[SecretStoreSlots.parserApiKey], isNull);
      },
    );

    testWidgets(
      'unmounting SettingsView with owned AiAssistantSettingsController flushes pending cross-origin key and URL before disposing controller',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        SharedPreferences.setMockInitialValues(<String, Object>{
          AiAssistantSettingsController.storageKey: json.encode(
            const AiAssistantSettings(
              enabled: true,
              parserEndpoint: LlmEndpointConfig(
                provider: LlmProviderType.openAiCompatible,
                baseUrl: 'https://api.openai.com/v1',
                modelId: 'gpt-4.1-mini',
                secretSlot: SecretStoreSlots.parserApiKey,
                pricingProviderId: 'openai',
              ),
            ).toJson(),
          ),
        });

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
        });
        AiAssistantSettingsController? ownedController;
        final prefs = InMemoryPreferencesService();

        await tester.pumpWidget(
          _wrapApp(
            SettingsView(
              preferencesService: prefs,
              initialSection: SettingsNavSection.aiAssistant,
              aiSettingsControllerFactory: () {
                final created = AiAssistantSettingsController(
                  secretStore: secrets,
                  parserService: _FakeParserService(),
                  persistToSharedPreferences: true,
                );
                ownedController = created;
                return created;
              },
            ),
            prefs: prefs,
          ),
        );
        await tester.pumpAndSettle();
        expect(ownedController, isNotNull);

        // Fail origin clear once, then enter DeepSeek key and unmount SettingsView
        // immediately before debounce fires (matching AppShell tab switch).
        secrets.failNextWrite = true;
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-deepseek-new',
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();

        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-deepseek-new');
        expect(
          ownedController!.settings.parserEndpoint.baseUrl,
          'https://api.deepseek.com/v1',
        );
        expect(
          ownedController!.settings.parserEndpoint.pricingProviderId,
          isNull,
        );
        final sp = await SharedPreferences.getInstance();
        final persistedJson =
            json.decode(sp.getString(AiAssistantSettingsController.storageKey)!)
                as Map<String, dynamic>;
        final persisted = AiAssistantSettings.fromJson(persistedJson);
        expect(persisted.parserEndpoint.baseUrl, 'https://api.deepseek.com/v1');
        expect(ownedController!.isDisposed, isTrue);
      },
    );

    testWidgets(
      'reverting Base URL to original origin while target-origin API key write is in flight isolates key and does not snap back to abandoned origin',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
              pricingProviderId: 'openai',
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        secrets.failNextWrite = true;
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        final slowKeyWrite = Completer<void>();
        secrets.writeDelay = slowKeyWrite;
        addTearDown(() {
          if (!slowKeyWrite.isCompleted) slowKeyWrite.complete();
        });

        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-deepseek-new',
        );
        // Focus Base URL -> blurs API key (starts slowKeyWrite for DeepSeek),
        // then revert Base URL back to OpenAI and blur.
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.openai.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();

        secrets.writeDelay = null;
        slowKeyWrite.complete();
        await tester.pumpAndSettle();

        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.openai.com/v1',
        );
        expect(secrets[SecretStoreSlots.parserApiKey], isNull);
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_parser_baseurl_input'))
              .controller
              .text,
          'https://api.openai.com/v1',
        );
      },
    );

    testWidgets(
      'editing same-origin path (/v1 -> /v2) while target-origin API key write is in flight preserves new key and commits /v2 on Test Connection',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
        });
        final parserService = _FakeParserService();
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
              pricingProviderId: 'openai',
            ),
          ),
          secretStore: secrets,
          parserService: parserService,
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        secrets.failNextWrite = true;
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        final slowKeyWrite = Completer<void>();
        secrets.writeDelay = slowKeyWrite;
        addTearDown(() {
          if (!slowKeyWrite.isCompleted) slowKeyWrite.complete();
        });

        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-deepseek-new',
        );
        // Focus Base URL -> blurs API key (starts slowKeyWrite), change /v1 -> /v2,
        // and immediately tap Test Connection.
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v2',
        );
        final testBtn = find
            .byKey(const ValueKey('ai_parser_test_connection_btn'))
            .first;
        await tester.ensureVisible(testBtn);
        await tester.tap(testBtn);
        await tester.pump();

        secrets.writeDelay = null;
        slowKeyWrite.complete();
        await tester.pumpAndSettle();

        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-deepseek-new');
        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.deepseek.com/v2',
        );
        expect(parserService.testConnectionCalls, 1);
        expect(
          parserService.lastTestedEndpoint?.baseUrl,
          'https://api.deepseek.com/v2',
        );
        expect(parserService.lastTestedApiKey, 'sk-deepseek-new');
      },
    );

    testWidgets(
      'editing Model ID while a target-origin API key write is in flight preserves new key and commits both Model ID and target origin',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
              pricingProviderId: 'openai',
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        secrets.failNextWrite = true;
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        final slowKeyWrite = Completer<void>();
        secrets.writeDelay = slowKeyWrite;
        addTearDown(() {
          if (!slowKeyWrite.isCompleted) slowKeyWrite.complete();
        });

        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-deepseek-new',
        );
        // Click Model ID -> blurs API key (starts slowKeyWrite), then type deepseek-chat.
        await _enterTextInKey(tester, 'ai_parser_model_input', 'deepseek-chat');
        await tester.pump();

        secrets.writeDelay = null;
        slowKeyWrite.complete();
        await tester.pumpAndSettle();

        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-deepseek-new');
        expect(controller.settings.parserEndpoint.modelId, 'deepseek-chat');
        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.deepseek.com/v1',
        );
        expect(controller.settings.parserEndpoint.pricingProviderId, isNull);
      },
    );

    testWidgets(
      'blurring or submitting Base URL on same target origin (/v2) while target-origin API key write is in flight preserves new key and commits /v2',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
              pricingProviderId: 'openai',
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        secrets.failNextWrite = true;
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        final slowKeyWrite = Completer<void>();
        secrets.writeDelay = slowKeyWrite;
        addTearDown(() {
          if (!slowKeyWrite.isCompleted) slowKeyWrite.complete();
        });

        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-deepseek-new',
        );
        // Focus Base URL -> starts slowKeyWrite, edit /v1 -> /v2, then blur Base URL.
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v2',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();

        secrets.writeDelay = null;
        slowKeyWrite.complete();
        await tester.pumpAndSettle();

        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-deepseek-new');
        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.deepseek.com/v2',
        );
        expect(controller.settings.parserEndpoint.pricingProviderId, isNull);
      },
    );

    testWidgets(
      'unmounting with transiently invalid Base URL draft during in-flight target-origin API key write commits valid target origin instead of pairing new key with old origin',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
              pricingProviderId: 'openai',
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        secrets.failNextWrite = true;
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        final slowKeyWrite = Completer<void>();
        secrets.writeDelay = slowKeyWrite;
        addTearDown(() {
          if (!slowKeyWrite.isCompleted) slowKeyWrite.complete();
        });

        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-deepseek-new',
        );
        // Focus Base URL (starts slowKeyWrite), type invalid URL, then unmount.
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'http://api.deepseek.com/v1',
        );
        await tester.pumpWidget(const SizedBox.shrink());

        secrets.writeDelay = null;
        slowKeyWrite.complete();
        await tester.pumpAndSettle();

        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-deepseek-new');
        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.deepseek.com/v1',
        );
        expect(controller.settings.parserEndpoint.pricingProviderId, isNull);
      },
    );

    testWidgets(
      'unmounting after reverting Base URL to original origin while debounced target-origin key is dirty discards target-origin key instead of leaking it onto original origin',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
              pricingProviderId: 'openai',
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        secrets.failNextWrite = true;
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        // Enter DeepSeek key (debounced) then mutate Base URL directly back to
        // OpenAI without blurring API key, and unmount immediately.
        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-deepseek-new',
        );
        tester
                .widget<EditableText>(
                  _editableForKey('ai_parser_baseurl_input'),
                )
                .controller
                .text =
            'https://api.openai.com/v1';

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();

        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.openai.com/v1',
        );
        // sk-deepseek-new MUST NOT be written onto OpenAI!
        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-openai-old');
      },
    );

    testWidgets(
      'unmounting after editing same-origin path (/v1 -> /v2) during in-flight target-origin API key write preserves new key and commits /v2 (Parser and Triage)',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.triageApiKey: 'sk-openai-triage-old',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: true,
            triageEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-nano',
              secretSlot: SecretStoreSlots.triageApiKey,
              pricingProviderId: 'openai',
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        secrets.failNextWrite = true;
        await _enterTextInKey(
          tester,
          'ai_triage_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        final slowKeyWrite = Completer<void>();
        secrets.writeDelay = slowKeyWrite;
        addTearDown(() {
          if (!slowKeyWrite.isCompleted) slowKeyWrite.complete();
        });

        await _enterTextInKey(
          tester,
          'ai_triage_apikey_input',
          'sk-deepseek-triage-new',
        );
        await _enterTextInKey(
          tester,
          'ai_triage_baseurl_input',
          'https://api.deepseek.com/v2',
        );
        await tester.pumpWidget(const SizedBox.shrink());

        secrets.writeDelay = null;
        slowKeyWrite.complete();
        await tester.pumpAndSettle();

        expect(
          secrets[SecretStoreSlots.triageApiKey],
          'sk-deepseek-triage-new',
        );
        expect(
          controller.settings.triageEndpoint.baseUrl,
          'https://api.deepseek.com/v2',
        );
        expect(controller.settings.triageEndpoint.pricingProviderId, isNull);
      },
    );

    testWidgets(
      'reverting Base URL after failed target-origin API key save discards abandoned key and never leaks it on Test Connection or unmount',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
        });
        final parserService = _FakeParserService();
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: secrets,
          parserService: parserService,
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        // Storage fails: DeepSeek origin clear fails, then saving sk-deepseek-new fails.
        secrets.failAllWrites = true;
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-deepseek-new',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        // Storage recovers; user gives up on DeepSeek and reverts to OpenAI.
        secrets.failAllWrites = false;
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.openai.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        // Test Connection must send sk-openai-old, NEVER sk-deepseek-new.
        final testBtn = find
            .byKey(const ValueKey('ai_parser_test_connection_btn'))
            .first;
        await tester.ensureVisible(testBtn);
        await tester.tap(testBtn);
        await tester.pumpAndSettle();

        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-openai-old');
        expect(parserService.testConnectionCalls, 1);
        expect(parserService.lastTestedApiKey, 'sk-openai-old');

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-openai-old');
      },
    );

    testWidgets(
      'when in-flight target-origin key write succeeds before queued revert-origin delete fails, Test Connection aborts instead of sending new key to original origin',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
        });
        final parserService = _FakeParserService();
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: secrets,
          parserService: parserService,
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        secrets.failNextWrite = true;
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        final slowWrite = Completer<void>();
        secrets.writeDelay = slowWrite;
        secrets.failDeleteWrites = true;
        addTearDown(() {
          if (!slowWrite.isCompleted) slowWrite.complete();
        });

        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-deepseek-new',
        );
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.openai.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();

        // Write #1 (sk-deepseek-new) succeeds; Write #2 (null delete) fails.
        secrets.writeDelay = null;
        slowWrite.complete();
        await tester.pumpAndSettle();

        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-deepseek-new');

        final testBtn = find
            .byKey(const ValueKey('ai_parser_test_connection_btn'))
            .first;
        await tester.ensureVisible(testBtn);
        await tester.tap(testBtn);
        await tester.pumpAndSettle();

        expect(parserService.testConnectionCalls, 0);
        expect(find.textContaining('Connection test aborted'), findsOneWidget);
      },
    );

    testWidgets(
      'blurring an invalid Base URL draft during in-flight target-origin API key write restores target origin instead of old origin',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
              pricingProviderId: 'openai',
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        secrets.failNextWrite = true;
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        final slowKeyWrite = Completer<void>();
        secrets.writeDelay = slowKeyWrite;
        addTearDown(() {
          if (!slowKeyWrite.isCompleted) slowKeyWrite.complete();
        });

        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-deepseek-new',
        );
        // Focus Base URL (starts slowKeyWrite), type invalid URL, BLUR, then unmount.
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'http://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_parser_baseurl_input'))
              .controller
              .text,
          'https://api.deepseek.com/v1',
        );

        await tester.pumpWidget(const SizedBox.shrink());
        secrets.writeDelay = null;
        slowKeyWrite.complete();
        await tester.pumpAndSettle();

        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-deepseek-new');
        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.deepseek.com/v1',
        );
      },
    );

    testWidgets(
      'restoring exact persisted Model ID after clearing it clears validation error and re-enables Test Connection',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final parserService = _FakeParserService();
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: _RecordingSecretStore(),
          parserService: parserService,
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        await _enterTextInKey(tester, 'ai_parser_model_input', '');
        await tester.pump();
        expect(
          find.byKey(const ValueKey('ai_parser_model_error_text')),
          findsOneWidget,
        );

        // Restore exact persisted model ID without blurring.
        await _enterTextInKey(tester, 'ai_parser_model_input', 'gpt-4.1-mini');
        await tester.pump();
        expect(
          find.byKey(const ValueKey('ai_parser_model_error_text')),
          findsNothing,
        );

        final testBtn = find
            .byKey(const ValueKey('ai_parser_test_connection_btn'))
            .first;
        await tester.ensureVisible(testBtn);
        await tester.tap(testBtn);
        await tester.pumpAndSettle();
        expect(parserService.testConnectionCalls, 1);
      },
    );

    testWidgets(
      'unmounting or tapping Test Connection during in-flight target-origin API key write does not duplicate writes (Parser and Triage)',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        // Part 1: Parser unmount during in-flight target-origin key write.
        final parserSecrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
        })..failDeleteWrites = true;
        final parserController = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: parserSecrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(parserController.dispose);

        await tester.pumpWidget(_wrapAiSection(parserController));
        await tester.pumpAndSettle();

        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        final slowParserWrite = Completer<void>();
        parserSecrets.writeDelay = slowParserWrite;
        parserSecrets.writeLog.clear();
        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-deepseek-1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();

        // Unmount while Write #1 is still in flight; verify no duplicate Write #2.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        parserSecrets.writeDelay = null;
        slowParserWrite.complete();
        await tester.pumpAndSettle();
        expect(
          parserSecrets.writeLog
              .where(
                (e) => e == '${SecretStoreSlots.parserApiKey}=sk-deepseek-1',
              )
              .length,
          1,
        );
        expect(parserSecrets[SecretStoreSlots.parserApiKey], 'sk-deepseek-1');
        expect(
          parserController.settings.parserEndpoint.baseUrl,
          'https://api.deepseek.com/v1',
        );

        // Part 2: Triage Test Connection during in-flight target-origin key write.
        final triageSecrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.triageApiKey: 'sk-openai-triage-old',
        })..failDeleteWrites = true;
        final triageParserService = _FakeParserService();
        final triageController = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: true,
            triageEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-nano',
              secretSlot: SecretStoreSlots.triageApiKey,
            ),
          ),
          secretStore: triageSecrets,
          parserService: triageParserService,
          persistToSharedPreferences: false,
        );
        addTearDown(triageController.dispose);

        await tester.pumpWidget(_wrapAiSection(triageController));
        await tester.pumpAndSettle();

        await _enterTextInKey(
          tester,
          'ai_triage_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        final slowTriageWrite = Completer<void>();
        triageSecrets.writeDelay = slowTriageWrite;
        triageSecrets.writeLog.clear();
        await _enterTextInKey(
          tester,
          'ai_triage_apikey_input',
          'sk-deepseek-triage-1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();

        final testBtn = find
            .byKey(const ValueKey('ai_triage_test_connection_btn'))
            .first;
        await tester.ensureVisible(testBtn);
        await tester.tap(testBtn);
        await tester.pump();

        triageSecrets.writeDelay = null;
        slowTriageWrite.complete();
        await tester.pumpAndSettle();
        expect(
          triageSecrets.writeLog
              .where(
                (e) =>
                    e ==
                    '${SecretStoreSlots.triageApiKey}=sk-deepseek-triage-1',
              )
              .length,
          1,
        );
        expect(triageParserService.testConnectionCalls, 1);
        expect(
          triageParserService.lastTestedEndpoint?.baseUrl,
          'https://api.deepseek.com/v1',
        );
        expect(triageParserService.lastTestedApiKey, 'sk-deepseek-triage-1');
      },
    );

    testWidgets(
      'editing key on same target origin during in-flight Write #1 followed by Write #2 failure still commits target origin',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
        })..failDeleteWrites = true;
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        final slowWrite1 = Completer<void>();
        secrets.writeDelay = slowWrite1;
        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-deepseek-1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();

        // While Write #1 is in flight, type sk-deepseek-2 and simulate Write #2 failing.
        secrets.failWriteWhen = (_, apiKey) => apiKey == 'sk-deepseek-2';
        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-deepseek-2',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();

        secrets.writeDelay = null;
        slowWrite1.complete();
        await tester.pumpAndSettle();

        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-deepseek-1');
        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.deepseek.com/v1',
        );
      },
    );

    testWidgets(
      'in-flight provider switch is not silently cancelled by Test Connection or unmount',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        // Part 1: Test Connection during slow provider-switch isolation clear.
        final secrets1 = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
        });
        final parserService1 = _FakeParserService();
        final controller1 = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: secrets1,
          parserService: parserService1,
          persistToSharedPreferences: false,
        );
        addTearDown(controller1.dispose);

        await tester.pumpWidget(_wrapAiSection(controller1));
        await tester.pumpAndSettle();

        final slowDelete1 = Completer<void>();
        secrets1.writeDelay = slowDelete1;
        final providerSelect1 = find.byKey(
          const ValueKey('ai_parser_provider_select'),
        );
        await tester.ensureVisible(providerSelect1);
        await tester.pumpAndSettle();
        await tester.tap(providerSelect1);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Google Gemini API').last);
        await tester.pump();

        // Tap Test Connection while provider-switch clear is in flight.
        final testBtn = find
            .byKey(const ValueKey('ai_parser_test_connection_btn'))
            .first;
        await tester.ensureVisible(testBtn);
        await tester.tap(testBtn);
        await tester.pump();

        secrets1.writeDelay = null;
        slowDelete1.complete();
        await tester.pumpAndSettle();

        expect(secrets1[SecretStoreSlots.parserApiKey], isNull);
        expect(
          controller1.settings.parserEndpoint.provider,
          LlmProviderType.gemini,
        );
        expect(parserService1.testConnectionCalls, 0);

        // Part 2: Unmount during slow provider-switch isolation clear.
        final secrets2 = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
        });
        final controller2 = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: secrets2,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller2.dispose);

        await tester.pumpWidget(_wrapAiSection(controller2));
        await tester.pumpAndSettle();

        final slowDelete2 = Completer<void>();
        secrets2.writeDelay = slowDelete2;
        final providerSelect2 = find.byKey(
          const ValueKey('ai_parser_provider_select'),
        );
        await tester.ensureVisible(providerSelect2);
        await tester.pumpAndSettle();
        await tester.tap(providerSelect2);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Google Gemini API').last);
        await tester.pump();

        await tester.pumpWidget(const SizedBox.shrink());
        secrets2.writeDelay = null;
        slowDelete2.complete();
        await tester.pumpAndSettle();

        expect(secrets2[SecretStoreSlots.parserApiKey], isNull);
        expect(
          controller2.settings.parserEndpoint.provider,
          LlmProviderType.gemini,
        );
      },
    );

    testWidgets(
      'blurring or submitting Base URL retries failed target-origin API key save once storage recovers',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
        })..failAllWrites = true;
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-deepseek-new',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );

        // Storage recovers; user edits/blurs Base URL on the same target origin to retry.
        secrets.failAllWrites = false;
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v2',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-deepseek-new');
        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.deepseek.com/v2',
        );
        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'returning to an already-isolated target origin clears stale pricingProviderId',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
        })..failDeleteWrites = true;
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
              pricingProviderId: 'openai',
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        final slowKeyWrite = Completer<void>();
        secrets.writeDelay = slowKeyWrite;
        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-deepseek-new',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();

        // Revert Base URL to OpenAI while DeepSeek key write is in flight.
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.openai.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();

        secrets.writeDelay = null;
        slowKeyWrite.complete();
        await tester.pumpAndSettle();

        // Now DeepSeek key succeeded while queued revert delete failed.
        // Switching Base URL to DeepSeek must still clear stale 'openai' pricingProviderId.
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.deepseek.com/v1',
        );
        expect(controller.settings.parserEndpoint.pricingProviderId, isNull);
      },
    );

    testWidgets(
      'external revert back to isolated origin clears secret-clear failure banner and allows Test Connection',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
        })..failDeleteWrites = true;
        final parserService = _FakeParserService();
        const initialSettings = AiAssistantSettings(
          enabled: true,
          parserEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.openAiCompatible,
            baseUrl: 'https://api.openai.com/v1',
            modelId: 'gpt-4.1-mini',
            secretSlot: SecretStoreSlots.parserApiKey,
          ),
        );
        final controller = AiAssistantSettingsController(
          initialSettings: initialSettings,
          secretStore: secrets,
          parserService: parserService,
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        // External origin change triggers failing isolation clear.
        await controller.updateSettings(
          initialSettings.copyWith(
            parserEndpoint: initialSettings.parserEndpoint.copyWith(
              baseUrl: 'https://api.deepseek.com/v1',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );

        // External revert back to original isolated origin clears error banner.
        await controller.updateSettings(initialSettings);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsNothing,
        );

        final testBtn = find
            .byKey(const ValueKey('ai_parser_test_connection_btn'))
            .first;
        await tester.ensureVisible(testBtn);
        await tester.tap(testBtn);
        await tester.pumpAndSettle();
        expect(parserService.testConnectionCalls, 1);
        expect(parserService.lastTestedApiKey, 'sk-openai-old');
      },
    );

    testWidgets(
      'initial controller.load() with different secretSlot and baseUrl clears pre-load focused key and syncs endpoint',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const loadedSettings = AiAssistantSettings(
          enabled: true,
          parserEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.openAiCompatible,
            baseUrl: 'https://api.deepseek.com/v1',
            modelId: 'deepseek-chat',
            secretSlot: 'custom_loaded_slot',
          ),
        );
        SharedPreferences.setMockInitialValues(<String, Object>{
          AiAssistantSettingsController.storageKey: json.encode(
            loadedSettings.toJson(),
          ),
        });

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-default-slot',
          'custom_loaded_slot': 'sk-custom-loaded-slot',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: true,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        // Focus API key input before controller.load() finishes.
        await tester.tap(_editableForKey('ai_parser_apikey_input'));
        await tester.pump();
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_parser_apikey_input'))
              .controller
              .text,
          'sk-default-slot',
        );

        await controller.load();
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_parser_apikey_input'))
              .controller
              .text,
          'sk-custom-loaded-slot',
        );
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_parser_baseurl_input'))
              .controller
              .text,
          'https://api.deepseek.com/v1',
        );
      },
    );

    testWidgets(
      'initial controller.load() with same default secretSlot resets pre-load failed origin clear for Parser and Triage',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const loadedSettings = AiAssistantSettings(
          enabled: true,
          triageEnabled: true,
          parserEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.openAiCompatible,
            baseUrl: 'https://api.anthropic.com/v1',
            modelId: 'claude-sonnet',
            secretSlot: SecretStoreSlots.parserApiKey,
          ),
          triageEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.openAiCompatible,
            baseUrl: 'https://api.anthropic.com/v1',
            modelId: 'claude-haiku',
            secretSlot: SecretStoreSlots.triageApiKey,
          ),
        );
        SharedPreferences.setMockInitialValues(<String, Object>{
          AiAssistantSettingsController.storageKey: json.encode(
            loadedSettings.toJson(),
          ),
        });

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-parser-old',
          SecretStoreSlots.triageApiKey: 'sk-openai-triage-old',
        })..failDeleteWrites = true;
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
            triageEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-nano',
              secretSlot: SecretStoreSlots.triageApiKey,
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: true,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        // Pre-load failed origin clear (openai -> deepseek) on both Parser and Triage.
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await _enterTextInKey(
          tester,
          'ai_triage_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('ai_triage_secret_error_text')),
          findsOneWidget,
        );

        // Initial load resolves anthropic on the SAME default secretSlot.
        await controller.load();
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('ai_triage_secret_error_text')),
          findsNothing,
        );
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_parser_baseurl_input'))
              .controller
              .text,
          'https://api.anthropic.com/v1',
        );
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_triage_baseurl_input'))
              .controller
              .text,
          'https://api.anthropic.com/v1',
        );

        // Typing Anthropic API keys must save to anthropic without overwriting Base URL to deepseek.
        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-anthropic-parser',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await _enterTextInKey(
          tester,
          'ai_triage_apikey_input',
          'sk-anthropic-triage',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-anthropic-parser');
        expect(secrets[SecretStoreSlots.triageApiKey], 'sk-anthropic-triage');
        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.anthropic.com/v1',
        );
        expect(
          controller.settings.triageEndpoint.baseUrl,
          'https://api.anthropic.com/v1',
        );
      },
    );

    testWidgets(
      'initial controller.load() with same default secretSlot cancels pre-load in-flight origin clear for Parser and Triage',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const loadedSettings = AiAssistantSettings(
          enabled: true,
          triageEnabled: true,
          parserEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.openAiCompatible,
            baseUrl: 'https://api.anthropic.com/v1',
            modelId: 'claude-sonnet',
            secretSlot: SecretStoreSlots.parserApiKey,
          ),
          triageEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.openAiCompatible,
            baseUrl: 'https://api.anthropic.com/v1',
            modelId: 'claude-haiku',
            secretSlot: SecretStoreSlots.triageApiKey,
          ),
        );
        SharedPreferences.setMockInitialValues(<String, Object>{
          AiAssistantSettingsController.storageKey: json.encode(
            loadedSettings.toJson(),
          ),
        });

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-parser-old',
          SecretStoreSlots.triageApiKey: 'sk-openai-triage-old',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
            triageEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-nano',
              secretSlot: SecretStoreSlots.triageApiKey,
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: true,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        // Start slow pre-load origin clears on both Parser and Triage.
        final slowDelete = Completer<void>();
        secrets.writeDelay = slowDelete;
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        await _enterTextInKey(
          tester,
          'ai_triage_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();

        // Load anthropic on the SAME default secretSlot while pre-load deletes are in flight.
        await controller.load();
        await tester.pump();

        secrets.writeDelay = null;
        slowDelete.complete();
        await tester.pumpAndSettle();

        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.anthropic.com/v1',
        );
        expect(
          controller.settings.triageEndpoint.baseUrl,
          'https://api.anthropic.com/v1',
        );
      },
    );

    testWidgets(
      'external revert back to already-isolated cloud origin cancels pending debounced key and rehydrates original key for Parser and Triage',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        // Part 1: Parser (origin switch openai -> deepseek -> openai while 450ms debounce pending).
        final parserSecrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-parser-orig',
        })..failDeleteWrites = true;
        const parserInitial = AiAssistantSettings(
          enabled: true,
          parserEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.openAiCompatible,
            baseUrl: 'https://api.openai.com/v1',
            modelId: 'gpt-4.1-mini',
            secretSlot: SecretStoreSlots.parserApiKey,
          ),
        );
        final parserController = AiAssistantSettingsController(
          initialSettings: parserInitial,
          secretStore: parserSecrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(parserController.dispose);

        await tester.pumpWidget(_wrapAiSection(parserController));
        await tester.pumpAndSettle();

        await parserController.updateSettings(
          parserInitial.copyWith(
            parserEndpoint: parserInitial.parserEndpoint.copyWith(
              baseUrl: 'https://api.deepseek.com/v1',
            ),
          ),
        );
        await tester.pumpAndSettle();

        // User types key without blurring (450ms debounce pending).
        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-deepseek-leaked',
        );

        // External revert back to original isolated OpenAI origin before debounce fires.
        await parserController.updateSettings(parserInitial);
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pumpAndSettle();

        expect(
          parserSecrets[SecretStoreSlots.parserApiKey],
          'sk-openai-parser-orig',
        );
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_parser_apikey_input'))
              .controller
              .text,
          'sk-openai-parser-orig',
        );
        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsNothing,
        );

        // Part 2: Triage (provider switch openai -> gemini -> openai while 450ms debounce pending).
        final triageSecrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.triageApiKey: 'sk-openai-triage-orig',
        })..failDeleteWrites = true;
        const triageInitial = AiAssistantSettings(
          enabled: true,
          triageEnabled: true,
          triageEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.openAiCompatible,
            baseUrl: 'https://api.openai.com/v1',
            modelId: 'gpt-4.1-nano',
            secretSlot: SecretStoreSlots.triageApiKey,
          ),
        );
        final triageController = AiAssistantSettingsController(
          initialSettings: triageInitial,
          secretStore: triageSecrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(triageController.dispose);

        await tester.pumpWidget(_wrapAiSection(triageController));
        await tester.pumpAndSettle();

        await triageController.updateSettings(
          triageInitial.copyWith(
            triageEndpoint: triageInitial.triageEndpoint.copyWith(
              provider: LlmProviderType.gemini,
              baseUrl: LlmProviderType.gemini.defaultBaseUrl,
              modelId: LlmProviderType.gemini.defaultModelId,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await _enterTextInKey(
          tester,
          'ai_triage_apikey_input',
          'sk-gemini-leaked',
        );

        await triageController.updateSettings(triageInitial);
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pumpAndSettle();

        expect(
          triageSecrets[SecretStoreSlots.triageApiKey],
          'sk-openai-triage-orig',
        );
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_triage_apikey_input'))
              .controller
              .text,
          'sk-openai-triage-orig',
        );
        expect(
          find.byKey(const ValueKey('ai_triage_secret_error_text')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'external or UI revert back to already-isolated cloud origin during slow key write triggers isolation clear for Parser and Triage',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        // Part 1: External revert while slow Write #1 (no awaitingOriginCommitUrl) is in flight.
        final secrets1 = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-parser-old',
          SecretStoreSlots.triageApiKey: 'sk-openai-triage-old',
        })..failDeleteWrites = true;
        const initialSettings1 = AiAssistantSettings(
          enabled: true,
          triageEnabled: true,
          parserEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.openAiCompatible,
            baseUrl: 'https://api.openai.com/v1',
            modelId: 'gpt-4.1-mini',
            secretSlot: SecretStoreSlots.parserApiKey,
          ),
          triageEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.openAiCompatible,
            baseUrl: 'https://api.openai.com/v1',
            modelId: 'gpt-4.1-nano',
            secretSlot: SecretStoreSlots.triageApiKey,
          ),
        );
        final controller1 = AiAssistantSettingsController(
          initialSettings: initialSettings1,
          secretStore: secrets1,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller1.dispose);

        await tester.pumpWidget(_wrapAiSection(controller1));
        await tester.pumpAndSettle();

        await controller1.updateSettings(
          initialSettings1.copyWith(
            parserEndpoint: initialSettings1.parserEndpoint.copyWith(
              baseUrl: 'https://api.deepseek.com/v1',
            ),
            triageEndpoint: initialSettings1.triageEndpoint.copyWith(
              provider: LlmProviderType.gemini,
              baseUrl: LlmProviderType.gemini.defaultBaseUrl,
              modelId: LlmProviderType.gemini.defaultModelId,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final slowWrite1 = Completer<void>();
        secrets1.writeDelay = slowWrite1;
        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-deepseek-inflight',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        await _enterTextInKey(
          tester,
          'ai_triage_apikey_input',
          'sk-gemini-inflight',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();

        // Storage deletes work again; external revert back to OpenAI while Write #1 is in flight.
        secrets1.failDeleteWrites = false;
        await controller1.updateSettings(initialSettings1);
        await tester.pump();

        secrets1.writeDelay = null;
        slowWrite1.complete();
        await tester.pumpAndSettle();

        expect(secrets1[SecretStoreSlots.parserApiKey], isNull);
        expect(secrets1[SecretStoreSlots.triageApiKey], isNull);

        // Part 2: UI Base URL revert back to OpenAI while slow Write #1 is in flight.
        final secrets2 = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-parser-old',
          SecretStoreSlots.triageApiKey: 'sk-openai-triage-old',
        })..failDeleteWrites = true;
        final controller2 = AiAssistantSettingsController(
          initialSettings: initialSettings1,
          secretStore: secrets2,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller2.dispose);

        await tester.pumpWidget(_wrapAiSection(controller2));
        await tester.pumpAndSettle();

        await controller2.updateSettings(
          initialSettings1.copyWith(
            parserEndpoint: initialSettings1.parserEndpoint.copyWith(
              baseUrl: 'https://api.deepseek.com/v1',
            ),
            triageEndpoint: initialSettings1.triageEndpoint.copyWith(
              baseUrl: 'https://api.deepseek.com/v1',
            ),
          ),
        );
        await tester.pumpAndSettle();

        final slowWrite2 = Completer<void>();
        secrets2.writeDelay = slowWrite2;
        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-deepseek-ui-parser',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        await _enterTextInKey(
          tester,
          'ai_triage_apikey_input',
          'sk-deepseek-ui-triage',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();

        secrets2.failDeleteWrites = false;
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.openai.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        await _enterTextInKey(
          tester,
          'ai_triage_baseurl_input',
          'https://api.openai.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();

        secrets2.writeDelay = null;
        slowWrite2.complete();
        await tester.pumpAndSettle();

        expect(secrets2[SecretStoreSlots.parserApiKey], isNull);
        expect(secrets2[SecretStoreSlots.triageApiKey], isNull);
        expect(
          controller2.settings.parserEndpoint.baseUrl,
          'https://api.openai.com/v1',
        );
        expect(
          controller2.settings.triageEndpoint.baseUrl,
          'https://api.openai.com/v1',
        );
      },
    );

    testWidgets(
      'unmount and Test Connection during in-flight provider switch after uncommitted cross-origin Base URL draft commit new provider for Parser and Triage',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const initialSettings = AiAssistantSettings(
          enabled: true,
          triageEnabled: true,
          parserEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.openAiCompatible,
            baseUrl: 'https://api.openai.com/v1',
            modelId: 'gpt-4.1-mini',
            secretSlot: SecretStoreSlots.parserApiKey,
          ),
          triageEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.openAiCompatible,
            baseUrl: 'https://api.openai.com/v1',
            modelId: 'gpt-4.1-nano',
            secretSlot: SecretStoreSlots.triageApiKey,
          ),
        );

        // Part 1: Unmount during slow provider switch after failed cross-origin draft.
        final secrets1 = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-parser-old',
          SecretStoreSlots.triageApiKey: 'sk-openai-triage-old',
        })..failDeleteWrites = true;
        final controller1 = AiAssistantSettingsController(
          initialSettings: initialSettings,
          secretStore: secrets1,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller1.dispose);

        await tester.pumpWidget(_wrapAiSection(controller1));
        await tester.pumpAndSettle();

        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await _enterTextInKey(
          tester,
          'ai_triage_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        secrets1.failDeleteWrites = false;
        final slowDelete1 = Completer<void>();
        secrets1.writeDelay = slowDelete1;

        final parserSelect1 = find.byKey(
          const ValueKey('ai_parser_provider_select'),
        );
        await tester.ensureVisible(parserSelect1);
        await tester.pumpAndSettle();
        await tester.tap(parserSelect1);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Google Gemini API').last);
        await tester.pump();

        final triageSelect1 = find.byKey(
          const ValueKey('ai_triage_provider_select'),
        );
        await tester.ensureVisible(triageSelect1);
        await tester.pumpAndSettle();
        await tester.tap(triageSelect1);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Google Gemini API').last);
        await tester.pump();

        await tester.pumpWidget(const SizedBox.shrink());
        secrets1.writeDelay = null;
        slowDelete1.complete();
        await tester.pumpAndSettle();

        expect(
          controller1.settings.parserEndpoint.provider,
          LlmProviderType.gemini,
        );
        expect(
          controller1.settings.triageEndpoint.provider,
          LlmProviderType.gemini,
        );
        expect(secrets1[SecretStoreSlots.parserApiKey], isNull);
        expect(secrets1[SecretStoreSlots.triageApiKey], isNull);

        // Part 2: Tap Test Connection during slow provider switch after failed cross-origin draft.
        final secrets2 = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-parser-old',
          SecretStoreSlots.triageApiKey: 'sk-openai-triage-old',
        })..failDeleteWrites = true;
        final parserService2 = _FakeParserService();
        final controller2 = AiAssistantSettingsController(
          initialSettings: initialSettings,
          secretStore: secrets2,
          parserService: parserService2,
          persistToSharedPreferences: false,
        );
        addTearDown(controller2.dispose);

        await tester.pumpWidget(_wrapAiSection(controller2));
        await tester.pumpAndSettle();

        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await _enterTextInKey(
          tester,
          'ai_triage_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        secrets2.failDeleteWrites = false;
        final slowDelete2 = Completer<void>();
        secrets2.writeDelay = slowDelete2;

        final parserSelect2 = find.byKey(
          const ValueKey('ai_parser_provider_select'),
        );
        await tester.ensureVisible(parserSelect2);
        await tester.pumpAndSettle();
        await tester.tap(parserSelect2);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Google Gemini API').last);
        await tester.pump();

        final triageSelect2 = find.byKey(
          const ValueKey('ai_triage_provider_select'),
        );
        await tester.ensureVisible(triageSelect2);
        await tester.pumpAndSettle();
        await tester.tap(triageSelect2);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Google Gemini API').last);
        await tester.pump();

        final parserTestBtn = find
            .byKey(const ValueKey('ai_parser_test_connection_btn'))
            .first;
        await tester.ensureVisible(parserTestBtn);
        await tester.tap(parserTestBtn);
        await tester.pump();

        final triageTestBtn = find
            .byKey(const ValueKey('ai_triage_test_connection_btn'))
            .first;
        await tester.ensureVisible(triageTestBtn);
        await tester.tap(triageTestBtn);
        await tester.pump();

        secrets2.writeDelay = null;
        slowDelete2.complete();
        await tester.pumpAndSettle();

        expect(
          controller2.settings.parserEndpoint.provider,
          LlmProviderType.gemini,
        );
        expect(
          controller2.settings.triageEndpoint.provider,
          LlmProviderType.gemini,
        );
        expect(parserService2.testConnectionCalls, 0);
      },
    );

    testWidgets(
      'external revert back to already-isolated local Ollama clears error banner without writing to SecretStore for Parser and Triage',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-legacy-parser',
          SecretStoreSlots.triageApiKey: 'sk-legacy-triage',
        })..failDeleteWrites = true;
        const initialSettings = AiAssistantSettings(
          enabled: true,
          triageEnabled: true,
          parserEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.ollama,
            baseUrl: 'http://127.0.0.1:11434/v1',
            modelId: 'qwen3.5:9b',
            secretSlot: SecretStoreSlots.parserApiKey,
          ),
          triageEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.ollama,
            baseUrl: 'http://127.0.0.1:11434/v1',
            modelId: 'qwen3.5:4b',
            secretSlot: SecretStoreSlots.triageApiKey,
          ),
        );
        final controller = AiAssistantSettingsController(
          initialSettings: initialSettings,
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        // External switch from Ollama -> OpenAI fails secret clear.
        await controller.updateSettings(
          initialSettings.copyWith(
            parserEndpoint: const LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
            triageEndpoint: const LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-nano',
              secretSlot: SecretStoreSlots.triageApiKey,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('ai_triage_secret_error_text')),
          findsOneWidget,
        );

        // External revert back to Ollama clears error banners and shows the local no-key notes.
        secrets.failDeleteWrites = false;
        secrets.writeLog.clear();
        await controller.updateSettings(initialSettings);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('ai_triage_secret_error_text')),
          findsNothing,
        );
        expect(secrets.writeLog, isEmpty);
        expect(
          find.byKey(const ValueKey('ai_parser_apikey_input')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('ai_triage_apikey_input')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('ai_parser_local_no_key_note')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('ai_triage_local_no_key_note')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'unmounting during in-flight origin-change isolation delete issues only one delete and commits target URL for Parser and Triage',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
          SecretStoreSlots.triageApiKey: 'sk-openai-triage-old',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
            triageEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4.1-nano',
              secretSlot: SecretStoreSlots.triageApiKey,
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        final slowDelete = Completer<void>();
        secrets.writeDelay = slowDelete;
        secrets.writeLog.clear();

        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        await _enterTextInKey(
          tester,
          'ai_triage_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();

        // Unmount while Delete #1 is still in flight.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        secrets.writeDelay = null;
        slowDelete.complete();
        await tester.pumpAndSettle();

        expect(
          secrets.writeLog
              .where((e) => e == '${SecretStoreSlots.parserApiKey}=<null>')
              .length,
          1,
        );
        expect(
          secrets.writeLog
              .where((e) => e == '${SecretStoreSlots.triageApiKey}=<null>')
              .length,
          1,
        );
        expect(secrets[SecretStoreSlots.parserApiKey], isNull);
        expect(secrets[SecretStoreSlots.triageApiKey], isNull);
        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.deepseek.com/v1',
        );
        expect(
          controller.settings.triageEndpoint.baseUrl,
          'https://api.deepseek.com/v1',
        );
      },
    );

    testWidgets(
      'controller.load() that does not overwrite pre-load external origin change preserves isolation failure and aborts Test Connection for Parser and Triage',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const initialSettings = AiAssistantSettings(
          enabled: true,
          triageEnabled: true,
          parserEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.openAiCompatible,
            baseUrl: 'https://api.openai.com/v1',
            modelId: 'gpt-4.1-mini',
            secretSlot: SecretStoreSlots.parserApiKey,
          ),
          triageEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.openAiCompatible,
            baseUrl: 'https://api.openai.com/v1',
            modelId: 'gpt-4.1-nano',
            secretSlot: SecretStoreSlots.triageApiKey,
          ),
        );
        SharedPreferences.setMockInitialValues(<String, Object>{
          AiAssistantSettingsController.storageKey: json.encode(
            initialSettings.toJson(),
          ),
        });

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-parser-old',
          SecretStoreSlots.triageApiKey: 'sk-openai-triage-old',
        })..failDeleteWrites = true;
        final parserService = _FakeParserService();
        final controller = AiAssistantSettingsController(
          initialSettings: initialSettings,
          secretStore: secrets,
          parserService: parserService,
          persistToSharedPreferences: true,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();
        expect(controller.isLoaded, isFalse);

        // Start load(), then perform an external pre-load mutation so
        // _mutationEpoch prevents load() from overwriting _settings.
        final loadFuture = controller.load();
        await controller.updateSettings(
          initialSettings.copyWith(
            parserEndpoint: initialSettings.parserEndpoint.copyWith(
              baseUrl: 'https://api.deepseek.com/v1',
            ),
            triageEndpoint: initialSettings.triageEndpoint.copyWith(
              baseUrl: 'https://api.deepseek.com/v1',
            ),
          ),
        );
        await loadFuture;
        await tester.pumpAndSettle();

        expect(controller.isLoaded, isTrue);
        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.deepseek.com/v1',
        );
        expect(
          controller.settings.triageEndpoint.baseUrl,
          'https://api.deepseek.com/v1',
        );
        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('ai_triage_secret_error_text')),
          findsOneWidget,
        );

        // Tapping Test Connection must abort and never send sk-openai-*-old to DeepSeek.
        final parserTestBtn = find
            .byKey(const ValueKey('ai_parser_test_connection_btn'))
            .first;
        await tester.ensureVisible(parserTestBtn);
        await tester.tap(parserTestBtn);
        await tester.pumpAndSettle();

        final triageTestBtn = find
            .byKey(const ValueKey('ai_triage_test_connection_btn'))
            .first;
        await tester.ensureVisible(triageTestBtn);
        await tester.tap(triageTestBtn);
        await tester.pumpAndSettle();

        expect(parserService.testConnectionCalls, 0);
        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('ai_triage_secret_error_text')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'controller.load() with same-origin modelId change discards mismatched debounced key and isolates in-flight key write for Parser and Triage',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const initialSettings = AiAssistantSettings(
          enabled: true,
          triageEnabled: true,
          parserEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.openAiCompatible,
            baseUrl: 'https://api.openai.com/v1',
            modelId: 'gpt-4.1-mini',
            secretSlot: SecretStoreSlots.parserApiKey,
          ),
          triageEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.openAiCompatible,
            baseUrl: 'https://api.openai.com/v1',
            modelId: 'gpt-4.1-nano',
            secretSlot: SecretStoreSlots.triageApiKey,
          ),
        );
        const storedSettings = AiAssistantSettings(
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
        );

        // Part 1a: Parser debounced (not blurred) target-origin key discarded on load().
        SharedPreferences.setMockInitialValues(<String, Object>{
          AiAssistantSettingsController.storageKey: json.encode(
            storedSettings.toJson(),
          ),
        });
        final secrets1a = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-parser-orig',
        })..failDeleteWrites = true;
        final controller1a = AiAssistantSettingsController(
          initialSettings: initialSettings,
          secretStore: secrets1a,
          parserService: _FakeParserService(),
          persistToSharedPreferences: true,
        );
        addTearDown(controller1a.dispose);

        await tester.pumpWidget(_wrapAiSection(controller1a));
        await tester.pumpAndSettle();

        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-deepseek-parser-key',
        );

        await controller1a.load();
        await tester.pump(const Duration(milliseconds: 600));
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();

        expect(
          secrets1a[SecretStoreSlots.parserApiKey],
          'sk-openai-parser-orig',
        );
        expect(controller1a.settings.parserEndpoint.modelId, 'gpt-5.4-mini');

        // Part 1b: Triage debounced (not blurred) target-origin key discarded on load().
        SharedPreferences.setMockInitialValues(<String, Object>{
          AiAssistantSettingsController.storageKey: json.encode(
            storedSettings.toJson(),
          ),
        });
        final secrets1b = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.triageApiKey: 'sk-openai-triage-orig',
        })..failDeleteWrites = true;
        final controller1b = AiAssistantSettingsController(
          initialSettings: initialSettings,
          secretStore: secrets1b,
          parserService: _FakeParserService(),
          persistToSharedPreferences: true,
        );
        addTearDown(controller1b.dispose);

        await tester.pumpWidget(_wrapAiSection(controller1b));
        await tester.pumpAndSettle();

        await _enterTextInKey(
          tester,
          'ai_triage_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        await _enterTextInKey(
          tester,
          'ai_triage_apikey_input',
          'sk-deepseek-triage-key',
        );

        await controller1b.load();
        await tester.pump(const Duration(milliseconds: 600));
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();

        expect(
          secrets1b[SecretStoreSlots.triageApiKey],
          'sk-openai-triage-orig',
        );
        expect(controller1b.settings.triageEndpoint.modelId, 'gpt-5.4-nano');

        // Part 2: Parser & Triage blurred (in-flight Write #1) triggers isolation clear on load().
        SharedPreferences.setMockInitialValues(<String, Object>{
          AiAssistantSettingsController.storageKey: json.encode(
            storedSettings.toJson(),
          ),
        });
        final secrets2 = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-parser-orig',
          SecretStoreSlots.triageApiKey: 'sk-openai-triage-orig',
        })..failDeleteWrites = true;
        final controller2 = AiAssistantSettingsController(
          initialSettings: initialSettings,
          secretStore: secrets2,
          parserService: _FakeParserService(),
          persistToSharedPreferences: true,
        );
        addTearDown(controller2.dispose);

        await tester.pumpWidget(_wrapAiSection(controller2));
        await tester.pumpAndSettle();

        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await _enterTextInKey(
          tester,
          'ai_triage_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        final slowWrite = Completer<void>();
        secrets2.writeDelay = slowWrite;
        secrets2.failDeleteWrites = false;

        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-deepseek-parser-inflight',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        await _enterTextInKey(
          tester,
          'ai_triage_apikey_input',
          'sk-deepseek-triage-inflight',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();

        await controller2.load();
        await tester.pump();

        secrets2.writeDelay = null;
        slowWrite.complete();
        await tester.pumpAndSettle();

        expect(secrets2[SecretStoreSlots.parserApiKey], isNull);
        expect(secrets2[SecretStoreSlots.triageApiKey], isNull);
        expect(controller2.settings.parserEndpoint.modelId, 'gpt-5.4-mini');
        expect(controller2.settings.triageEndpoint.modelId, 'gpt-5.4-nano');
      },
    );

    testWidgets(
      'editing/saving or unmounting with a new API key during an in-flight provider switch cancels provider switch for Parser and Triage',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const initialSettings = AiAssistantSettings(
          enabled: true,
          triageEnabled: true,
          parserEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.openAiCompatible,
            baseUrl: 'https://api.openai.com/v1',
            modelId: 'gpt-4.1-mini',
            secretSlot: SecretStoreSlots.parserApiKey,
          ),
          triageEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.openAiCompatible,
            baseUrl: 'https://api.openai.com/v1',
            modelId: 'gpt-4.1-nano',
            secretSlot: SecretStoreSlots.triageApiKey,
          ),
        );

        // Path A1 (Parser): type new key and unmount before debounce while slowDelete is in flight.
        final secretsA1 = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-old',
        });
        final controllerA1 = AiAssistantSettingsController(
          initialSettings: initialSettings,
          secretStore: secretsA1,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controllerA1.dispose);

        await tester.pumpWidget(_wrapAiSection(controllerA1));
        await tester.pumpAndSettle();

        final slowDeleteA1 = Completer<void>();
        secretsA1.writeDelay = slowDeleteA1;
        final parserSelectA1 = find.byKey(
          const ValueKey('ai_parser_provider_select'),
        );
        await tester.ensureVisible(parserSelectA1);
        await tester.pumpAndSettle();
        await tester.tap(parserSelectA1);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Google Gemini API').last);
        await tester.pump();

        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-openai-new',
        );
        await tester.pumpWidget(const SizedBox.shrink());
        secretsA1.writeDelay = null;
        slowDeleteA1.complete();
        await tester.pumpAndSettle();

        expect(
          controllerA1.settings.parserEndpoint.provider,
          LlmProviderType.openAiCompatible,
        );
        expect(secretsA1[SecretStoreSlots.parserApiKey], 'sk-openai-new');

        // Path A2 (Triage): type new key and unmount before debounce while slowDelete is in flight.
        final secretsA2 = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.triageApiKey: 'sk-openai-old',
        });
        final controllerA2 = AiAssistantSettingsController(
          initialSettings: initialSettings,
          secretStore: secretsA2,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controllerA2.dispose);

        await tester.pumpWidget(_wrapAiSection(controllerA2));
        await tester.pumpAndSettle();

        final slowDeleteA2 = Completer<void>();
        secretsA2.writeDelay = slowDeleteA2;
        final triageSelectA2 = find.byKey(
          const ValueKey('ai_triage_provider_select'),
        );
        await tester.ensureVisible(triageSelectA2);
        await tester.pumpAndSettle();
        await tester.tap(triageSelectA2);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Google Gemini API').last);
        await tester.pump();

        await _enterTextInKey(
          tester,
          'ai_triage_apikey_input',
          'sk-openai-new',
        );
        await tester.pumpWidget(const SizedBox.shrink());
        secretsA2.writeDelay = null;
        slowDeleteA2.complete();
        await tester.pumpAndSettle();

        expect(
          controllerA2.settings.triageEndpoint.provider,
          LlmProviderType.openAiCompatible,
        );
        expect(secretsA2[SecretStoreSlots.triageApiKey], 'sk-openai-new');

        // Path B (Parser & Triage): type new key and blur while slowDelete is in flight.
        final secretsB = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-parser-old',
          SecretStoreSlots.triageApiKey: 'sk-openai-triage-old',
        });
        final controllerB = AiAssistantSettingsController(
          initialSettings: initialSettings,
          secretStore: secretsB,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controllerB.dispose);

        await tester.pumpWidget(_wrapAiSection(controllerB));
        await tester.pumpAndSettle();

        final slowDeleteB = Completer<void>();
        secretsB.writeDelay = slowDeleteB;

        final parserSelectB = find.byKey(
          const ValueKey('ai_parser_provider_select'),
        );
        await tester.ensureVisible(parserSelectB);
        await tester.pumpAndSettle();
        await tester.tap(parserSelectB);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Google Gemini API').last);
        await tester.pump();

        final triageSelectB = find.byKey(
          const ValueKey('ai_triage_provider_select'),
        );
        await tester.ensureVisible(triageSelectB);
        await tester.pumpAndSettle();
        await tester.tap(triageSelectB);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Google Gemini API').last);
        await tester.pump();

        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-openai-parser-new',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        await _enterTextInKey(
          tester,
          'ai_triage_apikey_input',
          'sk-openai-triage-new',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();

        secretsB.writeDelay = null;
        slowDeleteB.complete();
        await tester.pumpAndSettle();

        expect(
          controllerB.settings.parserEndpoint.provider,
          LlmProviderType.openAiCompatible,
        );
        expect(
          controllerB.settings.triageEndpoint.provider,
          LlmProviderType.openAiCompatible,
        );
        expect(secretsB[SecretStoreSlots.parserApiKey], 'sk-openai-parser-new');
        expect(secretsB[SecretStoreSlots.triageApiKey], 'sk-openai-triage-new');
      },
    );

    testWidgets(
      'local provider isolation uses exact-provider checks on Base URL edit, blur, Test Connection, and subsequent external updates for Parser and Triage',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        // Path A: Cloud -> Ollama failed external clear + Base URL edit & blur.
        final secretsA = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-openai-parser-secret',
          SecretStoreSlots.triageApiKey: 'sk-openai-triage-secret',
        })..failDeleteWrites = true;
        const initialCloud = AiAssistantSettings(
          enabled: true,
          triageEnabled: true,
          parserEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.openAiCompatible,
            baseUrl: 'https://api.openai.com/v1',
            modelId: 'gpt-4.1-mini',
            secretSlot: SecretStoreSlots.parserApiKey,
          ),
          triageEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.openAiCompatible,
            baseUrl: 'https://api.openai.com/v1',
            modelId: 'gpt-4.1-nano',
            secretSlot: SecretStoreSlots.triageApiKey,
          ),
        );
        final parserServiceA = _FakeParserService();
        final controllerA = AiAssistantSettingsController(
          initialSettings: initialCloud,
          secretStore: secretsA,
          parserService: parserServiceA,
          persistToSharedPreferences: false,
        );
        addTearDown(controllerA.dispose);

        await tester.pumpWidget(_wrapAiSection(controllerA));
        await tester.pumpAndSettle();

        await controllerA.updateSettings(
          initialCloud.copyWith(
            parserEndpoint: const LlmEndpointConfig(
              provider: LlmProviderType.ollama,
              baseUrl: 'http://127.0.0.1:11434/v1',
              modelId: 'qwen3.5:9b',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
            triageEndpoint: const LlmEndpointConfig(
              provider: LlmProviderType.ollama,
              baseUrl: 'http://127.0.0.1:11434/v1',
              modelId: 'qwen3.5:4b',
              secretSlot: SecretStoreSlots.triageApiKey,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('ai_triage_secret_error_text')),
          findsOneWidget,
        );

        // Edit Ollama Base URL (11434 -> 11435) and blur while secret delete still fails.
        await _enterTextInKey(
          tester,
          'ai_parser_baseurl_input',
          'http://127.0.0.1:11435/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await _enterTextInKey(
          tester,
          'ai_triage_baseurl_input',
          'http://127.0.0.1:11435/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('ai_triage_secret_error_text')),
          findsOneWidget,
        );
        expect(
          secretsA[SecretStoreSlots.parserApiKey],
          'sk-openai-parser-secret',
        );
        expect(
          secretsA[SecretStoreSlots.triageApiKey],
          'sk-openai-triage-secret',
        );
        expect(
          controllerA.settings.parserEndpoint.baseUrl,
          'http://127.0.0.1:11434/v1',
        );
        expect(
          controllerA.settings.triageEndpoint.baseUrl,
          'http://127.0.0.1:11434/v1',
        );

        // Clicking Test Connection while updated local Base URL failed isolation clear
        // must abort instead of silently testing the stale persisted 11434 URL.
        final parserTestBtnA = find
            .byKey(const ValueKey('ai_parser_test_connection_btn'))
            .first;
        await tester.ensureVisible(parserTestBtnA);
        await tester.tap(parserTestBtnA);
        await tester.pumpAndSettle();

        final triageTestBtnA = find
            .byKey(const ValueKey('ai_triage_test_connection_btn'))
            .first;
        await tester.ensureVisible(triageTestBtnA);
        await tester.tap(triageTestBtnA);
        await tester.pumpAndSettle();

        expect(parserServiceA.testConnectionCalls, 0);
        expect(
          find.textContaining('Connection test aborted'),
          findsNWidgets(2),
        );

        // Subsequent external local endpoint update after storage recovers retries isolation clear.
        secretsA.failDeleteWrites = false;
        await controllerA.updateSettings(
          controllerA.settings.copyWith(
            parserEndpoint: controllerA.settings.parserEndpoint.copyWith(
              modelId: 'qwen3.5:14b',
            ),
            triageEndpoint: controllerA.settings.triageEndpoint.copyWith(
              modelId: 'qwen3.5:7b',
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(secretsA[SecretStoreSlots.parserApiKey], isNull);
        expect(secretsA[SecretStoreSlots.triageApiKey], isNull);
        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('ai_triage_secret_error_text')),
          findsNothing,
        );

        // Path B: Ollama -> LM Studio failed external clear + blur & Test Connection.
        final secretsB = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-ollama-parser-local',
          SecretStoreSlots.triageApiKey: 'sk-ollama-triage-local',
        })..failDeleteWrites = true;
        const initialOllama = AiAssistantSettings(
          enabled: true,
          triageEnabled: true,
          parserEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.ollama,
            baseUrl: 'http://127.0.0.1:11434/v1',
            modelId: 'qwen3.5:9b',
            secretSlot: SecretStoreSlots.parserApiKey,
          ),
          triageEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.ollama,
            baseUrl: 'http://127.0.0.1:11434/v1',
            modelId: 'qwen3.5:4b',
            secretSlot: SecretStoreSlots.triageApiKey,
          ),
        );
        final controllerB = AiAssistantSettingsController(
          initialSettings: initialOllama,
          secretStore: secretsB,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controllerB.dispose);

        await tester.pumpWidget(_wrapAiSection(controllerB));
        await tester.pumpAndSettle();

        await controllerB.updateSettings(
          initialOllama.copyWith(
            parserEndpoint: const LlmEndpointConfig(
              provider: LlmProviderType.lmStudio,
              baseUrl: 'http://127.0.0.1:1234/v1',
              modelId: 'qwen3.5:9b',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
            triageEndpoint: const LlmEndpointConfig(
              provider: LlmProviderType.lmStudio,
              baseUrl: 'http://127.0.0.1:1234/v1',
              modelId: 'qwen3.5:4b',
              secretSlot: SecretStoreSlots.triageApiKey,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('ai_triage_secret_error_text')),
          findsOneWidget,
        );

        // Blur Base URL fields -> error banners must stay visible.
        await tester.ensureVisible(
          find.byKey(const ValueKey('ai_parser_baseurl_input')).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(_editableForKey('ai_parser_baseurl_input'));
        await tester.pump();
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const ValueKey('ai_triage_baseurl_input')).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(_editableForKey('ai_triage_baseurl_input'));
        await tester.pump();
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('ai_triage_secret_error_text')),
          findsOneWidget,
        );

        // Tap Test Connection -> error banners must still stay visible.
        final parserTestBtn = find
            .byKey(const ValueKey('ai_parser_test_connection_btn'))
            .first;
        await tester.ensureVisible(parserTestBtn);
        await tester.tap(parserTestBtn);
        await tester.pumpAndSettle();

        final triageTestBtn = find
            .byKey(const ValueKey('ai_triage_test_connection_btn'))
            .first;
        await tester.ensureVisible(triageTestBtn);
        await tester.tap(triageTestBtn);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('ai_triage_secret_error_text')),
          findsOneWidget,
        );
        expect(
          secretsB[SecretStoreSlots.parserApiKey],
          'sk-ollama-parser-local',
        );
        expect(
          secretsB[SecretStoreSlots.triageApiKey],
          'sk-ollama-triage-local',
        );
      },
    );

    testWidgets(
      'completed pre-load API key writes are isolated across provider/origin changes when controller.load() finishes for Parser and Triage',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        // Case 1: Unloaded OpenAI -> SharedPreferences stores Gemini on same default slots.
        const initialOpenAi = AiAssistantSettings(
          enabled: true,
          triageEnabled: true,
          parserEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.openAiCompatible,
            baseUrl: 'https://api.openai.com/v1',
            modelId: 'gpt-4.1-mini',
            secretSlot: SecretStoreSlots.parserApiKey,
          ),
          triageEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.openAiCompatible,
            baseUrl: 'https://api.openai.com/v1',
            modelId: 'gpt-4.1-nano',
            secretSlot: SecretStoreSlots.triageApiKey,
          ),
        );
        const storedGemini = AiAssistantSettings(
          enabled: true,
          triageEnabled: true,
          parserEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.gemini,
            baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
            modelId: 'gemini-2.5-pro',
            secretSlot: SecretStoreSlots.parserApiKey,
          ),
          triageEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.gemini,
            baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
            modelId: 'gemini-2.5-flash',
            secretSlot: SecretStoreSlots.triageApiKey,
          ),
        );
        SharedPreferences.setMockInitialValues(<String, Object>{
          AiAssistantSettingsController.storageKey: json.encode(
            storedGemini.toJson(),
          ),
        });
        final secrets1 = _RecordingSecretStore();
        final controller1 = AiAssistantSettingsController(
          initialSettings: initialOpenAi,
          secretStore: secrets1,
          parserService: _FakeParserService(),
          persistToSharedPreferences: true,
        );
        addTearDown(controller1.dispose);

        await tester.pumpWidget(_wrapAiSection(controller1));
        await tester.pumpAndSettle();
        expect(controller1.isLoaded, isFalse);

        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-openai-parser-preload',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        await _enterTextInKey(
          tester,
          'ai_triage_apikey_input',
          'sk-openai-triage-preload',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        expect(
          secrets1[SecretStoreSlots.parserApiKey],
          'sk-openai-parser-preload',
        );
        expect(
          secrets1[SecretStoreSlots.triageApiKey],
          'sk-openai-triage-preload',
        );

        await controller1.load();
        await tester.pumpAndSettle();

        expect(controller1.isLoaded, isTrue);
        expect(
          controller1.settings.parserEndpoint.provider,
          LlmProviderType.gemini,
        );
        expect(
          controller1.settings.triageEndpoint.provider,
          LlmProviderType.gemini,
        );
        expect(secrets1[SecretStoreSlots.parserApiKey], isNull);
        expect(secrets1[SecretStoreSlots.triageApiKey], isNull);
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_parser_apikey_input'))
              .controller
              .text,
          isEmpty,
        );
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_triage_apikey_input'))
              .controller
              .text,
          isEmpty,
        );

        // Case 2: Unloaded OpenAI -> SharedPreferences stores DeepSeek, failDeleteWrites = true.
        const storedDeepSeek = AiAssistantSettings(
          enabled: true,
          triageEnabled: true,
          parserEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.openAiCompatible,
            baseUrl: 'https://api.deepseek.com/v1',
            modelId: 'deepseek-chat',
            secretSlot: SecretStoreSlots.parserApiKey,
          ),
          triageEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.openAiCompatible,
            baseUrl: 'https://api.deepseek.com/v1',
            modelId: 'deepseek-chat',
            secretSlot: SecretStoreSlots.triageApiKey,
          ),
        );
        SharedPreferences.setMockInitialValues(<String, Object>{
          AiAssistantSettingsController.storageKey: json.encode(
            storedDeepSeek.toJson(),
          ),
        });
        final secrets2 = _RecordingSecretStore();
        final parserService2 = _FakeParserService();
        final controller2 = AiAssistantSettingsController(
          initialSettings: initialOpenAi,
          secretStore: secrets2,
          parserService: parserService2,
          persistToSharedPreferences: true,
        );
        addTearDown(controller2.dispose);

        await tester.pumpWidget(_wrapAiSection(controller2));
        await tester.pumpAndSettle();
        expect(controller2.isLoaded, isFalse);

        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-openai-parser-preload-2',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        await _enterTextInKey(
          tester,
          'ai_triage_apikey_input',
          'sk-openai-triage-preload-2',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        expect(
          secrets2[SecretStoreSlots.parserApiKey],
          'sk-openai-parser-preload-2',
        );
        expect(
          secrets2[SecretStoreSlots.triageApiKey],
          'sk-openai-triage-preload-2',
        );

        secrets2.failDeleteWrites = true;
        await controller2.load();
        await tester.pumpAndSettle();

        expect(
          controller2.settings.parserEndpoint.baseUrl,
          'https://api.deepseek.com/v1',
        );
        expect(
          controller2.settings.triageEndpoint.baseUrl,
          'https://api.deepseek.com/v1',
        );
        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('ai_triage_secret_error_text')),
          findsOneWidget,
        );

        final parserTestBtn2 = find
            .byKey(const ValueKey('ai_parser_test_connection_btn'))
            .first;
        await tester.ensureVisible(parserTestBtn2);
        await tester.tap(parserTestBtn2);
        await tester.pumpAndSettle();

        final triageTestBtn2 = find
            .byKey(const ValueKey('ai_triage_test_connection_btn'))
            .first;
        await tester.ensureVisible(triageTestBtn2);
        await tester.tap(triageTestBtn2);
        await tester.pumpAndSettle();

        expect(parserService2.testConnectionCalls, 0);
        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('ai_triage_secret_error_text')),
          findsOneWidget,
        );

        // Case 3: Unloaded OpenAI -> SharedPreferences stores local Ollama.
        const storedOllama = AiAssistantSettings(
          enabled: true,
          triageEnabled: true,
          parserEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.ollama,
            baseUrl: 'http://127.0.0.1:11434/v1',
            modelId: 'qwen3.5:9b',
            secretSlot: SecretStoreSlots.parserApiKey,
          ),
          triageEndpoint: LlmEndpointConfig(
            provider: LlmProviderType.ollama,
            baseUrl: 'http://127.0.0.1:11434/v1',
            modelId: 'qwen3.5:4b',
            secretSlot: SecretStoreSlots.triageApiKey,
          ),
        );
        SharedPreferences.setMockInitialValues(<String, Object>{
          AiAssistantSettingsController.storageKey: json.encode(
            storedOllama.toJson(),
          ),
        });
        final secrets3 = _RecordingSecretStore();
        final controller3 = AiAssistantSettingsController(
          initialSettings: initialOpenAi,
          secretStore: secrets3,
          parserService: _FakeParserService(),
          persistToSharedPreferences: true,
        );
        addTearDown(controller3.dispose);

        await tester.pumpWidget(_wrapAiSection(controller3));
        await tester.pumpAndSettle();
        expect(controller3.isLoaded, isFalse);

        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-openai-preload-parser',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        await _enterTextInKey(
          tester,
          'ai_triage_apikey_input',
          'sk-openai-preload-triage',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        expect(
          secrets3[SecretStoreSlots.parserApiKey],
          'sk-openai-preload-parser',
        );
        expect(
          secrets3[SecretStoreSlots.triageApiKey],
          'sk-openai-preload-triage',
        );

        await controller3.load();
        await tester.pumpAndSettle();

        expect(
          controller3.settings.parserEndpoint.provider,
          LlmProviderType.ollama,
        );
        expect(
          controller3.settings.triageEndpoint.provider,
          LlmProviderType.ollama,
        );
        expect(secrets3[SecretStoreSlots.parserApiKey], isNull);
        expect(secrets3[SecretStoreSlots.triageApiKey], isNull);
        expect(
          find.byKey(const ValueKey('ai_parser_apikey_input')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('ai_triage_apikey_input')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('ai_parser_local_no_key_note')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('ai_triage_local_no_key_note')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'cloud endpoint Base URL blur and same-provider external update preserve non-isolation secret error banners for Parser and Triage',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore()..failAllWrites = true;
        const initialCloud = AiAssistantSettings(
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
            modelId: 'gpt-5-nano',
            secretSlot: SecretStoreSlots.triageApiKey,
          ),
        );
        final controller = AiAssistantSettingsController(
          initialSettings: initialCloud,
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        // Trigger non-isolation secret write failure on cloud API keys.
        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-cloud-parser-secret',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        await _enterTextInKey(
          tester,
          'ai_triage_apikey_input',
          'sk-cloud-triage-secret',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('ai_triage_secret_error_text')),
          findsOneWidget,
        );

        // Focus and blur unchanged cloud Base URL inputs -> banners must stay visible.
        await tester.ensureVisible(
          find.byKey(const ValueKey('ai_parser_baseurl_input')).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(_editableForKey('ai_parser_baseurl_input'));
        await tester.pump();
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const ValueKey('ai_triage_baseurl_input')).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(_editableForKey('ai_triage_baseurl_input'));
        await tester.pump();
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('ai_triage_secret_error_text')),
          findsOneWidget,
        );

        // External same-provider modelId update -> banners must still remain visible.
        await controller.updateSettings(
          initialCloud.copyWith(
            parserEndpoint: initialCloud.parserEndpoint.copyWith(
              modelId: 'gpt-5.4-nano',
            ),
            triageEndpoint: initialCloud.triageEndpoint.copyWith(
              modelId: 'gpt-5-nano',
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('ai_triage_secret_error_text')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Model Cost Registry header right-aligns Add Custom Model on wide viewports and wraps cleanly on narrow viewports',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(enabled: true),
          secretStore: _RecordingSecretStore(),
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        final titleFinder = find.text('Model Cost Registry');
        final buttonFinder = find
            .byKey(const ValueKey('ai_add_custom_model_btn'))
            .first;
        final cardFinder = find.ancestor(
          of: titleFinder,
          matching: find.byType(LyraCard),
        );

        await tester.ensureVisible(buttonFinder);
        await tester.pumpAndSettle();

        final cardRect = tester.getRect(cardFinder.first);
        final titleRect = tester.getRect(titleFinder.first);
        final buttonRect = tester.getRect(buttonFinder);

        // On 1280px wide viewport, button sits near card's right content edge
        // (LyraSpacing.lg = 24.0 inner padding) and well right of the title.
        expect(
          (cardRect.right - LyraSpacing.lg) - buttonRect.right,
          lessThanOrEqualTo(4.0),
        );
        expect(buttonRect.left, greaterThan(titleRect.right + 100.0));
        expect(
          (buttonRect.center.dy - titleRect.center.dy).abs(),
          lessThan(40.0),
        );

        // Narrow viewport still wraps without overflow errors.
        tester.view.physicalSize = const Size(380, 1600);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final narrowTitleRect = tester.getRect(titleFinder.first);
        final narrowButtonRect = tester.getRect(buttonFinder);
        expect(narrowButtonRect.top, greaterThan(narrowTitleRect.bottom));
      },
    );

    testWidgets(
      're-selecting active Provider preserves custom Base URL, Model ID, pricingProviderId, and API key, and cancels pending provider switch for Parser and Triage',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-deepseek-parser',
          SecretStoreSlots.triageApiKey: 'sk-deepseek-triage',
        });
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.deepseek.com/v1',
              modelId: 'deepseek-v4-pro',
              pricingProviderId: 'deepseek',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
            triageEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.deepseek.com/v1',
              modelId: 'deepseek-flash',
              pricingProviderId: 'deepseek',
              secretSlot: SecretStoreSlots.triageApiKey,
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();
        secrets.writeLog.clear();

        // Re-select active OpenAI-Compatible API for Parser.
        final parserSelect = find
            .byKey(const ValueKey('ai_parser_provider_select'))
            .first;
        await tester.ensureVisible(parserSelect);
        await tester.tap(parserSelect);
        await tester.pumpAndSettle();
        await tester.tap(
          find
              .descendant(
                of: find.byType(ListView),
                matching: find.text(
                  LlmProviderType.openAiCompatible.displayName,
                ),
              )
              .last,
        );
        await tester.pumpAndSettle();

        // Re-select active OpenAI-Compatible API for Triage.
        final triageSelect = find
            .byKey(const ValueKey('ai_triage_provider_select'))
            .first;
        await tester.ensureVisible(triageSelect);
        await tester.tap(triageSelect);
        await tester.pumpAndSettle();
        await tester.tap(
          find
              .descendant(
                of: find.byType(ListView),
                matching: find.text(
                  LlmProviderType.openAiCompatible.displayName,
                ),
              )
              .last,
        );
        await tester.pumpAndSettle();

        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.deepseek.com/v1',
        );
        expect(controller.settings.parserEndpoint.modelId, 'deepseek-v4-pro');
        expect(
          controller.settings.parserEndpoint.pricingProviderId,
          'deepseek',
        );
        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-deepseek-parser');

        expect(
          controller.settings.triageEndpoint.baseUrl,
          'https://api.deepseek.com/v1',
        );
        expect(controller.settings.triageEndpoint.modelId, 'deepseek-flash');
        expect(
          controller.settings.triageEndpoint.pricingProviderId,
          'deepseek',
        );
        expect(secrets[SecretStoreSlots.triageApiKey], 'sk-deepseek-triage');
        expect(secrets.writeLog, isEmpty);

        // Now start a pending switch to Gemini (held by writeDelay), then re-select
        // OpenAI-Compatible before writeDelay completes -> cancels switch without clobbering.
        final switchDelay = Completer<void>();
        secrets.writeDelay = switchDelay;

        await tester.ensureVisible(parserSelect);
        await tester.tap(parserSelect);
        await tester.pumpAndSettle();
        await tester.tap(
          find
              .descendant(
                of: find.byType(ListView),
                matching: find.text(LlmProviderType.gemini.displayName),
              )
              .last,
        );
        await tester.pump();

        await tester.ensureVisible(triageSelect);
        await tester.tap(triageSelect);
        await tester.pumpAndSettle();
        await tester.tap(
          find
              .descendant(
                of: find.byType(ListView),
                matching: find.text(LlmProviderType.gemini.displayName),
              )
              .last,
        );
        await tester.pump();

        // Re-select OpenAI-Compatible while both switches are in flight.
        await tester.ensureVisible(parserSelect);
        await tester.tap(parserSelect);
        await tester.pumpAndSettle();
        await tester.tap(
          find
              .descendant(
                of: find.byType(ListView),
                matching: find.text(
                  LlmProviderType.openAiCompatible.displayName,
                ),
              )
              .last,
        );
        await tester.pump();

        await tester.ensureVisible(triageSelect);
        await tester.tap(triageSelect);
        await tester.pumpAndSettle();
        await tester.tap(
          find
              .descendant(
                of: find.byType(ListView),
                matching: find.text(
                  LlmProviderType.openAiCompatible.displayName,
                ),
              )
              .last,
        );
        await tester.pump();

        switchDelay.complete();
        secrets.writeDelay = null;
        await tester.pumpAndSettle();

        expect(
          controller.settings.parserEndpoint.provider,
          LlmProviderType.openAiCompatible,
        );
        expect(
          controller.settings.parserEndpoint.baseUrl,
          'https://api.deepseek.com/v1',
        );
        expect(controller.settings.parserEndpoint.modelId, 'deepseek-v4-pro');
        expect(
          controller.settings.parserEndpoint.pricingProviderId,
          'deepseek',
        );

        expect(
          controller.settings.triageEndpoint.provider,
          LlmProviderType.openAiCompatible,
        );
        expect(
          controller.settings.triageEndpoint.baseUrl,
          'https://api.deepseek.com/v1',
        );
        expect(controller.settings.triageEndpoint.modelId, 'deepseek-flash');
        expect(
          controller.settings.triageEndpoint.pricingProviderId,
          'deepseek',
        );
      },
    );

    testWidgets(
      'local Ollama and LM Studio endpoints hide API key inputs, show plain-language note, skip SecretStore reads/writes, and keep cloud-to-local clear failure banner',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-preexisting-parser',
          SecretStoreSlots.triageApiKey: 'sk-preexisting-triage',
        });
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
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('ai_parser_apikey_input')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('ai_triage_apikey_input')),
          findsNothing,
        );
        final parserNote = tester.widget<Text>(
          find.byKey(const ValueKey('ai_parser_local_no_key_note')),
        );
        final triageNote = tester.widget<Text>(
          find.byKey(const ValueKey('ai_triage_local_no_key_note')),
        );
        expect(parserNote.data, contains('OpenAI-Compatible API'));
        expect(triageNote.data, contains('OpenAI-Compatible API'));
        expect(secrets.readLog, isEmpty);
        expect(secrets.writeLog, isEmpty);

        // Cloud -> Local with failed secret clear must still render secret_error_text
        // alongside the local no-key note.
        final cloudSecrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-cloud-parser',
        })..failDeleteWrites = true;
        final cloudController = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-5.4-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: cloudSecrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(cloudController.dispose);

        await tester.pumpWidget(_wrapAiSection(cloudController));
        await tester.pumpAndSettle();

        await cloudController.updateSettings(
          cloudController.settings.copyWith(
            parserEndpoint: const LlmEndpointConfig(
              provider: LlmProviderType.ollama,
              baseUrl: 'http://127.0.0.1:11434/v1',
              modelId: 'qwen3.5:9b',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('ai_parser_apikey_input')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('ai_parser_local_no_key_note')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'icon-only controls expose explicit screen-reader labels with slot and model context',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final semantics = tester.ensureSemantics();
        try {
          final registry = ModelCostRegistry(
            customProfiles: const <ModelCostProfile>[
              ModelCostProfile(
                providerId: 'openai',
                modelId: 'gpt-5.4-mini',
                displayName: 'OpenAI — GPT-5.4 mini (Custom)',
                inputUsdPer1m: 0.90,
                outputUsdPer1m: 4.90,
                isCustom: true,
              ),
              ModelCostProfile(
                providerId: 'openai',
                modelId: 'pure-custom-model',
                displayName: 'Pure Custom Model',
                inputUsdPer1m: 1.00,
                outputUsdPer1m: 2.00,
                isCustom: true,
              ),
            ],
          );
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
                provider: LlmProviderType.gemini,
                baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
                modelId: 'gemini-3.1-flash-lite',
                secretSlot: SecretStoreSlots.triageApiKey,
              ),
            ),
            secretStore: _RecordingSecretStore(),
            parserService: _FakeParserService(),
            costRegistry: registry,
            persistToSharedPreferences: false,
          );
          addTearDown(controller.dispose);

          await tester.pumpWidget(_wrapAiSection(controller));
          await tester.pumpAndSettle();

          final showParserToggle = find.bySemanticsLabel('Show Parser API key');
          expect(showParserToggle, findsOneWidget);
          await tester.ensureVisible(showParserToggle);
          await tester.tap(showParserToggle);
          await tester.pumpAndSettle();
          expect(find.bySemanticsLabel('Hide Parser API key'), findsOneWidget);

          final showTriageToggle = find.bySemanticsLabel('Show Triage API key');
          expect(showTriageToggle, findsOneWidget);
          await tester.ensureVisible(showTriageToggle);
          await tester.tap(showTriageToggle);
          await tester.pumpAndSettle();
          expect(find.bySemanticsLabel('Hide Triage API key'), findsOneWidget);

          expect(
            find.bySemanticsLabel(
              'Edit pricing for OpenAI — GPT-5.4 mini (Custom)',
            ),
            findsOneWidget,
          );
          expect(
            find.bySemanticsLabel(
              'Reset pricing for OpenAI — GPT-5.4 mini (Custom) to default',
            ),
            findsOneWidget,
          );
          expect(
            find.bySemanticsLabel('Delete custom model Pure Custom Model'),
            findsOneWidget,
          );
        } finally {
          semantics.dispose();
        }
      },
    );

    testWidgets(
      'animations honor LyraPerformanceConfig.low and MediaQuery disableAnimations',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: true,
          ),
          secretStore: _RecordingSecretStore(),
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        // 1. LyraPerformanceConfig.low() disables AnimatedSize and sets dialog durations to zero.
        await tester.pumpWidget(
          _wrapAiSection(
            controller,
            performance: const LyraPerformanceConfig.low(),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(AnimatedSize), findsNothing);

        final addBtn = find
            .byKey(const ValueKey('ai_add_custom_model_btn'))
            .first;
        await tester.ensureVisible(addBtn);
        await tester.tap(addBtn);
        await tester.pumpAndSettle();

        final dialogAnimatedPadding = tester.widget<AnimatedPadding>(
          find.byType(AnimatedPadding).last,
        );
        expect(dialogAnimatedPadding.duration, Duration.zero);
        final dialogRoute = ModalRoute.of(
          tester.element(
            find.byKey(const ValueKey('custom_model_save_btn')).first,
          ),
        );
        expect(dialogRoute?.transitionDuration, Duration.zero);

        await tester.tap(
          find.byKey(const ValueKey('custom_model_cancel_btn')).first,
        );
        await tester.pumpAndSettle();

        // 2. OS Reduce Motion (MediaQueryData.disableAnimations = true) with high performance.
        await tester.pumpWidget(
          _wrapAiSection(
            controller,
            performance: const LyraPerformanceConfig.high(),
            disableAnimations: true,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(AnimatedSize), findsNothing);

        await tester.ensureVisible(addBtn);
        await tester.tap(addBtn);
        await tester.pumpAndSettle();

        final reducedMotionPadding = tester.widget<AnimatedPadding>(
          find.byType(AnimatedPadding).last,
        );
        expect(reducedMotionPadding.duration, Duration.zero);
        final reducedMotionRoute = ModalRoute.of(
          tester.element(
            find.byKey(const ValueKey('custom_model_save_btn')).first,
          ),
        );
        expect(reducedMotionRoute?.transitionDuration, Duration.zero);

        await tester.tap(
          find.byKey(const ValueKey('custom_model_cancel_btn')).first,
        );
        await tester.pumpAndSettle();

        // 3. High performance without reduce motion keeps AnimatedSize enabled.
        await tester.pumpWidget(
          _wrapAiSection(
            controller,
            performance: const LyraPerformanceConfig.high(),
            disableAnimations: false,
          ),
        );
        await tester.pumpAndSettle();
        final highAnimatedSizes = tester
            .widgetList<AnimatedSize>(find.byType(AnimatedSize))
            .toList();
        expect(highAnimatedSizes.length, 2);
        for (final widget in highAnimatedSizes) {
          expect(widget.duration, LyraAnimation.normal);
        }
      },
    );

    testWidgets(
      'built-in model override uses Reset wording in confirmation dialog while purely custom model uses Delete wording',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final registry = ModelCostRegistry(
          customProfiles: const <ModelCostProfile>[
            ModelCostProfile(
              providerId: 'openai',
              modelId: 'gpt-5.4-mini',
              displayName: 'OpenAI — GPT-5.4 mini (Edited)',
              inputUsdPer1m: 1.25,
              outputUsdPer1m: 5.50,
              isCustom: true,
            ),
            ModelCostProfile(
              providerId: 'openai',
              modelId: 'my-custom-only',
              displayName: 'My Custom Only',
              inputUsdPer1m: 2.00,
              outputUsdPer1m: 6.00,
              isCustom: true,
            ),
          ],
        );
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(enabled: true),
          secretStore: _RecordingSecretStore(),
          parserService: _FakeParserService(),
          costRegistry: registry,
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        // 1. Built-in override -> Reset Model Pricing? / Reset
        final resetBtn = find.byKey(
          const ValueKey('delete_model_openai::gpt-5.4-mini'),
        );
        await tester.ensureVisible(resetBtn);
        await tester.tap(resetBtn);
        await tester.pumpAndSettle();

        expect(find.text('Reset Model Pricing?'), findsOneWidget);
        expect(find.text('Delete Custom Model?'), findsNothing);
        expect(find.textContaining('built-in default pricing'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('confirm_delete_model_confirm_btn')),
            matching: find.text('Reset'),
          ),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey('confirm_delete_model_confirm_btn')).first,
        );
        await tester.pumpAndSettle();

        // Restored built-in profile stays in registry without custom override button.
        expect(
          find.byKey(const ValueKey('delete_model_openai::gpt-5.4-mini')),
          findsNothing,
        );
        expect(
          controller.costRegistry
              .findProfile('openai', 'gpt-5.4-mini')
              ?.isCustom,
          isFalse,
        );

        // 2. Purely custom model -> Delete Custom Model? / Delete
        final deleteBtn = find.byKey(
          const ValueKey('delete_model_openai::my-custom-only'),
        );
        await tester.ensureVisible(deleteBtn);
        await tester.tap(deleteBtn);
        await tester.pumpAndSettle();

        expect(find.text('Delete Custom Model?'), findsOneWidget);
        expect(find.text('Reset Model Pricing?'), findsNothing);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('confirm_delete_model_confirm_btn')),
            matching: find.text('Delete'),
          ),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey('confirm_delete_model_confirm_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(
          controller.costRegistry.findProfile('openai', 'my-custom-only'),
          isNull,
        );
      },
    );

    testWidgets(
      'Auto-Bypass Threshold Preview indicates Triage is disabled when triageEnabled is false and preserves unknown pricing warning',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: false,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-5.4-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: _RecordingSecretStore(),
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        final previewFinder = find.byKey(
          const ValueKey('ai_routing_metrics_preview'),
        );
        final offKnownText = tester.widget<Text>(previewFinder).data!;
        expect(offKnownText, contains('Triage is disabled'));
        expect(offKnownText, isNot(contains('90%')));
        expect(offKnownText, isNot(contains('p_bypass')));

        // Unknown cloud parser model with Triage OFF preserves unknown pricing warning.
        await controller.updateSettings(
          controller.settings.copyWith(
            parserEndpoint: const LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'unlisted-cloud-model-x',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final offUnknownText = tester.widget<Text>(previewFinder).data!;
        expect(offUnknownText, contains('Triage is disabled'));
        expect(offUnknownText, contains('Pricing unknown'));
        expect(offUnknownText, isNot(contains('90%')));

        // Turning Triage ON displays plain-language Bypass threshold without p_bypass.
        await controller.updateSettings(
          controller.settings.copyWith(
            triageEnabled: true,
            parserEndpoint: const LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-5.4-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final onText = tester.widget<Text>(previewFinder).data!;
        expect(onText, contains('Bypass threshold'));
        expect(onText, isNot(contains('p_bypass')));
      },
    );

    testWidgets(
      'sanitizes Model Cost Registry errors, avoids SecretStore/0600 jargon, and sets TextInputType.url on Base URL inputs',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final registry = ModelCostRegistry(
          customProfiles: const <ModelCostProfile>[
            ModelCostProfile(
              providerId: 'openai',
              modelId: 'failing-delete-model',
              displayName: 'Failing Delete Model',
              inputUsdPer1m: 1.0,
              outputUsdPer1m: 2.0,
              isCustom: true,
            ),
          ],
        );
        final controller = _FailingRegistryController(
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
              provider: LlmProviderType.gemini,
              baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
              modelId: 'gemini-3.1-flash-lite',
              secretSlot: SecretStoreSlots.triageApiKey,
            ),
          ),
          secretStore: _RecordingSecretStore(),
          parserService: _FakeParserService(),
          costRegistry: registry,
        )..failUpsert = true;
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        // Plain-language API key placeholder (no 0600 / SecretStore jargon).
        expect(find.textContaining('0600'), findsNothing);
        expect(find.textContaining('SecretStore'), findsNothing);
        expect(
          find.textContaining('secure credential storage'),
          findsNWidgets(2),
        );

        // Base URL inputs use TextInputType.url.
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_parser_baseurl_input'))
              .keyboardType,
          TextInputType.url,
        );
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_triage_baseurl_input'))
              .keyboardType,
          TextInputType.url,
        );

        // Upsert failure shows sanitized message without raw exception detail.
        final addBtn = find
            .byKey(const ValueKey('ai_add_custom_model_btn'))
            .first;
        await tester.ensureVisible(addBtn);
        await tester.tap(addBtn);
        await tester.pumpAndSettle();

        await _enterTextInKey(tester, 'custom_model_id_input', 'new-test-id');
        await tester.tap(
          find.byKey(const ValueKey('custom_model_save_btn')).first,
        );
        await tester.pumpAndSettle();

        final saveErr = tester
            .widget<Text>(find.byKey(const ValueKey('ai_registry_error_text')))
            .data!;
        expect(saveErr, isNot(contains('INTERNAL_SECRET_STACK_DETAIL_XYZ')));
        expect(saveErr, isNot(contains('Bad state')));

        // Delete failure shows sanitized message without raw exception detail.
        controller.failDelete = true;
        final deleteBtn = find.byKey(
          const ValueKey('delete_model_openai::failing-delete-model'),
        );
        await tester.ensureVisible(deleteBtn);
        await tester.tap(deleteBtn);
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('confirm_delete_model_confirm_btn')).first,
        );
        await tester.pumpAndSettle();

        final deleteErr = tester
            .widget<Text>(find.byKey(const ValueKey('ai_registry_error_text')))
            .data!;
        expect(deleteErr, isNot(contains('INTERNAL_SECRET_STACK_DETAIL_XYZ')));
        expect(deleteErr, isNot(contains('Bad state')));
      },
    );

    testWidgets(
      'Gemini Model ID rejects bare models/ prefix inline, blocks persistence and Test Connection, and restores on blur',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final parserService = _FakeParserService();
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.gemini,
              baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
              modelId: 'gemini-3-flash',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
            triageEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.gemini,
              baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
              modelId: 'gemini-3.1-flash-lite',
              secretSlot: SecretStoreSlots.triageApiKey,
            ),
          ),
          secretStore: _RecordingSecretStore(<String, String>{
            SecretStoreSlots.parserApiKey: 'sk-gemini-parser',
            SecretStoreSlots.triageApiKey: 'sk-gemini-triage',
          }),
          parserService: parserService,
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        // Parser: bare 'models/' shows inline error, blocks persistence and Test Connection, restores on blur.
        await _enterTextInKey(tester, 'ai_parser_model_input', 'models/');
        await tester.pump();

        expect(
          find.byKey(const ValueKey('ai_parser_model_error_text')),
          findsOneWidget,
        );
        expect(controller.settings.parserEndpoint.modelId, 'gemini-3-flash');

        final parserTestBtn = find
            .byKey(const ValueKey('ai_parser_test_connection_btn'))
            .first;
        await tester.ensureVisible(parserTestBtn);
        await tester.tap(parserTestBtn, warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(parserService.testConnectionCalls, 0);

        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('ai_parser_model_error_text')),
          findsNothing,
        );
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_parser_model_input'))
              .controller
              .text,
          'gemini-3-flash',
        );

        // Triage: 'models/   ' shows inline error, blocks persistence and Test Connection, restores on blur.
        await _enterTextInKey(tester, 'ai_triage_model_input', 'models/   ');
        await tester.pump();

        expect(
          find.byKey(const ValueKey('ai_triage_model_error_text')),
          findsOneWidget,
        );
        expect(
          controller.settings.triageEndpoint.modelId,
          'gemini-3.1-flash-lite',
        );

        final triageTestBtn = find
            .byKey(const ValueKey('ai_triage_test_connection_btn'))
            .first;
        await tester.ensureVisible(triageTestBtn);
        await tester.tap(triageTestBtn, warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(parserService.testConnectionCalls, 0);

        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('ai_triage_model_error_text')),
          findsNothing,
        );
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_triage_model_input'))
              .controller
              .text,
          'gemini-3.1-flash-lite',
        );
      },
    );

    testWidgets(
      'renders cleanly in light theme and under 200% text scaling on narrow and wide viewports without overflow',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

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
              provider: LlmProviderType.ollama,
              baseUrl: 'http://127.0.0.1:11434/v1',
              modelId: 'qwen3.5:4b',
              secretSlot: SecretStoreSlots.triageApiKey,
            ),
          ),
          secretStore: _RecordingSecretStore(),
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        // Light theme on desktop viewport.
        tester.view.physicalSize = const Size(1280, 1600);
        await tester.pumpWidget(
          _wrapAiSection(controller, brightness: Brightness.light),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('AI Metadata Assistant'), findsOneWidget);
        expect(find.text('Model Cost Registry'), findsOneWidget);

        // 200% text scaling on wide viewport.
        tester.view.physicalSize = const Size(1280, 1600);
        await tester.pumpWidget(
          _wrapAiSection(
            controller,
            brightness: Brightness.dark,
            textScaler: const TextScaler.linear(2.0),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // 200% text scaling on narrow mobile viewport.
        tester.view.physicalSize = const Size(380, 1600);
        await tester.pumpWidget(
          _wrapAiSection(
            controller,
            brightness: Brightness.light,
            textScaler: const TextScaler.linear(2.0),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'SettingsView.didUpdateWidget swaps from owned controller with pending onLeaveFlush to external controller without premature disposal',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final prefs = InMemoryPreferencesService();
        final writeGate = Completer<void>();
        final ownedSecrets = _RecordingSecretStore()..writeDelay = writeGate;
        final ownedController = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-5.4-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: ownedSecrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(() {
          if (!ownedController.isDisposed) {
            ownedController.dispose();
          }
        });

        final externalController = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.gemini,
              baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
              modelId: 'gemini-3-flash',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: _RecordingSecretStore(),
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(externalController.dispose);

        await tester.pumpWidget(
          _wrapApp(
            SettingsView(
              preferencesService: prefs,
              aiSettingsControllerFactory: () => ownedController,
              initialSection: SettingsNavSection.aiAssistant,
              sectionRequestRevision: 1,
            ),
            prefs: prefs,
          ),
        );
        await tester.pumpAndSettle();

        // Enter API key on owned controller (pending debounced flush).
        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-pending-owned-flush',
        );
        await tester.pump();

        // Swap to external controller while pending flush is blocked by writeGate.
        await tester.pumpWidget(
          _wrapApp(
            SettingsView(
              preferencesService: prefs,
              aiSettingsController: externalController,
              initialSection: SettingsNavSection.aiAssistant,
              sectionRequestRevision: 1,
            ),
            prefs: prefs,
          ),
        );
        await tester.pump();
        await tester.pump();

        // Owned controller must NOT be disposed while its onLeaveFlush write is still in flight.
        expect(ownedController.isDisposed, isFalse);
        expect(externalController.isDisposed, isFalse);

        // Complete the pending write -> key is flushed and owned controller is disposed cleanly.
        writeGate.complete();
        ownedSecrets.writeDelay = null;
        await tester.pumpAndSettle();

        expect(
          ownedSecrets[SecretStoreSlots.parserApiKey],
          'sk-pending-owned-flush',
        );
        expect(ownedController.isDisposed, isTrue);
        expect(externalController.isDisposed, isFalse);
      },
    );

    testWidgets(
      'model cost editor and delete confirmation dialogs scale action buttons cleanly at 200%/250% text scale including compact mobile with keyboard',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final registry = ModelCostRegistry()
          ..upsertCustomProfile(
            const ModelCostProfile(
              providerId: 'openai',
              modelId: 'custom-scale-model',
              displayName: 'OpenAI — Scale Test',
              inputUsdPer1m: 1.25,
              outputUsdPer1m: 5.0,
              isLocal: false,
              isCustom: true,
            ),
          );
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: true,
          ),
          secretStore: _RecordingSecretStore(),
          parserService: _FakeParserService(),
          costRegistry: registry,
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        // 1. Compact mobile viewport (380x640) with soft keyboard (340px) at 250% text scale:
        // _ModelCostEditorDialog must NOT overflow vertically while keeping buttons unclipped.
        tester.view.physicalSize = const Size(380, 640);
        await tester.pumpWidget(
          _wrapAiSection(
            controller,
            brightness: Brightness.dark,
            textScaler: const TextScaler.linear(2.5),
            viewInsets: const EdgeInsets.only(bottom: 340),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final addBtnCompact = find
            .byKey(const ValueKey('ai_add_custom_model_btn'))
            .first;
        await tester.ensureVisible(addBtnCompact);
        await tester.pumpAndSettle();
        await tester.tap(addBtnCompact);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final compactCancel = find
            .byKey(const ValueKey('custom_model_cancel_btn'))
            .first;
        final compactSave = find
            .byKey(const ValueKey('custom_model_save_btn'))
            .first;
        final minUnclippedAt250 = 16.0 + 14.0 * 1.4 * 2.5;
        expect(
          tester.getSize(compactCancel).height,
          greaterThanOrEqualTo(minUnclippedAt250),
        );
        expect(
          tester.getSize(compactSave).height,
          greaterThanOrEqualTo(minUnclippedAt250),
        );
        await tester.tap(compactCancel);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // 2. Wide desktop (1280x800) at 200% and 250% text scale, plus tall narrow (380x1600) at 200%.
        const cases = <(Size, double)>[
          (Size(380, 1600), 2.0),
          (Size(1280, 800), 2.0),
          (Size(1280, 800), 2.5),
        ];
        for (final (viewportSize, scale) in cases) {
          tester.view.physicalSize = viewportSize;
          await tester.pumpWidget(
            _wrapAiSection(
              controller,
              brightness: Brightness.dark,
              textScaler: TextScaler.linear(scale),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final minUnclippedHeight = 16.0 + 14.0 * 1.4 * scale;

          // 2a. Open _ModelCostEditorDialog.
          final addBtn = find
              .byKey(const ValueKey('ai_add_custom_model_btn'))
              .first;
          await tester.ensureVisible(addBtn);
          await tester.pumpAndSettle();
          await tester.tap(addBtn);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final editorDialogRect = tester.getRect(find.byType(ShadDialog));
          final editorCancel = find
              .byKey(const ValueKey('custom_model_cancel_btn'))
              .first;
          final editorSave = find
              .byKey(const ValueKey('custom_model_save_btn'))
              .first;
          expect(editorCancel, findsOneWidget);
          expect(editorSave, findsOneWidget);
          expect(
            tester.getSize(editorCancel).height,
            greaterThanOrEqualTo(minUnclippedHeight),
          );
          expect(
            tester.getSize(editorSave).height,
            greaterThanOrEqualTo(minUnclippedHeight),
          );
          final editorCancelRect = tester.getRect(editorCancel);
          final editorSaveRect = tester.getRect(editorSave);
          expect(
            editorCancelRect.left,
            greaterThanOrEqualTo(editorDialogRect.left),
          );
          expect(
            editorCancelRect.right,
            lessThanOrEqualTo(editorDialogRect.right),
          );
          expect(
            editorSaveRect.left,
            greaterThanOrEqualTo(editorDialogRect.left),
          );
          expect(
            editorSaveRect.right,
            lessThanOrEqualTo(editorDialogRect.right),
          );

          final inputCost = find
              .byKey(const ValueKey('custom_model_input_cost'))
              .first;
          final outputCost = find
              .byKey(const ValueKey('custom_model_output_cost'))
              .first;
          expect(inputCost, findsOneWidget);
          expect(outputCost, findsOneWidget);
          // At 200%/250% text scale, dialog inner width (<= 412px) is below 360 * scale,
          // so Input USD / 1M and Output USD / 1M must stack vertically.
          expect(
            tester.getTopLeft(outputCost).dy,
            greaterThanOrEqualTo(tester.getBottomLeft(inputCost).dy),
          );

          await tester.tap(editorCancel);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          // 2b. Open _confirmDeleteCustomModel dialog.
          final deleteBtn = find
              .byKey(const ValueKey('delete_model_openai::custom-scale-model'))
              .first;
          await tester.ensureVisible(deleteBtn);
          await tester.pumpAndSettle();
          await tester.tap(deleteBtn);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final deleteDialogRect = tester.getRect(find.byType(ShadDialog));
          final deleteCancel = find
              .byKey(const ValueKey('confirm_delete_model_cancel_btn'))
              .first;
          final deleteConfirm = find
              .byKey(const ValueKey('confirm_delete_model_confirm_btn'))
              .first;
          expect(deleteCancel, findsOneWidget);
          expect(deleteConfirm, findsOneWidget);
          expect(
            tester.getSize(deleteCancel).height,
            greaterThanOrEqualTo(minUnclippedHeight),
          );
          expect(
            tester.getSize(deleteConfirm).height,
            greaterThanOrEqualTo(minUnclippedHeight),
          );
          final deleteCancelRect = tester.getRect(deleteCancel);
          final deleteConfirmRect = tester.getRect(deleteConfirm);
          expect(
            deleteCancelRect.left,
            greaterThanOrEqualTo(deleteDialogRect.left),
          );
          expect(
            deleteCancelRect.right,
            lessThanOrEqualTo(deleteDialogRect.right),
          );
          expect(
            deleteConfirmRect.left,
            greaterThanOrEqualTo(deleteDialogRect.left),
          );
          expect(
            deleteConfirmRect.right,
            lessThanOrEqualTo(deleteDialogRect.right),
          );

          await tester.tap(deleteCancel);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }

        // 3. At 100% text scale on wide desktop, Input/Output cost fields remain
        // side-by-side inside a Row with CrossAxisAlignment.start.
        tester.view.physicalSize = const Size(1280, 1600);
        await tester.pumpWidget(
          _wrapAiSection(
            controller,
            brightness: Brightness.dark,
            textScaler: TextScaler.noScaling,
          ),
        );
        await tester.pumpAndSettle();
        final addBtnWide = find
            .byKey(const ValueKey('ai_add_custom_model_btn'))
            .first;
        await tester.ensureVisible(addBtnWide);
        await tester.pumpAndSettle();
        await tester.tap(addBtnWide);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final wideInputCost = find
            .byKey(const ValueKey('custom_model_input_cost'))
            .first;
        final wideOutputCost = find
            .byKey(const ValueKey('custom_model_output_cost'))
            .first;
        expect(
          tester.getTopLeft(wideOutputCost).dx,
          greaterThan(tester.getTopRight(wideInputCost).dx),
        );
        expect(
          tester.getTopLeft(wideOutputCost).dy,
          closeTo(tester.getTopLeft(wideInputCost).dy, 2.0),
        );
        final costRowFinder = find.ancestor(
          of: wideInputCost,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Row &&
                widget.children.whereType<Expanded>().length == 2,
          ),
        );
        expect(costRowFinder, findsOneWidget);
        expect(
          tester.widget<Row>(costRowFinder).crossAxisAlignment,
          CrossAxisAlignment.start,
        );
      },
    );

    testWidgets(
      'Model Cost Registry card header stacks cleanly at 540px under 200% and 250% text scaling without overflow or title crushing',
      (tester) async {
        tester.view.physicalSize = const Size(540, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(enabled: true),
          secretStore: _RecordingSecretStore(),
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        for (final scale in const [2.0, 2.5]) {
          await tester.pumpWidget(
            _wrapAiSection(
              controller,
              brightness: Brightness.light,
              textScaler: TextScaler.linear(scale),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          final titleFinder = find.text('Model Cost Registry');
          final addBtnFinder = find
              .byKey(const ValueKey('ai_add_custom_model_btn'))
              .first;
          expect(titleFinder, findsOneWidget);
          expect(addBtnFinder, findsOneWidget);

          // At 540px with 200% and 250% scaling, header must stack vertically
          // so the title block is never crushed next to the Add Custom Model button.
          expect(
            tester.getTopLeft(addBtnFinder).dy,
            greaterThanOrEqualTo(tester.getBottomLeft(titleFinder).dy),
          );
          expect(tester.getSize(titleFinder).width, greaterThan(200.0));
        }
      },
    );

    testWidgets(
      'cancelling in-flight cloud-to-local provider switch preserves environment-key fallback indicator for both Parser and Triage',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets =
            _RecordingSecretStore(<String, String>{
                SecretStoreSlots.triageApiKey: 'sk-stored-triage',
              })
              ..envFallbacks[SecretStoreSlots.parserApiKey] = 'sk-env-parser'
              ..envFallbacks[SecretStoreSlots.triageApiKey] = 'sk-env-triage';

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
              modelId: 'gpt-5.4-mini',
              secretSlot: SecretStoreSlots.triageApiKey,
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        const expectedEnvPlaceholder =
            'Using $kLyraLlmApiKeyEnvVar from environment (not persisted)';

        // Parser starts without a stored key, so env fallback indicator is shown.
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('ai_parser_apikey_input')),
            matching: find.text(expectedEnvPlaceholder),
          ),
          findsOneWidget,
        );

        // --- Parser: Cloud -> Ollama (in-flight) -> cancel back to OpenAI-Compatible API ---
        final parserWriteGate = Completer<void>();
        secrets.writeDelay = parserWriteGate;

        final parserSelect = find.byKey(
          const ValueKey('ai_parser_provider_select'),
        );
        await tester.ensureVisible(parserSelect);
        await tester.pumpAndSettle();
        await tester.tap(parserSelect);
        await tester.pumpAndSettle();
        await tester.tap(
          find
              .descendant(
                of: parserSelect,
                matching: find.text(LlmProviderType.ollama.displayName),
              )
              .last,
        );
        await tester.pump();
        await tester.pump();

        // Cancel pending cloud->local switch by re-selecting OpenAI-Compatible API.
        await tester.tap(parserSelect);
        await tester.pumpAndSettle();
        await tester.tap(
          find
              .descendant(
                of: parserSelect,
                matching: find.text(
                  LlmProviderType.openAiCompatible.displayName,
                ),
              )
              .last,
        );
        await tester.pump();

        parserWriteGate.complete();
        secrets.writeDelay = null;
        await tester.pumpAndSettle();

        expect(
          controller.settings.parserEndpoint.provider,
          LlmProviderType.openAiCompatible,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('ai_parser_apikey_input')),
            matching: find.text(expectedEnvPlaceholder),
          ),
          findsOneWidget,
        );

        // --- Triage: Cloud (with stored key + env fallback) -> Ollama (in-flight) -> cancel back to OpenAI-Compatible API ---
        final triageWriteGate = Completer<void>();
        secrets.writeDelay = triageWriteGate;

        final triageSelect = find.byKey(
          const ValueKey('ai_triage_provider_select'),
        );
        await tester.ensureVisible(triageSelect);
        await tester.pumpAndSettle();
        await tester.tap(triageSelect);
        await tester.pumpAndSettle();
        await tester.tap(
          find
              .descendant(
                of: triageSelect,
                matching: find.text(LlmProviderType.ollama.displayName),
              )
              .last,
        );
        await tester.pump();
        await tester.pump();

        // Cancel pending cloud->local switch by re-selecting OpenAI-Compatible API.
        await tester.tap(triageSelect);
        await tester.pumpAndSettle();
        await tester.tap(
          find
              .descendant(
                of: triageSelect,
                matching: find.text(
                  LlmProviderType.openAiCompatible.displayName,
                ),
              )
              .last,
        );
        await tester.pump();

        triageWriteGate.complete();
        secrets.writeDelay = null;
        await tester.pumpAndSettle();

        expect(
          controller.settings.triageEndpoint.provider,
          LlmProviderType.openAiCompatible,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('ai_triage_apikey_input')),
            matching: find.text(expectedEnvPlaceholder),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'failed secret deletion preserves environment-key fallback indicator for both Parser and Triage',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final secrets = _RecordingSecretStore()
          ..envFallbacks[SecretStoreSlots.parserApiKey] = 'sk-env-parser'
          ..envFallbacks[SecretStoreSlots.triageApiKey] = 'sk-env-triage'
          ..failDeleteWrites = true;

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
              modelId: 'gpt-5.4-mini',
              secretSlot: SecretStoreSlots.triageApiKey,
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        const expectedEnvPlaceholder =
            'Using $kLyraLlmApiKeyEnvVar from environment (not persisted)';

        // Both Parser and Triage start on cloud endpoints using env fallback.
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('ai_parser_apikey_input')),
            matching: find.text(expectedEnvPlaceholder),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('ai_triage_apikey_input')),
            matching: find.text(expectedEnvPlaceholder),
          ),
          findsOneWidget,
        );

        // 1. Parser: provider switch fails secret deletion -> error banner shown
        // and env fallback placeholder remains intact.
        final parserSelect = find.byKey(
          const ValueKey('ai_parser_provider_select'),
        );
        await tester.ensureVisible(parserSelect);
        await tester.pumpAndSettle();
        await tester.tap(parserSelect);
        await tester.pumpAndSettle();
        await tester.tap(
          find
              .descendant(
                of: parserSelect,
                matching: find.text(LlmProviderType.ollama.displayName),
              )
              .last,
        );
        await tester.pumpAndSettle();

        expect(
          controller.settings.parserEndpoint.provider,
          LlmProviderType.openAiCompatible,
        );
        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('ai_parser_apikey_input')),
            matching: find.text(expectedEnvPlaceholder),
          ),
          findsOneWidget,
        );

        // 2. Triage: cloud Base URL origin change fails secret deletion ->
        // error banner shown and env fallback placeholder remains intact.
        await _enterTextInKey(
          tester,
          'ai_triage_baseurl_input',
          'https://api.deepseek.com/v1',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        expect(
          controller.settings.triageEndpoint.baseUrl,
          'https://api.openai.com/v1',
        );
        expect(
          find.byKey(const ValueKey('ai_triage_secret_error_text')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('ai_triage_apikey_input')),
            matching: find.text(expectedEnvPlaceholder),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'external persisted API key written during isolation clear does not falsely activate environment-key indicator',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        // Intentionally NO envFallbacks configured.
        final secrets = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-old-parser',
          SecretStoreSlots.triageApiKey: 'sk-old-triage',
        });

        late final _HookedUpdateController controller;
        controller = _HookedUpdateController(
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
              modelId: 'gpt-5.4-mini',
              secretSlot: SecretStoreSlots.triageApiKey,
            ),
          ),
          secretStore: secrets,
          parserService: _FakeParserService(),
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(_wrapAiSection(controller));
        await tester.pumpAndSettle();

        const envPlaceholder =
            'Using $kLyraLlmApiKeyEnvVar from environment (not persisted)';
        const storedPlaceholder = 'Stored locally in secure credential storage';

        // 1. Parser: switch OpenAI-Compatible -> Gemini while onCleared awaits
        // updateSettings, which externally persists a new API key.
        controller.onUpdateSettings = (next) async {
          if (next.parserEndpoint.provider == LlmProviderType.gemini) {
            await controller.writeApiKey(
              SecretStoreSlots.parserApiKey,
              'sk-ext-parser',
            );
          }
        };

        final parserSelect = find.byKey(
          const ValueKey('ai_parser_provider_select'),
        );
        await tester.ensureVisible(parserSelect);
        await tester.pumpAndSettle();
        await tester.tap(parserSelect);
        await tester.pumpAndSettle();
        await tester.tap(
          find
              .descendant(
                of: parserSelect,
                matching: find.text(LlmProviderType.gemini.displayName),
              )
              .last,
        );
        await tester.pumpAndSettle();

        expect(
          controller.settings.parserEndpoint.provider,
          LlmProviderType.gemini,
        );
        expect(secrets[SecretStoreSlots.parserApiKey], 'sk-ext-parser');
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('ai_parser_apikey_input')),
            matching: find.text(envPlaceholder),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('ai_parser_apikey_input')),
            matching: find.text(storedPlaceholder),
          ),
          findsOneWidget,
        );

        // 2. Triage: switch OpenAI-Compatible -> Gemini while onCleared awaits
        // updateSettings, which externally persists a new API key.
        controller.onUpdateSettings = (next) async {
          if (next.triageEndpoint.provider == LlmProviderType.gemini) {
            await controller.writeApiKey(
              SecretStoreSlots.triageApiKey,
              'sk-ext-triage',
            );
          }
        };

        final triageSelect = find.byKey(
          const ValueKey('ai_triage_provider_select'),
        );
        await tester.ensureVisible(triageSelect);
        await tester.pumpAndSettle();
        await tester.tap(triageSelect);
        await tester.pumpAndSettle();
        await tester.tap(
          find
              .descendant(
                of: triageSelect,
                matching: find.text(LlmProviderType.gemini.displayName),
              )
              .last,
        );
        await tester.pumpAndSettle();

        expect(
          controller.settings.triageEndpoint.provider,
          LlmProviderType.gemini,
        );
        expect(secrets[SecretStoreSlots.triageApiKey], 'sk-ext-triage');
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('ai_triage_apikey_input')),
            matching: find.text(envPlaceholder),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('ai_triage_apikey_input')),
            matching: find.text(storedPlaceholder),
          ),
          findsOneWidget,
        );
      },
    );
  });

  group('SettingsAiSection extended lifecycle, validation, and security coverage', () {
    final parsersToDispose = <_FakeParserService>[];

    _FakeParserService createFakeParser() {
      final parser = _FakeParserService();
      parsersToDispose.add(parser);
      return parser;
    }

    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    tearDown(() {
      for (final parser in parsersToDispose) {
        parser.dispose();
      }
      parsersToDispose.clear();
    });

    testWidgets(
      'quiet default starts disabled with privacy notice, toggling on reveals configuration, and connection test uses success token and clears on external update',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final prefs = InMemoryPreferencesService();
        final parser = createFakeParser()
          ..nextResult = const ConnectionTestResult(
            ok: true,
            message: 'Connected to Ollama (qwen2.5:7b-instruct).',
          );
        final controller = AiAssistantSettingsController(
          secretStore: _RecordingSecretStore(),
          parserService: parser,
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _wrapApp(
            SettingsView(
              preferencesService: prefs,
              aiSettingsController: controller,
              initialSection: SettingsNavSection.aiAssistant,
            ),
            prefs: prefs,
          ),
        );
        await tester.pumpAndSettle();

        expect(controller.settings.enabled, isFalse);
        expect(
          find.byKey(const ValueKey('ai_privacy_notice_text')),
          findsOneWidget,
        );
        expect(find.text('Parser Model'), findsNothing);
        expect(find.text('Model Cost Registry'), findsNothing);

        await tester.tap(
          find.byKey(const ValueKey('ai_assistant_enable_switch')).first,
        );
        await tester.pumpAndSettle();

        expect(controller.settings.enabled, isTrue);
        expect(find.text('Parser Model'), findsOneWidget);
        expect(find.text('Triage / Decision Model (Optional)'), findsOneWidget);
        expect(find.text('Adaptive Routing & Context'), findsOneWidget);
        expect(find.text('Model Cost Registry'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('ai_routing_metrics_preview')),
          findsOneWidget,
        );

        final testBtn = find
            .byKey(const ValueKey('ai_parser_test_connection_btn'))
            .first;
        await tester.ensureVisible(testBtn);
        await tester.tap(testBtn);
        await tester.pumpAndSettle();

        expect(find.textContaining('Connected to Ollama'), findsOneWidget);
        final tokens = deriveLyraThemeTokens(prefs.accentColor, true);
        final checkIcon = tester.widget<Icon>(
          find.byIcon(LucideIcons.circleCheck).first,
        );
        expect(checkIcon.color, equals(tokens.success));

        // External settings update clears stale connection test result.
        await controller.updateSettings(
          controller.settings.copyWith(
            parserEndpoint: controller.settings.parserEndpoint.copyWith(
              modelId: 'llama3.2:3b',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Connected to Ollama'), findsNothing);
      },
    );

    testWidgets(
      'add custom model dialog rejects non-numeric and negative costs, renames model removing old key, and deletes after confirmation',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1100);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final prefs = InMemoryPreferencesService();
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(enabled: true),
          secretStore: _RecordingSecretStore(),
          parserService: createFakeParser(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _wrapApp(
            SettingsView(
              preferencesService: prefs,
              aiSettingsController: controller,
              initialSection: SettingsNavSection.aiAssistant,
            ),
            prefs: prefs,
          ),
        );
        await tester.pumpAndSettle();

        final addBtn = find
            .byKey(const ValueKey('ai_add_custom_model_btn'))
            .first;
        await tester.ensureVisible(addBtn);
        await tester.tap(addBtn);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('custom_model_provider_input')).first,
          'groq',
        );
        await tester.enterText(
          find.byKey(const ValueKey('custom_model_id_input')).first,
          'llama-3.3-70b',
        );
        await tester.enterText(
          find.byKey(const ValueKey('custom_model_name_input')).first,
          'Groq Llama 3.3',
        );

        // Non-negative decimal formatter rejects letters and minus signs.
        await tester.enterText(
          find.byKey(const ValueKey('custom_model_input_cost')).first,
          'abc',
        );
        await tester.enterText(
          find.byKey(const ValueKey('custom_model_output_cost')).first,
          '-1.5',
        );
        await tester.pump();
        expect(
          tester
              .widget<EditableText>(_editableForKey('custom_model_input_cost'))
              .controller
              .text,
          '0.00',
        );
        expect(
          tester
              .widget<EditableText>(_editableForKey('custom_model_output_cost'))
              .controller
              .text,
          '0.00',
        );

        // Unparseable decimal input shows inline error and blocks saving.
        await tester.enterText(
          find.byKey(const ValueKey('custom_model_input_cost')).first,
          '.',
        );
        await tester.tap(
          find.byKey(const ValueKey('custom_model_save_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('custom_model_error_text')),
          findsOneWidget,
        );
        expect(
          controller.costRegistry.findProfile('groq', 'llama-3.3-70b'),
          isNull,
        );

        // Enter valid costs and save.
        await tester.enterText(
          find.byKey(const ValueKey('custom_model_input_cost')).first,
          '0.59',
        );
        await tester.enterText(
          find.byKey(const ValueKey('custom_model_output_cost')).first,
          '0.79',
        );
        await tester.tap(
          find.byKey(const ValueKey('custom_model_save_btn')).first,
        );
        await tester.pumpAndSettle();

        final savedProfile = controller.costRegistry.findProfile(
          'groq',
          'llama-3.3-70b',
        );
        expect(savedProfile, isNotNull);
        expect(savedProfile!.inputUsdPer1m, closeTo(0.59, 1e-9));
        expect(savedProfile.outputUsdPer1m, closeTo(0.79, 1e-9));
        expect(find.text('Groq Llama 3.3'), findsOneWidget);

        // Renaming an existing custom model removes the old registry key.
        final editBtn = find.byKey(
          const ValueKey('edit_model_groq::llama-3.3-70b'),
        );
        await tester.ensureVisible(editBtn);
        await tester.tap(editBtn);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('custom_model_id_input')).first,
          'llama-3.3-70b-versatile',
        );
        await tester.tap(
          find.byKey(const ValueKey('custom_model_save_btn')).first,
        );
        await tester.pumpAndSettle();

        expect(
          controller.costRegistry.findProfile('groq', 'llama-3.3-70b'),
          isNull,
        );
        final renamedProfile = controller.costRegistry.findProfile(
          'groq',
          'llama-3.3-70b-versatile',
        );
        expect(renamedProfile, isNotNull);
        expect(renamedProfile!.inputUsdPer1m, closeTo(0.59, 1e-9));
        expect(renamedProfile.outputUsdPer1m, closeTo(0.79, 1e-9));

        // Delete renamed custom model through confirmation dialog.
        final deleteBtn = find.byKey(
          const ValueKey('delete_model_groq::llama-3.3-70b-versatile'),
        );
        await tester.ensureVisible(deleteBtn);
        await tester.tap(deleteBtn);
        await tester.pumpAndSettle();

        final confirmBtn = find
            .byKey(const ValueKey('confirm_delete_model_confirm_btn'))
            .first;
        expect(confirmBtn, findsOneWidget);
        await tester.tap(confirmBtn);
        await tester.pumpAndSettle();

        expect(
          controller.costRegistry.findProfile(
            'groq',
            'llama-3.3-70b-versatile',
          ),
          isNull,
        );
      },
    );

    testWidgets(
      'environment API key is never persisted to SecretStore and entered API keys never leak into SharedPreferences',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1100);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final secretStore = InMemorySecretStore(
          environment: const <String, String>{
            kLyraLlmApiKeyEnvVar: 'sk-env-only-secret',
          },
        );
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4o-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: secretStore,
          parserService: createFakeParser(),
          persistToSharedPreferences: true,
        );
        addTearDown(controller.dispose);

        final prefs = InMemoryPreferencesService();
        await tester.pumpWidget(
          _wrapApp(
            SettingsView(
              preferencesService: prefs,
              aiSettingsController: controller,
              initialSection: SettingsNavSection.aiAssistant,
            ),
            prefs: prefs,
          ),
        );
        await tester.pumpAndSettle();

        // Environment fallback is active for runtime reads, never hydrated into
        // the input field text, and never persisted into SecretStore slots.
        expect(
          await secretStore.readApiKey(
            SecretStoreSlots.parserApiKey,
            includeEnvFallback: true,
          ),
          equals('sk-env-only-secret'),
        );
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_parser_apikey_input'))
              .controller
              .text,
          isEmpty,
        );
        expect(
          find.textContaining('Using $kLyraLlmApiKeyEnvVar from environment'),
          findsOneWidget,
        );
        expect(
          await secretStore.readApiKey(
            SecretStoreSlots.parserApiKey,
            includeEnvFallback: false,
          ),
          isNull,
        );

        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-user-entered-secret',
        );
        await tester.pump(const Duration(milliseconds: 550));
        await tester.pumpAndSettle();

        expect(
          await secretStore.readApiKey(
            SecretStoreSlots.parserApiKey,
            includeEnvFallback: false,
          ),
          equals('sk-user-entered-secret'),
        );

        // Trigger a real SharedPreferences persistence write and assert that
        // the serialized settings payload never contains any API key value.
        await controller.updateSettings(
          controller.settings.copyWith(maxTotalCalls: 42),
        );
        final sp = await SharedPreferences.getInstance();
        expect(sp.getKeys(), isNotEmpty);
        expect(
          sp.getString(AiAssistantSettingsController.storageKey),
          isNotNull,
        );
        for (final key in sp.getKeys()) {
          final val = sp.get(key)?.toString() ?? '';
          expect(val.contains('sk-user-entered-secret'), isFalse);
          expect(val.contains('sk-env-only-secret'), isFalse);
        }
      },
    );

    testWidgets(
      'disposing controller during in-flight load is safe and load reconciles manual cost ratio into cost registry',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1100);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        SharedPreferences.setMockInitialValues(<String, Object>{
          AiAssistantSettingsController.storageKey:
              '{"enabled":true,"manualCostRatioOverride":0.33,"manualBypassThresholdOverride":0.71}',
        });

        // Disposing while load() is in flight must not throw.
        final disposedController = AiAssistantSettingsController(
          secretStore: _RecordingSecretStore(),
          parserService: createFakeParser(),
          persistToSharedPreferences: true,
        );
        final loadFuture = disposedController.load();
        disposedController.dispose();
        await loadFuture;
        expect(disposedController.isDisposed, isTrue);
        expect(disposedController.settings.enabled, isFalse);

        // Fresh load() reconciles manualCostRatioOverride into costRegistry.
        final controller = AiAssistantSettingsController(
          secretStore: _RecordingSecretStore(),
          parserService: createFakeParser(),
          persistToSharedPreferences: true,
        );
        addTearDown(controller.dispose);
        await controller.load();

        expect(
          controller.costRegistry.manualCostRatioOverride,
          closeTo(0.33, 1e-9),
        );

        final prefs = InMemoryPreferencesService();
        await tester.pumpWidget(
          _wrapApp(
            SettingsView(
              preferencesService: prefs,
              aiSettingsController: controller,
              initialSection: SettingsNavSection.aiAssistant,
            ),
            prefs: prefs,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('0.33'), findsOneWidget);
        expect(find.text('0.71'), findsOneWidget);
      },
    );

    testWidgets(
      'throwing SecretStore surfaces inline hydration errors, keeps Test Connection unwedged, aborts dirty-key tests with zero calls, and disposes cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final parser = createFakeParser();
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4o-mini',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
            triageEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4o-mini',
              secretSlot: SecretStoreSlots.triageApiKey,
            ),
          ),
          secretStore: _ThrowingSecretStore(),
          parserService: parser,
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        final prefs = InMemoryPreferencesService();
        await tester.pumpWidget(
          _wrapApp(
            SettingsView(
              preferencesService: prefs,
              aiSettingsController: controller,
              initialSection: SettingsNavSection.aiAssistant,
            ),
            prefs: prefs,
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey('ai_parser_secret_error_text')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('ai_triage_secret_error_text')),
          findsOneWidget,
        );
        expect(find.textContaining('/secret/ai_secrets.json'), findsNothing);
        expect(find.textContaining('Permission denied'), findsNothing);
        expect(find.textContaining('Read-only file system'), findsNothing);

        // Parser Test Connection must reset out of 'Testing…' and report read error.
        final parserTestBtn = find
            .byKey(const ValueKey('ai_parser_test_connection_btn'))
            .first;
        await tester.ensureVisible(parserTestBtn);
        await tester.tap(parserTestBtn);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Testing…'), findsNothing);
        expect(
          find.textContaining(
            'Unable to read Parser API key from local secret storage',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('/secret/ai_secrets.json'), findsNothing);
        expect(find.textContaining('Permission denied'), findsNothing);
        expect(parser.testConnectionCalls, 0);

        // Triage Test Connection must also reset cleanly and report read error.
        final triageTestBtn = find
            .byKey(const ValueKey('ai_triage_test_connection_btn'))
            .first;
        await tester.ensureVisible(triageTestBtn);
        await tester.tap(triageTestBtn);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Testing…'), findsNothing);
        expect(
          find.textContaining(
            'Unable to read Triage API key from local secret storage',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('/secret/ai_secrets.json'), findsNothing);
        expect(find.textContaining('Permission denied'), findsNothing);
        expect(parser.testConnectionCalls, 0);

        // Entering a dirty key and tapping Test Connection aborts before HTTP call.
        await _enterTextInKey(tester, 'ai_parser_apikey_input', 'sk-fail-save');
        await tester.ensureVisible(parserTestBtn);
        await tester.tap(parserTestBtn);
        await tester.pumpAndSettle();

        expect(parser.testConnectionCalls, 0);
        expect(find.textContaining('Connection test aborted'), findsOneWidget);
        expect(find.textContaining('/secret/ai_secrets.json'), findsNothing);
        expect(find.textContaining('Read-only file system'), findsNothing);

        // Disposing with a pending dirty write must not throw.
        await _enterTextInKey(
          tester,
          'ai_parser_apikey_input',
          'sk-will-fail-to-write',
        );
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'swapping controller while Parser API key is focused and revealed avoids build-phase FlutterError, clears, unfocuses, re-obscures, and never leaks key',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1100);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final secretStoreA = _RecordingSecretStore(<String, String>{
          SecretStoreSlots.parserApiKey: 'sk-controller-a-secret',
        });
        final secretStoreB = _RecordingSecretStore();

        final controllerA = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.openai.com/v1',
              modelId: 'gpt-4o',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: secretStoreA,
          parserService: createFakeParser(),
          persistToSharedPreferences: false,
        );
        final controllerB = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            parserEndpoint: LlmEndpointConfig(
              provider: LlmProviderType.openAiCompatible,
              baseUrl: 'https://api.deepseek.com/v1',
              modelId: 'deepseek-chat',
              secretSlot: SecretStoreSlots.parserApiKey,
            ),
          ),
          secretStore: secretStoreB,
          parserService: createFakeParser(),
          persistToSharedPreferences: false,
        );
        addTearDown(() {
          controllerA.dispose();
          controllerB.dispose();
        });

        final controllerNotifier = ValueNotifier<AiAssistantSettingsController>(
          controllerA,
        );
        addTearDown(controllerNotifier.dispose);

        final prefs = InMemoryPreferencesService();
        final tokens = deriveLyraThemeTokens(prefs.accentColor, true);

        await tester.pumpWidget(
          _wrapApp(
            ValueListenableBuilder<AiAssistantSettingsController>(
              valueListenable: controllerNotifier,
              builder: (context, ctrl, _) => SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: SettingsAiSection(tokens: tokens, controller: ctrl),
              ),
            ),
            prefs: prefs,
          ),
        );
        await tester.pumpAndSettle();

        final parserKeyInput = find
            .byKey(const ValueKey('ai_parser_apikey_input'))
            .first;
        await tester.ensureVisible(parserKeyInput);

        EditableText parserEditable() => tester.widget<EditableText>(
          _editableForKey('ai_parser_apikey_input'),
        );

        expect(parserEditable().controller.text, 'sk-controller-a-secret');
        expect(parserEditable().obscureText, isTrue);

        // Focus the API key field and reveal it.
        await tester.tap(parserKeyInput);
        await tester.pumpAndSettle();
        final revealBtn = find.descendant(
          of: parserKeyInput,
          matching: find.byType(Icon),
        );
        await tester.tap(revealBtn.first);
        await tester.pumpAndSettle();

        expect(parserEditable().focusNode.hasFocus, isTrue);
        expect(parserEditable().obscureText, isFalse);

        // Swap to controllerB while focused and revealed; immediate frame must not throw build-phase FlutterError.
        controllerNotifier.value = controllerB;
        await tester.pump();
        expect(tester.takeException(), isNull);

        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        expect(parserEditable().controller.text, isEmpty);
        expect(parserEditable().obscureText, isTrue);
        expect(parserEditable().focusNode.hasFocus, isFalse);
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_parser_baseurl_input'))
              .controller
              .text,
          'https://api.deepseek.com/v1',
        );
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_parser_model_input'))
              .controller
              .text,
          'deepseek-chat',
        );
        expect(secretStoreB[SecretStoreSlots.parserApiKey], isNull);
        expect(
          secretStoreA[SecretStoreSlots.parserApiKey],
          'sk-controller-a-secret',
        );
      },
    );

    testWidgets(
      'swapping controller while Add Custom Model dialog is open ignores stale dialog result',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1100);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final controllerA = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(enabled: true),
          secretStore: _RecordingSecretStore(),
          parserService: createFakeParser(),
          persistToSharedPreferences: false,
        );
        final controllerB = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(enabled: true),
          secretStore: _RecordingSecretStore(),
          parserService: createFakeParser(),
          persistToSharedPreferences: false,
        );
        addTearDown(() {
          controllerA.dispose();
          controllerB.dispose();
        });

        final controllerNotifier = ValueNotifier<AiAssistantSettingsController>(
          controllerA,
        );
        addTearDown(controllerNotifier.dispose);

        final prefs = InMemoryPreferencesService();
        final tokens = deriveLyraThemeTokens(prefs.accentColor, true);

        await tester.pumpWidget(
          _wrapApp(
            ValueListenableBuilder<AiAssistantSettingsController>(
              valueListenable: controllerNotifier,
              builder: (context, ctrl, _) => SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: SettingsAiSection(controller: ctrl, tokens: tokens),
              ),
            ),
            prefs: prefs,
          ),
        );
        await tester.pumpAndSettle();

        final addBtn = find
            .byKey(const ValueKey('ai_add_custom_model_btn'))
            .first;
        await tester.ensureVisible(addBtn);
        await tester.tap(addBtn);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('custom_model_provider_input')).first,
          'groq',
        );
        await tester.enterText(
          find.byKey(const ValueKey('custom_model_id_input')).first,
          'stale-model-1',
        );
        await tester.enterText(
          find.byKey(const ValueKey('custom_model_name_input')).first,
          'Stale Model',
        );
        await tester.enterText(
          find.byKey(const ValueKey('custom_model_input_cost')).first,
          '0.5',
        );
        await tester.enterText(
          find.byKey(const ValueKey('custom_model_output_cost')).first,
          '1.0',
        );
        await tester.pump();

        // Swap controller while the dialog is still open.
        controllerNotifier.value = controllerB;
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('custom_model_save_btn')).first,
        );
        await tester.pumpAndSettle();

        // Confirm the dialog actually submitted and closed (not blocked by validation).
        expect(
          find.byKey(const ValueKey('custom_model_error_text')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('custom_model_save_btn')),
          findsNothing,
        );

        expect(
          controllerA.costRegistry.allProfiles.where(
            (m) => m.modelId == 'stale-model-1',
          ),
          isEmpty,
        );
        expect(
          controllerB.costRegistry.allProfiles.where(
            (m) => m.modelId == 'stale-model-1',
          ),
          isEmpty,
        );
      },
    );

    testWidgets(
      'SettingsView.didUpdateWidget swaps cleanly across owned and external controllers without disposing external instances',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final prefs = InMemoryPreferencesService();
        final ownedControllers = <AiAssistantSettingsController>[];
        final controllerA = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(enabled: true),
          secretStore: _RecordingSecretStore(),
          parserService: createFakeParser(),
          persistToSharedPreferences: false,
        );
        final controllerB = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(enabled: false),
          secretStore: _RecordingSecretStore(),
          parserService: createFakeParser(),
          persistToSharedPreferences: false,
        );
        addTearDown(() {
          controllerA.dispose();
          controllerB.dispose();
        });

        final controllerNotifier =
            ValueNotifier<AiAssistantSettingsController?>(null);
        addTearDown(controllerNotifier.dispose);

        await tester.pumpWidget(
          _wrapApp(
            ValueListenableBuilder<AiAssistantSettingsController?>(
              valueListenable: controllerNotifier,
              builder: (context, ctrl, _) => SettingsView(
                preferencesService: prefs,
                aiSettingsController: ctrl,
                aiSettingsControllerFactory: () {
                  final created = AiAssistantSettingsController(
                    secretStore: _RecordingSecretStore(),
                    parserService: createFakeParser(),
                    persistToSharedPreferences: false,
                  );
                  ownedControllers.add(created);
                  return created;
                },
                initialSection: SettingsNavSection.aiAssistant,
              ),
            ),
            prefs: prefs,
          ),
        );
        await tester.pumpAndSettle();
        expect(ownedControllers, hasLength(1));
        expect(find.text('Parser Model'), findsNothing);

        // 1. Owned (null) -> external controllerA (enabled: true)
        controllerNotifier.value = controllerA;
        await tester.pumpAndSettle();
        expect(ownedControllers.first.isDisposed, isTrue);
        expect(find.text('Parser Model'), findsOneWidget);

        // 2. External controllerA -> external controllerB (enabled: false)
        controllerNotifier.value = controllerB;
        await tester.pumpAndSettle();
        expect(find.text('Parser Model'), findsNothing);
        expect(controllerA.isDisposed, isFalse);
        await controllerA.updateSettings(
          controllerA.settings.copyWith(enabled: false),
        );
        expect(controllerA.settings.enabled, isFalse);

        // 3. External controllerB -> new owned controller (null)
        controllerNotifier.value = null;
        await tester.pumpAndSettle();
        expect(ownedControllers, hasLength(2));
        expect(controllerB.isDisposed, isFalse);
        await controllerB.updateSettings(
          controllerB.settings.copyWith(enabled: true),
        );
        expect(controllerB.settings.enabled, isTrue);

        // 4. Unmount disposes second owned controller cleanly.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(ownedControllers.last.isDisposed, isTrue);
      },
    );

    testWidgets(
      'renders full SettingsView on 760px tablet viewport without overflow and keeps invalid manual override draft on focus gain until blur',
      (tester) async {
        tester.view.physicalSize = const Size(760, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final prefs = InMemoryPreferencesService();
        final controller = AiAssistantSettingsController(
          initialSettings: const AiAssistantSettings(
            enabled: true,
            triageEnabled: true,
            manualCostRatioOverride: 0.50,
            manualBypassThresholdOverride: 0.80,
          ),
          secretStore: _RecordingSecretStore(),
          parserService: createFakeParser(),
          persistToSharedPreferences: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _wrapApp(
            SettingsView(
              preferencesService: prefs,
              aiSettingsController: controller,
              initialSection: SettingsNavSection.aiAssistant,
            ),
            prefs: prefs,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final ratioFinder = find
            .byKey(const ValueKey('ai_manual_ratio_input'))
            .first;
        final thresholdFinder = find
            .byKey(const ValueKey('ai_manual_threshold_input'))
            .first;
        await tester.ensureVisible(ratioFinder);
        await tester.pumpAndSettle();

        // Focus ratio input and type an invalid value; it must remain visible while focused.
        await tester.tap(ratioFinder);
        await tester.pump();
        await tester.enterText(
          _editableForKey('ai_manual_ratio_input'),
          '999999',
        );
        await tester.pump();
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_manual_ratio_input'))
              .controller
              .text,
          '999999',
        );
        expect(
          controller.settings.manualCostRatioOverride,
          closeTo(0.50, 1e-9),
        );
        expect(
          find.byKey(const ValueKey('ai_manual_ratio_error_text')),
          findsOneWidget,
        );

        // Moving focus to threshold field blurs ratio input and reverts it to the persisted value.
        await tester.ensureVisible(thresholdFinder);
        await tester.tap(thresholdFinder);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('ai_manual_ratio_error_text')),
          findsNothing,
        );
        expect(
          tester
              .widget<EditableText>(_editableForKey('ai_manual_ratio_input'))
              .controller
              .text,
          '0.50',
        );
        expect(
          tester
              .widget<EditableText>(
                _editableForKey('ai_manual_threshold_input'),
              )
              .focusNode
              .hasFocus,
          isTrue,
        );
      },
    );
  });
}
