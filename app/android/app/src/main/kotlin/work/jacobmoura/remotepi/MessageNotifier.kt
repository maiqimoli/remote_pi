package work.jacobmoura.remotepi

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context

/// Plan 126 #6 — OS notifications for agent messages that arrive while the
/// app is backgrounded and the user is on another room. Dart owns the policy
/// ([BackgroundMessageBridge] decides what qualifies); this file only paints
/// and dismisses. No action buttons: a tap opens the app, and unread badges
/// still own the in-app signal.
object MessageBridge {
    const val CHANNEL_ID = "messages"

    fun notify(context: Context, id: String, title: String?, message: String?) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val ch = NotificationChannel(CHANNEL_ID, "新消息", NotificationManager.IMPORTANCE_HIGH)
        ch.description = "后台收到的其他会话消息"
        nm.createNotificationChannel(ch)

        val body = message ?: "新消息"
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
            .build()
        // Tag = msg_<epk>:<room>: one live notification per room, so a burst
        // of replies replaces itself instead of stacking up.
        nm.notify(tag(id), 0, n)
    }

    fun cancel(context: Context, id: String) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.cancel(tag(id), 0)
    }

    fun tag(id: String) = "msg_$id"
}
