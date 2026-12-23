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

def inspect_file(plugins):
    target = input("\nEnter file path: ").strip().strip('"').strip("'")
    if not target or not os.path.exists(target):
        print("File not found.")
        return

    for p in plugins:
        if hasattr(p, "can_handle") and p.can_handle(target):
            print(f"\n=== {p.PLUGIN_NAME} v{p.PLUGIN_VERSION} ===")
            print(json.dumps(p.inspect(target), indent=2, ensure_ascii=False))
            return

    print("No plugin supports this file yet.")

def show_plugins(plugins):
    print("\nInstalled plugins:")
    for p in plugins:
        name = getattr(p, "PLUGIN_NAME", "Unknown")
        ver = getattr(p, "PLUGIN_VERSION", "?")
        print(f" - {name} (v{ver})")

def main():
    plugins = load_plugins()

    while True:
        print("\n==============================")
        print("  UnlockPS3andPS4files Menu   ")
        print("==============================")
        print("1) Inspect / Read file (PS3/PS4)")
        print("2) Show installed plugins")
        print("3) Check for updates")
        print("0) Exit")
        choice = input("Select option: ").strip()

        if choice == "1":
            inspect_file(plugins)
        elif choice == "2":
            show_plugins(plugins)
        elif choice == "3":
            print("\nChecking for plugin updates...")
            update_plugins()
            plugins = load_plugins()
        elif choice == "0":
            print("Goodbye.")
            break
        else:
            print("Invalid option.")

if __name__ == "__main__":
    main()
