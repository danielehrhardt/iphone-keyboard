#!/usr/bin/env python3
"""Umlaut/LanguagePacks/emoji.tsv and emoji-words.tsv from Unicode's emoji-test.txt, the CLDR
annotations and data/emoji-words.txt. Usage: emoji.py <corpora directory> <output directory>"""
import json, pathlib, sys

source, target = pathlib.Path(sys.argv[1]) / "emoji", pathlib.Path(sys.argv[2])
TONES = {chr(c) for c in range(0x1F3FB, 0x1F400)}
VS = "\ufe0f"

def annotations(lang):
    out = {}
    for file in (f"{lang}_derived.json", f"{lang}.json"):
        root = json.loads((source / file).read_text())
        out |= next(v for v in root.values())["annotations"]
    return out

group, table, toned = "", [], set()
for line in (source / "emoji-test.txt").read_text().splitlines():
    if line.startswith("# group:"):
        group = line.split(":", 1)[1].strip()
    if not line or line.startswith("#"):
        continue
    codes, rest = line.split(";", 1)
    if rest.split("#")[0].strip() != "fully-qualified" or group == "Component":
        continue
    emoji = "".join(chr(int(c, 16)) for c in codes.split())
    if TONES & set(emoji):
        toned.add("".join(c for c in emoji if c not in TONES and c != VS))
    else:
        table.append((emoji, group))

languages = [annotations("de"), annotations("en")]
missing = []

def describe(emoji, notes):
    note = notes.get(emoji) or notes.get(emoji.replace(VS, "")) or {}
    name = (note.get("tts") or [""])[0]
    words = [w for w in note.get("default", []) if w.lower() != name.lower()]
    return name, ",".join(w.replace(",", " ") for w in words)

# Couples with two skin tones are only listed joined ("🧑🏻‍❤️‍🧑🏼"), so the tone set may miss a plain base.
rows = []
for emoji, g in table:
    (de, words_de), (en, words_en) = (describe(emoji, n) for n in languages)
    if not de or not en:
        missing.append(emoji)
    tone = emoji.replace(VS, "") in toned
    rows.append("\t".join([emoji, g, de or en, en or de, words_de, words_en, "1" if tone else "0"]))

known = {e for e, _ in table}
words = {}
for line in (pathlib.Path(__file__).parent / "data/emoji-words.txt").read_text().splitlines():
    if not line or line.startswith("#"):
        continue
    emojis, names = line.split(" = ")
    for e in emojis.split():
        assert e in known, f"{e} ({[hex(ord(c)) for c in e]}) is not a fully qualified emoji"
    for w in names.split():
        key = w.lower()
        _, have = words.setdefault(key, (w, []))
        have += [e for e in emojis.split() if e not in have]

def write(name, lines):
    tmp = target / (name + ".tmp")
    tmp.write_text("\n".join(lines) + "\n")
    tmp.rename(target / name)

target.mkdir(parents=True, exist_ok=True)
write("emoji.tsv", rows)
write("emoji-words.tsv", [f"{w}\t{' '.join(e[:3])}" for w, e in words.values()])
print(f"{len(rows)} emoji ({sum(r.endswith('1') for r in rows)} with skin tones, {len(missing)} without a name: {' '.join(missing)}), {len(words)} words")
