#!/usr/bin/env python3
"""Independently check the recorded answers against a local Spaceman 0.3.11 tree.

Only this optional test builds Spaceman. No Rust toolchain is used by the app.
The test copies the upstream library to a temporary directory and runs only
the named FakeBackend tests. It does not open either app or use Accessibility.
"""
import argparse
import gzip
import json
import os
from pathlib import Path
import re
import shutil
import statistics
import subprocess
import tempfile
import tomllib

from actions import EXE, ROOT, canonical

PATCH = ROOT / "tests/spaceman-0.3.11.patch"
RECORDS = ROOT / "tests/fixtures/reference.jsonl.gz"
PREFIX = "app::tests::benchmarks::"


def build(source, tmp, env, offline):
    manifest = (source / "Cargo.toml").read_text()
    meta = tomllib.loads(manifest)["package"]
    if (meta["name"], meta["version"]) != ("spaceman", "0.3.11"):
        raise ValueError("Use the Spaceman v0.3.11 source tree")
    for name in ("src", "fixtures", "native"):
        shutil.copytree(source / name, tmp / name)
    for name in ("Cargo.lock", "LICENSE", "config.example.toml", "build.rs",
                 "app/update-requirement.txt"):
        (tmp / name).parent.mkdir(exist_ok=True)
        shutil.copyfile(source / name, tmp / name)
    # The Rune GUI and its vendor patches are separate from the library under test.
    manifest = manifest.split("[patch.crates-io]")[0].replace('members = ["agent"]', 'members = []')
    (tmp / "Cargo.toml").write_text(manifest)
    subprocess.run(["git", "apply", "--no-index", PATCH], cwd=tmp, check=True)
    cmd = ["cargo", "test", "--release", "--lib", "--no-run", "-j1", "--message-format=json"]
    if offline:
        cmd.append("--offline")
    proc = subprocess.run(cmd, env=env, cwd=tmp, stdout=subprocess.PIPE, text=True)
    programs = []
    for line in proc.stdout.splitlines():
        row = json.loads(line)
        if row.get("reason") == "compiler-message":
            print(row["message"]["rendered"])
        if row.get("executable") and row.get("profile", {}).get("test"):
            programs.append(row["executable"])
    proc.check_returncode()
    exe, = programs
    return exe


def test(exe, tmp, env, name, benchmark=False):
    cmd = [exe, PREFIX + name, "--exact", "--nocapture"]
    if benchmark:
        cmd.append("--ignored")
    # Keep diagnostics out of the measured process's stdout pipe.
    with (tmp / "diagnostics.log").open("w") as log:
        proc = subprocess.run(cmd, env=env, cwd=tmp, stderr=log, stdout=subprocess.PIPE,
                              text=True, timeout=300)
    if proc.returncode or "1 passed" not in proc.stdout:
        raise RuntimeError(proc.stdout[-800:] + (tmp / "diagnostics.log").read_text()[-800:])
    return dict(re.findall(r"^METRIC ([a-z_]+)=([0-9.]+)", proc.stdout, re.M))


def verify(exe, tmp, env):
    src, dest = tmp / "input.jsonl", tmp / "result.jsonl"
    with gzip.open(RECORDS, "rt") as rows, src.open("w") as output:
        for line in rows:
            case = json.loads(line)
            del case["expected"]
            print(json.dumps(case), file=output)
    test(exe, tmp, dict(env, TRACE_INPUT=str(src), TRACE_OUTPUT=str(dest)), "differential_reference_actions")
    states, count = 0, 0
    with gzip.open(RECORDS, "rt") as rows, dest.open() as output:
        for line, result in zip(rows, output, strict=True):
            case = json.loads(line)
            for step, (old, new) in enumerate(zip(case["expected"], json.loads(result), strict=True)):
                if canonical(old) != canonical(new):
                    fields = [k for k in old.keys() | new.keys() if canonical(old).get(k) != canonical(new).get(k)]
                    raise ValueError(f"Reference mismatch in {case['name']} at {step}, fields {fields}")
                states += 1
            count += 1
    print(f"Upstream FakeBackend reproduced {count} traces and {states} states", flush=True)


def cycles(exe, tmp, env, rounds, report):
    def upstream():
        row = test(exe, tmp, env, "benchmark_dual_display_steady_state_256_windows", True)
        if row["snapshot_calls"] != "910":
            raise ValueError(row)
        arrival = test(exe, tmp, env, "measure_visible_arrival", True)
        return {"steady_ns": round(1000 * float(row["steady_state_cycle_us"])),
                "arrival_ns": int(arrival["arrival_ns"])}

    def candidate():
        def bench(*flags):
            return json.loads(subprocess.check_output([EXE, "bench", *flags], env=env))["median_ns"]
        return {"steady_ns": bench(), "reconcile_ns": bench("--reconcile"), "arrival_ns": bench("--arrival")}

    rows = []
    programs = [("spaceman", upstream), ("bloodcirculation", candidate)]
    for index in range(rounds):
        row = {name: run() for name, run in programs}
        rows.append(row)
        print(f"Round {index + 1}  {row}", flush=True)
        programs.reverse()
    for name, _ in programs:
        for key in rows[0][name]:
            print(name, key, statistics.median(row[name][key] for row in rows))
    if report:
        report.write_text(json.dumps(rows, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("--offline", action="store_true", help="Use only locally cached Cargo dependencies")
    parser.add_argument("--rounds", type=int, default=0, help="Also run paired in-process benchmarks")
    parser.add_argument("--out", type=Path, help="Write timings in nanoseconds")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="bc-reference-") as name:
        tmp = Path(name)
        env = dict(os.environ, CARGO_TARGET_DIR=str(tmp / "target"),
                   SPACEMAN_APPLICATION_SUPPORT=str(tmp / "reference"),
                   SPACEMAN_CONFIG=str(tmp / "test.toml"),
                   BLOODCIRCULATION_APPLICATION_SUPPORT=str(tmp / "candidate"),
                   BLOODCIRCULATION_CONFIG=str(tmp / "test.toml"))
        (tmp / "test.toml").write_text("version=1\n")
        exe = build(args.source.resolve(), tmp, env, args.offline)
        verify(exe, tmp, env)
        if args.rounds:
            cycles(exe, tmp, env, args.rounds, args.out)


if __name__ == "__main__":
    main()
