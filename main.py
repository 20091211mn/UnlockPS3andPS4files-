import hashlib
import importlib.util
import json
import os
import shutil
import threading
import urllib.request

from kivy.app import App
from kivy.clock import mainthread
from kivy.uix.boxlayout import BoxLayout
from kivy.uix.button import Button
from kivy.uix.filechooser import FileChooserListView
from kivy.uix.label import Label
from kivy.uix.popup import Popup
from kivy.uix.scrollview import ScrollView
from kivy.uix.textinput import TextInput

REPO = "20091211mn/UnlockPS3andPS4files-"
BRANCH = "main"
RAW_BASE = f"https://raw.githubusercontent.com/{REPO}/{BRANCH}"

BUNDLED_PLUGINS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "plugins")


def sha256_bytes(data):
    return hashlib.sha256(data).hexdigest()


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(8192), b""):
            h.update(chunk)
    return h.hexdigest()


class MainUI(BoxLayout):
    def __init__(self, plugins_dir, **kwargs):
        super().__init__(orientation="vertical", padding=12, spacing=10, **kwargs)
        self.plugins_dir = plugins_dir
        self.plugins = []

        self.add_widget(Label(
            text="UnlockPS3andPS4files",
            size_hint_y=None,
            height=48,
            bold=True,
            font_size="20sp",
        ))

        btn_row = BoxLayout(size_hint_y=None, height=56, spacing=8)
        b_pick = Button(text="Pick File")
        b_pick.bind(on_release=self.open_file_picker)
        b_list = Button(text="Plugins")
        b_list.bind(on_release=self.show_plugins)
        b_upd = Button(text="Check Updates")
        b_upd.bind(on_release=self.start_update)

        btn_row.add_widget(b_pick)
        btn_row.add_widget(b_list)
        btn_row.add_widget(b_upd)
        self.add_widget(btn_row)

        self.output = TextInput(
            text="Ready.\nTap 'Pick File' to inspect a PS3/PS4 file.\nTap 'Check Updates' to fetch new/updated plugins only.",
            readonly=True,
            multiline=True,
            font_size="14sp",
            background_color=(0.08, 0.08, 0.1, 1),
            foreground_color=(0.9, 0.95, 1, 1),
        )
        scroll = ScrollView()
        scroll.add_widget(self.output)
        self.add_widget(scroll)

        self.reload_plugins()

    @mainthread
    def log(self, msg):
        self.output.text = msg

    def reload_plugins(self):
        mods = []
        if os.path.isdir(self.plugins_dir):
            for name in sorted(os.listdir(self.plugins_dir)):
                if name.endswith(".py"):
                    path = os.path.join(self.plugins_dir, name)
                    try:
                        spec = importlib.util.spec_from_file_location(name[:-3], path)
                        mod = importlib.util.module_from_spec(spec)
                        spec.loader.exec_module(mod)
                        mods.append(mod)
                    except Exception:
                        pass
        self.plugins = mods

    def show_plugins(self, *_):
        lines = [f"Installed plugins ({len(self.plugins)}):"]
        for p in self.plugins:
            name = getattr(p, "PLUGIN_NAME", "Unknown")
            ver = getattr(p, "PLUGIN_VERSION", "?")
            lines.append(f"- {name} (v{ver})")
        self.log("\n".join(lines))

    def open_file_picker(self, *_):
        start_dir = "/storage/emulated/0" if os.path.isdir("/storage/emulated/0") else os.path.expanduser("~")
        chooser = FileChooserListView(path=start_dir)
        box = BoxLayout(orientation="vertical", spacing=8)
        box.add_widget(chooser)

        actions = BoxLayout(size_hint_y=None, height=50, spacing=8)
        b_ok = Button(text="Inspect")
        b_cancel = Button(text="Cancel")
        actions.add_widget(b_ok)
        actions.add_widget(b_cancel)
        box.add_widget(actions)

        popup = Popup(title="Select PS3/PS4 File", content=box, size_hint=(0.95, 0.9))

        def do_pick(*_):
            if chooser.selection:
                popup.dismiss()
                self.inspect_file(chooser.selection[0])

        b_ok.bind(on_release=do_pick)
        b_cancel.bind(on_release=popup.dismiss)
        popup.open()

    def inspect_file(self, path):
        for p in self.plugins:
            try:
                if hasattr(p, "can_handle") and p.can_handle(path):
                    res = p.inspect(path)
                    header = f"=== {p.PLUGIN_NAME} v{p.PLUGIN_VERSION} ===\n"
                    self.log(header + json.dumps(res, indent=2))
                    return
            except Exception as e:
                self.log(f"Plugin error: {e}")
                return
        self.log(f"No plugin supports this file:\n{path}")

    def start_update(self, *_):
        self.log("Checking for plugin updates...")
        threading.Thread(target=self._run_update, daemon=True).start()

    def _run_update(self):
        lines = ["Checking remote manifest.json..."]
        try:
            url = f"{RAW_BASE}/manifest.json"
            with urllib.request.urlopen(url, timeout=15) as resp:
                remote = json.loads(resp.read().decode("utf-8"))
        except Exception as e:
            self.log(f"Update check failed:\n{e}\n\nNote: If the repo is private, make plugins public or add a token.")
            return

        updated = 0
        for rel_path, meta in remote.get("plugins", {}).items():
            filename = os.path.basename(rel_path)
            local_path = os.path.join(self.plugins_dir, filename)
            expected = meta.get("sha256", "")
            current = sha256_file(local_path) if os.path.exists(local_path) else ""

            if current != expected:
                size_kb = round(meta.get("size", 0) / 1024, 2)
                lines.append(f"Downloading {filename} v{meta.get('version', '?')} ({size_kb} KB)...")
                self.log("\n".join(lines))
                try:
                    p_url = f"{RAW_BASE}/{rel_path}"
                    with urllib.request.urlopen(p_url, timeout=15) as resp:
                        data = resp.read()
                    if sha256_bytes(data) != expected:
                        lines.append(f"Hash mismatch for {filename}, skipped.")
                        continue
                    with open(local_path, "wb") as f:
                        f.write(data)
                    updated += 1
                except Exception as e:
                    lines.append(f"Failed {filename}: {e}")

        self.reload_plugins()
        if updated > 0:
            lines.append(f"\nDone! Updated {updated} plugin(s).")
        else:
            lines.append("\nAll plugins are up to date.")
        self.log("\n".join(lines))


class UnlockApp(App):
    def build(self):
        try:
            from android.permissions import request_permissions, Permission
            request_permissions([
                Permission.READ_EXTERNAL_STORAGE,
                Permission.WRITE_EXTERNAL_STORAGE,
                Permission.INTERNET,
            ])
        except Exception:
            pass

        plugins_dir = os.path.join(self.user_data_dir, "plugins")
        os.makedirs(plugins_dir, exist_ok=True)

        if os.path.isdir(BUNDLED_PLUGINS):
            for name in os.listdir(BUNDLED_PLUGINS):
                src = os.path.join(BUNDLED_PLUGINS, name)
                dst = os.path.join(plugins_dir, name)
                if name.endswith(".py") and not os.path.exists(dst):
                    shutil.copy2(src, dst)

        return MainUI(plugins_dir=plugins_dir)


if __name__ == "__main__":
    UnlockApp().run()
