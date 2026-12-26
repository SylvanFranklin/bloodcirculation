#!/usr/bin/env python3
"""Verify the local ZIP, command link, safe upgrades and failure recovery."""
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import time
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "packaging"))
import install


def running_check(home, app, link, bundle):
    # Run the actual installed binary, with only a simulated desktop. An
    # upgrade during use would invalidate the agent's code signature.
    with tempfile.TemporaryDirectory(dir="/tmp", prefix="bc-install-") as support:
        env = dict(os.environ, BLOODCIRCULATION_APPLICATION_SUPPORT=support)
        env.pop("BLOODCIRCULATION_CONFIG", None)
        exe = app / "Contents/MacOS/bloodcirculation-agent"
        proc = subprocess.Popen([exe, "simulate", ROOT / "tests/fixtures/desktop.json", "--step"], env=env)
        try:
            until = time.monotonic() + 8
            while not (Path(support) / "control.sock").is_socket():
                assert proc.poll() is None and time.monotonic() < until
                time.sleep(.02)
            subprocess.run([link, "ctl", "status"], env=env, stdout=subprocess.PIPE, timeout=5, check=True)
            try:
                install.install(home, bundle)
                raise AssertionError("running agent replaced")
            except ValueError as error:
                assert "Quit the running" in str(error)
            subprocess.run([link, "ctl", "quit"], env=env, stdout=subprocess.PIPE, timeout=5, check=True)
            assert proc.wait(timeout=6) == 0
        finally:
            if proc.poll() is None:
                proc.terminate()
                proc.wait(timeout=5)


def check(tmp):
    src = tmp / "Extracted app"
    subprocess.run(["/usr/bin/ditto", "-xk", ROOT / "build/bloodcirculation.zip", src], check=True)
    bundle = src / "bloodcirculation.app"
    version = install.verify(bundle)
    for path in (bundle / "Contents/MacOS/bloodcirculation-agent", bundle / "Contents/MacOS/bloodcirculation",
                 bundle / "Contents/Frameworks/libCirculation.dylib"):
        out = subprocess.check_output(["xcrun", "vtool", "-show-build", path], text=True)
        assert "minos 14.0" in out, out
    subprocess.run([bundle / "Contents/MacOS/bloodcirculation", "--render", "hud", tmp / "hud.png"], check=True)
    assert (tmp / "hud.png").stat().st_size > 3000

    home = tmp / "Test Home"
    command = home / ".local/bin/bloodcirculation"
    command.parent.mkdir(parents=True)
    command.write_text("unrelated")
    try:
        install.install(home, bundle)
        raise AssertionError("unrelated command was replaced")
    except ValueError:
        assert command.read_text() == "unrelated"
    command.unlink()
    other = home / "Applications" / bundle.name
    (other / "Contents").mkdir(parents=True)
    info = other / "Contents/Info.plist"
    info.write_bytes(plistlib.dumps({"CFBundleIdentifier": "org.example.Unrelated"}))
    try:
        install.install(home, bundle)
        raise AssertionError("unrelated application replaced")
    except ValueError:
        assert plistlib.loads(info.read_bytes())["CFBundleIdentifier"] == "org.example.Unrelated"
    other.rename(other.with_name("Unrelated.app"))
    actual, app, link = install.install(home, bundle)
    assert version == actual
    assert subprocess.check_output([link, "--version"], text=True).strip() == f"bloodcirculation {version}"
    running_check(home, app, link, bundle)
    old_inode = app.stat().st_ino
    with patch.object(install, "verify", side_effect=[version, ValueError("deliberate failure")]):
        try:
            install.install(home, bundle)
            raise AssertionError("late validation failure was ignored")
        except ValueError as error:
            assert "deliberate failure" in str(error)
    assert app.stat().st_ino == old_inode and link.exists()
    assert install.verify(app) == version
    assert install.install(home, bundle) == (actual, app, link)
    assert not list(app.parent.glob(".bloodcirculation-*"))
    assert not (home / "Library").exists()
    print("PASS archive, deployment targets, signatures, HUD render, isolated install, running agent, rollback and reinstall")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="bc package ", dir=ROOT / "build") as tmp:
        check(Path(tmp))
