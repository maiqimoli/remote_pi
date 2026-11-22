package work.jacobmoura.remotepi

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import io.flutter.plugin.common.MethodChannel

/// Plan 72-C — confirmation notifications with 允许/拒绝 actions, posted
/// while the app is backgrounded so a Pi policy-confirm can be answered
/// straight from the notification shade. Decisions travel back to Dart
/// through [ConfirmBridge.channel] (method `onConfirmDecision`, args
/// id/confirmed); Dart ships the same `extension_ui_response` the in-app
/// confirm sheet would send. The receiver is manifest-registered so taps
/// work whenever the process is alive, independent of activity lifecycle.
object ConfirmBridge {
    const val CHANNEL_ID = "confirm"

    /// The Pi extension's default confirm window — stale notifications
    /// auto-dismiss at this mark (confirm_timeout_ms is not carried on the
    /// request frame today).
    const val TIMEOUT_MS = 120_000L

    @Volatile
    var channel: MethodChannel? = null

    fun notify(context: Context, id: String, title: String?, message: String?) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val ch = NotificationChannel(CHANNEL_ID, "确认请求", NotificationManager.IMPORTANCE_HIGH)
        ch.description = "需要你在通知栏直接确认的操作"
        nm.createNotificationChannel(ch)

        val body = message ?: "确认执行操作？"
        val contentPi = PendingIntent.getActivity(
            context,
            id.hashCode(),
            context.packageManager.getLaunchIntentForPackage(context.packageName),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val n: Notification = Notification.Builder(context, CHANNEL_ID)
            .setContentTitle(title ?: "Remote Pi")
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setSmallIcon(context.applicationInfo.icon)
            .setContentIntent(contentPi)
            .setAutoCancel(true)
            .setTimeoutAfter(TIMEOUT_MS)
            .addAction(0, "允许", action(context, id, true))
            .addAction(0, "拒绝", action(context, id, false))
            .build()
        // Tag = confirm_<id> so per-request cancel/replace is exact.
        nm.notify(tag(id), 0, n)
    }

    fun cancel(context: Context, id: String) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.cancel(tag(id), 0)
    }

    fun tag(id: String) = "confirm_$id"

    private fun action(context: Context, id: String, confirmed: Boolean): PendingIntent {
        val i = Intent(context, ConfirmActionReceiver::class.java)
            .putExtra("id", id)
            .putExtra("confirmed", confirmed)
        val code = (if (confirmed) 100 else 200) + id.hashCode()
        return PendingIntent.getBroadcast(
            context,
            code,
            i,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
    }
}

/// Manifest-registered (exported=false, explicit-intent only). Cancels the
/// notification first so double taps are no-ops, then forwards to Dart.
class ConfirmActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.getStringExtra("id") ?: return
        val confirmed = intent.getBooleanExtra("confirmed", false)
        ConfirmBridge.cancel(context, id)
        ConfirmBridge.channel?.invokeMethod(
            "onConfirmDecision",
            mapOf("id" to id, "confirmed" to confirmed),
        )
    }
}
