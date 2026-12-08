import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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

  Future<void> _copyMessage(BuildContext context, String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Copied to clipboard')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final body = record.displayBody;
    final pillFill = cs.surfaceContainerHighest;
    final messageFill = isDark
        ? (record.isDeletedNotice
            ? const Color(0xFF2B161A)
            : const Color(0xFF15271E))
        : (record.isDeletedNotice
            ? const Color(0xFFFFF3F2)
            : const Color(0xFFE7F5EC));

    final hasRecoveredDelete = record.isDeletedNotice &&
        record.deletedOriginalText != null &&
        record.deletedOriginalText!.trim().isNotEmpty;

    final copyPayload = [
      record.displayTitle,
      if (hasRecoveredDelete) record.deletedOriginalText!.trim(),
      if (body.isNotEmpty) body,
    ].join('\n');

    return SafeArea(
      child: DraggableScrollableSheet(
        initialChildSize: 0.64,
        minChildSize: 0.42,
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
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                  children: [
                    Row(
                      children: [
                        AppIconAvatar(
                          api: api,
                          packageName: record.packageName,
                          appName: record.appName,
                          size: 42,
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
                        _CircleActionButton(
                          tooltip: 'All from app',
                          fill: pillFill,
                          icon: Icon(
                            Icons.filter_list_rounded,
                            size: 19,
                            color: cs.onSurface,
                          ),
                          onPressed: () {
                            Navigator.of(context).pop();
                            onFilterByApp();
                          },
                        ),
                        const SizedBox(width: 6),
                        _CircleActionButton(
                          tooltip:
                              isPackageIgnored ? 'Unmute app' : 'Mute app',
                          fill: pillFill,
                          icon: Icon(
                            isPackageIgnored
                                ? Icons.notifications_active_rounded
                                : Icons.notifications_off_outlined,
                            size: 19,
                            color: isPackageIgnored
                                ? cs.primary
                                : cs.onSurface,
                          ),
                          onPressed: () {
                            Navigator.of(context).pop();
                            onToggleIgnoreApp();
                          },
                        ),
                        const SizedBox(width: 6),
                        _CircleActionButton(
                          tooltip: record.isStarred ? 'Unstar' : 'Star',
                          fill: pillFill,
                          icon: Icon(
                            record.isStarred
                                ? Icons.star_rounded
                                : Icons.star_outline_rounded,
                            size: 20,
                            color: record.isStarred
                                ? Colors.amber.shade600
                                : cs.onSurface,
                          ),
                          onPressed: () {
                            Navigator.of(context).pop();
                            onToggleStar();
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
                      decoration: BoxDecoration(
                        color: messageFill,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SelectableText(
                                  record.displayTitle,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                if (body.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  SelectableText(
                                    body,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      height: 1.4,
                                      color: cs.onSurface,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Copy message',
                            icon: Icon(
                              Icons.copy_rounded,
                              size: 18,
                              color: cs.onSurfaceVariant,
                            ),
                            onPressed: () => _copyMessage(context, copyPayload),
                          ),
                        ],
                      ),
                    ),
                    if (hasRecoveredDelete) ...[
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF2B161A)
                              : const Color(0xFFFFF3F2),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: Colors.redAccent.withValues(alpha: 0.35),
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
                            const SizedBox(height: 6),
                            SelectableText(
                              record.deletedOriginalText!.trim(),
                              style: theme.textTheme.bodyLarge?.copyWith(
                                height: 1.45,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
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
                    const SizedBox(height: 16),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Column(
                        children: [
                          _MetaRow(
                            icon: Icons.calendar_today_outlined,
                            label: 'Captured',
                            value: formatFullDateTime(record.capturedAt),
                          ),
                          _MetaRow(
                            icon: Icons.schedule_rounded,
                            label: 'Posted',
                            value: formatFullDateTime(record.postedAt),
                          ),
                          if (record.removedAt != null)
                            _MetaRow(
                              icon: Icons.check_circle_outline_rounded,
                              label: record.isAnsweredCall
                                  ? 'Ended'
                                  : 'Dismissed',
                              value: formatFullDateTime(record.removedAt!),
                            ),
                          if (record.callDurationMs != null)
                            _MetaRow(
                              icon: Icons.call_outlined,
                              label: 'Duration',
                              value: formatDurationMs(record.callDurationMs!),
                            ),
                          if (record.channelId != null)
                            _MetaRow(
                              icon: Icons.chat_bubble_outline_rounded,
                              label: 'Channel',
                              value: record.channelId!,
                            ),
                          if (record.category != null)
                            _MetaRow(
                              icon: Icons.label_outline_rounded,
                              label: 'Category',
                              value: record.category!,
                            ),
                        ],
                      ),
                    ),
                    if (onViewPersonCallHistory != null) ...[
                      const SizedBox(height: 16),
                      Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: cs.outlineVariant.withValues(alpha: 0.45),
                          ),
                        ),
                        child: ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18),
                          ),
                          leading: Icon(Icons.call_rounded, color: cs.primary),
                          title: Text(
                            'Call history • ${record.displayTitle}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          trailing: Icon(
                            Icons.chevron_right_rounded,
                            color: cs.onSurfaceVariant,
                          ),
                          onTap: () {
                            Navigator.of(context).pop();
                            onViewPersonCallHistory!();
                          },
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          backgroundColor: pillFill,
                          foregroundColor: cs.onSurface,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                        ),
                        onPressed: () {
                          Navigator.of(context).pop();
                          onFilterByApp();
                        },
                        icon: const Icon(Icons.filter_list_rounded, size: 18),
                        label: const Text(
                          'All from this app',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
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

class _CircleActionButton extends StatelessWidget {
  const _CircleActionButton({
    required this.tooltip,
    required this.fill,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final Color fill;
  final Widget icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: fill,
      shape: const CircleBorder(),
      child: IconButton(
        tooltip: tooltip,
        constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
        padding: EdgeInsets.zero,
        visualDensity: VisualDensity.compact,
        icon: icon,
        onPressed: onPressed,
      ),
    );
  }
}

class _MetaRow extends StatelessWidget {
  const _MetaRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Icon(icon, size: 17, color: cs.onSurfaceVariant),
          const SizedBox(width: 10),
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: cs.onSurfaceVariant,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: SelectableText(
              value,
              textAlign: TextAlign.right,
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
