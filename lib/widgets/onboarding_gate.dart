import 'package:flutter/material.dart';

import '../models/notification_models.dart';
import '../services/notistar_bridge.dart';
import '../theme/notistar_theme.dart';

class OnboardingGate extends StatefulWidget {
  const OnboardingGate({
    super.key,
    required this.api,
    required this.status,
    required this.onRefresh,
    required this.onContinue,
  });

  final NotistarApi api;
  final ServiceStatus status;
  final Future<void> Function() onRefresh;
  final VoidCallback onContinue;

  @override
  State<OnboardingGate> createState() => _OnboardingGateState();
}

class _OnboardingGateState extends State<OnboardingGate> {
  bool _showRestrictedHelp = false;

  BoxDecoration _cardDecoration(ColorScheme cs, bool isDark) {
    return context.nsColors.cardDecoration(radius: 20);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final notifGranted = widget.status.notificationAccessGranted;

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: RefreshIndicator(
                onRefresh: widget.onRefresh,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
                  children: [
              Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: cs.primary,
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: const Icon(
                      Icons.notifications_active_rounded,
                      color: Colors.white,
                      size: 26,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Welcome to NotiStar',
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                          ),
                        ),
                        Text(
                          '100% offline notification & call archive',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Text(
                'NotiStar needs Notification Access before your Feed can start recording messages, calls, and deleted alerts.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: cs.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 18),
              // Step 1: Required Notification Access Card
              Container(
                padding: const EdgeInsets.all(18),
                decoration: _cardDecoration(cs, isDark),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: notifGranted
                                ? (isDark
                                    ? const Color(0xFF142A1E)
                                    : const Color(0xFFE7F6EC))
                                : cs.primaryContainer,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            notifGranted ? 'GRANTED' : 'REQUIRED',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.4,
                              color: notifGranted
                                  ? (isDark
                                      ? Colors.green.shade300
                                      : const Color(0xFF1E7E45))
                                  : cs.primary,
                            ),
                          ),
                        ),
                        const Spacer(),
                        Icon(
                          notifGranted
                              ? Icons.check_circle_rounded
                              : Icons.notifications_outlined,
                          size: 20,
                          color: notifGranted
                              ? (isDark
                                  ? Colors.green.shade300
                                  : const Color(0xFF1E7E45))
                              : cs.primary,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '1. Notification Access',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      notifGranted
                          ? (widget.status.listenerConnected
                              ? 'Connected and actively listening for notifications.'
                              : 'Access granted — binding notification listener...')
                          : 'Required to save incoming alerts and recover deleted messages locally.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                    if (!notifGranted) ...[
                      const SizedBox(height: 14),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                          backgroundColor: cs.primary,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed: () async {
                          await widget.api.openNotificationAccessSettings();
                        },
                        icon: const Icon(Icons.settings_rounded, size: 18),
                        label: const Text(
                          'Grant Notification Access',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      const SizedBox(height: 8),
                      InkWell(
                        onTap: () => setState(
                          () => _showRestrictedHelp = !_showRestrictedHelp,
                        ),
                        borderRadius: BorderRadius.circular(10),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 6,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                _showRestrictedHelp
                                    ? Icons.expand_less_rounded
                                    : Icons.help_outline_rounded,
                                size: 16,
                                color: cs.onSurfaceVariant,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'Switch greyed out ("Restricted setting")?',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: cs.onSurfaceVariant,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (_showRestrictedHelp) ...[
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '1. Tap Grant Notification Access, tap NotiStar once\n'
                                '2. Tap Open App Info → ⋮ (top right) → Allow restricted settings\n'
                                '3. Return to Notification Access and switch NotiStar ON',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: cs.onSurfaceVariant,
                                  height: 1.45,
                                ),
                              ),
                              const SizedBox(height: 8),
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size.fromHeight(38),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                onPressed: () {
                                  widget.api.openAppDetailsSettings();
                                },
                                icon: const Icon(Icons.tune_rounded, size: 15),
                                label: const Text('Open App Info'),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 14),
              // Step 2: Recommended Feed Permissions Card
              Container(
                padding: const EdgeInsets.all(18),
                decoration: _cardDecoration(cs, isDark),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '2. Feed Reliability & Calls (Recommended)',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 12),
                    _PermissionRow(
                      title: 'Unrestricted Battery',
                      subtitle: widget.status.batteryOptimizationIgnored
                          ? 'Allowed — keeps listener & keep-alive active'
                          : 'Prevents Android from pausing background capture',
                      granted: widget.status.batteryOptimizationIgnored,
                      onGrant: () async {
                        await widget.api.requestIgnoreBatteryOptimizations();
                      },
                    ),
                    const Divider(height: 18),
                    _PermissionRow(
                      title: 'Call History',
                      subtitle: widget.status.callLogGranted
                          ? 'Allowed — records exact call durations & missed calls'
                          : 'Optional: logs cellular call duration and missed status',
                      granted: widget.status.callLogGranted,
                      onGrant: () async {
                        await widget.api.requestCallLogPermission();
                      },
                    ),
                    if (widget.status.androidSdkInt >= 33) ...[
                      const Divider(height: 18),
                      _PermissionRow(
                        title: 'Keep-Alive Indicator',
                        subtitle: widget.status.postNotificationsGranted
                            ? 'Allowed — shows silent background archiver status'
                            : 'Allows Android 13+ keep-alive service notification',
                        granted: widget.status.postNotificationsGranted,
                        onGrant: () async {
                          await widget.api.requestPostNotificationsPermission();
                        },
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Screen Time & App Guard permissions are optional and can be enabled anytime inside the Screen Time tab.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
            Container(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
              decoration: BoxDecoration(
                color: theme.scaffoldBackgroundColor,
                border: Border(
                  top: BorderSide(
                    color: cs.outlineVariant.withValues(alpha: isDark ? 0.55 : 0.75),
                    width: 0.75,
                  ),
                ),
              ),
              child: Container(
                height: 50,
                decoration: BoxDecoration(
                  gradient: notifGranted ? context.nsColors.primaryCtaGradient : null,
                  color: notifGranted ? null : context.nsColors.surfaceInput,
                  borderRadius: BorderRadius.circular(999),
                  border: notifGranted
                      ? null
                      : Border.all(color: context.nsColors.borderHairline),
                  boxShadow: notifGranted
                      ? [
                          BoxShadow(
                            color: context.nsColors.accentGlow,
                            blurRadius: 14,
                            offset: const Offset(0, 4),
                          ),
                        ]
                      : null,
                ),
                child: Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: notifGranted ? widget.onContinue : null,
                    child: Center(
                      child: Text(
                        notifGranted
                            ? 'Continue to NotiStar'
                            : 'Grant Notification Access to Continue',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                          color: notifGranted
                              ? Colors.white
                              : context.nsColors.inkSecondary,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PermissionRow extends StatelessWidget {
  const _PermissionRow({
    required this.title,
    required this.subtitle,
    required this.granted,
    required this.onGrant,
  });

  final String title;
  final String subtitle;
  final bool granted;
  final VoidCallback onGrant;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final green = isDark ? Colors.green.shade300 : const Color(0xFF1E7E45);

    return Row(
      children: [
        Icon(
          granted ? Icons.check_circle_rounded : Icons.circle_outlined,
          size: 20,
          color: granted ? green : cs.onSurfaceVariant.withValues(alpha: 0.7),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                subtitle,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        if (granted)
          Text(
            'Done',
            style: theme.textTheme.labelMedium?.copyWith(
              color: green,
              fontWeight: FontWeight.w700,
            ),
          )
        else
          FilledButton.tonal(
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              minimumSize: Size.zero,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: onGrant,
            child: const Text(
              'Allow',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
          ),
      ],
    );
  }
}
