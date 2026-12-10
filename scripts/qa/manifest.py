#!/usr/bin/env python3
"""Write a tact-qa manifest: one queued recording per audio file, titled by the file name.

    manifest.py <out-folder> <manifest.json> <audio files...> [--language ko] [--attendees "A,B"]
"""
import argparse, json, os

p = argparse.ArgumentParser()
p.add_argument("folder", help="where Tact writes the Markdown")
p.add_argument("manifest")
p.add_argument("files", nargs="+")
p.add_argument("--language", default="ko")
p.add_argument("--attendees", default="")
a = p.parse_args()
names = [n.strip() for n in a.attendees.split(",") if n.strip()]
items = [{"file": os.path.abspath(f), "title": os.path.splitext(os.path.basename(f))[0],
          "language": a.language, "attendees": names} for f in a.files]
json.dump({"folder": os.path.abspath(a.folder), "items": items}, open(a.manifest, "w"), ensure_ascii=False, indent=1)
print(f"{len(items)} items -> {a.manifest}")
