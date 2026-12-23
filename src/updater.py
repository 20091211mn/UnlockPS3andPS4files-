import hashlib
import json
import os
import subprocess

REPO = "20091211mn/UnlockPS3andPS4files-"
BRANCH = "main"
BASE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LOCAL_MANIFEST = os.path.join(BASE_DIR, "manifest.json")

def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(8192), b""):
            h.update(chunk)
    return h.hexdigest()

def fetch_remote_file(rel_path):
    # Fetches directly via gh CLI (works securely with private repos)
    endpoint = f"repos/{REPO}/contents/{rel_path}?ref={BRANCH}"
    proc = subprocess.run(
        ["gh", "api", "-H", "Accept: application/vnd.github.raw", endpoint],
        capture_output=True,
        timeout=15,
    )
    if proc.returncode != 0:
        raise RuntimeError(proc.stderr.decode(errors="replace").strip())
    return proc.stdout

def update_plugins():
    try:
        remote_raw = fetch_remote_file("manifest.json")
        remote = json.loads(remote_raw.decode("utf-8"))
    except Exception as e:
        print(f"[Updater] تعذر فحص التحديثات (سيستمر العمل محليًا): {e}")
        return

    updated = 0
    for rel_path, meta in remote.get("plugins", {}).items():
        local_path = os.path.join(BASE_DIR, rel_path)
        expected_hash = meta.get("sha256", "")
        local_hash = sha256_file(local_path) if os.path.exists(local_path) else ""

        if local_hash != expected_hash:
            print(f"[Updater] تحديث الإضافة فقط: {rel_path} (v{meta.get('version', '?')})")
            content = fetch_remote_file(rel_path)
            if hashlib.sha256(content).hexdigest() != expected_hash:
                print(f"[Updater] تحذير: فشل التحقق من سلامة {rel_path}، تم التخطي.")
                continue
            os.makedirs(os.path.dirname(local_path), exist_ok=True)
            with open(local_path, "wb") as f:
                f.write(content)
            updated += 1

    if updated > 0:
        with open(LOCAL_MANIFEST, "wb") as f:
            f.write(remote_raw)
        print(f"[Updater] تم تحديث {updated} إضافة بنجاح.")
    else:
        print("[Updater] جميع الإضافات محدّثة.")
