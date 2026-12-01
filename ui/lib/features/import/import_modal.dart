// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/bridge/lyra_bridge.dart';
import '../../design_system/contracts/lyra_contracts.dart';
import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_button.dart';
import '../../design_system/widgets/lyra_dialog.dart';
import '../../design_system/widgets/lyra_input.dart';
import '../../design_system/widgets/lyra_spinner.dart';
import '../../design_system/widgets/lyra_switch.dart';
import '../../platform/file_picker.dart';
import '../models/track.dart';

/// Modal dialog for importing and hashing audio files into CAS storage.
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

  /// Real Core import callback taking a local filesystem [sourcePath].
  final Future<Track> Function({
    required String sourcePath,
    bool importEmbeddedLyrics,
  })?
  onImportFile;

  /// Optional override for mock mode detection (defaults to [LyraBridge.instance.isMockMode]).
  final bool? isMockMode;

  /// Optional platform file picker override for desktop mode & testing.
  final Future<String?> Function()? onPickFile;

  /// Optional detailed file picker override reporting picker availability (for testing).
  final Future<({bool pickerAvailable, String? path})> Function()?
  onPickFileWithStatus;

  final VoidCallback onClose;

  const ImportAudioModal({
    super.key,
    this.onImport,
    this.onImportFile,
    this.isMockMode,
    this.onPickFile,
    this.onPickFileWithStatus,
    required this.onClose,
  });

  @override
  State<ImportAudioModal> createState() => _ImportAudioModalState();
}

class _ImportAudioModalState extends State<ImportAudioModal> {
  late final TextEditingController _sourcePathController;
  late final TextEditingController _titleController;
  late final TextEditingController _artistController;
  late final TextEditingController _albumController;

  String _format = 'FLAC';
  int _sampleRate = 96000;
  int _bitDepth = 24;
  bool _importEmbeddedLyrics = true;

  bool _isIngesting = false;
  bool _isPickingFile = false;
  bool _isVerified = false;
  String _statusMessage = '';
  String? _errorMessage;

  bool get _isMockMode => widget.isMockMode ?? LyraBridge.instance.isMockMode;

  @override
  void initState() {
    super.initState();
    _sourcePathController = TextEditingController();
    _titleController = TextEditingController(text: 'Clair de Lune');
    _artistController = TextEditingController(text: 'Claude Debussy');
    _albumController = TextEditingController(text: 'Suite Bergamasque');
  }

  @override
  void dispose() {
    _sourcePathController.dispose();
    _titleController.dispose();
    _artistController.dispose();
    _albumController.dispose();
    super.dispose();
  }

  Future<void> _handlePickFile() async {
    if (_isPickingFile || _isIngesting) return;
    setState(() {
      _isPickingFile = true;
      _errorMessage = null;
    });
    try {
      String? selected;
      bool pickerAvailable = true;
      if (widget.onPickFile != null) {
        selected = await widget.onPickFile!();
      } else {
        final picker =
            widget.onPickFileWithStatus ?? pickLocalAudioFileWithStatus;
        final result = await picker();
        selected = result.path;
        pickerAvailable = result.pickerAvailable;
      }
      if (!mounted) return;
      if (selected != null && selected.trim().isNotEmpty) {
        _sourcePathController.text = selected.trim();
      } else if (!pickerAvailable) {
        setState(() {
          _errorMessage =
              'No native file dialog available. Enter or paste a local file path directly.';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isPickingFile = false;
        });
      }
    }
  }

  Future<void> _handleRealImport() async {
    final sourcePath = _sourcePathController.text.trim();
    if (sourcePath.isEmpty) {
      setState(() {
        _errorMessage = 'Please select or enter a local audio file path.';
      });
      return;
    }

    final importFn = widget.onImportFile;
    if (importFn == null) {
      setState(() {
        _errorMessage = 'File import handler is not configured.';
      });
      return;
    }

    setState(() {
      _isIngesting = true;
      _isVerified = false;
      _errorMessage = null;
      _statusMessage = 'Importing and verifying audio in CAS...';
    });

    try {
      final imported = await importFn(
        sourcePath: sourcePath,
        importEmbeddedLyrics: _importEmbeddedLyrics,
      );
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
        _errorMessage = e.toString().replaceFirst('Exception: ', '');
      });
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
        _errorMessage = e.toString().replaceFirst('Exception: ', '');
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

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520.0),
        child: LyraDialog(
          onClose: widget.onClose,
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
              Text(
                'Import Audio to CAS Pool',
                style: LyraTypography.h3(tokens),
              ),
            ],
          ),
          description: Text(
            isMock
                ? 'Ingest raw bitstream into Content Addressable Storage with cryptographic SHA-256 validation.'
                : 'Select a local audio file to decode, hash, and register into the Lyra CAS library.',
            style: LyraTypography.muted(tokens),
          ),
          actions: [
            LyraButton.ghost(
              size: LyraButtonSize.sm,
              onPressed: _isIngesting ? null : widget.onClose,
              child: const Text('Cancel'),
            ),
            LyraButton(
              key: const Key('import_submit_button'),
              size: LyraButtonSize.sm,
              onPressed: _isIngesting ? null : _handleIngest,
              leading: _isIngesting
                  ? const LyraSpinner(size: 14.0)
                  : const Icon(LucideIcons.check, size: 14.0),
              child: Text(
                _isIngesting
                    ? 'Importing...'
                    : (isMock ? 'Ingest & Verify' : 'Import Track'),
              ),
            ),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: LyraSpacing.md),
              if (isMock)
                _buildMockForm(tokens)
              else
                _buildRealFileForm(tokens),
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
              if (_statusMessage.isNotEmpty) ...[
                const SizedBox(height: LyraSpacing.md),
                Container(
                  key: const Key('import_status_banner'),
                  padding: const EdgeInsets.all(LyraSpacing.md),
                  decoration: BoxDecoration(
                    color: tokens.secondary,
                    borderRadius: LyraRadius.mdRadius,
                    border: Border.all(color: tokens.border, width: 1.0),
                  ),
                  child: Row(
                    children: [
                      _isVerified
                          ? Icon(
                              LucideIcons.shieldCheck,
                              size: 18.0,
                              color: tokens.success,
                            )
                          : LyraSpinner(size: 18.0, color: tokens.primary),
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
                ),
              ],
            ],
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
          'Audio File Path',
          style: LyraTypography.small(
            tokens,
          ).copyWith(fontWeight: FontWeight.bold, color: tokens.textMuted),
        ),
        const SizedBox(height: LyraSpacing.xs),
        Row(
          children: [
            Expanded(
              child: LyraInput(
                key: const Key('import_source_path_input'),
                controller: _sourcePathController,
                placeholder: '/path/to/recording.flac',
                enabled: !_isIngesting,
                onChanged: (_) {
                  if (_errorMessage != null) {
                    setState(() => _errorMessage = null);
                  }
                },
              ),
            ),
            const SizedBox(width: LyraSpacing.sm),
            LyraButton.outline(
              key: const Key('import_browse_button'),
              size: LyraButtonSize.sm,
              onPressed: (_isIngesting || _isPickingFile)
                  ? null
                  : _handlePickFile,
              leading: _isPickingFile
                  ? const LyraSpinner(size: 14.0)
                  : const Icon(LucideIcons.folderOpen, size: 14.0),
              child: const Text('Browse'),
            ),
          ],
        ),
        const SizedBox(height: LyraSpacing.md),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Import Embedded Lyrics',
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(fontWeight: FontWeight.w600, color: tokens.text),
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
