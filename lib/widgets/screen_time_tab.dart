import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/notification_models.dart';
import '../screens/app_limits_screen.dart';
import '../services/notistar_bridge.dart';
import '../theme/notistar_theme.dart';
import '../utils/formatters.dart';
import 'app_icon_avatar.dart';

enum _AppUsageSort { time, opens, alerts }

class ScreenTimeTab extends StatefulWidget {
  const ScreenTimeTab({
    super.key,
    required this.api,
    required this.report,
    required this.loading,
    required this.selectedDayOffset,
    required this.onSelectDayOffset,
    required this.onSelectDateMs,
    required this.onRefresh,
    required this.onRequestUsageAccess,
    required this.onFilterAppInFeed,
    this.onOpenNotificationDetail,
  });

  final NotistarApi api;
  final ScreenTimeReport report;
  final bool loading;
  final int selectedDayOffset;
  final ValueChanged<int> onSelectDayOffset;
  final ValueChanged<int> onSelectDateMs;
  final Future<void> Function() onRefresh;
  final VoidCallback onRequestUsageAccess;
  final ValueChanged<String> onFilterAppInFeed;
  final ValueChanged<NotificationRecord>? onOpenNotificationDetail;

  @override
  State<ScreenTimeTab> createState() => _ScreenTimeTabState();
}

class _ScreenTimeTabState extends State<ScreenTimeTab> {
  _AppUsageSort _sort = _AppUsageSort.time;
  bool _showUsageHelp = false;
  bool _showDevAdbHint = false;

  static const _tabular = [FontFeature.tabularFigures()];

  static const _lightPalette = [
    Color(0xFF3646D8),
    Color(0xFF0D9488),
    Color(0xFFD97706),
    Color(0xFF7C3AED),
    Color(0xFFDB2777),
    Color(0xFF64748B),
  ];

  static const _darkPalette = [
    Color(0xFF6E7DFF),
    Color(0xFF2DD4BF),
    Color(0xFFFBBF24),
    Color(0xFFA78BFA),
    Color(0xFFF472B6),
    Color(0xFF94A3B8),
  ];

  Color _colorForIndex(int index, bool isDark) {
    final palette = isDark ? _darkPalette : _lightPalette;
    return palette[index.clamp(0, palette.length - 1)];
  }

  String _selectedDayTitle() {
    if (widget.selectedDayOffset == 0) return 'Today';
    if (widget.selectedDayOffset == 1) return 'Yesterday';
    if (widget.report.dayStartMs > 0) {
      return formatDayHeader(widget.report.dayStartMs);
    }
    return '${widget.selectedDayOffset} days ago';
  }

  static const _shortMonths = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  bool _isViewingCurrentWeek() {
    if (widget.selectedDayOffset <= 0) return true;
    final days = widget.report.dailyTotals;
    if (days.any((d) => d.dayOffset <= 0)) return true;
    if (days.isNotEmpty) return false;
    return widget.selectedDayOffset < 7;
  }

  String _weekRangeLabel() {
    final days = widget.report.dailyTotals;
    int sunMs = 0;
    int satMs = 0;
    if (days.length >= 7 && days.first.dayStartMs > 0 && days.last.dayStartMs > 0) {
      sunMs = days.first.dayStartMs;
      satMs = days.last.dayStartMs;
    } else if (widget.report.dayStartMs > 0) {
      final d = DateTime.fromMillisecondsSinceEpoch(widget.report.dayStartMs);
      final sinceSun = d.weekday % 7; // DateTime.sunday == 7 -> 0, mon == 1 -> 1 ... sat == 6 -> 6
      final sun = DateTime(d.year, d.month, d.day).subtract(Duration(days: sinceSun));
      final sat = sun.add(const Duration(days: 6));
      sunMs = sun.millisecondsSinceEpoch;
      satMs = sat.millisecondsSinceEpoch;
    }
    if (sunMs <= 0 || satMs <= 0) return 'Sun – Sat';
    final s = DateTime.fromMillisecondsSinceEpoch(sunMs);
    final e = DateTime.fromMillisecondsSinceEpoch(satMs);
    final sMonth = _shortMonths[s.month - 1];
    final eMonth = _shortMonths[e.month - 1];
    if (s.month == e.month) {
      return '$sMonth ${s.day}–${e.day}';
    }
    return '$sMonth ${s.day}–$eMonth ${e.day}';
  }

  void _navigateWeek(int deltaWeeks) {
    if (deltaWeeks < 0) {
      widget.onSelectDayOffset(widget.selectedDayOffset + 7);
    } else if (!_isViewingCurrentWeek()) {
      widget.onSelectDayOffset(math.max(0, widget.selectedDayOffset - 7));
    }
  }

  int _computeSevenDayAverageMs() {
    final rolling = widget.report.rollingSevenDayAvgMs;
    if (rolling != null && rolling > 0) {
      return rolling;
    }
    // Exclude partial Today when completed previous days exist so morning sessions don't skew baseline.
    final completedPast = widget.report.dailyTotals
        .where((d) => d.dayOffset > 0 && d.totalMs > 0)
        .toList();
    final active = completedPast.isNotEmpty
        ? completedPast
        : widget.report.dailyTotals.where((d) => d.totalMs > 0).toList();
    if (active.isEmpty) return 0;
    final sum = active.fold<int>(0, (acc, d) => acc + d.totalMs);
    return sum ~/ active.length;
  }

  List<ScreenTimeAppUsage> _sortedApps() {
    final list = List<ScreenTimeAppUsage>.of(widget.report.apps);
    switch (_sort) {
      case _AppUsageSort.time:
        list.sort((a, b) => b.durationMs.compareTo(a.durationMs));
        break;
      case _AppUsageSort.opens:
        list.sort((a, b) {
          final cmp = b.launchCount.compareTo(a.launchCount);
          return cmp != 0 ? cmp : b.durationMs.compareTo(a.durationMs);
        });
        break;
      case _AppUsageSort.alerts:
        list.sort((a, b) {
          final cmp = b.notificationCount.compareTo(a.notificationCount);
          return cmp != 0 ? cmp : b.durationMs.compareTo(a.durationMs);
        });
        break;
    }
    return list;
  }

  String _formatHourLabel(int hour) {
    final h = hour % 24;
    if (h == 0) return '12 AM';
    if (h < 12) return '$h AM';
    if (h == 12) return '12 PM';
    return '${h - 12} PM';
  }

  String _formatStdDuration(int durationMs) {
    if (durationMs <= 0) return '0m';
    if (durationMs < 60000) return formatDurationMs(durationMs);
    return formatScreenTimeMs(durationMs);
  }

  BoxDecoration _cardDecoration(
    ColorScheme cs,
    bool isDark, {
    double radius = 20,
    bool highlighted = false,
  }) {
    return context.nsColors.cardDecoration(
      radius: radius,
      highlighted: highlighted,
    );
  }

  Future<void> _openAppLimitsScreen(BuildContext context) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => AppLimitsScreen(
          api: widget.api,
          initialReport: widget.report,
          onChanged: widget.onRefresh,
        ),
      ),
    );
    await widget.onRefresh();
  }

  Future<void> _pickAnyDate(BuildContext context) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final earliestMs = widget.report.earliestRecordedAt;
    final rawFirst = earliestMs != null
        ? DateTime.fromMillisecondsSinceEpoch(earliestMs)
        : today.subtract(const Duration(days: 365));
    final normFirst = DateTime(rawFirst.year, rawFirst.month, rawFirst.day);
    final firstDate = normFirst.isAfter(today) ? today : normFirst;

    var selectedDate = widget.report.dayStartMs > 0
        ? DateTime.fromMillisecondsSinceEpoch(widget.report.dayStartMs)
        : today;
    selectedDate =
        DateTime(selectedDate.year, selectedDate.month, selectedDate.day);
    if (selectedDate.isAfter(today)) selectedDate = today;
    if (selectedDate.isBefore(firstDate)) selectedDate = firstDate;

    final picked = await showModalBottomSheet<DateTime>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final theme = Theme.of(ctx);
          final cs = theme.colorScheme;
          final ns = ctx.nsColors;

          void jumpDaysAgo(int days) {
            final target = today.subtract(Duration(days: days));
            Navigator.of(ctx).pop(target.isBefore(firstDate) ? firstDate : target);
          }

          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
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
                  Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: ns.accentPrimarySoft,
                          borderRadius: BorderRadius.circular(11),
                        ),
                        child: Icon(
                          Icons.calendar_month_rounded,
                          size: 20,
                          color: ns.accentPrimary,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Select Day',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: ns.inkPrimary,
                              ),
                            ),
                            Text(
                              'View screen time, unlocks & app sessions for any day',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: ns.inkSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final q in const [
                        (label: 'Today', days: 0),
                        (label: 'Yesterday', days: 1),
                        (label: '2 days ago', days: 2),
                      ])
                        ChoiceChip(
                          label: Text(q.label),
                          selected: selectedDate ==
                              today.subtract(Duration(days: q.days)),
                          labelStyle: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: selectedDate ==
                                    today.subtract(Duration(days: q.days))
                                ? Colors.white
                                : ns.inkPrimary,
                          ),
                          onSelected: (_) => jumpDaysAgo(q.days),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Container(
                    decoration: BoxDecoration(
                      color: ns.surfaceInput,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: ns.borderHairline, width: 1),
                    ),
                    child: Theme(
                      data: theme.copyWith(
                        colorScheme: cs.copyWith(surface: Colors.transparent),
                      ),
                      child: CalendarDatePicker(
                        key: ValueKey<int>(selectedDate.millisecondsSinceEpoch),
                        initialDate: selectedDate,
                        firstDate: firstDate,
                        lastDate: today,
                        onDateChanged: (d) =>
                            setSheetState(() => selectedDate = d),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                            backgroundColor: ns.surfaceInput,
                            foregroundColor: ns.inkPrimary,
                            side: BorderSide(color: ns.borderHairline),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                          onPressed: () => Navigator.of(ctx).pop(),
                          child: const Text(
                            'Cancel',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: Container(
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
                              onTap: () => Navigator.of(ctx).pop(selectedDate),
                              child: Center(
                                child: Text(
                                  selectedDate == today
                                      ? 'Show Today'
                                      : 'Show ${formatDayHeader(selectedDate.millisecondsSinceEpoch)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 14,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (picked == null) return;
    widget.onSelectDateMs(
      DateTime(picked.year, picked.month, picked.day).millisecondsSinceEpoch,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final report = widget.report;

    if (widget.loading && report.dayStartMs == 0) {
      return const Center(child: CircularProgressIndicator());
    }

    if (!report.usageAccessGranted) {
      return RefreshIndicator(
        onRefresh: widget.onRefresh,
        child: ListView(
          key: const PageStorageKey<String>('screen_time_setup'),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            _buildPermissionCard(context, theme, cs, isDark),
          ],
        ),
      );
    }

    final avgMs = _computeSevenDayAverageMs();
    final deltaMs = avgMs > 0 ? report.totalScreenTimeMs - avgMs : 0;
    final totalMs = report.totalScreenTimeMs;

    final timeSortedApps = List<ScreenTimeAppUsage>.of(report.apps)
      ..sort((a, b) => b.durationMs.compareTo(a.durationMs));
    final colorByPkg = <String, Color>{};
    for (var i = 0; i < timeSortedApps.length; i++) {
      colorByPkg[timeSortedApps[i].packageName] =
          _colorForIndex(math.min(i, 5), isDark);
    }

    final slices = <_RingSlice>[];
    final sumAppMs = timeSortedApps.fold<int>(
      0,
      (sum, a) => sum + (a.durationMs > 0 ? a.durationMs : 0),
    );
    final ringDenomMs = math.max(totalMs, sumAppMs);
    if (ringDenomMs > 0) {
      final topCount = math.min(5, timeSortedApps.length);
      var usedSliceMs = 0;
      for (var i = 0; i < topCount; i++) {
        final app = timeSortedApps[i];
        if (app.durationMs <= 0) continue;
        usedSliceMs += app.durationMs;
        slices.add(_RingSlice(
          label: app.appName,
          fraction: app.durationMs / ringDenomMs,
          color: _colorForIndex(i, isDark),
        ));
      }
      final otherMs = ringDenomMs - usedSliceMs;
      if (otherMs > 0) {
        slices.add(_RingSlice(
          label: 'Other',
          fraction: otherMs / ringDenomMs,
          color: _colorForIndex(5, isDark),
        ));
      }
    }

    final sortedApps = _sortedApps();
    final hasAnyAppLimits = report.apps.any((a) => a.goalMinutes > 0);
    final ns = context.nsColors;

    return RefreshIndicator(
      onRefresh: widget.onRefresh,
      child: ListView(
        key: const PageStorageKey<String>('screen_time_list'),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          _buildHeroCard(
            context: context,
            theme: theme,
            cs: cs,
            isDark: isDark,
            slices: slices,
            avgMs: avgMs,
            deltaMs: deltaMs,
          ),
          const SizedBox(height: 12),
          _buildMetricsRow(context, theme, cs, isDark),
          const SizedBox(height: 10),
          _buildScreenHabitsRow(context, theme, cs, isDark),
          const SizedBox(height: 12),
          _buildGoalsAndLimitsCard(context, ns),
          if (hasAnyAppLimits && !report.appBlockerEnabled) ...[
            const SizedBox(height: 10),
            _buildAppGuardBanner(theme, cs, isDark),
          ],
          const SizedBox(height: 12),
          _buildFocusInsightsCard(theme, cs, isDark),
          const SizedBox(height: 18),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Row(
              children: [
                Text(
                  'APP USAGE',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                    color: ns.inkSecondary,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '• ${sortedApps.length}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                    color: ns.inkTertiary,
                    fontFeatures: _tabular,
                  ),
                ),
                const Spacer(),
                _SortChip(
                  label: 'Time',
                  selected: _sort == _AppUsageSort.time,
                  onTap: () => setState(() => _sort = _AppUsageSort.time),
                ),
                const SizedBox(width: 6),
                _SortChip(
                  label: 'Opens',
                  selected: _sort == _AppUsageSort.opens,
                  onTap: () => setState(() => _sort = _AppUsageSort.opens),
                ),
                const SizedBox(width: 6),
                _SortChip(
                  label: 'Alerts',
                  selected: _sort == _AppUsageSort.alerts,
                  onTap: () => setState(() => _sort = _AppUsageSort.alerts),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          if (sortedApps.isEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 28),
              decoration: _cardDecoration(cs, isDark),
              child: Column(
                children: [
                  Icon(
                    Icons.hourglass_empty_rounded,
                    size: 36,
                    color: ns.inkTertiary,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'No foreground app usage recorded for ${_selectedDayTitle().toLowerCase()}',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: ns.inkSecondary,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            )
          else
            Column(
              children: [
                for (var i = 0; i < sortedApps.length; i++)
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: _cardDecoration(cs, isDark, radius: 20),
                    clipBehavior: Clip.antiAlias,
                    child: _buildAppUsageRow(
                      context: context,
                      theme: theme,
                      cs: cs,
                      isDark: isDark,
                      app: sortedApps[i],
                      color: colorByPkg[sortedApps[i].packageName] ??
                          _colorForIndex(5, isDark),
                      totalMs: totalMs,
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildGoalsAndLimitsCard(BuildContext context, NotiStarColors ns) {
    final limitedCount = widget.report.apps.where((a) => a.goalMinutes > 0).length;
    final hasGoal = widget.report.dailyGoalMinutes > 0;
    final subtitleParts = <String>[
      if (limitedCount > 0)
        '$limitedCount app ${limitedCount == 1 ? "limit" : "limits"} active'
      else
        'Set daily app limits',
      if (hasGoal)
        'Goal ${formatScreenTimeMs(widget.report.dailyGoalMinutes * 60000)}',
      if (widget.report.appBlockerEnabled) 'Guard active',
    ];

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
        child: InkWell(
          onTap: () => _openAppLimitsScreen(context),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 13, 12, 13),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: widget.report.appBlockerEnabled
                        ? ns.greenBg
                        : ns.accentPrimarySoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    widget.report.appBlockerEnabled
                        ? Icons.verified_user_rounded
                        : Icons.tune_rounded,
                    size: 19,
                    color: widget.report.appBlockerEnabled
                        ? ns.greenInk
                        : ns.accentPrimary,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Goals & App Limits',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: ns.inkPrimary,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        subtitleParts.join(' • '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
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
                    color: ns.surfaceInput,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: ns.borderHairline),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Manage',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: ns.accentPrimary,
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 16,
                        color: ns.accentPrimary,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAppGuardBanner(ThemeData theme, ColorScheme cs, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1D2232) : const Color(0xFFEAEDFD),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: cs.primary.withValues(alpha: 0.35),
          width: 0.85,
        ),
      ),
      child: Row(
        children: [
          Icon(Icons.shield_outlined, size: 20, color: cs.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'App Guard is paused',
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: cs.onSurface,
                  ),
                ),
                Text(
                  'Enable Accessibility to block limited apps automatically.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              minimumSize: Size.zero,
              backgroundColor: cs.primary,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () {
              widget.api.openAccessibilitySettings();
            },
            child: const Text(
              'Enable',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPermissionCard(
    BuildContext context,
    ThemeData theme,
    ColorScheme cs,
    bool isDark,
  ) {
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: _cardDecoration(cs, isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: cs.primaryContainer,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  Icons.donut_large_rounded,
                  size: 26,
                  color: cs.primary,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Screen Time',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Permanent minute-by-minute activity log',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          _FeaturePoint(
            icon: Icons.history_rounded,
            color: cs.primary,
            title: 'Every minute archived locally',
            subtitle: 'Exact app session timestamps, unlocks, and alerts kept in SQLite.',
          ),
          const SizedBox(height: 12),
          _FeaturePoint(
            icon: Icons.shield_outlined,
            color: isDark ? Colors.teal.shade300 : const Color(0xFF0D9488),
            title: 'Daily budgets & App Guard',
            subtitle: 'Set daily limits per app and enforce focus breaks.',
          ),
          const SizedBox(height: 12),
          _FeaturePoint(
            icon: Icons.lock_outline_rounded,
            color: isDark ? Colors.green.shade300 : const Color(0xFF1E7E45),
            title: '100% private & offline',
            subtitle: 'Reads Android Usage Stats locally with zero network calls.',
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              backgroundColor: cs.primary,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            onPressed: () {
              setState(() => _showUsageHelp = true);
              widget.onRequestUsageAccess();
            },
            icon: const Icon(Icons.lock_open_rounded, size: 18),
            label: const Text(
              'Enable Usage Access',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(height: 10),
          InkWell(
            onTap: () => setState(() => _showUsageHelp = !_showUsageHelp),
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              child: Row(
                children: [
                  Icon(
                    _showUsageHelp
                        ? Icons.expand_less_rounded
                        : Icons.help_outline_rounded,
                    size: 17,
                    color: cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Toggle disabled ("Restricted setting")? How to unlock',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_showUsageHelp) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: cs.outlineVariant.withValues(alpha: isDark ? 0.7 : 0.85),
                  width: 0.85,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const _StepHintRow(
                    step: '1',
                    text: 'Tap Enable Usage Access above, then tap the greyed toggle once',
                  ),
                  const SizedBox(height: 6),
                  const _StepHintRow(
                    step: '2',
                    text: 'Tap Open App Info below → ⋮ (top right) → Allow restricted settings',
                  ),
                  const SizedBox(height: 6),
                  const _StepHintRow(
                    step: '3',
                    text: 'Return to Usage Access and switch NotiStar ON',
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(42),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      side: BorderSide(color: cs.outlineVariant),
                    ),
                    onPressed: () {
                      widget.api.openAppDetailsSettings();
                    },
                    icon: const Icon(Icons.tune_rounded, size: 16),
                    label: const Text(
                      'Open App Info',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Center(
                    child: TextButton(
                      onPressed: () =>
                          setState(() => _showDevAdbHint = !_showDevAdbHint),
                      child: Text(
                        _showDevAdbHint
                            ? 'Hide ADB command'
                            : 'Developer / ADB shortcut',
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                  if (_showDevAdbHint)
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(38),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      onPressed: () async {
                        const cmd =
                            'adb shell appops set com.abhiraj.notistar ACCESS_RESTRICTED_SETTINGS allow && adb shell appops set com.abhiraj.notistar GET_USAGE_STATS allow';
                        await Clipboard.setData(const ClipboardData(text: cmd));
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Copied ADB unlock command'),
                          ),
                        );
                      },
                      icon: const Icon(Icons.terminal_rounded, size: 15),
                      label: const Text(
                        'Copy ADB Fix',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildHeroCard({
    required BuildContext context,
    required ThemeData theme,
    required ColorScheme cs,
    required bool isDark,
    required List<_RingSlice> slices,
    required int avgMs,
    required int deltaMs,
  }) {
    final ns = context.nsColors;
    final report = widget.report;
    final dayTitle = _selectedDayTitle();
    final hasAvg = avgMs > 0 && deltaMs.abs() >= 60000;
    final isDown = deltaMs < 0;
    final pctDiff = avgMs > 0 ? ((deltaMs.abs() * 100) / avgMs).round() : 0;
    final deltaColor = isDown ? ns.greenInk : ns.amberInk;
    final deltaBg = isDown ? ns.greenBg : ns.amberBg;
    final deltaBorder = isDown ? ns.greenBorder : ns.amberBorder;

    final goalMs = report.dailyGoalMinutes * 60000;
    final hasGoal = report.dailyGoalMinutes > 0;
    final overGoal = hasGoal && report.totalScreenTimeMs > goalMs;
    final goalFraction =
        hasGoal ? (report.totalScreenTimeMs / goalMs).clamp(0.0, 1.0) : 0.0;

    final maxDailyMs = math.max(
      goalMs,
      report.dailyTotals.fold<int>(
        1,
        (m, d) => d.totalMs > m ? d.totalMs : m,
      ),
    );

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      decoration: _cardDecoration(cs, isDark, radius: 24, highlighted: true),
      child: Column(
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Previous day',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                padding: EdgeInsets.zero,
                icon: Icon(
                  Icons.chevron_left_rounded,
                  size: 20,
                  color: ns.inkSecondary,
                ),
                onPressed: () =>
                    widget.onSelectDayOffset(widget.selectedDayOffset + 1),
              ),
              Expanded(
                child: InkWell(
                  onTap: () => _pickAnyDate(context),
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                dayTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.2,
                                  color: ns.inkPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 5),
                            Icon(
                              Icons.calendar_today_rounded,
                              size: 13.5,
                              color: ns.accentPrimary,
                            ),
                          ],
                        ),
                        Text(
                          'Daily overview',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: ns.inkSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (widget.selectedDayOffset > 0)
                IconButton(
                  tooltip: 'Next day',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: ns.inkSecondary,
                  ),
                  onPressed: () =>
                      widget.onSelectDayOffset(widget.selectedDayOffset - 1),
                ),
              const SizedBox(width: 4),
              InkWell(
                onTap: () => _openDailyGoalSheet(context),
                borderRadius: BorderRadius.circular(999),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: ns.surfaceInput,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: ns.borderHairline),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.flag_outlined,
                        size: 13,
                        color: hasGoal ? ns.accentPrimary : ns.inkSecondary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        hasGoal ? 'Goal: ${formatScreenTimeMs(goalMs)}' : 'Goal',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: hasGoal ? ns.accentPrimary : ns.inkSecondary,
                          fontFeatures: _tabular,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: 134,
                height: 134,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CustomPaint(
                      size: const Size(134, 134),
                      painter: _DonutRingPainter(
                        slices: slices,
                        trackColor: ns.surfaceInput,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              _formatStdDuration(report.totalScreenTimeMs),
                              style: TextStyle(
                                fontSize: 23,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.6,
                                color: ns.inkPrimary,
                                fontFeatures: _tabular,
                              ),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            hasGoal
                                ? (overGoal
                                    ? '+${formatScreenTimeMs(report.totalScreenTimeMs - goalMs)} over goal'
                                    : '${formatScreenTimeMs(goalMs - report.totalScreenTimeMs)} left')
                                : 'Screen Time',
                            style: TextStyle(
                              fontSize: 10.5,
                              color: overGoal ? ns.redInk : ns.inkSecondary,
                              fontWeight: FontWeight.w600,
                              fontFeatures: _tabular,
                            ),
                            textAlign: TextAlign.center,
                            maxLines: 2,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: report.dailyTotals.isEmpty
                    ? const SizedBox.shrink()
                    : Builder(
                        builder: (context) {
                          final canGoNextWeek = !_isViewingCurrentWeek();
                          return GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onHorizontalDragEnd: (details) {
                              final v = details.primaryVelocity ?? 0;
                              if (v > 150) {
                                _navigateWeek(-1);
                              } else if (v < -150 && canGoNextWeek) {
                                _navigateWeek(1);
                              }
                            },
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  children: [
                                    IconButton(
                                      tooltip: 'Previous week',
                                      onPressed: () => _navigateWeek(-1),
                                      style: IconButton.styleFrom(
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        padding: EdgeInsets.zero,
                                        minimumSize: const Size(22, 22),
                                        fixedSize: const Size(22, 22),
                                      ),
                                      icon: Icon(
                                        Icons.chevron_left_rounded,
                                        size: 16,
                                        color: ns.inkSecondary,
                                      ),
                                    ),
                                    Expanded(
                                      child: Text(
                                        _weekRangeLabel(),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                          color: ns.inkSecondary,
                                          fontFeatures: _tabular,
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Next week',
                                      onPressed: canGoNextWeek
                                          ? () => _navigateWeek(1)
                                          : null,
                                      style: IconButton.styleFrom(
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        padding: EdgeInsets.zero,
                                        minimumSize: const Size(22, 22),
                                        fixedSize: const Size(22, 22),
                                      ),
                                      icon: Icon(
                                        Icons.chevron_right_rounded,
                                        size: 16,
                                        color: canGoNextWeek
                                            ? ns.inkSecondary
                                            : ns.inkTertiary.withValues(
                                                alpha: 0.35,
                                              ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                SizedBox(
                                  height: 102,
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      for (final day in report.dailyTotals)
                                        Expanded(
                                          child: _DayBarItem(
                                            day: day,
                                            maxMs: maxDailyMs,
                                            selected: !day.isFuture &&
                                                day.dayOffset ==
                                                    widget.selectedDayOffset,
                                            overGoal: hasGoal &&
                                                !day.isFuture &&
                                                day.totalMs > goalMs,
                                            onTap: day.isFuture
                                                ? null
                                                : () => widget
                                                    .onSelectDayOffset(
                                                    day.dayOffset,
                                                  ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
          if (avgMs > 0) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: ns.surfaceInput,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: ns.borderHairline),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.insights_rounded,
                    size: 15,
                    color: ns.accentPrimary,
                  ),
                  const SizedBox(width: 7),
                  Text(
                    '7-day average: ${_formatStdDuration(avgMs)}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: ns.inkPrimary,
                      fontFeatures: _tabular,
                    ),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: hasAvg ? deltaBg : ns.surfaceElevated,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: hasAvg ? deltaBorder : ns.borderHairline,
                      ),
                    ),
                    child: Text(
                      hasAvg
                          ? '${isDown ? "↓" : "↑"} $pctDiff% vs avg'
                          : 'On avg',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: hasAvg ? deltaColor : ns.inkSecondary,
                        fontFeatures: _tabular,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (hasGoal) ...[
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: LinearProgressIndicator(
                value: goalFraction,
                minHeight: 6,
                backgroundColor: ns.surfaceInput,
                valueColor: AlwaysStoppedAnimation<Color>(
                  overGoal
                      ? ns.redInk
                      : (goalFraction >= 0.85 ? ns.amberInk : ns.accentPrimary),
                ),
              ),
            ),
          ],
          if (slices.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 6,
              alignment: WrapAlignment.center,
              children: [
                for (final slice in slices.take(4))
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: slice.color,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        slice.label,
                        style: TextStyle(
                          fontSize: 11,
                          color: ns.inkSecondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMetricsRow(
    BuildContext context,
    ThemeData theme,
    ColorScheme cs,
    bool isDark,
  ) {
    final report = widget.report;
    final avgSessionMs = report.launchCount > 0
        ? report.totalScreenTimeMs ~/ report.launchCount
        : 0;
    final opensSub = avgSessionMs >= 1000
        ? 'App opens • ~${_formatStdDuration(avgSessionMs)}'
        : 'App opens';

    return Row(
      children: [
        Expanded(
          child: _MetricTile(
            decoration: _cardDecoration(cs, isDark),
            icon: Icons.lock_open_rounded,
            iconColor: cs.primary,
            value: '${report.unlockCount}',
            label: 'Unlocks',
            onTap: () => _openUnlocksLogSheet(context),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _MetricTile(
            decoration: _cardDecoration(cs, isDark),
            icon: Icons.touch_app_rounded,
            iconColor: isDark ? Colors.teal.shade300 : const Color(0xFF0D9488),
            value: '${report.launchCount}',
            label: opensSub,
            onTap: () => _openAllSessionsLogSheet(context),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _MetricTile(
            decoration: _cardDecoration(cs, isDark),
            icon: Icons.notifications_none_rounded,
            iconColor: isDark ? Colors.amber.shade300 : const Color(0xFFD97706),
            value: '${report.notificationCount}',
            label: 'Alerts',
            onTap: () => _openDayAlertsLogSheet(context),
          ),
        ),
      ],
    );
  }

  Widget _buildScreenHabitsRow(
    BuildContext context,
    ThemeData theme,
    ColorScheme cs,
    bool isDark,
  ) {
    final report = widget.report;
    final homeSub = report.homeSessionCount > 0
        ? 'Home • ${report.homeSessionCount} ${report.homeSessionCount == 1 ? "visit" : "visits"}'
        : 'Home & app drawer';
    final lockSub = report.lockGlanceCount > 0
        ? 'No unlock • ${report.lockGlanceCount} ${report.lockGlanceCount == 1 ? "glance" : "glances"}'
        : 'Checked without unlock';

    return Row(
      children: [
        Expanded(
          child: _MetricTile(
            decoration: _cardDecoration(cs, isDark),
            icon: Icons.home_outlined,
            iconColor: isDark ? Colors.indigo.shade300 : const Color(0xFF4F46E5),
            value: _formatStdDuration(report.homeScreenMs),
            label: homeSub,
            onTap: () => _openActivityTimelineSheet(
              context: context,
              icon: Icons.home_outlined,
              iconColor: isDark ? Colors.indigo.shade300 : const Color(0xFF4F46E5),
              title: 'Home Screen • ${_selectedDayTitle()}',
              subtitle:
                  '${_formatStdDuration(report.homeScreenMs)} browsing Home & App Drawer (${report.homeSessionCount} ${report.homeSessionCount == 1 ? "visit" : "visits"})',
              emptyText:
                  'No Home screen sessions recorded for ${_selectedDayTitle().toLowerCase()}.',
              sessions: report.homeSessions,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _MetricTile(
            decoration: _cardDecoration(cs, isDark),
            icon: Icons.visibility_outlined,
            iconColor: isDark ? Colors.purple.shade300 : const Color(0xFF7C3AED),
            value: _formatStdDuration(report.lockScreenMs),
            label: lockSub,
            onTap: () => _openActivityTimelineSheet(
              context: context,
              icon: Icons.visibility_outlined,
              iconColor: isDark ? Colors.purple.shade300 : const Color(0xFF7C3AED),
              title: 'Without Unlocking • ${_selectedDayTitle()}',
              subtitle:
                  '${_formatStdDuration(report.lockScreenMs)} checking time or alerts on lock screen (${report.lockGlanceCount} ${report.lockGlanceCount == 1 ? "glance" : "glances"})',
              emptyText:
                  'No lock-screen checks without unlocking recorded for ${_selectedDayTitle().toLowerCase()}.',
              sessions: report.lockGlances,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFocusInsightsCard(
    ThemeData theme,
    ColorScheme cs,
    bool isDark,
  ) {
    final report = widget.report;
    final hourly = report.hourlyMs.length == 24
        ? report.hourlyMs
        : List<int>.filled(24, 0);
    final maxHour = hourly.fold<int>(1, (m, v) => v > m ? v : m);

    var peakHour = -1;
    var peakMs = 0;
    var nightMs = 0; // 0..5
    var morningMs = 0; // 6..11
    var afternoonMs = 0; // 12..17
    var eveningMs = 0; // 18..23
    for (var h = 0; h < 24; h++) {
      final v = hourly[h];
      if (v > peakMs) {
        peakMs = v;
        peakHour = h;
      }
      if (h < 6) {
        nightMs += v;
      } else if (h < 12) {
        morningMs += v;
      } else if (h < 18) {
        afternoonMs += v;
      } else {
        eveningMs += v;
      }
    }
    final hourlySum = nightMs + morningMs + afternoonMs + eveningMs;

    final segments = [
      (
        label: 'Morning',
        ms: morningMs,
        color: isDark ? const Color(0xFFFBBF24) : const Color(0xFFD97706),
      ),
      (
        label: 'Afternoon',
        ms: afternoonMs,
        color: isDark ? const Color(0xFF2DD4BF) : const Color(0xFF0D9488),
      ),
      (
        label: 'Evening',
        ms: eveningMs,
        color: cs.primary,
      ),
      (
        label: 'Night',
        ms: nightMs,
        color: isDark ? const Color(0xFFA78BFA) : const Color(0xFF7C3AED),
      ),
    ];

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: _cardDecoration(cs, isDark),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'Focus & Hourly Rhythm',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              if (peakHour >= 0 && peakMs >= 60000)
                Text(
                  'Peak ${_formatHourLabel(peakHour)} • ${formatScreenTimeMs(peakMs)}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: cs.primary,
                    fontWeight: FontWeight.w700,
                    fontFeatures: _tabular,
                  ),
                )
              else
                Text(
                  '24h timeline',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 44,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var h = 0; h < 24; h++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 1.5),
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: Container(
                          height: hourly[h] <= 0
                              ? 4
                              : math.max(6, (hourly[h] / maxHour) * 42),
                          decoration: BoxDecoration(
                            color: hourly[h] <= 0
                                ? cs.surfaceContainerHighest
                                : (h == peakHour
                                    ? cs.primary
                                    : cs.primary.withValues(alpha: 0.55)),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final tick in ['12a', '6a', '12p', '6p', '11p'])
                Text(
                  tick,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w500,
                  ),
                ),
            ],
          ),
          if (hourlySum > 0) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: SizedBox(
                height: 7,
                child: Row(
                  children: [
                    for (final seg in segments)
                      if (seg.ms > 0)
                        Expanded(
                          flex: math.max(1, (seg.ms * 100) ~/ hourlySum),
                          child: Container(color: seg.color),
                        ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                for (final seg in segments)
                  if (seg.ms > 0)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: seg.color,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '${seg.label} ${((seg.ms * 100) / hourlySum).round()}%',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: cs.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                            fontFeatures: _tabular,
                          ),
                        ),
                      ],
                    ),
              ],
            ),
          ],
          if (report.longestSessionMs >= 60000 &&
              report.longestSessionAppName != null) ...[
            const SizedBox(height: 12),
            InkWell(
              onTap: () => _openLongestSessionsSheet(context),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.timelapse_rounded,
                          size: 16,
                          color: cs.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Longest single session: ${report.longestSessionAppName} (${_formatStdDuration(report.longestSessionMs)})',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: cs.onSurface,
                              fontWeight: FontWeight.w700,
                              fontFeatures: _tabular,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 16,
                          color: cs.onSurfaceVariant,
                        ),
                      ],
                    ),
                    if (_topLongestByApp().length > 1) ...[
                      const SizedBox(height: 4),
                      Text(
                        _topLongestByApp()
                            .take(3)
                            .map((e) =>
                                '${e.appName} ${_formatStdDuration(e.longestSessionMs)}')
                            .join('  •  '),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: cs.onSurfaceVariant,
                          fontFeatures: _tabular,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAppUsageRow({
    required BuildContext context,
    required ThemeData theme,
    required ColorScheme cs,
    required bool isDark,
    required ScreenTimeAppUsage app,
    required Color color,
    required int totalMs,
  }) {
    final dayFraction =
        totalMs > 0 ? (app.durationMs / totalMs).clamp(0.0, 1.0) : 0.0;
    final pct = (dayFraction * 100).round();

    final hasGoal = app.goalMinutes > 0;
    final goalMs = app.goalMinutes * 60000;
    final overGoal = hasGoal && app.durationMs > goalMs;
    final goalFraction =
        hasGoal ? (app.durationMs / goalMs).clamp(0.0, 1.0) : dayFraction;

    final barColor = hasGoal
        ? (overGoal
            ? Colors.redAccent
            : (goalFraction >= 0.85 ? Colors.amber.shade600 : color))
        : color;

    final opensLabel =
        '${app.launchCount} ${app.launchCount == 1 ? "open" : "opens"}';
    final alertsLabel =
        '${app.notificationCount} ${app.notificationCount == 1 ? "alert" : "alerts"}';

    return InkWell(
      onTap: () => _openAppUsageDetail(context, app, color, pct),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 13, 16, 13),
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
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          app.appName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            fontSize: 14.5,
                          ),
                        ),
                      ),
                      if (hasGoal) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: overGoal
                                ? context.nsColors.redBg
                                : context.nsColors.greenBg,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: overGoal
                                  ? context.nsColors.redBorder
                                  : context.nsColors.greenBorder,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (overGoal && widget.report.appBlockerEnabled)
                                Padding(
                                  padding: const EdgeInsets.only(right: 3),
                                  child: Icon(
                                    Icons.lock_rounded,
                                    size: 10.5,
                                    color: context.nsColors.redInk,
                                  ),
                                ),
                              Text(
                                overGoal
                                    ? 'Over ${_formatStdDuration(app.durationMs - goalMs)}'
                                    : '${_formatStdDuration(goalMs - app.durationMs)} left',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: _tabular,
                                  color: overGoal
                                      ? context.nsColors.redInk
                                      : context.nsColors.greenInk,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(width: 8),
                      Text(
                        _formatStdDuration(app.durationMs),
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: cs.onSurface,
                          fontFeatures: _tabular,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: app.durationMs <= 0
                          ? 0.0
                          : math.max(0.03, goalFraction),
                      minHeight: 5,
                      backgroundColor: cs.surfaceContainerHighest,
                      valueColor: AlwaysStoppedAnimation<Color>(barColor),
                    ),
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      Text(
                        '$opensLabel  •  $alertsLabel',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: cs.onSurfaceVariant,
                          fontFeatures: _tabular,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '$pct% of day',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: cs.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                          fontFeatures: _tabular,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openUnlocksLogSheet(BuildContext context) {
    final unlocks = widget.report.unlocks;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.62,
        minChildSize: 0.38,
        maxChildSize: 0.9,
        expand: false,
        builder: (ctx, scrollController) => Column(
          children: [
            _SheetHeader(
              icon: Icons.lock_open_rounded,
              iconColor: cs.primary,
              title: 'Unlock Log • ${_selectedDayTitle()}',
              subtitle:
                  '${unlocks.length} ${unlocks.length == 1 ? "unlock" : "unlocks"} recorded',
            ),
            const Divider(height: 1),
            Expanded(
              child: unlocks.isEmpty
                  ? Center(
                      child: Text(
                        'No unlock timestamps recorded for ${_selectedDayTitle().toLowerCase()}.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    )
                  : ListView.separated(
                      controller: scrollController,
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
                      itemCount: unlocks.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (ctx, idx) {
                        final ts = unlocks[idx];
                        final prevTs = idx + 1 < unlocks.length
                            ? unlocks[idx + 1]
                            : null;
                        final gapMs = prevTs != null ? ts - prevTs : 0;
                        return ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          leading: Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: cs.primaryContainer,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              '${unlocks.length - idx}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: cs.primary,
                                fontFeatures: _tabular,
                              ),
                            ),
                          ),
                          title: Text(
                            formatClock12h(ts, includeSeconds: true),
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              fontFeatures: _tabular,
                            ),
                          ),
                          subtitle: prevTs != null && gapMs >= 1000
                              ? Text(
                                  'After ${_formatStdDuration(gapMs)} since previous unlock',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: cs.onSurfaceVariant,
                                    fontFeatures: _tabular,
                                  ),
                                )
                              : Text(
                                  'First unlock of day',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  void _openActivityTimelineSheet({
    required BuildContext context,
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    required String emptyText,
    required List<ScreenTimeSession> sessions,
  }) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.65,
        minChildSize: 0.38,
        maxChildSize: 0.92,
        expand: false,
        builder: (ctx, scrollController) => Column(
          children: [
            _SheetHeader(
              icon: icon,
              iconColor: iconColor,
              title: title,
              subtitle: subtitle,
            ),
            const Divider(height: 1),
            Expanded(
              child: sessions.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          emptyText,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : ListView.separated(
                      controller: scrollController,
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
                      itemCount: sessions.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (ctx, idx) {
                        final s = sessions[idx];
                        return ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          leading: Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: iconColor.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              '${sessions.length - idx}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: iconColor,
                                fontFeatures: _tabular,
                              ),
                            ),
                          ),
                          title: Text(
                            '${formatClock12h(s.startAt, includeSeconds: true)} – ${formatClock12h(s.endAt, includeSeconds: true)}',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              fontFeatures: _tabular,
                            ),
                          ),
                          subtitle: Text(
                            s.appName,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          trailing: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: cs.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              formatDurationMs(s.durationMs),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: cs.onSurface,
                                fontFeatures: _tabular,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  void _openAllSessionsLogSheet(BuildContext context) {
    final sessions = widget.report.sessions;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.7,
        minChildSize: 0.4,
        maxChildSize: 0.92,
        expand: false,
        builder: (ctx, scrollController) => Column(
          children: [
            _SheetHeader(
              icon: Icons.touch_app_rounded,
              iconColor: Theme.of(context).brightness == Brightness.dark
                  ? Colors.teal.shade300
                  : const Color(0xFF0D9488),
              title: 'App Opens Timeline • ${_selectedDayTitle()}',
              subtitle:
                  '${sessions.length} foreground ${sessions.length == 1 ? "session" : "sessions"} (${_formatStdDuration(widget.report.totalScreenTimeMs)})',
            ),
            const Divider(height: 1),
            Expanded(
              child: sessions.isEmpty
                  ? Center(
                      child: Text(
                        'No detailed session intervals recorded for ${_selectedDayTitle().toLowerCase()}.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    )
                  : ListView.separated(
                      controller: scrollController,
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
                      itemCount: sessions.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (ctx, idx) {
                        final s = sessions[idx];
                        return ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          leading: AppIconAvatar(
                            api: widget.api,
                            packageName: s.packageName,
                            appName: s.appName,
                            size: 36,
                          ),
                          title: Text(
                            s.appName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          subtitle: Text(
                            '${formatClock12h(s.startAt)} – ${formatClock12h(s.endAt)}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                              fontFeatures: _tabular,
                            ),
                          ),
                          trailing: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: cs.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              formatDurationMs(s.durationMs),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: cs.onSurface,
                                fontFeatures: _tabular,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  void _openDayAlertsLogSheet(BuildContext context) {
    final report = widget.report;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.7,
        minChildSize: 0.4,
        maxChildSize: 0.92,
        expand: false,
        builder: (ctx, scrollController) => Column(
          children: [
            _SheetHeader(
              icon: Icons.notifications_none_rounded,
              iconColor: Theme.of(context).brightness == Brightness.dark
                  ? Colors.amber.shade300
                  : const Color(0xFFD97706),
              title: 'Alerts Log • ${_selectedDayTitle()}',
              subtitle:
                  '${report.notificationCount} ${report.notificationCount == 1 ? "notification" : "notifications"} captured',
            ),
            const Divider(height: 1),
            Expanded(
              child: FutureBuilder<List<NotificationRecord>>(
                future: widget.api.getNotifications(
                  limit: 500,
                  offset: 0,
                  fromMs: report.dayStartMs > 0 ? report.dayStartMs : null,
                  toMs: report.dayEndMs > 0 ? report.dayEndMs : null,
                ),
                builder: (ctx, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final items = snapshot.data ?? const <NotificationRecord>[];
                  if (items.isEmpty) {
                    return Center(
                      child: Text(
                        'No notifications recorded for ${_selectedDayTitle().toLowerCase()}.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    );
                  }
                  return ListView.separated(
                    controller: scrollController,
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (ctx, idx) {
                      final n = items[idx];
                      return ListTile(
                        dense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        leading: AppIconAvatar(
                          api: widget.api,
                          packageName: n.packageName,
                          appName: n.appName,
                          size: 36,
                        ),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                n.displayTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              formatClock12h(n.capturedAt),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: cs.onSurfaceVariant,
                                fontFeatures: _tabular,
                              ),
                            ),
                          ],
                        ),
                        subtitle: Text(
                          n.displayBody.isNotEmpty
                              ? '${n.appName} • ${n.displayBody}'
                              : n.appName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                        onTap: widget.onOpenNotificationDetail == null
                            ? null
                            : () {
                                Navigator.of(ctx).pop();
                                widget.onOpenNotificationDetail!(n);
                              },
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<({String packageName, String appName, int longestSessionMs, int? startAt, int? endAt})>
      _topLongestByApp() {
    final bestSessionByPkg = <String, ScreenTimeSession>{};
    for (final s in widget.report.sessions) {
      final prev = bestSessionByPkg[s.packageName];
      if (prev == null || s.durationMs > prev.durationMs) {
        bestSessionByPkg[s.packageName] = s;
      }
    }
    final items =
        <({String packageName, String appName, int longestSessionMs, int? startAt, int? endAt})>[];
    for (final app in widget.report.apps) {
      final bestSess = bestSessionByPkg[app.packageName];
      final ms = math.max(app.longestSessionMs, bestSess?.durationMs ?? 0);
      if (ms < 1000) continue;
      items.add((
        packageName: app.packageName,
        appName: app.appName,
        longestSessionMs: ms,
        startAt: bestSess?.startAt,
        endAt: bestSess?.endAt,
      ));
    }
    items.sort((a, b) => b.longestSessionMs.compareTo(a.longestSessionMs));
    return items;
  }

  void _openLongestSessionsSheet(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final entries = _topLongestByApp();

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.62,
        minChildSize: 0.38,
        maxChildSize: 0.9,
        expand: false,
        builder: (ctx, scrollController) => Column(
          children: [
            _SheetHeader(
              icon: Icons.timelapse_rounded,
              iconColor: cs.primary,
              title: 'Longest Single Sessions • ${_selectedDayTitle()}',
              subtitle: 'Peak uninterrupted focus or usage per app',
            ),
            const Divider(height: 1),
            Expanded(
              child: entries.isEmpty
                  ? Center(
                      child: Text(
                        'No session durations recorded yet.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView.separated(
                      controller: scrollController,
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
                      itemCount: entries.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (ctx, idx) {
                        final item = entries[idx];
                        return ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          leading: AppIconAvatar(
                            api: widget.api,
                            packageName: item.packageName,
                            appName: item.appName,
                            size: 36,
                          ),
                          title: Text(
                            item.appName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          subtitle: item.startAt != null && item.endAt != null
                              ? Text(
                                  '${formatClock12h(item.startAt!)} – ${formatClock12h(item.endAt!)}',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: cs.onSurfaceVariant,
                                    fontFeatures: _tabular,
                                  ),
                                )
                              : null,
                          trailing: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: cs.primaryContainer,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              _formatStdDuration(item.longestSessionMs),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: cs.primary,
                                fontFeatures: _tabular,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  void _openDailyGoalSheet(BuildContext context) {
    final currentMin = widget.report.dailyGoalMinutes;
    var pendingMin = currentMin;
    const presets = [
      (label: 'No limit', minutes: 0),
      (label: '1h / day', minutes: 60),
      (label: '2h / day', minutes: 120),
      (label: '3h / day', minutes: 180),
      (label: '4h / day', minutes: 240),
      (label: '5h / day', minutes: 300),
      (label: '6h / day', minutes: 360),
    ];

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final ns = ctx.nsColors;
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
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
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Daily Screen Time Goal',
                          style: TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w700,
                            color: ns.inkPrimary,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          _openAppLimitsScreen(context);
                        },
                        child: const Text('App Limits'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Set a daily screen time budget or fine-tune custom minutes.',
                    style: TextStyle(fontSize: 12.5, color: ns.inkSecondary),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final preset in presets)
                        ChoiceChip(
                          label: Text(preset.label),
                          selected: pendingMin == preset.minutes,
                          labelStyle: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: pendingMin == preset.minutes
                                ? Colors.white
                                : ns.inkPrimary,
                          ),
                          onSelected: (_) async {
                            Navigator.of(ctx).pop();
                            await widget.api.setScreenTimeGoal(
                              goalMinutes: preset.minutes,
                            );
                            await widget.onRefresh();
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: ns.surfaceInput,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: ns.borderHairline),
                    ),
                    child: Row(
                      children: [
                        TextButton(
                          onPressed: pendingMin >= 15
                              ? () => setSheetState(
                                    () => pendingMin =
                                        (pendingMin - 15).clamp(0, 1440),
                                  )
                              : null,
                          child: const Text('-15m'),
                        ),
                        Expanded(
                          child: Text(
                            pendingMin <= 0
                                ? 'No limit'
                                : formatScreenTimeMs(pendingMin * 60000),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: ns.inkPrimary,
                              fontFeatures: _tabular,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: pendingMin < 1440
                              ? () => setSheetState(
                                    () => pendingMin =
                                        (pendingMin + 15).clamp(0, 1440),
                                  )
                              : null,
                          child: const Text('+15m'),
                        ),
                      ],
                    ),
                  ),
                  if (pendingMin != currentMin) ...[
                    const SizedBox(height: 14),
                    Container(
                      height: 46,
                      decoration: BoxDecoration(
                        gradient: ns.primaryCtaGradient,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Material(
                        color: Colors.transparent,
                        borderRadius: BorderRadius.circular(999),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: () async {
                            Navigator.of(ctx).pop();
                            await widget.api.setScreenTimeGoal(
                              goalMinutes: pendingMin,
                            );
                            await widget.onRefresh();
                          },
                          child: Center(
                            child: Text(
                              pendingMin <= 0
                                  ? 'Clear Goal'
                                  : 'Save ${formatScreenTimeMs(pendingMin * 60000)} Goal',
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _openAppUsageDetail(
    BuildContext context,
    ScreenTimeAppUsage app,
    Color color,
    int pct,
  ) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final avgOpenMs =
        app.launchCount > 0 ? app.durationMs ~/ app.launchCount : 0;
    final appSessions = widget.report.sessions
        .where((s) => s.packageName == app.packageName)
        .toList();

    const goalOptions = [
      (label: 'Off', minutes: 0),
      (label: '15m', minutes: 15),
      (label: '30m', minutes: 30),
      (label: '45m', minutes: 45),
      (label: '1h', minutes: 60),
      (label: '2h', minutes: 120),
    ];

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.72,
        minChildSize: 0.45,
        maxChildSize: 0.94,
        expand: false,
        builder: (ctx, scrollController) => SafeArea(
          child: ListView(
            controller: scrollController,
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: cs.outlineVariant,
                    borderRadius: BorderRadius.circular(2),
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
                    size: 46,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          app.appName,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          _selectedDayTitle(),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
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
                      color: color.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      _formatStdDuration(app.durationMs),
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: color,
                        fontFeatures: _tabular,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: _DetailStatPill(label: 'Share', value: '$pct%'),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _DetailStatPill(
                      label: 'Opens',
                      value: '${app.launchCount}',
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _DetailStatPill(
                      label: 'Alerts',
                      value: '${app.notificationCount}',
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _DetailStatPill(
                      label: 'Avg',
                      value: avgOpenMs > 0 ? _formatStdDuration(avgOpenMs) : '0m',
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _DetailStatPill(
                      label: 'Longest',
                      value: app.longestSessionMs > 0
                          ? _formatStdDuration(app.longestSessionMs)
                          : (appSessions.isNotEmpty
                              ? _formatStdDuration(
                                  appSessions
                                      .map((s) => s.durationMs)
                                      .reduce(math.max),
                                )
                              : '0m'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Text(
                'Daily app limit & enforcement',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final opt in goalOptions)
                    ChoiceChip(
                      label: Text(opt.label),
                      selected: app.goalMinutes == opt.minutes,
                      labelStyle: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: app.goalMinutes == opt.minutes
                            ? Colors.white
                            : cs.onSurface,
                      ),
                      onSelected: (_) async {
                        Navigator.of(ctx).pop();
                        await widget.api.setScreenTimeGoal(
                          packageName: app.packageName,
                          goalMinutes: opt.minutes,
                        );
                        await widget.onRefresh();
                      },
                    ),
                ],
              ),
              if (app.goalMinutes > 0) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Icon(
                            widget.report.appBlockerEnabled
                                ? Icons.verified_user_rounded
                                : Icons.shield_outlined,
                            size: 18,
                            color: widget.report.appBlockerEnabled
                                ? (Theme.of(context).brightness ==
                                        Brightness.dark
                                    ? Colors.green.shade300
                                    : const Color(0xFF1E7E45))
                                : cs.primary,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              widget.report.appBlockerEnabled
                                  ? 'App Guard active — blocks ${app.appName} at ${app.goalMinutes}m'
                                  : 'Enable App Guard (Accessibility) to block ${app.appName} when limit hits',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: cs.onSurface,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (!widget.report.appBlockerEnabled)
                            TextButton(
                              onPressed: () {
                                widget.api.openAccessibilitySettings();
                              },
                              child: const Text('Enable'),
                            ),
                        ],
                      ),
                      if (widget.report.appBlockerEnabled) ...[
                        const Divider(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Strict lock (hide 5m snooze)',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                  if (widget.report.strictLimitMode)
                                    Text(
                                      'Global strict lock active in App Limits',
                                      style: theme.textTheme.labelSmall?.copyWith(
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            Switch(
                              value: widget.report.strictLimitMode ||
                                  app.strictLimitMode,
                              onChanged: widget.report.strictLimitMode
                                  ? null
                                  : (val) async {
                                      Navigator.of(ctx).pop();
                                      await widget.api.setStrictLimitMode(
                                        val,
                                        packageName: app.packageName,
                                      );
                                      await widget.onRefresh();
                                    },
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 18),
              Row(
                children: [
                  Text(
                    'When Used (${appSessions.length})',
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    'From → To',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (appSessions.isEmpty)
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    'No foreground session timestamps recorded for ${app.appName} on ${_selectedDayTitle().toLowerCase()}.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                )
              else
                Container(
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    children: [
                      for (var i = 0; i < appSessions.length; i++) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  color: color,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  '${formatClock12h(appSessions[i].startAt)} – ${formatClock12h(appSessions[i].endAt)}',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: cs.onSurface,
                                    fontFeatures: _tabular,
                                  ),
                                ),
                              ),
                              Text(
                                formatDurationMs(appSessions[i].durationMs),
                                style: theme.textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: cs.primary,
                                  fontFeatures: _tabular,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (i != appSessions.length - 1)
                          Divider(
                            height: 1,
                            indent: 32,
                            endIndent: 14,
                            color: cs.outlineVariant.withValues(alpha: 0.6),
                          ),
                      ],
                    ],
                  ),
                ),
              const SizedBox(height: 18),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  backgroundColor: cs.primary,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: () {
                  Navigator.of(ctx).pop();
                  widget.onFilterAppInFeed(app.packageName);
                },
                icon: const Icon(Icons.notifications_outlined, size: 18),
                label: Text('View ${app.appName} notifications'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SheetHeader extends StatelessWidget {
  const _SheetHeader({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
      child: Column(
        children: [
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: cs.outlineVariant,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: iconColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(icon, size: 20, color: iconColor),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SortChip extends StatelessWidget {
  const _SortChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ns = context.nsColors;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? ns.accentPillFill : ns.surfaceCard,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? ns.accentPillFill : ns.borderHairline,
            width: 1,
          ),
          boxShadow: selected && ns.isDark
              ? [BoxShadow(color: ns.accentGlow, blurRadius: 10)]
              : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : ns.inkSecondary,
          ),
        ),
      ),
    );
  }
}

class _RingSlice {
  const _RingSlice({
    required this.label,
    required this.fraction,
    required this.color,
  });

  final String label;
  final double fraction;
  final Color color;
}

class _DonutRingPainter extends CustomPainter {
  const _DonutRingPainter({
    required this.slices,
    required this.trackColor,
  });

  final List<_RingSlice> slices;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    const strokeWidth = 12.0;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, radius, trackPaint);

    if (slices.isEmpty) return;

    final gapRadians = slices.length > 1 ? 0.06 : 0.0;
    final totalAvailable = (math.pi * 2) - (gapRadians * slices.length);
    var startAngle = -math.pi / 2;

    for (final slice in slices) {
      final sweep = math.max(0.05, totalAvailable * slice.fraction);
      final paint = Paint()
        ..color = slice.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(rect, startAngle, sweep, false, paint);
      startAngle += sweep + gapRadians;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutRingPainter oldDelegate) {
    return oldDelegate.slices != slices || oldDelegate.trackColor != trackColor;
  }
}

class _DayBarItem extends StatelessWidget {
  const _DayBarItem({
    required this.day,
    required this.maxMs,
    required this.selected,
    required this.overGoal,
    required this.onTap,
  });

  final ScreenTimeDailyTotal day;
  final int maxMs;
  final bool selected;
  final bool overGoal;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ns = context.nsColors;
    const trackHeight = 76.0;
    final isFuture = day.isFuture;
    final ratio =
        !isFuture && maxMs > 0 ? (day.totalMs / maxMs).clamp(0.0, 1.0) : 0.0;
    final barHeight = isFuture
        ? 0.0
        : (day.totalMs <= 0 ? 6.0 : math.max(10.0, ratio * trackHeight));
    final activeColor = overGoal ? ns.redInk : ns.accentPrimary;

    final barContent = Column(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Container(
          width: 12,
          height: trackHeight,
          decoration: BoxDecoration(
            color: isFuture
                ? ns.surfaceInput.withValues(alpha: 0.35)
                : ns.surfaceInput,
            borderRadius: BorderRadius.circular(999),
          ),
          alignment: Alignment.bottomCenter,
          child: isFuture
              ? const SizedBox.shrink()
              : AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  width: 12,
                  height: barHeight,
                  decoration: BoxDecoration(
                    color: selected
                        ? activeColor
                        : (day.totalMs > 0
                            ? activeColor.withValues(alpha: 0.34)
                            : ns.borderHighlight.withValues(alpha: 0.45)),
                    borderRadius: BorderRadius.circular(999),
                    boxShadow: selected && ns.isDark
                        ? [
                            BoxShadow(
                              color: ns.accentGlow,
                              blurRadius: 10,
                            ),
                          ]
                        : null,
                  ),
                ),
        ),
        const SizedBox(height: 5),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            day.label,
            maxLines: 1,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: isFuture
                  ? ns.inkTertiary.withValues(alpha: 0.45)
                  : (selected ? activeColor : ns.inkSecondary),
            ),
          ),
        ),
      ],
    );

    if (isFuture || onTap == null) {
      return barContent;
    }

    final mins = day.totalMs ~/ 60000;
    final hrs = mins ~/ 60;
    final remMins = mins % 60;
    final tipDuration = day.totalMs <= 0
        ? '0m'
        : (hrs > 0
            ? (remMins > 0 ? '${hrs}h ${remMins}m' : '${hrs}h')
            : '${mins}m');

    return Tooltip(
      message: '${day.label}: $tipDuration',
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: barContent,
      ),
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.decoration,
    required this.icon,
    required this.iconColor,
    required this.value,
    required this.label,
    this.onTap,
  });

  final BoxDecoration decoration;
  final IconData icon;
  final Color iconColor;
  final String value;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(20),
      child: Ink(
        decoration: decoration,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(icon, size: 18, color: iconColor),
                    const Spacer(),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 16,
                      color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  value,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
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

class _FeaturePoint extends StatelessWidget {
  const _FeaturePoint({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Icon(icon, size: 16, color: color),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                subtitle,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DetailStatPill extends StatelessWidget {
  const _DetailStatPill({
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _StepHintRow extends StatelessWidget {
  const _StepHintRow({
    required this.step,
    required this.text,
  });

  final String step;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 18,
          height: 18,
          margin: const EdgeInsets.only(top: 1),
          decoration: BoxDecoration(
            color: cs.primaryContainer,
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Text(
            step,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              color: cs.primary,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.bodySmall?.copyWith(
              color: cs.onSurfaceVariant,
              height: 1.38,
            ),
          ),
        ),
      ],
    );
  }
}
