// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/material.dart'
    show Tooltip, TooltipState, TooltipTriggerMode;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../common/context_menu_coordinator.dart';

import '../../../design_system/tokens/lyra_tokens.dart';
import '../controllers/database_explorer_controller.dart';

// -----------------------------------------------------------------------------
// Monospace Database Path Bar with In-Place Tooltip Feedback
// -----------------------------------------------------------------------------

/// Displays the SQLite database file path with a click-to-copy action button
/// and in-place confirmation feedback.
class DatabasePathBar extends StatefulWidget {
  final String path;
  final LyraThemeTokens tokens;

  const DatabasePathBar({super.key, required this.path, required this.tokens});

  @override
  State<DatabasePathBar> createState() => _DatabasePathBarState();
}

class _DatabasePathBarState extends State<DatabasePathBar> {
  bool _copied = false;
  bool _isHovered = false;
  Timer? _copyTimer;

  @override
  void dispose() {
    _copyTimer?.cancel();
    super.dispose();
  }

  void _copyPath() {
    Clipboard.setData(ClipboardData(text: widget.path));
    if (!mounted) return;
    setState(() => _copied = true);
    _copyTimer?.cancel();
    _copyTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) {
        setState(() => _copied = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;

    return Container(
      decoration: BoxDecoration(
        color: tokens.secondary.withValues(alpha: 0.35),
        borderRadius: LyraRadius.smRadius,
        border: Border.all(
          color: tokens.border.withValues(alpha: 0.5),
          width: 1.0,
        ),
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: LyraSpacing.md,
        vertical: LyraSpacing.sm,
      ),
      child: Row(
        children: [
          Icon(LucideIcons.hardDrive, size: 16.0, color: tokens.textMuted),
          const SizedBox(width: LyraSpacing.sm),
          Expanded(
            child: Text(
              widget.path,
              style: LyraTypography.mono(
                tokens,
              ).copyWith(fontSize: 12.0, color: tokens.text),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: LyraSpacing.sm),
          Tooltip(
            message: _copied ? '' : 'Copy database path',
            waitDuration: const Duration(milliseconds: 400),
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              onEnter: (_) => setState(() => _isHovered = true),
              onExit: (_) => setState(() => _isHovered = false),
              child: GestureDetector(
                key: const Key('copy_database_path_button'),
                behavior: HitTestBehavior.opaque,
                onTap: _copyPath,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  curve: Curves.easeInOutCubic,
                  height: 28.0,
                  padding: const EdgeInsets.symmetric(horizontal: 8.0),
                  decoration: BoxDecoration(
                    color: _copied
                        ? tokens.success.withValues(alpha: 0.12)
                        : (_isHovered
                              ? tokens.secondary
                              : tokens.secondary.withValues(alpha: 0.35)),
                    borderRadius: LyraRadius.smRadius,
                    border: Border.all(
                      color: _copied
                          ? tokens.success.withValues(alpha: 0.5)
                          : (_isHovered
                                ? tokens.border
                                : tokens.border.withValues(alpha: 0.5)),
                      width: 1.0,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 150),
                        child: Icon(
                          _copied ? LucideIcons.check : LucideIcons.copy,
                          key: ValueKey<bool>(_copied),
                          size: 13.0,
                          color: _copied ? tokens.success : tokens.textMuted,
                        ),
                      ),
                      const SizedBox(width: 4.0),
                      Text(
                        _copied ? 'Copied' : 'Copy',
                        style: LyraTypography.small(tokens).copyWith(
                          fontSize: 11.0,
                          fontWeight: _copied
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: _copied ? tokens.success : tokens.text,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Interactive Data Row Widget with Row-Level Context Menu
// -----------------------------------------------------------------------------

/// Interactive row in the SQLite Data Browser grid supporting row-level
/// context menu actions and cross-table navigation.
class DatabaseDataRowWidget extends StatefulWidget {
  final int rowIndex;
  final Map<String, dynamic> row;
  final List<String> columns;
  final double Function(String) getColumnWidth;
  final LyraThemeTokens tokens;
  final DatabaseExplorerController controller;
  final int rowNumber;
  final bool isLast;
  final bool isOdd;

  const DatabaseDataRowWidget({
    super.key,
    required this.rowIndex,
    required this.row,
    required this.columns,
    required this.getColumnWidth,
    required this.tokens,
    required this.controller,
    required this.rowNumber,
    required this.isLast,
    required this.isOdd,
  });

  @override
  State<DatabaseDataRowWidget> createState() => _DatabaseDataRowWidgetState();
}

class _DatabaseDataRowWidgetState extends State<DatabaseDataRowWidget> {
  late final ShadContextMenuController _contextMenuController;
  final ValueNotifier<dynamic> _selectedCellValueNotifier =
      ValueNotifier<dynamic>(null);

  @override
  void initState() {
    super.initState();
    _contextMenuController = ShadContextMenuController();
  }

  @override
  void didUpdateWidget(covariant DatabaseDataRowWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.row != widget.row) {
      _selectedCellValueNotifier.value = null;
    }
  }

  @override
  void dispose() {
    LyraContextMenuCoordinator.onDisposed(_contextMenuController);
    _contextMenuController.dispose();
    _selectedCellValueNotifier.dispose();
    super.dispose();
  }

  void _onCellSecondaryTap(dynamic value) {
    _selectedCellValueNotifier.value = value;
    LyraContextMenuCoordinator.setActive(_contextMenuController);
  }

  static void _copyRowJson(Map<String, dynamic> row) {
    try {
      final json = const JsonEncoder.withIndent(
        '  ',
      ).convert(row.map((k, v) => MapEntry(k, v?.toString() ?? v)));
      Clipboard.setData(ClipboardData(text: json));
    } catch (_) {
      Clipboard.setData(ClipboardData(text: row.toString()));
    }
  }

  List<Widget> _buildMenuItems() {
    final row = widget.row;
    final controller = widget.controller;
    final currentTable = controller.selectedTable;

    final items = <Widget>[
      ValueListenableBuilder<dynamic>(
        valueListenable: _selectedCellValueNotifier,
        builder: (context, value, _) {
          return ShadContextMenuItem(
            leading: const Icon(LucideIcons.copy, size: 14.0),
            enabled: value != null,
            onPressed: value != null
                ? () {
                    Clipboard.setData(ClipboardData(text: value.toString()));
                  }
                : null,
            child: Text(value == null ? 'Copy Value (Empty)' : 'Copy Value'),
          );
        },
      ),
      ShadContextMenuItem(
        leading: const Icon(LucideIcons.code, size: 14.0),
        onPressed: () => _copyRowJson(row),
        child: const Text('Copy Row JSON'),
      ),
    ];

    if (currentTable == 'Entity') {
      final entityType = row['entity_type']?.toString().toLowerCase();
      final id = row['id']?.toString().trim();
      if (id != null && id.isNotEmpty) {
        switch (entityType) {
          case 'track':
            items.add(
              ShadContextMenuItem(
                leading: const Icon(LucideIcons.music, size: 14.0),
                onPressed: () =>
                    controller.navigateToTable('Track', filter: id),
                child: const Text('View in Track Table'),
              ),
            );
            break;
          case 'artist':
            items.add(
              ShadContextMenuItem(
                leading: const Icon(LucideIcons.mic2, size: 14.0),
                onPressed: () =>
                    controller.navigateToTable('Artist', filter: id),
                child: const Text('View in Artist Table'),
              ),
            );
            break;
          case 'album':
            items.add(
              ShadContextMenuItem(
                leading: const Icon(LucideIcons.disc, size: 14.0),
                onPressed: () =>
                    controller.navigateToTable('Album', filter: id),
                child: const Text('View in Album Table'),
              ),
            );
            break;
          case 'work':
            items.add(
              ShadContextMenuItem(
                leading: const Icon(LucideIcons.bookOpen, size: 14.0),
                onPressed: () => controller.navigateToTable('Work', filter: id),
                child: const Text('View in Work Table'),
              ),
            );
            break;
          case 'playlist':
            items.add(
              ShadContextMenuItem(
                leading: const Icon(LucideIcons.listMusic, size: 14.0),
                onPressed: () =>
                    controller.navigateToTable('Playlist', filter: id),
                child: const Text('View in Playlist Table'),
              ),
            );
            break;
          case 'tag':
            items.add(
              ShadContextMenuItem(
                leading: const Icon(LucideIcons.tag, size: 14.0),
                onPressed: () => controller.navigateToTable('Tag', filter: id),
                child: const Text('View in Tag Table'),
              ),
            );
            break;
        }
      }
    } else if (currentTable == 'Track') {
      final id = row['id']?.toString().trim();
      if (id != null && id.isNotEmpty) {
        items.add(
          ShadContextMenuItem(
            leading: const Icon(LucideIcons.database, size: 14.0),
            onPressed: () => controller.navigateToTable('Entity', filter: id),
            child: const Text('View in Entity Table'),
          ),
        );
      }
      final pcmHash = row['pcm_hash']?.toString().trim();
      if (pcmHash != null && pcmHash.isNotEmpty) {
        items.add(
          ShadContextMenuItem(
            leading: const Icon(LucideIcons.activity, size: 14.0),
            onPressed: () =>
                controller.navigateToTable('Audio', filter: pcmHash),
            child: const Text('View related Audio (PCM Hash)'),
          ),
        );
      }
      final workId = row['work_id']?.toString().trim();
      if (workId != null && workId.isNotEmpty) {
        items.add(
          ShadContextMenuItem(
            leading: const Icon(LucideIcons.bookOpen, size: 14.0),
            onPressed: () => controller.navigateToTable('Work', filter: workId),
            child: const Text('View related Work'),
          ),
        );
      }
    } else if (currentTable == 'Audio') {
      final pcmHash = row['pcm_hash']?.toString().trim();
      if (pcmHash != null && pcmHash.isNotEmpty) {
        items.add(
          ShadContextMenuItem(
            leading: const Icon(LucideIcons.music, size: 14.0),
            onPressed: () =>
                controller.navigateToTable('Track', filter: pcmHash),
            child: const Text('Find in Track Table (PCM)'),
          ),
        );
      }
      items.add(
        ShadContextMenuItem(
          leading: const Icon(LucideIcons.fileArchive, size: 14.0),
          onPressed: () => controller.navigateToTable('Asset'),
          child: const Text('View in Asset Table'),
        ),
      );
    } else if (currentTable == 'Asset') {
      final fileHash = row['file_hash']?.toString().trim();
      if (fileHash != null && fileHash.isNotEmpty) {
        items.add(
          ShadContextMenuItem(
            leading: const Icon(LucideIcons.activity, size: 14.0),
            onPressed: () =>
                controller.navigateToTable('Audio', filter: fileHash),
            child: const Text('Find in Audio Table (Hash)'),
          ),
        );
      }
      final mimeType = row['mime_type']?.toString().toLowerCase();
      if (fileHash != null &&
          fileHash.isNotEmpty &&
          mimeType != null &&
          mimeType.startsWith('image/')) {
        items.add(
          ShadContextMenuItem(
            leading: const Icon(LucideIcons.image, size: 14.0),
            onPressed: () =>
                controller.navigateToTable('Image', filter: fileHash),
            child: const Text('Find in Image Table (Hash)'),
          ),
        );
      }
    } else if (currentTable == 'Image') {
      final fileHash = row['file_hash']?.toString().trim();
      items.add(
        ShadContextMenuItem(
          leading: const Icon(LucideIcons.fileArchive, size: 14.0),
          onPressed: () =>
              controller.navigateToTable('Asset', filter: fileHash ?? ''),
          child: const Text('View in Asset Table'),
        ),
      );
    } else if (currentTable == 'Artist_Alias') {
      final artistId = row['artist_id']?.toString().trim();
      if (artistId != null && artistId.isNotEmpty) {
        items.add(
          ShadContextMenuItem(
            leading: const Icon(LucideIcons.user, size: 14.0),
            onPressed: () =>
                controller.navigateToTable('Artist', filter: artistId),
            child: const Text('View in Artist Table'),
          ),
        );
      }
    } else if ([
      'Artist',
      'Album',
      'Work',
      'Playlist',
      'Tag',
    ].contains(currentTable)) {
      final id = row['id']?.toString().trim();
      if (id != null && id.isNotEmpty) {
        items.add(
          ShadContextMenuItem(
            leading: const Icon(LucideIcons.database, size: 14.0),
            onPressed: () => controller.navigateToTable('Entity', filter: id),
            child: const Text('View in Entity Table'),
          ),
        );
      }
    }

    return items;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final row = widget.row;
    final columns = widget.columns;
    final isOdd = widget.isOdd;
    final isLast = widget.isLast;
    final rowNumber = widget.rowNumber;

    return RepaintBoundary(
      child: ShadContextMenuRegion(
        controller: _contextMenuController,
        tapEnabled: false,
        constraints: const BoxConstraints(minWidth: 200),
        popoverReverseDuration: const Duration(milliseconds: 50),
        items: _buildMenuItems(),
        child: Container(
          height: 44.0,
          decoration: BoxDecoration(
            color: isOdd ? tokens.secondary.withValues(alpha: 0.15) : null,
            border: isLast
                ? null
                : Border(
                    bottom: BorderSide(
                      color: tokens.border.withValues(alpha: 0.3),
                      width: 1.0,
                    ),
                  ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Row Number Gutter
              Container(
                width: 48.0,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  border: Border(
                    right: BorderSide(
                      color: tokens.border.withValues(alpha: 0.4),
                      width: 1.0,
                    ),
                  ),
                ),
                child: Text(
                  '$rowNumber',
                  style: LyraTypography.mono(
                    tokens,
                  ).copyWith(fontSize: 12.0, color: tokens.textMuted),
                ),
              ),

              // Columns Data Cells
              ...columns.map((col) {
                final width = widget.getColumnWidth(col);
                final value = row[col];

                return SizedBox(
                  width: width,
                  height: double.infinity,
                  child: DatabaseDataCellWidget(
                    key: ValueKey(
                      '${row['id'] ?? row['file_hash'] ?? row['pcm_hash'] ?? '${widget.controller.currentPage}_${widget.rowIndex}'}_$col',
                    ),
                    tokens: tokens,
                    value: value,
                    column: col,
                    row: row,
                    controller: widget.controller,
                    onSecondaryTap: _onCellSecondaryTap,
                  ),
                );
              }),
            ],
          ),
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Interactive Data Cell Widget with Click-to-Copy
// -----------------------------------------------------------------------------

/// Interactive cell in the SQLite Data Browser grid with click-to-copy and
/// in-place tooltip feedback.
class DatabaseDataCellWidget extends StatefulWidget {
  final LyraThemeTokens tokens;
  final dynamic value;
  final String column;
  final Map<String, dynamic> row;
  final DatabaseExplorerController controller;
  final ValueChanged<dynamic>? onSecondaryTap;

  const DatabaseDataCellWidget({
    super.key,
    required this.tokens,
    required this.value,
    required this.column,
    required this.row,
    required this.controller,
    this.onSecondaryTap,
  });

  @override
  State<DatabaseDataCellWidget> createState() => _DatabaseDataCellWidgetState();
}

class _DatabaseDataCellWidgetState extends State<DatabaseDataCellWidget> {
  static final _uuidRegex = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );
  static final _hexHashRegex = RegExp(r'^[a-fA-F0-9]{32,64}$');

  bool _copied = false;
  Timer? _copyTimer;

  @override
  void didUpdateWidget(covariant DatabaseDataCellWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      _copied = false;
      _copyTimer?.cancel();
    }
  }

  @override
  void dispose() {
    _copyTimer?.cancel();
    super.dispose();
  }

  void _copy(BuildContext cellContext) {
    if (widget.value == null) return;
    final str = widget.value.toString();
    Clipboard.setData(ClipboardData(text: str));
    if (!mounted) return;
    setState(() => _copied = true);
    _copyTimer?.cancel();
    cellContext.findAncestorStateOfType<TooltipState>()?.ensureTooltipVisible();
    _copyTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final value = widget.value;

    if (value == null) {
      return Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) {
          if (event.buttons == kSecondaryMouseButton) {
            widget.onSecondaryTap?.call(null);
          }
        },
        child: Container(
          width: double.infinity,
          height: double.infinity,
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: LyraSpacing.md),
          child: Text(
            'NULL',
            style: TextStyle(
              fontStyle: FontStyle.italic,
              color: tokens.textMuted.withValues(alpha: 0.6),
              fontSize: 13.0,
            ),
          ),
        ),
      );
    }

    final str = value.toString();
    final isMonospace = _uuidRegex.hasMatch(str) || _hexHashRegex.hasMatch(str);

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (event) {
        if (event.buttons == kSecondaryMouseButton) {
          widget.onSecondaryTap?.call(value);
        }
      },
      child: Tooltip(
        triggerMode: TooltipTriggerMode.tap,
        enableTapToDismiss: false,
        waitDuration: Duration.zero,
        showDuration: const Duration(milliseconds: 1500),
        padding: EdgeInsets.zero,
        margin: EdgeInsets.zero,
        decoration: const BoxDecoration(color: Color(0x00000000)),
        richMessage: WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeInOutCubic,
            height: 28.0,
            padding: const EdgeInsets.symmetric(horizontal: 10.0),
            decoration: BoxDecoration(
              color: tokens.card,
              borderRadius: LyraRadius.smRadius,
              border: Border.all(
                color: _copied ? tokens.success : tokens.border,
                width: 1.0,
              ),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x33000000),
                  blurRadius: 4.0,
                  offset: Offset(0, 2),
                ),
              ],
            ),
            child: AnimatedSize(
              duration: const Duration(milliseconds: 150),
              curve: Curves.easeInOutCubic,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 150),
                switchInCurve: Curves.easeInOutCubic,
                switchOutCurve: Curves.easeInOutCubic,
                transitionBuilder: (child, animation) {
                  return FadeTransition(
                    opacity: animation,
                    child: ScaleTransition(scale: animation, child: child),
                  );
                },
                child: Row(
                  key: ValueKey<bool>(_copied),
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (_copied) ...[
                      Icon(
                        LucideIcons.check,
                        size: 13.0,
                        color: tokens.success,
                      ),
                      const SizedBox(width: 4.0),
                      Text(
                        'Copied',
                        style: TextStyle(
                          color: tokens.success,
                          fontSize: 12.0,
                          fontWeight: FontWeight.w600,
                          height: 1.2,
                        ),
                      ),
                    ] else
                      Text(
                        'Click to copy',
                        style: TextStyle(
                          color: tokens.text,
                          fontSize: 12.0,
                          height: 1.2,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        child: Builder(
          builder: (cellContext) {
            return MouseRegion(
              cursor: SystemMouseCursors.click,
              onExit: (event) {
                if (_copyTimer == null || !_copyTimer!.isActive) {
                  if (mounted && _copied) setState(() => _copied = false);
                }
              },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _copy(cellContext),
                child: Container(
                  width: double.infinity,
                  height: double.infinity,
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.symmetric(
                    horizontal: LyraSpacing.md,
                  ),
                  child: Text(
                    str,
                    style: isMonospace
                        ? LyraTypography.mono(
                            tokens,
                          ).copyWith(fontSize: 12.0, color: tokens.text)
                        : LyraTypography.small(tokens),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
