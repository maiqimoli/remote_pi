package work.jacobmoura.remotepi

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.IBinder
import android.os.PowerManager

/// Plan 72-B — foreground keep-alive service. Started when the app leaves
/// the foreground so the Dart VM keeps its timers (WS ping, retry, watchdog,
/// mesh polling) and the process is not frozen by Doze. Holds a partial
/// wake lock while running; stopped again on resume.
///
/// minSdk is 34, so no API guards are needed for channels or typed
/// startForeground.
class KeepAliveService : Service() {
    companion object {
        const val CHANNEL_ID = "keepalive"
        const val NOTIFICATION_ID = 41

        fun start(context: Context) {
            context.startForegroundService(Intent(context, KeepAliveService::class.java))
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, KeepAliveService::class.java))
        }
    }

    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channel = NotificationChannel(
            CHANNEL_ID,
            "保持连接",
            NotificationManager.IMPORTANCE_MIN,
        )
        channel.description = "保持与 Pi 的连接"
        channel.setShowBadge(false)
        nm.createNotificationChannel(channel)

        val openApp = PendingIntent.getActivity(
            this,
            0,
            packageManager.getLaunchIntentForPackage(packageName),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val n: Notification = Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("Remote Pi")
            .setContentText("保持连接中")
            .setSmallIcon(applicationInfo.icon)
            .setContentIntent(openApp)
            .setOngoing(true)
            .build()
        startForeground(
            NOTIFICATION_ID,
            n,
            ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
        )

        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "RemotePi:KeepAlive")
        // 6h ceiling — a safety net against a leaked lock; the service is
        // meant to be short-lived (backgrounded session only).
        wakeLock?.acquire(6 * 60 * 60 * 1000L)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int = START_STICKY

    override fun onDestroy() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        super.onDestroy()
    }
}
