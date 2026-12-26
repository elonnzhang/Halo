#!/usr/bin/env python3
"""Golden-path checks for scripts/smoke.sh, driven through SmokeInjector.

Environment (set by smoke.sh): HALO_SMOKE_DIR, HALO_SMOKE_PID, HALO_SMOKE_LOG,
HALO_SMOKE_PROBE. Optional arguments pick steps: hotkey arc grid digit hover
(the default list) and arc_digit (opt-in: Action Arc 2.0 digit pick + Esc exit;
hides Calculator, then reopens it).

Seeded wheel: 8 slots, slot 3 (4:30, down-right) is Calculator, slot 0 Finder.
Action Arc chips: 1 Quit, 2 Fullscreen, 3 Hide, 4 custom / + Add.
"""
import os
import statistics
import subprocess
import sys
import time

DIR = os.environ["HALO_SMOKE_DIR"]
PID = os.environ["HALO_SMOKE_PID"]
LOG = os.environ["HALO_SMOKE_LOG"]
PROBE = os.environ["HALO_SMOKE_PROBE"]
CALC, FINDER = "com.apple.calculator", "com.apple.finder"
CTRL, CMD, SHIFT = 1 << 18, 1 << 20, 1 << 17
RIPPLE = "1200x1200"

failures = []
latency = {"summon → wheel on screen": [], "Tab → ALL on screen": [], "commit → app frontmost": []}


def send(command, timeout=2.0):
    out = os.path.join(DIR, "out")
    with open(out) as f:
        seen = len(f.read().splitlines())
    tmp = os.path.join(DIR, "cmd.tmp")
    with open(tmp, "w") as f:
        f.write(command + "\n")
    os.rename(tmp, os.path.join(DIR, "cmd"))
    deadline = time.time() + timeout
    while time.time() < deadline:
        with open(out) as f:
            lines = f.read().splitlines()
        if len(lines) > seen:
            return lines[-1]
        time.sleep(0.003)
    raise RuntimeError(f"injector did not answer: {command}")


log_offset = 0


def mark_log():
    global log_offset
    log_offset = os.path.getsize(LOG) if os.path.exists(LOG) else 0


def wait_log(needle, timeout=3.0):
    """First line containing `needle` logged since the last mark_log()."""
    deadline = time.time() + timeout
    while time.time() < deadline:
        if os.path.exists(LOG):
            with open(LOG, "rb") as f:
                f.seek(log_offset)
                for line in f.read().decode("utf-8", "replace").splitlines():
                    if needle in line:
                        return line.split("] ")[-1]
        time.sleep(0.01)
    return None


def front():
    asn = subprocess.check_output(["lsappinfo", "front"], text=True).strip()
    info = subprocess.check_output(["lsappinfo", "info", "-only", "bundleid", asn], text=True)
    return info.split('"')[1] if '"' in info else "nil"


def wait_front(bundle_id, timeout=3.0):
    deadline = time.time() + timeout
    while time.time() < deadline:
        if front() == bundle_id:
            return True
        time.sleep(0.005)
    return False


baseline = set()


def panels():
    """Halo's transient panels: windows that appeared since the run began, minus the ripple."""
    out = subprocess.check_output([PROBE, "windows", PID], text=True).splitlines()
    wins = {int(l.split()[0]): l.split()[1] for l in out if l.strip()}
    return {n: s for n, s in wins.items() if n not in baseline and s != RIPPLE}


def wait_panels(present, timeout=1.5):
    deadline = time.time() + timeout
    while time.time() < deadline:
        if bool(panels()) == present:
            return True
        time.sleep(0.01)
    return False


def watch(seconds):
    """Start a window watcher; returns once its baseline is taken, so nothing
    shown after this call can hide in the baseline."""
    watcher = subprocess.Popen([PROBE, "watch", PID, str(seconds)], stdout=subprocess.PIPE, text=True)
    if watcher.stdout.readline().strip() != "ready":
        raise SystemExit("error: probe watch did not start")
    return watcher


def check(ok, message):
    print(("  ok    " if ok else "  FAIL  ") + message, flush=True)
    if not ok:
        failures.append(message)
    return ok


def summon():
    mark_log()
    watcher = watch(0.6)
    send("hk press")
    t0 = time.time()
    shown = [float(e.split()[0]) for e in watcher.communicate()[0].splitlines() if " + " in e]
    if shown:
        latency["summon → wheel on screen"].append((shown[0] - t0) * 1000)
    logged = wait_log("summon position=")
    time.sleep(0.35)
    return check(bool(shown) and logged is not None, "summon chord shows the wheel")


def point_at_slot3():
    for _ in range(6):
        send("warp 16 16")
        time.sleep(0.03)
    time.sleep(0.25)


def commit_and_wait(action, bundle_id):
    action()
    t0 = time.time()
    ok = wait_front(bundle_id)
    if ok:
        latency["commit → app frontmost"].append((time.time() - t0) * 1000)
    return ok


def step_hotkey():
    if not summon():
        return
    point_at_slot3()
    mark_log()
    ok = commit_and_wait(lambda: send("hk release"), CALC)
    line = wait_log("commit phase=")
    check(line is not None and "hover=Optional(3)" in line, f"release commits the pointed slot ({line})")
    check(ok, f"Calculator comes to the front (front={front()})")
    check(wait_panels(False), "the wheel leaves the screen")


def step_arc():
    if not open_arc_on_slot3():
        return
    mark_log()
    ok = commit_and_wait(lambda: send("hk release"), CALC)
    line = wait_log("commit phase=")
    check(line is not None and "arc=true" in line, f"⇧ opens the Action Arc ({line})")
    check(ok, f"release on the slot still switches to Calculator (front={front()})")
    check(wait_panels(False), "the wheel and the arc leave the screen")


def open_arc_on_slot3():
    """Summon, point at Calculator, and tap ⇧ to raise its Action Arc."""
    if not summon():
        return False
    point_at_slot3()
    send(f"flags 56 {CTRL | CMD | SHIFT}")
    time.sleep(0.05)
    send(f"flags 56 {CTRL | CMD}")
    time.sleep(0.45)
    return True


def step_arc_digit():
    subprocess.run(["open", "-b", CALC], check=False)
    if not check(wait_front(CALC), f"Calculator is frontmost before the arc (front={front()})"):
        return

    if not open_arc_on_slot3():
        return
    mark_log()
    send("key 26 7")
    time.sleep(0.35)
    check(wait_log("commit phase=", 0.1) is None and front() == CALC,
          f"digit 7 is swallowed while the arc is up (front={front()})")
    check(bool(panels()), "the wheel and the arc stay up after digit 7")
    send("key 53 -")
    send("hk release")
    check(wait_log("cancel") is not None, "Esc cancels out of the arc")
    check(wait_panels(False), "Esc takes the wheel and the arc off the screen")
    check(wait_front(CALC), f"Calculator stays frontmost after Esc (front={front()})")
    time.sleep(0.6)

    if not open_arc_on_slot3():
        return
    mark_log()
    send("key 20 3")
    line = wait_log("commit phase=")
    send("hk release")
    check(line is not None and "arc=true" in line and "chip=Optional(2)" in line,
          f"digit 3 picks the Hide chip directly ({line})")
    deadline = time.time() + 3.0
    while time.time() < deadline and front() == CALC:
        time.sleep(0.02)
    check(front() != CALC, f"Hide takes Calculator out of the front (front={front()})")
    check(wait_panels(False), "the wheel and the arc leave the screen")
    subprocess.run(["open", "-b", CALC], check=False)
    wait_front(CALC)


def tab_into_all(known):
    """Press Tab and record how long ALL's panel takes to reach the screen."""
    watcher = watch(0.6)
    send("key 48 -")
    t0 = time.time()
    shown = [float(e.split()[0]) for e in watcher.communicate()[0].splitlines()
             if " + " in e and int(e.split()[2][1:]) not in known]
    if shown:
        latency["Tab → ALL on screen"].append((shown[0] - t0) * 1000)


def step_grid():
    if not summon():
        return
    wheel = set(panels())
    tab_into_all(wheel)
    now = set(panels())
    grid = now - wheel
    check(bool(grid), "Tab opens ALL")
    check(not now & wheel, "the wheel is ordered out under ALL")
    for _ in range(3):
        send("key 48 -")
        time.sleep(0.03)
    time.sleep(0.7)
    after = set(panels())
    check(bool(after & wheel) and not after & grid, "three quick Tabs end on the wheel, never an empty screen")
    tab_into_all(wheel)
    mark_log()
    for code, ch in [(8, "c"), (0, "a"), (37, "l"), (8, "c")]:
        send(f"key {code} {ch}")
    time.sleep(0.3)
    ok = commit_and_wait(lambda: send("key 36 -"), CALC)
    send("hk release")
    line = wait_log("commit grid bundleID=")
    check(line is not None and CALC in line, f"searching 'calc' + Return picks Calculator ({line})")
    check(ok, f"Calculator comes to the front (front={front()})")
    check(wait_panels(False), "ALL leaves the screen")


def digit(code, ch, bundle_id):
    if not summon():
        return None
    watcher = watch(1.4)
    ok = commit_and_wait(lambda: send(f"key {code} {ch}"), bundle_id)
    send("hk release")
    events = watcher.communicate()[0].splitlines()
    shown = [e for e in events if e.endswith(RIPPLE)]
    check(ok, f"digit {ch} switches to {bundle_id} (front={front()})")
    if not check(len(shown) == 1, f"digit {ch} plays one identity-colour ripple"):
        return None
    number = shown[0].split()[2]
    hidden = [e for e in events if e.split()[1:3] == ["-", number]]
    if check(bool(hidden), "the ripple is ordered out"):
        seconds = float(hidden[0].split()[0]) - float(shown[0].split()[0])
        check(0.2 < seconds < 0.6, f"the ripple stays up {seconds:.2f} s (0.32 s fade)")
    check(wait_panels(False), "the wheel leaves the screen")
    return number


def step_digit():
    first = digit(21, "4", CALC)
    time.sleep(0.6)
    second = digit(18, "1", FINDER)
    if first and second:
        check(first == second, "both commits reuse one ripple panel")


def step_hover():
    if front() != FINDER:
        res = subprocess.run([PROBE, "activate", FINDER], check=False)
        if res.returncode != 0:
            subprocess.run(["open", "-b", FINDER], check=False)
    if not wait_front(FINDER):
        check(False, f"Finder is frontmost before hover (front={front()})")
        return
    if not summon():
        return
    point_at_slot3()
    mark_log()
    ok = commit_and_wait(lambda: send("key 36 -"), CALC)
    send("hk release")
    line = wait_log("commit phase=")
    check(line is not None and "hover=Optional(3)" in line, f"hover follows the pointer; Return commits it ({line})")
    check(ok, f"Calculator comes to the front (front={front()})")


DEFAULT_STEPS = ["hotkey", "arc", "grid", "digit", "hover"]
VALID_STEPS = {
    "hotkey": step_hotkey,
    "arc": step_arc,
    "grid": step_grid,
    "digit": step_digit,
    "hover": step_hover,
    "arc_digit": step_arc_digit,
}


def main():
    global baseline
    steps = sys.argv[1:] or list(DEFAULT_STEPS)
    unknown = [name for name in steps if name not in VALID_STEPS]
    if unknown:
        valid = ", ".join(VALID_STEPS)
        bad = ", ".join(unknown)
        print(f"error: unknown smoke step(s): {bad} (valid steps: {valid})", file=sys.stderr)
        sys.exit(2)
    baseline = set(int(l.split()[0]) for l in
                   subprocess.check_output([PROBE, "windows", PID], text=True).splitlines() if l.strip())
    pointer = send("where").split()[1:3]
    try:
        for name in steps:
            print(f"{name}:", flush=True)
            VALID_STEPS[name]()
            time.sleep(0.6)
    finally:
        send("hk release")
        send(f"warpabs {pointer[0]} {pointer[1]}")
    print()
    for label, values in latency.items():
        if values:
            ordered = sorted(values)
            print(f"{label}: median {statistics.median(ordered):.0f} ms, max {ordered[-1]:.0f} ms "
                  f"({len(values)} samples)")
            if os.environ.get("HALO_SMOKE_RAW"):
                print(f"  raw {label}: " + " ".join(f"{v:.1f}" for v in values))
    print("PASS" if not failures else f"FAIL: {len(failures)} check(s)")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
