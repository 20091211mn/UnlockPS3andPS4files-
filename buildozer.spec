[app]
title = UnlockPS3andPS4files
package.name = unlockps3ps4
package.domain = org.psporting
source.dir = .
source.include_exts = py,png,jpg,kv,atlas,json
version = 1.0.0
# charset_normalizer 2.1.1 is pure Python; newer Android wheels break the p4a pip step
requirements = python3,kivy,charset_normalizer==2.1.1
orientation = portrait
fullscreen = 0
android.permissions = INTERNET,READ_EXTERNAL_STORAGE,WRITE_EXTERNAL_STORAGE
android.api = 33
android.minapi = 24
android.archs = arm64-v8a
# pinned for reproducible builds
p4a.branch = v2026.05.09

[buildozer]
log_level = 2
warn_on_root = 1
android.accept_sdk_license = True
