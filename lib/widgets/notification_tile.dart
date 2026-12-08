import 'package:flutter/material.dart';

import '../models/notification_models.dart';
import '../services/notistar_bridge.dart';
import '../utils/formatters.dart';
import '../utils/search_matcher.dart';
import 'app_icon_avatar.dart';

class NotificationTile extends StatelessWidget {
  const NotificationTile({
    super.key,
    required this.api,
    required this.record,
    required this.onTap,
    required this.onToggleStar,
    this.onLongPress,
    this.highlightTerms = const [],
    this.margin,
  });

  final NotistarApi api;
  final NotificationRecord record;
  final VoidCallback onTap;
  final VoidCallback onToggleStar;
  final VoidCallback? onLongPress;
  final List<String> highlightTerms;
  final EdgeInsetsGeometry? margin;

  bool _isGenericDeletedPlaceholder(String body) {
    final lower = body.trim().toLowerCase();
    return lower == 'this message was deleted' ||
        lower == 'you deleted this message' ||
        lower == 'this message has been deleted' ||
        lower == 'message was deleted' ||
        lower == 'message has been deleted';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final body = record.displayBody;
    final isDark = theme.brightness == Brightness.dark;
    final highlightBg =
        cs.primaryContainer.withValues(alpha: isDark ? 0.85 : 0.95);
    final highlightFg = cs.onPrimaryContainer;

    final hasRecoveredDelete = record.isDeletedNotice &&
        record.deletedOriginalText != null &&
        record.deletedOriginalText!.trim().isNotEmpty;
    final showBody =
        body.isNotEmpty && !(hasRecoveredDelete && _isGenericDeletedPlaceholder(body));

    final cardBg = cs.surface;
    final borderColor = record.isStarred
        ? Colors.amber.withValues(alpha: 0.72)
        : cs.outlineVariant.withValues(alpha: isDark ? 0.85 : 0.9);

    final statusBadge = _resolveStatusBadge(cs, isDark);

    return Container(
      margin: margin ?? const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          width: record.isStarred ? 1.1 : 0.85,
          color: borderColor,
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
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(15, 13, 12, 13),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      AppIconAvatar(
                        api: api,
                        packageName: record.packageName,
                        appName: record.appName,
                        size: 40,
                      ),
                      if (record.isDeletedNotice)
                        Positioned(
                          right: -2,
                          bottom: -2,
                          child: Container(
                            width: 11,
                            height: 11,
                            decoration: BoxDecoration(
                              color: Colors.redAccent,
                              shape: BoxShape.circle,
                              border: Border.all(color: cardBg, width: 1.5),
                            ),
                          ),
                        ),
                    ],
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
                                    style:
                                        theme.textTheme.labelMedium?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      color: cs.onSurface,
                                    ),
                                  ),
                                ),
                                if (statusBadge != null) ...[
                                  const SizedBox(width: 6),
                                  statusBadge,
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
                      const SizedBox(height: 2),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: buildHighlightedText(
                              record.conversationTitle != null &&
                                      record.conversationTitle!.isNotEmpty &&
                                      record.conversationTitle !=
                                          record.displayTitle
                                  ? '${record.conversationTitle} • ${record.displayTitle}'
                                  : record.displayTitle,
                              highlightTerms,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.2,
                                height: 1.25,
                              ),
                              highlightBg: highlightBg,
                              highlightFg: highlightFg,
                            ),
                          ),
                          IconButton(
                            onPressed: onToggleStar,
                            tooltip: record.isStarred ? 'Unstar' : 'Star',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 28,
                              minHeight: 28,
                            ),
                            visualDensity: VisualDensity.compact,
                            icon: Icon(
                              record.isStarred
                                  ? Icons.star_rounded
                                  : Icons.star_outline_rounded,
                              size: 20,
                              color: record.isStarred
                                  ? Colors.amber.shade600
                                  : cs.onSurfaceVariant.withValues(alpha: 0.75),
                            ),
                          ),
                        ],
                      ),
                      if (showBody) ...[
                        const SizedBox(height: 1),
                        buildHighlightedText(
                          body,
                          highlightTerms,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: cs.onSurfaceVariant,
                            fontSize: 13.5,
                            height: 1.42,
                          ),
                          highlightBg: highlightBg,
                          highlightFg: highlightFg,
                        ),
                      ],
                      if (hasRecoveredDelete) ...[
                        const SizedBox(height: 7),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: isDark
                                ? const Color(0xFF2B161A)
                                : const Color(0xFFFFF3F2),
                            borderRadius: BorderRadius.circular(11),
                            border: Border.all(
                              color: Colors.redAccent.withValues(
                                alpha: isDark ? 0.45 : 0.25,
                              ),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Original deleted message:',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: isDark
                                      ? Colors.red.shade200
                                      : const Color(0xFF8C2424),
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              buildHighlightedText(
                                record.deletedOriginalText!.trim(),
                                highlightTerms,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: cs.onSurface,
                                  fontSize: 13.5,
                                  height: 1.32,
                                ),
                                highlightBg: highlightBg,
                                highlightFg: highlightFg,
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (record.callDurationMs != null &&
                          record.removedAt != null) ...[
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: isDark
                                ? Colors.green.withValues(alpha: 0.16)
                                : const Color(0xFFE7F6EC),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.call_end_rounded,
                                size: 12,
                                color: isDark
                                    ? Colors.green.shade300
                                    : const Color(0xFF1E7E45),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'Ended ${formatTimeHm(record.removedAt!)} • ${formatDurationMs(record.callDurationMs!)}',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: isDark
                                      ? Colors.green.shade300
                                      : const Color(0xFF1E7E45),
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
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget? _resolveStatusBadge(ColorScheme cs, bool isDark) {
    if (record.isDeletedNotice) {
      return _SmallTag(
        label: 'Deleted',
        fg: isDark ? Colors.red.shade200 : const Color(0xFFB3261E),
        bg: isDark
            ? Colors.redAccent.withValues(alpha: 0.22)
            : const Color(0xFFFDECEC),
      );
    }
    if (record.isCall) {
      if (record.isMissedOrUnansweredCall) {
        final label = record.channelId == 'call_outgoing_unanswered'
            ? 'No answer'
            : (record.channelId == 'call_rejected' ? 'Rejected' : 'Missed');
        final isWarn = record.channelId == 'call_outgoing_unanswered';
        return _SmallTag(
          label: label,
          fg: isWarn
              ? (isDark ? Colors.orange.shade200 : const Color(0xFFA95800))
              : (isDark ? Colors.red.shade200 : const Color(0xFFB3261E)),
          bg: isWarn
              ? (isDark
                  ? Colors.orange.withValues(alpha: 0.22)
                  : const Color(0xFFFFF3E0))
              : (isDark
                  ? Colors.redAccent.withValues(alpha: 0.22)
                  : const Color(0xFFFDECEC)),
        );
      }
      return _SmallTag(
        label: 'Call',
        fg: isDark ? Colors.green.shade200 : const Color(0xFF1E7E45),
        bg: isDark
            ? Colors.green.withValues(alpha: 0.20)
            : const Color(0xFFE7F6EC),
      );
    }
    if (record.isSystemUi) {
      return _SmallTag(
        label: 'System UI',
        fg: isDark ? cs.secondary : const Color(0xFF3E5066),
        bg: isDark
            ? cs.secondaryContainer.withValues(alpha: 0.45)
            : const Color(0xFFECEEF8),
      );
    }
    if (record.isOngoing) {
      return _SmallTag(
        label: 'Ongoing',
        fg: isDark ? const Color(0xFFB0C4DE) : const Color(0xFF475467),
        bg: isDark ? const Color(0xFF232B3A) : const Color(0xFFEDF0F7),
      );
    }
    return null;
  }
}

class _SmallTag extends StatelessWidget {
  const _SmallTag({
    required this.label,
    required this.fg,
    required this.bg,
  });

  final String label;
  final Color fg;
  final Color bg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}
