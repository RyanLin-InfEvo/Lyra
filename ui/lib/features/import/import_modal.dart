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

import 'import_browse_control.dart';
import 'import_mock_form.dart';
import 'import_preview_table.dart';
import 'import_source_section.dart';
import 'import_staged_item.dart';

/// Modal dialog for probing, previewing, and importing audio files into CAS storage.
typedef LyraImportModal = ImportAudioModal;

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

  String _format = 'FLAC';
  int _sampleRate = 96000;
  int _bitDepth = 24;
  bool _importEmbeddedLyrics = true;

  bool _includeSubfolders = false;
  late ImportCoverPreviewMode _coverPreviewMode;
  String? _lastScannedDirectory;

  final List<StagedImportItem> _items = [];
  int _probeEpoch = 0;
  bool _probeLoopRunning = false;
  StagedImportItem? _activeBackfillItem;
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

  bool _itemNeedsThumbnailBackfill(StagedImportItem item) =>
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
    final newlyAdded = <StagedImportItem>[];
    for (final raw in paths) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty || !existingPaths.add(trimmed)) continue;
      final item = StagedImportItem(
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

  void _toggleFieldColumn(ImportMetadataField field, bool nextValue) {
    if (_isIngesting) return;
    setState(() {
      for (final item in _items) {
        if (item.status != ImportItemStatus.imported &&
            item.selected &&
            item.hasField(field)) {
          item.setFieldEnabled(field, nextValue);
        }
      }
    });
  }

  void _toggleAllRows(bool nextValue) {
    if (_isIngesting) return;
    setState(() {
      for (final item in _items) {
        if (!item.isProbing &&
            item.probeError == null &&
            item.status != ImportItemStatus.imported) {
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
                    (item.status == ImportItemStatus.failed ||
                        item.status == ImportItemStatus.canceled) &&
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
        item.status = ImportItemStatus.pending;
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
            item.status = ImportItemStatus.canceled;
            canceledCount++;
            _importCompleted++;
          });
          continue;
        }

        setState(() {
          item.status = ImportItemStatus.importing;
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
            item.status = ImportItemStatus.imported;
            item.importedTrack = track;
            item.importError = null;
            importedCount++;
            _importCompleted++;
          });
        } catch (e) {
          if (!mounted) break;
          setState(() {
            item.status = ImportItemStatus.failed;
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
        .where((i) => i.status == ImportItemStatus.pending && i.canImport)
        .length;
    final retryableCount = _items
        .where(
          (i) =>
              (i.status == ImportItemStatus.failed ||
                  i.status == ImportItemStatus.canceled) &&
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
                    ImportMockForm(
                      titleController: _titleController,
                      artistController: _artistController,
                      albumController: _albumController,
                      format: _format,
                      sampleRate: _sampleRate,
                      bitDepth: _bitDepth,
                      onFormatChanged: (fmt) => setState(() => _format = fmt),
                      onResolutionChanged: (sr, bd) {
                        setState(() {
                          _sampleRate = sr;
                          _bitDepth = bd;
                        });
                      },
                    )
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
                ImportBrowseControl(
                  menuController: _browseMenuController,
                  hasProbeFlow: _hasProbeFlow,
                  disabled:
                      _isIngesting ||
                      _isPickingFile ||
                      _isScanningFolder ||
                      _isInspectingPath,
                  isPickingFile: _isPickingFile,
                  isScanningFolder: _isScanningFolder,
                  onPickFiles: _handlePickFiles,
                  onPickFolder: _handlePickFolder,
                ),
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
            ImportPreviewTable(
              items: _items,
              isIngesting: _isIngesting,
              coverPreviewMode: _coverPreviewMode,
              verticalScrollController: _verticalScrollController,
              horizontalScrollController: _horizontalScrollController,
              onToggleAllRows: _toggleAllRows,
              onToggleFieldColumn: _toggleFieldColumn,
              onCoverPreviewModeChanged: _handleCoverPreviewModeChange,
              onRowSelectedChanged: (item, v) =>
                  setState(() => item.selected = v),
              onCellFieldToggled: (item, field, enabled) =>
                  setState(() => item.setFieldEnabled(field, enabled)),
            ),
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
                style: LyraTypography.small(
                  tokens,
                ).copyWith(color: tokens.textMuted, fontSize: 11.0),
              ),
            ),
        ],
      ],
    );
  }
}
