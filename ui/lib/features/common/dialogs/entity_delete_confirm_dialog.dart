// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../../design_system/contracts/lyra_contracts.dart';
import '../../../design_system/factory/lyra_design_system_scope.dart';
import '../../../design_system/tokens/lyra_tokens.dart';
import '../../../design_system/widgets/lyra_button.dart';
import '../../../design_system/widgets/lyra_dialog.dart';

/// Supported domain entity types for [EntityDeleteConfirmDialog].
enum EntityDeleteKind { playlist, album, artist, tag, work, track, audio, asset }

/// Apple HIG-compliant destructive confirmation dialog with explicit verb actions
/// and a clear non-destructive scope note confirming underlying tracks and CAS
/// audio files remain untouched.
class EntityDeleteConfirmDialog extends StatelessWidget {
  final EntityDeleteKind kind;
  final String entityName;
  final VoidCallback? onConfirm;
  final VoidCallback? onCancel;

  const EntityDeleteConfirmDialog({
    super.key,
    required this.kind,
    required this.entityName,
    this.onConfirm,
    this.onCancel,
  });

  String get _entityLabel {
    switch (kind) {
      case EntityDeleteKind.playlist:
        return 'Playlist';
      case EntityDeleteKind.album:
        return 'Album';
      case EntityDeleteKind.artist:
        return 'Artist';
      case EntityDeleteKind.tag:
        return 'Tag';
      case EntityDeleteKind.work:
        return 'Work';
      case EntityDeleteKind.track:
        return 'Track';
      case EntityDeleteKind.audio:
        return 'Audio';
      case EntityDeleteKind.asset:
        return 'Asset';
    }
  }

  String get _verbLabel => 'Delete $_entityLabel';

  String get _scopeNote {
    final display = entityName.trim().isNotEmpty
        ? entityName.trim()
        : 'this ${_entityLabel.toLowerCase()}';
    switch (kind) {
      case EntityDeleteKind.playlist:
        return 'Deleting "$display" removes the playlist only. Underlying tracks and audio files in your library will not be deleted.';
      case EntityDeleteKind.album:
        return 'Deleting "$display" removes the album container only. Underlying tracks and audio files in your library will not be deleted.';
      case EntityDeleteKind.artist:
        return 'Deleting "$display" removes the artist entry only. Underlying tracks, albums, and audio files in your library will not be deleted.';
      case EntityDeleteKind.work:
        return 'Deleting "$display" removes the composition work only. Linked tracks will be unlinked, and underlying audio files will not be deleted.';
      case EntityDeleteKind.tag:
        return 'Deleting "$display" removes the tag from all tagged items. Underlying tracks and audio files in your library will not be deleted.';
      case EntityDeleteKind.track:
        return 'Deleting "$display" removes the track entry and its album, artist, playlist, tag, image, and text links. The decoded audio stream and CAS blobs remain intact and can be reclaimed later in CAS orphan pruning.';
      case EntityDeleteKind.audio:
        return 'Deleting "$display" removes this unreferenced audio stream record only (blocked if still used by any track or serving as the master parent of other versions). Unreferenced CAS blobs remain on disk until pruned.';
      case EntityDeleteKind.asset:
        return 'Deleting "$display" removes this redundant container record and its provenance notes from the audio stream (blocked if it is the sole file backing an audio stream, image, or text). Reclaim the untracked blob on disk via CAS orphan pruning.';
    }
  }

  void _handleCancel(BuildContext context) {
    if (onCancel != null) {
      onCancel!();
    } else {
      Navigator.maybeOf(context)?.pop(false);
    }
  }

  void _handleConfirm(BuildContext context) {
    if (onConfirm != null) {
      onConfirm!();
    } else {
      Navigator.maybeOf(context)?.pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            _handleCancel(context),
      },
      child: Focus(
        autofocus: true,
        child: Center(
          key: const Key('entity_delete_confirm_dialog'),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440.0),
            child: LyraDialog(
              onClose: () => _handleCancel(context),
              title: Text(
                '$_verbLabel?',
                style: LyraTypography.h3(tokens),
                overflow: TextOverflow.ellipsis,
              ),
              description: Text(_scopeNote, style: LyraTypography.muted(tokens)),
              actions: [
                LyraButton.outline(
                  key: const Key('entity_delete_cancel_button'),
                  size: LyraButtonSize.sm,
                  onPressed: () => _handleCancel(context),
                  child: const Text('Cancel'),
                ),
                LyraButton.destructive(
                  key: const Key('entity_delete_confirm_button'),
                  size: LyraButtonSize.sm,
                  onPressed: () => _handleConfirm(context),
                  child: Text(_verbLabel),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
