package dev.navistream.navistream

import android.app.Notification
import android.content.ComponentName
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import io.flutter.plugin.common.EventChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.MessageDigest
import java.util.Collections
import java.util.concurrent.ConcurrentHashMap

/**
 * Native listener that captures raw notifications from Google Maps only
 * and forwards them to Flutter without any parsing or network logic.
 */
class MapsNotificationService : NotificationListenerService() {

    companion object {
        private const val TARGET_PACKAGE = "com.google.android.apps.maps"

        @Volatile
        private var eventSink: EventChannel.EventSink? = null

        @Volatile
        var isConnected: Boolean = false
            private set

        private val mainHandler = Handler(Looper.getMainLooper())

        fun setEventSink(sink: EventChannel.EventSink?) {
            eventSink = sink
        }

        /**
         * Checks whether this NotificationListenerService is enabled in Android Settings.
         */
        fun isPermissionGranted(context: Context): Boolean {
            val enabledListeners = Settings.Secure.getString(
                context.contentResolver,
                "enabled_notification_listeners"
            ) ?: return false

            val componentName = ComponentName(context, MapsNotificationService::class.java)
            val flattened = componentName.flattenToString()
            val shortFlattened = componentName.flattenToShortString()

            return enabledListeners.split(":").any { entry ->
                entry.equals(flattened, ignoreCase = true) ||
                    entry.equals(shortFlattened, ignoreCase = true)
            }
        }
    }

    override fun onListenerConnected() {
        super.onListenerConnected()
        isConnected = true
    }

    override fun onListenerDisconnected() {
        super.onListenerDisconnected()
        isConnected = false
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        if (sbn == null || sbn.packageName != TARGET_PACKAGE) return
        emitEvent("posted", sbn)
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification?) {
        if (sbn == null || sbn.packageName != TARGET_PACKAGE) return
        emitEvent("removed", sbn)
    }

    private data class LargeIconPayload(
        val hash: String?,
        val pngBytes: ByteArray?,
        val alpha32: ByteArray?
    )

    private val sentIconHashes = Collections.synchronizedSet(HashSet<String>())
    private val alpha32Cache = ConcurrentHashMap<String, ByteArray>()

    private fun emitEvent(eventType: String, sbn: StatusBarNotification) {
        val notification: Notification = sbn.notification ?: return
        val iconInfo = extractLargeIconInfo(notification)
        val payload = hashMapOf<String, Any?>(
            "eventType" to eventType,
            "packageName" to sbn.packageName,
            "id" to sbn.id,
            "tag" to sbn.tag,
            "key" to sbn.key,
            "postTime" to sbn.postTime,
            "isOngoing" to sbn.isOngoing,
            "category" to notification.category,
            "tickerText" to notification.tickerText?.toString(),
            "largeIconHash" to iconInfo.hash,
            "largeIconPng" to iconInfo.pngBytes,
            "largeIconAlpha32" to iconInfo.alpha32,
            "extras" to extractExtrasAsStrings(notification.extras)
        )

        // EventChannel.EventSink must be invoked on the main UI thread.
        mainHandler.post {
            eventSink?.success(payload)
        }
    }

    /**
     * Computes a deterministic 16-char SHA-256 hex hash of notification.getLargeIcon(),
     * extracts a 32x32 alpha byte array (cached in memory), and encodes PNG bytes
     * only when the hash is new or not yet cached on disk.
     */
    private fun extractLargeIconInfo(notification: Notification): LargeIconPayload {
        var rawBitmap: Bitmap? = null
        var bitmap: Bitmap? = null
        return try {
            val icon = notification.getLargeIcon() ?: return LargeIconPayload(null, null, null)
            val drawable = icon.loadDrawable(this) ?: return LargeIconPayload(null, null, null)
            rawBitmap = drawableToBitmap(drawable) ?: return LargeIconPayload(null, null, null)
            bitmap = if (rawBitmap.config == Bitmap.Config.HARDWARE) {
                rawBitmap.copy(Bitmap.Config.ARGB_8888, false)
                    ?: return LargeIconPayload(null, null, null)
            } else {
                rawBitmap
            }

            val width = bitmap.width
            val height = bitmap.height
            if (width <= 0 || height <= 0) return LargeIconPayload(null, null, null)

            val pixels = IntArray(width * height)
            bitmap.getPixels(pixels, 0, width, 0, 0, width, height)

            val digest = MessageDigest.getInstance("SHA-256")
            digest.update(byteArrayOf((width shr 8).toByte(), width.toByte()))
            digest.update(byteArrayOf((height shr 8).toByte(), height.toByte()))
            for (pixel in pixels) {
                digest.update(
                    byteArrayOf(
                        (pixel shr 24).toByte(),
                        (pixel shr 16).toByte(),
                        (pixel shr 8).toByte(),
                        pixel.toByte()
                    )
                )
            }

            val hash = digest.digest().take(8).joinToString("") { "%02x".format(it) }
            val alpha32 = alpha32Cache[hash] ?: extractAlpha32(bitmap).also {
                alpha32Cache[hash] = it
            }

            val cachedFile = File(filesDir, "icon_cache/$hash.png")
            val alreadyCached = sentIconHashes.contains(hash) && cachedFile.exists()
            if (alreadyCached) {
                return LargeIconPayload(hash, null, alpha32)
            }

            val outputStream = ByteArrayOutputStream()
            val compressed = bitmap.compress(Bitmap.CompressFormat.PNG, 100, outputStream)
            val pngBytes = if (compressed) outputStream.toByteArray() else null
            if (pngBytes != null) {
                sentIconHashes.add(hash)
            }
            LargeIconPayload(hash, pngBytes, alpha32)
        } catch (_: Exception) {
            LargeIconPayload(null, null, null)
        } finally {
            if (bitmap != null && bitmap !== rawBitmap && !bitmap.isRecycled) {
                bitmap.recycle()
            }
        }
    }

    private fun extractAlpha32(bitmap: Bitmap): ByteArray {
        val targetSize = 32
        val scaled = if (bitmap.width == targetSize && bitmap.height == targetSize) {
            bitmap
        } else {
            Bitmap.createScaledBitmap(bitmap, targetSize, targetSize, true)
        }
        return try {
            val pixels = IntArray(targetSize * targetSize)
            scaled.getPixels(pixels, 0, targetSize, 0, 0, targetSize, targetSize)
            val alphaBytes = ByteArray(targetSize * targetSize)
            for (i in pixels.indices) {
                alphaBytes[i] = ((pixels[i] ushr 24) and 0xFF).toByte()
            }
            alphaBytes
        } finally {
            if (scaled !== bitmap && !scaled.isRecycled) {
                scaled.recycle()
            }
        }
    }

    private fun drawableToBitmap(drawable: Drawable): Bitmap? {
        if (drawable is BitmapDrawable && drawable.bitmap != null) {
            return drawable.bitmap
        }
        val width = drawable.intrinsicWidth.takeIf { it > 0 } ?: 64
        val height = drawable.intrinsicHeight.takeIf { it > 0 } ?: 64
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        drawable.setBounds(0, 0, canvas.width, canvas.height)
        drawable.draw(canvas)
        return bitmap
    }

    /**
     * Converts Notification.extras values to Strings so Flutter's StandardMessageCodec
     * can serialize all fields safely (including CharSequence, Spannable, and Parcelables).
     */
    @Suppress("DEPRECATION")
    private fun extractExtrasAsStrings(extras: Bundle?): Map<String, String> {
        if (extras == null) return emptyMap()
        val result = linkedMapOf<String, String>()
        for (key in extras.keySet()) {
            val value = extras.get(key)
            result[key] = formatExtraValue(value)
        }
        return result
    }

    private fun formatExtraValue(value: Any?): String {
        return when (value) {
            null -> "null"
            is CharSequence -> value.toString()
            is Bitmap -> "[Bitmap ${value.width}x${value.height}]"
            is Array<*> -> value.joinToString(prefix = "[", postfix = "]") { formatExtraValue(it) }
            is IntArray -> value.joinToString(prefix = "[", postfix = "]")
            else -> value.toString()
        }
    }
}
