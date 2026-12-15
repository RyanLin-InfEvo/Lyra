// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart' show SelectionArea;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/models/waveform_data.dart';
import '../../design_system/contracts/lyra_contracts.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_badge.dart';
import '../../design_system/widgets/lyra_button.dart';
import '../../design_system/widgets/lyra_copy_button.dart';
import '../../design_system/widgets/lyra_spinner.dart';
import '../../design_system/widgets/lyra_tooltip.dart';
import '../models/asset.dart';
import '../models/audio.dart';
import '../models/audio_asset_selector.dart';
import '../models/image_asset.dart';
import '../models/source_data.dart';
import '../models/tag.dart';
import '../models/track.dart';
import '../player/controllers/playback_queue_controller.dart';
import '../player/views/components/waveform_scrubber.dart';
import '../settings/services/preferences_service.dart';
import '../settings/settings_view.dart';
import 'audio_asset_list_section.dart';
import 'inspector_common_widgets.dart';
import 'inspector_image_preview.dart';

class InspectorTrackTagsSection extends StatelessWidget {
  final List<Tag> tags;
  final VoidCallback onManageTags;
  final VoidCallback? onManageTexts;
  final LyraThemeTokens tokens;

  const InspectorTrackTagsSection({
    super.key,
    required this.tags,
    required this.onManageTags,
    this.onManageTexts,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const Key('inspector_tags_section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: InspectorSectionHeader(
                icon: LucideIcons.tag,
                title: 'Tags',
                tokens: tokens,
              ),
            ),
            if (onManageTexts != null) ...[
              LyraButton.outline(
                key: const Key('inspector_manage_texts_button'),
                size: LyraButtonSize.sm,
                onPressed: onManageTexts,
                child: const Text('Texts'),
              ),
              const SizedBox(width: LyraSpacing.xs),
            ],
            LyraButton.outline(
              key: const Key('inspector_manage_tags_button'),
              size: LyraButtonSize.sm,
              onPressed: onManageTags,
              child: const Text('Manage Tags'),
            ),
          ],
        ),
        const SizedBox(height: LyraSpacing.sm),
        if (tags.isEmpty)
          Text('No tags assigned', style: LyraTypography.muted(tokens))
        else
          Wrap(
            spacing: LyraSpacing.xs,
            runSpacing: LyraSpacing.xs,
            children: [
              for (final tag in tags)
                LyraBadge.outline(
                  child: Text(
                    tag.displayName,
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(color: tokens.text),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

class InspectorAcousticSpecsSection extends StatelessWidget {
  final Audio? selectedAudio;
  final Track? track;
  final bool isLoading;
  final WaveformData? waveform;
  final PlaybackQueueController? playbackController;
  final PreferencesService? preferencesService;
  final LyraThemeTokens tokens;

  const InspectorAcousticSpecsSection({
    super.key,
    required this.selectedAudio,
    required this.track,
    required this.isLoading,
    required this.waveform,
    required this.playbackController,
    required this.preferencesService,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    final audio = selectedAudio;
    final sampleRate = audio?.sampleRate ?? track?.sampleRate ?? 0;
    final bitDepth = audio?.bitDepth ?? track?.bitDepth ?? 0;
    final channels = audio?.channels ?? 0;
    final pcmHash = audio?.pcmHash.isNotEmpty == true
        ? audio!.pcmHash
        : (track?.pcmHash.isNotEmpty == true ? track!.pcmHash : '');

    final currentPlaying = playbackController?.currentTrack;
    final bool isPlayingThis =
        (currentPlaying != null &&
            track != null &&
            currentPlaying.id == track!.id) ||
        (pcmHash.isNotEmpty && currentPlaying?.pcmHash == pcmHash);

    final hasLoudness =
        audio != null &&
        (audio.integratedLoudness != 0.0 || audio.truePeak != 0.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InspectorSectionHeader(
          icon: LucideIcons.activity,
          title: 'Audio Specifications',
          trailing: isLoading
              ? LyraSpinner(size: 14.0, color: tokens.textMuted)
              : null,
          tokens: tokens,
        ),
        InspectorPropertyRow(
          label: 'Sample Rate',
          value: sampleRate > 0 ? formatInspectorSampleRate(sampleRate) : '—',
          tokens: tokens,
        ),
        InspectorPropertyRow(
          label: 'Bit Depth',
          value: bitDepth > 0 ? formatInspectorBitDepth(bitDepth) : '—',
          tokens: tokens,
        ),
        InspectorPropertyRow(
          label: 'Channels',
          value: channels > 0 ? formatInspectorChannels(channels) : '—',
          tokens: tokens,
        ),
        InspectorPropertyRow(
          label: 'Integrated Loudness',
          value: hasLoudness
              ? '${audio.integratedLoudness.toStringAsFixed(1)} LUFS'
              : '—',
          subtitle: hasLoudness ? null : 'Not analyzed',
          tokens: tokens,
        ),
        InspectorPropertyRow(
          label: 'True Peak',
          value: hasLoudness
              ? '${audio.truePeak >= 0 ? "+" : ""}${audio.truePeak.toStringAsFixed(1)} dBTP'
              : '—',
          subtitle: hasLoudness
              ? (audio.truePeak > 0.0 ? 'Over 0 dBTP' : null)
              : 'Not analyzed',
          valueColor: hasLoudness && audio.truePeak > 0.0
              ? tokens.destructive
              : null,
          tokens: tokens,
        ),
        if (pcmHash.isNotEmpty) ...[
          const SizedBox(height: LyraSpacing.sm),
          InspectorHashBox(
            label: 'PCM Hash',
            hash: pcmHash,
            fieldId: 'pcm_hash',
            tokens: tokens,
          ),
        ] else ...[
          InspectorPropertyRow(
            label: 'PCM Hash',
            value: '—',
            subtitle: 'Not available',
            tokens: tokens,
          ),
        ],
        if (preferencesService?.showInspectorWaveform ?? true) ...[
          const SizedBox(height: LyraSpacing.md),
          Container(
            padding: const EdgeInsets.all(LyraSpacing.sm),
            decoration: BoxDecoration(
              color: tokens.secondary.withValues(alpha: 0.4),
              borderRadius: LyraRadius.mdRadius,
              border: Border.all(color: tokens.border, width: 1.0),
            ),
            child: WaveformScrubber(
              waveform: waveform,
              desiredBarSpacing: densityToBarSpacing(
                pointsToDensityPercent(
                  preferencesService?.inspectorWaveformPoints ?? 100,
                  WaveformTarget.inspector,
                ),
              ),
              playbackController: isPlayingThis ? playbackController : null,
              position: isPlayingThis ? null : Duration.zero,
              duration: isPlayingThis
                  ? null
                  : (track?.duration ?? (audio?.duration ?? Duration.zero)),
              height: 56.0,
              isInteractive: isPlayingThis,
              enablePulseAnimation:
                  preferencesService?.inspectorWaveformPulseAnimation ?? true,
              enableHoverTimeGuide:
                  preferencesService?.inspectorWaveformHoverTimeGuide ?? true,
            ),
          ),
        ],
      ],
    );
  }
}

class InspectorImageSpecsSection extends StatelessWidget {
  final ImageAsset? imageAsset;
  final LyraThemeTokens tokens;

  const InspectorImageSpecsSection({
    super.key,
    required this.imageAsset,
    required this.tokens,
  });

  Widget _buildDominantColorRow(String? hexColor) {
    if (hexColor == null || hexColor.isEmpty) {
      return Text('—', style: LyraTypography.muted(tokens));
    }

    Color? parsedColor;
    final cleanHex = hexColor.replaceFirst('#', '').trim();
    final val = int.tryParse(
      cleanHex.length == 6
          ? 'FF$cleanHex'
          : (cleanHex.length == 8 ? cleanHex : ''),
      radix: 16,
    );
    if (val != null) parsedColor = Color(val);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        LyraTooltip(
          message: 'Copy hex $hexColor',
          child: GestureDetector(
            key: const Key('dominant_color_swatch'),
            onTap: () => Clipboard.setData(ClipboardData(text: hexColor)),
            child: Container(
              width: 20.0,
              height: 20.0,
              decoration: BoxDecoration(
                color: parsedColor ?? tokens.muted,
                borderRadius: BorderRadius.circular(4.0),
                border: Border.all(color: tokens.border, width: 1.0),
              ),
            ),
          ),
        ),
        const SizedBox(width: LyraSpacing.sm),
        Text(
          hexColor,
          style: LyraTypography.mono(
            tokens,
            fontSize: 12.0,
          ).copyWith(fontWeight: FontWeight.w600, color: tokens.text),
        ),
        const SizedBox(width: LyraSpacing.xs),
        LyraCopyButton.icon(
          text: hexColor,
          tooltip: 'Copy hex color',
          copiedTooltip: 'Copied hex color',
          size: 24.0,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final image = imageAsset;
    final dimensionsText = image != null && image.width > 0 && image.height > 0
        ? '${image.width} × ${image.height} px (${image.megapixels})'
        : '—';

    final aspectRatioText = image?.formattedAspectRatio ?? '—';
    final colorFormatText = image?.displayColorFormat ?? '24-bit RGB';
    final roleText = formatInspectorRoleLabel(image?.role);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InspectorSectionHeader(
          icon: LucideIcons.sliders,
          title: 'Image Specifications',
          tokens: tokens,
        ),
        InspectorPropertyRow(
          label: 'Dimensions',
          value: dimensionsText,
          tokens: tokens,
        ),
        InspectorPropertyRow(
          label: 'Aspect Ratio',
          value: aspectRatioText,
          tokens: tokens,
        ),
        InspectorPropertyRow(
          label: 'Color Depth',
          value: colorFormatText,
          tokens: tokens,
        ),
        InspectorPropertyRow(
          label: 'Dominant Color',
          value: image?.dominantColor ?? '—',
          customValue: _buildDominantColorRow(image?.dominantColor),
          tokens: tokens,
        ),
        InspectorPropertyRow(
          label: 'Role',
          value: roleText,
          customValue: LyraBadge.secondary(
            padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 2.0),
            child: Text(
              roleText,
              style: LyraTypography.small(
                tokens,
              ).copyWith(fontSize: 11.0, fontWeight: FontWeight.w600),
            ),
          ),
          tokens: tokens,
        ),
      ],
    );
  }
}

class InspectorCasAssetSection extends StatelessWidget {
  final Audio? selectedAudio;
  final Asset? resolvedAsset;
  final Asset? fallbackAsset;
  final ValueChanged<Asset> onSelectAsset;
  final ValueChanged<Asset>? onDeleteAsset;
  final LyraThemeTokens tokens;

  const InspectorCasAssetSection({
    super.key,
    required this.selectedAudio,
    required this.resolvedAsset,
    required this.fallbackAsset,
    required this.onSelectAsset,
    this.onDeleteAsset,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    final audioAssets = selectedAudio?.assets ?? const <Asset>[];
    final asset =
        resolvedAsset ?? fallbackAsset ?? selectPreferredAsset(audioAssets);
    final fileHash = asset?.fileHash ?? '';
    final hasAsset = asset != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InspectorSectionHeader(
          icon: LucideIcons.database,
          title: 'File Storage',
          tokens: tokens,
        ),
        if (audioAssets.length > 1) ...[
          AudioAssetListSection(
            assets: audioAssets,
            selectedFileHash: fileHash,
            onSelectAsset: onSelectAsset,
            onDeleteAsset: onDeleteAsset,
          ),
          const SizedBox(height: LyraSpacing.sm),
        ],
        InspectorPropertyRow(
          label: 'File Size',
          value: hasAsset && asset.fileSize > 0 ? asset.formattedSize : '—',
          tokens: tokens,
        ),
        InspectorPropertyRow(
          label: 'MIME Type',
          value: hasAsset && asset.mimeType.isNotEmpty ? asset.mimeType : '—',
          tokens: tokens,
        ),
        if (fileHash.isNotEmpty) ...[
          const SizedBox(height: LyraSpacing.sm),
          InspectorHashBox(
            label: 'File Hash',
            hash: fileHash,
            fieldId: 'cas_hash',
            tokens: tokens,
          ),
        ] else ...[
          InspectorPropertyRow(
            label: 'File Hash',
            value: '—',
            subtitle: 'Not registered in CAS',
            tokens: tokens,
          ),
        ],
      ],
    );
  }
}

class InspectorProvenanceSection extends StatelessWidget {
  final SourceData? sourceData;
  final Asset? inspectedAsset;
  final bool canWrite;
  final bool isAddingSourceData;
  final VoidCallback onStartAddingSourceData;
  final VoidCallback onCancelAddingSourceData;
  final Future<void> Function({
    required String fileHash,
    required String sourceType,
    required String originalPath,
    required String note,
  })
  onSubmitSourceData;
  final LyraThemeTokens tokens;

  const InspectorProvenanceSection({
    super.key,
    required this.sourceData,
    required this.inspectedAsset,
    required this.canWrite,
    required this.isAddingSourceData,
    required this.onStartAddingSourceData,
    required this.onCancelAddingSourceData,
    required this.onSubmitSourceData,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    final asset = inspectedAsset;
    final hasWritableAsset = canWrite && (asset?.fileHash.isNotEmpty == true);
    final hasExistingSource = sourceData != null;

    final sourceType = sourceData?.sourceType ?? '';
    final originalPath = sourceData?.originalPath ?? '';
    final createdAt = sourceData?.createdAt ?? asset?.createdAt;
    final note = sourceData?.note ?? '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InspectorSectionHeader(
          icon: LucideIcons.shieldCheck,
          title: 'Source Information',
          trailing:
              hasWritableAsset && !hasExistingSource && !isAddingSourceData
              ? LyraButton.ghost(
                  key: const Key('inspector_add_source_button'),
                  size: LyraButtonSize.sm,
                  onPressed: onStartAddingSourceData,
                  child: const Text('Add Record'),
                )
              : null,
          tokens: tokens,
        ),
        InspectorPropertyRow(
          label: 'Source Type',
          value: sourceType.isNotEmpty
              ? formatInspectorSourceType(sourceType)
              : '—',
          tokens: tokens,
        ),
        InspectorPropertyRow(
          label: 'Timestamp',
          value: createdAt != null
              ? '${createdAt.toUtc().toIso8601String().replaceAll('T', ' ').substring(0, 19)} UTC'
              : '—',
          isMono: createdAt != null,
          tokens: tokens,
        ),
        if (originalPath.isNotEmpty) ...[
          const SizedBox(height: 2.0),
          InspectorOriginalPathBox(path: originalPath, tokens: tokens),
        ] else ...[
          InspectorPropertyRow(
            label: 'Original File Path',
            value: '—',
            tokens: tokens,
          ),
        ],
        if (note.isNotEmpty) ...[
          const SizedBox(height: LyraSpacing.sm),
          Text(
            'Ingestion Note',
            style: LyraTypography.small(tokens).copyWith(
              fontWeight: FontWeight.bold,
              color: tokens.textMuted,
              fontSize: 12.0,
            ),
          ),
          const SizedBox(height: 4.0),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(LyraSpacing.sm),
            decoration: BoxDecoration(
              color: tokens.secondary.withValues(alpha: 0.5),
              borderRadius: LyraRadius.smRadius,
              border: Border.all(color: tokens.border, width: 1.0),
            ),
            child: SelectionArea(
              child: Text(
                note,
                style: LyraTypography.mono(
                  tokens,
                  fontSize: 12.0,
                ).copyWith(height: 1.4, color: tokens.text),
              ),
            ),
          ),
        ],
        if (!isAddingSourceData && hasWritableAsset && hasExistingSource) ...[
          const SizedBox(height: LyraSpacing.sm),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.only(top: LyraSpacing.xs),
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(
                  color: tokens.border.withValues(alpha: 0.5),
                  width: 1.0,
                ),
              ),
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: LyraButton.outline(
                key: const Key('inspector_amend_source_button'),
                size: LyraButtonSize.sm,
                onPressed: onStartAddingSourceData,
                child: const Text('Amend Provenance…'),
              ),
            ),
          ),
        ],
        if (isAddingSourceData && hasWritableAsset)
          AssetProvenanceForm(
            key: ValueKey('provenance_form_${asset!.fileHash}'),
            fileHash: asset.fileHash,
            initialSourceType: sourceType,
            initialOriginalPath: sourceData?.originalPath ?? '',
            initialNote: note,
            isAmending: hasExistingSource,
            onSubmit:
                ({
                  required String sourceType,
                  required String originalPath,
                  required String note,
                }) => onSubmitSourceData(
                  fileHash: asset.fileHash,
                  sourceType: sourceType,
                  originalPath: originalPath,
                  note: note,
                ),
            onCancel: onCancelAddingSourceData,
          ),
      ],
    );
  }
}
