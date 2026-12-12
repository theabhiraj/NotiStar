import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/notification_models.dart';
import '../theme/notistar_theme.dart';

class NotificationCopyOption {
  const NotificationCopyOption({
    required this.id,
    required this.value,
    this.isPrimary = false,
  });

  final String id;
  final String value;
  final bool isPrimary;
}

/// Returns up to 2 deduplicated clipboard choices: message body (or recovered
/// deleted text) and title.
List<NotificationCopyOption> buildNotificationCopyOptions(
  NotificationRecord record,
) {
  final options = <NotificationCopyOption>[];
  final seen = <String>{};

  void addOption(String id, String value, {bool isPrimary = false}) {
    final normalized = value.trim();
    if (normalized.isEmpty || !seen.add(normalized)) return;
    options.add(
      NotificationCopyOption(id: id, value: normalized, isPrimary: isPrimary),
    );
  }

  final deletedText = (record.isDeletedNotice &&
          record.deletedOriginalText != null &&
          record.deletedOriginalText!.trim().isNotEmpty)
      ? record.deletedOriginalText!.trim()
      : '';
  final bodyText =
      deletedText.isNotEmpty ? deletedText : record.displayBody.trim();
  final titleText = record.displayTitle.trim();

  if (bodyText.isNotEmpty) {
    addOption('body', bodyText, isPrimary: true);
  }
  if (titleText.isNotEmpty) {
    addOption('title', titleText, isPrimary: bodyText.isEmpty);
  }

  return options;
}

Future<void> showNotificationCopySheet(
  BuildContext context,
  NotificationRecord record,
) async {
  HapticFeedback.selectionClick();
  final options = buildNotificationCopyOptions(record);
  if (options.isEmpty) return;

  final chosen = await showModalBottomSheet<NotificationCopyOption>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (ctx) => _NotificationCopySheet(options: options),
  );
  if (chosen == null) return;

  await Clipboard.setData(ClipboardData(text: chosen.value));
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(content: Text('Copied to clipboard')),
  );
}

class _NotificationCopySheet extends StatelessWidget {
  const _NotificationCopySheet({required this.options});

  final List<NotificationCopyOption> options;

  @override
  Widget build(BuildContext context) {
    final ns = context.nsColors;

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.6,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: ns.surfaceElevated,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          border: Border(
            top: BorderSide(color: ns.borderHairline, width: 1),
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: ns.borderHairline,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 16),
                for (var i = 0; i < options.length; i++) ...[
                  if (i > 0) const SizedBox(height: 10),
                  _CopyOptionTile(
                    option: options[i],
                    onTap: () => Navigator.of(context).pop(options[i]),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CopyOptionTile extends StatelessWidget {
  const _CopyOptionTile({
    required this.option,
    required this.onTap,
  });

  final NotificationCopyOption option;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ns = context.nsColors;
    final isPrimary = option.isPrimary;
    final tileBg = isPrimary ? ns.accentPrimarySoft : ns.surfaceInput;
    final tileBorder = isPrimary ? ns.borderHighlight : ns.borderHairline;

    return Material(
      color: tileBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: tileBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('copy_option_${option.id}'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  option.value,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: isPrimary ? FontWeight.w600 : FontWeight.w500,
                    color: ns.inkPrimary,
                    height: 1.35,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Icon(
                Icons.copy_rounded,
                size: 18,
                color: isPrimary ? ns.accentPrimary : ns.inkSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
