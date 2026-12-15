// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../../design_system/contracts/lyra_contracts.dart';
import '../../../design_system/tokens/lyra_tokens.dart';
import '../../../design_system/widgets/lyra_button.dart';
import '../../../design_system/widgets/lyra_card.dart';
import '../../../design_system/widgets/lyra_checkbox.dart';

/// Available accent colors calibrated for both light and dark themes.
class AccentColorOption {
  final String key;
  final String label;

  const AccentColorOption({required this.key, required this.label});

  /// Returns the calibrated swatch preview color for the active theme brightness.
  Color swatchColor(bool isDark) {
    if (key == 'zinc') {
      return isDark ? LyraColors.zinc400 : LyraColors.zinc700;
    }
    return deriveLyraThemeTokens(key, isDark).primary;
  }
}

const List<AccentColorOption> kAccentColorOptions = [
  AccentColorOption(key: 'zinc', label: 'Zinc'),
  AccentColorOption(key: 'slate', label: 'Slate'),
  AccentColorOption(key: 'blue', label: 'Blue'),
  AccentColorOption(key: 'emerald', label: 'Emerald'),
  AccentColorOption(key: 'violet', label: 'Violet'),
  AccentColorOption(key: 'rose', label: 'Rose'),
  AccentColorOption(key: 'amber', label: 'Amber'),
];

class SettingsAppearancePreviewCard extends StatelessWidget {
  final LyraThemeTokens tokens;
  final String accentColor;
  final ThemeMode themeMode;

  const SettingsAppearancePreviewCard({
    super.key,
    required this.tokens,
    required this.accentColor,
    required this.themeMode,
  });

  String _formatThemeMode(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.system:
        return 'System';
      case ThemeMode.light:
        return 'Light';
      case ThemeMode.dark:
        return 'Dark';
    }
  }

  String _formatAccent(String accent) {
    final opt = kAccentColorOptions.where((o) => o.key == accent).firstOrNull;
    if (opt != null) return opt.label;
    if (accent.startsWith('#')) return accent.toUpperCase();
    return accent.isEmpty
        ? accent
        : '${accent[0].toUpperCase()}${accent.substring(1)}';
  }

  @override
  Widget build(BuildContext context) {
    return LyraCard(
      padding: const EdgeInsets.all(LyraSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('Preview', style: LyraTypography.h3(tokens)),
              const SizedBox(width: LyraSpacing.sm),
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8.0,
                    vertical: 3.0,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.secondary,
                    borderRadius: LyraRadius.smRadius,
                  ),
                  child: Text(
                    '${_formatThemeMode(themeMode)} • ${_formatAccent(accentColor)}',
                    style: LyraTypography.muted(
                      tokens,
                    ).copyWith(fontSize: 11.0, fontWeight: FontWeight.w500),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: LyraSpacing.lg),
          Container(
            padding: const EdgeInsets.all(LyraSpacing.md),
            decoration: BoxDecoration(
              color: tokens.card,
              borderRadius: LyraRadius.lgRadius,
              border: Border.all(color: tokens.border, width: 1.0),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40.0,
                      height: 40.0,
                      decoration: BoxDecoration(
                        color: tokens.primary.withValues(alpha: 0.15),
                        borderRadius: LyraRadius.mdRadius,
                      ),
                      child: Icon(
                        LucideIcons.music,
                        size: 20.0,
                        color: tokens.primary,
                      ),
                    ),
                    const SizedBox(width: LyraSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Sample Audiophile Stream',
                            style: LyraTypography.p(tokens).copyWith(
                              fontWeight: FontWeight.w600,
                              fontSize: 13.0,
                            ),
                          ),
                          const SizedBox(height: 2.0),
                          Text(
                            '24-bit / 192kHz FLAC • Lossless',
                            style: LyraTypography.muted(
                              tokens,
                            ).copyWith(fontSize: 11.0),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: LyraSpacing.md),
                Container(
                  height: 4.0,
                  decoration: BoxDecoration(
                    color: tokens.border,
                    borderRadius: LyraRadius.fullRadius,
                  ),
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: 0.65,
                    child: Container(
                      decoration: BoxDecoration(
                        color: tokens.primary,
                        borderRadius: LyraRadius.fullRadius,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class SettingsRow extends StatelessWidget {
  final String title;
  final String? description;
  final Widget trailing;
  final LyraThemeTokens tokens;

  const SettingsRow({
    super.key,
    required this.title,
    this.description,
    required this.trailing,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: LyraTypography.p(
                    tokens,
                  ).copyWith(fontWeight: FontWeight.w600),
                ),
                if (description != null && description!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2.0),
                    child: Text(
                      description!,
                      style: LyraTypography.small(
                        tokens,
                      ).copyWith(color: tokens.textMuted),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: LyraSpacing.md),
          trailing,
        ],
      ),
    );
  }
}

class SettingsThemeOptionCard extends StatefulWidget {
  final String label;
  final ThemeMode mode;
  final IconData icon;
  final bool isSelected;
  final VoidCallback onTap;
  final LyraThemeTokens tokens;

  const SettingsThemeOptionCard({
    super.key,
    required this.label,
    required this.mode,
    required this.icon,
    required this.isSelected,
    required this.onTap,
    required this.tokens,
  });

  @override
  State<SettingsThemeOptionCard> createState() =>
      _SettingsThemeOptionCardState();
}

class _SettingsThemeOptionCardState extends State<SettingsThemeOptionCard> {
  late final FocusNode _focusNode = FocusNode();
  // ignore: unused_field
  bool _isHovered = false;
  bool _isFocused = false;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final isDarkCard =
        widget.mode == ThemeMode.dark ||
        (widget.mode == ThemeMode.system && tokens.isDark);

    return Semantics(
      button: true,
      selected: widget.isSelected,
      label: widget.label,
      child: FocusableActionDetector(
        focusNode: _focusNode,
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (v) => setState(() => _isHovered = v),
        onShowFocusHighlight: (v) => setState(() => _isFocused = v),
        onFocusChange: (v) => setState(() => _isFocused = v),
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) => widget.onTap(),
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
            width: 130.0,
            padding: const EdgeInsets.all(LyraSpacing.md),
            decoration: BoxDecoration(
              color: isDarkCard
                  ? LyraColors.charcoal950
                  : const Color(0xFFFFFFFF),
              borderRadius: LyraRadius.mdRadius,
              border: _isFocused
                  ? tokens.focusedRingBorder(width: 2.0)
                  : Border.all(
                      color: widget.isSelected ? tokens.ring : tokens.border,
                      width: widget.isSelected ? 2.0 : 1.0,
                    ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      widget.icon,
                      size: 16.0,
                      color: isDarkCard
                          ? LyraColors.softWhite
                          : LyraColors.zinc950,
                    ),
                    const Spacer(),
                    if (widget.isSelected)
                      Icon(
                        LucideIcons.check,
                        size: 14.0,
                        color: isDarkCard
                            ? LyraColors.softWhite
                            : LyraColors.zinc950,
                      ),
                  ],
                ),
                const SizedBox(height: LyraSpacing.md),
                Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: 13.0,
                    fontWeight: FontWeight.w600,
                    color: isDarkCard
                        ? LyraColors.softWhite
                        : LyraColors.zinc950,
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

class SettingsAccentColorCard extends StatefulWidget {
  final AccentColorOption option;
  final bool isSelected;
  final VoidCallback onTap;
  final LyraThemeTokens tokens;

  const SettingsAccentColorCard({
    super.key,
    required this.option,
    required this.isSelected,
    required this.onTap,
    required this.tokens,
  });

  @override
  State<SettingsAccentColorCard> createState() =>
      _SettingsAccentColorCardState();
}

class _SettingsAccentColorCardState extends State<SettingsAccentColorCard> {
  late final FocusNode _focusNode = FocusNode();
  bool _isHovered = false;
  bool _isFocused = false;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;

    return Semantics(
      button: true,
      selected: widget.isSelected,
      label: widget.option.label,
      child: FocusableActionDetector(
        focusNode: _focusNode,
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (v) => setState(() => _isHovered = v),
        onShowFocusHighlight: (v) => setState(() => _isFocused = v),
        onFocusChange: (v) => setState(() => _isFocused = v),
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) => widget.onTap(),
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
            padding: const EdgeInsets.symmetric(
              horizontal: LyraSpacing.sm,
              vertical: 6.0,
            ),
            decoration: BoxDecoration(
              color: tokens.itemBackground(
                isSelected: widget.isSelected,
                isHovered: _isHovered,
                isFocused: _isFocused,
              ),
              borderRadius: LyraRadius.mdRadius,
              border: _isFocused
                  ? tokens.focusedRingBorder(width: 2.0)
                  : Border.all(
                      color: widget.isSelected ? tokens.ring : tokens.border,
                      width: widget.isSelected ? 2.0 : 1.0,
                    ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 12.0,
                  height: 12.0,
                  decoration: BoxDecoration(
                    color: widget.option.swatchColor(tokens.isDark),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6.0),
                Text(
                  widget.option.label,
                  style: LyraTypography.small(tokens).copyWith(
                    fontWeight: widget.isSelected
                        ? FontWeight.w600
                        : FontWeight.normal,
                    color: widget.isSelected ? tokens.text : tokens.textMuted,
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

class SettingsCustomColorPopoverContent extends StatefulWidget {
  final Color initialColor;
  final LyraThemeTokens tokens;
  final ValueChanged<String> onApply;

  const SettingsCustomColorPopoverContent({
    super.key,
    required this.initialColor,
    required this.tokens,
    required this.onApply,
  });

  @override
  State<SettingsCustomColorPopoverContent> createState() =>
      _SettingsCustomColorPopoverContentState();
}

class _SettingsCustomColorPopoverContentState
    extends State<SettingsCustomColorPopoverContent> {
  late double _hue;
  late double _saturation;
  late double _value;
  late Color _previewColor;
  late final TextEditingController _hexController;

  @override
  void initState() {
    super.initState();
    final hsv = HSVColor.fromColor(widget.initialColor);
    _hue = hsv.hue.clamp(0.0, 360.0);
    _saturation = hsv.saturation > 0.05 ? hsv.saturation : 0.85;
    _value = hsv.value > 0.05 ? hsv.value : 0.90;
    _previewColor = widget.initialColor;
    final hex = _previewColor
        .toARGB32()
        .toRadixString(16)
        .padLeft(8, '0')
        .substring(2)
        .toUpperCase();
    _hexController = TextEditingController(text: hex);
  }

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

  void _onHueChanged(double hue) {
    setState(() {
      _hue = hue.clamp(0.0, 360.0);
      _previewColor = HSVColor.fromAHSV(
        1.0,
        _hue,
        _saturation,
        _value,
      ).toColor();
      final hex = _previewColor
          .toARGB32()
          .toRadixString(16)
          .padLeft(8, '0')
          .substring(2)
          .toUpperCase();
      _hexController.text = hex;
    });
  }

  void _onHexChanged(String text) {
    final clean = text.replaceAll('#', '').trim();
    if (clean.length == 6) {
      final parsed = parseHexColor(clean);
      if (parsed != null) {
        setState(() {
          _previewColor = parsed;
          final hsv = HSVColor.fromColor(parsed);
          _hue = hsv.hue.clamp(0.0, 360.0);
          _saturation = hsv.saturation > 0.05 ? hsv.saturation : 0.85;
          _value = hsv.value > 0.05 ? hsv.value : 0.90;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;

    return Container(
      width: 250.0,
      padding: const EdgeInsets.all(LyraSpacing.md),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Custom Color',
                style: LyraTypography.p(
                  tokens,
                ).copyWith(fontWeight: FontWeight.w600),
              ),
              Container(
                width: 28.0,
                height: 28.0,
                decoration: BoxDecoration(
                  color: _previewColor,
                  borderRadius: BorderRadius.circular(4.0),
                  border: Border.all(color: tokens.border, width: 1.0),
                ),
              ),
            ],
          ),
          const SizedBox(height: LyraSpacing.md),
          Text('Hue: ${_hue.round()}°', style: LyraTypography.small(tokens)),
          const SizedBox(height: 4.0),
          ShadSlider(
            min: 0.0,
            max: 360.0,
            initialValue: _hue,
            onChanged: _onHueChanged,
          ),
          const SizedBox(height: LyraSpacing.sm),
          Text('Hex Code', style: LyraTypography.small(tokens)),
          const SizedBox(height: 4.0),
          ShadInput(
            controller: _hexController,
            placeholder: const Text('3B82F6'),
            leading: const Padding(
              padding: EdgeInsets.only(right: 4.0),
              child: Text('#', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
            onChanged: _onHexChanged,
          ),
          const SizedBox(height: LyraSpacing.md),
          Align(
            alignment: Alignment.centerRight,
            child: LyraButton(
              size: LyraButtonSize.sm,
              onPressed: () {
                final clean = _hexController.text.replaceAll('#', '').trim();
                if (clean.length == 6 && parseHexColor(clean) != null) {
                  widget.onApply('#${clean.toUpperCase()}');
                }
              },
              child: const Text('Apply'),
            ),
          ),
        ],
      ),
    );
  }
}

class SettingsKbdBadge extends StatelessWidget {
  final String keyLabel;
  final LyraThemeTokens tokens;

  const SettingsKbdBadge({
    super.key,
    required this.keyLabel,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 3.0),
      decoration: BoxDecoration(
        color: tokens.surfaceSecondary,
        borderRadius: LyraRadius.smRadius,
        border: Border.all(color: tokens.border, width: 1.0),
      ),
      child: Text(
        keyLabel,
        style: LyraTypography.mono(
          tokens,
          fontSize: 11.0,
        ).copyWith(fontWeight: FontWeight.w600, color: tokens.text),
      ),
    );
  }
}

class SettingsViewAttributeItem extends StatefulWidget {
  final int index;
  final String columnName;
  final String label;
  final bool isChecked;
  final bool canToggle;
  final VoidCallback onToggle;
  final LyraThemeTokens tokens;

  const SettingsViewAttributeItem({
    super.key,
    required this.index,
    required this.columnName,
    required this.label,
    required this.isChecked,
    required this.canToggle,
    required this.onToggle,
    required this.tokens,
  });

  @override
  State<SettingsViewAttributeItem> createState() =>
      _SettingsViewAttributeItemState();
}

class _SettingsViewAttributeItemState extends State<SettingsViewAttributeItem> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: Material(
        color: const Color(0x00000000),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: _isHovered
                ? tokens.secondary.withValues(alpha: 0.45)
                : const Color(0x00000000),
            borderRadius: BorderRadius.circular(6.0),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 5.0),
            child: Row(
              children: [
                ReorderableDragStartListener(
                  index: widget.index,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.grab,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4.0,
                        vertical: 2.0,
                      ),
                      child: Icon(
                        LucideIcons.gripVertical,
                        size: 14.0,
                        color: tokens.textMuted,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6.0),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.canToggle ? widget.onToggle : null,
                    child: Row(
                      children: [
                        LyraCheckbox(
                          key: Key(
                            'settings_col_checkbox_${widget.columnName}',
                          ),
                          value: widget.isChecked,
                          enabled: widget.canToggle,
                          onChanged: widget.canToggle
                              ? (_) => widget.onToggle()
                              : null,
                        ),
                        const SizedBox(width: 8.0),
                        Expanded(
                          child: Text(
                            widget.label,
                            style: LyraTypography.small(tokens).copyWith(
                              color: widget.canToggle
                                  ? tokens.text
                                  : tokens.textMuted,
                              fontWeight: widget.isChecked
                                  ? FontWeight.w500
                                  : FontWeight.normal,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (!widget.canToggle) ...[
                          const SizedBox(width: 4.0),
                          Icon(
                            LucideIcons.lock,
                            size: 12.0,
                            color: tokens.textMuted,
                          ),
                        ],
                      ],
                    ),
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
