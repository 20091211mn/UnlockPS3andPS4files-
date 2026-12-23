import importlib.util
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from updater import update_plugins

BASE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PLUGINS_DIR = os.path.join(BASE_DIR, "plugins")

def load_plugins():
    mods = []
    for name in sorted(os.listdir(PLUGINS_DIR)):
        if name.endswith(".py"):
            path = os.path.join(PLUGINS_DIR, name)
            spec = importlib.util.spec_from_file_location(name[:-3], path)
            mod = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(mod)
            mods.append(mod)
    return mods

def main():
    if "--no-update" not in sys.argv:
        update_plugins()

    plugins = load_plugins()
    print(f"Loaded {len(plugins)} plugin(s).")

    target = next((a for a in sys.argv[1:] if not a.startswith("-")), None)
    if not target:
        print("Usage: python src/main.py <path_to_file>")
        return

    for p in plugins:
        if hasattr(p, "can_handle") and p.can_handle(target):
            print(f"\n=== {p.PLUGIN_NAME} v{p.PLUGIN_VERSION} ===")
            print(json.dumps(p.inspect(target), indent=2, ensure_ascii=False))
            return

    print("No plugin supports this file yet.")

if __name__ == "__main__":
    main()
