#!/usr/bin/env bash
set -euo pipefail

MANIFEST="android/app/src/main/AndroidManifest.xml"
RES_XML="android/app/src/main/res/xml"
mkdir -p "$RES_XML"

if ! grep -q "android.permission.INTERNET" "$MANIFEST"; then
  sed -i 's|<application|<uses-permission android:name="android.permission.INTERNET"/>\n    <uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES"/>\n    <application|' "$MANIFEST"
elif ! grep -q "android.permission.REQUEST_INSTALL_PACKAGES" "$MANIFEST"; then
  sed -i 's|<application|<uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES"/>\n    <application|' "$MANIFEST"
fi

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
fi

# Configure fixed release signing from android/key.properties
if [ -f "android/key.properties" ] && [ -f "android/app/upload-keystore.jks" ]; then
  python3 - << 'PY'
import pathlib

kts = pathlib.Path("android/app/build.gradle.kts")
if kts.exists():
    txt = kts.read_text()
    if "key.properties" not in txt:
        header = (
            "import java.util.Properties\n"
            "import java.io.FileInputStream\n\n"
            "val keystoreProperties = Properties()\n"
            "val keystorePropertiesFile = rootProject.file(\"key.properties\")\n"
            "if (keystorePropertiesFile.exists()) {\n"
            "    keystoreProperties.load(FileInputStream(keystorePropertiesFile))\n"
            "}\n\n"
        )
        txt = header + txt
        signing_block = (
            "    signingConfigs {\n"
            "        create(\"release\") {\n"
            "            keyAlias = keystoreProperties.getProperty(\"keyAlias\")\n"
            "            keyPassword = keystoreProperties.getProperty(\"keyPassword\")\n"
            "            storeFile = file(keystoreProperties.getProperty(\"storeFile\"))\n"
            "            storePassword = keystoreProperties.getProperty(\"storePassword\")\n"
            "        }\n"
            "    }\n\n"
        )
        txt = txt.replace("    buildTypes {", signing_block + "    buildTypes {", 1)
        txt = txt.replace(
            'signingConfig = signingConfigs.getByName("debug")',
            'signingConfig = signingConfigs.getByName("release")',
        )
        kts.write_text(txt)
        print("Configured release signing in build.gradle.kts")
else:
    print("build.gradle.kts not found; skipping Kotlin DSL patch.")
PY
fi
