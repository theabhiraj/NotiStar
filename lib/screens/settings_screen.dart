import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/notification_models.dart';
import '../services/notistar_bridge.dart';
import '../utils/formatters.dart';
import '../utils/search_matcher.dart';
import '../widgets/app_icon_avatar.dart';
import '../widgets/notification_tile.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.api,
    required this.initialSettings,
    required this.initialStatus,
    required this.initialStats,
    required this.onOpenDetail,
    required this.onChanged,
  });

  final NotistarApi api;
  final CaptureSettings initialSettings;
  final ServiceStatus initialStatus;
  final ArchiveStats initialStats;
  final ValueChanged<NotificationRecord> onOpenDetail;
  final Future<void> Function() onChanged;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late CaptureSettings _settings;
  late ServiceStatus _status;
  late ArchiveStats _stats;

  @override
  void initState() {
    super.initState();
    _settings = widget.initialSettings;
    _status = widget.initialStatus;
    _stats = widget.initialStats;
    _reload();
  }

  Future<void> _reload() async {
    final results = await Future.wait([
      widget.api.getSettings(),
      widget.api.getStatus(),
      widget.api.getStats(),
    ]);
    if (!mounted) return;
    setState(() {
      _settings = results[0] as CaptureSettings;
      _status = results[1] as ServiceStatus;
      _stats = results[2] as ArchiveStats;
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
    final mutedSummaries = await widget.api.getAppSummaries(onlyMuted: true);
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
                      'Tap an app to view its hidden notifications or unmute to restore it to Feed.',
                      style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                            color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                          ),
                    ),
                    const SizedBox(height: 12),
                    if (muted.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 24),
                        child: Center(
                          child: Text('All apps are currently being archived.'),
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
        onOpenDetail: widget.onOpenDetail,
        onUnmute: () => _togglePackageIgnored(packageName, appName),
        onChanged: () async {
          await Future.wait([_reload(), widget.onChanged()]);
        },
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final cardColor = cs.surface;
    final statTileFill = cs.surfaceContainerHighest;

    Widget buildCard({
      required EdgeInsetsGeometry padding,
      required Widget child,
    }) {
      return Container(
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
          color: cardColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(
              color: cs.outlineVariant.withValues(alpha: isDark ? 0.85 : 0.9),
              width: 0.85,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(padding: padding, child: child),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Settings',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 32),
        children: [
          buildCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _CardSectionHeader(
                  icon: Icons.bar_chart_rounded,
                  title: 'Local Archive Stats',
                  color: cs.primary,
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    _StatBox(
                      label: 'Total',
                      value: '${_stats.totalCount}',
                      fill: statTileFill,
                    ),
                    const SizedBox(width: 8),
                    _StatBox(
                      label: 'Today',
                      value: '${_stats.todayCount}',
                      fill: statTileFill,
                    ),
                    const SizedBox(width: 8),
                    _StatBox(
                      label: 'Starred',
                      value: '${_stats.starredCount}',
                      fill: statTileFill,
                    ),
                    const SizedBox(width: 8),
                    _StatBox(
                      label: 'DB Size',
                      value: formatBytes(_stats.dbSizeBytes),
                      fill: statTileFill,
                    ),
                  ],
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
                    icon: Icons.settings_rounded,
                    title: 'Background & Capture',
                    color: cs.primary,
                  ),
                ),
                const SizedBox(height: 4),
                SwitchListTile(
                  title: const Text('Capture incoming notifications'),
                  subtitle: const Text('Master switch for background archiving'),
                  value: _settings.captureEnabled,
                  onChanged: (val) async {
                    final updated =
                        await widget.api.updateSettings(captureEnabled: val);
                    if (mounted) setState(() => _settings = updated);
                    await widget.onChanged();
                  },
                ),
                const Divider(height: 1, indent: 16, endIndent: 16),
                SwitchListTile(
                  title: const Text('Keep-alive foreground service'),
                  subtitle: Text(
                    _status.keepAliveRunning
                        ? 'Running silent notification so OEMs do not kill NotiStar'
                        : 'Shows a silent persistent notification so OEMs do not kill NotiStar',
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
                    await widget.onChanged();
                  },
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
                    icon: Icons.grid_view_rounded,
                    title: 'Apps & Local Backup',
                    color: cs.primary,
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
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: _openMutedAppsSheet,
                ),
                const Divider(height: 1, indent: 16, endIndent: 16),
                ListTile(
                  title: const Text('Export local JSON backup'),
                  subtitle: const Text(
                    'Save all archived notifications to device storage',
                  ),
                  trailing: const Icon(Icons.download_rounded),
                  onTap: _handleExportJson,
                ),
                const Divider(height: 1, indent: 16, endIndent: 16),
                ListTile(
                  title: const Text('Restore from JSON backup'),
                  subtitle: const Text(
                    'Import notifications without creating duplicates',
                  ),
                  trailing: const Icon(Icons.upload_rounded),
                  onTap: _handleImportJson,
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
                  icon: Icons.info_rounded,
                  title: 'About',
                  color: cs.primary,
                ),
                const SizedBox(height: 10),
                Text(
                  'NotiStar v1.0.0',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '100% offline, private on-device archive.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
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
        Icon(icon, size: 19, color: color),
        const SizedBox(width: 8),
        Text(
          title,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
        ),
      ],
    );
  }
}

class _StatBox extends StatelessWidget {
  const _StatBox({
    required this.label,
    required this.value,
    required this.fill,
  });

  final String label;
  final String value;
  final Color fill;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 11),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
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
      includeMuted: true,
    );
    if (!mounted) return;
    setState(() {
      _items = items;
      _loading = false;
    });
  }

  List<NotificationRecord> get _filtered {
    if (_search.trim().isEmpty) return _items;
    return _items
        .where((r) => matchesNotificationRecord(r, _search))
        .toList();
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

  @override
  Widget build(BuildContext context) {
    final visible = _filtered;
    final cs = Theme.of(context).colorScheme;
    final highlightTerms = extractHighlightTerms(_search);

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
                          style: Theme.of(ctx)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          '${_items.length} saved • Hidden from Feed',
                          style: Theme.of(ctx).textTheme.bodySmall,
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
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                onChanged: (v) => setState(() => _search = v),
                decoration: InputDecoration(
                  hintText: 'Search in ${widget.appName}...',
                  prefixIcon: const Icon(Icons.search_rounded),
                  isDense: true,
                  filled: true,
                  fillColor: cs.surfaceContainerHighest,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(18),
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
