package com.abhiraj.notistar

import android.app.AppOpsManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStats
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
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

    const val PACKAGE_LOCK_SCREEN = "__notistar_lock_screen__"

    @Volatile
    private var lastSyncAtMs: Long = 0L

    @Volatile
    private var lastActiveForegroundPackages: Set<String> = emptySet()

    fun getActiveForegroundPackages(): Set<String> = lastActiveForegroundPackages

    fun isUsageAccessGranted(context: Context): Boolean {
        val appOps = context.getSystemService(Context.APP_OPS_SERVICE) as? AppOpsManager ?: return false
        @Suppress("DEPRECATION")
        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            appOps.unsafeCheckOpNoThrow(
                AppOpsManager.OPSTR_GET_USAGE_STATS,
                Process.myUid(),
                context.packageName
            )
        } else {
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
        if ((now - lastSyncAtMs) >= 2_500L) {
            syncRecentUsageEventsToDb(context, now, force = false)
        }
        val todayStart = normalizeDayStart(now)
        val sessions = NotificationDatabaseHelper.getInstance(context)
            .queryScreenSessions(todayStart, now, packageName = packageName)
        return sessions.sumOf { it.durationMs }
    }

    fun resolveHomeLauncherPackagesSet(context: Context): Set<String> =
        resolveHomeLauncherPackages(context.packageManager)

    fun getTodayUsageByPackageMap(
        context: Context,
        forceSync: Boolean = false,
    ): Map<String, Long> {
        if (!isUsageAccessGranted(context)) return emptyMap()
        val now = System.currentTimeMillis()
        if (forceSync || (now - lastSyncAtMs) >= 2_500L) {
            syncRecentUsageEventsToDb(context, now, force = forceSync)
        }
        val todayStart = normalizeDayStart(now)
        val sessions = NotificationDatabaseHelper.getInstance(context)
            .queryScreenSessions(todayStart, now)
        val usageByPkg = HashMap<String, Long>()
        for (s in sessions) {
            usageByPkg[s.packageName] = (usageByPkg[s.packageName] ?: 0L) + s.durationMs
        }
        return usageByPkg
    }

    fun getManageableApps(context: Context): List<Map<String, Any?>> {
        val pm = context.packageManager
        val homePackages = resolveHomeLauncherPackages(pm)
        val appGoalMinutes = NotistarPrefs.getAppScreenGoalMinutes(context)
        val strictPackages = NotistarPrefs.getStrictLimitPackages(context)
        val now = System.currentTimeMillis()
        val todayStart = normalizeDayStart(now)
        val granted = isUsageAccessGranted(context)
        if (granted) {
            syncRecentUsageEventsToDb(context, now, force = false)
        }

        val dbHelper = NotificationDatabaseHelper.getInstance(context)
        val todaySessions = if (granted) {
            dbHelper.queryScreenSessions(todayStart, now)
        } else {
            emptyList()
        }
        val todayUsageByPkg = HashMap<String, Long>()
        for (s in todaySessions) {
            if (s.packageName == PACKAGE_LOCK_SCREEN || homePackages.contains(s.packageName)) continue
            todayUsageByPkg[s.packageName] = (todayUsageByPkg[s.packageName] ?: 0L) + s.durationMs
        }

        val appsByPkg = HashMap<String, String>()
        try {
            val launcherIntent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
            val resolved = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.queryIntentActivities(launcherIntent, PackageManager.ResolveInfoFlags.of(0L))
            } else {
                @Suppress("DEPRECATION")
                pm.queryIntentActivities(launcherIntent, 0)
            }
            for (info in resolved) {
                val pkg = info.activityInfo?.packageName ?: continue
                if (pkg == context.packageName || homePackages.contains(pkg)) continue
                if (!appsByPkg.containsKey(pkg)) {
                    appsByPkg[pkg] = info.loadLabel(pm).toString().ifBlank { resolveAppName(pm, pkg) }
                }
            }
        } catch (_: Exception) {
        }

        for (pkg in appGoalMinutes.keys) {
            if (!appsByPkg.containsKey(pkg) && pkg != context.packageName) {
                appsByPkg[pkg] = resolveAppName(pm, pkg)
            }
        }
        for (pkg in todayUsageByPkg.keys) {
            if (!appsByPkg.containsKey(pkg) && pkg != context.packageName && !homePackages.contains(pkg)) {
                appsByPkg[pkg] = resolveAppName(pm, pkg)
            }
        }

        return appsByPkg.entries
            .map { (pkg, label) ->
                mapOf(
                    "packageName" to pkg,
                    "appName" to label,
                    "durationMs" to (todayUsageByPkg[pkg] ?: 0L),
                    "goalMinutes" to (appGoalMinutes[pkg] ?: 0),
                    "strictLimitMode" to strictPackages.contains(pkg),
                )
            }
            .sortedWith(
                compareByDescending<Map<String, Any?>> { ((it["goalMinutes"] as? Int) ?: 0) > 0 }
                    .thenByDescending { (it["durationMs"] as? Long) ?: 0L }
                    .thenBy { ((it["appName"] as? String) ?: "").lowercase(Locale.getDefault()) }
            )
    }

    @Synchronized
    fun syncRecentUsageEventsToDb(
        context: Context,
        now: Long = System.currentTimeMillis(),
        force: Boolean = false,
    ) {
        if (!isUsageAccessGranted(context)) return
        val minIntervalMs = if (force) 700L else 2_500L
        if (lastSyncAtMs > 0L && now >= lastSyncAtMs && (now - lastSyncAtMs) < minIntervalMs) {
            return
        }
        val usageStatsManager =
            context.getSystemService(Context.USAGE_STATS_SERVICE) as? UsageStatsManager ?: return
        val pm = context.packageManager
        val homePackages = resolveHomeLauncherPackages(pm)
        val nameCache = HashMap<String, String>()
        val trackableCache = HashMap<String, Boolean>()

        fun isTrackableApp(pkg: String?): Boolean =
            isTrackableAppInternal(pm, homePackages, trackableCache, pkg)

        fun isHomeOrTrackableApp(pkg: String?): Boolean {
            if (pkg.isNullOrBlank()) return false
            return homePackages.contains(pkg) || isTrackableApp(pkg)
        }

        fun appName(pkg: String): String =
            nameCache.getOrPut(pkg) { resolveAppName(pm, pkg) }

        fun sessionLabel(pkg: String): String =
            if (homePackages.contains(pkg)) "Home Screen" else appName(pkg)

        val sevenDaysAgo = addCalendarDays(normalizeDayStart(now), -7)
        val deletedBeforeMs = NotistarPrefs.getScreenDeletedBeforeMs(context)
        val persistedLastSync = NotistarPrefs.getLastScreenSyncAt(context)
        val needsBackfill = !NotistarPrefs.isScreenHabitBackfilled(context) && deletedBeforeMs <= 0L
        val rawQueryStart = if (!needsBackfill && persistedLastSync > 0L) {
            maxOf(sevenDaysAgo, persistedLastSync - (12L * HOUR_MS))
        } else {
            sevenDaysAgo
        }
        val queryStart = maxOf(rawQueryStart, deletedBeforeMs)
        if (queryStart >= now) {
            lastSyncAtMs = now
            NotistarPrefs.setLastScreenSyncAt(context, now)
            return
        }
        val minWriteEndAt = maxOf(
            deletedBeforeMs,
            if (!needsBackfill && persistedLastSync > 0L) {
                (persistedLastSync - 60_000L).coerceAtLeast(0L)
            } else {
                0L
            }
        )
        val replaceFromStartAtMs = maxOf(
            deletedBeforeMs,
            if (needsBackfill || persistedLastSync <= 0L) {
                queryStart
            } else {
                maxOf(queryStart, persistedLastSync - (15L * 60_000L))
            }
        )

        val rawSegments = ArrayList<NotificationDatabaseHelper.ScreenSessionRecord>()
        val collectedUnlocks = ArrayList<Long>()
        val resumeTransitions = ArrayList<Pair<Long, String>>()
        // Track resumed classes per package as an idempotent Set so duplicate RESUMED
        // events (e.g. singleTop/relaunch) cannot leak an inflated count across exits.
        val activeClassesByPkg = HashMap<String, MutableSet<String>>()
        val pkgSessionStart = HashMap<String, Long>()

        fun closePackageSession(pkg: String, atTs: Long) {
            activeClassesByPkg.remove(pkg)
            val startTs = pkgSessionStart.remove(pkg) ?: return
            if (atTs > startTs && isHomeOrTrackableApp(pkg)) {
                rawSegments.add(
                    NotificationDatabaseHelper.ScreenSessionRecord(
                        packageName = pkg,
                        appName = sessionLabel(pkg),
                        startAt = startTs,
                        endAt = atTs,
                        durationMs = atTs - startTs
                    )
                )
            }
        }

        fun closeActiveForeground(atTs: Long) {
            if (pkgSessionStart.isEmpty()) {
                activeClassesByPkg.clear()
                return
            }
            for ((activePkg, startTs) in pkgSessionStart) {
                if (atTs > startTs && isHomeOrTrackableApp(activePkg)) {
                    rawSegments.add(
                        NotificationDatabaseHelper.ScreenSessionRecord(
                            packageName = activePkg,
                            appName = sessionLabel(activePkg),
                            startAt = startTs,
                            endAt = atTs,
                            durationMs = atTs - startTs
                        )
                    )
                }
            }
            activeClassesByPkg.clear()
            pkgSessionStart.clear()
        }

        var isDeviceLocked: Boolean? = null
        var screenAwakeStart: Long? = null
        var awakeUnlocked = false
        var awakeSawActivity = false

        try {
            val events = usageStatsManager.queryEvents(queryStart, now) ?: return
            val event = UsageEvents.Event()
            while (events.hasNextEvent()) {
                events.getNextEvent(event)
                val pkg = event.packageName
                val ts = event.timeStamp
                if (ts < deletedBeforeMs) continue
                val type = event.eventType

                if (isForegroundEvent(type)) {
                    if (pkg != null && isHomeOrTrackableApp(pkg)) {
                        resumeTransitions.add(ts to pkg)
                        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                            // Pre-Q supports a single foreground activity; close other packages cleanly.
                            val others = pkgSessionStart.keys.filter { it != pkg }
                            for (otherPkg in others) {
                                closePackageSession(otherPkg, ts)
                            }
                        }
                        val classKey = event.className ?: "__default__"
                        val classSet = activeClassesByPkg.getOrPut(pkg) { HashSet() }
                        classSet.add(classKey)
                        if (!pkgSessionStart.containsKey(pkg)) {
                            pkgSessionStart[pkg] = ts
                        }
                        awakeSawActivity = true
                    } else if (pkg != null && pkg != "android" && pkg != "com.android.systemui") {
                        awakeSawActivity = true
                    }
                } else if (isBackgroundEvent(type)) {
                    if (pkg != null && isHomeOrTrackableApp(pkg)) {
                        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                            closePackageSession(pkg, ts)
                        } else {
                            val classKey = event.className ?: "__default__"
                            val classSet = activeClassesByPkg[pkg]
                            if (classSet != null) {
                                classSet.remove(classKey)
                                if (classSet.isEmpty()) {
                                    closePackageSession(pkg, ts)
                                }
                            }
                        }
                    }
                } else if (isForceTeardownEvent(type)) {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
                        pkg != null &&
                        isHomeOrTrackableApp(pkg)
                    ) {
                        val classKey = event.className ?: "__default__"
                        val classSet = activeClassesByPkg[pkg]
                        if (classSet != null && classSet.remove(classKey)) {
                            if (classSet.isEmpty()) {
                                closePackageSession(pkg, ts)
                            }
                        }
                    }
                } else if (isScreenInteractiveEvent(type)) {
                    screenAwakeStart = ts
                    awakeUnlocked = isDeviceLocked == false
                    awakeSawActivity = pkgSessionStart.isNotEmpty()
                } else if (isScreenNonInteractiveEvent(type)) {
                    closeActiveForeground(ts)
                    val awakeStart = screenAwakeStart
                    if (awakeStart != null &&
                        ts > awakeStart &&
                        (ts - awakeStart) >= 1000L &&
                        !awakeUnlocked &&
                        !awakeSawActivity &&
                        isDeviceLocked != false
                    ) {
                        rawSegments.add(
                            NotificationDatabaseHelper.ScreenSessionRecord(
                                packageName = PACKAGE_LOCK_SCREEN,
                                appName = "Lock Screen",
                                startAt = awakeStart,
                                endAt = ts,
                                durationMs = ts - awakeStart
                            )
                        )
                    }
                    screenAwakeStart = null
                    awakeUnlocked = false
                    awakeSawActivity = false
                } else if (isKeyguardShownEvent(type)) {
                    isDeviceLocked = true
                    closeActiveForeground(ts)
                } else if (isDeviceLifecycleBoundaryEvent(type)) {
                    closeActiveForeground(ts)
                    screenAwakeStart = null
                    awakeUnlocked = false
                    awakeSawActivity = false
                } else if (isUnlockEvent(type)) {
                    isDeviceLocked = false
                    awakeUnlocked = true
                    collectedUnlocks.add(ts)
                }
            }

            lastActiveForegroundPackages = HashSet(pkgSessionStart.keys)
            closeActiveForeground(now)

            val globalDeletedRanges = NotistarPrefs.getScreenDeletedRanges(context)
            val pkgDeletedRanges = NotistarPrefs.getScreenDeletedRangesByPackage(context)
            val mergedSessions = mergeIntraPackageSessions(rawSegments, resumeTransitions)
                .flatMap { seg ->
                    val pkgRanges = pkgDeletedRanges[seg.packageName]
                    val combinedExclusions = when {
                        globalDeletedRanges.isEmpty() && pkgRanges.isNullOrEmpty() -> emptyList()
                        pkgRanges.isNullOrEmpty() -> globalDeletedRanges
                        globalDeletedRanges.isEmpty() -> pkgRanges
                        else -> mergeTimeIntervals(globalDeletedRanges + pkgRanges)
                    }
                    val startClamped = maxOf(seg.startAt, deletedBeforeMs)
                    if (seg.endAt <= startClamped) {
                        emptyList()
                    } else if (combinedExclusions.isEmpty()) {
                        listOf(seg.copy(startAt = startClamped, durationMs = seg.endAt - startClamped))
                    } else {
                        subtractTimeIntervals(startClamped, seg.endAt, combinedExclusions)
                            .map { (s, e) ->
                                seg.copy(startAt = s, endAt = e, durationMs = e - s)
                            }
                    }
                }
                .filter { it.durationMs >= 1000L }

            val filteredUnlocks = collectedUnlocks.filter { ts ->
                ts >= deletedBeforeMs &&
                    globalDeletedRanges.none { (s, e) -> ts in s..e }
            }

            NotificationDatabaseHelper.getInstance(context)
                .saveScreenTimeSnapshot(
                    sessions = mergedSessions,
                    unlocks = filteredUnlocks,
                    minEndAtMs = minWriteEndAt,
                    replaceFromStartAtMs = replaceFromStartAtMs,
                )
            lastSyncAtMs = now
            NotistarPrefs.setLastScreenSyncAt(context, now)
            if (needsBackfill) {
                NotistarPrefs.setScreenHabitBackfilled(context, true)
            }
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
            addCalendarDays(todayStart, -dayOffset.coerceIn(0, 3650))
        }
        val computedOffset = daysBetweenCalendarDays(selectedStart, todayStart).coerceAtLeast(0)
        val isToday = computedOffset == 0
        val nextDayStart = addCalendarDays(selectedStart, 1)
        val selectedEnd = if (isToday) now else (nextDayStart - 1L)

        // Sync recent UsageStats events into permanent SQLite archive first.
        if (granted) {
            syncRecentUsageEventsToDb(context, now, force = true)
        }

        // Build strict Sunday -> Saturday week bar window containing selectedStart;
        // future days (> todayStart) stay blank with dayOffset < 0.
        val weekCal = Calendar.getInstance().apply { timeInMillis = selectedStart }
        val daysSinceSunday =
            (weekCal.get(Calendar.DAY_OF_WEEK) - Calendar.SUNDAY + 7) % 7
        val weekSundayStart = addCalendarDays(selectedStart, -daysSinceSunday)
        val dayStarts = LongArray(7)
        val dayEnds = LongArray(7)
        for (idx in 0 until 7) {
            val start = addCalendarDays(weekSundayStart, idx)
            dayStarts[idx] = start
            dayEnds[idx] = when {
                start > todayStart -> start
                start == todayStart -> now
                else -> addCalendarDays(start, 1) - 1L
            }
        }

        val ignored = NotistarPrefs.getEffectiveIgnoredPackagesForFeed(context)
        val dbHelper = NotificationDatabaseHelper.getInstance(context)
        val notifCountsByPkg = dbHelper.getNotificationCountsByPackage(
            fromMs = selectedStart,
            toMs = selectedEnd,
            excludedPackages = ignored
        )
        val notifCount = notifCountsByPkg.values.sum().toLong()
        val dailyGoalMinutes = NotistarPrefs.getDailyScreenGoalMinutes(context)
        val appGoalMinutes = NotistarPrefs.getAppScreenGoalMinutes(context)
        val strictLimitPackages = NotistarPrefs.getStrictLimitPackages(context)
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

        fun isTrackableApp(pkg: String?): Boolean =
            isTrackableAppInternal(pm, homePackages, trackableCache, pkg)

        // Query persisted sessions & unlocks in one DB round-trip covering selected week + rolling 7-day baseline.
        val rollingBaselineStart = addCalendarDays(todayStart, -7)
        val queryWindowStart = minOf(dayStarts[0], rollingBaselineStart, selectedStart)
        val queryWindowEnd = minOf(now, maxOf(dayEnds[6], selectedEnd))
        val allSessionsInWindow = dbHelper.queryScreenSessions(queryWindowStart, queryWindowEnd)
        val allUnlocksInWindow = dbHelper.queryScreenUnlocks(queryWindowStart, queryWindowEnd)

        val selectedAppSessions = ArrayList<NotificationDatabaseHelper.ScreenSessionRecord>()
        val rawHomeSessions = ArrayList<NotificationDatabaseHelper.ScreenSessionRecord>()
        val lockGlanceSessions = ArrayList<NotificationDatabaseHelper.ScreenSessionRecord>()
        var lockScreenMs = 0L

        for (raw in allSessionsInWindow) {
            if (raw.endAt <= selectedStart || raw.startAt >= selectedEnd) continue
            val clippedStart = maxOf(raw.startAt, selectedStart)
            val clippedEnd = minOf(raw.endAt, selectedEnd)
            val dur = clippedEnd - clippedStart
            if (dur < 1000L) continue
            val clipped = raw.copy(startAt = clippedStart, endAt = clippedEnd, durationMs = dur)
            when {
                clipped.packageName == PACKAGE_LOCK_SCREEN -> {
                    lockGlanceSessions.add(clipped)
                    lockScreenMs += dur
                }
                homePackages.contains(clipped.packageName) -> {
                    rawHomeSessions.add(clipped)
                }
                else -> {
                    selectedAppSessions.add(clipped)
                }
            }
        }

        val selectedUnlocks = allUnlocksInWindow.filter { it in selectedStart..selectedEnd }

        val hourlyMs = LongArray(24)
        val selectedAppDurations = HashMap<String, Long>()
        val selectedAppLaunches = HashMap<String, Int>()
        val selectedAppLongestSession = HashMap<String, Long>()
        var longestSessionMs = 0L
        var longestSessionPkg: String? = null

        for (s in selectedAppSessions) {
            selectedAppDurations[s.packageName] =
                (selectedAppDurations[s.packageName] ?: 0L) + s.durationMs
            selectedAppLaunches[s.packageName] =
                (selectedAppLaunches[s.packageName] ?: 0) + 1
            val prevAppLongest = selectedAppLongestSession[s.packageName] ?: 0L
            if (s.durationMs > prevAppLongest) {
                selectedAppLongestSession[s.packageName] = s.durationMs
            }
            if (s.durationMs > longestSessionMs) {
                longestSessionMs = s.durationMs
                longestSessionPkg = s.packageName
            }
        }

        // Merge overlapping multi-window / split-screen intervals for wall-clock totals & hourly bars.
        val mergedAppIntervals = mergeTimeIntervals(
            selectedAppSessions.map { it.startAt to it.endAt }
        )
        var selectedTotalMs = 0L
        val hourCal = Calendar.getInstance()
        for ((ivStart, ivEnd) in mergedAppIntervals) {
            selectedTotalMs += (ivEnd - ivStart)
            var cursor = ivStart
            while (cursor < ivEnd) {
                hourCal.timeInMillis = cursor
                val hourIdx = hourCal.get(Calendar.HOUR_OF_DAY).coerceIn(0, 23)
                hourCal.set(Calendar.MINUTE, 0)
                hourCal.set(Calendar.SECOND, 0)
                hourCal.set(Calendar.MILLISECOND, 0)
                hourCal.add(Calendar.HOUR_OF_DAY, 1)
                val nextHourBoundary = hourCal.timeInMillis
                val sliceEnd = minOf(ivEnd, nextHourBoundary)
                if (sliceEnd > cursor) {
                    hourlyMs[hourIdx] += (sliceEnd - cursor)
                    cursor = sliceEnd
                } else {
                    break
                }
            }
        }

        // Subtract active app intervals from Home Screen so floating/split windows over launcher aren't double-counted.
        val homeSessions = ArrayList<NotificationDatabaseHelper.ScreenSessionRecord>()
        var homeScreenMs = 0L
        for (h in rawHomeSessions) {
            for ((hStart, hEnd) in subtractTimeIntervals(h.startAt, h.endAt, mergedAppIntervals)) {
                val hDur = hEnd - hStart
                if (hDur >= 1000L) {
                    homeSessions.add(h.copy(startAt = hStart, endAt = hEnd, durationMs = hDur))
                    homeScreenMs += hDur
                }
            }
        }

        // Compute 7-day bar totals using merged wall-clock intervals per day + queryAndAggregateUsageStats fallback if empty
        val usageStatsManager =
            context.getSystemService(Context.USAGE_STATS_SERVICE) as? UsageStatsManager
        val dailyIntervals = Array(7) { ArrayList<Pair<Long, Long>>() }
        val dailyTotalMs = LongArray(7)
        val dailyUnlocks = IntArray(7)

        for (s in allSessionsInWindow) {
            if (s.packageName == PACKAGE_LOCK_SCREEN || homePackages.contains(s.packageName)) {
                continue
            }
            for (idx in 0 until 7) {
                if (dayStarts[idx] > todayStart || s.endAt <= dayStarts[idx] || s.startAt >= dayEnds[idx]) continue
                val clippedStart = maxOf(s.startAt, dayStarts[idx])
                val clippedEnd = minOf(s.endAt, dayEnds[idx])
                if (clippedEnd - clippedStart >= 1000L) {
                    dailyIntervals[idx].add(clippedStart to clippedEnd)
                }
            }
        }
        for (idx in 0 until 7) {
            dailyTotalMs[idx] = if (dayStarts[idx] > todayStart) {
                0L
            } else {
                sumMergedIntervals(mergeTimeIntervals(dailyIntervals[idx]))
            }
        }
        for (ts in allUnlocksInWindow) {
            for (idx in 0 until 7) {
                if (dayStarts[idx] <= todayStart && ts in dayStarts[idx]..dayEnds[idx]) {
                    dailyUnlocks[idx] += 1
                }
            }
        }

        val deletedBeforeMs = NotistarPrefs.getScreenDeletedBeforeMs(context)
        val globalDeletedRanges = NotistarPrefs.getScreenDeletedRanges(context)
        val pkgDeletedRanges = NotistarPrefs.getScreenDeletedRangesByPackage(context)
        for (idx in 0 until 7) {
            if (dayStarts[idx] > todayStart) continue
            val dayDeleted = deletedBeforeMs > dayStarts[idx] ||
                globalDeletedRanges.any { (s, e) -> e >= dayStarts[idx] && s <= dayEnds[idx] }
            if (dailyTotalMs[idx] == 0L && usageStatsManager != null && !dayDeleted) {
                try {
                    val dailyStats = usageStatsManager.queryUsageStats(
                        UsageStatsManager.INTERVAL_DAILY,
                        dayStarts[idx],
                        dayEnds[idx]
                    )
                    if (!dailyStats.isNullOrEmpty()) {
                        val perPkgMs = HashMap<String, Long>()
                        for (stats in dailyStats) {
                            val pkg = stats.packageName ?: continue
                            if (!isTrackableApp(pkg)) continue
                            val pkgBlockedForDay = pkgDeletedRanges[pkg]?.any { (s, e) ->
                                e >= dayStarts[idx] && s <= dayEnds[idx]
                            } == true
                            if (pkgBlockedForDay) continue
                            val span = stats.lastTimeStamp - stats.firstTimeStamp
                            // Skip compacted multi-day weekly/monthly buckets on old history dates.
                            if (span > DAY_MS + (6L * HOUR_MS)) continue
                            if (stats.lastTimeUsed < dayStarts[idx] ||
                                stats.lastTimeUsed > dayEnds[idx] ||
                                stats.lastTimeStamp <= dayStarts[idx] + HOUR_MS ||
                                stats.firstTimeStamp >= dayEnds[idx] ||
                                stats.firstTimeStamp < dayStarts[idx] - (12L * HOUR_MS)
                            ) {
                                continue
                            }
                            val fgMs = stats.totalTimeInForeground.coerceIn(0L, DAY_MS)
                            if (fgMs >= 1000L) {
                                perPkgMs[pkg] = minOf(DAY_MS, (perPkgMs[pkg] ?: 0L) + fgMs)
                            }
                        }
                        if (perPkgMs.isNotEmpty()) {
                            val fallbackSum = perPkgMs.values.sum().coerceAtMost(DAY_MS)
                            if (dayStarts[idx] == selectedStart && selectedAppSessions.isEmpty()) {
                                selectedAppDurations.putAll(perPkgMs)
                            }
                            dailyTotalMs[idx] = fallbackSum
                            if (dayStarts[idx] == selectedStart && selectedTotalMs == 0L) {
                                selectedTotalMs = fallbackSum
                            }
                        }
                    }
                } catch (_: Exception) {
                }
            }
        }

        // Compute accurate 7-day rolling baseline across the 7 completed days before todayStart
        // when viewing the current week (so Sunday/Monday aren't skewed), or active days of a past week.
        val isCurrentWeek = todayStart in dayStarts[0]..dayStarts[6]
        val rollingSevenDayAvgMs: Long = if (isCurrentWeek) {
            val prevDayIntervals = Array(7) { ArrayList<Pair<Long, Long>>() }
            val prevDayStarts = LongArray(7) { i -> addCalendarDays(todayStart, -(7 - i)) }
            val prevDayEnds = LongArray(7) { i -> addCalendarDays(prevDayStarts[i], 1) - 1L }
            for (s in allSessionsInWindow) {
                if (s.packageName == PACKAGE_LOCK_SCREEN || homePackages.contains(s.packageName)) continue
                for (i in 0 until 7) {
                    if (s.endAt <= prevDayStarts[i] || s.startAt >= prevDayEnds[i]) continue
                    val cs = maxOf(s.startAt, prevDayStarts[i])
                    val ce = minOf(s.endAt, prevDayEnds[i])
                    if (ce - cs >= 1000L) prevDayIntervals[i].add(cs to ce)
                }
            }
            val prevActiveTotals = (0 until 7)
                .map { i -> sumMergedIntervals(mergeTimeIntervals(prevDayIntervals[i])) }
                .filter { it > 0L }
            if (prevActiveTotals.isNotEmpty()) {
                prevActiveTotals.sum() / prevActiveTotals.size
            } else {
                selectedTotalMs
            }
        } else {
            val weekActiveTotals = (0 until 7)
                .filter { i -> dayStarts[i] < todayStart && dailyTotalMs[i] > 0L }
                .map { i -> dailyTotalMs[i] }
            if (weekActiveTotals.isNotEmpty()) {
                weekActiveTotals.sum() / weekActiveTotals.size
            } else {
                selectedTotalMs
            }
        }

        val dayFmt = SimpleDateFormat("EEE", Locale.getDefault())
        val dailyList = ArrayList<Map<String, Any?>>(7)
        for (idx in 0 until 7) {
            val isFuture = dayStarts[idx] > todayStart
            val offsetFromToday = signedDaysBetweenCalendarDays(dayStarts[idx], todayStart)
            dailyList.add(
                mapOf(
                    "dayOffset" to offsetFromToday,
                    "dayStartMs" to dayStarts[idx],
                    "label" to dayFmt.format(Date(dayStarts[idx])),
                    "totalMs" to if (isFuture) 0L else dailyTotalMs[idx],
                    "unlockCount" to if (isFuture) 0 else dailyUnlocks[idx]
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
                    "longestSessionMs" to (selectedAppLongestSession[pkg] ?: 0L),
                    "notificationCount" to appNotifs,
                    "goalMinutes" to (appGoalMinutes[pkg] ?: 0),
                    "strictLimitMode" to strictLimitPackages.contains(pkg)
                )
            }
            .sortedByDescending { (it["durationMs"] as Long) }

        val sessionEntries = selectedAppSessions.map { s ->
            mapOf(
                "packageName" to s.packageName,
                "appName" to s.appName,
                "startAt" to s.startAt,
                "endAt" to s.endAt,
                "durationMs" to s.durationMs
            )
        }
        val homeSessionEntries = homeSessions.map { s ->
            mapOf(
                "packageName" to s.packageName,
                "appName" to s.appName,
                "startAt" to s.startAt,
                "endAt" to s.endAt,
                "durationMs" to s.durationMs
            )
        }
        val lockGlanceEntries = lockGlanceSessions.map { s ->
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
            "homeScreenMs" to homeScreenMs,
            "homeSessionCount" to homeSessions.size,
            "homeSessions" to homeSessionEntries,
            "lockScreenMs" to lockScreenMs,
            "lockGlanceCount" to lockGlanceSessions.size,
            "lockGlances" to lockGlanceEntries,
            "unlockCount" to selectedUnlocks.size,
            "launchCount" to totalLaunches,
            "notificationCount" to notifCount,
            "dailyGoalMinutes" to dailyGoalMinutes,
            "rollingSevenDayAvgMs" to rollingSevenDayAvgMs,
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

    private fun addCalendarDays(dayStartMs: Long, deltaDays: Int): Long {
        val cal = Calendar.getInstance().apply {
            timeInMillis = dayStartMs
            add(Calendar.DAY_OF_YEAR, deltaDays)
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        return cal.timeInMillis
    }

    private fun daysBetweenCalendarDays(earlierDayStartMs: Long, laterDayStartMs: Long): Int {
        if (laterDayStartMs <= earlierDayStartMs) return 0
        // Adding 12 hours before integer division absorbs +/- 1h DST shifts cleanly.
        return ((laterDayStartMs - earlierDayStartMs + (12L * HOUR_MS)) / DAY_MS).toInt()
    }

    private fun signedDaysBetweenCalendarDays(earlierDayStartMs: Long, laterDayStartMs: Long): Int {
        return if (laterDayStartMs >= earlierDayStartMs) {
            ((laterDayStartMs - earlierDayStartMs + (12L * HOUR_MS)) / DAY_MS).toInt()
        } else {
            -((earlierDayStartMs - laterDayStartMs + (12L * HOUR_MS)) / DAY_MS).toInt()
        }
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
            val offsetFromToday = signedDaysBetweenCalendarDays(dayStarts[idx], todayStart)
            dailyList.add(
                mapOf(
                    "dayOffset" to offsetFromToday,
                    "dayStartMs" to dayStarts[idx],
                    "label" to dayFmt.format(Date(dayStarts[idx])),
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
            "homeScreenMs" to 0L,
            "homeSessionCount" to 0,
            "homeSessions" to emptyList<Map<String, Any?>>(),
            "lockScreenMs" to 0L,
            "lockGlanceCount" to 0,
            "lockGlances" to emptyList<Map<String, Any?>>(),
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
        val packages = HashSet<String>(KNOWN_HOME_LAUNCHERS)
        try {
            val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
            val resolved = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.queryIntentActivities(
                    intent,
                    PackageManager.ResolveInfoFlags.of(0L)
                )
            } else {
                @Suppress("DEPRECATION")
                pm.queryIntentActivities(intent, 0)
            }
            for (info in resolved) {
                info.activityInfo?.packageName?.let { packages.add(it) }
            }
        } catch (_: Exception) {
        }
        return packages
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
            // Only ACTIVITY_PAUSED signals a resumed activity leaving foreground.
            // ACTIVITY_STOPPED from an earlier activity arrives ~400ms after a new activity in
            // the same app resumes, so treating STOPPED as exit cuts off intra-app sessions.
            return eventType == UsageEvents.Event.ACTIVITY_PAUSED
        }
        @Suppress("DEPRECATION")
        return eventType == UsageEvents.Event.MOVE_TO_BACKGROUND
    }

    private fun isForceTeardownEvent(eventType: Int): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            return eventType == UsageEvents.Event.ACTIVITY_STOPPED ||
                eventType == EVENT_ACTIVITY_DESTROYED
        }
        return false
    }

    private fun isDeviceLifecycleBoundaryEvent(eventType: Int): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            return eventType == UsageEvents.Event.DEVICE_SHUTDOWN ||
                eventType == UsageEvents.Event.DEVICE_STARTUP
        }
        return false
    }

    private fun isTrackableAppInternal(
        pm: PackageManager,
        homePackages: Set<String>,
        cache: MutableMap<String, Boolean>,
        pkg: String?,
    ): Boolean {
        if (pkg.isNullOrBlank() || pkg == PACKAGE_LOCK_SCREEN) return false
        cache[pkg]?.let { return it }
        val result = when {
            EXCLUDED_SYSTEM_PACKAGES.contains(pkg) -> false
            homePackages.contains(pkg) -> false
            INTERACTIVE_SYSTEM_PACKAGES.contains(pkg) -> true
            pm.getLaunchIntentForPackage(pkg) != null -> true
            else -> try {
                val appInfo = pm.getApplicationInfo(pkg, 0)
                (appInfo.flags and ApplicationInfo.FLAG_SYSTEM) == 0
            } catch (_: Exception) {
                false
            }
        }
        cache[pkg] = result
        return result
    }

    private fun mergeIntraPackageSessions(
        rawSegments: List<NotificationDatabaseHelper.ScreenSessionRecord>,
        resumeTransitions: List<Pair<Long, String>>,
    ): List<NotificationDatabaseHelper.ScreenSessionRecord> {
        if (rawSegments.isEmpty()) return emptyList()
        val sortedResumes = resumeTransitions.sortedBy { it.first }
        fun hasOtherResumeInGap(pkg: String, fromInclusive: Long, toExclusive: Long): Boolean {
            if (toExclusive <= fromInclusive || sortedResumes.isEmpty()) return false
            var lo = 0
            var hi = sortedResumes.size - 1
            var firstAtOrAfter = sortedResumes.size
            while (lo <= hi) {
                val mid = (lo + hi) ushr 1
                if (sortedResumes[mid].first >= fromInclusive) {
                    firstAtOrAfter = mid
                    hi = mid - 1
                } else {
                    lo = mid + 1
                }
            }
            var idx = firstAtOrAfter
            while (idx < sortedResumes.size && sortedResumes[idx].first < toExclusive) {
                if (sortedResumes[idx].second != pkg) return true
                idx++
            }
            return false
        }

        val byPkg = rawSegments.groupBy { it.packageName }
        val merged = ArrayList<NotificationDatabaseHelper.ScreenSessionRecord>(rawSegments.size)
        for ((pkg, list) in byPkg) {
            if (pkg == PACKAGE_LOCK_SCREEN) {
                merged.addAll(list)
                continue
            }
            val sorted = list.sortedBy { it.startAt }
            var current = sorted[0]
            for (i in 1 until sorted.size) {
                val next = sorted[i]
                val gap = next.startAt - current.endAt
                val canMerge = gap <= 2_000L &&
                    (gap <= 0L || !hasOtherResumeInGap(pkg, current.endAt, next.startAt))
                if (canMerge) {
                    val newEnd = maxOf(current.endAt, next.endAt)
                    current = current.copy(
                        endAt = newEnd,
                        durationMs = newEnd - current.startAt
                    )
                } else {
                    merged.add(current)
                    current = next
                }
            }
            merged.add(current)
        }
        merged.sortBy { it.startAt }
        return merged
    }

    private fun mergeTimeIntervals(intervals: List<Pair<Long, Long>>): List<Pair<Long, Long>> {
        if (intervals.isEmpty()) return emptyList()
        val sorted = intervals.filter { it.second > it.first }.sortedBy { it.first }
        if (sorted.isEmpty()) return emptyList()
        val merged = ArrayList<Pair<Long, Long>>(sorted.size)
        var curStart = sorted[0].first
        var curEnd = sorted[0].second
        for (i in 1 until sorted.size) {
            val (nextStart, nextEnd) = sorted[i]
            if (nextStart <= curEnd) {
                if (nextEnd > curEnd) curEnd = nextEnd
            } else {
                merged.add(curStart to curEnd)
                curStart = nextStart
                curEnd = nextEnd
            }
        }
        merged.add(curStart to curEnd)
        return merged
    }

    private fun sumMergedIntervals(mergedIntervals: List<Pair<Long, Long>>): Long {
        var total = 0L
        for ((s, e) in mergedIntervals) {
            if (e > s) total += (e - s)
        }
        return total
    }

    private fun subtractTimeIntervals(
        targetStart: Long,
        targetEnd: Long,
        excludedSortedMerged: List<Pair<Long, Long>>,
    ): List<Pair<Long, Long>> {
        if (targetEnd <= targetStart) return emptyList()
        if (excludedSortedMerged.isEmpty()) return listOf(targetStart to targetEnd)
        val result = ArrayList<Pair<Long, Long>>()
        var cursor = targetStart
        for ((exStart, exEnd) in excludedSortedMerged) {
            if (exEnd <= cursor) continue
            if (exStart >= targetEnd) break
            if (exStart > cursor) {
                result.add(cursor to minOf(exStart, targetEnd))
            }
            if (exEnd > cursor) {
                cursor = exEnd
            }
            if (cursor >= targetEnd) break
        }
        if (cursor < targetEnd) {
            result.add(cursor to targetEnd)
        }
        return result
    }

    private fun isScreenInteractiveEvent(eventType: Int): Boolean {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
            eventType == UsageEvents.Event.SCREEN_INTERACTIVE
    }

    private fun isScreenNonInteractiveEvent(eventType: Int): Boolean {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
            eventType == UsageEvents.Event.SCREEN_NON_INTERACTIVE
    }

    private fun isKeyguardShownEvent(eventType: Int): Boolean {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
            eventType == UsageEvents.Event.KEYGUARD_SHOWN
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

    private val EXCLUDED_SYSTEM_PACKAGES = setOf(
        "android",
        "com.android.systemui",
        "com.android.permissioncontroller",
        "com.google.android.permissioncontroller",
        "com.android.packageinstaller",
        "com.google.android.packageinstaller",
        "com.android.intentresolver",
        "com.android.captiveportallogin",
        "com.android.vpndialogs",
    )

    private val INTERACTIVE_SYSTEM_PACKAGES = setOf(
        "com.android.settings",
        "com.android.incallui",
        "com.samsung.android.incallui",
        "com.google.android.dialer",
        "com.android.dialer",
        "com.android.documentsui",
        "com.google.android.documentsui",
    )

    private val KNOWN_HOME_LAUNCHERS = setOf(
        "com.google.android.apps.nexuslauncher",
        "com.sec.android.app.launcher",
        "com.miui.home",
        "com.oppo.launcher",
        "com.coloros.launcher",
        "com.bbk.launcher2",
        "com.oneplus.launcher",
        "net.oneplus.launcher",
        "com.android.launcher3",
        "com.huawei.android.launcher",
        "com.nothing.launcher",
        "com.motorola.launcher3",
    )

    private const val EVENT_ACTIVITY_DESTROYED = 24
    private const val HOUR_MS = 60L * 60L * 1000L
    private const val DAY_MS = 24L * HOUR_MS
}
