// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../core/bridge/lyra_bridge.dart';
import '../design_system/factory/lyra_design_system_scope.dart';
import '../design_system/tokens/lyra_tokens.dart';
import '../features/models/cover_tile_set.dart';
import '../features/models/image_asset.dart';
import 'lyra_local_image.dart';

/// Structural layout pattern chosen for a collection cover mosaic.
enum MosaicLayoutKind {
  /// No cover images available; render the fallback widget.
  empty,

  /// Single full-bleed cover image (`1×1`).
  single,

  /// Asymmetric 3-tile split (1 large left tile + 2 stacked right tiles) for
  /// square-ish containers with exactly 3 distinct covers (zero duplicates).
  asymmetricThree,

  /// Uniform `cols × rows` grid of distinct cover tiles.
  grid,
}

/// Pure, immutable layout specification returned by [computeMosaicGrid].
@immutable
class MosaicGridSpec {
  final MosaicLayoutKind kind;
  final int cols;
  final int rows;
  final int tileCount;

  const MosaicGridSpec({
    required this.kind,
    required this.cols,
    required this.rows,
    required this.tileCount,
  });

  const MosaicGridSpec.empty()
    : kind = MosaicLayoutKind.empty,
      cols = 0,
      rows = 0,
      tileCount = 0;

  const MosaicGridSpec.single()
    : kind = MosaicLayoutKind.single,
      cols = 1,
      rows = 1,
      tileCount = 1;

  bool get isEmpty => kind == MosaicLayoutKind.empty;
  bool get isSingle => kind == MosaicLayoutKind.single;
  bool get isAsymmetricThree => kind == MosaicLayoutKind.asymmetricThree;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MosaicGridSpec &&
        other.kind == kind &&
        other.cols == cols &&
        other.rows == rows &&
        other.tileCount == tileCount;
  }

  @override
  int get hashCode => Object.hash(kind, cols, rows, tileCount);

  @override
  String toString() {
    return 'MosaicGridSpec('
        'kind: ${kind.name}, '
        'cols: $cols, '
        'rows: $rows, '
        'tileCount: $tileCount'
        ')';
  }
}

/// Computes an aspect-ratio-adaptive mosaic grid specification for a container
/// of [size] holding [imageCount] distinct images.
///
/// Guarantees:
/// - `imageCount <= 0` returns [MosaicGridSpec.empty].
/// - `imageCount == 1` (or degenerate / tiny container sizes) returns
///   [MosaicGridSpec.single].
/// - Never repeats an image (`tileCount <= imageCount`).
/// - Keeps each tile as close to `1:1` square as possible while respecting
///   [minTileExtent] and capping typical cards (`<= 260px`) cleanly at `2×2`
///   for 2D square grids.
MosaicGridSpec computeMosaicGrid(
  Size size,
  int imageCount, {
  double minTileExtent = 28.0,
}) {
  if (imageCount <= 0) {
    return const MosaicGridSpec.empty();
  }
  if (imageCount == 1 ||
      !size.width.isFinite ||
      !size.height.isFinite ||
      size.width <= 0 ||
      size.height <= 0) {
    return const MosaicGridSpec.single();
  }

  final safeMin = minTileExtent > 0 ? minTileExtent : 1.0;
  final maxCols = (size.width / safeMin).floor().clamp(1, 4);
  final maxRows = (size.height / safeMin).floor().clamp(1, 4);
  if (maxCols == 1 && maxRows == 1) {
    return const MosaicGridSpec.single();
  }

  final aspectRatio = size.width / size.height;
  final isSquareish = aspectRatio >= 0.72 && aspectRatio <= 1.38;

  // Square-ish containers with exactly 3 distinct images use an asymmetric
  // 1-left + 2-right split so every tile is unique with zero duplicates.
  if (imageCount == 3 && isSquareish && maxCols >= 2 && maxRows >= 2) {
    return const MosaicGridSpec(
      kind: MosaicLayoutKind.asymmetricThree,
      cols: 2,
      rows: 2,
      tileCount: 3,
    );
  }

  final isTypicalCard = math.max(size.width, size.height) <= 260.0;
  final maxTargetTiles = (isTypicalCard && isSquareish) ? 4 : 9;
  final effectiveTarget = math.min(imageCount, maxTargetTiles);

  int bestCols = 1;
  int bestRows = 1;
  double bestScore = double.infinity;

  for (var cols = 1; cols <= maxCols; cols++) {
    for (var rows = 1; rows <= maxRows; rows++) {
      final total = cols * rows;
      if (total < 2 || total > imageCount || total > 9) continue;
      if (isTypicalCard && cols >= 3 && rows >= 3) continue;

      final tileWidth = size.width / cols;
      final tileHeight = size.height / rows;
      final tileAR = tileWidth / tileHeight;
      final logErr = math.log(tileAR).abs();
      final fillRatio = (total / effectiveTarget).clamp(0.0, 1.0);
      final score = (logErr * logErr) + 0.60 * (1.0 - fillRatio);

      final isStrictlyBetter = score < bestScore - 1e-6;
      final isTie = (score - bestScore).abs() <= 1e-6;
      bool winsTie = false;
      if (isTie) {
        if (aspectRatio >= 1.0) {
          winsTie =
              cols > bestCols ||
              (cols == bestCols && total > bestCols * bestRows);
        } else {
          winsTie =
              rows > bestRows ||
              (rows == bestRows && total > bestCols * bestRows);
        }
      }

      if (isStrictlyBetter || winsTie) {
        bestScore = score;
        bestCols = cols;
        bestRows = rows;
      }
    }
  }

  if (bestScore == double.infinity) {
    return const MosaicGridSpec.single();
  }

  return MosaicGridSpec(
    kind: MosaicLayoutKind.grid,
    cols: bestCols,
    rows: bestRows,
    tileCount: bestCols * bestRows,
  );
}

/// Asynchronous collection cover mosaic widget backed by `GetCollectionCoverTiles`.
///
/// Renders:
/// - [fallback] when empty, unavailable, on Web, or in mock mode.
/// - Single full-bleed cover when [CoverTileMode.custom] is returned.
/// - Aspect-ratio-adaptive multi-tile mosaic separated by crisp `1px`
///   `tokens.borderSubtle` dividers when [CoverTileMode.mosaic] is returned.
///
/// Subscribes to [revisionListenable] (e.g. `musicService.coverRevision`) so any
/// cover mutation immediately refreshes the rendered mosaic.
class LyraCoverMosaic extends StatefulWidget {
  /// Stable cache/entity key (e.g. `playlist:pl-001` or `tag:tag-001`).
  final String? entityKey;

  /// Async resolver returning the entity's [CoverTileSet].
  final Future<CoverTileSet> Function()? loader;

  /// Fallback widget rendered while loading or when no cover art is available.
  final Widget fallback;

  /// Optional listenable (e.g. `musicService.coverRevision`) that triggers a
  /// fresh load whenever cover art or collection membership changes.
  final Listenable? revisionListenable;

  final double? width;
  final double? height;
  final BorderRadiusGeometry? borderRadius;
  final double minTileExtent;
  final String? semanticLabel;
  final bool? isMockMode;
  final bool allowInMockMode;

  const LyraCoverMosaic({
    super.key,
    required this.entityKey,
    required this.loader,
    required this.fallback,
    this.revisionListenable,
    this.width,
    this.height,
    this.borderRadius,
    this.minTileExtent = 28.0,
    this.semanticLabel,
    this.isMockMode,
    this.allowInMockMode = false,
  });

  @override
  State<LyraCoverMosaic> createState() => _LyraCoverMosaicState();
}

class _LyraCoverMosaicState extends State<LyraCoverMosaic> {
  CoverTileSet? _tileSet;
  int _callId = 0;
  bool _pendingRevisionReload = false;

  @override
  void initState() {
    super.initState();
    widget.revisionListenable?.addListener(_onRevisionChanged);
    _loadTiles();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_pendingRevisionReload && TickerMode.valuesOf(context).enabled) {
      _pendingRevisionReload = false;
      _loadTiles();
    }
  }

  void _onRevisionChanged() {
    if (!mounted) return;
    if (!TickerMode.valuesOf(context).enabled) {
      _pendingRevisionReload = true;
      return;
    }
    _pendingRevisionReload = false;
    _loadTiles();
  }

  @override
  void didUpdateWidget(covariant LyraCoverMosaic oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revisionListenable != widget.revisionListenable) {
      oldWidget.revisionListenable?.removeListener(_onRevisionChanged);
      widget.revisionListenable?.addListener(_onRevisionChanged);
    }
    final keyChanged = oldWidget.entityKey != widget.entityKey;
    final mockModeChanged = oldWidget.isMockMode != widget.isMockMode;
    final allowMockChanged =
        oldWidget.allowInMockMode != widget.allowInMockMode;
    final loaderAdded = oldWidget.loader == null && widget.loader != null;
    final loaderRemoved = oldWidget.loader != null && widget.loader == null;
    if (keyChanged ||
        mockModeChanged ||
        allowMockChanged ||
        loaderAdded ||
        loaderRemoved) {
      if (keyChanged || mockModeChanged || loaderRemoved) {
        _tileSet = null;
      }
      _loadTiles();
    }
  }

  @override
  void dispose() {
    widget.revisionListenable?.removeListener(_onRevisionChanged);
    super.dispose();
  }

  void _loadTiles() {
    final key = widget.entityKey;
    final loader = widget.loader;
    final effectiveMockMode =
        widget.isMockMode ?? LyraBridge.instance.isMockMode;

    if (kIsWeb ||
        (effectiveMockMode && !widget.allowInMockMode) ||
        key == null ||
        key.isEmpty ||
        loader == null) {
      ++_callId;
      if (_tileSet != null) {
        setState(() {
          _tileSet = null;
        });
      }
      return;
    }

    final callId = ++_callId;
    loader()
        .then((result) {
          if (!mounted || callId != _callId) return;
          if (result != _tileSet) {
            setState(() {
              _tileSet = result;
            });
          }
        })
        .catchError((_) {
          if (!mounted || callId != _callId) return;
          if (_tileSet != null) {
            setState(() {
              _tileSet = null;
            });
          }
        });
  }

  List<ImageAsset> _deduplicatedTiles(List<ImageAsset> rawTiles) {
    final seen = <String>{};
    final result = <ImageAsset>[];
    for (final tile in rawTiles) {
      final path = tile.filePath?.trim();
      if (path == null || path.isEmpty) continue;
      final dedupKey = tile.imageHash.isNotEmpty ? tile.imageHash : path;
      if (seen.add(dedupKey)) {
        result.add(tile);
      }
    }
    return result;
  }

  Widget _buildTile(
    ImageAsset image, {
    required double width,
    required double height,
    required LyraThemeTokens tokens,
  }) {
    final safeW = width.isFinite && width > 0 ? width : null;
    final safeH = height.isFinite && height > 0 ? height : null;
    return LyraLocalImage(
      filePath: image.filePath,
      width: safeW,
      height: safeH,
      fit: BoxFit.cover,
      isMockMode: widget.isMockMode,
      allowInMockMode: widget.allowInMockMode,
      fallback: Container(
        width: safeW,
        height: safeH,
        color: image.parsedDominantColor ?? tokens.secondary,
      ),
    );
  }

  Widget _buildMosaicLayout(
    BuildContext context,
    Size size,
    List<ImageAsset> tiles,
    LyraThemeTokens tokens,
  ) {
    final spec = computeMosaicGrid(
      size,
      tiles.length,
      minTileExtent: widget.minTileExtent,
    );
    if (spec.isEmpty || tiles.isEmpty) {
      return widget.fallback;
    }

    if (spec.isSingle) {
      return _buildTile(
        tiles.first,
        width: size.width,
        height: size.height,
        tokens: tokens,
      );
    }

    const dividerThickness = 1.0;
    final dividerColor = tokens.borderSubtle;

    if (spec.isAsymmetricThree && tiles.length >= 3) {
      final halfWidth = math.max(1.0, (size.width - dividerThickness) / 2.0);
      final halfHeight = math.max(1.0, (size.height - dividerThickness) / 2.0);
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _buildTile(
              tiles[0],
              width: halfWidth,
              height: size.height,
              tokens: tokens,
            ),
          ),
          Container(width: dividerThickness, color: dividerColor),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _buildTile(
                    tiles[1],
                    width: halfWidth,
                    height: halfHeight,
                    tokens: tokens,
                  ),
                ),
                Container(height: dividerThickness, color: dividerColor),
                Expanded(
                  child: _buildTile(
                    tiles[2],
                    width: halfWidth,
                    height: halfHeight,
                    tokens: tokens,
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    final tileWidth = math.max(
      1.0,
      (size.width - (spec.cols - 1) * dividerThickness) / spec.cols,
    );
    final tileHeight = math.max(
      1.0,
      (size.height - (spec.rows - 1) * dividerThickness) / spec.rows,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var r = 0; r < spec.rows; r++) ...[
          if (r > 0) Container(height: dividerThickness, color: dividerColor),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var c = 0; c < spec.cols; c++) ...[
                  if (c > 0)
                    Container(width: dividerThickness, color: dividerColor),
                  Expanded(
                    child: _buildTile(
                      tiles[r * spec.cols + c],
                      width: tileWidth,
                      height: tileHeight,
                      tokens: tokens,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens =
        LyraDesignSystemScope.maybeOf(context)?.tokens ??
        LyraThemeTokens.dark();
    final tileSet = _tileSet;

    Widget content;
    if (tileSet == null || tileSet.isEmpty) {
      content = widget.fallback;
    } else if (tileSet.isCustom &&
        tileSet.primary != null &&
        (tileSet.primary!.filePath?.trim().isNotEmpty ?? false)) {
      content = LayoutBuilder(
        builder: (context, constraints) {
          final w =
              widget.width ??
              (constraints.hasBoundedWidth ? constraints.maxWidth : null);
          final h =
              widget.height ??
              (constraints.hasBoundedHeight ? constraints.maxHeight : null);
          return LyraLocalImage(
            filePath: tileSet.primary!.filePath,
            width: w,
            height: h,
            fit: BoxFit.cover,
            semanticLabel: widget.semanticLabel,
            isMockMode: widget.isMockMode,
            allowInMockMode: widget.allowInMockMode,
            fallback: widget.fallback,
          );
        },
      );
    } else {
      final usableTiles = _deduplicatedTiles(tileSet.tiles);
      if (usableTiles.isEmpty) {
        content = widget.fallback;
      } else {
        content = LayoutBuilder(
          builder: (context, constraints) {
            final w =
                widget.width ??
                (constraints.hasBoundedWidth ? constraints.maxWidth : 0.0);
            final h =
                widget.height ??
                (constraints.hasBoundedHeight ? constraints.maxHeight : 0.0);
            return _buildMosaicLayout(context, Size(w, h), usableTiles, tokens);
          },
        );
      }
    }

    if (widget.semanticLabel != null) {
      content = Semantics(
        image: true,
        label: widget.semanticLabel,
        child: content,
      );
    }

    if (widget.borderRadius != null) {
      content = ClipRRect(borderRadius: widget.borderRadius!, child: content);
    }

    if (widget.width != null || widget.height != null) {
      content = SizedBox(
        width: widget.width,
        height: widget.height,
        child: content,
      );
    }

    return RepaintBoundary(child: content);
  }
}
