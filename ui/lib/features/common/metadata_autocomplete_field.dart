// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart' show Colors, Material;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_input.dart';

/// Option item displayed in [LyraMetadataAutocompleteField].
@immutable
class LyraMetadataAutocompleteOption {
  final String label;
  final String value;
  final bool isCreate;

  const LyraMetadataAutocompleteOption({
    required this.label,
    required this.value,
    this.isCreate = false,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LyraMetadataAutocompleteOption &&
          runtimeType == other.runtimeType &&
          value == other.value &&
          isCreate == other.isCreate;

  @override
  int get hashCode => Object.hash(value, isCreate);

  @override
  String toString() => isCreate ? 'Create "$value"' : value;
}

/// Shared single-value metadata autocomplete field (used for Album and Work
/// fields in both Inspector and Import MetadataParserView).
class LyraMetadataAutocompleteField extends StatefulWidget {
  final Key? inputKey;
  final TextEditingController controller;
  final FocusNode focusNode;
  final String placeholder;
  final List<String> suggestions;
  final IconData itemIcon;
  final LyraThemeTokens tokens;
  final bool enabled;
  final List<TextInputFormatter>? inputFormatters;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSelected;

  const LyraMetadataAutocompleteField({
    super.key,
    this.inputKey,
    required this.controller,
    required this.focusNode,
    required this.placeholder,
    required this.suggestions,
    required this.itemIcon,
    required this.tokens,
    this.enabled = true,
    this.inputFormatters,
    this.onChanged,
    this.onSelected,
  });

  @override
  State<LyraMetadataAutocompleteField> createState() =>
      _LyraMetadataAutocompleteFieldState();
}

class _LyraMetadataAutocompleteFieldState
    extends State<LyraMetadataAutocompleteField> {
  final OverlayPortalController _overlayController = OverlayPortalController();
  final LayerLink _layerLink = LayerLink();
  final Object _tapRegionGroupId = Object();
  double _fieldWidth = 0.0;
  List<LyraMetadataAutocompleteOption> _options = const [];
  int _highlightedIndex = 0;

  bool get _isInBuildOrLayoutPhase =>
      SchedulerBinding.instance.schedulerPhase ==
      SchedulerPhase.persistentCallbacks;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_handleTextChanged);
    widget.focusNode.addListener(_handleFocusChanged);
  }

  @override
  void didUpdateWidget(covariant LyraMetadataAutocompleteField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handleTextChanged);
      widget.controller.addListener(_handleTextChanged);
    }
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_handleFocusChanged);
      widget.focusNode.addListener(_handleFocusChanged);
    }
    if (oldWidget.enabled && !widget.enabled) {
      _closeOptions(inBuildPhase: true);
      return;
    }
    if (_overlayController.isShowing &&
        !listEquals(oldWidget.suggestions, widget.suggestions)) {
      _computeOptions(inBuildPhase: true, preserveHighlight: true);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleTextChanged);
    widget.focusNode.removeListener(_handleFocusChanged);
    super.dispose();
  }

  void _syncOverlayVisibility(bool shouldShow, {bool inBuildPhase = false}) {
    if (!mounted) return;
    if (inBuildPhase || _isInBuildOrLayoutPhase) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final wantShow =
            widget.enabled &&
            _options.isNotEmpty &&
            widget.focusNode.hasFocus &&
            widget.controller.text.trim().isNotEmpty;
        if (wantShow && !_overlayController.isShowing) {
          _overlayController.show();
        } else if (!wantShow && _overlayController.isShowing) {
          _overlayController.hide();
        }
      });
      return;
    }
    if (shouldShow && !_overlayController.isShowing) {
      _overlayController.show();
    } else if (!shouldShow && _overlayController.isShowing) {
      _overlayController.hide();
    }
  }

  void _handleTextChanged() {
    if (!mounted) return;
    _computeOptions();
  }

  void _handleFocusChanged() {
    if (!mounted) return;
    if (widget.focusNode.hasFocus && widget.enabled) {
      _computeOptions();
    } else {
      _closeOptions();
    }
  }

  void _closeOptions({bool inBuildPhase = false}) {
    if (!mounted) return;
    _syncOverlayVisibility(false, inBuildPhase: inBuildPhase);
    if (_options.isNotEmpty) {
      if (inBuildPhase || _isInBuildOrLayoutPhase) {
        _options = const [];
        _highlightedIndex = 0;
      } else {
        setState(() {
          _options = const [];
          _highlightedIndex = 0;
        });
      }
    }
  }

  void _computeOptions({
    bool inBuildPhase = false,
    bool preserveHighlight = false,
  }) {
    if (!mounted) return;
    if (!widget.enabled) {
      _closeOptions(inBuildPhase: inBuildPhase);
      return;
    }
    final query = widget.controller.text.trim();
    if (query.isEmpty || !widget.focusNode.hasFocus) {
      _closeOptions(inBuildPhase: inBuildPhase);
      return;
    }

    final qLower = query.toLowerCase();
    final seenLower = <String>{};
    final matched = <LyraMetadataAutocompleteOption>[];
    var hasExactMatch = false;

    for (final raw in widget.suggestions) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      final lower = trimmed.toLowerCase();
      if (lower == qLower) {
        hasExactMatch = true;
      }
      if (lower.contains(qLower) && seenLower.add(lower)) {
        matched.add(
          LyraMetadataAutocompleteOption(
            label: trimmed,
            value: trimmed,
            isCreate: false,
          ),
        );
      }
    }

    final computed = hasExactMatch
        ? matched
        : <LyraMetadataAutocompleteOption>[
            ...matched,
            LyraMetadataAutocompleteOption(
              label: 'Create "$query"',
              value: query,
              isCreate: true,
            ),
          ];

    final previousOption =
        preserveHighlight &&
            _highlightedIndex >= 0 &&
            _highlightedIndex < _options.length
        ? _options[_highlightedIndex]
        : null;
    final preservedIndex = previousOption != null
        ? computed.indexOf(previousOption)
        : -1;
    final nextHighlightedIndex = preservedIndex != -1 ? preservedIndex : 0;

    if (inBuildPhase || _isInBuildOrLayoutPhase) {
      _options = computed;
      _highlightedIndex = nextHighlightedIndex;
    } else {
      setState(() {
        _options = computed;
        _highlightedIndex = nextHighlightedIndex;
      });
    }

    _syncOverlayVisibility(computed.isNotEmpty, inBuildPhase: inBuildPhase);
  }

  void _onSelectOption(LyraMetadataAutocompleteOption option) {
    if (!widget.enabled) return;
    widget.controller.value = TextEditingValue(
      text: option.value,
      selection: TextSelection.collapsed(offset: option.value.length),
    );
    widget.onChanged?.call(option.value);
    widget.onSelected?.call(option.value);
    _closeOptions();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;

    return CompositedTransformTarget(
      link: _layerLink,
      child: OverlayPortal(
        controller: _overlayController,
        overlayChildBuilder: (overlayContext) {
          const horizontalMargin = 12.0;
          const verticalMargin = 12.0;
          const overlayGap = 4.0;
          const maxOverlayHeight = 200.0;
          final viewportSize = MediaQuery.sizeOf(overlayContext);
          final viewportWidth = viewportSize.width;
          final viewportHeight = viewportSize.height;
          final triggerBox = context.mounted
              ? context.findRenderObject() as RenderBox?
              : null;
          final measuredWidth =
              _layerLink.leaderSize?.width ??
              ((triggerBox != null && triggerBox.hasSize)
                  ? triggerBox.size.width
                  : _fieldWidth);
          final rawWidth = measuredWidth > 0 ? measuredWidth : 260.0;
          final effectiveWidth = math.min(
            math.max(160.0, viewportWidth - horizontalMargin * 2),
            math.max(180.0, rawWidth),
          );
          var horizontalOffset = 0.0;
          var openAbove = false;
          var effectiveMaxHeight = maxOverlayHeight;
          if (triggerBox != null && triggerBox.attached && triggerBox.hasSize) {
            final triggerTopLeft = triggerBox.localToGlobal(Offset.zero);
            final maxRight = viewportWidth - horizontalMargin;
            final overflowRight =
                (triggerTopLeft.dx + effectiveWidth) - maxRight;
            if (overflowRight > 0) {
              horizontalOffset = -overflowRight;
            }
            if (triggerTopLeft.dx + horizontalOffset < horizontalMargin) {
              horizontalOffset = horizontalMargin - triggerTopLeft.dx;
            }
            final spaceBelow =
                viewportHeight -
                (triggerTopLeft.dy + triggerBox.size.height) -
                verticalMargin;
            final spaceAbove = triggerTopLeft.dy - verticalMargin;
            openAbove =
                spaceBelow < maxOverlayHeight && spaceAbove > spaceBelow;
            final availableSpace = openAbove ? spaceAbove : spaceBelow;
            effectiveMaxHeight = math.min(
              maxOverlayHeight,
              math.max(80.0, availableSpace - overlayGap),
            );
          }
          return CompositedTransformFollower(
            link: _layerLink,
            showWhenUnlinked: false,
            targetAnchor: openAbove ? Alignment.topLeft : Alignment.bottomLeft,
            followerAnchor: openAbove
                ? Alignment.bottomLeft
                : Alignment.topLeft,
            offset: Offset(
              horizontalOffset,
              openAbove ? -overlayGap : overlayGap,
            ),
            child: Align(
              alignment: openAbove ? Alignment.bottomLeft : Alignment.topLeft,
              child: TapRegion(
                groupId: _tapRegionGroupId,
                child: Material(
                  color: Colors.transparent,
                  child: Container(
                    width: effectiveWidth,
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
                        constraints: BoxConstraints(
                          maxHeight: effectiveMaxHeight,
                        ),
                        child: ListView.builder(
                          padding: const EdgeInsets.symmetric(vertical: 4.0),
                          shrinkWrap: true,
                          itemCount: _options.length,
                          itemBuilder: (context, index) {
                            final option = _options[index];
                            final isHighlighted = index == _highlightedIndex;
                            return _MetadataAutocompleteTile(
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
            if (constraints.maxWidth.isFinite) {
              _fieldWidth = constraints.maxWidth;
            }
            return TapRegion(
              groupId: _tapRegionGroupId,
              onTapOutside: (_) => _closeOptions(),
              child: Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: (node, event) {
                  if (!widget.enabled) return KeyEventResult.ignored;
                  final composing = widget.controller.value.composing;
                  if (composing.isValid && !composing.isCollapsed) {
                    return KeyEventResult.ignored;
                  }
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
                  enabled: widget.enabled,
                  placeholder: widget.placeholder,
                  inputFormatters: widget.inputFormatters,
                  groupId: _tapRegionGroupId,
                  onChanged: widget.onChanged,
                  onSubmitted: (_) {
                    if (!widget.enabled) return;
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

class _MetadataAutocompleteTile extends StatefulWidget {
  final LyraMetadataAutocompleteOption option;
  final bool isHighlighted;
  final LyraThemeTokens tokens;
  final IconData icon;
  final VoidCallback onTap;

  const _MetadataAutocompleteTile({
    super.key,
    required this.option,
    required this.isHighlighted,
    required this.tokens,
    required this.icon,
    required this.onTap,
  });

  @override
  State<_MetadataAutocompleteTile> createState() =>
      _MetadataAutocompleteTileState();
}

class _MetadataAutocompleteTileState extends State<_MetadataAutocompleteTile> {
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
