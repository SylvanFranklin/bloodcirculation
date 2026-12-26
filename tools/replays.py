#!/usr/bin/env python3
"""Compare public, title-free fixtures with a reference executable. No AX calls."""
import argparse
import json
import os
import random
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
GHOSTTY = ROOT / 'tests/fixtures/ghostty-tab-replacement.json'
PORT = ROOT / 'build/bloodcirculation'


def frame(x=0, y=0, w=1417, h=913):
    return dict(x=x, y=y, width=w, height=h)


def app(pid):
    return dict(pid=pid, launched_at=pid * 31337)


def window(pid, n):
    return dict(app=app(pid), window_id=n)


def sample(pid, ids, focused=None, bounds=None):
    return dict(status="complete",
                app=dict(id=app(pid), bundle_id="com.mitchellh.ghostty" if pid == 1 else f"test.app{pid}"),
                focused=window(pid, focused) if focused else None,
                windows=[dict(id=window(pid, n), frame=bounds or frame()) for n in ids])


def cycle(n, *samples, down=False):
    return dict(cycle=n, mouse_down=down, applications=list(samples))


def handoff(interrupt):
    focus = lambda n: sample(1, [n], n)
    missing = dict(status="unavailable", app=app(1), error="timeout")
    return dict(settings=dict(output=frame()), observations=[
        cycle(1, focus(10)), cycle(2, sample(1, [20, 21], 20)),
        cycle(3, missing) if interrupt else cycle(3, down=True),
        cycle(4, sample(1, [20, 21], 20)), cycle(5, focus(21)),
        cycle(6, sample(1, [22], None, frame(0, 0, 250, 500))),
        cycle(7, sample(1, [22])), cycle(8, sample(1, [])), cycle(9, sample(1, [23])),
        cycle(10, dict(status="terminated", app=app(1)))])


def generated(seed, count=20, apps=4):
    rng = random.Random(seed)
    options = dict(output=frame(-1440, 32), frame_tolerance=2,
                   spacing=dict(inner=seed % 43, left=5, top=40, single_window_max_width=1050))
    observations = []
    live = {pid: [pid * 100] for pid in range(1, apps + 1)}
    for i in range(count):
        samples = []
        for pid, windows in live.items():
            chance = rng.random()
            if chance < 0.06:
                samples.append(dict(status="unavailable", app=app(pid), error="timeout"))
                continue
            if chance < 0.1:
                samples.append(dict(status="terminated", app=app(pid)))
                windows.clear()
                continue
            if windows and (chance < 0.45 or len(windows) > 7):
                windows.pop(rng.randrange(len(windows)))
            if not windows or 0.25 < chance < 0.7:
                windows.append((pid + 1) * 10000 + i)
            chosen = rng.choice(windows) if rng.random() < .7 else None
            samples.append(sample(pid, windows, chosen, frame(pid * 20, 30, 256 + i % 3, 768)))
        rng.shuffle(samples)
        observations.append(cycle(i + 1, *samples, down=rng.random() < 0.07))
    return dict(settings=options, observations=observations)


def compare(ref, target, path):
    def run(exe):
        result = json.loads(subprocess.check_output([exe, "replay", path]))
        # The Rust engine emits ambiguous candidates in randomized HashSet
        # iteration order. Only this set is unordered. Slot order is significant.
        for step in result["steps"]:
            for slot in step["model"]["workspace"]["slots"]:
                candidates = slot["binding"].get("candidates", [])
                candidates.sort(key=lambda v: v["window_id"])
        return result
    a, b = run(ref), run(target)
    if a != b:
        for idx, (left, right) in enumerate(zip(a['steps'], b['steps'])):
            if left != right:
                for k in left:
                    if left[k] != right[k]:
                        raise AssertionError(f"{path.name} cycle {idx+1} {k}\n{left[k]}\n{right[k]}")
        raise AssertionError(f"{path.name} wrong number of cycles")


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--reference', default=os.getenv('REFERENCE', 'spaceman'))
    p.add_argument('--target', default=PORT)
    p.add_argument('--seeds', type=int, default=50)
    args = p.parse_args()
    compare(args.reference, args.target, GHOSTTY)
    with tempfile.TemporaryDirectory() as tmp:
        cases = [handoff(True), handoff(False)] + [generated(n) for n in range(args.seeds)]
        for i, case in enumerate(cases):
            path = Path(tmp) / f"case-{i}.json"
            path.write_text(json.dumps(case))
            compare(args.reference, args.target, path)
    print(f"{len(cases) + 1} replays, {sum(len(c['observations']) for c in cases) + 2} identical cycles")


if __name__ == '__main__':
    main()
