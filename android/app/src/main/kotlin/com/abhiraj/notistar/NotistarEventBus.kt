package com.abhiraj.notistar

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel

object NotistarEventBus {
    private val mainHandler = Handler(Looper.getMainLooper())
    @Volatile
    private var eventSink: EventChannel.EventSink? = null

    fun attach(sink: EventChannel.EventSink?) {
        eventSink = sink
    }

    fun emitNotificationAdded(record: Map<String, Any?>) {
        emit(mapOf("type" to "notification_added", "data" to record))
    }

    fun emitNotificationUpdated(record: Map<String, Any?>) {
        emit(mapOf("type" to "notification_updated", "data" to record))
    }

    fun emitBulkRefresh() {
        emit(mapOf("type" to "bulk_refresh"))
    }

    fun emitNotificationRemoved(notificationKey: String, removedAt: Long) {
        emit(
            mapOf(
                "type" to "notification_removed",
                "key" to notificationKey,
                "removedAt" to removedAt,
            )
        )
    }

    fun emitServiceStatusChanged(connected: Boolean) {
        emit(mapOf("type" to "service_status", "listenerConnected" to connected))
    }

    fun emitPermissionsRefresh() {
        emit(mapOf("type" to "permissions_refresh"))
    }

    fun emitScreenTimeRefresh() {
        emit(mapOf("type" to "screen_time_refresh"))
    }

    fun emitBackupResult(action: String, primaryCount: Int, secondaryCount: Int) {
        emit(
            mapOf(
                "type" to "backup_result",
                "action" to action,
                "primaryCount" to primaryCount,
                "secondaryCount" to secondaryCount,
            )
        )
    }

    private fun emit(payload: Map<String, Any?>) {
        val sink = eventSink ?: return
        mainHandler.post {
            try {
                sink.success(payload)
            } catch (_: Exception) {
                // Ignore if Flutter engine detached mid-dispatch
            }
        }
    }
}
