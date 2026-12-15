// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../design_system/contracts/lyra_contracts.dart';
import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_button.dart';
import '../../design_system/widgets/lyra_spinner.dart';

/// Browse button and anchored Files/Folder popover menu for `ImportAudioModal`.
class ImportBrowseControl extends StatefulWidget {
  final OverlayPortalController menuController;
  final bool hasProbeFlow;
  final bool disabled;
  final bool isPickingFile;
  final bool isScanningFolder;
  final VoidCallback onPickFiles;
  final VoidCallback onPickFolder;

  const ImportBrowseControl({
    super.key,
    required this.menuController,
    required this.hasProbeFlow,
    required this.disabled,
    required this.isPickingFile,
    required this.isScanningFolder,
    required this.onPickFiles,
    required this.onPickFolder,
  });

  @override
  State<ImportBrowseControl> createState() => _ImportBrowseControlState();
}

class _ImportBrowseControlState extends State<ImportBrowseControl> {
  final LayerLink _layerLink = LayerLink();
  final GlobalKey _targetKey = GlobalKey();
  final Object _menuGroupId = Object();

  void _hideMenu() {
    if (widget.menuController.isShowing) {
      widget.menuController.hide();
    }
  }

  Widget _buildBrowsePopoverMenu(LyraThemeTokens tokens) {
    Widget buildMenuItem({
      required Key itemKey,
      required IconData icon,
      required String label,
      required VoidCallback onSelect,
    }) {
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          key: itemKey,
          behavior: HitTestBehavior.opaque,
          onTap: () {
            _hideMenu();
            onSelect();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: LyraSpacing.sm,
              vertical: 7.0,
            ),
            child: Row(
              children: [
                Icon(icon, size: 14.0, color: tokens.textMuted),
                const SizedBox(width: LyraSpacing.sm),
                Expanded(
                  child: Text(
                    label,
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(color: tokens.text),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      key: const Key('import_browse_menu'),
      width: 152.0,
      padding: const EdgeInsets.symmetric(vertical: 4.0),
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: LyraRadius.mdRadius,
        border: Border.all(color: tokens.border, width: 1.0),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF000000).withValues(alpha: 0.24),
            blurRadius: 12.0,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          buildMenuItem(
            itemKey: const Key('import_browse_files_option'),
            icon: LucideIcons.fileAudio,
            label: 'Files...',
            onSelect: widget.onPickFiles,
          ),
          Container(height: 1.0, color: tokens.border.withValues(alpha: 0.5)),
          buildMenuItem(
            itemKey: const Key('import_browse_folder_option'),
            icon: LucideIcons.folderOpen,
            label: 'Folder...',
            onSelect: widget.onPickFolder,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final leadingIcon = (widget.isPickingFile || widget.isScanningFolder)
        ? const LyraSpinner(size: 14.0)
        : const Icon(LucideIcons.folderOpen, size: 14.0);

    if (!widget.hasProbeFlow) {
      return LyraButton.outline(
        key: const Key('import_browse_button'),
        size: LyraButtonSize.sm,
        onPressed: widget.disabled ? null : widget.onPickFiles,
        leading: widget.isPickingFile
            ? const LyraSpinner(size: 14.0)
            : const Icon(LucideIcons.fileAudio, size: 14.0),
        child: const Text('Browse'),
      );
    }

    return TapRegion(
      groupId: _menuGroupId,
      child: CompositedTransformTarget(
        key: _targetKey,
        link: _layerLink,
        child: OverlayPortal(
          controller: widget.menuController,
          overlayChildBuilder: (overlayContext) {
            const menuWidth = 152.0;
            const edgeMargin = 8.0;
            var dx = 0.0;
            final targetBox =
                _targetKey.currentContext?.findRenderObject() as RenderBox?;
            if (targetBox != null && targetBox.hasSize) {
              final viewportWidth = MediaQuery.sizeOf(overlayContext).width;
              final targetLeft = targetBox.localToGlobal(Offset.zero).dx;
              final targetRight = targetLeft + targetBox.size.width;
              if (targetLeft + menuWidth > viewportWidth - edgeMargin) {
                final maxLeft = (viewportWidth - edgeMargin - menuWidth).clamp(
                  edgeMargin,
                  double.infinity,
                );
                final preferredLeft = (targetRight - menuWidth).clamp(
                  edgeMargin,
                  maxLeft,
                );
                dx = preferredLeft - targetLeft;
              }
            }
            return Positioned(
              left: 0.0,
              top: 0.0,
              child: CompositedTransformFollower(
                link: _layerLink,
                showWhenUnlinked: false,
                targetAnchor: Alignment.bottomLeft,
                followerAnchor: Alignment.topLeft,
                offset: Offset(dx, 4.0),
                child: TapRegion(
                  groupId: _menuGroupId,
                  onTapOutside: (_) => _hideMenu(),
                  child: _buildBrowsePopoverMenu(tokens),
                ),
              ),
            );
          },
          child: LyraButton.outline(
            key: const Key('import_browse_button'),
            size: LyraButtonSize.sm,
            onPressed: widget.disabled ? null : widget.menuController.toggle,
            leading: leadingIcon,
            trailing: Icon(
              LucideIcons.chevronDown,
              size: 13.0,
              color: tokens.textMuted,
            ),
            child: const Text('Browse'),
          ),
        ),
      ),
    );
  }
}
