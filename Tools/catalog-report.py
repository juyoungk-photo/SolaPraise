#!/usr/bin/env python3
"""The catalog agent's weekly report (Tools/catalog-agent.sh), in Korean, as
Markdown: what the catalog gained and lost since the last build, which
songs the chart archive still lacks — most-sung first — and, of those,
which a chart publisher sells (to buy). Reads only files; the report names
songs, so it is written outside the repository.

Usage: python3 -I catalog-report.py <catalog before> <catalog now>
                                    <archive-index.json> <reports dir> [<failed steps>]
"""
import json, os, sys
from datetime import date

before_path, now_path, index_path, reports = sys.argv[1:5]
failed = sys.argv[5].strip() if len(sys.argv) > 5 else ""

def load(path, default):
    try:
        return json.load(open(path, encoding="utf-8"))
    except (OSError, ValueError):
        return default

before = load(before_path, {"songs": []})
now = load(now_path, {"songs": [], "sources": []})
index = load(index_path, {"songs": {}}).get("songs", {})
sources = {s["id"]: s for s in now.get("sources", [])}
was = {s["id"]: s for s in before.get("songs", [])}
songs = {s["id"]: s for s in now.get("songs", [])}
aliases = now.get("aliases", {})

added = [s for i, s in songs.items() if i not in was]
gone = [s for i, s in was.items() if i not in songs and i not in aliases]
merged = [(i, aliases[i]) for i in was if i not in songs and i in aliases]

def weight(s):
    """How much a chart of it is wanted: teams that sang it, the newest
    album year, a hymn number, a publisher's chart."""
    years = [a.get("year") or 0 for a in s.get("albums", [])]
    return (len(s.get("sung", [])), max(years or [0]), 1 if s.get("ccli") else 0)

def has_chart(s):
    return bool(index.get(s["id"])) or any(index.get(o) for o, t in aliases.items() if t == s["id"])

missing = sorted((s for s in songs.values() if not has_chart(s) and (s.get("sung") or s.get("ccli"))),
                 key=weight, reverse=True)
def store_ref(s):
    for r in s.get("refs", []):
        src = sources.get(r["src"], {})
        if src.get("kind") == "publisher" and src.get("postURL"):
            return src.get("short", src.get("name")), src["postURL"].replace("{post}", str(r["id"]))
    return None
to_buy = [(s, store_ref(s)) for s in missing if store_ref(s)]

def line(s):
    teams = len(s.get("sung", []))
    extra = [f"{teams}팀" if teams else "", f"찬송가 {s['hymn']}장" if s.get("hymn") else "",
             f"CCLI {s['ccli']}" if s.get("ccli") else ""]
    return f"- {s['title']} `{s['id']}` " + " · ".join(x for x in extra if x)

# The run's own name (catalog-agent.sh exports it): files of an earlier run
# the same day are not this run's.
stamp = os.environ.get("STAMP") or date.today().isoformat()
ingest = load(os.path.join(reports, f"ingest-{stamp}.json"), {})
out = [f"# 카탈로그 에이전트 보고서 — {stamp}", ""]
if failed:
    out += [f"**실패한 단계:** {failed} (로그: agent-{stamp}.log)", ""]
out += [f"- 카탈로그 {len(songs):,}곡 (지난번 {len(was):,}곡): 새 곡 {len(added)}, 합쳐진 곡 {len(merged)}, "
        f"빠진 곡 {len(gone)}",
        f"- 보관함 악보가 있는 곡 {sum(1 for s in songs.values() if has_chart(s)):,}곡"]
with_bible = [s for s in songs.values() if s.get("bible")]
if with_bible:
    kinds = {"chart": 0, "index": 0, "claude": 0}
    for s in with_bible:
        for source in {e["from"] for e in s["bible"]}:
            kinds[source] = kinds.get(source, 0) + 1
    out.append(f"- 말씀이 있는 곡 {len(with_bible):,}곡 (악보에 적힌 {kinds['chart']:,}, 원곡 색인 {kinds['index']:,}, "
               f"Claude 판단 {kinds['claude']:,})")
for site, info in (ingest.get("sites") or {}).items():
    if "listed" not in info:
        out.append(f"- 악보 출처 {site}: 막힘 — {info.get('blocked', '')}")
        continue
    sealed = sum(1 for p in info.get("posts", []) if p.get("sealed"))
    waiting = info.get("new", 0) - info.get("added", 0)
    out.append(f"- 악보 출처 {site}: 새 글 {info.get('added', 0)}개 (파일 {info.get('files_ok', 0)}개"
               + (f", 실패 {info['files_failed']}" if info.get("files_failed") else "")
               + (f", 봉인·평가 곡 {sealed}개는 학습 제외" if sealed else "") + ")"
               + (f", 다음 실행으로 넘긴 글 {waiting}개" if waiting > 0 else "")
               + (f" — 도중에 막힘: {info['blocked']}" if info.get("blocked") else ""))
for error in ingest.get("errors", []):
    out.append(f"- 글 하나를 읽지 못함: {error}")
if os.path.exists(os.path.join(reports, f"draft-{stamp}.tsv")):
    picked = sum(1 for _ in open(os.path.join(reports, f"draft-{stamp}.tsv"), encoding="utf-8"))
    try:
        made = int(open(os.path.join(reports, f"drafted-{stamp}.txt")).read().strip())
    except (OSError, ValueError):
        made = 0
    if picked:
        out.append(f"- Claude 정답 초안 {made}장" + (f" (고른 {picked}장 중; 나머지는 다음 실행에)" if made < picked else ""))
out.append("")
if added:
    out += ["## 새 곡", ""] + [line(s) for s in added[:60]] + ([f"- … 외 {len(added) - 60}곡"] if len(added) > 60 else []) + [""]
if merged:
    out += ["## 합쳐진 곡 (옛 id → 지금 id) — 맞는지 확인", ""]
    out += [f"- {was[o]['title']} `{o}` → {songs[t]['title']} `{t}`" for o, t in merged if t in songs] + [""]
if gone:
    out += ["## 빠진 곡 — 출처에서 사라졌거나 다른 곡으로 읽힘", ""] + [line(s) for s in gone[:40]] + [""]
if to_buy:
    out += ["## 살 수 있는 악보 (보관함에 없고 판매처가 있는 곡)", ""]
    out += [f"- {s['title']} — [{name}]({url})" for s, (name, url) in to_buy[:30]] + [""]
if missing:
    out += ["## 보관함에 악보가 없는 곡 (많이 불린 순)", ""] + [line(s) for s in missing[:40]] + [""]
try:
    unmatched = [x for x in open(os.path.join(os.path.dirname(index_path), ".inbox-unmatched.txt"),
                                 encoding="utf-8").read().splitlines() if x]
except OSError:
    unmatched = []
if unmatched:
    out += ["## 「받은 악보」에서 곡을 찾지 못한 파일 — 파일 이름을 곡 제목으로 바꿔 주세요", ""]
    out += [f"- {x}" for x in unmatched] + [""]
out += ["산 악보는 보관함의 「받은 악보」 폴더에 넣으면 다음 실행 때 곡과 짝지어 「구매 악보」에 정리합니다.", ""]
print("\n".join(out))
