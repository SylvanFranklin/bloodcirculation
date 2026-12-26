#!/usr/bin/env python3
"""Compare synthetic command sequences to Spaceman 0.3.11's fake backend.

The reference is a compact projection of RuntimeDebug captured after the
initial observation and every WorkerCommand. Launch a fresh simulated server
per trace. No custom shortcuts, AX calls, or live agent socket are used.
"""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
EXE = ROOT / "build/bloodcirculation"
FIXTURE = ROOT / "tests/fixtures/actions.jsonl"
APP = {"pid": 1, "launched_at": 1}


def desktop(n, focus):
    displays = []
    for i, name in enumerate(("Main", "Secondary")):
        bounds = dict(x=1000*i, y=0, width=1000, height=800)
        display = dict(id=name.lower()+"-id", name=name, frame=bounds, is_main=i == 0)
        displays.append(dict(display=display, bounds=bounds))
    windows = []
    for i in range(1, n+1):
        frame = dict(x=50 if i <= n//2 else 1050, y=20, width=400, height=300)
        windows.append(dict(id=dict(app=APP, window_id=i), frame=frame))
    sample = dict(id=APP, bundle="com.example.Benchmark", windows=windows, focused=focus)
    return dict(screens=displays, apps=[sample], frontmost=APP,
                focused=dict(app=APP, window_id=focus))


def compact(debug):
    def window(w):
        if w is None:
            return None
        assert w["app"] == APP
        return w["window_id"]

    def frame(f):
        return [f[k] for k in ("x", "y", "width", "height")] if f else None

    assert debug["frontmost"] == APP
    assert not debug["parking_exempt"]
    assert debug["active_workspaces"] == [s["workspace"] for s in debug["displays"]]
    return dict(focus=window(debug["focused"]),
                targets=[window(debug["targets"][d]) for d in ("left", "down", "up", "right")],
                screens=[[s["workspace"], s["axis"], s["fullscreen_layout"],
                          [frame(f) for f in s["layout"]]] for s in debug["displays"]],
                tiles=sorted([window(t["window"]), t["workspace"], frame(t["frame"])]
                             for t in debug["tiles"]),
                floats=sorted([window(t["window"]), t["workspace"], frame(t["parked_original_frame"])]
                              for t in debug["floating"]))


def check(spec, folder):
    env = dict(os.environ, BLOODCIRCULATION_APPLICATION_SUPPORT=str(folder))
    env.pop("BLOODCIRCULATION_CONFIG", None)
    path = folder / "desktop.json"
    path.write_text(json.dumps(desktop(spec["n"], spec["focus"])))
    (folder / "config.toml").write_text(spec.get("config", "version=1\n"))

    def ctl(line):
        return subprocess.run([EXE, "ctl", *line.split()], capture_output=True, text=True,
                              env=env, timeout=6)

    proc = subprocess.Popen([EXE, "simulate", path], env=env)
    try:
        deadline = time.monotonic() + 5
        while not (folder / "control.sock").is_socket():
            assert proc.poll() is None and time.monotonic() < deadline
            time.sleep(.01)
        expected = {}
        for index, entry in enumerate(spec["steps"]):
            action = entry.get("command")
            if action:
                response = ctl(action)
                assert (response.returncode == 0) == entry.get("ok", True), (action, response.stderr)
            reply = ctl("debug")
            assert not reply.returncode, reply.stderr
            actual = compact(json.loads(reply.stdout))
            # Only changed fields are repeated in each step of the fixture.
            expected.update(entry["state"])
            for key, value in actual.items():
                assert expected[key] == value, (index, action, key, expected[key], value)
    finally:
        if proc.poll() is None:
            ctl("quit")
        try:
            assert proc.wait(timeout=6) == 0
        except subprocess.TimeoutExpired:
            proc.terminate()
            proc.wait(timeout=3)
            raise


def main():
    total = 0
    for index, line in enumerate(FIXTURE.read_text().splitlines(), 1):
        spec = json.loads(line)
        with tempfile.TemporaryDirectory(prefix="bc-actions-") as tmp:
            try:
                check(spec, Path(tmp))
            except Exception as error:
                raise AssertionError(f"failed trace {index}") from error
        total += len(spec["steps"])
    print(f"{index} command traces matched across {total} states")


if __name__ == "__main__":
    main()
