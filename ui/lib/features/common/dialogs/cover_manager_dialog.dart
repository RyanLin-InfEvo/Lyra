// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart' show showDialog;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../design_system/contracts/lyra_contracts.dart';
import '../../../design_system/factory/lyra_design_system_scope.dart';
import '../../../design_system/tokens/lyra_tokens.dart';
import '../../../design_system/widgets/lyra_button.dart';
import '../../../design_system/widgets/lyra_dialog.dart';
import '../../../design_system/widgets/lyra_input.dart';
import '../../../design_system/widgets/lyra_spinner.dart';
import '../../../design_system/widgets/lyra_tooltip.dart';
import '../../../platform/file_picker.dart';
import '../../../widgets/lyra_local_image.dart';
import '../../models/cover_tile_set.dart';
import '../../models/image_asset.dart';
import '../../services/music_service.dart';

/// Opens the unified [CoverManagerDialog] modal for an entity.
///
/// Returns `true` if any artwork mutation occurred during the dialog session,
/// or `false` otherwise.
Future<bool> showCoverManagerDialog({
  required BuildContext context,
  required MusicService musicService,
  required String entityId,
  required String entityType,
  required String entityTitle,
  Future<String?> Function()? onPickImageFile,
  VoidCallback? onChanged,
}) async {
  final scope = LyraDesignSystemScope.of(context);
  var changed = false;

  await showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (dialogContext) => LyraDesignSystemScope(
      factory: scope.factory,
      tokens: scope.tokens,
      performance: scope.performance,
      themeModeNotifier: scope.themeModeNotifier,
      child: CoverManagerDialog(
        musicService: musicService,
        entityId: entityId,
        entityType: entityType,
        entityTitle: entityTitle,
        onPickImageFile: onPickImageFile,
        onChanged: () {
          changed = true;
          onChanged?.call();
        },
        onClose: () => Navigator.of(dialogContext).pop(),
      ),
    ),
  );

  return changed;
}

@immutable
class _ArtworkRoleSlot {
  final String role;
  final String label;
  final bool replaceRole;

  const _ArtworkRoleSlot({
    required this.role,
    required this.label,
    required this.replaceRole,
  });
}

enum _CoverManagerTab { primary, roles }

enum _ImageBrowserSource { collection, library }

/// Unified modal dialog for managing primary cover art and multi-role imagery
/// on any domain entity (`artist`, `album`, `playlist`, `tag`, `work`, `track`).
class CoverManagerDialog extends StatefulWidget {
  final MusicService musicService;
  final String entityId;

  /// One of `'artist'`, `'album'`, `'playlist'`, `'tag'`, `'work'`, `'track'`.
  final String entityType;
  final String entityTitle;

  /// Optional custom file picker override (defaults to platform [pickImageFileWithStatus]).
  final Future<String?> Function()? onPickImageFile;

  /// Optional status-aware file picker override (defaults to platform [pickImageFileWithStatus]).
  final Future<({bool pickerAvailable, String? path})> Function()?
  onPickImageFileWithStatus;

  /// Invoked after any successful artwork link, upload, or unlink mutation.
  final VoidCallback? onChanged;

  /// Optional close callback (defaults to `Navigator.maybeOf(context)?.pop()`).
  final VoidCallback? onClose;

  /// Optional mock mode override forwarded to [LyraLocalImage] (useful in tests).
  final bool? isMockMode;

  const CoverManagerDialog({
    super.key,
    required this.musicService,
    required this.entityId,
    required this.entityType,
    required this.entityTitle,
    this.onPickImageFile,
    this.onPickImageFileWithStatus,
    this.onChanged,
    this.onClose,
    this.isMockMode,
  });

  @override
  State<CoverManagerDialog> createState() => _CoverManagerDialogState();
}

typedef _SettledResult<T> = ({T? value, Object? error, bool hasError});

class _CoverManagerDialogState extends State<CoverManagerDialog> {
  static const int _pageSize = 40;
  static const int _maxListImagesLimit = 200;
  static const double _infiniteScrollThresholdPx = 200.0;
  static const Duration _searchDebounceDuration = Duration(milliseconds: 250);

  late final TextEditingController _searchController;
  late final ScrollController _primaryGridScrollController;
  late final ScrollController _roleGridScrollController;
  late final ScrollController _rolesListScrollController;
  Timer? _searchDebounceTimer;

  _CoverManagerTab _activeTab = _CoverManagerTab.primary;
  _ImageBrowserSource _activeSource = _ImageBrowserSource.collection;
  _ArtworkRoleSlot? _pickingLibraryForSlot;

  List<ImageAsset> _entityImages = const [];

  // Collection candidates (entity-scoped paginated state)
  List<ImageAsset> _collectionImages = const [];
  int _collectionTotal = 0;
  bool _collectionHasMore = false;
  bool _isLoadingMoreCollection = false;
  int _collectionNextOffset = 0;

  // All library images (global paginated state)
  List<ImageAsset> _libraryImages = const [];
  int _libraryTotal = 0;
  bool _libraryHasMore = false;
  bool _isLoadingMoreLibrary = false;
  int _libraryNextOffset = 0;

  // Per-pane search and decoupled async fetch sequencing state
  String _collectionSearch = '';
  String? _pendingCollectionSearch;
  bool _isSearchingCollection = false;
  String _librarySearch = '';
  String? _pendingLibrarySearch;
  bool _isSearchingLibrary = false;
  int _initialFetchSeq = 0;
  int _entityFetchSeq = 0;
  int _collectionFetchSeq = 0;
  int _libraryFetchSeq = 0;

  bool _isInitialLoading = true;
  bool _isMutating = false;
  String? _errorMessage;
  int _errorSeq = 0;

  String get _normalizedEntityType => widget.entityType.trim().toLowerCase();

  String get _primaryRole =>
      _normalizedEntityType == 'artist' ? 'artist_avatar' : 'front';

  /// Ordered list of roles treated as a custom primary cover for this entity type,
  /// aligned with Core `GetCollectionCoverTiles` priority.
  List<String> get _primaryRoles {
    switch (_normalizedEntityType) {
      case 'artist':
        return const ['artist_avatar'];
      case 'playlist':
      case 'tag':
        return const ['front', 'thumbnail'];
      default:
        return const ['front'];
    }
  }

  List<_ArtworkRoleSlot> get _roleSlots {
    switch (_normalizedEntityType) {
      case 'artist':
        return const [
          _ArtworkRoleSlot(
            role: 'artist_avatar',
            label: 'Avatar',
            replaceRole: true,
          ),
          _ArtworkRoleSlot(
            role: 'artist_banner',
            label: 'Banner',
            replaceRole: true,
          ),
          _ArtworkRoleSlot(
            role: 'artist_logo',
            label: 'Logo',
            replaceRole: true,
          ),
          _ArtworkRoleSlot(
            role: 'live',
            label: 'Live Photos',
            replaceRole: false,
          ),
          _ArtworkRoleSlot(
            role: 'studio',
            label: 'Studio Photos',
            replaceRole: false,
          ),
        ];
      case 'album':
      case 'track':
        return const [
          _ArtworkRoleSlot(
            role: 'front',
            label: 'Front Cover',
            replaceRole: true,
          ),
          _ArtworkRoleSlot(
            role: 'back',
            label: 'Back Cover',
            replaceRole: true,
          ),
          _ArtworkRoleSlot(
            role: 'medium',
            label: 'Disc / Vinyl',
            replaceRole: false,
          ),
          _ArtworkRoleSlot(
            role: 'leaflet',
            label: 'Booklet / Leaflet',
            replaceRole: false,
          ),
          _ArtworkRoleSlot(
            role: 'spine',
            label: 'Spine / Obi',
            replaceRole: true,
          ),
        ];
      case 'work':
        return const [
          _ArtworkRoleSlot(role: 'front', label: 'Cover', replaceRole: true),
          _ArtworkRoleSlot(
            role: 'leaflet',
            label: 'Score / Liner Notes',
            replaceRole: false,
          ),
          _ArtworkRoleSlot(role: 'other', label: 'Other', replaceRole: false),
        ];
      case 'playlist':
      case 'tag':
      default:
        return const [
          _ArtworkRoleSlot(role: 'front', label: 'Cover', replaceRole: true),
          _ArtworkRoleSlot(
            role: 'thumbnail',
            label: 'Thumbnail',
            replaceRole: true,
          ),
        ];
    }
  }

  ImageAsset? get _customPrimaryImage {
    for (final primaryRole in _primaryRoles) {
      for (final img in _entityImages) {
        if ((img.role ?? '').trim().toLowerCase() == primaryRole) {
          return img;
        }
      }
    }
    return null;
  }

  ImageAsset? get _effectivePrimaryPreview =>
      _customPrimaryImage ??
      (_collectionImages.isNotEmpty ? _collectionImages.first : null);

  List<ImageAsset> _imagesForRole(String role) {
    final normalized = role.trim().toLowerCase();
    return _entityImages
        .where((img) => (img.role ?? '').trim().toLowerCase() == normalized)
        .toList(growable: false);
  }

  String? _toSearchParam(String query) {
    final trimmed = query.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  String get _effectiveCollectionSearch =>
      _pendingCollectionSearch ?? _collectionSearch;

  String get _effectiveLibrarySearch => _pendingLibrarySearch ?? _librarySearch;

  bool _matchesActiveOrPendingSearch(String query) {
    return _effectiveCollectionSearch == query &&
        _effectiveLibrarySearch == query;
  }

  int _nextOffsetForPage(ImagePage page) {
    final raw = page.offset + page.items.length;
    return raw < 0 ? 0 : raw;
  }

  void _setErrorMessage(String message) {
    _errorMessage = message;
    _errorSeq++;
  }

  int _advanceCollectionGeneration() {
    _isLoadingMoreCollection = false;
    return ++_collectionFetchSeq;
  }

  int _advanceLibraryGeneration() {
    _isLoadingMoreLibrary = false;
    return ++_libraryFetchSeq;
  }

  /// Launches [invoke] while converting both synchronous throws and async
  /// rejections into a fulfilled [_SettledResult], so error handlers attach
  /// immediately and sibling futures can never leak unhandled async errors.
  Future<_SettledResult<T>> _captureFuture<T>(Future<T> Function() invoke) {
    try {
      return invoke().then<_SettledResult<T>>(
        (value) => (value: value, error: null, hasError: false),
        onError: (Object error, StackTrace _) =>
            (value: null, error: error, hasError: true),
      );
    } catch (error) {
      return Future<_SettledResult<T>>.value((
        value: null,
        error: error,
        hasError: true,
      ));
    }
  }

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController();
    _primaryGridScrollController = ScrollController()
      ..addListener(_onPrimaryGridScroll);
    _roleGridScrollController = ScrollController()
      ..addListener(_onRoleGridScroll);
    _rolesListScrollController = ScrollController();
    _loadInitialData(notify: false);
  }

  @override
  void didUpdateWidget(covariant CoverManagerDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entityId != widget.entityId ||
        oldWidget.musicService != widget.musicService) {
      _searchDebounceTimer?.cancel();
      _searchDebounceTimer = null;
      _searchController.clear();
      _activeTab = _CoverManagerTab.primary;
      _activeSource = _ImageBrowserSource.collection;
      _pickingLibraryForSlot = null;
      _entityImages = const [];
      _collectionImages = const [];
      _collectionTotal = 0;
      _collectionHasMore = false;
      _collectionNextOffset = 0;
      _libraryImages = const [];
      _libraryTotal = 0;
      _libraryHasMore = false;
      _libraryNextOffset = 0;
      _isMutating = false;
      // Framework invokes build() immediately after didUpdateWidget.
      _loadInitialData(notify: false);
    } else if (oldWidget.entityType != widget.entityType) {
      _pickingLibraryForSlot = null;
    }
  }

  @override
  void dispose() {
    _searchDebounceTimer?.cancel();
    _searchController.dispose();
    _primaryGridScrollController
      ..removeListener(_onPrimaryGridScroll)
      ..dispose();
    _roleGridScrollController
      ..removeListener(_onRoleGridScroll)
      ..dispose();
    _rolesListScrollController.dispose();
    super.dispose();
  }

  void _onPrimaryGridScroll() {
    if (!_primaryGridScrollController.hasClients) return;
    final pos = _primaryGridScrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - _infiniteScrollThresholdPx) {
      if (_activeSource == _ImageBrowserSource.collection) {
        _loadMoreCollectionImages();
      } else {
        _loadMoreLibraryImages();
      }
    }
  }

  void _onRoleGridScroll() {
    if (!_roleGridScrollController.hasClients) return;
    final pos = _roleGridScrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - _infiniteScrollThresholdPx) {
      _loadMoreLibraryImages();
    }
  }

  void _onSearchChanged(String raw) {
    setState(() {});
    _searchDebounceTimer?.cancel();
    _searchDebounceTimer = Timer(_searchDebounceDuration, () {
      if (!mounted) return;
      final next = raw.trim();
      if (!_matchesActiveOrPendingSearch(next)) {
        _applySearchQuery(next);
      }
    });
  }

  void _clearSearch() {
    _searchDebounceTimer?.cancel();
    _searchController.clear();
    if (!_matchesActiveOrPendingSearch('')) {
      _applySearchQuery('');
    } else {
      setState(() => _errorMessage = null);
    }
  }

  Future<void> _applySearchQuery(String query) async {
    final service = widget.musicService;
    final entityId = widget.entityId;
    final initialSeq = _initialFetchSeq;
    late final int collectionSeq;
    late final int librarySeq;
    setState(() {
      collectionSeq = _advanceCollectionGeneration();
      librarySeq = _advanceLibraryGeneration();
      _pendingCollectionSearch = query;
      _isSearchingCollection = true;
      _pendingLibrarySearch = query;
      _isSearchingLibrary = true;
      _errorMessage = null;
    });

    final searchParam = _toSearchParam(query);
    var hasBatchError = false;

    final collectionTask =
        _captureFuture(
          () => service.listImages(
            entityId: entityId,
            offset: 0,
            limit: _pageSize,
            search: searchParam,
          ),
        ).then((res) {
          if (!mounted ||
              initialSeq != _initialFetchSeq ||
              collectionSeq != _collectionFetchSeq) {
            return;
          }
          setState(() {
            _pendingCollectionSearch = null;
            _isSearchingCollection = false;
            if (res.hasError) {
              if (!hasBatchError) {
                hasBatchError = true;
                _setErrorMessage('Failed to search images: ${res.error}');
              }
            } else {
              final page = res.value!;
              _collectionImages = page.items;
              _collectionTotal = page.total;
              _collectionHasMore = page.hasMore;
              _collectionNextOffset = _nextOffsetForPage(page);
              _collectionSearch = query;
            }
          });
        });

    final libraryTask =
        _captureFuture(
          () => service.listImages(
            offset: 0,
            limit: _pageSize,
            search: searchParam,
          ),
        ).then((res) {
          if (!mounted ||
              initialSeq != _initialFetchSeq ||
              librarySeq != _libraryFetchSeq) {
            return;
          }
          setState(() {
            _pendingLibrarySearch = null;
            _isSearchingLibrary = false;
            if (res.hasError) {
              if (!hasBatchError) {
                hasBatchError = true;
                _setErrorMessage('Failed to search images: ${res.error}');
              }
            } else {
              final page = res.value!;
              _libraryImages = page.items;
              _libraryTotal = page.total;
              _libraryHasMore = page.hasMore;
              _libraryNextOffset = _nextOffsetForPage(page);
              _librarySearch = query;
            }
          });
        });

    await Future.wait([collectionTask, libraryTask]);
  }

  Future<void> _loadInitialData({bool notify = true}) async {
    final service = widget.musicService;
    final entityId = widget.entityId;
    final initialSeq = ++_initialFetchSeq;
    final entitySeq = ++_entityFetchSeq;
    late final int collectionSeq;
    late final int librarySeq;

    void markLoading() {
      collectionSeq = _advanceCollectionGeneration();
      librarySeq = _advanceLibraryGeneration();
      _collectionSearch = '';
      _pendingCollectionSearch = null;
      _isSearchingCollection = false;
      _librarySearch = '';
      _pendingLibrarySearch = null;
      _isSearchingLibrary = false;
      _isInitialLoading = true;
      _errorMessage = null;
    }

    if (notify) {
      setState(markLoading);
    } else {
      markLoading();
    }

    final entityFuture = _captureFuture(
      () => service.getEntityImages(entityId),
    );
    final candidatesFuture = _captureFuture(
      () => service.listImages(entityId: entityId, offset: 0, limit: _pageSize),
    );
    final libraryFuture = _captureFuture(
      () => service.listImages(offset: 0, limit: _pageSize),
    );

    final (entityRes, candidatesRes, libraryRes) = await (
      entityFuture,
      candidatesFuture,
      libraryFuture,
    ).wait;
    if (!mounted || initialSeq != _initialFetchSeq) return;

    final applyEntity = entitySeq == _entityFetchSeq;
    final applyCollection = collectionSeq == _collectionFetchSeq;
    final applyLibrary = librarySeq == _libraryFetchSeq;
    Object? firstLiveError;
    if (applyEntity && entityRes.hasError) {
      firstLiveError ??= entityRes.error;
    }
    if (applyCollection && candidatesRes.hasError) {
      firstLiveError ??= candidatesRes.error;
    }
    if (applyLibrary && libraryRes.hasError) {
      firstLiveError ??= libraryRes.error;
    }

    setState(() {
      if (applyEntity && !entityRes.hasError) {
        _entityImages = entityRes.value!;
      }
      if (applyCollection && !candidatesRes.hasError) {
        final candidatesPage = candidatesRes.value!;
        _collectionImages = candidatesPage.items;
        _collectionTotal = candidatesPage.total;
        _collectionHasMore = candidatesPage.hasMore;
        _collectionNextOffset = _nextOffsetForPage(candidatesPage);
        _collectionSearch = '';
        _activeSource = candidatesPage.items.isNotEmpty
            ? _ImageBrowserSource.collection
            : _ImageBrowserSource.library;
      }
      if (applyLibrary && !libraryRes.hasError) {
        final libraryPage = libraryRes.value!;
        _libraryImages = libraryPage.items;
        _libraryTotal = libraryPage.total;
        _libraryHasMore = libraryPage.hasMore;
        _libraryNextOffset = _nextOffsetForPage(libraryPage);
        _librarySearch = '';
      }
      if (firstLiveError != null) {
        _setErrorMessage('Failed to load artwork: $firstLiveError');
      }
      _isInitialLoading = false;
    });
  }

  Future<void> _refreshAfterMutation({
    required MusicService service,
    required String entityId,
    required int initialSeq,
    bool refreshLibrary = false,
  }) async {
    final entitySeq = ++_entityFetchSeq;
    final errorSeqAtStart = _errorSeq;

    final String collectionQuery;
    final String? libraryQuery;
    if (refreshLibrary) {
      final alignedQuery =
          _pendingCollectionSearch ??
          _pendingLibrarySearch ??
          (_collectionSearch == _librarySearch
              ? _collectionSearch
              : (_pickingLibraryForSlot != null ||
                        _activeSource == _ImageBrowserSource.library
                    ? _librarySearch
                    : _collectionSearch));
      collectionQuery = alignedQuery;
      libraryQuery = alignedQuery;
    } else {
      collectionQuery = _effectiveCollectionSearch;
      libraryQuery = null;
    }

    final collectionLimit = collectionQuery == _collectionSearch
        ? _collectionNextOffset.clamp(_pageSize, _maxListImagesLimit)
        : _pageSize;
    final int? refreshLimit = refreshLibrary
        ? (libraryQuery == _librarySearch
              ? _libraryNextOffset.clamp(_pageSize, _maxListImagesLimit)
              : _pageSize)
        : null;

    final transferCollectionSearch =
        _isSearchingCollection ||
        _pendingCollectionSearch != null ||
        collectionQuery != _collectionSearch;
    final transferLibrarySearch =
        refreshLibrary &&
        (_isSearchingLibrary ||
            _pendingLibrarySearch != null ||
            libraryQuery != _librarySearch);
    final needsImmediateNotify =
        _isLoadingMoreCollection ||
        (refreshLibrary && _isLoadingMoreLibrary) ||
        (transferCollectionSearch && !_isSearchingCollection) ||
        (transferLibrarySearch && !_isSearchingLibrary);

    late final int collectionSeq;
    int? librarySeq;
    void advanceGenerations() {
      collectionSeq = _advanceCollectionGeneration();
      if (transferCollectionSearch) {
        _pendingCollectionSearch = collectionQuery;
        _isSearchingCollection = true;
      }
      if (refreshLibrary) {
        librarySeq = _advanceLibraryGeneration();
        if (transferLibrarySearch) {
          _pendingLibrarySearch = libraryQuery;
          _isSearchingLibrary = true;
        }
      }
    }

    if (needsImmediateNotify) {
      setState(advanceGenerations);
    } else {
      advanceGenerations();
    }

    final entityFuture = _captureFuture(
      () => service.getEntityImages(entityId),
    );
    final candidatesFuture = _captureFuture(
      () => service.listImages(
        entityId: entityId,
        offset: 0,
        limit: collectionLimit,
        search: _toSearchParam(collectionQuery),
      ),
    );
    final libraryFuture = refreshLibrary
        ? _captureFuture(
            () => service.listImages(
              offset: 0,
              limit: refreshLimit!,
              search: _toSearchParam(libraryQuery!),
            ),
          )
        : null;

    final _SettledResult<List<ImageAsset>> entityRes;
    final _SettledResult<ImagePage> candidatesRes;
    final _SettledResult<ImagePage>? libraryRes;
    if (libraryFuture != null) {
      (entityRes, candidatesRes, libraryRes) = await (
        entityFuture,
        candidatesFuture,
        libraryFuture,
      ).wait;
    } else {
      (entityRes, candidatesRes) = await (entityFuture, candidatesFuture).wait;
      libraryRes = null;
    }
    if (!mounted || initialSeq != _initialFetchSeq) return;

    final applyEntity = entitySeq == _entityFetchSeq;
    final applyCollection = collectionSeq == _collectionFetchSeq;
    final applyLibrary = libraryRes != null && librarySeq == _libraryFetchSeq;

    Object? firstLiveError;
    if (applyEntity && entityRes.hasError) {
      firstLiveError ??= entityRes.error;
    }
    if (applyCollection && candidatesRes.hasError) {
      firstLiveError ??= candidatesRes.error;
    }
    if (applyLibrary && libraryRes.hasError) {
      firstLiveError ??= libraryRes.error;
    }

    if (applyEntity || applyCollection || applyLibrary) {
      setState(() {
        if (applyEntity && !entityRes.hasError) {
          _entityImages = entityRes.value!;
        }
        if (applyCollection) {
          if (transferCollectionSearch) {
            _pendingCollectionSearch = null;
            _isSearchingCollection = false;
          }
          if (!candidatesRes.hasError) {
            final page = candidatesRes.value!;
            _collectionImages = page.items;
            _collectionTotal = page.total;
            _collectionHasMore = page.hasMore;
            _collectionNextOffset = _nextOffsetForPage(page);
            _collectionSearch = collectionQuery;
          }
        }
        if (applyLibrary && libraryRes != null) {
          if (transferLibrarySearch) {
            _pendingLibrarySearch = null;
            _isSearchingLibrary = false;
          }
          if (!libraryRes.hasError) {
            final page = libraryRes.value!;
            _libraryImages = page.items;
            _libraryTotal = page.total;
            _libraryHasMore = page.hasMore;
            _libraryNextOffset = _nextOffsetForPage(page);
            _librarySearch = libraryQuery!;
          }
        }
        if (firstLiveError == null && _errorSeq == errorSeqAtStart) {
          _errorMessage = null;
        }
      });
    }

    if (firstLiveError != null) {
      throw firstLiveError;
    }
  }

  Future<void> _loadMoreCollectionImages() async {
    if (_isLoadingMoreCollection ||
        !_collectionHasMore ||
        _isSearchingCollection ||
        _isMutating ||
        _isInitialLoading) {
      return;
    }
    final service = widget.musicService;
    final entityId = widget.entityId;
    final initialSeq = _initialFetchSeq;
    final seq = _collectionFetchSeq;
    final requestOffset = _collectionNextOffset;
    final searchParam = _toSearchParam(_collectionSearch);
    setState(() {
      _isLoadingMoreCollection = true;
      _errorMessage = null;
    });

    final res = await _captureFuture(
      () => service.listImages(
        entityId: entityId,
        offset: requestOffset,
        limit: _pageSize,
        search: searchParam,
      ),
    );
    if (!mounted ||
        initialSeq != _initialFetchSeq ||
        seq != _collectionFetchSeq) {
      return;
    }
    if (res.hasError) {
      setState(() {
        _setErrorMessage('Failed to load more collection images: ${res.error}');
        _isLoadingMoreCollection = false;
      });
      return;
    }

    final nextPage = res.value!;
    final existingHashes = _collectionImages.map((e) => e.imageHash).toSet();
    final merged = <ImageAsset>[
      ..._collectionImages,
      for (final item in nextPage.items)
        if (existingHashes.add(item.imageHash)) item,
    ];
    final rawNextOffset = _nextOffsetForPage(nextPage);
    final advanced =
        nextPage.items.isNotEmpty && rawNextOffset > _collectionNextOffset;

    setState(() {
      _collectionImages = merged;
      _collectionTotal = nextPage.total;
      _collectionHasMore = nextPage.hasMore && advanced;
      if (advanced) {
        _collectionNextOffset = rawNextOffset;
      }
      _isLoadingMoreCollection = false;
    });
  }

  Future<void> _loadMoreLibraryImages() async {
    if (_isLoadingMoreLibrary ||
        !_libraryHasMore ||
        _isSearchingLibrary ||
        _isMutating ||
        _isInitialLoading) {
      return;
    }
    final service = widget.musicService;
    final initialSeq = _initialFetchSeq;
    final seq = _libraryFetchSeq;
    final requestOffset = _libraryNextOffset;
    final searchParam = _toSearchParam(_librarySearch);
    setState(() {
      _isLoadingMoreLibrary = true;
      _errorMessage = null;
    });

    final res = await _captureFuture(
      () => service.listImages(
        offset: requestOffset,
        limit: _pageSize,
        search: searchParam,
      ),
    );
    if (!mounted || initialSeq != _initialFetchSeq || seq != _libraryFetchSeq) {
      return;
    }
    if (res.hasError) {
      setState(() {
        _setErrorMessage('Failed to load more library images: ${res.error}');
        _isLoadingMoreLibrary = false;
      });
      return;
    }

    final nextPage = res.value!;
    final existingHashes = _libraryImages.map((e) => e.imageHash).toSet();
    final merged = <ImageAsset>[
      ..._libraryImages,
      for (final item in nextPage.items)
        if (existingHashes.add(item.imageHash)) item,
    ];
    final rawNextOffset = _nextOffsetForPage(nextPage);
    final advanced =
        nextPage.items.isNotEmpty && rawNextOffset > _libraryNextOffset;

    setState(() {
      _libraryImages = merged;
      _libraryTotal = nextPage.total;
      _libraryHasMore = nextPage.hasMore && advanced;
      if (advanced) {
        _libraryNextOffset = rawNextOffset;
      }
      _isLoadingMoreLibrary = false;
    });
  }

  Future<void> _uploadAndSetRole({
    required String role,
    required bool replaceRole,
  }) async {
    if (_isMutating || _isInitialLoading) return;
    final service = widget.musicService;
    final entityId = widget.entityId;
    final initialSeq = _initialFetchSeq;
    var notified = false;
    void notifyChangedIfCurrent() {
      if (!notified && mounted && initialSeq == _initialFetchSeq) {
        notified = true;
        widget.onChanged?.call();
      }
    }

    setState(() {
      _isMutating = true;
      _errorMessage = null;
    });

    try {
      String? selectedPath;
      if (widget.onPickImageFile != null) {
        selectedPath = await widget.onPickImageFile!();
      } else {
        final statusPicker =
            widget.onPickImageFileWithStatus ?? pickImageFileWithStatus;
        final result = await statusPicker();
        if (!mounted || initialSeq != _initialFetchSeq) return;
        if (!result.pickerAvailable) {
          setState(() {
            _isMutating = false;
            _setErrorMessage('File picker is not available on this platform.');
          });
          return;
        }
        selectedPath = result.path;
      }
      if (!mounted || initialSeq != _initialFetchSeq) return;
      if (selectedPath == null || selectedPath.trim().isEmpty) {
        setState(() => _isMutating = false);
        return;
      }

      final ingested = await service.ingestImage(selectedPath.trim());
      if (!mounted || initialSeq != _initialFetchSeq) return;

      await service.setEntityImage(
        entityId: entityId,
        imageHash: ingested.imageHash,
        role: role,
        replaceRole: replaceRole,
      );
      notifyChangedIfCurrent();
      if (!mounted || initialSeq != _initialFetchSeq) return;

      await _refreshAfterMutation(
        service: service,
        entityId: entityId,
        initialSeq: initialSeq,
        refreshLibrary: true,
      );
      if (!mounted || initialSeq != _initialFetchSeq) return;

      setState(() {
        _isMutating = false;
        _pickingLibraryForSlot = null;
      });
    } catch (e) {
      if (!mounted || initialSeq != _initialFetchSeq) return;
      setState(() {
        _isMutating = false;
        _setErrorMessage('Failed to upload image: $e');
      });
    }
  }

  Future<void> _assignExistingImage({
    required ImageAsset image,
    required String role,
    required bool replaceRole,
  }) async {
    if (_isMutating || _isInitialLoading) return;
    final service = widget.musicService;
    final entityId = widget.entityId;
    final initialSeq = _initialFetchSeq;
    setState(() {
      _isMutating = true;
      _errorMessage = null;
    });

    try {
      await service.setEntityImage(
        entityId: entityId,
        imageHash: image.imageHash,
        role: role,
        replaceRole: replaceRole,
      );
      if (!mounted || initialSeq != _initialFetchSeq) return;
      widget.onChanged?.call();
      if (!mounted || initialSeq != _initialFetchSeq) return;

      await _refreshAfterMutation(
        service: service,
        entityId: entityId,
        initialSeq: initialSeq,
      );
      if (!mounted || initialSeq != _initialFetchSeq) return;

      setState(() {
        _isMutating = false;
        _pickingLibraryForSlot = null;
      });
    } catch (e) {
      if (!mounted || initialSeq != _initialFetchSeq) return;
      setState(() {
        _isMutating = false;
        _setErrorMessage('Failed to set artwork: $e');
      });
    }
  }

  Future<void> _resetPrimaryToAuto() async {
    if (_isMutating || _isInitialLoading || _customPrimaryImage == null) return;
    final service = widget.musicService;
    final entityId = widget.entityId;
    final initialSeq = _initialFetchSeq;
    var mutated = false;
    var refreshStarted = false;
    setState(() {
      _isMutating = true;
      _errorMessage = null;
    });

    try {
      final activePrimaryRoles = _primaryRoles
          .where((r) => _imagesForRole(r).isNotEmpty)
          .toList(growable: false);
      final rolesToUnlink = activePrimaryRoles.isEmpty
          ? <String>[_primaryRole]
          : activePrimaryRoles;
      for (final role in rolesToUnlink) {
        final removed = await service.unlinkEntityImage(
          entityId: entityId,
          role: role,
        );
        if (!mounted || initialSeq != _initialFetchSeq) return;
        if (removed > 0 && !mutated) {
          mutated = true;
          widget.onChanged?.call();
          if (!mounted || initialSeq != _initialFetchSeq) return;
        }
      }

      refreshStarted = true;
      await _refreshAfterMutation(
        service: service,
        entityId: entityId,
        initialSeq: initialSeq,
      );
      if (!mounted || initialSeq != _initialFetchSeq) return;

      setState(() => _isMutating = false);
    } catch (e) {
      if (mutated &&
          !refreshStarted &&
          mounted &&
          initialSeq == _initialFetchSeq) {
        try {
          await _refreshAfterMutation(
            service: service,
            entityId: entityId,
            initialSeq: initialSeq,
          );
        } catch (_) {}
      }
      if (!mounted || initialSeq != _initialFetchSeq) return;
      setState(() {
        _isMutating = false;
        _setErrorMessage('Failed to reset cover: $e');
      });
    }
  }

  Future<void> _unlinkRoleImage({
    required ImageAsset image,
    required String role,
  }) async {
    if (_isMutating || _isInitialLoading) return;
    final service = widget.musicService;
    final entityId = widget.entityId;
    final initialSeq = _initialFetchSeq;
    setState(() {
      _isMutating = true;
      _errorMessage = null;
    });

    try {
      final removed = await service.unlinkEntityImage(
        entityId: entityId,
        imageHash: image.imageHash,
        role: role,
      );
      if (!mounted || initialSeq != _initialFetchSeq) return;
      if (removed > 0) {
        widget.onChanged?.call();
        if (!mounted || initialSeq != _initialFetchSeq) return;
      }

      await _refreshAfterMutation(
        service: service,
        entityId: entityId,
        initialSeq: initialSeq,
      );
      if (!mounted || initialSeq != _initialFetchSeq) return;

      setState(() => _isMutating = false);
    } catch (e) {
      if (!mounted || initialSeq != _initialFetchSeq) return;
      setState(() {
        _isMutating = false;
        _setErrorMessage('Failed to unlink image: $e');
      });
    }
  }

  void _handleClose() {
    if (widget.onClose != null) {
      widget.onClose!();
    } else {
      Navigator.maybeOf(context)?.pop();
    }
  }

  IconData get _placeholderIcon {
    switch (_normalizedEntityType) {
      case 'artist':
        return LucideIcons.user;
      case 'album':
        return LucideIcons.disc3;
      case 'playlist':
        return LucideIcons.listMusic;
      case 'tag':
        return LucideIcons.tag;
      case 'work':
        return LucideIcons.layers;
      case 'track':
      default:
        return LucideIcons.music;
    }
  }

  String _formatCountLabel({
    required int loaded,
    required int total,
    required bool hasMore,
  }) {
    if (total <= 0) return '';
    if (hasMore) return '$loaded of $total';
    return total == 1 ? '1 image' : '$total images';
  }

  String _formatTileTooltip(ImageAsset image) {
    final label = image.sourceLabel?.trim();
    final dims = (image.width > 0 && image.height > 0)
        ? '${image.width} × ${image.height}'
        : null;
    if (label != null && label.isNotEmpty) {
      return dims != null ? '$label · $dims' : label;
    }
    return dims ?? image.shortImageHash;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final maxBodyHeight = (screenHeight - 240.0).clamp(140.0, 560.0);

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): _handleClose,
      },
      child: Focus(
        autofocus: true,
        child: Center(
          key: const Key('cover_manager_dialog'),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 660.0),
            child: LyraDialog(
              onClose: _handleClose,
              title: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Cover & Images',
                      style: LyraTypography.h3(tokens),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (_isMutating) ...[
                    const SizedBox(width: LyraSpacing.sm),
                    const SizedBox(
                      width: 14.0,
                      height: 14.0,
                      child: LyraSpinner(size: 14.0),
                    ),
                  ],
                ],
              ),
              description: Text(
                widget.entityTitle,
                style: LyraTypography.muted(tokens),
                overflow: TextOverflow.ellipsis,
              ),
              actions: [
                LyraButton.primary(
                  key: const Key('cover_manager_done_button'),
                  size: LyraButtonSize.sm,
                  onPressed: _handleClose,
                  child: const Text('Done'),
                ),
              ],
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildTabSwitcher(tokens),
                  if (_errorMessage != null) ...[
                    const SizedBox(height: LyraSpacing.sm),
                    _buildErrorBanner(tokens, _errorMessage!),
                  ],
                  const SizedBox(height: LyraSpacing.md),
                  SizedBox(
                    height: maxBodyHeight,
                    child: _isInitialLoading
                        ? const Center(child: LyraSpinner())
                        : _activeTab == _CoverManagerTab.primary
                        ? _buildPrimaryTab(tokens)
                        : _buildRolesTab(tokens),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTabSwitcher(LyraThemeTokens tokens) {
    return _CoverSegmentedControl<_CoverManagerTab>(
      trackKey: const Key('cover_manager_tab_track'),
      selected: _activeTab,
      tokens: tokens,
      options: const [
        _SegmentedTabOption(
          value: _CoverManagerTab.primary,
          label: 'Primary Cover',
          segmentKey: Key('cover_manager_tab_primary'),
        ),
        _SegmentedTabOption(
          value: _CoverManagerTab.roles,
          label: 'Roles & Gallery',
          segmentKey: Key('cover_manager_tab_roles'),
        ),
      ],
      onChanged: (next) {
        if (_activeTab != next) {
          setState(() {
            _activeTab = next;
            _pickingLibraryForSlot = null;
          });
        }
      },
    );
  }

  Widget _buildErrorBanner(LyraThemeTokens tokens, String message) {
    return Container(
      key: const Key('cover_manager_error_banner'),
      padding: const EdgeInsets.symmetric(
        horizontal: LyraSpacing.md,
        vertical: LyraSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: tokens.destructive.withValues(alpha: 0.1),
        borderRadius: LyraRadius.mdRadius,
        border: Border.all(color: tokens.destructive.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(LucideIcons.circleAlert, size: 15.0, color: tokens.destructive),
          const SizedBox(width: LyraSpacing.sm),
          Expanded(
            child: Text(
              message,
              style: LyraTypography.small(
                tokens,
              ).copyWith(color: tokens.destructive),
            ),
          ),
          Semantics(
            button: true,
            label: 'Dismiss error',
            child: GestureDetector(
              key: const Key('cover_manager_error_dismiss'),
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _errorMessage = null),
              child: Padding(
                padding: const EdgeInsets.all(4.0),
                child: Icon(
                  LucideIcons.x,
                  size: 14.0,
                  color: tokens.destructive,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPrimaryTab(LyraThemeTokens tokens) {
    final customPrimary = _customPrimaryImage;
    final previewImage = _effectivePrimaryPreview;
    final statusLabel = customPrimary != null ? 'Custom Cover' : 'Automatic';

    final isCollection = _activeSource == _ImageBrowserSource.collection;
    final activeItems = isCollection ? _collectionImages : _libraryImages;
    final activeTotal = isCollection ? _collectionTotal : _libraryTotal;
    final activeHasMore = isCollection ? _collectionHasMore : _libraryHasMore;
    final activeLoadingMore = isCollection
        ? _isLoadingMoreCollection
        : _isLoadingMoreLibrary;
    final countLabel = _formatCountLabel(
      loaded: activeItems.length,
      total: activeTotal,
      hasMore: activeHasMore,
    );

    final headerSliver = SliverToBoxAdapter(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Current cover preview and primary actions
          Container(
            padding: const EdgeInsets.all(LyraSpacing.md),
            decoration: BoxDecoration(
              color: tokens.card,
              borderRadius: LyraRadius.lgRadius,
              border: Border.all(color: tokens.border),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isCompact = constraints.maxWidth < 360.0;
                final actionButtons = Wrap(
                  spacing: LyraSpacing.sm,
                  runSpacing: LyraSpacing.sm,
                  children: [
                    LyraButton.primary(
                      key: const Key('cover_manager_upload_primary_button'),
                      size: LyraButtonSize.sm,
                      leading: const Icon(LucideIcons.upload, size: 14.0),
                      onPressed: _isMutating
                          ? null
                          : () => _uploadAndSetRole(
                              role: _primaryRole,
                              replaceRole: true,
                            ),
                      child: const Text('Upload Image'),
                    ),
                    LyraButton.outline(
                      key: const Key('cover_manager_reset_auto_button'),
                      size: LyraButtonSize.sm,
                      leading: const Icon(LucideIcons.rotateCcw, size: 14.0),
                      onPressed: (_isMutating || customPrimary == null)
                          ? null
                          : _resetPrimaryToAuto,
                      child: const Text('Reset to Auto'),
                    ),
                  ],
                );

                final statusDetails = Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      statusLabel,
                      key: const Key('cover_manager_status_label'),
                      style: LyraTypography.h4(tokens),
                    ),
                    const SizedBox(height: LyraSpacing.xs),
                    Text(
                      previewImage != null &&
                              previewImage.width > 0 &&
                              previewImage.height > 0
                          ? '${previewImage.width} × ${previewImage.height}'
                          : (customPrimary != null
                                ? customPrimary.shortImageHash
                                : 'Derived from tracks when available'),
                      style: LyraTypography.muted(tokens),
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (!isCompact) ...[
                      const SizedBox(height: LyraSpacing.md),
                      actionButtons,
                    ],
                  ],
                );

                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        _buildCoverThumbnail(
                          tokens: tokens,
                          image: previewImage,
                          size: isCompact ? 56.0 : 76.0,
                          borderRadius: LyraRadius.mdRadius,
                        ),
                        const SizedBox(width: LyraSpacing.md),
                        Expanded(child: statusDetails),
                      ],
                    ),
                    if (isCompact) ...[
                      const SizedBox(height: LyraSpacing.sm),
                      actionButtons,
                    ],
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: LyraSpacing.md),

          // Source switcher + count
          LayoutBuilder(
            builder: (context, constraints) {
              final compactHeader = constraints.maxWidth < 380.0;
              final sourceSwitcher =
                  _CoverSegmentedControl<_ImageBrowserSource>(
                    trackKey: const Key('cover_manager_source_track'),
                    selected: _activeSource,
                    tokens: tokens,
                    options: [
                      _SegmentedTabOption(
                        value: _ImageBrowserSource.collection,
                        label: 'This Collection ($_collectionTotal)',
                        segmentKey: const Key(
                          'cover_manager_source_collection',
                        ),
                      ),
                      _SegmentedTabOption(
                        value: _ImageBrowserSource.library,
                        label: 'All Library ($_libraryTotal)',
                        segmentKey: const Key('cover_manager_source_library'),
                      ),
                    ],
                    onChanged: (next) {
                      if (_activeSource != next) {
                        setState(() => _activeSource = next);
                        if (_primaryGridScrollController.hasClients) {
                          _primaryGridScrollController.jumpTo(0.0);
                        }
                      }
                    },
                  );

              if (compactHeader) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    sourceSwitcher,
                    if (countLabel.isNotEmpty) ...[
                      const SizedBox(height: LyraSpacing.xs),
                      Align(
                        alignment: Alignment.centerRight,
                        child: Text(
                          countLabel,
                          key: const Key('cover_manager_browser_count'),
                          style: LyraTypography.muted(tokens),
                        ),
                      ),
                    ],
                  ],
                );
              }

              return Row(
                children: [
                  Expanded(child: sourceSwitcher),
                  if (countLabel.isNotEmpty) ...[
                    const SizedBox(width: LyraSpacing.md),
                    Text(
                      countLabel,
                      key: const Key('cover_manager_browser_count'),
                      style: LyraTypography.muted(tokens),
                    ),
                  ],
                ],
              );
            },
          ),
          const SizedBox(height: LyraSpacing.sm),

          // Search input
          _buildSearchField(tokens),
          const SizedBox(height: LyraSpacing.sm),
        ],
      ),
    );

    return _buildVirtualizedImageGrid(
      tokens: tokens,
      controller: _primaryGridScrollController,
      headerSliver: headerSliver,
      items: activeItems,
      hasMore: activeHasMore,
      isSearching: isCollection ? _isSearchingCollection : _isSearchingLibrary,
      isLoadingMore: activeLoadingMore,
      onLoadMore: isCollection
          ? _loadMoreCollectionImages
          : _loadMoreLibraryImages,
      activeHash: customPrimary?.imageHash,
      keyPrefix: isCollection
          ? 'cover_manager_candidate'
          : 'cover_manager_library',
      emptyMessage:
          (isCollection ? _collectionSearch : _librarySearch).isNotEmpty
          ? 'No images match "${isCollection ? _collectionSearch : _librarySearch}".'
          : (isCollection
                ? 'No candidate covers found in collection tracks.'
                : 'No images in library yet.'),
      onSelect: (image) => _assignExistingImage(
        image: image,
        role: _primaryRole,
        replaceRole: true,
      ),
    );
  }

  Widget _buildSearchField(LyraThemeTokens tokens) {
    return LyraInput(
      key: const Key('cover_manager_search_input'),
      controller: _searchController,
      placeholder: 'Search by title, album, artist, or hash...',
      leading: Icon(LucideIcons.search, size: 14.0, color: tokens.textMuted),
      trailing: _searchController.text.isNotEmpty
          ? Semantics(
              button: true,
              label: 'Clear search',
              child: GestureDetector(
                key: const Key('cover_manager_search_clear_button'),
                behavior: HitTestBehavior.opaque,
                onTap: _clearSearch,
                child: Padding(
                  padding: const EdgeInsets.all(2.0),
                  child: Icon(
                    LucideIcons.x,
                    size: 14.0,
                    color: tokens.textMuted,
                  ),
                ),
              ),
            )
          : null,
      onChanged: _onSearchChanged,
    );
  }

  Widget _buildRolesTab(LyraThemeTokens tokens) {
    final pickingSlot = _pickingLibraryForSlot;
    if (pickingSlot != null) {
      return _buildInlineRoleLibraryPicker(tokens, pickingSlot);
    }

    final slots = _roleSlots;
    return ListView.separated(
      controller: _rolesListScrollController,
      itemCount: slots.length,
      separatorBuilder: (_, _) => const SizedBox(height: LyraSpacing.md),
      itemBuilder: (context, index) => _buildRoleSlotCard(tokens, slots[index]),
    );
  }

  Widget _buildRoleSlotCard(LyraThemeTokens tokens, _ArtworkRoleSlot slot) {
    final attached = _imagesForRole(slot.role);

    return Container(
      key: Key('cover_manager_role_slot_${slot.role}'),
      padding: const EdgeInsets.all(LyraSpacing.md),
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: LyraRadius.lgRadius,
        border: Border.all(color: tokens.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: LyraSpacing.sm,
            runSpacing: LyraSpacing.xs,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(slot.label, style: LyraTypography.h4(tokens)),
                  if (attached.isNotEmpty) ...[
                    const SizedBox(width: LyraSpacing.sm),
                    Text(
                      '${attached.length}',
                      style: LyraTypography.muted(tokens),
                    ),
                  ],
                ],
              ),
              Wrap(
                spacing: LyraSpacing.xs,
                runSpacing: LyraSpacing.xs,
                children: [
                  LyraButton.outline(
                    key: Key('cover_manager_role_upload_${slot.role}'),
                    size: LyraButtonSize.sm,
                    leading: const Icon(LucideIcons.upload, size: 14.0),
                    onPressed: _isMutating
                        ? null
                        : () => _uploadAndSetRole(
                            role: slot.role,
                            replaceRole: slot.replaceRole,
                          ),
                    child: const Text('Upload'),
                  ),
                  LyraButton.ghost(
                    key: Key('cover_manager_role_pick_library_${slot.role}'),
                    size: LyraButtonSize.sm,
                    leading: const Icon(LucideIcons.images, size: 14.0),
                    onPressed: _isMutating
                        ? null
                        : () => setState(() => _pickingLibraryForSlot = slot),
                    child: const Text('Library'),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: LyraSpacing.sm),
          if (attached.isEmpty)
            Text('Not set', style: LyraTypography.muted(tokens))
          else
            Wrap(
              spacing: LyraSpacing.sm,
              runSpacing: LyraSpacing.sm,
              children: [
                for (final img in attached)
                  _buildAttachedRoleTile(
                    tokens: tokens,
                    slot: slot,
                    image: img,
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildAttachedRoleTile({
    required LyraThemeTokens tokens,
    required _ArtworkRoleSlot slot,
    required ImageAsset image,
  }) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        _buildCoverThumbnail(
          tokens: tokens,
          image: image,
          size: 72.0,
          borderRadius: LyraRadius.mdRadius,
        ),
        Positioned(
          top: 4.0,
          right: 4.0,
          child: LyraTooltip(
            message: 'Unlink image',
            child: Semantics(
              button: true,
              label: 'Unlink image from ${slot.label}',
              child: MouseRegion(
                cursor: _isMutating
                    ? SystemMouseCursors.basic
                    : SystemMouseCursors.click,
                child: GestureDetector(
                  key: Key(
                    'cover_manager_unlink_${slot.role}_${image.imageHash}',
                  ),
                  behavior: HitTestBehavior.opaque,
                  onTap: _isMutating
                      ? null
                      : () => _unlinkRoleImage(image: image, role: slot.role),
                  child: Container(
                    width: 22.0,
                    height: 22.0,
                    decoration: BoxDecoration(
                      color: tokens.background.withValues(alpha: 0.85),
                      borderRadius: LyraRadius.fullRadius,
                      border: Border.all(color: tokens.border),
                    ),
                    child: Icon(LucideIcons.x, size: 12.0, color: tokens.text),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildInlineRoleLibraryPicker(
    LyraThemeTokens tokens,
    _ArtworkRoleSlot slot,
  ) {
    final existingForSlot = _imagesForRole(slot.role);
    final activeHash = existingForSlot.length == 1
        ? existingForSlot.first.imageHash
        : null;
    final countLabel = _formatCountLabel(
      loaded: _libraryImages.length,
      total: _libraryTotal,
      hasMore: _libraryHasMore,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            LyraButton.ghost(
              key: const Key('cover_manager_role_picker_back_button'),
              size: LyraButtonSize.sm,
              leading: const Icon(LucideIcons.arrowLeft, size: 14.0),
              onPressed: () => setState(() => _pickingLibraryForSlot = null),
              child: const Text('Back'),
            ),
            const SizedBox(width: LyraSpacing.sm),
            Expanded(
              child: Text(
                'Select Library Image for ${slot.label}',
                style: LyraTypography.h4(tokens),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (countLabel.isNotEmpty) ...[
              const SizedBox(width: LyraSpacing.sm),
              Text(countLabel, style: LyraTypography.muted(tokens)),
            ],
          ],
        ),
        const SizedBox(height: LyraSpacing.sm),
        _buildSearchField(tokens),
        const SizedBox(height: LyraSpacing.sm),
        Expanded(
          child: _buildVirtualizedImageGrid(
            tokens: tokens,
            controller: _roleGridScrollController,
            items: _libraryImages,
            hasMore: _libraryHasMore,
            isSearching: _isSearchingLibrary,
            isLoadingMore: _isLoadingMoreLibrary,
            onLoadMore: _loadMoreLibraryImages,
            activeHash: activeHash,
            keyPrefix: 'cover_manager_role_library',
            emptyMessage: _librarySearch.isNotEmpty
                ? 'No images match "$_librarySearch".'
                : 'No images in library yet.',
            onSelect: (image) => _assignExistingImage(
              image: image,
              role: slot.role,
              replaceRole: slot.replaceRole,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildVirtualizedImageGrid({
    required LyraThemeTokens tokens,
    required ScrollController controller,
    Widget? headerSliver,
    required List<ImageAsset> items,
    required bool hasMore,
    required bool isSearching,
    required bool isLoadingMore,
    required VoidCallback onLoadMore,
    required String? activeHash,
    required String keyPrefix,
    required String emptyMessage,
    required ValueChanged<ImageAsset> onSelect,
  }) {
    final List<Widget> bodySlivers;
    if (isSearching) {
      bodySlivers = const [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: LyraSpacing.xl),
            child: Center(child: LyraSpinner()),
          ),
        ),
      ];
    } else if (items.isEmpty) {
      bodySlivers = [
        SliverToBoxAdapter(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: LyraSpacing.lg),
              child: Text(
                emptyMessage,
                key: const Key('cover_manager_grid_empty'),
                style: LyraTypography.muted(tokens),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      ];
    } else {
      bodySlivers = [
        SliverGrid(
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 88.0,
            mainAxisSpacing: LyraSpacing.sm,
            crossAxisSpacing: LyraSpacing.sm,
            childAspectRatio: 1.0,
          ),
          delegate: SliverChildBuilderDelegate((context, index) {
            final img = items[index];
            return _buildSelectableImageTile(
              key: Key('${keyPrefix}_${img.imageHash}'),
              tokens: tokens,
              image: img,
              isSelected: activeHash != null && activeHash == img.imageHash,
              onTap: _isMutating ? null : () => onSelect(img),
            );
          }, childCount: items.length),
        ),
        if (hasMore)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(
                top: LyraSpacing.md,
                bottom: LyraSpacing.xs,
              ),
              child: Center(
                child: LyraButton.outline(
                  key: const Key('cover_manager_load_more_button'),
                  size: LyraButtonSize.sm,
                  onPressed: (isLoadingMore || _isMutating || _isInitialLoading)
                      ? null
                      : onLoadMore,
                  child: isLoadingMore
                      ? const SizedBox(
                          width: 14.0,
                          height: 14.0,
                          child: LyraSpinner(size: 14.0),
                        )
                      : const Text('Load More'),
                ),
              ),
            ),
          ),
      ];
    }

    return CustomScrollView(
      key: Key('${keyPrefix}_grid'),
      controller: controller,
      slivers: [?headerSliver, ...bodySlivers],
    );
  }

  Widget _buildSelectableImageTile({
    required Key key,
    required LyraThemeTokens tokens,
    required ImageAsset image,
    required bool isSelected,
    required VoidCallback? onTap,
  }) {
    final tooltipText = _formatTileTooltip(image);

    return LyraTooltip(
      message: tooltipText,
      child: Semantics(
        button: true,
        selected: isSelected,
        label: 'Select image $tooltipText',
        child: MouseRegion(
          cursor: onTap == null
              ? SystemMouseCursors.basic
              : SystemMouseCursors.click,
          child: GestureDetector(
            key: key,
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: LyraRadius.mdRadius,
                border: Border.all(
                  color: isSelected ? tokens.ring : tokens.border,
                  width: isSelected ? 2.0 : 1.0,
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.all(2.0),
                child: _buildCoverThumbnail(
                  tokens: tokens,
                  image: image,
                  size: 76.0,
                  borderRadius: LyraRadius.smRadius,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCoverThumbnail({
    required LyraThemeTokens tokens,
    required ImageAsset? image,
    required double size,
    required BorderRadius borderRadius,
  }) {
    final parsedColor = image?.parsedDominantColor;
    final fallbackColor = parsedColor ?? tokens.muted;
    final iconColor = parsedColor != null
        ? bestContrastForeground(parsedColor).withValues(alpha: 0.75)
        : tokens.textMuted;
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: fallbackColor,
        borderRadius: borderRadius,
        border: Border.all(color: tokens.borderSubtle),
      ),
      alignment: Alignment.center,
      child: Icon(_placeholderIcon, size: size * 0.34, color: iconColor),
    );

    return LyraLocalImage(
      filePath: image?.filePath,
      width: size,
      height: size,
      borderRadius: borderRadius,
      isMockMode: widget.isMockMode,
      fallback: fallback,
    );
  }
}

@immutable
class _SegmentedTabOption<T> {
  final T value;
  final String label;
  final Key segmentKey;

  const _SegmentedTabOption({
    required this.value,
    required this.label,
    required this.segmentKey,
  });
}

/// High-contrast segmented control matching [LibraryViewModeToggle] in both
/// Light and Dark appearances, with hover feedback and keyboard focus ring.
class _CoverSegmentedControl<T> extends StatelessWidget {
  final Key trackKey;
  final T selected;
  final LyraThemeTokens tokens;
  final List<_SegmentedTabOption<T>> options;
  final ValueChanged<T> onChanged;

  const _CoverSegmentedControl({
    required this.trackKey,
    required this.selected,
    required this.tokens,
    required this.options,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      key: trackKey,
      decoration: BoxDecoration(
        color: tokens.isDark ? LyraColors.charcoal950 : LyraColors.zinc100,
        borderRadius: BorderRadius.circular(7.0),
        border: Border.all(color: tokens.border, width: 1.0),
      ),
      child: Padding(
        padding: const EdgeInsets.all(2.0),
        child: Row(
          children: [
            for (var i = 0; i < options.length; i++) ...[
              if (i > 0) const SizedBox(width: 2.0),
              Expanded(
                child: _SegmentedTextButton(
                  key: options[i].segmentKey,
                  label: options[i].label,
                  isSelected: selected == options[i].value,
                  tokens: tokens,
                  onTap: () {
                    if (selected != options[i].value) {
                      onChanged(options[i].value);
                    }
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SegmentedTextButton extends StatefulWidget {
  final String label;
  final bool isSelected;
  final LyraThemeTokens tokens;
  final VoidCallback onTap;

  const _SegmentedTextButton({
    super.key,
    required this.label,
    required this.isSelected,
    required this.tokens,
    required this.onTap,
  });

  @override
  State<_SegmentedTextButton> createState() => _SegmentedTextButtonState();
}

class _SegmentedTextButtonState extends State<_SegmentedTextButton> {
  late final FocusNode _focusNode;
  bool _isHovered = false;
  bool _isFocused = false;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode(debugLabel: widget.label);
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final perf =
        LyraDesignSystemScope.maybeOf(context)?.performance ??
        const LyraPerformanceConfig.high();

    final bgColor = widget.isSelected
        ? (tokens.isDark ? LyraColors.charcoal750 : tokens.background)
        : (_isHovered
              ? (tokens.isDark
                    ? LyraColors.charcoal850
                    : LyraColors.zinc200.withValues(alpha: 0.6))
              : (tokens.isDark
                    ? LyraColors.charcoal950.withValues(alpha: 0.0)
                    : tokens.background.withValues(alpha: 0.0)));
    final borderColor = _isFocused
        ? tokens.ring
        : (widget.isSelected
              ? (tokens.isDark ? LyraColors.charcoal700 : tokens.border)
              : tokens.border.withValues(alpha: 0.0));
    final fgColor = widget.isSelected || _isHovered || _isFocused
        ? tokens.text
        : tokens.textMuted;
    final shadows = widget.isSelected
        ? perf.shadows([
            BoxShadow(
              color:
                  (tokens.isDark ? LyraColors.charcoal950 : LyraColors.zinc950)
                      .withValues(alpha: 0.08),
              blurRadius: 2.0,
              offset: const Offset(0, 1),
            ),
          ])
        : null;

    return Semantics(
      button: true,
      selected: widget.isSelected,
      label: widget.label,
      onTap: widget.onTap,
      child: FocusableActionDetector(
        focusNode: _focusNode,
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (hovered) {
          if (_isHovered != hovered) {
            setState(() => _isHovered = hovered);
          }
        },
        onShowFocusHighlight: (focused) {
          if (_isFocused != focused) {
            setState(() => _isFocused = focused);
          }
        },
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onTap();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            height: 28.0,
            padding: const EdgeInsets.symmetric(horizontal: LyraSpacing.sm),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(5.0),
              border: Border.all(
                color: borderColor,
                width: _isFocused ? 1.5 : 1.0,
              ),
              boxShadow: shadows,
            ),
            child: Text(
              widget.label,
              style: LyraTypography.small(tokens).copyWith(
                color: fgColor,
                fontWeight: widget.isSelected
                    ? FontWeight.w600
                    : FontWeight.w500,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ),
    );
  }
}
