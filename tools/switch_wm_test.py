#!/usr/bin/env python3
"""Run both sides of switch-wm with separate simulated agents and real sockets."""
from contextlib import redirect_stderr, redirect_stdout
from importlib.machinery import SourceFileLoader
from importlib.util import module_from_spec, spec_from_loader
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
CLI = ROOT / "build/bloodcirculation"
FIXTURE = ROOT / "tests/fixtures/desktop.json"
spec = spec_from_loader("switch_wm", SourceFileLoader("switch_wm", str(ROOT / "scripts/switch-wm")))
wm = module_from_spec(spec)
spec.loader.exec_module(wm)
run = wm.run


class SwitchTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix="bc switch ", dir="/tmp")
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        (self.home / "Library/Caches").mkdir(parents=True)
        env = patch.dict(os.environ, HOME=str(self.home))
        env.start()
        self.addCleanup(env.stop)
        for key in list(os.environ):
            if key.startswith(("SPACEMAN_", "BLOODCIRCULATION_")):
                del os.environ[key]
        for name in ("Spaceman", "bloodcirculation"):
            (self.home / "Applications" / f"{name}.app").mkdir(parents=True)
        self.sm = wm.Manager("Spaceman")
        self.bc = wm.Manager("bloodcirculation")
        self.agents = (self.sm, self.bc)
        self.procs = {}
        self.addCleanup(self.stop_agents)
        self.events = []
        self.fail_open = self.permission = None
        for agent in self.agents:
            self.assertTrue(agent.cli.is_relative_to(self.home))
            agent.cli.parent.mkdir(parents=True)
            agent.cli.touch()
            agent.support.mkdir(parents=True, mode=0o700)
        self.source = self.home / "dotfiles.toml"
        self.source.write_text("# keep this comment\nversion=1\n[settings]\nhud=false\n")
        (self.sm.support / "config.toml").symlink_to(self.source)
        self.dest = self.bc.support / "config.toml"
        commands = patch.object(wm, "run", self.command)
        commands.start()
        self.addCleanup(commands.stop)
        self.launch(self.sm)

    def stop_agents(self):
        for proc in self.procs.values():
            if proc.poll() is None:
                proc.terminate()
            proc.wait(timeout=8)

    def launch(self, agent):
        for other, proc in self.procs.items():
            self.assertIsNotNone(proc.poll(), "launched two agents")
            ledger = other.support / "parked-windows.json"
            if ledger.exists():
                self.assertEqual(json.loads(ledger.read_bytes()), [])
        env = dict(os.environ, BLOODCIRCULATION_APPLICATION_SUPPORT=str(agent.support))
        self.procs[agent] = subprocess.Popen([CLI, "simulate", FIXTURE, "--step"], env=env)
        wm.wait_for((agent.support / "control.sock").is_socket, "test agent")
        self.assertEqual(agent.status()["mode"], "automatic")

    def command(self, path, *args, **env):
        # Never open a real app, inspect real processes or address a live socket.
        if path == "/bin/ps":
            return "\n".join(str(a.cli) + "-agent" for a, p in self.procs.items() if p.poll() is None)
        if path == "/usr/bin/codesign":
            self.assertIn(args[-1], [a.app for a in self.agents])
            return ""
        if path == "/usr/bin/open":
            agent = next(a for a in self.agents if a.app == args[-1])
            self.events.append((agent.name, "open"))
            if agent == self.fail_open:
                raise RuntimeError("launch failed")
            self.launch(agent)
            if agent == self.bc and self.permission:
                agent.ctl("pause")
            return ""
        agent = next(a for a in self.agents if a.cli == path)
        if args[0] == "ctl" and args[1] not in ("status", "settings"):
            self.events.append((agent.name, args[1]))
        if agent == self.bc and self.permission:
            if args == ("ctl", "settings"):
                return '{"accessibility":false}'
            if args == ("ctl", "open-accessibility"):
                if self.permission == "cancel":
                    raise KeyboardInterrupt
                self.permission = None
        return run(CLI, *args, BLOODCIRCULATION_APPLICATION_SUPPORT=str(agent.support), **env)

    def switch(self, *args):
        output = io.StringIO()
        with patch.object(sys, "argv", ["switch-wm", *args]), redirect_stdout(output), redirect_stderr(output):
            wm.main()
        return output.getvalue()

    def test_round_trip(self):
        original = self.source.read_bytes()
        self.sm.ctl("switch 3")
        original_workspaces = self.sm.status()["active_workspaces"]
        self.assertTrue(json.loads((self.sm.support / "parked-windows.json").read_bytes()))
        self.events.clear()
        self.assertIn("Spaceman: automatic", self.switch("status"))
        self.assertIn("Would copy", self.switch("blood", "--dry-run"))
        self.assertFalse(self.dest.exists())
        self.assertEqual(self.events, [])
        self.switch("blood")
        self.assertEqual(self.events, [("Spaceman", "pause"), ("Spaceman", "quit"),
                                       ("bloodcirculation", "open")])
        self.assertEqual(self.dest.read_bytes(), original)
        self.assertFalse(self.dest.samefile(self.source))
        self.assertEqual(self.dest.stat().st_mode & 0o777, 0o600)
        self.assertEqual(self.bc.status()["active_workspaces"], [1, 6])
        self.events.clear()
        self.switch("bloodcirculation")
        self.assertEqual(self.events, [])
        self.bc.ctl("switch 3")
        self.dest.write_text("version=1\n# changes during trial\n")
        self.switch("spaceman")
        self.assertEqual(self.sm.status()["mode"], "automatic")
        self.assertEqual(self.sm.status()["active_workspaces"], original_workspaces)
        self.assertEqual(self.source.read_bytes(), original)
        self.assertTrue((self.sm.support / "config.toml").is_symlink())
        self.source.write_bytes(original + b"# newer\n")
        self.switch("toggle")
        self.assertEqual(self.dest.read_bytes(), self.source.read_bytes())
        backup, = self.dest.parent.glob("config.toml.*.bak")
        self.assertIn("changes during trial", backup.read_text())
        self.switch("toggle")
        self.assertEqual(self.sm.status()["mode"], "automatic")

    def test_preflight_protects_running_manager(self):
        self.dest.symlink_to(self.source)
        with self.assertRaisesRegex(RuntimeError, "separate"):
            self.switch("blood")
        self.dest.unlink()
        self.source.write_text("not valid TOML")
        with self.assertRaises(RuntimeError):
            self.switch("blood")
        self.assertFalse(self.dest.exists())
        self.assertEqual(self.events, [])

    def test_failed_launch_returns_to_spaceman(self):
        self.fail_open = self.bc
        with self.assertRaisesRegex(RuntimeError, "launch failed"):
            self.switch("blood")
        self.assertEqual(self.sm.status()["mode"], "automatic")
        self.assertIsNone(self.bc.status())

    def test_failed_return_restarts_bloodcirculation(self):
        self.switch("blood")
        self.fail_open = self.sm
        with self.assertRaisesRegex(RuntimeError, "launch failed"):
            self.switch("spaceman")
        self.assertIsNone(self.sm.status())
        self.assertEqual(self.bc.status()["mode"], "automatic")

    def test_unresponsive_agent_blocks_switch(self):
        sock = self.sm.support / "control.sock"
        moved = sock.rename(sock.with_suffix(".offline"))
        try:
            with self.assertRaisesRegex(RuntimeError, "unreachable"):
                self.switch("blood")
            self.assertEqual(self.events, [])
            self.assertFalse(self.dest.exists())
        finally:
            moved.rename(sock)

    def test_pending_recovery_blocks_quit_and_launch(self):
        self.sm.ctl("pause")
        self.events.clear()
        ledger = self.sm.support / "parked-windows.json"
        ledger.write_text("[{}]")
        with self.assertRaisesRegex(RuntimeError, "unrestored windows"):
            self.switch("blood")
        self.assertEqual(self.events, [])
        self.assertEqual(ledger.read_text(), "[{}]")

    def test_first_run(self):
        self.permission = "grant"
        self.switch("blood")
        self.assertEqual(self.events[-2:], [("bloodcirculation", "open-accessibility"),
                                            ("bloodcirculation", "resume")])
        self.assertEqual(self.bc.status()["mode"], "automatic")

    def test_cancel_permission_returns_to_spaceman(self):
        self.permission = "cancel"
        with self.assertRaises(KeyboardInterrupt):
            self.switch("blood")
        self.assertEqual(self.sm.status()["mode"], "automatic")
        self.assertIsNone(self.bc.status())


if __name__ == "__main__":
    unittest.main()
