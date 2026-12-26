// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart' show Colors, Material;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/utils/unicode_normalizer.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_input.dart';

@immutable
class _ArtistAutocompleteOption {
  final String canonicalName;
  final String? matchedAlias;
  final bool isCreate;

  const _ArtistAutocompleteOption({
    required this.canonicalName,
    this.matchedAlias,
    this.isCreate = false,
  });

  String get identityKey {
    if (isCreate) return 'create:${normalizeArtistName(canonicalName)}';
    final canonKey = normalizeArtistName(canonicalName);
    if (matchedAlias != null) {
      return 'alias:$canonKey:${normalizeArtistName(matchedAlias!)}';
    }
    return 'artist:$canonKey';
  }
}

/// Shared artist + alias autocomplete input field backed by canonical artist
/// names and alias-to-canonical mappings (e.g. from `KnownLibraryContext`).
class LyraArtistAutocompleteInput extends StatefulWidget {
  final Key? inputKey;
  final TextEditingController controller;
  final FocusNode focusNode;
  final Iterable<String> knownArtistNames;
  final Iterable<({String aliasName, String canonicalName})> aliasEntries;
  final Set<String> excludedNormalizedArtistNames;
  final LyraThemeTokens tokens;
  final bool enabled;
  final String placeholder;
  final List<TextInputFormatter>? inputFormatters;
  final ValueChanged<String> onCommitArtist;

  const LyraArtistAutocompleteInput({
    super.key,
    this.inputKey,
    required this.controller,
    required this.focusNode,
    required this.knownArtistNames,
    this.aliasEntries = const <({String aliasName, String canonicalName})>[],
    this.excludedNormalizedArtistNames = const <String>{},
    required this.tokens,
    this.enabled = true,
    this.placeholder = 'Add artist...',
    this.inputFormatters,
    required this.onCommitArtist,
  });

  @override
  State<LyraArtistAutocompleteInput> createState() =>
      _LyraArtistAutocompleteInputState();
}

class _LyraArtistAutocompleteInputState
    extends State<LyraArtistAutocompleteInput> {
  final OverlayPortalController _overlayController = OverlayPortalController();
  final LayerLink _layerLink = LayerLink();
  final Object _tapRegionGroupId = Object();
  double _fieldWidth = 0.0;
  List<_ArtistAutocompleteOption> _options = const [];
  int _highlightedIndex = 0;
  bool _hasExplicitKeyboardSelection = false;
  bool _committedEnterThisTurn = false;
  bool _enterKeyHeld = false;

  bool get _isInBuildOrLayoutPhase =>
      SchedulerBinding.instance.schedulerPhase ==
      SchedulerPhase.persistentCallbacks;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_handleTextChanged);
    widget.focusNode.addListener(_handleFocusChanged);
  }

  static bool _iterableEquals<T>(Iterable<T> a, Iterable<T> b) {
    if (identical(a, b)) return true;
    final itA = a.iterator;
    final itB = b.iterator;
    while (true) {
      final hasA = itA.moveNext();
      final hasB = itB.moveNext();
      if (hasA != hasB) return false;
      if (!hasA) return true;
      if (itA.current != itB.current) return false;
    }
  }

  @override
  void didUpdateWidget(covariant LyraArtistAutocompleteInput oldWidget) {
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
      _enterKeyHeld = false;
      _committedEnterThisTurn = false;
      _closeOptions(inBuildPhase: true);
      return;
    }
    if (!_overlayController.isShowing) {
      return;
    }
    final dataChanged =
        !_iterableEquals(oldWidget.knownArtistNames, widget.knownArtistNames) ||
        !_iterableEquals(oldWidget.aliasEntries, widget.aliasEntries) ||
        !setEquals(
          oldWidget.excludedNormalizedArtistNames,
          widget.excludedNormalizedArtistNames,
        );
    if (dataChanged) {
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
            normalizeArtistName(widget.controller.text.trim()).isNotEmpty;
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
      _enterKeyHeld = false;
      _committedEnterThisTurn = false;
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
        _hasExplicitKeyboardSelection = false;
      } else {
        setState(() {
          _options = const [];
          _highlightedIndex = 0;
          _hasExplicitKeyboardSelection = false;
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
    final query = trimUnicodeWhitespace(
      widget.controller.text.replaceAll('\x00', ''),
    );
    final qNorm = normalizeArtistName(query);
    if (query.isEmpty || qNorm.isEmpty || !widget.focusNode.hasFocus) {
      _closeOptions(inBuildPhase: inBuildPhase);
      return;
    }

    final computed = <_ArtistAutocompleteOption>[];
    final seenKeys = <String>{};
    var hasExactMatch = widget.excludedNormalizedArtistNames.contains(qNorm);

    // 1. Canonical artist matches
    for (final rawName in widget.knownArtistNames) {
      final name = trimUnicodeWhitespace(rawName);
      if (name.isEmpty) continue;
      final norm = normalizeArtistName(name);
      if (norm.isEmpty) continue;
      if (norm == qNorm) hasExactMatch = true;
      if (widget.excludedNormalizedArtistNames.contains(norm)) continue;
      if (norm.contains(qNorm) && seenKeys.add('artist:$norm')) {
        computed.add(_ArtistAutocompleteOption(canonicalName: name));
      }
    }

    // 2. Alias matches showing "Alias → Canonical Name"
    for (final entry in widget.aliasEntries) {
      final aliasName = trimUnicodeWhitespace(entry.aliasName);
      final canonical = trimUnicodeWhitespace(entry.canonicalName);
      if (aliasName.isEmpty || canonical.isEmpty) continue;
      final aliasNorm = normalizeArtistName(aliasName);
      final canonicalNorm = normalizeArtistName(canonical);
      if (aliasNorm.isEmpty || canonicalNorm.isEmpty) continue;
      if (aliasNorm == qNorm) hasExactMatch = true;
      if (widget.excludedNormalizedArtistNames.contains(canonicalNorm)) {
        continue;
      }
      if (aliasNorm.contains(qNorm) &&
          seenKeys.add('alias:$canonicalNorm:$aliasNorm')) {
        computed.add(
          _ArtistAutocompleteOption(
            canonicalName: canonical,
            matchedAlias: aliasName,
          ),
        );
      }
    }

    if (!hasExactMatch) {
      computed.add(
        _ArtistAutocompleteOption(canonicalName: query, isCreate: true),
      );
    }

    final previousHighlightedKey =
        preserveHighlight &&
            _hasExplicitKeyboardSelection &&
            _highlightedIndex >= 0 &&
            _highlightedIndex < _options.length
        ? _options[_highlightedIndex].identityKey
        : null;
    var nextHighlightedIndex = 0;
    var nextHasExplicitSelection = false;
    if (previousHighlightedKey != null) {
      final preservedIndex = computed.indexWhere(
        (o) => o.identityKey == previousHighlightedKey,
      );
      if (preservedIndex != -1) {
        nextHighlightedIndex = preservedIndex;
        nextHasExplicitSelection = true;
      }
    }

    if (inBuildPhase || _isInBuildOrLayoutPhase) {
      _options = computed;
      _highlightedIndex = nextHighlightedIndex;
      _hasExplicitKeyboardSelection = nextHasExplicitSelection;
    } else {
      setState(() {
        _options = computed;
        _highlightedIndex = nextHighlightedIndex;
        _hasExplicitKeyboardSelection = nextHasExplicitSelection;
      });
    }

    _syncOverlayVisibility(computed.isNotEmpty, inBuildPhase: inBuildPhase);
  }

  void _selectOption(_ArtistAutocompleteOption option) {
    if (!widget.enabled) return;
    widget.onCommitArtist(option.canonicalName);
    _closeOptions();
  }

  void _commitCurrentInput({bool fromKeyboardEnter = false}) {
    if (!widget.enabled) return;
    final raw = trimUnicodeWhitespace(
      widget.controller.text.replaceAll('\x00', ''),
    );
    final norm = normalizeArtistName(raw);
    if (raw.isEmpty || norm.isEmpty) return;

    if (fromKeyboardEnter) {
      if (_committedEnterThisTurn) return;
      _committedEnterThisTurn = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _committedEnterThisTurn = false;
      });
    }

    if (fromKeyboardEnter &&
        _hasExplicitKeyboardSelection &&
        _options.isNotEmpty &&
        _highlightedIndex >= 0 &&
        _highlightedIndex < _options.length) {
      _selectOption(_options[_highlightedIndex]);
      return;
    }

    // Resolve exact canonical artist match first.
    for (final candidate in widget.knownArtistNames) {
      final trimmed = trimUnicodeWhitespace(candidate);
      if (trimmed.isNotEmpty && normalizeArtistName(trimmed) == norm) {
        widget.onCommitArtist(trimmed);
        _closeOptions();
        return;
      }
    }

    // Resolve unambiguous alias match.
    final aliasTargets = <String, String>{};
    for (final entry in widget.aliasEntries) {
      if (normalizeArtistName(entry.aliasName) == norm) {
        final canonical = trimUnicodeWhitespace(entry.canonicalName);
        final canonicalNorm = normalizeArtistName(canonical);
        if (canonicalNorm.isNotEmpty) {
          aliasTargets.putIfAbsent(canonicalNorm, () => canonical);
        }
      }
    }
    if (aliasTargets.length == 1) {
      widget.onCommitArtist(aliasTargets.values.first);
      _closeOptions();
      return;
    }

    widget.onCommitArtist(raw);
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
          final rawWidth = math.max(measuredWidth, 240.0);
          final effectiveWidth = math.min(
            math.max(160.0, viewportWidth - horizontalMargin * 2),
            rawWidth,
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
                            final isHighlighted =
                                _hasExplicitKeyboardSelection &&
                                index == _highlightedIndex;
                            final optionKey = option.isCreate
                                ? Key(
                                    'artist_autocomplete_create_${option.canonicalName}',
                                  )
                                : (option.matchedAlias != null
                                      ? Key(
                                          'artist_autocomplete_alias_${option.matchedAlias}_${option.canonicalName}',
                                        )
                                      : Key(
                                          'artist_autocomplete_option_${option.canonicalName}',
                                        ));
                            return _ArtistAutocompleteTile(
                              key: optionKey,
                              option: option,
                              isHighlighted: isHighlighted,
                              tokens: tokens,
                              onTap: () => _selectOption(option),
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
                  if (!widget.enabled || !widget.focusNode.hasFocus) {
                    return KeyEventResult.ignored;
                  }
                  final composing = widget.controller.value.composing;
                  if (composing.isValid && !composing.isCollapsed) {
                    return KeyEventResult.ignored;
                  }
                  if (event is KeyUpEvent &&
                      (event.logicalKey == LogicalKeyboardKey.enter ||
                          event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
                    _enterKeyHeld = false;
                    _committedEnterThisTurn = false;
                    return KeyEventResult.ignored;
                  }
                  if (event is KeyRepeatEvent &&
                      (event.logicalKey == LogicalKeyboardKey.enter ||
                          event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
                    return KeyEventResult.handled;
                  }
                  if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                    return KeyEventResult.ignored;
                  }
                  if (event is KeyDownEvent &&
                      event.logicalKey == LogicalKeyboardKey.escape &&
                      _overlayController.isShowing) {
                    _closeOptions();
                    return KeyEventResult.handled;
                  }
                  if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
                      _options.isNotEmpty) {
                    setState(() {
                      _highlightedIndex = _hasExplicitKeyboardSelection
                          ? (_highlightedIndex + 1) % _options.length
                          : 0;
                      _hasExplicitKeyboardSelection = true;
                    });
                    return KeyEventResult.handled;
                  }
                  if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
                      _options.isNotEmpty) {
                    setState(() {
                      _highlightedIndex = _hasExplicitKeyboardSelection
                          ? (_highlightedIndex - 1 + _options.length) %
                                _options.length
                          : _options.length - 1;
                      _hasExplicitKeyboardSelection = true;
                    });
                    return KeyEventResult.handled;
                  }
                  if (event is KeyDownEvent &&
                      (event.logicalKey == LogicalKeyboardKey.enter ||
                          event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
                    if (_enterKeyHeld || _committedEnterThisTurn) {
                      return KeyEventResult.handled;
                    }
                    _enterKeyHeld = true;
                    final trimmed = trimUnicodeWhitespace(
                      widget.controller.text.replaceAll('\x00', ''),
                    );
                    if (normalizeArtistName(trimmed).isNotEmpty) {
                      _commitCurrentInput(fromKeyboardEnter: true);
                      return KeyEventResult.handled;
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
                  onSubmitted: widget.enabled
                      ? (_) {
                          if (_enterKeyHeld || _committedEnterThisTurn) return;
                          _commitCurrentInput(fromKeyboardEnter: true);
                        }
                      : null,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ArtistAutocompleteTile extends StatefulWidget {
  final _ArtistAutocompleteOption option;
  final bool isHighlighted;
  final LyraThemeTokens tokens;
  final VoidCallback onTap;

  const _ArtistAutocompleteTile({
    super.key,
    required this.option,
    required this.isHighlighted,
    required this.tokens,
    required this.onTap,
  });

  @override
  State<_ArtistAutocompleteTile> createState() =>
      _ArtistAutocompleteTileState();
}

class _ArtistAutocompleteTileState extends State<_ArtistAutocompleteTile> {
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
                option.isCreate
                    ? LucideIcons.plus
                    : (option.matchedAlias != null
                          ? LucideIcons.arrowRightLeft
                          : LucideIcons.user),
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
                              text: '"${option.canonicalName}"',
                              style: LyraTypography.small(tokens).copyWith(
                                fontWeight: FontWeight.bold,
                                color: tokens.primary,
                              ),
                            ),
                          ],
                        ),
                        overflow: TextOverflow.ellipsis,
                      )
                    : option.matchedAlias != null
                    ? Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: option.matchedAlias!,
                              style: LyraTypography.small(
                                tokens,
                              ).copyWith(color: tokens.textMuted),
                            ),
                            TextSpan(
                              text: ' → ',
                              style: LyraTypography.small(
                                tokens,
                              ).copyWith(color: tokens.textMuted),
                            ),
                            TextSpan(
                              text: option.canonicalName,
                              style: LyraTypography.small(tokens).copyWith(
                                fontWeight: isSelected
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: tokens.text,
                              ),
                            ),
                          ],
                        ),
                        overflow: TextOverflow.ellipsis,
                      )
                    : Text(
                        option.canonicalName,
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
                )
              else if (option.matchedAlias != null)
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
                    'Alias',
                    style: LyraTypography.small(tokens).copyWith(
                      fontSize: 10.0,
                      fontWeight: FontWeight.w600,
                      color: tokens.secondaryForeground,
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
