import 'dart:async';

import 'package:flutter/material.dart';

import '../models/notification_models.dart';
import '../services/notistar_bridge.dart';
import '../theme/notistar_theme.dart';
import '../utils/formatters.dart';
import '../utils/search_matcher.dart';
import '../widgets/app_icon_avatar.dart';
import '../widgets/notification_copy_sheet.dart';
import '../widgets/notification_tile.dart';
import 'screen_time_data_screen.dart';
import 'storage_manager_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.api,
    required this.initialSettings,
    required this.initialStatus,
    required this.initialStats,
    required this.onOpenDetail,
    required this.onChanged,
    this.onThemeModeChanged,
  });

  final NotistarApi api;
  final CaptureSettings initialSettings;
  final ServiceStatus initialStatus;
  final ArchiveStats initialStats;
  final ValueChanged<NotificationRecord> onOpenDetail;
  final Future<void> Function() onChanged;
  final ValueChanged<String>? onThemeModeChanged;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late CaptureSettings _settings;
  // late ServiceStatus _status;
  late ArchiveStats _stats;
  int _dbTapCount = 0;
  Timer? _dbTapResetTimer;

  @override
  void initState() {
    super.initState();
    _settings = widget.initialSettings;
    // _status = widget.initialStatus;
    _stats = widget.initialStats;
    _reload();
  }

  @override
  void dispose() {
    _dbTapResetTimer?.cancel();
    super.dispose();
  }

  Future<void> _onDbSizeTap() async {
    _dbTapResetTimer?.cancel();
    _dbTapCount += 1;
    if (_dbTapCount >= 3) {
      _dbTapCount = 0;
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => StorageManagerScreen(
            api: widget.api,
            onChanged: () async {
              await Future.wait([_reload(), widget.onChanged()]);
            },
          ),
        ),
      );
      if (mounted) {
        await Future.wait([_reload(), widget.onChanged()]);
      }
      return;
    }
    _dbTapResetTimer = Timer(const Duration(milliseconds: 1800), () {
      _dbTapCount = 0;
    });
  }

  Future<void> _reload() async {
    final results = await Future.wait([
      widget.api.getSettings(),
      widget.api.getStats(),
    ]);
    if (!mounted) return;
    setState(() {
      _settings = results[0] as CaptureSettings;
      _stats = results[1] as ArchiveStats;
    });
  }

  Future<void> _togglePackageIgnored(String packageName, String appName) async {
    final currentlyIgnored = _settings.ignoredPackages.contains(packageName);
    final updated = await widget.api.updateSettings(
      togglePackageName: packageName,
      toggleIgnored: !currentlyIgnored,
    );
    if (!mounted) return;
    setState(() => _settings = updated);
    await Future.wait([_reload(), widget.onChanged()]);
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

  Future<void> _openMutedAppsSheet() async {
    final results = await Future.wait([
      widget.api.getAppSummaries(onlyMuted: true),
      widget.api.getInstalledApps(),
    ]);
    if (!mounted) return;
    final mutedSummaries = results[0] as List<AppSummary>;
    final installedApps = results[1] as List<ScreenTimeAppUsage>;
    final summaryByPkg = {
      for (final item in mutedSummaries) item.packageName: item,
    };
    final installedNameByPkg = {
      for (final item in installedApps)
        if (item.appName.isNotEmpty) item.packageName: item.appName,
    };

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final ns = ctx.nsColors;
            final muted = _settings.ignoredPackages.toList()..sort();
            final hiddenTotal = muted.fold<int>(
              0,
              (acc, pkg) => acc + (summaryByPkg[pkg]?.totalCount ?? 0),
            );
            final hiddenStarred = muted.fold<int>(
              0,
              (acc, pkg) => acc + (summaryByPkg[pkg]?.starredCount ?? 0),
            );

            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: ns.borderHighlight,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Muted Apps & Hidden Notifications',
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w700,
                        color: ns.inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Hidden notifications stay stored here and are excluded from Feed and main archive stats.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: ns.inkSecondary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        _StatBox(
                          label: 'Muted Apps',
                          value: '${muted.length}',
                          fill: ns.surfaceInput,
                        ),
                        const SizedBox(width: 8),
                        _StatBox(
                          label: 'Hidden Total',
                          value: _formatStatCount(hiddenTotal),
                          fill: ns.surfaceInput,
                        ),
                        const SizedBox(width: 8),
                        _StatBox(
                          label: 'Starred',
                          value: _formatStatCount(hiddenStarred),
                          fill: ns.surfaceInput,
                          trailingIcon: Icon(
                            Icons.star_rounded,
                            size: 14,
                            color: ns.amberInk,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (muted.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        child: Center(
                          child: Text(
                            'All apps are currently being archived.',
                            style: TextStyle(color: ns.inkSecondary),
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
                            final appName = (summary != null &&
                                    summary.appName.isNotEmpty)
                                ? summary.appName
                                : (installedNameByPkg[pkg] ??
                                    ((pkg == 'com.android.systemui' ||
                                            pkg == 'android')
                                        ? 'System UI'
                                        : pkg));
                            final count = summary?.totalCount ?? 0;
                            final isCaptureBlocked =
                                _settings.blockedCapturePackages.contains(pkg);
                            return ListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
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
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: ns.inkPrimary,
                                ),
                              ),
                              subtitle: Text(
                                isCaptureBlocked
                                    ? '$count hidden • Not saving new'
                                    : '$count hidden notifications',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: ns.inkSecondary),
                              ),
                              onTap: () {
                                Navigator.of(ctx).pop();
                                _openMutedNotificationsSheet(pkg, appName);
                              },
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Tooltip(
                                    message: isCaptureBlocked
                                        ? 'Resume saving notifications to database'
                                        : 'Stop saving new notifications to database',
                                    child: FilterChip(
                                      visualDensity: VisualDensity.compact,
                                      materialTapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      label: Text(
                                        isCaptureBlocked
                                            ? 'Stopped'
                                            : "Don't save",
                                        style: const TextStyle(fontSize: 11.5),
                                      ),
                                      selected: isCaptureBlocked,
                                      onSelected: (blocked) async {
                                        final updated =
                                            await widget.api.updateSettings(
                                          toggleBlockedPackageName: pkg,
                                          toggleBlockedCapture: blocked,
                                        );
                                        if (!mounted) return;
                                        setState(() => _settings = updated);
                                        setSheetState(() {});
                                        await Future.wait([
                                          _reload(),
                                          widget.onChanged(),
                                        ]);
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  TextButton(
                                    style: TextButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                      minimumSize: Size.zero,
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    onPressed: () async {
                                      final updated =
                                          await widget.api.updateSettings(
                                        togglePackageName: pkg,
                                        toggleIgnored: false,
                                      );
                                      if (!mounted) return;
                                      setState(() => _settings = updated);
                                      setSheetState(() {});
                                      await Future.wait([
                                        _reload(),
                                        widget.onChanged(),
                                      ]);
                                    },
                                    child: const Text('Unmute'),
                                  ),
                                ],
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

  Future<void> _openBlockedCaptureSheet() async {
    final results = await Future.wait([
      widget.api.getInstalledApps(),
      widget.api.getAppSummaries(),
    ]);
    if (!mounted) return;
    final installed = results[0] as List<ScreenTimeAppUsage>;
    final summaries = results[1] as List<AppSummary>;

    final appNames = <String, String>{};
    for (final app in installed) {
      appNames[app.packageName] =
          app.appName.isNotEmpty ? app.appName : app.packageName;
    }
    for (final summary in summaries) {
      appNames.putIfAbsent(
        summary.packageName,
        () => summary.appName.isNotEmpty ? summary.appName : summary.packageName,
      );
    }
    for (final pkg in _settings.blockedCapturePackages) {
      appNames.putIfAbsent(pkg, () => pkg);
    }
    for (final pkg in _settings.ignoredPackages) {
      appNames.putIfAbsent(pkg, () => pkg);
    }

    var searchQuery = '';
    final searchController = TextEditingController();

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final ns = ctx.nsColors;
            final blocked = _settings.blockedCapturePackages;
            final query = searchQuery.trim().toLowerCase();
            final entries = appNames.entries.where((e) {
              if (query.isEmpty) return true;
              return e.value.toLowerCase().contains(query) ||
                  e.key.toLowerCase().contains(query);
            }).toList()
              ..sort((a, b) {
                final aBlocked = blocked.contains(a.key);
                final bBlocked = blocked.contains(b.key);
                if (aBlocked != bBlocked) return aBlocked ? -1 : 1;
                return a.value.toLowerCase().compareTo(b.value.toLowerCase());
              });

            return SafeArea(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(ctx).height * 0.85,
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: ns.borderHighlight,
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'Stop Capturing Apps',
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w700,
                          color: ns.inkPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Selected apps are skipped completely so new notifications are never saved to your database.',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: ns.inkSecondary,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: searchController,
                        onChanged: (v) => setSheetState(() => searchQuery = v),
                        decoration: InputDecoration(
                          hintText: 'Search apps or packages...',
                          prefixIcon: const Icon(Icons.search_rounded, size: 20),
                          suffixIcon: searchQuery.isEmpty
                              ? null
                              : IconButton(
                                  icon: const Icon(Icons.close_rounded, size: 18),
                                  onPressed: () {
                                    searchController.clear();
                                    setSheetState(() => searchQuery = '');
                                  },
                                ),
                          isDense: true,
                          filled: true,
                          fillColor: ns.surfaceInput,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (entries.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 24),
                          child: Center(
                            child: Text(
                              'No matching apps found.',
                              style: TextStyle(color: ns.inkSecondary),
                            ),
                          ),
                        )
                      else
                        Flexible(
                          child: ListView.builder(
                            shrinkWrap: true,
                            itemCount: entries.length,
                            itemBuilder: (ctx, idx) {
                              final entry = entries[idx];
                              final pkg = entry.key;
                              final appName = entry.value;
                              final isBlocked = blocked.contains(pkg);
                              return SwitchListTile(
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                ),
                                secondary: AppIconAvatar(
                                  api: widget.api,
                                  packageName: pkg,
                                  appName: appName,
                                  size: 36,
                                ),
                                title: Text(
                                  appName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: ns.inkPrimary,
                                  ),
                                ),
                                subtitle: Text(
                                  pkg,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: ns.inkSecondary,
                                  ),
                                ),
                                value: isBlocked,
                                onChanged: (val) async {
                                  final updated =
                                      await widget.api.updateSettings(
                                    toggleBlockedPackageName: pkg,
                                    toggleBlockedCapture: val,
                                  );
                                  if (!mounted) return;
                                  setState(() => _settings = updated);
                                  setSheetState(() {});
                                  await Future.wait([
                                    _reload(),
                                    widget.onChanged(),
                                  ]);
                                },
                              );
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
    searchController.dispose();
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
        onOpenDetail: widget.onOpenDetail,
        onUnmute: () => _togglePackageIgnored(packageName, appName),
        onChanged: () async {
          await Future.wait([_reload(), widget.onChanged()]);
        },
      ),
    );
  }

  Future<void> _openDefaultFeedFilterSheet() async {
    final options = <({String key, String label, String subtitle})>[
      (
        key: 'all',
        label: 'All',
        subtitle: 'Show all captured notifications including ongoing alerts',
      ),
      if (_settings.showNoOngoingFilter)
        (
          key: 'no_ongoing',
          label: 'No ongoing',
          subtitle: 'Hide background ongoing alerts while keeping calls',
        ),
      (
        key: 'apps',
        label: 'Apps',
        subtitle: 'Open the Apps directory when Feed opens',
      ),
      (
        key: 'calls',
        label: 'Calls',
        subtitle: 'Start Feed filtered to phone and app calls',
      ),
      (
        key: 'today',
        label: 'Today',
        subtitle: 'Start Feed filtered to today’s notifications',
      ),
    ];

    final current =
        FeedSearchFilters.normalizeDefaultFilter(_settings.defaultFeedFilter);
    final orderedOptions = [
      ...options.where((o) => o.key == 'all'),
      if (current != 'all') ...options.where((o) => o.key == current),
      ...options.where((o) => o.key != 'all' && o.key != current),
    ];

    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        final ns = ctx.nsColors;
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: ns.borderHighlight,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Default Feed Filter',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: ns.inkPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'All stays first; the active default has a dot and opens on launch.',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: ns.inkSecondary,
                  ),
                ),
                const SizedBox(height: 10),
                for (final opt in orderedOptions) ...[
                  Material(
                    color: current == opt.key
                        ? ns.accentPrimarySoft
                        : Colors.transparent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(
                        color: current == opt.key
                            ? ns.borderHighlight
                            : Colors.transparent,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 10),
                      title: Row(
                        children: [
                          if (current == opt.key)
                            Container(
                              width: 6,
                              height: 6,
                              margin: const EdgeInsets.only(right: 6),
                              decoration: BoxDecoration(
                                color: ns.accentPrimary,
                                shape: BoxShape.circle,
                              ),
                            ),
                          Text(
                            opt.label,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: current == opt.key
                                  ? ns.accentPrimary
                                  : ns.inkPrimary,
                            ),
                          ),
                        ],
                      ),
                      subtitle: Text(
                        opt.subtitle,
                        style: TextStyle(color: ns.inkSecondary),
                      ),
                      trailing: current == opt.key
                          ? Icon(
                              Icons.check_circle_rounded,
                              color: ns.accentPrimary,
                            )
                          : Icon(
                              Icons.radio_button_unchecked_rounded,
                              color: ns.inkTertiary,
                            ),
                      onTap: () => Navigator.of(ctx).pop(opt.key),
                    ),
                  ),
                  const SizedBox(height: 4),
                ],
              ],
            ),
          ),
        );
      },
    );

    if (selected == null || selected == current || !mounted) return;
    final updated = await widget.api.updateSettings(defaultFeedFilter: selected);
    if (!mounted) return;
    setState(() => _settings = updated);
    await widget.onChanged();
  }

  Future<void> _setSystemUiMode(String mode) async {
    if (mode == _settings.systemUiMode) return;
    final updated = await widget.api.updateSettings(systemUiMode: mode);
    if (!mounted) return;
    setState(() => _settings = updated);
    await Future.wait([_reload(), widget.onChanged()]);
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
      await Future.wait([_reload(), widget.onChanged()]);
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

  Future<void> _setThemeMode(String mode) async {
    final updated = await widget.api.updateSettings(themeMode: mode);
    if (!mounted) return;
    setState(() => _settings = updated);
    widget.onThemeModeChanged?.call(updated.themeMode);
  }

  String _formatStatCount(int count) {
    final raw = count.toString();
    if (raw.length <= 3) return raw;
    final buf = StringBuffer();
    for (var i = 0; i < raw.length; i++) {
      if (i > 0 && (raw.length - i) % 3 == 0) buf.write(',');
      buf.write(raw[i]);
    }
    return buf.toString();
  }

  @override
  Widget build(BuildContext context) {
    final ns = context.nsColors;
    final currentThemeMode =
        CaptureSettings.normalizeThemeMode(_settings.themeMode);

    Widget buildCard({
      required EdgeInsetsGeometry padding,
      required Widget child,
    }) {
      return Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          boxShadow: ns.cardShadow,
        ),
        child: Material(
          color: ns.surfaceCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: ns.borderHairline, width: 1),
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(padding: padding, child: child),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Settings',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 22,
            letterSpacing: -0.4,
            color: ns.inkPrimary,
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 36),
        children: [
          buildCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _CardSectionHeader(
                  icon: Icons.bar_chart_rounded,
                  title: 'LOCAL ARCHIVE STATS',
                  color: ns.inkSecondary,
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    _StatBox(
                      label: 'Total',
                      value: _formatStatCount(_stats.totalCount),
                      fill: ns.surfaceInput,
                    ),
                    const SizedBox(width: 10),
                    _StatBox(
                      label: 'Today',
                      value: _formatStatCount(_stats.todayCount),
                      fill: ns.surfaceInput,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    _StatBox(
                      label: 'Starred',
                      value: _formatStatCount(_stats.starredCount),
                      fill: ns.surfaceInput,
                      trailingIcon: Icon(
                        Icons.star_rounded,
                        size: 15,
                        color: ns.amberInk,
                      ),
                    ),
                    const SizedBox(width: 10),
                    _StatBox(
                      label: 'DB Size',
                      value: formatBytes(_stats.dbSizeBytes),
                      fill: ns.surfaceInput,
                      onTap: _onDbSizeTap,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          buildCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _CardSectionHeader(
                  icon: Icons.palette_outlined,
                  title: 'APPEARANCE',
                  color: ns.inkSecondary,
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: ns.surfaceInput,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: ns.borderHairline),
                  ),
                  child: Row(
                    children: [
                      for (final opt in const [
                        (key: 'system', label: 'System', icon: Icons.brightness_auto_rounded),
                        (key: 'light', label: 'Light', icon: Icons.light_mode_rounded),
                        (key: 'dark', label: 'Dark', icon: Icons.dark_mode_rounded),
                      ])
                        Expanded(
                          child: _ThemeOptionPill(
                            label: opt.label,
                            icon: opt.icon,
                            selected: currentThemeMode == opt.key,
                            onTap: () => _setThemeMode(opt.key),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          buildCard(
            padding: const EdgeInsets.only(top: 14, bottom: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: _CardSectionHeader(
                    icon: Icons.tune_rounded,
                    title: 'FEED & QUICK FILTERS',
                    color: ns.inkSecondary,
                  ),
                ),
                const SizedBox(height: 4),
                ListTile(
                  title: const Text('Default feed filter'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: ns.accentPrimarySoft,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 5,
                              height: 5,
                              decoration: BoxDecoration(
                                color: ns.accentPrimary,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              FeedSearchFilters.defaultFilterLabel(
                                _settings.defaultFeedFilter,
                              ),
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: ns.accentPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Icon(Icons.chevron_right_rounded, color: ns.inkSecondary),
                    ],
                  ),
                  subtitle: Text(
                    'Opens Feed on ${FeedSearchFilters.defaultFilterLabel(_settings.defaultFeedFilter)}',
                  ),
                  onTap: _openDefaultFeedFilterSheet,
                ),
                Divider(height: 1, indent: 16, endIndent: 16, color: ns.borderHairline),
                SwitchListTile(
                  title: const Text("Show 'No ongoing' filter"),
                  subtitle: const Text(
                    'Add a quick chip to hide background ongoing alerts',
                  ),
                  value: _settings.showNoOngoingFilter,
                  onChanged: (val) async {
                    final nextDefault = (!val &&
                            _settings.defaultFeedFilter == 'no_ongoing')
                        ? 'all'
                        : null;
                    final updated = await widget.api.updateSettings(
                      showNoOngoingFilter: val,
                      defaultFeedFilter: nextDefault,
                    );
                    if (mounted) setState(() => _settings = updated);
                    await widget.onChanged();
                  },
                ),
                Divider(height: 1, indent: 16, endIndent: 16, color: ns.borderHairline),
                SwitchListTile(
                  title: const Text('Show tags'),
                  subtitle: const Text(
                    'Display status tags like Call, Deleted, Ongoing, and System UI on cards',
                  ),
                  value: _settings.showTags,
                  onChanged: (val) async {
                    final updated = await widget.api.updateSettings(
                      showTags: val,
                    );
                    if (mounted) setState(() => _settings = updated);
                    await widget.onChanged();
                  },
                ),
                Divider(height: 1, indent: 16, endIndent: 16, color: ns.borderHairline),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'System UI notifications',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w500,
                          color: ns.inkPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        switch (_settings.systemUiMode) {
                          'on' => 'Captured and shown in Feed',
                          'mute' =>
                            'Hidden from Feed, viewable in Muted apps',
                          _ => 'Hidden from Feed; new alerts not captured',
                        },
                        style: TextStyle(
                          fontSize: 12.5,
                          color: ns.inkSecondary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: ns.surfaceInput,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: ns.borderHairline),
                        ),
                        child: Row(
                          children: [
                            for (final opt in const [
                              (
                                key: 'off',
                                label: 'Off',
                                icon: Icons.block_rounded,
                              ),
                              (
                                key: 'on',
                                label: 'On',
                                icon: Icons.visibility_outlined,
                              ),
                              (
                                key: 'mute',
                                label: 'Mute',
                                icon: Icons.notifications_off_outlined,
                              ),
                            ])
                              Expanded(
                                child: _ThemeOptionPill(
                                  label: opt.label,
                                  icon: opt.icon,
                                  selected: _settings.systemUiMode == opt.key,
                                  onTap: () => _setSystemUiMode(opt.key),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                // Capture incoming notifications stays enabled by default;
                // uncomment below along with Keep-alive if manual toggling is needed later:
                // SwitchListTile(
                //   title: const Text('Capture incoming notifications'),
                //   subtitle: const Text('Master switch for background archiving'),
                //   value: _settings.captureEnabled,
                //   onChanged: (val) async { ... },
                // ),
                // SwitchListTile(
                //   title: const Text('Keep-alive foreground service'),
                //   ...
                // ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          buildCard(
            padding: const EdgeInsets.only(top: 14, bottom: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: _CardSectionHeader(
                    icon: Icons.grid_view_rounded,
                    title: 'APPS & LOCAL BACKUP',
                    color: ns.inkSecondary,
                  ),
                ),
                const SizedBox(height: 4),
                ListTile(
                  title:
                      Text('Muted apps (${_settings.ignoredPackages.length})'),
                  subtitle: Text(
                    _settings.ignoredPackages.isEmpty
                        ? 'No apps muted'
                        : 'View hidden notifications or unmute apps',
                  ),
                  trailing: Icon(Icons.chevron_right_rounded, color: ns.inkSecondary),
                  onTap: _openMutedAppsSheet,
                ),
                Divider(height: 1, indent: 16, endIndent: 16, color: ns.borderHairline),
                ListTile(
                  title: Text(
                    'Stop capturing apps (${_settings.blockedCapturePackages.length})',
                  ),
                  subtitle: Text(
                    _settings.blockedCapturePackages.isEmpty
                        ? 'All apps saved to database'
                        : 'Selected apps are not saved to database',
                  ),
                  trailing: Icon(Icons.chevron_right_rounded, color: ns.inkSecondary),
                  onTap: _openBlockedCaptureSheet,
                ),
                Divider(height: 1, indent: 16, endIndent: 16, color: ns.borderHairline),
                ListTile(
                  title: const Text('Export local JSON backup'),
                  subtitle: const Text(
                    'Save all archived notifications to device storage',
                  ),
                  trailing: Icon(Icons.download_rounded, color: ns.inkSecondary),
                  onTap: _handleExportJson,
                ),
                Divider(height: 1, indent: 16, endIndent: 16, color: ns.borderHairline),
                ListTile(
                  title: const Text('Restore from JSON backup'),
                  subtitle: const Text(
                    'Import notifications without creating duplicates',
                  ),
                  trailing: Icon(Icons.upload_rounded, color: ns.inkSecondary),
                  onTap: _handleImportJson,
                ),
                Divider(height: 1, indent: 16, endIndent: 16, color: ns.borderHairline),
                ListTile(
                  title: const Text('Manage screen time data'),
                  subtitle: const Text(
                    'Delete Screen Time history by app, date, or all',
                  ),
                  trailing: Icon(Icons.chevron_right_rounded, color: ns.inkSecondary),
                  onTap: () async {
                    await Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) => ScreenTimeDataScreen(
                          api: widget.api,
                          onChanged: () async {
                            await Future.wait([_reload(), widget.onChanged()]);
                          },
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          buildCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _CardSectionHeader(
                  icon: Icons.verified_user_outlined,
                  title: 'ABOUT',
                  color: ns.inkSecondary,
                ),
                const SizedBox(height: 10),
                Text(
                  'NotiStar v1.0.0 — 100% offline, private on-device archive.',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: ns.inkSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CardSectionHeader extends StatelessWidget {
  const _CardSectionHeader({
    required this.icon,
    required this.title,
    required this.color,
  });

  final IconData icon;
  final String title;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 15, color: color),
        const SizedBox(width: 7),
        Text(
          title,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.8,
            color: color,
          ),
        ),
      ],
    );
  }
}

class _ThemeOptionPill extends StatelessWidget {
  const _ThemeOptionPill({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ns = context.nsColors;
    return Material(
      color: selected ? ns.accentPillFill : Colors.transparent,
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        borderRadius: BorderRadius.circular(11),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 15,
                color: selected ? Colors.white : ns.inkSecondary,
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: selected ? Colors.white : ns.inkPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatBox extends StatelessWidget {
  const _StatBox({
    required this.label,
    required this.value,
    required this.fill,
    this.trailingIcon,
    this.onTap,
  });

  final String label;
  final String value;
  final Color fill;
  final Widget? trailingIcon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ns = context.nsColors;
    return Expanded(
      child: Material(
        color: fill,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: ns.borderHairline, width: 0.85),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: ns.inkSecondary,
                      ),
                    ),
                    if (trailingIcon != null) ...[
                      const Spacer(),
                      trailingIcon!,
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                    color: ns.inkPrimary,
                    fontFeatures: const [FontFeature.tabularFigures()],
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

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final items = await widget.api.getNotifications(
        limit: 300,
        packageName: widget.packageName,
        includeMuted: true,
      );
      if (!mounted) return;
      setState(() {
        _items = items;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  List<NotificationRecord> get _filtered {
    if (_search.trim().isEmpty) return _items;
    return _items
        .where((r) => matchesNotificationRecord(r, _search))
        .toList();
  }

  Future<void> _copyRecord(NotificationRecord record) async {
    await showNotificationCopySheet(context, record);
  }

  @override
  Widget build(BuildContext context) {
    final visible = _filtered;
    final ns = context.nsColors;
    final highlightTerms = extractHighlightTerms(_search);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final todayHidden =
        _items.where((r) => isSameCalendarDay(nowMs, r.capturedAt)).length;
    final starredHidden = _items.where((r) => r.isStarred).length;

    return DraggableScrollableSheet(
      initialChildSize: 0.78,
      minChildSize: 0.45,
      maxChildSize: 0.94,
      expand: false,
      builder: (ctx, scrollController) {
        return Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: ns.borderHighlight,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
              child: Row(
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
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: ns.inkPrimary,
                          ),
                        ),
                        Text(
                          '${_items.length} saved • Hidden from Feed',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: ns.inkSecondary,
                          ),
                        ),
                      ],
                    ),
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
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Row(
                children: [
                  _StatBox(
                    label: 'Total',
                    value: '${_items.length}',
                    fill: ns.surfaceInput,
                  ),
                  const SizedBox(width: 8),
                  _StatBox(
                    label: 'Today',
                    value: '$todayHidden',
                    fill: ns.surfaceInput,
                  ),
                  const SizedBox(width: 8),
                  _StatBox(
                    label: 'Starred',
                    value: '$starredHidden',
                    fill: ns.surfaceInput,
                    trailingIcon: Icon(
                      Icons.star_rounded,
                      size: 14,
                      color: ns.amberInk,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Container(
                height: 42,
                decoration: BoxDecoration(
                  color: ns.surfaceInput,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: ns.borderHairline),
                ),
                alignment: Alignment.center,
                child: TextField(
                  onChanged: (v) => setState(() => _search = v),
                  style: TextStyle(fontSize: 14, color: ns.inkPrimary),
                  decoration: InputDecoration(
                    hintText: 'Search in ${widget.appName}...',
                    hintStyle: TextStyle(color: ns.inkTertiary, fontSize: 14),
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      size: 19,
                      color: ns.inkSecondary,
                    ),
                    isDense: true,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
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
                              highlightTerms: highlightTerms,
                              onTap: () => widget.onOpenDetail(record),
                              onToggleStar: () async {
                                await widget.api
                                    .setStarred(record.id, !record.isStarred);
                                await _load();
                                await widget.onChanged();
                              },
                              onLongPress: () => _copyRecord(record),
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
