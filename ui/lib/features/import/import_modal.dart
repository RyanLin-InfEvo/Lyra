// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/bridge/lyra_bridge.dart';
import '../../design_system/contracts/lyra_contracts.dart';
import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_button.dart';
import '../../design_system/widgets/lyra_checkbox.dart';
import '../../design_system/widgets/lyra_dialog.dart';
import '../../design_system/widgets/lyra_input.dart';
import '../../design_system/widgets/lyra_spinner.dart';
import '../../design_system/widgets/lyra_switch.dart';
import '../../design_system/widgets/lyra_tooltip.dart';
import '../../platform/file_picker.dart';
import '../models/track.dart';
import '../models/track_probe.dart';
import '../settings/services/preferences_service.dart';

import 'import_source_section.dart';

/// Modal dialog for probing, previewing, and importing audio files into CAS storage.
typedef LyraImportModal = ImportAudioModal;

enum _ImportItemStatus { pending, importing, imported, failed, canceled }

enum _MetadataField { title, artist, album, date, cover, lyrics }

class _StagedImportItem {
  final String sourcePath;
  TrackProbeMetadata? probe;
  bool isProbing;
  bool needsThumbnailBackfill;
  String? probeError;
  bool selected;
  ImportEmbeddedFlags flags;
  _ImportItemStatus status;
  String? importError;
  Track? importedTrack;

  _StagedImportItem({required this.sourcePath, this.isProbing = true})
    : needsThumbnailBackfill = false,
      selected = true,
      flags = const ImportEmbeddedFlags(),
      status = _ImportItemStatus.pending;

  String get displayFileName {
    if (probe != null && probe!.fileName.isNotEmpty) return probe!.fileName;
    final parts = sourcePath.split(RegExp(r'[/\\]'));
    return parts.isEmpty ? sourcePath : parts.last;
  }

  String get displayFallbackTitle {
    if (probe != null && probe!.fallbackTitle.isNotEmpty) {
      return probe!.fallbackTitle;
    }
    return displayFileName.replaceAll(RegExp(r'\.[^.]+$'), '');
  }

  bool get canImport =>
      !isProbing &&
      probeError == null &&
      status != _ImportItemStatus.imported &&
      selected;

  bool hasField(_MetadataField field) {
    final p = probe;
    if (p == null) return false;
    switch (field) {
      case _MetadataField.title:
        return p.hasEmbeddedTitle;
      case _MetadataField.artist:
        return p.hasEmbeddedArtist;
      case _MetadataField.album:
        return p.hasEmbeddedAlbum;
      case _MetadataField.date:
        return p.hasEmbeddedDate;
      case _MetadataField.cover:
        return p.hasCoverArt;
      case _MetadataField.lyrics:
        return p.hasEmbeddedLyrics;
    }
  }

  bool isFieldEnabled(_MetadataField field) {
    switch (field) {
      case _MetadataField.title:
        return flags.importEmbeddedTitle;
      case _MetadataField.artist:
        return flags.importEmbeddedArtist;
      case _MetadataField.album:
        return flags.importEmbeddedAlbum;
      case _MetadataField.date:
        return flags.importEmbeddedDate;
      case _MetadataField.cover:
        return flags.importEmbeddedCover;
      case _MetadataField.lyrics:
        return flags.importEmbeddedLyrics;
    }
  }

  void setFieldEnabled(_MetadataField field, bool value) {
    switch (field) {
      case _MetadataField.title:
        flags = flags.copyWith(importEmbeddedTitle: value);
      case _MetadataField.artist:
        flags = flags.copyWith(importEmbeddedArtist: value);
      case _MetadataField.album:
        flags = flags.copyWith(importEmbeddedAlbum: value);
      case _MetadataField.date:
        flags = flags.copyWith(importEmbeddedDate: value);
      case _MetadataField.cover:
        flags = flags.copyWith(importEmbeddedCover: value);
      case _MetadataField.lyrics:
        flags = flags.copyWith(importEmbeddedLyrics: value);
    }
  }
}

class ImportAudioModal extends StatefulWidget {
  /// Simulated import callback used when operating in mock mode (Web / `LYRA_MOCK=true`).
  final Future<Track> Function({
    required String title,
    required String artist,
    required String album,
    required String format,
    required int sampleRate,
    required int bitDepth,
    required String simulatedHash,
  })?
  onImport;

  /// Legacy single-file Core import callback taking a local filesystem [sourcePath].
  final Future<Track> Function({
    required String sourcePath,
    bool importEmbeddedLyrics,
  })?
  onImportFile;

  /// Full Core import callback supporting all 6 embedded tag boolean flags.
  final Future<Track> Function({
    required String sourcePath,
    required ImportEmbeddedFlags flags,
  })?
  onImportTrackWithOptions;

  /// Read-only Core metadata probe callback (`ProbeTrackMetadata`).
  final Future<TrackProbeMetadata> Function({
    required String sourcePath,
    bool includeCoverThumbnail,
  })?
  onProbeTrack;

  /// Called once after a single or batch import run finishes when at least one track succeeded.
  final Future<void> Function(int importedCount)? onBatchComplete;

  /// Optional override for mock mode detection (defaults to [LyraBridge.instance.isMockMode]).
  final bool? isMockMode;

  /// Legacy single-file picker override for desktop mode & testing.
  final Future<String?> Function()? onPickFile;

  /// Legacy detailed single-file picker override reporting picker availability (for testing).
  final Future<({bool pickerAvailable, String? path})> Function()?
  onPickFileWithStatus;

  /// Multi-file picker override for desktop mode & testing.
  final Future<({bool pickerAvailable, List<String> paths})> Function()?
  onPickFilesWithStatus;

  /// Directory picker override for desktop mode & testing.
  final Future<({bool pickerAvailable, String? path})> Function()?
  onPickDirectoryWithStatus;

  /// Directory audio scanner override for testing.
  final Future<DirectoryScanResult> Function(
    String directoryPath, {
    bool includeSubfolders,
    int maxSubfolderDepth,
  })?
  onScanDirectory;

  /// Path-kind inspector override for testing manual folder vs file path entry.
  final Future<LocalPathKind> Function(String path)? onInspectPathKind;

  /// Initial cover art preview mode from [PreferencesService].
  final ImportCoverPreviewMode initialCoverPreviewMode;

  /// Notifies parent / [PreferencesService] when user switches cover preview mode in modal.
  final ValueChanged<ImportCoverPreviewMode>? onCoverPreviewModeChanged;

  /// Default OS multi-file picker used when probe flow is active and no custom
  /// picker override is supplied. Overridable in tests.
  @visibleForTesting
  static Future<({bool pickerAvailable, List<String> paths})> Function()
  debugDefaultMultiFilePicker = pickLocalAudioFilesWithStatus;

  /// Default OS single-file picker used in legacy non-probe mode when no custom
  /// picker override is supplied. Overridable in tests.
  @visibleForTesting
  static Future<({bool pickerAvailable, String? path})> Function()
  debugDefaultSingleFilePicker = pickLocalAudioFileWithStatus;

  final VoidCallback onClose;

  const ImportAudioModal({
    super.key,
    this.onImport,
    this.onImportFile,
    this.onImportTrackWithOptions,
    this.onProbeTrack,
    this.onBatchComplete,
    this.isMockMode,
    this.onPickFile,
    this.onPickFileWithStatus,
    this.onPickFilesWithStatus,
    this.onPickDirectoryWithStatus,
    this.onScanDirectory,
    this.onInspectPathKind,
    this.initialCoverPreviewMode = ImportCoverPreviewMode.text,
    this.onCoverPreviewModeChanged,
    required this.onClose,
  });

  @override
  State<ImportAudioModal> createState() => _ImportAudioModalState();
}

class _ImportAudioModalState extends State<ImportAudioModal> {
  static const double _colCheckW = 36.0;
  static const double _colTitleW = 200.0;
  static const double _colArtistW = 128.0;
  static const double _colAlbumW = 152.0;
  static const double _colDateW = 92.0;
  static const double _colCoverW = 104.0;
  static const double _colLyricsW = 112.0;
  static const double _tableMinWidth =
      _colCheckW +
      _colTitleW +
      _colArtistW +
      _colAlbumW +
      _colDateW +
      _colCoverW +
      _colLyricsW;

  late final TextEditingController _sourcePathController;
  late final TextEditingController _sourceTypeController;
  late final TextEditingController _sourceNoteController;
  late final TextEditingController _titleController;
  late final TextEditingController _artistController;
  late final TextEditingController _albumController;
  late final ScrollController _verticalScrollController;
  late final ScrollController _horizontalScrollController;
  final OverlayPortalController _browseMenuController =
      OverlayPortalController();
  final LayerLink _browseLayerLink = LayerLink();
  final GlobalKey _browseTargetKey = GlobalKey();
  final Object _browseMenuGroupId = Object();

  String _format = 'FLAC';
  int _sampleRate = 96000;
  int _bitDepth = 24;
  bool _importEmbeddedLyrics = true;

  bool _includeSubfolders = false;
  late ImportCoverPreviewMode _coverPreviewMode;
  String? _lastScannedDirectory;

  final List<_StagedImportItem> _items = [];
  int _probeEpoch = 0;
  bool _probeLoopRunning = false;
  _StagedImportItem? _activeBackfillItem;
  bool _isProbingBatch = false;
  int _probedCount = 0;
  int _probeTotal = 0;

  bool _isIngesting = false;
  bool _cancelImportRequested = false;
  int _importCompleted = 0;
  int _importTotal = 0;
  int _lastFailedCount = 0;
  bool _hasCompletedBatch = false;

  bool _isPickingFile = false;
  bool _isScanningFolder = false;
  bool _isInspectingPath = false;
  bool _isVerified = false;
  bool _lastHasProvenanceInput = false;
  String _statusMessage = '';
  String? _infoMessage;
  String? _errorMessage;

  bool get _isMockMode => widget.isMockMode ?? LyraBridge.instance.isMockMode;
  bool get _hasProbeFlow => widget.onProbeTrack != null;
  bool get _isBusy =>
      _isIngesting ||
      _isPickingFile ||
      _isScanningFolder ||
      _isInspectingPath ||
      _isProbingBatch;
  bool get _hasProvenanceInput =>
      _sourceTypeController.text.trim().isNotEmpty ||
      _sourceNoteController.text.trim().isNotEmpty;
  bool get _hasAlreadyInCasItems =>
      _items.any((item) => item.probe?.alreadyInCas == true);

  void _onProvenanceInputChanged() {
    final hasInput = _hasProvenanceInput;
    if (hasInput != _lastHasProvenanceInput) {
      _lastHasProvenanceInput = hasInput;
      if (mounted && _hasAlreadyInCasItems) {
        setState(() {});
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _sourcePathController = TextEditingController();
    _sourceTypeController = TextEditingController()
      ..addListener(_onProvenanceInputChanged);
    _sourceNoteController = TextEditingController()
      ..addListener(_onProvenanceInputChanged);
    _titleController = TextEditingController(text: 'Clair de Lune');
    _artistController = TextEditingController(text: 'Claude Debussy');
    _albumController = TextEditingController(text: 'Suite Bergamasque');
    _verticalScrollController = ScrollController();
    _horizontalScrollController = ScrollController();
    _coverPreviewMode = widget.initialCoverPreviewMode;
  }

  @override
  void dispose() {
    _probeEpoch++;
    _cancelImportRequested = true;
    _sourcePathController.dispose();
    _sourceTypeController.removeListener(_onProvenanceInputChanged);
    _sourceNoteController.removeListener(_onProvenanceInputChanged);
    _sourceTypeController.dispose();
    _sourceNoteController.dispose();
    _titleController.dispose();
    _artistController.dispose();
    _albumController.dispose();
    _verticalScrollController.dispose();
    _horizontalScrollController.dispose();
    super.dispose();
  }

  void _hideBrowseMenu() {
    if (_browseMenuController.isShowing) {
      _browseMenuController.hide();
    }
  }

  void _setIncludeSubfolders(bool checked) {
    if (_isIngesting ||
        _isPickingFile ||
        _isScanningFolder ||
        _isInspectingPath) {
      return;
    }
    _hideBrowseMenu();
    setState(() => _includeSubfolders = checked);
    if (_lastScannedDirectory != null) {
      _scanAndStageDirectory(_lastScannedDirectory!);
    }
  }

  String _formatError(Object error) {
    if (error is LyraBridgeException) {
      return error.message;
    }
    return error.toString().replaceFirst('Exception: ', '');
  }

  void _resetBatchImportCounters() {
    _cancelImportRequested = false;
    _importCompleted = 0;
    _importTotal = 0;
    _lastFailedCount = 0;
  }

  bool _itemNeedsThumbnailBackfill(_StagedImportItem item) =>
      !item.isProbing &&
      item.needsThumbnailBackfill &&
      item.probe != null &&
      item.probe!.hasCoverArt &&
      item.probe!.coverThumbnailBase64 == null;

  Future<void> _handlePickFiles() async {
    if (_isPickingFile ||
        _isIngesting ||
        _isScanningFolder ||
        _isInspectingPath) {
      return;
    }
    setState(() {
      _isPickingFile = true;
      _errorMessage = null;
      _infoMessage = null;
    });
    List<String> selectedPaths = const [];
    bool pickerAvailable = true;
    try {
      if (widget.onPickFilesWithStatus != null) {
        final res = await widget.onPickFilesWithStatus!();
        selectedPaths = res.paths;
        pickerAvailable = res.pickerAvailable;
      } else if (widget.onPickFile != null) {
        final single = await widget.onPickFile!();
        if (single != null && single.trim().isNotEmpty) {
          selectedPaths = [single.trim()];
        }
      } else if (widget.onPickFileWithStatus != null) {
        final res = await widget.onPickFileWithStatus!();
        pickerAvailable = res.pickerAvailable;
        if (res.path != null && res.path!.trim().isNotEmpty) {
          selectedPaths = [res.path!.trim()];
        }
      } else if (_hasProbeFlow) {
        final res = await ImportAudioModal.debugDefaultMultiFilePicker();
        selectedPaths = res.paths;
        pickerAvailable = res.pickerAvailable;
      } else {
        final res = await ImportAudioModal.debugDefaultSingleFilePicker();
        pickerAvailable = res.pickerAvailable;
        if (res.path != null && res.path!.trim().isNotEmpty) {
          selectedPaths = [res.path!.trim()];
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _isPickingFile = false;
        });
      }
    }

    if (!mounted) return;
    if (selectedPaths.isNotEmpty) {
      _lastScannedDirectory = null;
      if (_hasProbeFlow) {
        _sourcePathController.clear();
        await _stageAndProbePaths(selectedPaths);
      } else {
        _sourcePathController.text = selectedPaths.first;
      }
    } else if (!pickerAvailable) {
      setState(() {
        _errorMessage =
            'No native file dialog available. Enter or paste a local file path directly.';
      });
    }
  }

  Future<void> _handlePickFolder() async {
    if (_isPickingFile ||
        _isIngesting ||
        _isScanningFolder ||
        _isInspectingPath) {
      return;
    }
    setState(() {
      _isPickingFile = true;
      _errorMessage = null;
      _infoMessage = null;
    });
    String? dirPath;
    bool pickerAvailable = true;
    try {
      final picker =
          widget.onPickDirectoryWithStatus ?? pickLocalDirectoryWithStatus;
      final res = await picker();
      dirPath = res.path?.trim();
      pickerAvailable = res.pickerAvailable;
    } finally {
      if (mounted) {
        setState(() {
          _isPickingFile = false;
        });
      }
    }

    if (!mounted) return;
    if (dirPath != null && dirPath.isNotEmpty) {
      if (_hasProbeFlow) {
        _sourcePathController.clear();
      } else {
        _sourcePathController.text = dirPath;
      }
      await _scanAndStageDirectory(dirPath);
    } else if (!pickerAvailable) {
      setState(() {
        _errorMessage =
            'No native folder dialog available. Enter or paste a local folder path directly.';
      });
    }
  }

  Future<void> _handleAddManualPath() async {
    if (!_hasProbeFlow ||
        _isIngesting ||
        _isScanningFolder ||
        _isPickingFile ||
        _isInspectingPath) {
      return;
    }
    _hideBrowseMenu();
    final raw = _sourcePathController.text.trim();
    if (raw.isEmpty) {
      setState(() {
        _errorMessage =
            'Please select or enter a local audio file or folder path.';
      });
      return;
    }

    setState(() {
      _isInspectingPath = true;
      _errorMessage = null;
      _infoMessage = null;
    });

    LocalPathKind kind;
    try {
      final inspector = widget.onInspectPathKind ?? inspectLocalPathKind;
      kind = await inspector(raw);
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = _formatError(e);
        });
      }
      return;
    } finally {
      if (mounted) {
        setState(() {
          _isInspectingPath = false;
        });
      }
    }

    if (!mounted || _isIngesting || _isScanningFolder || _isPickingFile) {
      return;
    }

    if (_sourcePathController.text.trim() == raw) {
      _sourcePathController.clear();
    }

    if (kind == LocalPathKind.directory) {
      await _scanAndStageDirectory(raw);
      return;
    }

    if (_hasProbeFlow) {
      await _stageAndProbePaths([raw]);
    }
  }

  Future<void> _scanAndStageDirectory(String dirPath) async {
    if (_isScanningFolder || _isIngesting) return;
    setState(() {
      _isScanningFolder = true;
      _errorMessage = null;
      _infoMessage = null;
    });
    DirectoryScanResult? result;
    try {
      final scanner = widget.onScanDirectory ?? scanLocalAudioDirectory;
      result = await scanner(
        dirPath,
        includeSubfolders: _includeSubfolders,
        maxSubfolderDepth: kDefaultMaxSubfolderDepth,
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = _formatError(e);
        });
      }
      return;
    } finally {
      if (mounted) {
        setState(() {
          _isScanningFolder = false;
        });
      }
    }

    if (!mounted) return;

    if (!result.directoryExists) {
      setState(() {
        _errorMessage = 'Folder not found: $dirPath';
      });
      return;
    }

    _lastScannedDirectory = dirPath;

    final notices = <String>[];
    if (result.hitDepthLimit) {
      notices.add(
        'Subfolders deeper than $kDefaultMaxSubfolderDepth levels were skipped.',
      );
    }
    if (result.skippedDirectoryCount > 0) {
      notices.add(
        '${result.skippedDirectoryCount} unreadable subfolder(s) skipped.',
      );
    }

    if (result.audioPaths.isEmpty) {
      _probeEpoch++;
      setState(() {
        _items.clear();
        _isProbingBatch = false;
        _probedCount = 0;
        _probeTotal = 0;
        _resetBatchImportCounters();
        _hasCompletedBatch = false;
        _statusMessage = '';
        _isVerified = false;
        _infoMessage = notices.isEmpty
            ? 'No supported audio files found in this folder.'
            : 'No supported audio files found. ${notices.join(' ')}';
      });
      return;
    }

    if (notices.isNotEmpty) {
      setState(() {
        _infoMessage = notices.join(' ');
      });
    }

    await _stageAndProbePaths(result.audioPaths, replaceExisting: true);
  }

  Future<void> _stageAndProbePaths(
    List<String> paths, {
    bool replaceExisting = false,
  }) async {
    final probeFn = widget.onProbeTrack;

    if (replaceExisting) {
      _probeEpoch++;
      _items.clear();
      _probedCount = 0;
      _probeTotal = 0;
      _resetBatchImportCounters();
      _hasCompletedBatch = false;
      _statusMessage = '';
      _isVerified = false;
    }

    final existingPaths = _items.map((e) => e.sourcePath).toSet();
    final newlyAdded = <_StagedImportItem>[];
    for (final raw in paths) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty || !existingPaths.add(trimmed)) continue;
      final item = _StagedImportItem(
        sourcePath: trimmed,
        isProbing: probeFn != null,
      );
      _items.add(item);
      newlyAdded.add(item);
    }

    if (newlyAdded.isEmpty) {
      if (mounted) setState(() {});
      return;
    }

    _hasCompletedBatch = false;

    if (probeFn == null) {
      if (mounted) setState(() {});
      return;
    }

    setState(() {
      _isProbingBatch = true;
      _probeTotal += newlyAdded.length;
      _errorMessage = null;
    });

    await _drainProbeQueue();
  }

  Future<void> _drainProbeQueue() async {
    final probeFn = widget.onProbeTrack;
    if (_probeLoopRunning || probeFn == null) return;

    _probeLoopRunning = true;
    final epoch = _probeEpoch;

    try {
      while (mounted && epoch == _probeEpoch) {
        final nextInitial = _items.where((i) => i.isProbing).firstOrNull;
        if (nextInitial != null) {
          final requestedThumb =
              _coverPreviewMode == ImportCoverPreviewMode.thumbnail;
          try {
            final meta = await probeFn(
              sourcePath: nextInitial.sourcePath,
              includeCoverThumbnail: requestedThumb,
            );
            if (!mounted || epoch != _probeEpoch) break;
            setState(() {
              nextInitial.probe = meta;
              nextInitial.isProbing = false;
              nextInitial.probeError = null;
              // Prevent accidental duplicate track creation when re-scanning folders.
              if (meta.alreadyInCas) {
                nextInitial.selected = false;
              }
              // If user switched to Thumbnail mode while this initial probe was
              // in flight without thumbnail, schedule an immediate backfill.
              if (_coverPreviewMode == ImportCoverPreviewMode.thumbnail &&
                  !requestedThumb &&
                  meta.hasCoverArt &&
                  meta.coverThumbnailBase64 == null) {
                nextInitial.needsThumbnailBackfill = true;
                _probeTotal++;
              }
              _probedCount++;
            });
          } catch (e) {
            if (!mounted || epoch != _probeEpoch) break;
            setState(() {
              nextInitial.isProbing = false;
              nextInitial.needsThumbnailBackfill = false;
              nextInitial.selected = false;
              nextInitial.probeError = _formatError(e);
              _probedCount++;
            });
          }
          continue;
        }

        if (_coverPreviewMode == ImportCoverPreviewMode.thumbnail) {
          final nextBackfill = _items
              .where(_itemNeedsThumbnailBackfill)
              .firstOrNull;
          if (nextBackfill != null) {
            _activeBackfillItem = nextBackfill;
            nextBackfill.needsThumbnailBackfill = false;
            try {
              final meta = await probeFn(
                sourcePath: nextBackfill.sourcePath,
                includeCoverThumbnail: true,
              );
              if (!mounted || epoch != _probeEpoch) break;
              setState(() {
                nextBackfill.probe = meta;
                nextBackfill.needsThumbnailBackfill = false;
                _probedCount++;
              });
            } catch (_) {
              if (!mounted || epoch != _probeEpoch) break;
              setState(() {
                nextBackfill.needsThumbnailBackfill = false;
                _probedCount++;
              });
            } finally {
              if (_activeBackfillItem == nextBackfill) {
                _activeBackfillItem = null;
              }
            }
            continue;
          }
        }

        break;
      }
    } finally {
      _probeLoopRunning = false;
      _activeBackfillItem = null;
      if (mounted) {
        final hasMoreWork =
            _items.any((i) => i.isProbing) ||
            (_coverPreviewMode == ImportCoverPreviewMode.thumbnail &&
                _items.any(_itemNeedsThumbnailBackfill));
        if (hasMoreWork) {
          // Restart on the current epoch/items whenever pending work exists
          // (including after an epoch bump like Clear+Browse or Folder replace).
          unawaited(_drainProbeQueue());
        } else if (_isProbingBatch || _probedCount != 0 || _probeTotal != 0) {
          setState(() {
            _isProbingBatch = false;
            _probedCount = 0;
            _probeTotal = 0;
          });
        }
      }
    }
  }

  Future<void> _handleCoverPreviewModeChange(
    ImportCoverPreviewMode mode,
  ) async {
    if (_coverPreviewMode == mode) return;
    setState(() {
      _coverPreviewMode = mode;
      if (mode == ImportCoverPreviewMode.text) {
        var canceledBackfills = 0;
        for (final item in _items) {
          if (item.needsThumbnailBackfill) {
            item.needsThumbnailBackfill = false;
            canceledBackfills++;
          }
        }
        if (canceledBackfills > 0) {
          _probeTotal = math.max(_probedCount, _probeTotal - canceledBackfills);
        }
      }
    });
    widget.onCoverPreviewModeChanged?.call(mode);

    if (mode != ImportCoverPreviewMode.thumbnail ||
        widget.onProbeTrack == null ||
        _isIngesting) {
      return;
    }

    var queuedBackfills = 0;
    for (final item in _items) {
      if (!item.isProbing &&
          item != _activeBackfillItem &&
          !item.needsThumbnailBackfill &&
          item.probe != null &&
          item.probe!.hasCoverArt &&
          item.probe!.coverThumbnailBase64 == null) {
        item.needsThumbnailBackfill = true;
        queuedBackfills++;
      }
    }
    if (queuedBackfills == 0) return;

    setState(() {
      _isProbingBatch = true;
      _probeTotal += queuedBackfills;
    });
    await _drainProbeQueue();
  }

  void _handleClearStaged() {
    if (_isIngesting ||
        _isInspectingPath ||
        _isScanningFolder ||
        _isPickingFile) {
      return;
    }
    _hideBrowseMenu();
    _probeEpoch++;
    setState(() {
      _items.clear();
      _isProbingBatch = false;
      _probedCount = 0;
      _probeTotal = 0;
      _resetBatchImportCounters();
      _lastScannedDirectory = null;
      _hasCompletedBatch = false;
      _statusMessage = '';
      _infoMessage = null;
      _errorMessage = null;
      _isVerified = false;
    });
  }

  ({bool value, bool indeterminate, bool enabled}) _computeFieldHeaderState(
    _MetadataField field,
  ) {
    final applicable = _items
        .where(
          (item) =>
              item.status != _ImportItemStatus.imported &&
              item.selected &&
              item.hasField(field),
        )
        .toList();
    if (applicable.isEmpty) {
      return (value: false, indeterminate: false, enabled: false);
    }
    final enabledCount = applicable
        .where((item) => item.isFieldEnabled(field))
        .length;
    if (enabledCount == applicable.length) {
      return (value: true, indeterminate: false, enabled: true);
    }
    if (enabledCount == 0) {
      return (value: false, indeterminate: false, enabled: true);
    }
    return (value: false, indeterminate: true, enabled: true);
  }

  void _toggleFieldColumn(_MetadataField field, bool nextValue) {
    if (_isIngesting) return;
    setState(() {
      for (final item in _items) {
        if (item.status != _ImportItemStatus.imported &&
            item.selected &&
            item.hasField(field)) {
          item.setFieldEnabled(field, nextValue);
        }
      }
    });
  }

  ({bool value, bool indeterminate, bool enabled}) _computeRowSelectAllState() {
    final selectable = _items
        .where(
          (item) =>
              !item.isProbing &&
              item.probeError == null &&
              item.status != _ImportItemStatus.imported,
        )
        .toList();
    if (selectable.isEmpty) {
      return (value: false, indeterminate: false, enabled: false);
    }
    final selectedCount = selectable.where((item) => item.selected).length;
    if (selectedCount == selectable.length) {
      return (value: true, indeterminate: false, enabled: true);
    }
    if (selectedCount == 0) {
      return (value: false, indeterminate: false, enabled: true);
    }
    return (value: false, indeterminate: true, enabled: true);
  }

  void _toggleAllRows(bool nextValue) {
    if (_isIngesting) return;
    setState(() {
      for (final item in _items) {
        if (!item.isProbing &&
            item.probeError == null &&
            item.status != _ImportItemStatus.imported) {
          item.selected = nextValue;
        }
      }
    });
  }

  Future<Track> _executeSingleTrackImport(
    String sourcePath,
    ImportEmbeddedFlags flags, {
    required String sourceTypeSnapshot,
    required String sourceNoteSnapshot,
  }) {
    final effectiveFlags = flags.copyWith(
      sourceType: (flags.sourceType?.trim().isNotEmpty == true)
          ? flags.sourceType!.trim()
          : (sourceTypeSnapshot.isNotEmpty ? sourceTypeSnapshot : null),
      note: (flags.note?.trim().isNotEmpty == true)
          ? flags.note!.trim()
          : (sourceNoteSnapshot.isNotEmpty ? sourceNoteSnapshot : null),
    );
    if (widget.onImportTrackWithOptions != null) {
      return widget.onImportTrackWithOptions!(
        sourcePath: sourcePath,
        flags: effectiveFlags,
      );
    }
    if (widget.onImportFile != null) {
      return widget.onImportFile!(
        sourcePath: sourcePath,
        importEmbeddedLyrics: flags.importEmbeddedLyrics,
      );
    }
    throw Exception('File import handler is not configured.');
  }

  Future<void> _handleRealImport({bool retryFailedOnly = false}) async {
    if (_isBusy) return;
    _hideBrowseMenu();
    final snapshotSourceType = _sourceTypeController.text.trim();
    final snapshotSourceNote = _sourceNoteController.text.trim();

    // Legacy direct single-path flow when no staged items exist yet.
    if (_items.isEmpty) {
      final sourcePath = _sourcePathController.text.trim();
      if (sourcePath.isEmpty) {
        setState(() {
          _errorMessage = 'Please select or enter a local audio file path.';
        });
        return;
      }

      if (_hasProbeFlow) {
        setState(() {
          _isInspectingPath = true;
          _errorMessage = null;
        });
        LocalPathKind kind;
        try {
          final inspector = widget.onInspectPathKind ?? inspectLocalPathKind;
          kind = await inspector(sourcePath);
        } catch (e) {
          if (mounted) {
            setState(() {
              _errorMessage = _formatError(e);
            });
          }
          return;
        } finally {
          if (mounted) {
            setState(() {
              _isInspectingPath = false;
            });
          }
        }
        if (!mounted || _isIngesting || _isScanningFolder || _isPickingFile) {
          return;
        }
        if (kind == LocalPathKind.directory) {
          if (_sourcePathController.text.trim() == sourcePath) {
            _sourcePathController.clear();
          }
          await _scanAndStageDirectory(sourcePath);
          return;
        }
      }

      if (widget.onImportTrackWithOptions == null &&
          widget.onImportFile == null) {
        setState(() {
          _errorMessage = 'File import handler is not configured.';
        });
        return;
      }

      setState(() {
        _isIngesting = true;
        _resetBatchImportCounters();
        _isVerified = false;
        _errorMessage = null;
        _statusMessage = 'Importing and verifying audio in CAS...';
      });

      try {
        final imported = await _executeSingleTrackImport(
          sourcePath,
          ImportEmbeddedFlags(importEmbeddedLyrics: _importEmbeddedLyrics),
          sourceTypeSnapshot: snapshotSourceType,
          sourceNoteSnapshot: snapshotSourceNote,
        );
        if (!mounted) return;

        await widget.onBatchComplete?.call(1);
        if (!mounted) return;

        final hashPreview = imported.shortCasHash.isNotEmpty
            ? ' (${imported.shortCasHash})'
            : '';
        setState(() {
          _isIngesting = false;
          _isVerified = true;
          _statusMessage = 'Imported "${imported.displayTitle}"$hashPreview';
        });

        await Future<void>.delayed(const Duration(milliseconds: 250));
        if (mounted) {
          widget.onClose();
        }
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _isIngesting = false;
          _isVerified = false;
          _statusMessage = '';
          _errorMessage = _formatError(e);
        });
      }
      return;
    }

    // Staged table single/batch import flow.
    final queue = retryFailedOnly
        ? _items
              .where(
                (item) =>
                    (item.status == _ImportItemStatus.failed ||
                        item.status == _ImportItemStatus.canceled) &&
                    item.selected,
              )
              .toList()
        : _items.where((item) => item.canImport).toList();

    if (queue.isEmpty) {
      setState(() {
        _errorMessage = 'Select at least one valid audio file to import.';
      });
      return;
    }

    setState(() {
      _isIngesting = true;
      _cancelImportRequested = false;
      _hasCompletedBatch = false;
      _isVerified = false;
      _errorMessage = null;
      _importCompleted = 0;
      _importTotal = queue.length;
      _lastFailedCount = 0;
      for (final item in queue) {
        item.status = _ImportItemStatus.pending;
        item.importError = null;
      }
    });

    var importedCount = 0;
    var failedCount = 0;
    var canceledCount = 0;
    String? postBatchError;

    try {
      for (final item in queue) {
        if (!mounted) break;
        if (_cancelImportRequested) {
          setState(() {
            item.status = _ImportItemStatus.canceled;
            canceledCount++;
            _importCompleted++;
          });
          continue;
        }

        setState(() {
          item.status = _ImportItemStatus.importing;
          _statusMessage =
              'Importing ${_importCompleted + 1} / $_importTotal: ${item.displayFileName}';
        });

        try {
          final track = await _executeSingleTrackImport(
            item.sourcePath,
            item.flags,
            sourceTypeSnapshot: snapshotSourceType,
            sourceNoteSnapshot: snapshotSourceNote,
          );
          if (!mounted) break;
          setState(() {
            item.status = _ImportItemStatus.imported;
            item.importedTrack = track;
            item.importError = null;
            importedCount++;
            _importCompleted++;
          });
        } catch (e) {
          if (!mounted) break;
          setState(() {
            item.status = _ImportItemStatus.failed;
            item.importError = _formatError(e);
            failedCount++;
            _importCompleted++;
          });
        }
      }

      if (importedCount > 0) {
        try {
          await widget.onBatchComplete?.call(importedCount);
        } catch (e) {
          postBatchError = _formatError(e);
        }
      }
    } finally {
      if (mounted) {
        final isSingleCleanSuccess =
            queue.length == 1 &&
            _items.length == 1 &&
            importedCount == 1 &&
            failedCount == 0 &&
            canceledCount == 0 &&
            postBatchError == null;

        final summaryParts = <String>['Imported $importedCount'];
        if (failedCount > 0) summaryParts.add('Failed $failedCount');
        if (canceledCount > 0) summaryParts.add('Skipped $canceledCount');

        setState(() {
          _isIngesting = false;
          _hasCompletedBatch = true;
          _lastFailedCount = failedCount;
          _isVerified =
              failedCount == 0 &&
              canceledCount == 0 &&
              importedCount > 0 &&
              postBatchError == null;
          _errorMessage = postBatchError;
          _statusMessage = isSingleCleanSuccess
              ? 'Imported "${queue.first.importedTrack?.displayTitle ?? queue.first.displayFallbackTitle}"'
              : summaryParts.join(' · ');
        });
      }
    }

    if (!mounted) return;
    final isSingleCleanSuccess =
        queue.length == 1 &&
        _items.length == 1 &&
        importedCount == 1 &&
        failedCount == 0 &&
        canceledCount == 0 &&
        postBatchError == null;
    if (isSingleCleanSuccess) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (mounted) {
        widget.onClose();
      }
    }
  }

  Future<void> _handleMockImport() async {
    final importFn = widget.onImport;
    if (importFn == null) {
      setState(() {
        _errorMessage = 'Simulated import handler is not configured.';
      });
      return;
    }

    setState(() {
      _isIngesting = true;
      _resetBatchImportCounters();
      _isVerified = false;
      _errorMessage = null;
      _statusMessage = 'Computing SHA-256 CAS hash...';
    });

    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (!mounted) return;

    final simulatedHash =
        'a1b2c3d4e5f67890123456789abcdef0123456789abcdef0123456789abcdef${DateTime.now().millisecondsSinceEpoch % 1000}';

    try {
      await importFn(
        title: _titleController.text.trim().isEmpty
            ? 'Untitled Track'
            : _titleController.text.trim(),
        artist: _artistController.text.trim().isEmpty
            ? 'Unknown Artist'
            : _artistController.text.trim(),
        album: _albumController.text.trim().isEmpty
            ? 'Single'
            : _albumController.text.trim(),
        format: _format,
        sampleRate: _sampleRate,
        bitDepth: _bitDepth,
        simulatedHash: simulatedHash,
      );
      if (!mounted) return;

      setState(() {
        _isIngesting = false;
        _isVerified = true;
        _statusMessage = simulatedHash;
      });

      await Future<void>.delayed(const Duration(milliseconds: 200));
      if (mounted) {
        widget.onClose();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isIngesting = false;
        _isVerified = false;
        _statusMessage = '';
        _errorMessage = _formatError(e);
      });
    }
  }

  Future<void> _handleIngest() {
    return _isMockMode ? _handleMockImport() : _handleRealImport();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final isMock = _isMockMode;
    final screenSize = MediaQuery.sizeOf(context);
    final desiredMaxWidth = (!isMock && _items.isNotEmpty)
        ? 920.0
        : ((!isMock && _hasProbeFlow) ? 720.0 : 540.0);
    final availableW = math.max(0.0, screenSize.width - 32.0);
    final availableH = math.max(0.0, screenSize.height - 48.0);
    final dialogConstraints = BoxConstraints(
      maxWidth: math.min(desiredMaxWidth, availableW),
      maxHeight: math.min(760.0, availableH),
    );

    final selectedImportableCount = _items.where((i) => i.canImport).length;
    final freshSelectedCount = _items
        .where((i) => i.status == _ImportItemStatus.pending && i.canImport)
        .length;
    final retryableCount = _items
        .where(
          (i) =>
              (i.status == _ImportItemStatus.failed ||
                  i.status == _ImportItemStatus.canceled) &&
              i.selected,
        )
        .length;

    return PopScope(
      canPop: !_isIngesting,
      child: Center(
        child: LyraDialog(
          constraints: dialogConstraints,
          onClose: _isIngesting ? () {} : widget.onClose,
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(LyraSpacing.xs),
                decoration: BoxDecoration(
                  color: tokens.secondary,
                  borderRadius: LyraRadius.smRadius,
                ),
                child: Icon(
                  LucideIcons.uploadCloud,
                  size: 18.0,
                  color: tokens.primary,
                ),
              ),
              const SizedBox(width: LyraSpacing.sm),
              Expanded(
                child: Text(
                  'Import Audio to CAS Pool',
                  style: LyraTypography.h3(tokens),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          description: Text(
            isMock
                ? 'Ingest raw bitstream into Content Addressable Storage with cryptographic SHA-256 validation.'
                : 'Select audio files or a music folder to preview embedded tags before importing into CAS.',
            style: LyraTypography.muted(tokens),
          ),
          actions: _buildActions(
            tokens,
            isMock: isMock,
            selectedImportableCount: selectedImportableCount,
            freshSelectedCount: freshSelectedCount,
            retryableCount: retryableCount,
          ),
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification.depth == 0 &&
                  (notification is ScrollStartNotification ||
                      notification is ScrollUpdateNotification)) {
                _hideBrowseMenu();
              }
              return false;
            },
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: LyraSpacing.md),
                  if (isMock)
                    _buildMockForm(tokens)
                  else
                    _buildRealFileForm(tokens),
                  if (_infoMessage != null && _infoMessage!.isNotEmpty) ...[
                    const SizedBox(height: LyraSpacing.sm),
                    Container(
                      key: const Key('import_info_banner'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: LyraSpacing.md,
                        vertical: LyraSpacing.sm,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.secondary,
                        borderRadius: LyraRadius.mdRadius,
                        border: Border.all(color: tokens.border, width: 1.0),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            LucideIcons.info,
                            size: 15.0,
                            color: tokens.textMuted,
                          ),
                          const SizedBox(width: LyraSpacing.sm),
                          Expanded(
                            child: Text(
                              _infoMessage!,
                              style: LyraTypography.small(
                                tokens,
                              ).copyWith(color: tokens.textMuted),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (_errorMessage != null && _errorMessage!.isNotEmpty) ...[
                    const SizedBox(height: LyraSpacing.md),
                    Container(
                      key: const Key('import_error_banner'),
                      padding: const EdgeInsets.all(LyraSpacing.md),
                      decoration: BoxDecoration(
                        color: tokens.destructive.withValues(alpha: 0.12),
                        borderRadius: LyraRadius.mdRadius,
                        border: Border.all(
                          color: tokens.destructive.withValues(alpha: 0.45),
                          width: 1.0,
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            LucideIcons.circleAlert,
                            size: 16.0,
                            color: tokens.destructive,
                          ),
                          const SizedBox(width: LyraSpacing.sm),
                          Expanded(
                            child: Text(
                              _errorMessage!,
                              style: LyraTypography.small(
                                tokens,
                              ).copyWith(color: tokens.destructive),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (_isIngesting && _importTotal > 0) ...[
                    const SizedBox(height: LyraSpacing.md),
                    _buildBatchProgressBar(tokens),
                  ] else if (_statusMessage.isNotEmpty) ...[
                    const SizedBox(height: LyraSpacing.md),
                    _buildStatusBanner(tokens),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildActions(
    LyraThemeTokens tokens, {
    required bool isMock,
    required int selectedImportableCount,
    required int freshSelectedCount,
    required int retryableCount,
  }) {
    if (_isIngesting) {
      return [
        if (!isMock && _importTotal > 1)
          LyraButton.outline(
            key: const Key('import_stop_button'),
            size: LyraButtonSize.sm,
            onPressed: _cancelImportRequested
                ? null
                : () => setState(() => _cancelImportRequested = true),
            child: Text(_cancelImportRequested ? 'Stopping...' : 'Stop'),
          ),
        LyraButton(
          key: const Key('import_submit_button'),
          size: LyraButtonSize.sm,
          onPressed: null,
          leading: const LyraSpinner(size: 14.0),
          child: const Text('Importing...'),
        ),
      ];
    }

    if (!isMock &&
        _hasCompletedBatch &&
        _items.isNotEmpty &&
        freshSelectedCount == 0) {
      return [
        if (retryableCount > 0)
          LyraButton.outline(
            key: const Key('import_retry_failed_button'),
            size: LyraButtonSize.sm,
            onPressed: _isBusy
                ? null
                : () => _handleRealImport(retryFailedOnly: true),
            leading: const Icon(LucideIcons.rotateCw, size: 14.0),
            child: Text('Retry Failed ($retryableCount)'),
          ),
        LyraButton(
          key: const Key('import_done_button'),
          size: LyraButtonSize.sm,
          onPressed: widget.onClose,
          child: const Text('Done'),
        ),
      ];
    }

    final primaryLabel = isMock
        ? 'Ingest & Verify'
        : (_items.isEmpty
              ? 'Import Track'
              : (selectedImportableCount == 1
                    ? 'Import 1 Track'
                    : 'Import $selectedImportableCount Tracks'));

    final primaryDisabled =
        _isBusy ||
        (!isMock && _items.isNotEmpty && selectedImportableCount == 0);

    return [
      LyraButton.ghost(
        size: LyraButtonSize.sm,
        onPressed: widget.onClose,
        child: const Text('Cancel'),
      ),
      LyraButton(
        key: const Key('import_submit_button'),
        size: LyraButtonSize.sm,
        onPressed: primaryDisabled ? null : _handleIngest,
        leading: const Icon(LucideIcons.check, size: 14.0),
        child: Text(primaryLabel),
      ),
    ];
  }

  Widget _buildBatchProgressBar(LyraThemeTokens tokens) {
    final progress = _importTotal > 0
        ? (_importCompleted / _importTotal).clamp(0.0, 1.0)
        : 0.0;
    return Container(
      key: const Key('import_progress_banner'),
      padding: const EdgeInsets.all(LyraSpacing.md),
      decoration: BoxDecoration(
        color: tokens.secondary,
        borderRadius: LyraRadius.mdRadius,
        border: Border.all(color: tokens.border, width: 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              LyraSpinner(size: 14.0, color: tokens.primary),
              const SizedBox(width: LyraSpacing.sm),
              Expanded(
                child: Text(
                  _statusMessage,
                  style: LyraTypography.small(tokens),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: LyraSpacing.sm),
              Text(
                '${(progress * 100).round()}%',
                style: LyraTypography.mono(tokens, fontSize: 11.0),
              ),
            ],
          ),
          const SizedBox(height: LyraSpacing.sm),
          ClipRRect(
            borderRadius: LyraRadius.smRadius,
            child: Container(
              height: 5.0,
              width: double.infinity,
              color: tokens.border,
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: progress,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeInOutCubic,
                  height: 5.0,
                  color: tokens.primary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusBanner(LyraThemeTokens tokens) {
    final hasFailures = _lastFailedCount > 0;
    return Container(
      key: const Key('import_status_banner'),
      padding: const EdgeInsets.all(LyraSpacing.md),
      decoration: BoxDecoration(
        color: tokens.secondary,
        borderRadius: LyraRadius.mdRadius,
        border: Border.all(
          color: hasFailures
              ? tokens.destructive.withValues(alpha: 0.45)
              : tokens.border,
          width: 1.0,
        ),
      ),
      child: Row(
        children: [
          hasFailures
              ? Icon(
                  LucideIcons.triangleAlert,
                  size: 18.0,
                  color: tokens.destructive,
                )
              : (_isVerified
                    ? Icon(
                        LucideIcons.shieldCheck,
                        size: 18.0,
                        color: tokens.success,
                      )
                    : (_isIngesting
                          ? LyraSpinner(size: 18.0, color: tokens.primary)
                          : Icon(
                              LucideIcons.info,
                              size: 18.0,
                              color: tokens.textMuted,
                            ))),
          const SizedBox(width: LyraSpacing.sm),
          Expanded(
            child: Text(
              _statusMessage,
              style: LyraTypography.mono(tokens, fontSize: 11.0),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBrowsePopoverMenu(LyraThemeTokens tokens) {
    Widget buildMenuItem({
      required Key itemKey,
      required IconData icon,
      required String label,
      required VoidCallback onSelect,
    }) {
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          key: itemKey,
          behavior: HitTestBehavior.opaque,
          onTap: () {
            _hideBrowseMenu();
            onSelect();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: LyraSpacing.sm,
              vertical: 7.0,
            ),
            child: Row(
              children: [
                Icon(icon, size: 14.0, color: tokens.textMuted),
                const SizedBox(width: LyraSpacing.sm),
                Expanded(
                  child: Text(
                    label,
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(color: tokens.text),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      key: const Key('import_browse_menu'),
      width: 152.0,
      padding: const EdgeInsets.symmetric(vertical: 4.0),
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: LyraRadius.mdRadius,
        border: Border.all(color: tokens.border, width: 1.0),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF000000).withValues(alpha: 0.24),
            blurRadius: 12.0,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          buildMenuItem(
            itemKey: const Key('import_browse_files_option'),
            icon: LucideIcons.fileAudio,
            label: 'Files...',
            onSelect: _handlePickFiles,
          ),
          Container(height: 1.0, color: tokens.border.withValues(alpha: 0.5)),
          buildMenuItem(
            itemKey: const Key('import_browse_folder_option'),
            icon: LucideIcons.folderOpen,
            label: 'Folder...',
            onSelect: _handlePickFolder,
          ),
        ],
      ),
    );
  }

  Widget _buildBrowseControl(LyraThemeTokens tokens) {
    final disabled =
        _isIngesting ||
        _isPickingFile ||
        _isScanningFolder ||
        _isInspectingPath;
    final leadingIcon = (_isPickingFile || _isScanningFolder)
        ? const LyraSpinner(size: 14.0)
        : const Icon(LucideIcons.folderOpen, size: 14.0);

    if (!_hasProbeFlow) {
      return LyraButton.outline(
        key: const Key('import_browse_button'),
        size: LyraButtonSize.sm,
        onPressed: disabled ? null : _handlePickFiles,
        leading: _isPickingFile
            ? const LyraSpinner(size: 14.0)
            : const Icon(LucideIcons.fileAudio, size: 14.0),
        child: const Text('Browse'),
      );
    }

    return TapRegion(
      groupId: _browseMenuGroupId,
      child: CompositedTransformTarget(
        key: _browseTargetKey,
        link: _browseLayerLink,
        child: OverlayPortal(
          controller: _browseMenuController,
          overlayChildBuilder: (overlayContext) {
            const menuWidth = 152.0;
            const edgeMargin = 8.0;
            var dx = 0.0;
            final targetBox =
                _browseTargetKey.currentContext?.findRenderObject()
                    as RenderBox?;
            if (targetBox != null && targetBox.hasSize) {
              final viewportWidth = MediaQuery.sizeOf(overlayContext).width;
              final targetLeft = targetBox.localToGlobal(Offset.zero).dx;
              final targetRight = targetLeft + targetBox.size.width;
              if (targetLeft + menuWidth > viewportWidth - edgeMargin) {
                final maxLeft = (viewportWidth - edgeMargin - menuWidth).clamp(
                  edgeMargin,
                  double.infinity,
                );
                final preferredLeft = (targetRight - menuWidth).clamp(
                  edgeMargin,
                  maxLeft,
                );
                dx = preferredLeft - targetLeft;
              }
            }
            return Positioned(
              left: 0.0,
              top: 0.0,
              child: CompositedTransformFollower(
                link: _browseLayerLink,
                showWhenUnlinked: false,
                targetAnchor: Alignment.bottomLeft,
                followerAnchor: Alignment.topLeft,
                offset: Offset(dx, 4.0),
                child: TapRegion(
                  groupId: _browseMenuGroupId,
                  onTapOutside: (_) => _hideBrowseMenu(),
                  child: _buildBrowsePopoverMenu(tokens),
                ),
              ),
            );
          },
          child: LyraButton.outline(
            key: const Key('import_browse_button'),
            size: LyraButtonSize.sm,
            onPressed: disabled ? null : _browseMenuController.toggle,
            leading: leadingIcon,
            trailing: Icon(
              LucideIcons.chevronDown,
              size: 13.0,
              color: tokens.textMuted,
            ),
            child: const Text('Browse'),
          ),
        ),
      ),
    );
  }

  Widget _buildRealFileForm(LyraThemeTokens tokens) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Audio File or Folder Path',
          style: LyraTypography.small(
            tokens,
          ).copyWith(fontWeight: FontWeight.bold, color: tokens.textMuted),
        ),
        const SizedBox(height: LyraSpacing.xs),
        LayoutBuilder(
          builder: (context, inputConstraints) {
            final maxInputW = inputConstraints.maxWidth.isFinite
                ? inputConstraints.maxWidth
                : 360.0;
            final desiredInputW = _items.isNotEmpty ? 340.0 : 220.0;
            final inputW = desiredInputW > maxInputW
                ? maxInputW
                : desiredInputW;
            return Wrap(
              spacing: LyraSpacing.sm,
              runSpacing: LyraSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: inputW,
                  child: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _sourcePathController,
                    builder: (context, value, _) {
                      final showInlineAdd =
                          _hasProbeFlow && value.text.trim().isNotEmpty;
                      final addDisabled =
                          _isIngesting ||
                          _isScanningFolder ||
                          _isPickingFile ||
                          _isInspectingPath;
                      return LyraInput(
                        key: const Key('import_source_path_input'),
                        controller: _sourcePathController,
                        placeholder: '/path/to/recording.flac or folder',
                        enabled: !_isIngesting,
                        onSubmitted: (_) => _handleAddManualPath(),
                        onChanged: (_) {
                          if (_errorMessage != null) {
                            setState(() => _errorMessage = null);
                          }
                        },
                        trailing: showInlineAdd
                            ? MouseRegion(
                                cursor: addDisabled
                                    ? SystemMouseCursors.basic
                                    : SystemMouseCursors.click,
                                child: GestureDetector(
                                  key: const Key('import_add_path_button'),
                                  behavior: HitTestBehavior.opaque,
                                  onTap: addDisabled
                                      ? null
                                      : _handleAddManualPath,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8.0,
                                      vertical: 3.0,
                                    ),
                                    decoration: BoxDecoration(
                                      color: tokens.secondary,
                                      borderRadius: LyraRadius.smRadius,
                                      border: Border.all(
                                        color: tokens.border,
                                        width: 1.0,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          LucideIcons.plus,
                                          size: 12.0,
                                          color: addDisabled
                                              ? tokens.textMuted
                                              : tokens.text,
                                        ),
                                        const SizedBox(width: 3.0),
                                        Text(
                                          'Add',
                                          style: LyraTypography.small(tokens)
                                              .copyWith(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w600,
                                                color: addDisabled
                                                    ? tokens.textMuted
                                                    : tokens.text,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              )
                            : null,
                      );
                    },
                  ),
                ),
                _buildBrowseControl(tokens),
                if (_hasProbeFlow)
                  LyraTooltip(
                    message:
                        'Scan subfolders up to $kDefaultMaxSubfolderDepth levels deep',
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        LyraCheckbox(
                          key: const Key('import_include_subfolders_checkbox'),
                          value: _includeSubfolders,
                          enabled:
                              !_isIngesting &&
                              !_isPickingFile &&
                              !_isScanningFolder &&
                              !_isInspectingPath,
                          onChanged: _setIncludeSubfolders,
                        ),
                        const SizedBox(width: 6.0),
                        Flexible(
                          child: MouseRegion(
                            cursor:
                                (_isIngesting ||
                                    _isPickingFile ||
                                    _isScanningFolder ||
                                    _isInspectingPath)
                                ? SystemMouseCursors.basic
                                : SystemMouseCursors.click,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap:
                                  (_isIngesting ||
                                      _isPickingFile ||
                                      _isScanningFolder ||
                                      _isInspectingPath)
                                  ? null
                                  : () => _setIncludeSubfolders(
                                      !_includeSubfolders,
                                    ),
                              child: Text(
                                'Include subfolders',
                                style: LyraTypography.small(
                                  tokens,
                                ).copyWith(color: tokens.textMuted),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (_hasProbeFlow && _items.isNotEmpty)
                  LyraButton.ghost(
                    key: const Key('import_clear_staged_button'),
                    size: LyraButtonSize.sm,
                    onPressed:
                        (_isIngesting ||
                            _isInspectingPath ||
                            _isScanningFolder ||
                            _isPickingFile)
                        ? null
                        : _handleClearStaged,
                    child: const Text('Clear'),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: LyraSpacing.sm),

        if (_hasProbeFlow) ...[
          if (_isProbingBatch) ...[
            const SizedBox(height: LyraSpacing.sm),
            Row(
              children: [
                LyraSpinner(size: 13.0, color: tokens.primary),
                const SizedBox(width: LyraSpacing.xs),
                Text(
                  'Scanning metadata ($_probedCount / $_probeTotal)...',
                  style: LyraTypography.small(
                    tokens,
                  ).copyWith(color: tokens.textMuted),
                ),
              ],
            ),
          ],
          if (_items.isNotEmpty) ...[
            const SizedBox(height: LyraSpacing.sm),
            _buildPreviewTable(tokens),
          ],
        ] else ...[
          // Legacy single-file switch when modal is used without probe callback
          const SizedBox(height: LyraSpacing.xs),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Import Embedded Lyrics',
                      style: LyraTypography.small(tokens).copyWith(
                        fontWeight: FontWeight.w600,
                        color: tokens.text,
                      ),
                    ),
                    const SizedBox(height: 2.0),
                    Text(
                      'Automatically attach lyrics tags found in the audio file.',
                      style: LyraTypography.muted(
                        tokens,
                      ).copyWith(fontSize: 12.0),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: LyraSpacing.md),
              LyraSwitch(
                key: const Key('import_embedded_lyrics_switch'),
                value: _importEmbeddedLyrics,
                onChanged: _isIngesting
                    ? null
                    : (v) => setState(() => _importEmbeddedLyrics = v),
              ),
            ],
          ),
        ],
        if (widget.onImportTrackWithOptions != null) ...[
          const SizedBox(height: LyraSpacing.xs),
          ImportSourceSection(
            sourceTypeController: _sourceTypeController,
            noteController: _sourceNoteController,
            enabled: !_isIngesting,
          ),
          if (_hasAlreadyInCasItems && _hasProvenanceInput)
            Padding(
              padding: const EdgeInsets.only(top: 4.0),
              child: Text(
                'Files already in the CAS pool will skip the entered provenance fields.',
                key: const Key('import_source_cas_skip_hint'),
                style: LyraTypography.small(tokens).copyWith(
                  color: tokens.textMuted,
                  fontSize: 11.0,
                ),
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildPreviewTable(LyraThemeTokens tokens) {
    final screenH = MediaQuery.sizeOf(context).height;
    final listMaxHeight = (screenH * 0.36).clamp(140.0, 300.0);

    return Container(
      key: const Key('import_preview_table'),
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: LyraRadius.mdRadius,
        border: Border.all(color: tokens.border, width: 1.0),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final tableWidth = constraints.maxWidth > _tableMinWidth
              ? constraints.maxWidth
              : _tableMinWidth;
          final extraW = (tableWidth - _tableMinWidth).clamp(0.0, 240.0);
          final titleW = _colTitleW + extraW * 0.45;
          final artistW = _colArtistW + extraW * 0.25;
          final albumW = _colAlbumW + extraW * 0.30;

          final useVirtualizedViewport = _items.length > 5;
          final listView = ListView.separated(
            controller: _verticalScrollController,
            shrinkWrap: !useVirtualizedViewport,
            itemCount: _items.length,
            separatorBuilder: (_, _) => Container(
              height: 1.0,
              color: tokens.border.withValues(alpha: 0.5),
            ),
            itemBuilder: (context, index) => _buildTableRow(
              tokens,
              _items[index],
              index: index,
              titleW: titleW,
              artistW: artistW,
              albumW: albumW,
            ),
          );

          return RawScrollbar(
            controller: _horizontalScrollController,
            thumbVisibility: tableWidth > constraints.maxWidth,
            thumbColor: tokens.textMuted.withValues(alpha: 0.4),
            radius: const Radius.circular(3.0),
            thickness: 6.0,
            child: SingleChildScrollView(
              controller: _horizontalScrollController,
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: tableWidth,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildTableHeader(
                      tokens,
                      titleW: titleW,
                      artistW: artistW,
                      albumW: albumW,
                    ),
                    Container(height: 1.0, color: tokens.border),
                    if (useVirtualizedViewport)
                      SizedBox(height: listMaxHeight, child: listView)
                    else
                      ConstrainedBox(
                        constraints: BoxConstraints(maxHeight: listMaxHeight),
                        child: listView,
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildTableHeader(
    LyraThemeTokens tokens, {
    required double titleW,
    required double artistW,
    required double albumW,
  }) {
    final rowSel = _computeRowSelectAllState();

    Widget buildFieldHeader(
      String label,
      _MetadataField field,
      double width,
      Key checkboxKey, {
      Widget? trailing,
    }) {
      final state = _computeFieldHeaderState(field);
      return SizedBox(
        width: width,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 8.0),
          child: Row(
            children: [
              LyraCheckbox(
                key: checkboxKey,
                value: state.value,
                indeterminate: state.indeterminate,
                enabled: !_isIngesting && state.enabled,
                onChanged: (next) => _toggleFieldColumn(field, next),
              ),
              const SizedBox(width: 6.0),
              Expanded(
                child: Text(
                  label,
                  style: LyraTypography.small(tokens).copyWith(
                    fontWeight: FontWeight.w600,
                    color: tokens.textMuted,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 4.0), trailing],
            ],
          ),
        ),
      );
    }

    final isThumbnailMode =
        _coverPreviewMode == ImportCoverPreviewMode.thumbnail;
    final coverModeToggle = LyraTooltip(
      message: isThumbnailMode
          ? 'Cover preview: Thumbnails (click for Metadata)'
          : 'Cover preview: Metadata (click for Thumbnails)',
      child: MouseRegion(
        cursor: _isIngesting
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        child: GestureDetector(
          key: const Key('import_cover_mode_toggle_btn'),
          behavior: HitTestBehavior.opaque,
          onTap: _isIngesting
              ? null
              : () => _handleCoverPreviewModeChange(
                  isThumbnailMode
                      ? ImportCoverPreviewMode.text
                      : ImportCoverPreviewMode.thumbnail,
                ),
          child: Container(
            width: 22.0,
            height: 22.0,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: isThumbnailMode
                  ? tokens.primary.withValues(alpha: 0.14)
                  : const Color(0x00000000),
              borderRadius: LyraRadius.smRadius,
            ),
            child: Icon(
              LucideIcons.image,
              size: 13.0,
              color: isThumbnailMode ? tokens.primary : tokens.textMuted,
            ),
          ),
        ),
      ),
    );

    return Container(
      color: tokens.secondary.withValues(alpha: 0.6),
      child: Row(
        children: [
          SizedBox(
            width: _colCheckW,
            child: Center(
              child: LyraCheckbox(
                key: const Key('import_header_select_all'),
                value: rowSel.value,
                indeterminate: rowSel.indeterminate,
                enabled: !_isIngesting && rowSel.enabled,
                onChanged: _toggleAllRows,
              ),
            ),
          ),
          buildFieldHeader(
            'Title',
            _MetadataField.title,
            titleW,
            const Key('import_header_title_checkbox'),
          ),
          buildFieldHeader(
            'Artist',
            _MetadataField.artist,
            artistW,
            const Key('import_header_artist_checkbox'),
          ),
          buildFieldHeader(
            'Album',
            _MetadataField.album,
            albumW,
            const Key('import_header_album_checkbox'),
          ),
          buildFieldHeader(
            'Date',
            _MetadataField.date,
            _colDateW,
            const Key('import_header_date_checkbox'),
          ),
          buildFieldHeader(
            'Cover',
            _MetadataField.cover,
            _colCoverW,
            const Key('import_header_cover_checkbox'),
            trailing: coverModeToggle,
          ),
          buildFieldHeader(
            'Lyrics',
            _MetadataField.lyrics,
            _colLyricsW,
            const Key('import_header_lyrics_checkbox'),
          ),
        ],
      ),
    );
  }

  Widget _buildTableRow(
    LyraThemeTokens tokens,
    _StagedImportItem item, {
    required int index,
    required double titleW,
    required double artistW,
    required double albumW,
  }) {
    final rowDisabled = !item.selected || _isIngesting;
    final rowBg = index.isOdd
        ? tokens.secondary.withValues(alpha: 0.18)
        : const Color(0x00000000);

    Widget buildToggleCell({
      required Key cellKey,
      required double width,
      required _MetadataField field,
      required String? text,
      String? fallbackText,
      String? tooltip,
      Widget? trailingIcon,
    }) {
      final hasTag = item.hasField(field);
      final enabled = item.isFieldEnabled(field);
      final canTap =
          hasTag &&
          !rowDisabled &&
          !item.isProbing &&
          item.probeError == null &&
          item.status != _ImportItemStatus.imported;

      Widget content;
      if (item.isProbing) {
        content = Text(
          '...',
          style: LyraTypography.muted(tokens).copyWith(fontSize: 12.0),
        );
      } else if (!hasTag) {
        content = Text(
          fallbackText ?? '—',
          style: LyraTypography.muted(tokens).copyWith(
            fontSize: 12.0,
            fontStyle: fallbackText != null
                ? FontStyle.italic
                : FontStyle.normal,
          ),
          overflow: TextOverflow.ellipsis,
        );
      } else {
        content = Row(
          children: [
            Expanded(
              child: Text(
                text ?? '—',
                style: LyraTypography.small(tokens).copyWith(
                  color: (enabled && item.selected)
                      ? tokens.text
                      : tokens.textMuted.withValues(alpha: 0.65),
                  decoration: enabled
                      ? TextDecoration.none
                      : TextDecoration.lineThrough,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (trailingIcon != null) ...[
              const SizedBox(width: 4.0),
              trailingIcon,
            ],
          ],
        );
      }

      Widget cell = SizedBox(
        width: width,
        child: MouseRegion(
          cursor: canTap ? SystemMouseCursors.click : SystemMouseCursors.basic,
          child: GestureDetector(
            key: cellKey,
            behavior: HitTestBehavior.opaque,
            onTap: canTap
                ? () => setState(() => item.setFieldEnabled(field, !enabled))
                : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 6.0,
                vertical: 8.0,
              ),
              child: content,
            ),
          ),
        ),
      );

      if (tooltip != null && tooltip.isNotEmpty) {
        cell = LyraTooltip(message: tooltip, child: cell);
      }
      return cell;
    }

    Widget buildCoverCell() {
      final probe = item.probe;
      final hasCover = probe != null && probe.hasCoverArt;
      final enabled = item.isFieldEnabled(_MetadataField.cover);
      final canTap =
          hasCover &&
          !rowDisabled &&
          !item.isProbing &&
          item.probeError == null &&
          item.status != _ImportItemStatus.imported;

      Widget inner;
      if (item.isProbing) {
        inner = Text(
          '...',
          style: LyraTypography.muted(tokens).copyWith(fontSize: 12.0),
        );
      } else if (!hasCover) {
        inner = Text(
          '—',
          style: LyraTypography.muted(tokens).copyWith(fontSize: 12.0),
        );
      } else if (_coverPreviewMode == ImportCoverPreviewMode.thumbnail) {
        final thumbBytes = probe.coverThumbnailBytes;
        inner = Opacity(
          opacity: (enabled && item.selected) ? 1.0 : 0.35,
          child: Row(
            children: [
              RepaintBoundary(
                child: ClipRRect(
                  borderRadius: LyraRadius.smRadius,
                  child: Container(
                    width: 36.0,
                    height: 36.0,
                    color: tokens.secondary,
                    child: thumbBytes != null
                        ? Image.memory(
                            thumbBytes,
                            width: 36.0,
                            height: 36.0,
                            cacheWidth: 72,
                            cacheHeight: 72,
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                            errorBuilder: (_, _, _) => Icon(
                              LucideIcons.image,
                              size: 18.0,
                              color: tokens.textMuted,
                            ),
                          )
                        : Icon(
                            LucideIcons.image,
                            size: 18.0,
                            color: tokens.textMuted,
                          ),
                  ),
                ),
              ),
              if (!enabled) ...[
                const SizedBox(width: 4.0),
                Icon(LucideIcons.ban, size: 12.0, color: tokens.textMuted),
              ],
            ],
          ),
        );
      } else {
        inner = Text(
          probe.coverSummaryText,
          style: LyraTypography.small(tokens).copyWith(
            color: (enabled && item.selected)
                ? tokens.text
                : tokens.textMuted.withValues(alpha: 0.65),
            decoration: enabled
                ? TextDecoration.none
                : TextDecoration.lineThrough,
          ),
          overflow: TextOverflow.ellipsis,
        );
      }

      return SizedBox(
        width: _colCoverW,
        child: MouseRegion(
          cursor: canTap ? SystemMouseCursors.click : SystemMouseCursors.basic,
          child: GestureDetector(
            key: Key('import_cell_cover_$index'),
            behavior: HitTestBehavior.opaque,
            onTap: canTap
                ? () => setState(
                    () => item.setFieldEnabled(_MetadataField.cover, !enabled),
                  )
                : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 6.0,
                vertical: 2.0,
              ),
              child: inner,
            ),
          ),
        ),
      );
    }

    Widget leadingStatus;
    if (item.isProbing || item.status == _ImportItemStatus.importing) {
      leadingStatus = LyraSpinner(size: 13.0, color: tokens.primary);
    } else if (item.status == _ImportItemStatus.imported) {
      leadingStatus = Icon(
        LucideIcons.check,
        size: 15.0,
        color: tokens.success,
      );
    } else if (item.status == _ImportItemStatus.failed ||
        item.probeError != null) {
      leadingStatus = LyraTooltip(
        message: item.importError ?? item.probeError ?? 'Failed',
        child: Icon(
          LucideIcons.circleAlert,
          size: 15.0,
          color: tokens.destructive,
        ),
      );
    } else {
      leadingStatus = LyraCheckbox(
        key: Key('import_row_checkbox_$index'),
        value: item.selected,
        enabled: !_isIngesting,
        onChanged: (v) => setState(() => item.selected = v),
      );
    }

    final probe = item.probe;
    final titleTooltip =
        item.probeError ??
        (probe != null && !item.isFieldEnabled(_MetadataField.title)
            ? 'Will use filename: ${item.displayFallbackTitle}'
            : (probe?.alreadyInCas == true
                  ? 'Already in CAS library (unchecked by default)'
                  : null));

    final albumTrailing =
        (probe != null &&
            probe.isAlbumDuplicateOfTitle &&
            item.isFieldEnabled(_MetadataField.album))
        ? Icon(LucideIcons.copy, size: 12.0, color: tokens.textMuted)
        : null;

    final albumTooltip = (probe != null && probe.isAlbumDuplicateOfTitle)
        ? 'Album matches track title — click to skip creating an album'
        : null;

    final lyricsTooltip = (probe != null && probe.embeddedLyrics.isNotEmpty)
        ? '${probe.embeddedLyrics.first.shortLabel} · ${probe.embeddedLyrics.first.lineCount} lines'
              '${probe.embeddedLyrics.first.preview.isNotEmpty ? '\n${probe.embeddedLyrics.first.preview}' : ''}'
        : null;

    return Container(
      key: Key('import_row_$index'),
      color: rowBg,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: _colCheckW,
            child: Center(child: leadingStatus),
          ),
          SizedBox(
            width: titleW,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                buildToggleCell(
                  cellKey: Key('import_cell_title_$index'),
                  width: titleW,
                  field: _MetadataField.title,
                  text: probe?.title,
                  fallbackText: item.displayFallbackTitle,
                  tooltip: titleTooltip,
                ),
                if (probe?.alreadyInCas == true || item.probeError != null)
                  Padding(
                    padding: const EdgeInsets.only(
                      left: 6.0,
                      right: 6.0,
                      bottom: 4.0,
                    ),
                    child: Text(
                      item.probeError != null
                          ? item.probeError!
                          : 'Already in CAS library',
                      style: LyraTypography.muted(tokens).copyWith(
                        fontSize: 10.5,
                        color: item.probeError != null
                            ? tokens.destructive
                            : tokens.textMuted,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
            ),
          ),
          buildToggleCell(
            cellKey: Key('import_cell_artist_$index'),
            width: artistW,
            field: _MetadataField.artist,
            text: probe?.artist,
          ),
          buildToggleCell(
            cellKey: Key('import_cell_album_$index'),
            width: albumW,
            field: _MetadataField.album,
            text: probe?.album,
            tooltip: albumTooltip,
            trailingIcon: albumTrailing,
          ),
          buildToggleCell(
            cellKey: Key('import_cell_date_$index'),
            width: _colDateW,
            field: _MetadataField.date,
            text: probe?.formattedDate,
          ),
          buildCoverCell(),
          buildToggleCell(
            cellKey: Key('import_cell_lyrics_$index'),
            width: _colLyricsW,
            field: _MetadataField.lyrics,
            text: probe?.lyricsSummaryText,
            tooltip: lyricsTooltip,
          ),
        ],
      ),
    );
  }

  Widget _buildMockForm(LyraThemeTokens tokens) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Title input
        Text(
          'Track Title',
          style: LyraTypography.small(
            tokens,
          ).copyWith(fontWeight: FontWeight.bold, color: tokens.textMuted),
        ),
        const SizedBox(height: LyraSpacing.xs),
        LyraInput(
          controller: _titleController,
          placeholder: 'e.g. Hotel California',
        ),

        const SizedBox(height: LyraSpacing.md),

        // Artist and Album Row
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Artist',
                    style: LyraTypography.small(tokens).copyWith(
                      fontWeight: FontWeight.bold,
                      color: tokens.textMuted,
                    ),
                  ),
                  const SizedBox(height: LyraSpacing.xs),
                  LyraInput(
                    controller: _artistController,
                    placeholder: 'e.g. Eagles',
                  ),
                ],
              ),
            ),
            const SizedBox(width: LyraSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Album',
                    style: LyraTypography.small(tokens).copyWith(
                      fontWeight: FontWeight.bold,
                      color: tokens.textMuted,
                    ),
                  ),
                  const SizedBox(height: LyraSpacing.xs),
                  LyraInput(
                    controller: _albumController,
                    placeholder: 'e.g. Hell Freezes Over',
                  ),
                ],
              ),
            ),
          ],
        ),

        const SizedBox(height: LyraSpacing.md),

        // Format & Resolution
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Format',
                    style: LyraTypography.small(tokens).copyWith(
                      fontWeight: FontWeight.bold,
                      color: tokens.textMuted,
                    ),
                  ),
                  const SizedBox(height: LyraSpacing.xs),
                  Wrap(
                    spacing: LyraSpacing.xs,
                    runSpacing: LyraSpacing.xs,
                    children: ['FLAC', 'WAV', 'AAC'].map((fmt) {
                      final isSel = _format == fmt;
                      return LyraButton(
                        variant: isSel
                            ? LyraButtonVariant.primary
                            : LyraButtonVariant.outline,
                        size: LyraButtonSize.sm,
                        onPressed: () => setState(() => _format = fmt),
                        child: Text(fmt),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
            const SizedBox(width: LyraSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Resolution',
                    style: LyraTypography.small(tokens).copyWith(
                      fontWeight: FontWeight.bold,
                      color: tokens.textMuted,
                    ),
                  ),
                  const SizedBox(height: LyraSpacing.xs),
                  Wrap(
                    spacing: LyraSpacing.xs,
                    runSpacing: LyraSpacing.xs,
                    children:
                        [
                          (sr: 96000, bd: 24, label: '24/96'),
                          (sr: 192000, bd: 24, label: '24/192'),
                          (sr: 44100, bd: 16, label: '16/44.1'),
                        ].map((res) {
                          final isSel =
                              _sampleRate == res.sr && _bitDepth == res.bd;
                          return LyraButton(
                            variant: isSel
                                ? LyraButtonVariant.primary
                                : LyraButtonVariant.outline,
                            size: LyraButtonSize.sm,
                            onPressed: () {
                              setState(() {
                                _sampleRate = res.sr;
                                _bitDepth = res.bd;
                              });
                            },
                            child: Text(res.label),
                          );
                        }).toList(),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}
