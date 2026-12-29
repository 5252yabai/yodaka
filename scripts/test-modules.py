#!/usr/bin/env python3
"""Exercise the real build plugin and Swift access control in an isolated copy."""
from pathlib import Path
import shutil
import subprocess
import tempfile


def build(*errors):
    result = subprocess.run(["swift", "build"], cwd=project, text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if (result.returncode == 0) != (not errors) or any(e not in result.stdout for e in errors):
        raise SystemExit(f"Expected {errors or 'success'}\n{result.stdout}")
    print("OK", ", ".join(errors) or "valid build", flush=True)


def probe(source, code, *errors):
    path = project / "src" / source
    original = path.read_text() if path.exists() else None
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text((original or "") + code + "\n")
    build(*errors)
    if original is None:
        path.unlink()
    else:
        path.write_text(original)


root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory() as directory:
    project = Path(directory)
    for name in ("Plugins", "src", "Tests"):
        shutil.copytree(root / name, project / name)
    shutil.copy(root / "Package.swift", project)
    (project / "scripts").mkdir()
    shutil.copy(root / "scripts/check-module.swift", project / "scripts")

    probe("App/Probe.swift", '@preconcurrency import Interaction\n// public import Targeting\nlet sample = "import Targeting"')
    probe("App/Probe.swift", "#if false\nimport struct Targeting.Hint\n#endif",
          "Probe.swift:2:15: error: [YDK001] Yodaka cannot import Targeting")
    probe("Targeting/Probe.swift", "import Scrolling\nimport Interaction",
          "[YDK001] Targeting cannot import Scrolling", "[YDK001] Targeting cannot import Interaction")
    probe("Scrolling/Probe.swift", "import Targeting", "[YDK001] Scrolling cannot import Targeting")
    probe("Keyboard/Probe.swift", "import AppKit", "[YDK001] Keyboard cannot import AppKit")
    probe("App/Probe.swift", "@testable import Interaction\n@_exported import Keyboard",
          "Probe.swift:1:11: error: [YDK002]", "Probe.swift:2:12: error: [YDK002]")
    probe("Interaction/Interface.swift", "package import Keyboard", "[YDK002]")
    probe("Interaction/Details/Probe.swift", "package import Targeting\npublic import Keyboard",
          "Probe.swift:1:9: error: [YDK002]", "Probe.swift:2:8: error: [YDK002]")
    probe("Interaction/Details/Probe.swift", "package struct Selection {}\npublic struct Description {}")
    probe("App/Interface.swift", "package struct Selection {}")
    probe("Interaction/Interface.swift", "package struct Selection { package let point: CGPoint }")
    probe("Interaction/Interface.swift", "package struct Selection { package let hint: Hint }",
          "property cannot be declared package because its type uses an internal type")
    probe("Interaction/Probe.swift", "import Targeting\nfunc inspect(_ h: Hint) { _ = h.element }",
          "'element' is inaccessible due to 'internal' protection level")
    build()
