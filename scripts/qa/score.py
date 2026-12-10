#!/usr/bin/env python3
"""Score a tact-qa dump. Prints numbers only, never transcript text.

    score.py cer <dump.json> <refs.json>          refs: {"title": "reference text"}
    score.py speakers <dump.json> <truth.json>    truth: {"title": [[start, end, "speaker"], ...]}

CER normalisation matches the engine bench: NFKC, lowercase, parentheticals dropped from the
reference, then every punctuation, symbol and space removed. Corpus CER = edits / reference chars.
Speakers: each hypothesis speaker is mapped to the true speaker it overlaps most; a line is right
when its mapped speaker is the one who talks most during it, and mixed when a second true speaker
talks for 0.5 s or more inside it.
"""
import json, re, sys, unicodedata
from collections import defaultdict

PAREN = re.compile(r"\([^()]*\)")


def norm(text, ref=False):
    text = unicodedata.normalize("NFKC", text)
    if ref:
        text = PAREN.sub(" ", text)
    return "".join(c for c in text.lower() if unicodedata.category(c)[0] not in "PSZ" and not c.isspace())


def edits(a, b):
    prev = list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        cur = [i]
        for j, cb in enumerate(b, 1):
            cur.append(min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (ca != cb)))
        prev = cur
    return prev[-1]


def load(path):
    return {r["title"]: r for r in json.load(open(path))["recordings"]}


def cer(dump, refs):
    recs, refs = load(dump), json.load(open(refs))
    total = errors = 0
    missing, failed, empty = [], [], 0
    for title, ref in refs.items():
        r = recs.get(title)
        if r is None:
            missing.append(title)
            continue
        if r["status"] != "done":
            failed.append(f"{title}: {r['status']} {r.get('lastError') or ''}".strip())
        hyp = norm(" ".join(l["text"] for l in r["lines"]))
        empty += not hyp
        ref = norm(ref, ref=True)
        total += len(ref)
        errors += edits(ref, hyp)
    models = sorted({recs[t].get("modelUsed") or "-" for t in refs if t in recs})
    print(f"CER {100 * errors / max(total, 1):.2f}%  over {len(refs) - len(missing)} files  empty {empty}  model {', '.join(models)}")
    for line in missing:
        print("missing", line)
    for line in failed:
        print("not done", line)
    return errors / max(total, 1)


def overlap(a0, a1, b0, b1):
    return max(0.0, min(a1, b1) - max(a0, b0))


def speakers(dump, truth):
    recs, truth = load(dump), json.load(open(truth))
    out = {}
    for title, turns in truth.items():
        r = recs.get(title)
        if r is None or r["status"] != "done":
            print(f"{title}: not done ({r and r['status']})")
            continue
        true_speakers = sorted({t[2] for t in turns})
        found = sorted({l["speaker"] for l in r["lines"]})
        # Map each found speaker to the true speaker it overlaps most, over all its lines.
        votes = defaultdict(lambda: defaultdict(float))
        for l in r["lines"]:
            for t0, t1, who in turns:
                votes[l["speaker"]][who] += overlap(l["start"], l["end"], t0, t1)
        mapping = {s: max(v, key=v.get) for s, v in votes.items() if v}
        right = mixed = 0
        right_time = total_time = 0.0
        for l in r["lines"]:
            per = defaultdict(float)
            for t0, t1, who in turns:
                per[who] += overlap(l["start"], l["end"], t0, t1)
            if not per:
                continue
            ranked = sorted(per.values(), reverse=True)
            if len(ranked) > 1 and ranked[1] >= 0.5:
                mixed += 1
            truth_speaker = max(per, key=per.get)
            length = l["end"] - l["start"]
            total_time += length
            if mapping.get(l["speaker"]) == truth_speaker:
                right += 1
                right_time += length
        lines = len(r["lines"])
        out[title] = dict(true=len(true_speakers), found=len(found), lines=lines,
                          right=right / max(lines, 1), right_time=right_time / max(total_time, 1e-9), mixed=mixed)
        print(f"{title}: speakers {len(found)} found / {len(true_speakers)} true, "
              f"{100 * out[title]['right']:.1f}% of lines on the right speaker "
              f"({100 * out[title]['right_time']:.1f}% of time), {mixed} mixed of {lines} lines")
    return out


if __name__ == "__main__":
    if len(sys.argv) != 4 or sys.argv[1] not in ("cer", "speakers"):
        sys.exit(__doc__)
    {"cer": cer, "speakers": speakers}[sys.argv[1]](sys.argv[2], sys.argv[3])
