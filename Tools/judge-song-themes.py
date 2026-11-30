#!/usr/bin/env python3
#
#  judge-song-themes.py — what a catalog song is about, of the app's own
#  themes (SongThemes.swift), as Claude reads it: from the song's lyrics
#  where a video of it carries them in its description, else as Claude
#  knows the song, else nothing. Once, on the developer's Mac; never in
#  the app, which only reads the answers the catalog was built with.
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
#  `basis` — "lyrics" (read from the lines under the video named in
#  `from`), "known" (no lyrics given; Claude knows this song), "unknown"
#  (neither: no themes) — with how sure, the model and the day.
#
#  What goes out: the song's titles, writers and the teams that sing it,
#  and the lyric lines of one video's description. What is kept: theme
#  names and a note of a few words. No lyric is written to a file here or
#  comes back; the descriptions are fetched, sent and dropped.
#
#  Usage (the anthropic SDK and an `ant auth login` profile or API key;
#  YOUTUBE_API_KEY from the environment or Secrets.xcconfig):
#      judge-song-themes.py pilot [--songs 25] [--ids c0001,c0002] [--ids-file F] [--out F]
#          one request now, printed, with its cost; kept only with --out
#      judge-song-themes.py submit [--limit N] [--ids-file F] [--with-hymns] [--no-lyrics]
#          every song not judged yet, as one Message Batch (half price)
#      judge-song-themes.py collect
#          the batches that have ended, appended to the answers
#
#  Files (under $SOLAPRAISE_TESTDATA/catalog):
#      themes-claude.jsonl          one line per song judged
#      themes-claude-batches.json   batches sent, and which are collected
#

import argparse
import datetime
import json
import os
import re
import ssl
import sys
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
ANSWERS = os.path.join(DATA, "catalog", "themes-claude.jsonl")
BATCHES = os.path.join(DATA, "catalog", "themes-claude-batches.json")

MODEL = "claude-opus-5-5"
EFFORT = "medium"
PER_REQUEST = 25
# Per million tokens, Claude Opus 5.5; a batch costs half.
PRICE_IN, PRICE_OUT = 4.00, 20.00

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

SYSTEM = """You know Korean worship songs (찬양, CCM), Korean hymns (찬송가) and the English worship songs and hymns they are translated from. For each song in the list, say what the song is about, choosing from this fixed list of themes (the name, then what else it covers):

""" + "\n".join(f"- {name}: {', '.join(a for a in aliases if a != name) or name}" for name, aliases in THEMES) + """

Each song comes with its titles, its writers and the teams that sing it. Some come with "lyrics": lines taken from the description under a video of the song. They are usually the song's lyrics, but may be mixed with a greeting, a Bible verse, credits or an announcement, may be another song's, or may be no lyrics at all.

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


def with_lyrics(songs, lengths, fetch=True):
    """[(song, lines, video)] — the lines of the first of a song's videos that has enough."""
    wanted = {s["id"]: candidates(s, lengths) for s in songs} if fetch else {}
    texts = descriptions([v for ids in wanted.values() for v in ids]) if any(wanted.values()) else {}
    out = []
    for song in songs:
        lines, source = [], None
        for video in wanted.get(song["id"], []):
            found = lyric_lines(texts.get(video, ""))
            if len(found) >= FEWEST_LINES:
                lines, source = found, video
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


def answers_of(message, songs, sources):
    """The answer lines of one response; songs it left out are left unjudged.
    `sources`: song id → the video whose lines were sent, or None."""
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
        # Read from lyrics only if lyrics went out; and nothing is known of
        # a song it calls unknown.
        if basis == "lyrics" and not source:
            basis = "known"
        picked = [] if basis == "unknown" else [t for t in dict.fromkeys(answer["themes"]) if t in NAMES][:3]
        out.append({"id": song["id"], "title": song["title"], "themes": picked, "basis": basis,
                    "confidence": answer["confidence"], "note": answer["note"][:80],
                    "from": f"video:{source}" if basis == "lyrics" else None,
                    "model": MODEL, "at": today})
    return out


def judged():
    done = set()
    if os.path.exists(ANSWERS):
        for line in open(ANSWERS, encoding="utf-8"):
            try:
                done.add(json.loads(line)["id"])
            except (ValueError, KeyError):
                pass
    return done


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
    parser.add_argument("command", choices=["pilot", "submit", "collect"])
    parser.add_argument("--songs", type=int, default=PER_REQUEST)
    parser.add_argument("--ids", default="")
    parser.add_argument("--ids-file", default="")
    parser.add_argument("--limit", type=int, default=0)
    parser.add_argument("--with-hymns", action="store_true")
    parser.add_argument("--no-lyrics", action="store_true")
    parser.add_argument("--out", default="")
    args = parser.parse_args()
    catalog = json.load(open(CATALOG, encoding="utf-8"))
    songs = catalog["songs"]
    lengths = {row[0]: row[4] for row in catalog.get("videos", {}).get("videos", []) if len(row) > 4}
    client = anthropic.Anthropic()
    asked = ids_of(args)

    if args.command == "pilot":
        order = {sid: n for n, sid in enumerate(asked)}
        chosen = sorted((s for s in songs if s["id"] in order), key=lambda s: order[s["id"]]) if asked \
            else [s for s in songs if not s.get("hymn")][:args.songs]
        usage = {"in": 0, "out": 0}
        lines = []
        for start in range(0, len(chosen), PER_REQUEST):
            read = with_lyrics(chosen[start:start + PER_REQUEST], lengths, fetch=not args.no_lyrics)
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
        per_song = cost(usage, batch=True) / max(len(chosen), 1)
        print(f"{len(chosen)} songs: {by_basis}; tokens in {usage['in']}, out {usage['out']}; "
              f"${cost(usage, batch=False):.3f} now, ~${per_song * len(songs):.2f} for all {len(songs)} as a batch",
              file=sys.stderr)
        return

    if args.command == "submit":
        pending = {sid for b in batches() if not b.get("collected") for sid in b["ids"]}
        done = judged()
        todo = [s for s in songs if s["id"] not in done and s["id"] not in pending
                and (s["id"] in asked if asked else (args.with_hymns or not s.get("hymn")))]
        if args.limit:
            todo = todo[:args.limit]
        if not todo:
            print("nothing to judge")
            return
        read = with_lyrics(todo, lengths, fetch=not args.no_lyrics)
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
              f"{sum(1 for _, lines, _ in read if lines)} with lyrics")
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
