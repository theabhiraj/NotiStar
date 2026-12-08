package com.abhiraj.notistar

import android.app.AppOpsManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStats
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Process
import android.provider.Settings
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

object ScreenTimeHelper {

    @Volatile
    private var lastSyncAtMs: Long = 0L

    fun isUsageAccessGranted(context: Context): Boolean {
        val appOps = context.getSystemService(Context.APP_OPS_SERVICE) as? AppOpsManager ?: return false
        val mode = if (Build.VERSION.SDK_INT in Build.VERSION_CODES.Q..35) {
            @Suppress("DEPRECATION")
            appOps.unsafeCheckOpNoThrow(
                AppOpsManager.OPSTR_GET_USAGE_STATS,
                Process.myUid(),
                context.packageName
            )
        } else {
            @Suppress("DEPRECATION")
            appOps.checkOpNoThrow(
                AppOpsManager.OPSTR_GET_USAGE_STATS,
                Process.myUid(),
                context.packageName
            )
        }
        if (mode == AppOpsManager.MODE_DEFAULT) {
            return context.checkCallingOrSelfPermission(android.Manifest.permission.PACKAGE_USAGE_STATS) ==
                PackageManager.PERMISSION_GRANTED
        }
        return mode == AppOpsManager.MODE_ALLOWED
    }

    fun openUsageAccessSettingsIntent(context: Context): Intent {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val specific = Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS).apply {
                data = Uri.parse("package:${context.packageName}")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            if (specific.resolveActivity(context.packageManager) != null) {
                return specific
            }
        }
        return Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
    }

    fun getTodayPackageUsageMs(context: Context, packageName: String): Long {
        if (!isUsageAccessGranted(context)) return 0L
        val now = System.currentTimeMillis()
        if ((now - lastSyncAtMs) >= 10_000L) {
            syncRecentUsageEventsToDb(context, now)
        }
        val todayStart = normalizeDayStart(now)
        val sessions = NotificationDatabaseHelper.getInstance(context)
            .queryScreenSessions(todayStart, now, packageName = packageName)
        return sessions.sumOf { it.durationMs }
    }

    @Synchronized
    fun syncRecentUsageEventsToDb(context: Context, now: Long = System.currentTimeMillis()) {
        if (!isUsageAccessGranted(context)) return
        val usageStatsManager =
            context.getSystemService(Context.USAGE_STATS_SERVICE) as? UsageStatsManager ?: return
        val pm = context.packageManager
        val homePackages = resolveHomeLauncherPackages(pm)
        val nameCache = HashMap<String, String>()
        val trackableCache = HashMap<String, Boolean>()

        fun isTrackableApp(pkg: String?): Boolean {
            if (pkg.isNullOrBlank()) return false
            trackableCache[pkg]?.let { return it }
            val result = when {
                pkg == "android" || pkg == "com.android.systemui" -> false
                homePackages.contains(pkg) -> false
                pm.getLaunchIntentForPackage(pkg) != null -> true
                else -> false
            }
            trackableCache[pkg] = result
            return result
        }

        fun appName(pkg: String): String =
            nameCache.getOrPut(pkg) { resolveAppName(pm, pkg) }

        val queryStart = normalizeDayStart(now) - (7L * DAY_MS)
        val collectedSessions = ArrayList<NotificationDatabaseHelper.ScreenSessionRecord>()
        val collectedUnlocks = ArrayList<Long>()
        val activeForegroundStart = HashMap<String, Long>()

        try {
            val events = usageStatsManager.queryEvents(queryStart, now) ?: return
            val event = UsageEvents.Event()
            while (events.hasNextEvent()) {
                events.getNextEvent(event)
                val pkg = event.packageName
                val ts = event.timeStamp
                val type = event.eventType

                if (isForegroundEvent(type)) {
                    if (pkg != null && isTrackableApp(pkg)) {
                        val others = activeForegroundStart.entries.filter { it.key != pkg }.toList()
                        for ((otherPkg, startTs) in others) {
                            if (ts > startTs) {
                                collectedSessions.add(
                                    NotificationDatabaseHelper.ScreenSessionRecord(
                                        packageName = otherPkg,
                                        appName = appName(otherPkg),
                                        startAt = startTs,
                                        endAt = ts,
                                        durationMs = ts - startTs
                                    )
                                )
                            }
                            activeForegroundStart.remove(otherPkg)
                        }
                        if (!activeForegroundStart.containsKey(pkg)) {
                            activeForegroundStart[pkg] = ts
                        }
                    }
                } else if (isBackgroundEvent(type)) {
                    if (pkg != null) {
                        val startTs = activeForegroundStart.remove(pkg)
                        if (startTs != null && ts > startTs && isTrackableApp(pkg)) {
                            collectedSessions.add(
                                NotificationDatabaseHelper.ScreenSessionRecord(
                                    packageName = pkg,
                                    appName = appName(pkg),
                                    startAt = startTs,
                                    endAt = ts,
                                    durationMs = ts - startTs
                                )
                            )
                        }
                    }
                } else if (isScreenOffOrKeyguardShown(type)) {
                    for ((activePkg, startTs) in activeForegroundStart) {
                        if (ts > startTs && isTrackableApp(activePkg)) {
                            collectedSessions.add(
                                NotificationDatabaseHelper.ScreenSessionRecord(
                                    packageName = activePkg,
                                    appName = appName(activePkg),
                                    startAt = startTs,
                                    endAt = ts,
                                    durationMs = ts - startTs
                                )
                            )
                        }
                    }
                    activeForegroundStart.clear()
                } else if (isUnlockEvent(type)) {
                    collectedUnlocks.add(ts)
                }
            }

            if (activeForegroundStart.isNotEmpty()) {
                for ((activePkg, startTs) in activeForegroundStart) {
                    if (now > startTs && isTrackableApp(activePkg)) {
                        collectedSessions.add(
                            NotificationDatabaseHelper.ScreenSessionRecord(
                                packageName = activePkg,
                                appName = appName(activePkg),
                                startAt = startTs,
                                endAt = now,
                                durationMs = now - startTs
                            )
                        )
                    }
                }
                activeForegroundStart.clear()
            }

            NotificationDatabaseHelper.getInstance(context)
                .saveScreenTimeSnapshot(collectedSessions, collectedUnlocks)
            lastSyncAtMs = now
        } catch (_: Exception) {
            // Direct-boot or OEM restricted state: degrade safely.
        }
    }

    fun getScreenTimeReport(
        context: Context,
        dayOffset: Int = 0,
        requestedDayStartMs: Long? = null,
    ): Map<String, Any?> {
        val granted = isUsageAccessGranted(context)
        val appBlockerEnabled = NotistarAppBlockerService.isAccessibilityEnabled(context)
        val strictLimitMode = NotistarPrefs.isStrictLimitMode(context)

        val now = System.currentTimeMillis()
        val todayStart = normalizeDayStart(now)

        val selectedStart = if (requestedDayStartMs != null) {
            minOf(normalizeDayStart(requestedDayStartMs), todayStart)
        } else {
            todayStart - (dayOffset.coerceIn(0, 3650).toLong() * DAY_MS)
        }
        val computedOffset = ((todayStart - selectedStart) / DAY_MS).toInt().coerceAtLeast(0)
        val isToday = computedOffset == 0
        val selectedEnd = if (isToday) now else (selectedStart + DAY_MS - 1L)

        // Sync recent UsageStats events into permanent SQLite archive first.
        if (granted) {
            syncRecentUsageEventsToDb(context, now)
        }

        // Build 7-day bar window ending on Today if within last 7 days, or ending on selectedStart for older dates.
        val barAnchorStart = if (computedOffset < 7) todayStart else selectedStart
        val dayStarts = LongArray(7)
        val dayEnds = LongArray(7)
        for (idx in 0 until 7) {
            val daysBeforeAnchor = 6 - idx
            val start = barAnchorStart - (daysBeforeAnchor.toLong() * DAY_MS)
            dayStarts[idx] = start
            dayEnds[idx] = if (start == todayStart) now else (start + DAY_MS - 1L)
        }

        val ignored = NotistarPrefs.getIgnoredPackages(context)
        val dbHelper = NotificationDatabaseHelper.getInstance(context)
        val notifCountsByPkg = dbHelper.getNotificationCountsByPackage(
            fromMs = selectedStart,
            toMs = selectedEnd,
            excludedPackages = ignored
        )
        val notifCount = notifCountsByPkg.values.sum().toLong()
        val dailyGoalMinutes = NotistarPrefs.getDailyScreenGoalMinutes(context)
        val appGoalMinutes = NotistarPrefs.getAppScreenGoalMinutes(context)
        val earliestRecordedAt = dbHelper.getEarliestScreenActivityAt()

        if (!granted) {
            return emptyReport(
                usageAccessGranted = false,
                appBlockerEnabled = appBlockerEnabled,
                strictLimitMode = strictLimitMode,
                dayOffset = computedOffset,
                selectedStart = selectedStart,
                selectedEnd = selectedEnd,
                notifCount = notifCount,
                dailyGoalMinutes = dailyGoalMinutes,
                earliestRecordedAt = earliestRecordedAt,
                dayStarts = dayStarts,
                todayStart = todayStart
            )
        }

        val pm = context.packageManager
        val homePackages = resolveHomeLauncherPackages(pm)
        val trackableCache = HashMap<String, Boolean>()

        fun isTrackableApp(pkg: String?): Boolean {
            if (pkg.isNullOrBlank()) return false
            trackableCache[pkg]?.let { return it }
            val result = when {
                pkg == "android" || pkg == "com.android.systemui" -> false
                homePackages.contains(pkg) -> false
                pm.getLaunchIntentForPackage(pkg) != null -> true
                else -> false
            }
            trackableCache[pkg] = result
            return result
        }

        // Query exact persisted sessions & unlocks for selected day from permanent SQLite archive
        val selectedSessions = dbHelper.queryScreenSessions(selectedStart, selectedEnd)
        val selectedUnlocks = dbHelper.queryScreenUnlocks(selectedStart, selectedEnd)

        val hourlyMs = LongArray(24)
        val selectedAppDurations = HashMap<String, Long>()
        val selectedAppLaunches = HashMap<String, Int>()
        var longestSessionMs = 0L
        var longestSessionPkg: String? = null
        var selectedTotalMs = 0L

        for (s in selectedSessions) {
            selectedTotalMs += s.durationMs
            selectedAppDurations[s.packageName] =
                (selectedAppDurations[s.packageName] ?: 0L) + s.durationMs
            selectedAppLaunches[s.packageName] =
                (selectedAppLaunches[s.packageName] ?: 0) + 1
            if (s.durationMs > longestSessionMs) {
                longestSessionMs = s.durationMs
                longestSessionPkg = s.packageName
            }
            var cursor = s.startAt
            while (cursor < s.endAt) {
                val hourIdx = ((cursor - selectedStart) / HOUR_MS).toInt().coerceIn(0, 23)
                val nextHourBoundary = selectedStart + ((hourIdx + 1L) * HOUR_MS)
                val sliceEnd = minOf(s.endAt, nextHourBoundary)
                hourlyMs[hourIdx] += (sliceEnd - cursor)
                cursor = sliceEnd
            }
        }

        // Compute 7-day bar totals from permanent DB + queryAndAggregateUsageStats fallback if needed
        val usageStatsManager =
            context.getSystemService(Context.USAGE_STATS_SERVICE) as? UsageStatsManager
        val dailyTotalMs = LongArray(7)
        val dailyUnlocks = IntArray(7)

        for (idx in 0 until 7) {
            val sessionsForDay = dbHelper.queryScreenSessions(dayStarts[idx], dayEnds[idx])
            val unlocksForDay = dbHelper.queryScreenUnlocks(dayStarts[idx], dayEnds[idx])
            dailyUnlocks[idx] = unlocksForDay.size
            dailyTotalMs[idx] = sessionsForDay.sumOf { it.durationMs }

            if (dailyTotalMs[idx] == 0L && usageStatsManager != null) {
                try {
                    val aggMap: Map<String, UsageStats>? =
                        usageStatsManager.queryAndAggregateUsageStats(dayStarts[idx], dayEnds[idx])
                    if (!aggMap.isNullOrEmpty()) {
                        var fallbackSum = 0L
                        for ((pkg, stats) in aggMap) {
                            if (!isTrackableApp(pkg)) continue
                            val fgMs = stats.totalTimeInForeground
                            if (fgMs >= 1000L) {
                                fallbackSum += fgMs
                                if (dayStarts[idx] == selectedStart && selectedSessions.isEmpty()) {
                                    selectedAppDurations[pkg] = fgMs
                                }
                            }
                        }
                        dailyTotalMs[idx] = fallbackSum
                        if (dayStarts[idx] == selectedStart && selectedTotalMs == 0L) {
                            selectedTotalMs = fallbackSum
                        }
                    }
                } catch (_: Exception) {
                }
            }
        }

        val dayFmt = SimpleDateFormat("EEE", Locale.getDefault())
        val shortDateFmt = SimpleDateFormat("d/M", Locale.getDefault())
        val dailyList = ArrayList<Map<String, Any?>>(7)
        for (idx in 0 until 7) {
            val offsetFromToday = ((todayStart - dayStarts[idx]) / DAY_MS).toInt().coerceAtLeast(0)
            val label = when {
                dayStarts[idx] == todayStart -> "Today"
                computedOffset >= 7 -> shortDateFmt.format(Date(dayStarts[idx]))
                else -> dayFmt.format(Date(dayStarts[idx]))
            }
            dailyList.add(
                mapOf(
                    "dayOffset" to offsetFromToday,
                    "dayStartMs" to dayStarts[idx],
                    "label" to label,
                    "totalMs" to dailyTotalMs[idx],
                    "unlockCount" to dailyUnlocks[idx]
                )
            )
        }

        val totalLaunches = selectedAppLaunches.values.sum()
        val allPackages = HashSet<String>(selectedAppDurations.keys).apply {
            addAll(notifCountsByPkg.keys)
        }
        val appEntries = allPackages
            .mapNotNull { pkg ->
                val durMs = selectedAppDurations[pkg] ?: 0L
                val appNotifs = notifCountsByPkg[pkg] ?: 0
                if (durMs < 1000L && appNotifs <= 0) return@mapNotNull null
                mapOf(
                    "packageName" to pkg,
                    "appName" to resolveAppName(pm, pkg),
                    "durationMs" to durMs,
                    "launchCount" to (selectedAppLaunches[pkg] ?: 0),
                    "notificationCount" to appNotifs,
                    "goalMinutes" to (appGoalMinutes[pkg] ?: 0)
                )
            }
            .sortedByDescending { (it["durationMs"] as Long) }

        val sessionEntries = selectedSessions.map { s ->
            mapOf(
                "packageName" to s.packageName,
                "appName" to s.appName,
                "startAt" to s.startAt,
                "endAt" to s.endAt,
                "durationMs" to s.durationMs
            )
        }

        return mapOf(
            "usageAccessGranted" to true,
            "appBlockerEnabled" to appBlockerEnabled,
            "strictLimitMode" to strictLimitMode,
            "dayOffset" to computedOffset,
            "dayStartMs" to selectedStart,
            "dayEndMs" to selectedEnd,
            "earliestRecordedAt" to earliestRecordedAt,
            "totalScreenTimeMs" to selectedTotalMs,
            "unlockCount" to selectedUnlocks.size,
            "launchCount" to totalLaunches,
            "notificationCount" to notifCount,
            "dailyGoalMinutes" to dailyGoalMinutes,
            "longestSessionMs" to longestSessionMs,
            "longestSessionPackage" to longestSessionPkg,
            "longestSessionAppName" to (longestSessionPkg?.let { resolveAppName(pm, it) }),
            "dailyTotals" to dailyList,
            "hourlyMs" to hourlyMs.toList(),
            "apps" to appEntries,
            "sessions" to sessionEntries,
            "unlocks" to selectedUnlocks
        )
    }

    private fun normalizeDayStart(ts: Long): Long {
        val cal = Calendar.getInstance().apply {
            timeInMillis = ts
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        return cal.timeInMillis
    }

    private fun emptyReport(
        usageAccessGranted: Boolean,
        appBlockerEnabled: Boolean,
        strictLimitMode: Boolean,
        dayOffset: Int,
        selectedStart: Long,
        selectedEnd: Long,
        notifCount: Long,
        dailyGoalMinutes: Int,
        earliestRecordedAt: Long?,
        dayStarts: LongArray,
        todayStart: Long,
    ): Map<String, Any?> {
        val dayFmt = SimpleDateFormat("EEE", Locale.getDefault())
        val dailyList = ArrayList<Map<String, Any?>>(7)
        for (idx in 0 until 7) {
            val offsetFromToday = ((todayStart - dayStarts[idx]) / DAY_MS).toInt().coerceAtLeast(0)
            dailyList.add(
                mapOf(
                    "dayOffset" to offsetFromToday,
                    "dayStartMs" to dayStarts[idx],
                    "label" to if (dayStarts[idx] == todayStart) "Today" else dayFmt.format(Date(dayStarts[idx])),
                    "totalMs" to 0L,
                    "unlockCount" to 0
                )
            )
        }
        return mapOf(
            "usageAccessGranted" to usageAccessGranted,
            "appBlockerEnabled" to appBlockerEnabled,
            "strictLimitMode" to strictLimitMode,
            "dayOffset" to dayOffset,
            "dayStartMs" to selectedStart,
            "dayEndMs" to selectedEnd,
            "earliestRecordedAt" to earliestRecordedAt,
            "totalScreenTimeMs" to 0L,
            "unlockCount" to 0,
            "launchCount" to 0,
            "notificationCount" to notifCount,
            "dailyGoalMinutes" to dailyGoalMinutes,
            "longestSessionMs" to 0L,
            "longestSessionPackage" to null,
            "longestSessionAppName" to null,
            "dailyTotals" to dailyList,
            "hourlyMs" to List(24) { 0L },
            "apps" to emptyList<Map<String, Any?>>(),
            "sessions" to emptyList<Map<String, Any?>>(),
            "unlocks" to emptyList<Long>()
        )
    }

    private fun resolveHomeLauncherPackages(pm: PackageManager): Set<String> {
        return try {
            val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
            val resolved = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.queryIntentActivities(
                    intent,
                    PackageManager.ResolveInfoFlags.of(PackageManager.MATCH_DEFAULT_ONLY.toLong())
                )
            } else {
                @Suppress("DEPRECATION")
                pm.queryIntentActivities(intent, PackageManager.MATCH_DEFAULT_ONLY)
            }
            resolved.mapNotNull { it.activityInfo?.packageName }.toSet()
        } catch (_: Exception) {
            emptySet()
        }
    }

    private fun isForegroundEvent(eventType: Int): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            return eventType == UsageEvents.Event.ACTIVITY_RESUMED
        }
        @Suppress("DEPRECATION")
        return eventType == UsageEvents.Event.MOVE_TO_FOREGROUND
    }

    private fun isBackgroundEvent(eventType: Int): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            return eventType == UsageEvents.Event.ACTIVITY_PAUSED ||
                eventType == UsageEvents.Event.ACTIVITY_STOPPED
        }
        @Suppress("DEPRECATION")
        return eventType == UsageEvents.Event.MOVE_TO_BACKGROUND
    }

    private fun isScreenOffOrKeyguardShown(eventType: Int): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            if (eventType == UsageEvents.Event.SCREEN_NON_INTERACTIVE ||
                eventType == UsageEvents.Event.KEYGUARD_SHOWN
            ) {
                return true
            }
        }
        return false
    }

    private fun isUnlockEvent(eventType: Int): Boolean {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
            eventType == UsageEvents.Event.KEYGUARD_HIDDEN
    }

    private fun resolveAppName(pm: PackageManager, packageName: String): String {
        return try {
            val appInfo = pm.getApplicationInfo(packageName, 0)
            pm.getApplicationLabel(appInfo).toString()
        } catch (_: Exception) {
            packageName
        }
    }

    private const val HOUR_MS = 60L * 60L * 1000L
    private const val DAY_MS = 24L * HOUR_MS
}
