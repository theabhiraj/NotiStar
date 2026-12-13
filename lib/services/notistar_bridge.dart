import 'dart:async';

import 'package:flutter/services.dart';

import '../models/notification_models.dart';

abstract class NotistarApi {
  Stream<Map<dynamic, dynamic>> get events;
  Future<ServiceStatus> getStatus();
  Future<ServiceStatus> ensureListenerBound();
  Future<void> openNotificationAccessSettings();
  Future<void> openNotificationAccessDetailSettings();
  Future<void> requestIgnoreBatteryOptimizations();
  Future<void> openAppDetailsSettings();
  Future<void> requestPostNotificationsPermission();
  Future<void> requestCallLogPermission();
  Future<int> syncCallLog();
  Future<List<NotificationRecord>> getNotifications({
    int limit = 100,
    int offset = 0,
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
  });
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
  });
  Future<List<NotificationRecord>> getPersonCallHistory({
    String? personName,
    String? phoneNumber,
    int limit = 200,
  });
  Future<List<AppSummary>> getAppSummaries({
    bool onlyMuted = false,
  });
  Future<ArchiveStats> getStats();
  Future<bool> setStarred(int id, bool starred);
  Future<bool> deleteNotification(int id);
  Future<int> deleteNotifications(List<int> ids);
  Future<int> deleteOlderThan(int days);
  Future<int> clearAll({bool keepStarred = true});
  Future<StorageBreakdown> getStorageBreakdown();
  Future<StorageDeletePreview> previewDeleteByFilter({
    List<String>? packageNames,
    int? fromMs,
    int? toMs,
    int? olderThanDays,
    bool includeStarred = false,
  });
  Future<int> deleteByFilter({
    List<String>? packageNames,
    int? fromMs,
    int? toMs,
    int? olderThanDays,
    bool includeStarred = false,
  });
  Future<int> clearSavedImages();
  Future<List<NotificationRecord>> getSavedImageRecords({
    String? packageName,
    int limit = 300,
  });
  Future<int> deleteSavedImagesByIds(List<int> ids);
  Future<ScreenTimeStorageBreakdown> getScreenTimeStorageBreakdown();
  Future<ScreenTimeDeletePreview> previewDeleteScreenTime({
    List<String>? packageNames,
    int? fromMs,
    int? toMs,
    int? olderThanDays,
  });
  Future<int> deleteScreenTimeByFilter({
    List<String>? packageNames,
    int? fromMs,
    int? toMs,
    int? olderThanDays,
  });
  Future<String?> saveNotificationImage(String imagePath);
  Future<String> openNotificationTarget({
    String? notificationKey,
    String? packageName,
    String? actionUri,
  });
  Future<CaptureSettings> getSettings();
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
  });
  Future<Uint8List?> getAppIcon(String packageName);
  Future<void> moveTaskToBack();
  Future<bool> openUsageAccessSettings();
  Future<bool> openAccessibilitySettings();
  Future<ScreenTimeReport> getScreenTimeReport({
    int dayOffset = 0,
    int? dayStartMs,
  });
  Future<bool> setScreenTimeGoal({String? packageName, required int goalMinutes});
  Future<bool> setStrictLimitMode(bool strict, {String? packageName});
  Future<List<ScreenTimeAppUsage>> getInstalledApps();
  Future<ExportResult> exportJson();
  Future<ImportResult> importJson();
}

class MethodChannelNotistarApi implements NotistarApi {
  MethodChannelNotistarApi._();

  static final MethodChannelNotistarApi instance = MethodChannelNotistarApi._();

  static const MethodChannel _methodChannel =
      MethodChannel('com.abhiraj.notistar/methods');
  static const EventChannel _eventChannel =
      EventChannel('com.abhiraj.notistar/events');

  final Map<String, Uint8List?> _iconCache = {};
  final Map<String, Future<Uint8List?>> _pendingIconRequests = {};
  Stream<Map<dynamic, dynamic>>? _broadcastEvents;

  @override
  Stream<Map<dynamic, dynamic>> get events {
    _broadcastEvents ??= _eventChannel
        .receiveBroadcastStream()
        .where((event) => event is Map)
        .cast<Map<dynamic, dynamic>>();
    return _broadcastEvents!;
  }

  @override
  Future<ServiceStatus> getStatus() async {
    final map = await _methodChannel.invokeMethod<Map<dynamic, dynamic>>('getStatus');
    return map == null ? ServiceStatus.initial : ServiceStatus.fromMap(map);
  }

  @override
  Future<ServiceStatus> ensureListenerBound() async {
    final map =
        await _methodChannel.invokeMethod<Map<dynamic, dynamic>>('ensureListenerBound');
    return map == null ? ServiceStatus.initial : ServiceStatus.fromMap(map);
  }

  @override
  Future<void> openNotificationAccessSettings() async {
    await _methodChannel.invokeMethod<void>('openNotificationAccessSettings');
  }

  @override
  Future<void> openNotificationAccessDetailSettings() async {
    await _methodChannel.invokeMethod<void>('openNotificationAccessDetailSettings');
  }

  @override
  Future<void> requestIgnoreBatteryOptimizations() async {
    await _methodChannel.invokeMethod<void>('requestIgnoreBatteryOptimizations');
  }

  @override
  Future<void> openAppDetailsSettings() async {
    await _methodChannel.invokeMethod<void>('openAppDetailsSettings');
  }

  @override
  Future<void> requestPostNotificationsPermission() async {
    await _methodChannel.invokeMethod<void>('requestPostNotificationsPermission');
  }

  @override
  Future<void> requestCallLogPermission() async {
    await _methodChannel.invokeMethod<void>('requestCallLogPermission');
  }

  @override
  Future<int> syncCallLog() async {
    final res = await _methodChannel.invokeMethod<int>('syncCallLog');
    return res ?? 0;
  }

  @override
  Future<List<NotificationRecord>> getNotifications({
    int limit = 100,
    int offset = 0,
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
    final list = await _methodChannel.invokeMethod<List<dynamic>>(
      'getNotifications',
      {
        'limit': limit,
        'offset': offset,
        'search': search,
        'searchField': searchField,
        'packageName': packageName,
        'packageNames': packageNames,
        'filterMode': filterMode,
        'starredOnly': starredOnly,
        'includeMuted': includeMuted,
        'fromMs': fromMs,
        'toMs': toMs,
        'sortOrder': sortOrder,
      },
    );
    if (list == null) return [];
    return list
        .whereType<Map<dynamic, dynamic>>()
        .map(NotificationRecord.fromMap)
        .toList();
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
    final count = await _methodChannel.invokeMethod<int>(
      'countNotifications',
      {
        'search': search,
        'searchField': searchField,
        'packageName': packageName,
        'packageNames': packageNames,
        'filterMode': filterMode,
        'starredOnly': starredOnly,
        'includeMuted': includeMuted,
        'fromMs': fromMs,
        'toMs': toMs,
      },
    );
    return count ?? 0;
  }

  @override
  Future<List<NotificationRecord>> getPersonCallHistory({
    String? personName,
    String? phoneNumber,
    int limit = 200,
  }) async {
    final list = await _methodChannel.invokeMethod<List<dynamic>>(
      'getPersonCallHistory',
      {
        'personName': personName,
        'phoneNumber': phoneNumber,
        'limit': limit,
      },
    );
    if (list == null) return [];
    return list
        .whereType<Map<dynamic, dynamic>>()
        .map(NotificationRecord.fromMap)
        .toList();
  }

  @override
  Future<List<AppSummary>> getAppSummaries({
    bool onlyMuted = false,
  }) async {
    final list = await _methodChannel.invokeMethod<List<dynamic>>(
      'getAppSummaries',
      {
        'onlyMuted': onlyMuted,
      },
    );
    if (list == null) return [];
    return list
        .whereType<Map<dynamic, dynamic>>()
        .map(AppSummary.fromMap)
        .toList();
  }

  @override
  Future<ArchiveStats> getStats() async {
    final map = await _methodChannel.invokeMethod<Map<dynamic, dynamic>>('getStats');
    return map == null ? ArchiveStats.empty : ArchiveStats.fromMap(map);
  }

  @override
  Future<bool> setStarred(int id, bool starred) async {
    final res = await _methodChannel.invokeMethod<bool>(
      'setStarred',
      {'id': id, 'starred': starred},
    );
    return res ?? false;
  }

  @override
  Future<bool> deleteNotification(int id) async {
    final res = await _methodChannel.invokeMethod<bool>(
      'deleteNotification',
      {'id': id},
    );
    return res ?? false;
  }

  @override
  Future<int> deleteNotifications(List<int> ids) async {
    if (ids.isEmpty) return 0;
    final res = await _methodChannel.invokeMethod<int>(
      'deleteNotifications',
      {'ids': ids},
    );
    return res ?? 0;
  }

  @override
  Future<int> deleteOlderThan(int days) async {
    final res = await _methodChannel.invokeMethod<int>(
      'deleteOlderThan',
      {'days': days},
    );
    return res ?? 0;
  }

  @override
  Future<String?> saveNotificationImage(String imagePath) async {
    return _methodChannel.invokeMethod<String>(
      'saveNotificationImage',
      {'imagePath': imagePath},
    );
  }

  @override
  Future<String> openNotificationTarget({
    String? notificationKey,
    String? packageName,
    String? actionUri,
  }) async {
    final res = await _methodChannel.invokeMethod<String>(
      'openNotificationTarget',
      {
        'notificationKey': notificationKey,
        'packageName': packageName,
        'actionUri': actionUri,
      },
    );
    return res ?? 'unavailable';
  }

  @override
  Future<int> clearAll({bool keepStarred = true}) async {
    final res = await _methodChannel.invokeMethod<int>(
      'clearAll',
      {'keepStarred': keepStarred},
    );
    return res ?? 0;
  }

  @override
  Future<CaptureSettings> getSettings() async {
    final map = await _methodChannel.invokeMethod<Map<dynamic, dynamic>>('getSettings');
    return map == null ? CaptureSettings.defaults : CaptureSettings.fromMap(map);
  }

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
    final args = <String, dynamic>{};
    if (captureEnabled != null) args['captureEnabled'] = captureEnabled;
    if (keepAliveEnabled != null) args['keepAliveEnabled'] = keepAliveEnabled;
    if (dedupWindowMs != null) args['dedupWindowMs'] = dedupWindowMs;
    if (togglePackageName != null && toggleIgnored != null) {
      args['togglePackageName'] = togglePackageName;
      args['toggleIgnored'] = toggleIgnored;
    }
    if (toggleBlockedPackageName != null && toggleBlockedCapture != null) {
      args['toggleBlockedPackageName'] = toggleBlockedPackageName;
      args['toggleBlockedCapture'] = toggleBlockedCapture;
    }
    if (defaultFeedFilter != null) {
      args['defaultFeedFilter'] = defaultFeedFilter;
    }
    if (showNoOngoingFilter != null) {
      args['showNoOngoingFilter'] = showNoOngoingFilter;
    }
    if (showTags != null) {
      args['showTags'] = showTags;
    }
    if (systemUiMode != null) {
      args['systemUiMode'] = systemUiMode;
    }
    if (themeMode != null) {
      args['themeMode'] = themeMode;
    }
    final map = await _methodChannel.invokeMethod<Map<dynamic, dynamic>>(
      'updateSettings',
      args,
    );
    return map == null ? CaptureSettings.defaults : CaptureSettings.fromMap(map);
  }

  @override
  Future<Uint8List?> getAppIcon(String packageName) {
    if (_iconCache.containsKey(packageName)) {
      return Future.value(_iconCache[packageName]);
    }
    final pending = _pendingIconRequests[packageName];
    if (pending != null) return pending;

    final future = _methodChannel
        .invokeMethod<Uint8List>('getAppIcon', {'packageName': packageName})
        .then((bytes) {
      if (_iconCache.length > 200) {
        _iconCache.clear();
      }
      _iconCache[packageName] = bytes;
      _pendingIconRequests.remove(packageName);
      return bytes;
    }).catchError((_) {
      _pendingIconRequests.remove(packageName);
      return null;
    });

    _pendingIconRequests[packageName] = future;
    return future;
  }

  @override
  Future<void> moveTaskToBack() async {
    await _methodChannel.invokeMethod<void>('moveTaskToBack');
  }

  @override
  Future<bool> openUsageAccessSettings() async {
    final res = await _methodChannel.invokeMethod<bool>('openUsageAccessSettings');
    return res ?? false;
  }

  @override
  Future<bool> openAccessibilitySettings() async {
    final res = await _methodChannel.invokeMethod<bool>('openAccessibilitySettings');
    return res ?? false;
  }

  @override
  Future<ScreenTimeReport> getScreenTimeReport({
    int dayOffset = 0,
    int? dayStartMs,
  }) async {
    final map = await _methodChannel.invokeMethod<Map<dynamic, dynamic>>(
      'getScreenTimeReport',
      {
        'dayOffset': dayOffset,
        'dayStartMs': ?dayStartMs,
      },
    );
    if (map == null) return ScreenTimeReport.empty;
    return ScreenTimeReport.fromMap(map);
  }

  @override
  Future<bool> setScreenTimeGoal({
    String? packageName,
    required int goalMinutes,
  }) async {
    final res = await _methodChannel.invokeMethod<bool>(
      'setScreenTimeGoal',
      {'packageName': packageName, 'goalMinutes': goalMinutes},
    );
    return res ?? false;
  }

  @override
  Future<bool> setStrictLimitMode(bool strict, {String? packageName}) async {
    final res = await _methodChannel.invokeMethod<bool>(
      'setStrictLimitMode',
      {
        'strict': strict,
        'packageName': ?packageName,
      },
    );
    return res ?? false;
  }

  @override
  Future<List<ScreenTimeAppUsage>> getInstalledApps() async {
    final list =
        await _methodChannel.invokeMethod<List<dynamic>>('getInstalledApps');
    if (list == null) return [];
    return list
        .whereType<Map<dynamic, dynamic>>()
        .map(ScreenTimeAppUsage.fromMap)
        .toList();
  }

  @override
  Future<StorageBreakdown> getStorageBreakdown() async {
    final map = await _methodChannel
        .invokeMethod<Map<dynamic, dynamic>>('getStorageBreakdown');
    if (map == null) return StorageBreakdown.empty;
    return StorageBreakdown.fromMap(map);
  }

  @override
  Future<StorageDeletePreview> previewDeleteByFilter({
    List<String>? packageNames,
    int? fromMs,
    int? toMs,
    int? olderThanDays,
    bool includeStarred = false,
  }) async {
    final map = await _methodChannel.invokeMethod<Map<dynamic, dynamic>>(
      'previewDeleteByFilter',
      {
        'packageNames': ?packageNames,
        'fromMs': ?fromMs,
        'toMs': ?toMs,
        'olderThanDays': ?olderThanDays,
        'includeStarred': includeStarred,
      },
    );
    if (map == null) return StorageDeletePreview.empty;
    return StorageDeletePreview.fromMap(map);
  }

  @override
  Future<int> deleteByFilter({
    List<String>? packageNames,
    int? fromMs,
    int? toMs,
    int? olderThanDays,
    bool includeStarred = false,
  }) async {
    final res = await _methodChannel.invokeMethod<int>(
      'deleteByFilter',
      {
        'packageNames': ?packageNames,
        'fromMs': ?fromMs,
        'toMs': ?toMs,
        'olderThanDays': ?olderThanDays,
        'includeStarred': includeStarred,
      },
    );
    return res ?? 0;
  }

  @override
  Future<int> clearSavedImages() async {
    final map = await _methodChannel
        .invokeMethod<Map<dynamic, dynamic>>('clearSavedImages');
    return (map?['removedFiles'] as num?)?.toInt() ?? 0;
  }

  @override
  Future<List<NotificationRecord>> getSavedImageRecords({
    String? packageName,
    int limit = 300,
  }) async {
    final list = await _methodChannel.invokeMethod<List<dynamic>>(
      'getSavedImageRecords',
      {
        'packageName': ?packageName,
        'limit': limit,
      },
    );
    if (list == null) return [];
    return list
        .whereType<Map<dynamic, dynamic>>()
        .map(NotificationRecord.fromMap)
        .toList();
  }

  @override
  Future<int> deleteSavedImagesByIds(List<int> ids) async {
    if (ids.isEmpty) return 0;
    final res = await _methodChannel.invokeMethod<int>(
      'deleteSavedImagesByIds',
      {'ids': ids},
    );
    return res ?? 0;
  }

  @override
  Future<ScreenTimeStorageBreakdown> getScreenTimeStorageBreakdown() async {
    final map = await _methodChannel
        .invokeMethod<Map<dynamic, dynamic>>('getScreenTimeStorageBreakdown');
    if (map == null) return ScreenTimeStorageBreakdown.empty;
    return ScreenTimeStorageBreakdown.fromMap(map);
  }

  @override
  Future<ScreenTimeDeletePreview> previewDeleteScreenTime({
    List<String>? packageNames,
    int? fromMs,
    int? toMs,
    int? olderThanDays,
  }) async {
    final map = await _methodChannel.invokeMethod<Map<dynamic, dynamic>>(
      'previewDeleteScreenTime',
      {
        'packageNames': ?packageNames,
        'fromMs': ?fromMs,
        'toMs': ?toMs,
        'olderThanDays': ?olderThanDays,
      },
    );
    if (map == null) return ScreenTimeDeletePreview.empty;
    return ScreenTimeDeletePreview.fromMap(map);
  }

  @override
  Future<int> deleteScreenTimeByFilter({
    List<String>? packageNames,
    int? fromMs,
    int? toMs,
    int? olderThanDays,
  }) async {
    final res = await _methodChannel.invokeMethod<int>(
      'deleteScreenTimeByFilter',
      {
        'packageNames': ?packageNames,
        'fromMs': ?fromMs,
        'toMs': ?toMs,
        'olderThanDays': ?olderThanDays,
      },
    );
    return res ?? 0;
  }

  @override
  Future<ExportResult> exportJson() async {
    final map = await _methodChannel.invokeMethod<Map<dynamic, dynamic>>('exportJson');
    if (map == null) {
      return const ExportResult(exported: false, cancelled: true, count: 0);
    }
    return ExportResult.fromMap(map);
  }

  @override
  Future<ImportResult> importJson() async {
    final map = await _methodChannel.invokeMethod<Map<dynamic, dynamic>>('importJson');
    if (map == null) {
      return const ImportResult(imported: 0, skipped: 0, cancelled: true);
    }
    return ImportResult.fromMap(map);
  }
}
