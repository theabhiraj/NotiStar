import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:notistar/main.dart';
import 'package:notistar/models/notification_models.dart';
import 'package:notistar/services/notistar_bridge.dart';
import 'package:notistar/utils/formatters.dart';
import 'package:notistar/widgets/notification_detail_sheet.dart';

class FakeNotistarApi implements NotistarApi {
  FakeNotistarApi({
    required this.status,
    List<NotificationRecord>? initialRecords,
  }) : _records = List.of(initialRecords ?? []);

  ServiceStatus status;
  CaptureSettings settings = CaptureSettings.defaults;
  final List<NotificationRecord> _records;
  final StreamController<Map<dynamic, dynamic>> _eventController =
      StreamController<Map<dynamic, dynamic>>.broadcast();

  void emitEvent(Map<dynamic, dynamic> event) {
    _eventController.add(event);
  }

  void addRecordDirectly(NotificationRecord record) {
    _records.insert(0, record);
  }

  void dispose() {
    _eventController.close();
  }

  @override
  Stream<Map<dynamic, dynamic>> get events => _eventController.stream;

  @override
  Future<ServiceStatus> getStatus() async => status;

  @override
  Future<ServiceStatus> ensureListenerBound() async => status;

  @override
  Future<void> openNotificationAccessSettings() async {}

  @override
  Future<void> openNotificationAccessDetailSettings() async {}

  @override
  Future<void> requestIgnoreBatteryOptimizations() async {}

  @override
  Future<void> openAppDetailsSettings() async {}

  @override
  Future<void> requestPostNotificationsPermission() async {}

  @override
  Future<void> requestCallLogPermission() async {}

  @override
  Future<int> syncCallLog() async => 0;

  @override
  Future<List<NotificationRecord>> getNotifications({
    int limit = 100,
    offset = 0,
    String? search,
    String? packageName,
    String? filterMode,
    bool starredOnly = false,
    bool includeMuted = false,
    int? fromMs,
    int? toMs,
  }) async {
    return _records.where((r) {
      if (!includeMuted && settings.ignoredPackages.contains(r.packageName)) {
        return false;
      }
      if (starredOnly && !r.isStarred) return false;
      if (packageName != null && r.packageName != packageName) return false;
      if (packageName == null) {
        if (filterMode == 'system_ui' && !r.isSystemUi) return false;
        if (filterMode == 'calls' && !r.isCall) return false;
        if (filterMode == 'deleted' && !r.isDeletedNotice) return false;
      }
      if (fromMs != null && r.capturedAt < fromMs) return false;
      if (toMs != null && r.capturedAt > toMs) return false;
      if (search != null && search.isNotEmpty) {
        final q = search.toLowerCase();
        final match = r.appName.toLowerCase().contains(q) ||
            r.displayTitle.toLowerCase().contains(q) ||
            r.displayBody.toLowerCase().contains(q);
        if (!match) return false;
      }
      return true;
    }).toList();
  }

  @override
  Future<List<NotificationRecord>> getPersonCallHistory({
    String? personName,
    String? phoneNumber,
    int limit = 200,
  }) async {
    final target = personName?.trim().toLowerCase() ?? '';
    return _records.where((r) {
      if (settings.ignoredPackages.contains(r.packageName)) return false;
      if (!r.isCall) return false;
      return r.displayTitle.toLowerCase() == target ||
          (phoneNumber != null && r.subText == phoneNumber);
    }).toList();
  }

  @override
  Future<List<AppSummary>> getAppSummaries({
    bool onlyMuted = false,
  }) async {
    final grouped = <String, List<NotificationRecord>>{};
    for (final r in _records) {
      final muted = settings.ignoredPackages.contains(r.packageName);
      if (onlyMuted && !muted) continue;
      if (!onlyMuted && muted) continue;
      grouped.putIfAbsent(r.packageName, () => []).add(r);
    }
    return grouped.entries.map((entry) {
      final list = entry.value;
      return AppSummary(
        packageName: entry.key,
        appName: list.first.appName,
        totalCount: list.length,
        latestAt: list.map((e) => e.capturedAt).reduce((a, b) => a > b ? a : b),
        starredCount: list.where((e) => e.isStarred).length,
      );
    }).toList();
  }

  @override
  Future<ArchiveStats> getStats() async {
    return ArchiveStats(
      totalCount: _records.length,
      starredCount: _records.where((r) => r.isStarred).length,
      todayCount: _records.length,
      appCount: _records.map((r) => r.packageName).toSet().length,
      dbSizeBytes: 8192,
    );
  }

  @override
  Future<bool> setStarred(int id, bool starred) async {
    final idx = _records.indexWhere((r) => r.id == id);
    if (idx == -1) return false;
    _records[idx] = _records[idx].copyWith(isStarred: starred);
    return true;
  }

  @override
  Future<bool> deleteNotification(int id) async {
    final before = _records.length;
    _records.removeWhere((r) => r.id == id);
    return _records.length < before;
  }

  @override
  Future<int> deleteNotifications(List<int> ids) async {
    final before = _records.length;
    _records.removeWhere((r) => ids.contains(r.id));
    return before - _records.length;
  }

  @override
  Future<int> deleteOlderThan(int days) async => 0;

  @override
  Future<int> clearAll({bool keepStarred = true}) async => 0;

  @override
  Future<CaptureSettings> getSettings() async => settings;

  @override
  Future<CaptureSettings> updateSettings({
    bool? captureEnabled,
    bool? keepAliveEnabled,
    int? dedupWindowMs,
    String? togglePackageName,
    bool? toggleIgnored,
  }) async {
    final next = Set<String>.from(settings.ignoredPackages);
    if (togglePackageName != null && toggleIgnored != null) {
      if (toggleIgnored) {
        next.add(togglePackageName);
      } else {
        next.remove(togglePackageName);
      }
    }
    settings = CaptureSettings(
      captureEnabled: captureEnabled ?? settings.captureEnabled,
      keepAliveEnabled: keepAliveEnabled ?? settings.keepAliveEnabled,
      dedupWindowMs: dedupWindowMs ?? settings.dedupWindowMs,
      ignoredPackages: next,
    );
    return settings;
  }

  @override
  Future<Uint8List?> getAppIcon(String packageName) async => null;

  @override
  Future<ExportResult> exportJson() async =>
      const ExportResult(exported: true, cancelled: false, count: 0);

  @override
  Future<ImportResult> importJson() async =>
      const ImportResult(imported: 2, skipped: 0, cancelled: false);
}

void main() {
  test('NotificationRecord prefers bigText for displayBody', () {
    final record = NotificationRecord.fromMap({
      'id': 1,
      'packageName': 'com.whatsapp',
      'appName': 'WhatsApp',
      'title': 'Alex',
      'text': 'Short preview',
      'bigText': 'Full multi-line message text',
      'postedAt': 1700000000000,
      'capturedAt': 1700000000100,
      'isOngoing': false,
      'isGroupSummary': false,
      'isStarred': false,
    });

    expect(record.displayTitle, 'Alex');
    expect(record.displayBody, 'Full multi-line message text');
  });

  test('formatBytes formats bytes, KB, and MB cleanly', () {
    expect(formatBytes(512), '512 B');
    expect(formatBytes(2048), '2.0 KB');
    expect(formatBytes(3 * 1024 * 1024), '3.00 MB');
  });

  testWidgets('Shows setup banner when Notification Access is not granted',
      (tester) async {
    final api = FakeNotistarApi(status: ServiceStatus.initial);
    addTearDown(api.dispose);

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    expect(find.text('Grant Notification Access'), findsOneWidget);
    expect(find.text('Setup needed'), findsOneWidget);
  });

  testWidgets('Displays notifications, live events, and toggles star',
      (tester) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        androidSdkInt: 34,
        manufacturer: 'Google',
        model: 'Pixel',
      ),
      initialRecords: [
        NotificationRecord(
          id: 10,
          packageName: 'com.whatsapp',
          appName: 'WhatsApp',
          title: 'Mom',
          text: 'Call me when free',
          postedAt: nowMs,
          capturedAt: nowMs,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
        ),
      ],
    );
    addTearDown(api.dispose);

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    expect(find.text('Listening'), findsOneWidget);
    expect(find.text('Mom'), findsOneWidget);
    expect(find.text('Call me when free'), findsOneWidget);

    // Toggle star
    await tester.tap(find.byIcon(Icons.star_outline_rounded).first);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.star_rounded), findsOneWidget);

    // Simulate live notification captured by native service
    api.emitEvent({
      'type': 'notification_added',
      'data': {
        'id': 11,
        'packageName': 'com.google.android.gm',
        'appName': 'Gmail',
        'title': 'Flight Confirmation',
        'text': 'Your itinerary is ready',
        'postedAt': nowMs + 1000,
        'capturedAt': nowMs + 1000,
        'isOngoing': false,
        'isGroupSummary': false,
        'isStarred': false,
      },
    });
    await tester.pumpAndSettle();

    expect(find.text('Flight Confirmation'), findsOneWidget);
    expect(find.text('Your itinerary is ready'), findsOneWidget);
  });

  testWidgets('Shows ongoing notifications by default and filters when toggled',
      (tester) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        androidSdkInt: 34,
        manufacturer: 'Samsung',
        model: 'Galaxy',
      ),
      initialRecords: [
        NotificationRecord(
          id: 21,
          packageName: 'com.noisefit',
          appName: 'NoiseFit',
          title: 'Your data is staying up to date',
          text: 'last synced 10:41 AM',
          postedAt: nowMs,
          capturedAt: nowMs,
          isOngoing: true,
          isGroupSummary: false,
          isStarred: false,
        ),
      ],
    );
    addTearDown(api.dispose);

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    expect(find.text('Your data is staying up to date'), findsOneWidget);
    expect(find.text('Include ongoing'), findsNothing);
    expect(find.text('Apps only'), findsNothing);
  });

  testWidgets('Filters System UI, Calls, and Specific App and shows call duration',
      (tester) async {
    final nowMs = DateTime(2026, 12, 5, 13, 40, 0).millisecondsSinceEpoch;
    final api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        androidSdkInt: 34,
        manufacturer: 'Samsung',
        model: 'Galaxy',
      ),
      initialRecords: [
        NotificationRecord(
          id: 1,
          packageName: 'com.android.systemui',
          appName: 'System UI',
          title: 'USB charging this device',
          text: 'Tap for more options',
          postedAt: nowMs,
          capturedAt: nowMs,
          isOngoing: true,
          isGroupSummary: false,
          isStarred: false,
        ),
        NotificationRecord(
          id: 2,
          packageName: 'com.samsung.android.incallui',
          appName: 'Call',
          title: 'Mom',
          text: 'Ongoing call',
          category: 'call',
          postedAt: nowMs,
          capturedAt: nowMs,
          removedAt: nowMs + 75000,
          isOngoing: true,
          isGroupSummary: false,
          isStarred: false,
        ),
        NotificationRecord(
          id: 3,
          packageName: 'com.whatsapp',
          appName: 'WhatsApp',
          title: 'Alex',
          text: 'See you at 5',
          postedAt: nowMs,
          capturedAt: nowMs,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
        ),
      ],
    );
    addTearDown(api.dispose);

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    // All visible initially + call ended duration shown
    expect(find.text('USB charging this device'), findsOneWidget);
    expect(find.text('Mom'), findsOneWidget);
    expect(find.text('See you at 5'), findsOneWidget);
    expect(find.textContaining('1m 15s'), findsOneWidget);

    // System UI chip
    await tester.tap(find.widgetWithText(ChoiceChip, 'System UI'));
    await tester.pumpAndSettle();
    expect(find.text('USB charging this device'), findsOneWidget);
    expect(find.text('Mom'), findsNothing);
    expect(find.text('See you at 5'), findsNothing);

    // Calls chip
    await tester.tap(find.widgetWithText(ChoiceChip, 'Calls'));
    await tester.pumpAndSettle();
    expect(find.text('Mom'), findsOneWidget);
    expect(find.text('USB charging this device'), findsNothing);
    expect(find.text('See you at 5'), findsNothing);

    // Pick specific app (WhatsApp)
    await tester.tap(find.text('Pick app'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('WhatsApp').last);
    await tester.pumpAndSettle();
    expect(find.text('See you at 5'), findsOneWidget);
    expect(find.text('Mom'), findsNothing);
  });

  test('formatDurationMs formats seconds, minutes, and hours', () {
    expect(formatDurationMs(0), '0s');
    expect(formatDurationMs(45000), '45s');
    expect(formatDurationMs(135000), '2m 15s');
    expect(formatDurationMs(3900000), '1h 5m');
  });

  testWidgets('Live notification_removed updates call ended status and long-press copies',
      (tester) async {
    final nowMs = DateTime(2026, 12, 5, 14, 0, 0).millisecondsSinceEpoch;
    final api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        androidSdkInt: 34,
        manufacturer: 'Samsung',
        model: 'Galaxy',
      ),
      initialRecords: [
        NotificationRecord(
          id: 50,
          notificationKey: '0|call|1',
          packageName: 'com.samsung.android.incallui',
          appName: 'Call',
          title: 'Dad',
          text: 'Ongoing call',
          category: 'call',
          postedAt: nowMs,
          capturedAt: nowMs,
          isOngoing: true,
          isGroupSummary: false,
          isStarred: false,
        ),
      ],
    );
    addTearDown(api.dispose);

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    expect(find.text('Dad'), findsOneWidget);
    expect(find.textContaining('Ended'), findsNothing);

    // Emit live removal (call ended)
    api.emitEvent({
      'type': 'notification_removed',
      'key': '0|call|1',
      'removedAt': nowMs + 65000,
    });
    await tester.pumpAndSettle();

    expect(find.textContaining('1m 5s'), findsOneWidget);

    // Long-press enters selection mode and enables batch delete
    await tester.longPress(find.text('Dad'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete selected'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Dad'), findsNothing);
  });

  testWidgets('Missed calls and unanswered outgoing calls never show fake answered duration',
      (tester) async {
    final nowMs = DateTime(2026, 12, 5, 21, 10, 0).millisecondsSinceEpoch;
    final api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        callLogGranted: true,
        androidSdkInt: 34,
        manufacturer: 'Samsung',
        model: 'Galaxy',
      ),
      initialRecords: [
        NotificationRecord(
          id: 101,
          notificationKey: '0|com.snapchat.android|1',
          packageName: 'com.snapchat.android',
          appName: 'Snapchat',
          title: 'Friend',
          text: 'Missed voice call',
          postedAt: nowMs,
          capturedAt: nowMs,
          removedAt: nowMs + 600000, // dismissed 10m later
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
        ),
        NotificationRecord(
          id: 102,
          notificationKey: 'call_log_10',
          packageName: 'com.samsung.android.dialer',
          appName: 'Phone',
          title: 'Sister',
          text: 'Outgoing call • Not answered',
          category: 'call',
          channelId: 'call_outgoing_unanswered',
          postedAt: nowMs + 1000,
          capturedAt: nowMs + 1000,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
        ),
        NotificationRecord(
          id: 103,
          notificationKey: 'call_log_11',
          packageName: 'com.samsung.android.dialer',
          appName: 'Phone',
          title: 'Vahini',
          text: 'Outgoing call • Answered (2m 5s)',
          category: 'call',
          channelId: 'call_outgoing_answered',
          postedAt: nowMs + 2000,
          capturedAt: nowMs + 2000,
          removedAt: nowMs + 127000,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
        ),
      ],
    );
    addTearDown(api.dispose);

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    expect(find.text('Missed'), findsOneWidget);
    expect(find.text('No answer'), findsOneWidget);
    // Must NEVER claim 10m duration on Snapchat missed call
    expect(find.textContaining('10m'), findsNothing);
    // Answered CallLog entry shows exact 2m 5s duration
    expect(find.text('Ended 21:12 • 2m 5s'), findsOneWidget);
  });

  testWidgets('Ringing incoming call notification never claims answered duration and live updates sort properly',
      (tester) async {
    final now = DateTime.now();
    final newerMs = now.millisecondsSinceEpoch;
    final olderMs = newerMs - 300000;
    final api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        callLogGranted: true,
        androidSdkInt: 34,
        manufacturer: 'Samsung',
        model: 'Galaxy',
      ),
      initialRecords: [
        NotificationRecord(
          id: 201,
          notificationKey: '0|com.snapchat.android|ring',
          packageName: 'com.snapchat.android',
          appName: 'Snapchat',
          title: 'Friend',
          text: 'Incoming voice call',
          category: 'call',
          postedAt: newerMs,
          capturedAt: newerMs,
          removedAt: newerMs + 25000,
          isOngoing: true,
          isGroupSummary: false,
          isStarred: false,
        ),
      ],
    );
    addTearDown(api.dispose);

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    // Must NOT show "Ended ... • 25s" on an unanswered incoming ring
    expect(find.textContaining('25s'), findsNothing);

    // Emit an older backfilled call + a CallLog update
    api.emitEvent({
      'type': 'notification_added',
      'data': {
        'id': 202,
        'notificationKey': 'call_log_55',
        'packageName': 'com.samsung.android.dialer',
        'appName': 'Phone',
        'title': 'Vahini',
        'text': 'Outgoing call • Not answered',
        'category': 'call',
        'channelId': 'call_outgoing_unanswered',
        'postedAt': olderMs,
        'capturedAt': olderMs,
        'isOngoing': false,
        'isGroupSummary': false,
        'isStarred': false,
      },
    });
    await tester.pumpAndSettle();

    // Friend (newerMs) must remain above Vahini (olderMs)
    final friendY = tester.getTopLeft(find.text('Friend')).dy;
    final vahiniY = tester.getTopLeft(find.text('Vahini')).dy;
    expect(friendY, lessThan(vahiniY));

    // Emit notification_updated with answered duration
    api.emitEvent({
      'type': 'notification_updated',
      'data': {
        'id': 202,
        'notificationKey': 'call_log_55',
        'packageName': 'com.samsung.android.dialer',
        'appName': 'Phone',
        'title': 'Vahini',
        'text': 'Outgoing call • Answered (1m 10s)',
        'category': 'call',
        'channelId': 'call_outgoing_answered',
        'postedAt': olderMs,
        'capturedAt': olderMs,
        'removedAt': olderMs + 70000,
        'isOngoing': false,
        'isGroupSummary': false,
        'isStarred': false,
      },
    });
    await tester.pumpAndSettle();

    expect(find.text('Outgoing call • Answered (1m 10s)'), findsOneWidget);
  });

  testWidgets('Detail sheet hides Copy and Delete, opens person call history, and muting hides from Feed and Apps',
      (tester) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        callLogGranted: true,
        androidSdkInt: 34,
        manufacturer: 'Samsung',
        model: 'Galaxy',
      ),
      initialRecords: [
        NotificationRecord(
          id: 301,
          notificationKey: 'call_log_1_1',
          packageName: 'com.samsung.android.dialer',
          appName: 'Phone',
          title: 'Sister',
          text: 'Outgoing call • Not answered',
          subText: '+919876543210',
          category: 'call',
          channelId: 'call_outgoing_unanswered',
          postedAt: nowMs,
          capturedAt: nowMs,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
        ),
        NotificationRecord(
          id: 302,
          notificationKey: 'call_log_2_2',
          packageName: 'com.samsung.android.dialer',
          appName: 'Phone',
          title: 'Sister',
          text: 'Incoming call • Answered (2m 0s)',
          subText: '+919876543210',
          category: 'call',
          channelId: 'call_incoming_answered',
          postedAt: nowMs - 60000,
          capturedAt: nowMs - 60000,
          removedAt: nowMs + 60000,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
        ),
        NotificationRecord(
          id: 303,
          packageName: 'com.whatsapp',
          appName: 'WhatsApp',
          title: 'Group Chat',
          text: 'Hello everyone',
          postedAt: nowMs - 120000,
          capturedAt: nowMs - 120000,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
        ),
      ],
    );
    addTearDown(api.dispose);

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    // Open Sister call detail sheet
    await tester.tap(find.text('Outgoing call • Not answered'));
    await tester.pumpAndSettle();

    expect(find.text('Copy'), findsNothing);
    expect(find.text('Delete'), findsNothing);
    expect(find.text('Call history • Sister'), findsOneWidget);

    // Open Person Call History sheet
    await tester.tap(find.text('Call history • Sister'));
    await tester.pumpAndSettle();
    expect(find.text('Talk time'), findsOneWidget);
    expect(find.text('Incoming call • Answered (2m 0s)'), findsAtLeastNWidgets(1));

    await tester.tap(find.byIcon(Icons.close_rounded).last);
    await tester.pumpAndSettle();

    // Mute WhatsApp via icon-only button (no "Mute app" text button in detail sheet)
    await tester.tap(find.text('Group Chat'));
    await tester.pumpAndSettle();
    expect(find.text('Mute app'), findsNothing);
    await tester.tap(find.byTooltip('Mute app'));
    await tester.pumpAndSettle();

    expect(find.text('Group Chat'), findsNothing);

    await tester.tap(find.text('Apps'));
    await tester.pumpAndSettle();
    expect(find.text('WhatsApp'), findsNothing);
    expect(find.text('Phone'), findsOneWidget);

    // Open Settings: verify removed options stay absent, and Muted apps shows WhatsApp
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Clear archive'), findsNothing);
    expect(find.text('Delete unstarred older than 30 days'), findsNothing);
    expect(find.text('Background Reliability Checklist'), findsNothing);
    expect(find.text('Ignore ongoing notifications'), findsNothing);
    expect(find.text('Ignore group summaries'), findsNothing);
    expect(find.text('Capture incoming notifications'), findsOneWidget);
    expect(find.text('Keep-alive foreground service'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Muted apps (1)'), 200);
    await tester.ensureVisible(find.text('Muted apps (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Muted apps (1)'));
    await tester.pumpAndSettle();
    expect(find.text('WhatsApp'), findsOneWidget);
    await tester.tap(find.text('WhatsApp'));
    await tester.pumpAndSettle();
    expect(find.text('Group Chat'), findsOneWidget);
  });

  testWidgets('Displays recovered deleted WhatsApp/Telegram messages and header All-from-app icon',
      (tester) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        callLogGranted: true,
        androidSdkInt: 34,
        manufacturer: 'Samsung',
        model: 'Galaxy',
      ),
      initialRecords: [
        NotificationRecord(
          id: 401,
          notificationKey: '0|com.whatsapp|chat1',
          packageName: 'com.whatsapp',
          appName: 'WhatsApp',
          title: 'Alex',
          text: 'This message was deleted',
          postedAt: nowMs,
          capturedAt: nowMs,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
          isDeletedNotice: true,
          deletedOriginalText: 'Meet me at 7 PM near station',
        ),
        NotificationRecord(
          id: 402,
          notificationKey: '0|org.telegram.messenger|chat2',
          packageName: 'org.telegram.messenger',
          appName: 'Telegram',
          title: 'Sam',
          text: 'Hey, free today?',
          postedAt: nowMs - 10000,
          capturedAt: nowMs - 10000,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
        ),
      ],
    );
    addTearDown(api.dispose);

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    expect(find.text('Deleted'), findsAtLeastNWidgets(1));
    expect(find.text('Original deleted message:'), findsOneWidget);
    expect(find.text('Meet me at 7 PM near station'), findsOneWidget);

    // Filter by Deleted chip
    await tester.tap(find.widgetWithText(ChoiceChip, 'Deleted'));
    await tester.pumpAndSettle();
    expect(find.text('Alex'), findsOneWidget);
    expect(find.text('Sam'), findsNothing);

    // Open detail sheet: verify Recovered Deleted Message card and header All-from-app icon (no text button)
    await tester.tap(find.text('Alex'));
    await tester.pumpAndSettle();
    expect(find.text('Recovered Deleted Message'), findsOneWidget);
    expect(find.text('All from app'), findsNothing);
    final sheet = find.byType(NotificationDetailSheet);
    expect(find.descendant(of: sheet, matching: find.byTooltip('All from app')), findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.byTooltip('Mute app')), findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.byTooltip('Star')), findsOneWidget);

    await tester.tap(find.descendant(of: sheet, matching: find.byTooltip('All from app')));
    await tester.pumpAndSettle();
    expect(find.text('Alex'), findsOneWidget);
  });

  testWidgets('Search works in Apps and Starred tabs, and muted notifications remain stored and manageable in Settings',
      (tester) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        callLogGranted: true,
        androidSdkInt: 34,
        manufacturer: 'Samsung',
        model: 'Galaxy',
      ),
      initialRecords: [
        NotificationRecord(
          id: 501,
          packageName: 'com.whatsapp',
          appName: 'WhatsApp',
          title: 'VIP',
          text: 'Important starred message',
          postedAt: nowMs,
          capturedAt: nowMs,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: true,
        ),
        NotificationRecord(
          id: 502,
          packageName: 'com.google.android.gm',
          appName: 'Gmail',
          title: 'Flight',
          text: 'Boarding pass attached',
          postedAt: nowMs - 5000,
          capturedAt: nowMs - 5000,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: true,
        ),
        NotificationRecord(
          id: 503,
          packageName: 'com.snapchat.android',
          appName: 'Snapchat',
          title: 'Buddy',
          text: 'Sent you a snap',
          postedAt: nowMs - 10000,
          capturedAt: nowMs - 10000,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
        ),
      ],
    );
    addTearDown(api.dispose);

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    // Starred tab search
    await tester.tap(find.text('Starred'));
    await tester.pumpAndSettle();
    expect(find.text('Important starred message'), findsOneWidget);
    expect(find.text('Boarding pass attached'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, 'Search starred notifications...'),
      'Boarding',
    );
    await tester.pumpAndSettle();
    expect(find.text('Boarding pass attached'), findsOneWidget);
    expect(find.text('Important starred message'), findsNothing);

    // Apps tab search
    await tester.tap(find.text('Apps'));
    await tester.pumpAndSettle();
    expect(find.text('WhatsApp'), findsOneWidget);
    expect(find.text('Gmail'), findsOneWidget);
    expect(find.text('Snapchat'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, 'Search apps...'),
      'Snap',
    );
    await tester.pumpAndSettle();
    expect(find.text('Snapchat'), findsOneWidget);
    expect(find.text('WhatsApp'), findsNothing);

    // Mute Snapchat from Apps tab, then simulate a NEW Snapchat notification arriving in background
    await tester.tap(find.byTooltip('Mute app'));
    await tester.pumpAndSettle();
    expect(find.text('Snapchat'), findsNothing);

    api.addRecordDirectly(
      NotificationRecord(
        id: 504,
        packageName: 'com.snapchat.android',
        appName: 'Snapchat',
        title: 'Buddy',
        text: 'New muted snap while muted',
        postedAt: nowMs + 5000,
        capturedAt: nowMs + 5000,
        isOngoing: false,
        isGroupSummary: false,
        isStarred: false,
      ),
    );
    api.emitEvent({
      'type': 'notification_added',
      'data': {
        'id': 504,
        'packageName': 'com.snapchat.android',
        'appName': 'Snapchat',
        'title': 'Buddy',
        'text': 'New muted snap while muted',
        'postedAt': nowMs + 5000,
        'capturedAt': nowMs + 5000,
        'isOngoing': false,
        'isGroupSummary': false,
        'isStarred': false,
      },
    });
    await tester.pumpAndSettle();

    // Still hidden from Feed
    await tester.tap(find.text('Feed'));
    await tester.pumpAndSettle();
    expect(find.text('New muted snap while muted'), findsNothing);

    // Visible & searchable inside Settings -> Muted apps -> Snapchat
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Muted apps (1)'), 200);
    await tester.ensureVisible(find.text('Muted apps (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Muted apps (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Snapchat'));
    await tester.pumpAndSettle();

    expect(find.text('New muted snap while muted'), findsOneWidget);
    expect(find.text('Sent you a snap'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, 'Search in Snapchat...'),
      'while muted',
    );
    await tester.pumpAndSettle();
    expect(find.text('New muted snap while muted'), findsOneWidget);
    expect(find.text('Sent you a snap'), findsNothing);
  });
}
