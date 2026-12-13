package com.abhiraj.notistar

import android.content.Context
import android.content.SharedPreferences
import org.json.JSONArray
import org.json.JSONObject

object NotistarPrefs {
    private const val PREFS_NAME = "notistar_prefs"
    private const val KEY_CAPTURE_ENABLED = "capture_enabled"
    private const val KEY_KEEP_ALIVE_ENABLED = "keep_alive_enabled"
    private const val KEY_DEDUP_WINDOW_MS = "dedup_window_ms"
    private const val KEY_IGNORED_PACKAGES = "ignored_packages"
    private const val KEY_DAILY_SCREEN_GOAL_MIN = "daily_screen_goal_min"
    private const val KEY_APP_SCREEN_GOALS = "app_screen_goals"
    private const val KEY_STRICT_LIMIT_MODE = "strict_limit_mode"
    private const val KEY_STRICT_LIMIT_PACKAGES = "strict_limit_packages"
    private const val KEY_APP_TEMP_SNOOZES = "app_temp_snoozes"
    private const val KEY_LAST_SCREEN_SYNC_AT = "last_screen_sync_at"
    private const val KEY_DEFAULT_FEED_FILTER = "default_feed_filter"
    private const val KEY_SCREEN_HABIT_BACKFILLED_V2 = "screen_habit_backfilled_v3"
    private const val KEY_THEME_MODE = "theme_mode"
    private const val KEY_SCREEN_DELETED_BEFORE_MS = "screen_deleted_before_ms"
    private const val KEY_SCREEN_DELETED_RANGES = "screen_deleted_ranges"
    private const val KEY_SCREEN_DELETED_PKG_RANGES = "screen_deleted_pkg_ranges"
    private const val KEY_SHOW_NO_ONGOING_FILTER = "show_no_ongoing_filter"
    private const val KEY_BLOCKED_CAPTURE_PACKAGES = "blocked_capture_packages"
    private const val KEY_SHOW_TAGS = "show_tags"
    private const val KEY_SYSTEM_UI_MODE = "system_ui_mode"

    private val VALID_DEFAULT_FILTERS = setOf("all", "no_ongoing", "apps", "calls", "today")
    private val VALID_THEME_MODES = setOf("system", "light", "dark")
    private val VALID_SYSTEM_UI_MODES = setOf("off", "on", "mute")
    val SYSTEM_UI_PACKAGES = setOf("com.android.systemui", "android")

    private fun prefs(context: Context): SharedPreferences =
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    fun isCaptureEnabled(context: Context): Boolean = true

    fun setCaptureEnabled(context: Context, enabled: Boolean) {
        // Incoming notification capture stays enabled while app access is granted.
        // prefs(context).edit().putBoolean(KEY_CAPTURE_ENABLED, enabled).apply()
        prefs(context).edit().putBoolean(KEY_CAPTURE_ENABLED, true).apply()
    }

    fun isKeepAliveEnabled(context: Context): Boolean =
        // Temporarily disabled by default; uncomment/set default to true to restore keep-alive notification.
        prefs(context).getBoolean(KEY_KEEP_ALIVE_ENABLED, false)

    fun setKeepAliveEnabled(context: Context, enabled: Boolean) {
        prefs(context).edit().putBoolean(KEY_KEEP_ALIVE_ENABLED, enabled).apply()
    }

    fun getDedupWindowMs(context: Context): Long =
        prefs(context).getLong(KEY_DEDUP_WINDOW_MS, 1000L)

    fun setDedupWindowMs(context: Context, ms: Long) {
        prefs(context).edit().putLong(KEY_DEDUP_WINDOW_MS, ms.coerceAtLeast(0L)).apply()
    }

    fun getIgnoredPackages(context: Context): Set<String> =
        prefs(context).getStringSet(KEY_IGNORED_PACKAGES, emptySet())?.toSet() ?: emptySet()

    fun setPackageIgnored(context: Context, packageName: String, ignored: Boolean) {
        val current = getIgnoredPackages(context).toMutableSet()
        if (ignored) {
            current.add(packageName)
        } else {
            if (isSystemUiPackage(packageName)) {
                current.removeAll(SYSTEM_UI_PACKAGES)
            } else {
                current.remove(packageName)
            }
        }
        val editor = prefs(context).edit().putStringSet(KEY_IGNORED_PACKAGES, current)
        if (isSystemUiPackage(packageName)) {
            if (ignored) {
                editor.putString(KEY_SYSTEM_UI_MODE, "mute")
            } else if (getSystemUiMode(context) == "mute") {
                editor.putString(KEY_SYSTEM_UI_MODE, "on")
            }
        }
        editor.apply()
    }

    fun getDailyScreenGoalMinutes(context: Context): Int =
        prefs(context).getInt(KEY_DAILY_SCREEN_GOAL_MIN, 0).coerceAtLeast(0)

    fun setDailyScreenGoalMinutes(context: Context, minutes: Int) {
        prefs(context).edit().putInt(KEY_DAILY_SCREEN_GOAL_MIN, minutes.coerceAtLeast(0)).apply()
    }

    fun getAppScreenGoalMinutes(context: Context): Map<String, Int> {
        val raw = prefs(context).getString(KEY_APP_SCREEN_GOALS, null) ?: return emptyMap()
        return try {
            val json = JSONObject(raw)
            val result = HashMap<String, Int>()
            val keys = json.keys()
            while (keys.hasNext()) {
                val pkg = keys.next()
                val min = json.optInt(pkg, 0)
                if (min > 0) result[pkg] = min
            }
            result
        } catch (_: Exception) {
            emptyMap()
        }
    }

    fun setAppScreenGoalMinutes(context: Context, packageName: String, minutes: Int) {
        val current = getAppScreenGoalMinutes(context).toMutableMap()
        if (minutes <= 0) {
            current.remove(packageName)
        } else {
            current[packageName] = minutes
        }
        val json = JSONObject()
        for ((k, v) in current) {
            json.put(k, v)
        }
        prefs(context).edit().putString(KEY_APP_SCREEN_GOALS, json.toString()).apply()
    }

    fun isStrictLimitMode(context: Context): Boolean =
        prefs(context).getBoolean(KEY_STRICT_LIMIT_MODE, false)

    fun setStrictLimitMode(context: Context, strict: Boolean) {
        prefs(context).edit().putBoolean(KEY_STRICT_LIMIT_MODE, strict).apply()
    }

    fun getStrictLimitPackages(context: Context): Set<String> {
        val raw = prefs(context).getStringSet(KEY_STRICT_LIMIT_PACKAGES, emptySet())
        return if (raw.isNullOrEmpty()) emptySet() else HashSet(raw)
    }

    fun setAppStrictLimitMode(context: Context, packageName: String, strict: Boolean) {
        val updated = getStrictLimitPackages(context).toMutableSet()
        if (strict) {
            updated.add(packageName)
        } else {
            updated.remove(packageName)
        }
        prefs(context).edit().putStringSet(KEY_STRICT_LIMIT_PACKAGES, updated).apply()
    }

    fun isStrictLimitModeForPackage(context: Context, packageName: String): Boolean =
        isStrictLimitMode(context) || getStrictLimitPackages(context).contains(packageName)

    fun getLastScreenSyncAt(context: Context): Long =
        prefs(context).getLong(KEY_LAST_SCREEN_SYNC_AT, 0L)

    fun setLastScreenSyncAt(context: Context, ts: Long) {
        prefs(context).edit().putLong(KEY_LAST_SCREEN_SYNC_AT, ts).apply()
    }

    fun isScreenHabitBackfilled(context: Context): Boolean =
        prefs(context).getBoolean(KEY_SCREEN_HABIT_BACKFILLED_V2, false)

    fun setScreenHabitBackfilled(context: Context, done: Boolean) {
        prefs(context).edit().putBoolean(KEY_SCREEN_HABIT_BACKFILLED_V2, done).apply()
    }

    fun getScreenDeletedBeforeMs(context: Context): Long =
        prefs(context).getLong(KEY_SCREEN_DELETED_BEFORE_MS, 0L)

    fun markAllScreenTimeDeleted(context: Context, nowMs: Long) {
        prefs(context).edit()
            .putLong(KEY_SCREEN_DELETED_BEFORE_MS, nowMs)
            .putLong(KEY_LAST_SCREEN_SYNC_AT, nowMs)
            .putBoolean(KEY_SCREEN_HABIT_BACKFILLED_V2, true)
            .remove(KEY_SCREEN_DELETED_RANGES)
            .remove(KEY_SCREEN_DELETED_PKG_RANGES)
            .apply()
    }

    fun getScreenDeletedRanges(context: Context): List<Pair<Long, Long>> {
        val raw = prefs(context).getString(KEY_SCREEN_DELETED_RANGES, null) ?: return emptyList()
        return parseMergedRanges(raw, System.currentTimeMillis() - (14L * 86_400_000L))
    }

    fun getScreenDeletedRangesByPackage(context: Context): Map<String, List<Pair<Long, Long>>> {
        val raw = prefs(context).getString(KEY_SCREEN_DELETED_PKG_RANGES, null) ?: return emptyMap()
        val cutoff = System.currentTimeMillis() - (14L * 86_400_000L)
        return try {
            val json = JSONObject(raw)
            val result = HashMap<String, List<Pair<Long, Long>>>()
            val keys = json.keys()
            while (keys.hasNext()) {
                val pkg = keys.next()
                val arr = json.optJSONArray(pkg) ?: continue
                val parsed = parseJsonArrayRanges(arr, cutoff)
                if (parsed.isNotEmpty()) result[pkg] = parsed
            }
            result
        } catch (_: Exception) {
            emptyMap()
        }
    }

    fun addScreenDeletedRange(
        context: Context,
        packageNames: List<String>?,
        fromMs: Long,
        toMs: Long,
    ) {
        if (toMs <= fromMs) return
        val cutoff = System.currentTimeMillis() - (14L * 86_400_000L)
        if (toMs < cutoff) return
        val clippedFrom = maxOf(fromMs, cutoff)
        if (packageNames.isNullOrEmpty()) {
            val existing = getScreenDeletedRanges(context).toMutableList()
            existing.add(clippedFrom to toMs)
            val merged = mergeRangePairs(existing)
            prefs(context).edit()
                .putString(KEY_SCREEN_DELETED_RANGES, encodeRangesArray(merged).toString())
                .apply()
        } else {
            val map = getScreenDeletedRangesByPackage(context).toMutableMap()
            for (pkg in packageNames) {
                if (pkg.isBlank()) continue
                val list = (map[pkg] ?: emptyList()).toMutableList()
                list.add(clippedFrom to toMs)
                map[pkg] = mergeRangePairs(list)
            }
            val json = JSONObject()
            for ((pkg, list) in map) {
                if (list.isNotEmpty()) {
                    json.put(pkg, encodeRangesArray(list))
                }
            }
            prefs(context).edit()
                .putString(KEY_SCREEN_DELETED_PKG_RANGES, json.toString())
                .apply()
        }
    }

    private fun parseMergedRanges(raw: String, minKeepMs: Long): List<Pair<Long, Long>> {
        return try {
            parseJsonArrayRanges(JSONArray(raw), minKeepMs)
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun parseJsonArrayRanges(arr: JSONArray, minKeepMs: Long): List<Pair<Long, Long>> {
        val list = ArrayList<Pair<Long, Long>>(arr.length())
        for (i in 0 until arr.length()) {
            val pair = arr.optJSONArray(i) ?: continue
            if (pair.length() < 2) continue
            val s = pair.optLong(0, 0L)
            val e = pair.optLong(1, 0L)
            if (e > s && e >= minKeepMs) {
                list.add(maxOf(s, minKeepMs) to e)
            }
        }
        return mergeRangePairs(list)
    }

    private fun mergeRangePairs(ranges: List<Pair<Long, Long>>): List<Pair<Long, Long>> {
        if (ranges.isEmpty()) return emptyList()
        val sorted = ranges.filter { it.second > it.first }.sortedBy { it.first }
        if (sorted.isEmpty()) return emptyList()
        val out = ArrayList<Pair<Long, Long>>(sorted.size)
        var cs = sorted[0].first
        var ce = sorted[0].second
        for (i in 1 until sorted.size) {
            val (ns, ne) = sorted[i]
            if (ns <= ce) {
                if (ne > ce) ce = ne
            } else {
                out.add(cs to ce)
                cs = ns
                ce = ne
            }
        }
        out.add(cs to ce)
        return out
    }

    private fun encodeRangesArray(ranges: List<Pair<Long, Long>>): JSONArray {
        val outer = JSONArray()
        for ((s, e) in ranges) {
            outer.put(JSONArray().put(s).put(e))
        }
        return outer
    }

    fun getAppTempSnoozeUntil(context: Context, packageName: String): Long {
        val raw = prefs(context).getString(KEY_APP_TEMP_SNOOZES, null) ?: return 0L
        return try {
            JSONObject(raw).optLong(packageName, 0L)
        } catch (_: Exception) {
            0L
        }
    }

    fun setAppTempSnoozeUntil(context: Context, packageName: String, untilMs: Long) {
        val raw = prefs(context).getString(KEY_APP_TEMP_SNOOZES, null)
        val json = try {
            if (raw != null) JSONObject(raw) else JSONObject()
        } catch (_: Exception) {
            JSONObject()
        }
        if (untilMs <= 0L) {
            json.remove(packageName)
        } else {
            json.put(packageName, untilMs)
        }
        prefs(context).edit().putString(KEY_APP_TEMP_SNOOZES, json.toString()).apply()
    }

    fun isShowNoOngoingFilter(context: Context): Boolean =
        prefs(context).getBoolean(KEY_SHOW_NO_ONGOING_FILTER, false)

    fun setShowNoOngoingFilter(context: Context, show: Boolean) {
        val editor = prefs(context).edit().putBoolean(KEY_SHOW_NO_ONGOING_FILTER, show)
        if (!show && prefs(context).getString(KEY_DEFAULT_FEED_FILTER, "all") == "no_ongoing") {
            editor.putString(KEY_DEFAULT_FEED_FILTER, "all")
        }
        editor.apply()
    }

    fun getDefaultFeedFilter(context: Context): String {
        val raw = prefs(context).getString(KEY_DEFAULT_FEED_FILTER, "all")
        val normalized = if (raw != null && VALID_DEFAULT_FILTERS.contains(raw)) raw else "all"
        return if (normalized == "no_ongoing" && !isShowNoOngoingFilter(context)) {
            "all"
        } else {
            normalized
        }
    }

    fun setDefaultFeedFilter(context: Context, value: String) {
        val normalized = if (VALID_DEFAULT_FILTERS.contains(value)) value else "all"
        val finalVal = if (normalized == "no_ongoing" && !isShowNoOngoingFilter(context)) {
            "all"
        } else {
            normalized
        }
        prefs(context).edit().putString(KEY_DEFAULT_FEED_FILTER, finalVal).apply()
    }

    fun getBlockedCapturePackages(context: Context): Set<String> =
        prefs(context).getStringSet(KEY_BLOCKED_CAPTURE_PACKAGES, emptySet())?.toSet()
            ?: emptySet()

    fun isCaptureBlockedForPackage(context: Context, packageName: String): Boolean =
        getBlockedCapturePackages(context).contains(packageName)

    fun setPackageCaptureBlocked(context: Context, packageName: String, blocked: Boolean) {
        val current = getBlockedCapturePackages(context).toMutableSet()
        if (blocked) {
            current.add(packageName)
        } else {
            current.remove(packageName)
        }
        val editor = prefs(context).edit().putStringSet(KEY_BLOCKED_CAPTURE_PACKAGES, current)
        if (isSystemUiPackage(packageName)) {
            if (blocked) {
                editor.putString(KEY_SYSTEM_UI_MODE, "off")
            } else if (getSystemUiMode(context) == "off") {
                editor.putString(
                    KEY_SYSTEM_UI_MODE,
                    if (getIgnoredPackages(context).contains("com.android.systemui")) "mute" else "on"
                )
            }
        }
        editor.apply()
    }

    fun isSystemUiPackage(packageName: String): Boolean =
        SYSTEM_UI_PACKAGES.contains(packageName)

    fun getSystemUiMode(context: Context): String {
        val raw = prefs(context).getString(KEY_SYSTEM_UI_MODE, "off")
        return if (raw != null && VALID_SYSTEM_UI_MODES.contains(raw)) raw else "off"
    }

    fun setSystemUiMode(context: Context, mode: String) {
        val normalized = if (VALID_SYSTEM_UI_MODES.contains(mode)) mode else "off"
        val ignored = getIgnoredPackages(context).toMutableSet()
        val blocked = getBlockedCapturePackages(context).toMutableSet()
        when (normalized) {
            "off" -> {
                ignored.removeAll(SYSTEM_UI_PACKAGES)
            }
            "mute" -> {
                blocked.removeAll(SYSTEM_UI_PACKAGES)
                ignored.remove("android")
                ignored.add("com.android.systemui")
            }
            "on" -> {
                blocked.removeAll(SYSTEM_UI_PACKAGES)
                ignored.removeAll(SYSTEM_UI_PACKAGES)
            }
        }
        prefs(context).edit()
            .putString(KEY_SYSTEM_UI_MODE, normalized)
            .putStringSet(KEY_IGNORED_PACKAGES, ignored)
            .putStringSet(KEY_BLOCKED_CAPTURE_PACKAGES, blocked)
            .apply()
    }

    fun getEffectiveIgnoredPackagesForFeed(context: Context): Set<String> {
        val ignored = getIgnoredPackages(context)
        if (getSystemUiMode(context) != "mute") return ignored
        return ignored + SYSTEM_UI_PACKAGES
    }

    fun isShowTags(context: Context): Boolean =
        prefs(context).getBoolean(KEY_SHOW_TAGS, true)

    fun setShowTags(context: Context, show: Boolean) {
        prefs(context).edit().putBoolean(KEY_SHOW_TAGS, show).apply()
    }

    fun getThemeMode(context: Context): String {
        val raw = prefs(context).getString(KEY_THEME_MODE, "system")
        return if (raw != null && VALID_THEME_MODES.contains(raw)) raw else "system"
    }

    fun setThemeMode(context: Context, value: String) {
        val normalized = if (VALID_THEME_MODES.contains(value)) value else "system"
        prefs(context).edit().putString(KEY_THEME_MODE, normalized).apply()
    }

    fun toMap(context: Context): Map<String, Any> = mapOf(
        "captureEnabled" to isCaptureEnabled(context),
        "keepAliveEnabled" to isKeepAliveEnabled(context),
        "dedupWindowMs" to getDedupWindowMs(context),
        "ignoredPackages" to getIgnoredPackages(context).sorted(),
        "blockedCapturePackages" to getBlockedCapturePackages(context).sorted(),
        "defaultFeedFilter" to getDefaultFeedFilter(context),
        "showNoOngoingFilter" to isShowNoOngoingFilter(context),
        "showTags" to isShowTags(context),
        "systemUiMode" to getSystemUiMode(context),
        "themeMode" to getThemeMode(context),
    )
}
