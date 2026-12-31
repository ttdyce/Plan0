package com.ttdyce.plan0

import android.content.ComponentName
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val APP_ICON_CHANNEL = "plan0/app_icon"
        private const val APP_INFO_CHANNEL = "plan0/app_info"
        private const val DEFAULT_ICON_KEY = "default"

        private val ICON_ALIASES: Map<String, String> = linkedMapOf(
            "default" to "com.ttdyce.plan0.MainActivityDefault",
            "mono" to "com.ttdyce.plan0.MainActivityMono",
            "blue" to "com.ttdyce.plan0.MainActivityBlue",
            "orange" to "com.ttdyce.plan0.MainActivityOrange",
            "green" to "com.ttdyce.plan0.MainActivityGreen",
            "purple" to "com.ttdyce.plan0.MainActivityPurple",
            "default_light" to "com.ttdyce.plan0.MainActivityLight",
            "mono_light" to "com.ttdyce.plan0.MainActivityMonoLight",
            "blue_light" to "com.ttdyce.plan0.MainActivityBlueLight",
            "orange_light" to "com.ttdyce.plan0.MainActivityOrangeLight",
            "green_light" to "com.ttdyce.plan0.MainActivityGreenLight",
            "purple_light" to "com.ttdyce.plan0.MainActivityPurpleLight",
            "default_system" to "com.ttdyce.plan0.MainActivitySystem",
            "mono_system" to "com.ttdyce.plan0.MainActivityMonoSystem",
            "blue_system" to "com.ttdyce.plan0.MainActivityBlueSystem",
            "orange_system" to "com.ttdyce.plan0.MainActivityOrangeSystem",
            "green_system" to "com.ttdyce.plan0.MainActivityGreenSystem",
            "purple_system" to "com.ttdyce.plan0.MainActivityPurpleSystem",
        )
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, APP_ICON_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getIcon" -> result.success(getCurrentIconKey())
                    "setIcon" -> {
                        val key = call.arguments as? String
                        val targetClassName = if (key != null) ICON_ALIASES[key] else null
                        if (key == null || targetClassName == null) {
                            result.error("INVALID_ICON", "Unknown icon key", null)
                            return@setMethodCallHandler
                        }
                        if (getCurrentIconKey() == key) {
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        try {
                            val pm = packageManager
                            pm.setComponentEnabledSetting(
                                ComponentName(this, targetClassName),
                                PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                                PackageManager.DONT_KILL_APP,
                            )
                            for ((aliasKey, className) in ICON_ALIASES) {
                                if (aliasKey != key) {
                                    pm.setComponentEnabledSetting(
                                        ComponentName(this, className),
                                        PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                                        PackageManager.DONT_KILL_APP,
                                    )
                                }
                            }
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("SET_ICON_FAILED", e.localizedMessage, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, APP_INFO_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getAppInfo" -> {
                        try {
                            val info = packageManager.getPackageInfo(packageName, 0)
                            val versionCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                                info.longVersionCode
                            } else {
                                @Suppress("DEPRECATION")
                                info.versionCode.toLong()
                            }
                            result.success(
                                mapOf(
                                    "version" to (info.versionName ?: ""),
                                    "buildNumber" to versionCode.toString(),
                                    "hasGoogleMapsLicense" to false,
                                ),
                            )
                        } catch (e: Exception) {
                            result.success(
                                mapOf(
                                    "version" to "",
                                    "buildNumber" to "",
                                    "hasGoogleMapsLicense" to false,
                                ),
                            )
                        }
                    }
                    "getGoogleMapsLicense" -> result.success(null)
                    else -> result.notImplemented()
                }
            }
    }

    private fun getCurrentIconKey(): String {
        val pm = packageManager
        for ((key, className) in ICON_ALIASES) {
            val state = pm.getComponentEnabledSetting(ComponentName(this, className))
            if (state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED) {
                return key
            }
        }
        return DEFAULT_ICON_KEY
    }
}
