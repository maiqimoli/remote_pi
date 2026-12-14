package work.jacobmoura.remotepi

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent

/// Plan 126 #6 — OS notifications for agent messages that arrive while the
/// app is backgrounded and the user is on another room. Dart owns the policy
/// ([BackgroundMessageBridge] decides what qualifies); this file only paints
/// and dismisses. A tap opens the room the message belongs to (via the
/// `target_cwd` deeplink the activity already understands); unread badges
/// still own the in-app signal.
object MessageBridge {
    const val CHANNEL_ID = "messages"

    fun notify(
        context: Context,
        id: String,
        title: String?,
        message: String?,
        cwd: String?,
    ) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val ch = NotificationChannel(CHANNEL_ID, "新消息", NotificationManager.IMPORTANCE_HIGH)
        ch.description = "后台收到的其他会话消息"
        nm.createNotificationChannel(ch)

        val body = message ?: "新消息"
        // Explicit intent instead of a bare launch intent: carry the room's
        // cwd so MainActivity's existing deeplink path can open the chat.
        // NEW_TASK because we are outside an activity; SINGLE_TOP so a running
        // app receives onNewIntent instead of stacking a second copy.
        val open = Intent(context, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            if (!cwd.isNullOrEmpty()) putExtra("target_cwd", cwd)
        }
        val contentPi = PendingIntent.getActivity(
            context,
            id.hashCode(),
            open,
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
