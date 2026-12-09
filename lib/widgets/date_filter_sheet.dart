import 'package:flutter/material.dart';

import '../theme/notistar_theme.dart';
import '../utils/formatters.dart';

class DateFilterSelection {
  const DateFilterSelection({
    required this.timePreset,
    this.customRange,
  });

  final String timePreset; // 'any', 'today', '7d', '30d', 'custom'
  final DateTimeRange? customRange;
}

class DateFilterSheet extends StatefulWidget {
  const DateFilterSheet({
    super.key,
    required this.initialPreset,
    this.initialRange,
    this.oldestAt,
  });

  final String initialPreset;
  final DateTimeRange? initialRange;
  final int? oldestAt;

  @override
  State<DateFilterSheet> createState() => _DateFilterSheetState();
}

class _DateFilterSheetState extends State<DateFilterSheet> {
  late bool _isRangeMode;
  late DateTime _singleDate;
  late DateTime _rangeStart;
  late DateTime _rangeEnd;
  bool _pickingStart = true;

  DateTime get _todayDate {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  DateTime get _firstDate {
    final today = _todayDate;
    if (widget.oldestAt == null) {
      return today.subtract(const Duration(days: 365));
    }
    final oldest = DateTime.fromMillisecondsSinceEpoch(widget.oldestAt!);
    final normalized = DateTime(oldest.year, oldest.month, oldest.day);
    return normalized.isAfter(today) ? today : normalized;
  }

  DateTime _clamp(DateTime d) {
    final n = DateTime(d.year, d.month, d.day);
    if (n.isBefore(_firstDate)) return _firstDate;
    if (n.isAfter(_todayDate)) return _todayDate;
    return n;
  }

  @override
  void initState() {
    super.initState();
    final r = widget.initialRange;
    if (r != null) {
      final start = _clamp(r.start);
      final end = _clamp(r.end);
      _isRangeMode = start != end;
      _singleDate = start;
      _rangeStart = start;
      _rangeEnd = end.isBefore(start) ? start : end;
    } else {
      _isRangeMode = false;
      _singleDate = _todayDate;
      _rangeStart = _clamp(_todayDate.subtract(const Duration(days: 6)));
      _rangeEnd = _todayDate;
    }
  }

  String _formatShortDate(DateTime d) =>
      formatDayHeader(DateTime(d.year, d.month, d.day, 12).millisecondsSinceEpoch);

  void _onCalendarDateSelected(DateTime date) {
    final picked = _clamp(date);
    setState(() {
      if (!_isRangeMode) {
        _singleDate = picked;
        return;
      }
      if (_pickingStart) {
        _rangeStart = picked;
        if (_rangeEnd.isBefore(_rangeStart)) {
          _rangeEnd = _rangeStart;
        }
        _pickingStart = false;
      } else {
        if (picked.isBefore(_rangeStart)) {
          _rangeEnd = _rangeStart;
          _rangeStart = picked;
        } else {
          _rangeEnd = picked;
        }
      }
    });
  }

  void _applyPreset(String preset) {
    if (preset == 'yesterday') {
      final y = _clamp(_todayDate.subtract(const Duration(days: 1)));
      Navigator.of(context).pop(
        DateFilterSelection(
          timePreset: 'custom',
          customRange: DateTimeRange(start: y, end: y),
        ),
      );
      return;
    }
    Navigator.of(context).pop(DateFilterSelection(timePreset: preset));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final hasActiveDate = widget.initialPreset != 'any';
    final dayCount = _rangeEnd.difference(_rangeStart).inDays + 1;

    final selectedCalendarDate = !_isRangeMode
        ? _singleDate
        : (_pickingStart ? _rangeStart : _rangeEnd);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 16),
        child: SingleChildScrollView(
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
              const SizedBox(height: 14),
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: cs.primaryContainer,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(
                      Icons.calendar_month_rounded,
                      size: 20,
                      color: cs.primary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Filter by Date',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.2,
                          ),
                        ),
                        Text(
                          _isRangeMode
                              ? 'Pick start and end dates ($dayCount ${dayCount == 1 ? "day" : "days"})'
                              : 'Choose a single day or quick preset',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (hasActiveDate)
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(
                        const DateFilterSelection(timePreset: 'any'),
                      ),
                      child: const Text('Clear'),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              // Quick preset pills
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _QuickDatePill(
                    label: 'Yesterday',
                    selected: false,
                    onTap: () => _applyPreset('yesterday'),
                  ),
                  _QuickDatePill(
                    label: 'Last 7 days',
                    selected: widget.initialPreset == '7d',
                    onTap: () => _applyPreset('7d'),
                  ),
                  _QuickDatePill(
                    label: 'Last 30 days',
                    selected: widget.initialPreset == '30d',
                    onTap: () => _applyPreset('30d'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              // Segmented Single day / Custom range toggle
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: cs.outlineVariant.withValues(alpha: isDark ? 0.7 : 0.8),
                    width: 0.85,
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: _ModeTabButton(
                        label: 'Single day',
                        selected: !_isRangeMode,
                        onTap: () => setState(() => _isRangeMode = false),
                      ),
                    ),
                    Expanded(
                      child: _ModeTabButton(
                        label: 'Custom range',
                        selected: _isRangeMode,
                        onTap: () => setState(() {
                          _isRangeMode = true;
                          _pickingStart = true;
                        }),
                      ),
                    ),
                  ],
                ),
              ),
              if (_isRangeMode) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _RangeEndpointCard(
                        caption: 'From',
                        value: _formatShortDate(_rangeStart),
                        active: _pickingStart,
                        onTap: () => setState(() => _pickingStart = true),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Icon(
                        Icons.arrow_forward_rounded,
                        size: 16,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    Expanded(
                      child: _RangeEndpointCard(
                        caption: 'To',
                        value: _formatShortDate(_rangeEnd),
                        active: !_pickingStart,
                        onTap: () => setState(() => _pickingStart = false),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              Container(
                decoration: BoxDecoration(
                  color: context.nsColors.surfaceInput,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: context.nsColors.borderHairline,
                    width: 1,
                  ),
                ),
                child: Theme(
                  data: theme.copyWith(
                    colorScheme: cs.copyWith(surface: Colors.transparent),
                  ),
                  child: CalendarDatePicker(
                    key: ValueKey<String>(
                      'cal_${_isRangeMode}_${_pickingStart}_${selectedCalendarDate.millisecondsSinceEpoch}',
                    ),
                    initialDate: selectedCalendarDate,
                    firstDate: _firstDate,
                    lastDate: _todayDate,
                    onDateChanged: _onCalendarDateSelected,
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
                        backgroundColor: context.nsColors.surfaceInput,
                        foregroundColor: context.nsColors.inkPrimary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                        ),
                        side: BorderSide(color: context.nsColors.borderHairline),
                      ),
                      onPressed: () => Navigator.of(context).pop(),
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
                        gradient: context.nsColors.primaryCtaGradient,
                        borderRadius: BorderRadius.circular(999),
                        boxShadow: [
                          BoxShadow(
                            color: context.nsColors.accentGlow,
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
                          onTap: () {
                            final range = _isRangeMode
                                ? DateTimeRange(start: _rangeStart, end: _rangeEnd)
                                : DateTimeRange(start: _singleDate, end: _singleDate);
                            Navigator.of(context).pop(
                              DateFilterSelection(
                                timePreset: 'custom',
                                customRange: range,
                              ),
                            );
                          },
                          child: Center(
                            child: Text(
                              _isRangeMode
                                  ? 'Apply ${_formatShortDate(_rangeStart)} – ${_formatShortDate(_rangeEnd)}'
                                  : 'Show ${_formatShortDate(_singleDate)}',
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
      ),
    );
  }
}

class _QuickDatePill extends StatelessWidget {
  const _QuickDatePill({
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
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      labelStyle: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
        color: selected ? Colors.white : cs.onSurface,
      ),
      onSelected: (_) => onTap(),
    );
  }
}

class _ModeTabButton extends StatelessWidget {
  const _ModeTabButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: selected ? cs.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          boxShadow: selected && !isDark
              ? [
                  BoxShadow(
                    color: const Color(0xFF0F172A).withValues(alpha: 0.06),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
            color: selected ? cs.onSurface : cs.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _RangeEndpointCard extends StatelessWidget {
  const _RangeEndpointCard({
    required this.caption,
    required this.value,
    required this.active,
    required this.onTap,
  });

  final String caption;
  final String value;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: active ? cs.primaryContainer.withValues(alpha: 0.45) : cs.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: active ? cs.primary : cs.outlineVariant,
          width: active ? 1.3 : 0.85,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                caption,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: active ? cs.primary : cs.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: cs.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
