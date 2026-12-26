#!/usr/bin/env python3
"""Render actual AppKit views in an isolated process. No desktop interaction."""
import argparse
import hashlib
import os
from pathlib import Path
import plistlib
import struct
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "build/bloodcirculation.app"
CLI = APP / "Contents/MacOS/bloodcirculation"
PANES = ("general", "layout", "workspaces", "rules", "shortcuts", "activity", "labs",
         "setup", "tour", "arrange", "playground", "updates")
CAPSULES = ("hud", "hud-layouts", "scrub", "overlay", "switcher", "icon")


def run(dest, support):
    dest.mkdir(exist_ok=True, parents=True)
    env = dict(os.environ, BLOODCIRCULATION_APPLICATION_SUPPORT=str(support),
               BLOODCIRCULATION_CONFIG=str(support / "config.toml"))
    with (APP / "Contents/Info.plist").open("rb") as f:
        info = plistlib.load(f)
    assert info["CFBundleName"] == info["CFBundleDisplayName"] == "bloodcirculation"
    assert info["CFBundleURLTypes"][0]["CFBundleURLSchemes"] == ["bloodcirculation"]
    assert info["LSUIElement"] and (CLI.parent / info["CFBundleExecutable"]).is_file()
    version = subprocess.check_output([CLI, "--version"], env=env, text=True).strip()
    assert version == f'bloodcirculation {info["CFBundleShortVersionString"]}'
    subprocess.run(["codesign", "--verify", "--strict", "--deep", APP], check=True)
    seen = {}
    for pane in [*PANES, *("dark-" + p for p in PANES), *CAPSULES]:
        path = dest / (pane + ".png")
        subprocess.run([CLI, "--render", pane, path], check=True, timeout=10, env=env)
        data = path.read_bytes()
        assert data[:8] == b"\x89PNG\r\n\x1a\n" and data[-8:-4] == b"IEND", pane
        w, h = struct.unpack(">II", data[16:24])
        assert 96 <= min(w, h) and len(data) > w * h / 70, (pane, w, h, len(data))
        if pane not in CAPSULES:
            assert (w, h) == (1692, 1304)
        if pane == "icon":
            assert (w, h) == (1024, 1024)
        digest = hashlib.sha256(data).digest()
        assert digest not in seen, (pane, seen.get(digest))
        seen[digest] = pane
    # A bad name must never fall through to a live worker.
    invalid = subprocess.run([CLI, "--render", "missing", dest / "missing.png"],
                             capture_output=True, timeout=10, env=env)
    assert invalid.returncode and not (dest / "missing.png").exists()
    assert not support.exists(), "offscreen rendering touched application state"
    print(f"PASS signed bundle, {len(seen)} distinct offscreen AppKit scenes and isolated state")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="bc-scenes-") as tmp:
        run(args.output or Path(tmp) / "png", Path(tmp) / "support")
