// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart' show Colors;
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_copy_button.dart';
import '../models/audio.dart';
import '../models/audio_asset_selector.dart';

String formatInspectorSourceType(String sourceType) {
  final normalized = sourceType.trim();
  switch (normalized.toLowerCase().replaceAll('-', '_')) {
    case 'cd_rip':
      return 'CD-Rip';
    case 'studio_master':
      return 'Studio Master';
    case 'vinyl_rip':
      return 'Vinyl Rip';
    case 'digital_download':
      return 'Digital Download';
    case 'web_dl':
      return 'Web DL';
    case 'tape_transfer':
    case 'tape':
      return 'Master Tape';
    case 'streaming':
      return 'Stream Capture';
    default:
      if (normalized.isEmpty) return '—';
      return normalized
          .replaceAll('_', ' ')
          .split(' ')
          .map(
            (w) => w.isNotEmpty ? '${w[0].toUpperCase()}${w.substring(1)}' : '',
          )
          .join(' ');
  }
}

String formatInspectorChannels(int channels) {
  switch (channels) {
    case 1:
      return '1.0 Mono';
    case 2:
      return '2.0 Stereo';
    case 6:
      return '5.1 Surround';
    case 8:
      return '7.1 Surround';
    default:
      return channels > 0 ? '$channels Channels' : '—';
  }
}

String formatInspectorSampleRate(int sampleRate) {
  if (sampleRate <= 0) return '—';
  final khz = (sampleRate / 1000).toStringAsFixed(
    sampleRate % 1000 == 0 ? 0 : 1,
  );
  return '$khz kHz';
}

String formatInspectorBitDepth(int bitDepth) {
  if (bitDepth <= 0) return '—';
  if (bitDepth == 32) return '32-bit Float';
  return '$bitDepth-bit PCM';
}

String formatInspectorAudioContainer(
  Audio v, {
  String? preferredFileHash,
  String? fallbackTrackFormat,
}) {
  return describeAudioContainer(
    v,
    preferredFileHash: preferredFileHash,
    fallbackTrackFormat: fallbackTrackFormat,
  );
}

String formatInspectorVersionLabel(
  Audio v, {
  String? preferredFileHash,
  String? fallbackTrackFormat,
}) {
  final container = formatInspectorAudioContainer(
    v,
    preferredFileHash: preferredFileHash,
    fallbackTrackFormat: fallbackTrackFormat,
  );
  if (v.bitDepth > 0 && v.sampleRate > 0) {
    return '$container · ${v.formattedQuality}';
  }
  return container;
}

class InspectorSectionDivider extends StatelessWidget {
  final LyraThemeTokens tokens;

  const InspectorSectionDivider({super.key, required this.tokens});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 1.0,
      margin: const EdgeInsets.symmetric(vertical: LyraSpacing.lg),
      color: tokens.border,
    );
  }
}

class InspectorSectionHeader extends StatelessWidget {
  final IconData icon;
  final String title;
  final Widget? trailing;
  final LyraThemeTokens tokens;

  const InspectorSectionHeader({
    super.key,
    required this.icon,
    required this.title,
    this.trailing,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: LyraSpacing.sm),
      child: Row(
        children: [
          Icon(icon, size: 15.0, color: tokens.primary),
          const SizedBox(width: LyraSpacing.xs),
          Expanded(
            child: Text(
              title,
              style: LyraTypography.small(tokens).copyWith(
                fontWeight: FontWeight.bold,
                color: tokens.textMuted,
                fontSize: 13.0,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

class InspectorPropertyRow extends StatelessWidget {
  final String label;
  final String value;
  final String? subtitle;
  final Color? valueColor;
  final bool isMono;
  final Widget? customValue;
  final LyraThemeTokens tokens;

  const InspectorPropertyRow({
    super.key,
    required this.label,
    required this.value,
    this.subtitle,
    this.valueColor,
    this.isMono = false,
    this.customValue,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3.0),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final labelWidth = constraints.maxWidth < 280 ? 95.0 : 135.0;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: labelWidth,
                child: Text(
                  label,
                  style: LyraTypography.small(tokens).copyWith(
                    fontSize: 12.0,
                    fontWeight: FontWeight.bold,
                    color: tokens.textMuted,
                  ),
                ),
              ),
              const SizedBox(width: LyraSpacing.xs),
              Expanded(
                child:
                    customValue ??
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          value,
                          style:
                              (isMono
                                      ? LyraTypography.mono(
                                          tokens,
                                          fontSize: 12.0,
                                        )
                                      : LyraTypography.p(tokens).copyWith(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                        ))
                                  .copyWith(color: valueColor ?? tokens.text),
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (subtitle != null && subtitle!.isNotEmpty) ...[
                          const SizedBox(height: 1.0),
                          Text(
                            subtitle!,
                            style: LyraTypography.muted(
                              tokens,
                            ).copyWith(fontSize: 11.0),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class InspectorHashBox extends StatelessWidget {
  final String label;
  final String hash;
  final String fieldId;
  final LyraThemeTokens tokens;

  const InspectorHashBox({
    super.key,
    required this.label,
    required this.hash,
    required this.fieldId,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: LyraTypography.small(tokens).copyWith(
            fontWeight: FontWeight.bold,
            color: tokens.textMuted,
            fontSize: 12.0,
          ),
        ),
        const SizedBox(height: 4.0),
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: LyraSpacing.sm,
            vertical: LyraSpacing.xs,
          ),
          decoration: BoxDecoration(
            color: tokens.secondary.withValues(alpha: 0.5),
            borderRadius: LyraRadius.smRadius,
            border: Border.all(color: tokens.border, width: 1.0),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  hash,
                  style: LyraTypography.mono(tokens, fontSize: 12.0),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: LyraSpacing.xs),
              LyraCopyButton(text: hash),
            ],
          ),
        ),
      ],
    );
  }
}

class InspectorOriginalPathBox extends StatelessWidget {
  final String path;
  final LyraThemeTokens tokens;

  const InspectorOriginalPathBox({
    super.key,
    required this.path,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Original File Path',
          style: LyraTypography.small(tokens).copyWith(
            fontWeight: FontWeight.bold,
            color: tokens.textMuted,
            fontSize: 12.0,
          ),
        ),
        const SizedBox(height: 4.0),
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: LyraSpacing.sm,
            vertical: LyraSpacing.xs,
          ),
          decoration: BoxDecoration(
            color: tokens.secondary.withValues(alpha: 0.5),
            borderRadius: LyraRadius.smRadius,
            border: Border.all(color: tokens.border, width: 1.0),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  path,
                  style: LyraTypography.mono(tokens, fontSize: 12.0),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: LyraSpacing.xs),
              LyraCopyButton(text: path),
            ],
          ),
        ),
      ],
    );
  }
}

class InspectorVersionMenuTrigger extends StatefulWidget {
  final LyraThemeTokens tokens;
  final bool enabled;

  const InspectorVersionMenuTrigger({
    super.key,
    required this.tokens,
    required this.enabled,
  });

  @override
  State<InspectorVersionMenuTrigger> createState() =>
      _InspectorVersionMenuTriggerState();
}

class _InspectorVersionMenuTriggerState
    extends State<InspectorVersionMenuTrigger> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final activeHover = widget.enabled && _isHovered;
    return MouseRegion(
      opaque: false,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: Container(
        width: 28.0,
        height: 28.0,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: activeHover ? tokens.accent : Colors.transparent,
          borderRadius: LyraRadius.smRadius,
        ),
        child: Icon(
          LucideIcons.ellipsisVertical,
          size: 14.0,
          color: !widget.enabled
              ? tokens.textMuted.withValues(alpha: 0.4)
              : (activeHover ? tokens.text : tokens.textMuted),
        ),
      ),
    );
  }
}
