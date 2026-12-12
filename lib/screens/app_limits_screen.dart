import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/notification_models.dart';
import '../services/notistar_bridge.dart';
import '../theme/notistar_theme.dart';
import '../utils/formatters.dart';
import '../widgets/app_icon_avatar.dart';

class AppLimitsScreen extends StatefulWidget {
  const AppLimitsScreen({
    super.key,
    required this.api,
    required this.initialReport,
    required this.onChanged,
  });

  final NotistarApi api;
  final ScreenTimeReport initialReport;
  final Future<void> Function() onChanged;

  @override
  State<AppLimitsScreen> createState() => _AppLimitsScreenState();
}

class _AppLimitsScreenState extends State<AppLimitsScreen>
    with WidgetsBindingObserver {
  static const _tabular = [FontFeature.tabularFigures()];

  late ScreenTimeReport _report;
  List<ScreenTimeAppUsage> _allApps = [];
  bool _loadingApps = true;
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();
  StreamSubscription<Map<dynamic, dynamic>>? _eventSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _report = widget.initialReport;
    _eventSub = widget.api.events.listen((event) {
      if (event['type'] == 'permissions_refresh' ||
          event['type'] == 'screen_time_refresh') {
        _reloadAll();
      }
    });
    _reloadAll();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _eventSub?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _reloadAll();
    }
  }

  Future<void> _reloadAll() async {
    try {
      final results = await Future.wait([
        widget.api.getScreenTimeReport(dayOffset: 0),
        widget.api.getInstalledApps(),
      ]);
      if (!mounted) return;
      final report = results[0] as ScreenTimeReport;
      final installed = results[1] as List<ScreenTimeAppUsage>;

      // Merge installed apps with report apps in case a backend mock returns empty installed list.
      final byPkg = <String, ScreenTimeAppUsage>{};
      for (final a in installed) {
        byPkg[a.packageName] = a;
      }
      for (final a in report.apps) {
        final prev = byPkg[a.packageName];
        if (prev == null) {
          byPkg[a.packageName] = a;
        } else {
          byPkg[a.packageName] = ScreenTimeAppUsage(
            packageName: a.packageName,
            appName: prev.appName.isNotEmpty ? prev.appName : a.appName,
            durationMs: math.max(a.durationMs, prev.durationMs),
            launchCount: math.max(a.launchCount, prev.launchCount),
            longestSessionMs: math.max(a.longestSessionMs, prev.longestSessionMs),
            notificationCount: math.max(a.notificationCount, prev.notificationCount),
            goalMinutes: a.goalMinutes > 0 ? a.goalMinutes : prev.goalMinutes,
            strictLimitMode: a.strictLimitMode || prev.strictLimitMode,
          );
        }
      }

      final merged = byPkg.values.toList()
        ..sort((a, b) {
          final aLimited = a.goalMinutes > 0 ? 1 : 0;
          final bLimited = b.goalMinutes > 0 ? 1 : 0;
          if (aLimited != bLimited) return bLimited.compareTo(aLimited);
          final durCmp = b.durationMs.compareTo(a.durationMs);
          if (durCmp != 0) return durCmp;
          return a.appName.toLowerCase().compareTo(b.appName.toLowerCase());
        });

      setState(() {
        _report = report;
        _allApps = merged;
        _loadingApps = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _allApps = List<ScreenTimeAppUsage>.of(_report.apps);
        _loadingApps = false;
      });
    }
  }

  String _formatLimitDuration(int minutes) {
    if (minutes <= 0) return 'No limit';
    return formatScreenTimeMs(minutes * 60000);
  }

  Future<void> _saveDailyGoal(int minutes) async {
    await widget.api.setScreenTimeGoal(goalMinutes: minutes.clamp(0, 1440));
    await Future.wait([_reloadAll(), widget.onChanged()]);
  }

  Future<void> _saveAppLimit(String packageName, int minutes) async {
    await widget.api.setScreenTimeGoal(
      packageName: packageName,
      goalMinutes: minutes.clamp(0, 1440),
    );
    await Future.wait([_reloadAll(), widget.onChanged()]);
  }

  Future<void> _toggleStrictMode(bool strict) async {
    await widget.api.setStrictLimitMode(strict);
    await Future.wait([_reloadAll(), widget.onChanged()]);
  }

  void _openAppLimitPicker(ScreenTimeAppUsage app) {
    const presets = [
      (label: 'Off', minutes: 0),
      (label: '5m', minutes: 5),
      (label: '10m', minutes: 10),
      (label: '15m', minutes: 15),
      (label: '30m', minutes: 30),
      (label: '45m', minutes: 45),
      (label: '1h', minutes: 60),
      (label: '1h 30m', minutes: 90),
      (label: '2h', minutes: 120),
      (label: '3h', minutes: 180),
    ];

    var pendingMinutes = app.goalMinutes;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final ns = ctx.nsColors;
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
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
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      AppIconAvatar(
                        api: widget.api,
                        packageName: app.packageName,
                        appName: app.appName,
                        size: 42,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              app.appName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: ns.inkPrimary,
                              ),
                            ),
                            Text(
                              app.durationMs > 0
                                  ? 'Used ${formatScreenTimeMs(app.durationMs)} today'
                                  : 'No usage recorded yet today',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: ns.inkSecondary,
                                fontFeatures: _tabular,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: ns.surfaceInput,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: ns.borderHairline),
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: 'Decrease by 5m',
                          onPressed: pendingMinutes >= 5
                              ? () => setSheetState(
                                    () => pendingMinutes =
                                        (pendingMinutes - 5).clamp(0, 1440),
                                  )
                              : null,
                          icon: const Icon(Icons.remove_circle_outline_rounded),
                        ),
                        Expanded(
                          child: Column(
                            children: [
                              Text(
                                pendingMinutes <= 0
                                    ? 'No Limit'
                                    : _formatLimitDuration(pendingMinutes),
                                style: TextStyle(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w800,
                                  color: pendingMinutes > 0
                                      ? ns.accentPrimary
                                      : ns.inkPrimary,
                                  fontFeatures: _tabular,
                                ),
                              ),
                              Text(
                                'Daily allowance',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: ns.inkSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Increase by 5m',
                          onPressed: pendingMinutes < 1440
                              ? () => setSheetState(
                                    () => pendingMinutes =
                                        (pendingMinutes + 5).clamp(0, 1440),
                                  )
                              : null,
                          icon: const Icon(Icons.add_circle_outline_rounded),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final p in presets)
                        ChoiceChip(
                          label: Text(p.label),
                          selected: pendingMinutes == p.minutes,
                          labelStyle: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: pendingMinutes == p.minutes
                                ? Colors.white
                                : ns.inkPrimary,
                          ),
                          onSelected: (_) =>
                              setSheetState(() => pendingMinutes = p.minutes),
                        ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Container(
                    height: 48,
                    decoration: BoxDecoration(
                      gradient: ns.primaryCtaGradient,
                      borderRadius: BorderRadius.circular(999),
                      boxShadow: [
                        BoxShadow(
                          color: ns.accentGlow,
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Material(
                      color: Colors.transparent,
                      borderRadius: BorderRadius.circular(999),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: () async {
                          Navigator.of(ctx).pop();
                          await _saveAppLimit(app.packageName, pendingMinutes);
                        },
                        child: Center(
                          child: Text(
                            pendingMinutes <= 0
                                ? 'Remove Limit'
                                : 'Save Limit (${_formatLimitDuration(pendingMinutes)})',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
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
  }

  @override
  Widget build(BuildContext context) {
    final ns = context.nsColors;
    final goalMinutes = _report.dailyGoalMinutes;
    final goalMs = goalMinutes * 60000;
    final hasGoal = goalMinutes > 0;
    final overGoal = hasGoal && _report.totalScreenTimeMs > goalMs;
    final goalFraction =
        hasGoal ? (_report.totalScreenTimeMs / goalMs).clamp(0.0, 1.0) : 0.0;

    final limitedApps = _allApps.where((a) => a.goalMinutes > 0).toList();
    final q = _searchQuery.trim().toLowerCase();
    final filteredApps = q.isEmpty
        ? _allApps
        : _allApps
            .where((a) =>
                a.appName.toLowerCase().contains(q) ||
                a.packageName.toLowerCase().contains(q))
            .toList();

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
          'Goals & App Limits',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 20,
            letterSpacing: -0.3,
            color: ns.inkPrimary,
          ),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: _reloadAll,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 36),
          children: [
            // Card 1: Daily Screen Time Goal
            buildCard(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.flag_outlined,
                        size: 16,
                        color: ns.accentPrimary,
                      ),
                      const SizedBox(width: 7),
                      Text(
                        'DAILY SCREEN TIME GOAL',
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
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: hasGoal ? ns.accentPrimarySoft : ns.surfaceInput,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          _formatLimitDuration(goalMinutes),
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: hasGoal ? ns.accentPrimary : ns.inkSecondary,
                            fontFeatures: _tabular,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (hasGoal) ...[
                    const SizedBox(height: 12),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(5),
                      child: LinearProgressIndicator(
                        value: goalFraction,
                        minHeight: 7,
                        backgroundColor: ns.surfaceInput,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          overGoal ? ns.redInk : ns.accentPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      overGoal
                          ? 'Used ${formatScreenTimeMs(_report.totalScreenTimeMs)} today (+${formatScreenTimeMs(_report.totalScreenTimeMs - goalMs)} over goal)'
                          : 'Used ${formatScreenTimeMs(_report.totalScreenTimeMs)} today • ${formatScreenTimeMs(goalMs - _report.totalScreenTimeMs)} remaining',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: overGoal ? ns.redInk : ns.inkSecondary,
                        fontFeatures: _tabular,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final p in const [
                        (label: 'Off', min: 0),
                        (label: '1h', min: 60),
                        (label: '2h', min: 120),
                        (label: '3h', min: 180),
                        (label: '4h', min: 240),
                        (label: '5h', min: 300),
                        (label: '6h', min: 360),
                      ])
                        ChoiceChip(
                          label: Text(p.label),
                          selected: goalMinutes == p.min,
                          labelStyle: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: goalMinutes == p.min
                                ? Colors.white
                                : ns.inkPrimary,
                          ),
                          onSelected: (_) => _saveDailyGoal(p.min),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: ns.surfaceInput,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: ns.borderHairline),
                    ),
                    child: Row(
                      children: [
                        TextButton(
                          onPressed: goalMinutes >= 15
                              ? () => _saveDailyGoal(goalMinutes - 15)
                              : null,
                          child: const Text('-15m'),
                        ),
                        Expanded(
                          child: Text(
                            hasGoal
                                ? 'Custom: ${_formatLimitDuration(goalMinutes)}'
                                : 'Custom goal: Off',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: ns.inkPrimary,
                              fontFeatures: _tabular,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: goalMinutes < 1440
                              ? () => _saveDailyGoal(goalMinutes + 15)
                              : null,
                          child: const Text('+15m'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Card 2: App Guard Protection & Strict Lock
            buildCard(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Builder(
                    builder: (_) {
                      final guardFullyReady =
                          _report.appBlockerEnabled && _report.usageAccessGranted;
                      final badgeText = guardFullyReady
                          ? 'Active'
                          : (!_report.usageAccessGranted &&
                                  _report.appBlockerEnabled
                              ? 'Usage access needed'
                              : 'Setup needed');
                      return Row(
                        children: [
                          Icon(
                            guardFullyReady
                                ? Icons.verified_user_rounded
                                : Icons.shield_outlined,
                            size: 16,
                            color: guardFullyReady ? ns.greenInk : ns.amberInk,
                          ),
                          const SizedBox(width: 7),
                          Text(
                            'APP GUARD ENFORCEMENT',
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
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: guardFullyReady ? ns.greenBg : ns.amberBg,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: guardFullyReady
                                    ? ns.greenBorder
                                    : ns.amberBorder,
                              ),
                            ),
                            child: Text(
                              badgeText,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: guardFullyReady
                                    ? ns.greenInk
                                    : ns.amberInk,
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                  Text(
                    !_report.appBlockerEnabled
                        ? 'Enable NotiStar Accessibility Service so app limits block apps automatically when reached.'
                        : (!_report.usageAccessGranted
                            ? 'Grant Usage Data Access so App Guard can track foreground time and enforce your app limits.'
                            : 'Automatically pauses limited apps when they exceed their daily budget.'),
                    style: TextStyle(
                      fontSize: 12.5,
                      color: ns.inkSecondary,
                      height: 1.4,
                    ),
                  ),
                  if (!_report.usageAccessGranted) ...[
                    const SizedBox(height: 12),
                    Container(
                      height: 42,
                      decoration: BoxDecoration(
                        color: ns.surfaceInput,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: ns.borderHighlight),
                      ),
                      child: Material(
                        color: Colors.transparent,
                        borderRadius: BorderRadius.circular(999),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: () => widget.api.openUsageAccessSettings(),
                          child: Center(
                            child: Text(
                              'Grant Usage Data Access',
                              style: TextStyle(
                                color: ns.accentPrimary,
                                fontWeight: FontWeight.w700,
                                fontSize: 13.5,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (!_report.appBlockerEnabled) ...[
                    const SizedBox(height: 10),
                    Container(
                      height: 44,
                      decoration: BoxDecoration(
                        gradient: ns.primaryCtaGradient,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Material(
                        color: Colors.transparent,
                        borderRadius: BorderRadius.circular(999),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: () => widget.api.openAccessibilitySettings(),
                          child: const Center(
                            child: Text(
                              'Enable App Guard (Accessibility)',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 13.5,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (_report.appBlockerEnabled) ...[
                    const SizedBox(height: 8),
                    Divider(height: 1, color: ns.borderHairline),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        'Strict lock (hide 5m snooze)',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: ns.inkPrimary,
                        ),
                      ),
                      subtitle: Text(
                        'Remove "Allow 5 more minutes" when an app is paused',
                        style: TextStyle(
                          fontSize: 12,
                          color: ns.inkSecondary,
                        ),
                      ),
                      value: _report.strictLimitMode,
                      onChanged: _toggleStrictMode,
                    ),
                  ],
                ],
              ),
            ),

            // Section 3: Active App Limits
            if (limitedApps.isNotEmpty) ...[
              const SizedBox(height: 18),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Text(
                  'ACTIVE APP LIMITS • ${limitedApps.length}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                    color: ns.inkSecondary,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              for (final app in limitedApps)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: buildCard(
                    padding: EdgeInsets.zero,
                    child: InkWell(
                      onTap: () => _openAppLimitPicker(app),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                        child: Row(
                          children: [
                            AppIconAvatar(
                              api: widget.api,
                              packageName: app.packageName,
                              appName: app.appName,
                              size: 40,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    app.appName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w700,
                                      color: ns.inkPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${app.durationMs > 0 ? formatScreenTimeMs(app.durationMs) : "0m"} used / ${_formatLimitDuration(app.goalMinutes)} limit',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: ns.inkSecondary,
                                      fontFeatures: _tabular,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            TextButton(
                              onPressed: () =>
                                  _saveAppLimit(app.packageName, 0),
                              child: const Text('Remove'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],

            // Section 4: Set Limit for Any App
            const SizedBox(height: 18),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Text(
                'ALL APPS • ${filteredApps.length}',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8,
                  color: ns.inkSecondary,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Container(
              height: 46,
              decoration: BoxDecoration(
                color: ns.surfaceInput,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: ns.borderHairline),
              ),
              alignment: Alignment.center,
              child: TextField(
                controller: _searchController,
                style: TextStyle(color: ns.inkPrimary, fontSize: 14),
                onChanged: (v) => setState(() => _searchQuery = v),
                decoration: InputDecoration(
                  hintText: 'Search apps to limit...',
                  hintStyle: TextStyle(color: ns.inkTertiary, fontSize: 14),
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    size: 20,
                    color: _searchQuery.isNotEmpty
                        ? ns.accentPrimary
                        : ns.inkSecondary,
                  ),
                  suffixIcon: _searchQuery.isNotEmpty
                      ? IconButton(
                          tooltip: 'Clear search',
                          icon: Icon(
                            Icons.close_rounded,
                            size: 19,
                            color: ns.inkSecondary,
                          ),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _searchQuery = '');
                          },
                        )
                      : null,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 11,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            if (_loadingApps)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (filteredApps.isEmpty)
              buildCard(
                padding: const EdgeInsets.all(24),
                child: Center(
                  child: Text(
                    'No matching apps found.',
                    style: TextStyle(color: ns.inkSecondary),
                  ),
                ),
              )
            else
              for (final app in filteredApps)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: buildCard(
                    padding: EdgeInsets.zero,
                    child: InkWell(
                      onTap: () => _openAppLimitPicker(app),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                        child: Row(
                          children: [
                            AppIconAvatar(
                              api: widget.api,
                              packageName: app.packageName,
                              appName: app.appName,
                              size: 38,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    app.appName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w700,
                                      color: ns.inkPrimary,
                                    ),
                                  ),
                                  Text(
                                    app.durationMs > 0
                                        ? '${formatScreenTimeMs(app.durationMs)} today'
                                        : '0m today',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: ns.inkSecondary,
                                      fontFeatures: _tabular,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: app.goalMinutes > 0
                                    ? ns.accentPrimarySoft
                                    : ns.surfaceInput,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: app.goalMinutes > 0
                                      ? ns.borderHighlight
                                      : ns.borderHairline,
                                ),
                              ),
                              child: Text(
                                app.goalMinutes > 0
                                    ? _formatLimitDuration(app.goalMinutes)
                                    : 'Set limit',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: app.goalMinutes > 0
                                      ? ns.accentPrimary
                                      : ns.inkSecondary,
                                  fontFeatures: _tabular,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
