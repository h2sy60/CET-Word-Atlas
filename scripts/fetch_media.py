#!/usr/bin/env python3
"""Download illustration + UK/US/example audio media into the app bundle.

The repository stays text-only: media is fetched at build time (CI does
this automatically) into CETWordAtlas/Resources/Media/, which Xcode
copies into the app as a folder reference. Only words in the bundled
CET word list that have word-atlas media are downloaded.

    python3 scripts/fetch_media.py           # all media
    python3 scripts/fetch_media.py --limit 3 # smoke test

Source: designfuchen/word-atlas (CC BY 4.0, Word Atlas contributors).
"""
import argparse
import concurrent.futures
import json
import random
import sys
import time
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
WORDS = [ROOT / "CETWordAtlas" / "Resources" / name
         for name in ("cet-words.json", "cet6-words.json", "ky-words.json")]
MEDIA_DIR = ROOT / "CETWordAtlas" / "Resources" / "Media"
BASE = "https://raw.githubusercontent.com/designfuchen/word-atlas/main/public/atlas"
# (remote subdir, local subdir, extension)
KINDS = [("img", "img", "webp"), ("audio/uk", "uk", "mp3"),
         ("audio/us", "us", "mp3"), ("audio/ex", "ex", "mp3")]


def download(task: tuple[str, Path]) -> str | None:
    url, dest = task
    if dest.exists() and dest.stat().st_size > 0:
        return None
    last_error: Exception | None = None
    for attempt in range(6):
        try:
            req = urllib.request.Request(
                url, headers={"User-Agent": "CET-Word-Atlas fetch_media"})
            with urllib.request.urlopen(req, timeout=30) as resp:
                data = resp.read()
            if not data:
                raise IOError("empty response")
            dest.parent.mkdir(parents=True, exist_ok=True)
            tmp = dest.with_suffix(dest.suffix + ".tmp")
            tmp.write_bytes(data)
            tmp.replace(dest)
            return None
        except Exception as exc:  # retry transient network failures
            last_error = exc
            time.sleep(min(30, 2 ** attempt) + random.uniform(0, 2))
    return f"{url}: {last_error}"


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--limit", type=int, default=0,
                        help="only fetch media for the first N words")
    args = parser.parse_args()

    words = [w for path in WORDS
             for w in json.loads(path.read_text(encoding="utf-8"))]
    # march/March share one media id: download each file once.
    media_ids = sorted({w["media"] for w in words if w.get("media")})
    if args.limit:
        media_ids = media_ids[:args.limit]

    tasks = []
    for media_id in media_ids:
        for remote, local, ext in KINDS:
            tasks.append((f"{BASE}/{remote}/{media_id}.{ext}",
                          MEDIA_DIR / local / f"{media_id}.{ext}"))

    print(f"fetching {len(tasks)} files for {len(media_ids)} words")
    failures = []
    done = 0
    with concurrent.futures.ThreadPoolExecutor(max_workers=16) as pool:
        for error in pool.map(download, tasks):
            done += 1
            if error:
                failures.append(error)
            if done % 2000 == 0:
                print(f"  {done}/{len(tasks)}")
    if failures:
        print(f"retrying {len(failures)} failed downloads slowly")
        failed_urls = {f.rsplit(": ", 1)[0] for f in failures}
        retry_tasks = [task for task in tasks if task[0] in failed_urls]
        failures = []
        with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
            for error in pool.map(download, retry_tasks):
                if error:
                    failures.append(error)
    if failures:
        print(f"{len(failures)} downloads failed:", file=sys.stderr)
        for failure in failures[:20]:
            print(" ", failure, file=sys.stderr)
        sys.exit(1)

    total = sum(p.stat().st_size for p in MEDIA_DIR.rglob("*") if p.is_file())
    print(f"media ready: {len(tasks)} files, {total / 1024 / 1024:.1f} MB")


if __name__ == "__main__":
    main()
