// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../design_system/contracts/lyra_contracts.dart';
import '../../../design_system/factory/lyra_design_system_scope.dart';
import '../../../design_system/tokens/lyra_tokens.dart';
import '../../../design_system/widgets/lyra_button.dart';
import '../../../design_system/widgets/lyra_card.dart';
import '../../../design_system/widgets/lyra_dialog.dart';
import '../../../design_system/widgets/lyra_input.dart';
import '../../../design_system/widgets/lyra_switch.dart';
import '../../../design_system/widgets/lyra_tooltip.dart';
import '../../metadata_engine/ai_assistant_settings.dart';
import '../../metadata_engine/llm_metadata_parser_service.dart';
import '../../metadata_engine/model_cost_registry.dart';
import '../../metadata_engine/secret_store.dart';
import 'settings_common_widgets.dart';

/// Settings panel for configuring Lyra's Adaptive Hybrid Metadata Recognition
/// Engine (Parser & Triage endpoints, Model Cost Registry, Routing, and API
/// keys via [SecretStore]).
class SettingsAiSection extends StatefulWidget {
  final LyraThemeTokens tokens;
  final AiAssistantSettingsController controller;
  final void Function(
    AiAssistantSettingsController controller,
    Future<void> pendingWork,
  )?
  onLeaveFlush;

  const SettingsAiSection({
    super.key,
    required this.tokens,
    required this.controller,
    this.onLeaveFlush,
  });

  @override
  State<SettingsAiSection> createState() => _SettingsAiSectionState();
}

class _SettingsAiSectionState extends State<SettingsAiSection> {
  static const Duration _apiKeySaveDebounce = Duration(milliseconds: 450);

  late final TextEditingController _parserBaseUrlController;
  late final TextEditingController _parserModelIdController;
  late final TextEditingController _parserApiKeyController;
  late final TextEditingController _triageBaseUrlController;
  late final TextEditingController _triageModelIdController;
  late final TextEditingController _triageApiKeyController;
  late final TextEditingController _manualRatioController;
  late final TextEditingController _manualThresholdController;
  late final TextEditingController _maxTotalCallsController;
  late final TextEditingController _maxEstimatedUsdController;

  late final FocusNode _parserBaseUrlFocus;
  late final FocusNode _parserModelIdFocus;
  late final FocusNode _parserApiKeyFocus;
  late final FocusNode _triageBaseUrlFocus;
  late final FocusNode _triageModelIdFocus;
  late final FocusNode _triageApiKeyFocus;
  late final FocusNode _manualRatioFocus;
  late final FocusNode _manualThresholdFocus;
  late final FocusNode _maxTotalCallsFocus;
  late final FocusNode _maxEstimatedUsdFocus;

  Timer? _parserKeyDebounce;
  Timer? _triageKeyDebounce;
  bool _parserApiKeyDirty = false;
  bool _triageApiKeyDirty = false;
  bool _parserUsingEnvKey = false;
  bool _triageUsingEnvKey = false;
  bool _parserNeedsHydrationOnBlur = false;
  bool _triageNeedsHydrationOnBlur = false;
  bool _parserSecretClearFailed = false;
  bool _triageSecretClearFailed = false;

  bool _obscureParserKey = true;
  bool _obscureTriageKey = true;
  bool _testingParser = false;
  bool _testingTriage = false;
  ConnectionTestResult? _parserTestResult;
  ConnectionTestResult? _triageTestResult;
  String? _parserSecretError;
  String? _triageSecretError;
  String? _registryError;
  int _hydrateApiKeysSeq = 0;
  int _controllerSwapSeq = 0;
  int _parserTestSeq = 0;
  int _triageTestSeq = 0;
  int _parserApiKeyWriteSeq = 0;
  int _triageApiKeyWriteSeq = 0;
  int _parserBaseUrlCommitSeq = 0;
  int _triageBaseUrlCommitSeq = 0;
  int _parserApiKeyInputEpoch = 0;
  int _triageApiKeyInputEpoch = 0;
  Future<bool>? _parserApiKeyWriteInFlight;
  Future<bool>? _triageApiKeyWriteInFlight;
  String? _awaitingParserOriginCommitUrl;
  String? _awaitingTriageOriginCommitUrl;
  bool _parserOriginClearInFlight = false;
  bool _triageOriginClearInFlight = false;
  String? _parserKeyWriteTargetOriginUrl;
  String? _triageKeyWriteTargetOriginUrl;
  String? _inFlightParserKeyWriteTargetUrl;
  String? _inFlightTriageKeyWriteTargetUrl;
  LlmProviderType? _inFlightParserKeyWriteProvider;
  String? _inFlightParserKeyWriteOrigin;
  LlmProviderType? _inFlightTriageKeyWriteProvider;
  String? _inFlightTriageKeyWriteOrigin;
  bool _hasPreLoadParserKeyWrite = false;
  LlmProviderType? _preLoadParserKeyWriteProvider;
  String? _preLoadParserKeyWriteOrigin;
  bool _hasPreLoadTriageKeyWrite = false;
  LlmProviderType? _preLoadTriageKeyWriteProvider;
  String? _preLoadTriageKeyWriteOrigin;
  VoidCallback? _cancelPendingParserEndpointSwitch;
  VoidCallback? _cancelPendingTriageEndpointSwitch;
  late LlmProviderType _lastIsolatedParserProvider;
  late LlmProviderType _lastIsolatedTriageProvider;
  String? _lastIsolatedParserCloudOrigin;
  String? _lastIsolatedTriageCloudOrigin;
  late AiAssistantSettings _lastSyncedSettings;
  late bool _wasControllerLoaded;

  static String _parserSecretSlot(AiAssistantSettingsController c) =>
      c.settings.parserEndpoint.secretSlot;
  static String _triageSecretSlot(AiAssistantSettingsController c) =>
      c.settings.triageEndpoint.secretSlot;

  @override
  void initState() {
    super.initState();
    final s = widget.controller.settings;
    _parserBaseUrlController = TextEditingController(
      text: s.parserEndpoint.baseUrl,
    );
    _parserModelIdController = TextEditingController(
      text: s.parserEndpoint.modelId,
    );
    _parserApiKeyController = TextEditingController();
    _triageBaseUrlController = TextEditingController(
      text: s.triageEndpoint.baseUrl,
    );
    _triageModelIdController = TextEditingController(
      text: s.triageEndpoint.modelId,
    );
    _triageApiKeyController = TextEditingController();
    _manualRatioController = TextEditingController(
      text: s.manualCostRatioOverride != null
          ? _formatEditableDecimal(s.manualCostRatioOverride!)
          : '',
    );
    _manualThresholdController = TextEditingController(
      text: s.manualBypassThresholdOverride != null
          ? _formatEditableDecimal(s.manualBypassThresholdOverride!)
          : '',
    );
    _maxTotalCallsController = TextEditingController(
      text: '${s.maxTotalCalls}',
    );
    _maxEstimatedUsdController = TextEditingController(
      text: _formatEditableDecimal(s.maxEstimatedUsd),
    );

    _parserBaseUrlFocus = FocusNode()..addListener(_onParserBaseUrlFocusChange);
    _parserModelIdFocus = FocusNode()..addListener(_onParserModelIdFocusChange);
    _parserApiKeyFocus = FocusNode()..addListener(_onParserApiKeyFocusChange);
    _triageBaseUrlFocus = FocusNode()..addListener(_onTriageBaseUrlFocusChange);
    _triageModelIdFocus = FocusNode()..addListener(_onTriageModelIdFocusChange);
    _triageApiKeyFocus = FocusNode()..addListener(_onTriageApiKeyFocusChange);
    _manualRatioFocus = FocusNode()..addListener(_onManualRatioBlur);
    _manualThresholdFocus = FocusNode()..addListener(_onManualThresholdBlur);
    _maxTotalCallsFocus = FocusNode()..addListener(_onMaxTotalCallsBlur);
    _maxEstimatedUsdFocus = FocusNode()..addListener(_onMaxEstimatedUsdBlur);

    _lastSyncedSettings = s;
    _wasControllerLoaded = widget.controller.isLoaded;
    _lastIsolatedParserProvider = s.parserEndpoint.provider;
    _lastIsolatedTriageProvider = s.triageEndpoint.provider;
    _lastIsolatedParserCloudOrigin = s.parserEndpoint.provider.isLocal
        ? null
        : _normalizedOrigin(s.parserEndpoint.baseUrl);
    _lastIsolatedTriageCloudOrigin = s.triageEndpoint.provider.isLocal
        ? null
        : _normalizedOrigin(s.triageEndpoint.baseUrl);

    widget.controller.addListener(_onControllerChanged);
    _hydrateApiKeys();
  }

  @override
  void didUpdateWidget(covariant SettingsAiSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      _flushPendingStateOnLeave(oldWidget.controller);
      _parserApiKeyDirty = false;
      _triageApiKeyDirty = false;
      _obscureParserKey = true;
      _obscureTriageKey = true;
      _parserSecretError = null;
      _triageSecretError = null;
      _registryError = null;
      _parserUsingEnvKey = false;
      _triageUsingEnvKey = false;
      _parserNeedsHydrationOnBlur = false;
      _triageNeedsHydrationOnBlur = false;
      _parserSecretClearFailed = false;
      _triageSecretClearFailed = false;
      _hydrateApiKeysSeq++;
      _parserTestSeq++;
      _triageTestSeq++;
      _parserApiKeyWriteSeq++;
      _triageApiKeyWriteSeq++;
      _parserBaseUrlCommitSeq++;
      _triageBaseUrlCommitSeq++;
      _parserApiKeyWriteInFlight = null;
      _triageApiKeyWriteInFlight = null;
      _awaitingParserOriginCommitUrl = null;
      _awaitingTriageOriginCommitUrl = null;
      _parserOriginClearInFlight = false;
      _triageOriginClearInFlight = false;
      _parserKeyWriteTargetOriginUrl = null;
      _triageKeyWriteTargetOriginUrl = null;
      _inFlightParserKeyWriteTargetUrl = null;
      _inFlightTriageKeyWriteTargetUrl = null;
      _inFlightParserKeyWriteProvider = null;
      _inFlightParserKeyWriteOrigin = null;
      _inFlightTriageKeyWriteProvider = null;
      _inFlightTriageKeyWriteOrigin = null;
      _hasPreLoadParserKeyWrite = false;
      _preLoadParserKeyWriteProvider = null;
      _preLoadParserKeyWriteOrigin = null;
      _hasPreLoadTriageKeyWrite = false;
      _preLoadTriageKeyWriteProvider = null;
      _preLoadTriageKeyWriteOrigin = null;
      _cancelPendingParserEndpointSwitch = null;
      _cancelPendingTriageEndpointSwitch = null;
      _testingParser = false;
      _testingTriage = false;
      _parserTestResult = null;
      _triageTestResult = null;
      final nextController = widget.controller;
      final nextSettings = nextController.settings;
      _lastSyncedSettings = nextSettings;
      _wasControllerLoaded = nextController.isLoaded;
      _lastIsolatedParserProvider = nextSettings.parserEndpoint.provider;
      _lastIsolatedTriageProvider = nextSettings.triageEndpoint.provider;
      _lastIsolatedParserCloudOrigin =
          nextSettings.parserEndpoint.provider.isLocal
          ? null
          : _normalizedOrigin(nextSettings.parserEndpoint.baseUrl);
      _lastIsolatedTriageCloudOrigin =
          nextSettings.triageEndpoint.provider.isLocal
          ? null
          : _normalizedOrigin(nextSettings.triageEndpoint.baseUrl);
      nextController.addListener(_onControllerChanged);
      final swapSeq = ++_controllerSwapSeq;
      final swapParserInputEpoch = _parserApiKeyInputEpoch;
      final swapTriageInputEpoch = _triageApiKeyInputEpoch;
      scheduleMicrotask(() {
        if (!mounted ||
            swapSeq != _controllerSwapSeq ||
            !identical(widget.controller, nextController)) {
          return;
        }
        if (!_parserApiKeyDirty &&
            _parserApiKeyInputEpoch == swapParserInputEpoch) {
          if (_parserApiKeyFocus.hasFocus) {
            _parserApiKeyFocus.unfocus();
          }
          _parserApiKeyController.clear();
        }
        if (!_triageApiKeyDirty &&
            _triageApiKeyInputEpoch == swapTriageInputEpoch) {
          if (_triageApiKeyFocus.hasFocus) {
            _triageApiKeyFocus.unfocus();
          }
          _triageApiKeyController.clear();
        }
        _syncControllersFromSettings(forceAll: true);
        setState(() {});
        _hydrateApiKeys();
      });
    }
  }

  Future<bool> _writeApiKeySafely(
    AiAssistantSettingsController targetController,
    String slot,
    String? value, {
    required bool isParser,
    required bool updateUiState,
    int? writeSeq,
  }) async {
    bool shouldUpdateUiState() {
      if (!updateUiState ||
          !mounted ||
          !identical(targetController, widget.controller)) {
        return false;
      }
      if (writeSeq != null) {
        if (isParser && writeSeq != _parserApiKeyWriteSeq) {
          return false;
        }
        if (!isParser && writeSeq != _triageApiKeyWriteSeq) {
          return false;
        }
      }
      return true;
    }

    try {
      await targetController.writeApiKey(slot, value);
      if (shouldUpdateUiState()) {
        setState(() {
          if (isParser) {
            _parserSecretError = null;
            _parserSecretClearFailed = false;
          } else {
            _triageSecretError = null;
            _triageSecretClearFailed = false;
          }
        });
      }
      return true;
    } catch (_) {
      if (shouldUpdateUiState()) {
        setState(() {
          const msg =
              'Unable to save API key to local secret storage. Check file permissions or storage integrity.';
          if (isParser) {
            _parserSecretError = msg;
          } else {
            _triageSecretError = msg;
          }
        });
      }
      return false;
    }
  }

  String? _prepareSlotForLeave({
    required bool isParser,
    required AiAssistantSettingsController targetController,
    required List<Future<void>> pendingWork,
  }) {
    final endpoint = isParser
        ? targetController.settings.parserEndpoint
        : targetController.settings.triageEndpoint;
    final draftUrl =
        (isParser ? _parserBaseUrlController : _triageBaseUrlController).text
            .trim();
    final draftIsValid =
        LlmMetadataParserService.validateEndpointConfig(
          endpoint.copyWith(baseUrl: draftUrl),
        ) ==
        null;
    final hasPendingKey = isParser
        ? (_parserApiKeyDirty || (_parserKeyDebounce?.isActive ?? false))
        : (_triageApiKeyDirty || (_triageKeyDebounce?.isActive ?? false));
    final dirtyTargetUrl = hasPendingKey
        ? (isParser
              ? _parserKeyWriteTargetOriginUrl
              : _triageKeyWriteTargetOriginUrl)
        : null;
    final inFlightFuture = isParser
        ? _parserApiKeyWriteInFlight
        : _triageApiKeyWriteInFlight;
    final inFlightTargetUrl = inFlightFuture != null
        ? (isParser
              ? _inFlightParserKeyWriteTargetUrl
              : _inFlightTriageKeyWriteTargetUrl)
        : null;

    if (dirtyTargetUrl != null) {
      final sameOriginDraft =
          draftIsValid &&
          _targetCoversDraftOrigin(
            endpoint: endpoint,
            targetUrl: dirtyTargetUrl,
            draftUrl: draftUrl,
          );
      if (sameOriginDraft || !draftIsValid) {
        final commitTargetUrl = sameOriginDraft ? draftUrl : dirtyTargetUrl;
        if (inFlightFuture != null) {
          if (inFlightTargetUrl != null &&
              _targetCoversDraftOrigin(
                endpoint: endpoint,
                targetUrl: inFlightTargetUrl,
                draftUrl: commitTargetUrl,
              )) {
            final slot = endpoint.secretSlot;
            final expectedProvider = endpoint.provider;
            final inFlightCommit = () async {
              final saved = await inFlightFuture;
              if (saved) {
                await _commitExplicitTargetOriginAfterKeyWrite(
                  isParser: isParser,
                  controller: targetController,
                  targetUrl: commitTargetUrl,
                  expectedProvider: expectedProvider,
                  expectedSlot: slot,
                  updateUiState: false,
                );
              }
            }();
            unawaited(inFlightCommit);
            pendingWork.add(inFlightCommit);
          } else {
            pendingWork.add(
              inFlightFuture.then<void>((_) {}, onError: (Object _) {}),
            );
          }
        }
        return commitTargetUrl;
      }
      // Valid draft on a different origin than the pending target-origin key
      // (e.g., reverted to original origin): discard the abandoned dirty key
      // so _flushPendingApiKeys never writes it onto the other origin.
      if (isParser) {
        _parserKeyDebounce?.cancel();
        _parserKeyDebounce = null;
        _parserApiKeyDirty = false;
        _parserKeyWriteTargetOriginUrl = null;
        _parserBaseUrlCommitSeq++;
      } else {
        _triageKeyDebounce?.cancel();
        _triageKeyDebounce = null;
        _triageApiKeyDirty = false;
        _triageKeyWriteTargetOriginUrl = null;
        _triageBaseUrlCommitSeq++;
      }
      final draftFuture = _commitBaseUrlDraft(
        isParser: isParser,
        targetController: targetController,
        updateUiState: false,
        deferSettingsNotify: true,
      );
      if (draftFuture != null) {
        pendingWork.add(draftFuture);
      }
      if (inFlightFuture != null) {
        pendingWork.add(
          inFlightFuture.then<void>((_) {}, onError: (Object _) {}),
        );
      }
      return null;
    }

    if (inFlightTargetUrl != null && inFlightFuture != null) {
      final sameOriginDraft =
          draftIsValid &&
          _targetCoversDraftOrigin(
            endpoint: endpoint,
            targetUrl: inFlightTargetUrl,
            draftUrl: draftUrl,
          );
      if (sameOriginDraft || !draftIsValid) {
        final commitTargetUrl = sameOriginDraft ? draftUrl : inFlightTargetUrl;
        final slot = endpoint.secretSlot;
        final expectedProvider = endpoint.provider;
        final work = () async {
          final saved = await inFlightFuture;
          if (saved) {
            await _commitExplicitTargetOriginAfterKeyWrite(
              isParser: isParser,
              controller: targetController,
              targetUrl: commitTargetUrl,
              expectedProvider: expectedProvider,
              expectedSlot: slot,
              updateUiState: false,
            );
          }
        }();
        unawaited(work);
        pendingWork.add(work);
        return null;
      }
      // Valid draft on a different origin than the in-flight key write:
      // isolate via _commitBaseUrlDraft (which queues a clear behind inFlight).
      if (isParser) {
        _parserBaseUrlCommitSeq++;
      } else {
        _triageBaseUrlCommitSeq++;
      }
      final draftFuture = _commitBaseUrlDraft(
        isParser: isParser,
        targetController: targetController,
        updateUiState: false,
        deferSettingsNotify: true,
      );
      if (draftFuture != null) {
        pendingWork.add(draftFuture);
      }
      pendingWork.add(
        inFlightFuture.then<void>((_) {}, onError: (Object _) {}),
      );
      return null;
    }

    if (hasPendingKey) {
      if (isParser) {
        _cancelPendingParserEndpointSwitch?.call();
        _cancelPendingParserEndpointSwitch = null;
      } else {
        _cancelPendingTriageEndpointSwitch?.call();
        _cancelPendingTriageEndpointSwitch = null;
      }
    }

    final hasPendingSwitch = isParser
        ? _cancelPendingParserEndpointSwitch != null
        : _cancelPendingTriageEndpointSwitch != null;
    if (hasPendingSwitch && inFlightFuture != null) {
      pendingWork.add(
        inFlightFuture.then<void>((_) {}, onError: (Object _) {}),
      );
      return null;
    }

    final originClearInFlight = isParser
        ? _parserOriginClearInFlight
        : _triageOriginClearInFlight;
    final awaitingUrl = isParser
        ? _awaitingParserOriginCommitUrl
        : _awaitingTriageOriginCommitUrl;
    if (originClearInFlight && inFlightFuture != null && awaitingUrl != null) {
      final sameOriginDraft =
          draftIsValid &&
          _targetCoversDraftOrigin(
            endpoint: endpoint,
            targetUrl: awaitingUrl,
            draftUrl: draftUrl,
          );
      if (!draftIsValid || sameOriginDraft) {
        final commitTargetUrl = sameOriginDraft ? draftUrl : awaitingUrl;
        final slot = endpoint.secretSlot;
        final expectedProvider = endpoint.provider;
        final work = () async {
          final cleared = await inFlightFuture;
          if (cleared) {
            await _commitExplicitTargetOriginAfterKeyWrite(
              isParser: isParser,
              controller: targetController,
              targetUrl: commitTargetUrl,
              expectedProvider: expectedProvider,
              expectedSlot: slot,
              updateUiState: false,
            );
          }
        }();
        unawaited(work);
        pendingWork.add(work);
        return null;
      }
      if (isParser) {
        _parserBaseUrlCommitSeq++;
      } else {
        _triageBaseUrlCommitSeq++;
      }
    }

    final draftFuture = _commitBaseUrlDraft(
      isParser: isParser,
      targetController: targetController,
      updateUiState: false,
      deferSettingsNotify: true,
    );
    if (draftFuture != null) {
      pendingWork.add(draftFuture);
    }
    if (inFlightFuture != null) {
      pendingWork.add(
        inFlightFuture.then<void>((_) {}, onError: (Object _) {}),
      );
    }
    return null;
  }

  void _flushPendingStateOnLeave(
    AiAssistantSettingsController targetController,
  ) {
    final pendingWork = <Future<void>>[];

    final parserTargetOriginUrl = _prepareSlotForLeave(
      isParser: true,
      targetController: targetController,
      pendingWork: pendingWork,
    );
    final triageTargetOriginUrl = _prepareSlotForLeave(
      isParser: false,
      targetController: targetController,
      pendingWork: pendingWork,
    );

    final keysFuture = _flushPendingApiKeys(
      targetController,
      parserTargetOriginUrl: parserTargetOriginUrl,
      triageTargetOriginUrl: triageTargetOriginUrl,
    );
    if (keysFuture != null) {
      pendingWork.add(keysFuture);
    }

    if (pendingWork.isNotEmpty) {
      widget.onLeaveFlush?.call(
        targetController,
        Future.wait<void>(
          pendingWork,
        ).then<void>((_) {}, onError: (Object _) {}),
      );
    }
  }

  Future<void>? _flushPendingApiKeys(
    AiAssistantSettingsController targetController, {
    String? parserTargetOriginUrl,
    String? triageTargetOriginUrl,
  }) {
    final hasPendingParser =
        _parserApiKeyDirty || (_parserKeyDebounce?.isActive ?? false);
    final parserValue = hasPendingParser ? _parserApiKeyController.text : null;
    _parserKeyDebounce?.cancel();
    _parserKeyDebounce = null;
    _parserApiKeyDirty = false;
    _parserKeyWriteTargetOriginUrl = null;

    final hasPendingTriage =
        _triageApiKeyDirty || (_triageKeyDebounce?.isActive ?? false);
    final triageValue = hasPendingTriage ? _triageApiKeyController.text : null;
    _triageKeyDebounce?.cancel();
    _triageKeyDebounce = null;
    _triageApiKeyDirty = false;
    _triageKeyWriteTargetOriginUrl = null;

    final futures = <Future<void>>[];

    if (parserValue != null &&
        !targetController.settings.parserEndpoint.provider.isLocal) {
      final slot = _parserSecretSlot(targetController);
      final expectedProvider =
          targetController.settings.parserEndpoint.provider;
      final work = () async {
        final saved = await _writeApiKeySafely(
          targetController,
          slot,
          parserValue,
          isParser: true,
          updateUiState: false,
        );
        if (saved && parserTargetOriginUrl != null) {
          await _commitExplicitTargetOriginAfterKeyWrite(
            isParser: true,
            controller: targetController,
            targetUrl: parserTargetOriginUrl,
            expectedProvider: expectedProvider,
            expectedSlot: slot,
            updateUiState: false,
          );
        }
      }();
      unawaited(work);
      futures.add(work);
    }
    if (triageValue != null &&
        !targetController.settings.triageEndpoint.provider.isLocal) {
      final slot = _triageSecretSlot(targetController);
      final expectedProvider =
          targetController.settings.triageEndpoint.provider;
      final work = () async {
        final saved = await _writeApiKeySafely(
          targetController,
          slot,
          triageValue,
          isParser: false,
          updateUiState: false,
        );
        if (saved && triageTargetOriginUrl != null) {
          await _commitExplicitTargetOriginAfterKeyWrite(
            isParser: false,
            controller: targetController,
            targetUrl: triageTargetOriginUrl,
            expectedProvider: expectedProvider,
            expectedSlot: slot,
            updateUiState: false,
          );
        }
      }();
      unawaited(work);
      futures.add(work);
    }

    if (futures.isEmpty) return null;
    return Future.wait<void>(
      futures,
    ).then<void>((_) {}, onError: (Object _) {});
  }

  void _onParserBaseUrlFocusChange() {
    if (!mounted || _parserBaseUrlFocus.hasFocus) return;
    if (_cancelPendingParserEndpointSwitch != null &&
        _parserBaseUrlController.text.trim() ==
            widget.controller.settings.parserEndpoint.baseUrl) {
      return;
    }
    _commitBaseUrlDraft(isParser: true);
  }

  void _onTriageBaseUrlFocusChange() {
    if (!mounted || _triageBaseUrlFocus.hasFocus) return;
    if (_cancelPendingTriageEndpointSwitch != null &&
        _triageBaseUrlController.text.trim() ==
            widget.controller.settings.triageEndpoint.baseUrl) {
      return;
    }
    _commitBaseUrlDraft(isParser: false);
  }

  static String _normalizeGeminiModelId(String modelId) {
    var normalized = modelId.trim();
    while (true) {
      while (normalized.startsWith('/')) {
        normalized = normalized.substring(1).trimLeft();
      }
      if (normalized.toLowerCase().startsWith('models/')) {
        normalized = normalized.substring('models/'.length).trimLeft();
        continue;
      }
      break;
    }
    return normalized.trim();
  }

  static String? _validateModelId(LlmProviderType provider, String rawModelId) {
    final trimmed = rawModelId.trim();
    if (trimmed.isEmpty) {
      return 'Model ID cannot be empty.';
    }
    if (provider == LlmProviderType.gemini &&
        _normalizeGeminiModelId(trimmed).isEmpty) {
      return 'Enter a Gemini model name after "models/".';
    }
    return null;
  }

  void _onParserModelIdFocusChange() {
    if (!mounted || _parserModelIdFocus.hasFocus) return;
    final endpoint = widget.controller.settings.parserEndpoint;
    if (_validateModelId(endpoint.provider, _parserModelIdController.text) !=
        null) {
      _parserModelIdController.text = endpoint.modelId;
      setState(() {});
    }
  }

  void _onTriageModelIdFocusChange() {
    if (!mounted || _triageModelIdFocus.hasFocus) return;
    final endpoint = widget.controller.settings.triageEndpoint;
    if (_validateModelId(endpoint.provider, _triageModelIdController.text) !=
        null) {
      _triageModelIdController.text = endpoint.modelId;
      setState(() {});
    }
  }

  void _onParserApiKeyFocusChange() {
    if (!mounted || _parserApiKeyFocus.hasFocus) return;
    if (_parserApiKeyDirty) {
      _parserKeyDebounce?.cancel();
      _parserKeyDebounce = null;
      unawaited(_commitParserApiKey(_parserApiKeyController.text));
    } else if (_parserNeedsHydrationOnBlur) {
      _parserNeedsHydrationOnBlur = false;
      unawaited(_hydrateApiKeys());
    }
  }

  void _onTriageApiKeyFocusChange() {
    if (!mounted || _triageApiKeyFocus.hasFocus) return;
    if (_triageApiKeyDirty) {
      _triageKeyDebounce?.cancel();
      _triageKeyDebounce = null;
      unawaited(_commitTriageApiKey(_triageApiKeyController.text));
    } else if (_triageNeedsHydrationOnBlur) {
      _triageNeedsHydrationOnBlur = false;
      unawaited(_hydrateApiKeys());
    }
  }

  void _onManualRatioBlur() => _onManualOverrideBlur(_manualRatioFocus);
  void _onManualThresholdBlur() => _onManualOverrideBlur(_manualThresholdFocus);
  void _onMaxTotalCallsBlur() => _onManualOverrideBlur(_maxTotalCallsFocus);
  void _onMaxEstimatedUsdBlur() => _onManualOverrideBlur(_maxEstimatedUsdFocus);

  void _onManualOverrideBlur(FocusNode node) {
    if (!mounted || node.hasFocus) return;
    final beforeRatio = _manualRatioController.text;
    final beforeThreshold = _manualThresholdController.text;
    final beforeMaxCalls = _maxTotalCallsController.text;
    final beforeMaxUsd = _maxEstimatedUsdController.text;
    _syncControllersFromSettings();
    if (_manualRatioController.text != beforeRatio ||
        _manualThresholdController.text != beforeThreshold ||
        _maxTotalCallsController.text != beforeMaxCalls ||
        _maxEstimatedUsdController.text != beforeMaxUsd) {
      setState(() {});
    }
  }

  static String? _normalizedOrigin(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.trim().isEmpty) {
      return null;
    }
    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.trim().toLowerCase();
    final port = uri.hasPort
        ? uri.port
        : (scheme == 'https' ? 443 : (scheme == 'http' ? 80 : 0));
    return '$scheme://$host:$port';
  }

  Future<bool> _clearApiKeyForIsolation({
    required bool isParser,
    String? slotOverride,
    AiAssistantSettingsController? targetController,
    bool updateUiState = true,
    FutureOr<void> Function()? onCleared,
    VoidCallback? onFailed,
  }) {
    final controller = targetController ?? widget.controller;
    if (isParser) {
      final slot = slotOverride ?? _parserSecretSlot(controller);
      _parserKeyDebounce?.cancel();
      _parserKeyDebounce = null;
      _parserApiKeyDirty = false;
      _parserNeedsHydrationOnBlur = false;
      _parserKeyWriteTargetOriginUrl = null;
      final seq = ++_parserApiKeyWriteSeq;
      final Future<bool> writeFuture = (() async {
        final cleared = await _writeApiKeySafely(
          controller,
          slot,
          null,
          isParser: true,
          updateUiState: updateUiState,
          writeSeq: seq,
        );
        if (!cleared) {
          if (updateUiState &&
              mounted &&
              identical(controller, widget.controller) &&
              seq == _parserApiKeyWriteSeq) {
            _parserSecretClearFailed = true;
          }
          onFailed?.call();
          return false;
        }
        if (updateUiState &&
            mounted &&
            identical(controller, widget.controller) &&
            seq == _parserApiKeyWriteSeq) {
          _hasPreLoadParserKeyWrite = false;
          _preLoadParserKeyWriteProvider = null;
          _preLoadParserKeyWriteOrigin = null;
          if (!_parserApiKeyDirty) {
            _parserApiKeyController.clear();
          }
        }
        await onCleared?.call();
        if (!updateUiState ||
            !mounted ||
            !identical(controller, widget.controller) ||
            seq != _parserApiKeyWriteSeq) {
          return true;
        }
        final liveEndpoint = controller.settings.parserEndpoint;
        if (liveEndpoint.provider.isLocal ||
            _parserApiKeyController.text.trim().isNotEmpty) {
          if (_parserUsingEnvKey) {
            setState(() => _parserUsingEnvKey = false);
          }
          return true;
        }
        final liveSlot = liveEndpoint.secretSlot;
        var usingEnv = false;
        try {
          final persisted = await controller.readApiKey(
            liveSlot,
            includeEnvFallback: false,
          );
          if (!mounted ||
              !identical(controller, widget.controller) ||
              seq != _parserApiKeyWriteSeq) {
            return true;
          }
          if (persisted == null || persisted.isEmpty) {
            final effective = await controller.readApiKey(
              liveSlot,
              includeEnvFallback: true,
            );
            usingEnv = effective != null && effective.isNotEmpty;
          }
        } catch (_) {
          usingEnv = false;
        }
        if (!mounted ||
            !identical(controller, widget.controller) ||
            seq != _parserApiKeyWriteSeq) {
          return true;
        }
        if (_parserApiKeyController.text.trim().isNotEmpty ||
            controller.settings.parserEndpoint.provider.isLocal) {
          if (_parserUsingEnvKey) {
            setState(() => _parserUsingEnvKey = false);
          }
          return true;
        }
        if (controller.settings.parserEndpoint.secretSlot != liveSlot) {
          return true;
        }
        if (_parserUsingEnvKey != usingEnv) {
          setState(() => _parserUsingEnvKey = usingEnv);
        }
        return true;
      })();
      if (updateUiState) {
        _parserApiKeyWriteInFlight = writeFuture;
        _inFlightParserKeyWriteTargetUrl = null;
        _inFlightParserKeyWriteProvider = null;
        _inFlightParserKeyWriteOrigin = null;
        writeFuture.whenComplete(() {
          if (identical(_parserApiKeyWriteInFlight, writeFuture)) {
            _parserApiKeyWriteInFlight = null;
            _inFlightParserKeyWriteTargetUrl = null;
            _inFlightParserKeyWriteProvider = null;
            _inFlightParserKeyWriteOrigin = null;
          }
        });
      }
      return writeFuture;
    } else {
      final slot = slotOverride ?? _triageSecretSlot(controller);
      _triageKeyDebounce?.cancel();
      _triageKeyDebounce = null;
      _triageApiKeyDirty = false;
      _triageNeedsHydrationOnBlur = false;
      _triageKeyWriteTargetOriginUrl = null;
      final seq = ++_triageApiKeyWriteSeq;
      final Future<bool> writeFuture = (() async {
        final cleared = await _writeApiKeySafely(
          controller,
          slot,
          null,
          isParser: false,
          updateUiState: updateUiState,
          writeSeq: seq,
        );
        if (!cleared) {
          if (updateUiState &&
              mounted &&
              identical(controller, widget.controller) &&
              seq == _triageApiKeyWriteSeq) {
            _triageSecretClearFailed = true;
          }
          onFailed?.call();
          return false;
        }
        if (updateUiState &&
            mounted &&
            identical(controller, widget.controller) &&
            seq == _triageApiKeyWriteSeq) {
          _hasPreLoadTriageKeyWrite = false;
          _preLoadTriageKeyWriteProvider = null;
          _preLoadTriageKeyWriteOrigin = null;
          if (!_triageApiKeyDirty) {
            _triageApiKeyController.clear();
          }
        }
        await onCleared?.call();
        if (!updateUiState ||
            !mounted ||
            !identical(controller, widget.controller) ||
            seq != _triageApiKeyWriteSeq) {
          return true;
        }
        final liveEndpoint = controller.settings.triageEndpoint;
        if (liveEndpoint.provider.isLocal ||
            _triageApiKeyController.text.trim().isNotEmpty) {
          if (_triageUsingEnvKey) {
            setState(() => _triageUsingEnvKey = false);
          }
          return true;
        }
        final liveSlot = liveEndpoint.secretSlot;
        var usingEnv = false;
        try {
          final persisted = await controller.readApiKey(
            liveSlot,
            includeEnvFallback: false,
          );
          if (!mounted ||
              !identical(controller, widget.controller) ||
              seq != _triageApiKeyWriteSeq) {
            return true;
          }
          if (persisted == null || persisted.isEmpty) {
            final effective = await controller.readApiKey(
              liveSlot,
              includeEnvFallback: true,
            );
            usingEnv = effective != null && effective.isNotEmpty;
          }
        } catch (_) {
          usingEnv = false;
        }
        if (!mounted ||
            !identical(controller, widget.controller) ||
            seq != _triageApiKeyWriteSeq) {
          return true;
        }
        if (_triageApiKeyController.text.trim().isNotEmpty ||
            controller.settings.triageEndpoint.provider.isLocal) {
          if (_triageUsingEnvKey) {
            setState(() => _triageUsingEnvKey = false);
          }
          return true;
        }
        if (controller.settings.triageEndpoint.secretSlot != liveSlot) {
          return true;
        }
        if (_triageUsingEnvKey != usingEnv) {
          setState(() => _triageUsingEnvKey = usingEnv);
        }
        return true;
      })();
      if (updateUiState) {
        _triageApiKeyWriteInFlight = writeFuture;
        _inFlightTriageKeyWriteTargetUrl = null;
        _inFlightTriageKeyWriteProvider = null;
        _inFlightTriageKeyWriteOrigin = null;
        writeFuture.whenComplete(() {
          if (identical(_triageApiKeyWriteInFlight, writeFuture)) {
            _triageApiKeyWriteInFlight = null;
            _inFlightTriageKeyWriteTargetUrl = null;
            _inFlightTriageKeyWriteProvider = null;
            _inFlightTriageKeyWriteOrigin = null;
          }
        });
      }
      return writeFuture;
    }
  }

  bool _targetCoversDraftOrigin({
    required LlmEndpointConfig endpoint,
    required String? targetUrl,
    required String draftUrl,
  }) {
    if (targetUrl == null) return false;
    final draftOrigin = _normalizedOrigin(draftUrl);
    final targetOrigin = _normalizedOrigin(targetUrl);
    if (draftOrigin == null ||
        targetOrigin == null ||
        draftOrigin != targetOrigin) {
      return false;
    }
    return LlmMetadataParserService.validateEndpointConfig(
          endpoint.copyWith(baseUrl: draftUrl),
        ) ==
        null;
  }

  bool _needsCloudIsolation({
    required bool isParser,
    required LlmProviderType provider,
    required String? origin,
  }) {
    if (provider.isLocal) return false;
    final isolatedProvider = isParser
        ? _lastIsolatedParserProvider
        : _lastIsolatedTriageProvider;
    final isolatedOrigin = isParser
        ? _lastIsolatedParserCloudOrigin
        : _lastIsolatedTriageCloudOrigin;
    if (isolatedProvider != provider) return true;
    if (origin != null && isolatedOrigin != null && origin != isolatedOrigin) {
      return true;
    }
    final inFlightFuture = isParser
        ? _parserApiKeyWriteInFlight
        : _triageApiKeyWriteInFlight;
    if (inFlightFuture != null) {
      final inFlightProvider = isParser
          ? _inFlightParserKeyWriteProvider
          : _inFlightTriageKeyWriteProvider;
      if (inFlightProvider != null && inFlightProvider != provider) {
        return true;
      }
      final inFlightOrigin = isParser
          ? _inFlightParserKeyWriteOrigin
          : _inFlightTriageKeyWriteOrigin;
      if (origin != null &&
          inFlightOrigin != null &&
          origin != inFlightOrigin) {
        return true;
      }
    }
    return false;
  }

  bool _needsLocalIsolation({
    required bool isParser,
    required LlmProviderType provider,
  }) {
    if (!provider.isLocal) return false;
    final isolatedProvider = isParser
        ? _lastIsolatedParserProvider
        : _lastIsolatedTriageProvider;
    if (isolatedProvider != provider) return true;
    final inFlightFuture = isParser
        ? _parserApiKeyWriteInFlight
        : _triageApiKeyWriteInFlight;
    if (inFlightFuture != null) {
      final inFlightProvider = isParser
          ? _inFlightParserKeyWriteProvider
          : _inFlightTriageKeyWriteProvider;
      if (inFlightProvider != null && inFlightProvider != provider) {
        return true;
      }
    }
    return false;
  }

  void _clearSecretIsolationFailureState({required bool isParser}) {
    if (isParser) {
      if (_parserSecretClearFailed || _parserSecretError != null) {
        setState(() {
          _parserSecretClearFailed = false;
          _parserSecretError = null;
        });
      }
    } else {
      if (_triageSecretClearFailed || _triageSecretError != null) {
        setState(() {
          _triageSecretClearFailed = false;
          _triageSecretError = null;
        });
      }
    }
  }

  Future<void> _commitExplicitTargetOriginAfterKeyWrite({
    required bool isParser,
    required AiAssistantSettingsController controller,
    required String targetUrl,
    required LlmProviderType expectedProvider,
    required String expectedSlot,
    required bool updateUiState,
  }) async {
    if (controller.isDisposed) return;
    if (updateUiState &&
        (!mounted || !identical(controller, widget.controller))) {
      return;
    }
    final endpoint = isParser
        ? controller.settings.parserEndpoint
        : controller.settings.triageEndpoint;
    if (endpoint.provider.isLocal ||
        endpoint.provider != expectedProvider ||
        endpoint.secretSlot != expectedSlot) {
      return;
    }
    var effectiveTargetUrl = targetUrl;
    if (updateUiState) {
      final liveDraftUrl =
          (isParser ? _parserBaseUrlController : _triageBaseUrlController).text
              .trim();
      if (_targetCoversDraftOrigin(
        endpoint: endpoint,
        targetUrl: targetUrl,
        draftUrl: liveDraftUrl,
      )) {
        effectiveTargetUrl = liveDraftUrl;
      }
    }
    final candidate = endpoint.copyWith(baseUrl: effectiveTargetUrl);
    if (LlmMetadataParserService.validateEndpointConfig(candidate) != null) {
      return;
    }
    final nextOrigin = _normalizedOrigin(effectiveTargetUrl);
    if (nextOrigin == null) return;
    final commitSeq = updateUiState
        ? (isParser ? ++_parserBaseUrlCommitSeq : ++_triageBaseUrlCommitSeq)
        : null;
    if (updateUiState) {
      if (isParser) {
        _awaitingParserOriginCommitUrl = null;
        _parserOriginClearInFlight = false;
        _parserKeyWriteTargetOriginUrl = null;
        _lastIsolatedParserProvider = endpoint.provider;
        _lastIsolatedParserCloudOrigin = nextOrigin;
      } else {
        _awaitingTriageOriginCommitUrl = null;
        _triageOriginClearInFlight = false;
        _triageKeyWriteTargetOriginUrl = null;
        _lastIsolatedTriageProvider = endpoint.provider;
        _lastIsolatedTriageCloudOrigin = nextOrigin;
      }
    }
    await _applyEndpointBaseUrlUpdate(
      controller: controller,
      isParser: isParser,
      expectedProvider: expectedProvider,
      expectedSlot: expectedSlot,
      baseUrl: effectiveTargetUrl,
      clearPricingProviderId: true,
      updateUiState: updateUiState,
      deferSettingsNotify: false,
      commitSeq: commitSeq,
      nextProvider: endpoint.provider,
      nextCloudOrigin: nextOrigin,
    );
  }

  Future<void> _applyEndpointBaseUrlUpdate({
    required AiAssistantSettingsController controller,
    required bool isParser,
    required LlmProviderType expectedProvider,
    required String expectedSlot,
    required String baseUrl,
    required bool clearPricingProviderId,
    required bool updateUiState,
    required bool deferSettingsNotify,
    int? commitSeq,
    LlmProviderType? nextProvider,
    String? nextCloudOrigin,
  }) {
    Future<void> commit() async {
      if (controller.isDisposed) return;
      if (updateUiState) {
        if (!mounted || !identical(controller, widget.controller)) return;
        if (commitSeq != null) {
          final activeSeq = isParser
              ? _parserBaseUrlCommitSeq
              : _triageBaseUrlCommitSeq;
          if (commitSeq != activeSeq) return;
        }
      }
      final latestSettings = controller.settings;
      final latestEndpoint = isParser
          ? latestSettings.parserEndpoint
          : latestSettings.triageEndpoint;
      if (latestEndpoint.provider != expectedProvider ||
          latestEndpoint.secretSlot != expectedSlot) {
        return;
      }
      if (updateUiState) {
        if (nextProvider != null) {
          if (isParser) {
            _lastIsolatedParserProvider = nextProvider;
            if (nextProvider.isLocal) {
              _lastIsolatedParserCloudOrigin = null;
            }
          } else {
            _lastIsolatedTriageProvider = nextProvider;
            if (nextProvider.isLocal) {
              _lastIsolatedTriageCloudOrigin = null;
            }
          }
        }
        if (nextCloudOrigin != null) {
          if (isParser) {
            _lastIsolatedParserCloudOrigin = nextCloudOrigin;
          } else {
            _lastIsolatedTriageCloudOrigin = nextCloudOrigin;
          }
        }
      }
      final updatedEndpoint = latestEndpoint.copyWith(
        baseUrl: baseUrl,
        clearPricingProviderId: clearPricingProviderId,
      );
      if (updatedEndpoint == latestEndpoint) return;
      final nextSettings =
          (isParser
                  ? latestSettings.copyWith(parserEndpoint: updatedEndpoint)
                  : latestSettings.copyWith(triageEndpoint: updatedEndpoint))
              .sanitized();
      if (updateUiState) {
        _lastSyncedSettings = nextSettings;
      }
      await controller.updateSettings(nextSettings);
    }

    if (deferSettingsNotify) {
      return Future<void>.microtask(commit);
    }
    return commit();
  }

  void _discardAbandonedTargetOriginKey({
    required bool isParser,
    required LlmEndpointConfig endpoint,
    required String? draftUrl,
  }) {
    final dirty = isParser ? _parserApiKeyDirty : _triageApiKeyDirty;
    final debounce = isParser ? _parserKeyDebounce : _triageKeyDebounce;
    final dirtyTargetUrl = isParser
        ? _parserKeyWriteTargetOriginUrl
        : _triageKeyWriteTargetOriginUrl;
    if ((!dirty && debounce == null) || dirtyTargetUrl == null) {
      return;
    }
    final covers =
        draftUrl != null &&
        _targetCoversDraftOrigin(
          endpoint: endpoint,
          targetUrl: dirtyTargetUrl,
          draftUrl: draftUrl,
        );
    if (covers) {
      return;
    }
    if (isParser) {
      _parserKeyDebounce?.cancel();
      _parserKeyDebounce = null;
      _parserApiKeyDirty = false;
      _parserNeedsHydrationOnBlur = false;
      _parserKeyWriteTargetOriginUrl = null;
      if (_parserApiKeyFocus.hasFocus) {
        _parserApiKeyFocus.unfocus();
      }
      _parserApiKeyController.clear();
      if (!_parserSecretClearFailed && _parserSecretError != null) {
        setState(() => _parserSecretError = null);
      }
    } else {
      _triageKeyDebounce?.cancel();
      _triageKeyDebounce = null;
      _triageApiKeyDirty = false;
      _triageNeedsHydrationOnBlur = false;
      _triageKeyWriteTargetOriginUrl = null;
      if (_triageApiKeyFocus.hasFocus) {
        _triageApiKeyFocus.unfocus();
      }
      _triageApiKeyController.clear();
      if (!_triageSecretClearFailed && _triageSecretError != null) {
        setState(() => _triageSecretError = null);
      }
    }
    unawaited(_hydrateApiKeys());
  }

  Future<void>? _commitBaseUrlDraft({
    required bool isParser,
    AiAssistantSettingsController? targetController,
    bool updateUiState = true,
    bool deferSettingsNotify = false,
  }) {
    final controller = targetController ?? widget.controller;
    final settings = controller.settings;
    final endpoint = isParser
        ? settings.parserEndpoint
        : settings.triageEndpoint;
    final textController = isParser
        ? _parserBaseUrlController
        : _triageBaseUrlController;
    final focusNode = isParser ? _parserBaseUrlFocus : _triageBaseUrlFocus;
    final draftUrl = textController.text.trim();
    final candidate = endpoint.copyWith(baseUrl: draftUrl);
    final validationError = LlmMetadataParserService.validateEndpointConfig(
      candidate,
    );
    if (validationError != null) {
      if (updateUiState && !focusNode.hasFocus) {
        final hasPendingKey = isParser
            ? (_parserApiKeyDirty || (_parserKeyDebounce?.isActive ?? false))
            : (_triageApiKeyDirty || (_triageKeyDebounce?.isActive ?? false));
        final inFlightFuture = isParser
            ? _parserApiKeyWriteInFlight
            : _triageApiKeyWriteInFlight;
        final candidates = <String?>[
          if (hasPendingKey)
            (isParser
                ? _parserKeyWriteTargetOriginUrl
                : _triageKeyWriteTargetOriginUrl),
          if (inFlightFuture != null)
            (isParser
                ? _inFlightParserKeyWriteTargetUrl
                : _inFlightTriageKeyWriteTargetUrl),
          isParser
              ? _awaitingParserOriginCommitUrl
              : _awaitingTriageOriginCommitUrl,
        ];
        var fallbackUrl = endpoint.baseUrl;
        for (final url in candidates) {
          if (url != null &&
              LlmMetadataParserService.validateEndpointConfig(
                    endpoint.copyWith(baseUrl: url),
                  ) ==
                  null) {
            fallbackUrl = url;
            break;
          }
        }
        if (textController.text != fallbackUrl) {
          textController.text = fallbackUrl;
        }
        setState(() {});
      }
      return null;
    }

    if (endpoint.provider.isLocal) {
      final hasPendingBaseUrlWork =
          draftUrl != endpoint.baseUrl ||
          (isParser
              ? (_awaitingParserOriginCommitUrl != null ||
                    _parserOriginClearInFlight ||
                    _parserKeyWriteTargetOriginUrl != null)
              : (_awaitingTriageOriginCommitUrl != null ||
                    _triageOriginClearInFlight ||
                    _triageKeyWriteTargetOriginUrl != null));
      final needsLocalIso = _needsLocalIsolation(
        isParser: isParser,
        provider: endpoint.provider,
      );
      if (updateUiState) {
        _discardAbandonedTargetOriginKey(
          isParser: isParser,
          endpoint: endpoint,
          draftUrl: null,
        );
        if (!needsLocalIso) {
          if (hasPendingBaseUrlWork) {
            if (isParser) {
              _cancelPendingParserEndpointSwitch?.call();
              _cancelPendingParserEndpointSwitch = null;
              _parserBaseUrlCommitSeq++;
            } else {
              _cancelPendingTriageEndpointSwitch?.call();
              _cancelPendingTriageEndpointSwitch = null;
              _triageBaseUrlCommitSeq++;
            }
          }
          if (isParser) {
            _lastIsolatedParserCloudOrigin = null;
            _awaitingParserOriginCommitUrl = null;
            _parserOriginClearInFlight = false;
            _parserKeyWriteTargetOriginUrl = null;
          } else {
            _lastIsolatedTriageCloudOrigin = null;
            _awaitingTriageOriginCommitUrl = null;
            _triageOriginClearInFlight = false;
            _triageKeyWriteTargetOriginUrl = null;
          }
          if (isParser ? _parserSecretClearFailed : _triageSecretClearFailed) {
            _clearSecretIsolationFailureState(isParser: isParser);
          }
        }
      }
      if (needsLocalIso && draftUrl != endpoint.baseUrl) {
        if (isParser) {
          _cancelPendingParserEndpointSwitch?.call();
          _cancelPendingParserEndpointSwitch = null;
        } else {
          _cancelPendingTriageEndpointSwitch?.call();
          _cancelPendingTriageEndpointSwitch = null;
        }
        final commitSeq = updateUiState
            ? (isParser ? ++_parserBaseUrlCommitSeq : ++_triageBaseUrlCommitSeq)
            : null;
        final clearFuture = _clearApiKeyForIsolation(
          isParser: isParser,
          slotOverride: endpoint.secretSlot,
          targetController: controller,
          updateUiState: updateUiState,
          onCleared: () async {
            if (updateUiState &&
                commitSeq != null &&
                commitSeq ==
                    (isParser
                        ? _parserBaseUrlCommitSeq
                        : _triageBaseUrlCommitSeq)) {
              if (isParser) {
                _awaitingParserOriginCommitUrl = null;
                _parserOriginClearInFlight = false;
                _parserKeyWriteTargetOriginUrl = null;
              } else {
                _awaitingTriageOriginCommitUrl = null;
                _triageOriginClearInFlight = false;
                _triageKeyWriteTargetOriginUrl = null;
              }
            }
            await _applyEndpointBaseUrlUpdate(
              controller: controller,
              isParser: isParser,
              expectedProvider: endpoint.provider,
              expectedSlot: endpoint.secretSlot,
              baseUrl: draftUrl,
              clearPricingProviderId: false,
              updateUiState: updateUiState,
              deferSettingsNotify: false,
              commitSeq: commitSeq,
              nextProvider: endpoint.provider,
              nextCloudOrigin: null,
            );
          },
        ).then<void>((_) {}, onError: (Object _) {});
        unawaited(clearFuture);
        return clearFuture;
      }
      if (draftUrl != endpoint.baseUrl) {
        if (!updateUiState) {
          if (isParser) {
            _cancelPendingParserEndpointSwitch?.call();
            _cancelPendingParserEndpointSwitch = null;
          } else {
            _cancelPendingTriageEndpointSwitch?.call();
            _cancelPendingTriageEndpointSwitch = null;
          }
        }
        final future = _applyEndpointBaseUrlUpdate(
          controller: controller,
          isParser: isParser,
          expectedProvider: endpoint.provider,
          expectedSlot: endpoint.secretSlot,
          baseUrl: draftUrl,
          clearPricingProviderId: false,
          updateUiState: updateUiState,
          deferSettingsNotify: deferSettingsNotify,
        );
        unawaited(future);
        return future;
      }
      return null;
    }

    final nextOrigin = _normalizedOrigin(draftUrl);
    if (nextOrigin == null) return null;
    final needsIsolation = _needsCloudIsolation(
      isParser: isParser,
      provider: endpoint.provider,
      origin: nextOrigin,
    );

    if (needsIsolation) {
      final inFlight = isParser
          ? _parserOriginClearInFlight
          : _triageOriginClearInFlight;
      final awaitingUrl = isParser
          ? _awaitingParserOriginCommitUrl
          : _awaitingTriageOriginCommitUrl;
      final inFlightFuture = isParser
          ? _parserApiKeyWriteInFlight
          : _triageApiKeyWriteInFlight;
      if (updateUiState) {
        final hasPendingDebounce = isParser
            ? (_parserKeyDebounce?.isActive ?? false)
            : (_triageKeyDebounce?.isActive ?? false);
        final dirtyCovers =
            (isParser ? _parserApiKeyDirty : _triageApiKeyDirty) &&
            _targetCoversDraftOrigin(
              endpoint: endpoint,
              targetUrl: isParser
                  ? _parserKeyWriteTargetOriginUrl
                  : _triageKeyWriteTargetOriginUrl,
              draftUrl: draftUrl,
            );
        final inFlightKeyCovers =
            inFlightFuture != null &&
            _targetCoversDraftOrigin(
              endpoint: endpoint,
              targetUrl: isParser
                  ? _inFlightParserKeyWriteTargetUrl
                  : _inFlightTriageKeyWriteTargetUrl,
              draftUrl: draftUrl,
            );
        if (dirtyCovers || inFlightKeyCovers) {
          if (isParser) {
            _awaitingParserOriginCommitUrl = draftUrl;
            if (dirtyCovers) {
              _parserKeyWriteTargetOriginUrl = draftUrl;
            }
          } else {
            _awaitingTriageOriginCommitUrl = draftUrl;
            if (dirtyCovers) {
              _triageKeyWriteTargetOriginUrl = draftUrl;
            }
          }
          if (dirtyCovers && !hasPendingDebounce && !inFlightKeyCovers) {
            final retryFuture =
                (isParser
                        ? _commitParserApiKey(_parserApiKeyController.text)
                        : _commitTriageApiKey(_triageApiKeyController.text))
                    .then<void>((_) {}, onError: (Object _) {});
            unawaited(retryFuture);
            return retryFuture;
          }
          return null;
        }
        if (inFlight &&
            inFlightFuture != null &&
            _targetCoversDraftOrigin(
              endpoint: endpoint,
              targetUrl: awaitingUrl,
              draftUrl: draftUrl,
            )) {
          // Secret isolation for this target origin is already in flight;
          // record the latest same-origin path without restarting deletion.
          if (isParser) {
            _awaitingParserOriginCommitUrl = draftUrl;
          } else {
            _awaitingTriageOriginCommitUrl = draftUrl;
          }
          return null;
        }
      }
      if (isParser) {
        _cancelPendingParserEndpointSwitch?.call();
        _cancelPendingParserEndpointSwitch = null;
      } else {
        _cancelPendingTriageEndpointSwitch?.call();
        _cancelPendingTriageEndpointSwitch = null;
      }
      final commitSeq = updateUiState
          ? (isParser ? ++_parserBaseUrlCommitSeq : ++_triageBaseUrlCommitSeq)
          : null;
      if (updateUiState) {
        if (isParser) {
          _awaitingParserOriginCommitUrl = draftUrl;
          _parserOriginClearInFlight = true;
        } else {
          _awaitingTriageOriginCommitUrl = draftUrl;
          _triageOriginClearInFlight = true;
        }
      }
      final clearFuture = _clearApiKeyForIsolation(
        isParser: isParser,
        slotOverride: endpoint.secretSlot,
        targetController: controller,
        updateUiState: updateUiState,
        onCleared: () async {
          var effectiveDraftUrl = draftUrl;
          if (updateUiState &&
              commitSeq != null &&
              commitSeq ==
                  (isParser
                      ? _parserBaseUrlCommitSeq
                      : _triageBaseUrlCommitSeq)) {
            final latestAwaiting = isParser
                ? _awaitingParserOriginCommitUrl
                : _awaitingTriageOriginCommitUrl;
            if (latestAwaiting != null &&
                _targetCoversDraftOrigin(
                  endpoint: endpoint,
                  targetUrl: draftUrl,
                  draftUrl: latestAwaiting,
                )) {
              effectiveDraftUrl = latestAwaiting;
            }
            if (isParser) {
              _awaitingParserOriginCommitUrl = null;
              _parserOriginClearInFlight = false;
              _parserKeyWriteTargetOriginUrl = null;
            } else {
              _awaitingTriageOriginCommitUrl = null;
              _triageOriginClearInFlight = false;
              _triageKeyWriteTargetOriginUrl = null;
            }
          }
          // Runs asynchronously after secret deletion succeeds, so it never
          // notifies listeners synchronously during dispose/didUpdateWidget
          // and never persists the new cloud origin if secret deletion failed.
          await _applyEndpointBaseUrlUpdate(
            controller: controller,
            isParser: isParser,
            expectedProvider: endpoint.provider,
            expectedSlot: endpoint.secretSlot,
            baseUrl: effectiveDraftUrl,
            clearPricingProviderId: true,
            updateUiState: updateUiState,
            deferSettingsNotify: false,
            commitSeq: commitSeq,
            nextProvider: endpoint.provider,
            nextCloudOrigin: nextOrigin,
          );
        },
        onFailed: () {
          if (updateUiState &&
              commitSeq != null &&
              commitSeq ==
                  (isParser
                      ? _parserBaseUrlCommitSeq
                      : _triageBaseUrlCommitSeq)) {
            if (isParser) {
              _parserOriginClearInFlight = false;
            } else {
              _triageOriginClearInFlight = false;
            }
          }
        },
      ).then<void>((_) {}, onError: (Object _) {});
      unawaited(clearFuture);
      return clearFuture;
    }

    final hasPendingBaseUrlWork =
        draftUrl != endpoint.baseUrl ||
        (isParser
            ? (_awaitingParserOriginCommitUrl != null ||
                  _parserOriginClearInFlight ||
                  _parserKeyWriteTargetOriginUrl != null)
            : (_awaitingTriageOriginCommitUrl != null ||
                  _triageOriginClearInFlight ||
                  _triageKeyWriteTargetOriginUrl != null));
    if (updateUiState) {
      _discardAbandonedTargetOriginKey(
        isParser: isParser,
        endpoint: endpoint,
        draftUrl: draftUrl,
      );
      if (hasPendingBaseUrlWork) {
        if (isParser) {
          _cancelPendingParserEndpointSwitch?.call();
          _cancelPendingParserEndpointSwitch = null;
          _parserBaseUrlCommitSeq++;
        } else {
          _cancelPendingTriageEndpointSwitch?.call();
          _cancelPendingTriageEndpointSwitch = null;
          _triageBaseUrlCommitSeq++;
        }
      }
      if (isParser) {
        _lastIsolatedParserCloudOrigin ??= nextOrigin;
        _awaitingParserOriginCommitUrl = null;
        _parserOriginClearInFlight = false;
        _parserKeyWriteTargetOriginUrl = null;
      } else {
        _lastIsolatedTriageCloudOrigin ??= nextOrigin;
        _awaitingTriageOriginCommitUrl = null;
        _triageOriginClearInFlight = false;
        _triageKeyWriteTargetOriginUrl = null;
      }
      if (isParser ? _parserSecretClearFailed : _triageSecretClearFailed) {
        _clearSecretIsolationFailureState(isParser: isParser);
      }
    }
    if (draftUrl != endpoint.baseUrl) {
      if (!updateUiState) {
        if (isParser) {
          _cancelPendingParserEndpointSwitch?.call();
          _cancelPendingParserEndpointSwitch = null;
        } else {
          _cancelPendingTriageEndpointSwitch?.call();
          _cancelPendingTriageEndpointSwitch = null;
        }
      }
      final previousOrigin = _normalizedOrigin(endpoint.baseUrl);
      final future = _applyEndpointBaseUrlUpdate(
        controller: controller,
        isParser: isParser,
        expectedProvider: endpoint.provider,
        expectedSlot: endpoint.secretSlot,
        baseUrl: draftUrl,
        clearPricingProviderId: previousOrigin != nextOrigin,
        updateUiState: updateUiState,
        deferSettingsNotify: deferSettingsNotify,
      );
      unawaited(future);
      return future;
    }
    return null;
  }

  void _onBaseUrlTextChanged({required bool isParser, required String value}) {
    final settings = widget.controller.settings;
    final endpoint = isParser
        ? settings.parserEndpoint
        : settings.triageEndpoint;
    final trimmed = value.trim();
    final candidate = endpoint.copyWith(baseUrl: trimmed);
    final validationError = LlmMetadataParserService.validateEndpointConfig(
      candidate,
    );
    if (validationError != null) {
      if (isParser) {
        _invalidateParserTest();
      } else {
        _invalidateTriageTest();
      }
      setState(() {});
      return;
    }

    final isCloud = !endpoint.provider.isLocal;
    final nextOrigin = isCloud ? _normalizedOrigin(trimmed) : null;
    final focusNode = isParser ? _parserBaseUrlFocus : _triageBaseUrlFocus;
    final needsIsolation = _needsCloudIsolation(
      isParser: isParser,
      provider: endpoint.provider,
      origin: nextOrigin,
    );

    if (focusNode.hasFocus && needsIsolation) {
      // Keep the changed cloud Base URL as a local draft until blur/submit/
      // test/unmount so controller.settings never pairs the new origin with
      // the previous origin's API key.
      if (isParser) {
        _invalidateParserTest();
      } else {
        _invalidateTriageTest();
      }
      setState(() {});
      return;
    }

    if (needsIsolation) {
      _commitBaseUrlDraft(isParser: isParser, updateUiState: true);
      return;
    }

    _discardAbandonedTargetOriginKey(
      isParser: isParser,
      endpoint: endpoint,
      draftUrl: endpoint.provider.isLocal ? null : trimmed,
    );
    if (isParser) {
      _cancelPendingParserEndpointSwitch?.call();
      _cancelPendingParserEndpointSwitch = null;
      _parserBaseUrlCommitSeq++;
      _awaitingParserOriginCommitUrl = null;
      _parserOriginClearInFlight = false;
      _parserKeyWriteTargetOriginUrl = null;
    } else {
      _cancelPendingTriageEndpointSwitch?.call();
      _cancelPendingTriageEndpointSwitch = null;
      _triageBaseUrlCommitSeq++;
      _awaitingTriageOriginCommitUrl = null;
      _triageOriginClearInFlight = false;
      _triageKeyWriteTargetOriginUrl = null;
    }
    final canClearFailure =
        !endpoint.provider.isLocal ||
        !_needsLocalIsolation(isParser: isParser, provider: endpoint.provider);
    if (canClearFailure &&
        (isParser ? _parserSecretClearFailed : _triageSecretClearFailed)) {
      _clearSecretIsolationFailureState(isParser: isParser);
    }
    _handleEndpointChanged(
      isParser: isParser,
      previous: endpoint,
      next: candidate,
    );
  }

  void _onModelIdTextChanged({required bool isParser, required String value}) {
    final settings = widget.controller.settings;
    final endpoint = isParser
        ? settings.parserEndpoint
        : settings.triageEndpoint;
    final trimmed = value.trim();
    if (_validateModelId(endpoint.provider, trimmed) != null) {
      if (isParser) {
        _invalidateParserTest();
      } else {
        _invalidateTriageTest();
      }
      setState(() {});
      return;
    }
    if (trimmed == endpoint.modelId) {
      setState(() {});
      return;
    }
    final updatedEndpoint = endpoint.copyWith(modelId: trimmed);
    final nextSettings =
        (isParser
                ? settings.copyWith(parserEndpoint: updatedEndpoint)
                : settings.copyWith(triageEndpoint: updatedEndpoint))
            .sanitized();
    if (isParser) {
      _invalidateParserTest();
    } else {
      _invalidateTriageTest();
    }
    _lastSyncedSettings = nextSettings;
    unawaited(widget.controller.updateSettings(nextSettings));
  }

  void _onProviderSelected({
    required bool isParser,
    required LlmProviderType provider,
  }) {
    final currentEndpoint = isParser
        ? widget.controller.settings.parserEndpoint
        : widget.controller.settings.triageEndpoint;
    if (provider == currentEndpoint.provider) {
      if (isParser) {
        _cancelPendingParserEndpointSwitch?.call();
        _cancelPendingParserEndpointSwitch = null;
      } else {
        _cancelPendingTriageEndpointSwitch?.call();
        _cancelPendingTriageEndpointSwitch = null;
      }
      return;
    }
    _handleEndpointChanged(
      isParser: isParser,
      previous: currentEndpoint,
      next: currentEndpoint.copyWith(
        provider: provider,
        baseUrl: provider.defaultBaseUrl,
        modelId: provider.defaultModelId,
        clearPricingProviderId: true,
      ),
    );
  }

  void _handleEndpointChanged({
    required bool isParser,
    required LlmEndpointConfig previous,
    required LlmEndpointConfig next,
  }) {
    final controller = widget.controller;
    final providerChanged = previous.provider != next.provider;
    final previousOrigin = previous.provider.isLocal
        ? null
        : _normalizedOrigin(previous.baseUrl);
    final nextOrigin = next.provider.isLocal
        ? null
        : _normalizedOrigin(next.baseUrl);
    final originChanged =
        !next.provider.isLocal && previousOrigin != nextOrigin;
    final needsIsolation =
        providerChanged ||
        (next.provider.isLocal
            ? _needsLocalIsolation(isParser: isParser, provider: next.provider)
            : _needsCloudIsolation(
                isParser: isParser,
                provider: next.provider,
                origin: nextOrigin,
              ));

    final effectiveNext = (providerChanged || originChanged || needsIsolation)
        ? next.copyWith(clearPricingProviderId: true)
        : next;

    Future<void> applyEndpointChange({required bool allowDetached}) async {
      if (controller.isDisposed) return;
      final isCurrentWidget =
          mounted && identical(controller, widget.controller);
      if (!isCurrentWidget && !allowDetached) {
        return;
      }
      final latestSettings = controller.settings;
      if (isCurrentWidget) {
        if (isParser) {
          _lastIsolatedParserProvider = effectiveNext.provider;
          _lastIsolatedParserCloudOrigin = effectiveNext.provider.isLocal
              ? null
              : nextOrigin;
          _awaitingParserOriginCommitUrl = null;
          _parserOriginClearInFlight = false;
          _parserKeyWriteTargetOriginUrl = null;
        } else {
          _lastIsolatedTriageProvider = effectiveNext.provider;
          _lastIsolatedTriageCloudOrigin = effectiveNext.provider.isLocal
              ? null
              : nextOrigin;
          _awaitingTriageOriginCommitUrl = null;
          _triageOriginClearInFlight = false;
          _triageKeyWriteTargetOriginUrl = null;
        }

        if (providerChanged) {
          if (isParser) {
            if (_parserBaseUrlController.text != effectiveNext.baseUrl) {
              _parserBaseUrlController.text = effectiveNext.baseUrl;
            }
            if (_parserModelIdController.text != effectiveNext.modelId) {
              _parserModelIdController.text = effectiveNext.modelId;
            }
          } else {
            if (_triageBaseUrlController.text != effectiveNext.baseUrl) {
              _triageBaseUrlController.text = effectiveNext.baseUrl;
            }
            if (_triageModelIdController.text != effectiveNext.modelId) {
              _triageModelIdController.text = effectiveNext.modelId;
            }
          }
        }
      }

      if (isParser) {
        if (isCurrentWidget) {
          _invalidateParserTest();
        }
        final nextSettings = latestSettings
            .copyWith(parserEndpoint: effectiveNext)
            .sanitized();
        if (isCurrentWidget) {
          _lastSyncedSettings = nextSettings;
        }
        await controller.updateSettings(nextSettings);
      } else {
        if (isCurrentWidget) {
          _invalidateTriageTest();
        }
        final nextSettings = latestSettings
            .copyWith(triageEndpoint: effectiveNext)
            .sanitized();
        if (isCurrentWidget) {
          _lastSyncedSettings = nextSettings;
        }
        await controller.updateSettings(nextSettings);
      }
    }

    if (needsIsolation) {
      if (isParser) {
        _cancelPendingParserEndpointSwitch?.call();
        _cancelPendingParserEndpointSwitch = null;
        _parserBaseUrlCommitSeq++;
        _awaitingParserOriginCommitUrl = null;
        _parserOriginClearInFlight = false;
        _parserKeyWriteTargetOriginUrl = null;
        if (providerChanged) {
          if (_parserBaseUrlController.text != previous.baseUrl) {
            _parserBaseUrlController.text = previous.baseUrl;
          }
          if (_parserBaseUrlFocus.hasFocus) {
            _parserBaseUrlFocus.unfocus();
          }
        }
      } else {
        _cancelPendingTriageEndpointSwitch?.call();
        _cancelPendingTriageEndpointSwitch = null;
        _triageBaseUrlCommitSeq++;
        _awaitingTriageOriginCommitUrl = null;
        _triageOriginClearInFlight = false;
        _triageKeyWriteTargetOriginUrl = null;
        if (providerChanged) {
          if (_triageBaseUrlController.text != previous.baseUrl) {
            _triageBaseUrlController.text = previous.baseUrl;
          }
          if (_triageBaseUrlFocus.hasFocus) {
            _triageBaseUrlFocus.unfocus();
          }
        }
      }
      var cancelled = false;
      void cancelSwitch() => cancelled = true;
      if (isParser) {
        _cancelPendingParserEndpointSwitch = cancelSwitch;
      } else {
        _cancelPendingTriageEndpointSwitch = cancelSwitch;
      }
      void clearCancelHandle() {
        if (isParser) {
          if (identical(_cancelPendingParserEndpointSwitch, cancelSwitch)) {
            _cancelPendingParserEndpointSwitch = null;
          }
        } else {
          if (identical(_cancelPendingTriageEndpointSwitch, cancelSwitch)) {
            _cancelPendingTriageEndpointSwitch = null;
          }
        }
      }

      _clearApiKeyForIsolation(
        isParser: isParser,
        slotOverride: previous.secretSlot,
        targetController: controller,
        onCleared: () async {
          clearCancelHandle();
          if (cancelled || controller.isDisposed) return;
          final currentEndpoint = isParser
              ? controller.settings.parserEndpoint
              : controller.settings.triageEndpoint;
          if (currentEndpoint.provider != previous.provider ||
              currentEndpoint.secretSlot != previous.secretSlot) {
            return;
          }
          await applyEndpointChange(allowDetached: true);
        },
        onFailed: clearCancelHandle,
      );
      return;
    }

    _discardAbandonedTargetOriginKey(
      isParser: isParser,
      endpoint: next,
      draftUrl: next.provider.isLocal ? null : next.baseUrl,
    );
    if (isParser) {
      _cancelPendingParserEndpointSwitch?.call();
      _cancelPendingParserEndpointSwitch = null;
      _parserBaseUrlCommitSeq++;
    } else {
      _cancelPendingTriageEndpointSwitch?.call();
      _cancelPendingTriageEndpointSwitch = null;
      _triageBaseUrlCommitSeq++;
    }
    unawaited(applyEndpointChange(allowDetached: false));
  }

  static TextInputFormatter _nonNegativeDecimalFormatter() {
    final pattern = RegExp(r'^\d*\.?\d*$');
    return TextInputFormatter.withFunction((oldValue, newValue) {
      if (newValue.text.isEmpty || pattern.hasMatch(newValue.text)) {
        return newValue;
      }
      return oldValue;
    });
  }

  static String? _validateManualRatioText(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final parsed = double.tryParse(trimmed);
    if (parsed == null || !parsed.isFinite) {
      return 'Enter a valid decimal between 0.00 and 1.00.';
    }
    if (parsed < 0.0 || parsed > 1.0) {
      return 'Must be between 0.00 and 1.00.';
    }
    return null;
  }

  static String? _validateManualThresholdText(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final parsed = double.tryParse(trimmed);
    if (parsed == null || !parsed.isFinite) {
      return 'Enter 0.00 to disable triage, or a decimal between 0.50 and 0.90.';
    }
    if (parsed == 0.0) return null;
    if (parsed < ModelCostRegistry.minBypassThreshold ||
        parsed > ModelCostRegistry.maxBypassThreshold) {
      return 'Enter 0.00 to disable triage, or a value between 0.50 and 0.90.';
    }
    return null;
  }

  static String? _validateMaxTotalCallsText(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return 'Enter a whole number between ${AiAssistantSettings.minMaxTotalCalls} and ${AiAssistantSettings.maxMaxTotalCalls}.';
    }
    final parsed = int.tryParse(trimmed);
    if (parsed == null) {
      return 'Enter a whole number between ${AiAssistantSettings.minMaxTotalCalls} and ${AiAssistantSettings.maxMaxTotalCalls}.';
    }
    if (parsed < AiAssistantSettings.minMaxTotalCalls ||
        parsed > AiAssistantSettings.maxMaxTotalCalls) {
      return 'Must be between ${AiAssistantSettings.minMaxTotalCalls} and ${AiAssistantSettings.maxMaxTotalCalls}.';
    }
    return null;
  }

  static String? _validateMaxEstimatedUsdText(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return 'Enter a valid USD amount between 0.01 and 1000.00.';
    }
    final parsed = double.tryParse(trimmed);
    if (parsed == null || !parsed.isFinite) {
      return 'Enter a valid USD amount between 0.01 and 1000.00.';
    }
    if (parsed < AiAssistantSettings.minMaxEstimatedUsd ||
        parsed > AiAssistantSettings.maxMaxEstimatedUsd) {
      return 'Must be between 0.01 and 1000.00.';
    }
    return null;
  }

  void _invalidateParserTest() {
    _parserTestSeq++;
    if (_testingParser || _parserTestResult != null) {
      setState(() {
        _testingParser = false;
        _parserTestResult = null;
      });
    }
  }

  void _invalidateTriageTest() {
    _triageTestSeq++;
    if (_testingTriage || _triageTestResult != null) {
      setState(() {
        _testingTriage = false;
        _triageTestResult = null;
      });
    }
  }

  void _scheduleParserApiKeySave(String value) {
    if (widget.controller.settings.parserEndpoint.provider.isLocal) {
      _parserKeyDebounce?.cancel();
      _parserKeyDebounce = null;
      _parserApiKeyDirty = false;
      _parserKeyWriteTargetOriginUrl = null;
      _parserApiKeyController.clear();
      return;
    }
    _cancelPendingParserEndpointSwitch?.call();
    _cancelPendingParserEndpointSwitch = null;
    _parserApiKeyInputEpoch++;
    _parserApiKeyDirty = true;
    _parserNeedsHydrationOnBlur = false;
    _parserKeyWriteTargetOriginUrl = _awaitingParserOriginCommitUrl;
    _invalidateParserTest();
    _parserKeyDebounce?.cancel();
    _parserKeyDebounce = Timer(_apiKeySaveDebounce, () {
      _parserKeyDebounce = null;
      if (!mounted) return;
      unawaited(_commitParserApiKey(_parserApiKeyController.text));
    });
  }

  void _scheduleTriageApiKeySave(String value) {
    if (widget.controller.settings.triageEndpoint.provider.isLocal) {
      _triageKeyDebounce?.cancel();
      _triageKeyDebounce = null;
      _triageApiKeyDirty = false;
      _triageKeyWriteTargetOriginUrl = null;
      _triageApiKeyController.clear();
      return;
    }
    _cancelPendingTriageEndpointSwitch?.call();
    _cancelPendingTriageEndpointSwitch = null;
    _triageApiKeyInputEpoch++;
    _triageApiKeyDirty = true;
    _triageNeedsHydrationOnBlur = false;
    _triageKeyWriteTargetOriginUrl = _awaitingTriageOriginCommitUrl;
    _invalidateTriageTest();
    _triageKeyDebounce?.cancel();
    _triageKeyDebounce = Timer(_apiKeySaveDebounce, () {
      _triageKeyDebounce = null;
      if (!mounted) return;
      unawaited(_commitTriageApiKey(_triageApiKeyController.text));
    });
  }

  Future<bool> _commitParserApiKey(String value) {
    final controller = widget.controller;
    if (controller.settings.parserEndpoint.provider.isLocal) {
      _parserKeyDebounce?.cancel();
      _parserKeyDebounce = null;
      _parserApiKeyDirty = false;
      _parserKeyWriteTargetOriginUrl = null;
      _parserApiKeyController.clear();
      return Future<bool>.value(true);
    }
    _cancelPendingParserEndpointSwitch?.call();
    _cancelPendingParserEndpointSwitch = null;
    final slot = _parserSecretSlot(controller);
    final startEndpoint = controller.settings.parserEndpoint;
    final expectedProvider = startEndpoint.provider;
    final expectedOrigin = expectedProvider.isLocal
        ? null
        : _normalizedOrigin(startEndpoint.baseUrl);
    final targetOriginUrl = _parserKeyWriteTargetOriginUrl;
    final writeTargetOrigin = expectedProvider.isLocal
        ? null
        : _normalizedOrigin(targetOriginUrl ?? startEndpoint.baseUrl);
    final dispatchInputEpoch = _parserApiKeyInputEpoch;
    final dispatchCommitSeq = _parserBaseUrlCommitSeq;
    final seq = ++_parserApiKeyWriteSeq;
    _parserKeyDebounce?.cancel();
    _parserKeyDebounce = null;
    _parserApiKeyDirty = false;
    _parserKeyWriteTargetOriginUrl = null;
    late final Future<bool> writeFuture;
    writeFuture = () async {
      final saved = await _writeApiKeySafely(
        controller,
        slot,
        value,
        isParser: true,
        updateUiState: true,
        writeSeq: seq,
      );
      final isCurrentWidget =
          mounted && identical(controller, widget.controller);
      if (!saved) {
        if (isCurrentWidget &&
            seq == _parserApiKeyWriteSeq &&
            dispatchInputEpoch == _parserApiKeyInputEpoch &&
            _parserApiKeyController.text == value) {
          _parserApiKeyDirty = true;
          if (targetOriginUrl != null &&
              dispatchCommitSeq == _parserBaseUrlCommitSeq) {
            final awaiting = _awaitingParserOriginCommitUrl;
            _parserKeyWriteTargetOriginUrl =
                (awaiting != null &&
                    _targetCoversDraftOrigin(
                      endpoint: controller.settings.parserEndpoint,
                      targetUrl: targetOriginUrl,
                      draftUrl: awaiting,
                    ))
                ? awaiting
                : targetOriginUrl;
          }
        }
        return false;
      }
      if (isCurrentWidget) {
        final latestEndpoint = controller.settings.parserEndpoint;
        if (latestEndpoint.secretSlot == slot) {
          if (targetOriginUrl != null) {
            if (writeTargetOrigin != null) {
              _lastIsolatedParserProvider = expectedProvider;
              _lastIsolatedParserCloudOrigin = writeTargetOrigin;
            }
          } else {
            _lastIsolatedParserProvider = expectedProvider;
            _lastIsolatedParserCloudOrigin = expectedOrigin;
          }
          if (!_wasControllerLoaded) {
            if (value.trim().isNotEmpty) {
              _hasPreLoadParserKeyWrite = true;
              _preLoadParserKeyWriteProvider = expectedProvider;
              _preLoadParserKeyWriteOrigin = expectedProvider.isLocal
                  ? null
                  : (targetOriginUrl != null
                        ? _normalizedOrigin(targetOriginUrl)
                        : expectedOrigin);
            } else if (seq == _parserApiKeyWriteSeq) {
              _hasPreLoadParserKeyWrite = false;
              _preLoadParserKeyWriteProvider = null;
              _preLoadParserKeyWriteOrigin = null;
            }
          }
        }
      }
      if (targetOriginUrl != null &&
          isCurrentWidget &&
          dispatchCommitSeq == _parserBaseUrlCommitSeq) {
        await _commitExplicitTargetOriginAfterKeyWrite(
          isParser: true,
          controller: controller,
          targetUrl: targetOriginUrl,
          expectedProvider: expectedProvider,
          expectedSlot: slot,
          updateUiState: true,
        );
      }
      if (!mounted ||
          !identical(controller, widget.controller) ||
          seq != _parserApiKeyWriteSeq ||
          _parserApiKeyController.text != value) {
        return true;
      }
      var usingEnv = false;
      if (value.trim().isEmpty &&
          !controller.settings.parserEndpoint.provider.isLocal) {
        try {
          final effective = await controller.readApiKey(
            slot,
            includeEnvFallback: true,
          );
          usingEnv = effective != null && effective.isNotEmpty;
        } catch (_) {
          usingEnv = false;
        }
        if (!mounted ||
            !identical(controller, widget.controller) ||
            seq != _parserApiKeyWriteSeq ||
            _parserApiKeyController.text != value) {
          return true;
        }
      }
      if (_parserUsingEnvKey != usingEnv) {
        setState(() => _parserUsingEnvKey = usingEnv);
      }
      return true;
    }();
    _parserApiKeyWriteInFlight = writeFuture;
    _inFlightParserKeyWriteTargetUrl = targetOriginUrl;
    _inFlightParserKeyWriteProvider = expectedProvider;
    _inFlightParserKeyWriteOrigin = writeTargetOrigin;
    writeFuture.whenComplete(() {
      if (identical(_parserApiKeyWriteInFlight, writeFuture)) {
        _parserApiKeyWriteInFlight = null;
        _inFlightParserKeyWriteTargetUrl = null;
        _inFlightParserKeyWriteProvider = null;
        _inFlightParserKeyWriteOrigin = null;
      }
    });
    return writeFuture;
  }

  Future<bool> _commitTriageApiKey(String value) {
    final controller = widget.controller;
    if (controller.settings.triageEndpoint.provider.isLocal) {
      _triageKeyDebounce?.cancel();
      _triageKeyDebounce = null;
      _triageApiKeyDirty = false;
      _triageKeyWriteTargetOriginUrl = null;
      _triageApiKeyController.clear();
      return Future<bool>.value(true);
    }
    _cancelPendingTriageEndpointSwitch?.call();
    _cancelPendingTriageEndpointSwitch = null;
    final slot = _triageSecretSlot(controller);
    final startEndpoint = controller.settings.triageEndpoint;
    final expectedProvider = startEndpoint.provider;
    final expectedOrigin = expectedProvider.isLocal
        ? null
        : _normalizedOrigin(startEndpoint.baseUrl);
    final targetOriginUrl = _triageKeyWriteTargetOriginUrl;
    final writeTargetOrigin = expectedProvider.isLocal
        ? null
        : _normalizedOrigin(targetOriginUrl ?? startEndpoint.baseUrl);
    final dispatchInputEpoch = _triageApiKeyInputEpoch;
    final dispatchCommitSeq = _triageBaseUrlCommitSeq;
    final seq = ++_triageApiKeyWriteSeq;
    _triageKeyDebounce?.cancel();
    _triageKeyDebounce = null;
    _triageApiKeyDirty = false;
    _triageKeyWriteTargetOriginUrl = null;
    late final Future<bool> writeFuture;
    writeFuture = () async {
      final saved = await _writeApiKeySafely(
        controller,
        slot,
        value,
        isParser: false,
        updateUiState: true,
        writeSeq: seq,
      );
      final isCurrentWidget =
          mounted && identical(controller, widget.controller);
      if (!saved) {
        if (isCurrentWidget &&
            seq == _triageApiKeyWriteSeq &&
            dispatchInputEpoch == _triageApiKeyInputEpoch &&
            _triageApiKeyController.text == value) {
          _triageApiKeyDirty = true;
          if (targetOriginUrl != null &&
              dispatchCommitSeq == _triageBaseUrlCommitSeq) {
            final awaiting = _awaitingTriageOriginCommitUrl;
            _triageKeyWriteTargetOriginUrl =
                (awaiting != null &&
                    _targetCoversDraftOrigin(
                      endpoint: controller.settings.triageEndpoint,
                      targetUrl: targetOriginUrl,
                      draftUrl: awaiting,
                    ))
                ? awaiting
                : targetOriginUrl;
          }
        }
        return false;
      }
      if (isCurrentWidget) {
        final latestEndpoint = controller.settings.triageEndpoint;
        if (latestEndpoint.secretSlot == slot) {
          if (targetOriginUrl != null) {
            if (writeTargetOrigin != null) {
              _lastIsolatedTriageProvider = expectedProvider;
              _lastIsolatedTriageCloudOrigin = writeTargetOrigin;
            }
          } else {
            _lastIsolatedTriageProvider = expectedProvider;
            _lastIsolatedTriageCloudOrigin = expectedOrigin;
          }
          if (!_wasControllerLoaded) {
            if (value.trim().isNotEmpty) {
              _hasPreLoadTriageKeyWrite = true;
              _preLoadTriageKeyWriteProvider = expectedProvider;
              _preLoadTriageKeyWriteOrigin = expectedProvider.isLocal
                  ? null
                  : (targetOriginUrl != null
                        ? _normalizedOrigin(targetOriginUrl)
                        : expectedOrigin);
            } else if (seq == _triageApiKeyWriteSeq) {
              _hasPreLoadTriageKeyWrite = false;
              _preLoadTriageKeyWriteProvider = null;
              _preLoadTriageKeyWriteOrigin = null;
            }
          }
        }
      }
      if (targetOriginUrl != null &&
          isCurrentWidget &&
          dispatchCommitSeq == _triageBaseUrlCommitSeq) {
        await _commitExplicitTargetOriginAfterKeyWrite(
          isParser: false,
          controller: controller,
          targetUrl: targetOriginUrl,
          expectedProvider: expectedProvider,
          expectedSlot: slot,
          updateUiState: true,
        );
      }
      if (!mounted ||
          !identical(controller, widget.controller) ||
          seq != _triageApiKeyWriteSeq ||
          _triageApiKeyController.text != value) {
        return true;
      }
      var usingEnv = false;
      if (value.trim().isEmpty &&
          !controller.settings.triageEndpoint.provider.isLocal) {
        try {
          final effective = await controller.readApiKey(
            slot,
            includeEnvFallback: true,
          );
          usingEnv = effective != null && effective.isNotEmpty;
        } catch (_) {
          usingEnv = false;
        }
        if (!mounted ||
            !identical(controller, widget.controller) ||
            seq != _triageApiKeyWriteSeq ||
            _triageApiKeyController.text != value) {
          return true;
        }
      }
      if (_triageUsingEnvKey != usingEnv) {
        setState(() => _triageUsingEnvKey = usingEnv);
      }
      return true;
    }();
    _triageApiKeyWriteInFlight = writeFuture;
    _inFlightTriageKeyWriteTargetUrl = targetOriginUrl;
    _inFlightTriageKeyWriteProvider = expectedProvider;
    _inFlightTriageKeyWriteOrigin = writeTargetOrigin;
    writeFuture.whenComplete(() {
      if (identical(_triageApiKeyWriteInFlight, writeFuture)) {
        _triageApiKeyWriteInFlight = null;
        _inFlightTriageKeyWriteTargetUrl = null;
        _inFlightTriageKeyWriteProvider = null;
        _inFlightTriageKeyWriteOrigin = null;
      }
    });
    return writeFuture;
  }

  Future<void> _hydrateApiKeys() async {
    final seq = ++_hydrateApiKeysSeq;
    final startParserSeq = _parserApiKeyWriteSeq;
    final startTriageSeq = _triageApiKeyWriteSeq;
    final controller = widget.controller;
    bool isStale() =>
        !mounted ||
        seq != _hydrateApiKeysSeq ||
        !identical(controller, widget.controller);

    final parserSlot = _parserSecretSlot(controller);
    final triageSlot = _triageSecretSlot(controller);
    final parserIsLocal = controller.settings.parserEndpoint.provider.isLocal;
    final triageIsLocal = controller.settings.triageEndpoint.provider.isLocal;

    final skipParserAtStart = _parserApiKeyWriteInFlight != null;
    final skipTriageAtStart = _triageApiKeyWriteInFlight != null;

    // Only hydrate persisted keys into the text field — NEVER populate the
    // input with LYRA_LLM_API_KEY so an env-var secret cannot leak to disk,
    // and never read SecretStore for local endpoints (which never use API keys).
    String? persistedParserKey;
    String? effectiveParserKey;
    String? parserError;
    if (!skipParserAtStart && !parserIsLocal) {
      try {
        persistedParserKey = await controller.readApiKey(
          parserSlot,
          includeEnvFallback: false,
        );
        if (isStale()) return;
        effectiveParserKey =
            persistedParserKey ??
            await controller.readApiKey(parserSlot, includeEnvFallback: true);
        if (isStale()) return;
      } catch (_) {
        parserError =
            'Unable to read Parser API key from secure credential storage. Check file permissions or storage integrity.';
      }
    }

    String? persistedTriageKey;
    String? effectiveTriageKey;
    String? triageError;
    if (!skipTriageAtStart && !triageIsLocal) {
      try {
        persistedTriageKey = await controller.readApiKey(
          triageSlot,
          includeEnvFallback: false,
        );
        if (isStale()) return;
        effectiveTriageKey =
            persistedTriageKey ??
            await controller.readApiKey(triageSlot, includeEnvFallback: true);
        if (isStale()) return;
      } catch (_) {
        triageError =
            'Unable to read Triage API key from secure credential storage. Check file permissions or storage integrity.';
      }
    }

    if (isStale()) return;
    final applyParser =
        !skipParserAtStart &&
        startParserSeq == _parserApiKeyWriteSeq &&
        !_parserApiKeyDirty &&
        _parserApiKeyWriteInFlight == null;
    final applyTriage =
        !skipTriageAtStart &&
        startTriageSeq == _triageApiKeyWriteSeq &&
        !_triageApiKeyDirty &&
        _triageApiKeyWriteInFlight == null;
    if (!applyParser && !applyTriage) return;

    if (applyParser && parserError == null && !_parserApiKeyDirty) {
      if (!_parserApiKeyFocus.hasFocus) {
        _parserApiKeyController.text = persistedParserKey ?? '';
        _parserNeedsHydrationOnBlur = false;
      } else {
        _parserNeedsHydrationOnBlur = true;
      }
    }
    if (applyTriage && triageError == null && !_triageApiKeyDirty) {
      if (!_triageApiKeyFocus.hasFocus) {
        _triageApiKeyController.text = persistedTriageKey ?? '';
        _triageNeedsHydrationOnBlur = false;
      } else {
        _triageNeedsHydrationOnBlur = true;
      }
    }
    setState(() {
      if (applyParser) {
        _parserSecretError =
            parserError ??
            (_parserSecretClearFailed ? _parserSecretError : null);
        _parserUsingEnvKey =
            !parserIsLocal &&
            parserError == null &&
            persistedParserKey == null &&
            effectiveParserKey != null &&
            effectiveParserKey.isNotEmpty;
      }
      if (applyTriage) {
        _triageSecretError =
            triageError ??
            (_triageSecretClearFailed ? _triageSecretError : null);
        _triageUsingEnvKey =
            !triageIsLocal &&
            triageError == null &&
            persistedTriageKey == null &&
            effectiveTriageKey != null &&
            effectiveTriageKey.isNotEmpty;
      }
    });
  }

  void _syncControllersFromSettings({
    bool forceAll = false,
    bool forceParserEndpoint = false,
    bool forceTriageEndpoint = false,
  }) {
    final s = widget.controller.settings;
    if ((forceAll ||
            forceParserEndpoint ||
            (!_parserBaseUrlFocus.hasFocus &&
                _awaitingParserOriginCommitUrl == null &&
                !_parserSecretClearFailed)) &&
        _parserBaseUrlController.text != s.parserEndpoint.baseUrl) {
      _parserBaseUrlController.text = s.parserEndpoint.baseUrl;
    }
    if ((forceAll || forceParserEndpoint || !_parserModelIdFocus.hasFocus) &&
        _parserModelIdController.text != s.parserEndpoint.modelId) {
      _parserModelIdController.text = s.parserEndpoint.modelId;
    }
    if ((forceAll ||
            forceTriageEndpoint ||
            (!_triageBaseUrlFocus.hasFocus &&
                _awaitingTriageOriginCommitUrl == null &&
                !_triageSecretClearFailed)) &&
        _triageBaseUrlController.text != s.triageEndpoint.baseUrl) {
      _triageBaseUrlController.text = s.triageEndpoint.baseUrl;
    }
    if ((forceAll || forceTriageEndpoint || !_triageModelIdFocus.hasFocus) &&
        _triageModelIdController.text != s.triageEndpoint.modelId) {
      _triageModelIdController.text = s.triageEndpoint.modelId;
    }
    final expectedRatio = s.manualCostRatioOverride != null
        ? _formatEditableDecimal(s.manualCostRatioOverride!)
        : '';
    if ((forceAll || !_manualRatioFocus.hasFocus) &&
        _manualRatioController.text != expectedRatio) {
      _manualRatioController.text = expectedRatio;
    }
    final expectedThreshold = s.manualBypassThresholdOverride != null
        ? _formatEditableDecimal(s.manualBypassThresholdOverride!)
        : '';
    if ((forceAll || !_manualThresholdFocus.hasFocus) &&
        _manualThresholdController.text != expectedThreshold) {
      _manualThresholdController.text = expectedThreshold;
    }
    final expectedMaxCalls = '${s.maxTotalCalls}';
    if ((forceAll || !_maxTotalCallsFocus.hasFocus) &&
        _maxTotalCallsController.text != expectedMaxCalls) {
      _maxTotalCallsController.text = expectedMaxCalls;
    }
    final expectedMaxUsd = _formatEditableDecimal(s.maxEstimatedUsd);
    if ((forceAll || !_maxEstimatedUsdFocus.hasFocus) &&
        _maxEstimatedUsdController.text != expectedMaxUsd) {
      _maxEstimatedUsdController.text = expectedMaxUsd;
    }
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final s = widget.controller.settings;
    final prev = _lastSyncedSettings;
    final justLoaded = !_wasControllerLoaded && widget.controller.isLoaded;
    final parserProviderChanged =
        s.parserEndpoint.provider != prev.parserEndpoint.provider;
    final triageProviderChanged =
        s.triageEndpoint.provider != prev.triageEndpoint.provider;
    final parserEndpointChanged = s.parserEndpoint != prev.parserEndpoint;
    final triageEndpointChanged = s.triageEndpoint != prev.triageEndpoint;

    _lastSyncedSettings = s;
    _wasControllerLoaded = widget.controller.isLoaded;

    if (justLoaded || parserEndpointChanged || !s.enabled) {
      _parserTestSeq++;
      _testingParser = false;
      _parserTestResult = null;
    }
    if (justLoaded || triageEndpointChanged || !s.enabled || !s.triageEnabled) {
      _triageTestSeq++;
      _testingTriage = false;
      _triageTestResult = null;
    }

    var parserSlotChanged = false;
    var triageSlotChanged = false;
    var parserOriginChanged = false;
    var triageOriginChanged = false;
    var parserOriginReverted = false;
    var triageOriginReverted = false;

    final controller = widget.controller;
    parserSlotChanged =
        s.parserEndpoint.secretSlot != prev.parserEndpoint.secretSlot;
    triageSlotChanged =
        s.triageEndpoint.secretSlot != prev.triageEndpoint.secretSlot;
    if (!justLoaded) {
      var shouldRehydrateKeys = false;

      if (parserSlotChanged) {
        // Endpoint moved to a separate secret slot; preserve the previous slot,
        // clear/unfocus the input immediately so the previous slot's key cannot
        // contaminate the new slot, and hydrate the new slot.
        _cancelPendingParserEndpointSwitch?.call();
        _cancelPendingParserEndpointSwitch = null;
        _parserBaseUrlCommitSeq++;
        _awaitingParserOriginCommitUrl = null;
        _parserOriginClearInFlight = false;
        _parserKeyWriteTargetOriginUrl = null;
        _parserKeyDebounce?.cancel();
        _parserKeyDebounce = null;
        _parserApiKeyDirty = false;
        _parserNeedsHydrationOnBlur = false;
        _parserSecretClearFailed = false;
        _parserSecretError = null;
        _parserUsingEnvKey = false;
        _obscureParserKey = true;
        _parserApiKeyWriteSeq++;
        _parserApiKeyWriteInFlight = null;
        _inFlightParserKeyWriteTargetUrl = null;
        _inFlightParserKeyWriteProvider = null;
        _inFlightParserKeyWriteOrigin = null;
        _hasPreLoadParserKeyWrite = false;
        _preLoadParserKeyWriteProvider = null;
        _preLoadParserKeyWriteOrigin = null;
        if (_parserApiKeyFocus.hasFocus) {
          _parserApiKeyFocus.unfocus();
        }
        _parserApiKeyController.clear();
        _lastIsolatedParserProvider = s.parserEndpoint.provider;
        _lastIsolatedParserCloudOrigin = s.parserEndpoint.provider.isLocal
            ? null
            : _normalizedOrigin(s.parserEndpoint.baseUrl);
        shouldRehydrateKeys = true;
      } else if (s.parserEndpoint.provider.isLocal) {
        if (parserProviderChanged || parserEndpointChanged) {
          final targetProvider = s.parserEndpoint.provider;
          final needsIsolation = _needsLocalIsolation(
            isParser: true,
            provider: targetProvider,
          );
          if (needsIsolation) {
            _cancelPendingParserEndpointSwitch?.call();
            _cancelPendingParserEndpointSwitch = null;
            final commitSeq = ++_parserBaseUrlCommitSeq;
            _awaitingParserOriginCommitUrl = null;
            _parserOriginClearInFlight = false;
            _parserKeyWriteTargetOriginUrl = null;
            _clearApiKeyForIsolation(
              isParser: true,
              slotOverride: prev.parserEndpoint.secretSlot,
              targetController: controller,
              onCleared: () {
                if (!mounted ||
                    !identical(controller, widget.controller) ||
                    commitSeq != _parserBaseUrlCommitSeq) {
                  return;
                }
                _lastIsolatedParserProvider = targetProvider;
                _lastIsolatedParserCloudOrigin = null;
              },
            );
          } else if (!needsIsolation) {
            _cancelPendingParserEndpointSwitch?.call();
            _cancelPendingParserEndpointSwitch = null;
            _parserBaseUrlCommitSeq++;
            _awaitingParserOriginCommitUrl = null;
            _parserOriginClearInFlight = false;
            _parserKeyWriteTargetOriginUrl = null;
            _lastIsolatedParserCloudOrigin = null;
            if (_parserSecretClearFailed) {
              _parserSecretClearFailed = false;
              _parserSecretError = null;
            }
            if (parserProviderChanged) {
              _parserKeyDebounce?.cancel();
              _parserKeyDebounce = null;
              _parserApiKeyDirty = false;
              _parserNeedsHydrationOnBlur = false;
              if (_parserApiKeyFocus.hasFocus) {
                _parserApiKeyFocus.unfocus();
              }
              _parserApiKeyController.clear();
              shouldRehydrateKeys = true;
            }
          }
        }
      } else if (parserProviderChanged) {
        final targetProvider = s.parserEndpoint.provider;
        final targetOrigin = _normalizedOrigin(s.parserEndpoint.baseUrl);
        final needsIsolation = _needsCloudIsolation(
          isParser: true,
          provider: targetProvider,
          origin: targetOrigin,
        );
        _cancelPendingParserEndpointSwitch?.call();
        _cancelPendingParserEndpointSwitch = null;
        if (needsIsolation) {
          final commitSeq = ++_parserBaseUrlCommitSeq;
          _awaitingParserOriginCommitUrl = null;
          _parserOriginClearInFlight = false;
          _parserKeyWriteTargetOriginUrl = null;
          _clearApiKeyForIsolation(
            isParser: true,
            slotOverride: prev.parserEndpoint.secretSlot,
            targetController: controller,
            onCleared: () {
              if (!mounted ||
                  !identical(controller, widget.controller) ||
                  commitSeq != _parserBaseUrlCommitSeq) {
                return;
              }
              _lastIsolatedParserProvider = targetProvider;
              _lastIsolatedParserCloudOrigin = targetOrigin;
            },
          );
        } else {
          _parserBaseUrlCommitSeq++;
          _awaitingParserOriginCommitUrl = null;
          _parserOriginClearInFlight = false;
          _parserKeyWriteTargetOriginUrl = null;
          _parserKeyDebounce?.cancel();
          _parserKeyDebounce = null;
          _parserApiKeyDirty = false;
          _parserNeedsHydrationOnBlur = false;
          if (_parserApiKeyFocus.hasFocus) {
            _parserApiKeyFocus.unfocus();
          }
          _parserApiKeyController.clear();
          _parserSecretClearFailed = false;
          _parserSecretError = null;
          shouldRehydrateKeys = true;
        }
      } else if (parserEndpointChanged) {
        final origin = _normalizedOrigin(s.parserEndpoint.baseUrl);
        final prevOrigin = _normalizedOrigin(prev.parserEndpoint.baseUrl);
        final originChangedFromPrev = origin != prevOrigin;
        parserOriginChanged = _needsCloudIsolation(
          isParser: true,
          provider: s.parserEndpoint.provider,
          origin: origin,
        );
        if (parserOriginChanged) {
          _cancelPendingParserEndpointSwitch?.call();
          _cancelPendingParserEndpointSwitch = null;
          final commitSeq = ++_parserBaseUrlCommitSeq;
          final targetProvider = s.parserEndpoint.provider;
          _awaitingParserOriginCommitUrl = null;
          _parserOriginClearInFlight = false;
          _parserKeyWriteTargetOriginUrl = null;
          _clearApiKeyForIsolation(
            isParser: true,
            slotOverride: prev.parserEndpoint.secretSlot,
            targetController: controller,
            onCleared: () {
              if (!mounted ||
                  !identical(controller, widget.controller) ||
                  commitSeq != _parserBaseUrlCommitSeq) {
                return;
              }
              _lastIsolatedParserProvider = targetProvider;
              _lastIsolatedParserCloudOrigin = origin;
            },
          );
        } else if (originChangedFromPrev) {
          parserOriginReverted = true;
          _cancelPendingParserEndpointSwitch?.call();
          _cancelPendingParserEndpointSwitch = null;
          _parserBaseUrlCommitSeq++;
          _awaitingParserOriginCommitUrl = null;
          _parserOriginClearInFlight = false;
          _parserKeyWriteTargetOriginUrl = null;
          _parserKeyDebounce?.cancel();
          _parserKeyDebounce = null;
          _parserApiKeyDirty = false;
          _parserNeedsHydrationOnBlur = false;
          if (_parserApiKeyFocus.hasFocus) {
            _parserApiKeyFocus.unfocus();
          }
          _parserApiKeyController.clear();
          _parserSecretClearFailed = false;
          _parserSecretError = null;
          if (_lastIsolatedParserCloudOrigin == null && origin != null) {
            _lastIsolatedParserCloudOrigin = origin;
          }
          shouldRehydrateKeys = true;
        } else {
          if (_lastIsolatedParserCloudOrigin == null && origin != null) {
            _lastIsolatedParserCloudOrigin = origin;
          }
          if (_parserSecretClearFailed &&
              _lastIsolatedParserProvider == s.parserEndpoint.provider &&
              (origin == null || origin == _lastIsolatedParserCloudOrigin)) {
            _parserSecretClearFailed = false;
            _parserSecretError = null;
            _awaitingParserOriginCommitUrl = null;
            _parserOriginClearInFlight = false;
          }
        }
      }

      if (triageSlotChanged) {
        _cancelPendingTriageEndpointSwitch?.call();
        _cancelPendingTriageEndpointSwitch = null;
        _triageBaseUrlCommitSeq++;
        _awaitingTriageOriginCommitUrl = null;
        _triageOriginClearInFlight = false;
        _triageKeyWriteTargetOriginUrl = null;
        _triageKeyDebounce?.cancel();
        _triageKeyDebounce = null;
        _triageApiKeyDirty = false;
        _triageNeedsHydrationOnBlur = false;
        _triageSecretClearFailed = false;
        _triageSecretError = null;
        _triageUsingEnvKey = false;
        _obscureTriageKey = true;
        _triageApiKeyWriteSeq++;
        _triageApiKeyWriteInFlight = null;
        _inFlightTriageKeyWriteTargetUrl = null;
        _inFlightTriageKeyWriteProvider = null;
        _inFlightTriageKeyWriteOrigin = null;
        _hasPreLoadTriageKeyWrite = false;
        _preLoadTriageKeyWriteProvider = null;
        _preLoadTriageKeyWriteOrigin = null;
        if (_triageApiKeyFocus.hasFocus) {
          _triageApiKeyFocus.unfocus();
        }
        _triageApiKeyController.clear();
        _lastIsolatedTriageProvider = s.triageEndpoint.provider;
        _lastIsolatedTriageCloudOrigin = s.triageEndpoint.provider.isLocal
            ? null
            : _normalizedOrigin(s.triageEndpoint.baseUrl);
        shouldRehydrateKeys = true;
      } else if (s.triageEndpoint.provider.isLocal) {
        if (triageProviderChanged || triageEndpointChanged) {
          final targetProvider = s.triageEndpoint.provider;
          final needsIsolation = _needsLocalIsolation(
            isParser: false,
            provider: targetProvider,
          );
          if (needsIsolation) {
            _cancelPendingTriageEndpointSwitch?.call();
            _cancelPendingTriageEndpointSwitch = null;
            final commitSeq = ++_triageBaseUrlCommitSeq;
            _awaitingTriageOriginCommitUrl = null;
            _triageOriginClearInFlight = false;
            _triageKeyWriteTargetOriginUrl = null;
            _clearApiKeyForIsolation(
              isParser: false,
              slotOverride: prev.triageEndpoint.secretSlot,
              targetController: controller,
              onCleared: () {
                if (!mounted ||
                    !identical(controller, widget.controller) ||
                    commitSeq != _triageBaseUrlCommitSeq) {
                  return;
                }
                _lastIsolatedTriageProvider = targetProvider;
                _lastIsolatedTriageCloudOrigin = null;
              },
            );
          } else if (!needsIsolation) {
            _cancelPendingTriageEndpointSwitch?.call();
            _cancelPendingTriageEndpointSwitch = null;
            _triageBaseUrlCommitSeq++;
            _awaitingTriageOriginCommitUrl = null;
            _triageOriginClearInFlight = false;
            _triageKeyWriteTargetOriginUrl = null;
            _lastIsolatedTriageCloudOrigin = null;
            if (_triageSecretClearFailed) {
              _triageSecretClearFailed = false;
              _triageSecretError = null;
            }
            if (triageProviderChanged) {
              _triageKeyDebounce?.cancel();
              _triageKeyDebounce = null;
              _triageApiKeyDirty = false;
              _triageNeedsHydrationOnBlur = false;
              if (_triageApiKeyFocus.hasFocus) {
                _triageApiKeyFocus.unfocus();
              }
              _triageApiKeyController.clear();
              shouldRehydrateKeys = true;
            }
          }
        }
      } else if (triageProviderChanged) {
        final targetProvider = s.triageEndpoint.provider;
        final targetOrigin = _normalizedOrigin(s.triageEndpoint.baseUrl);
        final needsIsolation = _needsCloudIsolation(
          isParser: false,
          provider: targetProvider,
          origin: targetOrigin,
        );
        _cancelPendingTriageEndpointSwitch?.call();
        _cancelPendingTriageEndpointSwitch = null;
        if (needsIsolation) {
          final commitSeq = ++_triageBaseUrlCommitSeq;
          _awaitingTriageOriginCommitUrl = null;
          _triageOriginClearInFlight = false;
          _triageKeyWriteTargetOriginUrl = null;
          _clearApiKeyForIsolation(
            isParser: false,
            slotOverride: prev.triageEndpoint.secretSlot,
            targetController: controller,
            onCleared: () {
              if (!mounted ||
                  !identical(controller, widget.controller) ||
                  commitSeq != _triageBaseUrlCommitSeq) {
                return;
              }
              _lastIsolatedTriageProvider = targetProvider;
              _lastIsolatedTriageCloudOrigin = targetOrigin;
            },
          );
        } else {
          _triageBaseUrlCommitSeq++;
          _awaitingTriageOriginCommitUrl = null;
          _triageOriginClearInFlight = false;
          _triageKeyWriteTargetOriginUrl = null;
          _triageKeyDebounce?.cancel();
          _triageKeyDebounce = null;
          _triageApiKeyDirty = false;
          _triageNeedsHydrationOnBlur = false;
          if (_triageApiKeyFocus.hasFocus) {
            _triageApiKeyFocus.unfocus();
          }
          _triageApiKeyController.clear();
          _triageSecretClearFailed = false;
          _triageSecretError = null;
          shouldRehydrateKeys = true;
        }
      } else if (triageEndpointChanged) {
        final origin = _normalizedOrigin(s.triageEndpoint.baseUrl);
        final prevOrigin = _normalizedOrigin(prev.triageEndpoint.baseUrl);
        final originChangedFromPrev = origin != prevOrigin;
        triageOriginChanged = _needsCloudIsolation(
          isParser: false,
          provider: s.triageEndpoint.provider,
          origin: origin,
        );
        if (triageOriginChanged) {
          _cancelPendingTriageEndpointSwitch?.call();
          _cancelPendingTriageEndpointSwitch = null;
          final commitSeq = ++_triageBaseUrlCommitSeq;
          final targetProvider = s.triageEndpoint.provider;
          _awaitingTriageOriginCommitUrl = null;
          _triageOriginClearInFlight = false;
          _triageKeyWriteTargetOriginUrl = null;
          _clearApiKeyForIsolation(
            isParser: false,
            slotOverride: prev.triageEndpoint.secretSlot,
            targetController: controller,
            onCleared: () {
              if (!mounted ||
                  !identical(controller, widget.controller) ||
                  commitSeq != _triageBaseUrlCommitSeq) {
                return;
              }
              _lastIsolatedTriageProvider = targetProvider;
              _lastIsolatedTriageCloudOrigin = origin;
            },
          );
        } else if (originChangedFromPrev) {
          triageOriginReverted = true;
          _cancelPendingTriageEndpointSwitch?.call();
          _cancelPendingTriageEndpointSwitch = null;
          _triageBaseUrlCommitSeq++;
          _awaitingTriageOriginCommitUrl = null;
          _triageOriginClearInFlight = false;
          _triageKeyWriteTargetOriginUrl = null;
          _triageKeyDebounce?.cancel();
          _triageKeyDebounce = null;
          _triageApiKeyDirty = false;
          _triageNeedsHydrationOnBlur = false;
          if (_triageApiKeyFocus.hasFocus) {
            _triageApiKeyFocus.unfocus();
          }
          _triageApiKeyController.clear();
          _triageSecretClearFailed = false;
          _triageSecretError = null;
          if (_lastIsolatedTriageCloudOrigin == null && origin != null) {
            _lastIsolatedTriageCloudOrigin = origin;
          }
          shouldRehydrateKeys = true;
        } else {
          if (_lastIsolatedTriageCloudOrigin == null && origin != null) {
            _lastIsolatedTriageCloudOrigin = origin;
          }
          if (_triageSecretClearFailed &&
              _lastIsolatedTriageProvider == s.triageEndpoint.provider &&
              (origin == null || origin == _lastIsolatedTriageCloudOrigin)) {
            _triageSecretClearFailed = false;
            _triageSecretError = null;
            _awaitingTriageOriginCommitUrl = null;
            _triageOriginClearInFlight = false;
          }
        }
      }

      if (shouldRehydrateKeys) {
        unawaited(_hydrateApiKeys());
      }
    } else {
      if (parserEndpointChanged) {
        final dirtyTargetUrl =
            (_parserApiKeyDirty || (_parserKeyDebounce?.isActive ?? false))
            ? _parserKeyWriteTargetOriginUrl
            : null;
        final inFlightFuture = _parserApiKeyWriteInFlight;
        final inFlightProvider = _inFlightParserKeyWriteProvider;
        final inFlightOrigin = _inFlightParserKeyWriteOrigin;
        final loadedOrigin = s.parserEndpoint.provider.isLocal
            ? null
            : _normalizedOrigin(s.parserEndpoint.baseUrl);
        final dirtyTargetMismatches =
            dirtyTargetUrl != null &&
            (s.parserEndpoint.provider.isLocal ||
                !_targetCoversDraftOrigin(
                  endpoint: s.parserEndpoint,
                  targetUrl: dirtyTargetUrl,
                  draftUrl: s.parserEndpoint.baseUrl,
                ));
        final inFlightMismatches =
            inFlightFuture != null &&
            inFlightProvider != null &&
            (inFlightProvider != s.parserEndpoint.provider ||
                (!s.parserEndpoint.provider.isLocal &&
                    loadedOrigin != null &&
                    inFlightOrigin != null &&
                    inFlightOrigin != loadedOrigin));
        final completedPreLoadMismatches =
            _hasPreLoadParserKeyWrite &&
            _preLoadParserKeyWriteProvider != null &&
            (_preLoadParserKeyWriteProvider != s.parserEndpoint.provider ||
                (!s.parserEndpoint.provider.isLocal &&
                    loadedOrigin != null &&
                    _preLoadParserKeyWriteOrigin != null &&
                    _preLoadParserKeyWriteOrigin != loadedOrigin));
        final writeMismatches =
            inFlightMismatches || completedPreLoadMismatches;
        _cancelPendingParserEndpointSwitch?.call();
        _cancelPendingParserEndpointSwitch = null;
        final commitSeq = ++_parserBaseUrlCommitSeq;
        _awaitingParserOriginCommitUrl = null;
        _parserOriginClearInFlight = false;
        _parserKeyWriteTargetOriginUrl = null;
        _parserSecretClearFailed = false;
        _parserSecretError = null;
        if (parserSlotChanged ||
            parserProviderChanged ||
            _normalizedOrigin(s.parserEndpoint.baseUrl) !=
                _normalizedOrigin(prev.parserEndpoint.baseUrl) ||
            dirtyTargetMismatches ||
            writeMismatches) {
          _parserKeyDebounce?.cancel();
          _parserKeyDebounce = null;
          _parserApiKeyDirty = false;
          _parserNeedsHydrationOnBlur = false;
          _parserUsingEnvKey = false;
          _obscureParserKey = true;
          _parserApiKeyWriteSeq++;
          _parserApiKeyWriteInFlight = null;
          _inFlightParserKeyWriteTargetUrl = null;
          _inFlightParserKeyWriteProvider = null;
          _inFlightParserKeyWriteOrigin = null;
          if (_parserApiKeyFocus.hasFocus) {
            _parserApiKeyFocus.unfocus();
          }
          _parserApiKeyController.clear();
        }
        if (writeMismatches && !parserSlotChanged) {
          final targetProvider = s.parserEndpoint.provider;
          _clearApiKeyForIsolation(
            isParser: true,
            slotOverride: s.parserEndpoint.secretSlot,
            targetController: controller,
            onCleared: () {
              if (!mounted ||
                  !identical(controller, widget.controller) ||
                  commitSeq != _parserBaseUrlCommitSeq) {
                return;
              }
              _lastIsolatedParserProvider = targetProvider;
              _lastIsolatedParserCloudOrigin = loadedOrigin;
            },
          );
        } else {
          _lastIsolatedParserProvider = s.parserEndpoint.provider;
          _lastIsolatedParserCloudOrigin = loadedOrigin;
        }
      }
      if (triageEndpointChanged) {
        final dirtyTargetUrl =
            (_triageApiKeyDirty || (_triageKeyDebounce?.isActive ?? false))
            ? _triageKeyWriteTargetOriginUrl
            : null;
        final inFlightFuture = _triageApiKeyWriteInFlight;
        final inFlightProvider = _inFlightTriageKeyWriteProvider;
        final inFlightOrigin = _inFlightTriageKeyWriteOrigin;
        final loadedOrigin = s.triageEndpoint.provider.isLocal
            ? null
            : _normalizedOrigin(s.triageEndpoint.baseUrl);
        final dirtyTargetMismatches =
            dirtyTargetUrl != null &&
            (s.triageEndpoint.provider.isLocal ||
                !_targetCoversDraftOrigin(
                  endpoint: s.triageEndpoint,
                  targetUrl: dirtyTargetUrl,
                  draftUrl: s.triageEndpoint.baseUrl,
                ));
        final inFlightMismatches =
            inFlightFuture != null &&
            inFlightProvider != null &&
            (inFlightProvider != s.triageEndpoint.provider ||
                (!s.triageEndpoint.provider.isLocal &&
                    loadedOrigin != null &&
                    inFlightOrigin != null &&
                    inFlightOrigin != loadedOrigin));
        final completedPreLoadMismatches =
            _hasPreLoadTriageKeyWrite &&
            _preLoadTriageKeyWriteProvider != null &&
            (_preLoadTriageKeyWriteProvider != s.triageEndpoint.provider ||
                (!s.triageEndpoint.provider.isLocal &&
                    loadedOrigin != null &&
                    _preLoadTriageKeyWriteOrigin != null &&
                    _preLoadTriageKeyWriteOrigin != loadedOrigin));
        final writeMismatches =
            inFlightMismatches || completedPreLoadMismatches;
        _cancelPendingTriageEndpointSwitch?.call();
        _cancelPendingTriageEndpointSwitch = null;
        final commitSeq = ++_triageBaseUrlCommitSeq;
        _awaitingTriageOriginCommitUrl = null;
        _triageOriginClearInFlight = false;
        _triageKeyWriteTargetOriginUrl = null;
        _triageSecretClearFailed = false;
        _triageSecretError = null;
        if (triageSlotChanged ||
            triageProviderChanged ||
            _normalizedOrigin(s.triageEndpoint.baseUrl) !=
                _normalizedOrigin(prev.triageEndpoint.baseUrl) ||
            dirtyTargetMismatches ||
            writeMismatches) {
          _triageKeyDebounce?.cancel();
          _triageKeyDebounce = null;
          _triageApiKeyDirty = false;
          _triageNeedsHydrationOnBlur = false;
          _triageUsingEnvKey = false;
          _obscureTriageKey = true;
          _triageApiKeyWriteSeq++;
          _triageApiKeyWriteInFlight = null;
          _inFlightTriageKeyWriteTargetUrl = null;
          _inFlightTriageKeyWriteProvider = null;
          _inFlightTriageKeyWriteOrigin = null;
          if (_triageApiKeyFocus.hasFocus) {
            _triageApiKeyFocus.unfocus();
          }
          _triageApiKeyController.clear();
        }
        if (writeMismatches && !triageSlotChanged) {
          final targetProvider = s.triageEndpoint.provider;
          _clearApiKeyForIsolation(
            isParser: false,
            slotOverride: s.triageEndpoint.secretSlot,
            targetController: controller,
            onCleared: () {
              if (!mounted ||
                  !identical(controller, widget.controller) ||
                  commitSeq != _triageBaseUrlCommitSeq) {
                return;
              }
              _lastIsolatedTriageProvider = targetProvider;
              _lastIsolatedTriageCloudOrigin = loadedOrigin;
            },
          );
        } else {
          _lastIsolatedTriageProvider = s.triageEndpoint.provider;
          _lastIsolatedTriageCloudOrigin = loadedOrigin;
        }
      }
      _hasPreLoadParserKeyWrite = false;
      _preLoadParserKeyWriteProvider = null;
      _preLoadParserKeyWriteOrigin = null;
      _hasPreLoadTriageKeyWrite = false;
      _preLoadTriageKeyWriteProvider = null;
      _preLoadTriageKeyWriteOrigin = null;
      unawaited(_hydrateApiKeys());
    }
    _syncControllersFromSettings(
      forceParserEndpoint:
          parserProviderChanged ||
          parserSlotChanged ||
          parserOriginChanged ||
          parserOriginReverted ||
          (justLoaded && parserEndpointChanged),
      forceTriageEndpoint:
          triageProviderChanged ||
          triageSlotChanged ||
          triageOriginChanged ||
          triageOriginReverted ||
          (justLoaded && triageEndpointChanged),
    );
    setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _parserBaseUrlFocus.removeListener(_onParserBaseUrlFocusChange);
    _parserModelIdFocus.removeListener(_onParserModelIdFocusChange);
    _triageBaseUrlFocus.removeListener(_onTriageBaseUrlFocusChange);
    _triageModelIdFocus.removeListener(_onTriageModelIdFocusChange);
    _parserApiKeyFocus.removeListener(_onParserApiKeyFocusChange);
    _triageApiKeyFocus.removeListener(_onTriageApiKeyFocusChange);
    _manualRatioFocus.removeListener(_onManualRatioBlur);
    _manualThresholdFocus.removeListener(_onManualThresholdBlur);
    _maxTotalCallsFocus.removeListener(_onMaxTotalCallsBlur);
    _maxEstimatedUsdFocus.removeListener(_onMaxEstimatedUsdBlur);
    _flushPendingStateOnLeave(widget.controller);
    _parserBaseUrlController.dispose();
    _parserModelIdController.dispose();
    _parserApiKeyController.dispose();
    _triageBaseUrlController.dispose();
    _triageModelIdController.dispose();
    _triageApiKeyController.dispose();
    _manualRatioController.dispose();
    _manualThresholdController.dispose();
    _maxTotalCallsController.dispose();
    _maxEstimatedUsdController.dispose();
    _parserBaseUrlFocus.dispose();
    _parserModelIdFocus.dispose();
    _parserApiKeyFocus.dispose();
    _triageBaseUrlFocus.dispose();
    _triageModelIdFocus.dispose();
    _triageApiKeyFocus.dispose();
    _manualRatioFocus.dispose();
    _manualThresholdFocus.dispose();
    _maxTotalCallsFocus.dispose();
    _maxEstimatedUsdFocus.dispose();
    super.dispose();
  }

  Future<void> _runParserTest() async {
    if (!mounted) return;
    final hasPendingEndpointSwitch =
        _cancelPendingParserEndpointSwitch != null &&
        _parserApiKeyWriteInFlight != null;
    Future<void>? baseUrlCommitFuture;
    if (!hasPendingEndpointSwitch) {
      final endpoint = widget.controller.settings.parserEndpoint;
      final draftUrl = _parserBaseUrlController.text.trim();
      final dirtyCoversDraft =
          _parserApiKeyDirty &&
          _targetCoversDraftOrigin(
            endpoint: endpoint,
            targetUrl: _parserKeyWriteTargetOriginUrl,
            draftUrl: draftUrl,
          );
      if (dirtyCoversDraft) {
        _parserKeyWriteTargetOriginUrl = draftUrl;
      }
      final keyWriteCoversDraft =
          dirtyCoversDraft ||
          (_parserApiKeyWriteInFlight != null &&
              _targetCoversDraftOrigin(
                endpoint: endpoint,
                targetUrl: _inFlightParserKeyWriteTargetUrl,
                draftUrl: draftUrl,
              ));
      if (!keyWriteCoversDraft) {
        baseUrlCommitFuture = _commitBaseUrlDraft(isParser: true);
      }
    }
    final seq = ++_parserTestSeq;
    final controller = widget.controller;
    bool isStale() =>
        !mounted ||
        seq != _parserTestSeq ||
        !identical(controller, widget.controller);

    setState(() {
      _testingParser = true;
      _parserTestResult = null;
    });
    ConnectionTestResult? result;
    try {
      final isLocal = controller.settings.parserEndpoint.provider.isLocal;
      var keySaved = isLocal || !_parserSecretClearFailed;
      if (_parserApiKeyDirty) {
        _parserKeyDebounce?.cancel();
        _parserKeyDebounce = null;
        keySaved = await _commitParserApiKey(_parserApiKeyController.text);
        if (isStale()) return;
      } else if (_parserApiKeyWriteInFlight != null) {
        keySaved = await _parserApiKeyWriteInFlight!;
        if (isStale()) return;
      }
      if (baseUrlCommitFuture != null) {
        await baseUrlCommitFuture;
        if (isStale()) return;
      }
      final latestEndpoint = controller.settings.parserEndpoint;
      final latestDraftUrl = _parserBaseUrlController.text.trim();
      final hasUncommittedValidDraftUrl =
          latestDraftUrl != latestEndpoint.baseUrl &&
          LlmMetadataParserService.validateEndpointConfig(
                latestEndpoint.copyWith(baseUrl: latestDraftUrl),
              ) ==
              null;
      if (!keySaved || hasUncommittedValidDraftUrl) {
        result = ConnectionTestResult(
          ok: false,
          message: hasUncommittedValidDraftUrl
              ? 'Unable to save updated Base URL while clearing previous credentials. Connection test aborted.'
              : 'Unable to save API key to secure credential storage. Connection test aborted.',
        );
      } else {
        result = await controller.testParserConnection();
        if (isStale()) return;
      }
    } catch (_) {
      result = const ConnectionTestResult(
        ok: false,
        message: 'Connection test failed due to an unexpected error.',
      );
    } finally {
      if (!isStale()) {
        setState(() {
          _testingParser = false;
          if (result != null) {
            _parserTestResult = result;
          }
        });
      }
    }
  }

  Future<void> _runTriageTest() async {
    if (!mounted) return;
    final hasPendingEndpointSwitch =
        _cancelPendingTriageEndpointSwitch != null &&
        _triageApiKeyWriteInFlight != null;
    Future<void>? baseUrlCommitFuture;
    if (!hasPendingEndpointSwitch) {
      final endpoint = widget.controller.settings.triageEndpoint;
      final draftUrl = _triageBaseUrlController.text.trim();
      final dirtyCoversDraft =
          _triageApiKeyDirty &&
          _targetCoversDraftOrigin(
            endpoint: endpoint,
            targetUrl: _triageKeyWriteTargetOriginUrl,
            draftUrl: draftUrl,
          );
      if (dirtyCoversDraft) {
        _triageKeyWriteTargetOriginUrl = draftUrl;
      }
      final keyWriteCoversDraft =
          dirtyCoversDraft ||
          (_triageApiKeyWriteInFlight != null &&
              _targetCoversDraftOrigin(
                endpoint: endpoint,
                targetUrl: _inFlightTriageKeyWriteTargetUrl,
                draftUrl: draftUrl,
              ));
      if (!keyWriteCoversDraft) {
        baseUrlCommitFuture = _commitBaseUrlDraft(isParser: false);
      }
    }
    final seq = ++_triageTestSeq;
    final controller = widget.controller;
    bool isStale() =>
        !mounted ||
        seq != _triageTestSeq ||
        !identical(controller, widget.controller);

    setState(() {
      _testingTriage = true;
      _triageTestResult = null;
    });
    ConnectionTestResult? result;
    try {
      final isLocal = controller.settings.triageEndpoint.provider.isLocal;
      var keySaved = isLocal || !_triageSecretClearFailed;
      if (_triageApiKeyDirty) {
        _triageKeyDebounce?.cancel();
        _triageKeyDebounce = null;
        keySaved = await _commitTriageApiKey(_triageApiKeyController.text);
        if (isStale()) return;
      } else if (_triageApiKeyWriteInFlight != null) {
        keySaved = await _triageApiKeyWriteInFlight!;
        if (isStale()) return;
      }
      if (baseUrlCommitFuture != null) {
        await baseUrlCommitFuture;
        if (isStale()) return;
      }
      final latestEndpoint = controller.settings.triageEndpoint;
      final latestDraftUrl = _triageBaseUrlController.text.trim();
      final hasUncommittedValidDraftUrl =
          latestDraftUrl != latestEndpoint.baseUrl &&
          LlmMetadataParserService.validateEndpointConfig(
                latestEndpoint.copyWith(baseUrl: latestDraftUrl),
              ) ==
              null;
      if (!keySaved || hasUncommittedValidDraftUrl) {
        result = ConnectionTestResult(
          ok: false,
          message: hasUncommittedValidDraftUrl
              ? 'Unable to save updated Base URL while clearing previous credentials. Connection test aborted.'
              : 'Unable to save API key to secure credential storage. Connection test aborted.',
        );
      } else {
        result = await controller.testTriageConnection();
        if (isStale()) return;
      }
    } catch (_) {
      result = const ConnectionTestResult(
        ok: false,
        message: 'Connection test failed due to an unexpected error.',
      );
    } finally {
      if (!isStale()) {
        setState(() {
          _testingTriage = false;
          if (result != null) {
            _triageTestResult = result;
          }
        });
      }
    }
  }

  static final Set<String> _builtInProfileKeys = ModelCostRegistry
      .builtInProfiles
      .map((profile) => profile.key)
      .toSet();

  static bool _isBuiltInOverride(ModelCostProfile profile) =>
      profile.isCustom && _builtInProfileKeys.contains(profile.key);

  Future<void> _openModelCostDialog({ModelCostProfile? existing}) async {
    final controller = widget.controller;
    final scope = LyraDesignSystemScope.of(context);
    final callerDisableAnimations =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final result = await showGeneralDialog<ModelCostProfile>(
      context: context,
      barrierDismissible: true,
      barrierLabel: existing != null ? 'Edit Model Cost' : 'Add Custom Model',
      transitionDuration: _resolveAnimationDuration(
        context,
        LyraAnimation.fast,
      ),
      barrierColor: scope.tokens.isDark
          ? LyraColors.charcoal950.withValues(alpha: 0.65)
          : LyraColors.zinc950.withValues(alpha: 0.45),
      pageBuilder: (dialogContext, _, _) {
        final dialogMedia = MediaQuery.maybeOf(dialogContext);
        Widget dialog = LyraDesignSystemScope(
          factory: scope.factory,
          tokens: scope.tokens,
          themeModeNotifier: scope.themeModeNotifier,
          performance: scope.performance,
          child: _ModelCostEditorDialog(
            tokens: widget.tokens,
            existing: existing,
          ),
        );
        if (callerDisableAnimations &&
            dialogMedia != null &&
            !dialogMedia.disableAnimations) {
          dialog = MediaQuery(
            data: dialogMedia.copyWith(disableAnimations: true),
            child: dialog,
          );
        }
        return dialog;
      },
    );
    if (result != null && mounted && identical(controller, widget.controller)) {
      try {
        await controller.upsertCustomModel(
          result,
          previousProviderId: existing?.isCustom == true
              ? existing!.providerId
              : null,
          previousModelId: existing?.isCustom == true
              ? existing!.modelId
              : null,
        );
        if (mounted &&
            identical(controller, widget.controller) &&
            _registryError != null) {
          setState(() => _registryError = null);
        }
      } catch (_) {
        if (mounted && identical(controller, widget.controller)) {
          setState(
            () => _registryError =
                'Unable to save model pricing. Please check your inputs and try again.',
          );
        }
      }
    }
  }

  Future<void> _confirmDeleteCustomModel(ModelCostProfile profile) async {
    final controller = widget.controller;
    final scope = LyraDesignSystemScope.of(context);
    final tokens = widget.tokens;
    final overridesBuiltIn = _isBuiltInOverride(profile);
    final confirmed = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: overridesBuiltIn
          ? 'Reset Model Pricing'
          : 'Delete Custom Model',
      transitionDuration: _resolveAnimationDuration(
        context,
        LyraAnimation.fast,
      ),
      barrierColor: scope.tokens.isDark
          ? LyraColors.charcoal950.withValues(alpha: 0.65)
          : LyraColors.zinc950.withValues(alpha: 0.45),
      pageBuilder: (dialogContext, _, _) {
        final scaledMdButtonHeight = _scaledButtonHeight(dialogContext, 40.0);
        return LyraDesignSystemScope(
          factory: scope.factory,
          tokens: scope.tokens,
          themeModeNotifier: scope.themeModeNotifier,
          performance: scope.performance,
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(LyraSpacing.md),
              child: Center(
                child: LyraDialog(
                  constraints: const BoxConstraints(maxWidth: 420),
                  title: Text(
                    overridesBuiltIn
                        ? 'Reset Model Pricing?'
                        : 'Delete Custom Model?',
                    style: LyraTypography.h3(tokens),
                  ),
                  description: Text(
                    overridesBuiltIn
                        ? 'Restore Lyra\'s built-in default pricing for "${profile.displayName}" (${profile.providerId} / ${profile.modelId})? Your custom pricing override will be removed.'
                        : 'Remove "${profile.displayName}" (${profile.providerId} / ${profile.modelId}) from the Model Cost Registry? This action cannot be undone.',
                    style: LyraTypography.muted(tokens),
                  ),
                  actions: [
                    _wrapDialogActions(dialogContext, [
                      LyraButton.ghost(
                        key: const ValueKey('confirm_delete_model_cancel_btn'),
                        height: scaledMdButtonHeight,
                        onPressed: () => Navigator.of(dialogContext).pop(false),
                        child: const Flexible(
                          child: Text(
                            'Cancel',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      if (overridesBuiltIn)
                        LyraButton.primary(
                          key: const ValueKey(
                            'confirm_delete_model_confirm_btn',
                          ),
                          height: scaledMdButtonHeight,
                          onPressed: () =>
                              Navigator.of(dialogContext).pop(true),
                          child: const Flexible(
                            child: Text(
                              'Reset',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                      else
                        LyraButton.destructive(
                          key: const ValueKey(
                            'confirm_delete_model_confirm_btn',
                          ),
                          height: scaledMdButtonHeight,
                          onPressed: () =>
                              Navigator.of(dialogContext).pop(true),
                          child: const Flexible(
                            child: Text(
                              'Delete',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                    ], dialogMaxWidth: 420.0),
                  ],
                  child: const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        );
      },
    );
    if (confirmed != true ||
        !mounted ||
        !identical(controller, widget.controller)) {
      return;
    }
    try {
      await controller.deleteCustomModel(profile.providerId, profile.modelId);
      if (mounted &&
          identical(controller, widget.controller) &&
          _registryError != null) {
        setState(() => _registryError = null);
      }
    } catch (_) {
      if (mounted && identical(controller, widget.controller)) {
        setState(
          () => _registryError = overridesBuiltIn
              ? 'Unable to reset model pricing to default. Please try again.'
              : 'Unable to delete custom model pricing. Please try again.',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final settings = widget.controller.settings;
    final metrics = widget.controller.currentRoutingMetrics;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. Master Enable Toggle (Quiet Defaults: OFF)
        LyraCard(
          padding: const EdgeInsets.all(LyraSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(LucideIcons.sparkles, size: 20.0, color: tokens.primary),
                  const SizedBox(width: LyraSpacing.sm),
                  Expanded(
                    child: Text(
                      'AI Metadata Assistant',
                      style: LyraTypography.h3(tokens),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: LyraSpacing.lg),
              SettingsRow(
                title: 'Enable AI Metadata Recognition',
                description:
                    'Use an optional local or cloud LLM to parse complex artist credits, aliases, and titles when deterministic rules are inconclusive.',
                tokens: tokens,
                trailing: LyraSwitch(
                  key: const ValueKey('ai_assistant_enable_switch'),
                  value: settings.enabled,
                  onChanged: (value) {
                    widget.controller.updateSettings(
                      widget.controller.settings.copyWith(enabled: value),
                    );
                  },
                ),
              ),
              const SizedBox(height: LyraSpacing.md),
              _PrivacyNoticeBox(
                tokens: tokens,
                pathContextMode: settings.pathContextMode,
              ),
            ],
          ),
        ),

        // Expandable Configuration Cards when Enabled
        _ConditionalAnimatedSize(
          duration: _resolveAnimationDuration(context, LyraAnimation.normal),
          curve: Curves.easeInOutCubic,
          alignment: Alignment.topCenter,
          child: settings.enabled
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: LyraSpacing.lg),
                    _buildModelSlotCard(
                      keyPrefix: 'parser',
                      title: 'Parser Model',
                      description:
                          'Primary structured metadata parser (required when AI Assistant is enabled).',
                      endpoint: settings.parserEndpoint,
                      baseUrlController: _parserBaseUrlController,
                      modelIdController: _parserModelIdController,
                      apiKeyController: _parserApiKeyController,
                      baseUrlFocus: _parserBaseUrlFocus,
                      modelIdFocus: _parserModelIdFocus,
                      apiKeyFocus: _parserApiKeyFocus,
                      usingEnvKey: _parserUsingEnvKey,
                      secretError: _parserSecretError,
                      obscureKey: _obscureParserKey,
                      onToggleObscure: () => setState(
                        () => _obscureParserKey = !_obscureParserKey,
                      ),
                      isTesting: _testingParser,
                      testResult: _parserTestResult,
                      onTestConnection: _runParserTest,
                      onProviderChanged: (provider) => _onProviderSelected(
                        isParser: true,
                        provider: provider,
                      ),
                      onModelIdChanged: (value) =>
                          _onModelIdTextChanged(isParser: true, value: value),
                      onBaseUrlChanged: (value) =>
                          _onBaseUrlTextChanged(isParser: true, value: value),
                      onBaseUrlSubmitted: () =>
                          _commitBaseUrlDraft(isParser: true),
                      onApiKeyChanged: _scheduleParserApiKeySave,
                      onApiKeySubmitted: (value) {
                        if (!_parserApiKeyDirty) return;
                        _parserKeyDebounce?.cancel();
                        _parserKeyDebounce = null;
                        unawaited(_commitParserApiKey(value));
                      },
                    ),
                    const SizedBox(height: LyraSpacing.lg),
                    _buildTriageCard(settings),
                    const SizedBox(height: LyraSpacing.lg),
                    _buildRoutingPreferencesCard(settings, metrics),
                    const SizedBox(height: LyraSpacing.lg),
                    _buildModelCostRegistryCard(),
                  ],
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }

  Widget _buildTriageCard(AiAssistantSettings settings) {
    final tokens = widget.tokens;
    return LyraCard(
      padding: const EdgeInsets.all(LyraSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsRow(
            title: 'Triage / Decision Model (Optional)',
            description:
                'Use a fast, low-cost or local model to filter clean tracks before invoking the Parser model on large imports (30+ candidates).',
            tokens: tokens,
            trailing: LyraSwitch(
              key: const ValueKey('ai_triage_enable_switch'),
              value: settings.triageEnabled,
              onChanged: (value) {
                widget.controller.updateSettings(
                  widget.controller.settings.copyWith(triageEnabled: value),
                );
              },
            ),
          ),
          _ConditionalAnimatedSize(
            duration: _resolveAnimationDuration(context, LyraAnimation.normal),
            curve: Curves.easeInOutCubic,
            alignment: Alignment.topCenter,
            child: settings.triageEnabled
                ? Padding(
                    padding: const EdgeInsets.only(top: LyraSpacing.lg),
                    child: _buildEndpointFields(
                      keyPrefix: 'triage',
                      endpoint: settings.triageEndpoint,
                      baseUrlController: _triageBaseUrlController,
                      modelIdController: _triageModelIdController,
                      apiKeyController: _triageApiKeyController,
                      baseUrlFocus: _triageBaseUrlFocus,
                      modelIdFocus: _triageModelIdFocus,
                      apiKeyFocus: _triageApiKeyFocus,
                      usingEnvKey: _triageUsingEnvKey,
                      secretError: _triageSecretError,
                      obscureKey: _obscureTriageKey,
                      onToggleObscure: () => setState(
                        () => _obscureTriageKey = !_obscureTriageKey,
                      ),
                      isTesting: _testingTriage,
                      testResult: _triageTestResult,
                      onTestConnection: _runTriageTest,
                      onProviderChanged: (provider) => _onProviderSelected(
                        isParser: false,
                        provider: provider,
                      ),
                      onModelIdChanged: (value) =>
                          _onModelIdTextChanged(isParser: false, value: value),
                      onBaseUrlChanged: (value) =>
                          _onBaseUrlTextChanged(isParser: false, value: value),
                      onBaseUrlSubmitted: () =>
                          _commitBaseUrlDraft(isParser: false),
                      onApiKeyChanged: _scheduleTriageApiKeySave,
                      onApiKeySubmitted: (value) {
                        if (!_triageApiKeyDirty) return;
                        _triageKeyDebounce?.cancel();
                        _triageKeyDebounce = null;
                        unawaited(_commitTriageApiKey(value));
                      },
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _buildModelSlotCard({
    required String keyPrefix,
    required String title,
    required String description,
    required LlmEndpointConfig endpoint,
    required TextEditingController baseUrlController,
    required TextEditingController modelIdController,
    required TextEditingController apiKeyController,
    required FocusNode baseUrlFocus,
    required FocusNode modelIdFocus,
    required FocusNode apiKeyFocus,
    required bool usingEnvKey,
    required String? secretError,
    required bool obscureKey,
    required VoidCallback onToggleObscure,
    required bool isTesting,
    required ConnectionTestResult? testResult,
    required VoidCallback onTestConnection,
    required ValueChanged<LlmProviderType> onProviderChanged,
    required ValueChanged<String> onModelIdChanged,
    required ValueChanged<String> onBaseUrlChanged,
    required VoidCallback onBaseUrlSubmitted,
    required ValueChanged<String> onApiKeyChanged,
    required ValueChanged<String> onApiKeySubmitted,
  }) {
    final tokens = widget.tokens;
    return LyraCard(
      padding: const EdgeInsets.all(LyraSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: LyraTypography.h3(tokens)),
          const SizedBox(height: LyraSpacing.xs),
          Text(description, style: LyraTypography.muted(tokens)),
          const SizedBox(height: LyraSpacing.lg),
          _buildEndpointFields(
            keyPrefix: keyPrefix,
            endpoint: endpoint,
            baseUrlController: baseUrlController,
            modelIdController: modelIdController,
            apiKeyController: apiKeyController,
            baseUrlFocus: baseUrlFocus,
            modelIdFocus: modelIdFocus,
            apiKeyFocus: apiKeyFocus,
            usingEnvKey: usingEnvKey,
            secretError: secretError,
            obscureKey: obscureKey,
            onToggleObscure: onToggleObscure,
            isTesting: isTesting,
            testResult: testResult,
            onTestConnection: onTestConnection,
            onProviderChanged: onProviderChanged,
            onModelIdChanged: onModelIdChanged,
            onBaseUrlChanged: onBaseUrlChanged,
            onBaseUrlSubmitted: onBaseUrlSubmitted,
            onApiKeyChanged: onApiKeyChanged,
            onApiKeySubmitted: onApiKeySubmitted,
          ),
        ],
      ),
    );
  }

  Widget _buildEndpointFields({
    required String keyPrefix,
    required LlmEndpointConfig endpoint,
    required TextEditingController baseUrlController,
    required TextEditingController modelIdController,
    required TextEditingController apiKeyController,
    required FocusNode baseUrlFocus,
    required FocusNode modelIdFocus,
    required FocusNode apiKeyFocus,
    required bool usingEnvKey,
    required String? secretError,
    required bool obscureKey,
    required VoidCallback onToggleObscure,
    required bool isTesting,
    required ConnectionTestResult? testResult,
    required VoidCallback onTestConnection,
    required ValueChanged<LlmProviderType> onProviderChanged,
    required ValueChanged<String> onModelIdChanged,
    required ValueChanged<String> onBaseUrlChanged,
    required VoidCallback onBaseUrlSubmitted,
    required ValueChanged<String> onApiKeyChanged,
    required ValueChanged<String> onApiKeySubmitted,
  }) {
    final tokens = widget.tokens;
    final providerItems = LlmProviderType.values
        .map(
          (provider) => LyraSelectItem<LlmProviderType>(
            value: provider,
            label: provider.displayName,
          ),
        )
        .toList(growable: false);

    final apiKeyPlaceholder = usingEnvKey
        ? 'Using $kLyraLlmApiKeyEnvVar from environment (not persisted)'
        : 'Stored locally in secure credential storage';
    final slotLabel = keyPrefix == 'parser' ? 'Parser' : 'Triage';
    final toggleApiKeyLabel = obscureKey
        ? 'Show $slotLabel API key'
        : 'Hide $slotLabel API key';
    final scaledSmButtonHeight = _scaledButtonHeight(context, 36.0);
    final draftEndpoint = endpoint.copyWith(
      baseUrl: baseUrlController.text.trim(),
      modelId: modelIdController.text.trim(),
    );
    final modelIdError = _validateModelId(
      endpoint.provider,
      modelIdController.text,
    );
    final baseUrlError = LlmMetadataParserService.validateEndpointConfig(
      draftEndpoint,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final isCompact = constraints.maxWidth < 560;
            final providerField = _LabeledField(
              label: 'Provider',
              tokens: tokens,
              child: LyraSelect<LlmProviderType>(
                key: ValueKey('ai_${keyPrefix}_provider_select'),
                value: endpoint.provider,
                items: providerItems,
                width: double.infinity,
                onChanged: onProviderChanged,
              ),
            );

            final modelField = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _LabeledField(
                  label: 'Model ID',
                  tokens: tokens,
                  child: LyraInput(
                    key: ValueKey('ai_${keyPrefix}_model_input'),
                    controller: modelIdController,
                    focusNode: modelIdFocus,
                    placeholder: endpoint.provider.defaultModelId,
                    onChanged: onModelIdChanged,
                  ),
                ),
                if (modelIdError != null) ...[
                  const SizedBox(height: LyraSpacing.xs),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        LucideIcons.triangleAlert,
                        size: 14.0,
                        color: tokens.destructive,
                      ),
                      const SizedBox(width: LyraSpacing.xs),
                      Expanded(
                        child: Text(
                          modelIdError,
                          key: ValueKey('ai_${keyPrefix}_model_error_text'),
                          style: LyraTypography.small(
                            tokens,
                          ).copyWith(color: tokens.destructive),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            );

            if (isCompact) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  providerField,
                  const SizedBox(height: LyraSpacing.md),
                  modelField,
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: providerField),
                const SizedBox(width: LyraSpacing.md),
                Expanded(child: modelField),
              ],
            );
          },
        ),
        const SizedBox(height: LyraSpacing.md),
        _LabeledField(
          label: 'Base URL',
          tokens: tokens,
          child: LyraInput(
            key: ValueKey('ai_${keyPrefix}_baseurl_input'),
            controller: baseUrlController,
            focusNode: baseUrlFocus,
            placeholder: endpoint.provider.defaultBaseUrl,
            keyboardType: TextInputType.url,
            onChanged: onBaseUrlChanged,
            onSubmitted: (_) => onBaseUrlSubmitted(),
          ),
        ),
        if (baseUrlError != null) ...[
          const SizedBox(height: LyraSpacing.xs),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                LucideIcons.triangleAlert,
                size: 14.0,
                color: tokens.destructive,
              ),
              const SizedBox(width: LyraSpacing.xs),
              Expanded(
                child: Text(
                  baseUrlError,
                  key: ValueKey('ai_${keyPrefix}_baseurl_error_text'),
                  style: LyraTypography.small(
                    tokens,
                  ).copyWith(color: tokens.destructive),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: LyraSpacing.md),
        if (endpoint.provider.isLocal)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(LucideIcons.info, size: 14.0, color: tokens.textMuted),
              const SizedBox(width: LyraSpacing.xs),
              Expanded(
                child: Text(
                  'Local endpoints do not use API keys. For an authenticated local proxy, choose OpenAI-Compatible API.',
                  key: ValueKey('ai_${keyPrefix}_local_no_key_note'),
                  style: LyraTypography.small(
                    tokens,
                  ).copyWith(color: tokens.textMuted),
                ),
              ),
            ],
          )
        else
          _LabeledField(
            label: 'API Key',
            tokens: tokens,
            child: LyraInput(
              key: ValueKey('ai_${keyPrefix}_apikey_input'),
              controller: apiKeyController,
              focusNode: apiKeyFocus,
              obscureText: obscureKey,
              placeholder: apiKeyPlaceholder,
              onChanged: onApiKeyChanged,
              onSubmitted: onApiKeySubmitted,
              trailing: LyraTooltip(
                message: toggleApiKeyLabel,
                child: LyraButton.ghost(
                  size: LyraButtonSize.sm,
                  width: 28,
                  height: 28,
                  padding: EdgeInsets.zero,
                  onPressed: onToggleObscure,
                  child: Icon(
                    obscureKey ? LucideIcons.eye : LucideIcons.eyeOff,
                    size: 16.0,
                    color: tokens.textMuted,
                    semanticLabel: toggleApiKeyLabel,
                  ),
                ),
              ),
            ),
          ),
        if (secretError != null) ...[
          const SizedBox(height: LyraSpacing.xs),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                LucideIcons.triangleAlert,
                size: 14.0,
                color: tokens.destructive,
              ),
              const SizedBox(width: LyraSpacing.xs),
              Expanded(
                child: Text(
                  secretError,
                  key: ValueKey('ai_${keyPrefix}_secret_error_text'),
                  style: LyraTypography.small(
                    tokens,
                  ).copyWith(color: tokens.destructive),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: LyraSpacing.md),
        Wrap(
          spacing: LyraSpacing.md,
          runSpacing: LyraSpacing.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            LyraButton.outline(
              key: ValueKey('ai_${keyPrefix}_test_connection_btn'),
              size: LyraButtonSize.sm,
              height: scaledSmButtonHeight,
              onPressed:
                  isTesting || modelIdError != null || baseUrlError != null
                  ? null
                  : onTestConnection,
              child: Flexible(
                child: Text(
                  isTesting ? 'Testing…' : 'Test Connection',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            if (testResult != null)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    testResult.ok
                        ? LucideIcons.circleCheck
                        : LucideIcons.triangleAlert,
                    size: 15.0,
                    color: testResult.ok ? tokens.success : tokens.destructive,
                  ),
                  const SizedBox(width: LyraSpacing.xs),
                  Flexible(
                    child: Text(
                      testResult.message,
                      style: LyraTypography.small(tokens).copyWith(
                        color: testResult.ok ? tokens.text : tokens.destructive,
                      ),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildRoutingPreferencesCard(
    AiAssistantSettings settings,
    RoutingCostMetrics metrics,
  ) {
    final tokens = widget.tokens;
    final ratioLabel = metrics.costRatio.toStringAsFixed(2);
    final thresholdPct = (metrics.bypassThreshold * 100).round();

    return LyraCard(
      padding: const EdgeInsets.all(LyraSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Adaptive Routing & Context', style: LyraTypography.h3(tokens)),
          const SizedBox(height: LyraSpacing.lg),
          SettingsRow(
            title: 'Group by Top-Level Import Folder',
            description:
                'Run adaptive triage sampling independently per top-level folder so clean albums and messy downloads do not skew each other.',
            tokens: tokens,
            trailing: LyraSwitch(
              key: const ValueKey('ai_group_by_folder_switch'),
              value: settings.groupByTopLevelFolder,
              onChanged: (value) {
                widget.controller.updateSettings(
                  widget.controller.settings.copyWith(
                    groupByTopLevelFolder: value,
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: LyraSpacing.md),
          Container(height: 1.0, color: tokens.borderSubtle),
          const SizedBox(height: LyraSpacing.md),
          LayoutBuilder(
            builder: (context, constraints) {
              final selectWidget = LyraSelect<PathContextMode>(
                key: const ValueKey('ai_path_context_mode_select'),
                value: settings.pathContextMode,
                width: constraints.maxWidth < 460 ? double.infinity : 210.0,
                items: const <LyraSelectItem<PathContextMode>>[
                  LyraSelectItem<PathContextMode>(
                    value: PathContextMode.relative,
                    label: 'Relative (2–3 levels)',
                  ),
                  LyraSelectItem<PathContextMode>(
                    value: PathContextMode.full,
                    label: 'Full path',
                  ),
                ],
                onChanged: (mode) {
                  widget.controller.updateSettings(
                    widget.controller.settings.copyWith(pathContextMode: mode),
                  );
                },
              );
              if (constraints.maxWidth < 460) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Path Context Mode',
                      style: LyraTypography.p(
                        tokens,
                      ).copyWith(fontWeight: FontWeight.w500),
                    ),
                    const SizedBox(height: 2.0),
                    Text(
                      'Relative mode trims common import roots and sends only the last 2–3 path segments.',
                      style: LyraTypography.muted(tokens),
                    ),
                    const SizedBox(height: LyraSpacing.sm),
                    selectWidget,
                  ],
                );
              }
              return SettingsRow(
                title: 'Path Context Mode',
                description:
                    'Relative mode trims common import roots and sends only the last 2–3 path segments.',
                tokens: tokens,
                trailing: SizedBox(width: 210.0, child: selectWidget),
              );
            },
          ),
          const SizedBox(height: LyraSpacing.md),
          Container(height: 1.0, color: tokens.borderSubtle),
          const SizedBox(height: LyraSpacing.md),
          Text(
            'Auto-Bypass Threshold Preview',
            style: LyraTypography.p(
              tokens,
            ).copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: LyraSpacing.xs),
          Text(
            () {
              final unknownPricingNote = metrics.isPricingUnknown
                  ? ' Pricing unknown for selected cloud model — add it to Model Cost Registry for accurate estimates.'
                  : '';
              if (!settings.triageEnabled) {
                return 'Triage is disabled. All ambiguous tracks are sent directly to the Parser model.$unknownPricingNote';
              }
              if (metrics.bypassThreshold == 0.0) {
                return 'Cost ratio $ratioLabel • Bypass threshold 0% (triage bypassed for all tracks).$unknownPricingNote';
              }
              return 'Cost ratio $ratioLabel • Bypass threshold $thresholdPct% '
                  '(clamped 50%–90%, safety margin ${(metrics.safetyMargin * 100).round()}%).$unknownPricingNote';
            }(),
            key: const ValueKey('ai_routing_metrics_preview'),
            style: LyraTypography.muted(tokens),
          ),
          const SizedBox(height: LyraSpacing.md),
          LayoutBuilder(
            builder: (context, constraints) {
              final isCompact = constraints.maxWidth < 560;
              final manualRatioError = _validateManualRatioText(
                _manualRatioController.text,
              );
              final manualThresholdError = _validateManualThresholdText(
                _manualThresholdController.text,
              );
              final ratioField = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _LabeledField(
                    label: 'Manual Cost Ratio Override (0.00–1.00, Optional)',
                    tokens: tokens,
                    child: LyraInput(
                      key: const ValueKey('ai_manual_ratio_input'),
                      controller: _manualRatioController,
                      focusNode: _manualRatioFocus,
                      placeholder: 'Auto ($ratioLabel)',
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: <TextInputFormatter>[
                        _nonNegativeDecimalFormatter(),
                      ],
                      onChanged: (value) {
                        final current = widget.controller.settings;
                        final trimmed = value.trim();
                        if (trimmed.isEmpty) {
                          widget.controller.updateSettings(
                            current.copyWith(
                              clearManualCostRatioOverride: true,
                            ),
                          );
                          return;
                        }
                        final parsed = double.tryParse(trimmed);
                        if (parsed != null &&
                            parsed.isFinite &&
                            parsed >= 0.0 &&
                            parsed <= 1.0) {
                          widget.controller.updateSettings(
                            current.copyWith(manualCostRatioOverride: parsed),
                          );
                        } else {
                          setState(() {});
                        }
                      },
                    ),
                  ),
                  if (manualRatioError != null) ...[
                    const SizedBox(height: LyraSpacing.xs),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          LucideIcons.triangleAlert,
                          size: 14.0,
                          color: tokens.destructive,
                        ),
                        const SizedBox(width: LyraSpacing.xs),
                        Expanded(
                          child: Text(
                            manualRatioError,
                            key: const ValueKey('ai_manual_ratio_error_text'),
                            style: LyraTypography.small(
                              tokens,
                            ).copyWith(color: tokens.destructive),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              );

              final thresholdField = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _LabeledField(
                    label:
                        'Manual Bypass Threshold Override (0.50–0.90, or 0.00 to disable)',
                    tokens: tokens,
                    child: LyraInput(
                      key: const ValueKey('ai_manual_threshold_input'),
                      controller: _manualThresholdController,
                      focusNode: _manualThresholdFocus,
                      placeholder:
                          'Auto (${metrics.bypassThreshold.toStringAsFixed(2)})',
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: <TextInputFormatter>[
                        _nonNegativeDecimalFormatter(),
                      ],
                      onChanged: (value) {
                        final current = widget.controller.settings;
                        final trimmed = value.trim();
                        if (trimmed.isEmpty) {
                          widget.controller.updateSettings(
                            current.copyWith(
                              clearManualBypassThresholdOverride: true,
                            ),
                          );
                          return;
                        }
                        final parsed = double.tryParse(trimmed);
                        if (parsed != null &&
                            parsed.isFinite &&
                            (parsed == 0.0 ||
                                (parsed >=
                                        ModelCostRegistry.minBypassThreshold &&
                                    parsed <=
                                        ModelCostRegistry
                                            .maxBypassThreshold))) {
                          widget.controller.updateSettings(
                            current.copyWith(
                              manualBypassThresholdOverride: parsed == 0.0
                                  ? 0.0
                                  : parsed,
                            ),
                          );
                        } else {
                          setState(() {});
                        }
                      },
                    ),
                  ),
                  if (manualThresholdError != null) ...[
                    const SizedBox(height: LyraSpacing.xs),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          LucideIcons.triangleAlert,
                          size: 14.0,
                          color: tokens.destructive,
                        ),
                        const SizedBox(width: LyraSpacing.xs),
                        Expanded(
                          child: Text(
                            manualThresholdError,
                            key: const ValueKey(
                              'ai_manual_threshold_error_text',
                            ),
                            style: LyraTypography.small(
                              tokens,
                            ).copyWith(color: tokens.destructive),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              );

              if (isCompact) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ratioField,
                    const SizedBox(height: LyraSpacing.md),
                    thresholdField,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: ratioField),
                  const SizedBox(width: LyraSpacing.md),
                  Expanded(child: thresholdField),
                ],
              );
            },
          ),
          const SizedBox(height: LyraSpacing.md),
          Container(height: 1.0, color: tokens.borderSubtle),
          const SizedBox(height: LyraSpacing.md),
          Text(
            'Batch Budget Guardrails',
            style: LyraTypography.p(
              tokens,
            ).copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: LyraSpacing.xs),
          Text(
            'Stop an AI parsing run automatically once either cap is reached.',
            style: LyraTypography.muted(tokens),
          ),
          const SizedBox(height: LyraSpacing.md),
          LayoutBuilder(
            builder: (context, constraints) {
              final isCompact = constraints.maxWidth < 560;
              final maxCallsError = _validateMaxTotalCallsText(
                _maxTotalCallsController.text,
              );
              final maxUsdError = _validateMaxEstimatedUsdText(
                _maxEstimatedUsdController.text,
              );
              final maxCallsField = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _LabeledField(
                    label:
                        'Max LLM Calls per Run (${AiAssistantSettings.minMaxTotalCalls}–${AiAssistantSettings.maxMaxTotalCalls})',
                    tokens: tokens,
                    child: LyraInput(
                      key: const ValueKey('ai_max_total_calls_input'),
                      controller: _maxTotalCallsController,
                      focusNode: _maxTotalCallsFocus,
                      placeholder: '${settings.maxTotalCalls}',
                      keyboardType: TextInputType.number,
                      inputFormatters: <TextInputFormatter>[
                        FilteringTextInputFormatter.digitsOnly,
                      ],
                      onChanged: (value) {
                        final current = widget.controller.settings;
                        final trimmed = value.trim();
                        final parsed = int.tryParse(trimmed);
                        if (parsed != null &&
                            parsed >= AiAssistantSettings.minMaxTotalCalls &&
                            parsed <= AiAssistantSettings.maxMaxTotalCalls) {
                          widget.controller.updateSettings(
                            current.copyWith(maxTotalCalls: parsed),
                          );
                        } else {
                          setState(() {});
                        }
                      },
                    ),
                  ),
                  if (maxCallsError != null) ...[
                    const SizedBox(height: LyraSpacing.xs),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          LucideIcons.triangleAlert,
                          size: 14.0,
                          color: tokens.destructive,
                        ),
                        const SizedBox(width: LyraSpacing.xs),
                        Expanded(
                          child: Text(
                            maxCallsError,
                            key: const ValueKey(
                              'ai_max_total_calls_error_text',
                            ),
                            style: LyraTypography.small(
                              tokens,
                            ).copyWith(color: tokens.destructive),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              );

              final maxUsdField = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _LabeledField(
                    label: 'Max Estimated Spend (USD, 0.01–1000.00)',
                    tokens: tokens,
                    child: LyraInput(
                      key: const ValueKey('ai_max_estimated_usd_input'),
                      controller: _maxEstimatedUsdController,
                      focusNode: _maxEstimatedUsdFocus,
                      placeholder: settings.maxEstimatedUsd.toStringAsFixed(2),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: <TextInputFormatter>[
                        _nonNegativeDecimalFormatter(),
                      ],
                      onChanged: (value) {
                        final current = widget.controller.settings;
                        final trimmed = value.trim();
                        final parsed = double.tryParse(trimmed);
                        if (parsed != null &&
                            parsed.isFinite &&
                            parsed >= AiAssistantSettings.minMaxEstimatedUsd &&
                            parsed <= AiAssistantSettings.maxMaxEstimatedUsd) {
                          widget.controller.updateSettings(
                            current.copyWith(maxEstimatedUsd: parsed),
                          );
                        } else {
                          setState(() {});
                        }
                      },
                    ),
                  ),
                  if (maxUsdError != null) ...[
                    const SizedBox(height: LyraSpacing.xs),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          LucideIcons.triangleAlert,
                          size: 14.0,
                          color: tokens.destructive,
                        ),
                        const SizedBox(width: LyraSpacing.xs),
                        Expanded(
                          child: Text(
                            maxUsdError,
                            key: const ValueKey(
                              'ai_max_estimated_usd_error_text',
                            ),
                            style: LyraTypography.small(
                              tokens,
                            ).copyWith(color: tokens.destructive),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              );

              if (isCompact) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    maxCallsField,
                    const SizedBox(height: LyraSpacing.md),
                    maxUsdField,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: maxCallsField),
                  const SizedBox(width: LyraSpacing.md),
                  Expanded(child: maxUsdField),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildModelCostRegistryCard() {
    final tokens = widget.tokens;
    final profiles = widget.controller.costRegistry.allProfiles;
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final scaledSmButtonHeight = _scaledButtonHeight(context, 36.0);
    final clampedScale = textScale.clamp(1.0, 2.5);
    final minTableWidth = 560.0 * (1.0 + (clampedScale - 1.0) * 0.5);
    final actionsColumnWidth = 100.0 * clampedScale;

    return LyraCard(
      padding: const EdgeInsets.all(LyraSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final titleBlock = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Model Cost Registry', style: LyraTypography.h3(tokens)),
                  const SizedBox(height: 2.0),
                  Text(
                    'Reference USD per 1M tokens used to compute cost ratio and preview batch spend.',
                    style: LyraTypography.muted(tokens),
                  ),
                ],
              );
              final addButton = LyraButton.outline(
                key: const ValueKey('ai_add_custom_model_btn'),
                size: LyraButtonSize.sm,
                height: scaledSmButtonHeight,
                leading: Icon(LucideIcons.plus, size: 14.0, color: tokens.text),
                onPressed: () => _openModelCostDialog(),
                child: const Flexible(
                  child: Text(
                    'Add Custom Model',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              );
              if (constraints.maxWidth < 460.0 * clampedScale) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    titleBlock,
                    const SizedBox(height: LyraSpacing.sm),
                    addButton,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(child: titleBlock),
                  const SizedBox(width: LyraSpacing.md),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: constraints.maxWidth * 0.45,
                    ),
                    child: addButton,
                  ),
                ],
              );
            },
          ),
          if (_registryError != null) ...[
            const SizedBox(height: LyraSpacing.sm),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  LucideIcons.triangleAlert,
                  size: 14.0,
                  color: tokens.destructive,
                ),
                const SizedBox(width: LyraSpacing.xs),
                Expanded(
                  child: Text(
                    _registryError!,
                    key: const ValueKey('ai_registry_error_text'),
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(color: tokens.destructive),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: LyraSpacing.md),
          LayoutBuilder(
            builder: (context, constraints) {
              final tableWidth = constraints.maxWidth < minTableWidth
                  ? minTableWidth
                  : constraints.maxWidth;
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: tableWidth,
                  child: Container(
                    decoration: BoxDecoration(
                      color: tokens.card,
                      borderRadius: LyraRadius.mdRadius,
                      border: Border.all(color: tokens.border, width: 1.0),
                    ),
                    child: Column(
                      children: [
                        // Header Row (Title Case column headers per HIG)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: LyraSpacing.md,
                            vertical: LyraSpacing.sm,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                flex: 3,
                                child: Text(
                                  'Model',
                                  style: LyraTypography.small(tokens).copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: tokens.textMuted,
                                  ),
                                ),
                              ),
                              Expanded(
                                flex: 2,
                                child: Text(
                                  'Provider',
                                  style: LyraTypography.small(tokens).copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: tokens.textMuted,
                                  ),
                                ),
                              ),
                              Expanded(
                                flex: 2,
                                child: Text(
                                  'Input / 1M',
                                  style: LyraTypography.small(tokens).copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: tokens.textMuted,
                                  ),
                                ),
                              ),
                              Expanded(
                                flex: 2,
                                child: Text(
                                  'Output / 1M',
                                  style: LyraTypography.small(tokens).copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: tokens.textMuted,
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: actionsColumnWidth,
                                child: Text(
                                  'Actions',
                                  textAlign: TextAlign.right,
                                  style: LyraTypography.small(tokens).copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: tokens.textMuted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        for (final profile in profiles) ...[
                          Container(height: 1.0, color: tokens.borderSubtle),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: LyraSpacing.md,
                              vertical: LyraSpacing.sm,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  flex: 3,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        profile.displayName,
                                        style: LyraTypography.small(
                                          tokens,
                                        ).copyWith(color: tokens.text),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      Text(
                                        profile.modelId,
                                        style: LyraTypography.muted(
                                          tokens,
                                        ).copyWith(fontSize: 11.0),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                  ),
                                ),
                                Expanded(
                                  flex: 2,
                                  child: Text(
                                    profile.providerId,
                                    style: LyraTypography.small(
                                      tokens,
                                    ).copyWith(color: tokens.textMuted),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Expanded(
                                  flex: 2,
                                  child: Text(
                                    profile.isLocal
                                        ? '\$0.00 (Local)'
                                        : '\$${_formatUsdPer1m(profile.inputUsdPer1m)}',
                                    style: LyraTypography.small(
                                      tokens,
                                    ).copyWith(color: tokens.text),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Expanded(
                                  flex: 2,
                                  child: Text(
                                    profile.isLocal
                                        ? '\$0.00 (Local)'
                                        : '\$${_formatUsdPer1m(profile.outputUsdPer1m)}',
                                    style: LyraTypography.small(
                                      tokens,
                                    ).copyWith(color: tokens.text),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                SizedBox(
                                  width: actionsColumnWidth,
                                  child: () {
                                    final editLabel =
                                        'Edit pricing for ${profile.displayName}';
                                    final overridesBuiltIn = _isBuiltInOverride(
                                      profile,
                                    );
                                    final removeLabel = overridesBuiltIn
                                        ? 'Reset pricing for ${profile.displayName} to default'
                                        : 'Delete custom model ${profile.displayName}';
                                    return Row(
                                      mainAxisAlignment: MainAxisAlignment.end,
                                      children: [
                                        KeyedSubtree(
                                          key: ValueKey(
                                            'edit_model_${profile.key}',
                                          ),
                                          child: LyraTooltip(
                                            message: editLabel,
                                            child: LyraButton.ghost(
                                              size: LyraButtonSize.sm,
                                              width: 28,
                                              height: 28,
                                              padding: EdgeInsets.zero,
                                              onPressed: () =>
                                                  _openModelCostDialog(
                                                    existing: profile,
                                                  ),
                                              child: Icon(
                                                LucideIcons.pencil,
                                                size: 14.0,
                                                color: tokens.textMuted,
                                                semanticLabel: editLabel,
                                              ),
                                            ),
                                          ),
                                        ),
                                        if (profile.isCustom) ...[
                                          const SizedBox(width: LyraSpacing.sm),
                                          KeyedSubtree(
                                            key: ValueKey(
                                              'delete_model_${profile.key}',
                                            ),
                                            child: LyraTooltip(
                                              message: removeLabel,
                                              child: LyraButton.ghost(
                                                size: LyraButtonSize.sm,
                                                width: 28,
                                                height: 28,
                                                padding: EdgeInsets.zero,
                                                onPressed: () =>
                                                    _confirmDeleteCustomModel(
                                                      profile,
                                                    ),
                                                child: Icon(
                                                  overridesBuiltIn
                                                      ? LucideIcons.rotateCcw
                                                      : LucideIcons.trash2,
                                                  size: 14.0,
                                                  color: overridesBuiltIn
                                                      ? tokens.textMuted
                                                      : tokens.destructive,
                                                  semanticLabel: removeLabel,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    );
                                  }(),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _PrivacyNoticeBox extends StatelessWidget {
  final LyraThemeTokens tokens;
  final PathContextMode pathContextMode;

  const _PrivacyNoticeBox({
    required this.tokens,
    required this.pathContextMode,
  });

  @override
  Widget build(BuildContext context) {
    final pathScopeText = pathContextMode == PathContextMode.full
        ? 'full file paths/filenames'
        : 'relative file paths/filenames';
    return Container(
      padding: const EdgeInsets.all(LyraSpacing.md),
      decoration: BoxDecoration(
        color: tokens.secondary.withValues(alpha: 0.45),
        borderRadius: LyraRadius.mdRadius,
        border: Border.all(color: tokens.borderSubtle, width: 1.0),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(LucideIcons.shield, size: 16.0, color: tokens.textMuted),
          const SizedBox(width: LyraSpacing.sm),
          Expanded(
            child: Text(
              'Privacy notice: Cloud LLM providers receive only text metadata, $pathScopeText, and candidate library names for grounding. Audio files are never uploaded.',
              key: const ValueKey('ai_privacy_notice_text'),
              style: LyraTypography.small(
                tokens,
              ).copyWith(color: tokens.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}

class _LabeledField extends StatelessWidget {
  final String label;
  final LyraThemeTokens tokens;
  final Widget child;

  const _LabeledField({
    required this.label,
    required this.tokens,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: LyraTypography.small(
            tokens,
          ).copyWith(fontWeight: FontWeight.w500, color: tokens.textMuted),
        ),
        const SizedBox(height: LyraSpacing.xs),
        child,
      ],
    );
  }
}

class _ModelCostEditorDialog extends StatefulWidget {
  final LyraThemeTokens tokens;
  final ModelCostProfile? existing;

  const _ModelCostEditorDialog({required this.tokens, this.existing});

  @override
  State<_ModelCostEditorDialog> createState() => _ModelCostEditorDialogState();
}

class _ModelCostEditorDialogState extends State<_ModelCostEditorDialog> {
  static const double _maxUsdPer1m = 1000000.0;

  late final TextEditingController _providerController;
  late final TextEditingController _modelIdController;
  late final TextEditingController _displayNameController;
  late final TextEditingController _inputCostController;
  late final TextEditingController _outputCostController;
  late bool _isLocal;
  String? _errorText;

  bool get _isProviderForceLocal =>
      ModelCostRegistry.isLocalProvider(_providerController.text);
  bool get _effectiveIsLocal => _isProviderForceLocal || _isLocal;

  void _onProviderTextChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _providerController = TextEditingController(text: e?.providerId ?? 'openai')
      ..addListener(_onProviderTextChanged);
    _modelIdController = TextEditingController(text: e?.modelId ?? '');
    _displayNameController = TextEditingController(text: e?.displayName ?? '');
    _inputCostController = TextEditingController(
      text: _formatUsdPer1m(e?.inputUsdPer1m ?? 0.0),
    );
    _outputCostController = TextEditingController(
      text: _formatUsdPer1m(e?.outputUsdPer1m ?? 0.0),
    );
    _isLocal =
        e != null &&
        !ModelCostRegistry.isLocalProvider(e.providerId) &&
        e.isLocal;
  }

  @override
  void dispose() {
    _providerController.removeListener(_onProviderTextChanged);
    _providerController.dispose();
    _modelIdController.dispose();
    _displayNameController.dispose();
    _inputCostController.dispose();
    _outputCostController.dispose();
    super.dispose();
  }

  void _save() {
    final provider = _providerController.text.trim().toLowerCase();
    final modelId = _modelIdController.text.trim();
    if (provider.isEmpty || modelId.isEmpty) {
      setState(() => _errorText = 'Provider and Model ID are required.');
      return;
    }

    final effectiveLocal = _effectiveIsLocal;
    double inputCost = 0.0;
    double outputCost = 0.0;
    if (!effectiveLocal) {
      final parsedInput = double.tryParse(_inputCostController.text.trim());
      final parsedOutput = double.tryParse(_outputCostController.text.trim());
      if (parsedInput == null ||
          !parsedInput.isFinite ||
          parsedInput < 0 ||
          parsedOutput == null ||
          !parsedOutput.isFinite ||
          parsedOutput < 0) {
        setState(
          () => _errorText =
              'Input and Output costs must be valid non-negative numbers.',
        );
        return;
      }
      if (parsedInput > _maxUsdPer1m || parsedOutput > _maxUsdPer1m) {
        setState(
          () => _errorText =
              'Input and Output costs must be between 0.00 and 1000000.00 USD per 1M tokens.',
        );
        return;
      }
      inputCost = parsedInput;
      outputCost = parsedOutput;
    }

    Navigator.of(context).pop(
      ModelCostProfile(
        providerId: provider,
        modelId: modelId,
        displayName: _displayNameController.text.trim().isEmpty
            ? '$provider — $modelId'
            : _displayNameController.text.trim(),
        inputUsdPer1m: inputCost,
        outputUsdPer1m: outputCost,
        isLocal: effectiveLocal,
        isCustom: true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final isEditing = widget.existing != null;
    final forceLocal = _isProviderForceLocal;
    final effectiveLocal = _effectiveIsLocal;
    final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
    final availableHeight =
        MediaQuery.sizeOf(context).height - viewInsetsBottom;
    final maxDialogHeight = (availableHeight * 0.85).clamp(0.0, 640.0);
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final clampedScale = textScale.clamp(1.0, 2.5);
    final scaledMdButtonHeight = _scaledButtonHeight(context, 40.0);

    return AnimatedPadding(
      padding: EdgeInsets.only(bottom: viewInsetsBottom),
      duration: _resolveAnimationDuration(context, LyraAnimation.fast),
      curve: Curves.easeInOutCubic,
      child: MediaQuery.removeViewInsets(
        context: context,
        removeBottom: true,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: LyraSpacing.md),
            child: Center(
              child: LyraDialog(
                constraints: BoxConstraints(
                  maxWidth: 460,
                  maxHeight: maxDialogHeight,
                ),
                title: Text(
                  isEditing ? 'Edit Model Cost' : 'Add Custom Model',
                  style: LyraTypography.h3(tokens),
                ),
                description: Text(
                  'Configure USD per 1M tokens for adaptive routing cost ratios.',
                  style: LyraTypography.muted(tokens),
                ),
                actions: [
                  _wrapDialogActions(context, [
                    LyraButton.ghost(
                      key: const ValueKey('custom_model_cancel_btn'),
                      height: scaledMdButtonHeight,
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Flexible(
                        child: Text(
                          'Cancel',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    LyraButton.primary(
                      key: const ValueKey('custom_model_save_btn'),
                      height: scaledMdButtonHeight,
                      onPressed: _save,
                      child: const Flexible(
                        child: Text(
                          'Save Model',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ], dialogMaxWidth: 460.0),
                ],
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: LyraSpacing.sm),
                      _LabeledField(
                        label: 'Provider ID',
                        tokens: tokens,
                        child: LyraInput(
                          key: const ValueKey('custom_model_provider_input'),
                          controller: _providerController,
                          placeholder: 'openai, gemini, ollama, deepseek...',
                          onSubmitted: (_) => _save(),
                        ),
                      ),
                      const SizedBox(height: LyraSpacing.sm),
                      _LabeledField(
                        label: 'Model ID',
                        tokens: tokens,
                        child: LyraInput(
                          key: const ValueKey('custom_model_id_input'),
                          controller: _modelIdController,
                          placeholder: 'e.g. gpt-4.1-mini',
                          onSubmitted: (_) => _save(),
                        ),
                      ),
                      const SizedBox(height: LyraSpacing.sm),
                      _LabeledField(
                        label: 'Display Name',
                        tokens: tokens,
                        child: LyraInput(
                          key: const ValueKey('custom_model_name_input'),
                          controller: _displayNameController,
                          placeholder: 'e.g. OpenAI — GPT-4.1 mini',
                          onSubmitted: (_) => _save(),
                        ),
                      ),
                      const SizedBox(height: LyraSpacing.sm),
                      SettingsRow(
                        title: 'Local Model (\$0)',
                        description: forceLocal
                            ? 'Local providers are always priced at \$0.00.'
                            : null,
                        tokens: tokens,
                        trailing: LyraSwitch(
                          key: const ValueKey('custom_model_local_switch'),
                          value: effectiveLocal,
                          enabled: !forceLocal,
                          onChanged: forceLocal
                              ? null
                              : (value) => setState(() => _isLocal = value),
                        ),
                      ),
                      if (!effectiveLocal) ...[
                        const SizedBox(height: LyraSpacing.sm),
                        LayoutBuilder(
                          builder: (context, constraints) {
                            final inputCostField = _LabeledField(
                              label: 'Input USD / 1M',
                              tokens: tokens,
                              child: LyraInput(
                                key: const ValueKey('custom_model_input_cost'),
                                controller: _inputCostController,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                inputFormatters: <TextInputFormatter>[
                                  _SettingsAiSectionState._nonNegativeDecimalFormatter(),
                                ],
                                onSubmitted: (_) => _save(),
                              ),
                            );
                            final outputCostField = _LabeledField(
                              label: 'Output USD / 1M',
                              tokens: tokens,
                              child: LyraInput(
                                key: const ValueKey('custom_model_output_cost'),
                                controller: _outputCostController,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                inputFormatters: <TextInputFormatter>[
                                  _SettingsAiSectionState._nonNegativeDecimalFormatter(),
                                ],
                                onSubmitted: (_) => _save(),
                              ),
                            );
                            if (constraints.maxWidth < 360.0 * clampedScale) {
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  inputCostField,
                                  const SizedBox(height: LyraSpacing.sm),
                                  outputCostField,
                                ],
                              );
                            }
                            return Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(child: inputCostField),
                                const SizedBox(width: LyraSpacing.md),
                                Expanded(child: outputCostField),
                              ],
                            );
                          },
                        ),
                      ],
                      if (_errorText != null) ...[
                        const SizedBox(height: LyraSpacing.sm),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              LucideIcons.triangleAlert,
                              size: 14.0,
                              color: tokens.destructive,
                            ),
                            const SizedBox(width: LyraSpacing.xs),
                            Expanded(
                              child: Text(
                                _errorText!,
                                key: const ValueKey('custom_model_error_text'),
                                style: LyraTypography.small(
                                  tokens,
                                ).copyWith(color: tokens.destructive),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ConditionalAnimatedSize extends StatelessWidget {
  final Duration duration;
  final Curve curve;
  final AlignmentGeometry alignment;
  final Widget child;

  const _ConditionalAnimatedSize({
    required this.duration,
    required this.curve,
    required this.alignment,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    if (duration == Duration.zero) {
      return child;
    }
    return AnimatedSize(
      duration: duration,
      curve: curve,
      alignment: alignment,
      child: child,
    );
  }
}

Duration _resolveAnimationDuration(BuildContext context, Duration base) {
  final disableAnimations =
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  final performance = LyraDesignSystemScope.maybeOf(context)?.performance;
  if (performance != null) {
    return performance.duration(
      base,
      systemDisableAnimations: disableAnimations,
    );
  }
  return disableAnimations ? Duration.zero : base;
}

double? _scaledButtonHeight(BuildContext context, double baseHeight) {
  final textScale = MediaQuery.textScalerOf(context).scale(1.0);
  if (textScale <= 1.0) return null;
  final clampedScale = textScale.clamp(1.0, 2.5);
  // Scale only the text line-height portion (~20px at 1.0x for 14px * 1.4
  // button text) so vertical padding stays constant: avoids both vertical
  // clipping at 2.0x/2.5x and vertical dialog overflow on compact mobile
  // viewports with soft keyboards.
  return baseHeight + 20.0 * (clampedScale - 1.0);
}

Widget _wrapDialogActions(
  BuildContext context,
  List<Widget> actions, {
  required double dialogMaxWidth,
}) {
  final mq = MediaQuery.maybeOf(context);
  final availableDialogWidth = mq != null
      ? (mq.size.width - mq.padding.horizontal - LyraSpacing.md * 2).clamp(
          0.0,
          dialogMaxWidth,
        )
      : dialogMaxWidth;
  final maxRowWidth = (availableDialogWidth - 48.0).clamp(0.0, double.infinity);
  return ConstrainedBox(
    constraints: BoxConstraints(maxWidth: maxRowWidth),
    child: Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: LyraSpacing.sm,
      runSpacing: LyraSpacing.sm,
      children: actions,
    ),
  );
}

String _formatEditableDecimal(double value) {
  if (!value.isFinite || value == 0.0) return '0.00';
  final fixed2 = value.toStringAsFixed(2);
  final parsed2 = double.parse(fixed2);
  if (parsed2 != 0.0 && (parsed2 - value).abs() < 1e-9) {
    return fixed2;
  }
  var formatted = value.toStringAsFixed(6).replaceFirst(RegExp(r'0+$'), '');
  final parsed = double.tryParse(formatted);
  if (parsed == null || parsed == 0.0 || (parsed - value).abs() >= 1e-12) {
    formatted = value.toStringAsFixed(12).replaceFirst(RegExp(r'0+$'), '');
    final parsed12 = double.tryParse(formatted);
    if (parsed12 == null ||
        parsed12 == 0.0 ||
        (parsed12 - value).abs() >= 1e-15) {
      formatted = value.toStringAsFixed(20).replaceFirst(RegExp(r'0+$'), '');
    }
  }
  if (formatted.endsWith('.')) {
    formatted = '${formatted}00';
  }
  return formatted;
}

String _formatUsdPer1m(double value) {
  if (!value.isFinite || value <= 0.0) return '0.00';
  return _formatEditableDecimal(value);
}
