#!/usr/bin/env python3
"""Install the verified app and a per-user command without starting it."""
import argparse
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile

NAME = "bloodcirculation"
ID = "local.sylvan.bloodcirculation"
SOURCE = Path(__file__).resolve().parents[1] / "build" / (NAME + ".app")


def identity(app):
    if app.is_symlink() or not app.is_dir():
        raise ValueError(f"Refusing to replace {app}")
    with (app / "Contents/Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    if info.get("CFBundleIdentifier") != ID or info.get("CFBundleExecutable") != NAME + "-agent":
        raise ValueError(f"Another application already occupies {app}")
    return info["CFBundleShortVersionString"]


def verify(app):
    version = identity(app)
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", app], check=True)
    command = app / "Contents/MacOS" / NAME
    actual = subprocess.check_output([command, "--version"], text=True, timeout=10).strip()
    if actual != f"{NAME} {version}":
        raise ValueError("Executable version does not match the bundle")
    return version


def install(home, source=SOURCE):
    home = home.expanduser().resolve(strict=True)
    apps = home / "Applications"
    app = apps / (NAME + ".app")
    link = home / ".local/bin" / NAME
    target = app / "Contents/MacOS" / NAME
    if os.path.lexists(app):
        identity(app)
        processes = subprocess.check_output(["/bin/ps", "-ax", "-o", "comm="], text=True)
        if str(target) + "-agent" in processes.splitlines():
            raise ValueError("Quit the running bloodcirculation app before installing")
    if os.path.lexists(link) and (not link.is_symlink() or link.resolve() != target.resolve()):
        raise ValueError(f"Refusing to overwrite the existing command at {link}")
    apps.mkdir(exist_ok=True)
    link.parent.mkdir(parents=True, exist_ok=True)
    # Keeping both directories on the destination volume lets us rename
    # the previous app back if signature or command verification fails.
    stage = Path(tempfile.mkdtemp(prefix=".bloodcirculation-", dir=apps))
    new, old = stage / app.name, stage / "previous.app"
    replaced = linked = False
    try:
        subprocess.run(["/usr/bin/ditto", source, new], check=True)
        verify(new)
        if app.exists():
            app.rename(old)
        new.rename(app)
        replaced = True
        if not link.is_symlink():
            link.symlink_to(target)
            linked = True
        version = verify(app)
        if not link.samefile(target):
            raise ValueError(f"Command does not point at {target}")
    except BaseException:
        if linked:
            link.unlink()
        if replaced:
            app.rename(new)
        if old.exists():
            old.rename(app)
        shutil.rmtree(stage)
        raise
    shutil.rmtree(stage)
    return version, app, link


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--home", type=Path, default=Path.home())
    try:
        version, app, link = install(parser.parse_args().home)
    except (OSError, ValueError, subprocess.SubprocessError, plistlib.InvalidFileException) as error:
        raise SystemExit(str(error))
    print(f"Installed {NAME} {version} at {app}\nCommand linked at {link}\nThe app has not been started.")
