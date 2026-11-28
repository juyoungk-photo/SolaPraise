#!/usr/bin/env python3
#
#  judge-same-songs.py — asks Claude whether two songbook titles that are
#  close name one song.
#
#  Each songbook prints a song's title its own way: one gives the first
#  words, another the whole first line, one spells a word the old way. A
#  song printed in several books is one many congregations sang (the user,
#  2026-11-23), so the catalog should know it is one song. But a close
#  title is as often another song — a title that starts the same way.
#  The builder joins two on its own only when a composer, an English title
#  or a song group says so; the rest it writes to
#  catalog/same-song-candidates.jsonl. This asks about those, a few dozen
#  pairs a request, and keeps the answers in catalog/same-song-judged.jsonl
#  (「same」, 「different」 or 「unsure」); the next build joins the 「same」
#  pairs. Each pair is asked once.
#
#  Usage (from the repository root, after a build):
#      python3 Tools/judge-same-songs.py            # judge what is pending
#      python3 Tools/judge-same-songs.py --dry-run  # say how many, no call
#
#  Nothing here is committed: the files name songs and songbooks.
#

import argparse
import datetime
import json
import os
import sys

DATA = os.environ.get("SOLAPRAISE_TESTDATA") or os.path.expanduser("~/Documents/Project/SolaPraise-testdata")
ASK = os.path.join(DATA, "catalog", "same-song-candidates.jsonl")
JUDGED = os.path.join(DATA, "catalog", "same-song-judged.jsonl")

MODEL = "claude-opus-5-5"
EFFORT = "medium"
PER_REQUEST = 40

SYSTEM = """You know Korean worship songs (찬양, 복음성가, CCM), Korean hymns (찬송가), and the songbooks Korean churches sing from. Each item is a pair of entries from songbook indexes, a list of charts or albums, whose titles are close: one starts the other, or they differ by a letter. Say whether the two entries are the same song.

- "same": one song, printed under two titles — the first words and the whole first line, an old and a new spelling, a title with or without a word at the end.
- "different": two songs whose titles happen to begin alike, or a hymn and a chorus that share a phrase.
- "unsure": you do not know these songs well enough to say. Prefer this to a guess: a wrong "same" merges two songs for good.

What you are given for each entry: its title, other titles it goes by, where it appears (a book id and number, e.g. "cm 299", or "hymnal 125" for the Korean hymnal's number; ids are opaque, and an id with no number is a list of charts, albums or videos), writers, English title, the teams that recorded it and the keys printed. An entry known only from a team's recording may carry a title shortened or lengthened by that team. Two entries of the same book with different numbers are never asked. Give a short reason in Korean."""

SCHEMA = {
    "type": "object",
    "properties": {
        "pairs": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {
                    "n": {"type": "integer"},
                    "verdict": {"type": "string", "enum": ["same", "different", "unsure"]},
                    "why": {"type": "string"},
                },
                "required": ["n", "verdict", "why"],
                "additionalProperties": False,
            },
        }
    },
    "required": ["pairs"],
    "additionalProperties": False,
}


def pending():
    asked = [json.loads(line) for line in open(ASK, encoding="utf-8") if line.strip()] if os.path.exists(ASK) else []
    done = set()
    if os.path.exists(JUDGED):
        for line in open(JUDGED, encoding="utf-8"):
            if line.strip():
                done.add(tuple(sorted(json.loads(line)["pair"])))
    return [a for a in asked if tuple(sorted(a["pair"])) not in done]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()
    todo = pending()
    print(f"{len(todo)} pairs to judge")
    if args.dry_run or not todo:
        return
    import anthropic
    client = anthropic.Anthropic()
    today = datetime.date.today().isoformat()
    spent_in = spent_out = 0
    counts = {"same": 0, "different": 0, "unsure": 0}
    for start in range(0, len(todo), PER_REQUEST):
        chunk = todo[start:start + PER_REQUEST]
        listing = "\n".join(json.dumps({"n": n, "a": item["a"], "b": item["b"]}, ensure_ascii=False)
                            for n, item in enumerate(chunk))
        message = client.messages.create(
            model=MODEL, max_tokens=16000, system=SYSTEM,
            output_config={"effort": EFFORT, "format": {"type": "json_schema", "schema": SCHEMA}},
            messages=[{"role": "user", "content": "Pairs, one JSON object a line:\n" + listing}])
        if message.stop_reason != "end_turn":
            print(f"stopped: {message.stop_reason}; the rest stay pending", file=sys.stderr)
            break
        spent_in += message.usage.input_tokens
        spent_out += message.usage.output_tokens
        text = next(b.text for b in message.content if b.type == "text")
        with open(JUDGED, "a", encoding="utf-8") as f:
            for answer in json.loads(text)["pairs"]:
                if not 0 <= answer["n"] < len(chunk):
                    continue
                item = chunk[answer["n"]]
                counts[answer["verdict"]] += 1
                f.write(json.dumps({"pair": item["pair"], "verdict": answer["verdict"], "why": answer["why"],
                                    "a": item["a"]["title"], "b": item["b"]["title"],
                                    "model": MODEL, "at": today}, ensure_ascii=False) + "\n")
        print(f"  {min(start + PER_REQUEST, len(todo))}/{len(todo)}")
    dollars = spent_in * 4 / 1e6 + spent_out * 20 / 1e6   # as judge-song-scripture.py
    print(f"same {counts['same']}, different {counts['different']}, unsure {counts['unsure']}; "
          f"tokens in {spent_in}, out {spent_out} (~${dollars:.2f})")


if __name__ == "__main__":
    main()
