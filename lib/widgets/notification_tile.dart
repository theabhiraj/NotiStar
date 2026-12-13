import 'dart:io' show File;

import 'package:flutter/material.dart';

import '../models/notification_models.dart';
import '../services/notistar_bridge.dart';
import '../theme/notistar_theme.dart';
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
    this.onMuteApp,
    this.isAppMuted = false,
    this.showTags = true,
    this.onLongPress,
    this.highlightTerms = const [],
    this.margin,
  });

  final NotistarApi api;
  final NotificationRecord record;
  final VoidCallback onTap;
  final VoidCallback onToggleStar;
  final VoidCallback? onMuteApp;
  final bool isAppMuted;
  final bool showTags;
  final VoidCallback? onLongPress;
  final List<String> highlightTerms;
  final EdgeInsetsGeometry? margin;

  static const _tabular = [FontFeature.tabularFigures()];

  bool _isGenericDeletedPlaceholder(String body) {
    final lower = body.trim().toLowerCase();
    return lower == 'this message was deleted' ||
        lower == 'you deleted this message' ||
        lower == 'this message has been deleted' ||
        lower == 'message was deleted' ||
        lower == 'message has been deleted';
  }

  String _formatCardHeaderTitle(NotificationRecord record) {
    final conv = record.conversationTitle?.trim();
    final main = record.displayTitle;
    if (conv == null || conv.isEmpty || conv == main) return main;
    final lowerMain = main.toLowerCase();
    final lowerConv = conv.toLowerCase();
    if (lowerMain.startsWith('$lowerConv:') ||
        lowerMain.startsWith('$lowerConv ') ||
        lowerMain.startsWith('$lowerConv•')) {
      return main;
    }
    return '$conv • $main';
  }

  String? _cleanChannelPill() {
    final ch = record.channelId?.trim();
    if (ch == null || ch.isEmpty || ch.startsWith('call_')) return null;
    if (ch.length > 26 || ch.contains('|')) return null;
    return ch;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ns = context.nsColors;
    final body = record.displayBody;
    final highlightBg = ns.accentPrimarySoft;
    final highlightFg = ns.isDark ? ns.inkPrimary : ns.accentPrimary;

    final hasRecoveredDelete = record.isDeletedNotice &&
        record.deletedOriginalText != null &&
        record.deletedOriginalText!.trim().isNotEmpty;
    final showBody =
        body.isNotEmpty && !(hasRecoveredDelete && _isGenericDeletedPlaceholder(body));

    final cardFill = record.isStarred
        ? (ns.isDark
            ? Color.alphaBlend(const Color(0x14F59E0B), ns.surfaceCard)
            : Color.alphaBlend(
                ns.amberBg.withValues(alpha: 0.45),
                ns.surfaceCard,
              ))
        : ns.surfaceCard;

    final statusBadge = showTags ? _resolveStatusBadge(ns) : null;
    final channelPill = showTags ? _cleanChannelPill() : null;

    return Container(
      margin: margin ?? const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: ns.cardDecoration(
        radius: 20,
        starred: record.isStarred,
        fillColor: cardFill,
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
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
                              color: ns.redInk,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: ns.surfaceElevated,
                                width: 1.5,
                              ),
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
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: ns.inkSecondary,
                                    ),
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                  ),
                                  child: Text(
                                    '•',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: ns.inkTertiary,
                                    ),
                                  ),
                                ),
                                Text(
                                  formatRelativeOrTime(record.capturedAt),
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: ns.inkSecondary,
                                    fontWeight: FontWeight.w500,
                                    fontFeatures: _tabular,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            onPressed: onToggleStar,
                            tooltip: record.isStarred ? 'Unstar' : 'Star',
                            style: IconButton.styleFrom(
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              padding: EdgeInsets.zero,
                              minimumSize: const Size(24, 24),
                              fixedSize: const Size(26, 26),
                            ),
                            icon: Icon(
                              record.isStarred
                                  ? Icons.star_rounded
                                  : Icons.star_outline_rounded,
                              size: 19,
                              color: record.isStarred
                                  ? ns.amberInk
                                  : ns.inkTertiary,
                            ),
                          ),
                          if (onMuteApp != null) ...[
                            const SizedBox(width: 2),
                            IconButton(
                              onPressed: onMuteApp,
                              tooltip: isAppMuted
                                  ? 'Unmute ${record.appName}'
                                  : 'Mute ${record.appName}',
                              style: IconButton.styleFrom(
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                padding: EdgeInsets.zero,
                                minimumSize: const Size(24, 24),
                                fixedSize: const Size(26, 26),
                              ),
                              icon: Icon(
                                isAppMuted
                                    ? Icons.notifications_active_outlined
                                    : Icons.notifications_off_outlined,
                                size: 18,
                                color: ns.inkTertiary,
                              ),
                            ),
                          ],
                          if (statusBadge != null) ...[
                            const SizedBox(width: 4),
                            statusBadge,
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                buildHighlightedText(
                                  _formatCardHeaderTitle(record),
                                  highlightTerms,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.1,
                                    color: ns.inkPrimary,
                                    height: 1.3,
                                  ),
                                  highlightBg: highlightBg,
                                  highlightFg: highlightFg,
                                ),
                                if (showBody) ...[
                                  const SizedBox(height: 3),
                                  buildHighlightedText(
                                    body,
                                    highlightTerms,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: ns.inkSecondary,
                                      fontSize: 14,
                                      height: 1.42,
                                    ),
                                    highlightBg: highlightBg,
                                    highlightFg: highlightFg,
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (record.imagePath != null &&
                              record.imagePath!.trim().isNotEmpty) ...[
                            const SizedBox(width: 10),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: Image.file(
                                File(record.imagePath!.trim()),
                                width: 44,
                                height: 44,
                                fit: BoxFit.contain,
                                errorBuilder: (_, _, _) =>
                                    const SizedBox.shrink(),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (hasRecoveredDelete) ...[
                        const SizedBox(height: 8),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: ns.redBg,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: ns.redBorder),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Original deleted message:',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: ns.redInk,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 3),
                              buildHighlightedText(
                                record.deletedOriginalText!.trim(),
                                highlightTerms,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: ns.inkPrimary,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w500,
                                  height: 1.38,
                                ),
                                highlightBg: highlightBg,
                                highlightFg: highlightFg,
                              ),
                            ],
                          ),
                        ),
                      ],
                      if ((record.callDurationMs != null &&
                              record.removedAt != null) ||
                          record.isLiveOngoingCall ||
                          channelPill != null) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            if (record.callDurationMs != null &&
                                record.removedAt != null)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: ns.greenBg,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(color: ns.greenBorder),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.call_end_rounded,
                                      size: 12,
                                      color: ns.greenInk,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      record.callDurationMs! >= 1000
                                          ? 'Ended ${formatTimeHm(record.removedAt!)} • ${formatDurationMs(record.callDurationMs!)}'
                                          : 'Ended ${formatTimeHm(record.removedAt!)}',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: ns.greenInk,
                                        fontWeight: FontWeight.w700,
                                        fontFeatures: _tabular,
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            else if (record.isLiveOngoingCall)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: ns.greenBg,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(color: ns.greenBorder),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.phone_in_talk_rounded,
                                      size: 12,
                                      color: ns.greenInk,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      'In call • Started ${formatTimeHm(record.capturedAt)}',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: ns.greenInk,
                                        fontWeight: FontWeight.w700,
                                        fontFeatures: _tabular,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            if (channelPill != null)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: ns.surfaceInput,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(color: ns.borderHairline),
                                ),
                                child: Text(
                                  channelPill,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: ns.inkSecondary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                          ],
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

  Widget? _resolveStatusBadge(NotiStarColors ns) {
    if (record.isDeletedNotice) {
      return _SmallTag(
        label: 'Deleted',
        fg: Colors.white,
        bg: ns.isDark ? const Color(0xFFDC2626) : ns.redInk,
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
          fg: isWarn ? ns.amberInk : Colors.white,
          bg: isWarn
              ? ns.amberBg
              : (ns.isDark ? const Color(0xFFDC2626) : ns.redInk),
          border: isWarn ? ns.amberBorder : null,
        );
      }
      return _SmallTag(
        label: record.isLiveOngoingCall ? 'In call' : 'Call',
        fg: ns.greenInk,
        bg: ns.greenBg,
        border: ns.greenBorder,
      );
    }
    if (record.isSystemUi) {
      return _SmallTag(
        label: 'System UI',
        fg: ns.inkSecondary,
        bg: ns.surfaceInput,
        border: ns.borderHairline,
      );
    }
    if (record.isOngoing) {
      return _SmallTag(
        label: 'Ongoing',
        fg: ns.inkSecondary,
        bg: ns.surfaceInput,
        border: ns.borderHairline,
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
    this.border,
  });

  final String label;
  final Color fg;
  final Color bg;
  final Color? border;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: border != null ? Border.all(color: border!) : null,
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}
