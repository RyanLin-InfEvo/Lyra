// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart' show showDialog;
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shadcn_ui/shadcn_ui.dart' show ShadContextMenuItem, ShadTheme;

import '../../core/bridge/lyra_bridge.dart'
    show LyraBridgeException, formatBridgeError;
import '../../core/models/waveform_data.dart';
import '../../core/utils/unicode_normalizer.dart';
import '../../design_system/contracts/lyra_contracts.dart';
import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_badge.dart';
import '../../design_system/widgets/lyra_button.dart';
import '../../design_system/widgets/lyra_copy_button.dart';
import '../../design_system/widgets/lyra_dialog.dart';
import '../../design_system/widgets/lyra_input.dart';
import '../../design_system/widgets/lyra_skeleton.dart';
import '../../design_system/widgets/lyra_spinner.dart';
import '../../design_system/widgets/lyra_toast.dart';
import '../../design_system/widgets/lyra_tooltip.dart';
import '../../widgets/lyra_local_image.dart';
import '../common/dialogs/dialogs.dart';
import '../common/entity_context_menu.dart'
    show LyraPopupMenuButton, buildContextMenuDivider;
import '../models/album.dart';
import '../models/artist.dart';
import '../models/artist_governance.dart';
import '../models/asset.dart';
import '../models/audio.dart';
import '../models/audio_asset_selector.dart';
import '../models/image_asset.dart';
import '../models/source_data.dart';
import '../models/tag.dart';
import '../models/track.dart';
import '../models/work.dart';
import '../player/controllers/playback_queue_controller.dart';
import '../services/music_service.dart';
import '../settings/services/preferences_service.dart';
import 'audio_asset_list_section.dart' show kLyraSingleLineControlCharPattern;
import 'audio_family_link_dialog.dart';
import 'audio_version_compare_dialog.dart';
import 'inspector_autocomplete_field.dart';
import 'inspector_multi_artist_editor.dart';
import 'inspector_common_widgets.dart';
import 'inspector_image_preview.dart';
import 'inspector_metadata_diff_dialog.dart';
import 'inspector_specs_and_provenance_sections.dart';

/// Audio entity-centric property inspector drawer displaying deep acoustic specifications,
/// Single-Level Star Topology audio versions, CAS storage properties, and digital provenance.
class AudioInspectorDrawer extends StatelessWidget {
  final Track? track;
  final String? albumId;
  final Asset? asset;
  final Audio? initialAudio;
  final SourceData? initialSourceData;
  final MusicService? musicService;
  final PlaybackQueueController? playbackController;
  final PreferencesService? preferencesService;
  final VoidCallback onClose;
  final void Function(String newPcmHash)? onActiveAudioChanged;
  final void Function(Audio selectedAudio)? onActiveAudioSelected;
  final void Function(Track updatedTrack)? onTrackUpdated;
  final void Function(Track updatedTrack, String? albumId)?
  onTrackUpdatedForAlbum;
  final VoidCallback? onTrackArtistsUpdated;
  final ValueChanged<Set<String>>? onTrackArtistsUpdatedWithIds;
  final int catalogRevision;
  final ValueChanged<String>? onOpenWork;
  final ValueChanged<Work>? onWorkCreated;
  final VoidCallback? onTagsChanged;
  final VoidCallback? onManageArtwork;
  final VoidCallback? onManageTexts;
  final VoidCallback? onAudioFamilyChanged;
  final ValueChanged<String?>? onAudioFamilyPcmChanged;
  final ValueChanged<Set<String>>? onAudioFamilyPcmsChanged;
  final ValueChanged<String>? onAssetDeleted;
  final VoidCallback? onDeleteTrack;
  final double? width;
  final bool showLeftBorder;
  final ValueChanged<double>? onResizeDelta;
  final VoidCallback? onResizeStart;
  final VoidCallback? onResizeEnd;
  final VoidCallback? onResetWidth;

  const AudioInspectorDrawer({
    super.key,
    this.track,
    this.albumId,
    this.asset,
    this.initialAudio,
    this.initialSourceData,
    this.musicService,
    this.playbackController,
    this.preferencesService,
    required this.onClose,
    this.onActiveAudioChanged,
    this.onActiveAudioSelected,
    this.onTrackUpdated,
    this.onTrackUpdatedForAlbum,
    this.onTrackArtistsUpdated,
    this.onTrackArtistsUpdatedWithIds,
    this.catalogRevision = 0,
    this.onOpenWork,
    this.onWorkCreated,
    this.onTagsChanged,
    this.onManageArtwork,
    this.onManageTexts,
    this.onAudioFamilyChanged,
    this.onAudioFamilyPcmChanged,
    this.onAudioFamilyPcmsChanged,
    this.onAssetDeleted,
    this.onDeleteTrack,
    this.width,
    this.showLeftBorder = true,
    this.onResizeDelta,
    this.onResizeStart,
    this.onResizeEnd,
    this.onResetWidth,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final drawerWidth =
        width ??
        (screenWidth < 1200 ? (screenWidth * 0.35).clamp(320.0, 420.0) : 420.0);

    return Container(
      width: drawerWidth,
      decoration: BoxDecoration(
        color: tokens.card,
        border: showLeftBorder
            ? Border(left: BorderSide(color: tokens.border, width: 1.0))
            : null,
      ),
      child: Stack(
        children: [
          Column(
            children: [
              _buildDrawerHeader(tokens),
              Expanded(
                child: AudioInspectorContent(
                  track: track,
                  albumId: albumId,
                  asset: asset,
                  initialAudio: initialAudio,
                  initialSourceData: initialSourceData,
                  musicService: musicService,
                  playbackController: playbackController,
                  preferencesService: preferencesService,
                  onActiveAudioChanged: onActiveAudioChanged,
                  onActiveAudioSelected: onActiveAudioSelected,
                  onTrackUpdated: onTrackUpdated,
                  onTrackUpdatedForAlbum: onTrackUpdatedForAlbum,
                  onTrackArtistsUpdated: onTrackArtistsUpdated,
                  onTrackArtistsUpdatedWithIds: onTrackArtistsUpdatedWithIds,
                  catalogRevision: catalogRevision,
                  onOpenWork: onOpenWork,
                  onWorkCreated: onWorkCreated,
                  onTagsChanged: onTagsChanged,
                  onManageArtwork: onManageArtwork,
                  onManageTexts: onManageTexts,
                  onAudioFamilyChanged: onAudioFamilyChanged,
                  onAudioFamilyPcmChanged: onAudioFamilyPcmChanged,
                  onAudioFamilyPcmsChanged: onAudioFamilyPcmsChanged,
                  onAssetDeleted: onAssetDeleted,
                  onDeleteTrack: onDeleteTrack,
                ),
              ),
            ],
          ),
          if (onResizeDelta != null)
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 6.0,
              child: MouseRegion(
                cursor: SystemMouseCursors.resizeLeftRight,
                child: GestureDetector(
                  key: const Key('inspector_resize_handle'),
                  behavior: HitTestBehavior.translucent,
                  onHorizontalDragStart: (_) => onResizeStart?.call(),
                  onHorizontalDragUpdate: (details) =>
                      onResizeDelta?.call(details.delta.dx),
                  onHorizontalDragEnd: (_) => onResizeEnd?.call(),
                  onHorizontalDragCancel: () => onResizeEnd?.call(),
                  onDoubleTap: onResetWidth,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDrawerHeader(LyraThemeTokens tokens) {
    return Container(
      height: 56.0,
      padding: const EdgeInsets.symmetric(horizontal: LyraSpacing.lg),
      decoration: BoxDecoration(
        color: tokens.card,
        border: Border(bottom: BorderSide(color: tokens.border, width: 1.0)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(LyraSpacing.xs),
            decoration: BoxDecoration(
              color: tokens.secondary,
              borderRadius: LyraRadius.smRadius,
            ),
            child: Icon(
              LucideIcons.fileSearch,
              size: 16.0,
              color: tokens.primary,
            ),
          ),
          const SizedBox(width: LyraSpacing.sm),
          Expanded(
            child: Text(
              'Inspector',
              style: LyraTypography.h4(
                tokens,
              ).copyWith(fontSize: 16.0, fontWeight: FontWeight.bold),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          LyraButton.ghost(
            size: LyraButtonSize.sm,
            onPressed: onClose,
            child: Icon(LucideIcons.x, size: 16.0, color: tokens.textMuted),
          ),
        ],
      ),
    );
  }
}

/// Standalone audio inspector content view displaying acoustic specifications,
/// audio versions, CAS storage properties, and digital provenance without drawer frame.
class AudioInspectorContent extends StatefulWidget {
  final Track? track;
  final String? albumId;
  final Asset? asset;
  final Audio? initialAudio;
  final SourceData? initialSourceData;
  final MusicService? musicService;
  final PlaybackQueueController? playbackController;
  final PreferencesService? preferencesService;
  final void Function(String newPcmHash)? onActiveAudioChanged;
  final void Function(Audio selectedAudio)? onActiveAudioSelected;
  final void Function(Track updatedTrack)? onTrackUpdated;
  final void Function(Track updatedTrack, String? albumId)?
  onTrackUpdatedForAlbum;
  final VoidCallback? onTrackArtistsUpdated;
  final ValueChanged<Set<String>>? onTrackArtistsUpdatedWithIds;
  final int catalogRevision;
  final ValueChanged<String>? onOpenWork;
  final ValueChanged<Work>? onWorkCreated;
  final VoidCallback? onTagsChanged;
  final VoidCallback? onManageArtwork;
  final VoidCallback? onManageTexts;
  final VoidCallback? onAudioFamilyChanged;
  final ValueChanged<String?>? onAudioFamilyPcmChanged;
  final ValueChanged<Set<String>>? onAudioFamilyPcmsChanged;
  final ValueChanged<String>? onAssetDeleted;
  final VoidCallback? onDeleteTrack;
  final EdgeInsetsGeometry padding;

  const AudioInspectorContent({
    super.key,
    this.track,
    this.albumId,
    this.asset,
    this.initialAudio,
    this.initialSourceData,
    this.musicService,
    this.playbackController,
    this.preferencesService,
    this.onActiveAudioChanged,
    this.onActiveAudioSelected,
    this.onTrackUpdated,
    this.onTrackUpdatedForAlbum,
    this.onTrackArtistsUpdated,
    this.onTrackArtistsUpdatedWithIds,
    this.catalogRevision = 0,
    this.onOpenWork,
    this.onWorkCreated,
    this.onTagsChanged,
    this.onManageArtwork,
    this.onManageTexts,
    this.onAudioFamilyChanged,
    this.onAudioFamilyPcmChanged,
    this.onAudioFamilyPcmsChanged,
    this.onAssetDeleted,
    this.onDeleteTrack,
    this.padding = const EdgeInsets.all(LyraSpacing.lg),
  });

  @override
  State<AudioInspectorContent> createState() => _AudioInspectorContentState();
}

class _AudioInspectorContentState extends State<AudioInspectorContent> {
  Track? _track;
  List<Audio> _audioVersions = [];
  Audio? _selectedAudio;
  SourceData? _sourceData;
  Map<String, SourceData?> _sourceDataByAsset = const {};
  bool _isAddingSourceData = false;
  Asset? _resolvedAsset;
  ImageAsset? _resolvedImageAsset;
  bool _isLoading = false;
  bool _isSwitchingActive = false;
  bool _isMutatingFamily = false;
  int _familyMutationSeq = 0;

  // Metadata Edit Mode State
  bool _isEditing = false;
  bool _isSaving = false;
  bool _isConfirming = false;
  String? _saveErrorMessage;
  String? _switchAudioErrorMessage;

  late final TextEditingController _titleController;
  late final TextEditingController _artistController;
  late final TextEditingController _albumController;
  late final TextEditingController _workController;
  late final TextEditingController _yearController;
  late final TextEditingController _trackNumberController;
  late final TextEditingController _discNumberController;
  late final TextEditingController _genreController;
  late final TextEditingController _iswcController;
  late final TextEditingController _isrcController;

  bool get _isDirty {
    final track = _track;
    if (track == null) return false;
    final title = _titleController.text.trim();
    final album = _albumController.text.trim();
    final work = _workController.text.trim();
    final year = _yearController.text.trim();
    final trackNum = _trackNumberController.text.trim();
    final showDisc = _showDiscNumberField;
    final discNum = showDisc ? _discNumberController.text.trim() : '';
    final genre = _genreController.text.trim();
    final iswc = _iswcController.text.trim();
    final isrc = _isrcController.text.trim();

    final origTitle = (track.title ?? '').trim();
    final origAlbum = (track.albumTitle ?? '').trim();
    final origWork = (track.workTitle ?? '').trim();
    final origYear = (track.recordingYear?.toString() ?? '').trim();
    final origTrackNum = (track.trackNumber?.toString() ?? '').trim();
    final origDiscNum = showDisc
        ? (track.discNumber?.toString() ?? '').trim()
        : '';
    final origGenre = (track.genre ?? '').trim();
    final origIswc = (track.iswc ?? '').trim();
    final origIsrc = (track.isrc ?? '').trim();

    final pendingArtist = _inspectPendingArtistInput();
    final effectiveArtists = _effectiveDraftTrackArtistsWithPendingInput();
    return title != origTitle ||
        pendingArtist.validationError != null ||
        _areTrackArtistsDifferent(effectiveArtists, _originalTrackArtists) ||
        album != origAlbum ||
        work != origWork ||
        year != origYear ||
        trackNum != origTrackNum ||
        discNum != origDiscNum ||
        genre != origGenre ||
        iswc != origIswc ||
        isrc != origIsrc;
  }

  void _onFormFieldChanged() {
    if (mounted) setState(() {});
  }

  void _onArtistInputChanged() {
    _validationErrors.remove('artists');
    _onFormFieldChanged();
  }

  late final FocusNode _artistFocusNode;
  late final FocusNode _albumFocusNode;
  late final FocusNode _workFocusNode;

  List<Artist> _availableArtistEntities = const [];
  List<ArtistAlias> _availableArtistAliases = const [];
  List<TrackArtistCredit> _originalTrackArtists = const [];
  List<TrackArtistCredit> _draftTrackArtists = const [];
  bool _isLoadingTrackArtists = false;
  bool _trackArtistsFromFallback = false;
  bool _catalogRevisionChangedWhileBusy = false;
  int _trackArtistsCallId = 0;
  int _autocompleteCallId = 0;
  List<String> _availableAlbums = [];

  String _normalizeArtistRole(String role) {
    final normalized = role.trim().toLowerCase();
    return ArtistRoleConstants.isValidRole(normalized) ? normalized : 'main';
  }

  bool _areTrackArtistsDifferent(
    List<TrackArtistCredit> draft,
    List<TrackArtistCredit> original,
  ) {
    if (draft.length != original.length) return true;
    for (var i = 0; i < draft.length; i++) {
      final a = draft[i];
      final b = original[i];
      if (a.artistId.trim() != b.artistId.trim() ||
          a.name.trim() != b.name.trim() ||
          _normalizeArtistRole(a.role) != _normalizeArtistRole(b.role)) {
        return true;
      }
    }
    return false;
  }

  bool get _areTrackArtistsDirty =>
      _areTrackArtistsDifferent(_draftTrackArtists, _originalTrackArtists);

  String? _joinedArtistNames(List<TrackArtistCredit> list) {
    final primary = <String>[];
    final all = <String>[];
    for (final credit in list) {
      final name = credit.name.trim();
      if (name.isEmpty) continue;
      all.add(name);
      final role = credit.role.trim().toLowerCase();
      if (role.isEmpty || role == 'main' || role == 'featured') {
        primary.add(name);
      }
    }
    final projected = primary.isNotEmpty ? primary : all;
    return projected.isEmpty ? null : projected.join(', ');
  }

  String _formatTrackArtistsForDiff(
    List<TrackArtistCredit> list, {
    bool includeIds = false,
  }) {
    if (list.isEmpty) return '';
    if (!includeIds) {
      if (list.length == 1 && _normalizeArtistRole(list.first.role) == 'main') {
        return list.first.name.trim();
      }
      return list
          .map(
            (a) =>
                '${a.name.trim()} (${ArtistRoleConstants.labelOf(_normalizeArtistRole(a.role))})',
          )
          .join(', ');
    }
    String formatIdTag(TrackArtistCredit credit) {
      final id = credit.artistId.trim();
      return id.isEmpty ? '[new]' : '[#$id]';
    }

    if (list.length == 1 && _normalizeArtistRole(list.first.role) == 'main') {
      return '${list.first.name.trim()} ${formatIdTag(list.first)}';
    }
    return list
        .map(
          (a) =>
              '${a.name.trim()} (${ArtistRoleConstants.labelOf(_normalizeArtistRole(a.role))}) ${formatIdTag(a)}',
        )
        .join(', ');
  }

  String _formatTrackArtistsForSummary(Track track) {
    if (_originalTrackArtists.isNotEmpty) {
      final indexed = _originalTrackArtists.indexed.toList()
        ..sort((a, b) {
          final posA = a.$2.position;
          final posB = b.$2.position;
          if (posA != null && posB != null) {
            final cmp = posA.compareTo(posB);
            if (cmp != 0) return cmp;
          } else if (posA != null) {
            return -1;
          } else if (posB != null) {
            return 1;
          }
          return a.$1.compareTo(b.$1);
        });
      final parts = <String>[];
      for (final (_, credit) in indexed) {
        final name = credit.name.trim();
        if (name.isEmpty) continue;
        final role = credit.role.trim().toLowerCase();
        if (role.isEmpty || role == 'main') {
          parts.add(name);
        } else {
          parts.add('$name (${ArtistRoleConstants.labelOf(role)})');
        }
      }
      if (parts.isNotEmpty) {
        return parts.join(', ');
      }
    }
    return track.artist.isNotEmpty ? track.artist : 'Unknown Artist';
  }

  List<TrackArtistCredit> _fallbackCreditsFromTrack(Track? track) {
    final raw = (track?.artistName ?? '').trim();
    if (raw.isEmpty) return const [];
    return [
      TrackArtistCredit(artistId: '', name: raw, role: 'main', position: 0),
    ];
  }

  Future<void> _loadTrackArtists({
    bool resetDraft = true,
    bool suppressSetState = false,
  }) async {
    final callId = ++_trackArtistsCallId;
    final track = _track;
    final service = widget.musicService;
    if (track == null || track.id.trim().isEmpty || service == null) {
      final trackArtistSummary = (track?.artistName?.trim().isEmpty ?? true)
          ? null
          : track!.artistName!.trim();
      final preserveStructured =
          track != null &&
          !_trackArtistsFromFallback &&
          _originalTrackArtists.isNotEmpty &&
          _joinedArtistNames(_originalTrackArtists) == trackArtistSummary;
      final fallback = preserveStructured
          ? List<TrackArtistCredit>.from(_originalTrackArtists)
          : _fallbackCreditsFromTrack(track);
      void applyFallback() {
        final wasDirty = _areTrackArtistsDirty;
        _originalTrackArtists = fallback;
        _trackArtistsFromFallback = !preserveStructured;
        if (resetDraft && !wasDirty) {
          _draftTrackArtists = List<TrackArtistCredit>.from(fallback);
        } else if (resetDraft && !_isEditing) {
          _draftTrackArtists = List<TrackArtistCredit>.from(fallback);
        }
        _isLoadingTrackArtists = false;
      }

      if (suppressSetState) {
        applyFallback();
      } else if (mounted) {
        setState(applyFallback);
      }
      return;
    }

    if (suppressSetState) {
      _isLoadingTrackArtists = true;
    } else if (mounted) {
      setState(() => _isLoadingTrackArtists = true);
    }
    try {
      final fetched = await service.getTrackArtists(track.id);
      if (!mounted || callId != _trackArtistsCallId || _track?.id != track.id) {
        return;
      }
      final loadedFromService =
          fetched.isNotEmpty || service is ArtistGovernanceService;
      final trackArtistSummary = (track.artistName?.trim().isEmpty ?? true)
          ? null
          : track.artistName!.trim();
      final preserveStructured =
          !loadedFromService &&
          !_trackArtistsFromFallback &&
          _originalTrackArtists.isNotEmpty &&
          _joinedArtistNames(_originalTrackArtists) == trackArtistSummary;
      final resolved = loadedFromService
          ? fetched
          : preserveStructured
          ? List<TrackArtistCredit>.from(_originalTrackArtists)
          : _fallbackCreditsFromTrack(track);
      setState(() {
        final wasDirty = _areTrackArtistsDirty;
        final wasFromFallback = _trackArtistsFromFallback;
        final previousOriginal = _originalTrackArtists;
        _originalTrackArtists = resolved;
        _trackArtistsFromFallback = !loadedFromService && !preserveStructured;
        if (resetDraft || !wasDirty) {
          _draftTrackArtists = List<TrackArtistCredit>.from(resolved);
        } else if (wasFromFallback && loadedFromService) {
          // Backfill resolved artist IDs onto still-present fallback items
          // without restoring user-deleted credits, overwriting role edits,
          // duplicating homonym artist IDs, or disrupting user ordering. If a
          // still-present synthetic joined fallback represents multiple
          // resolved credits, expand only that slot in-place.
          final fallbackNames = previousOriginal
              .where((c) => c.artistId.trim().isEmpty)
              .map((c) => normalizeArtistName(c.name))
              .toSet();
          final resolvedIdsByName = <String, List<String>>{};
          for (final credit in resolved) {
            final id = credit.artistId.trim();
            final key = normalizeArtistName(credit.name);
            if (id.isNotEmpty && key.isNotEmpty) {
              resolvedIdsByName.putIfAbsent(key, () => <String>[]).add(id);
            }
          }
          final claimedIds = <String>{
            for (final draft in _draftTrackArtists)
              if (draft.artistId.trim().isNotEmpty) draft.artistId.trim(),
          };
          final merged = <TrackArtistCredit>[];

          bool isRepresentedElsewhere(
            TrackArtistCredit candidate,
            TrackArtistCredit currentDraft,
          ) {
            final candidateId = candidate.artistId.trim();
            final candidateKey = normalizeArtistName(candidate.name);
            if (candidateId.isNotEmpty && claimedIds.contains(candidateId)) {
              return true;
            }
            bool matchesOther(TrackArtistCredit other) {
              final otherId = other.artistId.trim();
              if (candidateId.isNotEmpty && otherId.isNotEmpty) {
                return otherId == candidateId;
              }
              return candidateKey.isNotEmpty &&
                  normalizeArtistName(other.name) == candidateKey;
            }

            if (merged.any(matchesOther)) return true;
            return _draftTrackArtists.any(
              (other) => !identical(other, currentDraft) && matchesOther(other),
            );
          }

          for (final draft in _draftTrackArtists) {
            final draftKey = normalizeArtistName(draft.name);
            if (draft.artistId.trim().isEmpty) {
              String? matchedId;
              final candidates = resolvedIdsByName[draftKey];
              if (candidates != null) {
                for (final candidateId in candidates) {
                  if (claimedIds.add(candidateId)) {
                    matchedId = candidateId;
                    break;
                  }
                }
              }
              if (matchedId != null) {
                merged.add(draft.copyWith(artistId: matchedId));
                if (fallbackNames.contains(draftKey) && resolved.isNotEmpty) {
                  for (final credit in resolved) {
                    if (isRepresentedElsewhere(credit, draft)) continue;
                    final creditId = credit.artistId.trim();
                    if (creditId.isNotEmpty) claimedIds.add(creditId);
                    merged.add(credit);
                  }
                }
                continue;
              }
              if (fallbackNames.contains(draftKey) && resolved.isNotEmpty) {
                for (final credit in resolved) {
                  if (isRepresentedElsewhere(credit, draft)) continue;
                  final creditId = credit.artistId.trim();
                  if (creditId.isNotEmpty) claimedIds.add(creditId);
                  merged.add(credit);
                }
                continue;
              }
            }
            merged.add(draft);
          }
          _draftTrackArtists = [
            for (var i = 0; i < merged.length; i++)
              merged[i].copyWith(position: i),
          ];
        } else if (loadedFromService) {
          // Reconcile stale artist IDs that existed in previousOriginal but
          // disappeared from resolved (e.g. deleted by an external merge or
          // split while editing): remap to an unclaimed matching normalized
          // name in resolved if available, otherwise clear the stale artistId
          // so saving resolves cleanly by name instead of failing
          // track.set_artists with ArtistNotFound.
          final previousOriginalIds = <String>{
            for (final c in previousOriginal)
              if (c.artistId.trim().isNotEmpty) c.artistId.trim(),
          };
          final resolvedIds = <String>{
            for (final c in resolved)
              if (c.artistId.trim().isNotEmpty) c.artistId.trim(),
          };
          final resolvedIdsByName = <String, List<String>>{};
          for (final credit in resolved) {
            final id = credit.artistId.trim();
            final key = normalizeArtistName(credit.name);
            if (id.isNotEmpty && key.isNotEmpty) {
              resolvedIdsByName.putIfAbsent(key, () => <String>[]).add(id);
            }
          }
          final claimedIds = <String>{
            for (final draft in _draftTrackArtists)
              if (draft.artistId.trim().isNotEmpty &&
                  (!previousOriginalIds.contains(draft.artistId.trim()) ||
                      resolvedIds.contains(draft.artistId.trim())))
                draft.artistId.trim(),
          };
          var changed = false;
          final reconciled = <TrackArtistCredit>[];
          for (final draft in _draftTrackArtists) {
            final id = draft.artistId.trim();
            if (id.isNotEmpty &&
                previousOriginalIds.contains(id) &&
                !resolvedIds.contains(id)) {
              String? remappedId;
              final candidates =
                  resolvedIdsByName[normalizeArtistName(draft.name)];
              if (candidates != null) {
                for (final candidateId in candidates) {
                  if (claimedIds.add(candidateId)) {
                    remappedId = candidateId;
                    break;
                  }
                }
              }
              if (remappedId != null) {
                reconciled.add(draft.copyWith(artistId: remappedId));
              } else {
                reconciled.add(draft.copyWith(artistId: ''));
              }
              changed = true;
            } else {
              reconciled.add(draft);
            }
          }
          if (changed) {
            _draftTrackArtists = [
              for (var i = 0; i < reconciled.length; i++)
                reconciled[i].copyWith(position: i),
            ];
          }
        }
        _isLoadingTrackArtists = false;
      });
    } catch (_) {
      if (!mounted || callId != _trackArtistsCallId || _track?.id != track.id) {
        return;
      }
      final trackArtistSummary = (track.artistName?.trim().isEmpty ?? true)
          ? null
          : track.artistName!.trim();
      final preserveStructured =
          !_trackArtistsFromFallback &&
          _originalTrackArtists.isNotEmpty &&
          _joinedArtistNames(_originalTrackArtists) == trackArtistSummary;
      final fallback = preserveStructured
          ? List<TrackArtistCredit>.from(_originalTrackArtists)
          : _fallbackCreditsFromTrack(track);
      setState(() {
        final wasDirty = _areTrackArtistsDirty;
        _originalTrackArtists = fallback;
        _trackArtistsFromFallback = !preserveStructured;
        if (resetDraft || !wasDirty) {
          _draftTrackArtists = List<TrackArtistCredit>.from(fallback);
        }
        _isLoadingTrackArtists = false;
      });
    }
  }

  List<Album> _availableAlbumEntities = [];
  List<Work> _availableWorks = [];

  String? _resolveCurrentAlbumId() {
    final explicit = widget.albumId?.trim();
    final editedTitle = _albumController.text.trim();
    final originalTitle = (_track?.albumTitle ?? '').trim();
    final albumTitleUnchanged =
        editedTitle.toLowerCase() == originalTitle.toLowerCase();
    if (explicit != null &&
        explicit.isNotEmpty &&
        !explicit.startsWith('virtual-album:') &&
        albumTitleUnchanged) {
      return explicit;
    }
    if (editedTitle.isEmpty) return null;
    final lower = editedTitle.toLowerCase();
    final matched = _availableAlbumEntities
        .where(
          (a) =>
              a.id.isNotEmpty &&
              !a.id.startsWith('virtual-album:') &&
              a.title.trim().toLowerCase() == lower,
        )
        .firstOrNull;
    return matched?.id;
  }

  bool get _showDiscNumberField => _resolveCurrentAlbumId() != null;
  List<String> _availableWorkTitles = [];
  List<Tag> _trackTags = const [];
  int _trackTagsCallId = 0;
  Map<String, String> _validationErrors = {};
  int _fetchDetailsCallId = 0;
  WaveformData? _waveform;
  int _waveformCallId = 0;
  int _selectVersionCallId = 0;

  static final _iswcRegex = RegExp(
    r'^T[-.]?(?:\d{9}|\d{3}[-.]\d{3}[-.]\d{3})[-.]?\d$',
    caseSensitive: false,
  );

  static final _isrcRegex = RegExp(
    r'^[A-Z]{2}-?[A-Z0-9]{3}-?\d{2}-?\d{5}$',
    caseSensitive: false,
  );

  @override
  void initState() {
    super.initState();
    _track = widget.track;
    _selectedAudio = widget.initialAudio;
    _sourceData = widget.initialSourceData;
    _resolvedAsset = widget.asset;

    widget.playbackController?.addListener(_onPlaybackStateChanged);
    widget.preferencesService?.addListener(_onPreferencesChanged);

    _titleController = TextEditingController()
      ..addListener(_onFormFieldChanged);
    _artistController = TextEditingController()
      ..addListener(_onArtistInputChanged);
    _albumController = TextEditingController()
      ..addListener(_onFormFieldChanged);
    _workController = TextEditingController()..addListener(_onFormFieldChanged);
    _yearController = TextEditingController()..addListener(_onFormFieldChanged);
    _trackNumberController = TextEditingController()
      ..addListener(_onFormFieldChanged);
    _discNumberController = TextEditingController()
      ..addListener(_onFormFieldChanged);
    _genreController = TextEditingController()
      ..addListener(_onFormFieldChanged);
    _iswcController = TextEditingController()..addListener(_onFormFieldChanged);
    _isrcController = TextEditingController()..addListener(_onFormFieldChanged);

    _artistFocusNode = FocusNode();
    _albumFocusNode = FocusNode();
    _workFocusNode = FocusNode();

    final activePcmHash =
        widget.track?.pcmHash ?? widget.initialAudio?.pcmHash ?? '';
    final explicitFileHash = widget.asset?.fileHash;
    final hasEntityToFetch =
        widget.musicService != null &&
        (activePcmHash.isNotEmpty ||
            (explicitFileHash != null && explicitFileHash.isNotEmpty));
    _isLoading = hasEntityToFetch;

    _syncControllersFromTrack(_track);
    _fetchDetails();
    if (!hasEntityToFetch) {
      _loadWaveform();
    }
    _loadTrackTags();
    _loadTrackArtists(suppressSetState: true);
  }

  void _onPlaybackStateChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _onPreferencesChanged() {
    if (mounted) {
      _loadWaveform();
      setState(() {});
    }
  }

  void _syncControllersFromTrack(Track? track) {
    _titleController.text = track?.title ?? '';
    _artistController.clear();
    if (_originalTrackArtists.isEmpty && _draftTrackArtists.isEmpty) {
      final fallback = _fallbackCreditsFromTrack(track);
      _originalTrackArtists = fallback;
      _draftTrackArtists = List<TrackArtistCredit>.from(fallback);
      _trackArtistsFromFallback = true;
    }
    _albumController.text = track?.albumTitle ?? '';
    _workController.text = track?.workTitle ?? '';
    _yearController.text = track?.recordingYear?.toString() ?? '';
    _trackNumberController.text = track?.trackNumber?.toString() ?? '';
    _discNumberController.text = track?.discNumber?.toString() ?? '';
    _genreController.text = track?.genre ?? '';
    _iswcController.text = track?.iswc ?? '';
    _isrcController.text = track?.isrc ?? '';
  }

  @override
  void didUpdateWidget(covariant AudioInspectorContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playbackController != widget.playbackController) {
      oldWidget.playbackController?.removeListener(_onPlaybackStateChanged);
      widget.playbackController?.addListener(_onPlaybackStateChanged);
    }
    if (oldWidget.preferencesService != widget.preferencesService) {
      oldWidget.preferencesService?.removeListener(_onPreferencesChanged);
      widget.preferencesService?.addListener(_onPreferencesChanged);
      _loadWaveform();
    }

    final trackChanged = oldWidget.track?.id != widget.track?.id;
    final pcmHashChanged =
        (oldWidget.track?.pcmHash.trim() ?? '') !=
        (widget.track?.pcmHash.trim() ?? '');
    final assetChanged = oldWidget.asset?.fileHash != widget.asset?.fileHash;
    final trackDataChanged = oldWidget.track != widget.track;
    final serviceChanged = oldWidget.musicService != widget.musicService;
    final catalogRevisionChanged =
        oldWidget.catalogRevision != widget.catalogRevision;

    if (serviceChanged || catalogRevisionChanged) {
      _fetchAutocompleteSuggestions(suppressSetState: true);
    }

    if (trackChanged ||
        oldWidget.track?.pcmHash != widget.track?.pcmHash ||
        assetChanged ||
        oldWidget.initialAudio != widget.initialAudio ||
        oldWidget.initialSourceData != widget.initialSourceData ||
        serviceChanged) {
      if (trackChanged) {
        if (_artistFocusNode.hasFocus) _artistFocusNode.unfocus();
        if (_albumFocusNode.hasFocus) _albumFocusNode.unfocus();
        if (_workFocusNode.hasFocus) _workFocusNode.unfocus();
        _isEditing = false;
        _isSaving = false;
        _isSwitchingActive = false;
        _isMutatingFamily = false;
        _familyMutationSeq++;
        _isConfirming = false;
        _saveErrorMessage = null;
        _switchAudioErrorMessage = null;
        _validationErrors.clear();
        _trackTags = const [];
        _originalTrackArtists = const [];
        _draftTrackArtists = const [];
        _trackArtistsFromFallback = false;
        _catalogRevisionChangedWhileBusy = false;
      }
      // State Caching / Continuity:
      // Avoid needlessly clearing _audioVersions if the inspected audio entity hasn't changed.
      if (trackChanged || assetChanged) {
        _audioVersions = [];
      }
      if (trackChanged || pcmHashChanged || assetChanged) {
        _waveform = null;
      }
      if (trackChanged ||
          pcmHashChanged ||
          assetChanged ||
          oldWidget.initialAudio?.pcmHash != widget.initialAudio?.pcmHash ||
          serviceChanged) {
        _sourceDataByAsset = const {};
        _isAddingSourceData = false;
      }
      _track = widget.track;
      _selectedAudio = widget.initialAudio;
      _sourceData = widget.initialSourceData;
      _resolvedAsset = widget.asset;
      _resolvedImageAsset = null;
      if (!_isEditing) {
        _syncControllersFromTrack(_track);
      }
      _fetchDetails();
      _loadWaveform();
      _loadTrackTags();
      _loadTrackArtists(resetDraft: !_isEditing, suppressSetState: true);
    } else if (trackDataChanged) {
      _track = widget.track;
      if (!_isEditing) {
        _syncControllersFromTrack(_track);
        _loadTrackArtists(resetDraft: true, suppressSetState: true);
      } else if (catalogRevisionChanged) {
        if (_isSaving || _isConfirming) {
          _catalogRevisionChangedWhileBusy = true;
        } else {
          _loadTrackArtists(resetDraft: false, suppressSetState: true);
        }
      }
    } else if (catalogRevisionChanged) {
      if (_isSaving || _isConfirming) {
        _catalogRevisionChangedWhileBusy = true;
      } else {
        _loadTrackArtists(resetDraft: !_isEditing, suppressSetState: true);
      }
    }
  }

  @override
  void dispose() {
    widget.preferencesService?.removeListener(_onPreferencesChanged);
    widget.playbackController?.removeListener(_onPlaybackStateChanged);
    _titleController.removeListener(_onFormFieldChanged);
    _artistController.removeListener(_onArtistInputChanged);
    _albumController.removeListener(_onFormFieldChanged);
    _workController.removeListener(_onFormFieldChanged);
    _yearController.removeListener(_onFormFieldChanged);
    _trackNumberController.removeListener(_onFormFieldChanged);
    _discNumberController.removeListener(_onFormFieldChanged);
    _genreController.removeListener(_onFormFieldChanged);
    _iswcController.removeListener(_onFormFieldChanged);
    _isrcController.removeListener(_onFormFieldChanged);
    _titleController.dispose();
    _artistController.dispose();
    _albumController.dispose();
    _workController.dispose();
    _yearController.dispose();
    _trackNumberController.dispose();
    _discNumberController.dispose();
    _genreController.dispose();
    _iswcController.dispose();
    _isrcController.dispose();

    _artistFocusNode.dispose();
    _albumFocusNode.dispose();
    _workFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadWaveform() async {
    final effectiveAsset = _resolvedAsset ?? widget.asset;
    if (_track == null && effectiveAsset?.isImage == true) {
      if (mounted && _waveform != null) {
        setState(() {
          _waveform = null;
        });
      }
      return;
    }

    final showWaveform =
        widget.preferencesService?.showInspectorWaveform ?? true;
    if (!showWaveform) {
      if (mounted && _waveform != null) {
        setState(() {
          _waveform = null;
        });
      }
      return;
    }

    final service = widget.musicService;
    final track = _track;
    final audio = _selectedAudio;
    final activePcmHash = audio?.pcmHash.isNotEmpty == true
        ? audio!.pcmHash
        : (track?.pcmHash.isNotEmpty == true
              ? track!.pcmHash
              : (_currentActivePcmHash.isNotEmpty
                    ? _currentActivePcmHash
                    : ''));
    final key = activePcmHash.isNotEmpty ? activePcmHash : (track?.id ?? '');

    if (service == null || key.isEmpty) {
      if (mounted && _waveform != null) {
        setState(() {
          _waveform = null;
        });
      }
      return;
    }

    final points = widget.preferencesService?.inspectorWaveformPoints ?? 100;
    final callId = ++_waveformCallId;
    try {
      final wf = await service.getWaveform(key, points: points);
      if (!mounted || callId != _waveformCallId) return;
      setState(() {
        _waveform = wf;
      });
    } catch (_) {
      if (!mounted || callId != _waveformCallId) return;
      setState(() {
        _waveform = null;
      });
    }
  }

  Future<void> _loadTrackTags() async {
    final service = widget.musicService;
    final track = _track;
    if (service == null || track == null || track.id.isEmpty) {
      if (_trackTags.isNotEmpty) {
        setState(() => _trackTags = const []);
      }
      return;
    }
    final callId = ++_trackTagsCallId;
    try {
      final tags = await service.getEntityTags(track.id, entityType: 'track');
      if (!mounted || callId != _trackTagsCallId) return;
      setState(() {
        _trackTags = tags;
      });
    } catch (_) {
      // Gracefully keep current tags on transient error.
    }
  }

  Future<void> _openManageTagsDialog() async {
    final service = widget.musicService;
    final track = _track;
    if (service == null || track == null || track.id.isEmpty) return;
    final scope = LyraDesignSystemScope.of(context);
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => LyraDesignSystemScope(
        factory: scope.factory,
        tokens: scope.tokens,
        themeModeNotifier: scope.themeModeNotifier,
        child: ManageEntityTagsDialog(
          musicService: service,
          entityId: track.id,
          entityType: 'track',
          entityName: track.displayTitle,
          onChanged: () {
            _loadTrackTags();
            widget.onTagsChanged?.call();
          },
        ),
      ),
    );
    if (mounted) {
      await _loadTrackTags();
    }
  }

  Future<void> _openAssignWorkDialog() async {
    final service = widget.musicService;
    final track = _track;
    if (service == null || track == null || track.id.isEmpty) return;
    final scope = LyraDesignSystemScope.of(context);
    await showDialog<Track>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => LyraDesignSystemScope(
        factory: scope.factory,
        tokens: scope.tokens,
        themeModeNotifier: scope.themeModeNotifier,
        child: AssignWorkDialog(
          musicService: service,
          track: track,
          onWorkCreated: (createdWork) {
            widget.onWorkCreated?.call(createdWork);
            if (!mounted) return;
            if (!_availableWorks.any((w) => w.id == createdWork.id)) {
              setState(() {
                _availableWorks = [..._availableWorks, createdWork];
              });
            }
          },
          onWorkChanged: (updatedTrack) {
            if (!mounted) return;
            final current = _track;
            final boundAlbumId = widget.albumId?.trim();
            final hasBoundAlbum =
                boundAlbumId != null &&
                boundAlbumId.isNotEmpty &&
                !boundAlbumId.startsWith('virtual-album:');
            final nextInspected =
                current != null &&
                    current.id == updatedTrack.id &&
                    hasBoundAlbum
                ? updatedTrack.copyWith(
                    trackNumber: current.trackNumber,
                    clearTrackNumber: current.trackNumber == null,
                    discNumber: current.discNumber,
                    clearDiscNumber: current.discNumber == null,
                  )
                : updatedTrack;
            setState(() {
              _track = nextInspected;
              if (_isEditing && !_isDirty) {
                _isEditing = false;
              }
            });
            _notifyTrackUpdated(updatedTrack, null);
          },
        ),
      ),
    );
  }

  void _notifyTrackUpdated(Track updatedTrack, String? albumId) {
    if (widget.onTrackUpdatedForAlbum != null) {
      widget.onTrackUpdatedForAlbum!.call(updatedTrack, albumId);
    } else {
      widget.onTrackUpdated?.call(updatedTrack);
    }
  }

  void _notifyTrackArtistsUpdated(Set<String> affectedArtistIds) {
    if (widget.onTrackArtistsUpdatedWithIds != null) {
      widget.onTrackArtistsUpdatedWithIds!.call(
        Set<String>.unmodifiable(affectedArtistIds),
      );
    } else {
      widget.onTrackArtistsUpdated?.call();
    }
  }

  Future<void> _fetchAutocompleteSuggestions({
    bool suppressSetState = false,
  }) async {
    final callId = ++_autocompleteCallId;
    final service = widget.musicService;
    if (service == null) {
      void clearSuggestions() {
        _availableArtistEntities = const [];
        _availableArtistAliases = const [];
        _availableAlbumEntities = [];
        _availableAlbums = [];
        _availableWorks = [];
        _availableWorkTitles = [];
      }

      if (suppressSetState) {
        clearSuggestions();
      } else if (mounted) {
        setState(clearSuggestions);
      }
      return;
    }
    try {
      final artists = await service.getArtists();
      List<ArtistAlias> aliases = const [];
      try {
        aliases = await service.listArtistAliases();
      } catch (_) {}
      final albums = await service.getAlbums();
      List<Work> works = const [];
      try {
        works = await service.getWorks();
      } catch (_) {}
      if (!mounted ||
          callId != _autocompleteCallId ||
          widget.musicService != service) {
        return;
      }
      setState(() {
        _availableArtistEntities = artists;
        _availableArtistAliases = aliases;
        _availableAlbumEntities = albums;
        _availableAlbums =
            albums
                .map((a) => a.title)
                .where((s) => s.trim().isNotEmpty)
                .toSet()
                .toList()
              ..sort();
        _availableWorks = works;
        _availableWorkTitles =
            works
                .map((w) => w.title)
                .where((s) => s.trim().isNotEmpty)
                .toSet()
                .toList()
              ..sort();
      });
    } catch (_) {}
  }

  void _startEditing() {
    _syncControllersFromTrack(_track);
    _draftTrackArtists = List<TrackArtistCredit>.from(_originalTrackArtists);
    _loadTrackArtists(resetDraft: false);
    _fetchAutocompleteSuggestions();
    setState(() {
      _validationErrors.clear();
      _saveErrorMessage = null;
      _isEditing = true;
    });
  }

  void _cancelEditing() {
    FocusScope.of(context).unfocus();
    if (_artistFocusNode.hasFocus) _artistFocusNode.unfocus();
    if (_albumFocusNode.hasFocus) _albumFocusNode.unfocus();
    if (_workFocusNode.hasFocus) _workFocusNode.unfocus();
    _artistController.clear();
    setState(() {
      _draftTrackArtists = List<TrackArtistCredit>.from(_originalTrackArtists);
      _validationErrors.clear();
      _saveErrorMessage = null;
      _isEditing = false;
      _isSaving = false;
      _isConfirming = false;
    });
  }

  void _clearFieldError(String fieldKey) {
    if (_validationErrors.containsKey(fieldKey)) {
      setState(() {
        _validationErrors.remove(fieldKey);
      });
    }
  }

  bool _validateFields() {
    final errors = <String, String>{};

    final title = _titleController.text.trim();
    if (title.isEmpty) {
      errors['title'] = 'Title cannot be empty';
    }

    final pendingArtist = _inspectPendingArtistInput();
    if (pendingArtist.validationError != null) {
      errors['artists'] = pendingArtist.validationError!;
    } else if (_draftTrackArtists.any(
      (c) => kLyraSingleLineControlCharPattern.hasMatch(c.name.trim()),
    )) {
      errors['artists'] =
          'Artist name cannot contain control characters or line breaks';
    }

    final iswc = _iswcController.text.trim();
    if (iswc.isNotEmpty && !_iswcRegex.hasMatch(iswc)) {
      errors['iswc'] = 'Invalid ISWC format (e.g. T-123.456.789-0)';
    }

    final isrc = _isrcController.text.trim();
    if (isrc.isNotEmpty && !_isrcRegex.hasMatch(isrc)) {
      errors['isrc'] = 'Invalid ISRC format (e.g. US-SM1-59-00001)';
    }

    final year = _yearController.text.trim();
    if (year.isNotEmpty) {
      final parsed = int.tryParse(year);
      if (parsed == null || parsed < 1000 || parsed > 2100) {
        errors['year'] = 'Year must be between 1000 and 2100';
      }
    }

    final trackNum = _trackNumberController.text.trim();
    if (trackNum.isNotEmpty) {
      final parsed = int.tryParse(trackNum);
      if (parsed == null || parsed < 1) {
        errors['trackNumber'] = 'Track number must be 1 or greater';
      }
    }

    if (_showDiscNumberField) {
      final discNum = _discNumberController.text.trim();
      if (discNum.isNotEmpty) {
        final parsed = int.tryParse(discNum, radix: 10);
        if (parsed == null || parsed < 1) {
          errors['discNumber'] = 'Disc number must be 1 or greater';
        }
      }
    }

    setState(() {
      _validationErrors = errors;
    });

    return errors.isEmpty;
  }

  List<InspectorFieldDiff> _computeFieldDiffs() {
    if (_track == null) return [];

    final effectiveDraftArtists = _effectiveDraftTrackArtistsWithPendingInput();
    final artistsDirty = _areTrackArtistsDifferent(
      effectiveDraftArtists,
      _originalTrackArtists,
    );
    var oldArtistsDiff = _formatTrackArtistsForDiff(_originalTrackArtists);
    var newArtistsDiff = _formatTrackArtistsForDiff(effectiveDraftArtists);
    if (artistsDirty && oldArtistsDiff == newArtistsDiff) {
      oldArtistsDiff = _formatTrackArtistsForDiff(
        _originalTrackArtists,
        includeIds: true,
      );
      newArtistsDiff = _formatTrackArtistsForDiff(
        effectiveDraftArtists,
        includeIds: true,
      );
    }

    final List<InspectorFieldDiff> diffs = [
      InspectorFieldDiff(
        label: 'Title',
        oldValue: _track!.title,
        newValue: _titleController.text.trim(),
      ),
      InspectorFieldDiff(
        label: 'Artists',
        oldValue: oldArtistsDiff,
        newValue: newArtistsDiff,
      ),
      InspectorFieldDiff(
        label: 'Album',
        oldValue: _track!.albumTitle,
        newValue: _albumController.text.trim(),
      ),
      InspectorFieldDiff(
        label: 'Work',
        oldValue: _track!.workTitle,
        newValue: _workController.text.trim(),
      ),
      InspectorFieldDiff(
        label: 'Year',
        oldValue: _track!.recordingYear?.toString(),
        newValue: _yearController.text.trim(),
      ),
      InspectorFieldDiff(
        label: 'Track No.',
        oldValue: _track!.trackNumber?.toString(),
        newValue: _trackNumberController.text.trim(),
      ),
      if (_showDiscNumberField)
        InspectorFieldDiff(
          label: 'Disc No.',
          oldValue: _track!.discNumber?.toString(),
          newValue: _discNumberController.text.trim(),
        ),
      InspectorFieldDiff(
        label: 'Genre',
        oldValue: _track!.genre,
        newValue: _genreController.text.trim(),
      ),
      InspectorFieldDiff(
        label: 'ISWC',
        oldValue: _track!.iswc,
        newValue: _iswcController.text.trim(),
      ),
      InspectorFieldDiff(
        label: 'ISRC',
        oldValue: _track!.isrc,
        newValue: _isrcController.text.trim(),
      ),
    ];

    return diffs.where((d) => d.isChanged).toList();
  }

  ({TrackArtistCredit? pendingCredit, String? validationError})
  _inspectPendingArtistInput() {
    final raw = _artistController.text.trim();
    if (raw.isEmpty) {
      return (pendingCredit: null, validationError: null);
    }
    if (kLyraSingleLineControlCharPattern.hasMatch(raw)) {
      return (
        pendingCredit: null,
        validationError:
            'Artist name cannot contain control characters or line breaks',
      );
    }
    final normalizedRaw = normalizeArtistName(raw);
    if (normalizedRaw.isEmpty) {
      return (pendingCredit: null, validationError: null);
    }

    var resolvedId = '';
    var resolvedName = raw;

    final exactArtists = _availableArtistEntities.where((a) {
      final name = a.name.trim();
      return name.isNotEmpty && normalizeArtistName(name) == normalizedRaw;
    }).toList();
    if (exactArtists.length > 1) {
      return (
        pendingCredit: null,
        validationError:
            'Multiple artists match "$raw" — select one from the suggestions',
      );
    }
    if (exactArtists.length == 1) {
      resolvedId = exactArtists.first.id.trim();
      resolvedName = exactArtists.first.name.trim();
    } else {
      final matchingAliases = _availableArtistAliases
          .where((a) => normalizeArtistName(a.aliasName) == normalizedRaw)
          .toList();
      if (matchingAliases.isNotEmpty) {
        final resolvedTargets =
            <String, ({String artistId, String canonical})>{};
        for (final alias in matchingAliases) {
          final aliasArtistId = alias.artistId.trim();
          final canonical = alias.artistName.trim().isNotEmpty
              ? alias.artistName.trim()
              : (_availableArtistEntities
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
          return (
            pendingCredit: null,
            validationError:
                'Alias "$raw" matches multiple artists — select one from the suggestions',
          );
        }
        if (resolvedTargets.length == 1) {
          final target = resolvedTargets.values.first;
          resolvedId = target.artistId;
          resolvedName = target.canonical;
        }
      }
    }

    final normalizedResolved = normalizeArtistName(resolvedName);
    final alreadyPresent = _draftTrackArtists.any((existing) {
      final existingId = existing.artistId.trim();
      if (resolvedId.isNotEmpty && existingId.isNotEmpty) {
        return existingId == resolvedId;
      }
      return normalizeArtistName(existing.name) == normalizedResolved;
    });

    if (alreadyPresent) {
      return (pendingCredit: null, validationError: null);
    }

    return (
      pendingCredit: TrackArtistCredit(
        artistId: resolvedId,
        name: resolvedName,
        role: 'main',
        position: _draftTrackArtists.length,
      ),
      validationError: null,
    );
  }

  List<TrackArtistCredit> _effectiveDraftTrackArtistsWithPendingInput() {
    final pending = _inspectPendingArtistInput();
    if (pending.pendingCredit == null) {
      return _draftTrackArtists;
    }

    final next = [..._draftTrackArtists, pending.pendingCredit!];
    return [
      for (var i = 0; i < next.length; i++) next[i].copyWith(position: i),
    ];
  }

  Future<void> _saveEditing() async {
    if (_isSaving || _isConfirming || _isLoadingTrackArtists) return;

    final targetTrack = _track;
    if (targetTrack == null) return;
    final service = widget.musicService;

    if (!_isDirty) {
      return;
    }

    if (!_validateFields()) {
      return;
    }

    final diffs = _computeFieldDiffs();

    FocusScope.of(context).unfocus();
    if (_artistFocusNode.hasFocus) _artistFocusNode.unfocus();
    if (_albumFocusNode.hasFocus) _albumFocusNode.unfocus();
    if (_workFocusNode.hasFocus) _workFocusNode.unfocus();

    setState(() {
      _isConfirming = true;
      _saveErrorMessage = null;
    });

    bool? confirmed;
    try {
      final scope = LyraDesignSystemScope.of(context);
      final shadTheme = ShadTheme.of(context);
      bool popped = false;
      confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: true,
        barrierLabel: 'Dismiss',
        builder: (dialogCtx) => ShadTheme(
          data: shadTheme,
          child: LyraDesignSystemScope(
            factory: scope.factory,
            tokens: scope.tokens,
            performance: scope.performance,
            themeModeNotifier: scope.themeModeNotifier,
            child: InspectorMetadataDiffDialog(
              diffs: diffs,
              onConfirm: () {
                if (popped) return;
                popped = true;
                Navigator.of(dialogCtx).pop(true);
              },
              onCancel: () {
                if (popped) return;
                popped = true;
                Navigator.of(dialogCtx).pop(false);
              },
            ),
          ),
        ),
      );
    } catch (_) {
      confirmed = false;
    } finally {
      if (mounted && _track?.id == targetTrack.id) {
        setState(() {
          _isConfirming = false;
          if (confirmed == true) {
            _isSaving = true;
          }
        });
      }
    }

    if (confirmed != true || !mounted || _track?.id != targetTrack.id) {
      if (mounted &&
          _track?.id == targetTrack.id &&
          _catalogRevisionChangedWhileBusy) {
        _catalogRevisionChangedWhileBusy = false;
        _loadTrackArtists(resetDraft: !_isEditing);
      }
      return;
    }

    // Re-validate pending artist input after the async confirmation boundary
    // in case autocomplete suggestions refreshed with a newly colliding homonym
    // or ambiguous alias while the diff dialog was open.
    final pendingAfterConfirm = _inspectPendingArtistInput();
    if (pendingAfterConfirm.validationError != null) {
      final shouldReload = _catalogRevisionChangedWhileBusy;
      _catalogRevisionChangedWhileBusy = false;
      setState(() {
        _isSaving = false;
        _validationErrors = {
          ..._validationErrors,
          'artists': pendingAfterConfirm.validationError!,
        };
      });
      if (shouldReload) {
        _loadTrackArtists(resetDraft: !_isEditing);
      }
      return;
    }

    // Invalidate any in-flight _loadTrackArtists so stale pre-save responses
    // cannot overwrite the state we are about to persist.
    ++_trackArtistsCallId;
    _isLoadingTrackArtists = false;

    if (pendingAfterConfirm.pendingCredit != null) {
      final next = [..._draftTrackArtists, pendingAfterConfirm.pendingCredit!];
      setState(() {
        _draftTrackArtists = [
          for (var i = 0; i < next.length; i++) next[i].copyWith(position: i),
        ];
        _artistController.clear();
      });
    } else if (_artistController.text.isNotEmpty) {
      _artistController.clear();
    }

    final liveTrack =
        (widget.track?.id == targetTrack.id ? widget.track : _track) ??
        targetTrack;

    final yearText = _yearController.text.trim();
    final trackNumberText = _trackNumberController.text.trim();
    final targetAlbumId = _resolveCurrentAlbumId();
    final hasAlbumForDisc = targetAlbumId != null;
    final discNumberText = _discNumberController.text.trim();
    final parsedYear = yearText.isNotEmpty ? int.tryParse(yearText) : null;
    final parsedTrackNumber = trackNumberText.isNotEmpty
        ? int.tryParse(trackNumberText)
        : null;
    final parsedDiscNumber = hasAlbumForDisc
        ? (discNumberText.isNotEmpty
              ? int.tryParse(discNumberText, radix: 10)
              : null)
        : liveTrack.discNumber;

    String? normalize(String s) => s.trim().isEmpty ? null : s.trim();

    final newWorkTitle = _workController.text.trim();
    final origWorkTitle = (liveTrack.workTitle ?? '').trim();
    final workChanged = newWorkTitle != origWorkTitle;

    setState(() {
      _isSaving = true;
      _saveErrorMessage = null;
    });

    FocusScope.of(context).unfocus();
    if (_artistFocusNode.hasFocus) _artistFocusNode.unfocus();
    if (_albumFocusNode.hasFocus) _albumFocusNode.unfocus();
    if (_workFocusNode.hasFocus) _workFocusNode.unfocus();

    Track? persistedTrack;
    String? partialFailureMessage;
    bool rpcPhaseComplete = false;
    var artistsUpdated = false;
    final affectedArtistIds = <String>{};
    String? partialEditedAlbumId;
    var draftArtistsSnapshot = List<TrackArtistCredit>.of(_draftTrackArtists);

    try {
      String? resolvedWorkId = liveTrack.workId;
      String? resolvedWorkTitle = liveTrack.workTitle;
      bool clearWork = false;

      if (workChanged) {
        if (newWorkTitle.isEmpty) {
          resolvedWorkId = null;
          resolvedWorkTitle = null;
          clearWork = liveTrack.workId != null && liveTrack.workId!.isNotEmpty;
        } else if (service != null) {
          Work? matched;
          for (final w in _availableWorks) {
            if (w.title.trim().toLowerCase() == newWorkTitle.toLowerCase()) {
              matched = w;
              break;
            }
          }
          if (matched == null) {
            final latestWorks = await service.getWorks();
            for (final w in latestWorks) {
              if (w.title.trim().toLowerCase() == newWorkTitle.toLowerCase()) {
                matched = w;
                break;
              }
            }
          }
          if (matched == null) {
            final created = await service.createWork(title: newWorkTitle);
            matched = created;
            widget.onWorkCreated?.call(created);
            if (mounted && !_availableWorks.any((w) => w.id == created.id)) {
              setState(() {
                _availableWorks = [..._availableWorks, created];
              });
            }
          }
          resolvedWorkId = matched.id;
          resolvedWorkTitle = matched.title;
        } else {
          resolvedWorkTitle = newWorkTitle;
        }
      }

      final updatedTrack = Track(
        id: liveTrack.id,
        pcmHash: liveTrack.pcmHash,
        workId: resolvedWorkId,
        workTitle: resolvedWorkTitle,
        title: _titleController.text.trim(),
        recordingYear: parsedYear,
        recordingMonth: liveTrack.recordingMonth,
        recordingDay: liveTrack.recordingDay,
        recordingLocation: liveTrack.recordingLocation,
        durationMs: liveTrack.durationMs,
        isrc: normalize(_isrcController.text),
        iswc: normalize(_iswcController.text),
        musicbrainzId: liveTrack.musicbrainzId,
        spotifyId: liveTrack.spotifyId,
        ytmId: liveTrack.ytmId,
        artistName:
            (_areTrackArtistsDirty && service is ArtistGovernanceService)
            ? liveTrack.artistName
            : _joinedArtistNames(_draftTrackArtists),
        albumTitle: normalize(_albumController.text),
        format: liveTrack.format,
        sampleRate: liveTrack.sampleRate,
        bitDepth: liveTrack.bitDepth,
        verified: liveTrack.verified,
        genre: normalize(_genreController.text),
        trackNumber: parsedTrackNumber,
        discNumber: parsedDiscNumber,
      );

      final albumChanged =
          (liveTrack.albumTitle?.trim() ?? '') !=
          (updatedTrack.albumTitle?.trim() ?? '');
      final trackNumChanged = parsedTrackNumber != liveTrack.trackNumber;
      final discChanged =
          hasAlbumForDisc && parsedDiscNumber != liveTrack.discNumber;
      final clearingTrackNumberOnSameAlbum =
          !albumChanged &&
          hasAlbumForDisc &&
          trackNumChanged &&
          parsedTrackNumber == null;
      final deferAlbumRelationSync =
          !albumChanged &&
          hasAlbumForDisc &&
          !(trackNumChanged && parsedTrackNumber == null);

      partialEditedAlbumId = !albumChanged ? targetAlbumId : null;
      final shouldSyncArtists = _areTrackArtistsDirty;
      final originalArtistsSnapshot = List<TrackArtistCredit>.of(
        _originalTrackArtists,
      );
      draftArtistsSnapshot = [
        for (var i = 0; i < _draftTrackArtists.length; i++)
          _draftTrackArtists[i].copyWith(
            role: _normalizeArtistRole(_draftTrackArtists[i].role),
            position: i,
          ),
      ];
      affectedArtistIds.addAll([
        for (final credit in originalArtistsSnapshot)
          if (credit.artistId.trim().isNotEmpty) credit.artistId.trim(),
        for (final credit in draftArtistsSnapshot)
          if (credit.artistId.trim().isNotEmpty) credit.artistId.trim(),
      ]);
      final artistInputs = [
        for (var i = 0; i < draftArtistsSnapshot.length; i++)
          draftArtistsSnapshot[i].toInput(positionOverride: i),
      ];
      Track savedTrack = updatedTrack;
      const minFeedbackDuration = Duration(milliseconds: 350);
      if (service != null) {
        final results = await Future.wait([
          service.updateTrack(
            updatedTrack,
            clearWork: clearWork,
            syncAlbumRelation: !deferAlbumRelationSync,
            syncArtistRelation: service is! ArtistGovernanceService,
            targetAlbumId: clearingTrackNumberOnSameAlbum
                ? targetAlbumId
                : null,
            previousTrackNumber: clearingTrackNumberOnSameAlbum
                ? liveTrack.trackNumber
                : null,
            previousDiscNumber: clearingTrackNumberOnSameAlbum
                ? liveTrack.discNumber
                : null,
          ),
          Future.delayed(minFeedbackDuration),
        ]);
        savedTrack = results.first as Track;
        persistedTrack = savedTrack;
        if (shouldSyncArtists && service is ArtistGovernanceService) {
          try {
            final persistedArtists = await service.setTrackArtists(
              liveTrack.id,
              artistInputs,
            );
            artistsUpdated = true;
            for (final credit in persistedArtists) {
              if (credit.artistId.trim().isNotEmpty) {
                affectedArtistIds.add(credit.artistId.trim());
              }
            }
            final persistedNames = _joinedArtistNames(persistedArtists);
            savedTrack = savedTrack.copyWith(
              artistName: persistedNames,
              clearArtistName: persistedNames == null,
            );
            persistedTrack = savedTrack;
            if (mounted && _track?.id == targetTrack.id) {
              ++_trackArtistsCallId;
              _originalTrackArtists = persistedArtists;
              _draftTrackArtists = List<TrackArtistCredit>.from(
                persistedArtists,
              );
              _trackArtistsFromFallback = false;
            }
          } catch (e) {
            partialFailureMessage =
                'Track metadata saved, but updating artists failed: $e';
            rethrow;
          }
        } else if (shouldSyncArtists) {
          artistsUpdated = true;
          final persistedNames = _joinedArtistNames(draftArtistsSnapshot);
          savedTrack = savedTrack.copyWith(
            artistName: persistedNames,
            clearArtistName: persistedNames == null,
          );
          persistedTrack = savedTrack;
          if (mounted && _track?.id == targetTrack.id) {
            _originalTrackArtists = draftArtistsSnapshot;
            _draftTrackArtists = List<TrackArtistCredit>.from(
              draftArtistsSnapshot,
            );
            _trackArtistsFromFallback = false;
          }
        }
        final sendPosition = trackNumChanged && parsedTrackNumber != null;
        final discNeedsSync =
            hasAlbumForDisc &&
            (discChanged ||
                ((trackNumChanged || albumChanged) &&
                    parsedDiscNumber != savedTrack.discNumber));
        if (targetAlbumId != null && (sendPosition || discNeedsSync)) {
          try {
            await service.updateTrackAlbum(
              liveTrack.id,
              targetAlbumId,
              position: sendPosition ? parsedTrackNumber : null,
              discNumber: discNeedsSync ? parsedDiscNumber : null,
              clearDiscNumber: discNeedsSync && parsedDiscNumber == null,
            );
          } catch (e) {
            partialFailureMessage =
                'Track metadata saved, but updating album failed: $e';
            rethrow;
          }
        }
        if (!albumChanged && hasAlbumForDisc) {
          savedTrack = savedTrack.copyWith(
            trackNumber: parsedTrackNumber,
            clearTrackNumber: parsedTrackNumber == null,
            discNumber: parsedDiscNumber,
            clearDiscNumber: parsedDiscNumber == null,
          );
        } else if (targetAlbumId != null && (sendPosition || discNeedsSync)) {
          savedTrack = savedTrack.copyWith(
            trackNumber: sendPosition ? parsedTrackNumber : null,
            discNumber: discNeedsSync ? parsedDiscNumber : null,
            clearDiscNumber: discNeedsSync && parsedDiscNumber == null,
          );
        }
      } else {
        await Future.delayed(minFeedbackDuration);
        if (shouldSyncArtists) {
          artistsUpdated = true;
          final persistedNames = _joinedArtistNames(draftArtistsSnapshot);
          savedTrack = savedTrack.copyWith(
            artistName: persistedNames,
            clearArtistName: persistedNames == null,
          );
          if (mounted && _track?.id == targetTrack.id) {
            _originalTrackArtists = draftArtistsSnapshot;
            _draftTrackArtists = List<TrackArtistCredit>.from(
              draftArtistsSnapshot,
            );
            _trackArtistsFromFallback = false;
          }
        }
      }

      final editedAlbumId = !albumChanged ? targetAlbumId : null;
      rpcPhaseComplete = true;

      if (mounted && _track?.id == targetTrack.id) {
        FocusScope.of(context).unfocus();
        if (_artistFocusNode.hasFocus) _artistFocusNode.unfocus();
        if (_albumFocusNode.hasFocus) _albumFocusNode.unfocus();
        if (_workFocusNode.hasFocus) _workFocusNode.unfocus();

        setState(() {
          _track = savedTrack;
          _validationErrors.clear();
          _saveErrorMessage = null;
          _isEditing = false;
        });
      }

      try {
        _notifyTrackUpdated(savedTrack, editedAlbumId);
      } catch (_) {}
      if (artistsUpdated) {
        try {
          _notifyTrackArtistsUpdated(affectedArtistIds);
        } catch (_) {}
      }
    } catch (e) {
      var partialArtistsSynced = false;
      if (e is PartialTrackUpdateException) {
        persistedTrack ??= e.persistedTrack;
        if (e.artistsSynced) {
          artistsUpdated = true;
          partialArtistsSynced = true;
        }
        partialFailureMessage ??=
            'Track metadata saved, but updating relations failed: ${e.cause}';
      }
      // If UpdateTrack succeeded before a subsequent RPC (SetTrackArtists or
      // Track_Album) failed, sync _track and notify parent callbacks so the
      // Inspector does not display stale pre-update fields, while staying in
      // edit mode so the user can retry the failed step.
      if (persistedTrack != null && !rpcPhaseComplete) {
        final syncedTrack = persistedTrack;
        if (mounted && _track?.id == targetTrack.id) {
          setState(() {
            _track = syncedTrack;
            if (partialArtistsSynced) {
              _originalTrackArtists = draftArtistsSnapshot;
              _draftTrackArtists = List<TrackArtistCredit>.from(
                draftArtistsSnapshot,
              );
              _trackArtistsFromFallback = false;
            }
            _saveErrorMessage = partialFailureMessage ?? e.toString();
          });
        }
        try {
          _notifyTrackUpdated(syncedTrack, partialEditedAlbumId);
        } catch (_) {}
        if (artistsUpdated) {
          try {
            _notifyTrackArtistsUpdated(affectedArtistIds);
          } catch (_) {}
        }
      } else if (mounted && _track?.id == targetTrack.id) {
        setState(() {
          _saveErrorMessage = e.toString();
        });
      }
    } finally {
      if (mounted && _track?.id == targetTrack.id) {
        final shouldReloadAfterSave = _catalogRevisionChangedWhileBusy;
        _catalogRevisionChangedWhileBusy = false;
        setState(() {
          _isSaving = false;
        });
        if (shouldReloadAfterSave) {
          _loadTrackArtists(resetDraft: !_isEditing);
        }
      }
    }
  }

  String get _currentActivePcmHash =>
      _track?.pcmHash ?? widget.initialAudio?.pcmHash ?? '';

  Future<void> _fetchDetails() async {
    final callId = ++_fetchDetailsCallId;
    final service = widget.musicService;
    final activePcmHash = _currentActivePcmHash;
    final explicitFileHash = widget.asset?.fileHash;

    if (service == null) {
      if (_selectedAudio != null && _audioVersions.isEmpty) {
        setState(() {
          _audioVersions = [_selectedAudio!];
        });
      }
      if (widget.asset?.isImage == true && _resolvedImageAsset == null) {
        setState(() {
          _resolvedImageAsset = ImageAsset(
            imageHash: widget.asset!.fileHash,
            fileHash: widget.asset!.fileHash,
            mimeType: widget.asset!.mimeType,
            fileSize: widget.asset!.fileSize,
          );
        });
      }
      if (_isLoading) {
        setState(() {
          _isLoading = false;
        });
      }
      return;
    }

    if (activePcmHash.isEmpty &&
        (explicitFileHash == null || explicitFileHash.isEmpty)) {
      if (_isLoading) {
        setState(() {
          _isLoading = false;
        });
      }
      return;
    }

    if (!_isLoading) {
      setState(() {
        _isLoading = true;
      });
    }

    try {
      List<Audio> versions = _audioVersions;
      Audio? resolvedAudio = _selectedAudio;
      SourceData? fetchedSource = _sourceData;
      Asset? fetchedAsset = _resolvedAsset;
      ImageAsset? fetchedImageAsset = _resolvedImageAsset;

      // Accelerated parallel pre-fetch: if explicit file hash is present upfront, fetch concurrently
      Future<Asset?>? explicitAssetFuture;
      Future<SourceData?>? explicitSourceFuture;
      Future<ImageAsset?>? explicitImageFuture;
      bool explicitSourceResolved = false;
      bool explicitSourceFailed = false;
      bool seedSourceResolved = fetchedSource != null;
      bool seedSourceFailed = false;

      if (explicitFileHash != null && explicitFileHash.isNotEmpty) {
        if (fetchedAsset == null) {
          explicitAssetFuture = service
              .getAsset(explicitFileHash)
              .catchError((_) => null);
        }
        if (fetchedSource == null) {
          explicitSourceFuture = service
              .getSourceData(explicitFileHash)
              .then<SourceData?>((val) {
                explicitSourceResolved = true;
                return val;
              })
              .catchError((Object e) {
                if (e is LyraBridgeException && e.code == 404) {
                  explicitSourceResolved = true;
                } else {
                  explicitSourceFailed = true;
                }
                return null;
              });
        }
        if (fetchedImageAsset == null &&
            (widget.asset?.isImage == true || fetchedAsset?.isImage == true)) {
          explicitImageFuture = service
              .getImageAsset(explicitFileHash)
              .catchError((_) => null);
        }
      }

      // Tier 3: Fetch Audio versions via Single-Level Star Topology
      if (activePcmHash.isNotEmpty) {
        final fetchedVersions = await service
            .getAudioVersions(activePcmHash)
            .catchError((_) => <Audio>[]);
        if (fetchedVersions.isEmpty) {
          final single = await service
              .getAudioDetails(activePcmHash)
              .catchError((_) => null);
          if (single != null) {
            versions = [single];
          } else {
            versions = [];
          }
        } else {
          versions = fetchedVersions;
        }

        // Set inspected audio version: default to currently active version
        if (versions.isNotEmpty) {
          resolvedAudio = versions.firstWhere(
            (a) => a.pcmHash == activePcmHash,
            orElse: () => versions.first,
          );
        } else {
          resolvedAudio ??= await service
              .getAudioDetails(activePcmHash)
              .catchError((_) => null);
        }

        // Fast state update: update _audioVersions as soon as versions resolve to eliminate sequential waiting
        if (mounted && callId == _fetchDetailsCallId) {
          setState(() {
            _audioVersions = versions.isNotEmpty
                ? versions
                : (resolvedAudio != null ? [resolvedAudio] : []);
            _selectedAudio = resolvedAudio;
          });
        }
      }

      // Resolve physical file hash deterministically (WAV-first) from selected or parent Audio
      String? fileHash = explicitFileHash;
      final preferredSelectedAsset = resolvedAudio != null
          ? selectPreferredAsset(
              resolvedAudio.assets,
              preferredFileHash: explicitFileHash,
            )
          : null;
      if (fileHash == null || fileHash.isEmpty) {
        if (preferredSelectedAsset != null) {
          fileHash = preferredSelectedAsset.fileHash;
        } else if (resolvedAudio?.parentHash.isNotEmpty == true) {
          try {
            final parentAudio = await service.getAudioDetails(
              resolvedAudio!.parentHash,
            );
            final preferredParentAsset = parentAudio != null
                ? selectPreferredAsset(parentAudio.assets)
                : null;
            if (preferredParentAsset != null) {
              fetchedAsset ??= preferredParentAsset;
              fileHash = preferredParentAsset.fileHash;
            }
          } catch (_) {}
        }
      }

      // Concurrently resolve downstream Asset, SourceData, and ImageAsset
      if (fileHash != null && fileHash.isNotEmpty) {
        if (fileHash == explicitFileHash) {
          if (explicitAssetFuture != null) {
            final a = await explicitAssetFuture;
            if (a != null) fetchedAsset = a;
          }
          if (explicitSourceFuture != null) {
            final s = await explicitSourceFuture;
            if (s != null) fetchedSource = s;
            if (explicitSourceResolved) seedSourceResolved = true;
            if (explicitSourceFailed) seedSourceFailed = true;
          }
          if (explicitImageFuture != null) {
            final img = await explicitImageFuture;
            if (img != null) fetchedImageAsset = img;
          }
        } else {
          final needAsset = fetchedAsset == null;
          final needSource = fetchedSource == null;
          final isImage =
              (fetchedAsset?.isImage == true) ||
              (widget.asset?.isImage == true);
          final needImage = isImage && fetchedImageAsset == null;

          final futures = <Future<void>>[];
          if (needAsset) {
            futures.add(
              service
                  .getAsset(fileHash)
                  .then((val) {
                    if (val != null) fetchedAsset = val;
                  })
                  .catchError((_) {}),
            );
          }
          if (needSource) {
            futures.add(
              service
                  .getSourceData(fileHash)
                  .then((val) {
                    fetchedSource = val;
                    seedSourceResolved = true;
                  })
                  .catchError((Object e) {
                    if (e is LyraBridgeException && e.code == 404) {
                      seedSourceResolved = true;
                    } else {
                      seedSourceFailed = true;
                    }
                  }),
            );
          }
          if (needImage) {
            futures.add(
              service
                  .getImageAsset(fileHash)
                  .then((val) {
                    if (val != null) fetchedImageAsset = val;
                  })
                  .catchError((_) {}),
            );
          }
          if (futures.isNotEmpty) {
            await Future.wait(futures);
          }
        }
      }

      if (fetchedImageAsset == null &&
          (fetchedAsset?.isImage == true || widget.asset?.isImage == true)) {
        final a = fetchedAsset ?? widget.asset!;
        fetchedImageAsset = ImageAsset(
          imageHash: a.fileHash,
          fileHash: a.fileHash,
          mimeType: a.mimeType,
          fileSize: a.fileSize,
        );
      }

      // Fallback preferred asset from audio.assets if service didn't return one
      fetchedAsset ??= preferredSelectedAsset;

      final sourceMap = await _fetchSourceDataForAssets(
        service,
        resolvedAudio?.assets ?? const [],
        seedHash: fileHash,
        seedSource: fetchedSource,
        seedResolved: seedSourceResolved,
        skipSeed: seedSourceFailed,
      );
      if (fetchedSource == null && fileHash != null) {
        fetchedSource = sourceMap[fileHash];
      }

      if (!mounted || callId != _fetchDetailsCallId) return;

      setState(() {
        _audioVersions = versions.isNotEmpty
            ? versions
            : (resolvedAudio != null ? [resolvedAudio] : []);
        _selectedAudio = resolvedAudio;
        _resolvedAsset = fetchedAsset;
        _resolvedImageAsset = fetchedImageAsset;
        _sourceData = fetchedSource;
        _sourceDataByAsset = sourceMap;
        _isAddingSourceData = false;
        _isLoading = false;
      });
      _loadWaveform();
    } catch (_) {
      if (!mounted || callId != _fetchDetailsCallId) return;
      setState(() {
        _isLoading = false;
      });
    }
  }

  Future<void> _selectVersion(Audio version) async {
    if (_selectedAudio?.pcmHash == version.pcmHash) return;

    final callId = ++_selectVersionCallId;
    ++_fetchDetailsCallId;
    final currentTrackId = _track?.id;

    setState(() {
      _selectedAudio = version;
      _waveform = null;
      _switchAudioErrorMessage = null;
      _isLoading = true;
    });
    _loadWaveform();

    final service = widget.musicService;
    String? fileHash;
    Asset? asset = selectPreferredAsset(version.assets);
    SourceData? sourceData;

    if (asset != null) {
      fileHash = asset.fileHash;
    } else if (version.parentHash.isNotEmpty && service != null) {
      try {
        final parentAudio = await service.getAudioDetails(version.parentHash);
        final preferredParent = parentAudio != null
            ? selectPreferredAsset(parentAudio.assets)
            : null;
        if (preferredParent != null) {
          asset = preferredParent;
          fileHash = asset.fileHash;
        }
      } catch (_) {}
    }

    bool seedSourceResolved = false;
    bool seedSourceFailed = false;
    if (service != null && fileHash != null && fileHash.isNotEmpty) {
      try {
        final results = await Future.wait([
          if (asset != null)
            Future.value(asset)
          else
            service.getAsset(fileHash).catchError((_) => null),
          service
              .getSourceData(fileHash)
              .then<SourceData?>((val) {
                seedSourceResolved = true;
                return val;
              })
              .catchError((Object e) {
                if (e is LyraBridgeException && e.code == 404) {
                  seedSourceResolved = true;
                } else {
                  seedSourceFailed = true;
                }
                return null;
              }),
        ]);
        if (results[0] != null) asset = results[0] as Asset;
        sourceData = results[1] as SourceData?;
      } catch (_) {}
    }

    final sourceMap = service != null
        ? await _fetchSourceDataForAssets(
            service,
            version.assets,
            seedHash: fileHash,
            seedSource: sourceData,
            seedResolved: seedSourceResolved,
            skipSeed: seedSourceFailed,
          )
        : const <String, SourceData?>{};
    if (sourceData == null && fileHash != null) {
      sourceData = sourceMap[fileHash];
    }

    if (!mounted ||
        callId != _selectVersionCallId ||
        _track?.id != currentTrackId) {
      return;
    }

    setState(() {
      _resolvedAsset = asset;
      _sourceData = sourceData;
      _sourceDataByAsset = sourceMap;
      _isAddingSourceData = false;
      _isLoading = false;
    });
  }

  Asset? _resolveInspectedAsset() {
    return _resolvedAsset ??
        widget.asset ??
        selectPreferredAsset(_selectedAudio?.assets ?? const <Asset>[]);
  }

  Future<Map<String, SourceData?>> _fetchSourceDataForAssets(
    MusicService service,
    List<Asset> assets, {
    String? seedHash,
    SourceData? seedSource,
    bool seedResolved = false,
    bool skipSeed = false,
  }) async {
    final map = <String, SourceData?>{};
    if (seedHash != null &&
        seedHash.isNotEmpty &&
        (seedResolved || seedSource != null)) {
      map[seedHash] = seedSource;
    }
    final pending = assets
        .map((a) => a.fileHash)
        .where(
          (h) =>
              h.isNotEmpty &&
              !map.containsKey(h) &&
              !(skipSeed && h == seedHash),
        )
        .toSet()
        .toList();
    if (pending.isNotEmpty) {
      await Future.wait(
        pending.map(
          (hash) => service
              .getSourceData(hash)
              .then((val) {
                map[hash] = val;
              })
              .catchError((Object e) {
                if (e is LyraBridgeException && e.code == 404) {
                  map[hash] = null;
                }
              }),
        ),
      );
    }
    return map;
  }

  Future<void> _selectAsset(Asset asset) async {
    if (_resolvedAsset?.fileHash == asset.fileHash) return;
    final hash = asset.fileHash;
    final isCached = _sourceDataByAsset.containsKey(hash);
    final cachedSource = _sourceDataByAsset[hash];
    setState(() {
      _resolvedAsset = asset;
      _sourceData = cachedSource;
      _isAddingSourceData = false;
    });
    final service = widget.musicService;
    if (service != null && !isCached && hash.isNotEmpty) {
      try {
        final fetched = await service.getSourceData(hash);
        if (!mounted || _resolvedAsset?.fileHash != hash) return;
        setState(() {
          _sourceData = fetched;
          _sourceDataByAsset = {..._sourceDataByAsset, hash: fetched};
        });
      } on LyraBridgeException catch (e) {
        if (e.code == 404 && mounted && _resolvedAsset?.fileHash == hash) {
          setState(() {
            _sourceData = null;
            _sourceDataByAsset = {..._sourceDataByAsset, hash: null};
          });
        }
      } catch (_) {
        // Leave transient failures uncached so re-selecting can retry.
      }
    }
  }

  Future<void> _handleCreateSourceData({
    required String fileHash,
    required String sourceType,
    required String originalPath,
    required String note,
  }) async {
    final service = widget.musicService;
    if (service == null || fileHash.isEmpty) return;

    if (kLyraSingleLineControlCharPattern.hasMatch(sourceType)) {
      throw Exception(
        'Source type cannot contain control characters or line breaks.',
      );
    }
    if (kLyraSingleLineControlCharPattern.hasMatch(originalPath)) {
      throw Exception(
        'Original path cannot contain control characters or line breaks.',
      );
    }

    final trimmedType = sourceType.trim();
    final trimmedPath = originalPath.trim();
    final trimmedNote = note.trim();

    final activeAsset = _resolveInspectedAsset();
    final baseline = _sourceDataByAsset.containsKey(fileHash)
        ? _sourceDataByAsset[fileHash]
        : (activeAsset?.fileHash == fileHash ? _sourceData : null);
    final isAmending = baseline != null;

    final diffs = <InspectorFieldDiff>[
      InspectorFieldDiff(
        label: 'Source Type',
        oldValue: baseline?.sourceType ?? '',
        newValue: trimmedType,
      ),
      InspectorFieldDiff(
        label: 'Original Path',
        oldValue: baseline?.originalPath ?? '',
        newValue: trimmedPath,
      ),
      InspectorFieldDiff(
        label: 'Source Note',
        oldValue: baseline?.note ?? '',
        newValue: trimmedNote,
      ),
    ].where((d) => d.isChanged).toList();

    if (diffs.isEmpty) {
      throw Exception(
        isAmending
            ? 'No changes to save.'
            : 'No changes to save. Enter a source type, path, or note.',
      );
    }

    final fetchCallId = _fetchDetailsCallId;
    final inspectedPcm = _selectedAudio?.pcmHash ?? _currentActivePcmHash;
    final scope = LyraDesignSystemScope.of(context);
    final shadTheme = ShadTheme.of(context);

    bool popped = false;
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      builder: (dialogCtx) => ShadTheme(
        data: shadTheme,
        child: LyraDesignSystemScope(
          factory: scope.factory,
          tokens: scope.tokens,
          performance: scope.performance,
          themeModeNotifier: scope.themeModeNotifier,
          child: InspectorMetadataDiffDialog(
            diffs: diffs,
            title: isAmending
                ? 'Confirm Provenance Amendment'
                : 'Confirm Source Record',
            description: isAmending
                ? 'Review the ${diffs.length} changed provenance ${diffs.length == 1 ? 'field' : 'fields'} before appending a new revision.'
                : 'Provenance records are stored as append-only immutable revisions. Review the ${diffs.length} ${diffs.length == 1 ? 'field' : 'fields'} below before saving.',
            confirmLabel: isAmending ? 'Append Revision' : 'Save Record',
            warningBanner: isAmending
                ? 'Saving appends a new immutable provenance revision that shadows the currently displayed record in source_data.get_by_asset. Earlier revisions remain retained in the database.'
                : null,
            onConfirm: () {
              if (popped) return;
              popped = true;
              Navigator.of(dialogCtx).pop(true);
            },
            onCancel: () {
              if (popped) return;
              popped = true;
              Navigator.of(dialogCtx).pop(false);
            },
          ),
        ),
      ),
    );

    if (confirmed != true ||
        !mounted ||
        fetchCallId != _fetchDetailsCallId ||
        (_selectedAudio?.pcmHash ?? _currentActivePcmHash) != inspectedPcm) {
      return;
    }

    final SourceData created;
    try {
      created = await service.createSourceData(
        SourceData(
          id: '',
          fileHash: fileHash,
          sourceType: trimmedType,
          originalPath: trimmedPath,
          createdAt: DateTime.now().toUtc(),
          note: trimmedNote,
        ),
      );
    } catch (e) {
      throw Exception(formatBridgeError(e));
    }

    if (!mounted ||
        fetchCallId != _fetchDetailsCallId ||
        (_selectedAudio?.pcmHash ?? _currentActivePcmHash) != inspectedPcm) {
      return;
    }

    setState(() {
      final updated = Map<String, SourceData?>.from(_sourceDataByAsset)
        ..remove(fileHash);
      updated[fileHash] = created;
      _sourceDataByAsset = updated;
      if (_resolveInspectedAsset()?.fileHash == fileHash) {
        _sourceData = created;
      }
      _isAddingSourceData = false;
    });
  }

  String get _familyRootPcmHash {
    for (final v in _audioVersions) {
      if (v.parentHash.isEmpty || v.parentHash == v.pcmHash) {
        return v.pcmHash;
      }
    }
    return _selectedAudio?.pcmHash ?? _currentActivePcmHash;
  }

  String _formatShortPcmHash(String hash) {
    final trimmed = hash.trim();
    if (trimmed.length <= 16) return trimmed;
    return '${trimmed.substring(0, 8)}…${trimmed.substring(trimmed.length - 6)}';
  }

  Future<void> _openCompareVersionsDialog() async {
    final service = widget.musicService;
    if (service == null || _audioVersions.length <= 1) return;
    final scope = LyraDesignSystemScope.of(context);
    final shadTheme = ShadTheme.of(context);
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => ShadTheme(
        data: shadTheme,
        child: LyraDesignSystemScope(
          factory: scope.factory,
          tokens: scope.tokens,
          performance: scope.performance,
          themeModeNotifier: scope.themeModeNotifier,
          child: AudioVersionCompareDialog(
            musicService: service,
            trackId: _track?.id,
            versions: List<Audio>.unmodifiable(_audioVersions),
            activePcmHash: _currentActivePcmHash,
            onSelectActive: _track == null
                ? null
                : (audio) async {
                    if (!mounted) return;
                    final previousAudio = _selectedAudio;
                    setState(() => _selectedAudio = audio);
                    try {
                      await _switchActiveToAudio(audio, rethrowOnError: true);
                    } catch (_) {
                      if (mounted) {
                        setState(() => _selectedAudio = previousAudio);
                      }
                      rethrow;
                    }
                  },
          ),
        ),
      ),
    );
  }

  Future<void> _openLinkVersionDialog() async {
    final service = widget.musicService;
    final rootHash = _familyRootPcmHash.trim();
    if (service == null || rootHash.isEmpty) return;
    final scope = LyraDesignSystemScope.of(context);
    final shadTheme = ShadTheme.of(context);
    final familyHashes = _audioVersions
        .map((v) => v.pcmHash.trim())
        .where((h) => h.isNotEmpty)
        .toSet();
    familyHashes.add(rootHash);
    final snapshotPcms = _collectCurrentFamilyPcms(
      extraPcmHashes: familyHashes,
    );
    final snapshotPcm = (_selectedAudio?.pcmHash ?? _track?.pcmHash)?.trim();
    bool changed = false;
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (_) => ShadTheme(
        data: shadTheme,
        child: LyraDesignSystemScope(
          factory: scope.factory,
          tokens: scope.tokens,
          performance: scope.performance,
          themeModeNotifier: scope.themeModeNotifier,
          child: AudioFamilyLinkDialog(
            musicService: service,
            familyRootPcmHash: rootHash,
            familyPcmHashes: familyHashes,
            onChanged: () => changed = true,
          ),
        ),
      ),
    );
    if (result != true && !changed) return;
    _notifyAudioFamilyChanged(
      snapshottedPcms: snapshotPcms,
      fallbackPcm: snapshotPcm,
    );
    if (!mounted) return;
    await _fetchDetails();
  }

  Future<void> _handlePromoteToMaster(Audio version) async {
    final service = widget.musicService;
    if (service == null || _isMutatingFamily) return;
    final trackId = _track?.id;
    final seq = ++_familyMutationSeq;
    final scope = LyraDesignSystemScope.of(context);
    final shadTheme = ShadTheme.of(context);
    final tokens = scope.tokens;
    final label = _formatVersionLabel(version);
    final oldRootShort = _formatShortPcmHash(_familyRootPcmHash);
    final newRootShort = _formatShortPcmHash(version.pcmHash);
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => ShadTheme(
        data: shadTheme,
        child: LyraDesignSystemScope(
          factory: scope.factory,
          tokens: scope.tokens,
          performance: scope.performance,
          themeModeNotifier: scope.themeModeNotifier,
          child: LyraDialog(
            key: const Key('promote_master_confirm_dialog'),
            constraints: const BoxConstraints(maxWidth: 460.0),
            title: Text('Promote to Master?', style: LyraTypography.h4(tokens)),
            description: Text(
              'Make $label the root master and re-parent the remaining versions in this audio family.',
              style: LyraTypography.muted(tokens),
            ),
            actions: [
              wrapInspectorDialogActions(ctx, [
                LyraButton.outline(
                  size: LyraButtonSize.sm,
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: const Text('Cancel'),
                ),
                LyraButton.primary(
                  key: const Key('promote_master_confirm_button'),
                  size: LyraButtonSize.sm,
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: const Text('Promote to Master'),
                ),
              ], dialogMaxWidth: 460.0),
            ],
            child: Container(
              padding: const EdgeInsets.all(LyraSpacing.sm),
              decoration: BoxDecoration(
                color: tokens.secondary,
                borderRadius: LyraRadius.smRadius,
                border: Border.all(color: tokens.border),
              ),
              child: Text(
                '$oldRootShort → $newRootShort',
                key: const Key('promote_master_root_diff'),
                style: LyraTypography.mono(
                  tokens,
                  fontSize: 12.0,
                ).copyWith(color: tokens.text),
              ),
            ),
          ),
        ),
      ),
    );
    if (confirmed != true ||
        !mounted ||
        seq != _familyMutationSeq ||
        _track?.id != trackId) {
      return;
    }
    setState(() {
      _isMutatingFamily = true;
      _switchAudioErrorMessage = null;
    });
    final snapshotPcms = _collectCurrentFamilyPcms(
      extraPcmHashes: [version.pcmHash],
    );
    final snapshotPcm = (_selectedAudio?.pcmHash ?? _track?.pcmHash)?.trim();
    try {
      await service.setFamilyRoot(version.pcmHash);
      _notifyAudioFamilyChanged(
        snapshottedPcms: snapshotPcms,
        fallbackPcm: snapshotPcm,
      );
      if (!mounted) return;
      if (seq != _familyMutationSeq || _track?.id != trackId) return;
      LyraToaster.maybeOf(context)?.show(
        LyraToast(
          title: 'Master version updated',
          message: 'Promoted selected stream to family root.',
        ),
      );
      await _fetchDetails();
    } catch (e) {
      if (!mounted || seq != _familyMutationSeq || _track?.id != trackId) {
        return;
      }
      setState(() {
        _switchAudioErrorMessage =
            'Failed to promote version: ${formatBridgeError(e)}';
      });
    } finally {
      if (mounted && seq == _familyMutationSeq && _track?.id == trackId) {
        setState(() => _isMutatingFamily = false);
      }
    }
  }

  Future<void> _handleDetachFromFamily(Audio version) async {
    final service = widget.musicService;
    if (service == null || _isMutatingFamily) return;
    final trackId = _track?.id;
    final seq = ++_familyMutationSeq;
    final scope = LyraDesignSystemScope.of(context);
    final shadTheme = ShadTheme.of(context);
    final tokens = scope.tokens;
    final label = _formatVersionLabel(version);
    final pcmHash = version.pcmHash.trim();
    final isActiveVersion =
        pcmHash.isNotEmpty && pcmHash == _currentActivePcmHash.trim();
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => ShadTheme(
        data: shadTheme,
        child: LyraDesignSystemScope(
          factory: scope.factory,
          tokens: scope.tokens,
          performance: scope.performance,
          themeModeNotifier: scope.themeModeNotifier,
          child: LyraDialog(
            key: const Key('detach_version_confirm_dialog'),
            constraints: const BoxConstraints(maxWidth: 460.0),
            title: Text(
              'Detach from Family?',
              style: LyraTypography.h4(tokens),
            ),
            description: Text(
              'Detach $label into a standalone root audio stream.',
              style: LyraTypography.muted(tokens),
            ),
            actions: [
              wrapInspectorDialogActions(ctx, [
                LyraButton.outline(
                  size: LyraButtonSize.sm,
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: const Text('Cancel'),
                ),
                LyraButton.primary(
                  key: const Key('detach_version_confirm_button'),
                  size: LyraButtonSize.sm,
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: const Text('Detach'),
                ),
              ], dialogMaxWidth: 460.0),
            ],
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: LyraSpacing.sm,
                    vertical: LyraSpacing.xs,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.secondary,
                    borderRadius: LyraRadius.smRadius,
                    border: Border.all(color: tokens.border),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _formatShortPcmHash(pcmHash),
                          key: const Key('detach_version_pcm_hash_text'),
                          style: LyraTypography.mono(
                            tokens,
                            fontSize: 12.0,
                          ).copyWith(color: tokens.text),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: LyraSpacing.xs),
                      LyraCopyButton.icon(
                        text: pcmHash,
                        tooltip: 'Copy full PCM hash',
                      ),
                    ],
                  ),
                ),
                if (isActiveVersion) ...[
                  const SizedBox(height: LyraSpacing.sm),
                  Container(
                    key: const Key('detach_active_version_warning'),
                    padding: const EdgeInsets.all(LyraSpacing.sm),
                    decoration: BoxDecoration(
                      color: tokens.warning.withValues(alpha: 0.12),
                      borderRadius: LyraRadius.smRadius,
                      border: Border.all(
                        color: tokens.warning.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Text(
                      'This stream is currently this track\'s active version. '
                      'It will stay pointed at the detached stream, so the former '
                      'master and sibling versions will no longer appear under this '
                      'track. While a track still points at the detached stream, it '
                      'cannot be re-linked directly under the former master without '
                      'first switching the track back or removing the reference.',
                      style: LyraTypography.small(
                        tokens,
                      ).copyWith(color: tokens.warning),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    if (confirmed != true ||
        !mounted ||
        seq != _familyMutationSeq ||
        _track?.id != trackId) {
      return;
    }
    setState(() {
      _isMutatingFamily = true;
      _switchAudioErrorMessage = null;
    });
    final snapshotPcms = _collectCurrentFamilyPcms(
      extraPcmHashes: [version.pcmHash],
    );
    final snapshotPcm = (_selectedAudio?.pcmHash ?? _track?.pcmHash)?.trim();
    try {
      await service.updateAudioParent(version.pcmHash, '');
      _notifyAudioFamilyChanged(
        snapshottedPcms: snapshotPcms,
        fallbackPcm: snapshotPcm,
      );
      if (!mounted) return;
      if (seq != _familyMutationSeq || _track?.id != trackId) return;
      LyraToaster.maybeOf(context)?.show(
        LyraToast(
          title: 'Version detached',
          message: 'Stream is now a standalone root audio.',
        ),
      );
      await _fetchDetails();
    } catch (e) {
      if (!mounted || seq != _familyMutationSeq || _track?.id != trackId) {
        return;
      }
      setState(() {
        _switchAudioErrorMessage =
            'Failed to detach version: ${formatBridgeError(e)}';
      });
    } finally {
      if (mounted && seq == _familyMutationSeq && _track?.id == trackId) {
        setState(() => _isMutatingFamily = false);
      }
    }
  }

  Future<void> _handleDeleteAudioVersion(Audio version) async {
    final service = widget.musicService;
    if (service == null || _isMutatingFamily) return;
    final trackId = _track?.id;
    final seq = ++_familyMutationSeq;
    final scope = LyraDesignSystemScope.of(context);
    final shadTheme = ShadTheme.of(context);
    final label = _formatVersionLabel(version);
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => ShadTheme(
        data: shadTheme,
        child: LyraDesignSystemScope(
          factory: scope.factory,
          tokens: scope.tokens,
          performance: scope.performance,
          themeModeNotifier: scope.themeModeNotifier,
          child: EntityDeleteConfirmDialog(
            kind: EntityDeleteKind.audio,
            entityName: label,
          ),
        ),
      ),
    );
    if (confirmed != true ||
        !mounted ||
        seq != _familyMutationSeq ||
        _track?.id != trackId) {
      return;
    }
    setState(() {
      _isMutatingFamily = true;
      _switchAudioErrorMessage = null;
    });
    final snapshotPcms = _collectCurrentFamilyPcms(
      extraPcmHashes: [version.pcmHash],
    );
    final snapshotPcm = (_selectedAudio?.pcmHash ?? _track?.pcmHash)?.trim();
    try {
      await service.deleteAudio(version.pcmHash);
      _notifyAudioFamilyChanged(
        snapshottedPcms: snapshotPcms,
        fallbackPcm: snapshotPcm,
      );
      if (!mounted) return;
      if (seq != _familyMutationSeq || _track?.id != trackId) return;
      if (_selectedAudio?.pcmHash == version.pcmHash) {
        _selectedAudio = null;
      }
      LyraToaster.maybeOf(context)?.show(
        LyraToast(
          title: 'Audio version deleted',
          message: 'Removed stream metadata for $label.',
        ),
      );
      await _fetchDetails();
    } catch (e) {
      if (!mounted || seq != _familyMutationSeq || _track?.id != trackId) {
        return;
      }
      setState(() {
        _switchAudioErrorMessage =
            'Failed to delete audio version: ${formatBridgeError(e)}';
      });
    } finally {
      if (mounted && seq == _familyMutationSeq && _track?.id == trackId) {
        setState(() => _isMutatingFamily = false);
      }
    }
  }

  Future<void> _handleDeleteAsset(Asset asset) async {
    final service = widget.musicService;
    if (service == null || _isMutatingFamily) return;
    final trackId = _track?.id;
    final seq = ++_familyMutationSeq;
    final scope = LyraDesignSystemScope.of(context);
    final shadTheme = ShadTheme.of(context);
    final shortHash = asset.fileHash.length > 12
        ? asset.fileHash.substring(0, 12)
        : asset.fileHash;
    final label = asset.mimeType.isNotEmpty
        ? '${asset.mimeType} ($shortHash)'
        : shortHash;
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => ShadTheme(
        data: shadTheme,
        child: LyraDesignSystemScope(
          factory: scope.factory,
          tokens: scope.tokens,
          performance: scope.performance,
          themeModeNotifier: scope.themeModeNotifier,
          child: EntityDeleteConfirmDialog(
            kind: EntityDeleteKind.asset,
            entityName: label,
          ),
        ),
      ),
    );
    if (confirmed != true ||
        !mounted ||
        seq != _familyMutationSeq ||
        _track?.id != trackId) {
      return;
    }
    setState(() {
      _isMutatingFamily = true;
      _switchAudioErrorMessage = null;
    });
    final snapshotPcms = _collectCurrentFamilyPcms();
    final snapshotPcm = (_selectedAudio?.pcmHash ?? _track?.pcmHash)?.trim();
    try {
      await service.deleteAsset(asset.fileHash);
      widget.onAssetDeleted?.call(asset.fileHash);
      _notifyAudioFamilyChanged(
        snapshottedPcms: snapshotPcms,
        fallbackPcm: snapshotPcm,
      );
      if (!mounted) return;
      if (seq != _familyMutationSeq || _track?.id != trackId) return;
      if (_resolvedAsset?.fileHash == asset.fileHash) {
        _resolvedAsset = null;
      }
      LyraToaster.maybeOf(context)?.show(
        LyraToast(
          title: 'Asset record deleted',
          message: 'Removed container $label from audio stream.',
        ),
      );
      await _fetchDetails();
    } catch (e) {
      if (!mounted || seq != _familyMutationSeq || _track?.id != trackId) {
        return;
      }
      LyraToaster.maybeOf(context)?.show(
        LyraToast(
          title: 'Could not delete asset',
          message: formatBridgeError(e),
          variant: LyraToastVariant.destructive,
        ),
      );
    } finally {
      if (mounted && seq == _familyMutationSeq && _track?.id == trackId) {
        setState(() => _isMutatingFamily = false);
      }
    }
  }

  Set<String> _collectCurrentFamilyPcms({
    Iterable<String> extraPcmHashes = const [],
  }) {
    final pcm = (_selectedAudio?.pcmHash ?? _track?.pcmHash)?.trim();
    return <String>{
      for (final v in _audioVersions)
        if (v.pcmHash.trim().isNotEmpty) v.pcmHash.trim(),
      if (pcm != null && pcm.isNotEmpty) pcm,
      if (_track != null && _track!.pcmHash.trim().isNotEmpty)
        _track!.pcmHash.trim(),
      for (final h in extraPcmHashes)
        if (h.trim().isNotEmpty) h.trim(),
    };
  }

  void _notifyAudioFamilyChanged({
    Set<String>? snapshottedPcms,
    String? fallbackPcm,
    Iterable<String> extraPcmHashes = const [],
  }) {
    widget.onAudioFamilyChanged?.call();
    final pcm = (fallbackPcm ?? _selectedAudio?.pcmHash ?? _track?.pcmHash)
        ?.trim();
    widget.onAudioFamilyPcmChanged?.call(
      pcm != null && pcm.isNotEmpty ? pcm : null,
    );
    final affectedPcms = snapshottedPcms != null
        ? <String>{
            ...snapshottedPcms,
            for (final h in extraPcmHashes)
              if (h.trim().isNotEmpty) h.trim(),
          }
        : _collectCurrentFamilyPcms(extraPcmHashes: extraPcmHashes);
    widget.onAudioFamilyPcmsChanged?.call(affectedPcms);
  }

  Future<void> _handleSetActiveAudio() async {
    if (_selectedAudio == null) return;
    await _switchActiveToAudio(_selectedAudio!);
  }

  Future<void> _switchActiveToAudio(
    Audio chosenAudio, {
    bool rethrowOnError = false,
  }) async {
    if (_isSwitchingActive) {
      if (rethrowOnError) {
        throw StateError('An audio version switch is already in progress.');
      }
      return;
    }
    if (_track == null) return;
    if (chosenAudio.assets.isEmpty) {
      const msg = 'No physical audio file available';
      if (rethrowOnError) {
        throw StateError(msg);
      }
      setState(() {
        _switchAudioErrorMessage = msg;
      });
      return;
    }
    final trackId = _track!.id;
    final newPcmHash = chosenAudio.pcmHash;

    setState(() {
      _isSwitchingActive = true;
      _switchAudioErrorMessage = null;
    });

    try {
      await widget.musicService?.switchTrackAudio(trackId, newPcmHash);
      if (!mounted || _track?.id != trackId) return;
      widget.onActiveAudioChanged?.call(newPcmHash);
      widget.onActiveAudioSelected?.call(chosenAudio);

      final pcmChanged = _track!.pcmHash.trim() != newPcmHash.trim();
      final selectionChanged =
          _selectedAudio?.pcmHash.trim() != newPcmHash.trim();
      final hasBitDepth = chosenAudio.bitDepth > 0;
      final hasSampleRate = chosenAudio.sampleRate > 0;
      final hasDuration = chosenAudio.durationMs > 0;
      final derivedFormat = deriveAudioShortFormat(chosenAudio);
      setState(() {
        _track = _track!.copyWith(
          pcmHash: newPcmHash,
          bitDepth: hasBitDepth ? chosenAudio.bitDepth : null,
          clearBitDepth: pcmChanged && !hasBitDepth,
          sampleRate: hasSampleRate ? chosenAudio.sampleRate : null,
          clearSampleRate: pcmChanged && !hasSampleRate,
          durationMs: hasDuration ? chosenAudio.durationMs.round() : null,
          clearDurationMs: pcmChanged && !hasDuration,
          format: derivedFormat,
          clearFormat: pcmChanged && derivedFormat == null,
        );
        if (pcmChanged || selectionChanged) {
          _selectedAudio = chosenAudio;
          _waveform = null;
        }
      });
      if (pcmChanged || selectionChanged) {
        _loadWaveform();
      }
    } catch (e) {
      if (mounted && _track?.id == trackId) {
        final detail = formatBridgeError(e);
        final errorText = 'Failed to switch active audio: $detail';
        setState(() {
          _switchAudioErrorMessage = errorText;
        });
        LyraToaster.maybeOf(context)?.show(
          LyraToast(
            title: 'Failed to switch active audio',
            message: detail,
            variant: LyraToastVariant.destructive,
          ),
        );
      }
      if (rethrowOnError) rethrow;
    } finally {
      if (mounted && _track?.id == trackId) {
        setState(() {
          _isSwitchingActive = false;
        });
      }
    }
  }

  String _formatVersionLabel(Audio v) {
    return formatInspectorVersionLabel(
      v,
      preferredFileHash: _selectedAudio?.pcmHash == v.pcmHash
          ? _resolvedAsset?.fileHash
          : null,
      fallbackTrackFormat: _track?.format,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;

    if (_track == null && widget.asset == null && _selectedAudio == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(LyraSpacing.xl),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(LucideIcons.fileSearch, size: 48.0, color: tokens.textMuted),
              const SizedBox(height: LyraSpacing.md),
              Text('No Entity Selected', style: LyraTypography.h3(tokens)),
              const SizedBox(height: LyraSpacing.xs),
              Text(
                'Select a track or CAS storage object to inspect acoustic specifications and digital notarization records.',
                style: LyraTypography.muted(tokens),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    final hasEntitySummary =
        _track != null || (_resolvedAsset ?? widget.asset) != null;

    final effectiveAsset = _resolvedAsset ?? widget.asset;
    final isImageAsset = _track == null && (effectiveAsset?.isImage == true);

    if (isImageAsset) {
      return SingleChildScrollView(
        padding: widget.padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Image Preview Surface (Hero Artwork & Lightbox Expand)
            InspectorImagePreviewSurface(
              asset: effectiveAsset!,
              imageAsset: _resolvedImageAsset,
              tokens: tokens,
            ),
            InspectorSectionDivider(tokens: tokens),

            // Image Specifications (Tier 3 Image Metadata)
            InspectorImageSpecsSection(
              imageAsset: _resolvedImageAsset,
              tokens: tokens,
            ),
            InspectorSectionDivider(tokens: tokens),

            // Section 2: File Storage (CAS Asset Reference - Tier 4)
            InspectorCasAssetSection(
              selectedAudio: _selectedAudio,
              resolvedAsset: _resolvedAsset,
              fallbackAsset: widget.asset,
              onSelectAsset: _selectAsset,
              onDeleteAsset: widget.musicService != null
                  ? _handleDeleteAsset
                  : null,
              tokens: tokens,
            ),
            if (_switchAudioErrorMessage != null) ...[
              const SizedBox(height: LyraSpacing.xs),
              Container(
                key: const Key('inspector_family_error_banner'),
                padding: const EdgeInsets.symmetric(
                  horizontal: LyraSpacing.sm,
                  vertical: LyraSpacing.xs + 2.0,
                ),
                decoration: BoxDecoration(
                  color: tokens.destructive.withValues(alpha: 0.1),
                  borderRadius: LyraRadius.smRadius,
                  border: Border.all(
                    color: tokens.destructive.withValues(alpha: 0.3),
                  ),
                ),
                child: Text(
                  _switchAudioErrorMessage!,
                  style: LyraTypography.small(
                    tokens,
                  ).copyWith(color: tokens.destructive, fontSize: 11.0),
                ),
              ),
            ],
            InspectorSectionDivider(tokens: tokens),

            // Section 3: Source Information (SourceData - Tier 4)
            InspectorProvenanceSection(
              sourceData: _sourceData,
              inspectedAsset: _resolveInspectedAsset(),
              canWrite: widget.musicService != null,
              isAddingSourceData: _isAddingSourceData,
              onStartAddingSourceData: () =>
                  setState(() => _isAddingSourceData = true),
              onCancelAddingSourceData: () =>
                  setState(() => _isAddingSourceData = false),
              onSubmitSourceData: _handleCreateSourceData,
              tokens: tokens,
            ),

            const SizedBox(height: LyraSpacing.lg),
          ],
        ),
      );
    }

    final showAudioVersions =
        _audioVersions.isNotEmpty || _switchAudioErrorMessage != null;
    final hasAudioEntity =
        (_track != null && _track!.pcmHash.isNotEmpty) ||
        _currentActivePcmHash.isNotEmpty;
    final showAudioVersionsSkeleton =
        hasAudioEntity && !isImageAsset && _audioVersions.isEmpty && _isLoading;

    return SingleChildScrollView(
      padding: widget.padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Entity Overview (Track / Asset Summary) or Edit Form with smooth geometric & opacity transition
          if ((_isEditing && _track != null) || hasEntitySummary) ...[
            SizedBox(
              width: double.infinity,
              child: AnimatedSize(
                key: const Key('inspector_edit_mode_animated_size'),
                duration: LyraAnimation.normal,
                curve: Curves.easeInOutCubic,
                alignment: Alignment.topCenter,
                clipBehavior: Clip.hardEdge,
                child: AnimatedSwitcher(
                  key: const Key('inspector_edit_mode_animated_switcher'),
                  duration: LyraAnimation.normal,
                  switchInCurve: Curves.easeInOutCubic,
                  switchOutCurve: Curves.easeInOutCubic,
                  layoutBuilder:
                      (Widget? currentChild, List<Widget> previousChildren) {
                        return Stack(
                          alignment: Alignment.topCenter,
                          clipBehavior: Clip.none,
                          children: <Widget>[
                            ...previousChildren.map(
                              (w) => Positioned(
                                top: 0,
                                left: 0,
                                right: 0,
                                child: IgnorePointer(child: w),
                              ),
                            ),
                            currentChild ?? const SizedBox.shrink(),
                          ],
                        );
                      },
                  transitionBuilder:
                      (Widget child, Animation<double> animation) {
                        return FadeTransition(
                          opacity: animation,
                          child: SlideTransition(
                            position: Tween<Offset>(
                              begin: const Offset(0.0, 0.02),
                              end: Offset.zero,
                            ).animate(animation),
                            child: child,
                          ),
                        );
                      },
                  child: (_isEditing && _track != null)
                      ? KeyedSubtree(
                          key: const ValueKey<String>(
                            'inspector_edit_metadata_form',
                          ),
                          child: FocusScope(
                            canRequestFocus: !_isSaving && !_isConfirming,
                            child: AbsorbPointer(
                              absorbing: _isSaving || _isConfirming,
                              child: _buildEditMetadataForm(tokens),
                            ),
                          ),
                        )
                      : KeyedSubtree(
                          key: const ValueKey<String>(
                            'inspector_entity_summary_section',
                          ),
                          child: _buildEntitySummarySection(tokens),
                        ),
                ),
              ),
            ),
            InspectorSectionDivider(tokens: tokens),
          ],

          if (_track != null && widget.musicService != null) ...[
            InspectorTrackTagsSection(
              tags: _trackTags,
              onManageTags: _openManageTagsDialog,
              onManageTexts: widget.onManageTexts,
              tokens: tokens,
            ),
            InspectorSectionDivider(tokens: tokens),
          ],

          // Audio Version Selector (Star Topology) with loading stability & smooth geometric transition
          AnimatedSize(
            key: const Key('audio_versions_animated_size'),
            duration: LyraAnimation.fast,
            curve: Curves.easeInOutCubic,
            alignment: Alignment.topCenter,
            child: showAudioVersions
                ? Column(
                    key: const Key('audio_versions_column'),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildAudioVersionSection(tokens),
                      InspectorSectionDivider(tokens: tokens),
                    ],
                  )
                : showAudioVersionsSkeleton
                ? Column(
                    key: const Key('audio_versions_skeleton_column'),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildAudioVersionSkeleton(tokens),
                      InspectorSectionDivider(tokens: tokens),
                    ],
                  )
                : const SizedBox.shrink(),
          ),

          // Section 1: Audio Specifications (Audio - Tier 3)
          InspectorAcousticSpecsSection(
            selectedAudio: _selectedAudio,
            track: _track,
            isLoading: _isLoading,
            waveform: _waveform,
            playbackController: widget.playbackController,
            preferencesService: widget.preferencesService,
            tokens: tokens,
          ),

          InspectorSectionDivider(tokens: tokens),

          // Section 2: File Storage (CAS Asset Reference - Tier 4)
          InspectorCasAssetSection(
            selectedAudio: _selectedAudio,
            resolvedAsset: _resolvedAsset,
            fallbackAsset: widget.asset,
            onSelectAsset: _selectAsset,
            onDeleteAsset: widget.musicService != null
                ? _handleDeleteAsset
                : null,
            tokens: tokens,
          ),

          InspectorSectionDivider(tokens: tokens),

          // Section 3: Source Information (SourceData - Tier 4)
          InspectorProvenanceSection(
            sourceData: _sourceData,
            inspectedAsset: _resolveInspectedAsset(),
            canWrite: widget.musicService != null,
            isAddingSourceData: _isAddingSourceData,
            onStartAddingSourceData: () =>
                setState(() => _isAddingSourceData = true),
            onCancelAddingSourceData: () =>
                setState(() => _isAddingSourceData = false),
            onSubmitSourceData: _handleCreateSourceData,
            tokens: tokens,
          ),

          if (_track != null && widget.onDeleteTrack != null) ...[
            InspectorSectionDivider(tokens: tokens),
            Align(
              alignment: Alignment.centerLeft,
              child: LyraButton.outline(
                key: const Key('inspector_delete_track_button'),
                size: LyraButtonSize.sm,
                onPressed: widget.onDeleteTrack,
                leading: Icon(
                  LucideIcons.trash2,
                  size: 13.5,
                  color: tokens.destructive,
                ),
                child: Text(
                  'Delete Track',
                  style: LyraTypography.small(
                    tokens,
                  ).copyWith(color: tokens.destructive),
                ),
              ),
            ),
          ],

          const SizedBox(height: LyraSpacing.lg),
        ],
      ),
    );
  }

  Widget _buildEditMetadataForm(LyraThemeTokens tokens) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InspectorSectionHeader(
          icon: LucideIcons.tag,
          title: 'Edit Metadata',
          tokens: tokens,
        ),
        if (_saveErrorMessage != null) ...[
          const SizedBox(height: LyraSpacing.xs),
          Container(
            key: const Key('inspector_save_error_banner'),
            padding: const EdgeInsets.symmetric(
              horizontal: LyraSpacing.sm,
              vertical: LyraSpacing.xs + 2.0,
            ),
            decoration: BoxDecoration(
              color: tokens.destructive.withValues(alpha: 0.1),
              borderRadius: LyraRadius.smRadius,
              border: Border.all(
                color: tokens.destructive.withValues(alpha: 0.3),
                width: 1.0,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  LucideIcons.alertCircle,
                  size: 15.0,
                  color: tokens.destructive,
                ),
                const SizedBox(width: LyraSpacing.xs),
                Expanded(
                  child: Text(
                    _saveErrorMessage!,
                    style: LyraTypography.small(tokens).copyWith(
                      color: tokens.destructive,
                      fontWeight: FontWeight.w500,
                      fontSize: 11.0,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: LyraSpacing.xs),
        Text(
          'TITLE',
          style: LyraTypography.small(tokens).copyWith(
            fontWeight: FontWeight.bold,
            color: tokens.textMuted,
            fontSize: 11.0,
          ),
        ),
        const SizedBox(height: 4.0),
        Container(
          decoration: _validationErrors.containsKey('title')
              ? BoxDecoration(
                  borderRadius: LyraRadius.smRadius,
                  border: Border.all(color: tokens.destructive, width: 1.5),
                )
              : null,
          child: LyraInput(
            key: const Key('inspector_edit_title_input'),
            controller: _titleController,
            placeholder: 'Track Title',
            onChanged: (_) => _clearFieldError('title'),
          ),
        ),
        if (_validationErrors.containsKey('title')) ...[
          const SizedBox(height: 4.0),
          Text(
            _validationErrors['title']!,
            key: const Key('inspector_edit_title_error'),
            style: LyraTypography.small(tokens).copyWith(
              color: tokens.destructive,
              fontSize: 11.0,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
        const SizedBox(height: LyraSpacing.sm),
        Text(
          'ARTISTS',
          style: LyraTypography.small(tokens).copyWith(
            fontWeight: FontWeight.bold,
            color: tokens.textMuted,
            fontSize: 11.0,
          ),
        ),
        const SizedBox(height: 4.0),
        InspectorMultiArtistEditor(
          artists: _draftTrackArtists,
          availableArtists: _availableArtistEntities,
          availableAliases: _availableArtistAliases,
          inputController: _artistController,
          inputFocusNode: _artistFocusNode,
          tokens: tokens,
          isLoading: _isLoadingTrackArtists,
          enabled: !_isSaving && !_isConfirming,
          onChanged: (updated) {
            setState(() {
              _validationErrors.remove('artists');
              _draftTrackArtists = updated;
            });
          },
        ),
        if (_validationErrors.containsKey('artists')) ...[
          const SizedBox(height: 4.0),
          Text(
            _validationErrors['artists']!,
            key: const Key('inspector_edit_artists_error'),
            style: LyraTypography.small(tokens).copyWith(
              color: tokens.destructive,
              fontSize: 11.0,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
        const SizedBox(height: LyraSpacing.sm),
        Text(
          'ALBUM',
          style: LyraTypography.small(tokens).copyWith(
            fontWeight: FontWeight.bold,
            color: tokens.textMuted,
            fontSize: 11.0,
          ),
        ),
        const SizedBox(height: 4.0),
        InspectorMetadataAutocompleteField(
          inputKey: const Key('inspector_edit_album_input'),
          controller: _albumController,
          focusNode: _albumFocusNode,
          placeholder: 'Album',
          suggestions: _availableAlbums,
          itemIcon: LucideIcons.disc,
          tokens: tokens,
        ),
        if (_track != null) ...[
          const SizedBox(height: LyraSpacing.sm),
          Text(
            'WORK',
            style: LyraTypography.small(tokens).copyWith(
              fontWeight: FontWeight.bold,
              color: tokens.textMuted,
              fontSize: 11.0,
            ),
          ),
          const SizedBox(height: 4.0),
          InspectorMetadataAutocompleteField(
            inputKey: const Key('inspector_edit_work_input'),
            controller: _workController,
            focusNode: _workFocusNode,
            placeholder: 'Work',
            suggestions: _availableWorkTitles,
            itemIcon: LucideIcons.bookOpen,
            tokens: tokens,
          ),
        ],
        const SizedBox(height: LyraSpacing.sm),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'YEAR',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: LyraTypography.small(tokens).copyWith(
                      fontWeight: FontWeight.bold,
                      color: tokens.textMuted,
                      fontSize: 11.0,
                    ),
                  ),
                  const SizedBox(height: 4.0),
                  Container(
                    decoration: _validationErrors.containsKey('year')
                        ? BoxDecoration(
                            borderRadius: LyraRadius.smRadius,
                            border: Border.all(
                              color: tokens.destructive,
                              width: 1.5,
                            ),
                          )
                        : null,
                    child: LyraInput(
                      key: const Key('inspector_edit_year_input'),
                      controller: _yearController,
                      placeholder: 'Year',
                      onChanged: (_) => _clearFieldError('year'),
                    ),
                  ),
                  if (_validationErrors.containsKey('year')) ...[
                    const SizedBox(height: 4.0),
                    Text(
                      _validationErrors['year']!,
                      key: const Key('inspector_edit_year_error'),
                      style: LyraTypography.small(tokens).copyWith(
                        color: tokens.destructive,
                        fontSize: 11.0,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: LyraSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'TRACK NO.',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: LyraTypography.small(tokens).copyWith(
                      fontWeight: FontWeight.bold,
                      color: tokens.textMuted,
                      fontSize: 11.0,
                    ),
                  ),
                  const SizedBox(height: 4.0),
                  Container(
                    decoration: _validationErrors.containsKey('trackNumber')
                        ? BoxDecoration(
                            borderRadius: LyraRadius.smRadius,
                            border: Border.all(
                              color: tokens.destructive,
                              width: 1.5,
                            ),
                          )
                        : null,
                    child: LyraInput(
                      key: const Key('inspector_edit_track_number_input'),
                      controller: _trackNumberController,
                      placeholder: 'Track #',
                      onChanged: (_) => _clearFieldError('trackNumber'),
                    ),
                  ),
                  if (_validationErrors.containsKey('trackNumber')) ...[
                    const SizedBox(height: 4.0),
                    Text(
                      _validationErrors['trackNumber']!,
                      key: const Key('inspector_edit_track_number_error'),
                      style: LyraTypography.small(tokens).copyWith(
                        color: tokens.destructive,
                        fontSize: 11.0,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        if (_showDiscNumberField) ...[
          const SizedBox(height: LyraSpacing.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'DISC',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: LyraTypography.small(tokens).copyWith(
                        fontWeight: FontWeight.bold,
                        color: tokens.textMuted,
                        fontSize: 11.0,
                      ),
                    ),
                    const SizedBox(height: 4.0),
                    Container(
                      decoration: _validationErrors.containsKey('discNumber')
                          ? BoxDecoration(
                              borderRadius: LyraRadius.smRadius,
                              border: Border.all(
                                color: tokens.destructive,
                                width: 1.5,
                              ),
                            )
                          : null,
                      child: LyraInput(
                        key: const Key('inspector_edit_disc_number_input'),
                        controller: _discNumberController,
                        placeholder: 'Disc #',
                        onChanged: (_) => _clearFieldError('discNumber'),
                      ),
                    ),
                    if (_validationErrors.containsKey('discNumber')) ...[
                      const SizedBox(height: 4.0),
                      Text(
                        _validationErrors['discNumber']!,
                        key: const Key('inspector_edit_disc_number_error'),
                        style: LyraTypography.small(tokens).copyWith(
                          color: tokens.destructive,
                          fontSize: 11.0,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: LyraSpacing.sm),
              const Expanded(child: SizedBox.shrink()),
            ],
          ),
        ],
        const SizedBox(height: LyraSpacing.sm),
        Text(
          'GENRE',
          style: LyraTypography.small(tokens).copyWith(
            fontWeight: FontWeight.bold,
            color: tokens.textMuted,
            fontSize: 11.0,
          ),
        ),
        const SizedBox(height: 4.0),
        LyraInput(
          key: const Key('inspector_edit_genre_input'),
          controller: _genreController,
          placeholder: 'Genre',
        ),
        const SizedBox(height: LyraSpacing.sm),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'ISWC',
                    style: LyraTypography.small(tokens).copyWith(
                      fontWeight: FontWeight.bold,
                      color: tokens.textMuted,
                      fontSize: 11.0,
                    ),
                  ),
                  const SizedBox(height: 4.0),
                  Container(
                    decoration: _validationErrors.containsKey('iswc')
                        ? BoxDecoration(
                            borderRadius: LyraRadius.smRadius,
                            border: Border.all(
                              color: tokens.destructive,
                              width: 1.5,
                            ),
                          )
                        : null,
                    child: LyraInput(
                      key: const Key('inspector_edit_iswc_input'),
                      controller: _iswcController,
                      placeholder: 'ISWC',
                      onChanged: (_) => _clearFieldError('iswc'),
                    ),
                  ),
                  if (_validationErrors.containsKey('iswc')) ...[
                    const SizedBox(height: 4.0),
                    Text(
                      _validationErrors['iswc']!,
                      key: const Key('inspector_edit_iswc_error'),
                      style: LyraTypography.small(tokens).copyWith(
                        color: tokens.destructive,
                        fontSize: 11.0,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: LyraSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'ISRC',
                    style: LyraTypography.small(tokens).copyWith(
                      fontWeight: FontWeight.bold,
                      color: tokens.textMuted,
                      fontSize: 11.0,
                    ),
                  ),
                  const SizedBox(height: 4.0),
                  Container(
                    decoration: _validationErrors.containsKey('isrc')
                        ? BoxDecoration(
                            borderRadius: LyraRadius.smRadius,
                            border: Border.all(
                              color: tokens.destructive,
                              width: 1.5,
                            ),
                          )
                        : null,
                    child: LyraInput(
                      key: const Key('inspector_edit_isrc_input'),
                      controller: _isrcController,
                      placeholder: 'ISRC',
                      onChanged: (_) => _clearFieldError('isrc'),
                    ),
                  ),
                  if (_validationErrors.containsKey('isrc')) ...[
                    const SizedBox(height: 4.0),
                    Text(
                      _validationErrors['isrc']!,
                      key: const Key('inspector_edit_isrc_error'),
                      style: LyraTypography.small(tokens).copyWith(
                        color: tokens.destructive,
                        fontSize: 11.0,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: LyraSpacing.md),
        Row(
          children: [
            Expanded(
              child: LyraButton.outline(
                key: const Key('inspector_cancel_button'),
                size: LyraButtonSize.sm,
                onPressed: (_isSaving || _isConfirming) ? null : _cancelEditing,
                child: const Text('Cancel'),
              ),
            ),
            const SizedBox(width: LyraSpacing.sm),
            Expanded(
              child: LyraButton.primary(
                key: const Key('inspector_save_button'),
                size: LyraButtonSize.sm,
                onPressed:
                    (_isSaving ||
                        _isConfirming ||
                        _isLoadingTrackArtists ||
                        !_isDirty)
                    ? null
                    : _saveEditing,
                leading: (_isSaving || _isConfirming)
                    ? LyraSpinner(size: 14.0)
                    : null,
                child: Text(
                  (_isSaving || _isConfirming) ? 'Saving...' : 'Save',
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTrackSummaryThumbnail(Track track, LyraThemeTokens tokens) {
    final fallback = Container(
      width: 32.0,
      height: 32.0,
      decoration: BoxDecoration(
        color: tokens.primary,
        borderRadius: LyraRadius.smRadius,
      ),
      child: Center(
        child: Icon(
          LucideIcons.music,
          size: 16.0,
          color: tokens.primaryForeground,
        ),
      ),
    );
    final service = widget.musicService;
    final Widget thumbnail = (service == null || track.id.isEmpty)
        ? fallback
        : LyraCoverImage(
            key: Key('inspector_track_thumbnail_${track.id}'),
            entityKey: 'track:${track.id}:${track.albumTitle ?? ''}',
            loader: () => service.getTrackCover(track.id),
            revisionListenable: service.coverRevision,
            width: 32.0,
            height: 32.0,
            borderRadius: LyraRadius.smRadius,
            fallback: fallback,
          );
    if (widget.onManageArtwork == null) {
      return thumbnail;
    }
    return LyraTooltip(
      message: 'Edit Cover',
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        label: 'Edit Cover',
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            key: const Key('inspector_manage_artwork_button'),
            behavior: HitTestBehavior.opaque,
            onTap: widget.onManageArtwork,
            child: thumbnail,
          ),
        ),
      ),
    );
  }

  Widget _buildEntitySummarySection(LyraThemeTokens tokens) {
    final track = _track;
    final asset = _resolvedAsset ?? widget.asset;

    if (track != null) {
      final trimmedWorkId = track.workId?.trim() ?? '';
      final hasWork = trimmedWorkId.isNotEmpty;
      final workLabel = hasWork
          ? (track.workTitle?.trim().isNotEmpty == true
                ? track.workTitle!.trim()
                : trimmedWorkId)
          : '';
      final workMatchesTitle =
          hasWork &&
          workLabel.toLowerCase() == track.displayTitle.trim().toLowerCase();

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _buildTrackSummaryThumbnail(track, tokens),
              const SizedBox(width: LyraSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track.displayTitle,
                      style: LyraTypography.p(
                        tokens,
                      ).copyWith(fontWeight: FontWeight.bold, fontSize: 15.0),
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      track.album.isNotEmpty
                          ? '${_formatTrackArtistsForSummary(track)} • ${track.album}'
                          : _formatTrackArtistsForSummary(track),
                      style: LyraTypography.small(
                        tokens,
                      ).copyWith(color: tokens.textMuted, fontSize: 12.5),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: LyraSpacing.xs),
              LyraButton.outline(
                key: const Key('inspector_edit_button'),
                size: LyraButtonSize.sm,
                onPressed: _startEditing,
                leading: const Icon(LucideIcons.pencil, size: 13.0),
                child: const Text('Edit'),
              ),
            ],
          ),
          const SizedBox(height: LyraSpacing.sm),
          Wrap(
            spacing: LyraSpacing.xs,
            runSpacing: LyraSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              LyraBadge.secondary(
                padding: const EdgeInsets.symmetric(
                  horizontal: 6.0,
                  vertical: 2.0,
                ),
                child: Text(
                  track.formattedQuality,
                  style: LyraTypography.small(
                    tokens,
                  ).copyWith(fontSize: 11.0, fontWeight: FontWeight.w600),
                ),
              ),
              if (track.durationMs != null && track.durationMs! > 0)
                LyraBadge.outline(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6.0,
                    vertical: 2.0,
                  ),
                  child: Text(
                    track.formattedDuration,
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(fontSize: 11.0),
                  ),
                ),
              if (track.recordingYear != null)
                LyraBadge.outline(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6.0,
                    vertical: 2.0,
                  ),
                  child: Text(
                    '${track.recordingYear}',
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(fontSize: 11.0),
                  ),
                ),
              if (hasWork)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: LyraTooltip(
                        message: workLabel,
                        child: MouseRegion(
                          cursor: widget.musicService != null
                              ? SystemMouseCursors.click
                              : SystemMouseCursors.basic,
                          child: GestureDetector(
                            key: const Key('inspector_work_badge'),
                            onTap: widget.musicService != null
                                ? _openAssignWorkDialog
                                : null,
                            child: LyraBadge.outline(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6.0,
                                vertical: 2.0,
                              ),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 160.0,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      LucideIcons.bookOpen,
                                      size: 11.0,
                                      color: tokens.textMuted,
                                    ),
                                    const SizedBox(width: 4.0),
                                    Flexible(
                                      child: Text(
                                        workMatchesTitle ? 'Work' : workLabel,
                                        style: LyraTypography.small(
                                          tokens,
                                        ).copyWith(fontSize: 11.0),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (widget.onOpenWork != null)
                      LyraTooltip(
                        message: 'Open work detail',
                        child: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            key: const Key('inspector_open_work_button'),
                            behavior: HitTestBehavior.opaque,
                            onTap: () => widget.onOpenWork!(trimmedWorkId),
                            child: SizedBox(
                              width: 32.0,
                              height: 32.0,
                              child: Center(
                                child: Icon(
                                  LucideIcons.arrowUpRight,
                                  size: 13.0,
                                  color: tokens.textMuted,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ],
      );
    }

    if (asset != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32.0,
                height: 32.0,
                decoration: BoxDecoration(
                  color: tokens.secondary,
                  borderRadius: LyraRadius.smRadius,
                ),
                child: Center(
                  child: Icon(
                    LucideIcons.hardDrive,
                    size: 16.0,
                    color: tokens.primary,
                  ),
                ),
              ),
              const SizedBox(width: LyraSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'CAS Asset',
                      style: LyraTypography.p(
                        tokens,
                      ).copyWith(fontWeight: FontWeight.bold, fontSize: 15.0),
                    ),
                    Text(
                      asset.shortHash,
                      style: LyraTypography.mono(
                        tokens,
                        fontSize: 12.0,
                      ).copyWith(color: tokens.textMuted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: LyraSpacing.sm),
          Wrap(
            spacing: LyraSpacing.xs,
            children: [
              if (asset.mimeType.isNotEmpty)
                LyraBadge.secondary(
                  child: Text(
                    asset.mimeType,
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(fontSize: 11.0),
                  ),
                ),
              if (asset.fileSize > 0)
                LyraBadge.outline(
                  child: Text(
                    asset.formattedSize,
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(fontSize: 11.0),
                  ),
                ),
            ],
          ),
        ],
      );
    }

    return const SizedBox.shrink();
  }

  Widget _buildAudioVersionSkeleton(LyraThemeTokens tokens) {
    return Column(
      key: const Key('audio_versions_skeleton'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: LyraSpacing.sm),
          child: Row(
            children: [
              LyraSkeleton(
                width: 15.0,
                height: 15.0,
                borderRadius: LyraRadius.smRadius,
              ),
              const SizedBox(width: LyraSpacing.xs),
              LyraSkeleton(
                width: 100.0,
                height: 13.0,
                borderRadius: LyraRadius.smRadius,
              ),
            ],
          ),
        ),
        LyraSkeleton(
          key: const Key('audio_version_card_skeleton'),
          width: double.infinity,
          height: 48.0,
          borderRadius: LyraRadius.smRadius,
        ),
      ],
    );
  }

  Widget _buildAudioVersionSection(LyraThemeTokens tokens) {
    final activePcmHash = _currentActivePcmHash;
    final isInspectingActive = _selectedAudio?.pcmHash == activePcmHash;

    return Column(
      key: const Key('audio_versions_section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InspectorSectionHeader(
          icon: LucideIcons.layers,
          title: 'Audio Versions',
          trailing: widget.musicService != null
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_audioVersions.length > 1)
                      LyraTooltip(
                        message: 'Compare versions',
                        child: LyraButton.ghost(
                          key: const Key('audio_versions_compare_button'),
                          size: LyraButtonSize.sm,
                          onPressed: _isMutatingFamily
                              ? null
                              : _openCompareVersionsDialog,
                          child: Icon(
                            LucideIcons.scale,
                            size: 13.5,
                            color: tokens.textMuted,
                          ),
                        ),
                      ),
                    if (_familyRootPcmHash.trim().isNotEmpty)
                      LyraTooltip(
                        message: 'Add audio file or link version',
                        child: LyraButton.ghost(
                          key: const Key('audio_versions_link_button'),
                          size: LyraButtonSize.sm,
                          onPressed: _isMutatingFamily
                              ? null
                              : _openLinkVersionDialog,
                          child: Icon(
                            LucideIcons.plus,
                            size: 14.0,
                            color: tokens.textMuted,
                          ),
                        ),
                      ),
                  ],
                )
              : null,
          tokens: tokens,
        ),
        ..._audioVersions.map((v) {
          final isMaster = v.parentHash.isEmpty || v.parentHash == v.pcmHash;
          final isActive = v.pcmHash == activePcmHash;
          final isInspected = v.pcmHash == _selectedAudio?.pcmHash;

          final label = _formatVersionLabel(v);

          final canManageHierarchy = !isMaster && _audioVersions.length > 1;
          final canDeleteVersion =
              !isActive && !(isMaster && _audioVersions.length > 1);
          final showVersionMenu =
              widget.musicService != null &&
              (canManageHierarchy || canDeleteVersion);

          return Padding(
            padding: const EdgeInsets.only(bottom: LyraSpacing.xs),
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: LyraSpacing.sm,
                vertical: LyraSpacing.xs,
              ),
              decoration: BoxDecoration(
                color: isInspected
                    ? tokens.secondary
                    : tokens.secondary.withValues(alpha: 0.35),
                borderRadius: LyraRadius.smRadius,
                border: Border.all(
                  color: isInspected ? tokens.primary : tokens.border,
                  width: isInspected ? 1.5 : 1.0,
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: MouseRegion(
                      cursor: _isSwitchingActive
                          ? SystemMouseCursors.basic
                          : SystemMouseCursors.click,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: _isSwitchingActive
                            ? null
                            : () => _selectVersion(v),
                        child: Row(
                          children: [
                            Icon(
                              isMaster ? LucideIcons.disc : LucideIcons.gitFork,
                              size: 16.0,
                              color: isInspected
                                  ? tokens.primary
                                  : tokens.textMuted,
                            ),
                            const SizedBox(width: LyraSpacing.sm),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          label,
                                          style: LyraTypography.small(tokens)
                                              .copyWith(
                                                fontWeight: isInspected
                                                    ? FontWeight.bold
                                                    : FontWeight.w500,
                                                color: tokens.text,
                                                fontSize: 13.0,
                                              ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      if (isMaster) ...[
                                        const SizedBox(width: 4.0),
                                        LyraBadge.secondary(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 5.0,
                                            vertical: 1.0,
                                          ),
                                          child: Text(
                                            'Master',
                                            style: LyraTypography.small(tokens)
                                                .copyWith(
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: tokens
                                                      .secondaryForeground,
                                                ),
                                          ),
                                        ),
                                      ],
                                      if (isActive) ...[
                                        const SizedBox(width: 4.0),
                                        LyraBadge.outline(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 5.0,
                                            vertical: 1.0,
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Container(
                                                width: 5.0,
                                                height: 5.0,
                                                decoration: BoxDecoration(
                                                  color: tokens.primary,
                                                  shape: BoxShape.circle,
                                                ),
                                              ),
                                              const SizedBox(width: 3.0),
                                              Text(
                                                'Active',
                                                style:
                                                    LyraTypography.small(
                                                      tokens,
                                                    ).copyWith(
                                                      fontSize: 10.5,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      color: tokens.primary,
                                                    ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  Text(
                                    '${formatInspectorChannels(v.channels)} • ${v.shortPcmHash}${v.assets.isEmpty ? ' • No file' : ''}',
                                    style: LyraTypography.mono(
                                      tokens,
                                      fontSize: 11.5,
                                    ).copyWith(color: tokens.textMuted),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (showVersionMenu)
                    LyraPopupMenuButton(
                      key: Key('audio_version_menu_${v.pcmHash}'),
                      enabled: !_isMutatingFamily && !_isSwitchingActive,
                      tooltip: 'Version actions',
                      constraints: const BoxConstraints(minWidth: 190.0),
                      itemsBuilder: (_) => [
                        if (canManageHierarchy) ...[
                          ShadContextMenuItem(
                            onPressed: () => _handlePromoteToMaster(v),
                            child: const Text('Promote to Master'),
                          ),
                          ShadContextMenuItem(
                            onPressed: () => _handleDetachFromFamily(v),
                            child: const Text('Detach from Family'),
                          ),
                        ],
                        if (canManageHierarchy && canDeleteVersion)
                          buildContextMenuDivider(tokens),
                        if (canDeleteVersion)
                          ShadContextMenuItem(
                            onPressed: () => _handleDeleteAudioVersion(v),
                            child: Text(
                              'Delete Audio Version',
                              style: TextStyle(color: tokens.destructive),
                            ),
                          ),
                      ],
                      child: InspectorVersionMenuTrigger(
                        tokens: tokens,
                        enabled: !_isMutatingFamily && !_isSwitchingActive,
                      ),
                    ),
                ],
              ),
            ),
          );
        }),
        if ((isInspectingActive || _track == null) &&
            _switchAudioErrorMessage != null) ...[
          const SizedBox(height: LyraSpacing.xs),
          Container(
            key: const Key('inspector_family_error_banner'),
            padding: const EdgeInsets.symmetric(
              horizontal: LyraSpacing.sm,
              vertical: LyraSpacing.xs + 2.0,
            ),
            decoration: BoxDecoration(
              color: tokens.destructive.withValues(alpha: 0.1),
              borderRadius: LyraRadius.smRadius,
              border: Border.all(
                color: tokens.destructive.withValues(alpha: 0.3),
              ),
            ),
            child: Text(
              _switchAudioErrorMessage!,
              style: LyraTypography.small(
                tokens,
              ).copyWith(color: tokens.destructive, fontSize: 11.0),
            ),
          ),
        ],
        if (!isInspectingActive && _track != null) ...[
          const SizedBox(height: LyraSpacing.xs),
          if (_switchAudioErrorMessage != null) ...[
            Container(
              key: const Key('inspector_switch_audio_error_banner'),
              margin: const EdgeInsets.only(bottom: LyraSpacing.xs),
              padding: const EdgeInsets.symmetric(
                horizontal: LyraSpacing.sm,
                vertical: LyraSpacing.xs + 2.0,
              ),
              decoration: BoxDecoration(
                color: tokens.destructive.withValues(alpha: 0.1),
                borderRadius: LyraRadius.smRadius,
                border: Border.all(
                  color: tokens.destructive.withValues(alpha: 0.3),
                  width: 1.0,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    LucideIcons.alertCircle,
                    size: 15.0,
                    color: tokens.destructive,
                  ),
                  const SizedBox(width: LyraSpacing.xs),
                  Expanded(
                    child: Text(
                      _switchAudioErrorMessage!,
                      style: LyraTypography.small(tokens).copyWith(
                        color: tokens.destructive,
                        fontWeight: FontWeight.w500,
                        fontSize: 11.0,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          _buildSetActiveAudioAction(tokens),
        ],
      ],
    );
  }

  Widget _buildSetActiveAudioAction(LyraThemeTokens tokens) {
    final missingAssets = _selectedAudio?.assets.isEmpty ?? false;
    final button = SizedBox(
      width: double.infinity,
      child: LyraButton(
        size: LyraButtonSize.sm,
        onPressed: (_isSwitchingActive || missingAssets)
            ? null
            : _handleSetActiveAudio,
        leading: _isSwitchingActive ? LyraSpinner(size: 14.0) : null,
        child: Text(
          _isSwitchingActive ? 'Switching Audio...' : 'Set as Active Audio',
        ),
      ),
    );
    if (!missingAssets) return button;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        LyraTooltip(message: 'No physical audio file available', child: button),
        const SizedBox(height: 4.0),
        Text(
          'No physical audio file available',
          style: LyraTypography.small(
            tokens,
          ).copyWith(color: tokens.textMuted, fontSize: 11.0),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}
