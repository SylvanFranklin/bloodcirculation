#!/usr/bin/env python3
"""Run the opt-in launcher scripts with an isolated desktop and config."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
FIXTURE = ROOT / "tests/fixtures/desktop.json"
CONTENTS = ROOT / "build/bloodcirculation.app/Contents"


def verify(directory, exe, helpers):
    env = dict(os.environ, BLOODCIRCULATION_APPLICATION_SUPPORT=str(directory),
               BLOODCIRCULATION_MANAGED_DISPLAY="both")
    env.pop("BLOODCIRCULATION_CONFIG", None)
    env.pop("BLOODCIRCULATION_BIN", None)
    config = directory / "config.toml"
    config.write_text("""version=1
[[rules]]
bundle_id="org.example.Editor"
action="route"
workspace=3
[[rules]]
bundle_id="org.example.Unopened"
action="route"
workspace=4
""")

    def run(*args):
        return subprocess.check_output(args, text=True, env=env, timeout=7)

    def ctl(*args):
        return run(exe, "ctl", *args)

    homes = helpers / "bloodcirculation-return-apps-home.sh"
    transfer = helpers / "bloodcirculation-workspace-to-next-display.sh"
    proc = subprocess.Popen([exe, "simulate", FIXTURE, "--step"], env=env)
    try:
        deadline = time.monotonic() + 6
        while not (directory / "control.sock").is_socket():
            assert proc.poll() is None and time.monotonic() < deadline
            time.sleep(.015)
        ctl("move-app", "org.example.Editor", "1")
        before = json.loads(ctl("debug"))
        planned = json.loads(run(homes, "--dry-run"))
        assert planned == [{"bundle_id": "org.example.Editor", "workspace": 3, "windows": 2}]
        assert json.loads(ctl("debug")) == before
        assert json.loads(run(homes)) == planned
        assert json.loads(run(homes, "--dry-run")) == []
        ctl("switch", "3")
        assert {w["window"]["window_id"] for w in json.loads(ctl("debug"))["tiles"]
                if w["workspace"] == 3} == {101, 104}
        run(transfer)
        assert json.loads(ctl("status"))["active_workspaces"] == [1, 3]
        ctl("quit")
        assert proc.wait(timeout=7) == 0
        assert json.loads((directory / "parked-windows.json").read_text()) == []
    finally:
        if proc.poll() is None:
            proc.terminate()
            proc.wait(timeout=10)


if __name__ == "__main__":
    for exe, helpers in [(ROOT / "build/bloodcirculation", ROOT / "scripts"),
                         (CONTENTS / "MacOS/bloodcirculation", CONTENTS / "Resources/Actions")]:
        with tempfile.TemporaryDirectory(prefix="bc helpers ", dir="/tmp") as tmp:
            verify(Path(tmp), exe, helpers)
    print("PASS source and bundled app routing, workspace transfer, dry run and restoration")
