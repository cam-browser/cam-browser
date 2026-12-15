#!/usr/bin/env python3
"""Cam vs Chrome vs Arc (vs Safari) resource benchmark.

For each browser: launch with a clean profile, open the same 10 sites in tabs, let them load,
then measure (summed over the app and every helper process it is responsible for):
  - memory: physical footprint (what Activity Monitor's "Memory" column shows)
  - CPU time spent opening and loading the 10 tabs
  - idle CPU %, energy and wake-ups over 60 s with the tabs open
Usage: run_bench.py <out.json> <browser> [<browser>...]   browsers: cam cam-noads chrome arc safari
"""
import json, os, shutil, statistics, subprocess, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.environ.get("BENCH_TOOLS", HERE)
PROCSTAT = os.path.join(TOOLS, "procstat")
CAM_APP = os.path.abspath(os.path.join(HERE, "..", "build", "Cam.app"))
PROFILE = os.environ.get("BENCH_PROFILE_DIR", "/tmp/cam-bench-profiles")

SITES = [
    "https://en.wikipedia.org/wiki/Web_browser",
    "https://www.youtube.com/",
    "https://github.com/swiftlang/swift",
    "https://www.apple.com/",
    "https://www.bbc.com/news",
    "https://www.nytimes.com/",
    "https://www.reddit.com/r/macapps/",
    "https://stackoverflow.com/questions",
    "https://www.amazon.com/",
    "https://www.theverge.com/",
]
LOAD_WAIT = int(os.environ.get("BENCH_LOAD_WAIT", 60))
IDLE_WINDOW = int(os.environ.get("BENCH_IDLE", 60))
MEM_SAMPLES = int(os.environ.get("BENCH_MEM_SAMPLES", 5))

def sh(*a, **k): return subprocess.run(a, capture_output=True, text=True, **k)

def pid_of(browser):
    pat = {"cam": CAM_APP + "/Contents/MacOS/Cam", "cam-noads": CAM_APP + "/Contents/MacOS/Cam",
           "chrome": "Google Chrome.app/Contents/MacOS/Google Chrome",
           "arc": "Arc.app/Contents/MacOS/Arc", "safari": "Safari.app/Contents/MacOS/Safari"}[browser]
    out = sh("pgrep", "-nf", pat).stdout.split()
    return int(out[0]) if out else None

def stat(pid): return json.loads(sh(PROCSTAT, str(pid)).stdout)

def launch(browser):
    if browser in ("cam", "cam-noads"):
        sh("defaults", "delete", "app.cam.browser", "session")
        sh("defaults", "write", "app.cam.browser", "adBlock", "-bool", "false" if browser == "cam-noads" else "true")
        sh("open", "-n", "-a", CAM_APP, *SITES)
    elif browser == "chrome":
        prof = os.path.join(PROFILE, "chrome"); shutil.rmtree(prof, ignore_errors=True)
        sh("open", "-na", "Google Chrome", "--args", f"--user-data-dir={prof}", "--no-first-run",
           "--no-default-browser-check", *SITES)
    elif browser == "arc":
        # Arc opens links from other apps in separate "Little Arc" windows; open real tabs instead.
        sh("open", "-a", "Arc"); time.sleep(4)
        for u in SITES:
            sh("osascript", "-e", f'tell application "Arc" to tell front window to make new tab with properties {{URL:"{u}"}}')
    elif browser == "safari":
        sh("open", "-a", "Safari", *SITES)

def quit_app(browser, pid):
    name = {"cam": None, "cam-noads": None, "chrome": "Google Chrome", "arc": "Arc", "safari": "Safari"}[browser]
    if browser == "arc":   # Arc restores its tabs on the next launch: close the test tabs first
        sh("osascript", "-e", 'tell application "Arc" to tell front window to close every tab'); time.sleep(1)
    if name: sh("osascript", "-e", f'quit app "{name}"')
    else: sh("kill", str(pid))           # only the Cam test build this script started
    for _ in range(60):
        if sh("kill", "-0", str(pid)).returncode != 0: break
        time.sleep(0.5)
    time.sleep(3)

def run(browser):
    assert pid_of(browser) is None, f"{browser} is already running; quit it first"
    t0 = time.time(); launch(browser)
    pid = None
    while pid is None and time.time() - t0 < 30:
        time.sleep(0.2); pid = pid_of(browser)
    if pid is None: raise SystemExit(f"{browser} did not start")
    time.sleep(max(0, LOAD_WAIT - (time.time() - t0)))
    s_load = stat(pid)
    mem = []
    for _ in range(MEM_SAMPLES):
        mem.append(stat(pid)["footprintMB"]); time.sleep(2)
    a = stat(pid); time.sleep(IDLE_WINDOW); b = stat(pid)
    res = {
        "browser": browser, "processes": b["procs"],
        "memoryMB": round(statistics.median(mem), 1),
        "loadCpuSec": round(s_load["cpuSec"], 2),
        "idleCpuPct": round((b["cpuSec"] - a["cpuSec"]) / IDLE_WINDOW * 100, 2),
        "idleEnergyJ": round(b["energyJ"] - a["energyJ"], 2),
        "idleWakeupsPerSec": round((b["wakeups"] - a["wakeups"]) / IDLE_WINDOW, 1),
    }
    quit_app(browser, pid)
    return res

if __name__ == "__main__":
    out = sys.argv[1]
    results = json.load(open(out)) if os.path.exists(out) else []
    for br in sys.argv[2:]:
        r = run(br); r["time"] = time.strftime("%Y-%m-%d %H:%M"); results.append(r)
        print(json.dumps(r), flush=True)
        json.dump(results, open(out, "w"), indent=1)
    sh("defaults", "write", "app.cam.browser", "adBlock", "-bool", "true")
