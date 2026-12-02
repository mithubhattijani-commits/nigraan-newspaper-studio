package com.nigraantv.newspaperstudio

import android.content.Intent
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.nigraantv.newspaperstudio/share")
            .setMethodCallHandler { call, result ->
                if (call.method == "shareImage") {
                    try {
                        val path = call.argument<String>("path")!!
                        val text = call.argument<String>("text") ?: ""
                        val uri = FileProvider.getUriForFile(
                            this, "$packageName.fileprovider", File(path))
                        val intent = Intent(Intent.ACTION_SEND).apply {
                            type = "image/png"
                            putExtra(Intent.EXTRA_STREAM, uri)
                            putExtra(Intent.EXTRA_TEXT, text)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        startActivity(Intent.createChooser(intent, "Share"))
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("share_failed", e.message, null)
                    }
                } else {
                    result.notImplemented()
                }
            }
    }
}
