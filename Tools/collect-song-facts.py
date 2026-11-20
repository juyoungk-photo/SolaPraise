#!/usr/bin/env python3
#
#  collect-song-facts.py — read a chart publisher's set of translated
#  worship songs, once, for the song catalog (build-song-catalog.py).
#
#  For each song it keeps only facts: the title it is sold under, the
#  original it translates, its writers, its CCLI number, the key the chart
#  was first published in, and the themes the publisher files it under.
#  Never lyrics, never a chart: the pages show a few lines of the words,
#  and those are left where they are.
#
#  The config (kept outside the repository, like every other source of the
#  catalog) names the lists and the page of a song, under "translations":
#
#      "translations": {
#          "lists": ["<url of a list's JSON>", …],
#          "page": "<url of a song's page, with {id}>",
#          "file": "catalog/translations.jsonl",
#          "delay": 5
#      }
#
#  One request every `delay` seconds; a song already in the file is not
#  read again unless --again is given.
#
#  Usage:
#      python3 -I Tools/collect-song-facts.py <sources.json> [--again]
#

import html
import json
import os
import re
import sys
import subprocess
import time

AGENT = "Mozilla/5.0 (compatible; song-catalog)"

# The labels a song's page prints over its facts, in the order they come.
LABELS = ["Language", "Album", "Artists", "Authors", "Publishers", "CCLI Song No.",
          "Instruments", "File Type", "Original Key", "Available Keys", "Theme", "Themes"]
HANGUL = re.compile(r"[가-힣]")


def fetch(url):
    # curl rather than urllib: the python.org build has no certificates of
    # its own until its installer's script is run, and curl has the
    # system's.
    result = subprocess.run(["curl", "-sSfL", "--max-time", "30", "-A", AGENT, url],
                            capture_output=True)
    if result.returncode != 0:
        raise RuntimeError(result.stderr.decode("utf-8", "replace").strip())
    return result.stdout.decode("utf-8", "replace")


def text_lines(page):
    page = re.sub(r"<script.*?</script>|<style.*?</style>", "", page, flags=re.S)
    page = html.unescape(re.sub(r"<[^>]+>", "\n", page))
    return [line.strip() for line in page.split("\n") if line.strip()]


def facts(lines):
    """The labelled block: each label's values, up to the next label."""
    found = {}
    start = next((i for i, line in enumerate(lines) if line == "Language"), None)
    if start is None:
        return found
    label = None
    for line in lines[start:start + 200]:
        if line in LABELS:
            label = line
            found.setdefault(label, [])
            continue
        if label is None or line == ",":
            continue
        if line.startswith("©") or line in ("Numbers", "Numerals"):
            continue
        # The words of the song come right after the themes: stop there,
        # so not a line of them is kept.
        if line in ("Lyrics", "Chorus", "Verse", "Verse 1", "Chorus 1") or line.startswith("Sign in") \
                or HANGUL.search(line) or len(line) > 40:
            break
        found[label].append(line)
    return found


def translations(page):
    """The other languages' titles of the song, each with its credit line."""
    at = page.find("Other Translations of This Song")
    if at < 0:
        return []
    block = page[at:at + 40000]
    end = block.find("</app-product-list>")
    block = block[:end] if end > 0 else block
    found = []
    for title, credit in re.findall(r"<h5[^>]*>\s*(.*?)\s*</h5>\s*<span[^>]*>\s*(.*?)<br", block, re.S):
        title = html.unescape(re.sub(r"<[^>]+>", "", title)).strip()
        credit = html.unescape(re.sub(r"<[^>]+>", "", credit)).strip()
        if title and not HANGUL.search(title):
            found.append({"title": title, "by": credit})
    return found[:4]


def read_kept(path, again):
    kept = {}
    if os.path.exists(path) and not again:
        for line in open(path):
            if line.strip():
                record = json.loads(line)
                kept[record["id"]] = record
    return kept


def collect_translations(spec, out_path, again):
    delay = float(spec.get("delay", 5))
    kept = read_kept(out_path, again)
    listed = []
    for url in spec["lists"]:
        data = json.loads(fetch(url))
        for song in data.get("songs", []):
            listed.append((song["type_id"], song["title"].strip()))
        time.sleep(delay)
    print(f"{len(listed)} songs listed, {len(kept)} already read", file=sys.stderr)

    with open(out_path + ".part", "w") as out:
        for n, (song_id, title) in enumerate(listed, 1):
            if song_id in kept:
                record = kept[song_id]
            else:
                try:
                    page = fetch(spec["page"].format(id=song_id))
                except Exception as error:  # noqa: BLE001 — one page lost is not the run lost
                    print(f"  {song_id}: {error}", file=sys.stderr)
                    time.sleep(delay)
                    continue
                found = facts(text_lines(page))
                ccli = next(iter(found.get("CCLI Song No.", [])), "")
                record = {
                    "id": song_id,
                    "title": title,
                    "language": " ".join(found.get("Language", [])),
                    "artists": found.get("Artists", []),
                    "authors": found.get("Authors", []),
                    "ccli": int(ccli) if ccli.isdigit() else None,
                    "key": next(iter(found.get("Original Key", [])), None),
                    "themes": found.get("Theme", []) + found.get("Themes", []),
                    "originals": translations(page),
                }
                time.sleep(delay)
            out.write(json.dumps(record, ensure_ascii=False) + "\n")
            if n % 20 == 0:
                print(f"  {n}/{len(listed)}", file=sys.stderr)
    os.replace(out_path + ".part", out_path)
    print(f"wrote {out_path}", file=sys.stderr)


# --- A hymnal: its list in each language, and each hymn's page, both
# described in schema.org (an ItemList, a MusicComposition).

def schema_items(page, kind):
    for block in re.findall(r'<script[^>]*type="application/ld\+json"[^>]*>(.*?)</script>', page, re.S):
        try:
            data = json.loads(block)
        except ValueError:
            continue
        for item in data.get("@graph", [data]) if isinstance(data, dict) else data:
            if isinstance(item, dict) and item.get("@type") == kind:
                yield item


def hymn_list(page):
    """number → (title, topics) from a hymnal's list page: the title from
    the ItemList, the topics from the 「#…」 tags printed under each."""
    titles = {}
    for item_list in schema_items(page, "ItemList"):
        for item in item_list.get("itemListElement", []):
            titles[int(item["position"])] = item["name"]
    topics = {}
    lines = text_lines(page)
    current = None
    for line in lines:
        m = re.match(r"^(\d{1,3})\s*(?:장)?\s*—\s*(.+)$", line)
        if m:
            current = int(m.group(1))
            topics[current] = []
        elif current and line.startswith("#"):
            topics[current].append(line[1:].strip())
    return {n: (titles[n], topics.get(n, [])) for n in titles}


def strip_number(title):
    """「<hymnal> 12장 가나다」「<Hymnal> 12 Abc」 → the title alone."""
    return re.sub(r"^\S+(?:\s+Hymnal)?\s+\d{1,3}\s*장?\s+", "", title).strip()


def hymn_page_facts(page):
    """A hymn page's facts as printed — the build reads names out of them,
    so a better reading needs no second visit."""
    record = {}
    for item in schema_items(page, "MusicComposition"):
        def people(value):
            value = value if isinstance(value, list) else [value] if value else []
            return [v.get("name") for v in value if isinstance(v, dict) and v.get("name")]
        record["lyricist"] = people(item.get("lyricist"))
        record["composer"] = people(item.get("composer"))
        record["credit"] = item.get("creditText") or ""
        record["key"] = item.get("musicalKey")
        # The words are on the page; only the facts are taken.
        break
    m = re.search(r"(\d)분의\s*(\d)박자", page)
    if m:
        record["time"] = f"{m.group(2)}/{m.group(1)}"
    m = re.search(r"통일\s*찬송가\s*(\d{1,3})\s*장", re.sub(r"<[^>]+>", " ", page))
    if m:
        record["unified"] = int(m.group(1))
    return record


def collect_hymnal(spec, out_path, again):
    delay = float(spec.get("delay", 3))
    kept = read_kept(out_path, again)
    korean = hymn_list(fetch(spec["lists"]["ko"]))
    time.sleep(delay)
    english = hymn_list(fetch(spec["lists"]["en"]))
    time.sleep(delay)
    print(f"{len(korean)} hymns listed in Korean, {len(english)} in English, {len(kept)} already read",
          file=sys.stderr)
    with open(out_path + ".part", "w") as out:
        for n in sorted(korean):
            # A hymn whose page did not load last time is read again.
            if n in kept and "credit" in kept[n]:
                record = kept[n]
            else:
                record = {"id": n, "title": strip_number(korean[n][0]),
                          "english": strip_number(english[n][0]) if n in english else None,
                          "topics": korean[n][1] or (english[n][1] if n in english else [])}
                try:
                    record.update(hymn_page_facts(fetch(spec["page"].format(no=n))))
                except Exception as error:  # noqa: BLE001
                    print(f"  {n}: {error}", file=sys.stderr)
                time.sleep(delay)
            out.write(json.dumps(record, ensure_ascii=False) + "\n")
            if n % 50 == 0:
                print(f"  {n}/{len(korean)}", file=sys.stderr)
    os.replace(out_path + ".part", out_path)
    print(f"wrote {out_path}", file=sys.stderr)


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    again = "--again" in sys.argv
    if len(args) != 2 or args[1] not in ("translations", "hymnal"):
        sys.exit("usage: collect-song-facts.py <sources.json> translations|hymnal [--again]")
    config = json.load(open(args[0]))
    root = os.path.expanduser(config["root"])
    spec = config.get(args[1])
    if not spec:
        sys.exit(f"the config has no \"{args[1]}\"")
    out_path = os.path.join(root, spec["file"])
    if args[1] == "translations":
        collect_translations(spec, out_path, again)
    else:
        collect_hymnal(spec, out_path, again)


if __name__ == "__main__":
    main()
