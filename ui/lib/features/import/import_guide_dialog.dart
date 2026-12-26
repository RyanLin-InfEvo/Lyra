// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/material.dart' show showDialog;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../design_system/contracts/lyra_contracts.dart';
import '../../design_system/factory/lyra_design_system_scope.dart';
import '../../design_system/tokens/lyra_tokens.dart';
import '../../design_system/widgets/lyra_button.dart';
import '../../design_system/widgets/lyra_dialog.dart';
import '../../design_system/widgets/lyra_switch.dart';

/// Shows the on-demand interactive workflow guide dialog for the Import pipeline.
Future<void> showImportGuideDialog(BuildContext context) {
  final scope = LyraDesignSystemScope.of(context);
  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (dialogContext) => LyraDesignSystemScope(
      factory: scope.factory,
      tokens: scope.tokens,
      performance: scope.performance,
      themeModeNotifier: scope.themeModeNotifier,
      child: const ImportGuideDialog(),
    ),
  );
}

enum _NodeTone { primary, success, warning, neutral }

enum _PortSide { left, right, top, bottom }

@immutable
class _PortAnchor {
  final String id;
  final Offset localOffset;
  final _PortSide side;

  const _PortAnchor({
    required this.id,
    required this.localOffset,
    required this.side,
  });
}

@immutable
class _RuleGroup {
  final String heading;
  final _NodeTone tone;
  final List<String> bullets;

  const _RuleGroup({
    required this.heading,
    required this.tone,
    required this.bullets,
  });
}

@immutable
class _GuideTerm {
  final String name;
  final String summary;

  const _GuideTerm({required this.name, required this.summary});
}

@immutable
class _FlowNodeSpec {
  final String id;
  final String label;
  final String subtitle;
  final String? disabledSubtitle;
  final String title;
  final IconData icon;
  final _NodeTone tone;
  final Rect rect;
  final List<_PortAnchor> ports;
  final String summary;
  final List<_RuleGroup> ruleGroups;
  final List<String> controls;
  final List<_GuideTerm> terms;

  const _FlowNodeSpec({
    required this.id,
    required this.label,
    required this.subtitle,
    this.disabledSubtitle,
    required this.title,
    required this.icon,
    required this.tone,
    required this.rect,
    required this.ports,
    required this.summary,
    this.ruleGroups = const <_RuleGroup>[],
    this.controls = const <String>[],
    this.terms = const <_GuideTerm>[],
  });

  _PortAnchor port(String portId) {
    for (final anchor in ports) {
      if (anchor.id == portId) return anchor;
    }
    return ports.first;
  }

  Offset portPosition(String portId) {
    final anchor = port(portId);
    return rect.topLeft + anchor.localOffset;
  }
}

enum _EdgeShape { straight, elbowDownRight, elbowRightUp }

@immutable
class _FlowEdgeSpec {
  final String fromId;
  final String fromPort;
  final String toId;
  final String toPort;
  final _EdgeShape shape;
  final String? label;
  final String? triageOffLabel;
  final Offset? labelPosition;
  final _NodeTone tone;
  final bool requiresTriage;
  final bool isTriageBypass;
  final String? highlightSymbolId;

  const _FlowEdgeSpec({
    required this.fromId,
    required this.fromPort,
    required this.toId,
    required this.toPort,
    this.shape = _EdgeShape.straight,
    this.label,
    this.triageOffLabel,
    this.labelPosition,
    this.tone = _NodeTone.neutral,
    this.requiresTriage = false,
    this.isTriageBypass = false,
    this.highlightSymbolId,
  });
}

// Spacious planar left-to-right workflow canvas dimensions:
// every node title/subtitle fits without truncation, and the entire canvas
// is mouse-draggable on any viewport size.
const double _kCanvasWidth = 1246.0;
const double _kCanvasHeight = 302.0;
const double _kNodeHeight = 54.0;
const double _kPortDotRadius = 3.5;
const double _kArrowTipClearance = 6.0;

const List<_FlowNodeSpec> _kFlowNodes = <_FlowNodeSpec>[
  _FlowNodeSpec(
    id: 'stage',
    label: 'Stage Files',
    subtitle: 'Read local tags',
    title: 'Stage Files & Read-Only Probe',
    icon: LucideIcons.folderPlus,
    tone: _NodeTone.neutral,
    rect: Rect.fromLTWH(18.0, 24.0, 148.0, _kNodeHeight),
    ports: <_PortAnchor>[
      _PortAnchor(
        id: 'out',
        localOffset: Offset(148.0, 27.0),
        side: _PortSide.right,
      ),
    ],
    summary:
        'Adds local audio files or folders into a temporary staging queue and probes embedded container tags (title, artist, rawArtists, album, composer, track #) directly from disk without modifying your original files.',
    controls: <String>[
      'Add Files',
      'Add Folder',
      'Queue Path',
      'Group by Folders',
      'Retry',
      'Clear Queue',
    ],
    terms: <_GuideTerm>[
      _GuideTerm(
        name: 'Staging Queue',
        summary:
            'A temporary holding list of local paths waiting to be inspected. Removing an item only removes it from this queue.',
      ),
      _GuideTerm(
        name: 'Read-Only Probe',
        summary:
            'Reads container metadata and audio specs from disk without modifying, moving, or copying your source files.',
      ),
    ],
  ),
  _FlowNodeSpec(
    id: 'tier0',
    label: 'Tier 0 Gate',
    subtitle: 'Clean vs. dirty',
    title: 'Tier 0 Gate — How Dirty Data Is Decided',
    icon: LucideIcons.shieldCheck,
    tone: _NodeTone.success,
    rect: Rect.fromLTWH(194.0, 24.0, 148.0, _kNodeHeight),
    ports: <_PortAnchor>[
      _PortAnchor(
        id: 'in',
        localOffset: Offset(0.0, 27.0),
        side: _PortSide.left,
      ),
      _PortAnchor(
        id: 'clean',
        localOffset: Offset(148.0, 27.0),
        side: _PortSide.right,
      ),
      _PortAnchor(
        id: 'dirty',
        localOffset: Offset(74.0, _kNodeHeight),
        side: _PortSide.bottom,
      ),
    ],
    summary:
        'Runs instant offline rules on every track and matches names against your Known Library Context (existing Artists and Artist_Alias records). Clean tracks skip AI completely (\$0); only dirty or ambiguous tracks continue to AI routing.',
    ruleGroups: <_RuleGroup>[
      _RuleGroup(
        heading: 'Auto-Clean (Skips AI Completely)',
        tone: _NodeTone.success,
        bullets: <String>[
          'Title is present with no feat./ft./featuring markers and no YouTube/streaming noise.',
          'Artist matches an existing canonical Artist.name or a single unique Artist_Alias (no canonical-vs-alias conflict), OR uses clean native multi-value tags (rawArtists ≥ 2) with no dirty delimiters or brackets.',
          'No composer cross-field alias hint requiring disambiguation.',
        ],
      ),
      _RuleGroup(
        heading: 'Flagged as Dirty (Routes to AI)',
        tone: _NodeTone.warning,
        bullets: <String>[
          'Missing title or artist tag.',
          'YouTube / streaming noise: "Official Music Video", "Official MV", "[Lyrics]", or artist "- Topic" suffix (standalone hyphens like "Yo-Yo Ma" are never treated as noise).',
          'Collaboration markers (feat. / ft. / featuring) or conservative delimiters (, & / x 、 ， ； ／ ×) that could be a band name or multiple artists.',
          'Bracket / role noise (parentheses, brackets, "CV:"), explicit semicolon splits (;), or adjacent duplicate tokens.',
          'Ambiguous alias (matches ≥ 2 artists), canonical-vs-alias conflict, or an artist not yet in your library.',
        ],
      ),
    ],
    controls: <String>['Run Tier 0', 'Scope'],
    terms: <_GuideTerm>[
      _GuideTerm(
        name: 'Known Library Context',
        summary:
            'Existing canonical artists, aliases, albums, and works already in your Lyra database, used to verify clean matches and prevent duplicate artists.',
      ),
    ],
  ),
  _FlowNodeSpec(
    id: 'adaptive_router',
    label: 'Adaptive Router',
    subtitle: 'Sample & decide',
    disabledSubtitle: 'Direct to Tier 2',
    title: 'Adaptive Router — Sampling & Bypass Formula',
    icon: LucideIcons.split,
    tone: _NodeTone.warning,
    rect: Rect.fromLTWH(372.0, 122.0, 166.0, _kNodeHeight),
    ports: <_PortAnchor>[
      _PortAnchor(
        id: 'in',
        localOffset: Offset(0.0, 27.0),
        side: _PortSide.left,
      ),
      _PortAnchor(
        id: 'triage',
        localOffset: Offset(166.0, 27.0),
        side: _PortSide.right,
      ),
      _PortAnchor(
        id: 'bypass',
        localOffset: Offset(83.0, _kNodeHeight),
        side: _PortSide.bottom,
      ),
    ],
    summary:
        'Groups dirty candidates by folder (up to 3 levels deep) so one messy download folder does not distort a clean album. Hover or click any symbol to highlight it across nodes (Shift/Ctrl+click to multi-select).',
    controls: <String>[
      'Group by Folders',
      'Bypass Threshold',
      'Est. Batch Cost',
      'Triage',
      'Parser',
    ],
  ),
  _FlowNodeSpec(
    id: 'tier1_triage',
    label: 'Tier 1 Triage',
    subtitle: 'Fast AI filter',
    disabledSubtitle: 'Skipped (Off)',
    title: 'Tier 1 Triage — Fast Batch Screening',
    icon: LucideIcons.filter,
    tone: _NodeTone.primary,
    rect: Rect.fromLTWH(648.0, 122.0, 148.0, _kNodeHeight),
    ports: <_PortAnchor>[
      _PortAnchor(
        id: 'in',
        localOffset: Offset(0.0, 27.0),
        side: _PortSide.left,
      ),
      _PortAnchor(
        id: 'clean',
        localOffset: Offset(148.0, 27.0),
        side: _PortSide.right,
      ),
      _PortAnchor(
        id: 'dirty',
        localOffset: Offset(74.0, _kNodeHeight),
        side: _PortSide.bottom,
      ),
    ],
    summary:
        'Screens remaining tracks with the lightweight Triage model in chunks of 50–100 (default 75). Tracks marked clean skip Tier 2 completely; only tracks marked needs_parse continue to Tier 2.',
    controls: <String>['Triage', 'Cancel'],
    terms: <_GuideTerm>[
      _GuideTerm(
        name: 'Compact Triage Payload',
        summary:
            'Sends only lightweight text fields (id, path, artist, title, album) to minimize token cost. If a chunk fails or returns invalid JSON, Lyra conservatively routes that chunk to Tier 2 so dirty tracks are never dropped.',
      ),
    ],
  ),
  _FlowNodeSpec(
    id: 'tier2_parser',
    label: 'Tier 2 Parser',
    subtitle: 'Structured LLM',
    title: 'Tier 2 Parser — Full Metadata Extraction',
    icon: LucideIcons.sparkles,
    tone: _NodeTone.primary,
    rect: Rect.fromLTWH(648.0, 224.0, 148.0, _kNodeHeight),
    ports: <_PortAnchor>[
      _PortAnchor(
        id: 'in_bypass',
        localOffset: Offset(0.0, 27.0),
        side: _PortSide.left,
      ),
      _PortAnchor(
        id: 'in_triage',
        localOffset: Offset(74.0, 0.0),
        side: _PortSide.top,
      ),
      _PortAnchor(
        id: 'out',
        localOffset: Offset(148.0, 27.0),
        side: _PortSide.right,
      ),
    ],
    summary:
        'Parses dirty tracks in chunks of 10–20 (default 15) into structured titles, albums, works, ordered multi-artist credits with roles, and alias suggestions, grounded with Top-K matches from your Known Library Context.',
    controls: <String>['Parser', 'Parse with AI', 'Re-run', 'Est. Batch Cost'],
    terms: <_GuideTerm>[
      _GuideTerm(
        name: 'SHA-256 Cache & Top-K Grounding',
        summary:
            'Identical (model, track tags, path, grounding) inputs hit a local cache with zero API calls. Anti-hallucination guards reject invented UUIDs or invalid roles.',
      ),
      _GuideTerm(
        name: 'Budget Circuit Breaker',
        summary:
            'Enforces maxTotalCalls (default 200) and maxEstimatedUsd (default \$5.00) before every API call so runaway batches stop safely.',
      ),
    ],
  ),
  _FlowNodeSpec(
    id: 'review',
    label: 'Diff Review',
    subtitle: 'Compare & edit',
    title: 'Diff Review & Overrides',
    icon: LucideIcons.slidersHorizontal,
    tone: _NodeTone.neutral,
    rect: Rect.fromLTWH(848.0, 24.0, 148.0, _kNodeHeight),
    ports: <_PortAnchor>[
      _PortAnchor(
        id: 'in_tier0',
        localOffset: Offset(0.0, 27.0),
        side: _PortSide.left,
      ),
      _PortAnchor(
        id: 'in_tier1',
        localOffset: Offset(46.0, _kNodeHeight),
        side: _PortSide.bottom,
      ),
      _PortAnchor(
        id: 'in_tier2',
        localOffset: Offset(104.0, _kNodeHeight),
        side: _PortSide.bottom,
      ),
      _PortAnchor(
        id: 'out',
        localOffset: Offset(148.0, 27.0),
        side: _PortSide.right,
      ),
    ],
    summary:
        'Clean tracks from Tier 0, clean tracks from Tier 1, and parsed proposals from Tier 2 all converge here. Compare Raw Tags side-by-side with Proposed DB Fields, edit with library autocomplete, and pick which tracks to include.',
    controls: <String>[
      'Include in Import',
      'Select All / Clear',
      'Revert to Raw Tag',
      'Artists Role Menu',
      'Detected Aliases',
    ],
    terms: <_GuideTerm>[
      _GuideTerm(
        name: 'Four-Layer Overrides',
        summary:
            'Approved values written on import: Title & Track #, Album, Work, plus ordered Artists (with roles) and checked Alias records.',
      ),
    ],
  ),
  _FlowNodeSpec(
    id: 'commit',
    label: 'Save to Library',
    subtitle: 'CAS & SQLite',
    title: 'Save Approved Tracks to Library',
    icon: LucideIcons.database,
    tone: _NodeTone.success,
    rect: Rect.fromLTWH(1068.0, 24.0, 160.0, _kNodeHeight),
    ports: <_PortAnchor>[
      _PortAnchor(
        id: 'in',
        localOffset: Offset(0.0, 27.0),
        side: _PortSide.left,
      ),
    ],
    summary:
        'Only tracks marked Include in Import are written into Lyra’s bit-perfect CAS Audio Pool and SQLite database when you click Import Approved.',
    controls: <String>['Import Approved', 'Cancel', 'Clear Completed'],
    terms: <_GuideTerm>[
      _GuideTerm(
        name: 'CAS Audio Pool',
        summary:
            'Content-Addressed Storage deduplicated by content hash without modifying your original audio files.',
      ),
      _GuideTerm(
        name: 'SQLite Library Commit',
        summary:
            'Persists approved tracks, albums, works, multi-artist credits, and checked artist aliases into your local Lyra database.',
      ),
    ],
  ),
];

// Every edge and label position is placed in open canvas space so no arrow,
// arrowhead, or pill label crosses or collides with any node card.
const List<_FlowEdgeSpec> _kFlowEdges = <_FlowEdgeSpec>[
  // 1. Stage Files -> Tier 0 Gate
  _FlowEdgeSpec(fromId: 'stage', fromPort: 'out', toId: 'tier0', toPort: 'in'),
  // 2. Tier 0 Gate (Clean) -> Diff Review (top express lane)
  _FlowEdgeSpec(
    fromId: 'tier0',
    fromPort: 'clean',
    toId: 'review',
    toPort: 'in_tier0',
    label: 'Clean · skip AI',
    labelPosition: Offset(595.0, 51.0),
    tone: _NodeTone.success,
  ),
  // 3. Tier 0 Gate (Dirty) -> Adaptive Router
  _FlowEdgeSpec(
    fromId: 'tier0',
    fromPort: 'dirty',
    toId: 'adaptive_router',
    toPort: 'in',
    shape: _EdgeShape.elbowDownRight,
    label: 'Dirty',
    labelPosition: Offset(318.0, 149.0),
    tone: _NodeTone.warning,
  ),
  // 4. Adaptive Router (Low dirty) -> Tier 1 Triage
  _FlowEdgeSpec(
    fromId: 'adaptive_router',
    fromPort: 'triage',
    toId: 'tier1_triage',
    toPort: 'in',
    label: 'Low dirty',
    labelPosition: Offset(590.0, 149.0),
    tone: _NodeTone.primary,
    requiresTriage: true,
  ),
  // 5. Adaptive Router (N < 30 or High dirty / Triage off) -> Tier 2 Parser
  _FlowEdgeSpec(
    fromId: 'adaptive_router',
    fromPort: 'bypass',
    toId: 'tier2_parser',
    toPort: 'in_bypass',
    shape: _EdgeShape.elbowDownRight,
    label: 'N < 30 or high dirty',
    triageOffLabel: 'Triage off · all N',
    labelPosition: Offset(548.0, 251.0),
    tone: _NodeTone.warning,
    isTriageBypass: true,
    highlightSymbolId: 'N',
  ),
  // 6. Tier 1 Triage (Dirty) -> Tier 2 Parser
  _FlowEdgeSpec(
    fromId: 'tier1_triage',
    fromPort: 'dirty',
    toId: 'tier2_parser',
    toPort: 'in_triage',
    label: 'Dirty',
    labelPosition: Offset(754.0, 198.0),
    tone: _NodeTone.warning,
    requiresTriage: true,
  ),
  // 7. Tier 1 Triage (Clean) -> Diff Review
  _FlowEdgeSpec(
    fromId: 'tier1_triage',
    fromPort: 'clean',
    toId: 'review',
    toPort: 'in_tier1',
    shape: _EdgeShape.elbowRightUp,
    label: 'Clean',
    labelPosition: Offset(842.0, 149.0),
    tone: _NodeTone.success,
    requiresTriage: true,
  ),
  // 8. Tier 2 Parser -> Diff Review
  _FlowEdgeSpec(
    fromId: 'tier2_parser',
    fromPort: 'out',
    toId: 'review',
    toPort: 'in_tier2',
    shape: _EdgeShape.elbowRightUp,
    label: 'Proposals',
    labelPosition: Offset(870.0, 251.0),
    tone: _NodeTone.primary,
  ),
  // 9. Diff Review -> Save to Library
  _FlowEdgeSpec(
    fromId: 'review',
    fromPort: 'out',
    toId: 'commit',
    toPort: 'in',
    label: 'Approved',
    labelPosition: Offset(1032.0, 34.0),
    tone: _NodeTone.success,
  ),
];

Color _toneColor(LyraThemeTokens tokens, _NodeTone tone) {
  switch (tone) {
    case _NodeTone.primary:
      return tokens.primary;
    case _NodeTone.success:
      return tokens.success;
    case _NodeTone.warning:
      return tokens.warning;
    case _NodeTone.neutral:
      return tokens.textMuted;
  }
}

/// Deterministic, high-contrast per-symbol accent color so multiple variables
/// can be highlighted simultaneously without visual ambiguity in Light or Dark mode.
Color _symbolAccentColor(LyraThemeTokens tokens, String symbolId) {
  final isDark = tokens.isDark;
  switch (symbolId) {
    case 'd':
      return isDark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB);
    case 'p_bypass':
      return isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706);
    case 'r':
      return isDark ? const Color(0xFFA78BFA) : const Color(0xFF7C3AED);
    case 'delta':
      return isDark ? const Color(0xFFFB7185) : const Color(0xFFE11D48);
    case 'N':
      return isDark ? const Color(0xFF2DD4BF) : const Color(0xFF0D9488);
    case 'n':
      return isDark ? const Color(0xFF34D399) : const Color(0xFF059669);
    case 'k':
      return isDark ? const Color(0xFFFB923C) : const Color(0xFFEA580C);
    case 'R':
      return isDark ? const Color(0xFF818CF8) : const Color(0xFF4F46E5);
    case 'c_d':
      return isDark ? const Color(0xFF22D3EE) : const Color(0xFF0891B2);
    case 'c_p':
      return isDark ? const Color(0xFFE879F9) : const Color(0xFFC026D3);
    default:
      return tokens.ring;
  }
}

/// Shared InheritedWidget enabling VS Code-style synchronized multi-symbol
/// highlighting across all LaTeX formulas, prose explanations, and canvas edge labels.
class _MathHighlightScope extends InheritedWidget {
  final String? hoveredSymbolId;
  final Set<String> pinnedSymbolIds;
  final void Function(String symbolId) onEnterSymbol;
  final void Function(String symbolId) onExitSymbol;
  final void Function(String symbolId, {required bool multiSelect}) onTapSymbol;

  const _MathHighlightScope({
    required this.hoveredSymbolId,
    required this.pinnedSymbolIds,
    required this.onEnterSymbol,
    required this.onExitSymbol,
    required this.onTapSymbol,
    required super.child,
  });

  bool isPinned(String symbolId) => pinnedSymbolIds.contains(symbolId);

  bool isHighlighted(String symbolId) =>
      hoveredSymbolId == symbolId || pinnedSymbolIds.contains(symbolId);

  static _MathHighlightScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<_MathHighlightScope>();
  }

  @override
  bool updateShouldNotify(covariant _MathHighlightScope oldWidget) {
    if (oldWidget.hoveredSymbolId != hoveredSymbolId) return true;
    if (oldWidget.pinnedSymbolIds.length != pinnedSymbolIds.length) return true;
    return !oldWidget.pinnedSymbolIds.containsAll(pinnedSymbolIds);
  }
}

/// Interactive n8n-style workflow guide explaining Lyra's Import pipeline,
/// dirty-data detection rules, adaptive triage routing formulas, and controls.
class ImportGuideDialog extends StatefulWidget {
  const ImportGuideDialog({super.key});

  @override
  State<ImportGuideDialog> createState() => _ImportGuideDialogState();
}

class _ImportGuideDialogState extends State<ImportGuideDialog> {
  int _selectedNodeIndex = 0;
  bool _privacyExpanded = false;
  bool _privacyFocused = false;

  // Interactive Tier 1 Triage simulation toggle on the canvas.
  bool _triageEnabled = true;

  // VS Code-style synchronized multi-symbol highlighting state.
  String? _hoveredSymbolId;
  Set<String> _pinnedSymbolIds = const <String>{};

  // Interactive canvas pan state (relative to resting centered/left alignment).
  Offset _panOffset = Offset.zero;
  bool _isPanning = false;
  double _lastViewportWidth = _kCanvasWidth;

  Set<String> get _activeSymbolIds => <String>{
    ..._pinnedSymbolIds,
    ?_hoveredSymbolId,
  };

  void _selectNode(int index) {
    if (index < 0 || index >= _kFlowNodes.length) return;
    if (_selectedNodeIndex == index) return;
    setState(() {
      _selectedNodeIndex = index;
      _hoveredSymbolId = null;
      _ensureNodeVisibleInViewport(_kFlowNodes[index]);
    });
  }

  void _handleEnterSymbol(String symbolId) {
    if (_hoveredSymbolId != symbolId) {
      setState(() => _hoveredSymbolId = symbolId);
    }
  }

  void _handleExitSymbol(String symbolId) {
    if (_hoveredSymbolId == symbolId) {
      setState(() => _hoveredSymbolId = null);
    }
  }

  void _handleTapSymbol(String symbolId, {required bool multiSelect}) {
    setState(() {
      if (multiSelect) {
        final next = Set<String>.of(_pinnedSymbolIds);
        if (!next.remove(symbolId)) {
          next.add(symbolId);
        } else if (_hoveredSymbolId == symbolId) {
          _hoveredSymbolId = null;
        }
        _pinnedSymbolIds = Set<String>.unmodifiable(next);
      } else {
        if (_pinnedSymbolIds.length == 1 &&
            _pinnedSymbolIds.contains(symbolId)) {
          _pinnedSymbolIds = const <String>{};
          if (_hoveredSymbolId == symbolId) {
            _hoveredSymbolId = null;
          }
        } else {
          _pinnedSymbolIds = Set<String>.unmodifiable(<String>{symbolId});
        }
      }
    });
  }

  Offset _baseCanvasOffset(double viewportWidth) {
    if (viewportWidth >= _kCanvasWidth) {
      return Offset((viewportWidth - _kCanvasWidth) * 0.5, 0.0);
    }
    return Offset.zero;
  }

  Offset _clampPanOffset(Offset raw, double viewportWidth) {
    final base = _baseCanvasOffset(viewportWidth);
    const edgeSlackX = 48.0;
    const edgeSlackY = 24.0;
    final double minTx;
    final double maxTx;
    if (viewportWidth >= _kCanvasWidth) {
      minTx = base.dx - edgeSlackX;
      maxTx = base.dx + edgeSlackX;
    } else {
      minTx = (viewportWidth - _kCanvasWidth) - edgeSlackX;
      maxTx = edgeSlackX;
    }
    final clampedX = (base.dx + raw.dx).clamp(minTx, maxTx) - base.dx;
    final clampedY = raw.dy.clamp(-edgeSlackY, edgeSlackY);
    return Offset(clampedX, clampedY);
  }

  void _ensureNodeVisibleInViewport(_FlowNodeSpec node) {
    if (_lastViewportWidth >= _kCanvasWidth) return;
    final base = _baseCanvasOffset(_lastViewportWidth);
    final currentOriginX = base.dx + _panOffset.dx;
    final nodeLeftInView = currentOriginX + node.rect.left;
    final nodeRightInView = currentOriginX + node.rect.right;
    const margin = 24.0;
    if (nodeLeftInView >= margin &&
        nodeRightInView <= _lastViewportWidth - margin) {
      return;
    }
    final desiredOriginX = (_lastViewportWidth * 0.5) - node.rect.center.dx;
    final desiredPanX = desiredOriginX - base.dx;
    _panOffset = _clampPanOffset(
      Offset(desiredPanX, _panOffset.dy),
      _lastViewportWidth,
    );
  }

  void _handlePanStart(DragStartDetails details) {
    if (!_isPanning) {
      setState(() => _isPanning = true);
    }
  }

  void _handlePanUpdate(DragUpdateDetails details, double viewportWidth) {
    final next = _clampPanOffset(_panOffset + details.delta, viewportWidth);
    if (next != _panOffset) {
      setState(() => _panOffset = next);
    }
  }

  void _handlePanEnd(DragEndDetails details) {
    if (_isPanning) {
      setState(() => _isPanning = false);
    }
  }

  void _resetPan() {
    if (_panOffset != Offset.zero) {
      setState(() => _panOffset = Offset.zero);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = LyraDesignSystemScope.of(context).tokens;
    final viewport = MediaQuery.sizeOf(context);
    final maxDialogWidth = (viewport.width * 0.96).clamp(320.0, 1400.0);
    final maxDialogHeight = (viewport.height * 0.94).clamp(360.0, 980.0);
    final node = _kFlowNodes[_selectedNodeIndex];
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final hasCustomPan = _panOffset.distance > 1.0;

    return _MathHighlightScope(
      hoveredSymbolId: _hoveredSymbolId,
      pinnedSymbolIds: _pinnedSymbolIds,
      onEnterSymbol: _handleEnterSymbol,
      onExitSymbol: _handleExitSymbol,
      onTapSymbol: _handleTapSymbol,
      child: LyraDialog(
        key: const Key('import_guide_dialog'),
        title: const Text('How Import & Adaptive AI Work'),
        description: const Text(
          'Select any node to inspect how Lyra classifies dirty metadata and decides when to filter or parse with AI.',
        ),
        onClose: () => Navigator.of(context).pop(),
        constraints: BoxConstraints(
          maxWidth: maxDialogWidth,
          maxHeight: maxDialogHeight,
        ),
        actions: [
          LyraButton(
            key: const Key('import_guide_close_btn'),
            size: LyraButtonSize.sm,
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Done'),
          ),
        ],
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Interactive n8n-style draggable workflow canvas
              Container(
                key: const Key('import_guide_pipeline'),
                height: _kCanvasHeight,
                decoration: BoxDecoration(
                  color: tokens.surfaceElevated,
                  borderRadius: LyraRadius.mdRadius,
                  border: Border.all(color: tokens.borderSubtle),
                ),
                child: ClipRRect(
                  borderRadius: LyraRadius.mdRadius,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final viewportWidth = constraints.maxWidth.isFinite
                          ? constraints.maxWidth
                          : _kCanvasWidth;
                      _lastViewportWidth = viewportWidth;
                      final clampedPan = _clampPanOffset(
                        _panOffset,
                        viewportWidth,
                      );
                      final effectiveOrigin =
                          _baseCanvasOffset(viewportWidth) + clampedPan;

                      return MouseRegion(
                        cursor: _isPanning
                            ? SystemMouseCursors.grabbing
                            : SystemMouseCursors.grab,
                        child: GestureDetector(
                          key: const Key('import_guide_canvas_pan_area'),
                          behavior: HitTestBehavior.opaque,
                          onPanStart: _handlePanStart,
                          onPanUpdate: (details) =>
                              _handlePanUpdate(details, viewportWidth),
                          onPanEnd: _handlePanEnd,
                          onPanCancel: () {
                            if (_isPanning && mounted) {
                              setState(() => _isPanning = false);
                            }
                          },
                          child: RepaintBoundary(
                            child: Stack(
                              children: [
                                // Infinite-feeling dot grid moving with pan offset
                                Positioned.fill(
                                  child: CustomPaint(
                                    painter: _DotGridBackgroundPainter(
                                      panOffset: effectiveOrigin,
                                      tokens: tokens,
                                    ),
                                  ),
                                ),
                                // Translated workflow graph (wires -> nodes -> pill labels)
                                Positioned(
                                  left: effectiveOrigin.dx,
                                  top: effectiveOrigin.dy,
                                  width: _kCanvasWidth,
                                  height: _kCanvasHeight,
                                  child: Stack(
                                    clipBehavior: Clip.none,
                                    children: [
                                      Positioned.fill(
                                        child: CustomPaint(
                                          painter: _N8nEdgeLinesPainter(
                                            nodes: _kFlowNodes,
                                            edges: _kFlowEdges,
                                            selectedNodeId: node.id,
                                            triageEnabled: _triageEnabled,
                                            tokens: tokens,
                                          ),
                                        ),
                                      ),
                                      for (
                                        var i = 0;
                                        i < _kFlowNodes.length;
                                        i++
                                      )
                                        Positioned(
                                          left: _kFlowNodes[i].rect.left,
                                          top: _kFlowNodes[i].rect.top,
                                          width: _kFlowNodes[i].rect.width,
                                          height: _kFlowNodes[i].rect.height,
                                          child: _N8nFlowNodeCard(
                                            key: Key(
                                              'import_guide_stage_${_kFlowNodes[i].id}',
                                            ),
                                            node: _kFlowNodes[i],
                                            selected: i == _selectedNodeIndex,
                                            dimmed:
                                                !_triageEnabled &&
                                                _kFlowNodes[i].id ==
                                                    'tier1_triage',
                                            useDisabledSubtitle:
                                                !_triageEnabled &&
                                                _kFlowNodes[i]
                                                        .disabledSubtitle !=
                                                    null,
                                            tokens: tokens,
                                            onTap: () => _selectNode(i),
                                          ),
                                        ),
                                      Positioned.fill(
                                        child: IgnorePointer(
                                          child: CustomPaint(
                                            painter: _N8nEdgeLabelsPainter(
                                              edges: _kFlowEdges,
                                              selectedNodeId: node.id,
                                              triageEnabled: _triageEnabled,
                                              activeSymbolIds: _activeSymbolIds,
                                              tokens: tokens,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                // Interactive Tier 1 Triage simulation switch (bottom-left)
                                Positioned(
                                  left: LyraSpacing.sm,
                                  bottom: LyraSpacing.sm,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: LyraSpacing.sm,
                                      vertical: 5.0,
                                    ),
                                    decoration: BoxDecoration(
                                      color: tokens.card.withValues(
                                        alpha: 0.94,
                                      ),
                                      borderRadius: LyraRadius.mdRadius,
                                      border: Border.all(color: tokens.border),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          'Tier 1 Triage',
                                          style: LyraTypography.small(tokens)
                                              .copyWith(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w500,
                                                color: tokens.text,
                                              ),
                                        ),
                                        const SizedBox(width: LyraSpacing.sm),
                                        LyraSwitch(
                                          key: const Key(
                                            'import_guide_triage_toggle',
                                          ),
                                          value: _triageEnabled,
                                          onChanged: (enabled) => setState(
                                            () => _triageEnabled = enabled,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (hasCustomPan)
                                  Positioned(
                                    right: LyraSpacing.sm,
                                    bottom: LyraSpacing.sm,
                                    child: LyraButton.outline(
                                      key: const Key(
                                        'import_guide_reset_pan_btn',
                                      ),
                                      size: LyraButtonSize.sm,
                                      height: 28.0,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: LyraSpacing.sm,
                                      ),
                                      onPressed: _resetPan,
                                      leading: const Icon(
                                        LucideIcons.rotateCcw,
                                        size: 12.0,
                                      ),
                                      child: const Text('Reset view'),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),

              const SizedBox(height: LyraSpacing.md),

              // Selected node inspector panel
              AnimatedSwitcher(
                duration: disableAnimations
                    ? Duration.zero
                    : LyraAnimation.fast,
                switchInCurve: LyraAnimation.defaultCurve,
                switchOutCurve: LyraAnimation.defaultCurve,
                child: _NodeInspectorPanel(
                  key: ValueKey<String>('import_guide_detail_${node.id}'),
                  node: node,
                  selectedIndex: _selectedNodeIndex,
                  totalNodes: _kFlowNodes.length,
                  triageEnabled: _triageEnabled,
                  tokens: tokens,
                  onPrevious: _selectedNodeIndex > 0
                      ? () => _selectNode(_selectedNodeIndex - 1)
                      : null,
                  onNext: _selectedNodeIndex < _kFlowNodes.length - 1
                      ? () => _selectNode(_selectedNodeIndex + 1)
                      : null,
                ),
              ),

              const SizedBox(height: LyraSpacing.sm),

              // Quiet, collapsed-by-default Data & Privacy disclosure at the bottom
              Container(
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: tokens.borderSubtle)),
                ),
                padding: const EdgeInsets.only(top: LyraSpacing.xs + 2.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Semantics(
                      button: true,
                      expanded: _privacyExpanded,
                      label: 'Data and privacy guarantees',
                      onTap: () =>
                          setState(() => _privacyExpanded = !_privacyExpanded),
                      child: FocusableActionDetector(
                        mouseCursor: SystemMouseCursors.click,
                        onShowFocusHighlight: (focused) {
                          if (mounted && _privacyFocused != focused) {
                            setState(() => _privacyFocused = focused);
                          }
                        },
                        shortcuts: const <ShortcutActivator, Intent>{
                          SingleActivator(LogicalKeyboardKey.enter):
                              ActivateIntent(),
                          SingleActivator(LogicalKeyboardKey.numpadEnter):
                              ActivateIntent(),
                          SingleActivator(LogicalKeyboardKey.space):
                              ActivateIntent(),
                        },
                        actions: <Type, Action<Intent>>{
                          ActivateIntent: CallbackAction<ActivateIntent>(
                            onInvoke: (_) {
                              setState(
                                () => _privacyExpanded = !_privacyExpanded,
                              );
                              return null;
                            },
                          ),
                          ButtonActivateIntent:
                              CallbackAction<ButtonActivateIntent>(
                                onInvoke: (_) {
                                  setState(
                                    () => _privacyExpanded = !_privacyExpanded,
                                  );
                                  return null;
                                },
                              ),
                        },
                        child: GestureDetector(
                          key: const Key('import_guide_privacy_toggle'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () => setState(
                            () => _privacyExpanded = !_privacyExpanded,
                          ),
                          child: Container(
                            decoration: BoxDecoration(
                              borderRadius: LyraRadius.smRadius,
                              border: Border.all(
                                color: _privacyFocused
                                    ? tokens.ring
                                    : const Color(0x00000000),
                                width: 1.5,
                              ),
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: LyraSpacing.xs,
                              vertical: LyraSpacing.xs,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  _privacyExpanded
                                      ? LucideIcons.chevronDown
                                      : LucideIcons.chevronRight,
                                  size: 14.0,
                                  color: tokens.textMuted,
                                ),
                                const SizedBox(width: LyraSpacing.xs),
                                Expanded(
                                  child: Text(
                                    'Data & Privacy Guarantees',
                                    style: LyraTypography.small(tokens)
                                        .copyWith(
                                          color: tokens.textMuted,
                                          fontWeight: FontWeight.w500,
                                        ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    AnimatedSize(
                      duration: disableAnimations
                          ? Duration.zero
                          : LyraAnimation.normal,
                      curve: LyraAnimation.defaultCurve,
                      alignment: Alignment.topCenter,
                      child: _privacyExpanded
                          ? Padding(
                              key: const Key('import_guide_privacy_content'),
                              padding: const EdgeInsets.only(
                                top: LyraSpacing.xs,
                                left: LyraSpacing.md,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _PrivacyNoteLine(
                                    tokens: tokens,
                                    text:
                                        'Read-only probe: Lyra never modifies or moves your original audio files.',
                                  ),
                                  const SizedBox(height: LyraSpacing.xs),
                                  _PrivacyNoteLine(
                                    tokens: tokens,
                                    text:
                                        'Text-only AI: When AI is enabled, only text metadata (file paths, tags, and known library names) is sent — never audio data.',
                                  ),
                                  const SizedBox(height: LyraSpacing.xs),
                                  _PrivacyNoteLine(
                                    tokens: tokens,
                                    text:
                                        'Pre-send inspection: Enable "Inspect AI Requests Before Sending" in Settings → Debug & Diagnostics to review the exact outbound JSON payload before every API call.',
                                  ),
                                  const SizedBox(height: LyraSpacing.xs),
                                  _PrivacyNoteLine(
                                    tokens: tokens,
                                    text:
                                        'Explicit approval: All Tier 0 and AI proposals remain drafts until you approve and click Import Approved.',
                                  ),
                                ],
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DotGridBackgroundPainter extends CustomPainter {
  final Offset panOffset;
  final LyraThemeTokens tokens;

  const _DotGridBackgroundPainter({
    required this.panOffset,
    required this.tokens,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final dotPaint = Paint()
      ..color = tokens.border.withValues(alpha: 0.55)
      ..style = PaintingStyle.fill;
    const spacing = 20.0;
    final startX = ((panOffset.dx % spacing) + spacing) % spacing;
    final startY = ((panOffset.dy % spacing) + spacing) % spacing;
    for (var x = startX; x < size.width; x += spacing) {
      for (var y = startY; y < size.height; y += spacing) {
        canvas.drawCircle(Offset(x, y), 1.0, dotPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DotGridBackgroundPainter oldDelegate) {
    return oldDelegate.panOffset != panOffset || oldDelegate.tokens != tokens;
  }
}

class _N8nEdgeLinesPainter extends CustomPainter {
  final List<_FlowNodeSpec> nodes;
  final List<_FlowEdgeSpec> edges;
  final String selectedNodeId;
  final bool triageEnabled;
  final LyraThemeTokens tokens;

  const _N8nEdgeLinesPainter({
    required this.nodes,
    required this.edges,
    required this.selectedNodeId,
    required this.triageEnabled,
    required this.tokens,
  });

  Offset _incomingTipOffset(_PortSide side) {
    switch (side) {
      case _PortSide.left:
        return const Offset(-_kArrowTipClearance, 0.0);
      case _PortSide.right:
        return const Offset(_kArrowTipClearance, 0.0);
      case _PortSide.top:
        return const Offset(0.0, -_kArrowTipClearance);
      case _PortSide.bottom:
        return const Offset(0.0, _kArrowTipClearance);
    }
  }

  double _incomingArrowAngle(_PortSide side) {
    switch (side) {
      case _PortSide.left:
        return 0.0;
      case _PortSide.right:
        return math.pi;
      case _PortSide.top:
        return math.pi / 2;
      case _PortSide.bottom:
        return -math.pi / 2;
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final nodeById = <String, _FlowNodeSpec>{
      for (final node in nodes) node.id: node,
    };

    for (final edge in edges) {
      final from = nodeById[edge.fromId];
      final to = nodeById[edge.toId];
      if (from == null || to == null) continue;

      final isInactive = !triageEnabled && edge.requiresTriage;
      final isForcedActive = !triageEnabled && edge.isTriageBypass;
      final isConnectedToSelected =
          !isInactive &&
          (edge.fromId == selectedNodeId ||
              edge.toId == selectedNodeId ||
              isForcedActive);

      final baseColor = _toneColor(tokens, edge.tone);
      final strokeColor = isInactive
          ? tokens.textMuted.withValues(alpha: 0.28)
          : (isConnectedToSelected
                ? baseColor
                : baseColor.withValues(alpha: 0.55));

      final paint = Paint()
        ..color = strokeColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = isInactive ? 1.3 : (isConnectedToSelected ? 2.15 : 1.5)
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;

      final start = from.portPosition(edge.fromPort);
      final toAnchor = to.port(edge.toPort);
      final rawEnd = to.rect.topLeft + toAnchor.localOffset;
      final arrowTip = rawEnd + _incomingTipOffset(toAnchor.side);
      final arrowAngle = _incomingArrowAngle(toAnchor.side);
      final strokeEnd = Offset(
        arrowTip.dx - 2.0 * math.cos(arrowAngle),
        arrowTip.dy - 2.0 * math.sin(arrowAngle),
      );

      final path = Path()..moveTo(start.dx, start.dy);

      switch (edge.shape) {
        case _EdgeShape.straight:
          path.lineTo(strokeEnd.dx, strokeEnd.dy);
        case _EdgeShape.elbowDownRight:
          final cornerRadius = math.min(
            24.0,
            math.min(
              (strokeEnd.dy - start.dy).abs() * 0.5,
              (strokeEnd.dx - start.dx).abs() * 0.5,
            ),
          );
          path.lineTo(start.dx, strokeEnd.dy - cornerRadius);
          path.quadraticBezierTo(
            start.dx,
            strokeEnd.dy,
            start.dx + cornerRadius,
            strokeEnd.dy,
          );
          path.lineTo(strokeEnd.dx, strokeEnd.dy);
        case _EdgeShape.elbowRightUp:
          final cornerRadius = math.min(
            24.0,
            math.min(
              (strokeEnd.dx - start.dx).abs() * 0.5,
              (start.dy - strokeEnd.dy).abs() * 0.5,
            ),
          );
          path.lineTo(strokeEnd.dx - cornerRadius, start.dy);
          path.quadraticBezierTo(
            strokeEnd.dx,
            start.dy,
            strokeEnd.dx,
            start.dy - cornerRadius,
          );
          path.lineTo(strokeEnd.dx, strokeEnd.dy);
      }

      if (isInactive) {
        _drawDashedPath(canvas, path, paint);
      } else {
        canvas.drawPath(path, paint);
      }
      _drawArrowHead(canvas, arrowTip, arrowAngle, strokeColor);
    }
  }

  void _drawDashedPath(Canvas canvas, Path source, Paint paint) {
    const dashLen = 5.0;
    const gapLen = 4.5;
    for (final metric in source.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final next = math.min(distance + dashLen, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance = next + gapLen;
      }
    }
  }

  void _drawArrowHead(Canvas canvas, Offset tip, double angle, Color color) {
    const arrowLen = 7.0;
    const spread = 0.46;
    final p1 = Offset(
      tip.dx - arrowLen * math.cos(angle - spread),
      tip.dy - arrowLen * math.sin(angle - spread),
    );
    final p2 = Offset(
      tip.dx - arrowLen * math.cos(angle + spread),
      tip.dy - arrowLen * math.sin(angle + spread),
    );
    final path = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(p1.dx, p1.dy)
      ..lineTo(p2.dx, p2.dy)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _N8nEdgeLinesPainter oldDelegate) {
    return oldDelegate.selectedNodeId != selectedNodeId ||
        oldDelegate.triageEnabled != triageEnabled ||
        oldDelegate.tokens != tokens;
  }
}

class _N8nEdgeLabelsPainter extends CustomPainter {
  final List<_FlowEdgeSpec> edges;
  final String selectedNodeId;
  final bool triageEnabled;
  final Set<String> activeSymbolIds;
  final LyraThemeTokens tokens;

  const _N8nEdgeLabelsPainter({
    required this.edges,
    required this.selectedNodeId,
    required this.triageEnabled,
    required this.activeSymbolIds,
    required this.tokens,
  });

  @override
  void paint(Canvas canvas, Size size) {
    for (final edge in edges) {
      final rawLabel = (!triageEnabled && edge.triageOffLabel != null)
          ? edge.triageOffLabel
          : edge.label;
      final center = edge.labelPosition;
      if (rawLabel == null || rawLabel.isEmpty || center == null) continue;

      final isInactive = !triageEnabled && edge.requiresTriage;
      final isForcedActive = !triageEnabled && edge.isTriageBypass;
      final symbolToken = edge.highlightSymbolId;
      final isSymbolHighlighted =
          symbolToken != null && activeSymbolIds.contains(symbolToken);
      final symbolColor = symbolToken != null
          ? _symbolAccentColor(tokens, symbolToken)
          : tokens.ring;
      final isConnectedToSelected =
          !isInactive &&
          (edge.fromId == selectedNodeId ||
              edge.toId == selectedNodeId ||
              isForcedActive);

      final baseColor = _toneColor(tokens, edge.tone);
      _drawEdgePillLabel(
        canvas,
        center,
        rawLabel,
        baseColor,
        highlighted: isConnectedToSelected,
        inactive: isInactive,
        symbolHighlighted: isSymbolHighlighted,
        symbolToken: symbolToken,
        symbolColor: symbolColor,
      );
    }
  }

  void _drawEdgePillLabel(
    Canvas canvas,
    Offset center,
    String text,
    Color toneColor, {
    required bool highlighted,
    required bool inactive,
    required bool symbolHighlighted,
    String? symbolToken,
    required Color symbolColor,
  }) {
    final textColor = inactive
        ? tokens.textMuted.withValues(alpha: 0.45)
        : (highlighted ? tokens.text : tokens.textMuted);

    final baseStyle = TextStyle(
      fontSize: 10.5,
      fontWeight: highlighted ? FontWeight.w600 : FontWeight.w500,
      color: textColor,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    final List<TextSpan> spans;
    if (symbolToken != null && text.contains(symbolToken)) {
      final index = text.indexOf(symbolToken);
      spans = <TextSpan>[
        if (index > 0) TextSpan(text: text.substring(0, index)),
        TextSpan(
          text: symbolToken,
          style: baseStyle.copyWith(
            fontFamily: 'serif',
            fontStyle: FontStyle.italic,
            fontWeight: FontWeight.w700,
            color: symbolHighlighted ? symbolColor : textColor,
            backgroundColor: symbolHighlighted
                ? symbolColor.withValues(alpha: 0.18)
                : null,
          ),
        ),
        if (index + symbolToken.length < text.length)
          TextSpan(text: text.substring(index + symbolToken.length)),
      ];
    } else {
      spans = <TextSpan>[TextSpan(text: text)];
    }

    final textPainter = TextPainter(
      text: TextSpan(style: baseStyle, children: spans),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();

    const padH = 6.5;
    const padV = 2.5;
    final rect = Rect.fromCenter(
      center: center,
      width: textPainter.width + padH * 2,
      height: textPainter.height + padV * 2,
    );
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(5.0));
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = symbolHighlighted
            ? tokens.card
            : tokens.card.withValues(alpha: inactive ? 0.72 : 0.96),
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = symbolHighlighted
            ? symbolColor.withValues(alpha: 0.8)
            : (inactive
                  ? tokens.borderSubtle.withValues(alpha: 0.5)
                  : (highlighted
                        ? toneColor.withValues(alpha: 0.7)
                        : tokens.borderSubtle))
        ..style = PaintingStyle.stroke
        ..strokeWidth = symbolHighlighted ? 1.4 : 1.0,
    );
    textPainter.paint(canvas, Offset(rect.left + padH, rect.top + padV));
  }

  @override
  bool shouldRepaint(covariant _N8nEdgeLabelsPainter oldDelegate) {
    if (oldDelegate.selectedNodeId != selectedNodeId ||
        oldDelegate.triageEnabled != triageEnabled ||
        oldDelegate.tokens != tokens) {
      return true;
    }
    if (oldDelegate.activeSymbolIds.length != activeSymbolIds.length) {
      return true;
    }
    return !oldDelegate.activeSymbolIds.containsAll(activeSymbolIds);
  }
}

class _N8nFlowNodeCard extends StatefulWidget {
  final _FlowNodeSpec node;
  final bool selected;
  final bool dimmed;
  final bool useDisabledSubtitle;
  final LyraThemeTokens tokens;
  final VoidCallback onTap;

  const _N8nFlowNodeCard({
    super.key,
    required this.node,
    required this.selected,
    required this.dimmed,
    required this.useDisabledSubtitle,
    required this.tokens,
    required this.onTap,
  });

  @override
  State<_N8nFlowNodeCard> createState() => _N8nFlowNodeCardState();
}

class _N8nFlowNodeCardState extends State<_N8nFlowNodeCard> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    final node = widget.node;
    final selected = widget.selected;
    final accent = _toneColor(tokens, node.tone);
    final bgColor = selected
        ? tokens.card
        : (_hovered ? tokens.surfaceElevatedHover : tokens.card);
    final borderColor = _focused
        ? tokens.ring
        : (selected ? accent : tokens.border);
    final effectiveSubtitle = widget.useDisabledSubtitle
        ? (node.disabledSubtitle ?? node.subtitle)
        : node.subtitle;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);

    return Semantics(
      button: true,
      selected: selected,
      label: node.title,
      onTap: widget.onTap,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowFocusHighlight: (focused) {
          if (mounted && _focused != focused) {
            setState(() => _focused = focused);
          }
        },
        onShowHoverHighlight: (hovered) {
          if (mounted && _hovered != hovered) {
            setState(() => _hovered = hovered);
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
              widget.onTap();
              return null;
            },
          ),
          ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
            onInvoke: (_) {
              widget.onTap();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedOpacity(
            duration: disableAnimations ? Duration.zero : LyraAnimation.fast,
            opacity: widget.dimmed ? 0.44 : 1.0,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                AnimatedContainer(
                  duration: disableAnimations
                      ? Duration.zero
                      : LyraAnimation.fast,
                  curve: LyraAnimation.defaultCurve,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10.0,
                    vertical: 8.0,
                  ),
                  decoration: BoxDecoration(
                    color: bgColor,
                    borderRadius: LyraRadius.mdRadius,
                    border: Border.all(
                      color: borderColor,
                      width: selected || _focused ? 1.8 : 1.0,
                    ),
                    boxShadow: selected
                        ? <BoxShadow>[
                            BoxShadow(
                              color: accent.withValues(alpha: 0.14),
                              blurRadius: 10.0,
                              offset: const Offset(0.0, 2.0),
                            ),
                          ]
                        : null,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 28.0,
                        height: 28.0,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.12),
                          borderRadius: LyraRadius.smRadius,
                        ),
                        alignment: Alignment.center,
                        child: Icon(node.icon, size: 15.0, color: accent),
                      ),
                      const SizedBox(width: 8.0),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              node.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textScaler: TextScaler.noScaling,
                              style: LyraTypography.small(tokens).copyWith(
                                fontSize: 12.0,
                                fontWeight: FontWeight.w600,
                                color: tokens.text,
                                height: 1.2,
                              ),
                            ),
                            const SizedBox(height: 2.0),
                            Text(
                              effectiveSubtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textScaler: TextScaler.noScaling,
                              style: LyraTypography.small(tokens).copyWith(
                                fontSize: 10.5,
                                color: tokens.textMuted,
                                height: 1.2,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                for (final port in node.ports)
                  Positioned(
                    left: port.localOffset.dx - _kPortDotRadius,
                    top: port.localOffset.dy - _kPortDotRadius,
                    child: _NodePortDot(
                      color: selected ? accent : tokens.border,
                      fill: selected ? accent : tokens.card,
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

class _NodePortDot extends StatelessWidget {
  final Color color;
  final Color fill;

  const _NodePortDot({required this.color, required this.fill});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: _kPortDotRadius * 2,
      height: _kPortDotRadius * 2,
      decoration: BoxDecoration(
        color: fill,
        shape: BoxShape.circle,
        border: Border.all(color: color, width: 1.4),
      ),
    );
  }
}

// ============================================================================
// LaTeX-Style Typeset Math Primitives with Synchronized Variable Highlighting
// ============================================================================

const List<String> _kMathSerifFallback = <String>[
  'Georgia',
  'Cambria',
  'DejaVu Serif',
  'Times New Roman',
];

class _MathVar extends StatelessWidget {
  final String symbolId;
  final String base;
  final String? subscript;
  final bool compact;
  final LyraThemeTokens tokens;

  const _MathVar({
    super.key,
    required this.symbolId,
    required this.base,
    this.subscript,
    this.compact = false,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    final scope = _MathHighlightScope.maybeOf(context);
    final isPinned = scope?.isPinned(symbolId) ?? false;
    final highlighted = scope?.isHighlighted(symbolId) ?? false;
    final accent = _symbolAccentColor(tokens, symbolId);
    final fontSize = compact ? 12.5 : 14.0;
    final subSize = compact ? 9.0 : 10.0;
    final textColor = highlighted
        ? accent
        : (compact ? tokens.text : tokens.primary);
    final bgColor = !highlighted
        ? const Color(0x00000000)
        : accent.withValues(alpha: isPinned ? 0.18 : 0.12);
    final borderColor = !highlighted
        ? const Color(0x00000000)
        : accent.withValues(alpha: isPinned ? 0.85 : 0.58);

    // Keep fontWeight, fontSize, padding, and border width strictly invariant
    // across idle/hovered/pinned states so highlighting never shifts layout
    // or resizes glyphs.
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => scope?.onEnterSymbol(symbolId),
      onExit: (_) => scope?.onExitSymbol(symbolId),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          final keyboard = HardwareKeyboard.instance;
          final multiSelect =
              keyboard.isShiftPressed ||
              keyboard.isControlPressed ||
              keyboard.isMetaPressed;
          scope?.onTapSymbol(symbolId, multiSelect: multiSelect);
        },
        child: Container(
          padding: const EdgeInsets.fromLTRB(3.0, 0.5, 4.0, 0.5),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(3.5),
            border: Border.all(color: borderColor, width: 1.0),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Padding(
                padding: EdgeInsets.only(bottom: subscript != null ? 2.0 : 0.0),
                child: Text(
                  base,
                  style: TextStyle(
                    fontFamily: 'serif',
                    fontFamilyFallback: _kMathSerifFallback,
                    fontStyle: FontStyle.italic,
                    fontSize: fontSize,
                    fontWeight: FontWeight.w500,
                    color: textColor,
                    height: 1.05,
                  ),
                ),
              ),
              if (subscript != null)
                Padding(
                  padding: const EdgeInsets.only(left: 0.5),
                  child: Text(
                    subscript!,
                    style: TextStyle(
                      fontFamily: 'serif',
                      fontFamilyFallback: _kMathSerifFallback,
                      fontStyle: FontStyle.normal,
                      fontSize: subSize,
                      fontWeight: FontWeight.w500,
                      color: textColor,
                      height: 1.0,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MathText extends StatelessWidget {
  final String text;
  final LyraThemeTokens tokens;
  final bool muted;

  const _MathText(this.text, {required this.tokens, this.muted = false});

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        fontFamily: 'serif',
        fontFamilyFallback: _kMathSerifFallback,
        fontSize: 13.5,
        fontWeight: FontWeight.w500,
        color: muted ? tokens.textMuted : tokens.text,
        height: 1.15,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}

class _MathSubText extends StatelessWidget {
  final String base;
  final String subscript;
  final LyraThemeTokens tokens;

  const _MathSubText({
    required this.base,
    required this.subscript,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          base,
          style: TextStyle(
            fontFamily: 'serif',
            fontFamilyFallback: _kMathSerifFallback,
            fontSize: 13.0,
            fontWeight: FontWeight.w500,
            color: tokens.text,
            height: 1.05,
          ),
        ),
        Transform.translate(
          offset: const Offset(0.5, 2.5),
          child: Text(
            subscript,
            style: TextStyle(
              fontFamily: 'serif',
              fontFamilyFallback: _kMathSerifFallback,
              fontSize: 9.5,
              fontWeight: FontWeight.w500,
              color: tokens.textMuted,
              height: 1.0,
            ),
          ),
        ),
      ],
    );
  }
}

class _MathPower extends StatelessWidget {
  final String base;
  final String exponent;
  final LyraThemeTokens tokens;

  const _MathPower({
    required this.base,
    required this.exponent,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          base,
          style: TextStyle(
            fontFamily: 'serif',
            fontFamilyFallback: _kMathSerifFallback,
            fontSize: 13.0,
            fontWeight: FontWeight.w500,
            color: tokens.text,
            height: 1.15,
          ),
        ),
        Transform.translate(
          offset: const Offset(0.5, -3.5),
          child: Text(
            exponent,
            style: TextStyle(
              fontFamily: 'serif',
              fontFamilyFallback: _kMathSerifFallback,
              fontSize: 9.5,
              fontWeight: FontWeight.w500,
              color: tokens.text,
              height: 1.0,
            ),
          ),
        ),
      ],
    );
  }
}

class _MathFraction extends StatelessWidget {
  final Widget numerator;
  final Widget denominator;
  final LyraThemeTokens tokens;

  const _MathFraction({
    required this.numerator,
    required this.denominator,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2.0),
      child: IntrinsicWidth(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 5.0,
                vertical: 1.5,
              ),
              child: numerator,
            ),
            Container(height: 1.1, color: tokens.text.withValues(alpha: 0.7)),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 5.0,
                vertical: 1.5,
              ),
              child: denominator,
            ),
          ],
        ),
      ),
    );
  }
}

InlineSpan _proseVar(
  LyraThemeTokens tokens,
  String symbolId,
  String base, {
  String? subscript,
  Key? key,
}) {
  return WidgetSpan(
    alignment: PlaceholderAlignment.middle,
    child: _MathVar(
      key: key,
      symbolId: symbolId,
      base: base,
      subscript: subscript,
      compact: true,
      tokens: tokens,
    ),
  );
}

class _LatexFormulaCard extends StatelessWidget {
  final String semanticLabel;
  final Widget title;
  final Widget equations;
  final List<InlineSpan> explanation;
  final bool dimmed;
  final LyraThemeTokens tokens;

  const _LatexFormulaCard({
    super.key,
    required this.semanticLabel,
    required this.title,
    required this.equations,
    required this.explanation,
    this.dimmed = false,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      label: semanticLabel,
      child: AnimatedOpacity(
        duration: disableAnimations ? Duration.zero : LyraAnimation.fast,
        opacity: dimmed ? 0.48 : 1.0,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(LyraSpacing.sm),
          decoration: BoxDecoration(
            color: tokens.surfaceElevated,
            borderRadius: LyraRadius.smRadius,
            border: Border.all(color: tokens.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              title,
              const SizedBox(height: LyraSpacing.xs),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: LyraSpacing.sm,
                  vertical: LyraSpacing.xs + 3.0,
                ),
                decoration: BoxDecoration(
                  color: tokens.card,
                  borderRadius: LyraRadius.smRadius,
                  border: Border.all(color: tokens.border),
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: equations,
                ),
              ),
              const SizedBox(height: LyraSpacing.xs),
              Text.rich(
                TextSpan(
                  style: LyraTypography.small(
                    tokens,
                  ).copyWith(color: tokens.textMuted, height: 1.5),
                  children: explanation,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AdaptiveRouterFormulasSection extends StatelessWidget {
  final bool useTwoColumns;
  final bool triageEnabled;
  final LyraThemeTokens tokens;

  const _AdaptiveRouterFormulasSection({
    required this.useTwoColumns,
    required this.triageEnabled,
    required this.tokens,
  });

  TextStyle _titleStyle() => LyraTypography.small(
    tokens,
  ).copyWith(fontWeight: FontWeight.w600, color: tokens.text);

  @override
  Widget build(BuildContext context) {
    final cards = <Widget>[
      // Card 1: Folder Sampling & Dirty Rate
      _LatexFormulaCard(
        key: const Key('import_guide_formula_0'),
        semanticLabel:
            '1. Folder Sampling and Dirty Rate (d): If N < 30 or Triage off route to Tier 2 directly; otherwise n = min(50, N), R = N - n, d = k / n',
        tokens: tokens,
        title: Text.rich(
          TextSpan(
            style: _titleStyle(),
            children: <InlineSpan>[
              const TextSpan(text: '1. Folder Sampling & Dirty Rate ('),
              _proseVar(tokens, 'd', 'd'),
              const TextSpan(text: ')'),
            ],
          ),
        ),
        equations: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 6.0,
                vertical: 3.0,
              ),
              decoration: BoxDecoration(
                color: !triageEnabled
                    ? tokens.warning.withValues(alpha: 0.14)
                    : const Color(0x00000000),
                borderRadius: LyraRadius.smRadius,
                border: Border.all(
                  color: !triageEnabled
                      ? tokens.warning.withValues(alpha: 0.55)
                      : const Color(0x00000000),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!triageEnabled) ...[
                    _MathText('Triage off → all ', tokens: tokens),
                    _MathVar(
                      key: const Key('math_var_N_formula1_off'),
                      symbolId: 'N',
                      base: 'N',
                      tokens: tokens,
                    ),
                    _MathText(' go directly to Tier 2', tokens: tokens),
                  ] else ...[
                    _MathText('If ', tokens: tokens),
                    _MathVar(
                      key: const Key('math_var_N_formula1'),
                      symbolId: 'N',
                      base: 'N',
                      tokens: tokens,
                    ),
                    _MathText(' < 30  →  Tier 2 directly', tokens: tokens),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 6.0),
            AnimatedOpacity(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : LyraAnimation.fast,
              opacity: triageEnabled ? 1.0 : 0.42,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  _MathVar(symbolId: 'n', base: 'n', tokens: tokens),
                  _MathText(' = min(50, ', tokens: tokens),
                  _MathVar(symbolId: 'N', base: 'N', tokens: tokens),
                  _MathText('),   ', tokens: tokens),
                  _MathVar(symbolId: 'R', base: 'R', tokens: tokens),
                  _MathText(' = ', tokens: tokens),
                  _MathVar(symbolId: 'N', base: 'N', tokens: tokens),
                  _MathText(' − ', tokens: tokens),
                  _MathVar(symbolId: 'n', base: 'n', tokens: tokens),
                  _MathText(',   ', tokens: tokens),
                  _MathVar(
                    key: const Key('math_var_d_formula1'),
                    symbolId: 'd',
                    base: 'd',
                    tokens: tokens,
                  ),
                  _MathText(' = ', tokens: tokens),
                  _MathFraction(
                    numerator: _MathVar(
                      symbolId: 'k',
                      base: 'k',
                      tokens: tokens,
                    ),
                    denominator: _MathVar(
                      symbolId: 'n',
                      base: 'n',
                      tokens: tokens,
                    ),
                    tokens: tokens,
                  ),
                ],
              ),
            ),
          ],
        ),
        explanation: <InlineSpan>[
          _proseVar(tokens, 'N', 'N'),
          const TextSpan(text: ' = dirty candidates in the folder; '),
          _proseVar(tokens, 'n', 'n'),
          const TextSpan(
            text:
                ' = sampled tracks tested by Tier 1 (results kept, never re-triaged); ',
          ),
          _proseVar(tokens, 'k', 'k'),
          const TextSpan(text: ' = sampled tracks flagged "needs_parse"; '),
          _proseVar(tokens, 'R', 'R'),
          const TextSpan(text: ' = remaining tracks to route.'),
        ],
      ),

      // Card 2: Per-Track Cost & Cost Ratio
      _LatexFormulaCard(
        key: const Key('import_guide_formula_1'),
        semanticLabel:
            '2. Per-Track Cost and Cost Ratio (r): c_d = (in_triage * 120 + out_triage * 12) / 10^6, c_p = (in_parser * 320 + out_parser * 140) / 10^6, r = clamp(c_d / c_p, 0, 1)',
        dimmed: !triageEnabled,
        tokens: tokens,
        title: Text.rich(
          TextSpan(
            style: _titleStyle(),
            children: <InlineSpan>[
              const TextSpan(text: '2. Per-Track Cost & Cost Ratio ('),
              _proseVar(tokens, 'r', 'r'),
              const TextSpan(text: ')'),
            ],
          ),
        ),
        equations: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                _MathVar(
                  symbolId: 'c_d',
                  base: 'c',
                  subscript: 'd',
                  tokens: tokens,
                ),
                _MathText(' = ', tokens: tokens),
                _MathFraction(
                  numerator: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _MathSubText(
                        base: 'in',
                        subscript: 'triage',
                        tokens: tokens,
                      ),
                      _MathText(' × 120 + ', tokens: tokens),
                      _MathSubText(
                        base: 'out',
                        subscript: 'triage',
                        tokens: tokens,
                      ),
                      _MathText(' × 12', tokens: tokens),
                    ],
                  ),
                  denominator: _MathPower(
                    base: '10',
                    exponent: '6',
                    tokens: tokens,
                  ),
                  tokens: tokens,
                ),
                const SizedBox(width: 12.0),
                _MathVar(
                  key: const Key('math_var_r_formula2'),
                  symbolId: 'r',
                  base: 'r',
                  tokens: tokens,
                ),
                _MathText(' = clamp(', tokens: tokens),
                _MathFraction(
                  numerator: _MathVar(
                    symbolId: 'c_d',
                    base: 'c',
                    subscript: 'd',
                    tokens: tokens,
                  ),
                  denominator: _MathVar(
                    symbolId: 'c_p',
                    base: 'c',
                    subscript: 'p',
                    tokens: tokens,
                  ),
                  tokens: tokens,
                ),
                _MathText(', 0, 1)', tokens: tokens),
              ],
            ),
            const SizedBox(height: 6.0),
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                _MathVar(
                  symbolId: 'c_p',
                  base: 'c',
                  subscript: 'p',
                  tokens: tokens,
                ),
                _MathText(' = ', tokens: tokens),
                _MathFraction(
                  numerator: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _MathSubText(
                        base: 'in',
                        subscript: 'parser',
                        tokens: tokens,
                      ),
                      _MathText(' × 320 + ', tokens: tokens),
                      _MathSubText(
                        base: 'out',
                        subscript: 'parser',
                        tokens: tokens,
                      ),
                      _MathText(' × 140', tokens: tokens),
                    ],
                  ),
                  denominator: _MathPower(
                    base: '10',
                    exponent: '6',
                    tokens: tokens,
                  ),
                  tokens: tokens,
                ),
              ],
            ),
          ],
        ),
        explanation: <InlineSpan>[
          const TextSpan(
            text:
                'Derived from token budgets (Triage: 120 in / 12 out; Parser: 320 in / 140 out). Local \$0 models have cost 0. If ',
          ),
          _proseVar(tokens, 'r', 'r'),
          const TextSpan(text: ' ≥ 1, then '),
          _proseVar(tokens, 'p_bypass', 'p', subscript: 'bypass'),
          const TextSpan(text: ' = 0 and Triage is skipped.'),
        ],
      ),

      // Card 3: Dynamic Bypass Threshold
      _LatexFormulaCard(
        key: const Key('import_guide_formula_2'),
        semanticLabel:
            '3. Dynamic Bypass Threshold (p_bypass): p_bypass = clamp(1 - r - delta, 0.50, 0.90) with delta = 0.10',
        dimmed: !triageEnabled,
        tokens: tokens,
        title: Text.rich(
          TextSpan(
            style: _titleStyle(),
            children: <InlineSpan>[
              const TextSpan(text: '3. Dynamic Bypass Threshold ('),
              _proseVar(tokens, 'p_bypass', 'p', subscript: 'bypass'),
              const TextSpan(text: ')'),
            ],
          ),
        ),
        equations: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            _MathVar(
              key: const Key('math_var_p_bypass_formula3'),
              symbolId: 'p_bypass',
              base: 'p',
              subscript: 'bypass',
              tokens: tokens,
            ),
            _MathText(' = clamp(1 − ', tokens: tokens),
            _MathVar(
              key: const Key('math_var_r_formula3'),
              symbolId: 'r',
              base: 'r',
              tokens: tokens,
            ),
            _MathText(' − ', tokens: tokens),
            _MathVar(symbolId: 'delta', base: 'δ', tokens: tokens),
            _MathText(', 0.50, 0.90)    (', tokens: tokens),
            _MathVar(symbolId: 'delta', base: 'δ', tokens: tokens),
            _MathText(' = 0.10)', tokens: tokens),
          ],
        ),
        explanation: <InlineSpan>[
          const TextSpan(text: 'Triaging remaining '),
          _proseVar(tokens, 'R', 'R'),
          const TextSpan(text: ' tracks costs '),
          _proseVar(tokens, 'R', 'R'),
          const TextSpan(text: '·'),
          _proseVar(tokens, 'c_d', 'c', subscript: 'd'),
          const TextSpan(text: ' + '),
          _proseVar(tokens, 'R', 'R'),
          const TextSpan(text: '·'),
          _proseVar(tokens, 'd', 'd'),
          const TextSpan(text: '·'),
          _proseVar(tokens, 'c_p', 'c', subscript: 'p'),
          const TextSpan(text: ' vs. '),
          _proseVar(tokens, 'R', 'R'),
          const TextSpan(text: '·'),
          _proseVar(tokens, 'c_p', 'c', subscript: 'p'),
          const TextSpan(
            text: ' for direct Tier 2. Bypassing is cheaper when ',
          ),
          _proseVar(tokens, 'd', 'd'),
          const TextSpan(text: ' > 1 − '),
          _proseVar(tokens, 'r', 'r'),
          const TextSpan(text: '; safety margin '),
          _proseVar(tokens, 'delta', 'δ'),
          const TextSpan(text: ' (10%) guards against sampling variance.'),
        ],
      ),

      // Card 4: Routing Decision & Worked Example
      _LatexFormulaCard(
        key: const Key('import_guide_formula_3'),
        semanticLabel:
            '4. Routing Decision and Worked Example: d > p_bypass bypasses Tier 1; d <= p_bypass screens R with Tier 1',
        dimmed: !triageEnabled,
        tokens: tokens,
        title: Text(
          '4. Routing Decision & Worked Example',
          style: _titleStyle(),
        ),
        equations: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _MathVar(symbolId: 'd', base: 'd', tokens: tokens),
                _MathText(' > ', tokens: tokens),
                _MathVar(
                  symbolId: 'p_bypass',
                  base: 'p',
                  subscript: 'bypass',
                  tokens: tokens,
                ),
                _MathText('  →  Bypass Tier 1 (send ', tokens: tokens),
                _MathVar(symbolId: 'R', base: 'R', tokens: tokens),
                _MathText(' to Tier 2)', tokens: tokens),
              ],
            ),
            const SizedBox(height: 4.0),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _MathVar(symbolId: 'd', base: 'd', tokens: tokens),
                _MathText(' ≤ ', tokens: tokens),
                _MathVar(
                  symbolId: 'p_bypass',
                  base: 'p',
                  subscript: 'bypass',
                  tokens: tokens,
                ),
                _MathText('  →  Screen ', tokens: tokens),
                _MathVar(symbolId: 'R', base: 'R', tokens: tokens),
                _MathText(' with Tier 1 (chunks of 75)', tokens: tokens),
              ],
            ),
            const SizedBox(height: 6.0),
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                _MathText('Ex: ', tokens: tokens, muted: true),
                _MathVar(symbolId: 'r', base: 'r', tokens: tokens),
                _MathText(' = 0.10, ', tokens: tokens),
                _MathVar(symbolId: 'delta', base: 'δ', tokens: tokens),
                _MathText(' = 0.10 → ', tokens: tokens),
                _MathVar(
                  symbolId: 'p_bypass',
                  base: 'p',
                  subscript: 'bypass',
                  tokens: tokens,
                ),
                _MathText(' = 80%;  ', tokens: tokens),
                _MathFraction(
                  numerator: _MathText('43', tokens: tokens),
                  denominator: _MathText('50', tokens: tokens),
                  tokens: tokens,
                ),
                _MathText(' dirty (', tokens: tokens),
                _MathVar(symbolId: 'd', base: 'd', tokens: tokens),
                _MathText(' = 86%) → Bypass', tokens: tokens),
              ],
            ),
          ],
        ),
        explanation: <InlineSpan>[
          const TextSpan(text: 'You can override '),
          _proseVar(tokens, 'r', 'r'),
          const TextSpan(text: ' or '),
          _proseVar(tokens, 'p_bypass', 'p', subscript: 'bypass'),
          const TextSpan(
            text:
                ' manually in Settings → AI Assistant and cap total spend via the budget circuit breaker.',
          ),
        ],
      ),
    ];

    if (useTwoColumns) {
      return Column(
        children: [
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: cards[0]),
                const SizedBox(width: LyraSpacing.sm),
                Expanded(child: cards[1]),
              ],
            ),
          ),
          const SizedBox(height: LyraSpacing.sm),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: cards[2]),
                const SizedBox(width: LyraSpacing.sm),
                Expanded(child: cards[3]),
              ],
            ),
          ),
        ],
      );
    }

    return Column(
      children: [
        for (var i = 0; i < cards.length; i++) ...[
          if (i > 0) const SizedBox(height: LyraSpacing.xs),
          cards[i],
        ],
      ],
    );
  }
}

class _NodeInspectorPanel extends StatelessWidget {
  final _FlowNodeSpec node;
  final int selectedIndex;
  final int totalNodes;
  final bool triageEnabled;
  final LyraThemeTokens tokens;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  const _NodeInspectorPanel({
    super.key,
    required this.node,
    required this.selectedIndex,
    required this.totalNodes,
    required this.triageEnabled,
    required this.tokens,
    required this.onPrevious,
    required this.onNext,
  });

  @override
  Widget build(BuildContext context) {
    final accent = _toneColor(tokens, node.tone);
    return LayoutBuilder(
      builder: (context, constraints) {
        final useTwoColumns = constraints.maxWidth >= 700.0;

        return Container(
          padding: const EdgeInsets.all(LyraSpacing.md),
          decoration: BoxDecoration(
            color: tokens.card,
            borderRadius: LyraRadius.mdRadius,
            border: Border.all(color: tokens.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Inspector header with inline step switcher
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: LyraSpacing.sm,
                  runSpacing: LyraSpacing.xs,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(LyraSpacing.xs + 2.0),
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: 0.12),
                            borderRadius: LyraRadius.smRadius,
                          ),
                          child: Icon(node.icon, size: 15.0, color: accent),
                        ),
                        const SizedBox(width: LyraSpacing.sm),
                        Flexible(
                          child: Text(
                            node.title,
                            style: LyraTypography.h4(tokens).copyWith(
                              fontSize: 15.0,
                              fontWeight: FontWeight.w600,
                              color: tokens.text,
                            ),
                          ),
                        ),
                      ],
                    ),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: LyraSpacing.xs,
                      runSpacing: LyraSpacing.xs,
                      children: [
                        LyraButton.ghost(
                          key: const Key('import_guide_prev_stage_btn'),
                          size: LyraButtonSize.sm,
                          height: 28.0,
                          padding: const EdgeInsets.symmetric(
                            horizontal: LyraSpacing.xs + 2.0,
                          ),
                          onPressed: onPrevious,
                          leading: const Icon(
                            LucideIcons.chevronLeft,
                            size: 14.0,
                          ),
                          child: const Text('Previous'),
                        ),
                        Text(
                          '${selectedIndex + 1} / $totalNodes',
                          style: LyraTypography.small(tokens).copyWith(
                            color: tokens.textMuted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        LyraButton.ghost(
                          key: const Key('import_guide_next_stage_btn'),
                          size: LyraButtonSize.sm,
                          height: 28.0,
                          padding: const EdgeInsets.symmetric(
                            horizontal: LyraSpacing.xs + 2.0,
                          ),
                          onPressed: onNext,
                          trailing: const Icon(
                            LucideIcons.chevronRight,
                            size: 14.0,
                          ),
                          child: const Text('Next'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: LyraSpacing.sm),
              if (node.id == 'tier0')
                Text.rich(
                  TextSpan(
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(color: tokens.text, height: 1.5),
                    children: <InlineSpan>[
                      const TextSpan(
                        text:
                            'Runs instant offline rules on every track and matches names against your Known Library Context (existing Artists and Artist_Alias records). Clean tracks skip AI completely (\$0); only the ',
                      ),
                      _proseVar(
                        tokens,
                        'N',
                        'N',
                        key: const Key('math_var_N_tier0'),
                      ),
                      const TextSpan(
                        text:
                            ' dirty or ambiguous tracks per folder continue to AI routing.',
                      ),
                    ],
                  ),
                )
              else if (node.id == 'tier1_triage')
                Text.rich(
                  TextSpan(
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(color: tokens.text, height: 1.5),
                    children: <InlineSpan>[
                      if (!triageEnabled)
                        const TextSpan(
                          text:
                              'Tier 1 Triage is currently toggled off in this preview, so all dirty tracks bypass directly to Tier 2. When enabled and ',
                        )
                      else
                        const TextSpan(text: 'When '),
                      _proseVar(
                        tokens,
                        'd',
                        'd',
                        key: const Key('math_var_d_tier1'),
                      ),
                      const TextSpan(text: ' ≤ '),
                      _proseVar(
                        tokens,
                        'p_bypass',
                        'p',
                        subscript: 'bypass',
                        key: const Key('math_var_p_bypass_tier1'),
                      ),
                      const TextSpan(text: ', the remaining '),
                      _proseVar(tokens, 'R', 'R'),
                      const TextSpan(text: ' = '),
                      _proseVar(tokens, 'N', 'N'),
                      const TextSpan(text: ' − '),
                      _proseVar(tokens, 'n', 'n'),
                      const TextSpan(
                        text:
                            ' tracks are screened by the lightweight Triage model in chunks of 50–100 (default 75) at per-track cost ',
                      ),
                      _proseVar(tokens, 'c_d', 'c', subscript: 'd'),
                      const TextSpan(
                        text:
                            '. Tracks marked clean skip Tier 2 completely; only tracks marked needs_parse continue to Tier 2.',
                      ),
                    ],
                  ),
                )
              else if (node.id == 'tier2_parser')
                Text.rich(
                  TextSpan(
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(color: tokens.text, height: 1.5),
                    children: <InlineSpan>[
                      const TextSpan(
                        text: 'Parses dirty tracks — from Tier 1 (the ',
                      ),
                      _proseVar(tokens, 'k', 'k'),
                      const TextSpan(
                        text:
                            ' sampled dirty tracks plus any flagged tracks from ',
                      ),
                      _proseVar(tokens, 'R', 'R'),
                      const TextSpan(text: ') or directly when '),
                      _proseVar(tokens, 'N', 'N'),
                      const TextSpan(text: ' < 30, Triage is off, or '),
                      _proseVar(
                        tokens,
                        'd',
                        'd',
                        key: const Key('math_var_d_tier2'),
                      ),
                      const TextSpan(text: ' > '),
                      _proseVar(
                        tokens,
                        'p_bypass',
                        'p',
                        subscript: 'bypass',
                        key: const Key('math_var_p_bypass_tier2'),
                      ),
                      const TextSpan(
                        text:
                            ' — in chunks of 10–20 (default 15) at per-track cost ',
                      ),
                      _proseVar(tokens, 'c_p', 'c', subscript: 'p'),
                      const TextSpan(
                        text:
                            ', grounded with Top-K matches from your Known Library Context.',
                      ),
                    ],
                  ),
                )
              else
                Text(
                  node.summary,
                  style: LyraTypography.small(
                    tokens,
                  ).copyWith(color: tokens.text, height: 1.45),
                ),

              // Rule groups (side-by-side on wide screens for instant comparison)
              if (node.ruleGroups.isNotEmpty) ...[
                const SizedBox(height: LyraSpacing.md),
                if (useTwoColumns && node.ruleGroups.length == 2)
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _RuleGroupCard(
                            group: node.ruleGroups[0],
                            tokens: tokens,
                          ),
                        ),
                        const SizedBox(width: LyraSpacing.sm),
                        Expanded(
                          child: _RuleGroupCard(
                            group: node.ruleGroups[1],
                            tokens: tokens,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  for (var i = 0; i < node.ruleGroups.length; i++) ...[
                    if (i > 0) const SizedBox(height: LyraSpacing.sm),
                    _RuleGroupCard(group: node.ruleGroups[i], tokens: tokens),
                  ],
              ],

              // Typeset LaTeX formulas for Adaptive Router
              if (node.id == 'adaptive_router') ...[
                const SizedBox(height: LyraSpacing.md),
                _AdaptiveRouterFormulasSection(
                  useTwoColumns: useTwoColumns,
                  triageEnabled: triageEnabled,
                  tokens: tokens,
                ),
              ],

              if (node.controls.isNotEmpty) ...[
                const SizedBox(height: LyraSpacing.md),
                Text(
                  'Controls in this view',
                  style: LyraTypography.small(tokens).copyWith(
                    color: tokens.textMuted,
                    fontWeight: FontWeight.w600,
                    fontSize: 11.5,
                  ),
                ),
                const SizedBox(height: LyraSpacing.xs),
                Wrap(
                  spacing: LyraSpacing.xs,
                  runSpacing: LyraSpacing.xs,
                  children: [
                    for (final control in node.controls)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: LyraSpacing.sm,
                          vertical: 3.0,
                        ),
                        decoration: BoxDecoration(
                          color: tokens.secondary,
                          borderRadius: LyraRadius.smRadius,
                          border: Border.all(color: tokens.borderSubtle),
                        ),
                        child: Text(
                          control,
                          style: LyraTypography.small(tokens).copyWith(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            color: tokens.secondaryForeground,
                          ),
                        ),
                      ),
                  ],
                ),
              ],

              if (node.terms.isNotEmpty) ...[
                const SizedBox(height: LyraSpacing.md),
                Text(
                  'Key concepts',
                  style: LyraTypography.small(tokens).copyWith(
                    color: tokens.textMuted,
                    fontWeight: FontWeight.w600,
                    fontSize: 11.5,
                  ),
                ),
                const SizedBox(height: LyraSpacing.xs),
                if (useTwoColumns && node.terms.length == 2)
                  IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _GuideTermCard(
                            term: node.terms[0],
                            tokens: tokens,
                          ),
                        ),
                        const SizedBox(width: LyraSpacing.sm),
                        Expanded(
                          child: _GuideTermCard(
                            term: node.terms[1],
                            tokens: tokens,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  for (var i = 0; i < node.terms.length; i++) ...[
                    if (i > 0) const SizedBox(height: LyraSpacing.xs),
                    _GuideTermCard(term: node.terms[i], tokens: tokens),
                  ],
              ],
            ],
          ),
        );
      },
    );
  }
}

class _GuideTermCard extends StatelessWidget {
  final _GuideTerm term;
  final LyraThemeTokens tokens;

  const _GuideTermCard({required this.term, required this.tokens});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(LyraSpacing.sm),
      decoration: BoxDecoration(
        color: tokens.surfaceElevated,
        borderRadius: LyraRadius.smRadius,
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            term.name,
            style: LyraTypography.small(
              tokens,
            ).copyWith(fontWeight: FontWeight.w600, color: tokens.text),
          ),
          const SizedBox(height: 2.0),
          Text(
            term.summary,
            style: LyraTypography.small(
              tokens,
            ).copyWith(color: tokens.textMuted, height: 1.4),
          ),
        ],
      ),
    );
  }
}

class _RuleGroupCard extends StatelessWidget {
  final _RuleGroup group;
  final LyraThemeTokens tokens;

  const _RuleGroupCard({required this.group, required this.tokens});

  @override
  Widget build(BuildContext context) {
    final accent = _toneColor(tokens, group.tone);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(LyraSpacing.sm),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.05),
        borderRadius: LyraRadius.smRadius,
        border: Border.all(color: accent.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 7.0,
                height: 7.0,
                decoration: BoxDecoration(
                  color: accent,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: LyraSpacing.xs + 2.0),
              Expanded(
                child: Text(
                  group.heading,
                  style: LyraTypography.small(
                    tokens,
                  ).copyWith(fontWeight: FontWeight.w600, color: tokens.text),
                ),
              ),
            ],
          ),
          const SizedBox(height: LyraSpacing.xs),
          for (var i = 0; i < group.bullets.length; i++) ...[
            if (i > 0) const SizedBox(height: 4.0),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 6.0),
                  child: Container(
                    width: 4.0,
                    height: 4.0,
                    decoration: BoxDecoration(
                      color: accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                const SizedBox(width: LyraSpacing.xs + 2.0),
                Expanded(
                  child: Text(
                    group.bullets[i],
                    style: LyraTypography.small(
                      tokens,
                    ).copyWith(color: tokens.textMuted, height: 1.4),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _PrivacyNoteLine extends StatelessWidget {
  final LyraThemeTokens tokens;
  final String text;

  const _PrivacyNoteLine({required this.tokens, required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 5.0),
          child: Container(
            width: 4.0,
            height: 4.0,
            decoration: BoxDecoration(
              color: tokens.textMuted,
              shape: BoxShape.circle,
            ),
          ),
        ),
        const SizedBox(width: LyraSpacing.xs + 2.0),
        Expanded(
          child: Text(
            text,
            style: LyraTypography.small(
              tokens,
            ).copyWith(color: tokens.textMuted, fontSize: 12.0, height: 1.4),
          ),
        ),
      ],
    );
  }
}
