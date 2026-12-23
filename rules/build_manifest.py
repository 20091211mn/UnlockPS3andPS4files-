"""Regenerate rules_manifest.json after editing format_rules.json."""
import hashlib
import json
from pathlib import Path

here = Path(__file__).resolve().parent
raw = (here / "format_rules.json").read_bytes()
manifest = {
    "version": json.loads(raw)["version"],  # fails here if the JSON is broken
    "path": "rules/format_rules.json",
    "size": len(raw),
    "sha256": hashlib.sha256(raw).hexdigest(),
}
(here / "rules_manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
