#!/usr/bin/env python3
"""Paired read-only benchmark. Verify outputs before timing the two tools."""
import argparse
import json
import math
import os
from pathlib import Path
import platform
import random
import shutil
import statistics
import subprocess
import tempfile
import time

from replays import ROOT, PORT, GHOSTTY, compare, generated


def timed(command, env, capture=False):
    start = time.perf_counter_ns()
    run = subprocess.run(command, env=env, stdin=subprocess.DEVNULL, timeout=90,
                         stdout=subprocess.PIPE if capture else subprocess.DEVNULL,
                         stderr=subprocess.PIPE)
    elapsed = (time.perf_counter_ns() - start) / 1e6
    if run.returncode:
        raise RuntimeError(f"{Path(command[0]).name} {command[1]} failed ({run.returncode})"
                           + ("" if capture else f"\n{run.stderr[:200]!r}"))
    return elapsed, run.stdout


def p95(values):
    return sorted(values)[math.ceil(.95 * len(values)) - 1]


def benchmark(args, directory):
    reference = shutil.which(args.reference)
    if not reference:
        raise RuntimeError("Pass --reference or install the reference spaceman CLI")
    exes = [reference, str(args.target.resolve())]
    config = str(args.config.resolve())
    env = dict(os.environ, SPACEMAN_CONFIG=config, BLOODCIRCULATION_CONFIG=config,
               SPACEMAN_APPLICATION_SUPPORT=str(directory / "old"),
               BLOODCIRCULATION_APPLICATION_SUPPORT=str(directory / "new"))
    report = {"platform": f"macOS {platform.mac_ver()[0]} {platform.machine()}",
              "versions": [subprocess.check_output([x, "--version"], text=True).strip() for x in exes],
              "unit": "ms", "cases": []}
    print(report["platform"], *report["versions"], sep="   ", flush=True)
    order = random.Random(607)
    print(f'{"Workload":<25} {"pairs":>7} {"Spaceman p50 / p95":>22} {"bloodcirculation p50 / p95":>29} {"p50 ratio":>12}', flush=True)

    def pair(name, params, count, live=False):
        if not count:
            return
        commands = [[exe, *params] for exe in exes]
        if params[0] == "replay":
            compare(*exes, Path(params[1]))
        elif not live:
            values = [timed(command, env, True)[1] for command in commands]
            if "--json" in params:
                values = [json.loads(v) for v in values]
            assert values[0] == values[1], f"{name} resulted in unequal output"
        for command in commands:
            timed(command, env)
        # Only keep matching pairs for live snapshots. Report all misses.
        values = [[], []]
        rejected = 0
        sequence = [i % 2 for i in range(count)]
        order.shuffle(sequence)
        for first in sequence:
            times = [None, None]
            for index in (first, 1-first):
                times[index] = timed(commands[index], env, live)
            if live and json.loads(times[0][1]) != json.loads(times[1][1]):
                rejected += 1
                continue
            for i in (0, 1):
                values[i].append(times[i][0])
        row = dict(workload=name, pairs=count-rejected, different=rejected,
                   spaceman=values[0], bloodcirculation=values[1])
        report["cases"].append(row)
        if not values[0]:
            print(name, "No matching captures", flush=True)
            return
        p, q = [statistics.median(v) for v in values]
        row.update(p50=[p, q], p95=[p95(v) for v in values], speedup=p/q)
        print(f'{name:<25} {len(values[0]):4}/{count:<3} {p:10.3f} / {p95(values[0]):8.3f}'
              f' {q:16.3f} / {p95(values[1]):8.3f} {p/q:11.2f}x', flush=True)

    pair("config-check", ["config-check", config], args.pairs)
    pair("effective settings", ["config", "show", "--json"], args.pairs)
    pair("list routing rules", ["rules", "list", "--json"], args.pairs)
    pair("two-cycle tab replay", ["replay", GHOSTTY], args.pairs)
    for n, apps in [(30, 4), (100, 8), (200, 12)]:
        path = directory / f"{n}-{apps}.json"
        path.write_text(json.dumps(generated(9127, n, apps)))
        pair(f"{n} cycles, {apps} apps", ["replay", path], args.bulk)
    if args.live:
        pair("connected displays", ["displays"], args.live, True)
        pair("dry-run AX snapshot", ["snapshot"], args.live, True)
    if args.out:
        args.out.write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--reference", default=os.getenv("REFERENCE", "spaceman"))
    parser.add_argument("--target", type=Path, default=PORT)
    parser.add_argument("--config", type=Path, default=ROOT / "config.example.toml")
    parser.add_argument("--pairs", type=int, default=41, help="Alternating pairs for CLI operations")
    parser.add_argument("--bulk", type=int, default=15, help="Pairs for larger generated replays")
    parser.add_argument("--live", type=int, default=0, help="Opt in to N read-only production display and AX samples")
    parser.add_argument("--out", type=Path, help="Save timings only, excluding input data and window observations")
    with tempfile.TemporaryDirectory(prefix="bc-bench-") as tmp:
        benchmark(parser.parse_args(), Path(tmp))
