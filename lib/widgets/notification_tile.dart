import 'package:flutter/material.dart';

import '../models/notification_models.dart';
import '../services/notistar_bridge.dart';
import '../utils/formatters.dart';
import 'app_icon_avatar.dart';

class NotificationTile extends StatelessWidget {
  const NotificationTile({
    super.key,
    required this.api,
    required this.record,
    required this.onTap,
    required this.onToggleStar,
    this.onLongPress,
    this.selectionMode = false,
    this.isSelected = false,
  });

  final NotistarApi api;
  final NotificationRecord record;
  final VoidCallback onTap;
  final VoidCallback onToggleStar;
  final VoidCallback? onLongPress;
  final bool selectionMode;
  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final body = record.displayBody;
    final isDark = theme.brightness == Brightness.dark;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      elevation: 0,
      color: isSelected
          ? cs.primaryContainer.withValues(alpha: 0.4)
          : (isDark ? const Color(0xFF171A24) : Colors.white),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          width: isSelected ? 1.6 : 1.0,
          color: isSelected
              ? cs.primary
              : (record.isStarred
                  ? Colors.amber.withValues(alpha: 0.65)
                  : cs.outlineVariant.withValues(alpha: isDark ? 0.35 : 0.55)),
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: AppIconAvatar(
                  api: api,
                  packageName: record.packageName,
                  appName: record.appName,
                  size: 42,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  record.appName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: cs.primary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              if (record.isCall) ...[
                                const SizedBox(width: 6),
                                _SmallTag(
                                  label: record.isMissedOrUnansweredCall
                                      ? (record.channelId == 'call_outgoing_unanswered'
                                          ? 'No answer'
                                          : (record.channelId == 'call_rejected'
                                              ? 'Rejected'
                                              : 'Missed'))
                                      : 'Call',
                                  color: record.isMissedOrUnansweredCall
                                      ? (record.channelId == 'call_outgoing_unanswered'
                                          ? Colors.orange
                                          : Colors.red)
                                      : Colors.green,
                                ),
                              ] else if (record.isSystemUi) ...[
                                const SizedBox(width: 6),
                                _SmallTag(label: 'System UI', color: cs.secondary),
                              ],
                              if (record.isDeletedNotice) ...[
                                const SizedBox(width: 6),
                                const _SmallTag(
                                  label: 'Deleted',
                                  color: Colors.redAccent,
                                ),
                              ],
                              if (record.isOngoing) ...[
                                const SizedBox(width: 6),
                                _SmallTag(label: 'Ongoing', color: cs.tertiary),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          formatRelativeOrTime(record.capturedAt),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: cs.onSurfaceVariant,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      record.conversationTitle != null &&
                              record.conversationTitle!.isNotEmpty &&
                              record.conversationTitle != record.displayTitle
                          ? '${record.conversationTitle} • ${record.displayTitle}'
                          : record.displayTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.1,
                      ),
                    ),
                    if (body.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        body,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: cs.onSurfaceVariant,
                          height: 1.35,
                        ),
                      ),
                    ],
                    if (record.isDeletedNotice &&
                        record.deletedOriginalText != null &&
                        record.deletedOriginalText!.trim().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.redAccent.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: Colors.redAccent.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Original deleted message:',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: Colors.redAccent,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              record.deletedOriginalText!.trim(),
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                height: 1.3,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (record.callDurationMs != null && record.removedAt != null) ...[
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.green.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.call_end_rounded,
                              size: 12,
                              color: Colors.green.shade400,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Ended ${formatTimeHm(record.removedAt!)} • ${formatDurationMs(record.callDurationMs!)}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: Colors.green.shade400,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (selectionMode)
                Padding(
                  padding: const EdgeInsets.only(right: 6, top: 10),
                  child: Icon(
                    isSelected
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    color: isSelected ? cs.primary : cs.onSurfaceVariant,
                  ),
                )
              else
                IconButton(
                  onPressed: onToggleStar,
                  tooltip: record.isStarred ? 'Unstar' : 'Star',
                  icon: Icon(
                    record.isStarred
                        ? Icons.star_rounded
                        : Icons.star_outline_rounded,
                    color: record.isStarred
                        ? Colors.amber.shade600
                        : cs.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SmallTag extends StatelessWidget {
  const _SmallTag({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}
