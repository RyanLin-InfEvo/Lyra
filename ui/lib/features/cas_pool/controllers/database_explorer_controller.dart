// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'package:flutter/foundation.dart';

import '../../../core/bridge/lyra_bridge.dart';
import '../models/database_stats.dart';

/// State controller managing SQLite database metrics, WAL checkpointing,
/// vacuuming operations, PRAGMA integrity verification, and the SQLite Data Browser.
class DatabaseExplorerController extends ChangeNotifier {
  final LyraBridge? _bridge;

  DatabaseStats _stats;
  List<TableStatItem> _tableStats;
  final Map<String, TableData> _tableDataCache;

  // Remote browse state (used when connected to LyraBridge)
  List<String> _remoteColumns = const [];
  List<Map<String, dynamic>> _remoteRows = const [];
  int _remoteFilteredTotal = 0;
  int _remoteTableTotal = 0;
  int _browseCallId = 0;

  bool _isLoading = false;
  bool _isCheckpointing = false;
  bool _isVacuuming = false;
  bool _isVerifyingIntegrity = false;
  bool _lastActionIsError = false;
  String? _lastIntegrityStatus;
  String? _lastActionMessage;
  bool _disposed = false;

  // Data Browser state
  String _selectedTable;
  String _searchQuery = '';
  int _currentPage = 1;
  int _pageSize;
  bool _isLoadingTableData = false;
  List<Map<String, dynamic>>? _cachedFilteredRows;

  /// Canonical 21-table list in lyra.db matching Core's `DatabaseMaintenanceService::kAllowedTables`.
  static const List<String> defaultTables = [
    'Entity',
    'Track',
    'Artist',
    'Artist_Alias',
    'Album',
    'Work',
    'Playlist',
    'Tag',
    'Asset',
    'Audio',
    'Image',
    'Text',
    'Source_Data',
    'System_Config',
    'Audio_Asset',
    'Track_Artist',
    'Track_Album',
    'Playlist_Track',
    'Entity_Images',
    'Entity_Tag',
    'Entity_Text',
  ];

  /// Set of canonical junction table names.
  static const Set<String> canonicalJunctionTables = {
    'Audio_Asset',
    'Track_Artist',
    'Track_Album',
    'Playlist_Track',
    'Entity_Images',
    'Entity_Tag',
    'Entity_Text',
  };

  /// Creates a new [DatabaseExplorerController] backed by optional [bridge]
  /// or explicit [initialStats] / [initialTableData] for isolated tests.
  DatabaseExplorerController({
    LyraBridge? bridge,
    bool autoLoad = false,
    DatabaseStats? initialStats,
    List<TableStatItem>? initialTableStats,
    Map<String, TableData>? initialTableData,
    String initialTable = 'Entity',
    int initialPageSize = 50,
  }) : _bridge = bridge,
       _stats = initialStats ?? DatabaseStats.defaults(),
       _tableStats = initialTableStats != null
           ? List<TableStatItem>.from(initialTableStats)
           : const <TableStatItem>[],
       _tableDataCache = initialTableData != null
           ? Map<String, TableData>.from(initialTableData)
           : <String, TableData>{},
       _selectedTable = initialTable,
       _pageSize = initialPageSize.clamp(1, 1000) {
    if (autoLoad && _bridge != null) {
      loadStats();
      loadTableData();
    }
  }

  /// Whether this controller has been disposed.
  bool get isDisposed => _disposed;

  /// Whether this controller is connected to a [LyraBridge].
  bool get hasBridge => _bridge != null;

  /// Active SQLite file statistics and metrics.
  DatabaseStats get stats => _stats;

  /// Unmodifiable view of table-level record statistics.
  List<TableStatItem> get tableStats => List.unmodifiable(_tableStats);

  /// Whether statistics are currently being refreshed from SQLite.
  bool get isLoading => _isLoading;

  /// Whether a WAL checkpoint operation is currently executing.
  bool get isCheckpointing => _isCheckpointing;

  /// Whether a database VACUUM operation is currently executing.
  bool get isVacuuming => _isVacuuming;

  /// Whether a PRAGMA integrity_check pass is currently executing.
  bool get isVerifyingIntegrity => _isVerifyingIntegrity;

  /// Whether table data is currently loading.
  bool get isLoadingTableData => _isLoadingTableData;

  /// Whether any asynchronous maintenance or query operation is active.
  bool get isBusy =>
      _isLoading ||
      _isCheckpointing ||
      _isVacuuming ||
      _isVerifyingIntegrity ||
      _isLoadingTableData;

  /// Whether the most recent maintenance operation resulted in an error state.
  bool get lastActionIsError => _lastActionIsError;

  /// Result of the most recent integrity check (e.g. 'OK' or specific error string).
  String? get lastIntegrityStatus => _lastIntegrityStatus;

  /// User-facing descriptive message resulting from the most recent maintenance operation.
  String? get lastActionMessage => _lastActionMessage;

  // ---------------------------------------------------------------------------
  // Data Browser Getters & Operations
  // ---------------------------------------------------------------------------

  /// Dynamically driven list of browsable tables from `db.stats.table_stats`.
  List<String> get availableTables {
    if (_tableStats.isNotEmpty) {
      return List.unmodifiable(_tableStats.map((t) => t.tableName));
    }
    return defaultTables;
  }

  /// Returns the [TableStatItem] for [tableName], if loaded.
  TableStatItem? tableStatFor(String tableName) {
    for (final item in _tableStats) {
      if (item.tableName == tableName) return item;
    }
    return null;
  }

  /// Whether [tableName] is a many-to-many junction table.
  bool isJunctionTable(String tableName) {
    final stat = tableStatFor(tableName);
    if (stat != null) return stat.isJunction;
    return canonicalJunctionTables.contains(tableName);
  }

  /// Currently selected table name for browsing.
  String get selectedTable => _selectedTable;

  /// Active search/filter string applied across all columns.
  String get searchQuery => _searchQuery;

  /// Current active page index (1-indexed).
  int get currentPage => _currentPage;

  /// Number of records displayed per page (1..1000, default 50).
  int get pageSize => _pageSize;

  /// Column names of the currently selected table.
  List<String> get currentColumns {
    if (_bridge != null) {
      return _remoteColumns;
    }
    return _tableDataCache[_selectedTable]?.columns ?? const [];
  }

  /// Raw unfiltered rows for the currently selected table (offline/local mode).
  List<Map<String, dynamic>> get _rawRowsForSelectedTable {
    return _tableDataCache[_selectedTable]?.rows ?? const [];
  }

  /// Rows filtered case-insensitively across all columns by [searchQuery] (offline/local mode).
  List<Map<String, dynamic>> get _filteredRows {
    if (_cachedFilteredRows != null) {
      return _cachedFilteredRows!;
    }
    final rows = _rawRowsForSelectedTable;
    if (_searchQuery.trim().isEmpty) {
      return _cachedFilteredRows = rows;
    }
    final query = _searchQuery.trim().toLowerCase();
    return _cachedFilteredRows = rows.where((row) {
      for (final value in row.values) {
        if (value != null && value.toString().toLowerCase().contains(query)) {
          return true;
        }
      }
      return false;
    }).toList();
  }

  /// Total count of rows in the selected table before filtering.
  int get totalTableCount =>
      _bridge != null ? _remoteTableTotal : _rawRowsForSelectedTable.length;

  /// Total count of rows matching the current filter.
  int get filteredRowCount =>
      _bridge != null ? _remoteFilteredTotal : _filteredRows.length;

  /// Total number of pages based on [filteredRowCount] and [pageSize] (at least 1).
  int get totalPages {
    if (filteredRowCount <= 0) return 1;
    final pages = (filteredRowCount / _pageSize).ceil();
    return pages < 1 ? 1 : pages;
  }

  /// Current slice of rows displayed on [currentPage].
  List<Map<String, dynamic>> get pagedRows {
    if (_bridge != null) {
      return _remoteRows;
    }
    final filtered = _filteredRows;
    if (filtered.isEmpty) return const [];
    final startIndex = (_currentPage - 1) * _pageSize;
    if (startIndex >= filtered.length) return const [];
    final endIndex = (startIndex + _pageSize).clamp(0, filtered.length);
    return filtered.sublist(startIndex, endIndex);
  }

  /// Switches active table for browsing, resetting page to 1 and clearing filter.
  void selectTable(String table) {
    if (_disposed) return;
    if (_selectedTable == table) return;
    _selectedTable = table;
    _searchQuery = '';
    _cachedFilteredRows = null;
    _currentPage = 1;
    if (_bridge != null) {
      _remoteColumns = const [];
      _remoteRows = const [];
      _remoteFilteredTotal = 0;
      _remoteTableTotal = 0;
      notifyListeners();
      loadTableData();
    } else {
      _currentPage = _currentPage.clamp(1, totalPages);
      notifyListeners();
    }
  }

  /// Sets search query filter across all columns, resetting page to 1.
  void setSearchQuery(String query) {
    if (_disposed) return;
    if (_searchQuery == query) return;
    _searchQuery = query;
    _cachedFilteredRows = null;
    _currentPage = 1;
    if (_bridge != null) {
      notifyListeners();
      loadTableData();
    } else {
      _currentPage = _currentPage.clamp(1, totalPages);
      notifyListeners();
    }
  }

  /// Sets number of records displayed per page (1..1000), clamping current page to totalPages.
  void setPageSize(int size) {
    if (_disposed) return;
    final newSize = size.clamp(1, 1000);
    if (_pageSize == newSize) return;
    _pageSize = newSize;
    _cachedFilteredRows = null;
    _currentPage = _currentPage.clamp(1, totalPages);
    notifyListeners();
    if (_bridge != null) {
      loadTableData();
    }
  }

  /// Navigates to a specific database table and applies an optional search query filter.
  void navigateToTable(String table, {String filter = ''}) {
    if (_disposed) return;
    _selectedTable = table;
    final trimmed = filter.trim();
    _searchQuery = trimmed.isNotEmpty ? trimmed : '';
    _cachedFilteredRows = null;
    _currentPage = 1;
    if (_bridge != null) {
      _remoteColumns = const [];
      _remoteRows = const [];
      _remoteFilteredTotal = 0;
      _remoteTableTotal = 0;
      notifyListeners();
      loadTableData();
    } else {
      _currentPage = _currentPage.clamp(1, totalPages);
      notifyListeners();
    }
  }

  /// Navigates to the next page if not already at the last page.
  void nextPage() {
    if (_disposed) return;
    if (_currentPage < totalPages) {
      _currentPage++;
      notifyListeners();
      if (_bridge != null) {
        loadTableData();
      }
    }
  }

  /// Navigates to the previous page if not already at the first page.
  void previousPage() {
    if (_disposed) return;
    if (_currentPage > 1) {
      _currentPage--;
      notifyListeners();
      if (_bridge != null) {
        loadTableData();
      }
    }
  }

  /// Navigates to an explicit page, clamping to [1, totalPages].
  void goToPage(int page) {
    if (_disposed) return;
    final clamped = page.clamp(1, totalPages);
    if (_currentPage != clamped) {
      _currentPage = clamped;
      notifyListeners();
      if (_bridge != null) {
        loadTableData();
      }
    }
  }

  Map<String, dynamic>? _extractDataMap(
    Map<String, dynamic> response,
    String fallbackError,
  ) {
    final code = response['code'];
    final status = response['status']?.toString();
    if (status == 'error' || (code is int && (code < 200 || code >= 300))) {
      final err = response['error'];
      final msg =
          (err is Map ? err['message']?.toString() : null) ??
          response['message']?.toString() ??
          fallbackError;
      _lastActionIsError = true;
      _lastActionMessage = msg;
      return null;
    }
    final data = response['data'];
    if (data is Map) {
      return Map<String, dynamic>.from(data);
    }
    return null;
  }

  int _parseInt(dynamic val, {int fallback = 0}) {
    if (val is int) return val;
    if (val is num) return val.toInt();
    if (val is String) return int.tryParse(val) ?? fallback;
    return fallback;
  }

  /// Fetches the active table page via `db.browse_table`.
  Future<void> loadTableData() async {
    if (_disposed) return;
    final bridge = _bridge;
    if (bridge == null) return;

    final callId = ++_browseCallId;
    _isLoadingTableData = true;
    notifyListeners();

    try {
      final trimmedSearch = _searchQuery.trim();
      final params = <String, dynamic>{
        'table': _selectedTable,
        'offset': (_currentPage - 1) * _pageSize,
        'limit': _pageSize,
        if (trimmedSearch.isNotEmpty) 'search': trimmedSearch,
      };
      final response = await bridge.executeCommand('db.browse_table', params);
      if (_disposed || callId != _browseCallId) return;

      final data = _extractDataMap(response, 'Failed to browse table.');
      if (data != null) {
        final rawCols = data['columns'];
        final rawRows = data['rows'];
        _remoteColumns = rawCols is List
            ? rawCols.map((c) => c.toString()).toList()
            : const [];
        _remoteRows = rawRows is List
            ? rawRows
                  .whereType<Map>()
                  .map((r) => Map<String, dynamic>.from(r))
                  .toList()
            : const [];
        _remoteFilteredTotal = _parseInt(
          data['total'],
          fallback: _remoteRows.length,
        );
        _remoteTableTotal = _parseInt(
          data['table_total'],
          fallback: _remoteFilteredTotal,
        );
        _currentPage = _currentPage.clamp(1, totalPages);
      }
    } catch (e) {
      if (_disposed || callId != _browseCallId) return;
      _lastActionIsError = true;
      _lastActionMessage = 'Failed to browse table $_selectedTable: $e';
    } finally {
      if (!_disposed && callId == _browseCallId) {
        _isLoadingTableData = false;
        notifyListeners();
      }
    }
  }

  /// Reloads or refreshes table data for the active view.
  Future<void> refreshTableData() async {
    if (_disposed) return;
    if (_bridge != null) {
      await loadTableData();
      return;
    }
    _cachedFilteredRows = null;
    _currentPage = _currentPage.clamp(1, totalPages);
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Maintenance & Query Actions (`db.stats`, `db.checkpoint`, `db.vacuum`, `db.integrity_check`)
  // ---------------------------------------------------------------------------

  /// Refreshes SQLite database file metrics and all 21 table record counts via `db.stats`.
  Future<void> loadStats() async {
    if (_disposed || _isLoading) return;
    final bridge = _bridge;
    if (bridge == null) return;

    _isLoading = true;
    notifyListeners();

    bool tableReassigned = false;
    try {
      final response = await bridge.executeCommand(
        'db.stats',
        const <String, dynamic>{},
      );
      if (_disposed) return;
      final data = _extractDataMap(response, 'Failed to load database stats.');
      if (data != null) {
        _stats = DatabaseStats.fromJson(data);
        final rawTableStats = data['table_stats'];
        if (rawTableStats is List) {
          _tableStats = rawTableStats
              .whereType<Map>()
              .map((t) => TableStatItem.fromJson(Map<String, dynamic>.from(t)))
              .where((t) => t.tableName.isNotEmpty)
              .toList();
          if (_tableStats.isNotEmpty &&
              !_tableStats.any((t) => t.tableName == _selectedTable)) {
            _selectedTable = _tableStats.first.tableName;
            tableReassigned = true;
          }
        }
      }
    } catch (e) {
      if (!_disposed) {
        _lastActionIsError = true;
        _lastActionMessage = 'Failed to load database stats: $e';
      }
    } finally {
      _isLoading = false;
      if (!_disposed) {
        notifyListeners();
      }
    }

    if (tableReassigned && !_disposed) {
      await loadTableData();
    }
  }

  /// Checkpoints the write-ahead log (WAL) frames into the main database file via `db.checkpoint`.
  Future<void> checkpointWal() async {
    if (_disposed ||
        _isCheckpointing ||
        _isVacuuming ||
        _isVerifyingIntegrity) {
      return;
    }

    _isCheckpointing = true;
    notifyListeners();

    final bridge = _bridge;
    if (bridge == null) {
      _stats = _stats.copyWith(walUncommittedPages: 0, walSizeBytes: 32768);
      _lastActionIsError = false;
      _lastActionMessage =
          'WAL checkpoint completed. 0 uncommitted frames remaining.';
      _isCheckpointing = false;
      if (!_disposed) notifyListeners();
      return;
    }

    try {
      final response = await bridge.executeCommand(
        'db.checkpoint',
        const <String, dynamic>{},
      );
      if (_disposed) return;
      final data = _extractDataMap(response, 'WAL checkpoint failed.');
      if (data != null) {
        final busy = data['busy'] == true;
        final checkpointed = _parseInt(data['checkpointed_frames']);
        final remaining = _parseInt(data['remaining_frames']);
        final walSize = _parseInt(
          data['wal_size_bytes'],
          fallback: _stats.walSizeBytes,
        );
        _stats = _stats.copyWith(
          walUncommittedPages: remaining,
          walSizeBytes: walSize,
        );
        _lastActionIsError = false;
        _lastActionMessage = busy
            ? 'WAL checkpoint partially completed ($checkpointed frames flushed, $remaining remaining; readers active).'
            : 'WAL checkpoint completed. $checkpointed frames flushed, $remaining remaining.';
      }
    } catch (e) {
      if (!_disposed) {
        _lastActionIsError = true;
        _lastActionMessage = 'WAL checkpoint failed: $e';
      }
    } finally {
      _isCheckpointing = false;
      if (!_disposed) {
        notifyListeners();
      }
    }

    if (!_disposed) {
      await loadStats();
    }
  }

  /// Executes VACUUM on the SQLite database via `db.vacuum`.
  Future<void> vacuumDatabase() async {
    if (_disposed ||
        _isCheckpointing ||
        _isVacuuming ||
        _isVerifyingIntegrity) {
      return;
    }

    _isVacuuming = true;
    notifyListeners();

    final bridge = _bridge;
    if (bridge == null) {
      final reclaimed = _stats.reclaimableSizeBytes;
      final newSize = (_stats.databaseSizeBytes - reclaimed).clamp(
        0,
        _stats.databaseSizeBytes,
      );
      _stats = _stats.copyWith(
        databaseSizeBytes: newSize,
        reclaimableSizeBytes: 0,
        walUncommittedPages: 0,
        walSizeBytes: 32768,
      );
      _lastActionIsError = false;
      _lastActionMessage =
          'Database vacuum completed. Reclaimed ${DatabaseStats.formatBytes(reclaimed)} of fragmented space.';
      _isVacuuming = false;
      if (!_disposed) notifyListeners();
      return;
    }

    try {
      final response = await bridge.executeCommand(
        'db.vacuum',
        const <String, dynamic>{},
      );
      if (_disposed) return;
      final data = _extractDataMap(response, 'Database vacuum failed.');
      if (data != null) {
        final reclaimed = _parseInt(data['reclaimed_bytes']);
        final sizeAfter = _parseInt(
          data['size_after_bytes'],
          fallback: _stats.databaseSizeBytes,
        );
        _stats = _stats.copyWith(
          databaseSizeBytes: sizeAfter,
          reclaimableSizeBytes: 0,
        );
        _lastActionIsError = false;
        _lastActionMessage =
            'Database vacuum completed. Reclaimed ${DatabaseStats.formatBytes(reclaimed)} of fragmented space.';
      }
    } catch (e) {
      if (!_disposed) {
        _lastActionIsError = true;
        _lastActionMessage = 'Database vacuum failed: $e';
      }
    } finally {
      _isVacuuming = false;
      if (!_disposed) {
        notifyListeners();
      }
    }

    if (!_disposed) {
      await loadStats();
    }
  }

  /// Executes PRAGMA integrity_check against SQLite database schema and indices via `db.integrity_check`.
  Future<void> verifyIntegrity({
    String mockResult = 'OK',
    bool simulateError = false,
  }) async {
    if (_disposed ||
        _isCheckpointing ||
        _isVacuuming ||
        _isVerifyingIntegrity) {
      return;
    }

    _isVerifyingIntegrity = true;
    notifyListeners();

    final bridge = _bridge;
    if (bridge == null) {
      final status = simulateError
          ? 'PRAGMA integrity_check failed'
          : mockResult;
      _lastIntegrityStatus = status;
      _stats = _stats.copyWith(integrityStatus: status);
      if (status != 'OK' || simulateError) {
        _lastActionIsError = true;
        _lastActionMessage = 'Database integrity check failed: $status.';
      } else {
        _lastActionIsError = false;
        _lastActionMessage = 'Database integrity check passed: OK.';
      }
      _isVerifyingIntegrity = false;
      if (!_disposed) notifyListeners();
      return;
    }

    try {
      final response = await bridge.executeCommand(
        'db.integrity_check',
        const <String, dynamic>{},
      );
      if (_disposed) return;
      final data = _extractDataMap(
        response,
        'Database integrity check failed.',
      );
      if (data != null) {
        final ok = data['ok'] == true;
        final status = data['status']?.toString() ?? (ok ? 'OK' : 'FAILED');
        final rawErrors = data['errors'];
        final errors = rawErrors is List
            ? rawErrors.map((e) => e.toString()).toList()
            : const <String>[];
        _lastIntegrityStatus = status;
        _stats = _stats.copyWith(integrityStatus: status);
        if (ok && status == 'OK') {
          _lastActionIsError = false;
          _lastActionMessage = 'Database integrity check passed: OK.';
        } else {
          _lastActionIsError = true;
          final detail = errors.isNotEmpty ? errors.join('; ') : status;
          _lastActionMessage = 'Database integrity check failed: $detail.';
        }
      }
    } catch (e) {
      if (!_disposed) {
        _lastIntegrityStatus = 'FAILED';
        _stats = _stats.copyWith(integrityStatus: 'FAILED');
        _lastActionIsError = true;
        _lastActionMessage = 'Database integrity check failed: $e';
      }
    } finally {
      _isVerifyingIntegrity = false;
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  /// Clears the last user-facing action message and resets the error flag.
  void clearActionMessage() {
    if (_disposed) return;
    if (_lastActionMessage == null && !_lastActionIsError) return;
    _lastActionMessage = null;
    _lastActionIsError = false;
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Lifecycle Management
  // ---------------------------------------------------------------------------

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
