// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_tooltip.dart';
import '../settings/services/preferences_service.dart';

/// Descriptor for a single segment inside [LyraSegmentedViewToggle].
class LyraViewModeOption<T> {
  final T value;
  final String tooltip;
  final IconData icon;
  final Key? buttonKey;

  const LyraViewModeOption({
    required this.value,
    required this.tooltip,
    required this.icon,
    this.buttonKey,
  });
}

/// Compact segmented icon toggle for switching view layouts across library views.
///
/// Maintains fixed 28.0px height geometry with hover feedback, tooltips, and
/// screen-reader semantics for every icon-only segment.
class LyraSegmentedViewToggle<T> extends StatelessWidget {
  final T selected;
  final List<LyraViewModeOption<T>> options;
  final ValueChanged<T> onChanged;

  const LyraSegmentedViewToggle({
    super.key,
    required this.selected,
    required this.options,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.isDark ? LyraColors.charcoal950 : LyraColors.zinc100,
        borderRadius: BorderRadius.circular(7.0),
        border: Border.all(color: tokens.border, width: 1.0),
      ),
      child: Padding(
        padding: const EdgeInsets.all(2.0),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (int i = 0; i < options.length; i++) ...[
              if (i > 0) const SizedBox(width: 2.0),
              _SegmentedIconButton(
                key: options[i].buttonKey,
                tooltip: options[i].tooltip,
                icon: options[i].icon,
                isSelected: selected == options[i].value,
                tokens: tokens,
                onTap: () {
                  if (selected != options[i].value) {
                    onChanged(options[i].value);
                  }
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Standard two-way List / Card view switcher for Works, Albums, and Playlists.
class LibraryViewModeToggle extends StatelessWidget {
  final LibraryViewMode mode;
  final ValueChanged<LibraryViewMode> onModeChanged;
  final Key? listButtonKey;
  final Key? cardButtonKey;

  const LibraryViewModeToggle({
    super.key,
    required this.mode,
    required this.onModeChanged,
    this.listButtonKey,
    this.cardButtonKey,
  });

  @override
  Widget build(BuildContext context) {
    return LyraSegmentedViewToggle<LibraryViewMode>(
      selected: mode,
      onChanged: onModeChanged,
      options: [
        LyraViewModeOption<LibraryViewMode>(
          value: LibraryViewMode.list,
          tooltip: 'List View',
          icon: LucideIcons.list,
          buttonKey: listButtonKey,
        ),
        LyraViewModeOption<LibraryViewMode>(
          value: LibraryViewMode.card,
          tooltip: 'Card View',
          icon: LucideIcons.layoutGrid,
          buttonKey: cardButtonKey,
        ),
      ],
    );
  }
}

/// Three-way List / Split / Card view switcher for the Artists library view.
class ArtistViewModeToggle extends StatelessWidget {
  final ArtistViewMode mode;
  final ValueChanged<ArtistViewMode> onModeChanged;
  final Key? listButtonKey;
  final Key? splitButtonKey;
  final Key? cardButtonKey;

  const ArtistViewModeToggle({
    super.key,
    required this.mode,
    required this.onModeChanged,
    this.listButtonKey,
    this.splitButtonKey,
    this.cardButtonKey,
  });

  @override
  Widget build(BuildContext context) {
    return LyraSegmentedViewToggle<ArtistViewMode>(
      selected: mode,
      onChanged: onModeChanged,
      options: [
        LyraViewModeOption<ArtistViewMode>(
          value: ArtistViewMode.list,
          tooltip: 'List View',
          icon: LucideIcons.list,
          buttonKey: listButtonKey,
        ),
        LyraViewModeOption<ArtistViewMode>(
          value: ArtistViewMode.split,
          tooltip: 'Split View',
          icon: LucideIcons.columns2,
          buttonKey: splitButtonKey,
        ),
        LyraViewModeOption<ArtistViewMode>(
          value: ArtistViewMode.card,
          tooltip: 'Card View',
          icon: LucideIcons.layoutGrid,
          buttonKey: cardButtonKey,
        ),
      ],
    );
  }
}

class _SegmentedIconButton extends StatefulWidget {
  final String tooltip;
  final IconData icon;
  final bool isSelected;
  final LyraThemeTokens tokens;
  final VoidCallback onTap;

  const _SegmentedIconButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.isSelected,
    required this.tokens,
    required this.onTap,
  });

  @override
  State<_SegmentedIconButton> createState() => _SegmentedIconButtonState();
}

class _SegmentedIconButtonState extends State<_SegmentedIconButton> {
  late final FocusNode _focusNode;
  bool _isHovered = false;
  bool _isFocused = false;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode(debugLabel: widget.tooltip);
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final bgColor = widget.isSelected
        ? (tokens.isDark ? LyraColors.charcoal750 : const Color(0xFFFFFFFF))
        : (_isHovered
              ? (tokens.isDark
                    ? LyraColors.charcoal850
                    : LyraColors.zinc200.withValues(alpha: 0.6))
              : (tokens.isDark
                    ? LyraColors.charcoal950.withValues(alpha: 0.0)
                    : const Color(0x00FFFFFF)));
    final borderColor = _isFocused
        ? tokens.ring
        : (widget.isSelected
              ? (tokens.isDark ? LyraColors.charcoal700 : tokens.border)
              : const Color(0x00000000));
    final fgColor = widget.isSelected || _isHovered || _isFocused
        ? tokens.text
        : tokens.textMuted;

    return Semantics(
      button: true,
      selected: widget.isSelected,
      label: widget.tooltip,
      onTap: widget.onTap,
      child: LyraTooltip(
        message: widget.tooltip,
        child: FocusableActionDetector(
          focusNode: _focusNode,
          mouseCursor: SystemMouseCursors.click,
          onShowHoverHighlight: (hovered) {
            if (_isHovered != hovered) {
              setState(() => _isHovered = hovered);
            }
          },
          onShowFocusHighlight: (focused) {
            if (_isFocused != focused) {
              setState(() => _isFocused = focused);
            }
          },
          shortcuts: const <ShortcutActivator, Intent>{
            SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
            SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
          },
          actions: <Type, Action<Intent>>{
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                widget.onTap();
                return null;
              },
            ),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: Container(
              width: 28.0,
              height: 24.0,
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(5.0),
                border: Border.all(
                  color: borderColor,
                  width: _isFocused ? 1.5 : 1.0,
                ),
              ),
              child: Icon(widget.icon, size: 14.0, color: fgColor),
            ),
          ),
        ),
      ),
    );
  }
}
