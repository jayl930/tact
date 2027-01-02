#!/usr/bin/env python3
"""Prints where a test run crashed, from the reports macOS wrote about it. CI runs it when a job failed:
`swift test` itself only says that the tests ended with a signal."""
import glob
import json
import os
import sys
import time

# macOS writes a report a moment after the crash.
time.sleep(15)
folder = os.path.expanduser("~/Library/Logs/DiagnosticReports")
reports = sorted(glob.glob(os.path.join(folder, "*.ips")))
if not reports:
    print("No crash report in", folder)
    sys.exit(0)

for path in reports:
    with open(path, errors="replace") as file:
        head, _, body = file.read().partition("\n")
    print("==", path)
    try:
        report = json.loads(body)
    except ValueError:
        print(head[:400])
        print(body[:20000])
        continue
    print(json.dumps(report.get("exception")), json.dumps(report.get("termination")))
    images = report.get("usedImages", [])
    for thread in report.get("threads", []):
        if not thread.get("triggered"):
            continue
        print("Crashed thread:", thread.get("name") or thread.get("queue") or "")
        frames = thread.get("frames", [])
        # The end of a stack that is thousands deep says where it began.
        shown = frames if len(frames) <= 80 else frames[:50] + [None] + frames[-30:]
        for frame in shown:
            if frame is None:
                print("  ...", len(frames) - 80, "more")
                continue
            index = frame.get("imageIndex", -1)
            image = images[index].get("name", "?") if 0 <= index < len(images) else "?"
            print("  ", image, frame.get("symbol") or hex(frame.get("imageOffset", 0)), "+", frame.get("symbolLocation", ""))
