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
        combined.contains('voice call') ||
        combined.contains('video call') ||
        combined.contains('audio call') ||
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
        combined.contains('on call');
    if (isActive) return false;
    return combined.contains('incoming') ||
        combined.contains('ringing') ||
        combined.contains('dialing') ||
        combined.contains('calling');
  }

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
  });

  final int totalCount;
  final int starredCount;
  final int todayCount;
  final int appCount;
  final int? oldestAt;
  final int? newestAt;
  final int dbSizeBytes;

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
    required this.ignoreOngoing,
    required this.ignoreGroupSummary,
    required this.keepAliveEnabled,
    required this.dedupWindowMs,
    required this.ignoredPackages,
  });

  final bool captureEnabled;
  final bool ignoreOngoing;
  final bool ignoreGroupSummary;
  final bool keepAliveEnabled;
  final int dedupWindowMs;
  final Set<String> ignoredPackages;

  static const defaults = CaptureSettings(
    captureEnabled: true,
    ignoreOngoing: false,
    ignoreGroupSummary: false,
    keepAliveEnabled: true,
    dedupWindowMs: 1000,
    ignoredPackages: {},
  );

  factory CaptureSettings.fromMap(Map<dynamic, dynamic> map) {
    final pkgs = (map['ignoredPackages'] as List<dynamic>?)
            ?.whereType<String>()
            .toSet() ??
        <String>{};
    return CaptureSettings(
      captureEnabled: map['captureEnabled'] != false,
      ignoreOngoing: map['ignoreOngoing'] == true,
      ignoreGroupSummary: map['ignoreGroupSummary'] == true,
      keepAliveEnabled: map['keepAliveEnabled'] != false,
      dedupWindowMs: (map['dedupWindowMs'] as num?)?.toInt() ?? 1000,
      ignoredPackages: pkgs,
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
