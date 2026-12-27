#!/usr/bin/env python3
"""Drive two processes through the production socket on an isolated desktop."""
import argparse
import json
import os
import signal
import socket
import stat
import subprocess
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BIN = ROOT / "build/bloodcirculation"
FIXTURE = ROOT / "tests/fixtures/desktop.json"


def wait_until(check, seconds=6):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if check():
            return
        time.sleep(.025)
    raise AssertionError("agent condition timed out")


def integration(directory, mode):
    env = dict(os.environ, BLOODCIRCULATION_APPLICATION_SUPPORT=str(directory),
               BLOODCIRCULATION_MANAGED_DISPLAY="both")
    env.pop("BLOODCIRCULATION_CONFIG", None)
    sock = directory / "control.sock"
    ledger = directory / "parked-windows.json"
    path = directory / "config.toml"
    path.write_text("version=1\n[labs]\nscratchpad=true\n")
    proc = None

    def cli(*args, ok=True):
        result = subprocess.run([BIN, *args], capture_output=True, text=True, env=env, timeout=10)
        assert (result.returncode == 0) == ok, (args, result.stderr)
        return (result.stdout if ok else result.stderr).strip()

    def ctl(command, **kw):
        return cli("ctl", *command.split(), **kw)

    def query(command):
        return json.loads(ctl(command))

    def start():
        nonlocal proc
        exe = BIN.with_name("bloodcirculation-agent") if BIN.parent.name == "MacOS" else BIN
        proc = subprocess.Popen([exe, mode, FIXTURE], env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        wait_until(lambda: sock.is_socket() or proc.poll() is not None)
        assert proc.poll() is None, proc.communicate()
        assert query("status")["mode"] == "automatic"

    def stop():
        assert proc.wait(timeout=8) == 0, proc.communicate()
        assert not sock.exists()
        assert json.loads(ledger.read_text()) == []

    def raw(line):
        with socket.socket(socket.AF_UNIX) as client:
            client.settimeout(2)
            client.connect(str(sock))
            client.sendall(line)
            client.shutdown(socket.SHUT_WR)
            result = b""
            while data := client.recv(8192):
                result += data
        return result

    try:
        start()
        assert stat.S_IMODE(directory.stat().st_mode) == 0o700
        for p in [sock, directory / "control.lock", directory / "journal.jsonl"]:
            assert stat.S_IMODE(p.stat().st_mode) == 0o600
        assert "already running" in cli("simulate", FIXTURE, ok=False)
        assert query("status")["active_workspaces"] == [1, 6]
        assert len(query("debug")["tiles"]) == 4
        assert raw(b"\xff\n").startswith(b"error\n")
        assert raw(b"status").startswith(b"error\n")
        assert raw(b"z" * 4096 + b"\n").startswith(b"error\n")
        with socket.socket(socket.AF_UNIX) as stalled, ThreadPoolExecutor(3) as pool:
            stalled.connect(str(sock))
            replies = list(pool.map(query, ["status", "debug", "settings"]))
            assert replies[2]["automatic"] and len(replies[1]["tiles"]) == 4
        assert cli("open", "bloodcirculation://labs/swipe-scrub").endswith("labs/swipe-scrub")
        for link in ("file:///example", "bloodcirculation://settings/%2F"):
            cli("open", link, ok=False)
        assert "scratchpad=true" in path.read_text()
        for c in ["layout", "resize shrink", "resize grow", "balance", "fullscreen", "focus next",
                  "fullscreen", "pin", "pin", "float", "scratchpad mark", "scratchpad toggle",
                  "scratchpad mark", "switch-target 1 --window 101", "move 3 --follow"]:
            ctl(c)
        assert query("status")["active_workspaces"] == [3, 6]
        assert len(json.loads(ledger.read_text())) == 2
        ctl("move-workspace next")
        assert query("status")["active_workspaces"] == [1, 3]
        assert 'monitor = "secondary"' in path.read_text() and "scratchpad=true" in path.read_text()
        ctl("move-app org.example.Editor 4")
        ctl("switch 4")
        assert sum(w["workspace"] == 4 for w in query("debug")["tiles"]) == 2
        ctl("wrong")
        ctl("pause")
        wait_until(lambda: query("status")["mode"] == "paused")
        assert json.loads(ledger.read_text()) == []
        assert "paused" in ctl("switch 2", ok=False)
        cli("config", "set", "hud", "false")
        wait_until(lambda: not query("settings")["hud"])
        ctl("resume")
        ctl("switch 5")
        assert ledger.stat().st_mode & 0o777 == 0o600
        ctl("restart")
        stop()
        start()
        assert 5 in query("status")["active_workspaces"]
        assert not query("settings")["hud"]
        ctl("switch 1")
        proc.send_signal(signal.SIGTERM)
        stop()
        events = [json.loads(x)["kind"] for x in (directory / "journal.jsonl").read_text().splitlines()]
        assert events.count("start") == events.count("stop") == 2 and "marked_wrong" in events
        summary = cli("doctor", "1")
        assert "Agent starts: 2, clean stops: 2" in summary and "Marked wrong by hand" in summary, summary
        assert "Window restorations:" in summary and "Last known arrangement: active" in summary, summary
        assert "unreadable lines" not in summary and "event_tap_timeout: 0" in summary, summary
        assert "positive integer" in cli("doctor", "0", ok=False)
        for p in directory.glob("*.json*"):
            assert stat.S_IMODE(p.stat().st_mode) == 0o600
        p = json.loads(FIXTURE.read_text())["apps"][0]["windows"][0]
        ledger.write_text(json.dumps([[p["id"], p["frame"]], False, [p["id"], p["frame"]]]))
        start()
        assert len(json.loads((directory / "parked-windows.corrupt.json").read_text())["entries"]) == 2
        ctl("quit")
        stop()
        ledger.write_text("unknown-format")
        assert "untouched" in cli("simulate", FIXTURE, ok=False)
        assert ledger.read_text() == "unknown-format"
        print("PASS agent lifecycle, socket isolation, recovery, configuration, navigation and journal")
    finally:
        if proc and proc.poll() is None:
            proc.terminate()
            proc.wait(timeout=10)


def transitions(directory, mode):
    """A synthetic overview blocks focused actions but keeps the socket responsive."""
    env = dict(os.environ, BLOODCIRCULATION_APPLICATION_SUPPORT=str(directory),
               BLOODCIRCULATION_MANAGED_DISPLAY="both")
    env.pop("BLOODCIRCULATION_CONFIG", None)
    sock = directory / "control.sock"
    desktop = directory / "desktop.json"
    (directory / "config.toml").write_text("version=1\n")

    def overview(value):
        scan = json.loads(FIXTURE.read_text())
        scan["overview"] = value
        tmp = desktop.with_suffix(".tmp")
        tmp.write_text(json.dumps(scan))
        tmp.replace(desktop)

    def submit(command):
        return subprocess.Popen([BIN, "ctl", *command.split()], env=env, text=True,
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE)

    def receive(client, error=None):
        output, diagnostic = client.communicate(timeout=8)
        if error:
            assert client.returncode and error in diagnostic, (output, diagnostic)
        else:
            assert client.returncode == 0, diagnostic
        return output

    def status():
        return json.loads(receive(submit("status")))

    def queue(command):
        client = submit(command)
        time.sleep(.09)
        assert client.poll() is None and status()["busy"], command
        return client

    overview(True)
    exe = BIN.with_name("bloodcirculation-agent") if BIN.parent.name == "MacOS" else BIN
    proc = subprocess.Popen([exe, mode, desktop], env=env)
    try:
        wait_until(sock.is_socket)
        wait_until(lambda: status()["busy"])
        one, two = queue("focus next"), queue("float")
        overview(False)
        receive(one)
        receive(two)
        debug = json.loads(receive(submit("debug")))
        assert debug["focused"]["window_id"] != 101, debug
        assert debug["floating"][0]["window"] == debug["focused"], debug
        overview(True)
        wait_until(lambda: status()["busy"])
        if mode == "simulate":
            receive(queue("resize shrink"), error="desktop transition timed out")
        waiting = queue("move-workspace next")
        receive(submit("pause"))
        receive(waiting, error="paused or stopping")
        wait_until(lambda: status()["mode"] == "paused")
        receive(submit("resume"))
        wait_until(lambda: status()["busy"])
        waiting = queue("fullscreen")
        receive(submit("quit"))
        receive(waiting, error="paused or stopping")
        assert proc.wait(timeout=8) == 0
        assert not sock.exists()
        print("PASS queued focus actions, resume order, deadlines and cancellation")
    finally:
        if proc.poll() is None:
            proc.terminate()
            proc.wait(timeout=10)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--appkit", action="store_true", help="Run the worker on its production pthread under AppKit")
    parser.add_argument("--bundle", action="store_true", help="Use signed bundle executables")
    args = parser.parse_args()
    if args.bundle:
        BIN = ROOT / "build/bloodcirculation.app/Contents/MacOS/bloodcirculation"
    with tempfile.TemporaryDirectory(prefix="bc-test-", dir="/tmp") as tmp:
        integration(Path(tmp), "--test-host" if args.appkit else "simulate")
    with tempfile.TemporaryDirectory(prefix="bc-move-", dir="/tmp") as tmp:
        transitions(Path(tmp), "--test-host" if args.appkit else "simulate")
