import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:notistar/main.dart';
import 'package:notistar/models/notification_models.dart';
import 'package:notistar/screens/app_limits_screen.dart';
import 'package:notistar/services/notistar_bridge.dart';
import 'package:notistar/utils/formatters.dart';
import 'package:notistar/utils/search_matcher.dart';
import 'package:notistar/widgets/notification_detail_sheet.dart';

class FakeNotistarApi implements NotistarApi {
  FakeNotistarApi({
    required this.status,
    List<NotificationRecord>? initialRecords,
    this.screenTimeReportBuilder,
    CaptureSettings? initialSettings,
  })  : _records = List.of(initialRecords ?? []),
        settings = initialSettings ?? CaptureSettings.defaults;

  ServiceStatus status;
  CaptureSettings settings;
  int moveTaskToBackCalls = 0;
  int openUsageAccessSettingsCalls = 0;
  int openAccessibilitySettingsCalls = 0;
  int dailyScreenGoalMinutes = 0;
  bool strictLimitMode = false;
  final Set<String> strictLimitPackages = {};
  final Map<String, int> appScreenGoals = {};
  ScreenTimeReport Function(int dayOffset)? screenTimeReportBuilder;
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

  List<NotificationRecord> _queryFiltered({
    String? search,
    String? searchField,
    String? packageName,
    List<String>? packageNames,
    String? filterMode,
    bool starredOnly = false,
    bool includeMuted = false,
    int? fromMs,
    int? toMs,
    String? sortOrder,
  }) {
    final targetPkgs = <String>{
      if (packageName != null && packageName.isNotEmpty) packageName,
      if (packageNames != null) ...packageNames.where((p) => p.isNotEmpty),
    };

    final filtered = _records.where((r) {
      if (!includeMuted) {
        if (settings.ignoredPackages.contains(r.packageName)) return false;
        if (r.isSystemUi && settings.systemUiMode != 'on') return false;
      }
      if (starredOnly && !r.isStarred) return false;
      if (targetPkgs.isNotEmpty && !targetPkgs.contains(r.packageName)) {
        return false;
      }
      if (filterMode == 'no_ongoing' && r.isOngoing && !r.isCall) return false;
      if (filterMode == 'system_ui' && !r.isSystemUi) return false;
      if (filterMode == 'calls' && !r.isCall) return false;
      if (filterMode == 'deleted' && !r.isDeletedNotice) return false;
      if (fromMs != null && r.capturedAt < fromMs) return false;
      if (toMs != null && r.capturedAt > toMs) return false;
      if (search != null && search.trim().isNotEmpty) {
        if (!matchesNotificationRecord(
          r,
          search,
          searchField: searchField ?? 'all',
        )) {
          return false;
        }
      }
      return true;
    }).toList();

    filtered.sort((a, b) {
      final cmp = sortOrder == 'oldest'
          ? a.capturedAt.compareTo(b.capturedAt)
          : b.capturedAt.compareTo(a.capturedAt);
      if (cmp != 0) return cmp;
      return sortOrder == 'oldest' ? a.id.compareTo(b.id) : b.id.compareTo(a.id);
    });
    return filtered;
  }

  @override
  Future<List<NotificationRecord>> getNotifications({
    int limit = 100,
    offset = 0,
    String? search,
    String? searchField,
    String? packageName,
    List<String>? packageNames,
    String? filterMode,
    bool starredOnly = false,
    bool includeMuted = false,
    int? fromMs,
    int? toMs,
    String? sortOrder,
  }) async {
    return _queryFiltered(
      search: search,
      searchField: searchField,
      packageName: packageName,
      packageNames: packageNames,
      filterMode: filterMode,
      starredOnly: starredOnly,
      includeMuted: includeMuted,
      fromMs: fromMs,
      toMs: toMs,
      sortOrder: sortOrder,
    );
  }

  @override
  Future<int> countNotifications({
    String? search,
    String? searchField,
    String? packageName,
    List<String>? packageNames,
    String? filterMode,
    bool starredOnly = false,
    bool includeMuted = false,
    int? fromMs,
    int? toMs,
  }) async {
    return _queryFiltered(
      search: search,
      searchField: searchField,
      packageName: packageName,
      packageNames: packageNames,
      filterMode: filterMode,
      starredOnly: starredOnly,
      includeMuted: includeMuted,
      fromMs: fromMs,
      toMs: toMs,
    ).length;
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
      if (!onlyMuted && (muted || (r.isSystemUi && settings.systemUiMode != 'on'))) {
        continue;
      }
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

  bool _matchesStorageDelete(
    NotificationRecord r, {
    List<String>? packageNames,
    int? fromMs,
    int? toMs,
    int? olderThanDays,
    bool includeStarred = false,
  }) {
    if (!includeStarred && r.isStarred) return false;
    if (packageNames != null &&
        packageNames.isNotEmpty &&
        !packageNames.contains(r.packageName)) {
      return false;
    }
    if (olderThanDays != null && olderThanDays > 0) {
      final cutoff = DateTime.now().millisecondsSinceEpoch -
          (olderThanDays * 24 * 60 * 60 * 1000);
      if (r.capturedAt >= cutoff) return false;
    }
    if (fromMs != null && r.capturedAt < fromMs) return false;
    if (toMs != null && r.capturedAt > toMs) return false;
    return true;
  }

  @override
  Future<StorageBreakdown> getStorageBreakdown() async {
    final grouped = <String, List<NotificationRecord>>{};
    for (final r in _records) {
      grouped.putIfAbsent(r.packageName, () => []).add(r);
    }
    final apps = grouped.entries.map((e) {
      final list = e.value;
      return StorageAppInfo(
        packageName: e.key,
        appName: list.first.appName,
        totalCount: list.length,
        starredCount: list.where((r) => r.isStarred).length,
        imageCount: list
            .where((r) => r.imagePath != null && r.imagePath!.isNotEmpty)
            .length,
        latestAt:
            list.map((r) => r.capturedAt).reduce((a, b) => a > b ? a : b),
        oldestAt:
            list.map((r) => r.capturedAt).reduce((a, b) => a < b ? a : b),
      );
    }).toList();
    final imgCount = _records
        .where((r) => r.imagePath != null && r.imagePath!.isNotEmpty)
        .length;
    return StorageBreakdown(
      dbFileBytes: 4096 + (_records.length * 512),
      imageBytes: imgCount * 2048,
      imageCount: imgCount,
      totalSizeBytes: 4096 + (_records.length * 512) + (imgCount * 2048),
      totalCount: _records.length,
      starredCount: _records.where((r) => r.isStarred).length,
      todayCount: _records.length,
      apps: apps,
    );
  }

  @override
  Future<StorageDeletePreview> previewDeleteByFilter({
    List<String>? packageNames,
    int? fromMs,
    int? toMs,
    int? olderThanDays,
    bool includeStarred = false,
  }) async {
    final matching = _records.where(
      (r) => _matchesStorageDelete(
        r,
        packageNames: packageNames,
        fromMs: fromMs,
        toMs: toMs,
        olderThanDays: olderThanDays,
        includeStarred: includeStarred,
      ),
    );
    return StorageDeletePreview(
      count: matching.length,
      imageCount: matching
          .where((r) => r.imagePath != null && r.imagePath!.isNotEmpty)
          .length,
    );
  }

  @override
  Future<int> deleteByFilter({
    List<String>? packageNames,
    int? fromMs,
    int? toMs,
    int? olderThanDays,
    bool includeStarred = false,
  }) async {
    final before = _records.length;
    _records.removeWhere(
      (r) => _matchesStorageDelete(
        r,
        packageNames: packageNames,
        fromMs: fromMs,
        toMs: toMs,
        olderThanDays: olderThanDays,
        includeStarred: includeStarred,
      ),
    );
    return before - _records.length;
  }

  @override
  Future<int> clearSavedImages() async {
    var cleared = 0;
    for (var i = 0; i < _records.length; i++) {
      final r = _records[i];
      if (r.imagePath != null && r.imagePath!.isNotEmpty) {
        cleared++;
        _records[i] = NotificationRecord(
          id: r.id,
          notificationKey: r.notificationKey,
          packageName: r.packageName,
          appName: r.appName,
          title: r.title,
          text: r.text,
          bigText: r.bigText,
          subText: r.subText,
          summaryText: r.summaryText,
          conversationTitle: r.conversationTitle,
          category: r.category,
          channelId: r.channelId,
          postedAt: r.postedAt,
          capturedAt: r.capturedAt,
          removedAt: r.removedAt,
          isOngoing: r.isOngoing,
          isGroupSummary: r.isGroupSummary,
          isStarred: r.isStarred,
          isDeletedNotice: r.isDeletedNotice,
          deletedOriginalText: r.deletedOriginalText,
          imagePath: null,
        );
      }
    }
    return cleared;
  }

  @override
  Future<List<NotificationRecord>> getSavedImageRecords({
    String? packageName,
    int limit = 300,
  }) async {
    return _records
        .where(
          (r) =>
              r.imagePath != null &&
              r.imagePath!.isNotEmpty &&
              (packageName == null || r.packageName == packageName),
        )
        .take(limit)
        .toList();
  }

  @override
  Future<int> deleteSavedImagesByIds(List<int> ids) async {
    var cleared = 0;
    final idSet = ids.toSet();
    for (var i = 0; i < _records.length; i++) {
      final r = _records[i];
      if (idSet.contains(r.id) && r.imagePath != null) {
        cleared++;
        _records[i] = NotificationRecord(
          id: r.id,
          notificationKey: r.notificationKey,
          packageName: r.packageName,
          appName: r.appName,
          title: r.title,
          text: r.text,
          bigText: r.bigText,
          subText: r.subText,
          summaryText: r.summaryText,
          conversationTitle: r.conversationTitle,
          category: r.category,
          channelId: r.channelId,
          postedAt: r.postedAt,
          capturedAt: r.capturedAt,
          removedAt: r.removedAt,
          isOngoing: r.isOngoing,
          isGroupSummary: r.isGroupSummary,
          isStarred: r.isStarred,
          isDeletedNotice: r.isDeletedNotice,
          deletedOriginalText: r.deletedOriginalText,
          actionUri: r.actionUri,
        );
      }
    }
    return cleared;
  }

  final List<String> savedImagePaths = [];
  final List<Map<String, String?>> openedTargets = [];
  final List<ScreenTimeSession> fakeScreenSessions = [];
  final List<int> fakeScreenUnlocks = [];

  @override
  Future<ScreenTimeStorageBreakdown> getScreenTimeStorageBreakdown() async {
    final byPkg = <String, List<ScreenTimeSession>>{};
    var totalMs = 0;
    for (final s in fakeScreenSessions) {
      totalMs += s.durationMs;
      byPkg.putIfAbsent(s.packageName, () => []).add(s);
    }
    final apps = byPkg.entries.map((e) {
      final dur = e.value.fold<int>(0, (sum, s) => sum + s.durationMs);
      final latest = e.value.fold<int>(
        0,
        (maxAt, s) => s.endAt > maxAt ? s.endAt : maxAt,
      );
      return ScreenTimeAppStorageInfo(
        packageName: e.key,
        appName: e.value.first.appName,
        sessionCount: e.value.length,
        durationMs: dur,
        latestAt: latest,
      );
    }).toList()
      ..sort((a, b) => b.durationMs.compareTo(a.durationMs));
    return ScreenTimeStorageBreakdown(
      sessionCount: fakeScreenSessions.length,
      unlockCount: fakeScreenUnlocks.length,
      totalDurationMs: totalMs,
      apps: apps,
    );
  }

  bool _matchesScreenDelete(
    ScreenTimeSession s, {
    List<String>? packageNames,
    int? fromMs,
    int? toMs,
    int? olderThanDays,
  }) {
    if (packageNames != null &&
        packageNames.isNotEmpty &&
        !packageNames.contains(s.packageName)) {
      return false;
    }
    if (olderThanDays != null && olderThanDays > 0) {
      final cutoff = DateTime.now().millisecondsSinceEpoch -
          (olderThanDays * 24 * 60 * 60 * 1000);
      if (s.startAt > cutoff) return false;
    } else {
      if (fromMs != null && s.endAt < fromMs) return false;
      if (toMs != null && s.startAt > toMs) return false;
    }
    return true;
  }

  @override
  Future<ScreenTimeDeletePreview> previewDeleteScreenTime({
    List<String>? packageNames,
    int? fromMs,
    int? toMs,
    int? olderThanDays,
  }) async {
    final matching = fakeScreenSessions
        .where(
          (s) => _matchesScreenDelete(
            s,
            packageNames: packageNames,
            fromMs: fromMs,
            toMs: toMs,
            olderThanDays: olderThanDays,
          ),
        )
        .toList();
    var uCount = 0;
    if (packageNames == null || packageNames.isEmpty) {
      uCount = fakeScreenUnlocks.where((ts) {
        if (olderThanDays != null && olderThanDays > 0) {
          final cutoff = DateTime.now().millisecondsSinceEpoch -
              (olderThanDays * 24 * 60 * 60 * 1000);
          return ts <= cutoff;
        }
        if (fromMs != null && ts < fromMs) return false;
        if (toMs != null && ts > toMs) return false;
        return true;
      }).length;
    }
    return ScreenTimeDeletePreview(
      sessionCount: matching.length,
      unlockCount: uCount,
      totalDurationMs: matching.fold(0, (sum, s) => sum + s.durationMs),
    );
  }

  @override
  Future<int> deleteScreenTimeByFilter({
    List<String>? packageNames,
    int? fromMs,
    int? toMs,
    int? olderThanDays,
  }) async {
    final before = fakeScreenSessions.length + fakeScreenUnlocks.length;
    fakeScreenSessions.removeWhere(
      (s) => _matchesScreenDelete(
        s,
        packageNames: packageNames,
        fromMs: fromMs,
        toMs: toMs,
        olderThanDays: olderThanDays,
      ),
    );
    if (packageNames == null || packageNames.isEmpty) {
      fakeScreenUnlocks.removeWhere((ts) {
        if (olderThanDays != null && olderThanDays > 0) {
          final cutoff = DateTime.now().millisecondsSinceEpoch -
              (olderThanDays * 24 * 60 * 60 * 1000);
          return ts <= cutoff;
        }
        if (fromMs != null && ts < fromMs) return false;
        if (toMs != null && ts > toMs) return false;
        return true;
      });
    }
    return before - (fakeScreenSessions.length + fakeScreenUnlocks.length);
  }

  @override
  Future<String?> saveNotificationImage(String imagePath) async {
    savedImagePaths.add(imagePath);
    return 'Pictures/NotiStar/NotiStar_test.png';
  }

  @override
  Future<String> openNotificationTarget({
    String? notificationKey,
    String? packageName,
    String? actionUri,
  }) async {
    openedTargets.add({
      'notificationKey': notificationKey,
      'packageName': packageName,
      'actionUri': actionUri,
    });
    return 'launched_intent';
  }

  @override
  Future<CaptureSettings> getSettings() async => settings;

  @override
  Future<CaptureSettings> updateSettings({
    bool? captureEnabled,
    bool? keepAliveEnabled,
    int? dedupWindowMs,
    String? togglePackageName,
    bool? toggleIgnored,
    String? toggleBlockedPackageName,
    bool? toggleBlockedCapture,
    String? defaultFeedFilter,
    bool? showNoOngoingFilter,
    bool? showTags,
    String? systemUiMode,
    String? themeMode,
  }) async {
    final next = Set<String>.from(settings.ignoredPackages);
    final nextBlocked = Set<String>.from(settings.blockedCapturePackages);
    var nextSystemUiMode = systemUiMode != null
        ? CaptureSettings.normalizeSystemUiMode(systemUiMode)
        : settings.systemUiMode;
    if (systemUiMode != null) {
      if (nextSystemUiMode == 'off') {
        next.removeAll(['com.android.systemui', 'android']);
      } else if (nextSystemUiMode == 'mute') {
        nextBlocked.removeAll(['com.android.systemui', 'android']);
        next.remove('android');
        next.add('com.android.systemui');
      } else {
        nextBlocked.removeAll(['com.android.systemui', 'android']);
        next.removeAll(['com.android.systemui', 'android']);
      }
    }
    if (togglePackageName != null && toggleIgnored != null) {
      if (toggleIgnored) {
        next.add(togglePackageName);
        if (togglePackageName == 'com.android.systemui' ||
            togglePackageName == 'android') {
          nextSystemUiMode = 'mute';
        }
      } else {
        if (togglePackageName == 'com.android.systemui' ||
            togglePackageName == 'android') {
          next.removeAll(['com.android.systemui', 'android']);
          if (nextSystemUiMode == 'mute') nextSystemUiMode = 'on';
        } else {
          next.remove(togglePackageName);
        }
      }
    }
    if (toggleBlockedPackageName != null && toggleBlockedCapture != null) {
      if (toggleBlockedCapture) {
        nextBlocked.add(toggleBlockedPackageName);
      } else {
        nextBlocked.remove(toggleBlockedPackageName);
      }
    }
    final nextShowNoOngoing =
        showNoOngoingFilter ?? settings.showNoOngoingFilter;
    final rawDefault = defaultFeedFilter != null
        ? FeedSearchFilters.normalizeDefaultFilter(defaultFeedFilter)
        : settings.defaultFeedFilter;
    final nextDefault =
        (!nextShowNoOngoing && rawDefault == 'no_ongoing') ? 'all' : rawDefault;
    settings = CaptureSettings(
      captureEnabled: true,
      keepAliveEnabled: keepAliveEnabled ?? settings.keepAliveEnabled,
      dedupWindowMs: dedupWindowMs ?? settings.dedupWindowMs,
      ignoredPackages: next,
      blockedCapturePackages: nextBlocked,
      defaultFeedFilter: nextDefault,
      showNoOngoingFilter: nextShowNoOngoing,
      showTags: showTags ?? settings.showTags,
      systemUiMode: nextSystemUiMode,
      themeMode: themeMode != null
          ? CaptureSettings.normalizeThemeMode(themeMode)
          : settings.themeMode,
    );
    return settings;
  }

  @override
  Future<Uint8List?> getAppIcon(String packageName) async => null;

  @override
  Future<void> moveTaskToBack() async {
    moveTaskToBackCalls += 1;
  }

  @override
  Future<bool> openUsageAccessSettings() async {
    openUsageAccessSettingsCalls += 1;
    return true;
  }

  @override
  Future<bool> openAccessibilitySettings() async {
    openAccessibilitySettingsCalls += 1;
    return true;
  }

  @override
  Future<ScreenTimeReport> getScreenTimeReport({
    int dayOffset = 0,
    int? dayStartMs,
  }) async {
    if (screenTimeReportBuilder != null) {
      return screenTimeReportBuilder!(dayOffset);
    }
    return ScreenTimeReport(
      usageAccessGranted: true,
      dayOffset: dayOffset,
      dayStartMs: dayStartMs ?? DateTime.now().millisecondsSinceEpoch,
      dayEndMs: DateTime.now().millisecondsSinceEpoch,
      totalScreenTimeMs: 0,
      unlockCount: 0,
      launchCount: 0,
      notificationCount: _records.length,
      dailyGoalMinutes: dailyScreenGoalMinutes,
      strictLimitMode: strictLimitMode,
      dailyTotals: const [],
      hourlyMs: List<int>.filled(24, 0),
      apps: const [],
    );
  }

  @override
  Future<bool> setScreenTimeGoal({
    String? packageName,
    required int goalMinutes,
  }) async {
    if (packageName == null || packageName.isEmpty) {
      dailyScreenGoalMinutes = goalMinutes;
    } else if (goalMinutes <= 0) {
      appScreenGoals.remove(packageName);
    } else {
      appScreenGoals[packageName] = goalMinutes;
    }
    return true;
  }

  @override
  Future<bool> setStrictLimitMode(bool strict, {String? packageName}) async {
    if (packageName == null || packageName.isEmpty) {
      strictLimitMode = strict;
    } else if (strict) {
      strictLimitPackages.add(packageName);
    } else {
      strictLimitPackages.remove(packageName);
    }
    return true;
  }

  List<ScreenTimeAppUsage>? customInstalledApps;

  @override
  Future<List<ScreenTimeAppUsage>> getInstalledApps() async {
    if (customInstalledApps != null) return customInstalledApps!;
    final report = screenTimeReportBuilder?.call(0);
    if (report != null) return report.apps;
    return const [];
  }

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

  testWidgets('Shows mandatory Notification Access gate until granted, then auto-updates live',
      (tester) async {
    final api = FakeNotistarApi(status: ServiceStatus.initial);
    addTearDown(api.dispose);

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    expect(find.text('Welcome to NotiStar'), findsOneWidget);
    expect(find.text('Grant Notification Access'), findsOneWidget);
    expect(find.text('Grant Notification Access to Continue'), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);

    // Granting Notification Access and emitting live permissions_refresh updates UI automatically
    api.status = const ServiceStatus(
      notificationAccessGranted: true,
      listenerConnected: true,
      batteryOptimizationIgnored: true,
      keepAliveRunning: true,
      postNotificationsGranted: true,
      callLogGranted: true,
      androidSdkInt: 34,
      manufacturer: 'Google',
      model: 'Pixel 8',
    );
    api.emitEvent({'type': 'permissions_refresh'});
    await tester.pumpAndSettle();

    expect(find.text('GRANTED'), findsOneWidget);
    // Burst of permissions_refresh events right before tapping Continue must not stall Feed
    for (var i = 0; i < 5; i++) {
      api.emitEvent({'type': 'permissions_refresh'});
    }
    await tester.tap(find.text('Continue to NotiStar'));
    await tester.pumpAndSettle();

    expect(find.text('Feed'), findsOneWidget);
    expect(find.text('Screen Time'), findsOneWidget);
    expect(find.text('Listening'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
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

    // Toggle star on notification card
    await tester.tap(find.byTooltip('Star').first);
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

    // Default opens on "All" (ongoing NoiseFit visible) and "No ongoing" chip is hidden until enabled in Settings
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'All')).selected,
      isTrue,
    );
    expect(find.widgetWithText(ChoiceChip, 'No ongoing'), findsNothing);
    expect(find.text('Your data is staying up to date'), findsOneWidget);

    // Enable "Show 'No ongoing' filter" in Settings -> chip appears in Feed and hides ongoing items when selected
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Show 'No ongoing' filter"));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.widgetWithText(ChoiceChip, 'No ongoing'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'No ongoing'));
    await tester.pumpAndSettle();
    expect(find.text('Your data is staying up to date'), findsNothing);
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
      initialSettings: const CaptureSettings(
        captureEnabled: true,
        keepAliveEnabled: false,
        dedupWindowMs: 1000,
        ignoredPackages: {},
        systemUiMode: 'on',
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

    // Default "All" shows all notifications including ongoing System UI
    expect(find.text('See you at 5'), findsOneWidget);
    expect(find.text('Mom'), findsOneWidget);
    expect(find.textContaining('1m 15s'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('USB charging this device'),
      120,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('USB charging this device'), findsOneWidget);

    // Deleted & System UI chips are removed from quick filter strip
    expect(find.widgetWithText(ChoiceChip, 'System UI'), findsNothing);
    expect(find.widgetWithText(ChoiceChip, 'Deleted'), findsNothing);

    // Calls chip
    await tester.tap(find.widgetWithText(ChoiceChip, 'Calls'));
    await tester.pumpAndSettle();
    expect(find.text('Mom'), findsOneWidget);
    expect(find.text('USB charging this device'), findsNothing);
    expect(find.text('See you at 5'), findsNothing);

    // Merged Apps view inside Feed -> filter to WhatsApp (combines with or resets filter cleanly)
    await tester.tap(find.widgetWithText(ChoiceChip, 'All'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Apps (3)'));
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
    expect(find.text('In call • Started 14:00'), findsOneWidget);
    expect(find.textContaining('Ended'), findsNothing);

    // Emit live removal (call ended)
    api.emitEvent({
      'type': 'notification_removed',
      'key': '0|call|1',
      'removedAt': nowMs + 65000,
    });
    await tester.pumpAndSettle();

    expect(find.textContaining('1m 5s'), findsOneWidget);

    // Select-to-delete button is completely removed
    expect(find.byTooltip('Select to delete'), findsNothing);

    // Long-press copies text cleanly instead of entering selection/delete mode
    String? copiedText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });

    await tester.longPress(find.text('Dad'));
    await tester.pumpAndSettle();
    expect(find.text('Copy from notification'), findsNothing);
    expect(find.byKey(const ValueKey('copy_option_title_body')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('copy_option_title')));
    await tester.pumpAndSettle();
    expect(copiedText, 'Dad');
    expect(find.text('Copied to clipboard'), findsOneWidget);
    expect(find.text('1 selected'), findsNothing);
    expect(find.byTooltip('Delete selected'), findsNothing);
    expect(find.text('Dad'), findsOneWidget);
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

    expect(find.text('Delete'), findsNothing);
    expect(find.text('Call history • Sister'), findsOneWidget);

    // Open Person Call History sheet from detail sheet
    await tester.tap(find.text('Call history • Sister'));
    await tester.pumpAndSettle();
    expect(find.text('Talk time'), findsOneWidget);
    expect(find.text('Incoming call • Answered (2m 0s)'), findsAtLeastNWidgets(1));

    await tester.tap(find.byIcon(Icons.close_rounded).last);
    await tester.pumpAndSettle();

    // Mute WhatsApp via quick-action pill in detail sheet
    await tester.scrollUntilVisible(
      find.text('Group Chat'),
      120,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.ensureVisible(find.text('Group Chat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Group Chat'));
    await tester.pumpAndSettle();
    expect(find.text('Copy'), findsOneWidget);
    await tester.tap(find.byTooltip('Mute app'));
    await tester.pumpAndSettle();

    expect(find.text('Group Chat'), findsNothing);

    // Switch to merged Apps view in Feed: WhatsApp is hidden, Phone stays visible
    await tester.tap(find.widgetWithText(ChoiceChip, 'Apps (1)'));
    await tester.pumpAndSettle();
    expect(find.text('WhatsApp'), findsNothing);
    expect(find.text('Phone'), findsOneWidget);

    // Open Settings from Feed header: verify removed options stay absent, and Muted apps shows WhatsApp
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Clear archive'), findsNothing);
    expect(find.text('Delete unstarred older than 30 days'), findsNothing);
    expect(find.text('Background Reliability Checklist'), findsNothing);
    expect(find.text('Ignore ongoing notifications'), findsNothing);
    expect(find.text('Ignore group summaries'), findsNothing);
    expect(find.text('Capture incoming notifications'), findsNothing);
    expect(find.text('Keep-alive foreground service'), findsNothing);
    expect(find.text("Show 'No ongoing' filter"), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Muted apps (1)'), 200);
    await tester.ensureVisible(find.text('Muted apps (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Muted apps (1)'));
    await tester.pumpAndSettle();
    expect(find.text('WhatsApp'), findsOneWidget);
    await tester.tap(find.text('WhatsApp'));
    await tester.pumpAndSettle();
    expect(find.text('Group Chat'), findsOneWidget);
    expect(find.byTooltip('Select to delete'), findsNothing);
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

    // Search natively finds recovered deleted message text
    await tester.enterText(
      find.widgetWithText(
          TextField, 'Search notifications, apps, deleted...'),
      'station',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('Alex'), findsOneWidget);
    expect(find.text('Sam'), findsNothing);

    // Open detail sheet: verify Original deleted message card and quick-action pills
    await tester.tap(find.text('Alex'));
    await tester.pumpAndSettle();
    final sheet = find.byType(NotificationDetailSheet);
    expect(
      find.descendant(
        of: sheet,
        matching: find.text('Original deleted message:'),
      ),
      findsOneWidget,
    );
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

    // Verify only 2 floating dock navigation tabs (Feed & Screen Time)
    expect(find.text('Feed'), findsOneWidget);
    expect(find.text('Screen Time'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Starred'),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Apps'),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Settings'),
      ),
      findsNothing,
    );

    // Header Starred toggle (between Listening pill and Settings icon) filters Feed to starred items
    final listeningCenter = tester.getCenter(find.text('Listening'));
    final starCenter = tester.getCenter(find.byTooltip('Starred'));
    final settingsCenter = tester.getCenter(find.byTooltip('Settings'));
    expect(listeningCenter.dx, lessThan(starCenter.dx));
    expect(starCenter.dx, lessThan(settingsCenter.dx));

    await tester.tap(find.byTooltip('Starred'));
    await tester.pumpAndSettle();
    expect(find.text('Important starred message'), findsOneWidget);
    expect(find.text('Boarding pass attached'), findsOneWidget);
    expect(find.text('Sent you a snap'), findsNothing);

    await tester.enterText(
      find.widgetWithText(
          TextField, 'Search notifications, apps, deleted...'),
      'Boarding',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('Boarding pass attached'), findsOneWidget);
    expect(find.text('Important starred message'), findsNothing);

    // Clear search and Starred filter, then open merged Apps view
    await tester.tap(find.widgetWithText(TextButton, 'Reset'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Apps (3)'));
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

    // Mute Snapchat from merged Apps view, then simulate a NEW Snapchat notification arriving in background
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

    // Still hidden from Feed timeline
    await tester.tap(find.byTooltip('Clear search'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'All'));
    await tester.pumpAndSettle();
    expect(find.text('New muted snap while muted'), findsNothing);

    // Visible & searchable inside Settings (opened from Feed header) -> Muted apps -> Snapchat
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Muted apps (1)'), 200);
    await tester.ensureVisible(find.text('Muted apps (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Muted apps (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Muted Apps'), findsOneWidget);
    expect(find.text('Hidden Total'), findsOneWidget);
    await tester.tap(find.text('Snapchat'));
    await tester.pumpAndSettle();

    expect(find.text('New muted snap while muted'), findsOneWidget);
    expect(find.text('Sent you a snap'), findsOneWidget);
    expect(find.text('Total'), findsWidgets);

    await tester.enterText(
      find.widgetWithText(TextField, 'Search in Snapchat...'),
      'while muted',
    );
    await tester.pumpAndSettle();
    expect(find.text('New muted snap while muted'), findsOneWidget);
    expect(find.text('Sent you a snap'), findsNothing);
  });

  testWidgets(
      'Clean quick filters, isolated Apps search, DateFilterSheet, and multi-token search work together cleanly',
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
          id: 601,
          packageName: 'com.whatsapp',
          appName: 'WhatsApp',
          title: 'Abhiraj',
          text: 'Where are you right now?',
          postedAt: nowMs - 60000,
          capturedAt: nowMs - 60000,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: true,
        ),
        NotificationRecord(
          id: 602,
          packageName: 'com.google.android.apps.messaging',
          appName: 'Messages',
          title: 'Abhiraj',
          text: 'Your OTP is 123456',
          postedAt: nowMs - 30000,
          capturedAt: nowMs - 30000,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
        ),
        NotificationRecord(
          id: 603,
          packageName: 'com.google.android.apps.messaging',
          appName: 'Messages',
          title: 'SBI Bank',
          text: 'Your OTP is 789012',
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

    // Advanced search button is removed; quick chips remain clean
    expect(find.byTooltip('Advanced search'), findsNothing);

    // Selecting Today deselects All; tapping All clears Today
    await tester.tap(find.widgetWithText(FilterChip, 'Today'));
    await tester.pumpAndSettle();
    expect(find.text('See all'), findsNothing);
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'All')).selected,
      isFalse,
    );
    await tester.tap(find.widgetWithText(ChoiceChip, 'All'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'All')).selected,
      isTrue,
    );

    // Typing a message query ("Abhiraj") matches across WhatsApp & Messages without confusing app strip
    await tester.enterText(
      find.widgetWithText(
          TextField, 'Search notifications, apps, deleted...'),
      'Abhiraj',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('Where are you right now?'), findsOneWidget);
    expect(find.text('Your OTP is 123456'), findsOneWidget);

    // Opening Apps (2) while searching "Abhiraj" STILL lists ALL apps (not filtered by "Abhiraj")
    await tester.tap(find.widgetWithText(ChoiceChip, 'Apps (2)'));
    await tester.pumpAndSettle();
    expect(find.text('WhatsApp'), findsOneWidget);
    expect(find.text('Messages'), findsOneWidget);

    // Selecting WhatsApp filters the existing "Abhiraj" message query strictly inside WhatsApp
    await tester.tap(find.text('WhatsApp'));
    await tester.pumpAndSettle();
    expect(find.text('Where are you right now?'), findsOneWidget);
    expect(find.text('Your OTP is 123456'), findsNothing);
    expect(find.text('See all'), findsNothing);

    await tester.tap(find.widgetWithText(TextButton, 'Reset'));
    await tester.pumpAndSettle();

    // Multi-token & -exclude queries still work natively in the search bar
    await tester.enterText(
      find.widgetWithText(
          TextField, 'Search notifications, apps, deleted...'),
      'otp -123456',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('1 result'), findsOneWidget);
    expect(find.text('SBI Bank'), findsOneWidget);
    expect(find.text('Your OTP is 123456'), findsNothing);

    await tester.tap(find.widgetWithText(TextButton, 'Reset'));
    await tester.pumpAndSettle();

    // Tapping Date opens sleek Filter by Date sheet supporting Single day, Custom range, and presets
    await tester.tap(find.widgetWithText(ActionChip, 'Date'));
    await tester.pumpAndSettle();
    expect(find.text('Filter by Date'), findsOneWidget);
    expect(find.text('Single day'), findsOneWidget);
    expect(find.text('Custom range'), findsOneWidget);

    // Switch to Custom range card view, then pick Last 7 days quick preset
    await tester.tap(find.text('Custom range'));
    await tester.pumpAndSettle();
    expect(find.text('From'), findsOneWidget);
    expect(find.text('To'), findsOneWidget);

    await tester.tap(find.text('Last 7 days'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(InputChip, 'Last 7 days'), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, 'Reset'));
    await tester.pumpAndSettle();
    expect(find.text('SBI Bank'), findsOneWidget);
    expect(find.text('Where are you right now?'), findsOneWidget);
  });

  testWidgets('Renders Feed cleanly with high-contrast text and chips in both Light and Dark modes',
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
          id: 701,
          packageName: 'com.whatsapp',
          appName: 'WhatsApp',
          title: 'Ananya Sharma',
          text: 'Hey! Did you get the project notes?',
          postedAt: nowMs,
          capturedAt: nowMs,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
        ),
      ],
    );
    addTearDown(api.dispose);

    // Verify Light mode (including unselected Calls / Today / Date chip text contrast)
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(800, 600),
          platformBrightness: Brightness.light,
        ),
        child: NotistarApp(api: api),
      ),
    );
    await tester.pumpAndSettle();

    final lightTheme = Theme.of(tester.element(find.text('Ananya Sharma')));
    expect(lightTheme.brightness, Brightness.light);
    expect(lightTheme.colorScheme.onSurface.computeLuminance(), lessThan(0.15));
    expect(
      lightTheme.colorScheme.onSurfaceVariant.computeLuminance(),
      lessThan(0.25),
    );
    for (final chipFinder in [
      find.descendant(
        of: find.widgetWithText(ChoiceChip, 'Calls'),
        matching: find.text('Calls'),
      ),
      find.descendant(
        of: find.widgetWithText(FilterChip, 'Today'),
        matching: find.text('Today'),
      ),
      find.descendant(
        of: find.widgetWithText(ActionChip, 'Date'),
        matching: find.text('Date'),
      ),
    ]) {
      final style = DefaultTextStyle.of(tester.element(chipFinder)).style;
      expect(style.color, isNotNull);
      expect(style.color!.computeLuminance(), lessThan(0.15));
    }
    expect(find.text('NotiStar'), findsOneWidget);
    expect(find.text('Ananya Sharma'), findsOneWidget);

    // Verify Dark mode
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(800, 600),
          platformBrightness: Brightness.dark,
        ),
        child: NotistarApp(api: api),
      ),
    );
    await tester.pumpAndSettle();

    final darkTheme = Theme.of(tester.element(find.text('Ananya Sharma')));
    expect(darkTheme.brightness, Brightness.dark);
    expect(darkTheme.colorScheme.onSurface.computeLuminance(), greaterThan(0.75));
    for (final chipFinder in [
      find.descendant(
        of: find.widgetWithText(ChoiceChip, 'Calls'),
        matching: find.text('Calls'),
      ),
      find.descendant(
        of: find.widgetWithText(FilterChip, 'Today'),
        matching: find.text('Today'),
      ),
      find.descendant(
        of: find.widgetWithText(ActionChip, 'Date'),
        matching: find.text('Date'),
      ),
    ]) {
      final style = DefaultTextStyle.of(tester.element(chipFinder)).style;
      expect(style.color, isNotNull);
      expect(style.color!.computeLuminance(), greaterThan(0.75));
    }
    expect(find.text('NotiStar'), findsOneWidget);
    expect(find.text('Listening'), findsOneWidget);
    expect(find.text('Today'), findsWidgets);
    expect(find.text('Ananya Sharma'), findsOneWidget);
    expect(
      find.widgetWithText(
          TextField, 'Search notifications, apps, deleted...'),
      findsOneWidget,
    );
  });

  testWidgets('16. Back button steps through Screen Time, Apps, filters, then backgrounds app',
      (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        callLogGranted: true,
        androidSdkInt: 34,
        manufacturer: 'Google',
        model: 'Pixel 8',
      ),
      initialRecords: [
        NotificationRecord(
          id: 1,
          notificationKey: 'wa_1',
          packageName: 'com.whatsapp',
          appName: 'WhatsApp',
          title: 'Ananya Sharma',
          text: 'Hey!',
          capturedAt: now,
          postedAt: now,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: true,
        ),
        NotificationRecord(
          id: 2,
          notificationKey: 'call_1',
          packageName: 'com.google.android.dialer',
          appName: 'Phone',
          title: 'Papa',
          text: 'Missed call',
          capturedAt: now - 1000,
          postedAt: now - 1000,
          category: 'call',
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
        ),
      ],
    );
    addTearDown(api.dispose);

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    // Activate Calls filter -> go to Apps view -> switch to Screen Time tab
    await tester.tap(find.widgetWithText(ChoiceChip, 'Calls'));
    await tester.pumpAndSettle();
    expect(find.text('Ananya Sharma'), findsNothing);
    expect(find.text('Papa'), findsOneWidget);

    await tester.tap(find.text('Apps (2)'));
    await tester.pumpAndSettle();
    expect(find.text('Search apps...'), findsOneWidget);

    await tester.tap(find.text('Screen Time'));
    await tester.pumpAndSettle();
    expect(find.text('Daily overview'), findsOneWidget);
    expect(api.moveTaskToBackCalls, 0);

    // 1st Back: Screen Time -> Feed (still on Apps view)
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Search apps...'), findsOneWidget);
    expect(api.moveTaskToBackCalls, 0);

    // 2nd Back: Apps view -> Feed timeline (Calls filter still active)
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Papa'), findsOneWidget);
    expect(find.text('Ananya Sharma'), findsNothing);
    expect(api.moveTaskToBackCalls, 0);

    // 3rd Back: Clear active filters -> Clean Feed timeline (All default)
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Ananya Sharma'), findsOneWidget);
    expect(find.text('Papa'), findsOneWidget);
    expect(api.moveTaskToBackCalls, 0);

    // Tapping Calls from All default -> Back returns to All instead of exiting
    await tester.tap(find.widgetWithText(ChoiceChip, 'Calls'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Calls')).selected,
      isTrue,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'All')).selected,
      isTrue,
    );
    expect(api.moveTaskToBackCalls, 0);

    // 4th Back: On clean root Feed -> backgrounds task instead of exiting
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(api.moveTaskToBackCalls, 1);
  });

  testWidgets('17. Screen Time tab handles setup, Digital Wellbeing stats, day bar selection, and app Feed jump',
      (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    var granted = false;

    late FakeNotistarApi api;
    api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        callLogGranted: true,
        androidSdkInt: 34,
        manufacturer: 'Google',
        model: 'Pixel 8',
      ),
      initialRecords: [
        NotificationRecord(
          id: 10,
          packageName: 'com.whatsapp',
          appName: 'WhatsApp',
          title: 'Ananya',
          text: 'See you soon',
          capturedAt: now,
          postedAt: now,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
        ),
        NotificationRecord(
          id: 11,
          packageName: 'com.google.android.youtube',
          appName: 'YouTube',
          title: 'New upload',
          text: 'Flutter Devlog',
          capturedAt: now - 1000,
          postedAt: now - 1000,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
        ),
      ],
      screenTimeReportBuilder: (dayOffset) {
        if (!granted) {
          return ScreenTimeReport.empty;
        }
        final isToday = dayOffset == 0;
        final sessionStart = now - (45 * 60000);
        return ScreenTimeReport(
          usageAccessGranted: true,
          appBlockerEnabled: true,
          strictLimitMode: api.strictLimitMode,
          dayOffset: dayOffset,
          dayStartMs: now - (dayOffset * 86400000),
          dayEndMs: now,
          totalScreenTimeMs: isToday ? (195 * 60000) : (90 * 60000),
          homeScreenMs: isToday ? (14 * 60000) : (6 * 60000),
          homeSessionCount: isToday ? 16 : 7,
          homeSessions: isToday
              ? [
                  ScreenTimeSession(
                    packageName: 'com.google.android.apps.nexuslauncher',
                    appName: 'Home Screen',
                    startAt: now - (20 * 60000),
                    endAt: now - (19 * 60000) - 20000,
                    durationMs: 40000,
                  ),
                ]
              : const [],
          lockScreenMs: isToday ? (3 * 60000 + 12000) : (45000),
          lockGlanceCount: isToday ? 11 : 4,
          lockGlances: isToday
              ? [
                  ScreenTimeSession(
                    packageName: '__notistar_lock_screen__',
                    appName: 'Lock Screen',
                    startAt: now - (5 * 60000),
                    endAt: now - (5 * 60000) + 18000,
                    durationMs: 18000,
                  ),
                ]
              : const [],
          unlockCount: isToday ? 42 : 19,
          launchCount: isToday ? 18 : 9,
          notificationCount: isToday ? 27 : 10,
          dailyGoalMinutes: api.dailyScreenGoalMinutes,
          longestSessionMs: isToday ? 45 * 60000 : 22 * 60000,
          longestSessionPackage: 'com.whatsapp',
          longestSessionAppName: 'WhatsApp',
          dailyTotals: [
            ScreenTimeDailyTotal(
              dayOffset: 1,
              dayStartMs: now - 86400000,
              label: 'Yest',
              totalMs: 90 * 60000,
              unlockCount: 19,
            ),
            ScreenTimeDailyTotal(
              dayOffset: 0,
              dayStartMs: now,
              label: 'Today',
              totalMs: 195 * 60000,
              unlockCount: 42,
            ),
          ],
          hourlyMs: List<int>.generate(24, (i) => i == 10 ? 45 * 60000 : 0),
          apps: [
            ScreenTimeAppUsage(
              packageName: 'com.whatsapp',
              appName: 'WhatsApp',
              durationMs: isToday ? 120 * 60000 : 60 * 60000,
              launchCount: isToday ? 12 : 6,
              notificationCount: isToday ? 25 : 8,
              goalMinutes: api.appScreenGoals['com.whatsapp'] ?? 0,
            ),
            ScreenTimeAppUsage(
              packageName: 'com.google.android.youtube',
              appName: 'YouTube',
              durationMs: isToday ? 75 * 60000 : 30 * 60000,
              launchCount: isToday ? 6 : 3,
              notificationCount: isToday ? 2 : 2,
              goalMinutes: api.appScreenGoals['com.google.android.youtube'] ?? 0,
            ),
          ],
          sessions: [
            ScreenTimeSession(
              packageName: 'com.whatsapp',
              appName: 'WhatsApp',
              startAt: sessionStart,
              endAt: now,
              durationMs: 45 * 60000,
            ),
            ScreenTimeSession(
              packageName: 'com.google.android.youtube',
              appName: 'YouTube',
              startAt: now - (90 * 60000),
              endAt: now - (58 * 60000),
              durationMs: 32 * 60000,
            ),
          ],
          unlocks: [now - (10 * 60000), now - (40 * 60000)],
        );
      },
    );
    addTearDown(api.dispose);

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    // Ungranted state keeps Restricted help collapsed cleanly until tapped or toggled
    await tester.tap(find.text('Screen Time'));
    await tester.pumpAndSettle();
    expect(find.text('Enable Usage Access'), findsOneWidget);
    expect(find.text('Open App Info'), findsNothing);
    await tester.tap(find.text('Enable Usage Access'));
    await tester.pumpAndSettle();
    expect(api.openUsageAccessSettingsCalls, 1);
    expect(find.text('Open App Info'), findsOneWidget);

    // Simulate user granting Usage Access and refreshing
    granted = true;
    await tester.tap(find.text('Feed'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Screen Time'));
    await tester.pumpAndSettle();

    expect(find.text('3h 15m'), findsOneWidget);
    expect(find.text('7-day average: 1h 30m'), findsOneWidget);
    expect(find.text('42'), findsOneWidget);
    expect(find.text('18'), findsOneWidget);

    // Tapping date opens custom themed Select Day calendar sheet
    await tester.tap(find.text('Daily overview'));
    await tester.pumpAndSettle();
    expect(find.text('Select Day'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Bring metrics row cleanly above BottomNavigationBar on 800x600 viewport
    await tester.drag(find.byType(ListView).first, const Offset(0, -180));
    await tester.pumpAndSettle();

    // Tap Unlocks card -> shows timestamped Unlock Log
    await tester.tap(find.text('Unlocks'));
    await tester.pumpAndSettle();
    expect(find.text('Unlock Log • Today'), findsOneWidget);
    expect(find.text('2 unlocks recorded'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    // Tap App Opens card -> shows timestamped App Opens Timeline
    await tester.tap(find.text('18'));
    await tester.pumpAndSettle();
    expect(find.text('App Opens Timeline • Today'), findsOneWidget);
    expect(find.text('45m'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    // Tap Alerts card -> shows Day Alerts Log with notifications captured that day
    await tester.tap(find.text('27'));
    await tester.pumpAndSettle();
    expect(find.text('Alerts Log • Today'), findsOneWidget);
    expect(find.text('Ananya'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    // Home Screen & Without Unlocking (Lock Glances) cards open exact timelines
    await tester.scrollUntilVisible(find.text('Home • 16 visits'), 120);
    await tester.pumpAndSettle();
    expect(find.text('14m'), findsOneWidget);
    expect(find.text('No unlock • 11 glances'), findsOneWidget);
    await tester.tap(find.text('Home • 16 visits'));
    await tester.pumpAndSettle();
    expect(find.text('Home Screen • Today'), findsOneWidget);
    expect(find.text('40s'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.tap(find.text('No unlock • 11 glances'));
    await tester.pumpAndSettle();
    expect(find.text('Without Unlocking • Today'), findsOneWidget);
    expect(find.text('18s'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    // Set a 3h Daily Goal -> shows "+15m over goal"
    await tester.scrollUntilVisible(find.text('Goal'), -200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Goal'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('3h / day'));
    await tester.pumpAndSettle();
    expect(find.text('+15m over goal'), findsOneWidget);

    // Open dedicated Goals & App Limits screen -> search & set YouTube limit -> return
    await tester.scrollUntilVisible(find.text('Goals & App Limits'), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Goals & App Limits'));
    await tester.pumpAndSettle();
    expect(find.text('DAILY SCREEN TIME GOAL'), findsOneWidget);
    expect(find.text('APP GUARD ENFORCEMENT'), findsOneWidget);
    expect(find.text('Active'), findsOneWidget);
    final limitsScrollable = find.descendant(
      of: find.byType(AppLimitsScreen),
      matching: find.byType(Scrollable),
    ).first;
    await tester.scrollUntilVisible(
      find.widgetWithText(TextField, 'Search apps to limit...'),
      200,
      scrollable: limitsScrollable,
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Search apps to limit...'),
      'YouTube',
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Set limit'),
      150,
      scrollable: limitsScrollable,
    );
    await tester.tap(find.text('Set limit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15m'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save Limit (15m)'));
    await tester.pumpAndSettle();
    expect(api.appScreenGoals['com.google.android.youtube'], 15);
    await tester.pageBack();
    await tester.pumpAndSettle();

    // Scroll to Focus Insights & App Usage, verify per-app Longest Single Sessions sheet
    await tester.scrollUntilVisible(
      find.text('Longest single session: WhatsApp (45m)'),
      200,
    );
    await tester.pumpAndSettle();
    expect(find.text('Longest single session: WhatsApp (45m)'), findsOneWidget);
    await tester.tap(find.text('Longest single session: WhatsApp (45m)'));
    await tester.pumpAndSettle();
    expect(find.text('Longest Single Sessions • Today'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('YouTube'),
      ),
      findsOneWidget,
    );
    expect(find.text('32m'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('2h'), 200);
    await tester.pumpAndSettle();
    expect(find.text('WhatsApp'), findsWidgets);
    expect(find.text('2h'), findsOneWidget);

    // Set an app budget (1h) for WhatsApp -> badge shows "Over 1h"
    await tester.tap(find.text('WhatsApp').last);
    await tester.pumpAndSettle();
    expect(find.text('When Used (1)'), findsOneWidget);
    await tester.tap(find.text('1h'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Over 1h').first, 200);
    await tester.pumpAndSettle();
    expect(find.text('Over 1h'), findsNWidgets(2));

    // Selecting previous day bar updates totals
    await tester.scrollUntilVisible(find.text('Yest'), -200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yest'));
    await tester.pumpAndSettle();
    expect(find.text('1h 30m'), findsOneWidget);
    expect(find.text('19'), findsOneWidget);

    // Tapping WhatsApp shows App Guard strict-lock toggle & jumps cleanly to Feed
    await tester.scrollUntilVisible(find.text('6 opens  •  8 alerts'), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('WhatsApp').last);
    await tester.pumpAndSettle();
    expect(find.text('Strict lock (hide 5m snooze)'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(Switch),
      ),
    );
    await tester.pumpAndSettle();
    expect(api.strictLimitPackages.contains('com.whatsapp'), isTrue);
    expect(api.strictLimitMode, isFalse);

    await tester.tap(find.text('WhatsApp').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('View WhatsApp notifications'),
      150,
      scrollable: find
          .descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(find.text('View WhatsApp notifications'));
    await tester.pumpAndSettle();

    expect(find.text('Ananya'), findsOneWidget);
    expect(find.text('New upload'), findsNothing);
  });

  testWidgets(
      '18. Listening pill is read-only and Settings configures Default feed filter with proper Back handling',
      (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        callLogGranted: true,
        androidSdkInt: 34,
        manufacturer: 'Google',
        model: 'Pixel 8',
      ),
      initialRecords: [
        NotificationRecord(
          id: 1,
          packageName: 'com.whatsapp',
          appName: 'WhatsApp',
          title: 'Ananya',
          text: 'Hello there',
          capturedAt: now,
          postedAt: now,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
        ),
        NotificationRecord(
          id: 2,
          packageName: 'com.cno.noisefit',
          appName: 'NoiseFit',
          title: 'NoiseFit Sync',
          text: 'Your data is staying up to date',
          capturedAt: now - 500,
          postedAt: now - 500,
          isOngoing: true,
          isGroupSummary: false,
          isStarred: false,
        ),
        NotificationRecord(
          id: 3,
          packageName: 'com.google.android.dialer',
          appName: 'Phone',
          title: 'Papa',
          text: 'Missed call',
          category: 'call',
          capturedAt: now - 1000,
          postedAt: now - 1000,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
        ),
      ],
    );
    addTearDown(api.dispose);

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    // Initially defaults to All (with dot), and No ongoing chip is hidden
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'All')).selected,
      isTrue,
    );
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'All')).avatar,
      isNotNull,
    );
    expect(find.widgetWithText(ChoiceChip, 'No ongoing'), findsNothing);
    expect(find.text('Your data is staying up to date'), findsOneWidget);

    // Tapping Listening pill does not open Background Capture Health sheet
    await tester.tap(find.text('Listening'));
    await tester.pumpAndSettle();
    expect(find.text('Background Capture Health'), findsNothing);

    // Open Settings -> Enable "Show 'No ongoing' filter", then set Default feed filter to No ongoing
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Default feed filter'));
    await tester.pumpAndSettle();
    expect(find.text('No ongoing'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.tap(find.text("Show 'No ongoing' filter"));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Default feed filter'));
    await tester.pumpAndSettle();
    expect(find.text('Default Feed Filter'), findsOneWidget);
    await tester.tap(find.text('No ongoing').last);
    await tester.pumpAndSettle();
    expect(find.text('Opens Feed on No ongoing'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();

    // Feed opens on No ongoing (NoiseFit hidden), All stays first and No ongoing is second with dot
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'No ongoing'))
          .selected,
      isTrue,
    );
    expect(
      tester.getTopLeft(find.widgetWithText(ChoiceChip, 'All')).dx,
      lessThan(
        tester.getTopLeft(find.widgetWithText(ChoiceChip, 'No ongoing')).dx,
      ),
    );
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'All')).avatar,
      isNull,
    );
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'No ongoing')).avatar,
      isNotNull,
    );
    expect(find.text('Your data is staying up to date'), findsNothing);

    // Tap All -> Back returns to No ongoing instead of exiting; next Back exits
    await tester.tap(find.widgetWithText(ChoiceChip, 'All'));
    await tester.pumpAndSettle();
    expect(find.text('Your data is staying up to date'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'No ongoing'))
          .selected,
      isTrue,
    );
    expect(api.moveTaskToBackCalls, 0);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(api.moveTaskToBackCalls, 1);

    // Change Default feed filter to Calls -> All stays first, Calls is second with dot in Feed & Settings sheet
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Default feed filter'), 200);
    await tester.tap(find.text('Default feed filter'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('All').last).dy,
      lessThan(tester.getTopLeft(find.text('No ongoing').last).dy),
    );
    await tester.tap(find.text('Calls').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Default feed filter'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('All').last).dy,
      lessThan(tester.getTopLeft(find.text('Calls').last).dy),
    );
    expect(
      tester.getTopLeft(find.text('Calls').last).dy,
      lessThan(tester.getTopLeft(find.text('No ongoing').last).dy),
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Calls'))
          .selected,
      isTrue,
    );
    expect(
      tester.getTopLeft(find.widgetWithText(ChoiceChip, 'All')).dx,
      lessThan(tester.getTopLeft(find.widgetWithText(ChoiceChip, 'Calls')).dx),
    );
    expect(
      tester.getTopLeft(find.widgetWithText(ChoiceChip, 'Calls')).dx,
      lessThan(
        tester.getTopLeft(find.widgetWithText(ChoiceChip, 'No ongoing')).dx,
      ),
    );
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Calls')).avatar,
      isNotNull,
    );
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'No ongoing')).avatar,
      isNull,
    );
    expect(find.text('Papa'), findsOneWidget);
    expect(find.text('Hello there'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, 'All'));
    await tester.pumpAndSettle();
    expect(find.text('Hello there'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Calls'))
          .selected,
      isTrue,
    );
    expect(api.moveTaskToBackCalls, 1);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(api.moveTaskToBackCalls, 2);

    // Settings Appearance pill switches between Light, Dark, and System live
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('APPEARANCE'), findsOneWidget);
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(Theme.of(tester.element(find.text('Settings'))).brightness,
        Brightness.dark);
    expect(api.settings.themeMode, 'dark');

    await tester.tap(find.text('Light'));
    await tester.pumpAndSettle();
    expect(Theme.of(tester.element(find.text('Settings'))).brightness,
        Brightness.light);
    expect(api.settings.themeMode, 'light');

    await tester.tap(find.text('System'));
    await tester.pumpAndSettle();
    expect(api.settings.themeMode, 'system');
  });

  testWidgets(
      '19. Screen Time renders split-screen overlapping apps cleanly without ring overflow',
      (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        callLogGranted: true,
        androidSdkInt: 36,
        manufacturer: 'Google',
        model: 'Pixel',
      ),
      screenTimeReportBuilder: (dayOffset) => ScreenTimeReport(
        usageAccessGranted: true,
        dayOffset: dayOffset,
        dayStartMs: now - 3600000,
        dayEndMs: now,
        totalScreenTimeMs: 2 * 60000,
        unlockCount: 3,
        launchCount: 2,
        notificationCount: 0,
        dailyTotals: [
          ScreenTimeDailyTotal(
            dayOffset: 0,
            dayStartMs: now - 3600000,
            label: 'Today',
            totalMs: 2 * 60000,
            unlockCount: 3,
          ),
        ],
        hourlyMs: List<int>.generate(24, (i) => i == 10 ? 2 * 60000 : 0),
        apps: const [
          ScreenTimeAppUsage(
            packageName: 'com.whatsapp',
            appName: 'WhatsApp',
            durationMs: 2 * 60000,
            launchCount: 1,
            notificationCount: 0,
          ),
          ScreenTimeAppUsage(
            packageName: 'com.google.android.youtube',
            appName: 'YouTube',
            durationMs: 2 * 60000,
            launchCount: 1,
            notificationCount: 0,
          ),
        ],
        sessions: [
          ScreenTimeSession(
            packageName: 'com.whatsapp',
            appName: 'WhatsApp',
            startAt: now - 120000,
            endAt: now,
            durationMs: 2 * 60000,
          ),
          ScreenTimeSession(
            packageName: 'com.google.android.youtube',
            appName: 'YouTube',
            startAt: now - 120000,
            endAt: now,
            durationMs: 2 * 60000,
          ),
        ],
      ),
    );

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Screen Time'));
    await tester.pumpAndSettle();

    expect(find.text('2m'), findsWidgets);
    await tester.scrollUntilVisible(find.text('YouTube'), 200);
    await tester.pumpAndSettle();
    expect(find.text('WhatsApp'), findsOneWidget);
    expect(find.text('YouTube'), findsOneWidget);
    expect(find.text('Other'), findsNothing);
  });

  testWidgets(
      '20. Live notification_updated removes records that become ongoing under No ongoing filter',
      (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final rec = NotificationRecord(
      id: 901,
      notificationKey: '0|com.whatsapp|901|null|0',
      packageName: 'com.whatsapp',
      appName: 'WhatsApp',
      title: 'Syncing media',
      text: 'Preparing backup',
      postedAt: now - 5000,
      capturedAt: now - 5000,
      isOngoing: false,
      isGroupSummary: false,
      isStarred: false,
    );
    final api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        callLogGranted: true,
        androidSdkInt: 36,
        manufacturer: 'Google',
        model: 'Pixel',
      ),
      initialRecords: [rec],
    );
    addTearDown(api.dispose);
    await api.updateSettings(
      showNoOngoingFilter: true,
      defaultFeedFilter: 'no_ongoing',
    );

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();
    expect(find.text('Syncing media'), findsOneWidget);

    api.emitEvent({
      'type': 'notification_updated',
      'data': {
        'id': 901,
        'notificationKey': '0|com.whatsapp|901|null|0',
        'packageName': 'com.whatsapp',
        'appName': 'WhatsApp',
        'title': 'Syncing media',
        'text': 'Uploading...',
        'postedAt': now - 5000,
        'capturedAt': now - 5000,
        'isOngoing': true,
        'isGroupSummary': false,
        'isStarred': false,
      },
    });
    await tester.pumpAndSettle();

    expect(find.text('Syncing media'), findsNothing);
  });

  testWidgets(
      '21. AppLimitsScreen warns when Accessibility is enabled but Usage Data Access is missing',
      (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        callLogGranted: true,
        androidSdkInt: 36,
        manufacturer: 'Google',
        model: 'Pixel',
      ),
      screenTimeReportBuilder: (dayOffset) => ScreenTimeReport(
        usageAccessGranted: false,
        appBlockerEnabled: true,
        dayOffset: dayOffset,
        dayStartMs: now - 3600000,
        dayEndMs: now,
        totalScreenTimeMs: 0,
        unlockCount: 0,
        launchCount: 0,
        notificationCount: 0,
        dailyTotals: const [],
        hourlyMs: List<int>.filled(24, 0),
        apps: const [],
      ),
    );
    addTearDown(api.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: AppLimitsScreen(
          api: api,
          initialReport: const ScreenTimeReport(
            usageAccessGranted: false,
            appBlockerEnabled: true,
            dayOffset: 0,
            dayStartMs: 0,
            dayEndMs: 0,
            totalScreenTimeMs: 0,
            unlockCount: 0,
            launchCount: 0,
            notificationCount: 0,
            dailyTotals: [],
            hourlyMs: [],
            apps: [],
          ),
          onChanged: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Usage access needed'), findsOneWidget);
    expect(find.text('Grant Usage Data Access'), findsOneWidget);
    await tester.tap(find.text('Grant Usage Data Access'));
    await tester.pumpAndSettle();
    expect(api.openUsageAccessSettingsCalls, 1);
  });

  testWidgets(
      '22. Snapchat ongoing VoIP call shows start time live and full duration on end',
      (tester) async {
    final startMs = DateTime(2026, 12, 12, 21, 30, 0).millisecondsSinceEpoch;
    final endMs = startMs + (5 * 60 + 20) * 1000;
    final snapCall = NotificationRecord(
      id: 951,
      notificationKey: '0|com.snapchat.android|951|call|0',
      packageName: 'com.snapchat.android',
      appName: 'Snapchat',
      title: 'Rohan',
      text: 'Ongoing call • Tap to return to call',
      category: 'call',
      postedAt: startMs,
      capturedAt: startMs,
      isOngoing: true,
      isGroupSummary: false,
      isStarred: false,
    );
    final waCall = NotificationRecord(
      id: 952,
      notificationKey: '0|com.whatsapp|952|call|0',
      packageName: 'com.whatsapp',
      appName: 'WhatsApp',
      title: 'Ananya',
      text: 'WhatsApp call',
      postedAt: startMs - 60000,
      capturedAt: startMs - 60000,
      isOngoing: true,
      isGroupSummary: false,
      isStarred: false,
    );
    final tgWaiting = NotificationRecord(
      id: 953,
      notificationKey: '0|org.telegram.messenger|953|call|0',
      packageName: 'org.telegram.messenger',
      appName: 'Telegram',
      title: 'Dev',
      text: 'Telegram call • Waiting...',
      postedAt: startMs - 120000,
      capturedAt: startMs - 120000,
      isOngoing: true,
      isGroupSummary: false,
      isStarred: false,
    );
    final api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        callLogGranted: true,
        androidSdkInt: 36,
        manufacturer: 'Google',
        model: 'Pixel',
      ),
      initialRecords: [snapCall, waCall, tgWaiting],
    );
    addTearDown(api.dispose);

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    expect(find.text('Rohan'), findsOneWidget);
    expect(find.text('Ananya'), findsOneWidget);
    expect(find.text('Dev'), findsOneWidget);
    // Snapchat & WhatsApp are active live calls; Telegram Waiting is not live-started yet.
    expect(find.text('In call'), findsNWidgets(2));
    expect(find.text('In call • Started 21:30'), findsOneWidget);
    expect(find.text('In call • Started 21:29'), findsOneWidget);
    expect(find.text('In call • Started 21:28'), findsNothing);

    api.emitEvent({
      'type': 'notification_removed',
      'key': '0|com.snapchat.android|951|call|0',
      'removedAt': endMs,
    });
    api.emitEvent({
      'type': 'notification_removed',
      'key': '0|com.whatsapp|952|call|0',
      'removedAt': startMs + 60000,
    });
    await tester.pumpAndSettle();

    expect(find.text('Ended 21:35 • 5m 20s'), findsOneWidget);
    expect(find.text('Ended 21:31 • 2m'), findsOneWidget);

    await tester.tap(find.text('Rohan'));
    await tester.pumpAndSettle();
    expect(find.text('Status'), findsNothing);
    expect(find.text('Started'), findsOneWidget);
    expect(find.text('Ended'), findsOneWidget);
  });

  testWidgets(
      '23. Notification images render thumbnail in Feed and full zoomable preview in Detail sheet',
      (tester) async {
    final tmpDir = Directory.systemTemp.createTempSync('notistar_img_test_');
    addTearDown(() {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });
    // Minimal valid 1x1 transparent PNG bytes
    final pngBytes = Uint8List.fromList([
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
      0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
      0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
      0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
      0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
      0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
    ]);
    final imgFile = File('${tmpDir.path}/photo.png')..writeAsBytesSync(pngBytes);

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        callLogGranted: true,
        androidSdkInt: 36,
        manufacturer: 'Google',
        model: 'Pixel',
      ),
      initialRecords: [
        NotificationRecord(
          id: 970,
          notificationKey: '0|com.google.android.apps.photos|970',
          packageName: 'com.google.android.apps.photos',
          appName: 'Google Photos',
          title: 'Memories from 2024',
          text: 'Trip highlight ready to view',
          postedAt: nowMs,
          capturedAt: nowMs,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
          imagePath: imgFile.path,
        ),
      ],
    );
    addTearDown(api.dispose);

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    expect(find.text('Memories from 2024'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);

    await tester.tap(find.text('Memories from 2024'));
    await tester.pumpAndSettle();
    final sheetImage = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(Image),
    );
    final imageCard = find.byKey(const ValueKey('detail_image_preview'));
    await tester.scrollUntilVisible(
      imageCard,
      150,
      scrollable: find
          .descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(sheetImage, findsOneWidget);

    await tester.tap(imageCard);
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('viewer_download_image')));
    await tester.pumpAndSettle();
    expect(api.savedImagePaths, [imgFile.path]);
    expect(
      find.text('Saved to Pictures/NotiStar/NotiStar_test.png'),
      findsOneWidget,
    );
  });

  testWidgets(
      '24. Tapping DB Size 3 times opens Storage Manager with App, Date, App+Date, and All delete',
      (tester) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    const dayMs = 24 * 60 * 60 * 1000;
    final api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        callLogGranted: true,
        androidSdkInt: 36,
        manufacturer: 'Google',
        model: 'Pixel',
      ),
      initialRecords: [
        NotificationRecord(
          id: 981,
          packageName: 'com.whatsapp',
          appName: 'WhatsApp',
          title: 'Old WA',
          text: '10 days old',
          postedAt: nowMs - 10 * dayMs,
          capturedAt: nowMs - 10 * dayMs,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
          imagePath: '/tmp/wa_old.webp',
        ),
        NotificationRecord(
          id: 982,
          packageName: 'com.whatsapp',
          appName: 'WhatsApp',
          title: 'Fresh WA',
          text: 'Today message',
          postedAt: nowMs - 1000,
          capturedAt: nowMs - 1000,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
        ),
        NotificationRecord(
          id: 983,
          packageName: 'org.telegram.messenger',
          appName: 'Telegram',
          title: 'Old TG',
          text: '12 days old',
          postedAt: nowMs - 12 * dayMs,
          capturedAt: nowMs - 12 * dayMs,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
        ),
        NotificationRecord(
          id: 984,
          packageName: 'org.telegram.messenger',
          appName: 'Telegram',
          title: 'Starred TG',
          text: 'Keep me safe',
          postedAt: nowMs - 15 * dayMs,
          capturedAt: nowMs - 15 * dayMs,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: true,
        ),
      ],
    );
    addTearDown(api.dispose);

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();

    // 1 or 2 taps on DB Size must NOT open Storage Manager
    await tester.tap(find.text('DB Size'));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.tap(find.text('DB Size'));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('Storage & Cleanup'), findsNothing);

    // 3rd tap opens Storage & Cleanup
    await tester.tap(find.text('DB Size'));
    await tester.pumpAndSettle();
    expect(find.text('Storage & Cleanup'), findsOneWidget);
    expect(find.text('Matching: 3 notifications (1 images)'), findsOneWidget);

    // Filter by App (WhatsApp) + Date (Older than 7d) -> matches only Old WA (1)
    await tester.scrollUntilVisible(find.text('Pick apps...'), 150);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pick apps...'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('WhatsApp'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply (1 selected)'));
    await tester.pumpAndSettle();
    expect(find.text('Matching: 2 notifications (1 images)'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('Older than 7d'), 150);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Older than 7d'));
    await tester.pumpAndSettle();
    expect(find.text('Matching: 1 notifications (1 images)'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('Delete 1 matching'), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete 1 matching'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Matching: 0 notifications (0 images)'), findsOneWidget);

    // Wipe remaining non-starred records via Full Archive Reset
    await tester.scrollUntilVisible(find.text('Delete All Notifications'), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete All Notifications'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete All'));
    await tester.pumpAndSettle();

    // Starred record remains protected (1 left out of 4)
    await tester.scrollUntilVisible(find.text('1 records'), -200);
    await tester.pumpAndSettle();
    expect(find.text('1 records'), findsOneWidget);
  });

  testWidgets(
      '25. Concurrent Snapchat active call + WhatsApp incoming/missed call and compact detail image',
      (tester) async {
    final tmpDir = Directory.systemTemp.createTempSync('notistar_compact_img_');
    addTearDown(() {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });
    final pngBytes = Uint8List.fromList([
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
      0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
      0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
      0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
      0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
      0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
    ]);
    final snapIconFile = File('${tmpDir.path}/snap.png')
      ..writeAsBytesSync(pngBytes);

    final now = DateTime.now();
    final startMs = DateTime(now.year, now.month, now.day, 10, 0, 0)
        .millisecondsSinceEpoch;
    final snapCall = NotificationRecord(
      id: 970,
      notificationKey: '0|com.snapchat.android|970|call|0',
      packageName: 'com.snapchat.android',
      appName: 'Snapchat',
      title: 'Rohan',
      text: 'Ongoing call • Tap to return to call',
      category: 'call',
      postedAt: startMs,
      capturedAt: startMs,
      isOngoing: true,
      isGroupSummary: false,
      isStarred: false,
    );
    final snapMsgWithIcon = NotificationRecord(
      id: 971,
      notificationKey: '0|com.snapchat.android|971|msg|0',
      packageName: 'com.snapchat.android',
      appName: 'Snapchat',
      title: 'Meera',
      text: 'Sent you a Snap',
      category: 'msg',
      postedAt: startMs - 60000,
      capturedAt: startMs - 60000,
      isOngoing: false,
      isGroupSummary: false,
      isStarred: false,
      imagePath: snapIconFile.path,
    );

    final api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        callLogGranted: true,
        androidSdkInt: 36,
        manufacturer: 'Google',
        model: 'Pixel',
      ),
      initialRecords: [snapCall, snapMsgWithIcon],
    );

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    expect(find.text('In call • Started 10:00'), findsOneWidget);

    // Compact 44x44 thumbnail in Feed tile
    final feedImage = find.descendant(
      of: find.byType(ListView),
      matching: find.byType(Image),
    );
    expect(feedImage, findsOneWidget);
    final feedSize = tester.getSize(feedImage);
    expect(feedSize.width, 44);
    expect(feedSize.height, 44);

    // Incoming WhatsApp call arrives while Snapchat call is active
    api.emitEvent({
      'type': 'notification_added',
      'data': {
        'id': 972,
        'notificationKey': '0|com.whatsapp|972|call|0',
        'packageName': 'com.whatsapp',
        'appName': 'WhatsApp',
        'title': 'Priya',
        'text': 'Incoming voice call',
        'category': 'call',
        'postedAt': startMs + 30000,
        'capturedAt': startMs + 30000,
        'isOngoing': true,
        'isGroupSummary': false,
        'isStarred': false,
      },
    });
    await tester.pumpAndSettle();

    expect(find.text('Priya'), findsOneWidget);
    // Snapchat call stays live
    expect(find.text('In call • Started 10:00'), findsOneWidget);

    // WhatsApp incoming call ends as Missed without touching Snapchat call
    api.emitEvent({
      'type': 'notification_added',
      'data': {
        'id': 973,
        'notificationKey': '0|com.whatsapp|973|missed|0',
        'packageName': 'com.whatsapp',
        'appName': 'WhatsApp',
        'title': 'Missed voice call',
        'text': 'Priya',
        'category': 'call',
        'postedAt': startMs + 50000,
        'capturedAt': startMs + 50000,
        'isOngoing': false,
        'isGroupSummary': false,
        'isStarred': false,
      },
    });
    api.emitEvent({
      'type': 'notification_removed',
      'key': '0|com.whatsapp|972|call|0',
      'removedAt': startMs + 50000,
    });
    await tester.pumpAndSettle();

    expect(find.text('Missed'), findsAtLeastNWidgets(1));
    expect(find.text('In call • Started 10:00'), findsOneWidget);

    // Scroll to Meera's Snap, open Notification Details, and check compact 70x70 image
    await tester.scrollUntilVisible(
      find.text('Meera'),
      150,
      scrollable: find.descendant(
        of: find.byType(ListView).first,
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Meera'));
    await tester.pumpAndSettle();

    final imageCard = find.byKey(const ValueKey('detail_image_preview'));
    await tester.scrollUntilVisible(
      imageCard,
      150,
      scrollable: find
          .descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();

    final detailImage = find.descendant(
      of: imageCard,
      matching: find.byType(Image),
    );
    expect(detailImage, findsOneWidget);
    final detailSize = tester.getSize(detailImage);
    expect(detailSize.width, greaterThan(200));
    expect(detailSize.height, lessThanOrEqualTo(260));
    expect(find.text('Attached image'), findsNothing);
    expect(find.text('Tap to view full size'), findsNothing);

    await tester.tap(imageCard);
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('viewer_download_image')));
    await tester.pumpAndSettle();
    expect(api.savedImagePaths, [snapIconFile.path]);
    expect(
      find.text('Saved to Pictures/NotiStar/NotiStar_test.png'),
      findsOneWidget,
    );
  });

  testWidgets(
      '26. Minimal 2-item copy chooser (Body & Title only) and Open target action in Details',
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
        androidSdkInt: 36,
        manufacturer: 'Google',
        model: 'Pixel',
      ),
      initialRecords: [
        NotificationRecord(
          id: 980,
          notificationKey: '0|com.whatsapp|980|msg|0',
          packageName: 'com.whatsapp',
          appName: 'WhatsApp',
          title: 'Ananya',
          text: 'Check https://notistar.local/doc OTP 482910',
          conversationTitle: 'Project Team',
          category: 'msg',
          postedAt: nowMs - 10000,
          capturedAt: nowMs - 10000,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
          actionUri: 'https://notistar.local/doc',
        ),
      ],
    );

    String? copiedText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    // 1) Long-press shows ONLY raw body & raw title without headers/labels/extra rows
    await tester.longPress(
      find.text('Check https://notistar.local/doc OTP 482910'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Copy from notification'), findsNothing);
    expect(find.text('Body'), findsNothing);
    expect(find.text('Title'), findsNothing);
    expect(find.text('Title & Body'), findsNothing);
    expect(find.text('All details'), findsNothing);
    expect(find.byKey(const ValueKey('copy_option_header')), findsNothing);
    expect(find.byKey(const ValueKey('copy_option_title_body')), findsNothing);
    expect(find.byKey(const ValueKey('copy_option_all')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('copy_option_body')));
    await tester.pumpAndSettle();
    expect(copiedText, 'Check https://notistar.local/doc OTP 482910');

    // 2) Long-press and choose Title only
    await tester.longPress(
      find.text('Check https://notistar.local/doc OTP 482910'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('copy_option_title')));
    await tester.pumpAndSettle();
    expect(copiedText, 'Ananya');

    // 3) Detail sheet Copy message copies ONLY body and Open launches saved target
    await tester.tap(find.text('Check https://notistar.local/doc OTP 482910'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Copy message'));
    await tester.pumpAndSettle();
    expect(copiedText, 'Check https://notistar.local/doc OTP 482910');

    await tester.tap(find.byKey(const ValueKey('detail_open_target')));
    await tester.pumpAndSettle();
    expect(api.openedTargets, [
      {
        'notificationKey': '0|com.whatsapp|980|msg|0',
        'packageName': 'com.whatsapp',
        'actionUri': 'https://notistar.local/doc',
      },
    ]);
  });

  testWidgets(
      '27. Settings Screen Time Data manager deletes sessions by App, Date, and Delete All',
      (tester) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    const dayMs = 24 * 60 * 60 * 1000;
    final api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        callLogGranted: true,
        androidSdkInt: 36,
        manufacturer: 'Google',
        model: 'Pixel',
      ),
    );
    api.fakeScreenSessions.addAll([
      ScreenTimeSession(
        packageName: 'com.whatsapp',
        appName: 'WhatsApp',
        startAt: nowMs - 10 * dayMs,
        endAt: nowMs - 10 * dayMs + 600000,
        durationMs: 600000,
      ),
      ScreenTimeSession(
        packageName: 'com.whatsapp',
        appName: 'WhatsApp',
        startAt: nowMs - 120000,
        endAt: nowMs - 60000,
        durationMs: 60000,
      ),
      ScreenTimeSession(
        packageName: 'com.instagram.android',
        appName: 'Instagram',
        startAt: nowMs - 300000,
        endAt: nowMs - 180000,
        durationMs: 120000,
      ),
    ]);
    api.fakeScreenUnlocks.addAll([nowMs - 10 * dayMs, nowMs - 60000]);

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('Manage screen time data'), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manage screen time data'));
    await tester.pumpAndSettle();

    expect(find.text('Screen Time Data'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('2'), findsNWidgets(2)); // 2 unlocks & 2 apps

    // Pick WhatsApp + Older than 7d -> deletes only old WhatsApp session (1)
    await tester.tap(find.text('Pick apps...'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('WhatsApp'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply (1 selected)'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Older than 7d'));
    await tester.pumpAndSettle();
    expect(find.text('Delete 1 matching sessions'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Delete 1 matching sessions'),
      150,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete 1 matching sessions'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    expect(api.fakeScreenSessions.length, 2);

    // Wipe remaining screen time data via Full Reset
    await tester.scrollUntilVisible(
      find.text('Delete All Screen Time'),
      200,
    );
    await tester.ensureVisible(find.text('Delete All Screen Time'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete All Screen Time'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete All'));
    await tester.pumpAndSettle();

    expect(api.fakeScreenSessions, isEmpty);
    expect(api.fakeScreenUnlocks, isEmpty);
  });

  testWidgets(
      '28. Quick filter No ongoing toggles off cleanly without losing selected app when default is Apps',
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
        androidSdkInt: 36,
        manufacturer: 'Google',
        model: 'Pixel',
      ),
      initialRecords: [
        NotificationRecord(
          id: 990,
          notificationKey: '0|com.whatsapp|990|msg|0',
          packageName: 'com.whatsapp',
          appName: 'WhatsApp',
          title: 'Aarav',
          text: 'Regular message',
          postedAt: nowMs - 20000,
          capturedAt: nowMs - 20000,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
        ),
        NotificationRecord(
          id: 991,
          notificationKey: '0|com.whatsapp|991|ongoing|0',
          packageName: 'com.whatsapp',
          appName: 'WhatsApp',
          title: 'WhatsApp Web',
          text: 'WhatsApp Web is currently active',
          postedAt: nowMs - 10000,
          capturedAt: nowMs - 10000,
          isOngoing: true,
          isGroupSummary: false,
          isStarred: false,
        ),
        NotificationRecord(
          id: 992,
          notificationKey: '0|com.instagram.android|992|msg|0',
          packageName: 'com.instagram.android',
          appName: 'Instagram',
          title: 'Rhea',
          text: 'Liked your photo',
          postedAt: nowMs - 30000,
          capturedAt: nowMs - 30000,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
        ),
      ],
    );
    await api.updateSettings(
      showNoOngoingFilter: true,
      defaultFeedFilter: 'apps',
    );

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    // Default Apps view -> select WhatsApp -> shows both regular + ongoing WhatsApp items
    await tester.tap(find.text('WhatsApp'));
    await tester.pumpAndSettle();
    expect(find.text('Regular message'), findsOneWidget);
    expect(find.text('WhatsApp Web is currently active'), findsOneWidget);
    expect(find.text('Liked your photo'), findsNothing);

    // Select No ongoing -> hides WhatsApp Web ongoing while staying scoped to WhatsApp
    await tester.tap(find.widgetWithText(ChoiceChip, 'No ongoing'));
    await tester.pumpAndSettle();
    expect(find.text('Regular message'), findsOneWidget);
    expect(find.text('WhatsApp Web is currently active'), findsNothing);
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'No ongoing'))
          .selected,
      isTrue,
    );

    // Tap No ongoing again to un-select -> reveals ongoing WhatsApp Web again while keeping WhatsApp selected
    await tester.tap(find.widgetWithText(ChoiceChip, 'No ongoing'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'No ongoing'))
          .selected,
      isFalse,
    );
    expect(find.text('Regular message'), findsOneWidget);
    expect(find.text('WhatsApp Web is currently active'), findsOneWidget);
    expect(find.text('Liked your photo'), findsNothing);
  });

  testWidgets(
      '29. Storage Manager minimal UI opens Saved Images grid and deletes selected images',
      (tester) async {
    final tmpDir = Directory.systemTemp.createTempSync('notistar_saved_mgr_');
    addTearDown(() {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });
    final pngBytes = Uint8List.fromList([
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
      0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
      0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
      0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
      0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
      0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
    ]);
    final waFile = File('${tmpDir.path}/wa.png')..writeAsBytesSync(pngBytes);
    final tgFile = File('${tmpDir.path}/tg.png')..writeAsBytesSync(pngBytes);

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        callLogGranted: true,
        androidSdkInt: 36,
        manufacturer: 'Google',
        model: 'Pixel',
      ),
      initialRecords: [
        NotificationRecord(
          id: 995,
          packageName: 'com.whatsapp',
          appName: 'WhatsApp',
          title: 'Photo 1',
          text: 'Check this',
          postedAt: nowMs - 2000,
          capturedAt: nowMs - 2000,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
          imagePath: waFile.path,
        ),
        NotificationRecord(
          id: 996,
          packageName: 'org.telegram.messenger',
          appName: 'Telegram',
          title: 'Sticker 2',
          text: 'Sent a sticker',
          postedAt: nowMs - 1000,
          capturedAt: nowMs - 1000,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
          imagePath: tgFile.path,
        ),
      ],
    );

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.text('DB Size'));
      await tester.pump(const Duration(milliseconds: 80));
    }
    await tester.pumpAndSettle();

    expect(find.text('STORAGE'), findsOneWidget);
    expect(find.text('Manage images'), findsOneWidget);

    await tester.tap(find.text('Manage images'));
    await tester.pumpAndSettle();

    expect(find.text('Saved Images (2)'), findsOneWidget);
    expect(find.text('WhatsApp (1)'), findsOneWidget);
    expect(find.text('Telegram (1)'), findsOneWidget);

    // Long-press first grid thumbnail to select and delete just that one image
    await tester.longPress(find.byType(Image).first);
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete selected'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(find.text('Saved Images (1)'), findsOneWidget);
    // Notification records themselves stay archived (2 notifications, 1 image left)
    final remainingImages = await api.getSavedImageRecords();
    expect(remainingImages.length, 1);
  });

  testWidgets(
      'Detail sheet hides Status/Channel/Category/Storage and shows Dismissed time; Feed hides System UI tag by default and allows muting from card',
      (WidgetTester tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final sysUiActive = NotificationRecord(
      id: 201,
      notificationKey: '0|com.android.systemui|1|null|0',
      packageName: 'com.android.systemui',
      appName: 'Phone System',
      title: 'USB debugging connected',
      text: 'Tap to turn off USB debugging',
      postedAt: now - 120000,
      capturedAt: now - 120000,
      isOngoing: false,
      isGroupSummary: false,
      isStarred: false,
      channelId: 'DEVELOPER',
      category: 'sys',
    );
    final whatsappDismissed = NotificationRecord(
      id: 202,
      notificationKey: '0|com.whatsapp|2|null|101',
      packageName: 'com.whatsapp',
      appName: 'WhatsApp',
      title: 'Rahul',
      text: 'Catch up at 7?',
      postedAt: now - 60000,
      capturedAt: now - 60000,
      removedAt: now - 30000,
      isOngoing: false,
      isGroupSummary: false,
      isStarred: false,
      channelId: 'messages',
      category: 'msg',
    );

    final api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        callLogGranted: true,
        androidSdkInt: 36,
        manufacturer: 'Google',
        model: 'Pixel',
      ),
      initialSettings: const CaptureSettings(
        captureEnabled: true,
        keepAliveEnabled: false,
        dedupWindowMs: 1000,
        ignoredPackages: {},
        systemUiMode: 'on',
      ),
      initialRecords: [sysUiActive, whatsappDismissed],
    );
    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    // All tags (including System UI) are visible on Feed by default
    expect(find.text('System UI'), findsOneWidget);
    // Tap Phone System active card -> shows Dismissed: Active in shade
    await tester.tap(find.text('Tap to turn off USB debugging'));
    await tester.pumpAndSettle();
    expect(find.text('Dismissed'), findsOneWidget);
    expect(find.text('Active in shade'), findsOneWidget);
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();

    // Tap WhatsApp dismissed card -> opens detail sheet with Dismissed timestamp & hidden Status/Channel/Category/Storage
    await tester.tap(find.text('Catch up at 7?'));
    await tester.pumpAndSettle();

    expect(find.text('Dismissed'), findsOneWidget);
    expect(find.text('Active in shade'), findsNothing);
    expect(find.text('Status'), findsNothing);
    expect(find.text('Channel'), findsNothing);
    expect(find.text('Category'), findsNothing);
    expect(find.text('Storage'), findsNothing);

    // Close detail sheet
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();

    // Verify Star and Mute buttons sit compactly together on the same card and Feed Mute asks for confirmation
    final waStarRect = tester.getRect(find.byTooltip('Star').first);
    final waMuteRect = tester.getRect(find.byTooltip('Mute WhatsApp'));
    expect(waMuteRect.left - waStarRect.right, lessThanOrEqualTo(6));

    await tester.tap(find.byTooltip('Mute WhatsApp'));
    await tester.pumpAndSettle();
    expect(find.text('Mute WhatsApp?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(api.settings.ignoredPackages.contains('com.whatsapp'), isFalse);

    await tester.tap(find.byTooltip('Mute WhatsApp'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Mute'));
    await tester.pumpAndSettle();
    expect(api.settings.ignoredPackages.contains('com.whatsapp'), isTrue);
    expect(find.text('Catch up at 7?'), findsNothing);

    // Toggle Show tags OFF in Settings + block capture via Muted apps & Settings -> Stop capturing apps
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Show tags'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Show tags'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show tags'));
    await tester.pumpAndSettle();
    expect(api.settings.showTags, isFalse);

    await tester.scrollUntilVisible(
      find.text('Muted apps (1)'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Muted apps (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Muted apps (1)'));
    await tester.pumpAndSettle();
    expect(find.text("Don't save"), findsOneWidget);
    await tester.tap(find.text("Don't save"));
    await tester.pumpAndSettle();
    expect(
      api.settings.blockedCapturePackages.contains('com.whatsapp'),
      isTrue,
    );
    expect(find.text('Stopped'), findsOneWidget);

    // Close Muted apps sheet and test Settings -> Stop capturing apps sheet
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Stop capturing apps (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stop capturing apps (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Stop Capturing Apps'), findsOneWidget);
    await tester.tap(find.text('Phone System'));
    await tester.pumpAndSettle();
    expect(
      api.settings.blockedCapturePackages.contains('com.android.systemui'),
      isTrue,
    );
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();

    // Return to Feed and confirm tags are now hidden
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('System UI'), findsNothing);
  });

  testWidgets(
      'WhatsApp msg category mentioning call keywords stays a message and delayed auto-downloaded image updates card live',
      (WidgetTester tester) async {
    final tmpDir = Directory.systemTemp.createTempSync('notistar_wa_media_');
    addTearDown(() {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });
    final pngBytes = Uint8List.fromList([
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
      0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
      0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
      0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
      0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
      0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
    ]);
    final downloadedImg = File('${tmpDir.path}/wa_downloaded.png')
      ..writeAsBytesSync(pngBytes);

    final now = DateTime.now().millisecondsSinceEpoch;
    final chatWithCallWords = NotificationRecord(
      id: 301,
      notificationKey: '0|com.whatsapp|10|null|100',
      packageName: 'com.whatsapp',
      appName: 'WhatsApp',
      title: 'Aarav',
      text: 'Missed call earlier? Our video call ended too soon',
      postedAt: now - 5000,
      capturedAt: now - 5000,
      isOngoing: false,
      isGroupSummary: false,
      isStarred: false,
      category: 'msg',
    );
    final pendingPhoto = NotificationRecord(
      id: 302,
      notificationKey: '0|com.whatsapp|11|null|100',
      packageName: 'com.whatsapp',
      appName: 'WhatsApp',
      title: 'Neha',
      text: '📷 Photo',
      postedAt: now - 2000,
      capturedAt: now - 2000,
      isOngoing: false,
      isGroupSummary: false,
      isStarred: false,
      category: 'msg',
    );

    expect(chatWithCallWords.isCall, isFalse);

    final api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        callLogGranted: true,
        androidSdkInt: 36,
        manufacturer: 'Google',
        model: 'Pixel',
      ),
      initialRecords: [chatWithCallWords, pendingPhoto],
    );
    addTearDown(api.dispose);

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    expect(find.byType(Image), findsNothing);

    // Delayed auto-download finishes and native emits notification_updated with imagePath
    api.emitEvent({
      'type': 'notification_updated',
      'data': {
        'id': 302,
        'notificationKey': '0|com.whatsapp|11|null|100',
        'packageName': 'com.whatsapp',
        'appName': 'WhatsApp',
        'title': 'Neha',
        'text': '📷 Photo',
        'postedAt': now - 2000,
        'capturedAt': now - 2000,
        'isOngoing': false,
        'isGroupSummary': false,
        'isStarred': false,
        'category': 'msg',
        'imagePath': downloadedImg.path,
      },
    });
    await tester.pumpAndSettle();

    expect(find.text('📷 Photo'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);

    // Switching to Calls filter hides chat messages even when text mentions "call"
    await tester.tap(find.widgetWithText(ChoiceChip, 'Calls'));
    await tester.pumpAndSettle();
    expect(
      find.text('Missed call earlier? Our video call ended too soon'),
      findsNothing,
    );
  });

  testWidgets(
      'Screen Time Sun-Sat weekly bars leave future days blank and browse previous weeks interactively',
      (WidgetTester tester) async {
    const labels = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
    final sunToday = DateTime(2026, 12, 13).millisecondsSinceEpoch;
    final queriedOffsets = <int>[];

    final api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        callLogGranted: true,
        androidSdkInt: 36,
        manufacturer: 'Google',
        model: 'Pixel',
      ),
      screenTimeReportBuilder: (dayOffset) {
        queriedOffsets.add(dayOffset);
        final isPrevWeek = dayOffset >= 1;
        final weekOffsetStart = isPrevWeek ? 7 : 0;
        final weekSunMs = sunToday - (weekOffsetStart * 86400000);
        final dailyTotals = List<ScreenTimeDailyTotal>.generate(7, (idx) {
          final offset = weekOffsetStart - idx;
          final dayMs = weekSunMs + (idx * 86400000);
          return ScreenTimeDailyTotal(
            dayOffset: offset,
            dayStartMs: dayMs,
            label: labels[idx],
            totalMs: offset < 0 ? 0 : (isPrevWeek ? (45 + idx * 10) * 60000 : 120 * 60000),
            unlockCount: offset < 0 ? 0 : 12,
          );
        });
        return ScreenTimeReport(
          usageAccessGranted: true,
          appBlockerEnabled: true,
          dayOffset: dayOffset,
          dayStartMs: sunToday - (dayOffset * 86400000),
          dayEndMs: sunToday - (dayOffset * 86400000) + 3600000,
          totalScreenTimeMs: isPrevWeek
              ? ((45 + (7 - dayOffset) * 10) * 60000)
              : 120 * 60000,
          unlockCount: 12,
          launchCount: 6,
          notificationCount: 4,
          dailyTotals: dailyTotals,
          hourlyMs: List<int>.filled(24, 0),
          apps: const [],
        );
      },
    );
    addTearDown(api.dispose);

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Screen Time'));
    await tester.pumpAndSettle();

    expect(find.text('Dec 13–19'), findsOneWidget);
    expect(find.text('2h'), findsOneWidget);

    // Tapping a future blank day (Mon) on current Sunday week does nothing
    final callsBeforeFutureTap = queriedOffsets.length;
    await tester.tap(find.text('Mon'));
    await tester.pumpAndSettle();
    expect(queriedOffsets.length, callsBeforeFutureTap);

    // Jump to previous week (Dec 6–12) via interactive week bar arrow
    await tester.tap(find.byTooltip('Previous week'));
    await tester.pumpAndSettle();
    expect(queriedOffsets.last, 7);
    expect(find.text('Dec 6–12'), findsOneWidget);

    // Tapping Tuesday in previous week selects that day (dayOffset = 5 -> 45 + 20 = 65m -> 1h 5m)
    await tester.tap(find.text('Tue'));
    await tester.pumpAndSettle();
    expect(queriedOffsets.last, 5);
    expect(find.text('1h 5m'), findsOneWidget);

    // Return to current week via Next week button
    await tester.tap(find.byTooltip('Next week'));
    await tester.pumpAndSettle();
    expect(find.text('Dec 13–19'), findsOneWidget);
  });

  testWidgets(
      'System UI notifications default to On and toggle between Off, On, and Mute cleanly',
      (WidgetTester tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        callLogGranted: true,
        androidSdkInt: 36,
        manufacturer: 'Google',
        model: 'Pixel',
      ),
      initialRecords: [
        NotificationRecord(
          id: 401,
          notificationKey: '0|com.android.systemui|1|null|0',
          packageName: 'com.android.systemui',
          appName: 'System UI',
          title: 'Charging slowly',
          text: 'Check cable',
          postedAt: now - 1000,
          capturedAt: now - 1000,
          isOngoing: true,
          isGroupSummary: false,
          isStarred: false,
        ),
        NotificationRecord(
          id: 402,
          notificationKey: '0|android|2|null|0',
          packageName: 'android',
          appName: 'Android System',
          title: 'USB debugging connected',
          text: 'Tap to disable',
          postedAt: now - 2000,
          capturedAt: now - 2000,
          isOngoing: true,
          isGroupSummary: false,
          isStarred: false,
        ),
      ],
    );
    addTearDown(api.dispose);

    expect(api.settings.systemUiMode, 'on');

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    // On (default) shows existing System UI and Android System notifications on Feed
    expect(find.text('Charging slowly'), findsOneWidget);
    expect(find.text('USB debugging connected'), findsOneWidget);
    expect(find.text('Apps (2)'), findsOneWidget);

    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('System UI notifications'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Mute'));
    await tester.pumpAndSettle();

    expect(find.text('Captured and shown in Feed'), findsOneWidget);

    // Choose Off (Hides existing from Feed & stops capturing new alerts)
    await tester.tap(find.text('Off'));
    await tester.pumpAndSettle();
    expect(api.settings.systemUiMode, 'off');
    expect(
      find.text('Hidden from Feed; new alerts not captured'),
      findsOneWidget,
    );

    // Verify back on Feed hides existing System UI & Android System cards when Off
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Charging slowly'), findsNothing);
    expect(find.text('USB debugging connected'), findsNothing);
    expect(find.text('Apps (0)'), findsOneWidget);

    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('System UI notifications'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Mute'));
    await tester.pumpAndSettle();

    // Choose Mute (Not in Feed, shown in Muted apps)
    await tester.tap(find.text('Mute'));
    await tester.pumpAndSettle();
    expect(api.settings.systemUiMode, 'mute');
    expect(api.settings.ignoredPackages.contains('com.android.systemui'), isTrue);
    expect(
      find.text('Hidden from Feed, viewable in Muted apps'),
      findsOneWidget,
    );

    await tester.scrollUntilVisible(
      find.text('Muted apps (1)'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Muted apps (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Muted apps (1)'), findsOneWidget);

    // Verify back on Feed hides the System UI card when muted
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Charging slowly'), findsNothing);
  });

  testWidgets(
      'NotificationTile deduplicates redundant conversationTitle prefix and promotes placeholder media card cleanly',
      (WidgetTester tester) async {
    final tmpDir = Directory.systemTemp.createTempSync('notistar_ig_reel_');
    addTearDown(() {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });
    final pngBytes = Uint8List.fromList([
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
      0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
      0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
      0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
      0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
      0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
    ]);
    final reelThumb = File('${tmpDir.path}/ig_reel.png')
      ..writeAsBytesSync(pngBytes);

    final now = DateTime.now().millisecondsSinceEpoch;
    final api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        callLogGranted: true,
        androidSdkInt: 36,
        manufacturer: 'Google',
        model: 'Pixel',
      ),
      initialRecords: [
        NotificationRecord(
          id: 501,
          notificationKey: '0|com.instagram.android|ig1|direct|0',
          packageName: 'com.instagram.android',
          appName: 'Instagram',
          title: 'theabhirajrathod: rushikesh pardeshi',
          conversationTitle: 'theabhirajrathod',
          text: 'rushikesh pardeshi: 📷 Photo',
          postedAt: now - 1000,
          capturedAt: now - 1000,
          isOngoing: false,
          isGroupSummary: false,
          isStarred: false,
          channelId: 'ig_direct',
          imagePath: reelThumb.path,
        ),
      ],
    );
    addTearDown(api.dispose);

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    // Redundant "theabhirajrathod • theabhirajrathod: ..." prefix is deduplicated cleanly
    expect(find.text('theabhirajrathod: rushikesh pardeshi'), findsOneWidget);
    expect(
      find.text('theabhirajrathod • theabhirajrathod: rushikesh pardeshi'),
      findsNothing,
    );

    // Live update promoting placeholder to actual reel label keeps 1 card & preserves image
    api.emitEvent({
      'type': 'notification_updated',
      'data': {
        'id': 501,
        'notificationKey': '0|com.instagram.android|ig1|direct|0',
        'packageName': 'com.instagram.android',
        'appName': 'Instagram',
        'title': 'theabhirajrathod: rushikesh pardeshi',
        'conversationTitle': 'theabhirajrathod',
        'text': 'rushikesh pardeshi: Sent a reel by sufiyan_s07_',
        'postedAt': now - 1000,
        'capturedAt': now - 1000,
        'isOngoing': false,
        'isGroupSummary': false,
        'isStarred': false,
        'channelId': 'ig_direct',
        'imagePath': reelThumb.path,
      },
    });
    await tester.pumpAndSettle();

    expect(
      find.text('rushikesh pardeshi: Sent a reel by sufiyan_s07_'),
      findsOneWidget,
    );
    expect(find.text('rushikesh pardeshi: 📷 Photo'), findsNothing);
    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets(
      'Muted apps resolves System UI label with 0 notifications and Screen Time honors rollingSevenDayAvgMs on Sunday',
      (WidgetTester tester) async {
    final sunToday = DateTime(2026, 12, 13).millisecondsSinceEpoch;
    final api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        callLogGranted: true,
        androidSdkInt: 36,
        manufacturer: 'Google',
        model: 'Pixel',
      ),
      screenTimeReportBuilder: (dayOffset) => ScreenTimeReport(
        usageAccessGranted: true,
        appBlockerEnabled: true,
        dayOffset: dayOffset,
        dayStartMs: sunToday,
        dayEndMs: sunToday + 3600000,
        totalScreenTimeMs: 60 * 60000,
        unlockCount: 10,
        launchCount: 4,
        notificationCount: 0,
        rollingSevenDayAvgMs: 120 * 60000,
        dailyTotals: [
          ScreenTimeDailyTotal(
            dayOffset: 0,
            dayStartMs: sunToday,
            label: 'Sun',
            totalMs: 60 * 60000,
            unlockCount: 10,
          ),
        ],
        hourlyMs: List<int>.filled(24, 0),
        apps: const [],
      ),
    );
    addTearDown(api.dispose);

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    // Screen Time shows real rolling 7-day average (2h) rather than Today's 1h on Sunday
    await tester.tap(find.text('Screen Time'));
    await tester.pumpAndSettle();
    expect(find.text('7-day average: 2h'), findsOneWidget);
    expect(find.text('↓ 50% vs avg'), findsOneWidget);

    // Return to Feed -> Settings -> set System UI to Mute with 0 stored System UI records
    await tester.tap(find.text('Feed'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('System UI notifications'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Mute'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mute'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Muted apps (1)'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Muted apps (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Muted apps (1)'));
    await tester.pumpAndSettle();

    // Friendly "System UI" label shown instead of raw "com.android.systemui"
    expect(find.text('System UI'), findsOneWidget);
    expect(find.text('0 hidden notifications'), findsOneWidget);
    expect(find.text('com.android.systemui'), findsNothing);
  });

  testWidgets(
      'Transport media notifications render in Feed and are excluded from Calls filter',
      (WidgetTester tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final mediaRecord = NotificationRecord(
      id: 501,
      notificationKey: '0|com.android.chrome|101|null|1000',
      packageName: 'com.android.chrome',
      appName: 'Chrome',
      title: 'Video Call Prank - YouTube',
      text: 'YouTube',
      category: 'transport',
      postedAt: now - 1000,
      capturedAt: now - 1000,
      isOngoing: true,
      isGroupSummary: false,
      isStarred: false,
    );
    expect(mediaRecord.isCall, isFalse);

    final api = FakeNotistarApi(
      status: const ServiceStatus(
        notificationAccessGranted: true,
        listenerConnected: true,
        batteryOptimizationIgnored: true,
        keepAliveRunning: true,
        postNotificationsGranted: true,
        callLogGranted: true,
        androidSdkInt: 36,
        manufacturer: 'Google',
        model: 'Pixel',
      ),
      initialRecords: [mediaRecord],
    );
    addTearDown(api.dispose);

    await tester.pumpWidget(NotistarApp(api: api));
    await tester.pumpAndSettle();

    expect(find.text('Video Call Prank - YouTube'), findsOneWidget);
    expect(find.text('Ongoing'), findsOneWidget);

    await tester.tap(find.text('Calls'));
    await tester.pumpAndSettle();

    expect(find.text('Video Call Prank - YouTube'), findsNothing);
  });
}
