#!/usr/bin/env python3
"""Compare synthetic command sequences to Spaceman 0.3.11's fake backend.

Record RuntimeDebug after the first observation and every WorkerCommand.
Check every field in extended mode and a compact subset in the smoke tests.
Each trace starts its own simulator. No user shortcuts, AX or live sockets.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor
import gzip
import json
import os
from pathlib import Path
import socket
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
    if not focus:
        return dict(screens=displays, apps=[sample])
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


def send(path, command):
    # The path can exist very briefly between bind() and listen(). Only
    # retry connect, never retry a command after it could have taken effect.
    with socket.socket(socket.AF_UNIX) as sock:
        sock.settimeout(6)
        for _ in range(25):
            try:
                sock.connect(str(path))
                break
            except ConnectionRefusedError:
                time.sleep(.01)
        else:
            raise TimeoutError("agent did not start listening")
        sock.sendall((command+"\n").encode())
        with sock.makefile() as file:
            status = file.readline()
            assert status in ("ok\n", "error\n"), (command, status)
            return status == "ok\n", file.read()


def canonical(debug):
    # RuntimeDebug enumerates two unordered collections of physical windows.
    state = dict(debug)
    for key in ("tiles", "floating"):
        state[key] = sorted(state[key], key=lambda row: row["window"]["window_id"])
    return state


def compare_full(spec, path):
    for i, expected in enumerate(spec["expected"]):
        command = spec["commands"][i-1] if i else None
        if command:
            success, message = send(path, command)
            assert success == expected["successful"], (i, command, message)
        ok, text = send(path, "debug")
        assert ok, text
        actual = canonical(json.loads(text))
        if command:
            actual["successful"] = success
        reference = canonical(expected)
        for key in sorted(reference.keys() | actual.keys()):
            assert reference[key] == actual[key], (i, command, key, reference[key], actual[key])
    assert len(spec["expected"]) == len(spec["commands"]) + 1


def check(spec, folder):
    env = dict(os.environ, BLOODCIRCULATION_APPLICATION_SUPPORT=str(folder))
    env.pop("BLOODCIRCULATION_CONFIG", None)
    env["BLOODCIRCULATION_MANAGED_DISPLAY"] = spec.get("scope", "both")
    path = folder / "desktop.json"
    path.write_text(json.dumps(spec.get("desktop") or desktop(spec["n"], spec["focus"])))
    (folder / "config.toml").write_text(spec.get("config", "version=1\n"))

    def ctl(line):
        return subprocess.run([EXE, "ctl", *line.split()], capture_output=True, text=True,
                              env=env, timeout=6)

    proc = subprocess.Popen([EXE, "simulate", path, "--step"], env=env)
    try:
        deadline = time.monotonic() + 5
        while not (folder / "control.sock").is_socket():
            assert proc.poll() is None and time.monotonic() < deadline
            time.sleep(.01)
        if "expected" in spec:
            compare_full(spec, folder / "control.sock")
            return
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
        try:
            if proc.poll() is None:
                if "expected" in spec:
                    send(folder / "control.sock", "quit")
                else:
                    ctl("quit")
            assert proc.wait(timeout=6) == 0
        finally:
            if proc.poll() is None:
                proc.terminate()
                proc.wait(timeout=3)


def verify(item):
    index, line = item
    spec = json.loads(line)
    with tempfile.TemporaryDirectory(prefix="bc-actions-") as tmp:
        try:
            check(spec, Path(tmp))
        except Exception as error:
            raise AssertionError(f"failed trace {spec.get('name', index)}") from error
    return len(spec["expected"] if "expected" in spec else spec["steps"])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--extended", action="store_true",
                        help="check every debug field and command across all recorded traces")
    parser.add_argument("-j", "--jobs", type=int, choices=range(1, 5), default=2,
                        help="maximum concurrent simulated desktops (default 2)")
    args = parser.parse_args()
    if args.extended:
        with gzip.open(FIXTURE.with_name("reference.jsonl.gz"), "rt") as source:
            lines = list(source)
    else:
        lines = FIXTURE.read_text().splitlines()
    with ThreadPoolExecutor(max_workers=args.jobs) as workers:
        total = sum(workers.map(verify, enumerate(lines, 1)))
    print(f"{len(lines)} command traces matched across {total} states")


if __name__ == "__main__":
    main()
