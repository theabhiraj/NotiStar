import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../models/notification_models.dart';
import '../services/notistar_bridge.dart';
import '../theme/notistar_theme.dart';
import '../utils/formatters.dart';
import '../utils/search_matcher.dart';
import '../widgets/app_icon_avatar.dart';
import '../widgets/date_filter_sheet.dart';
import '../widgets/notification_copy_sheet.dart';
import '../widgets/notification_detail_sheet.dart';
import '../widgets/notification_tile.dart';
import '../widgets/onboarding_gate.dart';
import '../widgets/person_call_history_sheet.dart';
import '../widgets/screen_time_tab.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.api,
    this.onThemeModeChanged,
  });

  final NotistarApi api;
  final ValueChanged<String>? onThemeModeChanged;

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

  bool _initialStatusLoaded = false;
  bool _holdingOnboardingScreen = false;
  bool _hasInitializedDefaultFilter = false;
  String _appliedDefaultFeedFilter = CaptureSettings.defaults.defaultFeedFilter;
  Future<void>? _activeRefreshFuture;
  bool _pendingSilentRefresh = false;

  bool _loadingFeed = true;
  bool _loadingMore = false;
  bool _hasMore = true;

  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _appsSearchController = TextEditingController();
  final FocusNode _feedSearchFocusNode = FocusNode();
  final FocusNode _appsSearchFocusNode = FocusNode();
  final ScrollController _feedScrollController = ScrollController();
  Timer? _searchDebounce;
  Timer? _permissionSyncTimer1;
  Timer? _permissionSyncTimer2;
  Timer? _screenTimeLiveTimer;
  StreamSubscription<Map<dynamic, dynamic>>? _eventSub;

  FeedSearchFilters _filters = FeedSearchFilters.empty;
  int _feedRequestSeq = 0;
  String _appsSearchQuery = '';
  bool _hideCallLogBanner = false;

  String get _defaultFeedFilter {
    final raw =
        FeedSearchFilters.normalizeDefaultFilter(_settings.defaultFeedFilter);
    if (raw == 'no_ongoing' && !_settings.showNoOngoingFilter) {
      return 'all';
    }
    return raw;
  }

  bool get _defaultShowAppsView => _defaultFeedFilter == 'apps';

  FeedSearchFilters get _defaultFilters =>
      FeedSearchFilters.forDefaultFilter(_defaultFeedFilter);

  bool get _isAtDefaultFeedState {
    if (_showAppsView != _defaultShowAppsView) return false;
    if (_showAppsView && _appsSearchQuery.trim().isNotEmpty) return false;
    return _filters.sameFiltersAs(_defaultFilters);
  }

  bool get _shouldShowFilterSummaryBar {
    if (_showAppsView || _isAtDefaultFeedState) return false;
    return _filters.hasAnyFilter;
  }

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
    _permissionSyncTimer1?.cancel();
    _permissionSyncTimer2?.cancel();
    _screenTimeLiveTimer?.cancel();
    _eventSub?.cancel();
    _searchController.dispose();
    _appsSearchController.dispose();
    _feedSearchFocusNode.dispose();
    _appsSearchFocusNode.dispose();
    _feedScrollController.dispose();
    super.dispose();
  }

  void _syncScreenTimeLiveTicker() {
    _screenTimeLiveTimer?.cancel();
    _screenTimeLiveTimer = null;
    if (!mounted ||
        _tabIndex != 1 ||
        _screenTimeDayOffset != 0 ||
        !_screenTimeReport.usageAccessGranted) {
      return;
    }
    _screenTimeLiveTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!mounted || _tabIndex != 1 || _screenTimeDayOffset != 0) {
        _screenTimeLiveTimer?.cancel();
        _screenTimeLiveTimer = null;
        return;
      }
      _loadScreenTime(silent: true);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_tabIndex == 1) {
        unawaited(_loadScreenTime(silent: true));
      }
      _refreshAll(silent: true);
      _syncScreenTimeLiveTicker();
      _permissionSyncTimer1?.cancel();
      _permissionSyncTimer2?.cancel();
      _permissionSyncTimer1 = Timer(const Duration(milliseconds: 450), () {
        if (mounted) _refreshAll(silent: true);
      });
      _permissionSyncTimer2 = Timer(const Duration(milliseconds: 1100), () {
        if (mounted) _refreshAll(silent: true);
      });
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _screenTimeLiveTimer?.cancel();
      _screenTimeLiveTimer = null;
    }
  }

  void _listenEvents() {
    _eventSub = widget.api.events.listen((event) {
      final type = event['type'];
      if (type == 'service_status') {
        final connected = event['listenerConnected'] == true;
        final becameConnected = connected && !_status.listenerConnected;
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
        if (becameConnected) {
          _refreshAll(silent: true);
        }
      } else if (type == 'permissions_refresh') {
        _refreshAll(silent: true);
      } else if (type == 'screen_time_refresh') {
        if (_tabIndex == 1 && _screenTimeDayOffset == 0) {
          unawaited(_loadScreenTime(silent: true));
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

  bool _isHiddenRecord(NotificationRecord record) {
    if (_settings.ignoredPackages.contains(record.packageName)) return true;
    if (record.isSystemUi && _settings.systemUiMode != 'on') return true;
    return false;
  }

  bool _matchesCurrentFilters(NotificationRecord record) {
    if (_isHiddenRecord(record)) return false;
    final matchesPackage = _filters.selectedPackages.isEmpty ||
        _filters.selectedPackages.contains(record.packageName);
    final matchesMode = switch (_filters.filterMode) {
      'no_ongoing' => !record.isOngoing || record.isCall,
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

    return matchesPackage &&
        matchesMode &&
        matchesStarred &&
        matchesDate &&
        matchesQuery;
  }

  List<NotificationRecord> _insertAndSortRecord(
    List<NotificationRecord> list,
    NotificationRecord record,
  ) {
    return [record, ...list]..sort((a, b) {
      final cmp = _filters.sortOrder == 'oldest'
          ? a.capturedAt.compareTo(b.capturedAt)
          : b.capturedAt.compareTo(a.capturedAt);
      if (cmp != 0) return cmp;
      return _filters.sortOrder == 'oldest'
          ? a.id.compareTo(b.id)
          : b.id.compareTo(a.id);
    });
  }

  void _handleLiveNotificationAdded(NotificationRecord record) {
    if (!mounted) return;
    if (_isHiddenRecord(record)) return;

    final isToday = isSameCalendarDay(
      record.capturedAt,
      DateTime.now().millisecondsSinceEpoch,
    );
    final matchesCurrentFilter = _matchesCurrentFilters(record);

    setState(() {
      if (matchesCurrentFilter && !_notifications.any((e) => e.id == record.id)) {
        _notifications = _insertAndSortRecord(_notifications, record);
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
    final matchesCurrentFilter = _matchesCurrentFilters(record);
    final existed = _notifications.any((n) => n.id == record.id);
    setState(() {
      if (matchesCurrentFilter) {
        if (existed) {
          _notifications = _notifications
              .map((n) => n.id == record.id ? record : n)
              .toList();
        } else {
          _notifications = _insertAndSortRecord(_notifications, record);
          _matchingCount++;
        }
      } else if (existed) {
        _notifications =
            _notifications.where((n) => n.id != record.id).toList();
        if (_matchingCount > 0) _matchingCount--;
      }
    });
    if (matchesCurrentFilter != existed || !_isHiddenRecord(record)) {
      _loadApps();
      _refreshStats();
    }
  }

  Future<void> _initialLoad() async {
    await _refreshAll();
  }

  Future<void> _refreshAll({bool silent = false}) {
    if (_activeRefreshFuture != null) {
      _pendingSilentRefresh = true;
      return _activeRefreshFuture!;
    }
    final future = _performRefreshAll(silent: silent);
    _activeRefreshFuture = future;
    return future;
  }

  Future<void> _performRefreshAll({bool silent = false}) async {
    const bridgeTimeout = Duration(seconds: 8);
    try {
      final statusFuture =
          widget.api.ensureListenerBound().timeout(bridgeTimeout);
      final settingsFuture = widget.api.getSettings().timeout(bridgeTimeout);
      final statsFuture = widget.api.getStats().timeout(bridgeTimeout);

      final status = await statusFuture;
      final settings = await settingsFuture;
      final stats = await statsFuture;

      if (!mounted) return;
      final effectiveDefault = (!settings.showNoOngoingFilter &&
              settings.defaultFeedFilter == 'no_ongoing')
          ? 'all'
          : settings.defaultFeedFilter;
      final normalizedDefault =
          FeedSearchFilters.normalizeDefaultFilter(effectiveDefault);
      final shouldApplyDefault = !_hasInitializedDefaultFilter ||
          normalizedDefault != _appliedDefaultFeedFilter;

      setState(() {
        _initialStatusLoaded = true;
        _status = status;
        _settings = settings;
        _stats = stats;
        if (shouldApplyDefault) {
          _hasInitializedDefaultFilter = true;
          _appliedDefaultFeedFilter = normalizedDefault;
          _showAppsView = normalizedDefault == 'apps';
          _filters = FeedSearchFilters.forDefaultFilter(normalizedDefault);
          _searchDebounce?.cancel();
          _searchController.clear();
          _appsSearchController.clear();
          _appsSearchQuery = '';
        } else {
          final cleanedPackages = _filters.selectedPackages
              .where(
                (pkg) =>
                    !settings.ignoredPackages.contains(pkg) &&
                    !(settings.systemUiMode != 'on' &&
                        (pkg == 'com.android.systemui' || pkg == 'android')),
              )
              .toSet();
          final nextMode = (!settings.showNoOngoingFilter &&
                  _filters.filterMode == 'no_ongoing')
              ? 'all'
              : _filters.filterMode;
          if (cleanedPackages.length != _filters.selectedPackages.length ||
              nextMode != _filters.filterMode) {
            _filters = _filters.copyWith(
              filterMode: nextMode,
              selectedPackages: cleanedPackages,
            );
          }
        }
        _notifications =
            _notifications.where((n) => !_isHiddenRecord(n)).toList();
        _appSummaries = _appSummaries
            .where(
              (a) =>
                  !settings.ignoredPackages.contains(a.packageName) &&
                  !(settings.systemUiMode != 'on' &&
                      (a.packageName == 'com.android.systemui' ||
                          a.packageName == 'android')),
            )
            .toList();
        if (!status.notificationAccessGranted) {
          _holdingOnboardingScreen = true;
        }
      });
      widget.onThemeModeChanged?.call(settings.themeMode);

      await Future.wait([
        _loadFeed(reset: true, silent: silent).timeout(bridgeTimeout),
        _loadApps().timeout(bridgeTimeout),
        _loadScreenTime(silent: silent).timeout(bridgeTimeout),
      ]);
    } catch (_) {
      if (mounted) {
        setState(() {
          _initialStatusLoaded = true;
          _loadingFeed = false;
          _loadingMore = false;
        });
      }
    } finally {
      _activeRefreshFuture = null;
      if (_pendingSilentRefresh && mounted) {
        _pendingSilentRefresh = false;
        unawaited(_refreshAll(silent: true));
      } else {
        _pendingSilentRefresh = false;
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
      ).timeout(const Duration(seconds: 8));
      final countFuture = reset
          ? widget.api.countNotifications(
              search: cleanQuery.isEmpty ? null : cleanQuery,
              packageNames: pkgList,
              filterMode:
                  _filters.filterMode == 'all' ? null : _filters.filterMode,
              starredOnly: _filters.starredOnly,
              fromMs: fromMs,
              toMs: toMs,
            ).timeout(const Duration(seconds: 8))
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
      final report = await widget.api
          .getScreenTimeReport(
            dayOffset: _screenTimeDayOffset,
            dayStartMs: _screenTimeDayStartMs,
          )
          .timeout(const Duration(seconds: 8));
      if (!mounted) return;
      setState(() {
        _screenTimeReport = report;
        _screenTimeDayOffset = report.dayOffset;
        _loadingScreenTime = false;
      });
      _syncScreenTimeLiveTicker();
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingScreenTime = false);
    }
  }

  Future<void> _loadApps() async {
    try {
      final apps = await widget.api
          .getAppSummaries()
          .timeout(const Duration(seconds: 8));
      if (!mounted) return;
      setState(() => _appSummaries = apps);
    } catch (_) {
      // Keep previously loaded app summaries on transient error/timeout.
    }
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
    try {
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
    } catch (_) {
      // Keep UI responsive if platform call fails transiently.
    }
  }

  void _toggleStarredFilter() {
    setState(() {
      _showAppsView = false;
      _filters = _filters.copyWith(starredOnly: !_filters.starredOnly);
    });
    _loadFeed(reset: true);
  }

  Future<void> _copyRecord(NotificationRecord record) async {
    await showNotificationCopySheet(context, record);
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
    try {
      final stats = await widget.api.getStats();
      if (mounted) setState(() => _stats = stats);
    } catch (_) {
      // Ignore transient bridge errors during background refresh.
    }
  }

  Future<void> _confirmTogglePackageIgnored(
    String packageName,
    String appName,
  ) async {
    final currentlyIgnored = _settings.ignoredPackages.contains(packageName);
    if (!currentlyIgnored) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Mute $appName?'),
          content: Text(
            'Notifications from $appName will be hidden from Feed and main stats. Past alerts stay accessible under Settings > Muted apps.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Mute'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    await _togglePackageIgnored(packageName, appName);
  }

  Future<void> _togglePackageIgnored(String packageName, String appName) async {
    final currentlyIgnored = _settings.ignoredPackages.contains(packageName);
    try {
      final updated = await widget.api.updateSettings(
        togglePackageName: packageName,
        toggleIgnored: !currentlyIgnored,
      );
      if (!mounted) return;
      setState(() {
        _settings = updated;
        if (!currentlyIgnored &&
            _filters.selectedPackages.contains(packageName)) {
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
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update mute setting for $appName')),
      );
    }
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
          onThemeModeChanged: widget.onThemeModeChanged,
        ),
      ),
    );
    if (mounted) {
      await _refreshAll();
    }
  }

  void _openSearchTipsSheet() {
    final ns = context.nsColors;
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: ns.borderHairline,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Search Tips',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: ns.inkPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Combine keywords or smart prefixes inside the search bar.',
                style: TextStyle(fontSize: 13, color: ns.inkSecondary),
              ),
              const SizedBox(height: 12),
              for (final item in const [
                ('app:whatsapp', 'Filter inside a specific app'),
                ('from:aarav', 'Match sender or conversation title'),
                ('deleted:wait', 'Search recovered deleted messages'),
                ('"exact phrase"', 'Match words in exact order'),
                ('otp -123456', 'Exclude terms with a minus sign'),
              ])
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: ns.surfaceInput,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: ns.borderHairline),
                        ),
                        child: Text(
                          item.$1,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: ns.accentPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          item.$2,
                          style: TextStyle(fontSize: 13, color: ns.inkSecondary),
                        ),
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
      _filters = _defaultFilters;
      _appsSearchQuery = '';
      _showAppsView = _defaultShowAppsView;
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
      _syncScreenTimeLiveTicker();
      return;
    }
    if (_showAppsView && !_defaultShowAppsView) {
      _appsSearchController.clear();
      setState(() {
        _appsSearchQuery = '';
        _showAppsView = false;
      });
      _loadFeed(reset: true);
      return;
    }
    if (!_isAtDefaultFeedState) {
      _resetFeedFilters();
      return;
    }
    widget.api.moveTaskToBack();
  }

  @override
  Widget build(BuildContext context) {
    if (!_initialStatusLoaded) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (!_status.notificationAccessGranted || _holdingOnboardingScreen) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) {
            widget.api.moveTaskToBack();
          }
        },
        child: OnboardingGate(
          api: widget.api,
          status: _status,
          onRefresh: () => _refreshAll(silent: true),
          onContinue: () {
            if (!_status.notificationAccessGranted) return;
            setState(() {
              _holdingOnboardingScreen = false;
              if (_notifications.isNotEmpty) {
                _loadingFeed = false;
              }
            });
            _refreshAll(silent: _notifications.isNotEmpty);
          },
        ),
      );
    }

    final ns = context.nsColors;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: _handleBackPress,
      child: Scaffold(
        extendBody: true,
        appBar: AppBar(
          titleSpacing: 16,
          title: Text(
            'NotiStar',
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 22,
              letterSpacing: -0.4,
              color: ns.inkPrimary,
            ),
          ),
          actions: [
            _StatusPill(
              status: _status,
              captureEnabled: _settings.captureEnabled,
            ),
            const SizedBox(width: 8),
            _HeaderCircleButton(
              tooltip: 'Starred',
              active: _filters.starredOnly,
              activeColor: ns.amberInk,
              activeBg: ns.amberBg,
              activeBorder: ns.amberBorder,
              icon: _filters.starredOnly
                  ? Icons.star_rounded
                  : Icons.star_outline_rounded,
              onTap: () {
                if (_tabIndex != 0) {
                  setState(() => _tabIndex = 0);
                  _syncScreenTimeLiveTicker();
                }
                _toggleStarredFilter();
              },
            ),
            const SizedBox(width: 8),
            _HeaderCircleButton(
              tooltip: 'Settings',
              icon: Icons.settings_outlined,
              onTap: _openSettingsScreen,
            ),
            const SizedBox(width: 16),
          ],
        ),
        body: Stack(
          children: [
            IndexedStack(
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
            Positioned(
              left: 0,
              right: 0,
              bottom: 16,
              child: SafeArea(
                top: false,
                child: Center(
                  child: _FloatingBottomDock(
                    selectedIndex: _tabIndex,
                    onSelect: (index) {
                      setState(() => _tabIndex = index);
                      if (index == 1) {
                        _loadScreenTime(silent: true);
                      } else {
                        _syncScreenTimeLiveTicker();
                      }
                    },
                  ),
                ),
              ),
            ),
          ],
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
          )
        else if (!_status.batteryOptimizationIgnored)
          _BatteryBanner(
            onTap: () async {
              await widget.api.requestIgnoreBatteryOptimizations();
              await _refreshAll(silent: true);
            },
          )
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
          hintText: _showAppsView
              ? 'Search apps...'
              : 'Search notifications, apps, deleted...',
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
          onShowTips: _showAppsView ? null : _openSearchTipsSheet,
        ),
        _buildFeedChipsBar(cs),
        if (_shouldShowFilterSummaryBar)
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
    VoidCallback? onShowTips,
  }) {
    final ns = context.nsColors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Container(
        height: 46,
        decoration: BoxDecoration(
          color: ns.surfaceInput,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: ns.borderHairline, width: 1),
        ),
        alignment: Alignment.center,
        child: TextField(
          controller: controller,
          focusNode: focusNode,
          style: TextStyle(color: ns.inkPrimary, fontSize: 14),
          textInputAction: TextInputAction.search,
          onSubmitted: onSubmitted,
          onChanged: onChanged,
          decoration: InputDecoration(
            hintText: hintText,
            hintStyle: TextStyle(color: ns.inkTertiary, fontSize: 14),
            prefixIcon: Icon(
              Icons.search_rounded,
              color: hasText ? ns.accentPrimary : ns.inkSecondary,
              size: 20,
            ),
            suffixIcon: hasText
                ? IconButton(
                    tooltip: 'Clear search',
                    icon: Icon(
                      Icons.close_rounded,
                      size: 19,
                      color: ns.inkSecondary,
                    ),
                    onPressed: onClear,
                  )
                : (onShowTips != null
                    ? IconButton(
                        tooltip: 'Search syntax',
                        icon: Icon(
                          Icons.tune_rounded,
                          size: 19,
                          color: ns.inkSecondary,
                        ),
                        onPressed: onShowTips,
                      )
                    : null),
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          ),
        ),
      ),
    );
  }

  TextStyle _chipLabelStyle(ColorScheme cs, bool selected) => TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
        color: selected ? Colors.white : context.nsColors.inkPrimary,
      );

  Widget _buildFeedChipsBar(ColorScheme cs) {
    final ns = context.nsColors;
    final selectedPkgs = _filters.selectedPackages;
    final hasSinglePkg = selectedPkgs.length == 1;
    final appLabel = selectedPkgs.isEmpty
        ? null
        : (hasSinglePkg
            ? _appNameForPackage(selectedPkgs.first)
            : '${selectedPkgs.length} apps');

    final isNoOngoing = !_showAppsView && _filters.filterMode == 'no_ongoing';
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

    final showNoOngoingChip = _settings.showNoOngoingFilter;
    final defaultKey = _defaultFeedFilter;
    final baseOrder = <String>[
      'all',
      if (showNoOngoingChip) 'no_ongoing',
      'apps',
      'calls',
      'today',
    ];
    final orderedKeys = <String>[
      'all',
      if (defaultKey != 'all') defaultKey,
      ...baseOrder.where((k) => k != 'all' && k != defaultKey),
    ];

    Widget? defaultDot(String key, bool selected) {
      if (key != defaultKey) return null;
      return Container(
        width: 6,
        height: 6,
        decoration: BoxDecoration(
          color: selected ? Colors.white : ns.accentPrimary,
          shape: BoxShape.circle,
        ),
      );
    }

    Widget buildChipForKey(String key) {
      switch (key) {
        case 'all':
          return ChoiceChip(
            avatar: defaultDot('all', _isAllSelected),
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
          );
        case 'no_ongoing':
          return ChoiceChip(
            avatar: defaultDot('no_ongoing', isNoOngoing),
            label: const Text('No ongoing'),
            labelStyle: _chipLabelStyle(cs, isNoOngoing),
            selected: isNoOngoing,
            onSelected: (val) {
              setState(() {
                _showAppsView = false;
                _filters = _filters.copyWith(
                  filterMode: val ? 'no_ongoing' : 'all',
                );
              });
              _loadFeed(reset: true);
            },
          );
        case 'apps':
          return ChoiceChip(
            avatar: defaultDot('apps', _showAppsView),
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
          );
        case 'calls':
          return ChoiceChip(
            avatar: defaultDot('calls', isCalls),
            label: const Text('Calls'),
            labelStyle: _chipLabelStyle(cs, isCalls),
            selected: isCalls,
            onSelected: (val) {
              setState(() {
                _showAppsView = false;
                _filters = _filters.copyWith(
                  filterMode: val
                      ? 'calls'
                      : (_defaultFeedFilter == 'no_ongoing'
                          ? 'no_ongoing'
                          : 'all'),
                );
              });
              _loadFeed(reset: true);
            },
          );
        case 'today':
        default:
          return FilterChip(
            avatar: defaultDot('today', isToday),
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
          );
      }
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
      child: Row(
        children: [
          for (final key in orderedKeys) ...[
            buildChipForKey(key),
            const SizedBox(width: 8),
            if (key == 'apps' && appLabel != null) ...[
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
              const SizedBox(width: 8),
            ],
          ],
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
                color: ns.inkSecondary,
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

    final ns = context.nsColors;
    return RefreshIndicator(
      onRefresh: _loadApps,
      child: ListView.builder(
        key: const PageStorageKey<String>('apps_list'),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        itemCount: filtered.length,
        itemBuilder: (context, index) {
          final app = filtered[index];
          final selected = _filters.selectedPackages.contains(app.packageName);
          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              boxShadow: ns.cardShadow,
            ),
            child: Material(
              color: selected ? ns.accentPrimarySoft : ns.surfaceCard,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(
                  color: selected ? ns.borderHighlight : ns.borderHairline,
                  width: 1,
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
                    color: ns.inkPrimary,
                  ),
                ),
                subtitle: Text(
                  '${app.totalCount} saved • Last ${formatRelativeOrTime(app.latestAt)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: ns.inkSecondary),
                ),
                trailing: IconButton(
                  tooltip: 'Mute app',
                  icon: Icon(
                    Icons.notifications_off_outlined,
                    color: ns.inkSecondary,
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
    final ns = context.nsColors;
    final visibleNotifications =
        _notifications.where((n) => !_isHiddenRecord(n)).toList();
    return RefreshIndicator(
      onRefresh: () => _refreshAll(silent: true),
      child: _loadingFeed
          ? const Center(child: CircularProgressIndicator())
          : visibleNotifications.isEmpty
              ? ListView(
                  padding: const EdgeInsets.only(bottom: 96),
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
                                color: ns.inkTertiary,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                _status.notificationAccessGranted
                                    ? (_filters.hasAnyFilter
                                        ? 'No matching notifications'
                                        : 'No notifications recorded yet')
                                    : 'Enable Notification Access to begin',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  color: ns.inkPrimary,
                                  fontWeight: FontWeight.w700,
                                ),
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
                                  color: ns.inkSecondary,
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
                  padding: const EdgeInsets.only(bottom: 96),
                  itemCount: visibleNotifications.length + (_loadingMore ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (index >= visibleNotifications.length) {
                      return const Padding(
                        padding: EdgeInsets.all(16),
                        child: Center(child: CircularProgressIndicator()),
                      );
                    }
                    final record = visibleNotifications[index];
                    final showHeader = index == 0 ||
                        !isSameCalendarDay(
                          visibleNotifications[index - 1].capturedAt,
                          record.capturedAt,
                        );
                    var dayCount = 0;
                    if (showHeader) {
                      for (var i = index; i < visibleNotifications.length; i++) {
                        if (!isSameCalendarDay(
                          record.capturedAt,
                          visibleNotifications[i].capturedAt,
                        )) {
                          break;
                        }
                        dayCount++;
                      }
                    }

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (showHeader)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(18, 12, 16, 4),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.notifications_active_outlined,
                                  size: 13,
                                  color: ns.inkSecondary,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '${formatDayHeader(record.capturedAt).toUpperCase()} • $dayCount',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.8,
                                    color: ns.inkSecondary,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        NotificationTile(
                          api: widget.api,
                          record: record,
                          highlightTerms: highlightTerms,
                          showTags: _settings.showTags,
                          isAppMuted:
                              _settings.ignoredPackages.contains(record.packageName),
                          onTap: () => _openDetailSheet(record),
                          onToggleStar: () => _toggleStar(record),
                          onMuteApp: () => _confirmTogglePackageIgnored(
                            record.packageName,
                            record.appName,
                          ),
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

class _HeaderCircleButton extends StatelessWidget {
  const _HeaderCircleButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
    this.active = false,
    this.activeColor,
    this.activeBg,
    this.activeBorder,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;
  final bool active;
  final Color? activeColor;
  final Color? activeBg;
  final Color? activeBorder;

  @override
  Widget build(BuildContext context) {
    final ns = context.nsColors;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: active ? (activeBg ?? ns.accentPrimarySoft) : ns.surfaceCard,
        shape: CircleBorder(
          side: BorderSide(
            color: active ? (activeBorder ?? ns.borderHighlight) : ns.borderHairline,
            width: 1,
          ),
        ),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 36,
            height: 36,
            child: Icon(
              icon,
              size: 19,
              color: active ? (activeColor ?? ns.accentPrimary) : ns.inkSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _FloatingBottomDock extends StatelessWidget {
  const _FloatingBottomDock({
    required this.selectedIndex,
    required this.onSelect,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final ns = context.nsColors;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 48),
      constraints: const BoxConstraints(maxWidth: 320),
      height: 62,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(32),
        boxShadow: ns.isDark
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.45),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ]
            : const [
                BoxShadow(
                  color: Color(0x140F172A),
                  blurRadius: 24,
                  offset: Offset(0, 8),
                ),
              ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(32),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            decoration: BoxDecoration(
              color: ns.surfaceElevated.withValues(alpha: ns.isDark ? 0.88 : 0.92),
              borderRadius: BorderRadius.circular(32),
              border: Border.all(color: ns.borderHairline, width: 1),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _DockTabItem(
                    label: 'Feed',
                    icon: Icons.inbox_outlined,
                    selectedIcon: Icons.inbox_rounded,
                    selected: selectedIndex == 0,
                    onTap: () => onSelect(0),
                  ),
                ),
                Expanded(
                  child: _DockTabItem(
                    label: 'Screen Time',
                    icon: Icons.donut_large_outlined,
                    selectedIcon: Icons.donut_large_rounded,
                    selected: selectedIndex == 1,
                    onTap: () => onSelect(1),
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

class _DockTabItem extends StatelessWidget {
  const _DockTabItem({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ns = context.nsColors;
    final activeColor = ns.accentPrimary;
    final fgColor = selected ? activeColor : ns.inkSecondary;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: selected ? 34 : 0,
            height: 2.5,
            decoration: BoxDecoration(
              color: selected ? activeColor : Colors.transparent,
              borderRadius: BorderRadius.circular(999),
              boxShadow: selected && ns.isDark
                  ? [
                      BoxShadow(
                        color: ns.accentGlow,
                        blurRadius: 8,
                      ),
                    ]
                  : null,
            ),
          ),
          const SizedBox(height: 5),
          Icon(selected ? selectedIcon : icon, size: 21, color: fgColor),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: fgColor,
            ),
          ),
          const SizedBox(height: 2),
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: selected ? 4 : 0,
            height: 4,
            decoration: BoxDecoration(
              color: selected ? activeColor : Colors.transparent,
              shape: BoxShape.circle,
              boxShadow: selected && ns.isDark
                  ? [
                      BoxShadow(
                        color: ns.accentGlow,
                        blurRadius: 6,
                      ),
                    ]
                  : null,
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
  });

  final ServiceStatus status;
  final bool captureEnabled;

  @override
  Widget build(BuildContext context) {
    final ns = context.nsColors;
    final Color fgColor;
    final Color bgColor;
    final Color borderColor;
    final String label;

    if (!status.notificationAccessGranted) {
      fgColor = ns.redInk;
      bgColor = ns.redBg;
      borderColor = ns.redBorder;
      label = 'Setup needed';
    } else if (!captureEnabled) {
      fgColor = ns.amberInk;
      bgColor = ns.amberBg;
      borderColor = ns.amberBorder;
      label = 'Paused';
    } else if (status.listenerConnected) {
      fgColor = ns.greenInk;
      bgColor = ns.greenBg;
      borderColor = ns.greenBorder;
      label = 'Listening';
    } else {
      fgColor = ns.amberInk;
      bgColor = ns.amberBg;
      borderColor = ns.amberBorder;
      label = 'Rebinding';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: borderColor, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: fgColor,
              shape: BoxShape.circle,
              boxShadow: ns.isDark
                  ? [
                      BoxShadow(
                        color: fgColor.withValues(alpha: 0.65),
                        blurRadius: 6,
                      ),
                    ]
                  : null,
            ),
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
    );
  }
}

class _SetupBanner extends StatelessWidget {
  const _SetupBanner({
    required this.onGrantPressed,
  });

  final VoidCallback onGrantPressed;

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
          FilledButton(
            onPressed: onGrantPressed,
            child: const Text('Grant Access'),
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
