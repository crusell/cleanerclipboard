"""Judges the output of scripts/measure.sh against the budgets and writes a Markdown report.

Usage: perf_gate.py RESULTS.jsonl REPORT.md MACHINE SIGNING
Exit status 1 if a row fails or was not measured. Skipped rows are no pass, but do not fail the gate.
"""
import datetime
import json
import pathlib
import sys

results, report, machine, signing = sys.argv[1:]
lines = [json.loads(line) for line in pathlib.Path(results).read_text().splitlines() if line.startswith("{")]
rows = []


def last(name, key="bench"):
    return next((line for line in reversed(lines) if line.get(key) == name), None)


def row(metric, budget, data, judge, skip=None):
    """judge turns the data into (measured text, whether it is within budget)."""
    if skip:
        rows.append((metric, budget, "", "skipped: " + skip))
        return
    try:
        if data is None or "error" in data:
            raise KeyError
        measured, ok = judge(data)
    except (KeyError, TypeError, IndexError):  # missing, or the benchmark reported an error
        measured, ok = "no data" if data is None else f"error: {data.get('error', 'incomplete')}", False
    rows.append((metric, budget, measured, "pass" if ok else "**FAIL**"))


sandbox = last("sandbox", "check") or {}
idle = last("idle")
row("Idle CPU, panel closed", "< 0.1 % over 60 s, at most 3 wake-ups a second, no event tap", idle,
    lambda d: (f"{d['cpu_percent']:.3f} %, {d['wakeups_per_second']:.1f} wake-ups a second, {d['event_taps']} taps",
               d["cpu_percent"] < 0.1 and d["wakeups_per_second"] <= 3 and d["event_taps"] == 0))
row("Memory at idle", "< 20 MB with 1,000 items stored", idle,
    lambda d: (f"{d['footprint_mb']:.1f} MB, {d['stored']} items", d["footprint_mb"] < 20 and d["stored"] == 1000))
row("Memory, panel open", "< 45 MB with 1,000 items, 200 of them images", last("panel"),
    lambda d: (f"{d['footprint_mb']:.1f} MB, {d['stored']} items", d["footprint_mb"] < 45 and d["stored"] == 1000
               and d["images"] == 200 and d["open"]))
row("Launch, Keychain read included", "median of 10 warm launches < 100 ms", last("launch"),
    lambda d: (f"{d['median_ms']:.0f} ms ({d['min_ms']:.0f} to {d['max_ms']:.0f})",
               d["runs"] == 10 and d["keychain"] and d["median_ms"] < 100))
search = last("search")
row("Search index build", "< 150 ms at 10,000 items", search,
    lambda d: (f"{d['build_ms']:.0f} ms", d["build_ms"] < 150 and d["items"] == 10_000))
row("Search, keystroke to rows", "p95 < 8 ms at 10,000 items", search,
    lambda d: (f"median {d['median_ms']:.1f} ms, p95 {d['p95_ms']:.1f} ms", d["p95_ms"] < 8))
row("Shortcut to first frame of the panel", "median < 30 ms, p95 < 50 ms, 200 cycles", last("open"),
    lambda d: (f"median {d['median_ms']:.1f} ms, p95 {d['p95_ms']:.1f} ms", d["cycles"] == 200
               and d["median_ms"] < 30 and d["p95_ms"] < 50))
row("Capture, change seen to stored", "text < 5 ms, 10 MB image < 150 ms", last("capture"),
    lambda d: (f"text {d['ms']['text']:.1f} ms, image {d['ms']['image']:.0f} ms"
               + (f", {len(d['failures'])} failures" if d["failures"] else ""),
               not d["failures"] and d["ms"]["text"] < 5 and d["ms"]["image"] < 150))
paste = last("paste")
row("Paste, ↩ to key posted", "median < 20 ms, same bytes in the fixture", paste,
    lambda d: (f"median {d['median_ms']:.1f} ms" + (f", {len(d['failures'])} failures" if d["failures"] else ""),
               not d["failures"] and d["median_ms"] < 20), paste and paste.get("skipped"))
row("Paste without Accessibility access", "\"Copied. Press ⌘V.\"", last("paste-fallback"),
    lambda d: (d["fallback"], d["fallback"] == "ok"))
row("Stack mode with the fixture", "both orders, a copy during Oldest first, a switch, a relaunch", last("stack"),
    lambda d: ("right order" if d["run"]["ok"] and d["relaunch"]["ok"] else
               "; ".join(d["run"].get("failures", []) + d["relaunch"].get("failures", [])) or "failed",
               d["run"]["ok"] and d["relaunch"]["ok"]))
row("First launch with fresh settings", "every default right, both windows build", last("defaults", "check"),
    lambda d: ("ok" if all(d["results"].values()) else "wrong: " + ", ".join(k for k, v in d["results"].items() if not v),
               all(d["results"].values())))
row("App bundle, universal", "< 9 MB", last("bundle"), lambda d: (f"{d['kb'] / 1024:.1f} MB", d["kb"] < 9 * 1024))
row("Download (DMG)", "< 4 MB", last("dmg"), lambda d: (f"{d['bytes'] / 1e6:.1f} MB", d["bytes"] < 4e6),
    None if last("dmg") else "no DMG was built")

failed = any("FAIL" in r[3] for r in rows)
skipped = sum(r[3].startswith("skipped") for r in rows)
where = "sandboxed" if sandbox.get("sandboxed") else "not sandboxed"
pathlib.Path(report).write_text(f"""# Performance results

Written by `scripts/perf-gate.sh` on {datetime.date.today()}. {machine}. Release build, signed: {signing}, {where}.

**{"Fail" if failed else "Pass"}**, {skipped} of {len(rows)} rows skipped. A skipped row was not measured.

Capture, paste and stack mode run the same release build outside the bundle, as the sandbox keeps the bundled app
from starting the fixture. Every benchmark uses a throwaway history, settings domain and pasteboard.

| Metric | Budget | Measured | Result |
|---|---|---|---|
""" + "".join(f"| {' | '.join(r)} |\n" for r in rows))
print(pathlib.Path(report).read_text())
sys.exit(failed)
