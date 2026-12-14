// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/bridge/lyra_bridge.dart';
import '../../core/models/audio_version_comparison.dart';
import '../../design_system/contracts/lyra_contracts.dart';
import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_badge.dart';
import '../../design_system/widgets/lyra_button.dart';
import '../../design_system/widgets/lyra_dialog.dart';
import '../../design_system/widgets/lyra_spinner.dart';
import '../../design_system/widgets/lyra_tooltip.dart';
import '../models/audio.dart';
import '../services/music_service.dart';

/// Dialog displaying ranked quality comparisons from Core `audio.compare_versions`.
class AudioVersionCompareDialog extends StatefulWidget {
  final MusicService musicService;
  final String? trackId;
  final List<Audio> versions;
  final String activePcmHash;
  final Future<void> Function(Audio audio)? onSelectActive;

  const AudioVersionCompareDialog({
    super.key,
    required this.musicService,
    this.trackId,
    required this.versions,
    required this.activePcmHash,
    this.onSelectActive,
  });

  @override
  State<AudioVersionCompareDialog> createState() =>
      _AudioVersionCompareDialogState();
}

class _AudioVersionCompareDialogState extends State<AudioVersionCompareDialog> {
  AudioVersionComparison? _comparison;
  bool _isLoading = true;
  bool _isSwitching = false;
  String? _switchingPcmHash;
  String? _error;
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    _loadComparison();
  }

  Future<void> _loadComparison() async {
    final callId = ++_requestId;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final hashes = widget.versions
          .map((v) => v.pcmHash.trim())
          .where((h) => h.isNotEmpty)
          .toList();
      final result = hashes.isNotEmpty
          ? await widget.musicService.compareAudioVersions(pcmHashes: hashes)
          : await widget.musicService.compareAudioVersions(
              trackId: widget.trackId,
            );
      if (!mounted || callId != _requestId) return;
      setState(() {
        _comparison = result;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted || callId != _requestId) return;
      setState(() {
        _error = formatBridgeError(e);
        _isLoading = false;
      });
    }
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '—';
    const kb = 1024.0;
    const mb = kb * 1024.0;
    const gb = mb * 1024.0;
    if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(2)} GB';
    if (bytes >= mb) return '${(bytes / mb).toStringAsFixed(1)} MB';
    if (bytes >= kb) return '${(bytes / kb).toStringAsFixed(0)} KB';
    return '$bytes B';
  }

  String _shortHash(String hash) {
    if (hash.length <= 12) return hash;
    return '${hash.substring(0, 8)}…${hash.substring(hash.length - 4)}';
  }

  Audio? _findVersion(String pcmHash) {
    for (final v in widget.versions) {
      if (v.pcmHash == pcmHash) return v;
    }
    return null;
  }

  Future<void> _handleUseVersion(Audio audio) async {
    final callback = widget.onSelectActive;
    if (callback == null || _isSwitching || audio.assets.isEmpty) return;
    setState(() {
      _isSwitching = true;
      _switchingPcmHash = audio.pcmHash;
      _error = null;
    });
    try {
      await callback(audio);
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSwitching = false;
        _switchingPcmHash = null;
        _error = formatBridgeError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final comparison = _comparison;

    return PopScope(
      canPop: !_isSwitching,
      child: LyraDialog(
        key: const Key('audio_version_compare_dialog'),
        constraints: const BoxConstraints(maxWidth: 560.0, maxHeight: 520.0),
        onClose: _isSwitching ? () {} : null,
      title: Text('Compare Audio Versions', style: LyraTypography.h4(tokens)),
      description: Text(
        'Ranked by format fidelity, quality score, and file size.',
        style: LyraTypography.muted(tokens),
      ),
      actions: [
        LyraButton.outline(
          size: LyraButtonSize.sm,
          onPressed: _isSwitching ? null : () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
      child: _isLoading
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: LyraSpacing.xl),
              child: Center(child: LyraSpinner(size: 20.0)),
            )
          : _error != null && comparison == null
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _error!,
                  key: const Key('audio_compare_error_text'),
                  style: LyraTypography.small(
                    tokens,
                  ).copyWith(color: tokens.destructive),
                ),
                const SizedBox(height: LyraSpacing.sm),
                LyraButton.outline(
                  size: LyraButtonSize.sm,
                  onPressed: _loadComparison,
                  child: const Text('Retry'),
                ),
              ],
            )
          : SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_error != null) ...[
                    Padding(
                      padding: const EdgeInsets.only(bottom: LyraSpacing.sm),
                      child: Text(
                        _error!,
                        style: LyraTypography.small(
                          tokens,
                        ).copyWith(color: tokens.destructive),
                      ),
                    ),
                  ],
                  if (comparison == null || comparison.versions.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: LyraSpacing.lg,
                      ),
                      child: Text(
                        'No audio versions available to compare.',
                        style: LyraTypography.muted(tokens),
                      ),
                    )
                  else
                    ...comparison.versions.asMap().entries.map((entry) {
                      final rank = entry.key + 1;
                      final item = entry.value;
                      final isRecommended =
                          comparison.recommendedMaster.isNotEmpty &&
                          item.pcmHash == comparison.recommendedMaster;
                      final matchedAudio = _findVersion(item.pcmHash);
                      final isRootMaster =
                          matchedAudio != null &&
                          (matchedAudio.parentHash.isEmpty ||
                              matchedAudio.parentHash == matchedAudio.pcmHash);
                      final isActive = item.pcmHash == widget.activePcmHash;

                      return Container(
                        key: Key('compare_version_row_${item.pcmHash}'),
                        margin: const EdgeInsets.only(bottom: LyraSpacing.xs),
                        padding: const EdgeInsets.all(LyraSpacing.sm),
                        decoration: BoxDecoration(
                          color: isRecommended
                              ? tokens.secondary
                              : tokens.secondary.withValues(alpha: 0.35),
                          borderRadius: LyraRadius.smRadius,
                          border: Border.all(
                            color: isRecommended
                                ? tokens.primary
                                : tokens.border,
                            width: isRecommended ? 1.5 : 1.0,
                          ),
                        ),
                        child: LayoutBuilder(
                          builder: (context, cardConstraints) {
                            final isRowSwitching =
                                _isSwitching &&
                                _switchingPcmHash == item.pcmHash;
                            final rankWidget = SizedBox(
                              width: 24.0,
                              child: Text(
                                '#$rank',
                                style: LyraTypography.mono(
                                  tokens,
                                  fontSize: 11.5,
                                ).copyWith(color: tokens.textMuted),
                              ),
                            );
                            final detailsWidget = Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Wrap(
                                    spacing: 4.0,
                                    runSpacing: 4.0,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        item.format.isNotEmpty
                                            ? item.format
                                            : _shortHash(item.pcmHash),
                                        style: LyraTypography.small(tokens)
                                            .copyWith(
                                              fontWeight: FontWeight.w600,
                                              color: tokens.text,
                                              fontSize: 13.0,
                                            ),
                                      ),
                                      if (isRecommended)
                                        LyraBadge(
                                          key: const Key(
                                            'compare_recommended_badge',
                                          ),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 5.0,
                                            vertical: 1.0,
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                LucideIcons.award,
                                                size: 10.0,
                                                color: tokens.primaryForeground,
                                              ),
                                              const SizedBox(width: 2.0),
                                              Text(
                                                'Recommended',
                                                style:
                                                    LyraTypography.small(
                                                      tokens,
                                                    ).copyWith(
                                                      fontSize: 10.0,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: tokens
                                                          .primaryForeground,
                                                    ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      if (isRootMaster)
                                        LyraBadge.secondary(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 5.0,
                                            vertical: 1.0,
                                          ),
                                          child: Text(
                                            'Master',
                                            style: LyraTypography.small(
                                              tokens,
                                            ).copyWith(fontSize: 10.0),
                                          ),
                                        ),
                                      if (isActive)
                                        LyraBadge.outline(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 5.0,
                                            vertical: 1.0,
                                          ),
                                          child: Text(
                                            'Active',
                                            style: LyraTypography.small(tokens)
                                                .copyWith(
                                                  fontSize: 10.0,
                                                  color: tokens.primary,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                          ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 3.0),
                                  Text(
                                    '${item.isLossless ? 'Lossless' : 'Lossy'} • '
                                    'Score ${item.qualityScore} • '
                                    '${_formatBytes(item.fileSize)} • '
                                    '${_shortHash(item.pcmHash)}'
                                    '${matchedAudio != null && matchedAudio.assets.isEmpty ? ' • No physical audio file available' : ''}',
                                    style: LyraTypography.mono(
                                      tokens,
                                      fontSize: 11.0,
                                    ).copyWith(color: tokens.textMuted),
                                  ),
                                ],
                              ),
                            );
                            final hasPhysicalAsset =
                                matchedAudio != null &&
                                matchedAudio.assets.isNotEmpty;
                            final rawActionButton =
                                (!isActive &&
                                    matchedAudio != null &&
                                    widget.onSelectActive != null)
                                ? LyraButton.outline(
                                    key: Key('compare_use_${item.pcmHash}'),
                                    size: LyraButtonSize.sm,
                                    onPressed:
                                        (_isSwitching || !hasPhysicalAsset)
                                        ? null
                                        : () => _handleUseVersion(matchedAudio),
                                    leading: isRowSwitching
                                        ? const LyraSpinner(size: 12.0)
                                        : null,
                                    child: const Text('Use Version'),
                                  )
                                : null;
                            final actionButton =
                                (rawActionButton != null && !hasPhysicalAsset)
                                ? LyraTooltip(
                                    message: 'No physical audio file available',
                                    child: rawActionButton,
                                  )
                                : rawActionButton;

                            if (actionButton != null &&
                                cardConstraints.maxWidth < 360.0) {
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.center,
                                    children: [rankWidget, detailsWidget],
                                  ),
                                  const SizedBox(height: LyraSpacing.xs),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: actionButton,
                                  ),
                                ],
                              );
                            }

                            return Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                rankWidget,
                                detailsWidget,
                                if (actionButton != null) ...[
                                  const SizedBox(width: LyraSpacing.sm),
                                  actionButton,
                                ],
                              ],
                            );
                          },
                        ),
                      );
                    }),
                ],
              ),
            ),
      ),
    );
  }
}
