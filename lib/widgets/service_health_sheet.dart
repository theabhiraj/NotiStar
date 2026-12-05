import 'package:flutter/material.dart';

import '../models/notification_models.dart';
import '../services/notistar_bridge.dart';

class ServiceHealthSheet extends StatelessWidget {
  const ServiceHealthSheet({
    super.key,
    required this.api,
    required this.status,
    required this.settings,
    required this.onRefresh,
  });

  final NotistarApi api;
  final ServiceStatus status;
  final CaptureSettings settings;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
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
            const SizedBox(height: 16),
            Row(
              children: [
                Icon(
                  status.isHealthy
                      ? Icons.verified_user_rounded
                      : Icons.shield_outlined,
                  color: status.isHealthy ? Colors.green : Colors.orange,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Background Capture Health',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: onRefresh,
                  tooltip: 'Refresh status',
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'NotiStar saves notifications directly in native Android storage so it keeps recording even when you close the app from Recents.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            _ChecklistTile(
              title: '1. Notification Access',
              subtitle: status.notificationAccessGranted
                  ? (status.listenerConnected
                      ? 'Granted & bound by Android OS'
                      : 'Granted (waiting for OS rebind)')
                  : 'Required so Android delivers notifications to NotiStar',
              isDone: status.isHealthy,
              isWarning: status.notificationAccessGranted && !status.listenerConnected,
              actionLabel: status.notificationAccessGranted ? 'Rebind' : 'Grant',
              onAction: () async {
                if (status.notificationAccessGranted) {
                  await api.ensureListenerBound();
                } else {
                  await api.openNotificationAccessSettings();
                }
                onRefresh();
              },
            ),
            const SizedBox(height: 10),
            _ChecklistTile(
              title: '2. Battery Optimization',
              subtitle: status.batteryOptimizationIgnored
                  ? 'Unrestricted — Android will not sleep NotiStar'
                  : 'Recommended: set to Unrestricted so OEMs do not kill the listener',
              isDone: status.batteryOptimizationIgnored,
              actionLabel: status.batteryOptimizationIgnored ? 'Done' : 'Allow',
              onAction: status.batteryOptimizationIgnored
                  ? null
                  : () async {
                      await api.requestIgnoreBatteryOptimizations();
                      onRefresh();
                    },
            ),
            const SizedBox(height: 10),
            _ChecklistTile(
              title: '3. Keep-Alive Foreground Service',
              subtitle: settings.keepAliveEnabled
                  ? (status.keepAliveRunning
                      ? 'Active — resists Xiaomi / Realme / Vivo / Samsung killers'
                      : 'Enabled — starts once Notification Access is granted')
                  : 'Disabled (relying on Android NotificationListenerService only)',
              isDone: settings.keepAliveEnabled && status.keepAliveRunning,
              isWarning: settings.keepAliveEnabled && !status.keepAliveRunning,
              actionLabel: 'App Info',
              onAction: () async {
                await api.openAppDetailsSettings();
              },
            ),
            const SizedBox(height: 10),
            _ChecklistTile(
              title: '4. Phone Call History (Recommended)',
              subtitle: status.callLogGranted
                  ? 'Granted — incoming, outgoing, unanswered, and missed calls are logged accurately'
                  : 'Required to log outgoing unanswered calls and exact call durations',
              isDone: status.callLogGranted,
              actionLabel: status.callLogGranted ? 'Sync' : 'Allow',
              onAction: () async {
                if (status.callLogGranted) {
                  await api.syncCallLog();
                } else {
                  await api.requestCallLogPermission();
                }
                onRefresh();
              },
            ),
            if (status.androidSdkInt >= 31 && status.notificationAccessGranted) ...[
              const SizedBox(height: 10),
              _ChecklistTile(
                title: 'Allowed Notification Types (Android 12+)',
                subtitle:
                    'Ensure Ongoing / Silent / Conversations / Alerting are all checked so apps like NoiseFit are captured',
                isDone: true,
                actionLabel: 'Check',
                onAction: () async {
                  await api.openNotificationAccessDetailSettings();
                  onRefresh();
                },
              ),
            ],
            if (status.androidSdkInt >= 33 && !status.postNotificationsGranted) ...[
              const SizedBox(height: 10),
              _ChecklistTile(
                title: '4. Persistent Status Notification',
                subtitle:
                    'Optional on Android 13+: allows showing the silent keep-alive indicator',
                isDone: false,
                actionLabel: 'Allow',
                onAction: () async {
                  await api.requestPostNotificationsPermission();
                  onRefresh();
                },
              ),
            ],
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Important Android Tips (${status.manufacturer.isEmpty ? "Device" : status.manufacturer})',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '• Swiping NotiStar away from Recents keeps it running.\n'
                    '• On Xiaomi, Realme, Oppo, Vivo, or OnePlus: enable "AutoStart" and lock NotiStar in Recents for maximum reliability.\n'
                    '• Clicking "Force Stop" in Android System Settings freezes any app until reopened; normal background kills and reboots automatically restore NotiStar.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                      height: 1.45,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChecklistTile extends StatelessWidget {
  const _ChecklistTile({
    required this.title,
    required this.subtitle,
    required this.isDone,
    this.isWarning = false,
    required this.actionLabel,
    required this.onAction,
  });

  final String title;
  final String subtitle;
  final bool isDone;
  final bool isWarning;
  final String actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final iconColor = isDone
        ? Colors.green
        : (isWarning ? Colors.orange : cs.primary);
    final icon = isDone
        ? Icons.check_circle_rounded
        : (isWarning ? Icons.warning_amber_rounded : Icons.radio_button_unchecked);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Row(
        children: [
          Icon(icon, color: iconColor),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                ),
              ],
            ),
          ),
          if (onAction != null) ...[
            const SizedBox(width: 8),
            FilledButton.tonal(
              onPressed: onAction,
              child: Text(actionLabel),
            ),
          ],
        ],
      ),
    );
  }
}
