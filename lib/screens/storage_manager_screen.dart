import 'package:flutter/material.dart';

import '../models/notification_models.dart';
import '../services/notistar_bridge.dart';
import '../theme/notistar_theme.dart';
import '../utils/formatters.dart';
import '../widgets/app_icon_avatar.dart';
import '../widgets/date_filter_sheet.dart';
import 'saved_images_screen.dart';

class StorageManagerScreen extends StatefulWidget {
  const StorageManagerScreen({
    super.key,
    required this.api,
    required this.onChanged,
  });

  final NotistarApi api;
  final Future<void> Function() onChanged;

  @override
  State<StorageManagerScreen> createState() => _StorageManagerScreenState();
}

enum _DateScope { all, older7d, older30d, older90d, custom }

class _StorageManagerScreenState extends State<StorageManagerScreen> {
  static const _tabular = [FontFeature.tabularFigures()];

  StorageBreakdown _breakdown = StorageBreakdown.empty;
  StorageDeletePreview _preview = StorageDeletePreview.empty;
  bool _loading = true;
  bool _busy = false;

  final Set<String> _selectedPackages = <String>{};
  _DateScope _dateScope = _DateScope.all;
  DateTimeRange? _customRange;
  bool _keepStarred = true;

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  (int?, int?, int?) _resolveDateArgs() {
    switch (_dateScope) {
      case _DateScope.all:
        return (null, null, null);
      case _DateScope.older7d:
        return (null, null, 7);
      case _DateScope.older30d:
        return (null, null, 30);
      case _DateScope.older90d:
        return (null, null, 90);
      case _DateScope.custom:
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
      final breakdown = await widget.api.getStorageBreakdown();
      final (fromMs, toMs, olderDays) = _resolveDateArgs();
      final preview = await widget.api.previewDeleteByFilter(
        packageNames:
            _selectedPackages.isEmpty ? null : _selectedPackages.toList(),
        fromMs: fromMs,
        toMs: toMs,
        olderThanDays: olderDays,
        includeStarred: !_keepStarred,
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
      final preview = await widget.api.previewDeleteByFilter(
        packageNames:
            _selectedPackages.isEmpty ? null : _selectedPackages.toList(),
        fromMs: fromMs,
        toMs: toMs,
        olderThanDays: olderDays,
        includeStarred: !_keepStarred,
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
      case _DateScope.all:
        return 'All dates';
      case _DateScope.older7d:
        return 'Older than 7 days';
      case _DateScope.older30d:
        return 'Older than 30 days';
      case _DateScope.older90d:
        return 'Older than 90 days';
      case _DateScope.custom:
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
                  .where((a) =>
                      a.appName.toLowerCase().contains(q) ||
                      a.packageName.toLowerCase().contains(q))
                  .toList();

          return SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                12,
                16,
                16 + MediaQuery.of(ctx).viewInsets.bottom,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(ctx).size.height * 0.78,
                ),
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
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Select Apps to Clean',
                            style: TextStyle(
                              fontSize: 16.5,
                              fontWeight: FontWeight.w700,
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
                    const SizedBox(height: 8),
                    TextField(
                      decoration: InputDecoration(
                        hintText: 'Search archived apps...',
                        prefixIcon: const Icon(Icons.search_rounded, size: 19),
                        isDense: true,
                        filled: true,
                        fillColor: ns.surfaceInput,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: ns.borderHairline),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: ns.borderHairline),
                        ),
                      ),
                      onChanged: (v) => setSheetState(() => search = v),
                    ),
                    const SizedBox(height: 8),
                    Flexible(
                      child: filtered.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(20),
                                child: Text(
                                  'No matching archived apps',
                                  style: TextStyle(color: ns.inkSecondary),
                                ),
                              ),
                            )
                          : ListView.builder(
                              shrinkWrap: true,
                              itemCount: filtered.length,
                              itemBuilder: (_, idx) {
                                final app = filtered[idx];
                                final checked =
                                    tempSelected.contains(app.packageName);
                                final imgText = app.imageCount > 0
                                    ? ' • ${app.imageCount} img'
                                    : '';
                                return CheckboxListTile(
                                  value: checked,
                                  secondary: AppIconAvatar(
                                    api: widget.api,
                                    packageName: app.packageName,
                                    appName: app.appName,
                                    size: 36,
                                  ),
                                  title: Text(
                                    app.appName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      color: ns.inkPrimary,
                                    ),
                                  ),
                                  subtitle: Text(
                                    '${app.totalCount} saved$imgText',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: ns.inkSecondary,
                                      fontFeatures: _tabular,
                                    ),
                                  ),
                                  onChanged: (val) {
                                    setSheetState(() {
                                      if (val == true) {
                                        tempSelected.add(app.packageName);
                                      } else {
                                        tempSelected.remove(app.packageName);
                                      }
                                    });
                                  },
                                );
                              },
                            ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: ns.accentPrimary,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                        onPressed: () => Navigator.of(ctx).pop(true),
                        child: Text(
                          tempSelected.isEmpty
                              ? 'Apply (All apps)'
                              : 'Apply (${tempSelected.length} selected)',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    if (applied != true || !mounted) return;
    setState(() {
      _selectedPackages
        ..clear()
        ..addAll(tempSelected);
    });
    await _refreshPreview();
  }

  Future<void> _openCustomDateSheet() async {
    int? oldestMs;
    for (final a in _breakdown.apps) {
      if (a.oldestAt > 0 && (oldestMs == null || a.oldestAt < oldestMs)) {
        oldestMs = a.oldestAt;
      }
    }
    final picked = await showModalBottomSheet<DateFilterSelection>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => DateFilterSheet(
        initialPreset: _dateScope == _DateScope.custom ? 'custom' : 'any',
        initialRange: _customRange,
        oldestAt: oldestMs,
      ),
    );
    if (picked == null || !mounted) return;
    if (picked.timePreset == 'any') {
      setState(() {
        _dateScope = _DateScope.all;
        _customRange = null;
      });
    } else if (picked.timePreset == 'today') {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      setState(() {
        _dateScope = _DateScope.custom;
        _customRange = DateTimeRange(start: today, end: today);
      });
    } else if (picked.timePreset == '7d' || picked.timePreset == '30d') {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final days = picked.timePreset == '7d' ? 6 : 29;
      setState(() {
        _dateScope = _DateScope.custom;
        _customRange = DateTimeRange(
          start: today.subtract(Duration(days: days)),
          end: today,
        );
      });
    } else if (picked.customRange != null) {
      setState(() {
        _dateScope = _DateScope.custom;
        _customRange = picked.customRange;
      });
    }
    await _refreshPreview();
  }

  Future<void> _confirmAndDeleteFiltered() async {
    if (_preview.count <= 0 || _busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirm Deletion'),
        content: Text(
          'Delete ${_preview.count} notifications (${_preview.imageCount} images)?\n\n'
          '• Apps: ${_appScopeSummary()}\n'
          '• Dates: ${_dateScopeSummary()}\n'
          '• Starred: ${_keepStarred ? "Protected (kept)" : "Will also be deleted"}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: ctx.nsColors.redInk,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      final (fromMs, toMs, olderDays) = _resolveDateArgs();
      final deleted = await widget.api.deleteByFilter(
        packageNames:
            _selectedPackages.isEmpty ? null : _selectedPackages.toList(),
        fromMs: fromMs,
        toMs: toMs,
        olderThanDays: olderDays,
        includeStarred: !_keepStarred,
      );
      await Future.wait([_loadAll(), widget.onChanged()]);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Deleted $deleted notifications')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmWipeAll() async {
    if (_breakdown.totalCount <= 0 || _busy) return;
    var keepStarredInWipe = true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Delete All Notifications'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Remove archived notifications across all apps and dates, along with their saved images.',
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Keep starred notifications'),
                value: keepStarredInWipe,
                onChanged: (v) => setDialogState(() => keepStarredInWipe = v),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: ctx.nsColors.redInk,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Delete All'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      final deleted = await widget.api.deleteByFilter(
        includeStarred: !keepStarredInWipe,
      );
      await Future.wait([_loadAll(), widget.onChanged()]);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Deleted $deleted notifications')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openSavedImagesManager() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => SavedImagesScreen(
          api: widget.api,
          onChanged: () async {
            await Future.wait([_loadAll(), widget.onChanged()]);
          },
        ),
      ),
    );
  }

  Future<void> _confirmClearImagesOnly() async {
    if (_breakdown.imageCount <= 0 || _busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear Saved Images'),
        content: Text(
          'Remove ${_breakdown.imageCount} cached images (${formatBytes(_breakdown.imageBytes)})?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: ctx.nsColors.redInk,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      final cleared = await widget.api.clearSavedImages();
      await Future.wait([_loadAll(), widget.onChanged()]);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Cleared $cleared images')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ns = context.nsColors;

    Widget buildCard({required Widget child}) {
      return Container(
        decoration: ns.cardDecoration(radius: 20),
        child: Padding(padding: const EdgeInsets.all(16), child: child),
      );
    }

    return Scaffold(
      backgroundColor: ns.canvasBg,
      appBar: AppBar(
        title: Text(
          'Storage & Cleanup',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 20,
            letterSpacing: -0.3,
            color: ns.inkPrimary,
          ),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _loadAll,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 36),
                children: [
                  buildCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.storage_rounded,
                                size: 15, color: ns.accentPrimary),
                            const SizedBox(width: 7),
                            Text(
                              'STORAGE',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.8,
                                color: ns.inkSecondary,
                              ),
                            ),
                            const Spacer(),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: ns.accentPrimarySoft,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                formatBytes(_breakdown.totalSizeBytes),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: ns.accentPrimary,
                                  fontFeatures: _tabular,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: _StorageMiniStat(
                                label: 'Database',
                                value: formatBytes(_breakdown.dbFileBytes),
                                sub: '${_breakdown.totalCount} records',
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _StorageMiniStat(
                                label: 'Saved Images',
                                value: formatBytes(_breakdown.imageBytes),
                                sub: '${_breakdown.imageCount} files',
                                onTap: _busy ? null : _openSavedImagesManager,
                              ),
                            ),
                          ],
                        ),
                        if (_breakdown.imageCount > 0) ...[
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: _StoragePillButton(
                                  icon: Icons.photo_library_outlined,
                                  label: 'Manage images',
                                  onTap: _busy ? null : _openSavedImagesManager,
                                ),
                              ),
                              const SizedBox(width: 8),
                              _StoragePillButton(
                                icon: Icons.delete_outline_rounded,
                                label: 'Clear',
                                isDestructive: true,
                                onTap: _busy ? null : _confirmClearImagesOnly,
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  buildCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.cleaning_services_rounded,
                                size: 15, color: ns.redInk),
                            const SizedBox(width: 7),
                            Text(
                              'CLEANUP',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.8,
                                color: ns.inkSecondary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'App',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: ns.inkPrimary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            _TactileFilterPill(
                              label: 'All apps',
                              selected: _selectedPackages.isEmpty,
                              onTap: () {
                                setState(() => _selectedPackages.clear());
                                _refreshPreview();
                              },
                            ),
                            _TactileFilterPill(
                              icon: Icons.apps_rounded,
                              label: _selectedPackages.isEmpty
                                  ? 'Pick apps...'
                                  : _appScopeSummary(),
                              selected: _selectedPackages.isNotEmpty,
                              onTap: _openAppPickerSheet,
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'Date',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: ns.inkPrimary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final opt in const [
                              (scope: _DateScope.all, label: 'All dates'),
                              (
                                scope: _DateScope.older7d,
                                label: 'Older than 7d'
                              ),
                              (
                                scope: _DateScope.older30d,
                                label: 'Older than 30d'
                              ),
                              (
                                scope: _DateScope.older90d,
                                label: 'Older than 90d'
                              ),
                            ])
                              _TactileFilterPill(
                                label: opt.label,
                                selected: _dateScope == opt.scope,
                                onTap: () {
                                  setState(() {
                                    _dateScope = opt.scope;
                                    _customRange = null;
                                  });
                                  _refreshPreview();
                                },
                              ),
                            _TactileFilterPill(
                              icon: Icons.calendar_month_rounded,
                              label: _dateScope == _DateScope.custom
                                  ? _dateScopeSummary()
                                  : 'Custom',
                              selected: _dateScope == _DateScope.custom,
                              onTap: _openCustomDateSheet,
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Material(
                          type: MaterialType.transparency,
                          child: SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              'Keep starred',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: ns.inkPrimary,
                              ),
                            ),
                            value: _keepStarred,
                            onChanged: (v) {
                              setState(() => _keepStarred = v);
                              _refreshPreview();
                            },
                          ),
                        ),
                        const SizedBox(height: 6),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: ns.surfaceInput,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: ns.borderHairline),
                          ),
                          child: Text(
                            'Matching: ${_preview.count} notifications (${_preview.imageCount} images)',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: ns.inkPrimary,
                              fontFeatures: _tabular,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          height: 46,
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: ns.redInk,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                            onPressed: _busy || _preview.count <= 0
                                ? null
                                : _confirmAndDeleteFiltered,
                            icon: const Icon(Icons.delete_outline_rounded,
                                size: 18),
                            label: Text(
                              _preview.count <= 0
                                  ? 'Delete matching'
                                  : 'Delete ${_preview.count} matching',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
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
                      onPressed: _busy || _breakdown.totalCount <= 0
                          ? null
                          : _confirmWipeAll,
                      icon: const Icon(Icons.delete_sweep_rounded, size: 18),
                      label: const Text(
                        'Delete All Notifications',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class _StoragePillButton extends StatelessWidget {
  const _StoragePillButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.isDestructive = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool isDestructive;

  @override
  Widget build(BuildContext context) {
    final ns = context.nsColors;
    final fg = isDestructive ? ns.redInk : ns.inkPrimary;
    final bg = isDestructive ? ns.redBg : ns.surfaceInput;
    final border = isDestructive ? ns.redBorder : ns.borderHairline;

    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(999),
        side: BorderSide(color: border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: fg),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TactileFilterPill extends StatelessWidget {
  const _TactileFilterPill({
    this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData? icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ns = context.nsColors;
    return Material(
      color: selected ? ns.accentPrimarySoft : ns.surfaceInput,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(999),
        side: BorderSide(
          color: selected ? ns.borderHighlight : ns.borderHairline,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 15,
                  color: selected ? ns.accentPrimary : ns.inkSecondary,
                ),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? ns.accentPrimary : ns.inkPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StorageMiniStat extends StatelessWidget {
  const _StorageMiniStat({
    required this.label,
    required this.value,
    required this.sub,
    this.onTap,
  });

  final String label;
  final String value;
  final String sub;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ns = context.nsColors;
    return Material(
      color: ns.surfaceInput,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: ns.borderHairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: ns.inkSecondary,
                      ),
                    ),
                  ),
                  if (onTap != null)
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 15,
                      color: ns.inkTertiary,
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                value,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: ns.inkPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Text(
                sub,
                style: TextStyle(
                  fontSize: 11,
                  color: ns.inkTertiary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
