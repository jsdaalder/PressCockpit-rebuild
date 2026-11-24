#!/usr/bin/env python3
"""Measure release-process launch to an editable synthetic note; never opens user notes."""
import json
from pathlib import Path
import resource
import selectors
import statistics
import subprocess
import sys
import time

root = Path("/private/tmp/presscockpit-rebuild")
fixtures = root / "fixtures"
fixtures.mkdir(parents=True, exist_ok=True)
block = ("# Synthetic note\n\nCafé e\u0301 中文 👩🏽‍💻. Ordinary writing, **bold**, *italic*.\n\n"
         "- [ ] A task\n- A list item\n\n> Quoted text\n\n```swift\nlet value = 42\n```\n\n"
         "[Example](https://example.com) [[unsupported|id]]\n\n").encode("utf-8")
for size in (16 * 1024, 1024 * 1024):
    data = block * (size // len(block)) + b"x" * (size % len(block))
    assert len(data) == size and data.decode("utf-8").encode("utf-8") == data
    (fixtures / f"{size}.md").write_bytes(data)

if "--fixtures-only" in sys.argv:
    print(fixtures)
    raise SystemExit(0)

binary = root / "PressCockpit Editor.app/Contents/MacOS/PressCockpitEditor"
report = {"binary": str(binary), "trials": [], "note": "Fresh processes; filesystem caches not flushed. RSS is ps KiB; peak RSS is macOS rusage bytes."}

def cpu_seconds(pid):
    parts = subprocess.check_output(["ps", "-p", str(pid), "-o", "time="], text=True).strip().split(":")
    return sum(float(part) * 60 ** index for index, part in enumerate(reversed(parts)))

for size in (16 * 1024, 1024 * 1024):
    for trial in range(5):
        start = time.perf_counter()
        with (root / "benchmark-stderr.log").open("a") as log:
            process = subprocess.Popen([str(binary), "--measure", str(fixtures / f"{size}.md")],
                                       stdout=subprocess.PIPE, stderr=log, text=True)
            try:
                selector = selectors.DefaultSelector()
                selector.register(process.stdout, selectors.EVENT_READ)
                if not selector.select(timeout=20):
                    raise RuntimeError("Editor did not report readiness within 20 seconds")
                line = process.stdout.readline().strip()
                assert line.startswith("EDITOR_READY_MS="), line
                elapsed = (time.perf_counter() - start) * 1000
                time.sleep(1)
                sample = subprocess.check_output(["ps", "-p", str(process.pid), "-o", "rss=,pcpu="], text=True).split()
                cpu_start, idle_start = cpu_seconds(process.pid), time.perf_counter()
                time.sleep(2)
                idle_cpu = (cpu_seconds(process.pid) - cpu_start) / (time.perf_counter() - idle_start) * 100
                report["trials"].append({"bytes": size, "trial": trial + 1,
                                          "launch_to_ready_ms": round(elapsed, 2),
                                          "app_start_to_ready_ms": round(float(line.split("=")[1]), 2),
                                          "rss_kib": int(sample[0]), "cpu_percent_after_1s": float(sample[1]),
                                          "idle_cpu_percent_over_2s": round(idle_cpu, 2)})
            finally:
                selector.close()
                process.terminate()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()
for size in (16 * 1024, 1024 * 1024):
    rows = [row for row in report["trials"] if row["bytes"] == size]
    report[str(size)] = {"median_launch_to_ready_ms": statistics.median(row["launch_to_ready_ms"] for row in rows),
                         "range_launch_to_ready_ms": [min(row["launch_to_ready_ms"] for row in rows), max(row["launch_to_ready_ms"] for row in rows)],
                         "median_rss_mib": round(statistics.median(row["rss_kib"] for row in rows) / 1024, 2)}
report["peak_child_rss_bytes"] = resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss
output = root / "benchmark.json"
output.write_text(json.dumps(report, indent=2) + "\n")
print(json.dumps(report, indent=2))
