package com.example.video_downloader

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Two small things the Flutter side cannot do alone:
 * - receive links shared from other apps (YouTube, Instagram... "Share" > this app);
 * - show the download progress in the notification shade.
 * Only framework APIs are used, so no extra Gradle dependencies.
 */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var pendingShared: String? = null
    private var askedPermission = false

    override fun onCreate(savedInstanceState: Bundle?) {
        pendingShared = sharedText(intent)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "initialSharedText" -> {
                    result.success(pendingShared)
                    pendingShared = null
                }
                "showProgress" -> {
                    showProgress(
                        call.argument<String>("title") ?: "",
                        call.argument<String>("text") ?: "",
                        call.argument<Int>("percent") ?: 0,
                        call.argument<Boolean>("indeterminate") ?: false,
                    )
                    result.success(null)
                }
                "showDone" -> {
                    showDone(call.argument<String>("title") ?: "", call.argument<String>("text") ?: "")
                    result.success(null)
                }
                "clearProgress" -> {
                    manager().cancel(PROGRESS_ID)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val text = sharedText(intent) ?: return
        val ch = channel
        if (ch != null) ch.invokeMethod("sharedText", text) else pendingShared = text
    }

    private fun sharedText(intent: Intent?): String? {
        if (intent?.action != Intent.ACTION_SEND) return null
        if (intent.type?.startsWith("text/") != true) return null
        return intent.getStringExtra(Intent.EXTRA_TEXT)?.takeIf { it.isNotBlank() }
    }

    private fun manager(): NotificationManager =
        getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    private fun canNotify(): Boolean {
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            if (!askedPermission) {
                askedPermission = true
                requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 7)
            }
            return false
        }
        if (Build.VERSION.SDK_INT >= 26 && manager().getNotificationChannel(CHANNEL_ID) == null) {
            val c = NotificationChannel(CHANNEL_ID, "التحميلات", NotificationManager.IMPORTANCE_LOW)
            c.description = "تقدم التحميل والأدوات"
            manager().createNotificationChannel(c)
        }
        return true
    }

    private fun builder(): Notification.Builder {
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL_ID)
        else @Suppress("DEPRECATION") Notification.Builder(this)
        return b.setContentIntent(open)
    }

    private fun showProgress(title: String, text: String, percent: Int, indeterminate: Boolean) {
        if (!canNotify()) return
        val n = builder()
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(title)
            .setContentText(text)
            .setProgress(100, percent.coerceIn(0, 100), indeterminate)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .build()
        manager().notify(PROGRESS_ID, n)
    }

    private fun showDone(title: String, text: String) {
        if (!canNotify()) return
        val n = builder()
            .setSmallIcon(android.R.drawable.stat_sys_download_done)
            .setContentTitle(title)
            .setContentText(text)
            .setAutoCancel(true)
            .build()
        manager().notify(DONE_ID + (System.currentTimeMillis() % 1000).toInt(), n)
    }

    companion object {
        private const val CHANNEL = "video_downloader/native"
        private const val CHANNEL_ID = "downloads"
        private const val PROGRESS_ID = 4100
        private const val DONE_ID = 5000
    }
}
