import 'package:flutter/material.dart';

import '../models/notification_models.dart';
import '../services/notistar_bridge.dart';
import '../utils/formatters.dart';
import 'app_icon_avatar.dart';

class AdvancedSearchSheet extends StatefulWidget {
  const AdvancedSearchSheet({
    super.key,
    required this.api,
    required this.initial,
    required this.apps,
    this.oldestAt,
  });

  final NotistarApi api;
  final FeedSearchFilters initial;
  final List<AppSummary> apps;
  final int? oldestAt;

  @override
  State<AdvancedSearchSheet> createState() => _AdvancedSearchSheetState();
}

class _AdvancedSearchSheetState extends State<AdvancedSearchSheet> {
  late FeedSearchFilters _draft;
  late TextEditingController _queryController;

  @override
  void initState() {
    super.initState();
    _draft = widget.initial;
    _queryController = TextEditingController(text: widget.initial.query);
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  Future<void> _pickCustomRange() async {
    final now = DateTime.now();
    final rawFirst = widget.oldestAt != null
        ? DateTime.fromMillisecondsSinceEpoch(widget.oldestAt!)
        : now.subtract(const Duration(days: 365));
    final firstDate = rawFirst.isAfter(now) ? now : rawFirst;

    DateTimeRange? initialRange = _draft.customRange;
    if (initialRange != null) {
      final start = initialRange.start.isBefore(firstDate)
          ? firstDate
          : initialRange.start;
      final end = initialRange.end.isAfter(now) ? now : initialRange.end;
      initialRange = DateTimeRange(
        start: start.isAfter(end) ? end : start,
        end: end,
      );
    }

    final picked = await showDateRangePicker(
      context: context,
      firstDate: firstDate,
      lastDate: now,
      initialDateRange: initialRange,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _draft = _draft.copyWith(
        timePreset: 'custom',
        customRange: picked,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final fieldFill = cs.surfaceContainerHighest;

    return DraggableScrollableSheet(
      initialChildSize: 0.78,
      minChildSize: 0.5,
      maxChildSize: 0.94,
      expand: false,
      builder: (ctx, scrollController) {
        return Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: cs.outlineVariant,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 16, 8),
              child: Row(
                children: [
                  Text(
                    'Filter & Search',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () {
                      _queryController.clear();
                      setState(() => _draft = FeedSearchFilters.empty);
                    },
                    child: const Text('Reset'),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView(
                controller: scrollController,
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: fieldFill,
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(
                        color: cs.outlineVariant
                            .withValues(alpha: isDark ? 0.45 : 0.65),
                        width: 0.8,
                      ),
                    ),
                    child: TextField(
                      controller: _queryController,
                      style: TextStyle(color: cs.onSurface, fontSize: 14.5),
                      onChanged: (v) =>
                          setState(() => _draft = _draft.copyWith(query: v)),
                      decoration: InputDecoration(
                        hintText: 'Keywords, "phrase", -exclude...',
                        hintStyle: TextStyle(color: cs.onSurfaceVariant),
                        prefixIcon: Icon(
                          Icons.search_rounded,
                          color: cs.onSurfaceVariant,
                        ),
                        suffixIcon: _draft.query.isNotEmpty
                            ? IconButton(
                                icon: Icon(
                                  Icons.close_rounded,
                                  size: 20,
                                  color: cs.onSurfaceVariant,
                                ),
                                onPressed: () {
                                  _queryController.clear();
                                  setState(
                                    () => _draft = _draft.copyWith(query: ''),
                                  );
                                },
                              )
                            : null,
                        border: InputBorder.none,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  const _SheetSectionTitle(title: 'Type'),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final entry in const [
                        ('all', 'All'),
                        ('calls', 'Calls'),
                        ('deleted', 'Deleted'),
                      ])
                        ChoiceChip(
                          label: Text(entry.$2),
                          selected: _draft.filterMode == entry.$1,
                          onSelected: (_) => setState(
                            () =>
                                _draft = _draft.copyWith(filterMode: entry.$1),
                          ),
                        ),
                      FilterChip(
                        avatar: Icon(
                          Icons.star_rounded,
                          size: 16,
                          color: _draft.starredOnly
                              ? Colors.white
                              : Colors.amber.shade600,
                        ),
                        label: const Text('Starred only'),
                        selected: _draft.starredOnly,
                        onSelected: (v) => setState(
                          () => _draft = _draft.copyWith(starredOnly: v),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  const _SheetSectionTitle(title: 'Time Range'),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final entry in const [
                        ('any', 'Any time'),
                        ('today', 'Today'),
                        ('7d', 'Last 7 days'),
                        ('30d', 'Last 30 days'),
                      ])
                        ChoiceChip(
                          label: Text(entry.$2),
                          selected: _draft.timePreset == entry.$1,
                          onSelected: (_) => setState(
                            () => _draft = _draft.copyWith(
                              timePreset: entry.$1,
                              clearCustomRange: true,
                            ),
                          ),
                        ),
                      ActionChip(
                        avatar: Icon(
                          Icons.date_range_rounded,
                          size: 16,
                          color: _draft.timePreset == 'custom'
                              ? cs.primary
                              : cs.onSurfaceVariant,
                        ),
                        label: Text(
                          _draft.timePreset == 'custom' &&
                                  _draft.customRange != null
                              ? '${formatDayHeader(_draft.customRange!.start.millisecondsSinceEpoch)} – ${formatDayHeader(_draft.customRange!.end.millisecondsSinceEpoch)}'
                              : 'Custom range',
                        ),
                        onPressed: _pickCustomRange,
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  const _SheetSectionTitle(title: 'Sort Order'),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(
                        value: 'newest',
                        icon: Icon(Icons.arrow_downward_rounded, size: 16),
                        label: Text('Newest first'),
                      ),
                      ButtonSegment(
                        value: 'oldest',
                        icon: Icon(Icons.arrow_upward_rounded, size: 16),
                        label: Text('Oldest first'),
                      ),
                    ],
                    selected: {_draft.sortOrder},
                    onSelectionChanged: (sel) => setState(
                      () => _draft = _draft.copyWith(sortOrder: sel.first),
                    ),
                  ),
                  if (widget.apps.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        const _SheetSectionTitle(title: 'Apps'),
                        const Spacer(),
                        if (_draft.selectedPackages.isNotEmpty)
                          TextButton(
                            onPressed: () => setState(
                              () => _draft =
                                  _draft.copyWith(selectedPackages: {}),
                            ),
                            child: Text(
                              'Clear (${_draft.selectedPackages.length})',
                            ),
                          ),
                      ],
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final app in widget.apps)
                          FilterChip(
                            avatar: AppIconAvatar(
                              api: widget.api,
                              packageName: app.packageName,
                              appName: app.appName,
                              size: 18,
                            ),
                            label: Text(app.appName),
                            selected:
                                _draft.selectedPackages.contains(app.packageName),
                            onSelected: (val) {
                              final next =
                                  Set<String>.from(_draft.selectedPackages);
                              if (val) {
                                next.add(app.packageName);
                              } else {
                                next.remove(app.packageName);
                              }
                              setState(
                                () => _draft =
                                    _draft.copyWith(selectedPackages: next),
                              );
                            },
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const Divider(height: 1),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
                child: Row(
                  children: [
                    Expanded(
                      child: FilledButton.tonal(
                        style: FilledButton.styleFrom(
                          backgroundColor: fieldFill,
                          foregroundColor: cs.onSurface,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(22),
                          ),
                        ),
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text(
                          'Cancel',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: cs.primary,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(22),
                          ),
                        ),
                        onPressed: () => Navigator.of(context).pop(_draft),
                        child: const Text(
                          'Apply',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _SheetSectionTitle extends StatelessWidget {
  const _SheetSectionTitle({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
      ),
    );
  }
}
