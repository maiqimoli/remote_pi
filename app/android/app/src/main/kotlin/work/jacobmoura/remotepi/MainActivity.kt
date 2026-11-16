package work.jacobmoura.remotepi

import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/// Deep-link support (usageview panel integration).
/// Launch intents may carry extra `target_cwd`; Flutter pulls it via
/// MethodChannel `remotepi/intent` (takeTarget) and navigates to that room.
class MainActivity : FlutterActivity() {
    companion object { @Volatile private var pending: String? = null }
    private var chan: MethodChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        val t = intent?.getStringExtra("target_cwd")
        if (!t.isNullOrEmpty()) pending = t
        super.onCreate(savedInstanceState)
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
    }
}
