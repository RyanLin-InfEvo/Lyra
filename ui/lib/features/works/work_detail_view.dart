// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/bridge/lyra_bridge.dart' show formatBridgeError;
import '../../design_system/contracts/lyra_contracts.dart';
import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_button.dart';
import '../../design_system/widgets/lyra_spinner.dart';
import '../../widgets/lyra_local_image.dart';
import '../common/collection_detail_view.dart';
import '../models/track.dart';
import '../models/work.dart';
import '../player/controllers/playback_queue_controller.dart';
import '../services/core_music_service.dart';
import '../services/music_service.dart';
import '../settings/services/preferences_service.dart';
import '../tracks/tracks_view.dart';

/// Detail view for a musical [Work] (Tier 1), displaying recordings queried
/// strictly by exact `work_id` rather than title substring matching.
class WorkDetailView extends StatefulWidget {
  static final Set<TrackColumn> defaultVisibleColumns = Set.unmodifiable({
    TrackColumn.title,
    TrackColumn.album,
    TrackColumn.year,
    TrackColumn.duration,
  });

  final Work work;

  /// Fallback in-memory catalog tracks filtered strictly by `track.workId == work.id`
  /// while the projection query is running or when [musicService] does not expose
  /// `library.query_tracks`.
  final List<Track> fallbackTracks;
  final String backLabel;
  final VoidCallback onBack;
  final PlaybackQueueController playbackController;
  final MusicService? musicService;
  final PreferencesService? preferencesService;
  final Track? currentTrack;
  final bool isPlaying;
  final TrackActivationMode? trackActivationMode;
  final bool isNowPlayingExpanded;
  final Set<TrackColumn>? visibleColumns;
  final ValueChanged<Set<TrackColumn>>? onVisibleColumnsChanged;
  final List<TrackColumn>? columnOrder;
  final ValueChanged<List<TrackColumn>>? onColumnOrderChanged;
  final TrackListViewMode? viewMode;
  final bool? showHeader;
  final int entityTagsRevision;
  final int reloadRevision;
  final VoidCallback? onManageEntityTags;
  final VoidCallback? onManageArtwork;
  final VoidCallback? onManageTexts;
  final VoidCallback? onEditEntity;
  final VoidCallback? onDeleteEntity;
  final void Function(List<Track> tracks) onPlayAll;
  final void Function(List<Track> tracks) onShuffleAll;
  final void Function(Track track, List<Track> tracks) onTrackSelected;
  final void Function(Track track) onPlayNext;
  final void Function(Track track) onAddToQueue;
  final void Function(Track track) onInspectAudio;
  final void Function(Track track)? onManageTrackTags;
  final void Function(Track track)? onAssignTrackWork;
  final void Function(Track track)? onTrackFocus;
  final ValueChanged<String>? onGoToAlbum;
  final ValueChanged<String>? onGoToArtist;
  final VoidCallback? onTogglePlay;

  const WorkDetailView({
    super.key,
    required this.work,
    required this.fallbackTracks,
    required this.onBack,
    required this.playbackController,
    required this.onPlayAll,
    required this.onShuffleAll,
    required this.onTrackSelected,
    required this.onPlayNext,
    required this.onAddToQueue,
    required this.onInspectAudio,
    this.backLabel = 'Works',
    this.musicService,
    this.preferencesService,
    this.currentTrack,
    this.isPlaying = false,
    this.trackActivationMode,
    this.isNowPlayingExpanded = false,
    this.visibleColumns,
    this.onVisibleColumnsChanged,
    this.columnOrder,
    this.onColumnOrderChanged,
    this.viewMode,
    this.showHeader,
    this.entityTagsRevision = 0,
    this.reloadRevision = 0,
    this.onManageEntityTags,
    this.onManageArtwork,
    this.onManageTexts,
    this.onEditEntity,
    this.onDeleteEntity,
    this.onManageTrackTags,
    this.onAssignTrackWork,
    this.onTrackFocus,
    this.onGoToAlbum,
    this.onGoToArtist,
    this.onTogglePlay,
  });

  /// Returns only tracks linked to [workId] by exact ID match.
  static List<Track> filterTracksByWorkId(List<Track> tracks, String workId) {
    final normalized = workId.trim();
    if (normalized.isEmpty) return const <Track>[];
    return [
      for (final track in tracks)
        if ((track.workId?.trim() ?? '') == normalized) track,
    ];
  }

  @override
  State<WorkDetailView> createState() => _WorkDetailViewState();
}

class _WorkDetailViewState extends State<WorkDetailView> {
  List<Track>? _queriedTracks;
  bool _isLoading = false;
  String? _loadError;
  int _loadCallId = 0;

  @override
  void initState() {
    super.initState();
    _loadWorkTracks();
  }

  @override
  void didUpdateWidget(covariant WorkDetailView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final workOrServiceChanged =
        oldWidget.work.id != widget.work.id ||
        oldWidget.musicService != widget.musicService;
    if (workOrServiceChanged ||
        oldWidget.reloadRevision != widget.reloadRevision) {
      if (workOrServiceChanged) {
        _queriedTracks = null;
      }
      _loadWorkTracks();
    }
  }

  Future<void> _loadWorkTracks() async {
    final workId = widget.work.id.trim();
    final service = widget.musicService;
    if (workId.isEmpty || service is! CoreMusicService) {
      ++_loadCallId;
      setState(() {
        _queriedTracks = null;
        _isLoading = false;
        _loadError = null;
      });
      return;
    }

    final callId = ++_loadCallId;
    setState(() {
      _isLoading = true;
      _loadError = null;
    });

    try {
      final items = await service.queryAllLibraryTracks(
        workId: workId,
        sortBy: 'year',
        sortDir: 'asc',
      );
      if (!mounted || callId != _loadCallId) return;
      setState(() {
        _queriedTracks = [for (final item in items) item.track];
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted || callId != _loadCallId) return;
      setState(() {
        _isLoading = false;
        _loadError = formatBridgeError(e);
      });
    }
  }

  List<Track> _effectiveTracks() {
    final source =
        _queriedTracks ??
        WorkDetailView.filterTracksByWorkId(
          widget.fallbackTracks,
          widget.work.id,
        );
    final sorted = List<Track>.from(source);
    sorted.sort((a, b) {
      final yearA = a.recordingYear ?? 9999;
      final yearB = b.recordingYear ?? 9999;
      final yearCmp = yearA.compareTo(yearB);
      if (yearCmp != 0) return yearCmp;
      final artistCmp = a.artist.toLowerCase().compareTo(
        b.artist.toLowerCase(),
      );
      if (artistCmp != 0) return artistCmp;
      final titleCmp = a.displayTitle.toLowerCase().compareTo(
        b.displayTitle.toLowerCase(),
      );
      if (titleCmp != 0) return titleCmp;
      return a.id.compareTo(b.id);
    });
    return sorted;
  }

  String? _buildSubtitle(Work work) {
    final parts = <String>[
      if (work.composer != null && work.composer!.trim().isNotEmpty)
        work.composer!.trim(),
      if (work.lyricist != null && work.lyricist!.trim().isNotEmpty)
        'Lyrics: ${work.lyricist!.trim()}',
      if (work.movement != null && work.movement!.trim().isNotEmpty)
        work.movement!.trim(),
    ];
    if (parts.isEmpty) return null;
    return parts.join(' • ');
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final work = widget.work;
    final recordings = _effectiveTracks();
    final uniqueArtists = {
      for (final t in recordings)
        if (t.artist.trim().isNotEmpty) t.artist.trim().toLowerCase(),
    }.length;
    final dateText = work.displayDate;

    final metadataItems = <String>[
      if (dateText != '-') dateText,
      if (work.iswc != null && work.iswc!.trim().isNotEmpty)
        'ISWC ${work.iswc!.trim()}',
      '${recordings.length} ${recordings.length == 1 ? 'recording' : 'recordings'}',
      if (uniqueArtists > 0)
        '$uniqueArtists ${uniqueArtists == 1 ? 'artist' : 'artists'}',
      if (recordings.isNotEmpty) formatCollectionDuration(recordings),
    ];

    Widget? middleSection;
    if (_isLoading && recordings.isEmpty) {
      middleSection = Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: LyraSpacing.xl,
          vertical: LyraSpacing.md,
        ),
        child: Row(
          children: [
            LyraSpinner(size: 16.0, color: tokens.textMuted),
            const SizedBox(width: LyraSpacing.sm),
            Flexible(
              child: Text(
                'Loading recordings...',
                style: LyraTypography.small(
                  tokens,
                ).copyWith(color: tokens.textMuted),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      );
    } else if (_loadError != null) {
      final hasCachedTracks = recordings.isNotEmpty;
      final formattedError = _loadError!.trim();
      final baseMessage = formattedError.isEmpty
          ? 'Failed to refresh recordings for this work.'
          : 'Failed to refresh recordings for this work: $formattedError${formattedError.endsWith('.') ? '' : '.'}';
      final errorMessage = hasCachedTracks
          ? '$baseMessage Showing cached tracks.'
          : baseMessage;
      middleSection = Padding(
        padding: const EdgeInsets.fromLTRB(
          LyraSpacing.xl,
          0.0,
          LyraSpacing.xl,
          LyraSpacing.md,
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: LyraSpacing.md,
            vertical: LyraSpacing.sm,
          ),
          decoration: BoxDecoration(
            color: tokens.destructive.withValues(alpha: 0.08),
            borderRadius: LyraRadius.smRadius,
            border: Border.all(
              color: tokens.destructive.withValues(alpha: 0.3),
            ),
          ),
          child: Row(
            children: [
              Icon(
                LucideIcons.circleAlert,
                size: 16.0,
                color: tokens.destructive,
              ),
              const SizedBox(width: LyraSpacing.sm),
              Expanded(
                child: Text(
                  errorMessage,
                  style: LyraTypography.small(
                    tokens,
                  ).copyWith(color: tokens.destructive),
                ),
              ),
              const SizedBox(width: LyraSpacing.sm),
              LyraButton.outline(
                key: const Key('work_detail_retry_button'),
                size: LyraButtonSize.sm,
                onPressed: _loadWorkTracks,
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    return CollectionDetailView(
      key: Key('work_detail_view_${work.id}'),
      entityId: work.id,
      entityType: 'work',
      entityTagsRevision: widget.entityTagsRevision,
      onManageEntityTags: widget.onManageEntityTags,
      onManageArtwork: widget.onManageArtwork,
      onEditEntity: widget.onEditEntity,
      onDeleteEntity: widget.onDeleteEntity,
      extraHeaderActions: [
        if (widget.onManageTexts != null)
          LyraButton.outline(
            key: const Key('work_detail_texts_button'),
            size: LyraButtonSize.sm,
            onPressed: widget.onManageTexts,
            leading: const Icon(LucideIcons.fileText, size: 14.0),
            child: const Text('Texts'),
          ),
      ],
      keyPrefix: 'work',
      musicService: widget.musicService,
      backLabel: widget.backLabel,
      eyebrowLabel: 'WORK',
      title: work.title,
      subtitle: _buildSubtitle(work),
      metadataItems: metadataItems,
      artworkIcon: LucideIcons.bookOpen,
      artworkBuilder: (context) {
        final scopeTokens = LyraDesignSystemScope.of(context).tokens;
        return Container(
          decoration: BoxDecoration(
            color: scopeTokens.secondary.withValues(alpha: 0.7),
          ),
          child: LyraCoverImage(
            entityKey: work.id.isNotEmpty ? 'work:${work.id}' : null,
            loader: widget.musicService != null && work.id.isNotEmpty
                ? () => widget.musicService!.getWorkCover(work.id)
                : null,
            revisionListenable: widget.musicService?.coverRevision,
            fallback: Center(
              child: Icon(
                LucideIcons.bookOpen,
                size: 52.0,
                color: scopeTokens.textMuted,
              ),
            ),
          ),
        );
      },
      middleSection: middleSection,
      suppressEmptyState: _isLoading || _loadError != null,
      emptyIcon: LucideIcons.bookOpen,
      emptyTitle: 'No recordings linked to this work',
      emptySubtitle:
          'Assign tracks to this work from the track menu or inspector.',
      allowReorder: false,
      defaultVisibleColumns: WorkDetailView.defaultVisibleColumns,
      tracks: recordings,
      onBack: widget.onBack,
      playbackController: widget.playbackController,
      onPlayAll: () => widget.onPlayAll(recordings),
      onShuffleAll: () => widget.onShuffleAll(recordings),
      onTrackSelected: (track) => widget.onTrackSelected(track, recordings),
      onPlayNext: widget.onPlayNext,
      onAddToQueue: widget.onAddToQueue,
      onInspectAudio: widget.onInspectAudio,
      onManageTrackTags: widget.onManageTrackTags,
      onAssignTrackWork: widget.onAssignTrackWork,
      onTrackFocus: widget.onTrackFocus,
      onGoToAlbum: widget.onGoToAlbum,
      onGoToArtist: widget.onGoToArtist,
      currentTrack: widget.currentTrack,
      isPlaying: widget.isPlaying,
      visibleColumns: widget.visibleColumns,
      onVisibleColumnsChanged: widget.onVisibleColumnsChanged,
      columnOrder: widget.columnOrder,
      onColumnOrderChanged: widget.onColumnOrderChanged,
      preferencesService: widget.preferencesService,
      trackActivationMode: widget.trackActivationMode,
      onTogglePlay: widget.onTogglePlay,
      isNowPlayingExpanded: widget.isNowPlayingExpanded,
      viewMode: widget.viewMode,
      showHeader: widget.showHeader,
    );
  }
}
