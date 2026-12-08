import 'package:flutter/material.dart';

import '../models/notification_models.dart';
import '../services/notistar_bridge.dart';
import '../utils/formatters.dart';
import 'app_icon_avatar.dart';

class PersonCallHistorySheet extends StatefulWidget {
  const PersonCallHistorySheet({
    super.key,
    required this.api,
    required this.personName,
    this.phoneNumber,
  });

  final NotistarApi api;
  final String personName;
  final String? phoneNumber;

  @override
  State<PersonCallHistorySheet> createState() => _PersonCallHistorySheetState();
}

class _PersonCallHistorySheetState extends State<PersonCallHistorySheet> {
  List<NotificationRecord> _calls = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final items = await widget.api.getPersonCallHistory(
        personName: widget.personName,
        phoneNumber: widget.phoneNumber,
      );
      if (!mounted) return;
      setState(() {
        _calls = items;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    final answeredCount = _calls.where((c) => c.isAnsweredCall).length;
    final missedCount = _calls.where((c) => c.isMissedOrUnansweredCall).length;
    final totalTalkMs = _calls.fold<int>(
      0,
      (sum, c) => sum + (c.callDurationMs ?? 0),
    );

    return SafeArea(
      child: DraggableScrollableSheet(
        initialChildSize: 0.72,
        minChildSize: 0.45,
        maxChildSize: 0.94,
        expand: false,
        builder: (context, scrollController) {
          return Column(
            children: [
              const SizedBox(height: 8),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: cs.outlineVariant,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 16, 10),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 22,
                      backgroundColor: cs.primaryContainer,
                      child: Text(
                        widget.personName.trim().isNotEmpty
                            ? widget.personName.trim()[0].toUpperCase()
                            : '?',
                        style: TextStyle(
                          color: cs.onPrimaryContainer,
                          fontWeight: FontWeight.w700,
                          fontSize: 18,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.personName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (widget.phoneNumber != null &&
                              widget.phoneNumber!.isNotEmpty)
                            Text(
                              widget.phoneNumber!,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              if (!_loading && _calls.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: cs.outlineVariant.withValues(alpha: 0.45),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _MiniStat(label: 'Total', value: '${_calls.length}'),
                        _MiniStat(label: 'Answered', value: '$answeredCount'),
                        _MiniStat(label: 'Missed', value: '$missedCount'),
                        _MiniStat(
                          label: 'Talk time',
                          value: formatDurationMs(totalTalkMs),
                        ),
                      ],
                    ),
                  ),
                ),
              const Divider(height: 1),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _calls.isEmpty
                        ? const Center(
                            child: Text('No call history found for this person'),
                          )
                        : ListView.separated(
                            controller: scrollController,
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            itemCount: _calls.length,
                            separatorBuilder: (_, _) =>
                                const Divider(height: 1, indent: 68),
                            itemBuilder: (context, index) {
                              final call = _calls[index];
                              final direction = _describeDirection(call);
                              return ListTile(
                                leading: Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                    AppIconAvatar(
                                      api: widget.api,
                                      packageName: call.packageName,
                                      appName: call.appName,
                                      size: 38,
                                    ),
                                    Positioned(
                                      right: -4,
                                      bottom: -4,
                                      child: Container(
                                        padding: const EdgeInsets.all(2),
                                        decoration: BoxDecoration(
                                          color: cs.surface,
                                          shape: BoxShape.circle,
                                        ),
                                        child: Icon(
                                          direction.icon,
                                          size: 14,
                                          color: direction.color,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                title: Text(
                                  call.displayBody.isNotEmpty
                                      ? call.displayBody
                                      : direction.label,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: call.isMissedOrUnansweredCall
                                        ? (theme.brightness == Brightness.dark
                                            ? Colors.red.shade300
                                            : const Color(0xFFB3261E))
                                        : cs.onSurface,
                                  ),
                                ),
                                subtitle: Text(
                                  '${call.appName} • ${formatFullDateTime(call.capturedAt)}',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                                trailing: call.callDurationMs != null
                                    ? Text(
                                        formatDurationMs(call.callDurationMs!),
                                        style: theme.textTheme.labelMedium
                                            ?.copyWith(
                                          color: theme.brightness ==
                                                  Brightness.dark
                                              ? Colors.green.shade300
                                              : const Color(0xFF1E7E45),
                                          fontWeight: FontWeight.w700,
                                        ),
                                      )
                                    : null,
                              );
                            },
                          ),
              ),
            ],
          );
        },
      ),
    );
  }

  _CallDir _describeDirection(NotificationRecord call) {
    final ch = call.channelId ?? '';
    final combined = '${call.title ?? ''} ${call.text ?? ''}'.toLowerCase();
    if (ch == 'call_missed' || combined.contains('missed')) {
      return const _CallDir(Icons.call_missed_rounded, Colors.red, 'Missed');
    }
    if (ch == 'call_outgoing_unanswered' || ch == 'call_outgoing_answered' ||
        combined.contains('outgoing') || combined.contains('dialing')) {
      return _CallDir(
        Icons.call_made_rounded,
        ch == 'call_outgoing_unanswered' ? Colors.orange : Colors.blue,
        'Outgoing',
      );
    }
    if (ch == 'call_rejected' || combined.contains('rejected') || combined.contains('declined')) {
      return const _CallDir(Icons.call_end_rounded, Colors.orange, 'Rejected');
    }
    return const _CallDir(Icons.call_received_rounded, Colors.green, 'Incoming');
  }
}

class _CallDir {
  const _CallDir(this.icon, this.color, this.label);
  final IconData icon;
  final Color color;
  final String label;
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
