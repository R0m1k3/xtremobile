package com.example.xtremflow

import android.content.Intent
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.View
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.TransparencyMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Own subclass so the manifest entry cannot collide with a plugin's FileProvider. */
class UpdateFileProvider : FileProvider()

class MainActivity : FlutterActivity() {
    /** Same test as `FormFactors.isTvFeatureSet` on the Dart side. */
    private val isTv by lazy {
        listOf(
            "android.software.leanback",
            "android.software.leanback_only",
            "amazon.hardware.fire_tv",
        ).any(packageManager::hasSystemFeature)
    }

    /**
     * TV: the Flutter view lets what is under it show through where nothing is
     * drawn, the place left for [VideoLayer]. Every other page paints its own
     * background.
     */
    override fun getTransparencyMode(): TransparencyMode =
        if (isTv) TransparencyMode.transparent else super.getTransparencyMode()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (!isTv) return
        // Behind the Flutter view, now in sight: black, not the theme's white,
        // and without the veil Android draws over the view that has the focus.
        window.setBackgroundDrawable(ColorDrawable(Color.BLACK))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            findViewById<View>(FLUTTER_VIEW_ID)?.defaultFocusHighlightEnabled = false
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        if (isTv) VideoLayer(this, flutterEngine.dartExecutor.binaryMessenger)

        // Opens an address in whatever app the device has for it (a film's
        // trailer in YouTube, else the browser).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "xtremflow/system")
            .setMethodCallHandler { call, result ->
                if (call.method != "openUrl") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val url = call.argument<String>("url")
                if (url == null || !url.startsWith("https://")) {
                    result.success(false)
                    return@setMethodCallHandler
                }
                try {
                    startActivity(
                        Intent(Intent.ACTION_VIEW, Uri.parse(url))
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    )
                    result.success(true)
                } catch (e: Exception) {
                    result.success(false)
                }
            }

        // In-app update: hands the downloaded APK to the system installer.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "xtremflow/update")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "canInstall" -> result.success(
                        Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                            packageManager.canRequestPackageInstalls()
                    )

                    "openInstallSettings" -> {
                        // Not every device has this screen (Fire TV keeps it
                        // in its developer options): the caller explains.
                        try {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                startActivity(
                                    Intent(
                                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                        Uri.parse("package:$packageName")
                                    )
                                )
                                result.success(true)
                            } else {
                                result.success(false)
                            }
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }

                    "install" -> {
                        val path = call.argument<String>("path")
                        if (path == null) {
                            result.error("no_path", "No APK path", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val uri = FileProvider.getUriForFile(
                                this,
                                "$packageName.update",
                                File(path)
                            )
                            startActivity(
                                Intent(Intent.ACTION_VIEW).apply {
                                    setDataAndType(uri, "application/vnd.android.package-archive")
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                            )
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("install_failed", e.message, null)
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }
}
