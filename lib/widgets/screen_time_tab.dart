import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/notification_models.dart';
import '../services/notistar_bridge.dart';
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

  int _computeSevenDayAverageMs() {
    final active =
        widget.report.dailyTotals.where((d) => d.totalMs > 0).toList();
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

  BoxDecoration _cardDecoration(ColorScheme cs, bool isDark) {
    return BoxDecoration(
      color: cs.surface,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(
        color: cs.outlineVariant.withValues(alpha: isDark ? 0.85 : 0.9),
        width: 0.85,
      ),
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
    );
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

    var initial = widget.report.dayStartMs > 0
        ? DateTime.fromMillisecondsSinceEpoch(widget.report.dayStartMs)
        : today;
    initial = DateTime(initial.year, initial.month, initial.day);
    if (initial.isAfter(today)) initial = today;
    if (initial.isBefore(firstDate)) initial = firstDate;

    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: firstDate,
      lastDate: today,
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
    if (totalMs > 0) {
      final topCount = math.min(5, timeSortedApps.length);
      var usedSliceMs = 0;
      for (var i = 0; i < topCount; i++) {
        final app = timeSortedApps[i];
        if (app.durationMs <= 0) continue;
        usedSliceMs += app.durationMs;
        slices.add(_RingSlice(
          label: app.appName,
          fraction: app.durationMs / totalMs,
          color: _colorForIndex(i, isDark),
        ));
      }
      final otherMs = totalMs - usedSliceMs;
      if (otherMs > 0) {
        slices.add(_RingSlice(
          label: 'Other',
          fraction: otherMs / totalMs,
          color: _colorForIndex(5, isDark),
        ));
      }
    }

    final sortedApps = _sortedApps();
    final hasAnyAppLimits = report.apps.any((a) => a.goalMinutes > 0);

    return RefreshIndicator(
      onRefresh: widget.onRefresh,
      child: ListView(
        key: const PageStorageKey<String>('screen_time_list'),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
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
          if (hasAnyAppLimits && !report.appBlockerEnabled) ...[
            const SizedBox(height: 12),
            _buildAppGuardBanner(theme, cs, isDark),
          ],
          const SizedBox(height: 12),
          _buildFocusInsightsCard(theme, cs, isDark),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Row(
              children: [
                Text(
                  'App Usage',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.1,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '(${sortedApps.length})',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: cs.onSurfaceVariant,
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
          const SizedBox(height: 8),
          if (sortedApps.isEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 28),
              decoration: _cardDecoration(cs, isDark),
              child: Column(
                children: [
                  Icon(
                    Icons.hourglass_empty_rounded,
                    size: 36,
                    color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'No foreground app usage recorded for ${_selectedDayTitle().toLowerCase()}',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            )
          else
            Container(
              decoration: _cardDecoration(cs, isDark),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (var i = 0; i < sortedApps.length; i++) ...[
                    _buildAppUsageRow(
                      context: context,
                      theme: theme,
                      cs: cs,
                      isDark: isDark,
                      app: sortedApps[i],
                      color: colorByPkg[sortedApps[i].packageName] ??
                          _colorForIndex(5, isDark),
                      totalMs: totalMs,
                    ),
                    if (i != sortedApps.length - 1)
                      Divider(
                        height: 1,
                        indent: 66,
                        endIndent: 16,
                        color: cs.outlineVariant.withValues(alpha: 0.65),
                      ),
                  ],
                ],
              ),
            ),
        ],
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
            onPressed: widget.onRequestUsageAccess,
            icon: const Icon(Icons.lock_open_rounded, size: 18),
            label: const Text(
              'Enable Usage Access',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(height: 14),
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
                Row(
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 16,
                      color: cs.primary,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Toggle greyed out ("Restricted setting")?',
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: cs.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const _StepHintRow(
                  step: '1',
                  text: 'Tap Enable Usage Access, then tap the greyed toggle once',
                ),
                const SizedBox(height: 6),
                const _StepHintRow(
                  step: '2',
                  text: 'Tap Open App Info → ⋮ (top right) → Allow restricted settings',
                ),
                const SizedBox(height: 6),
                const _StepHintRow(
                  step: '3',
                  text: 'Return to Usage Access and switch NotiStar ON',
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(40),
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
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(40),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          side: BorderSide(color: cs.outlineVariant),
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
                        icon: const Icon(Icons.terminal_rounded, size: 16),
                        label: const Text(
                          'Copy ADB Fix',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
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
    final report = widget.report;
    final dayTitle = _selectedDayTitle();
    final hasAvg = avgMs > 0 && deltaMs.abs() >= 60000;
    final isDown = deltaMs < 0;
    final deltaColor = isDown
        ? (isDark ? Colors.green.shade300 : const Color(0xFF1E7E45))
        : (isDark ? Colors.amber.shade300 : const Color(0xFFB45309));
    final deltaBg = isDown
        ? (isDark ? const Color(0xFF142A1E) : const Color(0xFFE7F6EC))
        : (isDark ? const Color(0xFF2B2112) : const Color(0xFFFEF3C7));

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
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: _cardDecoration(cs, isDark),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: () => _pickAnyDate(context),
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              dayTitle,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.2,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              Icons.calendar_today_rounded,
                              size: 14,
                              color: cs.primary,
                            ),
                          ],
                        ),
                        Text(
                          'Daily overview',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (hasAvg)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: deltaBg,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    '${isDown ? "↓" : "↑"} ${formatScreenTimeMs(deltaMs.abs())} vs avg',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: deltaColor,
                      fontFeatures: _tabular,
                    ),
                  ),
                ),
              const SizedBox(width: 6),
              InkWell(
                onTap: () => _openDailyGoalSheet(context),
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: cs.outlineVariant.withValues(alpha: 0.7),
                      width: 0.75,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.flag_outlined,
                        size: 13,
                        color: hasGoal ? cs.primary : cs.onSurfaceVariant,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        hasGoal ? formatScreenTimeMs(goalMs) : 'Goal',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: hasGoal ? cs.primary : cs.onSurfaceVariant,
                          fontFeatures: _tabular,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: 174,
            height: 174,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CustomPaint(
                  size: const Size(174, 174),
                  painter: _DonutRingPainter(
                    slices: slices,
                    trackColor: cs.surfaceContainerHighest,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _formatStdDuration(report.totalScreenTimeMs),
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.6,
                          color: cs.onSurface,
                          fontFeatures: _tabular,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        hasGoal
                            ? (overGoal
                                ? '+${formatScreenTimeMs(report.totalScreenTimeMs - goalMs)} over goal'
                                : '${formatScreenTimeMs(goalMs - report.totalScreenTimeMs)} left')
                            : 'Screen time',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: overGoal
                              ? (isDark
                                  ? Colors.red.shade300
                                  : const Color(0xFFB3261E))
                              : cs.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                          fontFeatures: _tabular,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (hasGoal) ...[
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: LinearProgressIndicator(
                value: goalFraction,
                minHeight: 6,
                backgroundColor: cs.surfaceContainerHighest,
                valueColor: AlwaysStoppedAnimation<Color>(
                  overGoal
                      ? Colors.redAccent
                      : (goalFraction >= 0.85
                          ? Colors.amber.shade600
                          : cs.primary),
                ),
              ),
            ),
          ],
          if (slices.isNotEmpty) ...[
            const SizedBox(height: 14),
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
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: slice.color,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        slice.label,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: cs.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ],
          if (report.dailyTotals.isNotEmpty) ...[
            const SizedBox(height: 16),
            Divider(
              height: 1,
              color: cs.outlineVariant.withValues(alpha: 0.7),
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 82,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final day in report.dailyTotals)
                    Expanded(
                      child: _DayBarItem(
                        day: day,
                        maxMs: maxDailyMs,
                        selected: day.dayOffset == widget.selectedDayOffset,
                        overGoal: hasGoal && day.totalMs > goalMs,
                        onTap: () => widget.onSelectDayOffset(day.dayOffset),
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
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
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
                        fontWeight: FontWeight.w600,
                        fontFeatures: _tabular,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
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
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: overGoal
                                ? Colors.redAccent.withValues(alpha: 0.14)
                                : cs.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(8),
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
                                    color: isDark
                                        ? Colors.red.shade300
                                        : const Color(0xFFB3261E),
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
                                      ? (isDark
                                          ? Colors.red.shade300
                                          : const Color(0xFFB3261E))
                                      : cs.onSurfaceVariant,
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

  void _openDailyGoalSheet(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final currentMin = widget.report.dailyGoalMinutes;
    const presets = [
      (label: 'No limit', minutes: 0),
      (label: '2h / day', minutes: 120),
      (label: '3h / day', minutes: 180),
      (label: '4h / day', minutes: 240),
      (label: '5h / day', minutes: 300),
      (label: '6h / day', minutes: 360),
    ];

    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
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
              Text(
                'Daily Screen Time Goal',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Set a mindful daily screen time budget to track progress.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in presets)
                    ChoiceChip(
                      label: Text(preset.label),
                      selected: currentMin == preset.minutes,
                      labelStyle: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: currentMin == preset.minutes
                            ? Colors.white
                            : cs.onSurface,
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
            ],
          ),
        ),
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
                              child: Text(
                                'Strict lock (hide 5m snooze)',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ),
                            Switch(
                              value: widget.report.strictLimitMode,
                              onChanged: (val) async {
                                Navigator.of(ctx).pop();
                                await widget.api.setStrictLimitMode(val);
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
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? cs.primary : cs.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? cs.primary : cs.outlineVariant,
            width: 0.85,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : cs.onSurfaceVariant,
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
    const strokeWidth = 14.0;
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
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ratio = maxMs > 0 ? (day.totalMs / maxMs).clamp(0.0, 1.0) : 0.0;
    final barHeight = day.totalMs <= 0 ? 6.0 : math.max(10.0, ratio * 48.0);
    final activeColor = overGoal ? Colors.redAccent : cs.primary;

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            width: 14,
            height: barHeight,
            decoration: BoxDecoration(
              color: selected
                  ? activeColor
                  : (day.totalMs > 0
                      ? activeColor.withValues(alpha: 0.28)
                      : cs.surfaceContainerHighest),
              borderRadius: BorderRadius.circular(7),
            ),
          ),
          const SizedBox(height: 7),
          Text(
            day.label,
            maxLines: 1,
            overflow: TextOverflow.clip,
            style: TextStyle(
              fontSize: 11,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? activeColor : cs.onSurfaceVariant,
            ),
          ),
        ],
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
