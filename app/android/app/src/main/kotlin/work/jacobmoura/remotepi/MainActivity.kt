package work.jacobmoura.remotepi

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.ComponentName
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/// Deep-link support (usageview panel integration).
/// Launch intents may carry extra `target_cwd`; Flutter pulls it via
/// MethodChannel `remotepi/intent` (takeTarget) and navigates to that room.
///
/// Plan 72 — also hosts the keep-alive (B) and confirm-notification (C)
/// channels: Dart drives the foreground service through `remotepi/keepalive`
/// and posts shade confirmations through `remotepi/confirm`.
class MainActivity : FlutterActivity() {
    companion object {
        @Volatile private var pending: String? = null
        private const val COCKPIT_PKG = "work.jacobmoura.cockpit"
    }
    private var chan: MethodChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        val t = intent?.getStringExtra("target_cwd")
        if (!t.isNullOrEmpty()) pending = t
        super.onCreate(savedInstanceState)
        // Plan 72-C — shade notifications need the 33+ runtime permission.
        // Asked once; a denial only means confirmations stay in-app.
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 9001)
        }
        // Plan/36 — FCM default channel. Must exist before the first push
        // lands, or Android 8+ parks the notification in a silent
        // "Miscellaneous" channel. Same id MessageBridge uses, so local
        // background messages and FCM banners share one user setting.
        if (Build.VERSION.SDK_INT >= 26) {
            val nm = getSystemService(NotificationManager::class.java)
            val ch = NotificationChannel(
                MessageBridge.CHANNEL_ID,
                "新消息",
                NotificationManager.IMPORTANCE_HIGH,
            )
            ch.description = "后台收到的其他会话消息"
            nm.createNotificationChannel(ch)
        }
    }

    /// Returns false when Cockpit is not installed (or cannot be started).
    private fun openCockpit(cwd: String): Boolean = try {
        startActivity(
            Intent().apply {
                component = ComponentName(COCKPIT_PKG, "$COCKPIT_PKG.MainActivity")
                putExtra("target_cwd", cwd)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
        )
        true
    } catch (_: Exception) {
        false
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val t = intent.getStringExtra("target_cwd")
        if (!t.isNullOrEmpty()) {
            pending = t
            chan?.invokeMethod("onNewTarget", t)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val c = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "remotepi/intent")
        c.setMethodCallHandler { call, result ->
            if (call.method == "takeTarget") {
                val t = pending
                pending = null
                result.success(t)
            } else {
                result.notImplemented()
            }
        }
        chan = c

        // Plan 123 / E1 — reverse hand-off: start Cockpit with the same
        // target_cwd extra so it focuses the remote workspace for that dir.
        val cockpit = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "remotepi/cockpit")
        cockpit.setMethodCallHandler { call, result ->
            when (call.method) {
                "openCockpit" -> {
                    val cwd = call.argument<String>("cwd")
                    if (cwd.isNullOrEmpty()) {
                        result.success(false)
                    } else {
                        result.success(openCockpit(cwd))
                    }
                }
                else -> result.notImplemented()
            }
        }

        // Item 5 — save chat images to the system gallery via MediaStore
        // (API 29+ RELATIVE_PATH needs no runtime permission; minSdk 34).
        val gallery = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "remotepi/gallery")
        gallery.setMethodCallHandler { call, result ->
            when (call.method) {
                "saveImage" -> {
                    try {
                        val bytes = call.argument<ByteArray>("bytes")!!
                        val filename = call.argument<String>("filename") ?: "remote-pi-${System.currentTimeMillis()}.png"
                        val values = ContentValues().apply {
                            put(MediaStore.Images.Media.DISPLAY_NAME, filename)
                            put(MediaStore.Images.Media.MIME_TYPE, "image/png")
                            put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/RemotePi")
                            put(MediaStore.Images.Media.IS_PENDING, 1)
                        }
                        val resolver = contentResolver
                        val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                        if (uri == null) {
                            result.success(false)
                        } else {
                            resolver.openOutputStream(uri)?.use { it.write(bytes) }
                            values.clear()
                            values.put(MediaStore.Images.Media.IS_PENDING, 0)
                            resolver.update(uri, values, null, null)
                            result.success(true)
                        }
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                else -> result.notImplemented()
            }
        }

        // Plan 72-B — foreground keep-alive service control.
        val keep = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "remotepi/keepalive")
        keep.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    KeepAliveService.start(this)
                    result.success(true)
                }
                "stop" -> {
                    KeepAliveService.stop(this)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        // Plan 72-C — confirm notifications. The receiver calls back through
        // ConfirmBridge.channel (set below); the receiver itself is
        // manifest-registered so action taps work whenever the process is
        // alive, independent of activity lifecycle.
        val confirm = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "remotepi/confirm")
        ConfirmBridge.channel = confirm
        confirm.setMethodCallHandler { call, result ->
            when (call.method) {
                "show" -> {
                    ConfirmBridge.notify(
                        this,
                        call.argument<String>("id") ?: "",
                        call.argument<String>("title"),
                        call.argument<String>("message"),
                    )
                    result.success(true)
                }
                "cancel" -> {
                    ConfirmBridge.cancel(this, call.argument<String>("id") ?: "")
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        // Plan 126 #6 — message notifications. Policy lives in Dart
        // (BackgroundMessageBridge: background only, non-active room only);
        // this side just paints, so no callback channel is needed.
        val message = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "remotepi/message")
        message.setMethodCallHandler { call, result ->
            when (call.method) {
                "show" -> {
                    // cwd lets the tap land in the room, not just in the app.
                    MessageBridge.notify(
                        this,
                        call.argument<String>("id") ?: "",
                        call.argument<String>("title"),
                        call.argument<String>("message"),
                        call.argument<String>("cwd"),
                    )
                    result.success(true)
                }
                "cancel" -> {
                    MessageBridge.cancel(this, call.argument<String>("id") ?: "")
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        // Plan 93 — display name of this device, for the label under messages
        // sent from this App. Never forwarded to the Relay or Pi. Needs no
        // permission; null when the OS exposes no name.
        val device = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "remotepi/device")
        device.setMethodCallHandler { call, result ->
            when (call.method) {
                "displayName" -> result.success(currentDeviceName())
                else -> result.notImplemented()
            }
        }
    }

    /// Read on every call so a rename in system settings is picked up without
    /// restarting the App. Null whenever the platform refuses or has no name.
    private fun currentDeviceName(): String? = runCatching {
        Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME)
    }.getOrNull()?.takeIf { it.isNotBlank() }
}
