#!/usr/bin/env python3
"""Join single-speaker utterances into one file with known turns, for diarization checks.

    make_joined.py <parquet> <out-dir> <name> --voices 3 --turns 24 [--seed 1]

The parquet needs speaker_id, audio (bytes) and text columns, like Zeroth-Korean's test split.
Writes <name>.wav (16 kHz mono), and adds <name> to truth.json ([start, end, speaker] turns)
and refs.json (the reference text) in <out-dir>. Needs pandas, numpy and soundfile.
"""
import argparse, io, json, os, random
import numpy as np, pandas as pd, soundfile as sf

p = argparse.ArgumentParser()
p.add_argument("parquet")
p.add_argument("out")
p.add_argument("name")
p.add_argument("--voices", type=int, default=2)
p.add_argument("--turns", type=int, default=20)
p.add_argument("--seed", type=int, default=1)
a = p.parse_args()
rng = random.Random(a.seed)
df = pd.read_parquet(a.parquet)
counts = df.speaker_id.value_counts()
voices = rng.sample(sorted(counts[counts >= 8].index.tolist()), a.voices)
pool = {v: df[df.speaker_id == v].sample(frac=1, random_state=a.seed).to_dict("records") for v in voices}
rate = 16000
audio, turns, texts, t = [], [], [], 0.0
last = None
for i in range(a.turns):
    who = rng.choice([v for v in voices if v != last] if a.voices > 1 else voices)
    last = who
    start = t
    for _ in range(rng.choice([1, 1, 2])):
        if not pool[who]:
            continue
        row = pool[who].pop()
        wav, sr = sf.read(io.BytesIO(row["audio"]["bytes"]), dtype="float32")
        if wav.ndim > 1:
            wav = wav.mean(axis=1)
        assert sr == rate, sr
        audio.append(wav)
        t += len(wav) / rate
        texts.append(row["text"])
    turns.append([round(start, 3), round(t, 3), f"S{voices.index(who) + 1}"])
    gap = rng.uniform(0.3, 0.9)
    audio.append(np.zeros(int(gap * rate), dtype="float32"))
    t += gap
os.makedirs(a.out, exist_ok=True)
sf.write(os.path.join(a.out, a.name + ".wav"), np.concatenate(audio), rate, subtype="PCM_16")
for file, value in (("truth.json", turns), ("refs.json", " ".join(texts))):
    path = os.path.join(a.out, file)
    data = json.load(open(path)) if os.path.exists(path) else {}
    data[a.name] = value
    json.dump(data, open(path, "w"), ensure_ascii=False, indent=1)
print(f"{a.name}: {a.voices} voices, {len(turns)} turns, {t / 60:.1f} min")
