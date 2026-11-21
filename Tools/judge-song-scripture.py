#!/usr/bin/env python3
#
#  judge-song-scripture.py — which Bible passages a catalog song is built
#  on, as Claude knows the song: a verse its words take nearly word for word
#  ("quote"), or one passage it is written around ("motif"). Nothing for a
#  song it does not know, or whose only tie is a theme every song shares.
#
#  Facts only: the song's titles, writers and the teams that sing it go out;
#  no lyrics go out or come back. The answers are kept beside the catalog's
#  other sources (never in the repository) and read by build-song-catalog.py,
#  which checks every passage against the bundled 개역한글 — a chapter or
#  verse that does not exist is dropped, and a "quote" whose title is not in
#  the verse's words is kept as Claude's judgement, not as a quote found.
#
#  Usage (the anthropic SDK and an `ant auth login` profile or API key):
#      judge-song-scripture.py pilot [--songs 40] [--ids c0001,c0002]
#          one request now, printed, with its cost
#      judge-song-scripture.py submit [--limit N]
#          every song not judged yet, as one Message Batch (half price)
#      judge-song-scripture.py collect
#          the batches that have ended, appended to the answers
#
#  Files (under $SOLAPRAISE_TESTDATA/catalog):
#      scripture-claude.jsonl          one line per song judged
#      scripture-claude-batches.json   batches sent, and which are collected
#

import argparse
import datetime
import json
import os
import sys

import anthropic
from anthropic.types.message_create_params import MessageCreateParamsNonStreaming
from anthropic.types.messages.batch_create_params import Request

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DATA = os.environ.get("SOLAPRAISE_TESTDATA") or os.path.expanduser("~/Documents/Project/SolaPraise-testdata")
CATALOG = os.path.join(REPO, "Resources", "song-catalog.json")
ANSWERS = os.path.join(DATA, "catalog", "scripture-claude.jsonl")
BATCHES = os.path.join(DATA, "catalog", "scripture-claude-batches.json")

MODEL = "claude-opus-5-5"
EFFORT = "medium"
PER_REQUEST = 40
# Per million tokens, Claude Opus 5.5; a batch costs half.
PRICE_IN, PRICE_OUT = 4.00, 20.00

BOOKS = ["GEN", "EXO", "LEV", "NUM", "DEU", "JOS", "JDG", "RUT", "1SA", "2SA", "1KI", "2KI", "1CH", "2CH",
         "EZR", "NEH", "EST", "JOB", "PSA", "PRO", "ECC", "SNG", "ISA", "JER", "LAM", "EZK", "DAN", "HOS",
         "JOL", "AMO", "OBA", "JON", "MIC", "NAM", "HAB", "ZEP", "HAG", "ZEC", "MAL",
         "MAT", "MRK", "LUK", "JHN", "ACT", "ROM", "1CO", "2CO", "GAL", "EPH", "PHP", "COL", "1TH", "2TH",
         "1TI", "2TI", "TIT", "PHM", "HEB", "JAS", "1PE", "2PE", "1JN", "2JN", "3JN", "JUD", "REV"]

SYSTEM = """You know Korean worship songs (찬양, CCM), Korean hymns (찬송가) and the English worship songs and hymns they are translated from. For each song in the list, say which Bible passages the song itself is built on — but only where you know the song.

relation:
- "quote": the song's words take the verse(s) nearly word for word. Example: a song whose refrain sings Psalm 23:1 as the Korean Bible words it quotes Psalm 23:1.
- "motif": the song is written around one passage without quoting it — it retells it, or its words follow that passage's images closely. Example: a song retelling Isaiah's vision in the temple has Isaiah 6 as its motif.

Rules:
- A theme is not a passage. Grace, love, the cross, praise, faith fit hundreds of verses; give a passage only when this song is tied to it.
- If you do not know the song, or the title is shared by several songs and nothing given tells you which one this is, give no passages. An empty list is the right answer for most songs.
- At most 3 passages a song, the strongest first. Prefer the exact verses; give a whole chapter (verses "") only for a motif that spans it.
- Numbering as in the Korean Bible (개역개정), which matches most English Bibles. Book codes: """ + " ".join(BOOKS) + """.
- confidence "high": you know this song quotes or retells this passage. "medium": you are fairly sure. Leave out anything less.
- note: at most 12 words, in Korean, naming what ties the song to the passage. Do not write out the song's lyrics."""

SCHEMA = {
    "type": "object",
    "properties": {
        "songs": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {
                    "id": {"type": "string"},
                    "passages": {
                        "type": "array",
                        "items": {
                            "type": "object",
                            "properties": {
                                "book": {"type": "string", "enum": BOOKS},
                                "chapter": {"type": "integer"},
                                "verses": {"type": "string"},
                                "relation": {"type": "string", "enum": ["quote", "motif"]},
                                "confidence": {"type": "string", "enum": ["high", "medium"]},
                                "note": {"type": "string"},
                            },
                            "required": ["book", "chapter", "verses", "relation", "confidence", "note"],
                            "additionalProperties": False,
                        },
                    },
                },
                "required": ["id", "passages"],
                "additionalProperties": False,
            },
        },
    },
    "required": ["songs"],
    "additionalProperties": False,
}


def describe(song):
    """What is sent of a song: its names and who wrote and sings it."""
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
    return out


def params(songs):
    listing = "\n".join(json.dumps(describe(s), ensure_ascii=False) for s in songs)
    return {
        "model": MODEL,
        "max_tokens": 16000,
        "system": SYSTEM,
        "output_config": {"effort": EFFORT, "format": {"type": "json_schema", "schema": SCHEMA}},
        "messages": [{"role": "user", "content": "Songs, one JSON object a line:\n" + listing}],
    }


def answers_of(message, songs):
    """The answer lines of one response; songs it left out are left unjudged."""
    if message.stop_reason != "end_turn":
        raise RuntimeError(f"stopped: {message.stop_reason}")
    text = next(b.text for b in message.content if b.type == "text")
    by_id = {s["id"]: s for s in songs}
    today = datetime.date.today().isoformat()
    out = []
    for answer in json.loads(text)["songs"]:
        song = by_id.get(answer["id"])
        if song:
            out.append({"id": song["id"], "title": song["title"], "passages": answer["passages"],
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


def append(lines):
    with open(ANSWERS, "a", encoding="utf-8") as f:
        for line in lines:
            f.write(json.dumps(line, ensure_ascii=False) + "\n")


def cost(usage, batch):
    dollars = usage["in"] * PRICE_IN / 1e6 + usage["out"] * PRICE_OUT / 1e6
    return dollars / 2 if batch else dollars


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=["pilot", "submit", "collect"])
    parser.add_argument("--songs", type=int, default=PER_REQUEST)
    parser.add_argument("--ids", default="")
    parser.add_argument("--limit", type=int, default=0)
    args = parser.parse_args()
    songs = json.load(open(CATALOG, encoding="utf-8"))["songs"]
    client = anthropic.Anthropic()

    if args.command == "pilot":
        chosen = [s for s in songs if s["id"] in args.ids.split(",")] if args.ids else songs[:args.songs]
        message = client.messages.create(**params(chosen))
        lines = answers_of(message, chosen)
        for line in lines:
            if line["passages"]:
                print(line["title"], json.dumps(line["passages"], ensure_ascii=False))
        usage = {"in": message.usage.input_tokens, "out": message.usage.output_tokens}
        per_song = cost(usage, batch=True) / max(len(chosen), 1)
        print(f"{len(chosen)} songs, {sum(1 for l in lines if l['passages'])} with passages; "
              f"tokens in {usage['in']}, out {usage['out']}; "
              f"${cost(usage, batch=False):.3f} now, ~${per_song * len(songs):.2f} for all {len(songs)} as a batch")
        return

    if args.command == "submit":
        pending = {sid for b in batches() if not b.get("collected") for sid in b["ids"]}
        done = judged()
        todo = [s for s in songs if s["id"] not in done and s["id"] not in pending]
        if args.limit:
            todo = todo[:args.limit]
        if not todo:
            print("nothing to judge")
            return
        chunks = [todo[i:i + PER_REQUEST] for i in range(0, len(todo), PER_REQUEST)]
        requests = [Request(custom_id=f"r{n:04d}", params=MessageCreateParamsNonStreaming(**params(chunk)))
                    for n, chunk in enumerate(chunks)]
        batch = client.messages.batches.create(requests=requests)
        items = batches()
        items.append({"id": batch.id, "made": datetime.datetime.now().isoformat(timespec="seconds"),
                      "chunks": {f"r{n:04d}": [s["id"] for s in chunk] for n, chunk in enumerate(chunks)},
                      "ids": [s["id"] for s in todo]})
        save_batches(items)
        print(f"batch {batch.id}: {len(todo)} songs in {len(requests)} requests")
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
                lines = answers_of(message, chunk)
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
