package id.acikiwir.acikiwir_tasks

import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "id.acikiwir.acikiwir_tasks/device",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getAndroidId" -> {
                    val androidId = Settings.Secure.getString(
                        contentResolver,
                        Settings.Secure.ANDROID_ID,
                    )
                    result.success(androidId)
                }
                "getDeviceLabel" -> {
                    val manufacturer = (Build.MANUFACTURER ?: "").trim()
                    val model = (Build.MODEL ?: "").trim()
                    val label = if (model.startsWith(manufacturer, ignoreCase = true)) {
                        model
                    } else {
                        listOf(manufacturer, model).filter { it.isNotEmpty() }.joinToString(" ")
                    }
                    result.success(label)
                }
                else -> result.notImplemented()
            }
        }
    }
}
