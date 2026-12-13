import 'package:flutter/material.dart';

import '../models/notification_models.dart';
import '../services/notistar_bridge.dart';
import '../theme/notistar_theme.dart';
import '../utils/formatters.dart';
import '../widgets/app_icon_avatar.dart';
import '../widgets/date_filter_sheet.dart';

class ScreenTimeDataScreen extends StatefulWidget {
  const ScreenTimeDataScreen({
    super.key,
    required this.api,
    required this.onChanged,
  });

  final NotistarApi api;
  final Future<void> Function() onChanged;

  @override
  State<ScreenTimeDataScreen> createState() => _ScreenTimeDataScreenState();
}

enum _ScreenDateScope { all, today, older7d, older30d, custom }

class _ScreenTimeDataScreenState extends State<ScreenTimeDataScreen> {
  static const _tabular = [FontFeature.tabularFigures()];

  ScreenTimeStorageBreakdown _breakdown = ScreenTimeStorageBreakdown.empty;
  ScreenTimeDeletePreview _preview = ScreenTimeDeletePreview.empty;
  bool _loading = true;
  bool _busy = false;

  final Set<String> _selectedPackages = <String>{};
  _ScreenDateScope _dateScope = _ScreenDateScope.all;
  DateTimeRange? _customRange;

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  (int?, int?, int?) _resolveDateArgs() {
    switch (_dateScope) {
      case _ScreenDateScope.all:
        return (null, null, null);
      case _ScreenDateScope.today:
        final now = DateTime.now();
        final start =
            DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;
        return (start, now.millisecondsSinceEpoch, null);
      case _ScreenDateScope.older7d:
        return (null, null, 7);
      case _ScreenDateScope.older30d:
        return (null, null, 30);
      case _ScreenDateScope.custom:
        final range = _customRange;
        if (range == null) return (null, null, null);
        final start = DateTime(
          range.start.year,
          range.start.month,
          range.start.day,
        ).millisecondsSinceEpoch;
        final end = DateTime(
          range.end.year,
          range.end.month,
          range.end.day,
          23,
          59,
          59,
          999,
        ).millisecondsSinceEpoch;
        return (start, end, null);
    }
  }

  Future<void> _loadAll() async {
    try {
      final breakdown = await widget.api.getScreenTimeStorageBreakdown();
      final (fromMs, toMs, olderDays) = _resolveDateArgs();
      final preview = await widget.api.previewDeleteScreenTime(
        packageNames:
            _selectedPackages.isEmpty ? null : _selectedPackages.toList(),
        fromMs: fromMs,
        toMs: toMs,
        olderThanDays: olderDays,
      );
      if (!mounted) return;
      setState(() {
        _breakdown = breakdown;
        _preview = preview;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  Future<void> _refreshPreview() async {
    try {
      final (fromMs, toMs, olderDays) = _resolveDateArgs();
      final preview = await widget.api.previewDeleteScreenTime(
        packageNames:
            _selectedPackages.isEmpty ? null : _selectedPackages.toList(),
        fromMs: fromMs,
        toMs: toMs,
        olderThanDays: olderDays,
      );
      if (!mounted) return;
      setState(() => _preview = preview);
    } catch (_) {
    }
  }

  String _appScopeSummary() {
    if (_selectedPackages.isEmpty) return 'All apps';
    if (_selectedPackages.length == 1) {
      final pkg = _selectedPackages.first;
      for (final a in _breakdown.apps) {
        if (a.packageName == pkg) return a.appName;
      }
      return pkg;
    }
    return '${_selectedPackages.length} selected apps';
  }

  String _dateScopeSummary() {
    switch (_dateScope) {
      case _ScreenDateScope.all:
        return 'All dates';
      case _ScreenDateScope.today:
        return 'Today';
      case _ScreenDateScope.older7d:
        return 'Older than 7 days';
      case _ScreenDateScope.older30d:
        return 'Older than 30 days';
      case _ScreenDateScope.custom:
        final range = _customRange;
        if (range == null) return 'Custom dates';
        final s = formatDayHeader(range.start.millisecondsSinceEpoch);
        final e = formatDayHeader(range.end.millisecondsSinceEpoch);
        return s == e ? s : '$s – $e';
    }
  }

  Future<void> _openAppPickerSheet() async {
    final tempSelected = Set<String>.from(_selectedPackages);
    var search = '';
    final applied = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final ns = ctx.nsColors;
          final q = search.trim().toLowerCase();
          final filtered = q.isEmpty
              ? _breakdown.apps
              : _breakdown.apps
                  .where(
                    (a) =>
                        a.appName.toLowerCase().contains(q) ||
                        a.packageName.toLowerCase().contains(q),
                  )
                  .toList();
          return Material(
            color: ns.surfaceElevated,
            child: DraggableScrollableSheet(
              initialChildSize: 0.72,
              minChildSize: 0.45,
              maxChildSize: 0.92,
              expand: false,
              builder: (_, controller) => Column(
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: ns.borderHairline,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 12, 12, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Select apps (${tempSelected.length})',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: ns.inkPrimary,
                            ),
                          ),
                        ),
                        if (tempSelected.isNotEmpty)
                          TextButton(
                            onPressed: () =>
                                setSheetState(() => tempSelected.clear()),
                            child: const Text('Clear all'),
                          ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: TextField(
                      decoration: InputDecoration(
                        hintText: 'Filter apps...',
                        prefixIcon: const Icon(Icons.search_rounded, size: 20),
                        filled: true,
                        fillColor: ns.surfaceInput,
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: ns.borderHairline),
                        ),
                      ),
                      onChanged: (v) => setSheetState(() => search = v),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: filtered.isEmpty
                        ? Center(
                            child: Text(
                              'No screen time apps recorded',
                              style: TextStyle(color: ns.inkSecondary),
                            ),
                          )
                        : ListView.builder(
                            controller: controller,
                            itemCount: filtered.length,
                            itemBuilder: (_, index) {
                              final app = filtered[index];
                              final checked =
                                  tempSelected.contains(app.packageName);
                              return CheckboxListTile(
                                value: checked,
                                onChanged: (val) {
                                  setSheetState(() {
                                    if (val == true) {
                                      tempSelected.add(app.packageName);
                                    } else {
                                      tempSelected.remove(app.packageName);
                                    }
                                  });
                                },
                                secondary: AppIconAvatar(
                                  api: widget.api,
                                  packageName: app.packageName,
                                  appName: app.appName,
                                  size: 36,
                                ),
                                title: Text(
                                  app.appName,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                subtitle: Text(
                                  '${app.sessionCount} sessions • ${formatScreenTimeMs(app.durationMs)}',
                                  style: const TextStyle(
                                    fontFeatures: _tabular,
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: () => Navigator.of(ctx).pop(true),
                        child: Text(
                          tempSelected.isEmpty
                              ? 'Use all apps'
                              : 'Apply (${tempSelected.length} selected)',
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (applied == true && mounted) {
      setState(() {
        _selectedPackages
          ..clear()
          ..addAll(tempSelected);
      });
      await _refreshPreview();
    }
  }

  Future<void> _pickCustomDateRange() async {
    final picked = await showModalBottomSheet<DateFilterSelection>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => DateFilterSheet(
        initialPreset: _dateScope == _ScreenDateScope.custom ? 'custom' : 'any',
        initialRange: _customRange,
        oldestAt: _breakdown.earliestAt,
      ),
    );
    if (picked == null || !mounted) return;
    if (picked.timePreset == 'any') {
      setState(() {
        _customRange = null;
        _dateScope = _ScreenDateScope.all;
      });
    } else if (picked.timePreset == 'today') {
      setState(() {
        _customRange = null;
        _dateScope = _ScreenDateScope.today;
      });
    } else if (picked.timePreset == '7d' || picked.timePreset == '30d') {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final days = picked.timePreset == '7d' ? 6 : 29;
      setState(() {
        _dateScope = _ScreenDateScope.custom;
        _customRange = DateTimeRange(
          start: today.subtract(Duration(days: days)),
          end: today,
        );
      });
    } else if (picked.customRange != null) {
      setState(() {
        _customRange = picked.customRange;
        _dateScope = _ScreenDateScope.custom;
      });
    }
    await _refreshPreview();
  }

  Future<void> _executeDeleteMatching() async {
    if (_preview.sessionCount == 0 && _preview.unlockCount == 0) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete screen time data?'),
        content: Text(
          'This removes ${_preview.sessionCount} sessions'
          '${_preview.unlockCount > 0 ? ' and ${_preview.unlockCount} unlocks' : ''} '
          '(${_appScopeSummary()} • ${_dateScopeSummary()}). Deleted history will stay cleared.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: ctx.nsColors.redInk,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _busy = true);
    try {
      final (fromMs, toMs, olderDays) = _resolveDateArgs();
      await widget.api.deleteScreenTimeByFilter(
        packageNames:
            _selectedPackages.isEmpty ? null : _selectedPackages.toList(),
        fromMs: fromMs,
        toMs: toMs,
        olderThanDays: olderDays,
      );
      await _loadAll();
      await widget.onChanged();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Screen time data deleted')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _executeDeleteAll() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete all screen time data?'),
        content: const Text(
          'Removes all recorded app sessions, Home Screen visits, Lock Screen glances, and unlock timestamps. Archived notifications stay safe.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: ctx.nsColors.redInk,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete All'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _busy = true);
    try {
      await widget.api.deleteScreenTimeByFilter();
      setState(() {
        _selectedPackages.clear();
        _dateScope = _ScreenDateScope.all;
        _customRange = null;
      });
      await _loadAll();
      await widget.onChanged();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('All screen time history cleared')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ns = context.nsColors;
    final hasMatches = _preview.sessionCount > 0 || _preview.unlockCount > 0;
    final hasAnyData =
        _breakdown.sessionCount > 0 || _breakdown.unlockCount > 0;

    return Scaffold(
      backgroundColor: ns.canvasBg,
      appBar: AppBar(
        title: const Text(
          'Screen Time Data',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
              children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: ns.cardDecoration(radius: 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'RECORDED SCREEN TIME ARCHIVE',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.7,
                          color: ns.inkSecondary,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: _StatTile(
                              label: 'Sessions',
                              value: '${_breakdown.sessionCount}',
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _StatTile(
                              label: 'Unlocks',
                              value: '${_breakdown.unlockCount}',
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _StatTile(
                              label: 'Apps',
                              value: '${_breakdown.apps.length}',
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: ns.cardDecoration(radius: 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'DELETE BY APP OR DATE',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.7,
                          color: ns.inkSecondary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Material(
                        type: MaterialType.transparency,
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: CircleAvatar(
                            backgroundColor: ns.accentPrimarySoft,
                            child: Icon(
                              Icons.apps_rounded,
                              size: 18,
                              color: ns.accentPrimary,
                            ),
                          ),
                          title: const Text(
                            'Apps',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(_appScopeSummary()),
                          trailing: TextButton(
                            onPressed: _busy ? null : _openAppPickerSheet,
                            child: const Text('Pick apps...'),
                          ),
                          onTap: _busy ? null : _openAppPickerSheet,
                        ),
                      ),
                      Divider(height: 1, color: ns.borderHairline),
                      const SizedBox(height: 12),
                      Text(
                        'Date range',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: ns.inkPrimary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _ScopeChip(
                            label: 'All dates',
                            selected: _dateScope == _ScreenDateScope.all,
                            onTap: _busy
                                ? null
                                : () {
                                    setState(() {
                                      _dateScope = _ScreenDateScope.all;
                                      _customRange = null;
                                    });
                                    _refreshPreview();
                                  },
                          ),
                          _ScopeChip(
                            label: 'Today',
                            selected: _dateScope == _ScreenDateScope.today,
                            onTap: _busy
                                ? null
                                : () {
                                    setState(() {
                                      _dateScope = _ScreenDateScope.today;
                                    });
                                    _refreshPreview();
                                  },
                          ),
                          _ScopeChip(
                            label: 'Older than 7d',
                            selected: _dateScope == _ScreenDateScope.older7d,
                            onTap: _busy
                                ? null
                                : () {
                                    setState(() {
                                      _dateScope = _ScreenDateScope.older7d;
                                    });
                                    _refreshPreview();
                                  },
                          ),
                          _ScopeChip(
                            label: 'Older than 30d',
                            selected: _dateScope == _ScreenDateScope.older30d,
                            onTap: _busy
                                ? null
                                : () {
                                    setState(() {
                                      _dateScope = _ScreenDateScope.older30d;
                                    });
                                    _refreshPreview();
                                  },
                          ),
                          _ScopeChip(
                            label: _dateScope == _ScreenDateScope.custom &&
                                    _customRange != null
                                ? _dateScopeSummary()
                                : 'Custom dates',
                            selected: _dateScope == _ScreenDateScope.custom,
                            onTap: _busy ? null : _pickCustomDateRange,
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: ns.surfaceInput,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: ns.borderHairline),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Matching: ${_preview.sessionCount} sessions (${formatScreenTimeMs(_preview.totalDurationMs)})'
                                '${_selectedPackages.isEmpty ? ' • ${_preview.unlockCount} unlocks' : ''}',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: ns.inkPrimary,
                                  fontFeatures: _tabular,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: ns.redInk,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                          onPressed:
                              (_busy || !hasMatches) ? null : _executeDeleteMatching,
                          icon: const Icon(Icons.delete_outline_rounded),
                          label: Text(
                            'Delete ${_preview.sessionCount} matching sessions',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: ns.redInk,
                      backgroundColor: ns.surfaceCard,
                      side: BorderSide(color: ns.redBorder),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                    onPressed:
                        (_busy || !hasAnyData) ? null : _executeDeleteAll,
                    icon: const Icon(Icons.delete_forever_rounded, size: 18),
                    label: const Text(
                      'Delete All Screen Time',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final ns = context.nsColors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: ns.surfaceInput,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ns.borderHairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: ns.inkSecondary,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: ns.inkPrimary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _ScopeChip extends StatelessWidget {
  const _ScopeChip({
    required this.label,
    required this.selected,
    this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ns = context.nsColors;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: onTap == null ? null : (_) => onTap!(),
      backgroundColor: ns.surfaceInput,
      selectedColor: ns.accentPrimarySoft,
      labelStyle: TextStyle(
        fontSize: 12.5,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        color: selected ? ns.accentPrimary : ns.inkPrimary,
      ),
      side: BorderSide(
        color: selected ? ns.borderHighlight : ns.borderHairline,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      showCheckmark: false,
    );
  }
}
