#!/usr/bin/env bash
set -euo pipefail

MANIFEST="android/app/src/main/AndroidManifest.xml"
RES_XML="android/app/src/main/res/xml"
mkdir -p "$RES_XML"

# Add INTERNET and REQUEST_INSTALL_PACKAGES permissions
if ! grep -q "android.permission.INTERNET" "$MANIFEST"; then
  sed -i 's|<application|<uses-permission android:name="android.permission.INTERNET"/>\n    <uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES"/>\n    <application|' "$MANIFEST"
elif ! grep -q "android.permission.REQUEST_INSTALL_PACKAGES" "$MANIFEST"; then
  sed -i 's|<application|<uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES"/>\n    <application|' "$MANIFEST"
fi

# Add FileProvider for Android 7+ APK installation
cat << 'XML' > "$RES_XML/update_file_paths.xml"
<?xml version="1.0" encoding="utf-8"?>
<paths xmlns:android="http://schemas.android.com/apk/res/android">
    <cache-path name="apk_cache" path="." />
    <external-cache-path name="ext_apk_cache" path="." />
</paths>
XML

if ! grep -q "update_file_paths" "$MANIFEST"; then
  sed -i 's|</application>|    <provider android:name="androidx.core.content.FileProvider" android:authorities="${applicationId}.fileprovider" android:exported="false" android:grantUriPermissions="true"><meta-data android:name="android.support.FILE_PROVIDER_PATHS" android:resource="@xml/update_file_paths"/></provider>\n    </application>|' "$MANIFEST"
fi

# Add native installApk MethodChannel to MainActivity.kt
MAIN_KT=$(find android/app/src/main/kotlin -name "MainActivity.kt" | head -n 1)
if [ -n "$MAIN_KT" ]; then
  PKG=$(grep -m1 '^package ' "$MAIN_KT" | awk '{print $2}')
  cat << KT > "$MAIN_KT"
package $PKG

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val CHANNEL = "org.psporting/updater"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "installApk") {
                val path = call.argument<String>("path")
                if (path == null) {
                    result.error("NO_PATH", "APK path is null", null)
                    return@setMethodCallHandler
                }
                try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
                        val settingsIntent = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES).apply {
                            data = Uri.parse("package:\$packageName")
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(settingsIntent)
                        result.success("PERMISSION_REQUESTED")
                        return@setMethodCallHandler
                    }
                    val file = File(path)
                    val uri = FileProvider.getUriForFile(this, "\$packageName.fileprovider", file)
                    val intent = Intent(Intent.ACTION_VIEW).apply {
                        setDataAndType(uri, "application/vnd.android.package-archive")
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    startActivity(intent)
                    result.success("STARTED")
                } catch (e: Exception) {
                    result.error("INSTALL_ERR", e.message, null)
                }
            } else {
                result.notImplemented()
            }
        }
    }
}
KT
  echo "Patched MainActivity.kt successfully."
fi

# Configure release signing if keystore exists
if [ -f "android/app/upload-keystore.jks" ] && [ -n "${KEYSTORE_PASSWORD:-}" ]; then
  cat << 'GRADLE' > android/app/signing_append.gradle
GRADLE
  echo "Release keystore detected."
fi
