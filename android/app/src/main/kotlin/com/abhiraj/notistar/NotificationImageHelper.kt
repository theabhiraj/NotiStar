package com.abhiraj.notistar

import android.app.Notification
import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.graphics.drawable.Icon
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Parcelable
import android.provider.MediaStore
import android.service.notification.StatusBarNotification
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.atomic.AtomicLong

object NotificationImageHelper {

    private const val DIR_NAME = "notif_images"
    private const val MAX_DIM_PX = 1080
    private val seq = AtomicLong(0L)

    data class ExtractedMedia(
        val bytes: ByteArray,
        val sha256: String,
    )

    fun extractNotificationImage(
        context: Context,
        sbn: StatusBarNotification,
        notification: Notification,
        extras: Bundle,
        title: String?,
        text: String?,
    ): ExtractedMedia? {
        // 1. Rich BigPicture notifications (Google Photos, shopping, news, WhatsApp expanded photos)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val picIcon = getParcelableCompat(extras, Notification.EXTRA_PICTURE_ICON, Icon::class.java)
            if (picIcon != null) {
                encodeIcon(context, picIcon)?.let { return it }
            }
        }

        @Suppress("DEPRECATION")
        val bigPicture = getParcelableCompat(extras, Notification.EXTRA_PICTURE, Bitmap::class.java)
        if (bigPicture != null && !bigPicture.isRecycled) {
            encodeBitmap(bigPicture)?.let { return it }
        }

        // 2. MessagingStyle media URI attachments (WhatsApp/Telegram/Messages auto-downloaded photos & stickers)
        extractMessagingMediaBytes(context, extras)?.let { return it }

        // 3. Expanded large icon (used by some rich notifications)
        val largeIconBig = getParcelableCompat(extras, Notification.EXTRA_LARGE_ICON_BIG, Icon::class.java)
            ?: getParcelableCompat(extras, Notification.EXTRA_LARGE_ICON_BIG, Bitmap::class.java)
        when (largeIconBig) {
            is Icon -> encodeIcon(context, largeIconBig)?.let { return it }
            is Bitmap -> if (!largeIconBig.isRecycled) encodeBitmap(largeIconBig)?.let { return it }
        }

        // 4. Media / sticker / Google Photos fallback to notification largeIcon when body describes media
        val pkg = sbn.packageName?.lowercase().orEmpty()
        val combined = "${title.orEmpty()} ${text.orEmpty()}".lowercase()
        val mediaHint = pkg == "com.google.android.apps.photos" ||
            combined.contains("sticker") ||
            combined.contains("gif") ||
            combined.contains("📷") ||
            combined.contains("🖼") ||
            combined.contains("sent a photo") ||
            combined.contains("sent an image") ||
            combined.contains("shared a photo")
        if (mediaHint && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val largeIcon = notification.getLargeIcon()
            if (largeIcon != null) {
                encodeIcon(context, largeIcon)?.let { return it }
            }
        }

        return null
    }

    fun persistImageBytes(context: Context, media: ExtractedMedia): String? {
        return try {
            val dir = File(context.applicationContext.filesDir, DIR_NAME)
            if (!dir.exists() && !dir.mkdirs()) return null
            val prefix = media.sha256.take(12)
            val file = File(dir, "img_${System.currentTimeMillis()}_${seq.incrementAndGet()}_$prefix.webp")
            FileOutputStream(file).use { out ->
                out.write(media.bytes)
            }
            file.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    fun saveImageToPublicPictures(context: Context, imagePath: String): String? {
        val srcFile = File(imagePath.trim())
        if (!srcFile.exists() || !srcFile.isFile) return null

        val bitmap = BitmapFactory.decodeFile(srcFile.absolutePath) ?: return null
        val pngBytes = try {
            val baos = ByteArrayOutputStream()
            if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, baos)) return null
            baos.toByteArray()
        } finally {
            if (!bitmap.isRecycled) {
                bitmap.recycle()
            }
        }
        if (pngBytes.isEmpty()) return null

        val stamp = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())
        val displayName = "NotiStar_${stamp}_${seq.incrementAndGet()}.png"

        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = context.contentResolver
            val values = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, displayName)
                put(MediaStore.Images.Media.MIME_TYPE, "image/png")
                put(
                    MediaStore.Images.Media.RELATIVE_PATH,
                    "${Environment.DIRECTORY_PICTURES}/NotiStar"
                )
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
            val collection = MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            val uri = resolver.insert(collection, values) ?: return null
            try {
                resolver.openOutputStream(uri)?.use { out ->
                    out.write(pngBytes)
                    out.flush()
                } ?: run {
                    resolver.delete(uri, null, null)
                    return null
                }
                val done = ContentValues().apply {
                    put(MediaStore.Images.Media.IS_PENDING, 0)
                }
                resolver.update(uri, done, null, null)
                "Pictures/NotiStar/$displayName"
            } catch (e: Exception) {
                try {
                    resolver.delete(uri, null, null)
                } catch (_: Exception) {
                }
                null
            }
        } else {
            @Suppress("DEPRECATION")
            val picturesRoot =
                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES)
            val destDir = File(picturesRoot, "NotiStar")
            if (!destDir.exists() && !destDir.mkdirs()) return null
            val destFile = File(destDir, displayName)
            FileOutputStream(destFile).use { out ->
                out.write(pngBytes)
                out.flush()
            }
            MediaScannerConnection.scanFile(
                context.applicationContext,
                arrayOf(destFile.absolutePath),
                arrayOf("image/png"),
                null
            )
            "Pictures/NotiStar/$displayName"
        }
    }

    fun getImagesDir(context: Context): File =
        File(context.applicationContext.filesDir, DIR_NAME)

    fun getImagesStorageStats(context: Context): Pair<Long, Int> {
        val dir = getImagesDir(context)
        if (!dir.exists() || !dir.isDirectory) return 0L to 0
        val files = dir.listFiles() ?: return 0L to 0
        var totalBytes = 0L
        var count = 0
        for (f in files) {
            if (f.isFile) {
                totalBytes += f.length()
                count++
            }
        }
        return totalBytes to count
    }

    fun clearAllImages(context: Context): Pair<Long, Int> {
        val dir = getImagesDir(context)
        if (!dir.exists() || !dir.isDirectory) return 0L to 0
        val files = dir.listFiles() ?: return 0L to 0
        var freedBytes = 0L
        var removedCount = 0
        for (f in files) {
            if (f.isFile) {
                val len = f.length()
                if (f.delete()) {
                    freedBytes += len
                    removedCount++
                }
            }
        }
        return freedBytes to removedCount
    }

    fun deleteFileQuietly(path: String?) {
        if (path.isNullOrBlank()) return
        try {
            val f = File(path)
            if (f.exists() && f.isFile) {
                f.delete()
            }
        } catch (_: Exception) {
        }
    }

    private fun extractMessagingMediaBytes(context: Context, extras: Bundle): ExtractedMedia? {
        val parcelables: Array<Parcelable>? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            extras.getParcelableArray(Notification.EXTRA_MESSAGES, Parcelable::class.java)
        } else {
            @Suppress("DEPRECATION")
            extras.getParcelableArray(Notification.EXTRA_MESSAGES)
        }
        if (parcelables.isNullOrEmpty()) return null

        for (i in parcelables.indices.reversed()) {
            val bundle = parcelables[i] as? Bundle ?: continue
            val mimeType = bundle.getString("type")?.lowercase().orEmpty()
            val uri = getParcelableCompat(bundle, "uri", Uri::class.java) ?: continue
            if (mimeType.isNotEmpty() && !mimeType.startsWith("image/")) continue
            decodeUriToWebp(context, uri)?.let { return it }
        }
        return null
    }

    private fun decodeUriToWebp(context: Context, uri: Uri): ExtractedMedia? {
        return try {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            context.contentResolver.openInputStream(uri)?.use { input ->
                BitmapFactory.decodeStream(input, null, bounds)
            }
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null

            var sampleSize = 1
            while ((bounds.outWidth / sampleSize) > MAX_DIM_PX * 2 ||
                (bounds.outHeight / sampleSize) > MAX_DIM_PX * 2
            ) {
                sampleSize *= 2
            }
            val opts = BitmapFactory.Options().apply { inSampleSize = sampleSize }
            val decoded = context.contentResolver.openInputStream(uri)?.use { input ->
                BitmapFactory.decodeStream(input, null, opts)
            } ?: return null
            try {
                encodeBitmap(decoded)
            } finally {
                if (!decoded.isRecycled) decoded.recycle()
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun encodeIcon(context: Context, icon: Icon): ExtractedMedia? {
        return try {
            val drawable = icon.loadDrawable(context) ?: return null
            val bitmap = drawableToBitmap(drawable) ?: return null
            try {
                encodeBitmap(bitmap)
            } finally {
                if (drawable !is BitmapDrawable && !bitmap.isRecycled) {
                    bitmap.recycle()
                }
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun drawableToBitmap(drawable: Drawable): Bitmap? {
        if (drawable is BitmapDrawable) {
            val src = drawable.bitmap
            if (src != null && !src.isRecycled && src.width > 0 && src.height > 0) {
                return src
            }
        }
        val w = drawable.intrinsicWidth.takeIf { it > 0 }?.coerceAtMost(MAX_DIM_PX) ?: 256
        val h = drawable.intrinsicHeight.takeIf { it > 0 }?.coerceAtMost(MAX_DIM_PX) ?: 256
        val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        drawable.setBounds(0, 0, canvas.width, canvas.height)
        drawable.draw(canvas)
        return bitmap
    }

    private fun encodeBitmap(source: Bitmap): ExtractedMedia? {
        if (source.isRecycled || source.width <= 0 || source.height <= 0) return null
        val w = source.width
        val h = source.height
        val scaled: Bitmap
        val createdScaled: Boolean
        if (w > MAX_DIM_PX || h > MAX_DIM_PX) {
            val ratio = minOf(MAX_DIM_PX.toFloat() / w, MAX_DIM_PX.toFloat() / h)
            val nw = (w * ratio).toInt().coerceAtLeast(1)
            val nh = (h * ratio).toInt().coerceAtLeast(1)
            scaled = Bitmap.createScaledBitmap(source, nw, nh, true)
            createdScaled = true
        } else {
            scaled = source
            createdScaled = false
        }

        return try {
            val baos = ByteArrayOutputStream()
            val format = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                Bitmap.CompressFormat.WEBP_LOSSY
            } else {
                @Suppress("DEPRECATION")
                Bitmap.CompressFormat.WEBP
            }
            if (!scaled.compress(format, 82, baos)) return null
            val bytes = baos.toByteArray()
            if (bytes.isEmpty()) return null
            val hash = MessageDigest.getInstance("SHA-256")
                .digest(bytes)
                .joinToString("") { "%02x".format(it) }
            ExtractedMedia(bytes = bytes, sha256 = hash)
        } finally {
            if (createdScaled && scaled !== source && !scaled.isRecycled) {
                scaled.recycle()
            }
        }
    }

    private fun <T : Parcelable> getParcelableCompat(
        bundle: Bundle,
        key: String,
        clazz: Class<T>,
    ): T? {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                bundle.getParcelable(key, clazz)
            } else {
                @Suppress("DEPRECATION")
                bundle.getParcelable(key) as? T
            }
        } catch (_: Exception) {
            null
        }
    }
}
