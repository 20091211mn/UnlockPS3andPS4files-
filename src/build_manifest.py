import hashlib
import json
import os

BASE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PLUGINS_DIR = os.path.join(BASE_DIR, "plugins")

manifest = {"plugins": {}}
for name in sorted(os.listdir(PLUGINS_DIR)):
    if not name.endswith(".py"):
        continue
    full = os.path.join(PLUGINS_DIR, name)
    rel = f"plugins/{name}"
    with open(full, "rb") as f:
        raw = f.read()
    manifest["plugins"][rel] = {
        "version": "1.0.0",
        "size": len(raw),
        "sha256": hashlib.sha256(raw).hexdigest(),
    }

with open(os.path.join(BASE_DIR, "manifest.json"), "w", encoding="utf-8") as f:
    json.dump(manifest, f, indent=2, ensure_ascii=False)
print("manifest.json updated successfully.")
