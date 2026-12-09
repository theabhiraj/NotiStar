import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/notification_models.dart';
import '../services/notistar_bridge.dart';
import '../theme/notistar_theme.dart';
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
    final ns = context.nsColors;
    final body = record.displayBody;

    final hasRecoveredDelete = record.isDeletedNotice &&
        record.deletedOriginalText != null &&
        record.deletedOriginalText!.trim().isNotEmpty;

    final copyPayload = [
      record.displayTitle,
      if (hasRecoveredDelete) record.deletedOriginalText!.trim(),
      if (body.isNotEmpty) body,
    ].join('\n');

    final statusPill = _resolveStatusPill(ns);

    return Container(
      decoration: BoxDecoration(
        color: ns.surfaceElevated,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border(
          top: BorderSide(color: ns.borderHairline, width: 1),
        ),
      ),
      child: SafeArea(
        child: DraggableScrollableSheet(
          initialChildSize: 0.84,
          minChildSize: 0.45,
          maxChildSize: 0.94,
          expand: false,
          builder: (context, scrollController) {
            return Column(
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: ns.borderHighlight,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                Expanded(
                  child: ListView(
                    controller: scrollController,
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                    children: [
                      // Header: Avatar + App badge, Sender, App • Date Time, Status Pill
                      Row(
                        children: [
                          Stack(
                            clipBehavior: Clip.none,
                            children: [
                              AppIconAvatar(
                                api: api,
                                packageName: record.packageName,
                                appName: record.appName,
                                size: 48,
                              ),
                              if (record.isDeletedNotice)
                                Positioned(
                                  right: -2,
                                  bottom: -2,
                                  child: Container(
                                    width: 14,
                                    height: 14,
                                    decoration: BoxDecoration(
                                      color: ns.redInk,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: ns.surfaceElevated,
                                        width: 2,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  record.displayTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w700,
                                    color: ns.inkPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${record.appName} • ${formatFullDateTime(record.capturedAt)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: ns.inkSecondary,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (statusPill != null) ...[
                            const SizedBox(width: 8),
                            statusPill,
                          ],
                        ],
                      ),
                      const SizedBox(height: 16),
                      // 3 equal quick-action pills
                      Row(
                        children: [
                          Expanded(
                            child: _QuickActionPill(
                              tooltip: 'All from app',
                              icon: Icons.filter_list_rounded,
                              label: 'All from app',
                              onTap: () {
                                Navigator.of(context).pop();
                                onFilterByApp();
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _QuickActionPill(
                              tooltip:
                                  isPackageIgnored ? 'Unmute app' : 'Mute app',
                              icon: isPackageIgnored
                                  ? Icons.notifications_active_rounded
                                  : Icons.notifications_off_outlined,
                              label: isPackageIgnored ? 'Unmute' : 'Mute app',
                              active: isPackageIgnored,
                              activeColor: ns.accentPrimary,
                              activeBg: ns.accentPrimarySoft,
                              activeBorder: ns.borderHighlight,
                              onTap: () {
                                Navigator.of(context).pop();
                                onToggleIgnoreApp();
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _QuickActionPill(
                              tooltip: record.isStarred ? 'Unstar' : 'Star',
                              icon: record.isStarred
                                  ? Icons.star_rounded
                                  : Icons.star_outline_rounded,
                              label: record.isStarred ? 'Starred' : 'Star',
                              active: record.isStarred,
                              activeColor: ns.amberInk,
                              activeBg: ns.amberBg,
                              activeBorder: ns.amberBorder,
                              onTap: () {
                                Navigator.of(context).pop();
                                onToggleStar();
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      if (hasRecoveredDelete) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(15),
                          decoration: BoxDecoration(
                            color: ns.redBg,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: ns.redBorder),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Original deleted message:',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: ns.redInk,
                                ),
                              ),
                              const SizedBox(height: 6),
                              SelectableText(
                                record.deletedOriginalText!.trim(),
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                  height: 1.45,
                                  color: ns.inkPrimary,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Align(
                                alignment: Alignment.centerRight,
                                child: _CopyChipButton(
                                  onTap: () => _copyMessage(
                                    context,
                                    record.deletedOriginalText!.trim(),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (body.isNotEmpty) const SizedBox(height: 12),
                      ],
                      if (!hasRecoveredDelete || body.isNotEmpty)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(15),
                          decoration: BoxDecoration(
                            color: ns.surfaceInput,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: ns.borderHairline),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (body.isNotEmpty)
                                SelectableText(
                                  body,
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    height: 1.45,
                                    color: ns.inkPrimary,
                                  ),
                                )
                              else
                                SelectableText(
                                  record.displayTitle,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: ns.inkPrimary,
                                  ),
                                ),
                              if (record.subText != null &&
                                  record.subText!.trim().isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(
                                  record.subText!,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: ns.inkSecondary,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 10),
                              Align(
                                alignment: Alignment.centerRight,
                                child: _CopyChipButton(
                                  tooltip: 'Copy message',
                                  onTap: () => _copyMessage(context, copyPayload),
                                ),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 14),
                      // Grouped Metadata Card
                      Container(
                        decoration: BoxDecoration(
                          color: ns.surfaceInput,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: ns.borderHairline),
                        ),
                        child: Column(
                          children: [
                            _MetaRow(
                              label: 'Status',
                              value: hasRecoveredDelete
                                  ? 'Recovered locally'
                                  : (record.isCall
                                      ? (record.callDurationMs != null
                                          ? 'Ended • ${formatDurationMs(record.callDurationMs!)}'
                                          : 'Call recorded')
                                      : 'Archived locally'),
                              valueColor: hasRecoveredDelete ||
                                      record.isAnsweredCall ||
                                      !record.isMissedOrUnansweredCall
                                  ? ns.greenInk
                                  : ns.redInk,
                              showGreenDot: hasRecoveredDelete ||
                                  !record.isMissedOrUnansweredCall,
                            ),
                            _MetaDivider(color: ns.borderHairline),
                            _MetaRow(
                              label: 'Posted',
                              value: formatFullDateTime(record.postedAt),
                            ),
                            if (record.channelId != null &&
                                record.channelId!.isNotEmpty) ...[
                              _MetaDivider(color: ns.borderHairline),
                              _MetaRow(
                                label: 'Channel',
                                value: record.channelId!,
                              ),
                            ],
                            if (record.category != null &&
                                record.category!.isNotEmpty) ...[
                              _MetaDivider(color: ns.borderHairline),
                              _MetaRow(
                                label: 'Category',
                                value: record.category!,
                              ),
                            ],
                            _MetaDivider(color: ns.borderHairline),
                            const _MetaRow(
                              label: 'Storage',
                              value: 'On-device SQLite',
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          if (onViewPersonCallHistory != null) ...[
                            Expanded(
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size.fromHeight(48),
                                  backgroundColor: ns.surfaceInput,
                                  foregroundColor: ns.inkPrimary,
                                  side: BorderSide(color: ns.borderHairline),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                                onPressed: () {
                                  Navigator.of(context).pop();
                                  onViewPersonCallHistory!();
                                },
                                icon: Icon(
                                  Icons.call_rounded,
                                  size: 17,
                                  color: ns.accentPrimary,
                                ),
                                label: Text(
                                  'Call history • ${record.displayTitle}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                          ],
                          Expanded(
                            child: Container(
                              height: 48,
                              decoration: BoxDecoration(
                                gradient: ns.primaryCtaGradient,
                                borderRadius: BorderRadius.circular(999),
                                boxShadow: [
                                  BoxShadow(
                                    color: ns.accentGlow,
                                    blurRadius: 14,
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
                                    Navigator.of(context).pop();
                                    onFilterByApp();
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                    ),
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        const Icon(
                                          Icons.filter_list_rounded,
                                          size: 17,
                                          color: Colors.white,
                                        ),
                                        const SizedBox(width: 7),
                                        Flexible(
                                          child: Text(
                                            'All from ${record.appName}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.w700,
                                              fontSize: 13.5,
                                            ),
                                          ),
                                        ),
                                      ],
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
              ],
            );
          },
        ),
      ),
    );
  }

  Widget? _resolveStatusPill(NotiStarColors ns) {
    if (record.isDeletedNotice) {
      return _PillTag(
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
        return _PillTag(
          label: label,
          fg: Colors.white,
          bg: ns.isDark ? const Color(0xFFDC2626) : ns.redInk,
        );
      }
      return _PillTag(
        label: 'Call',
        fg: ns.greenInk,
        bg: ns.greenBg,
        border: ns.greenBorder,
      );
    }
    if (record.isOngoing) {
      return _PillTag(
        label: 'Ongoing',
        fg: ns.inkSecondary,
        bg: ns.surfaceInput,
        border: ns.borderHairline,
      );
    }
    return null;
  }
}

class _PillTag extends StatelessWidget {
  const _PillTag({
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
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: border != null ? Border.all(color: border!) : null,
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}

class _QuickActionPill extends StatelessWidget {
  const _QuickActionPill({
    required this.tooltip,
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
    this.activeColor,
    this.activeBg,
    this.activeBorder,
  });

  final String tooltip;
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;
  final Color? activeColor;
  final Color? activeBg;
  final Color? activeBorder;

  @override
  Widget build(BuildContext context) {
    final ns = context.nsColors;
    final fg = active ? (activeColor ?? ns.accentPrimary) : ns.inkPrimary;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: active ? (activeBg ?? ns.accentPrimarySoft) : ns.surfaceInput,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: active
                ? (activeBorder ?? ns.borderHighlight)
                : ns.borderHairline,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 16, color: fg),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: fg,
                    ),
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

class _CopyChipButton extends StatelessWidget {
  const _CopyChipButton({
    required this.onTap,
    this.tooltip = 'Copy',
  });

  final VoidCallback onTap;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final ns = context.nsColors;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: ns.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(999),
          side: BorderSide(color: ns.borderHairline),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.copy_rounded, size: 14, color: ns.inkPrimary),
                const SizedBox(width: 5),
                Text(
                  'Copy',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: ns.inkPrimary,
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

class _MetaDivider extends StatelessWidget {
  const _MetaDivider({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) =>
      Divider(height: 1, indent: 14, endIndent: 14, color: color);
}

class _MetaRow extends StatelessWidget {
  const _MetaRow({
    required this.label,
    required this.value,
    this.valueColor,
    this.showGreenDot = false,
  });

  final String label;
  final String value;
  final Color? valueColor;
  final bool showGreenDot;

  @override
  Widget build(BuildContext context) {
    final ns = context.nsColors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              color: ns.inkSecondary,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (showGreenDot)
                  Container(
                    width: 7,
                    height: 7,
                    margin: const EdgeInsets.only(right: 6),
                    decoration: BoxDecoration(
                      color: valueColor ?? ns.greenInk,
                      shape: BoxShape.circle,
                    ),
                  ),
                Flexible(
                  child: SelectableText(
                    value,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: valueColor ?? ns.inkPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
