package work.jacobmoura.usageview

import android.content.Intent
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "usageview/native").setMethodCallHandler { call, result ->
            if (call.method == "launchApp") {
                val arg = call.arguments as? String ?: ""
                val cwd = if (arg.startsWith("work.jacobmoura.")) "" else arg
                val pkg = "work.jacobmoura.remotepi"
                var ok = false
                var why = ""
                try {
                    val i = packageManager.getLaunchIntentForPackage(pkg)
                    if (i != null) {
                        if (cwd.isNotEmpty()) i.putExtra("target_cwd", cwd)
                        i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(i)
                        ok = true
                    } else {
                        why = "noLaunchIntent"
                        val j = Intent().setClassName(pkg, pkg + ".MainActivity")
                        if (cwd.isNotEmpty()) j.putExtra("target_cwd", cwd)
                        j.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(j)
                        ok = true
                    }
                } catch (e: Exception) {
                    why = (why + ":" + e.message).take(150)
                }
                Log.d("PiLaunch", "launchApp pkg=" + pkg + " cwd=" + cwd + " ok=" + ok + " why=" + why)
                result.success(ok)
            } else {
                result.notImplemented()
            }
        }
    }
}
