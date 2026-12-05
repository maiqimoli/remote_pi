package work.jacobmoura.cockpit

import android.content.ComponentName
import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/// Plan 123 / L1 — cross-app hand-off to the Remote Pi Android app.
///
/// The app reads the `target_cwd` intent extra (remote-pi
/// app/android/app/src/main/kotlin/work/jacobmoura/remotepi/MainActivity.kt)
/// and opens the room whose cwd matches, so Cockpit can jump from a session
/// row straight into the chat bound to that same directory.
///
/// Plan 123 / E1 — the reverse direction. The Remote Pi app starts THIS
/// activity with the same `target_cwd` extra; Dart drains it through
/// `takeTarget` (post-frame on cold start, on resume when already running)
/// and focuses the remote workspace bound to that directory.
class MainActivity : FlutterActivity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        val t = intent?.getStringExtra("target_cwd")
        if (!t.isNullOrEmpty()) pending = t
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val t = intent.getStringExtra("target_cwd")
        if (!t.isNullOrEmpty()) pending = t
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openRemotePi" -> {
                        val cwd = call.argument<String>("cwd")
                        if (cwd.isNullOrEmpty()) {
                            result.success(false)
                        } else {
                            result.success(openRemotePi(cwd))
                        }
                    }
                    "takeTarget" -> {
                        val t = pending
                        pending = null
                        result.success(t)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /// Returns false when the app is not installed (or cannot be started).
    private fun openRemotePi(cwd: String): Boolean = try {
        startActivity(
            Intent().apply {
                component = ComponentName(REMOTE_PI_PKG, "$REMOTE_PI_PKG.MainActivity")
                putExtra("target_cwd", cwd)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
        )
        true
    } catch (_: Exception) {
        false
    }

    companion object {
        @Volatile private var pending: String? = null
        private const val CHANNEL = "cockpit/intent"
        private const val REMOTE_PI_PKG = "work.jacobmoura.remotepi"
    }
}
