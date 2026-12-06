package com.abhiraj.notistar

import android.content.Context
import android.content.SharedPreferences

object NotistarPrefs {
    private const val PREFS_NAME = "notistar_prefs"
    private const val KEY_CAPTURE_ENABLED = "capture_enabled"
    private const val KEY_KEEP_ALIVE_ENABLED = "keep_alive_enabled"
    private const val KEY_DEDUP_WINDOW_MS = "dedup_window_ms"
    private const val KEY_IGNORED_PACKAGES = "ignored_packages"

    private fun prefs(context: Context): SharedPreferences =
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    fun isCaptureEnabled(context: Context): Boolean =
        prefs(context).getBoolean(KEY_CAPTURE_ENABLED, true)

    fun setCaptureEnabled(context: Context, enabled: Boolean) {
        prefs(context).edit().putBoolean(KEY_CAPTURE_ENABLED, enabled).apply()
    }

    fun isKeepAliveEnabled(context: Context): Boolean =
        prefs(context).getBoolean(KEY_KEEP_ALIVE_ENABLED, true)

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
            current.remove(packageName)
        }
        prefs(context).edit().putStringSet(KEY_IGNORED_PACKAGES, current).apply()
    }

    fun toMap(context: Context): Map<String, Any> = mapOf(
        "captureEnabled" to isCaptureEnabled(context),
        "keepAliveEnabled" to isKeepAliveEnabled(context),
        "dedupWindowMs" to getDedupWindowMs(context),
        "ignoredPackages" to getIgnoredPackages(context).sorted(),
    )
}
