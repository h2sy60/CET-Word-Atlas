#!/usr/bin/env python3
"""Build CETWordAtlas/Resources/cet-words.json.

Merges the CET-4/6 syllabus word list (exam-data/CETVocabulary,
CC BY-NC-SA 4.0) with the illustrated entries from designfuchen/word-atlas
(CC BY 4.0). The CET list decides membership and level; word-atlas supplies
senses/examples/collocations/tips and the media id used for remote
illustrations and audio when the headword matches.

Usage:
    python3 scripts/build_data.py [--cet PATH] [--atlas PATH] [--out PATH]

Defaults assume the two source repositories are cloned next to this repo:
    ../CETVocabulary/cet_full_list.json
    ../word-atlas-ref/data/word-atlas.json
"""
import argparse
import json
import re
import sys
from pathlib import Path

CEFR_RANK = {"A1": 0, "A2": 1, "B1": 2, "B2": 3, "C1": 4, "C2": 5}


def slug(word: str) -> str:
    s = re.sub(r"[^a-z0-9]+", "-", word.lower()).strip("-")
    return s or "word"


def main() -> int:
    here = Path(__file__).resolve().parent.parent
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--cet", default=str(here.parent / "CETVocabulary" / "cet_full_list.json"))
    ap.add_argument("--atlas", default=str(here.parent / "word-atlas-ref" / "data" / "word-atlas.json"))
    ap.add_argument("--out", default=str(here / "CETWordAtlas" / "Resources" / "cet-words.json"))
    args = ap.parse_args()

    cet_doc = json.loads(Path(args.cet).read_text(encoding="utf-8"))
    cet_rows = cet_doc["四六级词汇词频排序表"]
    atlas_rows = json.loads(Path(args.atlas).read_text(encoding="utf-8"))
    atlas_by_word = {}
    for row in atlas_rows:
        atlas_by_word.setdefault(row["w"].lower(), row)

    words = []
    used_ids = set()
    matched = matched4 = matched6 = 0
    for row in cet_rows:
        headword = row["单词"].strip()
        level = 6 if row.get("六级") else 4
        atlas = atlas_by_word.get(headword.lower())

        wid = slug(headword)
        base, n = wid, 2
        while wid in used_ids:
            wid = f"{base}-{n}"
            n += 1
        used_ids.add(wid)

        if atlas:
            matched += 1
            if level == 4:
                matched4 += 1
            else:
                matched6 += 1
            senses = [[s.get("pos", ""), s.get("zh", ""), s.get("en", "")]
                      for s in atlas.get("senses", []) if s.get("zh")]
            examples = [[e.get("en", ""), e.get("zh", "")]
                        for e in atlas.get("ex", []) if e.get("en")]
            entry = {
                "id": wid,
                "w": headword,
                "lv": level,
                "uk": atlas.get("uk") or row.get("英式音标") or "",
                "us": atlas.get("us") or "",
                "s": senses,
                "ex": examples,
                "col": atlas.get("col") or [],
                "fam": atlas.get("fam") or [],
                "tip": atlas.get("tip") or "",
                "cefr": atlas.get("cefr") or row.get("CEFR等级") or "",
                "cat": row.get("分类名称") or atlas.get("topic") or "",
                "freq": row.get("词频") or 0,
                "media": atlas.get("id"),
            }
        else:
            senses = [["", row.get("释义") or "", ""]] if row.get("释义") else []
            examples = []
            if row.get("例句"):
                examples = [[row["例句"], row.get("例句翻译") or ""]]
            entry = {
                "id": wid,
                "w": headword,
                "lv": level,
                "uk": row.get("英式音标") or "",
                "us": "",
                "s": senses,
                "ex": examples,
                "col": [],
                "fam": [],
                "tip": "",
                "cefr": row.get("CEFR等级") or "",
                "cat": row.get("分类名称") or "",
                "freq": row.get("词频") or 0,
                "media": None,
            }
        if not entry["s"]:
            entry["s"] = [["", "", ""]]
        words.append(entry)

    # Learning order: CET-4 first, then CET-6 additions; within a group by
    # CEFR level (unknown last), then by exam frequency descending.
    words.sort(key=lambda e: (e["lv"], CEFR_RANK.get(e["cefr"], 9), -e["freq"], e["w"].lower()))

    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(words, ensure_ascii=False, separators=(",", ":")),
                   encoding="utf-8")

    cet4 = sum(1 for e in words if e["lv"] == 4)
    cet6 = sum(1 for e in words if e["lv"] == 6)
    print(f"total={len(words)} cet4={cet4} cet6_extra={cet6}")
    print(f"atlas_matched={matched} (cet4 {matched4}/{cet4}, cet6 {matched6}/{cet6})")
    print(f"out={out} bytes={out.stat().st_size}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
