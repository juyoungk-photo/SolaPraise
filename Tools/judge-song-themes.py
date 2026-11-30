#!/usr/bin/env python3
#
#  judge-song-themes.py — what a catalog song is about, of the app's own
#  themes (SongThemes.swift), as Claude reads it: from the song's lyrics
#  — printed on its chart page (--pages), or under a video of it in the
#  video's description — else as Claude knows the song, else nothing.
#  Once, on the developer's Mac; never in the app, which only reads the
#  answers the catalog was built with.
#
#  WHY: three songs in five had no theme (user, 2026-11-29: 「이게 현재
#  취약점이네」) and rules reach few of them — 「시선」, 「꽃들도」, 「소원」
#  say nothing in their titles. And a theme read from a title's words is a
#  weak one even where there is one. So every song is read here, not only
#  those with none (user, 2026-11-30: 「좀더 광범위하게」) — except the
#  hymnal's, which the hymnal itself has filed for a century
#  (--with-hymns reads them too: the hymnal's topic is then what a
#  reading is measured against).
#
#  How a theme came to be said of a song is kept with it (user: 「주제가
#  나온 경위에 대해서도 곡의 메타정보가 기억하게」): each answer has its
#  `basis` — "lyrics" (read from the lines of what `from` names: a
#  video's description, or a chart page), "known" (no lyrics given;
#  Claude knows this song), "unknown" (neither: no themes) — with how
#  sure, the model and the day.
#
#  What goes out: the song's titles, writers and the teams that sing it,
#  and the lyric lines of one video's description or one chart page.
#  What is kept: theme names and a note of a few words. No lyric is
#  written to a file here or comes back: descriptions are fetched, pages
#  are read by Vision (Tools/catalog-page-heads.swift --whole, its output
#  taken as it comes), sent and dropped. Chart pages are those the
#  catalog's own list has (catalog/pages.tsv): the sealed test pages are
#  not in it and are never read.
#
#  Usage (the anthropic SDK and an `ant auth login` profile or API key;
#  YOUTUBE_API_KEY from the environment or Secrets.xcconfig):
#      judge-song-themes.py pilot [--songs 25] [--ids c0001,c0002] [--ids-file F] [--out F]
#          one request now, printed, with its cost; kept only with --out
#      judge-song-themes.py submit [--limit N] [--ids-file F] [--with-hymns] [--no-lyrics]
#                                  [--pages] [--redo unknown,known]
#          every song not judged yet, as one Message Batch (half price).
#          --pages: only songs that have a chart page, read from the page.
#          --redo: also songs whose last answer was one of these — a song
#          Claude did not know, or knew without lyrics, read again now
#          that there are lyrics to read
#      judge-song-themes.py collect
#          the batches that have ended, appended to the answers
#      judge-song-themes.py search [--ids-file F] [--songs 20] [--searches 2] [--out F]
#          a trial, not yet a way to run the catalog: one request a song
#          with the API's web search (user, 2026-11-30: 「클로드가 그 노래의
#          정보를 가지고 찾아낼 수 있잖아?」), for songs with no video and
#          no chart page. The answer's basis is then "search", with the
#          page it went by in `from`. Printed with its cost — a search is
#          billed by the search besides its tokens; kept only with --out
#
#  Files (under $SOLAPRAISE_TESTDATA/catalog):
#      themes-claude.jsonl          one line per song judged
#      themes-claude-batches.json   batches sent, and which are collected
#

import argparse
import concurrent.futures
import datetime
import json
import os
import re
import ssl
import subprocess
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request

import anthropic
import truststore
from anthropic.types.message_create_params import MessageCreateParamsNonStreaming
from anthropic.types.messages.batch_create_params import Request

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DATA = os.environ.get("SOLAPRAISE_TESTDATA") or os.path.expanduser("~/Documents/Project/SolaPraise-testdata")
CATALOG = os.path.join(REPO, "Resources", "song-catalog.json")
PAGES = os.path.join(DATA, "catalog", "pages.tsv")
HEADS = os.path.join(DATA, "catalog", "heads.jsonl")
ANSWERS = os.path.join(DATA, "catalog", "themes-claude.jsonl")
BATCHES = os.path.join(DATA, "catalog", "themes-claude-batches.json")

MODEL = "claude-opus-5-5"
EFFORT = "medium"
PER_REQUEST = 25
# Per million tokens, Claude Opus 5.5; a batch costs half.
PRICE_IN, PRICE_OUT = 4.00, 20.00

# Web search (the trial): searches a song at most, and requests at once.
# Per thousand searches, on top of the tokens of what they return.
SEARCHES, SEARCHERS, PRICE_SEARCHES = 2, 4, 10.00

# A video whose description may be one song's lyrics: not a whole service,
# not a clip.
SHORTEST, LONGEST = 90, 600
# Lyric lines sent of a song, and how few are not worth reading.
MOST_LINES, MOST_LETTERS, FEWEST_LINES = 60, 1800, 4


def themes():
    """The app's own themes, in its order, each with what a leader calls it."""
    text = open(os.path.join(REPO, "Sources", "Feed", "SongThemes.swift"), encoding="utf-8").read()
    found = re.findall(r'Theme\(name: "([^"]+)", mood: [-0-9.]+,\s*words: \[[^\]]*\],\s*aliases: \[([^\]]*)\]', text)
    if len(found) < 15:
        sys.exit("could not read the themes from SongThemes.swift")
    return [(name, re.findall(r'"([^"]+)"', aliases)) for name, aliases in found]


THEMES = themes()
NAMES = [name for name, _ in THEMES]

# The lines of a chart page that are not words to sing: a chord, a
# number, a credit.
CHORD_LINE = re.compile(r"^[\sA-G#b♯♭mMajdimsuagd0-9/()+\-.,|:%]*$")
PAGE_MARKS = ["©", "copyright", "ccli", "작사", "작곡", "편곡", "words", "music by", "all rights", "http", "www."]

SYSTEM = """You know Korean worship songs (찬양, CCM), Korean hymns (찬송가) and the English worship songs and hymns they are translated from. For each song in the list, say what the song is about, choosing from this fixed list of themes (the name, then what else it covers):

""" + "\n".join(f"- {name}: {', '.join(a for a in aliases if a != name) or name}" for name, aliases in THEMES) + """

Each song comes with its titles, its writers and the teams that sing it. Some come with "lyrics": lines taken from the description under a video of the song, or read by OCR off a page of its sheet music. Under a video they are usually the song's lyrics, but may be mixed with a greeting, a Bible verse, credits or an announcement, may be another song's, or may be no lyrics at all. Off a sheet they are the words under the staves as a machine read them: out of order between verses, syllables spaced apart or misread, chord names and page furniture among them — read through that to what the song says.

basis:
- "lyrics": the lines given are this song's lyrics, and you read its themes from them.
- "known": no usable lyrics were given, but you know this very song — this title by this writer or team — well enough to say what its words are about.
- "unknown": neither. Give no themes. This is the right answer for a song you do not know: a title alone is not knowledge, and its words must not be guessed from. A title shared by several songs, with nothing given to tell which one this is, is unknown.

Rules:
- 1 to 3 themes, the one the song is most about first. Only what the song is about as a whole — not every word that occurs in it. If it is about none of the themes, give none.
- confidence "high": the lyrics say it plainly, or you know the song well. "medium": fairly sure. Anything less is "unknown".
- note: at most 12 words, in Korean, saying in your own words what the song says. Do not write out the song's lyrics."""

SCHEMA = {
    "type": "object",
    "properties": {
        "songs": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {
                    "id": {"type": "string"},
                    "themes": {"type": "array", "items": {"type": "string", "enum": NAMES}},
                    "basis": {"type": "string", "enum": ["lyrics", "known", "unknown"]},
                    "confidence": {"type": "string", "enum": ["high", "medium"]},
                    "note": {"type": "string"},
                },
                "required": ["id", "themes", "basis", "confidence", "note"],
                "additionalProperties": False,
            },
        },
    },
    "required": ["songs"],
    "additionalProperties": False,
}


# MARK: Lyrics, from a video's description

# Lines that are not lyrics: a link, a credit, a hashtag, the channel's
# sign-off (as SongThemes.lyricLines reads them on a device).
CREDIT_MARKS = [
    "http", "www.", "@", "#", ":", "|", "©", "℗", "instagram", "youtube", "facebook", "구독", "후원", "문의",
    "credit", "vocal", "piano", "drum", "guitar", "bass", "keys", "mix", "master", "record", "produc",
    "작사", "작곡", "편곡", "영상", "촬영", "음향", "연주", "copyright", "ccli", "all rights", "license",
    "lyrics", "가사", "→", "▶", "▷", "■", "※",
]


def lyric_lines(description):
    out = []
    for raw in description.splitlines():
        line = raw.strip()
        if not (4 <= len(line) <= 80):
            continue
        lower = line.lower()
        if any(mark in lower for mark in CREDIT_MARKS) or not any(ch.isalpha() for ch in line):
            continue
        out.append(line)
    kept, letters = [], 0
    for line in out[:MOST_LINES]:
        letters += len(line)
        if letters > MOST_LETTERS:
            break
        kept.append(line)
    return kept


def youtube_key():
    key = os.environ.get("YOUTUBE_API_KEY", "").strip()
    if key:
        return key
    try:
        for line in open(os.path.join(REPO, "Secrets.xcconfig"), encoding="utf-8"):
            if line.startswith("YOUTUBE_API_KEY"):
                return line.split("=", 1)[1].strip()
    except OSError:
        pass
    return ""


def bundle_id():
    """The key is the app's own: YouTube answers it for the app's bundle id."""
    text = open(os.path.join(REPO, "Tools", "collect-album-tracks.swift"), encoding="utf-8").read()
    found = re.search(r'static let bundleId = "([^"]+)"', text)
    return found.group(1) if found else ""


def descriptions(ids):
    """video id → description, fifty to a request (one unit each)."""
    key, bundle = youtube_key(), bundle_id()
    if not key:
        sys.exit("no YOUTUBE_API_KEY (environment or Secrets.xcconfig)")
    out = {}
    ids = sorted(set(ids))
    # The Mac's own certificates (truststore, which the SDK brings): this
    # Python has none of its own. The key in a header, not in the address.
    trusted = truststore.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    for start in range(0, len(ids), 50):
        query = urllib.parse.urlencode({"part": "snippet", "id": ",".join(ids[start:start + 50]), "maxResults": 50})
        request = urllib.request.Request("https://www.googleapis.com/youtube/v3/videos?" + query,
                                         headers={"X-Goog-Api-Key": key, "X-Ios-Bundle-Identifier": bundle})
        try:
            with urllib.request.urlopen(request, timeout=30, context=trusted) as response:
                body = json.load(response)
        except urllib.error.HTTPError as error:
            sys.exit(f"YouTube said {error.code} for a videos request")
        for item in body.get("items", []):
            out[item["id"]] = item.get("snippet", {}).get("description", "")
    return out


def norm(text):
    return re.sub(r"[^0-9A-Za-z가-힣]", "", text).lower()


def chart_pages(songs):
    """song id → (page name, path): the page of a blog post by its post,
    of a songbook by the song's title at the page's head — one page only,
    or none."""
    if not os.path.exists(PAGES):
        return {}
    by_post, of_book = {}, {}
    for line in open(PAGES, encoding="utf-8"):
        name, _, path = line.rstrip("\n").partition("\t")
        found = re.match(r"h-([a-z]+?)(\d+)-", name)
        if found and not name.startswith(("h-lf-", "h-mw-")):
            by_post.setdefault((found.group(1), int(found.group(2))), (name, path))
        elif name.startswith("h-lf-"):
            of_book.setdefault("scm7", []).append((name, path))
        elif name.startswith("h-mw-"):
            of_book.setdefault("mw", []).append((name, path))
    heads = {}
    if os.path.exists(HEADS):
        for line in open(HEADS, encoding="utf-8"):
            record = json.loads(line)
            heads[record["name"]] = norm("".join(l["text"] for l in record["lines"]))
    out = {}
    for song in songs:
        for chart in song.get("charts", []):
            page = by_post.get((chart["src"], chart.get("post")))
            if page:
                out[song["id"]] = page
                break
        if song["id"] in out:
            continue
        key = norm(song["title"])
        for chart in song.get("charts", []):
            hits = [p for p in of_book.get(chart["src"], []) if len(key) >= 3 and key in heads.get(p[0], "")]
            if len(hits) == 1:
                out[song["id"]] = hits[0]
                break
    return out


def page_reader():
    """The page reader, built once a run where the system keeps such things."""
    binary = os.path.join(tempfile.gettempdir(), "solapraise-catalog-heads")
    source = os.path.join(REPO, "Tools", "catalog-page-heads.swift")
    if not os.path.exists(binary) or os.path.getmtime(binary) < os.path.getmtime(source):
        subprocess.run(["swiftc", "-O", "-o", binary, source], check=True)
    return binary


def page_lines(pages):
    """page name → the lines to sing on it. Read by Vision as the list is
    walked; what it reads is held here and nowhere else."""
    if not pages:
        return {}
    with tempfile.NamedTemporaryFile("w", suffix=".tsv", encoding="utf-8") as listing:
        for name, path in pages:
            listing.write(f"{name}\t{path}\n")
        listing.flush()
        read = subprocess.run([page_reader(), listing.name, "--whole"], capture_output=True, text=True, check=True)
    out = {}
    for line in read.stdout.splitlines():
        record = json.loads(line)
        kept, letters = [], 0
        for item in record["lines"]:
            text = item["text"].strip()
            lower = text.lower()
            if len(text) < 2 or CHORD_LINE.match(text) or any(mark in lower for mark in PAGE_MARKS):
                continue
            if not re.search(r"[가-힣]{2}|[A-Za-z]{3}", text):
                continue
            letters += len(text)
            if len(kept) >= 90 or letters > 2600:
                break
            kept.append(text)
        out[record["name"]] = kept
    return out


def candidates(song, lengths):
    """The song's videos that may carry its lyrics: its team's own first."""
    ids = [s["video"] for s in song.get("sung", [])] + [a["video"] for a in song.get("albums", [])] \
        + list(song.get("videos", []))
    seen, out = set(), []
    for video in ids:
        if video in seen:
            continue
        seen.add(video)
        seconds = lengths.get(video)
        if seconds is None or SHORTEST <= seconds <= LONGEST:
            out.append(video)
    return out[:3]


def with_lyrics(songs, lengths, fetch=True, pages=None):
    """[(song, lines, source)] — the lines of the song's chart page where
    `pages` has one, else of the first of its videos that has enough;
    `source` says which: 「chart:<page>」 or 「video:<id>」."""
    pages = pages or {}
    printed = page_lines([pages[s["id"]] for s in songs if s["id"] in pages]) if fetch else {}
    wanted = {s["id"]: candidates(s, lengths) for s in songs
              if len(printed.get(pages.get(s["id"], ("",))[0], [])) < FEWEST_LINES} if fetch else {}
    texts = descriptions([v for ids in wanted.values() for v in ids]) if any(wanted.values()) else {}
    out = []
    for song in songs:
        lines, source = [], None
        name = pages.get(song["id"], ("",))[0]
        if len(printed.get(name, [])) >= FEWEST_LINES:
            lines, source = printed[name], f"chart:{name}"
        for video in wanted.get(song["id"], []):
            found = lyric_lines(texts.get(video, ""))
            if len(found) >= FEWEST_LINES:
                lines, source = found, f"video:{video}"
                break
        out.append((song, lines, source))
    return out


# MARK: Asking

def describe(song, lines):
    """What is sent of a song: its names, who wrote and sings it, and the lines to read."""
    out = {"id": song["id"], "title": song["title"]}
    if song.get("variants"):
        out["other titles"] = song["variants"][:4]
    if song.get("english"):
        out["english"] = song["english"][:2]
    if song.get("by"):
        out["writers"] = song["by"][:3]
    if song.get("artists"):
        out["sung by"] = song["artists"][:3]
    if song.get("hymn"):
        out["hymnal"] = f"새찬송가 {song['hymn']}장"
    if lines:
        out["lyrics"] = lines
    return out


def params(read):
    listing = "\n".join(json.dumps(describe(song, lines), ensure_ascii=False) for song, lines, _ in read)
    return {
        "model": MODEL,
        "max_tokens": 16000,
        "system": SYSTEM,
        "output_config": {"effort": EFFORT, "format": {"type": "json_schema", "schema": SCHEMA}},
        "messages": [{"role": "user", "content": "Songs, one JSON object a line:\n" + listing}],
    }


SEARCH_SYSTEM = SYSTEM + """

For this request you have web search, and the list is one song. Find what this song's words say:
- Search in the song's own language with its title in quotes and 가사 (or lyrics), adding the writer, the team or the songbook given. One search is usually enough; stop as soon as a page settles it.
- basis "search": a page you found is clearly about this very song — its title together with the writer, team, songbook or opening words given — and shows its lyrics or describes them. Read the themes from that.
- If the pages are of another song of the same title, or you cannot tell, the song stays "unknown" unless you know it yourself ("known").
- Do not write out the song's lyrics anywhere in your reply.

End your reply with one JSON object on its own, and nothing after it:
{"id": "...", "themes": ["..."], "basis": "search" | "known" | "unknown", "confidence": "high" | "medium", "note": "...", "source": "the URL of the page you went by, or an empty string"}"""


def search_song(client, song, books, searches=SEARCHES):
    """One song looked up on the web: (answer line or None, usage)."""
    told = describe(song, [])
    if books:
        told["songbooks"] = books
    messages = [{"role": "user", "content": "The song, as a JSON object:\n" + json.dumps(told, ensure_ascii=False)}]
    usage = {"in": 0, "out": 0, "searches": 0}
    message = None
    # A long search turn pauses; sent back as it is, it goes on.
    for _ in range(4):
        message = client.messages.create(
            model=MODEL, max_tokens=8000, system=SEARCH_SYSTEM,
            output_config={"effort": EFFORT},
            tools=[{"type": "web_search_20260209", "name": "web_search", "max_uses": searches}],
            messages=messages)
        usage["in"] += message.usage.input_tokens
        usage["out"] += message.usage.output_tokens
        tools_used = getattr(message.usage, "server_tool_use", None)
        usage["searches"] += getattr(tools_used, "web_search_requests", 0) or 0
        if message.stop_reason != "pause_turn":
            break
        messages = [messages[0], {"role": "assistant", "content": message.content}]
    if message.stop_reason != "end_turn":
        return None, usage
    text = "".join(block.text for block in message.content if block.type == "text")
    found = None
    for match in re.finditer(r"\{[^{}]*\}", text):
        try:
            candidate = json.loads(match.group(0))
        except ValueError:
            continue
        if isinstance(candidate, dict) and "basis" in candidate:
            found = candidate
    if not found or found.get("basis") not in ("search", "known", "unknown"):
        return None, usage
    basis = found["basis"]
    source = str(found.get("source") or "")
    if basis == "search" and not source.startswith("http"):
        basis = "known"
    themes_said = found.get("themes") if isinstance(found.get("themes"), list) else []
    picked = [] if basis == "unknown" else [t for t in dict.fromkeys(themes_said) if t in NAMES][:3]
    return {"id": song["id"], "title": song["title"], "themes": picked, "basis": basis if picked else "unknown",
            "confidence": found.get("confidence") if found.get("confidence") in ("high", "medium") else "medium",
            "note": str(found.get("note") or "")[:80], "from": source if basis == "search" and picked else None,
            "model": MODEL, "at": datetime.date.today().isoformat()}, usage


def answers_of(message, songs, sources):
    """The answer lines of one response; songs it left out are left unjudged.
    `sources`: song id → what the lines sent were read from (「video:…」,
    「chart:…」), or None."""
    if message.stop_reason != "end_turn":
        raise RuntimeError(f"stopped: {message.stop_reason}")
    text = next(b.text for b in message.content if b.type == "text")
    by_id = {s["id"]: s for s in songs}
    today = datetime.date.today().isoformat()
    out = []
    for answer in json.loads(text)["songs"]:
        song = by_id.get(answer["id"])
        if not song:
            continue
        basis, source = answer["basis"], sources.get(song["id"])
        # The first batch kept a bare video id.
        if source and ":" not in source:
            source = f"video:{source}"
        # Read from lyrics only if lyrics went out; and nothing is known of
        # a song it calls unknown.
        if basis == "lyrics" and not source:
            basis = "known"
        picked = [] if basis == "unknown" else [t for t in dict.fromkeys(answer["themes"]) if t in NAMES][:3]
        out.append({"id": song["id"], "title": song["title"], "themes": picked, "basis": basis,
                    "confidence": answer["confidence"], "note": answer["note"][:80],
                    "from": source if basis == "lyrics" else None,
                    "model": MODEL, "at": today})
    return out


def judged(redo=()):
    """The songs with an answer — but for those whose last answer's basis
    is in `redo`, which are asked again."""
    last = {}
    if os.path.exists(ANSWERS):
        for line in open(ANSWERS, encoding="utf-8"):
            try:
                record = json.loads(line)
                last[record["id"]] = record.get("basis")
            except (ValueError, KeyError):
                pass
    return {sid for sid, basis in last.items() if basis not in redo}


def batches():
    return json.load(open(BATCHES)) if os.path.exists(BATCHES) else []


def save_batches(items):
    with open(BATCHES + ".part", "w") as f:
        json.dump(items, f, indent=1)
    os.replace(BATCHES + ".part", BATCHES)


def append(lines, path=ANSWERS):
    with open(path, "a", encoding="utf-8") as f:
        for line in lines:
            f.write(json.dumps(line, ensure_ascii=False) + "\n")


def cost(usage, batch):
    dollars = usage["in"] * PRICE_IN / 1e6 + usage["out"] * PRICE_OUT / 1e6
    return dollars / 2 if batch else dollars


def ids_of(args):
    ids = [i for i in args.ids.split(",") if i]
    if args.ids_file:
        ids += [line.split()[0] for line in open(args.ids_file, encoding="utf-8") if line.strip()]
    return ids


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=["pilot", "submit", "collect", "search"])
    parser.add_argument("--songs", type=int, default=PER_REQUEST)
    parser.add_argument("--ids", default="")
    parser.add_argument("--ids-file", default="")
    parser.add_argument("--limit", type=int, default=0)
    parser.add_argument("--with-hymns", action="store_true")
    parser.add_argument("--no-lyrics", action="store_true")
    parser.add_argument("--pages", action="store_true")
    parser.add_argument("--redo", default="")
    parser.add_argument("--searches", type=int, default=SEARCHES)
    parser.add_argument("--out", default="")
    args = parser.parse_args()
    catalog = json.load(open(CATALOG, encoding="utf-8"))
    songs = catalog["songs"]
    lengths = {row[0]: row[4] for row in catalog.get("videos", {}).get("videos", []) if len(row) > 4}
    client = anthropic.Anthropic()
    asked = ids_of(args)

    if args.command == "search":
        order = {sid: n for n, sid in enumerate(asked)}
        chosen = sorted((s for s in songs if s["id"] in order), key=lambda s: order[s["id"]]) if asked \
            else [s for s in songs if not s.get("hymn")][:args.songs]
        names = {source["id"]: source.get("name", source["id"]) for source in catalog.get("sources", [])}

        def books_of(song):
            return [f"{names.get(b['book'], b['book'])} {b['no']}번" if b.get("no") else names.get(b["book"], b["book"])
                    for b in song.get("books", [])][:3]

        usage = {"in": 0, "out": 0, "searches": 0}
        lines, failed = [], 0
        with concurrent.futures.ThreadPoolExecutor(SEARCHERS) as pool:
            for line, used in pool.map(lambda s: search_song(client, s, books_of(s), args.searches), chosen):
                for key in usage:
                    usage[key] += used[key]
                if line:
                    lines.append(line)
                else:
                    failed += 1
        for line in lines:
            print(f"{line['id']}\t{line['title']}\t{line['basis']}/{line['confidence']}\t"
                  f"{'·'.join(line['themes']) or '—'}\t{line['note']}\t{line['from'] or ''}")
        if args.out:
            append(lines, args.out)
        dollars = cost(usage, batch=False) + usage["searches"] * PRICE_SEARCHES / 1000
        by_basis = {b: sum(1 for l in lines if l["basis"] == b) for b in ("search", "known", "unknown")}
        print(f"{len(chosen)} songs: {by_basis}, {failed} without an answer; {usage['searches']} searches; "
              f"tokens in {usage['in']}, out {usage['out']}; ${dollars:.2f}, ${dollars / max(len(chosen), 1):.3f} a song",
              file=sys.stderr)
        return

    if args.command == "pilot":
        order = {sid: n for n, sid in enumerate(asked)}
        chosen = sorted((s for s in songs if s["id"] in order), key=lambda s: order[s["id"]]) if asked \
            else [s for s in songs if not s.get("hymn")][:args.songs]
        usage = {"in": 0, "out": 0}
        lines = []
        pages = chart_pages(chosen) if args.pages else {}
        for start in range(0, len(chosen), PER_REQUEST):
            read = with_lyrics(chosen[start:start + PER_REQUEST], lengths, fetch=not args.no_lyrics, pages=pages)
            message = client.messages.create(**params(read))
            usage["in"] += message.usage.input_tokens
            usage["out"] += message.usage.output_tokens
            lines += answers_of(message, [s for s, _, _ in read], {s["id"]: v for s, _, v in read})
        for line in lines:
            print(f"{line['id']}\t{line['title']}\t{line['basis']}/{line['confidence']}\t"
                  f"{'·'.join(line['themes']) or '—'}\t{line['note']}")
        if args.out:
            append(lines, args.out)
        by_basis = {b: sum(1 for l in lines if l["basis"] == b) for b in ("lyrics", "known", "unknown")}
        by_basis["from a chart"] = sum(1 for l in lines if (l["from"] or "").startswith("chart:"))
        per_song = cost(usage, batch=True) / max(len(chosen), 1)
        print(f"{len(chosen)} songs: {by_basis}; tokens in {usage['in']}, out {usage['out']}; "
              f"${cost(usage, batch=False):.3f} now, ~${per_song * len(songs):.2f} for all {len(songs)} as a batch",
              file=sys.stderr)
        return

    if args.command == "submit":
        pending = {sid for b in batches() if not b.get("collected") for sid in b["ids"]}
        done = judged(redo=tuple(b for b in args.redo.split(",") if b))
        pages = chart_pages(songs) if args.pages else {}
        todo = [s for s in songs if s["id"] not in done and s["id"] not in pending
                and (s["id"] in asked if asked else (args.with_hymns or not s.get("hymn")))
                and (not args.pages or s["id"] in pages)]
        if args.limit:
            todo = todo[:args.limit]
        if not todo:
            print("nothing to judge")
            return
        read = with_lyrics(todo, lengths, fetch=not args.no_lyrics, pages=pages)
        chunks = [read[i:i + PER_REQUEST] for i in range(0, len(read), PER_REQUEST)]
        requests = [Request(custom_id=f"r{n:04d}", params=MessageCreateParamsNonStreaming(**params(chunk)))
                    for n, chunk in enumerate(chunks)]
        batch = client.messages.batches.create(requests=requests)
        items = batches()
        # Which video's lines went with each song is kept; the lines are not.
        items.append({"id": batch.id, "made": datetime.datetime.now().isoformat(timespec="seconds"),
                      "chunks": {f"r{n:04d}": [s["id"] for s, _, _ in chunk] for n, chunk in enumerate(chunks)},
                      "sources": {s["id"]: v for s, _, v in read if v},
                      "ids": [s["id"] for s in todo]})
        save_batches(items)
        print(f"batch {batch.id}: {len(todo)} songs in {len(requests)} requests, "
              f"{sum(1 for _, lines, _ in read if lines)} with lyrics "
              f"({sum(1 for _, _, v in read if (v or '').startswith('chart:'))} from a chart page)")
        return

    # collect
    by_id = {s["id"]: s for s in songs}
    items = batches()
    for item in items:
        if item.get("collected"):
            continue
        batch = client.messages.batches.retrieve(item["id"])
        if batch.processing_status != "ended":
            print(f"{item['id']}: {batch.processing_status} "
                  f"({batch.request_counts.succeeded} done, {batch.request_counts.processing} going)")
            continue
        usage = {"in": 0, "out": 0}
        kept, failed = 0, []
        for result in client.messages.batches.results(item["id"]):
            chunk = [by_id[i] for i in item["chunks"].get(result.custom_id, []) if i in by_id]
            if result.result.type != "succeeded":
                failed.append(f"{result.custom_id} {result.result.type}")
                continue
            message = result.result.message
            usage["in"] += message.usage.input_tokens
            usage["out"] += message.usage.output_tokens
            try:
                lines = answers_of(message, chunk, item.get("sources", {}))
            except (RuntimeError, ValueError, StopIteration) as error:
                failed.append(f"{result.custom_id} {error}")
                continue
            append(lines)
            kept += len(lines)
        item["collected"] = datetime.datetime.now().isoformat(timespec="seconds")
        item["usage"] = usage
        item["failed"] = failed
        save_batches(items)
        print(f"{item['id']}: {kept} songs judged, {len(failed)} requests failed "
              f"(their songs go in the next submit); ~${cost(usage, batch=True):.2f}")
        for line in failed:
            print("  ", line, file=sys.stderr)


if __name__ == "__main__":
    main()
