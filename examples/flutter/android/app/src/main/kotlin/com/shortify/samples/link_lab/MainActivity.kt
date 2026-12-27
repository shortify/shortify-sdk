package com.shortify.samples.link_lab

import io.flutter.embedding.android.FlutterActivity

import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import com.shortify.sdk.playAttribution
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

class MainActivity : FlutterActivity() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var play: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        play = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "shortify/play")
        play?.setMethodCallHandler { call, result ->
            if (call.method == "analyticsDirectory") {
                result.success(noBackupFilesDir.resolve("ShortifyAnalytics").absolutePath)
            } else if (call.method != "attributionId") {
                result.notImplemented()
            } else {
                scope.launch {
                    result.success(playAttribution(applicationContext)?.attributionId)
                }
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        play?.setMethodCallHandler(null)
        scope.cancel()
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
