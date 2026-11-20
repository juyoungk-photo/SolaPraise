# Spaces Korean song titles that a source wrote solid — 「새벽의노래」 → 「새벽의 노래」 —
# by asking Claude, once, on the developer's Mac; never in the app. A title
# comes back only if it is the same letters with spaces put in: anything
# else is refused and the title stays as it was.
#
# WHY: a songbook's index lists its titles without spaces; inside the app a
# title is compared without spaces anyway, but it is shown as written and
# searched for on YouTube and chart sites as written, where 「새벽의노래」
# finds less. A dictionary of the catalog's spaced titles and the Bible got
# 73% of held-out titles exactly right — not enough to show.
#
# Credentials: the `ant auth login` profile (or ANTHROPIC_API_KEY), read by the
# SDK itself. Titles only are sent — no lyrics.
#
#   <venv>/bin/python -I Tools/space-song-titles.py titles.txt spaced.jsonl
#       one solid title per line in; {"solid", "spaced"} per line out,
#       titles already in the output skipped
#   <venv>/bin/python -I Tools/space-song-titles.py --measure song-catalog.json
#       the catalog's spaced Hangul titles, spaces taken out and put back:
#       how many come back exactly as the catalog has them
import argparse, json, os, random, re, sys

import anthropic

MODEL = "claude-opus-5-5"
CHUNK = 150

SYSTEM = ("You add standard Korean word spacing (띄어쓰기) to titles of Christian worship songs and hymns "
          "that were written with no spaces. Use the spacing a Korean hymnal or worship songbook would print.")

PROMPT = """Put spaces into each title below. Change nothing else: the same letters, in the same order — only spaces added.
Follow 한글 맞춤법 띄어쓰기 as songbooks print titles: particles stay on their word (주님의, 사랑을), 의존명사 apart (할 때, 하는 것), \
보조용언 may stay joined as is usual in song titles (들어주시옵소서 or 들어 주시옵소서 — choose the common one).
A title that is one word stays as it is. Return every title, in the order given, with its number.

{titles}"""

SCHEMA = {
    "type": "object",
    "properties": {"titles": {"type": "array", "items": {
        "type": "object",
        "properties": {"n": {"type": "integer"}, "spaced": {"type": "string"}},
        "required": ["n", "spaced"], "additionalProperties": False}}},
    "required": ["titles"], "additionalProperties": False,
}


def space(client, solids):
    """{solid: spaced} for one chunk; a reply that changes letters is left out."""
    listing = "\n".join(f"{i + 1}. {t}" for i, t in enumerate(solids))
    with client.beta.messages.stream(
        model=MODEL, max_tokens=32000,
        betas=["server-side-fallback-2026-07-01"], fallbacks="default",
        system=SYSTEM,
        output_config={"effort": "medium", "format": {"type": "json_schema", "schema": SCHEMA}},
        messages=[{"role": "user", "content": PROMPT.format(titles=listing)}],
    ) as stream:
        message = stream.get_final_message()
    if message.stop_reason != "end_turn":
        raise RuntimeError(f"stopped for {message.stop_reason}")
    got = json.loads(next(b.text for b in message.content if b.type == "text"))
    out = {}
    for item in got["titles"]:
        i = item["n"] - 1
        if not 0 <= i < len(solids):
            continue
        spaced = re.sub(r"\s+", " ", item["spaced"]).strip()
        if spaced.replace(" ", "") == solids[i].replace(" ", ""):
            out[solids[i]] = spaced
    return out, message.usage


def run(client, solids):
    result, tin, tout = {}, 0, 0
    for start in range(0, len(solids), CHUNK):
        chunk = solids[start:start + CHUNK]
        try:
            got, usage = space(client, chunk)
        except anthropic.RateLimitError as e:
            print(f"rate limited ({e.message}); stopping", file=sys.stderr)
            break
        except (anthropic.APIStatusError, anthropic.APIConnectionError, RuntimeError, ValueError, KeyError) as e:
            print(f"chunk at {start}: {type(e).__name__}: {e}", file=sys.stderr)
            continue
        result.update(got)
        tin += usage.input_tokens; tout += usage.output_tokens
        print(f"{start + len(chunk)}/{len(solids)}: {len(got)} spaced", file=sys.stderr)
    print(f"total {tin} in / {tout} out ≈ ${tin * 4 / 1e6 + tout * 20 / 1e6:.2f} at Opus 5.5 list prices", file=sys.stderr)
    return result


def measure(client, catalog_path, count=400):
    songs = json.load(open(catalog_path, encoding="utf-8"))["songs"]
    titles = []
    for s in songs:
        for t in [s["title"]] + (s.get("variants") or []):
            t = t.strip()
            if " " in t and re.fullmatch(r"[가-힣 ]+", t):
                titles.append(t)
    titles = list(dict.fromkeys(titles))
    random.seed(1); random.shuffle(titles)
    test = titles[:count]
    solids = [t.replace(" ", "") for t in test]
    got = run(client, solids)
    exact = sum(1 for t, s in zip(test, solids) if got.get(s) == t)
    print(f"exact {exact}/{len(test)} = {exact / len(test):.1%}; refused or missing {sum(1 for s in solids if s not in got)}")
    for t, s in zip(test, solids):
        if got.get(s) not in (None, t):
            print(f"  {t} → {got[s]}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--measure", metavar="CATALOG")
    ap.add_argument("titles", nargs="?")
    ap.add_argument("out", nargs="?")
    a = ap.parse_args()
    client = anthropic.Anthropic()
    if a.measure:
        measure(client, a.measure)
        return
    done = set()
    if os.path.exists(a.out):
        done = {json.loads(l)["solid"] for l in open(a.out, encoding="utf-8") if l.strip()}
    solids = [l.strip() for l in open(a.titles, encoding="utf-8") if l.strip() and l.strip() not in done]
    got = run(client, solids)
    with open(a.out, "a", encoding="utf-8") as f:
        for solid in solids:
            if solid in got:
                f.write(json.dumps({"solid": solid, "spaced": got[solid]}, ensure_ascii=False) + "\n")


if __name__ == "__main__":
    main()
