// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart' show Colors, Material;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_input.dart';

class InspectorAutocompleteOption {
  final String label;
  final String value;
  final bool isCreate;

  const InspectorAutocompleteOption({
    required this.label,
    required this.value,
    this.isCreate = false,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is InspectorAutocompleteOption &&
          runtimeType == other.runtimeType &&
          value == other.value &&
          isCreate == other.isCreate;

  @override
  int get hashCode => Object.hash(value, isCreate);

  @override
  String toString() => isCreate ? 'Create "$value"' : value;
}

class InspectorMetadataAutocompleteField extends StatefulWidget {
  final Key? inputKey;
  final TextEditingController controller;
  final FocusNode focusNode;
  final String placeholder;
  final List<String> suggestions;
  final IconData itemIcon;
  final LyraThemeTokens tokens;

  const InspectorMetadataAutocompleteField({
    super.key,
    this.inputKey,
    required this.controller,
    required this.focusNode,
    required this.placeholder,
    required this.suggestions,
    required this.itemIcon,
    required this.tokens,
  });

  @override
  State<InspectorMetadataAutocompleteField> createState() =>
      _InspectorMetadataAutocompleteFieldState();
}

class _InspectorMetadataAutocompleteFieldState
    extends State<InspectorMetadataAutocompleteField> {
  final OverlayPortalController _overlayController = OverlayPortalController();
  final LayerLink _layerLink = LayerLink();
  final Object _tapRegionGroupId = Object();
  double _fieldWidth = 0.0;
  List<InspectorAutocompleteOption> _options = [];
  int _highlightedIndex = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_handleTextChanged);
    widget.focusNode.addListener(_handleFocusChanged);
  }

  @override
  void didUpdateWidget(covariant InspectorMetadataAutocompleteField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handleTextChanged);
      widget.controller.addListener(_handleTextChanged);
    }
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_handleFocusChanged);
      widget.focusNode.addListener(_handleFocusChanged);
    }
    if (oldWidget.suggestions != widget.suggestions) {
      _computeOptions();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleTextChanged);
    widget.focusNode.removeListener(_handleFocusChanged);
    // Note: Do not call _overlayController.hide() here.
    // OverlayPortal automatically unmounts its overlay child when unmounted.
    super.dispose();
  }

  void _handleTextChanged() {
    if (!mounted) return;
    _computeOptions();
  }

  void _handleFocusChanged() {
    if (!mounted) return;
    if (widget.focusNode.hasFocus) {
      _computeOptions();
    } else {
      _closeOptions();
    }
  }

  void _closeOptions() {
    if (!mounted) return;
    if (_overlayController.isShowing) {
      _overlayController.hide();
    }
    if (_options.isNotEmpty) {
      setState(() {
        _options = [];
        _highlightedIndex = 0;
      });
    }
  }

  void _computeOptions() {
    if (!mounted) return;
    final query = widget.controller.text.trim();
    if (query.isEmpty || !widget.focusNode.hasFocus) {
      _closeOptions();
      return;
    }

    final qLower = query.toLowerCase();
    final matched = widget.suggestions
        .where((s) => s.toLowerCase().contains(qLower))
        .map(
          (s) =>
              InspectorAutocompleteOption(label: s, value: s, isCreate: false),
        )
        .toList();

    final hasExactMatch = widget.suggestions.any(
      (s) => s.toLowerCase() == qLower,
    );

    List<InspectorAutocompleteOption> computed = matched;
    if (!hasExactMatch) {
      computed = [
        ...matched,
        InspectorAutocompleteOption(
          label: 'Create "$query"',
          value: query,
          isCreate: true,
        ),
      ];
    }

    setState(() {
      _options = computed;
      _highlightedIndex = 0;
    });

    if (computed.isNotEmpty && widget.focusNode.hasFocus) {
      if (!_overlayController.isShowing) {
        _overlayController.show();
      }
    } else {
      if (_overlayController.isShowing) {
        _overlayController.hide();
      }
    }
  }

  void _onSelectOption(InspectorAutocompleteOption option) {
    widget.controller.text = option.value;
    widget.controller.selection = TextSelection.collapsed(
      offset: option.value.length,
    );
    _closeOptions();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;

    return CompositedTransformTarget(
      link: _layerLink,
      child: OverlayPortal(
        controller: _overlayController,
        overlayChildBuilder: (context) {
          return CompositedTransformFollower(
            link: _layerLink,
            showWhenUnlinked: false,
            targetAnchor: Alignment.bottomLeft,
            followerAnchor: Alignment.topLeft,
            offset: const Offset(0, 4.0),
            child: Align(
              alignment: Alignment.topLeft,
              child: TapRegion(
                groupId: _tapRegionGroupId,
                child: Material(
                  color: Colors.transparent,
                  child: Container(
                    width: _fieldWidth > 0 ? _fieldWidth : 320.0,
                    decoration: BoxDecoration(
                      color: tokens.card,
                      borderRadius: LyraRadius.mdRadius,
                      border: Border.all(color: tokens.border, width: 1.0),
                      boxShadow: [
                        BoxShadow(
                          color: tokens.text.withValues(alpha: 0.12),
                          blurRadius: 16,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: LyraRadius.mdRadius,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 200.0),
                        child: ListView.builder(
                          padding: const EdgeInsets.symmetric(vertical: 4.0),
                          shrinkWrap: true,
                          itemCount: _options.length,
                          itemBuilder: (context, index) {
                            final option = _options[index];
                            final isHighlighted = index == _highlightedIndex;
                            return _AutocompleteItemTile(
                              key: Key(
                                'autocomplete_option_${option.isCreate ? "create_" : ""}${option.value}',
                              ),
                              option: option,
                              isHighlighted: isHighlighted,
                              tokens: tokens,
                              icon: option.isCreate
                                  ? LucideIcons.plus
                                  : widget.itemIcon,
                              onTap: () => _onSelectOption(option),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
        child: LayoutBuilder(
          builder: (context, constraints) {
            _fieldWidth = constraints.maxWidth;
            return TapRegion(
              groupId: _tapRegionGroupId,
              onTapOutside: (_) => _closeOptions(),
              child: Focus(
                onKeyEvent: (node, event) {
                  if (event is KeyDownEvent) {
                    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                      if (_options.isNotEmpty) {
                        setState(() {
                          _highlightedIndex =
                              (_highlightedIndex + 1) % _options.length;
                        });
                        return KeyEventResult.handled;
                      }
                    } else if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                      if (_options.isNotEmpty) {
                        setState(() {
                          _highlightedIndex =
                              (_highlightedIndex - 1 + _options.length) %
                              _options.length;
                        });
                        return KeyEventResult.handled;
                      }
                    } else if (event.logicalKey == LogicalKeyboardKey.escape) {
                      if (_overlayController.isShowing) {
                        _closeOptions();
                        return KeyEventResult.handled;
                      }
                    }
                  }
                  return KeyEventResult.ignored;
                },
                child: LyraInput(
                  key: widget.inputKey,
                  controller: widget.controller,
                  focusNode: widget.focusNode,
                  placeholder: widget.placeholder,
                  groupId: _tapRegionGroupId,
                  onSubmitted: (_) {
                    if (_options.isNotEmpty) {
                      _onSelectOption(
                        _options[_highlightedIndex.clamp(
                          0,
                          _options.length - 1,
                        )],
                      );
                    }
                  },
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _AutocompleteItemTile extends StatefulWidget {
  final InspectorAutocompleteOption option;
  final bool isHighlighted;
  final LyraThemeTokens tokens;
  final IconData icon;
  final VoidCallback onTap;

  const _AutocompleteItemTile({
    super.key,
    required this.option,
    required this.isHighlighted,
    required this.tokens,
    required this.icon,
    required this.onTap,
  });

  @override
  State<_AutocompleteItemTile> createState() => _AutocompleteItemTileState();
}

class _AutocompleteItemTileState extends State<_AutocompleteItemTile> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final option = widget.option;
    final isSelected = widget.isHighlighted || _isHovered;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: LyraSpacing.md,
            vertical: LyraSpacing.xs + 2.0,
          ),
          color: isSelected ? tokens.accent : Colors.transparent,
          child: Row(
            children: [
              Icon(
                widget.icon,
                size: 14.0,
                color: option.isCreate ? tokens.primary : tokens.textMuted,
              ),
              const SizedBox(width: LyraSpacing.sm),
              Expanded(
                child: option.isCreate
                    ? Text.rich(
                        TextSpan(
                          text: 'Create ',
                          style: LyraTypography.small(
                            tokens,
                          ).copyWith(color: tokens.textMuted),
                          children: [
                            TextSpan(
                              text: '"${option.value}"',
                              style: LyraTypography.small(tokens).copyWith(
                                fontWeight: FontWeight.bold,
                                color: tokens.primary,
                              ),
                            ),
                          ],
                        ),
                        overflow: TextOverflow.ellipsis,
                      )
                    : Text(
                        option.label,
                        style: LyraTypography.small(tokens).copyWith(
                          fontWeight: isSelected
                              ? FontWeight.w600
                              : FontWeight.normal,
                          color: tokens.text,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
              ),
              if (option.isCreate)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6.0,
                    vertical: 2.0,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.secondary,
                    borderRadius: LyraRadius.smRadius,
                  ),
                  child: Text(
                    'New',
                    style: LyraTypography.small(tokens).copyWith(
                      fontSize: 10.0,
                      fontWeight: FontWeight.bold,
                      color: tokens.primary,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
