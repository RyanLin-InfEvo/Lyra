// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../design_system/contracts/lyra_contracts.dart';
import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_button.dart';
import '../../design_system/widgets/lyra_tooltip.dart';
import '../cas_pool/controllers/cas_controller.dart';
import '../common/context_menu_coordinator.dart';
import '../common/entity_context_menu.dart';
import '../models/playlist.dart';
import '../models/tag.dart';

export '../cas_pool/controllers/cas_controller.dart' show CasTab;

/// Navigation tabs available in Lyra Desktop.
enum AppTab {
  tracks,
  works,
  albums,
  artists,
  playlists,
  tags,
  import,
  casStorage,
  settings,
  about,
}

/// Collapsible desktop sidebar navigation with Library, Playlists, Tags, and System sections.
class LyraSidebar extends StatefulWidget {
  final AppTab currentTab;
  final ValueChanged<AppTab> onTabSelected;
  final bool isCollapsed;
  final VoidCallback? onToggleCollapse;
  final List<Playlist> playlists;
  final String? selectedPlaylistId;
  final ValueChanged<Playlist>? onPlaylistSelected;
  final VoidCallback? onPlaylistsHeaderSelected;
  final ValueChanged<Playlist>? onPlayNextPlaylist;
  final ValueChanged<Playlist>? onAddToQueuePlaylist;
  final ValueChanged<Playlist>? onManagePlaylistTags;
  final ValueChanged<Playlist>? onEditPlaylist;
  final ValueChanged<Playlist>? onDeletePlaylist;
  final List<Tag> tags;
  final String? selectedTagId;
  final Iterable<String>? selectedTagIds;
  final ValueChanged<Tag>? onTagSelected;
  final VoidCallback? onTagsHeaderSelected;
  final ValueChanged<Tag>? onEditTag;
  final ValueChanged<Tag>? onDeleteTag;
  final CasTab selectedCasTab;
  final ValueChanged<CasTab>? onCasSubTabSelected;
  final VoidCallback? onCasHeaderSelected;
  final bool defaultCasExpanded;
  final VoidCallback? onSettingsPressed;
  final bool defaultPlaylistsExpanded;
  final bool defaultTagsExpanded;
  final double expandedWidth;
  final bool? showRightBorder;
  final ValueChanged<double>? onResizeDelta;
  final VoidCallback? onResizeStart;
  final VoidCallback? onResizeEnd;
  final VoidCallback? onResetWidth;
  final bool isResizing;
  final int pendingImportCount;

  const LyraSidebar({
    super.key,
    required this.currentTab,
    required this.onTabSelected,
    required this.isCollapsed,
    this.onToggleCollapse,
    this.playlists = const [],
    this.selectedPlaylistId,
    this.onPlaylistSelected,
    this.onPlaylistsHeaderSelected,
    this.onPlayNextPlaylist,
    this.onAddToQueuePlaylist,
    this.onManagePlaylistTags,
    this.onEditPlaylist,
    this.onDeletePlaylist,
    this.tags = const [],
    this.selectedTagId,
    this.selectedTagIds,
    this.onTagSelected,
    this.onTagsHeaderSelected,
    this.onEditTag,
    this.onDeleteTag,
    this.selectedCasTab = CasTab.storageOverview,
    this.onCasSubTabSelected,
    this.onCasHeaderSelected,
    this.defaultCasExpanded = false,
    this.onSettingsPressed,
    this.defaultPlaylistsExpanded = true,
    this.defaultTagsExpanded = true,
    this.expandedWidth = 210.0,
    this.showRightBorder,
    this.onResizeDelta,
    this.onResizeStart,
    this.onResizeEnd,
    this.onResetWidth,
    this.isResizing = false,
    this.pendingImportCount = 0,
  });

  @override
  State<LyraSidebar> createState() => _LyraSidebarState();
}

class _LyraSidebarState extends State<LyraSidebar>
    with SingleTickerProviderStateMixin {
  late bool _isPlaylistsExpanded;
  late bool _isTagsExpanded;
  late bool _isCasExpanded;
  bool _isDragging = false;
  bool _disableAnimations = false;

  late final AnimationController _expandController;
  late final CurvedAnimation _expandAnimation;

  Map<String, List<Tag>> _cachedGroupedTags = const {};
  List<String> _cachedSortedGroupKeys = const [];
  List<Tag> _lastTagsSnapshot = const [];

  @override
  void initState() {
    super.initState();
    _isPlaylistsExpanded = widget.defaultPlaylistsExpanded;
    _isTagsExpanded = widget.defaultTagsExpanded;
    _isCasExpanded = widget.defaultCasExpanded;

    _expandController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
      value: widget.isCollapsed ? 0.0 : 1.0,
    );
    _expandAnimation = CurvedAnimation(
      parent: _expandController,
      curve: Curves.easeInOutCubic,
    );

    _recomputeTagGroups();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final systemDisable = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final perf =
        LyraDesignSystemScope.maybeOf(context)?.performance ??
        const LyraPerformanceConfig.high();
    final nextDuration = perf.duration(
      const Duration(milliseconds: 200),
      systemDisableAnimations: systemDisable,
    );
    _disableAnimations = nextDuration == Duration.zero;
    if (!_disableAnimations && _expandController.duration != nextDuration) {
      _expandController.duration = nextDuration;
    }
    if (_disableAnimations && _expandController.isAnimating) {
      _expandController.value = widget.isCollapsed ? 0.0 : 1.0;
    }
  }

  void _recomputeTagGroups() {
    _lastTagsSnapshot = List<Tag>.of(widget.tags);
    if (widget.tags.isEmpty) {
      _cachedGroupedTags = const {};
      _cachedSortedGroupKeys = const [];
      return;
    }

    final Map<String, List<Tag>> groupedTags = {};
    for (final tag in widget.tags) {
      if (tag.subTagName.trim().isEmpty) continue;
      groupedTags.putIfAbsent(tag.groupName, () => []).add(tag);
    }

    final sortedKeys = groupedTags.keys.toList()..sort();
    for (final tags in groupedTags.values) {
      tags.sort((a, b) => a.subTagName.compareTo(b.subTagName));
    }

    _cachedGroupedTags = groupedTags;
    _cachedSortedGroupKeys = sortedKeys;
  }

  @override
  void didUpdateWidget(covariant LyraSidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(_lastTagsSnapshot, widget.tags)) {
      _recomputeTagGroups();
    }
    if (_isDragging && (widget.isCollapsed || widget.onResizeDelta == null)) {
      _isDragging = false;
      final onResizeEnd = widget.onResizeEnd;
      if (onResizeEnd != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            onResizeEnd();
          }
        });
      }
    }
    final isResizing = _isDragging || widget.isResizing;
    if (widget.isCollapsed != oldWidget.isCollapsed) {
      if (isResizing || _disableAnimations) {
        _expandController.value = widget.isCollapsed ? 0.0 : 1.0;
      } else if (widget.isCollapsed) {
        _expandController.reverse();
      } else {
        _expandController.forward();
      }
    } else if ((isResizing || _disableAnimations) &&
        _expandController.isAnimating) {
      _expandController.value = widget.isCollapsed ? 0.0 : 1.0;
    }
  }

  @override
  void dispose() {
    _expandAnimation.dispose();
    _expandController.dispose();
    super.dispose();
  }

  Widget _buildCollapsibleBlock({
    required bool showExpandedContent,
    required Widget child,
  }) {
    if (!showExpandedContent) {
      return const SizedBox.shrink();
    }
    final t = _expandAnimation.value.clamp(0.0, 1.0);
    return IgnorePointer(
      ignoring: widget.isCollapsed,
      child: ExcludeFocus(
        excluding: widget.isCollapsed,
        child: ExcludeSemantics(
          excluding: widget.isCollapsed,
          child: ClipRect(
            child: Align(
              alignment: Alignment.topLeft,
              heightFactor: t,
              child: Opacity(opacity: t, child: child),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;

    final hasBorder = widget.showRightBorder ?? true;
    final isResizing = _isDragging || widget.isResizing;
    final effectiveExpandedWidth = widget.expandedWidth < 64.0
        ? 64.0
        : widget.expandedWidth;

    return AnimatedBuilder(
      animation: _expandAnimation,
      builder: (context, _) {
        final t = _expandAnimation.value.clamp(0.0, 1.0);
        final animatedWidth = ui.lerpDouble(64.0, effectiveExpandedWidth, t)!;
        final showExpandedContent =
            !widget.isCollapsed || _expandController.value > 0.0;
        final borderDeduction = hasBorder ? 1.0 : 0.0;
        final innerCanvasWidth =
            (showExpandedContent ? effectiveExpandedWidth : 64.0) -
            borderDeduction;

        return SizedBox(
          width: animatedWidth,
          child: AnimatedContainer(
            duration: (isResizing || _disableAnimations)
                ? Duration.zero
                : const Duration(milliseconds: 200),
            curve: Curves.easeInOutCubic,
            child: Container(
              key: const Key('sidebar_inner_container'),
              clipBehavior: Clip.hardEdge,
              decoration: BoxDecoration(
                color: tokens.sidebar,
                border: hasBorder
                    ? Border(
                        right: BorderSide(color: tokens.border, width: 1.0),
                      )
                    : null,
              ),
              child: Stack(
                children: [
                  OverflowBox(
                    alignment: Alignment.topLeft,
                    minWidth: innerCanvasWidth,
                    maxWidth: innerCanvasWidth,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Navigation Sections
                        Expanded(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.symmetric(
                              horizontal: LyraSpacing.sm,
                              vertical: LyraSpacing.xs,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                // 1. LIBRARY SECTION
                                _buildCollapsibleBlock(
                                  showExpandedContent: showExpandedContent,
                                  child: Padding(
                                    padding: const EdgeInsets.only(
                                      left: LyraSpacing.sm,
                                      top: LyraSpacing.xs,
                                      bottom: 2.0,
                                    ),
                                    child: Text(
                                      'LIBRARY',
                                      maxLines: 1,
                                      softWrap: false,
                                      overflow: TextOverflow.clip,
                                      style: LyraTypography.small(tokens)
                                          .copyWith(
                                            color: tokens.textMuted,
                                            fontWeight: FontWeight.bold,
                                            letterSpacing: 1.0,
                                            fontSize: 10.0,
                                          ),
                                    ),
                                  ),
                                ),
                                _buildNavItem(
                                  context: context,
                                  tokens: tokens,
                                  tab: AppTab.tracks,
                                  icon: LucideIcons.listMusic,
                                  label: 'Tracks',
                                  showExpandedContent: showExpandedContent,
                                ),
                                _buildNavItem(
                                  context: context,
                                  tokens: tokens,
                                  tab: AppTab.works,
                                  icon: LucideIcons.layers,
                                  label: 'Works',
                                  showExpandedContent: showExpandedContent,
                                ),
                                _buildNavItem(
                                  context: context,
                                  tokens: tokens,
                                  tab: AppTab.albums,
                                  icon: LucideIcons.disc,
                                  label: 'Albums',
                                  showExpandedContent: showExpandedContent,
                                ),
                                _buildNavItem(
                                  context: context,
                                  tokens: tokens,
                                  tab: AppTab.artists,
                                  icon: LucideIcons.mic,
                                  label: 'Artists',
                                  showExpandedContent: showExpandedContent,
                                ),

                                // PLAYLISTS (First-class nav button with expandable sub-items)
                                _buildExpandableNavItem(
                                  context: context,
                                  tokens: tokens,
                                  tab: AppTab.playlists,
                                  icon: LucideIcons.listPlus,
                                  label: 'Playlists',
                                  isExpanded: _isPlaylistsExpanded,
                                  hasSubItems: widget.playlists.isNotEmpty,
                                  showExpandedContent: showExpandedContent,
                                  onToggle: () {
                                    setState(() {
                                      _isPlaylistsExpanded =
                                          !_isPlaylistsExpanded;
                                    });
                                  },
                                  chevronKey: const Key(
                                    'playlists_header_chevron',
                                  ),
                                  onHeaderClick:
                                      widget.onPlaylistsHeaderSelected,
                                ),
                                if (_isPlaylistsExpanded)
                                  _buildCollapsibleBlock(
                                    showExpandedContent: showExpandedContent,
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        for (final playlist in widget.playlists)
                                          _buildPlaylistItem(
                                            context: context,
                                            tokens: tokens,
                                            playlist: playlist,
                                          ),
                                      ],
                                    ),
                                  ),

                                // TAGS (First-class nav button with expandable sub-items)
                                _buildExpandableNavItem(
                                  context: context,
                                  tokens: tokens,
                                  tab: AppTab.tags,
                                  icon: LucideIcons.tag,
                                  label: 'Tags',
                                  isExpanded: _isTagsExpanded,
                                  hasSubItems: widget.tags.isNotEmpty,
                                  showExpandedContent: showExpandedContent,
                                  onToggle: () {
                                    setState(() {
                                      _isTagsExpanded = !_isTagsExpanded;
                                    });
                                  },
                                  chevronKey: const Key('tags_header_chevron'),
                                  onHeaderClick: widget.onTagsHeaderSelected,
                                ),
                                if (_isTagsExpanded)
                                  _buildCollapsibleBlock(
                                    showExpandedContent: showExpandedContent,
                                    child: _buildTagGroups(
                                      context: context,
                                      tokens: tokens,
                                    ),
                                  ),

                                const SizedBox(height: LyraSpacing.sm),

                                // 2. SYSTEM SECTION
                                _buildCollapsibleBlock(
                                  showExpandedContent: showExpandedContent,
                                  child: Padding(
                                    padding: const EdgeInsets.only(
                                      left: LyraSpacing.sm,
                                      top: LyraSpacing.xs,
                                      bottom: 2.0,
                                    ),
                                    child: Text(
                                      'SYSTEM',
                                      maxLines: 1,
                                      softWrap: false,
                                      overflow: TextOverflow.clip,
                                      style: LyraTypography.small(tokens)
                                          .copyWith(
                                            color: tokens.textMuted,
                                            fontWeight: FontWeight.bold,
                                            letterSpacing: 1.0,
                                            fontSize: 10.0,
                                          ),
                                    ),
                                  ),
                                ),
                                _buildNavItem(
                                  context: context,
                                  tokens: tokens,
                                  tab: AppTab.import,
                                  icon: LucideIcons.upload,
                                  label: 'Import',
                                  showExpandedContent: showExpandedContent,
                                  buttonKey: const Key('sidebar_nav_import'),
                                  badgeCount: widget.pendingImportCount,
                                  badgeKey: const Key(
                                    'sidebar_import_pending_badge',
                                  ),
                                ),
                                _buildExpandableNavItem(
                                  context: context,
                                  tokens: tokens,
                                  tab: AppTab.casStorage,
                                  icon: LucideIcons.hardDrive,
                                  label: 'CAS Storage',
                                  isExpanded: _isCasExpanded,
                                  hasSubItems: true,
                                  showExpandedContent: showExpandedContent,
                                  onToggle: () {
                                    setState(() {
                                      _isCasExpanded = !_isCasExpanded;
                                    });
                                  },
                                  chevronKey: const Key('cas_header_chevron'),
                                  onHeaderClick: widget.onCasHeaderSelected,
                                ),
                                if (_isCasExpanded)
                                  _buildCollapsibleBlock(
                                    showExpandedContent: showExpandedContent,
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        _buildCasSubItem(
                                          context: context,
                                          tokens: tokens,
                                          subTab: CasTab.storageOverview,
                                          label: 'Storage Overview',
                                          icon: LucideIcons.hardDrive,
                                        ),
                                        _buildCasSubItem(
                                          context: context,
                                          tokens: tokens,
                                          subTab: CasTab.databaseExplorer,
                                          label: 'Database Explorer',
                                          icon: LucideIcons.database,
                                        ),
                                        _buildCasSubItem(
                                          context: context,
                                          tokens: tokens,
                                          subTab: CasTab.backendSettings,
                                          label: 'Engine Settings',
                                          icon: LucideIcons.slidersHorizontal,
                                        ),
                                      ],
                                    ),
                                  ),
                                _buildNavItem(
                                  context: context,
                                  tokens: tokens,
                                  tab: AppTab.settings,
                                  icon: LucideIcons.settings,
                                  label: 'Settings',
                                  showExpandedContent: showExpandedContent,
                                  onPressed: widget.onSettingsPressed != null
                                      ? () {
                                          widget.onSettingsPressed!();
                                          widget.onTabSelected(AppTab.settings);
                                        }
                                      : null,
                                ),
                                _buildNavItem(
                                  context: context,
                                  tokens: tokens,
                                  tab: AppTab.about,
                                  icon: LucideIcons.info,
                                  label: 'About',
                                  showExpandedContent: showExpandedContent,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!widget.isCollapsed && widget.onResizeDelta != null)
                    Positioned(
                      right: 0,
                      top: 0,
                      bottom: 0,
                      width: 6.0,
                      child: MouseRegion(
                        cursor: SystemMouseCursors.resizeLeftRight,
                        child: GestureDetector(
                          key: const Key('sidebar_resize_handle'),
                          behavior: HitTestBehavior.translucent,
                          onHorizontalDragStart: (_) {
                            setState(() {
                              _isDragging = true;
                              if (_expandController.isAnimating) {
                                _expandController.value = widget.isCollapsed
                                    ? 0.0
                                    : 1.0;
                              }
                            });
                            widget.onResizeStart?.call();
                          },
                          onHorizontalDragUpdate: (details) =>
                              widget.onResizeDelta?.call(details.delta.dx),
                          onHorizontalDragEnd: (_) {
                            setState(() => _isDragging = false);
                            widget.onResizeEnd?.call();
                          },
                          onHorizontalDragCancel: () {
                            setState(() => _isDragging = false);
                            widget.onResizeEnd?.call();
                          },
                          onDoubleTap: widget.onResetWidth,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildExpandableNavItem({
    required BuildContext context,
    required LyraThemeTokens tokens,
    required AppTab tab,
    required IconData icon,
    required String label,
    required bool isExpanded,
    required bool hasSubItems,
    required bool showExpandedContent,
    required VoidCallback onToggle,
    required Key chevronKey,
    VoidCallback? onHeaderClick,
  }) {
    final isSelected = widget.currentTab == tab;
    final t = _expandAnimation.value.clamp(0.0, 1.0);
    final collapsedLeftPadding = (widget.showRightBorder ?? true) ? 15.5 : 16.0;
    final effectiveExpandedWidth = widget.expandedWidth < 64.0
        ? 64.0
        : widget.expandedWidth;
    final maxSafeRightPadding = (effectiveExpandedWidth - 68.0).clamp(
      0.0,
      28.0,
    );
    final expandedRightPadding = hasSubItems
        ? maxSafeRightPadding
        : LyraSpacing.sm;
    final buttonPadding = EdgeInsets.only(
      left: ui.lerpDouble(collapsedLeftPadding, LyraSpacing.sm, t)!,
      right: ui.lerpDouble(0.0, expandedRightPadding, t)!,
      top: LyraSpacing.xs,
      bottom: LyraSpacing.xs,
    );

    final button = LyraButton(
      width: double.infinity,
      size: LyraButtonSize.sm,
      mainAxisAlignment: MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.center,
      variant: isSelected
          ? LyraButtonVariant.secondary
          : LyraButtonVariant.ghost,
      padding: buttonPadding,
      onPressed: onHeaderClick ?? () => widget.onTabSelected(tab),
      leading: Icon(
        icon,
        size: 16.0,
        semanticLabel: widget.isCollapsed ? label : null,
        color: isSelected ? tokens.text : tokens.textMuted,
      ),
      child: showExpandedContent
          ? Flexible(
              child: ExcludeSemantics(
                excluding: widget.isCollapsed,
                child: Opacity(
                  opacity: t,
                  child: Text(
                    label,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: LyraTypography.small(tokens).copyWith(
                      fontSize: 13.0,
                      fontWeight: isSelected
                          ? FontWeight.w600
                          : FontWeight.normal,
                      color: isSelected ? tokens.text : tokens.textMuted,
                    ),
                  ),
                ),
              ),
            )
          : null,
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.0),
      child: Stack(
        alignment: Alignment.centerRight,
        children: [
          widget.isCollapsed
              ? LyraTooltip(
                  message: label,
                  waitDuration: const Duration(milliseconds: 400),
                  child: button,
                )
              : button,
          if (hasSubItems && showExpandedContent)
            Positioned(
              right: 4.0,
              child: IgnorePointer(
                ignoring: widget.isCollapsed,
                child: ExcludeFocus(
                  excluding: widget.isCollapsed,
                  child: ExcludeSemantics(
                    excluding: widget.isCollapsed,
                    child: Opacity(
                      opacity: t,
                      child: _SidebarChevronButton(
                        chevronKey: chevronKey,
                        isExpanded: isExpanded,
                        label: label,
                        tokens: tokens,
                        onToggle: onToggle,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildNavItem({
    required BuildContext context,
    required LyraThemeTokens tokens,
    required AppTab tab,
    required IconData icon,
    required String label,
    required bool showExpandedContent,
    VoidCallback? onPressed,
    Key? buttonKey,
    int? badgeCount,
    Key? badgeKey,
  }) {
    final isSelected = widget.currentTab == tab;
    final hasBadge = badgeCount != null && badgeCount > 0;
    final t = _expandAnimation.value.clamp(0.0, 1.0);
    final tooltipLabel = hasBadge ? '$label ($badgeCount pending)' : label;
    final badgeText = hasBadge ? (badgeCount > 99 ? '99+' : '$badgeCount') : '';
    final effectiveExpandedWidth = widget.expandedWidth < 64.0
        ? 64.0
        : widget.expandedWidth;
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final showInlineBadge =
        hasBadge && effectiveExpandedWidth >= 120.0 * textScale.clamp(1.0, 2.5);
    final showCollapsedDot =
        hasBadge && (!showExpandedContent || !showInlineBadge || t < 1.0);
    final collapsedDotOpacity = (!showExpandedContent || !showInlineBadge)
        ? 1.0
        : (1.0 - t).clamp(0.0, 1.0);
    final collapsedLeftPadding = (widget.showRightBorder ?? true) ? 15.5 : 16.0;
    final buttonPadding = EdgeInsets.only(
      left: ui.lerpDouble(collapsedLeftPadding, LyraSpacing.sm, t)!,
      right: ui.lerpDouble(0.0, LyraSpacing.sm, t)!,
      top: LyraSpacing.xs,
      bottom: LyraSpacing.xs,
    );

    final leadingIcon = Icon(
      icon,
      size: 16.0,
      semanticLabel: widget.isCollapsed
          ? tooltipLabel
          : (hasBadge && !showInlineBadge ? '$badgeCount pending' : null),
      color: isSelected ? tokens.text : tokens.textMuted,
    );

    final Widget leadingWidget = showCollapsedDot
        ? Stack(
            clipBehavior: Clip.none,
            children: [
              leadingIcon,
              Positioned(
                top: -2.0,
                right: -3.0,
                child: ExcludeSemantics(
                  child: Opacity(
                    opacity: collapsedDotOpacity,
                    child: Container(
                      key: tab == AppTab.import
                          ? const Key('sidebar_import_collapsed_dot')
                          : null,
                      width: 7.0,
                      height: 7.0,
                      decoration: BoxDecoration(
                        color: tokens.primary,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isSelected ? tokens.secondary : tokens.sidebar,
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          )
        : leadingIcon;

    final button = LyraButton(
      width: double.infinity,
      size: LyraButtonSize.sm,
      mainAxisAlignment: MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.center,
      variant: isSelected
          ? LyraButtonVariant.secondary
          : LyraButtonVariant.ghost,
      padding: buttonPadding,
      onPressed: onPressed ?? () => widget.onTabSelected(tab),
      leading: leadingWidget,
      child: showExpandedContent
          ? Flexible(
              child: ExcludeSemantics(
                excluding: widget.isCollapsed,
                child: Opacity(
                  opacity: t,
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          label,
                          textAlign: TextAlign.start,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: LyraTypography.small(tokens).copyWith(
                            fontSize: 13.0,
                            fontWeight: isSelected
                                ? FontWeight.w600
                                : FontWeight.normal,
                            color: isSelected ? tokens.text : tokens.textMuted,
                          ),
                        ),
                      ),
                      if (showInlineBadge)
                        Semantics(
                          label: '$badgeCount pending',
                          excludeSemantics: true,
                          child: Container(
                            key: badgeKey,
                            margin: const EdgeInsets.only(left: LyraSpacing.xs),
                            padding: const EdgeInsets.symmetric(
                              horizontal: LyraSpacing.sm,
                              vertical: LyraSpacing.xs / 2,
                            ),
                            decoration: BoxDecoration(
                              color: tokens.primary,
                              borderRadius: LyraRadius.fullRadius,
                            ),
                            child: Text(
                              badgeText,
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.clip,
                              style: LyraTypography.small(tokens).copyWith(
                                fontSize: 11.0,
                                fontWeight: FontWeight.w600,
                                color: tokens.primaryForeground,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            )
          : null,
    );

    return Padding(
      key: buttonKey,
      padding: const EdgeInsets.symmetric(vertical: 1.0),
      child: widget.isCollapsed
          ? LyraTooltip(
              message: tooltipLabel,
              waitDuration: const Duration(milliseconds: 400),
              excludeFromSemantics: true,
              child: button,
            )
          : button,
    );
  }

  Widget _buildPlaylistItem({
    required BuildContext context,
    required LyraThemeTokens tokens,
    required Playlist playlist,
  }) {
    final isSelected =
        widget.currentTab == AppTab.playlists &&
        widget.selectedPlaylistId == playlist.id;

    return Padding(
      padding: const EdgeInsets.only(
        left: LyraSpacing.sm,
        top: 1.0,
        bottom: 1.0,
      ),
      child: LyraEntityContextMenu(
        items: [
          if (widget.onPlayNextPlaylist != null)
            ShadContextMenuItem(
              leading: const Icon(LucideIcons.listStart, size: 16.0),
              onPressed: () => widget.onPlayNextPlaylist!(playlist),
              child: const Text('Play Next'),
            ),
          if (widget.onAddToQueuePlaylist != null)
            ShadContextMenuItem(
              leading: const Icon(LucideIcons.listEnd, size: 16.0),
              onPressed: () => widget.onAddToQueuePlaylist!(playlist),
              child: const Text('Add to Queue'),
            ),
          if (widget.onManagePlaylistTags != null)
            ShadContextMenuItem(
              leading: const Icon(LucideIcons.tag, size: 16.0),
              onPressed: () => widget.onManagePlaylistTags!(playlist),
              child: const Text('Manage Tags...'),
            ),
          if (playlist.id.isNotEmpty)
            ShadContextMenuItem(
              leading: const Icon(LucideIcons.copy, size: 16.0),
              onPressed: () => copyEntityHashToClipboard(
                context,
                value: playlist.id,
                label: 'Playlist Hash',
              ),
              child: Text('Copy Hash (${shortEntityHash(playlist.id)})'),
            ),
          if (widget.onEditPlaylist != null)
            ShadContextMenuItem(
              leading: const Icon(LucideIcons.pencil, size: 16.0),
              onPressed: () => widget.onEditPlaylist!(playlist),
              child: const Text('Edit...'),
            ),
          if (widget.onDeletePlaylist != null) ...[
            buildContextMenuDivider(tokens),
            ShadContextMenuItem(
              leading: Icon(
                LucideIcons.trash2,
                size: 16.0,
                color: tokens.destructive,
              ),
              onPressed: () => widget.onDeletePlaylist!(playlist),
              child: Text(
                'Delete...',
                style: TextStyle(color: tokens.destructive),
              ),
            ),
          ],
        ],
        child: LyraButton(
          width: double.infinity,
          size: LyraButtonSize.sm,
          mainAxisAlignment: MainAxisAlignment.start,
          crossAxisAlignment: CrossAxisAlignment.center,
          variant: isSelected
              ? LyraButtonVariant.secondary
              : LyraButtonVariant.ghost,
          padding: const EdgeInsets.symmetric(
            horizontal: LyraSpacing.sm,
            vertical: LyraSpacing.xs,
          ),
          onPressed: () {
            if (widget.onPlaylistSelected != null) {
              widget.onPlaylistSelected!(playlist);
            } else {
              widget.onTabSelected(AppTab.playlists);
            }
          },
          leading: Icon(
            LucideIcons.list,
            size: 14.0,
            color: isSelected ? tokens.text : tokens.textMuted,
          ),
          child: Flexible(
            child: Text(
              playlist.displayTitle,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: LyraTypography.small(tokens).copyWith(
                fontSize: 13.0,
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                color: isSelected ? tokens.text : tokens.textMuted,
              ),
            ),
          ),
        ),
      ),
    );
  }

  bool _isTagSelected(Tag tag) {
    return (widget.selectedTagIds?.contains(tag.id) ?? false) ||
        widget.selectedTagId == tag.id;
  }

  Widget _buildTagGroups({
    required BuildContext context,
    required LyraThemeTokens tokens,
  }) {
    if (_cachedSortedGroupKeys.isEmpty) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.only(
        left: LyraSpacing.sm,
        right: LyraSpacing.xs,
        bottom: 2.0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final key in _cachedSortedGroupKeys)
            _buildTagGroup(
              context: context,
              tokens: tokens,
              groupName: key,
              groupTags: _cachedGroupedTags[key]!,
            ),
        ],
      ),
    );
  }

  Widget _buildTagGroup({
    required BuildContext context,
    required LyraThemeTokens tokens,
    required String groupName,
    required List<Tag> groupTags,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 3.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4.0, top: 2.0, bottom: 2.0),
            child: Text(
              '# $groupName',
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: LyraTypography.small(tokens).copyWith(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: tokens.textMuted,
                letterSpacing: 0.5,
              ),
            ),
          ),
          Wrap(
            spacing: 4.0,
            runSpacing: 3.0,
            children: [
              for (final tag in groupTags)
                _TagCapsuleItem(
                  tag: tag,
                  isSelected: _isTagSelected(tag),
                  tokens: tokens,
                  onSelected: widget.onTagSelected,
                  onEdit: widget.onEditTag != null
                      ? () => widget.onEditTag!(tag)
                      : null,
                  onDelete: widget.onDeleteTag != null
                      ? () => widget.onDeleteTag!(tag)
                      : null,
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCasSubItem({
    required BuildContext context,
    required LyraThemeTokens tokens,
    required CasTab subTab,
    required String label,
    required IconData icon,
  }) {
    final isSelected =
        widget.currentTab == AppTab.casStorage &&
        widget.selectedCasTab == subTab;

    return Padding(
      padding: const EdgeInsets.only(
        left: LyraSpacing.sm,
        top: 1.0,
        bottom: 1.0,
      ),
      child: LyraButton(
        width: double.infinity,
        size: LyraButtonSize.sm,
        mainAxisAlignment: MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.center,
        variant: isSelected
            ? LyraButtonVariant.secondary
            : LyraButtonVariant.ghost,
        padding: const EdgeInsets.symmetric(
          horizontal: LyraSpacing.sm,
          vertical: LyraSpacing.xs,
        ),
        onPressed: () {
          widget.onCasSubTabSelected?.call(subTab);
          if (widget.currentTab != AppTab.casStorage) {
            widget.onTabSelected(AppTab.casStorage);
          }
        },
        leading: Icon(
          icon,
          size: 14.0,
          color: isSelected ? tokens.text : tokens.textMuted,
        ),
        child: Flexible(
          child: Text(
            label,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: LyraTypography.small(tokens).copyWith(
              fontSize: 13.0,
              fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
              color: isSelected ? tokens.text : tokens.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

class _SidebarChevronButton extends StatefulWidget {
  final Key? chevronKey;
  final bool isExpanded;
  final String label;
  final LyraThemeTokens tokens;
  final VoidCallback onToggle;

  const _SidebarChevronButton({
    this.chevronKey,
    required this.isExpanded,
    required this.label,
    required this.tokens,
    required this.onToggle,
  });

  @override
  State<_SidebarChevronButton> createState() => _SidebarChevronButtonState();
}

class _SidebarChevronButtonState extends State<_SidebarChevronButton> {
  late final FocusNode _focusNode;
  bool _isFocused = false;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode(debugLabel: 'SidebarChevron_${widget.label}');
    _focusNode.addListener(_onFocusChanged);
  }

  void _onFocusChanged() {
    if (mounted && (_isFocused != _focusNode.hasFocus)) {
      setState(() {
        _isFocused = _focusNode.hasFocus;
      });
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final showFocusRing = _isFocused || _focusNode.hasFocus;
    return Semantics(
      button: true,
      label: '${widget.isExpanded ? "Collapse" : "Expand"} ${widget.label}',
      child: FocusableActionDetector(
        focusNode: _focusNode,
        mouseCursor: SystemMouseCursors.click,
        onShowFocusHighlight: (v) =>
            setState(() => _isFocused = v || _focusNode.hasFocus),
        onFocusChange: (v) =>
            setState(() => _isFocused = v || _focusNode.hasFocus),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onToggle();
              return null;
            },
          ),
        },
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        child: GestureDetector(
          key: widget.chevronKey,
          behavior: HitTestBehavior.opaque,
          onTap: widget.onToggle,
          child: Container(
            padding: const EdgeInsets.all(4.0),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(4.0),
              border: Border.all(
                color: showFocusRing
                    ? widget.tokens.primary
                    : const Color(0x00000000),
                width: 1.0,
              ),
            ),
            child: Icon(
              widget.isExpanded
                  ? LucideIcons.chevronDown
                  : LucideIcons.chevronRight,
              size: 14.0,
              color: widget.tokens.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

/// A compact, toggleable capsule tag widget adhering to Apple HIG Quiet Defaults.
///
/// Features:
/// - Fixed height (28.0) and pill border radius (`LyraRadius.fullRadius`).
/// - Zero AI-clutter: NO checkmarks or icons; visual selection indicated purely by color and weight.
/// - Unselected: Subtle secondary background, subtle border, muted text, hover highlight.
/// - Selected: Subtle translucent primary tint (`withValues(alpha: 0.15)`), primary border, primary text, bold weight.
/// - Animated container transition with `Curves.easeInOutCubic`.
class _TagCapsuleItem extends StatefulWidget {
  final Tag tag;
  final bool isSelected;
  final LyraThemeTokens tokens;
  final ValueChanged<Tag>? onSelected;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  const _TagCapsuleItem({
    required this.tag,
    required this.isSelected,
    required this.tokens,
    this.onSelected,
    this.onEdit,
    this.onDelete,
  });

  @override
  State<_TagCapsuleItem> createState() => _TagCapsuleItemState();
}

class _TagCapsuleItemState extends State<_TagCapsuleItem> {
  bool _isHovered = false;
  bool _isFocused = false;

  void _activate() {
    widget.onSelected?.call(widget.tag);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final isSelected = widget.isSelected;
    final disableAnimations =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    final backgroundColor = isSelected
        ? (_isHovered
              ? tokens.primary.withValues(alpha: tokens.isDark ? 0.22 : 0.10)
              : tokens.primary.withValues(alpha: tokens.isDark ? 0.15 : 0.06))
        : ((_isHovered || _isFocused)
              ? tokens.secondary
              : tokens.secondary.withValues(alpha: 0.35));

    final borderColor = isSelected
        ? tokens.primary.withValues(alpha: tokens.isDark ? 0.65 : 0.28)
        : ((_isHovered || _isFocused)
              ? tokens.border
              : tokens.border.withValues(alpha: 0.6));

    final textColor = isSelected
        ? tokens.primary
        : ((_isHovered || _isFocused) ? tokens.text : tokens.textMuted);

    final textWeight = isSelected ? FontWeight.w600 : FontWeight.w500;

    return LyraEntityContextMenu(
      items: [
        if (widget.tag.id.isNotEmpty)
          ShadContextMenuItem(
            leading: const Icon(LucideIcons.copy, size: 16.0),
            onPressed: () => copyEntityHashToClipboard(
              context,
              value: widget.tag.id,
              label: 'Tag Hash',
            ),
            child: Text('Copy Hash (${shortEntityHash(widget.tag.id)})'),
          ),
        if (widget.onEdit != null)
          ShadContextMenuItem(
            leading: const Icon(LucideIcons.pencil, size: 16.0),
            onPressed: widget.onEdit,
            child: const Text('Edit...'),
          ),
        if (widget.onDelete != null) ...[
          buildContextMenuDivider(tokens),
          ShadContextMenuItem(
            leading: Icon(
              LucideIcons.trash2,
              size: 16.0,
              color: tokens.destructive,
            ),
            onPressed: widget.onDelete,
            child: Text(
              'Delete...',
              style: TextStyle(color: tokens.destructive),
            ),
          ),
        ],
      ],
      child: Semantics(
        button: true,
        selected: isSelected,
        label: widget.tag.displayName,
        child: LyraTooltip(
          message: widget.tag.displayName,
          waitDuration: const Duration(milliseconds: 400),
          child: FocusableActionDetector(
            mouseCursor: SystemMouseCursors.click,
            onShowHoverHighlight: (v) => setState(() => _isHovered = v),
            onShowFocusHighlight: (v) => setState(() => _isFocused = v),
            actions: {
              ActivateIntent: CallbackAction<ActivateIntent>(
                onInvoke: (_) {
                  _activate();
                  return null;
                },
              ),
            },
            shortcuts: const {
              SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
              SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _activate,
              child: AnimatedContainer(
                duration: disableAnimations
                    ? Duration.zero
                    : const Duration(milliseconds: 150),
                curve: Curves.easeInOutCubic,
                height: 28.0,
                padding: const EdgeInsets.symmetric(horizontal: 8.0),
                decoration: BoxDecoration(
                  color: backgroundColor,
                  borderRadius: LyraRadius.fullRadius,
                  border: Border.all(
                    color: _isFocused ? tokens.primary : borderColor,
                    width: 1.0,
                  ),
                ),
                child: Center(
                  widthFactor: 1.0,
                  child: ExcludeSemantics(
                    child: Text(
                      widget.tag.subTagName,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: textWeight,
                        color: textColor,
                        height: 1.1,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
