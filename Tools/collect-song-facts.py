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
#  "scripture" asks a scripture index (an API that answers a passage with
#  the song texts tied to it) every chapter of the Bible, so the catalog
#  can give an English-titled song its passages: "api" with {ref}, "file",
#  "delay", "cap" (a chapter answered with that many is asked verse by
#  verse). Resumes where a stopped run stopped.
#
#  Usage:
#      python3 -I Tools/collect-song-facts.py <sources.json> translations|hymnal|scripture [--again] [--resume-only]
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
        # The writers' pages it cites, by their names there
        # (「.../person/Ken_Thomas」 → Ken_Thomas): the English name, where
        # the credits above give a transliteration.
        cited = item.get("citation") or []
        cited = cited if isinstance(cited, list) else [cited]
        record["people"] = [m.group(1) for c in cited if isinstance(c, str)
                            for m in [re.search(r"/person/([^/?#]+)", c)] if m]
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
            if n in kept and "credit" in kept[n] and "people" in kept[n]:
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


def bible_chapters():
    """(English book, chapter, verses) in the Bible's order, from the
    bundled 개역한글 — the app's own versification."""
    folder = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Resources", "bible-krv")
    order = ["GEN", "EXO", "LEV", "NUM", "DEU", "JOS", "JDG", "RUT", "1SA", "2SA", "1KI", "2KI", "1CH", "2CH",
             "EZR", "NEH", "EST", "JOB", "PSA", "PRO", "ECC", "SNG", "ISA", "JER", "LAM", "EZK", "DAN", "HOS",
             "JOL", "AMO", "OBA", "JON", "MIC", "NAM", "HAB", "ZEP", "HAG", "ZEC", "MAL",
             "MAT", "MRK", "LUK", "JHN", "ACT", "ROM", "1CO", "2CO", "GAL", "EPH", "PHP", "COL", "1TH", "2TH",
             "1TI", "2TI", "TIT", "PHM", "HEB", "JAS", "1PE", "2PE", "1JN", "2JN", "3JN", "JUD", "REV"]
    out = []
    for code in order:
        book = json.load(open(os.path.join(folder, code + ".json"), encoding="utf-8"))
        for chapter in book["chapters"]:
            out.append((book["bookEnglish"], chapter["chapter"], max(v["v"] for v in chapter["verses"])))
    return out


def collect_scripture(spec, out_path, again):
    """Every chapter of the Bible asked of a scripture index — an API that
    answers a passage with the song texts tied to it — so a song can be
    found by its English title afterwards. A chapter whose answer is full
    (the API stops at `cap`) is asked again verse by verse. Kept as it
    comes: one line per passage asked, appended, so a stopped run goes on
    where it stopped."""
    delay = float(spec.get("delay", 5))
    cap = int(spec.get("cap", 100))
    kept = set()
    if os.path.exists(out_path) and not again:
        for line in open(out_path, encoding="utf-8"):
            try:
                kept.add(json.loads(line)["ref"])
            except (ValueError, KeyError):
                pass
    chapters = bible_chapters()
    print(f"{len(chapters)} chapters, {len(kept)} passages already asked", file=sys.stderr)

    def ask(ref, out):
        texts = []
        try:
            answer = json.loads(fetch(spec["api"].format(ref=ref.replace(" ", "%20"))))
            items = answer.values() if isinstance(answer, dict) else answer
            for item in items:
                texts.append({"title": item.get("title"), "author": item.get("author"),
                              "refs": item.get("scripture references"), "link": item.get("text link"),
                              "hymnals": int(item.get("number of hymnals") or 0)})
        except Exception as error:  # noqa: BLE001 — said, and asked again next run
            print(f"  {ref}: {error}", file=sys.stderr)
            time.sleep(delay)
            return None
        out.write(json.dumps({"ref": ref, "texts": texts, "full": len(texts) >= cap}, ensure_ascii=False) + "\n")
        out.flush()
        time.sleep(delay)
        return texts

    full_before = set()
    if os.path.exists(out_path) and not again:
        for line in open(out_path, encoding="utf-8"):
            try:
                record = json.loads(line)
            except ValueError:
                continue
            if record.get("full"):
                full_before.add(record["ref"])
    with open(out_path, "w" if again else "a", encoding="utf-8") as out:
        for n, (book, chapter, verses) in enumerate(chapters, 1):
            ref = f"{book} {chapter}"
            full = ref in full_before
            if ref not in kept:
                texts = ask(ref, out)
                full = texts is not None and len(texts) >= cap
            if full:
                for verse in range(1, verses + 1):
                    if f"{ref}:{verse}" not in kept:
                        ask(f"{ref}:{verse}", out)
            if n % 50 == 0:
                print(f"  {n}/{len(chapters)} chapters", file=sys.stderr)
    print(f"wrote {out_path}", file=sys.stderr)


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    again = "--again" in sys.argv
    if len(args) != 2 or args[1] not in ("translations", "hymnal", "scripture"):
        sys.exit("usage: collect-song-facts.py <sources.json> translations|hymnal|scripture [--again]")
    config = json.load(open(args[0]))
    root = os.path.expanduser(config["root"])
    spec = config.get(args[1])
    if not spec:
        sys.exit(f"the config has no \"{args[1]}\"")
    out_path = os.path.join(root, spec["file"])
    if args[1] == "translations":
        collect_translations(spec, out_path, again)
    elif args[1] == "scripture":
        # --resume-only: ask again what an earlier sweep failed to get (a
        # timed-out chapter keeps the whole index unused), never start one.
        if "--resume-only" in sys.argv and not os.path.exists(out_path):
            print("no scripture index started; nothing to resume", file=sys.stderr)
            return
        collect_scripture(spec, out_path, again)
    else:
        collect_hymnal(spec, out_path, again)


if __name__ == "__main__":
    main()
