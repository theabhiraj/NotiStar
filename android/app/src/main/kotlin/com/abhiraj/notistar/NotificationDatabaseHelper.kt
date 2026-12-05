package com.abhiraj.notistar

import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.util.JsonReader
import android.util.JsonToken
import android.util.JsonWriter
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.security.MessageDigest
import java.util.Calendar

class NotificationDatabaseHelper private constructor(context: Context) :
    SQLiteOpenHelper(context.applicationContext, DATABASE_NAME, null, DATABASE_VERSION) {

    private val appContext: Context = context.applicationContext

    init {
        setWriteAheadLoggingEnabled(true)
    }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            """
            CREATE TABLE $TABLE_NOTIFICATIONS (
                $COL_ID INTEGER PRIMARY KEY AUTOINCREMENT,
                $COL_NOTIFICATION_KEY TEXT,
                $COL_PACKAGE_NAME TEXT NOT NULL,
                $COL_APP_NAME TEXT NOT NULL,
                $COL_TITLE TEXT,
                $COL_TEXT TEXT,
                $COL_BIG_TEXT TEXT,
                $COL_SUB_TEXT TEXT,
                $COL_SUMMARY_TEXT TEXT,
                $COL_CONVERSATION_TITLE TEXT,
                $COL_CATEGORY TEXT,
                $COL_CHANNEL_ID TEXT,
                $COL_POSTED_AT INTEGER NOT NULL,
                $COL_CAPTURED_AT INTEGER NOT NULL,
                $COL_REMOVED_AT INTEGER,
                $COL_IS_ONGOING INTEGER NOT NULL DEFAULT 0,
                $COL_IS_GROUP_SUMMARY INTEGER NOT NULL DEFAULT 0,
                $COL_IS_STARRED INTEGER NOT NULL DEFAULT 0,
                $COL_CONTENT_HASH TEXT NOT NULL,
                $COL_IS_DELETED_NOTICE INTEGER NOT NULL DEFAULT 0,
                $COL_DELETED_ORIGINAL_TEXT TEXT
            )
            """.trimIndent()
        )
        db.execSQL("CREATE INDEX idx_notif_captured_at ON $TABLE_NOTIFICATIONS($COL_CAPTURED_AT DESC)")
        db.execSQL("CREATE INDEX idx_notif_package ON $TABLE_NOTIFICATIONS($COL_PACKAGE_NAME)")
        db.execSQL("CREATE INDEX idx_notif_starred ON $TABLE_NOTIFICATIONS($COL_IS_STARRED)")
        db.execSQL("CREATE INDEX idx_notif_hash_time ON $TABLE_NOTIFICATIONS($COL_CONTENT_HASH, $COL_CAPTURED_AT DESC)")
        db.execSQL("CREATE INDEX idx_notif_key ON $TABLE_NOTIFICATIONS($COL_NOTIFICATION_KEY)")
        db.execSQL("CREATE INDEX idx_notif_deleted ON $TABLE_NOTIFICATIONS($COL_IS_DELETED_NOTICE)")
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS $TABLE_DELETED_CALL_KEYS (
                $COL_NOTIFICATION_KEY TEXT PRIMARY KEY
            )
            """.trimIndent()
        )
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        if (oldVersion < 2) {
            db.execSQL(
                """
                CREATE TABLE IF NOT EXISTS $TABLE_DELETED_CALL_KEYS (
                    $COL_NOTIFICATION_KEY TEXT PRIMARY KEY
                )
                """.trimIndent()
            )
        }
        if (oldVersion < 3) {
            val dialerPkg = CallLogSyncHelper.resolveDefaultDialerPackage(appContext)
            val dialerLabel = CallLogSyncHelper.resolveAppLabel(appContext, dialerPkg)
            db.execSQL(
                """
                UPDATE $TABLE_NOTIFICATIONS
                SET $COL_PACKAGE_NAME = ?, $COL_APP_NAME = ?
                WHERE $COL_PACKAGE_NAME IN ('com.samsung.android.incallui', 'com.android.incallui', 'com.android.server.telecom')
                """.trimIndent(),
                arrayOf(dialerPkg, dialerLabel)
            )
        }
        if (oldVersion < 4) {
            db.execSQL("ALTER TABLE $TABLE_NOTIFICATIONS ADD COLUMN $COL_IS_DELETED_NOTICE INTEGER NOT NULL DEFAULT 0")
            db.execSQL("ALTER TABLE $TABLE_NOTIFICATIONS ADD COLUMN $COL_DELETED_ORIGINAL_TEXT TEXT")
            db.execSQL("CREATE INDEX IF NOT EXISTS idx_notif_deleted ON $TABLE_NOTIFICATIONS($COL_IS_DELETED_NOTICE)")
        }
    }

    @Synchronized
    fun insertNotificationIfNotDuplicate(
        notificationKey: String?,
        packageName: String,
        appName: String,
        title: String?,
        text: String?,
        bigText: String?,
        subText: String?,
        summaryText: String?,
        conversationTitle: String?,
        category: String?,
        channelId: String?,
        postedAt: Long,
        capturedAt: Long,
        isOngoing: Boolean,
        isGroupSummary: Boolean,
        contentHash: String,
        dedupWindowMs: Long,
    ): Map<String, Any?>? {
        val db = writableDatabase

        if (dedupWindowMs > 0) {
            val cutoff = capturedAt - dedupWindowMs
            db.rawQuery(
                """
                SELECT $COL_ID FROM $TABLE_NOTIFICATIONS
                WHERE $COL_CONTENT_HASH = ? AND $COL_CAPTURED_AT >= ? AND $COL_REMOVED_AT IS NULL
                LIMIT 1
                """.trimIndent(),
                arrayOf(contentHash, cutoff.toString())
            ).use { cursor ->
                if (cursor.moveToFirst()) {
                    return null
                }
            }
        }

        if (!notificationKey.isNullOrEmpty()) {
            db.rawQuery(
                """
                SELECT $COL_CONTENT_HASH, $COL_REMOVED_AT, $COL_POSTED_AT FROM $TABLE_NOTIFICATIONS
                WHERE $COL_NOTIFICATION_KEY = ?
                ORDER BY $COL_CAPTURED_AT DESC
                LIMIT 1
                """.trimIndent(),
                arrayOf(notificationKey)
            ).use { cursor ->
                if (cursor.moveToFirst()) {
                    val lastHash = cursor.getString(0)
                    val removedAtNull = cursor.isNull(1)
                    val lastPostedAt = cursor.getLong(2)
                    if (lastHash == contentHash && removedAtNull && postedAt <= lastPostedAt + 1000L) {
                        return null
                    }
                }
            }
        }

        val (isDeletedNotice, deletedOriginalText) = detectDeletedMessage(
            db = db,
            notificationKey = notificationKey,
            packageName = packageName,
            title = title,
            text = text,
            bigText = bigText,
            capturedAt = capturedAt,
        )

        val values = ContentValues().apply {
            put(COL_NOTIFICATION_KEY, notificationKey)
            put(COL_PACKAGE_NAME, packageName)
            put(COL_APP_NAME, appName)
            put(COL_TITLE, title)
            put(COL_TEXT, text)
            put(COL_BIG_TEXT, bigText)
            put(COL_SUB_TEXT, subText)
            put(COL_SUMMARY_TEXT, summaryText)
            put(COL_CONVERSATION_TITLE, conversationTitle)
            put(COL_CATEGORY, category)
            put(COL_CHANNEL_ID, channelId)
            put(COL_POSTED_AT, postedAt)
            put(COL_CAPTURED_AT, capturedAt)
            putNull(COL_REMOVED_AT)
            put(COL_IS_ONGOING, if (isOngoing) 1 else 0)
            put(COL_IS_GROUP_SUMMARY, if (isGroupSummary) 1 else 0)
            put(COL_IS_STARRED, 0)
            put(COL_CONTENT_HASH, contentHash)
            put(COL_IS_DELETED_NOTICE, if (isDeletedNotice) 1 else 0)
            if (deletedOriginalText != null) {
                put(COL_DELETED_ORIGINAL_TEXT, deletedOriginalText)
            } else {
                putNull(COL_DELETED_ORIGINAL_TEXT)
            }
        }

        val rowId = db.insert(TABLE_NOTIFICATIONS, null, values)
        if (rowId <= 0L) return null

        return mapOf(
            "id" to rowId,
            "notificationKey" to notificationKey,
            "packageName" to packageName,
            "appName" to appName,
            "title" to title,
            "text" to text,
            "bigText" to bigText,
            "subText" to subText,
            "summaryText" to summaryText,
            "conversationTitle" to conversationTitle,
            "category" to category,
            "channelId" to channelId,
            "postedAt" to postedAt,
            "capturedAt" to capturedAt,
            "removedAt" to null,
            "isOngoing" to isOngoing,
            "isGroupSummary" to isGroupSummary,
            "isStarred" to false,
            "isDeletedNotice" to isDeletedNotice,
            "deletedOriginalText" to deletedOriginalText,
        )
    }

    private fun detectDeletedMessage(
        db: SQLiteDatabase,
        notificationKey: String?,
        packageName: String,
        title: String?,
        text: String?,
        bigText: String?,
        capturedAt: Long,
    ): Pair<Boolean, String?> {
        val newBody = bigText?.trim()?.takeIf { it.isNotEmpty() }
            ?: text?.trim()?.takeIf { it.isNotEmpty() }
            ?: return false to null

        val explicitDelete = isExplicitDeletedPhrase(newBody) ||
            (title != null && isExplicitDeletedPhrase(title))
        val newLines = newBody.lines().map { it.trim() }.filter { it.isNotEmpty() }

        if (explicitDelete) {
            val cutoff = capturedAt - (24L * 60L * 60L * 1000L)
            val querySql: String
            val queryArgs: Array<String>
            if (!notificationKey.isNullOrEmpty() && !title.isNullOrBlank()) {
                querySql = """
                    SELECT $COL_TEXT, $COL_BIG_TEXT FROM $TABLE_NOTIFICATIONS
                    WHERE $COL_PACKAGE_NAME = ?
                      AND ($COL_NOTIFICATION_KEY = ? OR $COL_TITLE = ?)
                      AND $COL_IS_DELETED_NOTICE = 0
                      AND $COL_CAPTURED_AT >= ?
                    ORDER BY $COL_CAPTURED_AT DESC, $COL_ID DESC
                    LIMIT 5
                """.trimIndent()
                queryArgs = arrayOf(packageName, notificationKey, title, cutoff.toString())
            } else if (!notificationKey.isNullOrEmpty()) {
                querySql = """
                    SELECT $COL_TEXT, $COL_BIG_TEXT FROM $TABLE_NOTIFICATIONS
                    WHERE $COL_PACKAGE_NAME = ?
                      AND $COL_NOTIFICATION_KEY = ?
                      AND $COL_IS_DELETED_NOTICE = 0
                      AND $COL_CAPTURED_AT >= ?
                    ORDER BY $COL_CAPTURED_AT DESC, $COL_ID DESC
                    LIMIT 5
                """.trimIndent()
                queryArgs = arrayOf(packageName, notificationKey, cutoff.toString())
            } else if (!title.isNullOrBlank()) {
                querySql = """
                    SELECT $COL_TEXT, $COL_BIG_TEXT FROM $TABLE_NOTIFICATIONS
                    WHERE $COL_PACKAGE_NAME = ?
                      AND $COL_TITLE = ?
                      AND $COL_IS_DELETED_NOTICE = 0
                      AND $COL_CAPTURED_AT >= ?
                    ORDER BY $COL_CAPTURED_AT DESC, $COL_ID DESC
                    LIMIT 5
                """.trimIndent()
                queryArgs = arrayOf(packageName, title, cutoff.toString())
            } else {
                return true to null
            }

            db.rawQuery(querySql, queryArgs).use { cursor ->
                while (cursor.moveToNext()) {
                    val prevText = cursor.getStringOrNull(0)
                    val prevBig = cursor.getStringOrNull(1)
                    val prevBody = prevBig?.trim()?.takeIf { it.isNotEmpty() }
                        ?: prevText?.trim()?.takeIf { it.isNotEmpty() }
                        ?: continue
                    if (isExplicitDeletedPhrase(prevBody)) continue

                    val prevLines = prevBody.lines().map { it.trim() }.filter { it.isNotEmpty() }
                    val diffLines = prevLines.filter { line ->
                        !newLines.contains(line) && !isExplicitDeletedPhrase(line)
                    }
                    val recovered = if (diffLines.isNotEmpty()) {
                        diffLines.joinToString("\n")
                    } else {
                        prevBody
                    }
                    return true to recovered
                }
            }
            return true to null
        }

        // Silent unsent detection (e.g. Telegram removing a line from active unread notification)
        if (!notificationKey.isNullOrEmpty() && newLines.isNotEmpty()) {
            val cutoff = capturedAt - (12L * 60L * 60L * 1000L)
            db.rawQuery(
                """
                SELECT $COL_TEXT, $COL_BIG_TEXT FROM $TABLE_NOTIFICATIONS
                WHERE $COL_NOTIFICATION_KEY = ?
                  AND $COL_REMOVED_AT IS NULL
                  AND $COL_IS_DELETED_NOTICE = 0
                  AND $COL_CAPTURED_AT >= ?
                ORDER BY $COL_CAPTURED_AT DESC, $COL_ID DESC
                LIMIT 1
                """.trimIndent(),
                arrayOf(notificationKey, cutoff.toString())
            ).use { cursor ->
                if (cursor.moveToFirst()) {
                    val prevBody = cursor.getStringOrNull(1)?.trim()?.takeIf { it.isNotEmpty() }
                        ?: cursor.getStringOrNull(0)?.trim()?.takeIf { it.isNotEmpty() }
                    if (prevBody != null) {
                        val prevLines = prevBody.lines().map { it.trim() }.filter { it.isNotEmpty() }
                        if (prevLines.size > newLines.size && newLines.all { prevLines.contains(it) }) {
                            val removed = prevLines.filterNot { newLines.contains(it) }
                            if (removed.isNotEmpty()) {
                                return true to removed.joinToString("\n")
                            }
                        }
                    }
                }
            }
        }

        return false to null
    }

    private fun isExplicitDeletedPhrase(value: String): Boolean {
        val lower = value.lowercase()
        return lower.contains("this message was deleted") ||
            lower.contains("you deleted this message") ||
            lower.contains("this message has been deleted") ||
            lower.contains("message was deleted") ||
            lower.contains("message has been deleted") ||
            lower.contains("deleted this message") ||
            lower.contains("unsent a message") ||
            lower.contains("deleted a message")
    }

    @Synchronized
    fun upsertCallLogEntry(
        callLogKey: String,
        legacyKey: String,
        packageName: String,
        appName: String,
        title: String,
        text: String,
        subText: String?,
        channelId: String,
        postedAt: Long,
        removedAt: Long?,
        contentHash: String,
    ): Pair<Map<String, Any?>?, Boolean> {
        val db = writableDatabase

        val isDeleted = db.rawQuery(
            "SELECT 1 FROM $TABLE_DELETED_CALL_KEYS WHERE $COL_NOTIFICATION_KEY IN (?, ?) LIMIT 1",
            arrayOf(callLogKey, legacyKey)
        ).use { it.moveToFirst() }
        if (isDeleted) return null to false

        var existingId: Long? = null
        var existingHash: String? = null
        var existingStarred = false
        var matchedKey = callLogKey
        db.rawQuery(
            """
            SELECT $COL_ID, $COL_CONTENT_HASH, $COL_IS_STARRED, $COL_NOTIFICATION_KEY
            FROM $TABLE_NOTIFICATIONS
            WHERE $COL_NOTIFICATION_KEY = ? OR ($COL_NOTIFICATION_KEY = ? AND $COL_POSTED_AT = ?)
            LIMIT 1
            """.trimIndent(),
            arrayOf(callLogKey, legacyKey, postedAt.toString())
        ).use { cursor ->
            if (cursor.moveToFirst()) {
                existingId = cursor.getLong(0)
                existingHash = cursor.getString(1)
                existingStarred = cursor.getInt(2) == 1
                matchedKey = cursor.getString(3)
            }
        }

        if (existingId != null) {
            if (existingHash == contentHash && matchedKey == callLogKey) {
                return null to false
            }
            val updateValues = ContentValues().apply {
                put(COL_NOTIFICATION_KEY, callLogKey)
                put(COL_PACKAGE_NAME, packageName)
                put(COL_APP_NAME, appName)
                put(COL_TITLE, title)
                put(COL_TEXT, text)
                if (subText != null) put(COL_SUB_TEXT, subText) else putNull(COL_SUB_TEXT)
                put(COL_CHANNEL_ID, channelId)
                if (removedAt != null) put(COL_REMOVED_AT, removedAt) else putNull(COL_REMOVED_AT)
                put(COL_CONTENT_HASH, contentHash)
            }
            db.update(
                TABLE_NOTIFICATIONS,
                updateValues,
                "$COL_ID = ?",
                arrayOf(existingId.toString())
            )
            if (existingHash == contentHash) {
                return null to false
            }
            return mapOf(
                "id" to existingId,
                "notificationKey" to callLogKey,
                "packageName" to packageName,
                "appName" to appName,
                "title" to title,
                "text" to text,
                "bigText" to null,
                "subText" to subText,
                "summaryText" to null,
                "conversationTitle" to null,
                "category" to "call",
                "channelId" to channelId,
                "postedAt" to postedAt,
                "capturedAt" to postedAt,
                "removedAt" to removedAt,
                "isOngoing" to false,
                "isGroupSummary" to false,
                "isStarred" to existingStarred,
                "isDeletedNotice" to false,
                "deletedOriginalText" to null,
            ) to true
        }

        val values = ContentValues().apply {
            put(COL_NOTIFICATION_KEY, callLogKey)
            put(COL_PACKAGE_NAME, packageName)
            put(COL_APP_NAME, appName)
            put(COL_TITLE, title)
            put(COL_TEXT, text)
            putNull(COL_BIG_TEXT)
            if (subText != null) put(COL_SUB_TEXT, subText) else putNull(COL_SUB_TEXT)
            putNull(COL_SUMMARY_TEXT)
            putNull(COL_CONVERSATION_TITLE)
            put(COL_CATEGORY, "call")
            put(COL_CHANNEL_ID, channelId)
            put(COL_POSTED_AT, postedAt)
            put(COL_CAPTURED_AT, postedAt)
            if (removedAt != null) put(COL_REMOVED_AT, removedAt) else putNull(COL_REMOVED_AT)
            put(COL_IS_ONGOING, 0)
            put(COL_IS_GROUP_SUMMARY, 0)
            put(COL_IS_STARRED, 0)
            put(COL_CONTENT_HASH, contentHash)
            put(COL_IS_DELETED_NOTICE, 0)
            putNull(COL_DELETED_ORIGINAL_TEXT)
        }

        val rowId = db.insert(TABLE_NOTIFICATIONS, null, values)
        if (rowId <= 0L) return null to false

        return mapOf(
            "id" to rowId,
            "notificationKey" to callLogKey,
            "packageName" to packageName,
            "appName" to appName,
            "title" to title,
            "text" to text,
            "bigText" to null,
            "subText" to subText,
            "summaryText" to null,
            "conversationTitle" to null,
            "category" to "call",
            "channelId" to channelId,
            "postedAt" to postedAt,
            "capturedAt" to postedAt,
            "removedAt" to removedAt,
            "isOngoing" to false,
            "isGroupSummary" to false,
            "isStarred" to false,
            "isDeletedNotice" to false,
            "deletedOriginalText" to null,
        ) to false
    }

    @Synchronized
    fun markNotificationRemoved(notificationKey: String, removedAt: Long) {
        val db = writableDatabase
        db.execSQL(
            """
            UPDATE $TABLE_NOTIFICATIONS
            SET $COL_REMOVED_AT = ?
            WHERE $COL_ID = (
                SELECT $COL_ID FROM $TABLE_NOTIFICATIONS
                WHERE $COL_NOTIFICATION_KEY = ? AND $COL_REMOVED_AT IS NULL
                ORDER BY $COL_CAPTURED_AT DESC
                LIMIT 1
            )
            """.trimIndent(),
            arrayOf<Any>(removedAt, notificationKey)
        )
    }

    fun queryNotifications(
        limit: Int,
        offset: Int,
        search: String?,
        packageName: String?,
        filterMode: String?,
        starredOnly: Boolean,
        includeOngoing: Boolean,
        excludedPackages: Set<String>,
        includeMuted: Boolean,
        fromMs: Long?,
        toMs: Long?,
    ): List<Map<String, Any?>> {
        val whereClauses = mutableListOf<String>()
        val args = mutableListOf<String>()

        if (!includeMuted && excludedPackages.isNotEmpty()) {
            val placeholders = excludedPackages.joinToString(",") { "?" }
            whereClauses.add("$COL_PACKAGE_NAME NOT IN ($placeholders)")
            args.addAll(excludedPackages)
        }
        if (!search.isNullOrBlank()) {
            val like = "%${search.trim()}%"
            whereClauses.add(
                "($COL_TITLE LIKE ? OR $COL_TEXT LIKE ? OR $COL_BIG_TEXT LIKE ? OR $COL_APP_NAME LIKE ? OR $COL_PACKAGE_NAME LIKE ? OR $COL_CONVERSATION_TITLE LIKE ?)"
            )
            repeat(6) { args.add(like) }
        }
        if (!packageName.isNullOrBlank()) {
            whereClauses.add("$COL_PACKAGE_NAME = ?")
            args.add(packageName)
        } else {
            when (filterMode) {
                "system_ui" -> {
                    whereClauses.add("$COL_PACKAGE_NAME IN ('com.android.systemui', 'android')")
                }
                "calls" -> {
                    whereClauses.add(callMatchSql())
                }
                "deleted" -> {
                    whereClauses.add("$COL_IS_DELETED_NOTICE = 1")
                }
            }
        }
        if (starredOnly) {
            whereClauses.add("$COL_IS_STARRED = 1")
        }
        if (!includeOngoing) {
            whereClauses.add("$COL_IS_ONGOING = 0")
        }
        if (fromMs != null) {
            whereClauses.add("$COL_CAPTURED_AT >= ?")
            args.add(fromMs.toString())
        }
        if (toMs != null) {
            whereClauses.add("$COL_CAPTURED_AT <= ?")
            args.add(toMs.toString())
        }

        val whereSql = if (whereClauses.isEmpty()) "" else "WHERE ${whereClauses.joinToString(" AND ")}"
        val sql = """
            SELECT $COL_ID, $COL_NOTIFICATION_KEY, $COL_PACKAGE_NAME, $COL_APP_NAME,
                   $COL_TITLE, $COL_TEXT, $COL_BIG_TEXT, $COL_SUB_TEXT, $COL_SUMMARY_TEXT,
                   $COL_CONVERSATION_TITLE, $COL_CATEGORY, $COL_CHANNEL_ID,
                   $COL_POSTED_AT, $COL_CAPTURED_AT, $COL_REMOVED_AT,
                   $COL_IS_ONGOING, $COL_IS_GROUP_SUMMARY, $COL_IS_STARRED,
                   $COL_IS_DELETED_NOTICE, $COL_DELETED_ORIGINAL_TEXT
            FROM $TABLE_NOTIFICATIONS
            $whereSql
            ORDER BY $COL_CAPTURED_AT DESC, $COL_ID DESC
            LIMIT ? OFFSET ?
        """.trimIndent()
        args.add(limit.coerceIn(1, 500).toString())
        args.add(offset.coerceAtLeast(0).toString())

        val results = mutableListOf<Map<String, Any?>>()
        readableDatabase.rawQuery(sql, args.toTypedArray()).use { cursor ->
            while (cursor.moveToNext()) {
                results.add(cursorToMap(cursor))
            }
        }
        return results
    }

    fun queryPersonCallHistory(
        personName: String?,
        phoneNumber: String?,
        excludedPackages: Set<String>,
        limit: Int = 200,
    ): List<Map<String, Any?>> {
        val whereClauses = mutableListOf<String>()
        val args = mutableListOf<String>()

        whereClauses.add(callMatchSql())
        if (excludedPackages.isNotEmpty()) {
            val placeholders = excludedPackages.joinToString(",") { "?" }
            whereClauses.add("$COL_PACKAGE_NAME NOT IN ($placeholders)")
            args.addAll(excludedPackages)
        }

        val personFilters = mutableListOf<String>()
        val cleanName = personName?.trim()?.takeIf { it.isNotEmpty() }
        if (cleanName != null) {
            personFilters.add("LOWER(COALESCE($COL_TITLE, '')) = LOWER(?)")
            args.add(cleanName)
            personFilters.add("LOWER(COALESCE($COL_SUB_TEXT, '')) = LOWER(?)")
            args.add(cleanName)
        }
        val rawDigits = phoneNumber?.filter { it.isDigit() }
            ?: cleanName?.filter { it.isDigit() }
        if (!rawDigits.isNullOrEmpty() && rawDigits.length >= 7) {
            val suffix = if (rawDigits.length > 10) rawDigits.takeLast(10) else rawDigits
            val cleanTitleDigits = "REPLACE(REPLACE(REPLACE(REPLACE(COALESCE($COL_TITLE, ''), ' ', ''), '-', ''), '+', ''), '(', '')"
            val cleanSubDigits = "REPLACE(REPLACE(REPLACE(REPLACE(COALESCE($COL_SUB_TEXT, ''), ' ', ''), '-', ''), '+', ''), '(', '')"
            personFilters.add("$cleanTitleDigits LIKE ?")
            args.add("%$suffix")
            personFilters.add("$cleanSubDigits LIKE ?")
            args.add("%$suffix")
        }

        if (personFilters.isEmpty()) return emptyList()
        whereClauses.add("(${personFilters.joinToString(" OR ")})")

        val sql = """
            SELECT $COL_ID, $COL_NOTIFICATION_KEY, $COL_PACKAGE_NAME, $COL_APP_NAME,
                   $COL_TITLE, $COL_TEXT, $COL_BIG_TEXT, $COL_SUB_TEXT, $COL_SUMMARY_TEXT,
                   $COL_CONVERSATION_TITLE, $COL_CATEGORY, $COL_CHANNEL_ID,
                   $COL_POSTED_AT, $COL_CAPTURED_AT, $COL_REMOVED_AT,
                   $COL_IS_ONGOING, $COL_IS_GROUP_SUMMARY, $COL_IS_STARRED,
                   $COL_IS_DELETED_NOTICE, $COL_DELETED_ORIGINAL_TEXT
            FROM $TABLE_NOTIFICATIONS
            WHERE ${whereClauses.joinToString(" AND ")}
            ORDER BY $COL_CAPTURED_AT DESC, $COL_ID DESC
            LIMIT ?
        """.trimIndent()
        args.add(limit.coerceIn(1, 500).toString())

        val results = mutableListOf<Map<String, Any?>>()
        readableDatabase.rawQuery(sql, args.toTypedArray()).use { cursor ->
            while (cursor.moveToNext()) {
                results.add(cursorToMap(cursor))
            }
        }
        return results
    }

    private fun callMatchSql(): String {
        val combined = "LOWER(COALESCE($COL_TITLE, '') || ' ' || COALESCE($COL_TEXT, ''))"
        return "($COL_CATEGORY = 'call' OR LOWER($COL_PACKAGE_NAME) LIKE '%dialer%' OR LOWER($COL_PACKAGE_NAME) LIKE '%incallui%' OR LOWER($COL_PACKAGE_NAME) LIKE '%telecom%' OR LOWER($COL_PACKAGE_NAME) LIKE '%phone%' OR $combined LIKE '%missed call%' OR $combined LIKE '%missed voice call%' OR $combined LIKE '%missed video call%' OR $combined LIKE '%missed audio call%' OR $combined LIKE '%missed group call%' OR $combined LIKE '%missed a call%' OR $combined LIKE '%incoming call%' OR $combined LIKE '%incoming voice call%' OR $combined LIKE '%incoming video call%' OR $combined LIKE '%voice call%' OR $combined LIKE '%video call%' OR $combined LIKE '%call declined%' OR $combined LIKE '%declined call%')"
    }

    fun getAppSummaries(
        includeOngoing: Boolean,
        excludedPackages: Set<String> = emptySet(),
        onlyPackages: Set<String>? = null,
    ): List<Map<String, Any?>> {
        val clauses = mutableListOf<String>()
        val args = mutableListOf<String>()
        if (!includeOngoing) {
            clauses.add("$COL_IS_ONGOING = 0")
        }
        if (onlyPackages != null) {
            if (onlyPackages.isEmpty()) return emptyList()
            val placeholders = onlyPackages.joinToString(",") { "?" }
            clauses.add("$COL_PACKAGE_NAME IN ($placeholders)")
            args.addAll(onlyPackages)
        } else if (excludedPackages.isNotEmpty()) {
            val placeholders = excludedPackages.joinToString(",") { "?" }
            clauses.add("$COL_PACKAGE_NAME NOT IN ($placeholders)")
            args.addAll(excludedPackages)
        }
        val whereSql = if (clauses.isEmpty()) "" else "WHERE ${clauses.joinToString(" AND ")}"
        val sql = """
            SELECT $COL_PACKAGE_NAME,
                   MAX($COL_APP_NAME) AS app_name,
                   COUNT(*) AS total_count,
                   MAX($COL_CAPTURED_AT) AS latest_at,
                   SUM($COL_IS_STARRED) AS starred_count
            FROM $TABLE_NOTIFICATIONS
            $whereSql
            GROUP BY $COL_PACKAGE_NAME
            ORDER BY latest_at DESC
        """.trimIndent()
        val results = mutableListOf<Map<String, Any?>>()
        readableDatabase.rawQuery(sql, args.toTypedArray()).use { cursor ->
            while (cursor.moveToNext()) {
                results.add(
                    mapOf(
                        "packageName" to cursor.getString(0),
                        "appName" to cursor.getString(1),
                        "totalCount" to cursor.getLong(2),
                        "latestAt" to cursor.getLong(3),
                        "starredCount" to cursor.getLong(4),
                    )
                )
            }
        }
        return results
    }

    fun getStats(excludedPackages: Set<String> = emptySet()): Map<String, Any?> {
        val db = readableDatabase
        val startOfToday = Calendar.getInstance().apply {
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }.timeInMillis

        val exclSql = if (excludedPackages.isEmpty()) "" else {
            "WHERE $COL_PACKAGE_NAME NOT IN (${excludedPackages.joinToString(",") { "?" }})"
        }
        val exclArgs = excludedPackages.toTypedArray()

        var totalCount = 0L
        var starredCount = 0L
        var todayCount = 0L
        var appCount = 0L
        var oldestAt: Long? = null
        var newestAt: Long? = null

        db.rawQuery(
            """
            SELECT COUNT(*),
                   COALESCE(SUM($COL_IS_STARRED), 0),
                   COUNT(DISTINCT $COL_PACKAGE_NAME),
                   MIN($COL_CAPTURED_AT),
                   MAX($COL_CAPTURED_AT)
            FROM $TABLE_NOTIFICATIONS
            $exclSql
            """.trimIndent(),
            exclArgs
        ).use { cursor ->
            if (cursor.moveToFirst()) {
                totalCount = cursor.getLong(0)
                starredCount = cursor.getLong(1)
                appCount = cursor.getLong(2)
                if (!cursor.isNull(3)) oldestAt = cursor.getLong(3)
                if (!cursor.isNull(4)) newestAt = cursor.getLong(4)
            }
        }

        val todaySql = if (excludedPackages.isEmpty()) {
            "SELECT COUNT(*) FROM $TABLE_NOTIFICATIONS WHERE $COL_CAPTURED_AT >= ?"
        } else {
            "SELECT COUNT(*) FROM $TABLE_NOTIFICATIONS WHERE $COL_CAPTURED_AT >= ? AND $COL_PACKAGE_NAME NOT IN (${excludedPackages.joinToString(",") { "?" }})"
        }
        val todayArgs = arrayOf(startOfToday.toString(), *exclArgs)
        db.rawQuery(todaySql, todayArgs).use { cursor ->
            if (cursor.moveToFirst()) {
                todayCount = cursor.getLong(0)
            }
        }

        val dbFile = appContext.getDatabasePath(DATABASE_NAME)
        val walFile = File(dbFile.path + "-wal")
        val dbSizeBytes = (if (dbFile.exists()) dbFile.length() else 0L) +
            (if (walFile.exists()) walFile.length() else 0L)

        return mapOf(
            "totalCount" to totalCount,
            "starredCount" to starredCount,
            "todayCount" to todayCount,
            "appCount" to appCount,
            "oldestAt" to oldestAt,
            "newestAt" to newestAt,
            "dbSizeBytes" to dbSizeBytes,
        )
    }

    @Synchronized
    fun setStarred(id: Long, starred: Boolean): Boolean {
        val values = ContentValues().apply {
            put(COL_IS_STARRED, if (starred) 1 else 0)
        }
        return writableDatabase.update(
            TABLE_NOTIFICATIONS,
            values,
            "$COL_ID = ?",
            arrayOf(id.toString())
        ) > 0
    }

    @Synchronized
    fun deleteById(id: Long): Boolean {
        val db = writableDatabase
        db.rawQuery(
            "SELECT $COL_NOTIFICATION_KEY FROM $TABLE_NOTIFICATIONS WHERE $COL_ID = ? LIMIT 1",
            arrayOf(id.toString())
        ).use { cursor ->
            if (cursor.moveToFirst() && !cursor.isNull(0)) {
                val key = cursor.getString(0)
                if (key.startsWith("call_log_")) {
                    db.execSQL(
                        "INSERT OR IGNORE INTO $TABLE_DELETED_CALL_KEYS($COL_NOTIFICATION_KEY) VALUES (?)",
                        arrayOf(key)
                    )
                }
            }
        }
        return db.delete(
            TABLE_NOTIFICATIONS,
            "$COL_ID = ?",
            arrayOf(id.toString())
        ) > 0
    }

    @Synchronized
    fun deleteByIds(ids: List<Long>): Int {
        if (ids.isEmpty()) return 0
        val db = writableDatabase
        var deleted = 0
        db.beginTransaction()
        try {
            for (chunk in ids.chunked(200)) {
                val placeholders = chunk.joinToString(",") { "?" }
                val args = chunk.map { it.toString() }.toTypedArray()
                db.rawQuery(
                    "SELECT $COL_NOTIFICATION_KEY FROM $TABLE_NOTIFICATIONS WHERE $COL_ID IN ($placeholders) AND $COL_NOTIFICATION_KEY LIKE 'call_log_%'",
                    args
                ).use { cursor ->
                    while (cursor.moveToNext()) {
                        if (!cursor.isNull(0)) {
                            db.execSQL(
                                "INSERT OR IGNORE INTO $TABLE_DELETED_CALL_KEYS($COL_NOTIFICATION_KEY) VALUES (?)",
                                arrayOf(cursor.getString(0))
                            )
                        }
                    }
                }
                deleted += db.delete(
                    TABLE_NOTIFICATIONS,
                    "$COL_ID IN ($placeholders)",
                    args
                )
            }
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
        return deleted
    }

    @Synchronized
    fun deleteOlderThan(cutoffMs: Long): Int {
        val db = writableDatabase
        db.execSQL(
            """
            INSERT OR IGNORE INTO $TABLE_DELETED_CALL_KEYS($COL_NOTIFICATION_KEY)
            SELECT $COL_NOTIFICATION_KEY FROM $TABLE_NOTIFICATIONS
            WHERE $COL_CAPTURED_AT < ? AND $COL_IS_STARRED = 0 AND $COL_NOTIFICATION_KEY LIKE 'call_log_%'
            """.trimIndent(),
            arrayOf(cutoffMs.toString())
        )
        return db.delete(
            TABLE_NOTIFICATIONS,
            "$COL_CAPTURED_AT < ? AND $COL_IS_STARRED = 0",
            arrayOf(cutoffMs.toString())
        )
    }

    @Synchronized
    fun clearAll(keepStarred: Boolean): Int {
        val db = writableDatabase
        val where = if (keepStarred) "$COL_IS_STARRED = 0" else null
        val keyFilter = if (keepStarred) {
            "$COL_IS_STARRED = 0 AND $COL_NOTIFICATION_KEY LIKE 'call_log_%'"
        } else {
            "$COL_NOTIFICATION_KEY LIKE 'call_log_%'"
        }
        db.execSQL(
            """
            INSERT OR IGNORE INTO $TABLE_DELETED_CALL_KEYS($COL_NOTIFICATION_KEY)
            SELECT $COL_NOTIFICATION_KEY FROM $TABLE_NOTIFICATIONS
            WHERE $keyFilter
            """.trimIndent()
        )
        return db.delete(TABLE_NOTIFICATIONS, where, null)
    }

    fun exportToJsonFile(targetFile: File): Int {
        var count = 0
        FileOutputStream(targetFile).use { fos ->
            OutputStreamWriter(fos, Charsets.UTF_8).use { osw ->
                JsonWriter(osw).use { writer ->
                    writer.setIndent("  ")
                    writer.beginArray()
                    val sql = """
                        SELECT $COL_ID, $COL_NOTIFICATION_KEY, $COL_PACKAGE_NAME, $COL_APP_NAME,
                               $COL_TITLE, $COL_TEXT, $COL_BIG_TEXT, $COL_SUB_TEXT, $COL_SUMMARY_TEXT,
                               $COL_CONVERSATION_TITLE, $COL_CATEGORY, $COL_CHANNEL_ID,
                               $COL_POSTED_AT, $COL_CAPTURED_AT, $COL_REMOVED_AT,
                               $COL_IS_ONGOING, $COL_IS_GROUP_SUMMARY, $COL_IS_STARRED,
                               $COL_IS_DELETED_NOTICE, $COL_DELETED_ORIGINAL_TEXT
                        FROM $TABLE_NOTIFICATIONS
                        ORDER BY $COL_CAPTURED_AT DESC, $COL_ID DESC
                    """.trimIndent()
                    readableDatabase.rawQuery(sql, null).use { cursor ->
                        while (cursor.moveToNext()) {
                            writer.beginObject()
                            writer.name("id").value(cursor.getLong(0))
                            writeNullableString(writer, "notificationKey", cursor, 1)
                            writer.name("packageName").value(cursor.getString(2))
                            writer.name("appName").value(cursor.getString(3))
                            writeNullableString(writer, "title", cursor, 4)
                            writeNullableString(writer, "text", cursor, 5)
                            writeNullableString(writer, "bigText", cursor, 6)
                            writeNullableString(writer, "subText", cursor, 7)
                            writeNullableString(writer, "summaryText", cursor, 8)
                            writeNullableString(writer, "conversationTitle", cursor, 9)
                            writeNullableString(writer, "category", cursor, 10)
                            writeNullableString(writer, "channelId", cursor, 11)
                            writer.name("postedAt").value(cursor.getLong(12))
                            writer.name("capturedAt").value(cursor.getLong(13))
                            if (cursor.isNull(14)) {
                                writer.name("removedAt").nullValue()
                            } else {
                                writer.name("removedAt").value(cursor.getLong(14))
                            }
                            writer.name("isOngoing").value(cursor.getInt(15) == 1)
                            writer.name("isGroupSummary").value(cursor.getInt(16) == 1)
                            writer.name("isStarred").value(cursor.getInt(17) == 1)
                            writer.name("isDeletedNotice").value(cursor.getInt(18) == 1)
                            writeNullableString(writer, "deletedOriginalText", cursor, 19)
                            writer.endObject()
                            count++
                        }
                    }
                    writer.endArray()
                }
            }
        }
        return count
    }

    @Synchronized
    fun importFromJsonStream(inputStream: InputStream): Pair<Int, Int> {
        var imported = 0
        var skipped = 0
        val db = writableDatabase
        db.beginTransaction()
        try {
            InputStreamReader(inputStream, Charsets.UTF_8).use { isr ->
                JsonReader(isr).use { reader ->
                    reader.beginArray()
                    while (reader.hasNext()) {
                        var notificationKey: String? = null
                        var packageName = ""
                        var appName = ""
                        var title: String? = null
                        var text: String? = null
                        var bigText: String? = null
                        var subText: String? = null
                        var summaryText: String? = null
                        var conversationTitle: String? = null
                        var category: String? = null
                        var channelId: String? = null
                        var postedAt = 0L
                        var capturedAt = 0L
                        var removedAt: Long? = null
                        var isOngoing = false
                        var isGroupSummary = false
                        var isStarred = false
                        var isDeletedNotice = false
                        var deletedOriginalText: String? = null

                        reader.beginObject()
                        while (reader.hasNext()) {
                            val name = reader.nextName()
                            if (reader.peek() == JsonToken.NULL) {
                                reader.nextNull()
                                continue
                            }
                            when (name) {
                                "notificationKey" -> notificationKey = reader.nextString()
                                "packageName" -> packageName = reader.nextString()
                                "appName" -> appName = reader.nextString()
                                "title" -> title = reader.nextString()
                                "text" -> text = reader.nextString()
                                "bigText" -> bigText = reader.nextString()
                                "subText" -> subText = reader.nextString()
                                "summaryText" -> summaryText = reader.nextString()
                                "conversationTitle" -> conversationTitle = reader.nextString()
                                "category" -> category = reader.nextString()
                                "channelId" -> channelId = reader.nextString()
                                "postedAt" -> postedAt = reader.nextLong()
                                "capturedAt" -> capturedAt = reader.nextLong()
                                "removedAt" -> removedAt = reader.nextLong()
                                "isOngoing" -> isOngoing = reader.nextBoolean()
                                "isGroupSummary" -> isGroupSummary = reader.nextBoolean()
                                "isStarred" -> isStarred = reader.nextBoolean()
                                "isDeletedNotice" -> isDeletedNotice = reader.nextBoolean()
                                "deletedOriginalText" -> deletedOriginalText = reader.nextString()
                                else -> reader.skipValue()
                            }
                        }
                        reader.endObject()

                        if (packageName.isBlank() || capturedAt <= 0L) {
                            skipped++
                            continue
                        }
                        if (appName.isBlank()) appName = packageName
                        if (postedAt <= 0L) postedAt = capturedAt

                        val hashInput = "$packageName|${title.orEmpty()}|${text.orEmpty()}|${bigText.orEmpty()}"
                        val contentHash = MessageDigest.getInstance("SHA-256")
                            .digest(hashInput.toByteArray(Charsets.UTF_8))
                            .joinToString("") { "%02x".format(it) }

                        val exists = db.rawQuery(
                            """
                            SELECT $COL_ID FROM $TABLE_NOTIFICATIONS
                            WHERE $COL_PACKAGE_NAME = ? AND $COL_CAPTURED_AT = ? AND $COL_CONTENT_HASH = ?
                            LIMIT 1
                            """.trimIndent(),
                            arrayOf(packageName, capturedAt.toString(), contentHash)
                        ).use { cursor -> cursor.moveToFirst() }

                        if (exists) {
                            skipped++
                            continue
                        }

                        val values = ContentValues().apply {
                            put(COL_NOTIFICATION_KEY, notificationKey)
                            put(COL_PACKAGE_NAME, packageName)
                            put(COL_APP_NAME, appName)
                            put(COL_TITLE, title)
                            put(COL_TEXT, text)
                            put(COL_BIG_TEXT, bigText)
                            put(COL_SUB_TEXT, subText)
                            put(COL_SUMMARY_TEXT, summaryText)
                            put(COL_CONVERSATION_TITLE, conversationTitle)
                            put(COL_CATEGORY, category)
                            put(COL_CHANNEL_ID, channelId)
                            put(COL_POSTED_AT, postedAt)
                            put(COL_CAPTURED_AT, capturedAt)
                            if (removedAt != null) put(COL_REMOVED_AT, removedAt) else putNull(COL_REMOVED_AT)
                            put(COL_IS_ONGOING, if (isOngoing) 1 else 0)
                            put(COL_IS_GROUP_SUMMARY, if (isGroupSummary) 1 else 0)
                            put(COL_IS_STARRED, if (isStarred) 1 else 0)
                            put(COL_CONTENT_HASH, contentHash)
                            put(COL_IS_DELETED_NOTICE, if (isDeletedNotice) 1 else 0)
                            if (deletedOriginalText != null) {
                                put(COL_DELETED_ORIGINAL_TEXT, deletedOriginalText)
                            } else {
                                putNull(COL_DELETED_ORIGINAL_TEXT)
                            }
                        }
                        val rowId = db.insert(TABLE_NOTIFICATIONS, null, values)
                        if (rowId > 0L) imported++ else skipped++
                    }
                    reader.endArray()
                }
            }
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
        return imported to skipped
    }

    private fun writeNullableString(writer: JsonWriter, name: String, cursor: Cursor, index: Int) {
        if (cursor.isNull(index)) {
            writer.name(name).nullValue()
        } else {
            writer.name(name).value(cursor.getString(index))
        }
    }

    private fun cursorToMap(cursor: Cursor): Map<String, Any?> {
        return mapOf(
            "id" to cursor.getLong(0),
            "notificationKey" to cursor.getStringOrNull(1),
            "packageName" to cursor.getString(2),
            "appName" to cursor.getString(3),
            "title" to cursor.getStringOrNull(4),
            "text" to cursor.getStringOrNull(5),
            "bigText" to cursor.getStringOrNull(6),
            "subText" to cursor.getStringOrNull(7),
            "summaryText" to cursor.getStringOrNull(8),
            "conversationTitle" to cursor.getStringOrNull(9),
            "category" to cursor.getStringOrNull(10),
            "channelId" to cursor.getStringOrNull(11),
            "postedAt" to cursor.getLong(12),
            "capturedAt" to cursor.getLong(13),
            "removedAt" to if (cursor.isNull(14)) null else cursor.getLong(14),
            "isOngoing" to (cursor.getInt(15) == 1),
            "isGroupSummary" to (cursor.getInt(16) == 1),
            "isStarred" to (cursor.getInt(17) == 1),
            "isDeletedNotice" to (cursor.getInt(18) == 1),
            "deletedOriginalText" to cursor.getStringOrNull(19),
        )
    }

    private fun Cursor.getStringOrNull(index: Int): String? =
        if (isNull(index)) null else getString(index)

    companion object {
        private const val DATABASE_NAME = "notistar.db"
        private const val DATABASE_VERSION = 4
        private const val TABLE_NOTIFICATIONS = "notifications"
        private const val TABLE_DELETED_CALL_KEYS = "deleted_call_keys"

        private const val COL_ID = "id"
        private const val COL_NOTIFICATION_KEY = "notification_key"
        private const val COL_PACKAGE_NAME = "package_name"
        private const val COL_APP_NAME = "app_name"
        private const val COL_TITLE = "title"
        private const val COL_TEXT = "text"
        private const val COL_BIG_TEXT = "big_text"
        private const val COL_SUB_TEXT = "sub_text"
        private const val COL_SUMMARY_TEXT = "summary_text"
        private const val COL_CONVERSATION_TITLE = "conversation_title"
        private const val COL_CATEGORY = "category"
        private const val COL_CHANNEL_ID = "channel_id"
        private const val COL_POSTED_AT = "posted_at"
        private const val COL_CAPTURED_AT = "captured_at"
        private const val COL_REMOVED_AT = "removed_at"
        private const val COL_IS_ONGOING = "is_ongoing"
        private const val COL_IS_GROUP_SUMMARY = "is_group_summary"
        private const val COL_IS_STARRED = "is_starred"
        private const val COL_CONTENT_HASH = "content_hash"
        private const val COL_IS_DELETED_NOTICE = "is_deleted_notice"
        private const val COL_DELETED_ORIGINAL_TEXT = "deleted_original_text"

        @Volatile
        private var instance: NotificationDatabaseHelper? = null

        fun getInstance(context: Context): NotificationDatabaseHelper {
            return instance ?: synchronized(this) {
                instance ?: NotificationDatabaseHelper(context).also { instance = it }
            }
        }
    }
}
