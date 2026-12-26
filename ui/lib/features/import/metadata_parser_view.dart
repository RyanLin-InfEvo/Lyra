// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/utils/unicode_normalizer.dart';
import '../../design_system/contracts/lyra_contracts.dart';
import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_button.dart';
import '../../design_system/widgets/lyra_checkbox.dart';
import '../../design_system/widgets/lyra_input.dart';
import '../../design_system/widgets/lyra_spinner.dart';
import '../../design_system/widgets/lyra_switch.dart';
import '../../design_system/widgets/lyra_tooltip.dart';
import '../common/artist_autocomplete_input.dart';
import '../common/metadata_autocomplete_field.dart';
import '../metadata_engine/adaptive_triage_router.dart';
import '../metadata_engine/ai_assistant_settings.dart';
import '../metadata_engine/deterministic_metadata_gate.dart';
import '../metadata_engine/llm_metadata_parser_service.dart';
import '../metadata_engine/model_cost_registry.dart';
import '../models/artist_governance.dart';
import 'ai_request_inspector_dialog.dart';
import 'metadata_parser_models.dart';

export 'metadata_parser_models.dart';

const String _kTriageDisabledKey = '__triage_off__';

/// Reusable metadata recognition, cost-preview, and side-by-side diff view.
///
/// Works seamlessly offline (Tier 0 deterministic gate + manual editing) and
/// optionally orchestrates Tier 1 Adaptive Triage + Tier 2 LLM Parsing when AI
/// is enabled in [aiSettingsController].
class MetadataParserView extends StatefulWidget {
  final List<MetadataProbeItem> items;
  final KnownLibraryContext libraryContext;
  final AiAssistantSettingsController? aiSettingsController;
  final LlmMetadataParserService? parserService;
  final AdaptiveTriageRouter? triageRouter;
  final String? commonRoot;
  final bool groupByTopLevelFolder;
  final ValueChanged<bool>? onGroupByTopLevelFolderChanged;
  final ValueChanged<List<MetadataProposalDraft>>? onDraftsChanged;
  final Map<String, MetadataProposalDraft>? initialDrafts;
  final TriageBatchExecutor? customTriageExecutor;
  final ParserBatchExecutor<ParsedMetadataProposal>? customParserExecutor;

  /// Optional per-item technical summary line (e.g. `FLAC • 96 kHz / 24-bit`).
  final Map<String, String> itemSubtitles;

  /// Optional status indicator map for items already imported or failed.
  final Map<String, String> itemStatusLabels;

  /// Item IDs that are already imported or currently importing and must not be
  /// edited, toggled, reverted, or re-sent to AI parsing.
  final Set<String> lockedItemIds;

  /// When true, renders the diff list with `shrinkWrap: true` and disables
  /// inner scrolling so the parent scroll view controls vertical scroll.
  final bool shrinkWrap;

  /// When true, disables approval checkboxes and AI/revert mutations while a
  /// parent import execution batch is running.
  final bool isImporting;

  /// Notifies the parent whenever an AI batch or single-row parse run starts
  /// or finishes (`_isRunning || _runningSingleItemId != null`).
  final ValueChanged<bool>? onParsingStateChanged;

  /// Optional callback to navigate directly to Settings → AI Assistant.
  final VoidCallback? onOpenAiSettings;

  /// Optional callback to remove an individual staged item from the queue.
  final ValueChanged<String>? onRemoveItem;

  /// Optional top-level folder filter applied when [groupByTopLevelFolder] is active.
  final String? activeFolderFilter;

  /// Optional callback to clear [activeFolderFilter].
  final VoidCallback? onClearFolderFilter;

  /// Optional externally managed set of collapsed top-level folder group keys.
  final Set<String>? collapsedFolders;

  /// Optional callback invoked when a folder group header's collapse state toggles.
  final ValueChanged<String>? onToggleFolderCollapsed;

  /// Optional callback invoked when Collapse All / Expand All is clicked.
  final ValueChanged<bool>? onSetAllFoldersCollapsed;

  const MetadataParserView({
    super.key,
    required this.items,
    this.libraryContext = KnownLibraryContext.empty,
    this.aiSettingsController,
    this.parserService,
    this.triageRouter,
    this.commonRoot,
    this.groupByTopLevelFolder = true,
    this.onGroupByTopLevelFolderChanged,
    this.onDraftsChanged,
    this.initialDrafts,
    this.customTriageExecutor,
    this.customParserExecutor,
    this.itemSubtitles = const <String, String>{},
    this.itemStatusLabels = const <String, String>{},
    this.lockedItemIds = const <String>{},
    this.shrinkWrap = false,
    this.isImporting = false,
    this.onParsingStateChanged,
    this.onOpenAiSettings,
    this.onRemoveItem,
    this.activeFolderFilter,
    this.onClearFolderFilter,
    this.collapsedFolders,
    this.onToggleFolderCollapsed,
    this.onSetAllFoldersCollapsed,
  });

  @override
  State<MetadataParserView> createState() => MetadataParserViewState();
}

class _RowControllers {
  final TextEditingController title;
  final TextEditingController album;
  final TextEditingController work;
  final TextEditingController trackNumber;
  final TextEditingController newArtist;
  final FocusNode albumFocusNode;
  final FocusNode workFocusNode;
  final FocusNode newArtistFocusNode;

  _RowControllers({
    required String titleText,
    required String albumText,
    required String workText,
    required String trackNumberText,
  }) : title = TextEditingController(text: titleText),
       album = TextEditingController(text: albumText),
       work = TextEditingController(text: workText),
       trackNumber = TextEditingController(text: trackNumberText),
       newArtist = TextEditingController(),
       albumFocusNode = FocusNode(),
       workFocusNode = FocusNode(),
       newArtistFocusNode = FocusNode();

  void syncFromDraft(MetadataProposalDraft draft) {
    final nextTitle = draft.title ?? '';
    if (title.text != nextTitle) title.text = nextTitle;
    final nextAlbum = draft.album ?? '';
    if (album.text != nextAlbum) album.text = nextAlbum;
    final nextWork = draft.work ?? '';
    if (work.text != nextWork) work.text = nextWork;
    final nextTrackNum = (draft.trackNumber != null && draft.trackNumber! >= 1)
        ? draft.trackNumber.toString()
        : '';
    if (trackNumber.text != nextTrackNum) trackNumber.text = nextTrackNum;
  }

  void dispose() {
    title.dispose();
    album.dispose();
    work.dispose();
    trackNumber.dispose();
    newArtist.dispose();
    albumFocusNode.dispose();
    workFocusNode.dispose();
    newArtistFocusNode.dispose();
  }
}

class MetadataParserViewState extends State<MetadataParserView> {
  static const DeterministicMetadataGate _gate = DeterministicMetadataGate();

  late AdaptiveTriageRouter _router;
  late LlmMetadataParserService _parserService;
  late bool _ownsParserService;

  List<MetadataProbeItem> _activeItems = const <MetadataProbeItem>[];
  final Map<String, MetadataProposalDraft> _draftsById =
      <String, MetadataProposalDraft>{};
  final Map<String, _RowControllers> _controllersById =
      <String, _RowControllers>{};
  final ModelCostRegistry _fallbackCostRegistry = ModelCostRegistry();

  late bool _groupByTopLevelFolder;
  MetadataParseScope _scope = MetadataParseScope.tier0AmbiguousOnly;
  String? _lastSelectionAnchorItemId;
  final Set<String> _localCollapsedFolders = <String>{};

  Set<String> get _effectiveCollapsedFolders =>
      widget.collapsedFolders ?? _localCollapsedFolders;

  void _toggleFolderCollapsed(String groupKey) {
    if (widget.onToggleFolderCollapsed != null) {
      widget.onToggleFolderCollapsed!(groupKey);
      return;
    }
    setState(() {
      if (!_localCollapsedFolders.add(groupKey)) {
        _localCollapsedFolders.remove(groupKey);
      }
    });
  }

  void _setAllFoldersCollapsed(bool collapsed, Iterable<String> groupKeys) {
    if (widget.onSetAllFoldersCollapsed != null) {
      widget.onSetAllFoldersCollapsed!(collapsed);
      return;
    }
    setState(() {
      if (collapsed) {
        _localCollapsedFolders.addAll(groupKeys);
      } else {
        _localCollapsedFolders.clear();
      }
    });
  }

  /// Includes or excludes all unlocked tracks belonging to top-level folder
  /// [groupKey]. Exposed for parent workspace folder capsule actions.
  void setGroupInclusion(String groupKey, bool included) {
    if (!_groupByTopLevelFolder || _activeItems.isEmpty) return;
    final grouped = _router.groupCandidates(
      _activeItems,
      groupByTopLevelFolder: true,
      commonRoot: widget.commonRoot,
    );
    final items = grouped[groupKey];
    if (items == null || items.isEmpty) return;
    _setInclusionForItemIds(items.map((item) => item.itemId), included);
  }

  String _selectedTriageKey = _kTriageDisabledKey;
  String _selectedParserKey = '';
  String? _lastSettingsTriageKey;
  String? _lastSettingsParserKey;

  bool _isRunning = false;
  String? _runningSingleItemId;
  bool _lastNotifiedParsingState = false;
  bool _hasNotifiedActiveSubscriber = false;
  ValueChanged<bool>? _pendingDetachCallback;
  CancellationToken? _activeToken;
  CancellationToken? _singleRowToken;
  final Set<String> _staleInFlightBatchIds = <String>{};
  final Set<String> _pendingDeferredSyncIds = <String>{};
  bool _deferredSyncScheduled = false;

  bool get _isAnyParsingActive => _isRunning || _runningSingleItemId != null;

  void _notifyParsingStateIfChanged() {
    final active = _isAnyParsingActive;
    if (active != _lastNotifiedParsingState) {
      _lastNotifiedParsingState = active;
      if (active) {
        _pendingDetachCallback = null;
        final cb = widget.onParsingStateChanged;
        if (cb != null) {
          _hasNotifiedActiveSubscriber = true;
          cb(true);
        } else {
          _hasNotifiedActiveSubscriber = false;
        }
      } else {
        final detached = _pendingDetachCallback;
        _pendingDetachCallback = null;
        if (_hasNotifiedActiveSubscriber) {
          _hasNotifiedActiveSubscriber = false;
          (widget.onParsingStateChanged ?? detached)?.call(false);
        }
      }
    }
  }

  TriageProgressEvent? _lastProgress;
  String? _runError;

  /// Completed proposals staged when a run is cancelled mid-flight so the user
  /// can choose to apply them or discard them.
  List<ParsedMetadataProposal> _pendingCancelledProposals =
      const <ParsedMetadataProposal>[];

  ModelCostRegistry get _costRegistry =>
      widget.aiSettingsController?.costRegistry ?? _fallbackCostRegistry;

  Set<String> _knownNormalizedArtistNames() {
    final names = <String>{};
    for (final raw in widget.libraryContext.artistNames) {
      final normalized = normalizeArtistName(raw);
      if (normalized.isNotEmpty) {
        names.add(normalized);
      }
    }
    return names;
  }

  List<ParsedMetadataProposal> get _applicablePendingCancelledProposals {
    if (_pendingCancelledProposals.isEmpty) {
      return const <ParsedMetadataProposal>[];
    }
    return _pendingCancelledProposals
        .where(
          (p) =>
              _draftsById.containsKey(p.itemId) &&
              !widget.lockedItemIds.contains(p.itemId),
        )
        .toList();
  }

  static bool _setsEqual(Set<String> a, Set<String> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (final item in a) {
      if (!b.contains(item)) return false;
    }
    return true;
  }

  static bool _libraryContextEquals(
    KnownLibraryContext a,
    KnownLibraryContext b,
  ) {
    if (identical(a, b)) return true;
    if (!_setsEqual(a.albums.toSet(), b.albums.toSet()) ||
        !_setsEqual(a.works.toSet(), b.works.toSet())) {
      return false;
    }
    final aArtists = a.artistNames.toList(growable: false);
    final bArtists = b.artistNames.toList(growable: false);
    if (aArtists.length != bArtists.length) return false;
    for (final name in aArtists) {
      if (b.matchArtistName(name) != name) return false;
    }
    final aAliases = a.normalizedAliases;
    final bAliases = b.normalizedAliases;
    if (aAliases.length != bAliases.length) return false;
    for (final entry in aAliases.entries) {
      final other = bAliases[entry.key];
      if (other == null || !_setsEqual(entry.value.toSet(), other.toSet())) {
        return false;
      }
    }
    return true;
  }

  static String _sanitizeErrorMessage(Object error) {
    var msg = error.toString().trim();
    const prefixes = <String>[
      'Exception: ',
      'StateError: ',
      'Bad state: ',
      'FormatException: ',
    ];
    var stripped = true;
    while (stripped) {
      stripped = false;
      for (final prefix in prefixes) {
        if (msg.startsWith(prefix)) {
          msg = msg.substring(prefix.length).trim();
          stripped = true;
        }
      }
    }
    msg = msg.replaceAll(
      RegExp(r'Bearer(?:\s+|[:=]\s*)[A-Za-z0-9._\-+/=]+', caseSensitive: false),
      'Bearer [REDACTED]',
    );
    msg = msg.replaceAll(
      RegExp(
        r'(?<![A-Za-z0-9-])(?:sk-[A-Za-z0-9_\-]{8,}|gsk_[A-Za-z0-9_\-]{8,}|AIza[0-9A-Za-z_\-]{16,}|ya29\.[A-Za-z0-9._\-]+|eyJ[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+)\b',
      ),
      '[REDACTED]',
    );
    msg = msg.replaceAllMapped(
      RegExp(
        r'([?&](?:key|api[-_]?key|token|access[-_]?token|refresh[-_]?token|id[-_]?token|auth[-_]?token|client[-_]?secret|secret|password)=)[^&\s]+',
        caseSensitive: false,
      ),
      (m) => '${m.group(1)}[REDACTED]',
    );
    msg = msg.replaceAllMapped(
      RegExp(
        r'((?:x-goog-api-key|x-api-key)\s*[:=]\s*)[^\s,;]+',
        caseSensitive: false,
      ),
      (m) => '${m.group(1)}[REDACTED]',
    );
    msg = msg.replaceAllMapped(
      RegExp(r'((?:set-)?cookie\s*[:=]\s*)[^\r\n]+', caseSensitive: false),
      (m) => '${m.group(1)}[REDACTED]',
    );
    msg = msg.replaceAllMapped(
      RegExp(
        r'(authorization\s*[:=]\s*)(?!Bearer\s+\[REDACTED\])[^\r\n;]+',
        caseSensitive: false,
      ),
      (m) => '${m.group(1)}[REDACTED]',
    );
    msg = msg.replaceAllMapped(
      RegExp(
        r'("(?:api[-_]?key|access[-_]?token|refresh[-_]?token|id[-_]?token|auth[-_]?token|token|secret|client[-_]?secret|password|authorization|proxy-authorization|x-api-key|x-goog-api-key|cookie)"\s*:\s*")(?:\\.|[^"\\])+(")',
        caseSensitive: false,
      ),
      (m) => '${m.group(1)}[REDACTED]${m.group(2)}',
    );
    msg = msg.replaceAllMapped(
      RegExp(
        r'(\\"(?:api[-_]?key|access[-_]?token|refresh[-_]?token|id[-_]?token|auth[-_]?token|token|secret|client[-_]?secret|password|authorization|proxy-authorization|x-api-key|x-goog-api-key|cookie)\\"\s*:\s*\\")(?:\\\\\\\\|\\\\\\[^\\]|\\\\[^"\\]|\\[^"\\]|[^"\\])+?(\\")',
        caseSensitive: false,
      ),
      (m) => '${m.group(1)}[REDACTED]${m.group(2)}',
    );
    msg = msg.replaceAllMapped(
      RegExp(
        r"('(?:api[-_]?key|access[-_]?token|refresh[-_]?token|id[-_]?token|auth[-_]?token|token|secret|client[-_]?secret|password|authorization|proxy-authorization|x-api-key|x-goog-api-key|cookie)'\s*:\s*')(?:\\.|[^'\\])+(')",
        caseSensitive: false,
      ),
      (m) => '${m.group(1)}[REDACTED]${m.group(2)}',
    );
    msg = msg.replaceAllMapped(
      RegExp(
        r'''(?<![A-Za-z0-9_-])((?:api[-_]?key|access[-_]?token|refresh[-_]?token|id[-_]?token|auth[-_]?token|token|secret|client[-_]?secret|password)\s*[:=]\s*)(?!\[REDACTED\])([^\s,;}\x27"\]]+)''',
        caseSensitive: false,
      ),
      (m) => '${m.group(1)}[REDACTED]',
    );
    msg = msg.replaceAllMapped(
      RegExp(r'(https?://)[^/\s]+@', caseSensitive: false),
      (m) => '${m.group(1)}[REDACTED]@',
    );
    if (msg.length > 320) {
      var cut = 317;
      final lastUnit = msg.codeUnitAt(cut - 1);
      if (lastUnit >= 0xD800 && lastUnit <= 0xDBFF) {
        cut--;
      }
      msg = '${msg.substring(0, cut)}...';
    }
    return msg.isEmpty ? 'Metadata parser request failed.' : msg;
  }

  static final TextInputFormatter _stripNulFormatter =
      TextInputFormatter.withFunction((oldValue, newValue) {
        if (!newValue.text.contains('\x00')) return newValue;
        final cleaned = newValue.text.replaceAll('\x00', '');
        final rawEnd = newValue.selection.end.clamp(0, newValue.text.length);
        var nulsBeforeCursor = 0;
        for (var i = 0; i < rawEnd; i++) {
          if (newValue.text.codeUnitAt(i) == 0) nulsBeforeCursor++;
        }
        final nextOffset = (rawEnd - nulsBeforeCursor).clamp(0, cleaned.length);
        return TextEditingValue(
          text: cleaned,
          selection: TextSelection.collapsed(offset: nextOffset),
        );
      });

  static final TextInputFormatter _positiveTrackNumberFormatter =
      TextInputFormatter.withFunction((oldValue, newValue) {
        final digitsOnly = newValue.text.replaceAll(RegExp(r'[^0-9]'), '');
        final stripped = digitsOnly.replaceFirst(RegExp(r'^0+'), '');
        if (stripped.isNotEmpty && int.tryParse(stripped) == null) {
          return oldValue;
        }
        if (stripped == newValue.text) return newValue;
        final leadingZeros = digitsOnly.length - stripped.length;
        final rawEnd = newValue.selection.end.clamp(0, newValue.text.length);
        var digitsBeforeCursor = 0;
        for (var i = 0; i < rawEnd; i++) {
          final code = newValue.text.codeUnitAt(i);
          if (code >= 0x30 && code <= 0x39) {
            digitsBeforeCursor++;
          }
        }
        final nextOffset = (digitsBeforeCursor - leadingZeros).clamp(
          0,
          stripped.length,
        );
        return TextEditingValue(
          text: stripped,
          selection: TextSelection.collapsed(offset: nextOffset),
        );
      });

  bool get _isAiEnabled {
    final settingsEnabled =
        widget.aiSettingsController?.settings.enabled ?? false;
    return settingsEnabled || widget.customParserExecutor != null;
  }

  @override
  void initState() {
    super.initState();
    _router = widget.triageRouter ?? AdaptiveTriageRouter();
    _ownsParserService = widget.parserService == null;
    _parserService = widget.parserService ?? LlmMetadataParserService();
    _groupByTopLevelFolder = widget.groupByTopLevelFolder;

    widget.aiSettingsController?.addListener(_onAiSettingsChanged);
    _seedModelSelectionsFromSettings();
    _syncItemsAndDrafts(notifyParent: false);
    if (widget.onDraftsChanged != null && _draftsById.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _emitDraftsChanged();
      });
    }
  }

  @override
  void didUpdateWidget(covariant MetadataParserView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.triageRouter != widget.triageRouter) {
      _activeToken?.cancel();
      _router = widget.triageRouter ?? AdaptiveTriageRouter();
    }
    if (oldWidget.parserService != widget.parserService) {
      _activeToken?.cancel();
      _singleRowToken?.cancel();
      if (_ownsParserService) {
        _parserService.dispose();
      }
      _ownsParserService = widget.parserService == null;
      _parserService = widget.parserService ?? LlmMetadataParserService();
    }
    if (oldWidget.aiSettingsController != widget.aiSettingsController) {
      _activeToken?.cancel();
      _singleRowToken?.cancel();
      oldWidget.aiSettingsController?.removeListener(_onAiSettingsChanged);
      widget.aiSettingsController?.addListener(_onAiSettingsChanged);
      _seedModelSelectionsFromSettings();
    }
    if (oldWidget.customTriageExecutor != widget.customTriageExecutor) {
      _activeToken?.cancel();
    }
    if (oldWidget.customParserExecutor != widget.customParserExecutor) {
      _activeToken?.cancel();
      _singleRowToken?.cancel();
    }
    if (oldWidget.onParsingStateChanged != null &&
        widget.onParsingStateChanged == null &&
        _lastNotifiedParsingState &&
        _hasNotifiedActiveSubscriber) {
      final prevCb = oldWidget.onParsingStateChanged!;
      _pendingDetachCallback = prevCb;
      Future.microtask(() {
        if (identical(_pendingDetachCallback, prevCb)) {
          _pendingDetachCallback = null;
          if (_hasNotifiedActiveSubscriber &&
              (!mounted || widget.onParsingStateChanged == null)) {
            _hasNotifiedActiveSubscriber = false;
            prevCb(false);
          }
        }
      });
    } else if (widget.onParsingStateChanged != null) {
      _pendingDetachCallback = null;
    }
    if (!oldWidget.isImporting && widget.isImporting) {
      _activeToken?.cancel();
      _singleRowToken?.cancel();
    }
    if (!_setsEqual(oldWidget.lockedItemIds, widget.lockedItemIds)) {
      if (_runningSingleItemId != null &&
          widget.lockedItemIds.contains(_runningSingleItemId)) {
        _singleRowToken?.cancel();
      }
      if (_pendingCancelledProposals.isNotEmpty) {
        _pendingCancelledProposals = _pendingCancelledProposals
            .where((p) => !widget.lockedItemIds.contains(p.itemId))
            .toList();
      }
    }
    if (oldWidget.groupByTopLevelFolder != widget.groupByTopLevelFolder) {
      _groupByTopLevelFolder = widget.groupByTopLevelFolder;
    }
    final libraryContextChanged = !_libraryContextEquals(
      oldWidget.libraryContext,
      widget.libraryContext,
    );
    if (oldWidget.items != widget.items || libraryContextChanged) {
      final changed = _syncItemsAndDrafts(
        notifyParent: false,
        reevaluateUneditedTier0: libraryContextChanged,
        deferControllerSync: true,
      );
      if (changed && widget.onDraftsChanged != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _emitDraftsChanged();
        });
      }
    }
  }

  @override
  void dispose() {
    _activeToken?.cancel();
    _singleRowToken?.cancel();
    if (_lastNotifiedParsingState) {
      _lastNotifiedParsingState = false;
      if (_hasNotifiedActiveSubscriber) {
        _hasNotifiedActiveSubscriber = false;
        final onParsingStateChanged =
            widget.onParsingStateChanged ?? _pendingDetachCallback;
        _pendingDetachCallback = null;
        if (onParsingStateChanged != null) {
          Future.microtask(() => onParsingStateChanged(false));
        }
      } else {
        _pendingDetachCallback = null;
      }
    }
    widget.aiSettingsController?.removeListener(_onAiSettingsChanged);
    _pendingDeferredSyncIds.clear();
    _deferredSyncScheduled = false;
    for (final ctrl in _controllersById.values) {
      ctrl.dispose();
    }
    _controllersById.clear();
    if (_ownsParserService) {
      _parserService.dispose();
    }
    super.dispose();
  }

  void _onAiSettingsChanged() {
    if (!mounted) return;
    if (!_isAiEnabled) {
      _activeToken?.cancel();
      _singleRowToken?.cancel();
    }
    setState(() => _seedModelSelectionsFromSettings(preserveIfValid: true));
  }

  void _seedModelSelectionsFromSettings({bool preserveIfValid = false}) {
    final ctrl = widget.aiSettingsController;
    final profiles = _costRegistry.allProfiles;
    final validKeys = profiles.map((p) => p.key).toSet();

    if (ctrl != null) {
      final settingsParserKey = ctrl.activeParserProfile.key;
      final settingsParserChanged =
          _lastSettingsParserKey != null &&
          settingsParserKey != _lastSettingsParserKey;
      final keepParser =
          preserveIfValid &&
          !settingsParserChanged &&
          _selectedParserKey.isNotEmpty &&
          validKeys.contains(_selectedParserKey);
      if (!keepParser) {
        _selectedParserKey = settingsParserKey;
      }
      _lastSettingsParserKey = settingsParserKey;

      final settingsTriageKey =
          ctrl.activeTriageProfile?.key ?? _kTriageDisabledKey;
      final settingsTriageChanged =
          _lastSettingsTriageKey != null &&
          settingsTriageKey != _lastSettingsTriageKey;
      final keepTriage =
          preserveIfValid &&
          !settingsTriageChanged &&
          (_selectedTriageKey == _kTriageDisabledKey ||
              validKeys.contains(_selectedTriageKey));
      if (!keepTriage) {
        _selectedTriageKey = settingsTriageKey;
      }
      _lastSettingsTriageKey = settingsTriageKey;
    } else {
      _lastSettingsParserKey = null;
      _lastSettingsTriageKey = null;
      if (profiles.isNotEmpty &&
          (_selectedParserKey.isEmpty ||
              !validKeys.contains(_selectedParserKey))) {
        _selectedParserKey = profiles.first.key;
      }
    }
  }

  ModelCostProfile _resolveParserProfile() {
    for (final p in _costRegistry.allProfiles) {
      if (p.key == _selectedParserKey) return p;
    }
    final ctrl = widget.aiSettingsController;
    if (ctrl != null) return ctrl.activeParserProfile;
    return ModelCostRegistry.builtInProfiles.first;
  }

  ModelCostProfile? _resolveTriageProfile() {
    if (_selectedTriageKey == _kTriageDisabledKey) return null;
    for (final p in _costRegistry.allProfiles) {
      if (p.key == _selectedTriageKey) return p;
    }
    return widget.aiSettingsController?.activeTriageProfile;
  }

  bool _syncItemsAndDrafts({
    bool notifyParent = true,
    bool reevaluateUneditedTier0 = false,
    bool deferControllerSync = false,
  }) {
    final seenIds = <String>{};
    final dedupedItems = <MetadataProbeItem>[];
    for (final item in widget.items) {
      if (seenIds.add(item.itemId)) {
        dedupedItems.add(item);
      }
    }
    _activeItems = dedupedItems;
    final activeIds = seenIds;
    var changed = false;

    // Prune removed items and defer disposal of their text controllers until
    // after the current frame so active text fields never observe a disposed
    // controller during rebuild.
    final removedIds = _draftsById.keys
        .where((id) => !activeIds.contains(id))
        .toList();
    if (_runningSingleItemId != null &&
        removedIds.contains(_runningSingleItemId)) {
      _singleRowToken?.cancel();
    }
    if (_isRunning && removedIds.isNotEmpty) {
      _staleInFlightBatchIds.addAll(removedIds);
    }
    final removedControllers = <_RowControllers>[];
    for (final id in removedIds) {
      _draftsById.remove(id);
      final removedCtrl = _controllersById.remove(id);
      if (removedCtrl != null) {
        removedControllers.add(removedCtrl);
      }
      changed = true;
    }
    if (removedControllers.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final ctrl in removedControllers) {
          ctrl.dispose();
        }
      });
    }

    if (_pendingCancelledProposals.isNotEmpty) {
      final pruned = _pendingCancelledProposals
          .where(
            (p) =>
                activeIds.contains(p.itemId) &&
                !widget.lockedItemIds.contains(p.itemId),
          )
          .toList();
      if (pruned.length != _pendingCancelledProposals.length) {
        _pendingCancelledProposals = pruned;
        changed = true;
      }
    }

    // Add newly arriving items (or re-evaluate unedited Tier 0 drafts on context change).
    var addedDeferredSync = false;
    final staleMetadataIds = <String>{};
    for (final item in _activeItems) {
      final current = _draftsById[item.itemId];
      if (current != null) {
        final metadataChanged = _probeItemMetadataChanged(
          current.probeItem,
          item,
        );
        if (metadataChanged) {
          staleMetadataIds.add(item.itemId);
        }
        if ((reevaluateUneditedTier0 || metadataChanged) &&
            !widget.lockedItemIds.contains(item.itemId) &&
            !current.isFromAi &&
            !current.isManuallyEdited) {
          final fresh =
              MetadataProposalDraft.fromTier0(
                  probeItem: item,
                  gateResult: _gate.evaluate(
                    item,
                    context: widget.libraryContext,
                  ),
                )
                ..approved = current.approved
                ..selected = current.selected;
          _draftsById[item.itemId] = fresh;
          if (deferControllerSync) {
            _pendingDeferredSyncIds.add(item.itemId);
            addedDeferredSync = true;
          } else {
            _controllersById[item.itemId]?.syncFromDraft(fresh);
          }
          changed = true;
        } else if (metadataChanged ||
            (reevaluateUneditedTier0 &&
                !widget.lockedItemIds.contains(item.itemId))) {
          _draftsById[item.itemId] = _withUpdatedProbeItem(
            current,
            item,
            gateResult: _gate.evaluate(item, context: widget.libraryContext),
          );
          changed = true;
        }
        continue;
      }
      final existing = widget.initialDrafts?[item.itemId]?.snapshot();
      final draft = existing != null
          ? (_probeItemMetadataChanged(existing.probeItem, item)
                ? _withUpdatedProbeItem(
                    existing,
                    item,
                    gateResult: _gate.evaluate(
                      item,
                      context: widget.libraryContext,
                    ),
                  )
                : existing)
          : MetadataProposalDraft.fromTier0(
              probeItem: item,
              gateResult: _gate.evaluate(item, context: widget.libraryContext),
            );
      if (draft.trackNumber != null && draft.trackNumber! < 1) {
        draft.trackNumber = null;
      }
      _draftsById[item.itemId] = draft;
      _controllersById[item.itemId] = _RowControllers(
        titleText: draft.title ?? '',
        albumText: draft.album ?? '',
        workText: draft.work ?? '',
        trackNumberText: (draft.trackNumber != null && draft.trackNumber! >= 1)
            ? draft.trackNumber.toString()
            : '',
      );
      changed = true;
    }

    if (staleMetadataIds.isNotEmpty) {
      if (_runningSingleItemId != null &&
          staleMetadataIds.contains(_runningSingleItemId)) {
        _singleRowToken?.cancel();
      }
      if (_isRunning) {
        _staleInFlightBatchIds.addAll(staleMetadataIds);
      }
    }

    if (staleMetadataIds.isNotEmpty && _pendingCancelledProposals.isNotEmpty) {
      final pruned = _pendingCancelledProposals
          .where((p) => !staleMetadataIds.contains(p.itemId))
          .toList();
      if (pruned.length != _pendingCancelledProposals.length) {
        _pendingCancelledProposals = pruned;
        changed = true;
      }
    }

    if (addedDeferredSync && !_deferredSyncScheduled) {
      _deferredSyncScheduled = true;
      scheduleMicrotask(() {
        _deferredSyncScheduled = false;
        if (!mounted) {
          _pendingDeferredSyncIds.clear();
          return;
        }
        final idsToSync = _pendingDeferredSyncIds.toList(growable: false);
        _pendingDeferredSyncIds.clear();
        for (final id in idsToSync) {
          final latestDraft = _draftsById[id];
          if (latestDraft == null ||
              latestDraft.isManuallyEdited ||
              latestDraft.isFromAi) {
            continue;
          }
          _controllersById[id]?.syncFromDraft(latestDraft);
        }
      });
    }

    if (changed && notifyParent) {
      _emitDraftsChanged();
    }
    return changed;
  }

  static bool _probeItemMetadataChanged(
    MetadataProbeItem a,
    MetadataProbeItem b,
  ) {
    if (a.sourcePath != b.sourcePath ||
        a.relativePath != b.relativePath ||
        a.rawArtist != b.rawArtist ||
        a.rawTitle != b.rawTitle ||
        a.rawAlbum != b.rawAlbum ||
        a.albumArtist != b.albumArtist ||
        a.composer != b.composer ||
        a.trackNumber != b.trackNumber ||
        a.rawArtists.length != b.rawArtists.length) {
      return true;
    }
    for (var i = 0; i < a.rawArtists.length; i++) {
      if (a.rawArtists[i] != b.rawArtists[i]) return true;
    }
    return false;
  }

  static MetadataProposalDraft _withUpdatedProbeItem(
    MetadataProposalDraft current,
    MetadataProbeItem nextProbeItem, {
    GateEvaluationResult? gateResult,
  }) {
    return MetadataProposalDraft(
      probeItem: nextProbeItem,
      gateResult: gateResult ?? current.gateResult,
      title: current.title,
      album: current.album,
      work: current.work,
      trackNumber: current.trackNumber,
      artists: current.artists,
      aliasApprovals: current.aliasApprovals,
      approved: current.approved,
      selected: current.selected,
      isFromAi: current.isFromAi,
      isManuallyEdited: current.isManuallyEdited,
      confidence: current.confidence,
      aiReasoning: current.aiReasoning,
      warnings: current.warnings,
    );
  }

  void _emitDraftsChanged() {
    final ordered = <MetadataProposalDraft>[
      for (final item in _activeItems)
        if (_draftsById.containsKey(item.itemId))
          _draftsById[item.itemId]!.snapshot(),
    ];
    widget.onDraftsChanged?.call(ordered);
  }

  List<MetadataProbeItem> _candidateItemsForScope() {
    final out = <MetadataProbeItem>[];
    for (final item in _activeItems) {
      if (widget.lockedItemIds.contains(item.itemId)) continue;
      final draft = _draftsById[item.itemId];
      if (draft == null) continue;
      switch (_scope) {
        case MetadataParseScope.all:
          out.add(item);
        case MetadataParseScope.selectedOnly:
          if (draft.approved || draft.selected) out.add(item);
        case MetadataParseScope.tier0AmbiguousOnly:
          if (!draft.gateResult.isClean) out.add(item);
      }
    }
    return out;
  }

  void _rerunTier0() {
    if (_isRunning || _runningSingleItemId != null || widget.isImporting) {
      return;
    }
    setState(() {
      for (final item in _activeItems) {
        if (widget.lockedItemIds.contains(item.itemId)) continue;
        final gateResult = _gate.evaluate(item, context: widget.libraryContext);
        final prev = _draftsById[item.itemId];
        final fresh = MetadataProposalDraft.fromTier0(
          probeItem: item,
          gateResult: gateResult,
        );
        if (prev != null) {
          fresh.approved = prev.approved;
          fresh.selected = prev.selected;
        }
        _draftsById[item.itemId] = fresh;
        _controllersById[item.itemId]?.syncFromDraft(fresh);
      }
      _pendingCancelledProposals = const <ParsedMetadataProposal>[];
      _runError = null;
    });
    _emitDraftsChanged();
  }

  static String? _nonEmptyLower(String? raw) {
    final trimmed = raw?.trim().toLowerCase();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }

  static String? _effectiveVendorId(LlmEndpointConfig endpoint) {
    final inferred = _nonEmptyLower(
      ModelCostRegistry.inferPricingProviderFromBaseUrl(endpoint.baseUrl),
    );
    if (inferred != null) return inferred;
    final explicitPricing = _nonEmptyLower(endpoint.pricingProviderId);
    if (explicitPricing != null) return explicitPricing;
    if (endpoint.provider == LlmProviderType.openAiCompatible) {
      final normalizedBase = endpoint.baseUrl.trim().replaceAll(
        RegExp(r'/+$'),
        '',
      );
      final defaultBase = LlmProviderType.openAiCompatible.defaultBaseUrl
          .trim()
          .replaceAll(RegExp(r'/+$'), '');
      if (normalizedBase.isEmpty ||
          normalizedBase.toLowerCase() == defaultBase.toLowerCase()) {
        return endpoint.provider.id.trim().toLowerCase();
      }
      return null;
    }
    return endpoint.provider.id.trim().toLowerCase();
  }

  LlmEndpointConfig _endpointForProfile(
    ModelCostProfile profile,
    LlmEndpointConfig fallback, {
    ModelCostProfile? activeSettingsProfile,
  }) {
    // Direction A: preserve the active Settings slot endpoint verbatim when
    // the selected profile matches the active Settings profile (e.g. an
    // OpenAI-compatible gateway serving gemini-2.5-flash).
    if (activeSettingsProfile != null &&
        profile.key == activeSettingsProfile.key) {
      return fallback;
    }
    final provider = LlmProviderType.fromId(profile.providerId);
    if (profile.isEffectiveLocal &&
        !provider.isLocal &&
        fallback.provider.isLocal) {
      return fallback.copyWith(
        modelId: profile.modelId,
        clearPricingProviderId: true,
      );
    }
    var sameProvider = provider == fallback.provider;
    // Direction B: for OpenAI-compatible endpoints, ensure the effective
    // vendor matches so keys are never misrouted across vendors or custom
    // gateways (e.g. OpenAI key sent to DeepSeek/OpenRouter/private gateway).
    if (sameProvider &&
        provider == LlmProviderType.openAiCompatible &&
        fallback.provider == LlmProviderType.openAiCompatible) {
      final fallbackVendor = _effectiveVendorId(fallback);
      final selectedVendor = profile.providerId.trim().toLowerCase();
      sameProvider = fallbackVendor != null && fallbackVendor == selectedVendor;
    }
    return fallback.copyWith(
      provider: provider,
      baseUrl: sameProvider ? fallback.baseUrl : provider.defaultBaseUrl,
      modelId: profile.modelId,
      secretSlot: sameProvider ? fallback.secretSlot : '',
      clearPricingProviderId: !sameProvider,
    );
  }

  String _missingCrossProviderKeyMessage({
    required String slotLabel,
    required LlmProviderType selectedProvider,
    required LlmProviderType configuredProvider,
    bool selectedIsEffectiveLocal = false,
    String? selectedVendorId,
    String? configuredVendorId,
  }) {
    final sameTransport = selectedProvider == configuredProvider;
    final selectedLabel =
        (selectedIsEffectiveLocal && !selectedProvider.isLocal)
        ? 'Local runtime'
        : (sameTransport && (selectedVendorId ?? '').isNotEmpty)
        ? '${selectedProvider.displayName} ($selectedVendorId)'
        : selectedProvider.displayName;
    final configuredLabel = sameTransport
        ? ((configuredVendorId ?? '').isNotEmpty
              ? '${configuredProvider.displayName} ($configuredVendorId)'
              : '${configuredProvider.displayName} (custom gateway)')
        : configuredProvider.displayName;
    return '$slotLabel model uses $selectedLabel, which differs '
        'from $configuredLabel configured in Settings → AI '
        'Assistant and has no stored API key. Switch the provider in Settings → '
        'AI Assistant to use $selectedLabel.';
  }

  Future<void> _runAiPipeline() async {
    if (_isRunning ||
        _runningSingleItemId != null ||
        widget.isImporting ||
        !_isAiEnabled) {
      return;
    }
    final candidates = _candidateItemsForScope();
    if (candidates.isEmpty) {
      setState(() {
        _runError = 'No tracks match the current parse scope.';
      });
      return;
    }

    final token = CancellationToken();
    final settingsController = widget.aiSettingsController;
    final customParserExecutor = widget.customParserExecutor;
    final customTriageExecutor = widget.customTriageExecutor;
    final commonRoot = widget.commonRoot;
    final libraryContext = widget.libraryContext;
    final parserService = _parserService;
    final parserProfile = _resolveParserProfile();
    final triageProfile = _resolveTriageProfile();
    final settings =
        settingsController?.settings ?? const AiAssistantSettings();
    final configuredTriageProfile = _costRegistry.resolveProfileForEndpoint(
      providerId: settings.triageEndpoint.provider.id,
      modelId: settings.triageEndpoint.modelId,
      baseUrl: settings.triageEndpoint.baseUrl,
      pricingProviderId: settings.triageEndpoint.pricingProviderId,
      isLocal: settings.triageEndpoint.provider.isLocal,
      isOpenAiCompatible:
          settings.triageEndpoint.provider == LlmProviderType.openAiCompatible,
    );
    final metrics = _costRegistry.computeRoutingMetrics(
      triageProfile: triageProfile,
      parserProfile: parserProfile,
      safetyMargin: settings.safetyMargin,
      manualCostRatioOverride: settings.manualCostRatioOverride,
      manualBypassThresholdOverride: settings.manualBypassThresholdOverride,
    );

    _staleInFlightBatchIds.clear();
    setState(() {
      _isRunning = true;
      _activeToken = token;
      _runError = null;
      _pendingCancelledProposals = const <ParsedMetadataProposal>[];
      _lastProgress = TriageProgressEvent(
        groupName: 'All',
        phase: TriagePhase.grouping,
        completedItems: 0,
        totalItems: candidates.length,
        bypassThreshold: metrics.bypassThreshold,
        message: 'Preparing ${candidates.length} candidate tracks...',
      );
    });
    _notifyParsingStateIfChanged();

    try {
      final parserEndpoint = _endpointForProfile(
        parserProfile,
        settings.parserEndpoint,
        activeSettingsProfile: settingsController?.activeParserProfile,
      );
      final triageEndpoint = triageProfile == null
          ? null
          : _endpointForProfile(
              triageProfile,
              settings.triageEndpoint,
              activeSettingsProfile:
                  settingsController?.activeTriageProfile ??
                  configuredTriageProfile,
            );

      if (customParserExecutor == null &&
          parserEndpoint.secretSlot.isEmpty &&
          !parserEndpoint.provider.isLocal) {
        throw Exception(
          _missingCrossProviderKeyMessage(
            slotLabel: 'Parser',
            selectedProvider: parserEndpoint.provider,
            configuredProvider: settings.parserEndpoint.provider,
            selectedIsEffectiveLocal: parserProfile.isEffectiveLocal,
            selectedVendorId: parserProfile.providerId.trim().toLowerCase(),
            configuredVendorId: _effectiveVendorId(settings.parserEndpoint),
          ),
        );
      }
      if (customTriageExecutor == null &&
          triageEndpoint != null &&
          triageEndpoint.secretSlot.isEmpty &&
          !triageEndpoint.provider.isLocal) {
        throw Exception(
          _missingCrossProviderKeyMessage(
            slotLabel: 'Triage',
            selectedProvider: triageEndpoint.provider,
            configuredProvider: settings.triageEndpoint.provider,
            selectedIsEffectiveLocal: triageProfile?.isEffectiveLocal ?? false,
            selectedVendorId: triageProfile?.providerId.trim().toLowerCase(),
            configuredVendorId: _effectiveVendorId(settings.triageEndpoint),
          ),
        );
      }

      final parserApiKey =
          (customParserExecutor == null &&
              !parserEndpoint.provider.isLocal &&
              parserEndpoint.secretSlot.isNotEmpty)
          ? await settingsController?.readApiKey(parserEndpoint.secretSlot)
          : null;
      if (!mounted || token.isCancelled) return;

      final triageApiKey =
          (customTriageExecutor == null &&
              triageEndpoint != null &&
              !triageEndpoint.provider.isLocal &&
              triageEndpoint.secretSlot.isNotEmpty)
          ? await settingsController?.readApiKey(triageEndpoint.secretSlot)
          : null;
      if (!mounted || token.isCancelled) return;

      var skipRemainingInspectors = false;
      final LlmBeforeSendInspector? beforeSendInspector =
          settings.inspectRequestsBeforeSend
          ? (snapshot) async {
              if (skipRemainingInspectors) return true;
              if (!mounted || token.isCancelled) return false;
              final decision = await showAiRequestInspectorDialog(
                context,
                snapshot: snapshot,
                allowSkipRemaining: true,
                cancellationToken: token,
              );
              if (!mounted || token.isCancelled) return false;
              if (decision == AiRequestInspectDecision.sendAndSkipRun) {
                skipRemainingInspectors = true;
                return true;
              }
              if (decision == AiRequestInspectDecision.send) {
                return true;
              }
              token.cancel();
              return false;
            }
          : null;

      final TriageBatchExecutor? triageExec =
          customTriageExecutor ??
          (triageEndpoint == null
              ? null
              : (batch, ct) => parserService.runTriageBatch(
                  batch: batch,
                  config: triageEndpoint,
                  apiKey: triageApiKey,
                  pathContextMode: settings.pathContextMode,
                  commonRoot: commonRoot,
                  cancellationToken: ct,
                  beforeSend: beforeSendInspector,
                ));

      final ParserBatchExecutor<ParsedMetadataProposal> parserExec =
          customParserExecutor ??
          ((batch, ct) => parserService.parseMetadataBatch(
            batch: batch,
            config: parserEndpoint,
            libraryContext: libraryContext,
            apiKey: parserApiKey,
            pathContextMode: settings.pathContextMode,
            commonRoot: commonRoot,
            cancellationToken: ct,
            beforeSend: beforeSendInspector,
          ));

      final report = await _router.routeAndParse<ParsedMetadataProposal>(
        candidateItems: candidates,
        config: AdaptiveTriageConfig(
          groupByTopLevelFolder: _groupByTopLevelFolder,
          triageEnabled: triageProfile != null,
          bypassThreshold: metrics.bypassThreshold,
          maxTotalCalls: settings.maxTotalCalls,
          maxEstimatedUsd: settings.maxEstimatedUsd,
          estimatedTriageCostPerTrackUsd: metrics.triageCostPerTrackUsd,
          estimatedParserCostPerTrackUsd: metrics.parserCostPerTrackUsd,
        ),
        triageExecutor: triageExec,
        parserExecutor: parserExec,
        commonRoot: commonRoot,
        cancellationToken: token,
        onProgress: (event) {
          if (!mounted || !identical(_activeToken, token)) return;
          setState(() {
            _lastProgress = event;
          });
        },
      );

      if (!mounted || !identical(_activeToken, token)) return;
      final freshParsedResults = _staleInFlightBatchIds.isEmpty
          ? report.parsedResults
          : report.parsedResults
                .where((p) => !_staleInFlightBatchIds.contains(p.itemId))
                .toList();
      if (report.wasCancelled || token.isCancelled) {
        final applicablePartial = freshParsedResults
            .where(
              (p) =>
                  _draftsById.containsKey(p.itemId) &&
                  !widget.lockedItemIds.contains(p.itemId),
            )
            .toList();
        setState(() {
          _pendingCancelledProposals = applicablePartial;
        });
      } else {
        if (widget.isImporting) {
          final staged = freshParsedResults
              .where(
                (p) =>
                    _draftsById.containsKey(p.itemId) &&
                    !widget.lockedItemIds.contains(p.itemId),
              )
              .toList();
          setState(() {
            _pendingCancelledProposals = staged;
          });
        } else {
          _applyProposals(freshParsedResults);
        }
        final issues = <String>[];
        if (report.errors.isNotEmpty || report.failedItemIds.isNotEmpty) {
          final firstErr = report.errors.isNotEmpty
              ? _sanitizeErrorMessage(report.errors.first)
              : 'AI parsing failed for ${report.failedItemIds.length} track(s).';
          final errSummary = freshParsedResults.isNotEmpty
              ? 'Parsed ${freshParsedResults.length} track(s), '
                    '${report.failedItemIds.length} failed: $firstErr'
              : firstErr;
          issues.add(errSummary);
        }
        if (report.budgetExhausted ||
            report.skippedDueToBudgetItemIds.isNotEmpty) {
          final reason = (report.budgetExhaustedReason ?? '').trim().isNotEmpty
              ? report.budgetExhaustedReason!.trim()
              : 'AI parsing stopped due to budget limits.';
          final skippedCount = report.skippedDueToBudgetItemIds.length;
          final skippedSuffix = skippedCount > 0
              ? ' ($skippedCount track${skippedCount == 1 ? '' : 's'} skipped due to budget limit)'
              : '';
          issues.add('$reason$skippedSuffix');
        }
        final batchError = issues.isEmpty ? null : issues.join(' ');
        setState(() {
          if (!widget.isImporting) {
            _pendingCancelledProposals = const <ParsedMetadataProposal>[];
          }
          _runError = batchError;
        });
      }
    } on CancelledException {
      return;
    } catch (e) {
      if (!mounted || token.isCancelled || !identical(_activeToken, token)) {
        return;
      }
      setState(() {
        _runError = _sanitizeErrorMessage(e);
      });
    } finally {
      if (identical(_activeToken, token)) {
        _activeToken = null;
        _staleInFlightBatchIds.clear();
        if (mounted) {
          setState(() {
            _isRunning = false;
          });
          _notifyParsingStateIfChanged();
        }
      }
    }
  }

  Future<void> _rerunSingleRow(MetadataProbeItem item) async {
    if (_isRunning ||
        _runningSingleItemId != null ||
        widget.isImporting ||
        widget.lockedItemIds.contains(item.itemId) ||
        !_isAiEnabled) {
      return;
    }
    final token = CancellationToken();
    setState(() {
      _runningSingleItemId = item.itemId;
      _singleRowToken = token;
      _runError = null;
    });
    _notifyParsingStateIfChanged();

    try {
      final settingsController = widget.aiSettingsController;
      final customParserExecutor = widget.customParserExecutor;
      final commonRoot = widget.commonRoot;
      final libraryContext = widget.libraryContext;
      final parserService = _parserService;
      final settings =
          settingsController?.settings ?? const AiAssistantSettings();
      final parserProfile = _resolveParserProfile();
      final parserEndpoint = _endpointForProfile(
        parserProfile,
        settings.parserEndpoint,
        activeSettingsProfile: settingsController?.activeParserProfile,
      );
      final List<ParsedMetadataProposal> results;
      if (customParserExecutor != null) {
        results = await customParserExecutor(<MetadataProbeItem>[item], token);
      } else {
        if (parserEndpoint.secretSlot.isEmpty &&
            !parserEndpoint.provider.isLocal) {
          throw Exception(
            _missingCrossProviderKeyMessage(
              slotLabel: 'Parser',
              selectedProvider: parserEndpoint.provider,
              configuredProvider: settings.parserEndpoint.provider,
              selectedIsEffectiveLocal: parserProfile.isEffectiveLocal,
              selectedVendorId: parserProfile.providerId.trim().toLowerCase(),
              configuredVendorId: _effectiveVendorId(settings.parserEndpoint),
            ),
          );
        }
        final apiKey =
            (!parserEndpoint.provider.isLocal &&
                parserEndpoint.secretSlot.isNotEmpty)
            ? await settingsController?.readApiKey(parserEndpoint.secretSlot)
            : null;
        if (!mounted || token.isCancelled) return;
        final LlmBeforeSendInspector? beforeSendInspector =
            settings.inspectRequestsBeforeSend
            ? (snapshot) async {
                if (!mounted || token.isCancelled) return false;
                final decision = await showAiRequestInspectorDialog(
                  context,
                  snapshot: snapshot,
                  allowSkipRemaining: false,
                  cancellationToken: token,
                );
                if (!mounted || token.isCancelled) return false;
                if (decision == AiRequestInspectDecision.send ||
                    decision == AiRequestInspectDecision.sendAndSkipRun) {
                  return true;
                }
                token.cancel();
                return false;
              }
            : null;
        results = await parserService.parseMetadataBatch(
          batch: <MetadataProbeItem>[item],
          config: parserEndpoint,
          libraryContext: libraryContext,
          apiKey: apiKey,
          pathContextMode: settings.pathContextMode,
          commonRoot: commonRoot,
          cancellationToken: token,
          beforeSend: beforeSendInspector,
        );
      }
      if (!mounted || token.isCancelled || !identical(_singleRowToken, token)) {
        return;
      }
      final matchingProposals = results
          .where((p) => p.itemId == item.itemId)
          .toList();
      if (matchingProposals.isEmpty) {
        final label = (item.rawTitle?.trim().isNotEmpty ?? false)
            ? item.rawTitle!.trim()
            : item.relativePath;
        setState(() {
          _runError = 'AI parser returned no metadata proposal for "$label".';
        });
      } else if (widget.isImporting) {
        final staged = matchingProposals
            .where(
              (p) =>
                  _draftsById.containsKey(p.itemId) &&
                  !widget.lockedItemIds.contains(p.itemId),
            )
            .toList();
        if (staged.isNotEmpty) {
          final stagedIds = staged.map((p) => p.itemId).toSet();
          setState(() {
            _pendingCancelledProposals = <ParsedMetadataProposal>[
              ..._pendingCancelledProposals.where(
                (p) => !stagedIds.contains(p.itemId),
              ),
              ...staged,
            ];
          });
        }
      } else {
        _applyProposals(matchingProposals, clearAllPending: false);
      }
    } on CancelledException {
      return;
    } catch (e) {
      if (!mounted || token.isCancelled || !identical(_singleRowToken, token)) {
        return;
      }
      setState(() {
        _runError = _sanitizeErrorMessage(e);
      });
    } finally {
      if (identical(_singleRowToken, token)) {
        _singleRowToken = null;
        if (mounted) {
          setState(() {
            _runningSingleItemId = null;
          });
          _notifyParsingStateIfChanged();
        }
      }
    }
  }

  void _applyProposals(
    List<ParsedMetadataProposal> proposals, {
    bool skipManuallyEdited = false,
    bool clearAllPending = true,
  }) {
    if (proposals.isEmpty || widget.isImporting) return;
    final knownNames = _knownNormalizedArtistNames();
    final appliedIds = <String>{};
    var appliedAny = false;
    setState(() {
      for (final proposal in proposals) {
        if (widget.lockedItemIds.contains(proposal.itemId)) continue;
        final draft = _draftsById[proposal.itemId];
        if (draft == null) continue;
        if (skipManuallyEdited && draft.isManuallyEdited) continue;
        draft.applyAiProposal(proposal, knownNormalizedArtistNames: knownNames);
        _controllersById[proposal.itemId]?.syncFromDraft(draft);
        appliedIds.add(proposal.itemId);
        appliedAny = true;
      }
      if (clearAllPending) {
        _pendingCancelledProposals = const <ParsedMetadataProposal>[];
      } else if (appliedIds.isNotEmpty &&
          _pendingCancelledProposals.isNotEmpty) {
        _pendingCancelledProposals = _pendingCancelledProposals
            .where((p) => !appliedIds.contains(p.itemId))
            .toList();
      }
    });
    if (appliedAny) {
      _emitDraftsChanged();
    }
  }

  void _cancelActiveRun() {
    _activeToken?.cancel();
  }

  void _setArtistRole(
    MetadataProposalDraft draft,
    int index,
    ArtistCreditRole nextRole,
  ) {
    if (widget.isImporting ||
        _isRunning ||
        _runningSingleItemId == draft.probeItem.itemId ||
        widget.lockedItemIds.contains(draft.probeItem.itemId)) {
      return;
    }
    if (index < 0 || index >= draft.artists.length) return;
    final current = draft.artists[index];
    if (current.role == nextRole) return;
    setState(() {
      draft.artists[index] = ProposedArtistCredit(
        name: current.name,
        role: nextRole,
        isComposerHint: current.isComposerHint,
        matchedCanonicalName: current.matchedCanonicalName,
      );
      draft.isManuallyEdited = true;
    });
    _emitDraftsChanged();
  }

  List<String> _displayOrderTrackItemIds() {
    final entries = _buildFlatDiffEntries();
    return <String>[
      for (final entry in entries)
        if (entry is _TrackRowEntry) entry.draft.probeItem.itemId,
    ];
  }

  void _toggleDraftInclusion(
    MetadataProposalDraft draft, {
    bool? explicitValue,
    bool allowRangeSelect = true,
  }) {
    final itemId = draft.probeItem.itemId;
    if (widget.isImporting ||
        _isRunning ||
        _runningSingleItemId == itemId ||
        widget.lockedItemIds.contains(itemId)) {
      return;
    }
    final nextVal = explicitValue ?? !draft.approved;
    final isShiftHeld =
        allowRangeSelect && HardwareKeyboard.instance.isShiftPressed;

    if (isShiftHeld && _lastSelectionAnchorItemId != null) {
      final orderedIds = _displayOrderTrackItemIds();
      final anchorIdx = orderedIds.indexOf(_lastSelectionAnchorItemId!);
      final targetIdx = orderedIds.indexOf(itemId);
      if (anchorIdx != -1 && targetIdx != -1) {
        final start = math.min(anchorIdx, targetIdx);
        final end = math.max(anchorIdx, targetIdx);
        var changed = false;
        setState(() {
          for (var i = start; i <= end; i++) {
            final id = orderedIds[i];
            if (widget.lockedItemIds.contains(id) ||
                _runningSingleItemId == id) {
              continue;
            }
            final rowDraft = _draftsById[id];
            if (rowDraft == null) continue;
            if (rowDraft.approved != nextVal || rowDraft.selected != nextVal) {
              rowDraft.approved = nextVal;
              rowDraft.selected = nextVal;
              changed = true;
            }
          }
          _lastSelectionAnchorItemId = itemId;
        });
        if (changed) _emitDraftsChanged();
        return;
      }
    }

    setState(() {
      draft.approved = nextVal;
      draft.selected = nextVal;
      _lastSelectionAnchorItemId = itemId;
    });
    _emitDraftsChanged();
  }

  void _setInclusionForItemIds(Iterable<String> itemIds, bool included) {
    if (widget.isImporting || _isAnyParsingActive) return;
    var changed = false;
    setState(() {
      for (final id in itemIds) {
        if (widget.lockedItemIds.contains(id)) continue;
        final draft = _draftsById[id];
        if (draft == null) continue;
        if (draft.approved != included || draft.selected != included) {
          draft.approved = included;
          draft.selected = included;
          changed = true;
        }
      }
    });
    if (changed) _emitDraftsChanged();
  }

  void _removeArtistCredit(MetadataProposalDraft draft, int index) {
    if (widget.isImporting ||
        _isRunning ||
        _runningSingleItemId == draft.probeItem.itemId ||
        widget.lockedItemIds.contains(draft.probeItem.itemId)) {
      return;
    }
    if (index < 0 || index >= draft.artists.length) return;
    setState(() {
      draft.artists.removeAt(index);
      draft.isManuallyEdited = true;
      draft.pruneStaleAliases(
        knownNormalizedArtistNames: _knownNormalizedArtistNames(),
      );
    });
    _emitDraftsChanged();
  }

  void _addArtistCredit(MetadataProposalDraft draft, {String? overrideName}) {
    if (widget.isImporting ||
        _isRunning ||
        _runningSingleItemId == draft.probeItem.itemId ||
        widget.lockedItemIds.contains(draft.probeItem.itemId)) {
      return;
    }
    final ctrl = _controllersById[draft.probeItem.itemId];
    if (ctrl == null) return;
    final rawInput = overrideName ?? ctrl.newArtist.text;
    var name = trimUnicodeWhitespace(rawInput.replaceAll('\x00', ''));
    if (name.isEmpty) {
      if (ctrl.newArtist.text.isNotEmpty) {
        ctrl.newArtist.clear();
      }
      return;
    }
    // If the user typed an exact canonical name or unambiguous alias and clicked
    // Add directly, resolve to the canonical library name automatically.
    if (overrideName == null) {
      final canonical = widget.libraryContext.matchArtistName(name);
      if (canonical != null) {
        name = canonical;
      } else {
        final aliasMatches = widget.libraryContext.matchAlias(name);
        if (aliasMatches.length == 1) {
          name = aliasMatches.first;
        }
      }
    }
    final normalized = normalizeArtistName(name);
    if (normalized.isEmpty) {
      ctrl.newArtist.clear();
      return;
    }
    if (draft.artists.any((a) => normalizeArtistName(a.name) == normalized)) {
      ctrl.newArtist.clear();
      return;
    }
    setState(() {
      draft.artists.add(
        ProposedArtistCredit(name: name, role: ArtistCreditRole.main),
      );
      draft.isManuallyEdited = true;
      ctrl.newArtist.clear();
    });
    _emitDraftsChanged();
  }

  void _revertRowToRawTag(MetadataProposalDraft draft) {
    if (widget.isImporting ||
        _isRunning ||
        _runningSingleItemId == draft.probeItem.itemId ||
        widget.lockedItemIds.contains(draft.probeItem.itemId)) {
      return;
    }
    setState(() {
      draft.revertToRawTag();
      _controllersById[draft.probeItem.itemId]?.syncFromDraft(draft);
    });
    _emitDraftsChanged();
  }

  String _formatUsd(double usd) {
    if (usd <= 0.0) return '\$0.00';
    if (usd < 0.01) return '\$${usd.toStringAsFixed(4)}';
    return '\$${usd.toStringAsFixed(3)}';
  }

  String _formatModelPrice(ModelCostProfile? profile) {
    if (profile == null) return 'Off';
    if (profile.isEffectiveLocal) return 'Local (\$0)';
    if (profile.isPricingUnknown) return 'Unknown pricing';
    return '\$${profile.effectiveInputUsdPer1m.toStringAsFixed(2)} / '
        '\$${profile.effectiveOutputUsdPer1m.toStringAsFixed(2)} per 1M';
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final candidates = _candidateItemsForScope();
    final parserProfile = _resolveParserProfile();
    final triageProfile = _resolveTriageProfile();
    final settings =
        widget.aiSettingsController?.settings ?? const AiAssistantSettings();

    final estimate = _costRegistry.estimateBatchCostRange(
      candidateTrackCount: candidates.length,
      triageProfile: triageProfile,
      parserProfile: parserProfile,
      triageEnabled: triageProfile != null,
      safetyMargin: settings.safetyMargin,
      manualCostRatioOverride: settings.manualCostRatioOverride,
      manualBypassThresholdOverride: settings.manualBypassThresholdOverride,
    );

    final flatEntries = _buildFlatDiffEntries();
    final controlsCard = _buildControlsCard(
      tokens: tokens,
      candidatesCount: candidates.length,
      triageProfile: triageProfile,
      parserProfile: parserProfile,
      estimate: estimate,
    );
    final statusBanner = AnimatedSize(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : LyraAnimation.normal,
      curve: LyraAnimation.defaultCurve,
      alignment: Alignment.topCenter,
      child: _buildProgressOrErrorBanner(tokens),
    );

    final batchSelectionBar = _activeItems.isNotEmpty
        ? _buildBatchSelectionBar(tokens)
        : const SizedBox.shrink();

    if (widget.shrinkWrap) {
      final listContent = _activeItems.isEmpty
          ? _buildEmptyState(tokens)
          : _buildGroupedDiffList(tokens, flatEntries);
      return Column(
        key: const Key('metadata_parser_view'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          controlsCard,
          statusBanner,
          if (_activeItems.isNotEmpty) ...[
            const SizedBox(height: LyraSpacing.xs),
            batchSelectionBar,
          ],
          const SizedBox(height: LyraSpacing.xs),
          listContent,
        ],
      );
    }

    return CustomScrollView(
      key: const Key('metadata_parser_view'),
      physics: const ClampingScrollPhysics(),
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              controlsCard,
              statusBanner,
              if (_activeItems.isNotEmpty) ...[
                const SizedBox(height: LyraSpacing.xs),
                batchSelectionBar,
              ],
              const SizedBox(height: LyraSpacing.xs),
            ],
          ),
        ),
        if (_activeItems.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: _buildEmptyState(tokens),
          )
        else
          _buildGroupedDiffSliverList(tokens, flatEntries),
      ],
    );
  }

  Widget _buildBatchSelectionBar(LyraThemeTokens tokens) {
    final grouped = _groupByTopLevelFolder
        ? _router.groupCandidates(
            _activeItems,
            groupByTopLevelFolder: true,
            commonRoot: widget.commonRoot,
          )
        : const <String, List<MetadataProbeItem>>{};
    final activeFilter =
        (_groupByTopLevelFolder &&
            widget.activeFolderFilter != null &&
            grouped.containsKey(widget.activeFolderFilter))
        ? widget.activeFolderFilter
        : null;
    final visibleGroupKeys = activeFilter != null
        ? <String>[activeFilter]
        : grouped.keys.toList(growable: false);
    final visibleItems = activeFilter != null
        ? (grouped[activeFilter] ?? const <MetadataProbeItem>[])
        : _activeItems;
    final collapsedSet = _effectiveCollapsedFolders;
    final showCollapseAllControl =
        _groupByTopLevelFolder && visibleGroupKeys.isNotEmpty;
    final allVisibleCollapsed =
        showCollapseAllControl &&
        visibleGroupKeys.every((k) => collapsedSet.contains(k));

    final unlockedIds = <String>[
      for (final item in visibleItems)
        if (!widget.lockedItemIds.contains(item.itemId)) item.itemId,
    ];
    final includedCount = unlockedIds
        .where((id) => _draftsById[id]?.approved ?? false)
        .length;
    final totalUnlocked = unlockedIds.length;
    final controlsDisabled =
        widget.isImporting || _isAnyParsingActive || totalUnlocked == 0;
    final allIncluded = totalUnlocked > 0 && includedCount == totalUnlocked;
    final noneIncluded = includedCount == 0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        final maxBtnLabelWidth = maxWidth.isFinite
            ? math.max(0.0, maxWidth - 48.0)
            : double.infinity;

        Widget barBtnLabel(String text) => ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxBtnLabelWidth),
          child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
        );

        return Container(
          key: const Key('metadata_parser_batch_selection_bar'),
          padding: const EdgeInsets.symmetric(horizontal: LyraSpacing.xs),
          child: Wrap(
            spacing: LyraSpacing.sm,
            runSpacing: LyraSpacing.xs,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Wrap(
                spacing: LyraSpacing.xs,
                runSpacing: LyraSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: maxWidth.isFinite
                          ? math.max(0.0, maxWidth - 28.0)
                          : double.infinity,
                    ),
                    child: Text(
                      '$includedCount of $totalUnlocked included',
                      key: const Key('metadata_parser_selection_summary'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: LyraTypography.small(tokens).copyWith(
                        color: tokens.textMuted,
                        fontWeight: FontWeight.w500,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  LyraTooltip(
                    message:
                        'Click any track header to toggle, or Shift+Click to select a range',
                    excludeFromSemantics: true,
                    child: Icon(
                      LucideIcons.info,
                      size: 13.0,
                      color: tokens.textMuted,
                    ),
                  ),
                  if (activeFilter != null &&
                      widget.onClearFolderFilter != null)
                    LyraButton.ghost(
                      key: const Key('metadata_parser_clear_folder_filter_btn'),
                      size: LyraButtonSize.sm,
                      onPressed: widget.onClearFolderFilter,
                      child: barBtnLabel('Show All Folders'),
                    ),
                ],
              ),
              Wrap(
                spacing: LyraSpacing.xs,
                runSpacing: LyraSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (showCollapseAllControl && visibleGroupKeys.length > 1)
                    LyraButton.ghost(
                      key: const Key('metadata_parser_toggle_collapse_all_btn'),
                      size: LyraButtonSize.sm,
                      onPressed: () => _setAllFoldersCollapsed(
                        !allVisibleCollapsed,
                        visibleGroupKeys,
                      ),
                      child: barBtnLabel(
                        allVisibleCollapsed ? 'Expand All' : 'Collapse All',
                      ),
                    ),
                  LyraButton.ghost(
                    key: const Key('metadata_parser_select_all_btn'),
                    size: LyraButtonSize.sm,
                    onPressed: (controlsDisabled || allIncluded)
                        ? null
                        : () => _setInclusionForItemIds(unlockedIds, true),
                    child: barBtnLabel('Select All'),
                  ),
                  LyraButton.ghost(
                    key: const Key('metadata_parser_clear_selection_btn'),
                    size: LyraButtonSize.sm,
                    onPressed: (controlsDisabled || noneIncluded)
                        ? null
                        : () => _setInclusionForItemIds(unlockedIds, false),
                    child: barBtnLabel('Clear Selection'),
                  ),
                  LyraButton.ghost(
                    key: const Key('metadata_parser_invert_selection_btn'),
                    size: LyraButtonSize.sm,
                    onPressed: controlsDisabled
                        ? null
                        : () {
                            if (widget.isImporting || _isAnyParsingActive) {
                              return;
                            }
                            var changed = false;
                            setState(() {
                              for (final id in unlockedIds) {
                                final draft = _draftsById[id];
                                if (draft == null) continue;
                                final next = !draft.approved;
                                draft.approved = next;
                                draft.selected = next;
                                changed = true;
                              }
                            });
                            if (changed) _emitDraftsChanged();
                          },
                    child: barBtnLabel('Invert'),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildEmptyState(LyraThemeTokens tokens) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: LyraSpacing.md,
        vertical: LyraSpacing.xl,
      ),
      child: Center(
        child: Text(
          'Add audio files or folders above to inspect and normalize metadata.',
          textAlign: TextAlign.center,
          style: LyraTypography.muted(tokens),
        ),
      ),
    );
  }

  Widget _buildControlsCard({
    required LyraThemeTokens tokens,
    required int candidatesCount,
    required ModelCostProfile? triageProfile,
    required ModelCostProfile parserProfile,
    required BatchCostEstimate estimate,
  }) {
    final profiles = _costRegistry.allProfiles;
    final activeSettingsParser =
        widget.aiSettingsController?.activeParserProfile;
    final activeSettingsTriage =
        widget.aiSettingsController?.activeTriageProfile;
    final triageItems = <LyraSelectItem<String>>[
      const LyraSelectItem<String>(
        value: _kTriageDisabledKey,
        label: 'Off (Direct to Parser)',
      ),
      for (final p in profiles)
        LyraSelectItem<String>(value: p.key, label: p.displayName),
    ];
    if (activeSettingsTriage != null &&
        !triageItems.any((i) => i.value == activeSettingsTriage.key)) {
      triageItems.insert(
        1,
        LyraSelectItem<String>(
          value: activeSettingsTriage.key,
          label: activeSettingsTriage.displayName,
        ),
      );
    }
    if (triageProfile != null &&
        !triageItems.any((i) => i.value == triageProfile.key)) {
      triageItems.insert(
        1,
        LyraSelectItem<String>(
          value: triageProfile.key,
          label: triageProfile.displayName,
        ),
      );
    }
    final parserItems = <LyraSelectItem<String>>[
      for (final p in profiles)
        LyraSelectItem<String>(value: p.key, label: p.displayName),
    ];
    if (activeSettingsParser != null &&
        !parserItems.any((i) => i.value == activeSettingsParser.key)) {
      parserItems.insert(
        0,
        LyraSelectItem<String>(
          value: activeSettingsParser.key,
          label: activeSettingsParser.displayName,
        ),
      );
    }
    if (!parserItems.any((i) => i.value == parserProfile.key)) {
      parserItems.insert(
        0,
        LyraSelectItem<String>(
          value: parserProfile.key,
          label: parserProfile.displayName,
        ),
      );
    }

    final effectiveTriageValue =
        triageItems.any((i) => i.value == _selectedTriageKey)
        ? _selectedTriageKey
        : (triageProfile != null ? triageProfile.key : _kTriageDisabledKey);
    final effectiveParserValue =
        parserItems.any((i) => i.value == _selectedParserKey)
        ? _selectedParserKey
        : parserProfile.key;

    return Container(
      key: const Key('metadata_parser_controls_card'),
      padding: const EdgeInsets.all(LyraSpacing.md),
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: LyraRadius.lgRadius,
        border: Border.all(color: tokens.border),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxWidth = constraints.maxWidth;
          final scopeSelectWidth = maxWidth.isFinite
              ? math.min(176.0, maxWidth)
              : 176.0;
          final modelSelectWidth = maxWidth.isFinite
              ? math.min(220.0, maxWidth)
              : 220.0;
          final maxButtonLabelWidth = maxWidth.isFinite
              ? math.max(0.0, maxWidth - 64.0)
              : double.infinity;

          Widget buttonLabel(String text) => ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxButtonLabelWidth),
            child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
          );

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: LyraSpacing.md,
                runSpacing: LyraSpacing.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  // Scope selector
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: LyraSpacing.xs,
                    runSpacing: LyraSpacing.xs,
                    children: [
                      Text(
                        'Scope',
                        style: LyraTypography.small(tokens).copyWith(
                          color: tokens.textMuted,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      Opacity(
                        opacity: (!_isAnyParsingActive && !widget.isImporting)
                            ? 1.0
                            : 0.5,
                        child: LyraSelect<MetadataParseScope>(
                          key: const Key('metadata_parser_scope_select'),
                          width: scopeSelectWidth,
                          tooltip: 'Parse scope',
                          value: _scope,
                          enabled: !_isAnyParsingActive && !widget.isImporting,
                          items: [
                            for (final scope in MetadataParseScope.values)
                              LyraSelectItem(value: scope, label: scope.label),
                          ],
                          onChanged: (next) {
                            setState(() => _scope = next);
                          },
                        ),
                      ),
                    ],
                  ),

                  // Group by Folders toggle
                  MergeSemantics(
                    child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: LyraSpacing.xs,
                      runSpacing: LyraSpacing.xs,
                      children: [
                        LyraSwitch(
                          key: const Key('metadata_parser_group_folder_switch'),
                          value: _groupByTopLevelFolder,
                          enabled: !_isAnyParsingActive && !widget.isImporting,
                          onChanged: (val) {
                            setState(() => _groupByTopLevelFolder = val);
                            widget.onGroupByTopLevelFolderChanged?.call(val);
                          },
                        ),
                        MouseRegion(
                          cursor: (!_isAnyParsingActive && !widget.isImporting)
                              ? SystemMouseCursors.click
                              : SystemMouseCursors.basic,
                          child: GestureDetector(
                            excludeFromSemantics: true,
                            behavior: HitTestBehavior.opaque,
                            onTap: (!_isAnyParsingActive && !widget.isImporting)
                                ? () {
                                    final next = !_groupByTopLevelFolder;
                                    setState(
                                      () => _groupByTopLevelFolder = next,
                                    );
                                    widget.onGroupByTopLevelFolderChanged?.call(
                                      next,
                                    );
                                  }
                                : null,
                            child: Text(
                              'Group by Folders',
                              style: LyraTypography.small(tokens).copyWith(
                                color:
                                    (!_isAnyParsingActive &&
                                        !widget.isImporting)
                                    ? tokens.text
                                    : tokens.textMuted,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Actions
                  LyraButton.outline(
                    key: const Key('metadata_parser_rerun_tier0_button'),
                    size: LyraButtonSize.sm,
                    onPressed:
                        _isRunning ||
                            _runningSingleItemId != null ||
                            widget.isImporting ||
                            _activeItems.every(
                              (item) =>
                                  widget.lockedItemIds.contains(item.itemId),
                            )
                        ? null
                        : _rerunTier0,
                    leading: const Icon(LucideIcons.refreshCw, size: 14.0),
                    child: buttonLabel('Run Tier 0'),
                  ),

                  if (_isAiEnabled)
                    LyraButton(
                      key: const Key('metadata_parser_run_ai_button'),
                      size: LyraButtonSize.sm,
                      onPressed:
                          _isRunning ||
                              _runningSingleItemId != null ||
                              widget.isImporting ||
                              candidatesCount == 0
                          ? null
                          : _runAiPipeline,
                      leading: _isRunning
                          ? const LyraSpinner(size: 14.0)
                          : const Icon(LucideIcons.sparkles, size: 14.0),
                      child: buttonLabel(
                        _isRunning
                            ? 'Parsing...'
                            : 'Parse with AI ($candidatesCount)',
                      ),
                    ),
                ],
              ),
              const SizedBox(height: LyraSpacing.sm),
              if (!_isAiEnabled)
                Wrap(
                  spacing: LyraSpacing.sm,
                  runSpacing: LyraSpacing.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Offline Mode — Tier 0 deterministic rules and inline manual editing active. Enable AI Assistant in Settings for model-assisted parsing.',
                      key: const Key('metadata_parser_offline_notice'),
                      style: LyraTypography.small(
                        tokens,
                      ).copyWith(color: tokens.textMuted),
                    ),
                    if (widget.onOpenAiSettings != null)
                      LyraButton.ghost(
                        key: const Key('metadata_parser_open_ai_settings_btn'),
                        size: LyraButtonSize.sm,
                        onPressed: widget.onOpenAiSettings,
                        leading: const Icon(LucideIcons.settings, size: 13.0),
                        child: buttonLabel('AI Settings'),
                      ),
                  ],
                )
              else ...[
                Wrap(
                  spacing: LyraSpacing.md,
                  runSpacing: LyraSpacing.sm,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: LyraSpacing.xs,
                      runSpacing: LyraSpacing.xs,
                      children: [
                        Text(
                          'Triage Model',
                          style: LyraTypography.small(
                            tokens,
                          ).copyWith(color: tokens.textMuted),
                        ),
                        Opacity(
                          opacity: (!_isAnyParsingActive && !widget.isImporting)
                              ? 1.0
                              : 0.5,
                          child: LyraSelect<String>(
                            key: const Key('metadata_parser_triage_select'),
                            width: modelSelectWidth,
                            tooltip: 'Triage model',
                            value: effectiveTriageValue,
                            enabled:
                                !_isAnyParsingActive && !widget.isImporting,
                            items: triageItems,
                            onChanged: (next) {
                              setState(() => _selectedTriageKey = next);
                            },
                          ),
                        ),
                      ],
                    ),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: LyraSpacing.xs,
                      runSpacing: LyraSpacing.xs,
                      children: [
                        Text(
                          'Parser Model',
                          style: LyraTypography.small(
                            tokens,
                          ).copyWith(color: tokens.textMuted),
                        ),
                        Opacity(
                          opacity: (!_isAnyParsingActive && !widget.isImporting)
                              ? 1.0
                              : 0.5,
                          child: LyraSelect<String>(
                            key: const Key('metadata_parser_model_select'),
                            width: modelSelectWidth,
                            tooltip: 'Parser model',
                            value: effectiveParserValue,
                            enabled:
                                !_isAnyParsingActive && !widget.isImporting,
                            items: parserItems,
                            onChanged: (next) {
                              setState(() => _selectedParserKey = next);
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: LyraSpacing.sm),
                // Live Cost & Routing Preview Strip
                Container(
                  key: const Key('metadata_parser_cost_preview'),
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: LyraSpacing.md,
                    vertical: LyraSpacing.sm,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.surfaceElevated,
                    borderRadius: LyraRadius.mdRadius,
                    border: Border.all(color: tokens.borderSubtle),
                  ),
                  child: Wrap(
                    spacing: LyraSpacing.lg,
                    runSpacing: LyraSpacing.xs,
                    children: [
                      _MetricText(
                        label: 'Triage',
                        value: _formatModelPrice(triageProfile),
                        tokens: tokens,
                      ),
                      _MetricText(
                        label: 'Parser',
                        value: _formatModelPrice(parserProfile),
                        tokens: tokens,
                      ),
                      _MetricText(
                        label: 'Cost Ratio r',
                        value: estimate.metrics.costRatio.toStringAsFixed(2),
                        tokens: tokens,
                      ),
                      _MetricText(
                        label: 'Bypass Threshold',
                        value:
                            '${(estimate.metrics.bypassThreshold * 100).round()}%',
                        tokens: tokens,
                      ),
                      _MetricText(
                        label: 'Est. Batch Cost ($candidatesCount)',
                        value: estimate.isPricingUnknown
                            ? 'Unknown'
                            : '${_formatUsd(estimate.minUsd)} – ${_formatUsd(estimate.maxUsd)}',
                        tokens: tokens,
                        emphasize: true,
                      ),
                    ],
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _buildProgressOrErrorBanner(LyraThemeTokens tokens) {
    final applicablePending = _applicablePendingCancelledProposals;
    final hasError = _runError != null;
    final hasProgress = _isRunning || applicablePending.isNotEmpty;
    if (!hasError && !hasProgress) {
      return const SizedBox.shrink();
    }

    Widget? errorBanner;
    if (hasError) {
      errorBanner = Padding(
        padding: const EdgeInsets.only(top: LyraSpacing.sm),
        child: Container(
          key: const Key('metadata_parser_error_banner'),
          padding: const EdgeInsets.symmetric(
            horizontal: LyraSpacing.md,
            vertical: LyraSpacing.sm,
          ),
          decoration: BoxDecoration(
            color: tokens.destructive.withValues(alpha: 0.1),
            borderRadius: LyraRadius.mdRadius,
            border: Border.all(
              color: tokens.destructive.withValues(alpha: 0.4),
            ),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              List<Widget> buildActionButtons(double paneWidth) {
                final maxBtnLabelWidth = paneWidth.isFinite
                    ? math.max(0.0, paneWidth - 48.0)
                    : double.infinity;
                Widget bannerBtnLabel(String text) => ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxBtnLabelWidth),
                  child: Text(
                    text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                );
                return <Widget>[
                  if (widget.onOpenAiSettings != null)
                    LyraButton.ghost(
                      key: const Key(
                        'metadata_parser_error_open_ai_settings_btn',
                      ),
                      size: LyraButtonSize.sm,
                      onPressed: widget.onOpenAiSettings,
                      child: bannerBtnLabel('Open AI Settings'),
                    ),
                  LyraButton.ghost(
                    size: LyraButtonSize.sm,
                    onPressed: () => setState(() => _runError = null),
                    child: bannerBtnLabel('Dismiss'),
                  ),
                ];
              }

              final textScale = MediaQuery.textScalerOf(context).scale(1.0);
              final isNarrow =
                  constraints.maxWidth < 560.0 * math.max(1.0, textScale);
              if (isNarrow) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 2.0),
                          child: Icon(
                            LucideIcons.circleAlert,
                            size: 16.0,
                            color: tokens.destructive,
                          ),
                        ),
                        const SizedBox(width: LyraSpacing.sm),
                        Expanded(
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              _runError!,
                              key: const Key('metadata_parser_error_message'),
                              style: LyraTypography.small(
                                tokens,
                              ).copyWith(color: tokens.text),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: LyraSpacing.xs),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: LyraSpacing.xs,
                      runSpacing: LyraSpacing.xs,
                      children: buildActionButtons(constraints.maxWidth),
                    ),
                  ],
                );
              }
              return Row(
                children: [
                  Icon(
                    LucideIcons.circleAlert,
                    size: 16.0,
                    color: tokens.destructive,
                  ),
                  const SizedBox(width: LyraSpacing.sm),
                  Expanded(
                    flex: 2,
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        _runError!,
                        key: const Key('metadata_parser_error_message'),
                        style: LyraTypography.small(
                          tokens,
                        ).copyWith(color: tokens.text),
                      ),
                    ),
                  ),
                  const SizedBox(width: LyraSpacing.sm),
                  Flexible(
                    child: LayoutBuilder(
                      builder: (context, btnConstraints) => Align(
                        alignment: Alignment.centerRight,
                        child: Wrap(
                          alignment: WrapAlignment.end,
                          spacing: LyraSpacing.xs,
                          runSpacing: LyraSpacing.xs,
                          children: buildActionButtons(btnConstraints.maxWidth),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      );
    }

    Widget? progressBanner;
    if (hasProgress) {
      final progress = _lastProgress;
      final ratio = (progress != null && progress.totalItems > 0)
          ? (progress.completedItems / progress.totalItems).clamp(0.0, 1.0)
          : 0.0;

      progressBanner = Padding(
        padding: const EdgeInsets.only(top: LyraSpacing.sm),
        child: Container(
          key: const Key('metadata_parser_progress_banner'),
          padding: const EdgeInsets.all(LyraSpacing.md),
          decoration: BoxDecoration(
            color: tokens.surfaceElevated,
            borderRadius: LyraRadius.mdRadius,
            border: Border.all(color: tokens.border),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final maxBtnLabelWidth = constraints.maxWidth.isFinite
                  ? math.max(0.0, constraints.maxWidth - 48.0)
                  : double.infinity;
              Widget bannerBtnLabel(String text) => ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxBtnLabelWidth),
                child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
              );

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: LyraSpacing.sm,
                    runSpacing: LyraSpacing.sm,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_isRunning) ...[
                            const LyraSpinner(size: 14.0),
                            const SizedBox(width: LyraSpacing.sm),
                          ] else ...[
                            Icon(
                              LucideIcons.info,
                              size: 15.0,
                              color: tokens.textMuted,
                            ),
                            const SizedBox(width: LyraSpacing.sm),
                          ],
                          Flexible(
                            child: Semantics(
                              liveRegion: true,
                              child: Text(
                                _isRunning
                                    ? (progress?.message ??
                                          'Running metadata parser...')
                                    : widget.isImporting
                                    ? '${applicablePending.length} completed proposal(s) queued until import finishes.'
                                    : 'Run cancelled — ${applicablePending.length} completed proposal(s) ready.',
                                key: const Key(
                                  'metadata_parser_progress_message',
                                ),
                                style: LyraTypography.small(tokens),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (_isRunning)
                        LyraButton.outline(
                          key: const Key('metadata_parser_cancel_button'),
                          size: LyraButtonSize.sm,
                          onPressed: _cancelActiveRun,
                          child: bannerBtnLabel('Cancel'),
                        )
                      else
                        Wrap(
                          spacing: LyraSpacing.xs,
                          runSpacing: LyraSpacing.xs,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            LyraButton.ghost(
                              key: const Key(
                                'metadata_parser_discard_partial_button',
                              ),
                              size: LyraButtonSize.sm,
                              onPressed: widget.isImporting
                                  ? null
                                  : () => setState(() {
                                      _pendingCancelledProposals =
                                          const <ParsedMetadataProposal>[];
                                    }),
                              child: bannerBtnLabel('Discard'),
                            ),
                            LyraButton(
                              key: const Key(
                                'metadata_parser_apply_partial_button',
                              ),
                              size: LyraButtonSize.sm,
                              onPressed: widget.isImporting
                                  ? null
                                  : () => _applyProposals(
                                      applicablePending,
                                      skipManuallyEdited: true,
                                    ),
                              child: bannerBtnLabel(
                                'Apply Completed (${applicablePending.length})',
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                  if (_isRunning) ...[
                    const SizedBox(height: LyraSpacing.sm),
                    Semantics(
                      label: 'Parsing progress',
                      value: '${(ratio * 100).round()}%',
                      child: ClipRRect(
                        borderRadius: LyraRadius.fullRadius,
                        child: SizedBox(
                          height: 4.0,
                          child: Stack(
                            children: [
                              Container(
                                color: tokens.textMuted.withValues(alpha: 0.28),
                              ),
                              FractionallySizedBox(
                                alignment: AlignmentDirectional.centerStart,
                                widthFactor: ratio,
                                child: Container(color: tokens.primary),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      );
    }

    if (errorBanner != null && progressBanner != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [errorBanner, progressBanner],
      );
    }
    return errorBanner ?? progressBanner ?? const SizedBox.shrink();
  }

  List<_DiffListEntry> _buildFlatDiffEntries() {
    if (_activeItems.isEmpty) return const <_DiffListEntry>[];
    final flatEntries = <_DiffListEntry>[];
    if (!_groupByTopLevelFolder) {
      for (final item in _activeItems) {
        final draft = _draftsById[item.itemId];
        if (draft != null) {
          flatEntries.add(_TrackRowEntry(draft));
        }
      }
      return flatEntries;
    }

    final grouped = _router.groupCandidates(
      _activeItems,
      groupByTopLevelFolder: true,
      commonRoot: widget.commonRoot,
    );
    final activeFilter =
        (widget.activeFolderFilter != null &&
            grouped.containsKey(widget.activeFolderFilter))
        ? widget.activeFolderFilter
        : null;
    final collapsedSet = _effectiveCollapsedFolders;
    var groupIndex = 0;
    for (final group in grouped.entries) {
      if (activeFilter != null && group.key != activeFilter) {
        continue;
      }
      final isCollapsed = collapsedSet.contains(group.key);
      flatEntries.add(
        _GroupHeaderEntry(
          groupKey: group.key,
          trackCount: group.value.length,
          itemIds: [for (final item in group.value) item.itemId],
          isFirstGroup: groupIndex == 0,
          isCollapsed: isCollapsed,
        ),
      );
      if (!isCollapsed) {
        for (final item in group.value) {
          final draft = _draftsById[item.itemId];
          if (draft != null) {
            flatEntries.add(_TrackRowEntry(draft));
          }
        }
      }
      groupIndex++;
    }
    return flatEntries;
  }

  static String _diffEntryKeyValue(_DiffListEntry entry) => switch (entry) {
    _GroupHeaderEntry() => 'group_entry_${entry.groupKey}',
    _TrackRowEntry() => 'track_entry_${entry.draft.probeItem.itemId}',
  };

  Widget _buildDiffEntryWidget(LyraThemeTokens tokens, _DiffListEntry entry) {
    final entryKey = ValueKey<String>(_diffEntryKeyValue(entry));
    return switch (entry) {
      _GroupHeaderEntry() => () {
        final unlockedGroupIds = [
          for (final id in entry.itemIds)
            if (!widget.lockedItemIds.contains(id)) id,
        ];
        final selectedInGroup = unlockedGroupIds
            .where((id) => _draftsById[id]?.approved ?? false)
            .length;
        final allSelected =
            unlockedGroupIds.isNotEmpty &&
            selectedInGroup == unlockedGroupIds.length;
        final indeterminate =
            selectedInGroup > 0 && selectedInGroup < unlockedGroupIds.length;
        final groupDisabled =
            widget.isImporting ||
            _isAnyParsingActive ||
            unlockedGroupIds.isEmpty;

        void toggleGroup() {
          if (groupDisabled) return;
          _setInclusionForItemIds(unlockedGroupIds, !allSelected);
        }

        return Padding(
          key: entryKey,
          padding: EdgeInsets.only(
            top: entry.isFirstGroup ? 0.0 : LyraSpacing.md,
            bottom: LyraSpacing.xs,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) => Row(
              key: Key('metadata_parser_group_${entry.groupKey}'),
              children: [
                Semantics(
                  label: 'Include all tracks in ${entry.groupKey}',
                  child: LyraCheckbox(
                    key: Key(
                      'metadata_parser_group_checkbox_${entry.groupKey}',
                    ),
                    value: allSelected,
                    indeterminate: indeterminate,
                    enabled: !groupDisabled,
                    onChanged: (_) => toggleGroup(),
                  ),
                ),
                const SizedBox(width: LyraSpacing.xs),
                Expanded(
                  child: _FolderGroupHeaderToggle(
                    toggleKey: Key(
                      'metadata_parser_group_toggle_${entry.groupKey}',
                    ),
                    groupKey: entry.groupKey,
                    trackCount: entry.trackCount,
                    selectedInGroup: selectedInGroup,
                    isCollapsed: entry.isCollapsed,
                    maxCountWidth: constraints.maxWidth * 0.4,
                    tokens: tokens,
                    onToggle: () => _toggleFolderCollapsed(entry.groupKey),
                  ),
                ),
              ],
            ),
          ),
        );
      }(),
      _TrackRowEntry() => Padding(
        key: entryKey,
        padding: const EdgeInsets.only(bottom: LyraSpacing.sm),
        child: _buildDiffRowCard(tokens, entry.draft),
      ),
    };
  }

  Widget _buildGroupedDiffSliverList(
    LyraThemeTokens tokens,
    List<_DiffListEntry> flatEntries,
  ) {
    final indexByKey = <String, int>{
      for (var i = 0; i < flatEntries.length; i++)
        _diffEntryKeyValue(flatEntries[i]): i,
    };
    return SliverList.builder(
      key: const Key('metadata_parser_diff_list'),
      itemCount: flatEntries.length,
      findChildIndexCallback: (Key key) {
        if (key is ValueKey<String>) {
          return indexByKey[key.value];
        }
        return null;
      },
      itemBuilder: (context, index) =>
          _buildDiffEntryWidget(tokens, flatEntries[index]),
    );
  }

  Widget _buildGroupedDiffList(
    LyraThemeTokens tokens,
    List<_DiffListEntry> flatEntries,
  ) {
    final indexByKey = <String, int>{
      for (var i = 0; i < flatEntries.length; i++)
        _diffEntryKeyValue(flatEntries[i]): i,
    };
    return ListView.builder(
      key: const Key('metadata_parser_diff_list'),
      primary: false,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: flatEntries.length,
      findChildIndexCallback: (Key key) {
        if (key is ValueKey<String>) {
          return indexByKey[key.value];
        }
        return null;
      },
      itemBuilder: (context, index) =>
          _buildDiffEntryWidget(tokens, flatEntries[index]),
    );
  }

  Widget _buildDiffRowCard(
    LyraThemeTokens tokens,
    MetadataProposalDraft draft,
  ) {
    final item = draft.probeItem;
    final ctrl = _controllersById[item.itemId]!;
    final isSingleRunning = _runningSingleItemId == item.itemId;
    final statusLabel = widget.itemStatusLabels[item.itemId];
    final subtitle = widget.itemSubtitles[item.itemId];

    final isItemLocked = widget.lockedItemIds.contains(item.itemId);
    final isRowLocked =
        widget.isImporting || _isRunning || isSingleRunning || isItemLocked;
    final trackSemanticName = (item.rawTitle?.trim().isNotEmpty ?? false)
        ? item.rawTitle!.trim()
        : (item.relativePath.trim().isNotEmpty
              ? item.relativePath
              : item.sourcePath);

    return LayoutBuilder(
      builder: (context, constraints) {
        final textScale = MediaQuery.textScalerOf(context).scale(1.0);
        final isWide =
            constraints.maxWidth >= 640.0 * math.max(1.0, textScale * 0.75);
        final innerCardWidth = constraints.maxWidth.isFinite
            ? math.max(0.0, constraints.maxWidth - (LyraSpacing.md * 2))
            : double.infinity;
        final maxHeaderButtonLabelWidth = innerCardWidth.isFinite
            ? math.max(0.0, innerCardWidth - 64.0)
            : double.infinity;

        Widget headerButtonLabel(String text, {String? semanticsLabel}) =>
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxHeaderButtonLabelWidth),
              child: Text(
                text,
                semanticsLabel: semanticsLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            );

        final rawPane = _buildRawPane(tokens, item, subtitle);
        final proposedPane = _buildProposedPane(
          tokens: tokens,
          draft: draft,
          ctrl: ctrl,
          isSingleRunning: isSingleRunning,
        );

        final cardHeader = Container(
          key: Key('metadata_row_header_${item.itemId}'),
          padding: const EdgeInsets.only(bottom: LyraSpacing.xs),
          margin: const EdgeInsets.only(bottom: LyraSpacing.xs),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: tokens.borderSubtle)),
          ),
          child: Wrap(
            spacing: LyraSpacing.sm,
            runSpacing: LyraSpacing.xs,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              LyraTooltip(
                message:
                    'Controls Import Approved and Selected Only scope (Shift+Click for range)',
                excludeFromSemantics: true,
                child: MouseRegion(
                  cursor: isRowLocked
                      ? SystemMouseCursors.basic
                      : SystemMouseCursors.click,
                  child: GestureDetector(
                    key: Key('metadata_row_select_strip_${item.itemId}'),
                    behavior: HitTestBehavior.opaque,
                    onTap: isRowLocked
                        ? null
                        : () => _toggleDraftInclusion(draft),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2.0),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: constraints.maxWidth.isFinite
                              ? math.max(
                                  0.0,
                                  constraints.maxWidth - (LyraSpacing.md * 2),
                                )
                              : double.infinity,
                        ),
                        child: Wrap(
                          spacing: LyraSpacing.xs,
                          runSpacing: 2.0,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Semantics(
                              label: 'Approve $trackSemanticName for import',
                              child: LyraCheckbox(
                                key: Key(
                                  'metadata_approve_checkbox_${item.itemId}',
                                ),
                                value: draft.approved,
                                enabled: !isRowLocked,
                                onChanged: (val) => _toggleDraftInclusion(
                                  draft,
                                  explicitValue: val,
                                ),
                              ),
                            ),
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: maxHeaderButtonLabelWidth,
                              ),
                              child: Text(
                                'Include in Import',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: LyraTypography.small(tokens).copyWith(
                                  color: (draft.approved && !isRowLocked)
                                      ? tokens.text
                                      : tokens.textMuted,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (statusLabel != null &&
                                statusLabel.isNotEmpty) ...[
                              Text(
                                '·',
                                style: LyraTypography.small(
                                  tokens,
                                ).copyWith(color: tokens.textMuted),
                              ),
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: maxHeaderButtonLabelWidth,
                                ),
                                child: Text(
                                  statusLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: LyraTypography.small(tokens).copyWith(
                                    color: tokens.textMuted,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Wrap(
                spacing: LyraSpacing.xs,
                runSpacing: LyraSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (_isAiEnabled || isSingleRunning)
                    LyraTooltip(
                      message: isSingleRunning
                          ? 'Cancel AI parser for this track'
                          : 'Re-run AI Parser on this track',
                      excludeFromSemantics: true,
                      child: LyraButton.ghost(
                        key: Key('metadata_rerun_row_${item.itemId}'),
                        size: LyraButtonSize.sm,
                        onPressed: isSingleRunning
                            ? () => _singleRowToken?.cancel()
                            : (_isRunning ||
                                  _runningSingleItemId != null ||
                                  widget.isImporting ||
                                  isItemLocked)
                            ? null
                            : () => _rerunSingleRow(item),
                        leading: isSingleRunning
                            ? const LyraSpinner(size: 13.0)
                            : const Icon(LucideIcons.sparkles, size: 13.0),
                        child: headerButtonLabel(
                          isSingleRunning ? 'Cancel' : 'Re-run',
                          semanticsLabel: isSingleRunning
                              ? 'Cancel AI parser for $trackSemanticName'
                              : 'Re-run AI parser for $trackSemanticName',
                        ),
                      ),
                    ),
                  LyraTooltip(
                    message: 'Revert to raw container tags',
                    excludeFromSemantics: true,
                    child: LyraButton.ghost(
                      key: Key('metadata_revert_row_${item.itemId}'),
                      size: LyraButtonSize.sm,
                      onPressed: isRowLocked
                          ? null
                          : () => _revertRowToRawTag(draft),
                      leading: const Icon(LucideIcons.rotateCcw, size: 13.0),
                      child: headerButtonLabel(
                        'Revert to Raw Tag',
                        semanticsLabel: 'Revert $trackSemanticName to raw tag',
                      ),
                    ),
                  ),
                  if (widget.onRemoveItem != null)
                    LyraTooltip(
                      message: 'Remove from import queue',
                      excludeFromSemantics: true,
                      child: LyraButton.ghost(
                        key: Key('metadata_remove_row_${item.itemId}'),
                        size: LyraButtonSize.sm,
                        onPressed: isRowLocked
                            ? null
                            : () => widget.onRemoveItem!(item.itemId),
                        leading: const Icon(LucideIcons.x, size: 13.0),
                        child: headerButtonLabel(
                          'Remove',
                          semanticsLabel:
                              'Remove $trackSemanticName from import queue',
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );

        return Container(
          key: Key('metadata_diff_row_${item.itemId}'),
          padding: const EdgeInsets.all(LyraSpacing.md),
          decoration: BoxDecoration(
            color: tokens.card,
            borderRadius: LyraRadius.mdRadius,
            border: Border.all(
              color: draft.approved
                  ? tokens.border
                  : tokens.borderSubtle.withValues(alpha: 0.6),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              cardHeader,
              if (isWide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 4,
                      child: Container(
                        padding: const EdgeInsets.only(right: LyraSpacing.md),
                        decoration: BoxDecoration(
                          border: Border(
                            right: BorderSide(color: tokens.borderSubtle),
                          ),
                        ),
                        child: rawPane,
                      ),
                    ),
                    const SizedBox(width: LyraSpacing.md),
                    Expanded(flex: 6, child: proposedPane),
                  ],
                )
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    rawPane,
                    Container(
                      height: 1.0,
                      margin: const EdgeInsets.symmetric(
                        vertical: LyraSpacing.sm,
                      ),
                      color: tokens.borderSubtle,
                    ),
                    proposedPane,
                  ],
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildRawPane(
    LyraThemeTokens tokens,
    MetadataProbeItem item,
    String? subtitle,
  ) {
    final displayPath = item.relativePath.trim().isNotEmpty
        ? item.relativePath
        : item.sourcePath;
    final rawArtistsText = item.effectiveRawArtists.isNotEmpty
        ? item.effectiveRawArtists.join(' ; ')
        : '—';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Raw Tags & Path',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: LyraTypography.small(
            tokens,
          ).copyWith(color: tokens.textMuted, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: LyraSpacing.xs),
        Text(
          displayPath,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: LyraTypography.mono(
            tokens,
            fontSize: 11.5,
          ).copyWith(color: tokens.textMuted),
        ),
        if (subtitle != null && subtitle.isNotEmpty) ...[
          const SizedBox(height: 2.0),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: LyraTypography.small(
              tokens,
            ).copyWith(color: tokens.textMuted, fontSize: 11.5),
          ),
        ],
        const SizedBox(height: LyraSpacing.sm),
        _RawFieldLine(
          label: 'Title',
          value: item.rawTitle ?? '—',
          tokens: tokens,
        ),
        _RawFieldLine(label: 'Artist', value: rawArtistsText, tokens: tokens),
        if (item.rawArtists.length >= 2)
          Padding(
            padding: const EdgeInsets.only(top: 2.0, bottom: 2.0),
            child: Text(
              'Native multi-value tag (${item.rawArtists.length} entries)',
              style: LyraTypography.small(
                tokens,
              ).copyWith(color: tokens.textMuted, fontSize: 11.0),
            ),
          ),
        _RawFieldLine(
          label: 'Album',
          value: item.rawAlbum ?? '—',
          tokens: tokens,
        ),
        if (item.composer != null && item.composer!.trim().isNotEmpty)
          _RawFieldLine(
            label: 'Composer',
            value: item.composer!,
            tokens: tokens,
          ),
        if (item.trackNumber != null)
          _RawFieldLine(
            label: 'Track #',
            value: item.trackNumber.toString(),
            tokens: tokens,
          ),
      ],
    );
  }

  Widget _buildProposedPane({
    required LyraThemeTokens tokens,
    required MetadataProposalDraft draft,
    required _RowControllers ctrl,
    required bool isSingleRunning,
  }) {
    final item = draft.probeItem;
    final isItemLocked = widget.lockedItemIds.contains(item.itemId);
    final isRowLocked =
        widget.isImporting || _isRunning || isSingleRunning || isItemLocked;
    final trackSemanticName = (item.rawTitle?.trim().isNotEmpty ?? false)
        ? item.rawTitle!.trim()
        : (item.relativePath.trim().isNotEmpty
              ? item.relativePath
              : item.sourcePath);

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        final textScale = MediaQuery.textScalerOf(context).scale(1.0);
        final stackFieldPairs =
            !maxWidth.isFinite ||
            maxWidth < 380.0 * math.max(1.0, textScale * 0.85);
        final maxButtonLabelWidth = maxWidth.isFinite
            ? math.max(0.0, maxWidth - 64.0)
            : double.infinity;
        final addArtistWidth = maxWidth.isFinite
            ? math.min(180.0, maxWidth)
            : 180.0;
        final chipMaxWidth = maxWidth.isFinite
            ? math.min(260.0, maxWidth)
            : 260.0;

        Widget rowButtonLabel(String text, {String? semanticsLabel}) =>
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxButtonLabelWidth),
              child: Text(
                text,
                semanticsLabel: semanticsLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            );

        Widget buildFluidField({
          required String label,
          required String semanticLabel,
          required Widget child,
        }) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: LyraTypography.small(tokens).copyWith(
                    fontSize: 11.0,
                    fontWeight: FontWeight.w600,
                    color: tokens.textMuted,
                  ),
                ),
              ),
              const SizedBox(height: LyraSpacing.xs),
              Semantics(label: semanticLabel, child: child),
            ],
          );
        }

        final titleField = buildFluidField(
          label: 'Title',
          semanticLabel: 'Title for $trackSemanticName',
          child: LyraInput(
            key: Key('metadata_title_input_${item.itemId}'),
            controller: ctrl.title,
            enabled: !isRowLocked,
            placeholder: 'Track title',
            inputFormatters: [_stripNulFormatter],
            onChanged: (val) {
              if (isRowLocked) return;
              final needsUiRefresh =
                  !draft.isManuallyEdited &&
                  (draft.isFromAi ||
                      (draft.aiReasoning?.trim().isNotEmpty ?? false));
              final sanitized = val.replaceAll('\x00', '');
              draft.title = trimUnicodeWhitespace(sanitized).isEmpty
                  ? null
                  : sanitized;
              draft.isManuallyEdited = true;
              if (needsUiRefresh) setState(() {});
              _emitDraftsChanged();
            },
          ),
        );

        final trackNumField = buildFluidField(
          label: 'Track #',
          semanticLabel: 'Track # for $trackSemanticName',
          child: LyraInput(
            key: Key('metadata_track_num_input_${item.itemId}'),
            controller: ctrl.trackNumber,
            enabled: !isRowLocked,
            placeholder: '#',
            keyboardType: TextInputType.number,
            inputFormatters: [_positiveTrackNumberFormatter],
            onChanged: (val) {
              if (isRowLocked) return;
              final needsUiRefresh =
                  !draft.isManuallyEdited &&
                  (draft.isFromAi ||
                      (draft.aiReasoning?.trim().isNotEmpty ?? false));
              final parsed = int.tryParse(val.trim());
              draft.trackNumber = (parsed != null && parsed >= 1)
                  ? parsed
                  : null;
              draft.isManuallyEdited = true;
              if (needsUiRefresh) setState(() {});
              _emitDraftsChanged();
            },
          ),
        );

        final albumField = buildFluidField(
          label: 'Album',
          semanticLabel: 'Album for $trackSemanticName',
          child: LyraMetadataAutocompleteField(
            inputKey: Key('metadata_album_input_${item.itemId}'),
            controller: ctrl.album,
            focusNode: ctrl.albumFocusNode,
            enabled: !isRowLocked,
            placeholder: 'Album title',
            suggestions: widget.libraryContext.albums,
            itemIcon: LucideIcons.disc3,
            tokens: tokens,
            inputFormatters: [_stripNulFormatter],
            onChanged: (val) {
              if (isRowLocked) return;
              final needsUiRefresh =
                  !draft.isManuallyEdited &&
                  (draft.isFromAi ||
                      (draft.aiReasoning?.trim().isNotEmpty ?? false));
              final sanitized = val.replaceAll('\x00', '');
              draft.album = trimUnicodeWhitespace(sanitized).isEmpty
                  ? null
                  : sanitized;
              draft.isManuallyEdited = true;
              if (needsUiRefresh) setState(() {});
              _emitDraftsChanged();
            },
          ),
        );

        final workField = buildFluidField(
          label: 'Work',
          semanticLabel: 'Work for $trackSemanticName',
          child: LyraMetadataAutocompleteField(
            inputKey: Key('metadata_work_input_${item.itemId}'),
            controller: ctrl.work,
            focusNode: ctrl.workFocusNode,
            enabled: !isRowLocked,
            placeholder: 'Optional work',
            suggestions: widget.libraryContext.works,
            itemIcon: LucideIcons.music,
            tokens: tokens,
            inputFormatters: [_stripNulFormatter],
            onChanged: (val) {
              if (isRowLocked) return;
              final needsUiRefresh =
                  !draft.isManuallyEdited &&
                  (draft.isFromAi ||
                      (draft.aiReasoning?.trim().isNotEmpty ?? false));
              final sanitized = val.replaceAll('\x00', '');
              draft.work = trimUnicodeWhitespace(sanitized).isEmpty
                  ? null
                  : sanitized;
              draft.isManuallyEdited = true;
              if (needsUiRefresh) setState(() {});
              _emitDraftsChanged();
            },
          ),
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: LyraSpacing.xs,
              runSpacing: LyraSpacing.xs,
              children: [
                Text(
                  'Proposed DB Fields',
                  style: LyraTypography.small(
                    tokens,
                  ).copyWith(color: tokens.text, fontWeight: FontWeight.w600),
                ),
                if (draft.isFromAi && !draft.isManuallyEdited)
                  Text(
                    '· AI suggested',
                    key: Key('metadata_ai_attribution_${item.itemId}'),
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(color: tokens.textMuted),
                  ),
              ],
            ),
            const SizedBox(height: LyraSpacing.sm),

            // Aligned 2-row fluid grid: consistent field positions across every track
            // while giving Title, Album, and Work generous horizontal room.
            if (stackFieldPairs) ...[
              titleField,
              const SizedBox(height: LyraSpacing.sm),
              albumField,
              const SizedBox(height: LyraSpacing.sm),
              workField,
              const SizedBox(height: LyraSpacing.sm),
              SizedBox(width: math.min(110.0, maxWidth), child: trackNumField),
            ] else ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: titleField),
                  const SizedBox(width: LyraSpacing.sm),
                  SizedBox(width: 88.0, child: trackNumField),
                ],
              ),
              const SizedBox(height: LyraSpacing.sm),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: albumField),
                  const SizedBox(width: LyraSpacing.sm),
                  Expanded(child: workField),
                ],
              ),
            ],
            const SizedBox(height: LyraSpacing.sm),

            // Multi-artist chips with explicit role dropdown + autocomplete add input
            Text(
              'Artists',
              style: LyraTypography.small(
                tokens,
              ).copyWith(color: tokens.textMuted),
            ),
            const SizedBox(height: LyraSpacing.xs),
            Wrap(
              spacing: LyraSpacing.xs,
              runSpacing: LyraSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ...() {
                  final seenArtistKeys = <String, int>{};
                  final chips = <Widget>[];
                  for (var i = 0; i < draft.artists.length; i++) {
                    final norm = normalizeArtistName(draft.artists[i].name);
                    final count = seenArtistKeys[norm] ?? 0;
                    seenArtistKeys[norm] = count + 1;
                    final suffix = count == 0 ? norm : '${norm}_$count';
                    chips.add(
                      _ArtistRoleChip(
                        key: Key('metadata_artist_chip_${item.itemId}_$suffix'),
                        roleSelectKey: Key(
                          'metadata_artist_role_select_${item.itemId}_$suffix',
                        ),
                        removeButtonKey: Key(
                          'metadata_artist_remove_${item.itemId}_$suffix',
                        ),
                        credit: draft.artists[i],
                        tokens: tokens,
                        enabled: !isRowLocked,
                        maxWidth: chipMaxWidth,
                        onRoleChanged: (nextRole) =>
                            _setArtistRole(draft, i, nextRole),
                        onRemove: () => _removeArtistCredit(draft, i),
                      ),
                    );
                  }
                  return chips;
                }(),

                SizedBox(
                  width: addArtistWidth,
                  child: Semantics(
                    label: 'Add artist for $trackSemanticName',
                    child: LyraArtistAutocompleteInput(
                      inputKey: Key('metadata_add_artist_input_${item.itemId}'),
                      controller: ctrl.newArtist,
                      focusNode: ctrl.newArtistFocusNode,
                      enabled: !isRowLocked,
                      placeholder: 'Add artist...',
                      knownArtistNames: widget.libraryContext.artistNames,
                      aliasEntries: widget.libraryContext.aliasEntries,
                      excludedNormalizedArtistNames: {
                        for (final credit in draft.artists)
                          normalizeArtistName(credit.name),
                      },
                      tokens: tokens,
                      inputFormatters: [_stripNulFormatter],
                      onCommitArtist: (artistName) =>
                          _addArtistCredit(draft, overrideName: artistName),
                    ),
                  ),
                ),
                LyraButton.outline(
                  key: Key('metadata_add_artist_btn_${item.itemId}'),
                  size: LyraButtonSize.sm,
                  onPressed: isRowLocked ? null : () => _addArtistCredit(draft),
                  child: rowButtonLabel(
                    'Add',
                    semanticsLabel: 'Add new artist to $trackSemanticName',
                  ),
                ),
              ],
            ),

            // Detected Aliases approval checkboxes
            if (draft.aliasApprovals.isNotEmpty) ...[
              const SizedBox(height: LyraSpacing.sm),
              Text(
                'Detected Aliases',
                style: LyraTypography.small(
                  tokens,
                ).copyWith(color: tokens.textMuted),
              ),
              const SizedBox(height: LyraSpacing.xs),
              for (var i = 0; i < draft.aliasApprovals.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: LyraSpacing.xs),
                  child: MergeSemantics(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Semantics(
                          label:
                              draft.aliasApprovals[i].note != null &&
                                  draft.aliasApprovals[i].note!
                                      .trim()
                                      .isNotEmpty
                              ? 'Approve alias ${draft.aliasApprovals[i].aliasName} to ${draft.aliasApprovals[i].canonicalArtistName} (${draft.aliasApprovals[i].note})'
                              : 'Approve alias ${draft.aliasApprovals[i].aliasName} to ${draft.aliasApprovals[i].canonicalArtistName}',
                          child: LyraCheckbox(
                            key: Key(
                              'metadata_alias_checkbox_${item.itemId}_$i',
                            ),
                            value: draft.aliasApprovals[i].approved,
                            enabled: !isRowLocked,
                            onChanged: (val) {
                              if (isRowLocked) return;
                              setState(() {
                                draft.aliasApprovals[i].approved = val;
                                draft.isManuallyEdited = true;
                              });
                              _emitDraftsChanged();
                            },
                          ),
                        ),
                        const SizedBox(width: LyraSpacing.xs),
                        Expanded(
                          child: MouseRegion(
                            cursor: !isRowLocked
                                ? SystemMouseCursors.click
                                : SystemMouseCursors.basic,
                            child: GestureDetector(
                              excludeFromSemantics: true,
                              behavior: HitTestBehavior.opaque,
                              onTap: isRowLocked
                                  ? null
                                  : () {
                                      setState(() {
                                        draft.aliasApprovals[i].approved =
                                            !draft.aliasApprovals[i].approved;
                                        draft.isManuallyEdited = true;
                                      });
                                      _emitDraftsChanged();
                                    },
                              child: ExcludeSemantics(
                                child: Text(
                                  draft.aliasApprovals[i].note != null &&
                                          draft.aliasApprovals[i].note!
                                              .trim()
                                              .isNotEmpty
                                      ? 'Record "${draft.aliasApprovals[i].aliasName}" → "${draft.aliasApprovals[i].canonicalArtistName}" (${draft.aliasApprovals[i].note})'
                                      : 'Record "${draft.aliasApprovals[i].aliasName}" → "${draft.aliasApprovals[i].canonicalArtistName}"',
                                  softWrap: true,
                                  style: LyraTypography.small(tokens).copyWith(
                                    color: isRowLocked
                                        ? tokens.textMuted
                                        : tokens.text,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],

            // Subtle AI reasoning note (Spec §4.4)
            if (!draft.isManuallyEdited &&
                draft.aiReasoning != null &&
                draft.aiReasoning!.trim().isNotEmpty) ...[
              const SizedBox(height: LyraSpacing.xs),
              Text(
                draft.aiReasoning!,
                key: Key('metadata_ai_reasoning_${item.itemId}'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: LyraTypography.small(
                  tokens,
                ).copyWith(color: tokens.textMuted, fontSize: 11.5),
              ),
            ],

            // Warnings (only highlight genuine warnings, quiet defaults otherwise)
            if (draft.warnings.isNotEmpty) ...[
              const SizedBox(height: LyraSpacing.xs),
              Text(
                'Warnings: ${draft.warnings.join(', ')}',
                style: LyraTypography.small(
                  tokens,
                ).copyWith(color: tokens.destructive),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _MetricText extends StatelessWidget {
  final String label;
  final String value;
  final LyraThemeTokens tokens;
  final bool emphasize;

  const _MetricText({
    required this.label,
    required this.value,
    required this.tokens,
    this.emphasize = false,
  });

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '$label: ',
            style: LyraTypography.small(
              tokens,
            ).copyWith(color: tokens.secondaryForeground, fontSize: 12.0),
          ),
          TextSpan(
            text: value,
            style: LyraTypography.small(tokens).copyWith(
              color: tokens.text,
              fontWeight: emphasize ? FontWeight.w600 : FontWeight.w500,
              fontSize: 12.0,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _RawFieldLine extends StatelessWidget {
  final String label;
  final String value;
  final LyraThemeTokens tokens;

  const _RawFieldLine({
    required this.label,
    required this.value,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 3.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 64.0, maxWidth: 112.0),
            child: Padding(
              padding: const EdgeInsets.only(right: LyraSpacing.xs),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: LyraTypography.small(
                  tokens,
                ).copyWith(color: tokens.textMuted),
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: LyraTypography.small(tokens).copyWith(fontSize: 12.0),
            ),
          ),
        ],
      ),
    );
  }
}

class _ArtistRoleChip extends StatelessWidget {
  final Key? roleSelectKey;
  final Key? removeButtonKey;
  final ProposedArtistCredit credit;
  final LyraThemeTokens tokens;
  final bool enabled;
  final double maxWidth;
  final ValueChanged<ArtistCreditRole> onRoleChanged;
  final VoidCallback onRemove;

  const _ArtistRoleChip({
    super.key,
    this.roleSelectKey,
    this.removeButtonKey,
    required this.credit,
    required this.tokens,
    this.enabled = true,
    this.maxWidth = 260.0,
    required this.onRoleChanged,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final roleLabel = ArtistRoleConstants.labelOf(credit.role.name);
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Opacity(
        opacity: enabled ? 1.0 : 0.5,
        child: Container(
          constraints: const BoxConstraints(minHeight: 28.0),
          decoration: BoxDecoration(
            color: tokens.secondary,
            borderRadius: LyraRadius.fullRadius,
            border: Border.all(color: tokens.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.only(
                    left: LyraSpacing.sm,
                    right: LyraSpacing.xs,
                  ),
                  child: Text(
                    credit.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(fontWeight: FontWeight.w500, color: tokens.text),
                  ),
                ),
              ),
              Container(width: 1.0, height: 14.0, color: tokens.borderSubtle),
              Flexible(
                child: LyraTooltip(
                  message: 'Select role for ${credit.name}',
                  excludeFromSemantics: true,
                  child: Semantics(
                    container: true,
                    button: true,
                    enabled: enabled,
                    label: 'Role for ${credit.name}',
                    value: roleLabel,
                    child: LyraSelect<ArtistCreditRole>(
                      key: roleSelectKey,
                      value: credit.role,
                      enabled: enabled,
                      popoverWidth: 140.0,
                      items: [
                        for (final role in ArtistCreditRole.values)
                          LyraSelectItem<ArtistCreditRole>(
                            value: role,
                            label: ArtistRoleConstants.labelOf(role.name),
                          ),
                      ],
                      onChanged: onRoleChanged,
                      triggerBuilder: (context, selectedItem) =>
                          ExcludeSemantics(
                            child: _RoleDropdownTrigger(
                              label: selectedItem?.label ?? roleLabel,
                              tokens: tokens,
                              enabled: enabled,
                            ),
                          ),
                    ),
                  ),
                ),
              ),
              Container(width: 1.0, height: 14.0, color: tokens.borderSubtle),
              LyraTooltip(
                message: 'Remove artist',
                excludeFromSemantics: true,
                child: _ChipActionTarget(
                  key: removeButtonKey,
                  tokens: tokens,
                  enabled: enabled,
                  semanticLabel: 'Remove ${credit.name}',
                  onActivate: onRemove,
                  child: Icon(
                    LucideIcons.x,
                    size: 12.0,
                    color: tokens.textMuted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RoleDropdownTrigger extends StatefulWidget {
  final String label;
  final LyraThemeTokens tokens;
  final bool enabled;

  const _RoleDropdownTrigger({
    required this.label,
    required this.tokens,
    required this.enabled,
  });

  @override
  State<_RoleDropdownTrigger> createState() => _RoleDropdownTriggerState();
}

class _RoleDropdownTriggerState extends State<_RoleDropdownTrigger> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final showHover = widget.enabled && _hovered;
    return MouseRegion(
      onEnter: (_) {
        if (mounted && !_hovered) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (mounted && _hovered) setState(() => _hovered = false);
      },
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 28.0),
        child: DecoratedBox(
          decoration: showHover
              ? BoxDecoration(color: tokens.surfaceElevatedHover)
              : const BoxDecoration(),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: LyraSpacing.xs + 2.0,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: LyraTypography.small(tokens).copyWith(
                      fontSize: 11.5,
                      color: tokens.secondaryForeground,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 2.0),
                Icon(
                  LucideIcons.chevronDown,
                  size: 11.5,
                  color: tokens.textMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ChipActionTarget extends StatefulWidget {
  const _ChipActionTarget({
    super.key,
    required this.tokens,
    required this.enabled,
    required this.semanticLabel,
    required this.onActivate,
    required this.child,
  });

  final LyraThemeTokens tokens;
  final bool enabled;
  final String semanticLabel;
  final VoidCallback onActivate;
  final Widget child;

  @override
  State<_ChipActionTarget> createState() => _ChipActionTargetState();
}

class _ChipActionTargetState extends State<_ChipActionTarget> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final showFocus = widget.enabled && _focused;
    final showHover = widget.enabled && _hovered;
    return Semantics(
      container: true,
      button: true,
      enabled: widget.enabled,
      label: widget.semanticLabel,
      onTap: widget.enabled ? widget.onActivate : null,
      child: FocusableActionDetector(
        enabled: widget.enabled,
        mouseCursor: widget.enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        onShowFocusHighlight: (focused) {
          if (mounted && _focused != focused) {
            setState(() => _focused = focused);
          }
        },
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              if (widget.enabled) widget.onActivate();
              return null;
            },
          ),
        },
        child: MouseRegion(
          onEnter: (_) {
            if (mounted && !_hovered) setState(() => _hovered = true);
          },
          onExit: (_) {
            if (mounted && _hovered) setState(() => _hovered = false);
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.enabled ? widget.onActivate : null,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minWidth: 28.0,
                minHeight: 28.0,
              ),
              child: DecoratedBox(
                decoration: (showFocus || showHover)
                    ? BoxDecoration(
                        color: showHover ? tokens.surfaceElevatedHover : null,
                        borderRadius: LyraRadius.fullRadius,
                        border: showFocus
                            ? Border.all(color: tokens.ring, width: 1.5)
                            : null,
                      )
                    : const BoxDecoration(),
                child: Center(
                  widthFactor: 1.0,
                  child: ExcludeSemantics(child: widget.child),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

sealed class _DiffListEntry {
  const _DiffListEntry();
}

final class _GroupHeaderEntry extends _DiffListEntry {
  final String groupKey;
  final int trackCount;
  final List<String> itemIds;
  final bool isFirstGroup;
  final bool isCollapsed;

  const _GroupHeaderEntry({
    required this.groupKey,
    required this.trackCount,
    required this.itemIds,
    required this.isFirstGroup,
    required this.isCollapsed,
  });
}

final class _TrackRowEntry extends _DiffListEntry {
  final MetadataProposalDraft draft;

  const _TrackRowEntry(this.draft);
}

class _FolderGroupHeaderToggle extends StatefulWidget {
  final Key toggleKey;
  final String groupKey;
  final int trackCount;
  final int selectedInGroup;
  final bool isCollapsed;
  final double maxCountWidth;
  final LyraThemeTokens tokens;
  final VoidCallback onToggle;

  const _FolderGroupHeaderToggle({
    required this.toggleKey,
    required this.groupKey,
    required this.trackCount,
    required this.selectedInGroup,
    required this.isCollapsed,
    required this.maxCountWidth,
    required this.tokens,
    required this.onToggle,
  });

  @override
  State<_FolderGroupHeaderToggle> createState() =>
      _FolderGroupHeaderToggleState();
}

class _FolderGroupHeaderToggleState extends State<_FolderGroupHeaderToggle> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final countText = widget.isCollapsed
        ? '${widget.trackCount} track${widget.trackCount == 1 ? '' : 's'} (${widget.selectedInGroup} included)'
        : '${widget.trackCount} track${widget.trackCount == 1 ? '' : 's'}';

    return Semantics(
      button: true,
      expanded: !widget.isCollapsed,
      label:
          '${widget.isCollapsed ? 'Expand' : 'Collapse'} folder ${widget.groupKey}',
      onTap: widget.onToggle,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowFocusHighlight: (focused) {
          if (mounted && _focused != focused) {
            setState(() => _focused = focused);
          }
        },
        onShowHoverHighlight: (hovered) {
          if (mounted && _hovered != hovered) {
            setState(() => _hovered = hovered);
          }
        },
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onToggle();
              return null;
            },
          ),
          ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
            onInvoke: (_) {
              widget.onToggle();
              return null;
            },
          ),
        },
        child: GestureDetector(
          key: widget.toggleKey,
          behavior: HitTestBehavior.opaque,
          onTap: widget.onToggle,
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: LyraSpacing.xs,
              vertical: 2.0,
            ),
            decoration: BoxDecoration(
              color: _hovered ? tokens.surfaceElevatedHover : null,
              borderRadius: LyraRadius.smRadius,
              border: Border.all(
                color: _focused ? tokens.ring : const Color(0x00000000),
                width: 1.5,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  widget.isCollapsed
                      ? LucideIcons.chevronRight
                      : LucideIcons.chevronDown,
                  size: 14.0,
                  color: tokens.textMuted,
                ),
                const SizedBox(width: LyraSpacing.xs),
                Icon(LucideIcons.folder, size: 14.0, color: tokens.textMuted),
                const SizedBox(width: LyraSpacing.xs),
                Expanded(
                  child: Text(
                    widget.groupKey,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(fontWeight: FontWeight.w600, color: tokens.text),
                  ),
                ),
                const SizedBox(width: LyraSpacing.xs),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: widget.maxCountWidth),
                  child: Text(
                    countText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: LyraTypography.small(tokens).copyWith(
                      color: tokens.textMuted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
