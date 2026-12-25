// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/utils/unicode_normalizer.dart';
import '../../design_system/contracts/lyra_contracts.dart';
import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_button.dart';
import '../../design_system/widgets/lyra_input.dart';
import '../../design_system/widgets/lyra_tooltip.dart';
import '../models/artist.dart';
import '../models/artist_governance.dart';
import 'audio_asset_list_section.dart' show kLyraSingleLineControlCharPattern;

/// Autocomplete candidate in [InspectorMultiArtistEditor].
@immutable
class _ArtistSuggestionOption {
  final String? artistId;
  final String canonicalName;
  final String? matchedAlias;
  final String? disambiguator;
  final bool isCreate;

  const _ArtistSuggestionOption({
    this.artistId,
    required this.canonicalName,
    this.matchedAlias,
    this.disambiguator,
    this.isCreate = false,
  });

  String get displayLabel {
    if (isCreate) {
      return 'Create "$canonicalName"';
    }
    final suffix = disambiguator != null && disambiguator!.isNotEmpty
        ? ' ($disambiguator)'
        : '';
    if (matchedAlias != null) {
      return '$matchedAlias → $canonicalName$suffix';
    }
    return '$canonicalName$suffix';
  }

  _ArtistSuggestionOption withDisambiguator(String value) =>
      _ArtistSuggestionOption(
        artistId: artistId,
        canonicalName: canonicalName,
        matchedAlias: matchedAlias,
        disambiguator: value,
        isCreate: isCreate,
      );

  String get identityKey {
    final trimmedId = (artistId ?? '').trim();
    if (isCreate) {
      return 'create:${normalizeArtistName(canonicalName)}';
    }
    final targetKey = trimmedId.isNotEmpty
        ? 'id:$trimmedId'
        : 'name:${normalizeArtistName(canonicalName)}';
    if (matchedAlias != null) {
      return 'alias:$targetKey:${normalizeArtistName(matchedAlias!)}';
    }
    return targetKey;
  }
}

/// Apple HIG Multi-Artist Chip List Editor for [AudioInspectorDrawer].
///
/// Displays ordered track artist credits with per-artist role selection,
/// reorder controls (up/down), removal, and an add-artist autocomplete field
/// that resolves both canonical `Artist` names and `Artist_Alias` entries.
class InspectorMultiArtistEditor extends StatefulWidget {
  final List<TrackArtistCredit> artists;
  final List<Artist> availableArtists;
  final List<ArtistAlias> availableAliases;
  final TextEditingController inputController;
  final FocusNode inputFocusNode;
  final LyraThemeTokens tokens;
  final bool isLoading;
  final bool enabled;
  final ValueChanged<List<TrackArtistCredit>> onChanged;

  const InspectorMultiArtistEditor({
    super.key,
    required this.artists,
    required this.availableArtists,
    required this.availableAliases,
    required this.inputController,
    required this.inputFocusNode,
    required this.tokens,
    required this.onChanged,
    this.isLoading = false,
    this.enabled = true,
  });

  @override
  State<InspectorMultiArtistEditor> createState() =>
      _InspectorMultiArtistEditorState();
}

class _InspectorMultiArtistEditorState
    extends State<InspectorMultiArtistEditor> {
  static const double _estimatedOptionExtent = 34.0;
  static const double _overlayMaxHeight = 200.0;

  final OverlayPortalController _overlayController = OverlayPortalController();
  final ScrollController _overlayScrollController = ScrollController();
  final LayerLink _layerLink = LayerLink();
  final Object _tapRegionGroupId = Object();
  double _fieldWidth = 0.0;
  List<_ArtistSuggestionOption> _options = const [];
  int _highlightedIndex = 0;
  bool _hasExplicitKeyboardSelection = false;

  @override
  void initState() {
    super.initState();
    widget.inputController.addListener(_handleTextChanged);
    widget.inputFocusNode.addListener(_handleFocusChanged);
  }

  @override
  void didUpdateWidget(covariant InspectorMultiArtistEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    var inputBindingChanged = false;
    if (oldWidget.inputController != widget.inputController) {
      oldWidget.inputController.removeListener(_handleTextChanged);
      widget.inputController.addListener(_handleTextChanged);
      inputBindingChanged = true;
    }
    if (oldWidget.inputFocusNode != widget.inputFocusNode) {
      oldWidget.inputFocusNode.removeListener(_handleFocusChanged);
      widget.inputFocusNode.addListener(_handleFocusChanged);
      inputBindingChanged = true;
    }
    if (oldWidget.enabled && !widget.enabled) {
      _closeOptions(inBuildPhase: true);
    } else if (inputBindingChanged ||
        (!oldWidget.enabled && widget.enabled) ||
        oldWidget.availableArtists != widget.availableArtists ||
        oldWidget.availableAliases != widget.availableAliases ||
        oldWidget.artists != widget.artists) {
      _computeOptions(inBuildPhase: true);
    }
  }

  @override
  void dispose() {
    widget.inputController.removeListener(_handleTextChanged);
    widget.inputFocusNode.removeListener(_handleFocusChanged);
    _overlayScrollController.dispose();
    super.dispose();
  }

  void _handleTextChanged() {
    if (!mounted) return;
    _computeOptions();
  }

  void _handleFocusChanged() {
    if (!mounted) return;
    if (widget.inputFocusNode.hasFocus) {
      _computeOptions();
    } else {
      _closeOptions();
    }
  }

  bool get _isInBuildOrLayoutPhase =>
      SchedulerBinding.instance.schedulerPhase ==
      SchedulerPhase.persistentCallbacks;

  void _syncOverlayVisibility(bool shouldShow, {bool inBuildPhase = false}) {
    if (!mounted) return;
    if (inBuildPhase || _isInBuildOrLayoutPhase) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final trimmedInput = widget.inputController.text.trim();
        final wantShow =
            widget.enabled &&
            _options.isNotEmpty &&
            widget.inputFocusNode.hasFocus &&
            normalizeArtistName(trimmedInput).isNotEmpty &&
            !kLyraSingleLineControlCharPattern.hasMatch(trimmedInput);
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

  bool _isArtistAlreadyAssigned({String? artistId, required String name}) {
    final resolvedId = (artistId ?? '').trim();
    final normalizedName = normalizeArtistName(name);
    return widget.artists.any((existing) {
      final existingId = existing.artistId.trim();
      if (resolvedId.isNotEmpty && existingId.isNotEmpty) {
        return existingId == resolvedId;
      }
      return normalizedName.isNotEmpty &&
          normalizeArtistName(existing.name) == normalizedName;
    });
  }

  void _computeOptions({bool inBuildPhase = false}) {
    if (!mounted) return;
    if (!widget.enabled) {
      _closeOptions(inBuildPhase: inBuildPhase);
      return;
    }
    final query = widget.inputController.text.trim();
    if (query.isEmpty ||
        !widget.inputFocusNode.hasFocus ||
        kLyraSingleLineControlCharPattern.hasMatch(query)) {
      _closeOptions(inBuildPhase: inBuildPhase);
      return;
    }

    final qNorm = normalizeArtistName(query);
    if (qNorm.isEmpty) {
      _closeOptions(inBuildPhase: inBuildPhase);
      return;
    }
    final computed = <_ArtistSuggestionOption>[];
    final seenKeys = <String>{};
    var hasExactMatch = false;

    // 1. Canonical artist matches (Unicode-normalized matching & deduplication)
    final artistById = <String, Artist>{};
    for (final artist in widget.availableArtists) {
      final trimmedId = artist.id.trim();
      if (trimmedId.isNotEmpty) {
        artistById[trimmedId] = artist;
      }
      final name = artist.name.trim();
      if (name.isEmpty) continue;
      final norm = normalizeArtistName(name);
      if (norm.isEmpty) continue;
      if (norm == qNorm) hasExactMatch = true;
      if (_isArtistAlreadyAssigned(artistId: trimmedId, name: name)) continue;
      final artistKey = trimmedId.isNotEmpty ? 'id:$trimmedId' : 'name:$norm';
      if (norm.contains(qNorm) && seenKeys.add(artistKey)) {
        computed.add(
          _ArtistSuggestionOption(
            artistId: trimmedId.isNotEmpty ? trimmedId : null,
            canonicalName: name,
          ),
        );
      }
    }

    // Also prevent offering "Create" if the exact normalized name is already assigned.
    if (!hasExactMatch &&
        widget.artists.any((a) => normalizeArtistName(a.name) == qNorm)) {
      hasExactMatch = true;
    }

    // 2. Alias matches (showing canonical artist target)
    for (final alias in widget.availableAliases) {
      final aliasName = alias.aliasName.trim();
      if (aliasName.isEmpty) continue;
      final aliasNorm = normalizeArtistName(aliasName);
      if (aliasNorm.isEmpty) continue;
      final aliasArtistId = alias.artistId.trim();
      final canonical = alias.artistName.trim().isNotEmpty
          ? alias.artistName.trim()
          : (artistById[aliasArtistId]?.name.trim() ?? '');
      if (canonical.isEmpty) continue;
      if (aliasNorm == qNorm) hasExactMatch = true;
      if (_isArtistAlreadyAssigned(artistId: aliasArtistId, name: canonical)) {
        continue;
      }
      if (aliasNorm.contains(qNorm)) {
        // Deduplicate by target artist identity + normalized alias name.
        final aliasTarget = aliasArtistId.isNotEmpty
            ? 'id:$aliasArtistId'
            : 'name:${normalizeArtistName(canonical)}';
        final aliasKey = 'alias:$aliasTarget:$aliasNorm';
        if (seenKeys.add(aliasKey)) {
          computed.add(
            _ArtistSuggestionOption(
              artistId: aliasArtistId.isNotEmpty ? aliasArtistId : null,
              canonicalName: canonical,
              matchedAlias: aliasName,
            ),
          );
        }
      }
    }

    if (!hasExactMatch) {
      computed.add(
        _ArtistSuggestionOption(canonicalName: query, isCreate: true),
      );
    }

    // Add concise ID disambiguators whenever multiple non-create candidates
    // share the same visible label (e.g. homonym canonical artists).
    final collisionGroups = <String, List<int>>{};
    for (var i = 0; i < computed.length; i++) {
      final option = computed[i];
      if (option.isCreate) continue;
      final groupKey = option.matchedAlias != null
          ? 'alias:${normalizeArtistName(option.matchedAlias!)}->${normalizeArtistName(option.canonicalName)}'
          : 'canonical:${normalizeArtistName(option.canonicalName)}';
      collisionGroups.putIfAbsent(groupKey, () => <int>[]).add(i);
    }
    for (final indices in collisionGroups.values) {
      if (indices.length <= 1) continue;
      final shortTags = <int, String>{};
      final tagCounts = <String, int>{};
      for (final idx in indices) {
        final id = (computed[idx].artistId ?? '').trim();
        if (id.isEmpty) continue;
        final prefix = id.length <= 8 ? id : id.substring(0, 8);
        shortTags[idx] = prefix;
        tagCounts[prefix] = (tagCounts[prefix] ?? 0) + 1;
      }
      for (final idx in indices) {
        final id = (computed[idx].artistId ?? '').trim();
        if (id.isEmpty) continue;
        final prefix = shortTags[idx]!;
        final tag = (tagCounts[prefix] ?? 0) > 1 ? '#$id' : '#$prefix';
        computed[idx] = computed[idx].withDisambiguator(tag);
      }
    }

    // Preserve explicit keyboard selection if the highlighted option still exists.
    final previousHighlightedKey =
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

  void _scrollHighlightedIntoView() {
    if (!_overlayScrollController.hasClients || _options.isEmpty) return;
    final position = _overlayScrollController.position;
    final itemTop = _highlightedIndex * _estimatedOptionExtent;
    final itemBottom = itemTop + _estimatedOptionExtent;
    final viewportTop = position.pixels;
    final viewportBottom = viewportTop + position.viewportDimension;
    if (itemTop < viewportTop) {
      _overlayScrollController.jumpTo(
        itemTop.clamp(position.minScrollExtent, position.maxScrollExtent),
      );
    } else if (itemBottom > viewportBottom) {
      final target = itemBottom - position.viewportDimension;
      _overlayScrollController.jumpTo(
        target.clamp(position.minScrollExtent, position.maxScrollExtent),
      );
    }
  }

  void _addArtist({String? artistId, required String name}) {
    if (!widget.enabled) return;
    final trimmed = name.trim();
    final normalizedTrimmed = normalizeArtistName(trimmed);
    if (trimmed.isEmpty ||
        normalizedTrimmed.isEmpty ||
        kLyraSingleLineControlCharPattern.hasMatch(trimmed)) {
      return;
    }

    final resolvedId = (artistId ?? '').trim();
    final alreadyPresent = _isArtistAlreadyAssigned(
      artistId: resolvedId,
      name: trimmed,
    );

    if (!alreadyPresent) {
      final next = [
        ...widget.artists,
        TrackArtistCredit(
          artistId: resolvedId,
          name: trimmed,
          role: 'main',
          position: widget.artists.length,
        ),
      ];
      widget.onChanged(_reindexPositions(next));
    }

    widget.inputController.clear();
    _closeOptions();
  }

  void _selectOption(_ArtistSuggestionOption option) {
    _addArtist(artistId: option.artistId, name: option.canonicalName);
  }

  void _commitCurrentInput({bool fromKeyboardEnter = false}) {
    final raw = widget.inputController.text.trim();
    final normalizedRaw = normalizeArtistName(raw);
    if (raw.isEmpty ||
        normalizedRaw.isEmpty ||
        kLyraSingleLineControlCharPattern.hasMatch(raw)) {
      return;
    }

    if (fromKeyboardEnter &&
        _hasExplicitKeyboardSelection &&
        _options.isNotEmpty &&
        _highlightedIndex >= 0 &&
        _highlightedIndex < _options.length) {
      _selectOption(_options[_highlightedIndex]);
      return;
    }

    // Try exact canonical or unique alias resolution locally.
    final exactArtists = widget.availableArtists.where((a) {
      final name = a.name.trim();
      return name.isNotEmpty && normalizeArtistName(name) == normalizedRaw;
    }).toList();
    if (exactArtists.length == 1) {
      _addArtist(
        artistId: exactArtists.first.id.trim(),
        name: exactArtists.first.name.trim(),
      );
      return;
    }
    if (exactArtists.length > 1) {
      // Keep autocomplete overlay open so the user can disambiguate homonyms.
      _computeOptions();
      return;
    }

    final matchingAliases = widget.availableAliases
        .where((a) => normalizeArtistName(a.aliasName) == normalizedRaw)
        .toList();
    if (matchingAliases.isNotEmpty) {
      final resolvedTargets = <String, ({String artistId, String canonical})>{};
      for (final alias in matchingAliases) {
        final aliasArtistId = alias.artistId.trim();
        final canonical = alias.artistName.trim().isNotEmpty
            ? alias.artistName.trim()
            : (widget.availableArtists
                      .where((a) => a.id.trim() == aliasArtistId)
                      .firstOrNull
                      ?.name
                      .trim() ??
                  '');
        if (canonical.isEmpty) continue;
        final targetKey = aliasArtistId.isNotEmpty
            ? 'id:$aliasArtistId'
            : 'name:${normalizeArtistName(canonical)}';
        resolvedTargets.putIfAbsent(
          targetKey,
          () => (artistId: aliasArtistId, canonical: canonical),
        );
      }
      if (resolvedTargets.length > 1) {
        // Ambiguous alias maps to multiple canonical artists: require explicit pick.
        _computeOptions();
        return;
      }
      if (resolvedTargets.length == 1) {
        final target = resolvedTargets.values.first;
        _addArtist(artistId: target.artistId, name: target.canonical);
        return;
      }
    }

    _addArtist(name: raw);
  }

  List<TrackArtistCredit> _reindexPositions(List<TrackArtistCredit> list) {
    return [
      for (var i = 0; i < list.length; i++) list[i].copyWith(position: i),
    ];
  }

  void _updateRole(int index, String newRole) {
    if (!widget.enabled) return;
    if (index < 0 || index >= widget.artists.length) return;
    final normalizedRole = newRole.trim().toLowerCase();
    final safeRole = ArtistRoleConstants.isValidRole(normalizedRole)
        ? normalizedRole
        : 'main';
    final next = List<TrackArtistCredit>.from(widget.artists);
    next[index] = next[index].copyWith(role: safeRole);
    widget.onChanged(_reindexPositions(next));
  }

  void _moveArtist(int fromIndex, int toIndex) {
    if (!widget.enabled) return;
    if (fromIndex < 0 ||
        fromIndex >= widget.artists.length ||
        toIndex < 0 ||
        toIndex >= widget.artists.length ||
        fromIndex == toIndex) {
      return;
    }
    final next = List<TrackArtistCredit>.from(widget.artists);
    final moved = next.removeAt(fromIndex);
    next.insert(toIndex, moved);
    widget.onChanged(_reindexPositions(next));
  }

  void _removeArtist(int index) {
    if (!widget.enabled) return;
    if (index < 0 || index >= widget.artists.length) return;
    final next = List<TrackArtistCredit>.from(widget.artists)..removeAt(index);
    widget.onChanged(_reindexPositions(next));
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (!widget.enabled || !widget.inputFocusNode.hasFocus) {
      return KeyEventResult.ignored;
    }
    final composing = widget.inputController.value.composing;
    if (composing.isValid && !composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape &&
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
      _scrollHighlightedIntoView();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp && _options.isNotEmpty) {
      setState(() {
        _highlightedIndex = _hasExplicitKeyboardSelection
            ? (_highlightedIndex - 1 + _options.length) % _options.length
            : _options.length - 1;
        _hasExplicitKeyboardSelection = true;
      });
      _scrollHighlightedIntoView();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      final trimmedInput = widget.inputController.text.trim();
      if (normalizeArtistName(trimmedInput).isNotEmpty &&
          !kLyraSingleLineControlCharPattern.hasMatch(trimmedInput)) {
        _commitCurrentInput(fromKeyboardEnter: true);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  Widget _buildOverlay(BuildContext context) {
    final tokens = widget.tokens;
    if (_options.isEmpty) return const SizedBox.shrink();
    final perf =
        LyraDesignSystemScope.maybeOf(context)?.performance ??
        const LyraPerformanceConfig.high();
    final overlayWidth = _fieldWidth.isFinite && _fieldWidth > 0
        ? _fieldWidth
        : 260.0;

    return CompositedTransformFollower(
      link: _layerLink,
      showWhenUnlinked: false,
      targetAnchor: Alignment.bottomLeft,
      followerAnchor: Alignment.topLeft,
      offset: const Offset(0, LyraSpacing.xs),
      child: Align(
        alignment: Alignment.topLeft,
        child: TapRegion(
          groupId: _tapRegionGroupId,
          child: SizedBox(
            width: overlayWidth,
            child: Container(
              key: const Key('inspector_artist_autocomplete_overlay'),
              constraints: const BoxConstraints(maxHeight: _overlayMaxHeight),
              decoration: BoxDecoration(
                color: tokens.card,
                borderRadius: BorderRadius.circular(LyraRadius.md),
                border: Border.all(color: tokens.border),
                boxShadow: perf.shadows([
                  BoxShadow(
                    color: tokens.isDark
                        ? LyraColors.charcoal950.withValues(alpha: 0.4)
                        : LyraColors.zinc950.withValues(alpha: 0.14),
                    blurRadius: 12.0,
                    offset: const Offset(0, LyraSpacing.xs),
                  ),
                ]),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(LyraRadius.md),
                child: ListView.builder(
                  controller: _overlayScrollController,
                  padding: const EdgeInsets.symmetric(vertical: LyraSpacing.xs),
                  shrinkWrap: true,
                  itemCount: _options.length,
                  itemBuilder: (context, index) {
                    final option = _options[index];
                    final isHighlighted =
                        _hasExplicitKeyboardSelection &&
                        index == _highlightedIndex;
                    final optionKey = option.isCreate
                        ? Key(
                            'autocomplete_option_create_${option.canonicalName}',
                          )
                        : (option.matchedAlias != null
                              ? Key(
                                  'inspector_artist_alias_option_${(option.artistId?.isNotEmpty ?? false) ? option.artistId! : option.canonicalName}_${option.matchedAlias}',
                                )
                              : Key(
                                  'inspector_artist_option_${(option.artistId?.isNotEmpty ?? false) ? option.artistId! : option.canonicalName}',
                                ));
                    return _ArtistSuggestionTile(
                      optionKey: optionKey,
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
    );
  }

  Widget _buildArtistRow(
    BuildContext context,
    int index,
    TrackArtistCredit credit,
    double availableWidth,
    bool isCompactWidth,
  ) {
    final tokens = widget.tokens;
    final canMoveUp = index > 0;
    final canMoveDown = index < widget.artists.length - 1;
    final normalizedRole = credit.role.trim().toLowerCase();
    final currentRole = ArtistRoleConstants.isValidRole(normalizedRole)
        ? normalizedRole
        : 'main';
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final baseSelectWidth = isCompactWidth ? 112.0 : 108.0;
    final scaledSelectWidth = baseSelectWidth * textScale.clamp(1.0, 1.35);
    final maxSafeWidth = math.max(
      88.0,
      availableWidth - (LyraSpacing.sm * 2) - 4.0,
    );
    final selectWidth = math.min(scaledSelectWidth, maxSafeWidth);

    final roleSelect = Semantics(
      label: 'Role for ${credit.name}',
      child: SizedBox(
        width: selectWidth,
        child: LyraSelect<String>(
          key: Key('inspector_artist_role_$index'),
          value: currentRole,
          enabled: widget.enabled,
          placeholder: 'Role',
          popoverWidth: math.max(132.0, selectWidth),
          items: ArtistRoleConstants.orderedRoles
              .map(
                (r) => LyraSelectItem<String>(
                  value: r,
                  label: ArtistRoleConstants.labelOf(r),
                ),
              )
              .toList(growable: false),
          onChanged: (nextRole) {
            if (nextRole != currentRole) {
              _updateRole(index, nextRole);
            }
          },
        ),
      ),
    );

    final actionButtons = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _CompactIconAction(
          buttonKey: Key('inspector_artist_move_up_$index'),
          icon: LucideIcons.chevronUp,
          tooltip: 'Move up',
          semanticLabel: 'Move ${credit.name} up',
          enabled: widget.enabled && canMoveUp,
          tokens: tokens,
          onTap: () => _moveArtist(index, index - 1),
        ),
        _CompactIconAction(
          buttonKey: Key('inspector_artist_move_down_$index'),
          icon: LucideIcons.chevronDown,
          tooltip: 'Move down',
          semanticLabel: 'Move ${credit.name} down',
          enabled: widget.enabled && canMoveDown,
          tokens: tokens,
          onTap: () => _moveArtist(index, index + 1),
        ),
        _CompactIconAction(
          buttonKey: Key('inspector_artist_remove_$index'),
          icon: LucideIcons.x,
          tooltip: 'Remove artist',
          semanticLabel: 'Remove ${credit.name}',
          enabled: widget.enabled,
          destructiveOnHover: true,
          tokens: tokens,
          onTap: () => _removeArtist(index),
        ),
      ],
    );

    final nameSection = Row(
      children: [
        Icon(LucideIcons.user, size: 13.0, color: tokens.textMuted),
        const SizedBox(width: LyraSpacing.sm),
        Expanded(
          child: Text(
            credit.name,
            key: Key('inspector_artist_name_$index'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: LyraTypography.small(
              tokens,
            ).copyWith(color: tokens.text, fontWeight: FontWeight.w500),
          ),
        ),
      ],
    );

    return Container(
      key: Key('inspector_artist_row_$index'),
      margin: const EdgeInsets.only(bottom: LyraSpacing.sm),
      padding: const EdgeInsets.symmetric(
        horizontal: LyraSpacing.sm,
        vertical: LyraSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: tokens.muted.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(LyraRadius.md),
        border: Border.all(color: tokens.border),
      ),
      child: isCompactWidth
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                nameSection,
                const SizedBox(height: LyraSpacing.sm),
                Wrap(
                  spacing: LyraSpacing.xs,
                  runSpacing: LyraSpacing.xs,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [roleSelect, actionButtons],
                ),
              ],
            )
          : Row(
              children: [
                Expanded(child: nameSection),
                const SizedBox(width: LyraSpacing.sm),
                roleSelect,
                const SizedBox(width: LyraSpacing.xs),
                actionButtons,
              ],
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 320.0;
        final textScale = MediaQuery.textScalerOf(context).scale(1.0);
        final isCompactWidth =
            availableWidth < 310.0 ||
            (textScale > 1.25 && availableWidth < 380.0);
        return Column(
          key: const Key('inspector_multi_artist_editor'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.isLoading && widget.artists.isEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: LyraSpacing.sm),
                child: Text(
                  'Loading artists…',
                  style: LyraTypography.small(
                    tokens,
                  ).copyWith(color: tokens.textMuted),
                ),
              )
            else if (widget.artists.isEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: LyraSpacing.sm),
                child: Text(
                  'No artists assigned',
                  key: const Key('inspector_artists_empty_label'),
                  style: LyraTypography.small(
                    tokens,
                  ).copyWith(color: tokens.textMuted),
                ),
              )
            else
              for (var i = 0; i < widget.artists.length; i++)
                _buildArtistRow(
                  context,
                  i,
                  widget.artists[i],
                  availableWidth,
                  isCompactWidth,
                ),
            TapRegion(
              groupId: _tapRegionGroupId,
              onTapOutside: (_) => _closeOptions(),
              child: LayoutBuilder(
                builder: (context, inputConstraints) {
                  final measuredWidth =
                      inputConstraints.maxWidth.isFinite &&
                          inputConstraints.maxWidth > 0
                      ? inputConstraints.maxWidth
                      : 260.0;
                  if (measuredWidth != _fieldWidth) {
                    _fieldWidth = measuredWidth;
                    if (_overlayController.isShowing) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted && _overlayController.isShowing) {
                          setState(() {});
                        }
                      });
                    }
                  }
                  return CompositedTransformTarget(
                    link: _layerLink,
                    child: OverlayPortal(
                      controller: _overlayController,
                      overlayChildBuilder: _buildOverlay,
                      child: Row(
                        children: [
                          Expanded(
                            child: Focus(
                              onKeyEvent: _handleKeyEvent,
                              child: LyraInput(
                                key: const Key('inspector_edit_artist_input'),
                                controller: widget.inputController,
                                focusNode: widget.inputFocusNode,
                                enabled: widget.enabled,
                                groupId: _tapRegionGroupId,
                                placeholder: 'Add artist or alias…',
                                onSubmitted: (_) => _commitCurrentInput(
                                  fromKeyboardEnter: true,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: LyraSpacing.sm),
                          ValueListenableBuilder<TextEditingValue>(
                            valueListenable: widget.inputController,
                            builder: (context, value, _) {
                              final trimmed = value.text.trim();
                              final canAdd =
                                  widget.enabled &&
                                  normalizeArtistName(trimmed).isNotEmpty &&
                                  !kLyraSingleLineControlCharPattern.hasMatch(
                                    trimmed,
                                  );
                              return LyraButton.secondary(
                                key: const Key('inspector_add_artist_button'),
                                size: LyraButtonSize.sm,
                                leading: const Icon(
                                  LucideIcons.plus,
                                  size: 13.0,
                                ),
                                onPressed: canAdd ? _commitCurrentInput : null,
                                child: const Text('Add'),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

class _CompactIconAction extends StatefulWidget {
  final Key buttonKey;
  final IconData icon;
  final String tooltip;
  final String? semanticLabel;
  final bool enabled;
  final bool destructiveOnHover;
  final LyraThemeTokens tokens;
  final VoidCallback onTap;

  const _CompactIconAction({
    required this.buttonKey,
    required this.icon,
    required this.tooltip,
    required this.enabled,
    required this.tokens,
    required this.onTap,
    this.semanticLabel,
    this.destructiveOnHover = false,
  });

  @override
  State<_CompactIconAction> createState() => _CompactIconActionState();
}

class _CompactIconActionState extends State<_CompactIconAction> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final Color iconColor;
    if (!widget.enabled) {
      iconColor = tokens.textMuted.withValues(alpha: 0.35);
    } else if ((_hovered || _focused) && widget.destructiveOnHover) {
      iconColor = tokens.destructive;
    } else if (_hovered || _focused) {
      iconColor = tokens.text;
    } else {
      iconColor = tokens.textMuted;
    }

    return LyraTooltip(
      message: widget.tooltip,
      excludeFromSemantics: true,
      child: Semantics(
        key: widget.buttonKey,
        container: true,
        button: true,
        enabled: widget.enabled,
        label: widget.semanticLabel ?? widget.tooltip,
        onTap: widget.enabled ? widget.onTap : null,
        child: FocusableActionDetector(
          enabled: widget.enabled,
          mouseCursor: widget.enabled
              ? SystemMouseCursors.click
              : SystemMouseCursors.basic,
          onShowHoverHighlight: (hovered) {
            if (mounted && _hovered != hovered) {
              setState(() => _hovered = hovered);
            }
          },
          onShowFocusHighlight: (focused) {
            if (mounted && _focused != focused) {
              setState(() => _focused = focused);
            }
          },
          shortcuts: const <ShortcutActivator, Intent>{
            SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
            SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
            SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
          },
          actions: <Type, Action<Intent>>{
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                if (widget.enabled) widget.onTap();
                return null;
              },
            ),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.enabled ? widget.onTap : null,
            child: Container(
              width: LyraSpacing.xl,
              height: LyraSpacing.xl,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(LyraRadius.sm),
                border: _focused
                    ? tokens.focusedRingBorder()
                    : tokens.unfocusedRingBorder(),
              ),
              child: Center(
                child: Icon(widget.icon, size: 13.5, color: iconColor),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ArtistSuggestionTile extends StatefulWidget {
  final Key optionKey;
  final _ArtistSuggestionOption option;
  final bool isHighlighted;
  final LyraThemeTokens tokens;
  final VoidCallback onTap;

  const _ArtistSuggestionTile({
    required this.optionKey,
    required this.option,
    required this.isHighlighted,
    required this.tokens,
    required this.onTap,
  });

  @override
  State<_ArtistSuggestionTile> createState() => _ArtistSuggestionTileState();
}

class _ArtistSuggestionTileState extends State<_ArtistSuggestionTile> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final option = widget.option;
    final hasDisambiguator =
        option.disambiguator != null && option.disambiguator!.isNotEmpty;

    return Semantics(
      key: widget.optionKey,
      container: true,
      button: true,
      selected: widget.isHighlighted,
      label: option.displayLabel,
      onTap: widget.onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) {
          if (mounted && !_isHovered) {
            setState(() => _isHovered = true);
          }
        },
        onExit: (_) {
          if (mounted && _isHovered) {
            setState(() => _isHovered = false);
          }
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: LyraSpacing.sm,
              vertical: LyraSpacing.sm,
            ),
            color: tokens.itemBackground(
              isSelected: widget.isHighlighted,
              isHovered: _isHovered,
            ),
            child: Row(
              children: [
                Icon(
                  option.isCreate
                      ? LucideIcons.plus
                      : (option.matchedAlias != null
                            ? LucideIcons.atSign
                            : LucideIcons.user),
                  size: 13.0,
                  color: option.isCreate ? tokens.primary : tokens.textMuted,
                ),
                const SizedBox(width: LyraSpacing.sm),
                Expanded(
                  child: option.matchedAlias != null
                      ? Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: option.matchedAlias,
                                style: LyraTypography.small(tokens).copyWith(
                                  color: tokens.text,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              TextSpan(
                                text: ' → ${option.canonicalName}',
                                style: LyraTypography.small(
                                  tokens,
                                ).copyWith(color: tokens.textMuted),
                              ),
                              if (hasDisambiguator)
                                TextSpan(
                                  text: ' (${option.disambiguator})',
                                  style: LyraTypography.small(
                                    tokens,
                                  ).copyWith(color: tokens.textMuted),
                                ),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        )
                      : hasDisambiguator && !option.isCreate
                      ? Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: option.canonicalName,
                                style: LyraTypography.small(
                                  tokens,
                                ).copyWith(color: tokens.text),
                              ),
                              TextSpan(
                                text: ' (${option.disambiguator})',
                                style: LyraTypography.small(
                                  tokens,
                                ).copyWith(color: tokens.textMuted),
                              ),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        )
                      : Text(
                          option.displayLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: LyraTypography.small(tokens).copyWith(
                            color: option.isCreate
                                ? tokens.primary
                                : tokens.text,
                            fontWeight: option.isCreate
                                ? FontWeight.w600
                                : FontWeight.normal,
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
