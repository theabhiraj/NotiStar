import 'package:flutter/material.dart' show DateTimeRange;

class NotificationRecord {
  const NotificationRecord({
    required this.id,
    this.notificationKey,
    required this.packageName,
    required this.appName,
    this.title,
    this.text,
    this.bigText,
    this.subText,
    this.summaryText,
    this.conversationTitle,
    this.category,
    this.channelId,
    required this.postedAt,
    required this.capturedAt,
    this.removedAt,
    required this.isOngoing,
    required this.isGroupSummary,
    required this.isStarred,
    this.isDeletedNotice = false,
    this.deletedOriginalText,
    this.imagePath,
    this.actionUri,
  });

  final int id;
  final String? notificationKey;
  final String packageName;
  final String appName;
  final String? title;
  final String? text;
  final String? bigText;
  final String? subText;
  final String? summaryText;
  final String? conversationTitle;
  final String? category;
  final String? channelId;
  final int postedAt;
  final int capturedAt;
  final int? removedAt;
  final bool isOngoing;
  final bool isGroupSummary;
  final bool isStarred;
  final bool isDeletedNotice;
  final String? deletedOriginalText;
  final String? imagePath;
  final String? actionUri;

  String get displayTitle {
    if (title != null && title!.trim().isNotEmpty) return title!.trim();
    if (conversationTitle != null && conversationTitle!.trim().isNotEmpty) {
      return conversationTitle!.trim();
    }
    return appName;
  }

  String get displayBody {
    if (bigText != null && bigText!.trim().isNotEmpty) return bigText!.trim();
    if (text != null && text!.trim().isNotEmpty) return text!.trim();
    if (subText != null && subText!.trim().isNotEmpty) return subText!.trim();
    if (summaryText != null && summaryText!.trim().isNotEmpty) {
      return summaryText!.trim();
    }
    return '';
  }

  bool get isCallLogRecord => notificationKey?.startsWith('call_log_') == true;

  bool get isCall {
    if (category == 'call') return true;
    final pkg = packageName.toLowerCase();
    if (pkg.contains('dialer') ||
        pkg.contains('incallui') ||
        pkg.contains('telecom') ||
        pkg.contains('.phone')) {
      return true;
    }
    if (category == 'msg' || category == 'transport') return false;
    final combined = '${title ?? ''} ${text ?? ''}'.toLowerCase();
    return combined.contains('missed call') ||
        combined.contains('missed voice call') ||
        combined.contains('missed video call') ||
        combined.contains('missed audio call') ||
        combined.contains('missed group call') ||
        combined.contains('missed a call') ||
        combined.contains('incoming call') ||
        combined.contains('incoming voice call') ||
        combined.contains('incoming video call') ||
        combined.contains('outgoing call') ||
        combined.contains('whatsapp call') ||
        combined.contains('telegram call') ||
        combined.contains('instagram call') ||
        combined.contains('messenger call') ||
        combined.contains('voice call') ||
        combined.contains('video call') ||
        combined.contains('audio call') ||
        combined.contains('group call') ||
        combined.contains('voice connected') ||
        combined.contains('ongoing meeting') ||
        combined.contains('voice chat') ||
        combined.contains('video chat') ||
        combined.contains('in a call') ||
        combined.contains('in call') ||
        combined.contains('tap to return to call') ||
        combined.contains('call ended') ||
        combined.contains('call declined') ||
        combined.contains('declined call') ||
        combined.contains('ongoing call');
  }

  bool get isMissedOrUnansweredCall {
    if (!isCall) return false;
    if (isCallLogRecord) {
      return channelId == 'call_missed' ||
          channelId == 'call_incoming_unanswered' ||
          channelId == 'call_outgoing_unanswered' ||
          channelId == 'call_rejected' ||
          channelId == 'call_blocked';
    }
    final combined =
        '${title ?? ''} ${text ?? ''} ${bigText ?? ''} ${subText ?? ''}'
            .toLowerCase();
    return combined.contains('missed') ||
        combined.contains('no answer') ||
        combined.contains('not answered') ||
        combined.contains("didn't answer") ||
        combined.contains('did not answer') ||
        combined.contains('unanswered') ||
        combined.contains('declined') ||
        combined.contains('rejected') ||
        combined.contains('canceled') ||
        combined.contains('cancelled');
  }

  bool get isRingingOrDialingCall {
    if (!isCall || isCallLogRecord || isMissedOrUnansweredCall) return false;
    final combined =
        '${title ?? ''} ${text ?? ''} ${bigText ?? ''} ${subText ?? ''}'
            .toLowerCase();
    final isActive = combined.contains('ongoing') ||
        combined.contains('in call') ||
        combined.contains('active call') ||
        combined.contains('connected') ||
        combined.contains('on call') ||
        combined.contains('tap to return') ||
        combined.contains('in progress');
    if (isActive) return false;
    return combined.contains('incoming') ||
        combined.contains('ringing') ||
        combined.contains('dialing') ||
        combined.contains('calling') ||
        combined.contains('connecting') ||
        combined.contains('reconnecting') ||
        combined.contains('waiting');
  }

  bool get isLiveOngoingCall =>
      isCall &&
      isOngoing &&
      removedAt == null &&
      !isMissedOrUnansweredCall &&
      !isRingingOrDialingCall &&
      !isCallLogRecord;

  bool get isAnsweredCall {
    if (!isCall || isMissedOrUnansweredCall || isRingingOrDialingCall) {
      return false;
    }
    if (isCallLogRecord) {
      return (channelId == 'call_incoming_answered' ||
              channelId == 'call_outgoing_answered') &&
          removedAt != null;
    }
    return isOngoing && removedAt != null && removedAt! >= capturedAt;
  }

  int? get callDurationMs {
    if (!isAnsweredCall || removedAt == null) return null;
    final start = isCallLogRecord ? postedAt : capturedAt;
    final diff = removedAt! - start;
    return diff >= 0 ? diff : null;
  }

  bool get isSystemUi =>
      packageName == 'com.android.systemui' || packageName == 'android';

  NotificationRecord copyWith({
    bool? isStarred,
    int? removedAt,
  }) {
    return NotificationRecord(
      id: id,
      notificationKey: notificationKey,
      packageName: packageName,
      appName: appName,
      title: title,
      text: text,
      bigText: bigText,
      subText: subText,
      summaryText: summaryText,
      conversationTitle: conversationTitle,
      category: category,
      channelId: channelId,
      postedAt: postedAt,
      capturedAt: capturedAt,
      removedAt: removedAt ?? this.removedAt,
      isOngoing: isOngoing,
      isGroupSummary: isGroupSummary,
      isStarred: isStarred ?? this.isStarred,
      isDeletedNotice: isDeletedNotice,
      deletedOriginalText: deletedOriginalText,
      imagePath: imagePath,
      actionUri: actionUri,
    );
  }

  factory NotificationRecord.fromMap(Map<dynamic, dynamic> map) {
    return NotificationRecord(
      id: (map['id'] as num).toInt(),
      notificationKey: map['notificationKey'] as String?,
      packageName: (map['packageName'] as String?) ?? '',
      appName: (map['appName'] as String?) ?? 'Unknown App',
      title: map['title'] as String?,
      text: map['text'] as String?,
      bigText: map['bigText'] as String?,
      subText: map['subText'] as String?,
      summaryText: map['summaryText'] as String?,
      conversationTitle: map['conversationTitle'] as String?,
      category: map['category'] as String?,
      channelId: map['channelId'] as String?,
      postedAt: (map['postedAt'] as num).toInt(),
      capturedAt: (map['capturedAt'] as num).toInt(),
      removedAt: (map['removedAt'] as num?)?.toInt(),
      isOngoing: map['isOngoing'] == true,
      isGroupSummary: map['isGroupSummary'] == true,
      isStarred: map['isStarred'] == true,
      isDeletedNotice: map['isDeletedNotice'] == true,
      deletedOriginalText: map['deletedOriginalText'] as String?,
      imagePath: map['imagePath'] as String?,
      actionUri: map['actionUri'] as String?,
    );
  }
}

class AppSummary {
  const AppSummary({
    required this.packageName,
    required this.appName,
    required this.totalCount,
    required this.latestAt,
    required this.starredCount,
  });

  final String packageName;
  final String appName;
  final int totalCount;
  final int latestAt;
  final int starredCount;

  factory AppSummary.fromMap(Map<dynamic, dynamic> map) {
    return AppSummary(
      packageName: (map['packageName'] as String?) ?? '',
      appName: (map['appName'] as String?) ?? 'Unknown App',
      totalCount: (map['totalCount'] as num?)?.toInt() ?? 0,
      latestAt: (map['latestAt'] as num?)?.toInt() ?? 0,
      starredCount: (map['starredCount'] as num?)?.toInt() ?? 0,
    );
  }
}

class ArchiveStats {
  const ArchiveStats({
    required this.totalCount,
    required this.starredCount,
    required this.todayCount,
    required this.appCount,
    this.oldestAt,
    this.newestAt,
    required this.dbSizeBytes,
    this.dbFileBytes = 0,
    this.imageBytes = 0,
    this.imageCount = 0,
  });

  final int totalCount;
  final int starredCount;
  final int todayCount;
  final int appCount;
  final int? oldestAt;
  final int? newestAt;
  final int dbSizeBytes;
  final int dbFileBytes;
  final int imageBytes;
  final int imageCount;

  static const empty = ArchiveStats(
    totalCount: 0,
    starredCount: 0,
    todayCount: 0,
    appCount: 0,
    dbSizeBytes: 0,
  );

  factory ArchiveStats.fromMap(Map<dynamic, dynamic> map) {
    return ArchiveStats(
      totalCount: (map['totalCount'] as num?)?.toInt() ?? 0,
      starredCount: (map['starredCount'] as num?)?.toInt() ?? 0,
      todayCount: (map['todayCount'] as num?)?.toInt() ?? 0,
      appCount: (map['appCount'] as num?)?.toInt() ?? 0,
      oldestAt: (map['oldestAt'] as num?)?.toInt(),
      newestAt: (map['newestAt'] as num?)?.toInt(),
      dbSizeBytes: (map['dbSizeBytes'] as num?)?.toInt() ?? 0,
      dbFileBytes: (map['dbFileBytes'] as num?)?.toInt() ?? 0,
      imageBytes: (map['imageBytes'] as num?)?.toInt() ?? 0,
      imageCount: (map['imageCount'] as num?)?.toInt() ?? 0,
    );
  }
}

class ServiceStatus {
  const ServiceStatus({
    required this.notificationAccessGranted,
    required this.listenerConnected,
    required this.batteryOptimizationIgnored,
    required this.keepAliveRunning,
    required this.postNotificationsGranted,
    this.callLogGranted = false,
    required this.androidSdkInt,
    required this.manufacturer,
    required this.model,
  });

  final bool notificationAccessGranted;
  final bool listenerConnected;
  final bool batteryOptimizationIgnored;
  final bool keepAliveRunning;
  final bool postNotificationsGranted;
  final bool callLogGranted;
  final int androidSdkInt;
  final String manufacturer;
  final String model;

  bool get isHealthy => notificationAccessGranted && listenerConnected;

  static const initial = ServiceStatus(
    notificationAccessGranted: false,
    listenerConnected: false,
    batteryOptimizationIgnored: false,
    keepAliveRunning: false,
    postNotificationsGranted: true,
    callLogGranted: false,
    androidSdkInt: 33,
    manufacturer: '',
    model: '',
  );

  factory ServiceStatus.fromMap(Map<dynamic, dynamic> map) {
    return ServiceStatus(
      notificationAccessGranted: map['notificationAccessGranted'] == true,
      listenerConnected: map['listenerConnected'] == true,
      batteryOptimizationIgnored: map['batteryOptimizationIgnored'] == true,
      keepAliveRunning: map['keepAliveRunning'] == true,
      postNotificationsGranted: map['postNotificationsGranted'] == true,
      callLogGranted: map['callLogGranted'] == true,
      androidSdkInt: (map['androidSdkInt'] as num?)?.toInt() ?? 33,
      manufacturer: (map['manufacturer'] as String?) ?? '',
      model: (map['model'] as String?) ?? '',
    );
  }
}

class CaptureSettings {
  const CaptureSettings({
    required this.captureEnabled,
    required this.keepAliveEnabled,
    required this.dedupWindowMs,
    required this.ignoredPackages,
    this.blockedCapturePackages = const {},
    this.defaultFeedFilter = 'all',
    this.showNoOngoingFilter = false,
    this.showTags = true,
    this.systemUiMode = 'on',
    this.themeMode = 'system',
  });

  final bool captureEnabled;
  final bool keepAliveEnabled;
  final int dedupWindowMs;
  final Set<String> ignoredPackages;
  final Set<String> blockedCapturePackages;
  final String defaultFeedFilter;
  final bool showNoOngoingFilter;
  final bool showTags;
  final String systemUiMode;
  final String themeMode;

  static const defaults = CaptureSettings(
    captureEnabled: true,
    keepAliveEnabled: false,
    dedupWindowMs: 1000,
    ignoredPackages: {},
    blockedCapturePackages: {},
    defaultFeedFilter: 'all',
    showNoOngoingFilter: false,
    showTags: true,
    systemUiMode: 'on',
    themeMode: 'system',
  );

  static String normalizeSystemUiMode(String? value) {
    switch (value) {
      case 'on':
      case 'off':
      case 'mute':
        return value!;
      default:
        return 'on';
    }
  }

  static String normalizeThemeMode(String? value) {
    switch (value) {
      case 'light':
      case 'dark':
      case 'system':
        return value!;
      default:
        return 'system';
    }
  }

  factory CaptureSettings.fromMap(Map<dynamic, dynamic> map) {
    final pkgs = (map['ignoredPackages'] as List<dynamic>?)
            ?.whereType<String>()
            .toSet() ??
        <String>{};
    final blockedPkgs = (map['blockedCapturePackages'] as List<dynamic>?)
            ?.whereType<String>()
            .toSet() ??
        <String>{};
    final showNoOngoing = map['showNoOngoingFilter'] == true;
    final showTags = map['showTags'] != false;
    final parsedDefault = FeedSearchFilters.normalizeDefaultFilter(
      map['defaultFeedFilter'] as String?,
    );
    return CaptureSettings(
      captureEnabled: map['captureEnabled'] != false,
      keepAliveEnabled: map['keepAliveEnabled'] == true,
      dedupWindowMs: (map['dedupWindowMs'] as num?)?.toInt() ?? 1000,
      ignoredPackages: pkgs,
      blockedCapturePackages: blockedPkgs,
      defaultFeedFilter:
          (!showNoOngoing && parsedDefault == 'no_ongoing')
              ? 'all'
              : parsedDefault,
      showNoOngoingFilter: showNoOngoing,
      showTags: showTags,
      systemUiMode: normalizeSystemUiMode(map['systemUiMode'] as String?),
      themeMode: normalizeThemeMode(map['themeMode'] as String?),
    );
  }
}

class ExportResult {
  const ExportResult({
    required this.exported,
    required this.cancelled,
    required this.count,
  });

  final bool exported;
  final bool cancelled;
  final int count;

  factory ExportResult.fromMap(Map<dynamic, dynamic> map) {
    return ExportResult(
      exported: map['exported'] == true,
      cancelled: map['cancelled'] == true,
      count: (map['count'] as num?)?.toInt() ?? 0,
    );
  }
}

class ImportResult {
  const ImportResult({
    required this.imported,
    required this.skipped,
    required this.cancelled,
  });

  final int imported;
  final int skipped;
  final bool cancelled;

  factory ImportResult.fromMap(Map<dynamic, dynamic> map) {
    return ImportResult(
      imported: (map['imported'] as num?)?.toInt() ?? 0,
      skipped: (map['skipped'] as num?)?.toInt() ?? 0,
      cancelled: map['cancelled'] == true,
    );
  }
}

class FeedSearchFilters {
  const FeedSearchFilters({
    this.query = '',
    this.filterMode = 'all',
    this.selectedPackages = const {},
    this.starredOnly = false,
    this.timePreset = 'any',
    this.customRange,
    this.sortOrder = 'newest',
  });

  final String query;
  final String filterMode;
  final Set<String> selectedPackages;
  final bool starredOnly;
  final String timePreset;
  final DateTimeRange? customRange;
  final String sortOrder;

  static const empty = FeedSearchFilters();

  static const List<String> allowedDefaultFilters = [
    'all',
    'no_ongoing',
    'apps',
    'calls',
    'today',
  ];

  static String normalizeDefaultFilter(String? value) {
    return value != null && allowedDefaultFilters.contains(value)
        ? value
        : 'all';
  }

  static String defaultFilterLabel(String value) {
    switch (normalizeDefaultFilter(value)) {
      case 'all':
        return 'All';
      case 'apps':
        return 'Apps';
      case 'calls':
        return 'Calls';
      case 'today':
        return 'Today';
      case 'no_ongoing':
      default:
        return 'No ongoing';
    }
  }

  static FeedSearchFilters forDefaultFilter(String defaultFilter) {
    switch (normalizeDefaultFilter(defaultFilter)) {
      case 'calls':
        return const FeedSearchFilters(filterMode: 'calls');
      case 'today':
        return const FeedSearchFilters(filterMode: 'all', timePreset: 'today');
      case 'no_ongoing':
        return const FeedSearchFilters(filterMode: 'no_ongoing');
      case 'all':
      case 'apps':
      default:
        return const FeedSearchFilters(filterMode: 'all');
    }
  }

  bool sameFiltersAs(FeedSearchFilters other) {
    if (query.trim() != other.query.trim()) return false;
    if (filterMode != other.filterMode) return false;
    if (starredOnly != other.starredOnly) return false;
    if (timePreset != other.timePreset) return false;
    if (sortOrder != other.sortOrder) return false;
    if (customRange != other.customRange) return false;
    if (selectedPackages.length != other.selectedPackages.length) return false;
    return selectedPackages.containsAll(other.selectedPackages);
  }

  int? get fromMs {
    final now = DateTime.now();
    switch (timePreset) {
      case 'today':
        return DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;
      case '7d':
        final d = now.subtract(const Duration(days: 6));
        return DateTime(d.year, d.month, d.day).millisecondsSinceEpoch;
      case '30d':
        final d = now.subtract(const Duration(days: 29));
        return DateTime(d.year, d.month, d.day).millisecondsSinceEpoch;
      case 'custom':
        if (customRange == null) return null;
        final s = customRange!.start;
        return DateTime(s.year, s.month, s.day).millisecondsSinceEpoch;
      default:
        return null;
    }
  }

  int? get toMs {
    if (timePreset != 'custom' || customRange == null) return null;
    final e = customRange!.end;
    return DateTime(e.year, e.month, e.day, 23, 59, 59, 999)
        .millisecondsSinceEpoch;
  }

  int get activeFilterCount {
    var count = 0;
    if (filterMode != 'all' && filterMode != 'no_ongoing') count++;
    if (selectedPackages.isNotEmpty) count++;
    if (starredOnly) count++;
    if (timePreset != 'any') count++;
    if (sortOrder != 'newest') count++;
    return count;
  }

  bool get hasAnyFilter => query.trim().isNotEmpty || activeFilterCount > 0;

  FeedSearchFilters copyWith({
    String? query,
    String? filterMode,
    Set<String>? selectedPackages,
    bool? starredOnly,
    String? timePreset,
    DateTimeRange? customRange,
    bool clearCustomRange = false,
    String? sortOrder,
  }) {
    return FeedSearchFilters(
      query: query ?? this.query,
      filterMode: filterMode ?? this.filterMode,
      selectedPackages: selectedPackages ?? this.selectedPackages,
      starredOnly: starredOnly ?? this.starredOnly,
      timePreset: timePreset ?? this.timePreset,
      customRange: clearCustomRange ? null : (customRange ?? this.customRange),
      sortOrder: sortOrder ?? this.sortOrder,
    );
  }
}

class ScreenTimeDailyTotal {
  const ScreenTimeDailyTotal({
    required this.dayOffset,
    required this.dayStartMs,
    required this.label,
    required this.totalMs,
    required this.unlockCount,
  });

  final int dayOffset;
  final int dayStartMs;
  final String label;
  final int totalMs;
  final int unlockCount;

  bool get isFuture => dayOffset < 0;

  factory ScreenTimeDailyTotal.fromMap(Map<dynamic, dynamic> map) {
    return ScreenTimeDailyTotal(
      dayOffset: (map['dayOffset'] as num?)?.toInt() ?? 0,
      dayStartMs: (map['dayStartMs'] as num?)?.toInt() ?? 0,
      label: (map['label'] as String?) ?? '',
      totalMs: (map['totalMs'] as num?)?.toInt() ?? 0,
      unlockCount: (map['unlockCount'] as num?)?.toInt() ?? 0,
    );
  }
}

class ScreenTimeAppUsage {
  const ScreenTimeAppUsage({
    required this.packageName,
    required this.appName,
    required this.durationMs,
    required this.launchCount,
    this.longestSessionMs = 0,
    this.notificationCount = 0,
    this.goalMinutes = 0,
    this.strictLimitMode = false,
  });

  final String packageName;
  final String appName;
  final int durationMs;
  final int launchCount;
  final int longestSessionMs;
  final int notificationCount;
  final int goalMinutes;
  final bool strictLimitMode;

  factory ScreenTimeAppUsage.fromMap(Map<dynamic, dynamic> map) {
    return ScreenTimeAppUsage(
      packageName: (map['packageName'] as String?) ?? '',
      appName: (map['appName'] as String?) ?? '',
      durationMs: (map['durationMs'] as num?)?.toInt() ?? 0,
      launchCount: (map['launchCount'] as num?)?.toInt() ?? 0,
      longestSessionMs: (map['longestSessionMs'] as num?)?.toInt() ?? 0,
      notificationCount: (map['notificationCount'] as num?)?.toInt() ?? 0,
      goalMinutes: (map['goalMinutes'] as num?)?.toInt() ?? 0,
      strictLimitMode: map['strictLimitMode'] == true,
    );
  }
}

class ScreenTimeSession {
  const ScreenTimeSession({
    required this.packageName,
    required this.appName,
    required this.startAt,
    required this.endAt,
    required this.durationMs,
  });

  final String packageName;
  final String appName;
  final int startAt;
  final int endAt;
  final int durationMs;

  factory ScreenTimeSession.fromMap(Map<dynamic, dynamic> map) {
    return ScreenTimeSession(
      packageName: (map['packageName'] as String?) ?? '',
      appName: (map['appName'] as String?) ?? '',
      startAt: (map['startAt'] as num?)?.toInt() ?? 0,
      endAt: (map['endAt'] as num?)?.toInt() ?? 0,
      durationMs: (map['durationMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class ScreenTimeReport {
  const ScreenTimeReport({
    required this.usageAccessGranted,
    this.appBlockerEnabled = false,
    this.strictLimitMode = false,
    required this.dayOffset,
    required this.dayStartMs,
    required this.dayEndMs,
    this.earliestRecordedAt,
    required this.totalScreenTimeMs,
    this.homeScreenMs = 0,
    this.homeSessionCount = 0,
    this.homeSessions = const [],
    this.lockScreenMs = 0,
    this.lockGlanceCount = 0,
    this.lockGlances = const [],
    required this.unlockCount,
    required this.launchCount,
    required this.notificationCount,
    this.dailyGoalMinutes = 0,
    this.rollingSevenDayAvgMs,
    this.longestSessionMs = 0,
    this.longestSessionPackage,
    this.longestSessionAppName,
    required this.dailyTotals,
    required this.hourlyMs,
    required this.apps,
    this.sessions = const [],
    this.unlocks = const [],
  });

  final bool usageAccessGranted;
  final bool appBlockerEnabled;
  final bool strictLimitMode;
  final int dayOffset;
  final int dayStartMs;
  final int dayEndMs;
  final int? earliestRecordedAt;
  final int totalScreenTimeMs;
  final int homeScreenMs;
  final int homeSessionCount;
  final List<ScreenTimeSession> homeSessions;
  final int lockScreenMs;
  final int lockGlanceCount;
  final List<ScreenTimeSession> lockGlances;
  final int unlockCount;

  int get totalAwakeMs => totalScreenTimeMs + homeScreenMs + lockScreenMs;
  final int launchCount;
  final int notificationCount;
  final int dailyGoalMinutes;
  final int? rollingSevenDayAvgMs;
  final int longestSessionMs;
  final String? longestSessionPackage;
  final String? longestSessionAppName;
  final List<ScreenTimeDailyTotal> dailyTotals;
  final List<int> hourlyMs;
  final List<ScreenTimeAppUsage> apps;
  final List<ScreenTimeSession> sessions;
  final List<int> unlocks;

  static const empty = ScreenTimeReport(
    usageAccessGranted: false,
    appBlockerEnabled: false,
    strictLimitMode: false,
    dayOffset: 0,
    dayStartMs: 0,
    dayEndMs: 0,
    totalScreenTimeMs: 0,
    homeScreenMs: 0,
    homeSessionCount: 0,
    homeSessions: [],
    lockScreenMs: 0,
    lockGlanceCount: 0,
    lockGlances: [],
    unlockCount: 0,
    launchCount: 0,
    notificationCount: 0,
    dailyGoalMinutes: 0,
    longestSessionMs: 0,
    dailyTotals: [],
    hourlyMs: [],
    apps: [],
    sessions: [],
    unlocks: [],
  );

  factory ScreenTimeReport.fromMap(Map<dynamic, dynamic> map) {
    final rawDaily = map['dailyTotals'] as List? ?? const [];
    final rawHourly = map['hourlyMs'] as List? ?? const [];
    final rawApps = map['apps'] as List? ?? const [];
    final rawSessions = map['sessions'] as List? ?? const [];
    final rawHomeSessions = map['homeSessions'] as List? ?? const [];
    final rawLockGlances = map['lockGlances'] as List? ?? const [];
    final rawUnlocks = map['unlocks'] as List? ?? const [];
    return ScreenTimeReport(
      usageAccessGranted: map['usageAccessGranted'] == true,
      appBlockerEnabled: map['appBlockerEnabled'] == true,
      strictLimitMode: map['strictLimitMode'] == true,
      dayOffset: (map['dayOffset'] as num?)?.toInt() ?? 0,
      dayStartMs: (map['dayStartMs'] as num?)?.toInt() ?? 0,
      dayEndMs: (map['dayEndMs'] as num?)?.toInt() ?? 0,
      earliestRecordedAt: (map['earliestRecordedAt'] as num?)?.toInt(),
      totalScreenTimeMs: (map['totalScreenTimeMs'] as num?)?.toInt() ?? 0,
      homeScreenMs: (map['homeScreenMs'] as num?)?.toInt() ?? 0,
      homeSessionCount: (map['homeSessionCount'] as num?)?.toInt() ?? 0,
      homeSessions: rawHomeSessions
          .whereType<Map>()
          .map(ScreenTimeSession.fromMap)
          .toList(),
      lockScreenMs: (map['lockScreenMs'] as num?)?.toInt() ?? 0,
      lockGlanceCount: (map['lockGlanceCount'] as num?)?.toInt() ?? 0,
      lockGlances: rawLockGlances
          .whereType<Map>()
          .map(ScreenTimeSession.fromMap)
          .toList(),
      unlockCount: (map['unlockCount'] as num?)?.toInt() ?? 0,
      launchCount: (map['launchCount'] as num?)?.toInt() ?? 0,
      notificationCount: (map['notificationCount'] as num?)?.toInt() ?? 0,
      dailyGoalMinutes: (map['dailyGoalMinutes'] as num?)?.toInt() ?? 0,
      rollingSevenDayAvgMs: (map['rollingSevenDayAvgMs'] as num?)?.toInt(),
      longestSessionMs: (map['longestSessionMs'] as num?)?.toInt() ?? 0,
      longestSessionPackage: map['longestSessionPackage'] as String?,
      longestSessionAppName: map['longestSessionAppName'] as String?,
      dailyTotals: rawDaily
          .whereType<Map>()
          .map(ScreenTimeDailyTotal.fromMap)
          .toList(),
      hourlyMs: rawHourly.map((e) => (e as num?)?.toInt() ?? 0).toList(),
      apps: rawApps.whereType<Map>().map(ScreenTimeAppUsage.fromMap).toList(),
      sessions: rawSessions
          .whereType<Map>()
          .map(ScreenTimeSession.fromMap)
          .toList(),
      unlocks: rawUnlocks.map((e) => (e as num?)?.toInt() ?? 0).toList(),
    );
  }
}

class StorageAppInfo {
  const StorageAppInfo({
    required this.packageName,
    required this.appName,
    required this.totalCount,
    required this.starredCount,
    this.imageCount = 0,
    this.latestAt = 0,
    this.oldestAt = 0,
  });

  final String packageName;
  final String appName;
  final int totalCount;
  final int starredCount;
  final int imageCount;
  final int latestAt;
  final int oldestAt;

  factory StorageAppInfo.fromMap(Map<dynamic, dynamic> map) {
    return StorageAppInfo(
      packageName: (map['packageName'] as String?) ?? '',
      appName: (map['appName'] as String?) ?? 'Unknown App',
      totalCount: (map['totalCount'] as num?)?.toInt() ?? 0,
      starredCount: (map['starredCount'] as num?)?.toInt() ?? 0,
      imageCount: (map['imageCount'] as num?)?.toInt() ?? 0,
      latestAt: (map['latestAt'] as num?)?.toInt() ?? 0,
      oldestAt: (map['oldestAt'] as num?)?.toInt() ?? 0,
    );
  }
}

class StorageBreakdown {
  const StorageBreakdown({
    required this.dbFileBytes,
    required this.imageBytes,
    required this.imageCount,
    required this.totalSizeBytes,
    required this.totalCount,
    required this.starredCount,
    required this.todayCount,
    required this.apps,
  });

  final int dbFileBytes;
  final int imageBytes;
  final int imageCount;
  final int totalSizeBytes;
  final int totalCount;
  final int starredCount;
  final int todayCount;
  final List<StorageAppInfo> apps;

  static const empty = StorageBreakdown(
    dbFileBytes: 0,
    imageBytes: 0,
    imageCount: 0,
    totalSizeBytes: 0,
    totalCount: 0,
    starredCount: 0,
    todayCount: 0,
    apps: [],
  );

  factory StorageBreakdown.fromMap(Map<dynamic, dynamic> map) {
    final rawApps = map['apps'] as List? ?? const [];
    return StorageBreakdown(
      dbFileBytes: (map['dbFileBytes'] as num?)?.toInt() ?? 0,
      imageBytes: (map['imageBytes'] as num?)?.toInt() ?? 0,
      imageCount: (map['imageCount'] as num?)?.toInt() ?? 0,
      totalSizeBytes: (map['totalSizeBytes'] as num?)?.toInt() ?? 0,
      totalCount: (map['totalCount'] as num?)?.toInt() ?? 0,
      starredCount: (map['starredCount'] as num?)?.toInt() ?? 0,
      todayCount: (map['todayCount'] as num?)?.toInt() ?? 0,
      apps: rawApps.whereType<Map>().map(StorageAppInfo.fromMap).toList(),
    );
  }
}

class StorageDeletePreview {
  const StorageDeletePreview({
    required this.count,
    required this.imageCount,
  });

  final int count;
  final int imageCount;

  static const empty = StorageDeletePreview(count: 0, imageCount: 0);

  factory StorageDeletePreview.fromMap(Map<dynamic, dynamic> map) {
    return StorageDeletePreview(
      count: (map['count'] as num?)?.toInt() ?? 0,
      imageCount: (map['imageCount'] as num?)?.toInt() ?? 0,
    );
  }
}

class ScreenTimeAppStorageInfo {
  const ScreenTimeAppStorageInfo({
    required this.packageName,
    required this.appName,
    required this.sessionCount,
    required this.durationMs,
    this.latestAt = 0,
  });

  final String packageName;
  final String appName;
  final int sessionCount;
  final int durationMs;
  final int latestAt;

  factory ScreenTimeAppStorageInfo.fromMap(Map<dynamic, dynamic> map) {
    return ScreenTimeAppStorageInfo(
      packageName: (map['packageName'] as String?) ?? '',
      appName: (map['appName'] as String?) ?? 'Unknown App',
      sessionCount: (map['sessionCount'] as num?)?.toInt() ?? 0,
      durationMs: (map['durationMs'] as num?)?.toInt() ?? 0,
      latestAt: (map['latestAt'] as num?)?.toInt() ?? 0,
    );
  }
}

class ScreenTimeStorageBreakdown {
  const ScreenTimeStorageBreakdown({
    required this.sessionCount,
    required this.unlockCount,
    required this.totalDurationMs,
    this.earliestAt,
    this.latestAt,
    required this.apps,
  });

  final int sessionCount;
  final int unlockCount;
  final int totalDurationMs;
  final int? earliestAt;
  final int? latestAt;
  final List<ScreenTimeAppStorageInfo> apps;

  static const empty = ScreenTimeStorageBreakdown(
    sessionCount: 0,
    unlockCount: 0,
    totalDurationMs: 0,
    apps: [],
  );

  factory ScreenTimeStorageBreakdown.fromMap(Map<dynamic, dynamic> map) {
    final rawApps = map['apps'] as List? ?? const [];
    return ScreenTimeStorageBreakdown(
      sessionCount: (map['sessionCount'] as num?)?.toInt() ?? 0,
      unlockCount: (map['unlockCount'] as num?)?.toInt() ?? 0,
      totalDurationMs: (map['totalDurationMs'] as num?)?.toInt() ?? 0,
      earliestAt: (map['earliestAt'] as num?)?.toInt(),
      latestAt: (map['latestAt'] as num?)?.toInt(),
      apps: rawApps
          .whereType<Map>()
          .map(ScreenTimeAppStorageInfo.fromMap)
          .toList(),
    );
  }
}

class ScreenTimeDeletePreview {
  const ScreenTimeDeletePreview({
    required this.sessionCount,
    required this.unlockCount,
    required this.totalDurationMs,
  });

  final int sessionCount;
  final int unlockCount;
  final int totalDurationMs;

  static const empty = ScreenTimeDeletePreview(
    sessionCount: 0,
    unlockCount: 0,
    totalDurationMs: 0,
  );

  factory ScreenTimeDeletePreview.fromMap(Map<dynamic, dynamic> map) {
    return ScreenTimeDeletePreview(
      sessionCount: (map['sessionCount'] as num?)?.toInt() ?? 0,
      unlockCount: (map['unlockCount'] as num?)?.toInt() ?? 0,
      totalDurationMs: (map['totalDurationMs'] as num?)?.toInt() ?? 0,
    );
  }
}
