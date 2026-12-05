import 'dart:async';

import 'package:flutter/material.dart';

import '../models/notification_models.dart';
import '../services/notistar_bridge.dart';
import '../utils/formatters.dart';
import '../widgets/app_icon_avatar.dart';
import '../widgets/notification_detail_sheet.dart';
import '../widgets/notification_tile.dart';
import '../widgets/person_call_history_sheet.dart';
import '../widgets/service_health_sheet.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.api});

  final NotistarApi api;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  static const int _pageSize = 60;

  int _tabIndex = 0;

  ServiceStatus _status = ServiceStatus.initial;
  CaptureSettings _settings = CaptureSettings.defaults;
  ArchiveStats _stats = ArchiveStats.empty;

  List<NotificationRecord> _notifications = [];
  List<NotificationRecord> _starredNotifications = [];
  List<AppSummary> _appSummaries = [];

  bool _loadingFeed = true;
  bool _loadingMore = false;
  bool _hasMore = true;

  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _starredSearchController =
      TextEditingController();
  final TextEditingController _appsSearchController = TextEditingController();
  final ScrollController _feedScrollController = ScrollController();
  Timer? _searchDebounce;
  StreamSubscription<Map<dynamic, dynamic>>? _eventSub;

  String _searchQuery = '';
  String _starredSearchQuery = '';
  String _appsSearchQuery = '';
  String? _selectedPackage;
  String? _selectedAppName;
  String _filterMode = 'all';
  bool _todayOnly = false;
  DateTime? _selectedDate;
  bool _hideCallLogBanner = false;
  bool _selectionMode = false;
  final Set<int> _selectedIds = {};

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
    _starredSearchController.dispose();
    _appsSearchController.dispose();
    _feedScrollController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshAll();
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
            _starredNotifications = _starredNotifications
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
    final matchesPackage =
        _selectedPackage == null || record.packageName == _selectedPackage;
    final matchesMode = _selectedPackage != null ||
        switch (_filterMode) {
          'system_ui' => record.isSystemUi,
          'calls' => record.isCall,
          'deleted' => record.isDeletedNotice,
          _ => true,
        };
    final fromMs = _fromFilterMs();
    final toMs = _toFilterMs();
    final matchesDate = (fromMs == null || record.capturedAt >= fromMs) &&
        (toMs == null || record.capturedAt <= toMs);
    final query = _searchQuery.trim().toLowerCase();
    final matchesQuery = query.isEmpty ||
        record.appName.toLowerCase().contains(query) ||
        record.displayTitle.toLowerCase().contains(query) ||
        record.displayBody.toLowerCase().contains(query) ||
        record.packageName.toLowerCase().contains(query);

    final isToday = isSameCalendarDay(
      record.capturedAt,
      DateTime.now().millisecondsSinceEpoch,
    );

    setState(() {
      if (matchesPackage &&
          matchesMode &&
          matchesDate &&
          matchesQuery &&
          !_notifications.any((e) => e.id == record.id)) {
        final updated = [record, ..._notifications]
          ..sort((a, b) {
            final cmp = b.capturedAt.compareTo(a.capturedAt);
            return cmp != 0 ? cmp : b.id.compareTo(a.id);
          });
        _notifications = updated;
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
  }

  void _handleLiveNotificationUpdated(NotificationRecord record) {
    if (!mounted) return;
    setState(() {
      _notifications = _notifications
          .map((n) => n.id == record.id ? record : n)
          .toList();
      _starredNotifications = _starredNotifications
          .map((n) => n.id == record.id ? record : n)
          .toList();
    });
  }

  Future<void> _initialLoad() async {
    await _refreshAll();
  }

  Future<void> _refreshAll() async {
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
        _loadFeed(reset: true),
        _loadStarred(),
        _loadApps(),
      ]);
    } catch (_) {
      if (mounted) {
        setState(() => _loadingFeed = false);
      }
    }
  }

  int? _fromFilterMs() {
    if (_selectedDate != null) {
      return DateTime(
        _selectedDate!.year,
        _selectedDate!.month,
        _selectedDate!.day,
      ).millisecondsSinceEpoch;
    }
    if (!_todayOnly) return null;
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;
  }

  int? _toFilterMs() {
    if (_selectedDate == null) return null;
    return DateTime(
      _selectedDate!.year,
      _selectedDate!.month,
      _selectedDate!.day,
      23,
      59,
      59,
      999,
    ).millisecondsSinceEpoch;
  }

  Future<void> _loadFeed({required bool reset}) async {
    if (reset) {
      setState(() {
        _loadingFeed = true;
        _hasMore = true;
      });
    } else {
      if (_loadingMore || !_hasMore) return;
      setState(() => _loadingMore = true);
    }

    final offset = reset ? 0 : _notifications.length;
    try {
      final items = await widget.api.getNotifications(
        limit: _pageSize,
        offset: offset,
        search: _searchQuery.trim().isEmpty ? null : _searchQuery.trim(),
        packageName: _selectedPackage,
        filterMode: _selectedPackage == null ? _filterMode : null,
        includeOngoing: true,
        fromMs: _fromFilterMs(),
        toMs: _toFilterMs(),
      );

      if (!mounted) return;
      setState(() {
        if (reset) {
          _notifications = items;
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
      if (!mounted) return;
      setState(() {
        _loadingFeed = false;
        _loadingMore = false;
      });
    }
  }

  Future<void> _loadStarred() async {
    final items = await widget.api.getNotifications(
      limit: 200,
      offset: 0,
      starredOnly: true,
      includeOngoing: true,
    );
    if (!mounted) return;
    setState(() => _starredNotifications = items);
  }

  Future<void> _loadApps() async {
    final apps = await widget.api.getAppSummaries(includeOngoing: true);
    if (!mounted) return;
    setState(() => _appSummaries = apps);
  }

  void _onFeedScroll() {
    if (_feedScrollController.position.pixels >=
        _feedScrollController.position.maxScrollExtent - 300) {
      _loadFeed(reset: false);
    }
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      setState(() => _searchQuery = value);
      _loadFeed(reset: true);
    });
  }

  Future<void> _toggleStar(NotificationRecord record) async {
    final next = !record.isStarred;
    final ok = await widget.api.setStarred(record.id, next);
    if (!ok || !mounted) return;
    setState(() {
      _notifications = _notifications
          .map((n) => n.id == record.id ? n.copyWith(isStarred: next) : n)
          .toList();
      if (!next) {
        _starredNotifications.removeWhere((n) => n.id == record.id);
      } else {
        _starredNotifications = _starredNotifications
            .map((n) => n.id == record.id ? n.copyWith(isStarred: true) : n)
            .toList();
      }
    });
    await Future.wait([_loadStarred(), _refreshStats()]);
  }

  List<NotificationRecord> get _filteredStarredNotifications {
    final q = _starredSearchQuery.trim().toLowerCase();
    if (q.isEmpty) return _starredNotifications;
    return _starredNotifications.where((r) {
      return r.appName.toLowerCase().contains(q) ||
          r.displayTitle.toLowerCase().contains(q) ||
          r.displayBody.toLowerCase().contains(q) ||
          (r.conversationTitle?.toLowerCase().contains(q) ?? false) ||
          r.packageName.toLowerCase().contains(q);
    }).toList();
  }

  List<AppSummary> get _filteredAppSummaries {
    final q = _appsSearchQuery.trim().toLowerCase();
    if (q.isEmpty) return _appSummaries;
    return _appSummaries.where((a) {
      return a.appName.toLowerCase().contains(q) ||
          a.packageName.toLowerCase().contains(q);
    }).toList();
  }

  List<NotificationRecord> get _visibleRecords =>
      _tabIndex == 1 ? _filteredStarredNotifications : _notifications;

  void _enterSelectionMode([NotificationRecord? initial]) {
    setState(() {
      _selectionMode = true;
      _selectedIds.clear();
      if (initial != null) {
        _selectedIds.add(initial.id);
      }
    });
  }

  void _exitSelectionMode() {
    setState(() {
      _selectionMode = false;
      _selectedIds.clear();
    });
  }

  void _toggleSelection(NotificationRecord record) {
    setState(() {
      if (_selectedIds.contains(record.id)) {
        _selectedIds.remove(record.id);
        if (_selectedIds.isEmpty) {
          _selectionMode = false;
        }
      } else {
        _selectedIds.add(record.id);
      }
    });
  }

  void _toggleSelectAllVisible() {
    final visible = _visibleRecords;
    if (visible.isEmpty) return;
    setState(() {
      final allSelected =
          visible.every((record) => _selectedIds.contains(record.id));
      if (allSelected) {
        _selectedIds.clear();
      } else {
        _selectedIds
          ..clear()
          ..addAll(visible.map((e) => e.id));
      }
    });
  }

  Future<void> _deleteSelected() async {
    if (_selectedIds.isEmpty) return;
    final idsToDelete = _selectedIds.toList();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete ${idsToDelete.length} selected?'),
        content: const Text(
          'Selected notifications will be permanently removed from NotiStar.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;

    final deleted = await widget.api.deleteNotifications(idsToDelete);
    if (!mounted) return;
    setState(() {
      _notifications.removeWhere((n) => _selectedIds.contains(n.id));
      _starredNotifications.removeWhere((n) => _selectedIds.contains(n.id));
      _selectionMode = false;
      _selectedIds.clear();
    });
    await Future.wait([_refreshStats(), _loadApps()]);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Deleted $deleted notifications')),
      );
    }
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
      if (!currentlyIgnored && _selectedPackage == packageName) {
        _selectedPackage = null;
        _selectedAppName = null;
      }
    });
    await _refreshAll();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          currentlyIgnored
              ? 'Unmuted $appName'
              : 'Muted $appName — moved to Settings > Muted apps',
        ),
      ),
    );
  }

  void _openPersonCallHistory(NotificationRecord record) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => PersonCallHistorySheet(
        api: widget.api,
        personName: record.displayTitle,
        phoneNumber: record.subText,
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
            _selectedPackage = record.packageName;
            _selectedAppName = record.appName;
            _filterMode = 'all';
            _tabIndex = 0;
          });
          _loadFeed(reset: true);
        },
        onToggleIgnoreApp: () =>
            _togglePackageIgnored(record.packageName, record.appName),
      ),
    );
  }

  Future<void> _openAppPickerSheet() async {
    final apps = await widget.api.getAppSummaries(includeOngoing: true);
    if (!mounted) return;
    String query = '';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final filtered = query.trim().isEmpty
                ? apps
                : apps
                    .where((a) =>
                        a.appName.toLowerCase().contains(query.toLowerCase()) ||
                        a.packageName
                            .toLowerCase()
                            .contains(query.toLowerCase()))
                    .toList();

            return DraggableScrollableSheet(
              initialChildSize: 0.65,
              minChildSize: 0.4,
              maxChildSize: 0.9,
              expand: false,
              builder: (ctx, scrollController) {
                return Column(
                  children: [
                    const SizedBox(height: 8),
                    Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Theme.of(ctx).colorScheme.outlineVariant,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                      child: Row(
                        children: [
                          Text(
                            'Filter by App',
                            style: Theme.of(ctx)
                                .textTheme
                                .titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          const Spacer(),
                          if (_selectedPackage != null)
                            TextButton(
                              onPressed: () {
                                Navigator.of(ctx).pop();
                                setState(() {
                                  _selectedPackage = null;
                                  _selectedAppName = null;
                                });
                                _loadFeed(reset: true);
                              },
                              child: const Text('Show All'),
                            ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: TextField(
                        onChanged: (v) => setSheetState(() => query = v),
                        decoration: InputDecoration(
                          hintText: 'Search apps...',
                          prefixIcon: const Icon(Icons.search_rounded),
                          isDense: true,
                          filled: true,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: filtered.isEmpty
                          ? const Center(child: Text('No apps recorded yet'))
                          : ListView.builder(
                              controller: scrollController,
                              itemCount: filtered.length,
                              itemBuilder: (ctx, idx) {
                                final app = filtered[idx];
                                final isSelected =
                                    app.packageName == _selectedPackage;
                                return ListTile(
                                  leading: AppIconAvatar(
                                    api: widget.api,
                                    packageName: app.packageName,
                                    appName: app.appName,
                                    size: 36,
                                  ),
                                  title: Text(
                                    app.appName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  subtitle: Text(
                                    '${app.totalCount} notifications',
                                  ),
                                  trailing: isSelected
                                      ? Icon(
                                          Icons.check_circle_rounded,
                                          color: Theme.of(ctx)
                                              .colorScheme
                                              .primary,
                                        )
                                      : null,
                                  onTap: () {
                                    Navigator.of(ctx).pop();
                                    setState(() {
                                      _selectedPackage = app.packageName;
                                      _selectedAppName = app.appName;
                                      _filterMode = 'all';
                                    });
                                    _loadFeed(reset: true);
                                  },
                                );
                              },
                            ),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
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

  @override
  Widget build(BuildContext context) {
    final showSelectButton = _tabIndex == 0 || _tabIndex == 1;
    return Scaffold(
      appBar: _selectionMode
          ? AppBar(
              leading: IconButton(
                onPressed: _exitSelectionMode,
                icon: const Icon(Icons.close_rounded),
                tooltip: 'Cancel selection',
              ),
              title: Text(
                '${_selectedIds.length} selected',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              actions: [
                IconButton(
                  onPressed: _toggleSelectAllVisible,
                  icon: const Icon(Icons.select_all_rounded),
                  tooltip: 'Select all',
                ),
                IconButton(
                  onPressed: _selectedIds.isEmpty ? null : _deleteSelected,
                  icon: const Icon(Icons.delete_outline_rounded),
                  tooltip: 'Delete selected',
                ),
              ],
            )
          : AppBar(
              title: const Text(
                'NotiStar',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              actions: [
                if (showSelectButton)
                  IconButton(
                    onPressed: () => _enterSelectionMode(),
                    icon: const Icon(Icons.checklist_rounded),
                    tooltip: 'Select to delete',
                  ),
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: _StatusPill(
                    status: _status,
                    captureEnabled: _settings.captureEnabled,
                    onTap: _openHealthSheet,
                  ),
                ),
              ],
            ),
      body: IndexedStack(
        index: _tabIndex,
        children: [
          _buildFeedTab(),
          _buildStarredTab(),
          _buildAppsTab(),
          _buildSettingsTab(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (index) {
          setState(() {
            _tabIndex = index;
            if (_selectionMode) {
              _selectionMode = false;
              _selectedIds.clear();
            }
          });
          if (index == 1) _loadStarred();
          if (index == 2) _loadApps();
          if (index == 3) _refreshStats();
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.notifications_none_rounded),
            selectedIcon: Icon(Icons.notifications_rounded),
            label: 'Feed',
          ),
          NavigationDestination(
            icon: Icon(Icons.star_outline_rounded),
            selectedIcon: Icon(Icons.star_rounded),
            label: 'Starred',
          ),
          NavigationDestination(
            icon: Icon(Icons.apps_outlined),
            selectedIcon: Icon(Icons.apps_rounded),
            label: 'Apps',
          ),
          NavigationDestination(
            icon: Icon(Icons.tune_outlined),
            selectedIcon: Icon(Icons.tune_rounded),
            label: 'Settings',
          ),
        ],
      ),
    );
  }

  Widget _buildFeedTab() {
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
            (!_hideCallLogBanner || _filterMode == 'calls'))
          _CallLogBanner(
            onAllowPressed: () async {
              await widget.api.requestCallLogPermission();
              await _refreshAll();
            },
            onDismissPressed: _filterMode == 'calls'
                ? null
                : () => setState(() => _hideCallLogBanner = true),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
          child: TextField(
            controller: _searchController,
            onChanged: _onSearchChanged,
            decoration: InputDecoration(
              hintText: 'Search messages, titles, or apps...',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _searchQuery.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () {
                        _searchController.clear();
                        _onSearchChanged('');
                      },
                    )
                  : null,
              filled: true,
              fillColor: Theme.of(context).brightness == Brightness.dark
                  ? const Color(0xFF171A24)
                  : Colors.white,
              isDense: true,
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(
                  color: Theme.of(context)
                      .colorScheme
                      .outlineVariant
                      .withValues(alpha: 0.45),
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(
                  color: Theme.of(context).colorScheme.primary,
                  width: 1.4,
                ),
              ),
            ),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            children: [
              ChoiceChip(
                label: const Text('All'),
                selected: _selectedPackage == null && _filterMode == 'all',
                onSelected: (_) {
                  setState(() {
                    _selectedPackage = null;
                    _selectedAppName = null;
                    _filterMode = 'all';
                  });
                  _loadFeed(reset: true);
                },
              ),
              const SizedBox(width: 8),
              if (_selectedPackage != null)
                InputChip(
                  label: Text(_selectedAppName ?? _selectedPackage!),
                  selected: true,
                  onPressed: _openAppPickerSheet,
                  onDeleted: () {
                    setState(() {
                      _selectedPackage = null;
                      _selectedAppName = null;
                    });
                    _loadFeed(reset: true);
                  },
                )
              else
                ActionChip(
                  avatar: const Icon(Icons.apps_rounded, size: 16),
                  label: const Text('Pick app'),
                  onPressed: _openAppPickerSheet,
                ),
              const SizedBox(width: 8),
              ChoiceChip(
                label: const Text('Calls'),
                selected: _selectedPackage == null && _filterMode == 'calls',
                onSelected: (val) {
                  setState(() {
                    _selectedPackage = null;
                    _selectedAppName = null;
                    _filterMode = val ? 'calls' : 'all';
                  });
                  _loadFeed(reset: true);
                },
              ),
              const SizedBox(width: 8),
              ChoiceChip(
                label: const Text('Deleted'),
                selected: _selectedPackage == null && _filterMode == 'deleted',
                onSelected: (val) {
                  setState(() {
                    _selectedPackage = null;
                    _selectedAppName = null;
                    _filterMode = val ? 'deleted' : 'all';
                  });
                  _loadFeed(reset: true);
                },
              ),
              const SizedBox(width: 8),
              ChoiceChip(
                label: const Text('System UI'),
                selected: _selectedPackage == null && _filterMode == 'system_ui',
                onSelected: (val) {
                  setState(() {
                    _selectedPackage = null;
                    _selectedAppName = null;
                    _filterMode = val ? 'system_ui' : 'all';
                  });
                  _loadFeed(reset: true);
                },
              ),
              const SizedBox(width: 8),
              FilterChip(
                label: Text('Today (${_stats.todayCount})'),
                selected: _todayOnly && _selectedDate == null,
                onSelected: (val) {
                  setState(() {
                    _todayOnly = val;
                    if (val) _selectedDate = null;
                  });
                  _loadFeed(reset: true);
                },
              ),
              const SizedBox(width: 8),
              if (_selectedDate != null)
                InputChip(
                  avatar: const Icon(Icons.calendar_today_rounded, size: 15),
                  label: Text(
                    formatDayHeader(_selectedDate!.millisecondsSinceEpoch),
                  ),
                  selected: true,
                  onPressed: _pickFilterDate,
                  onDeleted: () {
                    setState(() => _selectedDate = null);
                    _loadFeed(reset: true);
                  },
                )
              else
                ActionChip(
                  avatar: const Icon(Icons.calendar_today_rounded, size: 15),
                  label: const Text('Date'),
                  onPressed: _pickFilterDate,
                ),
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _refreshAll,
            child: _loadingFeed
                ? const Center(child: CircularProgressIndicator())
                : _notifications.isEmpty
                    ? ListView(
                        children: [
                          SizedBox(
                            height: MediaQuery.of(context).size.height * 0.48,
                            child: Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.inbox_rounded,
                                      size: 54,
                                      color: Theme.of(context).colorScheme.outline,
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      _status.notificationAccessGranted
                                          ? 'No matching notifications yet'
                                          : 'Enable Notification Access to begin',
                                      style: Theme.of(context).textTheme.titleMedium,
                                      textAlign: TextAlign.center,
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      _status.notificationAccessGranted
                                          ? 'Incoming notifications are saved locally even when you close NotiStar.'
                                          : 'Tap "Grant Access" above and enable NotiStar in Android settings.',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .onSurfaceVariant,
                                          ),
                                      textAlign: TextAlign.center,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      )
                    : ListView.builder(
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
                                  padding:
                                      const EdgeInsets.fromLTRB(16, 12, 16, 4),
                                  child: Text(
                                    formatDayHeader(record.capturedAt),
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelLarge
                                        ?.copyWith(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .primary,
                                          fontWeight: FontWeight.w700,
                                        ),
                                  ),
                                ),
                              NotificationTile(
                                api: widget.api,
                                record: record,
                                selectionMode: _selectionMode,
                                isSelected: _selectedIds.contains(record.id),
                                onTap: () => _selectionMode
                                    ? _toggleSelection(record)
                                    : _openDetailSheet(record),
                                onToggleStar: () => _toggleStar(record),
                                onLongPress: () => _selectionMode
                                    ? _toggleSelection(record)
                                    : _enterSelectionMode(record),
                              ),
                            ],
                          );
                        },
                      ),
          ),
        ),
      ],
    );
  }

  Widget _buildStarredTab() {
    final filtered = _filteredStarredNotifications;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
          child: TextField(
            controller: _starredSearchController,
            onChanged: (val) => setState(() => _starredSearchQuery = val),
            decoration: InputDecoration(
              hintText: 'Search starred notifications...',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _starredSearchQuery.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () {
                        _starredSearchController.clear();
                        setState(() => _starredSearchQuery = '');
                      },
                    )
                  : null,
              filled: true,
              fillColor: Theme.of(context).brightness == Brightness.dark
                  ? const Color(0xFF171A24)
                  : Colors.white,
              isDense: true,
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(
                  color: Theme.of(context)
                      .colorScheme
                      .outlineVariant
                      .withValues(alpha: 0.45),
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(
                  color: Theme.of(context).colorScheme.primary,
                  width: 1.4,
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.star_outline_rounded,
                          size: 54,
                          color: Theme.of(context).colorScheme.outline,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _starredNotifications.isEmpty
                              ? 'No starred notifications'
                              : 'No matching starred notifications',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _starredNotifications.isEmpty
                              ? 'Tap the star icon on any notification to keep it pinned here.'
                              : 'Try a different search term.',
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _loadStarred,
                  child: ListView.builder(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: filtered.length,
                    itemBuilder: (context, index) {
                      final record = filtered[index];
                      return NotificationTile(
                        api: widget.api,
                        record: record,
                        selectionMode: _selectionMode,
                        isSelected: _selectedIds.contains(record.id),
                        onTap: () => _selectionMode
                            ? _toggleSelection(record)
                            : _openDetailSheet(record),
                        onToggleStar: () => _toggleStar(record),
                        onLongPress: () => _selectionMode
                            ? _toggleSelection(record)
                            : _enterSelectionMode(record),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildAppsTab() {
    final filtered = _filteredAppSummaries;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cs = Theme.of(context).colorScheme;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
          child: TextField(
            controller: _appsSearchController,
            onChanged: (val) => setState(() => _appsSearchQuery = val),
            decoration: InputDecoration(
              hintText: 'Search apps...',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _appsSearchQuery.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () {
                        _appsSearchController.clear();
                        setState(() => _appsSearchQuery = '');
                      },
                    )
                  : null,
              filled: true,
              fillColor: isDark ? const Color(0xFF171A24) : Colors.white,
              isDense: true,
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(
                  color: cs.outlineVariant.withValues(alpha: 0.45),
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(color: cs.primary, width: 1.4),
              ),
            ),
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? Center(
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
                          style:
                              Theme.of(context).textTheme.bodyMedium?.copyWith(
                                    color: cs.onSurfaceVariant,
                                  ),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _loadApps,
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
                    itemCount: filtered.length,
                    itemBuilder: (context, index) {
                      final app = filtered[index];
                      return Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        elevation: 0,
                        color: isDark ? const Color(0xFF171A24) : Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: BorderSide(
                            color: cs.outlineVariant
                                .withValues(alpha: isDark ? 0.35 : 0.55),
                          ),
                        ),
                        child: ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          contentPadding:
                              const EdgeInsets.fromLTRB(14, 6, 8, 6),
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
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(
                            '${app.totalCount} saved • Last ${formatRelativeOrTime(app.latestAt)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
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
                          onTap: () {
                            setState(() {
                              _selectedPackage = app.packageName;
                              _selectedAppName = app.appName;
                              _filterMode = 'all';
                              _tabIndex = 0;
                            });
                            _loadFeed(reset: true);
                          },
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildSettingsTab() {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final cardColor = isDark ? const Color(0xFF171A24) : Colors.white;
    final cardShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
      side: BorderSide(
        color: cs.outlineVariant.withValues(alpha: isDark ? 0.35 : 0.55),
      ),
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 32),
      children: [
        Card(
          elevation: 0,
          color: cardColor,
          shape: cardShape,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.analytics_outlined, size: 20, color: cs.primary),
                    const SizedBox(width: 8),
                    Text(
                      'Local Archive Stats',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    _StatBox(label: 'Total', value: '${_stats.totalCount}'),
                    const SizedBox(width: 8),
                    _StatBox(label: 'Today', value: '${_stats.todayCount}'),
                    const SizedBox(width: 8),
                    _StatBox(label: 'Starred', value: '${_stats.starredCount}'),
                    const SizedBox(width: 8),
                    _StatBox(
                      label: 'DB Size',
                      value: formatBytes(_stats.dbSizeBytes),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        _SectionHeader(title: 'Background & Capture'),
        Card(
          elevation: 0,
          color: cardColor,
          shape: cardShape,
          child: Column(
            children: [
              ListTile(
                leading: Icon(
                  _status.isHealthy
                      ? Icons.verified_user_rounded
                      : Icons.shield_outlined,
                  color: _status.isHealthy ? Colors.green : Colors.orange,
                ),
                title: const Text('Background Reliability Checklist'),
                subtitle: Text(
                  _status.isHealthy
                      ? 'Listener bound • Battery ${_status.batteryOptimizationIgnored ? "unrestricted" : "optimized"}'
                      : 'Action needed to keep recording reliably',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: _openHealthSheet,
              ),
              const Divider(height: 1, indent: 16, endIndent: 16),
              SwitchListTile(
                title: const Text('Capture incoming notifications'),
                subtitle: const Text('Master switch for background archiving'),
                value: _settings.captureEnabled,
                onChanged: (val) async {
                  final updated =
                      await widget.api.updateSettings(captureEnabled: val);
                  if (mounted) setState(() => _settings = updated);
                },
              ),
              const Divider(height: 1, indent: 16, endIndent: 16),
              SwitchListTile(
                title: const Text('Keep-alive foreground service'),
                subtitle: const Text(
                  'Shows a silent persistent notification (like watch apps) so OEMs do not kill NotiStar',
                ),
                value: _settings.keepAliveEnabled,
                onChanged: (val) async {
                  final updated =
                      await widget.api.updateSettings(keepAliveEnabled: val);
                  final status = await widget.api.getStatus();
                  if (mounted) {
                    setState(() {
                      _settings = updated;
                      _status = status;
                    });
                  }
                },
              ),
              const Divider(height: 1, indent: 16, endIndent: 16),
              SwitchListTile(
                title: const Text('Ignore ongoing notifications'),
                subtitle: const Text(
                  'Skips music players, download progress bars, and persistent service banners',
                ),
                value: _settings.ignoreOngoing,
                onChanged: (val) async {
                  final updated =
                      await widget.api.updateSettings(ignoreOngoing: val);
                  if (mounted) setState(() => _settings = updated);
                },
              ),
              const Divider(height: 1, indent: 16, endIndent: 16),
              SwitchListTile(
                title: const Text('Ignore group summaries'),
                subtitle: const Text(
                  'Avoids duplicate "3 new messages" summary cards when individual messages are captured',
                ),
                value: _settings.ignoreGroupSummary,
                onChanged: (val) async {
                  final updated =
                      await widget.api.updateSettings(ignoreGroupSummary: val);
                  if (mounted) setState(() => _settings = updated);
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _SectionHeader(title: 'Apps & Local Backup'),
        Card(
          elevation: 0,
          color: cardColor,
          shape: cardShape,
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.notifications_off_outlined),
                title: Text('Muted apps (${_settings.ignoredPackages.length})'),
                subtitle: Text(
                  _settings.ignoredPackages.isEmpty
                      ? 'No apps muted'
                      : 'View hidden notifications or unmute apps',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: _openMutedAppsSheet,
              ),
              const Divider(height: 1, indent: 16, endIndent: 16),
              ListTile(
                leading: const Icon(Icons.download_rounded),
                title: const Text('Export local JSON backup'),
                subtitle:
                    const Text('Save all archived notifications to device storage'),
                onTap: _handleExportJson,
              ),
              const Divider(height: 1, indent: 16, endIndent: 16),
              ListTile(
                leading: const Icon(Icons.upload_file_rounded),
                title: const Text('Restore from JSON backup'),
                subtitle:
                    const Text('Import notifications without creating duplicates'),
                onTap: _handleImportJson,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _pickFilterDate() async {
    final now = DateTime.now();
    final rawFirst = _stats.oldestAt != null
        ? DateTime.fromMillisecondsSinceEpoch(_stats.oldestAt!)
        : now.subtract(const Duration(days: 365));
    final firstDate = rawFirst.isAfter(now) ? now : rawFirst;
    var initial = _selectedDate ?? now;
    if (initial.isAfter(now)) initial = now;
    if (initial.isBefore(firstDate)) initial = firstDate;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: firstDate,
      lastDate: now,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _selectedDate = picked;
      _todayOnly = false;
    });
    _loadFeed(reset: true);
  }

  Future<void> _openMutedAppsSheet() async {
    final mutedSummaries =
        await widget.api.getAppSummaries(includeOngoing: true, onlyMuted: true);
    if (!mounted) return;
    final summaryByPkg = {
      for (final item in mutedSummaries) item.packageName: item,
    };

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final muted = _settings.ignoredPackages.toList()..sort();
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Muted Apps & Hidden Notifications',
                      style: Theme.of(ctx)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Tap an app to view its hidden notifications or unmute to restore it to Feed and Apps.',
                      style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                            color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                          ),
                    ),
                    const SizedBox(height: 12),
                    if (muted.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 24),
                        child: Center(
                          child: Text(
                            'All apps are currently being archived.',
                          ),
                        ),
                      )
                    else
                      Flexible(
                        child: ListView.builder(
                          shrinkWrap: true,
                          itemCount: muted.length,
                          itemBuilder: (ctx, idx) {
                            final pkg = muted[idx];
                            final summary = summaryByPkg[pkg];
                            final appName = summary?.appName ?? pkg;
                            final count = summary?.totalCount ?? 0;
                            return ListTile(
                              leading: AppIconAvatar(
                                api: widget.api,
                                packageName: pkg,
                                appName: appName,
                                size: 36,
                              ),
                              title: Text(
                                appName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                '$count hidden notifications',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              onTap: () {
                                Navigator.of(ctx).pop();
                                _openMutedNotificationsSheet(pkg, appName);
                              },
                              trailing: TextButton(
                                onPressed: () async {
                                  final updated = await widget.api.updateSettings(
                                    togglePackageName: pkg,
                                    toggleIgnored: false,
                                  );
                                  if (!mounted) return;
                                  setState(() => _settings = updated);
                                  setSheetState(() {});
                                  await _refreshAll();
                                },
                                child: const Text('Unmute'),
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _openMutedNotificationsSheet(
    String packageName,
    String appName,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _MutedAppNotificationsSheet(
        api: widget.api,
        packageName: packageName,
        appName: appName,
        onOpenDetail: _openDetailSheet,
        onUnmute: () => _togglePackageIgnored(packageName, appName),
        onChanged: _refreshAll,
      ),
    );
  }

  Future<void> _handleExportJson() async {
    try {
      final res = await widget.api.exportJson();
      if (!mounted) return;
      if (res.exported) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Exported ${res.count} notifications to JSON')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Export failed: $e')),
      );
    }
  }

  Future<void> _handleImportJson() async {
    try {
      final res = await widget.api.importJson();
      if (!mounted || res.cancelled) return;
      await _refreshAll();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Restored ${res.imported} notifications (${res.skipped} skipped)',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Restore failed: $e')),
      );
    }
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
    final Color color;
    final String label;

    if (!status.notificationAccessGranted) {
      color = Colors.red;
      label = 'Setup needed';
    } else if (!captureEnabled) {
      color = Colors.orange;
      label = 'Paused';
    } else if (status.listenerConnected) {
      color = Colors.green;
      label = 'Listening';
    } else {
      color = Colors.orange;
      label = 'Rebinding';
    }

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.45)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: color,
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

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
      child: Text(
        title.toUpperCase(),
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.primary,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.8,
        ),
      ),
    );
  }
}

class _StatBox extends StatelessWidget {
  const _StatBox({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MutedAppNotificationsSheet extends StatefulWidget {
  const _MutedAppNotificationsSheet({
    required this.api,
    required this.packageName,
    required this.appName,
    required this.onOpenDetail,
    required this.onUnmute,
    required this.onChanged,
  });

  final NotistarApi api;
  final String packageName;
  final String appName;
  final ValueChanged<NotificationRecord> onOpenDetail;
  final Future<void> Function() onUnmute;
  final Future<void> Function() onChanged;

  @override
  State<_MutedAppNotificationsSheet> createState() =>
      _MutedAppNotificationsSheetState();
}

class _MutedAppNotificationsSheetState
    extends State<_MutedAppNotificationsSheet> {
  List<NotificationRecord> _items = [];
  bool _loading = true;
  String _search = '';
  bool _selectionMode = false;
  final Set<int> _selectedIds = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final items = await widget.api.getNotifications(
      limit: 300,
      packageName: widget.packageName,
      includeOngoing: true,
      includeMuted: true,
    );
    if (!mounted) return;
    setState(() {
      _items = items;
      _loading = false;
    });
  }

  List<NotificationRecord> get _filtered {
    final q = _search.trim().toLowerCase();
    if (q.isEmpty) return _items;
    return _items.where((r) {
      return r.displayTitle.toLowerCase().contains(q) ||
          r.displayBody.toLowerCase().contains(q) ||
          (r.conversationTitle?.toLowerCase().contains(q) ?? false);
    }).toList();
  }

  void _toggleSelection(NotificationRecord record) {
    setState(() {
      if (_selectedIds.contains(record.id)) {
        _selectedIds.remove(record.id);
        if (_selectedIds.isEmpty) _selectionMode = false;
      } else {
        _selectedIds.add(record.id);
      }
    });
  }

  void _selectAll() {
    final visible = _filtered;
    if (visible.isEmpty) return;
    setState(() {
      final all = visible.every((r) => _selectedIds.contains(r.id));
      if (all) {
        _selectedIds.clear();
      } else {
        _selectedIds
          ..clear()
          ..addAll(visible.map((r) => r.id));
      }
    });
  }

  Future<void> _deleteSelected() async {
    if (_selectedIds.isEmpty) return;
    final ids = _selectedIds.toList();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete ${ids.length} selected?'),
        content: const Text(
          'Selected muted notifications will be permanently deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    await widget.api.deleteNotifications(ids);
    if (!mounted) return;
    setState(() {
      _items.removeWhere((r) => _selectedIds.contains(r.id));
      _selectionMode = false;
      _selectedIds.clear();
    });
    await widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final visible = _filtered;
    final cs = Theme.of(context).colorScheme;

    return DraggableScrollableSheet(
      initialChildSize: 0.78,
      minChildSize: 0.45,
      maxChildSize: 0.94,
      expand: false,
      builder: (ctx, scrollController) {
        return Column(
          children: [
            const SizedBox(height: 8),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: cs.outlineVariant,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
              child: _selectionMode
                  ? Row(
                      children: [
                        IconButton(
                          onPressed: () => setState(() {
                            _selectionMode = false;
                            _selectedIds.clear();
                          }),
                          icon: const Icon(Icons.close_rounded),
                        ),
                        Expanded(
                          child: Text(
                            '${_selectedIds.length} selected',
                            style: Theme.of(ctx)
                                .textTheme
                                .titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Select all',
                          onPressed: _selectAll,
                          icon: const Icon(Icons.select_all_rounded),
                        ),
                        IconButton(
                          tooltip: 'Delete selected',
                          onPressed:
                              _selectedIds.isEmpty ? null : _deleteSelected,
                          icon: const Icon(Icons.delete_outline_rounded),
                        ),
                      ],
                    )
                  : Row(
                      children: [
                        AppIconAvatar(
                          api: widget.api,
                          packageName: widget.packageName,
                          appName: widget.appName,
                          size: 38,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${widget.appName} (Muted)',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(ctx)
                                    .textTheme
                                    .titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              Text(
                                '${_items.length} saved • Hidden from Feed & Apps',
                                style: Theme.of(ctx).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Select to delete',
                          onPressed: _items.isEmpty
                              ? null
                              : () => setState(() => _selectionMode = true),
                          icon: const Icon(Icons.checklist_rounded),
                        ),
                        TextButton(
                          onPressed: () async {
                            Navigator.of(ctx).pop();
                            await widget.onUnmute();
                          },
                          child: const Text('Unmute'),
                        ),
                      ],
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                onChanged: (v) => setState(() => _search = v),
                decoration: InputDecoration(
                  hintText: 'Search in ${widget.appName}...',
                  prefixIcon: const Icon(Icons.search_rounded),
                  isDense: true,
                  filled: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : visible.isEmpty
                      ? const Center(
                          child: Text('No saved notifications for this app'),
                        )
                      : ListView.builder(
                          controller: scrollController,
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          itemCount: visible.length,
                          itemBuilder: (ctx, idx) {
                            final record = visible[idx];
                            return NotificationTile(
                              api: widget.api,
                              record: record,
                              selectionMode: _selectionMode,
                              isSelected: _selectedIds.contains(record.id),
                              onTap: () => _selectionMode
                                  ? _toggleSelection(record)
                                  : widget.onOpenDetail(record),
                              onToggleStar: () async {
                                await widget.api
                                    .setStarred(record.id, !record.isStarred);
                                await _load();
                                await widget.onChanged();
                              },
                              onLongPress: () {
                                if (_selectionMode) {
                                  _toggleSelection(record);
                                } else {
                                  setState(() {
                                    _selectionMode = true;
                                    _selectedIds
                                      ..clear()
                                      ..add(record.id);
                                  });
                                }
                              },
                            );
                          },
                        ),
            ),
          ],
        );
      },
    );
  }
}
