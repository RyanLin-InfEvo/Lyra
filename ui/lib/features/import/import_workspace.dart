// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shadcn_ui/shadcn_ui.dart' show ShadContextMenuItem;

import '../../core/bridge/lyra_bridge.dart';
import '../../core/utils/unicode_normalizer.dart';
import '../../design_system/contracts/lyra_contracts.dart';
import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_button.dart';
import '../../design_system/widgets/lyra_input.dart';
import '../../design_system/widgets/lyra_spinner.dart';
import '../../design_system/widgets/lyra_tooltip.dart';
import '../../platform/file_picker.dart';
import '../common/entity_context_menu.dart'
    show LyraEntityContextMenu, buildContextMenuDivider;
import '../metadata_engine/adaptive_triage_router.dart';
import '../metadata_engine/ai_assistant_settings.dart';
import '../metadata_engine/deterministic_metadata_gate.dart';
import '../metadata_engine/llm_metadata_parser_service.dart';
import '../models/artist_governance.dart';
import '../models/track.dart';
import '../models/track_probe.dart';
import 'import_guide_dialog.dart';
import 'import_queue_controller.dart';
import 'import_staged_item.dart';
import 'metadata_parser_view.dart';

/// Top-level left-sidebar Import Workspace replacing the legacy modal popup.
///
/// Orchestrates file/folder staging, read-only container probing, embedded
/// [MetadataParserView] normalization, and bottom approval + execution with
/// four-layer overrides (`titleOverride`, `albumOverride`, `workOverride`,
/// `trackNumberOverride`, `artistsOverride`, `aliasesToRecord`).
class ImportWorkspace extends StatefulWidget {
  final ImportQueueController queueController;
  final KnownLibraryContext libraryContext;
  final AiAssistantSettingsController? aiSettingsController;

  /// Optional LLM parser service forwarded to [MetadataParserView].
  ///
  /// Prefer [parserService]; [llmParserService] is retained as a compatibility
  /// alias and takes precedence if provided, though callers must not pass both.
  final LlmMetadataParserService? parserService;
  final LlmMetadataParserService? llmParserService;
  final AdaptiveTriageRouter? triageRouter;

  /// Optional callback to jump directly to Settings → AI Assistant.
  final VoidCallback? onOpenAiSettings;

  /// Read-only Core metadata probe callback (`ProbeTrackMetadata`).
  final Future<TrackProbeMetadata> Function({
    required String sourcePath,
    bool includeCoverThumbnail,
  })?
  onProbeTrack;

  /// Core import callback accepting four-layer Phase 2 overrides via
  /// [ImportEmbeddedFlags].
  final Future<Track> Function({
    required String sourcePath,
    required ImportEmbeddedFlags flags,
  })?
  onImportTrackWithOptions;

  /// Invoked once after an import run finishes with at least one imported track.
  final Future<void> Function(int importedCount)? onBatchComplete;

  /// Optional file/folder picker & scanner overrides for desktop & testing.
  final Future<({bool pickerAvailable, List<String> paths})> Function()?
  onPickFilesWithStatus;
  final Future<({bool pickerAvailable, String? path})> Function()?
  onPickDirectoryWithStatus;
  final Future<DirectoryScanResult> Function(
    String directoryPath, {
    bool includeSubfolders,
    int maxSubfolderDepth,
  })?
  onScanDirectory;
  final Future<LocalPathKind> Function(String path)? onInspectPathKind;

  /// Optional AI executor overrides forwarded to [MetadataParserView] (DI/test).
  final TriageBatchExecutor? customTriageExecutor;
  final ParserBatchExecutor<ParsedMetadataProposal>? customParserExecutor;

  const ImportWorkspace({
    super.key,
    required this.queueController,
    this.libraryContext = KnownLibraryContext.empty,
    this.aiSettingsController,
    this.parserService,
    this.llmParserService,
    this.triageRouter,
    this.onOpenAiSettings,
    this.onProbeTrack,
    this.onImportTrackWithOptions,
    this.onBatchComplete,
    this.onPickFilesWithStatus,
    this.onPickDirectoryWithStatus,
    this.onScanDirectory,
    this.onInspectPathKind,
    this.customTriageExecutor,
    this.customParserExecutor,
  }) : assert(
         parserService == null || llmParserService == null,
         'Provide either parserService or llmParserService, not both.',
       );

  @override
  State<ImportWorkspace> createState() => _ImportWorkspaceState();
}

class _ImportWorkspaceState extends State<ImportWorkspace> {
  static final AdaptiveTriageRouter _groupingHelper = AdaptiveTriageRouter();
  static const int _kMaxTrackNumber = 2147483647;
  static final RegExp _windowsDriveRootPattern = RegExp(r'^[A-Za-z]:/');
  static final RegExp _uncRootPattern = RegExp(r'^//([^/]+)/+([^/]+)/?');
  static final RegExp _lineBreakOrTabPattern = RegExp(r'[\r\n\t\u0085]+');
  static final RegExp _controlCharsPattern = RegExp(
    r'[\x00-\x1F\x7F\u0080-\u009F]+',
  );
  static final RegExp _leadingDigitsPattern = RegExp(r'^\s*(\d+)');

  late final TextEditingController _manualPathController;
  GlobalKey<MetadataParserViewState> _parserViewKey =
      GlobalKey<MetadataParserViewState>();
  bool _groupByTopLevelFolder = true;
  bool _userToggledGroupByFolder = false;
  String? _activeFolderFilter;
  final Set<String> _collapsedFolders = <String>{};
  bool _isPicking = false;
  bool _isInspectingPath = false;
  bool _isScanning = false;

  int _ioOpGeneration = 0;
  int _probeGeneration = 0;
  int? _activeProbeGeneration;
  bool _probeDrainScheduled = false;
  bool _approvalStatsRefreshScheduled = false;

  bool get _isParsing => widget.queueController.isParsing;
  bool get _isImportActive => widget.queueController.isImporting;
  String? _errorMessage;
  String? _warningMessage;
  String? _infoMessage;

  Map<String, MetadataProposalDraft> _latestDraftsByPath =
      <String, MetadataProposalDraft>{};
  late final ValueNotifier<
    ({int approvedTracks, int newArtists, int newAliases})
  >
  _approvalStatsNotifier;

  static Map<String, MetadataProposalDraft> _snapshotDrafts(
    Map<String, MetadataProposalDraft> source,
  ) {
    return <String, MetadataProposalDraft>{
      for (final entry in source.entries) entry.key: entry.value.snapshot(),
    };
  }

  /// Normalizes single-line metadata strings to match Core's
  /// `StringFormat::SingleLineText` and `validate_utf8_no_nul` rules:
  /// collapses embedded CR/LF/TAB/NEL (`\u0085`) to spaces, strips remaining
  /// ASCII C0/DEL (`0x00..0x1F`, `0x7F`) and Unicode C1 (`U+0080..U+009F`)
  /// control characters, and trims Unicode whitespace.
  static String _sanitizeText(String? raw) {
    if (raw == null) return '';
    final cleaned = raw
        .replaceAll(_lineBreakOrTabPattern, ' ')
        .replaceAll(_controlCharsPattern, '');
    return trimUnicodeWhitespace(cleaned);
  }

  static String _formatErrorWithFallback(Object error, String fallback) {
    final formatted = formatBridgeError(error).trim();
    return formatted.isNotEmpty ? formatted : fallback;
  }

  static String _sanitizeNonEmptyText(String? raw) {
    final cleaned = _sanitizeText(raw);
    if (cleaned.isEmpty || normalizeArtistName(cleaned).isEmpty) return '';
    return cleaned;
  }

  static List<TrackArtistInput> _sanitizeArtistInputs(
    List<TrackArtistInput> inputs,
  ) {
    final result = <TrackArtistInput>[];
    final seen = <String>{};
    for (final entry in inputs) {
      final cleanName = _sanitizeText(entry.name);
      final normName = normalizeArtistName(cleanName);
      final cleanId = _sanitizeText(entry.artistId);
      if (cleanId.isEmpty && (cleanName.isEmpty || normName.isEmpty)) {
        continue;
      }
      final cleanRole = _sanitizeText(entry.role);
      final effectiveRole = cleanRole.isNotEmpty
          ? cleanRole
          : ArtistCreditRole.main.name;
      final dedupeKey = cleanId.isNotEmpty
          ? 'id:$cleanId|$effectiveRole'
          : '$normName|$effectiveRole';
      if (!seen.add(dedupeKey)) continue;
      result.add(
        TrackArtistInput(
          artistId: cleanId.isNotEmpty ? cleanId : null,
          name: cleanName.isNotEmpty ? cleanName : null,
          role: effectiveRole,
          position: result.length,
        ),
      );
    }
    return result;
  }

  static List<AliasRecordInput> _sanitizeAliasInputs(
    List<AliasRecordInput> inputs,
  ) {
    final result = <AliasRecordInput>[];
    final seen = <String>{};
    for (final entry in inputs) {
      final cleanAlias = _sanitizeText(entry.aliasName);
      final normAlias = normalizeArtistName(cleanAlias);
      if (cleanAlias.isEmpty || normAlias.isEmpty) continue;
      final cleanId = _sanitizeText(entry.artistId);
      final cleanCanonical = _sanitizeText(entry.canonicalArtistName);
      final normCanonical = normalizeArtistName(cleanCanonical);
      if (cleanId.isEmpty &&
          (cleanCanonical.isEmpty || normCanonical.isEmpty)) {
        continue;
      }
      if (normCanonical.isNotEmpty && normAlias == normCanonical) {
        continue;
      }
      final targetKey = cleanId.isNotEmpty ? 'id:$cleanId' : normCanonical;
      final dedupeKey = '$normAlias=>$targetKey';
      if (!seen.add(dedupeKey)) continue;
      final cleanSource = _sanitizeText(entry.source);
      result.add(
        AliasRecordInput(
          aliasName: cleanAlias,
          artistId: cleanId.isNotEmpty ? cleanId : null,
          canonicalArtistName: cleanCanonical.isNotEmpty
              ? cleanCanonical
              : null,
          source: cleanSource.isNotEmpty ? cleanSource : null,
        ),
      );
    }
    return result;
  }

  static MetadataProposalDraft _sanitizeDraftForImport(
    MetadataProposalDraft draft,
  ) {
    final cleanArtists = <ProposedArtistCredit>[];
    for (final credit in draft.artists) {
      final cleanName = _sanitizeText(credit.name);
      if (cleanName.isEmpty || normalizeArtistName(cleanName).isEmpty) {
        continue;
      }
      cleanArtists.add(
        ProposedArtistCredit(name: cleanName, role: credit.role),
      );
    }
    final cleanAliases = <AliasApprovalItem>[];
    for (final alias in draft.aliasApprovals) {
      final cleanAliasName = _sanitizeText(alias.aliasName);
      final cleanCanonical = _sanitizeText(alias.canonicalArtistName);
      final cleanSource = _sanitizeText(alias.source);
      cleanAliases.add(
        alias.copyWith(
          aliasName: cleanAliasName,
          canonicalArtistName: cleanCanonical,
          source: cleanSource.isNotEmpty ? cleanSource : 'import',
        ),
      );
    }
    return MetadataProposalDraft(
      probeItem: draft.probeItem,
      gateResult: draft.gateResult,
      title: draft.title != null ? _sanitizeText(draft.title) : null,
      album: draft.album != null ? _sanitizeText(draft.album) : null,
      work: draft.work != null ? _sanitizeText(draft.work) : null,
      trackNumber: draft.trackNumber,
      artists: cleanArtists,
      aliasApprovals: cleanAliases,
      approved: draft.approved,
      selected: draft.selected,
      isFromAi: draft.isFromAi,
      isManuallyEdited: draft.isManuallyEdited,
      confidence: draft.confidence,
      aiReasoning: draft.aiReasoning,
      warnings: draft.warnings,
    );
  }

  static int? _validTrackNumber(int? raw) =>
      (raw != null && raw >= 1 && raw <= _kMaxTrackNumber) ? raw : null;

  static int? _parseLeadingTrackPosition(String? raw) {
    if (raw == null) return null;
    final match = _leadingDigitsPattern.firstMatch(raw);
    if (match == null) return null;
    return _validTrackNumber(int.tryParse(match.group(1)!));
  }

  static bool _isWindowsPath(String path) {
    return _windowsDriveRootPattern.hasMatch(path) || path.startsWith('//');
  }

  static bool _isAbsoluteNormalizedRoot(String normalizedRoot) {
    return normalizedRoot.startsWith('/') || _isWindowsPath(normalizedRoot);
  }

  /// Normalizes slashes, collapses redundant `//`, and resolves `.` and
  /// interior `..` segments while preserving leading `//` (UNC), `[A-Za-z]:/`
  /// (Windows drive), or `/` (POSIX root).
  static String _normalizePath(String raw) {
    final trimmed = trimUnicodeWhitespace(raw).replaceAll('\\', '/');
    if (trimmed.isEmpty) return '';

    String prefix = '';
    String rest = trimmed;
    if (rest.startsWith('//') && !rest.startsWith('///')) {
      final uncMatch = _uncRootPattern.firstMatch(rest);
      if (uncMatch != null) {
        prefix = '//${uncMatch.group(1)!}/${uncMatch.group(2)!}/';
        rest = rest.substring(uncMatch.end);
      } else {
        prefix = '//';
        rest = rest.substring(2);
      }
    } else if (_windowsDriveRootPattern.hasMatch(rest)) {
      prefix = rest.substring(0, 3);
      rest = rest.substring(3);
    } else if (rest.startsWith('/')) {
      prefix = '/';
      rest = rest.substring(1);
    }

    final resolved = <String>[];
    for (final segment in rest.split('/')) {
      if (segment.isEmpty || segment == '.') {
        continue;
      }
      if (segment == '..') {
        if (resolved.isNotEmpty && resolved.last != '..') {
          resolved.removeLast();
        } else if (prefix.isEmpty) {
          resolved.add('..');
        }
        continue;
      }
      resolved.add(segment);
    }

    if (prefix.isEmpty) {
      return resolved.join('/');
    }
    return '$prefix${resolved.join('/')}';
  }

  static String _normalizeRoot(String? root) {
    if (root == null) return '';
    final normalized = _normalizePath(root);
    if (normalized.isEmpty) return '';
    return normalized.endsWith('/') ? normalized : '$normalized/';
  }

  Set<String> _knownNormalizedArtistNames() {
    if (widget.libraryContext.artistNames.isEmpty) {
      return const <String>{};
    }
    return widget.libraryContext.artistNames
        .map((name) => normalizeArtistName(_sanitizeText(name)))
        .where((name) => name.isNotEmpty)
        .toSet();
  }

  @override
  void initState() {
    super.initState();
    _manualPathController = TextEditingController();
    _groupByTopLevelFolder =
        widget.aiSettingsController?.settings.groupByTopLevelFolder ?? true;
    _latestDraftsByPath = _snapshotDrafts(widget.queueController.draftsByPath);
    _approvalStatsNotifier =
        ValueNotifier<({int approvedTracks, int newArtists, int newAliases})>(
          _computeApprovalStats(widget.queueController.items),
        );
    widget.queueController.addListener(_onQueueChanged);
    widget.aiSettingsController?.addListener(_onAiSettingsChanged);
    _scheduleProbeIfNeeded();
  }

  @override
  void didUpdateWidget(covariant ImportWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    var refreshStats = false;
    var probeConfigChanged = false;
    if (oldWidget.queueController != widget.queueController) {
      oldWidget.queueController.removeListener(_onQueueChanged);
      widget.queueController.addListener(_onQueueChanged);
      _parserViewKey = GlobalKey<MetadataParserViewState>();
      _activeFolderFilter = null;
      _collapsedFolders.clear();
      _latestDraftsByPath = _snapshotDrafts(
        widget.queueController.draftsByPath,
      );
      _ioOpGeneration++;
      _isPicking = false;
      _isInspectingPath = false;
      _isScanning = false;
      _errorMessage = null;
      _warningMessage = null;
      _infoMessage = null;
      refreshStats = true;
      probeConfigChanged = true;
    }
    final probeDetached =
        oldWidget.onProbeTrack != null && widget.onProbeTrack == null;
    final probeAttached =
        oldWidget.onProbeTrack == null && widget.onProbeTrack != null;
    if (probeDetached) {
      probeConfigChanged = true;
    }
    if (probeConfigChanged) {
      _probeGeneration++;
      _probeDrainScheduled = false;
      if (widget.onProbeTrack != null) {
        _scheduleProbeIfNeeded();
      }
    } else if (probeAttached) {
      _scheduleProbeIfNeeded();
    }
    if (oldWidget.libraryContext != widget.libraryContext) {
      refreshStats = true;
    }
    if (refreshStats) {
      _scheduleApprovalStatsRefresh();
    }
    if (oldWidget.aiSettingsController != widget.aiSettingsController) {
      oldWidget.aiSettingsController?.removeListener(_onAiSettingsChanged);
      widget.aiSettingsController?.addListener(_onAiSettingsChanged);
      if (!_userToggledGroupByFolder) {
        final next =
            widget.aiSettingsController?.settings.groupByTopLevelFolder ?? true;
        if (_groupByTopLevelFolder != next) {
          _groupByTopLevelFolder = next;
        }
      }
    }
  }

  @override
  void dispose() {
    _ioOpGeneration++;
    _probeGeneration++;
    widget.queueController.removeListener(_onQueueChanged);
    widget.aiSettingsController?.removeListener(_onAiSettingsChanged);
    _approvalStatsNotifier.dispose();
    _manualPathController.dispose();
    super.dispose();
  }

  void _onAiSettingsChanged() {
    if (!mounted || _userToggledGroupByFolder) return;
    final next =
        widget.aiSettingsController?.settings.groupByTopLevelFolder ?? true;
    if (_groupByTopLevelFolder != next) {
      setState(() => _groupByTopLevelFolder = next);
    }
  }

  void _onQueueChanged() {
    if (!mounted) return;
    final activePaths = widget.queueController.items
        .map((e) => e.sourcePath)
        .toSet();
    _latestDraftsByPath.removeWhere((path, _) => !activePaths.contains(path));
    _approvalStatsNotifier.value = _computeApprovalStats(
      widget.queueController.items,
    );
    setState(() {});
    _scheduleProbeIfNeeded();
  }

  void _scheduleApprovalStatsRefresh() {
    if (_approvalStatsRefreshScheduled) return;
    _approvalStatsRefreshScheduled = true;
    scheduleMicrotask(() {
      _approvalStatsRefreshScheduled = false;
      if (!mounted) return;
      _approvalStatsNotifier.value = _computeApprovalStats(
        widget.queueController.items,
      );
    });
  }

  void _scheduleProbeIfNeeded() {
    final generation = _probeGeneration;
    if (_activeProbeGeneration == generation ||
        _probeDrainScheduled ||
        widget.onProbeTrack == null) {
      return;
    }
    final hasUnprobed = widget.queueController.items.any(
      (item) =>
          item.isProbing &&
          item.probe == null &&
          item.probeError == null &&
          !widget.queueController.isProbeInFlight(item.sourcePath),
    );
    if (hasUnprobed) {
      _probeDrainScheduled = true;
      scheduleMicrotask(() {
        if (!mounted || generation != _probeGeneration) return;
        _probeDrainScheduled = false;
        unawaited(_drainProbeQueue(generation));
      });
    }
  }

  Future<void> _drainProbeQueue(int generation) async {
    if (_activeProbeGeneration == generation ||
        generation != _probeGeneration ||
        widget.onProbeTrack == null) {
      return;
    }
    _activeProbeGeneration = generation;
    try {
      while (mounted && generation == _probeGeneration) {
        final controller = widget.queueController;
        final probeTrack = widget.onProbeTrack;
        if (probeTrack == null) break;
        StagedImportItem? next;
        for (final item in controller.items) {
          if (item.isProbing &&
              item.probe == null &&
              item.probeError == null &&
              !controller.isProbeInFlight(item.sourcePath)) {
            next = item;
            break;
          }
        }
        if (next == null) break;
        final token = controller.markProbeStarted(next.sourcePath);
        try {
          final probed = await probeTrack(
            sourcePath: next.sourcePath,
            includeCoverThumbnail: false,
          );
          if (!mounted ||
              generation != _probeGeneration ||
              !identical(widget.queueController, controller) ||
              widget.onProbeTrack == null) {
            break;
          }
          controller.setProbeResult(next.sourcePath, probed, probeToken: token);
        } catch (e) {
          if (!mounted ||
              generation != _probeGeneration ||
              !identical(widget.queueController, controller) ||
              widget.onProbeTrack == null) {
            break;
          }
          controller.setProbeError(
            next.sourcePath,
            _formatErrorWithFallback(e, 'Metadata probe failed.'),
            probeToken: token,
          );
        } finally {
          controller.clearProbeInFlight(next.sourcePath, probeToken: token);
        }
      }
    } finally {
      if (_activeProbeGeneration == generation) {
        _activeProbeGeneration = null;
      }
    }
  }

  Future<void> _handleAddFiles() async {
    if (_isPicking ||
        _isInspectingPath ||
        _isScanning ||
        _isParsing ||
        _isImportActive) {
      return;
    }
    final controller = widget.queueController;
    final opGen = _ioOpGeneration;
    setState(() {
      _isPicking = true;
      _errorMessage = null;
      _infoMessage = null;
    });
    try {
      final picker =
          widget.onPickFilesWithStatus ?? pickLocalAudioFilesWithStatus;
      final res = await picker();
      if (!mounted ||
          opGen != _ioOpGeneration ||
          !identical(widget.queueController, controller)) {
        return;
      }
      if (_isScanning || _isParsing || _isImportActive) {
        setState(() {
          _infoMessage =
              'Cannot queue files while parsing, scanning, or importing is active.';
        });
        return;
      }
      if (res.paths.isNotEmpty) {
        controller.enqueuePaths(
          res.paths,
          startProbing: widget.onProbeTrack != null,
        );
      } else if (!res.pickerAvailable) {
        setState(() {
          _errorMessage =
              'No native file dialog available. Paste a file or folder path below.';
        });
      }
    } catch (e) {
      if (mounted &&
          opGen == _ioOpGeneration &&
          identical(widget.queueController, controller)) {
        setState(() {
          _errorMessage = _formatErrorWithFallback(e, 'Failed to pick files.');
        });
      }
    } finally {
      if (mounted && opGen == _ioOpGeneration) {
        setState(() => _isPicking = false);
      }
    }
  }

  Future<void> _handleAddFolder() async {
    if (_isPicking ||
        _isInspectingPath ||
        _isScanning ||
        _isParsing ||
        _isImportActive) {
      return;
    }
    final controller = widget.queueController;
    final opGen = _ioOpGeneration;
    setState(() {
      _isPicking = true;
      _errorMessage = null;
      _infoMessage = null;
    });
    String? dirPath;
    var pickerAvailable = true;
    try {
      final picker =
          widget.onPickDirectoryWithStatus ?? pickLocalDirectoryWithStatus;
      final res = await picker();
      dirPath = res.path?.trim();
      pickerAvailable = res.pickerAvailable;
    } catch (e) {
      if (mounted &&
          opGen == _ioOpGeneration &&
          identical(widget.queueController, controller)) {
        setState(() {
          _errorMessage = _formatErrorWithFallback(e, 'Failed to pick folder.');
        });
      }
      return;
    } finally {
      if (mounted && opGen == _ioOpGeneration) {
        setState(() => _isPicking = false);
      }
    }

    if (!mounted ||
        opGen != _ioOpGeneration ||
        !identical(widget.queueController, controller)) {
      return;
    }
    if (dirPath != null && dirPath.isNotEmpty) {
      if (_isScanning || _isParsing || _isImportActive) {
        setState(() {
          _infoMessage =
              'Cannot scan folder while parsing, scanning, or importing is active.';
        });
        return;
      }
      await _scanAndEnqueueDirectory(
        dirPath,
        targetController: controller,
        opGen: opGen,
      );
    } else if (!pickerAvailable) {
      setState(() {
        _errorMessage =
            'No native folder dialog available. Paste a folder path below.';
      });
    }
  }

  Future<void> _handleAddManualPath() async {
    if (_isPicking ||
        _isInspectingPath ||
        _isScanning ||
        _isParsing ||
        _isImportActive) {
      return;
    }
    final raw = _manualPathController.text.trim();
    if (raw.isEmpty) return;

    final controller = widget.queueController;
    final opGen = _ioOpGeneration;
    setState(() {
      _isInspectingPath = true;
      _errorMessage = null;
      _infoMessage = null;
    });

    try {
      final inspector = widget.onInspectPathKind ?? inspectLocalPathKind;
      final kind = await inspector(raw);
      if (!mounted ||
          opGen != _ioOpGeneration ||
          !identical(widget.queueController, controller)) {
        return;
      }
      if (_isScanning || _isParsing || _isImportActive) {
        setState(() {
          _infoMessage =
              'Cannot queue path while parsing, scanning, or importing is active.';
        });
        return;
      }
      if (_manualPathController.text.trim() == raw) {
        _manualPathController.clear();
      }
      if (kind == LocalPathKind.directory) {
        await _scanAndEnqueueDirectory(
          raw,
          targetController: controller,
          opGen: opGen,
        );
      } else {
        controller.enqueuePaths(<String>[
          raw,
        ], startProbing: widget.onProbeTrack != null);
      }
    } catch (e) {
      if (mounted &&
          opGen == _ioOpGeneration &&
          identical(widget.queueController, controller)) {
        setState(() {
          _errorMessage = _formatErrorWithFallback(
            e,
            'Failed to inspect path.',
          );
        });
      }
    } finally {
      if (mounted && opGen == _ioOpGeneration) {
        setState(() => _isInspectingPath = false);
      }
    }
  }

  Future<void> _scanAndEnqueueDirectory(
    String dirPath, {
    required ImportQueueController targetController,
    required int opGen,
  }) async {
    if (_isScanning ||
        _isParsing ||
        _isImportActive ||
        opGen != _ioOpGeneration) {
      return;
    }
    setState(() {
      _isScanning = true;
      _errorMessage = null;
      _warningMessage = null;
      _infoMessage = null;
    });
    try {
      final scanner = widget.onScanDirectory ?? scanLocalAudioDirectory;
      // Always recurse up to kDefaultMaxSubfolderDepth for desktop folder drops.
      final result = await scanner(
        dirPath,
        includeSubfolders: true,
        maxSubfolderDepth: kDefaultMaxSubfolderDepth,
      );
      if (!mounted ||
          opGen != _ioOpGeneration ||
          !identical(widget.queueController, targetController)) {
        return;
      }
      if (_isParsing || _isImportActive) {
        setState(() {
          _infoMessage =
              'Cannot queue folder while parsing or importing is active.';
        });
        return;
      }
      if (!result.directoryExists) {
        setState(() => _errorMessage = 'Folder not found: $dirPath');
        return;
      }
      final notices = <String>[];
      if (result.hitDepthLimit) {
        notices.add(
          'Subfolders deeper than $kDefaultMaxSubfolderDepth levels were skipped; audio files inside those deeper folders were not queued.',
        );
      }
      if (result.skippedDirectoryCount > 0) {
        final count = result.skippedDirectoryCount;
        notices.add(
          '$count unreadable subfolder${count == 1 ? '' : 's'} skipped.',
        );
      }
      if (result.audioPaths.isEmpty) {
        setState(() {
          if (notices.isEmpty) {
            _infoMessage = 'No supported audio files found in $dirPath.';
          } else {
            _warningMessage =
                'No supported audio files found in $dirPath. ${notices.join(' ')}';
          }
        });
        return;
      }
      if (notices.isNotEmpty) {
        setState(() {
          _warningMessage = notices.join(' ');
        });
      }
      targetController.enqueuePaths(
        result.audioPaths,
        commonRoot: dirPath,
        startProbing: widget.onProbeTrack != null,
      );
    } catch (e) {
      if (mounted &&
          opGen == _ioOpGeneration &&
          identical(widget.queueController, targetController)) {
        setState(() {
          _errorMessage = _formatErrorWithFallback(e, 'Failed to scan folder.');
        });
      }
    } finally {
      if (mounted && opGen == _ioOpGeneration) {
        setState(() => _isScanning = false);
      }
    }
  }

  List<MetadataProbeItem> _buildProbeItems(List<StagedImportItem> stagedItems) {
    final normRoot = _normalizeRoot(widget.queueController.commonRoot);

    final out = <MetadataProbeItem>[];
    for (final item in stagedItems) {
      if (item.isProbing || item.probeError != null) continue;
      final probe = item.probe;
      final normPath = _normalizePath(item.sourcePath);
      final String relPath;
      if (normRoot.isEmpty) {
        relPath = normPath;
      } else if (_isWindowsPath(normRoot)) {
        final rootTrimmed = normRoot.substring(0, normRoot.length - 1);
        final rootSegs = rootTrimmed.split('/');
        final pathSegs = normPath.split('/');
        var matches = pathSegs.length > rootSegs.length;
        if (matches) {
          for (var i = 0; i < rootSegs.length; i++) {
            if (pathSegs[i].toLowerCase() != rootSegs[i].toLowerCase()) {
              matches = false;
              break;
            }
          }
        }
        relPath = matches
            ? pathSegs.sublist(rootSegs.length).join('/')
            : normPath;
      } else {
        relPath = normPath.startsWith(normRoot)
            ? normPath.substring(normRoot.length)
            : normPath;
      }

      out.add(
        MetadataProbeItem(
          itemId: item.sourcePath,
          sourcePath: item.sourcePath,
          relativePath: relPath,
          rawArtist: probe?.rawArtist ?? probe?.artist,
          rawArtists: probe?.rawArtists ?? const <String>[],
          rawTitle:
              probe?.rawTitle ?? probe?.title ?? item.displayFallbackTitle,
          rawAlbum: probe?.rawAlbum ?? probe?.album,
          albumArtist: probe?.albumArtist,
          composer: probe?.composer,
          trackNumber:
              _validTrackNumber(probe?.parsedTrackPosition) ??
              _parseLeadingTrackPosition(probe?.trackNumber),
        ),
      );
    }
    return out;
  }

  String _formatContainerInfo(StagedImportItem item) {
    final p = item.probe;
    if (p == null) return '';
    final parts = <String>[];
    if (p.format.trim().isNotEmpty) {
      parts.add(p.format.trim().toUpperCase());
    }
    if (p.sampleRate > 0) {
      final khz = (p.sampleRate / 1000.0);
      final khzText = khz == khz.roundToDouble()
          ? '${khz.round()} kHz'
          : '${khz.toStringAsFixed(1)} kHz';
      parts.add(p.bitDepth > 0 ? '$khzText / ${p.bitDepth}-bit' : khzText);
    }
    if (p.alreadyInCas) {
      parts.add('Already in CAS');
    }
    return parts.join(' • ');
  }

  String _formatStatusLabel(StagedImportItem item) {
    switch (item.status) {
      case ImportItemStatus.imported:
        return 'Imported';
      case ImportItemStatus.importing:
        return 'Importing...';
      case ImportItemStatus.failed:
        return 'Failed';
      case ImportItemStatus.canceled:
        return 'Cancelled';
      case ImportItemStatus.pending:
        return '';
    }
  }

  void _recordIfNewArtist(
    String rawName,
    Set<String> newArtistKeys,
    Set<String> knownNormalizedArtistNames,
  ) {
    final cleanName = _sanitizeText(rawName);
    final normalizedKey = normalizeArtistName(cleanName);
    if (normalizedKey.isEmpty) return;
    final matchesCanonical =
        knownNormalizedArtistNames.contains(normalizedKey) ||
        widget.libraryContext.matchArtistName(cleanName) != null;
    final matchesUniqueAlias =
        widget.libraryContext.matchAlias(cleanName).length == 1;
    if (!matchesCanonical && !matchesUniqueAlias) {
      newArtistKeys.add(normalizedKey);
    }
  }

  ({
    List<TrackArtistInput> artistsOverride,
    bool clearedArtist,
    bool sendArtistsOverride,
    bool willImportDraftArtists,
    List<AliasRecordInput> aliasesToRecord,
  })
  _evaluateArtistAndAliasOverrides(
    StagedImportItem item,
    MetadataProposalDraft sanitizedDraft, {
    required Set<String> knownNormalizedArtistNames,
  }) {
    final isEditedOrAi =
        sanitizedDraft.isManuallyEdited || sanitizedDraft.isFromAi;
    final rawArtists = sanitizedDraft.probeItem.effectiveRawArtists
        .map(_sanitizeText)
        .where(
          (name) => name.isNotEmpty && normalizeArtistName(name).isNotEmpty,
        )
        .toList();
    final artistsOverride = _sanitizeArtistInputs(
      sanitizedDraft.toTrackArtistInputs(),
    );
    final clearedArtist = rawArtists.isNotEmpty && artistsOverride.isEmpty;
    var artistsChanged = artistsOverride.length != rawArtists.length;
    if (!artistsChanged) {
      for (var i = 0; i < artistsOverride.length; i++) {
        if ((artistsOverride[i].name ?? '') != rawArtists[i] ||
            artistsOverride[i].role != ArtistCreditRole.main.name) {
          artistsChanged = true;
          break;
        }
      }
    }
    final hasNativeMultiArtists = rawArtists.length > 1;
    final sendArtistsOverride =
        artistsOverride.isNotEmpty &&
        (artistsChanged ||
            (item.flags.importEmbeddedArtist &&
                (hasNativeMultiArtists || isEditedOrAi)));
    final willImportDraftArtists =
        sendArtistsOverride ||
        (item.flags.importEmbeddedArtist && !clearedArtist);

    final rawAliases = _sanitizeAliasInputs(
      sanitizedDraft.toApprovedAliasInputs(
        knownNormalizedArtistNames: knownNormalizedArtistNames,
      ),
    );
    final aliasesToRecord = willImportDraftArtists
        ? rawAliases
        : rawAliases.where((alias) {
            if (alias.artistId != null && alias.artistId!.isNotEmpty) {
              return true;
            }
            final normCanonical = normalizeArtistName(
              alias.canonicalArtistName ?? '',
            );
            return normCanonical.isNotEmpty &&
                knownNormalizedArtistNames.contains(normCanonical);
          }).toList();

    return (
      artistsOverride: artistsOverride,
      clearedArtist: clearedArtist,
      sendArtistsOverride: sendArtistsOverride,
      willImportDraftArtists: willImportDraftArtists,
      aliasesToRecord: aliasesToRecord,
    );
  }

  ({int approvedTracks, int newArtists, int newAliases}) _computeApprovalStats(
    List<StagedImportItem> stagedItems,
  ) {
    var approvedTracks = 0;
    final newArtistKeys = <String>{};
    final newAliasKeys = <String>{};
    final knownNormalizedArtistNames = _knownNormalizedArtistNames();

    for (final item in stagedItems) {
      if (item.isProbing ||
          item.probeError != null ||
          item.status == ImportItemStatus.imported ||
          item.status == ImportItemStatus.importing) {
        continue;
      }
      final draft = _latestDraftsByPath[item.sourcePath];
      final isApproved = draft?.approved ?? true;
      if (!isApproved) continue;
      approvedTracks++;

      if (draft != null) {
        final sanitizedDraft = _sanitizeDraftForImport(draft);
        final eval = _evaluateArtistAndAliasOverrides(
          item,
          sanitizedDraft,
          knownNormalizedArtistNames: knownNormalizedArtistNames,
        );
        if (eval.willImportDraftArtists) {
          for (final credit in sanitizedDraft.artists) {
            _recordIfNewArtist(
              credit.name,
              newArtistKeys,
              knownNormalizedArtistNames,
            );
          }
        }
        for (final alias in eval.aliasesToRecord) {
          final targetKey =
              (alias.artistId != null && alias.artistId!.isNotEmpty)
              ? 'id:${alias.artistId}'
              : normalizeArtistName(alias.canonicalArtistName ?? '');
          newAliasKeys.add(
            '${normalizeArtistName(alias.aliasName)}=>$targetKey',
          );
        }
      } else if (item.probe != null && item.flags.importEmbeddedArtist) {
        final probe = item.probe!;
        final effectiveRaw = probe.rawArtists
            .map(_sanitizeText)
            .where((a) => a.isNotEmpty && normalizeArtistName(a).isNotEmpty)
            .toList();
        if (effectiveRaw.isNotEmpty) {
          for (final rawArtist in effectiveRaw) {
            _recordIfNewArtist(
              rawArtist,
              newArtistKeys,
              knownNormalizedArtistNames,
            );
          }
        } else {
          final fallbackArtist = probe.rawArtist ?? probe.artist;
          if (fallbackArtist != null) {
            _recordIfNewArtist(
              fallbackArtist,
              newArtistKeys,
              knownNormalizedArtistNames,
            );
          }
        }
      }
    }

    return (
      approvedTracks: approvedTracks,
      newArtists: newArtistKeys.length,
      newAliases: newAliasKeys.length,
    );
  }

  bool _isStillQueued(ImportQueueController controller, String sourcePath) {
    return controller.items.any((e) => e.sourcePath == sourcePath);
  }

  Future<void> _handleImportApproved() async {
    if (_isImportActive ||
        _isParsing ||
        _isPicking ||
        _isInspectingPath ||
        _isScanning ||
        widget.onImportTrackWithOptions == null) {
      return;
    }
    final draftsSnapshot = _snapshotDrafts(_latestDraftsByPath);
    final knownNormalizedArtistNames = _knownNormalizedArtistNames();
    final toImport = widget.queueController.items.where((item) {
      if (item.isProbing ||
          item.probeError != null ||
          item.status == ImportItemStatus.imported ||
          item.status == ImportItemStatus.importing) {
        return false;
      }
      final draft = draftsSnapshot[item.sourcePath];
      return draft?.approved ?? true;
    }).toList();

    if (toImport.isEmpty) return;

    final queueController = widget.queueController;
    final importRunToken = queueController.beginImportRun(
      total: toImport.length,
    );
    setState(() {
      _errorMessage = null;
      _infoMessage = null;
    });

    var succeeded = 0;
    var failed = 0;
    var canceled = 0;
    var completed = 0;
    final onImportTrack = widget.onImportTrackWithOptions!;
    final onBatchComplete = widget.onBatchComplete;

    try {
      for (final item in toImport) {
        if (!_isStillQueued(queueController, item.sourcePath)) {
          continue;
        }
        if (queueController.isImportRunCancelled(importRunToken)) {
          queueController.setItemStatus(
            item.sourcePath,
            ImportItemStatus.canceled,
          );
          canceled++;
          continue;
        }

        final draft = draftsSnapshot[item.sourcePath];
        if (!(draft?.approved ?? true)) {
          continue;
        }

        queueController.setItemStatus(
          item.sourcePath,
          ImportItemStatus.importing,
        );

        final sanitizedDraft = draft != null
            ? _sanitizeDraftForImport(draft)
            : null;
        final hasOverrides =
            sanitizedDraft != null &&
            sanitizedDraft.hasExplicitOverridesWith(
              knownNormalizedArtistNames: knownNormalizedArtistNames,
            );
        final ImportEmbeddedFlags flags;
        if (hasOverrides) {
          final isEditedOrAi =
              sanitizedDraft.isManuallyEdited || sanitizedDraft.isFromAi;

          final rawTitle = _sanitizeText(sanitizedDraft.probeItem.rawTitle);
          final curTitle = _sanitizeText(sanitizedDraft.title);
          final titleChanged = curTitle != rawTitle;
          final clearedTitle = rawTitle.isNotEmpty && curTitle.isEmpty;
          final sendTitleOverride =
              curTitle.isNotEmpty &&
              (titleChanged ||
                  (item.flags.importEmbeddedTitle && isEditedOrAi));

          final rawAlbum = _sanitizeText(sanitizedDraft.probeItem.rawAlbum);
          final curAlbum = _sanitizeText(sanitizedDraft.album);
          final albumChanged = curAlbum != rawAlbum;
          final clearedAlbum = rawAlbum.isNotEmpty && curAlbum.isEmpty;
          final sendAlbumOverride =
              curAlbum.isNotEmpty &&
              (albumChanged ||
                  (item.flags.importEmbeddedAlbum && isEditedOrAi));

          final artistEval = _evaluateArtistAndAliasOverrides(
            item,
            sanitizedDraft,
            knownNormalizedArtistNames: knownNormalizedArtistNames,
          );
          final artistsOverride = artistEval.artistsOverride;
          final clearedArtist = artistEval.clearedArtist;
          final sendArtistsOverride = artistEval.sendArtistsOverride;

          final curWork = _sanitizeNonEmptyText(sanitizedDraft.work);
          final rawTrackNumber = _validTrackNumber(
            sanitizedDraft.probeItem.trackNumber,
          );
          final curTrackNumber = _validTrackNumber(sanitizedDraft.trackNumber);
          final trackNumberChanged = curTrackNumber != rawTrackNumber;
          final clearedTrackNumber =
              rawTrackNumber != null && curTrackNumber == null;
          final sendTrackNumberOverride =
              curTrackNumber != null &&
              (trackNumberChanged ||
                  (item.flags.importEmbeddedTrackNumber && isEditedOrAi));
          final aliasesToRecord = artistEval.aliasesToRecord;

          flags = item.flags.copyWith(
            importEmbeddedTitle: clearedTitle
                ? false
                : item.flags.importEmbeddedTitle,
            importEmbeddedAlbum: clearedAlbum
                ? false
                : item.flags.importEmbeddedAlbum,
            importEmbeddedArtist: clearedArtist
                ? false
                : item.flags.importEmbeddedArtist,
            importEmbeddedTrackNumber: clearedTrackNumber
                ? false
                : item.flags.importEmbeddedTrackNumber,
            titleOverride: sendTitleOverride ? curTitle : null,
            clearTitleOverride: !sendTitleOverride,
            albumOverride: sendAlbumOverride ? curAlbum : null,
            clearAlbumOverride: !sendAlbumOverride,
            workOverride: curWork.isNotEmpty ? curWork : null,
            clearWorkOverride: curWork.isEmpty,
            trackNumberOverride: sendTrackNumberOverride
                ? curTrackNumber
                : null,
            clearTrackNumberOverride: !sendTrackNumberOverride,
            artistsOverride: sendArtistsOverride ? artistsOverride : null,
            clearArtistsOverride: !sendArtistsOverride,
            aliasesToRecord: aliasesToRecord.isNotEmpty
                ? aliasesToRecord
                : null,
            clearAliasesToRecord: aliasesToRecord.isEmpty,
          );
        } else {
          flags = item.flags.copyWith(
            clearTitleOverride: true,
            clearAlbumOverride: true,
            clearWorkOverride: true,
            clearTrackNumberOverride: true,
            clearArtistsOverride: true,
            clearAliasesToRecord: true,
          );
        }

        try {
          await onImportTrack(sourcePath: item.sourcePath, flags: flags);
          queueController.setItemStatus(
            item.sourcePath,
            ImportItemStatus.imported,
          );
          succeeded++;
        } catch (e) {
          queueController.setItemStatus(
            item.sourcePath,
            ImportItemStatus.failed,
            importError: _formatErrorWithFallback(e, 'Import failed.'),
          );
          failed++;
        }

        completed++;
        queueController.updateImportProgress(
          importRunToken,
          completed: completed,
        );
      }
    } finally {
      String? batchReloadError;
      try {
        if (succeeded > 0 && onBatchComplete != null) {
          try {
            await onBatchComplete(succeeded);
          } catch (e) {
            batchReloadError = _formatErrorWithFallback(
              e,
              'Catalog reload failed.',
            );
          }
        }
      } finally {
        queueController.endImportRun(importRunToken);
      }

      if (mounted && identical(widget.queueController, queueController)) {
        setState(() {
          final details = <String>[
            if (failed > 0) '$failed failed',
            if (canceled > 0) '$canceled cancelled',
          ];
          if (batchReloadError != null) {
            final detailSuffix = details.isEmpty
                ? ''
                : ' (${details.join(', ')})';
            _errorMessage =
                'Imported $succeeded track${succeeded == 1 ? '' : 's'}$detailSuffix, but catalog reload failed: $batchReloadError';
            _infoMessage = null;
          } else {
            _infoMessage = details.isEmpty
                ? 'Imported $succeeded track${succeeded == 1 ? '' : 's'} into library.'
                : 'Imported $succeeded track${succeeded == 1 ? '' : 's'} (${details.join(', ')}).';
          }
        });
      }
    }
  }

  Widget _buildAlertLine(
    LyraThemeTokens tokens,
    String text, {
    Key? textKey,
    bool bordered = false,
  }) {
    final content = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1.0),
          child: Icon(
            LucideIcons.circleAlert,
            size: 14.0,
            color: tokens.destructive,
          ),
        ),
        const SizedBox(width: LyraSpacing.xs),
        Expanded(
          child: Semantics(
            liveRegion: true,
            child: Text(
              text,
              key: textKey,
              style: LyraTypography.small(tokens).copyWith(color: tokens.text),
            ),
          ),
        ),
      ],
    );
    if (!bordered) return content;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: LyraSpacing.md,
        vertical: LyraSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: LyraRadius.mdRadius,
        border: Border.all(color: tokens.destructive.withValues(alpha: 0.45)),
      ),
      child: content,
    );
  }

  Widget _buildWarningBanner(LyraThemeTokens tokens, String text) {
    return Container(
      key: const Key('import_workspace_warning_banner'),
      padding: const EdgeInsets.symmetric(
        horizontal: LyraSpacing.md,
        vertical: LyraSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: tokens.warning.withValues(alpha: 0.08),
        borderRadius: LyraRadius.mdRadius,
        border: Border.all(color: tokens.warning.withValues(alpha: 0.45)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1.0),
            child: Icon(
              LucideIcons.triangleAlert,
              size: 14.0,
              color: tokens.warning,
            ),
          ),
          const SizedBox(width: LyraSpacing.xs),
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(
                text,
                key: const Key('import_workspace_warning_message'),
                style: LyraTypography.small(
                  tokens,
                ).copyWith(color: tokens.text),
              ),
            ),
          ),
          const SizedBox(width: LyraSpacing.xs),
          Semantics(
            button: true,
            label: 'Dismiss scan warning',
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                key: const Key('import_workspace_dismiss_warning_btn'),
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _warningMessage = null),
                child: Padding(
                  padding: const EdgeInsets.all(2.0),
                  child: Icon(
                    LucideIcons.x,
                    size: 14.0,
                    color: tokens.textMuted,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    LyraThemeTokens tokens, {
    required ImportQueueController queueController,
    required List<StagedImportItem> stagedItems,
    required Map<String, List<MetadataProbeItem>> folderGroups,
    required int probingCount,
    required List<StagedImportItem> errorItems,
    required List<StagedImportItem> failedImportItems,
    required bool isImporting,
    required double maxWidth,
  }) {
    final scaledBody = MediaQuery.textScalerOf(context).scale(14.0);
    final stackManualInput = maxWidth < 360.0 || scaledBody > 20.0;
    final maxHeaderInnerWidth = math.max(0.0, maxWidth - LyraSpacing.xl * 2);
    final maxChipWidth = math.max(
      0.0,
      maxHeaderInnerWidth - (LyraSpacing.md * 2 + 2.0),
    );
    final maxBtnLabelWidth = math.max(0.0, maxHeaderInnerWidth - 48.0);
    final inputLocked =
        _isPicking ||
        _isInspectingPath ||
        _isScanning ||
        _isParsing ||
        isImporting;

    Widget constrainedBtnLabel(String label, {String? semanticsLabel}) {
      return ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxBtnLabelWidth),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          semanticsLabel: semanticsLabel,
        ),
      );
    }

    final manualInput = Semantics(
      label: 'Local audio file or folder path',
      child: LyraInput(
        key: const Key('import_workspace_manual_path_input'),
        controller: _manualPathController,
        enabled: !inputLocked,
        placeholder: 'Paste a local audio file or folder path...',
        onSubmitted: (_) => _handleAddManualPath(),
      ),
    );
    final queuePathBtn = LyraButton.outline(
      key: const Key('import_workspace_manual_path_add_btn'),
      size: LyraButtonSize.sm,
      onPressed: inputLocked ? null : _handleAddManualPath,
      child: constrainedBtnLabel('Queue Path'),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: double.infinity,
          child: Wrap(
            spacing: LyraSpacing.md,
            runSpacing: LyraSpacing.sm,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Wrap(
                spacing: LyraSpacing.sm,
                runSpacing: LyraSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('Import', style: LyraTypography.h2(tokens)),
                  LyraButton.ghost(
                    key: const Key('import_workspace_guide_btn'),
                    size: LyraButtonSize.sm,
                    onPressed: () => showImportGuideDialog(context),
                    leading: Icon(
                      LucideIcons.circleHelp,
                      size: 14.0,
                      color: tokens.textMuted,
                    ),
                    child: constrainedBtnLabel(
                      'How Import Works',
                      semanticsLabel: 'How Import Works guide',
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: LyraSpacing.sm,
                runSpacing: LyraSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  LyraButton(
                    key: const Key('import_workspace_add_files_btn'),
                    size: LyraButtonSize.sm,
                    onPressed: inputLocked ? null : _handleAddFiles,
                    leading: const Icon(LucideIcons.filePlus, size: 15.0),
                    child: constrainedBtnLabel('Add Files'),
                  ),
                  LyraButton.outline(
                    key: const Key('import_workspace_add_folder_btn'),
                    size: LyraButtonSize.sm,
                    onPressed: inputLocked ? null : _handleAddFolder,
                    leading: const Icon(LucideIcons.folderPlus, size: 15.0),
                    child: constrainedBtnLabel('Add Folder'),
                  ),
                  if (queueController.importedCount > 0)
                    LyraButton.ghost(
                      key: const Key('import_workspace_clear_completed_btn'),
                      size: LyraButtonSize.sm,
                      onPressed: (_isParsing || isImporting)
                          ? null
                          : () {
                              setState(() {
                                _errorMessage = null;
                                _infoMessage = null;
                              });
                              queueController.clearCompleted();
                            },
                      child: constrainedBtnLabel('Clear Completed'),
                    ),
                  if (stagedItems.isNotEmpty)
                    LyraButton.ghost(
                      key: const Key('import_workspace_clear_all_btn'),
                      size: LyraButtonSize.sm,
                      onPressed: (_isParsing || isImporting)
                          ? null
                          : () {
                              setState(() {
                                _ioOpGeneration++;
                                _isPicking = false;
                                _isInspectingPath = false;
                                _isScanning = false;
                                _errorMessage = null;
                                _warningMessage = null;
                                _infoMessage = null;
                                _activeFolderFilter = null;
                                _collapsedFolders.clear();
                                _latestDraftsByPath.clear();
                              });
                              queueController.clearAll();
                            },
                      child: constrainedBtnLabel('Clear Queue'),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: LyraSpacing.sm),

        // Quick path entry row (stacks vertically on narrow/large-text viewports)
        if (stackManualInput)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              manualInput,
              const SizedBox(height: LyraSpacing.xs),
              Align(alignment: Alignment.centerRight, child: queuePathBtn),
            ],
          )
        else
          Row(
            children: [
              Expanded(child: manualInput),
              const SizedBox(width: LyraSpacing.sm),
              queuePathBtn,
            ],
          ),

        // Interactive per-folder summary bar when grouped
        if (_groupByTopLevelFolder && folderGroups.isNotEmpty) ...[
          const SizedBox(height: LyraSpacing.sm),
          Wrap(
            key: const Key('import_workspace_folder_summary'),
            spacing: LyraSpacing.sm,
            runSpacing: LyraSpacing.xs,
            children: [
              for (final entry in folderGroups.entries)
                _buildFolderSummaryCapsule(
                  tokens: tokens,
                  folderName: entry.key,
                  items: entry.value,
                  maxChipWidth: maxChipWidth,
                  queueController: queueController,
                  isImporting: isImporting,
                ),
            ],
          ),
        ],

        if (probingCount > 0 || _isScanning) ...[
          const SizedBox(height: LyraSpacing.sm),
          Row(
            children: [
              const LyraSpinner(size: 14.0, semanticsLabel: null),
              const SizedBox(width: LyraSpacing.xs),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _isScanning
                        ? 'Scanning folder for audio files...'
                        : 'Probing container metadata ($probingCount remaining)...',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(color: tokens.textMuted),
                  ),
                ),
              ),
            ],
          ),
        ],

        if (_errorMessage != null) ...[
          const SizedBox(height: LyraSpacing.sm),
          _buildAlertLine(tokens, _errorMessage!, bordered: true),
        ],
        if (_warningMessage != null) ...[
          const SizedBox(height: LyraSpacing.sm),
          _buildWarningBanner(tokens, _warningMessage!),
        ],
        if (_infoMessage != null) ...[
          const SizedBox(height: LyraSpacing.sm),
          Semantics(
            liveRegion: true,
            child: Text(
              _infoMessage!,
              key: const Key('import_workspace_info_message'),
              style: LyraTypography.small(
                tokens,
              ).copyWith(color: tokens.textMuted),
            ),
          ),
        ],
        if (errorItems.isNotEmpty) ...[
          const SizedBox(height: LyraSpacing.xs),
          _buildAlertLine(
            tokens,
            '${errorItems.length} file${errorItems.length == 1 ? '' : 's'} failed metadata probe',
          ),
          for (final errItem in errorItems.take(3))
            Padding(
              padding: const EdgeInsets.only(top: LyraSpacing.xs),
              child: Wrap(
                key: Key(
                  'import_workspace_probe_error_row_${errItem.sourcePath}',
                ),
                spacing: LyraSpacing.xs,
                runSpacing: LyraSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: maxHeaderInnerWidth),
                    child: Text(
                      '${errItem.displayFileName}: ${(errItem.probeError?.trim().isNotEmpty ?? false) ? errItem.probeError!.trim() : 'Metadata probe failed.'}',
                      style: LyraTypography.small(
                        tokens,
                      ).copyWith(color: tokens.text),
                    ),
                  ),
                  LyraButton.outline(
                    key: Key(
                      'import_workspace_retry_probe_${errItem.sourcePath}',
                    ),
                    size: LyraButtonSize.sm,
                    onPressed:
                        (_isParsing ||
                            isImporting ||
                            widget.onProbeTrack == null)
                        ? null
                        : () => queueController.retryProbe(errItem.sourcePath),
                    child: constrainedBtnLabel(
                      'Retry',
                      semanticsLabel:
                          'Retry metadata probe for ${errItem.displayFileName}',
                    ),
                  ),
                  LyraButton.ghost(
                    key: Key(
                      'import_workspace_remove_probe_${errItem.sourcePath}',
                    ),
                    size: LyraButtonSize.sm,
                    onPressed: (_isParsing || isImporting)
                        ? null
                        : () => queueController.removeItem(errItem.sourcePath),
                    child: constrainedBtnLabel(
                      'Remove',
                      semanticsLabel:
                          'Remove ${errItem.displayFileName} from import queue',
                    ),
                  ),
                ],
              ),
            ),
          if (errorItems.length > 3)
            Padding(
              padding: const EdgeInsets.only(top: LyraSpacing.xs),
              child: Text(
                '+${errorItems.length - 3} more probe failure${errorItems.length - 3 == 1 ? '' : 's'}',
                key: const Key('import_workspace_probe_failed_more_count'),
                style: LyraTypography.small(
                  tokens,
                ).copyWith(color: tokens.textMuted),
              ),
            ),
        ],
        if (failedImportItems.isNotEmpty) ...[
          const SizedBox(height: LyraSpacing.xs),
          for (final failedItem in failedImportItems.take(3))
            Padding(
              padding: const EdgeInsets.only(top: LyraSpacing.xs),
              child: _buildAlertLine(
                tokens,
                'Import failed (${failedItem.displayFileName}): ${(failedItem.importError?.trim().isNotEmpty ?? false) ? failedItem.importError!.trim() : 'Import failed.'}',
                textKey: Key(
                  'import_workspace_failed_error_${failedItem.sourcePath}',
                ),
              ),
            ),
          if (failedImportItems.length > 3)
            Padding(
              padding: const EdgeInsets.only(top: LyraSpacing.xs),
              child: Text(
                '+${failedImportItems.length - 3} more failed',
                key: const Key('import_workspace_failed_more_count'),
                style: LyraTypography.small(
                  tokens,
                ).copyWith(color: tokens.textMuted),
              ),
            ),
        ],
      ],
    );
  }

  void _toggleFolderFocus(String folderName) {
    setState(() {
      if (_activeFolderFilter == folderName) {
        _activeFolderFilter = null;
      } else {
        _activeFolderFilter = folderName;
        _collapsedFolders.remove(folderName);
      }
    });
  }

  Widget _buildFolderSummaryCapsule({
    required LyraThemeTokens tokens,
    required String folderName,
    required List<MetadataProbeItem> items,
    required double maxChipWidth,
    required ImportQueueController queueController,
    required bool isImporting,
  }) {
    final isFocused = _activeFolderFilter == folderName;
    final isCollapsed = _collapsedFolders.contains(folderName);
    final lockedPaths = <String>{
      for (final staged in queueController.items)
        if (staged.status == ImportItemStatus.imported ||
            staged.status == ImportItemStatus.importing)
          staged.sourcePath,
    };
    final removablePaths = <String>[
      for (final item in items)
        if (!lockedPaths.contains(item.sourcePath)) item.sourcePath,
    ];
    final canMutate = !_isParsing && !isImporting && removablePaths.isNotEmpty;

    return LyraEntityContextMenu(
      key: ValueKey<String>('import_workspace_folder_menu_$folderName'),
      itemsBuilder: (menuContext) => <Widget>[
        ShadContextMenuItem(
          key: Key('import_folder_menu_focus_$folderName'),
          leading: const Icon(LucideIcons.filter, size: 15.0),
          onPressed: () => _toggleFolderFocus(folderName),
          child: Text(isFocused ? 'Show All Folders' : 'Focus This Folder'),
        ),
        ShadContextMenuItem(
          key: Key('import_folder_menu_collapse_$folderName'),
          leading: Icon(
            isCollapsed
                ? LucideIcons.chevronsUpDown
                : LucideIcons.chevronsDownUp,
            size: 15.0,
          ),
          onPressed: () {
            setState(() {
              if (!_collapsedFolders.add(folderName)) {
                _collapsedFolders.remove(folderName);
              }
            });
          },
          child: Text(isCollapsed ? 'Expand Folder' : 'Collapse Folder'),
        ),
        ShadContextMenuItem(
          key: Key('import_folder_menu_include_$folderName'),
          enabled: canMutate,
          leading: const Icon(LucideIcons.squareCheck, size: 15.0),
          onPressed: canMutate
              ? () => _parserViewKey.currentState?.setGroupInclusion(
                  folderName,
                  true,
                )
              : null,
          child: const Text('Include All in Folder'),
        ),
        ShadContextMenuItem(
          key: Key('import_folder_menu_exclude_$folderName'),
          enabled: canMutate,
          leading: const Icon(LucideIcons.square, size: 15.0),
          onPressed: canMutate
              ? () => _parserViewKey.currentState?.setGroupInclusion(
                  folderName,
                  false,
                )
              : null,
          child: const Text('Exclude All in Folder'),
        ),
        buildContextMenuDivider(tokens),
        ShadContextMenuItem(
          key: Key('import_folder_menu_remove_$folderName'),
          enabled: canMutate,
          leading: Icon(
            LucideIcons.trash2,
            size: 15.0,
            color: canMutate ? tokens.destructive : tokens.textMuted,
          ),
          onPressed: canMutate
              ? () {
                  if (!mounted || _isParsing || _isImportActive) return;
                  final liveLockedPaths = <String>{
                    for (final staged in queueController.items)
                      if (staged.status == ImportItemStatus.imported ||
                          staged.status == ImportItemStatus.importing)
                        staged.sourcePath,
                  };
                  for (final path in removablePaths) {
                    if (!liveLockedPaths.contains(path)) {
                      queueController.removeItem(path);
                    }
                  }
                  setState(() {
                    _collapsedFolders.remove(folderName);
                    if (_activeFolderFilter == folderName) {
                      _activeFolderFilter = null;
                    }
                  });
                }
              : null,
          child: Text(
            'Remove Folder from Queue',
            style: TextStyle(
              color: canMutate ? tokens.destructive : tokens.textMuted,
            ),
          ),
        ),
      ],
      child: _FolderSummaryCapsule(
        key: Key('import_workspace_folder_chip_$folderName'),
        folderName: folderName,
        trackCount: items.length,
        isFocused: isFocused,
        isCollapsed: isCollapsed,
        maxChipWidth: maxChipWidth,
        tokens: tokens,
        onTap: () => _toggleFolderFocus(folderName),
      ),
    );
  }

  Widget _buildBottomBar(
    LyraThemeTokens tokens, {
    required ImportQueueController queueController,
    required bool isImporting,
  }) {
    return Container(
      key: const Key('import_workspace_bottom_bar'),
      padding: const EdgeInsets.symmetric(
        horizontal: LyraSpacing.lg,
        vertical: LyraSpacing.md,
      ),
      decoration: BoxDecoration(
        color: tokens.card,
        border: Border(top: BorderSide(color: tokens.border)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxBtnLabelWidth = math.max(0.0, constraints.maxWidth - 48.0);
          return ValueListenableBuilder<
            ({int approvedTracks, int newArtists, int newAliases})
          >(
            valueListenable: _approvalStatsNotifier,
            builder: (context, stats, _) {
              final importCompleted = queueController.importCompleted;
              final importTotal = queueController.importTotal;
              return Wrap(
                spacing: LyraSpacing.lg,
                runSpacing: LyraSpacing.sm,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Wrap(
                    spacing: LyraSpacing.lg,
                    runSpacing: LyraSpacing.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '${stats.approvedTracks} track${stats.approvedTracks == 1 ? '' : 's'} approved',
                        key: const Key('import_workspace_approved_count'),
                        style: LyraTypography.small(tokens).copyWith(
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      Text(
                        '${stats.newArtists} new artist${stats.newArtists == 1 ? '' : 's'}',
                        key: const Key('import_workspace_new_artists_count'),
                        style: LyraTypography.small(tokens).copyWith(
                          color: tokens.textMuted,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      Text(
                        '${stats.newAliases} new alias${stats.newAliases == 1 ? '' : 'es'}',
                        key: const Key('import_workspace_new_aliases_count'),
                        style: LyraTypography.small(tokens).copyWith(
                          color: tokens.textMuted,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      if (isImporting)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const LyraSpinner(size: 14.0, semanticsLabel: null),
                            const SizedBox(width: LyraSpacing.xs),
                            Flexible(
                              child: Semantics(
                                liveRegion: true,
                                child: Text(
                                  importTotal > 0
                                      ? 'Importing $importCompleted / $importTotal...'
                                      : 'Importing...',
                                  key: const Key(
                                    'import_workspace_import_progress',
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: LyraTypography.small(tokens),
                                ),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                  Wrap(
                    spacing: LyraSpacing.sm,
                    runSpacing: LyraSpacing.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (isImporting)
                        LyraButton.outline(
                          key: const Key('import_workspace_cancel_import_btn'),
                          size: LyraButtonSize.sm,
                          onPressed: queueController.cancelImportRequested
                              ? null
                              : queueController.requestCancelImport,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: maxBtnLabelWidth,
                            ),
                            child: const Text(
                              'Cancel',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      LyraButton(
                        key: const Key('import_workspace_import_approved_btn'),
                        size: LyraButtonSize.sm,
                        onPressed:
                            (isImporting ||
                                _isParsing ||
                                _isPicking ||
                                _isInspectingPath ||
                                _isScanning ||
                                stats.approvedTracks == 0 ||
                                widget.onImportTrackWithOptions == null)
                            ? null
                            : _handleImportApproved,
                        leading: const Icon(LucideIcons.upload, size: 15.0),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: maxBtnLabelWidth,
                          ),
                          child: Text(
                            'Import Approved (${stats.approvedTracks})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final queueController = widget.queueController;
    final stagedItems = queueController.items;
    final probeItems = _buildProbeItems(stagedItems);
    final probingCount = stagedItems.where((e) => e.isProbing).length;
    final errorItems = stagedItems.where((e) => e.probeError != null).toList();
    final failedImportItems = stagedItems
        .where((e) => e.status == ImportItemStatus.failed)
        .toList();
    final rawCommonRoot = queueController.commonRoot;
    final normCommonRoot = _normalizeRoot(rawCommonRoot);
    final groupingCommonRoot =
        (normCommonRoot.isNotEmpty && _isAbsoluteNormalizedRoot(normCommonRoot))
        ? rawCommonRoot
        : null;
    final folderGroups = _groupByTopLevelFolder
        ? _groupingHelper.groupCandidates(
            probeItems,
            groupByTopLevelFolder: true,
            commonRoot: groupingCommonRoot,
          )
        : const <String, List<MetadataProbeItem>>{};

    final subtitles = <String, String>{
      for (final item in stagedItems)
        item.sourcePath: _formatContainerInfo(item),
    };
    final isImporting = _isImportActive;
    final statusLabels = <String, String>{
      for (final item in stagedItems) item.sourcePath: _formatStatusLabel(item),
    };
    final lockedItemIds = <String>{
      for (final item in stagedItems)
        if (item.status == ImportItemStatus.imported ||
            item.status == ImportItemStatus.importing)
          item.sourcePath,
    };

    Widget buildParserView({required bool shrinkWrap}) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(
          LyraSpacing.xl,
          LyraSpacing.md,
          LyraSpacing.xl,
          LyraSpacing.sm,
        ),
        child: MetadataParserView(
          key: _parserViewKey,
          items: probeItems,
          libraryContext: widget.libraryContext,
          aiSettingsController: widget.aiSettingsController,
          parserService: widget.llmParserService ?? widget.parserService,
          triageRouter: widget.triageRouter,
          commonRoot: groupingCommonRoot,
          groupByTopLevelFolder: _groupByTopLevelFolder,
          onGroupByTopLevelFolderChanged: (val) {
            setState(() {
              _userToggledGroupByFolder = true;
              _groupByTopLevelFolder = val;
              if (!val) {
                _activeFolderFilter = null;
                _collapsedFolders.clear();
              }
            });
          },
          activeFolderFilter:
              (_activeFolderFilter != null &&
                  folderGroups.containsKey(_activeFolderFilter))
              ? _activeFolderFilter
              : null,
          onClearFolderFilter: () => setState(() => _activeFolderFilter = null),
          collapsedFolders: _collapsedFolders,
          onToggleFolderCollapsed: (folderKey) {
            setState(() {
              if (!_collapsedFolders.add(folderKey)) {
                _collapsedFolders.remove(folderKey);
              }
            });
          },
          onSetAllFoldersCollapsed: (collapsed) {
            setState(() {
              if (collapsed) {
                _collapsedFolders.addAll(folderGroups.keys);
              } else {
                _collapsedFolders.clear();
              }
            });
          },
          initialDrafts: _latestDraftsByPath,
          itemSubtitles: subtitles,
          itemStatusLabels: statusLabels,
          lockedItemIds: lockedItemIds,
          isImporting: isImporting,
          shrinkWrap: shrinkWrap,
          onOpenAiSettings: widget.onOpenAiSettings,
          onRemoveItem: (itemId) => queueController.removeItem(itemId),
          onParsingStateChanged: (isParsing) =>
              queueController.setParsing(isParsing),
          customTriageExecutor: widget.customTriageExecutor,
          customParserExecutor: widget.customParserExecutor,
          onDraftsChanged: (drafts) {
            queueController.updateDrafts(drafts, notify: false);
            if (!mounted ||
                !identical(widget.queueController, queueController)) {
              return;
            }
            _latestDraftsByPath = {
              for (final d in drafts) d.probeItem.sourcePath: d.snapshot(),
            };
            _approvalStatsNotifier.value = _computeApprovalStats(
              queueController.items,
            );
          },
        ),
      );
    }

    return LayoutBuilder(
      key: const Key('import_workspace'),
      builder: (context, constraints) {
        final scaledBody = MediaQuery.textScalerOf(context).scale(14.0);
        final useFullUnifiedScroll =
            !constraints.hasBoundedHeight ||
            constraints.maxHeight < 420.0 ||
            scaledBody > 20.0;
        final useCompactStickyBottom =
            !useFullUnifiedScroll &&
            (constraints.maxHeight < 720.0 ||
                constraints.maxWidth < 760.0 ||
                scaledBody > 16.0);

        final headerContent = _buildHeader(
          context,
          tokens,
          queueController: queueController,
          stagedItems: stagedItems,
          folderGroups: folderGroups,
          probingCount: probingCount,
          errorItems: errorItems,
          failedImportItems: failedImportItems,
          isImporting: isImporting,
          maxWidth: constraints.maxWidth,
        );
        final bottomBar = _buildBottomBar(
          tokens,
          queueController: queueController,
          isImporting: isImporting,
        );
        final headerContainer = Container(
          padding: const EdgeInsets.fromLTRB(
            LyraSpacing.xl,
            LyraSpacing.lg,
            LyraSpacing.xl,
            LyraSpacing.md,
          ),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: tokens.border)),
          ),
          child: headerContent,
        );

        if (useFullUnifiedScroll) {
          final fullContent = Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              headerContainer,
              buildParserView(shrinkWrap: true),
              bottomBar,
            ],
          );
          if (!constraints.hasBoundedHeight) {
            return fullContent;
          }
          return SingleChildScrollView(child: fullContent);
        }

        if (useCompactStickyBottom) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      headerContainer,
                      buildParserView(shrinkWrap: true),
                    ],
                  ),
                ),
              ),
              bottomBar,
            ],
          );
        }

        final maxHeaderHeight = math.min(240.0, constraints.maxHeight * 0.28);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 1. Top Header & Action Bar (bounded & scrollable under heavy banners)
            Container(
              padding: const EdgeInsets.fromLTRB(
                LyraSpacing.xl,
                LyraSpacing.lg,
                LyraSpacing.xl,
                LyraSpacing.md,
              ),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: tokens.border)),
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxHeaderHeight),
                child: SingleChildScrollView(
                  primary: false,
                  child: headerContent,
                ),
              ),
            ),

            // 2. Embedded MetadataParserView
            Expanded(child: buildParserView(shrinkWrap: false)),

            // 3. Bottom Approval & Execution Bar
            bottomBar,
          ],
        );
      },
    );
  }
}

class _FolderSummaryCapsule extends StatefulWidget {
  final String folderName;
  final int trackCount;
  final bool isFocused;
  final bool isCollapsed;
  final double maxChipWidth;
  final LyraThemeTokens tokens;
  final VoidCallback onTap;

  const _FolderSummaryCapsule({
    super.key,
    required this.folderName,
    required this.trackCount,
    required this.isFocused,
    required this.isCollapsed,
    required this.maxChipWidth,
    required this.tokens,
    required this.onTap,
  });

  @override
  State<_FolderSummaryCapsule> createState() => _FolderSummaryCapsuleState();
}

class _FolderSummaryCapsuleState extends State<_FolderSummaryCapsule> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final bgColor = widget.isFocused
        ? tokens.primary
        : (_hovered ? tokens.surfaceElevatedHover : tokens.secondary);
    final fgColor = widget.isFocused
        ? tokens.primaryForeground
        : tokens.secondaryForeground;
    final borderColor = _focused
        ? tokens.ring
        : (widget.isFocused ? tokens.primary : tokens.borderSubtle);

    return LyraTooltip(
      message: widget.isFocused
          ? 'Focused folder — click to show all · Right-click for actions'
          : 'Click to focus folder · Right-click for actions',
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        selected: widget.isFocused,
        label:
            '${widget.folderName}, ${widget.trackCount} track${widget.trackCount == 1 ? '' : 's'}',
        onTap: widget.onTap,
        child: FocusableActionDetector(
          mouseCursor: SystemMouseCursors.click,
          onShowHoverHighlight: (hovered) {
            if (mounted && _hovered != hovered) {
              setState(() => _hovered = hovered);
            }
          },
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
                widget.onTap();
                return null;
              },
            ),
            ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
              onInvoke: (_) {
                widget.onTap();
                return null;
              },
            ),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: widget.maxChipWidth,
                minHeight: 28.0,
              ),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: LyraSpacing.md,
                  vertical: LyraSpacing.xs,
                ),
                decoration: BoxDecoration(
                  color: bgColor,
                  borderRadius: LyraRadius.fullRadius,
                  border: Border.all(color: borderColor, width: 1.5),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.isCollapsed && !widget.isFocused) ...[
                      Icon(
                        LucideIcons.chevronRight,
                        size: 12.0,
                        color: fgColor,
                      ),
                      const SizedBox(width: 2.0),
                    ],
                    Flexible(
                      child: Text(
                        '${widget.folderName} (${widget.trackCount})',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: LyraTypography.small(tokens).copyWith(
                          color: fgColor,
                          fontWeight: widget.isFocused
                              ? FontWeight.w600
                              : FontWeight.w500,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
