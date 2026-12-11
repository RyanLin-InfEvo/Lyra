// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../core/bridge/lyra_bridge.dart';
import '../design_system/factory/lyra_design_system_scope.dart';
import '../features/models/image_asset.dart';
import '../platform/local_image.dart';

/// Platform-safe local filesystem image widget.
///
/// Uses conditional imports (`ui/lib/platform/local_image.dart`) so Flutter Web
/// builds never reference `dart:io` or `Image.file`. On desktop, renders the
/// image from disk when not in mock mode (unless [allowInMockMode] is true) and
/// the file exists; otherwise safely renders [fallback].
///
/// Designed for reuse across cover art surfaces and the Orphan Inspection Dialog.
class LyraLocalImage extends StatelessWidget {
  final String? filePath;
  final Widget fallback;
  final double? width;
  final double? height;
  final BoxFit fit;
  final BorderRadiusGeometry? borderRadius;
  final String? semanticLabel;

  /// Optional image opacity forwarded directly to Flutter's [Image.opacity]
  /// (avoids an offscreen GPU `saveLayer`).
  final double? opacity;

  /// Optional override for mock mode detection (defaults to [LyraBridge.instance.isMockMode]).
  final bool? isMockMode;

  /// When true, allows rendering an existing local file even if the bridge is in mock mode.
  final bool allowInMockMode;

  const LyraLocalImage({
    super.key,
    required this.filePath,
    required this.fallback,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.borderRadius,
    this.semanticLabel,
    this.opacity,
    this.isMockMode,
    this.allowInMockMode = false,
  });

  int? _resolveCacheExtent(double? logicalSize, double scale) {
    if (logicalSize == null || !logicalSize.isFinite || logicalSize <= 0) {
      return null;
    }
    return (logicalSize * scale).round().clamp(1, 2048);
  }

  @override
  Widget build(BuildContext context) {
    final effectiveMockMode = isMockMode ?? LyraBridge.instance.isMockMode;
    final trimmed = filePath?.trim();
    final shouldAttemptLoad =
        !kIsWeb &&
        trimmed != null &&
        trimmed.isNotEmpty &&
        (!effectiveMockMode || allowInMockMode);

    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    final perf =
        LyraDesignSystemScope.maybeOf(context)?.performance ??
        const LyraPerformanceConfig.high();
    final scale = perf.effectiveCoverScale(dpr);
    final explicitCacheWidth = _resolveCacheExtent(width, scale);
    final explicitCacheHeight = _resolveCacheExtent(height, scale);

    final Widget content;
    if (!shouldAttemptLoad) {
      content = fallback;
    } else if (explicitCacheWidth == null && explicitCacheHeight == null) {
      content = LayoutBuilder(
        builder: (context, constraints) {
          final layoutCacheWidth = _resolveCacheExtent(
            constraints.hasBoundedWidth ? constraints.maxWidth : null,
            scale,
          );
          final layoutCacheHeight = _resolveCacheExtent(
            constraints.hasBoundedHeight ? constraints.maxHeight : null,
            scale,
          );
          return buildPlatformLocalImage(
            filePath: trimmed,
            fallback: fallback,
            width: width,
            height: height,
            cacheWidth: layoutCacheWidth,
            cacheHeight: layoutCacheHeight,
            fit: fit,
            semanticLabel: semanticLabel,
            opacity: opacity,
          );
        },
      );
    } else {
      content = buildPlatformLocalImage(
        filePath: trimmed,
        fallback: fallback,
        width: width,
        height: height,
        cacheWidth: explicitCacheWidth,
        cacheHeight: explicitCacheHeight,
        fit: fit,
        semanticLabel: semanticLabel,
        opacity: opacity,
      );
    }

    if (borderRadius != null) {
      return ClipRRect(borderRadius: borderRadius!, child: content);
    }
    return content;
  }
}

/// Asynchronous entity cover art loader backed by a [Future<ImageAsset?>] resolver.
///
/// Resolves cover art via `MusicService` (`getTrackCover`, `getAlbumCover`,
/// `getArtistCover`, `getPlaylistCover`) and renders via [LyraLocalImage],
/// with safe fallback when unavailable, on Web, or in mock mode.
class LyraCoverImage extends StatefulWidget {
  /// Stable cache/entity key (e.g. `track:trk-001`). Changing this re-triggers loading.
  final String? entityKey;

  /// Async resolver returning the entity's [ImageAsset] (with `filePath`).
  final Future<ImageAsset?> Function()? loader;

  /// Fallback widget rendered while loading or when no local image is available.
  final Widget fallback;

  final double? width;
  final double? height;
  final BoxFit fit;
  final BorderRadiusGeometry? borderRadius;
  final String? semanticLabel;
  final bool? isMockMode;

  /// Optional listenable (e.g. `musicService.coverRevision`) that triggers a
  /// fresh cover load whenever it notifies listeners.
  final Listenable? revisionListenable;

  const LyraCoverImage({
    super.key,
    required this.entityKey,
    required this.loader,
    required this.fallback,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.borderRadius,
    this.semanticLabel,
    this.isMockMode,
    this.revisionListenable,
  });

  @override
  State<LyraCoverImage> createState() => _LyraCoverImageState();
}

class _LyraCoverImageState extends State<LyraCoverImage> {
  String? _filePath;
  int _callId = 0;
  bool _pendingRevisionReload = false;

  @override
  void initState() {
    super.initState();
    widget.revisionListenable?.addListener(_onRevisionChanged);
    _loadCover();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_pendingRevisionReload && TickerMode.valuesOf(context).enabled) {
      _pendingRevisionReload = false;
      _loadCover();
    }
  }

  void _onRevisionChanged() {
    if (!mounted) return;
    if (!TickerMode.valuesOf(context).enabled) {
      _pendingRevisionReload = true;
      return;
    }
    _pendingRevisionReload = false;
    _loadCover();
  }

  @override
  void didUpdateWidget(covariant LyraCoverImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revisionListenable != widget.revisionListenable) {
      oldWidget.revisionListenable?.removeListener(_onRevisionChanged);
      widget.revisionListenable?.addListener(_onRevisionChanged);
    }
    final keyChanged = oldWidget.entityKey != widget.entityKey;
    final mockModeChanged = oldWidget.isMockMode != widget.isMockMode;
    final loaderAdded = oldWidget.loader == null && widget.loader != null;
    final loaderRemoved = oldWidget.loader != null && widget.loader == null;
    if (keyChanged || mockModeChanged || loaderAdded || loaderRemoved) {
      if (keyChanged || mockModeChanged || loaderRemoved) {
        _filePath = null;
      }
      _loadCover();
    }
  }

  @override
  void dispose() {
    widget.revisionListenable?.removeListener(_onRevisionChanged);
    super.dispose();
  }

  void _loadCover() {
    final key = widget.entityKey;
    final loader = widget.loader;
    final effectiveMockMode =
        widget.isMockMode ?? LyraBridge.instance.isMockMode;

    if (kIsWeb ||
        effectiveMockMode ||
        key == null ||
        key.isEmpty ||
        loader == null) {
      ++_callId;
      if (_filePath != null) {
        setState(() {
          _filePath = null;
        });
      }
      return;
    }

    final callId = ++_callId;
    loader()
        .then((image) {
          if (!mounted || callId != _callId) return;
          final nextPath = image?.filePath;
          if (nextPath != _filePath) {
            setState(() {
              _filePath = nextPath;
            });
          }
        })
        .catchError((_) {
          if (!mounted || callId != _callId) return;
          if (_filePath != null) {
            setState(() {
              _filePath = null;
            });
          }
        });
  }

  @override
  Widget build(BuildContext context) {
    return LyraLocalImage(
      filePath: _filePath,
      fallback: widget.fallback,
      width: widget.width,
      height: widget.height,
      fit: widget.fit,
      borderRadius: widget.borderRadius,
      semanticLabel: widget.semanticLabel,
      isMockMode: widget.isMockMode,
    );
  }
}
