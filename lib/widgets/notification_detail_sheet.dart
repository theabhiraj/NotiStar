import 'package:flutter/material.dart';

import '../models/notification_models.dart';
import '../services/notistar_bridge.dart';
import '../utils/formatters.dart';
import 'app_icon_avatar.dart';

class NotificationDetailSheet extends StatelessWidget {
  const NotificationDetailSheet({
    super.key,
    required this.api,
    required this.record,
    required this.isPackageIgnored,
    required this.onToggleStar,
    required this.onFilterByApp,
    required this.onToggleIgnoreApp,
    this.onViewPersonCallHistory,
  });

  final NotistarApi api;
  final NotificationRecord record;
  final bool isPackageIgnored;
  final VoidCallback onToggleStar;
  final VoidCallback onFilterByApp;
  final VoidCallback onToggleIgnoreApp;
  final VoidCallback? onViewPersonCallHistory;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final body = record.displayBody;

    return SafeArea(
      child: DraggableScrollableSheet(
        initialChildSize: 0.62,
        minChildSize: 0.4,
        maxChildSize: 0.92,
        expand: false,
        builder: (context, scrollController) {
          return Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: cs.outlineVariant,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Expanded(
                child: ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
                  children: [
                    Row(
                      children: [
                        AppIconAvatar(
                          api: api,
                          packageName: record.packageName,
                          appName: record.appName,
                          size: 46,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                record.appName,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                record.packageName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'All from app',
                          visualDensity: VisualDensity.compact,
                          onPressed: () {
                            Navigator.of(context).pop();
                            onFilterByApp();
                          },
                          icon: Icon(
                            Icons.filter_list_rounded,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                        IconButton(
                          tooltip: isPackageIgnored ? 'Unmute app' : 'Mute app',
                          visualDensity: VisualDensity.compact,
                          onPressed: () {
                            Navigator.of(context).pop();
                            onToggleIgnoreApp();
                          },
                          icon: Icon(
                            isPackageIgnored
                                ? Icons.notifications_active_rounded
                                : Icons.notifications_off_outlined,
                            color: isPackageIgnored
                                ? cs.primary
                                : cs.onSurfaceVariant,
                          ),
                        ),
                        IconButton(
                          tooltip: record.isStarred ? 'Unstar' : 'Star',
                          visualDensity: VisualDensity.compact,
                          onPressed: () {
                            Navigator.of(context).pop();
                            onToggleStar();
                          },
                          icon: Icon(
                            record.isStarred
                                ? Icons.star_rounded
                                : Icons.star_outline_rounded,
                            color: record.isStarred
                                ? Colors.amber.shade600
                                : cs.onSurfaceVariant,
                            size: 26,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    SelectableText(
                      record.displayTitle,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                      ),
                    ),
                    if (record.isDeletedNotice &&
                        record.deletedOriginalText != null &&
                        record.deletedOriginalText!.trim().isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.redAccent.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: Colors.redAccent.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.restore_from_trash_rounded,
                                  size: 18,
                                  color: Colors.redAccent,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  'Recovered Deleted Message',
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    color: Colors.redAccent,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            SelectableText(
                              record.deletedOriginalText!.trim(),
                              style: theme.textTheme.bodyLarge?.copyWith(
                                height: 1.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (body.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: cs.outlineVariant.withValues(alpha: 0.4),
                          ),
                        ),
                        child: SelectableText(
                          body,
                          style: theme.textTheme.bodyLarge?.copyWith(height: 1.5),
                        ),
                      ),
                    ],
                    if (record.subText != null || record.summaryText != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        [record.subText, record.summaryText]
                            .where((s) => s != null && s.isNotEmpty)
                            .join(' • '),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (onViewPersonCallHistory != null) ...[
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: () {
                          Navigator.of(context).pop();
                          onViewPersonCallHistory!();
                        },
                        icon: const Icon(Icons.history_rounded, size: 18),
                        label: Text('Call history • ${record.displayTitle}'),
                      ),
                    ],
                    const SizedBox(height: 20),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: cs.outlineVariant.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Column(
                        children: [
                          _MetaRow(
                            label: 'Captured',
                            value: formatFullDateTime(record.capturedAt),
                          ),
                          _MetaRow(
                            label: 'Posted',
                            value: formatFullDateTime(record.postedAt),
                          ),
                          if (record.removedAt != null)
                            _MetaRow(
                              label: record.isAnsweredCall ? 'Ended' : 'Dismissed',
                              value: formatFullDateTime(record.removedAt!),
                            ),
                          if (record.callDurationMs != null)
                            _MetaRow(
                              label: 'Duration',
                              value: formatDurationMs(record.callDurationMs!),
                            ),
                          if (record.channelId != null)
                            _MetaRow(label: 'Channel', value: record.channelId!),
                          if (record.category != null)
                            _MetaRow(label: 'Category', value: record.category!),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _MetaRow extends StatelessWidget {
  const _MetaRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 88,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
