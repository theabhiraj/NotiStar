package com.abhiraj.notistar

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.provider.CallLog
import android.telecom.TelecomManager
import java.security.MessageDigest

object CallLogSyncHelper {

    fun isCallLogPermissionGranted(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        return context.checkSelfPermission(Manifest.permission.READ_CALL_LOG) ==
            PackageManager.PERMISSION_GRANTED
    }

    @Synchronized
    fun syncRecentCalls(context: Context, limit: Int = 100): Int {
        val appContext = context.applicationContext
        if (!NotistarPrefs.isCaptureEnabled(appContext)) return 0
        if (!isCallLogPermissionGranted(appContext)) return 0

        val dialerPkg = resolveDefaultDialerPackage(appContext)
        val dialerName = resolveAppLabel(appContext, dialerPkg)

        val projection = arrayOf(
            CallLog.Calls._ID,
            CallLog.Calls.NUMBER,
            CallLog.Calls.CACHED_NAME,
            CallLog.Calls.TYPE,
            CallLog.Calls.DATE,
            CallLog.Calls.DURATION,
        )

        val dbHelper = NotificationDatabaseHelper.getInstance(appContext)
        val newlyInserted = mutableListOf<Map<String, Any?>>()
        val updatedRows = mutableListOf<Map<String, Any?>>()

        try {
            appContext.contentResolver.query(
                CallLog.Calls.CONTENT_URI,
                projection,
                null,
                null,
                "${CallLog.Calls.DATE} DESC"
            )?.use { cursor ->
                val idIdx = cursor.getColumnIndex(CallLog.Calls._ID)
                val numIdx = cursor.getColumnIndex(CallLog.Calls.NUMBER)
                val nameIdx = cursor.getColumnIndex(CallLog.Calls.CACHED_NAME)
                val typeIdx = cursor.getColumnIndex(CallLog.Calls.TYPE)
                val dateIdx = cursor.getColumnIndex(CallLog.Calls.DATE)
                val durIdx = cursor.getColumnIndex(CallLog.Calls.DURATION)

                var scanned = 0
                while (cursor.moveToNext() && scanned < limit) {
                    scanned++
                    val callId = if (idIdx >= 0) cursor.getLong(idIdx) else continue
                    val rawNumber = if (numIdx >= 0) cursor.getString(numIdx)?.trim().orEmpty() else ""
                    val cachedName = if (nameIdx >= 0) cursor.getString(nameIdx)?.trim().orEmpty() else ""
                    val callType = if (typeIdx >= 0) cursor.getInt(typeIdx) else CallLog.Calls.INCOMING_TYPE
                    val dateMs = if (dateIdx >= 0) cursor.getLong(dateIdx) else 0L
                    val durationSec = if (durIdx >= 0) cursor.getLong(durIdx).coerceAtLeast(0L) else 0L

                    if (dateMs <= 0L) continue

                    val displayTitle = when {
                        cachedName.isNotEmpty() -> cachedName
                        rawNumber.isNotEmpty() -> rawNumber
                        else -> "Unknown caller"
                    }
                    val subText = if (cachedName.isNotEmpty() && rawNumber.isNotEmpty()) rawNumber else null

                    val (channelId, description, endMs) = describeCall(callType, durationSec, dateMs)
                    val callKey = "call_log_${callId}_$dateMs"
                    val legacyKey = "call_log_$callId"
                    val hash = sha256("$legacyKey|$displayTitle|$description|$dateMs|$durationSec")

                    val (row, wasUpdate) = dbHelper.upsertCallLogEntry(
                        callLogKey = callKey,
                        legacyKey = legacyKey,
                        packageName = dialerPkg,
                        appName = dialerName,
                        title = displayTitle,
                        text = description,
                        subText = subText,
                        channelId = channelId,
                        postedAt = dateMs,
                        removedAt = endMs,
                        contentHash = hash,
                    )
                    if (row != null) {
                        if (wasUpdate) {
                            updatedRows.add(row)
                        } else {
                            newlyInserted.add(row)
                        }
                    }
                }
            }
        } catch (_: SecurityException) {
            return 0
        } catch (_: Exception) {
            return 0
        }

        if (newlyInserted.size > 5) {
            NotistarEventBus.emitBulkRefresh()
        } else {
            for (item in newlyInserted.asReversed()) {
                NotistarEventBus.emitNotificationAdded(item)
            }
            for (item in updatedRows) {
                NotistarEventBus.emitNotificationUpdated(item)
            }
        }
        return newlyInserted.size + updatedRows.size
    }

    private fun describeCall(type: Int, durationSec: Long, startMs: Long): Triple<String, String, Long?> {
        return when (type) {
            CallLog.Calls.INCOMING_TYPE -> {
                if (durationSec > 0L) {
                    Triple(
                        "call_incoming_answered",
                        "Incoming call • Answered (${formatDuration(durationSec)})",
                        startMs + durationSec * 1000L
                    )
                } else {
                    Triple("call_incoming_unanswered", "Incoming call • Not answered", null)
                }
            }
            CallLog.Calls.OUTGOING_TYPE -> {
                if (durationSec > 0L) {
                    Triple(
                        "call_outgoing_answered",
                        "Outgoing call • Answered (${formatDuration(durationSec)})",
                        startMs + durationSec * 1000L
                    )
                } else {
                    Triple("call_outgoing_unanswered", "Outgoing call • Not answered", null)
                }
            }
            CallLog.Calls.MISSED_TYPE -> Triple("call_missed", "Missed call", null)
            5 -> Triple("call_rejected", "Rejected call", null) // CallLog.Calls.REJECTED_TYPE
            6 -> Triple("call_blocked", "Blocked call", null)   // CallLog.Calls.BLOCKED_TYPE
            7 -> Triple("call_answered_externally", "Answered on another device", null)
            else -> {
                if (durationSec > 0L) {
                    Triple(
                        "call_other",
                        "Call • ${formatDuration(durationSec)}",
                        startMs + durationSec * 1000L
                    )
                } else {
                    Triple("call_other", "Call", null)
                }
            }
        }
    }

    private fun formatDuration(seconds: Long): String {
        if (seconds < 60L) return "${seconds}s"
        val hours = seconds / 3600L
        val mins = (seconds % 3600L) / 60L
        val secs = seconds % 60L
        return if (hours > 0L) {
            if (mins > 0L) "${hours}h ${mins}m" else "${hours}h"
        } else {
            if (secs > 0L) "${mins}m ${secs}s" else "${mins}m"
        }
    }

    fun resolveDefaultDialerPackage(context: Context): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            try {
                val tm = context.getSystemService(Context.TELECOM_SERVICE) as? TelecomManager
                val pkg = tm?.defaultDialerPackage
                if (!pkg.isNullOrBlank()) return pkg
            } catch (_: Exception) {
                // Fall back below
            }
        }
        return "com.android.dialer"
    }

    fun resolveAppLabel(context: Context, pkg: String): String {
        return try {
            val pm = context.packageManager
            val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.getApplicationInfo(pkg, PackageManager.ApplicationInfoFlags.of(0))
            } else {
                @Suppress("DEPRECATION")
                pm.getApplicationInfo(pkg, 0)
            }
            pm.getApplicationLabel(info).toString().ifBlank { "Phone" }
        } catch (_: Exception) {
            "Phone"
        }
    }

    private fun sha256(input: String): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(input.toByteArray(Charsets.UTF_8))
        return digest.joinToString("") { "%02x".format(it) }
    }
}
