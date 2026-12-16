# Cam vs Chrome vs Arc: resource benchmark

![Cam vs Chrome vs Arc](summary.png)

Lower is better in every row.

| | Cam | Chrome | Arc | Safari (reference) |
|---|---:|---:|---:|---:|
| Memory with 10 tabs | **1.82 GB** | 2.42 GB | 2.79 GB | 2.58 GB |
| CPU in the 20 s after the tabs loaded | **3.8 %** | 61.6 % | 30.2 % | 5.6 % |
| CPU time to open and load the 10 tabs | 53 s | 57 s | **51 s** | 62 s |
| Processes with 10 tabs | **17** | 55 | 42 | 35 |
| CPU wake-ups per second (idle) | 147 | 307 | **142** | 142 |
| App size on disk | **3.8 MB** | 769 MB | 893 MB | (part of macOS) |
| Launch time (window on screen) | **0.45 s** | 1.16 s | 3.04 s | – |

Cam's app size was measured again with Cam 0.2.1 on 2026-12-16 (it was 3.4 MB in 0.1.0). Memory, CPU, processes, wake-ups
and launch time are from Cam 0.1.0.

## Method

- Machine: MacBook Air M2, 8 GB RAM, on battery, macOS 27.2.1. Measured 2026-12-15.
- Browsers: Cam 0.1.0 (default settings, so its ad & tracker blocker was on), latest Google Chrome
  (fresh profile, no extensions), latest Arc (fresh install, signed in; tabs opened in one window,
  because Arc opens links from other apps as separate "Little Arc" windows). Safari is only a
  reference: it ran with an existing profile, not a clean one.
- The same 10 sites in tabs: Wikipedia, YouTube, GitHub, Apple, BBC News, The New York Times,
  Reddit, Stack Overflow, Amazon, The Verge.
- `run_bench.py` launches each browser, opens the tabs, waits 35 s, then reads every process the
  browser is responsible for (the app plus its helpers: Chrome renderers, WebKit content processes)
  with `proc_pid_rusage` (`procstat.swift`). Memory = physical footprint, the number Activity
  Monitor shows; median of 3 samples. CPU and wake-ups are measured over the next 20 s.
- Launch time: `waitwin.swift` times `open` until the first window is on screen (median of warm
  launches). App size: `du -sh` of the `.app` bundle (for Cam 0.2.1, the one in the release DMG).

## Caveats (read these before quoting the numbers)

- One short run per browser. Web pages change and some were still loading in Chrome after 35 s,
  which inflates its "after load" CPU number. Run it yourself for your own sites.
- Cam blocks ads and trackers out of the box; Chrome and Arc were tested without an ad blocker,
  as most people use them. Part of Cam's memory/CPU lead comes from that.
- Cam is tiny on disk because it uses the WebKit engine that ships with macOS (like Safari);
  Chrome and Arc bundle their own copy of Chromium.
- Loading the pages costs about the same CPU in every browser; the gap is in what happens after.

## Reproduce

```bash
cd benchmarks
swiftc -O procstat.swift -o procstat && swiftc -O waitwin.swift -o waitwin
BENCH_LOAD_WAIT=35 BENCH_IDLE=20 BENCH_MEM_SAMPLES=3 ./run_bench.py results-raw.json cam chrome arc
```
Quit the browsers first; the script refuses to measure a browser that's already running.
