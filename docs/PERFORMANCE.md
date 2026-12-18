# Measured footprint

What Last Track costs on one Mac: the time of a scan and the CPU and memory of the installed app. These are measurements on one Apple silicon Mac on one day, not a promise. CI does not check them, because shared runners are too noisy for a time limit.

| | |
|---|---|
| Machine | Apple silicon (M-series), macOS 26 |
| Date | 2026-12-17 |
| Scan | the opt-in live tests, debug build (`swift build`), run 5 times in a row |
| App | the installed 0.1.0 app, the release build, sampled from outside with `ps` |

## Scan time

The app scans every 2 seconds (`Tunables.tickInterval`). The live tests read this Mac's real `~/.claude` and `~/.codex` with the production process inspector and print counts and timings only, never a name or a message:

```sh
LASTTRACK_LIVE_SCAN=1 swift test --filter LiveScan
LASTTRACK_LIVE_SCAN=1 swift test --filter "liveCodex|liveComposed"
```

What was on the Mac: 3 Claude Code sessions (1 working), 19 project folders holding 92 session files (13.8 MB read by the first scan), and 51 Codex rollout files (210 MB).

| Measure | Range over 5 runs |
|---|---|
| First scan of the Claude Code folder (empty scanner state, files already in the system cache) | 30 to 37 ms, 13.8 MB read |
| Next scans of the Claude Code folder, median of 20 | 3.8 to 4.2 ms, nothing read |
| Next scans of the Claude Code folder, slowest of 20 | 4.5 to 5.6 ms |
| Listing the process table alone | 2.2 to 2.6 ms |
| First scan with every provider (Claude Code, Codex, other agents) | 28 to 30 ms |
| Next scans with every provider, median of 30 | 4.4 to 4.9 ms |
| Next scans with every provider, slowest of 30 | 4.6 to 5.5 ms |
| Reading all 51 Codex rollout files once, from byte 0 | 0.90 to 0.95 s |

The test prints a median and a maximum, not a 95th percentile. The slowest of 20 or 30 samples is at or above the 95th percentile, so the "slowest" rows are an upper bound for p95 on this Mac. The last row is the cost of a full read of every Codex file; the app reads each file from where it stopped, so it does not pay it every tick.

The tests are a debug build, which is slower than the release build the app runs, so the app's own scan is at most this.

## Idle CPU and memory of the installed app

120 samples of `ps -o %cpu=,rss=,time=` on the running app, one every 5 seconds for 10 minutes (2026-12-17, 16:09 to 16:19). The sampler only read the process table; nothing was sent to the app. The 3 sessions above were open, one of them working, so this is the app with agents to watch and no countdown or hold, not an app with nothing to do. The app had been up for 9 days.

| Measure | Value |
|---|---|
| Average CPU (CPU time used over the 10 minutes) | 0.64 % of one core (3.83 s over 598 s) |
| `%cpu` column, median of 120 | 0.0 % (68 samples read 0.0) |
| `%cpu` column, 95th percentile | 3.7 % |
| `%cpu` column, highest | 4.2 % |
| Resident memory, median | 73.9 MB |
| Resident memory, range | 71.9 to 74.0 MB |

The `%cpu` column is a short decaying average, so it shows the 2-second tick as brief bumps; the average over the whole window is the CPU time row.

## Repeat it

The scan numbers come from the two commands above. For the app, with the app running:

```sh
pid=$(pgrep -f "Last Track.app/Contents/MacOS/LastTrackApp" | head -1)
for i in $(seq 120); do ps -o %cpu=,rss=,time= -p "$pid"; sleep 5; done
```

`ps` only reads; do not run `lasttrack` commands against the installed app to measure it.
