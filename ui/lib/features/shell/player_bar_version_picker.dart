// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../core/bridge/lyra_bridge.dart' show formatBridgeError;
import '../../design_system/contracts/lyra_contracts.dart';
import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_button.dart';
import '../../design_system/widgets/lyra_toast.dart';
import '../../design_system/widgets/lyra_tooltip.dart';
import '../models/audio.dart';
import '../models/audio_asset_selector.dart';
import '../models/track.dart';
import '../services/music_service.dart';

/// Compact, quiet player-bar audio version switcher.
///
/// Renders nothing ([SizedBox.shrink]) when the active track has one or zero
/// associated audio versions so single-master playback remains uncluttered.
class PlayerBarVersionPicker extends StatefulWidget {
  final Track? track;
  final MusicService? musicService;
  final void Function(Audio selectedAudio)? onVersionSelected;
  final int reloadRevision;
  final int? knownVersionCount;

  const PlayerBarVersionPicker({
    super.key,
    required this.track,
    required this.musicService,
    this.onVersionSelected,
    this.reloadRevision = 0,
    this.knownVersionCount,
  });

  @override
  State<PlayerBarVersionPicker> createState() => _PlayerBarVersionPickerState();
}

class _PlayerBarVersionPickerState extends State<PlayerBarVersionPicker> {
  static const String _missingAssetReason = 'No physical audio file available';

  late final ShadPopoverController _popoverController;
  late final ValueNotifier<int> _popoverTick;
  List<Audio> _versions = const [];
  int _loadSeq = 0;
  bool _hasFetched = false;
  bool _isLoading = false;
  bool _isSwitching = false;
  String? _loadError;
  bool _pendingHide = false;

  @override
  void initState() {
    super.initState();
    _popoverController = ShadPopoverController();
    _popoverTick = ValueNotifier<int>(0);
    if (widget.knownVersionCount == null) {
      final scheduledSeq = _loadSeq;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && scheduledSeq == _loadSeq) {
          _loadVersions();
        }
      });
    }
  }

  void _schedulePopoverHide() {
    if (_pendingHide || !_popoverController.isOpen) return;
    _pendingHide = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pendingHide = false;
      if (mounted && _popoverController.isOpen) {
        _popoverController.hide();
      }
    });
  }

  @override
  void didUpdateWidget(covariant PlayerBarVersionPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    final trackChanged = oldWidget.track?.id != widget.track?.id;
    final sourceChanged =
        trackChanged ||
        oldWidget.track?.pcmHash != widget.track?.pcmHash ||
        oldWidget.musicService != widget.musicService ||
        oldWidget.reloadRevision != widget.reloadRevision;
    final countChanged =
        oldWidget.knownVersionCount != widget.knownVersionCount;
    if (sourceChanged || countChanged) {
      final shouldHide =
          (trackChanged || (widget.knownVersionCount ?? 2) < 2) &&
          _popoverController.isOpen;
      if (shouldHide) {
        _pendingHide = true;
      }
      if (sourceChanged) {
        _loadSeq++;
        _versions = const [];
        _hasFetched = false;
        _isLoading = false;
        _loadError = null;
      }
      final shouldLoad =
          widget.knownVersionCount == null ||
          (!_pendingHide &&
              _popoverController.isOpen &&
              (widget.knownVersionCount ?? 0) >= 2);
      final scheduledSeq = _loadSeq;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_pendingHide) {
          _pendingHide = false;
          if (_popoverController.isOpen) {
            _popoverController.hide();
          }
        }
        if (scheduledSeq != _loadSeq) return;
        _popoverTick.value++;
        if (shouldLoad) {
          _loadVersions();
        }
      });
    }
  }

  @override
  void dispose() {
    _loadSeq++;
    _pendingHide = false;
    _popoverController.dispose();
    _popoverTick.dispose();
    super.dispose();
  }

  void _togglePopover() {
    if (_isSwitching) return;
    final willOpen = !_popoverController.isOpen;
    _popoverController.toggle();
    if (willOpen && _versions.isEmpty && !_isLoading) {
      _loadVersions();
    }
  }

  Future<void> _loadVersions() async {
    final track = widget.track;
    final service = widget.musicService;
    final pcmHash = track?.pcmHash.trim() ?? '';
    final seq = ++_loadSeq;

    if (track == null ||
        service == null ||
        pcmHash.isEmpty ||
        (widget.knownVersionCount != null && widget.knownVersionCount! < 2)) {
      if (mounted && _popoverController.isOpen) {
        _popoverController.hide();
      }
      if ((_versions.isNotEmpty || _isLoading || _hasFetched) && mounted) {
        setState(() {
          _versions = const [];
          _hasFetched = false;
          _isLoading = false;
          _isSwitching = false;
        });
        _popoverTick.value++;
      }
      return;
    }

    if (mounted) {
      setState(() {
        _isLoading = true;
        _loadError = null;
      });
      _popoverTick.value++;
    }

    try {
      final fetched = await service.getAudioVersions(pcmHash);
      if (!mounted || seq != _loadSeq) return;
      final sorted = List<Audio>.from(fetched)
        ..sort((a, b) {
          final aRoot = a.parentHash.trim().isEmpty ? 0 : 1;
          final bRoot = b.parentHash.trim().isEmpty ? 0 : 1;
          if (aRoot != bRoot) return aRoot.compareTo(bRoot);
          final scoreCmp = b.qualityScore.compareTo(a.qualityScore);
          if (scoreCmp != 0) return scoreCmp;
          return a.pcmHash.compareTo(b.pcmHash);
        });
      if (sorted.length < 2 && _popoverController.isOpen) {
        _popoverController.hide();
      }
      setState(() {
        _versions = sorted;
        _hasFetched = true;
        _isLoading = false;
      });
      _popoverTick.value++;
    } catch (_) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _versions = const [];
        _isLoading = false;
        _loadError = 'Could not load audio versions.';
      });
      _popoverTick.value++;
    }
  }

  Future<void> _selectVersion(Audio targetAudio) async {
    final track = widget.track;
    final service = widget.musicService;
    if (_isSwitching || track == null || service == null) return;
    if (targetAudio.assets.isEmpty) return;
    if (targetAudio.pcmHash == track.pcmHash) {
      _popoverController.hide();
      return;
    }

    final trackId = track.id;
    setState(() => _isSwitching = true);
    _popoverTick.value++;
    try {
      await service.switchTrackAudio(trackId, targetAudio.pcmHash);
      if (!mounted || widget.track?.id != trackId) return;
      _popoverController.hide();
      widget.onVersionSelected?.call(targetAudio);
    } catch (error) {
      if (mounted) {
        final detail = formatBridgeError(error).trim();
        LyraToaster.show(
          context,
          title: 'Failed to switch audio version',
          message: detail.isNotEmpty
              ? detail
              : 'Could not switch audio version.',
          variant: LyraToastVariant.destructive,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSwitching = false);
        _popoverTick.value++;
      }
    }
  }

  String _compactLabel(Audio audio) {
    final fmt = deriveAudioShortFormat(audio);
    final hasSpec = audio.bitDepth > 0 && audio.sampleRate > 0;
    if (fmt != null && hasSpec) return '$fmt ${audio.formattedQuality}';
    if (hasSpec) return audio.formattedQuality;
    if (fmt != null) return fmt;
    return audio.shortPcmHash;
  }

  Widget _buildPopoverContent(LyraThemeTokens popoverTokens) {
    final liveTrack = widget.track;
    final liveKnown = widget.knownVersionCount;
    final countLabel = _hasFetched
        ? _versions.length
        : (liveKnown ?? _versions.length);

    return Container(
      width: 312.0,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: popoverTokens.card,
        borderRadius: BorderRadius.circular(16.0),
        border: Border.all(color: popoverTokens.border, width: 1.0),
        boxShadow: const [
          BoxShadow(
            color: Color(0x40000000),
            blurRadius: 24.0,
            offset: Offset(0, 10),
          ),
          BoxShadow(
            color: Color(0x1A000000),
            blurRadius: 8.0,
            offset: Offset(0, 2),
          ),
        ],
      ),
      padding: const EdgeInsets.symmetric(vertical: 10.0, horizontal: 8.0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 10.0,
              vertical: 6.0,
            ),
            child: Row(
              children: [
                Icon(
                  LucideIcons.layers,
                  size: 16.0,
                  color: popoverTokens.textMuted,
                ),
                const SizedBox(width: 8.0),
                Expanded(
                  child: Text(
                    'Audio Versions ($countLabel)',
                    style: LyraTypography.p(popoverTokens).copyWith(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: popoverTokens.text,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          Container(
            height: 1.0,
            color: popoverTokens.border,
            margin: const EdgeInsets.only(top: 4.0, bottom: 6.0),
          ),
          if (_isLoading && _versions.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(
                vertical: 16.0,
                horizontal: 10.0,
              ),
              child: Text(
                'Loading versions...',
                style: LyraTypography.muted(
                  popoverTokens,
                ).copyWith(fontSize: 12.5),
              ),
            )
          else if (_loadError != null && _versions.isEmpty)
            Padding(
              padding: const EdgeInsets.all(10.0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _loadError!,
                    style: LyraTypography.small(popoverTokens).copyWith(
                      color: popoverTokens.destructive,
                      fontSize: 12.0,
                    ),
                  ),
                  const SizedBox(height: LyraSpacing.xs),
                  LyraButton.ghost(
                    size: LyraButtonSize.sm,
                    onPressed: _loadVersions,
                    child: const Text('Retry'),
                  ),
                ],
              ),
            )
          else if (_versions.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(
                vertical: 16.0,
                horizontal: 10.0,
              ),
              child: Text(
                'No alternate versions available.',
                style: LyraTypography.muted(
                  popoverTokens,
                ).copyWith(fontSize: 12.5),
              ),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280.0),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final version in _versions)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4.0),
                        child: _VersionOptionRow(
                          key: Key(
                            'player_bar_version_option_${version.pcmHash}',
                          ),
                          label: _compactLabel(version),
                          subtitle: version.assets.isEmpty
                              ? _missingAssetReason
                              : (version.parentHash.trim().isEmpty
                                    ? 'Master • ${version.formattedDuration}'
                                    : '${version.shortPcmHash} • ${version.formattedDuration}'),
                          isActive:
                              version.pcmHash == (liveTrack?.pcmHash ?? ''),
                          enabled: !_isSwitching && version.assets.isNotEmpty,
                          disabledReason: version.assets.isEmpty
                              ? _missingAssetReason
                              : null,
                          tokens: popoverTokens,
                          onTap: () => _selectVersion(version),
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final track = widget.track;
    final effectiveCount = _hasFetched
        ? _versions.length
        : (widget.knownVersionCount ?? _versions.length);
    if (track == null || widget.musicService == null || effectiveCount < 2) {
      if (_popoverController.isOpen) {
        _schedulePopoverHide();
      }
      return const SizedBox.shrink();
    }
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final activeAudio = _versions
        .where((v) => v.pcmHash == track.pcmHash)
        .firstOrNull;
    final rawFormat = track.format?.trim() ?? '';
    final fallbackFormat = rawFormat.isNotEmpty
        ? rawFormat.toUpperCase()
        : '${effectiveCount}v';
    final buttonLabel = activeAudio != null
        ? (deriveAudioShortFormat(activeAudio) ??
              (activeAudio.bitDepth > 0 && activeAudio.sampleRate > 0
                  ? activeAudio.formattedQuality
                  : '${effectiveCount}v'))
        : fallbackFormat;

    return Padding(
      padding: const EdgeInsets.only(right: LyraSpacing.xs),
      child: ShadPopover(
        controller: _popoverController,
        closeOnTapOutside: true,
        padding: EdgeInsets.zero,
        shadows: const [],
        decoration: const ShadDecoration(
          canMerge: false,
          border: ShadBorder.none,
          focusedBorder: ShadBorder.none,
          errorBorder: ShadBorder.none,
          secondaryBorder: ShadBorder.none,
          secondaryFocusedBorder: ShadBorder.none,
          secondaryErrorBorder: ShadBorder.none,
          disableSecondaryBorder: true,
        ),
        anchor: const ShadAnchorAuto(
          offset: Offset(-8.0, -12.0),
          followerAnchor: Alignment.bottomLeft,
          targetAnchor: Alignment.topRight,
        ),
        popover: (popoverContext) {
          return ValueListenableBuilder<int>(
            valueListenable: _popoverTick,
            builder: (innerContext, _, _) {
              final popoverTokens =
                  LyraDesignSystemScope.maybeOf(innerContext)?.tokens ??
                  LyraDesignSystemScope.maybeOf(popoverContext)?.tokens ??
                  tokens;
              return _buildPopoverContent(popoverTokens);
            },
          );
        },
        child: LyraTooltip(
          message: 'Switch audio version ($effectiveCount available)',
          child: LyraButton.ghost(
            key: const Key('player_bar_version_picker'),
            size: LyraButtonSize.sm,
            height: 28.0,
            padding: const EdgeInsets.symmetric(horizontal: LyraSpacing.xs),
            onPressed: _isSwitching ? null : _togglePopover,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(LucideIcons.layers, size: 14.0, color: tokens.textMuted),
                const SizedBox(width: 4.0),
                Text(
                  buttonLabel,
                  style: LyraTypography.small(tokens).copyWith(
                    fontSize: 11.0,
                    fontWeight: FontWeight.w500,
                    color: tokens.text,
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

class _VersionOptionRow extends StatefulWidget {
  final String label;
  final String subtitle;
  final bool isActive;
  final bool enabled;
  final String? disabledReason;
  final LyraThemeTokens tokens;
  final VoidCallback onTap;

  const _VersionOptionRow({
    super.key,
    required this.label,
    required this.subtitle,
    required this.isActive,
    required this.enabled,
    this.disabledReason,
    required this.tokens,
    required this.onTap,
  });

  @override
  State<_VersionOptionRow> createState() => _VersionOptionRowState();
}

class _VersionOptionRowState extends State<_VersionOptionRow> {
  bool _isHovered = false;

  @override
  void didUpdateWidget(covariant _VersionOptionRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && _isHovered) {
      _isHovered = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final row = MouseRegion(
      cursor: widget.enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) {
        if (widget.enabled && !_isHovered) {
          setState(() => _isHovered = true);
        }
      },
      onExit: (_) {
        if (_isHovered) {
          setState(() => _isHovered = false);
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? widget.onTap : null,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 8.0),
          decoration: BoxDecoration(
            color: (widget.enabled && _isHovered)
                ? tokens.secondary
                : (widget.isActive
                      ? tokens.secondary.withValues(alpha: 0.6)
                      : tokens.itemHoverTransparent),
            borderRadius: BorderRadius.circular(10.0),
          ),
          child: Opacity(
            opacity: (widget.enabled || widget.isActive) ? 1.0 : 0.5,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.label,
                        style: LyraTypography.p(tokens).copyWith(
                          fontSize: 13.0,
                          color: tokens.text,
                          fontWeight: widget.isActive
                              ? FontWeight.w600
                              : FontWeight.w500,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        widget.subtitle,
                        style: LyraTypography.small(tokens).copyWith(
                          color: tokens.textMuted,
                          fontSize: 11.0,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (widget.isActive)
                  Icon(LucideIcons.check, size: 14.0, color: tokens.primary),
              ],
            ),
          ),
        ),
      ),
    );

    if (!widget.enabled && widget.disabledReason != null) {
      return LyraTooltip(message: widget.disabledReason!, child: row);
    }
    return row;
  }
}
