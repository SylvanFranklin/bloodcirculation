#!/usr/bin/env python3
"""Exercise the two CLIs only on separate temporary config files and symlinks."""
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import shlex
import stat
import subprocess
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
PORT = ROOT / "build/bloodcirculation"
REF = os.environ.get("REFERENCE", "spaceman")


def execute(exe, folder, command, machine=True):
    args = shlex.split(command)
    key = "SPACEMAN" if exe == REF else "BLOODCIRCULATION"
    cfg = folder / 'config.toml'
    env = {**os.environ, key + "_CONFIG": str(cfg), key + "_APPLICATION_SUPPORT": str(folder)}
    run = subprocess.run([exe, *args, *(["--json"] if machine else [])], text=True,
                         capture_output=True, env=env, timeout=10)
    if run.returncode:
        return run.returncode, run.stderr.strip()
    if machine:
        result = json.loads(run.stdout)
        if "path" in result:
            assert result.pop('path') == str(cfg)
        return 0, result
    return 0, run.stdout.strip()


def compare(left, right, cmd, machine=True, valid=True):
    a = execute(REF, left, cmd, machine)
    b = execute(PORT, right, cmd, machine)
    if valid:
        assert a[0] == b[0] == 0 and a == b, (cmd, a, b)
    else:
        assert a[0] != 0 and b[0] != 0, (cmd, a, b)


def main():
    with TemporaryDirectory() as tmp:
        left, right = (Path(tmp) / x for x in ["reference", "candidate"])
        for folder in [left, right]:
            folder.mkdir()
        for cmd in ["config path", "config check", "config show", "workspaces list", "rules list"]:
            compare(left, right, cmd)
        cases = [
            "config set hud false", "config set hud_position top", "config set layout columns",
            "config set settings.mouse_follows_focus display",
            "config set gaps.outer 16", "config set gaps.inner 12", "config set gaps.top 0",
            "config get gaps.top", "config get gaps.right", "config reset gaps.top", "config reset hud",
            "config set labs.focus_border true", "config set labs.activity true", "config reset labs.activity",
            "config set trackpad_swipe_fingers 4", "config set trackpad_swipe_threshold 40",
            "config set single_window_max_width 800", "config set single_window_max_height 960",
            "rules add --app org.test.a --workspace 1 --windows first",
            "rules add --app org.test.b --float",
            "rules add --app org.test.a --title-contains 'Case — 1' --position 1 --workspace R --windows all",
            "rules add --app=org.test.c --title 'line #1' --ignore",
            "rules add --title-contains='Project' --tile", "rules add --app=org.test.pinned --pin",
            "rules remove 3", "rules remove --app org.test.A", "workspaces assign 7 main",
            "workspaces launch 7 com.apple.Mail", "workspaces clear 7", "workspaces launch 7 --clear",
            "workspaces launch D org.test.macos", "workspaces launch D --clear", "workspaces assign R 'Display 2'",
            "workspaces clear R", "config set gaps.outer 0", "config set pause_on_builtin_display true"
        ]
        for cmd in cases:
            compare(left, right, cmd)
            for check in ('config show', 'workspaces list', 'rules list'):
                compare(left, right, check)
        before = (right/'config.toml').read_bytes()
        invalid = ["config set menu_bar_icon hidden", "config set hud 1", "config set gaps.outer 129",
                   "config set trackpad_swipe_fingers 5", "config set single_window_max_height 7",
                   "config set labs.bogus true", "rules add --app BAD --pin", "rules add --app com.good --tile --float",
                   "rules add --app org.test --float --windows first", "rules remove 0", "workspaces launch 6 -invalid",
                   "workspaces assign 0 main", "workspaces clear AA"]
        for cmd in invalid:
            compare(left, right, cmd, valid=False)
        assert (right / 'config.toml').read_bytes() == before
        for folder in [left, right]:
            (folder / 'config.toml').write_text((ROOT / 'config.example.toml').read_text())
        for cmd in ['config show', 'rules list', 'workspaces list']:
            compare(left, right, cmd)
            compare(left, right, cmd, machine=False)

        file = right / 'config.toml'
        real = right / 'dotfile'
        file.rename(real)
        file.symlink_to(real)
        assert execute(PORT, right, 'config set hud_position top')[0] == 0
        assert file.is_symlink() and '# Spaceman' not in real.read_text()
        assert 'hud_position = "top"' in real.read_text()
        assert stat.S_IMODE(real.stat().st_mode) == 0o600
        # A no-op must leave even the inode and mtime untouched.
        st = real.stat()
        assert execute(PORT, right, 'config set hud_position top')[0] == 0
        assert st.st_ino == real.stat().st_ino and st.st_mtime_ns == real.stat().st_mtime_ns
        with ThreadPoolExecutor(max_workers=4) as pool:
            results = list(pool.map(lambda n: execute(PORT, right, f'rules add --app example.worker{n} --pin'), range(4)))
        assert all(code == 0 for code, _ in results), results
        assert len(execute(PORT, right, 'rules list')[1]['rules']) == 11
        print(f"{len(cases)} compatible edits and queries, {len(invalid)} rejected inputs, symlink and concurrent writes passed")


if __name__ == "__main__":
    main()
