// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/bridge/lyra_bridge.dart' show formatBridgeError;
import '../../design_system/contracts/lyra_contracts.dart';
import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_badge.dart';
import '../../design_system/widgets/lyra_button.dart';
import '../../design_system/widgets/lyra_input.dart';
import '../../design_system/widgets/lyra_tooltip.dart';
import '../models/asset.dart';
import '../models/audio_asset_selector.dart';

/// Preset provenance `source_type` tokens shared by inspector and import flows.
const List<({String value, String label})> kLyraSourceTypePresets = [
  (value: 'local_import', label: 'Local'),
  (value: 'cd_rip', label: 'CD Rip'),
  (value: 'vinyl_rip', label: 'Vinyl Rip'),
  (value: 'studio_master', label: 'Studio Master'),
  (value: 'digital_download', label: 'Download'),
  (value: 'tape', label: 'Tape'),
  (value: 'web_dl', label: 'Web DL'),
];

/// Matches single-line ASCII control characters (C0 block and DEL).
final RegExp kLyraSingleLineControlCharPattern = RegExp(r'[\x00-\x1F\x7F]');

/// Lists multiple physical CAS [Asset] rows sharing the same decoded PCM
/// stream, ranked deterministically (WAV-first) with decoupled delete actions.
///
/// Renders nothing when fewer than two assets are supplied so single-asset
/// inspection does not duplicate the primary file hash section.
class AudioAssetListSection extends StatelessWidget {
  final List<Asset> assets;
  final String? selectedFileHash;
  final ValueChanged<Asset> onSelectAsset;
  final ValueChanged<Asset>? onDeleteAsset;

  const AudioAssetListSection({
    super.key,
    required this.assets,
    required this.selectedFileHash,
    required this.onSelectAsset,
    this.onDeleteAsset,
  });

  static String _collisionKey(Asset asset) {
    final formatToken = deriveAssetShortFormat(asset);
    final sizeLabel = asset.fileSize > 0 ? asset.formattedSize : '';
    return '$formatToken|$sizeLabel';
  }

  @override
  Widget build(BuildContext context) {
    final sorted = sortAssetsByPreference(assets);
    if (sorted.length <= 1) return const SizedBox.shrink();
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final canDelete = onDeleteAsset != null;

    final keyCounts = <String, int>{};
    for (final asset in sorted) {
      final key = _collisionKey(asset);
      keyCounts[key] = (keyCounts[key] ?? 0) + 1;
    }

    return Column(
      key: const Key('audio_asset_list_section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: LyraSpacing.xs),
          child: Text(
            'Physical Files (${sorted.length})',
            style: LyraTypography.small(tokens).copyWith(
              color: tokens.textMuted,
              fontWeight: FontWeight.w600,
              fontSize: 11.0,
            ),
          ),
        ),
        for (int i = 0; i < sorted.length; i++) ...[
          if (i > 0) const SizedBox(height: LyraSpacing.xs),
          _buildRow(
            asset: sorted[i],
            isSelected: sorted[i].fileHash == selectedFileHash,
            isPreferred: i == 0,
            showShortHash: (keyCounts[_collisionKey(sorted[i])] ?? 0) > 1,
            canDelete: canDelete,
            tokens: tokens,
          ),
        ],
      ],
    );
  }

  Widget _buildRow({
    required Asset asset,
    required bool isSelected,
    required bool isPreferred,
    required bool showShortHash,
    required bool canDelete,
    required LyraThemeTokens tokens,
  }) {
    final formatToken = deriveAssetShortFormat(asset);
    final sizeLabel = asset.fileSize > 0 ? asset.formattedSize : '';
    final subtitleParts = <String>[
      if (sizeLabel.isNotEmpty) sizeLabel,
      if (showShortHash && asset.shortHash.isNotEmpty) asset.shortHash,
    ];
    final subtitleText = subtitleParts.join(' • ');

    return Container(
      key: Key('audio_asset_card_${asset.fileHash}'),
      decoration: BoxDecoration(
        color: isSelected
            ? tokens.secondary.withValues(alpha: 0.75)
            : tokens.secondary.withValues(alpha: 0.25),
        borderRadius: LyraRadius.smRadius,
        border: Border.all(
          color: isSelected ? tokens.primary : tokens.border,
          width: isSelected ? 1.5 : 1.0,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                key: Key('audio_asset_row_${asset.fileHash}'),
                behavior: HitTestBehavior.opaque,
                onTap: () => onSelectAsset(asset),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: LyraSpacing.sm,
                    vertical: LyraSpacing.xs,
                  ),
                  child: Wrap(
                    spacing: 6.0,
                    runSpacing: 4.0,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        formatToken,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: LyraTypography.small(tokens).copyWith(
                          fontWeight: FontWeight.w600,
                          color: tokens.text,
                          fontSize: 12.0,
                        ),
                      ),
                      if (isPreferred)
                        LyraTooltip(
                          message:
                              'Selected automatically for playback by container '
                              'priority (WAV → AIFF → FLAC → ALAC → DSD → lossy), '
                              'largest file first.',
                          child: LyraBadge.outline(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5.0,
                              vertical: 1.0,
                            ),
                            child: Text(
                              'Preferred',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: LyraTypography.small(tokens).copyWith(
                                color: tokens.primary,
                                fontSize: 10.0,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      if (subtitleText.isNotEmpty)
                        Text(
                          subtitleText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: LyraTypography.mono(
                            tokens,
                            fontSize: 11.0,
                          ).copyWith(color: tokens.textMuted),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (canDelete)
            LyraTooltip(
              message: 'Remove redundant file encoding',
              child: LyraButton.ghost(
                key: Key('asset_delete_${asset.fileHash}'),
                size: LyraButtonSize.sm,
                width: 28.0,
                height: 28.0,
                padding: EdgeInsets.zero,
                onPressed: () => onDeleteAsset!(asset),
                child: Icon(
                  LucideIcons.trash2,
                  size: 13.0,
                  color: tokens.textMuted,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Inline collapsible editor for appending a [SourceData] provenance record
/// to an existing CAS [Asset].
class AssetProvenanceForm extends StatefulWidget {
  final String fileHash;
  final String initialSourceType;
  final String initialOriginalPath;
  final String initialNote;
  final bool isAmending;
  final Future<void> Function({
    required String sourceType,
    required String originalPath,
    required String note,
  })
  onSubmit;
  final VoidCallback onCancel;

  const AssetProvenanceForm({
    super.key,
    required this.fileHash,
    this.initialSourceType = '',
    this.initialOriginalPath = '',
    this.initialNote = '',
    this.isAmending = false,
    required this.onSubmit,
    required this.onCancel,
  });

  @override
  State<AssetProvenanceForm> createState() => _AssetProvenanceFormState();
}

class _AssetProvenanceFormState extends State<AssetProvenanceForm> {
  late final TextEditingController _sourceTypeController;
  late final TextEditingController _originalPathController;
  late final TextEditingController _noteController;
  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _sourceTypeController = TextEditingController(
      text: widget.initialSourceType,
    );
    _originalPathController = TextEditingController(
      text: widget.initialOriginalPath,
    );
    _noteController = TextEditingController(text: widget.initialNote);
  }

  @override
  void dispose() {
    _sourceTypeController.dispose();
    _originalPathController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_isSaving) return;
    final rawSourceType = _sourceTypeController.text;
    final rawOriginalPath = _originalPathController.text;
    if (kLyraSingleLineControlCharPattern.hasMatch(rawSourceType)) {
      setState(() {
        _error = 'Source type cannot contain control characters or line breaks.';
      });
      return;
    }
    if (kLyraSingleLineControlCharPattern.hasMatch(rawOriginalPath)) {
      setState(() {
        _error =
            'Original path cannot contain control characters or line breaks.';
      });
      return;
    }

    final sourceType = rawSourceType.trim();
    final originalPath = rawOriginalPath.trim();
    final note = _noteController.text.trim();
    final baseSourceType = widget.isAmending
        ? widget.initialSourceType.trim()
        : '';
    final baseOriginalPath = widget.isAmending
        ? widget.initialOriginalPath.trim()
        : '';
    final baseNote = widget.isAmending ? widget.initialNote.trim() : '';

    if (sourceType == baseSourceType &&
        originalPath == baseOriginalPath &&
        note == baseNote) {
      setState(() {
        _error = widget.isAmending
            ? 'No changes to save.'
            : 'No changes to save. Enter a source type, path, or note.';
      });
      return;
    }

    setState(() {
      _isSaving = true;
      _error = null;
    });
    try {
      await widget.onSubmit(
        sourceType: sourceType,
        originalPath: originalPath,
        note: note,
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = formatBridgeError(e);
        });
      }
    } finally {
      if (mounted && _isSaving) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final currentType = _sourceTypeController.text.trim();
    final submitLabel = widget.isAmending
        ? 'Review Amendment…'
        : 'Review & Save…';

    return Container(
      key: const Key('asset_provenance_form'),
      margin: const EdgeInsets.only(top: LyraSpacing.sm),
      padding: const EdgeInsets.all(LyraSpacing.sm),
      decoration: BoxDecoration(
        color: tokens.secondary.withValues(alpha: 0.4),
        borderRadius: LyraRadius.smRadius,
        border: Border.all(color: tokens.border, width: 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 4.0,
            runSpacing: 4.0,
            children: [
              for (final preset in kLyraSourceTypePresets)
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    key: Key('provenance_source_preset_${preset.value}'),
                    onTap: _isSaving
                        ? null
                        : () => setState(() {
                            _sourceTypeController.text =
                                _sourceTypeController.text.trim() ==
                                    preset.value
                                ? ''
                                : preset.value;
                            _error = null;
                          }),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6.0,
                        vertical: 2.0,
                      ),
                      decoration: BoxDecoration(
                        color: currentType == preset.value
                            ? tokens.primary.withValues(alpha: 0.2)
                            : tokens.card,
                        borderRadius: LyraRadius.smRadius,
                        border: Border.all(
                          color: currentType == preset.value
                              ? tokens.primary
                              : tokens.border,
                        ),
                      ),
                      child: Text(
                        preset.label,
                        style: LyraTypography.small(tokens).copyWith(
                          fontSize: 10.5,
                          color: currentType == preset.value
                              ? tokens.primary
                              : tokens.textMuted,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: LyraSpacing.xs),
          LyraInput(
            key: const Key('provenance_source_type_input'),
            controller: _sourceTypeController,
            placeholder: 'Source type (e.g. cd_rip, digital_download)',
            enabled: !_isSaving,
            onChanged: (_) => setState(() => _error = null),
          ),
          const SizedBox(height: LyraSpacing.xs),
          LyraInput(
            key: const Key('provenance_original_path_input'),
            controller: _originalPathController,
            placeholder: 'Original path or release URL (optional)',
            enabled: !_isSaving,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          const SizedBox(height: LyraSpacing.xs),
          LyraInput(
            key: const Key('provenance_note_input'),
            controller: _noteController,
            placeholder: 'Lineage or curator note (optional)',
            enabled: !_isSaving,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          if (_error != null) ...[
            const SizedBox(height: LyraSpacing.xs),
            Text(
              _error!,
              key: const Key('provenance_form_error'),
              style: LyraTypography.small(
                tokens,
              ).copyWith(color: tokens.destructive, fontSize: 11.0),
            ),
          ],
          const SizedBox(height: LyraSpacing.xs),
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: LyraSpacing.xs,
              runSpacing: LyraSpacing.xs,
              children: [
                LyraButton.ghost(
                  key: const Key('provenance_cancel_button'),
                  size: LyraButtonSize.sm,
                  onPressed: _isSaving ? null : widget.onCancel,
                  child: const Text('Cancel'),
                ),
                LyraButton.primary(
                  key: const Key('provenance_save_button'),
                  size: LyraButtonSize.sm,
                  onPressed: _isSaving ? null : _save,
                  child: Text(_isSaving ? 'Saving...' : submitLabel),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
