// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/bridge/lyra_bridge.dart';
import '../../core/models/audio_version_comparison.dart';
import '../../design_system/contracts/lyra_contracts.dart';
import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_button.dart';
import '../../design_system/widgets/lyra_dialog.dart';
import '../../design_system/widgets/lyra_input.dart';
import '../../design_system/widgets/lyra_spinner.dart';
import '../../platform/file_picker.dart';
import '../models/audio.dart';
import '../models/track.dart';
import '../services/music_service.dart';

enum _LinkMode { ingestFile, linkHash }

enum _PendingDiscardAction { none, deleteAsset, deleteAudio }

class _AudioLinkPreview {
  final String pcmHash;
  final Audio audio;
  final List<Track> referencingTracks;
  final int familyVersionCount;
  final double? durationDeltaSeconds;
  final String? blockingReason;

  const _AudioLinkPreview({
    required this.pcmHash,
    required this.audio,
    required this.referencingTracks,
    required this.familyVersionCount,
    required this.durationDeltaSeconds,
    required this.blockingReason,
  });

  bool get canLink => blockingReason == null;
}

/// Dialog for adding an extra physical audio file via `IngestAsset` or linking
/// an existing standalone Audio entity as a derived child of [familyRootPcmHash].
class AudioFamilyLinkDialog extends StatefulWidget {
  final MusicService musicService;
  final String familyRootPcmHash;
  final Set<String> familyPcmHashes;
  final Future<({bool pickerAvailable, String? path})> Function()? pickFile;
  final VoidCallback? onChanged;

  const AudioFamilyLinkDialog({
    super.key,
    required this.musicService,
    required this.familyRootPcmHash,
    required this.familyPcmHashes,
    this.pickFile,
    this.onChanged,
  });

  @override
  State<AudioFamilyLinkDialog> createState() => _AudioFamilyLinkDialogState();
}

class _AudioFamilyLinkDialogState extends State<AudioFamilyLinkDialog> {
  final TextEditingController _filePathController = TextEditingController();
  final TextEditingController _sourceTypeController = TextEditingController();
  final TextEditingController _noteController = TextEditingController();
  final TextEditingController _pcmHashController = TextEditingController();

  _LinkMode _mode = _LinkMode.ingestFile;
  bool _isBusy = false;
  bool _ingestSucceededSamePcm = false;
  String? _error;
  String? _statusMessage;
  IngestAssetResult? _pendingDifferentPcm;
  _AudioLinkPreview? _pendingPreview;
  _AudioLinkPreview? _lookupPreview;
  Audio? _cachedRootAudio;
  bool _loadedRootAudio = false;
  int _lookupSeq = 0;

  @override
  void dispose() {
    _filePathController.dispose();
    _sourceTypeController.dispose();
    _noteController.dispose();
    _pcmHashController.dispose();
    super.dispose();
  }

  String _shortHash(String hash) {
    final trimmed = hash.trim();
    if (trimmed.length <= 16) return trimmed;
    return '${trimmed.substring(0, 10)}…${trimmed.substring(trimmed.length - 6)}';
  }

  String _formatChannels(int channels) {
    if (channels == 1) return 'Mono';
    if (channels == 2) return 'Stereo';
    if (channels > 0) return '$channels ch';
    return 'Unknown ch';
  }

  String _formatContainerSummary(Audio audio) {
    if (audio.assets.isEmpty) return 'No container';
    final labels = <String>{};
    for (final asset in audio.assets) {
      final mime = asset.mimeType.trim().toLowerCase();
      if (mime.contains('flac')) {
        labels.add('FLAC');
      } else if (mime.contains('alac')) {
        labels.add('ALAC');
      } else if (mime.contains('wav') || mime.contains('wave')) {
        labels.add('WAV');
      } else if (mime.contains('aiff')) {
        labels.add('AIFF');
      } else if (mime.contains('mpeg') || mime.contains('mp3')) {
        labels.add('MP3');
      } else if (mime.contains('aac') || mime.contains('mp4')) {
        labels.add('AAC');
      } else if (mime.contains('opus')) {
        labels.add('OPUS');
      } else if (mime.contains('ogg') || mime.contains('vorbis')) {
        labels.add('OGG');
      } else if (mime.contains('dsf') || mime.contains('dsd')) {
        labels.add('DSD');
      } else if (mime.isNotEmpty) {
        final slash = mime.lastIndexOf('/');
        labels.add(
          (slash >= 0 ? mime.substring(slash + 1) : mime).toUpperCase(),
        );
      }
    }
    return labels.isEmpty ? 'Audio' : labels.join(' / ');
  }

  String _formatTrackTitles(List<Track> tracks) {
    final names = tracks
        .map((t) {
          final title = t.title?.trim() ?? '';
          return title.isNotEmpty ? '"$title"' : _shortHash(t.id);
        })
        .take(3)
        .join(', ');
    if (tracks.length > 3) {
      return '$names (+${tracks.length - 3} more)';
    }
    return names;
  }

  Future<Audio?> _getRootAudio() async {
    if (_loadedRootAudio) return _cachedRootAudio;
    _loadedRootAudio = true;
    try {
      _cachedRootAudio = await widget.musicService.getAudioDetails(
        widget.familyRootPcmHash.trim(),
      );
    } catch (_) {
      _cachedRootAudio = null;
    }
    return _cachedRootAudio;
  }

  Future<_AudioLinkPreview?> _inspectCandidate(String targetHash) async {
    final targetAudio = await widget.musicService.getAudioDetails(targetHash);
    if (targetAudio == null) return null;

    final referencingTracks = await widget.musicService.getTracksByPcmHash(
      targetHash,
    );
    final familyVersions = await widget.musicService.getAudioVersions(
      targetHash,
    );
    final rootAudio = await _getRootAudio();

    double? durationDeltaSeconds;
    if (rootAudio != null &&
        rootAudio.durationMs > 0 &&
        targetAudio.durationMs > 0) {
      durationDeltaSeconds =
          (targetAudio.durationMs - rootAudio.durationMs) / 1000.0;
    }

    final rootHash = widget.familyRootPcmHash.trim();
    final existingParent = targetAudio.parentHash.trim();
    String? blockingReason;
    if (existingParent.isNotEmpty && existingParent != rootHash) {
      blockingReason = 'Belongs to another audio family; detach it first.';
    } else if (familyVersions.length > 1) {
      blockingReason =
          'Audio stream already has linked child versions; detach them first.';
    } else if (referencingTracks.isNotEmpty) {
      blockingReason =
          'Referenced by ${_formatTrackTitles(referencingTracks)}. '
          'It is bound to another track and cannot be linked as a derived version.';
    } else if (targetAudio.assets.isEmpty) {
      blockingReason = 'Audio stream has no physical file assets.';
    }

    return _AudioLinkPreview(
      pcmHash: targetHash,
      audio: targetAudio,
      referencingTracks: referencingTracks,
      familyVersionCount: familyVersions.length,
      durationDeltaSeconds: durationDeltaSeconds,
      blockingReason: blockingReason,
    );
  }

  void _resetForAnotherFile() {
    setState(() {
      _filePathController.clear();
      _sourceTypeController.clear();
      _noteController.clear();
      _error = null;
      _statusMessage = null;
      _ingestSucceededSamePcm = false;
      _pendingDifferentPcm = null;
      _pendingPreview = null;
    });
  }

  Future<void> _handleBrowse() async {
    if (_isBusy) return;
    final picker = widget.pickFile ?? pickLocalAudioFileWithStatus;
    final result = await picker();
    if (!mounted) return;
    if (!result.pickerAvailable) {
      setState(() {
        _error = 'No native file picker available. Enter a file path directly.';
      });
      return;
    }
    if (result.path != null && result.path!.trim().isNotEmpty) {
      setState(() {
        _filePathController.text = result.path!.trim();
        _error = null;
        _statusMessage = null;
        _ingestSucceededSamePcm = false;
        _pendingDifferentPcm = null;
        _pendingPreview = null;
      });
    }
  }

  Future<void> _handleIngestFile() async {
    if (_isBusy) return;
    if (_ingestSucceededSamePcm) {
      _resetForAnotherFile();
      return;
    }
    final path = _filePathController.text.trim();
    if (path.isEmpty) {
      setState(() => _error = 'Enter or select an audio file path.');
      return;
    }
    setState(() {
      _isBusy = true;
      _error = null;
      _statusMessage = null;
      _ingestSucceededSamePcm = false;
      _pendingDifferentPcm = null;
      _pendingPreview = null;
    });
    try {
      final result = await widget.musicService.ingestAsset(
        path,
        sourceType: _sourceTypeController.text.trim().isEmpty
            ? null
            : _sourceTypeController.text.trim(),
        note: _noteController.text.trim().isEmpty
            ? null
            : _noteController.text.trim(),
      );
      if (!mounted) return;
      final ingestedPcm = result.pcmHash.trim();
      if (ingestedPcm.isEmpty) {
        setState(() {
          _isBusy = false;
          _error =
              'Ingested asset ${_shortHash(result.fileHash)} did not expose an audio PCM hash.';
        });
        return;
      }
      if (widget.familyPcmHashes.contains(ingestedPcm) ||
          ingestedPcm == widget.familyRootPcmHash.trim()) {
        if (!result.alreadyExisted) {
          widget.onChanged?.call();
        }
        setState(() {
          _isBusy = false;
          _ingestSucceededSamePcm = true;
          _statusMessage = result.alreadyExisted
              ? 'File is already in the library (encoding already present); provenance fields were not re-added.'
              : 'Matching PCM stream detected (${_shortHash(ingestedPcm)}). '
                    'Added physical asset ${_shortHash(result.fileHash)} to the existing encoding list.';
        });
        return;
      }
      _AudioLinkPreview? preview;
      String? inspectWarning;
      try {
        preview = await _inspectCandidate(ingestedPcm);
      } catch (e) {
        inspectWarning = formatBridgeError(e);
      }
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _pendingDifferentPcm = result;
        _pendingPreview = preview;
        _error = inspectWarning;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _error = formatBridgeError(e);
      });
    }
  }

  _PendingDiscardAction _resolveDiscardAction(
    IngestAssetResult pending,
    _AudioLinkPreview? preview,
  ) {
    if (pending.alreadyExisted || preview == null) {
      return _PendingDiscardAction.none;
    }
    final assets = preview.audio.assets;
    if (assets.length > 1) {
      return pending.fileHash.trim().isNotEmpty
          ? _PendingDiscardAction.deleteAsset
          : _PendingDiscardAction.none;
    }
    if (assets.length == 1 &&
        preview.referencingTracks.isEmpty &&
        preview.audio.parentHash.trim().isEmpty &&
        preview.familyVersionCount <= 1 &&
        pending.pcmHash.trim().isNotEmpty) {
      return _PendingDiscardAction.deleteAudio;
    }
    return _PendingDiscardAction.none;
  }

  String _describePendingDifferentPcm(
    IngestAssetResult pending,
    _AudioLinkPreview? preview,
  ) {
    if (pending.alreadyExisted) {
      return 'This file is already in the library '
          '(${_shortHash(pending.fileHash)}) and decodes to '
          '${_shortHash(pending.pcmHash)}, which differs from this version family.';
    }
    switch (_resolveDiscardAction(pending, preview)) {
      case _PendingDiscardAction.deleteAsset:
        return 'This file (${_shortHash(pending.fileHash)}) was added as an extra '
            'container encoding on existing stream ${_shortHash(pending.pcmHash)}, '
            'which differs from this version family. Discarding removes only the '
            'newly added container file asset record.';
      case _PendingDiscardAction.deleteAudio:
        return 'This file was already ingested into CAS as an unlinked stream '
            '(${_shortHash(pending.fileHash)} → ${_shortHash(pending.pcmHash)}). '
            'Choose whether to link it, keep it separate, or discard the new entry.';
      case _PendingDiscardAction.none:
        return 'This file (${_shortHash(pending.fileHash)}) decodes to '
            '${_shortHash(pending.pcmHash)}, which differs from this version family. '
            'Keep it separate or inspect the existing stream before removing anything.';
    }
  }

  Future<void> _handleDiscardPending(IngestAssetResult pending) async {
    if (_isBusy) return;
    final action = _resolveDiscardAction(pending, _pendingPreview);
    if (action == _PendingDiscardAction.none) return;
    setState(() {
      _isBusy = true;
      _error = null;
      _statusMessage = null;
    });
    try {
      final String statusMessage;
      if (action == _PendingDiscardAction.deleteAsset) {
        final fileHash = pending.fileHash.trim();
        await widget.musicService.deleteAsset(fileHash);
        statusMessage =
            'Removed newly added container file asset record '
            '${_shortHash(fileHash)}. The existing audio encoding remains intact; '
            'any remaining unreferenced blob can be cleared via CAS Orphan Prune.';
      } else {
        final pcmHash = pending.pcmHash.trim();
        await widget.musicService.deleteAudio(pcmHash);
        statusMessage =
            'Removed database audio entry ${_shortHash(pcmHash)}. '
            'Any remaining unreferenced blob can be cleared via CAS Orphan Prune.';
      }
      if (!mounted) return;
      widget.onChanged?.call();
      setState(() {
        _isBusy = false;
        _pendingDifferentPcm = null;
        _pendingPreview = null;
        _ingestSucceededSamePcm = false;
        _statusMessage = statusMessage;
      });
    } catch (e) {
      if (!mounted) return;
      final noun = action == _PendingDiscardAction.deleteAsset
          ? 'file asset'
          : 'audio entry';
      setState(() {
        _isBusy = false;
        _error = 'Failed to discard $noun: ${formatBridgeError(e)}';
      });
    }
  }

  Future<void> _handleLookupPcm() async {
    if (_isBusy) return;
    final targetHash = _pcmHashController.text.trim();
    if (targetHash.isEmpty) {
      setState(() => _error = 'Enter a PCM hash to look up.');
      return;
    }
    if (widget.familyPcmHashes.contains(targetHash) ||
        targetHash == widget.familyRootPcmHash.trim()) {
      setState(() {
        _lookupPreview = null;
        _error = 'Already part of this audio family.';
      });
      return;
    }
    final seq = ++_lookupSeq;
    setState(() {
      _isBusy = true;
      _error = null;
      _statusMessage = null;
      _lookupPreview = null;
    });
    try {
      final preview = await _inspectCandidate(targetHash);
      if (!mounted || seq != _lookupSeq) return;
      if (preview == null) {
        setState(() {
          _isBusy = false;
          _error = 'Audio stream not found: ${_shortHash(targetHash)}.';
        });
        return;
      }
      setState(() {
        _isBusy = false;
        _lookupPreview = preview;
      });
    } catch (e) {
      if (!mounted || seq != _lookupSeq) return;
      setState(() {
        _isBusy = false;
        _error = formatBridgeError(e);
      });
    }
  }

  Future<void> _handleLinkPcm(String rawHash) async {
    if (_isBusy) return;
    final targetHash = rawHash.trim();
    if (targetHash.isEmpty) {
      setState(() => _error = 'Enter a PCM hash to link.');
      return;
    }
    setState(() {
      _isBusy = true;
      _error = null;
      _statusMessage = null;
    });
    try {
      await widget.musicService.updateAudioParent(
        targetHash,
        widget.familyRootPcmHash,
      );
      if (!mounted) return;
      widget.onChanged?.call();
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _error = formatBridgeError(e);
      });
    }
  }

  Widget _buildPreviewRow(
    LyraThemeTokens tokens,
    String label,
    String value, {
    bool mono = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(top: 3.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96.0,
            child: Text(
              label,
              style: LyraTypography.small(
                tokens,
              ).copyWith(fontSize: 11.0, color: tokens.textMuted),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style:
                  (mono
                          ? LyraTypography.mono(tokens, fontSize: 11.0)
                          : LyraTypography.small(tokens).copyWith(fontSize: 11.0))
                      .copyWith(color: tokens.text),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPreviewDetails(
    LyraThemeTokens tokens,
    _AudioLinkPreview preview, {
    Key? key,
    bool showOuterCard = true,
  }) {
    final audio = preview.audio;
    final specParts = <String>[_formatContainerSummary(audio)];
    if (audio.bitDepth > 0 && audio.sampleRate > 0) {
      specParts.add(audio.formattedQuality);
    }
    if (audio.channels > 0) {
      specParts.add(_formatChannels(audio.channels));
    }
    final durationText = audio.durationMs > 0 ? audio.formattedDuration : '—';
    final delta = preview.durationDeltaSeconds;
    final hasLargeDelta = delta != null && delta.abs() > 2.0;
    final assetCount = audio.assets.length;
    final parentText = audio.parentHash.trim().isEmpty
        ? 'Standalone root (none)'
        : 'Child of ${_shortHash(audio.parentHash)}';
    final tracksText = preview.referencingTracks.isEmpty
        ? 'None'
        : _formatTrackTitles(preview.referencingTracks);

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildPreviewRow(tokens, 'Stream', _shortHash(preview.pcmHash), mono: true),
        _buildPreviewRow(tokens, 'Format', specParts.join(' · ')),
        _buildPreviewRow(tokens, 'Duration', durationText, mono: true),
        _buildPreviewRow(
          tokens,
          'Assets',
          '$assetCount physical ${assetCount == 1 ? 'file' : 'files'}',
        ),
        _buildPreviewRow(tokens, 'Family', parentText),
        _buildPreviewRow(tokens, 'Tracks', tracksText),
        if (hasLargeDelta) ...[
          const SizedBox(height: LyraSpacing.xs),
          Container(
            key: const Key('audio_family_duration_delta_warning'),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 6.0),
            decoration: BoxDecoration(
              color: tokens.warning.withValues(alpha: 0.12),
              borderRadius: LyraRadius.smRadius,
              border: Border.all(color: tokens.warning.withValues(alpha: 0.4)),
            ),
            child: Text(
              'Duration differs from the family master by '
              '${delta >= 0 ? '+' : ''}${delta.toStringAsFixed(1)}s. '
              'Verify this is an alternate version of the same recording.',
              style: LyraTypography.small(
                tokens,
              ).copyWith(fontSize: 11.0, color: tokens.warning),
            ),
          ),
        ],
        const SizedBox(height: LyraSpacing.xs),
        if (!preview.canLink)
          Container(
            key: const Key('audio_family_lookup_blocked_reason'),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 6.0),
            decoration: BoxDecoration(
              color: tokens.destructive.withValues(alpha: 0.1),
              borderRadius: LyraRadius.smRadius,
              border: Border.all(
                color: tokens.destructive.withValues(alpha: 0.3),
              ),
            ),
            child: Text(
              preview.blockingReason!,
              style: LyraTypography.small(
                tokens,
              ).copyWith(fontSize: 11.0, color: tokens.destructive),
            ),
          )
        else
          Text(
            'parent_hash: none → ${_shortHash(widget.familyRootPcmHash)}',
            key: const Key('audio_family_link_diff_summary'),
            style: LyraTypography.mono(
              tokens,
              fontSize: 11.0,
            ).copyWith(color: tokens.textMuted),
          ),
      ],
    );

    if (!showOuterCard) {
      return KeyedSubtree(key: key, child: content);
    }

    return Container(
      key: key,
      padding: const EdgeInsets.all(LyraSpacing.sm),
      decoration: BoxDecoration(
        color: tokens.secondary,
        borderRadius: LyraRadius.smRadius,
        border: Border.all(color: tokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Stream Preview',
            style: LyraTypography.small(
              tokens,
            ).copyWith(fontWeight: FontWeight.w600, color: tokens.text),
          ),
          const SizedBox(height: 2.0),
          content,
        ],
      ),
    );
  }

  Widget _buildModeToggle(LyraThemeTokens tokens) {
    final toggleDisabled = _isBusy || _pendingDifferentPcm != null;

    Widget segment(_LinkMode mode, String label, Key key) {
      final selected = _mode == mode;
      final baseColor = selected ? tokens.text : tokens.textMuted;
      return Expanded(
        child: GestureDetector(
          key: key,
          behavior: HitTestBehavior.opaque,
          onTap: toggleDisabled
              ? null
              : () => setState(() {
                  _lookupSeq++;
                  _mode = mode;
                  _error = null;
                  _statusMessage = null;
                  _ingestSucceededSamePcm = false;
                  _pendingDifferentPcm = null;
                  _pendingPreview = null;
                  _lookupPreview = null;
                }),
          child: Container(
            height: 28.0,
            padding: const EdgeInsets.symmetric(horizontal: 6.0),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? tokens.card : null,
              borderRadius: LyraRadius.smRadius,
              border: selected ? Border.all(color: tokens.border) : null,
            ),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: LyraTypography.small(tokens).copyWith(
                fontSize: 12.0,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: toggleDisabled && !selected
                    ? baseColor.withValues(alpha: 0.5)
                    : baseColor,
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2.0),
      decoration: BoxDecoration(
        color: tokens.secondary.withValues(alpha: 0.6),
        borderRadius: LyraRadius.smRadius,
      ),
      child: Row(
        children: [
          segment(
            _LinkMode.ingestFile,
            'Add Audio File',
            const Key('audio_family_mode_ingest'),
          ),
          segment(
            _LinkMode.linkHash,
            'Link Existing PCM',
            const Key('audio_family_mode_link'),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildActions(
    IngestAssetResult? pending,
    _AudioLinkPreview? pendingPreview,
    _AudioLinkPreview? lookupPreview,
  ) {
    if (_mode == _LinkMode.ingestFile && pending != null) {
      final discardAction = _resolveDiscardAction(pending, pendingPreview);
      final canDiscard = discardAction != _PendingDiscardAction.none;
      final canConfirmPending = pendingPreview?.canLink ?? false;
      return [
        if (canDiscard)
          LyraButton.outline(
            key: const Key('audio_family_discard_button'),
            size: LyraButtonSize.sm,
            onPressed: _isBusy ? null : () => _handleDiscardPending(pending),
            child: const Text('Discard'),
          ),
        LyraButton.outline(
          key: const Key('audio_family_keep_separate_button'),
          size: LyraButtonSize.sm,
          onPressed: _isBusy ? null : () => Navigator.of(context).pop(false),
          child: const Text('Keep Separate'),
        ),
        LyraButton.primary(
          key: const Key('audio_family_confirm_link_button'),
          size: LyraButtonSize.sm,
          onPressed: (_isBusy || !canConfirmPending)
              ? null
              : () => _handleLinkPcm(pending.pcmHash),
          leading: _isBusy ? const LyraSpinner(size: 14.0) : null,
          child: const Text('Link as Version'),
        ),
      ];
    }

    if (_mode == _LinkMode.ingestFile) {
      return [
        LyraButton.outline(
          size: LyraButtonSize.sm,
          onPressed: _isBusy ? null : () => Navigator.of(context).pop(false),
          child: Text(_statusMessage != null ? 'Done' : 'Cancel'),
        ),
        LyraButton.primary(
          key: const Key('audio_family_ingest_submit'),
          size: LyraButtonSize.sm,
          onPressed: _isBusy ? null : _handleIngestFile,
          leading: _isBusy ? const LyraSpinner(size: 14.0) : null,
          child: Text(_ingestSucceededSamePcm ? 'Add Another' : 'Ingest File'),
        ),
      ];
    }

    return [
      LyraButton.outline(
        size: LyraButtonSize.sm,
        onPressed: _isBusy ? null : () => Navigator.of(context).pop(false),
        child: const Text('Cancel'),
      ),
      if (lookupPreview == null)
        LyraButton.primary(
          key: const Key('audio_family_lookup_button'),
          size: LyraButtonSize.sm,
          onPressed: _isBusy ? null : _handleLookupPcm,
          leading: _isBusy ? const LyraSpinner(size: 14.0) : null,
          child: const Text('Look Up'),
        )
      else
        LyraButton.primary(
          key: const Key('audio_family_link_submit'),
          size: LyraButtonSize.sm,
          onPressed: (_isBusy || !lookupPreview.canLink)
              ? null
              : () => _handleLinkPcm(lookupPreview.pcmHash),
          leading: _isBusy ? const LyraSpinner(size: 14.0) : null,
          child: const Text('Confirm Link'),
        ),
    ];
  }

  static const double _dialogMaxWidth = 520.0;

  Widget _wrapActions(BuildContext context, List<Widget> actions) {
    const maxInnerWidth = _dialogMaxWidth - 48.0;
    final viewportWidth = MediaQuery.maybeSizeOf(context)?.width;
    final maxRowWidth = viewportWidth != null
        ? (viewportWidth - 48.0).clamp(0.0, maxInnerWidth)
        : maxInnerWidth;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxRowWidth),
      child: Wrap(
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: LyraSpacing.sm,
        runSpacing: LyraSpacing.xs,
        children: actions,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final pending = _pendingDifferentPcm;
    final pendingPreview = _pendingPreview;
    final lookupPreview = _lookupPreview;

    return PopScope(
      canPop: !_isBusy,
      child: LyraDialog(
        key: const Key('audio_family_link_dialog'),
        constraints: const BoxConstraints(maxWidth: _dialogMaxWidth),
        onClose: _isBusy ? () {} : null,
        title: Text('Add Encoding or Version', style: LyraTypography.h4(tokens)),
        description: Text(
          'Master PCM: ${_shortHash(widget.familyRootPcmHash)}',
          style: LyraTypography.mono(
            tokens,
            fontSize: 11.5,
          ).copyWith(color: tokens.textMuted),
        ),
        actions: [
          _wrapActions(
            context,
            _buildActions(pending, pendingPreview, lookupPreview),
          ),
        ],
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildModeToggle(tokens),
              const SizedBox(height: LyraSpacing.md),
              if (_mode == _LinkMode.ingestFile) ...[
                Row(
                  children: [
                    Expanded(
                      child: LyraInput(
                        key: const Key('audio_family_file_path_input'),
                        controller: _filePathController,
                        enabled: !_isBusy,
                        placeholder: '/path/to/audio.flac',
                        onChanged: (_) {
                          if (_pendingDifferentPcm != null ||
                              _pendingPreview != null ||
                              _statusMessage != null ||
                              _ingestSucceededSamePcm ||
                              _error != null) {
                            setState(() {
                              _pendingDifferentPcm = null;
                              _pendingPreview = null;
                              _statusMessage = null;
                              _ingestSucceededSamePcm = false;
                              _error = null;
                            });
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: LyraSpacing.xs),
                    LyraButton.outline(
                      key: const Key('audio_family_browse_button'),
                      size: LyraButtonSize.sm,
                      onPressed: _isBusy ? null : _handleBrowse,
                      leading: const Icon(LucideIcons.folderOpen, size: 14.0),
                      child: const Text('Browse'),
                    ),
                  ],
                ),
                const SizedBox(height: LyraSpacing.sm),
                LyraInput(
                  key: const Key('audio_family_source_type_input'),
                  controller: _sourceTypeController,
                  enabled: !_isBusy,
                  placeholder: 'Source type (optional, e.g. cd_rip)',
                ),
                const SizedBox(height: LyraSpacing.xs),
                LyraInput(
                  key: const Key('audio_family_note_input'),
                  controller: _noteController,
                  enabled: !_isBusy,
                  placeholder: 'Provenance note (optional)',
                ),
                if (pending != null) ...[
                  const SizedBox(height: LyraSpacing.md),
                  Container(
                    key: const Key('audio_family_different_pcm_prompt'),
                    padding: const EdgeInsets.all(LyraSpacing.sm),
                    decoration: BoxDecoration(
                      color: tokens.secondary,
                      borderRadius: LyraRadius.smRadius,
                      border: Border.all(color: tokens.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Different PCM stream detected',
                          style: LyraTypography.small(tokens).copyWith(
                            fontWeight: FontWeight.w600,
                            color: tokens.text,
                          ),
                        ),
                        const SizedBox(height: 4.0),
                        Text(
                          _describePendingDifferentPcm(pending, pendingPreview),
                          style: LyraTypography.small(
                            tokens,
                          ).copyWith(color: tokens.textMuted),
                        ),
                        if (pendingPreview != null) ...[
                          const SizedBox(height: LyraSpacing.xs),
                          _buildPreviewDetails(
                            tokens,
                            pendingPreview,
                            key: const Key('audio_family_pending_preview'),
                            showOuterCard: false,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ] else ...[
                LyraInput(
                  key: const Key('audio_family_pcm_hash_input'),
                  controller: _pcmHashController,
                  enabled: !_isBusy,
                  placeholder: 'Existing standalone Audio PCM hash',
                  onSubmitted: (_) => _handleLookupPcm(),
                  onChanged: (_) {
                    _lookupSeq++;
                    if (_lookupPreview != null ||
                        _error != null ||
                        _statusMessage != null) {
                      setState(() {
                        _lookupPreview = null;
                        _error = null;
                        _statusMessage = null;
                      });
                    }
                  },
                ),
                const SizedBox(height: LyraSpacing.xs),
                Text(
                  'Look up a standalone root audio stream to inspect its specs and track references before linking.',
                  style: LyraTypography.small(
                    tokens,
                  ).copyWith(color: tokens.textMuted, fontSize: 11.5),
                ),
                if (lookupPreview != null) ...[
                  const SizedBox(height: LyraSpacing.md),
                  _buildPreviewDetails(
                    tokens,
                    lookupPreview,
                    key: const Key('audio_family_lookup_preview'),
                  ),
                ],
              ],
              if (_statusMessage != null) ...[
                const SizedBox(height: LyraSpacing.sm),
                Container(
                  key: const Key('audio_family_same_pcm_banner'),
                  padding: const EdgeInsets.all(LyraSpacing.sm),
                  decoration: BoxDecoration(
                    color: tokens.secondary,
                    borderRadius: LyraRadius.smRadius,
                    border: Border.all(color: tokens.primary),
                  ),
                  child: Text(
                    _statusMessage!,
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(color: tokens.text),
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: LyraSpacing.sm),
                Container(
                  key: const Key('audio_family_error_banner'),
                  padding: const EdgeInsets.all(LyraSpacing.sm),
                  decoration: BoxDecoration(
                    color: tokens.destructive.withValues(alpha: 0.1),
                    borderRadius: LyraRadius.smRadius,
                    border: Border.all(
                      color: tokens.destructive.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Text(
                    _error!,
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(color: tokens.destructive),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
