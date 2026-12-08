import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/notification_models.dart';
import '../services/notistar_bridge.dart';
import '../utils/formatters.dart';
import '../utils/search_matcher.dart';
import '../widgets/app_icon_avatar.dart';
import '../widgets/date_filter_sheet.dart';
import '../widgets/notification_detail_sheet.dart';
import '../widgets/notification_tile.dart';
import '../widgets/person_call_history_sheet.dart';
import '../widgets/screen_time_tab.dart';
import '../widgets/service_health_sheet.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.api});

  final NotistarApi api;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  static const int _pageSize = 60;

  int _tabIndex = 0;
  bool _showAppsView = false;

  ServiceStatus _status = ServiceStatus.initial;
  CaptureSettings _settings = CaptureSettings.defaults;
  ArchiveStats _stats = ArchiveStats.empty;

  List<NotificationRecord> _notifications = [];
  List<AppSummary> _appSummaries = [];
  int _matchingCount = 0;

  ScreenTimeReport _screenTimeReport = ScreenTimeReport.empty;
  bool _loadingScreenTime = true;
  int _screenTimeDayOffset = 0;
  int? _screenTimeDayStartMs;

  bool _loadingFeed = true;
  bool _loadingMore = false;
  bool _hasMore = true;

  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _appsSearchController = TextEditingController();
  final FocusNode _feedSearchFocusNode = FocusNode();
  final FocusNode _appsSearchFocusNode = FocusNode();
  final ScrollController _feedScrollController = ScrollController();
  Timer? _searchDebounce;
  StreamSubscription<Map<dynamic, dynamic>>? _eventSub;

  FeedSearchFilters _filters = FeedSearchFilters.empty;
  int _feedRequestSeq = 0;
  String _appsSearchQuery = '';
  bool _hideCallLogBanner = false;

  bool get _isAllSelected =>
      !_showAppsView &&
      _filters.selectedPackages.isEmpty &&
      _filters.filterMode == 'all' &&
      !_filters.starredOnly &&
      _filters.timePreset == 'any' &&
      _filters.sortOrder == 'newest';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _feedScrollController.addListener(_onFeedScroll);
    _listenEvents();
    _initialLoad();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchDebounce?.cancel();
    _eventSub?.cancel();
    _searchController.dispose();
    _appsSearchController.dispose();
    _feedSearchFocusNode.dispose();
    _appsSearchFocusNode.dispose();
    _feedScrollController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshAll(silent: true);
    }
  }

  void _listenEvents() {
    _eventSub = widget.api.events.listen((event) {
      final type = event['type'];
      if (type == 'service_status') {
        final connected = event['listenerConnected'] == true;
        if (mounted) {
          setState(() {
            _status = ServiceStatus(
              notificationAccessGranted: _status.notificationAccessGranted,
              listenerConnected: connected,
              batteryOptimizationIgnored: _status.batteryOptimizationIgnored,
              keepAliveRunning: _status.keepAliveRunning,
              postNotificationsGranted: _status.postNotificationsGranted,
              callLogGranted: _status.callLogGranted,
              androidSdkInt: _status.androidSdkInt,
              manufacturer: _status.manufacturer,
              model: _status.model,
            );
          });
        }
      } else if (type == 'notification_added') {
        final data = event['data'];
        if (data is Map) {
          final record = NotificationRecord.fromMap(data);
          _handleLiveNotificationAdded(record);
        }
      } else if (type == 'notification_updated') {
        final data = event['data'];
        if (data is Map) {
          final record = NotificationRecord.fromMap(data);
          _handleLiveNotificationUpdated(record);
        }
      } else if (type == 'bulk_refresh') {
        _refreshStats();
        _loadApps();
        _loadFeed(reset: true);
      } else if (type == 'notification_removed') {
        final key = event['key'] as String?;
        final removedAt = (event['removedAt'] as num?)?.toInt();
        if (key != null && removedAt != null && mounted) {
          setState(() {
            _notifications = _notifications
                .map((n) => n.notificationKey == key && n.removedAt == null
                    ? n.copyWith(removedAt: removedAt)
                    : n)
                .toList();
          });
        }
      }
    });
  }

  void _handleLiveNotificationAdded(NotificationRecord record) {
    if (!mounted) return;
    if (_settings.ignoredPackages.contains(record.packageName)) return;

    final matchesPackage = _filters.selectedPackages.isEmpty ||
        _filters.selectedPackages.contains(record.packageName);
    final matchesMode = switch (_filters.filterMode) {
      'calls' => record.isCall,
      'deleted' => record.isDeletedNotice,
      _ => true,
    };
    final matchesStarred = !_filters.starredOnly || record.isStarred;
    final fromMs = _filters.fromMs;
    final toMs = _filters.toMs;
    final matchesDate = (fromMs == null || record.capturedAt >= fromMs) &&
        (toMs == null || record.capturedAt <= toMs);
    final matchesQuery = matchesNotificationRecord(record, _filters.query);

    final isToday = isSameCalendarDay(
      record.capturedAt,
      DateTime.now().millisecondsSinceEpoch,
    );

    final matchesCurrentFilter = matchesPackage &&
        matchesMode &&
        matchesStarred &&
        matchesDate &&
        matchesQuery;

    setState(() {
      if (matchesCurrentFilter && !_notifications.any((e) => e.id == record.id)) {
        final updated = [record, ..._notifications]
          ..sort((a, b) {
            final cmp = _filters.sortOrder == 'oldest'
                ? a.capturedAt.compareTo(b.capturedAt)
                : b.capturedAt.compareTo(a.capturedAt);
            if (cmp != 0) return cmp;
            return _filters.sortOrder == 'oldest'
                ? a.id.compareTo(b.id)
                : b.id.compareTo(a.id);
          });
        _notifications = updated;
        _matchingCount++;
      }
      _stats = ArchiveStats(
        totalCount: _stats.totalCount + 1,
        starredCount: _stats.starredCount,
        todayCount: _stats.todayCount + (isToday ? 1 : 0),
        appCount: _stats.appCount,
        oldestAt: _stats.oldestAt ?? record.capturedAt,
        newestAt: _stats.newestAt == null || record.capturedAt > _stats.newestAt!
            ? record.capturedAt
            : _stats.newestAt,
        dbSizeBytes: _stats.dbSizeBytes,
      );
    });
    _loadApps();
  }

  void _handleLiveNotificationUpdated(NotificationRecord record) {
    if (!mounted) return;
    setState(() {
      _notifications = _notifications
          .map((n) => n.id == record.id ? record : n)
          .toList();
    });
  }

  Future<void> _initialLoad() async {
    await _refreshAll();
  }

  Future<void> _refreshAll({bool silent = false}) async {
    try {
      final statusFuture = widget.api.ensureListenerBound();
      final settingsFuture = widget.api.getSettings();
      final statsFuture = widget.api.getStats();

      final status = await statusFuture;
      final settings = await settingsFuture;
      final stats = await statsFuture;

      if (!mounted) return;
      setState(() {
        _status = status;
        _settings = settings;
        _stats = stats;
      });

      await Future.wait([
        _loadFeed(reset: true, silent: silent),
        _loadApps(),
        _loadScreenTime(silent: silent),
      ]);
    } catch (_) {
      if (mounted) {
        setState(() => _loadingFeed = false);
      }
    }
  }

  Future<void> _loadFeed({required bool reset, bool silent = false}) async {
    late final int seq;
    if (reset) {
      seq = ++_feedRequestSeq;
      if (!silent) {
        setState(() {
          _loadingFeed = true;
          _hasMore = true;
        });
      }
    } else {
      if (_loadingMore || !_hasMore) return;
      seq = _feedRequestSeq;
      setState(() => _loadingMore = true);
    }

    final offset = reset ? 0 : _notifications.length;
    final cleanQuery = _filters.query.trim();
    final pkgList = _filters.selectedPackages.isEmpty
        ? null
        : _filters.selectedPackages.toList();
    final fromMs = _filters.fromMs;
    final toMs = _filters.toMs;

    try {
      final itemsFuture = widget.api.getNotifications(
        limit: _pageSize,
        offset: offset,
        search: cleanQuery.isEmpty ? null : cleanQuery,
        packageNames: pkgList,
        filterMode: _filters.filterMode == 'all' ? null : _filters.filterMode,
        starredOnly: _filters.starredOnly,
        fromMs: fromMs,
        toMs: toMs,
        sortOrder: _filters.sortOrder == 'newest' ? null : _filters.sortOrder,
      );
      final countFuture = reset
          ? widget.api.countNotifications(
              search: cleanQuery.isEmpty ? null : cleanQuery,
              packageNames: pkgList,
              filterMode:
                  _filters.filterMode == 'all' ? null : _filters.filterMode,
              starredOnly: _filters.starredOnly,
              fromMs: fromMs,
              toMs: toMs,
            )
          : Future.value(_matchingCount);

      final items = await itemsFuture;
      final count = await countFuture;

      if (!mounted || seq != _feedRequestSeq) return;
      setState(() {
        if (reset) {
          _notifications = items;
          _matchingCount = count;
          _loadingFeed = false;
        } else {
          final existingIds = _notifications.map((e) => e.id).toSet();
          _notifications = [
            ..._notifications,
            ...items.where((e) => !existingIds.contains(e.id)),
          ];
          _loadingMore = false;
        }
        _hasMore = items.length >= _pageSize;
      });
    } catch (_) {
      if (!mounted || seq != _feedRequestSeq) return;
      setState(() {
        _loadingFeed = false;
        _loadingMore = false;
      });
    }
  }

  Future<void> _loadScreenTime({bool silent = false}) async {
    if (!silent) {
      setState(() => _loadingScreenTime = true);
    }
    try {
      final report = await widget.api.getScreenTimeReport(
        dayOffset: _screenTimeDayOffset,
        dayStartMs: _screenTimeDayStartMs,
      );
      if (!mounted) return;
      setState(() {
        _screenTimeReport = report;
        _screenTimeDayOffset = report.dayOffset;
        _loadingScreenTime = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingScreenTime = false);
    }
  }

  Future<void> _loadApps() async {
    final apps = await widget.api.getAppSummaries();
    if (!mounted) return;
    setState(() => _appSummaries = apps);
  }

  void _onFeedScroll() {
    if (_showAppsView) return;
    if (_feedScrollController.position.pixels >=
        _feedScrollController.position.maxScrollExtent - 300) {
      _loadFeed(reset: false);
    }
  }

  void _onSearchChanged(String value, {bool immediate = false}) {
    _searchDebounce?.cancel();
    setState(() => _filters = _filters.copyWith(query: value));
    if (immediate) {
      _loadFeed(reset: true);
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 200), () {
      if (!mounted) return;
      _loadFeed(reset: true);
    });
  }

  void _onAppsSearchChanged(String value) {
    setState(() => _appsSearchQuery = value);
  }

  void _selectAppFromFilter(AppSummary app) {
    final q = _filters.query.trim().toLowerCase();
    final clearQuery = q.isNotEmpty &&
        (app.appName.toLowerCase().contains(q) ||
            app.packageName.toLowerCase().contains(q));
    if (clearQuery) {
      _searchDebounce?.cancel();
      _searchController.clear();
    }
    _appsSearchController.clear();
    setState(() {
      _showAppsView = false;
      _appsSearchQuery = '';
      _filters = _filters.copyWith(
        query: clearQuery ? '' : _filters.query,
        selectedPackages: {app.packageName},
      );
    });
    _loadFeed(reset: true);
  }

  Future<void> _toggleStar(NotificationRecord record) async {
    final next = !record.isStarred;
    final ok = await widget.api.setStarred(record.id, next);
    if (!ok || !mounted) return;
    setState(() {
      if (_filters.starredOnly && !next) {
        _notifications.removeWhere((n) => n.id == record.id);
        if (_matchingCount > 0) _matchingCount -= 1;
      } else {
        _notifications = _notifications
            .map((n) => n.id == record.id ? n.copyWith(isStarred: next) : n)
            .toList();
      }
    });
    await _refreshStats();
  }

  void _toggleStarredFilter() {
    setState(() {
      _showAppsView = false;
      _filters = _filters.copyWith(starredOnly: !_filters.starredOnly);
    });
    _loadFeed(reset: true);
  }

  Future<void> _copyRecord(NotificationRecord record) async {
    final text = [record.displayTitle, record.displayBody]
        .where((s) => s.trim().isNotEmpty)
        .join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Copied to clipboard')),
    );
  }

  List<AppSummary> get _filteredAppSummaries {
    final q = _appsSearchQuery.trim().toLowerCase();
    if (q.isEmpty) return _appSummaries;
    return _appSummaries.where((a) {
      return a.appName.toLowerCase().contains(q) ||
          a.packageName.toLowerCase().contains(q);
    }).toList();
  }

  String _appNameForPackage(String packageName) {
    for (final app in _appSummaries) {
      if (app.packageName == packageName) return app.appName;
    }
    return packageName;
  }

  Future<void> _refreshStats() async {
    final stats = await widget.api.getStats();
    if (mounted) setState(() => _stats = stats);
  }

  Future<void> _togglePackageIgnored(String packageName, String appName) async {
    final currentlyIgnored = _settings.ignoredPackages.contains(packageName);
    final updated = await widget.api.updateSettings(
      togglePackageName: packageName,
      toggleIgnored: !currentlyIgnored,
    );
    if (!mounted) return;
    setState(() {
      _settings = updated;
      if (!currentlyIgnored && _filters.selectedPackages.contains(packageName)) {
        final next = Set<String>.from(_filters.selectedPackages)
          ..remove(packageName);
        _filters = _filters.copyWith(selectedPackages: next);
      }
    });
    await _refreshAll();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          currentlyIgnored
              ? 'Unmuted $appName — visible in Feed again'
              : 'Muted $appName — still saved under Settings > Muted apps',
        ),
      ),
    );
  }

  void _openPersonCallHistory(NotificationRecord record) {
    final personName = record.displayTitle;
    final phoneNumber = record.subText;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => PersonCallHistorySheet(
        api: widget.api,
        personName: personName,
        phoneNumber: phoneNumber,
      ),
    );
  }

  void _openDetailSheet(NotificationRecord record) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => NotificationDetailSheet(
        api: widget.api,
        record: record,
        isPackageIgnored: _settings.ignoredPackages.contains(record.packageName),
        onToggleStar: () => _toggleStar(record),
        onViewPersonCallHistory:
            record.isCall ? () => _openPersonCallHistory(record) : null,
        onFilterByApp: () {
          setState(() {
            _tabIndex = 0;
            _showAppsView = false;
            _filters = _filters.copyWith(
              selectedPackages: {record.packageName},
            );
          });
          _loadFeed(reset: true);
        },
        onToggleIgnoreApp: () =>
            _togglePackageIgnored(record.packageName, record.appName),
      ),
    );
  }

  Future<void> _openSettingsScreen() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(
          api: widget.api,
          initialSettings: _settings,
          initialStatus: _status,
          initialStats: _stats,
          onOpenDetail: _openDetailSheet,
          onChanged: _refreshAll,
        ),
      ),
    );
    if (mounted) {
      await _refreshAll();
    }
  }

  void _openHealthSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => ServiceHealthSheet(
        api: widget.api,
        status: _status,
        settings: _settings,
        onRefresh: _refreshAll,
      ),
    );
  }

  Future<void> _pickFilterDate() async {
    FocusScope.of(context).unfocus();
    final selection = await showModalBottomSheet<DateFilterSelection>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => DateFilterSheet(
        initialPreset: _filters.timePreset,
        initialRange: _filters.customRange,
        oldestAt: _stats.oldestAt,
      ),
    );
    if (selection == null || !mounted) return;
    setState(() {
      _showAppsView = false;
      _filters = _filters.copyWith(
        timePreset: selection.timePreset,
        customRange: selection.customRange,
        clearCustomRange: selection.customRange == null,
      );
    });
    _loadFeed(reset: true);
  }

  void _resetFeedFilters() {
    _searchDebounce?.cancel();
    _searchController.clear();
    _appsSearchController.clear();
    setState(() {
      _filters = FeedSearchFilters.empty;
      _appsSearchQuery = '';
      _showAppsView = false;
    });
    _loadFeed(reset: true);
  }

  void _handleBackPress(bool didPop, Object? _) {
    if (didPop) return;
    if (_appsSearchFocusNode.hasFocus) {
      _appsSearchFocusNode.unfocus();
      return;
    }
    if (_feedSearchFocusNode.hasFocus) {
      _feedSearchFocusNode.unfocus();
      return;
    }
    if (_tabIndex != 0) {
      setState(() => _tabIndex = 0);
      return;
    }
    if (_showAppsView) {
      _appsSearchController.clear();
      setState(() {
        _appsSearchQuery = '';
        _showAppsView = false;
      });
      _loadFeed(reset: true);
      return;
    }
    if (_filters.hasAnyFilter) {
      _resetFeedFilters();
      return;
    }
    widget.api.moveTaskToBack();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: _handleBackPress,
      child: Scaffold(
        appBar: AppBar(
          titleSpacing: 16,
          title: const Text(
            'NotiStar',
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 22,
              letterSpacing: -0.4,
            ),
          ),
          actions: [
            _StatusPill(
              status: _status,
              captureEnabled: _settings.captureEnabled,
              onTap: _openHealthSheet,
            ),
            if (_tabIndex == 0) ...[
              IconButton(
                onPressed: _toggleStarredFilter,
                tooltip: 'Starred',
                icon: Icon(
                  _filters.starredOnly
                      ? Icons.star_rounded
                      : Icons.star_outline_rounded,
                  color: _filters.starredOnly
                      ? Colors.amber.shade600
                      : cs.onSurfaceVariant,
                ),
              ),
              IconButton(
                onPressed: _openSettingsScreen,
                icon: Icon(Icons.settings_rounded, color: cs.primary),
                tooltip: 'Settings',
              ),
            ] else
              const SizedBox(width: 12),
          ],
        ),
        body: IndexedStack(
          index: _tabIndex,
          children: [
            _buildFeedTab(),
            ScreenTimeTab(
              api: widget.api,
              report: _screenTimeReport,
              loading: _loadingScreenTime,
              selectedDayOffset: _screenTimeDayOffset,
              onSelectDayOffset: (offset) {
                setState(() {
                  _screenTimeDayOffset = offset;
                  _screenTimeDayStartMs = null;
                });
                _loadScreenTime();
              },
              onSelectDateMs: (dayStartMs) {
                setState(() {
                  _screenTimeDayStartMs = dayStartMs;
                });
                _loadScreenTime();
              },
              onRefresh: _loadScreenTime,
              onRequestUsageAccess: () async {
                await widget.api.openUsageAccessSettings();
              },
              onOpenNotificationDetail: _openDetailSheet,
              onFilterAppInFeed: (pkg) {
                setState(() {
                  _tabIndex = 0;
                  _showAppsView = false;
                  _filters = _filters.copyWith(selectedPackages: {pkg});
                });
                _loadFeed(reset: true);
              },
            ),
          ],
        ),
        bottomNavigationBar: Container(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(
                color: cs.outlineVariant.withValues(alpha: isDark ? 0.55 : 0.75),
                width: 0.75,
              ),
            ),
          ),
          child: NavigationBar(
            selectedIndex: _tabIndex,
            onDestinationSelected: (index) {
              setState(() => _tabIndex = index);
              if (index == 1) _loadScreenTime(silent: true);
            },
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home_rounded),
                label: 'Feed',
              ),
              NavigationDestination(
                icon: Icon(Icons.donut_large_outlined),
                selectedIcon: Icon(Icons.donut_large_rounded),
                label: 'Screen Time',
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFeedTab() {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final highlightTerms = extractHighlightTerms(_filters.query);

    return Column(
      children: [
        if (!_status.notificationAccessGranted)
          _SetupBanner(
            onGrantPressed: () async {
              await widget.api.openNotificationAccessSettings();
            },
            onChecklistPressed: _openHealthSheet,
          )
        else if (!_status.batteryOptimizationIgnored)
          _BatteryBanner(onTap: _openHealthSheet)
        else if (!_status.callLogGranted &&
            (!_hideCallLogBanner || _filters.filterMode == 'calls'))
          _CallLogBanner(
            onAllowPressed: () async {
              await widget.api.requestCallLogPermission();
              await _refreshAll();
            },
            onDismissPressed: _filters.filterMode == 'calls'
                ? null
                : () => setState(() => _hideCallLogBanner = true),
          ),
        _buildSearchBar(
          cs: cs,
          isDark: isDark,
          controller:
              _showAppsView ? _appsSearchController : _searchController,
          focusNode:
              _showAppsView ? _appsSearchFocusNode : _feedSearchFocusNode,
          hintText:
              _showAppsView ? 'Search apps...' : 'Search notifications...',
          hasText: _showAppsView
              ? _appsSearchQuery.isNotEmpty
              : _filters.query.isNotEmpty,
          onSubmitted: _showAppsView
              ? null
              : (v) => _onSearchChanged(v, immediate: true),
          onChanged: _showAppsView
              ? _onAppsSearchChanged
              : (v) => _onSearchChanged(v),
          onClear: () {
            if (_showAppsView) {
              _appsSearchController.clear();
              _onAppsSearchChanged('');
            } else {
              _searchController.clear();
              _onSearchChanged('', immediate: true);
            }
          },
        ),
        _buildFeedChipsBar(cs),
        if (!_showAppsView && _filters.hasAnyFilter)
          _buildActiveFilterSummaryBar(theme, cs),
        Expanded(
          child: _showAppsView
              ? _buildMergedAppsView(isDark, cs)
              : _buildFeedTimelineView(theme, highlightTerms),
        ),
      ],
    );
  }

  Widget _buildSearchBar({
    required ColorScheme cs,
    required bool isDark,
    required TextEditingController controller,
    FocusNode? focusNode,
    required String hintText,
    required bool hasText,
    required ValueChanged<String> onChanged,
    ValueChanged<String>? onSubmitted,
    required VoidCallback onClear,
  }) {
    final fieldFill = cs.surfaceContainerHighest;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: fieldFill,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: cs.outlineVariant.withValues(alpha: isDark ? 0.75 : 0.85),
            width: 0.85,
          ),
        ),
        child: TextField(
          controller: controller,
          focusNode: focusNode,
          style: TextStyle(color: cs.onSurface, fontSize: 14.5),
          textInputAction: TextInputAction.search,
          onSubmitted: onSubmitted,
          onChanged: onChanged,
          decoration: InputDecoration(
            hintText: hintText,
            hintStyle: TextStyle(color: cs.onSurfaceVariant, fontSize: 14.5),
            prefixIcon: Icon(
              Icons.search_rounded,
              color: hasText ? cs.primary : cs.onSurfaceVariant,
              size: 21,
            ),
            suffixIcon: hasText
                ? IconButton(
                    tooltip: 'Clear search',
                    icon: Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: cs.onSurfaceVariant,
                    ),
                    onPressed: onClear,
                  )
                : null,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          ),
        ),
      ),
    );
  }

  TextStyle _chipLabelStyle(ColorScheme cs, bool selected) => TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: selected ? Colors.white : cs.onSurface,
      );

  Widget _buildFeedChipsBar(ColorScheme cs) {
    final selectedPkgs = _filters.selectedPackages;
    final hasSinglePkg = selectedPkgs.length == 1;
    final appLabel = selectedPkgs.isEmpty
        ? null
        : (hasSinglePkg
            ? _appNameForPackage(selectedPkgs.first)
            : '${selectedPkgs.length} apps');

    final isCalls = !_showAppsView && _filters.filterMode == 'calls';
    final isToday = !_showAppsView && _filters.timePreset == 'today';
    final isDateFilterActive = !_showAppsView &&
        ((_filters.timePreset == 'custom' && _filters.customRange != null) ||
            _filters.timePreset == '7d' ||
            _filters.timePreset == '30d');

    String dateChipLabel() {
      if (_filters.timePreset == '7d') return 'Last 7 days';
      if (_filters.timePreset == '30d') return 'Last 30 days';
      final range = _filters.customRange!;
      if (range.start == range.end) {
        return formatDayHeader(range.start.millisecondsSinceEpoch);
      }
      return '${formatDayHeader(range.start.millisecondsSinceEpoch)} – ${formatDayHeader(range.end.millisecondsSinceEpoch)}';
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Row(
        children: [
          ChoiceChip(
            label: const Text('All'),
            labelStyle: _chipLabelStyle(cs, _isAllSelected),
            selected: _isAllSelected,
            onSelected: (_) {
              setState(() {
                _showAppsView = false;
                _filters = _filters.copyWith(
                  filterMode: 'all',
                  selectedPackages: {},
                  starredOnly: false,
                  timePreset: 'any',
                  clearCustomRange: true,
                  sortOrder: 'newest',
                );
              });
              _loadFeed(reset: true);
            },
          ),
          const SizedBox(width: 8),
          ChoiceChip(
            label: Text('Apps (${_appSummaries.length})'),
            labelStyle: _chipLabelStyle(cs, _showAppsView),
            selected: _showAppsView,
            onSelected: (val) {
              if (!val) _appsSearchController.clear();
              setState(() {
                _showAppsView = val;
                if (!val) _appsSearchQuery = '';
              });
              if (val) {
                _loadApps();
              } else {
                _loadFeed(reset: true);
              }
            },
          ),
          if (appLabel != null) ...[
            const SizedBox(width: 8),
            InputChip(
              label: Text(appLabel),
              labelStyle: _chipLabelStyle(cs, true),
              selected: true,
              deleteIconColor: Colors.white,
              onPressed: () {
                setState(() => _showAppsView = true);
                _loadApps();
              },
              onDeleted: () {
                setState(
                  () => _filters = _filters.copyWith(selectedPackages: {}),
                );
                _loadFeed(reset: true);
              },
            ),
          ],
          const SizedBox(width: 8),
          ChoiceChip(
            label: const Text('Calls'),
            labelStyle: _chipLabelStyle(cs, isCalls),
            selected: isCalls,
            onSelected: (val) {
              setState(() {
                _showAppsView = false;
                _filters = _filters.copyWith(
                  filterMode: val ? 'calls' : 'all',
                );
              });
              _loadFeed(reset: true);
            },
          ),
          const SizedBox(width: 8),
          FilterChip(
            label: const Text('Today'),
            labelStyle: _chipLabelStyle(cs, isToday),
            selected: isToday,
            onSelected: (val) {
              setState(() {
                _showAppsView = false;
                _filters = _filters.copyWith(
                  timePreset: val ? 'today' : 'any',
                  clearCustomRange: true,
                );
              });
              _loadFeed(reset: true);
            },
          ),
          const SizedBox(width: 8),
          if (isDateFilterActive)
            InputChip(
              avatar: const Icon(
                Icons.calendar_today_rounded,
                size: 15,
                color: Colors.white,
              ),
              label: Text(dateChipLabel()),
              labelStyle: _chipLabelStyle(cs, true),
              selected: true,
              deleteIconColor: Colors.white,
              onPressed: _pickFilterDate,
              onDeleted: () {
                setState(() {
                  _filters = _filters.copyWith(
                    timePreset: 'any',
                    clearCustomRange: true,
                  );
                });
                _loadFeed(reset: true);
              },
            )
          else
            ActionChip(
              avatar: Icon(
                Icons.calendar_today_rounded,
                size: 15,
                color: cs.onSurfaceVariant,
              ),
              label: const Text('Date'),
              labelStyle: _chipLabelStyle(cs, false),
              onPressed: _pickFilterDate,
            ),
        ],
      ),
    );
  }

  Widget _buildActiveFilterSummaryBar(ThemeData theme, ColorScheme cs) {
    final badges = <Widget>[];
    if (_filters.filterMode == 'deleted') {
      badges.add(_MiniActiveTag(
        label: 'Deleted',
        onRemove: () {
          setState(
            () => _filters = _filters.copyWith(filterMode: 'all'),
          );
          _loadFeed(reset: true);
        },
      ));
    }
    if (_filters.starredOnly) {
      badges.add(_MiniActiveTag(
        label: 'Starred',
        onRemove: () {
          setState(
            () => _filters = _filters.copyWith(starredOnly: false),
          );
          _loadFeed(reset: true);
        },
      ));
    }
    if (_filters.sortOrder == 'oldest') {
      badges.add(_MiniActiveTag(
        label: 'Oldest first',
        onRemove: () {
          setState(
            () => _filters = _filters.copyWith(sortOrder: 'newest'),
          );
          _loadFeed(reset: true);
        },
      ));
    }
    if (_filters.timePreset == '7d' || _filters.timePreset == '30d') {
      badges.add(_MiniActiveTag(
        label: _filters.timePreset == '7d' ? 'Last 7 days' : 'Last 30 days',
        onRemove: () {
          setState(
            () => _filters = _filters.copyWith(timePreset: 'any'),
          );
          _loadFeed(reset: true);
        },
      ));
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 14, 4),
      child: Row(
        children: [
          Text(
            _loadingFeed
                ? 'Searching...'
                : '$_matchingCount ${_matchingCount == 1 ? "result" : "results"}',
            style: theme.textTheme.labelMedium?.copyWith(
              color: cs.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final b in badges) ...[b, const SizedBox(width: 6)],
                ],
              ),
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed: _resetFeedFilters,
            child: const Text('Reset'),
          ),
        ],
      ),
    );
  }

  Widget _buildMergedAppsView(bool isDark, ColorScheme cs) {
    final filtered = _filteredAppSummaries;
    final cardColor = isDark ? const Color(0xFF161A26) : Colors.white;
    if (filtered.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: cs.primaryContainer.withValues(alpha: 0.45),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.apps_rounded,
                  size: 36,
                  color: cs.primary,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                _appSummaries.isEmpty
                    ? 'Apps that send notifications will appear here.'
                    : 'No matching apps found.',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadApps,
      child: ListView.builder(
        key: const PageStorageKey<String>('apps_list'),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        itemCount: filtered.length,
        itemBuilder: (context, index) {
          final app = filtered[index];
          final selected = _filters.selectedPackages.contains(app.packageName);
          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              boxShadow: isDark
                  ? null
                  : [
                      BoxShadow(
                        color: const Color(0xFF0F172A).withValues(alpha: 0.04),
                        blurRadius: 20,
                        spreadRadius: -4,
                        offset: const Offset(0, 6),
                      ),
                    ],
            ),
            child: Material(
              color: selected
                  ? cs.primaryContainer.withValues(alpha: 0.35)
                  : cardColor,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(
                  color: selected
                      ? cs.primary
                      : cs.outlineVariant.withValues(alpha: isDark ? 0.85 : 0.9),
                  width: 0.85,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                contentPadding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
                leading: AppIconAvatar(
                  api: widget.api,
                  packageName: app.packageName,
                  appName: app.appName,
                  size: 42,
                ),
                title: Text(
                  app.appName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: cs.onSurface,
                  ),
                ),
                subtitle: Text(
                  '${app.totalCount} saved • Last ${formatRelativeOrTime(app.latestAt)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
                trailing: IconButton(
                  tooltip: 'Mute app',
                  icon: Icon(
                    Icons.notifications_off_outlined,
                    color: cs.onSurfaceVariant,
                  ),
                  onPressed: () => _togglePackageIgnored(
                    app.packageName,
                    app.appName,
                  ),
                ),
                onTap: () => _selectAppFromFilter(app),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildFeedTimelineView(
    ThemeData theme,
    List<String> highlightTerms,
  ) {
    return RefreshIndicator(
      onRefresh: _refreshAll,
      child: _loadingFeed
          ? const Center(child: CircularProgressIndicator())
          : _notifications.isEmpty
              ? ListView(
                  children: [
                    SizedBox(
                      height: MediaQuery.of(context).size.height * 0.45,
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.inbox_rounded,
                                size: 54,
                                color: theme.colorScheme.outline,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                _status.notificationAccessGranted
                                    ? (_filters.hasAnyFilter
                                        ? 'No matching notifications'
                                        : 'No notifications recorded yet')
                                    : 'Enable Notification Access to begin',
                                style: theme.textTheme.titleMedium,
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                _status.notificationAccessGranted
                                    ? (_filters.hasAnyFilter
                                        ? 'Try adjusting keywords or clearing filters.'
                                        : 'Incoming notifications are saved locally even when you close NotiStar.')
                                    : 'Tap "Grant Access" above and enable NotiStar in Android settings.',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                                textAlign: TextAlign.center,
                              ),
                              if (_filters.hasAnyFilter) ...[
                                const SizedBox(height: 14),
                                FilledButton.tonal(
                                  onPressed: _resetFeedFilters,
                                  child: const Text('Clear filters'),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                )
              : ListView.builder(
                  key: const PageStorageKey<String>('feed_list'),
                  controller: _feedScrollController,
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: _notifications.length + (_loadingMore ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (index >= _notifications.length) {
                      return const Padding(
                        padding: EdgeInsets.all(16),
                        child: Center(child: CircularProgressIndicator()),
                      );
                    }
                    final record = _notifications[index];
                    final showHeader = index == 0 ||
                        !isSameCalendarDay(
                          _notifications[index - 1].capturedAt,
                          record.capturedAt,
                        );

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (showHeader)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(18, 12, 16, 4),
                            child: Text(
                              formatDayHeader(record.capturedAt),
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        NotificationTile(
                          api: widget.api,
                          record: record,
                          highlightTerms: highlightTerms,
                          onTap: () => _openDetailSheet(record),
                          onToggleStar: () => _toggleStar(record),
                          onLongPress: () => _copyRecord(record),
                        ),
                      ],
                    );
                  },
                ),
    );
  }
}

class _MiniActiveTag extends StatelessWidget {
  const _MiniActiveTag({required this.label, required this.onRemove});

  final String label;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 2, 4, 2),
      decoration: BoxDecoration(
        color: cs.primaryContainer.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: cs.onPrimaryContainer,
            ),
          ),
          const SizedBox(width: 2),
          InkWell(
            onTap: onRemove,
            borderRadius: BorderRadius.circular(8),
            child: Icon(
              Icons.close_rounded,
              size: 14,
              color: cs.onPrimaryContainer,
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.status,
    required this.captureEnabled,
    required this.onTap,
  });

  final ServiceStatus status;
  final bool captureEnabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final Color fgColor;
    final Color bgColor;
    final Color borderColor;
    final String label;

    if (!status.notificationAccessGranted) {
      fgColor = isDark ? Colors.red.shade300 : const Color(0xFFB3261E);
      bgColor = isDark
          ? Colors.red.withValues(alpha: 0.16)
          : const Color(0xFFFDECEC);
      borderColor = fgColor.withValues(alpha: 0.35);
      label = 'Setup needed';
    } else if (!captureEnabled) {
      fgColor = isDark ? Colors.orange.shade300 : const Color(0xFFA95800);
      bgColor = isDark
          ? Colors.orange.withValues(alpha: 0.16)
          : const Color(0xFFFFF3E0);
      borderColor = fgColor.withValues(alpha: 0.35);
      label = 'Paused';
    } else if (status.listenerConnected) {
      fgColor = isDark ? Colors.green.shade300 : const Color(0xFF1E7E45);
      bgColor = isDark ? const Color(0xFF142A1E) : const Color(0xFFE7F6EC);
      borderColor = fgColor.withValues(alpha: 0.35);
      label = 'Listening';
    } else {
      fgColor = isDark ? Colors.orange.shade300 : const Color(0xFFA95800);
      bgColor = isDark
          ? Colors.orange.withValues(alpha: 0.16)
          : const Color(0xFFFFF3E0);
      borderColor = fgColor.withValues(alpha: 0.35);
      label = 'Rebinding';
    }

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: borderColor),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: fgColor, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: fgColor,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SetupBanner extends StatelessWidget {
  const _SetupBanner({
    required this.onGrantPressed,
    required this.onChecklistPressed,
  });

  final VoidCallback onGrantPressed;
  final VoidCallback onChecklistPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.primaryContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.notifications_active_rounded,
                  color: cs.onPrimaryContainer),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Grant Notification Access',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: cs.onPrimaryContainer,
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Allow NotiStar to read incoming notifications so Android keeps archiving them locally even when the app is closed.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: cs.onPrimaryContainer,
                ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              FilledButton(
                onPressed: onGrantPressed,
                child: const Text('Grant Access'),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: onChecklistPressed,
                child: const Text('Health Checklist'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BatteryBanner extends StatelessWidget {
  const _BatteryBanner({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
      child: Material(
        color: cs.tertiaryContainer.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(Icons.battery_alert_rounded,
                    size: 20, color: cs.onTertiaryContainer),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Set Battery to Unrestricted so Android does not pause background archiving',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: cs.onTertiaryContainer,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
                const SizedBox(width: 6),
                Icon(Icons.chevron_right_rounded,
                    color: cs.onTertiaryContainer),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CallLogBanner extends StatelessWidget {
  const _CallLogBanner({
    required this.onAllowPressed,
    this.onDismissPressed,
  });

  final VoidCallback onAllowPressed;
  final VoidCallback? onDismissPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
      child: Material(
        color: cs.secondaryContainer.withValues(alpha: 0.75),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          child: Row(
            children: [
              Icon(Icons.call_rounded, size: 20, color: cs.onSecondaryContainer),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Allow Call Log access to record outgoing, unanswered, and answered calls accurately',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: cs.onSecondaryContainer,
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ),
              const SizedBox(width: 6),
              FilledButton.tonal(
                onPressed: onAllowPressed,
                child: const Text('Allow'),
              ),
              if (onDismissPressed != null)
                IconButton(
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: onDismissPressed,
                  tooltip: 'Dismiss',
                ),
            ],
          ),
        ),
      ),
    );
  }
}
